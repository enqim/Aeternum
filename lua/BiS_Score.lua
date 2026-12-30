local _, ns = ...

-- Aeternum BiS-Readiness-Score (0 bis 10.000, entspricht 0,00 % bis 100,00 %).
-- Eigenständiges Berechnungsmodul:
--   * Kombiniert direkte BiS-Treffer (löst Trinket-/Proc-/Relikt-Probleme) mit
--     Spec-gewichteten Stat-Vergleichen (live via GetItemStats + API-Fallback aus BiS_Gear.lua).
--   * Verzauberungen werden getrennt ausgewiesen (enchanted / enchantTotal).
--   * Zunächst rein lokal; equipmentOverride, SavedVariables-Snapshot und Callbacks
--     ermöglichen spätere Erweiterungen (Profil, Sync, Gilden-/Raid-Übersicht).

ns.BiSScore = ns.BiSScore or {}
local S = ns.BiSScore

S.VERSION = 3
S.SCALE_MAX = 10000

-- Slot-Definitionen in Charakterfenster-Reihenfolge
S.SLOT_DEFS = {
    { key = "head",      token = "HeadSlot",          enchantKey = "head",      label = "Kopf",               weight = 1.00 },
    { key = "neck",      token = "NeckSlot",          enchantKey = "neck",      label = "Hals",               weight = 0.56 },
    { key = "shoulders", token = "ShoulderSlot",      enchantKey = "shoulders", label = "Schultern",          weight = 0.75 },
    { key = "back",      token = "BackSlot",          enchantKey = "back",      label = "Rücken",             weight = 0.56 },
    { key = "chest",     token = "ChestSlot",         enchantKey = "chest",     label = "Brust",              weight = 1.00 },
    { key = "wrists",    token = "WristSlot",         enchantKey = "wrists",    label = "Handgelenke",        weight = 0.56 },
    { key = "hands",     token = "HandsSlot",         enchantKey = "hands",     label = "Hände",              weight = 0.75 },
    { key = "waist",     token = "WaistSlot",         enchantKey = "waist",     label = "Taille",             weight = 0.75 },
    { key = "legs",      token = "LegsSlot",          enchantKey = "legs",      label = "Beine",              weight = 1.00 },
    { key = "feet",      token = "FeetSlot",          enchantKey = "feet",      label = "Füße",               weight = 0.75 },
    { key = "finger1",   token = "Finger0Slot",       enchantKey = nil,         label = "Ring 1",             weight = 0.56 },
    { key = "finger2",   token = "Finger1Slot",       enchantKey = nil,         label = "Ring 2",             weight = 0.56 },
    { key = "trinket1",  token = "Trinket0Slot",      enchantKey = nil,         label = "Schmuck 1",          weight = 0.80 },
    { key = "trinket2",  token = "Trinket1Slot",      enchantKey = nil,         label = "Schmuck 2",          weight = 0.80 },
    { key = "mainhand",  token = "MainHandSlot",      enchantKey = "weapon",    label = "Waffe",              weight = 1.50 },
    { key = "offhand",   token = "SecondaryHandSlot", enchantKey = "shield",    label = "Schild / Nebenhand", weight = 0.70 },
    { key = "ranged",    token = "RangedSlot",        enchantKey = "ranged",    label = "Fernkampf",          weight = 0.55 },
}

local SLOT_DEF_BY_KEY = {}
for _, def in ipairs(S.SLOT_DEFS) do
    SLOT_DEF_BY_KEY[def.key] = def
end

-- Verzauberungs-Slots -> Anzeige-Label & zugehöriger Gear-Key
local ENCHANT_SLOT_INFO = {
    head      = { gearKey = "head",     token = "HeadSlot",          label = "Kopf" },
    neck      = { gearKey = "neck",     token = "NeckSlot",          label = "Hals" },
    shoulders = { gearKey = "shoulders",token = "ShoulderSlot",      label = "Schultern" },
    back      = { gearKey = "back",     token = "BackSlot",          label = "Rücken" },
    chest     = { gearKey = "chest",    token = "ChestSlot",         label = "Brust" },
    wrists    = { gearKey = "wrists",   token = "WristSlot",         label = "Handgelenke" },
    hands     = { gearKey = "hands",    token = "HandsSlot",         label = "Hände" },
    legs      = { gearKey = "legs",     token = "LegsSlot",          label = "Beine" },
    feet      = { gearKey = "feet",     token = "FeetSlot",          label = "Füße" },
    weapon    = { gearKey = "mainhand", token = "MainHandSlot",      label = "Waffe" },
    shield    = { gearKey = "offhand",  token = "SecondaryHandSlot", label = "Schild / Nebenhand" },
    ranged    = { gearKey = "ranged",   token = "RangedSlot",        label = "Fernkampf" },
}

local ENCHANT_ORDER = {
    "head", "neck", "shoulders", "back", "chest", "wrists",
    "hands", "legs", "feet", "weapon", "shield", "ranged",
}

-- Stat-Gewichte je Klasse & Spezialisierung (WoW: Forever, Stufe 60, Rating-Skala).
-- Hinweis: Caster/Heiler gewichten sowohl crit/hit/haste als auch spellCrit/spellHit/spellHaste,
-- weil Forever Items teilweise allgemeine Ratings nutzen. Heiler gewichten heal und sp.
S.SPEC_WEIGHTS = {
    WARRIOR = {
        protection = {
            str = 1.6, agi = 1.2, sta = 2.6, ap = 0.7, hit = 2.4, crit = 1.3, haste = 0.9,
            exp = 2.6, arp = 0.5, def = 2.2, dodge = 1.7, parry = 1.7, block = 1.3, bv = 0.7,
            armor = 0.08, dps = 3.2,
        },
        arms = {
            str = 2.4, agi = 1.5, sta = 0.5, ap = 1.0, hit = 2.8, crit = 2.2, haste = 1.5,
            exp = 2.1, arp = 1.4, dps = 6.5,
        },
        fury = {
            str = 2.4, agi = 1.6, sta = 0.4, ap = 1.0, hit = 3.0, crit = 2.2, haste = 1.7,
            exp = 2.4, arp = 1.4, dps = 6.8,
        },
    },
    PALADIN = {
        holy = {
            int = 2.0, spi = 0.9, sta = 0.4, heal = 1.6, sp = 1.4, mp5 = 2.8,
            crit = 1.5, spellCrit = 1.5, haste = 1.0, spellHaste = 1.0,
        },
        protection = {
            str = 1.4, agi = 0.8, sta = 2.5, int = 1.2, spi = 0.3, sp = 1.8, heal = 0.5,
            ap = 0.4, hit = 1.9, spellHit = 1.4, crit = 0.9, spellCrit = 0.9, haste = 0.7,
            spellHaste = 0.7, exp = 1.8, def = 2.2, dodge = 1.6, parry = 1.6, block = 1.4,
            bv = 0.8, mp5 = 1.0, armor = 0.08, dps = 2.5,
        },
        retribution = {
            str = 2.4, agi = 1.4, sta = 0.5, int = 0.8, ap = 1.0, sp = 0.8, hit = 2.7,
            spellHit = 0.8, crit = 2.1, spellCrit = 0.7, haste = 1.5, spellHaste = 0.5,
            exp = 2.0, arp = 0.9, mp5 = 0.5, dps = 6.2,
        },
    },
    HUNTER = {
        beastmastery = {
            agi = 2.4, str = 0.4, sta = 0.4, int = 0.9, spi = 0.3, ap = 1.0, rap = 1.1,
            hit = 2.8, crit = 2.1, haste = 1.6, arp = 1.1, mp5 = 0.6, dps = 6.5,
        },
        marksmanship = {
            agi = 2.5, str = 0.4, sta = 0.4, int = 1.0, spi = 0.3, ap = 1.0, rap = 1.2,
            hit = 2.8, crit = 2.2, haste = 1.6, arp = 1.2, mp5 = 0.6, dps = 6.8,
        },
        survival = {
            agi = 2.6, str = 0.5, sta = 0.6, int = 0.9, spi = 0.3, ap = 1.0, rap = 1.1,
            hit = 2.8, crit = 2.3, haste = 1.5, arp = 1.1, mp5 = 0.6, dps = 6.4,
        },
    },
    ROGUE = {
        assassination = {
            agi = 2.4, str = 1.1, sta = 0.4, ap = 1.0, hit = 2.9, crit = 2.0, haste = 1.9,
            exp = 2.2, arp = 1.1, dps = 6.6,
        },
        combat = {
            agi = 2.4, str = 1.2, sta = 0.4, ap = 1.0, hit = 2.9, crit = 2.1, haste = 2.0,
            exp = 2.5, arp = 1.3, dps = 6.8,
        },
        subtlety = {
            agi = 2.5, str = 1.1, sta = 0.4, ap = 1.0, hit = 2.7, crit = 2.2, haste = 1.7,
            exp = 2.1, arp = 1.3, dps = 6.5,
        },
    },
    PRIEST = {
        discipline = {
            int = 1.9, spi = 1.8, sta = 0.5, heal = 1.6, sp = 1.4, mp5 = 2.7,
            crit = 1.2, spellCrit = 1.2, haste = 1.3, spellHaste = 1.3,
        },
        holy = {
            int = 1.9, spi = 2.0, sta = 0.4, heal = 1.7, sp = 1.4, mp5 = 2.6,
            crit = 1.2, spellCrit = 1.2, haste = 1.1, spellHaste = 1.1,
        },
        shadow = {
            int = 1.4, spi = 0.9, sta = 0.5, sp = 1.9, hit = 2.5, spellHit = 2.5,
            crit = 1.4, spellCrit = 1.4, haste = 1.6, spellHaste = 1.6, mp5 = 1.0,
        },
    },
    SHAMAN = {
        elemental = {
            int = 1.6, spi = 0.6, sta = 0.4, sp = 1.9, hit = 2.5, spellHit = 2.5,
            crit = 1.9, spellCrit = 1.9, haste = 1.6, spellHaste = 1.6, mp5 = 1.2,
        },
        enhancement = {
            str = 2.1, agi = 1.5, sta = 0.5, int = 1.0, ap = 1.0, sp = 0.9, hit = 2.6,
            spellHit = 0.9, crit = 2.0, spellCrit = 0.7, haste = 1.7, spellHaste = 0.6,
            exp = 2.0, arp = 1.0, mp5 = 0.5, dps = 6.2,
        },
        restoration = {
            int = 1.8, spi = 0.8, sta = 0.4, heal = 1.7, sp = 1.4, mp5 = 3.0,
            crit = 1.3, spellCrit = 1.3, haste = 1.3, spellHaste = 1.3,
        },
    },
    MAGE = {
        frost = {
            int = 1.6, spi = 0.7, sta = 0.4, sp = 1.9, hit = 2.6, spellHit = 2.6,
            crit = 1.6, spellCrit = 1.6, haste = 1.7, spellHaste = 1.7, mp5 = 0.8,
        },
        arcane = {
            int = 2.0, spi = 1.0, sta = 0.4, sp = 1.8, hit = 2.5, spellHit = 2.5,
            crit = 1.6, spellCrit = 1.6, haste = 1.7, spellHaste = 1.7, mp5 = 1.2,
        },
        fire = {
            int = 1.5, spi = 0.6, sta = 0.4, sp = 1.9, hit = 2.6, spellHit = 2.6,
            crit = 2.0, spellCrit = 2.0, haste = 1.5, spellHaste = 1.5, mp5 = 0.8,
        },
    },
    WARLOCK = {
        affliction = {
            int = 1.4, spi = 0.8, sta = 0.7, sp = 2.0, hit = 2.6, spellHit = 2.6,
            crit = 1.3, spellCrit = 1.3, haste = 1.6, spellHaste = 1.6, mp5 = 0.6,
        },
        demonology = {
            int = 1.6, spi = 0.8, sta = 0.8, sp = 1.9, hit = 2.5, spellHit = 2.5,
            crit = 1.6, spellCrit = 1.6, haste = 1.5, spellHaste = 1.5, mp5 = 0.6,
        },
        destruction = {
            int = 1.5, spi = 0.6, sta = 0.5, sp = 1.9, hit = 2.6, spellHit = 2.6,
            crit = 2.0, spellCrit = 2.0, haste = 1.6, spellHaste = 1.6, mp5 = 0.6,
        },
    },
    DRUID = {
        balance = {
            int = 1.6, spi = 0.9, sta = 0.4, sp = 1.9, hit = 2.5, spellHit = 2.5,
            crit = 1.8, spellCrit = 1.8, haste = 1.6, spellHaste = 1.6, mp5 = 1.1,
        },
        feral = {
            str = 2.0, agi = 2.3, sta = 1.4, int = 0.4, spi = 0.2, ap = 1.0, fap = 1.1,
            hit = 2.6, crit = 2.1, haste = 1.6, exp = 2.0, arp = 1.0, def = 1.0,
            dodge = 1.0, armor = 0.05,
        },
        restoration = {
            int = 1.8, spi = 2.0, sta = 0.4, heal = 1.7, sp = 1.4, mp5 = 2.5,
            crit = 1.1, spellCrit = 1.1, haste = 1.3, spellHaste = 1.3,
        },
    },
}

-- Welche Klassen/Specs profitieren von Waffen-DPS (mainhand / offhand / ranged)?
local MELEE_DPS_SPECS = {
    WARRIOR  = { protection = true, arms = true, fury = true },
    ROGUE    = { assassination = true, combat = true, subtlety = true },
    PALADIN  = { retribution = true, protection = true },
    SHAMAN   = { enhancement = true },
}

local TALENT_TABS = {
    WARRIOR = { "arms", "fury", "protection" },
    PALADIN = { "holy", "protection", "retribution" },
    HUNTER  = { "beastmastery", "marksmanship", "survival" },
    ROGUE   = { "assassination", "combat", "subtlety" },
    PRIEST  = { "discipline", "holy", "shadow" },
    SHAMAN  = { "elemental", "enhancement", "restoration" },
    MAGE    = { "arcane", "fire", "frost" },
    WARLOCK = { "affliction", "demonology", "destruction" },
    DRUID   = { "balance", "feral", "restoration" },
}

-- GetItemStats()-Rückgabeschlüssel -> kanonische Kurzschlüssel
local STAT_KEY_MAP = {
    ITEM_MOD_STRENGTH_SHORT                = "str",
    ITEM_MOD_AGILITY_SHORT                 = "agi",
    ITEM_MOD_STAMINA_SHORT                 = "sta",
    ITEM_MOD_INTELLECT_SHORT               = "int",
    ITEM_MOD_SPIRIT_SHORT                  = "spi",
    ITEM_MOD_ATTACK_POWER_SHORT            = "ap",
    ITEM_MOD_RANGED_ATTACK_POWER_SHORT     = "rap",
    ITEM_MOD_FERAL_ATTACK_POWER_SHORT      = "fap",
    ITEM_MOD_SPELL_POWER_SHORT             = "sp",
    ITEM_MOD_SPELL_DAMAGE_DONE_SHORT       = "sp",
    ITEM_MOD_SPELL_HEALING_DONE_SHORT      = "heal",
    ITEM_MOD_HIT_RATING_SHORT              = "hit",
    ITEM_MOD_HIT_MELEE_RATING_SHORT        = "hit",
    ITEM_MOD_HIT_RANGED_RATING_SHORT       = "hit",
    ITEM_MOD_HIT_SPELL_RATING_SHORT        = "spellHit",
    ITEM_MOD_CRIT_RATING_SHORT             = "crit",
    ITEM_MOD_CRIT_MELEE_RATING_SHORT       = "crit",
    ITEM_MOD_CRIT_RANGED_RATING_SHORT      = "crit",
    ITEM_MOD_CRIT_SPELL_RATING_SHORT       = "spellCrit",
    ITEM_MOD_HASTE_RATING_SHORT            = "haste",
    ITEM_MOD_HASTE_MELEE_RATING_SHORT      = "haste",
    ITEM_MOD_HASTE_RANGED_RATING_SHORT     = "haste",
    ITEM_MOD_HASTE_SPELL_RATING_SHORT      = "spellHaste",
    ITEM_MOD_EXPERTISE_RATING_SHORT        = "exp",
    ITEM_MOD_ARMOR_PENETRATION_RATING_SHORT= "arp",
    ITEM_MOD_DEFENSE_SKILL_RATING_SHORT    = "def",
    ITEM_MOD_DODGE_RATING_SHORT            = "dodge",
    ITEM_MOD_PARRY_RATING_SHORT            = "parry",
    ITEM_MOD_BLOCK_RATING_SHORT            = "block",
    ITEM_MOD_BLOCK_VALUE_SHORT             = "bv",
    ITEM_MOD_POWER_REGEN0_SHORT            = "mp5",
    ITEM_MOD_MANA_REGENERATION_SHORT       = "mp5",
    ITEM_MOD_ARMOR_SHORT                   = "armor",
    RESISTANCE0_NAME                       = "armor",
    ITEM_MOD_DAMAGE_PER_SECOND_SHORT       = "dps",
    ITEM_MOD_SHADOW_DAMAGE_SHORT           = "sp",
    ITEM_MOD_FIRE_DAMAGE_SHORT             = "sp",
    ITEM_MOD_FROST_DAMAGE_SHORT            = "sp",
    ITEM_MOD_ARCANE_DAMAGE_SHORT           = "sp",
    ITEM_MOD_NATURE_DAMAGE_SHORT           = "sp",
    ITEM_MOD_HOLY_DAMAGE_SHORT             = "sp",
    -- Langformen ohne _SHORT (moderne Retail/Forever-Engine)
    ITEM_MOD_STRENGTH                      = "str",
    ITEM_MOD_AGILITY                       = "agi",
    ITEM_MOD_STAMINA                       = "sta",
    ITEM_MOD_INTELLECT                     = "int",
    ITEM_MOD_SPIRIT                        = "spi",
    ITEM_MOD_ATTACK_POWER                  = "ap",
    ITEM_MOD_RANGED_ATTACK_POWER           = "rap",
    ITEM_MOD_FERAL_ATTACK_POWER            = "fap",
    ITEM_MOD_SPELL_POWER                   = "sp",
    ITEM_MOD_SPELL_DAMAGE_DONE             = "sp",
    ITEM_MOD_SPELL_HEALING_DONE            = "heal",
    ITEM_MOD_HIT_RATING                    = "hit",
    ITEM_MOD_HIT_MELEE_RATING              = "hit",
    ITEM_MOD_HIT_RANGED_RATING             = "hit",
    ITEM_MOD_HIT_SPELL_RATING              = "spellHit",
    ITEM_MOD_CRIT_RATING                   = "crit",
    ITEM_MOD_CRIT_MELEE_RATING             = "crit",
    ITEM_MOD_CRIT_RANGED_RATING            = "crit",
    ITEM_MOD_CRIT_SPELL_RATING             = "spellCrit",
    ITEM_MOD_HASTE_RATING                  = "haste",
    ITEM_MOD_HASTE_MELEE_RATING            = "haste",
    ITEM_MOD_HASTE_RANGED_RATING           = "haste",
    ITEM_MOD_HASTE_SPELL_RATING            = "spellHaste",
    ITEM_MOD_EXPERTISE_RATING              = "exp",
    ITEM_MOD_ARMOR_PENETRATION_RATING      = "arp",
    ITEM_MOD_DEFENSE_SKILL_RATING          = "def",
    ITEM_MOD_DODGE_RATING                  = "dodge",
    ITEM_MOD_PARRY_RATING                  = "parry",
    ITEM_MOD_BLOCK_RATING                  = "block",
    ITEM_MOD_BLOCK_VALUE                   = "bv",
    ITEM_MOD_POWER_REGEN0                  = "mp5",
    ITEM_MOD_MANA_REGENERATION             = "mp5",
    ITEM_MOD_ARMOR                         = "armor",
    ITEM_MOD_DAMAGE_PER_SECOND             = "dps",
}

local callbacks = {}

-- ---------------------------------------------------------------------------
-- Hilfsfunktionen

local function Clamp(v, lo, hi)
    if v < lo then
        return lo
    elseif v > hi then
        return hi
    end
    return v
end

local function GetSlotWeight(classToken, slotKey)
    if classToken == "HUNTER" then
        if slotKey == "ranged" then
            return 1.50
        elseif slotKey == "mainhand" then
            return 0.85
        elseif slotKey == "offhand" then
            return 0.45
        end
    end
    local def = SLOT_DEF_BY_KEY[slotKey]
    return def and def.weight or 0.5
end

local function DpsFactorForSlot(classToken, specKey, slotKey)
    if classToken == "HUNTER" then
        return slotKey == "ranged" and 1.0 or 0.0
    end
    local cMap = MELEE_DPS_SPECS[classToken]
    if not (cMap and cMap[specKey]) then
        return 0.0
    end
    if slotKey == "mainhand" then
        return 1.0
    elseif slotKey == "offhand" then
        return 0.5
    end
    return 0.0
end

local function GetGearChoices(classToken, specKey, phaseKey, slotKey)
    local g = type(ns.BiSGear) == "table" and ns.BiSGear[classToken] or nil
    local s = type(g) == "table" and g[specKey] or nil
    local p = type(s) == "table" and s[phaseKey] or nil
    local list = type(p) == "table" and p[slotKey] or nil
    if type(list) == "table" and #list > 0 then
        return list
    end
    return nil
end

local function ItemMeta(id)
    if not id or type(ns.BiSGearItems) ~= "table" then
        return nil
    end
    return ns.BiSGearItems[id]
end

local function SafeGetItemInfo(item)
    if not item then
        return nil
    end
    local fn = (C_Item and type(C_Item.GetItemInfo) == "function" and C_Item.GetItemInfo)
        or (type(GetItemInfo) == "function" and GetItemInfo)
        or nil
    if fn then
        local ok, n1, n2, n3, n4, n5, n6, n7, n8, n9 = pcall(fn, item)
        if ok and n1 ~= nil then
            return n1, n2, n3, n4, n5, n6, n7, n8, n9
        end
    end
    if C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then
        local id = tonumber(item)
        if not id and type(item) == "string" then
            id = tonumber(item:match("item:(%d+)"))
        end
        if id then
            pcall(C_Item.RequestLoadItemDataByID, id)
        end
    end
    return nil
end

local function AddParsedStat(out, key, val)
    local num = tonumber(val)
    if key and num and num > 0 then
        out[key] = (out[key] or 0) + num
        return true
    end
    return false
end

local function ParseTooltipLine(text, out)
    if type(text) ~= "string" or text == "" then
        return false
    end
    if text:find("^%(%d+%)%s*Set:") or text:find("^Benutzen:") or text:find("^Trefferchance:") or text:find("^Verzaubert:") then
        return false
    end
    local hitAny = false
    local lower = text:lower()

    -- Waffen-DPS: "(41,4 Schaden pro Sekunde)" oder "(41.4 Schaden pro Sekunde)"
    local dpsStr = text:match("%((%d+[.,]?%d*)%s+Schaden pro Sekunde%)")
    if dpsStr then
        dpsStr = dpsStr:gsub(",", ".")
        if AddParsedStat(out, "dps", tonumber(dpsStr)) then
            hitAny = true
        end
    end

    -- Rüstung: "109 Rüstung"
    local armorVal = text:match("^(%d+)%s+Rüstung$") or text:match("^%+(%d+)%s+Rüstung$")
    if armorVal and AddParsedStat(out, "armor", armorVal) then
        hitAny = true
    end

    -- "Anlegen:"-Effekte (Classic / Forever)
    if lower:find("^anlegen:") then
        local spBoth = text:match("zugefügten Schaden und Heilung um bis zu (%d+)")
        if spBoth and AddParsedStat(out, "sp", spBoth) then
            hitAny = true
        end
        local healOnly = text:match("verursachte Heilung um bis zu (%d+)")
        if healOnly and AddParsedStat(out, "heal", healOnly) then
            hitAny = true
        end
        local spSchool = text:match("zugefügten Schaden um bis zu (%d+)")
        if spSchool and not spBoth and AddParsedStat(out, "sp", spSchool) then
            hitAny = true
        end
        local rap = text:match("Distanzangriffskraft um (%d+)") or text:match("%+(%d+)%s*Distanzangriffskraft")
        if rap and AddParsedStat(out, "rap", rap) then
            hitAny = true
        end
        local fap = (lower:find("katzengestalt") or lower:find("bärengestalt") or lower:find("tiergestalt"))
            and text:match("Angriffskraft[^%d]*(%d+)") or nil
        if fap and AddParsedStat(out, "fap", fap) then
            hitAny = true
        end
        if not rap and not fap then
            local ap = text:match("Angriffskraft um (%d+)") or text:match("%+(%d+)%s*Angriffskraft")
            if ap and AddParsedStat(out, "ap", ap) then
                hitAny = true
            end
        end
        local sCritPct = text:match("kritischen Treffer durch Zauber[^%d]*(%d+)%%")
        if sCritPct and AddParsedStat(out, "spellCrit", tonumber(sCritPct) * 14) then
            hitAny = true
        elseif not sCritPct then
            local critPct = text:match("kritischen Treffer zu erzielen[^%d]*(%d+)%%")
            if critPct and AddParsedStat(out, "crit", tonumber(critPct) * 14) then
                hitAny = true
            end
        end
        local sHitPct = text:match("Zaubern zu treffen[^%d]*(%d+)%%") or text:match("Trefferchance mit Zaubern[^%d]*(%d+)%%")
        if sHitPct and AddParsedStat(out, "spellHit", tonumber(sHitPct) * 10) then
            hitAny = true
        else
            local hitPct = text:match("zu treffen[^%d]*(%d+)%%") or text:match("Trefferchance[^%d]*(%d+)%%")
            if hitPct and AddParsedStat(out, "hit", tonumber(hitPct) * 10) then
                hitAny = true
            end
        end
        local mp5 = text:match("alle 5 Sek%.%s*(%d+)%s*Mana")
        if mp5 and AddParsedStat(out, "mp5", mp5) then
            hitAny = true
        end
        local def = text:match("Verteidigung[^%d]*(%d+)")
        if def and AddParsedStat(out, "def", math.floor(tonumber(def) * 1.5 + 0.5)) then
            hitAny = true
        end
        local dodge = text:match("auszuweichen[^%d]*(%d+)%%")
        if dodge and AddParsedStat(out, "dodge", tonumber(dodge) * 12) then
            hitAny = true
        end
        local parry = text:match("parieren[^%d]*(%d+)%%")
        if parry and AddParsedStat(out, "parry", tonumber(parry) * 15) then
            hitAny = true
        end
        local block = text:match("Schild zu blocken[^%d]*(%d+)%%")
        if block and AddParsedStat(out, "block", tonumber(block) * 5) then
            hitAny = true
        end
        local bv = text:match("Blockwert[^%d]*(%d+)")
        if bv and AddParsedStat(out, "bv", bv) then
            hitAny = true
        end
        return hitAny
    end

    -- Basis- & Rating-Zeilen: "+18 Stärke", "+20 Trefferwert", usw.
    local plusVal, rest = text:match("^%+(%d+)%s+(.+)$")
    if plusVal and rest then
        local r = rest:lower()
        if r:find("^stärke") then return AddParsedStat(out, "str", plusVal)
        elseif r:find("^beweglichkeit") then return AddParsedStat(out, "agi", plusVal)
        elseif r:find("^ausdauer") then return AddParsedStat(out, "sta", plusVal)
        elseif r:find("^intelligenz") then return AddParsedStat(out, "int", plusVal)
        elseif r:find("^willenskraft") then return AddParsedStat(out, "spi", plusVal)
        elseif r:find("distanzangriffskraft") then return AddParsedStat(out, "rap", plusVal)
        elseif r:find("angriffskraft") then return AddParsedStat(out, "ap", plusVal)
        elseif r:find("zaubermacht") or r:find("schadenszauber") then return AddParsedStat(out, "sp", plusVal)
        elseif r:find("heilzauber") then return AddParsedStat(out, "heal", plusVal)
        elseif r:find("kritischer zaubertrefferwert") then return AddParsedStat(out, "spellCrit", plusVal)
        elseif r:find("kritischer trefferwert") then return AddParsedStat(out, "crit", plusVal)
        elseif r:find("zaubertrefferwert") then return AddParsedStat(out, "spellHit", plusVal)
        elseif r:find("trefferwert") then return AddParsedStat(out, "hit", plusVal)
        elseif r:find("zaubertempowert") then return AddParsedStat(out, "spellHaste", plusVal)
        elseif r:find("tempowert") then return AddParsedStat(out, "haste", plusVal)
        elseif r:find("waffenkundewert") then return AddParsedStat(out, "exp", plusVal)
        elseif r:find("rüstungsdurchschlag") then return AddParsedStat(out, "arp", plusVal)
        elseif r:find("verteidigungswert") then return AddParsedStat(out, "def", plusVal)
        elseif r:find("ausweichwert") then return AddParsedStat(out, "dodge", plusVal)
        elseif r:find("parierwert") then return AddParsedStat(out, "parry", plusVal)
        elseif r:find("blockwert") then return AddParsedStat(out, "bv", plusVal)
        elseif r:find("blockwertung") then return AddParsedStat(out, "block", plusVal)
        end
    end
    return hitAny
end

local function ReadTooltipSlotStats(slotId)
    if not slotId or not C_TooltipInfo or type(C_TooltipInfo.GetInventoryItem) ~= "function" then
        return nil
    end
    local ok, data = pcall(C_TooltipInfo.GetInventoryItem, "player", slotId)
    if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then
        return nil
    end
    local out = {}
    local hasAny = false
    local isSecret = type(_G.issecretvalue) == "function" and _G.issecretvalue or nil
    for _, line in ipairs(data.lines) do
        local left = type(line) == "table" and line.leftText or nil
        if type(left) == "string" and (not isSecret or not isSecret(left)) then
            -- Farbcodes entfernen
            local clean = left:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
            clean = clean:match("^%s*(.-)%s*$") or ""
            if ParseTooltipLine(clean, out) then
                hasAny = true
            end
        end
    end
    return hasAny and out or nil
end

local function ReadLiveStats(linkOrId, slotId)
    local tbl = nil
    if linkOrId then
        if C_Item and type(C_Item.GetItemStats) == "function" then
            local ok, res = pcall(C_Item.GetItemStats, linkOrId)
            if ok and type(res) == "table" and next(res) then
                tbl = res
            else
                local raw = {}
                local ok2, res2 = pcall(C_Item.GetItemStats, linkOrId, raw)
                if ok2 then
                    local t2 = type(res2) == "table" and res2 or raw
                    if next(t2) then
                        tbl = t2
                    end
                end
            end
        end
        if not tbl and type(GetItemStats) == "function" then
            local raw = {}
            local ok, res = pcall(GetItemStats, linkOrId, raw)
            if ok then
                local t = type(res) == "table" and res or raw
                if next(t) then
                    tbl = t
                end
            end
        end
    end

    if tbl then
        local out = {}
        local hasAny = false
        for k, v in pairs(tbl) do
            local canonical = STAT_KEY_MAP[k]
            local num = tonumber(v)
            if canonical and num and num > 0 then
                out[canonical] = (out[canonical] or 0) + num
                hasAny = true
            end
        end
        if hasAny then
            return out
        end
    end

    if slotId then
        return ReadTooltipSlotStats(slotId)
    end
    return nil
end

local function GetItemStatsMerged(id, link, preferLive, slotId)
    local meta = ItemMeta(id)
    local metaStats = (meta and type(meta.stats) == "table" and next(meta.stats)) and meta.stats or nil
    if preferLive then
        local live = ReadLiveStats(link or (id and ("item:" .. tostring(id))), slotId)
        if live then
            return live
        end
        return metaStats
    end
    if metaStats then
        return metaStats
    end
    return ReadLiveStats(link or (id and ("item:" .. tostring(id))), slotId)
end

local function GetItemIlvlAndQual(id, link)
    local meta = ItemMeta(id)
    local ilvl = meta and tonumber(meta.ilvl) or 0
    local qual = meta and tonumber(meta.qual) or 0
    local invLoc = nil
    local name = meta and meta.nameDE or nil
    if (ilvl <= 0 or qual <= 0 or not invLoc or not name) and (link or id) then
        local gName, _, gQual, gIlvl, _, _, _, _, gInvLoc = SafeGetItemInfo(link or id)
        if gName ~= nil then
            name = name or gName
            if qual <= 0 and tonumber(gQual) then
                qual = tonumber(gQual)
            end
            if ilvl <= 0 and tonumber(gIlvl) then
                ilvl = tonumber(gIlvl)
            end
            invLoc = gInvLoc
        end
    end
    if not name and type(link) == "string" then
        local parsedName = link:match("%[(.-)%]")
        if parsedName and parsedName ~= "" then
            name = parsedName
        end
    end
    local twoHand = (invLoc == "INVTYPE_2HWEAPON") or (meta and meta.twoHand and true or false)
    return ilvl, qual, twoHand, name
end

local function HasAnyStat(stats)
    return type(stats) == "table" and next(stats) ~= nil
end

local function ScoreStats(stats, weights, classToken, specKey, slotKey)
    if type(stats) ~= "table" or type(weights) ~= "table" then
        return 0
    end
    local dpsFactor = DpsFactorForSlot(classToken, specKey, slotKey)
    local total = 0
    for k, v in pairs(stats) do
        local num = tonumber(v) or 0
        if num > 0 then
            local w = weights[k]
            if w and w > 0 then
                if k == "dps" then
                    if dpsFactor > 0 then
                        total = total + num * w * dpsFactor
                    end
                else
                    total = total + num * w
                end
            end
        end
    end
    return total
end

local function AddStats(a, b)
    if not a and not b then
        return nil
    end
    local out = {}
    if a then
        for k, v in pairs(a) do
            out[k] = (out[k] or 0) + (tonumber(v) or 0)
        end
    end
    if b then
        for k, v in pairs(b) do
            out[k] = (out[k] or 0) + (tonumber(v) or 0)
        end
    end
    return next(out) and out or nil
end

local function FindInList(list, itemId)
    if not list or not itemId then
        return nil
    end
    for idx, entry in ipairs(list) do
        if entry.id == itemId then
            return idx
        end
    end
    return nil
end

local MIN_SLOT_EP = {
    preraid = {
        head = 95, neck = 60, shoulders = 75, back = 55, chest = 105, wrists = 50,
        hands = 75, waist = 70, legs = 100, feet = 75, finger1 = 55, finger2 = 55,
        trinket1 = 60, trinket2 = 60, mainhand = 140, offhand = 65, ranged = 55,
    },
    p1 = {
        head = 115, neck = 72, shoulders = 90, back = 68, chest = 125, wrists = 62,
        hands = 90, waist = 85, legs = 120, feet = 90, finger1 = 68, finger2 = 68,
        trinket1 = 75, trinket2 = 75, mainhand = 170, offhand = 80, ranged = 65,
    },
}

local function GetMinSlotEP(classToken, phaseKey, slotKey)
    local tbl = MIN_SLOT_EP[phaseKey] or MIN_SLOT_EP.preraid
    if classToken == "HUNTER" then
        if slotKey == "ranged" then
            return (phaseKey == "p1") and 170 or 140
        elseif slotKey == "mainhand" then
            return (phaseKey == "p1") and 110 or 90
        end
    end
    return tbl[slotKey] or 55
end

local function ComputeSlotBisEP(bisChoices, classToken, specKey, phaseKey, slotKey, weights)
    local ep1 = 0
    local maxAltEP = 0
    if type(bisChoices) == "table" then
        for idx, entry in ipairs(bisChoices) do
            if entry and entry.id then
                local st = GetItemStatsMerged(entry.id, nil, true)
                local ep = ScoreStats(st, weights, classToken, specKey, slotKey)
                if idx == 1 then
                    ep1 = ep
                elseif ep > maxAltEP then
                    maxAltEP = ep
                end
            end
        end
    end
    local bisEP = (maxAltEP > ep1) and (maxAltEP * 1.05) or ep1
    local minEP = GetMinSlotEP(classToken, phaseKey, slotKey)
    if bisEP < minEP then
        bisEP = minEP
    end
    return bisEP
end

local function FallbackRatio(eqIlvl, eqQual, phaseKey)
    local refIlvl = (phaseKey == "p1") and 66 or 60
    local qFactor = (eqQual >= 4 and 0.65) or (eqQual == 3 and 0.55) or (eqQual == 2 and 0.42) or 0.25
    local ilvlFactor = Clamp((eqIlvl > 0 and eqIlvl or 40) / refIlvl, 0.25, 1.05)
    return Clamp(qFactor * ilvlFactor, 0.15, 0.68)
end

local function ReadPlayerEquipment()
    local eq = {}
    if type(GetInventorySlotInfo) ~= "function" then
        return eq
    end
    for _, def in ipairs(S.SLOT_DEFS) do
        local okSlot, slotId = pcall(GetInventorySlotInfo, def.token)
        if okSlot and slotId then
            local id, link
            if type(GetInventoryItemID) == "function" then
                local okId, resId = pcall(GetInventoryItemID, "player", slotId)
                if okId then
                    id = resId
                end
            end
            if type(GetInventoryItemLink) == "function" then
                local okLink, resLink = pcall(GetInventoryItemLink, "player", slotId)
                if okLink then
                    link = resLink
                end
            end
            if not id and type(link) == "string" then
                id = tonumber(link:match("item:(%d+)"))
            end
            if id then
                local ilvl, qual, twoHand, name = GetItemIlvlAndQual(id, link)
                if qual <= 0 and type(GetInventoryItemQuality) == "function" then
                    local okQ, resQ = pcall(GetInventoryItemQuality, "player", slotId)
                    if okQ and tonumber(resQ) then
                        qual = tonumber(resQ)
                    end
                end
                eq[def.key] = {
                    id = id,
                    link = link,
                    slotId = slotId,
                    ilvl = ilvl,
                    qual = qual,
                    twoHand = twoHand,
                    name = name,
                }
            end
        end
    end
    return eq
end

local function NormalizeEquipmentOverride(raw)
    local eq = {}
    for _, def in ipairs(S.SLOT_DEFS) do
        local entry = raw[def.key]
        if type(entry) == "table" and entry.id then
            local ilvl, qual, twoHand, name = GetItemIlvlAndQual(entry.id, entry.link)
            eq[def.key] = {
                id = entry.id,
                link = entry.link,
                ilvl = tonumber(entry.ilvl) or ilvl,
                qual = tonumber(entry.qual) or qual,
                twoHand = (entry.twoHand ~= nil) and (entry.twoHand and true or false) or twoHand,
                name = entry.name or name,
            }
        end
    end
    return eq
end

local function ParseEnchantId(link)
    if type(link) ~= "string" then
        return 0
    end
    return tonumber(link:match("item:%d+:(%d+)")) or 0
end

local function EvaluateSingleSlot(eqItem, bisChoices, higherChoices, classToken, specKey, phaseKey, slotKey, weights)
    if not eqItem or not eqItem.id then
        return 0.0, "empty", 0, ComputeSlotBisEP(bisChoices, classToken, specKey, phaseKey, slotKey, weights)
    end
    local eqId = eqItem.id
    local bisIdx = FindInList(bisChoices, eqId)
    local refItem = bisChoices and bisChoices[1] or nil
    local refId = refItem and refItem.id or nil
    local refIlvl = 0
    if refId then
        refIlvl = GetItemIlvlAndQual(refId, nil)
    end

    local bisEP = ComputeSlotBisEP(bisChoices, classToken, specKey, phaseKey, slotKey, weights)
    local eqStats = GetItemStatsMerged(eqId, eqItem.link, true, eqItem.slotId)
    local eqVal = ScoreStats(eqStats, weights, classToken, specKey, slotKey)

    if bisIdx == 1 then
        return 1.0, "bis1", eqVal, bisEP
    end
    if higherChoices and FindInList(higherChoices, eqId) then
        return 1.0, "bisHigher", eqVal, bisEP
    end
    if bisIdx and bisIdx >= 2 then
        local floorVal = (bisIdx == 2) and 0.90 or 0.85
        local ratio = floorVal
        if bisEP > 0 and eqVal > 0 then
            local sr = eqVal / bisEP
            if sr > ratio then
                ratio = math.min(0.98, sr)
            end
        end
        return ratio, "bisAlt", eqVal, bisEP
    end

    if bisEP > 0 and (eqVal > 0 or HasAnyStat(eqStats)) then
        local sr = eqVal / bisEP
        local refIlvlFloor = (phaseKey == "p1") and 66 or 60
        local cap = 0.95
        if eqVal > bisEP and (eqItem.ilvl or 0) > math.max(refIlvl, refIlvlFloor) then
            cap = 0.98
        end
        return Clamp(sr, 0.0, cap), "stat", eqVal, bisEP
    end

    local fb = FallbackRatio(eqItem.ilvl or 0, eqItem.qual or 0, phaseKey)
    return fb, "fallback", 0, bisEP
end

local function EvaluatePair(eq, key1, key2, classToken, specKey, phaseKey, weights)
    local choices1 = GetGearChoices(classToken, specKey, phaseKey, key1)
    local choices2 = GetGearChoices(classToken, specKey, phaseKey, key2)
    if not choices1 and not choices2 then
        return nil, nil
    end
    local higher1 = (phaseKey == "preraid") and GetGearChoices(classToken, specKey, "p1", key1) or nil
    local higher2 = (phaseKey == "preraid") and GetGearChoices(classToken, specKey, "p1", key2) or nil
    local w1 = GetSlotWeight(classToken, key1)
    local w2 = GetSlotWeight(classToken, key2)

    local e1, e2 = eq[key1], eq[key2]

    -- Variante A: (1->1, 2->2)
    local r1a, m1a, ev1a, rv1a = 0, "empty", 0, 0
    local r2a, m2a, ev2a, rv2a = 0, "empty", 0, 0
    local sumA = 0
    if choices1 then
        r1a, m1a, ev1a, rv1a = EvaluateSingleSlot(e1, choices1, higher1, classToken, specKey, phaseKey, key1, weights)
        sumA = sumA + r1a * w1
    end
    if choices2 then
        r2a, m2a, ev2a, rv2a = EvaluateSingleSlot(e2, choices2, higher2, classToken, specKey, phaseKey, key2, weights)
        sumA = sumA + r2a * w2
    end

    -- Variante B: (1->2, 2->1)
    local r1b, m1b, ev1b, rv1b = 0, "empty", 0, 0
    local r2b, m2b, ev2b, rv2b = 0, "empty", 0, 0
    local sumB = 0
    if choices1 then
        r1b, m1b, ev1b, rv1b = EvaluateSingleSlot(e2, choices1, higher1, classToken, specKey, phaseKey, key1, weights)
        sumB = sumB + r1b * w1
    end
    if choices2 then
        r2b, m2b, ev2b, rv2b = EvaluateSingleSlot(e1, choices2, higher2, classToken, specKey, phaseKey, key2, weights)
        sumB = sumB + r2b * w2
    end

    if sumB > sumA + 0.0001 then
        -- Zuordnung gedreht: getragener Slot key1 wurde gegen BiS key2 gewertet, key2 gegen BiS key1
        local res1 = choices2 and {
            ratio = r2b, match = m2b, weight = w2, eqVal = ev2b, refVal = rv2b,
            bisId = choices2[1] and choices2[1].id, eqItem = e1,
        } or nil
        local res2 = choices1 and {
            ratio = r1b, match = m1b, weight = w1, eqVal = ev1b, refVal = rv1b,
            bisId = choices1[1] and choices1[1].id, eqItem = e2,
        } or nil
        return res1, res2
    end

    local res1 = choices1 and {
        ratio = r1a, match = m1a, weight = w1, eqVal = ev1a, refVal = rv1a,
        bisId = choices1[1] and choices1[1].id, eqItem = e1,
    } or nil
    local res2 = choices2 and {
        ratio = r2a, match = m2a, weight = w2, eqVal = ev2a, refVal = rv2a,
        bisId = choices2[1] and choices2[1].id, eqItem = e2,
    } or nil
    return res1, res2
end

local function EvaluateWeapons(eq, classToken, specKey, phaseKey, weights)
    local mhChoices = GetGearChoices(classToken, specKey, phaseKey, "mainhand")
    local ohChoices = GetGearChoices(classToken, specKey, phaseKey, "offhand")
    if not mhChoices and not ohChoices then
        return nil, nil, false
    end
    local mhHigher = (phaseKey == "preraid") and GetGearChoices(classToken, specKey, "p1", "mainhand") or nil
    local ohHigher = (phaseKey == "preraid") and GetGearChoices(classToken, specKey, "p1", "offhand") or nil

    local wMain = GetSlotWeight(classToken, "mainhand")
    local wOff = GetSlotWeight(classToken, "offhand")
    local eqMH = eq.mainhand
    local eqOH = eq.offhand
    local playerIs2H = eqMH and eqMH.twoHand and true or false

    -- Fall 1: Spieler trägt 2H-Waffe
    if playerIs2H then
        local combinedW = wMain + (ohChoices and wOff or 0)
        if not mhChoices then
            return nil, { handledBy2H = true }, true
        end
        local bisMHId = mhChoices[1] and mhChoices[1].id or nil
        local _, _, bisMHIs2H = GetItemIlvlAndQual(bisMHId, nil)
        if bisMHIs2H or not ohChoices then
            local r, m, ev, rv = EvaluateSingleSlot(eqMH, mhChoices, mhHigher, classToken, specKey, phaseKey, "mainhand", weights)
            return {
                ratio = r, match = m, weight = combinedW, eqVal = ev, refVal = rv,
                bisId = bisMHId, eqItem = eqMH,
            }, { handledBy2H = true }, true
        end
        -- BiS ist 1H+OH, Spieler trägt 2H: exakter Match oder kombinierter EP-Vergleich
        local bisIdx = FindInList(mhChoices, eqMH.id)
        local eqStats = GetItemStatsMerged(eqMH.id, eqMH.link, true, eqMH.slotId)
        local eqVal = ScoreStats(eqStats, weights, classToken, specKey, "mainhand")
        local bisEP = ComputeSlotBisEP(mhChoices, classToken, specKey, phaseKey, "mainhand", weights)
            + ComputeSlotBisEP(ohChoices, classToken, specKey, phaseKey, "offhand", weights)
        local refIlvl = GetItemIlvlAndQual(bisMHId, nil)
        local refIlvlFloor = (phaseKey == "p1") and 66 or 60

        local ratio, match
        if bisIdx == 1 then
            ratio, match = 1.0, "bis1"
        elseif mhHigher and FindInList(mhHigher, eqMH.id) then
            ratio, match = 1.0, "bisHigher"
        elseif bisIdx and bisIdx >= 2 then
            local floorVal = (bisIdx == 2) and 0.90 or 0.85
            ratio = (bisEP > 0 and eqVal > 0) and math.min(0.98, math.max(floorVal, eqVal / bisEP)) or floorVal
            match = "bisAlt"
        elseif bisEP > 0 and (eqVal > 0 or HasAnyStat(eqStats)) then
            local cap = (eqVal > bisEP and (eqMH.ilvl or 0) > math.max(refIlvl, refIlvlFloor)) and 0.98 or 0.95
            ratio, match = Clamp(eqVal / bisEP, 0.0, cap), "stat"
        else
            ratio, match = FallbackRatio(eqMH.ilvl or 0, eqMH.qual or 0, phaseKey), "fallback"
        end
        return {
            ratio = ratio, match = match, weight = combinedW, eqVal = eqVal, refVal = bisEP,
            bisId = bisMHId, eqItem = eqMH,
        }, { handledBy2H = true }, true
    end

    -- Fall 2: Spieler trägt 1H (+ optional OH), aber BiS hat keinen Offhand-Eintrag (reine 2H-BiS)
    if mhChoices and not ohChoices then
        local bisMHId = mhChoices[1] and mhChoices[1].id or nil
        local _, _, bisMHIs2H = GetItemIlvlAndQual(bisMHId, nil)
        if bisMHIs2H and eqMH and eqOH then
            local eqStatsMH = GetItemStatsMerged(eqMH.id, eqMH.link, true, eqMH.slotId)
            local eqStatsOH = GetItemStatsMerged(eqOH.id, eqOH.link, true, eqOH.slotId)
            local eqVal = ScoreStats(eqStatsMH, weights, classToken, specKey, "mainhand")
                + ScoreStats(eqStatsOH, weights, classToken, specKey, "offhand")
            local bisEP = ComputeSlotBisEP(mhChoices, classToken, specKey, phaseKey, "mainhand", weights)
            local refIlvl = GetItemIlvlAndQual(bisMHId, nil)
            local refIlvlFloor = (phaseKey == "p1") and 66 or 60
            local ratio, match
            if bisEP > 0 and (eqVal > 0 or HasAnyStat(AddStats(eqStatsMH, eqStatsOH))) then
                local cap = (eqVal > bisEP and math.max(eqMH.ilvl or 0, eqOH.ilvl or 0) > math.max(refIlvl, refIlvlFloor)) and 0.98 or 0.95
                ratio, match = Clamp(eqVal / bisEP, 0.0, cap), "stat"
            else
                ratio, match = FallbackRatio(math.max(eqMH.ilvl or 0, eqOH.ilvl or 0), math.max(eqMH.qual or 0, eqOH.qual or 0), phaseKey), "fallback"
            end
            return {
                ratio = ratio, match = match, weight = wMain, eqVal = eqVal, refVal = bisEP,
                bisId = bisMHId, eqItem = eqMH,
            }, { handledBy2H = true }, false
        end
    end

    -- Normalfall: MH und OH getrennt bewerten
    local resMH, resOH = nil, nil
    if mhChoices then
        local r, m, ev, rv = EvaluateSingleSlot(eqMH, mhChoices, mhHigher, classToken, specKey, phaseKey, "mainhand", weights)
        resMH = {
            ratio = r, match = m, weight = wMain, eqVal = ev, refVal = rv,
            bisId = mhChoices[1] and mhChoices[1].id, eqItem = eqMH,
        }
    end
    if ohChoices then
        local r, m, ev, rv = EvaluateSingleSlot(eqOH, ohChoices, ohHigher, classToken, specKey, phaseKey, "offhand", weights)
        resOH = {
            ratio = r, match = m, weight = wOff, eqVal = ev, refVal = rv,
            bisId = ohChoices[1] and ohChoices[1].id, eqItem = eqOH,
        }
    end
    return resMH, resOH, false
end

local function EvaluateEnchants(eq, classToken, specKey, playerIs2H)
    local enchClass = type(ns.BiSEnchants) == "table" and ns.BiSEnchants[classToken] or nil
    local enchSpec = type(enchClass) == "table" and enchClass[specKey] or nil
    local enchanted, total = 0, 0
    local missing = {}
    local byGearKey = {}
    if type(enchSpec) ~= "table" then
        return enchanted, total, missing, byGearKey
    end
    for _, ek in ipairs(ENCHANT_ORDER) do
        local list = enchSpec[ek]
        if type(list) == "table" and #list > 0 then
            if not (ek == "shield" and playerIs2H) then
                local info = ENCHANT_SLOT_INFO[ek]
                local eqItem = info and eq[info.gearKey] or nil
                total = total + 1
                if eqItem and eqItem.link and ParseEnchantId(eqItem.link) > 0 then
                    enchanted = enchanted + 1
                    byGearKey[info.gearKey] = true
                else
                    missing[#missing + 1] = info and info.label or ek
                    byGearKey[info.gearKey] = false
                end
            end
        end
    end
    return enchanted, total, missing, byGearKey
end

-- ---------------------------------------------------------------------------
-- Öffentliche API

function S:Compute(classToken, specKey, phaseKey, equipmentOverride)
    if not classToken or not specKey then
        return nil
    end
    phaseKey = (phaseKey == "p1") and "p1" or "preraid"
    local gClass = type(ns.BiSGear) == "table" and ns.BiSGear[classToken] or nil
    local gSpec = type(gClass) == "table" and gClass[specKey] or nil
    local gPhase = type(gSpec) == "table" and gSpec[phaseKey] or nil
    if type(gPhase) ~= "table" then
        return nil
    end
    local wClass = S.SPEC_WEIGHTS[classToken]
    local weights = wClass and wClass[specKey] or nil
    if type(weights) ~= "table" then
        return nil
    end

    local eq = equipmentOverride and NormalizeEquipmentOverride(equipmentOverride) or ReadPlayerEquipment()
    local slots = {}
    local handled = {}

    -- Paare: Ringe & Schmuck
    local f1, f2 = EvaluatePair(eq, "finger1", "finger2", classToken, specKey, phaseKey, weights)
    slots.finger1, slots.finger2 = f1, f2
    handled.finger1, handled.finger2 = true, true

    local t1, t2 = EvaluatePair(eq, "trinket1", "trinket2", classToken, specKey, phaseKey, weights)
    slots.trinket1, slots.trinket2 = t1, t2
    handled.trinket1, handled.trinket2 = true, true

    -- Waffen
    local mh, oh, playerIs2H = EvaluateWeapons(eq, classToken, specKey, phaseKey, weights)
    slots.mainhand, slots.offhand = mh, oh
    handled.mainhand, handled.offhand = true, true

    -- Übrige Slots
    for _, def in ipairs(S.SLOT_DEFS) do
        if not handled[def.key] then
            local choices = GetGearChoices(classToken, specKey, phaseKey, def.key)
            if choices then
                local higher = (phaseKey == "preraid") and GetGearChoices(classToken, specKey, "p1", def.key) or nil
                local r, m, ev, rv = EvaluateSingleSlot(eq[def.key], choices, higher, classToken, specKey, phaseKey, def.key, weights)
                slots[def.key] = {
                    ratio = r, match = m, weight = GetSlotWeight(classToken, def.key),
                    eqVal = ev, refVal = rv, bisId = choices[1] and choices[1].id, eqItem = eq[def.key],
                }
            end
        end
    end

    -- Gesamt-Score & Zähler
    local weightedSum, totalWeight = 0, 0
    local bisExact, bisAlt, bisTotal = 0, 0, 0
    for _, def in ipairs(S.SLOT_DEFS) do
        local sr = slots[def.key]
        if sr and not sr.handledBy2H and sr.weight and sr.weight > 0 then
            totalWeight = totalWeight + sr.weight
            weightedSum = weightedSum + (sr.ratio or 0) * sr.weight
            bisTotal = bisTotal + 1
            if sr.match == "bis1" or sr.match == "bisHigher" then
                bisExact = bisExact + 1
            elseif sr.match == "bisAlt" then
                bisAlt = bisAlt + 1
            end
        end
    end

    local score = 0
    if totalWeight > 0 then
        score = Clamp(math.floor((weightedSum / totalWeight) * S.SCALE_MAX + 0.5), 0, S.SCALE_MAX)
    end

    -- Verzauberungen (getrennt ausgewiesen)
    local enchanted, enchantTotal, missingEnchants, enchantsBySlot = EvaluateEnchants(eq, classToken, specKey, playerIs2H)

    -- Top-3 Upgrades
    local upgrades = {}
    if totalWeight > 0 then
        for _, def in ipairs(S.SLOT_DEFS) do
            local sr = slots[def.key]
            if sr and not sr.handledBy2H and sr.weight and sr.weight > 0 then
                local slotScore = Clamp(math.floor((sr.ratio or 0) * S.SCALE_MAX + 0.5), 0, S.SCALE_MAX)
                local slotMaxPoints = math.floor((sr.weight / totalWeight) * S.SCALE_MAX + 0.5)
                local slotPoints = math.floor((sr.ratio or 0) * slotMaxPoints + 0.5)
                local gain = math.max(0, slotMaxPoints - slotPoints)
                sr.slotScore = slotScore
                sr.slotPoints = slotPoints
                sr.slotMaxPoints = slotMaxPoints
                sr.gain = gain
                sr.enchanted = enchantsBySlot[def.key]
                sr.eqEP = math.floor((sr.eqVal or 0) + 0.5)
                sr.bisEP = math.floor((sr.refVal or 0) + 0.5)
                if (sr.ratio or 0) < 1.0 and gain > 0 then
                    local bisMeta = ItemMeta(sr.bisId)
                    upgrades[#upgrades + 1] = {
                        slotKey = def.key,
                        label = def.label,
                        gain = gain,
                        slotScore = slotScore,
                        bisId = sr.bisId,
                        bisName = bisMeta and bisMeta.nameDE or (sr.bisId and ("ID " .. tostring(sr.bisId)) or "?"),
                        eqId = sr.eqItem and sr.eqItem.id or nil,
                        match = sr.match,
                    }
                end
            end
        end
    end
    table.sort(upgrades, function(a, b)
        if a.gain ~= b.gain then
            return a.gain > b.gain
        end
        return a.slotKey < b.slotKey
    end)
    local topUpgrades = {}
    for i = 1, math.min(3, #upgrades) do
        topUpgrades[i] = upgrades[i]
    end

    return {
        version = S.VERSION,
        class = classToken,
        spec = specKey,
        phase = phaseKey,
        score = score,
        percent = score / 100,
        slots = slots,
        bisExact = bisExact,
        bisAlt = bisAlt,
        bisTotal = bisTotal,
        enchanted = enchanted,
        enchantTotal = enchantTotal,
        missingEnchants = missingEnchants,
        enchantsBySlot = enchantsBySlot,
        upgrades = topUpgrades,
        playerIs2H = playerIs2H,
    }
end

-- ---------------------------------------------------------------------------
-- Talent-Erkennung (eigenständig, damit BiS_Score auch ohne BiS.lua funktioniert)

local ROLE_SPEC_FALLBACK = {
    DRUID   = { T = "feral", H = "restoration" },
    WARRIOR = { T = "protection" },
    PALADIN = { T = "protection", H = "holy", D = "retribution" },
    PRIEST  = { H = "holy", D = "shadow" },
    SHAMAN  = { H = "restoration" },
}

local function ActiveTalentGroup()
    if C_SpecializationInfo and type(C_SpecializationInfo.GetActiveSpecGroup) == "function" then
        local ok, g = pcall(C_SpecializationInfo.GetActiveSpecGroup, false, false)
        if ok and tonumber(g) then
            return tonumber(g)
        end
    end
    if type(GetActiveTalentGroup) == "function" then
        local ok, g = pcall(GetActiveTalentGroup, false, false)
        if ok and tonumber(g) then
            return tonumber(g)
        end
    end
    return nil
end

local function TraitNodePoints(configID, nodeID)
    local okN, info = pcall(C_Traits.GetNodeInfo, configID, nodeID)
    if not okN or type(info) ~= "table" then
        return nil, 0
    end
    local pts = tonumber(info.ranksPurchased)
    if pts == nil then
        pts = tonumber(info.currentRank)
    end
    return tonumber(info.posX), (pts and pts > 0) and pts or 0
end

-- WoW: Forever (16001) speichert alle 3 Talentbäume gemeinsam in einem C_Traits-Baum nebeneinander auf der X-Achse (posX).
-- Die 2 größten Lücken in den sortierten eindeutigen posX-Werten trennen Baum 1, 2 und 3 klassenunabhängig.
local function TraitTreePoints()
    if type(C_ClassTalents) ~= "table" or type(C_ClassTalents.GetActiveConfigID) ~= "function" then
        return nil
    end
    if type(C_Traits) ~= "table"
        or type(C_Traits.GetConfigInfo) ~= "function"
        or type(C_Traits.GetTreeNodes) ~= "function"
        or type(C_Traits.GetNodeInfo) ~= "function" then
        return nil
    end
    local okCfg, configID = pcall(C_ClassTalents.GetActiveConfigID)
    if not okCfg or not configID then
        return nil
    end
    local okInfo, cfgInfo = pcall(C_Traits.GetConfigInfo, configID)
    if not okInfo or type(cfgInfo) ~= "table" or type(cfgInfo.treeIDs) ~= "table" or #cfgInfo.treeIDs == 0 then
        return nil
    end
    local treeIDs = cfgInfo.treeIDs
    if #treeIDs == 3 then
        local totals = { 0, 0, 0 }
        for tab = 1, 3 do
            local okNodes, nodes = pcall(C_Traits.GetTreeNodes, treeIDs[tab])
            if okNodes and type(nodes) == "table" then
                for _, nodeID in ipairs(nodes) do
                    local _, pts = TraitNodePoints(configID, nodeID)
                    totals[tab] = totals[tab] + pts
                end
            end
        end
        return totals
    end
    local okNodes, nodes = pcall(C_Traits.GetTreeNodes, treeIDs[1])
    if not okNodes or type(nodes) ~= "table" or #nodes == 0 then
        return nil
    end
    local entries = {}
    local seenX = {}
    local xs = {}
    for _, nodeID in ipairs(nodes) do
        local x, pts = TraitNodePoints(configID, nodeID)
        if x ~= nil then
            entries[#entries + 1] = { x = x, pts = pts }
            if not seenX[x] then
                seenX[x] = true
                xs[#xs + 1] = x
            end
        end
    end
    if #xs < 3 then
        return nil
    end
    table.sort(xs)
    local gaps = {}
    for i = 1, #xs - 1 do
        gaps[#gaps + 1] = { idx = i, gap = xs[i + 1] - xs[i] }
    end
    table.sort(gaps, function(a, b)
        if a.gap ~= b.gap then
            return a.gap > b.gap
        end
        return a.idx < b.idx
    end)
    local s1, s2 = gaps[1].idx, gaps[2].idx
    if s1 > s2 then
        s1, s2 = s2, s1
    end
    local cut1 = (xs[s1] + xs[s1 + 1]) / 2
    local cut2 = (xs[s2] + xs[s2 + 1]) / 2
    local totals = { 0, 0, 0 }
    for _, e in ipairs(entries) do
        if e.x < cut1 then
            totals[1] = totals[1] + e.pts
        elseif e.x < cut2 then
            totals[2] = totals[2] + e.pts
        else
            totals[3] = totals[3] + e.pts
        end
    end
    return totals
end

local function TabPointsLegacy(tab)
    local group = ActiveTalentGroup()

    -- 1. Über einzelne Talentpunkte summieren (Classic-Fallback)
    if type(GetNumTalents) == "function" and type(GetTalentInfo) == "function" then
        local okCount, count = pcall(GetNumTalents, tab)
        count = okCount and tonumber(count) or 0
        local total = 0
        for index = 1, count do
            local ok, rank
            if group ~= nil then
                ok, _, _, _, _, rank = pcall(GetTalentInfo, tab, index, false, false, group)
                if not ok or rank == nil then
                    ok, _, _, _, _, rank = pcall(GetTalentInfo, tab, index)
                end
            else
                ok, _, _, _, _, rank = pcall(GetTalentInfo, tab, index)
            end
            if ok then
                total = total + (tonumber(rank) or 0)
            end
        end
        return total
    end

    -- 2. Fallback: GetTalentTabInfo (Classic- und moderne Rückgabe-Signaturen, gegen Icon-FileIDs abgesichert)
    if type(GetTalentTabInfo) == "function" then
        local ok, a, _, c, _, e = pcall(GetTalentTabInfo, tab, false, false, group)
        if not ok or a == nil then
            ok, a, _, c, _, e = pcall(GetTalentTabInfo, tab)
        end
        if ok then
            local spent
            if type(a) == "number" then
                spent = tonumber(e)
            else
                spent = tonumber(c)
            end
            if spent and spent > 0 and spent <= 100 then
                return spent
            end
        end
    end

    return 0
end

function S:GetTalentTabPoints()
    local traitPts = TraitTreePoints()
    if traitPts then
        return traitPts
    end
    return { TabPointsLegacy(1), TabPointsLegacy(2), TabPointsLegacy(3) }
end

local function IsValidSpecForClass(classToken, specKey)
    local tabs = classToken and TALENT_TABS[classToken]
    if not tabs or type(specKey) ~= "string" then
        return false
    end
    for _, key in ipairs(tabs) do
        if key == specKey then
            return true
        end
    end
    return false
end

function S:GetClassSpecs(classToken)
    local tabs = classToken and TALENT_TABS[classToken]
    local out = {}
    if tabs then
        for i, key in ipairs(tabs) do
            out[i] = key
        end
    end
    return out
end

function S:DetectPlayerSpec()
    local _, classToken = UnitClass("player")
    local tabs = TALENT_TABS[classToken]
    if not tabs then
        return nil
    end
    local ptsList = S:GetTalentTabPoints()
    local best, bestPoints, tie = nil, 0, false
    for index, spec in ipairs(tabs) do
        local pts = tonumber(ptsList and ptsList[index]) or 0
        if pts > bestPoints then
            best, bestPoints, tie = spec, pts, false
        elseif pts == bestPoints and pts > 0 then
            tie = true
        end
    end
    if tie then
        return nil
    end
    return best
end

function S:GetPreferredPlayerSpec()
    local manual = S:GetOwnSpecSetting()
    if manual then
        return manual
    end
    local detected = S:DetectPlayerSpec()
    if detected then
        return detected
    end
    local _, classToken = UnitClass("player")
    local tabs = TALENT_TABS[classToken]
    local roleMap = ROLE_SPEC_FALLBACK[classToken]
    if roleMap and ns and type(ns.GetOwnRole) == "function" then
        local role = ns:GetOwnRole()
        if role and roleMap[role] then
            return roleMap[role]
        end
    end
    return tabs and tabs[1] or nil
end

-- ---------------------------------------------------------------------------
-- Formatierung & Farben

function S:FormatScore(score)
    local n = math.floor((tonumber(score) or 0) + 0.5)
    local neg = n < 0
    if neg then
        n = -n
    end
    local str = tostring(n)
    local out = str
    if #str > 3 then
        local rev = str:reverse():gsub("(%d%d%d)", "%1.")
        out = rev:reverse():gsub("^%.", "")
    end
    return neg and ("-" .. out) or out
end

function S:ScoreColor(score)
    local n = tonumber(score) or 0
    if n >= 9000 then
        return 0.35, 0.95, 0.55
    elseif n >= 7000 then
        return 0.45, 0.88, 0.40
    elseif n >= 4500 then
        return 0.95, 0.80, 0.30
    end
    return 0.92, 0.45, 0.35
end

-- ---------------------------------------------------------------------------
-- Deutsche Skillungsnamen & Lese-API

local SPEC_LABEL = {
    protection = "Schutz", arms = "Waffen", fury = "Furor",
    balance = "Gleichgewicht", feral = "Wilder Kampf", restoration = "Wiederherstellung",
    holy = "Heilig", shadow = "Schatten", discipline = "Disziplin", retribution = "Vergeltung",
    beastmastery = "Tierherrschaft", marksmanship = "Treffsicherheit", survival = "Überleben",
    frost = "Frost", arcane = "Arkan", fire = "Feuer",
    affliction = "Gebrechen", demonology = "Dämonologie", destruction = "Zerstörung",
    elemental = "Elementar", enhancement = "Verstärkung",
    assassination = "Meucheln", combat = "Kampf", subtlety = "Täuschung",
}

function S:GetSpecLabel(specKey)
    if not specKey then
        return ""
    end
    return SPEC_LABEL[specKey] or tostring(specKey)
end

function S:GetAllScores()
    if type(AeternumDB) == "table" and type(AeternumDB.bisScore) == "table" then
        return AeternumDB.bisScore
    end
    return {}
end

-- ---------------------------------------------------------------------------
-- Snapshot-Speicher & Gilden-Abgleich (AETERNUM1 / Drahtformat: GS|...)

local GS_FUTURE_TOLERANCE = 300
local GS_BROADCAST_DELAY = 6
local GS_COLLECT_WINDOW = 8
local GS_MAX_REQ_SENDERS = 2
local GS_MAX_REQ_RECORDS = 200
local GS_HELLO_COOLDOWN = 120
local GS_REQ_COOLDOWN = 60
local GS_SINCE_MARGIN = 3600
local GS_MAX_RESPONDERS = 40

local broadcastPending = false
local syncCollecting = false
local syncResponders = {}
local helloSeen, reqServed = {}, {}
local syncStarted = false

local function Now()
    return type(time) == "function" and time() or 0
end

local function ParseNumber(text, minV, maxV)
    local n = tonumber(text)
    if not n or n ~= math.floor(n) or n < minV or n > maxV then
        return nil
    end
    return n
end

local function GetStore()
    if type(AeternumDB) ~= "table" then
        return nil
    end
    if type(AeternumDB.bisScore) ~= "table" then
        AeternumDB.bisScore = {}
    end
    return AeternumDB.bisScore
end

local function GetMeta()
    if type(AeternumDB) ~= "table" then
        return nil
    end
    if type(AeternumDB.bisScoreMeta) ~= "table" then
        AeternumDB.bisScoreMeta = {}
    end
    return AeternumDB.bisScoreMeta
end

local function OwnKey()
    if ns and type(ns.GetOwnName) == "function" then
        local n = ns:GetOwnName()
        if type(n) == "string" and n ~= "" then
            return n
        end
    end
    local name = UnitName("player")
    if type(name) == "string" and name ~= "" then
        return name
    end
    return nil
end

local function IsOwnGuildMember()
    local key = OwnKey()
    return key ~= nil and ns and type(ns.IsGuildMember) == "function" and ns:IsGuildMember(key) == true
end

local function NotifyListenersOnly()
    for _, fn in ipairs(callbacks) do
        pcall(fn)
    end
end

local function SerializeGS(name, rec)
    return string.format(
        "GS|%s|%d|%d|%s|%s|%d|%d|%d|%d",
        name,
        math.floor(tonumber(rec.updatedAt) or 0),
        math.floor(tonumber(rec.version) or S.VERSION),
        tostring(rec.class or ""),
        tostring(rec.spec or ""),
        math.floor(tonumber(rec.preraid) or 0),
        math.floor(tonumber(rec.p1) or 0),
        math.floor(tonumber(rec.enchanted) or 0),
        math.floor(tonumber(rec.enchantTotal) or 0)
    )
end

local function SendOwnGSNow()
    if not ns.Sync or type(ns.Sync.Enqueue) ~= "function" or not IsOwnGuildMember() then
        return
    end
    local key = OwnKey()
    local store = GetStore()
    local rec = key and store and store[key] or nil
    if rec then
        ns.Sync:Enqueue(SerializeGS(key, rec), "GUILD")
    end
end

local function ScheduleBroadcast()
    if broadcastPending or not syncStarted or not ns.Sync or type(ns.Sync.After) ~= "function" then
        return
    end
    if not IsOwnGuildMember() then
        return
    end
    broadcastPending = true
    ns.Sync:After(GS_BROADCAST_DELAY, function()
        broadcastPending = false
        SendOwnGSNow()
    end)
end

function S:GetOwnSummary(specOverride)
    local _, classToken = UnitClass("player")
    local specKey = specOverride or S:GetPreferredPlayerSpec()
    if not classToken or not specKey then
        return nil
    end
    local pre = S:Compute(classToken, specKey, "preraid")
    local p1 = S:Compute(classToken, specKey, "p1")
    if not pre and not p1 then
        return nil
    end
    return {
        version = S.VERSION,
        class = classToken,
        spec = specKey,
        preraid = pre and pre.score or 0,
        p1 = p1 and p1.score or 0,
        enchanted = (pre and pre.enchanted) or (p1 and p1.enchanted) or 0,
        enchantTotal = (pre and pre.enchantTotal) or (p1 and p1.enchantTotal) or 0,
        updatedAt = Now(),
    }
end

local function SaveOwnSnapshot(skipBroadcast)
    local store = GetStore()
    if not store then
        return false
    end
    local key = OwnKey()
    if not key then
        return false
    end
    local summary = S:GetOwnSummary()
    if not summary then
        return false
    end
    local prev = store[key]
    local changed = (type(prev) ~= "table")
        or prev.version ~= summary.version
        or prev.class ~= summary.class
        or prev.spec ~= summary.spec
        or prev.preraid ~= summary.preraid
        or prev.p1 ~= summary.p1
        or prev.enchanted ~= summary.enchanted
        or prev.enchantTotal ~= summary.enchantTotal
    if not changed then
        return false
    end
    if type(prev) == "table" and summary.updatedAt <= (tonumber(prev.updatedAt) or 0) then
        summary.updatedAt = (tonumber(prev.updatedAt) or 0) + 1
    end
    store[key] = summary
    if not skipBroadcast then
        ScheduleBroadcast()
    end
    return true
end

local function PurgeNonMembers()
    local store = GetStore()
    local roster = ns and type(ns.GetRoster) == "function" and ns:GetRoster() or nil
    if not store or not roster or not roster.loaded or #roster.names < 5 then
        return
    end
    for name in pairs(store) do
        if not roster.set[name] then
            store[name] = nil
        end
    end
end

local function HandleGS(parts)
    local name = parts[2]
    if type(name) ~= "string" or name == "" or #name > 48 or not (ns and ns:IsGuildMember(name)) then
        return
    end
    local own = OwnKey()
    if own and name == own then
        return
    end
    local now = Now()
    local updatedAt = ParseNumber(parts[3], 1, now + GS_FUTURE_TOLERANCE)
    local version = ParseNumber(parts[4], 1, 99)
    local classToken = parts[5]
    local specKey = parts[6]
    local preraid = ParseNumber(parts[7], 0, S.SCALE_MAX)
    local p1 = ParseNumber(parts[8], 0, S.SCALE_MAX)
    local enchanted = ParseNumber(parts[9], 0, 30)
    local enchantTotal = ParseNumber(parts[10], 0, 30)
    if not updatedAt or not version or not preraid or not p1 or not enchanted or not enchantTotal then
        return
    end
    if enchanted > enchantTotal then
        return
    end
    local wClass = type(classToken) == "string" and S.SPEC_WEIGHTS[classToken] or nil
    if not (wClass and type(specKey) == "string" and wClass[specKey]) then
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
        class = classToken,
        spec = specKey,
        preraid = preraid,
        p1 = p1,
        enchanted = enchanted,
        enchantTotal = enchantTotal,
        updatedAt = updatedAt,
    }
    NotifyListenersOnly()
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
    if now - (helloSeen[sender] or -GS_HELLO_COOLDOWN) < GS_HELLO_COOLDOWN then
        return
    end
    helloSeen[sender] = now
    local count = #RecordsSince(since)
    ns.Sync:After(math.random(1, 6), function()
        ns.Sync:Enqueue("GSHAVE|" .. count, "WHISPER", sender)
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
    if known < GS_MAX_RESPONDERS then
        syncResponders[sender] = count
    end
end

local function HandleReq(parts, _, _, sender)
    local since = ParseNumber(parts[2], 0, 4294967295)
    if not since or not sender or not ns.Sync then
        return
    end
    local now = Now()
    if now - (reqServed[sender] or -GS_REQ_COOLDOWN) < GS_REQ_COOLDOWN then
        return
    end
    reqServed[sender] = now
    for _, entry in ipairs(RecordsSince(since, GS_MAX_REQ_RECORDS)) do
        ns.Sync:Enqueue(SerializeGS(entry.name, entry.rec), "WHISPER", sender)
    end
end

local function BeginCatchup()
    if not ns.Sync or not IsOwnGuildMember() then
        return
    end
    local meta = GetMeta()
    local started = Now()
    local since = math.max(0, (meta and tonumber(meta.lastSync) or 0) - GS_SINCE_MARGIN)
    syncCollecting = true
    syncResponders = {}
    ns.Sync:Enqueue("GSHELLO|" .. since, "GUILD")
    ns.Sync:After(GS_COLLECT_WINDOW, function()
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
        for i = 1, math.min(GS_MAX_REQ_SENDERS, #list) do
            ns.Sync:Enqueue("GSREQ|" .. since, "WHISPER", list[i].sender)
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
    ns.Sync:RegisterHandler("GS", HandleGS)
    ns.Sync:RegisterHandler("GSHELLO", HandleHello)
    ns.Sync:RegisterHandler("GSHAVE", HandleHave)
    ns.Sync:RegisterHandler("GSREQ", HandleReq)
    if ns and type(ns.RegisterRosterListener) == "function" then
        ns:RegisterRosterListener(PurgeNonMembers)
    end
    SaveOwnSnapshot(true)
    ns.Sync:After(3, function()
        S:RefreshOwn()
    end)
    ns.Sync:After(math.random(8, 16), SendOwnGSNow)
    ns.Sync:After(math.random(18, 35), BeginCatchup)
end

function S:RefreshOwn()
    if SaveOwnSnapshot(false) then
        NotifyListenersOnly()
    end
end

function S:GetOwnSpecSetting()
    if type(AeternumDB) ~= "table" or type(AeternumDB.ownSpec) ~= "table" then
        return nil
    end
    local own = OwnKey()
    if not own then
        return nil
    end
    local saved = AeternumDB.ownSpec[own]
    local _, classToken = UnitClass("player")
    if saved and IsValidSpecForClass(classToken, saved) then
        return saved
    end
    return nil
end

function S:SetOwnSpec(specKey)
    if type(AeternumDB) ~= "table" then
        return false
    end
    local own = OwnKey()
    if not own then
        return false
    end
    local _, classToken = UnitClass("player")
    if specKey ~= nil and not IsValidSpecForClass(classToken, specKey) then
        return false
    end
    if type(AeternumDB.ownSpec) ~= "table" then
        AeternumDB.ownSpec = {}
    end
    AeternumDB.ownSpec[own] = specKey
    SaveOwnSnapshot(false)
    NotifyListenersOnly()
    if ns and type(ns.NotifySyncUpdated) == "function" then
        ns:NotifySyncUpdated()
    end
    return true
end

function S:RegisterOnChange(fn)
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

-- Liefert für einen angekündigten Raid alle noch nicht angelegten BiS-Drops
-- der eigenen Klasse und aktiven Skillung (mit optionalem boss-Feld aus BiS_Gear.lua).
function S:GetRaidBiSDrops(raidTitle)
    if type(raidTitle) ~= "string" or raidTitle == "" then
        return nil
    end
    local function Low(str)
        if type(str) ~= "string" then
            return ""
        end
        if ns and type(ns.LowerUTF8) == "function" then
            return ns:LowerUTF8(str)
        end
        return str:lower()
    end

    local lowTitle = Low(raidTitle)
    local raidKey = nil
    if ns and ns.Raids and type(ns.Raids.list) == "table" then
        for _, def in ipairs(ns.Raids.list) do
            if (def.de and Low(def.de) == lowTitle) or (def.name and Low(def.name) == lowTitle) then
                raidKey = def.key
                break
            end
        end
    end
    if not raidKey then
        if lowTitle:find("onyxia", 1, true) then
            raidKey = "ony"
        elseif lowTitle:find("hyjal", 1, true) then
            raidKey = "hyjal"
        elseif lowTitle:find("tiefengrabh", 1, true) or lowTitle:find("barrow", 1, true) then
            raidKey = "barrow"
        end
    end
    if not raidKey then
        return nil
    end

    if type(UnitClass) ~= "function" then
        return nil
    end
    local _, classToken = UnitClass("player")
    local specKey = S:GetPreferredPlayerSpec()
    local specData = classToken and specKey and ns and ns.BiSGear and ns.BiSGear[classToken] and ns.BiSGear[classToken][specKey]
    if type(specData) ~= "table" then
        return nil
    end

    local equippedIds = {}
    if type(GetInventorySlotInfo) == "function" and type(GetInventoryItemID) == "function" then
        for _, def in ipairs(S.SLOT_DEFS) do
            local slotId = GetInventorySlotInfo(def.token)
            if type(slotId) == "number" then
                local iid = GetInventoryItemID("player", slotId)
                if type(iid) == "number" and iid > 0 then
                    equippedIds[iid] = true
                end
            end
        end
    end

    local function MatchSource(src)
        local ls = Low(src)
        if raidKey == "ony" then
            if ls:find("onyxia", 1, true) then
                return true, ls:find("quest", 1, true) and "Onyxia-Quest" or "Onyxia"
            end
        elseif raidKey == "hyjal" then
            if ls:find("hyjal", 1, true) then
                return true, ls:find("quest", 1, true) and "Hyjal-Quest" or "Hyjalgipfel"
            end
        elseif raidKey == "barrow" then
            if ls:find("tiefengrabh", 1, true) or ls:find("barrow", 1, true) then
                return true, "Tiefengrabhügel"
            end
        end
        return false, nil
    end

    local seen, results = {}, {}
    local itemsMeta = ns and ns.BiSGearItems
    local getItemName = C_Item and type(C_Item.GetItemNameByID) == "function" and C_Item.GetItemNameByID or nil
    for _, phaseKey in ipairs({ "p1", "preraid" }) do
        local pdata = specData[phaseKey]
        if type(pdata) == "table" then
            for slotOrder, def in ipairs(S.SLOT_DEFS) do
                local entries = pdata[def.key]
                if type(entries) == "table" then
                    for rank, entry in ipairs(entries) do
                        local iid = type(entry) == "table" and tonumber(entry.id) or nil
                        if iid and not equippedIds[iid] and not seen[iid] then
                            local matched, defaultBoss = MatchSource(entry.src)
                            if matched then
                                seen[iid] = true
                                local meta = type(itemsMeta) == "table" and itemsMeta[iid] or nil
                                local liveName = getItemName and getItemName(iid) or nil
                                local name = (type(liveName) == "string" and liveName ~= "" and liveName)
                                    or (meta and type(meta.nameDE) == "string" and meta.nameDE ~= "" and meta.nameDE)
                                    or ("Item #" .. tostring(iid))
                                local qual = (meta and tonumber(meta.qual)) or 4
                                local boss = (type(entry.boss) == "string" and entry.boss ~= "" and entry.boss) or defaultBoss or ""
                                results[#results + 1] = {
                                    id = iid,
                                    name = name,
                                    qual = qual,
                                    boss = boss,
                                    src = entry.src or "",
                                    slotKey = def.key,
                                    slotLabel = def.label,
                                    slotOrder = slotOrder,
                                    rank = rank,
                                }
                            end
                        end
                    end
                end
            end
        end
    end

    table.sort(results, function(a, b)
        if a.rank ~= b.rank then
            return a.rank < b.rank
        end
        if a.slotOrder ~= b.slotOrder then
            return a.slotOrder < b.slotOrder
        end
        return a.name < b.name
    end)

    return {
        raidKey = raidKey,
        specKey = specKey,
        specLabel = S:GetSpecLabel(specKey) or specKey,
        items = results,
    }
end

local function NotifyChanged()
    SaveOwnSnapshot(false)
    NotifyListenersOnly()
end

-- ---------------------------------------------------------------------------
-- Events (gedrosselt mit 0,5 s Debounce)

local pendingUpdate = false
local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
eventFrame:RegisterEvent("CHARACTER_POINTS_CHANGED")
eventFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
pcall(eventFrame.RegisterEvent, eventFrame, "PLAYER_TALENT_UPDATE")
pcall(eventFrame.RegisterEvent, eventFrame, "ACTIVE_TALENT_GROUP_CHANGED")
pcall(eventFrame.RegisterEvent, eventFrame, "TRAIT_CONFIG_UPDATED")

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

local function ScheduleNotify()
    if pendingUpdate then
        return
    end
    pendingUpdate = true
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(0.5, function()
            pendingUpdate = false
            NotifyChanged()
        end)
    else
        local elapsedSum = 0
        eventFrame:SetScript("OnUpdate", function(self, elapsed)
            elapsedSum = elapsedSum + (elapsed or 0)
            if elapsedSum >= 0.5 then
                self:SetScript("OnUpdate", nil)
                pendingUpdate = false
                NotifyChanged()
            end
        end)
    end
end

eventFrame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        TryStart(0)
        return
    end
    if event == "GET_ITEM_INFO_RECEIVED" then
        if not pendingUpdate then
            ScheduleNotify()
        end
        return
    end
    ScheduleNotify()
end)
