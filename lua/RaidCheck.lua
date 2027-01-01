local _, ns = ...

-- Persönlicher Pre-Raid-Check („Raid-Check“) für jedes Gildenmitglied.
-- Rein passiv / informativ (kein Auto-Equip, kein Chat-Spam, keine geschützten Blizzard-APIs).
-- Ausschließlich für WoW: Forever EU (Interface 16001, Lua 5.1).

ns.RaidCheck = ns.RaidCheck or {}
local RC = ns.RaidCheck

local K = {
    UPCOMING_WINDOW = 1800,   -- 30 Minuten vor Start
    UPCOMING_GRACE = 600,     -- 10 Minuten nach Start
    TICK_INTERVAL = 30,       -- Intervall für Zeitfenster-Prüfung (Sek.)
    DEBOUNCE_SEC = 0.25,      -- Event-Entprellung
    DUR_OK_PCT = 60,
    DUR_WARN_PCT = 30,
    POT_OK = 5,
    FOOD_OK = 5,
    BAG_OK = 10,
    BAG_WARN = 4,
    ENCHANT_SLOTS = {
        { 1, "Kopf" },
        { 3, "Schultern" },
        { 5, "Brust" },
        { 7, "Beine" },
        { 8, "Füße" },
        { 9, "Handgelenke" },
        { 10, "Hände" },
        { 15, "Umhang" },
        { 16, "Waffenhand" },
        { 17, "Nebenhand" },
    },
    BAD_ITEM_IDS = {
        [11122] = "Karotte am Stiel",
        [25653] = "Reitgerte",
    },
    ROLE_PROFILES = {
        { key = "tank",   label = "Tank" },
        { key = "healer", label = "Heiler" },
        { key = "melee",  label = "Nahkampf" },
        { key = "caster", label = "Zauber-DD" },
    },
    ROLE_VALID = {
        tank = true,
        healer = true,
        melee = true,
        caster = true,
    },
    -- Erweiterbare Raid-Vorgaben (Grundlage für spätere pro-Raid / pro-Raidlead editierbare Regeln).
    RAID_PROFILES = {
        ony = {
            key = "ony",
            label = "Onyxias Hort",
            personalKey = "ony",
            groupKey = nil,
            reqItemId = 0,
            protPotions = nil,
        },
        barrow = {
            key = "barrow",
            label = "Die Tiefengrabhügel",
            personalKey = nil,
            groupKey = "barrow",
            reqItemId = 0,
            protPotions = nil,
        },
        hyjal = {
            key = "hyjal",
            label = "Hyjalgipfel",
            personalKey = nil,
            groupKey = nil,
            reqItemId = 0,
            protPotions = nil,
        },
    },
    REAGENTS = {
        WARLOCK = { label = "Seelensplitter",  ids = { 6265 }, ok = 10, warn = 5 },
        PALADIN = { label = "Symbol d. Könige", ids = { 21177 }, ok = 15, warn = 5 },
        PRIEST  = { label = "Heilige Kerze",   ids = { 17029, 17028 }, ok = 10, warn = 5 },
        SHAMAN  = { label = "Ankh",            ids = { 17030 }, ok = 3, warn = 1 },
        MAGE    = { label = "Arkanes Pulver",  ids = { 17020 }, ok = 15, warn = 5 },
        DRUID   = { label = "Dornenwurzel / Samen", ids = { 17026, 17034, 17035, 17036, 17037, 17038 }, ok = 10, warn = 5 },
        HUNTER  = { label = "Pfeile/Kugeln",   isAmmo = true, ok = 600, warn = 200 },
        ROGUE   = { label = "Gifte",           isPoison = true, ok = 4, warn = 1 },
    },
    RANK_ORDER = {
        ok = 1,
        warn = 2,
        bad = 3,
    },
}

local S = {
    initialized = false,
    callbacks = {},
    evFrame = nil,
    pendingNotify = false,
    testMode = false,
    sessionRaidKey = nil,
    sessionReqLeader = nil,
    bisSets = nil,
}

-- ---------------------------------------------------------------------------
-- Hilfsfunktionen

local function OwnName()
    if ns and type(ns.GetOwnName) == "function" then
        return ns:StripRealm(ns:GetOwnName() or "")
    end
    if type(UnitName) == "function" then
        local n = UnitName("player")
        if type(n) == "string" and n ~= "" then
            return (ns and type(ns.StripRealm) == "function") and ns:StripRealm(n) or n
        end
    end
    return ""
end

local function OwnClass()
    if type(UnitClass) == "function" then
        local _, tok = UnitClass("player")
        return type(tok) == "string" and tok or ""
    end
    return ""
end

local function Lower(s)
    if type(s) ~= "string" then
        return ""
    end
    if ns and type(ns.LowerUTF8) == "function" then
        return ns:LowerUTF8(s)
    end
    return s:lower()
end

local function Print(msg, isErr)
    if DEFAULT_CHAT_FRAME and type(DEFAULT_CHAT_FRAME.AddMessage) == "function" then
        local col = isErr and "|cffff6655" or "|cff00ccff"
        DEFAULT_CHAT_FRAME:AddMessage(col .. "Aeternum:|r " .. tostring(msg))
    end
end

local function Worst(a, b)
    local ra = K.RANK_ORDER[a] or 1
    local rb = K.RANK_ORDER[b] or 1
    return rb > ra and b or a
end

local function GetDB()
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if type(AeternumDB.raidCheck) ~= "table" then
        AeternumDB.raidCheck = {}
    end
    local db = AeternumDB.raidCheck
    if db.autoButton == nil then db.autoButton = true end
    if db.collapsedInTab == nil then db.collapsedInTab = true end
    if type(db.roleByChar) ~= "table" then db.roleByChar = {} end
    return db
end

function RC:GetDB()
    return GetDB()
end

function RC:GetConstants()
    return K
end

function RC:RegisterOnChange(fn)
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

local function Notify(kind)
    for _, fn in ipairs(S.callbacks) do
        pcall(fn, kind)
    end
end

local function ScheduleNotify(kind)
    if S.pendingNotify then
        return
    end
    S.pendingNotify = true
    local function Run()
        S.pendingNotify = false
        Notify(kind or "update")
    end
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(K.DEBOUNCE_SEC, Run)
    else
        Run()
    end
end

-- ---------------------------------------------------------------------------
-- Raid-Liste, Rollen-Profil, Sichtbarkeit & Test-Modus

function RC:GetRaidOptions()
    local out = {}
    if ns.Raids and type(ns.Raids.list) == "table" then
        for _, r in ipairs(ns.Raids.list) do
            local label = r.de or r.name or r.key
            out[#out + 1] = {
                key = r.key,
                label = label,
                size = r.size,
            }
        end
    end
    if #out == 0 then
        for _, key in ipairs({ "ony", "barrow", "hyjal" }) do
            local p = K.RAID_PROFILES[key]
            if p then
                out[#out + 1] = { key = p.key, label = p.label }
            end
        end
    end
    return out
end

function RC:GetRaidProfile(raidKey)
    if type(raidKey) == "string" and K.RAID_PROFILES[raidKey] then
        return K.RAID_PROFILES[raidKey]
    end
    local r = ns.Raids and type(ns.Raids.Get) == "function" and ns.Raids:Get(raidKey) or nil
    if r then
        return {
            key = r.key,
            label = r.de or r.name or r.key,
            personalKey = nil,
            groupKey = nil,
            reqItemId = 0,
            protPotions = nil,
        }
    end
    return K.RAID_PROFILES.ony
end

function RC:GetAutoButton()
    return GetDB().autoButton == true
end

function RC:SetAutoButton(enabled)
    GetDB().autoButton = enabled and true or false
    Notify("settings")
end

function RC:IsTestMode()
    return S.testMode == true
end

function RC:ToggleTestMode()
    S.testMode = not S.testMode
    if S.testMode then
        Print("Pre-Raid-Check Test-Modus AKTIV (/aet rctest zum Beenden).")
    else
        Print("Pre-Raid-Check Test-Modus beendet.")
    end
    Notify("test")
end

function RC:GetActivationContext()
    local upcoming = nil
    if ns.Planner and type(ns.Planner.GetUpcomingConfirmedRaid) == "function" then
        local ok, res = pcall(ns.Planner.GetUpcomingConfirmedRaid, K.UPCOMING_WINDOW, K.UPCOMING_GRACE)
        if ok and type(res) == "table" then
            upcoming = res
        end
    end
    if S.testMode then
        return { showButton = true, reason = "test", upcoming = upcoming, testMode = true }
    end
    if not GetDB().autoButton then
        return { showButton = false, reason = nil, upcoming = upcoming, testMode = false }
    end
    if type(IsInRaid) == "function" and IsInRaid() then
        return { showButton = true, reason = "raid", upcoming = upcoming, testMode = false }
    end
    if upcoming then
        return { showButton = true, reason = "upcoming", upcoming = upcoming, testMode = false }
    end
    return { showButton = false, reason = nil, upcoming = nil, testMode = false }
end

function RC:GetEffectiveRaidKey()
    if S.sessionRaidKey and (K.RAID_PROFILES[S.sessionRaidKey] or (ns.Raids and ns.Raids:Get(S.sessionRaidKey))) then
        return S.sessionRaidKey
    end
    local ctx = self:GetActivationContext()
    if ctx.upcoming and ctx.upcoming.raidKey then
        return ctx.upcoming.raidKey
    end
    if ns.Planner and type(ns.Planner.GetNextConfirmedRaid) == "function" then
        local ok, nxt = pcall(ns.Planner.GetNextConfirmedRaid, 7 * 86400)
        if ok and type(nxt) == "table" and nxt.raidKey then
            return nxt.raidKey
        end
    end
    local opts = self:GetRaidOptions()
    return (opts[1] and opts[1].key) or "ony"
end

function RC:SetSelectedRaid(raidKey)
    if type(raidKey) == "string" and raidKey ~= "" then
        S.sessionRaidKey = raidKey
        GetDB().selectedRaid = raidKey
        Notify("raid")
    end
end

function RC:GetRoleProfiles()
    return K.ROLE_PROFILES
end

local function DetectDefaultRoleProfile()
    local role = (ns and type(ns.GetOwnRole) == "function") and ns:GetOwnRole() or nil
    if role == "T" then
        return "tank"
    elseif role == "H" then
        return "healer"
    end
    local cls = OwnClass()
    local spec = (ns.BiSScore and type(ns.BiSScore.GetOwnSpecSetting) == "function") and ns.BiSScore:GetOwnSpecSetting() or nil
    if spec == "protection" then
        return "tank"
    elseif spec == "holy" or spec == "discipline" or spec == "restoration" then
        return "healer"
    end
    if cls == "WARRIOR" or cls == "ROGUE" or cls == "HUNTER" or cls == "PALADIN" then
        return "melee"
    elseif cls == "MAGE" or cls == "WARLOCK" or cls == "PRIEST" then
        return "caster"
    elseif cls == "DRUID" then
        return (spec == "balance") and "caster" or "melee"
    elseif cls == "SHAMAN" then
        return (spec == "elemental") and "caster" or "melee"
    end
    return "melee"
end

function RC:GetRoleProfile()
    local own = OwnName()
    local saved = (own ~= "") and GetDB().roleByChar[own] or nil
    if saved and K.ROLE_VALID[saved] then
        return saved
    end
    return DetectDefaultRoleProfile()
end

function RC:SetRoleProfile(roleKey)
    if not K.ROLE_VALID[roleKey] then
        return
    end
    local own = OwnName()
    if own == "" then
        return
    end
    GetDB().roleByChar[own] = roleKey
    Notify("role")
end

-- ---------------------------------------------------------------------------
-- Container- & Item-Helfer

local function GetContainerNumSlotsSafe(bag)
    if C_Container and type(C_Container.GetContainerNumSlots) == "function" then
        return C_Container.GetContainerNumSlots(bag) or 0
    elseif type(GetContainerNumSlots) == "function" then
        return GetContainerNumSlots(bag) or 0
    end
    return 0
end

local function GetContainerNumFreeSlotsSafe(bag)
    if C_Container and type(C_Container.GetContainerNumFreeSlots) == "function" then
        local free, bagType = C_Container.GetContainerNumFreeSlots(bag)
        return tonumber(free) or 0, tonumber(bagType) or 0
    elseif type(GetContainerNumFreeSlots) == "function" then
        local free, bagType = GetContainerNumFreeSlots(bag)
        return tonumber(free) or 0, tonumber(bagType) or 0
    end
    return 0, 0
end

local function GetContainerItemInfoSafe(bag, slot)
    if C_Container and type(C_Container.GetContainerItemInfo) == "function" then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if type(info) == "table" then
            return info.itemID, tonumber(info.stackCount) or 1, info.hyperlink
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

local function GetItemCountSafe(itemId, includeBank)
    if C_Item and type(C_Item.GetItemCount) == "function" then
        local ok, n = pcall(C_Item.GetItemCount, itemId, includeBank)
        if ok and type(n) == "number" then
            return n
        end
    elseif type(GetItemCount) == "function" then
        local ok, n = pcall(GetItemCount, itemId, includeBank)
        if ok and type(n) == "number" then
            return n
        end
    end
    return 0
end

local function BuildBiSConsumableSets()
    if S.bisSets then
        return S.bisSets
    end
    local sets = { flask = {}, elixir = {}, potion = {} }
    if type(ns.BiSConsumables) == "table" then
        for _, specs in pairs(ns.BiSConsumables) do
            if type(specs) == "table" then
                for _, def in pairs(specs) do
                    if type(def) == "table" then
                        for _, id in ipairs(def.flask or {}) do sets.flask[id] = true end
                        for _, id in ipairs(def.elixir or {}) do sets.elixir[id] = true end
                        for _, id in ipairs(def.potion or {}) do sets.potion[id] = true end
                    end
                end
            end
        end
    end
    S.bisSets = sets
    return sets
end

local function IsFoodName(low)
    if low == "" then
        return false
    end
    return low:find("suppe", 1, true)
        or low:find("steak", 1, true)
        or low:find("fisch", 1, true)
        or low:find("mahl", 1, true)
        or low:find("dumpling", 1, true)
        or low:find("filet", 1, true)
        or low:find("kotelett", 1, true)
        or low:find("wurst", 1, true)
        or low:find("kuchen", 1, true)
        or low:find("eintopf", 1, true)
        or low:find("braten", 1, true)
        or low:find("rührei", 1, true)
        or low:find("muschel", 1, true)
        or low:find("rippchen", 1, true)
        or low:find("kaviar", 1, true)
        or low:find("flunder", 1, true)
        or low:find("barsch", 1, true)
        or low:find("lachs", 1, true)
        or low:find("squid", 1, true)
        or low:find("kalmar", 1, true)
        or low:find("sonnenlachs", 1, true)
        or low:find("nachtflossen", 1, true)
        or low:find("gesegnete", 1, true)
end

local function IsProjectileItem(id, low)
    if id and C_Item and type(C_Item.GetItemInfoInstant) == "function" then
        local _, _, _, _, _, classId = C_Item.GetItemInfoInstant(id)
        if classId == 6 then
            return true
        end
    end
    if low ~= "" and (low:find("pfeil", 1, true) or low:find("kugel", 1, true) or low:find("arrow", 1, true) or low:find("bullet", 1, true)) then
        return true
    end
    return false
end

local function IsPoisonName(low)
    if low == "" then
        return false
    end
    return (low:find("gift", 1, true) or low:find("poison", 1, true))
        and not low:find("gegengift", 1, true)
        and not low:find("antidote", 1, true)
end

-- ---------------------------------------------------------------------------
-- Die 5 Prüfbereiche

local function CheckAccess(profile)
    local lines = {}
    local status = "ok"
    local summary = "Kein persönlicher Zugang nötig"

    if profile.personalKey then
        local def = ns.Keys and type(ns.Keys.GetDef) == "function" and ns.Keys:GetDef(profile.personalKey) or nil
        local keyName = (def and def.name) or profile.personalKey
        local loc = (ns.Keys and type(ns.Keys.GetOwnKeyLocation) == "function") and ns.Keys:GetOwnKeyLocation(profile.personalKey) or "missing"
        if loc == "char" then
            status = "ok"
            summary = keyName .. " dabei"
            lines[#lines + 1] = { status = "ok", text = string.format("%s ist am Charakter / in den Taschen.", keyName) }
        elseif loc == "bank" then
            status = "warn"
            summary = keyName .. " auf der Bank"
            lines[#lines + 1] = { status = "warn", text = string.format("%s liegt auf der Bank – vor dem Raid abholen!", keyName) }
        else
            status = "bad"
            summary = keyName .. " fehlt"
            lines[#lines + 1] = { status = "bad", text = string.format("%s fehlt (persönlicher Zugang für %s).", keyName, profile.label) }
        end
    elseif profile.groupKey then
        local def = ns.Keys and type(ns.Keys.GetDef) == "function" and ns.Keys:GetDef(profile.groupKey) or nil
        local keyName = (def and def.name) or profile.groupKey
        local loc = (ns.Keys and type(ns.Keys.GetOwnKeyLocation) == "function") and ns.Keys:GetOwnKeyLocation(profile.groupKey) or "missing"
        if loc == "char" then
            status = "ok"
            summary = "Kein Zugang nötig · Schlüssel dabei"
            lines[#lines + 1] = { status = "ok", text = string.format("Kein persönlicher Zugang nötig. Du hast %s dabei (Türöffner).", keyName) }
        elseif loc == "bank" then
            status = "warn"
            summary = keyName .. " auf der Bank"
            lines[#lines + 1] = { status = "warn", text = string.format("Kein persönlicher Zugang nötig · Hinweis: %s liegt auf der Bank.", keyName) }
        else
            status = "ok"
            summary = "Kein persönlicher Zugang nötig"
            lines[#lines + 1] = { status = "ok", text = string.format("Kein persönlicher Zugang nötig (1× %s im Raid genügt).", keyName) }
        end
    else
        lines[#lines + 1] = { status = "ok", text = string.format("Für %s ist aktuell kein spezieller Schlüssel erforderlich.", profile.label) }
    end

    return {
        key = "access",
        title = "Zugang & Schlüssel",
        status = status,
        summary = summary,
        lines = lines,
    }
end

local function GetCurrentRaidLeaderName()
    if type(IsInRaid) ~= "function" or not IsInRaid() then
        return nil
    end
    local n = (type(GetNumGroupMembers) == "function" and GetNumGroupMembers()) or 0
    for i = 1, n do
        local rawName, rank = GetRaidRosterInfo(i)
        if type(rawName) == "string" and rawName ~= "" then
            local isL = (tonumber(rank) == 2)
            if not isL and type(UnitIsGroupLeader) == "function" then
                local ok, res = pcall(UnitIsGroupLeader, "raid" .. i)
                isL = ok and res == true
            end
            if isL then
                local short = (ns and type(ns.StripRealm) == "function") and ns:StripRealm(rawName) or rawName
                return (ns and type(ns.ResolveGuildMemberName) == "function" and ns:ResolveGuildMemberName(short)) or short
            end
        end
    end
    return nil
end

local function DefaultReqConfig()
    if ns.Planner and type(ns.Planner.GetDefaultRaidReqs) == "function" then
        return ns.Planner.GetDefaultRaidReqs()
    end
    return {
        durRed = K.DUR_WARN_PCT,
        badItems = true,
        enchMode = 1,
        reqItemId = 0,
        hpPot = K.POT_OK,
        mpPot = K.POT_OK,
        flaskMode = 1,
        food = K.FOOD_OK,
        protType = "none",
        protCount = 0,
    }
end

local function MatchesProtType(low, protType)
    if low == "" then
        return false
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
    return low:find("schutztrank", 1, true) or low:find("protection potion", 1, true)
end

local PROT_LABELS = {
    fire = "Feuerschutztränke",
    shadow = "Schattenschutztränke",
    nature = "Naturschutztränke",
    frost = "Frostschutztränke",
    arcane = "Arkanschutztränke",
    any = "Schutztränke",
}

function RC:GetReqLeaderOverride()
    return S.sessionReqLeader
end

function RC:SetReqLeaderOverride(val)
    if val == nil or val == "" or val == "__auto__" then
        S.sessionReqLeader = nil
    else
        S.sessionReqLeader = val
    end
    Notify("reqLeader")
end

function RC:GetReqLeaderOptions()
    local out = {
        { key = "__auto__", label = "Auto (Raid / Team)", r = 0.78, g = 0.85, b = 0.72 },
        { key = "__default__", label = "Standard", r = 0.72, g = 0.76, b = 0.68 },
    }
    local roster = ns and type(ns.GetRoster) == "function" and ns:GetRoster(30) or nil
    local leaders = (ns.Planner and type(ns.Planner.GetRaidReqLeaders) == "function") and ns.Planner.GetRaidReqLeaders() or {}
    for _, nm in ipairs(leaders) do
        local r, g, b = 1, 1, 1
        if roster and roster.class and roster.class[nm] and type(ns.GetClassColor) == "function" then
            r, g, b = ns:GetClassColor(roster.class[nm], nil, r, g, b)
        end
        out[#out + 1] = { key = nm, label = nm, r = r, g = g, b = b }
    end
    return out
end

function RC:ResolveRequirements(raidKey)
    local leader = nil
    local sourceKind = "default"
    if S.sessionReqLeader == "__default__" then
        return {
            cfg = DefaultReqConfig(),
            isCustom = false,
            leader = nil,
            sourceKind = "manual",
            sourceLabel = "Standard",
        }
    elseif type(S.sessionReqLeader) == "string" and S.sessionReqLeader ~= "" then
        leader = S.sessionReqLeader
        sourceKind = "manual"
    else
        -- 4-stufige Priorität: Raid-Leader im Raid -> Termin-Raid-Lead -> eigenes Team -> Standard
        local rlName = GetCurrentRaidLeaderName()
        if rlName and rlName ~= "" then
            leader = rlName
            sourceKind = "raid"
        else
            local ctx = self:GetActivationContext()
            if ctx.upcoming and ctx.upcoming.leader then
                leader = ctx.upcoming.leader
                sourceKind = "event"
            elseif ns.Planner and type(ns.Planner.GetNextConfirmedRaid) == "function" then
                local ok, nxt = pcall(ns.Planner.GetNextConfirmedRaid, 7 * 86400)
                if ok and type(nxt) == "table" and nxt.leader and (not nxt.raidKey or nxt.raidKey == raidKey) then
                    leader = nxt.leader
                    sourceKind = "event"
                end
            end
            if not leader and ns.Planner and type(ns.Planner.GetTeamLeaderForPlayer) == "function" then
                local tl = ns.Planner.GetTeamLeaderForPlayer(OwnName())
                if tl and tl ~= "" then
                    leader = tl
                    sourceKind = "team"
                end
            end
        end
    end

    if leader and ns.Planner and type(ns.Planner.GetRaidReqs) == "function" then
        local cfg, isCustom = ns.Planner.GetRaidReqs(leader, raidKey)
        local srcTag = isCustom and leader or (leader .. " (Standard)")
        return {
            cfg = cfg,
            isCustom = isCustom,
            leader = leader,
            sourceKind = sourceKind,
            sourceLabel = srcTag,
        }
    end
    return {
        cfg = DefaultReqConfig(),
        isCustom = false,
        leader = nil,
        sourceKind = "default",
        sourceLabel = "Standard",
    }
end

local function CheckGear(profile, reqCfg)
    reqCfg = reqCfg or DefaultReqConfig()
    local lines = {}
    local status = "ok"
    local durRed = tonumber(reqCfg.durRed) or 0
    local durWarn = durRed > 0 and math.min(90, durRed + 30) or 0

    -- 1) Haltbarkeit
    local minDur, durSum, durCnt = 100, 0, 0
    if type(GetInventoryItemDurability) == "function" then
        for slot = 1, 18 do
            local cur, mx = GetInventoryItemDurability(slot)
            if cur and mx and mx > 0 then
                local pct = math.floor((cur * 100 / mx) + 0.5)
                if pct < minDur then minDur = pct end
                durSum = durSum + pct
                durCnt = durCnt + 1
            end
        end
    end
    local avgDur = durCnt > 0 and math.floor((durSum / durCnt) + 0.5) or 100
    if durRed <= 0 then
        lines[#lines + 1] = { status = "ok", text = string.format("Haltbarkeit (Prüfung aus): min. %d %% (Ø %d %%).", minDur, avgDur) }
    elseif minDur < durRed then
        status = Worst(status, "bad")
        lines[#lines + 1] = { status = "bad", text = string.format("Haltbarkeit kritisch: min. %d %% (Ø %d %%, Soll ≥ %d %%) – reparieren!", minDur, avgDur, durRed) }
    elseif minDur < durWarn then
        status = Worst(status, "warn")
        lines[#lines + 1] = { status = "warn", text = string.format("Haltbarkeit mittel: min. %d %% (Ø %d %%, Grün ≥ %d %%).", minDur, avgDur, durWarn) }
    else
        lines[#lines + 1] = { status = "ok", text = string.format("Haltbarkeit gut: min. %d %% (Ø %d %%).", minDur, avgDur) }
    end

    -- 2) Fehl-Items (Angel, Karotte am Stiel, Reitgerte)
    local badFound = {}
    if reqCfg.badItems ~= false then
        local mhLink = type(GetInventoryItemLink) == "function" and GetInventoryItemLink("player", 16) or nil
        if mhLink then
            local itemId = tonumber(mhLink:match("item:(%d+)"))
            local isPole = false
            if itemId and C_Item and type(C_Item.GetItemInfoInstant) == "function" then
                local _, _, subType = C_Item.GetItemInfoInstant(itemId)
                if type(subType) == "string" then
                    local subLow = Lower(subType)
                    if subLow:find("angel", 1, true) or subLow:find("fishing", 1, true) then
                        isPole = true
                    end
                end
            end
            if isPole or Lower(mhLink):find("angel", 1, true) or Lower(mhLink):find("fishing pole", 1, true) then
                badFound[#badFound + 1] = "Angel"
            end
        end
        for _, slot in ipairs({ 13, 14 }) do
            local link = type(GetInventoryItemLink) == "function" and GetInventoryItemLink("player", slot) or nil
            local id = link and tonumber(link:match("item:(%d+)")) or nil
            if id and K.BAD_ITEM_IDS[id] then
                badFound[#badFound + 1] = K.BAD_ITEM_IDS[id]
            end
        end
        if #badFound > 0 then
            status = Worst(status, "bad")
            lines[#lines + 1] = { status = "bad", text = "Fehl-Item angelegt: " .. table.concat(badFound, ", ") .. "." }
        end
    end

    -- 3) Raid-Pflichtitem
    local reqId = tonumber(reqCfg.reqItemId) or tonumber(profile.reqItemId) or 0
    if reqId > 0 then
        local onChar = GetItemCountSafe(reqId, false) > 0
        if not onChar and type(GetInventoryItemID) == "function" then
            for slot = 1, 18 do
                if GetInventoryItemID("player", slot) == reqId then
                    onChar = true
                    break
                end
            end
        end
        local itemLabel = (C_Item and type(C_Item.GetItemNameByID) == "function" and C_Item.GetItemNameByID(reqId)) or ("Item #" .. tostring(reqId))
        if onChar then
            lines[#lines + 1] = { status = "ok", text = string.format("Pflichtitem dabei: %s.", itemLabel) }
        elseif GetItemCountSafe(reqId, true) > 0 then
            status = Worst(status, "warn")
            lines[#lines + 1] = { status = "warn", text = string.format("Pflichtitem auf der Bank: %s.", itemLabel) }
        else
            status = Worst(status, "bad")
            lines[#lines + 1] = { status = "bad", text = string.format("Pflichtitem fehlt: %s.", itemLabel) }
        end
    end

    -- 4) Verzauberungen auf den 10 Hauptslots
    local enchMode = tonumber(reqCfg.enchMode)
    if enchMode == nil then enchMode = 1 end
    local missingSlots = {}
    local enchHave, enchTot = 0, 0
    if type(GetInventoryItemLink) == "function" then
        for _, def in ipairs(K.ENCHANT_SLOTS) do
            local slotId, slotLabel = def[1], def[2]
            local link = GetInventoryItemLink("player", slotId)
            if link then
                enchTot = enchTot + 1
                local enchId = tonumber(link:match("item:%d+:(%d+)"))
                if enchId and enchId > 0 then
                    enchHave = enchHave + 1
                else
                    missingSlots[#missingSlots + 1] = slotLabel
                end
            end
        end
    end
    if enchMode == 0 then
        lines[#lines + 1] = { status = "ok", text = string.format("Verzauberungen (Prüfung aus): %d/%d Hauptslots.", enchHave, enchTot) }
    elseif #missingSlots > 0 then
        local eStat = (enchMode >= 2) and "bad" or "warn"
        status = Worst(status, eStat)
        lines[#lines + 1] = {
            status = eStat,
            text = string.format("Unverzaubert (%d/%d): %s.", enchHave, enchTot, table.concat(missingSlots, ", ")),
            craftProf = "enchanting",
            craftLabel = "Verzauberkunst",
        }
    else
        lines[#lines + 1] = { status = "ok", text = string.format("Verzauberungen: alle %d/%d Hauptslots verzaubert.", enchHave, enchTot) }
    end

    local summary
    if #badFound > 0 then
        summary = "Fehl-Item angelegt (" .. table.concat(badFound, ", ") .. ")"
    elseif durRed > 0 and minDur < durRed then
        summary = string.format("Reparieren! Min. %d %%", minDur)
    elseif status == "bad" and enchMode >= 2 and #missingSlots > 0 then
        summary = string.format("Pflicht: %d unverzaubert", #missingSlots)
    elseif status == "warn" and enchMode > 0 and #missingSlots > 0 then
        summary = string.format("Min. %d %% · %d unverzaubert", minDur, #missingSlots)
    elseif status == "warn" then
        summary = string.format("Haltbarkeit min. %d %%", minDur)
    else
        summary = string.format("OK · Min. %d %% · %d/%d verz.", minDur, enchHave, enchTot)
    end

    return {
        key = "gear",
        title = "Ausrüstung & Haltbarkeit",
        status = status,
        summary = summary,
        lines = lines,
    }
end

local function CheckConsumables(profile, roleKey, reqCfg)
    reqCfg = reqCfg or DefaultReqConfig()
    local bis = BuildBiSConsumableSets()
    local hp, mp, flask, elixir, food, prot = 0, 0, 0, 0, 0, 0
    local protType = reqCfg.protType or "none"

    for bag = 0, 4 do
        local slots = GetContainerNumSlotsSafe(bag)
        for slot = 1, slots do
            local id, cnt, link = GetContainerItemInfoSafe(bag, slot)
            if id and cnt and cnt > 0 then
                local nm = link and link:match("%[(.-)%]") or ""
                local low = Lower(nm)
                local matched = false
                if bis.flask[id] or low:find("fläschchen", 1, true) or low:find("flask", 1, true) then
                    flask = flask + cnt
                    matched = true
                elseif low:find("schutztrank", 1, true) or low:find("protection potion", 1, true) then
                    if protType == "none" or protType == "any" or MatchesProtType(low, protType) then
                        prot = prot + cnt
                    end
                    matched = true
                elseif bis.elixir[id] or low:find("elixier", 1, true) or low:find("elixir", 1, true) or low:find("destillat", 1, true) then
                    elixir = elixir + cnt
                    matched = true
                elseif low:find("heiltrank", 1, true) or low:find("healing potion", 1, true) or low:find("gesundheitsstein", 1, true) or low:find("healthstone", 1, true) then
                    hp = hp + cnt
                    matched = true
                elseif low:find("manatrank", 1, true) or low:find("mana potion", 1, true) or low:find("dunkle rune", 1, true) or low:find("dämonische rune", 1, true) then
                    mp = mp + cnt
                    matched = true
                elseif bis.potion[id] then
                    if roleKey == "healer" or roleKey == "caster" then
                        mp = mp + cnt
                    else
                        hp = hp + cnt
                    end
                    matched = true
                end
                if not matched and IsFoodName(low) then
                    food = food + cnt
                end
            end
        end
    end

    local lines = {}
    local status = "ok"
    local isManaRole = (roleKey == "healer" or roleKey == "caster")

    -- Haupttränke je nach Rollenprofil & Raidanforderungen
    local potSoll = isManaRole and (tonumber(reqCfg.mpPot) or 0) or (tonumber(reqCfg.hpPot) or 0)
    local mainCnt = isManaRole and mp or hp
    local mainLabel = isManaRole and "Manatränke / Runen" or "Heiltränke / Gesundheitssteine"
    if potSoll <= 0 then
        lines[#lines + 1] = { status = "ok", text = string.format("%s (Prüfung aus): %d Stück.", mainLabel, mainCnt) }
    elseif mainCnt >= potSoll then
        lines[#lines + 1] = { status = "ok", text = string.format("%s: %d Stück (Soll ≥ %d).", mainLabel, mainCnt, potSoll) }
    elseif mainCnt >= 1 then
        status = Worst(status, "warn")
        lines[#lines + 1] = {
            status = "warn",
            text = string.format("%s: nur %d Stück (Soll ≥ %d).", mainLabel, mainCnt, potSoll),
            craftProf = "alchemy",
            craftLabel = "Alchemie",
        }
    else
        status = Worst(status, "bad")
        lines[#lines + 1] = {
            status = "bad",
            text = string.format("%s: 0 Stück – fehlen! (Soll ≥ %d).", mainLabel, potSoll),
            craftProf = "alchemy",
            craftLabel = "Alchemie",
        }
    end
    if isManaRole and hp > 0 then
        lines[#lines + 1] = { status = "ok", text = string.format("Zusätzlich Heiltränke/Steine: %d Stück.", hp) }
    end

    -- Fläschchen / Elixiere
    local flaskMode = tonumber(reqCfg.flaskMode)
    if flaskMode == nil then flaskMode = 1 end
    if flaskMode == 0 then
        lines[#lines + 1] = { status = "ok", text = string.format("Fläschchen/Elixiere (Prüfung aus): %d Fl., %d El.", flask, elixir) }
    elseif flaskMode == 2 then
        if flask >= 1 then
            lines[#lines + 1] = { status = "ok", text = string.format("Fläschchen (Pflicht): %d Stück vorhanden.", flask) }
        else
            status = Worst(status, "bad")
            lines[#lines + 1] = {
                status = "bad",
                text = "Fläschchen Pflicht: 0 Stück in den Taschen!",
                craftProf = "alchemy",
                craftLabel = "Alchemie",
            }
        end
    else
        if flask >= 1 or elixir >= 2 then
            local txt = flask >= 1 and string.format("Fläschchen/Elixiere: %d Fläschchen, %d Elixiere.", flask, elixir)
                or string.format("Fläschchen/Elixiere: %d Elixiere (Soll ≥ 2 oder 1 Fläschchen).", elixir)
            lines[#lines + 1] = { status = "ok", text = txt }
        elseif elixir == 1 then
            status = Worst(status, "warn")
            lines[#lines + 1] = {
                status = "warn",
                text = "Fläschchen/Elixiere: nur 1 Elixier (Soll: 1 Fläschchen oder ≥ 2 Elixiere).",
                craftProf = "alchemy",
                craftLabel = "Alchemie",
            }
        else
            status = Worst(status, "bad")
            lines[#lines + 1] = {
                status = "bad",
                text = "Fläschchen/Elixiere: fehlen (Soll: 1 Fläschchen oder ≥ 2 Elixiere).",
                craftProf = "alchemy",
                craftLabel = "Alchemie",
            }
        end
    end

    -- Bufffood
    local foodSoll = tonumber(reqCfg.food) or 0
    if foodSoll <= 0 then
        lines[#lines + 1] = { status = "ok", text = string.format("Bufffood (Prüfung aus): %d Stück.", food) }
    elseif food >= foodSoll then
        lines[#lines + 1] = { status = "ok", text = string.format("Bufffood: %d Stück (Soll ≥ %d).", food, foodSoll) }
    elseif food >= 1 then
        status = Worst(status, "warn")
        lines[#lines + 1] = {
            status = "warn",
            text = string.format("Bufffood: nur %d Stück (Soll ≥ %d).", food, foodSoll),
            craftProf = "cooking",
            craftLabel = "Kochen",
        }
    else
        status = Worst(status, "bad")
        lines[#lines + 1] = {
            status = "bad",
            text = string.format("Bufffood: 0 Stück – fehlt! (Soll ≥ %d).", foodSoll),
            craftProf = "cooking",
            craftLabel = "Kochen",
        }
    end

    -- Raid-spezifische Schutztränke
    local protSoll = tonumber(reqCfg.protCount) or 0
    if protType ~= "none" and protSoll > 0 then
        local protLabel = PROT_LABELS[protType] or "Schutztränke"
        if prot >= protSoll then
            lines[#lines + 1] = { status = "ok", text = string.format("%s: %d Stück (Soll ≥ %d).", protLabel, prot, protSoll) }
        elseif prot >= 1 then
            status = Worst(status, "warn")
            lines[#lines + 1] = {
                status = "warn",
                text = string.format("%s: nur %d Stück (Soll ≥ %d).", protLabel, prot, protSoll),
                craftProf = "alchemy",
                craftLabel = "Alchemie",
            }
        else
            status = Worst(status, "bad")
            lines[#lines + 1] = {
                status = "bad",
                text = string.format("%s: 0 Stück – fehlen! (Soll ≥ %d).", protLabel, protSoll),
                craftProf = "alchemy",
                craftLabel = "Alchemie",
            }
        end
    end

    local roleLabel = roleKey
    for _, rp in ipairs(K.ROLE_PROFILES) do
        if rp.key == roleKey then
            roleLabel = rp.label
            break
        end
    end
    local summary = string.format("%s · %d Tränke · %d Fl./%d El. · %d Essen", roleLabel, mainCnt, flask, elixir, food)

    return {
        key = "consumables",
        title = "Verbrauchsgüter",
        status = status,
        summary = summary,
        lines = lines,
    }
end

local function CheckReagents()
    local cls = OwnClass()
    local def = K.REAGENTS[cls]
    if not def then
        return {
            key = "reagents",
            title = "Klassen-Reagenzien",
            status = "ok",
            summary = "Keine Reagenzien nötig",
            lines = { { status = "ok", text = "Für deine Klasse sind keine Raid-Reagenzien erforderlich." } },
        }
    end

    local count = 0
    local idSet = {}
    if type(def.ids) == "table" then
        for _, id in ipairs(def.ids) do
            idSet[id] = true
        end
    end

    for bag = 0, 4 do
        local slots = GetContainerNumSlotsSafe(bag)
        for slot = 1, slots do
            local id, cnt, link = GetContainerItemInfoSafe(bag, slot)
            if id and cnt and cnt > 0 then
                local nm = link and link:match("%[(.-)%]") or ""
                local low = Lower(nm)
                if idSet[id] then
                    count = count + cnt
                elseif def.isAmmo and IsProjectileItem(id, low) then
                    count = count + cnt
                elseif def.isPoison and IsPoisonName(low) then
                    count = count + cnt
                end
            end
        end
    end

    if def.isAmmo and type(GetInventoryItemCount) == "function" then
        local ok, ammoCnt = pcall(GetInventoryItemCount, "player", 0)
        if ok and type(ammoCnt) == "number" and ammoCnt > 0 then
            count = count + ammoCnt
        end
    end

    local status
    if count >= def.ok then
        status = "ok"
    elseif count >= def.warn then
        status = "warn"
    else
        status = "bad"
    end

    local lines = {
        {
            status = status,
            text = string.format("%s: %d Stück (Grün ≥ %d · Gelb ≥ %d).", def.label, count, def.ok, def.warn),
        },
    }
    if cls == "ROGUE" then
        local tools = GetItemCountSafe(5060, false) + GetItemCountSafe(5530, false)
        local flash = GetItemCountSafe(5140, false)
        lines[#lines + 1] = {
            status = "ok",
            text = string.format("Zusatzinfo: Diebeswerkzeug %d · Blitzstrahlpulver %d.", tools, flash),
        }
    end

    local summary = string.format("%s: %d (Soll ≥ %d)", def.label, count, def.ok)
    return {
        key = "reagents",
        title = "Klassen-Reagenzien",
        status = status,
        summary = summary,
        lines = lines,
    }
end

local function CheckBags()
    local freeGeneral = 0
    for bag = 0, 4 do
        local free, bagType = GetContainerNumFreeSlotsSafe(bag)
        if bagType == 0 then
            freeGeneral = freeGeneral + free
        end
    end
    local status, text
    if freeGeneral >= K.BAG_OK then
        status = "ok"
        text = string.format("%d freie Inventarplätze für Raid-Loot (Soll ≥ %d).", freeGeneral, K.BAG_OK)
    elseif freeGeneral >= K.BAG_WARN then
        status = "warn"
        text = string.format("Nur %d freie Inventarplätze – Taschen bald aufräumen (Soll ≥ %d).", freeGeneral, K.BAG_OK)
    else
        status = "bad"
        text = string.format("Taschen fast voll: nur %d frei! (Soll ≥ %d).", freeGeneral, K.BAG_OK)
    end
    return {
        key = "bags",
        title = "Taschenplatz",
        status = status,
        summary = string.format("%d freie Plätze", freeGeneral),
        lines = { { status = status, text = text } },
    }
end

-- ---------------------------------------------------------------------------
-- Gesamtauswertung

function RC:Evaluate(raidKey)
    local effectiveKey = raidKey or self:GetEffectiveRaidKey()
    local profile = self:GetRaidProfile(effectiveKey)
    local roleKey = self:GetRoleProfile()
    local ctx = self:GetActivationContext()

    local reqInfo = self:ResolveRequirements(effectiveKey)

    local categories = {
        CheckAccess(profile),
        CheckGear(profile, reqInfo.cfg),
        CheckConsumables(profile, roleKey, reqInfo.cfg),
        CheckReagents(),
        CheckBags(),
    }

    local greenCount = 0
    local overall = "ok"
    for _, cat in ipairs(categories) do
        if cat.status == "ok" then
            greenCount = greenCount + 1
        end
        overall = Worst(overall, cat.status)
    end

    local total = #categories
    local headline
    if overall == "ok" then
        headline = string.format("Bereit für %s (%d/%d)", profile.label, greenCount, total)
    elseif overall == "warn" then
        headline = string.format("Fast bereit für %s (%d/%d)", profile.label, greenCount, total)
    else
        headline = string.format("Fehlt etwas für %s (%d/%d)", profile.label, greenCount, total)
    end

    return {
        raidKey = profile.key,
        raidLabel = profile.label,
        roleKey = roleKey,
        overall = overall,
        greenCount = greenCount,
        total = total,
        headline = headline,
        categories = categories,
        upcoming = ctx.upcoming,
        testMode = ctx.testMode,
        reqInfo = reqInfo,
    }
end

-- ---------------------------------------------------------------------------
-- Initialisierung & Ereignisse

local function StartTicker()
    if C_Timer and type(C_Timer.NewTicker) == "function" then
        C_Timer.NewTicker(K.TICK_INTERVAL, function()
            Notify("tick")
        end)
    elseif C_Timer and type(C_Timer.After) == "function" then
        local function Loop()
            Notify("tick")
            C_Timer.After(K.TICK_INTERVAL, Loop)
        end
        C_Timer.After(K.TICK_INTERVAL, Loop)
    end
end

function RC:Init()
    if S.initialized then
        return
    end
    S.initialized = true
    GetDB()

    local f = CreateFrame("Frame")
    S.evFrame = f
    for _, ev in ipairs({
        "GROUP_ROSTER_UPDATE",
        "PLAYER_ENTERING_WORLD",
        "BAG_UPDATE_DELAYED",
        "PLAYER_EQUIPMENT_CHANGED",
        "UPDATE_INVENTORY_DURABILITY",
        "BANKFRAME_CLOSED",
    }) do
        pcall(f.RegisterEvent, f, ev)
    end
    f:SetScript("OnEvent", function(_, event)
        if event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD" then
            ScheduleNotify("context")
        else
            ScheduleNotify("scan")
        end
    end)

    if ns.Keys and type(ns.Keys.RegisterOnChange) == "function" then
        ns.Keys:RegisterOnChange(function()
            ScheduleNotify("keys")
        end)
    end
    if type(ns.RegisterSyncListener) == "function" then
        ns:RegisterSyncListener(function()
            ScheduleNotify("sync")
        end)
    end

    StartTicker()
end
