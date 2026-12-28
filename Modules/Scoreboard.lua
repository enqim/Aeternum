local _, ns = ...

-- Scoreboard: Unter-Tabs "Gildenscore" und "Raidscore"
-- Konzept: Punkte pro Charakter und Monat (Hundertstel), Anzeige pro Main,
-- Abgleich zwischen den Addons, Zeitraum Monat / Jahr / Gesamt.

ns.Scoreboard = ns.Scoreboard or {}
local SB = ns.Scoreboard

------------------------------------------------------------------------
-- Regeln (zentral; alle Punktwerte in Hundertstel)
------------------------------------------------------------------------
SB.RULES = {
    points = {
        raid = 100,      -- Raid-Boss
        world = 50,      -- Weltboss
        dungeon = 10,    -- Dungeon-Boss (auch Endboss), nur im Levelbereich aller Beteiligten
        elite = 5,       -- Elite-Kill in der offenen Welt
        rare = 5,        -- Rare-Kill in der offenen Welt
        quest = 2,       -- Quest in der offenen Welt
        pvpWin = 10,     -- Schlachtfeld gewonnen
        pvpLoss = 5,     -- Schlachtfeld verloren
    },
    raidShare = 0.80,        -- Raid: Anteil Gildenmitglieder im Schlachtzug
    worldShare = 0.80,       -- Weltboss: Anteil Gildenmitglieder in Gruppe/Schlachtzug
    pvpShare = 0.80,         -- PvP: Anteil Gildenmitglieder in Gruppe/Schlachtzug
    minGuildForShare = 2,    -- bei den 80-%-Regeln mind. so viele Gildenmitglieder (nie allein)
    dungeonMinGuild = 3,     -- Dungeon: mind. so viele Gildenmitglieder in der Gruppe
    openWorldMinGuild = 2,   -- Offene Welt: mind. so viele Gildenmitglieder in der Gruppe
    maxLevel = 60,           -- Stufen-Skalierung der Quests: Faktor = Stufe / maxLevel (höchstens 1)
}

local CATEGORIES = {
    { key = "raid", label = "Raid" },
    { key = "world", label = "Weltboss" },
    { key = "dungeon", label = "Dungeon" },
    { key = "open", label = "Offene Welt" },
    { key = "pvp", label = "PvP" },
}

local MONTH_NAMES = {
    "Januar", "Februar", "März", "April", "Mai", "Juni",
    "Juli", "August", "September", "Oktober", "November", "Dezember",
}
local MONTH_SHORT = { "Jan", "Feb", "Mär", "Apr", "Mai", "Jun", "Jul", "Aug", "Sep", "Okt", "Nov", "Dez" }

local MAX_FUTURE_TS = 300
local FLUSH_DELAY_MIN = 4
local FLUSH_DELAY_MAX = 15

------------------------------------------------------------------------
-- Hilfsfunktionen
------------------------------------------------------------------------
local function Now()
    return type(time) == "function" and time() or 0
end

-- Aktueller Monat nach Serverzeit
local function CurrentYearMonth()
    if type(C_DateAndTime) == "table" and type(C_DateAndTime.GetCurrentCalendarTime) == "function" then
        local ok, t = pcall(C_DateAndTime.GetCurrentCalendarTime)
        if ok and type(t) == "table" and tonumber(t.year) and tonumber(t.month) then
            return tonumber(t.year), tonumber(t.month)
        end
    end
    local stamp = (type(GetServerTime) == "function" and GetServerTime()) or Now()
    local t = date("*t", stamp)
    return t.year, t.month
end

local function MonthKey(year, month)
    return year * 100 + month
end

local function SplitMonthKey(mk)
    return math.floor(mk / 100), mk % 100
end

local function FormatPoints(hundredths)
    local value = tonumber(hundredths) or 0
    local whole = math.floor(value / 100)
    local frac = value - whole * 100
    return string.format("%d,%02d", whole, frac)
end

local function Scale(base, factor)
    return math.floor(base * factor + 0.5)
end

SB.FormatPoints = FormatPoints

local function GetStore()
    if type(AeternumDB) ~= "table" then
        return nil
    end
    local s = AeternumDB.scoreboard
    if type(s) ~= "table" then
        s = {}
        AeternumDB.scoreboard = s
    end
    if type(s.chars) ~= "table" then
        s.chars = {}
    end
    return s
end

local function OwnChar()
    local name = ns:GetOwnName()
    if type(name) ~= "string" or name == "" then
        return nil
    end
    if not ns:IsGuildMember(name) then
        return nil
    end
    return name
end

------------------------------------------------------------------------
-- Datenhaltung
-- Je Charakter und Monat ein Datensatz mit Zählern. Die Zähler steigen nur. Beim Abgleich
-- zwischen den Addons gilt je Feld der höhere Wert: Mehrere Addons zeichnen dieselben
-- Raid-Kills auf, dadurch zählt nichts doppelt und nichts geht verloren.
-- r = Zeitstempel der letzten Änderung auf diesem Rechner (zum Nachholen nach dem Login).
------------------------------------------------------------------------
-- Drahtformat: SB|name|mk|r|k|raid|world|dungeon|open|pvp|0|t
-- Slot 11 bleibt als reserviertes 0-Feld erhalten, damit t (Truhen) auf Index 12 kompatibel bleibt.
local FIELD_SLOTS = {
    { key = "k", index = 5 },
    { key = "raid", index = 6 },
    { key = "world", index = 7 },
    { key = "dungeon", index = 8 },
    { key = "open", index = 9 },
    { key = "pvp", index = 10 },
    { key = "t", index = 12 },
}
local dirty = {}
local flushPending = false

local function NewRecord()
    return { r = 0, k = 0, raid = 0, world = 0, dungeon = 0, open = 0, pvp = 0, t = 0 }
end

local function SerializeRecord(name, mk, rec)
    return string.format("SB|%s|%d|%d|%d|%d|%d|%d|%d|%d|0|%d", name, mk, rec.r or 0, rec.k or 0,
        rec.raid or 0, rec.world or 0, rec.dungeon or 0, rec.open or 0, rec.pvp or 0,
        rec.t or 0)
end

local function FlushDirty()
    flushPending = false
    local store = GetStore()
    if not store or not ns.Sync or type(ns.Sync.Enqueue) ~= "function" then
        dirty = {}
        return
    end
    for id in pairs(dirty) do
        local name, mk = id:match("^(.*)\001(%d+)$")
        mk = tonumber(mk)
        local rec = name and mk and store.chars[name] and store.chars[name][mk]
        if rec then
            ns.Sync:Enqueue(SerializeRecord(name, mk, rec), "GUILD")
        end
    end
    dirty = {}
end

local function MarkDirty(name, mk)
    dirty[name .. "\001" .. mk] = true
    if not flushPending and ns.Sync and type(ns.Sync.After) == "function" then
        flushPending = true
        ns.Sync:After(math.random(FLUSH_DELAY_MIN, FLUSH_DELAY_MAX), FlushDirty)
    end
end

local function GetRecord(charName, mk, create)
    local store = GetStore()
    if not store or not charName then
        return nil
    end
    local months = store.chars[charName]
    if type(months) ~= "table" then
        if not create then
            return nil
        end
        months = {}
        store.chars[charName] = months
    end
    local rec = months[mk]
    if type(rec) ~= "table" then
        if not create then
            return nil
        end
        rec = NewRecord()
        months[mk] = rec
    end
    return rec
end

local function Touch(charName, mk, rec)
    rec.r = math.max(Now(), (tonumber(rec.r) or 0) + 1)
    MarkDirty(charName, mk)
end

-- Punkte (Hundertstel), Boss-Kills und Truhen für einen Charakter im aktuellen Monat gutschreiben
local function AddPoints(charName, field, hundredths, kills, chests, quiet)
    if not charName then
        return
    end
    local year, month = CurrentYearMonth()
    local mk = MonthKey(year, month)
    local rec = GetRecord(charName, mk, true)
    if not rec then
        return
    end
    if field and hundredths and hundredths > 0 then
        rec[field] = (rec[field] or 0) + hundredths
    end
    if kills and kills > 0 then
        rec.k = (rec.k or 0) + kills
    end
    if chests and chests > 0 then
        rec.t = (rec.t or 0) + chests
    end
    Touch(charName, mk, rec)
    if not quiet then
        ns:NotifySyncUpdated()
    end
end

local function PurgeNonMembers()
    local store = GetStore()
    local roster = ns:GetRoster()
    if not store or not roster or not roster.loaded or #roster.names < 5 then
        return
    end
    for name in pairs(store.chars) do
        if not roster.set[name] then
            store.chars[name] = nil
        end
    end
end

------------------------------------------------------------------------
-- Abgleich zwischen den Addons
-- Live: Geänderte Datensätze gehen kurz nach der Änderung an die Gilde.
-- Nach dem Login: SBHELLO mit dem Zeitpunkt des letzten Nachholens. Wer neuere Datensätze hat,
-- meldet per Flüstern die Anzahl (SBHAVE, auch 0). Von höchstens drei Antwortenden werden die
-- Datensätze angefordert (SBREQ). Anfragen werden gedrosselt, damit die Warteschlange nicht staut.
------------------------------------------------------------------------
local COLLECT_WINDOW = 10
local MAX_REQ_SENDERS = 3
local MAX_REQ_RECORDS = 300
local HELLO_COOLDOWN = 120
local REQ_COOLDOWN = 60
local SINCE_MARGIN = 3600
local MAX_RESPONDERS = 40

local collecting = false
local responders = {}
local helloSeen, reqServed = {}, {}

local function ParseNumber(text, minV, maxV)
    local n = tonumber(text)
    if not n or n ~= math.floor(n) or n < minV or n > maxV then
        return nil
    end
    return n
end

local function HandleRecord(parts)
    local name = parts[2]
    if type(name) ~= "string" or name == "" or #name > 48 or not ns:IsGuildMember(name) then
        return
    end
    local mk = ParseNumber(parts[3], 200001, 999912)
    if not mk or mk % 100 < 1 or mk % 100 > 12 or not ParseNumber(parts[4], 0, 4294967295) then
        return
    end
    if not ParseNumber(parts[11], 0, 100000000) then
        return
    end
    local values = {}
    for _, spec in ipairs(FIELD_SLOTS) do
        local v = ParseNumber(parts[spec.index], 0, 100000000)
        if not v then
            return
        end
        values[spec.key] = v
    end
    if not GetStore() then
        return
    end
    local rec = GetRecord(name, mk, false)
    local merged = rec or NewRecord()
    local changed = false
    for _, spec in ipairs(FIELD_SLOTS) do
        local field = spec.key
        if values[field] > (merged[field] or 0) then
            merged[field] = values[field]
            changed = true
        end
    end
    local dirtyKey = name .. "\001" .. mk
    if dirty[dirtyKey] then
        local covered = true
        for _, spec in ipairs(FIELD_SLOTS) do
            local field = spec.key
            if values[field] < (merged[field] or 0) then
                covered = false
                break
            end
        end
        if covered then
            dirty[dirtyKey] = nil
        end
    end
    if not changed then
        return
    end
    if not rec then
        GetStore().chars[name] = GetStore().chars[name] or {}
        GetStore().chars[name][mk] = merged
    end
    merged.r = math.max(Now(), (tonumber(merged.r) or 0) + 1)
    ns:NotifySyncUpdated()
end

-- Datensätze mit r > since, neueste zuerst
local function RecordsSince(since, limit)
    local store = GetStore()
    local list = {}
    if store then
        for name, months in pairs(store.chars) do
            for mk, rec in pairs(months) do
                if type(rec) == "table" and (tonumber(rec.r) or 0) > since then
                    list[#list + 1] = { name = name, mk = mk, rec = rec }
                end
            end
        end
    end
    table.sort(list, function(a, b)
        return (a.rec.r or 0) > (b.rec.r or 0)
    end)
    if limit then
        while #list > limit do
            list[#list] = nil
        end
    end
    return list
end

local function HandleHello(parts, _, _, sender)
    local since = ParseNumber(parts[2], 0, 4294967295)
    if not since or not sender or not ns.Sync then
        return
    end
    local now = Now()
    if now - (helloSeen[sender] or -HELLO_COOLDOWN) < HELLO_COOLDOWN then
        return
    end
    helloSeen[sender] = now
    local count = #RecordsSince(since)
    ns.Sync:After(math.random(1, 6), function()
        ns.Sync:Enqueue("SBHAVE|" .. count, "WHISPER", sender)
    end)
end

local function HandleHave(parts, _, _, sender)
    if not collecting or not sender or responders[sender] ~= nil then
        return
    end
    local count = ParseNumber(parts[2], 0, 1000000)
    if not count then
        return
    end
    local known = 0
    for _ in pairs(responders) do
        known = known + 1
    end
    if known < MAX_RESPONDERS then
        responders[sender] = count
    end
end

local function HandleReq(parts, _, _, sender)
    local since = ParseNumber(parts[2], 0, 4294967295)
    if not since or not sender or not ns.Sync then
        return
    end
    local now = Now()
    if now - (reqServed[sender] or -REQ_COOLDOWN) < REQ_COOLDOWN then
        return
    end
    reqServed[sender] = now
    for _, entry in ipairs(RecordsSince(since, MAX_REQ_RECORDS)) do
        ns.Sync:Enqueue(SerializeRecord(entry.name, entry.mk, entry.rec), "WHISPER", sender)
    end
end

local function BeginCatchup()
    local store = GetStore()
    local started = Now()
    local since = math.max(0, (store and tonumber(store.lastSync) or 0) - SINCE_MARGIN)
    collecting = true
    responders = {}
    ns.Sync:Enqueue("SBHELLO|" .. since, "GUILD")
    ns.Sync:After(COLLECT_WINDOW, function()
        collecting = false
        local list, answered = {}, false
        for sender, count in pairs(responders) do
            answered = true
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
        for i = 1, math.min(MAX_REQ_SENDERS, #list) do
            ns.Sync:Enqueue("SBREQ|" .. since, "WHISPER", list[i].sender)
        end
        if answered and store then
            store.lastSync = started
        end
    end)
end

local function StartSync()
    if not ns.Sync then
        return
    end
    ns.Sync:RegisterHandler("SB", HandleRecord)
    ns.Sync:RegisterHandler("SBHELLO", HandleHello)
    ns.Sync:RegisterHandler("SBHAVE", HandleHave)
    ns.Sync:RegisterHandler("SBREQ", HandleReq)
    ns.Sync:After(math.random(20, 40), BeginCatchup)
end

------------------------------------------------------------------------
-- Gruppen-Prüfung
------------------------------------------------------------------------
local function ShareReached(total, guild, share)
    return total > 0 and guild >= SB.RULES.minGuildForShare and (guild / total) >= share
end

local function InstanceType()
    if type(IsInInstance) ~= "function" then
        return nil
    end
    local inInstance, instanceType = IsInInstance()
    if not inInstance then
        return "none"
    end
    return instanceType
end

------------------------------------------------------------------------------------------------------------------------------------------
-- Ereignisse im Spiel
-- WoW Forever sperrt das Kampflog und liefert in Instanzen keine lesbaren NPC-IDs.
-- Bosse werden daher wie in AchievementsClassic über die Begegnungs-ID erkannt
-- (ENCOUNTER_END), Rares außerhalb von Instanzen über PARTY_KILL (NPCs.lua).
------------------------------------------------------------------------
local lastEncounter = {}
local lastPvp = 0
local killedGuids = {}
local killedOrder = {}
local questLevels = {}
local encounterTrivial = nil

local function Clock()
    return type(GetTime) == "function" and GetTime() or Now()
end

local function IsSecret(value)
    return type(_G.issecretvalue) == "function" and _G.issecretvalue(value) == true
end

------------------------------------------------------------------------
-- Levelbereich und Zone der Gruppe
-- Levelbereich wie im Spiel: Ein Gegner ist "grau" (zu leicht), wenn sein Level höchstens
-- dem Grau-Level des Spielers entspricht. Für Spieler gilt das in beide Richtungen:
-- Weder ist der andere für mich zu leicht, noch bin ich es für ihn.
-- Was nicht sicher lesbar ist, zählt nicht (kein Raten).
------------------------------------------------------------------------
local function GrayLevel(level)
    if level <= 5 then
        return 0
    elseif level <= 39 then
        return level - math.floor(level / 10) - 5
    end
    return level - math.floor(level / 5) - 1
end
SB.GrayLevel = GrayLevel

local function LevelsCompatible(a, b)
    return a > GrayLevel(b) and b > GrayLevel(a)
end

local function ReadLevel(unit)
    if type(UnitLevel) ~= "function" then
        return nil
    end
    local ok, level = pcall(UnitLevel, unit)
    if ok and type(level) == "number" and not IsSecret(level) and level > 0 then
        return level
    end
    return nil
end
SB.ReadLevel = ReadLevel

-- Zone eines Spielers (Karte der Zone; Unterzonen werden zur Zone hochgezählt).
-- In Dungeons ist es deren eigene Karte, also nie gleich der Zone davor.
local function ZoneKey(unit)
    if type(C_Map) ~= "table" or type(C_Map.GetBestMapForUnit) ~= "function" or type(C_Map.GetMapInfo) ~= "function" then
        return nil
    end
    local ok, mapId = pcall(C_Map.GetBestMapForUnit, unit)
    if not ok or type(mapId) ~= "number" or IsSecret(mapId) then
        return nil
    end
    local micro = (type(Enum) == "table" and type(Enum.UIMapType) == "table" and Enum.UIMapType.Micro) or 5
    for _ = 1, 8 do
        local okInfo, info = pcall(C_Map.GetMapInfo, mapId)
        if not okInfo or type(info) ~= "table" or type(info.mapType) ~= "number" then
            return nil
        end
        if info.mapType ~= micro then
            return mapId
        end
        mapId = info.parentMapID
        if type(mapId) ~= "number" or mapId <= 0 then
            return nil
        end
    end
    return nil
end
SB.ZoneKey = ZoneKey

local function IsConnected(unit)
    if type(UnitIsConnected) ~= "function" then
        return true
    end
    local ok, connected = pcall(UnitIsConnected, unit)
    return not ok or connected ~= false
end

-- Gehört die Einheit zur Gilde? UnitName liefert auf Forever nur den Vornamen, deshalb zuerst die GUID
-- gegen die Gildenliste, dann GetGuildInfo (Gildenname) mit Namensauflösung. Rückgabe: ist Gilde, Charaktername
local function UnitGuildChar(unit, isMe)
    if isMe then
        local own = OwnChar()
        return own ~= nil, own
    end
    local roster = ns:GetRoster(30)
    if type(UnitGUID) == "function" and roster and roster.byGuid then
        local ok, guid = pcall(UnitGUID, unit)
        if ok and type(guid) == "string" and not IsSecret(guid) and roster.byGuid[guid] then
            return true, roster.byGuid[guid]
        end
    end
    if type(GetGuildInfo) == "function" then
        local ok, guildName = pcall(GetGuildInfo, unit)
        if ok and type(guildName) == "string" and not IsSecret(guildName) and guildName == ns.GUILD_NAME then
            local okName, raw = pcall(UnitName, unit)
            return true, (okName and type(raw) == "string") and ns:ResolveGuildMemberName(raw) or nil
        end
    end
    return false, nil
end

-- scope "zone": nur Mitspieler in meiner Zone zählen (offene Welt)
-- scope "roster": Schlachtzug, Zone laut Schlachtzugsliste
-- scope nil: Instanz/Schlachtfeld, alle Gruppenmitglieder zählen
-- Rückgabe: Anzahl Mitspieler, davon Gilde, Levelbereich eingehalten (ja/nein), Charakternamen der Gildenmitglieder
local function GroupInfo(scope)
    local total, guild, levelOk = 0, 0, true
    local names = {}
    local myLevel = ReadLevel("player")
    if not myLevel then
        levelOk = false
    end
    local myZone, myZoneName
    if scope == "zone" then
        myZone = ZoneKey("player")
        if not myZone then
            return 0, 0, false, names
        end
    elseif scope == "roster" then
        local ok, zone = pcall(GetRealZoneText)
        myZoneName = ok and type(zone) == "string" and zone ~= "" and zone or nil
        if not myZoneName then
            return 0, 0, false, names
        end
    end

    local function Check(unit, rosterIndex)
        if type(UnitExists) ~= "function" or not UnitExists(unit) then
            return
        end
        local isMe = type(UnitIsUnit) == "function" and UnitIsUnit(unit, "player")
        local known = true       -- Zone sicher lesbar
        local rosterLevel = nil
        if not isMe and scope == "zone" then
            local zone = ZoneKey(unit)
            if zone == nil then
                known = false
            elseif zone ~= myZone then
                return           -- sicher woanders: spielt nicht mit
            end
        elseif not isMe and scope == "roster" then
            local okR, _, _, _, rLevel, _, _, rosterZone = pcall(GetRaidRosterInfo, rosterIndex)
            if okR and type(rLevel) == "number" and rLevel > 0 then
                rosterLevel = rLevel
            end
            if okR and type(rosterZone) == "string" and rosterZone ~= "" then
                if rosterZone ~= myZoneName then
                    return
                end
            else
                known = false
            end
        end
        total = total + 1
        local isGuild, charName = UnitGuildChar(unit, isMe)
        if known and isGuild then
            guild = guild + 1
            if charName then
                names[#names + 1] = charName
            end
        end
        if not isMe and IsConnected(unit) then
            local level = ReadLevel(unit) or rosterLevel
            if not level or not myLevel or not LevelsCompatible(myLevel, level) then
                levelOk = false
            end
        end
    end
    if type(IsInRaid) == "function" and IsInRaid() then
        for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do
            Check("raid" .. i, i)
        end
    elseif type(IsInGroup) == "function" and IsInGroup() then
        Check("player")
        for i = 1, 4 do
            Check("party" .. i)
        end
    else
        Check("player")
    end
    return total, guild, levelOk, names
end
SB.GroupInfo = GroupInfo

-- Wie AchievementsClassic: während der Begegnung am Boss-Unit ablesen, ob er für den
-- Spieler grau ist (nicht im Levelbereich). nil = nicht lesbar.
local function ReadBossTriviality()
    if type(UnitIsTrivial) ~= "function" or type(UnitExists) ~= "function" then
        return
    end
    local function Read(unit, needAttackable)
        local okExists, exists = pcall(UnitExists, unit)
        if not okExists or not exists or IsSecret(exists) then
            return nil
        end
        if needAttackable then
            local okAtk, canAttack = pcall(UnitCanAttack, "player", unit)
            if not okAtk or canAttack ~= true then
                return nil
            end
        end
        local ok, trivial = pcall(UnitIsTrivial, unit)
        if ok and type(trivial) == "boolean" and not IsSecret(trivial) then
            return trivial
        end
        return nil
    end
    -- Boss-Einheiten wie in AchievementsClassic ...
    for index = 1, 5 do
        local trivial = Read("boss" .. index, false)
        if trivial ~= nil then
            encounterTrivial = trivial
            return
        end
    end
    -- ... viele Classic-Dungeonbosse haben keine: dann das angreifbare Ziel von Spieler und Gruppe
    if type(UnitCanAttack) == "function" then
        for _, unit in ipairs({ "target", "focus", "party1target", "party2target", "party3target", "party4target" }) do
            local trivial = Read(unit, true)
            if trivial ~= nil then
                encounterTrivial = trivial
                return
            end
        end
    end
end

local function OnEncounterStart()
    encounterTrivial = nil
    ReadBossTriviality()
end

local function OnEncounterEnd(encounterID, _, _, _, success)
    if IsSecret(encounterID) or IsSecret(success) or success ~= 1 or type(encounterID) ~= "number" then
        return
    end
    local trivial = encounterTrivial
    encounterTrivial = nil
    local me = OwnChar()
    if not me then
        return
    end
    local now = Clock()
    if lastEncounter[encounterID] and now - lastEncounter[encounterID] < 30 then
        return
    end
    local instanceType = InstanceType()
    local R = SB.RULES
    local info = ns.NPCs and ns.NPCs.encounters and ns.NPCs.encounters[encounterID]

    if instanceType == "raid" then
        local total, guild, _, names = GroupInfo("roster")
        if trivial ~= true and ShareReached(total, guild, R.raidShare) then
            lastEncounter[encounterID] = now
            -- Der Kill zählt für alle Gildenmitglieder, die dabei waren (auch ohne Addon)
            local credited = { [me] = true }
            AddPoints(me, "raid", R.points.raid, 1, nil, true)
            for _, name in ipairs(names) do
                if not credited[name] then
                    credited[name] = true
                    AddPoints(name, "raid", R.points.raid, 1, nil, true)
                end
            end
            if ns.Chronicle and type(ns.Chronicle.OnRaidBossKill) == "function" then
                local cNames = { me }
                for _, nm in ipairs(names) do
                    if nm ~= me then
                        cNames[#cNames + 1] = nm
                    end
                end
                pcall(ns.Chronicle.OnRaidBossKill, ns.Chronicle, encounterID, info, cNames)
            end
            ns:NotifySyncUpdated()
        end
    elseif instanceType == "party" then
        local _, guild, levelOk = GroupInfo()
        if levelOk and trivial ~= true and guild >= R.dungeonMinGuild then
            lastEncounter[encounterID] = now
            AddPoints(me, "dungeon", R.points.dungeon)
        end
    elseif instanceType == "none" and info and info.kind == "world" then
        local total, guild, levelOk = GroupInfo("zone")
        if levelOk and trivial ~= true and ShareReached(total, guild, R.worldShare) then
            lastEncounter[encounterID] = now
            AddPoints(me, "world", R.points.world)
        end
    end
end

local questLevelsPending = false

local function UpdateQuestLevels()
    local function Put(questId, level)
        questId = tonumber(questId)
        level = tonumber(level)
        if questId and questId > 0 and level and level > 0 then
            questLevels[questId] = level
        end
    end
    pcall(function()
        if type(C_QuestLog) == "table" and type(C_QuestLog.GetNumQuestLogEntries) == "function"
            and type(C_QuestLog.GetInfo) == "function" then
            for i = 1, (C_QuestLog.GetNumQuestLogEntries() or 0) do
                local info = C_QuestLog.GetInfo(i)
                if type(info) == "table" and not info.isHeader then
                    Put(info.questID, info.level)
                end
            end
        elseif type(GetNumQuestLogEntries) == "function" and type(GetQuestLogTitle) == "function" then
            for i = 1, (GetNumQuestLogEntries() or 0) do
                local _, level, _, isHeader, _, _, _, questId = GetQuestLogTitle(i)
                if not isHeader then
                    Put(questId, level)
                end
            end
        end
    end)
end

local function ScheduleQuestLevels()
    if questLevelsPending then
        return
    end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        questLevelsPending = true
        C_Timer.After(1.0, function()
            questLevelsPending = false
            UpdateQuestLevels()
        end)
    else
        UpdateQuestLevels()
    end
end

local function OnQuestTurnedIn(questId)
    local me = OwnChar()
    if not me or InstanceType() ~= "none" then
        return
    end
    local R = SB.RULES
    -- Questlevel muss bekannt und für den Spieler nicht grau sein
    local level = questLevels[tonumber(questId) or 0]
    local myLevel = ReadLevel("player")
    if not level or not myLevel or level <= GrayLevel(myLevel) then
        return
    end
    local _, guild, levelOk = GroupInfo("zone")
    if not levelOk or guild < R.openWorldMinGuild then
        return
    end
    AddPoints(me, "open", Scale(R.points.quest, math.min(1, level / R.maxLevel)))
end

local function RememberKill(guid)
    killedGuids[guid] = true
    killedOrder[#killedOrder + 1] = guid
    if #killedOrder > 200 then
        local old = table.remove(killedOrder, 1)
        killedGuids[old] = nil
    end
end

-- Klassifizierung (elite/rare/...) wird am lebenden Gegner gelesen und je GUID gemerkt.
-- Außerhalb von Instanzen sind die Einheiten lesbar; secret-Werte werden verworfen.
local classByGuid = {}
local trivialByGuid = {}
local classOrder = {}

local function CacheUnit(unit)
    if type(UnitGUID) ~= "function" or type(UnitClassification) ~= "function" then
        return
    end
    local okG, guid = pcall(UnitGUID, unit)
    if not okG or type(guid) ~= "string" or IsSecret(guid) or classByGuid[guid] then
        return
    end
    if not guid:find("^Creature") and not guid:find("^Vehicle") then
        return
    end
    local okC, class = pcall(UnitClassification, unit)
    if not okC or type(class) ~= "string" or IsSecret(class) then
        return
    end
    classByGuid[guid] = class
    if type(UnitIsTrivial) == "function" then
        local okT, trivial = pcall(UnitIsTrivial, unit)
        if okT and type(trivial) == "boolean" and not IsSecret(trivial) then
            trivialByGuid[guid] = trivial
        end
    end
    classOrder[#classOrder + 1] = guid
    if #classOrder > 300 then
        local old = table.remove(classOrder, 1)
        classByGuid[old] = nil
        trivialByGuid[old] = nil
    end
end

local function ReadClass(guid)
    if not classByGuid[guid] then
        for _, unit in ipairs({ "target", "focus", "mouseover" }) do
            local ok, g = pcall(UnitGUID, unit)
            if ok and g == guid then
                CacheUnit(unit)
            end
        end
    end
    return classByGuid[guid]
end

local function OnUnitSeen(unit)
    if InstanceType() == "none" and unit then
        CacheUnit(unit)
    end
end

-- PARTY_KILL (Angreifer-GUID, Ziel-GUID): nur außerhalb von Instanzen lesbar.
local function OnPartyKill(_, targetGuid)
    if IsSecret(targetGuid) or type(targetGuid) ~= "string" or killedGuids[targetGuid] then
        return
    end
    if not targetGuid:find("^Creature") and not targetGuid:find("^Vehicle") then
        return
    end
    local me = OwnChar()
    if not me or InstanceType() ~= "none" then
        return
    end
    local R = SB.RULES
    local _, guild, levelOk = GroupInfo("zone")
    if not levelOk or guild < R.openWorldMinGuild then
        return
    end
    local npcId = tonumber((select(6, strsplit("-", targetGuid))))
    local rares = ns.NPCs and ns.NPCs.rares
    local rare = npcId and rares and rares[npcId]
    local class = ReadClass(targetGuid)
    local trivial = trivialByGuid[targetGuid]
    classByGuid[targetGuid] = nil
    trivialByGuid[targetGuid] = nil
    if class == "worldboss" or trivial ~= false then
        return -- Weltbosse zählen über die Begegnung; graue oder nicht lesbare Gegner zählen nicht
    end
    if (rare and rare.client ~= "tbc") or class == "rare" or class == "rareelite" then
        RememberKill(targetGuid)
        AddPoints(me, "open", R.points.rare)
    elseif class == "elite" then
        RememberKill(targetGuid)
        AddPoints(me, "open", R.points.elite)
    end
end

------------------------------------------------------------------------
-- Schatztruhen (Zählweise wie AchievementsClassic)
-- Nur Truhen aus der Liste ns.Chests (Chests.lua), nur Welt (außerhalb von Instanzen) und Dungeons,
-- Lootquelle muss ein reines GameObject sein, kein Angeln. Gezählt wird erst, wenn wirklich
-- etwas aus dem Lootfenster genommen wurde. Dieselbe Truhe zählt 60 Sekunden lang nur einmal.
------------------------------------------------------------------------
local pendingChest = nil
local chestCounted = {}
local CHEST_DEDUPE = 60

local function ChestContext()
    local inInstance, instanceType = false, nil
    if type(IsInInstance) == "function" then
        local ok, a, c = pcall(IsInInstance)
        if ok then
            inInstance, instanceType = a, c
        end
    end
    if not inInstance or instanceType == "none" then
        return true
    end
    return instanceType == "party" -- Raids, Arenen und Schlachtfelder zählen nicht
end

local function LootSourceGameObject()
    if type(GetLootSourceInfo) ~= "function" or type(GetNumLootItems) ~= "function" then
        return nil
    end
    local firstGameObject, sawOther = nil, false
    for slot = 1, (GetNumLootItems() or 0) do
        local values = { GetLootSourceInfo(slot) }
        for i = 1, #values, 2 do
            local guid = values[i]
            if type(guid) == "string" and not IsSecret(guid) and guid ~= "" then
                if guid:find("^GameObject") then
                    firstGameObject = firstGameObject or guid
                else
                    sawOther = true
                end
            end
        end
    end
    if sawOther then
        return nil
    end
    return firstGameObject
end

local function OnLootOpened()
    pendingChest = nil
    if not ChestContext() or not OwnChar() then
        return
    end
    if type(IsFishingLoot) == "function" and IsFishingLoot() then
        return
    end
    local ok, guid = pcall(LootSourceGameObject)
    if not ok or not guid then
        return
    end
    local entry = tonumber(guid:match("^GameObject%-%d+%-%d+%-%d+%-%d+%-(%d+)%-"))
    local chests = ns.Chests
    if not entry or not chests or not chests[entry] then
        return
    end
    local now = Now()
    local last = chestCounted[guid]
    if last and now - last <= CHEST_DEDUPE then
        return
    end
    pendingChest = { guid = guid, time = Clock() }
end

local function CountPendingChest()
    local pending = pendingChest
    if not pending or Clock() - pending.time > 10 then
        pendingChest = nil
        return
    end
    pendingChest = nil
    local me = OwnChar()
    if not me then
        return
    end
    chestCounted[pending.guid] = Now()
    AddPoints(me, nil, nil, nil, 1)
end

local function OnLootClosed()
    if pendingChest then
        local token = pendingChest
        if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
            C_Timer.After(0.5, function()
                if pendingChest == token then
                    pendingChest = nil
                end
            end)
        else
            pendingChest = nil
        end
    end
end

-- Eigene Beutemeldung? Bei nicht lesbarem Text gilt sie als eigen, da nur nach dem Öffnen einer Truhe geprüft wird.
local function OnChatLoot(message)
    if not pendingChest then
        return
    end
    local ok, own = pcall(function()
        if type(message) ~= "string" then
            return true
        end
        local pattern = LOOT_ITEM_SELF
        if type(pattern) ~= "string" then
            return false
        end
        pattern = "^" .. pattern:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", ".+") .. "$"
        return message:match(pattern) ~= nil
    end)
    if not ok or own then
        CountPendingChest()
    end
end

local function OnPvpMatchComplete(winner)
    local me = OwnChar()
    if not me or InstanceType() ~= "pvp" then
        return
    end
    local now = Clock()
    if now - lastPvp < 60 then
        return
    end
    local R = SB.RULES
    local total, guild = GroupInfo()
    if not ShareReached(total, guild, R.pvpShare) then
        return
    end
    local faction = type(UnitFactionGroup) == "function" and UnitFactionGroup("player") or nil
    local mine = (faction == "Horde" and 0) or (faction == "Alliance" and 1) or nil
    if mine == nil or (winner ~= 0 and winner ~= 1) then
        return
    end
    lastPvp = now
    if winner == mine then
        AddPoints(me, "pvp", R.points.pvpWin)
    else
        AddPoints(me, "pvp", R.points.pvpLoss)
    end
end

local eventFrame

local function StartEvents()
    eventFrame = CreateFrame("Frame")
    for _, event in ipairs({
        "ENCOUNTER_START", "ENCOUNTER_END", "PARTY_KILL", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE",
        "QUEST_ACCEPTED", "PVP_MATCH_COMPLETE", "PLAYER_ENTERING_WORLD",
        "LOOT_OPENED", "LOOT_CLOSED", "LOOT_SLOT_CLEARED", "CHAT_MSG_LOOT", "CHAT_MSG_MONEY",
        "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "UPDATE_MOUSEOVER_UNIT", "NAME_PLATE_UNIT_ADDED",
    }) do
        pcall(eventFrame.RegisterEvent, eventFrame, event)
    end
    eventFrame:SetScript("OnEvent", function(_, event, ...)
        if event == "ENCOUNTER_START" then
            OnEncounterStart()
        elseif event == "ENCOUNTER_END" then
            OnEncounterEnd(...)
        elseif event == "PARTY_KILL" then
            OnPartyKill(...)
        elseif event == "LOOT_OPENED" then
            OnLootOpened()
        elseif event == "LOOT_CLOSED" then
            OnLootClosed()
        elseif event == "LOOT_SLOT_CLEARED" or event == "CHAT_MSG_MONEY" then
            CountPendingChest()
        elseif event == "CHAT_MSG_LOOT" then
            OnChatLoot(...)
        elseif event == "PLAYER_TARGET_CHANGED" then
            OnUnitSeen("target")
        elseif event == "PLAYER_FOCUS_CHANGED" then
            OnUnitSeen("focus")
        elseif event == "UPDATE_MOUSEOVER_UNIT" then
            OnUnitSeen("mouseover")
        elseif event == "NAME_PLATE_UNIT_ADDED" then
            OnUnitSeen((...))
        elseif event == "QUEST_TURNED_IN" then
            OnQuestTurnedIn(...)
        elseif event == "QUEST_LOG_UPDATE" then
            ScheduleQuestLevels()
        elseif event == "QUEST_ACCEPTED" or event == "PLAYER_ENTERING_WORLD" then
            UpdateQuestLevels()
        elseif event == "PVP_MATCH_COMPLETE" then
            OnPvpMatchComplete(...)
        end
    end)

    ns:RegisterRosterListener(function()
        PurgeNonMembers()
    end)
end

------------------------------------------------------------------------
-- Auswertung für die Anzeige
------------------------------------------------------------------------

-- Jeder Charakter zählt für sich (Twinks werden nicht dem Main zugerechnet).
local function BuildCharMap()
    local map = {}
    local roster = ns:GetRoster()
    if roster and roster.loaded then
        for name in pairs(roster.set) do
            map[name] = {
                main = name,
                class = roster.class and roster.class[name],
                isOnline = roster.online and roster.online[name] == true,
            }
        end
    end
    return map
end

local function PeriodMatches(mk, mode, year, month)
    if mode == "month" then
        return mk == MonthKey(year, month)
    elseif mode == "year" then
        return math.floor(mk / 100) == year
    end
    return true
end

-- Liefert sortierte Zeilen { item, value, cats } für Teil-Tab, Modus und Zeitraum
local function Aggregate(sub, mode, year, month)
    local store = GetStore()
    local map = BuildCharMap()
    local byItem = {}

    local function Entry(item)
        local e = byItem[item]
        if not e then
            e = { item = item, value = 0, cats = {} }
            byItem[item] = e
        end
        return e
    end

    if store then
        for name, months in pairs(store.chars) do
            local item = map[name]
            if item then
                for mk, rec in pairs(months) do
                    if type(rec) == "table" and PeriodMatches(mk, mode, year, month) then
                        if sub == "chest" then
                            local count = rec.t or 0
                            if count > 0 then
                                local e = Entry(item)
                                e.value = e.value + count
                            end
                        elseif sub == "raid" then
                            local count = rec.k or 0
                            if count > 0 then
                                local e = Entry(item)
                                e.value = e.value + count
                            end
                        else
                            local e = Entry(item)
                            for _, cat in ipairs(CATEGORIES) do
                                local v = rec[cat.key] or 0
                                if v > 0 then
                                    e.cats[cat.key] = (e.cats[cat.key] or 0) + v
                                    e.value = e.value + v
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    local rows = {}
    for _, e in pairs(byItem) do
        if e.value > 0 then
            rows[#rows + 1] = e
        end
    end
    table.sort(rows, function(a, b)
        if a.value ~= b.value then
            return a.value > b.value
        end
        return ns:LowerUTF8(a.item.main) < ns:LowerUTF8(b.item.main)
    end)
    return rows
end

-- Monate mit Daten (absteigend), nur Schlüssel
local function CollectMonths()
    local store = GetStore()
    local set = {}
    if store then
        for _, months in pairs(store.chars) do
            for mk in pairs(months) do
                set[mk] = true
            end
        end
    end
    local list = {}
    for mk in pairs(set) do
        list[#list + 1] = mk
    end
    table.sort(list, function(a, b) return a > b end)
    return list
end

local function CollectYears()
    local seen, list = {}, {}
    for _, mk in ipairs(CollectMonths()) do
        local y = math.floor(mk / 100)
        if not seen[y] then
            seen[y] = true
            list[#list + 1] = y
        end
    end
    return list
end

------------------------------------------------------------------------
-- Oberfläche
------------------------------------------------------------------------
local ROW_HEIGHT = 26
local WHITE = "Interface\\Buttons\\WHITE8x8"
local GAP = 8
local COIN_TEXTURES = {
    [1] = "Interface\\MoneyFrame\\UI-GoldIcon",
    [2] = "Interface\\MoneyFrame\\UI-SilverIcon",
    [3] = "Interface\\MoneyFrame\\UI-CopperIcon",
}

local rootFrame, noteText, descText
local subButtons = {}
local panels = {}
local currentRootWidth = 854

local state = { sub = "guild" }

local SUB_DESCRIPTIONS = {
    guild = "Punkte für gemeinsame Aktivitäten: Bosse (Dungeons, Raids), Elites, Rares, Quests und Schlachtfelder, je Charakter.",
    raid = "Boss-Kills in Schlachtzügen mit mindestens 80 % Gildenmitgliedern, je Charakter.",
    chest = "Geplünderte Schatztruhen in der offenen Welt und in Dungeons, je Charakter.",
    keys = "Gesammelte Instanz- und Raid-Schlüssel je Charakter (gewichtet nach Kategorie, max. 22 Punkte). Schurken-Schlossknacken zählt nicht zur Wertung.",
    gearscore = "Aktueller BiS-Readiness-Score (0–10.000) je Charakter für die aktuelle Raid-Phase: Phase 1 (T1), live über das Addon abgeglichen.",
}

local SUBS = {
    { key = "guild", label = "Gildenscore", width = 120 },
    { key = "raid", label = "Raidscore", width = 110 },
    { key = "chest", label = "Schatzjäger", width = 120 },
    { key = "keys", label = "Schlüsselmeister", width = 134 },
    { key = "gearscore", label = "GearScore", width = 110 },
}

local gearUI = { classFilter = nil, rowPool = {}, rowCount = 0 }
local keyUI = { classFilter = nil, rowPool = {}, rowCount = 0 }

local function StyleTabLike(btn, active)
    if active then
        btn.bg:SetVertexColor(0.30, 0.34, 0.31, 1)
        btn.bar:SetHeight(3)
        btn.bar:SetVertexColor(0.66, 0.70, 0.58, 1)
        btn.label:SetTextColor(0.93, 0.94, 0.89)
    else
        btn.bg:SetVertexColor(0.14, 0.17, 0.16, 1)
        btn.bar:SetHeight(ns:PixelSize(btn.bar))
        btn.bar:SetVertexColor(0.29, 0.33, 0.31, 0.80)
        btn.label:SetTextColor(0.64, 0.67, 0.60)
    end
end

local function CreateTabLikeButton(parent, text, width, height)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(width, height or 24)
    btn:RegisterForClicks("LeftButtonUp")

    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetTexture(WHITE)
    btn.bg:SetAllPoints(btn)

    local function Edge()
        local t = btn:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE)
        t:SetVertexColor(0.29, 0.33, 0.31, 0.80)
        return t
    end
    local top = Edge()
    local px = ns:PixelSize(top)
    top:SetHeight(px)
    top:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    local left = Edge()
    left:SetWidth(px)
    left:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    local right = Edge()
    right:SetWidth(px)
    right:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    btn.bar = btn:CreateTexture(nil, "BORDER")
    btn.bar:SetTexture(WHITE)
    btn.bar:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    btn.bar:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(1, 1, 1, 0.08)
    hl:SetAllPoints(btn)

    btn.label = btn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    btn.label:SetPoint("CENTER", btn, "CENTER", 0, 0)
    btn.label:SetText(text)
    return btn
end

local function MonthKeyString(mk)
    local y, m = SplitMonthKey(mk)
    return string.format("%d-%02d", y, m)
end

local function MonthOptions()
    local cy, cm = CurrentYearMonth()
    local current = MonthKey(cy, cm)
    local options = {}
    for _, mk in ipairs(CollectMonths()) do
        if mk ~= current then
            local y, m = SplitMonthKey(mk)
            options[#options + 1] = { key = MonthKeyString(mk), label = string.format("%s %d", MONTH_NAMES[m], y) }
        end
    end
    return options
end

local function YearOptions()
    local cy = CurrentYearMonth()
    local options = {}
    for _, y in ipairs(CollectYears()) do
        if y ~= cy then
            options[#options + 1] = { key = tostring(y), label = tostring(y) }
        end
    end
    return options
end

local function GetRow(panel, index)
    local row = panel.rowPool[index]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, panel.scrollChild)
    row:SetHeight(ROW_HEIGHT)
    row:RegisterForClicks("LeftButtonUp")

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture(WHITE)
    row.bg:SetAllPoints(row)

    row.hl = row:CreateTexture(nil, "HIGHLIGHT")
    row.hl:SetTexture(WHITE)
    row.hl:SetVertexColor(0.66, 0.70, 0.58, 0.14)
    row.hl:SetAllPoints(row)

    row.sep = row:CreateTexture(nil, "ARTWORK")
    row.sep:SetTexture(WHITE)
    row.sep:SetVertexColor(0.55, 0.60, 0.52, 0.28)
    row.sep:SetHeight(ns:PixelSize(row.sep))
    row.sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    row.sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

    row.rankText = row:CreateFontString(nil, "OVERLAY", "AeternumGameFontNormal")
    row.rankText:SetPoint("LEFT", row, "LEFT", 4, 0)
    row.rankText:SetWidth(24)
    row.rankText:SetJustifyH("CENTER")

    -- Platz 1 bis 3: Gold-, Silber- und Kupfermünze des Spiels, die Zahl liegt darüber
    row.coin = row:CreateTexture(nil, "ARTWORK")
    row.coin:SetSize(20, 20)
    row.coin:SetPoint("CENTER", row.rankText, "CENTER", 0, 0)
    row.coin:Hide()

    row.valueText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.valueText:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    row.valueText:SetWidth(58)
    row.valueText:SetJustifyH("RIGHT")

    row.nameText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.nameText:SetPoint("LEFT", row.rankText, "RIGHT", 2, 0)
    row.nameText:SetPoint("RIGHT", row.valueText, "LEFT", -4, 0)
    row.nameText:SetJustifyH("LEFT")
    row.nameText:SetWordWrap(false)

    row:SetScript("OnClick", function(self)
        if state.sub ~= "guild" or not self.mainName then
            return
        end
        panel.expanded = (panel.expanded ~= self.mainName) and self.mainName or nil
        panel.Refresh()
    end)

    panel.rowPool[index] = row
    return row
end

-- Zeitraum des Panels: Auswahl (year/month) oder aktueller Zeitraum
local function PanelPeriod(panel)
    local cy, cm = CurrentYearMonth()
    if panel.mode == "month" then
        return panel.selYear or cy, panel.selMonth or cm
    elseif panel.mode == "year" then
        return panel.selYear or cy, cm
    end
    return cy, cm
end

local function PanelTitle(panel)
    local y, m = PanelPeriod(panel)
    if panel.mode == "month" then
        return string.format("Monat · %s %d", MONTH_SHORT[m], y)
    elseif panel.mode == "year" then
        return string.format("Jahr · %d", y)
    end
    return "Gesamt"
end

local function RefreshPanel(panel)
    local year, month = PanelPeriod(panel)
    local rows = Aggregate(state.sub, panel.mode, year, month)
    panel.rowCount = #rows
    panel.title:SetText(PanelTitle(panel))
    panel.valueHeader:SetText(state.sub == "raid" and "Kills" or (state.sub == "chest" and "Truhen" or "Punkte"))

    if panel.dropdown then
        if panel.mode == "month" then
            panel.dropdown:SetValue(panel.selYear and MonthKeyString(MonthKey(panel.selYear, panel.selMonth)) or nil)
        else
            panel.dropdown:SetValue(panel.selYear and tostring(panel.selYear) or nil)
        end
    end

    local displayed = 0
    local function Fill(row, rank, name, value, r, g, b, alpha, sub)
        displayed = displayed + 1
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", panel.scrollChild, "TOPLEFT", 0, -(displayed - 1) * ROW_HEIGHT)
        row:SetPoint("TOPRIGHT", panel.scrollChild, "TOPRIGHT", 0, -(displayed - 1) * ROW_HEIGHT)
        row.rankText:SetText(rank)
        local place = tonumber(rank)
        local coin = (not sub and place) and COIN_TEXTURES[place] or nil
        if coin then
            row.coin:SetTexture(coin)
            row.coin:Show()
            row.rankText:SetTextColor(0.12, 0.08, 0.02)
        else
            row.coin:Hide()
            row.rankText:SetTextColor(0.55, 0.59, 0.50)
        end
        row.nameText:SetText(name)
        row.nameText:SetTextColor(r, g, b)
        row.nameText:SetAlpha(alpha)
        row.valueText:SetText(value)
        row.valueText:SetTextColor(sub and 0.75 or 0.87, sub and 0.78 or 0.89, sub and 0.70 or 0.83)
        row.bg:SetVertexColor(0.66, 0.70, 0.58, sub and 0.09 or 0)
        row:Show()
    end

    local place, previousValue = 0, nil
    for position, entry in ipairs(rows) do
        -- Gleiche Punkte teilen sich den Platz, die Plätze folgen lückenlos (1, 1, 2, 3, ...)
        if entry.value ~= previousValue then
            place = place + 1
            previousValue = entry.value
        end
        local item = entry.item
        local row = GetRow(panel, displayed + 1)
        row.mainName = item.main
        local r, g, b = ns:GetClassColor(item.class, nil, 0.87, 0.89, 0.83)
        local valueText = (state.sub == "guild") and FormatPoints(entry.value) or tostring(entry.value)
        local open = state.sub == "guild" and panel.expanded == item.main
        Fill(row, tostring(place), (open and "v " or "") .. item.main, valueText, r, g, b, item.isOnline and 1 or 0.6, false)

        if open then
            for _, cat in ipairs(CATEGORIES) do
                local v = entry.cats[cat.key]
                if v and v > 0 then
                    local subRow = GetRow(panel, displayed + 1)
                    subRow.mainName = nil
                    Fill(subRow, "", cat.label, FormatPoints(v), 0.75, 0.78, 0.70, 1, true)
                end
            end
        end
    end

    for i = displayed + 1, #panel.rowPool do
        panel.rowPool[i]:Hide()
    end
    panel.scrollChild:SetHeight(math.max(1, displayed * ROW_HEIGHT))
    panel.emptyText:SetShown(#rows == 0)
end

local function RefreshGearPanel()
    if not gearUI.frame then
        return
    end
    if gearUI.classDropdown then
        gearUI.classDropdown:SetValue(gearUI.classFilter)
    end

    local S = ns.BiSScore
    if S and type(S.RefreshOwn) == "function" then
        S:RefreshOwn()
    end
    local scores = (S and type(S.GetAllScores) == "function") and S:GetAllScores() or {}
    local map = BuildCharMap()
    local rows = {}

    for name, rec in pairs(scores) do
        local item = map[name]
        if item and type(rec) == "table" then
            local pre = tonumber(rec.preraid) or 0
            local p1 = tonumber(rec.p1) or 0
            local cls = rec.class or item.class
            if (p1 > 0 or pre > 0) and (not gearUI.classFilter or cls == gearUI.classFilter) then
                rows[#rows + 1] = {
                    name = name,
                    class = cls,
                    isOnline = item.isOnline,
                    spec = rec.spec,
                    preraid = pre,
                    p1 = p1,
                    enchanted = tonumber(rec.enchanted) or 0,
                    enchantTotal = tonumber(rec.enchantTotal) or 0,
                    updatedAt = tonumber(rec.updatedAt) or 0,
                }
            end
        end
    end

    table.sort(rows, function(a, b)
        if a.p1 ~= b.p1 then
            return a.p1 > b.p1
        end
        if a.preraid ~= b.preraid then
            return a.preraid > b.preraid
        end
        return ns:LowerUTF8(a.name) < ns:LowerUTF8(b.name)
    end)

    gearUI.rowCount = #rows

    local today = type(date) == "function" and date("%Y-%m-%d", Now()) or ""
    local yesterday = type(date) == "function" and date("%Y-%m-%d", Now() - 86400) or ""
    local function ShortAge(ts)
        if not ts or ts <= 0 or type(date) ~= "function" then
            return "–"
        end
        local day = date("%Y-%m-%d", ts)
        if day == today then
            return "heute"
        elseif day == yesterday then
            return "gestern"
        end
        return date("%d.%m.", ts)
    end

    local function ClassDisplay(token)
        local names = _G.LOCALIZED_CLASS_NAMES_MALE
        if type(names) == "table" and token and names[token] then
            return names[token]
        end
        return token or ""
    end

    local place, prevScore = 0, nil
    for idx, entry in ipairs(rows) do
        if entry.p1 ~= prevScore then
            place = place + 1
            prevScore = entry.p1
        end
        local row = gearUI.rowPool[idx]
        if not row then
            row = CreateFrame("Button", nil, gearUI.scrollChild)
            row:SetHeight(ROW_HEIGHT)

            row.bg = row:CreateTexture(nil, "BACKGROUND")
            row.bg:SetTexture(WHITE)
            row.bg:SetAllPoints(row)
            row.bg:SetVertexColor(0.66, 0.70, 0.58, 0)

            row.hl = row:CreateTexture(nil, "HIGHLIGHT")
            row.hl:SetTexture(WHITE)
            row.hl:SetVertexColor(0.66, 0.70, 0.58, 0.14)
            row.hl:SetAllPoints(row)

            row.sep = row:CreateTexture(nil, "ARTWORK")
            row.sep:SetTexture(WHITE)
            row.sep:SetVertexColor(0.55, 0.60, 0.52, 0.28)
            row.sep:SetHeight(ns:PixelSize(row.sep))
            row.sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
            row.sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

            row.rankText = row:CreateFontString(nil, "OVERLAY", "AeternumGameFontNormal")
            row.rankText:SetPoint("LEFT", row, "LEFT", 4, 0)
            row.rankText:SetWidth(28)
            row.rankText:SetJustifyH("CENTER")

            row.coin = row:CreateTexture(nil, "ARTWORK")
            row.coin:SetSize(20, 20)
            row.coin:SetPoint("CENTER", row.rankText, "CENTER", 0, 0)
            row.coin:Hide()

            row.ageText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
            row.ageText:SetPoint("RIGHT", row, "RIGHT", -6, 0)
            row.ageText:SetWidth(66)
            row.ageText:SetJustifyH("RIGHT")

            row.scoreText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            row.scoreText:SetPoint("RIGHT", row.ageText, "LEFT", -8, 0)
            row.scoreText:SetWidth(84)
            row.scoreText:SetJustifyH("RIGHT")

            row.enchText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            row.enchText:SetPoint("RIGHT", row.scoreText, "LEFT", -8, 0)
            row.enchText:SetWidth(76)
            row.enchText:SetJustifyH("CENTER")

            row.specText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            row.specText:SetPoint("RIGHT", row.enchText, "LEFT", -8, 0)
            row.specText:SetWidth(130)
            row.specText:SetJustifyH("LEFT")
            row.specText:SetWordWrap(false)

            row.nameText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            row.nameText:SetPoint("LEFT", row.rankText, "RIGHT", 6, 0)
            row.nameText:SetPoint("RIGHT", row.specText, "LEFT", -8, 0)
            row.nameText:SetJustifyH("LEFT")
            row.nameText:SetWordWrap(false)

            row:SetScript("OnEnter", function(self)
                local d = self.gsEntry
                if not d or not GameTooltip then
                    return
                end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                local cr, cg, cb = ns:GetClassColor(d.class, nil, 0.93, 0.94, 0.89)
                GameTooltip:AddLine(d.name, cr, cg, cb)
                local specLabel = (S and type(S.GetSpecLabel) == "function") and S:GetSpecLabel(d.spec) or (d.spec or "")
                GameTooltip:AddLine(ClassDisplay(d.class) .. (specLabel ~= "" and (" – " .. specLabel) or ""), 0.75, 0.78, 0.70)
                GameTooltip:AddLine(" ")
                local p1Str = (S and S:FormatScore(d.p1) or tostring(d.p1)) .. " / 10.000"
                local sr, sg, sb = 0.87, 0.89, 0.83
                if S and type(S.ScoreColor) == "function" then
                    sr, sg, sb = S:ScoreColor(d.p1)
                end
                GameTooltip:AddDoubleLine("GearScore (Phase 1 / T1):", p1Str, 0.85, 0.87, 0.82, sr, sg, sb)
                if d.enchantTotal > 0 then
                    local er, eg, eb = 0.45, 0.88, 0.40
                    if d.enchanted < d.enchantTotal then
                        er, eg, eb = 0.95, 0.80, 0.30
                    end
                    GameTooltip:AddDoubleLine("Verzauberungen:", string.format("%d / %d", d.enchanted, d.enchantTotal), 0.85, 0.87, 0.82, er, eg, eb)
                end
                if d.updatedAt > 0 and type(date) == "function" then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("Stand: " .. date("%d.%m.%Y %H:%M", d.updatedAt), 0.55, 0.59, 0.50)
                end
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", function()
                if GameTooltip then
                    GameTooltip:Hide()
                end
            end)

            gearUI.rowPool[idx] = row
        end

        row.gsEntry = entry
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", gearUI.scrollChild, "TOPLEFT", 0, -(idx - 1) * ROW_HEIGHT)
        row:SetPoint("TOPRIGHT", gearUI.scrollChild, "TOPRIGHT", 0, -(idx - 1) * ROW_HEIGHT)

        row.rankText:SetText(tostring(place))
        local coin = COIN_TEXTURES[place]
        if coin then
            row.coin:SetTexture(coin)
            row.coin:Show()
            row.rankText:SetTextColor(0.12, 0.08, 0.02)
        else
            row.coin:Hide()
            row.rankText:SetTextColor(0.55, 0.59, 0.50)
        end

        local cr, cg, cb = ns:GetClassColor(entry.class, nil, 0.87, 0.89, 0.83)
        row.nameText:SetText(entry.name)
        row.nameText:SetTextColor(cr, cg, cb)
        row.nameText:SetAlpha(entry.isOnline and 1 or 0.6)

        local specLabel = (S and type(S.GetSpecLabel) == "function") and S:GetSpecLabel(entry.spec) or (entry.spec or "–")
        row.specText:SetText(specLabel)
        row.specText:SetTextColor(0.75, 0.78, 0.70)

        if entry.enchantTotal > 0 then
            row.enchText:SetText(string.format("%d / %d", entry.enchanted, entry.enchantTotal))
            if entry.enchanted >= entry.enchantTotal then
                row.enchText:SetTextColor(0.45, 0.88, 0.40)
            else
                row.enchText:SetTextColor(0.95, 0.80, 0.30)
            end
        else
            row.enchText:SetText("–")
            row.enchText:SetTextColor(0.55, 0.59, 0.50)
        end

        row.scoreText:SetText(S and S:FormatScore(entry.p1) or tostring(entry.p1))
        local sr, sg, sb = 0.87, 0.89, 0.83
        if S and type(S.ScoreColor) == "function" then
            sr, sg, sb = S:ScoreColor(entry.p1)
        end
        row.scoreText:SetTextColor(sr, sg, sb)

        row.ageText:SetText(ShortAge(entry.updatedAt))
        row.ageText:SetTextColor(0.55, 0.59, 0.50)
        row.bg:SetVertexColor(0.66, 0.70, 0.58, (idx % 2 == 0) and 0.05 or 0)
        row:Show()
    end

    for i = #rows + 1, #gearUI.rowPool do
        gearUI.rowPool[i]:Hide()
    end
    gearUI.scrollChild:SetHeight(math.max(1, #rows * ROW_HEIGHT))
    gearUI.emptyText:SetShown(#rows == 0)
end

local function BuildGearPanel(parent)
    local template = BackdropTemplateMixin and "BackdropTemplate" or nil
    local frame = CreateFrame("Frame", nil, parent, template)
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -72)
    frame:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 22)
    if type(frame.SetBackdrop) == "function" then
        frame:SetBackdrop({
            bgFile = WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        frame:SetBackdropColor(0.09, 0.11, 0.10, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(frame, 0.09, 0.11, 0.10)
        frame:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end
    frame:Hide()
    gearUI.frame = frame

    local title = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -12)
    title:SetTextColor(0.93, 0.94, 0.89)
    title:SetText("Aktuelle Raid-Phase: Phase 1 (T1)")
    gearUI.title = title

    local function ClassOptions()
        local tokens = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
        local names = _G.LOCALIZED_CLASS_NAMES_MALE
        local list = {}
        for _, tok in ipairs(tokens) do
            local lbl = (type(names) == "table" and names[tok]) or tok
            local r, g, b = ns:GetClassColor(tok, nil, 0.87, 0.89, 0.83)
            list[#list + 1] = { key = tok, label = lbl, r = r, g = g, b = b }
        end
        table.sort(list, function(a, b)
            return ns:LowerUTF8(a.label) < ns:LowerUTF8(b.label)
        end)
        return list
    end
    gearUI.classDropdown = ns.UI:CreateDropdown(frame, 150, "Alle Klassen", nil, ClassOptions, function(key)
        gearUI.classFilter = key
        RefreshGearPanel()
    end)
    gearUI.classDropdown:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -10, -7)

    local HEADER_TOP = -38
    local header = CreateFrame("Frame", nil, frame)
    header:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, HEADER_TOP)
    header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -28, HEADER_TOP)
    header:SetHeight(20)

    local function HeaderText(text, justify)
        local fs = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        fs:SetJustifyH(justify)
        fs:SetWordWrap(false)
        fs:SetText(text)
        fs:SetTextColor(0.66, 0.70, 0.58)
        return fs
    end

    local rankH = HeaderText("#", "CENTER")
    rankH:SetPoint("LEFT", header, "LEFT", 4, 0)
    rankH:SetWidth(28)

    local ageH = HeaderText("Stand", "RIGHT")
    ageH:SetPoint("RIGHT", header, "RIGHT", -6, 0)
    ageH:SetWidth(66)

    local scoreH = HeaderText("GearScore", "RIGHT")
    scoreH:SetPoint("RIGHT", ageH, "LEFT", -8, 0)
    scoreH:SetWidth(84)

    local enchH = HeaderText("Verzaub.", "CENTER")
    enchH:SetPoint("RIGHT", scoreH, "LEFT", -8, 0)
    enchH:SetWidth(76)

    local specH = HeaderText("Skillung", "LEFT")
    specH:SetPoint("RIGHT", enchH, "LEFT", -8, 0)
    specH:SetWidth(130)

    local nameH = HeaderText("Charakter", "LEFT")
    nameH:SetPoint("LEFT", rankH, "RIGHT", 6, 0)
    nameH:SetPoint("RIGHT", specH, "LEFT", -8, 0)

    local line = frame:CreateTexture(nil, "ARTWORK")
    line:SetTexture(WHITE)
    line:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    line:SetHeight(ns:PixelSize(line))
    line:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -1)
    line:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -1)

    local scroll = CreateFrame("ScrollFrame", "AeternumScoreboardGearScroll", frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, HEADER_TOP - 23)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -28, 6)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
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
    gearUI.scrollFrame = scroll

    gearUI.scrollChild = CreateFrame("Frame", nil, scroll)
    gearUI.scrollChild:SetSize(800, 1)
    scroll:SetScrollChild(gearUI.scrollChild)

    gearUI.emptyText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    gearUI.emptyText:SetPoint("CENTER", frame, "CENTER", -10, -10)
    gearUI.emptyText:SetWidth(300)
    gearUI.emptyText:SetText("Noch keine GearScore-Daten empfangen.")
    gearUI.emptyText:Hide()
end

local function RefreshKeyPanel()
    if not keyUI.frame then
        return
    end
    if keyUI.classDropdown then
        keyUI.classDropdown:SetValue(keyUI.classFilter)
    end

    local K = ns.Keys
    if K and type(K.RefreshOwn) == "function" then
        K:RefreshOwn()
    end
    local maxPts = (K and tonumber(K.MAX_POINTS)) or 22
    local maxKeys = (K and tonumber(K.MAX_KEYS)) or 13
    if keyUI.title then
        keyUI.title:SetText(string.format("Gewichtete Schlüsselwertung (max. %d Punkte · %d Schlüssel)", maxPts, maxKeys))
    end

    local records = (K and type(K.GetAllRecords) == "function") and K:GetAllRecords() or {}
    local map = BuildCharMap()
    local rows = {}

    for name, rec in pairs(records) do
        local item = map[name]
        if item and type(rec) == "table" then
            local pts, cnt = 0, 0
            if K and type(K.GetScoreFromMask) == "function" then
                pts, cnt = K:GetScoreFromMask(tonumber(rec.mask) or 0)
            end
            local cls = item.class
            local lp = (cls == "ROGUE") and (tonumber(rec.lp) or 0) or 0
            if cnt > 0 and (not keyUI.classFilter or cls == keyUI.classFilter) then
                rows[#rows + 1] = {
                    name = name,
                    class = cls,
                    isOnline = item.isOnline,
                    points = pts,
                    count = cnt,
                    lp = lp,
                    updatedAt = tonumber(rec.updatedAt) or 0,
                }
            end
        end
    end

    table.sort(rows, function(a, b)
        if a.points ~= b.points then
            return a.points > b.points
        end
        if a.count ~= b.count then
            return a.count > b.count
        end
        return ns:LowerUTF8(a.name) < ns:LowerUTF8(b.name)
    end)

    keyUI.rowCount = #rows

    local today = type(date) == "function" and date("%Y-%m-%d", Now()) or ""
    local yesterday = type(date) == "function" and date("%Y-%m-%d", Now() - 86400) or ""
    local function ShortAge(ts)
        if not ts or ts <= 0 or type(date) ~= "function" then
            return "–"
        end
        local day = date("%Y-%m-%d", ts)
        if day == today then
            return "heute"
        elseif day == yesterday then
            return "gestern"
        end
        return date("%d.%m.", ts)
    end

    local function ClassDisplay(token)
        local names = _G.LOCALIZED_CLASS_NAMES_MALE
        if type(names) == "table" and token and names[token] then
            return names[token]
        end
        return token or ""
    end

    local keyIconTex = (K and K.ICON_KEY) or "Interface\\Icons\\INV_Misc_Key_14"
    local lpIconTex = (K and K.ICON_LOCKPICK) or "Interface\\Icons\\Spell_Nature_MoonKey"

    local place, prevPts, prevCnt = 0, nil, nil
    for idx, entry in ipairs(rows) do
        if entry.points ~= prevPts or entry.count ~= prevCnt then
            place = place + 1
            prevPts = entry.points
            prevCnt = entry.count
        end
        local row = keyUI.rowPool[idx]
        if not row then
            row = CreateFrame("Button", nil, keyUI.scrollChild)
            row:SetHeight(ROW_HEIGHT)

            row.bg = row:CreateTexture(nil, "BACKGROUND")
            row.bg:SetTexture(WHITE)
            row.bg:SetAllPoints(row)
            row.bg:SetVertexColor(0.66, 0.70, 0.58, 0)

            row.hl = row:CreateTexture(nil, "HIGHLIGHT")
            row.hl:SetTexture(WHITE)
            row.hl:SetVertexColor(0.66, 0.70, 0.58, 0.14)
            row.hl:SetAllPoints(row)

            row.sep = row:CreateTexture(nil, "ARTWORK")
            row.sep:SetTexture(WHITE)
            row.sep:SetVertexColor(0.55, 0.60, 0.52, 0.28)
            row.sep:SetHeight(ns:PixelSize(row.sep))
            row.sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
            row.sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

            row.rankText = row:CreateFontString(nil, "OVERLAY", "AeternumGameFontNormal")
            row.rankText:SetPoint("LEFT", row, "LEFT", 4, 0)
            row.rankText:SetWidth(28)
            row.rankText:SetJustifyH("CENTER")

            row.coin = row:CreateTexture(nil, "ARTWORK")
            row.coin:SetSize(20, 20)
            row.coin:SetPoint("CENTER", row.rankText, "CENTER", 0, 0)
            row.coin:Hide()

            row.ageText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
            row.ageText:SetPoint("RIGHT", row, "RIGHT", -6, 0)
            row.ageText:SetWidth(66)
            row.ageText:SetJustifyH("RIGHT")

            row.pointsText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            row.pointsText:SetPoint("RIGHT", row.ageText, "LEFT", -8, 0)
            row.pointsText:SetWidth(76)
            row.pointsText:SetJustifyH("RIGHT")

            row.lpText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            row.lpText:SetPoint("RIGHT", row.pointsText, "LEFT", -8, 0)
            row.lpText:SetWidth(104)
            row.lpText:SetJustifyH("CENTER")

            row.keysText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            row.keysText:SetPoint("RIGHT", row.lpText, "LEFT", -8, 0)
            row.keysText:SetWidth(78)
            row.keysText:SetJustifyH("CENTER")

            row.nameText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            row.nameText:SetPoint("LEFT", row.rankText, "RIGHT", 6, 0)
            row.nameText:SetPoint("RIGHT", row.keysText, "LEFT", -8, 0)
            row.nameText:SetJustifyH("LEFT")
            row.nameText:SetWordWrap(false)

            row:SetScript("OnEnter", function(self)
                local d = self.keyEntry
                if not d or not GameTooltip then
                    return
                end
                local KM = ns.Keys
                local mPts = (KM and tonumber(KM.MAX_POINTS)) or 22
                local mKeys = (KM and tonumber(KM.MAX_KEYS)) or 13
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                local cr, cg, cb = ns:GetClassColor(d.class, nil, 0.93, 0.94, 0.89)
                GameTooltip:AddLine(d.name, cr, cg, cb)
                GameTooltip:AddLine(ClassDisplay(d.class), 0.75, 0.78, 0.70)
                GameTooltip:AddLine(" ")
                GameTooltip:AddDoubleLine("Punkte:", string.format("%d / %d", d.points, mPts), 0.85, 0.87, 0.82, 1, 0.82, 0.25)
                GameTooltip:AddDoubleLine("Schlüssel:", string.format("%d / %d", d.count, mKeys), 0.85, 0.87, 0.82, 0.90, 0.92, 0.86)
                local info = (KM and type(KM.GetOwnedKeys) == "function") and KM:GetOwnedKeys(d.name) or nil
                if info and info.owned and #info.owned > 0 then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("Besessene Schlüssel:", 0.66, 0.70, 0.58)
                    for _, def in ipairs(info.owned) do
                        GameTooltip:AddDoubleLine(def.name .. " (" .. def.short .. ")", string.format("+%d Pkt", def.points or 1), 0.90, 0.92, 0.86, 0.95, 0.82, 0.35)
                    end
                end
                if d.lp > 0 then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddDoubleLine("Schlossknacken (informativ):", tostring(d.lp), 0.85, 0.87, 0.82, 0.95, 0.78, 0.35)
                    GameTooltip:AddLine("Zählt nicht zur Schlüsselmeister-Wertung.", 0.55, 0.59, 0.50)
                    if info and info.lockpickDoors and #info.lockpickDoors > 0 then
                        local names = {}
                        for _, def in ipairs(info.lockpickDoors) do
                            names[#names + 1] = def.short
                        end
                        GameTooltip:AddLine("Knackbar: " .. table.concat(names, ", "), 0.75, 0.78, 0.70, true)
                    end
                end
                if d.updatedAt > 0 and type(date) == "function" then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("Stand: " .. date("%d.%m.%Y %H:%M", d.updatedAt), 0.55, 0.59, 0.50)
                end
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", function()
                if GameTooltip then
                    GameTooltip:Hide()
                end
            end)

            keyUI.rowPool[idx] = row
        end

        row.keyEntry = entry
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", keyUI.scrollChild, "TOPLEFT", 0, -(idx - 1) * ROW_HEIGHT)
        row:SetPoint("TOPRIGHT", keyUI.scrollChild, "TOPRIGHT", 0, -(idx - 1) * ROW_HEIGHT)

        row.rankText:SetText(tostring(place))
        local coin = COIN_TEXTURES[place]
        if coin then
            row.coin:SetTexture(coin)
            row.coin:Show()
            row.rankText:SetTextColor(0.12, 0.08, 0.02)
        else
            row.coin:Hide()
            row.rankText:SetTextColor(0.55, 0.59, 0.50)
        end

        local cr, cg, cb = ns:GetClassColor(entry.class, nil, 0.87, 0.89, 0.83)
        row.nameText:SetText(entry.name)
        row.nameText:SetTextColor(cr, cg, cb)
        row.nameText:SetAlpha(entry.isOnline and 1 or 0.6)

        row.keysText:SetText(string.format("|T%s:14:14:0:0:64:64:4:60:4:60|t %d / %d", keyIconTex, entry.count, maxKeys))
        row.keysText:SetTextColor(0.90, 0.92, 0.86)

        if entry.lp > 0 then
            row.lpText:SetText(string.format("|T%s:14:14:0:0:64:64:4:60:4:60|t %d", lpIconTex, entry.lp))
            row.lpText:SetTextColor(0.95, 0.78, 0.35)
        else
            row.lpText:SetText("–")
            row.lpText:SetTextColor(0.55, 0.59, 0.50)
        end

        row.pointsText:SetText(string.format("%d / %d", entry.points, maxPts))
        local ratio = maxPts > 0 and (entry.points / maxPts) or 0
        if ratio >= 0.75 then
            row.pointsText:SetTextColor(1, 0.82, 0.25)
        elseif ratio >= 0.40 then
            row.pointsText:SetTextColor(0.50, 0.88, 0.45)
        else
            row.pointsText:SetTextColor(0.87, 0.89, 0.83)
        end

        row.ageText:SetText(ShortAge(entry.updatedAt))
        row.ageText:SetTextColor(0.55, 0.59, 0.50)
        row.bg:SetVertexColor(0.66, 0.70, 0.58, (idx % 2 == 0) and 0.05 or 0)
        row:Show()
    end

    for i = #rows + 1, #keyUI.rowPool do
        keyUI.rowPool[i]:Hide()
    end
    keyUI.scrollChild:SetHeight(math.max(1, #rows * ROW_HEIGHT))
    keyUI.emptyText:SetShown(#rows == 0)
end

local function BuildKeyPanel(parent)
    local template = BackdropTemplateMixin and "BackdropTemplate" or nil
    local frame = CreateFrame("Frame", nil, parent, template)
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -72)
    frame:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 22)
    if type(frame.SetBackdrop) == "function" then
        frame:SetBackdrop({
            bgFile = WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        frame:SetBackdropColor(0.09, 0.11, 0.10, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(frame, 0.09, 0.11, 0.10)
        frame:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end
    frame:Hide()
    keyUI.frame = frame

    local maxPts = (ns.Keys and tonumber(ns.Keys.MAX_POINTS)) or 22
    local maxKeys = (ns.Keys and tonumber(ns.Keys.MAX_KEYS)) or 13
    local title = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -12)
    title:SetTextColor(0.93, 0.94, 0.89)
    title:SetText(string.format("Gewichtete Schlüsselwertung (max. %d Punkte · %d Schlüssel)", maxPts, maxKeys))
    keyUI.title = title

    local function ClassOptions()
        local tokens = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
        local names = _G.LOCALIZED_CLASS_NAMES_MALE
        local list = {}
        for _, tok in ipairs(tokens) do
            local lbl = (type(names) == "table" and names[tok]) or tok
            local r, g, b = ns:GetClassColor(tok, nil, 0.87, 0.89, 0.83)
            list[#list + 1] = { key = tok, label = lbl, r = r, g = g, b = b }
        end
        table.sort(list, function(a, b)
            return ns:LowerUTF8(a.label) < ns:LowerUTF8(b.label)
        end)
        return list
    end
    keyUI.classDropdown = ns.UI:CreateDropdown(frame, 150, "Alle Klassen", nil, ClassOptions, function(key)
        keyUI.classFilter = key
        RefreshKeyPanel()
    end)
    keyUI.classDropdown:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -10, -7)

    local HEADER_TOP = -38
    local header = CreateFrame("Frame", nil, frame)
    header:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, HEADER_TOP)
    header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -28, HEADER_TOP)
    header:SetHeight(20)

    local function HeaderText(text, justify)
        local fs = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        fs:SetJustifyH(justify)
        fs:SetWordWrap(false)
        fs:SetText(text)
        fs:SetTextColor(0.66, 0.70, 0.58)
        return fs
    end

    local rankH = HeaderText("#", "CENTER")
    rankH:SetPoint("LEFT", header, "LEFT", 4, 0)
    rankH:SetWidth(28)

    local ageH = HeaderText("Stand", "RIGHT")
    ageH:SetPoint("RIGHT", header, "RIGHT", -6, 0)
    ageH:SetWidth(66)

    local ptsH = HeaderText("Punkte", "RIGHT")
    ptsH:SetPoint("RIGHT", ageH, "LEFT", -8, 0)
    ptsH:SetWidth(76)

    local lpH = HeaderText("Schlossknacken", "CENTER")
    lpH:SetPoint("RIGHT", ptsH, "LEFT", -8, 0)
    lpH:SetWidth(104)

    local keysH = HeaderText("Schlüssel", "CENTER")
    keysH:SetPoint("RIGHT", lpH, "LEFT", -8, 0)
    keysH:SetWidth(78)

    local nameH = HeaderText("Charakter", "LEFT")
    nameH:SetPoint("LEFT", rankH, "RIGHT", 6, 0)
    nameH:SetPoint("RIGHT", keysH, "LEFT", -8, 0)

    local line = frame:CreateTexture(nil, "ARTWORK")
    line:SetTexture(WHITE)
    line:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    line:SetHeight(ns:PixelSize(line))
    line:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -1)
    line:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -1)

    local scroll = CreateFrame("ScrollFrame", "AeternumScoreboardKeyScroll", frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, HEADER_TOP - 23)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -28, 6)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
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
    keyUI.scrollFrame = scroll

    keyUI.scrollChild = CreateFrame("Frame", nil, scroll)
    keyUI.scrollChild:SetSize(800, 1)
    scroll:SetScrollChild(keyUI.scrollChild)

    keyUI.emptyText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    keyUI.emptyText:SetPoint("CENTER", frame, "CENTER", -10, -10)
    keyUI.emptyText:SetWidth(300)
    keyUI.emptyText:SetText("Noch keine Schlüssel-Daten empfangen.")
    keyUI.emptyText:Hide()
end

local function RefreshList()
    if not rootFrame then
        return
    end
    for _, btn in ipairs(subButtons) do
        StyleTabLike(btn, btn.key == state.sub)
    end
    if SB.Info then
        SB.Info.Refresh()
    end
    local isGS = (state.sub == "gearscore")
    local isKeys = (state.sub == "keys")
    local isMulti = (not isGS and not isKeys)
    for _, panel in ipairs(panels) do
        panel.frame:SetShown(isMulti)
        if isMulti then
            RefreshPanel(panel)
        end
    end
    if gearUI.frame then
        gearUI.frame:SetShown(isGS)
        if isGS then
            RefreshGearPanel()
        end
    end
    if keyUI.frame then
        keyUI.frame:SetShown(isKeys)
        if isKeys then
            RefreshKeyPanel()
        end
    end
    descText:SetText(SUB_DESCRIPTIONS[state.sub] or "")
    if state.sub == "raid" then
        noteText:SetText("Gezählte Raid-Bosskills je Charakter (live über das Addon erfasst).")
    elseif state.sub == "chest" then
        noteText:SetText("Geplünderte Schatztruhen je Charakter, gezählt wie in AchievementsClassic.")
    elseif isKeys then
        noteText:SetText("Gewertet werden nur tatsächlich besessene Schlüssel (Taschen, Schlüsselbund, angelegt & Bank). Mauszeiger über eine Zeile zeigt Details.")
    elseif isGS then
        noteText:SetText("Bewertet nach aktueller Raid-Phase: Phase 1 (T1). Zeigt Gildenmitglieder mit aktuellem Aeternum-Addon.")
    else
        noteText:SetText("Klick auf eine Zeile zeigt die Aufschlüsselung nach Kategorie.")
    end
    if ns.UI and type(ns.UI.SetHeaderStats) == "function" then
        if isGS then
            ns.UI:SetHeaderStats("scoreboard", string.format("Spieler mit GearScore: %d", gearUI.rowCount or 0))
        elseif isKeys then
            ns.UI:SetHeaderStats("scoreboard", string.format("Spieler mit Schlüsseln: %d", keyUI.rowCount or 0))
        else
            local total = panels[3]
            local label = (state.sub == "raid" and "Spieler mit Kills") or (state.sub == "chest" and "Spieler mit Truhen") or "Spieler mit Punkten"
            ns.UI:SetHeaderStats("scoreboard", string.format("%s: %d", label, total and total.rowCount or 0))
        end
    end
end

local function LayoutPanels()
    if not rootFrame or #panels == 0 then
        return
    end
    local width = math.floor(((currentRootWidth - 2 * GAP) / 3) + 0.5)
    if width < 150 then
        width = 150
    end
    for _, panel in ipairs(panels) do
        panel.frame:SetWidth(width)
        panel.scrollChild:SetWidth(math.max(1, width - 34))
    end
    if gearUI.scrollChild then
        gearUI.scrollChild:SetWidth(math.max(1, currentRootWidth - 34))
    end
    if keyUI.scrollChild then
        keyUI.scrollChild:SetWidth(math.max(1, currentRootWidth - 34))
    end
end

local PANEL_DEFS = {
    { mode = "month", allLabel = "Aktueller Monat" },
    { mode = "year", allLabel = "Aktuelles Jahr" },
    { mode = "total" },
}

local function BuildPanel(parent, def, index)
    local panel = { mode = def.mode, rowPool = {}, rowCount = 0 }
    panel.Refresh = function() RefreshPanel(panel) end

    local template = BackdropTemplateMixin and "BackdropTemplate" or nil
    local frame = CreateFrame("Frame", nil, parent, template)
    frame:SetWidth(280)
    frame:SetPoint("TOPLEFT", index == 1 and parent or panels[index - 1].frame,
        index == 1 and "TOPLEFT" or "TOPRIGHT", index == 1 and 0 or GAP, index == 1 and -72 or 0)
    frame:SetPoint("BOTTOMLEFT", index == 1 and parent or panels[index - 1].frame,
        index == 1 and "BOTTOMLEFT" or "BOTTOMRIGHT", index == 1 and 0 or GAP, index == 1 and 22 or 0)
    if type(frame.SetBackdrop) == "function" then
        frame:SetBackdrop({
            bgFile = WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        frame:SetBackdropColor(0.09, 0.11, 0.10, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(frame, 0.09, 0.11, 0.10)
        frame:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end
    panel.frame = frame

    panel.title = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    panel.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -11)
    panel.title:SetTextColor(0.93, 0.94, 0.89)
    panel.title:SetJustifyH("LEFT")

    if def.mode ~= "total" then
        local getOptions = def.mode == "month" and MonthOptions or YearOptions
        panel.dropdown = ns.UI:CreateDropdown(frame, 118, def.allLabel, nil, getOptions, function(key)
            if def.mode == "month" then
                if key then
                    local y, m = key:match("^(%d+)-(%d+)$")
                    panel.selYear, panel.selMonth = tonumber(y), tonumber(m)
                else
                    panel.selYear, panel.selMonth = nil, nil
                end
            else
                panel.selYear = key and tonumber(key) or nil
            end
            panel.expanded = nil
            RefreshPanel(panel)
        end)
        panel.dropdown:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -6)
    end

    local HEADER_TOP = -34
    local header = CreateFrame("Frame", nil, frame)
    header:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, HEADER_TOP)
    header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -28, HEADER_TOP)
    header:SetHeight(20)

    local function HeaderText(text, justify)
        local fs = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        fs:SetJustifyH(justify)
        fs:SetWordWrap(false)
        fs:SetText(text)
        fs:SetTextColor(0.66, 0.70, 0.58)
        return fs
    end
    local rankHeader = HeaderText("#", "LEFT")
    rankHeader:SetPoint("LEFT", header, "LEFT", 4, 0)
    rankHeader:SetWidth(24)
    panel.valueHeader = HeaderText("Punkte", "RIGHT")
    panel.valueHeader:SetPoint("RIGHT", header, "RIGHT", -4, 0)
    panel.valueHeader:SetWidth(58)
    local nameHeader = HeaderText("Charakter", "LEFT")
    nameHeader:SetPoint("LEFT", rankHeader, "RIGHT", 2, 0)
    nameHeader:SetPoint("RIGHT", panel.valueHeader, "LEFT", -4, 0)

    local line = frame:CreateTexture(nil, "ARTWORK")
    line:SetTexture(WHITE)
    line:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    line:SetHeight(ns:PixelSize(line))
    line:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -1)
    line:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -1)

    local scroll = CreateFrame("ScrollFrame", "AeternumScoreboardScroll" .. index, frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, HEADER_TOP - 23)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -28, 6)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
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
    panel.scrollFrame = scroll

    panel.scrollChild = CreateFrame("Frame", nil, scroll)
    panel.scrollChild:SetSize(246, 1)
    scroll:SetScrollChild(panel.scrollChild)

    panel.emptyText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    panel.emptyText:SetPoint("CENTER", frame, "CENTER", -10, 0)
    panel.emptyText:SetWidth(200)
    panel.emptyText:SetText("Noch keine Punkte.")
    panel.emptyText:Hide()

    return panel
end

local function Build(parent)
    rootFrame = parent

    for i, def in ipairs(SUBS) do
        local btn = CreateTabLikeButton(parent, def.label, def.width, 26)
        btn.key = def.key
        if i == 1 then
            btn:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -6)
        else
            btn:SetPoint("LEFT", subButtons[i - 1], "RIGHT", 4, 0)
        end
        btn:SetScript("OnClick", function(self)
            state.sub = self.key
            for _, panel in ipairs(panels) do
                panel.expanded = nil
            end
            ns:SetFilterString("scoreboard", "sub", self.key)
            RefreshList()
        end)
        subButtons[i] = btn
    end

    local savedSub = ns:GetFilterString("scoreboard", "sub")
    if savedSub == "guild" or savedSub == "raid" or savedSub == "chest" or savedSub == "keys" or savedSub == "gearscore" then
        state.sub = savedSub
    end

    for i, def in ipairs(PANEL_DEFS) do
        panels[i] = BuildPanel(parent, def, i)
    end

    BuildGearPanel(parent)
    BuildKeyPanel(parent)

    if SB.Info then
        SB.Info.Build(parent, function() return state.sub end)
    end

    descText = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    descText:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -38)
    descText:SetWidth(math.max(100, currentRootWidth - 8))
    descText:SetHeight(30)
    descText:SetWordWrap(true)
    descText:SetJustifyH("LEFT")
    descText:SetJustifyV("TOP")
    descText:SetSpacing(2)
    descText:SetTextColor(0.75, 0.78, 0.70)

    noteText = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    noteText:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 2, 4)
    noteText:SetTextColor(0.55, 0.59, 0.50)

    parent:SetScript("OnSizeChanged", function(_, width)
        if width and width > 0 then
            currentRootWidth = width
            descText:SetWidth(math.max(100, width - 8))
            LayoutPanels()
        end
    end)
    local w = parent.GetWidth and parent:GetWidth() or 0
    if w and w > 0 then
        currentRootWidth = w
    end
    LayoutPanels()

    ns:RegisterSyncListener(function()
        if rootFrame and rootFrame:IsVisible() then
            RefreshList()
        end
    end)
    ns:RegisterRosterListener(function()
        if rootFrame and rootFrame:IsVisible() then
            RefreshList()
        end
    end)

    if ns.BiSScore and type(ns.BiSScore.RegisterOnChange) == "function" then
        ns.BiSScore:RegisterOnChange(function()
            if rootFrame and rootFrame:IsVisible() and state.sub == "gearscore" then
                RefreshList()
            end
        end)
    end
    if ns.Keys and type(ns.Keys.RegisterOnChange) == "function" then
        ns.Keys:RegisterOnChange(function()
            if rootFrame and rootFrame:IsVisible() and state.sub == "keys" then
                RefreshList()
            end
        end)
    end

    if type(ns.RegisterUIReset) == "function" then
        ns:RegisterUIReset(function()
            state.sub = "guild"
            gearUI.classFilter = nil
            keyUI.classFilter = nil
            for _, panel in ipairs(panels) do
                panel.expanded = nil
            end
            RefreshList()
        end)
    end

    RefreshList()
end

local function OnShow()
    if rootFrame then
        local w = rootFrame:GetWidth() or 0
        if w > 0 then
            currentRootWidth = w
        end
        LayoutPanels()
    end
    RefreshList()
end

-- Start der Erfassung und des Abgleichs, sobald das Addon initialisiert ist
local started = false

local function TryStart(tries)
    if started then
        return
    end
    if ns.initialized then
        started = true
        GetStore()
        StartEvents()
        StartSync()
    elseif tries < 60 and type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(5, function()
            TryStart(tries + 1)
        end)
    end
end

local starter = CreateFrame("Frame")
starter:RegisterEvent("PLAYER_LOGIN")
starter:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    TryStart(0)
end)

-- Zugriff für Tests und Fehlersuche
SB.Debug = {
    state = state,
    InfoText = function() return SB.Info.GetText(state.sub) end,
    HandleRecord = HandleRecord,
    HandleHello = HandleHello,
    HandleHave = HandleHave,
    BeginCatchup = BeginCatchup,
    RecordsSince = RecordsSince,
    HandleReq = HandleReq,
    SerializeRecord = SerializeRecord,
    Aggregate = Aggregate,
    Refresh = function() RefreshList() end,
    OnEncounterEnd = OnEncounterEnd,
    OnQuestTurnedIn = OnQuestTurnedIn,
    OnPartyKill = OnPartyKill,
    OnEncounterStart = OnEncounterStart,
    OnPvpMatchComplete = OnPvpMatchComplete,
    PurgeNonMembers = PurgeNonMembers,
    panels = panels,
    rowTexts = function(index)
        local out = {}
        local panel = panels[index or 1]
        for _, row in ipairs(panel and panel.rowPool or {}) do
            if row:IsShown() then
                out[#out + 1] = row.rankText:GetText() .. "|" .. row.nameText:GetText() .. "|" .. row.valueText:GetText()
            end
        end
        return out
    end,
}

ns:RegisterModule({
    id = "scoreboard",
    title = "Scoreboard",
    order = 27,
    Build = Build,
    OnShow = OnShow,
})
