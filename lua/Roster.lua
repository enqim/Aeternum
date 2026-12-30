local _, ns = ...

ns.Roster = ns.Roster or {}
ns.rosterVersion = 0

local NOTIFY_DELAY = 3.0
local REQUEST_MIN_GAP = 10
local MIN_REBUILD_GAP = 4
local forceBuild = false

local ROLE_WORDS = {
    tank = "Tank",
    heiler = "Heiler",
    healer = "Heiler",
    heal = "Heiler",
    dd = "DD",
    dps = "DD",
}

local PURE_DD_CLASSES = {
    MAGE = true,
    WARLOCK = true,
    HUNTER = true,
    ROGUE = true,
}

local KADER_FALLBACK_RANKS = {
    ["Gildenmeister"] = true,
    ["Offizier"] = true,
    ["Raid-Lead"] = true,
    ["Gildenbanker"] = true,
    ["Raid-Kader"] = true,
}

local rosterInitialized = false
local snap = nil
local dirty = true
local builtAt = -1000
local lastSignature = nil
local ownFullName = nil
local ownLookupAt = -1000
local lastRequestAt = -1000
local notifyPending = false
local listeners = {}

local function Now()
    return type(GetTime) == "function" and GetTime() or 0
end

local function After(delay, fn)
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(delay, fn)
    elseif ns.Sync and type(ns.Sync.After) == "function" then
        ns.Sync:After(delay, fn)
    else
        fn()
    end
end

local function NormalizeWhitespace(text)
    return (tostring(text or ""):gsub("%s+", " "):match("^%s*(.-)%s*$") or "")
end

local function Build()
    local s = {
        loaded = false,
        names = {},
        set = {},
        online = {},
        class = {},
        classLocal = {},
        rank = {},
        rankIndex = {},
        level = {},
        note = {},
        lowerMap = {},
        firstNameMap = {},
        byGuid = {},
        ownName = nil,
        kaderMaxIndex = nil,
    }

    if type(GetNumGuildMembers) ~= "function" or type(GetGuildRosterInfo) ~= "function" then
        s.signature = ""
        return s
    end

    local myGuid = type(UnitGUID) == "function" and UnitGUID("player") or nil
    local numMembers = GetNumGuildMembers() or 0
    local sig = {}

    for i = 1, numMembers do
        local fullName, rank, rankIndex, level, localizedClass, _, note, _, isOnline, _, classToken,
            _, _, _, _, _, guid = GetGuildRosterInfo(i)
        if type(fullName) == "string" and fullName ~= "" then
            local short = ns:StripRealm(fullName)
            if short ~= "" and not s.set[short] then
                s.set[short] = true
                s.names[#s.names + 1] = short

                local lower = ns:LowerUTF8(short)
                s.lowerMap[lower] = s.lowerMap[lower] or {}
                table.insert(s.lowerMap[lower], short)

                local firstWord = short:match("^%S+")
                if firstWord and firstWord ~= "" then
                    local lowerFirst = ns:LowerUTF8(firstWord)
                    s.firstNameMap[lowerFirst] = s.firstNameMap[lowerFirst] or {}
                    table.insert(s.firstNameMap[lowerFirst], short)
                end

                if isOnline then
                    s.online[short] = true
                end
                if type(classToken) == "string" then
                    s.class[short] = classToken
                end
                if type(localizedClass) == "string" then
                    s.classLocal[short] = localizedClass
                end
                if type(rank) == "string" and rank ~= "" then
                    s.rank[short] = rank
                    if type(rankIndex) == "number" then
                        s.rankIndex[short] = rankIndex
                        if rank == "Raid-Kader" then
                            s.kaderMaxIndex = rankIndex
                        end
                    end
                end
                if type(level) == "number" and level > 0 then
                    s.level[short] = level
                end
                if type(note) == "string" and note ~= "" then
                    s.note[short] = note
                end
                if type(guid) == "string" and guid ~= "" then
                    s.byGuid[guid] = short
                end
                if myGuid and guid == myGuid then
                    s.ownName = short
                    ownFullName = short
                end

                sig[#sig + 1] = short .. (isOnline and "\0011" or "\0010") .. (level or 0) .. "\001"
                    .. (rank or "") .. "\001" .. (note or "") .. "\001" .. (classToken or "")
            end
        end
    end

    s.loaded = numMembers > 0
    s.signature = table.concat(sig, "\002")

    local own = s.ownName or ownFullName
    if not own and type(UnitName) == "function" then
        own = ns:StripRealm(UnitName("player"))
    end
    if own and own ~= "" then
        s.online[own] = true
    end

    return s
end

local function FireListeners()
    notifyPending = false
    for _, fn in ipairs(listeners) do
        pcall(fn)
    end
end

function ns.Roster:Init()
    if rosterInitialized then
        return
    end
    rosterInitialized = true

    local eventFrame = CreateFrame("Frame")
    eventFrame:RegisterEvent("GUILD_ROSTER_UPDATE")
    eventFrame:SetScript("OnEvent", function()
        dirty = true
        if not notifyPending and #listeners > 0 then
            notifyPending = true
            After(NOTIFY_DELAY, FireListeners)
        end
    end)

    self:RefreshNow()
end

function ns.Roster:RefreshNow()
    dirty = true
    forceBuild = true
    return ns:GetRoster()
end

function ns:GetRoster(maxAge)
    local t = Now()
    if snap and (not dirty or (maxAge and (t - builtAt) < maxAge)) then
        return snap
    end
    -- Aufbau kostet einige Millisekunden: bei geladener Liste höchstens alle MIN_REBUILD_GAP Sekunden
    if snap and snap.loaded and not forceBuild and (t - builtAt) < MIN_REBUILD_GAP then
        -- später nachholen, damit die letzte Änderung nicht untergeht
        if not notifyPending then
            notifyPending = true
            After(MIN_REBUILD_GAP - (t - builtAt) + 0.1, FireListeners)
        end
        return snap
    end
    forceBuild = false
    local fresh = Build()
    if not snap or fresh.signature ~= lastSignature then
        snap = fresh
        lastSignature = fresh.signature
        ns.rosterVersion = ns.rosterVersion + 1
    end
    dirty = not fresh.loaded
    builtAt = t
    return snap
end

function ns:RegisterRosterListener(fn)
    if type(fn) ~= "function" then
        return
    end
    for _, existing in ipairs(listeners) do
        if existing == fn then
            return
        end
    end
    table.insert(listeners, fn)
end

function ns:RequestGuildRoster()
    local t = Now()
    if t - lastRequestAt < REQUEST_MIN_GAP then
        return
    end
    lastRequestAt = t
    if C_GuildInfo and type(C_GuildInfo.GuildRoster) == "function" then
        C_GuildInfo.GuildRoster()
    elseif type(GuildRoster) == "function" then
        GuildRoster()
    end
end

function ns:IsGuildMember(charName)
    local shortName = self:StripRealm(charName)
    if shortName == "" then
        return false
    end
    local s = self:GetRoster(30)
    return s.loaded and s.set[shortName] == true
end

-- Raid-Kader ist ein Ingame-Rang und umfasst automatisch alle höherwertigen Ränge bis zum Gildenmeister.
function ns:IsRaidKader(charName)
    local shortName = self:StripRealm(charName)
    if shortName == "" then
        return false
    end
    local s = self:GetRoster(30)
    if not s or not s.loaded then
        return false
    end
    local idx = s.rankIndex and s.rankIndex[shortName]
    local rank = s.rank and s.rank[shortName]
    if s.kaderMaxIndex ~= nil and type(idx) == "number" then
        return idx <= s.kaderMaxIndex
    end
    return idx == 0 or (rank ~= nil and KADER_FALLBACK_RANKS[rank] == true)
end

function ns:ResolveGuildMemberName(rawName)
    local short = self:StripRealm(rawName)
    if short == "" then
        return nil
    end

    local s = self:GetRoster(30)
    if not s.loaded then
        return nil
    end

    if s.set[short] then
        return short
    end

    local lowerList = s.lowerMap[self:LowerUTF8(short)]
    if lowerList and #lowerList == 1 then
        return lowerList[1]
    end

    if not short:find("%s") then
        local firstList = s.firstNameMap[self:LowerUTF8(short)]
        if firstList and #firstList == 1 then
            return firstList[1]
        end
    end

    return nil
end

function ns:GetOwnName()
    if ownFullName then
        return ownFullName
    end

    local base = ""
    if type(UnitName) == "function" then
        base = self:StripRealm(UnitName("player"))
    end

    local t = Now()
    if t - ownLookupAt >= 5 then
        ownLookupAt = t
        local s = self:GetRoster(5)
        if s.ownName then
            ownFullName = s.ownName
            return ownFullName
        end
    end

    return base
end

function ns:HasResolvedOwnName()
    if ownFullName then
        return true
    end
    self:GetOwnName()
    return ownFullName ~= nil
end

function ns:GetOnlineGuildMembers()
    return self:GetRoster().online
end

function ns:GetGuildClasses()
    return self:GetRoster().class
end

function ns:GetGuildRanks()
    return self:GetRoster().rank
end

function ns:GetGuildLevels()
    return self:GetRoster().level
end

function ns:GetGuildMemberNames()
    return self:GetRoster().names
end

-- Eigene Standardrolle (T/H/D): im Addon frei gewählt (Einstellungen), sonst die eindeutige
-- Rolle aus der Gildennotiz. Mehrere oder keine Rollen in der Notiz ergeben keine Vorgabe (nil).
local ROLE_KEY_LABEL = { T = "Tank", H = "Heiler", D = "DD" }
local ROLE_LABEL_KEY = { Tank = "T", Heiler = "H", DD = "D" }

function ns:GetNoteRole(name)
    local s = self:GetRoster()
    local note = name and s.note and s.note[name]
    if type(note) ~= "string" then
        return nil
    end
    local found, seen = nil, {}
    local count = 0
    for word in self:LowerUTF8(note):gmatch("[%a\128-\255]+") do
        local role = ROLE_WORDS[word]
        if role and not seen[role] then
            seen[role] = true
            count = count + 1
            found = role
        end
    end
    if count == 1 then
        return ROLE_LABEL_KEY[found]
    end
    return nil
end

function ns:GetOwnRoleSetting()
    local own = type(self.GetOwnName) == "function" and self:GetOwnName() or ""
    local saved = type(AeternumDB) == "table" and type(AeternumDB.ownRole) == "table" and AeternumDB.ownRole[own] or nil
    return saved
end

function ns:GetOwnRole()
    local saved = self:GetOwnRoleSetting()
    if saved == "T" or saved == "H" or saved == "D" then
        return saved
    end
    local own = type(self.GetOwnName) == "function" and self:GetOwnName() or ""
    return self:GetNoteRole(own)
end

-- role: "T", "H", "D" oder nil (zurück auf die Gildennotiz)
function ns:SetOwnRole(role)
    if type(AeternumDB) ~= "table" then
        return
    end
    local own = type(self.GetOwnName) == "function" and self:GetOwnName() or ""
    if own == "" then
        return
    end
    if type(AeternumDB.ownRole) ~= "table" then
        AeternumDB.ownRole = {}
    end
    AeternumDB.ownRole[own] = (role == "T" or role == "H" or role == "D") and role or nil
    -- andere Ansichten (Gruppensuche, Planer) übernehmen die neue Standardrolle
    if self.GroupFinder and type(self.GroupFinder.ResetOwnRoles) == "function" then
        self.GroupFinder:ResetOwnRoles()
    end
    local snapshot = self:GetRoster()
    if type(snapshot) == "table" then
        snapshot.roles = nil -- Rollenliste neu aus den Notizen aufbauen
    end
    self.rosterVersion = (self.rosterVersion or 0) + 1
    if type(self.NotifySyncUpdated) == "function" then
        self:NotifySyncUpdated()
    end
end

function ns:ApplyOwnRole(roles)
    local own = type(self.GetOwnName) == "function" and self:GetOwnName() or ""
    local saved = own ~= "" and self:GetOwnRoleSetting() or nil
    if saved and ROLE_KEY_LABEL[saved] then
        roles[own] = ROLE_KEY_LABEL[saved]
    end
    return roles
end

function ns:GetGuildRoles()
    local s = self:GetRoster()
    if s.roles then
        return self:ApplyOwnRole(s.roles)
    end

    local roles = {}
    for name, note in pairs(s.note) do
        local found, seen = {}, {}
        for word in self:LowerUTF8(note):gmatch("[%a\128-\255]+") do
            local role = ROLE_WORDS[word]
            if role and not seen[role] then
                seen[role] = true
                found[#found + 1] = role
            end
        end
        if #found > 0 then
            roles[name] = table.concat(found, "/")
        end
    end

    for _, name in ipairs(s.names) do
        if PURE_DD_CLASSES[s.class[name]] then
            roles[name] = "DD"
        end
    end

    s.roles = roles
    return self:ApplyOwnRole(roles)
end

function ns:GetNoteTwinkAssignments()
    local s = self:GetRoster()
    if s.assignments then
        return s.assignments
    end

    local function FindMember(candidate)
        local list = s.lowerMap[self:LowerUTF8(NormalizeWhitespace(candidate))]
        if list and #list == 1 then
            return list[1]
        end
        return nil
    end

    local function TryMatchCandidate(candidate)
        local exact = FindMember(candidate)
        if exact then
            return exact
        end
        local stripped = NormalizeWhitespace(candidate):gsub("%s*[%-%/|,%(\\[].*$", "")
        if stripped ~= "" then
            return FindMember(stripped)
        end
        return nil
    end

    local direct = {}
    for twinkName, rawNote in pairs(s.note) do
        local note = NormalizeWhitespace(rawNote)
        local lower = self:LowerUTF8(note)
        if lower:sub(1, 6) == "twink " then
            local found = {}
            if lower:sub(1, 10) == "twink von " then
                local main = TryMatchCandidate(note:sub(11))
                if main then
                    found[main] = true
                end
            end
            local main = TryMatchCandidate(note:sub(7))
            if main then
                found[main] = true
            end
            local only, count = nil, 0
            for m in pairs(found) do
                only = m
                count = count + 1
            end
            if count == 1 and only ~= twinkName then
                direct[twinkName] = only
            end
        end
    end

    local result = {}
    for twinkName, main in pairs(direct) do
        local current = main
        local steps = 0
        local valid = true
        while direct[current] do
            current = direct[current]
            steps = steps + 1
            if current == twinkName or steps > 5 then
                valid = false
                break
            end
        end
        if valid then
            result[twinkName] = current
        end
    end

    s.assignments = result
    return result
end
