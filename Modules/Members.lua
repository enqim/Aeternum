local _, ns = ...

local ROW_HEIGHT = 32
local FEEDBACK_DURATION = 3.5
local MAX_LEVEL = 60
local RANGE_LEVELS = 4

local rootFrame
local classDropdown
local profilePanel
local discordBox
local lastMappedDiscord
-- Felder des Profilbereichs gebündelt (Lua erlaubt pro Funktion höchstens 60 Upvalues)
local P = { maxLines = 4, gapLeft = 0, gapRight = 0, areaLeft = 0, areaRight = 0, twinkNames = {} }
local discordLabel
local discordValueText
local discordHintText
local mainLabel
local twinksLabel
local rankLabel
local saveBtn
local setMainBtn
local resetTwinksBtn
local layoutProfilePanel
local hasMappedDiscord = false
local feedbackText
local feedbackRemaining = 0
local resetFiltersBtn
local GetBaseItems

local headerFrame
local headerCols = {}
local scrollFrame
local scrollChild
local statusText
local emptyText
local rowPool = {}

local searchQuery = ""
local onlineOnly = false
local twinksOnly = false
local raidsOnly = false
local maxLevelOnly = false
local ownRangeOnly = false
local isEditingDiscord = false
local lastSyncedOwnUpdatedAt = nil
local expandedId = nil
local expandedRaidId = nil
local raidDrawer = nil
local raidCardPool = {}
local layoutFilters
local classFilter = nil
local rankFilter = nil
local roleFilter = nil
local keyFilter = nil
local keyDropdown
local sortKey = nil
local sortAsc = true
local sortButtons = {}

local baseItems = nil
local baseOnlinePlayers = 0
local baseKey = nil
local lastRenderKey = nil
local currentAvailWidth = 854

local function FormatTimestamp(ts)
    local num = tonumber(ts) or 0
    if num > 0 and type(date) == "function" then
        return date("%d.%m.%Y %H:%M", num)
    end
    return "Unbekannt"
end

local function EscapeWoWText(text)
    if type(text) ~= "string" then
        return ""
    end
    return (text:gsub("|", "||"))
end

local function StyleButton(btn, isGold, isEnabled)
    if not isEnabled then
        btn.bg:SetVertexColor(0.09, 0.11, 0.10, 0.65)
        btn.borderTop:SetVertexColor(0.22, 0.26, 0.24, 0.65)
        btn.borderBottom:SetVertexColor(0.22, 0.26, 0.24, 0.65)
        btn.borderLeft:SetVertexColor(0.22, 0.26, 0.24, 0.65)
        btn.borderRight:SetVertexColor(0.22, 0.26, 0.24, 0.65)
        btn.label:SetTextColor(0.55, 0.59, 0.50)
    elseif isGold then
        btn.bg:SetVertexColor(0.30, 0.34, 0.31, 0.95)
        btn.borderTop:SetVertexColor(0.66, 0.70, 0.58, 1)
        btn.borderBottom:SetVertexColor(0.66, 0.70, 0.58, 1)
        btn.borderLeft:SetVertexColor(0.66, 0.70, 0.58, 1)
        btn.borderRight:SetVertexColor(0.66, 0.70, 0.58, 1)
        btn.label:SetTextColor(0.93, 0.94, 0.89)
    else
        btn.bg:SetVertexColor(0.14, 0.17, 0.16, 0.92)
        btn.borderTop:SetVertexColor(0.29, 0.33, 0.31, 0.90)
        btn.borderBottom:SetVertexColor(0.29, 0.33, 0.31, 0.90)
        btn.borderLeft:SetVertexColor(0.29, 0.33, 0.31, 0.90)
        btn.borderRight:SetVertexColor(0.29, 0.33, 0.31, 0.90)
        btn.label:SetTextColor(0.87, 0.89, 0.83)
    end
end

local function CreateActionButton(parent, width, height, text, isGold)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(width, height)

    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetTexture("Interface\\Buttons\\WHITE8x8")
    btn.bg:SetAllPoints(btn)

    btn.borderTop = btn:CreateTexture(nil, "BORDER")
    btn.borderTop:SetTexture("Interface\\Buttons\\WHITE8x8")
    btn.borderTop:SetHeight(ns:PixelSize(btn.borderTop))
    btn.borderTop:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    btn.borderTop:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)

    btn.borderBottom = btn:CreateTexture(nil, "BORDER")
    btn.borderBottom:SetTexture("Interface\\Buttons\\WHITE8x8")
    btn.borderBottom:SetHeight(ns:PixelSize(btn.borderBottom))
    btn.borderBottom:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    btn.borderBottom:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    btn.borderLeft = btn:CreateTexture(nil, "BORDER")
    btn.borderLeft:SetTexture("Interface\\Buttons\\WHITE8x8")
    btn.borderLeft:SetWidth(ns:PixelSize(btn.borderLeft))
    btn.borderLeft:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    btn.borderLeft:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)

    btn.borderRight = btn:CreateTexture(nil, "BORDER")
    btn.borderRight:SetTexture("Interface\\Buttons\\WHITE8x8")
    btn.borderRight:SetWidth(ns:PixelSize(btn.borderRight))
    btn.borderRight:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    btn.borderRight:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    local highlight = btn:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetTexture("Interface\\Buttons\\WHITE8x8")
    highlight:SetVertexColor(1, 1, 1, 0.08)
    highlight:SetAllPoints(btn)

    btn.label = btn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    btn.label:SetPoint("CENTER", btn, "CENTER", 0, 0)
    btn.label:SetText(text)
    btn.isGold = isGold and true or false

    function btn:SetEnabledState(enabled)
        if enabled then
            self:Enable()
        else
            self:Disable()
        end
        StyleButton(self, self.isGold, enabled)
    end

    btn:SetEnabledState(true)
    return btn
end

local function ShowFeedback(msg)
    if not feedbackText or not profilePanel then
        return
    end
    feedbackText:SetText(msg or "")
    feedbackRemaining = FEEDBACK_DURATION
    profilePanel:SetScript("OnUpdate", function(self, elapsed)
        feedbackRemaining = feedbackRemaining - elapsed
        if feedbackRemaining <= 0 then
            feedbackRemaining = 0
            feedbackText:SetText("")
            self:SetScript("OnUpdate", nil)
        end
    end)
end

-- Klasse, Level und Gildenzugehörigkeit eines Charakters (inGuild = nil, solange die Gildenliste nicht geladen ist)
function ns:GetCharInfo(name)
    local roster = ns:GetRoster()
    local resolved = name
    local inGuild = nil
    if roster.loaded then
        resolved = (type(ns.ResolveGuildMemberName) == "function" and ns:ResolveGuildMemberName(name)) or name
        inGuild = roster.set[resolved] == true
    end
    return {
        class = roster.class and roster.class[resolved],
        level = roster.level and roster.level[resolved],
        inGuild = inGuild,
    }
end

-- Name in Klassenfarbe, "*" bei Charakteren außerhalb der Gilde, dahinter das Level (wenn bekannt)
local function CharText(name)
    local info = ns:GetCharInfo(name)
    local r, g, b = ns:GetClassColor(info.class, nil, 0.75, 0.77, 0.72)
    local text = string.format("|cff%02x%02x%02x%s%s|r", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5), EscapeWoWText(name), info.inGuild == false and "*" or "")
    if info.level then
        text = text .. string.format(" |cffa6ad94(%d)|r", info.level)
    end
    return text
end

-- "Meine Rolle": Symbol und Name waagerecht und senkrecht mittig im Bereich rechts vom Trenner
function P.PlaceOwnRole()
    if not P.roleIcon or not profilePanel or P.areaRight <= P.areaLeft then
        return
    end
    local centerX = (P.areaLeft + P.areaRight) / 2
    local panelH = profilePanel:GetHeight() or 112
    local centerY = 30 + (panelH - 30) / 2
    local nameW = P.roleValue:GetStringWidth() or 0
    local iconShown = P.roleIcon:IsShown()
    local blockW = nameW + (iconShown and (36 + 8) or 0)
    local x = math.floor(centerX - blockW / 2)
    P.roleValue:ClearAllPoints()
    P.roleIcon:ClearAllPoints()
    if iconShown then
        P.roleIcon:SetPoint("LEFT", profilePanel, "TOPLEFT", x, -centerY)
        P.roleValue:SetPoint("LEFT", P.roleIcon, "RIGHT", 8, 0)
    else
        P.roleValue:SetPoint("LEFT", profilePanel, "TOPLEFT", x, -centerY)
    end
end

-- Berufe-Block waagerecht mittig zwischen "Rolle:" und "Discord:"
function P.PlaceProfBlock()
    if not P.profLabel or not P.profLines or not profilePanel then
        return
    end
    local bw = P.profLabel:GetStringWidth() or 0
    for _, line in ipairs(P.profLines) do
        local lw = line:GetStringWidth() or 0
        if lw > bw then
            bw = lw
        end
    end
    local x = math.floor((P.gapLeft + P.gapRight - bw) / 2)
    if x < P.gapLeft + 6 then
        x = P.gapLeft + 6
    end
    P.profLabel:ClearAllPoints()
    P.profLabel:SetPoint("TOPLEFT", profilePanel, "TOPLEFT", x, -38)
end

local function RefreshOwnProfileUI(forceDiscord)
    if not ns.Sync or type(ns.Sync.GetOwnProfile) ~= "function" then
        return
    end
    if type(ns.Sync.MigrateOwnName) == "function" then
        ns.Sync:MigrateOwnName()
    end

    local own, _, currentPlayer = ns.Sync:GetOwnProfile()
    local mainName = (type(own) == "table" and type(own.main) == "string" and own.main ~= "")
        and own.main
        or (currentPlayer ~= "" and currentPlayer or "-")
    local twinks = (type(own) == "table" and type(own.twinks) == "table")
        and own.twinks
        or (currentPlayer ~= "" and { currentPlayer } or {})
    local ownUpdatedAt = (type(own) == "table" and own.updatedAt) or 0

    local otherTwinks = {}
    for _, twinkName in ipairs(twinks) do
        if twinkName ~= mainName then
            table.insert(otherTwinks, twinkName)
        end
    end
    -- wirksame Liste: eigene Liste, solange nicht selbst geändert ergänzt um die Gildennotizen
    if type(ns.GetOwnCharacters) == "function" then
        local effList, effMain = ns:GetOwnCharacters()
        if effMain and #effList > 0 then
            mainName = effMain
            otherTwinks = {}
            for _, twinkName in ipairs(effList) do
                if twinkName ~= effMain then
                    table.insert(otherTwinks, twinkName)
                end
            end
        end
    end

    local mappedDiscord = nil
    local ownSet = {}
    local checkChars, seenChars = {}, {}
    local function AddOwnCandidate(name)
        if type(name) ~= "string" or name == "" or name == "-" then
            return
        end
        if not seenChars[name] then
            seenChars[name] = true
            checkChars[#checkChars + 1] = name
        end
        ownSet[name] = true
        if type(ns.ResolveGuildMemberName) == "function" then
            local resolved = ns:ResolveGuildMemberName(name)
            if type(resolved) == "string" and resolved ~= "" then
                ownSet[resolved] = true
                if not seenChars[resolved] then
                    seenChars[resolved] = true
                    checkChars[#checkChars + 1] = resolved
                end
            end
        end
    end

    AddOwnCandidate(currentPlayer)
    AddOwnCandidate(mainName)
    for _, n in ipairs(twinks) do
        AddOwnCandidate(n)
    end

    if type(GetBaseItems) == "function" then
        for _, item in ipairs(GetBaseItems() or {}) do
            local isOwnItem = ownSet[item.main] == true
            if not isOwnItem then
                for _, tName in ipairs(item.twinks or {}) do
                    if ownSet[tName] then
                        isOwnItem = true
                        break
                    end
                end
            end
            if isOwnItem and item.discordFromMap and type(item.discord) == "string" and item.discord ~= "" then
                mappedDiscord = item.discord
                break
            end
        end
    end

    if not mappedDiscord and ns.Sync and type(ns.Sync.GetDiscordMappingForChars) == "function" then
        local found = ns.Sync:GetDiscordMappingForChars(checkChars)
        if type(found) == "string" and found ~= "" then
            mappedDiscord = found
        end
    end
    hasMappedDiscord = mappedDiscord ~= nil

    if mainLabel then
        mainLabel:SetText("Main: " .. CharText(mainName))
    end

    if twinksLabel then
        local parts = {}
        for _, twinkName in ipairs(otherTwinks) do
            parts[#parts + 1] = CharText(twinkName)
        end
        P.twinkNames = parts
        -- bis 2 Twinks mit Namen; ab 3 die ersten 2 und die Gesamtzahl (alle im Tooltip)
        if #parts > 2 then
            twinksLabel:SetText(string.format("Twinks (%d): %s, %s ...", #parts, parts[1], parts[2]))
        else
            twinksLabel:SetText("Twinks: " .. ((#parts > 0) and table.concat(parts, ", ") or "-"))
        end
        twinksLabel:SetHeight(math.max(14, math.ceil(twinksLabel:GetStringHeight() or 14)))
        if P.titleFS then
            P.titleFS:SetText("Mein Profil")
        end
    end

    -- Berufe des Mains (aus den Handwerker-Daten der Gilde), mit Skill-Level in Klammern
    if P.profLines then
        local lines = {}
        local entries = ns.Professions and type(ns.Professions.GetEntries) == "function" and ns.Professions:GetEntries() or nil
        if type(entries) == "table" then
            local resolvedMain = (type(ns.ResolveGuildMemberName) == "function" and ns:ResolveGuildMemberName(mainName)) or mainName
            for key, list in pairs(entries) do
                for _, e in ipairs(list) do
                    if e.name == resolvedMain or e.name == mainName then
                        local meta = type(ns.ProfessionMeta) == "table" and ns.ProfessionMeta[key] or nil
                        local label = (meta and meta.label) or key
                        local skill = tonumber(e.skill) or 0
                        lines[#lines + 1] = { label = label, skill = skill }
                        break
                    end
                end
            end
        end
        table.sort(lines, function(x, y)
            return ns:LowerUTF8(x.label) < ns:LowerUTF8(y.label)
        end)
        local texts = {}
        for _, l in ipairs(lines) do
            -- Skill-Level in Klammern; ohne Zahl, falls Skill unbekannt oder 0 ist
            texts[#texts + 1] = l.skill > 0 and string.format("%s (%d)", l.label, l.skill) or l.label
        end
        if #texts == 0 then
            texts[1] = "-"
        end
        for i = 1, P.maxLines do
            local line = P.profLines[i]
            local text = texts[i]
            if i == P.maxLines and #texts > P.maxLines then
                text = string.format("+%d weitere", #texts - P.maxLines + 1)
            end
            line:SetText(text or "")
        end
        P.PlaceProfBlock()
    end

    if P.roleValue then
        local roleKey = type(ns.GetOwnRole) == "function" and ns:GetOwnRole() or nil
        local grid = ({ T = { 1, 2 }, H = { 2, 1 }, D = { 2, 2 } })[roleKey or ""]
        local names = { T = "Tank", H = "Heiler", D = "Schaden" }
        if grid then
            -- große Blizzard-Rollensymbole (67 px je Feld), damit das 34-px-Icon scharf bleibt
            local cell = 67 / 256
            P.roleIcon:SetTexture("Interface\\LFGFrame\\UI-LFG-ICON-ROLES")
            P.roleIcon:SetTexCoord((grid[1] - 1) * cell, grid[1] * cell, (grid[2] - 1) * cell, grid[2] * cell)
            P.roleIcon:Show()
            P.roleValue:SetText(names[roleKey])
        else
            P.roleIcon:Hide()
            P.roleValue:SetText("-")
        end
        P.PlaceOwnRole()
    end

    if rankLabel then
        local roster = ns:GetRoster()
        local currentRank = (currentPlayer ~= "" and roster and roster.rank and roster.rank[currentPlayer]) or ""
        if currentRank == "" then
            currentRank = "-"
        end
        rankLabel:SetText("Gildenrang: |cffdfe2d4" .. currentRank .. "|r")
    end

    lastMappedDiscord = mappedDiscord
    local ownDiscord = (type(own) == "table" and type(own.discord) == "string") and own.discord or ""
    lastSyncedOwnUpdatedAt = ownUpdatedAt
    -- Discord wird nur angezeigt; bearbeitet wird es unter Einstellungen > Profil
    if discordValueText then
        local shownDiscord = mappedDiscord or ownDiscord
        discordValueText:SetText(shownDiscord ~= "" and EscapeWoWText(shownDiscord) or "-")
        discordValueText:Show()
    end
    if discordHintText then
        discordHintText:SetText("Profil anpassen unter Einstellungen > Profil")
    end

    local canPromote = (currentPlayer ~= "" and mainName ~= currentPlayer)
    local hasTwinks = (#otherTwinks > 0)

    local btnY = -36
    local function PlaceRightButton(btn, visible)
        if not btn then
            return
        end
        if visible then
            btn:ClearAllPoints()
            btn:SetPoint("TOPRIGHT", profilePanel, "TOPRIGHT", -10, btnY)
            btn:Show()
            btnY = btnY - 23
        else
            btn:Hide()
        end
    end
end

local function ComputeLayout(availWidth)
    local w = (type(availWidth) == "number" and availWidth > 200) and availWidth or 854
    local mainX = 26
    local lvlW = 38
    local countW = 64
    local twinkLvlW = 38
    local twinkDotReserve = 18
    local raidW = 60
    local keyW = 68
    local gaps = 44 + raidW + 6 + keyW + 6

    local flex = math.max(300, w - mainX - lvlW - countW - twinkLvlW - twinkDotReserve - gaps)
    local mainW = math.floor(flex * 0.25)
    local rankW = math.floor(flex * 0.16)
    local roleW = math.floor(flex * 0.14)
    local discordW = math.floor(flex * 0.18)
    local twinkW = math.max(80, flex - mainW - rankW - roleW - discordW)

    local lvlX = mainX + mainW + 6
    local rankX = lvlX + lvlW + 6
    local roleX = rankX + rankW + 6
    local discordX = roleX + roleW + 6
    local raidX = discordX + discordW + 6
    local keyX = raidX + raidW + 6
    local countX = keyX + keyW + 6
    local twinkLvlX = countX + countW + 8
    local twinkDotX = twinkLvlX + twinkLvlW + 6
    local twinkTextX = twinkDotX + twinkDotReserve

    return {
        availWidth = w,
        mainX = mainX,
        mainW = mainW,
        lvlX = lvlX,
        lvlW = lvlW,
        rankX = rankX,
        rankW = rankW,
        roleX = roleX,
        roleW = roleW,
        discordX = discordX,
        discordW = discordW,
        raidX = raidX,
        raidW = raidW,
        keyX = keyX,
        keyW = keyW,
        countX = countX,
        countW = countW,
        twinkLvlX = twinkLvlX,
        twinkLvlW = twinkLvlW,
        twinkDotX = twinkDotX,
        twinkTextX = twinkTextX,
        twinkW = twinkW,
    }
end

-- Info-Symbol direkt hinter dem Wort "Rolle" (auch wenn der Sortierpfeil dazukommt)
local roleHeaderX
local function PositionRoleInfo()
    local fs, icon = headerCols.role, headerCols.roleInfo
    if not fs or not icon or not headerFrame or not roleHeaderX then
        return
    end
    local textWidth = tonumber(fs:GetStringWidth()) or 30
    fs:SetWidth(math.max(30, math.ceil(textWidth) + 2))
    icon:ClearAllPoints()
    icon:SetPoint("LEFT", headerFrame, "LEFT", roleHeaderX + math.max(30, math.ceil(textWidth) + 2) + 4, 0)
end

local function UpdateHeaderLayout(layout)
    if not headerFrame then
        return
    end
    local function Place(fs, x, w)
        if fs then
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", headerFrame, "LEFT", x, 0)
            fs:SetWidth(w)
        end
    end
    Place(headerCols.main, layout.mainX, math.max(40, layout.mainW - 20))
    if headerCols.addonBtn then
        headerCols.addonBtn:ClearAllPoints()
        headerCols.addonBtn:SetPoint("LEFT", headerFrame, "LEFT", layout.mainX + layout.mainW - 16, 0)
    end
    Place(headerCols.lvl, layout.lvlX, layout.lvlW)
    Place(headerCols.rank, layout.rankX, layout.rankW)
    Place(headerCols.role, layout.roleX, layout.roleW)
    roleHeaderX = layout.roleX
    PositionRoleInfo()
    Place(headerCols.discord, layout.discordX, layout.discordW)
    Place(headerCols.raid, layout.raidX, layout.raidW)
    Place(headerCols.keys, layout.keyX, layout.keyW)
    Place(headerCols.count, layout.countX, layout.countW)
    Place(headerCols.twinkLvl, layout.twinkLvlX, layout.twinkLvlW)
    Place(headerCols.twink, layout.twinkDotX, layout.twinkW + 18)
end

local RAID_DRAWER_PAD_X = 24
local RAID_DRAWER_PAD_RIGHT = 12
local RAID_DRAWER_PAD_Y = 6
local RAID_CARD_H = 34
local RAID_CARD_MIN_W = 210
local RAID_CARD_MAX_W = 260
local RAID_CARD_GAP_X = 8
local RAID_CARD_GAP_Y = 6

local RAID_ICON_TEX_PREFIX = "Interface\\AddOns\\Aeternum\\Media\\raid_"
local SHIELD_RAIDS = {
    { bit = 1, id = 62035, instance = "The Barrow Deeps", name = "Tiefengrabhügel" },
    { bit = 2, id = 62034, instance = "Hyjal Summit", name = "Hyjalgipfel" },
    { bit = 3, id = 684, instance = "Onyxia's Lair", name = "Onyxias Hort" },
}

local function MatchShieldRaid(info, spec)
    if type(info) ~= "table" then
        return false
    end
    if spec.id and info.id == spec.id then
        return true
    end
    if spec.instance and info.instance == spec.instance then
        return true
    end
    return info.name == spec.name
end

local function EvaluatePlayerRaids(playerRaids)
    local bits = { 0, 0, 0 }
    local matchedByBit = {}
    local extra = {}
    for _, info in ipairs(playerRaids or {}) do
        local matched = false
        for _, spec in ipairs(SHIELD_RAIDS) do
            if MatchShieldRaid(info, spec) then
                bits[spec.bit] = 1
                matchedByBit[spec.bit] = info
                matched = true
                break
            end
        end
        if not matched then
            extra[#extra + 1] = info
        end
    end
    return bits[1], bits[2], bits[3], matchedByBit, extra
end

local function ClearRaidCells(row)
    row.raidChars = nil
    row.raidName = nil
    row.raidList = nil
    row.raidItemId = nil
    if row.raidIcon then
        row.raidIcon:Hide()
    end
    if row.raidBtn then
        row.raidBtn:Hide()
    end
end

local function ClearKeyCell(row)
    row.keyChar = nil
    if row.keyText then
        row.keyText:SetText("")
    end
    if row.keyIcon then
        row.keyIcon:Hide()
    end
    if row.lockIcon then
        row.lockIcon:Hide()
    end
    if row.keyBtn then
        row.keyBtn:Hide()
    end
end

local function ApplyRowLayout(row, layout)
    row.mainText:ClearAllPoints()
    row.mainText:SetPoint("LEFT", row, "LEFT", layout.mainX, 0)
    row.mainText:SetWidth(math.max(40, layout.mainW - 20))

    row.addonIcon:ClearAllPoints()
    row.addonIcon:SetPoint("LEFT", row, "LEFT", layout.mainX + layout.mainW - 16, 0)

    row.levelText:ClearAllPoints()
    row.levelText:SetPoint("LEFT", row, "LEFT", layout.lvlX, 0)
    row.levelText:SetWidth(layout.lvlW)

    row.rankText:ClearAllPoints()
    row.rankText:SetPoint("LEFT", row, "LEFT", layout.rankX, 0)
    row.rankText:SetWidth(layout.rankW)

    row.roleText:ClearAllPoints()
    row.roleText:SetPoint("LEFT", row, "LEFT", layout.roleX, 0)
    row.roleIconX = layout.roleX
    row.roleText:SetWidth(layout.roleW)

    row.discordText:ClearAllPoints()
    row.discordText:SetPoint("LEFT", row, "LEFT", layout.discordX, 0)
    row.discordText:SetWidth(layout.discordW)

    row.raidBtn:ClearAllPoints()
    row.raidBtn:SetPoint("LEFT", row, "LEFT", layout.raidX + 4, 0)
    row.raidBtn:SetSize(34, 30)

    row.keyBtn:ClearAllPoints()
    row.keyBtn:SetPoint("LEFT", row, "LEFT", layout.keyX, 0)
    row.keyBtn:SetSize(layout.keyW, ROW_HEIGHT - 2)

    row.countText:ClearAllPoints()
    row.countText:SetPoint("LEFT", row, "LEFT", layout.countX, 0)
    row.countText:SetWidth(layout.countW)

    row.twinkLevelText:ClearAllPoints()
    row.twinkLevelText:SetPoint("LEFT", row, "LEFT", layout.twinkLvlX, 0)
    row.twinkLevelText:SetWidth(layout.twinkLvlW)

    row.twinkDot:ClearAllPoints()
    row.twinkDot:SetPoint("LEFT", row, "LEFT", layout.twinkDotX, 0)

    row.twinkText:ClearAllPoints()
    row.twinkText:SetPoint("LEFT", row, "LEFT", layout.twinkTextX, 0)
    row.twinkText:SetPoint("RIGHT", row, "RIGHT", -4, 0)
end

local RefreshList

local function GetOrCreateRow(index)
    local row = rowPool[index]
    if row then
        return row
    end

    row = CreateFrame("Button", nil, scrollChild)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -((index - 1) * ROW_HEIGHT))
    row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", 0, -((index - 1) * ROW_HEIGHT))
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture("Interface\\Buttons\\WHITE8x8")
    row.bg:SetAllPoints(row)

    row.sepLine = row:CreateTexture(nil, "BORDER")
    row.sepLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    row.sepLine:SetVertexColor(0.55, 0.60, 0.52, 0.28)
    row.sepLine:SetHeight(ns:PixelSize(row.sepLine))
    row.sepLine:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    row.sepLine:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

    row.raidTopLine = row:CreateTexture(nil, "BORDER")
    row.raidTopLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    row.raidTopLine:SetVertexColor(0.66, 0.70, 0.58, 0.45)
    row.raidTopLine:SetHeight(ns:PixelSize(row.raidTopLine))
    row.raidTopLine:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.raidTopLine:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
    row.raidTopLine:Hide()

    row.raidAccent = row:CreateTexture(nil, "BORDER")
    row.raidAccent:SetTexture("Interface\\Buttons\\WHITE8x8")
    row.raidAccent:SetVertexColor(0.66, 0.70, 0.58, 0.90)
    row.raidAccent:SetWidth(3)
    row.raidAccent:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.raidAccent:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    row.raidAccent:Hide()

    local highlight = row:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetTexture("Interface\\Buttons\\WHITE8x8")
    highlight:SetVertexColor(0.66, 0.70, 0.58, 0.12)
    highlight:SetAllPoints(row)

    row.onlineDot = row:CreateTexture(nil, "ARTWORK")
    row.onlineDot:SetSize(14, 14)
    row.onlineDot:SetPoint("LEFT", row, "LEFT", 6, 0)

    local function ColText(justify)
        local fs = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        fs:SetJustifyH(justify or "LEFT")
        fs:SetWordWrap(false)
        return fs
    end

    row.mainText = ColText("LEFT")
    row.addonIcon = row:CreateTexture(nil, "ARTWORK")
    row.addonIcon:SetSize(16, 16)
    row.addonIcon:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Emblem.tga")

    row.addonHit = CreateFrame("Button", nil, row)
    row.addonHit:SetAllPoints(row.addonIcon)
    row.addonHit:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.addonHit:SetScript("OnEnter", function()
        if row.addonChars then
            ns.UI:ShowAddonTooltip(row.addonHit, row.addonChars)
        end
    end)
    row.addonHit:SetScript("OnLeave", function()
        ns.UI:HideAddonTooltip()
    end)
    row.addonHit:SetScript("OnClick", function(_, button)
        local onClick = row:GetScript("OnClick")
        if onClick then
            onClick(row, button)
        end
    end)

    -- Schlüssel-Spalte (nur Main): Anzahl + Schlüssel-Icon + ggf. Schlossknacken-Icon + Mouseover-Tooltip
    row.keyBtn = CreateFrame("Frame", nil, row)
    row.keyBtn:SetSize(68, ROW_HEIGHT - 2)
    row.keyBtn:EnableMouse(true)

    row.keyText = row.keyBtn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.keyText:SetPoint("LEFT", row.keyBtn, "LEFT", 0, 0)
    row.keyText:SetJustifyH("LEFT")
    row.keyText:SetWordWrap(false)

    row.keyIcon = row.keyBtn:CreateTexture(nil, "ARTWORK")
    row.keyIcon:SetSize(14, 14)
    row.keyIcon:SetTexture((ns.Keys and ns.Keys.ICON_KEY) or "Interface\\Icons\\INV_Misc_Key_14")
    row.keyIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.keyIcon:Hide()

    row.lockIcon = row.keyBtn:CreateTexture(nil, "ARTWORK")
    row.lockIcon:SetSize(14, 14)
    row.lockIcon:SetTexture((ns.Keys and ns.Keys.ICON_LOCKPICK) or "Interface\\Icons\\Spell_Nature_MoonKey")
    row.lockIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.lockIcon:Hide()

    row.keyBtn:SetScript("OnEnter", function(self)
        local charName = row.keyChar
        if not charName or not GameTooltip or not ns.Keys then
            return
        end
        local info = ns.Keys:GetOwnedKeys(charName)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("Schlüssel – " .. charName, 1, 0.82, 0.30)
        if not info.hasRecord then
            GameTooltip:AddLine("Noch keine Schlüsseldaten synchronisiert.", 0.64, 0.67, 0.60, true)
        else
            if #info.owned > 0 then
                for _, def in ipairs(info.owned) do
                    GameTooltip:AddDoubleLine(def.name, def.instance, 0.87, 0.89, 0.83, 0.66, 0.70, 0.58)
                end
            else
                GameTooltip:AddLine("Keine Schlüssel vorhanden.", 0.64, 0.67, 0.60)
            end
            if info.lockpick and info.lockpick > 0 then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(string.format("Schlossknacken (Schurke): %d", info.lockpick), 1.00, 0.96, 0.41)
                if #info.lockpickDoors > 0 then
                    for _, def in ipairs(info.lockpickDoors) do
                        GameTooltip:AddDoubleLine(def.instance, string.format("ab %d", def.lockpick), 0.87, 0.89, 0.83, 0.55, 0.85, 0.55)
                    end
                else
                    GameTooltip:AddLine("Noch keine Instanztür knackbar (ab 150).", 0.64, 0.67, 0.60)
                end
            end
        end
        GameTooltip:Show()
    end)
    row.keyBtn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    row.keyBtn:Hide()

    -- Raid-Symbol: Klick klappt darunter die Raid-Fortschrittszeile auf, Rechtsklick öffnet Details
    row.raidBtn = CreateFrame("Button", nil, row)
    row.raidBtn:SetSize(34, 30)
    row.raidBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    row.raidIcon = row.raidBtn:CreateTexture(nil, "ARTWORK")
    row.raidIcon:SetSize(28, 28)
    row.raidIcon:SetPoint("CENTER", row.raidBtn, "CENTER", 0, 0)
    row.raidIcon:SetTexCoord(0, 1, 0, 1)
    row.raidIcon:Hide()

    local raidHl = row.raidBtn:CreateTexture(nil, "HIGHLIGHT")
    raidHl:SetTexture("Interface\\Buttons\\WHITE8x8")
    raidHl:SetAllPoints(row.raidBtn)
    raidHl:SetVertexColor(0.66, 0.70, 0.58, 0.18)

    row.raidBtn:Hide()
    row.raidBtn:SetScript("OnEnter", function(self)
        if not GameTooltip then
            return
        end
        local _, _, _, matchedByBit, extra = EvaluatePlayerRaids(row.raidList)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("Raid-Fortschritt", 0.90, 0.84, 0.60)
        for _, spec in ipairs(SHIELD_RAIDS) do
            local info = matchedByBit[spec.bit]
            if info then
                local done, total = info.done or 0, info.total or 0
                local cr, cg, cb = 0.87, 0.89, 0.83
                if total > 0 and done == total then
                    cr, cg, cb = 0.40, 0.90, 0.40
                end
                GameTooltip:AddDoubleLine(info.name, string.format("%d / %d", done, total), 0.87, 0.89, 0.83, cr, cg, cb)
            else
                GameTooltip:AddDoubleLine(spec.name, "–", 0.50, 0.54, 0.47, 0.50, 0.54, 0.47)
            end
        end
        for _, info in ipairs(extra) do
            local done, total = info.done or 0, info.total or 0
            local cr, cg, cb = 0.87, 0.89, 0.83
            if total > 0 and done == total then
                cr, cg, cb = 0.40, 0.90, 0.40
            end
            GameTooltip:AddDoubleLine(info.name, string.format("%d / %d", done, total), 0.87, 0.89, 0.83, cr, cg, cb)
        end
        GameTooltip:AddLine("Linksklick: Raids auf-/zuklappen", 0.72, 0.77, 0.63)
        GameTooltip:AddLine("Rechtsklick: Boss-Details öffnen", 0.72, 0.77, 0.63)
        GameTooltip:Show()
    end)
    row.raidBtn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    row.raidBtn:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            if row.raidChars and ns.RaidProgress then
                ns.RaidProgress:Show(row.raidName, row.raidChars)
            end
            return
        end
        if row.raidItemId then
            if expandedRaidId == row.raidItemId then
                expandedRaidId = nil
            else
                expandedRaidId = row.raidItemId
            end
            RefreshList(false)
        end
    end)

    row.levelText = ColText("LEFT")
    row.rankText = ColText("LEFT")
    row.roleText = ColText("LEFT")
    row.roleIcons = {}
    for i = 1, 3 do
        local t = row:CreateTexture(nil, "ARTWORK")
        t:SetSize(18, 18)
        t:SetTexture("Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES")
        t:Hide()
        row.roleIcons[i] = t
    end
    row.discordText = ColText("LEFT")
    row.countText = ColText("LEFT")
    row.twinkLevelText = ColText("LEFT")

    row.twinkDot = row:CreateTexture(nil, "ARTWORK")
    row.twinkDot:SetSize(14, 14)

    row.twinkText = ColText("LEFT")

    row:SetScript("OnClick", function(self, button)
        local item = self.entry
        if not item then
            return
        end
        if button == "RightButton" then
            if self.sub then
                expandedId = nil
                RefreshList(false)
            elseif #item.twinkList > 0 then
                if expandedId == item.id then
                    expandedId = nil
                else
                    expandedId = item.id
                end
                RefreshList(false)
            end
            return
        end

        local target
        if self.sub then
            target = self.sub.name
        else
            target = item.onlineChar or item.main
        end
        if type(target) == "string" and target ~= "" and type(ChatFrame_SendTell) == "function" then
            ChatFrame_SendTell(target)
        end
    end)

    row:SetScript("OnEnter", function(self)
        if not self.entry or not GameTooltip then
            return
        end
        local item = self.entry

        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:ClearLines()

        if self.sub then
            local r, g, b = ns:GetClassColor(self.sub.class, nil, 0.72, 0.77, 0.63)
            GameTooltip:AddLine(self.sub.name, r, g, b)
            GameTooltip:AddLine("Twink von " .. item.main, 0.88, 0.88, 0.92)
            if self.sub.level then
                GameTooltip:AddLine("Level " .. self.sub.level, 0.88, 0.88, 0.92)
            end
            if self.sub.rank and self.sub.rank ~= "" then
                GameTooltip:AddLine("Rang: " .. self.sub.rank, 0.88, 0.88, 0.92)
            end
            if self.sub.role ~= "" then
                GameTooltip:AddLine("Rolle: " .. self.sub.role, 0.88, 0.88, 0.92)
            end
            if self.sub.online then
                GameTooltip:AddLine("Status: Online", 0.25, 0.90, 0.25)
            else
                GameTooltip:AddLine("Status: Offline", 0.65, 0.65, 0.65)
            end
            if self.sub.fromNote then
                GameTooltip:AddLine("Zuordnung aus der Gildennotiz", 0.70, 0.85, 0.70)
            end
            GameTooltip:AddLine("Linksklick zum Anflüstern", 0.72, 0.77, 0.63)
            GameTooltip:AddLine("Rechtsklick: Twinks zuklappen", 0.72, 0.77, 0.63)
            GameTooltip:Show()
            return
        end

        local r, g, b = ns:GetClassColor(item.class, nil, 0.72, 0.77, 0.63)
        GameTooltip:AddLine(item.main, r, g, b)

        if item.isOnline then
            GameTooltip:AddLine("Status: Online als " .. item.onlineChar, 0.25, 0.90, 0.25)
        else
            GameTooltip:AddLine("Status: Offline", 0.65, 0.65, 0.65)
        end

        if item.rank ~= "" then
            GameTooltip:AddLine("Rang: " .. item.rank, 0.88, 0.88, 0.92)
        end
        if item.onlineChar and item.onlineChar ~= item.main then
            for _, t in ipairs(item.twinkList or {}) do
                if t.name == item.onlineChar and type(t.rank) == "string" and t.rank ~= "" and t.rank ~= item.rank then
                    GameTooltip:AddLine(string.format("Rang (%s): %s", item.onlineChar, t.rank), 0.78, 0.84, 0.78)
                    break
                end
            end
        end
        if item.role ~= "" then
            GameTooltip:AddLine("Rolle: " .. item.role, 0.88, 0.88, 0.92)
        end
        GameTooltip:AddLine("Discord: " .. (item.discord ~= "" and EscapeWoWText(item.discord) or "-"), 0.62, 0.80, 1.0)
        GameTooltip:AddLine("Twinks: " .. (#item.otherTwinks > 0 and table.concat(item.otherTwinks, ", ") or "-"), 0.88, 0.88, 0.92, true)
        if item.noteTwinks and #item.noteTwinks > 0 then
            GameTooltip:AddLine("Twinks aus Gildennotiz: " .. table.concat(item.noteTwinks, ", "), 0.70, 0.85, 0.70, true)
        end
        if item.updatedAt and item.updatedAt > 0 then
            GameTooltip:AddLine("Aktualisiert: " .. FormatTimestamp(item.updatedAt), 0.65, 0.65, 0.70)
        elseif not item.discordFromMap then
            GameTooltip:AddLine("Kein Aeternum-Profil", 0.65, 0.65, 0.70)
        end
        if item.discordFromMap and item.discordVersion and item.discordVersion > 0 then
            GameTooltip:AddLine("Discord-Mapping: " .. FormatTimestamp(item.discordVersion), 0.62, 0.80, 1.0)
        end
        GameTooltip:AddLine("Linksklick zum Anflüstern", 0.72, 0.77, 0.63)
        if #item.twinkList > 0 then
            GameTooltip:AddLine("Rechtsklick: Twinks auf-/zuklappen", 0.72, 0.77, 0.63)
        end
        GameTooltip:Show()
    end)

    row:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    rowPool[index] = row
    return row
end

local function BuildBaseItems()
    local profiles = (ns.Sync and type(ns.Sync.GetAllProfiles) == "function")
        and ns.Sync:GetAllProfiles()
        or {}
    if type(profiles) ~= "table" then
        profiles = {}
    end

    local roster = ns:GetRoster()
    local onlineMembers = roster.online
    local guildClasses = roster.class
    local guildRanks = roster.rank
    local guildLevels = roster.level
    local guildRoles = ns:GetGuildRoles()

    local sortedProfiles = {}
    for profileId, entry in pairs(profiles) do
        if type(entry) == "table" and type(entry.main) == "string" and entry.main ~= "" then
            table.insert(sortedProfiles, {
                id = profileId,
                entry = entry,
                updatedAt = tonumber(entry.updatedAt) or 0,
            })
        end
    end
    table.sort(sortedProfiles, function(a, b)
        if a.updatedAt ~= b.updatedAt then
            return a.updatedAt > b.updatedAt
        end
        return tostring(a.id) < tostring(b.id)
    end)

    local merged = {}
    local byMain = {}
    local byTwink = {}

    local function AddTwinkIndex(profileId, name)
        if byTwink[name] == nil then
            byTwink[name] = profileId
        end
    end

    for _, p in ipairs(sortedProfiles) do
        local profileId = p.id
        local entry = p.entry

        local effMain = nil
        local resolvedTwinks = {}
        local seenTwink = {}

        if roster.loaded then
            effMain = ns:ResolveGuildMemberName(entry.main)
            if effMain then
                seenTwink[effMain] = true
                table.insert(resolvedTwinks, effMain)
            end
            if type(entry.twinks) == "table" then
                for _, rawName in ipairs(entry.twinks) do
                    local resolved = ns:ResolveGuildMemberName(rawName)
                    if resolved and not seenTwink[resolved] then
                        seenTwink[resolved] = true
                        table.insert(resolvedTwinks, resolved)
                    end
                end
            end
            if not effMain and #resolvedTwinks > 0 then
                effMain = resolvedTwinks[1]
            end
        else
            effMain = ns:StripRealm(entry.main)
            if effMain ~= "" then
                seenTwink[effMain] = true
                table.insert(resolvedTwinks, effMain)
            end
            if type(entry.twinks) == "table" then
                for _, rawName in ipairs(entry.twinks) do
                    local clean = ns:StripRealm(rawName)
                    if clean ~= "" and not seenTwink[clean] then
                        seenTwink[clean] = true
                        table.insert(resolvedTwinks, clean)
                    end
                end
            end
        end

        if effMain and effMain ~= "" and #resolvedTwinks > 0 and not byMain[effMain] then
            local filteredTwinks = {}
            for _, name in ipairs(resolvedTwinks) do
                if name == effMain or (not byMain[name] and not byTwink[name]) then
                    table.insert(filteredTwinks, name)
                end
            end
            merged[profileId] = {
                main = effMain,
                twinks = filteredTwinks,
                discord = entry.discord,
                updatedAt = entry.updatedAt,
                noteTwinks = {},
            }
            byMain[effMain] = profileId
            for _, name in ipairs(filteredTwinks) do
                AddTwinkIndex(profileId, name)
            end
        end
    end

    local function FindProfileFor(name)
        local profileId = byMain[name] or byTwink[name]
        if profileId then
            return profileId, merged[profileId]
        end
        return nil
    end

    local assignments = ns:GetNoteTwinkAssignments()
    local twinkNames = {}
    for twinkName in pairs(assignments) do
        table.insert(twinkNames, twinkName)
    end
    table.sort(twinkNames)

    local removedByOwner = (type(AeternumDB) == "table" and type(AeternumDB.ownTwinks) == "table"
        and type(AeternumDB.ownTwinks.removed) == "table") and AeternumDB.ownTwinks.removed or {}
    for _, twinkName in ipairs(twinkNames) do
        if not FindProfileFor(twinkName) and not removedByOwner[twinkName] then
            local mainName = assignments[twinkName]
            local profileId, entry = FindProfileFor(mainName)
            if not entry then
                profileId = "note:" .. mainName
                entry = {
                    main = mainName,
                    twinks = { mainName },
                    discord = "",
                    updatedAt = 0,
                    noteTwinks = {},
                }
                merged[profileId] = entry
                byMain[mainName] = profileId
                AddTwinkIndex(profileId, mainName)
            end
            table.insert(entry.twinks, twinkName)
            table.insert(entry.noteTwinks, twinkName)
            AddTwinkIndex(profileId, twinkName)
        end
    end

    for _, memberName in ipairs(roster.names) do
        if not FindProfileFor(memberName) then
            local profileId = "roster:" .. memberName
            merged[profileId] = {
                main = memberName,
                twinks = { memberName },
                discord = "",
                updatedAt = 0,
                noteTwinks = {},
            }
            byMain[memberName] = profileId
        end
    end

    local items = {}
    local onlinePlayers = 0

    for profileId, entry in pairs(merged) do
        local twinks = entry.twinks
        local discordStr = type(entry.discord) == "string" and entry.discord or ""
        local discordFromMap = false
        local discordVersion = 0
        if ns.Sync and type(ns.Sync.GetDiscordMappingForChars) == "function" then
            local mappedDiscord, mappedVer = ns.Sync:GetDiscordMappingForChars(twinks)
            if type(mappedDiscord) == "string" and mappedDiscord ~= "" then
                discordStr = mappedDiscord
                discordFromMap = true
                discordVersion = mappedVer or 0
            end
        end

        local onlineChar = nil
        if onlineMembers[entry.main] then
            onlineChar = entry.main
        else
            for _, twinkName in ipairs(twinks) do
                if onlineMembers[twinkName] then
                    onlineChar = twinkName
                    break
                end
            end
        end

        local isOnline = onlineChar ~= nil
        if isOnline then
            onlinePlayers = onlinePlayers + 1
        end

        local otherTwinks = {}
        for _, twinkName in ipairs(twinks) do
            if twinkName ~= entry.main then
                table.insert(otherTwinks, twinkName)
            end
        end

        local fromNote = {}
        for _, name in ipairs(entry.noteTwinks) do
            fromNote[name] = true
        end

        local mainRole = guildRoles[entry.main] or ""
        local searchParts = {
            ns:LowerUTF8(entry.main),
            ns:LowerUTF8(discordStr),
            ns:LowerUTF8(mainRole),
        }

        local twinkList = {}
        for _, name in ipairs(otherTwinks) do
            local lower = ns:LowerUTF8(name)
            searchParts[#searchParts + 1] = lower
            local twinkRole = guildRoles[name]
            if twinkRole then
                searchParts[#searchParts + 1] = ns:LowerUTF8(twinkRole)
            end
            table.insert(twinkList, {
                name = name,
                class = guildClasses[name],
                level = guildLevels[name],
                rank = guildRanks[name] or "",
                rankIndex = (roster.rankIndex or {})[name],
                role = twinkRole or "",
                online = onlineMembers[name] == true,
                fromNote = fromNote[name] == true,
                lower = lower,
            })
        end

        table.sort(twinkList, function(a, b)
            if a.online ~= b.online then
                return a.online
            end
            return a.lower < b.lower
        end)

        table.insert(items, {
            id = profileId,
            main = entry.main,
            mainLower = searchParts[1],
            searchText = table.concat(searchParts, "\001"),
            discord = discordStr,
            discordFromMap = discordFromMap,
            discordVersion = discordVersion,
            twinks = twinks,
            otherTwinks = otherTwinks,
            noteTwinks = entry.noteTwinks,
            updatedAt = tonumber(entry.updatedAt) or 0,
            isOnline = isOnline,
            mainOnline = onlineMembers[entry.main] == true,
            onlineChar = onlineChar,
            class = guildClasses[entry.main] or (onlineChar and guildClasses[onlineChar]) or nil,
            twinkList = twinkList,
            rank = guildRanks[entry.main] or "",
            rankIndex = (roster.rankIndex or {})[entry.main],
            level = guildLevels[entry.main],
            role = mainRole,
        })
    end

    table.sort(items, function(a, b)
        if a.isOnline ~= b.isOnline then
            return a.isOnline
        end
        if a.mainLower ~= b.mainLower then
            return a.mainLower < b.mainLower
        end
        return tostring(a.id) < tostring(b.id)
    end)

    return items, onlinePlayers
end

GetBaseItems = function()
    ns:GetRoster()
    local key = (ns.rosterVersion or 0) .. ":" .. (ns.syncVersion or 0)
    if baseItems and baseKey == key then
        return baseItems, baseOnlinePlayers, key
    end
    baseItems, baseOnlinePlayers = BuildBaseItems()
    baseKey = key
    return baseItems, baseOnlinePlayers, key
end

-- Liste der Spieler (Mains) für die Statistik
function ns:GetMemberItems()
    local items = GetBaseItems()
    return items
end

-- Anzahl der Spieler (Mains): Charaktere abzüglich der Twinks
function ns:GetMemberPlayerCount()
    local items = GetBaseItems()
    return #items
end

local function HasCharAddon(name)
    if ns.Professions and type(ns.Professions.GetAddonLastSeen) == "function" then
        return ns.Professions:GetAddonLastSeen(name) ~= nil
    end
    local ownName = type(ns.GetOwnName) == "function" and ns:GetOwnName() or ""
    if name == ownName and name ~= "" then
        return true
    end
    local users = type(AeternumDB) == "table" and AeternumDB.addonUsers
    return type(users) == "table" and users[name] ~= nil
end

local function GetItemAddonChars(item)
    local chars = nil
    local function Check(name)
        if HasCharAddon(name) then
            chars = chars or {}
            table.insert(chars, name)
        end
    end
    Check(item.main)
    for _, name in ipairs(item.otherTwinks) do
        Check(name)
    end
    return chars
end

local function CountAddonUsage(items)
    local players, chars = 0, 0
    for _, item in ipairs(items or {}) do
        local found = GetItemAddonChars(item)
        if found then
            players = players + 1
            chars = chars + #found
        end
    end
    return players, chars
end

local function UpdateMembersHeaderStat()
    local items, onlinePlayers = GetBaseItems()
    local addonPlayers = CountAddonUsage(items)
    if ns.UI and type(ns.UI.SetHeaderStats) == "function" then
        ns.UI:SetHeaderStats("members", string.format("Spieler: %d (%d online · %d mit Addon)", #items, onlinePlayers, addonPlayers))
    end
end

local ROLE_NONE = "__NONE__"
local ROLE_ICON = "Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES"
local ROLE_OPTIONS = {
    { key = "Tank", label = "Tank", icon = ROLE_ICON, coords = { 0 / 64, 19 / 64, 22 / 64, 41 / 64 } },
    { key = "Heiler", label = "Heiler", icon = ROLE_ICON, coords = { 20 / 64, 39 / 64, 1 / 64, 20 / 64 } },
    { key = "DD", label = "DD", icon = ROLE_ICON, coords = { 20 / 64, 39 / 64, 22 / 64, 41 / 64 } },
    { key = ROLE_NONE, label = "Keine Angabe" },
}

-- Enthält der Rollenwert (z. B. "Tank/DD" oder "Heiler / DD") die gesuchte Rolle?
local ROLE_ICON_BOX = {
    Tank = { 0, 19, 22, 41 },
    Heiler = { 20, 39, 1, 20 },
    DD = { 20, 39, 22, 41 },
}

-- Rollen als Symbole nebeneinander; Rückgabe: Anzahl der gezeigten Symbole
local function SetRowRoleIcons(row, roleText)
    local n = 0
    if type(roleText) == "string" then
        for part in roleText:gmatch("[^/,;|+&]+") do
            local box = ROLE_ICON_BOX[part:match("^%s*(.-)%s*$")]
            if box and n < 3 then
                n = n + 1
                local t = row.roleIcons[n]
                t:SetTexCoord(box[1] / 64, box[2] / 64, box[3] / 64, box[4] / 64)
                t:ClearAllPoints()
                t:SetPoint("LEFT", row, "LEFT", (row.roleIconX or 0) + (n - 1) * 20, 0)
                t:Show()
            end
        end
    end
    for i = n + 1, 3 do
        row.roleIcons[i]:Hide()
    end
    return n
end

local function RoleHas(roleText, wanted)
    if type(roleText) ~= "string" or roleText == "" then
        return false
    end
    for part in roleText:gmatch("[^/,;|+&]+") do
        if (part:match("^%s*(.-)%s*$")) == wanted then
            return true
        end
    end
    return false
end

local function CollectFilteredProfiles()
    local items, _, key = GetBaseItems()
    local needle = ns:LowerUTF8((searchQuery or ""):match("^%s*(.-)%s*$"))
    local results = {}
    local ownLevel = ownRangeOnly and tonumber(UnitLevel and UnitLevel("player")) or nil

    local function LevelMatches(item)
        local function Check(level)
            if type(level) ~= "number" then
                return false
            end
            if maxLevelOnly and level < MAX_LEVEL then
                return false
            end
            if ownLevel and math.abs(level - ownLevel) > RANGE_LEVELS then
                return false
            end
            return true
        end
        if Check(item.level) then
            return true
        end
        for _, twink in ipairs(item.twinkList) do
            if Check(twink.level) then
                return true
            end
        end
        return false
    end

    local function ClassMatches(item)
        if item.class == classFilter then
            return true
        end
        for _, twink in ipairs(item.twinkList) do
            if twink.class == classFilter then
                return true
            end
        end
        return false
    end

    -- Der Spieler erscheint bei ROLE_NONE, wenn der Main keine Rolle hat; sonst sobald Main oder Twink passt
    local function RoleMatches(item)
        if roleFilter == ROLE_NONE then
            return type(item.role) ~= "string" or item.role == ""
        end
        if RoleHas(item.role, roleFilter) then
            return true
        end
        for _, twink in ipairs(item.twinkList) do
            if RoleHas(twink.role, roleFilter) then
                return true
            end
        end
        return false
    end

    local function RaidMatches(item)
        local chars = { item.main }
        for _, twinkName in ipairs(item.otherTwinks or {}) do
            chars[#chars + 1] = twinkName
        end
        return ns.RaidProgress ~= nil and ns.RaidProgress:HasProgress(chars)
    end

    local function RankMatches(item)
        if item.rank == rankFilter then
            return true
        end
        for _, twink in ipairs(item.twinkList) do
            if twink.rank == rankFilter then
                return true
            end
        end
        return false
    end

    local function KeyMatches(item)
        if not keyFilter or not ns.Keys then
            return true
        end
        local ok = ns.Keys:HasKey(item.main, keyFilter, true)
        return ok == true
    end

    local levelFilter = maxLevelOnly or (ownRangeOnly and ownLevel ~= nil)
    for _, item in ipairs(items) do
        if (not onlineOnly or item.isOnline)
            and (not twinksOnly or #item.twinkList > 0)
            and (not raidsOnly or RaidMatches(item))
            and (not levelFilter or LevelMatches(item))
            and (not classFilter or ClassMatches(item))
            and (not rankFilter or RankMatches(item))
            and (not roleFilter or RoleMatches(item))
            and KeyMatches(item)
            and (needle == "" or item.searchText:find(needle, 1, true) ~= nil) then
            results[#results + 1] = item
        end
    end

    if sortKey then
        local function Value(item)
            if sortKey == "main" then
                return item.mainLower
            elseif sortKey == "lvl" then
                return item.level
            elseif sortKey == "rank" then
                return item.rankIndex
            elseif sortKey == "role" then
                return item.role ~= "" and ns:LowerUTF8(item.role) or nil
            elseif sortKey == "discord" then
                return item.discord ~= "" and ns:LowerUTF8(item.discord) or nil
            elseif sortKey == "raid" then
                if not ns.RaidProgress then
                    return nil
                end
                local chars = { item.main }
                for _, twinkName in ipairs(item.otherTwinks or {}) do
                    chars[#chars + 1] = twinkName
                end
                local n = ns.RaidProgress:CountBosses(chars)
                return n > 0 and n or nil
            elseif sortKey == "keys" then
                if not ns.Keys then
                    return nil
                end
                local cnt = ns.Keys:GetKeyCount(item.main)
                if cnt == nil then
                    return nil
                end
                local lp = ns.Keys:GetLockpicking(item.main) or 0
                return cnt * 1000 + lp
            elseif sortKey == "count" then
                return #item.twinkList
            elseif sortKey == "twinkLvl" then
                return item.twinkList[1] and item.twinkList[1].level or nil
            elseif sortKey == "twink" then
                return item.twinkList[1] and item.twinkList[1].lower or nil
            end
            return nil
        end
        table.sort(results, function(a, b)
            local va, vb = Value(a), Value(b)
            if va ~= vb then
                if va == nil then
                    return false
                elseif vb == nil then
                    return true
                end
                if sortAsc then
                    return va < vb
                end
                return va > vb
            end
            if a.mainLower ~= b.mainLower then
                return a.mainLower < b.mainLower
            end
            return tostring(a.id) < tostring(b.id)
        end)
    end

    return results, #items, key
end

local function EnsureRaidDrawer()
    if raidDrawer then
        return raidDrawer
    end
    raidDrawer = CreateFrame("Frame", nil, scrollChild)
    raidDrawer:SetFrameLevel((scrollChild:GetFrameLevel() or 1) + 2)

    local bg = raidDrawer:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Buttons\\WHITE8x8")
    bg:SetAllPoints(raidDrawer)
    bg:SetVertexColor(0.13, 0.16, 0.15, 0.94)

    local topLine = raidDrawer:CreateTexture(nil, "BORDER")
    topLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    topLine:SetVertexColor(0.29, 0.33, 0.31, 0.35)
    topLine:SetHeight(ns:PixelSize(topLine))
    topLine:SetPoint("TOPLEFT", raidDrawer, "TOPLEFT", 3, 0)
    topLine:SetPoint("TOPRIGHT", raidDrawer, "TOPRIGHT", 0, 0)

    local bottomLine = raidDrawer:CreateTexture(nil, "BORDER")
    bottomLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    bottomLine:SetVertexColor(0.66, 0.70, 0.58, 0.45)
    bottomLine:SetHeight(ns:PixelSize(bottomLine))
    bottomLine:SetPoint("BOTTOMLEFT", raidDrawer, "BOTTOMLEFT", 0, 0)
    bottomLine:SetPoint("BOTTOMRIGHT", raidDrawer, "BOTTOMRIGHT", 0, 0)

    local accent = raidDrawer:CreateTexture(nil, "BORDER")
    accent:SetTexture("Interface\\Buttons\\WHITE8x8")
    accent:SetVertexColor(0.66, 0.70, 0.58, 0.90)
    accent:SetWidth(3)
    accent:SetPoint("TOPLEFT", raidDrawer, "TOPLEFT", 0, 0)
    accent:SetPoint("BOTTOMLEFT", raidDrawer, "BOTTOMLEFT", 0, 0)

    raidDrawer:Hide()
    return raidDrawer
end

local function GetRaidCard(index)
    local card = raidCardPool[index]
    if card then
        return card
    end
    EnsureRaidDrawer()
    card = CreateFrame("Button", nil, raidDrawer)
    card:SetHeight(RAID_CARD_H)
    card:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    local bg = card:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Buttons\\WHITE8x8")
    bg:SetAllPoints(card)
    bg:SetVertexColor(0.20, 0.25, 0.22, 0.95)

    local function BorderLine()
        local t = card:CreateTexture(nil, "BORDER")
        t:SetTexture("Interface\\Buttons\\WHITE8x8")
        t:SetVertexColor(0.29, 0.33, 0.31, 0.85)
        return t
    end
    local top = BorderLine()
    local px = ns:PixelSize(top)
    top:SetHeight(px)
    top:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", card, "TOPRIGHT", 0, 0)
    local bottom = BorderLine()
    bottom:SetHeight(px)
    bottom:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", 0, 0)
    local left = BorderLine()
    left:SetWidth(px)
    left:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
    local right = BorderLine()
    right:SetWidth(px)
    right:SetPoint("TOPRIGHT", card, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", 0, 0)

    local hl = card:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\Buttons\\WHITE8x8")
    hl:SetVertexColor(0.66, 0.70, 0.58, 0.16)
    hl:SetAllPoints(card)

    card.icon = card:CreateTexture(nil, "ARTWORK")
    card.icon:SetSize(24, 24)
    card.icon:SetPoint("TOPLEFT", card, "TOPLEFT", 6, -5)
    card.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    card.name = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    card.name:SetPoint("TOPLEFT", card, "TOPLEFT", 36, -5)
    card.name:SetJustifyH("LEFT")
    card.name:SetWordWrap(false)
    card.name:SetTextColor(0.90, 0.84, 0.60)

    card.count = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    card.count:SetPoint("TOPRIGHT", card, "TOPRIGHT", -6, -5)
    card.count:SetJustifyH("RIGHT")
    card.count:SetWordWrap(false)

    card.barBg = card:CreateTexture(nil, "ARTWORK")
    card.barBg:SetTexture("Interface\\Buttons\\WHITE8x8")
    card.barBg:SetVertexColor(0.05, 0.06, 0.05, 0.90)
    card.barBg:SetPoint("TOPLEFT", card, "TOPLEFT", 36, -23)
    card.barBg:SetHeight(5)

    card.barFill = card:CreateTexture(nil, "OVERLAY")
    card.barFill:SetTexture("Interface\\Buttons\\WHITE8x8")
    card.barFill:SetVertexColor(0.30, 0.78, 0.30, 1)
    card.barFill:SetPoint("TOPLEFT", card.barBg, "TOPLEFT", 0, 0)
    card.barFill:SetHeight(5)

    card:SetScript("OnEnter", function(self)
        if not GameTooltip or not self.raidInfo then
            return
        end
        local info = self.raidInfo
        local done, total = info.done or 0, info.total or 0
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine(info.name, 0.90, 0.84, 0.60)
        if total > 0 and done == total then
            GameTooltip:AddLine(string.format("Besiegte Bosse: %d / %d", done, total), 0.40, 0.90, 0.40)
        else
            GameTooltip:AddLine(string.format("Besiegte Bosse: %d / %d", done, total), 0.87, 0.89, 0.83)
        end
        GameTooltip:AddLine("Linksklick: Boss-Details öffnen", 0.72, 0.77, 0.63)
        GameTooltip:AddLine("Rechtsklick: zuklappen", 0.72, 0.77, 0.63)
        GameTooltip:Show()
    end)
    card:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    card:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            expandedRaidId = nil
            RefreshList(false)
            return
        end
        if raidDrawer and raidDrawer.raidChars and ns.RaidProgress then
            ns.RaidProgress:Show(raidDrawer.raidName, raidDrawer.raidChars)
        end
    end)

    raidCardPool[index] = card
    return card
end

local function LayoutRaidDrawer(item, raidChars, playerRaids, yOffset, availWidth)
    EnsureRaidDrawer()
    raidDrawer.raidChars = raidChars
    raidDrawer.raidName = item.main

    local usableW = math.max(RAID_CARD_MIN_W, availWidth - RAID_DRAWER_PAD_X - RAID_DRAWER_PAD_RIGHT)
    local maxCols = math.max(1, math.floor((usableW + RAID_CARD_GAP_X) / (RAID_CARD_MIN_W + RAID_CARD_GAP_X)))
    local cols = math.min(maxCols, #playerRaids)
    local cardW = math.min(RAID_CARD_MAX_W, math.floor((usableW - (cols - 1) * RAID_CARD_GAP_X) / cols))
    local barW = math.max(20, cardW - 42)
    local nameW = math.max(40, cardW - 86)

    for idx, info in ipairs(playerRaids) do
        local col = (idx - 1) % cols
        local line = math.floor((idx - 1) / cols)
        local cx = RAID_DRAWER_PAD_X + col * (cardW + RAID_CARD_GAP_X)
        local cy = RAID_DRAWER_PAD_Y + line * (RAID_CARD_H + RAID_CARD_GAP_Y)

        local card = GetRaidCard(idx)
        card.raidInfo = info
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", raidDrawer, "TOPLEFT", cx, -cy)
        card:SetWidth(cardW)
        card.icon:SetTexture(info.icon)
        card.name:SetWidth(nameW)
        card.name:SetText(info.name)

        local done, total = info.done or 0, info.total or 0
        card.count:SetText(string.format("%d / %d", done, total))
        if total > 0 and done == total then
            card.count:SetTextColor(0.40, 0.90, 0.40)
        else
            card.count:SetTextColor(0.87, 0.89, 0.83)
        end

        card.barBg:SetWidth(barW)
        if done > 0 and total > 0 then
            card.barFill:SetWidth(math.max(1, math.floor(barW * done / total)))
            card.barFill:Show()
        else
            card.barFill:Hide()
        end
        card:Show()
    end

    for idx = #playerRaids + 1, #raidCardPool do
        raidCardPool[idx].raidInfo = nil
        raidCardPool[idx]:Hide()
    end

    local lines = math.ceil(#playerRaids / cols)
    local drawerH = RAID_DRAWER_PAD_Y * 2 + lines * RAID_CARD_H + (lines - 1) * RAID_CARD_GAP_Y
    raidDrawer:ClearAllPoints()
    raidDrawer:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -yOffset)
    raidDrawer:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", 0, -yOffset)
    raidDrawer:SetHeight(drawerH)
    raidDrawer:Show()
    return drawerH
end

local function HasActiveFilters()
    return (searchQuery or "") ~= ""
        or onlineOnly
        or twinksOnly
        or maxLevelOnly
        or ownRangeOnly
        or raidsOnly
        or classFilter ~= nil
        or rankFilter ~= nil
        or roleFilter ~= nil
        or keyFilter ~= nil
end

RefreshList = function(resetScroll)
    if not scrollFrame or not scrollChild then
        return
    end

    UpdateMembersHeaderStat()
    if resetFiltersBtn then
        resetFiltersBtn:SetActive(HasActiveFilters())
    end
    local items, totalPlayers, dataKey = CollectFilteredProfiles()
    local count = #items
    local layout = ComputeLayout(currentAvailWidth)

    local renderKey = table.concat({
        dataKey,
        searchQuery or "",
        onlineOnly and "1" or "0",
        twinksOnly and "1" or "0",
        raidsOnly and "1" or "0",
        maxLevelOnly and "1" or "0",
        ownRangeOnly and "1" or "0",
        ownRangeOnly and tostring(UnitLevel and UnitLevel("player")) or "",
        tostring(expandedId),
        tostring(expandedRaidId),
        tostring(classFilter),
        tostring(rankFilter),
        tostring(roleFilter),
        tostring(keyFilter),
        tostring(ns.Keys and ns.Keys:GetRevision() or 0),
        tostring(sortKey) .. (sortAsc and "a" or "d"),
        layout.availWidth,
    }, "|")

    if not resetScroll and renderKey == lastRenderKey then
        return
    end
    lastRenderKey = renderKey

    UpdateHeaderLayout(layout)

    local display = {}
    for _, item in ipairs(items) do
        local expanded = (expandedId ~= nil and item.id == expandedId and #item.twinkList > 0)
        local headTwink = nil
        if expanded then
            headTwink = item.twinkList[1]
        elseif item.twinkList[1] and item.twinkList[1].online then
            headTwink = item.twinkList[1]
        end
        table.insert(display, { item = item, twink = headTwink, expanded = expanded })
        if expanded then
            for k = 2, #item.twinkList do
                table.insert(display, { item = item, twink = item.twinkList[k], sub = true })
            end
        end
    end

    local function SetTwinkCells(row, twink)
        if twink then
            row.twinkDot:SetTexture(twink.online and "Interface\\FriendsFrame\\StatusIcon-Online"
                or "Interface\\FriendsFrame\\StatusIcon-Offline")
            row.twinkDot:Show()
            row.twinkText:SetText(twink.name)
            row.twinkText:SetTextColor(ns:GetClassColor(twink.class, nil, 0.87, 0.89, 0.83))
            row.twinkText:SetAlpha(twink.online and 1 or 0.6)
            row.twinkLevelText:SetText(twink.level and tostring(twink.level) or "-")
            row.twinkLevelText:SetTextColor(0.87, 0.89, 0.83)
            row.twinkLevelText:SetAlpha(twink.online and 1 or 0.6)
        else
            row.twinkLevelText:SetText("")
            row.twinkLevelText:SetAlpha(1)
            row.twinkDot:Hide()
            row.twinkText:SetText("-")
            row.twinkText:SetTextColor(0.55, 0.59, 0.50)
            row.twinkText:SetAlpha(1)
        end
    end

    local y = 0
    local drawerShown = false
    for i, d in ipairs(display) do
        local item = d.item
        local row = GetOrCreateRow(i)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -y)
        row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", 0, -y)
        row:SetHeight(ROW_HEIGHT)
        y = y + ROW_HEIGHT
        ApplyRowLayout(row, layout)

        row.entry = item
        row.sub = d.sub and d.twink or nil

        if d.sub then
            row.bg:SetVertexColor(0.66, 0.70, 0.58, 0.09)
            row.sepLine:Show()
            row.raidAccent:Hide()
            row.raidTopLine:Hide()
            row.onlineDot:Hide()
            row.mainText:SetText("")
            row.mainText:SetAlpha(1)
            row.addonIcon:Hide()
            row.addonHit:Hide()
            row.addonChars = nil
            ClearRaidCells(row)
            ClearKeyCell(row)
            row.levelText:SetText("")
            if d.twink and type(d.twink.rank) == "string" and d.twink.rank ~= "" then
                row.rankText:SetText(d.twink.rank)
                row.rankText:SetTextColor(0.87, 0.89, 0.83)
                row.rankText:SetAlpha(d.twink.online and 1 or 0.6)
            else
                row.rankText:SetText("-")
                row.rankText:SetTextColor(0.55, 0.59, 0.50)
                row.rankText:SetAlpha(1)
            end
            row.roleText:SetText("")
            SetRowRoleIcons(row, nil)
            row.discordText:SetText("")
            row.countText:SetText("")
            SetTwinkCells(row, d.twink)
        else
            row.bg:SetVertexColor(0.46, 0.53, 0.47, 0.00)
            row.sepLine:Show()
            row.raidAccent:Hide()
            row.raidTopLine:Hide()

            local mainOnline = item.mainOnline == true
            row.onlineDot:Show()
            row.onlineDot:SetTexture(mainOnline and "Interface\\FriendsFrame\\StatusIcon-Online"
                or "Interface\\FriendsFrame\\StatusIcon-Offline")
            row.mainText:SetTextColor(ns:GetClassColor(item.class, nil, 0.87, 0.89, 0.83))
            row.mainText:SetAlpha(mainOnline and 1 or 0.6)
            row.mainText:SetText(item.main)

            local chars = GetItemAddonChars(item)
            row.addonChars = chars
            if chars then
                row.addonIcon:Show()
                row.addonHit:Show()
            else
                row.addonIcon:Hide()
                row.addonHit:Hide()
            end

            local raidChars = { item.main }
            for _, twinkName in ipairs(item.otherTwinks or {}) do
                raidChars[#raidChars + 1] = twinkName
            end
            local playerRaids = ns.RaidProgress and ns.RaidProgress:GetPlayerRaids(raidChars) or {}
            if #playerRaids > 0 then
                row.raidChars = raidChars
                row.raidName = item.main
                row.raidList = playerRaids
                row.raidItemId = item.id
                local r1, r2, r3 = EvaluatePlayerRaids(playerRaids)
                if r1 == 0 and r2 == 0 and r3 == 0 then
                    row.raidIcon:Hide()
                else
                    local key = string.format("%d%d%d", r1, r2, r3)
                    row.raidIcon:SetTexture(RAID_ICON_TEX_PREFIX .. key .. ".tga")
                    row.raidIcon:Show()
                end
                local raidOpen = (expandedRaidId ~= nil and item.id == expandedRaidId)
                row.raidBtn:Show()
                if raidOpen then
                    row.bg:SetVertexColor(0.22, 0.27, 0.24, 0.92)
                    row.sepLine:Hide()
                    row.raidAccent:Show()
                    row.raidTopLine:Show()
                    y = y + LayoutRaidDrawer(item, raidChars, playerRaids, y, layout.availWidth)
                    drawerShown = true
                end
            else
                ClearRaidCells(row)
            end

            if ns.Keys then
                row.keyChar = item.main
                local rec = ns.Keys:GetRecord(item.main)
                row.keyBtn:Show()
                if rec then
                    local cnt = ns.Keys:GetKeyCount(item.main) or 0
                    local lp = ns.Keys:GetLockpicking(item.main) or 0
                    local matchMode = nil
                    if keyFilter then
                        local _, m = ns.Keys:HasKey(item.main, keyFilter, true)
                        matchMode = m
                    end
                    local nextX = 0
                    if cnt > 0 then
                        row.keyText:SetText(tostring(cnt))
                        row.keyText:SetTextColor(0.92, 0.94, 0.88)
                        nextX = (cnt >= 10) and 18 or 11
                        row.keyIcon:ClearAllPoints()
                        row.keyIcon:SetPoint("LEFT", row.keyBtn, "LEFT", nextX, 0)
                        row.keyIcon:Show()
                        nextX = nextX + 17
                    elseif lp > 0 then
                        row.keyText:SetText("")
                        row.keyIcon:Hide()
                    else
                        row.keyText:SetText("0")
                        row.keyText:SetTextColor(0.55, 0.59, 0.50)
                        row.keyIcon:Hide()
                    end
                    if lp > 0 then
                        row.lockIcon:ClearAllPoints()
                        row.lockIcon:SetPoint("LEFT", row.keyBtn, "LEFT", nextX, 0)
                        row.lockIcon:SetAlpha((matchMode == "lockpick") and 1 or 0.9)
                        row.lockIcon:Show()
                        if matchMode == "lockpick" and cnt == 0 then
                            row.keyText:SetText(tostring(lp))
                            row.keyText:SetTextColor(1.00, 0.96, 0.41)
                            row.lockIcon:ClearAllPoints()
                            row.lockIcon:SetPoint("LEFT", row.keyBtn, "LEFT", 25, 0)
                        end
                    else
                        row.lockIcon:Hide()
                    end
                else
                    row.keyText:SetText("-")
                    row.keyText:SetTextColor(0.55, 0.59, 0.50)
                    row.keyIcon:Hide()
                    row.lockIcon:Hide()
                end
            else
                ClearKeyCell(row)
            end

            row.levelText:SetText(item.level and tostring(item.level) or "-")
            row.levelText:SetTextColor(0.87, 0.89, 0.83)

            row.rankText:SetAlpha(1)
            if item.rank ~= "" then
                row.rankText:SetText(item.rank)
                row.rankText:SetTextColor(0.87, 0.89, 0.83)
            else
                row.rankText:SetText("-")
                row.rankText:SetTextColor(0.55, 0.59, 0.50)
            end

            if item.role ~= "" and SetRowRoleIcons(row, item.role) > 0 then
                row.roleText:SetText("")
            elseif item.role ~= "" then
                SetRowRoleIcons(row, nil)
                row.roleText:SetText(item.role)
                row.roleText:SetTextColor(0.87, 0.89, 0.83)
            else
                SetRowRoleIcons(row, nil)
                row.roleText:SetText("-")
                row.roleText:SetTextColor(0.55, 0.59, 0.50)
            end

            if item.discord ~= "" then
                row.discordText:SetText(EscapeWoWText(item.discord))
                row.discordText:SetTextColor(0.75, 0.78, 0.70)
            else
                row.discordText:SetText("-")
                row.discordText:SetTextColor(0.55, 0.59, 0.50)
            end

            local twinkCount = #item.twinkList
            if twinkCount > 0 then
                row.countText:SetText(tostring(twinkCount))
                row.countText:SetTextColor(0.66, 0.70, 0.58)
            else
                row.countText:SetText("-")
                row.countText:SetTextColor(0.55, 0.59, 0.50)
            end

            SetTwinkCells(row, d.twink)
        end

        row:Show()
    end

    if raidDrawer and not drawerShown then
        raidDrawer.raidChars = nil
        raidDrawer.raidName = nil
        raidDrawer:Hide()
    end

    for i = #display + 1, #rowPool do
        rowPool[i].entry = nil
        rowPool[i].sub = nil
        rowPool[i].addonChars = nil
        rowPool[i].addonHit:Hide()
        rowPool[i].sepLine:Show()
        rowPool[i].raidAccent:Hide()
        rowPool[i].raidTopLine:Hide()
        ClearRaidCells(rowPool[i])
        ClearKeyCell(rowPool[i])
        rowPool[i]:Hide()
    end

    scrollChild:SetHeight(math.max(1, y))

    if emptyText then
        if count == 0 then
            emptyText:Show()
        else
            emptyText:Hide()
        end
    end

    if statusText then
        statusText:SetText(string.format("%d von %d angezeigt", count, totalPlayers))
    end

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

-- Für Einstellungen > Profil: aktueller Discord-Stand des eigenen Profils
-- Rückgabe: Text, ob er aus dem zentralen Mapping stammt (dann nicht änderbar)
function ns:GetOwnDiscordInfo()
    RefreshOwnProfileUI()
    local own = ns.Sync and type(ns.Sync.GetOwnProfile) == "function" and ns.Sync:GetOwnProfile() or nil
    local value = (type(own) == "table" and type(own.discord) == "string") and own.discord or ""
    if hasMappedDiscord and lastMappedDiscord then
        return lastMappedDiscord, true
    end
    return value, false
end

function ns:SaveOwnDiscord(value)
    if hasMappedDiscord or not ns.Sync or type(ns.Sync.UpdateOwnProfile) ~= "function" then
        return false
    end
    local own = ns.Sync:GetOwnProfile()
    ns.Sync:UpdateOwnProfile(tostring(value or ""), own and own.main, own and own.twinks)
    lastSyncedOwnUpdatedAt = nil
    RefreshOwnProfileUI(true)
    return true
end

-- Zuordnung Twink -> Main aus den Gildennotizen für die eigene Liste: die bestehende Auswertung, ergänzt um Notizen
-- "Twink <Name>" / "Twink von <Name>", deren Name sich eindeutig einem Gildenmitglied zuordnen lässt
-- (genauer Name, Schreibweise oder eindeutiger Vorname)
local function NoteMap()
    local map = {}
    if type(ns.GetNoteTwinkAssignments) == "function" then
        for twinkName, mainName in pairs(ns:GetNoteTwinkAssignments()) do
            map[twinkName] = mainName
        end
    end
    local roster = ns:GetRoster()
    if roster.loaded and type(roster.note) == "table" and type(ns.ResolveGuildMemberName) == "function" then
        for name, rawNote in pairs(roster.note) do
            if not map[name] and type(rawNote) == "string" then
                local note = rawNote:gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
                local lower = ns:LowerUTF8(note)
                local candidate
                if lower:sub(1, 10) == "twink von " then
                    candidate = note:sub(11)
                elseif lower:sub(1, 6) == "twink " then
                    candidate = note:sub(7)
                end
                if candidate then
                    candidate = candidate:gsub("%s*[%-%/|,%(%[].*$", ""):match("^%s*(.-)%s*$") or ""
                    local target = candidate ~= "" and ns:ResolveGuildMemberName(candidate) or nil
                    if target and target ~= name then
                        map[name] = target
                    end
                end
            end
        end
    end
    return map
end

-- Eigene Twink-Liste: Gildennotiz ist nur die Vorgabe zum erstmaligen Einlesen. Sobald der Spieler selbst etwas
-- ändert (Main, hinzufügen, entfernen), gilt nur noch seine Liste.
local function OwnEdit()
    if type(AeternumDB) ~= "table" then
        return { removed = {} }
    end
    if type(AeternumDB.ownTwinks) ~= "table" then
        AeternumDB.ownTwinks = { custom = false, removed = {} }
    end
    if type(AeternumDB.ownTwinks.removed) ~= "table" then
        AeternumDB.ownTwinks.removed = {}
    end
    return AeternumDB.ownTwinks
end

local function PerformResetTwinks()
    if not ns.Sync then
        return
    end
    local own, _, currentPlayer = ns.Sync:GetOwnProfile()
    if currentPlayer == "" then
        return
    end
    -- Neu einlesen ausschließlich aus den Gildennotizen: Main laut Notiz (sonst der aktuelle Charakter) und seine Twinks
    local assignments = NoteMap()
    -- Gildennotizen arbeiten mit Namen ohne Realm
    local currentShort = ns:StripRealm(currentPlayer)
    -- Main laut Notiz bestimmen: Notiz des aktuellen Charakters, sonst die Notizen der bisher bekannten eigenen Charaktere
    local mainShort = assignments[currentShort]
    if not mainShort then
        local known, knownList = {}, {}
        local function AddKnown(name)
            local short = type(name) == "string" and ns:StripRealm(name) or ""
            if short ~= "" and not known[short] then
                known[short] = true
                knownList[#knownList + 1] = short
            end
        end
        if type(own) == "table" then
            AddKnown(own.main)
            for _, n in ipairs(own.twinks or {}) do
                AddKnown(n)
            end
        end
        AddKnown(currentPlayer)
        local pointed, pointedCount = nil, 0
        for _, short in ipairs(knownList) do
            local m = assignments[short]
            if m and m ~= pointed then
                pointed = m
                pointedCount = pointedCount + 1
            end
        end
        if pointedCount == 1 then
            mainShort = pointed
        else
            for _, short in ipairs(knownList) do
                for _, noteMain in pairs(assignments) do
                    if noteMain == short then
                        mainShort = short
                        break
                    end
                end
                if mainShort then
                    break
                end
            end
        end
    end
    mainShort = mainShort or currentShort
    local mainName = (mainShort == currentShort) and currentPlayer or mainShort
    local list = { mainName }
    local seen = { [mainName] = true, [mainShort] = true }
    if not seen[currentPlayer] and not seen[currentShort] then
        seen[currentPlayer] = true
        list[#list + 1] = currentPlayer
    end
    local fromNote = {}
    for twinkName, noteMain in pairs(assignments) do
        if noteMain == mainShort and not seen[twinkName] then
            fromNote[#fromNote + 1] = twinkName
        end
    end
    table.sort(fromNote)
    for _, name in ipairs(fromNote) do
        seen[name] = true
        list[#list + 1] = name
    end
    local edit = OwnEdit()
    edit.custom = false
    edit.removed = {}
    local discordVal = type(own) == "table" and own.discord or ""
    ns.Sync:UpdateOwnProfile(discordVal, mainName, list)
    lastSyncedOwnUpdatedAt = nil
    RefreshOwnProfileUI(true)
    ShowFeedback("Twinks zurückgesetzt")
    if type(ns.OwnProfileChangedHook) == "function" then
        ns.OwnProfileChangedHook()
    end
end

-- Für Einstellungen > Profil: eigener Main und alle eigenen Charaktere (Main zuerst)
-- Rückgabe: Liste (Main zuerst), Main, aktueller Charakter, meta[name] = "note" für aus der Gildennotiz gelesene Einträge
function ns:GetOwnCharacters()
    if not ns.Sync or type(ns.Sync.GetOwnProfile) ~= "function" then
        return {}, nil, "", {}
    end
    local own, _, currentPlayer = ns.Sync:GetOwnProfile()
    local mainName = (type(own) == "table" and type(own.main) == "string" and own.main ~= "") and own.main
        or (currentPlayer ~= "" and currentPlayer or nil)
    local list, seen, meta = {}, {}, {}
    local function Add(name)
        if type(name) == "string" and name ~= "" and not seen[name] then
            seen[name] = true
            list[#list + 1] = name
            return true
        end
        return false
    end
    if mainName then
        Add(mainName)
    end
    if type(own) == "table" and type(own.twinks) == "table" then
        for _, name in ipairs(own.twinks) do
            Add(name)
        end
    elseif currentPlayer ~= "" then
        Add(currentPlayer)
    end
    local edit = OwnEdit()
    local noteMap = NoteMap()
    local shortSet = {}
    for _, name in ipairs(list) do
        shortSet[ns:StripRealm(name)] = true
    end
    -- Herkunft "Gildennotiz": alle Einträge, deren Notiz auf einen eigenen Charakter zeigt (bleibt nach dem Zurücksetzen erhalten)
    local mainShort = mainName and ns:StripRealm(mainName) or nil
    for _, name in ipairs(list) do
        local short = ns:StripRealm(name)
        if short ~= mainShort and noteMap[short] and shortSet[noteMap[short]] then
            meta[name] = "note"
        end
    end
    -- solange die Liste nicht selbst geändert wurde, ergänzt die Gildennotiz fehlende Twinks
    if not edit.custom then
        local fromNote = {}
        for twinkName, noteMain in pairs(noteMap) do
            if shortSet[noteMain] and not shortSet[twinkName] and not edit.removed[twinkName] then
                fromNote[#fromNote + 1] = twinkName
            end
        end
        table.sort(fromNote)
        for _, name in ipairs(fromNote) do
            if Add(name) then
                meta[name] = "note"
            end
        end
    end
    return list, mainName, currentPlayer, meta
end

local function CommitOwn(mainName, list)
    local own = ns.Sync:GetOwnProfile()
    local discordVal = type(own) == "table" and own.discord or ""
    ns.Sync:UpdateOwnProfile(discordVal, mainName, list)
    lastSyncedOwnUpdatedAt = nil
    RefreshOwnProfileUI(true)
    if type(ns.OwnProfileChangedHook) == "function" then
        ns.OwnProfileChangedHook()
    end
end

function ns:SetOwnMain(name)
    if not ns.Sync then
        return false
    end
    local list = ns:GetOwnCharacters()
    local found = false
    for _, n in ipairs(list) do
        if n == name then
            found = true
        end
    end
    if not found then
        return false
    end
    OwnEdit().custom = true
    CommitOwn(name, list)
    return true
end

-- Rückgabe: true oder false, Fehlertext
function ns:AddOwnTwink(rawName, confirmed)
    if not ns.Sync then
        return false, "Nicht verfügbar."
    end
    -- Charaktername besteht auf Forever aus Vorname und Nachname (ein Leerzeichen dazwischen)
    local name = ns:StripRealm((tostring(rawName or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")))
    if name == "" then
        return false, "Bitte einen Namen eingeben."
    end
    if name:find("[%d%c|,;%-%+%*/]") or #name > 40 then
        return false, "Ungültiger Charaktername."
    end
    local roster = ns:GetRoster()
    local inGuild = false
    if roster.loaded and type(ns.ResolveGuildMemberName) == "function" then
        local guildName = ns:ResolveGuildMemberName(name)
        if guildName then
            name, inGuild = guildName, true
        end
    end
    local list, mainName = ns:GetOwnCharacters()
    for _, n in ipairs(list) do
        if ns:LowerUTF8(n) == ns:LowerUTF8(name) then
            return false, "Ist schon in der Liste."
        end
    end
    -- Ob ein Charakter außerhalb der Gilde existiert, lässt sich nicht prüfen: Name zur Kontrolle bestätigen lassen
    if not inGuild and not confirmed then
        return "confirm", name
    end
    local edit = OwnEdit()
    edit.custom = true
    edit.removed[name] = nil
    list[#list + 1] = name
    CommitOwn(mainName or name, list)
    return true
end

-- Main und der aktuell eingeloggte Charakter lassen sich nicht entfernen
function ns:RemoveOwnTwink(name)
    if not ns.Sync then
        return false
    end
    local list, mainName, currentPlayer = ns:GetOwnCharacters()
    if name == mainName or name == currentPlayer then
        return false
    end
    local newList = {}
    for _, n in ipairs(list) do
        if n ~= name then
            newList[#newList + 1] = n
        end
    end
    local edit = OwnEdit()
    edit.custom = true
    edit.removed[name] = true
    CommitOwn(mainName, newList)
    return true
end

function ns:AskResetTwinks()
    if not ns.Sync then
        return
    end
    local _, _, currentPlayer = ns.Sync:GetOwnProfile()
    if currentPlayer == "" then
        return
    end
    if type(StaticPopupDialogs) == "table" and type(StaticPopup_Show) == "function" then
        StaticPopup_Show("AETERNUM_CONFIRM_RESET_TWINKS", currentPlayer)
    else
        PerformResetTwinks()
    end
end

if type(StaticPopupDialogs) == "table" then
    StaticPopupDialogs["AETERNUM_CONFIRM_RESET_TWINKS"] = {
        text = "Möchtest du deine Twink-Liste wirklich zurücksetzen?\n\nDie Liste wird neu aus den Gildennotizen eingelesen. Eigene Änderungen gehen verloren.",
        button1 = YES or "Ja",
        button2 = CANCEL or "Abbrechen",
        OnAccept = PerformResetTwinks,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

local function Build(parent)
    rootFrame = parent

    local panelTemplate = BackdropTemplateMixin and "BackdropTemplate" or nil
    profilePanel = CreateFrame("Frame", nil, parent, panelTemplate)
    profilePanel:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    profilePanel:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 0)
    profilePanel:SetHeight(112)

    if type(profilePanel.SetBackdrop) == "function" then
        profilePanel:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        profilePanel:SetBackdropColor(0.11, 0.14, 0.13, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(profilePanel, 0.11, 0.14, 0.13)
        profilePanel:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end

    local profileTitle = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    profileTitle:SetPoint("TOPLEFT", profilePanel, "TOPLEFT", 12, -8)
    profileTitle:SetText("Mein Profil")
    P.titleFS = profileTitle
    profileTitle:SetTextColor(0.87, 0.90, 0.78)

    feedbackText = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    feedbackText:SetPoint("TOPRIGHT", profilePanel, "TOPRIGHT", -12, -10)
    feedbackText:SetJustifyH("RIGHT")
    feedbackText:SetTextColor(0.35, 0.90, 0.35)
    feedbackText:SetText("")

    local profileLine = profilePanel:CreateTexture(nil, "ARTWORK")
    profileLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    profileLine:SetVertexColor(0.29, 0.33, 0.31, 0.70)
    profileLine:SetHeight(ns:PixelSize(profileLine))
    profileLine:SetPoint("TOPLEFT", profilePanel, "TOPLEFT", 10, -30)
    profileLine:SetPoint("TOPRIGHT", profilePanel, "TOPRIGHT", -10, -30)

    mainLabel = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    mainLabel:SetJustifyH("LEFT")
    mainLabel:SetWordWrap(false)

    twinksLabel = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    twinksLabel:SetJustifyH("LEFT")
    twinksLabel:SetJustifyV("TOP")
    -- viele Twinks: auf max. 2 Zeilen begrenzen (der Rest wird mit "..." gekürzt, volle Liste im Tooltip)
    twinksLabel:SetWordWrap(true)
    if type(twinksLabel.SetMaxLines) == "function" then
        twinksLabel:SetMaxLines(2)
    end
    P.twinksHover = CreateFrame("Frame", nil, profilePanel)
    P.twinksHover:EnableMouse(true)
    P.twinksHover:SetScript("OnEnter", function(self)
        if not GameTooltip or #P.twinkNames == 0 then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_NONE")
        GameTooltip:ClearLines()
        GameTooltip:AddLine(string.format("Twinks (%d)", #P.twinkNames), 1, 0.82, 0)
        for _, text in ipairs(P.twinkNames) do
            GameTooltip:AddLine(text, 1, 1, 1)
        end
        -- neben dem Mauszeiger, nach rechts oben versetzt (steht über den Twink-Namen)
        local cx, cy = GetCursorPosition()
        local scale = (UIParent and UIParent:GetEffectiveScale()) or 1
        GameTooltip:ClearAllPoints()
        GameTooltip:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", cx / scale + 14, cy / scale + 18)
        GameTooltip:Show()
    end)
    P.twinksHover:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    -- Meine Rolle: eigener Bereich rechts, Überschrift wie "Mein Profil"
    P.roleLabel = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    P.roleLabel:SetJustifyH("LEFT")
    P.roleLabel:SetText("Meine Rolle")
    P.roleLabel:SetTextColor(0.87, 0.90, 0.78)
    P.roleSep = profilePanel:CreateTexture(nil, "ARTWORK")
    P.roleSep:SetTexture("Interface\\Buttons\\WHITE8x8")
    P.roleSep:SetVertexColor(0.29, 0.33, 0.31, 0.90)
    P.roleSep:SetWidth(ns:PixelSize(P.roleSep))
    P.roleIcon = profilePanel:CreateTexture(nil, "ARTWORK")
    P.roleIcon:SetSize(36, 36)
    P.roleValue = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    P.roleValue:SetJustifyH("LEFT")
    P.roleValue:SetTextColor(0.87, 0.89, 0.83)

    rankLabel = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    rankLabel:SetJustifyH("LEFT")
    rankLabel:SetWordWrap(false)

    discordLabel = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    discordLabel:SetJustifyH("LEFT")
    discordLabel:SetText("Discord:")
    discordLabel:SetTextColor(1, 0.82, 0)

    P.profLabel = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    P.profLabel:SetJustifyH("LEFT")
    P.profLabel:SetText("Berufe:")
    P.profLabel:SetTextColor(1, 0.82, 0)
    -- Berufe: eine Textzeile je Beruf (untereinander, bündig hinter "Berufe:")
    P.profLines = {}
    for i = 1, P.maxLines do
        local line = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        line:SetJustifyH("LEFT")
        line:SetWordWrap(false)
        line:SetTextColor(0.87, 0.89, 0.83)
        P.profLines[i] = line
    end
    P.profValue = P.profLines[1]

    discordValueText = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    discordValueText:SetJustifyH("LEFT")
    discordValueText:SetWordWrap(false)
    discordValueText:SetTextColor(0.87, 0.89, 0.83)
    discordValueText:Hide()

    -- Tooltip auf Discord-Zeile: Hinweis, wenn der Name aus dem zentralen Mapping kommt
    local discordHover = CreateFrame("Frame", nil, profilePanel)
    discordHover:EnableMouse(true)
    discordHover:SetPoint("TOPLEFT", discordLabel, "TOPLEFT", 0, 0)
    discordHover:SetPoint("BOTTOMRIGHT", discordValueText, "BOTTOMRIGHT", 0, 0)
    discordHover:SetScript("OnEnter", function(self)
        if hasMappedDiscord and GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Discord", 1, 0.82, 0)
            GameTooltip:AddLine("Aus dem zentralen Mapping, keine manuelle Änderung möglich.", 0.87, 0.89, 0.83, true)
            GameTooltip:Show()
        end
    end)
    discordHover:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    discordHintText = profilePanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    discordHintText:SetJustifyH("LEFT")
    discordHintText:SetWordWrap(false)
    discordHintText:SetTextColor(0.55, 0.59, 0.50)

    local function LayoutProfilePanel()
        if not profilePanel then
            return
        end
        local w = tonumber(profilePanel:GetWidth()) or 0
        if w < 200 then
            w = 854
        end
        local roleAreaW = 150
        local sepX = w - 12 - roleAreaW - 10
        local leftArea = sepX - 12
        local leftW = math.floor(math.max(190, leftArea * 0.55))
        local colX = 12 + leftW + 14

        -- senkrechter Trenner und "Meine Rolle" rechts
        P.roleSep:ClearAllPoints()
        P.roleSep:SetPoint("TOPLEFT", profilePanel, "TOPLEFT", sepX, -8)
        P.roleSep:SetPoint("BOTTOMLEFT", profilePanel, "BOTTOMLEFT", sepX, 8)
        P.roleLabel:ClearAllPoints()
        P.areaLeft = sepX + 1
        P.areaRight = w - 4
        P.roleLabel:SetPoint("TOPLEFT", profilePanel, "TOPLEFT", P.areaLeft, -8)
        P.roleLabel:SetWidth(P.areaRight - P.areaLeft)
        P.roleLabel:SetJustifyH("CENTER")
        P.PlaceOwnRole()

        mainLabel:ClearAllPoints()
        mainLabel:SetPoint("TOPLEFT", profilePanel, "TOPLEFT", 12, -38)
        mainLabel:SetWidth(leftW)

        -- Twinks: bis zu 2 Zeilen, Höhe passt sich an; Gildenrang hängt direkt darunter
        twinksLabel:ClearAllPoints()
        twinksLabel:SetPoint("TOPLEFT", profilePanel, "TOPLEFT", 12, -56)
        twinksLabel:SetWidth(leftW)
        P.twinksHover:ClearAllPoints()
        P.twinksHover:SetPoint("TOPLEFT", twinksLabel, "TOPLEFT", 0, 0)
        P.twinksHover:SetPoint("BOTTOMRIGHT", twinksLabel, "BOTTOMRIGHT", 0, 0)

        rankLabel:ClearAllPoints()
        rankLabel:SetPoint("TOPLEFT", twinksLabel, "BOTTOMLEFT", 0, -4)
        rankLabel:SetWidth(leftW)

        -- Discord: ganz rechts im linken Bereich, Name rechts neben der Überschrift
        local discBlockW = 150
        local discX = sepX - 12 - discBlockW
        discordLabel:ClearAllPoints()
        discordLabel:SetPoint("TOPLEFT", profilePanel, "TOPLEFT", discX, -38)
        discordLabel:SetWidth(math.ceil(discordLabel:GetStringWidth() or 50) + 2)
        discordLabel:SetJustifyH("LEFT")
        discordValueText:ClearAllPoints()
        discordValueText:SetPoint("TOPLEFT", discordLabel, "TOPRIGHT", 6, 0)
        discordValueText:SetWidth(math.max(40, discBlockW - 56))
        discordValueText:SetJustifyH("LEFT")

        -- Berufe: mittig zwischen den Zeilen links und Discord, ein Beruf pro Zeile unter der Überschrift
        P.gapLeft = colX
        P.gapRight = discX
        for i, line in ipairs(P.profLines) do
            line:ClearAllPoints()
            if i == 1 then
                line:SetPoint("TOPLEFT", P.profLabel, "BOTTOMLEFT", 0, -4)
            else
                line:SetPoint("TOPLEFT", P.profLines[i - 1], "BOTTOMLEFT", 0, -1)
            end
            line:SetWidth(math.max(80, discX - P.gapLeft - 12))
        end
        P.profLabel:SetWidth(math.ceil(P.profLabel:GetStringWidth() or 46) + 2)
        P.PlaceProfBlock()

        -- Hinweis rechts neben "Mein Profil"
        discordHintText:ClearAllPoints()
        discordHintText:SetPoint("LEFT", profileTitle, "RIGHT", 12, -1)
        discordHintText:SetWidth(320)
    end
    layoutProfilePanel = LayoutProfilePanel
    LayoutProfilePanel()
    profilePanel:SetScript("OnSizeChanged", LayoutProfilePanel)

    local controlsY = -120

    -- Filterelemente in Reihenfolge; LayoutFilters bricht sie bei Platzmangel einzeln in die nächste Zeile um
    local filterItems = {}

    local searchLabel = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    searchLabel:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, controlsY - 5)
    searchLabel:SetText("Suche:")
    searchLabel:SetTextColor(0.87, 0.89, 0.83)

    local searchBox = CreateFrame("EditBox", "AeternumMembersSearchBox", parent, "InputBoxTemplate")
    searchBox:SetSize(130, 24)
    searchBox:SetPoint("LEFT", searchLabel, "RIGHT", 6, 0)
    searchBox:SetAutoFocus(false)
    searchBox:SetMaxLetters(50)

    local searchPlaceholder = searchBox:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    searchPlaceholder:SetPoint("LEFT", searchBox, "LEFT", 4, 0)
    searchPlaceholder:SetText("Name, Discord, Rolle...")
    -- Suchfeld so breit, dass der Beispieltext nicht darüber hinausgeht
    searchBox:SetWidth(ns.UI:GetSearchBoxWidth(parent))

    searchBox:SetScript("OnEditFocusGained", function()
        searchPlaceholder:Hide()
    end)

    searchBox:SetScript("OnEditFocusLost", function(self)
        if (self:GetText() or "") == "" then
            searchPlaceholder:Show()
        end
    end)

    searchBox:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        if text == "" then
            searchPlaceholder:Show()
        else
            searchPlaceholder:Hide()
        end
        searchQuery = text
        RefreshList(true)
    end)

    searchBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)

    local searchClearBtn = ns.UI:AttachSearchClearButton(searchBox)


    local function AddCheck(globalName, text, filterKey, onClick)
        local check = CreateFrame("CheckButton", globalName, parent, "UICheckButtonTemplate")
        check:SetSize(24, 24)
        local label = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        label:SetPoint("LEFT", check, "RIGHT", 2, 0)
        label:SetText(text)
        label:SetTextColor(0.87, 0.89, 0.83)
        local saved = ns:GetFilter("members", filterKey, false)
        check:SetChecked(saved)
        onClick(saved)
        check:SetScript("OnClick", function(self)
            local value = self:GetChecked() and true or false
            ns:SetFilter("members", filterKey, value)
            onClick(value)
            RefreshList(true)
        end)
        filterItems[#filterItems + 1] = { kind = "check", frame = check, label = label, filterKey = filterKey }
        return label
    end

    AddCheck("AeternumMembersOnlineOnlyCheck", "Nur Online", "online", function(v)
        onlineOnly = v
    end)
    AddCheck("AeternumMembersTwinksOnlyCheck", "Mit Twinks", "twinks", function(v)
        twinksOnly = v
    end)
    AddCheck("AeternumMembersMaxLevelCheck", "Nur 60", "max60", function(v)
        maxLevelOnly = v
    end)
    AddCheck("AeternumMembersOwnRangeCheck", "Level ±4", "ownRange", function(v)
        ownRangeOnly = v
    end)
    AddCheck("AeternumMembersRaidsOnlyCheck", "Raids", "raids", function(v)
        raidsOnly = v
    end)

    classFilter = ns:GetFilterString("members", "class")
    do
        local valid = { main = true, lvl = true, rank = true, role = true, discord = true, raid = true, keys = true, count = true, twinkLvl = true, twink = true }
        local saved = ns:GetFilterString("members", "sortKey")
        sortKey = (saved and valid[saved]) and saved or nil
        sortAsc = ns:GetFilter("members", "sortAsc", true)
    end
    classDropdown = ns.UI:CreateClassDropdown(parent, 122, classFilter, function(token)
        classFilter = token
        ns:SetFilterString("members", "class", token)
        RefreshList(true)
    end)
    filterItems[#filterItems + 1] = { kind = "dropdown", frame = classDropdown }

    rankFilter = ns:GetFilterString("members", "rank")
    local function RankOptions()
        local roster = ns:GetRoster()
        local order, list = {}, {}
        for name, rank in pairs(roster.rank or {}) do
            local index = (roster.rankIndex or {})[name]
            if type(rank) == "string" and rank ~= "" and (order[rank] == nil or (index and index < order[rank])) then
                order[rank] = index or 99
            end
        end
        for rank, index in pairs(order) do
            list[#list + 1] = { key = rank, label = rank, index = index }
        end
        table.sort(list, function(x, y)
            if x.index ~= y.index then
                return x.index < y.index
            end
            return ns:LowerUTF8(x.label) < ns:LowerUTF8(y.label)
        end)
        return list
    end
    local rankDropdown = ns.UI:CreateDropdown(parent, 126, "Alle Ränge", rankFilter, RankOptions, function(key)
        rankFilter = key
        ns:SetFilterString("members", "rank", key)
        RefreshList(true)
    end)
    filterItems[#filterItems + 1] = { kind = "dropdown", frame = rankDropdown }

    roleFilter = ns:GetFilterString("members", "role")
    if roleFilter ~= "Tank" and roleFilter ~= "Heiler" and roleFilter ~= "DD" and roleFilter ~= ROLE_NONE then
        roleFilter = nil
    end
    local roleDropdown = ns.UI:CreateDropdown(parent, 122, "Alle Rollen", roleFilter, function()
        return ROLE_OPTIONS
    end, function(key)
        roleFilter = key
        ns:SetFilterString("members", "role", key)
        RefreshList(true)
    end)
    filterItems[#filterItems + 1] = { kind = "dropdown", frame = roleDropdown }

    keyFilter = ns:GetFilterString("members", "key")
    if keyFilter and not (ns.Keys and ns.Keys:GetDef(keyFilter)) then
        keyFilter = nil
    end
    keyDropdown = ns.UI:CreateDropdown(parent, 168, "Alle Schlüssel", keyFilter, function()
        return ns.Keys and ns.Keys:GetDropdownOptions() or {}
    end, function(key)
        keyFilter = key
        ns:SetFilterString("members", "key", key)
        RefreshList(true)
    end, false, 14)
    filterItems[#filterItems + 1] = { kind = "dropdown", frame = keyDropdown }

    local function ResetAllFilters()
        searchQuery = ""
        searchBox:SetText("")
        searchBox:ClearFocus()
        searchPlaceholder:Show()
        onlineOnly, twinksOnly, maxLevelOnly, ownRangeOnly, raidsOnly = false, false, false, false, false
        for _, item in ipairs(filterItems) do
            if item.kind == "check" then
                item.frame:SetChecked(false)
                if item.filterKey then
                    ns:SetFilter("members", item.filterKey, false)
                end
            end
        end
        classFilter, rankFilter, roleFilter, keyFilter = nil, nil, nil, nil
        ns:SetFilterString("members", "class", nil)
        ns:SetFilterString("members", "rank", nil)
        ns:SetFilterString("members", "role", nil)
        ns:SetFilterString("members", "key", nil)
        classDropdown:SetValue(nil)
        rankDropdown:SetValue(nil)
        roleDropdown:SetValue(nil)
        if keyDropdown then
            keyDropdown:SetValue(nil)
        end
        RefreshList(true)
    end

    resetFiltersBtn = ns.UI:CreateResetFiltersButton(parent, ResetAllFilters)
    resetFiltersBtn:SetPoint("LEFT", searchClearBtn, "RIGHT", 8, 0)

    statusText = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    statusText:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -4, controlsY - 30)
    statusText:SetJustifyH("RIGHT")
    statusText:SetTextColor(0.75, 0.78, 0.70)

    local listPanel = CreateFrame("Frame", nil, parent, panelTemplate)
    listPanel:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, controlsY - 46)
    listPanel:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

    -- Filter fließen von links nach rechts. Nur was nicht mehr in die Zeile passt, rutscht in die nächste.
    local FILTER_ROW_STEP = 30
    local function LayoutFilters()
        local avail = tonumber(parent:GetWidth()) or 0
        if avail < 200 then
            avail = 854
        end
        local x, row = 2, 0
        for index, item in ipairs(filterItems) do
            local width
            if item.kind == "check" then
                local labelWidth = tonumber(item.label:GetStringWidth())
                width = 24 + 2 + ((labelWidth and labelWidth > 0) and labelWidth or 60)
            else
                width = item.frame:GetWidth() or 110
            end
            local gap = index == 1 and 0 or 6
            if x > 2 and x + gap + width > avail - 4 then
                row = row + 1
                x, gap = 2, 0
            end
            x = x + gap
            local y = controlsY - row * FILTER_ROW_STEP
            item.frame:ClearAllPoints()
            item.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y + 1)
            x = x + width
        end
        local rows = row + 1
        -- Zweite Zeile (unter den Filtern): Suchfeld links, "x von y angezeigt" rechts
        local secondY = controlsY - rows * FILTER_ROW_STEP
        searchLabel:ClearAllPoints()
        searchLabel:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, secondY - 5)
        statusText:ClearAllPoints()
        statusText:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -4, secondY - 7)
        listPanel:ClearAllPoints()
        listPanel:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, secondY - 28)
        listPanel:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    end
    LayoutFilters()
    layoutFilters = LayoutFilters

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

    local HEADER_HEIGHT = 20
    headerFrame = CreateFrame("Frame", nil, listPanel)
    headerFrame:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 6, -6)
    headerFrame:SetPoint("TOPRIGHT", listPanel, "TOPRIGHT", -28, -6)
    headerFrame:SetHeight(HEADER_HEIGHT)

    local function HeaderText(text)
        local fs = headerFrame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        fs:SetText(text)
        fs:SetTextColor(0.66, 0.70, 0.58)
        return fs
    end

    local addonHeaderBtn = CreateFrame("Frame", nil, headerFrame)
    addonHeaderBtn:SetSize(14, 14)
    addonHeaderBtn:EnableMouse(true)
    local addonHeaderIcon = addonHeaderBtn:CreateTexture(nil, "ARTWORK")
    addonHeaderIcon:SetAllPoints(addonHeaderBtn)
    addonHeaderIcon:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Emblem.tga")
    addonHeaderIcon:SetAlpha(0.85)
    addonHeaderBtn:SetScript("OnEnter", function(self)
        if not GameTooltip then
            return
        end
        local items = GetBaseItems()
        local addonPlayers, addonChars = CountAddonUsage(items)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("Aeternum-Addon", 0.72, 0.77, 0.63)
        GameTooltip:AddLine("Spieler (oder ein Twink) nutzt das Aeternum-Addon", 1, 1, 1)
        GameTooltip:AddLine(string.format("Im Einsatz: %d von %d Spielern (%d Charaktere)", addonPlayers, #items, addonChars), 0.55, 0.85, 0.55)
        GameTooltip:Show()
    end)
    addonHeaderBtn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    local roleInfoBtn = CreateFrame("Frame", nil, headerFrame)
    roleInfoBtn:SetSize(14, 14)
    roleInfoBtn:SetFrameLevel((headerFrame:GetFrameLevel() or 1) + 10)
    roleInfoBtn:EnableMouse(true)
    local roleInfoIcon = roleInfoBtn:CreateTexture(nil, "ARTWORK")
    roleInfoIcon:SetAllPoints(roleInfoBtn)
    roleInfoIcon:SetTexture("Interface\\FriendsFrame\\InformationIcon")
    roleInfoIcon:SetVertexColor(0.66, 0.70, 0.58, 1)
    roleInfoBtn:SetScript("OnEnter", function(self)
        if not GameTooltip then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("Rolle", 0.72, 0.77, 0.63)
        GameTooltip:AddLine("Die Rolle wird aus der Spielernotiz gelesen (Tank, Heiler, DD; auch mehrfach z. B. DD/Tank). Reine DD-Klassen (Magier, Hexenmeister, Jäger, Schurke) werden automatisch als DD angezeigt.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    roleInfoBtn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    headerCols = {
        raid = HeaderText("Raids"),
        keys = HeaderText("Schlüssel"),
        roleInfo = roleInfoBtn,
        main = HeaderText("Main"),
        addonBtn = addonHeaderBtn,
        lvl = HeaderText("Lvl"),
        rank = HeaderText("Rang"),
        role = HeaderText("Rolle"),
        discord = HeaderText("Discord"),
        count = HeaderText("Twinks"),
        twinkLvl = HeaderText("Lvl"),
        twink = HeaderText("Twink"),
    }

    local SORT_LABELS = {
        main = "Main", lvl = "Lvl", rank = "Rang", role = "Rolle", discord = "Discord", raid = "Raids", keys = "Schlüssel",
        count = "Twinks", twinkLvl = "Lvl", twink = "Twink",
    }
    local function UpdateSortLabels()
        for key, label in pairs(SORT_LABELS) do
            ns.UI:ApplySortLabel(headerCols[key], label, sortKey == key, sortAsc)
        end
        PositionRoleInfo()
    end
    for key in pairs(SORT_LABELS) do
        sortButtons[key] = ns.UI:AttachSortButton(headerFrame, headerCols[key], function()
            if sortKey == key then
                if sortAsc then
                    sortAsc = false
                else
                    sortKey = nil
                    sortAsc = true
                end
            else
                sortKey = key
                sortAsc = true
            end
            ns:SetFilterString("members", "sortKey", sortKey)
            ns:SetFilter("members", "sortAsc", sortAsc)
            UpdateSortLabels()
            RefreshList(true)
        end)
    end
    UpdateSortLabels()

    local headerLine = listPanel:CreateTexture(nil, "ARTWORK")
    headerLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    headerLine:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    headerLine:SetHeight(ns:PixelSize(headerLine))
    headerLine:SetPoint("TOPLEFT", headerFrame, "BOTTOMLEFT", 0, -1)
    headerLine:SetPoint("TOPRIGHT", headerFrame, "BOTTOMRIGHT", 0, -1)

    scrollFrame = CreateFrame("ScrollFrame", "AeternumMembersScrollFrame", listPanel, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 6, -6 - HEADER_HEIGHT - 3)
    scrollFrame:SetPoint("BOTTOMRIGHT", listPanel, "BOTTOMRIGHT", -28, 6)
    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll() or 0
        local maxScroll = self:GetVerticalScrollRange() or 0
        local nextScroll = current - (delta * ROW_HEIGHT * 3)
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
        if layoutFilters then
            layoutFilters()
        end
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
    emptyText:SetText("Keine passenden Spieler gefunden.")
    emptyText:Hide()

    ns:RegisterRosterListener(function()
        if not (rootFrame and rootFrame:IsVisible()) then
            return
        end
        if classDropdown and type(classDropdown.Refresh) == "function" then
            classDropdown:Refresh()
        end
        RefreshOwnProfileUI(false)
        RefreshList(false)
    end)

    if type(ns.RegisterSyncListener) == "function" then
        ns:RegisterSyncListener(function()
            if not (rootFrame and rootFrame:IsVisible()) then
                return
            end
            RefreshOwnProfileUI(false)
            RefreshList(false)
        end)
    end

    if ns.Keys and type(ns.Keys.RegisterOnChange) == "function" then
        ns.Keys:RegisterOnChange(function()
            if not (rootFrame and rootFrame:IsVisible()) then
                return
            end
            RefreshList(false)
        end)
    end

    ns:RegisterUIReset(function()
        searchQuery = ""
        searchBox:SetText("")
        searchBox:ClearFocus()
        searchPlaceholder:Show()
        onlineOnly, twinksOnly, maxLevelOnly, ownRangeOnly, raidsOnly = false, false, false, false, false
        for _, item in ipairs(filterItems) do
            if item.kind == "check" then
                item.frame:SetChecked(false)
            end
        end
        classFilter, rankFilter, roleFilter, keyFilter = nil, nil, nil, nil
        classDropdown:SetValue(nil)
        rankDropdown:SetValue(nil)
        roleDropdown:SetValue(nil)
        if keyDropdown then
            keyDropdown:SetValue(nil)
        end
        sortKey, sortAsc = nil, true
        expandedId, expandedRaidId = nil, nil
        UpdateSortLabels()
        RefreshList(true)
    end)

    RefreshOwnProfileUI(true)
    RefreshList(true)
end

local function OnShow()
    ns:RequestGuildRoster()
    if classDropdown and type(classDropdown.Refresh) == "function" then
        classDropdown:Refresh()
    end
    if layoutProfilePanel then
        layoutProfilePanel()
    end
    RefreshOwnProfileUI(false)
    if layoutFilters then
        layoutFilters()
    end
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
    id = "members",
    title = "Mitglieder",
    order = 10,
    Build = Build,
    OnShow = OnShow,
})
