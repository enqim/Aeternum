local _, ns = ...

-- Support: Gespräche zwischen Gildenmitgliedern und der Gildenleitung (wie ein Postfach).
-- Jeder kann eine Nachricht schreiben und wählen, wer sie lesen darf (alle Berechtigten oder ein einzelner
-- Gildenrang). Lesen und antworten können der Verfasser sowie die gewählten Ränge; der Gildenmeister sieht alle Gespräche.

local MODULE_ID = "feedback"
local MSG = "FB"
local WHITE = "Interface\\Buttons\\WHITE8x8"
local RECIPIENT_RANKS = { ["Gildenmeister"] = true, ["Offizier"] = true, ["Raid-Lead"] = true, ["Gildenbanker"] = true }
-- Wer die Nachricht lesen darf (vom Absender gewählt): A = alle Berechtigten, sonst ein einzelner Gildenrang
local TARGETS = {
    { key = "A", label = "Alle Berechtigten" },
    { key = "G", label = "Nur Gildenmeister", rank = "Gildenmeister" },
    { key = "O", label = "Nur Offiziere", rank = "Offizier" },
    { key = "R", label = "Nur Raid-Lead", rank = "Raid-Lead" },
    { key = "B", label = "Nur Gildenbanker", rank = "Gildenbanker" },
}
local TARGET_BY_KEY = {}
for _, tg in ipairs(TARGETS) do
    TARGET_BY_KEY[tg.key] = tg
end
local MAX_TITLE = 60
local MAX_TEXT = 600
local CHUNK_BYTES = 140
local MAX_CHUNKS = 14
local KEEP_SECONDS = 90 * 86400
local OUT_KEEP_SECONDS = 30 * 86400
local SEND_COOLDOWN = 30
local REPLY_COOLDOWN = 5
local ROW_H = 44
local ID_CHARS = "abcdefghijklmnopqrstuvwxyz0123456789"
local INFO_TEXT = "Du hast einen Wunsch, ein Problem oder Kritik zum Addon oder zur Gilde? Schreib es uns hier. Du entscheidest selbst, wer es lesen darf: alle Berechtigten (Gildenmeister, Offiziere, Raid-Lead, Gildenbanker) oder nur ein einzelner Rang. Der Gildenmeister kann immer mitlesen.\n|cffe8665aWirklich Vertrauliches schick uns lieber per Ingame-Post, Flüstern oder Discord.|r"

ns.Feedback = ns.Feedback or {}
local FB = ns.Feedback

local partial = {}
local dataVer = 0 -- zählt jede Änderung an den Nachrichten (für den Zwischenspeicher der Gespräche)
local cache = {}
local lastSendAt = 0
local startupDone = false
local ui = {}

-- ---------------------------------------------------------------------------------------------
-- Hilfen
-- ---------------------------------------------------------------------------------------------

local function Now()
    return type(time) == "function" and time() or 0
end

local function OwnName()
    return ns:StripRealm(ns:GetOwnName() or "")
end

local function IsAuthorized(name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    if type(ns.TestLeaders) == "table" and ns.TestLeaders[name] then
        return true
    end
    local s = ns:GetRoster(30)
    if not s or not s.loaded then
        return false
    end
    local rank, index = s.rank[name], s.rankIndex[name]
    return index == 0 or (rank ~= nil and RECIPIENT_RANKS[rank] == true)
end

-- Gildenmeister (Rang 0); Testleiter zählen mit
local function IsGuildMaster(name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    if type(ns.TestLeaders) == "table" and ns.TestLeaders[name] then
        return true
    end
    local s = ns:GetRoster(30)
    return s and s.loaded and s.rankIndex[name] == 0 or false
end

-- Kurzname der Empfängergruppe ("Nur Offiziere" -> "Offiziere")
local function TargetShort(to)
    local tg = TARGET_BY_KEY[to or "A"]
    if not tg then
        return "?"
    end
    return tg.rank and (tg.label:gsub("^Nur ", "")) or "Alle Berechtigten"
end

-- Gehört dieser Spieler zur gewählten Empfängergruppe? Der Gildenmeister sieht alle Gespräche, Testleiter ebenso.
local function CanSee(name, to)
    if not IsAuthorized(name) then
        return false
    end
    if IsGuildMaster(name) then
        return TARGET_BY_KEY[to or "A"] ~= nil
    end
    local tg = TARGET_BY_KEY[to or "A"]
    if not tg then
        return false
    end
    if not tg.rank or (type(ns.TestLeaders) == "table" and ns.TestLeaders[name]) then
        return true
    end
    local s = ns:GetRoster(30)
    if not s or not s.loaded then
        return false
    end
    if tg.rank == "Gildenmeister" and s.rankIndex[name] == 0 then
        return true
    end
    return s.rank[name] == tg.rank
end

-- Eine Nachricht sehen der Absender, der Verfasser des Gesprächs und die gewählte Empfängergruppe
local function Visible(name, m)
    if type(name) ~= "string" or name == "" then
        return false
    end
    if name == m.by or name == m.au then
        return true
    end
    return CanSee(name, m.to)
end

local function DB()
    if type(AeternumDB) ~= "table" then
        return nil
    end
    local d = AeternumDB.feedback
    if type(d) ~= "table" then
        d = {}
        AeternumDB.feedback = d
    end
    d.msgs = type(d.msgs) == "table" and d.msgs or {}
    d.del = type(d.del) == "table" and d.del or {}
    d.out = type(d.out) == "table" and d.out or {}
    d.delth = type(d.delth) == "table" and d.delth or {}
    return d
end

-- Name in Klassenfarbe, dahinter der aktuelle Gildenrang
local function NameMarkup(name)
    local s = ns:GetRoster(30)
    local r, g, b = 0.75, 0.78, 0.70
    local rank
    if s and s.loaded then
        if s.class and s.class[name] then
            r, g, b = ns:GetClassColor(s.class[name], s.classLocal and s.classLocal[name])
        end
        rank = s.rank and s.rank[name]
    end
    local out = string.format("|cff%02x%02x%02x%s|r", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5), name)
    if type(rank) == "string" and rank ~= "" then
        out = out .. " |cff9aa28e(" .. rank .. ")|r"
    end
    return out
end

local function TrimChars(str, maxChars)
    local count, pos, len = 0, 1, #str
    while pos <= len do
        local b = string.byte(str, pos)
        local cl = 1
        if b >= 0xF0 then cl = 4 elseif b >= 0xE0 then cl = 3 elseif b >= 0xC0 then cl = 2 end
        count = count + 1
        if count > maxChars then
            return str:sub(1, pos - 1)
        end
        pos = pos + cl
    end
    return str
end

local function CleanTitle(s)
    s = tostring(s or ""):gsub("[|~%c]", " ")
    s = s:match("^%s*(.-)%s*$") or ""
    return TrimChars(s, MAX_TITLE)
end

-- Text: Zeilenumbrüche bleiben erhalten, alles andere Störende fällt weg
local function CleanText(s)
    s = tostring(s or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    s = s:gsub("[%c]", function(c) return c == "\n" and c or " " end)
    s = s:gsub("|", " "):gsub("~", "-")
    s = s:match("^%s*(.-)%s*$") or ""
    return TrimChars(s, MAX_TEXT)
end

local function SplitUTF8(str, maxBytes)
    local out, pos, len = {}, 1, #str
    while pos <= len do
        local stop = math.min(len, pos + maxBytes - 1)
        while stop < len and stop > pos do
            local nb = string.byte(str, stop + 1)
            if nb and nb >= 0x80 and nb < 0xC0 then
                stop = stop - 1
            else
                break
            end
        end
        out[#out + 1] = str:sub(pos, stop)
        pos = stop + 1
    end
    if #out == 0 then
        out[1] = ""
    end
    return out
end

local function NewId()
    local t = {}
    for i = 1, 8 do
        local k = math.random(1, #ID_CHARS)
        t[i] = ID_CHARS:sub(k, k)
    end
    return table.concat(t)
end

local function Enqueue(body, channel, target)
    if ns.Sync and ns.Sync.Enqueue then
        ns.Sync:Enqueue(MSG .. "|" .. body, channel, target)
    end
end

local function SendChunks(m, channel, target)
    local payload = m.title .. "~" .. m.text:gsub("\n", "~")
    local chunks = SplitUTF8(payload, CHUNK_BYTES)
    for i, c in ipairs(chunks) do
        Enqueue(table.concat({ "M", m.id, m.by, m.au, m.th, m.to, m.t, i, #chunks, c }, "|"), channel, target)
    end
end

-- Gespräche: alle für mich sichtbaren Nachrichten, nach Gespräch (th) gruppiert, neueste zuerst
local function Dirty()
    dataVer = dataVer + 1
end

local function Threads()
    local d = DB()
    local list = {}
    if not d then
        return list
    end
    local own = OwnName()
    -- unverändert seit dem letzten Aufbau (gleiche Daten, gleicher Spieler, gleiche Gildenliste): Ergebnis wiederverwenden
    local rv = ns.rosterVersion or 0
    if cache.list and cache.d == d and cache.own == own and cache.dv == dataVer and cache.rv == rv then
        return cache.list
    end
    local map = {}
    for _, m in pairs(d.msgs) do
        if Visible(own, m) then
            local th = m.th or m.id
            local t = map[th]
            if not t then
                t = { th = th, msgs = {}, unread = 0, last = 0 }
                map[th] = t
                list[#list + 1] = t
            end
            t.msgs[#t.msgs + 1] = m
            if not m.read and m.by ~= own then
                t.unread = t.unread + 1
            end
            if (m.t or 0) > t.last then
                t.last = m.t or 0
            end
        end
    end
    for _, t in ipairs(list) do
        table.sort(t.msgs, function(a, b)
            if (a.t or 0) ~= (b.t or 0) then
                return (a.t or 0) < (b.t or 0)
            end
            return a.id < b.id
        end)
        local first = t.msgs[1]
        t.title = first.title
        t.au = first.au or first.by
        t.to = first.to or "A"
    end
    table.sort(list, function(a, b)
        if a.last ~= b.last then
            return a.last > b.last
        end
        return a.th > b.th
    end)
    cache.list, cache.d, cache.own, cache.dv, cache.rv = list, d, own, dataVer, rv
    return list
end

local function Unread()
    local n = 0
    for _, t in ipairs(Threads()) do
        n = n + t.unread
    end
    return n
end

-- Anzahl der Gespräche (Tickets), die du lesen kannst (für die Anzeige im Menü)
local function Count()
    return #Threads()
end

local function UpdateBadge()
    if ns.UI and ns.UI.SetMinimapBadge then
        ns.UI:SetMinimapBadge(Count())
    end
end

local function Changed()
    Dirty()
    UpdateBadge()
    -- Liste nur neu zeichnen, wenn der Reiter offen ist; sonst beim nächsten Öffnen (OnShow)
    if ui.Refresh and ui.parent and ui.parent:IsVisible() then
        ui.Refresh()
    end
    if ns.UI and ns.UI.RefreshTabVisibility then
        ns.UI:RefreshTabVisibility()
    end
end

local function Purge()
    local d = DB()
    if not d then
        return
    end
    local limit = Now() - KEEP_SECONDS
    Dirty()
    for id, m in pairs(d.msgs) do
        if (m.t or 0) < limit then
            d.msgs[id] = nil
        end
    end
    for id, dt in pairs(d.del) do
        if (tonumber(dt) or 0) < limit then
            d.del[id] = nil
        end
    end
    for th, info in pairs(d.delth) do
        if (tonumber(info.t) or 0) < limit then
            d.delth[th] = nil
        end
    end
    for id, o in pairs(d.out) do
        if (o.t or 0) < Now() - OUT_KEEP_SECONDS then
            d.out[id] = nil
        end
    end
end

-- ---------------------------------------------------------------------------------------------
-- Senden, Löschen
-- ---------------------------------------------------------------------------------------------

-- Neues Gespräch (th == nil) oder Antwort in einem bestehenden Gespräch
local function Post(th, au, to, titleRaw, textRaw, cooldown)
    local d = DB()
    local own = OwnName()
    if not d or own == "" then
        return false, "Nachricht konnte nicht gesendet werden."
    end
    to = TARGET_BY_KEY[to or "A"] and (to or "A") or "A"
    local title, text = CleanTitle(titleRaw), CleanText(textRaw)
    if title == "" then
        return false, "Gib bitte einen Titel ein."
    end
    if text == "" then
        return false, "Schreib bitte eine Nachricht."
    end
    local snap = ns:GetRoster(30)
    if snap and snap.loaded and not ns:IsGuildMember(own) then
        return false, "Nur Gildenmitglieder können Nachrichten senden."
    end
    local t = Now()
    if t - lastSendAt < cooldown then
        return false, "Warte kurz, bevor du die nächste Nachricht sendest."
    end
    lastSendAt = t

    local id = NewId()
    local m = { id = id, by = own, au = au or own, th = th or id, to = to, t = t, title = title, text = text }
    Dirty()
    d.msgs[id] = { id = id, by = own, au = m.au, th = m.th, to = to, t = t, title = title, text = text, read = true }
    d.out[id] = { id = id, by = own, au = m.au, th = m.th, to = to, t = t, title = title, text = text, acked = false }
    SendChunks(m, "GUILD")
    Changed()
    return true, nil, m.th
end

function FB.Send(titleRaw, textRaw, to)
    return Post(nil, nil, to, titleRaw, textRaw, SEND_COOLDOWN)
end

function FB.Reply(th, textRaw)
    for _, t in ipairs(Threads()) do
        if t.th == th then
            return Post(t.th, t.au, t.to, t.title, textRaw, REPLY_COOLDOWN)
        end
    end
    return false, "Das Gespräch gibt es nicht mehr."
end

-- Teilnehmer eines Gesprächs: Verfasser und gewählte Empfängergruppe
local function IsParticipant(name, au, to)
    return type(name) == "string" and name ~= "" and (name == au or CanSee(name, to))
end

-- Gespräch bei diesem Spieler entfernen und merken, damit es nicht wiederkommt
local function ApplyDelete(th, au, to, dt)
    local d = DB()
    if not d then
        return
    end
    Dirty()
    d.delth[th] = { t = dt, au = au, to = to }
    for id, m in pairs(d.msgs) do
        if (m.th or m.id) == th and (m.t or 0) <= dt then
            d.msgs[id] = nil
            d.del[id] = dt
        end
    end
    for id, o in pairs(d.out) do
        if (o.th or o.id) == th and (o.t or 0) <= dt then
            d.out[id] = nil
        end
    end
    for id, p in pairs(partial) do
        if p.th == th then
            partial[id] = nil
        end
    end
end

-- Löscht das Gespräch für alle Teilnehmer; nur die Empfängergruppe (Berechtigte) darf das
function FB.DeleteThread(th)
    for _, t in ipairs(Threads()) do
        if t.th == th and CanSee(OwnName(), t.to) then
            local dt = Now()
            ApplyDelete(th, t.au, t.to, dt)
            Enqueue(table.concat({ "D", th, t.au, t.to, dt }, "|"), "GUILD")
            Changed()
            return
        end
    end
end

-- ---------------------------------------------------------------------------------------------
-- Empfangen
-- ---------------------------------------------------------------------------------------------

local function Complete(p, from)
    local title, rest = p.payload:match("^([^~]*)~(.*)$")
    if not title then
        return
    end
    title = CleanTitle(title)
    local text = CleanText((rest:gsub("~", "\n")))
    if title == "" or text == "" then
        return
    end
    local d = DB()
    if not d or d.del[p.id] then
        return
    end
    local gone = d.delth[p.th]
    if gone and p.t <= (tonumber(gone.t) or 0) then
        return
    end
    local isNew = d.msgs[p.id] == nil
    if isNew then
        Dirty()
        d.msgs[p.id] = { id = p.id, by = p.by, au = p.au, th = p.th, to = p.to, t = p.t, title = title, text = text, read = false }
    end
    -- Absender bekommt eine Bestätigung
    if from == p.by then
        Enqueue("A|" .. p.id, "WHISPER", p.by)
    end
    if isNew then
        Changed()
    end
end

local function SendHello()
    local d = DB()
    if not d then
        return
    end
    local tm = 0
    for _, m in pairs(d.msgs) do
        tm = math.max(tm, m.t or 0)
    end
    local td = 0
    for _, info in pairs(d.delth) do
        td = math.max(td, tonumber(info.t) or 0)
    end
    Enqueue("H|" .. tm .. "|" .. td, "GUILD")
end

local function ResendOutbox(channel, target, maxCount)
    local d = DB()
    if not d then
        return
    end
    local list = {}
    for _, o in pairs(d.out) do
        if not o.acked and o.title and o.text and o.by == OwnName() and (channel ~= "WHISPER" or Visible(target, o)) then
            list[#list + 1] = o
        end
    end
    table.sort(list, function(a, b) return a.t < b.t end)
    for i, o in ipairs(list) do
        if maxCount and i > maxCount then
            break
        end
        SendChunks(o, channel, target)
    end
end

local function AnswerHello(requester, tm, td)
    local d = DB()
    if not d then
        return
    end
    ResendOutbox("WHISPER", requester, 5)
    local list = {}
    for _, m in pairs(d.msgs) do
        if (m.t or 0) > tm and m.by ~= requester and Visible(requester, m) then
            list[#list + 1] = m
        end
    end
    table.sort(list, function(a, b) return (a.t or 0) > (b.t or 0) end)
    for i, m in ipairs(list) do
        if i > 15 then
            break
        end
        SendChunks({ id = m.id, by = m.by, au = m.au or m.by, th = m.th or m.id, to = m.to or "A", t = m.t, title = m.title, text = m.text }, "WHISPER", requester)
    end
    local dels = 0
    for th, info in pairs(d.delth) do
        if (tonumber(info.t) or 0) > td and dels < 40 and IsParticipant(requester, info.au, info.to) then
            Enqueue(table.concat({ "D", th, info.au, info.to, info.t }, "|"), "WHISPER", requester)
            dels = dels + 1
        end
    end
end

local function OnMessage(parts, channel, shortSender)
    local op = parts[2]
    local from = ns:ResolveGuildMemberName(shortSender) or shortSender
    local own = OwnName()
    local d = DB()
    if not d or own == "" then
        return
    end

    if op == "M" then
        local id, by, au, th, to = parts[3], parts[4], parts[5], parts[6], parts[7]
        local t, i, n = tonumber(parts[8]), tonumber(parts[9]), tonumber(parts[10])
        local data = parts[11] or ""
        local function IdOk(v) return type(v) == "string" and #v == 8 and v:match("^[a-z0-9]+$") ~= nil end
        local function NameOk(v) return type(v) == "string" and v ~= "" and #v <= 40 end
        if not IdOk(id) or not IdOk(th) or not NameOk(by) or not NameOk(au) or not TARGET_BY_KEY[to or ""] then
            return
        end
        if not t or not i or not n or n < 1 or n > MAX_CHUNKS or i < 1 or i > n then
            return
        end
        -- Gesprächsaufbau prüfen: Beginn vom Verfasser, Antworten nur von Verfasser oder Empfängergruppe
        if th == id then
            if au ~= by then
                return
            end
        elseif by ~= au and not CanSee(by, to) then
            return
        end
        -- direkt vom Absender oder weitergeleitet von einem Berechtigten
        if by ~= from and not IsAuthorized(from) then
            return
        end
        if not Visible(own, { by = by, au = au, to = to }) then
            return
        end
        local gone = d.delth[th]
        if gone and t <= (tonumber(gone.t) or 0) then
            return
        end
        if d.del[id] or d.msgs[id] then
            if by == from then
                Enqueue("A|" .. id, "WHISPER", by)
            end
            return
        end
        local p = partial[id]
        if not p then
            local count = 0
            for _ in pairs(partial) do
                count = count + 1
            end
            if count >= 40 then
                partial = {}
            end
            p = { id = id, by = by, au = au, th = th, to = to, t = math.min(t, Now()), n = n, parts = {}, got = 0 }
            partial[id] = p
        end
        if p.n ~= n or p.by ~= by or p.au ~= au or p.th ~= th or p.to ~= to or p.parts[i] then
            return
        end
        p.parts[i] = data
        p.got = p.got + 1
        if p.got == p.n then
            partial[id] = nil
            p.payload = table.concat(p.parts)
            Complete(p, from)
        end
    elseif op == "A" then
        local o = d.out[parts[3] or ""]
        if o and from ~= own and Visible(from, { by = own, au = o.au, to = o.to }) then
            o.acked = true
        end
    elseif op == "H" then
        local tm, td = tonumber(parts[3]) or 0, tonumber(parts[4]) or 0
        ns.Sync:After(1 + math.random() * 4, function()
            AnswerHello(from, tm, td)
        end)
    elseif op == "D" then
        local th, au, to, dt = parts[3], parts[4], parts[5], tonumber(parts[6])
        if type(th) == "string" and #th == 8 and type(au) == "string" and au ~= "" and TARGET_BY_KEY[to or ""] and dt
            and CanSee(from, to) and IsParticipant(own, au, to) then
            ApplyDelete(th, au, to, math.min(dt, Now()))
            Changed()
        end
    end
end

if ns.Sync and type(ns.Sync.RegisterHandler) == "function" then
    ns.Sync:RegisterHandler(MSG, OnMessage)
end

-- Beim Start: nach Neuem fragen, eigene unbestätigte Nachrichten erneut senden
local function Startup()
    if startupDone then
        return
    end
    local s = ns:GetRoster(30)
    if not s or not s.loaded then
        return
    end
    startupDone = true
    Purge()
    ns.Sync:After(8, function()
        SendHello()
        ResendOutbox("GUILD", nil, 5)
    end)
end

-- ---------------------------------------------------------------------------------------------
-- Schreiben-Fenster
-- ---------------------------------------------------------------------------------------------

local function Backdrop(f, r, g, b, a)
    if type(f.SetBackdrop) == "function" then
        f:SetBackdrop({
            bgFile = WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        f:SetBackdropColor(r, g, b, a)
        f:SetBackdropBorderColor(0.49, 0.54, 0.47, 1)
    end
end

local compose
local function BuildCompose()
    local f = CreateFrame("Frame", "AeternumFeedbackCompose", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(440, 436)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(30)
    -- kein SetToplevel: sonst liegt das Fenster beim Anklicken über der Dropdown-Liste
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    Backdrop(f, 0.09, 0.11, 0.10, 0.98)

    local head = CreateFrame("Frame", nil, f)
    head:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -8)
    head:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -8)
    head:SetHeight(32)
    head.bg = head:CreateTexture(nil, "BACKGROUND")
    head.bg:SetTexture(WHITE)
    head.bg:SetVertexColor(0.11, 0.13, 0.13, 1)
    head.bg:SetAllPoints(head)
    head.line = head:CreateTexture(nil, "BORDER")
    head.line:SetTexture(WHITE)
    head.line:SetVertexColor(0.72, 0.77, 0.63, 0.55)
    head.line:SetHeight(ns:PixelSize(head.line))
    head.line:SetPoint("BOTTOMLEFT")
    head.line:SetPoint("BOTTOMRIGHT")
    head.logo = head:CreateTexture(nil, "ARTWORK")
    head.logo:SetSize(24, 24)
    head.logo:SetPoint("LEFT", head, "LEFT", 8, 0)
    head.logo:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Logo.tga")
    head.name = head:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    head.name:SetPoint("LEFT", head.logo, "RIGHT", 8, 0)
    head.name:SetText("Aeternum")
    ns:SetScaledFont(head.name, 16, "OUTLINE")
    head.name:SetTextColor(0.93, 0.94, 0.89)
    head.guild = head:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    head.guild:SetPoint("BOTTOMLEFT", head.name, "BOTTOMRIGHT", 5, 1)
    head.guild:SetText("– " .. (ns.GUILD_NAME or ""))
    head.guild:SetTextColor(0.66, 0.70, 0.58)
    head:EnableMouse(true)
    head:RegisterForDrag("LeftButton")
    head:SetScript("OnDragStart", function() f:StartMoving() end)
    head:SetScript("OnDragStop", function() f:StopMovingOrSizing() end)

    local heading = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    heading:SetPoint("TOP", f, "TOP", 0, -52)
    heading:SetText("Support")
    ns.UI:SetActiveColor(heading)

    local sub = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    sub:SetWidth(400)
    sub:SetWordWrap(false)
    sub:SetPoint("TOP", heading, "BOTTOM", 0, -4)
    sub:SetTextColor(0.75, 0.78, 0.70)
    sub:SetText("Sag uns, was dir auf dem Herzen liegt")

    local tl = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    tl:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -100)
    tl:SetTextColor(0.72, 0.77, 0.63)
    tl:SetText("Titel")
    f.title = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    f.title:SetAutoFocus(false)
    f.title:SetSize(396, 22)
    f.title:SetPoint("TOPLEFT", tl, "BOTTOMLEFT", 6, -4)
    f.title:SetMaxLetters(MAX_TITLE)

    local ml = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    ml:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -158)
    ml:SetTextColor(0.72, 0.77, 0.63)
    ml:SetText("Nachricht")

    local boxFrame = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
    boxFrame:SetPoint("TOPLEFT", ml, "BOTTOMLEFT", 0, -4)
    boxFrame:SetSize(404, 112)
    Backdrop(boxFrame, 0.05, 0.06, 0.06, 1)
    local sf = CreateFrame("ScrollFrame", "AeternumFeedbackComposeScroll", boxFrame, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", boxFrame, "TOPLEFT", 6, -6)
    sf:SetPoint("BOTTOMRIGHT", boxFrame, "BOTTOMRIGHT", -26, 6)
    f.body = CreateFrame("EditBox", nil, sf)
    f.body:SetMultiLine(true)
    f.body:SetAutoFocus(false)
    f.body:SetFontObject(ChatFontNormal or AeternumGameFontHighlight)
    f.body:SetWidth(368)
    f.body:SetHeight(100)
    f.body:SetMaxLetters(MAX_TEXT)
    sf:SetScrollChild(f.body)
    sf:EnableMouse(true)
    sf:SetScript("OnMouseDown", function() f.body:SetFocus() end)
    f.body:SetScript("OnCursorChanged", function(self, _, y, _, h)
        local cur = sf:GetVerticalScroll() or 0
        local top, bottom = -y, -y + h
        if type(top) ~= "number" or type(bottom) ~= "number" then
            return
        end
        if top < cur then
            sf:SetVerticalScroll(top)
        elseif bottom > cur + (sf:GetHeight() or 0) then
            sf:SetVerticalScroll(bottom - (sf:GetHeight() or 0))
        end
    end)
    f.body:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    f.title:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    f.title:SetScript("OnEnterPressed", function() f.body:SetFocus() end)

    local rl = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    rl:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -302)
    rl:SetTextColor(0.72, 0.77, 0.63)
    rl:SetText("Lesen dürfen")
    f.target = "A"
    f.heading, f.sub, f.tl, f.ml, f.rl = heading, sub, tl, ml, rl
    f.drop = ns.UI:CreateDropdown(f, 260, "Alle Berechtigten", "A", function()
        local out = {}
        for _, tg in ipairs(TARGETS) do
            out[#out + 1] = { key = tg.key, label = tg.label, r = 1, g = 1, b = 1 }
        end
        return out
    end, function(key)
        f.target = key or "A"
    end, true)
    f.drop:SetPoint("LEFT", rl, "RIGHT", 14, 0)

    local hint = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    hint:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -338)
    hint:SetWidth(400)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(true)
    hint:SetTextColor(0.91, 0.40, 0.35)
    hint:SetText("Wirklich Vertrauliches schick uns lieber per Ingame-Post, Flüstern oder Discord.")

    f.hint = hint
    f.err = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    f.err:SetPoint("BOTTOM", f, "BOTTOM", 0, 54)
    f.err:SetTextColor(0.90, 0.45, 0.40)
    local clear = function() f.err:SetText("") end
    f.title:SetScript("OnTextChanged", clear)
    f.body:HookScript("OnTextChanged", clear)

    f.send = ns.UI.CreateButton(f, "Absenden", 130, 28)
    f.send:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -8, 16)
    f.send:SetScript("OnClick", function()
        local ok, err
        if f.mode == "reply" then
            ok, err = FB.Reply(f.thread, f.body:GetText())
        else
            ok, err = FB.Send(f.title:GetText(), f.body:GetText(), f.target)
        end
        if ok then
            f:Hide()
            if f.mode ~= "reply" and DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cff00ccffAeternum:|r Nachricht gesendet.")
            end
        else
            f.err:SetText(err or "")
        end
    end)
    f.cancel = ns.UI.CreateButton(f, "Abbrechen", 130, 28)
    f.cancel:SetLook("plain")
    f.cancel:SetPoint("BOTTOMLEFT", f, "BOTTOM", 8, 16)
    f.cancel:SetScript("OnClick", function() f:Hide() end)

    f:SetScript("OnHide", function(self)
        self.title:ClearFocus()
        self.body:ClearFocus()
    end)
    if type(UISpecialFrames) == "table" then
        table.insert(UISpecialFrames, "AeternumFeedbackCompose")
    end
    return f
end

-- Neue Nachricht (Titel, Empfänger, Text) oder Antwort (nur Text)
local function ShowCompose(mode, thread, subText)
    if not compose then
        compose = BuildCompose()
    end
    local f = compose
    local isNew = mode == "new"
    f.mode, f.thread = mode, thread
    f.tl:SetShown(isNew)
    f.title:SetShown(isNew)
    f.rl:SetShown(isNew)
    f.drop:SetShown(isNew)
    f.ml:ClearAllPoints()
    f.ml:SetPoint("TOPLEFT", f, "TOPLEFT", 20, isNew and -158 or -100)
    f.hint:ClearAllPoints()
    f.hint:SetPoint("TOPLEFT", f, "TOPLEFT", 20, isNew and -338 or -240)
    f:SetHeight(isNew and 436 or 340)
    f.heading:SetText(isNew and "Ticket erstellen" or "Antworten")
    f.sub:SetText(subText)
    f.title:SetText("")
    f.body:SetText("")
    f.err:SetText("")
    f.target = "A"
    f.drop:SetValue("A")
    f:Show()
    f:Raise()
    if isNew then
        f.title:SetFocus()
    else
        f.body:SetFocus()
    end
end

function FB.OpenCompose()
    ShowCompose("new", nil, "Sag uns, was dir auf dem Herzen liegt")
end

function FB.OpenReply(th)
    for _, t in ipairs(Threads()) do
        if t.th == th then
            ShowCompose("reply", th, "Re: " .. (t.title or ""))
            return
        end
    end
end

-- ---------------------------------------------------------------------------------------------
-- Text kopieren (Popup mit markierbarer EditBox)
-- ---------------------------------------------------------------------------------------------

local function StripColorCodes(s)
    s = tostring(s or "")
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    return s
end

local function FormatThreadPlain(cur)
    if not cur then
        return ""
    end
    local lines = { "Titel: " .. StripColorCodes(cur.title or ""), "" }
    for _, m in ipairs(cur.msgs or {}) do
        lines[#lines + 1] = string.format("%s (%s):", StripColorCodes(m.by or ""), date("%d.%m.%Y %H:%M", m.t or 0))
        lines[#lines + 1] = StripColorCodes(m.text or "")
        lines[#lines + 1] = ""
    end
    return (table.concat(lines, "\n"):gsub("\n+$", ""))
end

local function ShowCopy(cur)
    if not cur then
        return
    end
    local f = ui.copyFrame
    if not f then
        f = CreateFrame("Frame", "AeternumFeedbackCopy", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        f:SetSize(460, 360)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
        f:SetFrameStrata("DIALOG")
        f:SetFrameLevel(35)
        f:SetClampedToScreen(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", function(self) self:StartMoving() end)
        f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
        Backdrop(f, 0.09, 0.11, 0.10, 0.98)

        local heading = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        heading:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -16)
        heading:SetText("Text kopieren")
        ns.UI:SetActiveColor(heading)

        local hint = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        hint:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -4)
        hint:SetPoint("RIGHT", f, "RIGHT", -18, 0)
        hint:SetJustifyH("LEFT")
        hint:SetTextColor(0.75, 0.78, 0.70)
        hint:SetText("Drücke Strg+C zum Kopieren oder markiere einen Teil des Textes.")

        local boxFrame = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
        boxFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -62)
        boxFrame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 54)
        Backdrop(boxFrame, 0.05, 0.06, 0.06, 1)

        local sf = CreateFrame("ScrollFrame", "AeternumFeedbackCopyScroll", boxFrame, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", boxFrame, "TOPLEFT", 6, -6)
        sf:SetPoint("BOTTOMRIGHT", boxFrame, "BOTTOMRIGHT", -26, 6)

        local edit = CreateFrame("EditBox", nil, sf)
        edit:SetMultiLine(true)
        edit:SetAutoFocus(false)
        edit:SetFontObject(ChatFontNormal or AeternumGameFontHighlight)
        edit:SetWidth(404)
        edit:SetHeight(220)
        edit:SetScript("OnEscapePressed", function() f:Hide() end)
        edit:SetScript("OnTextChanged", function(self, userInput)
            if userInput and f.plainText ~= nil then
                self:SetText(f.plainText)
                self:HighlightText()
            end
        end)
        sf:SetScrollChild(edit)
        sf:EnableMouse(true)
        sf:SetScript("OnMouseDown", function() edit:SetFocus() end)
        sf:SetScript("OnSizeChanged", function(_, w)
            if type(w) == "number" and w > 0 then
                edit:SetWidth(w - 4)
            end
        end)
        f.edit = edit

        local selAll = ns.UI.CreateButton(f, "Alles markieren", 140, 26)
        selAll:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -8, 16)
        selAll:SetScript("OnClick", function()
            edit:SetFocus()
            edit:HighlightText()
        end)

        local closeBtn = ns.UI.CreateButton(f, "Schließen", 110, 26)
        closeBtn:SetLook("plain")
        closeBtn:SetPoint("BOTTOMLEFT", f, "BOTTOM", 8, 16)
        closeBtn:SetScript("OnClick", function() f:Hide() end)

        f:SetScript("OnHide", function()
            edit:ClearFocus()
        end)
        if type(UISpecialFrames) == "table" then
            table.insert(UISpecialFrames, "AeternumFeedbackCopy")
        end
        ui.copyFrame = f
    end

    local plain = FormatThreadPlain(cur)
    f.plainText = plain
    f.edit:SetText(plain)
    f.edit:SetCursorPosition(0)
    f:Show()
    f:Raise()
    f.edit:SetFocus()
    f.edit:HighlightText()
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(0.02, function()
            if f:IsShown() then
                f.edit:SetFocus()
                f.edit:HighlightText()
            end
        end)
    end
end

-- ---------------------------------------------------------------------------------------------
-- Support (Modul)
-- ---------------------------------------------------------------------------------------------

local function Build(parent)
    local tpl = BackdropTemplateMixin and "BackdropTemplate" or nil
    ui.parent = parent

    -- Hinweistext wie im Info-Reiter, rechts daneben "Neue Nachricht"
    ui.newBtn = ns.UI.CreateButton(parent, "Ticket erstellen", 160, 26)
    ui.newBtn:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -2)
    ui.newBtn:SetScript("OnClick", function() FB.OpenCompose() end)
    local infoText = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    infoText:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -2)
    infoText:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -172, -2)
    infoText:SetJustifyH("LEFT")
    infoText:SetJustifyV("TOP")
    infoText:SetWordWrap(true)
    infoText:SetTextColor(0.87, 0.89, 0.83)
    infoText:SetText(INFO_TEXT)

    local listPanel = CreateFrame("Frame", nil, parent, tpl)
    listPanel:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -70)
    listPanel:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0)
    listPanel:SetWidth(270)
    Backdrop(listPanel, 0.09, 0.11, 0.10, ns.UI:GetOpacity())
    if listPanel.SetBackdropBorderColor then
        listPanel:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end
    ns.UI:RegisterBackdrop(listPanel, 0.09, 0.11, 0.10)

    local scroll = CreateFrame("ScrollFrame", "AeternumFeedbackListScroll", listPanel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", listPanel, "BOTTOMRIGHT", -28, 6)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(230, 1)
    scroll:SetScrollChild(child)
    scroll:SetScript("OnSizeChanged", function(_, w)
        if type(w) == "number" and w > 0 then
            child:SetWidth(w)
        end
    end)

    ui.empty = listPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    ui.empty:SetPoint("CENTER", listPanel, "CENTER", -10, 0)
    ui.empty:SetText("Keine Nachrichten.")

    local detail = CreateFrame("Frame", nil, parent, tpl)
    detail:SetPoint("TOPLEFT", listPanel, "TOPRIGHT", 8, 0)
    detail:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    Backdrop(detail, 0.11, 0.14, 0.13, ns.UI:GetOpacity())
    if detail.SetBackdropBorderColor then
        detail:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end
    ns.UI:RegisterBackdrop(detail, 0.11, 0.14, 0.13)

    ui.dTitle = detail:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    ui.dTitle:SetPoint("TOPLEFT", detail, "TOPLEFT", 14, -14)
    ui.dTitle:SetPoint("TOPRIGHT", detail, "TOPRIGHT", -14, -14)
    ui.dTitle:SetJustifyH("LEFT")
    ui.dTitle:SetWordWrap(false)
    ns.UI:SetActiveColor(ui.dTitle)
    ui.dMeta = detail:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    ui.dMeta:SetPoint("TOPLEFT", ui.dTitle, "BOTTOMLEFT", 0, -4)
    ui.dMeta:SetTextColor(0.66, 0.70, 0.58)
    ui.line = detail:CreateTexture(nil, "ARTWORK")
    ui.line:SetTexture(WHITE)
    ui.line:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    ui.line:SetHeight(ns:PixelSize(ui.line))
    ui.line:SetPoint("TOPLEFT", detail, "TOPLEFT", 12, -62)
    ui.line:SetPoint("TOPRIGHT", detail, "TOPRIGHT", -12, -62)

    ui.bodyScroll = CreateFrame("ScrollFrame", "AeternumFeedbackBodyScroll", detail, "UIPanelScrollFrameTemplate")
    ui.bodyScroll:SetPoint("TOPLEFT", detail, "TOPLEFT", 12, -70)
    ui.bodyScroll:SetPoint("BOTTOMRIGHT", detail, "BOTTOMRIGHT", -30, 52)
    local bodyChild = CreateFrame("Frame", nil, ui.bodyScroll)
    bodyChild:SetSize(300, 1)
    ui.bodyScroll:SetScrollChild(bodyChild)
    ui.dBody = bodyChild:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    ui.dBody:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", 2, 0)
    ui.dBody:SetJustifyH("LEFT")
    ui.dBody:SetJustifyV("TOP")
    ui.dBody:SetWordWrap(true)
    ui.dBody:SetTextColor(0.87, 0.89, 0.83)
    ui.bodyScroll:SetScript("OnSizeChanged", function(_, w)
        if type(w) == "number" and w > 0 then
            bodyChild:SetWidth(w)
            ui.dBody:SetWidth(w - 4)
        end
    end)
    ui.bodyChild = bodyChild

    ui.dEmpty = detail:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    ui.dEmpty:SetPoint("CENTER", detail, "CENTER", 0, 0)
    ui.dEmpty:SetText("Nachricht auswählen.")

    ui.copy = ns.UI.CreateButton(detail, "Kopieren", 110, 26)
    ui.copy:SetLook("plain")
    ui.copy:SetPoint("BOTTOMLEFT", detail, "BOTTOMLEFT", 12, 12)
    ui.copy:SetScript("OnClick", function()
        if not ui.sel then
            return
        end
        for _, t in ipairs(Threads()) do
            if t.th == ui.sel then
                ShowCopy(t)
                return
            end
        end
    end)
    ui.reply = ns.UI.CreateButton(detail, "Antworten", 130, 26)
    ui.reply:SetPoint("BOTTOMRIGHT", detail, "BOTTOMRIGHT", -12, 12)
    ui.reply:SetScript("OnClick", function()
        if ui.sel then
            FB.OpenReply(ui.sel)
        end
    end)
    ui.del = ns.UI.CreateButton(detail, "Löschen", 110, 26)
    ui.del:SetLook("plain")
    ui.del:SetPoint("RIGHT", ui.reply, "LEFT", -8, 0)
    ui.del:SetScript("OnClick", function()
        local th = ui.sel
        if not th then
            return
        end
        ns.UI:ShowInputDialog({
            id = "Confirm",
            title = "Gespräch löschen",
            text = "Das Gespräch wird für alle Teilnehmer gelöscht. Wirklich löschen?",
            accept = "Ja, löschen",
            cancel = "Nein",
            noBox = true,
            onAccept = function()
                FB.DeleteThread(th)
                return true
            end,
        })
    end)

    local rows = {}
    local function GetRow(i)
        if rows[i] then
            return rows[i]
        end
        local r = CreateFrame("Button", nil, child)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -(i - 1) * ROW_H)
        r:SetPoint("TOPRIGHT", child, "TOPRIGHT", 0, -(i - 1) * ROW_H)
        r.bg = r:CreateTexture(nil, "BACKGROUND")
        r.bg:SetTexture(WHITE)
        r.bg:SetAllPoints(r)
        r.sep = r:CreateTexture(nil, "BORDER")
        r.sep:SetTexture(WHITE)
        r.sep:SetVertexColor(0.55, 0.60, 0.52, 0.28)
        r.sep:SetHeight(ns:PixelSize(r.sep))
        r.sep:SetPoint("BOTTOMLEFT")
        r.sep:SetPoint("BOTTOMRIGHT")
        local hl = r:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(WHITE)
        hl:SetVertexColor(0.66, 0.70, 0.58, 0.12)
        hl:SetAllPoints(r)
        r.dot = r:CreateTexture(nil, "ARTWORK")
        r.dot:SetTexture(WHITE)
        r.dot:SetSize(6, 6)
        r.dot:SetPoint("LEFT", r, "LEFT", 6, 0)
        r.title = r:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        r.title:SetPoint("TOPLEFT", r, "TOPLEFT", 18, -6)
        r.title:SetPoint("TOPRIGHT", r, "TOPRIGHT", -6, -6)
        r.title:SetJustifyH("LEFT")
        r.title:SetWordWrap(false)
        r.meta = r:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        r.meta:SetPoint("TOPLEFT", r.title, "BOTTOMLEFT", 0, -3)
        r.meta:SetPoint("TOPRIGHT", r.title, "BOTTOMRIGHT", 0, -3)
        r.meta:SetJustifyH("LEFT")
        r.meta:SetWordWrap(false)
        r.meta:SetTextColor(0.66, 0.70, 0.58)
        r:SetScript("OnClick", function(self)
            ui.sel = self.th
            ui.scrollToEnd = true
            local d = DB()
            local changed = false
            if d then
                for _, m in pairs(d.msgs) do
                    if (m.th or m.id) == self.th and not m.read then
                        m.read = true
                        changed = true
                        Dirty()
                    end
                end
            end
            if changed then
                Changed()
            else
                ui.Refresh()
            end
        end)
        rows[i] = r
        return r
    end

    ui.Refresh = function()
        local own = OwnName()
        local list = Threads()
        for i, t in ipairs(list) do
            local r = GetRow(i)
            r.th = t.th
            r.title:SetText(t.title or "")
            local lastMsg = t.msgs[#t.msgs]
            local meta = NameMarkup(lastMsg.by) .. " · " .. date("%d.%m.%Y %H:%M", t.last or 0)
            if IsGuildMaster(own) then
                meta = meta .. " · |cffe8b04aAn: " .. TargetShort(t.to) .. "|r" -- nur für den Gildenmeister sichtbar
            end
            r.meta:SetText(meta)
            r.bg:SetVertexColor(0.46, 0.53, 0.47, ui.sel == t.th and 0.22 or 0)
            if t.unread > 0 then
                r.dot:SetVertexColor(1, 0.75, 0.2, 1)
                r.title:SetTextColor(0.93, 0.94, 0.89)
            else
                r.dot:SetVertexColor(0, 0, 0, 0)
                r.title:SetTextColor(0.75, 0.78, 0.70)
            end
            r:Show()
        end
        for i = #list + 1, #rows do
            rows[i].th = nil
            rows[i]:Hide()
        end
        child:SetHeight(math.max(1, #list * ROW_H))
        ui.empty:SetShown(#list == 0)

        local cur
        for _, t in ipairs(list) do
            if t.th == ui.sel then
                cur = t
            end
        end
        if not cur then
            ui.sel = nil
        end
        for _, w in ipairs({ ui.dTitle, ui.dMeta, ui.line, ui.bodyScroll, ui.reply, ui.copy }) do
            w:SetShown(cur and true or false)
        end
        ui.del:SetShown(cur and CanSee(own, cur.to) and true or false)
        ui.dEmpty:SetShown(not cur)
        if cur then
            ui.dTitle:SetText(cur.title or "")
            local tg = TARGET_BY_KEY[cur.to or "A"]
            local seen = "Sichtbar für: " .. (tg and tg.label or "Alle Berechtigten") .. " und " .. (cur.au == own and "dich" or cur.au)
            if IsGuildMaster(own) then
                seen = "|cffe8b04aAn: " .. TargetShort(cur.to) .. "|r  ·  " .. seen
            end
            ui.dMeta:SetText(seen)
            local out = {}
            for _, m in ipairs(cur.msgs) do
                out[#out + 1] = NameMarkup(m.by) .. "  |cff9aa28e" .. date("%d.%m.%Y %H:%M", m.t or 0) .. "|r\n" .. (m.text or "") .. "\n"
            end
            ui.dBody:SetText(table.concat(out, "\n"))
            local h = ui.dBody:GetStringHeight()
            ui.bodyChild:SetHeight(math.max(1, (type(h) == "number" and h or 0) + 8))
            if ui.scrollToEnd then
                ui.scrollToEnd = false
                local function ToEnd()
                    local range = ui.bodyScroll:GetVerticalScrollRange()
                    if type(range) == "number" then
                        ui.bodyScroll:SetVerticalScroll(range)
                    end
                end
                if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
                    C_Timer.After(0.05, ToEnd)
                else
                    ToEnd()
                end
            end
        end
    end

    ui.Refresh()
end

local function OnShow()
    if ui.Refresh then
        ui.Refresh()
    end
end

local lastRosterVersion
ns:RegisterRosterListener(function()
    Startup()
    -- Gildenliste hat sich nicht geändert: Rang und Sichtbarkeit bleiben gleich, nichts neu berechnen
    local rv = ns.rosterVersion or 0
    if rv == lastRosterVersion then
        return
    end
    lastRosterVersion = rv
    UpdateBadge()
    if ns.UI and ns.UI.RefreshTabVisibility then
        ns.UI:RefreshTabVisibility()
    end
    if ui.Refresh and ui.parent and ui.parent:IsVisible() then
        ui.Refresh()
    end
end)

ns:RegisterModule({
    id = MODULE_ID,
    title = "Support",
    order = 80,
    bottom = true, -- unten, direkt über Statistik
    icon = "Interface\\Icons\\INV_Letter_15",
    Build = Build,
    OnShow = OnShow,
    badge = Count,
})

FB._test = { CanSee = CanSee, Visible = Visible, IsAuthorized = IsAuthorized, OnMessage = OnMessage, Unread = Unread, Count = Count, Threads = Threads, DB = DB, NameMarkup = NameMarkup }
