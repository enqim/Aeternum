local _, ns = ...

-- Gilden-Chronik für Ordo Aeternum (WoW: Forever EU, Lua 5.1).
-- Erfasst relevante Gilden-Ereignisse live, dedupliziert & bündelt sie pro Tag (Ortszeit / MEZ/MESZ),
-- verteilt das 7-Tage-Fenster inkl. `archivedUntil`-Quittung per Gossip-Sync (AETERNUM1)
-- und entfernt Einträge erst nach Bestätigung durch die WoW-Bridge (Firestore-Archiv).
--
-- Wire-Format (Prefix AETERNUM1, alle Nachrichten <= 255 Bytes):
--   CHRE|1|<dedupKey>|<date>|<ts>|<upd>|<prio>|<cat>|<kind>|<part>/<total>|<payloadChunk>
--   CHDEL|<dedupKey>|<deletedAt>
--   CHWM|<archivedUntil>
--   CHHELLO|<since>|<myArchivedUntil>
--   CHHAVE|<count>|<myArchivedUntil>
--   CHREQ|<since>

ns.Chronicle = ns.Chronicle or {}
local CH = ns.Chronicle

local C = {
    SCHEMA_VERSION = 1,
    VISIBLE_DAYS = 7,
    MAX_PER_DAY = 8,
    MAX_KEEP_DAYS = 60,
    MAX_KEEP_ENTRIES = 400,
    MAX_ACTORS = 40,
    MAX_DETAILS = 30,
    MAX_TITLE_CHARS = 140,
    MAX_DETAIL_CHARS = 120,
    MAX_CHUNK_BYTES = 140,
    MAX_CHUNKS = 12,
    MAX_MSG_BYTES = 255,
    FUTURE_TOLERANCE = 300,
    HELLO_COOLDOWN = 60,
    REQ_COOLDOWN = 45,
    COLLECT_WINDOW = 8,
    SINCE_MARGIN = 120,
    MAX_RESPONDERS = 30,
    MAX_REQ_SENDERS = 2,
    MAX_REQ_ENTRIES = 60,
    MANUAL_RANKS = { ["Gildenmeister"] = true, ["Offizier"] = true },
    CLASS_MOUNTS = {
        [23214] = { name = "Streitross", class = "PALADIN", minLevel = 60 },
        [23161] = { name = "Schreckensross", class = "WARLOCK", minLevel = 60 },
    },
    KEY_CATEGORIES = {
        ["Raids"] = true,
        ["Endgame (50–60)"] = true,
    },
    PROF_LABELS = {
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
    },
    VALID_CATEGORIES = {
        RAID = true,
        EVENT = true,
        LEVEL = true,
        MOUNT = true,
        LOOT = true,
        CRAFT = true,
        KEY = true,
        GUILD = true,
    },
    VALID_KINDS = {
        RAID_FIRSTKILL = true,
        MANUAL = true,
        RAID_CLEAR = true,
        LEVEL_60 = true,
        CLASS_MOUNT = true,
        BIS_LOOT = true,
        PROF_300 = true,
        EPIC_RECIPE = true,
        KEY_GAINED = true,
        GUILD_JOIN = true,
    },
    CATEGORIES = {
        { key = "RAID",  label = "Raid",      icon = "Interface\\Icons\\INV_Misc_Head_Dragon_Black",         color = { 1.00, 0.78, 0.30 } },
        { key = "EVENT", label = "Event",     icon = "Interface\\Icons\\INV_Banner_02",                      color = { 1.00, 0.85, 0.35 } },
        { key = "LEVEL", label = "Level 60",  icon = "Interface\\Icons\\Achievement_Level_60",               color = { 0.45, 0.82, 1.00 } },
        { key = "MOUNT", label = "Mount",     icon = "Interface\\Icons\\Ability_Mount_Charger",              color = { 0.80, 0.55, 1.00 } },
        { key = "LOOT",  label = "BiS-Loot",  icon = "Interface\\Icons\\INV_Sword_04",                       color = { 0.68, 0.36, 0.96 } },
        { key = "CRAFT", label = "Handwerk",  icon = "Interface\\Icons\\Trade_BlackSmithing",                color = { 0.45, 0.90, 0.55 } },
        { key = "KEY",   label = "Schlüssel", icon = "Interface\\Icons\\INV_Misc_Key_14",                    color = { 0.95, 0.82, 0.45 } },
        { key = "GUILD", label = "Gilde",     icon = "Interface\\Icons\\INV_Misc_GroupLooking",              color = { 0.72, 0.77, 0.63 } },
    },
    CAT_BY_KEY = {},
    PRIO_COLORS = {
        [5] = { 1.00, 0.82, 0.25 },
        [4] = { 0.48, 0.78, 1.00 },
        [3] = { 0.45, 0.88, 0.52 },
        [2] = { 0.88, 0.78, 0.48 },
        [1] = { 0.60, 0.65, 0.56 },
    },
    WEEKDAYS_DE = { "Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag" },
    BASE36 = "0123456789abcdefghijklmnopqrstuvwxyz",
}

for _, def in ipairs(C.CATEGORIES) do
    C.CAT_BY_KEY[def.key] = def
end

CH.CATEGORIES = C.CATEGORIES
CH.CAT_BY_KEY = C.CAT_BY_KEY
CH.PRIO_COLORS = C.PRIO_COLORS

local S = {
    initialized = false,
    callbacks = {},
    revision = 0,
    bisLookup = nil,
    recipeLookup = nil,
    patterns = {},
    chunkBuffers = {},
    syncCollecting = false,
    syncResponders = {},
    helloSeen = {},
    reqServed = {},
    overflowSeen = {},
    lastLogQuery = 0,
    evFrame = nil,
}

-- ---------------------------------------------------------------------------
-- Allgemeine Hilfsfunktionen

local function Now()
    if type(time) == "function" then
        return time()
    end
    return 0
end

local function DateLocal(ts)
    if type(date) == "function" then
        return date("%Y-%m-%d", ts or Now())
    end
    return "1970-01-01"
end

local function TimeLocal(ts)
    if type(date) == "function" then
        return date("%H:%M", ts or Now())
    end
    return "00:00"
end

local function ToBase36(n)
    n = math.floor(tonumber(n) or 0)
    if n <= 0 then
        return "0"
    end
    local out = ""
    while n > 0 do
        local d = n % 36
        out = C.BASE36:sub(d + 1, d + 1) .. out
        n = math.floor(n / 36)
    end
    return out
end

local function RandId(ts)
    local s = ToBase36(ts or Now())
    for _ = 1, 3 do
        local idx = math.random(1, 36)
        s = s .. C.BASE36:sub(idx, idx)
    end
    return s
end

local function Slug(str)
    str = tostring(str or ""):lower()
    str = str:gsub("[^a-z0-9]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    if str == "" then
        str = "unknown"
    end
    return str:sub(1, 24)
end

local function TrimUTF8(str, maxChars)
    if type(str) ~= "string" then
        return ""
    end
    str = str:gsub("[%c]", " "):gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
    if maxChars and ns.TruncateUTF8 then
        return ns:TruncateUTF8(str, maxChars)
    end
    if maxChars and #str > maxChars then
        return str:sub(1, maxChars)
    end
    return str
end

local function Escape(str)
    str = tostring(str or ""):gsub("[%c]", " ")
    str = str:gsub("%%", "%%25")
    str = str:gsub("|", "%%7C")
    str = str:gsub("~", "%%7E")
    str = str:gsub(";", "%%3B")
    str = str:gsub("=", "%%3D")
    return str
end

local function Unescape(str)
    str = tostring(str or "")
    str = str:gsub("%%3D", "=")
    str = str:gsub("%%3B", ";")
    str = str:gsub("%%7E", "~")
    str = str:gsub("%%7C", "|")
    str = str:gsub("%%25", "%%")
    return str
end

local function Split(str, sep)
    local out = {}
    if type(str) ~= "string" or str == "" then
        return out
    end
    local start = 1
    while true do
        local idx = str:find(sep, start, true)
        if not idx then
            out[#out + 1] = str:sub(start)
            break
        end
        out[#out + 1] = str:sub(start, idx - 1)
        start = idx + #sep
    end
    return out
end

local function GlobalPattern(globalStr, fallback)
    local src = (type(globalStr) == "string" and globalStr ~= "") and globalStr or fallback
    if type(src) ~= "string" or src == "" then
        return nil
    end
    local pat = src:gsub("%%(%d+)%$s", "\1"):gsub("%%s", "\1"):gsub("%%(%d+)%$d", "\2"):gsub("%%d", "\2")
    pat = pat:gsub("[%^%$%(%)%.%[%]%*%+%-%?%%]", "%%%0")
    pat = pat:gsub("\1", "(.+)"):gsub("\2", "(%%d+)")
    return "^" .. pat .. "$"
end

local function OwnName()
    if ns and type(ns.GetOwnName) == "function" then
        return ns:StripRealm(ns:GetOwnName() or "")
    end
    return ""
end

local function HasResolvedOwnName()
    return ns and type(ns.HasResolvedOwnName) == "function" and ns:HasResolvedOwnName() == true
end

local function CleanupShortNameBucket(tbl, fullName)
    if type(tbl) ~= "table" or type(fullName) ~= "string" then
        return
    end
    local first = fullName:match("^%S+")
    if first and first ~= "" and first ~= fullName and tbl[first] ~= nil then
        tbl[first] = nil
    end
end

local function IsOwnGuildMember()
    if type(GetGuildInfo) ~= "function" then
        return false
    end
    local ok, guildName = pcall(GetGuildInfo, "player")
    return ok and guildName == ns.GUILD_NAME
end

local function ResolveClass(name)
    if type(name) ~= "string" or name == "" then
        return ""
    end
    local roster = ns and type(ns.GetRoster) == "function" and ns:GetRoster(30) or nil
    if roster and roster.class and roster.class[name] then
        return roster.class[name]
    end
    if name == OwnName() and type(UnitClass) == "function" then
        local _, tok = UnitClass("player")
        if type(tok) == "string" then
            return tok
        end
    end
    return ""
end

local function ClassHex(classToken)
    local r, g, b = 0.90, 0.92, 0.86
    if classToken and classToken ~= "" and ns and type(ns.GetClassColor) == "function" then
        r, g, b = ns:GetClassColor(classToken, nil, r, g, b)
    end
    return string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

local function ColoredActor(actor)
    if type(actor) ~= "table" or type(actor.name) ~= "string" or actor.name == "" then
        return "?"
    end
    local cls = actor.class
    if not cls or cls == "" then
        cls = ResolveClass(actor.name)
    end
    if cls and cls ~= "" then
        return ClassHex(cls) .. actor.name .. "|r"
    end
    return actor.name
end

local function IsGuildRankAllowed(name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    if type(ns.TestLeaders) == "table" and ns.TestLeaders[name] then
        return true
    end
    local roster = ns and type(ns.GetRoster) == "function" and ns:GetRoster(30) or nil
    if not roster or not roster.loaded then
        return false
    end
    local idx = roster.rankIndex and roster.rankIndex[name]
    local rank = roster.rank and roster.rank[name]
    return idx == 0 or (rank ~= nil and C.MANUAL_RANKS[rank] == true)
end

local function IsGuildMaster(name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    if type(ns.TestLeaders) == "table" and ns.TestLeaders[name] then
        return true
    end
    local roster = ns and type(ns.GetRoster) == "function" and ns:GetRoster(30) or nil
    if not roster or not roster.loaded then
        return false
    end
    local idx = roster.rankIndex and roster.rankIndex[name]
    local rank = roster.rank and roster.rank[name]
    return idx == 0 or rank == "Gildenmeister"
end

local function GetDB()
    if type(AeternumDB) ~= "table" then
        return nil
    end
    if type(AeternumDB.chronicle) ~= "table" then
        AeternumDB.chronicle = {
            schemaVersion = C.SCHEMA_VERSION,
            archivedUntil = 0,
            lastSync = 0,
            entries = {},
            deleted = {},
        }
    end
    local db = AeternumDB.chronicle
    db.schemaVersion = C.SCHEMA_VERSION
    if type(db.archivedUntil) ~= "number" or db.archivedUntil < 0 then
        db.archivedUntil = 0
    end
    if type(db.lastSync) ~= "number" or db.lastSync < 0 then
        db.lastSync = 0
    end
    if type(db.entries) ~= "table" then
        db.entries = {}
    end
    if type(db.deleted) ~= "table" then
        db.deleted = {}
    end
    return db
end

local function GetState()
    if type(AeternumDB) ~= "table" then
        return nil
    end
    if type(AeternumDB.chronicleState) ~= "table" then
        AeternumDB.chronicleState = {}
    end
    local st = AeternumDB.chronicleState
    if type(st.knownBosses) ~= "table" then
        st.knownBosses = {}
    end
    if type(st.ownMounts) ~= "table" then
        st.ownMounts = {}
    end
    if type(st.ownProf300) ~= "table" then
        st.ownProf300 = {}
    end
    if type(st.ownKeys) ~= "table" then
        st.ownKeys = {}
    end
    if type(st.rosterLevels) ~= "table" then
        st.rosterLevels = {}
    end
    if type(st.overflowSeen) ~= "table" then
        st.overflowSeen = {}
    end
    return st
end

local function GetOverflowSeen()
    local st = GetState()
    if st and type(st.overflowSeen) == "table" then
        return st.overflowSeen
    end
    return S.overflowSeen
end

local function NotifyListeners()
    S.revision = S.revision + 1
    for _, fn in ipairs(S.callbacks) do
        pcall(fn)
    end
end

-- ---------------------------------------------------------------------------
-- Tageslimit (max. 8/Tag nach Prio 5→1) & Watermark-Pruning

local function EnforceDayLimit(dateStr)
    local db = GetDB()
    if not db or type(dateStr) ~= "string" then
        return false
    end
    local list = {}
    for key, entry in pairs(db.entries) do
        if type(entry) == "table" and entry.date == dateStr then
            list[#list + 1] = { key = key, entry = entry }
        end
    end
    if #list <= C.MAX_PER_DAY then
        return false
    end
    table.sort(list, function(a, b)
        local pa, pb = tonumber(a.entry.priority) or 1, tonumber(b.entry.priority) or 1
        if pa ~= pb then
            return pa > pb
        end
        local ta, tb = tonumber(a.entry.timestamp) or 0, tonumber(b.entry.timestamp) or 0
        if ta ~= tb then
            return ta > tb
        end
        return a.key < b.key
    end)
    local removed = false
    for i = C.MAX_PER_DAY + 1, #list do
        db.entries[list[i].key] = nil
        removed = true
    end
    return removed
end

local function Prune()
    local db = GetDB()
    if not db then
        return false
    end
    local now = Now()
    local cutoff7 = now - C.VISIBLE_DAYS * 86400
    local cutoff60 = now - C.MAX_KEEP_DAYS * 86400
    local watermark = tonumber(db.archivedUntil) or 0
    local removed = false

    local remaining = {}
    for key, entry in pairs(db.entries) do
        if type(entry) ~= "table" or type(entry.timestamp) ~= "number" or type(entry.date) ~= "string" then
            db.entries[key] = nil
            removed = true
        else
            local ts = entry.timestamp
            local dropConfirmed = (ts < cutoff7 and watermark > 0 and ts <= watermark)
            local dropSafety = (ts < cutoff60)
            if dropConfirmed or dropSafety then
                db.entries[key] = nil
                removed = true
            else
                remaining[#remaining + 1] = { key = key, entry = entry, old = (ts < cutoff7) }
            end
        end
    end

    -- Notbremse: max. 400 Einträge insgesamt
    if #remaining > C.MAX_KEEP_ENTRIES then
        table.sort(remaining, function(a, b)
            if a.old ~= b.old then
                return a.old -- älter als 7 Tage zuerst entfernen
            end
            local pa, pb = tonumber(a.entry.priority) or 1, tonumber(b.entry.priority) or 1
            if pa ~= pb then
                return pa < pb
            end
            local ta, tb = tonumber(a.entry.timestamp) or 0, tonumber(b.entry.timestamp) or 0
            return ta < tb
        end)
        local dropCount = #remaining - C.MAX_KEEP_ENTRIES
        for i = 1, dropCount do
            db.entries[remaining[i].key] = nil
            removed = true
        end
    end

    -- Alte Tombstones (älter als 60 Tage) aufräumen
    if type(db.deleted) == "table" then
        for key, delTs in pairs(db.deleted) do
            if type(delTs) ~= "number" or delTs < cutoff60 then
                db.deleted[key] = nil
                removed = true
            end
        end
    end
    -- Veraltete Overflow-Buckets (Eintrag nicht mehr vorhanden) entfernen
    local ov = GetOverflowSeen()
    if type(ov) == "table" then
        for key in pairs(ov) do
            if not db.entries[key] then
                ov[key] = nil
            end
        end
    end
    return removed
end

-- ---------------------------------------------------------------------------
-- Set-Union Merge für Sammel- & Einzel-Ereignisse

local function MergeActors(dst, src, overflowKey)
    local seen = {}
    for _, a in ipairs(dst) do
        if type(a) == "table" and type(a.name) == "string" and a.name ~= "" then
            seen[a.name] = a
        end
    end
    local changed = false
    local overflow = 0
    for _, a in ipairs(src or {}) do
        if type(a) == "table" and type(a.name) == "string" and a.name ~= "" then
            local cls = type(a.class) == "string" and a.class or ""
            local existing = seen[a.name]
            if existing then
                if (not existing.class or existing.class == "") and cls ~= "" then
                    existing.class = cls
                    changed = true
                end
            elseif #dst < C.MAX_ACTORS then
                local copy = { name = a.name, class = cls ~= "" and cls or ResolveClass(a.name) }
                dst[#dst + 1] = copy
                seen[a.name] = copy
                changed = true
            elseif overflowKey then
                local ovStore = GetOverflowSeen()
                local bucket = ovStore[overflowKey]
                if not bucket then
                    bucket = {}
                    ovStore[overflowKey] = bucket
                end
                if not bucket[a.name] then
                    bucket[a.name] = true
                    overflow = overflow + 1
                end
            end
        end
    end
    return changed, overflow
end

local function MergeDetails(dst, src)
    local seen = {}
    for _, d in ipairs(dst) do
        if type(d) == "string" and d ~= "" then
            seen[d] = true
        end
    end
    local changed = false
    for _, raw in ipairs(src or {}) do
        local d = TrimUTF8(raw, C.MAX_DETAIL_CHARS)
        if d ~= "" and not seen[d] and #dst < C.MAX_DETAILS then
            dst[#dst + 1] = d
            seen[d] = true
            changed = true
        end
    end
    return changed
end

local function MergeEntry(incoming, fromSync)
    local db = GetDB()
    if not db or type(incoming) ~= "table" then
        return false, nil
    end
    local key = tostring(incoming.dedupKey or "")
    if key == "" or #key > 80 or key:find("[%c|]") then
        return false, nil
    end
    local ts = math.floor(tonumber(incoming.timestamp) or 0)
    local now = Now()
    if ts <= 0 or (fromSync and ts > now + C.FUTURE_TOLERANCE) then
        return false, nil
    end
    local dStr = incoming.date
    if type(dStr) ~= "string" or not dStr:match("^%d%d%d%d%-%d%d%-%d%d$") then
        dStr = DateLocal(ts)
    end
    local prio = math.floor(tonumber(incoming.priority) or 1)
    if prio < 1 then prio = 1 elseif prio > 5 then prio = 5 end
    local cat = incoming.category
    local kind = incoming.kind
    if not C.VALID_CATEGORIES[cat] or not C.VALID_KINDS[kind] then
        return false, nil
    end
    local upd = math.floor(tonumber(incoming.updatedAt) or ts)
    if fromSync and upd > now + C.FUTURE_TOLERANCE then
        upd = now
    end
    -- Gelöschte Einträge (Tombstone) nicht durch ältere Sync-Daten wiederherstellen
    if type(db.deleted) == "table" and db.deleted[key] and (tonumber(db.deleted[key]) or 0) >= upd then
        return false, nil
    end
    local title = TrimUTF8(incoming.title or "", C.MAX_TITLE_CHARS)
    local customText = (type(incoming.customText) == "string" and incoming.customText ~= "")
        and TrimUTF8(incoming.customText, C.MAX_TITLE_CHARS) or nil

    local incCount = math.floor(tonumber(incoming.actorCount) or 0)
    local existing = db.entries[key]
    local changed = false
    if not existing then
        local entry = {
            dedupKey = key,
            date = dStr,
            timestamp = ts,
            updatedAt = upd,
            priority = prio,
            category = cat,
            kind = kind,
            title = title,
            customText = customText,
            actors = {},
            details = {},
        }
        local _, overflow = MergeActors(entry.actors, incoming.actors, not fromSync and key or nil)
        local totalCount = math.max(#entry.actors + overflow, incCount)
        entry.actorCount = (totalCount > #entry.actors) and totalCount or nil
        MergeDetails(entry.details, incoming.details)
        db.entries[key] = entry
        existing = entry
        changed = true
    else
        local actorsChanged, overflow = MergeActors(existing.actors, incoming.actors, not fromSync and key or nil)
        if actorsChanged then
            changed = true
        end
        local prevCount = math.max(#existing.actors, math.floor(tonumber(existing.actorCount) or 0))
        local newCount = math.max(prevCount + (not fromSync and overflow or 0), incCount, #existing.actors)
        local storedCount = tonumber(existing.actorCount) or #existing.actors
        if newCount > storedCount then
            existing.actorCount = (newCount > #existing.actors) and newCount or nil
            changed = true
        elseif existing.actorCount and existing.actorCount <= #existing.actors then
            existing.actorCount = nil
        end
        if MergeDetails(existing.details, incoming.details) then
            changed = true
        end
        if prio > (tonumber(existing.priority) or 1) then
            existing.priority = prio
            changed = true
        end
        if ts > (tonumber(existing.timestamp) or 0) then
            existing.timestamp = ts
            changed = true
        end
        if title ~= "" and upd >= (tonumber(existing.updatedAt) or 0) and title ~= existing.title then
            existing.title = title
            changed = true
        end
        if customText and upd >= (tonumber(existing.updatedAt) or 0) and customText ~= existing.customText then
            existing.customText = customText
            changed = true
        end
        if upd > (tonumber(existing.updatedAt) or 0) then
            existing.updatedAt = upd
        end
    end

    if changed then
        EnforceDayLimit(existing.date)
        Prune()
        NotifyListeners()
    end
    local kept = db.entries[key]
    return changed and kept ~= nil, kept
end

-- ---------------------------------------------------------------------------
-- Gossip-Sync (CHRE / CHWM / CHHELLO / CHHAVE / CHREQ über ns.Sync)

local function SerializePayload(entry)
    local actorParts = {}
    for _, a in ipairs(entry.actors or {}) do
        if type(a) == "table" and type(a.name) == "string" and a.name ~= "" then
            actorParts[#actorParts + 1] = Escape(a.name) .. "=" .. Escape(a.class or "")
        end
    end
    local detailParts = {}
    for _, d in ipairs(entry.details or {}) do
        if type(d) == "string" and d ~= "" then
            detailParts[#detailParts + 1] = Escape(d)
        end
    end
    local base = Escape(entry.title or "") .. "|" .. table.concat(actorParts, ";") .. "|" .. table.concat(detailParts, "~") .. "|" .. Escape(entry.customText or "")
    local actorCount = math.floor(tonumber(entry.actorCount) or 0)
    if actorCount > #(entry.actors or {}) then
        return base .. "|" .. tostring(actorCount)
    end
    return base
end

local function DeserializePayload(payload)
    local parts = Split(payload, "|")
    local title = Unescape(parts[1] or "")
    local actors = {}
    if parts[2] and parts[2] ~= "" then
        for _, item in ipairs(Split(parts[2], ";")) do
            local eq = item:find("=", 1, true)
            if eq then
                local nm = Unescape(item:sub(1, eq - 1))
                local cls = Unescape(item:sub(eq + 1))
                if nm ~= "" then
                    actors[#actors + 1] = { name = nm, class = cls }
                end
            end
        end
    end
    local details = {}
    if parts[3] and parts[3] ~= "" then
        for _, item in ipairs(Split(parts[3], "~")) do
            local d = Unescape(item)
            if d ~= "" then
                details[#details + 1] = d
            end
        end
    end
    local customText = (parts[4] and parts[4] ~= "") and Unescape(parts[4]) or nil
    local actorCount = tonumber(parts[5])
    return title, actors, details, customText, actorCount
end

local function SendEntry(entry, channel, target)
    if not ns.Sync or not entry or not IsOwnGuildMember() then
        return
    end
    local payload = SerializePayload(entry)
    local headerBase = table.concat({
        "CHRE", "1",
        entry.dedupKey,
        entry.date,
        tostring(math.floor(entry.timestamp or 0)),
        tostring(math.floor(entry.updatedAt or 0)),
        tostring(math.floor(entry.priority or 1)),
        entry.category,
        entry.kind,
    }, "|")
    -- Prefix "AETERNUM1" + "\t" / overhead reserve -> chunk budget dynamically clamped
    local maxChunk = math.max(30, math.min(C.MAX_CHUNK_BYTES, C.MAX_MSG_BYTES - #headerBase - 16))
    local chunks = {}
    if payload == "" then
        chunks[1] = ""
    else
        local pos = 1
        local len = #payload
        while pos <= len and #chunks < C.MAX_CHUNKS do
            local endPos = math.min(len, pos + maxChunk - 1)
            -- UTF-8 Multibyte nicht abschneiden
            while endPos > pos and endPos < len do
                local nextByte = string.byte(payload, endPos + 1)
                if not nextByte or nextByte < 0x80 or nextByte >= 0xC0 then
                    break
                end
                endPos = endPos - 1
            end
            chunks[#chunks + 1] = payload:sub(pos, endPos)
            pos = endPos + 1
        end
    end
    local total = #chunks
    for idx, chunk in ipairs(chunks) do
        local msg = headerBase .. "|" .. idx .. "/" .. total .. "|" .. chunk
        if #msg <= C.MAX_MSG_BYTES then
            ns.Sync:Enqueue(msg, channel or "GUILD", target)
        end
    end
end

local function BroadcastWatermark(wm)
    if not ns.Sync or not IsOwnGuildMember() then
        return
    end
    wm = math.floor(tonumber(wm) or 0)
    if wm > 0 then
        ns.Sync:Enqueue("CHWM|" .. wm, "GUILD")
    end
end

local function ApplyWatermark(wm)
    local db = GetDB()
    wm = math.floor(tonumber(wm) or 0)
    if not db or wm <= 0 or wm > Now() + C.FUTURE_TOLERANCE then
        return false
    end
    if wm > (tonumber(db.archivedUntil) or 0) then
        db.archivedUntil = wm
        Prune()
        NotifyListeners()
        return true
    end
    return false
end

local function RecordLocal(entry, skipBroadcast)
    local changed, stored = MergeEntry(entry, false)
    if changed and stored and not skipBroadcast then
        SendEntry(stored, "GUILD")
    end
    return changed, stored
end

local function ActiveEntriesSince(since, limit)
    local db = GetDB()
    local cutoff7 = Now() - C.VISIBLE_DAYS * 86400
    local minTs = math.max(since or 0, cutoff7)
    local list = {}
    if db then
        for _, entry in pairs(db.entries) do
            if type(entry) == "table" and (tonumber(entry.timestamp) or 0) >= cutoff7
                and (tonumber(entry.updatedAt) or 0) > minTs then
                list[#list + 1] = entry
            end
        end
    end
    table.sort(list, function(a, b)
        return (tonumber(a.updatedAt) or 0) > (tonumber(b.updatedAt) or 0)
    end)
    if limit then
        while #list > limit do
            list[#list] = nil
        end
    end
    return list
end

local function ApplyDelete(dedupKey, deletedAt)
    local db = GetDB()
    deletedAt = math.floor(tonumber(deletedAt) or 0)
    if not db or type(dedupKey) ~= "string" or dedupKey == "" or deletedAt <= 0 or deletedAt > Now() + C.FUTURE_TOLERANCE then
        return false
    end
    local prevDel = tonumber(db.deleted[dedupKey]) or 0
    if deletedAt > prevDel then
        db.deleted[dedupKey] = deletedAt
    end
    local existing = db.entries[dedupKey]
    if existing and (tonumber(existing.updatedAt) or 0) <= db.deleted[dedupKey] then
        db.entries[dedupKey] = nil
        NotifyListeners()
        return true
    end
    return deletedAt > prevDel
end

local function BroadcastDelete(dedupKey, deletedAt, channel, target)
    if not ns.Sync or not IsOwnGuildMember() or type(dedupKey) ~= "string" or dedupKey == "" then
        return
    end
    deletedAt = math.floor(tonumber(deletedAt) or 0)
    if deletedAt <= 0 then
        return
    end
    local msg = "CHDEL|" .. dedupKey .. "|" .. tostring(deletedAt)
    if #msg <= C.MAX_MSG_BYTES then
        ns.Sync:Enqueue(msg, channel or "GUILD", target)
    end
end

local function HandleDelete(parts, channel, shortSender)
    local dedupKey = parts[2]
    local deletedAt = tonumber(parts[3])
    if not dedupKey or not deletedAt then
        return
    end
    if channel == "GUILD" then
        local sender = (ns.ResolveGuildMemberName and ns:ResolveGuildMemberName(shortSender)) or shortSender
        if not IsGuildMaster(sender) then
            return
        end
    end
    ApplyDelete(dedupKey, deletedAt)
end

local function HandleEntry(parts, channel, shortSender)
    if parts[2] ~= "1" then
        return
    end
    local dedupKey = parts[3]
    local dateStr = parts[4]
    local ts = tonumber(parts[5])
    local upd = tonumber(parts[6])
    local prio = tonumber(parts[7])
    local cat = parts[8]
    local kind = parts[9]
    local partStr, totalStr = tostring(parts[10] or ""):match("^(%d+)/(%d+)$")
    local partIdx, totalParts = tonumber(partStr), tonumber(totalStr)
    if not dedupKey or not dateStr or not ts or not upd or not prio or not cat or not kind
        or not partIdx or not totalParts or totalParts < 1 or totalParts > C.MAX_CHUNKS
        or partIdx < 1 or partIdx > totalParts then
        return
    end
    local sender = (ns.ResolveGuildMemberName and ns:ResolveGuildMemberName(shortSender)) or shortSender
    -- Manuelle Einträge nur von GM/Offizier akzeptieren (auf GUILD-Kanal Sender prüfen)
    if kind == "MANUAL" and channel == "GUILD" then
        if not IsGuildRankAllowed(sender) then
            return
        end
    end
    local function Commit(rawPayload)
        local title, actors, details, customText, actorCount = DeserializePayload(rawPayload)
        if channel == "GUILD" then
            local db = GetDB()
            local existing = db and db.entries[dedupKey] or nil
            if customText and customText ~= "" and not IsGuildMaster(sender) then
                customText = nil
            end
            if existing and kind == "MANUAL" and title ~= existing.title and not IsGuildMaster(sender) then
                return
            end
        end
        MergeEntry({
            dedupKey = dedupKey,
            date = dateStr,
            timestamp = ts,
            updatedAt = upd,
            priority = prio,
            category = cat,
            kind = kind,
            title = title,
            customText = customText,
            actors = actors,
            actorCount = actorCount,
            details = details,
        }, true)
    end
    local chunk = table.concat(parts, "|", 11)
    local bufKey = tostring(shortSender or "?") .. "\001" .. dedupKey .. "\001" .. tostring(math.floor(upd))
    if totalParts == 1 then
        Commit(chunk)
        return
    end
    local buf = S.chunkBuffers[bufKey]
    if not buf or buf.total ~= totalParts then
        buf = { total = totalParts, got = 0, chunks = {}, createdAt = Now() }
        S.chunkBuffers[bufKey] = buf
    end
    if buf.chunks[partIdx] == nil then
        buf.chunks[partIdx] = chunk
        buf.got = buf.got + 1
    end
    if buf.got >= totalParts then
        S.chunkBuffers[bufKey] = nil
        Commit(table.concat(buf.chunks))
    end
end

local function HandleWatermark(parts)
    local wm = tonumber(parts[2])
    if wm then
        ApplyWatermark(wm)
    end
end

local function HandleHello(parts, _, _, sender)
    local since = tonumber(parts[2])
    local remoteWm = tonumber(parts[3]) or 0
    if not since or not sender or not ns.Sync then
        return
    end
    if remoteWm > 0 then
        ApplyWatermark(remoteWm)
    end
    local now = Now()
    if now - (S.helloSeen[sender] or -C.HELLO_COOLDOWN) < C.HELLO_COOLDOWN then
        return
    end
    S.helloSeen[sender] = now
    local count = #ActiveEntriesSince(since)
    local db = GetDB()
    local myWm = db and math.floor(tonumber(db.archivedUntil) or 0) or 0
    ns.Sync:After(math.random(1, 6), function()
        ns.Sync:Enqueue("CHHAVE|" .. count .. "|" .. myWm, "WHISPER", sender)
    end)
end

local function HandleHave(parts, _, _, sender)
    local remoteWm = tonumber(parts[3]) or 0
    if remoteWm > 0 then
        ApplyWatermark(remoteWm)
    end
    if not S.syncCollecting or not sender or S.syncResponders[sender] ~= nil then
        return
    end
    local count = tonumber(parts[2])
    if not count or count < 0 then
        return
    end
    local known = 0
    for _ in pairs(S.syncResponders) do
        known = known + 1
    end
    if known < C.MAX_RESPONDERS then
        S.syncResponders[sender] = math.floor(count)
    end
end

local function HandleReq(parts, _, _, sender)
    local since = tonumber(parts[2])
    if not since or not sender or not ns.Sync then
        return
    end
    local now = Now()
    if now - (S.reqServed[sender] or -C.REQ_COOLDOWN) < C.REQ_COOLDOWN then
        return
    end
    S.reqServed[sender] = now
    local db = GetDB()
    local myWm = db and math.floor(tonumber(db.archivedUntil) or 0) or 0
    if myWm > 0 then
        ns.Sync:Enqueue("CHWM|" .. myWm, "WHISPER", sender)
    end
    for _, entry in ipairs(ActiveEntriesSince(since, C.MAX_REQ_ENTRIES)) do
        SendEntry(entry, "WHISPER", sender)
    end
    -- Aktuelle Tombstones (Löschungen der letzten 7 Tage) ebenfalls nachliefern
    if db and type(db.deleted) == "table" then
        local cutoff7 = Now() - C.VISIBLE_DAYS * 86400
        local sent = 0
        for key, delTs in pairs(db.deleted) do
            if type(delTs) == "number" and delTs >= cutoff7 then
                BroadcastDelete(key, delTs, "WHISPER", sender)
                sent = sent + 1
                if sent >= 30 then
                    break
                end
            end
        end
    end
end

local function BeginCatchup()
    if not ns.Sync or not IsOwnGuildMember() then
        return
    end
    local db = GetDB()
    if not db then
        return
    end
    local started = Now()
    local cutoff7 = started - C.VISIBLE_DAYS * 86400
    local since = cutoff7
    local myWm = math.floor(tonumber(db.archivedUntil) or 0)
    S.syncCollecting = true
    S.syncResponders = {}
    ns.Sync:Enqueue("CHHELLO|" .. math.floor(since) .. "|" .. myWm, "GUILD")
    ns.Sync:After(C.COLLECT_WINDOW, function()
        S.syncCollecting = false
        local list = {}
        for sender, count in pairs(S.syncResponders) do
            if count > 0 then
                list[#list + 1] = { sender = sender, count = count }
            end
        end
        table.sort(list, function(a, b)
            if a.count ~= b.count then
                return a.count > b.count
            end
            return a.sender < b.sender
        end)
        for i = 1, math.min(C.MAX_REQ_SENDERS, #list) do
            ns.Sync:Enqueue("CHREQ|" .. math.floor(since), "WHISPER", list[i].sender)
        end
        if #list > 0 then
            db.lastSync = started
        end
    end)
end

local function ImportChronicleMeta()
    if type(ns.ChronicleMeta) ~= "table" then
        return false
    end
    local wm = math.floor(tonumber(ns.ChronicleMeta.archivedUntil) or 0)
    if wm <= 0 then
        return false
    end
    if ApplyWatermark(wm) then
        if ns.Sync and type(ns.Sync.After) == "function" then
            ns.Sync:After(math.random(12, 20), function()
                BroadcastWatermark(wm)
            end)
        end
        return true
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Baselines & Lookup-Tabellen (Firstkills, T1-BiS #1, Epische Rezepte)

local function SeedBossBaseline()
    local st = GetState()
    if not st or st.bossSeeded then
        return
    end
    local blizz = ns.BlizzData
    if type(blizz) ~= "table" or type(blizz.raids) ~= "table" then
        return
    end
    local nameToId = {}
    local encs = ns.NPCs and ns.NPCs.encounters or {}
    for id, e in pairs(encs) do
        if type(e) == "table" and e.kind == "raid" then
            if type(e.name) == "string" and e.name ~= "" then
                nameToId[e.name:lower()] = id
            end
            if type(e.nameDE) == "string" and e.nameDE ~= "" then
                nameToId[e.nameDE:lower()] = id
            end
        end
    end
    for _, raid in ipairs(blizz.raids) do
        if type(raid) == "table" and type(raid.bosses) == "table" then
            for _, boss in ipairs(raid.bosses) do
                if type(boss) == "table" then
                    local killed = false
                    for _, pl in ipairs(boss.players or {}) do
                        if type(pl) == "table" and (tonumber(pl.kills) or 0) > 0 then
                            killed = true
                            break
                        end
                    end
                    if killed and type(boss.name) == "string" and boss.name ~= "" then
                        local low = boss.name:lower()
                        st.knownBosses["n:" .. low] = true
                        local eid = nameToId[low]
                        if eid then
                            st.knownBosses["id:" .. tostring(eid)] = true
                        end
                    end
                end
            end
        end
    end
    st.bossSeeded = true
end

local function BuildBiSLookup()
    if S.bisLookup then
        return S.bisLookup
    end
    local map = {}
    local itemsMeta = ns.BiSGearItems or {}
    if type(ns.BiSGear) == "table" then
        for _, classTbl in pairs(ns.BiSGear) do
            if type(classTbl) == "table" then
                for _, specTbl in pairs(classTbl) do
                    local p1 = type(specTbl) == "table" and specTbl.p1 or nil
                    if type(p1) == "table" then
                        for _, slotList in pairs(p1) do
                            -- Nur Phase 1 (T1) BiS #1 (Index 1)
                            local first = type(slotList) == "table" and slotList[1] or nil
                            local id = first and tonumber(first.id) or nil
                            if id and not map[id] then
                                local meta = itemsMeta[id]
                                map[id] = {
                                    name = (meta and meta.nameDE) or ("Item #" .. tostring(id)),
                                    qual = (meta and tonumber(meta.qual)) or 4,
                                }
                            end
                        end
                    end
                end
            end
        end
    end
    S.bisLookup = map
    return map
end

local function BuildRecipeLookup()
    if S.recipeLookup then
        return S.recipeLookup
    end
    local map = {}
    if type(ns.Recipes) == "table" then
        for _, profTbl in pairs(ns.Recipes) do
            if type(profTbl) == "table" then
                for _, rec in pairs(profTbl) do
                    if type(rec) == "table" then
                        local qual = tonumber(rec.qual) or 0
                        for _, nm in ipairs({ rec.nameDE, rec.nameEN }) do
                            if type(nm) == "string" and nm ~= "" then
                                map[nm:lower()] = { name = rec.nameDE or nm, qual = qual, formula = tonumber(rec.formula) }
                            end
                        end
                    end
                end
            end
        end
    end
    S.recipeLookup = map
    return map
end

local function GetItemQualitySafe(idOrName)
    if C_Item and type(C_Item.GetItemInfo) == "function" then
        local ok, name, _, qual = pcall(C_Item.GetItemInfo, idOrName)
        if ok and type(qual) == "number" then
            return qual, name
        end
    end
    if type(GetItemInfo) == "function" then
        local ok, name, _, qual = pcall(GetItemInfo, idOrName)
        if ok and type(qual) == "number" then
            return qual, name
        end
    end
    return nil, nil
end

local function IsSpellKnownSafe(spellId)
    if type(IsSpellKnown) == "function" then
        local ok, res = pcall(IsSpellKnown, spellId)
        if ok and res then
            return true
        end
    end
    if type(IsPlayerSpell) == "function" then
        local ok, res = pcall(IsPlayerSpell, spellId)
        if ok and res then
            return true
        end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Öffentliche Event-Hooks (von Scoreboard, Keys, Professions, Core)

-- Prio 5 Firstkill + Prio 4 Raid-Clear
function CH:OnRaidBossKill(encounterID, encInfo, guildNames)
    if not IsOwnGuildMember() then
        return
    end
    local st = GetState()
    if not st then
        return
    end
    SeedBossBaseline()
    local ts = Now()
    local dStr = DateLocal(ts)
    local bossName = (type(encInfo) == "table" and (encInfo.nameDE or encInfo.name)) or ("Boss #" .. tostring(encounterID or "?"))
    local instName = (type(encInfo) == "table" and encInfo.instance) or "Raid"
    local idKey = encounterID and ("id:" .. tostring(encounterID)) or nil
    local nameKey = "n:" .. bossName:lower()

    local actors = {}
    for _, nm in ipairs(guildNames or {}) do
        if type(nm) == "string" and nm ~= "" then
            actors[#actors + 1] = { name = nm, class = ResolveClass(nm) }
        end
    end

    local isKnown = (idKey and st.knownBosses[idKey]) or st.knownBosses[nameKey]
    if not isKnown then
        if idKey then st.knownBosses[idKey] = true end
        st.knownBosses[nameKey] = true
        RecordLocal({
            dedupKey = dStr .. ":RAID:FK:" .. (encounterID and tostring(encounterID) or Slug(bossName)),
            date = dStr,
            timestamp = ts,
            updatedAt = ts,
            priority = 5,
            category = "RAID",
            kind = "RAID_FIRSTKILL",
            title = bossName .. " (" .. instName .. ")",
            actors = actors,
            details = { bossName, instName },
        })
    end

    RecordLocal({
        dedupKey = dStr .. ":RAID:" .. Slug(instName),
        date = dStr,
        timestamp = ts,
        updatedAt = ts,
        priority = 4,
        category = "RAID",
        kind = "RAID_CLEAR",
        title = instName,
        actors = actors,
        details = { bossName },
    })
end

-- Prio 5 Manueller Eintrag (GM/Offizier)
function CH:CanAddManual()
    return IsGuildRankAllowed(OwnName())
end

function CH:AddManualEvent(rawText)
    local own = OwnName()
    if not IsGuildRankAllowed(own) then
        return false, "Nur Gildenmeister und Offiziere dürfen manuelle Einträge erstellen."
    end
    local text = TrimUTF8(rawText, C.MAX_TITLE_CHARS)
    if text == "" then
        return false, "Bitte einen kurzen Text eingeben."
    end
    local ts = Now()
    local dStr = DateLocal(ts)
    local ok = RecordLocal({
        dedupKey = dStr .. ":EVENT:" .. RandId(ts),
        date = dStr,
        timestamp = ts,
        updatedAt = ts,
        priority = 5,
        category = "EVENT",
        kind = "MANUAL",
        title = text,
        actors = { { name = own, class = ResolveClass(own) } },
        details = {},
    })
    return ok, ok and text or "Eintrag konnte nicht gespeichert werden."
end

-- Bearbeiten & Löschen (ausschließlich Gildenmeister)
function CH:CanEditOrDelete()
    return IsGuildMaster(OwnName())
end

function CH:GetEditableText(entry)
    if type(entry) ~= "table" then
        return ""
    end
    if type(entry.customText) == "string" and entry.customText ~= "" then
        return entry.customText
    end
    if entry.kind == "MANUAL" then
        return entry.title or ""
    end
    local formatted = CH:FormatEntry(entry)
    return (formatted:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

function CH:EditEntry(dedupKey, rawText)
    if not IsGuildMaster(OwnName()) then
        return false, "Nur der Gildenmeister darf Chronik-Einträge bearbeiten."
    end
    local db = GetDB()
    local entry = db and db.entries[dedupKey] or nil
    if not entry then
        return false, "Eintrag nicht gefunden."
    end
    local text = TrimUTF8(rawText, C.MAX_TITLE_CHARS)
    if text == "" then
        return false, "Bitte einen kurzen Text eingeben."
    end
    entry.updatedAt = math.max(Now(), (tonumber(entry.updatedAt) or 0) + 1)
    if entry.kind == "MANUAL" then
        entry.title = text
        entry.customText = nil
    else
        entry.customText = text
    end
    SendEntry(entry, "GUILD")
    NotifyListeners()
    return true, text
end

function CH:DeleteEntry(dedupKey)
    if not IsGuildMaster(OwnName()) then
        return false, "Nur der Gildenmeister darf Chronik-Einträge löschen."
    end
    local db = GetDB()
    if not db or type(dedupKey) ~= "string" or dedupKey == "" then
        return false, "Eintrag nicht gefunden."
    end
    local entry = db.entries[dedupKey]
    local deletedAt = math.max(Now(), (entry and tonumber(entry.updatedAt) or 0) + 1)
    ApplyDelete(dedupKey, deletedAt)
    BroadcastDelete(dedupKey, deletedAt, "GUILD")
    return true
end

-- Prio 3 Beruf auf 300 (von lua/Professions.lua)
function CH:OnOwnProfessionsScanned(ownName, profs)
    if not IsOwnGuildMember() or not HasResolvedOwnName() or type(ownName) ~= "string" or ownName == "" or type(profs) ~= "table" then
        return
    end
    local st = GetState()
    if not st then
        return
    end
    CleanupShortNameBucket(st.ownProf300, ownName)
    local prev = st.ownProf300[ownName]
    local isFirst = (type(prev) ~= "table")
    local cur = {}
    for key, info in pairs(profs) do
        local skill = type(info) == "table" and tonumber(info.skill) or 0
        if skill >= 300 then
            cur[key] = true
            if not isFirst and not prev[key] then
                local ts = Now()
                local dStr = DateLocal(ts)
                local label = C.PROF_LABELS[key] or key
                RecordLocal({
                    dedupKey = dStr .. ":CRAFT:300",
                    date = dStr,
                    timestamp = ts,
                    updatedAt = ts,
                    priority = 3,
                    category = "CRAFT",
                    kind = "PROF_300",
                    title = "Beruf 300",
                    actors = { { name = ownName, class = ResolveClass(ownName) } },
                    details = { ownName .. ": " .. label .. " (300)" },
                })
            end
        end
    end
    st.ownProf300[ownName] = cur
end

-- Prio 2 Raid-/Endgame-Schlüssel (von lua/Keys.lua, nur Raids & Endgame 50–60)
function CH:OnOwnKeysScanned(ownName, mask)
    if not IsOwnGuildMember() or not HasResolvedOwnName() or type(ownName) ~= "string" or ownName == "" or not ns.Keys then
        return
    end
    local st = GetState()
    if not st then
        return
    end
    CleanupShortNameBucket(st.ownKeys, ownName)
    mask = math.floor(tonumber(mask) or 0)
    local prev = st.ownKeys[ownName]
    st.ownKeys[ownName] = mask
    if type(prev) ~= "number" then
        return -- Baseline beim ersten Scan
    end
    local ts = Now()
    local dStr = DateLocal(ts)
    for _, def in ipairs(ns.Keys.LIST or {}) do
        if C.KEY_CATEGORIES[def.category] then
            local p = 2 ^ (def.bit - 1)
            local had = (math.floor(prev / p) % 2) == 1
            local has = (math.floor(mask / p) % 2) == 1
            if has and not had then
                RecordLocal({
                    dedupKey = dStr .. ":KEY:GAINED",
                    date = dStr,
                    timestamp = ts,
                    updatedAt = ts,
                    priority = 2,
                    category = "KEY",
                    kind = "KEY_GAINED",
                    title = "Schlüssel erhalten",
                    actors = { { name = ownName, class = ResolveClass(ownName) } },
                    details = { ownName .. ": " .. def.name .. " (" .. def.short .. ")" },
                })
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Live Event-Handler (Level 60, Mounts, T1 BiS-Loot, Episches Rezept, Gildenbeitritt)

local function CheckOwnMounts()
    if not IsOwnGuildMember() or not HasResolvedOwnName() then
        return
    end
    local own = OwnName()
    local st = GetState()
    if own == "" or not st then
        return
    end
    local playerClass = nil
    if type(UnitClass) == "function" then
        local _, tok = UnitClass("player")
        if type(tok) == "string" and tok ~= "" then
            playerClass = tok
        end
    end
    local playerLevel = (type(UnitLevel) == "function" and tonumber(UnitLevel("player"))) or 0
    if not playerClass or playerLevel <= 0 then
        return
    end
    CleanupShortNameBucket(st.ownMounts, own)
    CleanupShortNameBucket(st.ownKeys, own)
    CleanupShortNameBucket(st.ownProf300, own)
    local prev = st.ownMounts[own]
    local isFirst = (type(prev) ~= "table")
    local cur = {}
    for spellId, info in pairs(C.CLASS_MOUNTS) do
        if playerClass == info.class then
            local known = IsSpellKnownSafe(spellId)
            cur[spellId] = known
            if not isFirst and known and not prev[spellId] and playerLevel >= (info.minLevel or 60) then
                local ts = Now()
                local dStr = DateLocal(ts)
                RecordLocal({
                    dedupKey = dStr .. ":MOUNT:" .. tostring(spellId) .. ":" .. Slug(own),
                    date = dStr,
                    timestamp = ts,
                    updatedAt = ts,
                    priority = 4,
                    category = "MOUNT",
                    kind = "CLASS_MOUNT",
                    title = info.name,
                    actors = { { name = own, class = playerClass } },
                    details = { info.name },
                })
            end
        else
            cur[spellId] = false
        end
    end
    st.ownMounts[own] = cur
end

local function CheckRosterLevel60()
    local st = GetState()
    local roster = ns and type(ns.GetRoster) == "function" and ns:GetRoster(30) or nil
    if not st or not roster or not roster.loaded or #roster.names < 5 then
        return
    end
    local isSeed = not st.rosterSeeded
    local ts = Now()
    local dStr = DateLocal(ts)
    for _, name in ipairs(roster.names) do
        local lvl = tonumber(roster.level and roster.level[name]) or 0
        local prev = tonumber(st.rosterLevels[name]) or 0
        if lvl > 0 then
            if not isSeed and prev == 59 and lvl == 60 then
                RecordLocal({
                    dedupKey = dStr .. ":LEVEL:60",
                    date = dStr,
                    timestamp = ts,
                    updatedAt = ts,
                    priority = 4,
                    category = "LEVEL",
                    kind = "LEVEL_60",
                    title = "Level 60 erreicht",
                    actors = { { name = name, class = ResolveClass(name) } },
                    details = {},
                })
            end
            st.rosterLevels[name] = lvl
        end
    end
    st.rosterSeeded = true
end

local function OnLootMessage(msg)
    if type(msg) ~= "string" or not msg:find("|Hitem:", 1, true) then
        return
    end
    local itemId = tonumber(msg:match("|Hitem:(%d+):"))
    if not itemId then
        return
    end
    local bis = BuildBiSLookup()[itemId]
    if not bis then
        return
    end
    local looter
    for _, pat in ipairs(S.patterns.lootSelf or {}) do
        if msg:match(pat) then
            looter = OwnName()
            break
        end
    end
    if not looter then
        for _, pat in ipairs(S.patterns.lootOther or {}) do
            local who = msg:match(pat)
            if who then
                local stripped = ns:StripRealm(who)
                looter = (ns.ResolveGuildMemberName and ns:ResolveGuildMemberName(stripped)) or stripped
                break
            end
        end
    end
    if not looter or looter == "" or not ns:IsGuildMember(looter) then
        return
    end
    local liveName = nil
    if C_Item and type(C_Item.GetItemNameByID) == "function" then
        local ok, n = pcall(C_Item.GetItemNameByID, itemId)
        if ok and type(n) == "string" and n ~= "" then
            liveName = n
        end
    end
    local itemName = liveName or bis.name or ("Item #" .. tostring(itemId))
    local ts = Now()
    local dStr = DateLocal(ts)
    RecordLocal({
        dedupKey = dStr .. ":LOOT:BIS",
        date = dStr,
        timestamp = ts,
        updatedAt = ts,
        priority = 3,
        category = "LOOT",
        kind = "BIS_LOOT",
        title = "T1-BiS-Loot",
        actors = { { name = looter, class = ResolveClass(looter) } },
        details = { tostring(itemId) .. ":" .. looter .. ":" .. itemName },
    })
end

local function OnSystemMessage(msg)
    if type(msg) ~= "string" then
        return
    end
    if S.patterns.guildJoin then
        local joined = msg:match(S.patterns.guildJoin)
        if joined then
            local name = ns:StripRealm(joined)
            if name ~= "" then
                local ts = Now()
                local dStr = DateLocal(ts)
                RecordLocal({
                    dedupKey = dStr .. ":GUILD:JOIN",
                    date = dStr,
                    timestamp = ts,
                    updatedAt = ts,
                    priority = 1,
                    category = "GUILD",
                    kind = "GUILD_JOIN",
                    title = "Neuzugänge",
                    actors = { { name = name, class = ResolveClass(name) } },
                    details = {},
                })
            end
            return
        end
    end
    if S.patterns.learnRecipe then
        local learned = msg:match(S.patterns.learnRecipe)
        if learned then
            local recipeName = learned:match("|h%[(.-)%]|h") or TrimUTF8(learned, 80)
            local info = BuildRecipeLookup()[recipeName:lower()]
            local qual = info and info.qual or 0
            if qual <= 0 then
                local q = GetItemQualitySafe(info and info.formula or recipeName)
                qual = q or 0
            end
            -- Nur epische Rezepte (Qualität >= 4)
            if qual >= 4 then
                local own = OwnName()
                local ts = Now()
                local dStr = DateLocal(ts)
                RecordLocal({
                    dedupKey = dStr .. ":CRAFT:EPIC",
                    date = dStr,
                    timestamp = ts,
                    updatedAt = ts,
                    priority = 3,
                    category = "CRAFT",
                    kind = "EPIC_RECIPE",
                    title = "Episches Rezept",
                    actors = { { name = own, class = ResolveClass(own) } },
                    details = { own .. ": " .. (info and info.name or recipeName) },
                })
            end
        end
    end
end

-- Ingame-Gildenprotokoll (QueryGuildEventLog / GetGuildEventInfo) nach verpassten Beitritten durchsuchen
function CH:QueryGuildJoinLog(force)
    if not IsOwnGuildMember() or type(QueryGuildEventLog) ~= "function" then
        return false
    end
    local now = Now()
    if not force and now - (S.lastLogQuery or 0) < 120 then
        return false
    end
    S.lastLogQuery = now
    local ok = pcall(QueryGuildEventLog)
    return ok == true
end

local function ImportGuildEventLog()
    if not IsOwnGuildMember() or type(GetNumGuildEvents) ~= "function" or type(GetGuildEventInfo) ~= "function" then
        return false
    end
    local db = GetDB()
    if not db then
        return false
    end
    local now = Now()
    local cutoffLookback = now - (C.VISIBLE_DAYS + 2) * 86400
    local knownJoins = {}
    for _, entry in pairs(db.entries) do
        if type(entry) == "table" and entry.kind == "GUILD_JOIN" and (tonumber(entry.timestamp) or 0) >= cutoffLookback then
            for _, a in ipairs(entry.actors or {}) do
                if type(a) == "table" and type(a.name) == "string" and a.name ~= "" then
                    knownJoins[a.name] = true
                end
            end
        end
    end
    local ovStore = GetOverflowSeen()
    for k, bucket in pairs(ovStore or {}) do
        if type(k) == "string" and k:find(":GUILD:JOIN", 1, true) and type(bucket) == "table" then
            for nm in pairs(bucket) do
                knownJoins[nm] = true
            end
        end
    end

    local okNum, numEvents = pcall(GetNumGuildEvents)
    if not okNum or type(numEvents) ~= "number" or numEvents <= 0 then
        return false
    end

    local byDate = {}
    local dateList = {}
    for i = 1, numEvents do
        local ok, evType, player1, _, _, years, months, days, hours = pcall(GetGuildEventInfo, i)
        if ok and evType == "join" and type(player1) == "string" and player1 ~= "" then
            local y = tonumber(years) or 0
            local mo = tonumber(months) or 0
            local d = tonumber(days) or 0
            local h = tonumber(hours) or 0
            if y == 0 and mo == 0 and d < C.VISIBLE_DAYS then
                local stripped = ns:StripRealm(player1)
                local name = (ns.ResolveGuildMemberName and ns:ResolveGuildMemberName(stripped)) or stripped
                if name ~= "" and not knownJoins[name] then
                    knownJoins[name] = true
                    local ageSec = (math.max(0, d) * 86400) + (math.max(0, h) * 3600)
                    local evTs = math.max(1, now - ageSec)
                    local dStr = DateLocal(evTs)
                    local bucket = byDate[dStr]
                    if not bucket then
                        bucket = { ts = evTs, actors = {} }
                        byDate[dStr] = bucket
                        dateList[#dateList + 1] = dStr
                    elseif evTs > bucket.ts then
                        bucket.ts = evTs
                    end
                    bucket.actors[#bucket.actors + 1] = { name = name, class = ResolveClass(name) }
                end
            end
        end
    end

    if #dateList == 0 then
        return false
    end
    table.sort(dateList)
    local anyAdded = false
    for _, dStr in ipairs(dateList) do
        local bucket = byDate[dStr]
        local key = dStr .. ":GUILD:JOIN"
        local existing = db.entries[key]
        -- Bereits überlaufene Alt-Einträge einmalig in overflowSeen übernehmen, ohne den Zähler weiter zu erhöhen
        if existing and #(existing.actors or {}) >= C.MAX_ACTORS
            and tonumber(existing.actorCount) and tonumber(existing.actorCount) > #(existing.actors or {})
            and ovStore[key] == nil then
            local seed = {}
            for _, a in ipairs(bucket.actors) do
                if type(a) == "table" and type(a.name) == "string" and a.name ~= "" then
                    seed[a.name] = true
                end
            end
            ovStore[key] = seed
        else
            local changed = RecordLocal({
                dedupKey = key,
                date = dStr,
                timestamp = bucket.ts,
                updatedAt = now,
                priority = 1,
                category = "GUILD",
                kind = "GUILD_JOIN",
                title = "Neuzugänge",
                actors = bucket.actors,
                details = {},
            })
            if changed then
                anyAdded = true
            end
        end
    end
    return anyAdded
end

-- ---------------------------------------------------------------------------
-- Formatierung (kompaktes 1-Satz-Format) & Abfrage-API

local function JoinNamesColored(actors, maxInline, totalCount)
    maxInline = maxInline or 3
    if type(actors) ~= "table" or #actors == 0 then
        return "Die Gilde"
    end
    local total = math.max(#actors, math.floor(tonumber(totalCount) or 0))
    local parts = {}
    local limit = math.min(#actors, maxInline)
    for i = 1, limit do
        parts[#parts + 1] = ColoredActor(actors[i])
    end
    local text = table.concat(parts, ", ")
    if total > limit then
        text = text .. string.format(" (+%d weitere)", total - limit)
    end
    return text
end

function CH:FormatEntry(entry)
    if type(entry) ~= "table" then
        return ""
    end
    if type(entry.customText) == "string" and entry.customText ~= "" then
        return entry.customText
    end
    local kind = entry.kind
    local actors = entry.actors or {}
    local totalActors = math.max(#actors, math.floor(tonumber(entry.actorCount) or 0))
    local details = entry.details or {}
    if kind == "RAID_FIRSTKILL" then
        return string.format("Gilden-Firstkill: |cffffd14d%s|r wurde bezwungen (%d Gildenmitglieder).", entry.title or "Boss", totalActors)
    elseif kind == "MANUAL" then
        local by = actors[1] and ColoredActor(actors[1]) or ""
        return (entry.title or "") .. (by ~= "" and (" |cff8a9080(" .. by .. ")|r") or "")
    elseif kind == "RAID_CLEAR" then
        local n = #details
        return string.format("Raid-Fortschritt in |cffe6eadc%s|r: %d %s besiegt.", entry.title or "Raid", n, n == 1 and "Boss" or "Bosse")
    elseif kind == "LEVEL_60" then
        if totalActors <= 2 then
            return JoinNamesColored(actors, 2, totalActors) .. (totalActors == 1 and " hat Level 60 erreicht!" or " haben Level 60 erreicht!")
        end
        return string.format("%d Gildenmitglieder haben Level 60 erreicht: %s.", totalActors, JoinNamesColored(actors, 3, totalActors))
    elseif kind == "CLASS_MOUNT" then
        return string.format("%s hat das epische Klassenmount |cffcc8cff%s|r erhalten!", ColoredActor(actors[1]), entry.title or "Mount")
    elseif kind == "BIS_LOOT" then
        if #details == 1 then
            local idStr, who, itemName = tostring(details[1]):match("^(%d+):([^:]+):(.+)$")
            local cls = ResolveClass(who or "")
            local nm = (itemName or details[1])
            return string.format("%s hat T1-BiS |cffa335ee%s|r erbeutet!", who and (ClassHex(cls) .. who .. "|r") or JoinNamesColored(actors, 1, totalActors), nm)
        end
        return string.format("%d T1-BiS-Gegenstände wurden erbeutet (%s).", #details, JoinNamesColored(actors, 3, totalActors))
    elseif kind == "PROF_300" then
        if #details == 1 then
            local who, rest = tostring(details[1]):match("^([^:]+):%s*(.+)$")
            if who then
                return string.format("%s hat |cff73e68c%s|r erreicht.", ClassHex(ResolveClass(who)) .. who .. "|r", rest)
            end
        end
        return string.format("%d Meister-Berufe (300) erreicht: %s.", #details, JoinNamesColored(actors, 3, totalActors))
    elseif kind == "EPIC_RECIPE" then
        if #details == 1 then
            local who, rest = tostring(details[1]):match("^([^:]+):%s*(.+)$")
            if who then
                return string.format("%s hat das epische Rezept |cffa335ee%s|r erlernt.", ClassHex(ResolveClass(who)) .. who .. "|r", rest)
            end
        end
        return string.format("%d epische Rezepte wurden erlernt (%s).", #details, JoinNamesColored(actors, 3, totalActors))
    elseif kind == "KEY_GAINED" then
        if #details == 1 then
            local who, rest = tostring(details[1]):match("^([^:]+):%s*(.+)$")
            if who then
                return string.format("%s hat |cfff2d173%s|r erhalten.", ClassHex(ResolveClass(who)) .. who .. "|r", rest)
            end
        end
        return string.format("%d neue Raid-/Endgame-Schlüssel erhalten (%s).", #details, JoinNamesColored(actors, 3, totalActors))
    elseif kind == "GUILD_JOIN" then
        if totalActors == 1 then
            return ColoredActor(actors[1]) .. " ist der Gilde beigetreten."
        end
        return string.format("%d neue Mitglieder sind beigetreten: %s.", totalActors, JoinNamesColored(actors, 3, totalActors))
    end
    return entry.title or ""
end

function CH:GetVisibleDays(categoryFilter)
    local db = GetDB()
    if not db then
        return {}
    end
    local cutoff7 = Now() - C.VISIBLE_DAYS * 86400
    local byDate = {}
    local dateList = {}
    for _, entry in pairs(db.entries) do
        if type(entry) == "table" and (tonumber(entry.timestamp) or 0) >= cutoff7
            and (not categoryFilter or entry.category == categoryFilter) then
            local d = entry.date
            if not byDate[d] then
                byDate[d] = {}
                dateList[#dateList + 1] = d
            end
            byDate[d][#byDate[d] + 1] = entry
        end
    end
    table.sort(dateList, function(a, b) return a > b end)
    local days = {}
    for _, d in ipairs(dateList) do
        local list = byDate[d]
        table.sort(list, function(a, b)
            local pa, pb = tonumber(a.priority) or 1, tonumber(b.priority) or 1
            if pa ~= pb then
                return pa > pb
            end
            local ta, tb = tonumber(a.timestamp) or 0, tonumber(b.timestamp) or 0
            if ta ~= tb then
                return ta > tb
            end
            return tostring(a.dedupKey or "") < tostring(b.dedupKey or "")
        end)
        while #list > C.MAX_PER_DAY do
            list[#list] = nil
        end
        days[#days + 1] = { date = d, entries = list }
    end
    return days
end

function CH:FormatDayHeader(dateStr)
    local now = Now()
    local today = DateLocal(now)
    local yesterday = DateLocal(now - 86400)
    if type(date) == "function" and type(time) == "function" then
        local tNow = date("*t", now)
        if type(tNow) == "table" then
            yesterday = DateLocal(time({ year = tNow.year, month = tNow.month, day = tNow.day - 1, hour = 12 }))
        end
    end
    local y, m, d = tostring(dateStr or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y then
        return tostring(dateStr or "")
    end
    local ts = type(time) == "function" and time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }) or now
    local wd = (type(date) == "function" and C.WEEKDAYS_DE[(tonumber(date("%w", ts)) or 0) + 1]) or ""
    local formatted = string.format("%s, %s.%s.%s", wd, d, m, y)
    if dateStr == today then
        return "Heute – " .. formatted
    elseif dateStr == yesterday then
        return "Gestern – " .. formatted
    end
    return formatted
end

function CH:GetStats()
    local db = GetDB()
    local cutoff7 = Now() - C.VISIBLE_DAYS * 86400
    local visible, total = 0, 0
    if db then
        for _, entry in pairs(db.entries) do
            if type(entry) == "table" then
                total = total + 1
                if (tonumber(entry.timestamp) or 0) >= cutoff7 then
                    visible = visible + 1
                end
            end
        end
    end
    return {
        visible = visible,
        total = total,
        archivedUntil = db and tonumber(db.archivedUntil) or 0,
    }
end

function CH:GetRevision()
    return S.revision
end

function CH:FormatTime(ts)
    return TimeLocal(ts)
end

function CH:RegisterOnChange(fn)
    if type(fn) ~= "function" then
        return
    end
    for _, existing in ipairs(S.callbacks) do
        if existing == fn then
            return
        end
    end
    S.callbacks[#S.callbacks + 1] = fn
end

-- ---------------------------------------------------------------------------
-- Initialisierung

function CH:Init()
    if S.initialized then
        return
    end
    S.initialized = true

    GetDB()
    GetState()
    SeedBossBaseline()
    ImportChronicleMeta()
    Prune()
    CheckOwnMounts()
    CheckRosterLevel60()

    S.patterns.guildJoin = GlobalPattern(_G.ERR_GUILD_JOIN_S, "%s ist der Gilde beigetreten.")
    S.patterns.learnRecipe = GlobalPattern(_G.ERR_LEARN_RECIPE_S, "Ihr habt ein neues Rezept erlernt: %s.")
    S.patterns.lootSelf = {
        GlobalPattern(_G.LOOT_ITEM_SELF_MULTIPLE, "Ihr erhaltet Beute: %sx%d."),
        GlobalPattern(_G.LOOT_ITEM_SELF, "Ihr erhaltet Beute: %s."),
    }
    S.patterns.lootOther = {
        GlobalPattern(_G.LOOT_ITEM_MULTIPLE, "%s erhält Beute: %sx%d."),
        GlobalPattern(_G.LOOT_ITEM, "%s erhält Beute: %s."),
    }

    if ns.Sync and type(ns.Sync.RegisterHandler) == "function" then
        ns.Sync:RegisterHandler("CHRE", HandleEntry)
        ns.Sync:RegisterHandler("CHDEL", HandleDelete)
        ns.Sync:RegisterHandler("CHWM", HandleWatermark)
        ns.Sync:RegisterHandler("CHHELLO", HandleHello)
        ns.Sync:RegisterHandler("CHHAVE", HandleHave)
        ns.Sync:RegisterHandler("CHREQ", HandleReq)
        ns.Sync:After(math.random(12, 24), BeginCatchup)
    end
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(5, function()
            CH:QueryGuildJoinLog(false)
        end)
    elseif ns.Sync and type(ns.Sync.After) == "function" then
        ns.Sync:After(5, function()
            CH:QueryGuildJoinLog(false)
        end)
    end
    if ns and type(ns.RegisterRosterListener) == "function" then
        ns:RegisterRosterListener(CheckRosterLevel60)
        ns:RegisterRosterListener(CheckOwnMounts)
    end

    local f = CreateFrame("Frame")
    S.evFrame = f
    pcall(f.RegisterEvent, f, "PLAYER_LEVEL_UP")
    pcall(f.RegisterEvent, f, "CHAT_MSG_LOOT")
    pcall(f.RegisterEvent, f, "CHAT_MSG_SYSTEM")
    pcall(f.RegisterEvent, f, "LEARNED_SPELL_IN_TAB")
    pcall(f.RegisterEvent, f, "SPELLS_CHANGED")
    pcall(f.RegisterEvent, f, "GUILD_EVENT_LOG_UPDATE")
    f:SetScript("OnEvent", function(_, event, arg1)
        if not IsOwnGuildMember() then
            return
        end
        if event == "PLAYER_LEVEL_UP" then
            if tonumber(arg1) == 60 then
                local own = OwnName()
                local ts = Now()
                local dStr = DateLocal(ts)
                RecordLocal({
                    dedupKey = dStr .. ":LEVEL:60",
                    date = dStr,
                    timestamp = ts,
                    updatedAt = ts,
                    priority = 4,
                    category = "LEVEL",
                    kind = "LEVEL_60",
                    title = "Level 60 erreicht",
                    actors = { { name = own, class = ResolveClass(own) } },
                    details = {},
                })
            end
        elseif event == "CHAT_MSG_LOOT" then
            pcall(OnLootMessage, arg1)
        elseif event == "CHAT_MSG_SYSTEM" then
            pcall(OnSystemMessage, arg1)
        elseif event == "GUILD_EVENT_LOG_UPDATE" then
            pcall(ImportGuildEventLog)
        elseif event == "LEARNED_SPELL_IN_TAB" or event == "SPELLS_CHANGED" then
            pcall(CheckOwnMounts)
        end
    end)

    NotifyListeners()
end

-- Für lokale Tests / Inspektion
CH._debug = {
    Prune = Prune,
    RecordLocal = RecordLocal,
    MergeEntry = MergeEntry,
    BuildBiSLookup = BuildBiSLookup,
}
