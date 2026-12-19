local _, ns = ...

-- Hauptmenüpunkt "Rezeptbuch".
-- Zeigt alle hinterlegten Rezepte (lua\Recipes.lua) je Beruf. Spieler markieren per Klick, welche
-- Rezepte sie können. Die Markierungen werden gespeichert (AeternumDB.recipeBook) und über den
-- Addon-Kanal an die Gilde verteilt. Gespeichert wird nur, was Spieler selbst markiert haben.
--
-- Nachrichten (Präfix wie Sync.lua, Typen werden dort über RegisterHandler zugestellt):
--   RBK|name|ts|idx|total|ids   Rezeptliste eines Spielers (IDs base36, kommagetrennt, in Teilen)
--   RBHELLO|ver|maxTs           (GUILD) "mein neuester Stand" beim Login
--   RBHAVE|maxTs                (WHISPER) Antwort: ich habe Neueres
--   RBSYNC|sinceTs              (WHISPER) bitte alles seit sinceTs schicken
--   RBREQ|1                     (GUILD) falls noch gar nichts vorhanden ist
--   RBM|eintrag~eintrag...      von Spielern hinzugefügte Rezepte (id36^beruf^s|i^name^von), je Rezept nur einmal

ns.RecipeBook = ns.RecipeBook or {}
local RB = ns.RecipeBook

local PROTOCOL_VERSION = 1
local MAX_MESSAGE_BYTES = 255
local MAX_CHUNKS = 12
local MAX_IDS = 600
local MAX_ID_VALUE = 99999999
local FUTURE_TS_TOLERANCE = 300
local BROADCAST_DELAY = 5
local REQ_COOLDOWN = 60
local MAX_SYNC_RECORDS = 25
local MAX_CUSTOM = 3000 -- Obergrenze der zusätzlichen Rezepte in der gemeinsamen Datenbank

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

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
        s = DIGITS:sub(r + 1, r + 1) .. s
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
local PROFESSION_KEYS = { "enchanting", "blacksmithing", "leatherworking", "alchemy", "tailoring", "engineering", "cooking", "mining" }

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

-- Alle bekannten Rezepte eines Spielers über alle Berufe: Summe und der Beruf mit den meisten Rezepten
function RB:CountKnownAll(name)
    local total, bestKey, bestCount = 0, nil, 0
    for _, key in ipairs(PROFESSION_KEYS) do
        local n = self:CountKnownIn(name, key)
        total = total + n
        if n > bestCount then
            bestKey, bestCount = key, n
        end
    end
    return total, bestKey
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
-- Zusätzliche Rezepte (von Spielern hinzugefügt)
--
-- Die fest hinterlegten Rezepte (lua\Recipes.lua) bleiben unverändert. Fehlt ein Rezept, kann ein Spieler
-- mit dem passenden Beruf es hinzufügen. Es steht danach genau einmal in AeternumDB.recipeCustom (Schlüssel =
-- ID) und wird zur Laufzeit in ns.Recipes[beruf] eingehängt, damit alles andere unverändert damit arbeitet.
-- Welche Rezepte ein Spieler kann, steht wie bisher in seinem Eintrag (ids).

local PROF_SET = {}
for _, key in ipairs(PROFESSION_KEYS) do
    PROF_SET[key] = true
end
local KIND_CODE = { spell = "s", item = "i" }
local CODE_KIND = { s = "spell", i = "item" }

local function CustomStore()
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if type(AeternumDB.recipeCustom) ~= "table" then
        AeternumDB.recipeCustom = {}
    end
    return AeternumDB.recipeCustom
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

local function CountCustom()
    local n = 0
    for _ in pairs(CustomStore()) do
        n = n + 1
    end
    return n
end

-- Fügt ein Rezept hinzu. Rückgabe: "new", "exists", "conflict" (gleiche ID, andere Art) oder "invalid"/"full";
-- bei "exists"/"conflict" als zweiter Wert der Beruf, in dem die ID schon steht.
function RB:AddCustom(id, cat, kind, name, by)
    id = tonumber(id)
    name = CleanName(name)
    if not id or id ~= math.floor(id) or id < 1 or id > MAX_ID_VALUE or not name
        or not PROF_SET[cat] or not CODE_KIND[KIND_CODE[kind] or ""] then
        return "invalid"
    end
    if type(ns.NPCEnchants) == "table" and ns.NPCEnchants[id] then
        return "exists", "npc" -- fest hinterlegt (NPC-Liste): hat Vorrang
    end
    local have = CategoryOf(id)
    if have then
        local entry = ns.Recipes[have][id]
        if (entry.kind or "spell") ~= kind then
            return "conflict", have
        end
        return "exists", have
    end
    if CountCustom() >= MAX_CUSTOM then
        return "full"
    end
    CustomStore()[id] = { cat = cat, kind = kind, name = name, by = type(by) == "string" and by or "", t = Now() }
    if type(ns.Recipes) ~= "table" then
        ns.Recipes = {}
    end
    if type(ns.Recipes[cat]) ~= "table" then
        ns.Recipes[cat] = {}
    end
    ns.Recipes[cat][id] = { nameDE = name, kind = kind, custom = true }
    return "new"
end

-- Gespeicherte zusätzliche Rezepte in ns.Recipes einhängen (beim Start)
local function InjectCustom()
    local store = CustomStore()
    -- Fest hinterlegte Rezepte haben immer Vorrang: wurde eine ID inzwischen fest aufgenommen,
    -- fliegt der Spieler-Eintrag aus der Datenbank (und wird nicht mehr verteilt).
    for id in pairs(store) do
        local static = type(ns.NPCEnchants) == "table" and ns.NPCEnchants[id] ~= nil
        if not static and type(ns.Recipes) == "table" then
            for _, key in ipairs(PROFESSION_KEYS) do
                local sec = ns.Recipes[key]
                if type(sec) == "table" and type(sec[id]) == "table" and not sec[id].custom then
                    static = true
                    break
                end
            end
        end
        if static then
            store[id] = nil
        end
    end
    for id, e in pairs(store) do
        if type(id) == "number" and type(e) == "table" and not CategoryOf(id)
            and PROF_SET[e.cat] and CODE_KIND[KIND_CODE[e.kind] or ""] and CleanName(e.name) then
            if type(ns.Recipes) ~= "table" then
                ns.Recipes = {}
            end
            if type(ns.Recipes[e.cat]) ~= "table" then
                ns.Recipes[e.cat] = {}
            end
            ns.Recipes[e.cat][id] = { nameDE = e.name, kind = e.kind, custom = true }
        end
    end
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
    local worstHeader = string.format("RBK|%s|%d|%d|%d|", name, ts, MAX_CHUNKS, MAX_CHUNKS)
    local budget = MAX_MESSAGE_BYTES - #worstHeader
    if budget < 20 then
        return nil
    end

    local bodies, current = {}, ""
    local count = 0
    for _, id in ipairs(SortedIds(rec.ids)) do
        if id > 0 and id <= MAX_ID_VALUE and count < MAX_IDS then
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
    while #bodies > MAX_CHUNKS do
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

-- Zusätzliche Rezepte (Liste von IDs) verschicken, so viele je Nachricht wie passen
local function SendMeta(ids, channel, target)
    if not ns.Sync or type(ids) ~= "table" or #ids == 0 then
        return
    end
    local store = CustomStore()
    local budget = MAX_MESSAGE_BYTES - 5 -- "RBM|"
    local current = ""
    for _, id in ipairs(ids) do
        local e = store[id]
        if type(e) == "table" and CODE_KIND[KIND_CODE[e.kind] or ""] then
            local piece = table.concat({ ToBase36(id), e.cat, KIND_CODE[e.kind], e.name, e.by or "" }, "^")
            if #piece <= budget then
                if current ~= "" and #current + 1 + #piece > budget then
                    ns.Sync:Enqueue("RBM|" .. current, channel, target)
                    current = piece
                elseif current == "" then
                    current = piece
                else
                    current = current .. "~" .. piece
                end
            end
        end
    end
    if current ~= "" then
        ns.Sync:Enqueue("RBM|" .. current, channel, target)
    end
end

-- Zusätzliche Rezepte, die in den Rezeptlisten (ids) vorkommen, einmal je ID
local function CustomIdsIn(records)
    local store = CustomStore()
    local set = {}
    for _, rec in ipairs(records) do
        if type(rec) == "table" and type(rec.ids) == "table" then
            for id in pairs(rec.ids) do
                if store[id] then
                    set[id] = true
                end
            end
        end
    end
    return SortedIds(set)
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
    ns.Sync:After(BROADCAST_DELAY, function()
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
                    if id and id > 0 and id <= MAX_ID_VALUE and not set[id] then
                        count = count + 1
                        if count > MAX_IDS then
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
    if ts <= 0 or total < 1 or total > MAX_CHUNKS or idx < 1 or idx > total then
        return
    end
    local now = Now()
    if now > 0 and ts > now + FUTURE_TS_TOLERANCE then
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
    if ver ~= PROTOCOL_VERSION or not incoming or incoming < 0 then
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
    local picked = {}
    for i, item in ipairs(outgoing) do
        if i > MAX_SYNC_RECORDS then
            break
        end
        picked[#picked + 1] = item.rec
    end
    SendMeta(CustomIdsIn(picked), "WHISPER", sender)
    for i, item in ipairs(outgoing) do
        if i > MAX_SYNC_RECORDS then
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
    reqCooldowns[shortSender] = now + REQ_COOLDOWN
    ns.Sync:After(math.random(2, 10), function()
        local own = OwnName()
        local rec = own ~= "" and Store()[own] or nil
        if type(rec) == "table" then
            SendMeta(CustomIdsIn({ rec }), "WHISPER", sender)
            SendRecord(own, rec, "WHISPER", sender)
        end
    end)
end

-- Empfang zusätzlicher Rezepte: je ID nur einmal, vorhandene werden nicht überschrieben
local function HandleRbm(parts, channel, shortSender)
    local body = parts[2]
    if type(body) ~= "string" or body == "" then
        return
    end
    local sender = ns:ResolveGuildMemberName(shortSender) or shortSender
    local added = false
    local count = 0
    for entry in body:gmatch("[^~]+") do
        count = count + 1
        if count > 12 then
            break
        end
        local idToken, cat, kindCode, name, by = entry:match("^([0-9a-z]+)%^(%a+)%^(%a)%^([^%^]+)%^?([^%^]*)$")
        local id = idToken and #idToken <= 6 and tonumber(idToken, 36) or nil
        local kind = kindCode and CODE_KIND[kindCode] or nil
        if id and kind then
            if channel ~= "WHISPER" then
                by = sender -- öffentliche Meldung: der Absender hat das Rezept hinzugefügt
            end
            if RB:AddCustom(id, cat, kind, name, by) == "new" then
                added = true
            end
        end
    end
    if added then
        ns:NotifySyncUpdated()
    end
end

RB.SendMeta = SendMeta
RB.HandleMeta = HandleRbm

function RB:Init()
    if self.initialized then
        return
    end
    self.initialized = true
    Store()
    InjectCustom()

    ns.Sync:RegisterHandler("RBM", HandleRbm)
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
        ns.Sync:Enqueue(string.format("RBHELLO|%d|%d", PROTOCOL_VERSION, localMax), "GUILD")

        ns.Sync:After(2.0, function()
            collectingHave = false
            if bestHaveSender then
                ns.Sync:Enqueue(string.format("RBSYNC|%d", helloSinceTs), "WHISPER", bestHaveSender)
                bestHaveSender = nil
            elseif localMax == 0 then
                ns.Sync:Enqueue("RBREQ|1", "GUILD")
            end
        end)
    end)
end

-- ---------------------------------------------------------------------------
-- Oberfläche

local WHITE = "Interface\\Buttons\\WHITE8x8"
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
local ROW_H = 42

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

local rootFrame, scrollFrame, scrollChild, statusText, emptyText, searchBox, onlyMineBtn, manageBtn
local headerCheck, headerCheckMark, headerName
local shownList = {}
local manageMode = false
local headerAllMarked = false
local profDropdown
local rowPool = {}
local selectedCategory = "all"
local searchQuery = ""
local onlyMine = false
local crafterFilter = nil
local showAllBtn, headerCrafters, headerZone, headerRowFrame, headerProf
local hintLine, addBar, linkBox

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
    return icon or QUESTION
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
            bgFile = WHITE,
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

local function MakeFlatButton(parent, text, width)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(width, 24)
    btn:RegisterForClicks("LeftButtonUp")

    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetTexture(WHITE)
    btn.bg:SetAllPoints(btn)

    local function BorderLine()
        local t = btn:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE)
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
    btn.bottomBorder:SetTexture(WHITE)
    btn.bottomBorder:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    btn.bottomBorder:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(1, 1, 1, 0.08)
    hl:SetAllPoints(btn)

    btn.label = btn:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    btn.label:SetPoint("CENTER", btn, "CENTER", 0, 0)
    btn.label:SetText(text)
    return btn
end

-- Liste der Rezepte der gewählten Kategorie (gefiltert, nach Namen sortiert).
-- Name vom Client (in der Spielsprache) für Einträge ohne festen deutschen Namen.
-- Gegenstände kennt der Client evtl. erst nach kurzer Zeit: dann wird nachgeladen und die Liste später aktualisiert.
local clientNames = {}
local nameRequested = {}
local namesPending = false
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
        if not name then
            namesPending = true
        end
        if not name and not nameRequested[id] then
            nameRequested[id] = true
            if C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then
                pcall(C_Item.RequestLoadItemDataByID, id)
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

-- Kleinschreibung je Rezeptname nur einmal berechnen (die Liste wird oft neu aufgebaut)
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

local function BuildEntries()
    -- Quellen: gewählter Beruf, NPC oder bei "Alle Berufe" alle Berufe (ohne NPC)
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
    namesPending = false
    local all, filtered = {}, {}
    local q = ns:LowerUTF8((searchQuery or ""):match("^%s*(.-)%s*$") or "")
    local hasProfFilter = onlyMine and RB:HasProfessionIn(selectedCategory)
    for _, src in ipairs(sources) do
        if type(src.section) == "table" then
            for id, entry in pairs(src.section) do
                if type(id) == "number" and type(entry) == "table" then
                    local name = entry.nameDE or ClientName(id, entry.kind or "spell") or entry.nameEN or tostring(id)
                    local item = { id = id, cat = src.key, name = name, kind = entry.kind or "spell", formula = entry.formula, cooldown = entry.cooldown, npc = entry.npc, zone = entry.zone, lower = LowerName(id, name) }
                    all[#all + 1] = item
                    local matches = (q == "") or item.lower:find(q, 1, true) ~= nil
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

    local crafters = RB:GetCrafters(id)
    local roster = ns:GetRoster()
    local online = roster and roster.online or {}
    local classes = roster and roster.class or {}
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
    for _, cat in ipairs(CATEGORIES) do
        if cat.key == key then
            return cat.label
        end
    end
    return tostring(key)
end

local RefreshList

local function GetRow(index)
    local row = rowPool[index]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, scrollChild)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -((index - 1) * ROW_H))
    row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", 0, -((index - 1) * ROW_H))
    row:RegisterForClicks("LeftButtonUp")

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture(WHITE)
    row.bg:SetAllPoints(row)

    local sep = row:CreateTexture(nil, "BORDER")
    sep:SetTexture(WHITE)
    sep:SetVertexColor(0.55, 0.60, 0.52, 0.28)
    sep:SetHeight(ns:PixelSize(sep))
    sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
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
    row.iconBorder:SetTexture(WHITE)
    row.iconBorder:SetSize(34, 34)
    row.iconBorder:SetPoint("LEFT", row, "LEFT", 42, 0)

    row.icon = row:CreateTexture(nil, "OVERLAY")
    row.icon:SetSize(30, 30)
    row.icon:SetPoint("CENTER", row.iconBorder, "CENTER", 0, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.crafters = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    row.crafters:SetPoint("RIGHT", row, "RIGHT", -12, 0)
    row.crafters:SetWidth(200)
    row.crafters:SetJustifyH("RIGHT")

    row.zone = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    row.zone:SetPoint("RIGHT", row, "RIGHT", -12, 0)
    row.zone:SetWidth(150)
    row.zone:SetJustifyH("RIGHT")
    row.zone:SetWordWrap(false)

    row.prof = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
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

    row.name = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 10, 0)
    row.name:SetPoint("RIGHT", row.knownTex, "LEFT", -6, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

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
    local hasProfForFilter = RB:HasProfessionIn(selectedCategory)
    StyleFlat(onlyMineBtn, onlyMine and hasProfForFilter)
    onlyMineBtn:SetAlpha(hasProfForFilter and 1 or 0.4)
    local filterActive = crafterFilter ~= nil or (onlyMine and hasProfForFilter) or (searchQuery or "") ~= ""
    StyleFlat(showAllBtn, not filterActive)

    local isNpc = selectedCategory == "npc"
    local isAll = selectedCategory == "all"
    headerProf:SetShown(isAll)
    headerCrafters:SetText(isNpc and "NPC" or "Handwerker")
    headerCrafters:ClearAllPoints()
    headerCrafters:SetPoint("RIGHT", headerRowFrame, "RIGHT", isNpc and -172 or -12, 0)
    headerZone:SetShown(isNpc)

    local all, list = BuildEntries()
    local hasProf = RB:HasProfessionIn(selectedCategory)
    shownList = list
    local allMarked = #list > 0
    for _, item in ipairs(list) do
        -- nur Rezepte zählen, die man markieren kann (bei "Alle Berufe" fehlen evtl. Berufe)
        if not RB:IsKnownByMe(item.id) and RB:CanMark(item.id) then
            allMarked = false
            break
        end
    end
    if not hasProf then
        manageMode = false
    end
    manageBtn:SetAlpha(hasProf and 1 or 0.4)
    StyleFlat(manageBtn, manageMode)
    -- Im Verwalten-Modus: Rezepte hinzufügen (Import / Link) statt der Hinweiszeile
    local showAdd = manageMode and hasProf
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
    headerName:SetPoint("LEFT", headerCheck:GetParent(), "LEFT", manageMode and 44 or 10, 0)
    local ids = {}
    for _, item in ipairs(all) do
        ids[#ids + 1] = item.id
    end
    local mine = RB:CountKnownByMe(ids)

    local label = selectedCategory
    for _, cat in ipairs(CATEGORIES) do
        if cat.key == selectedCategory then
            label = cat.label
        end
    end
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
        row.check:SetShown(manageMode)
        row.checkMark:SetShown(manageMode and known)
        row.knownTex:SetShown(known and not manageMode)
        row.iconBorder:ClearAllPoints()
        row.iconBorder:SetPoint("LEFT", row, "LEFT", manageMode and 42 or 10, 0)
        row.bg:SetVertexColor(0.30, 0.55, 0.30, known and 0.12 or 0)

        local crafters = RB:GetCrafters(item.id)
        local onlineCount = 0
        for _, name in ipairs(crafters) do
            if online[name] then
                onlineCount = onlineCount + 1
            end
        end
        row.crafters:ClearAllPoints()
        row.crafters:SetPoint("RIGHT", row, "RIGHT", isNpc and -172 or -12, 0)
        row.crafters:SetWidth(isNpc and 250 or 200)
        row.zone:SetShown(isNpc)
        row.prof:SetShown(isAll)
        row.knownTex:ClearAllPoints()
        row.knownTex:SetPoint("RIGHT", isAll and row.prof or row.crafters, "LEFT", -6, 0)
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
    scrollChild:SetHeight(math.max(1, #list * ROW_H))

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
-- Rezepte hinzufügen (Berufefenster-Import und Rezeptlink)

local PROF_BY_NAME = {
    ["Alchemie"] = "alchemy", ["Alchemy"] = "alchemy",
    ["Schmiedekunst"] = "blacksmithing", ["Blacksmithing"] = "blacksmithing",
    ["Verzauberkunst"] = "enchanting", ["Enchanting"] = "enchanting",
    ["Ingenieurskunst"] = "engineering", ["Engineering"] = "engineering",
    ["Lederverarbeitung"] = "leatherworking", ["Leatherworking"] = "leatherworking",
    ["Schneiderei"] = "tailoring", ["Tailoring"] = "tailoring",
    ["Kochkunst"] = "cooking", ["Kochen"] = "cooking", ["Cooking"] = "cooking",
    ["Bergbau"] = "mining", ["Verhüttung"] = "mining", ["Schmelzen"] = "mining", ["Mining"] = "mining", ["Smelting"] = "mining",
}

local function Msg(text)
    print("|cffa8b394Aeternum|r: " .. text)
end

local function ProfLabel(key)
    for _, cat in ipairs(CATEGORIES) do
        if cat.key == key then
            return cat.label
        end
    end
    return tostring(key)
end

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
    if type(GetSpellInfo) == "function" then
        local ok, name = pcall(GetSpellInfo, id)
        if ok and type(name) == "string" and name ~= "" then
            return name
        end
    end
    return fallback
end

local function FrameShown(name)
    local f = _G[name]
    return type(f) == "table" and type(f.IsShown) == "function" and f:IsShown()
end

-- Merkt sich, ob ein Berufefenster offen ist (Ereignisse), zusätzlich zur Sichtbarkeit der Standardfenster
local windowOpen = { trade = false, craft = false }
do
    local f = CreateFrame("Frame")
    local map = {
        TRADE_SKILL_SHOW = { "trade", true }, TRADE_SKILL_CLOSE = { "trade", false },
        CRAFT_SHOW = { "craft", true }, CRAFT_CLOSE = { "craft", false },
    }
    for event in pairs(map) do
        pcall(f.RegisterEvent, f, event)
    end
    f:SetScript("OnEvent", function(_, event)
        local m = map[event]
        if m then
            windowOpen[m[1]] = m[2]
        end
    end)
end

local function IsOtherTradeSkill()
    if type(IsTradeSkillLinked) == "function" and IsTradeSkillLinked() then
        return true
    end
    if type(C_TradeSkillUI) == "table" then
        local t = C_TradeSkillUI
        if type(t.IsTradeSkillLinked) == "function" and t.IsTradeSkillLinked() then
            return true
        end
        if type(t.IsTradeSkillGuild) == "function" and t.IsTradeSkillGuild() then
            return true
        end
    end
    return false
end

local function ProfKeyFrom(candidates)
    for _, name in ipairs(candidates) do
        if type(name) == "string" and PROF_BY_NAME[name] then
            return PROF_BY_NAME[name], name
        end
    end
    return nil, candidates[1]
end

-- Welche ID gilt für ein Rezept aus dem Berufefenster? Steht es schon in der Datenbank (als Spell- oder als
-- Item-ID), wird genau dieser Eintrag genommen, damit nichts doppelt entsteht. Sonst die ID des hergestellten
-- Gegenstands, und nur ohne Gegenstand die Spell-ID.
local function InDatabase(id)
    return id ~= nil and (CategoryOf(id) ~= nil or (type(ns.NPCEnchants) == "table" and ns.NPCEnchants[id] ~= nil))
end

local function Fetcher(getLink, getItemLink, getName, isHeader)
    return function(i)
        local name, a, b = getName(i)
        if name and not isHeader(a, b) then
            local iid, ikind, iname, sid, skind, sname
            if getItemLink then
                iid, ikind, iname = ParseRecipeLink(getItemLink(i))
            end
            if getLink then
                sid, skind, sname = ParseRecipeLink(getLink(i))
            end
            local id, kind, linkName
            if InDatabase(sid) then
                id, kind, linkName = sid, skind, sname
            elseif InDatabase(iid) then
                id, kind, linkName = iid, ikind, iname
            elseif iid then
                id, kind, linkName = iid, ikind, iname
            else
                id, kind, linkName = sid, skind, sname
            end
            if id then
                return { id = id, kind = kind, name = kind == "spell" and SpellName(id, linkName or name) or (linkName or name) }
            end
        end
        return nil
    end
end

local function HeaderType(t)
    return t == "header" or t == "subheader"
end

-- Berufefenster lesen. Rückgabe: Beruf, Anzahl Zeilen, fetch(i) -> {id, kind, name} oder nil (Kopfzeile/ungültig);
-- bei Fehler nil, nil, Fehlertext. Gelesen wird zeilenweise in kleinen Häppchen (siehe ImportFromWindow).
local function ReadProfessionWindow()
    local diag = {}
    -- 1) klassisches Handwerksfenster (TradeSkill)
    local tradeOpen = windowOpen.trade or FrameShown("TradeSkillFrame")
    diag[#diag + 1] = "trade=" .. tostring(tradeOpen and true or false)
    if tradeOpen and type(GetNumTradeSkills) == "function" and type(GetTradeSkillInfo) == "function" then
        if IsOtherTradeSkill() then
            return nil, nil, "Das ist das Berufefenster eines anderen Spielers. Öffne dein eigenes."
        end
        local lineName = type(GetTradeSkillLine) == "function" and GetTradeSkillLine() or nil
        local key = ProfKeyFrom({ lineName })
        if not key then
            return nil, nil, "Dieser Beruf hat keine Rezepte im Rezeptbuch (" .. tostring(lineName) .. ")."
        end
        if type(ExpandTradeSkillSubClass) == "function" then
            pcall(ExpandTradeSkillSubClass, 0)
        end
        local count = GetNumTradeSkills() or 0
        return key, count, Fetcher(GetTradeSkillRecipeLink, GetTradeSkillItemLink, function(i)
            local name, t = GetTradeSkillInfo(i)
            return name, t
        end, HeaderType)
    end
    -- 2) altes Verzauberkunst-Fenster (Craft)
    local craftOpen = windowOpen.craft or FrameShown("CraftFrame")
    diag[#diag + 1] = "craft=" .. tostring(craftOpen and true or false)
    if craftOpen and type(GetNumCrafts) == "function" and type(GetCraftInfo) == "function" then
        local lineName = type(GetCraftDisplaySkillLine) == "function" and GetCraftDisplaySkillLine() or nil
        local key = ProfKeyFrom({ lineName })
        if not key then
            return nil, nil, "Dieses Fenster hat keine Rezepte im Rezeptbuch (" .. tostring(lineName) .. ")."
        end
        if type(ExpandCraftSkillLine) == "function" then
            pcall(ExpandCraftSkillLine, 0)
        end
        return key, GetNumCrafts() or 0, Fetcher(type(GetCraftRecipeLink) == "function" and GetCraftRecipeLink or nil, GetCraftItemLink, function(i)
            local name, _, t = GetCraftInfo(i)
            return name, t
        end, HeaderType)
    end
    -- 3) neues Berufefenster (C_TradeSkillUI)
    local ui = type(C_TradeSkillUI) == "table" and C_TradeSkillUI or nil
    diag[#diag + 1] = "ui=" .. tostring(ui ~= nil)
    if ui and type(ui.GetAllRecipeIDs) == "function" then
        local okIds, ids = pcall(ui.GetAllRecipeIDs)
        local n = okIds and type(ids) == "table" and #ids or 0
        diag[#diag + 1] = "recipes=" .. n
        if n > 0 then
            if IsOtherTradeSkill() then
                return nil, nil, "Das ist das Berufefenster eines anderen Spielers. Öffne dein eigenes."
            end
            local names = {}
            if type(ui.GetBaseProfessionInfo) == "function" then
                local ok, info = pcall(ui.GetBaseProfessionInfo)
                if ok and type(info) == "table" then
                    names[#names + 1] = info.professionName
                    names[#names + 1] = info.parentProfessionName
                end
            end
            if type(ui.GetTradeSkillLine) == "function" then
                local ok, a, b = pcall(ui.GetTradeSkillLine)
                if ok then
                    names[#names + 1] = b
                    names[#names + 1] = a
                end
            end
            if type(GetTradeSkillLine) == "function" then
                names[#names + 1] = GetTradeSkillLine()
            end
            local key, shown = ProfKeyFrom(names)
            if not key then
                return nil, nil, "Dieser Beruf hat keine Rezepte im Rezeptbuch (" .. tostring(shown) .. ")."
            end
            return key, n, function(i)
                local id = ids[i]
                if type(id) ~= "number" then
                    return nil
                end
                local name, learned
                if type(ui.GetRecipeInfo) == "function" then
                    local ok, info = pcall(ui.GetRecipeInfo, id)
                    if ok and type(info) == "table" then
                        name = info.name
                        learned = info.learned
                    end
                end
                -- Nur gelernte Rezepte: ist das nicht sicher feststellbar, wird das Rezept nicht übernommen
                if learned ~= true then
                    return { unlearned = true }
                end
                return { id = id, kind = "spell", name = SpellName(id, name) or name }
            end
        end
    end
    return nil, nil, "Berufefenster nicht erkannt (" .. table.concat(diag, ", ") .. "). Öffne es und klicke erneut."
end

local function WarnTooMany()
    local own = Store()[OwnName()]
    if type(own) == "table" and type(own.ids) == "table" and #SortedIds(own.ids) > MAX_IDS then
        Msg(string.format("Du hast mehr als %d Rezepte markiert. Die Gilde sieht nur die ersten %d.", MAX_IDS, MAX_IDS))
    end
end

-- Der Import läuft in kleinen Häppchen über mehrere Frames, damit der Client nicht hängt:
-- je Durchlauf nur wenige Rezepte lesen/eintragen, danach einmal speichern, senden und die Liste neu zeichnen.
-- Nach Import/Hinzufügen: nur meine Rezepte des betroffenen Berufs anzeigen
local function ShowMineOf(key)
    selectedCategory = key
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

local IMPORT_CHUNK = 12      -- Rezepte pro Durchlauf
local IMPORT_INTERVAL = 0.05 -- Sekunden zwischen den Durchläufen
local SEND_CHUNK = 60        -- IDs pro Sendedurchlauf (Nachrichten laufen zusätzlich über die Sync-Warteschlange)
local importJob, importFrame

local function FinishImport(job)
    importJob = nil
    if importFrame then
        importFrame:SetScript("OnUpdate", nil)
    end
    table.sort(job.fresh)
    -- Neue Rezepte in Etappen an die Gilde schicken (jede Etappe landet gedrosselt in der Sync-Warteschlange)
    local pos, delay = 1, 0
    while pos <= #job.fresh do
        local part = {}
        for i = pos, math.min(pos + SEND_CHUNK - 1, #job.fresh) do
            part[#part + 1] = job.fresh[i]
        end
        pos = pos + SEND_CHUNK
        if delay == 0 then
            SendMeta(part, "GUILD")
        elseif ns.Sync and ns.Sync.After then
            ns.Sync:After(delay, function()
                SendMeta(part, "GUILD")
            end)
        end
        delay = delay + 1
    end
    RB:SetKnownMany(job.ids, true)
    Msg(string.format("%s: %d Rezepte importiert.", ProfLabel(job.key), #job.ids))
    WarnTooMany()
    ShowMineOf(job.key)
    RefreshList()
end

local function ImportStep(_, elapsed)
    local job = importJob
    if not job then
        return
    end
    job.wait = job.wait + (elapsed or 0)
    if job.wait < IMPORT_INTERVAL then
        return
    end
    job.wait = 0
    local last = math.min(job.pos + IMPORT_CHUNK - 1, job.total)
    for i = job.pos, last do
        local rec = job.fetch(i)
        if rec and rec.unlearned then
            job.unlearned = job.unlearned + 1
        elseif rec then
            job.read = job.read + 1
            local status, have = RB:AddCustom(rec.id, job.key, rec.kind, rec.name, OwnName())
            if status == "new" then
                job.isNew = job.isNew + 1
                job.fresh[#job.fresh + 1] = rec.id
                job.ids[#job.ids + 1] = rec.id
            elseif status == "exists" and have == job.key then
                job.known = job.known + 1
                job.ids[#job.ids + 1] = rec.id
            else
                job.other = job.other + 1
            end
        end
    end
    job.pos = last + 1
    if job.pos > job.total then
        FinishImport(job)
    end
end

local function ImportFromWindow()
    if importJob then
        Msg("Der Import läuft noch.")
        return
    end
    local key, total, fetch = ReadProfessionWindow()
    if not key then
        Msg(fetch or "Berufefenster konnte nicht gelesen werden.") -- Fehlertext (3. Rückgabewert)
        return
    end
    if not RB:HasProfession(key) then
        Msg("Dein Beruf " .. ProfLabel(key) .. " ist dem Addon noch nicht bekannt. Warte kurz und versuche es erneut.")
        return
    end
    if total == 0 then
        Msg("Im Berufefenster wurden keine Rezepte gefunden.")
        return
    end
    importJob = { key = key, total = total, fetch = fetch, pos = 1, wait = 0, read = 0, unlearned = 0, isNew = 0, known = 0, other = 0, ids = {}, fresh = {} }
    if not importFrame then
        importFrame = CreateFrame("Frame")
    end
    importFrame:SetScript("OnUpdate", ImportStep)
    Msg(string.format("%s: Import läuft ...", ProfLabel(key)))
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
    local status, have = RB:AddCustom(id, cat, kind, name or tostring(id), OwnName())
    if status == "new" then
        SendMeta({ id }, "GUILD")
    elseif status == "conflict" or (status == "exists" and have ~= cat) then
        Msg("Diese ID gehört schon zu einem anderen Eintrag (" .. ProfLabel(have) .. "). Es wurde nichts hinzugefügt.")
        return false
    elseif status ~= "exists" then
        Msg("Das Rezept konnte nicht hinzugefügt werden.")
        return false
    end
    RB:SetKnown(id, true)
    Msg(string.format("%s: %s ist jetzt %s und für dich aktiviert.", ProfLabel(cat), name or tostring(id),
        status == "new" and "neu in der Datenbank" or "schon in der Datenbank"))
    WarnTooMany()
    ShowMineOf(cat)
    RefreshList()
    return true
end

-- Shift+Klick auf Rezepte fügt den Link ins aktive Linkfeld ein
local function InstallLinkHook()
    if type(hooksecurefunc) ~= "function" then
        return
    end
    local function Insert(text)
        if linkBox and type(text) == "string" and linkBox:HasFocus() and not (linkBox:GetText() or ""):find(text, 1, true) then
            linkBox:Insert(text)
        end
    end
    if type(ChatEdit_InsertLink) == "function" then
        pcall(hooksecurefunc, "ChatEdit_InsertLink", Insert)
    end
    if type(ChatFrameUtil) == "table" and type(ChatFrameUtil.InsertLink) == "function" then
        pcall(hooksecurefunc, ChatFrameUtil, "InsertLink", Insert)
    end
end

-- Nachgeladene Gegenstandsnamen: Liste kurz danach aktualisieren
do
    local f = CreateFrame("Frame")
    pcall(f.RegisterEvent, f, "GET_ITEM_INFO_RECEIVED")
    local wait
    -- Der Takt läuft nur, solange ein Nachladen aussteht
    local function Tick(self, elapsed)
        if wait then
            wait = wait - (elapsed or 0)
            if wait <= 0 then
                wait = nil
                self:SetScript("OnUpdate", nil)
                if rootFrame and rootFrame:IsVisible() then
                    RefreshList()
                end
            end
        else
            self:SetScript("OnUpdate", nil)
        end
    end
    f:SetScript("OnEvent", function(self)
        if namesPending and rootFrame and rootFrame:IsVisible() then
            wait = 0.6
            self:SetScript("OnUpdate", Tick)
        end
    end)
end

local function Build(parent)
    rootFrame = parent

    -- Handwerker-Filter gilt nur für den aktuellen Besuch: beim Verlassen des Rezeptbuchs entfernen.
    parent:HookScript("OnHide", function()
        crafterFilter = nil
        manageMode = false -- Verwalten wird beim Verlassen des Rezeptbuchs geschlossen
        if linkBox then
            linkBox:SetText("")
            linkBox:ClearFocus()
        end
    end)

    -- Suche und Filter
    local searchLabel = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    searchLabel:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -5)
    searchLabel:SetText("Suche:")
    searchLabel:SetTextColor(0.87, 0.89, 0.83)

    searchBox = CreateFrame("EditBox", "AeternumRecipeBookSearchBox", parent, "InputBoxTemplate")
    searchBox:SetSize(160, 24)
    searchBox:SetPoint("LEFT", searchLabel, "RIGHT", 8, 0)
    searchBox:SetAutoFocus(false)
    searchBox:SetMaxLetters(50)
    searchBox:SetScript("OnTextChanged", function(self)
        searchQuery = self:GetText() or ""
        RefreshList()
    end)
    searchBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)

    -- Berufe (inkl. NPC) als Auswahlfeld direkt neben dem Suchfeld
    profDropdown = ns.UI:CreateDropdown(parent, 170, "Beruf wählen", selectedCategory, function()
        local opts = {}
        for _, cat in ipairs(CATEGORIES) do
            local meta = type(ns.ProfessionMeta) == "table" and ns.ProfessionMeta[cat.key] or nil
            opts[#opts + 1] = { key = cat.key, all = (cat.key == "all"), label = cat.label, icon = cat.icon or (meta and meta.icon) or QUESTION }
        end
        return opts
    end, function(key)
        if not key then
            return
        end
        selectedCategory = key
        if scrollFrame then
            scrollFrame:SetVerticalScroll(0)
        end
        RefreshList()
    end, true)
    profDropdown:SetPoint("LEFT", searchBox, "RIGHT", 10, 0)

    onlyMineBtn = MakeFlatButton(parent, "Nur meine", 90)
    onlyMineBtn:SetPoint("LEFT", profDropdown, "RIGHT", 8, 0)
    onlyMineBtn:SetScript("OnClick", function()
        if not RB:HasProfessionIn(selectedCategory) then
            return
        end
        onlyMine = not onlyMine
        RefreshList()
    end)

    manageBtn = MakeFlatButton(parent, "Verwalten", 90)
    manageBtn:SetPoint("LEFT", onlyMineBtn, "RIGHT", 6, 0)
    manageBtn:SetScript("OnClick", function()
        if not RB:HasProfessionIn(selectedCategory) then
            return
        end
        manageMode = not manageMode
        if manageMode then
            -- beim Verwalten Handwerker-Filter und Suche zurücksetzen ("Nur meine" bleibt)
            crafterFilter = nil
            searchQuery = ""
            searchBox:SetText("")
            searchBox:ClearFocus()
        end
        RefreshList()
    end)
    manageBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Handwerker können hier ihre Rezepte aktivieren, die andere Spieler sehen sollen.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    manageBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    showAllBtn = MakeFlatButton(parent, "Alle anzeigen", 100)
    showAllBtn:SetPoint("LEFT", manageBtn, "RIGHT", 6, 0)
    StyleFlat(showAllBtn, false)
    showAllBtn:SetScript("OnClick", function()
        crafterFilter = nil
        onlyMine = false
        searchQuery = ""
        searchBox:SetText("")
        searchBox:ClearFocus()
        if scrollFrame then
            scrollFrame:SetVerticalScroll(0)
        end
        RefreshList()
    end)

    -- Info-Icon ganz rechts in der Filterzeile
    local infoBtn = CreateFrame("Button", nil, parent)
    infoBtn:SetSize(22, 22)
    infoBtn:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -2, -4)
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
            bgFile = WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        infoPanel:SetBackdropColor(0.09, 0.11, 0.10, 0.98)
        infoPanel:SetBackdropBorderColor(0.49, 0.54, 0.47, 1)
    end
    infoPanel:Hide()
    local infoTitle = infoPanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    infoTitle:SetPoint("TOPLEFT", infoPanel, "TOPLEFT", 16, -14)
    infoTitle:SetText("Rezeptbuch")
    infoTitle:SetTextColor(0.72, 0.77, 0.63)
    local infoText = infoPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    infoText:SetPoint("TOPLEFT", infoTitle, "BOTTOMLEFT", 0, -10)
    infoText:SetWidth(408)
    infoText:SetJustifyH("LEFT")
    infoText:SetSpacing(3)
    infoText:SetText(table.concat({
        "Hier siehst du alle Rezepte der Berufe, die in Forever wichtig sind.",
        "",
        "• Über „Verwalten“ markierst du, welche Rezepte du selbst kannst. Andere Spieler sehen nur die Rezepte, die du hier aktivierst.",
        "• Fehlt ein Rezept, kannst du es unter „Verwalten“ aus deinem Berufefenster importieren oder per Rezeptlink hinzufügen. Jedes Rezept steht nur einmal in der Datenbank.",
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
    hintLine = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    hintLine:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -37)
    hintLine:SetPoint("RIGHT", parent, "RIGHT", -4, 0)
    hintLine:SetJustifyH("LEFT")
    hintLine:SetWordWrap(false)
    hintLine:SetTextColor(0.72, 0.77, 0.63)
    hintLine:SetText("Handwerker können die Rezepte, die andere Spieler sehen sollen, über „Verwalten“ aktivieren.")

    -- Im Verwalten-Modus: fehlende Rezepte hinzufügen
    addBar = CreateFrame("Frame", nil, parent)
    addBar:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -34)
    addBar:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    addBar:SetHeight(24)
    addBar:Hide()
    local importBtn = MakeFlatButton(addBar, "Aus Berufefenster importieren", 200)
    StyleAction(importBtn)
    importBtn:SetPoint("LEFT", addBar, "LEFT", 0, 0)
    importBtn:SetScript("OnClick", ImportFromWindow)
    importBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Rezepte aus dem Berufefenster", 1, 0.82, 0)
        GameTooltip:AddLine("Öffne dein Berufefenster (z. B. Verzauberkunst) und klicke hier. Alle sichtbaren Rezepte kommen in die Datenbank, falls sie fehlen, und werden für dich aktiviert.", 0.85, 0.85, 0.80, true)
        GameTooltip:Show()
    end)
    importBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    local orLabel = addBar:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    orLabel:SetPoint("LEFT", importBtn, "RIGHT", 14, 0)
    orLabel:SetText("oder Rezeptlink:")
    orLabel:SetTextColor(0.72, 0.77, 0.63)
    linkBox = CreateFrame("EditBox", "AeternumRecipeBookLinkBox", addBar, "InputBoxTemplate")
    linkBox:SetSize(190, 24)
    linkBox:SetPoint("LEFT", orLabel, "RIGHT", 12, 0)
    linkBox:SetAutoFocus(false)
    linkBox:SetMaxLetters(400)
    linkBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    local addBtn = MakeFlatButton(addBar, "Hinzufügen", 90)
    StyleAction(addBtn)
    addBtn:SetPoint("LEFT", linkBox, "RIGHT", 6, 0)
    local function SubmitLink()
        if AddFromLink(linkBox:GetText() or "") then
            linkBox:SetText("")
            linkBox:ClearFocus()
        end
    end
    addBtn:SetScript("OnClick", SubmitLink)
    linkBox:SetScript("OnEnterPressed", SubmitLink)
    linkBox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Rezeptlink", 1, 0.82, 0)
        GameTooltip:AddLine("Feld anklicken, dann mit Shift auf ein Rezept klicken (Berufefenster oder Chat). Der Beruf wird oben im Dropdown gewählt.", 0.85, 0.85, 0.80, true)
        GameTooltip:Show()
    end)
    linkBox:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    InstallLinkHook()

    -- Liste
    local listPanel = MakePanel(parent)
    listPanel:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -58)
    listPanel:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

    scrollFrame = CreateFrame("ScrollFrame", "AeternumRecipeBookScrollFrame", listPanel, "UIPanelScrollFrameTemplate")
    local headerRow = CreateFrame("Frame", nil, listPanel)
    headerRow:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 6, -6)
    headerRow:SetPoint("TOPRIGHT", listPanel, "TOPRIGHT", -28, -6)
    headerRow:SetHeight(26)

    local headerLine = headerRow:CreateTexture(nil, "BORDER")
    headerLine:SetTexture(WHITE)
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

    headerName = headerRow:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    headerName:SetPoint("LEFT", headerRow, "LEFT", 10, 0)
    headerName:SetText("Rezept")
    headerName:SetTextColor(0.72, 0.77, 0.63)

    headerRowFrame = headerRow
    headerCrafters = headerRow:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    headerCrafters:SetPoint("RIGHT", headerRow, "RIGHT", -12, 0)
    headerCrafters:SetText("Handwerker")
    headerCrafters:SetTextColor(0.72, 0.77, 0.63)

    headerProf = headerRow:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    headerProf:SetPoint("RIGHT", headerRow, "RIGHT", -218, 0)
    headerProf:SetWidth(140)
    headerProf:SetJustifyH("RIGHT")
    headerProf:SetText("Beruf")
    headerProf:SetTextColor(0.72, 0.77, 0.63)
    headerProf:Hide()

    headerZone = headerRow:CreateFontString(nil, "ARTWORK", "GameFontNormal")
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
        local nextScroll = current - (delta * ROW_H * 3)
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

    emptyText = listPanel:CreateFontString(nil, "ARTWORK", "GameFontDisable")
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
    crafterFilter = nil
    onlyMine = false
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
    crafterFilter = name
    onlyMine = (name == OwnName())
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
