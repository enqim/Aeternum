local _, ns = ...

-- Hauptmenüpunkt "Rezeptbuch".
-- Zeigt alle hinterlegten Rezepte (lua\Recipes.lua) sowie kuratierte Zusatzrezepte je Beruf.
-- Spieler markieren per Klick (oder über einen Einzel-Rezeptlink), welche Rezepte sie können.
-- Die Markierungen werden gespeichert (AeternumDB.recipeBook) und über den Addon-Kanal verteilt.
-- Fehlende einzelne Rezepte können auf eine Wunschliste gesetzt und von berechtigten Gildenrängen
-- (Gildenmeister, Offizier, Raid-Lead, Gildenbanker) freigegeben oder abgelehnt werden.
--
-- Nachrichten (Präfix wie Sync.lua, Typen werden dort über RegisterHandler zugestellt):
--   RBK|name|ts|idx|total|ids          Rezeptliste eines Spielers (IDs base36, kommagetrennt, in Teilen)
--   RBHELLO|ver|maxTs                  (GUILD) "mein neuester Stand" beim Login
--   RBHAVE|maxTs                       (WHISPER) Antwort: ich habe Neueres
--   RBSYNC|sinceTs                     (WHISPER) bitte alles seit sinceTs schicken
--   RBREQ|1                            (GUILD) falls noch gar nichts vorhanden ist
--   RBC|eintrag~eintrag...             kuratierte Zusatzrezepte (id36^code^s|i^ts36^name^von^freigeber)
--   RBW|eintrag~eintrag...             Wunschlisten-Vorschläge (id36^code^s|i^ts36^name^von)
--   RBD|eintrag~eintrag...             Lösch-/Ablehnungs-Zeitstempel (id36^c|w^ts36^von)
--   RBCHELLO|ver|maxTs|count           (GUILD) Katalog-Stand beim Login
--   RBCHAVE|maxTs|count                (WHISPER) Antwort: ich habe neueren Katalog-Stand
--   RBCSYNC|sinceTs                    (WHISPER) bitte Katalog-Änderungen seit sinceTs schicken
--   (Hinweis: das frühere unkuratierte RBM wird bewusst nicht mehr verarbeitet.)

ns.RecipeBook = ns.RecipeBook or {}
local RB = ns.RecipeBook
local C = {} -- Konstanten gebündelt (Lua-Limit: höchstens 200 Locals je Datei, Ziel unter 140)
local G = { group = "all", level = "all", qual = "all" } -- Filterbereich-Zustand & -Widgets (gebündelt wegen Lua-5.1-Local-Limit)
G.ORDER = {
    "Kopf", "Schulter", "Umhang", "Brust", "Handgelenk", "Hände", "Taille", "Beine", "Füße",
    "Finger", "Hals", "Schmuck", "Waffe", "Schild & Nebenhand", "Tasche",
    "Fläschchen", "Elixier", "Trank", "Öl", "Transmutation",
    "Sprengstoff", "Zielfernrohr", "Munition", "Gerät",
    "Rüstungsset", "Verbesserung", "Stoff", "Rute",
    "Essen & Trinken", "Verhüttung", "Sonstiges",
}
G.RANK = {}
for idx, gName in ipairs(G.ORDER) do
    G.RANK[gName] = idx
end
G.SLOT_PROFS = { blacksmithing = true, leatherworking = true, tailoring = true, enchanting = true }
G.ENCHANT_PREFIX = {
    waffe = "Waffe", ["2h-waffe"] = "Waffe", zweihandwaffe = "Waffe",
    brust = "Brust", umhang = "Umhang", armschiene = "Handgelenk", armschienen = "Handgelenk",
    handschuhe = "Hände", stiefel = "Füße", schild = "Schild & Nebenhand",
}
G.LEVEL_BUCKETS = {
    { key = "le250", label = "Bis 250", match = function(s) return s <= 250 end },
    { key = "251_275", label = "251–275", match = function(s) return s >= 251 and s <= 275 end },
    { key = "276_299", label = "276–299", match = function(s) return s >= 276 and s <= 299 end },
    { key = "300", label = "300", match = function(s) return s >= 300 end },
}
G.QUAL_ORDER = {
    { key = "1", q = 1, label = "Gewöhnlich", r = 1.00, g = 1.00, b = 1.00 },
    { key = "2", q = 2, label = "Ungewöhnlich", r = 0.12, g = 1.00, b = 0.00 },
    { key = "3", q = 3, label = "Selten", r = 0.25, g = 0.65, b = 1.00 },
    { key = "4", q = 4, label = "Episch", r = 0.78, g = 0.42, b = 1.00 },
}

C.PROTOCOL_VERSION = 1
C.CATALOG_PROTOCOL_VERSION = 1
C.MAX_MESSAGE_BYTES = 255
C.MAX_CHUNKS = 12
C.MAX_IDS = 600
C.MAX_ID_VALUE = 99999999
C.FUTURE_TS_TOLERANCE = 300
C.BROADCAST_DELAY = 5
C.REQ_COOLDOWN = 60
C.MAX_SYNC_RECORDS = 25
C.MAX_CURATED = 1000 -- Obergrenze kuratierter Zusatzrezepte
C.MAX_WISHLIST = 200 -- Obergrenze offener Wunschlisten-Einträge
C.MAX_TOMBSTONES = 500 -- Obergrenze gespeicherter Lösch-/Ablehnungs-Zeitstempel
C.MAX_CATALOG_SYNC = 120 -- Obergrenze je RBCSYNC-Antwort
C.CATALOG_SYNC_COOLDOWN = 60
local CURATOR_RANKS = {
    ["Gildenmeister"] = true,
    ["Offizier"] = true,
    ["Raid-Lead"] = true,
    ["Gildenbanker"] = true,
}

C.DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

-- ---------------------------------------------------------------------------
-- Daten

local function Now()
    return type(time) == "function" and time() or 0
end

local function Store()
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if type(AeternumDB.recipeBook) ~= "table" then
        AeternumDB.recipeBook = {}
    end
    return AeternumDB.recipeBook
end

local function OwnName()
    return ns:GetOwnName() or ""
end

local function ToBase36(n)
    if n == 0 then
        return "0"
    end
    local s = ""
    while n > 0 do
        local r = n % 36
        s = C.DIGITS:sub(r + 1, r + 1) .. s
        n = (n - r) / 36
    end
    return s
end

local function SortedIds(set)
    local list = {}
    for id, on in pairs(set) do
        if on and type(id) == "number" then
            list[#list + 1] = id
        end
    end
    table.sort(list)
    return list
end

local function MaxTimestamp()
    local maxTs = 0
    for _, rec in pairs(Store()) do
        if type(rec) == "table" then
            local ts = tonumber(rec.t) or 0
            if ts > maxTs then
                maxTs = ts
            end
        end
    end
    return maxTs
end

function RB:IsKnown(name, id)
    local rec = Store()[name]
    return type(rec) == "table" and type(rec.ids) == "table" and rec.ids[id] == true
end

function RB:IsKnownByMe(id)
    return self:IsKnown(OwnName(), id)
end

-- Liste aller Spieler (Namen), die ein Rezept können.
function RB:GetCrafters(id)
    local list = {}
    for name, rec in pairs(Store()) do
        if type(rec) == "table" and type(rec.ids) == "table" and rec.ids[id] == true then
            list[#list + 1] = name
        end
    end
    table.sort(list)
    return list
end

local PROFESSION_KEYS = { "enchanting", "blacksmithing", "leatherworking", "alchemy", "tailoring", "engineering", "cooking", "mining" }

-- Anzahl der Rezepte einer Kategorie (Beruf), die ein Spieler kann.
function RB:CountKnownIn(name, category)
    local rec = Store()[name]
    local section = type(ns.Recipes) == "table" and ns.Recipes[category] or nil
    if type(rec) ~= "table" or type(rec.ids) ~= "table" or type(section) ~= "table" then
        return 0
    end
    local n = 0
    for id in pairs(section) do
        if type(id) == "number" and rec.ids[id] then
            n = n + 1
        end
    end
    return n
end

-- Gesamtanzahl der Rezepte über alle Berufe, die ein Spieler kann (sowie der Beruf mit den meisten Rezepten).
function RB:CountKnownAll(name)
    local rec = Store()[name]
    if type(rec) ~= "table" or type(rec.ids) ~= "table" or next(rec.ids) == nil or type(ns.Recipes) ~= "table" then
        return 0, nil
    end
    local total = 0
    local bestCat, bestCount = nil, 0
    local seen = {}
    for _, key in ipairs(PROFESSION_KEYS) do
        local section = ns.Recipes[key]
        if type(section) == "table" then
            local catCount = 0
            for id in pairs(section) do
                if type(id) == "number" and rec.ids[id] then
                    catCount = catCount + 1
                    if not seen[id] then
                        seen[id] = true
                        total = total + 1
                    end
                end
            end
            if catCount > bestCount then
                bestCount = catCount
                bestCat = key
            end
        end
    end
    return total, bestCat
end

function RB:CountKnownByMe(ids)
    local own = Store()[OwnName()]
    local n = 0
    if type(own) == "table" and type(own.ids) == "table" then
        for _, id in ipairs(ids) do
            if own.ids[id] then
                n = n + 1
            end
        end
    end
    return n
end

-- Beruf-Prüfung: Markieren darf nur, wer den Beruf selbst hat (laut Berufsliste des eigenen Charakters,
-- die ns.Professions in AeternumDB.craftCache pflegt).
local function CategoryOf(id)
    if type(ns.Recipes) == "table" then
        for _, key in ipairs(PROFESSION_KEYS) do
            local section = ns.Recipes[key]
            if type(section) == "table" and section[id] then
                return key
            end
        end
    end
    return nil
end

function RB:HasProfession(key)
    local cache = type(AeternumDB) == "table" and AeternumDB.craftCache or nil
    local rec = type(cache) == "table" and cache[OwnName()] or nil
    return type(rec) == "table" and type(rec.profs) == "table" and rec.profs[key] ~= nil
end

-- Hat der eigene Charakter den Beruf? Für "all": mindestens einen der Berufe.
function RB:HasProfessionIn(key)
    if key == "all" then
        for _, k in ipairs(PROFESSION_KEYS) do
            if self:HasProfession(k) then
                return true
            end
        end
        return false
    end
    return self:HasProfession(key)
end

function RB:CanMark(id)
    local key = CategoryOf(id)
    return key ~= nil and self:HasProfession(key)
end

-- ---------------------------------------------------------------------------
-- Kuratierte Zusatzrezepte, Wunschliste & Lösch-Zeitstempel
--
-- Die fest hinterlegten Rezepte (lua\Recipes.lua) bleiben unverändert.
-- Einzelne fehlende Rezepte landen auf der gildenweit synchronisierten Wunschliste
-- (AeternumDB.recipeWishlist) und können von berechtigten Kuratoren in AeternumDB.recipeCurated
-- freigegeben oder abgelehnt werden.

local PROF_SET = {}
for _, key in ipairs(PROFESSION_KEYS) do
    PROF_SET[key] = true
end
local CAT_TO_CODE = {
    enchanting = "en",
    blacksmithing = "bs",
    leatherworking = "lw",
    alchemy = "al",
    tailoring = "tl",
    engineering = "eg",
    cooking = "ck",
    mining = "mi",
}
local CODE_TO_CAT = {}
for cat, code in pairs(CAT_TO_CODE) do
    CODE_TO_CAT[code] = cat
end
local CAT_LABELS = {
    all = "Alle Berufe",
    enchanting = "Verzauberkunst",
    blacksmithing = "Schmiedekunst",
    leatherworking = "Lederverarbeitung",
    alchemy = "Alchemie",
    tailoring = "Schneiderei",
    engineering = "Ingenieurskunst",
    cooking = "Kochkunst",
    mining = "Bergbau",
    npc = "NPC",
}
C.KIND_CODE = { spell = "s", item = "i" }
C.CODE_KIND = { s = "spell", i = "item" }

local RefreshList

local function CatalogMsg(text)
    print("|cffa8b394Aeternum|r: " .. text)
end

local function CatLabel(key)
    return CAT_LABELS[key] or tostring(key)
end

local function CuratedStore()
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if type(AeternumDB.recipeCurated) ~= "table" then
        AeternumDB.recipeCurated = {}
    end
    return AeternumDB.recipeCurated
end

local function WishlistStore()
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if type(AeternumDB.recipeWishlist) ~= "table" then
        AeternumDB.recipeWishlist = {}
    end
    return AeternumDB.recipeWishlist
end

local function TombstoneStore()
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if type(AeternumDB.recipeCatalogDeleted) ~= "table" then
        AeternumDB.recipeCatalogDeleted = {}
    end
    return AeternumDB.recipeCatalogDeleted
end

local function CleanName(name)
    if type(name) ~= "string" then
        return nil
    end
    name = name:gsub("[|~%^%c]", "")
    name = name:gsub("^%s+", "")
    name = name:gsub("%s+$", "")
    if name == "" or #name > 80 then
        return nil
    end
    return name
end

local function CleanActor(text)
    if type(text) ~= "string" then
        return nil
    end
    text = text:gsub("[|~%^%c]", "")
    text = text:gsub("^%s+", "")
    text = text:gsub("%s+$", "")
    if text == "" or #text > 48 then
        return nil
    end
    return text
end

local function IsValidTs(ts)
    if type(ts) ~= "number" or ts <= 0 or ts ~= math.floor(ts) then
        return false
    end
    local now = Now()
    if now > 0 and ts > now + C.FUTURE_TS_TOLERANCE then
        return false
    end
    return true
end

local function IsCuratorName(name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    local short = ns:ResolveGuildMemberName(name)
    local roster = ns:GetRoster(30)
    if roster and roster.loaded then
        return short ~= nil and CURATOR_RANKS[roster.rank[short]] == true
    end
    local own = OwnName()
    local stripped = ns:StripRealm(name)
    if own ~= "" and (short == own or stripped == own) then
        local guildRank = type(GetGuildInfo) == "function" and select(2, GetGuildInfo("player")) or nil
        return type(guildRank) == "string" and CURATOR_RANKS[guildRank] == true
    end
    if type(ns.RequestGuildRoster) == "function" then
        ns:RequestGuildRoster()
    end
    return false
end

local function IsOwnCurator()
    return IsCuratorName(OwnName())
end

function RB:IsOwnCurator()
    return IsOwnCurator()
end

local function IsStaticRecipe(id)
    if type(ns.NPCEnchants) == "table" and ns.NPCEnchants[id] ~= nil then
        return true
    end
    if type(ns.Recipes) == "table" then
        for _, key in ipairs(PROFESSION_KEYS) do
            local sec = ns.Recipes[key]
            if type(sec) == "table" and type(sec[id]) == "table" and not sec[id].custom then
                return true
            end
        end
    end
    return false
end

local function CountTable(t)
    local n = 0
    for _ in pairs(t) do
        n = n + 1
    end
    return n
end

local function NextCatalogTs(id)
    local cur = CuratedStore()[id]
    local wish = WishlistStore()[id]
    local tomb = TombstoneStore()[id]
    return math.max(
        Now(),
        (type(cur) == "table" and tonumber(cur.t) or 0) + 1,
        (type(wish) == "table" and tonumber(wish.t) or 0) + 1,
        (type(tomb) == "table" and tonumber(tomb.t) or 0) + 1
    )
end

local function PruneTombstones()
    local store = TombstoneStore()
    local total = CountTable(store)
    if total <= C.MAX_TOMBSTONES then
        return
    end
    local items = {}
    for id, e in pairs(store) do
        items[#items + 1] = { id = id, t = type(e) == "table" and (tonumber(e.t) or 0) or 0 }
    end
    table.sort(items, function(a, b)
        if a.t ~= b.t then
            return a.t < b.t
        end
        return tostring(a.id) < tostring(b.id)
    end)
    for i = 1, (#items - C.MAX_TOMBSTONES) do
        store[items[i].id] = nil
    end
end

local function CatalogStats()
    local maxTs, count = 0, 0
    for _, store in ipairs({ CuratedStore(), WishlistStore(), TombstoneStore() }) do
        for _, e in pairs(store) do
            if type(e) == "table" then
                count = count + 1
                local ts = tonumber(e.t) or 0
                if ts > maxTs then
                    maxTs = ts
                end
            end
        end
    end
    return maxTs, count
end

local function SetRuntimeRecipe(cat, id, name, kind, by, approvedBy)
    if type(ns.Recipes) ~= "table" then
        ns.Recipes = {}
    end
    if type(ns.Recipes[cat]) ~= "table" then
        ns.Recipes[cat] = {}
    end
    ns.Recipes[cat][id] = {
        nameDE = name,
        kind = kind,
        custom = true,
        by = by or "",
        approvedBy = approvedBy or "",
    }
end

local function RemoveRuntimeCustomRecipe(cat, id)
    local sec = type(ns.Recipes) == "table" and ns.Recipes[cat] or nil
    if type(sec) == "table" and type(sec[id]) == "table" and sec[id].custom then
        sec[id] = nil
        return true
    end
    return false
end

local function IsCuratorActorOrStored(by, storedFlag)
    if storedFlag == true then
        return true
    end
    return IsCuratorName(by)
end

-- Gespeicherte kuratierte Rezepte beim Start einhängen und Altlasten aus v1.1.2 verwerfen
local function InjectCurated()
    if type(AeternumDB) == "table" then
        AeternumDB.recipeCustom = nil
    end
    local curated = CuratedStore()
    local wishlist = WishlistStore()
    local tombs = TombstoneStore()

    for id, e in pairs(curated) do
        local tomb = tombs[id]
        local valid = type(id) == "number" and id > 0 and id <= C.MAX_ID_VALUE
            and type(e) == "table" and PROF_SET[e.cat]
            and C.CODE_KIND[C.KIND_CODE[e.kind] or ""] ~= nil
            and CleanName(e.name) ~= nil
            and IsValidTs(tonumber(e.t) or 0)
            and not IsStaticRecipe(id)
            and not (type(tomb) == "table" and tomb.scope == "c" and (tonumber(tomb.t) or 0) >= (tonumber(e.t) or 0))
        if not valid then
            curated[id] = nil
        else
            SetRuntimeRecipe(e.cat, id, e.name, e.kind, e.by, e.approvedBy)
        end
    end

    for id, e in pairs(wishlist) do
        local tomb = tombs[id]
        local deletedByTomb = type(tomb) == "table"
            and (tonumber(tomb.t) or 0) >= (tonumber(e.t) or 0)
            and (tomb.scope == "c" or tomb.by == e.by or IsCuratorActorOrStored(tomb.by, tomb.curator))
        local valid = type(id) == "number" and id > 0 and id <= C.MAX_ID_VALUE
            and type(e) == "table" and PROF_SET[e.cat]
            and C.CODE_KIND[C.KIND_CODE[e.kind] or ""] ~= nil
            and CleanName(e.name) ~= nil
            and IsValidTs(tonumber(e.t) or 0)
            and not IsStaticRecipe(id)
            and curated[id] == nil
            and not deletedByTomb
        if not valid then
            wishlist[id] = nil
        end
    end

    PruneTombstones()
end

-- ---------------------------------------------------------------------------
-- Senden

local function BuildMessages(name, rec)
    if type(rec) ~= "table" or type(rec.ids) ~= "table" or name == "" then
        return nil
    end
    local ts = math.floor(tonumber(rec.t) or 0)
    if ts <= 0 then
        return nil
    end
    local worstHeader = string.format("RBK|%s|%d|%d|%d|", name, ts, C.MAX_CHUNKS, C.MAX_CHUNKS)
    local budget = C.MAX_MESSAGE_BYTES - #worstHeader
    if budget < 20 then
        return nil
    end

    local bodies, current = {}, ""
    local count = 0
    for _, id in ipairs(SortedIds(rec.ids)) do
        if id > 0 and id <= C.MAX_ID_VALUE and count < C.MAX_IDS then
            local token = ToBase36(id)
            local piece = current == "" and token or ("," .. token)
            if #current + #piece > budget then
                bodies[#bodies + 1] = current
                current = token
            else
                current = current .. piece
            end
            count = count + 1
        end
    end
    bodies[#bodies + 1] = current -- kann leer sein (alles abgewählt)
    while #bodies > C.MAX_CHUNKS do
        bodies[#bodies] = nil
    end

    local messages = {}
    for idx, body in ipairs(bodies) do
        messages[#messages + 1] = string.format("RBK|%s|%d|%d|%d|%s", name, ts, idx, #bodies, body)
    end
    return messages
end

local function SendRecord(name, rec, channel, target)
    local messages = BuildMessages(name, rec)
    if not messages or not ns.Sync then
        return
    end
    for _, message in ipairs(messages) do
        ns.Sync:Enqueue(message, channel, target)
    end
end

local function SendCatalogChunks(prefix, pieces, channel, target)
    if not ns.Sync or type(pieces) ~= "table" or #pieces == 0 then
        return
    end
    local budget = C.MAX_MESSAGE_BYTES - (#prefix + 1)
    local current = ""
    for _, piece in ipairs(pieces) do
        if #piece <= budget then
            if current ~= "" and #current + 1 + #piece > budget then
                ns.Sync:Enqueue(prefix .. "|" .. current, channel, target)
                current = piece
            elseif current == "" then
                current = piece
            else
                current = current .. "~" .. piece
            end
        end
    end
    if current ~= "" then
        ns.Sync:Enqueue(prefix .. "|" .. current, channel, target)
    end
end

local function SendCurated(ids, channel, target)
    if type(ids) ~= "table" or #ids == 0 then
        return
    end
    local store = CuratedStore()
    local pieces = {}
    for _, id in ipairs(ids) do
        local e = store[id]
        local catCode = type(e) == "table" and CAT_TO_CODE[e.cat] or nil
        local kCode = type(e) == "table" and C.KIND_CODE[e.kind] or nil
        local ts = type(e) == "table" and math.floor(tonumber(e.t) or 0) or 0
        if catCode and kCode and ts > 0 and CleanActor(e.approvedBy) then
            pieces[#pieces + 1] = table.concat({
                ToBase36(id), catCode, kCode, ToBase36(ts), e.name, e.by or "", e.approvedBy
            }, "^")
        end
    end
    SendCatalogChunks("RBC", pieces, channel, target)
end

local function SendWishlist(ids, channel, target)
    if type(ids) ~= "table" or #ids == 0 then
        return
    end
    local store = WishlistStore()
    local pieces = {}
    for _, id in ipairs(ids) do
        local e = store[id]
        local catCode = type(e) == "table" and CAT_TO_CODE[e.cat] or nil
        local kCode = type(e) == "table" and C.KIND_CODE[e.kind] or nil
        local ts = type(e) == "table" and math.floor(tonumber(e.t) or 0) or 0
        local by = type(e) == "table" and CleanActor(e.by) or nil
        if catCode and kCode and ts > 0 and by then
            pieces[#pieces + 1] = table.concat({
                ToBase36(id), catCode, kCode, ToBase36(ts), e.name, by
            }, "^")
        end
    end
    SendCatalogChunks("RBW", pieces, channel, target)
end

local function SendDeleted(ids, channel, target)
    if type(ids) ~= "table" or #ids == 0 then
        return
    end
    local store = TombstoneStore()
    local pieces = {}
    for _, id in ipairs(ids) do
        local e = store[id]
        local scope = type(e) == "table" and (e.scope == "c" and "c" or (e.scope == "w" and "w" or nil)) or nil
        local ts = type(e) == "table" and math.floor(tonumber(e.t) or 0) or 0
        local by = type(e) == "table" and CleanActor(e.by) or nil
        if scope and ts > 0 and by then
            pieces[#pieces + 1] = table.concat({ ToBase36(id), scope, ToBase36(ts), by }, "^")
        end
    end
    SendCatalogChunks("RBD", pieces, channel, target)
end

function RB:WishlistCount()
    return CountTable(WishlistStore())
end

-- Fehlendes Einzelrezept auf die Wunschliste setzen.
function RB:SuggestWishlist(id, cat, kind, name)
    id = tonumber(id)
    name = CleanName(name)
    if not id or id ~= math.floor(id) or id < 1 or id > C.MAX_ID_VALUE or not name
        or not PROF_SET[cat] or not C.CODE_KIND[C.KIND_CODE[kind] or ""] then
        return "invalid"
    end
    if IsStaticRecipe(id) then
        return "exists", CategoryOf(id) or "npc"
    end
    local cur = CuratedStore()[id]
    if cur then
        return "exists", cur.cat
    end
    local wish = WishlistStore()[id]
    if wish then
        return "wish_exists", wish.cat
    end
    local wStore = WishlistStore()
    if CountTable(wStore) >= C.MAX_WISHLIST then
        return "full"
    end
    local own = CleanActor(OwnName())
    if not own then
        return "invalid"
    end
    wStore[id] = { cat = cat, kind = kind, name = name, by = own, t = NextCatalogTs(id) }
    SendWishlist({ id }, "GUILD")
    ns:NotifySyncUpdated()
    return "new"
end

function RB:ApproveWishlist(id)
    id = tonumber(id)
    if not id or not IsOwnCurator() then
        return false
    end
    local wStore = WishlistStore()
    local entry = wStore[id]
    if type(entry) ~= "table" or not PROF_SET[entry.cat] or not C.CODE_KIND[C.KIND_CODE[entry.kind] or ""]
        or not CleanName(entry.name) or IsStaticRecipe(id) then
        return false
    end
    local cStore = CuratedStore()
    if not cStore[id] and CountTable(cStore) >= C.MAX_CURATED then
        CatalogMsg("Das Limit für kuratierte Zusatzrezepte ist erreicht.")
        return false
    end
    local approver = CleanActor(OwnName())
    if not approver then
        return false
    end
    local ts = NextCatalogTs(id)
    cStore[id] = {
        cat = entry.cat,
        kind = entry.kind,
        name = entry.name,
        by = entry.by or "",
        approvedBy = approver,
        t = ts,
    }
    SetRuntimeRecipe(entry.cat, id, entry.name, entry.kind, entry.by, approver)
    wStore[id] = nil
    local tombs = TombstoneStore()
    if type(tombs[id]) == "table" and (tonumber(tombs[id].t) or 0) < ts then
        tombs[id] = nil
    end
    SendCurated({ id }, "GUILD")
    CatalogMsg(string.format("%s: %s wurde freigegeben und ins Rezeptbuch übernommen.", CatLabel(entry.cat), entry.name))
    ns:NotifySyncUpdated()
    return true
end

function RB:RejectWishlist(id)
    id = tonumber(id)
    if not id then
        return false
    end
    local wStore = WishlistStore()
    local entry = wStore[id]
    if type(entry) ~= "table" then
        return false
    end
    local isCurator = IsOwnCurator()
    local own = CleanActor(OwnName())
    local isOwn = own ~= nil and entry.by == own
    if not isCurator and not isOwn then
        return false
    end
    local ts = NextCatalogTs(id)
    wStore[id] = nil
    TombstoneStore()[id] = { t = ts, by = own or "", scope = "w", curator = isCurator }
    PruneTombstones()
    SendDeleted({ id }, "GUILD")
    if isCurator then
        CatalogMsg(string.format("%s: Vorschlag „%s“ wurde abgelehnt.", CatLabel(entry.cat), entry.name))
    else
        CatalogMsg(string.format("%s: Dein Vorschlag „%s“ wurde zurückgezogen.", CatLabel(entry.cat), entry.name))
    end
    ns:NotifySyncUpdated()
    return true
end

function RB:RemoveCurated(id)
    id = tonumber(id)
    if not id or not IsOwnCurator() then
        return false
    end
    local cStore = CuratedStore()
    local entry = cStore[id]
    if type(entry) ~= "table" then
        return false
    end
    local own = CleanActor(OwnName())
    if not own then
        return false
    end
    local ts = NextCatalogTs(id)
    RemoveRuntimeCustomRecipe(entry.cat, id)
    cStore[id] = nil
    WishlistStore()[id] = nil
    TombstoneStore()[id] = { t = ts, by = own, scope = "c", curator = true }
    PruneTombstones()
    SendDeleted({ id }, "GUILD")
    CatalogMsg(string.format("%s: Zusatzrezept „%s“ wurde aus dem Rezeptbuch entfernt.", CatLabel(entry.cat), entry.name))
    ns:NotifySyncUpdated()
    if RefreshList then
        RefreshList()
    end
    return true
end

local broadcastPending = false

local function BroadcastOwn()
    local own = OwnName()
    local rec = own ~= "" and Store()[own] or nil
    if type(rec) == "table" then
        SendRecord(own, rec, "GUILD")
    end
end

local function ScheduleBroadcast()
    if broadcastPending or not ns.Sync then
        return
    end
    broadcastPending = true
    ns.Sync:After(C.BROADCAST_DELAY, function()
        broadcastPending = false
        BroadcastOwn()
    end)
end

-- Eigene Markierung setzen / entfernen.
function RB:SetKnown(id, known)
    local own = OwnName()
    if own == "" or type(id) ~= "number" then
        return
    end
    if known and not self:CanMark(id) then
        return -- ohne den Beruf kann man das Rezept nie herstellen
    end
    local store = Store()
    local rec = store[own]
    if type(rec) ~= "table" then
        rec = { t = 0, ids = {} }
        store[own] = rec
    end
    if type(rec.ids) ~= "table" then
        rec.ids = {}
    end
    rec.ids[id] = known and true or nil
    rec.t = math.max(Now(), (tonumber(rec.t) or 0) + 1)
    ScheduleBroadcast()
    ns:NotifySyncUpdated()
end

-- Mehrere Markierungen auf einmal (eine Meldung an die Gilde statt vieler).
function RB:SetKnownMany(ids, known)
    local own = OwnName()
    if own == "" or type(ids) ~= "table" or #ids == 0 then
        return
    end
    local store = Store()
    local rec = store[own]
    if type(rec) ~= "table" then
        rec = { t = 0, ids = {} }
        store[own] = rec
    end
    if type(rec.ids) ~= "table" then
        rec.ids = {}
    end
    for _, id in ipairs(ids) do
        if type(id) == "number" and (not known or self:CanMark(id)) then
            rec.ids[id] = known and true or nil
        end
    end
    rec.t = math.max(Now(), (tonumber(rec.t) or 0) + 1)
    ScheduleBroadcast()
    ns:NotifySyncUpdated()
end

-- ---------------------------------------------------------------------------
-- Empfangen

local buffers = {}
local reqCooldowns = {}
local collectingHave = false
local helloSinceTs = 0
local bestHaveTs = 0
local bestHaveSender = nil

local function ParseIds(bodies)
    local set, count = {}, 0
    for _, body in pairs(bodies) do
        if type(body) == "string" then
            for token in body:gmatch("[^,]+") do
                if token:match("^[0-9a-z]+$") and #token <= 6 then
                    local id = tonumber(token, 36)
                    if id and id > 0 and id <= C.MAX_ID_VALUE and not set[id] then
                        count = count + 1
                        if count > C.MAX_IDS then
                            return set
                        end
                        set[id] = true
                    end
                end
            end
        end
    end
    return set
end

local function HandleRbk(parts, channel, shortSender)
    local rawName = parts[2]
    local ts = tonumber(parts[3])
    local idx = tonumber(parts[4])
    local total = tonumber(parts[5])
    local body = parts[6] or ""
    if type(rawName) ~= "string" or not ts or not idx or not total then
        return
    end
    ts, idx, total = math.floor(ts), math.floor(idx), math.floor(total)
    if ts <= 0 or total < 1 or total > C.MAX_CHUNKS or idx < 1 or idx > total then
        return
    end
    local now = Now()
    if now > 0 and ts > now + C.FUTURE_TS_TOLERANCE then
        return
    end

    local name = ns:ResolveGuildMemberName(rawName)
    if not name or name == OwnName() then
        return
    end
    if channel ~= "WHISPER" then
        -- Öffentliche Meldungen dürfen nur den eigenen Stand des Absenders enthalten.
        local senderName = ns:ResolveGuildMemberName(shortSender) or shortSender
        if senderName ~= name then
            return
        end
    end

    local rec = Store()[name]
    if type(rec) == "table" and (tonumber(rec.t) or 0) >= ts then
        return
    end

    local buf = buffers[name]
    if buf and buf.ts > ts then
        return
    end
    if not buf or buf.ts ~= ts or buf.total ~= total then
        buf = { ts = ts, total = total, parts = {}, got = 0 }
        buffers[name] = buf
    end
    if buf.parts[idx] == nil then
        buf.parts[idx] = body
        buf.got = buf.got + 1
    end
    if buf.got >= buf.total then
        buffers[name] = nil
        Store()[name] = { t = ts, ids = ParseIds(buf.parts) }
        ns:NotifySyncUpdated()
    end
end

local function HandleRbHello(parts, _, _, sender)
    local ver = tonumber(parts[2])
    local incoming = tonumber(parts[3])
    if ver ~= C.PROTOCOL_VERSION or not incoming or incoming < 0 then
        return
    end
    local localMax = MaxTimestamp()
    if localMax > incoming then
        ns.Sync:Enqueue(string.format("RBHAVE|%d", localMax), "WHISPER", sender)
    end
end

local function HandleRbHave(parts, channel, _, sender)
    if not collectingHave or channel ~= "WHISPER" then
        return
    end
    local peer = tonumber(parts[2])
    if peer and peer > bestHaveTs then
        bestHaveTs = peer
        bestHaveSender = sender
    end
end

local function HandleRbSync(parts, channel, _, sender)
    if channel ~= "WHISPER" then
        return
    end
    local since = tonumber(parts[2])
    if not since or since < 0 then
        return
    end
    local outgoing = {}
    for rawName, rec in pairs(Store()) do
        local name = ns:ResolveGuildMemberName(rawName)
        if name and type(rec) == "table" and (tonumber(rec.t) or 0) > since then
            outgoing[#outgoing + 1] = { name = name, rec = rec, t = tonumber(rec.t) or 0 }
        end
    end
    table.sort(outgoing, function(a, b)
        if a.t ~= b.t then
            return a.t < b.t
        end
        return a.name < b.name
    end)
    for i, item in ipairs(outgoing) do
        if i > C.MAX_SYNC_RECORDS then
            break
        end
        SendRecord(item.name, item.rec, "WHISPER", sender)
    end
end

local function HandleRbReq(_, _, shortSender, sender)
    local now = (type(GetTime) == "function" and GetTime()) or 0
    if (reqCooldowns[shortSender] or 0) > now then
        return
    end
    reqCooldowns[shortSender] = now + C.REQ_COOLDOWN
    ns.Sync:After(math.random(2, 10), function()
        local own = OwnName()
        local rec = own ~= "" and Store()[own] or nil
        if type(rec) == "table" then
            SendRecord(own, rec, "WHISPER", sender)
        end
    end)
end

local collectingCatalogHave = false
local catalogHelloTs = 0
local catalogHelloCount = 0
local bestCatalogHaveTs = 0
local bestCatalogHaveCount = 0
local bestCatalogHaveSender = nil
local catalogSyncCooldowns = {}

-- Empfang kuratierter Zusatzrezepte: nur gültig, wenn vom Kurator (Rangprüfung über Gilden-Roster)
local function HandleRbc(parts, channel, shortSender)
    local body = parts[2]
    if type(body) ~= "string" or body == "" then
        return
    end
    local sender = ns:ResolveGuildMemberName(shortSender)
    if not sender then
        return
    end
    local cStore = CuratedStore()
    local wStore = WishlistStore()
    local tombs = TombstoneStore()
    local changed = false
    local count = 0
    for entry in body:gmatch("[^~]+") do
        count = count + 1
        if count > 12 then
            break
        end
        local idToken, catCode, kindCode, tsToken, rawName, rawBy, rawApprovedBy =
            entry:match("^([0-9a-z]+)%^(%a+)%^(%a)%^([0-9a-z]+)%^([^%^]+)%^([^%^]*)%^([^%^]+)$")
        local id = idToken and #idToken <= 6 and tonumber(idToken, 36) or nil
        local cat = catCode and CODE_TO_CAT[catCode] or nil
        local kind = kindCode and C.CODE_KIND[kindCode] or nil
        local ts = tsToken and #tsToken <= 9 and tonumber(tsToken, 36) or nil
        local name = CleanName(rawName)
        local approvedBy
        if channel ~= "WHISPER" then
            approvedBy = IsCuratorName(sender) and sender or nil
        else
            local cand = ns:ResolveGuildMemberName(rawApprovedBy)
            approvedBy = (cand and IsCuratorName(cand)) and cand or nil
        end
        if id and id > 0 and id <= C.MAX_ID_VALUE and cat and kind and IsValidTs(ts) and name and approvedBy then
            local tomb = tombs[id]
            local existing = cStore[id]
            local blockedByTomb = type(tomb) == "table" and tomb.scope == "c" and (tonumber(tomb.t) or 0) >= ts
            local blockedByExisting = type(existing) == "table" and (tonumber(existing.t) or 0) >= ts
            local capBlocked = not existing and CountTable(cStore) >= C.MAX_CURATED
            if not IsStaticRecipe(id) and not blockedByTomb and not blockedByExisting and not capBlocked then
                if type(existing) == "table" and existing.cat ~= cat then
                    RemoveRuntimeCustomRecipe(existing.cat, id)
                end
                local by = CleanActor(rawBy) or ""
                cStore[id] = {
                    cat = cat,
                    kind = kind,
                    name = name,
                    by = by,
                    approvedBy = approvedBy,
                    t = ts,
                }
                SetRuntimeRecipe(cat, id, name, kind, by, approvedBy)
                wStore[id] = nil
                if type(tomb) == "table" and (tonumber(tomb.t) or 0) < ts then
                    tombs[id] = nil
                end
                changed = true
            end
        end
    end
    if changed then
        ns:NotifySyncUpdated()
    end
end

-- Empfang von Wunschlisten-Vorschlägen
local function HandleRbw(parts, channel, shortSender)
    local body = parts[2]
    if type(body) ~= "string" or body == "" then
        return
    end
    local sender = ns:ResolveGuildMemberName(shortSender)
    if not sender then
        return
    end
    local cStore = CuratedStore()
    local wStore = WishlistStore()
    local tombs = TombstoneStore()
    local changed = false
    local count = 0
    for entry in body:gmatch("[^~]+") do
        count = count + 1
        if count > 12 then
            break
        end
        local idToken, catCode, kindCode, tsToken, rawName, rawBy =
            entry:match("^([0-9a-z]+)%^(%a+)%^(%a)%^([0-9a-z]+)%^([^%^]+)%^([^%^]+)$")
        local id = idToken and #idToken <= 6 and tonumber(idToken, 36) or nil
        local cat = catCode and CODE_TO_CAT[catCode] or nil
        local kind = kindCode and C.CODE_KIND[kindCode] or nil
        local ts = tsToken and #tsToken <= 9 and tonumber(tsToken, 36) or nil
        local name = CleanName(rawName)
        local by
        if channel ~= "WHISPER" then
            by = sender
        else
            by = ns:ResolveGuildMemberName(rawBy) or CleanActor(rawBy)
        end
        if id and id > 0 and id <= C.MAX_ID_VALUE and cat and kind and IsValidTs(ts) and name and by then
            local tomb = tombs[id]
            local existing = wStore[id]
            local blockedByTomb = type(tomb) == "table"
                and (tonumber(tomb.t) or 0) >= ts
                and (tomb.scope == "c" or tomb.by == by or IsCuratorActorOrStored(tomb.by, tomb.curator))
            local blockedByExisting = type(existing) == "table" and (tonumber(existing.t) or 0) >= ts
            local capBlocked = not existing and CountTable(wStore) >= C.MAX_WISHLIST
            if not IsStaticRecipe(id) and not cStore[id] and not blockedByTomb and not blockedByExisting and not capBlocked then
                wStore[id] = { cat = cat, kind = kind, name = name, by = by, t = ts }
                changed = true
            end
        end
    end
    if changed then
        ns:NotifySyncUpdated()
    end
end

-- Empfang von Lösch-/Ablehnungs-Zeitstempeln
local function HandleRbd(parts, channel, shortSender)
    local body = parts[2]
    if type(body) ~= "string" or body == "" then
        return
    end
    local sender = ns:ResolveGuildMemberName(shortSender)
    if not sender then
        return
    end
    local cStore = CuratedStore()
    local wStore = WishlistStore()
    local tombs = TombstoneStore()
    local changed = false
    local pruned = false
    local count = 0
    for entry in body:gmatch("[^~]+") do
        count = count + 1
        if count > 12 then
            break
        end
        local idToken, scope, tsToken, rawBy =
            entry:match("^([0-9a-z]+)%^([cw])%^([0-9a-z]+)%^([^%^]+)$")
        local id = idToken and #idToken <= 6 and tonumber(idToken, 36) or nil
        local ts = tsToken and #tsToken <= 9 and tonumber(tsToken, 36) or nil
        local by
        if channel ~= "WHISPER" then
            by = sender
        else
            by = ns:ResolveGuildMemberName(rawBy)
        end
        if id and id > 0 and id <= C.MAX_ID_VALUE and scope and IsValidTs(ts) and by then
            local isCurator = IsCuratorName(by)
            local wish = wStore[id]
            local allowed = true
            if scope == "c" then
                allowed = isCurator
            elseif channel ~= "WHISPER" then
                allowed = isCurator or (type(wish) == "table" and wish.by == by)
            end
            if allowed then
                if scope == "c" then
                    local cur = cStore[id]
                    if type(cur) == "table" and (tonumber(cur.t) or 0) <= ts then
                        RemoveRuntimeCustomRecipe(cur.cat, id)
                        cStore[id] = nil
                        changed = true
                    end
                    if type(wish) == "table" and (tonumber(wish.t) or 0) <= ts then
                        wStore[id] = nil
                        changed = true
                    end
                else
                    if type(wish) == "table" and (tonumber(wish.t) or 0) <= ts and (isCurator or wish.by == by) then
                        wStore[id] = nil
                        changed = true
                    end
                end
                local prevTomb = tombs[id]
                local canOverwrite = type(prevTomb) ~= "table"
                    or (ts > (tonumber(prevTomb.t) or 0) and (isCurator or not IsCuratorActorOrStored(prevTomb.by, prevTomb.curator)))
                if canOverwrite then
                    tombs[id] = { t = ts, by = by, scope = scope, curator = isCurator }
                    pruned = true
                end
            end
        end
    end
    if pruned then
        PruneTombstones()
    end
    if changed then
        ns:NotifySyncUpdated()
    end
end

local function HandleRbcHello(parts, _, _, sender)
    local ver = tonumber(parts[2])
    local incomingTs = tonumber(parts[3])
    local incomingCount = tonumber(parts[4])
    if ver ~= C.CATALOG_PROTOCOL_VERSION or not incomingTs or incomingTs < 0 or not incomingCount or incomingCount < 0 then
        return
    end
    local localMax, localCount = CatalogStats()
    if localMax > incomingTs or localCount > incomingCount then
        ns.Sync:Enqueue(string.format("RBCHAVE|%d|%d", localMax, localCount), "WHISPER", sender)
    end
end

local function HandleRbcHave(parts, channel, _, sender)
    if not collectingCatalogHave or channel ~= "WHISPER" then
        return
    end
    local peerTs = tonumber(parts[2])
    local peerCount = tonumber(parts[3])
    if not peerTs or peerTs < 0 or not peerCount or peerCount < 0 then
        return
    end
    if peerTs > bestCatalogHaveTs or (peerTs == bestCatalogHaveTs and peerCount > bestCatalogHaveCount) then
        bestCatalogHaveTs = peerTs
        bestCatalogHaveCount = peerCount
        bestCatalogHaveSender = sender
    end
end

local function HandleRbcSync(parts, channel, shortSender, sender)
    if channel ~= "WHISPER" then
        return
    end
    local since = tonumber(parts[2])
    if not since or since < 0 then
        return
    end
    local now = (type(GetTime) == "function" and GetTime()) or 0
    if (catalogSyncCooldowns[shortSender] or 0) > now then
        return
    end
    catalogSyncCooldowns[shortSender] = now + C.CATALOG_SYNC_COOLDOWN

    local outgoing = {}
    for id, e in pairs(CuratedStore()) do
        if type(id) == "number" and type(e) == "table" and (tonumber(e.t) or 0) > since then
            outgoing[#outgoing + 1] = { kind = "c", id = id, t = tonumber(e.t) or 0 }
        end
    end
    for id, e in pairs(WishlistStore()) do
        if type(id) == "number" and type(e) == "table" and (tonumber(e.t) or 0) > since then
            outgoing[#outgoing + 1] = { kind = "w", id = id, t = tonumber(e.t) or 0 }
        end
    end
    for id, e in pairs(TombstoneStore()) do
        if type(id) == "number" and type(e) == "table" and (tonumber(e.t) or 0) > since then
            outgoing[#outgoing + 1] = { kind = "d", id = id, t = tonumber(e.t) or 0 }
        end
    end
    table.sort(outgoing, function(a, b)
        if a.t ~= b.t then
            return a.t < b.t
        end
        if a.kind ~= b.kind then
            return a.kind < b.kind
        end
        return a.id < b.id
    end)

    local curIds, wishIds, delIds = {}, {}, {}
    for i, item in ipairs(outgoing) do
        if i > C.MAX_CATALOG_SYNC then
            break
        end
        if item.kind == "c" then
            curIds[#curIds + 1] = item.id
        elseif item.kind == "w" then
            wishIds[#wishIds + 1] = item.id
        else
            delIds[#delIds + 1] = item.id
        end
    end
    SendCurated(curIds, "WHISPER", sender)
    SendWishlist(wishIds, "WHISPER", sender)
    SendDeleted(delIds, "WHISPER", sender)
end

function RB:Init()
    if self.initialized then
        return
    end
    self.initialized = true
    Store()
    InjectCurated()

    ns.Sync:RegisterHandler("RBC", HandleRbc)
    ns.Sync:RegisterHandler("RBW", HandleRbw)
    ns.Sync:RegisterHandler("RBD", HandleRbd)
    ns.Sync:RegisterHandler("RBCHELLO", HandleRbcHello)
    ns.Sync:RegisterHandler("RBCHAVE", HandleRbcHave)
    ns.Sync:RegisterHandler("RBCSYNC", HandleRbcSync)
    ns.Sync:RegisterHandler("RBK", HandleRbk)
    ns.Sync:RegisterHandler("RBHELLO", HandleRbHello)
    ns.Sync:RegisterHandler("RBHAVE", HandleRbHave)
    ns.Sync:RegisterHandler("RBSYNC", HandleRbSync)
    ns.Sync:RegisterHandler("RBREQ", HandleRbReq)

    ns.Sync:After(math.random(10, 20), function()
        BroadcastOwn()

        local localMax = MaxTimestamp()
        collectingHave = true
        helloSinceTs = localMax
        bestHaveTs = localMax
        bestHaveSender = nil
        ns.Sync:Enqueue(string.format("RBHELLO|%d|%d", C.PROTOCOL_VERSION, localMax), "GUILD")

        ns.Sync:After(2.0, function()
            collectingHave = false
            if bestHaveSender then
                ns.Sync:Enqueue(string.format("RBSYNC|%d", helloSinceTs), "WHISPER", bestHaveSender)
                bestHaveSender = nil
            elseif localMax == 0 then
                ns.Sync:Enqueue("RBREQ|1", "GUILD")
            end

            local catMax, catCount = CatalogStats()
            collectingCatalogHave = true
            catalogHelloTs = catMax
            catalogHelloCount = catCount
            bestCatalogHaveTs = catMax
            bestCatalogHaveCount = catCount
            bestCatalogHaveSender = nil
            ns.Sync:Enqueue(string.format("RBCHELLO|%d|%d|%d", C.CATALOG_PROTOCOL_VERSION, catMax, catCount), "GUILD")

            ns.Sync:After(2.0, function()
                collectingCatalogHave = false
                if bestCatalogHaveSender then
                    local since = (bestCatalogHaveTs > catalogHelloTs) and catalogHelloTs or 0
                    ns.Sync:Enqueue(string.format("RBCSYNC|%d", since), "WHISPER", bestCatalogHaveSender)
                    bestCatalogHaveSender = nil
                end
            end)
        end)
    end)
end

-- ---------------------------------------------------------------------------
-- Oberfläche

C.WHITE = "Interface\\Buttons\\WHITE8x8"
C.QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
C.ROW_H = 42

local CATEGORIES = {
    { key = "all",            label = "Alle Berufe", icon = "Interface\\Icons\\INV_Misc_Book_09" },
    { key = "enchanting",     label = "Verzauberkunst" },
    { key = "blacksmithing",  label = "Schmiedekunst" },
    { key = "leatherworking", label = "Lederverarbeitung" },
    { key = "alchemy",        label = "Alchemie" },
    { key = "tailoring",      label = "Schneiderei" },
    { key = "engineering",    label = "Ingenieurskunst" },
    { key = "cooking",        label = "Kochkunst" },
    { key = "mining",         label = "Bergbau" },
    { key = "npc",            label = "NPC", icon = "Interface\\Icons\\INV_Misc_Note_01" },
}

local pendingDeleteId = nil

if type(StaticPopupDialogs) == "table" then
    StaticPopupDialogs["AETERNUM_RECIPE_DELETE_CUSTOM"] = {
        text = "Möchtest du das Zusatzrezept „%s“ wirklich gildenweit aus dem Rezeptbuch entfernen?",
        button1 = YES or "Ja",
        button2 = CANCEL or "Abbrechen",
        OnAccept = function()
            local id = pendingDeleteId
            pendingDeleteId = nil
            if id then
                RB:RemoveCurated(id)
            end
        end,
        OnCancel = function()
            pendingDeleteId = nil
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

local rootFrame, scrollFrame, scrollChild, statusText, emptyText, searchBox, onlyMineBtn, manageBtn, wishlistBtn
local headerCheck, headerCheckMark, headerName
local shownList = {}
local manageMode = false
local wishlistMode = false
local headerAllMarked = false
local profDropdown, wishProfDropdown
local rowPool = {}
local selectedCategory = "all"
local wishProfCategory = "enchanting"
local searchQuery = ""
local onlyMine = false
local crafterFilter = nil
local headerCrafters, headerZone, headerRowFrame, headerProf
local hintLine, addBar, linkBox, wishAddBar, wishLinkBox

local function IconFor(id, kind)
    local icon
    if kind == "item" then
        if type(GetItemIcon) == "function" then
            icon = GetItemIcon(id)
        end
        if not icon and C_Item and type(C_Item.GetItemIconByID) == "function" then
            icon = C_Item.GetItemIconByID(id)
        end
    else
        if type(GetSpellTexture) == "function" then
            icon = GetSpellTexture(id)
        end
        if not icon and C_Spell and type(C_Spell.GetSpellTexture) == "function" then
            icon = C_Spell.GetSpellTexture(id)
        end
    end
    return icon or C.QUESTION
end

local function BuildLink(id, kind, name)
    name = name or tostring(id)
    if kind == "item" then
        if type(GetItemInfo) == "function" then
            local _, link = GetItemInfo(id)
            if type(link) == "string" and link ~= "" then
                return link
            end
        end
        return string.format("|cffffffff|Hitem:%d:0:0:0:0:0:0:0:0|h[%s]|h|r", id, name)
    end
    local link
    if type(GetSpellLink) == "function" then
        link = GetSpellLink(id)
    end
    if not link and C_Spell and type(C_Spell.GetSpellLink) == "function" then
        link = C_Spell.GetSpellLink(id)
    end
    if type(link) == "string" and link ~= "" then
        return link
    end
    return string.format("|cff71d5ff|Hspell:%d|h[%s]|h|r", id, name)
end

-- Qualität des Rezepts: bei Gegenständen der Gegenstand selbst, bei Verzauberungen die Formel
-- (Feld "formula"). Ohne Formel-ID ist die Qualität unbekannt (kein Raten).
local function QualityOf(entry)
    local itemId
    if entry.kind == "item" then
        itemId = entry.id
    elseif entry.formula then
        itemId = entry.formula
    end
    if not itemId then
        return nil
    end
    local quality
    if C_Item and type(C_Item.GetItemQualityByID) == "function" then
        quality = C_Item.GetItemQualityByID(itemId)
    end
    if not quality and type(GetItemInfo) == "function" then
        quality = select(3, GetItemInfo(itemId))
    end
    if not quality and type(entry.qual) == "number" then
        return entry.qual
    end
    if not quality and C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then
        C_Item.RequestLoadItemDataByID(itemId) -- Antwort kommt über GET_ITEM_INFO_RECEIVED
    end
    return quality
end

local function QualityColor(quality)
    if quality == nil then
        return nil
    end
    if type(GetItemQualityColor) == "function" then
        local r, g, b = GetItemQualityColor(quality)
        if r then
            return r, g, b
        end
    end
    local c = _G.ITEM_QUALITY_COLORS and _G.ITEM_QUALITY_COLORS[quality]
    if c then
        return c.r, c.g, c.b
    end
    return nil
end

local function MakePanel(parent)
    local panel = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    if type(panel.SetBackdrop) == "function" then
        panel:SetBackdrop({
            bgFile = C.WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        panel:SetBackdropColor(0.09, 0.11, 0.10, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(panel, 0.09, 0.11, 0.10)
        panel:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end
    return panel
end

local function StyleFlat(btn, active)
    if active then
        btn.bg:SetVertexColor(0.30, 0.34, 0.31, 1)
        btn.bottomBorder:SetHeight(3)
        btn.bottomBorder:SetVertexColor(0.66, 0.70, 0.58, 1)
        btn.label:SetTextColor(0.93, 0.94, 0.89)
    else
        btn.bg:SetVertexColor(0.14, 0.17, 0.16, 1)
        btn.bottomBorder:SetHeight(ns:PixelSize(btn.bottomBorder))
        btn.bottomBorder:SetVertexColor(0.29, 0.33, 0.31, 0.80)
        btn.label:SetTextColor(0.64, 0.67, 0.60)
    end
end

-- Aktions-Button (kein Umschalter): heller Hintergrund, kräftige Unterkante, helle Schrift
local function StyleAction(btn)
    btn.bg:SetVertexColor(0.25, 0.31, 0.26, 1)
    btn.bottomBorder:SetHeight(2)
    btn.bottomBorder:SetVertexColor(0.66, 0.70, 0.58, 1)
    btn.label:SetTextColor(0.96, 0.90, 0.60)
end

local function StyleApprove(btn)
    btn.bg:SetVertexColor(0.16, 0.30, 0.18, 1)
    btn.bottomBorder:SetHeight(2)
    btn.bottomBorder:SetVertexColor(0.42, 0.80, 0.42, 0.90)
    btn.label:SetTextColor(0.84, 0.96, 0.84)
end

local function StyleDanger(btn)
    btn.bg:SetVertexColor(0.28, 0.15, 0.15, 1)
    btn.bottomBorder:SetHeight(2)
    btn.bottomBorder:SetVertexColor(0.75, 0.38, 0.38, 0.85)
    btn.label:SetTextColor(0.95, 0.80, 0.80)
end

local function MakeFlatButton(parent, text, width, height)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(width, height or 24)
    btn:RegisterForClicks("LeftButtonUp")

    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetTexture(C.WHITE)
    btn.bg:SetAllPoints(btn)

    local function BorderLine()
        local t = btn:CreateTexture(nil, "BORDER")
        t:SetTexture(C.WHITE)
        t:SetVertexColor(0.29, 0.33, 0.31, 0.80)
        return t
    end
    local top = BorderLine()
    local px = ns:PixelSize(top)
    top:SetHeight(px)
    top:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    local left = BorderLine()
    left:SetWidth(px)
    left:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    local right = BorderLine()
    right:SetWidth(px)
    right:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    btn.bottomBorder = btn:CreateTexture(nil, "BORDER")
    btn.bottomBorder:SetTexture(C.WHITE)
    btn.bottomBorder:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    btn.bottomBorder:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(C.WHITE)
    hl:SetVertexColor(1, 1, 1, 0.08)
    hl:SetAllPoints(btn)

    btn.label = btn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    btn.label:SetPoint("CENTER", btn, "CENTER", 0, 0)
    btn.label:SetText(text)
    return btn
end

-- Namen neuer Rezepte ohne nameDE direkt vom Client auflösen (bei Gegenständen über GET_ITEM_INFO_RECEIVED nachladen).
local clientNames = {}
local nameRequested = {}
local function ClientName(id, kind)
    local cached = clientNames[id]
    if cached then
        return cached
    end
    local name
    if kind == "item" then
        if type(GetItemInfo) == "function" then
            name = GetItemInfo(id)
        end
        if not name and not nameRequested[id] then
            nameRequested[id] = true
            if C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then
                pcall(C_Item.RequestLoadItemDataByID, id) -- Antwort kommt über GET_ITEM_INFO_RECEIVED
            end
        end
    else
        if type(GetSpellInfo) == "function" then
            local ok, n = pcall(GetSpellInfo, id)
            if ok and type(n) == "string" then
                name = n
            end
        end
        if not name and C_Spell and type(C_Spell.GetSpellName) == "function" then
            local ok, n = pcall(C_Spell.GetSpellName, id)
            if ok and type(n) == "string" then
                name = n
            end
        end
    end
    if type(name) == "string" and name ~= "" then
        clientNames[id] = name
        return name
    end
    return nil
end

-- Kleinschreibung je Rezeptname cachen (beschleunigt Suche und Sortierung).
local lowerCache = {}
local function LowerName(id, name)
    local c = lowerCache[id]
    if c and c.name == name then
        return c.lower
    end
    local lower = ns:LowerUTF8(name)
    lowerCache[id] = { name = name, lower = lower }
    return lower
end

function G.GroupOf(entry, cat)
    if type(entry.group) == "string" and entry.group ~= "" then
        return entry.group
    end
    if cat == "enchanting" and type(entry.nameDE) == "string" then
        local head = entry.nameDE:match("^(.-)%s+%-%s+")
        if head then
            local mapped = G.ENCHANT_PREFIX[ns:LowerUTF8(head)]
            if mapped then
                return mapped
            end
        end
    end
    return "Sonstiges"
end

function G.AllLabel()
    return G.SLOT_PROFS[selectedCategory] and "Alle Slots" or "Alle Kategorien"
end

function G.BuildOptions()
    if selectedCategory == "npc" then
        return { { key = "all", label = "Alle Kategorien" } }
    end
    local counts = {}
    local sources = {}
    if selectedCategory == "all" then
        for _, key in ipairs(PROFESSION_KEYS) do
            sources[#sources + 1] = { key = key, section = type(ns.Recipes) == "table" and ns.Recipes[key] or nil }
        end
    else
        sources[1] = { key = selectedCategory, section = type(ns.Recipes) == "table" and ns.Recipes[selectedCategory] or nil }
    end
    for _, src in ipairs(sources) do
        if type(src.section) == "table" then
            for id, entry in pairs(src.section) do
                if type(id) == "number" and type(entry) == "table" then
                    local grp = G.GroupOf(entry, src.key)
                    counts[grp] = (counts[grp] or 0) + 1
                end
            end
        end
    end
    local keys = {}
    for grp in pairs(counts) do
        keys[#keys + 1] = grp
    end
    table.sort(keys, function(a, b)
        local ra, rb = G.RANK[a] or 999, G.RANK[b] or 999
        if ra ~= rb then
            return ra < rb
        end
        return ns:LowerUTF8(a) < ns:LowerUTF8(b)
    end)
    local opts = { { key = "all", label = G.AllLabel() } }
    for _, grp in ipairs(keys) do
        opts[#opts + 1] = { key = grp, label = string.format("%s (%d)", grp, counts[grp]) }
    end
    return opts
end

function G.Sources()
    local sources = {}
    if selectedCategory == "npc" then
        sources[1] = { key = "npc", section = ns.NPCEnchants }
    elseif selectedCategory == "all" then
        for _, key in ipairs(PROFESSION_KEYS) do
            sources[#sources + 1] = { key = key, section = type(ns.Recipes) == "table" and ns.Recipes[key] or nil }
        end
    else
        sources[1] = { key = selectedCategory, section = type(ns.Recipes) == "table" and ns.Recipes[selectedCategory] or nil }
    end
    return sources
end

function G.BuildLevelOptions()
    local opts = { { key = "all", label = "Alle Level" } }
    if selectedCategory == "npc" then
        return opts
    end
    local counts = {}
    for _, src in ipairs(G.Sources()) do
        if type(src.section) == "table" then
            for id, entry in pairs(src.section) do
                if type(id) == "number" and type(entry) == "table" and type(entry.skill) == "number" then
                    for _, b in ipairs(G.LEVEL_BUCKETS) do
                        if b.match(entry.skill) then
                            counts[b.key] = (counts[b.key] or 0) + 1
                            break
                        end
                    end
                end
            end
        end
    end
    for _, b in ipairs(G.LEVEL_BUCKETS) do
        local n = counts[b.key] or 0
        if n > 0 then
            opts[#opts + 1] = { key = b.key, label = string.format("%s (%d)", b.label, n) }
        end
    end
    return opts
end

function G.BuildQualOptions()
    local opts = { { key = "all", label = "Alle Seltenheiten" } }
    local counts = {}
    for _, src in ipairs(G.Sources()) do
        if type(src.section) == "table" then
            for id, entry in pairs(src.section) do
                if type(id) == "number" and type(entry) == "table" then
                    local q = QualityOf({ id = id, kind = entry.kind or "spell", formula = entry.formula, qual = entry.qual })
                    if q ~= nil then
                        local k = tostring(q)
                        counts[k] = (counts[k] or 0) + 1
                    end
                end
            end
        end
    end
    for _, q in ipairs(G.QUAL_ORDER) do
        local n = counts[q.key] or 0
        if n > 0 then
            opts[#opts + 1] = { key = q.key, label = string.format("%s (%d)", q.label, n), r = q.r, g = q.g, b = q.b }
        end
    end
    return opts
end

function G.MatchLevel(skill)
    if G.level == "all" then
        return true
    end
    if type(skill) ~= "number" then
        return false
    end
    for _, b in ipairs(G.LEVEL_BUCKETS) do
        if b.key == G.level then
            return b.match(skill)
        end
    end
    return true
end

function G.SetDropEnabled(dd, enabled)
    if not dd then
        return
    end
    dd:SetAlpha(enabled and 1 or 0.4)
    dd:EnableMouse(enabled and true or false)
end

function G.EnsureValid(cur, opts)
    if cur == "all" or not opts then
        return cur
    end
    for _, o in ipairs(opts) do
        if o.key == cur then
            return cur
        end
    end
    return "all"
end

function G.ResetFilters()
    if wishlistMode then
        selectedCategory = "all"
    end
    crafterFilter = nil
    onlyMine = false
    G.group = "all"
    G.level = "all"
    G.qual = "all"
    searchQuery = ""
    if searchBox then
        searchBox:SetText("")
        searchBox:ClearFocus()
    end
    if scrollFrame then
        scrollFrame:SetVerticalScroll(0)
    end
    RefreshList()
end

-- Liste der Rezepte der gewählten Kategorie (gefiltert, nach Namen sortiert).
local function BuildEntries()
    -- Quellen: gewählter Beruf, NPC oder bei "Alle Berufe" alle Berufe (ohne NPC)
    local sources = G.Sources()
    local all, filtered = {}, {}
    local q = ns:LowerUTF8((searchQuery or ""):match("^%s*(.-)%s*$") or "")
    local hasProfFilter = onlyMine and RB:HasProfessionIn(selectedCategory)
    for _, src in ipairs(sources) do
        if type(src.section) == "table" then
            for id, entry in pairs(src.section) do
                if type(id) == "number" and type(entry) == "table" then
                    local kind = entry.kind or "spell"
                    local name
                    if entry.custom then
                        name = ClientName(id, kind) or entry.nameDE or entry.nameEN or tostring(id)
                    else
                        name = entry.nameDE or ClientName(id, kind) or entry.nameEN or tostring(id)
                    end
                    local grp = G.GroupOf(entry, src.key)
                    local item = {
                        id = id,
                        cat = src.key,
                        name = name,
                        kind = kind,
                        group = grp,
                        qual = entry.qual,
                        skill = entry.skill,
                        formula = entry.formula,
                        cooldown = entry.cooldown,
                        npc = entry.npc,
                        zone = entry.zone,
                        custom = entry.custom == true,
                        by = entry.by,
                        approvedBy = entry.approvedBy,
                        lower = LowerName(id, name),
                    }
                    all[#all + 1] = item
                    local matches = (q == "") or item.lower:find(q, 1, true) ~= nil
                    if matches and G.group ~= "all" and selectedCategory ~= "npc" and grp ~= G.group then
                        matches = false
                    end
                    if matches and G.level ~= "all" and selectedCategory ~= "npc" and not G.MatchLevel(entry.skill) then
                        matches = false
                    end
                    if matches and G.qual ~= "all" then
                        local qVal = QualityOf(item)
                        if tostring(qVal or "") ~= G.qual then
                            matches = false
                        end
                    end
                    if matches and crafterFilter and not RB:IsKnown(crafterFilter, id) then
                        matches = false
                    end
                    if matches and (not hasProfFilter or RB:IsKnownByMe(id)) then
                        filtered[#filtered + 1] = item
                    end
                end
            end
        end
    end
    table.sort(filtered, function(a, b)
        if a.lower ~= b.lower then
            return a.lower < b.lower
        end
        return a.id < b.id
    end)
    return all, filtered
end

local function BuildWishlistEntries()
    local all, filtered = {}, {}
    local q = ns:LowerUTF8((searchQuery or ""):match("^%s*(.-)%s*$") or "")
    local filterByCat = PROF_SET[selectedCategory] == true
    for id, e in pairs(WishlistStore()) do
        if type(id) == "number" and type(e) == "table" and PROF_SET[e.cat] then
            local name = e.name or tostring(id)
            local by = e.by or ""
            local catName = CatLabel(e.cat)
            local item = {
                id = id,
                cat = e.cat,
                name = name,
                kind = e.kind or "spell",
                by = by,
                t = tonumber(e.t) or 0,
                lower = ns:LowerUTF8(name),
                lowerBy = ns:LowerUTF8(by),
                lowerCat = ns:LowerUTF8(catName),
            }
            all[#all + 1] = item
            local catOk = (not filterByCat) or (item.cat == selectedCategory)
            local queryOk = (q == "")
                or item.lower:find(q, 1, true) ~= nil
                or item.lowerBy:find(q, 1, true) ~= nil
                or item.lowerCat:find(q, 1, true) ~= nil
            if catOk and queryOk then
                filtered[#filtered + 1] = item
            end
        end
    end
    table.sort(filtered, function(a, b)
        if a.t ~= b.t then
            return a.t > b.t
        end
        if a.lower ~= b.lower then
            return a.lower < b.lower
        end
        return a.id < b.id
    end)
    return all, filtered
end

-- Abklingzeit (Minuten) als Text, z. B. 2820 -> "1 Tag 23 Std."
local function CooldownText(minutes)
    minutes = tonumber(minutes)
    if not minutes or minutes <= 0 then
        return nil
    end
    if minutes < 60 then
        return string.format("%d Min.", minutes)
    end
    local hours = math.floor(minutes / 60)
    local days = math.floor(hours / 24)
    local rest = hours - days * 24
    if days == 0 then
        return string.format("%d Std.", hours)
    end
    local dayText = days == 1 and "1 Tag" or string.format("%d Tage", days)
    if rest == 0 then
        return dayText
    end
    return string.format("%s %d Std.", dayText, rest)
end

local function ShowRowTooltip(row)
    local id, kind = row.entryId, row.entryKind
    if not id then
        return
    end
    GameTooltip:SetOwner(row, "ANCHOR_LEFT")
    local ok = pcall(GameTooltip.SetHyperlink, GameTooltip, (kind == "item" and "item:" or "spell:") .. tostring(id))
    if not ok or GameTooltip:NumLines() == 0 then
        GameTooltip:ClearLines()
        GameTooltip:AddLine(row.entryName or tostring(id), 1, 1, 1)
    end

    local roster = ns:GetRoster()
    local classes = roster and roster.class or {}

    if row.entryWishlist then
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine("Beruf:", CatLabel(row.entryCat), 0.72, 0.77, 0.63, 0.87, 0.89, 0.83)
        if type(row.entryBy) == "string" and row.entryBy ~= "" then
            local r, g, b = ns:GetClassColor(classes[row.entryBy], nil, 0.87, 0.89, 0.83)
            GameTooltip:AddDoubleLine("Vorgeschlagen von:", row.entryBy, 0.72, 0.77, 0.63, r, g, b)
        end
        GameTooltip:AddLine(" ")
        if IsOwnCurator() then
            GameTooltip:AddLine("Freigeben übernimmt das Rezept gildenweit ins Rezeptbuch.", 0.64, 0.67, 0.60, true)
        elseif row.entryBy == OwnName() then
            GameTooltip:AddLine("Wartet auf Freigabe. Du kannst deinen Vorschlag zurückziehen.", 0.64, 0.67, 0.60, true)
        else
            GameTooltip:AddLine("Wartet auf Freigabe durch Gildenmeister, Offizier, Raid-Lead oder Gildenbanker.", 0.64, 0.67, 0.60, true)
        end
        GameTooltip:AddLine("Shift-Klick: im Chat verlinken", 0.64, 0.67, 0.60)
        GameTooltip:Show()
        return
    end

    local crafters = RB:GetCrafters(id)
    local online = roster and roster.online or {}
    if #crafters > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(string.format("Können es (%d):", #crafters), 1, 0.82, 0)
        for i, name in ipairs(crafters) do
            if i > 15 then
                GameTooltip:AddLine(string.format("… und %d weitere", #crafters - 15), 0.64, 0.67, 0.60)
                break
            end
            local r, g, b = ns:GetClassColor(classes[name], nil, 1, 1, 1)
            if online[name] then
                GameTooltip:AddDoubleLine(name, "online", r, g, b, 0.40, 0.87, 0.40)
            else
                GameTooltip:AddLine(name, r, g, b)
            end
        end
    end
    if row.entryCooldown then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Abklingzeit: " .. row.entryCooldown, 1, 0.82, 0)
    end
    if row.entryCustom then
        GameTooltip:AddLine(" ")
        local metaLine = "Kuratiertes Zusatzrezept"
        if type(row.entryApprovedBy) == "string" and row.entryApprovedBy ~= "" then
            metaLine = metaLine .. " (freigegeben von " .. row.entryApprovedBy .. ")"
        end
        GameTooltip:AddLine(metaLine, 0.72, 0.77, 0.63)
    end
    GameTooltip:AddLine(" ")
    if manageMode then
        GameTooltip:AddLine("Klick: als gelernt markieren / entfernen", 0.64, 0.67, 0.60)
    elseif selectedCategory ~= "npc" then
        GameTooltip:AddLine("Klick: Handwerker anzeigen", 0.64, 0.67, 0.60)
    end
    GameTooltip:AddLine("Shift-Klick: im Chat verlinken", 0.64, 0.67, 0.60)
    GameTooltip:Show()
end

local function CategoryLabel(key)
    return CatLabel(key)
end

local function GetRow(index)
    local row = rowPool[index]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, scrollChild)
    row:SetHeight(C.ROW_H)
    row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -((index - 1) * C.ROW_H))
    row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", 0, -((index - 1) * C.ROW_H))
    row:RegisterForClicks("LeftButtonUp")

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture(C.WHITE)
    row.bg:SetAllPoints(row)

    local sep = row:CreateTexture(nil, "BORDER")
    sep:SetTexture(C.WHITE)
    sep:SetVertexColor(0.55, 0.60, 0.52, 0.28)
    sep:SetHeight(ns:PixelSize(sep))
    sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(C.WHITE)
    hl:SetVertexColor(0.66, 0.70, 0.58, 0.12)
    hl:SetAllPoints(row)

    row.check = row:CreateTexture(nil, "ARTWORK")
    row.check:SetSize(26, 26)
    row.check:SetPoint("LEFT", row, "LEFT", 8, 0)
    row.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Up")

    row.checkMark = row:CreateTexture(nil, "OVERLAY")
    row.checkMark:SetSize(26, 26)
    row.checkMark:SetPoint("CENTER", row.check, "CENTER", 0, 0)
    row.checkMark:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")

    row.iconBorder = row:CreateTexture(nil, "ARTWORK")
    row.iconBorder:SetTexture(C.WHITE)
    row.iconBorder:SetSize(34, 34)
    row.iconBorder:SetPoint("LEFT", row, "LEFT", 42, 0)

    row.icon = row:CreateTexture(nil, "OVERLAY")
    row.icon:SetSize(30, 30)
    row.icon:SetPoint("CENTER", row.iconBorder, "CENTER", 0, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.crafters = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.crafters:SetPoint("RIGHT", row, "RIGHT", -12, 0)
    row.crafters:SetWidth(200)
    row.crafters:SetJustifyH("RIGHT")
    row.crafters:SetWordWrap(false)

    row.zone = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.zone:SetPoint("RIGHT", row, "RIGHT", -12, 0)
    row.zone:SetWidth(150)
    row.zone:SetJustifyH("RIGHT")
    row.zone:SetWordWrap(false)

    row.prof = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.prof:SetPoint("RIGHT", row, "RIGHT", -218, 0)
    row.prof:SetWidth(140)
    row.prof:SetJustifyH("RIGHT")
    row.prof:SetWordWrap(false)
    row.prof:SetTextColor(0.87, 0.89, 0.83)
    row.prof:Hide()

    row.knownTex = row:CreateTexture(nil, "ARTWORK")
    row.knownTex:SetSize(18, 18)
    row.knownTex:SetPoint("RIGHT", row.crafters, "LEFT", -6, 0)
    row.knownTex:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")

    row.name = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 10, 0)
    row.name:SetPoint("RIGHT", row.knownTex, "LEFT", -6, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row.rejectBtn = MakeFlatButton(row, "Ablehnen", 68, 22)
    StyleDanger(row.rejectBtn)
    row.rejectBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    row.rejectBtn:Hide()
    row.rejectBtn:SetScript("OnClick", function()
        if row.entryId and RB:RejectWishlist(row.entryId) then
            RefreshList()
        end
    end)
    row.rejectBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        if IsOwnCurator() then
            GameTooltip:AddLine("Vorschlag ablehnen", 1, 0.82, 0)
            GameTooltip:AddLine("Entfernt den Vorschlag gildenweit von der Wunschliste.", 1, 1, 1, true)
        else
            GameTooltip:AddLine("Vorschlag zurückziehen", 1, 0.82, 0)
            GameTooltip:AddLine("Entfernt deinen eigenen Vorschlag wieder von der Wunschliste.", 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    row.rejectBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    row.approveBtn = MakeFlatButton(row, "Freigeben", 74, 22)
    StyleApprove(row.approveBtn)
    row.approveBtn:SetPoint("RIGHT", row, "RIGHT", -80, 0)
    row.approveBtn:Hide()
    row.approveBtn:SetScript("OnClick", function()
        if row.entryId and RB:ApproveWishlist(row.entryId) then
            RefreshList()
        end
    end)
    row.approveBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Freigeben", 1, 0.82, 0)
        GameTooltip:AddLine("Übernimmt dieses Rezept gildenweit in das kuratierte Rezeptbuch.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    row.approveBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    row.wishStatus = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.wishStatus:SetPoint("RIGHT", row, "RIGHT", -12, 0)
    row.wishStatus:SetWidth(140)
    row.wishStatus:SetJustifyH("RIGHT")
    row.wishStatus:SetTextColor(0.64, 0.67, 0.60)
    row.wishStatus:SetText("Offen")
    row.wishStatus:Hide()

    row.removeBtn = MakeFlatButton(row, "×", 20, 20)
    StyleDanger(row.removeBtn)
    row.removeBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    row.removeBtn:Hide()
    row.removeBtn:SetScript("OnClick", function()
        if not row.entryId or not IsOwnCurator() then
            return
        end
        if type(StaticPopupDialogs) == "table" and type(StaticPopup_Show) == "function" then
            pendingDeleteId = row.entryId
            StaticPopup_Show("AETERNUM_RECIPE_DELETE_CUSTOM", row.entryName or tostring(row.entryId))
        else
            RB:RemoveCurated(row.entryId)
        end
    end)
    row.removeBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Zusatzrezept entfernen", 1, 0.82, 0)
        GameTooltip:AddLine("Entfernt dieses freigegebene Zusatzrezept gildenweit aus dem Rezeptbuch.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    row.removeBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    row:SetScript("OnEnter", ShowRowTooltip)
    row:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    row:SetScript("OnClick", function(self)
        if not self.entryId then
            return
        end
        if IsShiftKeyDown() then
            if type(ChatEdit_InsertLink) == "function" then
                ChatEdit_InsertLink(BuildLink(self.entryId, self.entryKind, self.entryName))
            end
            return
        end
        if wishlistMode then
            return
        end
        if not manageMode then
            if ns.CraftersShowRecipe and selectedCategory ~= "npc" then
                GameTooltip:Hide()
                ns.CraftersShowRecipe(self.entryId, self.entryCat or selectedCategory, self.entryName)
            end
            return
        end
        if not RB:IsKnownByMe(self.entryId) and not RB:CanMark(self.entryId) then
            return
        end
        RB:SetKnown(self.entryId, not RB:IsKnownByMe(self.entryId))
        RefreshList()
        if GameTooltip:IsOwned(self) then
            ShowRowTooltip(self)
        end
    end)

    rowPool[index] = row
    return row
end

RefreshList = function()
    if not rootFrame then
        return
    end
    if profDropdown then
        profDropdown:SetValue(selectedCategory)
    end
    if wishProfDropdown then
        wishProfDropdown:SetValue(wishProfCategory)
    end

    local isCurator = IsOwnCurator()
    local own = OwnName()
    local hasProf = RB:HasProfessionIn(selectedCategory)
    local wishCount = RB:WishlistCount()

    if wishlistBtn then
        wishlistBtn.label:SetText(wishCount > 0 and string.format("Wunschliste (%d)", wishCount) or "Wunschliste")
        StyleFlat(wishlistBtn, wishlistMode)
        if not wishlistMode and wishCount > 0 then
            wishlistBtn.label:SetTextColor(0.96, 0.90, 0.60)
            wishlistBtn.bottomBorder:SetVertexColor(0.66, 0.70, 0.58, 1)
        end
    end

    if wishlistMode then
        manageMode = false
        StyleFlat(onlyMineBtn, false)
        onlyMineBtn:SetAlpha(0.4)
        manageBtn:SetAlpha(hasProf and 1 or 0.4)
        StyleFlat(manageBtn, false)

        local wishFilterActive = PROF_SET[selectedCategory] == true or (searchQuery or "") ~= ""
        if G.resetBtn then
            G.resetBtn:SetActive(wishFilterActive)
        end
        G.SetDropEnabled(G.dropdown, false)
        G.SetDropEnabled(G.levelDropdown, false)
        G.SetDropEnabled(G.qualDropdown, false)

        if wishAddBar then
            wishAddBar:Show()
        end
        if addBar then
            addBar:Hide()
        end
        if hintLine then
            hintLine:Hide()
        end

        headerCheck:Hide()
        headerCheckMark:Hide()
        headerName:ClearAllPoints()
        headerName:SetPoint("LEFT", headerRowFrame, "LEFT", 10, 0)
        headerName:SetText("Vorgeschlagenes Rezept")

        headerProf:ClearAllPoints()
        headerProf:SetPoint("RIGHT", headerRowFrame, "RIGHT", -294, 0)
        headerProf:SetWidth(116)
        headerProf:SetJustifyH("RIGHT")
        headerProf:Show()

        headerCrafters:ClearAllPoints()
        headerCrafters:SetPoint("RIGHT", headerRowFrame, "RIGHT", -162, 0)
        headerCrafters:SetWidth(124)
        headerCrafters:SetJustifyH("RIGHT")
        headerCrafters:SetWordWrap(false)
        headerCrafters:SetText("Vorgeschlagen von")

        headerZone:ClearAllPoints()
        headerZone:SetPoint("RIGHT", headerRowFrame, "RIGHT", -12, 0)
        headerZone:SetWidth(140)
        headerZone:SetJustifyH("RIGHT")
        headerZone:SetText(isCurator and "Aktion" or "Status")
        headerZone:Show()

        local all, list = BuildWishlistEntries()
        shownList = list
        local statusLine
        if wishFilterActive then
            statusLine = string.format("Wunschliste: %d von %d Vorschlägen", #list, #all)
        elseif #all == 1 then
            statusLine = "Wunschliste: 1 offener Vorschlag"
        else
            statusLine = string.format("Wunschliste: %d offene Vorschläge", #all)
        end
        ns.UI:SetHeaderStats("recipebook", statusLine)

        local roster = ns:GetRoster()
        local classes = roster and roster.class or {}

        for _, row in ipairs(rowPool) do
            row:Hide()
        end
        for index, item in ipairs(list) do
            local row = GetRow(index)
            row.entryId, row.entryKind, row.entryName, row.entryCat = item.id, item.kind, item.name, item.cat
            row.entryCooldown, row.entryCustom, row.entryBy, row.entryApprovedBy = nil, false, item.by, nil
            row.entryWishlist = true

            row.icon:SetTexture(IconFor(item.id, item.kind))
            row.name:SetText(item.name)
            row.name:SetTextColor(0.93, 0.94, 0.89)
            row.iconBorder:SetVertexColor(0.66, 0.70, 0.58, 0.90)

            row.check:Hide()
            row.checkMark:Hide()
            row.knownTex:Hide()
            row.zone:Hide()
            row.removeBtn:Hide()
            row.bg:SetVertexColor(0.30, 0.55, 0.30, 0)
            row.iconBorder:ClearAllPoints()
            row.iconBorder:SetPoint("LEFT", row, "LEFT", 10, 0)

            row.prof:ClearAllPoints()
            row.prof:SetPoint("RIGHT", row, "RIGHT", -294, 0)
            row.prof:SetWidth(116)
            row.prof:SetText(CategoryLabel(item.cat))
            row.prof:Show()

            row.crafters:ClearAllPoints()
            row.crafters:SetPoint("RIGHT", row, "RIGHT", -162, 0)
            row.crafters:SetWidth(124)
            if item.by ~= "" then
                local cr, cg, cb = ns:GetClassColor(classes[item.by], nil, 0.87, 0.89, 0.83)
                row.crafters:SetText(item.by)
                row.crafters:SetTextColor(cr, cg, cb)
            else
                row.crafters:SetText("?")
                row.crafters:SetTextColor(0.50, 0.52, 0.48)
            end

            row.name:ClearAllPoints()
            row.name:SetPoint("LEFT", row.icon, "RIGHT", 10, 0)
            row.name:SetPoint("RIGHT", row.prof, "LEFT", -8, 0)

            if isCurator then
                row.approveBtn:Show()
                row.rejectBtn.label:SetText("Ablehnen")
                row.rejectBtn:SetWidth(68)
                row.rejectBtn:Show()
                row.wishStatus:Hide()
            elseif own ~= "" and item.by == own then
                row.approveBtn:Hide()
                row.rejectBtn.label:SetText("Zurückziehen")
                row.rejectBtn:SetWidth(96)
                row.rejectBtn:Show()
                row.wishStatus:Hide()
            else
                row.approveBtn:Hide()
                row.rejectBtn:Hide()
                row.wishStatus:SetText("Offen")
                row.wishStatus:Show()
            end

            row:Show()
        end
        scrollChild:SetHeight(math.max(1, #list * C.ROW_H))

        if #list == 0 then
            if #all == 0 then
                emptyText:SetText("Die Wunschliste ist leer. Fehlende Rezepte können oben per Rezeptlink vorgeschlagen werden.")
            else
                emptyText:SetText("Keine Treffer.")
            end
            emptyText:Show()
        else
            emptyText:Hide()
        end
        return
    end

    local hasProfForFilter = hasProf
    StyleFlat(onlyMineBtn, onlyMine and hasProfForFilter)
    onlyMineBtn:SetAlpha(hasProfForFilter and 1 or 0.4)
    local isNpc = selectedCategory == "npc"
    local isAll = selectedCategory == "all"
    local groupOpts = (not isNpc) and G.BuildOptions() or nil
    local levelOpts = (not isNpc) and G.BuildLevelOptions() or nil
    local qualOpts = G.BuildQualOptions()
    local showGroup = groupOpts ~= nil and #groupOpts > 2
    local showLevel = levelOpts ~= nil and #levelOpts > 2
    local showQual = #qualOpts > 2
    G.group = showGroup and G.EnsureValid(G.group, groupOpts) or "all"
    G.level = showLevel and G.EnsureValid(G.level, levelOpts) or "all"
    G.qual = showQual and G.EnsureValid(G.qual, qualOpts) or "all"
    G.SetDropEnabled(G.dropdown, showGroup)
    G.SetDropEnabled(G.levelDropdown, showLevel)
    G.SetDropEnabled(G.qualDropdown, showQual)
    if G.dropdown then
        G.dropdown:SetValue(G.group)
    end
    if G.levelDropdown then
        G.levelDropdown:SetValue(G.level)
    end
    if G.qualDropdown then
        G.qualDropdown:SetValue(G.qual)
    end
    local filterActive = crafterFilter ~= nil or (onlyMine and hasProfForFilter) or (searchQuery or "") ~= ""
        or G.group ~= "all" or G.level ~= "all" or G.qual ~= "all"
    if G.resetBtn then
        G.resetBtn:SetActive(filterActive)
    end
    headerProf:ClearAllPoints()
    headerProf:SetPoint("RIGHT", headerRowFrame, "RIGHT", -218, 0)
    headerProf:SetWidth(140)
    headerProf:SetJustifyH("RIGHT")
    headerProf:SetShown(isAll)

    headerCrafters:ClearAllPoints()
    headerCrafters:SetPoint("RIGHT", headerRowFrame, "RIGHT", isNpc and -172 or -12, 0)
    headerCrafters:SetWidth(isNpc and 250 or 200)
    headerCrafters:SetJustifyH("RIGHT")
    headerCrafters:SetWordWrap(false)
    headerCrafters:SetText(isNpc and "NPC" or "Handwerker")

    headerZone:ClearAllPoints()
    headerZone:SetPoint("RIGHT", headerRowFrame, "RIGHT", -12, 0)
    headerZone:SetWidth(150)
    headerZone:SetJustifyH("RIGHT")
    headerZone:SetText("Ort")
    headerZone:SetShown(isNpc)

    local all, list = BuildEntries()
    shownList = list
    local markableCount = 0
    local allMarked = true
    for _, item in ipairs(list) do
        -- nur Rezepte zählen, die man markieren kann (bei "Alle Berufe" fehlen evtl. Berufe)
        if RB:CanMark(item.id) then
            markableCount = markableCount + 1
            if not RB:IsKnownByMe(item.id) then
                allMarked = false
                break
            end
        end
    end
    allMarked = markableCount > 0 and allMarked
    if not hasProf then
        manageMode = false
    end
    manageBtn:SetAlpha(hasProf and 1 or 0.4)
    StyleFlat(manageBtn, manageMode)
    -- Im Verwalten-Modus: Rezepte hinzufügen (Import / Wunsch-Link) statt der Hinweiszeile
    local showAdd = manageMode and hasProf
    if wishAddBar then
        wishAddBar:Hide()
    end
    if addBar then
        addBar:SetShown(showAdd and true or false)
    end
    if hintLine then
        hintLine:SetShown(not showAdd)
    end
    headerAllMarked = allMarked
    headerCheck:SetShown(manageMode)
    headerCheckMark:SetShown(manageMode and allMarked)
    headerName:ClearAllPoints()
    headerName:SetPoint("LEFT", headerRowFrame, "LEFT", manageMode and 44 or 10, 0)
    headerName:SetText("Rezept")
    local ids = {}
    for _, item in ipairs(all) do
        ids[#ids + 1] = item.id
    end
    local mine = RB:CountKnownByMe(ids)

    local label = CategoryLabel(selectedCategory)
    local statusLine
    if filterActive then
        statusLine = string.format("%s: %d von %d Rezepten", label, #list, #all)
    else
        statusLine = string.format("%s: %d Rezepte", label, #all)
    end
    if hasProf then
        statusLine = statusLine .. string.format(" · Du kannst: %d", mine)
    end
    if crafterFilter then
        local roster0 = ns:GetRoster()
        local cls = roster0 and roster0.class and roster0.class[crafterFilter] or nil
        local cr, cg, cb = ns:GetClassColor(cls, nil, 1, 1, 1)
        statusLine = string.format("Handwerker: |cff%02x%02x%02x%s|r  |  %s", math.floor(cr * 255 + 0.5),
            math.floor(cg * 255 + 0.5), math.floor(cb * 255 + 0.5), crafterFilter, statusLine)
    end
    ns.UI:SetHeaderStats("recipebook", statusLine)

    local roster = ns:GetRoster()
    local online = roster and roster.online or {}

    for _, row in ipairs(rowPool) do
        row:Hide()
    end
    for index, item in ipairs(list) do
        local row = GetRow(index)
        local known = RB:IsKnownByMe(item.id)
        row.entryId, row.entryKind, row.entryName, row.entryCat = item.id, item.kind, item.name, item.cat
        row.entryCooldown = CooldownText(item.cooldown)
        row.entryCustom = item.custom == true
        row.entryBy = item.by
        row.entryApprovedBy = item.approvedBy
        row.entryWishlist = false

        row.approveBtn:Hide()
        row.rejectBtn:Hide()
        row.wishStatus:Hide()

        row.icon:SetTexture(IconFor(item.id, item.kind))
        if row.entryCooldown then
            row.name:SetText(item.name .. " |cff9aa28e(" .. row.entryCooldown .. ")|r")
        else
            row.name:SetText(item.name)
        end
        local qr, qg, qb = QualityColor(QualityOf(item))
        if qr then
            row.name:SetTextColor(qr, qg, qb)
            row.iconBorder:SetVertexColor(qr, qg, qb, 1)
        else
            row.name:SetTextColor(0.87, 0.89, 0.83)
            row.iconBorder:SetVertexColor(0.29, 0.33, 0.31, 1)
        end
        local canMark = RB:CanMark(item.id)
        row.check:SetShown(manageMode)
        row.check:SetAlpha(canMark and 1 or 0.25)
        row.checkMark:SetShown(manageMode and known)
        row.knownTex:SetShown(known and not manageMode)
        row.iconBorder:ClearAllPoints()
        row.iconBorder:SetPoint("LEFT", row, "LEFT", manageMode and 42 or 10, 0)
        row.bg:SetVertexColor(0.30, 0.55, 0.30, known and 0.12 or 0)

        local showRemove = (not isNpc) and row.entryCustom and isCurator
        row.removeBtn:SetShown(showRemove)

        local crafters = RB:GetCrafters(item.id)
        local onlineCount = 0
        for _, name in ipairs(crafters) do
            if online[name] then
                onlineCount = onlineCount + 1
            end
        end
        local crafterRight = isNpc and -172 or (showRemove and -34 or -12)
        row.crafters:ClearAllPoints()
        row.crafters:SetPoint("RIGHT", row, "RIGHT", crafterRight, 0)
        row.crafters:SetWidth(isNpc and 250 or 200)
        row.zone:SetShown(isNpc)

        row.prof:ClearAllPoints()
        row.prof:SetPoint("RIGHT", row, "RIGHT", showRemove and -240 or -218, 0)
        row.prof:SetWidth(showRemove and 130 or 140)
        row.prof:SetShown(isAll)

        row.knownTex:ClearAllPoints()
        row.knownTex:SetPoint("RIGHT", isAll and row.prof or row.crafters, "LEFT", -6, 0)

        row.name:ClearAllPoints()
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 10, 0)
        row.name:SetPoint("RIGHT", row.knownTex, "LEFT", -6, 0)

        if isAll then
            row.prof:SetText(CategoryLabel(item.cat))
        end
        if isNpc then
            if type(item.zone) == "string" and item.zone ~= "" then
                row.zone:SetText(item.zone)
                row.zone:SetTextColor(0.87, 0.89, 0.83)
            else
                row.zone:SetText("?")
                row.zone:SetTextColor(0.50, 0.52, 0.48)
            end
            if type(item.npc) == "string" and item.npc ~= "" then
                row.crafters:SetText(item.npc)
                row.crafters:SetTextColor(0.87, 0.89, 0.83)
            else
                row.crafters:SetText("?")
                row.crafters:SetTextColor(0.50, 0.52, 0.48)
            end
        elseif #crafters == 0 then
            row.crafters:SetText("Keine Handwerker vorhanden")
            row.crafters:SetTextColor(0.50, 0.52, 0.48)
        else
            row.crafters:SetText(string.format("%d Handwerker · %d online", #crafters, onlineCount))
            row.crafters:SetTextColor(onlineCount > 0 and 0.45 or 0.75, onlineCount > 0 and 0.90 or 0.78, onlineCount > 0 and 0.45 or 0.70)
        end
        row:Show()
    end
    scrollChild:SetHeight(math.max(1, #list * C.ROW_H))

    if #list == 0 then
        if #all == 0 then
            emptyText:SetText("Für diesen Beruf sind noch keine Rezepte hinterlegt.")
        else
            emptyText:SetText("Keine Treffer.")
        end
        emptyText:Show()
    else
        emptyText:Hide()
    end
end

-- ---------------------------------------------------------------------------
-- Einzelrezepte per Rezeptlink vorschlagen / aktivieren

local Msg = CatalogMsg
local ProfLabel = CatLabel

-- Rezeptlink -> id, Art ("spell"/"item"), Name; nil wenn es kein Rezept-/Gegenstandslink ist
local function ParseRecipeLink(link)
    if type(link) ~= "string" then
        return nil
    end
    local linkType, idText = link:match("|H(%a+):(%d+)")
    local id = tonumber(idText)
    local name = link:match("|h%[(.-)%]|h")
    if not id or id < 1 then
        return nil
    end
    if linkType == "item" then
        return id, "item", name
    elseif linkType == "enchant" or linkType == "spell" then
        return id, "spell", name
    end
    return nil
end

local function SpellName(id, fallback)
    return ClientName(id, "spell") or fallback
end

local function WarnTooMany()
    local own = Store()[OwnName()]
    if type(own) == "table" and type(own.ids) == "table" and #SortedIds(own.ids) > C.MAX_IDS then
        Msg(string.format("Du hast mehr als %d Rezepte markiert. Die Gilde sieht nur die ersten %d.", C.MAX_IDS, C.MAX_IDS))
    end
end

-- Nach Hinzufügen per Rezeptlink: nur meine Rezepte des betroffenen Berufs anzeigen
local function ShowMineOf(key)
    wishlistMode = false
    selectedCategory = key
    G.group = "all"
    G.level = "all"
    G.qual = "all"
    onlyMine = true
    crafterFilter = nil
    searchQuery = ""
    if searchBox then
        searchBox:SetText("")
        searchBox:ClearFocus()
    end
    if scrollFrame then
        scrollFrame:SetVerticalScroll(0)
    end
end

local function AddFromLink(text)
    local id, kind, linkName = ParseRecipeLink(text)
    if not id then
        Msg("Kein Rezeptlink erkannt. Klicke mit Shift auf ein Rezept (Berufefenster oder Chat), während das Feld aktiv ist.")
        return false
    end
    local cat = selectedCategory
    if not PROF_SET[cat] then
        Msg("Wähle oben zuerst den Beruf des Rezepts im Dropdown aus.")
        return false
    end
    if not RB:HasProfession(cat) then
        Msg("Du hast den Beruf " .. ProfLabel(cat) .. " nicht.")
        return false
    end
    local name = kind == "spell" and SpellName(id, linkName) or linkName
    local displayName = name or tostring(id)
    local have = CategoryOf(id)
    if have == cat then
        RB:SetKnown(id, true)
        Msg(string.format("%s: %s steht bereits im Rezeptbuch und wurde für dich aktiviert.", ProfLabel(cat), displayName))
        WarnTooMany()
        ShowMineOf(cat)
        RefreshList()
        return true
    elseif have ~= nil or IsStaticRecipe(id) then
        local conflictCat = have or (type(ns.NPCEnchants) == "table" and ns.NPCEnchants[id] and "npc") or "unbekannt"
        Msg("Dieses Rezept gehört bereits zu einem anderen Bereich (" .. ProfLabel(conflictCat) .. ").")
        return false
    end

    local status, wishCat = RB:SuggestWishlist(id, cat, kind, displayName)
    if status == "new" then
        local extra = IsOwnCurator() and " Öffne „Wunschliste“ zum Freigeben." or " Ein Kurator kann es jetzt freigeben."
        Msg(string.format("%s: „%s“ wurde auf die Wunschliste gesetzt.%s", ProfLabel(cat), displayName, extra))
        RefreshList()
        return true
    elseif status == "wish_exists" then
        Msg(string.format("%s steht bereits auf der Wunschliste (%s).", displayName, ProfLabel(wishCat)))
        return false
    elseif status == "full" then
        Msg("Die Wunschliste ist voll.")
        return false
    end
    Msg("Das Rezept konnte nicht auf die Wunschliste gesetzt werden.")
    return false
end

local function SubmitWishlistLink(text)
    local id, kind, linkName = ParseRecipeLink(text)
    if not id then
        Msg("Kein Rezeptlink erkannt. Klicke mit Shift auf ein Rezept (Berufefenster oder Chat), während das Feld aktiv ist.")
        return false
    end
    local cat = wishProfCategory
    if not PROF_SET[cat] then
        Msg("Wähle links zuerst den Beruf für das Rezept aus.")
        return false
    end
    local name = kind == "spell" and SpellName(id, linkName) or linkName
    local displayName = name or tostring(id)
    local status, resCat = RB:SuggestWishlist(id, cat, kind, displayName)
    if status == "new" then
        local extra = IsOwnCurator() and " Du kannst es direkt in der Liste freigeben." or " Ein Kurator kann es jetzt freigeben."
        Msg(string.format("%s: „%s“ wurde auf die Wunschliste gesetzt.%s", ProfLabel(cat), displayName, extra))
        RefreshList()
        return true
    elseif status == "exists" then
        Msg(string.format("%s steht bereits im Rezeptbuch (%s).", displayName, ProfLabel(resCat)))
        return false
    elseif status == "wish_exists" then
        Msg(string.format("%s steht bereits auf der Wunschliste (%s).", displayName, ProfLabel(resCat)))
        return false
    elseif status == "full" then
        Msg("Die Wunschliste ist voll.")
        return false
    end
    Msg("Das Rezept konnte nicht vorgeschlagen werden.")
    return false
end

-- Shift+Klick auf Rezepte fügt den Link ins aktive Linkfeld ein
-- ---------------------------------------------------------------------------
-- Berufefenster abgleichen
--
-- Liest die Rezepte des gerade geöffneten eigenen Berufefensters (Handwerk bzw. Verzauberkunst) und
-- aktiviert nur die, die mit einem fest hinterlegten Rezept (lua\Recipes.lua) übereinstimmen.
-- Es wird nichts neu angelegt und nichts auf die Wunschliste gesetzt. Zugeordnet wird ausschließlich
-- über die ID des Rezeptlinks (Spell-ID) bzw. bei Gegenstands-Rezepten über die ID des hergestellten Gegenstands.

function C.LinkId(link, wanted)
    if type(link) ~= "string" then
        return nil
    end
    local linkType, idText = link:match("|H(%a+):(%d+)")
    local id = tonumber(idText)
    if not id or id < 1 then
        return nil
    end
    if wanted == "spell" and (linkType == "enchant" or linkType == "spell") then
        return id
    end
    if wanted == "item" and linkType == "item" then
        return id
    end
    return nil
end

function C.WindowShown(frame)
    return type(frame) == "table" and type(frame.IsShown) == "function" and frame:IsShown() and true or false
end

C.OTHER_WINDOW = "Das Fenster zeigt die Berufe eines anderen Spielers. Öffne dein eigenes Berufefenster."
C.NOT_READABLE = "Das Berufefenster lässt sich in diesem Client nicht auslesen."

-- Liefert eine Liste { Rezeptlink, Gegenstandslink } je Rezept des offenen Fensters, oder nil und einen Grund
function C.ReadProfessionWindow()
    local list = {}
    if C.WindowShown(TradeSkillFrame) and type(GetNumTradeSkills) == "function" then
        if type(IsTradeSkillLinked) == "function" and IsTradeSkillLinked() then
            return nil, C.OTHER_WINDOW
        end
        if type(C_TradeSkillUI) == "table" and type(C_TradeSkillUI.IsTradeSkillGuild) == "function" and C_TradeSkillUI.IsTradeSkillGuild() then
            return nil, C.OTHER_WINDOW
        end
        if type(GetTradeSkillRecipeLink) ~= "function" then
            return nil, C.NOT_READABLE
        end
        -- eingeklappte Kategorien kurz aufklappen, danach wieder einklappen
        local collapsed = {}
        for i = 1, GetNumTradeSkills() do
            local name, kind, _, isExpanded = GetTradeSkillInfo(i)
            if kind == "header" and not isExpanded then
                collapsed[name] = true
            end
        end
        if next(collapsed) and type(ExpandTradeSkillSubClass) == "function" then
            pcall(ExpandTradeSkillSubClass, 0)
        end
        for i = 1, GetNumTradeSkills() do
            local _, kind = GetTradeSkillInfo(i)
            if kind ~= "header" then
                local itemLink = type(GetTradeSkillItemLink) == "function" and GetTradeSkillItemLink(i) or nil
                list[#list + 1] = { GetTradeSkillRecipeLink(i), itemLink }
            end
        end
        if next(collapsed) and type(CollapseTradeSkillSubClass) == "function" then
            for i = GetNumTradeSkills(), 1, -1 do
                local name, kind = GetTradeSkillInfo(i)
                if kind == "header" and collapsed[name] then
                    pcall(CollapseTradeSkillSubClass, i)
                end
            end
        end
        return list
    end
    if C.WindowShown(CraftFrame) and type(GetNumCrafts) == "function" then
        if type(GetCraftItemLink) ~= "function" then
            return nil, C.NOT_READABLE
        end
        local collapsed = {}
        for i = 1, GetNumCrafts() do
            local name, _, kind, _, isExpanded = GetCraftInfo(i)
            if kind == "header" and not isExpanded then
                collapsed[name] = true
            end
        end
        if next(collapsed) and type(ExpandCraftSkillLine) == "function" then
            pcall(ExpandCraftSkillLine, 0)
        end
        for i = 1, GetNumCrafts() do
            local _, _, kind = GetCraftInfo(i)
            if kind ~= "header" then
                list[#list + 1] = { GetCraftItemLink(i), nil }
            end
        end
        if next(collapsed) and type(CollapseCraftSkillLine) == "function" then
            for i = GetNumCrafts(), 1, -1 do
                local name, _, kind = GetCraftInfo(i)
                if kind == "header" and collapsed[name] then
                    pcall(CollapseCraftSkillLine, i)
                end
            end
        end
        return list
    end
    return nil, "Öffne zuerst dein Berufefenster (Beruf anklicken), dann nochmal abgleichen."
end

function RB:SyncFromWindow()
    local entries, reason = C.ReadProfessionWindow()
    if not entries then
        Msg(reason)
        return false
    end
    if #entries == 0 then
        Msg("Im Berufefenster sind keine Rezepte zu sehen (Filter oder Suche aktiv?).")
        return false
    end
    local ids, seen = {}, {}
    local firstCat, mixed
    for _, e in ipairs(entries) do
        local spellId = C.LinkId(e[1], "spell")
        local itemId = C.LinkId(e[2], "item")
        local hit, cat
        local c1 = spellId and CategoryOf(spellId)
        if c1 and ns.Recipes[c1][spellId].kind == "spell" then
            hit, cat = spellId, c1
        elseif itemId then
            local c2 = CategoryOf(itemId)
            if c2 and ns.Recipes[c2][itemId].kind == "item" then
                hit, cat = itemId, c2
            end
        end
        if hit and not seen[hit] then
            seen[hit] = true
            ids[#ids + 1] = hit
            if firstCat and firstCat ~= cat then
                mixed = true
            end
            firstCat = firstCat or cat
        end
    end
    if #ids == 0 then
        Msg("Keines der Rezepte im Berufefenster steht im Rezeptbuch.")
        return false
    end
    local fresh = 0
    for _, id in ipairs(ids) do
        if RB:CanMark(id) and not RB:IsKnownByMe(id) then
            fresh = fresh + 1
        end
    end
    RB:SetKnownMany(ids, true)
    Msg(string.format("Berufefenster abgeglichen: %d von %d Rezepten stehen im Rezeptbuch, %d neu für dich aktiviert.", #ids, #entries, fresh))
    if #entries > #ids then
        Msg("Rezepte, die nicht im Rezeptbuch stehen, wurden nicht übernommen (einzeln über den Rezeptlink vorschlagen). Durch Filter oder Suche im Berufefenster ausgeblendete Rezepte werden nicht erkannt.")
    end
    WarnTooMany()
    if firstCat and not mixed then
        ShowMineOf(firstCat)
    end
    RefreshList()
    return true
end

local function InstallLinkHook()
    if type(hooksecurefunc) ~= "function" then
        return
    end
    local function Insert(text)
        if type(text) ~= "string" then
            return
        end
        for _, box in ipairs({ linkBox, wishLinkBox }) do
            if box and box:HasFocus() then
                if not (box:GetText() or ""):find(text, 1, true) then
                    box:Insert(text)
                end
                break
            end
        end
    end
    if type(ChatEdit_InsertLink) == "function" then
        pcall(hooksecurefunc, "ChatEdit_InsertLink", Insert)
    end
    if type(ChatFrameUtil) == "table" and type(ChatFrameUtil.InsertLink) == "function" then
        pcall(hooksecurefunc, ChatFrameUtil, "InsertLink", Insert)
    end
end

local function Build(parent)
    rootFrame = parent

    -- Handwerker-Filter gilt nur für den aktuellen Besuch: beim Verlassen des Rezeptbuchs entfernen.
    parent:HookScript("OnHide", function()
        crafterFilter = nil
        manageMode = false -- Verwalten wird beim Verlassen des Rezeptbuchs geschlossen
        wishlistMode = false
        if linkBox then
            linkBox:SetText("")
            linkBox:ClearFocus()
        end
        if wishLinkBox then
            wishLinkBox:SetText("")
            wishLinkBox:ClearFocus()
        end
    end)

    -- Filterbereich (links) und Aktionsbereich (rechts) klar getrennt
    G.filterBox = MakePanel(parent)
    G.filterBox:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    G.filterBox:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -182, 0)
    G.filterBox:SetHeight(64)

    -- Zeile 1 im Filterbereich: Suche, Beruf, Meine Rezepte, Filter zurücksetzen
    local searchLabel = G.filterBox:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    searchLabel:SetPoint("TOPLEFT", G.filterBox, "TOPLEFT", 10, -12)
    searchLabel:SetText("Suche:")
    searchLabel:SetTextColor(0.87, 0.89, 0.83)

    searchBox = CreateFrame("EditBox", "AeternumRecipeBookSearchBox", G.filterBox, "InputBoxTemplate")
    searchBox:SetSize(130, 24)
    searchBox:SetPoint("LEFT", searchLabel, "RIGHT", 6, 0)
    searchBox:SetAutoFocus(false)
    searchBox:SetMaxLetters(50)
    searchBox:SetScript("OnTextChanged", function(self)
        searchQuery = self:GetText() or ""
        RefreshList()
    end)
    searchBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)

    local searchClearBtn = ns.UI:AttachSearchClearButton(searchBox)

    profDropdown = ns.UI:CreateDropdown(G.filterBox, 155, "Beruf wählen", selectedCategory, function()
        local opts = {}
        for _, cat in ipairs(CATEGORIES) do
            local meta = type(ns.ProfessionMeta) == "table" and ns.ProfessionMeta[cat.key] or nil
            opts[#opts + 1] = { key = cat.key, label = cat.label, icon = cat.icon or (meta and meta.icon) or C.QUESTION }
        end
        return opts
    end, function(key)
        if not key then
            return
        end
        selectedCategory = key
        G.group = "all"
        G.level = "all"
        G.qual = "all"
        if wishlistMode and PROF_SET[key] then
            wishProfCategory = key
        end
        if scrollFrame then
            scrollFrame:SetVerticalScroll(0)
        end
        RefreshList()
    end, true)
    profDropdown:SetPoint("LEFT", searchClearBtn, "RIGHT", 8, 0)

    onlyMineBtn = MakeFlatButton(G.filterBox, "Meine Rezepte", 106)
    onlyMineBtn:SetPoint("LEFT", profDropdown, "RIGHT", 8, 0)
    onlyMineBtn:SetScript("OnClick", function()
        if wishlistMode or not RB:HasProfessionIn(selectedCategory) then
            return
        end
        onlyMine = not onlyMine
        RefreshList()
    end)

    G.resetBtn = ns.UI:CreateResetFiltersButton(G.filterBox, G.ResetFilters)
    G.resetBtn:SetPoint("TOPRIGHT", G.filterBox, "TOPRIGHT", -10, -9)

    -- Zeile 2 im Filterbereich: Slot/Kategorie, Rezepte-Level, Seltenheit
    G.dropdown = ns.UI:CreateDropdown(G.filterBox, 162, "Alle Kategorien", "all", G.BuildOptions, function(key)
        G.group = key or "all"
        if scrollFrame then
            scrollFrame:SetVerticalScroll(0)
        end
        RefreshList()
    end, true)
    G.dropdown:SetPoint("TOPLEFT", G.filterBox, "TOPLEFT", 10, -34)

    G.levelDropdown = ns.UI:CreateDropdown(G.filterBox, 145, "Alle Level", "all", G.BuildLevelOptions, function(key)
        G.level = key or "all"
        if scrollFrame then
            scrollFrame:SetVerticalScroll(0)
        end
        RefreshList()
    end, true)
    G.levelDropdown:SetPoint("LEFT", G.dropdown, "RIGHT", 8, 0)

    G.qualDropdown = ns.UI:CreateDropdown(G.filterBox, 155, "Alle Seltenheiten", "all", G.BuildQualOptions, function(key)
        G.qual = key or "all"
        if scrollFrame then
            scrollFrame:SetVerticalScroll(0)
        end
        RefreshList()
    end, true)
    G.qualDropdown:SetPoint("LEFT", G.levelDropdown, "RIGHT", 8, 0)

    -- Aktionsbereich (rechts): Verwalten, Info, Wunschliste
    G.actionBox = MakePanel(parent)
    G.actionBox:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 0)
    G.actionBox:SetSize(174, 64)

    manageBtn = MakeFlatButton(G.actionBox, "Verwalten", 124)
    manageBtn:SetPoint("TOPLEFT", G.actionBox, "TOPLEFT", 10, -7)
    manageBtn:SetScript("OnClick", function()
        if not RB:HasProfessionIn(selectedCategory) then
            return
        end
        wishlistMode = false
        manageMode = not manageMode
        if manageMode then
            crafterFilter = nil
            searchQuery = ""
            searchBox:SetText("")
            searchBox:ClearFocus()
        end
        RefreshList()
    end)
    manageBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Verwalten", 1, 0.82, 0)
        GameTooltip:AddLine("Handwerker können hier ihre Rezepte aktivieren, die andere Spieler sehen sollen.", 1, 1, 1, true)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Rezepte lassen sich einzeln anhaken, per Rezeptlink aktivieren oder mit \"Berufefenster abgleichen\" alle auf einmal aktivieren.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    manageBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    wishlistBtn = MakeFlatButton(G.actionBox, "Wunschliste", 154)
    wishlistBtn:SetPoint("TOPLEFT", G.actionBox, "TOPLEFT", 10, -34)
    StyleFlat(wishlistBtn, false)
    wishlistBtn:SetScript("OnClick", function()
        wishlistMode = not wishlistMode
        if wishlistMode then
            manageMode = false
            crafterFilter = nil
            if PROF_SET[selectedCategory] then
                wishProfCategory = selectedCategory
            end
        end
        if scrollFrame then
            scrollFrame:SetVerticalScroll(0)
        end
        RefreshList()
    end)
    wishlistBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Wunschliste", 1, 0.82, 0)
        GameTooltip:AddLine("Fehlende Einzelrezepte vorschlagen. Gildenmeister, Offiziere, Raid-Leads und Gildenbanker können Vorschläge hier freigeben oder ablehnen.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    wishlistBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    -- Info-Icon oben rechts im Aktionsbereich
    local infoBtn = CreateFrame("Button", nil, G.actionBox)
    infoBtn:SetSize(22, 22)
    infoBtn:SetPoint("TOPRIGHT", G.actionBox, "TOPRIGHT", -10, -8)
    infoBtn:RegisterForClicks("LeftButtonUp")
    local infoIcon = infoBtn:CreateTexture(nil, "ARTWORK")
    infoIcon:SetTexture("Interface\\FriendsFrame\\InformationIcon")
    infoIcon:SetAllPoints(infoBtn)
    infoIcon:SetVertexColor(0.66, 0.70, 0.58, 1)
    local infoHl = infoBtn:CreateTexture(nil, "HIGHLIGHT")
    infoHl:SetTexture("Interface\\FriendsFrame\\InformationIcon")
    infoHl:SetAllPoints(infoBtn)
    infoHl:SetVertexColor(1, 1, 1, 0.35)
    infoHl:SetBlendMode("ADD")
    -- Infofenster erscheint bei Mausover über dem Icon (statt Tooltip)
    local infoPanel = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    infoPanel:SetFrameStrata("DIALOG")
    infoPanel:SetFrameLevel(60)
    infoPanel:SetClampedToScreen(true)
    infoPanel:SetWidth(440)
    if type(infoPanel.SetBackdrop) == "function" then
        infoPanel:SetBackdrop({
            bgFile = C.WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        infoPanel:SetBackdropColor(0.09, 0.11, 0.10, 0.98)
        infoPanel:SetBackdropBorderColor(0.49, 0.54, 0.47, 1)
    end
    infoPanel:Hide()
    local infoTitle = infoPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    infoTitle:SetPoint("TOPLEFT", infoPanel, "TOPLEFT", 16, -14)
    infoTitle:SetText("Rezeptbuch")
    infoTitle:SetTextColor(0.72, 0.77, 0.63)
    local infoText = infoPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    infoText:SetPoint("TOPLEFT", infoTitle, "BOTTOMLEFT", 0, -10)
    infoText:SetWidth(408)
    infoText:SetJustifyH("LEFT")
    infoText:SetSpacing(3)
    infoText:SetText(table.concat({
        "Hier siehst du alle Rezepte der Berufe, die in Forever wichtig sind.",
        "",
        "• Über „Verwalten“ markierst du per Klick (oder über einen Rezeptlink), welche Rezepte du selbst kannst.",
        "• Fehlt ein einzelnes wichtiges Rezept, kann jedes Gildenmitglied es über „Wunschliste“ (oder direkt unter „Verwalten“) per Rezeptlink vorschlagen.",
        "• Gildenmeister, Offiziere, Raid-Leads und Gildenbanker prüfen Vorschläge in der „Wunschliste“ und geben sie frei oder lehnen sie ab.",
        "• Ein Klick auf ein Rezept zeigt, wer in der Gilde es herstellen kann.",
        "• Shift+Klick fügt den Link in den Chat ein.",
        "• Bei Rezepten mit Abklingzeit (z. B. Transmutationen, Mondstoff) steht die Zeit in Klammern hinter dem Namen.",
        "",
        "Bitte pflegt eure Rezepte, damit alle wissen, wen sie ansprechen können.",
    }, "\n"))
    local function CloseInfo()
        infoPanel:Hide()
    end
    infoBtn:SetScript("OnEnter", function(self)
        infoPanel:SetHeight(math.max(60, (infoText:GetStringHeight() or 120) + 62))
        infoPanel:ClearAllPoints()
        infoPanel:SetPoint("TOPRIGHT", self, "BOTTOMRIGHT", 0, -4)
        infoPanel:Show()
    end)
    infoBtn:SetScript("OnLeave", CloseInfo)
    parent:HookScript("OnHide", CloseInfo)

    -- Hinweiszeile über der Liste
    hintLine = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    hintLine:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -73)
    hintLine:SetPoint("RIGHT", parent, "RIGHT", -4, 0)
    hintLine:SetJustifyH("LEFT")
    hintLine:SetWordWrap(false)
    hintLine:SetTextColor(0.72, 0.77, 0.63)
    hintLine:SetText("Handwerker können ihre Rezepte über „Verwalten“ aktivieren. Fehlende Einzelrezepte lassen sich über „Wunschliste“ vorschlagen.")

    -- Im Verwalten-Modus: Einzelrezept per Link aktivieren oder auf Wunschliste setzen
    addBar = CreateFrame("Frame", nil, parent)
    addBar:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -70)
    addBar:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    addBar:SetHeight(24)
    addBar:Hide()
    local linkLabel = addBar:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    linkLabel:SetPoint("LEFT", addBar, "LEFT", 2, 0)
    linkLabel:SetText("Rezeptlink:")
    linkLabel:SetTextColor(0.72, 0.77, 0.63)
    linkBox = CreateFrame("EditBox", "AeternumRecipeBookLinkBox", addBar, "InputBoxTemplate")
    linkBox:SetSize(240, 24)
    linkBox:SetPoint("LEFT", linkLabel, "RIGHT", 10, 0)
    linkBox:SetAutoFocus(false)
    linkBox:SetMaxLetters(400)
    linkBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    local addBtn = MakeFlatButton(addBar, "Auf Wunschliste", 124)
    StyleAction(addBtn)
    addBtn:SetPoint("LEFT", linkBox, "RIGHT", 6, 0)
    local function SubmitLink()
        if AddFromLink(linkBox:GetText() or "") then
            linkBox:SetText("")
            linkBox:ClearFocus()
        end
    end
    addBtn:SetScript("OnClick", SubmitLink)
    addBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Auf Wunschliste", 1, 0.82, 0)
        GameTooltip:AddLine("Prüft den Rezeptlink im Feld. Steht das Rezept schon im Rezeptbuch, wird es für dich aktiviert. Sonst kommt es auf die Wunschliste, wo Gildenmeister, Offiziere, Raid-Leads und Gildenbanker es freigeben können.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    addBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    linkBox:SetScript("OnEnterPressed", SubmitLink)
    linkBox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Rezeptlink prüfen / vorschlagen", 1, 0.82, 0)
        GameTooltip:AddLine("Feld anklicken, dann mit Shift auf ein Rezept klicken (Berufefenster oder Chat). Steht es schon im Rezeptbuch, wird es für dich aktiviert; sonst landet es auf der Wunschliste.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    linkBox:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    local syncBtn = MakeFlatButton(addBar, "Berufefenster abgleichen", 168)
    StyleAction(syncBtn)
    syncBtn:SetPoint("LEFT", addBtn, "RIGHT", 6, 0)
    syncBtn:SetScript("OnClick", function()
        RB:SyncFromWindow()
    end)
    syncBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Berufefenster abgleichen", 1, 0.82, 0)
        GameTooltip:AddLine("Aktiviert alle Rezepte deines geöffneten Berufefensters, die bereits im Rezeptbuch stehen. So musst du sie nicht einzeln anhaken.", 1, 1, 1, true)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Dein eigenes Berufefenster muss dazu geöffnet sein. Es wird nichts importiert und nichts zum Rezeptbuch hinzugefügt.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    syncBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    local addHint = addBar:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    addHint:SetPoint("LEFT", syncBtn, "RIGHT", 12, 0)
    addHint:SetPoint("RIGHT", addBar, "RIGHT", -4, 0)
    addHint:SetJustifyH("LEFT")
    addHint:SetWordWrap(false)
    addHint:SetTextColor(0.64, 0.67, 0.60)
    addHint:SetText("Shift+Klick auf ein Rezept: bekannt = aktivieren, fehlend = Wunschliste")

    -- In der Wunschlisten-Ansicht: einzelnes Rezept vorschlagen (für alle Gildis)
    wishAddBar = CreateFrame("Frame", nil, parent)
    wishAddBar:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -70)
    wishAddBar:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    wishAddBar:SetHeight(24)
    wishAddBar:Hide()

    local wishProfLabel = wishAddBar:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    wishProfLabel:SetPoint("LEFT", wishAddBar, "LEFT", 2, 0)
    wishProfLabel:SetText("Beruf:")
    wishProfLabel:SetTextColor(0.72, 0.77, 0.63)

    wishProfDropdown = ns.UI:CreateDropdown(wishAddBar, 165, "Beruf wählen", wishProfCategory, function()
        local opts = {}
        for _, key in ipairs(PROFESSION_KEYS) do
            local meta = type(ns.ProfessionMeta) == "table" and ns.ProfessionMeta[key] or nil
            opts[#opts + 1] = { key = key, label = CategoryLabel(key), icon = (meta and meta.icon) or C.QUESTION }
        end
        return opts
    end, function(key)
        if key and PROF_SET[key] then
            wishProfCategory = key
        end
    end, true)
    wishProfDropdown:SetPoint("LEFT", wishProfLabel, "RIGHT", 8, 0)

    local wishLinkLabel = wishAddBar:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    wishLinkLabel:SetPoint("LEFT", wishProfDropdown, "RIGHT", 12, 0)
    wishLinkLabel:SetText("Rezeptlink:")
    wishLinkLabel:SetTextColor(0.72, 0.77, 0.63)

    wishLinkBox = CreateFrame("EditBox", "AeternumRecipeBookWishLinkBox", wishAddBar, "InputBoxTemplate")
    wishLinkBox:SetSize(220, 24)
    wishLinkBox:SetPoint("LEFT", wishLinkLabel, "RIGHT", 10, 0)
    wishLinkBox:SetAutoFocus(false)
    wishLinkBox:SetMaxLetters(400)
    wishLinkBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)

    local wishAddBtn = MakeFlatButton(wishAddBar, "Vorschlagen", 105)
    StyleAction(wishAddBtn)
    wishAddBtn:SetPoint("LEFT", wishLinkBox, "RIGHT", 6, 0)
    local function SubmitWish()
        if SubmitWishlistLink(wishLinkBox:GetText() or "") then
            wishLinkBox:SetText("")
            wishLinkBox:ClearFocus()
        end
    end
    wishAddBtn:SetScript("OnClick", SubmitWish)
    wishLinkBox:SetScript("OnEnterPressed", SubmitWish)
    wishLinkBox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Rezept für die Wunschliste vorschlagen", 1, 0.82, 0)
        GameTooltip:AddLine("Beruf auswählen, Feld anklicken und mit Shift auf ein einzelnes Rezept klicken (Chat, Berufefenster oder Auktionshaus). Jeder Gildi kann fehlende Rezepte vorschlagen.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    wishLinkBox:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    InstallLinkHook()

    -- Liste
    local listPanel = MakePanel(parent)
    listPanel:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -96)
    listPanel:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

    scrollFrame = CreateFrame("ScrollFrame", "AeternumRecipeBookScrollFrame", listPanel, "UIPanelScrollFrameTemplate")
    local headerRow = CreateFrame("Frame", nil, listPanel)
    headerRow:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 6, -6)
    headerRow:SetPoint("TOPRIGHT", listPanel, "TOPRIGHT", -28, -6)
    headerRow:SetHeight(26)

    local headerLine = headerRow:CreateTexture(nil, "BORDER")
    headerLine:SetTexture(C.WHITE)
    headerLine:SetVertexColor(0.55, 0.60, 0.52, 0.45)
    headerLine:SetHeight(ns:PixelSize(headerLine))
    headerLine:SetPoint("BOTTOMLEFT", headerRow, "BOTTOMLEFT", 0, 0)
    headerLine:SetPoint("BOTTOMRIGHT", headerRow, "BOTTOMRIGHT", 0, 0)

    -- Kästchen über der Markierungs-Spalte: alle angezeigten Rezepte markieren / entfernen
    headerCheck = CreateFrame("Button", nil, headerRow)
    headerCheck:SetSize(26, 26)
    headerCheck:SetPoint("LEFT", headerRow, "LEFT", 8, 0)
    headerCheck:RegisterForClicks("LeftButtonUp")
    headerCheck:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
    headerCheck:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
    headerCheck:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
    headerCheckMark = headerCheck:CreateTexture(nil, "OVERLAY")
    headerCheckMark:SetAllPoints(headerCheck)
    headerCheckMark:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    headerCheck:SetScript("OnClick", function()
        if not manageMode or not RB:HasProfessionIn(selectedCategory) then
            return
        end
        local ids = {}
        for _, item in ipairs(shownList) do
            ids[#ids + 1] = item.id
        end
        RB:SetKnownMany(ids, not headerAllMarked)
        RefreshList()
    end)
    headerCheck:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Alle angezeigten Rezepte markieren / entfernen", 1, 1, 1)
        GameTooltip:Show()
    end)
    headerCheck:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    headerName = headerRow:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    headerName:SetPoint("LEFT", headerRow, "LEFT", 10, 0)
    headerName:SetText("Rezept")
    headerName:SetTextColor(0.72, 0.77, 0.63)

    headerRowFrame = headerRow
    headerCrafters = headerRow:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    headerCrafters:SetPoint("RIGHT", headerRow, "RIGHT", -12, 0)
    headerCrafters:SetText("Handwerker")
    headerCrafters:SetTextColor(0.72, 0.77, 0.63)

    headerProf = headerRow:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    headerProf:SetPoint("RIGHT", headerRow, "RIGHT", -218, 0)
    headerProf:SetWidth(140)
    headerProf:SetJustifyH("RIGHT")
    headerProf:SetText("Beruf")
    headerProf:SetTextColor(0.72, 0.77, 0.63)
    headerProf:Hide()

    headerZone = headerRow:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    headerZone:SetPoint("RIGHT", headerRow, "RIGHT", -12, 0)
    headerZone:SetText("Ort")
    headerZone:SetTextColor(0.72, 0.77, 0.63)
    headerZone:Hide()

    scrollFrame:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 6, -34)
    scrollFrame:SetPoint("BOTTOMRIGHT", listPanel, "BOTTOMRIGHT", -28, 6)
    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll() or 0
        local maxScroll = self:GetVerticalScrollRange() or 0
        local nextScroll = current - (delta * C.ROW_H * 3)
        if nextScroll < 0 then
            nextScroll = 0
        elseif nextScroll > maxScroll then
            nextScroll = maxScroll
        end
        self:SetVerticalScroll(nextScroll)
    end)

    scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(720, 1)
    scrollFrame:SetScrollChild(scrollChild)
    scrollFrame:SetScript("OnSizeChanged", function(_, width)
        if width and width > 0 then
            scrollChild:SetWidth(width)
        end
    end)

    emptyText = listPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    emptyText:SetPoint("CENTER", listPanel, "CENTER", -10, 0)
    emptyText:Hide()

    local itemFrame = CreateFrame("Frame")
    local itemRefreshPending = false
    pcall(itemFrame.RegisterEvent, itemFrame, "GET_ITEM_INFO_RECEIVED")
    itemFrame:SetScript("OnEvent", function()
        if itemRefreshPending or not (rootFrame and rootFrame:IsVisible()) then
            return
        end
        itemRefreshPending = true
        local function Run()
            itemRefreshPending = false
            if rootFrame and rootFrame:IsVisible() then
                RefreshList()
            end
        end
        if C_Timer and type(C_Timer.After) == "function" then
            C_Timer.After(0.4, Run)
        else
            Run()
        end
    end)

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

    RefreshList()
end

local function OnShow()
    RefreshList()
end

-- Rezeptbuch mit einer Kategorie öffnen (ohne Filter), z. B. "npc".
function RB:ShowCategory(category)
    for _, cat in ipairs(CATEGORIES) do
        if cat.key == category then
            selectedCategory = category
        end
    end
    wishlistMode = false
    crafterFilter = nil
    onlyMine = false
    G.group = "all"
    G.level = "all"
    G.qual = "all"
    searchQuery = ""
    if searchBox then
        searchBox:SetText("")
        searchBox:ClearFocus()
    end
    if scrollFrame then
        scrollFrame:SetVerticalScroll(0)
    end
    if ns.UI and type(ns.UI.SelectTab) == "function" then
        ns.UI:SelectTab("recipebook")
    end
    RefreshList()
end

-- Nur die Rezepte eines Handwerkers anzeigen (Aufruf aus der Handwerker-Liste).
function RB:ShowCrafter(name, category)
    if type(name) ~= "string" or name == "" then
        return
    end
    for _, cat in ipairs(CATEGORIES) do
        if cat.key == category then
            selectedCategory = category
        end
    end
    wishlistMode = false
    crafterFilter = name
    onlyMine = (name == OwnName())
    G.group = "all"
    G.level = "all"
    G.qual = "all"
    searchQuery = ""
    if searchBox then
        searchBox:SetText("")
        searchBox:ClearFocus()
    end
    if scrollFrame then
        scrollFrame:SetVerticalScroll(0)
    end
    if ns.UI and type(ns.UI.SelectTab) == "function" then
        ns.UI:SelectTab("recipebook")
    end
    RefreshList()
end

ns:RegisterModule({
    id = "recipebook",
    title = "Rezeptbuch",
    order = 21,
    Build = Build,
    OnShow = OnShow,
})
