local _, ns = ...

-- Haupt-Tab "Chronik" (direkt unter "Erfolge", order = 31).
-- Zeigt die letzten 7 Tage (Ortszeit) der Gilden-Chronik (max. 8 Einträge pro Tag),
-- kompaktes 1-Satz-Format mit Kategorie-Icon & Klassenfarben, Detail-Tooltip
-- sowie "+ Eintrag"-Dialog für Gildenmeister & Offiziere (Prio 5).

local WHITE = "Interface\\Buttons\\WHITE8x8"
local HEADER_H = 26
local DAY_GAP = 10
local ENTRY_PAD_Y = 7
local MAX_TOOLTIP_ACTORS = 25

local rootFrame
local scrollFrame, scrollChild
local filterDropdown, addBtn, archiveText, emptyText
local catFilter = nil
local dayHeaders = {}
local entryRows = {}
local currentWidth = 820

local function CategoryOptions()
    local CH = ns.Chronicle
    local opts = {}
    if CH and type(CH.CATEGORIES) == "table" then
        for _, def in ipairs(CH.CATEGORIES) do
            opts[#opts + 1] = {
                key = def.key,
                label = def.label,
                icon = def.icon,
                r = def.color[1],
                g = def.color[2],
                b = def.color[3],
            }
        end
    end
    return opts
end

local function FormatArchiveText(ts)
    if type(ts) == "number" and ts > 0 and type(date) == "function" then
        return "Archiviert bis: " .. date("%d.%m.%Y", ts)
    end
    return "Archiviert bis: noch kein Bridge-Archiv"
end

local function BuildTooltip(self)
    local entry = self.entry
    local CH = ns.Chronicle
    if not entry or not CH or not GameTooltip then
        return
    end
    local catDef = CH.CAT_BY_KEY and CH.CAT_BY_KEY[entry.category] or nil
    local pCol = (CH.PRIO_COLORS and CH.PRIO_COLORS[entry.priority]) or { 0.85, 0.87, 0.82 }
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine((catDef and catDef.label or entry.category or "Chronik"), pCol[1], pCol[2], pCol[3])
    if type(date) == "function" and type(entry.timestamp) == "number" then
        GameTooltip:AddDoubleLine(date("%d.%m.%Y %H:%M", entry.timestamp) .. " Uhr", "Priorität " .. tostring(entry.priority or 1), 0.72, 0.77, 0.63, pCol[1], pCol[2], pCol[3])
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(CH:FormatEntry(entry), 0.93, 0.94, 0.89, true)

    local actors = entry.actors or {}
    local totalActors = math.max(#actors, math.floor(tonumber(entry.actorCount) or 0))
    if totalActors > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(string.format("Beteiligte (%d):", totalActors), 0.66, 0.70, 0.58)
        local names = {}
        local shown = math.min(#actors, MAX_TOOLTIP_ACTORS)
        for i = 1, shown do
            local a = actors[i]
            if type(a) == "table" and type(a.name) == "string" and a.name ~= "" then
                local r, g, b = ns:GetClassColor(a.class, nil, 0.90, 0.92, 0.86)
                names[#names + 1] = string.format("|cff%02x%02x%02x%s|r", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5), a.name)
            end
        end
        if #names > 0 then
            local line = table.concat(names, ", ")
            if totalActors > shown then
                line = line .. string.format(" (+%d weitere)", totalActors - shown)
            end
            GameTooltip:AddLine(line, 0.90, 0.92, 0.86, true)
        end
    end

    local details = entry.details or {}
    if #details > 0 and entry.kind ~= "GUILD_JOIN" then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Details:", 0.66, 0.70, 0.58)
        for _, d in ipairs(details) do
            if entry.kind == "BIS_LOOT" then
                local idStr, who, itemName = tostring(d):match("^(%d+):([^:]+):(.+)$")
                if itemName then
                    local liveName = nil
                    if C_Item and type(C_Item.GetItemNameByID) == "function" then
                        local ok, n = pcall(C_Item.GetItemNameByID, tonumber(idStr))
                        if ok and type(n) == "string" and n ~= "" then
                            liveName = n
                        end
                    end
                    GameTooltip:AddDoubleLine("|cffa335ee" .. (liveName or itemName) .. "|r", who, 1, 1, 1, 0.85, 0.87, 0.82)
                else
                    GameTooltip:AddLine("• " .. tostring(d), 0.87, 0.89, 0.83, true)
                end
            else
                GameTooltip:AddLine("• " .. tostring(d), 0.87, 0.89, 0.83, true)
            end
        end
    end
    if CH:CanEditOrDelete() then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Rechtsklick: Bearbeiten oder Löschen (Gildenmeister)", 0.55, 0.59, 0.50)
    end
    GameTooltip:Show()
end

local function GetDayHeader(idx)
    local h = dayHeaders[idx]
    if h then
        return h
    end
    h = CreateFrame("Frame", nil, scrollChild)
    h:SetHeight(HEADER_H)
    h.bg = h:CreateTexture(nil, "BACKGROUND")
    h.bg:SetTexture(WHITE)
    h.bg:SetVertexColor(0.14, 0.17, 0.16, 0.95)
    h.bg:SetAllPoints(h)
    h.accent = h:CreateTexture(nil, "BORDER")
    h.accent:SetTexture(WHITE)
    h.accent:SetVertexColor(0.66, 0.70, 0.58, 0.65)
    h.accent:SetHeight(ns:PixelSize(h.accent))
    h.accent:SetPoint("BOTTOMLEFT", h, "BOTTOMLEFT", 0, 0)
    h.accent:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", 0, 0)
    h.title = h:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    h.title:SetPoint("LEFT", h, "LEFT", 10, 0)
    h.title:SetTextColor(1, 0.82, 0.30)
    h.count = h:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    h.count:SetPoint("RIGHT", h, "RIGHT", -10, 0)
    h.count:SetTextColor(0.66, 0.70, 0.58)
    dayHeaders[idx] = h
    return h
end

local function OpenEditDialog(entry)
    if not entry or not ns.Chronicle or not ns.Chronicle:CanEditOrDelete() or not ns.UI or type(ns.UI.ShowInputDialog) ~= "function" then
        return
    end
    local dedupKey = entry.dedupKey
    ns.UI:ShowInputDialog({
        id = "ChronicleEdit",
        title = "Chronik-Eintrag bearbeiten",
        text = "Text anpassen (max. 140 Zeichen, wird in der Gilde synchronisiert):",
        initialText = ns.Chronicle:GetEditableText(entry),
        accept = "Speichern",
        cancel = "Abbrechen",
        width = 480,
        maxLetters = 140,
        onAccept = function(text)
            local ok, msg = ns.Chronicle:EditEntry(dedupKey, text)
            if not ok then
                return false, msg
            end
            return true
        end,
    })
end

local function OpenDeleteDialog(entry)
    if not entry or not ns.Chronicle or not ns.Chronicle:CanEditOrDelete() or not ns.UI or type(ns.UI.ShowInputDialog) ~= "function" then
        return
    end
    local dedupKey = entry.dedupKey
    ns.UI:ShowInputDialog({
        id = "ChronicleDelete",
        title = "Chronik-Eintrag löschen",
        text = "Möchtest du diesen Chronik-Eintrag wirklich für die gesamte Gilde löschen?",
        accept = "Löschen",
        cancel = "Abbrechen",
        noBox = true,
        onAccept = function()
            ns.Chronicle:DeleteEntry(dedupKey)
            return true
        end,
    })
end

local function GetEntryRow(idx)
    local row = entryRows[idx]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, scrollChild)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture(WHITE)
    row.bg:SetAllPoints(row)
    row.hl = row:CreateTexture(nil, "HIGHLIGHT")
    row.hl:SetTexture(WHITE)
    row.hl:SetVertexColor(0.66, 0.70, 0.58, 0.12)
    row.hl:SetAllPoints(row)
    row.bar = row:CreateTexture(nil, "BORDER")
    row.bar:SetTexture(WHITE)
    row.bar:SetWidth(3)
    row.bar:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.bar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    row.sep = row:CreateTexture(nil, "ARTWORK")
    row.sep:SetTexture(WHITE)
    row.sep:SetVertexColor(0.55, 0.60, 0.52, 0.18)
    row.sep:SetHeight(ns:PixelSize(row.sep))
    row.sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    row.sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(20, 20)
    row.icon:SetPoint("LEFT", row, "LEFT", 10, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    row.time = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.time:SetPoint("TOPRIGHT", row, "TOPRIGHT", -10, -ENTRY_PAD_Y)
    row.time:SetWidth(42)
    row.time:SetJustifyH("RIGHT")
    row.time:SetTextColor(0.62, 0.66, 0.58)

    row.catTag = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.catTag:SetPoint("RIGHT", row.time, "LEFT", -8, 0)
    row.catTag:SetWidth(68)
    row.catTag:SetJustifyH("RIGHT")
    row.catTag:SetWordWrap(false)

    row.text = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.text:SetPoint("TOPLEFT", row, "TOPLEFT", 38, -ENTRY_PAD_Y)
    row.text:SetPoint("RIGHT", row.catTag, "LEFT", -10, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetJustifyV("TOP")
    row.text:SetWordWrap(true)
    row.text:SetTextColor(0.90, 0.92, 0.86)

    row:SetScript("OnEnter", BuildTooltip)
    row:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" and self.entry and ns.Chronicle and ns.Chronicle:CanEditOrDelete() and ns.UI and type(ns.UI.ShowContextMenu) == "function" then
            local target = self.entry
            ns.UI:ShowContextMenu({
                { text = "Bearbeiten", onClick = function() OpenEditDialog(target) end },
                { text = "Löschen", onClick = function() OpenDeleteDialog(target) end },
            })
        end
    end)

    entryRows[idx] = row
    return row
end

local function Refresh()
    if not rootFrame or not scrollChild then
        return
    end
    local CH = ns.Chronicle
    if not CH then
        return
    end

    if addBtn then
        addBtn:SetShown(CH:CanAddManual())
    end
    if filterDropdown then
        filterDropdown:SetValue(catFilter)
    end
    local stats = CH:GetStats()
    if archiveText then
        archiveText:SetText(FormatArchiveText(stats.archivedUntil))
    end
    if ns.UI and type(ns.UI.SetHeaderStats) == "function" then
        ns.UI:SetHeaderStats("chronicle", string.format("Einträge (7 Tage): %d", stats.visible or 0))
    end

    local width = math.max(320, currentWidth - 30)
    scrollChild:SetWidth(width)

    local days = CH:GetVisibleDays(catFilter)
    local y = 0
    local hUsed, rUsed = 0, 0

    for _, day in ipairs(days) do
        if y > 0 then
            y = y + DAY_GAP
        end
        hUsed = hUsed + 1
        local hdr = GetDayHeader(hUsed)
        hdr:ClearAllPoints()
        hdr:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -y)
        hdr:SetWidth(width)
        hdr.title:SetText(CH:FormatDayHeader(day.date))
        hdr.count:SetText(string.format("%d / 8", #day.entries))
        hdr:Show()
        y = y + HEADER_H

        for idx, entry in ipairs(day.entries) do
            rUsed = rUsed + 1
            local row = GetEntryRow(rUsed)
            local catDef = CH.CAT_BY_KEY and CH.CAT_BY_KEY[entry.category] or nil
            local pCol = (CH.PRIO_COLORS and CH.PRIO_COLORS[entry.priority]) or { 0.66, 0.70, 0.58 }
            row.entry = entry
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -y)
            row:SetWidth(width)
            row.bg:SetVertexColor(0.11, 0.14, 0.13, (idx % 2 == 0) and 0.92 or 0.78)
            row.bar:SetVertexColor(pCol[1], pCol[2], pCol[3], 1)
            row.icon:SetTexture(catDef and catDef.icon or "Interface\\Icons\\INV_Misc_Book_11")
            row.time:SetText(CH:FormatTime(entry.timestamp))
            row.catTag:SetText(catDef and catDef.label or entry.category or "")
            if catDef and catDef.color then
                row.catTag:SetTextColor(catDef.color[1], catDef.color[2], catDef.color[3])
            else
                row.catTag:SetTextColor(0.66, 0.70, 0.58)
            end
            row.text:SetText(CH:FormatEntry(entry))
            local textH = tonumber(row.text:GetStringHeight())
            if not textH or textH < 16 then
                textH = 16
            end
            local rowH = math.max(32, math.ceil(textH + ENTRY_PAD_Y * 2))
            row:SetHeight(rowH)
            row:Show()
            y = y + rowH
        end
    end

    for i = hUsed + 1, #dayHeaders do
        dayHeaders[i]:Hide()
    end
    for i = rUsed + 1, #entryRows do
        entryRows[i]:Hide()
        entryRows[i].entry = nil
    end
    scrollChild:SetHeight(math.max(1, y + 8))
    emptyText:SetShown(#days == 0)
    if #days == 0 then
        emptyText:SetText(catFilter and "Keine Einträge für diese Kategorie in den letzten 7 Tagen." or "Noch keine Chronik-Einträge in den letzten 7 Tagen.\nRelevante Gilden-Ereignisse werden automatisch erfasst.")
    end
end

local function OpenAddDialog()
    if not ns.Chronicle or not ns.Chronicle:CanAddManual() or not ns.UI or type(ns.UI.ShowInputDialog) ~= "function" then
        return
    end
    ns.UI:ShowInputDialog({
        id = "ChronicleManual",
        title = "Chronik-Eintrag erstellen",
        text = "Besonderes Gilden-Event oder Meilenstein (Priorität 5, max. 140 Zeichen):",
        accept = "Speichern",
        cancel = "Abbrechen",
        width = 460,
        maxLetters = 140,
        onAccept = function(text)
            local ok, msg = ns.Chronicle:AddManualEvent(text)
            if not ok then
                return false, msg
            end
            return true
        end,
    })
end

local function Build(parent)
    rootFrame = parent
    local w = parent.GetWidth and parent:GetWidth() or 0
    if type(w) == "number" and w > 100 then
        currentWidth = w
    end

    local title = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    title:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -6)
    title:SetTextColor(0.90, 0.92, 0.86)
    title:SetText("Gilden-Chronik der letzten 7 Tage (max. 8 Einträge pro Tag)")

    archiveText = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    archiveText:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -23)
    archiveText:SetTextColor(0.60, 0.65, 0.56)
    archiveText:SetText(FormatArchiveText(0))

    filterDropdown = ns.UI:CreateDropdown(parent, 160, "Alle Kategorien", nil, CategoryOptions, function(key)
        catFilter = key
        Refresh()
    end)
    filterDropdown:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -2, -6)

    addBtn = ns.UI.CreateButton(parent, "+ Eintrag", 104, 24)
    addBtn:SetPoint("RIGHT", filterDropdown, "LEFT", -8, 0)
    addBtn:SetScript("OnClick", OpenAddDialog)
    addBtn:SetShown(ns.Chronicle and ns.Chronicle:CanAddManual() or false)

    local template = BackdropTemplateMixin and "BackdropTemplate" or nil
    local panel = CreateFrame("Frame", nil, parent, template)
    panel:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -44)
    panel:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 4)
    if type(panel.SetBackdrop) == "function" then
        panel:SetBackdrop({
            bgFile = WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        panel:SetBackdropColor(0.08, 0.10, 0.09, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(panel, 0.08, 0.10, 0.09)
        panel:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end

    scrollFrame = CreateFrame("ScrollFrame", "AeternumChronicleScroll", panel, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", panel, "TOPLEFT", 6, -6)
    scrollFrame:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 6)
    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll() or 0
        local maxS = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(maxS, cur - delta * 42)))
    end)

    scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(math.max(320, currentWidth - 34), 1)
    scrollFrame:SetScrollChild(scrollChild)

    emptyText = panel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    emptyText:SetPoint("CENTER", panel, "CENTER", -10, 0)
    emptyText:SetWidth(380)
    emptyText:Hide()

    parent:SetScript("OnSizeChanged", function(_, width)
        if type(width) == "number" and width > 100 then
            currentWidth = width
            Refresh()
        end
    end)

    if ns.Chronicle and type(ns.Chronicle.RegisterOnChange) == "function" then
        ns.Chronicle:RegisterOnChange(function()
            if rootFrame and rootFrame:IsVisible() then
                Refresh()
            end
        end)
    end
    if type(ns.RegisterRosterListener) == "function" then
        ns:RegisterRosterListener(function()
            if rootFrame and rootFrame:IsVisible() then
                Refresh()
            end
        end)
    end
    if type(ns.RegisterUIReset) == "function" then
        ns:RegisterUIReset(function()
            catFilter = nil
            Refresh()
        end)
    end

    Refresh()
end

local function OnShow()
    local w = rootFrame and rootFrame.GetWidth and rootFrame:GetWidth() or 0
    if type(w) == "number" and w > 100 then
        currentWidth = w
    end
    if ns.Chronicle and type(ns.Chronicle.QueryGuildJoinLog) == "function" then
        ns.Chronicle:QueryGuildJoinLog(false)
    end
    Refresh()
end

ns:RegisterModule({
    id = "chronicle",
    title = "Chronik",
    order = 31,
    icon = "Interface\\Icons\\INV_Misc_Book_11",
    Build = Build,
    OnShow = OnShow,
})
