local _, ns = ...

-- Zentrale Schlüssel- & Schlossknacken-Verwaltung für Aeternum.
-- Erfasst eigene Schlüssel (Taschen, Schlüsselbund, angelegt + Bank beim Bankbesuch)
-- sowie den Schurken-Skill "Schlossknacken" und gleicht sie kompakt über den Gildenkanal ab.
--   KEY|<name>|<updatedAt>|<version>|<mask>|<lp>
--   KHELLO|<since>
--   KHAVE|<count>
--   KREQ|<since>

ns.Keys = ns.Keys or {}
local K = ns.Keys

K.VERSION = 1
K.ICON_KEY = "Interface\\Icons\\INV_Misc_Key_14"
K.ICON_LOCKPICK = "Interface\\Icons\\Spell_Nature_MoonKey"

-- 13 logische Schlüssel (Bits 1..13, max. Maske 8191)
K.LIST = {
    { bit = 1,  key = "ony",      category = "Raids",            instance = "Onyxias Hort",              short = "Onyxias Hort",           name = "Drachenfeueramulett",                  ids = { 16309 },          note = "Persönlicher Raid-Zugang", points = 3, personal = true, match = { "onyxia" } },
    { bit = 2,  key = "barrow",   category = "Raids",            instance = "Grabhügeltiefen",           short = "Grabhügeltiefen",        name = "Brosche der Wächterinnen",             ids = { 277136 },         note = "Tür zu den letzten 3 Bossen (nicht knackbar)", points = 3 },
    { bit = 3,  key = "ubrs",     category = "Endgame (50–60)",  instance = "Obere Schwarzfelsspitze",   short = "UBRS (Aufstieg)",        name = "Siegel des Aufstiegs",                 ids = { 12344 },          note = "Eingangstür (1×/Gruppe)", points = 2 },
    { bit = 4,  key = "scholo",   category = "Endgame (50–60)",  instance = "Scholomance",               short = "Scholomance",            name = "Skelettschlüssel",                     ids = { 13704 },          note = "Vordertür (1×/Gruppe)", points = 2, lockpick = 280 },
    { bit = 5,  key = "brd",      category = "Endgame (50–60)",  instance = "Blackrocktiefen (BRD)",     short = "Blackrocktiefen (BRD)",  name = "Schlüssel zur Schattenschmiede",       ids = { 11000 },          note = "Türen/Abkürzung (1×/Gruppe)", points = 2, lockpick = 250 },
    { bit = 6,  key = "dm",       category = "Endgame (50–60)",  instance = "Düsterbruch (West & Nord)", short = "Düsterbruch (W/N)",      name = "Mondsichelschlüssel",                  ids = { 18249 },          note = "Flügel-Türen (1×/Gruppe)", points = 2, lockpick = 300 },
    { bit = 7,  key = "strat",    category = "Endgame (50–60)",  instance = "Stratholme",                short = "Stratholme",             name = "Schlüssel zur Stadt",                  ids = { 12382 },          note = "Diensteingang Untote (1×/Gruppe)", points = 2, lockpick = 300 },
    { bit = 8,  key = "kroldok",  category = "Forever & Level",  instance = "Feste Krol'Dok",            short = "Feste Krol'Dok",         name = "Oger- & Lagerschlüssel von Krol'Dok",  ids = { 271721, 267089 }, note = "Innentüren bis zum Endboss", points = 1 },
    { bit = 9,  key = "sm",       category = "Forever & Level",  instance = "Scharlachrotes Kloster",    short = "Scharlachrotes Kloster", name = "Der scharlachrote Schlüssel",          ids = { 7146 },           note = "Waffenkammer & Kathedrale", points = 1, lockpick = 175 },
    { bit = 10, key = "gnomer",   category = "Forever & Level",  instance = "Gnomeregan",                short = "Gnomeregan",             name = "Werkstattschlüssel",                   ids = { 6893 },           note = "Hintereingang", points = 1, lockpick = 150 },
    { bit = 11, key = "zf",       category = "Boss / Abkürzung", instance = "Zul'Farrak",                short = "Zul'Farrak (Hammer)",    name = "Schlaghammer von Zul'Farrak",          ids = { 9240 },           note = "Beschwört Gahz'rilla (1×/Gruppe)", points = 1 },
    { bit = 12, key = "maraudon", category = "Boss / Abkürzung", instance = "Maraudon",                  short = "Maraudon (Szepter)",     name = "Szepter von Celebras",                 ids = { 17191 },          note = "Portal-Abkürzung zu den Wasserfällen", points = 1 },
    { bit = 13, key = "kirtonos", category = "Boss / Abkürzung", instance = "Scholomance (Kirtonos)",    short = "Scholo (Kirtonos)",      name = "Das Blut Unschuldiger",                ids = { 13523 },          note = "Beschwört Kirtonos den Herold", points = 1 },
}

local MAX_MASK = 2 ^ #K.LIST - 1
local MAX_LP = 450

local DEF_BY_KEY = {}
for _, def in ipairs(K.LIST) do
    DEF_BY_KEY[def.key] = def
end

K.MAX_KEYS = #K.LIST
local maxPts = 0
for _, def in ipairs(K.LIST) do
    maxPts = maxPts + (def.points or 1)
end
K.MAX_POINTS = maxPts

local KEY_FUTURE_TOLERANCE = 120
local KEY_HELLO_COOLDOWN = 60
local KEY_REQ_COOLDOWN = 45
local KEY_COLLECT_WINDOW = 8
local KEY_SINCE_MARGIN = 60
local KEY_MAX_RESPONDERS = 30
local KEY_MAX_REQ_RECORDS = 80
local KEY_MAX_REQ_SENDERS = 2

local callbacks = {}
local revision = 0
local isBankOpen = false
local pendingUpdate = false
local syncStarted = false
local ownSyncedOnce = false
local syncCollecting = false
local syncResponders = {}
local helloSeen = {}
local reqServed = {}

-- ---------------------------------------------------------------------------
-- Pure Lua-5.1-Bithelfer (ohne Abhängigkeit von global `bit`)

local function HasBit(mask, bitIdx)
    if type(mask) ~= "number" or mask <= 0 then
        return false
    end
    local p = 2 ^ (bitIdx - 1)
    return (math.floor(mask / p) % 2) == 1
end

local function SetBit(mask, bitIdx)
    if HasBit(mask, bitIdx) then
        return mask
    end
    return mask + (2 ^ (bitIdx - 1))
end

local function BitOr(a, b)
    a = tonumber(a) or 0
    b = tonumber(b) or 0
    local out = 0
    for i = 1, #K.LIST do
        if HasBit(a, i) or HasBit(b, i) then
            out = out + (2 ^ (i - 1))
        end
    end
    return out
end

local function CountBits(mask)
    if type(mask) ~= "number" or mask <= 0 then
        return 0
    end
    local n = 0
    for i = 1, #K.LIST do
        if HasBit(mask, i) then
            n = n + 1
        end
    end
    return n
end

-- ---------------------------------------------------------------------------
-- Zeit, Speicher & Helfer

local function Now()
    if type(time) == "function" then
        return time()
    end
    return 0
end

local function ParseNumber(raw, minVal, maxVal)
    local n = tonumber(raw)
    if not n or n ~= math.floor(n) then
        return nil
    end
    if minVal and n < minVal then
        return nil
    end
    if maxVal and n > maxVal then
        return nil
    end
    return n
end

local function OwnKey()
    if ns and type(ns.GetOwnName) == "function" then
        local n = ns:GetOwnName()
        if type(n) == "string" and n ~= "" then
            return n
        end
    end
    if type(UnitName) == "function" then
        local n = UnitName("player")
        if type(n) == "string" and n ~= "" then
            return (ns and type(ns.StripRealm) == "function") and ns:StripRealm(n) or n
        end
    end
    return nil
end

local function HasResolvedOwnName()
    return ns and type(ns.HasResolvedOwnName) == "function" and ns:HasResolvedOwnName() == true
end

local function IsOwnGuildMember()
    if type(GetGuildInfo) == "function" then
        local ok, guildName = pcall(GetGuildInfo, "player")
        if ok and guildName == ns.GUILD_NAME then
            return true
        end
    end
    local key = OwnKey()
    return key ~= nil and ns and type(ns.IsGuildMember) == "function" and ns:IsGuildMember(key) == true
end

local function GetStore()
    if type(AeternumDB) ~= "table" then
        return nil
    end
    if type(AeternumDB.keys) ~= "table" then
        AeternumDB.keys = {}
    end
    return AeternumDB.keys
end

local function GetBankStore()
    if type(AeternumDB) ~= "table" then
        return nil
    end
    if type(AeternumDB.ownBankKeys) ~= "table" then
        AeternumDB.ownBankKeys = {}
    end
    return AeternumDB.ownBankKeys
end

local function GetMeta()
    if type(AeternumDB) ~= "table" then
        return nil
    end
    if type(AeternumDB.keysMeta) ~= "table" then
        AeternumDB.keysMeta = {}
    end
    return AeternumDB.keysMeta
end

local function NotifyListeners()
    revision = revision + 1
    for _, fn in ipairs(callbacks) do
        pcall(fn)
    end
end

-- ---------------------------------------------------------------------------
-- Öffentliche Abfrage-API

function K:GetList()
    return K.LIST
end

function K:GetDef(keyId)
    return keyId and DEF_BY_KEY[keyId] or nil
end

function K:GetRevision()
    return revision
end

function K:GetRecord(charName)
    if type(charName) ~= "string" or charName == "" then
        return nil
    end
    local store = GetStore()
    local rec = store and store[charName] or nil
    return type(rec) == "table" and rec or nil
end

function K:GetAllRecords()
    return GetStore() or {}
end

function K:GetScoreFromMask(mask)
    local points, count = 0, 0
    mask = tonumber(mask) or 0
    if mask > 0 then
        for _, def in ipairs(K.LIST) do
            if HasBit(mask, def.bit) then
                count = count + 1
                points = points + (def.points or 1)
            end
        end
    end
    return points, count
end

-- Gewichtete Schlüsselmeister-Wertung (Schlossknacken zählt ausdrücklich nicht).
function K:GetScore(charName)
    local rec = K:GetRecord(charName)
    if not rec then
        return nil
    end
    local points, count = K:GetScoreFromMask(tonumber(rec.mask) or 0)
    return points, count, K.MAX_POINTS, K.MAX_KEYS
end

function K:GetKeyCount(charName)
    local rec = K:GetRecord(charName)
    if not rec then
        return nil
    end
    return CountBits(tonumber(rec.mask) or 0)
end

function K:GetLockpicking(charName)
    local rec = K:GetRecord(charName)
    if not rec then
        return 0
    end
    return tonumber(rec.lp) or 0
end

-- Prüft, ob charName den Schlüssel besitzt oder (als Schurke) die Tür knacken kann.
-- Rückgabe: true, "key" | true, "lockpick" | false, nil
function K:HasKey(charName, keyId, allowLockpick)
    local def = K:GetDef(keyId)
    local rec = K:GetRecord(charName)
    if not def or not rec then
        return false, nil
    end
    if HasBit(tonumber(rec.mask) or 0, def.bit) then
        return true, "key"
    end
    if allowLockpick ~= false and def.lockpick and (tonumber(rec.lp) or 0) >= def.lockpick then
        return true, "lockpick"
    end
    return false, nil
end

-- Liefert den Pflichtschlüssel für einen Raid/Dungeon (sofern jeder Teilnehmer einen eigenen braucht).
function K:GetRequiredPersonalKey(title)
    if type(title) ~= "string" or title == "" then
        return nil
    end
    local low = title:lower()
    for _, def in ipairs(K.LIST) do
        if def.personal == true then
            if type(def.match) == "table" then
                for _, pat in ipairs(def.match) do
                    if type(pat) == "string" and pat ~= "" and low:find(pat, 1, true) then
                        return def
                    end
                end
            end
            if type(def.instance) == "string" and def.instance ~= "" and low:find(def.instance:lower(), 1, true) then
                return def
            end
        end
    end
    return nil
end

-- Status eines persönlichen Schlüssels für einen Spieler: "have" | "missing" | "unknown"
function K:GetPersonalKeyStatus(charName, keyId)
    local def = K:GetDef(keyId)
    if not def then
        return nil
    end
    local rec = K:GetRecord(charName)
    if not rec then
        return "unknown"
    end
    if HasBit(tonumber(rec.mask) or 0, def.bit) then
        return "have"
    end
    return "missing"
end

function K:GetOwnedKeys(charName)
    local rec = K:GetRecord(charName)
    local owned, lpDoors = {}, {}
    local lp = rec and (tonumber(rec.lp) or 0) or 0
    local mask = rec and (tonumber(rec.mask) or 0) or 0
    for _, def in ipairs(K.LIST) do
        if HasBit(mask, def.bit) then
            owned[#owned + 1] = def
        end
        if def.lockpick and lp >= def.lockpick then
            lpDoors[#lpDoors + 1] = def
        end
    end
    return {
        hasRecord = rec ~= nil,
        owned = owned,
        lockpick = lp,
        lockpickDoors = lpDoors,
    }
end

function K:GetDropdownOptions()
    local opts = {}
    for _, def in ipairs(K.LIST) do
        opts[#opts + 1] = {
            key = def.key,
            label = def.short,
            icon = K.ICON_KEY,
        }
    end
    return opts
end

function K:RegisterOnChange(fn)
    if type(fn) ~= "function" then
        return
    end
    for _, existing in ipairs(callbacks) do
        if existing == fn then
            return
        end
    end
    callbacks[#callbacks + 1] = fn
end

-- ---------------------------------------------------------------------------
-- Lokaler Scan (Taschen, Schlüsselbund, angelegt, Bank & Schlossknacken)

local function GetItemCountSafe(id, includeBank)
    if C_Item and type(C_Item.GetItemCount) == "function" then
        local ok, n = pcall(C_Item.GetItemCount, id, includeBank)
        if ok and type(n) == "number" then
            return n
        end
    end
    if type(GetItemCount) == "function" then
        local ok, n = pcall(GetItemCount, id, includeBank)
        if ok and type(n) == "number" then
            return n
        end
    end
    return 0
end

local function IsEquippedSafe(id)
    if C_Item and type(C_Item.IsEquippedItem) == "function" then
        local ok, res = pcall(C_Item.IsEquippedItem, id)
        if ok then
            return res == true
        end
    end
    if type(IsEquippedItem) == "function" then
        local ok, res = pcall(IsEquippedItem, id)
        if ok then
            return res == true
        end
    end
    return false
end

local function BuildKeyringSet()
    local set = {}
    local keyringId = (type(KEYRING_CONTAINER) == "number" and KEYRING_CONTAINER) or -2
    local getSlots = (C_Container and type(C_Container.GetContainerNumSlots) == "function" and C_Container.GetContainerNumSlots)
        or (type(GetContainerNumSlots) == "function" and GetContainerNumSlots)
        or nil
    local getItem = (C_Container and type(C_Container.GetContainerItemID) == "function" and C_Container.GetContainerItemID)
        or (type(GetContainerItemID) == "function" and GetContainerItemID)
        or nil
    if not getSlots or not getItem then
        return set
    end
    local okN, numSlots = pcall(getSlots, keyringId)
    if not okN or type(numSlots) ~= "number" or numSlots <= 0 then
        return set
    end
    for slot = 1, numSlots do
        local okI, itemId = pcall(getItem, keyringId, slot)
        if okI and type(itemId) == "number" and itemId > 0 then
            set[itemId] = true
        end
    end
    return set
end

-- Wo liegt ein Schlüssel des eigenen Charakters aktuell?
-- Rückgabe: "char" (Tasche/Schlüsselbund/angelegt) | "bank" (gecacht oder offen auf Bank) | "missing" | nil
function K:GetOwnKeyLocation(keyId)
    local def = K:GetDef(keyId)
    if not def then
        return nil
    end
    local keyring = BuildKeyringSet()
    local onBank = false
    for _, id in ipairs(def.ids) do
        local bagCount = GetItemCountSafe(id, false)
        if bagCount > 0 or keyring[id] or IsEquippedSafe(id) then
            return "char"
        end
        if isBankOpen then
            local totalCount = GetItemCountSafe(id, true)
            if totalCount > bagCount then
                onBank = true
            end
        end
    end
    if onBank then
        return "bank"
    end
    if not isBankOpen then
        local bankStore = GetBankStore()
        local own = OwnKey()
        local bankMask = (bankStore and own and tonumber(bankStore[own])) or 0
        if HasBit(bankMask, def.bit) then
            return "bank"
        end
    end
    return "missing"
end

local function ScanOwnKeys(ownName, bankOpen)
    local keyring = BuildKeyringSet()
    local charMask = 0
    local bankOnlyMask = 0
    for _, def in ipairs(K.LIST) do
        local hasChar = false
        local hasBankOnly = false
        for _, id in ipairs(def.ids) do
            local bagCount = GetItemCountSafe(id, false)
            if bagCount > 0 or keyring[id] or IsEquippedSafe(id) then
                hasChar = true
            end
            if bankOpen then
                local totalCount = GetItemCountSafe(id, true)
                if totalCount > bagCount then
                    hasBankOnly = true
                end
            end
        end
        if hasChar then
            charMask = SetBit(charMask, def.bit)
        end
        if hasBankOnly then
            bankOnlyMask = SetBit(bankOnlyMask, def.bit)
        end
    end
    local bankStore = GetBankStore()
    if bankStore and ownName then
        if bankOpen then
            bankStore[ownName] = bankOnlyMask
        else
            bankOnlyMask = tonumber(bankStore[ownName]) or 0
        end
    end
    return BitOr(charMask, bankOnlyMask)
end

local LOCKPICK_NAMES = {
    ["schlossknacken"] = true,
    ["schlösserknacken"] = true,
    ["schlösser knacken"] = true,
    ["schloss knacken"] = true,
    ["lockpicking"] = true,
    ["pick lock"] = true,
}

local function ScanOwnLockpicking(prevLp)
    if type(UnitClass) ~= "function" then
        return 0
    end
    local _, classToken = UnitClass("player")
    if classToken ~= "ROGUE" then
        return 0
    end

    -- Methode 1: Klassische Fertigkeitenliste (inkl. kurzzeitig eingeklappte Überschriften öffnen)
    if type(GetNumSkillLines) == "function" and type(GetSkillLineInfo) == "function" then
        local num = GetNumSkillLines() or 0
        if num > 0 then
            local skillFrameOpen = SkillFrame and type(SkillFrame.IsShown) == "function" and SkillFrame:IsShown()
            local collapsedIndices = {}
            if not skillFrameOpen and type(ExpandSkillHeader) == "function" and type(CollapseSkillHeader) == "function" then
                for i = 1, num do
                    local _, isHeader, isExpanded = GetSkillLineInfo(i)
                    if isHeader and not isExpanded then
                        collapsedIndices[#collapsedIndices + 1] = i
                    end
                end
                if #collapsedIndices > 0 then
                    pcall(ExpandSkillHeader, 0)
                    num = GetNumSkillLines() or num
                end
            end

            local foundRank = nil
            for i = 1, num do
                local name, isHeader, _, rank = GetSkillLineInfo(i)
                if not isHeader and type(name) == "string" then
                    local low = (ns and type(ns.LowerUTF8) == "function") and ns:LowerUTF8(name) or name:lower()
                    if LOCKPICK_NAMES[low] then
                        foundRank = math.max(0, math.min(MAX_LP, math.floor(tonumber(rank) or 0)))
                        break
                    end
                end
            end

            if #collapsedIndices > 0 and type(CollapseSkillHeader) == "function" then
                for idx = #collapsedIndices, 1, -1 do
                    pcall(CollapseSkillHeader, collapsedIndices[idx])
                end
            end

            if foundRank ~= nil then
                return foundRank
            end
        end
    end

    -- Methode 2: Zauberbasierte Abfrage für WoW: Forever / Clients ohne SkillLine-API (Spell 1804 = Schlossknacken)
    local knowsSpell = false
    if type(IsSpellKnown) == "function" then
        local ok, res = pcall(IsSpellKnown, 1804)
        knowsSpell = ok and res == true
    end
    if not knowsSpell and type(IsPlayerSpell) == "function" then
        local ok, res = pcall(IsPlayerSpell, 1804)
        knowsSpell = ok and res == true
    end
    if knowsSpell then
        local desc = nil
        if C_Spell and type(C_Spell.GetSpellDescription) == "function" then
            local ok, d = pcall(C_Spell.GetSpellDescription, 1804)
            if ok and type(d) == "string" then
                desc = d
            end
        elseif type(GetSpellDescription) == "function" then
            local ok, d = pcall(GetSpellDescription, 1804)
            if ok and type(d) == "string" then
                desc = d
            end
        end
        if type(desc) == "string" and desc ~= "" then
            local numStr = desc:match("bis zu%s+(%d+)") or desc:match("up to%s+(%d+)") or desc:match("(%d+)")
            local parsed = tonumber(numStr)
            if parsed and parsed >= 1 and parsed <= 300 then
                return math.floor(parsed)
            end
        end
        if type(GetNumSkillLines) ~= "function" then
            local lvl = (type(UnitLevel) == "function" and tonumber(UnitLevel("player"))) or 0
            if lvl >= 16 then
                return math.min(300, lvl * 5)
            end
        end
    end

    return prevLp or 0
end

local function SerializeKey(name, rec)
    return table.concat({
        "KEY",
        name,
        tostring(math.floor(tonumber(rec.updatedAt) or 0)),
        tostring(tonumber(rec.version) or K.VERSION),
        tostring(math.floor(tonumber(rec.mask) or 0)),
        tostring(math.floor(tonumber(rec.lp) or 0)),
    }, "|")
end

local function SaveOwnKeys(force)
    if not HasResolvedOwnName() then
        return false
    end
    local own = OwnKey()
    local store = GetStore()
    if not own or not store then
        return false
    end
    local first = own:match("^%S+")
    if first and first ~= "" and first ~= own then
        if store[first] ~= nil then
            store[first] = nil
        end
        local bankStore = GetBankStore()
        if bankStore and bankStore[first] ~= nil then
            if bankStore[own] == nil then
                bankStore[own] = bankStore[first]
            end
            bankStore[first] = nil
        end
    end
    local prev = type(store[own]) == "table" and store[own] or nil
    local mask = ScanOwnKeys(own, isBankOpen)
    local lp = ScanOwnLockpicking(prev and tonumber(prev.lp) or 0)
    if not force and prev
        and (tonumber(prev.version) or 0) == K.VERSION
        and (tonumber(prev.mask) or 0) == mask
        and (tonumber(prev.lp) or 0) == lp then
        return false
    end
    local updatedAt = Now()
    if prev and updatedAt <= (tonumber(prev.updatedAt) or 0) then
        updatedAt = (tonumber(prev.updatedAt) or 0) + 1
    end
    store[own] = {
        version = K.VERSION,
        mask = mask,
        lp = lp,
        updatedAt = updatedAt,
    }
    if ns.Chronicle and type(ns.Chronicle.OnOwnKeysScanned) == "function" then
        pcall(ns.Chronicle.OnOwnKeysScanned, ns.Chronicle, own, mask)
    end
    return true
end

local function SendOwnKeysNow()
    if not ns.Sync or not IsOwnGuildMember() or not HasResolvedOwnName() then
        return
    end
    local own = OwnKey()
    if own and not K:GetRecord(own) then
        SaveOwnKeys(true)
    end
    local rec = own and K:GetRecord(own) or nil
    if rec then
        ownSyncedOnce = true
        ns.Sync:Enqueue(SerializeKey(own, rec), "GUILD")
    end
end

-- ---------------------------------------------------------------------------
-- Gilden-Sync (KEY / KHELLO / KHAVE / KREQ)

local function PurgeNonMembers()
    local store = GetStore()
    local roster = ns and type(ns.GetRoster) == "function" and ns:GetRoster() or nil
    if not store or not roster or not roster.loaded or #roster.names < 5 then
        return
    end
    local removed = false
    for name in pairs(store) do
        if not roster.set[name] then
            store[name] = nil
            removed = true
        end
    end
    if removed then
        NotifyListeners()
    end
end

local function HandleKey(parts)
    local rawName = parts[2]
    if type(rawName) ~= "string" or rawName == "" or #rawName > 48 then
        return
    end
    local name = (ns and type(ns.ResolveGuildMemberName) == "function" and ns:ResolveGuildMemberName(rawName)) or rawName
    if not (ns and ns:IsGuildMember(name)) then
        return
    end
    local own = OwnKey()
    if own and name == own then
        return
    end
    local now = Now()
    local updatedAt = ParseNumber(parts[3], 1, now + KEY_FUTURE_TOLERANCE)
    local version = ParseNumber(parts[4], 1, 99)
    local mask = ParseNumber(parts[5], 0, MAX_MASK)
    local lp = ParseNumber(parts[6], 0, MAX_LP)
    if not updatedAt or not version or not mask or not lp then
        return
    end
    local store = GetStore()
    if not store then
        return
    end
    local prev = store[name]
    if type(prev) == "table" then
        local prevVer = tonumber(prev.version) or 0
        if version < prevVer then
            return
        end
        if version == prevVer and updatedAt <= (tonumber(prev.updatedAt) or 0) then
            return
        end
    end
    store[name] = {
        version = version,
        mask = mask,
        lp = lp,
        updatedAt = updatedAt,
    }
    NotifyListeners()
    if ns and type(ns.NotifySyncUpdated) == "function" then
        ns:NotifySyncUpdated()
    end
end

local function RecordsSince(since, limit)
    local store = GetStore()
    local list = {}
    if store then
        for name, rec in pairs(store) do
            if type(rec) == "table" and (tonumber(rec.updatedAt) or 0) > since then
                list[#list + 1] = { name = name, rec = rec }
            end
        end
    end
    table.sort(list, function(a, b)
        return (tonumber(a.rec.updatedAt) or 0) > (tonumber(b.rec.updatedAt) or 0)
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
    if now - (helloSeen[sender] or -KEY_HELLO_COOLDOWN) < KEY_HELLO_COOLDOWN then
        return
    end
    helloSeen[sender] = now
    local count = #RecordsSince(since)
    ns.Sync:After(math.random(1, 6), function()
        ns.Sync:Enqueue("KHAVE|" .. count, "WHISPER", sender)
    end)
end

local function HandleHave(parts, _, _, sender)
    if not syncCollecting or not sender or syncResponders[sender] ~= nil then
        return
    end
    local count = ParseNumber(parts[2], 0, 1000000)
    if not count then
        return
    end
    local known = 0
    for _ in pairs(syncResponders) do
        known = known + 1
    end
    if known < KEY_MAX_RESPONDERS then
        syncResponders[sender] = count
    end
end

local function HandleReq(parts, _, _, sender)
    local since = ParseNumber(parts[2], 0, 4294967295)
    if not since or not sender or not ns.Sync then
        return
    end
    local now = Now()
    if now - (reqServed[sender] or -KEY_REQ_COOLDOWN) < KEY_REQ_COOLDOWN then
        return
    end
    reqServed[sender] = now
    for _, entry in ipairs(RecordsSince(since, KEY_MAX_REQ_RECORDS)) do
        ns.Sync:Enqueue(SerializeKey(entry.name, entry.rec), "WHISPER", sender)
    end
end

local function BeginCatchup()
    if not ns.Sync or not IsOwnGuildMember() then
        return
    end
    local meta = GetMeta()
    local started = Now()
    local since = math.max(0, (meta and tonumber(meta.lastSync) or 0) - KEY_SINCE_MARGIN)
    syncCollecting = true
    syncResponders = {}
    ns.Sync:Enqueue("KHELLO|" .. since, "GUILD")
    ns.Sync:After(KEY_COLLECT_WINDOW, function()
        syncCollecting = false
        local list, answered = {}, false
        for sender, count in pairs(syncResponders) do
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
        for i = 1, math.min(KEY_MAX_REQ_SENDERS, #list) do
            ns.Sync:Enqueue("KREQ|" .. since, "WHISPER", list[i].sender)
        end
        if answered and meta then
            meta.lastSync = started
        end
    end)
end

local function StartSync()
    if not ns.Sync or syncStarted then
        return
    end
    syncStarted = true
    ns.Sync:RegisterHandler("KEY", HandleKey)
    ns.Sync:RegisterHandler("KHELLO", HandleHello)
    ns.Sync:RegisterHandler("KHAVE", HandleHave)
    ns.Sync:RegisterHandler("KREQ", HandleReq)
    if ns and type(ns.RegisterRosterListener) == "function" then
        ns:RegisterRosterListener(function()
            PurgeNonMembers()
            if HasResolvedOwnName() then
                local changed = SaveOwnKeys(false)
                if changed then
                    NotifyListeners()
                    SendOwnKeysNow()
                elseif not ownSyncedOnce then
                    SendOwnKeysNow()
                end
            end
        end)
    end
    SaveOwnKeys(true)
    NotifyListeners()
    ns.Sync:After(math.random(10, 18), SendOwnKeysNow)
    ns.Sync:After(math.random(22, 38), BeginCatchup)
end

function K:RefreshOwn()
    if SaveOwnKeys(false) then
        NotifyListeners()
        SendOwnKeysNow()
    end
end

-- ---------------------------------------------------------------------------
-- Events (gedrosselt mit 0,8 s Debounce)

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("BAG_UPDATE_DELAYED")
eventFrame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
eventFrame:RegisterEvent("SKILL_LINES_CHANGED")
pcall(eventFrame.RegisterEvent, eventFrame, "BANKFRAME_OPENED")
pcall(eventFrame.RegisterEvent, eventFrame, "BANKFRAME_CLOSED")
pcall(eventFrame.RegisterEvent, eventFrame, "PLAYERBANKSLOTS_CHANGED")
pcall(eventFrame.RegisterEvent, eventFrame, "SPELLS_CHANGED")
pcall(eventFrame.RegisterEvent, eventFrame, "PLAYER_LEVEL_UP")

local function TryStart(tries)
    if syncStarted then
        return
    end
    if ns.initialized then
        StartSync()
    elseif tries < 60 and C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(5, function()
            TryStart(tries + 1)
        end)
    end
end

local function ScheduleScan()
    if pendingUpdate then
        return
    end
    pendingUpdate = true
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(0.8, function()
            pendingUpdate = false
            K:RefreshOwn()
        end)
    else
        local elapsedSum = 0
        eventFrame:SetScript("OnUpdate", function(self, elapsed)
            elapsedSum = elapsedSum + (elapsed or 0)
            if elapsedSum >= 0.8 then
                self:SetScript("OnUpdate", nil)
                pendingUpdate = false
                K:RefreshOwn()
            end
        end)
    end
end

eventFrame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        TryStart(0)
        return
    elseif event == "BANKFRAME_OPENED" then
        isBankOpen = true
        ScheduleScan()
        return
    elseif event == "BANKFRAME_CLOSED" then
        ScheduleScan()
        isBankOpen = false
        return
    end
    ScheduleScan()
end)
