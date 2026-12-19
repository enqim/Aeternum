local _, ns = ...


local SIZE_FILTERS = {
    { key = "all", label = "Alle", size = nil, width = 48 },
    { key = "10", label = "10er", size = 10, width = 50 },
    { key = "20", label = "20er", size = 20, width = 50 },
    { key = "40", label = "40er", size = 40, width = 50 },
}

local rootFrame
local scrollFrame
local scrollChild
local statusLeftText
local statusRightText
local emptyText

local filterButtons = {}
local rowPool = {}
local RefreshListFwd

local selectedSize = "all"
local searchQuery = ""
local currentAvailWidth = 854

local function StyleSizeButton(btn, isActive)
    if isActive then
        btn.bg:SetVertexColor(0.30, 0.34, 0.31, 1)
        btn.bottomBorder:SetHeight(3)
        btn.bottomBorder:SetVertexColor(0.66, 0.70, 0.58, 1)
        btn.label:SetTextColor(0.93, 0.94, 0.89)
    else
        btn.bg:SetVertexColor(0.14, 0.17, 0.16, 1)
        btn.bottomBorder:SetHeight(ns:PixelSize(btn.bottomBorder))
        btn.bottomBorder:SetVertexColor(0.29, 0.33, 0.31, 0.80)
        btn.label:SetTextColor(0.64, 0.67, 0.60)
    end
end

local function UpdateSizeButtonStyles()
    for _, btn in ipairs(filterButtons) do
        StyleSizeButton(btn, btn.filterKey == selectedSize)
    end
end

local function CreateSizeButton(parent, opt)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(opt.width, 24)
    btn:RegisterForClicks("LeftButtonUp")

    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetTexture("Interface\\Buttons\\WHITE8x8")
    btn.bg:SetAllPoints(btn)

    local function BorderLine()
        local t = btn:CreateTexture(nil, "BORDER")
        t:SetTexture("Interface\\Buttons\\WHITE8x8")
        t:SetVertexColor(0.29, 0.33, 0.31, 0.80)
        return t
    end

    local top = BorderLine()
    local px = ns:PixelSize(top)
    top:SetHeight(px)
    top:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)

    local left = BorderLine()
    left:SetWidth(px)
    left:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)

    local right = BorderLine()
    right:SetWidth(px)
    right:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    btn.bottomBorder = btn:CreateTexture(nil, "BORDER")
    btn.bottomBorder:SetTexture("Interface\\Buttons\\WHITE8x8")
    btn.bottomBorder:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    btn.bottomBorder:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\Buttons\\WHITE8x8")
    hl:SetVertexColor(1, 1, 1, 0.08)
    hl:SetAllPoints(btn)

    btn.label = btn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    btn.label:SetPoint("CENTER", btn, "CENTER", 0, 0)
    btn.label:SetText(opt.label)
    btn.filterKey = opt.key

    return btn
end

local WHITE = "Interface\\Buttons\\WHITE8x8"
local CHECK_OK = "Interface\\RaidFrame\\ReadyCheck-Ready"
local CHECK_NO = "Interface\\RaidFrame\\ReadyCheck-NotReady"
local RAID_ROW_H, BOSS_ROW_H, PLAYER_ROW_H = 46, 28, 20

local expanded = {} -- ["raid:boss"] = true
local raidOpen = {} -- [raidIndex] = true

local function FormatGeneratedTimestamp(ts)
    if type(ts) == "number" and ts > 0 and type(date) == "function" then
        local ok, formatted = pcall(date, "%d.%m.%Y %H:%M", ts)
        if ok and type(formatted) == "string" and formatted ~= "" then
            return "Stand: " .. formatted
        end
    end
    return "Stand: —"
end

-- Zeilenliste bauen: { type = "raid"|"boss"|"player", ... }
local function BuildDisplay()
    local blizz = type(ns.BlizzData) == "table" and ns.BlizzData or nil
    local model = ns.RaidProgress and ns.RaidProgress:GetModel() or {}
    local q = ns:LowerUTF8((searchQuery or ""):match("^%s*(.-)%s*$") or "")
    local wantedSize = tonumber(selectedSize)

    local display = {}
    local totalBosses, killedBosses = 0, 0

    for raidIndex, raid in ipairs(model) do
        local sizeMatches = (not wantedSize) or (raid.size == wantedSize)
        local total, done = #raid.bosses, 0
        for _, boss in ipairs(raid.bosses) do
            if #boss.players > 0 then
                done = done + 1
            end
        end
        totalBosses = totalBosses + total
        killedBosses = killedBosses + done

        if sizeMatches then
            local sizeLabel = raid.size and raid.size > 0 and (tostring(raid.size) .. "er") or ""
            local raidMatches = q == ""
                or ns:LowerUTF8(raid.name):find(q, 1, true) ~= nil
                or ns:LowerUTF8(sizeLabel):find(q, 1, true) ~= nil

            local bossRows = {}
            for bossIndex, boss in ipairs(raid.bosses) do
                local key = raidIndex .. ":" .. bossIndex
                local nameMatch = q ~= "" and ns:LowerUTF8(boss.name):find(q, 1, true) ~= nil
                local playerMatch = false
                if q ~= "" then
                    for _, pl in ipairs(boss.players) do
                        if ns:LowerUTF8(pl.name):find(q, 1, true) then
                            playerMatch = true
                            break
                        end
                    end
                end
                if raidMatches or nameMatch or playerMatch then
                    bossRows[#bossRows + 1] = {
                        type = "boss", boss = boss, key = key,
                        open = expanded[key] or (playerMatch and not nameMatch and not raidMatches) or false,
                    }
                end
            end

            if #bossRows > 0 then
                -- Bossliste nur bei aufgeklapptem Raid; bei aktiver Suche werden Treffer automatisch gezeigt
                local open = (raidOpen[raidIndex] and true or false) or q ~= ""
                display[#display + 1] = {
                    type = "raid", raid = raid, raidIndex = raidIndex, done = done, total = total,
                    sizeLabel = sizeLabel, open = open,
                }
                if open then
                    for _, br in ipairs(bossRows) do
                        display[#display + 1] = br
                        if br.open then
                            for _, pl in ipairs(br.boss.players) do
                                display[#display + 1] = { type = "player", player = pl }
                            end
                        end
                    end
                end
            end
        end
    end

    local generatedAt = blizz and tonumber(blizz.generatedAt) or nil
    return display, totalBosses, killedBosses, generatedAt
end

local function GetOrCreateRow(index)
    local row = rowPool[index]
    if row then
        return row
    end

    row = CreateFrame("Button", nil, scrollChild)
    row:RegisterForClicks("LeftButtonUp")

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture(WHITE)
    row.bg:SetAllPoints(row)

    row.hl = row:CreateTexture(nil, "HIGHLIGHT")
    row.hl:SetTexture(WHITE)
    row.hl:SetVertexColor(0.66, 0.70, 0.58, 0.12)
    row.hl:SetAllPoints(row)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.check = row:CreateTexture(nil, "ARTWORK")

    row.label = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.label:SetJustifyH("LEFT")
    row.label:SetWordWrap(false)

    row.right = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.right:SetJustifyH("RIGHT")
    row.right:SetWordWrap(false)

    -- Rolle des Spielers (nur in der Spielerliste unter einem Boss)
    row.roleIcons = {}
    for i = 1, 3 do
        local t = row:CreateTexture(nil, "ARTWORK")
        t:SetSize(14, 14)
        row.roleIcons[i] = t
    end

    row.barBg = row:CreateTexture(nil, "ARTWORK")
    row.barBg:SetTexture(WHITE)
    row.barBg:SetVertexColor(0.05, 0.06, 0.05, 0.9)
    row.barFill = row:CreateTexture(nil, "OVERLAY")
    row.barFill:SetTexture(WHITE)

    row:SetScript("OnClick", function(self)
        local d = self.data
        if d and d.type == "raid" then
            raidOpen[d.raidIndex] = not (raidOpen[d.raidIndex] and true or false)
            RefreshListFwd(false)
        elseif d and d.type == "boss" and #d.boss.players > 0 then
            expanded[d.key] = not (expanded[d.key] and true or false)
            RefreshListFwd(false)
        end
    end)

    rowPool[index] = row
    return row
end

local ROLE_TEXTURE = "Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES"
local ROLE_BOX = { Tank = { 0, 19, 22, 41 }, Heiler = { 20, 39, 1, 20 }, DD = { 20, 39, 22, 41 } }

local function ResetRow(row)
    row.icon:Hide()
    row.check:Hide()
    row.barBg:Hide()
    row.barFill:Hide()
    row.right:SetText("")
    for _, t in ipairs(row.roleIcons) do
        t:Hide()
    end
    row.label:ClearAllPoints()
    row.right:ClearAllPoints()
end

local function RefreshList(resetScroll)
    if not scrollChild then
        return
    end

    local display, totalBosses, killedBosses, generatedAt = BuildDisplay()
    local width = currentAvailWidth
    local y = 0

    -- Platz für die Rollensymbole: so viele wie die meisten Rollen eines angezeigten Spielers, damit alle Namen bündig stehen
    local maxRoles = 0
    do
        local roles = ns:GetGuildRoles()
        for _, d in ipairs(display) do
            if d.type == "player" and d.player then
                local roleText = roles and roles[ns:StripRealm(d.player.name)]
                if type(roleText) == "string" then
                    local c = 0
                    for word in roleText:gmatch("[^/]+") do
                        if ROLE_BOX[word] and c < 3 then
                            c = c + 1
                        end
                    end
                    maxRoles = math.max(maxRoles, c)
                end
            end
        end
    end
    for idx, d in ipairs(display) do
        local row = GetOrCreateRow(idx)
        ResetRow(row)
        row.data = d
        local h
        if d.type == "raid" then
            h = RAID_ROW_H
            if idx > 1 then
                y = y + 8
            end
            row.bg:SetVertexColor(0.20, 0.25, 0.22, 0.95)
            row.hl:Show()
            row.icon:SetSize(32, 32)
            row.icon:ClearAllPoints()
            row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -7)
            row.icon:SetTexture(d.raid.icon)
            row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
            row.icon:Show()
            row.label:SetFontObject("AeternumGameFontNormalLarge")
            row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 48, -6)
            row.label:SetWidth(math.max(100, width - 200))
            row.label:SetText(d.raid.name .. (d.sizeLabel ~= "" and ("  [" .. d.sizeLabel .. "]") or ""))
            row.label:SetTextColor(0.90, 0.84, 0.60)
            row.right:SetFontObject("AeternumGameFontNormal")
            row.right:SetPoint("TOPRIGHT", row, "TOPRIGHT", -12, -9)
            row.right:SetText(string.format("%d / %d Bosse  %s", d.done, d.total, d.open and "[-]" or "[+]"))
            if d.total > 0 and d.done == d.total then
                row.right:SetTextColor(0.40, 0.90, 0.40)
            else
                row.right:SetTextColor(0.87, 0.89, 0.83)
            end
            local barW = math.max(40, width - 48 - 12)
            row.barBg:ClearAllPoints()
            row.barBg:SetPoint("TOPLEFT", row, "TOPLEFT", 48, -32)
            row.barBg:SetSize(barW, 6)
            row.barBg:Show()
            if d.done > 0 and d.total > 0 then
                row.barFill:ClearAllPoints()
                row.barFill:SetPoint("TOPLEFT", row, "TOPLEFT", 48, -32)
                row.barFill:SetSize(math.max(1, math.floor(barW * d.done / d.total)), 6)
                row.barFill:SetVertexColor(0.30, 0.78, 0.30, 1)
                row.barFill:Show()
            end
        elseif d.type == "boss" then
            h = BOSS_ROW_H
            local killed = #d.boss.players > 0
            row.bg:SetVertexColor(0.66, 0.70, 0.58, 0.05)
            row.hl:Show()
            row.check:SetSize(18, 18)
            row.check:ClearAllPoints()
            row.check:SetPoint("LEFT", row, "LEFT", 16, 0)
            row.check:SetTexture(killed and CHECK_OK or CHECK_NO)
            row.check:SetAlpha(killed and 1 or 0.9)
            row.check:Show()
            row.label:SetFontObject("AeternumGameFontNormal")
            row.label:SetPoint("LEFT", row, "LEFT", 42, 0)
            row.label:SetWidth(math.max(100, width - 230))
            local label = d.boss.name
            if d.boss.note and d.boss.note ~= "" then
                label = label .. "  (" .. d.boss.note .. ")"
            end
            row.label:SetText(label)
            if killed then
                row.label:SetTextColor(0.87, 0.95, 0.82)
            else
                row.label:SetTextColor(0.50, 0.54, 0.47)
            end
            row.right:SetFontObject("AeternumGameFontNormalSmall")
            row.right:SetPoint("RIGHT", row, "RIGHT", -12, 0)
            if killed then
                local n = #d.boss.players
                row.right:SetText(string.format("%d %s  %s", n, "Spieler", d.open and "[-]" or "[+]"))
                row.right:SetTextColor(0.66, 0.70, 0.58)
            else
                row.right:SetText("noch nicht besiegt")
                row.right:SetTextColor(0.45, 0.48, 0.42)
            end
        else
            h = PLAYER_ROW_H
            row.bg:SetVertexColor(0.05, 0.06, 0.05, 0.35)
            row.hl:Hide()
            row.label:SetFontObject("AeternumGameFontNormalSmall")
            -- Rollensymbole vor dem Spielernamen (Rolle laut Gildennotiz bzw. im Addon gewählte Standardrolle)
            local roles = ns:GetGuildRoles()
            local roleText = roles and roles[ns:StripRealm(d.player.name)]
            local n = 0
            if type(roleText) == "string" then
                for word in roleText:gmatch("[^/]+") do
                    local box = ROLE_BOX[word]
                    if box and n < 3 then
                        n = n + 1
                        local t = row.roleIcons[n]
                        t:SetTexture(ROLE_TEXTURE)
                        t:SetTexCoord(box[1] / 64, box[2] / 64, box[3] / 64, box[4] / 64)
                        t:ClearAllPoints()
                        t:SetPoint("LEFT", row, "LEFT", 64 + (n - 1) * 16, 0)
                        t:Show()
                    end
                end
            end
            local nameX = 64 + (maxRoles > 0 and maxRoles * 16 + 2 or 0)
            row.label:SetPoint("LEFT", row, "LEFT", nameX, 0)
            row.label:SetWidth(math.max(100, width - 200 - (nameX - 64)))
            row.label:SetText(d.player.name)
            row.label:SetTextColor(ns:GetClassColor(d.player.class, nil, 0.87, 0.89, 0.83))
            row.right:SetFontObject("AeternumGameFontNormalSmall")
            row.right:SetPoint("RIGHT", row, "RIGHT", -12, 0)
            row.right:SetText(string.format("%dx", d.player.kills or 0))
            row.right:SetTextColor(0.40, 0.90, 0.40)
        end

        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -y)
        row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", 0, -y)
        row:SetHeight(h)
        row:Show()
        y = y + h
    end

    for idx = #display + 1, #rowPool do
        rowPool[idx].data = nil
        rowPool[idx]:Hide()
    end

    scrollChild:SetHeight(math.max(1, y))

    if emptyText then
        if totalBosses == 0 then
            emptyText:SetText("Noch keine Raid-Daten geladen.")
            emptyText:Show()
        elseif #display == 0 then
            emptyText:SetText("Keine passenden Bosse gefunden.")
            emptyText:Show()
        else
            emptyText:Hide()
        end
    end

    if statusLeftText then
        statusLeftText:SetText(FormatGeneratedTimestamp(generatedAt) .. "   ·   Raid und Boss anklicken zum Aufklappen")
    end
    if statusRightText then
        statusRightText:SetText(totalBosses > 0
            and string.format("Gilde: %d von %d Bossen besiegt", killedBosses, totalBosses) or "")
    end

    if ns.UI and type(ns.UI.SetHeaderStats) == "function" then
        if totalBosses > 0 then
            ns.UI:SetHeaderStats("achievements", string.format("%d / %d Bosse besiegt", killedBosses, totalBosses))
        else
            ns.UI:SetHeaderStats("achievements", "")
        end
    end

    if scrollFrame then
        if resetScroll then
            scrollFrame:SetVerticalScroll(0)
        else
            local maxScroll = scrollFrame:GetVerticalScrollRange() or 0
            local current = scrollFrame:GetVerticalScroll() or 0
            if current > maxScroll then
                scrollFrame:SetVerticalScroll(maxScroll)
            end
        end
    end
end
RefreshListFwd = RefreshList

local function Build(parent)
    rootFrame = parent

    local controlsY = -8
    local prevControl

    for _, opt in ipairs(SIZE_FILTERS) do
        local btn = CreateSizeButton(parent, opt)
        if not prevControl then
            btn:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, controlsY)
        else
            btn:SetPoint("LEFT", prevControl, "RIGHT", 4, 0)
        end
        btn:SetScript("OnClick", function(self)
            selectedSize = self.filterKey
            if type(ns.SetFilterString) == "function" then
                ns:SetFilterString("achievements", "size", selectedSize ~= "all" and selectedSize or nil)
            end
            UpdateSizeButtonStyles()
            RefreshList(true)
        end)
        filterButtons[#filterButtons + 1] = btn
        prevControl = btn
    end

    if type(ns.GetFilterString) == "function" then
        local savedSize = ns:GetFilterString("achievements", "size")
        if savedSize == "10" or savedSize == "20" or savedSize == "40" then
            selectedSize = savedSize
        end
    end
    UpdateSizeButtonStyles()

    local searchLabel = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    searchLabel:SetPoint("LEFT", prevControl, "RIGHT", 16, 0)
    searchLabel:SetText("Suche:")
    searchLabel:SetTextColor(0.87, 0.89, 0.83)

    local searchBox = CreateFrame("EditBox", "AeternumAchievementsSearchBox", parent, "InputBoxTemplate")
    searchBox:SetSize(220, 24)
    searchBox:SetPoint("LEFT", searchLabel, "RIGHT", 8, 0)
    searchBox:SetAutoFocus(false)
    searchBox:SetMaxLetters(50)

    local placeholder = searchBox:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    placeholder:SetPoint("LEFT", searchBox, "LEFT", 4, 0)
    placeholder:SetText("Raid, Boss oder Spieler...")

    searchBox:SetScript("OnEditFocusGained", function()
        placeholder:Hide()
    end)

    searchBox:SetScript("OnEditFocusLost", function(self)
        if (self:GetText() or "") == "" then
            placeholder:Show()
        end
    end)

    searchBox:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        if text == "" then
            placeholder:Show()
        else
            placeholder:Hide()
        end
        searchQuery = text
        RefreshList(true)
    end)

    searchBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)

    local listTemplate = BackdropTemplateMixin and "BackdropTemplate" or nil
    local listPanel = CreateFrame("Frame", nil, parent, listTemplate)
    listPanel:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, controlsY - 34)
    listPanel:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 22)

    if type(listPanel.SetBackdrop) == "function" then
        listPanel:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        listPanel:SetBackdropColor(0.09, 0.11, 0.10, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(listPanel, 0.09, 0.11, 0.10)
        listPanel:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end

    scrollFrame = CreateFrame("ScrollFrame", "AeternumAchievementsScrollFrame", listPanel, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 6, -6)
    scrollFrame:SetPoint("BOTTOMRIGHT", listPanel, "BOTTOMRIGHT", -28, 6)
    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll() or 0
        local maxScroll = self:GetVerticalScrollRange() or 0
        local nextScroll = current - (delta * BOSS_ROW_H * 3)
        if nextScroll < 0 then
            nextScroll = 0
        elseif nextScroll > maxScroll then
            nextScroll = maxScroll
        end
        self:SetVerticalScroll(nextScroll)
    end)

    scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(currentAvailWidth, 1)
    scrollFrame:SetScrollChild(scrollChild)
    scrollFrame:SetScript("OnSizeChanged", function(_, width)
        if width and width > 0 then
            local rounded = math.floor(width + 0.5)
            scrollChild:SetWidth(rounded)
            if rounded ~= currentAvailWidth then
                currentAvailWidth = rounded
                RefreshList(false)
            end
        end
    end)

    emptyText = listPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    emptyText:SetPoint("CENTER", listPanel, "CENTER", -10, 0)
    emptyText:SetText("Noch keine Raid-Daten geladen.")
    emptyText:Hide()

    statusLeftText = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    statusLeftText:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 2, 2)
    statusLeftText:SetJustifyH("LEFT")
    statusLeftText:SetTextColor(0.66, 0.70, 0.58)

    statusRightText = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    statusRightText:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -4, 2)
    statusRightText:SetJustifyH("RIGHT")
    statusRightText:SetTextColor(0.75, 0.78, 0.70)

    ns:RegisterUIReset(function()
        selectedSize = "all"
        searchQuery = ""
        raidOpen = {}
        expanded = {}
        searchBox:SetText("")
        searchBox:ClearFocus()
        placeholder:Show()
        UpdateSizeButtonStyles()
        RefreshList(true)
    end)

    RefreshList(true)
end

local function OnShow()
    if scrollFrame then
        local w = math.floor((scrollFrame:GetWidth() or 0) + 0.5)
        if w > 0 then
            currentAvailWidth = w
            scrollChild:SetWidth(w)
        end
    end
    RefreshList(false)
end

ns:RegisterModule({
    id = "achievements",
    title = "Erfolge",
    order = 30,
    Build = Build,
    OnShow = OnShow,
})
