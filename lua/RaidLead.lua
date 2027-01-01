local _, ns = ...

-- Raid-Leiter-Toolkit (Core, RAID-Sync-Protokoll, Scanner, Cooldown-Tracker, Attendance & GM-Sandbox).
-- Ausschließlich für WoW: Forever EU (Interface 16001, Lua 5.1).
--
-- Wire-Format (Prefix AETERNUM1, Kanal RAID, <= 255 Bytes, `|`-sicher):
--   RLQ|<reqId>|<kind>|<arg>                                       (nur vom Raid-Leader!)
--   RLG|<reqId>|<minDur>/<avgDur>|<badFlags>|<hasReq>|<ench>/<tot>
--   RLC|<reqId>|<hp>,<mp>,<prot>,<food>,<flask>,<reagTag>:<reagCnt>[,<elixir>]
--   RLCD|<spellId>|<remSec>|<durSec>

ns.RaidLead = ns.RaidLead or {}
local RL = ns.RaidLead

local K = {
    MAX_MSG_BYTES = 255,
    MAX_ATTENDANCE = 50,
    SYNC_COLLECT_SEC = 3.2,
    DUR_WARN_PCT = 30,
    MANA_CLASSES = {
        PALADIN = true, HUNTER = true, PRIEST = true, SHAMAN = true,
        MAGE = true, WARLOCK = true, DRUID = true,
    },
    HEALER_SPECS = {
        holy = true, discipline = true, restoration = true,
    },
    REZZ_CLASSES = {
        PRIEST = true, PALADIN = true, SHAMAN = true, DRUID = true,
    },
    ASSIST_RANKS = {
        ["Gildenmeister"] = true,
        ["Offizier"] = true,
        ["Raid-Lead"] = true,
    },
    CLASS_LABEL_DE = {
        WARRIOR = "Krieger", PALADIN = "Paladin", HUNTER = "Jäger", ROGUE = "Schurke",
        PRIEST = "Priester", SHAMAN = "Schamane", MAGE = "Magier", WARLOCK = "Hexenmeister",
        DRUID = "Druide",
    },
    ENCHANT_SLOTS = { 1, 3, 5, 7, 8, 9, 10, 15, 16, 17 },
    REQ_ITEMS = {
        { id = 15138, label = "Onyxia-Schuppenumhang" },
        { id = 0,     label = "Kein Pflichtitem" },
    },
    RAID_KEYS = {
        { id = "ony",    label = "Onyxias Hort (Drachenfeueramulett)" },
        { id = "barrow", label = "Grabhügeltiefen (Brosche der Wächterinnen)" },
        { id = "ubrs",   label = "UBRS (Siegel des Aufstiegs)" },
        { id = "scholo", label = "Scholomance (Skelettschlüssel)" },
        { id = "brd",    label = "BRD (Schlüssel zur Schattenschmiede)" },
        { id = "dm",     label = "Düsterbruch (Mondsichelschlüssel)" },
        { id = "strat",  label = "Stratholme (Schlüssel zur Stadt)" },
    },
    -- Wichtige Raid-Cooldowns: Spell-IDs + Name + Standard-CD (Sek.) + Klasse + Icon
    COOLDOWNS = {
        { key = "rebirth",    label = "Wiedergeburt",   class = "DRUID",   cd = 1800, icon = "Interface\\Icons\\Spell_Nature_Reincarnation", ids = { 20484, 20739, 20742, 20747, 20748 } },
        { key = "innervate",  label = "Anregen",        class = "DRUID",   cd = 360,  icon = "Interface\\Icons\\Spell_Nature_Lightning",     ids = { 29166 } },
        { key = "soulstone",  label = "Seelenstein",    class = "WARLOCK", cd = 1800, icon = "Interface\\Icons\\Spell_Shadow_SoulGem",       ids = { 20707, 20762, 20763, 20764, 20765 } },
        { key = "layonhands", label = "Handauflegung",  class = "PALADIN", cd = 3600, icon = "Interface\\Icons\\Spell_Holy_LayOnHands",      ids = { 633, 2800, 10310 } },
        { key = "shieldwall", label = "Schildwall",     class = "WARRIOR", cd = 1800, icon = "Interface\\Icons\\Ability_Warrior_ShieldWall", ids = { 871 } },
    },
    CD_BY_SPELL = {},
    CD_BY_KEY = {},
    -- Buff-Muster (deutsch & englisch, kleingeschrieben)
    BUFF_DEFS = {
        { key = "stamina", label = "Ausdauer",        pats = { "seelenstärke", "stamina", "fortitude" } },
        { key = "int",     label = "Intelligenz",     manaOnly = true, pats = { "arkane intelligenz", "arkane brillanz", "arcane intellect", "arcane brilliance" } },
        { key = "motw",    label = "Mal der Wildnis", pats = { "mal der wildnis", "gabe der wildnis", "mark of the wild", "gift of the wild" } },
        { key = "blessing",label = "Paladin-Segen",   needClass = "PALADIN", pats = { "segen der", "segen des", "großer segen", "blessing of", "greater blessing" } },
        { key = "flask",   label = "Fläschchen/Elixier", pats = { "fläschchen", "flask", "elixier", "elixir", "destillat" } },
        { key = "food",    label = "Bufffood",        pats = { "satt", "well fed" } },
    },
    BAD_ITEM_IDS = {
        [11122] = "Karotte am Stiel",
        [25653] = "Reitgerte",
    },
    REAGENT_DEFS = {
        WARLOCK = { tag = "SHARD", label = "Seelensplitter",  ids = { 6265 }, min = 10 },
        PALADIN = { tag = "SYM",   label = "Symbol d. Könige", ids = { 21177 }, min = 15 },
        PRIEST  = { tag = "CAND",  label = "Heilige Kerze",   ids = { 17029, 17028 }, min = 10 },
        SHAMAN  = { tag = "ANKH",  label = "Ankh",            ids = { 17030 }, min = 3 },
        MAGE    = { tag = "ARC",   label = "Arkanpulver",     ids = { 17020 }, min = 15 },
        DRUID   = { tag = "SEED",  label = "Dornenwurzel",    ids = { 17026, 17034, 17035, 17036, 17037, 17038 }, min = 10 },
        HUNTER  = { tag = "AMMO",  label = "Pfeile/Kugeln",   ids = {}, isAmmo = true, min = 200 },
        ROGUE   = { tag = "POIS",  label = "Gifte",           ids = { 5060, 5530 }, isPoison = true, min = 4 },
    },
    COLOR = {
        OK     = { 0.45, 0.88, 0.52 },
        WARN   = { 1.00, 0.80, 0.28 },
        BAD    = { 0.94, 0.42, 0.36 },
        INFO   = { 0.72, 0.77, 0.63 },
        MUTED  = { 0.58, 0.62, 0.55 },
        WHITE  = { 0.90, 0.92, 0.86 },
        BLUE   = { 0.45, 0.76, 1.00 },
    },
}

for _, def in ipairs(K.COOLDOWNS) do
    K.CD_BY_KEY[def.key] = def
    for _, sid in ipairs(def.ids) do
        K.CD_BY_SPELL[sid] = def
    end
end

local S = {
    initialized = false,
    callbacks = {},
    evFrame = nil,
    reqSeq = 0,
    activeGearReq = nil,
    activeConsReq = nil,
    gearData = {},      -- [name] = { minDur, avgDur, badFlags, hasReq, enchHave, enchTot, ts }
    consData = {},      -- [name] = { hp, mp, prot, food, flask, reagTag, reagCnt, ts }
    cdData = {},        -- [name][cdKey] = { readyAt, dur, source } (readyAt = GetTime())
    seenRaidAddon = {}, -- [name] = true
    readyState = { active = false, startedAt = 0, results = {} },
    pullState = { active = false, token = 0, remaining = 0 },
    sandbox = nil,
}

-- ---------------------------------------------------------------------------
-- Hilfsfunktionen & Zugriffskontrolle

local function Now()
    return type(time) == "function" and time() or 0
end

local function Clock()
    return type(GetTime) == "function" and GetTime() or 0
end

local function IsSecret(v)
    return type(issecretvalue) == "function" and issecretvalue(v) == true
end

local function SafeStr(v)
    if IsSecret(v) or type(v) ~= "string" then
        return ""
    end
    return v
end

local function SafeNum(v)
    if IsSecret(v) then
        return 0
    end
    return tonumber(v) or 0
end

local function OwnName()
    if ns and type(ns.GetOwnName) == "function" then
        return ns:StripRealm(ns:GetOwnName() or "")
    end
    return ""
end

local function Print(msg, isErr)
    if DEFAULT_CHAT_FRAME and type(DEFAULT_CHAT_FRAME.AddMessage) == "function" then
        local col = isErr and "|cffff6655" or "|cff00ccff"
        DEFAULT_CHAT_FRAME:AddMessage(col .. "Aeternum:|r " .. tostring(msg))
    end
end

local function ClassHex(classToken)
    local r, g, b = 0.88, 0.90, 0.84
    if classToken and ns and type(ns.GetClassColor) == "function" then
        r, g, b = ns:GetClassColor(classToken, nil, r, g, b)
    end
    return string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

local function ColoredName(name, classToken)
    return ClassHex(classToken) .. tostring(name or "?") .. "|r"
end

local function GetDB()
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if type(AeternumDB.raidLead) ~= "table" then
        AeternumDB.raidLead = {}
    end
    local db = AeternumDB.raidLead
    if db.hidden == nil then db.hidden = false end
    if db.sandbox == nil then db.sandbox = false end
    if db.showCdFrame == nil then db.showCdFrame = false end
    if type(db.reqItemId) ~= "number" then db.reqItemId = 0 end
    if type(db.keyId) ~= "string" or db.keyId == "" then db.keyId = "ony" end
    if type(db.activeRaidKey) ~= "string" or db.activeRaidKey == "" then db.activeRaidKey = "ony" end
    if type(AeternumDB.raidAttendance) ~= "table" then
        AeternumDB.raidAttendance = {}
    end
    return db
end

function RL:GetDB()
    return GetDB()
end

function RL:GetConstants()
    return K
end

function RL:RegisterOnChange(fn)
    if type(fn) == "function" then
        for _, f in ipairs(S.callbacks) do
            if f == fn then
                return
            end
        end
        S.callbacks[#S.callbacks + 1] = fn
    end
end

local function Notify(kind)
    for _, fn in ipairs(S.callbacks) do
        pcall(fn, kind)
    end
end

function RL:GetActiveRaidKey()
    return GetDB().activeRaidKey or "ony"
end

function RL:SetActiveRaidKey(raidKey)
    if type(raidKey) == "string" and raidKey ~= "" then
        GetDB().activeRaidKey = raidKey
        Notify("gear")
        Notify("consumables")
    end
end

function RL:GetActiveRequirements()
    local raidKey = self:GetActiveRaidKey()
    local own = OwnName()
    if ns.Planner and type(ns.Planner.GetRaidReqs) == "function" then
        local cfg, isCustom = ns.Planner.GetRaidReqs(own, raidKey)
        return cfg, isCustom, raidKey
    end
    return {
        durRed = K.DUR_WARN_PCT,
        badItems = true,
        enchMode = 1,
        reqItemId = 0,
        hpPot = 5,
        mpPot = 5,
        flaskMode = 1,
        food = 5,
        protType = "none",
        protCount = 0,
    }, false, raidKey
end

local function RaidLabel(raidKey)
    if ns.Raids and type(ns.Raids.Get) == "function" then
        local r = ns.Raids:Get(raidKey)
        if r then
            return r.de or r.name or raidKey
        end
    end
    return tostring(raidKey or "ony")
end

local function MatchesProtFilter(low, protType)
    if not protType or protType == "0" or protType == "none" or protType == "any" then
        return true
    end
    if protType == "fire" then
        return low:find("feuerschutz", 1, true) or low:find("fire protection", 1, true)
    elseif protType == "shadow" then
        return low:find("schattenschutz", 1, true) or low:find("shadow protection", 1, true)
    elseif protType == "nature" then
        return low:find("naturschutz", 1, true) or low:find("nature protection", 1, true)
    elseif protType == "frost" then
        return low:find("frostschutz", 1, true) or low:find("frost protection", 1, true)
    elseif protType == "arcane" then
        return low:find("arkanschutz", 1, true) or low:find("arcane protection", 1, true)
    end
    return true
end

function RL:IsRaidLeader()
    if type(IsInRaid) ~= "function" or not IsInRaid() then
        return false
    end
    if type(UnitIsGroupLeader) == "function" then
        local ok, res = pcall(UnitIsGroupLeader, "player")
        return ok and res == true
    end
    return false
end

function RL:IsGuildMaster()
    local own = OwnName()
    if own == "" then
        return false
    end
    if type(ns.TestLeaders) == "table" and ns.TestLeaders[own] then
        return true
    end
    local roster = ns and type(ns.GetRoster) == "function" and ns:GetRoster(30) or nil
    if not roster or not roster.loaded then
        return false
    end
    local idx = roster.rankIndex and roster.rankIndex[own]
    local rank = roster.rank and roster.rank[own]
    return idx == 0 or rank == "Gildenmeister"
end

function RL:CanUseSandbox()
    if self:IsGuildMaster() then
        return true
    end
    local own = OwnName()
    if own == "" then
        return false
    end
    local roster = ns and type(ns.GetRoster) == "function" and ns:GetRoster(30) or nil
    if not roster or not roster.loaded then
        return false
    end
    local ownIdx = roster.rankIndex and roster.rankIndex[own]
    local ownRank = roster.rank and roster.rank[own]
    local raidLeadIdx = nil
    for nm, r in pairs(roster.rank or {}) do
        if r == "Raid-Lead" then
            local ri = roster.rankIndex and roster.rankIndex[nm]
            if type(ri) == "number" and (not raidLeadIdx or ri > raidLeadIdx) then
                raidLeadIdx = ri
            end
        end
    end
    if raidLeadIdx ~= nil and type(ownIdx) == "number" then
        return ownIdx <= raidLeadIdx
    end
    return ownIdx == 0 or (ownRank ~= nil and K.ASSIST_RANKS[ownRank] == true)
end

function RL:IsSandboxActive()
    local inRaid = type(IsInRaid) == "function" and IsInRaid()
    if inRaid then
        return false
    end
    if not self:CanUseSandbox() then
        return false
    end
    return GetDB().sandbox == true
end

function RL:CanShowButton()
    if GetDB().hidden then
        return false
    end
    return self:IsRaidLeader() or self:IsSandboxActive()
end

function RL:ToggleHidden()
    local db = GetDB()
    if not self:IsRaidLeader() and not self:IsSandboxActive() then
        Print("Der Raid-Lead-Button ist nur für den aktuellen Raid-Leiter verfügbar (Raid-Lead+: /aet rltest).", true)
        return false
    end
    db.hidden = not db.hidden
    Print(db.hidden and "Raid-Lead-Button ausgeblendet (/aet rl zum Einblenden)." or "Raid-Lead-Button eingeblendet.")
    Notify("visibility")
    return true
end

function RL:ToggleSandbox()
    if not self:CanUseSandbox() then
        Print("Der Sandbox-Testmodus ist nur für Raid-Leads, Offiziere und Gildenmeister freigeschaltet.", true)
        return false
    end
    local db = GetDB()
    db.sandbox = not db.sandbox
    if db.sandbox then
        db.hidden = false
        S.sandbox = nil
        if type(IsInRaid) == "function" and IsInRaid() then
            Print("Sandbox-Modus vorgemerkt (im echten Raid läuft automatisch der Live-Modus).")
        else
            Print("Raid-Lead-Sandbox aktiviert (20er-Test-Raid, keine echten /raid- oder /rw-Nachrichten).")
        end
    else
        Print("Raid-Lead-Sandbox deaktiviert.")
    end
    Notify("sandbox")
    return db.sandbox
end

function RL:SetCooldownFrameVisible(visible)
    local db = GetDB()
    db.showCdFrame = visible and true or false
    Notify("cdframe")
end

-- ---------------------------------------------------------------------------
-- 20er-Sandbox-Test-Raid (nur Gildenmeister, außerhalb echter Raids)

local function EnsureSandbox()
    if S.sandbox then
        return S.sandbox
    end
    local zone = "Onyxias Hort"
    local own = OwnName()
    local members = {
        { name = (own ~= "" and own or "Gildenlead"), class = "DRUID",   subgroup = 1, rank = 2, guildRank = "Gildenmeister", online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 100, hasAddon = true,  discord = "Enqim",     role = "T" },
        { name = "Arctross",   class = "WARRIOR", subgroup = 1, rank = 1, guildRank = "Offizier",   online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 0,   hasAddon = true,  discord = "Arctross",  role = "T" },
        { name = "Helga",      class = "PRIEST",  subgroup = 1, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 92,  hasAddon = true,  discord = "Helga",     role = "H" },
        { name = "Bram",       class = "PALADIN", subgroup = 1, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 88,  hasAddon = true,  discord = "Bram",      role = "H" },
        { name = "Knutsen",    class = "WARRIOR", subgroup = 1, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = true,  isAFK = false, zone = zone, visible = true, manaPct = 0,   hasAddon = true,  discord = "Knut",      role = "D" },
        { name = "Shiroa",     class = "WARRIOR", subgroup = 2, rank = 1, guildRank = "Raid-Lead",  online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 0,   hasAddon = true,  discord = "Shiroa",    role = "D" },
        { name = "Ryiuga",     class = "ROGUE",   subgroup = 2, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 0,   hasAddon = true,  discord = "Ryiuga",    role = "D" },
        { name = "Jogi",       class = "SHAMAN",  subgroup = 2, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 38,  hasAddon = true,  discord = "Jogi",      role = "D" },
        { name = "Quazel",     class = "HUNTER",  subgroup = 2, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 76,  hasAddon = false, discord = "",          role = "D" },
        { name = "Lyni",       class = "DRUID",   subgroup = 2, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 95,  hasAddon = true,  discord = "Lyni",      role = "H" },
        { name = "Gimhold",    class = "MAGE",    subgroup = 3, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 81,  hasAddon = true,  discord = "Gimhold",   role = "D" },
        { name = "Malakor",    class = "WARLOCK", subgroup = 3, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 64,  hasAddon = true,  discord = "Malakor",   role = "D" },
        { name = "Topper",     class = "WARLOCK", subgroup = 3, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = true,  zone = zone, visible = true, manaPct = 100, hasAddon = true,  discord = "Topper",    role = "D" },
        { name = "Paula",      class = "MAGE",    subgroup = 3, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = false, zone = "Düstermarschen", visible = false, manaPct = 100, hasAddon = true, discord = "Paula", role = "D" },
        { name = "Draxon",     class = "PALADIN", subgroup = 3, rank = 0, guildRank = "Offizier",   online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 22,  hasAddon = true,  discord = "Draxon",    role = "T" },
        { name = "Sacred",     class = "PRIEST",  subgroup = 4, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = true,  isAFK = false, zone = zone, visible = true, manaPct = 0,   hasAddon = true,  discord = "Sacred",    role = "H" },
        { name = "Artemis",    class = "HUNTER",  subgroup = 4, rank = 0, guildRank = "Mitglied",   online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 85,  hasAddon = false, discord = "",          role = "D" },
        { name = "Orik",       class = "ROGUE",   subgroup = 4, rank = 0, guildRank = "Raid-Kader", online = false, isDead = false, isAFK = false, zone = "Sturmwind", visible = false, manaPct = 0, hasAddon = true, discord = "Orik", role = "D" },
        { name = "Maple",      class = "PALADIN", subgroup = 4, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 90,  hasAddon = false, discord = "Maple",     role = "H" },
        { name = "Tüftel",     class = "WARLOCK", subgroup = 4, rank = 0, guildRank = "Raid-Kader", online = true,  isDead = false, isAFK = false, zone = zone, visible = true, manaPct = 70,  hasAddon = true,  discord = "Tüftel",    role = "D" },
    }
    -- bewusst fehlende Buffs (Gruppe 4 ohne Druide-Buff, einige ohne Flask/Food/Segen)
    local buffs = {}
    for _, m in ipairs(members) do
        buffs[m.name] = { stamina = true, int = true, motw = true, blessing = true, flask = true, food = true }
    end
    buffs["Gimhold"].flask = false
    buffs["Gimhold"].food = false
    buffs["Malakor"].stamina = false
    buffs["Malakor"].motw = false
    buffs["Topper"].food = false
    buffs["Shiroa"].blessing = false
    buffs["Ryiuga"].flask = false
    buffs["Tüftel"].int = false
    buffs["Draxon"].blessing = false
    buffs["Draxon"].food = false

    local gear = {}
    for _, m in ipairs(members) do
        if m.hasAddon and m.online then
            gear[m.name] = { minDur = 92, avgDur = 96, badFlags = "", hasReq = true, enchHave = 10, enchTot = 10 }
        end
    end
    gear["Shiroa"].minDur = 24
    gear["Shiroa"].avgDur = 41
    gear["Ryiuga"].badFlags = "Angel"
    gear["Jogi"].hasReq = false
    gear["Jogi"].enchHave = 7
    gear["Topper"].badFlags = "Reitgerte"
    gear["Tüftel"].hasReq = false
    gear["Draxon"].minDur = 18
    gear["Draxon"].avgDur = 35
    gear["Draxon"].enchHave = 8

    local cons = {}
    for _, m in ipairs(members) do
        if m.hasAddon and m.online then
            local reag = K.REAGENT_DEFS[m.class]
            cons[m.name] = { hp = 6, mp = 6, prot = 3, food = 10, flask = 1, reagTag = reag and reag.tag or "", reagCnt = reag and (reag.min + 8) or 0 }
        end
    end
    cons["Gimhold"].hp = 0
    cons["Gimhold"].food = 0
    cons["Malakor"].reagCnt = 4
    cons["Bram"].reagCnt = 5
    cons["Shiroa"].hp = 1
    cons["Shiroa"].prot = 0
    cons["Lyni"].mp = 0

    local keys = {
        ony = { [members[1].name] = true, Arctross = true, Helga = true, Bram = true, Knutsen = true, Shiroa = true, Ryiuga = true, Jogi = true, Lyni = true, Gimhold = true, Malakor = true, Topper = true, Paula = true, Draxon = true, Sacred = true, Orik = true, ["Tüftel"] = false },
        barrow = { Arctross = true, Shiroa = true },
        ubrs = { Bram = true, Gimhold = true },
        scholo = { Helga = true },
        brd = { Arctross = true },
        dm = { Lyni = true },
        strat = { Draxon = true },
    }

    local nowClk = Clock()
    local cds = {
        { name = members[1].name, class = "DRUID",   cdKey = "rebirth",    readyAt = 0,            dur = 1800, source = "sync" },
        { name = "Lyni",          class = "DRUID",   cdKey = "rebirth",    readyAt = nowClk + 845, dur = 1800, source = "sync" },
        { name = "Lyni",          class = "DRUID",   cdKey = "innervate",  readyAt = 0,            dur = 360,  source = "sync" },
        { name = "Malakor",       class = "WARLOCK", cdKey = "soulstone",  readyAt = nowClk + 412, dur = 1800, source = "sync" },
        { name = "Bram",          class = "PALADIN", cdKey = "layonhands", readyAt = 0,            dur = 3600, source = "sync" },
        { name = "Arctross",      class = "WARRIOR", cdKey = "shieldwall", readyAt = nowClk + 195, dur = 1800, source = "sync" },
    }

    S.sandbox = {
        zone = zone,
        members = members,
        buffs = buffs,
        gear = gear,
        cons = cons,
        keys = keys,
        cds = cds,
        ready = {
            [members[1].name] = "ready", Arctross = "ready", Helga = "ready", Bram = "ready",
            Shiroa = "ready", Ryiuga = "ready", Jogi = "notready", Quazel = "waiting",
            Gimhold = "ready", Malakor = "ready", Topper = "notready", Draxon = "ready",
            Lyni = "ready", Paula = "waiting", Artemis = "ready",
        },
    }
    return S.sandbox
end

-- ---------------------------------------------------------------------------
-- Raid-Roster-Abstraktion

local function HasPlayerAddon(name)
    if name == OwnName() then
        return true
    end
    if S.seenRaidAddon[name] then
        return true
    end
    if type(AeternumDB) == "table" then
        if type(AeternumDB.addonUsers) == "table" and AeternumDB.addonUsers[name] then
            return true
        end
        if type(AeternumDB.addonVersions) == "table" and AeternumDB.addonVersions[name] then
            return true
        end
    end
    if ns.Professions and type(ns.Professions.GetAddonLastSeen) == "function" and ns.Professions:GetAddonLastSeen(name) then
        return true
    end
    return false
end

local function GetCurrentZoneName()
    if RL:IsSandboxActive() then
        return EnsureSandbox().zone
    end
    if type(GetRealZoneText) == "function" then
        local z = GetRealZoneText()
        if type(z) == "string" and z ~= "" then
            return z
        end
    end
    if type(GetZoneText) == "function" then
        local z = GetZoneText()
        if type(z) == "string" and z ~= "" then
            return z
        end
    end
    return "Unbekannt"
end

local function GetRaidRoster()
    if RL:IsSandboxActive() then
        local sb = EnsureSandbox()
        return sb.members, sb.zone
    end
    local out = {}
    if type(IsInRaid) ~= "function" or not IsInRaid() then
        return out, GetCurrentZoneName()
    end
    local n = (type(GetNumGroupMembers) == "function" and GetNumGroupMembers()) or 0
    local guildRoster = ns and type(ns.GetRoster) == "function" and ns:GetRoster(30) or nil
    local raidZone = GetCurrentZoneName()
    for i = 1, n do
        local rawName, rank, subgroup, _, _, classToken, zone, online, isDead = GetRaidRosterInfo(i)
        if type(rawName) == "string" and rawName ~= "" then
            local short = ns:StripRealm(rawName)
            local name = (ns.ResolveGuildMemberName and ns:ResolveGuildMemberName(short)) or short
            local unit = "raid" .. i
            local isAFK = false
            if type(UnitIsAFK) == "function" then
                local ok, afk = pcall(UnitIsAFK, unit)
                isAFK = ok and not IsSecret(afk) and afk == true
            end
            local visible = false
            if type(UnitIsVisible) == "function" then
                local ok, vis = pcall(UnitIsVisible, unit)
                visible = ok and not IsSecret(vis) and vis == true
            end
            local manaPct = 0
            if K.MANA_CLASSES[classToken] and type(UnitPower) == "function" and type(UnitPowerMax) == "function" then
                local cur = SafeNum(UnitPower(unit, 0))
                local mx = SafeNum(UnitPowerMax(unit, 0))
                if mx > 0 then
                    manaPct = math.floor((cur * 100 / mx) + 0.5)
                end
            end
            local discord = ""
            if ns.Sync and type(ns.Sync.GetDiscordMapping) == "function" then
                local d = ns.Sync:GetDiscordMapping(name)
                if type(d) == "string" then
                    discord = d
                end
            end
            local gRank = (guildRoster and guildRoster.rank and guildRoster.rank[name]) or ""
            out[#out + 1] = {
                name = name,
                unit = unit,
                class = classToken or (guildRoster and guildRoster.class and guildRoster.class[name]) or "",
                subgroup = tonumber(subgroup) or 1,
                rank = tonumber(rank) or 0,
                guildRank = gRank,
                online = online ~= false,
                isDead = isDead == true or (type(UnitIsDeadOrGhost) == "function" and UnitIsDeadOrGhost(unit) == true),
                isAFK = isAFK,
                zone = (type(zone) == "string" and zone ~= "") and zone or raidZone,
                visible = visible or (name == OwnName()),
                manaPct = manaPct,
                hasAddon = HasPlayerAddon(name),
                discord = discord,
            }
        end
    end
    return out, raidZone
end

-- ---------------------------------------------------------------------------
-- Lokale Scanner (Gear, Haltbarkeit, Verbrauchsgüter, Cooldowns)

local function GetContainerNumSlotsSafe(bag)
    if C_Container and type(C_Container.GetContainerNumSlots) == "function" then
        return C_Container.GetContainerNumSlots(bag) or 0
    elseif type(GetContainerNumSlots) == "function" then
        return GetContainerNumSlots(bag) or 0
    end
    return 0
end

local function GetContainerItemInfoSafe(bag, slot)
    if C_Container and type(C_Container.GetContainerItemInfo) == "function" then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if type(info) == "table" then
            return info.itemID, info.stackCount or 1, info.hyperlink
        end
        return nil, 0, nil
    elseif type(GetContainerItemLink) == "function" then
        local link = GetContainerItemLink(bag, slot)
        local id = link and tonumber(link:match("item:(%d+)")) or nil
        local cnt = 1
        if type(GetContainerItemInfo) == "function" then
            local _, c = GetContainerItemInfo(bag, slot)
            cnt = tonumber(c) or 1
        end
        return id, cnt, link
    end
    return nil, 0, nil
end

local function GetItemCountSafe(itemId)
    if C_Item and type(C_Item.GetItemCount) == "function" then
        return C_Item.GetItemCount(itemId) or 0
    elseif type(GetItemCount) == "function" then
        return GetItemCount(itemId) or 0
    end
    return 0
end

local function ScanOwnGear(reqItemId)
    local minDur, durSum, durCnt = 100, 0, 0
    if type(GetInventoryItemDurability) == "function" then
        for slot = 1, 18 do
            local cur, mx = GetInventoryItemDurability(slot)
            if cur and mx and mx > 0 then
                local pct = math.floor((cur * 100 / mx) + 0.5)
                if pct < minDur then
                    minDur = pct
                end
                durSum = durSum + pct
                durCnt = durCnt + 1
            end
        end
    end
    local avgDur = durCnt > 0 and math.floor((durSum / durCnt) + 0.5) or 100

    local badList = {}
    local mhLink = type(GetInventoryItemLink) == "function" and GetInventoryItemLink("player", 16) or nil
    if mhLink then
        local itemId = tonumber(mhLink:match("item:(%d+)"))
        if itemId and C_Item and type(C_Item.GetItemInfoInstant) == "function" then
            local _, _, subType = C_Item.GetItemInfoInstant(itemId)
            if type(subType) == "string" and (subType:lower():find("angel") or subType:lower():find("fishing")) then
                badList[#badList + 1] = "Angel"
            end
        elseif mhLink:lower():find("angel") or mhLink:lower():find("fishing pole") then
            badList[#badList + 1] = "Angel"
        end
    end
    for _, slot in ipairs({ 13, 14 }) do
        local link = type(GetInventoryItemLink) == "function" and GetInventoryItemLink("player", slot) or nil
        local id = link and tonumber(link:match("item:(%d+)")) or nil
        if id and K.BAD_ITEM_IDS[id] then
            badList[#badList + 1] = K.BAD_ITEM_IDS[id]
        end
    end

    local hasReq = true
    reqItemId = tonumber(reqItemId) or 0
    if reqItemId > 0 then
        hasReq = GetItemCountSafe(reqItemId) > 0
        if not hasReq and type(GetInventoryItemID) == "function" then
            for slot = 1, 18 do
                if GetInventoryItemID("player", slot) == reqItemId then
                    hasReq = true
                    break
                end
            end
        end
    end

    local enchHave, enchTot = 0, 0
    if type(GetInventoryItemLink) == "function" then
        for _, slot in ipairs(K.ENCHANT_SLOTS) do
            local link = GetInventoryItemLink("player", slot)
            if link then
                enchTot = enchTot + 1
                local enchId = tonumber(link:match("item:%d+:(%d+)"))
                if enchId and enchId > 0 then
                    enchHave = enchHave + 1
                end
            end
        end
    end

    return {
        minDur = minDur,
        avgDur = avgDur,
        badFlags = table.concat(badList, ","),
        hasReq = hasReq,
        enchHave = enchHave,
        enchTot = enchTot,
        ts = Now(),
    }
end

local function ScanOwnConsumables(protType)
    local hp, mp, prot, food, flask, elixir = 0, 0, 0, 0, 0, 0
    local classToken = ""
    if type(UnitClass) == "function" then
        local _, tok = UnitClass("player")
        classToken = tok or ""
    end
    local reagDef = K.REAGENT_DEFS[classToken]
    local reagCnt = 0
    local reagIdSet = {}
    if reagDef then
        for _, id in ipairs(reagDef.ids) do
            reagIdSet[id] = true
        end
    end

    for bag = 0, 4 do
        local slots = GetContainerNumSlotsSafe(bag)
        for slot = 1, slots do
            local id, cnt, link = GetContainerItemInfoSafe(bag, slot)
            if id and cnt and cnt > 0 then
                local nm = link and link:match("%[(.-)%]") or ""
                local low = (ns and type(ns.LowerUTF8) == "function") and ns:LowerUTF8(nm) or nm:lower()
                if reagIdSet[id] then
                    if not (reagDef and reagDef.isPoison) then
                        reagCnt = reagCnt + cnt
                    end
                elseif reagDef and reagDef.isAmmo then
                    local isProj = false
                    if C_Item and type(C_Item.GetItemInfoInstant) == "function" then
                        local _, _, _, _, _, classId = C_Item.GetItemInfoInstant(id)
                        if classId == 6 then
                            isProj = true
                        end
                    end
                    if isProj or (low ~= "" and (low:find("pfeil") or low:find("kugel") or low:find("arrow") or low:find("bullet"))) then
                        reagCnt = reagCnt + cnt
                    end
                elseif reagDef and reagDef.isPoison and low ~= "" then
                    if (low:find("gift") or low:find("poison")) and not low:find("gegengift") and not low:find("antidote") then
                        reagCnt = reagCnt + cnt
                    end
                end
                if low ~= "" then
                    if low:find("heiltrank") or low:find("healing potion") or low:find("gesundheitsstein") or low:find("healthstone") then
                        hp = hp + cnt
                    elseif low:find("manatrank") or low:find("mana potion") or low:find("dunkle rune") or low:find("dämonische rune") then
                        mp = mp + cnt
                    elseif low:find("schutztrank") or low:find("protection potion") then
                        if MatchesProtFilter(low, protType) then
                            prot = prot + cnt
                        end
                    elseif low:find("fläschchen") or low:find("flask") then
                        flask = flask + cnt
                    elseif low:find("elixier") or low:find("elixir") or low:find("destillat") then
                        elixir = elixir + cnt
                    elseif low:find("suppe") or low:find("steak") or low:find("fisch") or low:find("mahl") or low:find("dumpling") or low:find("filet") or low:find("kotelett") then
                        food = food + cnt
                    end
                end
            end
        end
    end

    return {
        hp = hp,
        mp = mp,
        prot = prot,
        food = food,
        flask = flask,
        elixir = elixir,
        reagTag = reagDef and reagDef.tag or "",
        reagCnt = reagCnt,
        ts = Now(),
    }
end

local function GetSpellCooldownSafe(spellId)
    if C_Spell and type(C_Spell.GetSpellCooldown) == "function" then
        local ok, info = pcall(C_Spell.GetSpellCooldown, spellId)
        if ok and type(info) == "table" then
            return SafeNum(info.startTime), SafeNum(info.duration)
        end
    elseif type(GetSpellCooldown) == "function" then
        local ok, start, dur = pcall(GetSpellCooldown, spellId)
        if ok then
            return SafeNum(start), SafeNum(dur)
        end
    end
    return 0, 0
end

local function IsSpellKnownSafe(spellId)
    if type(IsSpellKnown) == "function" then
        local ok, res = pcall(IsSpellKnown, spellId)
        if ok and res then return true end
    end
    if type(IsPlayerSpell) == "function" then
        local ok, res = pcall(IsPlayerSpell, spellId)
        if ok and res then return true end
    end
    return false
end

local function ScanOwnCooldowns()
    local out = {}
    local classToken = ""
    if type(UnitClass) == "function" then
        local _, tok = UnitClass("player")
        classToken = tok or ""
    end
    local nowClk = Clock()
    for _, def in ipairs(K.COOLDOWNS) do
        if def.class == classToken then
            local knownId = nil
            for _, sid in ipairs(def.ids) do
                if IsSpellKnownSafe(sid) then
                    knownId = sid
                    break
                end
            end
            if knownId then
                local start, dur = GetSpellCooldownSafe(knownId)
                local rem = 0
                if start > 0 and dur > 1.5 then
                    rem = math.max(0, math.floor((start + dur - nowClk) + 0.5))
                end
                out[#out + 1] = {
                    cdKey = def.key,
                    spellId = knownId,
                    rem = rem,
                    dur = math.floor(dur > 1.5 and dur or def.cd),
                    readyAt = rem > 0 and (nowClk + rem) or 0,
                }
            end
        end
    end
    return out
end

local function StoreCooldown(name, classToken, cdKey, remSec, durSec, source, noAddon)
    if not name or name == "" or not cdKey then
        return
    end
    S.cdData[name] = S.cdData[name] or {}
    local nowClk = Clock()
    S.cdData[name][cdKey] = {
        name = name,
        class = classToken or "",
        cdKey = cdKey,
        readyAt = (remSec and remSec > 0) and (nowClk + remSec) or 0,
        dur = tonumber(durSec) or (K.CD_BY_KEY[cdKey] and K.CD_BY_KEY[cdKey].cd) or 0,
        source = source or "sync",
        noAddon = noAddon == true,
    }
end

-- ---------------------------------------------------------------------------
-- RAID-Sync-Handler (Prefix AETERNUM1, Sender-Prüfung auf Raid-Leader!)

local function IsSenderRaidLeader(shortSender, fullSender)
    if type(IsInRaid) ~= "function" or not IsInRaid() then
        return false
    end
    local n = (type(GetNumGroupMembers) == "function" and GetNumGroupMembers()) or 0
    for i = 1, n do
        local unit = "raid" .. i
        if type(UnitIsGroupLeader) == "function" and UnitIsGroupLeader(unit) then
            local nm = UnitName(unit)
            if type(nm) == "string" then
                local uShort = ns:StripRealm(nm)
                local uResolved = (ns.ResolveGuildMemberName and ns:ResolveGuildMemberName(uShort)) or uShort
                local sResolved = (ns.ResolveGuildMemberName and ns:ResolveGuildMemberName(shortSender)) or shortSender
                if uShort == shortSender or uResolved == sResolved or nm == fullSender then
                    return true
                end
            end
        end
    end
    return false
end

local function ResolveRaidSender(shortSender)
    return (ns.ResolveGuildMemberName and ns:ResolveGuildMemberName(shortSender)) or shortSender
end

local function HandleQuery(parts, channel, shortSender, sender)
    if channel ~= "RAID" or not ns.Sync or not IsSenderRaidLeader(shortSender, sender) then
        return
    end
    local reqId = tostring(parts[2] or "")
    local kind = tostring(parts[3] or "")
    local arg = tostring(parts[4] or "")
    if reqId == "" or #reqId > 16 then
        return
    end
    local delay = 0.2 + math.random() * 2.0
    ns.Sync:After(delay, function()
        if not (type(IsInRaid) == "function" and IsInRaid()) then
            return
        end
        if kind == "G" then
            local g = ScanOwnGear(tonumber(arg) or 0)
            local flags = (g.badFlags or ""):gsub("[|]", "")
            local msg = string.format("RLG|%s|%d/%d|%s|%d|%d/%d",
                reqId, g.minDur, g.avgDur, flags, g.hasReq and 1 or 0, g.enchHave, g.enchTot)
            ns.Sync:SendRaid(msg)
        elseif kind == "C" then
            local c = ScanOwnConsumables(arg)
            local msg = string.format("RLC|%s|%d,%d,%d,%d,%d,%s:%d,%d",
                reqId, c.hp, c.mp, c.prot, c.food, c.flask, c.reagTag or "", c.reagCnt or 0, c.elixir or 0)
            ns.Sync:SendRaid(msg)
        elseif kind == "CD" then
            for _, cd in ipairs(ScanOwnCooldowns()) do
                ns.Sync:SendRaid(string.format("RLCD|%d|%d|%d", cd.spellId, cd.rem, cd.dur))
            end
        end
    end)
end

local function HandleGearResp(parts, channel, shortSender)
    if channel ~= "RAID" then
        return
    end
    local name = ResolveRaidSender(shortSender)
    S.seenRaidAddon[name] = true
    local minD, avgD = tostring(parts[3] or "100/100"):match("^(%d+)/(%d+)$")
    local badFlags = tostring(parts[4] or "")
    local hasReq = tostring(parts[5] or "1") == "1"
    local eH, eT = tostring(parts[6] or "0/0"):match("^(%d+)/(%d+)$")
    S.gearData[name] = {
        minDur = tonumber(minD) or 100,
        avgDur = tonumber(avgD) or 100,
        badFlags = badFlags,
        hasReq = hasReq,
        enchHave = tonumber(eH) or 0,
        enchTot = tonumber(eT) or 0,
        ts = Now(),
    }
    Notify("gear")
end

local function HandleConsResp(parts, channel, shortSender)
    if channel ~= "RAID" then
        return
    end
    local name = ResolveRaidSender(shortSender)
    S.seenRaidAddon[name] = true
    local payload = tostring(parts[3] or "")
    local hp, mp, prot, food, flask, rest = payload:match("^(%d+),(%d+),(%d+),(%d+),(%d+),?(.*)$")
    local reagTag, reagCnt, elixir = "", 0, 0
    if rest and rest ~= "" then
        local t, c, e = rest:match("^([^:]*):(%d+),(%d+)$")
        if t then
            reagTag = t
            reagCnt = tonumber(c) or 0
            elixir = tonumber(e) or 0
        else
            local t2, c2 = rest:match("^([^:]*):(%d+)$")
            reagTag = t2 or ""
            reagCnt = tonumber(c2) or 0
        end
    end
    S.consData[name] = {
        hp = tonumber(hp) or 0,
        mp = tonumber(mp) or 0,
        prot = tonumber(prot) or 0,
        food = tonumber(food) or 0,
        flask = tonumber(flask) or 0,
        elixir = elixir,
        reagTag = reagTag,
        reagCnt = reagCnt,
        ts = Now(),
    }
    Notify("consumables")
end

local function HandleCdResp(parts, channel, shortSender)
    if channel ~= "RAID" then
        return
    end
    local spellId = tonumber(parts[2])
    local rem = tonumber(parts[3]) or 0
    local dur = tonumber(parts[4]) or 0
    local def = spellId and K.CD_BY_SPELL[spellId] or nil
    if not def then
        return
    end
    local name = ResolveRaidSender(shortSender)
    S.seenRaidAddon[name] = true
    StoreCooldown(name, def.class, def.key, rem, dur, "sync", false)
    Notify("cooldowns")
end

-- ---------------------------------------------------------------------------
-- Buff-Abfrage (C_UnitAuras + UnitBuff Fallback)

local function GetUnitBuffFlags(unit)
    local flags = {}
    local function CheckName(rawName)
        local safe = SafeStr(rawName)
        if safe == "" then
            return
        end
        local low = (ns and type(ns.LowerUTF8) == "function") and ns:LowerUTF8(safe) or safe:lower()
        for _, def in ipairs(K.BUFF_DEFS) do
            if not flags[def.key] then
                for _, pat in ipairs(def.pats) do
                    if low:find(pat, 1, true) then
                        flags[def.key] = true
                        break
                    end
                end
            end
        end
    end

    if C_UnitAuras and type(C_UnitAuras.GetAuraDataByIndex) == "function" then
        for idx = 1, 40 do
            local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, idx, "HELPFUL")
            if not ok or not aura then
                break
            end
            CheckName(aura.name)
        end
    elseif type(UnitBuff) == "function" then
        for idx = 1, 40 do
            local ok, name = pcall(UnitBuff, unit, idx)
            if not ok or not name then
                break
            end
            CheckName(name)
        end
    end
    return flags
end

-- ---------------------------------------------------------------------------
-- Die 11 Raid-Leiter-Funktionen

local function MakeLine(text, col)
    col = col or K.COLOR.WHITE
    return { text = text, r = col[1], g = col[2], b = col[3] }
end

-- 1. Smart Buff-Check
function RL:RunBuffCheck()
    local roster, zone = GetRaidRoster()
    local isSb = self:IsSandboxActive()
    local sb = isSb and EnsureSandbox() or nil
    local hasClass = {}
    for _, m in ipairs(roster) do
        if m.class then hasClass[m.class] = true end
    end

    local missing = {}
    local outOfRange, offlineOrDead = {}, {}
    local checked = 0
    for _, def in ipairs(K.BUFF_DEFS) do
        missing[def.key] = {}
    end

    for _, m in ipairs(roster) do
        if not m.online or m.isDead then
            offlineOrDead[#offlineOrDead + 1] = m.name
        elseif not m.visible then
            outOfRange[#outOfRange + 1] = m.name
        else
            checked = checked + 1
            local flags = isSb and (sb.buffs[m.name] or {}) or GetUnitBuffFlags(m.unit)
            for _, def in ipairs(K.BUFF_DEFS) do
                local applies = (not def.manaOnly or K.MANA_CLASSES[m.class])
                    and (not def.needClass or hasClass[def.needClass])
                if applies and not flags[def.key] then
                    missing[def.key][#missing[def.key] + 1] = ColoredName(m.name, m.class)
                end
            end
        end
    end

    local lines = {}
    local chatLines = {}
    for _, def in ipairs(K.BUFF_DEFS) do
        local list = missing[def.key]
        if #list > 0 then
            lines[#lines + 1] = MakeLine(string.format("%s fehlt (%d): %s", def.label, #list, table.concat(list, ", ")),
                (def.key == "flask" or def.key == "food") and K.COLOR.WARN or K.COLOR.BAD)
            local plain = {}
            for _, nm in ipairs(list) do
                plain[#plain + 1] = (nm:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
            chatLines[#chatLines + 1] = string.format("[Buff-Check] %s fehlt: %s", def.label, table.concat(plain, ", "))
        else
            lines[#lines + 1] = MakeLine(def.label .. ": vollständig", K.COLOR.OK)
        end
    end
    if #outOfRange > 0 then
        lines[#lines + 1] = MakeLine(string.format("Außer Reichweite (%d): %s", #outOfRange, table.concat(outOfRange, ", ")), K.COLOR.MUTED)
    end
    if #offlineOrDead > 0 then
        lines[#lines + 1] = MakeLine(string.format("Offline / Tot (%d): %s", #offlineOrDead, table.concat(offlineOrDead, ", ")), K.COLOR.MUTED)
    end

    return {
        title = "Smart Buff-Check",
        summary = string.format("Geprüft: %d / %d (%s)", checked, #roster, zone),
        lines = lines,
        chatLines = chatLines,
    }
end

-- 2. Gear- & Haltbarkeits-Scanner
function RL:StartGearCheck(reqItemId)
    local db = GetDB()
    local req = self:GetActiveRequirements()
    local scanReqId = (reqItemId ~= nil) and (tonumber(reqItemId) or 0) or (tonumber(req.reqItemId) or 0)
    if reqItemId ~= nil then
        db.reqItemId = scanReqId
    end
    if self:IsSandboxActive() then
        S.activeGearReq = nil
        Notify("gear")
        return
    end
    S.reqSeq = S.reqSeq + 1
    local reqId = tostring(S.reqSeq)
    S.activeGearReq = reqId
    S.gearData = {}
    local own = OwnName()
    if own ~= "" then
        S.gearData[own] = ScanOwnGear(scanReqId)
    end
    if ns.Sync and self:IsRaidLeader() then
        ns.Sync:SendRaid(string.format("RLQ|%s|G|%d", reqId, scanReqId))
        ns.Sync:After(K.SYNC_COLLECT_SEC, function()
            if S.activeGearReq == reqId then
                S.activeGearReq = nil
                Notify("gear")
            end
        end)
    else
        S.activeGearReq = nil
    end
    Notify("gear")
end

function RL:BuildGearReport()
    local req, isCustom, raidKey = self:GetActiveRequirements()
    local roster = GetRaidRoster()
    local isSb = self:IsSandboxActive()
    local data = isSb and EnsureSandbox().gear or S.gearData
    local reqId = tonumber(req.reqItemId) or 0
    local durRed = tonumber(req.durRed) or 0
    local checkBad = (req.badItems ~= false)
    local enchMode = tonumber(req.enchMode)
    if enchMode == nil then enchMode = 1 end
    local reqLabel = nil
    if reqId > 0 then
        for _, it in ipairs(K.REQ_ITEMS) do
            if it.id == reqId then reqLabel = it.label end
        end
        if not reqLabel and C_Item and type(C_Item.GetItemNameByID) == "function" then
            reqLabel = C_Item.GetItemNameByID(reqId)
        end
        reqLabel = reqLabel or ("Item #" .. tostring(reqId))
    end

    local lowDur, badItems, noReq, lowEnch, noAddon, waiting = {}, {}, {}, {}, {}, {}
    local checked = 0
    for _, m in ipairs(roster) do
        if not m.hasAddon then
            noAddon[#noAddon + 1] = m.name
        elseif not m.online then
            -- ignorieren
        else
            local g = data[m.name]
            if not g then
                if S.activeGearReq then
                    waiting[#waiting + 1] = m.name
                else
                    noAddon[#noAddon + 1] = m.name
                end
            else
                checked = checked + 1
                if durRed > 0 and (g.minDur or 100) < durRed then
                    lowDur[#lowDur + 1] = ColoredName(m.name, m.class) .. string.format(" (%d%%)", g.minDur)
                end
                if checkBad and type(g.badFlags) == "string" and g.badFlags ~= "" then
                    badItems[#badItems + 1] = ColoredName(m.name, m.class) .. " (" .. g.badFlags .. ")"
                end
                if reqId > 0 and g.hasReq == false then
                    noReq[#noReq + 1] = ColoredName(m.name, m.class)
                end
                if enchMode > 0 and (g.enchTot or 0) > 0 and (g.enchHave or 0) < g.enchTot then
                    lowEnch[#lowEnch + 1] = ColoredName(m.name, m.class) .. string.format(" (%d/%d)", g.enchHave, g.enchTot)
                end
            end
        end
    end

    local lines, chatLines = {}, {}
    local function Add(label, list, col)
        if #list > 0 then
            lines[#lines + 1] = MakeLine(string.format("%s (%d): %s", label, #list, table.concat(list, ", ")), col)
            local plain = {}
            for _, nm in ipairs(list) do
                plain[#plain + 1] = (nm:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
            chatLines[#chatLines + 1] = string.format("[Gear-Check] %s: %s", label, table.concat(plain, ", "))
        else
            lines[#lines + 1] = MakeLine(label .. ": OK", K.COLOR.OK)
        end
    end
    if durRed > 0 then
        Add(string.format("Haltbarkeit < %d%%", durRed), lowDur, K.COLOR.BAD)
    end
    if checkBad then
        Add("Fehl-Items (Angel/Reitgerte)", badItems, K.COLOR.BAD)
    end
    if reqLabel then
        Add("Fehlt: " .. reqLabel, noReq, K.COLOR.BAD)
    end
    if enchMode > 0 then
        Add(enchMode >= 2 and "Unverzauberte Hauptslots (Pflicht)" or "Unverzauberte Hauptslots", lowEnch, enchMode >= 2 and K.COLOR.BAD or K.COLOR.WARN)
    end
    if #waiting > 0 then
        lines[#lines + 1] = MakeLine(string.format("Warte auf Antwort (%d): %s", #waiting, table.concat(waiting, ", ")), K.COLOR.BLUE)
    end
    if #noAddon > 0 then
        lines[#lines + 1] = MakeLine(string.format("Nicht prüfbar / kein Addon (%d): %s", #noAddon, table.concat(noAddon, ", ")), K.COLOR.MUTED)
    end

    local src = isCustom and "eigene Vorgaben" or "Standard"
    return {
        title = "Gear- & Haltbarkeits-Scanner",
        summary = string.format("%s (%s) · Geprüft: %d · Kein Addon: %d%s", RaidLabel(raidKey), src, checked, #noAddon, S.activeGearReq and " · scannt…" or ""),
        lines = lines,
        chatLines = chatLines,
        pending = S.activeGearReq ~= nil,
    }
end

-- 3. Verbrauchs- & Reagenzien-Check
function RL:StartConsumableCheck()
    local req = self:GetActiveRequirements()
    if self:IsSandboxActive() then
        S.activeConsReq = nil
        Notify("consumables")
        return
    end
    S.reqSeq = S.reqSeq + 1
    local reqId = tostring(S.reqSeq)
    S.activeConsReq = reqId
    S.consData = {}
    local own = OwnName()
    if own ~= "" then
        S.consData[own] = ScanOwnConsumables(req.protType)
    end
    if ns.Sync and self:IsRaidLeader() then
        ns.Sync:SendRaid(string.format("RLQ|%s|C|%s", reqId, req.protType or "none"))
        ns.Sync:After(K.SYNC_COLLECT_SEC, function()
            if S.activeConsReq == reqId then
                S.activeConsReq = nil
                Notify("consumables")
            end
        end)
    else
        S.activeConsReq = nil
    end
    Notify("consumables")
end

function RL:BuildConsumableReport()
    local req, isCustom, raidKey = self:GetActiveRequirements()
    local hpSoll = tonumber(req.hpPot) or 0
    local mpSoll = tonumber(req.mpPot) or 0
    local flaskMode = tonumber(req.flaskMode)
    if flaskMode == nil then flaskMode = 1 end
    local foodSoll = tonumber(req.food) or 0
    local protType = req.protType or "none"
    local protSoll = (protType ~= "none") and (tonumber(req.protCount) or 0) or 0

    local roster = GetRaidRoster()
    local isSb = self:IsSandboxActive()
    local data = isSb and EnsureSandbox().cons or S.consData
    local lowHp, lowMp, lowFlask, lowProt, lowFood, lowReag, noAddon, waiting = {}, {}, {}, {}, {}, {}, {}, {}
    local checked = 0

    for _, m in ipairs(roster) do
        if not m.hasAddon then
            noAddon[#noAddon + 1] = m.name
        elseif not m.online then
            -- ignorieren
        else
            local c = data[m.name]
            if not c then
                if S.activeConsReq then
                    waiting[#waiting + 1] = m.name
                else
                    noAddon[#noAddon + 1] = m.name
                end
            else
                checked = checked + 1
                if hpSoll > 0 and (c.hp or 0) < hpSoll then
                    lowHp[#lowHp + 1] = ColoredName(m.name, m.class) .. " (" .. tostring(c.hp or 0) .. ")"
                end
                if mpSoll > 0 and K.MANA_CLASSES[m.class] and (c.mp or 0) < mpSoll then
                    lowMp[#lowMp + 1] = ColoredName(m.name, m.class) .. " (" .. tostring(c.mp or 0) .. ")"
                end
                if flaskMode == 2 and (c.flask or 0) < 1 then
                    lowFlask[#lowFlask + 1] = ColoredName(m.name, m.class)
                elseif flaskMode == 1 and (c.flask or 0) < 1 and (c.elixir or 0) < 2 then
                    lowFlask[#lowFlask + 1] = ColoredName(m.name, m.class)
                end
                if protSoll > 0 and (c.prot or 0) < protSoll then
                    lowProt[#lowProt + 1] = ColoredName(m.name, m.class) .. " (" .. tostring(c.prot or 0) .. ")"
                end
                if foodSoll > 0 and (c.food or 0) < foodSoll then
                    lowFood[#lowFood + 1] = ColoredName(m.name, m.class) .. " (" .. tostring(c.food or 0) .. ")"
                end
                local rDef = K.REAGENT_DEFS[m.class]
                if rDef and (c.reagCnt or 0) < rDef.min then
                    lowReag[#lowReag + 1] = ColoredName(m.name, m.class) .. string.format(" (%s: %d)", rDef.label, c.reagCnt or 0)
                end
            end
        end
    end

    local lines, chatLines = {}, {}
    local function Add(label, list, col)
        if #list > 0 then
            lines[#lines + 1] = MakeLine(string.format("%s (%d): %s", label, #list, table.concat(list, ", ")), col)
            local plain = {}
            for _, nm in ipairs(list) do
                plain[#plain + 1] = (nm:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
            chatLines[#chatLines + 1] = string.format("[Vorräte] %s: %s", label, table.concat(plain, ", "))
        else
            lines[#lines + 1] = MakeLine(label .. ": OK", K.COLOR.OK)
        end
    end
    if hpSoll > 0 then Add(string.format("Wenig Heiltränke (< %d)", hpSoll), lowHp, K.COLOR.BAD) end
    if mpSoll > 0 then Add(string.format("Wenig Manatränke (< %d)", mpSoll), lowMp, K.COLOR.WARN) end
    if flaskMode == 2 then
        Add("Kein Fläschchen (Pflicht)", lowFlask, K.COLOR.BAD)
    elseif flaskMode == 1 then
        Add("Wenig Fläschchen/Elixiere", lowFlask, K.COLOR.WARN)
    end
    if protSoll > 0 then Add(string.format("Wenig Schutztränke (< %d)", protSoll), lowProt, K.COLOR.WARN) end
    if foodSoll > 0 then Add(string.format("Wenig Bufffood (< %d)", foodSoll), lowFood, K.COLOR.WARN) end
    Add("Wenig Klassenreagenzien", lowReag, K.COLOR.BAD)
    if #waiting > 0 then
        lines[#lines + 1] = MakeLine(string.format("Warte auf Antwort (%d): %s", #waiting, table.concat(waiting, ", ")), K.COLOR.BLUE)
    end
    if #noAddon > 0 then
        lines[#lines + 1] = MakeLine(string.format("Nicht prüfbar / kein Addon (%d): %s", #noAddon, table.concat(noAddon, ", ")), K.COLOR.MUTED)
    end

    local src = isCustom and "eigene Vorgaben" or "Standard"
    return {
        title = "Verbrauchs- & Reagenzien-Check",
        summary = string.format("%s (%s) · Geprüft: %d · Kein Addon: %d%s", RaidLabel(raidKey), src, checked, #noAddon, S.activeConsReq and " · scannt…" or ""),
        lines = lines,
        chatLines = chatLines,
        pending = S.activeConsReq ~= nil,
    }
end

-- 4. Kombi-Pull (Ready-Check + Pull-Timer)
function RL:StartReadyCheck()
    if self:IsSandboxActive() then
        Print("[Sandbox] Ready-Check simuliert (20er-Test-Raid).")
        Notify("ready")
        return
    end
    if not self:IsRaidLeader() or type(DoReadyCheck) ~= "function" then
        Print("Ready-Check nur als Raid-Leiter im Schlachtzug möglich.", true)
        return
    end
    S.readyState = { active = true, startedAt = Now(), results = {} }
    DoReadyCheck()
    Notify("ready")
end

local function AnnouncePull(msg, sec)
    if RL:IsSandboxActive() then
        Print("[Sandbox → /rw] " .. msg)
        return
    end
    if RL:IsRaidLeader() and type(SendChatMessage) == "function" then
        SendChatMessage(msg, "RAID_WARNING")
        if sec and sec > 0 then
            if C_ChatInfo and type(C_ChatInfo.SendAddonMessage) == "function" then
                pcall(C_ChatInfo.SendAddonMessage, "D4", "PT\t" .. tostring(sec) .. "\t0", "RAID")
                pcall(C_ChatInfo.SendAddonMessage, "BigWigs", "P^" .. tostring(sec), "RAID")
            end
        end
    end
end

function RL:CancelPullTimer()
    if S.pullState.active then
        S.pullState.active = false
        S.pullState.token = S.pullState.token + 1
        S.pullState.remaining = 0
        if self:IsSandboxActive() then
            AnnouncePull("Pull abgebrochen!", nil)
        elseif C_PartyInfo and type(C_PartyInfo.DoCountdown) == "function" and self:IsRaidLeader() then
            pcall(C_PartyInfo.DoCountdown, 0)
        end
        Notify("ready")
    end
end

function RL:StartPullTimer(seconds)
    seconds = math.max(3, math.min(30, math.floor(tonumber(seconds) or 10)))
    S.pullState.token = S.pullState.token + 1
    local myToken = S.pullState.token
    S.pullState.active = true
    S.pullState.remaining = seconds

    if self:IsSandboxActive() then
        AnnouncePull(string.format("Pull in %d Sekunden!", seconds), seconds)
        Notify("ready")
        local function Tick()
            if not S.pullState.active or S.pullState.token ~= myToken then
                return
            end
            S.pullState.remaining = S.pullState.remaining - 1
            local rem = S.pullState.remaining
            if rem <= 0 then
                S.pullState.active = false
                AnnouncePull("PULL!", nil)
                Notify("ready")
                return
            end
            if rem <= 5 or rem == 10 or rem == 15 or rem == 20 then
                AnnouncePull(string.format("Pull in %d...", rem), nil)
            end
            Notify("ready")
            if C_Timer and type(C_Timer.After) == "function" then
                C_Timer.After(1.0, Tick)
            end
        end
        if C_Timer and type(C_Timer.After) == "function" then
            C_Timer.After(1.0, Tick)
        end
        return
    end

    if self:IsRaidLeader() then
        -- Hardware-Event-sicherer nativer Blizzard-Countdown (kein verzögertes SendChatMessage!)
        if C_PartyInfo and type(C_PartyInfo.DoCountdown) == "function" then
            pcall(C_PartyInfo.DoCountdown, seconds)
        end
        if C_ChatInfo and type(C_ChatInfo.SendAddonMessage) == "function" then
            pcall(C_ChatInfo.SendAddonMessage, "D4", "PT\t" .. tostring(seconds) .. "\t0", "RAID")
            pcall(C_ChatInfo.SendAddonMessage, "BigWigs", "P^" .. tostring(seconds), "RAID")
        end
        local function TickLocal()
            if not S.pullState.active or S.pullState.token ~= myToken then
                return
            end
            S.pullState.remaining = S.pullState.remaining - 1
            if S.pullState.remaining <= 0 then
                S.pullState.active = false
                Notify("ready")
                return
            end
            Notify("ready")
            if C_Timer and type(C_Timer.After) == "function" then
                C_Timer.After(1.0, TickLocal)
            end
        end
        if C_Timer and type(C_Timer.After) == "function" then
            C_Timer.After(1.0, TickLocal)
        end
    end
    Notify("ready")
end

function RL:BuildReadyReport()
    local roster = GetRaidRoster()
    local results = self:IsSandboxActive() and EnsureSandbox().ready or S.readyState.results
    local ready, notReady, waiting = {}, {}, {}
    for _, m in ipairs(roster) do
        local st = results[m.name]
        if st == "ready" then
            ready[#ready + 1] = m.name
        elseif st == "notready" then
            notReady[#notReady + 1] = ColoredName(m.name, m.class)
        else
            waiting[#waiting + 1] = m.name
        end
    end

    local lines = {}
    if S.pullState.active then
        lines[#lines + 1] = MakeLine(string.format("Pull-Timer läuft: %d Sek.", S.pullState.remaining), K.COLOR.WARN)
    end
    lines[#lines + 1] = MakeLine(string.format("Bereit: %d / %d", #ready, #roster), K.COLOR.OK)
    if #notReady > 0 then
        lines[#lines + 1] = MakeLine(string.format("Nicht bereit (%d): %s", #notReady, table.concat(notReady, ", ")), K.COLOR.BAD)
    end
    if #waiting > 0 then
        lines[#lines + 1] = MakeLine(string.format("Ohne Antwort (%d): %s", #waiting, table.concat(waiting, ", ")), K.COLOR.MUTED)
    end

    return {
        title = "Kombi-Pull & Ready-Check",
        summary = string.format("Bereit: %d · Offen: %d · Nicht bereit: %d", #ready, #waiting, #notReady),
        lines = lines,
        chatLines = (#notReady > 0) and { "[Ready-Check] Nicht bereit: " .. table.concat(notReady, ", "):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") } or {},
    }
end

-- 5. Zugangs- & Schlüssel-Check
function RL:BuildKeyReport(keyId)
    local db = GetDB()
    if keyId and keyId ~= "" then
        db.keyId = keyId
    end
    keyId = db.keyId or "ony"
    local def = ns.Keys and type(ns.Keys.GetDef) == "function" and ns.Keys:GetDef(keyId) or nil
    local label = def and (def.instance .. " – " .. def.name) or keyId
    local personal = def and def.personal == true or (keyId == "ony")

    local roster = GetRaidRoster()
    local isSb = self:IsSandboxActive()
    local sbKeys = isSb and (EnsureSandbox().keys[keyId] or {}) or nil

    local have, missing, unknown = {}, {}, {}
    for _, m in ipairs(roster) do
        if isSb then
            if not m.hasAddon then
                unknown[#unknown + 1] = m.name
            elseif sbKeys[m.name] then
                have[#have + 1] = ColoredName(m.name, m.class)
            else
                missing[#missing + 1] = ColoredName(m.name, m.class)
            end
        elseif not m.hasAddon then
            unknown[#unknown + 1] = m.name
        else
            local rec = ns.Keys and ns.Keys:GetRecord(m.name) or nil
            if not rec then
                unknown[#unknown + 1] = m.name
            elseif ns.Keys:HasKey(m.name, keyId, true) then
                have[#have + 1] = ColoredName(m.name, m.class)
            else
                missing[#missing + 1] = ColoredName(m.name, m.class)
            end
        end
    end

    local lines, chatLines = {}, {}
    if personal then
        lines[#lines + 1] = MakeLine("Art: Persönlicher Raid-Zugang (Attunement)", K.COLOR.INFO)
        lines[#lines + 1] = MakeLine(string.format("Vorhanden (%d): %s", #have, #have > 0 and "OK" or "keiner"), #have > 0 and K.COLOR.OK or K.COLOR.BAD)
        if #missing > 0 then
            lines[#lines + 1] = MakeLine(string.format("Fehlt (%d): %s", #missing, table.concat(missing, ", ")), K.COLOR.BAD)
            local plain = {}
            for _, nm in ipairs(missing) do
                plain[#plain + 1] = (nm:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
            chatLines[#chatLines + 1] = string.format("[Schlüssel] %s fehlt: %s", def and def.name or keyId, table.concat(plain, ", "))
        else
            lines[#lines + 1] = MakeLine("Alle bekannten Mitglieder besitzen den Zugang.", K.COLOR.OK)
        end
    else
        lines[#lines + 1] = MakeLine("Art: Türöffner (1× im Raid ausreichend)", K.COLOR.INFO)
        if #have > 0 then
            lines[#lines + 1] = MakeLine(string.format("Türöffner vorhanden (%d): %s", #have, table.concat(have, ", ")), K.COLOR.OK)
        else
            lines[#lines + 1] = MakeLine("ACHTUNG: Kein bekannter Türöffner im Raid!", K.COLOR.BAD)
            chatLines[#chatLines + 1] = string.format("[Schlüssel] Kein bekannter Besitzer von '%s' im Raid!", def and def.name or keyId)
        end
    end
    if #unknown > 0 then
        lines[#lines + 1] = MakeLine(string.format("Unbekannt / kein Addon (%d): %s", #unknown, table.concat(unknown, ", ")), K.COLOR.MUTED)
    end

    return {
        title = "Zugangs- & Schlüssel-Check",
        summary = label,
        lines = lines,
        chatLines = chatLines,
    }
end

-- 6. Positions- & AFK-Radar
function RL:BuildPositionReport()
    local roster, zone = GetRaidRoster()
    local offline, afk, dead, wrongZone = {}, {}, {}, {}
    for _, m in ipairs(roster) do
        if not m.online then
            offline[#offline + 1] = ColoredName(m.name, m.class)
        else
            if m.isAFK then
                afk[#afk + 1] = ColoredName(m.name, m.class)
            end
            if m.isDead then
                dead[#dead + 1] = ColoredName(m.name, m.class)
            end
            if m.zone and zone and m.zone ~= zone then
                wrongZone[#wrongZone + 1] = ColoredName(m.name, m.class) .. " (" .. m.zone .. ")"
            end
        end
    end

    local lines, chatLines = {}, {}
    local function Add(label, list, col)
        if #list > 0 then
            lines[#lines + 1] = MakeLine(string.format("%s (%d): %s", label, #list, table.concat(list, ", ")), col)
            local plain = {}
            for _, nm in ipairs(list) do
                plain[#plain + 1] = (nm:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
            chatLines[#chatLines + 1] = string.format("[Radar] %s: %s", label, table.concat(plain, ", "))
        end
    end
    Add("Offline", offline, K.COLOR.BAD)
    Add("AFK", afk, K.COLOR.WARN)
    Add("Tot / Geist", dead, K.COLOR.BAD)
    Add("Außerhalb (" .. zone .. ")", wrongZone, K.COLOR.WARN)
    if #lines == 0 then
        lines[1] = MakeLine("Alle Raid-Mitglieder sind online, lebendig und in " .. zone .. ".", K.COLOR.OK)
    end

    return {
        title = "Positions- & AFK-Radar",
        summary = string.format("Raid-Zone: %s · %d Spieler", zone, #roster),
        lines = lines,
        chatLines = chatLines,
    }
end

-- 7. 1-Klick-Attendance-Snapshot
function RL:TakeAttendanceSnapshot()
    local roster, zone = GetRaidRoster()
    local ts = Now()
    local snap = {
        timestamp = ts,
        date = type(date) == "function" and date("%Y-%m-%d", ts) or "1970-01-01",
        time = type(date) == "function" and date("%H:%M", ts) or "00:00",
        zone = zone,
        leader = OwnName(),
        memberCount = #roster,
        members = {},
    }
    for _, m in ipairs(roster) do
        snap.members[#snap.members + 1] = {
            name = m.name,
            class = m.class,
            subgroup = m.subgroup,
            role = m.role or "",
            discord = m.discord or "",
            online = m.online,
        }
    end
    if self:IsSandboxActive() then
        Print("[Sandbox] Attendance-Snapshot simuliert (nicht in AeternumDB gespeichert).")
        return snap, true
    end
    GetDB()
    local list = AeternumDB.raidAttendance
    list[#list + 1] = snap
    while #list > K.MAX_ATTENDANCE do
        table.remove(list, 1)
    end
    Print(string.format("Attendance-Snapshot gespeichert (%s, %d Spieler).", zone, #roster))
    return snap, false
end

function RL:BuildAttendanceReport(showHistory)
    local lines = {}
    if showHistory then
        GetDB()
        local list = AeternumDB.raidAttendance or {}
        if #list == 0 then
            lines[1] = MakeLine("Noch keine Attendance-Snapshots gespeichert.", K.COLOR.MUTED)
        else
            for i = #list, math.max(1, #list - 14), -1 do
                local s = list[i]
                lines[#lines + 1] = MakeLine(string.format("%s %s – %s (%d Spieler, Lead: %s)",
                    s.date or "", s.time or "", s.zone or "?", s.memberCount or #(s.members or {}), s.leader or "?"), K.COLOR.WHITE)
            end
        end
        return {
            title = "Attendance-Verlauf",
            summary = string.format("Gespeichert: %d / %d", #list, K.MAX_ATTENDANCE),
            lines = lines,
            chatLines = {},
        }
    end
    local roster, zone = GetRaidRoster()
    local withDc = 0
    for _, m in ipairs(roster) do
        if m.discord and m.discord ~= "" then
            withDc = withDc + 1
        end
    end
    lines[1] = MakeLine(string.format("Zone: %s · Besetzung: %d Spieler", zone, #roster), K.COLOR.INFO)
    lines[2] = MakeLine(string.format("Discord-Mapping vorhanden: %d / %d", withDc, #roster), withDc == #roster and K.COLOR.OK or K.COLOR.WARN)
    if self:IsSandboxActive() then
        lines[3] = MakeLine("Hinweis: Sandbox-Modus speichert nur als Vorschau.", K.COLOR.WARN)
    else
        lines[3] = MakeLine("Speichert Zeitstempel, Zone, Name, Klasse, Gruppe & Discord in AeternumDB.raidAttendance.", K.COLOR.MUTED)
    end
    return {
        title = "1-Klick-Attendance-Snapshot",
        summary = string.format("Aktuelle Snapshots: %d", #(AeternumDB.raidAttendance or {})),
        lines = lines,
        chatLines = {},
    }
end

-- 8. Auto-Assist & Gruppen-Check
function RL:RunAutoAssist()
    local roster = GetRaidRoster()
    local promoted = {}
    for _, m in ipairs(roster) do
        if m.online and m.rank == 0 and K.ASSIST_RANKS[m.guildRank] and m.name ~= OwnName() then
            promoted[#promoted + 1] = m.name
            if not self:IsSandboxActive() and self:IsRaidLeader() and type(PromoteToAssistant) == "function" then
                pcall(PromoteToAssistant, m.unit)
            end
        end
    end
    if self:IsSandboxActive() then
        Print("[Sandbox] Auto-Assist simuliert: " .. (#promoted > 0 and table.concat(promoted, ", ") or "keine Beförderungen nötig."))
    elseif #promoted > 0 then
        Print("Auto-Assist vergeben an: " .. table.concat(promoted, ", "))
    else
        Print("Alle berechtigten Gildenränge haben bereits Assist.")
    end
    return promoted
end

function RL:BuildGroupCheckReport()
    local roster = GetRaidRoster()
    local groups = {}
    for g = 1, 8 do
        groups[g] = { members = {}, healers = 0, tanks = 0, classes = {} }
    end
    for _, m in ipairs(roster) do
        local g = groups[m.subgroup] or groups[1]
        g.members[#g.members + 1] = m
        if m.class then g.classes[m.class] = true end
        local role = m.role or ""
        if role == "" and ns.BiSScore and type(ns.BiSScore.GetAllScores) == "function" then
            local rec = ns.BiSScore:GetAllScores()[m.name]
            if rec and K.HEALER_SPECS[rec.spec] then role = "H" end
        end
        if role == "H" then g.healers = g.healers + 1 end
        if role == "T" then g.tanks = g.tanks + 1 end
    end

    local lines, chatLines = {}, {}
    for g = 1, 8 do
        local gr = groups[g]
        if #gr.members > 0 then
            local notes = {}
            if gr.healers == 0 then notes[#notes + 1] = "kein Heiler" end
            if not gr.classes["SHAMAN"] and not gr.classes["PALADIN"] then notes[#notes + 1] = "kein Scham./Pala" end
            if #gr.members < 5 then notes[#notes + 1] = string.format("%d/5 Plätze", #gr.members) end
            local col = (#notes == 0) and K.COLOR.OK or K.COLOR.WARN
            local suffix = #notes > 0 and (" — " .. table.concat(notes, ", ")) or " — OK"
            lines[#lines + 1] = MakeLine(string.format("Gruppe %d (%d)%s", g, #gr.members, suffix), col)
            if #notes > 0 and gr.healers == 0 then
                chatLines[#chatLines + 1] = string.format("[Gruppen] Gruppe %d hat keinen Heiler.", g)
            end
        end
    end
    return {
        title = "Auto-Assist & Gruppen-Check",
        summary = string.format("%d Spieler in aktiven Gruppen", #roster),
        lines = lines,
        chatLines = chatLines,
    }
end

-- 9. Raid-Cooldown-Übersicht (Live-Tracker)
function RL:RequestCooldownSync()
    if self:IsSandboxActive() then
        Notify("cooldowns")
        return
    end
    local own = OwnName()
    if own ~= "" then
        local _, cls = UnitClass("player")
        for _, cd in ipairs(ScanOwnCooldowns()) do
            StoreCooldown(own, cls or "", cd.cdKey, cd.rem, cd.dur, "local", false)
        end
    end
    if ns.Sync and self:IsRaidLeader() then
        S.reqSeq = S.reqSeq + 1
        ns.Sync:SendRaid(string.format("RLQ|%d|CD|0", S.reqSeq))
    end
    Notify("cooldowns")
end

function RL:GetCooldownList()
    local nowClk = Clock()
    if self:IsSandboxActive() then
        local list = {}
        for _, item in ipairs(EnsureSandbox().cds) do
            local def = K.CD_BY_KEY[item.cdKey]
            local rem = math.max(0, math.floor((item.readyAt or 0) - nowClk + 0.5))
            list[#list + 1] = {
                name = item.name,
                class = item.class,
                cdKey = item.cdKey,
                label = def and def.label or item.cdKey,
                icon = def and def.icon or "",
                rem = rem,
                dur = item.dur,
                noAddon = item.noAddon,
            }
        end
        return list
    end
    local list = {}
    for _, perSpell in pairs(S.cdData) do
        for _, rec in pairs(perSpell) do
            local def = K.CD_BY_KEY[rec.cdKey]
            local rem = math.max(0, math.floor((rec.readyAt or 0) - nowClk + 0.5))
            list[#list + 1] = {
                name = rec.name,
                class = rec.class,
                cdKey = rec.cdKey,
                label = def and def.label or rec.cdKey,
                icon = def and def.icon or "",
                rem = rem,
                dur = rec.dur,
                noAddon = rec.noAddon,
            }
        end
    end
    table.sort(list, function(a, b)
        if (a.rem == 0) ~= (b.rem == 0) then
            return a.rem == 0
        end
        if a.rem ~= b.rem then
            return a.rem < b.rem
        end
        return a.name < b.name
    end)
    return list
end

-- 11. Wipe-Status
function RL:BuildWipeReport()
    local roster, zone = GetRaidRoster()
    local isSb = self:IsSandboxActive()
    local sb = isSb and EnsureSandbox() or nil
    local dead, outside, lowMana, buffed, alive = {}, {}, {}, 0, 0
    for _, m in ipairs(roster) do
        if not m.online then
            -- überspringen
        elseif m.isDead then
            dead[#dead + 1] = ColoredName(m.name, m.class)
        else
            alive = alive + 1
            if m.zone ~= zone then
                outside[#outside + 1] = ColoredName(m.name, m.class) .. " (" .. m.zone .. ")"
            end
            if K.REZZ_CLASSES[m.class] and (m.manaPct or 0) < 50 then
                lowMana[#lowMana + 1] = ColoredName(m.name, m.class) .. string.format(" (%d%%)", m.manaPct or 0)
            end
            local flags = isSb and (sb.buffs[m.name] or {}) or (m.visible and GetUnitBuffFlags(m.unit) or {})
            if flags.stamina and flags.motw then
                buffed = buffed + 1
            end
        end
    end
    local buffPct = alive > 0 and math.floor((buffed * 100 / alive) + 0.5) or 0
    local lines = {
        MakeLine(string.format("Buff-Stand (Ausdauer + MdW): %d%% (%d / %d lebend)", buffPct, buffed, alive), buffPct >= 80 and K.COLOR.OK or K.COLOR.WARN),
    }
    if #dead > 0 then
        lines[#lines + 1] = MakeLine(string.format("Tot / Geist (%d): %s", #dead, table.concat(dead, ", ")), K.COLOR.BAD)
    else
        lines[#lines + 1] = MakeLine("Niemand tot.", K.COLOR.OK)
    end
    if #outside > 0 then
        lines[#lines + 1] = MakeLine(string.format("Noch unterwegs (%d): %s", #outside, table.concat(outside, ", ")), K.COLOR.WARN)
    end
    if #lowMana > 0 then
        lines[#lines + 1] = MakeLine(string.format("Rezzer unter 50%% Mana (%d): %s", #lowMana, table.concat(lowMana, ", ")), K.COLOR.WARN)
    else
        lines[#lines + 1] = MakeLine("Alle lebenden Rezzer >= 50% Mana.", K.COLOR.OK)
    end
    return {
        title = "Wipe-Status",
        summary = string.format("Lebend: %d · Tot: %d · Buffs: %d%%", alive, #dead, buffPct),
        lines = lines,
        chatLines = (#dead > 0) and { string.format("[Wipe-Status] Noch tot: %d | Buffs: %d%%", #dead, buffPct) } or {},
    }
end

-- Chat-Ausgabe (immer nur direkt aus dem Button-Klick-Hardware-Event!)
function RL:PostReportToRaid(chatLines)
    if type(chatLines) ~= "table" or #chatLines == 0 then
        return
    end
    local limit = math.min(4, #chatLines)
    if self:IsSandboxActive() then
        for i = 1, limit do
            Print("[Sandbox → /raid] " .. tostring(chatLines[i]))
        end
        return
    end
    if not self:IsRaidLeader() or type(SendChatMessage) ~= "function" then
        Print("In /raid posten ist nur für den Raid-Leiter im Schlachtzug möglich.", true)
        return
    end
    for i = 1, limit do
        local text = tostring(chatLines[i]):sub(1, 240)
        pcall(SendChatMessage, text, "RAID")
    end
end

-- ---------------------------------------------------------------------------
-- Initialisierung & Events

function RL:Init()
    if S.initialized then
        return
    end
    S.initialized = true
    GetDB()

    if ns.Sync and type(ns.Sync.RegisterHandler) == "function" then
        ns.Sync:RegisterHandler("RLQ", HandleQuery)
        ns.Sync:RegisterHandler("RLG", HandleGearResp)
        ns.Sync:RegisterHandler("RLC", HandleConsResp)
        ns.Sync:RegisterHandler("RLCD", HandleCdResp)
    end

    local f = CreateFrame("Frame")
    S.evFrame = f
    pcall(f.RegisterEvent, f, "GROUP_ROSTER_UPDATE")
    pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
    pcall(f.RegisterEvent, f, "READY_CHECK")
    pcall(f.RegisterEvent, f, "READY_CHECK_CONFIRM")
    pcall(f.RegisterEvent, f, "READY_CHECK_FINISHED")
    pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_SUCCEEDED")

    f:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
        if event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD" then
            Notify("visibility")
        elseif event == "READY_CHECK" then
            S.readyState = { active = true, startedAt = Now(), results = {} }
            Notify("ready")
        elseif event == "READY_CHECK_CONFIRM" then
            if type(arg1) == "string" then
                local nm = UnitName(arg1)
                if nm and not IsSecret(nm) then
                    local resolved = ResolveRaidSender(ns:StripRealm(nm))
                    S.readyState.results[resolved] = (not IsSecret(arg2) and arg2 == true) and "ready" or "notready"
                    Notify("ready")
                end
            end
        elseif event == "READY_CHECK_FINISHED" then
            S.readyState.active = false
            Notify("ready")
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" and arg1 == "player" then
            local spellId = not IsSecret(arg3) and tonumber(arg3) or nil
            local def = spellId and K.CD_BY_SPELL[spellId] or nil
            if def and type(IsInRaid) == "function" and IsInRaid() then
                local _, cls = UnitClass("player")
                StoreCooldown(OwnName(), cls or def.class, def.key, def.cd, def.cd, "local", false)
                if ns.Sync then
                    ns.Sync:SendRaid(string.format("RLCD|%d|%d|%d", spellId, def.cd, def.cd))
                end
                Notify("cooldowns")
            end
        end
    end)

    if ns and type(ns.RegisterRosterListener) == "function" then
        ns:RegisterRosterListener(function()
            Notify("visibility")
        end)
    end
end
