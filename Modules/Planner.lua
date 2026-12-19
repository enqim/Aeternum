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
--   RP|Q                                       Anfrage nach dem aktuellen Stand (beim Login)

-- Gespeichert wird weiterhin unter AeternumDB.raidplan (frühere Bezeichnung), damit vorhandene Daten bleiben.
local MSG = "RP"
local MODULE_ID = "planner"

-- Verwalten aller Termine: Gildenmeister, Offiziere, Raid-Lead (jeder Termin zusätzlich vom Ersteller)
local LEADER_RANKS = { ["Gildenmeister"] = true, ["Offizier"] = true, ["Raid-Lead"] = true }
-- Zusätzlich wie Gildenmeister/Raid-Lead behandelt (zum Testen des Terminplaners)
local EXTRA_LEADERS = {}
ns.TestLeaders = EXTRA_LEADERS -- leer; Testcharaktere hier eintragen (wirkt auch im Support)
local INVITED_RANKS = { ["Gildenmeister"] = true, ["Offizier"] = true, ["Raid-Lead"] = true, ["Raid-Kader"] = true, ["Gildenbanker"] = true }

local REMIND_LATER = 7200        -- "Später erinnern": 2 Stunden (oder nach dem nächsten Reload/Login)
local DAY_INTERVAL = 7200        -- am Termintag alle 2 Stunden ...
local HOUR_WINDOW = 7200         -- ... in den letzten 2 Stunden vor Beginn ...
local HOUR_INTERVAL = 3600       -- ... stündlich ...
local SOON_WINDOW = 1800         -- ... in den letzten 30 Minuten ...
local SOON_INTERVAL = 600        -- ... alle 10 Minuten
local KEEP_AFTER = 2 * 86400     -- Raids bleiben bis 2 Tage nach dem Termin
local MAX_RAIDS = 40
local MAX_SIGNUPS = 120
local TITLE_MAX = 30
local NOTE_MAX = 60
local LOGIN_DELAY = 10           -- Sekunden nach dem Start bis Abgleich und Erinnerungen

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
local NEED_MAX = 40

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
    if t > NEED_MAX or h > NEED_MAX or d > NEED_MAX or t + h + d == 0 then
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

local ROLE_BIG_TEXTURE = "Interface\\LFGFrame\\UI-LFG-ICON-ROLES"
local ROLE_BIG_GRID = { T = { 1, 2 }, H = { 2, 1 }, D = { 2, 2 } }
local function SetRoleTexture(tex, role)
    local gx, gy = ROLE_BIG_GRID[role][1], ROLE_BIG_GRID[role][2]
    local cell = 67 / 256
    tex:SetTexture(ROLE_BIG_TEXTURE)
    tex:SetTexCoord((gx - 1) * cell, gx * cell, (gy - 1) * cell, gy * cell)
end

-- Rollen-Symbol als Text-Einschub (für Zeilen in Listen)
local function RoleIconText(role, size)
    local gx, gy = ROLE_BIG_GRID[role][1], ROLE_BIG_GRID[role][2]
    return string.format("|T%s:%d:%d:0:0:256:256:%d:%d:%d:%d|t", ROLE_BIG_TEXTURE, size, size,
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

local MONTHS = { "Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember" }
local WEEKDAYS = { "Mo", "Di", "Mi", "Do", "Fr", "Sa", "So" }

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

local BASE36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local function ToBase36(n)
    n = math.floor(tonumber(n) or 0)
    if n <= 0 then
        return "0"
    end
    local out = ""
    while n > 0 do
        local d = n % 36
        out = BASE36:sub(d + 1, d + 1) .. out
        n = math.floor(n / 36)
    end
    return out
end

local function NewId()
    local s = ToBase36(Now())
    for _ = 1, 3 do
        local d = math.random(1, 36)
        s = s .. BASE36:sub(d, d)
    end
    return s
end

local DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
local function DaysInMonth(y, m)
    if m == 2 and ((y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0) then
        return 29
    end
    return DAYS[m]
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
    return string.format("%s, %02d.%02d.%d, %s Uhr", WEEKDAYS[Weekday(t.year, t.month, t.day)], t.day, t.month, t.year, TimeStr(ts))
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
    if EXTRA_LEADERS[name] then
        return true
    end
    local rank, index = RankOf(name)
    return index == 0 or (rank ~= nil and LEADER_RANKS[rank] == true)
end

-- Mitglied der Gilde (laut Gildenliste); Termine anlegen darf jedes Mitglied
local function IsMember(name)
    if EXTRA_LEADERS[name] then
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

local function IsInvitedRank(name)
    if EXTRA_LEADERS[name] then
        return true
    end
    local rank, index = RankOf(name)
    return index == 0 or (rank ~= nil and INVITED_RANKS[rank] == true)
end

local function IsEligible(raid, name)
    if raid and KindOf(raid) ~= "R" then
        return true -- Dungeons und allgemeine Termine stehen allen Mitgliedern offen
    end
    if IsInvitedRank(name) then
        return true
    end
    local inv = raid and raid.inv and raid.inv[name]
    return inv ~= nil and inv.on == true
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
    local limit = Now() - KEEP_AFTER
    local raids = Raids()
    for id, r in pairs(raids) do
        if type(r) ~= "table" or type(r.ts) ~= "number" or r.ts < limit then
            raids[id] = nil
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
            if raid.title == Clean(def.de or def.name, TITLE_MAX) or raid.title == Clean(def.name, TITLE_MAX) then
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
local popupQueue = {}
local popupCurrent
local popupRole
local RefreshAll -- unten

local Respond

local function ClosePopup()
    if popup then
        popup:Hide()
    end
    popupCurrent = nil
    if #popupQueue > 0 then
        local nextItem = table.remove(popupQueue, 1)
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

local function MakeButton(parent, text, width, height)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(width, height or 24)
    btn:RegisterForClicks("LeftButtonUp")
    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetTexture(WHITE)
    btn.bg:SetAllPoints(btn)
    local function Line()
        local t = btn:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE)
        t:SetVertexColor(0.29, 0.33, 0.31, 0.9)
        return t
    end
    local top, left, right = Line(), Line(), Line()
    local px = ns:PixelSize(top)
    top:SetHeight(px)
    top:SetPoint("TOPLEFT")
    top:SetPoint("TOPRIGHT")
    left:SetWidth(px)
    left:SetPoint("TOPLEFT")
    left:SetPoint("BOTTOMLEFT")
    right:SetWidth(px)
    right:SetPoint("TOPRIGHT")
    right:SetPoint("BOTTOMRIGHT")
    btn.bottomBorder = btn:CreateTexture(nil, "BORDER")
    btn.bottomBorder:SetTexture(WHITE)
    btn.bottomBorder:SetPoint("BOTTOMLEFT")
    btn.bottomBorder:SetPoint("BOTTOMRIGHT")
    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(1, 1, 1, 0.10)
    hl:SetAllPoints(btn)
    btn.label = btn:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    btn.label:SetPoint("CENTER")
    btn.label:SetText(text or "")
    -- Zustand: "action" (Aktion), "active" (gewählt), "plain"
    function btn:SetLook(kind)
        if kind == "active" then
            self.bg:SetVertexColor(0.30, 0.34, 0.31, 1)
            self.bottomBorder:SetHeight(3)
            self.bottomBorder:SetVertexColor(0.66, 0.70, 0.58, 1)
            ns.UI:SetActiveColor(self.label)
        elseif kind == "plain" then
            self.bg:SetVertexColor(0.14, 0.17, 0.16, 1)
            self.bottomBorder:SetHeight(ns:PixelSize(self.bottomBorder))
            self.bottomBorder:SetVertexColor(0.29, 0.33, 0.31, 0.8)
            self.label:SetTextColor(0.64, 0.67, 0.60)
        else
            self.bg:SetVertexColor(0.25, 0.31, 0.26, 1)
            self.bottomBorder:SetHeight(2)
            self.bottomBorder:SetVertexColor(0.66, 0.70, 0.58, 1)
            self.label:SetTextColor(0.96, 0.90, 0.60)
        end
    end
    btn:SetLook("action")
    return btn
end

-- gemeinsam genutzt (Einstellungen): gleiche Buttons und Rollensymbole wie im Terminplaner
ns.UI.CreateButton = MakeButton
ns.UI.SetRoleTexture = SetRoleTexture
ns.UI.RoleIconButton = RoleIconButton

-- Standardrolle: im Addon gewählt (Einstellungen > Charakter), sonst aus der Gildennotiz; ohne beides keine Vorgabe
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
    head.name = head:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    head.name:SetPoint("LEFT", head.logo, "RIGHT", 8, 0)
    head.name:SetText("Aeternum")
    do
        local fontPath = head.name:GetFont()
        if fontPath then
            head.name:SetFont(fontPath, 16, "OUTLINE")
        end
    end
    head.name:SetTextColor(0.93, 0.94, 0.89)
    head.guild = head:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    head.guild:SetPoint("BOTTOMLEFT", head.name, "BOTTOMRIGHT", 5, 1)
    head.guild:SetText("– " .. (ns.GUILD_NAME or ""))
    head.guild:SetTextColor(0.66, 0.70, 0.58)
    popup.title = popup:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    popup.title:SetPoint("TOP", popup, "TOP", 0, -56)
    popup.title:SetWidth(390)
    ns.UI:SetActiveColor(popup.title)
    popup.text = popup:CreateFontString(nil, "ARTWORK", "GameFontNormal")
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
            popupRole = self.role
            RP.RefreshPopup()
        end)
        popup.roleButtons[role] = b
    end
    popup.hint = popup:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    popup.hint:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -22, -144)
    popup.hint:SetWidth(240)
    popup.hint:SetJustifyH("RIGHT")
    popup.hint:SetTextColor(0.90, 0.45, 0.40)

    popup.roleLabel = popup:CreateFontString(nil, "ARTWORK", "GameFontNormal")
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
    popup.open = MakeButton(popup, "Termin öffnen", 100, 28)
    popup.open:SetLook("plain")
    popup.open:SetScript("OnClick", function()
        local item = popupCurrent
        local id = item and item.openId
        ClosePopup()
        if id and RP.OpenRaid then
            RP.OpenRaid(id)
        end
    end)
    popup.ok = MakeButton(popup, "OK", 150, 28)
    popup.ok:SetPoint("BOTTOM", popup, "BOTTOM", 0, 16)
    popup.noMore = MakeButton(popup, "Nicht mehr erinnern", 180, 28)
    popup.noMore:SetLook("plain")
    popup.noMore:SetScript("OnClick", function()
        local item = popupCurrent
        if item and item.remindId then
            local raid = Raids()[item.remindId]
            for _, r in ipairs(raid and RP.SeriesRaids(raid) or { { id = item.remindId } }) do
                Mine(r.id).muted = true -- gilt nur für diesen Termin (bei einer Serie für alle ihre Termine)
            end
        end
        ClosePopup()
    end)

    popup.accept:SetScript("OnClick", function()
        local item = popupCurrent
        if not item or item.kind ~= "invite" then
            return
        end
        if not popupRole then
            popup.hint:SetText("Bitte zuerst eine Rolle wählen.")
            return
        end
        local raid = Raids()[item.id]
        if raid then
            RP.RespondSeries(raid, "Y", popupRole)
        end
        ClosePopup()
    end)
    popup.maybe:SetScript("OnClick", function()
        local item = popupCurrent
        if not item or item.kind ~= "invite" then
            return
        end
        if not popupRole then
            popup.hint:SetText("Bitte zuerst eine Rolle wählen.")
            return
        end
        local raid = Raids()[item.id]
        if raid then
            RP.RespondSeries(raid, "V", popupRole)
        end
        ClosePopup()
    end)
    popup.decline:SetScript("OnClick", function()
        local item = popupCurrent
        if item and item.kind == "invite" then
            local raid = Raids()[item.id]
            if raid then
                RP.RespondSeries(raid, "N", popupRole)
            end
        end
        ClosePopup()
    end)
    popup.later:SetScript("OnClick", function()
        local item = popupCurrent
        if item and item.kind == "invite" then
            local raid = Raids()[item.id]
            for _, r in ipairs(raid and RP.SeriesRaids(raid) or { { id = item.id } }) do
                Mine(r.id).remindAt = Now() + REMIND_LATER
            end
        end
        ClosePopup()
    end)
    popup.ok:SetScript("OnClick", ClosePopup)
    SetTip(popup.accept, "Annehmen", "Du nimmst teil, mit der oben gewählten Rolle.")
    SetTip(popup.maybe, "Vorläufig", "Du kommst voraussichtlich, bist aber noch nicht sicher. Mit der oben gewählten Rolle.")
    SetTip(popup.decline, "Ablehnen", "Du nimmst nicht teil.")
    SetTip(popup.later, "Später erinnern", "Das Fenster erscheint in 2 Stunden erneut.")
    SetTip(popup.noMore, "Nicht mehr erinnern", "Keine weiteren Erinnerungen für diesen Termin.")
    SetTip(popup.ok, "OK", "Schließt das Fenster.")
    SetTip(popup.open, "Termin öffnen", "Öffnet den Termin mit allen Details im Terminplaner.")
    return popup
end

function RP.RefreshPopup()
    local item = popupCurrent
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
        b:SetLook(popupRole == role and "active" or "plain")
    end
    if popupRole then
        popup.hint:SetText("")
    end
end

function RP.ShowPopup(item)
    BuildPopup()
    if popupCurrent then
        popupQueue[#popupQueue + 1] = item
        return
    end
    popupCurrent = item
    popup.title:SetText(item.title or "Terminplaner")
    popup.text:SetText(item.text or "")
    popup.hint:SetText("")
    local isInvite = item.kind == "invite"
    for _, b in pairs(popup.roleButtons) do
        b:SetShown(isInvite)
    end
    popup.accept:SetShown(isInvite)
    popup.decline:SetShown(isInvite)
    popup.maybe:SetShown(isInvite)
    popup.later:SetShown(isInvite)
    popup.ok:SetShown(not isInvite)
    local canMute = item.remindId ~= nil
    local canOpen = item.openId ~= nil
    popup.noMore:SetShown(canMute)
    popup.noMore:ClearAllPoints()
    popup.ok:ClearAllPoints()
    popup.open:ClearAllPoints()
    popup.open:SetShown(canOpen)
    popup.roleLabel:SetShown(isInvite)
    local height = 214
    if isInvite then
        -- kompakt: alles von oben nach Textlänge anordnen, keine festen Leerräume
        local th, xh = tonumber(popup.title:GetStringHeight()), tonumber(popup.text:GetStringHeight())
        local y0 = 56 + (th and th > 0 and th or 18) + 10 + (xh and xh > 0 and xh or 14) + 12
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
    elseif canMute then
        popup.ok:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 22, 16)
        popup.noMore:SetPoint("BOTTOMRIGHT", popup, "BOTTOMRIGHT", -22, 16)
        popup.ok:SetWidth(178)
        popup.noMore:SetWidth(178)
        if canOpen then
            popup.open:SetWidth(378)
            popup.open:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 22, 52)
            height = 250
        end
    elseif canOpen then
        popup.ok:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", 22, 16)
        popup.ok:SetWidth(178)
        popup.open:SetWidth(178)
        popup.open:SetPoint("BOTTOMRIGHT", popup, "BOTTOMRIGHT", -22, 16)
    else
        popup.ok:SetPoint("BOTTOM", popup, "BOTTOM", 0, 16)
        popup.ok:SetWidth(150)
    end
    popup:SetWidth(isInvite and 500 or 420)
    popup:SetHeight(height)
    if isInvite then
        popupRole = DefaultRole()
        RP.RefreshPopup()
    end
    popup:Show()
end

local function QueuePopup(item)
    if popupCurrent and popupCurrent.key == item.key then
        return false
    end
    for _, q in ipairs(popupQueue) do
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
    local title = Clean(d.title, TITLE_MAX)
    if title == "" then
        return false
    end
    local raids = Raids()
    local old = raids[d.id]
    if old and old.rev >= d.rev then
        return false
    end
    if not old and CountRaids() >= MAX_RAIDS then
        return false
    end
    local prevTs, prevSt = old and old.ts, old and old.st
    local r = old or { id = d.id, su = {}, inv = {}, wl = {}, pl = {} }
    r.rev, r.ts, r.st = d.rev, d.ts, d.st
    r.ed = Clean(d.ed, 24)
    r.by = Clean(d.by, 24)
    r.title = title
    r.note = Clean(d.note, NOTE_MAX)
    r.need = ParseNeed(d.need)
    r.kind = KIND_NAME[d.kind] and d.kind or "R"
    r.sr = (type(d.sr) == "string" and #d.sr >= 1 and #d.sr <= 16 and d.sr:match("^[%w]+$")) and d.sr or r.sr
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
        if n >= MAX_SIGNUPS then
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
        if n >= MAX_SIGNUPS then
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
        ns.Sync:Enqueue(MSG .. "|" .. body, channel or "GUILD", target)
    end
end

local function SendRaid(r, channel, target)
    local parts = { "R", r.id, r.rev, r.ts, r.st, r.ed or "", r.by or "", r.title, r.note or "", NeedString(r.need), KindOf(r) }
    if r.sr then
        parts[#parts + 1] = r.sr -- Serien-Kennung (nur bei Serienterminen)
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
    local limit = Now() - 86400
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
end

local lastReply = {}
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

local function OnMessage(parts, channel, shortSender)
    local op = parts[2]
    local from = ns:ResolveGuildMemberName(shortSender) or shortSender
    local changed = false
    if op == "R" then
        local d = {
            id = parts[3], rev = tonumber(parts[4]), ts = tonumber(parts[5]), st = parts[6],
            ed = parts[7], by = parts[8], title = parts[9], note = parts[10], need = parts[11], kind = parts[12], sr = parts[13],
        }
        local known = Raids()[d.id or ""]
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
    elseif op == "Q" then
        if from ~= OwnName() and CountRaids() > 0 and (lastReply[from] or 0) + 90 < Now() then
            lastReply[from] = Now()
            local delay = 2 + math.random() * 10
            if ns.Sync and ns.Sync.After then
                ns.Sync:After(delay, function()
                    SendAll(from)
                end)
            end
        end
    end
    if changed and RefreshAll then
        RefreshAll()
    end
end

if ns.Sync and type(ns.Sync.RegisterHandler) == "function" then
    ns.Sync:RegisterHandler(MSG, OnMessage)
end

-- Eingeladene Spieler (Name -> Zeit) und Namen, die der Server als nicht online meldete
local invitedNames = {}
local missingNames = {} -- Server meldete beim Einladen: kein Spieler mit diesem Namen online

-- Gruppenänderungen: Roster-Anzeige (Wer ist schon in der Gruppe) aktualisieren
do
    local ev = CreateFrame("Frame")
    if type(ev.RegisterEvent) == "function" then
        pcall(ev.RegisterEvent, ev, "GROUP_ROSTER_UPDATE")
        pcall(ev.RegisterEvent, ev, "CHAT_MSG_SYSTEM")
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
                if next(invitedNames) == nil then
                    return
                end
                local who = notFoundPattern and type(msg) == "string" and msg:match(notFoundPattern)
                if not who then
                    return
                end
                local lwho = who:lower()
                local hit = false
                for name in pairs(invitedNames) do
                    if name:lower() == lwho then
                        invitedNames[name] = nil
                        missingNames[name] = true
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
local inviteRun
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
local INVITE_PENDING = 90
local function GroupState(name)
    local now = Now()
    local anyPending = false
    for n, t in pairs(invitedNames) do
        if now - t <= INVITE_PENDING then
            anyPending = true
        else
            invitedNames[n] = nil
        end
    end
    local inGroup = type(IsInGroup) == "function" and IsInGroup()
    if not inGroup and not anyPending and not next(missingNames) then
        return nil
    end
    if name == OwnName() or (inGroup and GroupHas(name)) then
        return "in"
    end
    if missingNames[name] then
        return "missing"
    end
    if invitedNames[name] then
        return "pending"
    end
    return "out"
end

function RP.InviteRoster(raid)
    if not CanManage(raid, OwnName()) or KindOf(raid) == "G" then
        return
    end
    if inviteRun then
        PrintInfo("Die Einladungen laufen schon.")
        return
    end
    local invite = (type(C_PartyInfo) == "table" and C_PartyInfo.InviteUnit) or InviteUnit
    if type(invite) ~= "function" then
        return
    end
    local inGroup = type(IsInGroup) == "function" and IsInGroup()
    if inGroup and type(UnitIsGroupLeader) == "function" and not UnitIsGroupLeader("player") then
        PrintInfo("Nur der Gruppenleiter kann einladen.")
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
    inviteRun = true
    local function Step()
        if #queue == 0 then
            inviteRun = nil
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
            inviteRun = nil
            PrintInfo("Gruppe ist voll. Bitte in einen Schlachtzug umwandeln und den Button erneut drücken.")
            return
        end
        local name = table.remove(queue, 1)
        missingNames[name] = nil
        invite(name)
        invitedNames[name] = Now()
        if RefreshAll then
            RefreshAll()
        end
        if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
            C_Timer.After(1, Step)
        else
            inviteRun = nil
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

-- Leiter setzt den Status eines Spielers: "W" Warteliste, "V" vorläufig, "N" abgelehnt,
-- "Y" angemeldet (landet unter "Nicht eingeteilt", von dort ins Roster ziehen)
function RP.SetStatus(raid, name, st)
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
        local role = su and su.r or "D"
        local t = NextT(su)
        ApplySignup(raid, name, role, st, t)
        Send(table.concat({ "T", raid.id, name, role, st, t, own }, "|"))
    else
        local t = NextT(ex)
        ApplyExt(raid, name, ex.r, true, t, st)
        Send(table.concat({ "X", raid.id, name, ex.r, st, "1", t, own }, "|"))
    end
    if st == "Y" and KindOf(raid) ~= "G" then
        RP.MoveSlot(raid, name, 0) -- nicht eingeteilt
    end
    if RefreshAll then
        RefreshAll()
    end
end

-- Rechtsklick-Menü eines Spielers im Roster oder in den Listen (nur Verwalter)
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
        elseif st == "V" or st == "W" or st == "N" then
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
    -- WoW-Status -> Planer: 1 Zugesagt, 3 Bestätigt, 5 Warteposition, 6 Angemeldet -> Y; 8 Vorläufig -> V; 2 Abgelehnt, 4 Nicht dabei -> N
    local MAP = { [1] = "Y", [3] = "Y", [5] = "Y", [6] = "Y", [8] = "V", [2] = "N", [4] = "N" }
    local jobs, running = {}, false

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
        pcall(function()
            local before = C_Calendar.GetMonthInfo and C_Calendar.GetMonthInfo(0)
            C_Calendar.SetAbsMonth(d.month, d.year)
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
            if before and before.month and before.year then
                C_Calendar.SetAbsMonth(before.month, before.year)
            end
        end)
        return hit
    end

    local function Add(raid)
        local kind = KindOf(raid)
        local d = Parts(raid.ts)
        local ok, err = pcall(function()
            C_Calendar.CreateGuildSignUpEvent()
            C_Calendar.EventSetTitle(ns:TruncateUTF8(raid.title, 30))
            if C_Calendar.EventSetDescription then
                C_Calendar.EventSetDescription("Angelegt mit Aeternum. Anmeldung hier oder im Addon.")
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

    -- Anmeldungen aus dem Kalender in den Planer übernehmen
    local function Sync(raid, entry, invites)
        local seen = entry.seen
        for _, x in ipairs(invites) do
            local name = ns:StripRealm(x.name)
            local st = MAP[x.status]
            if st and not x.creator and name ~= "" and IsMember(name) and IsEligible(raid, name) then
                local cur = raid.su[name] and raid.su[name].s
                local last = seen[name]
                -- erstes Mal: nur eintragen, wenn der Planer noch nichts von dieser Person weiß; danach nur bei Änderung im Kalender
                local apply
                if last == nil then
                    apply = raid.su[name] == nil and not (raid.ex and raid.ex[name])
                else
                    apply = last ~= x.status
                end
                seen[name] = x.status
                if apply and cur ~= st then
                    RP.SetStatus(raid, name, st)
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

    if type(C_Timer) == "table" and type(C_Timer.NewTicker) == "function" then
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
    if untilStart <= SOON_WINDOW then
        return SOON_INTERVAL, "soon"
    end
    if untilStart <= HOUR_WINDOW then
        return HOUR_INTERVAL, "hour"
    end
    local today, rd = Parts(now), Parts(raid.ts)
    if today.year == rd.year and today.month == rd.month and today.day == rd.day then
        return DAY_INTERVAL, "day"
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
    if popupCurrent and popupCurrent.kind == "invite" then
        local raid = Raids()[popupCurrent.id]
        if not raid or raid.st ~= "A" or raid.su[own] or raid.ts <= now then
            ClosePopup()
        else
            RP.RefreshPopup()
        end
    end
    for id, raid in pairs(Raids()) do
        local m = Mine(id)
        if raid.st == "A" and raid.ts > now and not m.muted then
            local st = StatusOf(raid, own)
            local seriesResp = raid.sr and Mine("s:" .. raid.sr).resp
            if st == nil and seriesResp and IsEligible(raid, own) then
                -- später eingetroffener Termin einer Serie, auf die schon geantwortet wurde
                Respond(raid, seriesResp.st, seriesResp.role)
            elseif st == nil and IsEligible(raid, own) and KindOf(raid) == "R" and GetOption("invite") then
                -- bei einer Serie nur ein Fenster: für den ersten noch offenen Termin
                local lead = true
                if raid.sr then
                    for _, r in ipairs(RP.SeriesRaids(raid)) do
                        if r.id ~= raid.id and r.ts < raid.ts and StatusOf(r, own) == nil and IsEligible(r, own) then
                            lead = false
                        end
                    end
                end
                if lead and (not m.remindAt or now >= m.remindAt) then
                    QueuePopup({ key = "inv:" .. id, kind = "invite", id = id, remindId = id, openId = id, title = "Raidtermin: " .. raid.title, text = InviteText(raid) })
                end
            elseif st == "Y" or st == "V" then
                local interval, stage = ReminderInterval(raid, now)
                if interval and GetOption(stage) and (not m.lastRemind or now - m.lastRemind >= interval) then
                    local minutes = math.max(1, math.floor((raid.ts - now) / 60 + 0.5))
                    local text
                    if raid.ts - now <= SOON_WINDOW then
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
end
RP.CheckReminders = CheckReminders

local startedAt
local ready = false
local function Step()
    if not ns.initialized then
        return
    end
    local now = Now()
    if not startedAt then
        startedAt = now
        return
    end
    if not ready then
        if now - startedAt < LOGIN_DELAY or OwnName() == "" then
            return
        end
        ready = true
        -- "nach dem nächsten Reload/Login" erinnern: gemerkte Verschiebungen aufheben
        local mine = DB().mine[OwnName()]
        if type(mine) == "table" then
            for _, m in pairs(mine) do
                m.remindAt = nil
            end
        end
        Prune()
        Send("Q")
    end
    Prune()
    CheckReminders()
end

-- alle 2 Sekunden; ein Ticker statt Takt in jedem Bild spart Rechenzeit
if type(C_Timer) == "table" and type(C_Timer.NewTicker) == "function" then
    C_Timer.NewTicker(2, Step)
else
    local acc = 0
    local tickFrame = CreateFrame("Frame")
    tickFrame:SetScript("OnUpdate", function(_, elapsed)
        acc = acc + (elapsed or 0)
        if acc >= 2 then
            acc = 0
            Step()
        end
    end)
end

-- ---------------------------------------------------------------------------------------------
-- Oberfläche: Kalender
-- ---------------------------------------------------------------------------------------------

local CELL_W, CELL_H = 72, 56
local rootFrame
local viewYear, viewMonth
local selDate -- { y, m, d }
local selRaidId
local cells = {}
local monthLabel
local detail = {}
local board = { cards = {}, filter = {} }
local mode = "R" -- Ansicht: "cal" (Kalender) oder Terminart "R", "D", "G"
local menu = { buttons = {} }
local calView
local MENU_W = 184
local MENU_ITEMS = {
    { id = "cal", text = "Kalender", icon = "Interface\\Icons\\INV_Misc_PocketWatch_01" },
    { id = "R", text = "Raids", icon = "Interface\\AddOns\\Aeternum\\Media\\raid_111.tga" },
    { id = "D", text = "Dungeons", icon = "Interface\\Icons\\achievement_dungeon_classicdungeonmaster" },
    { id = "Q", text = "Gruppen", icon = "Interface\\Icons\\INV_Misc_Map_01" },
    { id = "G", text = "Allgemein", icon = "Interface\\AddOns\\Aeternum\\Media\\Emblem.tga", bg = { 0.19, 0.22, 0.21 } },
}
local editDialog, inviteDialog, extDialog
local inputCount = 0

local function MakeInput(parent, width, numeric, maxLetters)
    inputCount = inputCount + 1
    -- flaches Eingabefeld ohne Vorlage: Rahmen und Text liegen genau im Feld, Zahlen stehen mittig
    local box = CreateFrame("EditBox", "AeternumPlannerInput" .. inputCount, parent)
    box:SetSize(width, 22)
    box:SetAutoFocus(false)
    box:SetFontObject("GameFontHighlight")
    box:SetTextInsets(6, 6, 0, 0)
    local bg = box:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(WHITE)
    bg:SetVertexColor(0.04, 0.05, 0.05, 1)
    bg:SetAllPoints(box)
    local function Edge()
        local t = box:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE)
        t:SetVertexColor(0.29, 0.33, 0.31, 1)
        return t
    end
    local et, eb, el, er = Edge(), Edge(), Edge(), Edge()
    local px = ns:PixelSize(et)
    ns:PixelSize(eb); ns:PixelSize(el); ns:PixelSize(er)
    et:SetHeight(px); et:SetPoint("TOPLEFT"); et:SetPoint("TOPRIGHT")
    eb:SetHeight(px); eb:SetPoint("BOTTOMLEFT"); eb:SetPoint("BOTTOMRIGHT")
    el:SetWidth(px); el:SetPoint("TOPLEFT"); el:SetPoint("BOTTOMLEFT")
    er:SetWidth(px); er:SetPoint("TOPRIGHT"); er:SetPoint("BOTTOMRIGHT")
    box:HookScript("OnEditFocusGained", function()
        et:SetVertexColor(0.66, 0.70, 0.58, 1)
        eb:SetVertexColor(0.66, 0.70, 0.58, 1)
        el:SetVertexColor(0.66, 0.70, 0.58, 1)
        er:SetVertexColor(0.66, 0.70, 0.58, 1)
    end)
    box:HookScript("OnEditFocusLost", function()
        et:SetVertexColor(0.29, 0.33, 0.31, 1)
        eb:SetVertexColor(0.29, 0.33, 0.31, 1)
        el:SetVertexColor(0.29, 0.33, 0.31, 1)
        er:SetVertexColor(0.29, 0.33, 0.31, 1)
    end)
    if numeric then
        box:SetNumeric(true)
        box:SetJustifyH("CENTER")
    else
        box:SetJustifyH("LEFT")
    end
    if maxLetters then
        box:SetMaxLetters(maxLetters)
    end
    box:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    return box
end

local function DayKey(y, m, d)
    return y * 10000 + m * 100 + d
end

local function RaidsByDay()
    local map = {}
    for _, r in pairs(Raids()) do
        if r.st ~= "D" then
            local t = Parts(r.ts)
            local key = DayKey(t.year, t.month, t.day)
            map[key] = map[key] or {}
            table.insert(map[key], r)
        end
    end
    for _, list in pairs(map) do
        table.sort(list, function(a, b)
            return a.ts < b.ts
        end)
    end
    return map
end

local function SelectedRaid()
    return selRaidId and Raids()[selRaidId] or nil
end

local function GoToday()
    local t = Parts(Now())
    viewYear, viewMonth = t.year, t.month
    selDate = { t.year, t.month, t.day }
    selRaidId = nil
end

local function ShiftMonth(delta)
    viewMonth = viewMonth + delta
    if viewMonth < 1 then
        viewMonth = 12
        viewYear = viewYear - 1
    elseif viewMonth > 12 then
        viewMonth = 1
        viewYear = viewYear + 1
    end
end

-- Datumsauswahl: kleiner Kalender, Tag anklicken
local datePicker, datePickerCatcher
local pickY, pickM

local function DateText(d)
    return string.format("%s, %02d.%02d.%d", WEEKDAYS[Weekday(d[1], d[2], d[3])], d[3], d[2], d[1])
end

local function RefreshDatePicker()
    local p = datePicker
    if not p or not p:IsShown() then
        return
    end
    p.month:SetText(string.format("%s %d", MONTHS[pickM], pickY))
    local first = Weekday(pickY, pickM, 1)
    local days = DaysInMonth(pickY, pickM)
    local t = Parts(Now())
    local sel = p.owner and p.owner.date
    for i = 1, 42 do
        local b = p.days[i]
        local d = i - (first - 1)
        if d >= 1 and d <= days then
            b.day = d
            b.label:SetText(tostring(d))
            local isSel = sel and sel[1] == pickY and sel[2] == pickM and sel[3] == d
            local isToday = t.year == pickY and t.month == pickM and t.day == d
            local past = DayKey(pickY, pickM, d) < DayKey(t.year, t.month, t.day)
            b.sel:SetShown(isSel and true or false)
            if isSel then
                b.label:SetTextColor(1, 1, 0.9)
            elseif isToday then
                ns.UI:SetActiveColor(b.label)
            elseif past then
                b.label:SetTextColor(0.45, 0.47, 0.43)
            else
                b.label:SetTextColor(0.87, 0.89, 0.83)
            end
            b:Show()
        else
            b.day = nil
            b:Hide()
        end
    end
end

local function CloseDatePicker()
    if datePicker then
        datePicker:Hide()
    end
    if datePickerCatcher then
        datePickerCatcher:Hide()
    end
end

local function OpenDatePicker(owner)
    if not datePicker then
        datePickerCatcher = CreateFrame("Button", nil, UIParent)
        datePickerCatcher:SetAllPoints(UIParent)
        datePickerCatcher:SetFrameStrata("DIALOG")
        datePickerCatcher:SetFrameLevel(70)
        datePickerCatcher:SetScript("OnClick", CloseDatePicker)
        datePickerCatcher:Hide()

        local p = CreateFrame("Frame", nil, UIParent)
        p:SetFrameStrata("DIALOG")
        p:SetFrameLevel(80)
        p:SetSize(7 * 30 + 20, 28 + 20 + 6 * 26 + 16)
        p:EnableMouse(true)
        MakePanelBackdrop(p, 0.06, 0.08, 0.07, 0.99)
        p.month = p:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        p.month:SetPoint("TOP", p, "TOP", 0, -10)
        ns.UI:SetActiveColor(p.month)
        local prev = MakeButton(p, "<", 26, 20)
        prev:SetPoint("TOPLEFT", p, "TOPLEFT", 8, -7)
        prev:SetScript("OnClick", function()
            pickM = pickM - 1
            if pickM < 1 then
                pickM, pickY = 12, pickY - 1
            end
            RefreshDatePicker()
        end)
        local nextB = MakeButton(p, ">", 26, 20)
        nextB:SetPoint("TOPRIGHT", p, "TOPRIGHT", -8, -7)
        nextB:SetScript("OnClick", function()
            pickM = pickM + 1
            if pickM > 12 then
                pickM, pickY = 1, pickY + 1
            end
            RefreshDatePicker()
        end)
        for i = 1, 7 do
            local fs = p:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
            fs:SetPoint("TOPLEFT", p, "TOPLEFT", 10 + (i - 1) * 30, -34)
            fs:SetWidth(30)
            fs:SetText(WEEKDAYS[i])
            fs:SetTextColor(0.66, 0.70, 0.58)
        end
        p.days = {}
        for i = 1, 42 do
            local b = CreateFrame("Button", nil, p)
            b:SetSize(28, 24)
            local col, row = (i - 1) % 7, math.floor((i - 1) / 7)
            b:SetPoint("TOPLEFT", p, "TOPLEFT", 11 + col * 30, -50 - row * 26)
            b.sel = b:CreateTexture(nil, "BACKGROUND")
            b.sel:SetTexture(WHITE)
            b.sel:SetVertexColor(0.30, 0.34, 0.31, 1)
            b.sel:SetAllPoints(b)
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetTexture(WHITE)
            hl:SetVertexColor(0.66, 0.70, 0.58, 0.25)
            hl:SetAllPoints(b)
            b.label = b:CreateFontString(nil, "ARTWORK", "GameFontNormal")
            b.label:SetPoint("CENTER")
            b:SetScript("OnClick", function(self)
                local o = p.owner
                if self.day and o then
                    o.date = { pickY, pickM, self.day }
                    o.dateBtn.label:SetText(DateText(o.date))
                end
                CloseDatePicker()
            end)
            p.days[i] = b
        end
        p:SetScript("OnHide", function()
            if datePickerCatcher then
                datePickerCatcher:Hide()
            end
        end)
        p:Hide()
        datePicker = p
    end
    datePicker.owner = owner
    local d = owner.date or { Parts(Now()).year, Parts(Now()).month, 1 }
    pickY, pickM = d[1], d[2]
    datePicker:ClearAllPoints()
    datePicker:SetPoint("TOPLEFT", owner.dateBtn, "BOTTOMLEFT", 0, -2)
    datePickerCatcher:Show()
    datePicker:Show()
    RefreshDatePicker()
end

-- Standardbesetzung (Tank/Heiler/Schaden) je Gruppengröße für neue Termine
local NEED_DEFAULT = {
    [5] = { T = 1, H = 1, D = 3 },
    [10] = { T = 2, H = 2, D = 6 },
    [20] = { T = 2, H = 4, D = 14 },
    [40] = { T = 4, H = 10, D = 26 },
}

-- Maustaste halten: Zähler läuft nach kurzer Pause automatisch weiter (links hoch, rechts runter)
local function HoldRepeat(btn, step)
    local delta, acc = 1, 0
    local function Stop()
        btn:SetScript("OnUpdate", nil)
    end
    btn:SetScript("OnMouseDown", function(_, button)
        if button ~= "LeftButton" and button ~= "RightButton" then
            return
        end
        delta = button == "RightButton" and -1 or 1
        step(delta)
        acc = -0.4 -- erst nach 0,4 s wiederholen
        btn:SetScript("OnUpdate", function(_, elapsed)
            acc = acc + (elapsed or 0)
            if acc >= 0.1 then
                acc = 0
                step(delta)
            end
        end)
    end)
    btn:SetScript("OnMouseUp", Stop)
    btn:HookScript("OnLeave", Stop)
    btn:HookScript("OnHide", Stop)
end

local function OpenEdit(raid, defaultKind)
    if not editDialog then
        editDialog = CreateFrame("Frame", "AeternumPlannerEdit", UIParent)
        local f = editDialog
        f:SetSize(380, 500)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
        f:SetFrameStrata("DIALOG")
        f:SetFrameLevel(30)
        -- kein SetToplevel: sonst liegt der Dialog beim Anklicken über dem Auswahlfeld-Popup (Stufe 60)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        MakePanelBackdrop(f, 0.06, 0.08, 0.07, 0.98)
        f.title = f:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
        f.title:SetPoint("TOP", f, "TOP", 0, -14)
        ns.UI:SetActiveColor(f.title)
        local function Label(text, y)
            local fs = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
            fs:SetPoint("TOPLEFT", f, "TOPLEFT", 20, y)
            fs:SetText(text)
            fs:SetTextColor(0.72, 0.77, 0.63)
            return fs
        end
        -- Terminart: Raids, Dungeon, Allgemein
        f.kind = "R"
        f.kindBtns = {}
        local KIND_BTN = { R = "Raid", D = "Dungeon", Q = "Gruppe", G = "Allgemein" }
        for i, kind in ipairs(KINDS) do
            local b = MakeButton(f, KIND_BTN[kind], 80, 54)
            b.kindIndex = i
            b:SetPoint("TOPLEFT", f, "TOPLEFT", 26 + (i - 1) * 84, -44)
            -- Symbol im goldenen Rahmen wie im Menü, Name darunter
            local item
            for _, it in ipairs(MENU_ITEMS) do
                if it.id == kind then
                    item = it
                end
            end
            if item then
                b.icon = b:CreateTexture(nil, "ARTWORK", nil, 2)
                b.icon:SetSize(26, 26)
                b.icon:SetPoint("TOP", b, "TOP", 0, -7)
                local frame = b:CreateTexture(nil, "ARTWORK", nil, 3)
                frame:SetTexture("Interface\\AddOns\\Aeternum\\Media\\icon_frame.tga")
                frame:SetSize(30, 30)
                frame:SetPoint("CENTER", b.icon, "CENTER", 0, 0)
                if item.bg then
                    b.icon:SetTexture(WHITE)
                    b.icon:SetVertexColor(item.bg[1], item.bg[2], item.bg[3], 1)
                    local e1 = b:CreateTexture(nil, "ARTWORK", nil, 2)
                    e1:SetTexture(item.icon)
                    e1:SetSize(23, 23)
                    e1:SetPoint("CENTER", b.icon, "CENTER", 0, 0)
                    local e2 = b:CreateTexture(nil, "ARTWORK", nil, 3)
                    e2:SetTexture(item.icon)
                    e2:SetSize(23, 23)
                    e2:SetPoint("CENTER", b.icon, "CENTER", 0, 0)
                    e2:SetBlendMode("ADD")
                    e2:SetAlpha(0.22)
                    b.kindEmb, b.kindGlow = e1, e2
                else
                    b.icon:SetTexture(item.icon)
                    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
                end
                b.label:ClearAllPoints()
                b.label:SetPoint("BOTTOM", b, "BOTTOM", 0, 7)
                b.label:SetFontObject("GameFontNormal")
            end
            b:SetScript("OnClick", function()
                if not f.raidId then
                    f.kind = kind
                    f.ShowKind()
                end
            end)
            f.kindBtns[kind] = b
        end
        f.titleLabel = Label("Raid", -104)
        f.raidTitle = ""
        f.dungeonTitle = ""
        if ns.UI and ns.UI.CreateDropdown then
            -- Schlachtzüge aus der zentralen Liste (lua\Raids.lua), dargestellt wie die Aktivitätsliste der Gruppensuche
            f.raidDrop = ns.UI:CreateDropdown(f, 330, "Raid wählen", nil, function()
                local out = {}
                for _, raid in ipairs(ns.Raids and ns.Raids.list or {}) do
                    local label = (raid.de or raid.name) .. "  |cff9aa28e(" .. tostring(raid.size) .. " Spieler)|r"
                    out[#out + 1] = { key = raid.key, label = label, r = 1, g = 1, b = 1 }
                end
                return out
            end, function(key)
                local raid = key and ns.Raids and ns.Raids:Get(key)
                if raid then
                    f.raidTitle = Clean(raid.de or raid.name, TITLE_MAX)
                    f.ApplyDefaultNeed()
                    f.UpdateFields()
                end
            end, true)
            f.raidDrop:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -122)
            -- Dungeons aus der zentralen Liste (lua\Dungeons.lua)
            f.dungeonDrop = ns.UI:CreateDropdown(f, 330, "Dungeon wählen", nil, function()
                local out = {}
                local list = {}
                for _, d in ipairs(ns.Dungeons and ns.Dungeons.list or {}) do
                    list[#list + 1] = d
                end
                -- schwerste Dungeons (höchste Stufe) oben
                table.sort(list, function(a, b)
                    if (a.max or 0) ~= (b.max or 0) then
                        return (a.max or 0) > (b.max or 0)
                    end
                    if (a.min or 0) ~= (b.min or 0) then
                        return (a.min or 0) > (b.min or 0)
                    end
                    return ns.Dungeons:DisplayName(a) < ns.Dungeons:DisplayName(b)
                end)
                for _, d in ipairs(list) do
                    local label = ns.Dungeons:DisplayName(d) .. "  |cff9aa28e(" .. tostring(d.min) .. " - " .. tostring(d.max) .. " · " .. tostring(d.size) .. " Spieler)|r"
                    out[#out + 1] = { key = d.key, label = label, r = 1, g = 1, b = 1 }
                end
                return out
            end, function(key)
                f.dungeonTitle = ""
                local d = key and ns.Dungeons and ns.Dungeons:Get(key)
                if d then
                    f.dungeonTitle = Clean(ns.Dungeons:DisplayName(d), TITLE_MAX)
                    f.ApplyDefaultNeed()
                    f.UpdateFields()
                end
            end, true, 10)
            f.dungeonDrop:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -122)
        end
        f.titleBox = MakeInput(f, 330, false, TITLE_MAX)
        f.titleBox:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -122)
        f.titleBox:HookScript("OnTextChanged", function()
            if f.UpdateFields then
                f.UpdateFields()
            end
        end)
        Label("Datum", -156)
        f.dateBtn = MakeButton(f, "", 150, 22)
        f.dateBtn:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -174)
        f.dateBtn:SetLook("plain")
        f.dateBtn.label:SetTextColor(0.87, 0.89, 0.83)
        f.dateBtn:SetScript("OnClick", function()
            if datePicker and datePicker:IsShown() then
                CloseDatePicker()
            else
                OpenDatePicker(f)
            end
        end)
        Label("Uhrzeit (Stunde : Minute)", -208)
        -- Stunde und Minute: Zahlenfelder, die per Maus hoch- und runtergezählt werden (Minuten in 5er-Schritten, mit Umschalttaste 1)
        local function TimeField(maxValue, stepSize)
            local b = MakeButton(f, "", 48, 24)
            b:SetLook("plain")
            b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            b.label:SetTextColor(0.87, 0.89, 0.83)
            b.val = "0"
            b.SetText = function(self, t)
                self.val = tostring(t)
                self.label:SetText(string.format("%02d", tonumber(t) or 0))
            end
            b.GetText = function(self)
                return self.val
            end
            local function Step(delta)
                if not f.fieldsOn then
                    return
                end
                local n = tonumber(b.val) or 0
                local size = (stepSize > 1 and not (IsShiftKeyDown and IsShiftKeyDown())) and stepSize or 1
                if size > 1 and delta > 0 then
                    n = (math.floor(n / size) + 1) * size
                elseif size > 1 then
                    n = (math.ceil(n / size) - 1) * size
                else
                    n = n + delta
                end
                b:SetText(n % maxValue)
            end
            HoldRepeat(b, Step)
            b:EnableMouseWheel(true)
            b:SetScript("OnMouseWheel", function(_, delta)
                Step(delta > 0 and 1 or -1)
            end)
            return b
        end
        f.hour = TimeField(24, 1)
        f.hour:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -226)
        local colon = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        colon:SetPoint("LEFT", f.hour, "RIGHT", 6, 1)
        colon:SetText(":")
        f.min = TimeField(60, 5)
        f.min:SetPoint("LEFT", f.hour, "RIGHT", 18, 0)
        Label("Notiz (optional)", -260)
        f.noteBox = MakeInput(f, 330, false, 80)
        f.noteBox:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -278)
        f.needLabel = Label("Gesuchte Rollen (optional)", -312)
        f.need = { T = 0, H = 0, D = 0 }
        f.needBtns = {}
        local function ShowNeed(role)
            local b = f.needBtns[role]
            local n = f.need[role]
            b.label:SetText(n > 0 and tostring(n) or "-") -- nur der Zähler ändert sich
        end
        f.ShowNeed = ShowNeed
        local function Step(role, delta)
            if not f.fieldsOn then
                return
            end
            f.need[role] = math.max(0, math.min(NEED_MAX, f.need[role] + delta))
            ShowNeed(role)
        end
        local prevBtn
        for _, role in ipairs(ROLE_ORDER) do
            local b = MakeButton(f, "", 104, 26)
            b:SetLook("plain") -- immer Normalzustand, ändert nie das Aussehen
            b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            RoleIconButton(b, role, 20)
            if prevBtn then
                b:SetPoint("LEFT", prevBtn, "RIGHT", 8, 0)
            else
                b:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -330)
            end
            HoldRepeat(b, function(delta)
                Step(role, delta)
            end)
            b:EnableMouseWheel(true)
            b:SetScript("OnMouseWheel", function(_, delta)
                Step(role, delta > 0 and 1 or -1)
            end)
            f.needBtns[role] = b
            prevBtn = b
        end
        f.series = false
        f.seriesBtn = MakeButton(f, "", 328, 24)
        f.seriesBtn:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -368)
        function f.ShowSeries()
            f.seriesBtn.label:SetText("Serie: 4 Wochen, jede Woche gleicher Tag und Uhrzeit")
            f.seriesBtn.label:SetFontObject("GameFontNormalSmall")
            f.seriesBtn:SetLook(f.series and "active" or "plain")
        end
        f.seriesBtn:SetScript("OnClick", function()
            f.series = not f.series
            f.ShowSeries()
        end)
        f.cal = false
        f.calBtn = MakeButton(f, "", 328, 24)
        f.calBtn:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -396)
        function f.ShowCal()
            f.calBtn.label:SetText("Im Client-Kalender eintragen und abgleichen")
            f.calBtn.label:SetFontObject("GameFontNormalSmall")
            f.calBtn:SetLook(f.cal and "active" or "plain")
        end
        f.calBtn:SetScript("OnClick", function()
            f.cal = not f.cal
            f.ShowCal()
        end)
        -- Standardbesetzung für einen neuen Termin (danach wie gewohnt änderbar)
        function f.ApplyDefaultNeed()
            if f.raidId then
                return
            end
            local size
            if f.kind == "Q" or (f.kind == "D" and f.dungeonTitle ~= "") then
                size = 5
            elseif f.kind == "R" then
                size = RaidSize({ kind = "R", title = f.raidTitle })
            end
            local def = size and NEED_DEFAULT[size]
            if def then
                for _, role in ipairs(ROLE_ORDER) do
                    f.need[role] = def[role]
                    f.ShowNeed(role)
                end
            end
        end
        -- Felder erst bedienbar, wenn ein Raid/Dungeon gewählt bzw. bei Gruppe/Allgemein ein Titel eingetragen ist (Bearbeiten immer)
        function f.UpdateFields()
            local kind = f.kind
            local typed = (f.titleBox:GetText() or ""):match("%S") ~= nil
            local on = f.raidId ~= nil or ((kind == "G" or kind == "Q") and typed)
                or (kind == "R" and f.raidTitle ~= "") or (kind == "D" and f.dungeonTitle ~= "")
            f.fieldsOn = on
            local function Set(w, edit)
                w:SetAlpha(on and 1 or 0.4)
                w:EnableMouse(on)
                if edit then
                    if not on then
                        w:ClearFocus()
                    end
                    if type(w.SetEnabled) == "function" then
                        w:SetEnabled(on)
                    end
                end
            end
            Set(f.dateBtn)
            Set(f.hour)
            Set(f.min)
            Set(f.noteBox, true)
            Set(f.seriesBtn)
            Set(f.calBtn)
            for _, b in pairs(f.needBtns) do
                Set(b)
            end
        end
        function f.ShowKind()
            local kind = f.kind
            for k, b in pairs(f.kindBtns) do
                -- Beim Bearbeiten nur die Terminart des Termins zeigen (nicht änderbar)
                b:ClearAllPoints()
                if f.raidId then
                    b:SetShown(k == kind)
                    b:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -44)
                else
                    b:Show()
                    b:SetPoint("TOPLEFT", f, "TOPLEFT", 26 + (b.kindIndex - 1) * 84, -44)
                end
                b:SetLook(k == kind and "active" or "plain")
                if k == kind then
                    ns.UI:SetActiveColor(b.label) -- aktive Terminart in Orange/Gelb
                end
                -- Emblem wie im Terminplaner-Menü: aktiv heller als inaktiv
                if type(b.kindGlow) == "table" then
                    b.kindGlow:SetAlpha(k == kind and 0.3 or 0.22)
                    b.kindEmb:SetAlpha(k == kind and 1 or 0.75)
                end
            end
            f.titleLabel:SetText(kind == "R" and "Raid" or (kind == "D" and "Dungeon" or (kind == "Q" and "Aktivität" or "Titel")))
            if f.raidDrop then
                f.raidDrop:SetShown(kind == "R")
            end
            if f.dungeonDrop then
                f.dungeonDrop:SetShown(kind == "D")
            end
            f.titleBox:SetShown(kind == "G" or kind == "Q")
            -- Rollen nur bei Raids, Dungeons und Gruppen
            local roles = kind ~= "G"
            f.needLabel:SetShown(roles)
            for _, b in pairs(f.needBtns) do
                b:SetShown(roles)
            end
            if not f.raidId then
                f.need = { T = 0, H = 0, D = 0 } -- Vorgaben gelten nur für die gewählte Terminart
                f.ApplyDefaultNeed()
                for _, role in ipairs(ROLE_ORDER) do
                    f.ShowNeed(role)
                end
            end
            f.UpdateFields()
        end
        f.error = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        f.error:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 20, 54)
        f.error:SetTextColor(0.90, 0.45, 0.40)
        f.save = MakeButton(f, "Speichern", 120, 28)
        f.save:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 20, 16)
        f.save:SetScript("OnEnter", function(self)
            if f.raidId or f.kind ~= "R" or not GameTooltip then
                return
            end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Einladungsfenster", 1, 0.82, 0.30)
            GameTooltip:AddLine("Raid-Kader, Raid-Lead, Offiziere, Gildenmeister und Gildenbanker sehen automatisch ein Einladungsfenster, sofern sie das Addon haben und es nicht deaktiviert haben.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        f.save:SetScript("OnLeave", function()
            if GameTooltip then
                GameTooltip:Hide()
            end
        end)
        f.cancel = MakeButton(f, "Abbrechen", 120, 28)
        f.cancel:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -20, 16)
        f.cancel:SetLook("plain")
        f.cancel:SetScript("OnClick", function()
            f:Hide()
        end)
        f:SetScript("OnHide", CloseDatePicker)
        f.save:SetScript("OnClick", function()
            local kind = f.kind
            local title = Clean(kind == "R" and f.raidTitle or (kind == "D" and f.dungeonTitle or f.titleBox:GetText()), TITLE_MAX)
            local y, m, d = f.date and f.date[1], f.date and f.date[2], f.date and f.date[3]
            local h, mi = tonumber(f.hour:GetText()), tonumber(f.min:GetText())
            if title == "" then
                f.error:SetText(kind == "R" and "Bitte einen Raid wählen." or (kind == "D" and "Bitte einen Dungeon wählen." or (kind == "Q" and "Bitte eine Aktivität eingeben." or "Bitte einen Titel eingeben.")))
                return
            end
            if not (y and m and d and h and mi) or m < 1 or m > 12 or y < 2000 or y > 2100
                or d < 1 or d > DaysInMonth(y, m) or h > 23 or mi > 59 then
                f.error:SetText("Datum oder Uhrzeit ist ungültig.")
                return
            end
            local ts = MakeTs(y, m, d, h, mi)
            if not f.raidId and ts <= Now() then
                f.error:SetText("Der Termin muss in der Zukunft liegen.")
                return
            end
            local count = (f.series and not f.raidId) and 4 or 1
            if count > 1 and CountRaids() + count > MAX_RAIDS then
                f.error:SetText("Zu viele Termine gespeichert, die Serie passt nicht mehr hinein.")
                return
            end
            local note = Clean(f.noteBox:GetText(), NOTE_MAX)
            local ok, id
            local ids = {}
            local seriesId = count > 1 and NewId() or nil
            for k = 0, count - 1 do
                local okK, idK = RP.SaveRaid(f.raidId, { title = title, ts = MakeTs(y, m, d + 7 * k, h, mi), note = note, need = (kind ~= "G") and f.need or nil, kind = kind, sr = seriesId })
                if not okK then
                    f.error:SetText("Speichern nicht möglich (keine Berechtigung).")
                    return
                end
                ids[#ids + 1] = idK
                if not f.raidId and idK and Raids()[idK] then
                    -- Ersteller ist automatisch angemeldet
                    local nr = Raids()[idK]
                    Respond(nr, "Y", RP.RoleFor and RP.RoleFor(nr) or nil)
                end
                if k == 0 then
                    ok, id = okK, idK
                end
            end
            if RP.Cal.Available() then
                for _, rid in ipairs(ids) do
                    if f.cal and not RP.Cal.IsOn(rid) then
                        RP.Cal.Enable(rid)
                    elseif not f.cal and RP.Cal.IsOn(rid) then
                        RP.Cal.Disable(rid)
                        local r = Raids()[rid]
                        if r then
                            local title, ts = r.title, r.ts
                            ns.UI:ShowInputDialog({
                                title = "Client-Kalender",
                                text = string.format("Der Abgleich ist beendet. Soll der Termin „%s“ auch im Client-Kalender gelöscht werden?", title),
                                accept = "Ja",
                                cancel = "Nein",
                                noBox = true,
                                onAccept = function()
                                    RP.Cal.Remove(title, ts, rid)
                                    return true
                                end,
                            })
                        end
                    end
                end
            end
            selRaidId = id
            selDate = { y, m, d }
            viewYear, viewMonth = y, m
            local isNew = not f.raidId
            f:Hide()
            RefreshAll()
            if isNew and id then
                RP.OpenRaid(id) -- neuer Termin: gleich in dessen Detailansicht (in der passenden Terminart)
            end
        end)
        f:Hide()
    end
    local f = editDialog
    f.raidId = raid and raid.id or nil
    f.error:SetText("")
    f.series = false
    f.ShowSeries()
    f.seriesBtn:SetShown(not raid)
    f.cal = raid ~= nil and RP.Cal.IsOn(raid.id)
    f.ShowCal()
    f.calBtn:SetShown(RP.Cal.Available())
    if raid then
        local t = Parts(raid.ts)
        f.kind = KindOf(raid)
        f.title:SetText("Termin bearbeiten / verschieben")
        f.raidTitle, f.dungeonTitle = "", ""
        f.titleBox:SetText("")
        if f.kind == "R" then
            f.raidTitle = raid.title
            local key
            for _, rd in ipairs(ns.Raids and ns.Raids.list or {}) do
                if (rd.de or rd.name) == raid.title then
                    key = rd.key
                end
            end
            if f.raidDrop then
                f.raidDrop:SetValue(key or raid.title)
            end
        elseif f.kind == "D" then
            f.dungeonTitle = raid.title
            local key
            for _, d in ipairs(ns.Dungeons and ns.Dungeons.list or {}) do
                if Clean(ns.Dungeons:DisplayName(d), TITLE_MAX) == raid.title then
                    key = d.key
                end
            end
            if f.dungeonDrop then
                f.dungeonDrop:SetValue(key or raid.title)
            end
        else
            f.titleBox:SetText(raid.title)
        end
        f.date = { t.year, t.month, t.day }
        f.hour:SetText(tostring(t.hour))
        f.min:SetText(string.format("%02d", t.min))
        f.noteBox:SetText(raid.note or "")
        for _, role in ipairs(ROLE_ORDER) do
            f.need[role] = NeedOf(raid, role)
        end
    else
        f.title:SetText("Neuer Termin")
        f.kind = defaultKind or "R"
        f.raidTitle, f.dungeonTitle = "", ""
        f.titleBox:SetText("")
        if f.raidDrop then
            f.raidDrop:SetValue(nil)
        end
        if f.dungeonDrop then
            f.dungeonDrop:SetValue(nil)
        end
        local d = selDate or { viewYear, viewMonth, 1 }
        f.date = { d[1], d[2], d[3] }
        f.hour:SetText("20")
        f.min:SetText("00")
        f.noteBox:SetText("")
        for _, role in ipairs(ROLE_ORDER) do
            f.need[role] = 0
        end
    end
    for _, role in ipairs(ROLE_ORDER) do
        f.ShowNeed(role)
    end
    f.ShowKind()
    f.dateBtn.label:SetText(DateText(f.date))
    CloseDatePicker()
    f:Show()
end

local function OpenInvite(raid)
    if not inviteDialog then
        inviteDialog = CreateFrame("Frame", "AeternumPlannerInvite", UIParent)
        local f = inviteDialog
        f:SetSize(380, 190)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
        f:SetFrameStrata("DIALOG")
        f:SetFrameLevel(30)
        f:SetToplevel(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        MakePanelBackdrop(f, 0.06, 0.08, 0.07, 0.98)
        f.title = f:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
        f.title:SetPoint("TOP", f, "TOP", 0, -14)
        f.title:SetText("Spieler zusätzlich einladen")
        ns.UI:SetActiveColor(f.title)
        f.info = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        f.info:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -44)
        f.info:SetWidth(340)
        f.info:SetJustifyH("LEFT")
        f.info:SetTextColor(0.72, 0.77, 0.63)
        f.info:SetText("Für Spieler mit anderem Gildenrang. Sie bekommen dann die Einladung zum Raid.")
        f.box = MakeInput(f, 200, false, 24)
        f.box:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -92)
        f.add = MakeButton(f, "Einladen", 90, 24)
        f.add:SetPoint("LEFT", f.box, "RIGHT", 10, 0)
        f.msg = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        f.msg:SetPoint("TOPLEFT", f.box, "BOTTOMLEFT", -6, -10)
        f.msg:SetWidth(340)
        f.msg:SetJustifyH("LEFT")
        f.close = MakeButton(f, "Schließen", 110, 26)
        f.close:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
        f.close:SetLook("plain")
        f.close:SetScript("OnClick", function()
            f:Hide()
        end)
        local function Do(on)
            local r = f.raidId and Raids()[f.raidId]
            if not r then
                return
            end
            local name = ns:ResolveGuildMemberName(Clean(f.box:GetText(), 24))
            if not name then
                f.msg:SetTextColor(0.90, 0.45, 0.40)
                f.msg:SetText("Kein Gildenmitglied mit diesem Namen gefunden.")
                return
            end
            RP.SetInvite(r, name, on)
            f.msg:SetTextColor(0.55, 0.85, 0.55)
            f.msg:SetText(name .. (on and " wurde eingeladen." or " wurde entfernt."))
            f.box:SetText("")
        end
        f.add:SetScript("OnClick", function()
            Do(true)
        end)
        f.box:SetScript("OnEnterPressed", function()
            Do(true)
        end)
        f:Hide()
    end
    inviteDialog.raidId = raid.id
    inviteDialog.msg:SetText("")
    inviteDialog.box:SetText("")
    inviteDialog:Show()
end

-- Externen Spieler (nicht in der Gilde / ohne Addon) ins Roster eintragen
local function OpenExternal(raid)
    if not extDialog then
        extDialog = CreateFrame("Frame", "AeternumPlannerExternal", UIParent)
        local f = extDialog
        f:SetSize(380, 250)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
        f:SetFrameStrata("DIALOG")
        f:SetFrameLevel(30)
        f:SetToplevel(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        MakePanelBackdrop(f, 0.06, 0.08, 0.07, 0.98)
        f.title = f:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
        f.title:SetPoint("TOP", f, "TOP", 0, -14)
        f.title:SetText("Externen Spieler hinzufügen")
        ns.UI:SetActiveColor(f.title)
        f.info = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        f.info:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -44)
        f.info:SetWidth(340)
        f.info:SetJustifyH("LEFT")
        f.info:SetTextColor(0.72, 0.77, 0.63)
        f.info:SetText("Für Spieler außerhalb der Gilde oder ohne Addon. Sie stehen dann im Roster und werden mit „Gruppe einladen“ eingeladen.")
        f.box = MakeInput(f, 330, false, 40)
        f.box:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -100)
        f.role = "D"
        f.roleButtons = {}
        local function ShowRole()
            for key, b in pairs(f.roleButtons) do
                b:SetLook(f.role == key and "active" or "plain")
            end
        end
        for i, role in ipairs(ROLE_ORDER) do
            local b = MakeButton(f, "", 108, 30)
            RoleIconButton(b, role, 18)
            b.label:SetText(ROLES[role])
            b:SetPoint("TOPLEFT", f, "TOPLEFT", 20 + (i - 1) * 116, -134)
            b:SetScript("OnClick", function()
                f.role = role
                ShowRole()
            end)
            f.roleButtons[role] = b
        end
        f.ShowRole = ShowRole
        f.add = MakeButton(f, "Hinzufügen", 120, 26)
        f.add:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -176)
        f.msg = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        f.msg:SetPoint("LEFT", f.add, "RIGHT", 12, 0)
        f.msg:SetWidth(210)
        f.msg:SetJustifyH("LEFT")
        f.close = MakeButton(f, "Schließen", 110, 26)
        f.close:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
        f.close:SetLook("plain")
        f.close:SetScript("OnClick", function()
            f:Hide()
        end)
        local function Do()
            local r = f.raidId and Raids()[f.raidId]
            if not r then
                return
            end
            local ok, res = RP.SetExt(r, f.box:GetText(), f.role, true)
            if ok == "confirm" then
                local role = f.role
                ns.UI:ShowInputDialog({
                    id = "Confirm",
                    title = "Nicht in der Gilde",
                    text = string.format("„%s“ ist nicht in der Gilde. Das Addon kann nicht prüfen, ob es den Charakter gibt. Ist der Name richtig geschrieben?", res),
                    accept = "Ja, hinzufügen",
                    cancel = "Nein",
                    noBox = true,
                    onAccept = function()
                        local ok2, res2 = RP.SetExt(r, res, role, true, true)
                        if ok2 then
                            f.msg:SetTextColor(0.55, 0.85, 0.55)
                            f.msg:SetText(res2 .. " ist im Roster.")
                            f.box:SetText("")
                        else
                            f.msg:SetTextColor(0.90, 0.45, 0.40)
                            f.msg:SetText(res2 or "")
                        end
                        return true
                    end,
                })
            elseif ok then
                f.msg:SetTextColor(0.55, 0.85, 0.55)
                f.msg:SetText(res .. " ist im Roster.")
                f.box:SetText("")
            else
                f.msg:SetTextColor(0.90, 0.45, 0.40)
                f.msg:SetText(res or "")
            end
        end
        f.add:SetScript("OnClick", Do)
        f.box:SetScript("OnEnterPressed", Do)
        f:Hide()
    end
    extDialog.raidId = raid.id
    extDialog.msg:SetText("")
    extDialog.box:SetText("")
    extDialog.role = "D"
    extDialog.ShowRole()
    extDialog:Show()
end

local function RefreshCalendar()
    if not rootFrame then
        return
    end
    monthLabel:SetText(string.format("%s %d", MONTHS[viewMonth], viewYear))
    local byDay = RaidsByDay()
    local own = OwnName()
    local first = Weekday(viewYear, viewMonth, 1)
    local prevM, prevY = viewMonth - 1, viewYear
    if prevM < 1 then
        prevM, prevY = 12, viewYear - 1
    end
    local nextM, nextY = viewMonth + 1, viewYear
    if nextM > 12 then
        nextM, nextY = 1, viewYear + 1
    end
    local prevDays = DaysInMonth(prevY, prevM)
    local curDays = DaysInMonth(viewYear, viewMonth)
    local today = Parts(Now())
    for i = 1, 42 do
        local cell = cells[i]
        local offset = i - first + 1 -- Tag im angezeigten Monat
        local y, m, d, other
        if offset < 1 then
            y, m, d, other = prevY, prevM, prevDays + offset, true
        elseif offset > curDays then
            y, m, d, other = nextY, nextM, offset - curDays, true
        else
            y, m, d, other = viewYear, viewMonth, offset, false
        end
        cell.date = { y, m, d }
        cell.num:SetText(tostring(d))
        cell.num:SetTextColor(other and 0.40 or 0.85, other and 0.43 or 0.87, other and 0.40 or 0.80)
        local isToday = today.year == y and today.month == m and today.day == d
        local isSel = selDate and selDate[1] == y and selDate[2] == m and selDate[3] == d
        cell.bg:SetVertexColor(isSel and 0.22 or (other and 0.08 or 0.11), isSel and 0.28 or (other and 0.10 or 0.14), isSel and 0.24 or (other and 0.09 or 0.13), 1)
        cell.todayMark:SetShown(isToday)
        local list = byDay[DayKey(y, m, d)] or {}
        local maxLines = cell.maxLines or 2
        for line = 1, #cell.lines do
            local fs = cell.lines[line]
            local r = line <= maxLines and list[line] or nil
            if r then
                local st = StatusOf(r, own)
                local text = TimeStr(r.ts) .. " " .. r.title
                if r.st == "C" then
                    fs:SetTextColor(0.85, 0.40, 0.38)
                    text = text .. " (aus)"
                elseif st == "Y" then
                    fs:SetTextColor(0.50, 0.90, 0.50)
                elseif st == "V" then
                    fs:SetTextColor(0.45, 0.72, 0.95)
                elseif st == "W" then
                    fs:SetTextColor(0.95, 0.65, 0.30)
                elseif st == "N" then
                    fs:SetTextColor(0.55, 0.55, 0.52)
                else
                    ns.UI:SetActiveColor(fs)
                end
                if line == maxLines and #list > maxLines then
                    text = string.format("+%d weitere", #list - maxLines + 1)
                    fs:SetTextColor(0.72, 0.77, 0.63)
                end
                fs:SetText(text)
                fs:Show()
            else
                fs:Hide()
            end
        end
    end
end

-- Raid-Karten (Liste rechts) ---------------------------------------------

local CARD_H = 74
local CARD_GAP = 6
local ROW_H = 18
local pickRoles = {}  -- gewählte Rolle je Raid
local needRole = {}   -- Raid-Id -> Hinweis "Rolle wählen" anzeigen

local function ColorCode(r, g, b)
    return string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

local function ShortDate(ts)
    local t = Parts(ts)
    return string.format("%s %02d.%02d. %s", WEEKDAYS[Weekday(t.year, t.month, t.day)], t.day, t.month, TimeStr(ts))
end

local function ClassColorOf(roster, name)
    local token = roster and roster.class and roster.class[name]
    if token and ns.GetClassColor then
        return ns:GetClassColor(token)
    end
    return 0.9, 0.9, 0.9
end

-- Angemeldete nach Klasse: "Krieger 3  Magier 2" (Klassenfarbe)
local function ClassSummary(names, roster)
    if #names == 0 then
        return "|cff8a9080Noch keine Anmeldungen|r"
    end
    local counts = {}
    for _, name in ipairs(names) do
        local token = roster and roster.class and roster.class[name] or "?"
        counts[token] = (counts[token] or 0) + 1
    end
    local arr = {}
    for token, c in pairs(counts) do
        arr[#arr + 1] = { token = token, c = c }
    end
    table.sort(arr, function(a, b)
        if a.c ~= b.c then
            return a.c > b.c
        end
        return a.token < b.token
    end)
    local out = {}
    for _, e in ipairs(arr) do
        if e.token == "?" then
            out[#out + 1] = string.format("|cff8a9080Unbekannt %d|r", e.c)
        else
            local r, g, b = 0.9, 0.9, 0.9
            if ns.GetClassColor then
                r, g, b = ns:GetClassColor(e.token)
            end
            local label = (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[e.token]) or e.token
            out[#out + 1] = string.format("%s%s %d|r", ColorCode(r, g, b), label, e.c)
        end
    end
    return table.concat(out, "   ")
end

local function RoleFor(raid)
    if KindOf(raid) == "G" then
        return "D" -- allgemeine Termine kennen keine Rollen
    end
    local own = OwnName()
    local su = raid.su[own]
    return pickRoles[raid.id] or (su and (su.s == "Y" or su.s == "V") and su.r) or DefaultRole()
end

RP.RoleFor = RoleFor

local function SelectRaid(id)
    selRaidId = id
    local raid = Raids()[id]
    if raid then
        local t = Parts(raid.ts)
        selDate = { t.year, t.month, t.day }
    end
    RefreshAll()
end

local function DoAccept(raid)
    if StatusOf(raid, OwnName()) == "W" then
        return
    end
    local role = RoleFor(raid)
    if role then
        Respond(raid, "Y", role)
    else
        needRole[raid.id] = true
        RefreshAll()
    end
end

local function DoTentative(raid)
    if StatusOf(raid, OwnName()) == "W" then
        return
    end
    local role = RoleFor(raid)
    if role then
        Respond(raid, "V", role)
    else
        needRole[raid.id] = true
        RefreshAll()
    end
end

local function DoWait(raid)
    local role = RoleFor(raid)
    if role then
        RP.SelfWait(raid, role)
    else
        needRole[raid.id] = true
        RefreshAll()
    end
end

local function GetCard(i)
    local card = board.cards[i]
    if card then
        return card
    end
    card = CreateFrame("Frame", nil, board.child)
    card:SetHeight(CARD_H)
    card.bg = card:CreateTexture(nil, "BACKGROUND")
    card.bg:SetTexture(WHITE)
    card.bg:SetAllPoints(card)
    card.bar = card:CreateTexture(nil, "BORDER")
    card.bar:SetTexture(WHITE)
    card.bar:SetWidth(3)
    card.bar:SetPoint("TOPLEFT")
    card.bar:SetPoint("BOTTOMLEFT")

    card.body = CreateFrame("Button", nil, card)
    card.body:SetAllPoints(card)
    card.body:RegisterForClicks("LeftButtonUp")
    local hl = card.body:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(1, 1, 1, 0.06)
    hl:SetAllPoints(card.body)
    card.body:SetScript("OnClick", function()
        if card.raidId then
            SelectRaid(card.raidId)
        end
    end)

    card.when = card:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    card.when:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -7)
    card.when:SetJustifyH("RIGHT")
    card.title = card:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    card.title:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -4)
    card.title:SetPoint("TOPRIGHT", card.when, "TOPLEFT", -8, 0)
    card.title:SetJustifyH("LEFT")
    card.title:SetWordWrap(false)
    card.roles = card:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    card.roles:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -24)
    card.roles:SetJustifyH("LEFT")
    card.lists = card:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    card.lists:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -27)
    card.lists:SetJustifyH("RIGHT")
    card.classes = card:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    card.classes:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -43)
    card.classes:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -43)
    card.classes:SetHeight(12)
    card.classes:SetJustifyH("LEFT")
    card.classes:SetWordWrap(false)
    card.me = card:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    card.me:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -56)
    card.me:SetJustifyH("LEFT")
    card.me:SetWordWrap(false)

    card.me:SetPoint("RIGHT", card, "RIGHT", -10, 0)
    board.cards[i] = card
    return card
end

-- Detailansicht eines Termins (ersetzt die Kartenliste) ----------------------------------------

local SLOT_H = 21
local GROUP_GAP = 8
local GROUP_HEAD = 18
local BAR_H = 84
local dragState
local slotFrames = {}   -- Roster-Felder: 1..n Plätze, danach "nicht eingeteilt"
local groupFrames = {}

-- Mauszeiger über einem Fenster? (eigene Prüfung, unabhängig von der Client-Version)
local function Over(frame)
    if not frame or type(GetCursorPosition) ~= "function" then
        return false
    end
    local l, r, t, b = frame:GetLeft(), frame:GetRight(), frame:GetTop(), frame:GetBottom()
    local scale = frame:GetEffectiveScale()
    if type(l) ~= "number" or type(r) ~= "number" or type(t) ~= "number" or type(b) ~= "number" or type(scale) ~= "number" or scale == 0 then
        return false
    end
    local x, y = GetCursorPosition()
    x, y = x / scale, y / scale
    return x >= l and x <= r and y >= b and y <= t
end

-- Eigene Fenster für die Listen unter dem Roster (P nicht eingeteilt, V vorläufig, W Warteliste, N abgelehnt)
local LW = { wins = {}, slots = {}, order = { "P", "V", "W", "N" } }
local function GetListRow(index)
    local row = detail.rows[index]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, detail.body)
    row:SetHeight(ROW_H)
    row:RegisterForClicks("RightButtonUp")
    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" and detail.canManage and self.menuName then
            RP.ShowMemberMenu(SelectedRaid(), self.menuName)
        end
    end)
    row.text = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    row.text:SetPoint("LEFT", row, "LEFT", 12, 0)
    row.text:SetJustifyH("LEFT")
    row.tog = MakeButton(row, "»", 22, 16)
    row.tog:SetPoint("LEFT", row, "LEFT", 8, 0)
    row.tog:SetLook("plain")
    row.tog:SetScript("OnClick", function(self)
        if self.key then
            LW.Toggle(self.key)
        end
    end)
    row.tog:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("In eigenem Fenster öffnen oder schließen", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end
    end)
    row.tog:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    row.tog:Hide()
    row.btn = MakeButton(row, "Warteliste", 90, 16)
    row.btn:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    row.btn:SetLook("plain")
    row.btn:SetScript("OnClick", function(self)
        local raid = SelectedRaid()
        if raid and self.name then
            RP.SetWait(raid, self.name, self.on)
        end
    end)
    detail.rows[index] = row
    return row
end

-- Eigene Fenster für die Listen unter dem Roster: P nicht eingeteilt, V vorläufig, W Warteliste, N abgelehnt
LW.info = {
    P = { title = "Nicht eingeteilt", color = { 0.72, 0.77, 0.63 }, hint = "Spieler per Drag & Drop ins Roster ziehen oder aus dem Roster hierher." },
    V = { title = "Vorläufig", color = { 0.45, 0.72, 0.95 }, hint = "Hierher ziehen = vorläufig. Zum Einteilen erst nach „Nicht eingeteilt“ ziehen (oder Rechtsklick), dann ins Roster." },
    W = { title = "Warteliste", color = { 0.95, 0.65, 0.30 }, hint = "Hierher ziehen = Warteliste. Zum Einteilen erst nach „Nicht eingeteilt“ ziehen (oder Rechtsklick), dann ins Roster." },
    N = { title = "Abgelehnt", color = { 0.60, 0.60, 0.58 }, hint = "Hierher ziehen = abgelehnt. Zum Einteilen erst nach „Nicht eingeteilt“ ziehen (oder Rechtsklick), dann ins Roster." },
}

local function DropTarget()
    for _, key in ipairs(LW.order) do
        local w = LW.wins[key]
        if w and w:IsShown() and Over(w) then
            return "list", key
        end
    end
    if not Over(detail.scroll) then
        return nil
    end
    for _, sf in ipairs(slotFrames) do
        if sf:IsShown() and sf.slotIndex and sf.slotIndex > 0 and Over(sf) then
            return "slot", sf.slotIndex
        end
    end
    if detail.poolZone:IsShown() and Over(detail.poolZone) then
        return "slot", 0
    end
    if detail.waitZone:IsShown() and Over(detail.waitZone) then
        return "wait"
    end
    return nil
end

local function StartDrag(self)
    if not detail.canManage or not self.name or dragState then
        return
    end
    dragState = { name = self.name, from = self.fromKind }
    local r, g, b = ClassColorOf(ns:GetRoster(30), self.name)
    detail.ghost.text:SetText(RoleIconText(self.role or "D", 16) .. " " .. ColorCode(r, g, b) .. self.name .. "|r")
    detail.ghost:Show()
end

local function StopDrag()
    local d = dragState
    dragState = nil
    detail.ghost:Hide()
    for _, sf in ipairs(slotFrames) do
        sf.hl:Hide()
    end
    if not d then
        return
    end
    local raid = SelectedRaid()
    if not raid then
        return
    end
    local kind, target = DropTarget()
    local fromList = d.from and d.from ~= "P" -- aus Vorläufig/Warteliste/Abgelehnt gezogen
    if kind == "list" then
        if target == "P" then
            if fromList then
                RP.SetStatus(raid, d.name, "Y") -- anmelden und unter "Nicht eingeteilt" stellen
            elseif d.from == nil then
                RP.MoveSlot(raid, d.name, 0)
            end
        elseif target ~= d.from then
            RP.SetStatus(raid, d.name, target == "W" and "W" or target)
        end
    elseif kind == "slot" then
        if not fromList then
            RP.MoveSlot(raid, d.name, target)
        end
    elseif kind == "wait" then
        RP.SetStatus(raid, d.name, "W")
    end
end

local function NewSlot(parent)
    local sf = CreateFrame("Button", nil, parent)
    sf:SetHeight(SLOT_H - 2)
    sf:RegisterForDrag("LeftButton")
    sf.bg = sf:CreateTexture(nil, "BACKGROUND")
    sf.bg:SetTexture(WHITE)
    sf.bg:SetAllPoints(sf)
    sf.icon = sf:CreateTexture(nil, "ARTWORK")
    sf.icon:SetSize(16, 16)
    sf.icon:SetPoint("LEFT", sf, "LEFT", 6, 0)
    sf.text = sf:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    sf.text:SetPoint("LEFT", sf.icon, "RIGHT", 6, 0)
    sf.text:SetPoint("RIGHT", sf, "RIGHT", -18, 0)
    sf.text:SetJustifyH("LEFT")
    sf.text:SetWordWrap(false)
    sf.dot = sf:CreateTexture(nil, "ARTWORK")
    sf.dot:SetTexture(WHITE)
    sf.dot:SetSize(8, 8)
    sf.dot:SetPoint("RIGHT", sf, "RIGHT", -6, 0)
    sf.dot:Hide()
    sf:SetScript("OnEnter", function(self)
        if (self.state or self.ext) and GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            GameTooltip:AddLine(self.name or "", 1, 0.82, 0.30)
            if self.ext then
                GameTooltip:AddLine("Externer Spieler (nicht angemeldet)", 0.9, 0.9, 0.9, true)
            end
            if self.state then
                GameTooltip:AddLine(self.state == "in" and "In deiner Gruppe" or (self.state == "pending" and "Eingeladen, noch nicht beigetreten" or (self.state == "missing" and "Nicht gefunden: nicht online oder Name falsch geschrieben" or "Nicht in deiner Gruppe")), 0.9, 0.9, 0.9, true)
            end
            GameTooltip:Show()
        end
    end)
    sf:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    sf:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    sf:SetScript("OnClick", function(self, button)
        if button == "RightButton" and detail.canManage and self.name then
            RP.ShowMemberMenu(SelectedRaid(), self.name)
        end
    end)
    sf.hl = sf:CreateTexture(nil, "OVERLAY")
    sf.hl:SetTexture(WHITE)
    sf.hl:SetVertexColor(1, 0.82, 0.30, 0.25)
    sf.hl:SetAllPoints(sf)
    sf.hl:Hide()
    sf:SetScript("OnDragStart", StartDrag)
    sf:SetScript("OnDragStop", StopDrag)
    return sf
end

local function GetSlot(i)
    local sf = slotFrames[i]
    if not sf then
        sf = NewSlot(detail.body)
        slotFrames[i] = sf
    end
    return sf
end

local function FillSlot(sf, p, index, x, y, w, roster, parent)
    sf:ClearAllPoints()
    sf:SetPoint("TOPLEFT", parent or detail.body, "TOPLEFT", x, -y)
    sf:SetWidth(w)
    sf:Show()
    sf.slotIndex = index
    if p then
        sf.name, sf.role = p.name, p.role
        SetRoleTexture(sf.icon, p.role)
        sf.icon:Show()
        sf.ext = p.ext
        sf.text:SetText(p.name .. (p.ext and " *" or ""))
        sf.text:SetTextColor(ClassColorOf(roster, p.name))
        sf.bg:SetVertexColor(0.17, 0.21, 0.19, 1)
        -- Gruppenstatus (nur für Verwalter, wenn eine Gruppe besteht oder eingeladen wurde)
        sf.state = detail.canManage and GroupState(p.name) or nil
        if sf.state == "in" then
            sf.dot:SetVertexColor(0.45, 0.90, 0.45, 1)
        elseif sf.state == "pending" then
            sf.dot:SetVertexColor(0.95, 0.65, 0.30, 1)
        elseif sf.state == "out" or sf.state == "missing" then
            sf.dot:SetVertexColor(0.85, 0.40, 0.38, 1)
        end
        sf.dot:SetShown(sf.state ~= nil)
    else
        sf.state = nil
        sf.ext = nil
        sf.dot:Hide()
        sf.name, sf.role = nil, nil
        sf.icon:Hide()
        sf.text:SetText("frei")
        sf.text:SetTextColor(0.40, 0.43, 0.40)
        sf.bg:SetVertexColor(0.09, 0.11, 0.10, 1)
    end
end

-- Eigene Fenster für die Listen (mehr Platz), Drag & Drop wie im Roster. Farbe passend zur jeweiligen Liste.
-- Position und Größe: gespeichert unter AeternumDB.plannerWindows[key] = { l, t, w, h }
function LW.Place(f)
    local saved = type(AeternumDB) == "table" and type(AeternumDB.plannerWindows) == "table" and AeternumDB.plannerWindows[f.key] or nil
    f:ClearAllPoints()
    if saved and type(saved.l) == "number" and type(saved.t) == "number" and type(saved.w) == "number" and type(saved.h) == "number" then
        f:SetSize(math.max(220, math.min(700, saved.w)), math.max(180, math.min(900, saved.h)))
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.l, saved.t)
        return
    end
    f:SetSize(340, 360)
    local k = (f.idx or 1) - 1
    if rootFrame then
        f:SetPoint("TOPLEFT", rootFrame, "TOPRIGHT", 10 + k * 24, -k * 24)
    else
        f:SetPoint("CENTER", UIParent, "CENTER", 300 + k * 24, -k * 24)
    end
end

function LW.Save(f)
    if type(AeternumDB) ~= "table" then
        return
    end
    local l, t, w, h = f:GetLeft(), f:GetTop(), f:GetWidth(), f:GetHeight()
    if type(l) == "number" and type(t) == "number" and type(w) == "number" and type(h) == "number" then
        AeternumDB.plannerWindows = AeternumDB.plannerWindows or {}
        AeternumDB.plannerWindows[f.key] = { l = l, t = t, w = w, h = h }
    end
end

-- Alle Listenfenster öffnen; sind schon alle offen, alle schließen
function LW.ToggleAll()
    local anyClosed = false
    for _, key in ipairs(LW.order) do
        if not LW.Open(key) then
            anyClosed = true
        end
    end
    for _, key in ipairs(LW.order) do
        LW.Get(key):SetShown(anyClosed)
    end
    RefreshAll()
end

function LW.Get(key)
    local f = LW.wins[key]
    if f then
        return f
    end
    local info = LW.info[key]
    local c = info.color
    local idx = 1
    for i, k in ipairs(LW.order) do
        if k == key then
            idx = i
        end
    end
    f = CreateFrame("Frame", "AeternumPlannerList" .. key, UIParent)
    LW.wins[key] = f
    f.key, f.idx = key, idx
    LW.Place(f)
    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(30)
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:SetResizable(true)
    if type(f.SetResizeBounds) == "function" then
        f:SetResizeBounds(220, 180, 700, 900)
    elseif type(f.SetMinResize) == "function" then
        f:SetMinResize(220, 180)
    end
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        LW.Save(self)
    end)
    f:SetScript("OnSizeChanged", function(self)
        if self:IsShown() and self.lastPlayers then
            LW.Fill(self.key, self.lastPlayers, self.lastRoster)
        end
    end)
    -- Größe ändern: Griff unten rechts
    f.grip = CreateFrame("Button", nil, f)
    f.grip:SetSize(16, 16)
    f.grip:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
    f.grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    f.grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    f.grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    f.grip:SetScript("OnMouseDown", function()
        f:StartSizing("BOTTOMRIGHT")
    end)
    f.grip:SetScript("OnMouseUp", function()
        f:StopMovingOrSizing()
        LW.Save(f)
    end)
    MakePanelBackdrop(f, 0.06 + c[1] * 0.03, 0.08 + c[2] * 0.03, 0.07 + c[3] * 0.03, 0.98)
    f.accent = f:CreateTexture(nil, "ARTWORK")
    f.accent:SetTexture(WHITE)
    f.accent:SetVertexColor(c[1], c[2], c[3], 1)
    f.accent:SetHeight(3)
    f.accent:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
    f.accent:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
    f.title = f:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -14)
    f.title:SetTextColor(c[1], c[2], c[3])
    f.hint = f:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    f.hint:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -38)
    f.hint:SetPoint("RIGHT", f, "RIGHT", -16, 0)
    f.hint:SetJustifyH("LEFT")
    f.hint:SetTextColor(0.55, 0.59, 0.50)
    f.hint:SetText(info.hint)
    f.scroll = CreateFrame("ScrollFrame", "AeternumPlannerListScroll" .. key, f, "UIPanelScrollFrameTemplate")
    f.scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -84)
    f.scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -32, 52)
    f.content = CreateFrame("Frame", nil, f.scroll)
    f.content:SetSize(290, 1)
    f.scroll:SetScrollChild(f.content)
    f.empty = f.content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    f.empty:SetPoint("TOPLEFT", f.content, "TOPLEFT", 4, -4)
    f.empty:SetWidth(280)
    f.empty:SetJustifyH("LEFT")
    f.empty:SetTextColor(0.64, 0.67, 0.60)
    f.empty:SetText("Niemand in dieser Liste.")
    f.close = MakeButton(f, "Schließen", 110, 26)
    f.close:SetLook("plain")
    f.close:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
    f.close:SetScript("OnClick", function()
        f:Hide()
        RefreshAll()
    end)
    f:Hide()
    if rootFrame and type(rootFrame.HookScript) == "function" then
        rootFrame:HookScript("OnHide", function()
            f:Hide()
        end)
    end
    LW.slots[key] = {}
    return f
end

function LW.Toggle(key)
    local f = LW.Get(key)
    f:SetShown(not f:IsShown())
    RefreshAll()
end

function LW.Open(key)
    local f = LW.wins[key]
    return f and f:IsShown() or false
end

-- players: { { name, role, ext }, ... }
function LW.Fill(key, players, roster)
    local f = LW.wins[key]
    if not f or not f:IsShown() then
        return
    end
    local slots = LW.slots[key]
    local n = #players
    f.title:SetText(string.format("%s (%d)", LW.info[key].title, n))
    f.empty:SetShown(n == 0)
    f.lastPlayers, f.lastRoster = players, roster
    local contentW = tonumber(f.scroll:GetWidth())
    if not contentW or contentW < 100 then
        contentW = 290
    end
    f.content:SetWidth(contentW)
    f.empty:SetWidth(math.max(100, contentW - 10))
    local cols = math.max(1, math.floor((contentW + 6) / 146))
    local colW = math.min(220, math.floor((contentW - 4 - (cols - 1) * 6) / cols))
    for i, p in ipairs(players) do
        local sf = slots[i]
        if not sf then
            sf = NewSlot(f.content)
            sf.fromKind = key
            slots[i] = sf
        end
        local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
        FillSlot(sf, p, 0, 2 + col * (colW + 6), 2 + row * SLOT_H, colW, roster, f.content)
    end
    for i = n + 1, #slots do
        slots[i]:Hide()
        slots[i].name = nil
        slots[i].state = nil
    end
    f.content:SetHeight(math.max(30, math.ceil(n / cols) * SLOT_H + 8))
end

-- Namen einer Liste als Spielerdatensätze (Rolle für das Symbol)
function LW.PlayersOf(raid, names)
    local out = {}
    for _, name in ipairs(names) do
        local su = raid.su[name]
        local ex = (not su) and raid.ex and raid.ex[name] or nil
        out[#out + 1] = { name = name, role = (su and su.r) or (ex and ex.r) or "D", ext = ex and true or nil }
    end
    return out
end

local function ExtMark(raid, name)
    return (raid.ex and raid.ex[name] and not raid.su[name]) and " *" or ""
end

-- Roster (Gruppen zu je 5) bzw. Liste für allgemeine Termine, darunter Warteliste und Abgelehnt
local function LayoutBody(raid, width, canManage, roles, wait, declined, roster, tentative)
    local body = detail.body
    local y = 0
    local index = 0
    local rowsUsed = 0
    local kind = KindOf(raid)
    local function AddRow(text, r, g, b, name, waitAction, tog)
        rowsUsed = rowsUsed + 1
        local row = GetListRow(rowsUsed)
        row.text:ClearAllPoints()
        row.text:SetPoint("LEFT", row, "LEFT", (tog and canManage) and 36 or 12, 0)
        row.tog:SetShown(tog ~= nil and canManage)
        row.tog.key = tog
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
        row:SetPoint("RIGHT", body, "RIGHT", 0, 0)
        row:Show()
        row.text:SetText(text)
        row.text:SetTextColor(r, g, b)
        row.menuName = name
        if name and canManage and waitAction ~= nil then
            row.btn:Show()
            row.btn.name = name
            row.btn.on = waitAction
            row.btn.label:SetText(waitAction and "Warteliste" or "Aufnehmen")
        else
            row.btn:Hide()
        end
        y = y + ROW_H
    end

    local slotsUsed = 0
    local function UseSlot()
        slotsUsed = slotsUsed + 1
        return GetSlot(slotsUsed)
    end
    for _, g in ipairs(groupFrames) do
        g:Hide()
    end
    detail.poolZone:Hide()

    if kind == "G" then
        -- nach Gildenrang sortiert
        local byRank, order = {}, {}
        for _, role in ipairs(ROLE_ORDER) do
            for _, name in ipairs(roles[role]) do
                local rank = roster and roster.rank and roster.rank[name] or "Unbekannt"
                local idx = roster and roster.rankIndex and roster.rankIndex[name] or 99
                if not byRank[rank] then
                    byRank[rank] = { idx = idx, names = {} }
                    order[#order + 1] = rank
                end
                table.insert(byRank[rank].names, name)
            end
        end
        table.sort(order, function(a, b)
            if byRank[a].idx ~= byRank[b].idx then
                return byRank[a].idx < byRank[b].idx
            end
            return a < b
        end)
        local total = 0
        for _, rank in ipairs(order) do
            total = total + #byRank[rank].names
        end
        AddRow(string.format("Angemeldet (%d)", total), 1, 0.82, 0.30)
        for _, rank in ipairs(order) do
            table.sort(byRank[rank].names)
            AddRow(string.format("   %s (%d)", rank, #byRank[rank].names), 0.72, 0.77, 0.63)
            for _, name in ipairs(byRank[rank].names) do
                local r, g, b = ClassColorOf(roster, name)
                AddRow("      " .. name, r, g, b, name, true)
            end
        end
    else
        local L = BuildRoster(raid)
        local groups = L.total / 5
        local perRow = math.min(groups, math.max(1, math.min(8, math.floor((width + GROUP_GAP) / (150 + GROUP_GAP)))))
        perRow = math.ceil(groups / math.ceil(groups / perRow)) -- gleichmäßig auf die Reihen verteilen (8 Gruppen: 4 + 4)
        local gw = math.min(210, math.floor((width - GROUP_GAP * (perRow - 1)) / perRow))
        local gh = GROUP_HEAD + 5 * SLOT_H + 4
        for gi = 1, groups do
            local g = groupFrames[gi]
            if not g then
                g = CreateFrame("Frame", nil, body)
                g.bg = g:CreateTexture(nil, "BACKGROUND")
                g.bg:SetTexture(WHITE)
                g.bg:SetVertexColor(0.12, 0.15, 0.14, 1)
                g.bg:SetAllPoints(g)
                g.title = g:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
                g.title:SetPoint("TOPLEFT", g, "TOPLEFT", 8, -6)
                g.title:SetTextColor(0.72, 0.77, 0.63)
                groupFrames[gi] = g
            end
            local col, row = (gi - 1) % perRow, math.floor((gi - 1) / perRow)
            local gx = col * (gw + GROUP_GAP)
            local gy = y + row * (gh + GROUP_GAP)
            g:ClearAllPoints()
            g:SetPoint("TOPLEFT", body, "TOPLEFT", gx, -gy)
            g:SetSize(gw, gh)
            g:Show()
            g.title:SetText("Gruppe " .. gi)
            for k = 1, 5 do
                local slot = (gi - 1) * 5 + k
                FillSlot(UseSlot(), L.slotOf[slot], slot, gx + 4, gy + GROUP_HEAD + (k - 1) * SLOT_H, gw - 8, roster)
            end
        end
        y = y + math.ceil(groups / perRow) * (gh + GROUP_GAP)

        -- nicht eingeteilt (Überhang oder bewusst herausgenommen); Kopfzeile bleibt, Liste kann in ein eigenes Fenster
        local winP = LW.Open("P")
        if winP then
            LW.Fill("P", L.pool, roster)
        end
        if #L.pool > 0 or canManage then
            local zoneTop = y
            y = y + ROW_H
            local cols = math.max(1, math.min(4, math.floor((width + GROUP_GAP) / (150 + GROUP_GAP))))
            local cw = math.min(210, math.floor((width - GROUP_GAP * (cols - 1)) / cols))
            local poolRows = winP and 0 or math.ceil(#L.pool / cols)
            detail.poolZone:ClearAllPoints()
            detail.poolZone:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -zoneTop)
            detail.poolZone:SetPoint("RIGHT", body, "RIGHT", 0, 0)
            detail.poolZone:SetHeight(ROW_H + (winP and 0 or math.max(1, poolRows) * SLOT_H) + 4)
            detail.poolZone:Show()
            detail.poolTog:SetShown(canManage)
            detail.poolText:ClearAllPoints()
            detail.poolText:SetPoint("TOPLEFT", detail.poolZone, "TOPLEFT", canManage and 36 or 12, -3)
            detail.poolText:SetText(string.format("Nicht eingeteilt (%d)", #L.pool))
            if not winP then
                for i, p in ipairs(L.pool) do
                    local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
                    FillSlot(UseSlot(), p, 0, col * (cw + GROUP_GAP) + 4, y + row * SLOT_H, cw - 8, roster)
                end
            end
            y = y + (winP and 4 or (math.max(1, poolRows) * SLOT_H + 8))
        end
    end

    -- Vorläufig Angemeldete (zählen nicht in die Einteilung)
    tentative = tentative or {}
    y = y + 6
    local winV = LW.Open("V")
    if winV then
        LW.Fill("V", LW.PlayersOf(raid, tentative), roster)
    end
    AddRow(string.format("Vorläufig (%d)", #tentative), 0.45, 0.72, 0.95, nil, nil, kind ~= "G" and "V" or nil)
    if not winV then
        for _, name in ipairs(tentative) do
            local r, g, b = ClassColorOf(roster, name)
            local su = raid.su[name]
            local roleText = kind ~= "G" and su and ROLES[su.r] and ("  |cff9a9a94(" .. ROLES[su.r] .. ")|r") or ""
            AddRow("   " .. name .. roleText .. ExtMark(raid, name), r, g, b, name, true)
        end
    end

    -- Warteliste (hierhin ziehen = auf die Warteliste setzen) und Abgelehnt
    y = y + 6
    local waitTop = y
    local winW = LW.Open("W")
    if winW then
        LW.Fill("W", LW.PlayersOf(raid, wait), roster)
    end
    AddRow(string.format("Warteliste (%d)", #wait), 0.95, 0.65, 0.30, nil, nil, kind ~= "G" and "W" or nil)
    if not winW then
        for _, name in ipairs(wait) do
            local r, g, b = ClassColorOf(roster, name)
            AddRow("   " .. name .. ExtMark(raid, name), r, g, b, name, false)
        end
    end
    detail.waitZone:ClearAllPoints()
    detail.waitZone:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -waitTop)
    detail.waitZone:SetPoint("RIGHT", body, "RIGHT", 0, 0)
    detail.waitZone:SetHeight(y - waitTop)
    detail.waitZone:Show()
    y = y + 6
    local winN = LW.Open("N")
    if winN then
        LW.Fill("N", LW.PlayersOf(raid, declined), roster)
    end
    AddRow(string.format("Abgelehnt (%d)", #declined), 0.60, 0.60, 0.58, nil, nil, kind ~= "G" and "N" or nil)
    if not winN then
        for _, name in ipairs(declined) do
            AddRow("   " .. name .. ExtMark(raid, name), 0.60, 0.60, 0.58, name)
        end
    end
    for i = rowsUsed + 1, #detail.rows do
        detail.rows[i]:Hide()
    end
    for i = slotsUsed + 1, #slotFrames do
        slotFrames[i]:Hide()
        slotFrames[i].name = nil
    end
    detail.body:SetHeight(math.max(1, y + 8))
end

local function RefreshDetailView(raid)
    local dv = detail.view
    local own = OwnName()
    local canManage = CanManage(raid, own)
    detail.canManage = canManage
    local kind = KindOf(raid)
    local st, su = StatusOf(raid, own)
    local roles, wait, declined, tentative = Lists(raid)
    local eligible = IsEligible(raid, own)
    local canRespond = eligible and raid.st == "A"
    local roster = ns:GetRoster(30)
    local W = dv:GetWidth()
    if type(W) ~= "number" or W < 300 then
        W = 640
    end

    -- Kopf
    dv.allBtn:SetShown(canManage and kind ~= "G")
    dv.title:SetText(raid.title .. (raid.st == "C" and "  |cffd96660AUSGESETZT|r" or ""))
    dv.when:SetText(DateStr(raid.ts))
    dv.by:SetText("Erstellt von " .. (raid.by or "?"))
    dv.info:SetText(raid.note or "")
    if needRole[raid.id] and canRespond and not RoleFor(raid) then
        dv.me:SetText("Bitte unten eine Rolle wählen.")
        dv.me:SetTextColor(0.90, 0.45, 0.40)
    elseif st == "Y" then
        dv.me:SetText(kind == "G" and "Du bist angemeldet." or ("Du bist angemeldet als " .. ROLES[su.r or "D"] .. "."))
        dv.me:SetTextColor(0.50, 0.90, 0.50)
    elseif st == "V" then
        dv.me:SetText(kind == "G" and "Du bist vorläufig angemeldet." or ("Du bist vorläufig angemeldet als " .. ROLES[su.r or "D"] .. "."))
        dv.me:SetTextColor(0.45, 0.72, 0.95)
    elseif st == "W" then
        dv.me:SetText("Du stehst auf der Warteliste.")
        dv.me:SetTextColor(0.95, 0.65, 0.30)
    elseif st == "N" then
        dv.me:SetText("Du hast abgelehnt.")
        dv.me:SetTextColor(0.65, 0.65, 0.60)
    elseif eligible then
        dv.me:SetText("Noch keine Antwort.")
        dv.me:SetTextColor(0.90, 0.80, 0.40)
    else
        dv.me:SetText("Für deinen Gildenrang ist keine Anmeldung vorgesehen.")
        dv.me:SetTextColor(0.55, 0.59, 0.50)
    end

    -- Menüleiste unten: Anmeldung (Rolle, Annehmen, Ablehnen, Warteliste), darunter Verwaltung
    local showRoles = canRespond and kind ~= "G"
    local picked = RoleFor(raid)
    detail.roleLabel:SetShown(showRoles)
    local x = showRoles and 118 or 0
    local rightEdge = W - 2
    local roleW = math.floor((W - 8) * 0.13)
    for _, role in ipairs(ROLE_ORDER) do
        local b = detail.roleButtons[role]
        b:SetShown(showRoles)
        if showRoles then
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", dv.bar, "TOPLEFT", x, -10)
            b:SetWidth(roleW)
            b.label:SetText(CountText(raid, role, #roles[role]))
            b:SetLook(picked == role and "active" or "plain")
            x = x + roleW + 6
        end
    end
    if showRoles then
        x = x + 6
    end
    detail.accept:SetShown(canRespond)
    detail.maybe:SetShown(canRespond)
    detail.decline:SetShown(canRespond)
    detail.wait:SetShown(canRespond)
    if canRespond then
        local aw = math.floor((W - x - 18) / 4)
        rightEdge = x + 4 * aw + 18
        for i, b in ipairs({ detail.accept, detail.maybe, detail.decline, detail.wait }) do
            b:SetWidth(aw)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", dv.bar, "TOPLEFT", x + (i - 1) * (aw + 6), -10)
        end
        detail.accept:SetLook(st == "Y" and "active" or "action")
        detail.maybe:SetLook(st == "V" and "active" or "plain")
        detail.decline:SetLook(st == "N" and "active" or "plain")
        detail.wait:SetLook(st == "W" and "active" or "plain")
        detail.accept:SetAlpha(st == "W" and 0.4 or 1)
        detail.maybe:SetAlpha(st == "W" and 0.4 or 1)
    end
    local shown = {}
    for _, b in ipairs(detail.leaderButtons) do
        local show = canManage and (b ~= detail.inviteBtn or kind == "R") and ((b ~= detail.groupBtn and b ~= detail.extBtn) or kind ~= "G")
        b:SetShown(show)
        if show then
            shown[#shown + 1] = b
        end
    end
    if canManage then
        detail.toggleBtn.label:SetText(raid.st == "C" and "Fortsetzen" or "Aussetzen")
    end
    -- Breite nach Text, zwei Gruppen: Termin (Bearbeiten, Aussetzen, Löschen) | Roster (Einladen, Extern, Nicht eingeteilt, Gruppe)
    local GAP, GROUP_GAP = 6, 22
    local widths, sum, gaps, seenFirst, grpStart = {}, 0, 0, false, {}
    for i, b in ipairs(shown) do
        local tw = tonumber(b.label:GetStringWidth())
        widths[i] = math.max(64, (tw and tw > 0 and tw or 70) + 20)
        sum = sum + widths[i]
        if i > 1 then
            if b.grp2 and not seenFirst then
                gaps = gaps + GROUP_GAP
                grpStart[i] = true
            else
                gaps = gaps + GAP
            end
        end
        if b.grp2 then
            seenFirst = true
        end
    end
    -- von der linken Kante der Rollenzeile bis zur rechten Kante der Antwortbuttons, gleichmäßig verteilt
    local LEFT = 4
    local scale = math.max(0.5, (rightEdge - LEFT - gaps) / math.max(1, sum))
    local bx = LEFT
    for i, b in ipairs(shown) do
        if i > 1 then
            bx = bx + (grpStart[i] and GROUP_GAP or GAP)
        end
        local w = math.floor(widths[i] * scale)
        b:SetWidth(w)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", dv.bar, "TOPLEFT", bx, -48)
        bx = bx + w
    end

    local bw = detail.scroll:GetWidth()
    if type(bw) ~= "number" or bw < 100 then
        bw = W - 24
    end
    detail.body:SetWidth(bw)
    LayoutBody(raid, bw, canManage, roles, wait, declined, roster, tentative)
end

-- Filter der Liste: Terminart der Ansicht, gewählter Raid/Dungeon, "nur meine" (angemeldet oder Warteliste)
local function RaidMatches(r, kind)
    if KindOf(r) ~= kind then
        return false
    end
    local key = board.filter[kind]
    if key then
        if kind == "R" then
            local def = ns.Raids and ns.Raids:Get(key)
            if not def or (r.title ~= Clean(def.de or def.name, TITLE_MAX) and r.title ~= Clean(def.name, TITLE_MAX)) then
                return false
            end
        elseif kind == "D" then
            local d = ns.Dungeons and ns.Dungeons:Get(key)
            if not d or Clean(ns.Dungeons:DisplayName(d), TITLE_MAX) ~= r.title then
                return false
            end
        end
    end
    if board.onlyMine then
        local st = StatusOf(r, OwnName())
        if st ~= "Y" and st ~= "V" and st ~= "W" then
            return false
        end
    end
    return true
end

-- Alle kommenden Termine, der nächste oben. kind: Terminart (nil = alle, ohne Filter)
local function UpcomingRaids(kind)
    local list = {}
    local now = Now()
    for _, r in pairs(Raids()) do
        if r.st ~= "D" and r.ts >= now and (kind == nil or RaidMatches(r, kind)) then
            list[#list + 1] = r
        end
    end
    table.sort(list, function(a, b)
        if a.ts ~= b.ts then
            return a.ts < b.ts
        end
        return a.id < b.id
    end)
    return list
end

-- Anzahl der kommenden Termine je Terminart (ohne Filter)
local function CountsByKind()
    local counts = { R = 0, D = 0, Q = 0, G = 0 }
    local now = Now()
    for _, r in pairs(Raids()) do
        if r.st ~= "D" and r.ts >= now then
            local k = KindOf(r)
            counts[k] = counts[k] + 1
        end
    end
    return counts
end

local function RefreshDetail()
    if not rootFrame then
        return
    end
    local own = OwnName()
    local member = IsMember(own)
    detail.newBtn:SetShown(member)

    local all = UpcomingRaids(mode)
    board.empty:SetShown(#all == 0)
    board.count:SetText(string.format("%d %s", #all, #all == 1 and "Termin" or "Termine"))
    board.mineBtn:SetLook(board.onlyMine and "active" or "plain")
    board.mineBtn:SetShown((CountsByKind()[mode] or 0) > 0) -- ohne Termine im Bereich kein Filter
    if #all == 0 then
        board.empty:SetText((board.filter[mode] or board.onlyMine) and "Keine Termine für diesen Filter." or (member and "Keine Termine vorhanden.\nMit „Neuer Termin“ einen Termin anlegen." or "Keine Termine vorhanden."))
    end

    local width = board.scroll:GetWidth()
    if type(width) ~= "number" or width < 100 then
        width = 340
    end
    board.child:SetWidth(width)
    local roster = ns:GetRoster(30)

    local y = 0
    local cw = width
    for i, raid in ipairs(all) do

        local card = GetCard(i)
        card.raidId = raid.id
        card:Show()
        card:ClearAllPoints()
        card:SetWidth(cw)
        card:SetPoint("TOPLEFT", board.child, "TOPLEFT", 0, -y)
        local st, su = StatusOf(raid, own)
        local roles, wait, declined, tentative = Lists(raid)
        local eligible = IsEligible(raid, own)
        local canRespond = eligible and raid.st == "A"

        card.bg:SetVertexColor(0.13, 0.16, 0.15, 1)
        if raid.st == "C" then
            card.bar:SetVertexColor(0.85, 0.40, 0.38, 1)
        elseif st == "Y" then
            card.bar:SetVertexColor(0.50, 0.90, 0.50, 1)
        elseif st == "V" then
            card.bar:SetVertexColor(0.45, 0.72, 0.95, 1)
        elseif st == "W" then
            card.bar:SetVertexColor(0.95, 0.65, 0.30, 1)
        elseif st == "N" then
            card.bar:SetVertexColor(0.45, 0.45, 0.42, 1)
        else
            card.bar:SetVertexColor(1, 0.82, 0.30, 1)
        end

        local title = raid.title
        if raid.st == "C" then
            title = title .. "  |cffd96660AUSGESETZT|r"
        end
        card.title:SetText(title)
        ns.UI:SetActiveColor(card.title)
        card.when:SetText(ShortDate(raid.ts))
        card.when:SetTextColor(0.90, 0.92, 0.86)

        local parts = {}
        if KindOf(raid) == "G" then
            local total = #roles.T + #roles.H + #roles.D
            parts[1] = "|cffe6eadcAngemeldet " .. total .. "|r"
        else
            for _, role in ipairs(ROLE_ORDER) do
                local need = NeedOf(raid, role)
                local color = (need > 0 and #roles[role] >= need) and "|cff80e680" or "|cffe6eadc"
                parts[#parts + 1] = RoleIconText(role, 16) .. " " .. color .. CountText(raid, role, #roles[role]) .. "|r"
            end
        end
        card.roles:SetText(table.concat(parts, "     "))
        card.lists:SetText(string.format("|cff73b8f2Vorläufig %d|r   |cfff2a64dWarteliste %d|r   |cff9a9a94Abgelehnt %d|r", #tentative, #wait, #declined))

        local names = {}
        for _, role in ipairs(ROLE_ORDER) do
            for _, name in ipairs(roles[role]) do
                names[#names + 1] = name
            end
        end
        card.classes:SetText(ClassSummary(names, roster))

        if needRole[raid.id] and canRespond and not RoleFor(raid) then
            card.me:SetText("Rolle in den Details wählen.")
            card.me:SetTextColor(0.90, 0.45, 0.40)
        elseif st == "Y" then
            card.me:SetText(KindOf(raid) == "G" and "Angemeldet" or ("Angemeldet als " .. ROLES[su.r or "D"]))
            card.me:SetTextColor(0.50, 0.90, 0.50)
        elseif st == "V" then
            card.me:SetText(KindOf(raid) == "G" and "Vorläufig angemeldet" or ("Vorläufig als " .. ROLES[su.r or "D"]))
            card.me:SetTextColor(0.45, 0.72, 0.95)
        elseif st == "W" then
            card.me:SetText("Auf der Warteliste")
            card.me:SetTextColor(0.95, 0.65, 0.30)
        elseif st == "N" then
            card.me:SetText("Abgelehnt")
            card.me:SetTextColor(0.65, 0.65, 0.60)
        elseif eligible then
            card.me:SetText("Noch keine Antwort")
            card.me:SetTextColor(0.90, 0.80, 0.40)
        else
            card.me:SetText("Keine Anmeldung vorgesehen")
            card.me:SetTextColor(0.55, 0.59, 0.50)
        end

        y = y + CARD_H + CARD_GAP
    end
    for i = #all + 1, #board.cards do
        board.cards[i]:Hide()
        board.cards[i].raidId = nil
    end
    board.child:SetHeight(math.max(1, y))
end

-- Kalenderansicht auf den verfügbaren Platz verteilen
local calW, calH
local function LayoutCalendar()
    if not calView then
        return
    end
    local w, h = calView:GetWidth(), calView:GetHeight()
    if type(w) ~= "number" or type(h) ~= "number" or w < 100 or h < 100 then
        w, h = 700, 400
    end
    if w == calW and h == calH then
        return
    end
    calW, calH = w, h
    local cw = math.floor(w / 7)
    local top = 58
    local ch = math.max(44, math.floor((h - top) / 6))
    for i, fs in ipairs(calView.weekdays) do
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", calView, "TOPLEFT", (i - 1) * cw, -34)
        fs:SetWidth(cw)
    end
    local maxLines = math.max(1, math.min(8, math.floor((ch - 22) / 13)))
    for i, cell in ipairs(cells) do
        local col, row = (i - 1) % 7, math.floor((i - 1) / 7)
        cell:SetSize(cw - 2, ch - 2)
        cell:ClearAllPoints()
        cell:SetPoint("TOPLEFT", calView, "TOPLEFT", col * cw, -top - row * ch)
        cell.maxLines = maxLines
        for _, fs in ipairs(cell.lines) do
            fs:SetWidth(cw - 10)
        end
    end
end

-- Menü: Zähler (kommende Termine) und gewählte Ansicht
local function RefreshMenu()
    detail.newBtn:SetShown(IsMember(OwnName()))
    local counts = CountsByKind()
    local total = counts.R + counts.D + counts.Q + counts.G
    for id, b in pairs(menu.buttons) do
        local n = id == "cal" and total or counts[id] or 0
        b.count:SetText(tostring(n))
        local active = id == mode
        b:SetLook(active and "active" or "plain")
        b.label:SetTextColor(active and 1 or 0.80, active and 0.82 or 0.82, active and 0.30 or 0.74)
        b.count:SetTextColor(n > 0 and 1 or 0.50, n > 0 and 0.82 or 0.52, n > 0 and 0.30 or 0.48)
        b.icon:SetAlpha(active and 1 or 0.75)
        if b.emb then
            b.emb:SetAlpha(active and 1 or 0.75)
            b.embGlow:SetAlpha(active and 0.3 or 0.22)
        end
    end
end

local function SwitchMode(newMode)
    if newMode == mode then
        return
    end
    mode = newMode
    if newMode ~= "cal" then
        selRaidId = nil
    end
    RefreshAll()
end

RefreshAll = function()
    if not rootFrame or not rootFrame:IsVisible() or not board.mineBtn or not calView or not detail.view then
        return -- noch im Aufbau oder nicht sichtbar
    end
    RefreshMenu()
    local showCal = mode == "cal"
    calView:SetShown(showCal)
    board.panel:SetShown(not showCal)
    if showCal then
        LayoutCalendar()
        RefreshCalendar()
        return
    end
    -- gewählter Termin: Detailansicht statt Liste (er muss zur Ansicht passen und darf nicht gelöscht sein)
    local raid = SelectedRaid()
    if raid and (raid.st == "D" or KindOf(raid) ~= mode) then
        raid = nil
        selRaidId = nil
    end
    board.lv:SetShown(raid == nil)
    detail.view:SetShown(raid ~= nil)
    if not raid or KindOf(raid) == "G" then
        for _, key in ipairs(LW.order) do
            if LW.wins[key] then
                LW.wins[key]:Hide()
            end
        end
    end
    if raid then
        RefreshDetailView(raid)
        return
    end
    local hasAny = (CountsByKind()[mode] or 0) > 0 -- ohne Termine im Bereich keine Filter
    if board.dropR then
        board.dropR:SetShown(mode == "R" and hasAny)
    end
    if board.dropD then
        board.dropD:SetShown(mode == "D" and hasAny)
    end
    board.mineBtn:ClearAllPoints()
    board.mineBtn:SetPoint("TOPLEFT", board.lv, "TOPLEFT", (mode == "R" or mode == "D") and 300 or 0, -2)
    RefreshDetail()
end

-- Aufbau --------------------------------------------------------------------------------------

local function Build(parent)
    rootFrame = parent
    local t = Parts(Now())
    viewYear, viewMonth = t.year, t.month
    selDate = { t.year, t.month, t.day }

    -- Menü links: Kalender, Raids, Dungeon, Allgemein und unten "Neuer Termin"
    local m = CreateFrame("Frame", nil, parent)
    m:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    m:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0)
    m:SetWidth(MENU_W)
    menu.frame = m
    m.bg = m:CreateTexture(nil, "BACKGROUND")
    m.bg:SetTexture(WHITE)
    m.bg:SetVertexColor(0.08, 0.10, 0.09, 1)
    m.bg:SetAllPoints(m)
    for i, item in ipairs(MENU_ITEMS) do
        local b = MakeButton(m, "", MENU_W, 58)
        b:SetPoint("TOPLEFT", m, "TOPLEFT", 0, -(i - 1) * 62)
        b.icon = b:CreateTexture(nil, "ARTWORK", nil, 2)
        b.icon:SetSize(34, 34)
        b.icon:SetPoint("LEFT", b, "LEFT", 14, 0)
        -- goldener Rahmen (Media\\icon_frame.tga) über dem Icon, deckt die Ecken ab
        b.frame = b:CreateTexture(nil, "ARTWORK", nil, 3)
        b.frame:SetTexture("Interface\\AddOns\\Aeternum\\Media\\icon_frame.tga")
        b.frame:SetSize(40, 40)
        b.frame:SetPoint("CENTER", b.icon, "CENTER", 0, 0)
        if item.bg then
            -- Emblem (transparent) auf dunklem Logo-Hintergrund
            b.icon:SetTexture(WHITE)
            b.icon:SetVertexColor(item.bg[1], item.bg[2], item.bg[3], 1)
            b.emb = b:CreateTexture(nil, "ARTWORK", nil, 2)
            b.emb:SetTexture(item.icon)
            b.emb:SetSize(30, 30)
            b.emb:SetPoint("CENTER", b.icon, "CENTER", 0, 0)
            -- zweite Lage additiv darüber: das Emblem leuchtet heller
            b.embGlow = b:CreateTexture(nil, "ARTWORK", nil, 3)
            b.embGlow:SetTexture(item.icon)
            b.embGlow:SetSize(30, 30)
            b.embGlow:SetPoint("CENTER", b.icon, "CENTER", 0, 0)
            b.embGlow:SetBlendMode("ADD")
        else
            b.emb = false
            b.icon:SetTexture(item.icon)
            b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        end
        b.label:SetFontObject("GameFontNormal")
        b.label:ClearAllPoints()
        b.label:SetPoint("LEFT", b.icon, "RIGHT", 14, 0)
        b.label:SetText(item.text)
        b.count = b:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
        b.count:SetPoint("RIGHT", b, "RIGHT", -14, 0)
        b.mode = item.id
        b:SetScript("OnClick", function(self)
            SwitchMode(self.mode)
        end)
        menu.buttons[item.id] = b
    end
    detail.newBtn = MakeButton(m, "Neuer Termin", MENU_W, 40)
    detail.newBtn:SetPoint("BOTTOMLEFT", m, "BOTTOMLEFT", 0, 0)
    detail.newBtn.label:SetFontObject("GameFontNormal")
    detail.newBtn:SetScript("OnClick", function()
        OpenEdit(nil, KIND_NAME[mode] and mode or "R")
    end)

    -- Inhaltsbereich rechts neben dem Menü
    local area = CreateFrame("Frame", nil, parent)
    area:SetPoint("TOPLEFT", parent, "TOPLEFT", MENU_W + 14, 0)
    area:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

    -- Kalenderansicht (füllt den ganzen Bereich)
    calView = CreateFrame("Frame", nil, area)
    calView:SetAllPoints(area)
    local prev = MakeButton(calView, "<", 28, 24)
    prev:SetPoint("TOPLEFT", calView, "TOPLEFT", 0, 0)
    prev:SetScript("OnClick", function()
        ShiftMonth(-1)
        RefreshAll()
    end)
    monthLabel = calView:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    monthLabel:SetPoint("LEFT", prev, "RIGHT", 6, 0)
    monthLabel:SetWidth(170)
    monthLabel:SetJustifyH("CENTER")
    monthLabel:SetTextColor(0.93, 0.94, 0.89)
    local nextBtn = MakeButton(calView, ">", 28, 24)
    nextBtn:SetPoint("LEFT", monthLabel, "RIGHT", 6, 0)
    nextBtn:SetScript("OnClick", function()
        ShiftMonth(1)
        RefreshAll()
    end)
    local todayBtn = MakeButton(calView, "Heute", 60, 24)
    todayBtn:SetPoint("LEFT", nextBtn, "RIGHT", 8, 0)
    todayBtn:SetLook("plain")
    todayBtn:SetScript("OnClick", function()
        GoToday()
        RefreshAll()
    end)
    calView.weekdays = {}
    for i = 1, 7 do
        local fs = calView:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        fs:SetText(WEEKDAYS[i])
        fs:SetTextColor(0.66, 0.70, 0.58)
        calView.weekdays[i] = fs
    end
    for i = 1, 42 do
        local cell = CreateFrame("Button", nil, calView)
        cell:SetSize(CELL_W - 2, CELL_H - 2)
        cell:RegisterForClicks("LeftButtonUp")
        cell.bg = cell:CreateTexture(nil, "BACKGROUND")
        cell.bg:SetTexture(WHITE)
        cell.bg:SetAllPoints(cell)
        local hl = cell:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(WHITE)
        hl:SetVertexColor(1, 1, 1, 0.08)
        hl:SetAllPoints(cell)
        cell.todayMark = cell:CreateTexture(nil, "BORDER")
        cell.todayMark:SetTexture(WHITE)
        cell.todayMark:SetVertexColor(1, 0.82, 0.30, 0.9)
        cell.todayMark:SetHeight(2)
        cell.todayMark:SetPoint("BOTTOMLEFT")
        cell.todayMark:SetPoint("BOTTOMRIGHT")
        cell.num = cell:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        cell.num:SetPoint("TOPLEFT", cell, "TOPLEFT", 4, -3)
        cell.lines = {}
        cell.maxLines = 2
        for line = 1, 8 do
            local fs = cell:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
            fs:SetPoint("TOPLEFT", cell, "TOPLEFT", 4, -18 - (line - 1) * 13)
            fs:SetWidth(CELL_W - 10)
            fs:SetJustifyH("LEFT")
            fs:SetWordWrap(false)
            cell.lines[line] = fs
        end
        -- Klick wählt nur den Tag aus (Markierung); es öffnet sich kein Termin
        cell:SetScript("OnClick", function(self)
            local d = self.date
            if d then
                selDate = { d[1], d[2], d[3] }
                if d[2] ~= viewMonth or d[1] ~= viewYear then
                    viewYear, viewMonth = d[1], d[2]
                end
                RefreshAll()
            end
        end)
        cells[i] = cell
    end
    calView:SetScript("OnSizeChanged", function()
        LayoutCalendar()
        RefreshAll()
    end)

    -- Terminkarten (Liste) und Detailansicht teilen sich den Bereich rechts vom Menü
    local panel = CreateFrame("Frame", nil, area)
    panel:SetAllPoints(area)
    board.panel = panel

    -- Liste: Kachel je Termin über die ganze Breite
    local lv = CreateFrame("Frame", nil, panel)
    lv:SetAllPoints(panel)
    board.lv = lv
    -- Filter: Raid bzw. Dungeon (je nach Ansicht) und "nur meine"
    if ns.UI and ns.UI.CreateDropdown then
        board.dropR = ns.UI:CreateDropdown(lv, 290, "Alle Raids", nil, function()
            -- Raidname mit Größe, rechts die Anzahl kommender Termine
            local counts = {}
            for _, r in pairs(Raids()) do
                if r.st ~= "D" and r.ts >= Now() and KindOf(r) == "R" then
                    counts[r.title] = (counts[r.title] or 0) + 1
                end
            end
            local out = {}
            for _, raid in ipairs(ns.Raids and ns.Raids.list or {}) do
                local name = raid.de or raid.name
                local n = (counts[Clean(name, TITLE_MAX)] or 0)
                if raid.de and raid.name ~= raid.de then
                    n = n + (counts[Clean(raid.name, TITLE_MAX)] or 0)
                end
                out[#out + 1] = {
                    key = raid.key,
                    label = raid.size and string.format("%s (%der)", name, raid.size) or name,
                    right = tostring(n),
                    r = 1, g = 1, b = 1,
                }
            end
            return out
        end, function(key)
            board.filter.R = key
            RefreshAll()
        end)
        board.dropR:SetPoint("TOPLEFT", lv, "TOPLEFT", 0, -2)
        board.dropD = ns.UI:CreateDropdown(lv, 290, "Alle Dungeons", nil, function()
            local out = {}
            for _, d in ipairs(ns.Dungeons and ns.Dungeons.list or {}) do
                out[#out + 1] = { key = d.key, label = ns.Dungeons:DisplayName(d), r = 1, g = 1, b = 1 }
            end
            return out
        end, function(key)
            board.filter.D = key
            RefreshAll()
        end)
        board.dropD:SetPoint("TOPLEFT", lv, "TOPLEFT", 0, -2)
    end
    board.mineBtn = MakeButton(lv, "Nur meine", 110, 24)
    board.mineBtn:SetPoint("TOPLEFT", lv, "TOPLEFT", 300, -2)
    board.mineBtn:SetLook("plain")
    board.mineBtn:SetScript("OnClick", function()
        board.onlyMine = not board.onlyMine
        RefreshAll()
    end)
    board.count = lv:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    board.count:SetPoint("TOPRIGHT", lv, "TOPRIGHT", -26, -8)
    board.count:SetJustifyH("RIGHT")
    board.count:SetTextColor(0.64, 0.67, 0.60)
    board.scroll = CreateFrame("ScrollFrame", "AeternumPlannerScroll", lv, "UIPanelScrollFrameTemplate")
    board.scroll:SetPoint("TOPLEFT", lv, "TOPLEFT", 0, -36)
    board.scroll:SetPoint("BOTTOMRIGHT", lv, "BOTTOMRIGHT", -24, 0)
    board.child = CreateFrame("Frame", nil, board.scroll)
    board.child:SetSize(600, 1)
    board.scroll:SetScrollChild(board.child)
    board.scroll:SetScript("OnSizeChanged", function(self, w)
        if type(w) == "number" and w > 100 then
            board.child:SetWidth(w)
            RefreshAll()
        end
    end)
    board.empty = lv:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    board.empty:SetPoint("TOPLEFT", lv, "TOPLEFT", 4, -48)
    board.empty:SetJustifyH("LEFT")
    board.empty:SetTextColor(0.64, 0.67, 0.60)

    -- Detailansicht des gewählten Termins (ersetzt die Liste)
    local dv = CreateFrame("Frame", nil, panel)
    dv:SetAllPoints(panel)
    dv:Hide()
    detail.view = dv
    dv.back = MakeButton(dv, "< Zurück", 92, 30)
    dv.back:SetPoint("TOPLEFT", dv, "TOPLEFT", 0, 0)
    dv.back:SetScript("OnClick", function()
        selRaidId = nil
        RefreshAll()
    end)
    dv.title = dv:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    dv.title:SetPoint("TOPLEFT", dv, "TOPLEFT", 106, -2)
    dv.title:SetJustifyH("LEFT")
    dv.title:SetWordWrap(false)
    ns.UI:SetActiveColor(dv.title)
    -- Pfeil ohne Rahmen, groß genug, damit er sofort auffällt
    dv.allBtn = CreateFrame("Button", nil, dv)
    dv.allBtn:SetSize(30, 30)
    dv.allBtn:SetPoint("TOPRIGHT", dv, "TOPRIGHT", -2, 1)
    dv.allBtn:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
    dv.allBtn:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
    dv.allBtn:SetHighlightTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Highlight", "ADD")
    dv.allBtn:SetScript("OnClick", function()
        LW.ToggleAll()
    end)
    SetTip(dv.allBtn, "Listen-Fenster", "Öffnet alle Fenster für Nicht eingeteilt, Vorläufig, Warteliste und Abgelehnt auf einmal. Noch einmal klicken schließt sie wieder.")
    dv.when = dv:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    dv.when:SetPoint("BOTTOMLEFT", dv.title, "BOTTOMRIGHT", 16, 1)
    dv.when:SetTextColor(0.90, 0.92, 0.86)
    dv.by = dv:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    dv.by:SetPoint("BOTTOMLEFT", dv.when, "BOTTOMRIGHT", 14, 0)
    dv.by:SetTextColor(0.55, 0.59, 0.50)
    dv.me = dv:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    dv.me:SetPoint("TOPRIGHT", dv, "TOPRIGHT", 0, -30)
    dv.me:SetJustifyH("RIGHT")
    dv.info = dv:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    dv.info:SetPoint("TOPLEFT", dv, "TOPLEFT", 106, -33)
    dv.info:SetPoint("RIGHT", dv.me, "LEFT", -10, 0)
    dv.info:SetJustifyH("LEFT")
    dv.info:SetWordWrap(false)
    dv.info:SetTextColor(0.72, 0.77, 0.63)

    -- Inhalt (Roster bzw. Liste), scrollt für sich
    detail.scroll = CreateFrame("ScrollFrame", "AeternumPlannerDetailScroll", dv, "UIPanelScrollFrameTemplate")
    detail.scroll:SetPoint("TOPLEFT", dv, "TOPLEFT", 0, -54)
    detail.scroll:SetPoint("BOTTOMRIGHT", dv, "BOTTOMRIGHT", -24, BAR_H + 8)
    detail.body = CreateFrame("Frame", nil, detail.scroll)
    detail.body:SetSize(600, 1)
    detail.scroll:SetScrollChild(detail.body)
    detail.scroll:SetScript("OnSizeChanged", function(self, w)
        if type(w) == "number" and w > 100 then
            detail.body:SetWidth(w)
            RefreshAll()
        end
    end)
    detail.rows = {}
    -- Flächen, auf die Spieler gezogen werden können
    detail.poolZone = CreateFrame("Frame", nil, detail.body)
    detail.poolZone.bg = detail.poolZone:CreateTexture(nil, "BACKGROUND")
    detail.poolZone.bg:SetTexture(WHITE)
    detail.poolZone.bg:SetVertexColor(0.10, 0.12, 0.11, 1)
    detail.poolZone.bg:SetAllPoints(detail.poolZone)
    detail.poolTog = MakeButton(detail.poolZone, "»", 22, 16)
    detail.poolTog:SetPoint("TOPLEFT", detail.poolZone, "TOPLEFT", 8, -2)
    detail.poolTog:SetLook("plain")
    detail.poolTog:SetScript("OnClick", function()
        LW.Toggle("P")
    end)
    SetTip(detail.poolTog, "Nicht eingeteilt", "In eigenem Fenster öffnen oder schließen.")
    detail.poolText = detail.poolZone:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    detail.poolText:SetPoint("TOPLEFT", detail.poolZone, "TOPLEFT", 12, -3)
    detail.poolText:SetTextColor(0.72, 0.77, 0.63)
    detail.poolZone:Hide()
    detail.waitZone = CreateFrame("Frame", nil, detail.body)
    detail.waitZone.bg = detail.waitZone:CreateTexture(nil, "BACKGROUND")
    detail.waitZone.bg:SetTexture(WHITE)
    detail.waitZone.bg:SetVertexColor(0.15, 0.12, 0.08, 1)
    detail.waitZone.bg:SetAllPoints(detail.waitZone)
    detail.waitZone:Hide()

    -- Menüleiste unten: Anmeldung und Verwaltung waagerecht
    dv.bar = CreateFrame("Frame", nil, dv)
    dv.bar:SetPoint("BOTTOMLEFT", dv, "BOTTOMLEFT", 0, 0)
    dv.bar:SetPoint("BOTTOMRIGHT", dv, "BOTTOMRIGHT", 0, 0)
    dv.bar:SetHeight(BAR_H)
    dv.bar.bg = dv.bar:CreateTexture(nil, "BACKGROUND")
    dv.bar.bg:SetTexture(WHITE)
    dv.bar.bg:SetVertexColor(0.08, 0.10, 0.09, 1)
    dv.bar.bg:SetAllPoints(dv.bar)
    local bar = dv.bar

    detail.roleLabel = bar:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    detail.roleLabel:SetPoint("TOPLEFT", bar, "TOPLEFT", 4, -17)
    detail.roleLabel:SetTextColor(0.72, 0.77, 0.63)
    detail.roleLabel:SetText("Wähle deine Rolle")
    detail.roleButtons = {}
    for _, role in ipairs(ROLE_ORDER) do
        local b = MakeButton(bar, "", 90, 30)
        RoleIconButton(b, role, 20)
        b.role = role
        b:SetScript("OnClick", function(self)
            local raid = SelectedRaid()
            if not raid then
                return
            end
            pickRoles[raid.id] = self.role
            needRole[raid.id] = nil
            local st = StatusOf(raid, OwnName())
            if st == "Y" or st == "V" then
                Respond(raid, st, self.role) -- Rolle wechseln
            else
                RefreshAll()
            end
        end)
        detail.roleButtons[role] = b
    end
    detail.accept = MakeButton(bar, "Annehmen", 100, 30)
    detail.accept:SetScript("OnClick", function()
        local raid = SelectedRaid()
        if raid then
            DoAccept(raid)
        end
    end)
    detail.maybe = MakeButton(bar, "Vorläufig", 100, 30)
    detail.maybe:SetScript("OnClick", function()
        local raid = SelectedRaid()
        if raid then
            DoTentative(raid)
        end
    end)
    detail.decline = MakeButton(bar, "Ablehnen", 100, 30)
    detail.decline:SetScript("OnClick", function()
        local raid = SelectedRaid()
        if raid then
            Respond(raid, "N", RoleFor(raid))
        end
    end)
    detail.wait = MakeButton(bar, "Warteliste", 100, 30)
    detail.wait:SetScript("OnClick", function()
        local raid = SelectedRaid()
        if raid then
            DoWait(raid)
        end
    end)

    SetTip(detail.accept, "Annehmen", "Du nimmst teil, mit der gewählten Rolle.")
    SetTip(detail.maybe, "Vorläufig", "Du kommst voraussichtlich, bist aber noch nicht sicher.")
    SetTip(detail.decline, "Ablehnen", "Du nimmst nicht teil.")
    SetTip(detail.wait, "Warteliste", "Du setzt dich auf die Warteliste.")

    detail.leaderButtons = {}
    local function LeaderButton(text, onClick)
        local b = MakeButton(bar, text, 100, 26)
        b:SetLook("plain")
        b:SetScript("OnClick", onClick)
        detail.leaderButtons[#detail.leaderButtons + 1] = b
        return b
    end
    LeaderButton("Bearbeiten", function()
        local raid = SelectedRaid()
        if raid then
            OpenEdit(raid)
        end
    end)
    detail.toggleBtn = LeaderButton("Aussetzen", function()
        local raid = SelectedRaid()
        if raid then
            RP.SaveRaid(raid.id, { st = raid.st == "C" and "A" or "C" })
        end
    end)
    LeaderButton("Löschen", function()
        local raid = SelectedRaid()
        if not raid then
            return
        end
        local id = raid.id
        ns.UI:ShowInputDialog({
            title = "Termin löschen",
            text = string.format("Möchtest du den Termin „%s“ (%s) wirklich löschen? Alle angemeldeten Spieler werden benachrichtigt.", raid.title, DateStr(raid.ts)),
            accept = "Ja",
            cancel = "Nein",
            noBox = true,
            onAccept = function()
                local r = Raids()[id]
                if r then
                    RP.SaveRaid(id, { st = "D" })
                    if selRaidId == id then
                        selRaidId = nil
                    end
                    RefreshAll()
                end
                return true
            end,
        })
    end)
    detail.inviteBtn = LeaderButton("Einladen", function()
        local raid = SelectedRaid()
        if raid then
            OpenInvite(raid)
        end
    end)
    detail.extBtn = LeaderButton("Externer Spieler", function()
        local raid = SelectedRaid()
        if raid then
            OpenExternal(raid)
        end
    end)
    SetTip(detail.extBtn, "Externer Spieler", "Trägt einen Spieler außerhalb der Gilde oder ohne Addon ins Roster ein.")
    detail.groupBtn = LeaderButton("Gruppe einladen", function()
        local raid = SelectedRaid()
        if raid then
            RP.InviteRoster(raid)
        end
    end)
    SetTip(detail.groupBtn, "Gruppe einladen", "Lädt alle im Roster eingeteilten Spieler in deine Gruppe bzw. deinen Schlachtzug ein.")
    for _, b in ipairs({ detail.inviteBtn, detail.extBtn, detail.groupBtn }) do
        b.grp2 = true -- zweite Gruppe: Roster-Werkzeuge, optisch abgesetzt
    end

    -- Spieler, der beim Einteilen gerade gezogen wird
    detail.ghost = CreateFrame("Frame", nil, UIParent)
    detail.ghost:SetSize(170, 26)
    detail.ghost:SetFrameStrata("TOOLTIP")
    detail.ghost.bg = detail.ghost:CreateTexture(nil, "BACKGROUND")
    detail.ghost.bg:SetTexture(WHITE)
    detail.ghost.bg:SetVertexColor(0.04, 0.05, 0.05, 0.92)
    detail.ghost.bg:SetAllPoints(detail.ghost)
    detail.ghost.text = detail.ghost:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    detail.ghost.text:SetPoint("LEFT", detail.ghost, "LEFT", 8, 0)
    detail.ghost:Hide()
    detail.ghost:SetScript("OnUpdate", function(self)
        local x, y = GetCursorPosition()
        local scale = UIParent:GetEffectiveScale()
        if type(x) == "number" and type(scale) == "number" and scale > 0 then
            self:ClearAllPoints()
            self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale + 10, y / scale - 6)
        end
        for _, sf in ipairs(slotFrames) do
            sf.hl:SetShown(sf:IsShown() and sf.slotIndex ~= nil and sf.slotIndex > 0 and Over(sf))
        end
    end)

    parent:HookScript("OnShow", function()
        RefreshAll()
    end)
    RefreshAll()
end

local function OnShow()
    RefreshAll()
    pcall(RP.Cal.Poll)
end

ns:RegisterModule({
    id = MODULE_ID,
    title = "Terminplaner",
    order = 16,
    icon = "Interface\\AddOns\\Aeternum\\Media\\calendar_icon.tga",
    Build = Build,
    OnShow = OnShow,
})

-- Öffnet das Hauptfenster im Terminplaner direkt in den Details des Termins (z. B. aus dem Erinnerungsfenster)
function RP.OpenRaid(id)
    local raid = Raids()[id]
    if not raid then
        return
    end
    mode = KindOf(raid)
    selRaidId = id
    board.scrollTo = id
    local t = Parts(raid.ts)
    selDate = { t.year, t.month, t.day }
    ns.UI:OpenTab(MODULE_ID)
    RefreshAll()
end

-- Position und Größe der Listenfenster mit den übrigen Anzeige-Einstellungen zurücksetzen
if type(ns.RegisterUIReset) == "function" then
    ns:RegisterUIReset(function()
        if type(AeternumDB) == "table" then
            AeternumDB.plannerWindows = nil
        end
        for _, f in pairs(LW.wins) do
            LW.Place(f)
        end
    end)
end

-- Für Tests
RP.OpenEdit = OpenEdit
RP._test = {
    GetEdit = function() return editDialog end, SwitchMode = SwitchMode, CountsByKind = CountsByKind, KindOf = KindOf,
    ApplyRaid = ApplyRaid, ApplySignup = ApplySignup, ApplyWait = ApplyWait, ApplyInvite = ApplyInvite,
    OnMessage = OnMessage, Lists = Lists, StatusOf = StatusOf, Weekday = Weekday, DaysInMonth = DaysInMonth,
    GetListWindow = LW.Get, BuildRoster = BuildRoster, SelectRaid = SelectRaid, IsEligible = IsEligible, IsLeader = IsLeader, CanManage = CanManage, IsMember = IsMember, Respond = Respond, CheckReminders = CheckReminders, SendAll = SendAll,
}
