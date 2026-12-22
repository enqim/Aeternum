local _, ns = ...

-- Optionales, verschiebbares Ingame-Fenster "Aktuelle Gruppensuche"
-- Stilistisch angelehnt an Modules/ZoneMembers.lua, Daten über ns.GroupFinder.GetLiveEntries().

local GFW = {}
ns.GroupFinderWindow = GFW

local FRAME_NAME = "AeternumGroupFinderWindow"
local WIDTH = 310
local HEADER_H = 30
local SUBBAR_H = 22
local ROW_H = 34
local MAX_ROWS = 8
local LIST_TOP = 6 + HEADER_H + SUBBAR_H + 4
local PAD_BOTTOM = 8
local DEFAULT_X = 160
local DEFAULT_Y = 120

local frame
local titleText
local collapseBtn
local subBar
local filterBtn
local filterText
local emptyText
local scrollBar
local rows = {}
local entries = {}
local offset = 0
local settingBar = false
local autoHiding = false
local refreshPending = false
local sessionStarted = false
local enteredWorld = false
local manualOpen = false
local dismissedKeys = {}

local function EntryKey(e)
    return (e.kind or "") .. ":" .. (e.leader or "")
end

local function HasUndismissed(list)
    for _, e in ipairs(list) do
        if not dismissedKeys[EntryKey(e)] then
            return true
        end
    end
    return false
end

local function MarkDismissed(list)
    dismissedKeys = {}
    for _, e in ipairs(list) do
        dismissedKeys[EntryKey(e)] = true
    end
end

local function Style(fs, size)
    ns:SetScaledFont(fs, size)
    return fs
end

local function PinTopLeft()
    local left, top = frame:GetLeft(), frame:GetTop()
    if not left or not top then
        return
    end
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
end

local function InInstance()
    if type(IsInInstance) ~= "function" then
        return false
    end
    return (IsInInstance()) and true or false
end

local function DrawIcon(b, kind)
    local canRotate = type(b.bars[1].SetRotation) == "function"
    for i = 1, 2 do
        b.bars[i]:SetShown(canRotate)
    end
    b.fallback:SetShown(not canRotate)
    if not canRotate then
        b.fallback:SetText(kind == "close" and "x" or (kind == "up" and "^" or "v"))
        return
    end
    local rad = math.rad
    if kind == "close" then
        b.bars[1]:SetPoint("CENTER", b, "CENTER", 0, 0)
        b.bars[2]:SetPoint("CENTER", b, "CENTER", 0, 0)
        b.bars[1]:SetRotation(rad(45))
        b.bars[2]:SetRotation(rad(-45))
    elseif kind == "up" then
        b.bars[1]:SetPoint("CENTER", b, "CENTER", -3, 0)
        b.bars[2]:SetPoint("CENTER", b, "CENTER", 3, 0)
        b.bars[1]:SetSize(8, 2)
        b.bars[2]:SetSize(8, 2)
        b.bars[1]:SetRotation(rad(45))
        b.bars[2]:SetRotation(rad(-45))
    else
        b.bars[1]:SetPoint("CENTER", b, "CENTER", -3, 0)
        b.bars[2]:SetPoint("CENTER", b, "CENTER", 3, 0)
        b.bars[1]:SetSize(8, 2)
        b.bars[2]:SetSize(8, 2)
        b.bars[1]:SetRotation(rad(-45))
        b.bars[2]:SetRotation(rad(45))
    end
end

local function ResetBarSizes(b)
    b.bars[1]:ClearAllPoints()
    b.bars[2]:ClearAllPoints()
    b.bars[1]:SetSize(12, 2)
    b.bars[2]:SetSize(12, 2)
end

local function IsCollapsed()
    return type(AeternumDB) == "table" and AeternumDB.lfgWinCollapsed == true
end

function GFW:GetAuto()
    return not (type(AeternumDB) == "table" and AeternumDB.lfgWinAuto == false)
end

function GFW:GetLevelOnly()
    return type(AeternumDB) == "table" and AeternumDB.lfgWinLevelOnly == true
end

function GFW:SetWanted(wanted)
    if type(AeternumDB) ~= "table" then
        return
    end
    if wanted then
        AeternumDB.lfgWinOpen = true
    else
        AeternumDB.lfgWinOpen = nil
    end
end

function GFW:ShowInfo(anchor, point)
    if not anchor or not GameTooltip then
        return
    end
    GameTooltip:SetOwner(anchor, point or "ANCHOR_RIGHT")
    GameTooltip:AddLine("Aktuelle Gruppensuche", 1, 0.82, 0)
    GameTooltip:AddLine("Zeigt laufende Gruppen- und Spielersuchen der Gilde live in einem kompakten Fenster.", 0.85, 0.87, 0.82, true)
    GameTooltip:AddLine(" ", 1, 1, 1)
    GameTooltip:AddLine("Filter: Alle Suchen oder nur für deinen Levelbereich.", 0.75, 0.78, 0.70, true)
    GameTooltip:AddLine("Linksklick: Gruppensuche öffnen · Rechtsklick: Anflüstern.", 0.75, 0.78, 0.70, true)
    GameTooltip:AddLine("Automatisch anzeigen: erscheint nur, sobald eine passende Suche vorliegt.", 0.75, 0.78, 0.70, true)
    GameTooltip:AddLine("Ein-/Ausblenden: Rechtsklick auf den Minimap-Button.", 0.75, 0.78, 0.70, true)
    GameTooltip:Show()
end

function GFW:HideInfo()
    if GameTooltip then
        GameTooltip:Hide()
    end
end

local function UpdateFilterLabel()
    if not filterText then
        return
    end
    if GFW:GetLevelOnly() then
        filterText:SetText("Filter: Mein Level")
        filterText:SetTextColor(1, 0.82, 0.30)
    else
        filterText:SetText("Filter: Alle")
        filterText:SetTextColor(0.80, 0.82, 0.76)
    end
end

local function FormatRange(e)
    if e.max and e.max > 0 then
        if e.min and e.min > 0 and e.min ~= e.max then
            return string.format(" (%d-%d)", e.min, e.max)
        end
        return string.format(" (%d)", e.max)
    end
    return ""
end

local function ShowRowTooltip(row, e)
    if not GameTooltip or not e then
        return
    end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    local kindTag = (e.kind == "group") and "Gruppe" or "Einzelspieler"
    GameTooltip:AddLine(kindTag .. ": " .. (e.activity or "") .. FormatRange(e), 1, 0.82, 0)
    local whoLabel = (e.kind == "group") and "Leiter: " or "Spieler: "
    GameTooltip:AddLine(whoLabel .. (e.leaderColored or e.leader or ""), 0.90, 0.90, 0.92)
    if e.kind == "group" then
        if (e.memberIcons or "") ~= "" then
            GameTooltip:AddLine("Mitglieder: " .. e.memberIcons, 0.85, 0.87, 0.82)
        end
        if (e.needText or "") ~= "" then
            GameTooltip:AddLine(e.needText, 0.85, 0.87, 0.82)
        end
        if (e.applicants or 0) > 0 then
            GameTooltip:AddLine(string.format("Anmeldungen: %d", e.applicants), 0.72, 0.82, 0.65)
        end
        if e.applied then
            GameTooltip:AddLine("Du bist angemeldet.", 1, 0.82, 0.30)
        end
    else
        local rolePart = (e.roleIcons or "")
        local lvlPart = (e.level and e.level > 0) and ("Lv " .. e.level) or ""
        local line = rolePart .. ((rolePart ~= "" and lvlPart ~= "") and "  " or "") .. lvlPart
        if line ~= "" then
            GameTooltip:AddLine(line, 0.85, 0.87, 0.82)
        end
    end
    if (e.startText or "") ~= "" then
        GameTooltip:AddLine("Start: " .. e.startText, 1, 0.82, 0.30)
    end
    if (e.note or "") ~= "" then
        GameTooltip:AddLine("Hinweis: " .. e.note, 0.75, 0.78, 0.72, true)
    end
    GameTooltip:AddLine(" ", 1, 1, 1)
    GameTooltip:AddLine("Linksklick: Gruppensuche öffnen", 0.64, 0.67, 0.60)
    if not e.own then
        GameTooltip:AddLine("Rechtsklick: Spieler anflüstern", 0.64, 0.67, 0.60)
    end
    GameTooltip:Show()
end

local function CreateRow(i)
    local row = CreateFrame("Button", nil, frame)
    row:SetHeight(ROW_H)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints(row)
    row.bg:SetTexture("Interface\\Buttons\\WHITE8x8")

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(row)
    hl:SetColorTexture(1, 1, 1, 0.08)

    row.line1 = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    Style(row.line1, 11)
    row.line1:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -4)
    row.line1:SetPoint("TOPRIGHT", row, "TOPRIGHT", -6, -4)
    row.line1:SetJustifyH("LEFT")
    row.line1:SetWordWrap(false)

    row.line2 = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    Style(row.line2, 10)
    row.line2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 4)
    row.line2:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -6, 4)
    row.line2:SetJustifyH("LEFT")
    row.line2:SetWordWrap(false)

    row:SetScript("OnEnter", function(self)
        if self.entry then
            ShowRowTooltip(self, self.entry)
        end
    end)
    row:SetScript("OnLeave", function()
        GFW:HideInfo()
    end)
    row:SetScript("OnClick", function(self, button)
        local e = self.entry
        if not e then
            return
        end
        if button == "RightButton" then
            if not e.own and ns.GroupFinder and type(ns.GroupFinder.WhisperPlayer) == "function" then
                ns.GroupFinder.WhisperPlayer(e.leader)
            end
        else
            if ns.GroupFinder and type(ns.GroupFinder.Open) == "function" then
                ns.GroupFinder.Open()
            end
        end
    end)

    rows[i] = row
    return row
end

local function Render()
    if not frame or not ns.initialized then
        return
    end

    local collapsed = IsCollapsed()
    if collapseBtn then
        ResetBarSizes(collapseBtn)
        DrawIcon(collapseBtn, collapsed and "down" or "up")
    end

    if ns.GroupFinder and type(ns.GroupFinder.GetLiveEntries) == "function" then
        entries = ns.GroupFinder.GetLiveEntries(GFW:GetLevelOnly()) or {}
    else
        entries = {}
    end

    if titleText then
        if #entries > 0 then
            titleText:SetText(string.format("Gruppensuche (%d)", #entries))
        else
            titleText:SetText("Gruppensuche")
        end
    end
    UpdateFilterLabel()

    if collapsed then
        if subBar then
            subBar:Hide()
        end
        if emptyText then
            emptyText:Hide()
        end
        if scrollBar then
            scrollBar:Hide()
        end
        for _, r in ipairs(rows) do
            r:Hide()
        end
        frame:SetHeight(6 + HEADER_H + 6)
        return
    end

    if subBar then
        subBar:Show()
    end

    local total = #entries
    local maxOffset = math.max(0, total - MAX_ROWS)
    if offset > maxOffset then
        offset = maxOffset
    end
    if offset < 0 then
        offset = 0
    end

    local needScroll = total > MAX_ROWS
    local rightInset = needScroll and -12 or -6

    if total == 0 then
        for _, r in ipairs(rows) do
            r:Hide()
        end
        if emptyText then
            emptyText:SetText(GFW:GetLevelOnly() and "Keine Suchen für dein Level." or "Keine aktuellen Suchen.")
            emptyText:Show()
        end
        if scrollBar then
            scrollBar:Hide()
        end
        frame:SetHeight(LIST_TOP + ROW_H + PAD_BOTTOM)
        return
    end

    if emptyText then
        emptyText:Hide()
    end

    local visible = math.min(MAX_ROWS, total)
    for i = 1, visible do
        local e = entries[offset + i]
        local row = rows[i] or CreateRow(i)
        row.entry = e
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, -(LIST_TOP + (i - 1) * ROW_H))
        row:SetPoint("TOPRIGHT", frame, "TOPRIGHT", rightInset, -(LIST_TOP + (i - 1) * ROW_H))

        if e.own then
            row.bg:SetVertexColor(0.14, 0.22, 0.15, 0.55)
        elseif i % 2 == 0 then
            row.bg:SetVertexColor(0.13, 0.14, 0.15, 0.50)
        else
            row.bg:SetVertexColor(0.10, 0.11, 0.12, 0.28)
        end

        local tag = (e.kind == "group") and "|cffffd24d[G]|r " or "|cff8fd18f[S]|r "
        local startPart = (e.startText and e.startText ~= "") and ("  |cffffd24d" .. e.startText .. "|r") or ""
        local actText = tag .. (e.activity or "") .. FormatRange(e) .. startPart
        row.line1:SetText(actText)
        if e.inRange then
            row.line1:SetTextColor(0.92, 0.92, 0.94)
        else
            row.line1:SetTextColor(0.55, 0.56, 0.58)
        end

        local line2
        if e.kind == "group" then
            local parts = { e.leaderColored or e.leader or "" }
            if (e.memberIcons or "") ~= "" then
                parts[#parts + 1] = e.memberIcons
            end
            if (e.needText or "") ~= "" then
                parts[#parts + 1] = e.needText
            end
            if e.applied then
                parts[#parts + 1] = "|cffffd24d(Angemeldet)|r"
            end
            line2 = table.concat(parts, "  ")
        else
            local parts = { e.leaderColored or e.leader or "" }
            if (e.roleIcons or "") ~= "" then
                parts[#parts + 1] = e.roleIcons
            end
            if e.level and e.level > 0 then
                parts[#parts + 1] = "Lv " .. e.level
            end
            line2 = table.concat(parts, "  ")
        end
        row.line2:SetText(line2)
        if e.inRange then
            row.line2:SetTextColor(0.78, 0.80, 0.76)
        else
            row.line2:SetTextColor(0.50, 0.52, 0.50)
        end

        row:Show()
    end
    for i = visible + 1, #rows do
        rows[i]:Hide()
    end

    frame:SetHeight(LIST_TOP + visible * ROW_H + PAD_BOTTOM)

    if scrollBar then
        if needScroll then
            settingBar = true
            scrollBar:SetMinMaxValues(0, maxOffset)
            scrollBar:SetValue(offset)
            settingBar = false
            scrollBar:Show()
        else
            scrollBar:Hide()
        end
    end
end

local function Build()
    if frame then
        return
    end
    local tpl = BackdropTemplateMixin and "BackdropTemplate" or nil
    frame = CreateFrame("Frame", FRAME_NAME, UIParent, tpl)
    frame:SetWidth(WIDTH)
    frame:SetHeight(LIST_TOP + ROW_H + PAD_BOTTOM)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:EnableMouseWheel(true)
    if frame.SetBackdrop then
        frame:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Buttons\\WHITE8x8",
            edgeSize = 1,
        })
        frame:SetBackdropBorderColor(0.24, 0.24, 0.27, 1)
        frame:SetBackdropColor(0.09, 0.09, 0.10, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(frame, 0.09, 0.09, 0.10)
    end

    local pos = type(AeternumDB) == "table" and AeternumDB.lfgWinPos
    frame:ClearAllPoints()
    if type(pos) == "table" and pos[1] == "TOPLEFT" then
        frame:SetPoint("TOPLEFT", UIParent, pos[2], pos[3], pos[4])
    else
        frame:SetPoint("TOPLEFT", UIParent, "CENTER", DEFAULT_X, DEFAULT_Y)
    end

    -- Kopfzeile (identischer Stil zu ZoneMembers.lua)
    local header = CreateFrame("Frame", nil, frame, tpl)
    header:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, -6)
    header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -6)
    header:SetHeight(HEADER_H)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    header:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        PinTopLeft()
        local p, _, rp, x, y = frame:GetPoint()
        if type(AeternumDB) == "table" then
            AeternumDB.lfgWinPos = { p, rp, x, y }
        end
    end)

    local bg = header:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(header)
    bg:SetTexture("Interface\\Buttons\\WHITE8x8")
    bg:SetVertexColor(0.05, 0.05, 0.06, 1)

    local line = header:CreateTexture(nil, "BORDER")
    line:SetTexture("Interface\\Buttons\\WHITE8x8")
    line:SetVertexColor(0.24, 0.24, 0.27, 1)
    line:SetHeight(ns:PixelSize(line))
    line:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 0)
    line:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 0)

    local logo = header:CreateTexture(nil, "ARTWORK")
    logo:SetSize(22, 22)
    logo:SetPoint("LEFT", header, "LEFT", 6, 0)
    logo:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Logo.tga")

    local logoHit = CreateFrame("Button", nil, header)
    logoHit:SetAllPoints(logo)
    logoHit:SetScript("OnEnter", function(self)
        GFW:ShowInfo(self, "ANCHOR_BOTTOMRIGHT")
    end)
    logoHit:SetScript("OnLeave", function()
        GFW:HideInfo()
    end)

    titleText = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    Style(titleText, 14)
    titleText:SetPoint("LEFT", logo, "RIGHT", 6, 0)
    titleText:SetPoint("RIGHT", header, "RIGHT", -56, 0)
    titleText:SetJustifyH("LEFT")
    titleText:SetWordWrap(false)
    titleText:SetTextColor(0.92, 0.92, 0.94)
    titleText:SetText("Gruppensuche")

    local function IconButton(point, rel, relPoint, x)
        local b = CreateFrame("Button", nil, frame)
        b:SetSize(20, 20)
        b:SetPoint(point, rel, relPoint, x, 0)
        b:SetFrameLevel(header:GetFrameLevel() + 5)
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(b)
        hl:SetColorTexture(1, 1, 1, 0.10)
        b.bars = {}
        for i = 1, 2 do
            local t = b:CreateTexture(nil, "ARTWORK")
            t:SetColorTexture(0.80, 0.80, 0.84, 1)
            t:SetSize(12, 2)
            b.bars[i] = t
        end
        b.fallback = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        b.fallback:SetPoint("CENTER", b, "CENTER", 0, 0)
        b.fallback:SetTextColor(0.80, 0.80, 0.84)
        return b
    end

    local closeBtn = IconButton("RIGHT", header, "RIGHT", -4)
    DrawIcon(closeBtn, "close")
    closeBtn:SetScript("OnClick", function()
        frame:Hide()
    end)

    collapseBtn = IconButton("RIGHT", closeBtn, "LEFT", -2)
    DrawIcon(collapseBtn, IsCollapsed() and "down" or "up")
    collapseBtn:SetScript("OnClick", function()
        if type(AeternumDB) == "table" then
            AeternumDB.lfgWinCollapsed = (not IsCollapsed()) and true or nil
        end
        PinTopLeft()
        Render()
    end)

    -- Schmale Steuerleiste unter dem Kopf
    subBar = CreateFrame("Frame", nil, frame)
    subBar:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, -(6 + HEADER_H))
    subBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -(6 + HEADER_H))
    subBar:SetHeight(SUBBAR_H)

    local subLine = subBar:CreateTexture(nil, "BORDER")
    subLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    subLine:SetVertexColor(0.24, 0.24, 0.27, 0.85)
    subLine:SetHeight(ns:PixelSize(subLine))
    subLine:SetPoint("BOTTOMLEFT", subBar, "BOTTOMLEFT", 0, 0)
    subLine:SetPoint("BOTTOMRIGHT", subBar, "BOTTOMRIGHT", 0, 0)

    filterBtn = CreateFrame("Button", nil, subBar)
    filterBtn:SetSize(150, SUBBAR_H - 2)
    filterBtn:SetPoint("LEFT", subBar, "LEFT", 2, 0)
    local fhl = filterBtn:CreateTexture(nil, "HIGHLIGHT")
    fhl:SetAllPoints(filterBtn)
    fhl:SetColorTexture(1, 1, 1, 0.08)
    filterText = filterBtn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    Style(filterText, 11)
    filterText:SetPoint("LEFT", filterBtn, "LEFT", 4, 0)
    filterText:SetJustifyH("LEFT")
    filterBtn:SetScript("OnClick", function()
        GFW:SetLevelOnly(not GFW:GetLevelOnly(), true)
    end)
    filterBtn:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Anzeigefilter wechseln", 1, 0.82, 0)
            GameTooltip:AddLine("Schaltet zwischen allen Suchen und Suchen für deinen Levelbereich um.", 0.75, 0.78, 0.70, true)
            GameTooltip:Show()
        end
    end)
    filterBtn:SetScript("OnLeave", function()
        GFW:HideInfo()
    end)

    local openBtn = CreateFrame("Button", nil, subBar)
    openBtn:SetSize(64, SUBBAR_H - 2)
    openBtn:SetPoint("RIGHT", subBar, "RIGHT", -2, 0)
    local ohl = openBtn:CreateTexture(nil, "HIGHLIGHT")
    ohl:SetAllPoints(openBtn)
    ohl:SetColorTexture(1, 1, 1, 0.08)
    local openText = openBtn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    Style(openText, 11)
    openText:SetPoint("RIGHT", openBtn, "RIGHT", -4, 0)
    openText:SetText("Öffnen")
    openText:SetTextColor(0.87, 0.82, 0.55)
    openBtn:SetScript("OnClick", function()
        if ns.GroupFinder and type(ns.GroupFinder.Open) == "function" then
            ns.GroupFinder.Open()
        end
    end)

    emptyText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    Style(emptyText, 11)
    emptyText:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -(LIST_TOP + 10))
    emptyText:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -(LIST_TOP + 10))
    emptyText:SetJustifyH("CENTER")
    emptyText:SetText("Keine aktuellen Suchen.")
    emptyText:Hide()

    scrollBar = CreateFrame("Slider", nil, frame)
    scrollBar:SetOrientation("VERTICAL")
    scrollBar:SetWidth(6)
    scrollBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -3, -LIST_TOP)
    scrollBar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -3, PAD_BOTTOM)
    scrollBar:SetMinMaxValues(0, 1)
    scrollBar:SetValueStep(1)
    scrollBar:SetObeyStepOnDrag(true)
    local track = scrollBar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints(scrollBar)
    track:SetColorTexture(1, 1, 1, 0.06)
    scrollBar:SetThumbTexture("Interface\\Buttons\\WHITE8x8")
    local thumb = scrollBar:GetThumbTexture()
    thumb:SetVertexColor(0.55, 0.55, 0.60, 0.9)
    thumb:SetSize(6, 28)
    scrollBar:SetScript("OnValueChanged", function(_, value)
        if settingBar then
            return
        end
        local v = math.floor((value or 0) + 0.5)
        if v ~= offset then
            offset = v
            Render()
        end
    end)
    scrollBar:Hide()

    frame:SetScript("OnMouseWheel", function(_, delta)
        if IsCollapsed() then
            return
        end
        local maxOffset = math.max(0, #entries - MAX_ROWS)
        local nextOffset = math.max(0, math.min(maxOffset, offset - delta))
        if nextOffset ~= offset then
            offset = nextOffset
            Render()
        end
    end)

    frame:SetScript("OnShow", function()
        offset = 0
        if ns.GroupFinder and type(ns.GroupFinder.RequestLiveSync) == "function" then
            ns.GroupFinder.RequestLiveSync()
        end
        Render()
    end)

    frame:SetScript("OnHide", function()
        GFW:HideInfo()
        if not autoHiding then
            manualOpen = false
            MarkDismissed(entries)
            GFW:SetWanted(false)
        end
    end)

    frame:Hide()
end

local function Sync()
    if not ns.initialized then
        if frame and frame:IsShown() then
            autoHiding = true
            frame:Hide()
            autoHiding = false
        end
        return
    end
    if InInstance() then
        if frame and frame:IsShown() then
            autoHiding = true
            frame:Hide()
            autoHiding = false
        end
        return
    end
    if ns.GroupFinder and type(ns.GroupFinder.GetLiveEntries) == "function" then
        entries = ns.GroupFinder.GetLiveEntries(GFW:GetLevelOnly()) or {}
    else
        entries = {}
    end
    if #entries == 0 then
        dismissedKeys = {}
        if manualOpen then
            Build()
            if not frame:IsShown() then
                frame:Show()
            else
                Render()
            end
        elseif frame and frame:IsShown() then
            autoHiding = true
            frame:Hide()
            autoHiding = false
        end
        return
    end
    local shouldShow = manualOpen or (GFW:GetAuto() and HasUndismissed(entries))
    if shouldShow then
        Build()
        if not frame:IsShown() then
            frame:Show()
        else
            Render()
        end
    elseif frame and frame:IsShown() then
        autoHiding = true
        frame:Hide()
        autoHiding = false
    end
end

function GFW:QueueRefresh()
    if refreshPending or not ns.initialized then
        return
    end
    refreshPending = true
    local function Run()
        refreshPending = false
        Sync()
    end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(0.1, Run)
    else
        Run()
    end
end

function GFW:SetAuto(on)
    if not ns.initialized or type(AeternumDB) ~= "table" then
        return
    end
    if on then
        AeternumDB.lfgWinAuto = nil
        dismissedKeys = {}
        Sync()
    else
        AeternumDB.lfgWinAuto = false
        if not manualOpen then
            Sync()
        end
    end
end

function GFW:SetLevelOnly(levelOnly, fromWindow)
    if type(AeternumDB) ~= "table" then
        return
    end
    AeternumDB.lfgWinLevelOnly = levelOnly and true or nil
    offset = 0
    dismissedKeys = {}
    if fromWindow then
        manualOpen = true
    end
    Sync()
    if type(ns.RefreshSettingsUI) == "function" then
        ns.RefreshSettingsUI()
    end
end

function GFW:Toggle()
    if not ns.initialized then
        return
    end
    Build()
    if frame:IsShown() then
        manualOpen = false
        frame:Hide()
        return
    end
    manualOpen = true
    dismissedKeys = {}
    self:SetWanted(true)
    frame:Show()
end

local function OnEnteringWorld()
    if not ns.initialized then
        return
    end
    if not sessionStarted then
        sessionStarted = true
        if GFW:GetAuto() and type(C_Timer) == "table" and type(C_Timer.After) == "function" then
            C_Timer.After(10, function()
                if ns.initialized and ns.GroupFinder and type(ns.GroupFinder.RequestLiveSync) == "function" then
                    ns.GroupFinder.RequestLiveSync()
                end
            end)
        end
    end
    Sync()
end

function GFW:Init()
    if enteredWorld then
        OnEnteringWorld()
    end
end

local ctl = CreateFrame("Frame")
ctl:RegisterEvent("PLAYER_ENTERING_WORLD")
ctl:RegisterEvent("PLAYER_LEVEL_UP")
ctl:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        enteredWorld = true
        if ns.initialized then
            OnEnteringWorld()
        end
    elseif event == "PLAYER_LEVEL_UP" then
        if ns.initialized then
            GFW:QueueRefresh()
        end
    end
end)

if type(ns.RegisterUIReset) == "function" then
    ns:RegisterUIReset(function()
        offset = 0
        manualOpen = false
        dismissedKeys = {}
        if frame then
            frame:ClearAllPoints()
            frame:SetPoint("TOPLEFT", UIParent, "CENTER", DEFAULT_X, DEFAULT_Y)
            if collapseBtn then
                ResetBarSizes(collapseBtn)
                DrawIcon(collapseBtn, "up")
            end
        end
        Sync()
        if frame and frame:IsShown() then
            Render()
        end
    end)
end
