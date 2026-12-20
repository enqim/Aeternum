local _, ns = ...

-- Raid-Fortschritt je Charakter.
-- Kill-Daten: ausschließlich Blizzdata.lua (ns.BlizzData), je Boss die Kills eines Charakters.
-- Bossliste: Ein Blizzdata-Raid wird nur dann einer Instanz in NPCs.lua zugeordnet, wenn seine Bosse
-- per exaktem Namen (deutsch oder englisch) eindeutig zu Raid-Begegnungen DERSELBEN Instanz gehören.
-- Dann werden alle Begegnungen dieser Instanz angezeigt, nicht besiegte ohne Haken.
-- Sonst bleibt es bei den Bossen aus Blizzdata. Nichts wird geraten.

local RP = {}
ns.RaidProgress = RP

local WHITE = "Interface\\Buttons\\WHITE8x8"
local DEFAULT_RAID_ICON = "Interface\\Icons\\achievement_dungeon_classicdungeonmaster"
-- Symbole je Instanz (Name wie in NPCs.lua); gleiche Symbole wie in AchievementsClassic
local RAID_ICONS = {
    ["Hyjal Summit"] = "Interface\\Icons\\ability_druid_manatree",
    ["The Barrow Deeps"] = "Interface\\Icons\\spell_shadow_twistedfaith",
    ["Onyxia's Lair"] = "Interface\\Icons\\inv_misc_head_dragon_black",
}
local CHECK_OK = "Interface\\RaidFrame\\ReadyCheck-Ready"
local CHECK_NO = "Interface\\RaidFrame\\ReadyCheck-NotReady"

local FRAME_WIDTH, FRAME_HEIGHT = 470, 580
local CONTENT_WIDTH = FRAME_WIDTH - 52
local PANEL_HEIGHT = 40
local ROW_HEIGHT = 22
local TOP_OFFSET = 54 -- Platz für Titel und Untertitel
local RAID_GAP = 12

local function GetData()
    local data = ns.BlizzData
    if type(data) == "table" and type(data.raids) == "table" then
        return data
    end
    return nil
end

-- ---------------------------------------------------------------------------------------------
-- Datenaufbau (zwischengespeichert, solange ns.BlizzData / ns.NPCs.encounters dieselben Tabellen sind)
-- ---------------------------------------------------------------------------------------------

local cacheData, cacheEnc
local raidModel -- { { name, size, bosses = { { name, note, kills = { [char] = n } } } } }
local charClass -- [char] = classToken
local charTotals -- [char] = Anzahl besiegter Bosse

local function BuildNameIndex(encounters)
    local index = {}
    for id, entry in pairs(encounters) do
        if type(entry) == "table" and entry.kind == "raid" then
            for _, key in ipairs({ entry.nameDE, entry.name }) do
                if type(key) == "string" and key ~= "" then
                    local known = index[key]
                    if known == nil then
                        index[key] = id
                    elseif known ~= id then
                        index[key] = false -- mehrdeutig
                    end
                end
            end
        end
    end
    return index
end

local function DisplayName(entry, fallback)
    local npcs = ns.NPCs
    if npcs and npcs.DisplayName and type(entry) == "table" then
        local name = npcs:DisplayName(entry)
        if name ~= "" then
            return name
        end
    end
    return fallback
end

local function BuildModel()
    local data = GetData()
    local npcs = ns.NPCs
    local encounters = type(npcs) == "table" and type(npcs.encounters) == "table" and npcs.encounters or nil
    if raidModel and cacheData == data and cacheEnc == encounters then
        return raidModel
    end
    cacheData, cacheEnc = data, encounters
    raidModel, charClass, charTotals = {}, {}, {}
    if not data then
        return raidModel
    end

    local nameIndex = encounters and BuildNameIndex(encounters) or {}

    for _, raid in ipairs(data.raids) do
        if type(raid) == "table" and type(raid.bosses) == "table" then
            -- Blizzdata-Bosse mit Kills je Charakter und (falls eindeutig) Begegnungs-ID
            local blizz = {}
            local instance, instanceOk = nil, true
            for _, boss in ipairs(raid.bosses) do
                local bossName = tostring(type(boss) == "table" and boss.name or "?")
                local kills = {}
                local classes = {}
                for _, player in ipairs(type(boss) == "table" and boss.players or {}) do
                    if type(player) == "table" and type(player.name) == "string" then
                        local n = tonumber(player.kills) or 0
                        if n > 0 then
                            kills[player.name] = (kills[player.name] or 0) + n
                            if type(player.class) == "string" then
                                classes[player.name] = player.class
                            end
                            if type(player.class) == "string" and not charClass[player.name] then
                                charClass[player.name] = player.class
                            end
                        end
                    end
                end
                local players = {}
                for pname, n in pairs(kills) do
                    players[#players + 1] = { name = pname, class = classes[pname], kills = n }
                end
                table.sort(players, function(a, b)
                    if a.kills ~= b.kills then
                        return a.kills > b.kills
                    end
                    return a.name < b.name
                end)
                local encId = nameIndex[bossName]
                local enc = encId and encounters[encId] or nil
                if enc then
                    if instance == nil then
                        instance = enc.instance
                    elseif instance ~= enc.instance then
                        instanceOk = false
                    end
                end
                blizz[#blizz + 1] = { name = bossName, kills = kills, players = players, encId = enc and encId or nil, enc = enc }
            end

            local bosses = {}
            if encounters and instance and instanceOk then
                -- alle Begegnungen der Instanz
                local ids = {}
                for id, entry in pairs(encounters) do
                    if type(entry) == "table" and entry.kind == "raid" and entry.instance == instance then
                        ids[#ids + 1] = id
                    end
                end
                table.sort(ids)
                local byEnc = {}
                for _, b in ipairs(blizz) do
                    if b.encId then
                        byEnc[b.encId] = b
                    end
                end
                for _, id in ipairs(ids) do
                    local entry = encounters[id]
                    local b = byEnc[id]
                    bosses[#bosses + 1] = {
                        name = DisplayName(entry, b and b.name or tostring(id)),
                        note = entry.note,
                        kills = b and b.kills or {},
                        players = b and b.players or {},
                    }
                end
                -- Blizzdata-Bosse ohne Zuordnung: nicht verlieren
                for _, b in ipairs(blizz) do
                    if not b.encId then
                        bosses[#bosses + 1] = { name = b.name, kills = b.kills, players = b.players }
                    end
                end
            else
                for _, b in ipairs(blizz) do
                    bosses[#bosses + 1] = {
                        name = b.enc and DisplayName(b.enc, b.name) or b.name,
                        kills = b.kills,
                        players = b.players,
                    }
                end
            end

            for _, boss in ipairs(bosses) do
                for char in pairs(boss.kills) do
                    charTotals[char] = (charTotals[char] or 0) + 1
                end
            end

            raidModel[#raidModel + 1] = {
                id = tonumber(raid.id),
                name = tostring(raid.name or "?"),
                size = tonumber(raid.size),
                instance = instanceOk and instance or nil,
                icon = instance and instanceOk and RAID_ICONS[instance] or DEFAULT_RAID_ICON,
                bosses = bosses,
            }
        end
    end
    return raidModel
end

-- Gesamtes Modell für die Gildenübersicht:
-- { { name, size, icon, bosses = { { name, note, kills = {[char]=n}, players = { {name, class, kills} } } } } }
function RP:GetModel()
    return BuildModel()
end

-- true, wenn mindestens einer der Charaktere mindestens einen Raidboss besiegt hat
function RP:HasProgress(charNames)
    BuildModel()
    for _, name in ipairs(charNames or {}) do
        if charTotals and charTotals[name] then
            return true
        end
    end
    return false
end

-- Anzahl verschiedener Raidbosse, die mindestens einer der Charaktere besiegt hat (0, wenn keiner)
function RP:CountBosses(charNames)
    local model = BuildModel()
    local count = 0
    for _, raid in ipairs(model) do
        for _, boss in ipairs(raid.bosses) do
            for _, name in ipairs(charNames or {}) do
                if boss.kills[name] then
                    count = count + 1
                    break
                end
            end
        end
    end
    return count
end

-- Liste der Raids, in denen mindestens einer der Charaktere mindestens einen Boss besiegt hat:
-- { { name = string, icon = string, done = number, total = number }, ... }
function RP:GetPlayerRaids(charNames)
    local model = BuildModel()
    local list = {}
    if type(charNames) ~= "table" or #charNames == 0 then
        return list
    end
    for _, raid in ipairs(model) do
        local done = 0
        for _, boss in ipairs(raid.bosses) do
            for _, name in ipairs(charNames) do
                if boss.kills[name] then
                    done = done + 1
                    break
                end
            end
        end
        if done > 0 then
            list[#list + 1] = {
                id = raid.id,
                name = raid.name,
                size = raid.size,
                instance = raid.instance,
                icon = raid.icon,
                done = done,
                total = #raid.bosses,
            }
        end
    end
    return list
end

-- ---------------------------------------------------------------------------------------------
-- Fenster
-- ---------------------------------------------------------------------------------------------

local frame, titleText, subtitleText, footText, scrollFrame, content
local tabButtons = {}
local panelPool, rowPool = {}, {}
local currentChars, currentName, currentIndex = {}, "", 1
local Render

local function GetPanel(i)
    local p = panelPool[i]
    if p then
        return p
    end
    p = {}
    p.bg = content:CreateTexture(nil, "BACKGROUND")
    p.bg:SetTexture(WHITE)
    p.bg:SetVertexColor(0.20, 0.25, 0.22, 0.95)
    p.icon = content:CreateTexture(nil, "ARTWORK")
    p.icon:SetSize(28, 28)
    p.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    p.title = content:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    p.title:SetJustifyH("LEFT")
    p.title:SetWordWrap(false)
    p.title:SetTextColor(0.90, 0.84, 0.60)
    p.count = content:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    p.count:SetJustifyH("RIGHT")
    p.barBg = content:CreateTexture(nil, "ARTWORK")
    p.barBg:SetTexture(WHITE)
    p.barBg:SetVertexColor(0.05, 0.06, 0.05, 0.9)
    p.barFill = content:CreateTexture(nil, "OVERLAY")
    p.barFill:SetTexture(WHITE)
    panelPool[i] = p
    return p
end

local function GetRow(i)
    local r = rowPool[i]
    if r then
        return r
    end
    r = {}
    r.bg = content:CreateTexture(nil, "BACKGROUND")
    r.bg:SetTexture(WHITE)
    r.check = content:CreateTexture(nil, "ARTWORK")
    r.check:SetSize(18, 18)
    r.name = content:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    r.kills = content:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    r.kills:SetJustifyH("RIGHT")
    rowPool[i] = r
    return r
end

local function UpdateTabs()
    for i, btn in ipairs(tabButtons) do
        local active = (i == currentIndex)
        btn.bg:SetVertexColor(active and 0.30 or 0.14, active and 0.38 or 0.17, active and 0.32 or 0.15, 0.95)
    end
end

local function BuildTabs()
    for _, btn in ipairs(tabButtons) do
        btn:Hide()
    end
    local x, y = 12, -TOP_OFFSET
    for i, char in ipairs(currentChars) do
        local btn = tabButtons[i]
        if not btn then
            btn = CreateFrame("Button", nil, frame)
            btn:SetHeight(20)
            btn.bg = btn:CreateTexture(nil, "BACKGROUND")
            btn.bg:SetTexture(WHITE)
            btn.bg:SetAllPoints(btn)
            btn.text = btn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
            btn.text:SetPoint("CENTER", btn, "CENTER", 0, 0)
            btn:SetScript("OnClick", function(self)
                currentIndex = self.index
                UpdateTabs()
                Render()
            end)
            tabButtons[i] = btn
        end
        btn.index = i
        btn.text:SetText(char)
        btn.text:SetTextColor(ns:GetClassColor(charClass and charClass[char], nil, 0.87, 0.89, 0.83))
        local w = math.max(60, math.ceil(btn.text:GetStringWidth()) + 18)
        btn:SetWidth(w)
        if x + w > FRAME_WIDTH - 12 then
            x = 12
            y = y - 24
        end
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", frame, "TOPLEFT", x, y)
        btn:Show()
        x = x + w + 4
    end
    UpdateTabs()
    return -y + 20 + 6 -- Oberkante des Listenbereichs ab Fensteroberkante
end

Render = function()
    local char = currentChars[currentIndex]
    local model = BuildModel()
    local y = 0
    local panelN, rowN = 0, 0

    for _, raid in ipairs(model) do
        local total, done = #raid.bosses, 0
        for _, boss in ipairs(raid.bosses) do
            if char and boss.kills[char] then
                done = done + 1
            end
        end

        panelN = panelN + 1
        local p = GetPanel(panelN)
        p.bg:ClearAllPoints()
        p.bg:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        p.bg:SetSize(CONTENT_WIDTH, PANEL_HEIGHT)
        p.bg:Show()
        p.icon:SetTexture(raid.icon)
        p.icon:ClearAllPoints()
        p.icon:SetPoint("TOPLEFT", content, "TOPLEFT", 6, -(y + 6))
        p.icon:Show()
        p.title:ClearAllPoints()
        p.title:SetPoint("TOPLEFT", content, "TOPLEFT", 40, -(y + 5))
        p.title:SetWidth(CONTENT_WIDTH - 110)
        local sizeLabel = (raid.size and raid.size > 0) and string.format("  (%d Spieler)", raid.size) or ""
        p.title:SetText(raid.name .. sizeLabel)
        p.title:Show()
        p.count:ClearAllPoints()
        p.count:SetPoint("TOPRIGHT", content, "TOPRIGHT", -8, -(y + 8))
        p.count:SetText(string.format("%d / %d", done, total))
        if total > 0 and done == total then
            p.count:SetTextColor(0.40, 0.90, 0.40)
        else
            p.count:SetTextColor(0.87, 0.89, 0.83)
        end
        p.count:Show()
        local barW = CONTENT_WIDTH - 48
        p.barBg:ClearAllPoints()
        p.barBg:SetPoint("TOPLEFT", content, "TOPLEFT", 40, -(y + 28))
        p.barBg:SetSize(barW, 6)
        p.barBg:Show()
        if done > 0 and total > 0 then
            p.barFill:ClearAllPoints()
            p.barFill:SetPoint("TOPLEFT", content, "TOPLEFT", 40, -(y + 28))
            p.barFill:SetSize(math.max(1, math.floor(barW * done / total)), 6)
            p.barFill:SetVertexColor(0.30, 0.78, 0.30, 1)
            p.barFill:Show()
        else
            p.barFill:Hide()
        end
        y = y + PANEL_HEIGHT + 2

        for index, boss in ipairs(raid.bosses) do
            rowN = rowN + 1
            local r = GetRow(rowN)
            local kills = char and boss.kills[char]
            r.bg:ClearAllPoints()
            r.bg:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
            r.bg:SetSize(CONTENT_WIDTH, ROW_HEIGHT)
            r.bg:SetVertexColor(0.66, 0.70, 0.58, (index % 2 == 0) and 0.07 or 0.03)
            r.bg:Show()
            r.check:ClearAllPoints()
            r.check:SetPoint("TOPLEFT", content, "TOPLEFT", 12, -(y + 2))
            r.check:SetTexture(kills and CHECK_OK or CHECK_NO)
            r.check:SetAlpha(kills and 1 or 0.9)
            r.check:Show()
            r.name:ClearAllPoints()
            r.name:SetPoint("TOPLEFT", content, "TOPLEFT", 36, -(y + 4))
            r.name:SetWidth(CONTENT_WIDTH - 110)
            local label = boss.name
            if boss.note and boss.note ~= "" then
                label = label .. "  (" .. boss.note .. ")"
            end
            r.name:SetText(label)
            if kills then
                r.name:SetTextColor(0.87, 0.95, 0.82)
            else
                r.name:SetTextColor(0.50, 0.54, 0.47)
            end
            r.name:Show()
            r.kills:ClearAllPoints()
            r.kills:SetPoint("TOPRIGHT", content, "TOPRIGHT", -8, -(y + 5))
            if kills then
                r.kills:SetText(string.format("%dx", kills))
                r.kills:SetTextColor(0.40, 0.90, 0.40)
            else
                r.kills:SetText("")
            end
            r.kills:Show()
            y = y + ROW_HEIGHT
        end
        y = y + RAID_GAP
    end

    for i = panelN + 1, #panelPool do
        local p = panelPool[i]
        p.bg:Hide()
        p.icon:Hide()
        p.title:Hide()
        p.count:Hide()
        p.barBg:Hide()
        p.barFill:Hide()
    end
    for i = rowN + 1, #rowPool do
        local r = rowPool[i]
        r.bg:Hide()
        r.check:Hide()
        r.name:Hide()
        r.kills:Hide()
    end
    content:SetHeight(math.max(10, y))
end

local function EnsureFrame()
    if frame then
        return frame
    end
    local template = BackdropTemplateMixin and "BackdropTemplate" or nil
    frame = CreateFrame("Frame", "AeternumRaidProgressFrame", UIParent, template)
    frame:SetSize(FRAME_WIDTH, FRAME_HEIGHT)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        self:StartMoving()
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
    end)
    if type(frame.SetBackdrop) == "function" then
        frame:SetBackdrop({
            bgFile = WHITE,
            edgeFile = WHITE,
            edgeSize = 1,
            insets = { left = 1, right = 1, top = 1, bottom = 1 },
        })
        frame:SetBackdropColor(0.09, 0.11, 0.10, 0.98)
        frame:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.95)
    end
    if type(UISpecialFrames) == "table" then
        table.insert(UISpecialFrames, "AeternumRaidProgressFrame")
    end

    titleText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    titleText:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -10)
    titleText:SetTextColor(0.72, 0.77, 0.63)

    subtitleText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    subtitleText:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -32)
    subtitleText:SetTextColor(0.66, 0.70, 0.58)
    subtitleText:SetText("Raid-Fortschritt in der Gilde: besiegte Bosse laut Gildendaten")

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -2)

    scrollFrame = CreateFrame("ScrollFrame", "AeternumRaidProgressScroll", frame, "UIPanelScrollFrameTemplate")
    content = CreateFrame("Frame", nil, scrollFrame)
    content:SetSize(CONTENT_WIDTH, 100)
    scrollFrame:SetScrollChild(content)
    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll() or 0
        local maxScroll = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(maxScroll, current - delta * ROW_HEIGHT * 3)))
    end)

    footText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    footText:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 12, 10)
    footText:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 10)
    footText:SetJustifyH("LEFT")
    footText:SetTextColor(0.55, 0.59, 0.50)

    frame:Hide()
    return frame
end

function RP:Show(playerName, charNames)
    EnsureFrame()
    BuildModel()

    currentName = tostring(playerName or "?")
    currentChars = {}
    for _, name in ipairs(charNames or {}) do
        if charTotals and charTotals[name] then
            currentChars[#currentChars + 1] = name
        end
    end
    currentIndex = 1
    -- Name nur einmal: bei einem Charakter im Titel (Klassenfarbe), bei mehreren in den Reitern
    if #currentChars == 1 then
        local char = currentChars[1]
        local r, g, b = ns:GetClassColor(charClass and charClass[char], nil, 0.87, 0.89, 0.83)
        titleText:SetText(string.format("Raid-Fortschritt: |cff%02x%02x%02x%s|r",
            math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5), char))
    else
        titleText:SetText("Raid-Fortschritt")
    end

    local scrollTop = TOP_OFFSET
    if #currentChars > 1 then
        scrollTop = BuildTabs()
    else
        for _, btn in ipairs(tabButtons) do
            btn:Hide()
        end
    end

    scrollFrame:ClearAllPoints()
    scrollFrame:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -scrollTop)
    scrollFrame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -28, 32)

    Render()

    local data = GetData()
    local stand = ""
    local generatedAt = data and tonumber(data.generatedAt)
    if generatedAt and type(date) == "function" then
        stand = "  Stand: " .. date("%d.%m.%Y", generatedAt)
    end
    footText:SetText("Quelle: Blizzdata.lua." .. stand)

    if type(scrollFrame.SetVerticalScroll) == "function" then
        scrollFrame:SetVerticalScroll(0)
    end

    -- mittig über dem Addon-Fenster, sonst Bildschirmmitte
    local main = _G and _G["AeternumMainFrame"]
    frame:ClearAllPoints()
    if main and type(main.IsShown) == "function" and main:IsShown() then
        frame:SetPoint("CENTER", main, "CENTER", 0, 0)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
    frame:Show()
end
