local _, ns = ...

ns.Sync = ns.Sync or {}

local PREFIX = "AETERNUM1"
local PROTOCOL_VERSION = 1
local SEND_INTERVAL = 0.4
local MAX_MESSAGE_BYTES = 255
local MAX_DISCORD_LEN = 32
local FUTURE_TS_TOLERANCE = 300
local ID_CHARS = "abcdefghijklmnopqrstuvwxyz0123456789"
local PROFILE_ID_LEN = 8
local VREQ_COOLDOWN = 60

local DISCORD_SCHEMA_VERSION = 1
local DISCORD_MAX_CHUNK_BYTES = 250
local DISCORD_MAX_CHUNKS = 500
local DISCORD_MAX_NICK_CHARS = 64
local DISCORD_MAX_NICK_BYTES = 96
local DISCORD_CLAIM_MIN = 1.0
local DISCORD_CLAIM_MAX = 5.0
local DISCORD_CLAIM_COOLDOWN = 45
local DISCORD_CHECK_COOLDOWN = 120
local DISCORD_TRANSFER_TIMEOUT = 180

local syncInitialized = false
local driverFrame
local eventFrame
local sendQueue = {}
local sendCooldown = 0
local timers = {}
local handlers = {}
local vreqCooldowns = {}

local collectingHave = false
local helloSinceTs = 0
local bestHaveTs = 0
local bestHaveSender = nil

local discordByChar = {}
local discordByCharLower = {}
local pendingClaims = {}
local recentClaims = {}
local incomingTransfer = nil
local lastDiscordCheckClock = -999
local pendingPullTimer = false
local discordCheckScheduled = false

local function RegisterPrefix(prefix)
    if C_ChatInfo and type(C_ChatInfo.RegisterAddonMessagePrefix) == "function" then
        C_ChatInfo.RegisterAddonMessagePrefix(prefix)
    elseif type(RegisterAddonMessagePrefix) == "function" then
        RegisterAddonMessagePrefix(prefix)
    end
end

local function RawSendAddonMessage(prefix, message, channel, target)
    if C_ChatInfo and type(C_ChatInfo.SendAddonMessage) == "function" then
        return C_ChatInfo.SendAddonMessage(prefix, message, channel, target)
    elseif type(SendAddonMessage) == "function" then
        return SendAddonMessage(prefix, message, channel, target)
    end
end

local function TrimUTF8Bytes(str, maxBytes)
    if type(str) ~= "string" then
        return ""
    end
    if not maxBytes or #str <= maxBytes then
        return str
    end

    local i = maxBytes
    while i > 0 do
        local nextByte = string.byte(str, i + 1)
        if not nextByte or nextByte < 0x80 or nextByte >= 0xC0 then
            break
        end
        i = i - 1
    end
    return str:sub(1, i)
end

local function TrimUTF8Chars(str, maxChars)
    if type(str) ~= "string" then
        return ""
    end
    if not maxChars or maxChars <= 0 then
        return ""
    end

    local count = 0
    local pos = 1
    local len = #str
    while pos <= len do
        local b = string.byte(str, pos)
        local charLen = 1
        if b >= 0xF0 then
            charLen = 4
        elseif b >= 0xE0 then
            charLen = 3
        elseif b >= 0xC0 then
            charLen = 2
        end
        count = count + 1
        if count > maxChars then
            return str:sub(1, pos - 1)
        end
        pos = pos + charLen
    end
    return str
end

local function SanitizeField(str, maxChars, maxBytes)
    if type(str) ~= "string" then
        return ""
    end
    local cleaned = str:gsub("%c", ""):gsub("[|,]", "")
    cleaned = cleaned:match("^%s*(.-)%s*$") or ""
    if maxChars then
        cleaned = TrimUTF8Chars(cleaned, maxChars)
    end
    if maxBytes then
        cleaned = TrimUTF8Bytes(cleaned, maxBytes)
    end
    return cleaned
end

local function SplitExact(str, sep)
    local fields = {}
    if type(str) ~= "string" then
        return fields
    end

    local start = 1
    while true do
        local idx = str:find(sep, start, true)
        if not idx then
            table.insert(fields, str:sub(start))
            break
        end
        table.insert(fields, str:sub(start, idx - 1))
        start = idx + #sep
    end
    return fields
end

local function NormalizeTwinks(twinksList, fallbackName)
    local result = {}
    local seen = {}

    if type(twinksList) == "table" then
        for _, rawName in ipairs(twinksList) do
            local cleanName = SanitizeField(ns:StripRealm(rawName), nil, 48)
            if cleanName ~= "" and not seen[cleanName] then
                seen[cleanName] = true
                table.insert(result, cleanName)
            end
        end
    end

    local cleanFallback = SanitizeField(ns:StripRealm(fallbackName), nil, 48)
    if #result == 0 and cleanFallback ~= "" then
        seen[cleanFallback] = true
        table.insert(result, cleanFallback)
    end

    table.sort(result)
    return result
end

local function ContainsTwink(twinksList, targetName)
    if type(twinksList) ~= "table" or type(targetName) ~= "string" or targetName == "" then
        return false
    end
    for _, name in ipairs(twinksList) do
        if name == targetName then
            return true
        end
    end
    return false
end

local function GenerateProfileId()
    local chars = {}
    local poolLen = #ID_CHARS
    for i = 1, PROFILE_ID_LEN do
        local idx = math.random(1, poolLen)
        chars[i] = ID_CHARS:sub(idx, idx)
    end
    return table.concat(chars)
end

local function GetBasePlayerName()
    if type(UnitName) ~= "function" then
        return ""
    end
    return SanitizeField(ns:StripRealm(UnitName("player")), nil, 48)
end

local function GetPlayerName()
    return SanitizeField(ns:GetOwnName(), nil, 48)
end

local function GetLocalMaxTimestamp()
    local cache = type(AeternumDB) == "table" and AeternumDB.syncCache or nil
    if type(cache) ~= "table" then
        return 0
    end

    local maxTs = 0
    for _, entry in pairs(cache) do
        if type(entry) == "table" then
            local ts = tonumber(entry.updatedAt) or 0
            if ts > maxTs then
                maxTs = ts
            end
        end
    end
    return maxTs
end

local function SerializeProfile(profileId, profile)
    if type(profile) ~= "table" then
        return nil
    end

    local id = SanitizeField(profileId, PROFILE_ID_LEN, 16)
    local updatedAt = math.floor(tonumber(profile.updatedAt) or 0)
    local mainName = SanitizeField(ns:StripRealm(profile.main), nil, 48)
    local discordName = SanitizeField(profile.discord or "", MAX_DISCORD_LEN, 64)
    local twinks = NormalizeTwinks(profile.twinks, mainName)

    if id == "" or mainName == "" or updatedAt <= 0 then
        return nil
    end

    local header = string.format("PROF|%s|%d|%s|%s|", id, updatedAt, mainName, discordName)
    if #header > MAX_MESSAGE_BYTES then
        local maxDiscordBytes = math.max(0, #discordName - (#header - MAX_MESSAGE_BYTES))
        discordName = TrimUTF8Bytes(discordName, maxDiscordBytes)
        header = string.format("PROF|%s|%d|%s|%s|", id, updatedAt, mainName, discordName)
    end

    local budget = MAX_MESSAGE_BYTES - #header
    if budget <= 0 then
        return header:sub(1, MAX_MESSAGE_BYTES)
    end

    local twinkParts = {}
    local usedBytes = 0
    for _, twinkName in ipairs(twinks) do
        local sepBytes = (#twinkParts > 0) and 1 or 0
        if usedBytes + sepBytes + #twinkName <= budget then
            table.insert(twinkParts, twinkName)
            usedBytes = usedBytes + sepBytes + #twinkName
        else
            break
        end
    end

    return header .. table.concat(twinkParts, ",")
end

local recentWhisperTargets = {}
local recentOfflineTargets = {}
local whisperFilterInstalled = false

local function PurgeWhisperQueueFor(name)
    local short = ns:StripRealm(name)
    local i = 1
    while i <= #sendQueue do
        local entry = sendQueue[i]
        if entry.channel == "WHISPER" and (entry.target == name or (short ~= "" and ns:StripRealm(entry.target) == short)) then
            table.remove(sendQueue, i)
        else
            i = i + 1
        end
    end
end

local function IsWhisperTargetOnline(target)
    local now = type(GetTime) == "function" and GetTime() or 0
    local short = ns:StripRealm(target)
    if (recentOfflineTargets[target] or 0) > now or (short ~= "" and (recentOfflineTargets[short] or 0) > now) then
        return false
    end
    local roster = type(ns.GetRoster) == "function" and ns:GetRoster(30) or nil
    if not roster or not roster.loaded or type(roster.online) ~= "table" then
        return true
    end
    local resolved = (type(ns.ResolveGuildMemberName) == "function" and ns:ResolveGuildMemberName(short)) or short
    return roster.online[resolved] == true or roster.online[short] == true
end

local function SendRawChecked(message, channel, target)
    if channel == "WHISPER" then
        if not IsWhisperTargetOnline(target) then
            return false
        end
        local exp = (type(GetTime) == "function" and GetTime() or 0) + 4
        recentWhisperTargets[target] = exp
        local short = ns:StripRealm(target)
        if short ~= "" then
            recentWhisperTargets[short] = exp
        end
    end
    if channel == "RAID" then
        if not (type(IsInRaid) == "function" and IsInRaid()) then
            return false
        end
    end
    RawSendAddonMessage(PREFIX, message, channel, target)
    return true
end

local function OnDriverUpdate(self, elapsed)
    if sendCooldown > 0 then
        sendCooldown = sendCooldown - elapsed
    end

    if sendCooldown <= 0 then
        local sent = false
        while #sendQueue > 0 do
            local nextMsg = table.remove(sendQueue, 1)
            if SendRawChecked(nextMsg.message, nextMsg.channel, nextMsg.target) then
                sendCooldown = SEND_INTERVAL
                sent = true
                break
            end
        end
        if not sent then
            sendCooldown = 0
        end
    end

    if #timers > 0 then
        local fired = {}
        local i = 1
        while i <= #timers do
            local t = timers[i]
            t.remaining = t.remaining - elapsed
            if t.remaining <= 0 then
                table.remove(timers, i)
                table.insert(fired, t.fn)
            else
                i = i + 1
            end
        end
        for _, fn in ipairs(fired) do
            pcall(fn)
        end
    end

    if sendCooldown <= 0 and #sendQueue == 0 and #timers == 0 then
        self:SetScript("OnUpdate", nil)
    end
end

local function EnsureDriverRunning()
    if driverFrame and (sendCooldown > 0 or #sendQueue > 0 or #timers > 0) then
        driverFrame:SetScript("OnUpdate", OnDriverUpdate)
    end
end

local function ScheduleAfter(delay, fn)
    if type(fn) ~= "function" then
        return
    end
    table.insert(timers, {
        remaining = math.max(0, tonumber(delay) or 0),
        fn = fn,
    })
    EnsureDriverRunning()
end

local function EnqueueMessage(message, channel, target)
    if type(message) ~= "string" or message == "" then
        return
    end
    if #message > MAX_MESSAGE_BYTES then
        return
    end
    if channel == "WHISPER" and (type(target) ~= "string" or target == "") then
        return
    end
    if channel == "WHISPER" and not IsWhisperTargetOnline(target) then
        return
    end

    if sendCooldown <= 0 and #sendQueue == 0 then
        if SendRawChecked(message, channel, target) then
            sendCooldown = SEND_INTERVAL
        end
    else
        table.insert(sendQueue, {
            message = message,
            channel = channel,
            target = target,
        })
    end
    EnsureDriverRunning()
end

local function HandleProfileMessage(parts)
    local profileId = parts[2]
    local incomingTs = tonumber(parts[3])
    local rawMain = parts[4]
    local rawDiscord = parts[5]
    local rawTwinksCsv = parts[6]

    if type(profileId) ~= "string" or not profileId:match("^[a-zA-Z0-9_-]+$") or #profileId > 32 then
        return
    end
    if not incomingTs or incomingTs <= 0 then
        return
    end
    incomingTs = math.floor(incomingTs)

    local now = type(time) == "function" and time() or 0
    if now > 0 and incomingTs > (now + FUTURE_TS_TOLERANCE) then
        return
    end

    local mainName = SanitizeField(ns:StripRealm(rawMain), nil, 48)
    if mainName == "" then
        return
    end

    local cache = AeternumDB.syncCache
    local existing = cache[profileId]
    if type(existing) == "table" and incomingTs <= (tonumber(existing.updatedAt) or 0) then
        return
    end

    local discordName = SanitizeField(rawDiscord or "", MAX_DISCORD_LEN, 64)
    local twinkItems = SplitExact(rawTwinksCsv or "", ",")
    local twinks = NormalizeTwinks(twinkItems, mainName)

    cache[profileId] = {
        main = mainName,
        discord = discordName,
        twinks = twinks,
        updatedAt = incomingTs,
    }

    ns:NotifySyncUpdated()
end

local function HandleHelloMessage(parts, sender)
    local ver = tonumber(parts[2])
    local incomingMaxTs = tonumber(parts[3])
    if ver ~= PROTOCOL_VERSION or not incomingMaxTs or incomingMaxTs < 0 then
        return
    end

    local localMaxTs = GetLocalMaxTimestamp()
    if localMaxTs > incomingMaxTs then
        EnqueueMessage(string.format("HAVE|%d", localMaxTs), "WHISPER", sender)
    end
end

local function HandleHaveMessage(parts, channel, sender)
    if not collectingHave or channel ~= "WHISPER" then
        return
    end
    local peerMaxTs = tonumber(parts[2])
    if peerMaxTs and peerMaxTs > (bestHaveTs or 0) then
        bestHaveTs = peerMaxTs
        bestHaveSender = sender
    end
end

local function HandleReqMessage(parts, channel, sender)
    if channel ~= "WHISPER" then
        return
    end
    local sinceTs = tonumber(parts[2])
    if not sinceTs or sinceTs < 0 then
        return
    end

    local cache = AeternumDB.syncCache
    if type(cache) ~= "table" then
        return
    end

    local pending = {}
    for profileId, entry in pairs(cache) do
        if type(entry) == "table" and (tonumber(entry.updatedAt) or 0) > sinceTs then
            table.insert(pending, {
                id = profileId,
                entry = entry,
                updatedAt = tonumber(entry.updatedAt) or 0,
            })
        end
    end

    table.sort(pending, function(a, b)
        if a.updatedAt ~= b.updatedAt then
            return a.updatedAt < b.updatedAt
        end
        return tostring(a.id) < tostring(b.id)
    end)

    for _, item in ipairs(pending) do
        local serialized = SerializeProfile(item.id, item.entry)
        if serialized then
            EnqueueMessage(serialized, "WHISPER", sender)
        end
    end
end

local function OnAddonMessage(prefix, message, channel, sender)
    if not ns.initialized or prefix ~= PREFIX then
        return
    end
    if type(message) ~= "string" or type(sender) ~= "string" then
        return
    end

    local shortSender = ns:StripRealm(sender)
    local playerName = GetPlayerName()
    local basePlayerName = GetBasePlayerName()
    if shortSender == "" or shortSender == playerName or (basePlayerName ~= "" and shortSender == basePlayerName) then
        return
    end
    recentOfflineTargets[shortSender] = nil
    recentOfflineTargets[sender] = nil

    if channel == "WHISPER" and not ns:IsGuildMember(shortSender) then
        return
    end

    if type(AeternumDB) == "table" and (channel == "GUILD" or ns:IsGuildMember(shortSender)) then
        if type(AeternumDB.addonUsers) ~= "table" then
            AeternumDB.addonUsers = {}
        end
        local firstSeen = AeternumDB.addonUsers[shortSender] == nil
        AeternumDB.addonUsers[shortSender] = type(time) == "function" and time() or 0
        if firstSeen then
            ns:NotifySyncUpdated()
        end
    end

    local parts = SplitExact(message, "|")
    local msgType = parts[1]

    if msgType == "PROF" then
        HandleProfileMessage(parts)
    elseif msgType == "HELLO" then
        HandleHelloMessage(parts, sender)
    elseif msgType == "HAVE" then
        HandleHaveMessage(parts, channel, sender)
    elseif msgType == "REQ" then
        HandleReqMessage(parts, channel, sender)
    elseif type(handlers[msgType]) == "function" then
        pcall(handlers[msgType], parts, channel, shortSender, sender)
    end
end

function ns.Sync:RegisterHandler(msgType, fn)
    if type(msgType) == "string" and msgType ~= "" and type(fn) == "function" then
        handlers[msgType] = fn
    end
end

function ns.Sync:Enqueue(message, channel, target)
    EnqueueMessage(message, channel, target)
end

function ns.Sync:After(delay, fn)
    ScheduleAfter(delay, fn)
end

function ns.Sync:SendRaid(message)
    if type(message) ~= "string" or message == "" then
        return false
    end
    if not (type(IsInRaid) == "function" and IsInRaid()) then
        return false
    end
    if #message > MAX_MESSAGE_BYTES then
        message = TrimUTF8Bytes(message, MAX_MESSAGE_BYTES)
    end
    EnqueueMessage(message, "RAID")
    return true
end

local function CleanVersion(v)
    if type(v) ~= "string" then
        return nil
    end
    v = v:match("^%s*(.-)%s*$") or ""
    if v == "" or #v > 16 or not v:match("^[%w%.%-_]+$") then
        return nil
    end
    return v
end

local function StoreVersion(name, version)
    version = CleanVersion(version)
    if not version or type(name) ~= "string" or name == "" or type(AeternumDB) ~= "table" then
        return
    end
    local resolved = ns:ResolveGuildMemberName(name) or ns:StripRealm(name)
    if resolved == "" then
        return
    end
    if type(AeternumDB.addonVersions) ~= "table" then
        AeternumDB.addonVersions = {}
    end
    local old = AeternumDB.addonVersions[resolved]
    AeternumDB.addonVersions[resolved] = {
        v = version,
        t = type(time) == "function" and time() or 0,
    }
    if not (type(old) == "table" and old.v == version) then
        ns:NotifySyncUpdated()
    end
end

function ns.Sync:GetAddonVersion(name)
    name = ns:StripRealm(name)
    if name == "" then
        return nil
    end
    if name == GetPlayerName() then
        local own = CleanVersion(ns:GetVersion())
        return own, nil
    end
    local versions = type(AeternumDB) == "table" and type(AeternumDB.addonVersions) == "table"
        and AeternumDB.addonVersions or nil
    if not versions then
        return nil
    end
    local rec = versions[name]
    if type(rec) ~= "table" then
        local resolved = ns:ResolveGuildMemberName(name)
        if resolved then
            rec = versions[resolved]
        end
    end
    if type(rec) == "table" and type(rec.v) == "string" then
        return rec.v, tonumber(rec.t)
    end
    return nil
end

handlers["VER"] = function(parts, _, shortSender)
    StoreVersion(shortSender, parts[2])
end

handlers["VREQ"] = function(parts, _, shortSender, sender)
    StoreVersion(shortSender, parts[2])
    local nowClock = type(GetTime) == "function" and GetTime() or 0
    if (vreqCooldowns[shortSender] or 0) > nowClock then
        return
    end
    vreqCooldowns[shortSender] = nowClock + VREQ_COOLDOWN
    local own = CleanVersion(ns:GetVersion())
    if own then
        ScheduleAfter(1 + math.random() * 9, function()
            EnqueueMessage("VER|" .. own, "WHISPER", sender)
        end)
    end
end

function ns.Sync:GetAllProfiles()
    if type(AeternumDB) == "table" and type(AeternumDB.syncCache) == "table" then
        return AeternumDB.syncCache
    end
    return {}
end

function ns.Sync:MigrateOwnName()
    if type(AeternumDB) ~= "table" or type(AeternumDB.syncCache) ~= "table" then
        return false
    end
    local pid = AeternumDB.myProfileId
    local entry = pid and AeternumDB.syncCache[pid] or nil
    local fullName = GetPlayerName()
    local baseName = GetBasePlayerName()
    if type(entry) ~= "table" or fullName == "" or baseName == "" or fullName == baseName then
        return false
    end

    local changed = false
    local newMain = entry.main
    if entry.main == baseName then
        newMain = fullName
        changed = true
    end

    local newTwinks = {}
    for _, name in ipairs(entry.twinks or {}) do
        if name == baseName then
            name = fullName
            changed = true
        end
        table.insert(newTwinks, name)
    end

    if changed then
        self:UpdateOwnProfile(entry.discord or "", newMain, newTwinks)
    end
    return changed
end

function ns.Sync:GetOwnProfile()
    if type(AeternumDB) ~= "table" or type(AeternumDB.syncCache) ~= "table" then
        return nil, nil, GetPlayerName()
    end
    local pid = AeternumDB.myProfileId
    local entry = pid and AeternumDB.syncCache[pid] or nil
    return entry, pid, GetPlayerName()
end

function ns.Sync:BroadcastOwnProfile()
    if not syncInitialized or type(AeternumDB) ~= "table" then
        return
    end
    local pid = AeternumDB.myProfileId
    local entry = pid and AeternumDB.syncCache and AeternumDB.syncCache[pid] or nil
    if type(entry) ~= "table" then
        return
    end

    local payload = SerializeProfile(pid, entry)
    if payload then
        EnqueueMessage(payload, "GUILD")
    end
end

function ns.Sync:UpdateOwnProfile(discord, main, twinks)
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if type(AeternumDB.myProfileId) ~= "string" or not AeternumDB.myProfileId:match("^[a-zA-Z0-9_-]+$") then
        AeternumDB.myProfileId = GenerateProfileId()
    end
    if type(AeternumDB.syncCache) ~= "table" then
        AeternumDB.syncCache = {}
    end

    local playerName = GetPlayerName()
    local existing = AeternumDB.syncCache[AeternumDB.myProfileId]

    local cleanMain = SanitizeField(ns:StripRealm(main), nil, 48)
    if cleanMain == "" then
        cleanMain = (type(existing) == "table" and existing.main) or playerName
    end

    local cleanDiscord = SanitizeField(discord or "", MAX_DISCORD_LEN, 64)
    local sourceTwinks = twinks
    if type(sourceTwinks) ~= "table" then
        sourceTwinks = (type(existing) == "table" and existing.twinks) or { cleanMain }
    end
    local cleanTwinks = NormalizeTwinks(sourceTwinks, cleanMain)

    AeternumDB.syncCache[AeternumDB.myProfileId] = {
        main = cleanMain,
        discord = cleanDiscord,
        twinks = cleanTwinks,
        updatedAt = type(time) == "function" and time() or 0,
    }

    self:BroadcastOwnProfile()
    ns:NotifySyncUpdated()
end

------------------------------------------------------------------------
-- Lokaler Discord-Import & Gossip-Sync (Sonderzeichen wie '|' bleiben erhalten)
------------------------------------------------------------------------
local DISCORD_ENCODE_MAP = {
    ["%"] = "%25",
    ["|"] = "%7C",
    [";"] = "%3B",
    ["="] = "%3D",
    [","] = "%2C",
}

local DISCORD_DECODE_MAP = {
    ["25"] = "%",
    ["7C"] = "|",
    ["3B"] = ";",
    ["3D"] = "=",
    ["2C"] = ",",
}

local function EncodeDiscordField(str)
    if type(str) ~= "string" then
        return ""
    end
    return (str:gsub("[%%|;=,]", DISCORD_ENCODE_MAP))
end

local function DecodeDiscordField(str)
    if type(str) ~= "string" then
        return ""
    end
    return (str:gsub("%%(%x%x)", function(hex)
        return DISCORD_DECODE_MAP[string.upper(hex)] or ("%" .. hex)
    end))
end

local function SanitizeDiscordNick(str)
    if type(str) ~= "string" then
        return ""
    end
    local cleaned = str:gsub("%c", "")
    cleaned = cleaned:match("^%s*(.-)%s*$") or ""
    cleaned = TrimUTF8Chars(cleaned, DISCORD_MAX_NICK_CHARS)
    cleaned = TrimUTF8Bytes(cleaned, DISCORD_MAX_NICK_BYTES)
    cleaned = cleaned:match("^%s*(.-)%s*$") or ""
    return cleaned
end

local function SanitizeCharName(str)
    if type(str) ~= "string" then
        return ""
    end
    local stripped = ns:StripRealm(str)
    local cleaned = stripped:gsub("[%c|;,=]", "")
    cleaned = cleaned:match("^%s*(.-)%s*$") or ""
    return TrimUTF8Bytes(cleaned, 48)
end

local function SanitizeDiscordId(str)
    if type(str) ~= "string" then
        return ""
    end
    local cleaned = str:match("^%s*(.-)%s*$") or ""
    if cleaned == "" or #cleaned > 32 or not cleaned:match("^[a-zA-Z0-9_%-]+$") then
        return ""
    end
    return cleaned
end

local function NormalizeDiscordProfiles(rawProfiles)
    local list = {}
    if type(rawProfiles) ~= "table" then
        return list
    end
    for _, entry in ipairs(rawProfiles) do
        if type(entry) == "table" then
            local id = SanitizeDiscordId(entry.id)
            local discord = SanitizeDiscordNick(entry.discord)
            if id ~= "" and discord ~= "" and type(entry.chars) == "table" then
                local chars = {}
                local seen = {}
                for _, rawChar in ipairs(entry.chars) do
                    local cleanChar = SanitizeCharName(rawChar)
                    if cleanChar ~= "" and not seen[cleanChar] then
                        seen[cleanChar] = true
                        table.insert(chars, cleanChar)
                    end
                end
                if #chars > 0 then
                    table.sort(chars)
                    table.insert(list, {
                        id = id,
                        discord = discord,
                        chars = chars,
                    })
                end
            end
        end
    end
    table.sort(list, function(a, b)
        return a.id < b.id
    end)
    return list
end

local function GetDiscordStore()
    if type(AeternumDB) ~= "table" then
        return nil
    end
    local map = AeternumDB.discordMap
    if type(map) ~= "table" then
        return nil
    end
    return map
end

local function GetLocalDiscordVersion()
    local map = GetDiscordStore()
    return map and tonumber(map.version) or 0
end

local function RebuildDiscordLookup()
    discordByChar = {}
    discordByCharLower = {}
    local map = GetDiscordStore()
    if not map or type(map.profiles) ~= "table" then
        return
    end
    for _, entry in ipairs(map.profiles) do
        if type(entry) == "table" and type(entry.discord) == "string" and entry.discord ~= "" and type(entry.chars) == "table" then
            for _, charName in ipairs(entry.chars) do
                if type(charName) == "string" and charName ~= "" then
                    discordByChar[charName] = entry.discord
                    local lower = ns:LowerUTF8(charName)
                    if lower ~= "" then
                        discordByCharLower[lower] = entry.discord
                    end
                end
            end
        end
    end
end

local function FormatDiscordVersion(ver)
    local num = tonumber(ver) or 0
    if num > 1000000000 and type(date) == "function" then
        return date("%d.%m.%Y %H:%M", num) .. " (" .. tostring(num) .. ")"
    elseif num > 0 then
        return tostring(num)
    end
    return "keiner"
end

local function BuildDiscordChunks(version, profiles)
    local ver = math.floor(tonumber(version) or 0)
    if ver <= 0 or ver > 999999999999 then
        return nil
    end

    local headerReserve = #string.format("DMDATA|%d|%d|%d|%d|", DISCORD_SCHEMA_VERSION, ver, DISCORD_MAX_CHUNKS, DISCORD_MAX_CHUNKS)
    local maxPayloadBytes = DISCORD_MAX_CHUNK_BYTES - headerReserve
    if maxPayloadBytes < 32 then
        return nil
    end

    local normalized = NormalizeDiscordProfiles(profiles)
    local payloads = {}
    local current = ""

    local function FlushCurrent()
        if current ~= "" then
            table.insert(payloads, current)
            current = ""
        end
    end

    local function AppendSegment(seg)
        if #seg > maxPayloadBytes then
            return false
        end
        if current == "" then
            current = seg
            return true
        end
        if #current + 1 + #seg <= maxPayloadBytes then
            current = current .. ";" .. seg
            return true
        end
        FlushCurrent()
        current = seg
        return true
    end

    for _, entry in ipairs(normalized) do
        local encId = EncodeDiscordField(entry.id)
        local encDiscord = EncodeDiscordField(entry.discord)
        local prefix = encId .. "=" .. encDiscord .. "="
        if #prefix >= maxPayloadBytes - 20 then
            local rawNick = entry.discord
            while #rawNick > 0 and #prefix >= maxPayloadBytes - 20 do
                rawNick = TrimUTF8Bytes(rawNick, #rawNick - 1)
                encDiscord = EncodeDiscordField(rawNick)
                prefix = encId .. "=" .. encDiscord .. "="
            end
        end

        local charList = {}
        local segLen = #prefix
        for _, charName in ipairs(entry.chars) do
            local encChar = EncodeDiscordField(charName)
            local sep = (#charList > 0) and 1 or 0
            if segLen + sep + #encChar <= maxPayloadBytes then
                table.insert(charList, encChar)
                segLen = segLen + sep + #encChar
            else
                if #charList > 0 then
                    AppendSegment(prefix .. table.concat(charList, ","))
                    charList = {}
                    segLen = #prefix
                end
                if #prefix + #encChar <= maxPayloadBytes then
                    table.insert(charList, encChar)
                    segLen = #prefix + #encChar
                end
            end
        end
        if #charList > 0 then
            AppendSegment(prefix .. table.concat(charList, ","))
        end
    end
    FlushCurrent()

    if #payloads == 0 then
        payloads[1] = ""
    end
    if #payloads > DISCORD_MAX_CHUNKS then
        return nil
    end

    local total = #payloads
    local messages = {}
    for idx, payload in ipairs(payloads) do
        local msg = string.format("DMDATA|%d|%d|%d|%d|%s", DISCORD_SCHEMA_VERSION, ver, idx, total, payload)
        if #msg > DISCORD_MAX_CHUNK_BYTES then
            return nil
        end
        table.insert(messages, msg)
    end
    return messages
end

local function ScheduleDiscordClaim(targetShort, targetFull, peerVer)
    if not syncInitialized or type(targetShort) ~= "string" or targetShort == "" or type(targetFull) ~= "string" or targetFull == "" then
        return
    end
    local localVer = GetLocalDiscordVersion()
    if localVer <= peerVer or #sendQueue > 300 then
        return
    end

    local nowClock = type(GetTime) == "function" and GetTime() or 0
    local recent = recentClaims[targetShort]
    if recent and recent.untilClock > nowClock and recent.ver >= localVer then
        return
    end
    if pendingClaims[targetShort] then
        return
    end

    local claim = {
        version = localVer,
        targetFull = targetFull,
        cancelled = false,
    }
    pendingClaims[targetShort] = claim

    local delay = DISCORD_CLAIM_MIN + math.random() * (DISCORD_CLAIM_MAX - DISCORD_CLAIM_MIN)
    ScheduleAfter(delay, function()
        if claim.cancelled or pendingClaims[targetShort] ~= claim then
            return
        end
        pendingClaims[targetShort] = nil

        if not IsWhisperTargetOnline(claim.targetFull) then
            return
        end

        local curVer = GetLocalDiscordVersion()
        if curVer <= peerVer then
            return
        end
        local map = GetDiscordStore()
        local chunks = BuildDiscordChunks(curVer, map and map.profiles or {})
        if not chunks then
            return
        end

        local fireClock = type(GetTime) == "function" and GetTime() or 0
        recentClaims[targetShort] = { untilClock = fireClock + DISCORD_CLAIM_COOLDOWN, ver = curVer }
        EnqueueMessage(string.format("DMCLAIM|%d|%d|%s", DISCORD_SCHEMA_VERSION, curVer, targetShort), "GUILD")
        for _, chunkMsg in ipairs(chunks) do
            EnqueueMessage(chunkMsg, "WHISPER", claim.targetFull)
        end
    end)
end

handlers["DMVER"] = function(parts, channel, shortSender, sender)
    if channel ~= "GUILD" then
        return
    end
    local schema = tonumber(parts[2])
    local peerVer = tonumber(parts[3])
    if schema ~= DISCORD_SCHEMA_VERSION or not peerVer or peerVer < 0 then
        return
    end
    peerVer = math.floor(peerVer)

    local localVer = GetLocalDiscordVersion()
    if localVer > peerVer then
        ScheduleDiscordClaim(shortSender, sender, peerVer)
    elseif peerVer > localVer then
        if incomingTransfer and incomingTransfer.ver >= peerVer then
            return
        end
        if not pendingPullTimer then
            pendingPullTimer = true
            ScheduleAfter(2.0 + math.random() * 4.0, function()
                pendingPullTimer = false
                local curVer = GetLocalDiscordVersion()
                if curVer < peerVer and not (incomingTransfer and incomingTransfer.ver >= peerVer) then
                    EnqueueMessage(string.format("DMREQ|%d|%d", DISCORD_SCHEMA_VERSION, curVer), "GUILD")
                end
            end)
        end
    end
end

handlers["DMREQ"] = function(parts, channel, shortSender, sender)
    if channel ~= "GUILD" then
        return
    end
    local schema = tonumber(parts[2])
    local peerVer = tonumber(parts[3])
    if schema ~= DISCORD_SCHEMA_VERSION or not peerVer or peerVer < 0 then
        return
    end
    ScheduleDiscordClaim(shortSender, sender, math.floor(peerVer))
end

handlers["DMCLAIM"] = function(parts, channel)
    if channel ~= "GUILD" then
        return
    end
    local schema = tonumber(parts[2])
    local claimVer = tonumber(parts[3])
    local targetShort = parts[4]
    if schema ~= DISCORD_SCHEMA_VERSION or not claimVer or type(targetShort) ~= "string" or targetShort == "" then
        return
    end
    claimVer = math.floor(claimVer)

    local nowClock = type(GetTime) == "function" and GetTime() or 0
    recentClaims[targetShort] = { untilClock = nowClock + DISCORD_CLAIM_COOLDOWN, ver = claimVer }

    local claim = pendingClaims[targetShort]
    if claim and claimVer >= claim.version then
        claim.cancelled = true
        pendingClaims[targetShort] = nil
    end
end

handlers["DMDATA"] = function(parts, channel)
    if channel ~= "WHISPER" then
        return
    end
    local schema = tonumber(parts[2])
    local ver = tonumber(parts[3])
    local idx = tonumber(parts[4])
    local total = tonumber(parts[5])
    local payload = parts[6]
    if schema ~= DISCORD_SCHEMA_VERSION or not ver or not idx or not total or type(payload) ~= "string" then
        return
    end
    ver = math.floor(ver)
    idx = math.floor(idx)
    total = math.floor(total)
    if ver <= 0 or total < 1 or total > DISCORD_MAX_CHUNKS or idx < 1 or idx > total then
        return
    end
    if ver <= GetLocalDiscordVersion() then
        return
    end

    local nowClock = type(GetTime) == "function" and GetTime() or 0
    if incomingTransfer then
        if nowClock - (incomingTransfer.updatedClock or 0) > DISCORD_TRANSFER_TIMEOUT then
            incomingTransfer = nil
        elseif ver > incomingTransfer.ver then
            incomingTransfer = nil
        elseif ver < incomingTransfer.ver then
            return
        elseif total ~= incomingTransfer.total then
            incomingTransfer = nil
            return
        end
    end

    if not incomingTransfer then
        incomingTransfer = {
            ver = ver,
            total = total,
            chunks = {},
            received = 0,
            updatedClock = nowClock,
        }
    end

    if incomingTransfer.chunks[idx] == nil then
        incomingTransfer.chunks[idx] = payload
        incomingTransfer.received = incomingTransfer.received + 1
    end
    incomingTransfer.updatedClock = nowClock

    if incomingTransfer.received < incomingTransfer.total then
        return
    end

    local transfer = incomingTransfer
    incomingTransfer = nil
    pendingPullTimer = false

    local byId = {}
    local orderedIds = {}
    for cIdx = 1, transfer.total do
        local chunkPayload = transfer.chunks[cIdx]
        if type(chunkPayload) ~= "string" then
            return
        end
        if chunkPayload ~= "" then
            local records = SplitExact(chunkPayload, ";")
            for _, rec in ipairs(records) do
                if rec ~= "" then
                    local fields = SplitExact(rec, "=")
                    if #fields ~= 3 then
                        return
                    end
                    local id = SanitizeDiscordId(DecodeDiscordField(fields[1]))
                    local discord = SanitizeDiscordNick(DecodeDiscordField(fields[2]))
                    if id == "" or discord == "" then
                        return
                    end
                    local entry = byId[id]
                    if not entry then
                        entry = { id = id, discord = discord, chars = {}, seen = {} }
                        byId[id] = entry
                        table.insert(orderedIds, id)
                    end
                    local rawChars = SplitExact(fields[3], ",")
                    for _, rawChar in ipairs(rawChars) do
                        local cleanChar = SanitizeCharName(DecodeDiscordField(rawChar))
                        if cleanChar ~= "" and not entry.seen[cleanChar] then
                            entry.seen[cleanChar] = true
                            table.insert(entry.chars, cleanChar)
                        end
                    end
                end
            end
        end
    end

    if ver <= GetLocalDiscordVersion() or type(AeternumDB) ~= "table" then
        return
    end

    local rawProfiles = {}
    for _, id in ipairs(orderedIds) do
        table.insert(rawProfiles, byId[id])
    end

    AeternumDB.discordMap = {
        schemaVersion = DISCORD_SCHEMA_VERSION,
        version = ver,
        profiles = NormalizeDiscordProfiles(rawProfiles),
    }
    RebuildDiscordLookup()
    ns:NotifySyncUpdated()
end

function ns.Sync:GetDiscordVersion()
    return GetLocalDiscordVersion()
end

function ns.Sync:GetDiscordMapping(charName)
    if type(charName) ~= "string" or charName == "" then
        return nil, 0
    end
    local clean = ns:StripRealm(charName)
    local found = discordByChar[charName] or discordByChar[clean]
    if not found and clean ~= "" then
        found = discordByCharLower[ns:LowerUTF8(clean)]
    end
    if not found and clean ~= "" and type(ns.ResolveGuildMemberName) == "function" then
        local resolved = ns:ResolveGuildMemberName(clean)
        if type(resolved) == "string" and resolved ~= "" then
            found = discordByChar[resolved] or discordByCharLower[ns:LowerUTF8(resolved)]
        end
    end
    if found and found ~= "" then
        return found, GetLocalDiscordVersion()
    end
    return nil, 0
end

function ns.Sync:GetDiscordMappingForChars(charList)
    if type(charList) ~= "table" then
        return nil, 0
    end
    for _, name in ipairs(charList) do
        local found, ver = self:GetDiscordMapping(name)
        if found then
            return found, ver
        end
    end
    return nil, 0
end

function ns.Sync:GetDiscordSyncStatus()
    local map = GetDiscordStore()
    local profileCount = (map and type(map.profiles) == "table") and #map.profiles or 0
    local charCount = 0
    for _ in pairs(discordByChar) do
        charCount = charCount + 1
    end
    local imp = type(ns.DiscordImport) == "table" and ns.DiscordImport or nil
    local impVer = (imp and tonumber(imp.version)) and math.floor(tonumber(imp.version)) or 0
    return {
        version = GetLocalDiscordVersion(),
        profileCount = profileCount,
        charCount = charCount,
        hasLocalImport = imp ~= nil and tonumber(imp.schemaVersion) == DISCORD_SCHEMA_VERSION and type(imp.profiles) == "table",
        localImportVersion = impVer,
        transferReceived = incomingTransfer and incomingTransfer.received or 0,
        transferTotal = incomingTransfer and incomingTransfer.total or 0,
        queueLen = #sendQueue,
    }
end

function ns.Sync:ImportLocalDiscordData(silent)
    local imp = type(ns.DiscordImport) == "table" and ns.DiscordImport or nil
    if not imp or tonumber(imp.schemaVersion) ~= DISCORD_SCHEMA_VERSION or type(imp.profiles) ~= "table" then
        return false, GetLocalDiscordVersion(), 0
    end
    local ver = math.floor(tonumber(imp.version) or 0)
    if ver <= 0 then
        return false, GetLocalDiscordVersion(), 0
    end

    local localVer = GetLocalDiscordVersion()
    if ver <= localVer then
        return false, localVer, 0
    end
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end

    local profiles = NormalizeDiscordProfiles(imp.profiles)
    AeternumDB.discordMap = {
        schemaVersion = DISCORD_SCHEMA_VERSION,
        version = ver,
        profiles = profiles,
    }
    if incomingTransfer and incomingTransfer.ver <= ver then
        incomingTransfer = nil
    end
    pendingPullTimer = false
    RebuildDiscordLookup()
    ns:NotifySyncUpdated()

    if not silent and type(DEFAULT_CHAT_FRAME) == "table" and type(DEFAULT_CHAT_FRAME.AddMessage) == "function" then
        DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff00ccffAeternum:|r Discord-Mapping importiert (%d Profile, Version %s).",
            #profiles, FormatDiscordVersion(ver)))
    end
    return true, ver, #profiles
end

function ns.Sync:RequestDiscordSync(force)
    if not syncInitialized then
        return false
    end
    local nowClock = type(GetTime) == "function" and GetTime() or 0
    if not force and (nowClock - lastDiscordCheckClock) < DISCORD_CHECK_COOLDOWN then
        return false
    end
    lastDiscordCheckClock = nowClock
    EnqueueMessage(string.format("DMVER|%d|%d", DISCORD_SCHEMA_VERSION, GetLocalDiscordVersion()), "GUILD")
    return true
end

local function ScheduleDiscordZoneCheck()
    if discordCheckScheduled then
        return
    end
    local nowClock = type(GetTime) == "function" and GetTime() or 0
    if (nowClock - lastDiscordCheckClock) < DISCORD_CHECK_COOLDOWN then
        return
    end
    discordCheckScheduled = true
    ScheduleAfter(6 + math.random() * 8, function()
        discordCheckScheduled = false
        ns.Sync:RequestDiscordSync(false)
    end)
end

function ns.Sync:Init()
    if syncInitialized then
        return
    end
    syncInitialized = true

    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if type(AeternumDB.myProfileId) ~= "string" or not AeternumDB.myProfileId:match("^[a-zA-Z0-9_-]+$") then
        AeternumDB.myProfileId = GenerateProfileId()
    end
    if type(AeternumDB.syncCache) ~= "table" then
        AeternumDB.syncCache = {}
    end

    RebuildDiscordLookup()
    local importedDiscord = self:ImportLocalDiscordData(false)

    RegisterPrefix(PREFIX)

    if not whisperFilterInstalled and type(ChatFrame_AddMessageEventFilter) == "function" and type(ERR_CHAT_PLAYER_NOT_FOUND_S) == "string" then
        whisperFilterInstalled = true
        local pattern = "^" .. ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", "(.+)") .. "$"
        ChatFrame_AddMessageEventFilter("CHAT_MSG_SYSTEM", function(_, _, msg)
            if next(recentWhisperTargets) == nil or type(msg) ~= "string" then
                return false
            end
            local name = msg:match(pattern)
            if not name then
                return false
            end
            local now = type(GetTime) == "function" and GetTime() or 0
            local matched = false
            local short = ns:StripRealm(name)
            for k, exp in pairs(recentWhisperTargets) do
                if exp < now then
                    recentWhisperTargets[k] = nil
                elseif k == name or (short ~= "" and k == short) then
                    matched = true
                end
            end
            if matched then
                recentOfflineTargets[name] = now + 30
                if short ~= "" then
                    recentOfflineTargets[short] = now + 30
                end
                PurgeWhisperQueueFor(name)
            end
            return matched
        end)
    end

    driverFrame = CreateFrame("Frame")
    eventFrame = CreateFrame("Frame")
    eventFrame:RegisterEvent("CHAT_MSG_ADDON")
    eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
    eventFrame:SetScript("OnEvent", function(_, event, prefix, message, channel, sender)
        if event == "CHAT_MSG_ADDON" then
            OnAddonMessage(prefix, message, channel, sender)
        elseif event == "PLAYER_ENTERING_WORLD" then
            ScheduleDiscordZoneCheck()
        end
    end)

    if importedDiscord then
        ScheduleAfter(4 + math.random() * 4, function()
            self:RequestDiscordSync(true)
        end)
    else
        ScheduleDiscordZoneCheck()
    end

    ns:RegisterRosterListener(function()
        self:MigrateOwnName()
    end)

    local playerName = GetPlayerName()
    local myId = AeternumDB.myProfileId
    local own = AeternumDB.syncCache[myId]
    local ownChanged = false

    if playerName ~= "" then
        if type(own) ~= "table" then
            own = {
                main = playerName,
                discord = "",
                twinks = { playerName },
                updatedAt = type(time) == "function" and time() or 0,
            }
            AeternumDB.syncCache[myId] = own
            ownChanged = true
        else
            local cleanMain = SanitizeField(ns:StripRealm(own.main), nil, 48)
            if cleanMain == "" then
                cleanMain = playerName
            end
            own.main = cleanMain
            own.discord = SanitizeField(own.discord or "", MAX_DISCORD_LEN, 64)
            own.twinks = NormalizeTwinks(own.twinks, cleanMain)

            if not ContainsTwink(own.twinks, playerName) then
                table.insert(own.twinks, playerName)
                own.twinks = NormalizeTwinks(own.twinks, cleanMain)
                own.updatedAt = type(time) == "function" and time() or 0
                ownChanged = true
            elseif type(own.updatedAt) ~= "number" or own.updatedAt <= 0 then
                own.updatedAt = type(time) == "function" and time() or 0
                ownChanged = true
            end
        end
    end

    self:MigrateOwnName()

    if ownChanged then
        if ns:HasResolvedOwnName() then
            self:BroadcastOwnProfile()
            ns:NotifySyncUpdated()
        else
            ScheduleAfter(4, function()
                if not self:MigrateOwnName() then
                    self:BroadcastOwnProfile()
                    ns:NotifySyncUpdated()
                end
            end)
        end
    end

    local helloDelay = math.random(5, 12)
    ScheduleAfter(helloDelay, function()
        local localMaxTs = GetLocalMaxTimestamp()
        collectingHave = true
        helloSinceTs = localMaxTs
        bestHaveTs = localMaxTs
        bestHaveSender = nil

        EnqueueMessage(string.format("HELLO|%d|%d", PROTOCOL_VERSION, localMaxTs), "GUILD")

        local ownVersion = CleanVersion(ns:GetVersion())
        if ownVersion then
            if type(AeternumDB.addonVersions) ~= "table" or next(AeternumDB.addonVersions) == nil then
                EnqueueMessage("VREQ|" .. ownVersion, "GUILD")
            else
                EnqueueMessage("VER|" .. ownVersion, "GUILD")
            end
        end

        ScheduleAfter(2.0, function()
            collectingHave = false
            if bestHaveSender then
                EnqueueMessage(string.format("REQ|%d", helloSinceTs), "WHISPER", bestHaveSender)
                bestHaveSender = nil
            end
        end)
    end)
end
