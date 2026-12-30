local _, ns = ...

ns.UI = ns.UI or {}

-- Zentrale Farbe für "ausgewählt/aktiv" (Orange/Gelb). Überall nur diese Funktion verwenden.
ns.UI.ACTIVE = { 1, 0.82, 0.30 }
function ns.UI:SetActiveColor(fontString)
    fontString:SetTextColor(self.ACTIVE[1], self.ACTIVE[2], self.ACTIVE[3])
end

local FRAME_NAME = "AeternumMainFrame"
local FRAME_WIDTH = 1096
local FRAME_HEIGHT = 540
local MIN_FRAME_WIDTH = 1036
local MIN_FRAME_HEIGHT = 420
local MAX_FRAME_WIDTH = 1396
local MAX_FRAME_HEIGHT = 1000
-- Hauptmenü: senkrechte Leiste links
local SIDEBAR_W = 164 -- mit Symbolen
local SIDEBAR_W_NO_ICONS = 128
local TAB_ICON_SIZE = 20

-- Symbole der Hauptmenüpunkte (Test); ein Modul kann mit mod.icon ein eigenes setzen
local TAB_ICONS = {
    members = "Interface\\Icons\\INV_Banner_02",
    crafters = "Interface\\Icons\\Trade_BlackSmithing",
    recipebook = "Interface\\Icons\\INV_Misc_Book_09",
    bis = "Interface\\Icons\\INV_Sword_04",
    achievements = "Interface\\Icons\\INV_Jewelry_Talisman_01",
    statistics = "Interface\\Icons\\INV_Scroll_03",
    scoreboard = "Interface\\Icons\\INV_Misc_Coin_01",
    info = "Interface\\GossipFrame\\AvailableQuestIcon",
    settings = "Interface\\Icons\\INV_Misc_Gear_01",
}
local SIDEBAR_TOP = 48
local SIDEBAR_BOTTOM = 40
local TAB_BTN_HEIGHT = 32
local TAB_BTN_GAP = 2

-- Maß auf ganze Bildschirmpixel runden (sonst flackern Kanten beim Verschieben des Fensters)
local function Snap(ref, value)
    local px = ns:PixelSize(ref)
    if type(px) ~= "number" or px <= 0 then
        return value
    end
    return math.max(px, math.floor(value / px + 0.5) * px)
end
local MAX_TRANSPARENCY = 0.5

local mainFrame
local tabStripTex
local contentFrame
local backdropRegistry = {}
local tabButtons = {}
local tabLayout = {}
local moduleFrames = {}
local modulesById = {}
local activeTabId
local statsText
local headerStatsByTab = {}

function ns.UI:GetMenuIcons()
    return not (type(AeternumDB) == "table" and AeternumDB.menuIcons == false)
end

local function SidebarW()
    return ns.UI:GetMenuIcons() and SIDEBAR_W or SIDEBAR_W_NO_ICONS
end

-- Menüleiste an die Einstellung "Symbole im Hauptmenü" anpassen (Breite, Symbole, Inhaltsbereich)
function ns.UI:ApplyMenuLayout()
    if not mainFrame then
        return
    end
    local w = SidebarW()
    local icons = self:GetMenuIcons()
    if tabStripTex then
        tabStripTex:SetWidth(w)
    end
    if contentFrame then
        contentFrame:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 12 + w + 10, -52)
    end
    for _, btn in ipairs(tabButtons) do
        btn:SetWidth(Snap(btn, w - 12))
        if btn.icon then
            btn.icon:SetShown(icons)
        end
        if btn.iconFrame then
            btn.iconFrame:SetShown(icons)
        end
        if btn.emb then
            btn.emb:SetShown(icons)
            btn.embGlow:SetShown(icons)
        end
        btn.label:ClearAllPoints()
        if icons and btn.icon then
            btn.label:SetPoint("LEFT", btn.icon, "RIGHT", 10, 0)
        else
            btn.label:SetPoint("LEFT", btn, "LEFT", 14, 0)
        end
        btn.label:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
    end
end

function ns.UI:GetTransparency()
    local t = type(AeternumDB) == "table" and tonumber(AeternumDB.transparency) or 0
    return math.max(0, math.min(MAX_TRANSPARENCY, t or 0))
end

function ns.UI:GetOpacity()
    return 1 - self:GetTransparency()
end

function ns.UI:RegisterBackdrop(frame, r, g, b)
    if frame and type(frame.SetBackdropColor) == "function" then
        table.insert(backdropRegistry, { frame = frame, r = r, g = g, b = b })
    end
end

function ns.UI:ApplyOpacity()
    local a = self:GetOpacity()
    for _, entry in ipairs(backdropRegistry) do
        entry.frame:SetBackdropColor(entry.r, entry.g, entry.b, a)
    end
    if self.headerBg then
        self.headerBg:SetVertexColor(0.11, 0.13, 0.13, a)
    end
    if self.tabStripBg then
        self.tabStripBg:SetVertexColor(0.11, 0.13, 0.13, a)
    end
end

function ns.UI:SetTransparency(value)
    local t = math.max(0, math.min(MAX_TRANSPARENCY, tonumber(value) or 0))
    if type(AeternumDB) == "table" then
        AeternumDB.transparency = t
    end
    self:ApplyOpacity()
end

function ns.UI:ShowAddonTooltip(owner, chars)
    if not GameTooltip or type(chars) ~= "table" then
        return
    end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine("Aeternum-Addon", 0.72, 0.77, 0.63)
    local ownName = type(ns.GetOwnName) == "function" and ns:GetOwnName() or ""
    for _, name in ipairs(chars) do
        local version, seenAt = ns.Sync:GetAddonVersion(name)
        local line
        if version then
            line = version
            if name == ownName then
                line = line .. " (du)"
            elseif seenAt and seenAt > 0 and type(date) == "function" then
                line = line .. " (gemeldet " .. date("%d.%m.%Y", seenAt) .. ")"
            end
            if #chars == 1 then
                GameTooltip:AddLine(line, 0.55, 0.85, 0.55)
            else
                GameTooltip:AddDoubleLine(name, line, 0.9, 0.9, 0.9, 0.55, 0.85, 0.55)
            end
        else
            if #chars == 1 then
                GameTooltip:AddLine("Version unbekannt", 0.70, 0.70, 0.70)
            else
                GameTooltip:AddDoubleLine(name, "Version unbekannt", 0.9, 0.9, 0.9, 0.70, 0.70, 0.70)
            end
        end
    end
    GameTooltip:Show()
end

function ns.UI:HideAddonTooltip()
    if GameTooltip then
        GameTooltip:Hide()
    end
end

-- Sortierbare Spaltenüberschrift: unsichtbarer Button über dem Text, Pfeil zeigt Richtung
function ns.UI:AttachSortButton(headerFrame, fs, onClick)
    local btn = CreateFrame("Button", nil, headerFrame)
    btn:SetPoint("TOPLEFT", fs, "TOPLEFT", -2, 4)
    btn:SetPoint("BOTTOMRIGHT", fs, "BOTTOMRIGHT", 2, -4)
    btn:RegisterForClicks("LeftButtonUp")
    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\Buttons\\WHITE8x8")
    hl:SetVertexColor(1, 1, 1, 0.08)
    hl:SetAllPoints(btn)
    btn:SetScript("OnClick", onClick)
    return btn
end

function ns.UI:ApplySortLabel(fs, base, active, ascending)
    if not fs then
        return
    end
    if active then
        fs:SetText(base .. (ascending and " ^" or " v"))
        fs:SetTextColor(0.93, 0.94, 0.89)
    else
        fs:SetText(base)
        fs:SetTextColor(0.66, 0.70, 0.58)
    end
end

-- Eingabe-Löschen-Button hinter einem Suchfeld (bleibt immer sichtbar, abgeblendet wenn leer)
function ns.UI:AttachSearchClearButton(editBox, onClear)
    local parent = editBox:GetParent()
    local WHITE = "Interface\\Buttons\\WHITE8x8"
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(20, 20)
    btn:SetPoint("LEFT", editBox, "RIGHT", 4, 0)
    btn:RegisterForClicks("LeftButtonUp")

    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(WHITE)
    bg:SetVertexColor(0.14, 0.17, 0.16, 1)
    bg:SetAllPoints(btn)

    local function Edge()
        local t = btn:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE)
        t:SetVertexColor(0.29, 0.33, 0.31, 0.85)
        return t
    end
    local et, eb, el, er = Edge(), Edge(), Edge(), Edge()
    local px = ns:PixelSize(et)
    ns:PixelSize(eb); ns:PixelSize(el); ns:PixelSize(er)
    et:SetHeight(px); et:SetPoint("TOPLEFT"); et:SetPoint("TOPRIGHT")
    eb:SetHeight(px); eb:SetPoint("BOTTOMLEFT"); eb:SetPoint("BOTTOMRIGHT")
    el:SetWidth(px); el:SetPoint("TOPLEFT"); el:SetPoint("BOTTOMLEFT")
    er:SetWidth(px); er:SetPoint("TOPRIGHT"); er:SetPoint("BOTTOMRIGHT")

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(0.85, 0.30, 0.30, 0.40)
    hl:SetAllPoints(btn)

    local label = btn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    label:SetPoint("CENTER", btn, "CENTER", 0, 0)
    label:SetText("\195\151")
    label:SetTextColor(0.87, 0.89, 0.83)

    local function UpdateAlpha()
        local txt = editBox:GetText() or ""
        btn:SetAlpha(txt ~= "" and 1 or 0.45)
    end
    editBox:HookScript("OnTextChanged", UpdateAlpha)
    UpdateAlpha()

    btn:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Suche leeren", 1, 1, 1)
            GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    btn:SetScript("OnClick", function()
        editBox:SetText("")
        editBox:ClearFocus()
        if type(onClear) == "function" then
            onClear()
        end
        UpdateAlpha()
    end)
    return btn
end

-- Flacher Button zum Zurücksetzen aller aktiven Listenfilter
function ns.UI:CreateResetFiltersButton(parent, onClick)
    local WHITE = "Interface\\Buttons\\WHITE8x8"
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(94, 20)
    btn:RegisterForClicks("LeftButtonUp")

    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(WHITE)
    bg:SetVertexColor(0.14, 0.17, 0.16, 1)
    bg:SetAllPoints(btn)

    local function Edge()
        local t = btn:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE)
        t:SetVertexColor(0.29, 0.33, 0.31, 0.85)
        return t
    end
    local et, eb, el, er = Edge(), Edge(), Edge(), Edge()
    local px = ns:PixelSize(et)
    ns:PixelSize(eb); ns:PixelSize(el); ns:PixelSize(er)
    et:SetHeight(px); et:SetPoint("TOPLEFT"); et:SetPoint("TOPRIGHT")
    eb:SetHeight(px); eb:SetPoint("BOTTOMLEFT"); eb:SetPoint("BOTTOMRIGHT")
    el:SetWidth(px); el:SetPoint("TOPLEFT"); el:SetPoint("BOTTOMLEFT")
    er:SetWidth(px); er:SetPoint("TOPRIGHT"); er:SetPoint("BOTTOMRIGHT")

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(0.66, 0.70, 0.58, 0.22)
    hl:SetAllPoints(btn)

    local label = btn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    label:SetPoint("CENTER", btn, "CENTER", 0, 0)
    label:SetText("Filter leeren")
    label:SetTextColor(0.87, 0.89, 0.83)

    function btn:SetActive(active)
        self:SetAlpha(active and 1 or 0.45)
    end
    btn:SetActive(false)

    btn:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Alle gesetzten Filter zurücksetzen", 1, 1, 1)
            GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    btn:SetScript("OnClick", function()
        if type(onClick) == "function" then
            onClick()
        end
    end)
    return btn
end

-- Allgemeines Auswahlfeld: "Alle" (nil) oder eine Option. getOptions() liefert eine Liste
-- { key = ..., label = ..., r = , g = , b = , icon = , coords = { l, r, t, b } } (ohne "Alle"); allLabel steht bei "Alle"
-- maxRows (optional): längere Listen zeigen so viele Zeilen und werden mit dem Mausrad gescrollt
function ns.UI:CreateDropdown(parent, width, allLabel, initial, getOptions, onChange, noAll, maxRows)
    local WHITE = "Interface\\Buttons\\WHITE8x8"
    local value = initial
    local dd = CreateFrame("Button", nil, parent)
    dd:SetSize(width, 24)
    dd:RegisterForClicks("LeftButtonUp")

    local bg = dd:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(WHITE)
    bg:SetVertexColor(0.09, 0.11, 0.10, 1)
    bg:SetAllPoints(dd)
    local function Edge()
        local t = dd:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE)
        t:SetVertexColor(0.29, 0.33, 0.31, 1)
        return t
    end
    local et, eb, el, er = Edge(), Edge(), Edge(), Edge()
    local px = ns:PixelSize(et)
    ns:PixelSize(eb); ns:PixelSize(el); ns:PixelSize(er)
    et:SetHeight(px); et:SetPoint("TOPLEFT"); et:SetPoint("TOPRIGHT")
    eb:SetHeight(px); eb:SetPoint("BOTTOMLEFT"); eb:SetPoint("BOTTOMRIGHT")
    el:SetWidth(px); el:SetPoint("TOPLEFT"); el:SetPoint("BOTTOMLEFT")
    er:SetWidth(px); er:SetPoint("TOPRIGHT"); er:SetPoint("BOTTOMRIGHT")
    local hl = dd:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(1, 1, 1, 0.08)
    hl:SetAllPoints(dd)

    local label = dd:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    local ddIcon = dd:CreateTexture(nil, "ARTWORK")
    ddIcon:SetSize(16, 16)
    ddIcon:SetPoint("LEFT", dd, "LEFT", 6, 0)
    ddIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    ddIcon:Hide()
    label:SetPoint("LEFT", dd, "LEFT", 8, 0)
    label:SetPoint("RIGHT", dd, "RIGHT", -22, 0)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    local arrow = dd:CreateTexture(nil, "ARTWORK")
    arrow:SetTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up")
    arrow:SetSize(18, 18)
    arrow:SetPoint("RIGHT", dd, "RIGHT", -2, -1)

    local function Refresh()
        local text, r, g, b = allLabel, 0.87, 0.89, 0.83
        local icon, coords
        if value then
            text = value
            for _, opt in ipairs(getOptions()) do
                if opt.key == value then
                    text = opt.label
                    icon = opt.icon
                    coords = opt.coords
                    r, g, b = opt.r or r, opt.g or g, opt.b or b
                    break
                end
            end
        end
        label:ClearAllPoints()
        if icon then
            ddIcon:SetTexture(icon)
            if coords then
                ddIcon:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
            else
                ddIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            end
            ddIcon:Show()
            label:SetPoint("LEFT", dd, "LEFT", 26, 0)
        else
            ddIcon:Hide()
            label:SetPoint("LEFT", dd, "LEFT", 8, 0)
        end
        label:SetPoint("RIGHT", dd, "RIGHT", -22, 0)
        label:SetText(text)
        label:SetTextColor(r, g, b)
    end
    Refresh()

    local popup, catcher
    local items = {}
    local function Close()
        if popup then popup:Hide() end
        if catcher then catcher:Hide() end
    end
    local function Select(key)
        value = key
        Refresh()
        Close()
        if type(onChange) == "function" then
            onChange(key)
        end
    end

    local function Open()
        if not catcher then
            catcher = CreateFrame("Button", nil, UIParent)
            catcher:SetAllPoints(UIParent)
            catcher:SetFrameStrata("DIALOG")
            catcher:SetFrameLevel(50)
            catcher:SetScript("OnClick", Close)
            popup = CreateFrame("Frame", nil, UIParent)
            popup:SetFrameStrata("DIALOG")
            popup:SetFrameLevel(60)
            popup:SetClampedToScreen(true)
            popup:EnableMouse(true)
            local pbg = popup:CreateTexture(nil, "BACKGROUND")
            pbg:SetTexture(WHITE)
            pbg:SetVertexColor(0.09, 0.11, 0.10, 1)
            pbg:SetAllPoints(popup)
            local function PEdge()
                local t = popup:CreateTexture(nil, "BORDER")
                t:SetTexture(WHITE)
                t:SetVertexColor(0.49, 0.54, 0.47, 1)
                return t
            end
            local a, b2, c, d = PEdge(), PEdge(), PEdge(), PEdge()
            local p2 = ns:PixelSize(a)
            ns:PixelSize(b2); ns:PixelSize(c); ns:PixelSize(d)
            a:SetHeight(p2); a:SetPoint("TOPLEFT"); a:SetPoint("TOPRIGHT")
            b2:SetHeight(p2); b2:SetPoint("BOTTOMLEFT"); b2:SetPoint("BOTTOMRIGHT")
            c:SetWidth(p2); c:SetPoint("TOPLEFT"); c:SetPoint("BOTTOMLEFT")
            d:SetWidth(p2); d:SetPoint("TOPRIGHT"); d:SetPoint("BOTTOMRIGHT")
            dd:HookScript("OnHide", Close)
        end

        local list = {}
        local seen = {}
        for _, opt in ipairs(getOptions()) do
            seen[opt.key] = true
            list[#list + 1] = opt
        end
        if value and not seen[value] then
            list[#list + 1] = { key = value, label = value }
        end
        if not noAll then
            table.insert(list, 1, { key = nil, label = allLabel, all = true })
        end

        local anyIcon = false
        for _, e in ipairs(list) do
            if e.icon then
                anyIcon = true
            end
        end

        local shown = #list
        local scrolls = maxRows and #list > maxRows
        if scrolls then
            shown = maxRows
        end
        local offset = 0
        local function Render()
            local rowW = width - 2 - (scrolls and 8 or 0)
            for i = 1, shown do
                local entry = list[offset + i]
                local item = items[i]
                if not item then
                    item = CreateFrame("Button", nil, popup)
                    item:SetHeight(20)
                    local ihl = item:CreateTexture(nil, "HIGHLIGHT")
                    ihl:SetTexture(WHITE)
                    ihl:SetVertexColor(0.66, 0.70, 0.58, 0.18)
                    ihl:SetAllPoints(item)
                    item.icon = item:CreateTexture(nil, "ARTWORK")
                    item.icon:SetSize(16, 16)
                    item.icon:SetPoint("LEFT", item, "LEFT", 6, 0)
                    item.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                    item.text = item:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
                    -- Trennlinie unter dem Eintrag "Alle ..."
                    item.sep = item:CreateTexture(nil, "OVERLAY")
                    item.sep:SetTexture(WHITE)
                    item.sep:SetVertexColor(0.49, 0.54, 0.47, 0.9)
                    item.sep:SetHeight(ns:PixelSize(item.sep)) -- ganze Bildschirmpixel, sonst verschwindet die Linie bei manchen UI-Skalierungen
                    item.sep:SetPoint("BOTTOMLEFT", item, "BOTTOMLEFT", 4, 0)
                    item.sep:SetPoint("BOTTOMRIGHT", item, "BOTTOMRIGHT", -4, 0)
                    item.right = item:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
                    item.right:SetPoint("RIGHT", item, "RIGHT", -8, 0)
                    item.right:SetJustifyH("RIGHT")
                    item:SetScript("OnClick", function(self)
                        Select(self.key)
                    end)
                    items[i] = item
                end
                item.key = entry.key
                item.sep:SetShown(entry.all and true or false)
                item:SetWidth(rowW)
                item:ClearAllPoints()
                item:SetPoint("TOPLEFT", popup, "TOPLEFT", 1, -1 - (i - 1) * 20)
                item.text:ClearAllPoints()
                if entry.icon then
                    item.icon:SetTexture(entry.icon)
                    if entry.coords then
                        item.icon:SetTexCoord(entry.coords[1], entry.coords[2], entry.coords[3], entry.coords[4])
                    else
                        item.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                    end
                    item.icon:Show()
                    item.text:SetPoint("LEFT", item, "LEFT", 26, 0)
                else
                    item.icon:Hide()
                    -- ohne eigenes Symbol bündig mit den Einträgen, die ein Symbol haben
                    item.text:SetPoint("LEFT", item, "LEFT", anyIcon and 26 or 8, 0)
                end
                item.text:SetText(entry.label)
                item.text:SetTextColor(entry.r or 0.87, entry.g or 0.89, entry.b or 0.83)
                -- optional: rechtsbündiger Zusatztext (z. B. Anzahl)
                item.right:SetText(entry.right or "")
                item.right:SetTextColor(0.64, 0.67, 0.60)
                item:Show()
            end
            for i = shown + 1, #items do
                items[i]:Hide()
            end
            if popup.thumb then
                popup.thumb:SetShown(scrolls and true or false)
                if scrolls then
                    local trackH = shown * 20
                    local h = math.max(16, trackH * shown / #list)
                    local y = (trackH - h) * offset / (#list - shown)
                    popup.thumb:SetHeight(h)
                    popup.thumb:ClearAllPoints()
                    popup.thumb:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -2, -1 - y)
                end
            end
        end
        if not popup.thumb then
            popup.thumb = popup:CreateTexture(nil, "OVERLAY")
            popup.thumb:SetTexture(WHITE)
            popup.thumb:SetVertexColor(0.66, 0.70, 0.58, 0.8)
            popup.thumb:SetWidth(4)
        end
        popup:EnableMouseWheel(true)
        popup:SetScript("OnMouseWheel", function(_, delta)
            if scrolls then
                offset = math.max(0, math.min(#list - shown, offset - delta * 3))
                Render()
            end
        end)
        Render()

        popup:SetSize(width, shown * 20 + 2)
        popup:ClearAllPoints()
        popup:SetPoint("TOPLEFT", dd, "BOTTOMLEFT", 0, -1)
        catcher:Show()
        popup:Show()
    end

    dd:SetScript("OnClick", function()
        if popup and popup:IsShown() then
            Close()
        else
            Open()
        end
    end)

    dd.SetValue = function(_, key)
        value = key
        Refresh()
    end
    dd.Refresh = Refresh
    return dd
end

-- Flacher Button im Addon-Design. SetLook: "action" (Aktion), "active" (gewählt), "plain"
function ns.UI.CreateButton(parent, text, width, height)
    local WHITE_TEX = "Interface\\Buttons\\WHITE8x8"
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(width, height or 24)
    btn:RegisterForClicks("LeftButtonUp")
    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetTexture(WHITE_TEX)
    btn.bg:SetAllPoints(btn)
    local function Line()
        local t = btn:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE_TEX)
        t:SetVertexColor(0.29, 0.33, 0.31, 0.9)
        return t
    end
    local top, left, right = Line(), Line(), Line()
    local px = ns:PixelSize(top)
    top:SetHeight(px)
    top:SetPoint("TOPLEFT")
    top:SetPoint("TOPRIGHT")
    left:SetWidth(px)
    left:SetPoint("TOPLEFT")
    left:SetPoint("BOTTOMLEFT")
    right:SetWidth(px)
    right:SetPoint("TOPRIGHT")
    right:SetPoint("BOTTOMRIGHT")
    btn.bottomBorder = btn:CreateTexture(nil, "BORDER")
    btn.bottomBorder:SetTexture(WHITE_TEX)
    btn.bottomBorder:SetPoint("BOTTOMLEFT")
    btn.bottomBorder:SetPoint("BOTTOMRIGHT")
    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE_TEX)
    hl:SetVertexColor(1, 1, 1, 0.10)
    hl:SetAllPoints(btn)
    btn.label = btn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    btn.label:SetPoint("CENTER")
    btn.label:SetText(text or "")
    function btn:SetLook(kind)
        if kind == "active" then
            self.bg:SetVertexColor(0.30, 0.34, 0.31, 1)
            self.bottomBorder:SetHeight(3)
            self.bottomBorder:SetVertexColor(0.66, 0.70, 0.58, 1)
            ns.UI:SetActiveColor(self.label)
        elseif kind == "plain" then
            self.bg:SetVertexColor(0.14, 0.17, 0.16, 1)
            self.bottomBorder:SetHeight(ns:PixelSize(self.bottomBorder))
            self.bottomBorder:SetVertexColor(0.29, 0.33, 0.31, 0.8)
            self.label:SetTextColor(0.64, 0.67, 0.60)
        else
            self.bg:SetVertexColor(0.25, 0.31, 0.26, 1)
            self.bottomBorder:SetHeight(2)
            self.bottomBorder:SetVertexColor(0.66, 0.70, 0.58, 1)
            self.label:SetTextColor(0.96, 0.90, 0.60)
        end
    end
    btn:SetLook("action")
    return btn
end

-- Kontextmenü am Mauszeiger (z. B. Rechtsklick). entries: { { text = "...", disabled = bool, onClick = fn }, ... }
local contextMenu, contextCatcher
function ns.UI:ShowContextMenu(entries)
    local WHITE_TEX = "Interface\\Buttons\\WHITE8x8"
    if not contextMenu then
        contextCatcher = CreateFrame("Button", nil, UIParent)
        contextCatcher:SetAllPoints(UIParent)
        contextCatcher:SetFrameStrata("FULLSCREEN_DIALOG")
        contextCatcher:RegisterForClicks("AnyUp")
        contextCatcher:SetScript("OnClick", function()
            contextMenu:Hide()
            contextCatcher:Hide()
        end)
        contextCatcher:Hide()
        contextMenu = CreateFrame("Frame", nil, UIParent)
        contextMenu:SetFrameStrata("TOOLTIP")
        contextMenu.bg = contextMenu:CreateTexture(nil, "BACKGROUND")
        contextMenu.bg:SetTexture(WHITE_TEX)
        contextMenu.bg:SetVertexColor(0.11, 0.14, 0.13, 0.98)
        contextMenu.bg:SetAllPoints(contextMenu)
        contextMenu.edges = {}
        for i = 1, 4 do
            local e = contextMenu:CreateTexture(nil, "BORDER")
            e:SetTexture(WHITE_TEX)
            e:SetVertexColor(0.49, 0.54, 0.47, 1)
            contextMenu.edges[i] = e
        end
        local px = ns:PixelSize(contextMenu.edges[1])
        contextMenu.edges[1]:SetHeight(px); contextMenu.edges[1]:SetPoint("TOPLEFT"); contextMenu.edges[1]:SetPoint("TOPRIGHT")
        contextMenu.edges[2]:SetHeight(px); contextMenu.edges[2]:SetPoint("BOTTOMLEFT"); contextMenu.edges[2]:SetPoint("BOTTOMRIGHT")
        contextMenu.edges[3]:SetWidth(px); contextMenu.edges[3]:SetPoint("TOPLEFT"); contextMenu.edges[3]:SetPoint("BOTTOMLEFT")
        contextMenu.edges[4]:SetWidth(px); contextMenu.edges[4]:SetPoint("TOPRIGHT"); contextMenu.edges[4]:SetPoint("BOTTOMRIGHT")
        contextMenu.items = {}
    end
    local width = 190
    for i, entry in ipairs(entries) do
        local item = contextMenu.items[i]
        if not item then
            item = CreateFrame("Button", nil, contextMenu)
            item:SetHeight(22)
            local hl = item:CreateTexture(nil, "HIGHLIGHT")
            hl:SetTexture(WHITE_TEX)
            hl:SetVertexColor(0.66, 0.70, 0.58, 0.18)
            hl:SetAllPoints(item)
            item.text = item:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            item.text:SetPoint("LEFT", item, "LEFT", 10, 0)
            item:SetScript("OnClick", function(self)
                contextMenu:Hide()
                contextCatcher:Hide()
                if not self.disabled and type(self.action) == "function" then
                    self.action()
                end
            end)
            contextMenu.items[i] = item
        end
        item.disabled = entry.disabled and true or false
        item.action = entry.onClick
        item.text:SetText(entry.text)
        if item.disabled then
            item.text:SetTextColor(0.45, 0.48, 0.42)
        else
            item.text:SetTextColor(0.87, 0.89, 0.83)
        end
        item:ClearAllPoints()
        item:SetPoint("TOPLEFT", contextMenu, "TOPLEFT", 2, -2 - (i - 1) * 22)
        item:SetPoint("TOPRIGHT", contextMenu, "TOPRIGHT", -2, -2 - (i - 1) * 22)
        item:Show()
    end
    for i = #entries + 1, #contextMenu.items do
        contextMenu.items[i]:Hide()
    end
    contextMenu:SetSize(width, 4 + #entries * 22)
    local cx, cy = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    contextMenu:ClearAllPoints()
    contextMenu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", cx / scale + 4, cy / scale - 4)
    contextCatcher:Show()
    contextMenu:Show()
end

-- Eingabefenster im Addon-Design (verschiebbar, Kopf wie im Hauptfenster).
-- opts: id, title, text, accept, cancel, maxLetters, width, noBox, onAccept = function(text) -> ok, fehlertext
local inputDialogs = {}
function ns.UI:ShowInputDialog(opts)
    local WHITE_TEX = "Interface\\Buttons\\WHITE8x8"
    local dialogId = opts.id or "Input"
    if not inputDialogs[dialogId] then
        local f = CreateFrame("Frame", "AeternumInputDialog" .. dialogId, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        f:SetFrameStrata("DIALOG")
        f:SetToplevel(true)
        f:SetClampedToScreen(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", function(self) self:StartMoving() end)
        f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
        if type(f.SetBackdrop) == "function" then
            f:SetBackdrop({
                bgFile = WHITE_TEX,
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true, tileSize = 16, edgeSize = 16,
                insets = { left = 4, right = 4, top = 4, bottom = 4 },
            })
            f:SetBackdropColor(0.09, 0.11, 0.10, 0.98)
            f:SetBackdropBorderColor(0.49, 0.54, 0.47, 1)
        end
        -- Kopf wie im Hauptfenster
        local head = CreateFrame("Frame", nil, f)
        head:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -8)
        head:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -8)
        head:SetHeight(32)
        head.bg = head:CreateTexture(nil, "BACKGROUND")
        head.bg:SetTexture(WHITE_TEX)
        head.bg:SetVertexColor(0.11, 0.13, 0.13, 1)
        head.bg:SetAllPoints(head)
        head.line = head:CreateTexture(nil, "BORDER")
        head.line:SetTexture(WHITE_TEX)
        head.line:SetVertexColor(0.72, 0.77, 0.63, 0.55)
        head.line:SetHeight(ns:PixelSize(head.line))
        head.line:SetPoint("BOTTOMLEFT")
        head.line:SetPoint("BOTTOMRIGHT")
        head.logo = head:CreateTexture(nil, "ARTWORK")
        head.logo:SetSize(24, 24)
        head.logo:SetPoint("LEFT", head, "LEFT", 8, 0)
        head.logo:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Logo.tga")
        head.name = head:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        head.name:SetPoint("LEFT", head.logo, "RIGHT", 8, 0)
        head.name:SetText("Aeternum")
        ns:SetScaledFont(head.name, 16, "OUTLINE")
        head.name:SetTextColor(0.93, 0.94, 0.89)
        head.guild = head:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        head.guild:SetPoint("BOTTOMLEFT", head.name, "BOTTOMRIGHT", 5, 1)
        head.guild:SetText("– " .. (ns.GUILD_NAME or ""))
        head.guild:SetTextColor(0.66, 0.70, 0.58)
        -- Kopf als Griff zum Verschieben
        head:EnableMouse(true)
        head:RegisterForDrag("LeftButton")
        head:SetScript("OnDragStart", function() f:StartMoving() end)
        head:SetScript("OnDragStop", function() f:StopMovingOrSizing() end)

        f.title = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        f.title:SetPoint("TOP", f, "TOP", 0, -52)
        ns.UI:SetActiveColor(f.title)
        f.text = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        f.text:SetPoint("TOP", f.title, "BOTTOM", 0, -6)
        f.text:SetTextColor(0.75, 0.78, 0.70)
        f.box = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
        f.box:SetAutoFocus(false)
        f.box:SetSize(270, 22)
        f.box:SetPoint("TOP", f.text, "BOTTOM", 4, -14)
        f.err = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        f.err:SetPoint("TOP", f.box, "BOTTOM", -4, -6)
        f.err:SetTextColor(0.90, 0.45, 0.40)
        local function Submit()
            if type(f.onAccept) ~= "function" then
                f:Hide()
                return
            end
            local ok, err = f.onAccept(f.box:GetText() or "")
            if ok then
                f:Hide()
            else
                f.err:SetText(err or "")
                f.box:SetFocus()
            end
        end
        f.accept = ns.UI.CreateButton(f, "OK", 130, 28)
        f.accept:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -8, 16)
        f.accept:SetScript("OnClick", Submit)
        f.text:SetWidth(320)
        f.cancel = ns.UI.CreateButton(f, "Abbrechen", 130, 28)
        f.cancel:SetLook("plain")
        f.cancel:SetPoint("BOTTOMLEFT", f, "BOTTOM", 8, 16)
        f.cancel:SetScript("OnClick", function() f:Hide() end)
        f.box:SetScript("OnEnterPressed", Submit)
        f.box:SetScript("OnEscapePressed", function() f:Hide() end)
        f.box:SetScript("OnTextChanged", function() f.err:SetText("") end)
        f:SetScript("OnHide", function(self) self.box:ClearFocus() end)
        if type(UISpecialFrames) == "table" then
            table.insert(UISpecialFrames, "AeternumInputDialog" .. dialogId)
        end
        inputDialogs[dialogId] = f
    end
    local f = inputDialogs[dialogId]
    local width = opts.width or 360
    f:SetWidth(width)
    f.text:SetWidth(width - 40)
    f.title:SetText(opts.title or "")
    f.text:SetText(opts.text or "")
    f.accept.label:SetText(opts.accept or "OK")
    f.cancel.label:SetText(opts.cancel or "Abbrechen")
    f.box:SetMaxLetters(opts.maxLetters or 40)
    f.box:SetText(opts.initialText or "")
    f.err:SetText("")
    f.onAccept = opts.onAccept
    if opts.noBox then
        -- reine Ja/Nein-Abfrage ohne Eingabefeld
        f.box:Hide()
        local th, xh = tonumber(f.title:GetStringHeight()), tonumber(f.text:GetStringHeight())
        f:SetHeight(math.ceil(52 + (th and th > 0 and th or 18) + 8 + (xh and xh > 0 and xh or 28) + 22 + 28 + 16))
        f:Show()
        f:Raise()
    else
        f.box:Show()
        f:SetHeight(200)
        f:Show()
        f:Raise()
        f.box:SetFocus()
        if opts.initialText and opts.initialText ~= "" and type(f.box.SetCursorPosition) == "function" then
            f.box:SetCursorPosition(#opts.initialText)
        end
    end
end

-- Seitenmenü mit großen Buttons (Symbol im goldenen Rahmen + Name).
-- items: { { id = , text = , icon = } ... }; liefert das Menü-Frame mit :SetActive(id)
function ns.UI:CreateSideMenu(parent, items, width, onSelect)
    local WHITE = "Interface\\Buttons\\WHITE8x8"
    local menu = CreateFrame("Frame", nil, parent)
    menu:SetWidth(width)
    menu.bg = menu:CreateTexture(nil, "BACKGROUND")
    menu.bg:SetTexture(WHITE)
    menu.bg:SetVertexColor(0.08, 0.10, 0.09, 1)
    menu.bg:SetAllPoints(menu)
    menu.buttons = {}
    for i, item in ipairs(items) do
        local b = CreateFrame("Button", nil, menu)
        b:SetSize(width, 58)
        b:SetPoint("TOPLEFT", menu, "TOPLEFT", 0, -(i - 1) * 62)
        b:RegisterForClicks("LeftButtonUp")
        b.bg = b:CreateTexture(nil, "BACKGROUND")
        b.bg:SetTexture(WHITE)
        b.bg:SetAllPoints(b)
        b.line = b:CreateTexture(nil, "BORDER")
        b.line:SetTexture(WHITE)
        b.line:SetHeight(2)
        b.line:SetPoint("BOTTOMLEFT")
        b.line:SetPoint("BOTTOMRIGHT")
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(WHITE)
        hl:SetVertexColor(1, 1, 1, 0.08)
        hl:SetAllPoints(b)
        b.icon = b:CreateTexture(nil, "ARTWORK", nil, 2)
        b.icon:SetSize(34, 34)
        b.icon:SetPoint("LEFT", b, "LEFT", 14, 0)
        b.icon:SetTexture(item.icon)
        b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        b.frame = b:CreateTexture(nil, "ARTWORK", nil, 3)
        b.frame:SetTexture("Interface\\AddOns\\Aeternum\\Media\\icon_frame.tga")
        b.frame:SetSize(40, 40)
        b.frame:SetPoint("CENTER", b.icon, "CENTER", 0, 0)
        b.label = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        b.label:SetPoint("LEFT", b.icon, "RIGHT", 14, 0)
        b.label:SetText(item.text)
        b.id = item.id
        b:SetScript("OnClick", function(self)
            menu:SetActive(self.id)
            if type(onSelect) == "function" then
                onSelect(self.id)
            end
        end)
        menu.buttons[item.id] = b
    end
    function menu:SetActive(id)
        for key, b in pairs(self.buttons) do
            local active = key == id
            b.bg:SetVertexColor(active and 0.25 or 0.14, active and 0.31 or 0.17, active and 0.26 or 0.16, 1)
            b.line:SetVertexColor(0.66, 0.70, 0.58, active and 1 or 0)
            b.label:SetTextColor(active and 1 or 0.80, active and 0.82 or 0.82, active and 0.30 or 0.74)
            b.icon:SetAlpha(active and 1 or 0.75)
        end
    end
    return menu
end

-- Klassen der Gilde als Auswahlfeld
function ns.UI:CreateClassDropdown(parent, width, initial, onChange)
    local function Options()
        local roster = ns:GetRoster()
        local list, seen = {}, {}
        for name, token in pairs(roster.class) do
            if not seen[token] then
                seen[token] = true
                local r, g, b = ns:GetClassColor(token, nil, 0.87, 0.89, 0.83)
                list[#list + 1] = {
                    key = token,
                    label = (type(LOCALIZED_CLASS_NAMES_MALE) == "table" and LOCALIZED_CLASS_NAMES_MALE[token]) or roster.classLocal[name] or token,
                    r = r, g = g, b = b,
                }
            end
        end
        table.sort(list, function(x, y)
            return ns:LowerUTF8(x.label) < ns:LowerUTF8(y.label)
        end)
        return list
    end
    return ns.UI:CreateDropdown(parent, width, "Alle Klassen", initial, Options, onChange)
end

local function EnsureSpecialFrame()
    if type(UISpecialFrames) ~= "table" then
        return
    end
    for _, name in ipairs(UISpecialFrames) do
        if name == FRAME_NAME then
            return
        end
    end
    table.insert(UISpecialFrames, FRAME_NAME)
end

local function SavePosition()
    if not mainFrame then
        return
    end
    local point, _, relativePoint, x, y = mainFrame:GetPoint()
    if type(AeternumDB) == "table" and point then
        AeternumDB.point = {
            point = point,
            relativePoint = relativePoint or point,
            x = math.floor((x or 0) + 0.5),
            y = math.floor((y or 0) + 0.5),
        }
    end
end

-- Ohne Menüsymbole ist die Leiste schmaler und das ganze Fenster entsprechend schmaler
local function WidthOffset()
    return SidebarW() - SIDEBAR_W
end

local function ClampSize(width, height)
    local off = WidthOffset()
    width = math.max(MIN_FRAME_WIDTH + off, math.min(MAX_FRAME_WIDTH + off, tonumber(width) or (FRAME_WIDTH + off)))
    height = math.max(MIN_FRAME_HEIGHT, math.min(MAX_FRAME_HEIGHT, tonumber(height) or FRAME_HEIGHT))
    return math.floor(width + 0.5), math.floor(height + 0.5)
end

local function SaveSize()
    if not mainFrame or type(AeternumDB) ~= "table" then
        return
    end
    local width, height = ClampSize(mainFrame:GetWidth(), mainFrame:GetHeight())
    AeternumDB.size = { w = width, h = height }
end

local function ApplySavedSize()
    if not mainFrame then
        return
    end
    local saved = type(AeternumDB) == "table" and AeternumDB.size or nil
    if type(saved) == "table" then
        mainFrame:SetSize(ClampSize(saved.w, saved.h))
    else
        mainFrame:SetSize(FRAME_WIDTH + WidthOffset(), FRAME_HEIGHT)
    end
end

local function ApplyResizeBounds()
    local off = WidthOffset()
    if type(mainFrame.SetResizeBounds) == "function" then
        mainFrame:SetResizeBounds(MIN_FRAME_WIDTH + off, MIN_FRAME_HEIGHT, MAX_FRAME_WIDTH + off, MAX_FRAME_HEIGHT)
    else
        if type(mainFrame.SetMinResize) == "function" then
            mainFrame:SetMinResize(MIN_FRAME_WIDTH + off, MIN_FRAME_HEIGHT)
        end
        if type(mainFrame.SetMaxResize) == "function" then
            mainFrame:SetMaxResize(MAX_FRAME_WIDTH + off, MAX_FRAME_HEIGHT)
        end
    end
end

function ns.UI:SetMenuIcons(enabled)
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    local oldW = SidebarW()
    if enabled then
        AeternumDB.menuIcons = nil
    else
        AeternumDB.menuIcons = false
    end
    if mainFrame then
        local delta = SidebarW() - oldW
        ApplyResizeBounds()
        if delta ~= 0 then
            mainFrame:SetWidth(mainFrame:GetWidth() + delta)
            SaveSize()
        end
    end
    self:ApplyMenuLayout()
end

local function ApplySavedPosition()
    if not mainFrame then
        return
    end

    mainFrame:ClearAllPoints()
    local saved = type(AeternumDB) == "table" and AeternumDB.point or nil
    if type(saved) == "table" and type(saved.point) == "string" and type(saved.x) == "number" and type(saved.y) == "number" then
        local relPoint = type(saved.relativePoint) == "string" and saved.relativePoint or saved.point
        mainFrame:SetPoint(saved.point, UIParent, relPoint, saved.x, saved.y)
    else
        mainFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
end

local function CreateDivider(parent, anchorPoint, x1, y1, anchorPoint2, x2, y2)
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetTexture("Interface\\Buttons\\WHITE8x8")
    line:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    line:SetHeight(ns:PixelSize(line))
    line:SetPoint(anchorPoint, parent, anchorPoint, x1, y1)
    line:SetPoint(anchorPoint2, parent, anchorPoint2, x2, y2)
    return line
end

local function StyleTabButton(btn, isActive)
    -- Senkrechte Leiste: aktiver Eintrag heller mit deutlichem Strich links
    btn.topBorder:SetVertexColor(0, 0, 0, 0)
    btn.rightBorder:SetVertexColor(0, 0, 0, 0)
    btn.bottomBorder:SetVertexColor(0, 0, 0, 0)
    btn.leftBorder:SetWidth(Snap(btn, 3))
    -- Emblem (Mitglieder) wie im Terminplaner: aktiv heller als inaktiv
    if btn.embGlow then
        btn.embGlow:SetAlpha(isActive and 0.3 or 0.22)
        btn.emb:SetAlpha(isActive and 1 or 0.75)
        btn.icon:SetAlpha(isActive and 1 or 0.75)
    end
    if isActive then
        btn.bg:SetVertexColor(0.30, 0.34, 0.31, 1)
        btn.leftBorder:SetVertexColor(0.66, 0.70, 0.58, 1)
        ns.UI:SetActiveColor(btn.label)
    else
        btn.bg:SetVertexColor(0.14, 0.17, 0.16, 1)
        btn.leftBorder:SetVertexColor(0, 0, 0, 0)
        btn.label:SetTextColor(0.84, 0.87, 0.80)
    end
end

local function CreateTabButton(parent, mod)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetHeight(Snap(parent, TAB_BTN_HEIGHT))
    btn:SetWidth(Snap(parent, SidebarW() - 12))

    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetTexture("Interface\\Buttons\\WHITE8x8")
    btn.bg:SetAllPoints(btn)

    local function Edge()
        local t = btn:CreateTexture(nil, "BORDER")
        t:SetTexture("Interface\\Buttons\\WHITE8x8")
        return t
    end
    btn.topBorder = Edge()
    btn.topBorder:SetHeight(ns:PixelSize(btn.topBorder))
    btn.topBorder:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    btn.topBorder:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)

    btn.bottomBorder = Edge()
    btn.bottomBorder:SetHeight(ns:PixelSize(btn.bottomBorder))
    btn.bottomBorder:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    btn.bottomBorder:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    btn.leftBorder = Edge()
    btn.leftBorder:SetWidth(Snap(btn, 3))
    btn.leftBorder:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    btn.leftBorder:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)

    btn.rightBorder = Edge()
    btn.rightBorder:SetWidth(ns:PixelSize(btn.rightBorder))
    btn.rightBorder:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    btn.rightBorder:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    local highlight = btn:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetTexture("Interface\\Buttons\\WHITE8x8")
    highlight:SetVertexColor(1, 1, 1, 0.08)
    highlight:SetAllPoints(btn)

    btn.icon = btn:CreateTexture(nil, "ARTWORK", nil, 2)
    btn.icon:SetSize(TAB_ICON_SIZE, TAB_ICON_SIZE)
    btn.icon:SetPoint("LEFT", btn, "LEFT", 12, 0)
    btn.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    if mod.id == "members" then
        -- Gildenemblem (transparent) auf dunklem Logo-Hintergrund, wie im Terminplaner
        btn.icon:SetTexture("Interface\\Buttons\\WHITE8x8")
        btn.icon:SetVertexColor(0.19, 0.22, 0.21, 1)
        btn.icon:SetTexCoord(0, 1, 0, 1)
        btn.emb = btn:CreateTexture(nil, "ARTWORK", nil, 2)
        btn.emb:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Emblem.tga")
        btn.emb:SetSize(TAB_ICON_SIZE * 0.88, TAB_ICON_SIZE * 0.88)
        btn.emb:SetPoint("CENTER", btn.icon, "CENTER", 0, 0)
        btn.embGlow = btn:CreateTexture(nil, "ARTWORK", nil, 3)
        btn.embGlow:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Emblem.tga")
        btn.embGlow:SetSize(TAB_ICON_SIZE * 0.88, TAB_ICON_SIZE * 0.88)
        btn.embGlow:SetPoint("CENTER", btn.icon, "CENTER", 0, 0)
        btn.embGlow:SetBlendMode("ADD")
        btn.embGlow:SetAlpha(0.19)
    else
        btn.icon:SetTexture(mod.icon or TAB_ICONS[mod.id] or "Interface\\Icons\\INV_Misc_QuestionMark")
    end
    -- goldener 3D-Rahmen um das Symbol (Media\icon_frame.tga, Rand 3/34 der Symbolgröße)
    btn.iconFrame = btn:CreateTexture(nil, "ARTWORK", nil, 3)
    btn.iconFrame:SetTexture("Interface\\AddOns\\Aeternum\\Media\\icon_frame.tga")
    btn.iconFrame:SetSize(TAB_ICON_SIZE * 40 / 34, TAB_ICON_SIZE * 40 / 34)
    btn.iconFrame:SetPoint("CENTER", btn.icon, "CENTER", 0, 0)

    btn.label = btn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    btn.label:SetPoint("LEFT", btn.icon, "RIGHT", 10, 0)
    btn.label:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
    btn.label:SetJustifyH("LEFT")
    btn.label:SetWordWrap(false)
    btn.label:SetText(mod.title)

    btn.moduleId = mod.id
    btn:SetScript("OnClick", function()
        ns.UI:SelectTab(mod.id)
    end)

    -- Flächen und Kanten nicht am Pixelraster ausrichten: beim Verschieben des Fensters flackern sie sonst leicht
    for _, region in ipairs({ btn:GetRegions() }) do
        if type(region.SetSnapToPixelGrid) == "function" then
            pcall(region.SetSnapToPixelGrid, region, false)
            if type(region.SetTexelSnappingBias) == "function" then
                pcall(region.SetTexelSnappingBias, region, 0)
            end
        end
    end

    StyleTabButton(btn, false)
    return btn
end

function ns.UI:SetHeaderStats(tabId, text)
    if type(tabId) ~= "string" or tabId == "" then
        return
    end
    headerStatsByTab[tabId] = type(text) == "string" and text or ""
    if statsText and activeTabId == tabId then
        statsText:SetText(headerStatsByTab[tabId])
    end
end

-- Tabs mit mod.visible (Funktion) werden nur angezeigt, wenn sie true liefert; Menü neu anordnen
function ns.UI:RefreshTabVisibility()
    if not mainFrame or not tabLayout.top then
        return
    end
    local function Shown(btn)
        local mod = modulesById[btn.moduleId]
        if mod and type(mod.visible) == "function" then
            local ok, res = pcall(mod.visible)
            return ok and res and true or false
        end
        return true
    end
    -- Tabs mit mod.badge (Funktion): Anzahl in Klammern hinter dem Namen
    local sig = {}
    for _, btn in ipairs(tabButtons) do
        local mod = modulesById[btn.moduleId]
        if mod and type(mod.badge) == "function" and not mod.gear then
            local ok, n = pcall(mod.badge)
            n = (ok and type(n) == "number" and n > 0) and n or 0
            sig[#sig + 1] = n
            if btn.badgeShown ~= n then
                btn.badgeShown = n
                btn.label:SetText(n > 0 and (mod.title .. " (" .. n .. ")") or mod.title)
            end
        end
        sig[#sig + 1] = Shown(btn) and 1 or 0
    end
    -- nichts geändert (Sichtbarkeit, Zahlen, Größe der Leiste): Anordnung nicht neu setzen
    local key = table.concat(sig, ",")
    if key == tabLayout.sig and activeTabId == tabLayout.activeSeen then
        return
    end
    tabLayout.sig, tabLayout.activeSeen = key, activeTabId
    local y = SIDEBAR_TOP + 2
    for _, btn in ipairs(tabLayout.top) do
        btn:ClearAllPoints()
        if Shown(btn) then
            btn:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", Snap(mainFrame, 18), -Snap(mainFrame, y))
            btn:Show()
            y = y + TAB_BTN_HEIGHT + TAB_BTN_GAP
        else
            btn:Hide()
        end
    end
    local by = SIDEBAR_BOTTOM + 6
    if tabLayout.gear then
        tabLayout.gear:ClearAllPoints()
        tabLayout.gear:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", Snap(mainFrame, 18), Snap(mainFrame, by))
        by = by + TAB_BTN_HEIGHT + TAB_BTN_GAP
    end
    for i = #tabLayout.bottom, 1, -1 do
        local btn = tabLayout.bottom[i]
        btn:ClearAllPoints()
        if Shown(btn) then
            btn:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", Snap(mainFrame, 18), Snap(mainFrame, by))
            btn:Show()
            by = by + TAB_BTN_HEIGHT + TAB_BTN_GAP
        else
            btn:Hide()
        end
    end
    -- aktiver Tab nicht mehr sichtbar: zurück zum ersten Tab
    local active = activeTabId and modulesById[activeTabId]
    if active and type(active.visible) == "function" then
        local ok, res = pcall(active.visible)
        if not (ok and res) then
            self:SelectTab(ns.Modules[1] and ns.Modules[1].id)
        end
    end
end

function ns.UI:SelectTab(id)
    if not mainFrame or #ns.Modules == 0 then
        return
    end

    local targetMod = modulesById[id] or ns.Modules[1]
    if not targetMod then
        return
    end

    if activeTabId and moduleFrames[activeTabId] then
        moduleFrames[activeTabId]:Hide()
    end

    for _, btn in ipairs(tabButtons) do
        StyleTabButton(btn, btn.moduleId == targetMod.id)
    end

    local targetFrame = moduleFrames[targetMod.id]
    if targetFrame then
        targetFrame:Show()
    end

    activeTabId = targetMod.id
    if type(AeternumDB) == "table" and not targetMod.gear then
        AeternumDB.lastTab = targetMod.id
    end

    if statsText then
        statsText:SetText(headerStatsByTab[targetMod.id] or "")
    end

    if mainFrame:IsShown() and type(targetMod.OnShow) == "function" then
        targetMod.OnShow()
    end
end

function ns.UI:InitMainFrame()
    if mainFrame then
        return mainFrame
    end

    local template = BackdropTemplateMixin and "BackdropTemplate" or nil
    mainFrame = CreateFrame("Frame", FRAME_NAME, UIParent, template)
    mainFrame:SetFrameStrata("DIALOG")
    mainFrame:SetMovable(true)
    mainFrame:SetResizable(true)
    ApplyResizeBounds()
    mainFrame:SetClampedToScreen(true)
    mainFrame:EnableMouse(true)
    mainFrame:Hide()

    if type(mainFrame.SetBackdrop) == "function" then
        mainFrame:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            tile = true,
            tileSize = 32,
            insets = { left = 0, right = 0, top = 0, bottom = 0 },
        })
        mainFrame:SetBackdropColor(0.19, 0.23, 0.22, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(mainFrame, 0.19, 0.23, 0.22)
    end

    -- Äußerer Rahmen als vier Linien-Texturen statt Backdrop-Kante: ohne Pixel-Snapping,
    -- damit er beim Verschieben nicht flackert oder verschwindet
    do
        local function EdgeLine()
            local t = mainFrame:CreateTexture(nil, "OVERLAY", nil, 7)
            t:SetTexture("Interface\\Buttons\\WHITE8x8")
            t:SetVertexColor(0.49, 0.54, 0.47, 1)
            return t
        end
        local top, bottom, left, right = EdgeLine(), EdgeLine(), EdgeLine(), EdgeLine()
        local px = ns:PixelSize(top)
        ns:PixelSize(bottom); ns:PixelSize(left); ns:PixelSize(right)
        top:SetHeight(px)
        top:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 0, 0)
        top:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", 0, 0)
        bottom:SetHeight(px)
        bottom:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", 0, 0)
        bottom:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", 0, 0)
        left:SetWidth(px)
        left:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 0, 0)
        left:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", 0, 0)
        right:SetWidth(px)
        right:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", 0, 0)
        right:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", 0, 0)
    end

    ApplySavedSize()
    ApplySavedPosition()
    EnsureSpecialFrame()

    local header = CreateFrame("Frame", nil, mainFrame)
    header:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 12, -12)
    header:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -12, -12)
    header:SetHeight(32)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function()
        mainFrame:StartMoving()
    end)
    header:SetScript("OnDragStop", function()
        mainFrame:StopMovingOrSizing()
        SavePosition()
        ApplySavedPosition()
    end)

    local headerBg = header:CreateTexture(nil, "BACKGROUND")
    headerBg:SetAllPoints(header)
    headerBg:SetTexture("Interface\\Buttons\\WHITE8x8")
    headerBg:SetVertexColor(0.11, 0.13, 0.13, ns.UI:GetOpacity())
    ns.UI.headerBg = headerBg

    local headerLine = header:CreateTexture(nil, "BORDER")
    headerLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    headerLine:SetVertexColor(0.72, 0.77, 0.63, 0.55)
    headerLine:SetHeight(ns:PixelSize(headerLine))
    headerLine:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 0)
    headerLine:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 0)

    local titleIcon = header:CreateTexture(nil, "ARTWORK")
    titleIcon:SetSize(26, 26)
    titleIcon:SetPoint("LEFT", header, "LEFT", 8, 0)
    titleIcon:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Logo.tga")

    local titleText = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    titleText:SetPoint("LEFT", titleIcon, "RIGHT", 8, 0)
    titleText:SetText("Aeternum")
    do
        -- fett (Outline) und einen Tick größer als vorher
        ns:SetScaledFont(titleText, 18, "OUTLINE")
    end
    titleText:SetTextColor(0.93, 0.94, 0.89)

    local guildText = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    guildText:SetPoint("BOTTOMLEFT", titleText, "BOTTOMRIGHT", 5, 1)
    guildText:SetText("– " .. ns.GUILD_NAME)
    do
        ns:SetScaledFont(guildText, 14, "")
    end
    guildText:SetTextColor(0.66, 0.70, 0.58)

    local versionText = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    versionText:SetPoint("BOTTOMLEFT", guildText, "BOTTOMRIGHT", 6, 0)
    versionText:SetTextColor(0.55, 0.59, 0.50)
    local ver = ns:GetVersion()
    versionText:SetText(ver ~= "" and ver or "dev")

    statsText = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    statsText:SetPoint("RIGHT", header, "RIGHT", -38, 0)
    statsText:SetJustifyH("RIGHT")
    statsText:SetTextColor(0.87, 0.89, 0.83)

    local closeBtn = CreateFrame("Button", nil, mainFrame, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -8, -10)
    closeBtn:SetFrameLevel(header:GetFrameLevel() + 5)

    -- Hauptmenü senkrecht links
    local tabStrip = mainFrame:CreateTexture(nil, "BACKGROUND", nil, 1)
    tabStrip:SetTexture("Interface\\Buttons\\WHITE8x8")
    tabStrip:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 12, -44)
    tabStrip:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", 12, SIDEBAR_BOTTOM)
    tabStrip:SetWidth(SidebarW())
    tabStripTex = tabStrip
    tabStrip:SetVertexColor(0.11, 0.13, 0.13, ns.UI:GetOpacity())
    ns.UI.tabStripBg = tabStrip

    local stripLine = mainFrame:CreateTexture(nil, "BORDER")
    stripLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    stripLine:SetVertexColor(0.72, 0.77, 0.63, 0.55)
    stripLine:SetWidth(ns:PixelSize(stripLine))
    stripLine:SetPoint("TOPLEFT", tabStrip, "TOPRIGHT", 0, 0)
    stripLine:SetPoint("BOTTOMLEFT", tabStrip, "BOTTOMRIGHT", 0, 0)

    local contentContainer = CreateFrame("Frame", nil, mainFrame)
    contentContainer:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 12 + SidebarW() + 10, -52)
    contentContainer:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -16, 38)
    contentFrame = contentContainer

    local gearBtn = nil
    local bottomBtns = {} -- Einträge mit bottom = true stehen unten, direkt über den Einstellungen
    for _, mod in ipairs(ns.Modules) do
        local tabBtn = CreateTabButton(mainFrame, mod)
        if mod.gear then
            gearBtn = tabBtn
            tabBtn.label:SetText("Einstellungen")
        elseif mod.bottom then
            table.insert(bottomBtns, tabBtn)
        else
            table.insert(tabButtons, tabBtn)
        end

        local child = CreateFrame("Frame", nil, contentContainer)
        child:SetAllPoints(contentContainer)
        child:Hide()

        moduleFrames[mod.id] = child
        modulesById[mod.id] = mod
        mod.Build(child)
    end

    tabLayout.top = {}
    for _, tabBtn in ipairs(tabButtons) do
        table.insert(tabLayout.top, tabBtn)
    end
    -- unten angeordnete Einträge: der erste in der Modulreihenfolge steht am weitesten oben
    tabLayout.bottom = bottomBtns
    tabLayout.gear = gearBtn
    for i = #bottomBtns, 1, -1 do
        table.insert(tabButtons, bottomBtns[i])
    end
    if gearBtn then
        table.insert(tabButtons, gearBtn)
    end
    ns.UI:RefreshTabVisibility()
    ns.UI:ApplyMenuLayout()

    CreateDivider(mainFrame, "BOTTOMLEFT", 16, 34, "BOTTOMRIGHT", -16, 34)

    local footerStatus = mainFrame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    footerStatus:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", 20, 12)
    footerStatus:SetTextColor(0.75, 0.78, 0.70)
    footerStatus:SetText("Datenstand: " .. ns:GetDataUpdatedAtDisplay())

    local schemaVersion = ns:GetDataSchemaVersion()
    if type(schemaVersion) == "number" and schemaVersion > ns.SUPPORTED_SCHEMA_VERSION then
        local updateWarn = mainFrame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        updateWarn:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -32, 12)
        updateWarn:SetTextColor(1, 0.25, 0.25)
        updateWarn:SetText("Addon-Update erforderlich")
    end

    local grip = CreateFrame("Button", nil, mainFrame)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -6, 6)
    grip:SetFrameLevel(mainFrame:GetFrameLevel() + 10)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then
            mainFrame:StartSizing("BOTTOMRIGHT")
        end
    end)
    grip:SetScript("OnMouseUp", function()
        mainFrame:StopMovingOrSizing()
        SaveSize()
        SavePosition()
        ApplySavedSize()
        ApplySavedPosition()
    end)

    mainFrame:SetScript("OnShow", function()
        if statsText and activeTabId then
            statsText:SetText(headerStatsByTab[activeTabId] or "")
        end
        local mod = modulesById[activeTabId] or ns.Modules[1]
        if mod and type(mod.OnShow) == "function" then
            mod.OnShow()
        end
    end)

    local initialTab = type(AeternumDB) == "table" and AeternumDB.lastTab or nil
    if #ns.Modules > 0 then
        self:SelectTab(initialTab)
        self:RefreshTabVisibility()
    end

    return mainFrame
end

function ns.UI:ToggleMainFrame()
    if not mainFrame then
        self:InitMainFrame()
    end
    if not mainFrame then
        return
    end

    if mainFrame:IsShown() then
        mainFrame:Hide()
    else
        mainFrame:Show()
    end
end

local searchMeasureFS

-- Einheitliche Breite der Suchfelder (Mitglieder/Handwerker): breitester Beispieltext
function ns.UI:GetSearchBoxWidth(parent)
    if not searchMeasureFS then
        local owner = mainFrame or parent or UIParent
        searchMeasureFS = owner:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
        searchMeasureFS:Hide()
    end
    local widest = 0
    for _, text in ipairs({ "Name, Discord, Rolle...", "Name, Beruf, Spez..." }) do
        searchMeasureFS:SetText(text)
        local w = tonumber(searchMeasureFS:GetStringWidth())
        if w and w > widest then
            widest = w
        end
    end
    return math.max(130, math.ceil(widest) + 22)
end

ns:RegisterUIReset(function()
    ns.UI:ApplyOpacity()
    ns.UI:ResetPosition()
end)

-- Hauptfenster öffnen (nicht umschalten) und einen Reiter wählen
function ns.UI:OpenTab(id)
    if not mainFrame then
        self:InitMainFrame()
    end
    if not mainFrame then
        return
    end
    if not mainFrame:IsShown() then
        mainFrame:Show()
    end
    self:SelectTab(id)
end

function ns.UI:OpenSettings()
    if not mainFrame then
        self:InitMainFrame()
    end
    if not mainFrame then
        return
    end
    if not mainFrame:IsShown() then
        mainFrame:Show()
    end
    self:SelectTab("settings")
end

function ns.UI:ResetPosition()
    if type(AeternumDB) == "table" then
        AeternumDB.point = nil
        AeternumDB.size = nil
    end
    if mainFrame then
        ApplySavedSize()
        ApplySavedPosition()
    end
end
