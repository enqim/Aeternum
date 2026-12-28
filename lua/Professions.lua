local _, ns = ...

ns.Professions = ns.Professions or {}
local P = ns.Professions

local PROTOCOL_VERSION = 1
local MAX_CHUNK_BYTES = 180
local MAX_PAYLOAD_BYTES = 800
local MAX_CHUNKS = 8
local MAX_MESSAGE_BYTES = 255
local REQUEST_TIMEOUT = 8
local LGET_COOLDOWN = 5
local CREQ_COOLDOWN = 60
local FUTURE_TS_TOLERANCE = 300
local MAX_SKILL = 450
local CLUB_RETRY_GAP = 30
local CLUB_CHUNK = 15
local CLUB_STEP_DELAY = 0.1

ns.MAX_PROFESSION_SKILL = 300
ns.clubVersion = 0

local NAME_TO_KEY = {
    -- Deutsch
    ["Alchemie"] = "alchemy",
    ["Alchimie"] = "alchemy",
    ["Schmiedekunst"] = "blacksmithing",
    ["Verzauberkunst"] = "enchanting",
    ["Ingenieurskunst"] = "engineering",
    ["Kräuterkunde"] = "herbalism",
    ["Lederverarbeitung"] = "leatherworking",
    ["Bergbau"] = "mining",
    ["Verhüttung"] = "mining",
    ["Schmelzen"] = "mining",
    ["Kürschnerei"] = "skinning",
    ["Schneiderei"] = "tailoring",
    ["Kochkunst"] = "cooking",
    ["Kochen"] = "cooking",
    -- Englisch
    ["Alchemy"] = "alchemy",
    ["Blacksmithing"] = "blacksmithing",
    ["Enchanting"] = "enchanting",
    ["Engineering"] = "engineering",
    ["Herbalism"] = "herbalism",
    ["Leatherworking"] = "leatherworking",
    ["Mining"] = "mining",
    ["Smelting"] = "mining",
    ["Skinning"] = "skinning",
    ["Tailoring"] = "tailoring",
    ["Cooking"] = "cooking",
}

local KEY_LABEL = {
    alchemy = "Alchemie",
    blacksmithing = "Schmiedekunst",
    enchanting = "Verzauberkunst",
    engineering = "Ingenieurskunst",
    herbalism = "Kräuterkunde",
    leatherworking = "Lederverarbeitung",
    mining = "Bergbau",
    skinning = "Kürschnerei",
    tailoring = "Schneiderei",
    cooking = "Kochen",
}

local PRIMARY_KEYS = {
    alchemy = true,
    blacksmithing = true,
    enchanting = true,
    engineering = true,
    herbalism = true,
    leatherworking = true,
    mining = true,
    skinning = true,
    tailoring = true,
}

local RECIPE_KEYS = {
    alchemy = true,
    blacksmithing = true,
    enchanting = true,
    engineering = true,
    leatherworking = true,
    tailoring = true,
    cooking = true,
}

local initialized = false
local lastSignature = nil
local ownUpdateScheduled = false
local suppressSkillEventsUntil = 0
local lastCaptureClock = 0
local lgetCooldowns = {}
local creqCooldowns = {}
local pending = {}
local buffers = {}

local collectingCraftHave = false
local craftHelloSinceTs = 0
local bestCraftHaveTs = 0
local bestCraftHaveSender = nil

local clubCache = nil
local clubSignature = nil
local clubMemberCount = -1
local clubTriedAt = -1000
local clubBusy = false

local entriesCache = nil
local entriesKey = nil

local function Now()
    return type(time) == "function" and time() or 0
end

local function Clock()
    return type(GetTime) == "function" and GetTime() or 0
end

local function Later(delay, fn)
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(delay, fn)
    else
        ns.Sync:After(delay, fn)
    end
end

local function Msg(text)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ccffAeternum:|r " .. tostring(text))
    end
end

local function GetMe()
    return ns:GetOwnName()
end

local function EnsureCache()
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if type(AeternumDB.craftCache) ~= "table" then
        AeternumDB.craftCache = {}
    end
    return AeternumDB.craftCache
end

local function EnsureRecord(name)
    local cache = EnsureCache()
    local rec = cache[name]
    if type(rec) ~= "table" then
        rec = {}
        cache[name] = rec
    end
    if type(rec.profs) ~= "table" then
        rec.profs = {}
    end
    if type(rec.links) ~= "table" then
        rec.links = {}
    end
    if type(rec.updatedAt) ~= "number" then
        rec.updatedAt = 0
    end
    return rec
end

local function MigrateCraftCacheOwnName()
    if not ns:HasResolvedOwnName() then
        return false
    end
    local me = ns:GetOwnName()
    local baseName = type(UnitName) == "function" and ns:StripRealm(UnitName("player")) or ""
    if me == "" or baseName == "" or me == baseName then
        return false
    end
    local cache = EnsureCache()
    local oldRec = cache[baseName]
    if type(oldRec) ~= "table" then
        return false
    end

    local curRec = cache[me]
    if type(curRec) ~= "table" or (tonumber(oldRec.updatedAt) or 0) > (tonumber(curRec.updatedAt) or 0) then
        cache[me] = oldRec
    end
    cache[baseName] = nil
    ns:NotifySyncUpdated()
    return true
end

local function SortedKeys(tbl)
    local keys = {}
    for k in pairs(tbl) do
        table.insert(keys, k)
    end
    table.sort(keys)
    return keys
end

local function IsValidPayload(payload)
    if type(payload) ~= "string" or #payload < 12 or #payload > MAX_PAYLOAD_BYTES then
        return false
    end
    if not (payload:match("^trade:Player%-[%w%-]+:%d+:%d+$") or payload:match("^trade:%d+:%d+:%d+:")) then
        return false
    end
    return payload:match("^[%w:%+/=_%-]+$") ~= nil
end

local function BuildLinkText(payload, key)
    local label = KEY_LABEL[key] or tostring(key)
    return "|cffffd000|H" .. payload .. "|h[" .. label .. "]|h|r"
end

local function ScanViaGetProfessions()
    if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then
        return nil
    end

    local found = {}
    local p1, p2, _, _, cook = GetProfessions()
    for _, idx in ipairs({ p1, p2, cook }) do
        if idx then
            local name, _, rank, maxRank = GetProfessionInfo(idx)
            local key = type(name) == "string" and NAME_TO_KEY[name] or nil
            rank = tonumber(rank) or 0
            maxRank = tonumber(maxRank) or 0
            if key and rank > 0 then
                if not found[key] or rank > found[key].skill then
                    found[key] = { skill = rank, max = maxRank }
                end
            end
        end
    end
    return found
end

local function ScanSkills()
    if type(GetNumSkillLines) ~= "function" or type(GetSkillLineInfo) ~= "function" or (GetNumSkillLines() or 0) <= 0 then
        return ScanViaGetProfessions()
    end

    local skillFrameOpen = SkillFrame and type(SkillFrame.IsShown) == "function" and SkillFrame:IsShown()
    local collapsed = {}
    local hasCollapsed = false

    if not skillFrameOpen then
        for i = 1, GetNumSkillLines() do
            local name, isHeader, isExpanded = GetSkillLineInfo(i)
            if isHeader and not isExpanded then
                collapsed[name] = true
                hasCollapsed = true
            end
        end
        if hasCollapsed and type(ExpandSkillHeader) == "function" then
            suppressSkillEventsUntil = Clock() + 2
            ExpandSkillHeader(0)
        end
    end

    local found = {}
    for i = 1, GetNumSkillLines() do
        local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
        if not isHeader then
            local key = NAME_TO_KEY[name]
            rank = tonumber(rank) or 0
            maxRank = tonumber(maxRank) or 0
            if key and rank > 0 then
                if not found[key] or rank > found[key].skill then
                    found[key] = { skill = rank, max = maxRank }
                end
            end
        end
    end

    if not skillFrameOpen and hasCollapsed and type(CollapseSkillHeader) == "function" then
        suppressSkillEventsUntil = Clock() + 2
        for i = GetNumSkillLines(), 1, -1 do
            local name, isHeader = GetSkillLineInfo(i)
            if isHeader and collapsed[name] then
                CollapseSkillHeader(i)
            end
        end
    end

    return found
end

local function Signature(profs)
    local parts = {}
    for _, key in ipairs(SortedKeys(profs)) do
        local info = profs[key]
        table.insert(parts, string.format("%s:%d:%d:%d", key, info.skill, info.max, info.hasLink and 1 or 0))
    end
    return table.concat(parts, ",")
end

local function SerializeProfsList(profs)
    if type(profs) ~= "table" then
        return nil
    end
    local parts = {}
    for _, key in ipairs(SortedKeys(profs)) do
        local info = profs[key]
        table.insert(parts, string.format("%s:%d:%d:%d", key, info.skill, info.max, info.hasLink and 1 or 0))
    end
    if #parts == 0 then
        return nil
    end
    return table.concat(parts, ",")
end

local function SerializeCraft(rec)
    local list = SerializeProfsList(rec and rec.profs)
    if not list then
        return nil
    end
    return string.format("CRAFT|%d|%s", rec.updatedAt, list)
end

local function SerializeCrft(charName, rec)
    local list = SerializeProfsList(rec and rec.profs)
    if not list or type(charName) ~= "string" or charName == "" then
        return nil
    end
    local msg = string.format("CRFT|%s|%d|%s", charName, rec.updatedAt, list)
    if #msg > MAX_MESSAGE_BYTES then
        return nil
    end
    return msg
end

local function GetLocalMaxCraftTimestamp()
    local cache = EnsureCache()
    local maxTs = 0
    for _, rec in pairs(cache) do
        if type(rec) == "table" then
            local ts = tonumber(rec.updatedAt) or 0
            if ts > maxTs then
                maxTs = ts
            end
        end
    end
    return maxTs
end

function P:BroadcastOwn()
    local me = GetMe()
    local rec = me ~= "" and EnsureCache()[me] or nil
    if type(rec) ~= "table" then
        return
    end
    local message = SerializeCraft(rec)
    if message and ns.Sync then
        ns.Sync:Enqueue(message, "GUILD")
    end
end

function P:UpdateOwn(forceBroadcast)
    local me = GetMe()
    if me == "" then
        return
    end

    local scanned = ScanSkills()
    if not scanned then
        return
    end

    local rec = EnsureRecord(me)
    local profs = {}
    for key, info in pairs(scanned) do
        profs[key] = {
            skill = info.skill,
            max = info.max,
            hasLink = (RECIPE_KEYS[key] and rec.links[key] ~= nil) or false,
        }
    end

    for key in pairs(rec.links) do
        if not scanned[key] then
            rec.links[key] = nil
        end
    end

    local signature = Signature(profs)
    local changed = signature ~= lastSignature
    lastSignature = signature
    rec.profs = profs
    if changed or rec.updatedAt <= 0 then
        rec.updatedAt = Now()
    end

    if changed or forceBroadcast then
        self:BroadcastOwn()
    end
    if changed then
        ns:NotifySyncUpdated()
    end
    if ns.Chronicle and type(ns.Chronicle.OnOwnProfessionsScanned) == "function" then
        pcall(ns.Chronicle.OnOwnProfessionsScanned, ns.Chronicle, me, profs)
    end
end

local function ScheduleOwnUpdate()
    if ownUpdateScheduled or not ns.Sync then
        return
    end
    ownUpdateScheduled = true
    ns.Sync:After(3, function()
        ownUpdateScheduled = false
        P:UpdateOwn(false)
    end)
end

local function GetLinkFunction()
    if type(GetTradeSkillListLink) == "function" then
        return GetTradeSkillListLink
    end
    if type(C_TradeSkillUI) == "table" and type(C_TradeSkillUI.GetTradeSkillListLink) == "function" then
        return C_TradeSkillUI.GetTradeSkillListLink
    end
    return nil
end

local function IsViewingOtherTradeSkill()
    if type(IsTradeSkillLinked) == "function" and IsTradeSkillLinked() then
        return true
    end
    if type(C_TradeSkillUI) == "table" then
        if type(C_TradeSkillUI.IsTradeSkillLinked) == "function" and C_TradeSkillUI.IsTradeSkillLinked() then
            return true
        end
        if type(C_TradeSkillUI.IsTradeSkillGuild) == "function" and C_TradeSkillUI.IsTradeSkillGuild() then
            return true
        end
    end
    return false
end

local function IsOwnLink(payload)
    local guidField = payload:match("^trade:(Player%-[%w%-]+):%d+:%d+$")
        or payload:match("^trade:%d+:%d+:%d+:([^:]+):")
    local myGuid = type(UnitGUID) == "function" and UnitGUID("player") or nil
    if not guidField or #guidField < 6 or type(myGuid) ~= "string" then
        return false
    end
    local lowerMy = string.lower(myGuid)
    local lowerField = string.lower(guidField)
    return lowerMy == lowerField or lowerMy:find(lowerField, 1, true) ~= nil
end

local function StoreOwnLink(payload, label)
    if not IsValidPayload(payload) then
        return false
    end
    if not IsOwnLink(payload) then
        return false
    end

    local key = label and NAME_TO_KEY[label] or nil
    if not key or not RECIPE_KEYS[key] then
        return false
    end

    local me = GetMe()
    if me == "" then
        return false
    end
    local rec = EnsureRecord(me)
    local existing = rec.links[key]
    if type(existing) == "table" and existing.payload == payload then
        return true
    end

    rec.links[key] = { payload = payload, ts = Now() }
    ScheduleOwnUpdate()
    return true
end

local function CaptureOwnLink()
    lastCaptureClock = Clock()
    if IsViewingOtherTradeSkill() then
        return
    end

    local getLink = GetLinkFunction()
    if not getLink then
        return
    end

    local lineName = nil
    if type(GetTradeSkillLine) == "function" then
        lineName = GetTradeSkillLine()
    end

    local ok, link = pcall(getLink)
    if not ok or type(link) ~= "string" then
        return
    end

    local payload = link:match("|H(trade:[^|]+)|h")
    local label = link:match("|h%[(.-)%]|h") or lineName
    if not payload then
        return
    end
    StoreOwnLink(payload, label)
end

local function OnChatInsertLink(text)
    if type(text) ~= "string" or not text:find("|Htrade:", 1, true) then
        return
    end
    for payload, label in text:gmatch("|H(trade:[^|]+)|h%[(.-)%]|h") do
        StoreOwnLink(payload, label)
    end
end

local function InstallChatHook()
    if type(hooksecurefunc) ~= "function" then
        return
    end
    if type(ChatFrameUtil) == "table" and type(ChatFrameUtil.InsertLink) == "function" then
        pcall(hooksecurefunc, ChatFrameUtil, "InsertLink", function(text)
            pcall(OnChatInsertLink, text)
        end)
    end
    if type(ChatEdit_InsertLink) == "function" then
        pcall(hooksecurefunc, "ChatEdit_InsertLink", function(text)
            pcall(OnChatInsertLink, text)
        end)
    end
end

local function ParseProfsList(list)
    local profs = {}
    for item in list:gmatch("[^,]+") do
        local key, skill, max, link = item:match("^(%a+):(%d+):(%d+):([01])$")
        skill = tonumber(skill)
        max = tonumber(max)
        if key and KEY_LABEL[key] and skill and max and skill <= MAX_SKILL and max <= MAX_SKILL then
            profs[key] = { skill = skill, max = max, hasLink = link == "1" }
        end
    end
    return profs
end

local function ApplyRemoteCraftRecord(targetName, ts, list)
    if type(targetName) ~= "string" or targetName == "" or not ts or ts <= 0 or type(list) ~= "string" then
        return false
    end
    ts = math.floor(ts)
    local now = Now()
    if now > 0 and ts > now + FUTURE_TS_TOLERANCE then
        return false
    end

    local rec = EnsureRecord(targetName)
    if ts <= rec.updatedAt then
        return false
    end

    local profs = ParseProfsList(list)
    for k, linkEntry in pairs(rec.links) do
        local p = profs[k]
        if not p or not p.hasLink then
            rec.links[k] = nil
        elseif type(linkEntry) == "table" and (tonumber(linkEntry.ts) or 0) > ts then
            -- Keep fresher cached link if any
        end
    end

    rec.profs = profs
    rec.updatedAt = ts
    ns:NotifySyncUpdated()
    return true
end

local function HandleCraft(parts, _, shortSender)
    local ts = tonumber(parts[2])
    local list = parts[3]
    local resolved = ns:ResolveGuildMemberName(shortSender) or shortSender
    ApplyRemoteCraftRecord(resolved, ts, list)
end

local function HandleCrft(parts, channel)
    if channel ~= "WHISPER" then
        return
    end
    local rawName = parts[2]
    local ts = tonumber(parts[3])
    local list = parts[4]
    local resolved = ns:ResolveGuildMemberName(rawName)
    if not resolved then
        return
    end
    ApplyRemoteCraftRecord(resolved, ts, list)
end

local function HandleCreq(_, _, shortSender, sender)
    local clock = Clock()
    if (creqCooldowns[shortSender] or 0) > clock then
        return
    end
    creqCooldowns[shortSender] = clock + CREQ_COOLDOWN

    local delay = math.random(2, 10)
    ns.Sync:After(delay, function()
        local me = GetMe()
        local rec = me ~= "" and EnsureCache()[me] or nil
        if type(rec) ~= "table" then
            return
        end
        local message = SerializeCraft(rec)
        if message then
            ns.Sync:Enqueue(message, "WHISPER", sender)
        end
    end)
end

local function HandleChello(parts, _, _, sender)
    local ver = tonumber(parts[2])
    local incomingMaxTs = tonumber(parts[3])
    if ver ~= PROTOCOL_VERSION or not incomingMaxTs or incomingMaxTs < 0 then
        return
    end

    local localMaxTs = GetLocalMaxCraftTimestamp()
    if localMaxTs > incomingMaxTs then
        ns.Sync:Enqueue(string.format("CHAVE|%d", localMaxTs), "WHISPER", sender)
    end
end

local function HandleChave(parts, channel, _, sender)
    if not collectingCraftHave or channel ~= "WHISPER" then
        return
    end
    local peerMaxTs = tonumber(parts[2])
    if peerMaxTs and peerMaxTs > (bestCraftHaveTs or 0) then
        bestCraftHaveTs = peerMaxTs
        bestCraftHaveSender = sender
    end
end

local function HandleCsync(parts, channel, _, sender)
    if channel ~= "WHISPER" then
        return
    end
    local sinceTs = tonumber(parts[2])
    if not sinceTs or sinceTs < 0 then
        return
    end

    local cache = EnsureCache()
    local outgoing = {}
    for rawName, rec in pairs(cache) do
        local memberName = ns:ResolveGuildMemberName(rawName)
        if memberName and type(rec) == "table" and (tonumber(rec.updatedAt) or 0) > sinceTs then
            table.insert(outgoing, {
                name = memberName,
                rec = rec,
                updatedAt = tonumber(rec.updatedAt) or 0,
            })
        end
    end

    table.sort(outgoing, function(a, b)
        if a.updatedAt ~= b.updatedAt then
            return a.updatedAt < b.updatedAt
        end
        return a.name < b.name
    end)

    for _, item in ipairs(outgoing) do
        local msg = SerializeCrft(item.name, item.rec)
        if msg then
            ns.Sync:Enqueue(msg, "WHISPER", sender)
        end
    end
end

local function HandleLget(parts, channel, shortSender, sender)
    if channel ~= "WHISPER" then
        return
    end
    local key = parts[2]
    if type(key) ~= "string" or not RECIPE_KEYS[key] then
        return
    end

    local cooldownKey = shortSender .. "|" .. key
    local clock = Clock()
    if (lgetCooldowns[cooldownKey] or 0) > clock then
        return
    end
    lgetCooldowns[cooldownKey] = clock + LGET_COOLDOWN

    local me = GetMe()
    local rec = me ~= "" and EnsureCache()[me] or nil
    local link = type(rec) == "table" and rec.links[key] or nil
    if type(link) ~= "table" or not IsValidPayload(link.payload) then
        return
    end

    local payload = link.payload
    local total = math.ceil(#payload / MAX_CHUNK_BYTES)
    if total < 1 or total > MAX_CHUNKS then
        return
    end

    local ts = tonumber(link.ts) or Now()
    for i = 1, total do
        local chunk = payload:sub((i - 1) * MAX_CHUNK_BYTES + 1, i * MAX_CHUNK_BYTES)
        ns.Sync:Enqueue(string.format("LNK|%s|%d|%d|%d|%s", key, ts, i, total, chunk), "WHISPER", sender)
    end
end

local function OpenPayload(payload, key)
    if not IsValidPayload(payload) then
        Msg("Der gespeicherte Rezept-Link ist ungültig.")
        return false
    end
    if type(SetItemRef) ~= "function" then
        Msg("Rezept-Fenster kann in diesem Client nicht geöffnet werden.")
        return false
    end
    local ok = pcall(SetItemRef, payload, BuildLinkText(payload, key), "LeftButton")
    if not ok then
        Msg("Rezept-Fenster konnte nicht geöffnet werden.")
    end
    return ok
end

local function HandleLnk(parts, channel, shortSender)
    if channel ~= "WHISPER" then
        return
    end
    local key = parts[2]
    local ts = tonumber(parts[3])
    local index = tonumber(parts[4])
    local total = tonumber(parts[5])
    local chunk = parts[6]

    if type(key) ~= "string" or not RECIPE_KEYS[key] or not ts or not index or not total then
        return
    end
    if total < 1 or total > MAX_CHUNKS or index < 1 or index > total then
        return
    end
    if type(chunk) ~= "string" or chunk == "" or #chunk > MAX_CHUNK_BYTES + 20 or not chunk:match("^[%w:%+/=_%-]+$") then
        return
    end

    local targetName = ns:ResolveGuildMemberName(shortSender) or shortSender
    local pendingKey = targetName .. "|" .. key
    local request = pending[pendingKey]
    if not request then
        pendingKey = shortSender .. "|" .. key
        request = pending[pendingKey]
    end
    if not request then
        return
    end

    local buf = buffers[pendingKey]
    if not buf or buf.ts ~= ts or buf.total ~= total then
        buf = { ts = ts, total = total, parts = {}, count = 0 }
        buffers[pendingKey] = buf
    end
    if not buf.parts[index] then
        buf.parts[index] = chunk
        buf.count = buf.count + 1
    end
    if buf.count < total then
        return
    end

    buffers[pendingKey] = nil
    pending[pendingKey] = nil

    local payload = table.concat(buf.parts)
    if not IsValidPayload(payload) then
        return
    end

    local rec = EnsureRecord(targetName)
    rec.links[key] = { payload = payload, ts = ts }
    if rec.profs[key] then
        rec.profs[key].hasLink = true
    end
    ns:NotifySyncUpdated()

    if request.open then
        OpenPayload(payload, key)
    end
end

function P:GetAddonLastSeen(name)
    name = ns:StripRealm(name)
    if name == "" then
        return nil
    end
    if name == GetMe() then
        return Now(), true
    end

    local seen = nil
    if type(AeternumDB) == "table" then
        if type(AeternumDB.addonUsers) == "table" then
            seen = tonumber(AeternumDB.addonUsers[name])
        end
        local rec = type(AeternumDB.craftCache) == "table" and AeternumDB.craftCache[name] or nil
        if type(rec) == "table" and (tonumber(rec.updatedAt) or 0) > 0 then
            seen = math.max(seen or 0, rec.updatedAt)
        end
    end

    if seen and seen > 0 then
        return seen, false
    end
    return nil
end

function P:HasProfessionReport(name)
    name = ns:StripRealm(name)
    if name == GetMe() then
        return true
    end
    local rec = type(AeternumDB) == "table" and type(AeternumDB.craftCache) == "table" and AeternumDB.craftCache[name] or nil
    return type(rec) == "table" and (tonumber(rec.updatedAt) or 0) > 0
end

function P:HasRecipeWindow(key)
    return RECIPE_KEYS[key] == true
end

function P:GetCachedLink(name, key)
    local rec = EnsureCache()[ns:StripRealm(name)]
    local link = type(rec) == "table" and type(rec.links) == "table" and rec.links[key] or nil
    if type(link) == "table" and IsValidPayload(link.payload) then
        return link.payload
    end
    return nil
end

function P:CanOpenRecipes(name, key, isOnline)
    if not RECIPE_KEYS[key] then
        return false
    end
    return self:GetCachedLink(name, key) ~= nil or isOnline == true
end

function P:OpenRecipes(name, key, isOnline)
    name = ns:StripRealm(name)
    if name == "" or not RECIPE_KEYS[key] then
        return
    end

    local cached = self:GetCachedLink(name, key)
    local isMe = name == GetMe()

    if cached then
        OpenPayload(cached, key)
        if isMe or not isOnline then
            return
        end
    elseif isMe then
        Msg("Öffne dein Berufefenster einmal, damit der Link gespeichert wird.")
        return
    elseif not isOnline then
        Msg(name .. " ist offline und der Rezept-Link wurde noch nicht geladen.")
        return
    end

    local pendingKey = name .. "|" .. key
    local existing = pending[pendingKey]
    if existing and existing.deadline > Clock() then
        if not cached then
            existing.open = true
        end
        return
    end

    local request = { deadline = Clock() + REQUEST_TIMEOUT, open = not cached }
    pending[pendingKey] = request
    buffers[pendingKey] = nil

    ns.Sync:Enqueue("LGET|" .. key, "WHISPER", name)
    if not cached then
        Msg("Rezepte von " .. name .. " werden angefragt …")
    end

    ns.Sync:After(REQUEST_TIMEOUT, function()
        if pending[pendingKey] == request then
            pending[pendingKey] = nil
            buffers[pendingKey] = nil
            if not cached then
                Msg(name .. " hat nicht geantwortet (Addon nicht aktiv oder " .. (KEY_LABEL[key] or key) .. "-Fenster noch nie geöffnet).")
            end
        end
    end)
end

local function ComputeClubSignature(data)
    local names = SortedKeys(data)
    local parts = {}
    for _, name in ipairs(names) do
        local info = data[name]
        parts[#parts + 1] = name .. ":" .. (info.complete and "1" or "0") .. ":" .. table.concat(info.keys, ",")
    end
    return table.concat(parts, ";")
end

function P:StartClubFetch()
    if clubBusy then
        return
    end
    if type(C_Club) ~= "table" or type(C_Club.GetGuildClubId) ~= "function"
        or type(C_Club.GetClubMembers) ~= "function" or type(C_Club.GetMemberInfo) ~= "function" then
        clubCache = clubCache or {}
        return
    end

    local ok, clubId = pcall(C_Club.GetGuildClubId)
    if not ok or not clubId then
        clubCache = clubCache or {}
        return
    end
    local okM, members = pcall(C_Club.GetClubMembers, clubId)
    if not okM or type(members) ~= "table" or #members == 0 then
        clubCache = clubCache or {}
        return
    end

    clubBusy = true
    clubTriedAt = Clock()
    local result = {}
    local index = 1
    local total = #members

    local function Step()
        local last = math.min(index + CLUB_CHUNK - 1, total)
        for n = index, last do
            local okI, info = pcall(C_Club.GetMemberInfo, clubId, members[n])
            if okI and type(info) == "table" and type(info.name) == "string" then
                local name = ns:StripRealm(info.name)
                if name ~= "" then
                    local keys = {}
                    local seenKeys = {}
                    local complete = true
                    for _, field in ipairs({ "profession1Name", "profession2Name" }) do
                        local rawProf = info[field]
                        if type(rawProf) == "string" and rawProf ~= "" then
                            local key = NAME_TO_KEY[rawProf]
                            if key then
                                if not seenKeys[key] then
                                    seenKeys[key] = true
                                    table.insert(keys, key)
                                end
                            else
                                complete = false
                            end
                        end
                    end
                    if #keys > 0 then
                        table.sort(keys)
                        result[name] = { keys = keys, complete = complete }
                    end
                end
            end
        end

        index = last + 1
        if index <= total then
            Later(CLUB_STEP_DELAY, Step)
        else
            clubBusy = false
            clubMemberCount = #ns:GetGuildMemberNames()
            local sig = ComputeClubSignature(result)
            if sig ~= clubSignature then
                clubSignature = sig
                clubCache = result
                ns.clubVersion = ns.clubVersion + 1
                ns:NotifySyncUpdated()
            elseif not clubCache then
                clubCache = result
            end
        end
    end

    Step()
end

function P:GetClubProfessions()
    local now = Clock()
    if not clubBusy and (now - clubTriedAt) >= CLUB_RETRY_GAP then
        local isEmpty = clubCache == nil or next(clubCache) == nil
        local count = #ns:GetRoster(30).names
        if isEmpty or (count > 0 and count ~= clubMemberCount) then
            clubTriedAt = now
            Later(0, function()
                P:StartClubFetch()
            end)
        end
    end
    return clubCache or {}
end

local function BuildEntries()
    local result = {}
    local roster = ns:GetRoster()
    local classMap = roster.class or {}
    local data = ns.Data

    local function Add(key, entry)
        result[key] = result[key] or {}
        table.insert(result[key], entry)
    end

    local hubByPlayer = {}
    if type(data) == "table" and type(data.crafters) == "table" then
        for key, list in pairs(data.crafters) do
            if type(list) == "table" then
                for _, e in ipairs(list) do
                    if type(e) == "table" and type(e.name) == "string" and e.name ~= "" then
                        local memberName = roster.loaded and ns:ResolveGuildMemberName(e.name) or e.name
                        if memberName then
                            hubByPlayer[memberName] = hubByPlayer[memberName] or {}
                            hubByPlayer[memberName][key] = e
                        end
                    end
                end
            end
        end
    end

    local liveByPlayer = {}
    local cache = EnsureCache()
    for rawName, rec in pairs(cache) do
        if type(rec) == "table" and type(rec.profs) == "table" and next(rec.profs) ~= nil and (tonumber(rec.updatedAt) or 0) > 0 then
            local memberName = ns:ResolveGuildMemberName(rawName)
            if memberName then
                local prev = liveByPlayer[memberName]
                if not prev or (tonumber(rec.updatedAt) or 0) > (tonumber(prev.updatedAt) or 0) then
                    liveByPlayer[memberName] = rec
                end
            end
        end
    end

    local clubByPlayer = P:GetClubProfessions()

    local allPlayers = {}
    for name in pairs(hubByPlayer) do
        allPlayers[name] = true
    end
    for name in pairs(liveByPlayer) do
        allPlayers[name] = true
    end
    for name in pairs(clubByPlayer) do
        if ns:IsGuildMember(name) then
            allPlayers[name] = true
        end
    end

    for name in pairs(allPlayers) do
        local liveRec = liveByPlayer[name]
        local hubProfs = hubByPlayer[name]

        if liveRec then
            for key, info in pairs(liveRec.profs) do
                local hubEntry = hubProfs and hubProfs[key] or nil
                local spec = (hubEntry and type(hubEntry.spec) == "string") and hubEntry.spec or ""
                local hasLink = RECIPE_KEYS[key] and (info.hasLink == true or (type(liveRec.links) == "table" and liveRec.links[key] ~= nil))
                Add(key, {
                    name = name,
                    class = classMap[name] or (hubEntry and hubEntry.class),
                    skill = tonumber(info.skill) or 0,
                    maxSkill = tonumber(info.max) or 300,
                    spec = spec,
                    source = "live",
                    hasLink = hasLink or false,
                })
            end
        else
            local clubInfo = clubByPlayer[name]
            local clubSet = {}
            local prunePrimaryFromHub = false
            if clubInfo and ns:IsGuildMember(name) then
                for _, k in ipairs(clubInfo.keys) do
                    clubSet[k] = true
                end
                prunePrimaryFromHub = (clubInfo.complete == true and #clubInfo.keys > 0)
            end

            local emitted = {}
            if hubProfs then
                for key, e in pairs(hubProfs) do
                    if not (prunePrimaryFromHub and PRIMARY_KEYS[key] and not clubSet[key]) then
                        emitted[key] = true
                        Add(key, {
                            name = name,
                            class = classMap[name] or e.class,
                            skill = tonumber(e.skill) or 0,
                            maxSkill = tonumber(e.maxSkill) or 300,
                            spec = type(e.spec) == "string" and e.spec or "",
                            source = "hub",
                            hasLink = false,
                        })
                    end
                end
            end

            if clubInfo and ns:IsGuildMember(name) then
                for _, key in ipairs(clubInfo.keys) do
                    if not emitted[key] then
                        Add(key, {
                            name = name,
                            class = classMap[name],
                            skill = nil,
                            maxSkill = ns.MAX_PROFESSION_SKILL or 300,
                            spec = "",
                            source = "club",
                            hasLink = false,
                        })
                    end
                end
            end
        end
    end

    return result
end

function P:GetEntries()
    ns:GetRoster()
    local key = ns.rosterVersion .. ":" .. (ns.syncVersion or 0) .. ":" .. (ns.clubVersion or 0)
    if entriesCache and entriesKey == key then
        return entriesCache
    end
    entriesCache = BuildEntries()
    entriesKey = key
    return entriesCache
end

function P:Init()
    if initialized then
        return
    end
    initialized = true

    EnsureCache()
    MigrateCraftCacheOwnName()

    ns.Sync:RegisterHandler("CRAFT", HandleCraft)
    ns.Sync:RegisterHandler("CRFT", HandleCrft)
    ns.Sync:RegisterHandler("CREQ", HandleCreq)
    ns.Sync:RegisterHandler("CHELLO", HandleChello)
    ns.Sync:RegisterHandler("CHAVE", HandleChave)
    ns.Sync:RegisterHandler("CSYNC", HandleCsync)
    ns.Sync:RegisterHandler("LGET", HandleLget)
    ns.Sync:RegisterHandler("LNK", HandleLnk)

    ns:RegisterRosterListener(function()
        MigrateCraftCacheOwnName()
        if not clubBusy and (clubCache == nil or next(clubCache) == nil) and (Clock() - clubTriedAt) >= CLUB_RETRY_GAP then
            P:StartClubFetch()
        end
    end)

    InstallChatHook()

    local frame = CreateFrame("Frame")
    local BUSY_EVENTS = {
        "TRADE_SKILL_UPDATE",
        "TRADE_SKILL_LIST_UPDATE",
        "TRADE_SKILL_DATA_SOURCE_CHANGED",
        "TRADE_SKILL_DETAILS_UPDATE",
    }
    local function SetBusyEvents(on)
        for _, event in ipairs(BUSY_EVENTS) do
            if on then
                pcall(frame.RegisterEvent, frame, event)
            else
                pcall(frame.UnregisterEvent, frame, event)
            end
        end
    end

    for _, event in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "SKILL_LINES_CHANGED" }) do
        pcall(frame.RegisterEvent, frame, event)
    end

    frame:SetScript("OnEvent", function(_, event)
        if event == "SKILL_LINES_CHANGED" then
            if Clock() >= suppressSkillEventsUntil then
                ScheduleOwnUpdate()
            end
        elseif event == "TRADE_SKILL_CLOSE" then
            SetBusyEvents(false)
        elseif event == "TRADE_SKILL_SHOW" then
            SetBusyEvents(true)
            CaptureOwnLink()
            ns.Sync:After(0.7, CaptureOwnLink)
            ns.Sync:After(2.5, CaptureOwnLink)
        elseif Clock() - lastCaptureClock >= 1 then
            CaptureOwnLink()
        end
    end)

    ns.Sync:After(math.random(8, 16), function()
        P:UpdateOwn(true)

        local localMaxTs = GetLocalMaxCraftTimestamp()
        collectingCraftHave = true
        craftHelloSinceTs = localMaxTs
        bestCraftHaveTs = localMaxTs
        bestCraftHaveSender = nil

        ns.Sync:Enqueue(string.format("CHELLO|%d|%d", PROTOCOL_VERSION, localMaxTs), "GUILD")

        ns.Sync:After(2.0, function()
            collectingCraftHave = false
            if bestCraftHaveSender then
                ns.Sync:Enqueue(string.format("CSYNC|%d", craftHelloSinceTs), "WHISPER", bestCraftHaveSender)
                bestCraftHaveSender = nil
            elseif localMaxTs == 0 then
                ns.Sync:Enqueue("CREQ|1", "GUILD")
            end
        end)
    end)

    ns.Sync:After(math.random(15, 25), function()
        P:StartClubFetch()
    end)
end
