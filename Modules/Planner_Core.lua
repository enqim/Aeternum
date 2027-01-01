local _, ns = ...

-- Terminplaner: Raids, Dungeons und allgemeine Termine als Kalender und Liste, Anmeldung mit Rolle, Warteliste, Erinnerungsfenster.
-- Sync (Gilden-Addon-Kanal, Nachrichtentyp "RP"):
--   RP|R|id|rev|ts|status|ed|by|titel|notiz|need|art   Termin (nur von Gildenmeister/Raid-Lead, höchste rev gilt);
--                                              art: R Raid, D Dungeon, Q Gruppen, G Allgemein (fehlt = R)
--   RP|I|id|name|on|t|ed                       zusätzlich eingeladener Spieler (nur Leiter)
--   RP|W|id|name|on|t|ed                       Warteliste (nur Leiter)
--   RP|P|id|name|platz|t|ed                    Einteilung im Roster (Ersteller/Verwalter), Platz 0 = nicht eingeteilt
--   RP|S|id|name,rolle,status,t~...            Anmeldung eines Spielers (jeder nur für sich, neueste t gilt); status: Y angemeldet, V vorläufig, N abgelehnt
--   RP|X|id|name|rolle|status|on|t|ed          externer Spieler im Roster (nicht in der Gilde/ohne Addon, nur Leiter); status Y/V/N
--   RP|T|id|name|rolle|status|t|ed             Leiter setzt den Status eines Spielers (Y angemeldet, V vorläufig, N abgelehnt)
--   RP|M|leader|t|teil/gesamt|name,...         Raid-Team eines Raid-Leads (Gilden-Sync, höchste t gilt)
--   RP|MI|leader|t|name|info                   Name und Kurzinfo eines Raid-Teams (höchste t gilt)
--   RP|Q                                       Anfrage nach dem aktuellen Stand (beim Login)

-- Gespeichert wird weiterhin unter AeternumDB.raidplan (frühere Bezeichnung), damit vorhandene Daten bleiben.
-- Konstanten gebündelt (Lua erlaubt höchstens 200 lokale Variablen je Datei)
local K = {}
local S = {} -- veränderlicher Zustand (ebenfalls gebündelt wegen des Lua-Limits von 200 Locals)
K.MSG = "RP"
K.MODULE_ID = "planner"

-- Verwalten aller Termine: Gildenmeister, Offiziere, Raid-Lead (jeder Termin zusätzlich vom Ersteller)
K.LEADER_RANKS = { ["Gildenmeister"] = true, ["Offizier"] = true, ["Raid-Lead"] = true }
-- Übersicht über alle Raid-Teams: Gildenmeister und Offiziere
K.OFFICER_RANKS = { ["Gildenmeister"] = true, ["Offizier"] = true }
-- Zusätzlich wie Gildenmeister/Raid-Lead behandelt (zum Testen des Terminplaners)
K.EXTRA_LEADERS = {}
ns.TestLeaders = K.EXTRA_LEADERS -- leer; Testcharaktere hier eintragen (wirkt auch im Support)
-- Standard-Einladezielgruppe "Gesamter Raid-Kader" (inkl. höherer Ränge bis Gildenmeister;
-- primär dynamisch über ns:IsRaidKader / rankIndex, hier als Fallback)
K.KADER_RANKS = { ["Gildenmeister"] = true, ["Offizier"] = true, ["Raid-Lead"] = true, ["Gildenbanker"] = true, ["Raid-Kader"] = true }
-- Automatisch "Zur Kenntnisnahme" bei neuen Raids (außer wenn selbst im eingeladenen Raid-Team)
K.NOTICE_RANKS = { ["Gildenmeister"] = true, ["Offizier"] = true, ["Raid-Lead"] = true, ["Gildenbanker"] = true }

K.REMIND_LATER = 7200        -- "Später erinnern": 2 Stunden (oder nach dem nächsten Reload/Login)
K.DAY_INTERVAL = 7200        -- am Termintag alle 2 Stunden ...
K.HOUR_WINDOW = 7200         -- ... in den letzten 2 Stunden vor Beginn ...
K.HOUR_INTERVAL = 3600       -- ... stündlich ...
K.SOON_WINDOW = 1800         -- ... in den letzten 30 Minuten ...
K.SOON_INTERVAL = 600        -- ... alle 10 Minuten
K.KEEP_AFTER = 7 * 86400     -- zurückliegende Termine bleiben 7 Tage im Kalender sichtbar
K.ACTIVE_GRACE = 2 * 3600    -- laufende Termine bleiben 2 Stunden nach Startzeit in den Listen sichtbar
K.ARCHIVE_SAFETY_DAYS = 60   -- Notbremse, falls WoW-Bridge lange nicht läuft
K.MAX_RAIDS = 120
K.MAX_KEEP_RAIDS = 200
K.MAX_SIGNUPS = 120
K.TITLE_MAX = 30
K.NOTE_MAX = 60
K.TICK = 5                   -- Sekunden zwischen den Prüfungen von Erinnerungen
K.PRUNE_EVERY = 60           -- alle 60 Prüfungen (5 Minuten) alte Termine aufräumen
K.LOGIN_DELAY = 10           -- Sekunden nach dem Start bis Abgleich und Erinnerungen

local WHITE = "Interface\\Buttons\\WHITE8x8"
local ROLES = { T = "Tank", H = "Heiler", D = "Schaden" }
local ROLE_ORDER = { "T", "H", "D" }

-- Terminarten: R Raid, D Dungeon, Q Gruppen (z. B. Quests), G Allgemein
local KINDS = { "R", "D", "Q", "G" }
local KIND_NAME = { R = "Raids", D = "Dungeon", Q = "Gruppen", G = "Allgemein" }
local KIND_WORD = { R = "Raid", D = "Dungeon", Q = "Gruppentermin", G = "Termin" }
local function KindOf(raid)
    return raid and KIND_NAME[raid.kind] and raid.kind or "R"
end

-- Gesuchte Rollen je Raid (optional): need = { T = n, H = n, D = n }; 0 = nicht gesucht
K.NEED_MAX = 40

local function NeedOf(raid, role)
    return raid and raid.need and raid.need[role] or 0
end

local function NeedString(need)
    if type(need) ~= "table" then
        return ""
    end
    local t, h, d = need.T or 0, need.H or 0, need.D or 0
    if t + h + d == 0 then
        return ""
    end
    return t .. "," .. h .. "," .. d
end

local function ParseNeed(text)
    local t, h, d = tostring(text or ""):match("^(%d+),(%d+),(%d+)$")
    if not t then
        return nil
    end
    t, h, d = tonumber(t), tonumber(h), tonumber(d)
    if t > K.NEED_MAX or h > K.NEED_MAX or d > K.NEED_MAX or t + h + d == 0 then
        return nil
    end
    return { T = t, H = h, D = d }
end

-- Anzeige "angemeldet" oder "angemeldet/gesucht"
local function CountText(raid, role, count)
    local n = NeedOf(raid, role)
    if n > 0 then
        return string.format("%d/%d", count, n)
    end
    return tostring(count)
end

K.ROLE_BIG_TEXTURE = "Interface\\LFGFrame\\UI-LFG-ICON-ROLES"
K.ROLE_BIG_GRID = { T = { 1, 2 }, H = { 2, 1 }, D = { 2, 2 } }
local function SetRoleTexture(tex, role)
    local gx, gy = K.ROLE_BIG_GRID[role][1], K.ROLE_BIG_GRID[role][2]
    local cell = 67 / 256
    tex:SetTexture(K.ROLE_BIG_TEXTURE)
    tex:SetTexCoord((gx - 1) * cell, gx * cell, (gy - 1) * cell, gy * cell)
end

-- Rollen-Symbol als Text-Einschub (für Zeilen in Listen)
local function RoleIconText(role, size)
    local gx, gy = K.ROLE_BIG_GRID[role][1], K.ROLE_BIG_GRID[role][2]
    return string.format("|T%s:%d:%d:0:0:256:256:%d:%d:%d:%d|t", K.ROLE_BIG_TEXTURE, size, size,
        (gx - 1) * 67, gx * 67, (gy - 1) * 67, gy * 67)
end

-- Symbol links im Knopf, die Zahl daneben; der Rollenname steht im Tooltip
local function RoleIconButton(btn, role, size)
    btn.icon = btn:CreateTexture(nil, "ARTWORK")
    btn.icon:SetSize(size, size)
    btn.icon:SetPoint("LEFT", btn, "LEFT", 10, 0)
    SetRoleTexture(btn.icon, role)
    btn.label:ClearAllPoints()
    btn.label:SetPoint("LEFT", btn.icon, "RIGHT", 8, 0)
    btn:HookScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:ClearLines()
            GameTooltip:AddLine(ROLES[role], 1, 0.82, 0)
            GameTooltip:Show()
        end
    end)
    btn:HookScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
end

K.MONTHS = { "Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember" }
K.WEEKDAYS = { "Mo", "Di", "Mi", "Do", "Fr", "Sa", "So" }

local RP = {}
ns.Planner = RP

-- ---------------------------------------------------------------------------------------------
-- Hilfen
-- ---------------------------------------------------------------------------------------------

local function Now()
    return type(time) == "function" and time() or 0
end

local function OwnName()
    return ns:StripRealm(ns:GetOwnName() or "")
end

local function Clean(text, maxChars)
    text = tostring(text or "")
    text = text:gsub("[|~%c]", "")
    text = text:gsub("^%s+", "")
    text = text:gsub("%s+$", "")
    if maxChars and ns.TruncateUTF8 then
        text = ns:TruncateUTF8(text, maxChars)
    end
    return text
end

K.BASE36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local function ToBase36(n)
    n = math.floor(tonumber(n) or 0)
    if n <= 0 then
        return "0"
    end
    local out = ""
    while n > 0 do
        local d = n % 36
        out = K.BASE36:sub(d + 1, d + 1) .. out
        n = math.floor(n / 36)
    end
    return out
end

local function NewId()
    local s = ToBase36(Now())
    for _ = 1, 3 do
        local d = math.random(1, 36)
        s = s .. K.BASE36:sub(d, d)
    end
    return s
end

K.DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
local function DaysInMonth(y, m)
    if m == 2 and ((y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0) then
        return 29
    end
    return K.DAYS[m]
end

-- Wochentag: 1 = Montag ... 7 = Sonntag
local function Weekday(y, m, d)
    local t = { 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 }
    if m < 3 then
        y = y - 1
    end
    local w = (y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400) + t[m] + d) % 7
    return w == 0 and 7 or w
end

local function MakeTs(y, m, d, h, mi)
    return time({ year = y, month = m, day = d, hour = h, min = mi, sec = 0 })
end

local function Parts(ts)
    return date("*t", ts)
end

local function TimeStr(ts)
    local t = Parts(ts)
    return string.format("%02d:%02d", t.hour, t.min)
end

local function DateStr(ts)
    local t = Parts(ts)
    return string.format("%s, %02d.%02d.%d, %s Uhr", K.WEEKDAYS[Weekday(t.year, t.month, t.day)], t.day, t.month, t.year, TimeStr(ts))
end

-- ---------------------------------------------------------------------------------------------
-- Gildenränge
-- ---------------------------------------------------------------------------------------------

local function RankOf(name)
    local s = ns:GetRoster(30)
    if not s or not s.loaded then
        return nil, nil
    end
    return s.rank[name], s.rankIndex[name]
end

local function IsLeader(name)
    if K.EXTRA_LEADERS[name] then
        return true
    end
    local rank, index = RankOf(name)
    return index == 0 or (rank ~= nil and K.LEADER_RANKS[rank] == true)
end

-- Mitglied der Gilde (laut Gildenliste); Termine anlegen darf jedes Mitglied
local function IsMember(name)
    if K.EXTRA_LEADERS[name] then
        return true
    end
    local rank = RankOf(name)
    return rank ~= nil
end

-- Termin verwalten: Ersteller sowie Gildenmeister, Offiziere, Raid-Lead. Ohne Termin: neu anlegen (jedes Mitglied).
local function CanManage(raid, name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    if IsLeader(name) then
        return true
    end
    if not raid then
        return IsMember(name)
    end
    return raid.by == name and IsMember(name)
end

local function IsOfficerOrGM(name)
    if K.EXTRA_LEADERS[name] then
        return true
    end
    local rank, index = RankOf(name)
    return index == 0 or (rank ~= nil and K.OFFICER_RANKS[rank] == true)
end

local function IsKaderRank(name)
    if type(ns.IsRaidKader) == "function" then
        return ns:IsRaidKader(name)
    end
    local rank, index = RankOf(name)
    return index == 0 or (rank ~= nil and K.KADER_RANKS[rank] == true)
end

local function IsNoticeRank(name)
    if K.EXTRA_LEADERS[name] then
        return true
    end
    local rank, index = RankOf(name)
    return index == 0 or (rank ~= nil and K.NOTICE_RANKS[rank] == true)
end

local function CanViewTeams(name)
    return IsLeader(name) or IsKaderRank(name) or IsNoticeRank(name)
end

local function IsExplicitlyInvited(raid, name)
    local inv = raid and raid.inv and raid.inv[name]
    return inv ~= nil and inv.on == true
end

-- Echte automatische Einladung (Annehmen/Vorläufig/Ablehnen-Popup)
local function IsAutoInvited(raid, name)
    if not raid or KindOf(raid) ~= "R" then
        return false
    end
    if IsExplicitlyInvited(raid, name) then
        return true
    end
    local sc = raid.sc or "K"
    if sc == "K" or sc == "B" then
        return IsKaderRank(name)
    end
    return false
end

-- "Zur Kenntnisnahme"-Popup für Gildenleitung, Offiziere, andere Raid-Leads und Gildenbanker,
-- sofern sie nicht Ersteller und nicht selbst regulär ins Raid-Team eingeladen sind
local function IsNoticeTarget(raid, name)
    if not raid or KindOf(raid) ~= "R" or raid.by == name then
        return false
    end
    if not IsNoticeRank(name) or IsAutoInvited(raid, name) then
        return false
    end
    return true
end

local function IsEligible(raid, name)
    if raid and KindOf(raid) ~= "R" then
        return true -- Dungeons und allgemeine Termine stehen allen Mitgliedern offen
    end
    if IsAutoInvited(raid, name) then
        return true
    end
    if IsNoticeRank(name) then
        return true -- Gildenleitung, Offiziere, Raid-Leads und Gildenbanker dürfen sich bei Bedarf auch selbst anmelden
    end
    return false
end

-- ---------------------------------------------------------------------------------------------
-- Daten
-- ---------------------------------------------------------------------------------------------

local function DB()
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if type(AeternumDB.raidplan) ~= "table" then
        AeternumDB.raidplan = {}
    end
    local d = AeternumDB.raidplan
    if type(d.raids) ~= "table" then
        d.raids = {}
    end
    if type(d.mine) ~= "table" then
        d.mine = {}
    end
    if type(d.role) ~= "table" then
        d.role = {}
    end
    if type(d.teams) ~= "table" then
        d.teams = {}
    end
    if type(d.raidReqs) ~= "table" then
        d.raidReqs = {}
    end
    if type(d.polls) ~= "table" then
        d.polls = {}
    end
    if type(d.pollMine) ~= "table" then
        d.pollMine = {}
    end
    if type(d.archivedUntil) ~= "number" or d.archivedUntil < 0 then
        d.archivedUntil = 0
    end
    return d
end

local function Raids()
    return DB().raids
end

-- Persönliche Einstellungen (Standard: alle an): invite = Einladungsfenster, day/hour/soon = Erinnerungsstufen
local function GetOption(key)
    local o = DB().opt
    return not (type(o) == "table" and o[key] == false)
end
local function SetOption(key, on)
    local d = DB()
    if type(d.opt) ~= "table" then
        d.opt = {}
    end
    d.opt[key] = on and true or false
end

-- Persönlicher Zustand je Charakter und Raid (Erinnerungen)
local function Mine(id)
    local d = DB().mine
    local own = OwnName()
    if type(d[own]) ~= "table" then
        d[own] = {}
    end
    if type(d[own][id]) ~= "table" then
        d[own][id] = {}
    end
    return d[own][id]
end

local function CountRaids()
    local n = 0
    for _ in pairs(Raids()) do
        n = n + 1
    end
    return n
end

local function Prune()
    local now = Now()
    local cutoff7 = now - K.KEEP_AFTER
    local cutoff60 = now - (K.ARCHIVE_SAFETY_DAYS or 60) * 86400
    local wm = tonumber(DB().archivedUntil) or 0
    local raids = Raids()
    local remaining = {}
    for id, r in pairs(raids) do
        if type(r) ~= "table" or type(r.ts) ~= "number" then
            raids[id] = nil
        elseif (r.ts < cutoff7 and wm > 0 and r.ts <= wm) or r.ts < cutoff60 then
            -- Nur lokal entfernen; Ereignisse im WoW-Ingame-Kalender bleiben unberührt.
            raids[id] = nil
        else
            remaining[#remaining + 1] = { id = id, ts = r.ts, old = (r.ts < cutoff7) }
        end
    end
    local maxKeep = K.MAX_KEEP_RAIDS or 200
    if #remaining > maxKeep then
        table.sort(remaining, function(a, b)
            if a.old ~= b.old then
                return a.old
            end
            return a.ts < b.ts
        end)
        local drop = #remaining - maxKeep
        for i = 1, drop do
            if remaining[i].old then
                raids[remaining[i].id] = nil
            end
        end
    end
    local mine = DB().mine[OwnName()]
    if type(mine) == "table" then
        local series = {}
        for _, r in pairs(raids) do
            if r.sr then
                series["s:" .. r.sr] = true
            end
        end
        for id in pairs(mine) do
            if not raids[id] and not series[id] then
                mine[id] = nil
            end
        end
    end
    if RP.PrunePolls then
        RP.PrunePolls()
    end
end

local function ApplyArchiveWatermark(wm)
    wm = math.floor(tonumber(wm) or 0)
    if wm <= 0 or wm > Now() + 300 then
        return false
    end
    local d = DB()
    if wm > (tonumber(d.archivedUntil) or 0) then
        d.archivedUntil = wm
        Prune()
        return true
    end
    return false
end

-- Status des eigenen Charakters: "Y" angemeldet, "V" vorläufig, "W" Warteliste, "N" abgelehnt, nil keine Antwort
local function StatusOf(raid, name)
    local su = raid.su[name]
    local wl = raid.wl[name]
    if wl and wl.on and (not su or su.s ~= "N") then
        return "W", su
    end
    if su then
        return su.s, su
    end
    return nil
end

local function Lists(raid)
    local roles = { T = {}, H = {}, D = {} }
    local wait, declined, tentative = {}, {}, {}
    for name, su in pairs(raid.su) do
        local st = StatusOf(raid, name)
        if st == "Y" then
            local r = roles[su.r] and su.r or "D"
            roles[r][#roles[r] + 1] = name
        elseif st == "V" then
            tentative[#tentative + 1] = name
        elseif st == "W" then
            wait[#wait + 1] = name
        elseif st == "N" then
            declined[#declined + 1] = name
        end
    end
    for name, wl in pairs(raid.wl) do
        if wl.on and not raid.su[name] then
            wait[#wait + 1] = name
        end
    end
    -- Externe Spieler (vom Verwalter eingetragen), nur wenn sie sich nicht selbst angemeldet haben
    for name, ex in pairs(raid.ex or {}) do
        if ex.on and not raid.su[name] and not (raid.wl[name] and raid.wl[name].on) then
            if ex.s == "V" then
                tentative[#tentative + 1] = name
            elseif ex.s == "N" then
                declined[#declined + 1] = name
            else
                local r = roles[ex.r] and ex.r or "D"
                roles[r][#roles[r] + 1] = name
            end
        end
    end
    for _, list in pairs(roles) do
        table.sort(list)
    end
    table.sort(wait)
    table.sort(declined)
    table.sort(tentative)
    return roles, wait, declined, tentative
end

-- Einteilung im Roster: raid.pl[name] = { s = Platz (0 = nicht eingeteilt), t = Zeit }
local function PL(raid)
    raid.pl = raid.pl or {}
    return raid.pl
end

-- Plätze des Termins: Dungeon und Gruppen 5, Raids laut zentraler Liste; sonst unbekannt (nil)
local function RaidSize(raid)
    local kind = KindOf(raid)
    if kind == "D" or kind == "Q" then
        return 5
    end
    if kind == "R" then
        for _, def in ipairs(ns.Raids and ns.Raids.list or {}) do
            if raid.title == Clean(def.de or def.name, K.TITLE_MAX) or raid.title == Clean(def.name, K.TITLE_MAX) then
                return def.size
            end
        end
    end
    return nil
end

-- Angemeldete (Status "Y") auf Plätze verteilen: gespeicherte Einteilung zuerst, übrige füllen freie Plätze
-- (Tank, Heiler, Schaden), der Rest steht "nicht eingeteilt".
local function BuildRoster(raid)
    local roles = Lists(raid)
    local players, byName = {}, {}
    for _, role in ipairs(ROLE_ORDER) do
        for _, name in ipairs(roles[role]) do
            local p = { name = name, role = role, ext = (raid.ex and raid.ex[name] and not raid.su[name]) and true or nil }
            players[#players + 1] = p
            byName[name] = p
        end
    end
    local total = RaidSize(raid)
    if not total then
        total = math.min(40, math.max(5, math.ceil(#players / 5) * 5))
    end
    local pl = PL(raid)
    local saved = {}
    for name, e in pairs(pl) do
        if byName[name] and e.s >= 1 and e.s <= total then
            saved[#saved + 1] = { name = name, s = e.s, t = e.t }
        end
    end
    table.sort(saved, function(a, b)
        if a.t ~= b.t then
            return a.t < b.t
        end
        return a.name < b.name
    end)
    local slotOf, placed = {}, {}
    for _, e in ipairs(saved) do
        local prev = slotOf[e.s]
        if prev then
            placed[prev.name] = nil -- die spätere Zuweisung gewinnt
        end
        slotOf[e.s] = byName[e.name]
        placed[e.name] = e.s
    end
    local pool = {}
    local free = 1
    local function NextFree()
        while free <= total and slotOf[free] do
            free = free + 1
        end
        return free <= total and free or nil
    end
    for _, p in ipairs(players) do
        if not placed[p.name] then
            local e = pl[p.name]
            local f = not (e and e.s == 0) and NextFree() or nil
            if f then
                slotOf[f] = p
                placed[p.name] = f
            else
                pool[#pool + 1] = p
            end
        end
    end
    return { total = total, slotOf = slotOf, placed = placed, pool = pool, players = players }
end

-- ---------------------------------------------------------------------------------------------
-- Erinnerungsfenster (Warteschlange, ein Fenster zur Zeit)
-- ---------------------------------------------------------------------------------------------

local popup
S.popupQueue = {}
local RefreshAll -- wird von Planner_UI.lua gesetzt


local Respond

local function ClosePopup()
    if popup then
        popup:Hide()
    end
    S.popupCurrent = nil
    if #S.popupQueue > 0 then
        local nextItem = table.remove(S.popupQueue, 1)
        RP.ShowPopup(nextItem)
    end
end

local function MakePanelBackdrop(frame, r, g, b, a)
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(WHITE)
    bg:SetVertexColor(r, g, b, a)
    bg:SetAllPoints(frame)
    local function Edge()
        local t = frame:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE)
        t:SetVertexColor(0.66, 0.70, 0.58, 0.9)
        return t
    end
    local top, bottom, left, right = Edge(), Edge(), Edge(), Edge()
    local px = ns:PixelSize(top)
    top:SetHeight(px)
    top:SetPoint("TOPLEFT")
    top:SetPoint("TOPRIGHT")
    bottom:SetHeight(px)
    bottom:SetPoint("BOTTOMLEFT")
    bottom:SetPoint("BOTTOMRIGHT")
    left:SetWidth(px)
    left:SetPoint("TOPLEFT")
    left:SetPoint("BOTTOMLEFT")
    right:SetWidth(px)
    right:SetPoint("TOPRIGHT")
    right:SetPoint("BOTTOMRIGHT")
    return bg
end

-- Buttons im Addon-Design kommen aus UI/MainFrame.lua (ns.UI.CreateButton)
local function MakeButton(parent, text, width, height)
    return ns.UI.CreateButton(parent, text, width, height)
end

-- gemeinsam genutzt (Einstellungen): gleiche Rollensymbole wie im Terminplaner
ns.UI.SetRoleTexture = SetRoleTexture
ns.UI.RoleIconButton = RoleIconButton

-- Standardrolle: im Addon gewählt (Einstellungen > Profil), sonst aus der Gildennotiz; ohne beides keine Vorgabe
local function DefaultRole()
    return type(ns.GetOwnRole) == "function" and ns:GetOwnRole() or nil
end

-- Kurzer Tooltip für einen Button
local function SetTip(btn, title, text)
    btn:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:ClearLines()
            GameTooltip:AddLine(title, 1, 0.82, 0.30)
            GameTooltip:AddLine(text, 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
end

local function BuildPopup()
    if popup then
        return popup
    end
    popup = CreateFrame("Frame", "AeternumPlannerPopup", UIParent)
    popup:SetSize(420, 250)
    popup:SetPoint("CENTER", UIParent, "CENTER", 0, 140)
    popup:SetFrameStrata("DIALOG")
    popup:SetFrameLevel(30)
    popup:SetToplevel(true)
    popup:EnableMouse(true)
    popup:SetMovable(true)
    popup:RegisterForDrag("LeftButton")
    popup:SetScript("OnDragStart", popup.StartMoving)
    popup:SetScript("OnDragStop", popup.StopMovingOrSizing)
    MakePanelBackdrop(popup, 0.06, 0.08, 0.07, 0.97)
    popup:Hide()

    -- Kopf wie im Hauptfenster, damit klar ist, dass die Meldung vom Addon kommt
    local head = CreateFrame("Frame", nil, popup)
    head:SetPoint("TOPLEFT", popup, "TOPLEFT", 8, -8)
    head:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -8, -8)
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
    do
        ns:SetScaledFont(head.name, 16, "OUTLINE")
    end
    head.name:SetTextColor(0.93, 0.94, 0.89)
    head.guild = head:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    head.guild:SetPoint("BOTTOMLEFT", head.name, "BOTTOMRIGHT", 5, 1)
    head.guild:SetText("– " .. (ns.GUILD_NAME or ""))
    head.guild:SetTextColor(0.66, 0.70, 0.58)
    popup.title = popup:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    popup.title:SetPoint("TOP", popup, "TOP", 0, -56)
    popup.title:SetWidth(390)
    ns.UI:SetActiveColor(popup.title)
    popup.text = popup:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    popup.text:SetPoint("TOP", popup.title, "BOTTOM", 0, -10)
    popup.text:SetWidth(380)
    popup.text:SetJustifyH("CENTER")
    popup.text:SetTextColor(0.90, 0.92, 0.86)

    popup.roleButtons = {}
    for i, role in ipairs(ROLE_ORDER) do
        local b = MakeButton(popup, "", 112, 48)
        b:SetPoint("TOPLEFT", popup, "TOPLEFT", 22 + (i - 1) * 132, -166)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(24, 24)
        b.icon:SetPoint("TOP", b, "TOP", 0, -3)
        SetRoleTexture(b.icon, role)
        b.label:ClearAllPoints()
        b.label:SetPoint("BOTTOM", b, "BOTTOM", 0, 4)
        b.role = role
        b:SetScript("OnClick", function(self)
            S.popupRole = self.role
            RP.RefreshPopup()
        end)
        popup.roleButtons[role] = b
    end
    popup.hint = popup:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    popup.hint:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -22, -144)
    popup.hint:SetWidth(240)
    popup.hint:SetJustifyH("RIGHT")
    popup.hint:SetTextColor(0.90, 0.45, 0.40)

    popup.roleLabel = popup:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    popup.roleLabel:SetPoint("TOPLEFT", popup, "TOPLEFT", 22, -144)
    popup.roleLabel:SetTextColor(0.72, 0.77, 0.63)
    popup.roleLabel:SetText("Wähle deine Rolle")
    -- Buttonreihe unten: gleiche Breite und gleiche Abstände wie die Rollen darüber
    popup.accept = MakeButton(popup, "Annehmen", 112, 28)
    popup.accept:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 22, 52)
    popup.maybe = MakeButton(popup, "Vorläufig", 112, 28)
    popup.maybe:SetLook("plain")
    popup.maybe:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 154, 52)
    popup.decline = MakeButton(popup, "Ablehnen", 112, 28)
    popup.decline:SetLook("plain")
    popup.decline:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 286, 52)
    popup.later = MakeButton(popup, "Später erinnern", 118, 28)
    popup.later:SetLook("plain")
    popup.later:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 22, 16)
    local function MarkNoticed(id)
        local raid = id and Raids()[id]
        for _, r in ipairs(raid and RP.SeriesRaids(raid) or { { id = id } }) do
            if r.id then
                Mine(r.id).noticed = true
            end
        end
    end

    popup.open = MakeButton(popup, "Termin öffnen", 100, 28)
    popup.open:SetLook("plain")
    popup.open:SetScript("OnClick", function()
        local item = S.popupCurrent
        local id = item and item.openId
        if item and item.kind == "notice" then
            MarkNoticed(item.id)
        end
        ClosePopup()
        if id and RP.OpenRaid then
            RP.OpenRaid(id)
        end
    end)
    popup.pollVote = MakeButton(popup, "Jetzt abstimmen", 150, 28)
    popup.pollVote:SetScript("OnClick", function()
        local item = S.popupCurrent
        local pid = item and item.pollId
        ClosePopup()
        if pid and RP.OpenPolls then
            RP.OpenPolls(pid)
        end
    end)
    popup.pollVote:Hide()
    popup.ok = MakeButton(popup, "OK", 150, 28)
    popup.ok:SetPoint("BOTTOM", popup, "BOTTOM", 0, 16)
    popup.noMore = MakeButton(popup, "Nicht mehr erinnern", 180, 28)
    popup.noMore:SetLook("plain")
    popup.noMore:SetScript("OnClick", function()
        local item = S.popupCurrent
        if item and item.remindId then
            local raid = Raids()[item.remindId]
            for _, r in ipairs(raid and RP.SeriesRaids(raid) or { { id = item.remindId } }) do
                Mine(r.id).muted = true -- gilt nur für diesen Termin (bei einer Serie für alle ihre Termine)
            end
        elseif item and item.kind == "poll" and item.pollId and RP.MutePollReminder then
            RP.MutePollReminder(item.pollId)
        end
        ClosePopup()
    end)

    popup.accept:SetScript("OnClick", function()
        local item = S.popupCurrent
        if not item or item.kind ~= "invite" then
            return
        end
        if not S.popupRole then
            popup.hint:SetText("Bitte zuerst eine Rolle wählen.")
            return
        end
        local raid = Raids()[item.id]
        if raid then
            RP.RespondSeries(raid, "Y", S.popupRole)
        end
        ClosePopup()
    end)
    popup.maybe:SetScript("OnClick", function()
        local item = S.popupCurrent
        if not item or item.kind ~= "invite" then
            return
        end
        if not S.popupRole then
            popup.hint:SetText("Bitte zuerst eine Rolle wählen.")
            return
        end
        local raid = Raids()[item.id]
        if raid then
            RP.RespondSeries(raid, "V", S.popupRole)
        end
        ClosePopup()
    end)
    popup.decline:SetScript("OnClick", function()
        local item = S.popupCurrent
        if item and item.kind == "invite" then
            local raid = Raids()[item.id]
            if raid then
                RP.RespondSeries(raid, "N", S.popupRole)
            end
        end
        ClosePopup()
    end)
    popup.later:SetScript("OnClick", function()
        local item = S.popupCurrent
        if item and item.kind == "invite" then
            local raid = Raids()[item.id]
            for _, r in ipairs(raid and RP.SeriesRaids(raid) or { { id = item.id } }) do
                Mine(r.id).remindAt = Now() + K.REMIND_LATER
            end
        elseif item and item.kind == "poll" and item.pollId and RP.DeferPollReminder then
            RP.DeferPollReminder(item.pollId)
        end
        ClosePopup()
    end)
    popup.ok:SetScript("OnClick", function()
        local item = S.popupCurrent
        if item and item.kind == "notice" then
            MarkNoticed(item.id)
        end
        ClosePopup()
    end)
    SetTip(popup.accept, "Annehmen", "Du nimmst teil, mit der oben gewählten Rolle.")
    SetTip(popup.maybe, "Vorläufig", "Du kommst voraussichtlich, bist aber noch nicht sicher. Mit der oben gewählten Rolle.")
    SetTip(popup.decline, "Ablehnen", "Du nimmst nicht teil.")
    SetTip(popup.later, "Später erinnern", "Das Fenster erscheint in 2 Stunden erneut.")
    SetTip(popup.noMore, "Nicht mehr erinnern", "Keine weiteren Erinnerungen für diesen Termin.")
    SetTip(popup.ok, "OK", "Schließt das Fenster.")
    SetTip(popup.open, "Termin öffnen", "Öffnet den Termin mit allen Details im Terminplaner.")
    SetTip(popup.pollVote, "Jetzt abstimmen", "Öffnet die Terminabstimmung deines Raid-Teams.")
    return popup
end

function RP.RefreshPopup()
    local item = S.popupCurrent
    if not popup or not item or item.kind ~= "invite" then
        return
    end
    local raid = Raids()[item.id]
    if not raid then
        return
    end
    local roles = Lists(raid)
    for _, role in ipairs(ROLE_ORDER) do
        local b = popup.roleButtons[role]
        b.label:SetText(CountText(raid, role, #roles[role]))
        b:SetLook(S.popupRole == role and "active" or "plain")
    end
    if S.popupRole then
        popup.hint:SetText("")
    end
end

function RP.ShowPopup(item)
    BuildPopup()
    if S.popupCurrent then
        S.popupQueue[#S.popupQueue + 1] = item
        return
    end
    S.popupCurrent = item
    popup.title:SetText(item.title or "Terminplaner")
    popup.text:SetText(item.text or "")
    popup.hint:SetText("")
    local isInvite = item.kind == "invite"
    local isNotice = item.kind == "notice"
    local isPoll = item.kind == "poll"
    for _, b in pairs(popup.roleButtons) do
        b:SetShown(isInvite)
    end
    popup.accept:SetShown(isInvite)
    popup.decline:SetShown(isInvite)
    popup.maybe:SetShown(isInvite)
    popup.later:SetShown(isInvite or isPoll)
    popup.pollVote:SetShown(isPoll)
    popup.ok:SetShown(not isInvite and not isPoll)
    if popup.ok.label then
        popup.ok.label:SetText(isNotice and "Zur Kenntnis genommen" or "OK")
    end
    local canMute = item.remindId ~= nil
    local canOpen = item.openId ~= nil
    popup.noMore:SetShown(canMute or isPoll)
    popup.noMore:ClearAllPoints()
    popup.ok:ClearAllPoints()
    popup.open:ClearAllPoints()
    popup.pollVote:ClearAllPoints()
    popup.later:ClearAllPoints()
    popup.open:SetShown(canOpen)
    popup.roleLabel:SetShown(isInvite)
    local height = 214
    local th = tonumber(popup.title:GetStringHeight())
    local xh = tonumber(popup.text:GetStringHeight())
    local textBottom = 56 + (th and th > 0 and th or 18) + 10 + (xh and xh > 0 and xh or 14)
    if isInvite then
        -- kompakt: alles von oben nach Textlänge anordnen, keine festen Leerräume
        local y0 = textBottom + 12
        popup.roleLabel:ClearAllPoints()
        popup.roleLabel:SetPoint("TOPLEFT", popup, "TOPLEFT", 22, -(y0 + 2))
        popup.hint:ClearAllPoints()
        popup.hint:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -22, -(y0 + 2))
        for i, role in ipairs(ROLE_ORDER) do
            local b = popup.roleButtons[role]
            b:ClearAllPoints()
            b:SetWidth(144)
            b:SetPoint("TOPLEFT", popup, "TOPLEFT", 22 + (i - 1) * 156, -(y0 + 20))
        end
        -- Antwortbuttons in einer Reihe: Annehmen, Vorläufig, Ablehnen, Später erinnern
        for i, b in ipairs({ popup.accept, popup.maybe, popup.decline, popup.later }) do
            b:ClearAllPoints()
            b:SetWidth(108)
            b:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 22 + (i - 1) * 116, 52)
        end
        popup.open:SetWidth(140)
        popup.open:SetPoint("BOTTOM", popup, "BOTTOM", -79, 16)
        popup.noMore:SetWidth(150)
        popup.noMore:SetPoint("BOTTOM", popup, "BOTTOM", 79, 16)
        popup.ok:SetPoint("BOTTOM", popup, "BOTTOM", 0, 16)
        height = math.ceil(y0 + 20 + 48 + 12 + 80 + 4)
    elseif isPoll then
        popup.pollVote:SetWidth(396)
        popup.pollVote:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 22, 52)
        popup.later:SetWidth(192)
        popup.later:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 22, 16)
        popup.noMore:SetWidth(192)
        popup.noMore:SetPoint("BOTTOMRIGHT", popup, "BOTTOMRIGHT", -22, 16)
        height = math.max(230, math.ceil(textBottom + 104))
    elseif canMute then
        popup.ok:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 22, 16)
        popup.noMore:SetPoint("BOTTOMRIGHT", popup, "BOTTOMRIGHT", -22, 16)
        popup.ok:SetWidth(178)
        popup.noMore:SetWidth(178)
        if canOpen then
            popup.open:SetWidth(378)
            popup.open:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 22, 52)
            height = math.max(250, math.ceil(textBottom + 104))
        else
            height = math.max(height, math.ceil(textBottom + 68))
        end
    elseif canOpen then
        popup.ok:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 22, 16)
        popup.ok:SetWidth(isNotice and 202 or 178)
        popup.open:SetWidth(isNotice and 170 or 178)
        popup.open:SetPoint("BOTTOMRIGHT", popup, "BOTTOMRIGHT", -22, 16)
        height = math.max(height, math.ceil(textBottom + 72))
    else
        popup.ok:SetPoint("BOTTOM", popup, "BOTTOM", 0, 16)
        popup.ok:SetWidth(150)
        height = math.max(height, math.ceil(textBottom + 68))
    end
    popup:SetWidth(isInvite and 500 or (isPoll and 440 or (isNotice and 430 or 420)))
    popup:SetHeight(height)
    if isInvite then
        S.popupRole = DefaultRole()
        RP.RefreshPopup()
    end
    popup:Show()
end

local function QueuePopup(item)
    if S.popupCurrent and S.popupCurrent.key == item.key then
        return false
    end
    for _, q in ipairs(S.popupQueue) do
        if q.key == item.key then
            return false
        end
    end
    RP.ShowPopup(item)
    return true
end

-- Alle noch offenen Termine derselben Serie (inkl. des Termins selbst), nach Datum sortiert
function RP.SeriesRaids(raid)
    local list = {}
    local now = Now()
    for _, r in pairs(Raids()) do
        if r.id == raid.id or (raid.sr and r.sr == raid.sr and r.st == "A" and r.ts > now) then
            list[#list + 1] = r
        end
    end
    table.sort(list, function(a, b)
        return a.ts < b.ts
    end)
    return list
end

local function InviteText(raid)
    local text = DateStr(raid.ts)
    if raid.note and raid.note ~= "" then
        text = text .. "\n" .. raid.note
    end
    if raid.sr then
        text = text .. string.format("\n\nSerientermin (%d Termine): Du wirst automatisch bei allen Terminen angemeldet. Einzelne Termine änderst du danach beim jeweiligen Termin selbst.", #RP.SeriesRaids(raid))
    end
    return text
end

local function NoticeText(raid)
    local lines = { DateStr(raid.ts) }
    lines[#lines + 1] = "Raid-Lead: " .. ((raid.by and raid.by ~= "") and raid.by or "-")
    local sc = raid.sc or "K"
    if sc == "K" then
        lines[#lines + 1] = "Eingeladen: Gesamter Raid-Kader"
    elseif sc == "T" then
        lines[#lines + 1] = "Eingeladen: Eigenes Raid-Team"
    elseif sc == "B" then
        lines[#lines + 1] = "Eingeladen: Raid-Kader & eigenes Raid-Team"
    else
        lines[#lines + 1] = "Eingeladen: Keine automatische Einladung"
    end
    if raid.note and raid.note ~= "" then
        lines[#lines + 1] = raid.note
    end
    if raid.sr then
        lines[#lines + 1] = string.format("\nSerientermin (%d Termine).", #RP.SeriesRaids(raid))
    end
    return table.concat(lines, "\n")
end

-- ---------------------------------------------------------------------------------------------
-- Änderungen anwenden (lokal und aus dem Sync)
-- ---------------------------------------------------------------------------------------------

local function NoticeChange(raid, prevTs, prevSt)
    local own = OwnName()
    -- Meldung für alle, die der Termin betrifft: angemeldet, vorläufig, Warteliste oder noch ohne Antwort (nicht für Abgelehnte)
    local st = StatusOf(raid, own)
    if st == "N" or (st == nil and not IsEligible(raid, own)) then
        return
    end
    local key = "chg:" .. raid.id .. ":" .. tostring(raid.rev)
    if raid.st == "D" then
        QueuePopup({ key = key, kind = "info", title = KIND_WORD[KindOf(raid)] .. " abgesagt", text = string.format("Der %s „%s“ (%s) wurde abgesagt.", KIND_WORD[KindOf(raid)], raid.title, DateStr(prevTs or raid.ts)) })
    elseif raid.st == "C" and prevSt ~= "C" then
        QueuePopup({ key = key, kind = "info", openId = raid.id, title = KIND_WORD[KindOf(raid)] .. " ausgesetzt", text = string.format("Der %s „%s“ (%s) wurde ausgesetzt.", KIND_WORD[KindOf(raid)], raid.title, DateStr(raid.ts)) })
    elseif raid.st == "A" and prevSt == "C" then
        QueuePopup({ key = key, kind = "info", openId = raid.id, title = KIND_WORD[KindOf(raid)] .. " findet statt", text = string.format("Der %s „%s“ findet wieder statt:\n%s", KIND_WORD[KindOf(raid)], raid.title, DateStr(raid.ts)) })
    elseif prevTs and prevTs ~= raid.ts then
        Mine(raid.id).lastRemind = nil
        QueuePopup({ key = key, kind = "info", openId = raid.id, title = KIND_WORD[KindOf(raid)] .. " verschoben", text = string.format("Der %s „%s“ wurde verschoben.\nNeu: %s\nVorher: %s", KIND_WORD[KindOf(raid)], raid.title, DateStr(raid.ts), DateStr(prevTs)) })
    end
end

-- d: { id, rev, ts, st, ed, by, title, note, need, kind }
local function ApplyRaid(d, silent)
    if type(d.id) ~= "string" or d.id == "" or #d.id > 16 or not d.id:match("^[%w]+$") then
        return false
    end
    if type(d.rev) ~= "number" or type(d.ts) ~= "number" or d.ts < 1000000000 or d.ts > 4000000000 then
        return false
    end
    if d.st ~= "A" and d.st ~= "C" and d.st ~= "D" then
        return false
    end
    local title = Clean(d.title, K.TITLE_MAX)
    if title == "" then
        return false
    end
    local raids = Raids()
    local old = raids[d.id]
    if old and old.rev >= d.rev then
        return false
    end
    if not old and CountRaids() >= K.MAX_RAIDS then
        return false
    end
    local prevTs, prevSt = old and old.ts, old and old.st
    local r = old or { id = d.id, su = {}, inv = {}, wl = {}, pl = {} }
    r.rev, r.ts, r.st = d.rev, d.ts, d.st
    r.ed = Clean(d.ed, 24)
    r.by = Clean(d.by, 24)
    r.title = title
    r.note = Clean(d.note, K.NOTE_MAX)
    r.need = ParseNeed(d.need)
    r.kind = KIND_NAME[d.kind] and d.kind or "R"
    r.sr = (type(d.sr) == "string" and #d.sr >= 1 and #d.sr <= 16 and d.sr:match("^[%w]+$")) and d.sr or r.sr
    local sc = (d.sc == "K" or d.sc == "T" or d.sc == "B" or d.sc == "N") and d.sc or nil
    r.sc = sc or (old and old.sc) or "K"
    raids[d.id] = r
    if old and not silent then
        NoticeChange(r, prevTs, prevSt)
    end
    return true
end

local function ApplySignup(raid, name, role, st, t)
    if (st ~= "Y" and st ~= "V" and st ~= "N") or type(t) ~= "number" then
        return false
    end
    if (st == "Y" or st == "V") and not ROLES[role] then
        return false
    end
    if not ROLES[role] then
        role = "D"
    end
    local old = raid.su[name]
    if old and old.t >= t then
        return false
    end
    if not old then
        local n = 0
        for _ in pairs(raid.su) do
            n = n + 1
        end
        if n >= K.MAX_SIGNUPS then
            return false
        end
    end
    raid.su[name] = { r = role, s = st, t = t }
    return true
end

local function ApplyWait(raid, name, on, t, silent)
    if type(t) ~= "number" then
        return false
    end
    local old = raid.wl[name]
    if old and old.t >= t then
        return false
    end
    raid.wl[name] = { on = on and true or false, t = t }
    if on and not silent and name == OwnName() and raid.st == "A" then
        QueuePopup({
            key = "wl:" .. raid.id .. ":" .. tostring(t),
            kind = "info",
            openId = raid.id,
            title = "Warteliste",
            text = string.format("Du wurdest für den Termin „%s“ (%s) auf die Warteliste gesetzt.", raid.title, DateStr(raid.ts)),
        })
    end
    return true
end

local function ApplySlot(raid, name, slot, t)
    slot = tonumber(slot)
    if type(name) ~= "string" or name == "" or type(t) ~= "number" or not slot or slot < 0 or slot > 40 or slot ~= math.floor(slot) then
        return false
    end
    local pl = PL(raid)
    local old = pl[name]
    if old and old.t >= t then
        return false
    end
    if not old then
        local n = 0
        for _ in pairs(pl) do
            n = n + 1
        end
        if n >= K.MAX_SIGNUPS then
            return false
        end
    end
    pl[name] = { s = slot, t = t }
    return true
end

local function ApplyInvite(raid, name, on, t)
    if type(t) ~= "number" then
        return false
    end
    local old = raid.inv[name]
    if old and old.t >= t then
        return false
    end
    raid.inv[name] = { on = on and true or false, t = t }
    return true
end

local function ApplyExt(raid, name, role, on, t, status)
    if type(name) ~= "string" or name == "" or #name > 40 or name:find("[%c|,;~]") or type(t) ~= "number" then
        return false
    end
    if not ROLES[role] then
        return false
    end
    raid.ex = raid.ex or {}
    local old = raid.ex[name]
    if old and old.t >= t then
        return false
    end
    if not old then
        local n = 0
        for _ in pairs(raid.ex) do
            n = n + 1
        end
        if n >= 40 then
            return false
        end
    end
    raid.ex[name] = { r = role, on = on and true or false, t = t, s = (status == "V" or status == "N") and status or "Y" }
    return true
end

-- ---------------------------------------------------------------------------------------------
-- Senden / Empfangen
-- ---------------------------------------------------------------------------------------------

local function Send(body, channel, target)
    if ns.Sync and ns.Sync.Enqueue then
        ns.Sync:Enqueue(K.MSG .. "|" .. body, channel or "GUILD", target)
    end
end

local function SendRaid(r, channel, target)
    local parts = { "R", r.id, r.rev, r.ts, r.st, r.ed or "", r.by or "", r.title, r.note or "", NeedString(r.need), KindOf(r) }
    if r.sr or (r.sc and r.sc ~= "K") then
        parts[#parts + 1] = r.sr or "" -- Serien-Kennung (nur bei Serienterminen)
        if r.sc and r.sc ~= "K" then
            parts[#parts + 1] = r.sc -- Einlade-Zielgruppe (fehlt = "K")
        end
    end
    Send(table.concat(parts, "|"), channel, target)
end

local function SendSignups(id, entries, channel, target)
    local current = ""
    for _, e in ipairs(entries) do
        local piece = string.format("%s,%s,%s,%d", e.name, e.r, e.s, e.t)
        if current ~= "" and #current + #piece + 1 > 200 then
            Send("S|" .. id .. "|" .. current, channel, target)
            current = piece
        elseif current == "" then
            current = piece
        else
            current = current .. "~" .. piece
        end
    end
    if current ~= "" then
        Send("S|" .. id .. "|" .. current, channel, target)
    end
end

local function SendAll(target)
    local limit = Now() - K.KEEP_AFTER
    local wm = math.floor(tonumber(DB().archivedUntil) or 0)
    if wm > 0 then
        Send("AW|" .. wm, "WHISPER", target)
    end
    for _, r in pairs(Raids()) do
        if r.ts >= limit then
            SendRaid(r, "WHISPER", target)
            for name, v in pairs(r.inv) do
                Send(table.concat({ "I", r.id, name, v.on and "1" or "0", v.t, r.ed or "" }, "|"), "WHISPER", target)
            end
            for name, v in pairs(r.wl) do
                Send(table.concat({ "W", r.id, name, v.on and "1" or "0", v.t, r.ed or "" }, "|"), "WHISPER", target)
            end
            for name, e in pairs(PL(r)) do
                Send(table.concat({ "P", r.id, name, e.s, e.t, r.ed or "" }, "|"), "WHISPER", target)
            end
            for name, e in pairs(r.ex or {}) do
                Send(table.concat({ "X", r.id, name, e.r, e.s or "Y", e.on and "1" or "0", e.t, r.ed or "" }, "|"), "WHISPER", target)
            end
            local entries = {}
            for name, su in pairs(r.su) do
                entries[#entries + 1] = { name = name, r = su.r, s = su.s, t = su.t }
            end
            SendSignups(r.id, entries, "WHISPER", target)
        end
    end
    for leader, rec in pairs(DB().teams) do
        if type(rec) == "table" then
            if (tonumber(rec.t) or 0) > 0 then
                RP.SendTeam(leader, rec, "WHISPER", target)
            end
            if (tonumber(rec.it) or 0) > 0 then
                RP.SendTeamMeta(leader, rec, "WHISPER", target)
            end
        end
    end
    for leader, perRaid in pairs(DB().raidReqs) do
        if type(perRaid) == "table" then
            for raidKey, rec in pairs(perRaid) do
                if type(rec) == "table" and (tonumber(rec.t) or 0) > 0 and RP.SendRaidReqs then
                    RP.SendRaidReqs(leader, raidKey, rec, "WHISPER", target)
                end
            end
        end
    end
end

-- ---------------------------------------------------------------------------------------------
-- Raid-Teams (je Raid-Lead, gildenweit synchronisiert)
-- ---------------------------------------------------------------------------------------------

S.teamBuf = {}
local function SortedTeamNames(map)
    local out = {}
    if type(map) == "table" then
        for name, on in pairs(map) do
            if on and type(name) == "string" and name ~= "" then
                out[#out + 1] = name
            end
        end
    end
    table.sort(out, function(a, b)
        return ns:LowerUTF8(a) < ns:LowerUTF8(b)
    end)
    return out
end

local function ApplyTeam(leader, t, names)
    if type(leader) ~= "string" or leader == "" or #leader > 32 or leader:find("[%c|,;~]") or type(t) ~= "number" or t <= 0 then
        return false
    end
    local teams = DB().teams
    local old = teams[leader]
    if type(old) == "table" and (tonumber(old.t) or 0) >= t then
        return false
    end
    local map = {}
    if type(names) == "table" then
        local n = 0
        for _, name in ipairs(names) do
            if type(name) == "string" and name ~= "" and #name <= 32 and not name:find("[%c|,;~]") and not map[name] then
                n = n + 1
                if n > 60 then
                    break
                end
                map[name] = true
            end
        end
    end
    teams[leader] = {
        t = t,
        m = map,
        name = (type(old) == "table" and type(old.name) == "string") and old.name or "",
        info = (type(old) == "table" and type(old.info) == "string") and old.info or "",
        it = (type(old) == "table" and tonumber(old.it)) or 0,
    }
    return true
end

local function ApplyTeamMeta(leader, t, teamName, teamInfo)
    if type(leader) ~= "string" or leader == "" or #leader > 32 or leader:find("[%c|,;~]") or type(t) ~= "number" or t <= 0 then
        return false
    end
    local teams = DB().teams
    local old = teams[leader]
    if type(old) == "table" and (tonumber(old.it) or 0) >= t then
        return false
    end
    local rec = type(old) == "table" and old or { t = 0, m = {} }
    rec.name = Clean(teamName, 30)
    rec.info = Clean(teamInfo, 120)
    rec.it = t
    teams[leader] = rec
    return true
end

function RP.SendTeamMeta(leader, rec, channel, target)
    if type(leader) ~= "string" or leader == "" or type(rec) ~= "table" then
        return
    end
    local it = tonumber(rec.it) or 0
    if it <= 0 then
        return
    end
    Send(table.concat({ "MI", leader, it, Clean(rec.name, 30), Clean(rec.info, 120) }, "|"), channel, target)
end

function RP.SendTeam(leader, rec, channel, target)
    if type(leader) ~= "string" or leader == "" or type(rec) ~= "table" then
        return
    end
    local t = tonumber(rec.t) or 0
    if t <= 0 then
        return
    end
    local names = SortedTeamNames(rec.m)
    local chunks = {}
    local current = ""
    for _, name in ipairs(names) do
        if current ~= "" and #current + #name + 1 > 180 then
            chunks[#chunks + 1] = current
            current = name
        elseif current == "" then
            current = name
        else
            current = current .. "," .. name
        end
    end
    chunks[#chunks + 1] = current
    local total = #chunks
    for i, chunk in ipairs(chunks) do
        Send(table.concat({ "M", leader, t, i .. "/" .. total, chunk }, "|"), channel, target)
    end
end

function RP.GetTeam(leader)
    if type(leader) ~= "string" or leader == "" then
        return {}, {}, 0, "", "", 0
    end
    local rec = DB().teams[leader]
    if type(rec) ~= "table" then
        return {}, {}, 0, "", "", 0
    end
    local map = type(rec.m) == "table" and rec.m or {}
    return SortedTeamNames(map), map, tonumber(rec.t) or 0,
        (type(rec.name) == "string" and rec.name or ""),
        (type(rec.info) == "string" and rec.info or ""),
        tonumber(rec.it) or 0
end

function RP.GetOwnTeam()
    return RP.GetTeam(OwnName())
end

function RP.GetAllTeams()
    local out = {}
    for leader, rec in pairs(DB().teams) do
        if type(leader) == "string" and leader ~= "" and type(rec) == "table" then
            local members = SortedTeamNames(rec.m)
            local tName = type(rec.name) == "string" and rec.name or ""
            local tInfo = type(rec.info) == "string" and rec.info or ""
            local t = tonumber(rec.t) or 0
            local it = tonumber(rec.it) or 0
            if #members > 0 or tName ~= "" or tInfo ~= "" then
                out[#out + 1] = {
                    leader = leader,
                    members = members,
                    count = #members,
                    t = t,
                    name = tName,
                    info = tInfo,
                    it = it,
                    updatedAt = math.max(t, it),
                }
            end
        end
    end
    table.sort(out, function(a, b)
        return ns:LowerUTF8(a.leader) < ns:LowerUTF8(b.leader)
    end)
    return out
end

-- ---------------------------------------------------------------------------------------------
-- Raidanforderungen (je Raid-Lead & je Raid, gildenweit synchronisiert)
-- ---------------------------------------------------------------------------------------------

local DEFAULT_REQS = {
    durRed = 30,       -- 0 (aus), 20, 30, 50, 70
    badItems = true,   -- Angel / Reitgerte / Karotte prüfen
    enchMode = 1,      -- 0 = aus, 1 = Hinweis (Gelb), 2 = Pflicht (Rot)
    reqItemId = 0,     -- 0 = keines, z.B. 15138 = Onyxia-Schuppenumhang
    hpPot = 5,         -- 0..20
    mpPot = 5,         -- 0..20
    flaskMode = 1,     -- 0 = aus, 1 = Elixiere reichen, 2 = Fläschchen Pflicht
    food = 5,          -- 0..20
    protType = "none", -- "none"|"fire"|"shadow"|"nature"|"frost"|"arcane"|"any"
    protCount = 0,     -- 0..10
}

local VALID_PROT = {
    none = true,
    fire = true,
    shadow = true,
    nature = true,
    frost = true,
    arcane = true,
    any = true,
}

local function CopyReqDefaults()
    local c = {}
    for k, v in pairs(DEFAULT_REQS) do
        c[k] = v
    end
    return c
end

local function ClampInt(v, minV, maxV, fallback)
    local n = tonumber(v)
    if not n then
        return fallback
    end
    n = math.floor(n + 0.5)
    if n < minV then n = minV end
    if n > maxV then n = maxV end
    return n
end

local function NormalizeRaidReqs(cfg)
    local out = CopyReqDefaults()
    if type(cfg) ~= "table" then
        return out
    end
    out.durRed = ClampInt(cfg.durRed, 0, 90, DEFAULT_REQS.durRed)
    if cfg.badItems ~= nil then
        out.badItems = (cfg.badItems == true or cfg.badItems == 1 or cfg.badItems == "1")
    end
    out.enchMode = ClampInt(cfg.enchMode, 0, 2, DEFAULT_REQS.enchMode)
    out.reqItemId = ClampInt(cfg.reqItemId, 0, 9999999, DEFAULT_REQS.reqItemId)
    out.hpPot = ClampInt(cfg.hpPot, 0, 20, DEFAULT_REQS.hpPot)
    out.mpPot = ClampInt(cfg.mpPot, 0, 20, DEFAULT_REQS.mpPot)
    out.flaskMode = ClampInt(cfg.flaskMode, 0, 2, DEFAULT_REQS.flaskMode)
    out.food = ClampInt(cfg.food, 0, 20, DEFAULT_REQS.food)
    local pt = type(cfg.protType) == "string" and cfg.protType:lower() or DEFAULT_REQS.protType
    out.protType = VALID_PROT[pt] and pt or "none"
    out.protCount = ClampInt(cfg.protCount, 0, 10, DEFAULT_REQS.protCount)
    if out.protType == "none" then
        out.protCount = 0
    end
    return out
end

local function SerializeRaidReqs(cfg)
    local n = NormalizeRaidReqs(cfg)
    return string.format("%d,%d,%d,%d,%d,%d,%d,%d,%s,%d",
        n.durRed, n.badItems and 1 or 0, n.enchMode, n.reqItemId,
        n.hpPot, n.mpPot, n.flaskMode, n.food, n.protType, n.protCount)
end

local function DeserializeRaidReqs(str)
    if type(str) ~= "string" or str == "" then
        return nil
    end
    local dur, bad, ench, reqId, hp, mp, fl, food, pt, pc = str:match("^(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),([a-z]+),(%d+)$")
    if not dur then
        return nil
    end
    return NormalizeRaidReqs({
        durRed = dur,
        badItems = bad == "1",
        enchMode = ench,
        reqItemId = reqId,
        hpPot = hp,
        mpPot = mp,
        flaskMode = fl,
        food = food,
        protType = pt,
        protCount = pc,
    })
end

local function IsValidRaidKey(raidKey)
    return type(raidKey) == "string" and raidKey ~= "" and #raidKey <= 24 and raidKey:match("^[a-z0-9_]+$") ~= nil
end

local function ApplyRaidReqs(leader, raidKey, t, payloadStr)
    if type(leader) ~= "string" or leader == "" or #leader > 32 or leader:find("[%c|,;~]")
        or not IsValidRaidKey(raidKey) or type(t) ~= "number" or t <= 0 then
        return false
    end
    local all = DB().raidReqs
    if type(all[leader]) ~= "table" then
        all[leader] = {}
    end
    local old = all[leader][raidKey]
    if type(old) == "table" and (tonumber(old.t) or 0) >= t then
        return false
    end
    if payloadStr == "RESET" then
        all[leader][raidKey] = { t = t, reset = true }
    else
        local cfg = DeserializeRaidReqs(payloadStr)
        if not cfg then
            return false
        end
        cfg.t = t
        cfg.reset = nil
        all[leader][raidKey] = cfg
    end
    if type(ns.NotifySyncUpdated) == "function" then
        ns:NotifySyncUpdated()
    end
    return true
end

function RP.SendRaidReqs(leader, raidKey, rec, channel, target)
    if type(leader) ~= "string" or leader == "" or not IsValidRaidKey(raidKey) or type(rec) ~= "table" then
        return
    end
    local t = tonumber(rec.t) or 0
    if t <= 0 then
        return
    end
    local payload = rec.reset and "RESET" or SerializeRaidReqs(rec)
    Send(table.concat({ "RQ", leader, raidKey, t, payload }, "|"), channel, target)
end

function RP.GetDefaultRaidReqs()
    return CopyReqDefaults()
end

function RP.GetRaidReqs(leader, raidKey)
    if type(leader) == "string" and leader ~= "" and IsValidRaidKey(raidKey) then
        local perRaid = DB().raidReqs[leader]
        local rec = type(perRaid) == "table" and perRaid[raidKey] or nil
        if type(rec) == "table" and not rec.reset then
            return NormalizeRaidReqs(rec), true, tonumber(rec.t) or 0
        end
    end
    return CopyReqDefaults(), false, 0
end

function RP.SetRaidReqs(raidKey, cfg)
    local own = OwnName()
    if own == "" or not IsLeader(own) or not IsValidRaidKey(raidKey) then
        return false
    end
    local all = DB().raidReqs
    if type(all[own]) ~= "table" then
        all[own] = {}
    end
    local old = all[own][raidKey]
    local t = math.max((type(old) == "table" and tonumber(old.t) or 0) + 1, Now())
    local norm = NormalizeRaidReqs(cfg)
    norm.t = t
    norm.reset = nil
    all[own][raidKey] = norm
    RP.SendRaidReqs(own, raidKey, norm, "GUILD")
    if type(ns.NotifySyncUpdated) == "function" then
        ns:NotifySyncUpdated()
    end
    if RefreshAll then
        RefreshAll()
    end
    return true
end

function RP.ResetRaidReqs(raidKey)
    local own = OwnName()
    if own == "" or not IsLeader(own) or not IsValidRaidKey(raidKey) then
        return false
    end
    local all = DB().raidReqs
    if type(all[own]) ~= "table" then
        all[own] = {}
    end
    local old = all[own][raidKey]
    local t = math.max((type(old) == "table" and tonumber(old.t) or 0) + 1, Now())
    local rec = { t = t, reset = true }
    all[own][raidKey] = rec
    RP.SendRaidReqs(own, raidKey, rec, "GUILD")
    if type(ns.NotifySyncUpdated) == "function" then
        ns:NotifySyncUpdated()
    end
    if RefreshAll then
        RefreshAll()
    end
    return true
end

function RP.GetRaidReqLeaders()
    local seen = {}
    local own = OwnName()
    if own ~= "" and IsLeader(own) then
        seen[own] = true
    end
    for leader, rec in pairs(DB().teams) do
        if type(leader) == "string" and leader ~= "" and type(rec) == "table" then
            local hasMembers = type(rec.m) == "table" and next(rec.m) ~= nil
            local hasMeta = (type(rec.name) == "string" and rec.name ~= "") or (type(rec.info) == "string" and rec.info ~= "")
            if hasMembers or hasMeta then
                seen[leader] = true
            end
        end
    end
    for leader, perRaid in pairs(DB().raidReqs) do
        if type(leader) == "string" and leader ~= "" and type(perRaid) == "table" then
            for _, rec in pairs(perRaid) do
                if type(rec) == "table" and not rec.reset then
                    seen[leader] = true
                    break
                end
            end
        end
    end
    local out = {}
    for leader in pairs(seen) do
        out[#out + 1] = leader
    end
    table.sort(out, function(a, b)
        return ns:LowerUTF8(a) < ns:LowerUTF8(b)
    end)
    return out
end

function RP.GetTeamLeaderForPlayer(playerName)
    if type(playerName) ~= "string" or playerName == "" then
        return nil
    end
    local teams = DB().teams
    local ownRec = teams[playerName]
    if type(ownRec) == "table" and ((type(ownRec.m) == "table" and next(ownRec.m) ~= nil) or (type(ownRec.name) == "string" and ownRec.name ~= "")) then
        return playerName
    end
    local matches = {}
    for leader, rec in pairs(teams) do
        if type(leader) == "string" and leader ~= "" and type(rec) == "table" and type(rec.m) == "table" and rec.m[playerName] then
            matches[#matches + 1] = leader
        end
    end
    if #matches > 0 then
        table.sort(matches, function(a, b)
            return ns:LowerUTF8(a) < ns:LowerUTF8(b)
        end)
        return matches[1]
    end
    return nil
end

function RP.SetTeamMeta(teamName, teamInfo)
    local own = OwnName()
    if own == "" or not IsLeader(own) then
        return false
    end
    local teams = DB().teams
    local rec = teams[own]
    if type(rec) ~= "table" then
        rec = { t = 0, m = {} }
        teams[own] = rec
    end
    rec.name = Clean(teamName, 30)
    rec.info = Clean(teamInfo, 120)
    rec.it = math.max((tonumber(rec.it) or 0) + 1, Now())
    RP.SendTeamMeta(own, rec)
    if RefreshAll then
        RefreshAll()
    end
    return true
end

function RP.SetTeamMember(charName, on)
    local own = OwnName()
    if own == "" or not IsLeader(own) or type(charName) ~= "string" then
        return false
    end
    local name = (type(ns.ResolveGuildMemberName) == "function" and ns:ResolveGuildMemberName(charName)) or Clean(charName, 32)
    if not name or name == "" or name:find("[%c|,;~]") then
        return false
    end
    local teams = DB().teams
    local rec = teams[own]
    if type(rec) ~= "table" then
        rec = { t = 0, m = {} }
        teams[own] = rec
    end
    if type(rec.m) ~= "table" then
        rec.m = {}
    end
    if (on and rec.m[name]) or (not on and not rec.m[name]) then
        return false
    end
    if on then
        local n = 0
        for _ in pairs(rec.m) do
            n = n + 1
        end
        if n >= 60 then
            return false
        end
        rec.m[name] = true
    else
        rec.m[name] = nil
    end
    rec.t = math.max((tonumber(rec.t) or 0) + 1, Now())
    RP.SendTeam(own, rec)
    if RefreshAll then
        RefreshAll()
    end
    return true
end

function RP.InviteTeam(raid, names)
    local own = OwnName()
    if not raid or not CanManage(raid, own) or type(names) ~= "table" then
        return 0
    end
    local count = 0
    for _, raw in ipairs(names) do
        local name = (type(ns.ResolveGuildMemberName) == "function" and ns:ResolveGuildMemberName(raw)) or raw
        if type(name) == "string" and name ~= "" and name ~= own then
            local t = Now()
            local old = raid.inv[name]
            if old and old.t >= t then
                t = old.t + 1
            end
            ApplyInvite(raid, name, true, t)
            Send(table.concat({ "I", raid.id, name, "1", t, own }, "|"))
            count = count + 1
        end
    end
    if count > 0 and RefreshAll then
        RefreshAll()
    end
    return count
end

S.lastReply = {}
-- raid: bestehender Termin (oder { by = Ersteller } bei unbekanntem); ed: angeblicher Bearbeiter
local function LeaderAuthorized(raid, ed, channel, from)
    if type(ed) ~= "string" or ed == "" or not CanManage(raid, ed) then
        return false
    end
    if channel == "WHISPER" then
        return true
    end
    return ed == from
end

local function OnMessage(parts, channel, shortSender, fullSender)
    local op = parts[2]
    local from = ns:ResolveGuildMemberName(shortSender) or shortSender
    local changed = false
    if op == "R" then
        local d = {
            id = parts[3], rev = tonumber(parts[4]), ts = tonumber(parts[5]), st = parts[6],
            ed = parts[7], by = parts[8], title = parts[9], note = parts[10], need = parts[11], kind = parts[12], sr = parts[13], sc = parts[14],
        }
        local known = Raids()[d.id or ""]
        local incomingKind = KIND_NAME[d.kind] and d.kind or "R"
        -- Raids neu anlegen oder auf Raid umstellen: nur Gildenmeister, Offizier oder Raid-Lead
        if incomingKind == "R" and (not known or KindOf(known) ~= "R") and not IsLeader(d.ed) then
            return
        end
        -- neuer Termin: der Bearbeiter ist der Ersteller; sonst Ersteller laut Nachricht
        local base = known or { by = d.by }
        if (known or d.ed == d.by or IsLeader(d.ed)) and LeaderAuthorized(base, d.ed, channel, from) then
            changed = ApplyRaid(d)
        end
    elseif op == "I" or op == "W" then
        local raid = Raids()[parts[3] or ""]
        local name = parts[4]
        -- Ein Spieler darf sich selbst auf die Warteliste setzen (nur "an", nie "aus")
        local selfSet = op == "W" and raid and name == from and parts[5] == "1" and parts[7] == from and IsEligible(raid, name)
        if raid and type(name) == "string" and name ~= "" and (selfSet or LeaderAuthorized(raid, parts[7], channel, from)) then
            if op == "I" then
                changed = ApplyInvite(raid, name, parts[5] == "1", tonumber(parts[6]))
            else
                changed = ApplyWait(raid, name, parts[5] == "1", tonumber(parts[6]))
            end
        end
    elseif op == "X" then
        local raid = Raids()[parts[3] or ""]
        if raid and LeaderAuthorized(raid, parts[9], channel, from) then
            changed = ApplyExt(raid, parts[4], parts[5], parts[7] == "1", tonumber(parts[8]), parts[6])
        end
    elseif op == "T" then
        local raid = Raids()[parts[3] or ""]
        local st = parts[6]
        if raid and (st == "Y" or st == "V" or st == "N") and type(parts[4]) == "string" and parts[4] ~= "" and LeaderAuthorized(raid, parts[8], channel, from) then
            changed = ApplySignup(raid, parts[4], parts[5], st, tonumber(parts[7]))
        end
    elseif op == "P" then
        local raid = Raids()[parts[3] or ""]
        if raid and LeaderAuthorized(raid, parts[7], channel, from) then
            changed = ApplySlot(raid, parts[4], parts[5], tonumber(parts[6]))
        end
    elseif op == "S" then
        local raid = Raids()[parts[3] or ""]
        if raid and type(parts[4]) == "string" then
            local count = 0
            for entry in parts[4]:gmatch("[^~]+") do
                count = count + 1
                if count > 8 then
                    break
                end
                local name, role, st, t = entry:match("^([^,]+),(%a),(%a),(%d+)$")
                if name and (channel == "WHISPER" or name == from) then
                    if ApplySignup(raid, name, role, st, tonumber(t)) then
                        changed = true
                    end
                end
            end
        end
    elseif op == "M" then
        local leader = parts[3]
        local t = tonumber(parts[4])
        local partStr, totalStr = tostring(parts[5] or ""):match("^(%d+)/(%d+)$")
        local part, total = tonumber(partStr), tonumber(totalStr)
        local chunk = parts[6] or ""
        if type(leader) == "string" and leader ~= "" and t and t > 0 and part and total and total >= 1 and total <= 12 and part >= 1 and part <= total
            and IsLeader(leader) and (channel == "WHISPER" or from == leader) then
            local bkey = leader .. ":" .. t
            local buf = S.teamBuf[bkey]
            if not buf or buf.total ~= total then
                buf = { total = total, got = 0, parts = {} }
                S.teamBuf[bkey] = buf
            end
            if buf.parts[part] == nil then
                buf.parts[part] = chunk
                buf.got = buf.got + 1
            end
            if buf.got >= total then
                S.teamBuf[bkey] = nil
                local joined = table.concat(buf.parts, ",")
                local list = {}
                for name in joined:gmatch("[^,]+") do
                    if name ~= "" then
                        list[#list + 1] = name
                    end
                end
                changed = ApplyTeam(leader, t, list)
            end
        end
    elseif op == "MI" then
        local leader = parts[3]
        local t = tonumber(parts[4])
        if type(leader) == "string" and leader ~= "" and t and t > 0
            and IsLeader(leader) and (channel == "WHISPER" or from == leader) then
            changed = ApplyTeamMeta(leader, t, parts[5] or "", parts[6] or "")
        end
    elseif op == "RQ" then
        local leader = parts[3]
        local raidKey = parts[4]
        local t = tonumber(parts[5])
        if type(leader) == "string" and leader ~= "" and t and t > 0
            and IsLeader(leader) and (channel == "WHISPER" or from == leader) then
            changed = ApplyRaidReqs(leader, raidKey, t, parts[6] or "")
        end
    elseif op == "AW" then
        changed = ApplyArchiveWatermark(parts[3])
    elseif op == "Q" then
        if from ~= OwnName() and (CountRaids() > 0 or #RP.GetAllTeams() > 0 or next(DB().raidReqs) ~= nil) and (S.lastReply[from] or 0) + 90 < Now() then
            S.lastReply[from] = Now()
            local delay = 2 + math.random() * 10
            local replyTarget = (type(fullSender) == "string" and fullSender ~= "") and fullSender or from
            if ns.Sync and ns.Sync.After then
                ns.Sync:After(delay, function()
                    SendAll(replyTarget)
                end)
            end
        end
    end
    if changed and RefreshAll then
        RefreshAll()
    end
end

if ns.Sync and type(ns.Sync.RegisterHandler) == "function" then
    ns.Sync:RegisterHandler(K.MSG, OnMessage)
end

-- Eingeladene Spieler (Name -> Zeit) und Namen, die der Server als nicht online meldete
S.invitedNames = {}
S.missingNames = {} -- Server meldete beim Einladen: kein Spieler mit diesem Namen online

-- Gruppenänderungen: Roster-Anzeige (Wer ist schon in der Gruppe) aktualisieren
do
    local ev = CreateFrame("Frame")
    -- Ereignisse erst nach der Gildenprüfung anmelden (RP:Init)
    S.startEvents = function()
        if type(ev.RegisterEvent) == "function" then
            pcall(ev.RegisterEvent, ev, "GROUP_ROSTER_UPDATE")
            pcall(ev.RegisterEvent, ev, "CHAT_MSG_SYSTEM")
        end
    end
    do
        -- Systemmeldung "Kein Spieler namens X ist online": dieser Spieler wird im Roster als nicht gefunden markiert
        local notFoundPattern
        if type(ERR_CHAT_PLAYER_NOT_FOUND_S) == "string" then
            local marked = ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("%%s", "\1")
            marked = marked:gsub("[%^%$%(%)%.%[%]%*%+%-%?%%]", "%%%0")
            notFoundPattern = "^" .. marked:gsub("\1", "(.+)") .. "$"
        end
        -- mehrere Ereignisse kurz hintereinander ergeben nur einen Neuaufbau der Ansicht
        local pending = false
        local function RefreshLater()
            if pending then
                return
            end
            if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
                pending = true
                C_Timer.After(0.3, function()
                    pending = false
                    if RefreshAll then
                        RefreshAll()
                    end
                end)
            elseif RefreshAll then
                RefreshAll()
            end
        end
        ev:SetScript("OnEvent", function(_, event, msg)
            if event == "CHAT_MSG_SYSTEM" then
                -- nur relevant, solange eingeladene Spieler beobachtet werden
                if next(S.invitedNames) == nil then
                    return
                end
                local who = notFoundPattern and type(msg) == "string" and msg:match(notFoundPattern)
                if not who then
                    return
                end
                local lwho = who:lower()
                local hit = false
                for name in pairs(S.invitedNames) do
                    if name:lower() == lwho then
                        S.invitedNames[name] = nil
                        S.missingNames[name] = true
                        hit = true
                    end
                end
                if not hit then
                    return
                end
            end
            RefreshLater()
        end)
    end
end

-- Aktionen des eigenen Spielers ---------------------------------------------------------------

Respond = function(raid, st, role)
    local own = OwnName()
    if own == "" then
        return
    end
    local t = Now()
    local old = raid.su[own]
    if old and old.t >= t then
        t = old.t + 1
    end
    ApplySignup(raid, own, role or (old and old.r) or "D", st, t)
    local su = raid.su[own]
    SendSignups(raid.id, { { name = own, r = su.r, s = su.s, t = su.t } })
    Mine(raid.id).remindAt = nil
    if RefreshAll then
        RefreshAll()
    end
end

-- Antwort auf eine Einladung: bei einem Serientermin gilt sie für alle noch unbeantworteten Termine der Serie,
-- auch für solche, die erst später eintreffen
function RP.RespondSeries(raid, st, role)
    local own = OwnName()
    Respond(raid, st, role)
    if not raid.sr then
        return
    end
    Mine("s:" .. raid.sr).resp = { st = st, role = role }
    for _, r in ipairs(RP.SeriesRaids(raid)) do
        if r.id ~= raid.id and StatusOf(r, own) == nil and IsEligible(r, own) then
            Respond(r, st, role)
        end
    end
end

-- Alle im Roster eingeteilten Spieler in die Spielgruppe bzw. den Schlachtzug einladen.
-- Läuft nacheinander (eine Einladung pro Sekunde); ab 6 Spielern wird die Gruppe zum Schlachtzug umgewandelt.
local function PrintInfo(text)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage("|cffffd14dAeternum:|r " .. text)
    end
end

local function GroupHas(name)
    local lname = name:lower()
    local function Same(unit)
        if type(UnitExists) == "function" and UnitExists(unit) then
            local n = UnitName(unit)
            return type(n) == "string" and n:lower() == lname
        end
        return false
    end
    local num = type(GetNumGroupMembers) == "function" and GetNumGroupMembers() or 0
    local raidMode = type(IsInRaid) == "function" and IsInRaid()
    for i = 1, math.max(num, 1) do
        if Same((raidMode and "raid" or "party") .. i) then
            return true
        end
    end
    return false
end

-- Zustand eines Roster-Spielers für den Verwalter: "in" in meiner Gruppe, "pending" eingeladen (noch nicht beigetreten),
-- "out" fehlt, nil = keine Anzeige (nicht in einer Gruppe und nichts eingeladen)
K.INVITE_PENDING = 90
local function GroupState(name)
    local now = Now()
    local anyPending = false
    for n, t in pairs(S.invitedNames) do
        if now - t <= K.INVITE_PENDING then
            anyPending = true
        else
            S.invitedNames[n] = nil
        end
    end
    local inGroup = type(IsInGroup) == "function" and IsInGroup()
    if not inGroup and not anyPending and not next(S.missingNames) then
        return nil
    end
    if name == OwnName() or (inGroup and GroupHas(name)) then
        return "in"
    end
    if S.missingNames[name] then
        return "missing"
    end
    if S.invitedNames[name] then
        return "pending"
    end
    return "out"
end

function RP.InviteRoster(raid)
    if not CanManage(raid, OwnName()) or KindOf(raid) == "G" then
        return
    end
    if S.inviteRun then
        PrintInfo("Die Einladungen laufen schon.")
        return
    end
    local invite = (type(C_PartyInfo) == "table" and C_PartyInfo.InviteUnit) or InviteUnit
    if type(invite) ~= "function" then
        return
    end
    local inGroup = type(IsInGroup) == "function" and IsInGroup()
    local isLeader = type(UnitIsGroupLeader) == "function" and UnitIsGroupLeader("player")
    local isAssist = type(IsInRaid) == "function" and IsInRaid() and type(UnitIsGroupAssistant) == "function" and UnitIsGroupAssistant("player")
    if inGroup and not isLeader and not isAssist then
        PrintInfo("Nur Gruppenleiter oder Schlachtzug-Assistenten können einladen.")
        return
    end
    local L = BuildRoster(raid)
    local own = OwnName()
    local queue = {}
    for slot = 1, L.total do
        local p = L.slotOf[slot]
        if p and p.name ~= own and not GroupHas(p.name) then
            queue[#queue + 1] = p.name
        end
    end
    if #queue == 0 then
        PrintInfo("Alle eingeteilten Spieler sind schon in der Gruppe.")
        return
    end
    PrintInfo(string.format("Lade %d Spieler aus dem Roster ein.", #queue))
    local convert = (type(C_PartyInfo) == "table" and C_PartyInfo.ConvertToRaid) or ConvertToRaid
    S.inviteRun = true
    local function Step()
        if #queue == 0 then
            S.inviteRun = nil
            PrintInfo("Alle Einladungen sind verschickt.")
            return
        end
        local members = type(GetNumGroupMembers) == "function" and GetNumGroupMembers() or 1
        local isRaid = type(IsInRaid) == "function" and IsInRaid()
        -- Passen nicht alle in eine Gruppe (mehr als 5), sobald jemand beigetreten ist zum Schlachtzug umwandeln
        if not isRaid and members >= 2 and members + #queue > 5 and type(convert) == "function" then
            convert()
            isRaid = true
        end
        if not isRaid and members >= 5 then
            S.inviteRun = nil
            PrintInfo("Gruppe ist voll. Bitte in einen Schlachtzug umwandeln und den Button erneut drücken.")
            return
        end
        local name = table.remove(queue, 1)
        S.missingNames[name] = nil
        invite(name)
        S.invitedNames[name] = Now()
        if RefreshAll then
            RefreshAll()
        end
        if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
            C_Timer.After(1, Step)
        else
            S.inviteRun = nil
        end
    end
    Step()
end

local function NextRev(old)
    return math.max((old and old.rev or 0) + 1, Now())
end

-- Termin anlegen/ändern (Ersteller, Gildenmeister, Offiziere, Raid-Lead). fields: { title, ts, note, st }
function RP.SaveRaid(id, fields)
    local own = OwnName()
    local old = id and Raids()[id] or nil
    if not CanManage(old, own) then
        return false
    end
    local targetKind = fields.kind or (old and old.kind) or "R"
    if targetKind == "R" and (not old or KindOf(old) ~= "R") and not IsLeader(own) then
        return false
    end
    local oldTitle, oldTs = old and old.title, old and old.ts
    local d = {
        id = id or NewId(),
        rev = NextRev(old),
        ts = fields.ts or (old and old.ts),
        st = fields.st or (old and old.st) or "A",
        ed = own,
        by = old and old.by or own,
        title = fields.title or (old and old.title),
        note = fields.note or (old and old.note) or "",
        need = fields.need ~= nil and NeedString(fields.need) or NeedString(old and old.need),
        kind = fields.kind or (old and old.kind) or "R",
        sr = fields.sr or (old and old.sr),
        sc = fields.sc or (old and old.sc) or "K",
    }
    if not ApplyRaid(d, true) then
        return false
    end
    local r = Raids()[d.id]
    if old and r.ts ~= old.ts then
        -- Termin verschoben: alle Erinnerungen neu
        for _, m in pairs(DB().mine) do
            if m[r.id] then
                m[r.id].lastRemind = nil
            end
        end
    end
    SendRaid(r)
    if old and RP.Cal and RP.Cal.IsOn(r.id) then
        if r.st == "D" then
            RP.Cal.Remove(oldTitle, oldTs, r.id)
        elseif r.ts ~= oldTs or r.title ~= oldTitle then
            RP.Cal.Update(oldTitle, oldTs, r)
        end
    end
    if RefreshAll then
        RefreshAll()
    end
    return true, r.id
end

-- Externen Spieler (nicht in der Gilde bzw. ohne Addon) ins Roster eintragen oder entfernen. Gibt ok, Fehlertext zurück.
function RP.SetExt(raid, rawName, role, on, confirmed)
    local own = OwnName()
    if not CanManage(raid, own) or KindOf(raid) == "G" then
        return false, "Dafür fehlt die Berechtigung."
    end
    local name = tostring(rawName or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if on then
        if #name < 2 or #name > 40 or name:find("[%d%c|,;~%-%+%*/]") then
            return false, "Ungültiger Charaktername."
        end
        if not ROLES[role] then
            return false, "Bitte eine Rolle wählen."
        end
        local guildName = ns.ResolveGuildMemberName and ns:ResolveGuildMemberName(name)
        if guildName then
            name = guildName
        end
        if raid.su[name] then
            return false, "Der Spieler hat sich schon selbst angemeldet."
        end
        local old = raid.ex and raid.ex[name]
        if old and old.on then
            return false, "Ist schon im Roster."
        end
        -- Ob ein Charakter außerhalb der Gilde existiert, lässt sich nicht prüfen: Name zur Kontrolle bestätigen lassen
        if not guildName and not confirmed then
            return "confirm", name
        end
    end
    local t = Now()
    local old = raid.ex and raid.ex[name]
    if old and old.t >= t then
        t = old.t + 1
    end
    role = role or (old and old.r) or "D"
    if not ApplyExt(raid, name, role, on, t, "Y") then
        return false, "Konnte nicht eingetragen werden."
    end
    Send(table.concat({ "X", raid.id, name, role, "Y", on and "1" or "0", t, own }, "|"))
    if RefreshAll then
        RefreshAll()
    end
    return true, name
end

-- Standardrolle eines Gildenmitglieds aus der Mitgliederliste/Gildennotiz ableiten ("T", "H", "D").
local function MemberDefaultRole(name)
    if not name or name == "" then
        return "D"
    end
    if type(ns.GetNoteRole) == "function" then
        local r = ns:GetNoteRole(name)
        if r == "T" or r == "H" or r == "D" then
            return r
        end
    end
    if type(ns.GetGuildRoles) == "function" then
        local roles = ns:GetGuildRoles()
        local label = type(roles) == "table" and roles[name] or nil
        if type(label) == "string" and label ~= "" then
            local first = label:match("^([^/]+)") or label
            if first == "Tank" then
                return "T"
            elseif first == "Heiler" then
                return "H"
            elseif first == "DD" then
                return "D"
            end
        end
    end
    return "D"
end

-- Alle Raid-Kader-Mitglieder (mit oder ohne Addon), die für diesen Termin noch keinen Status haben.
local function KaderNoAddon(raid, roster)
    local out = {}
    if not raid then
        return out
    end
    roster = roster or (type(ns.GetRoster) == "function" and ns:GetRoster(30) or nil)
    local names = roster and roster.names
    if type(names) ~= "table" then
        return out
    end
    for _, name in ipairs(names) do
        if IsKaderRank(name) then
            local hasStatus = (raid.su and raid.su[name] ~= nil)
                or (raid.wl and raid.wl[name] and raid.wl[name].on)
                or (raid.ex and raid.ex[name] and raid.ex[name].on)
            if not hasStatus then
                out[#out + 1] = name
            end
        end
    end
    table.sort(out)
    return out
end

-- Leiter setzt den Status eines Spielers: "W" Warteliste, "V" vorläufig, "N" abgelehnt,
-- "Y" angemeldet (landet unter "Nicht eingeteilt" oder direkt auf targetSlot)
function RP.SetStatus(raid, name, st, targetSlot)
    local own = OwnName()
    if not CanManage(raid, own) or (st ~= "W" and st ~= "V" and st ~= "N" and st ~= "Y") then
        return
    end
    local su = raid.su[name]
    local wl = raid.wl[name]
    local ex = raid.ex and raid.ex[name]
    local function NextT(old)
        local t = Now()
        if old and old.t >= t then
            t = old.t + 1
        end
        return t
    end
    if st == "W" then
        if su and su.s == "N" then
            RP.SetStatus(raid, name, "V")
        end
        if ex and not su then
            local t = NextT(ex)
            ApplyExt(raid, name, ex.r, true, t, "Y")
            Send(table.concat({ "X", raid.id, name, ex.r, "Y", "1", t, own }, "|"))
        end
        RP.SetWait(raid, name, true)
        return
    end
    if wl and wl.on then
        RP.SetWait(raid, name, false)
    end
    if su or not ex then
        local role = (su and su.r) or MemberDefaultRole(name)
        local t = NextT(su)
        ApplySignup(raid, name, role, st, t)
        Send(table.concat({ "T", raid.id, name, role, st, t, own }, "|"))
    else
        local t = NextT(ex)
        ApplyExt(raid, name, ex.r, true, t, st)
        Send(table.concat({ "X", raid.id, name, ex.r, st, "1", t, own }, "|"))
    end
    if st == "Y" and KindOf(raid) ~= "G" then
        RP.MoveSlot(raid, name, type(targetSlot) == "number" and targetSlot or 0)
    end
    if RefreshAll then
        RefreshAll()
    end
end

-- Leiter ändert die Rolle eines Spielers (oder nimmt einen Spieler ohne Status direkt mit dieser Rolle auf)
function RP.SetRole(raid, name, role)
    local own = OwnName()
    if not raid or not name or not CanManage(raid, own) or KindOf(raid) == "G" then
        return
    end
    if role ~= "T" and role ~= "H" and role ~= "D" then
        return
    end
    local su = raid.su[name]
    local ex = raid.ex and raid.ex[name]
    local t = Now()
    if ex and not su then
        if ex.t and ex.t >= t then
            t = ex.t + 1
        end
        ApplyExt(raid, name, role, true, t, ex.s)
        Send(table.concat({ "X", raid.id, name, role, ex.s, "1", t, own }, "|"))
    else
        local st = (su and su.s) or "Y"
        if su and su.t and su.t >= t then
            t = su.t + 1
        end
        ApplySignup(raid, name, role, st, t)
        Send(table.concat({ "T", raid.id, name, role, st, t, own }, "|"))
        if not su and not (raid.wl and raid.wl[name] and raid.wl[name].on) then
            RP.MoveSlot(raid, name, 0)
        end
    end
    if RefreshAll then
        RefreshAll()
    end
end

-- Übernahme einer Abstimmungs-Stimme in einen neu erstellten Termin (ohne MoveSlot, damit "Y" automatisch eingeteilt wird)
function RP.ApplyPollSignup(raid, name, role, st)
    local own = OwnName()
    if not raid or type(name) ~= "string" or name == "" or not CanManage(raid, own) then
        return false
    end
    if not ROLES[role] or (st ~= "Y" and st ~= "V") then
        return false
    end
    local su = raid.su[name]
    local t = Now()
    if su and su.t and su.t >= t then
        t = su.t + 1
    end
    if not ApplySignup(raid, name, role, st, t) then
        return false
    end
    Send(table.concat({ "T", raid.id, name, role, st, t, own }, "|"))
    return true
end
function RP.ShowMemberMenu(raid, name)
    if not raid or not name or not CanManage(raid, OwnName()) then
        return
    end
    local ex = raid.ex and raid.ex[name]
    if raid.su[name] then
        ex = nil
    end
    local st
    if ex then
        st = (raid.wl[name] and raid.wl[name].on) and "W" or ex.s
    else
        st = StatusOf(raid, name)
    end
    local entries = {}
    -- Angemeldete, die gerade auf einem Platz stehen, lassen sich als "nicht eingeteilt" herausnehmen
    if KindOf(raid) ~= "G" then
        if st == "Y" then
            local L = BuildRoster(raid)
            if L.placed[name] then
                entries[#entries + 1] = { text = "Nicht eingeteilt", onClick = function() RP.MoveSlot(raid, name, 0) end }
            end
        elseif st == "V" or st == "W" or st == "N" or st == nil then
            entries[#entries + 1] = { text = "Nicht eingeteilt", onClick = function() RP.SetStatus(raid, name, "Y") end }
        end
    end
    if st ~= "W" then
        entries[#entries + 1] = { text = "Warteliste", onClick = function() RP.SetStatus(raid, name, "W") end }
    end
    if st ~= "V" then
        entries[#entries + 1] = { text = "Vorläufig", onClick = function() RP.SetStatus(raid, name, "V") end }
    end
    if st ~= "N" then
        entries[#entries + 1] = { text = "Abgelehnt", onClick = function() RP.SetStatus(raid, name, "N") end }
    end
    if KindOf(raid) ~= "G" then
        entries[#entries + 1] = { text = st and "— Rolle ändern —" or "— Als Rolle aufnehmen —", disabled = true }
        local su = raid.su[name]
        local curRole = (su and su.r) or (ex and ex.r) or nil
        for _, r in ipairs(ROLE_ORDER) do
            if st ~= nil and curRole == r then
                entries[#entries + 1] = { text = ROLES[r] .. " (aktuell)", disabled = true }
            else
                entries[#entries + 1] = { text = ROLES[r], onClick = function() RP.SetRole(raid, name, r) end }
            end
        end
    end
    if ex then
        entries[#entries + 1] = { text = "Entfernen", onClick = function()
            ns.UI:ShowInputDialog({
                id = "Confirm",
                title = "Spieler entfernen",
                text = string.format("Möchtest du „%s“ wirklich aus dem Termin entfernen?", name),
                accept = "Ja",
                cancel = "Nein",
                noBox = true,
                onAccept = function()
                    RP.SetExt(raid, name, nil, false)
                    return true
                end,
            })
        end }
    end
    if #entries > 0 then
        ns.UI:ShowContextMenu(entries)
    end
end

-- ---------------------------------------------------------------------------------------------
-- Client-Kalender (Gildenereignis mit Anmeldung): Termin eintragen, Anmeldungen/Absagen übernehmen,
-- Änderungen und Löschen nachziehen. Die Verknüpfung gilt nur auf dem Rechner, der sie angelegt hat.
-- Vorgehen und Aufrufe wie im GildenPlaner (C_Calendar), alles per pcall abgesichert.
-- ---------------------------------------------------------------------------------------------
RP.Cal = {}
do
    local Cal = RP.Cal
    local IGNORE = { HOLIDAY = true, RAID_LOCKOUT = true, RAID_RESET = true, SYSTEM = true }
    -- WoW-Status -> Planer: 1/3/5/6 (Anmeldung) -> W (Warteliste); 8 (Vorläufig) -> V; Absagen werden nicht zurückgespielt
    local MAP = { [1] = "W", [3] = "W", [5] = "W", [6] = "W", [8] = "V" }
    local jobs, running = {}, false
    local justAdded = {}
    local scanning = false

    function Cal.IsScanning()
        return scanning
    end

    local function Store()
        local d = DB()
        if type(d.cal) ~= "table" then
            d.cal = {}
        end
        return d.cal
    end

    function Cal.Available()
        return type(C_Calendar) == "table" and C_Calendar.CreateGuildSignUpEvent ~= nil and C_Calendar.AddEvent ~= nil
            and C_Calendar.SetAbsMonth ~= nil and C_Calendar.GetNumDayEvents ~= nil and C_Calendar.GetDayEvent ~= nil
            and C_Calendar.OpenEvent ~= nil and type(C_Timer) == "table"
    end

    function Cal.IsOn(id)
        return id ~= nil and Store()[id] ~= nil
    end

    local function Say(text)
        if DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage("|cff00ccffAeternum:|r " .. text)
        end
    end

    -- Aufträge nacheinander, damit sich Kalenderzugriffe nicht überschneiden
    local function Pump()
        if running then
            return
        end
        local job = table.remove(jobs, 1)
        if not job then
            return
        end
        running = true
        local finished = false
        local function done()
            if finished then
                return
            end
            finished = true
            running = false
            C_Timer.After(1, Pump)
        end
        C_Timer.After(8, done)
        if not pcall(job, done) then
            done()
        end
    end

    local function Run(job)
        jobs[#jobs + 1] = job
        Pump()
    end

    -- Der WoW-Titel ist auf 30 Zeichen gekürzt
    local function SameTitle(a, b)
        a, b = tostring(a or ""):lower(), tostring(b or ""):lower()
        if a == "" or b == "" then
            return false
        end
        return a == b or a:find(b, 1, true) == 1 or b:find(a, 1, true) == 1
    end

    -- passendes Ereignis im Client-Kalender: { day, index, year, month, title } oder nil
    local function Find(title, ts)
        local d = Parts(ts)
        local hit, best
        scanning = true
        pcall(function()
            local before = C_Calendar.GetMonthInfo and C_Calendar.GetMonthInfo(0)
            local switched = false
            if not before or before.month ~= d.month or before.year ~= d.year then
                C_Calendar.SetAbsMonth(d.month, d.year)
                switched = true
            end
            for day = math.max(1, d.day - 1), math.min(DaysInMonth(d.year, d.month), d.day + 1) do
                for i = 1, (C_Calendar.GetNumDayEvents(0, day) or 0) do
                    local ev = C_Calendar.GetDayEvent(0, day, i)
                    if ev and ev.title and not IGNORE[ev.calendarType or ""] and not (ev.sequenceIndex and ev.sequenceIndex > 1)
                        and SameTitle(ev.title, title) then
                        local st = ev.startTime
                        local diff = math.abs(MakeTs(d.year, d.month, day, st and st.hour or 0, st and st.minute or 0) - ts)
                        if diff <= 3 * 3600 and (not best or diff < best) then
                            best = diff
                            hit = { day = day, index = i, year = d.year, month = d.month, title = ev.title }
                        end
                    end
                end
            end
            if switched and before and before.month and before.year then
                C_Calendar.SetAbsMonth(before.month, before.year)
            end
        end)
        scanning = false
        return hit
    end

    local function Add(raid)
        local kind = KindOf(raid)
        local d = Parts(raid.ts)
        local ok, err = pcall(function()
            C_Calendar.CreateGuildSignUpEvent()
            C_Calendar.EventSetTitle(ns:TruncateUTF8(raid.title, 30))
            if C_Calendar.EventSetDescription then
                local descParts = {}
                if raid.note and raid.note ~= "" then
                    descParts[#descParts + 1] = raid.note
                end
                if kind == "R" and type(raid.by) == "string" and raid.by ~= "" and raid.by ~= OwnName() then
                    descParts[#descParts + 1] = "Raid-Lead: " .. raid.by
                end
                descParts[#descParts + 1] = "Verbindliche Planung & Einteilung im Aeternum-Addon. Anmeldung hier möglich (landet zunächst auf der Warteliste im Addon; Ersteller-Status dient nur der Synchronisierung)."
                C_Calendar.EventSetDescription(table.concat(descParts, " | "))
            end
            if C_Calendar.EventSetType then
                C_Calendar.EventSetType(kind == "R" and 0 or (kind == "D" and 1 or 4))
            end
            C_Calendar.EventSetDate(d.month, d.day, d.year)
            C_Calendar.EventSetTime(d.hour, d.min)
            C_Calendar.AddEvent()
        end)
        if not ok then
            Say("|cffff5555Client-Kalender: Eintragen nicht möglich|r (" .. tostring(err):sub(1, 100) .. "). Darf dein Gildenrang Ereignisse anlegen?")
        end
        return ok
    end

    -- Versucht, den eigenen Ersteller-Eintrag auf "Warteposition" (Standby = 5) zu setzen,
    -- damit er im Ingame-Kalender nicht irrtümlich als fest bestätigte Teilnahme wirkt.
    local function SetCreatorStandby(raid)
        if not Cal.Available() or not C_Calendar.EventSetInviteStatus or not C_Calendar.GetNumInvites or not C_Calendar.EventGetInvite then
            return
        end
        local standbyVal = (type(Enum) == "table" and type(Enum.CalendarStatus) == "table" and Enum.CalendarStatus.Standby) or 5
        local own = OwnName():lower()
        Run(function(done)
            C_Timer.After(1.0, function()
                local w = Find(raid.title, raid.ts)
                if not w then
                    done()
                    return
                end
                local before
                scanning = true
                pcall(function()
                    before = C_Calendar.GetMonthInfo and C_Calendar.GetMonthInfo(0)
                    if not before or before.month ~= w.month or before.year ~= w.year then
                        C_Calendar.SetAbsMonth(w.month, w.year)
                    end
                end)
                scanning = false
                if not pcall(C_Calendar.OpenEvent, 0, w.day, w.index) then
                    done()
                    return
                end
                C_Timer.After(0.8, function()
                    pcall(function()
                        local n = tonumber(C_Calendar.GetNumInvites()) or 0
                        for i = 1, n do
                            local inv = C_Calendar.EventGetInvite(i)
                            if type(inv) == "table" and (inv.modStatus == "CREATOR" or (type(inv.name) == "string" and ns:StripRealm(inv.name):lower() == own)) then
                                pcall(C_Calendar.EventSetInviteStatus, i, standbyVal)
                                break
                            end
                        end
                        if before and before.month and before.year and (before.month ~= w.month or before.year ~= w.year) then
                            scanning = true
                            C_Calendar.SetAbsMonth(before.month, before.year)
                            scanning = false
                        end
                    end)
                    done()
                end)
            end)
        end)
    end

    -- Abgleich für diesen Termin einschalten: vorhandenes Ereignis verknüpfen, sonst neu eintragen
    function Cal.Enable(id)
        local raid = Raids()[id]
        if not raid or not Cal.Available() or raid.ts <= Now() then
            return
        end
        Store()[id] = { seen = {} }
        Run(function(done)
            if Find(raid.title, raid.ts) then
                done()
                return
            end
            if Add(raid) then
                Say("Termin „" .. raid.title .. "“ auch im Client-Kalender eingetragen.")
                SetCreatorStandby(raid)
            else
                Store()[id] = nil
            end
            done()
        end)
    end

    -- Abgleich beenden (das Ereignis im Client-Kalender bleibt bestehen)
    function Cal.Disable(id)
        if id then
            Store()[id] = nil
        end
    end

    -- Titel oder Zeit des Termins wurde geändert: Ereignis nachziehen
    function Cal.Update(oldTitle, oldTs, raid)
        if not Cal.Available() then
            return
        end
        Run(function(done)
            local w = Find(oldTitle, oldTs)
            if not w then
                done()
                return
            end
            pcall(C_Calendar.SetAbsMonth, w.month, w.year)
            if not pcall(C_Calendar.OpenEvent, 0, w.day, w.index) then
                done()
                return
            end
            C_Timer.After(0.8, function()
                local okE, info = pcall(C_Calendar.GetEventInfo)
                if okE and type(info) == "table" and SameTitle(info.title, w.title) then
                    local d = Parts(raid.ts)
                    local ok = pcall(function()
                        C_Calendar.EventSetTitle(ns:TruncateUTF8(raid.title, 30))
                        C_Calendar.EventSetDate(d.month, d.day, d.year)
                        C_Calendar.EventSetTime(d.hour, d.min)
                        C_Calendar.UpdateEvent()
                    end)
                    Say(ok and "Änderung auch im Client-Kalender übernommen." or "|cffff5555Client-Kalender: Änderung nicht möglich, bitte dort von Hand anpassen.|r")
                end
                done()
            end)
        end)
    end

    -- Termin wurde gelöscht: Ereignis ebenfalls löschen
    function Cal.Remove(title, ts, id)
        Store()[id] = nil
        if not Cal.Available() or not (C_Calendar.ContextMenuSelectEvent and C_Calendar.ContextMenuEventRemove) then
            return
        end
        Run(function(done)
            local w = Find(title, ts)
            if w then
                local ok = pcall(function()
                    C_Calendar.SetAbsMonth(w.month, w.year)
                    C_Calendar.ContextMenuSelectEvent(0, w.day, w.index)
                    C_Calendar.ContextMenuEventRemove()
                end)
                Say(ok and "Termin auch aus dem Client-Kalender gelöscht." or "|cffff5555Client-Kalender: Löschen nicht möglich, bitte dort von Hand löschen.|r")
            end
            done()
        end)
    end

    -- Anmeldungen aus dem Ingame-Kalender einmalig in den Planer übernehmen (Addon ist immer vorrangig!).
    -- Nur Spieler ohne bisherigen Status im Addon werden eingetragen: Anmeldung -> Warteliste (W), Vorläufig -> Vorläufig (V).
    -- Nachträgliche Statusänderungen oder Absagen im Ingame-Kalender werden nicht zurückgespielt.
    local function Sync(raid, entry, invites)
        local seen = entry.seen
        for _, x in ipairs(invites) do
            local raw = ns:StripRealm(x.name)
            local name = (ns.ResolveGuildMemberName and ns:ResolveGuildMemberName(raw)) or raw
            local st = MAP[x.status]
            if not x.creator and name ~= "" and IsMember(name) and IsEligible(raid, name) then
                local hasAddonStatus = (raid.su and raid.su[name] ~= nil)
                    or (raid.ex and raid.ex[name] and raid.ex[name].on)
                    or (raid.wl and raid.wl[name] and raid.wl[name].on)
                if seen[name] == nil then
                    if st ~= nil or hasAddonStatus then
                        seen[name] = x.status
                    end
                    if st ~= nil and not hasAddonStatus then
                        RP.SetStatus(raid, name, st)
                    end
                end
            end
        end
    end

    local function Read(id, done)
        local raid = Raids()[id]
        local entry = Store()[id]
        if not raid or not entry or raid.st == "D" then
            done()
            return
        end
        local w = Find(raid.title, raid.ts)
        if not w then
            -- Ereignis im Client-Kalender gelöscht: nach zwei Fehlversuchen in Folge Abgleich beenden
            entry.miss = (entry.miss or 0) + 1
            if entry.miss >= 2 then
                Store()[id] = nil
                Say("Termin „" .. raid.title .. "“ ist im Client-Kalender nicht mehr vorhanden, der Abgleich wurde beendet.")
            end
            done()
            return
        end
        entry.miss = nil
        local before
        pcall(function()
            before = C_Calendar.GetMonthInfo and C_Calendar.GetMonthInfo(0)
            C_Calendar.SetAbsMonth(w.month, w.year)
        end)
        if not pcall(C_Calendar.OpenEvent, 0, w.day, w.index) then
            done()
            return
        end
        C_Timer.After(0.8, function()
            local okE, info = pcall(C_Calendar.GetEventInfo)
            if okE and type(info) == "table" and SameTitle(info.title, w.title) and C_Calendar.GetNumInvites and C_Calendar.EventGetInvite then
                local list = {}
                local okN, n = pcall(C_Calendar.GetNumInvites)
                for i = 1, (okN and tonumber(n) or 0) do
                    local okI, inv = pcall(C_Calendar.EventGetInvite, i)
                    if okI and type(inv) == "table" and type(inv.name) == "string" and inv.name ~= "" then
                        list[#list + 1] = { name = inv.name, status = inv.inviteStatus, creator = inv.modStatus == "CREATOR" }
                    end
                end
                pcall(Sync, raid, entry, list)
            end
            if before and before.month and before.year then
                pcall(C_Calendar.SetAbsMonth, before.month, before.year)
            end
            done()
        end)
    end

    local lastPoll = 0
    function Cal.Poll(force)
        if not Cal.Available() or not C_Calendar.GetNumInvites then
            return
        end
        if InCombatLockdown and InCombatLockdown() then
            return
        end
        if CalendarFrame and CalendarFrame.IsShown and CalendarFrame:IsShown() then
            return
        end
        local t = type(GetTime) == "function" and GetTime() or 0
        if not force and t - lastPoll < 60 then
            return
        end
        lastPoll = t
        local ids = {}
        for id in pairs(Store()) do
            local raid = Raids()[id]
            if not raid or raid.st == "D" or raid.ts < Now() - 6 * 3600 then
                Store()[id] = nil -- erledigt oder nicht mehr vorhanden
            else
                ids[#ids + 1] = id
            end
        end
        for _, id in ipairs(ids) do
            Run(function(done)
                Read(id, done)
            end)
        end
    end

    function Cal.OpenServerCache()
        if not Cal.Available() or not C_Calendar.OpenCalendar then
            return
        end
        if InCombatLockdown and InCombatLockdown() then
            return
        end
        if CalendarFrame and CalendarFrame.IsShown and CalendarFrame:IsShown() then
            return
        end
        pcall(C_Calendar.OpenCalendar)
    end

    -- Status eines Termins im Vergleich zum WoW-Ingame-Kalender:
    -- "synced" (vorhanden & lokal verknüpft) | "found" (im Kalender vorhanden, noch nicht verknüpft) | "open" | "unavailable"
    function Cal.GetStatus(raid)
        if not raid or not Cal.Available() then
            return "unavailable", nil
        end
        local hit = Find(raid.title, raid.ts)
        local linked = Cal.IsOn(raid.id)
        local recent = justAdded[raid.id] and (Now() - justAdded[raid.id] <= 15)
        if (hit or recent) and linked then
            return "synced", hit
        end
        if hit then
            return "found", hit
        end
        return "open", nil
    end

    -- Gebündelte Statusabfrage für mehrere Termine: schaltet jeden Monat höchstens einmal um
    -- und unterdrückt Rekursion über scanning = true.
    function Cal.GetStatuses(raidsList)
        local statuses = {}
        if not Cal.Available() or type(raidsList) ~= "table" or #raidsList == 0 then
            return statuses
        end
        local byMonth = {}
        local monthOrder = {}
        for _, raid in ipairs(raidsList) do
            if type(raid) == "table" and type(raid.ts) == "number" and raid.id then
                local d = Parts(raid.ts)
                local mk = d.year * 100 + d.month
                if not byMonth[mk] then
                    byMonth[mk] = { year = d.year, month = d.month, items = {} }
                    monthOrder[#monthOrder + 1] = mk
                end
                byMonth[mk].items[#byMonth[mk].items + 1] = { raid = raid, d = d }
            end
        end
        table.sort(monthOrder)
        local now = Now()
        scanning = true
        pcall(function()
            local before = C_Calendar.GetMonthInfo and C_Calendar.GetMonthInfo(0)
            local curMonth = before and before.month or nil
            local curYear = before and before.year or nil
            for _, mk in ipairs(monthOrder) do
                local bucket = byMonth[mk]
                if curMonth ~= bucket.month or curYear ~= bucket.year then
                    C_Calendar.SetAbsMonth(bucket.month, bucket.year)
                    curMonth, curYear = bucket.month, bucket.year
                end
                local maxDay = DaysInMonth(bucket.year, bucket.month)
                for _, entry in ipairs(bucket.items) do
                    local raid = entry.raid
                    local d = entry.d
                    local hit, best = false, nil
                    for day = math.max(1, d.day - 1), math.min(maxDay, d.day + 1) do
                        for i = 1, (C_Calendar.GetNumDayEvents(0, day) or 0) do
                            local ev = C_Calendar.GetDayEvent(0, day, i)
                            if ev and ev.title and not IGNORE[ev.calendarType or ""] and not (ev.sequenceIndex and ev.sequenceIndex > 1)
                                and SameTitle(ev.title, raid.title) then
                                local st = ev.startTime
                                local diff = math.abs(MakeTs(bucket.year, bucket.month, day, st and st.hour or 0, st and st.minute or 0) - raid.ts)
                                if diff <= 3 * 3600 and (not best or diff < best) then
                                    best = diff
                                    hit = true
                                end
                            end
                        end
                    end
                    local linked = Cal.IsOn(raid.id)
                    local recent = justAdded[raid.id] and (now - justAdded[raid.id] <= 15)
                    if (hit or recent) and linked then
                        statuses[raid.id] = "synced"
                    elseif hit then
                        statuses[raid.id] = "found"
                    else
                        statuses[raid.id] = "open"
                    end
                end
            end
            if before and before.month and before.year and (curMonth ~= before.month or curYear ~= before.year) then
                C_Calendar.SetAbsMonth(before.month, before.year)
            end
        end)
        scanning = false
        for _, raid in ipairs(raidsList) do
            if type(raid) == "table" and raid.id and not statuses[raid.id] then
                local linked = Cal.IsOn(raid.id)
                local recent = justAdded[raid.id] and (now - justAdded[raid.id] <= 15)
                statuses[raid.id] = (recent and linked) and "synced" or "open"
            end
        end
        return statuses
    end

    -- Einzelnen Termin per direktem Klick (Hardware-Event) mit dem Ingame-Kalender abgleichen.
    -- Rückgabe: "added" | "linked" | "error" | nil
    function Cal.SyncOne(id, onDone)
        local raid = Raids()[id]
        if not raid or not Cal.Available() or raid.st ~= "A" or raid.ts <= Now() or not CanManage(raid, OwnName()) then
            return nil
        end
        local hit = Find(raid.title, raid.ts)
        if hit then
            Store()[id] = Store()[id] or { seen = {} }
            Run(function(done)
                Read(id, function()
                    if type(onDone) == "function" then
                        pcall(onDone, "linked")
                    end
                    done()
                end)
            end)
            Say("Termin „" .. raid.title .. "“ ist im Ingame-Kalender vorhanden – Verknüpfung & Anmeldungs-Abgleich gestartet.")
            return "linked"
        end
        local ok = Add(raid)
        if ok then
            Store()[id] = { seen = {} }
            justAdded[id] = Now()
            Say("Termin „" .. raid.title .. "“ im Ingame-Kalender eingetragen.")
            SetCreatorStandby(raid)
            C_Timer.After(0.8, function()
                if type(onDone) == "function" then
                    pcall(onDone, "added")
                end
            end)
            return "added"
        end
        return "error"
    end

    -- startet erst nach der Gildenprüfung (RP:Init)
    function Cal.Start()
        if type(C_Timer) ~= "table" or type(C_Timer.NewTicker) ~= "function" then
            return
        end
        C_Timer.NewTicker(120, function()
            pcall(Cal.Poll)
        end)
        C_Timer.After(20, function()
            if C_Calendar and C_Calendar.OpenCalendar then
                pcall(C_Calendar.OpenCalendar)
            end
            pcall(Cal.Poll, true)
        end)
    end
end

function RP.SetWait(raid, name, on)
    local own = OwnName()
    if not CanManage(raid, own) then
        return
    end
    local t = Now()
    local old = raid.wl[name]
    if old and old.t >= t then
        t = old.t + 1
    end
    ApplyWait(raid, name, on, t, true)
    Send(table.concat({ "W", raid.id, name, on and "1" or "0", t, own }, "|"))
    if RefreshAll then
        RefreshAll()
    end
end

-- Spieler: sich selbst mit gewählter Rolle auf die Warteliste setzen
function RP.SelfWait(raid, role)
    local own = OwnName()
    if own == "" or not ROLES[role] then
        return
    end
    Respond(raid, "Y", role)
    local t = Now()
    local old = raid.wl[own]
    if old and old.t >= t then
        t = old.t + 1
    end
    ApplyWait(raid, own, true, t, true)
    Send(table.concat({ "W", raid.id, own, "1", t, own }, "|"))
    if RefreshAll then
        RefreshAll()
    end
end

-- Roster: Spieler auf Platz "to" setzen (0 = nicht eingeteilt); wer dort steht, tauscht auf den alten Platz.
-- Beim ersten Verschieben wird die ganze angezeigte Einteilung gespeichert, damit sie für alle gleich ist.
function RP.MoveSlot(raid, name, to)
    local own = OwnName()
    if not CanManage(raid, own) or KindOf(raid) == "G" then
        return
    end
    local L = BuildRoster(raid)
    if type(to) ~= "number" or to < 0 or to > L.total then
        return
    end
    local cur = {}
    for _, p in ipairs(L.players) do
        cur[p.name] = L.placed[p.name] or 0
    end
    local from = cur[name]
    if from == nil or from == to then
        return
    end
    local occupant = to > 0 and L.slotOf[to] or nil
    cur[name] = to
    if occupant and occupant.name ~= name then
        cur[occupant.name] = from
    end
    local pl = PL(raid)
    for pname, slot in pairs(cur) do
        local e = pl[pname]
        if not e or e.s ~= slot then
            local t = Now()
            if e and e.t >= t then
                t = e.t + 1
            end
            ApplySlot(raid, pname, slot, t)
            Send(table.concat({ "P", raid.id, pname, slot, t, own }, "|"))
        end
    end
    if RefreshAll then
        RefreshAll()
    end
end

function RP.SetInvite(raid, name, on)
    local own = OwnName()
    if not CanManage(raid, own) then
        return
    end
    local t = Now()
    local old = raid.inv[name]
    if old and old.t >= t then
        t = old.t + 1
    end
    ApplyInvite(raid, name, on, t)
    Send(table.concat({ "I", raid.id, name, on and "1" or "0", t, own }, "|"))
    if RefreshAll then
        RefreshAll()
    end
end

-- ---------------------------------------------------------------------------------------------
-- Erinnerungen (laufend geprüft)
-- ---------------------------------------------------------------------------------------------

local function ReminderInterval(raid, now)
    if raid.st ~= "A" then
        return nil
    end
    local untilStart = raid.ts - now
    if untilStart <= 0 then
        return nil
    end
    if untilStart <= K.SOON_WINDOW then
        return K.SOON_INTERVAL, "soon"
    end
    if untilStart <= K.HOUR_WINDOW then
        return K.HOUR_INTERVAL, "hour"
    end
    if untilStart > 86400 then
        return nil -- liegt mehr als einen Tag entfernt, kann nicht heute sein
    end
    local today, rd = Parts(now), Parts(raid.ts)
    if today.year == rd.year and today.month == rd.month and today.day == rd.day then
        return K.DAY_INTERVAL, "day"
    end
    return nil
end
RP.ReminderInterval = ReminderInterval
RP.GetOption = GetOption
RP.SetOption = SetOption

local function CheckReminders()
    local own = OwnName()
    if own == "" then
        return
    end
    local now = Now()
    -- offenes Einladungsfenster, das inzwischen erledigt ist
    if S.popupCurrent and S.popupCurrent.kind == "invite" then
        local raid = Raids()[S.popupCurrent.id]
        if not raid or raid.st ~= "A" or raid.su[own] or raid.ts <= now then
            ClosePopup()
        else
            RP.RefreshPopup()
        end
    elseif S.popupCurrent and S.popupCurrent.kind == "poll" then
        if RP.IsPollPopupStale and RP.IsPollPopupStale(S.popupCurrent.pollId) then
            ClosePopup()
        end
    end
    for id, raid in pairs(Raids()) do
        local m = Mine(id)
        if raid.st == "A" and raid.ts > now and not m.muted then
            local st = StatusOf(raid, own)
            local seriesResp = raid.sr and Mine("s:" .. raid.sr).resp
            if st == nil and seriesResp and IsAutoInvited(raid, own) then
                -- später eingetroffener Termin einer Serie, auf die schon geantwortet wurde
                Respond(raid, seriesResp.st, seriesResp.role)
            elseif st == nil and IsAutoInvited(raid, own) and KindOf(raid) == "R" and GetOption("invite") then
                -- bei einer Serie nur ein Fenster: für den ersten noch offenen Termin
                local lead = true
                if raid.sr then
                    for _, r in ipairs(RP.SeriesRaids(raid)) do
                        if r.id ~= raid.id and r.ts < raid.ts and StatusOf(r, own) == nil and IsAutoInvited(r, own) then
                            lead = false
                        end
                    end
                end
                if lead and (not m.remindAt or now >= m.remindAt) then
                    QueuePopup({ key = "inv:" .. id, kind = "invite", id = id, remindId = id, openId = id, title = "Raidtermin: " .. raid.title, text = InviteText(raid) })
                end
            elseif st == nil and not m.noticed and IsNoticeTarget(raid, own) and KindOf(raid) == "R" and GetOption("notice") then
                local lead = true
                if raid.sr then
                    for _, r in ipairs(RP.SeriesRaids(raid)) do
                        if r.id ~= raid.id and r.ts < raid.ts and StatusOf(r, own) == nil and not Mine(r.id).noticed and IsNoticeTarget(r, own) then
                            lead = false
                        end
                    end
                end
                if lead then
                    QueuePopup({ key = "ntc:" .. id, kind = "notice", id = id, openId = id, title = "Zur Kenntnisnahme: " .. raid.title, text = NoticeText(raid) })
                end
            elseif st == "Y" or st == "V" then
                local interval, stage = ReminderInterval(raid, now)
                if interval and GetOption(stage) and (not m.lastRemind or now - m.lastRemind >= interval) then
                    local minutes = math.max(1, math.floor((raid.ts - now) / 60 + 0.5))
                    local text
                    if raid.ts - now <= K.SOON_WINDOW then
                        text = string.format("Der %s „%s“ startet in %d Minuten (%s Uhr).", KIND_WORD[KindOf(raid)], raid.title, minutes, TimeStr(raid.ts))
                    else
                        text = string.format("Heute: %s „%s“ um %s Uhr.", KIND_WORD[KindOf(raid)], raid.title, TimeStr(raid.ts))
                    end
                    if QueuePopup({ key = "rem:" .. id, kind = "info", remindId = id, openId = id, title = "Erinnerung", text = text }) then
                        m.lastRemind = now
                    end
                end
            end
        end
    end
    if RP.CheckPollReminders then
        RP.CheckPollReminders()
    end
end
RP.CheckReminders = CheckReminders

S.steps = 0
S.ready = false
local function Step()
    if not ns.initialized then
        return
    end
    local now = Now()
    if not S.startedAt then
        S.startedAt = now
        return
    end
    if not S.ready then
        if now - S.startedAt < K.LOGIN_DELAY or OwnName() == "" then
            return
        end
        S.ready = true
        -- "nach dem nächsten Reload/Login" erinnern: gemerkte Verschiebungen aufheben
        local mine = DB().mine[OwnName()]
        if type(mine) == "table" then
            for _, m in pairs(mine) do
                m.remindAt = nil
            end
        end
        local pMine = DB().pollMine[OwnName()]
        if type(pMine) == "table" then
            for _, m in pairs(pMine) do
                m.remindAt = nil
            end
        end
        Prune()
        Send("Q")
    end
    S.steps = S.steps + 1
    if S.steps % K.PRUNE_EVERY == 0 then
        Prune()
    end
    CheckReminders()
end

-- alle 5 Sekunden (Erinnerungen laufen im Minutenbereich); ein Ticker statt Takt in jedem Bild spart Rechenzeit
-- Start nur für Mitglieder der Gilde: ns:Init (lua/Core.lua) ruft RP:Init erst nach der Gildenprüfung auf
function RP:Init()
    if S.started then
        return
    end
    S.started = true
    if type(C_Timer) == "table" and type(C_Timer.NewTicker) == "function" then
        C_Timer.NewTicker(K.TICK, Step)
    else
        local acc = 0
        local tickFrame = CreateFrame("Frame")
        tickFrame:SetScript("OnUpdate", function(_, elapsed)
            acc = acc + (elapsed or 0)
            if acc >= K.TICK then
                acc = 0
                Step()
            end
        end)
    end
    local function ImportPlannerMeta()
        if type(ns.ChronicleMeta) ~= "table" then
            return
        end
        local wm = math.floor(tonumber(ns.ChronicleMeta.plannerArchivedUntil) or 0)
        if wm > 0 and ApplyArchiveWatermark(wm) then
            if ns.Sync and type(ns.Sync.After) == "function" then
                ns.Sync:After(math.random(14, 24), function()
                    Send("AW|" .. wm)
                end)
            elseif type(C_Timer) == "table" and type(C_Timer.After) == "function" then
                C_Timer.After(math.random(14, 24), function()
                    Send("AW|" .. wm)
                end)
            end
        end
    end
    ImportPlannerMeta()
    if S.startEvents then
        S.startEvents()
    end
    if RP.Cal and RP.Cal.Start then
        RP.Cal.Start()
    end
    if RP.InitPolls then
        RP.InitPolls()
    end
end

local function MatchRaidKey(title)
    if type(title) ~= "string" or title == "" then
        return nil
    end
    local cleanTitle = (ns and type(ns.LowerUTF8) == "function") and ns:LowerUTF8(title) or title:lower()
    for _, def in ipairs(ns.Raids and ns.Raids.list or {}) do
        local deLow = def.de and ((ns and type(ns.LowerUTF8) == "function") and ns:LowerUTF8(def.de) or def.de:lower()) or nil
        local enLow = def.name and ((ns and type(ns.LowerUTF8) == "function") and ns:LowerUTF8(def.name) or def.name:lower()) or nil
        if (deLow and (cleanTitle == deLow or cleanTitle:find(deLow, 1, true)))
            or (enLow and (cleanTitle == enLow or cleanTitle:find(enLow, 1, true))) then
            return def.key
        end
    end
    return nil
end

local function FindConfirmedRaid(windowSec, graceAfterSec)
    local own = OwnName()
    if own == "" then
        return nil
    end
    local now = Now()
    windowSec = tonumber(windowSec) or 1800
    graceAfterSec = tonumber(graceAfterSec) or 600
    local best = nil
    for _, raid in pairs(Raids()) do
        if raid.st == "A" and KindOf(raid) == "R" and type(raid.ts) == "number"
            and raid.ts >= now - graceAfterSec and raid.ts <= now + windowSec then
            if StatusOf(raid, own) == "Y" then
                local br = BuildRoster(raid)
                if br and br.placed and br.placed[own] ~= nil then
                    if not best or raid.ts < best.ts then
                        best = {
                            id = raid.id,
                            title = raid.title,
                            raidKey = MatchRaidKey(raid.title),
                            ts = raid.ts,
                            minutesLeft = math.max(0, math.floor((raid.ts - now) / 60 + 0.5)),
                            leader = (type(raid.by) == "string" and raid.by ~= "") and raid.by or nil,
                        }
                    end
                end
            end
        end
    end
    return best
end

function RP.GetUpcomingConfirmedRaid(windowSec, graceAfterSec)
    return FindConfirmedRaid(windowSec or 1800, graceAfterSec or 600)
end

function RP.GetNextConfirmedRaid(maxHorizonSec)
    return FindConfirmedRaid(maxHorizonSec or (7 * 86400), 600)
end

-- ---------------------------------------------------------------------------------------------
-- Übergabe an Planner_UI.lua (Oberfläche). Die Datei wurde geteilt, weil Lua je Datei höchstens 200 lokale
-- Variablen erlaubt; alles, was die Oberfläche braucht, steht hier in RP.I.
-- ---------------------------------------------------------------------------------------------

RP.I = {
    K = K,
    S = S,
    WHITE = WHITE,
    ROLES = ROLES,
    ROLE_ORDER = ROLE_ORDER,
    KINDS = KINDS,
    KIND_NAME = KIND_NAME,
    KindOf = KindOf,
    NeedOf = NeedOf,
    CountText = CountText,
    SetRoleTexture = SetRoleTexture,
    RoleIconText = RoleIconText,
    RoleIconButton = RoleIconButton,
    Now = Now,
    OwnName = OwnName,
    Clean = Clean,
    NewId = NewId,
    DaysInMonth = DaysInMonth,
    Weekday = Weekday,
    MakeTs = MakeTs,
    Parts = Parts,
    TimeStr = TimeStr,
    DateStr = DateStr,
    RankOf = RankOf,
    IsLeader = IsLeader,
    IsOfficerOrGM = IsOfficerOrGM,
    IsKaderRank = IsKaderRank,
    IsNoticeRank = IsNoticeRank,
    CanViewTeams = CanViewTeams,
    IsAutoInvited = IsAutoInvited,
    IsMember = IsMember,
    CanManage = CanManage,
    IsEligible = IsEligible,
    DB = DB,
    Raids = Raids,
    CountRaids = CountRaids,
    StatusOf = StatusOf,
    Lists = Lists,
    RaidSize = RaidSize,
    BuildRoster = BuildRoster,
    Respond = Respond,
    QueuePopup = QueuePopup,
    ClosePopup = ClosePopup,
    PrintInfo = PrintInfo,
    MakePanelBackdrop = MakePanelBackdrop,
    MakeButton = MakeButton,
    DefaultRole = DefaultRole,
    MemberDefaultRole = MemberDefaultRole,
    KaderNoAddon = KaderNoAddon,
    SetTip = SetTip,
    ApplyRaid = ApplyRaid,
    ApplySignup = ApplySignup,
    ApplyWait = ApplyWait,
    ApplyInvite = ApplyInvite,
    SendAll = SendAll,
    OnMessage = OnMessage,
    GroupState = GroupState,
    CheckReminders = CheckReminders,
    Step = Step,
}
function RP.SetRefreshAll(fn)
    RefreshAll = fn
end
