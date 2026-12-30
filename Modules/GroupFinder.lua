local _, ns = ...

-- Gruppensuche für die Gilde (ähnlich der Gruppensuche des Clients, aber nur für Aeternum-Nutzer).
--
-- Ablauf
--   * Ein Spieler startet eine Suche (Dungeon, Schlachtzug oder Benutzerdefiniert) und listet damit seine Gruppe.
--   * Alle anderen sehen die Gruppe samt Rollen der Mitglieder und können sich mit ihren Rollen anmelden.
--   * Jeder, der das Addon öffnet, sieht die Gruppen UND wer sich bei welcher Gruppe angemeldet hat (mit Rolle).
--   * Ist das Addon geschlossen, zeigt ein kleines Fenster neue Anmeldungen und den Stand der eigenen Gruppe
--     bzw. der Gruppe, bei der man angemeldet ist.
--
-- Austausch: Addon-Nachrichten über den Gildenkanal (ns.Sync, Nachrichtentyp "LFG", Felder mit "|" getrennt)
--   LFG|G|Kat|Aktivität|Titel|MinLv|MaxLv|Mitglieder|Notiz|Gesucht|Start   Gruppe (Absender = Leiter); Mitglieder z. B. "TD,H,?",
--                                            Gesucht z. B. "1,1,3" (Tank,Heiler,Schaden); Start = Unix-Zeit oder 0
--                                            (je Mitglied seine Rolle T/H/D; "?" älterer Versionen zählt als Schaden)
--   LFG|P|Kat|Aktivität|Titel|MinLv|MaxLv|Rollen|Klasse|Level|Notiz|Start   Einzelspieler sucht eine Gruppe (Absender = Spieler)
--   LFG|X                                    Gruppe bzw. Spielereintrag beendet
--   LFG|A|Leiter|Rollen|Klasse|Level         Anmeldung (Absender = Bewerber); Rollen z. B. "TD"
--   LFG|W|Leiter                             Abmeldung
--   LFG|Q                                    Anfrage nach dem aktuellen Stand
-- Gruppen und Anmeldungen werden jede Minute erneuert und verfallen nach 200 Sekunden ohne Lebenszeichen.
--
-- Dungeons (lua\Dungeons.lua) und Schlachtzüge (lua\Raids.lua) kommen aus den zentralen Listen; dort stehen auch
-- Namen, Levelbereiche und Quellen. Anzeigename: Client-Name (Gebiets-ID), im deutschen Client sonst Deutsch, sonst englisch.
-- Weitere Aktivitäten lassen sich über "Benutzerdefiniert" suchen.

local GF = {}
ns.GroupFinder = GF

local W = {} -- Fenster- und Listenreferenzen gebündelt (Lua-Limit: 60 Upvalues je Funktion, 200 Locals je Datei)
local C = {} -- Konstanten gebündelt (Lua-Limit: höchstens 200 Locals je Datei, Ziel unter 140)
C.WHITE = "Interface\\Buttons\\WHITE8x8"
C.MODULE_ID = "groupfinder"
C.MSG = "LFG"
C.STALE_AFTER = 180 -- Einträge ohne Lebenszeichen (offline) verfallen nach 3 Minuten
C.OFFLINE_LIMIT = 180 -- länger offline: eigene Suche beim nächsten Login beenden
C.HEARTBEAT = 60
C.RENEW_INTERVAL = 900 -- alle 15 Minuten Rückfrage beim Ersteller
C.RENEW_TIMEOUT = 60 -- 60 Sekunden Antwortzeit; keine Antwort -> Suche löschen
C.renewPending = false
C.renewDeadline = 0
C.renewAnswered = false
C.TITLE_CHARS = 30
C.NOTE_CHARS = 40
C.ICON_SIZE = 16

local ROLES = { T = "Tank", H = "Heiler", D = "Schaden" }
local ROLE_ORDER = { "T", "H", "D" }
-- Rollen-Symbole wie in der Gruppensuche des Clients (Textur 64x64, Pixelbereiche links, rechts, oben, unten)
C.ROLE_TEXTURE = "Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES"
C.ROLE_ICON = { T = C.ROLE_TEXTURE, H = C.ROLE_TEXTURE, D = C.ROLE_TEXTURE }
C.ROLE_PIXELS = { T = { 0, 19, 22, 41 }, H = { 20, 39, 1, 20 }, D = { 20, 39, 22, 41 } }
C.ROLE_BIG_TEXTURE = "Interface\\LFGFrame\\UI-LFG-ICON-ROLES"
C.ROLE_BIG_GRID = { T = { 1, 2 }, H = { 2, 1 }, D = { 2, 2 } }
local function SetBigRoleTexture(tex, role)
    local gx, gy = C.ROLE_BIG_GRID[role][1], C.ROLE_BIG_GRID[role][2]
    local cell = 67 / 256
    tex:SetTexture(C.ROLE_BIG_TEXTURE)
    tex:SetTexCoord((gx - 1) * cell, gx * cell, (gy - 1) * cell, gy * cell)
end
local function SetRoleTexture(tex, role)
    local px = C.ROLE_PIXELS[role]
    tex:SetTexture(C.ROLE_TEXTURE)
    tex:SetTexCoord(px[1] / 64, px[2] / 64, px[3] / 64, px[4] / 64)
end
-- Welche Rollen eine Klasse überhaupt übernehmen kann (Tank-/Heiler-Spec vorhanden)
C.CLASS_ROLES = {
    WARRIOR = { T = true, D = true },
    PALADIN = { T = true, H = true, D = true },
    DRUID = { T = true, H = true, D = true },
    PRIEST = { H = true, D = true },
    SHAMAN = { H = true, D = true },
    HUNTER = { D = true },
    ROGUE = { D = true },
    MAGE = { D = true },
    WARLOCK = { D = true },
}
-- Talentreihenfolge (Reiter 1-3) in Classic und die Rolle(n) des Specs
C.TALENT_ROLES = {
    WARRIOR = { "D", "D", "T" },
    PALADIN = { "H", "T", "D" },
    PRIEST = { "H", "H", "D" },
    SHAMAN = { "D", "D", "H" },
    DRUID = { "D", "TD", "H" },
    HUNTER = { "D", "D", "D" },
    ROGUE = { "D", "D", "D" },
    MAGE = { "D", "D", "D" },
    WARLOCK = { "D", "D", "D" },
}

-- Dungeons kommen zentral aus lua\Dungeons.lua, Schlachtzüge aus lua\Raids.lua
-- { key, name, min, max, size (nur Schlachtzug) }
local DUNGEONS = {}
for _, d in ipairs(ns.Dungeons and ns.Dungeons.list or {}) do
    DUNGEONS[#DUNGEONS + 1] = { d.key, d.name, d.min, d.max }
end
local RAIDS = {}
for _, r in ipairs(ns.Raids and ns.Raids.list or {}) do
    RAIDS[#RAIDS + 1] = { r.key, r.name, r.min, r.max, r.size }
end

-- Deutsche Namen und Gebiets-IDs (der Client liefert den Namen in seiner Sprache) aus den zentralen Listen
local DE_NAME = {}
for _, d in ipairs(ns.Dungeons and ns.Dungeons.list or {}) do
    DE_NAME[d.key] = d.de
end
for _, r in ipairs(ns.Raids and ns.Raids.list or {}) do
    DE_NAME[r.key] = r.de
end
local AREA_ID = {}
for _, d in ipairs(ns.Dungeons and ns.Dungeons.list or {}) do
    if d.areaId then
        AREA_ID[d.key] = d.areaId
    end
end
for _, r in ipairs(ns.Raids and ns.Raids.list or {}) do
    if r.areaId then
        AREA_ID[r.key] = r.areaId
    end
end

C.CATS = {
    { id = "dungeon", label = "Dungeon", list = DUNGEONS },
    { id = "raid", label = "Schlachtzug", list = RAIDS },
    { id = "custom", label = "Benutzerdefiniert" },
}
C.DEF = { dungeon = {}, raid = {} }
for _, e in ipairs(DUNGEONS) do
    C.DEF.dungeon[e[1]] = { key = e[1], name = e[2], min = e[3], max = e[4], size = 5 }
end
for _, e in ipairs(RAIDS) do
    C.DEF.raid[e[1]] = { key = e[1], name = e[2], min = e[3], max = e[4], size = e[5] }
end

-- ---------------------------------------------------------------------------------------------
-- Zustand
-- ---------------------------------------------------------------------------------------------

local db -- AeternumDB.lfg: role, showAll, search, applied
local groups = {} -- [Leiter] = Gruppe
local apps = {} -- [Leiter] = { [Name] = { role, class, level, seen } }
local players = {} -- [Name] = Einzelspieler, der eine Gruppe sucht (cat, act, title, min, max, role, class, level, note, startAt, seen)
local category = "dungeon"
local selected = { dungeon = nil, raid = nil }
local miniDismissed = false

-- Auswahl links (Dungeon/Schlachtzug) zurücksetzen, auch die gespeicherte
local function ClearSelection()
    selected.dungeon, selected.raid = nil, nil
    if db then
        db.selected = nil
    end
end

local function Now()
    return type(time) == "function" and time() or 0
end

local function OwnName()
    return ns:StripRealm(ns:GetOwnName() or "")
end

local function PlayerLevel()
    return type(UnitLevel) == "function" and UnitLevel("player") or 1
end

local function EnsureDB()
    if type(AeternumDB) ~= "table" then
        return nil
    end
    if type(AeternumDB.lfg) ~= "table" then
        AeternumDB.lfg = {}
    end
    db = AeternumDB.lfg
    if type(db.applied) ~= "table" then
        db.applied = {}
    end
    return db
end

local function PlayerClass()
    local _, token = UnitClass("player")
    return token
end

-- Rollenstring ("TD") aus Auswahltabelle, nur gültige Rollen der Klasse
local function RoleString(set)
    local allowed = C.CLASS_ROLES[PlayerClass()] or {}
    local s = ""
    for _, r in ipairs(ROLE_ORDER) do
        if set and set[r] and allowed[r] then
            s = s .. r
        end
    end
    return s
end

-- Ausgegebene Talentpunkte eines Talentbaums (aktive Talentgruppe): Summe der Ränge aller Talente.
-- Gleiche Abfrage wie in AchievementsClassic, sie funktioniert in WoW Forever.
local function TabPoints(tab)
    if ns.BiSScore and type(ns.BiSScore.GetTalentTabPoints) == "function" then
        local pts = ns.BiSScore:GetTalentTabPoints()
        if type(pts) == "table" and pts[tab] ~= nil then
            return pts[tab]
        end
    end
    if type(GetNumTalents) ~= "function" or type(GetTalentInfo) ~= "function" then
        return 0
    end
    local group
    if C_SpecializationInfo and type(C_SpecializationInfo.GetActiveSpecGroup) == "function" then
        local ok, g = pcall(C_SpecializationInfo.GetActiveSpecGroup, false, false)
        group = ok and tonumber(g) or nil
    end
    if not group and type(GetActiveTalentGroup) == "function" then
        local ok, g = pcall(GetActiveTalentGroup, false, false)
        group = ok and tonumber(g) or nil
    end
    local okCount, count = pcall(GetNumTalents, tab)
    count = okCount and tonumber(count) or 0
    local total = 0
    for index = 1, count do
        local ok, _, _, _, _, rank = pcall(GetTalentInfo, tab, index, false, false, group)
        if not ok then
            ok, _, _, _, _, rank = pcall(GetTalentInfo, tab, index)
        end
        if ok then
            total = total + (tonumber(rank) or 0)
        end
    end
    return total
end

-- Standard: Rolle des Specs mit den meisten Talentpunkten; Klassen mit nur einer Rolle haben diese;
-- ohne eindeutige Talentverteilung gilt Schaden.
local function DefaultRoles()
    local class = PlayerClass()
    local allowed = C.CLASS_ROLES[class] or { D = true }
    -- im Addon gewählte Standardrolle (Einstellungen, sonst eindeutige Gildennotiz), sofern die Klasse sie kann
    local own = type(ns.GetOwnRole) == "function" and ns:GetOwnRole() or nil
    if own and allowed[own] then
        return { [own] = true }
    end
    local only, count = nil, 0
    for r in pairs(allowed) do
        only, count = r, count + 1
    end
    if count == 1 then
        return { [only] = true }
    end
    local tabs = C.TALENT_ROLES[class]
    if tabs then
        local best, bestPoints, tie = nil, 0, false
        for index, roles in ipairs(tabs) do
            local points = TabPoints(index)
            if points > bestPoints then
                best, bestPoints, tie = roles, points, false
            elseif points == bestPoints and points > 0 then
                tie = true
            end
        end
        if best and not tie then
            local set = {}
            for r in best:gmatch(".") do
                set[r] = true
            end
            return set
        end
    end
    return { D = true }
end

-- Gewählte Rollen werden je Charakter gespeichert und gelten danach als Standard (auch ohne jede Rolle,
-- wenn alle abgewählt wurden). Nur ohne gespeicherte Auswahl gilt die Talent-Vorgabe.
local function MyRoles()
    if db then
        if type(db.rolesByChar) ~= "table" then
            db.rolesByChar = {}
        end
        local saved = db.rolesByChar[OwnName()]
        if type(saved) == "table" then
            return saved
        end
    end
    return DefaultRoles()
end

-- gespeicherte Rollenauswahl dieses Charakters verwerfen, damit die Standardrolle gilt
function GF:ResetOwnRoles()
    if db and type(db.rolesByChar) == "table" then
        db.rolesByChar[OwnName()] = nil
    end
end

local function SaveRoles(set)
    if db then
        if type(db.rolesByChar) ~= "table" then
            db.rolesByChar = {}
        end
        db.rolesByChar[OwnName()] = set
    end
end

local function MyRoleString()
    return RoleString(MyRoles())
end

local function RoleName(str)
    local names = {}
    for r in tostring(str):gmatch("[THD]") do
        names[#names + 1] = ROLES[r]
    end
    return #names > 0 and table.concat(names, "/") or ROLES.D
end

local function RoleIcons(str)
    if str == "?" then
        str = "D" -- es gibt nur Tank, Heiler, Schaden
    end
    if str == "" then
        return "|cff9aa28e?|r"
    end
    local out = {}
    for r in str:gmatch("[THD]") do
        out[#out + 1] = string.format("|T%s:%d:%d:0:0:64:64:%d:%d:%d:%d|t", C.ROLE_TEXTURE, C.ICON_SIZE, C.ICON_SIZE,
            C.ROLE_PIXELS[r][1], C.ROLE_PIXELS[r][2], C.ROLE_PIXELS[r][3], C.ROLE_PIXELS[r][4])
    end
    return table.concat(out, "")
end

local function Clean(text, maxChars)
    if type(text) ~= "string" then
        return ""
    end
    text = text:gsub("[%c|]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return ns:TruncateUTF8(text, maxChars)
end

local function Split(text)
    local parts = {}
    for field in (text .. "|"):gmatch("([^|]*)|") do
        parts[#parts + 1] = field
    end
    return parts
end

local function ClassHex(token)
    local r, g, b = ns:GetClassColor(token, nil, 0.87, 0.89, 0.83)
    return string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

-- Klasse eines Spielers: aus der Gildenliste, sonst die mitgesendete
local function ClassOf(name, fallback)
    local classes = ns.GetGuildClasses and ns:GetGuildClasses()
    local token = type(classes) == "table" and classes[name] or nil
    if type(token) ~= "string" or token == "" then
        token = fallback
    end
    return token
end

-- Name in Klassenfarbe (unbekannte Klasse: Weiß)
local function ColoredName(name, fallbackClass)
    return ClassHex(ClassOf(name, fallbackClass)) .. name .. "|r"
end

-- Anzeigename einer Instanz: Name des Clients (Gebiets-ID), sonst Deutsch im deutschen Client, sonst Englisch
local function InstanceName(d)
    local area = AREA_ID[d.key]
    if area and C_Map and type(C_Map.GetAreaInfo) == "function" then
        local ok, name = pcall(C_Map.GetAreaInfo, area)
        if ok and type(name) == "string" and name ~= "" then
            return name
        end
    end
    if type(GetLocale) == "function" and GetLocale() == "deDE" and DE_NAME[d.key] then
        return DE_NAME[d.key]
    end
    return d.name
end

local function ActivityName(g)
    if g.cat == "custom" then
        return g.title ~= "" and g.title or "Benutzerdefiniert"
    end
    local d = C.DEF[g.cat] and C.DEF[g.cat][g.act]
    return d and InstanceName(d) or g.act
end

local function Send(message)
    if not ns.initialized then
        return
    end
    if ns.Sync and type(ns.Sync.Enqueue) == "function" and type(IsInGuild) == "function" and IsInGuild() then
        ns.Sync:Enqueue(message, "GUILD")
    end
end

-- ---------------------------------------------------------------------------------------------
-- Eigene Suche / Anmeldung senden
-- ---------------------------------------------------------------------------------------------

-- Allein = Eintrag unter "Spieler", ab 2 Spielern in der Gruppe = Eintrag unter "Gruppen"
local function IsAlone()
    return not (type(GetNumGroupMembers) == "function" and GetNumGroupMembers() > 1)
end

local function GroupCount()
    local n = type(GetNumGroupMembers) == "function" and GetNumGroupMembers() or 0
    return math.max(1, n)
end

-- Rollen der Gruppenmitglieder (auch Spieler außerhalb der Gilde, die das Addon nicht haben).
-- Reihenfolge je Mitglied: 1. vom Gruppenleiter/Client zugewiesene Rolle (UnitGroupRolesAssigned, falls vorhanden),
-- 2. die per Addon mitgeteilte Rolle (LFG|R im Gruppenkanal), 3. die Rolle aus der Anmeldung,
-- 4. Klassen mit nur einer möglichen Rolle (Jäger, Schurke, Magier, Hexenmeister: Schaden), sonst Schaden.
local partyRoles = {} -- [Name] = { role, seen } (von anderen Addon-Nutzern in der Gruppe)
C.ASSIGNED = { TANK = "T", HEALER = "H", DAMAGER = "D" }

local function RoleOfUnit(unit, name, isSelf)
    if type(UnitGroupRolesAssigned) == "function" then
        local ok, assigned = pcall(UnitGroupRolesAssigned, unit)
        if ok and C.ASSIGNED[assigned] then
            return C.ASSIGNED[assigned]
        end
    end
    -- In einer Gruppe zählt nur EINE Rolle je Mitglied (Mehrfachauswahl gibt es nur bei Einzelanmeldungen)
    local function Single(s)
        return type(s) == "string" and #s == 1 and s:match("^[THD]$") and s or nil
    end
    if isSelf then
        -- ohne zugewiesene Client-Rolle: die erste gewählte Rolle (Tank vor Heiler vor Schaden)
        local own = MyRoleString():sub(1, 1)
        if own ~= "" then
            return own
        end
    else
        local shared = partyRoles[name]
        local role = shared and Single(shared.role)
        if role then
            return role
        end
        local application = apps[OwnName()] and apps[OwnName()][name]
        role = application and Single(application.role)
        if role then
            return role
        end
    end
    local _, class = UnitClass(unit)
    local allowed = C.CLASS_ROLES[class]
    if allowed then
        local only, count = nil, 0
        for role in pairs(allowed) do
            only, count = role, count + 1
        end
        if count == 1 then
            return only
        end
    end
    -- Es gibt nur Tank, Heiler und Schaden: ohne zugewiesene Rolle zählt Schaden
    return "D"
end

local function MemberRoles()
    local me = OwnName()
    local members = { RoleOfUnit("player", me, true) }
    local n = type(GetNumGroupMembers) == "function" and GetNumGroupMembers() or 0
    local inRaid = type(IsInRaid) == "function" and IsInRaid()
    for i = 1, (inRaid and n or n - 1) do
        local unit = (inRaid and "raid" or "party") .. i
        local name = type(UnitName) == "function" and UnitName(unit) or nil
        name = name and ns:StripRealm(name) or nil
        if name and name ~= me then
            members[#members + 1] = RoleOfUnit(unit, name, false)
        end
    end
    return members
end

local function BuildOwnGroup()
    local s = db and db.search
    if not s or s.solo then
        return nil
    end
    return {
        leader = OwnName(), cat = s.cat, act = s.act or "", title = s.title or "",
        min = s.min or 0, max = s.max or 0, members = MemberRoles(),
        note = s.note or "", seen = Now(),
        need = { T = s.needT or 0, H = s.needH or 0, D = s.needD or 0 },
        startAt = s.startAt or 0,
    }
end

local function BuildOwnPlayer()
    local s = db and db.search
    if not s or not s.solo then
        return nil
    end
    return {
        leader = OwnName(), cat = s.cat, act = s.act or "", title = s.title or "",
        min = s.min or 0, max = s.max or 0, role = MyRoleString(), class = PlayerClass() or "",
        level = PlayerLevel(), note = s.note or "", startAt = s.startAt or 0, seen = Now(),
    }
end

local function SendPlayer()
    local p = BuildOwnPlayer()
    if not p or p.role == "" then
        return
    end
    players[p.leader] = p
    local function Compose(note)
        return table.concat({ C.MSG, "P", p.cat, p.act, Clean(p.title, C.TITLE_CHARS), p.min, p.max, p.role,
            p.class, p.level, Clean(note, C.NOTE_CHARS), p.startAt or 0 }, "|")
    end
    local text = Compose(p.note)
    if #text > 250 then
        text = Compose("")
    end
    Send(text)
end

local function SendGroup()
    if db and db.search and db.search.solo then
        SendPlayer()
        return
    end
    local g = BuildOwnGroup()
    if not g then
        return
    end
    groups[g.leader] = g
    local function Compose(note)
        return table.concat({ C.MSG, "G", g.cat, g.act, Clean(g.title, C.TITLE_CHARS), g.min, g.max,
            table.concat(g.members, ","), Clean(note, C.NOTE_CHARS),
            g.need.T .. "," .. g.need.H .. "," .. g.need.D, g.startAt or 0 }, "|")
    end
    local text = Compose(g.note)
    if #text > 250 then
        text = Compose("")
    end
    Send(text)
end

local function SendApplication(leader)
    local role = MyRoleString()
    if role == "" then
        return
    end
    Send(table.concat({ C.MSG, "A", leader, role, PlayerClass() or "", PlayerLevel() }, "|"))
end

-- ---------------------------------------------------------------------------------------------
-- Benachrichtigung (kleines Fenster)
-- ---------------------------------------------------------------------------------------------

local UpdateMini, RefreshPage
local UpdateChatButtons, MakeFlatButton -- weiter unten definiert

-- Gruppenzusammensetzung hat sich geändert (Mitglieder, zugewiesene Rollen): kurz bündeln, dann Gruppe neu senden und anzeigen
local regroupPending = false
-- Wechselt man zwischen allein und Gruppe, wird alles angepasst:
--   * Tritt man einer Gruppe bei, zieht man seine Anmeldungen zurück und steht nicht mehr unter "Spieler".
--   * Wer mit eigener Suche allein war und jetzt Leiter einer Gruppe ist, steht danach unter "Gruppen" (und umgekehrt).
local wasAlone = true
local function SyncMembership()
    if not db then
        return
    end
    local me = OwnName()
    local alone = IsAlone()
    if wasAlone and not alone then
        for leader in pairs(db.applied) do
            Send(table.concat({ C.MSG, "W", leader }, "|"))
            if apps[leader] then
                apps[leader][me] = nil
            end
        end
        db.applied = {}
        ClearSelection()
    end
    wasAlone = alone
    local s = db.search
    if not s or (s.solo and true or false) == alone then
        return
    end
    local isLeader = false
    if type(UnitIsGroupLeader) == "function" then
        local ok, v = pcall(UnitIsGroupLeader, "player")
        isLeader = ok and v and true or false
    end
    Send(C.MSG .. "|X")
    players[me], groups[me] = nil, nil
    if s.solo and not isLeader then
        -- als Spieler in eine fremde Gruppe aufgenommen: Eintrag beenden
        db.search = nil
        print("|cffa8b394Aeternum|r: Du bist einer Gruppe beigetreten, dein Eintrag wurde entfernt.")
        return
    end
    s.solo = alone or nil
    if not alone then
        groups[me] = BuildOwnGroup()
    end
    SendGroup()
end

local function ScheduleRegroup()
    if regroupPending then
        return
    end
    regroupPending = true
    local function Run()
        regroupPending = false
        SyncMembership()
        if C.CheckCompleteAndStop and C.CheckCompleteAndStop() then
            return
        end
        if db and db.search then
            SendGroup()
        end
        UpdateMini()
        RefreshPage()
    end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(2, Run)
    else
        Run()
    end
end

-- Eigene Rolle(n) den Mitspielern im Gruppenkanal mitteilen (nur Addon-Nutzer empfangen das)
local function SendPartyRoles()
    if not ns.initialized then
        return
    end
    local role = MyRoleString()
    if role == "" or type(IsInGroup) ~= "function" or not IsInGroup() then
        return
    end
    local channel = (type(IsInRaid) == "function" and IsInRaid()) and "RAID" or "PARTY"
    ns.Sync:Enqueue(C.MSG .. "|R|" .. role, channel)
end

local function Relevant(leader)
    return db and (leader == OwnName() and db.search ~= nil or db.applied[leader] == true)
end

local function NotifyChange(leader)
    if Relevant(leader) then
        miniDismissed = false
        UpdateMini()
    end
    RefreshPage()
end

-- ---------------------------------------------------------------------------------------------
-- Nachrichten empfangen
-- ---------------------------------------------------------------------------------------------

local function ToNumber(v, lo, hi, default)
    local n = tonumber(v)
    if not n then
        return default
    end
    n = math.floor(n)
    if n < lo then
        return lo
    elseif n > hi then
        return hi
    end
    return n
end

local function ParseMembers(text)
    local members = {}
    for entry in (tostring(text) .. ","):gmatch("([^,]*),") do
        if entry == "?" then
            members[#members + 1] = "D" -- ältere Versionen senden "?": zählt als Schaden
        elseif entry:match("^[THD]+$") then
            members[#members + 1] = entry
        end
        if #members >= 40 then
            break
        end
    end
    return members
end

local function HandleGroup(parts, sender)
    local cat, act = parts[3], parts[4]
    if cat ~= "dungeon" and cat ~= "raid" and cat ~= "custom" then
        return
    end
    local d = cat ~= "custom" and C.DEF[cat][act] or nil
    if cat ~= "custom" and not d then
        return
    end
    local members = ParseMembers(parts[8])
    if #members == 0 then
        members = { "D" }
    end
    local g = {
        leader = sender, cat = cat, act = cat == "custom" and "" or act,
        title = Clean(parts[5], C.TITLE_CHARS),
        min = ToNumber(parts[6], 0, 70, 0), max = ToNumber(parts[7], 0, 70, 0),
        members = members, note = Clean(parts[9] or "", C.NOTE_CHARS), seen = Now(),
        need = { T = 0, H = 0, D = 0 },
        startAt = ToNumber(parts[11], 0, 4102444800, 0),
    }
    local nt, nh, nd = tostring(parts[10] or ""):match("^(%d+),(%d+),(%d+)$")
    if nt then
        g.need = { T = ToNumber(nt, 0, 40, 0), H = ToNumber(nh, 0, 40, 0), D = ToNumber(nd, 0, 40, 0) }
    end
    if d then
        g.min, g.max = d.min, d.max
    end
    local isNew = groups[sender] == nil
    groups[sender] = g
    if isNew then
        NotifyChange(sender)
    else
        RefreshPage()
        if Relevant(sender) then
            UpdateMini()
        end
    end
end

local function HandlePlayer(parts, sender)
    local cat, act = parts[3], parts[4]
    if cat ~= "dungeon" and cat ~= "raid" and cat ~= "custom" then
        return
    end
    local d = cat ~= "custom" and C.DEF[cat][act] or nil
    if cat ~= "custom" and not d then
        return
    end
    local role, class = parts[8], parts[9]
    if type(role) ~= "string" or not role:match("^[THD]+$") or #role > 3 then
        return
    end
    if type(class) ~= "string" or not class:match("^%u*$") or #class > 12 then
        class = ""
    end
    local p = {
        leader = sender, cat = cat, act = cat == "custom" and "" or act,
        title = Clean(parts[5], C.TITLE_CHARS), min = ToNumber(parts[6], 0, 70, 0), max = ToNumber(parts[7], 0, 70, 0),
        role = role, class = class, level = ToNumber(parts[10], 1, 70, 0),
        note = Clean(parts[11] or "", C.NOTE_CHARS), startAt = ToNumber(parts[12], 0, 4102444800, 0), seen = Now(),
    }
    if d then
        p.min, p.max = d.min, d.max
    end
    players[sender] = p
    RefreshPage()
end

local function HandleRemove(sender)
    players[sender] = nil
    groups[sender] = nil
    apps[sender] = nil
    if db and db.applied[sender] then
        db.applied[sender] = nil
    end
    UpdateMini()
    RefreshPage()
end

local function HandleApply(parts, sender)
    local leader, role, class, level = parts[3], parts[4], parts[5], parts[6]
    if type(leader) ~= "string" or leader == "" or type(role) ~= "string" or not role:match("^[THD]+$") or #role > 3 or leader == sender then
        return
    end
    if type(class) ~= "string" or not class:match("^%u*$") or #class > 12 then
        class = ""
    end
    apps[leader] = apps[leader] or {}
    local isNew = apps[leader][sender] == nil
    apps[leader][sender] = { role = role, class = class, level = ToNumber(level, 1, 70, 0), seen = Now() }
    if isNew then
        NotifyChange(leader)
    else
        RefreshPage()
    end
end

local function HandleWithdraw(parts, sender)
    local leader = parts[3]
    if apps[leader] then
        apps[leader][sender] = nil
    end
    NotifyChange(leader)
end

local function HandleQuery()
    local delay = math.random(2, 8)
    ns.Sync:After(delay, function()
        if db and db.search then
            SendGroup()
        end
        if db then
            for leader in pairs(db.applied) do
                SendApplication(leader)
            end
        end
    end)
end

local function OnMessage(parts, channel, sender)
    if not ns.initialized or not EnsureDB() then
        return
    end
    local kind = parts[2]
    if kind == "R" then
        if (channel == "PARTY" or channel == "RAID") and type(parts[3]) == "string" and parts[3]:match("^[THD]+$") and #parts[3] <= 3 then
            partyRoles[sender] = { role = parts[3], seen = Now() }
            ScheduleRegroup()
        end
        return
    end
    if channel ~= "GUILD" then
        return
    end
    if kind == "G" then
        HandleGroup(parts, sender)
    elseif kind == "P" then
        HandlePlayer(parts, sender)
    elseif kind == "X" then
        HandleRemove(sender)
    elseif kind == "A" then
        HandleApply(parts, sender)
    elseif kind == "W" then
        HandleWithdraw(parts, sender)
    elseif kind == "Q" then
        HandleQuery()
    end
end

if ns.Sync and type(ns.Sync.RegisterHandler) == "function" then
    ns.Sync:RegisterHandler(C.MSG, OnMessage)
end
GF.OnMessage = OnMessage

-- ---------------------------------------------------------------------------------------------
-- Aktionen
-- ---------------------------------------------------------------------------------------------

local function StartSearch(s)
    if not EnsureDB() or db.search then
        return
    end
    s.renewAt = Now() + C.RENEW_INTERVAL
    C.renewPending = false
    C.renewDeadline = 0
    C.renewAnswered = false
    db.search = s
    miniDismissed = false
    SendGroup()
    UpdateMini()
    RefreshPage()
end

local function StopSearch()
    if not EnsureDB() or not db.search then
        return
    end
    C.renewPending = false
    C.renewDeadline = 0
    C.renewAnswered = false
    if type(StaticPopup_Hide) == "function" then
        StaticPopup_Hide("AETERNUM_LFG_RENEW")
    end
    local me = OwnName()
    db.search = nil
    ClearSelection()
    groups[me] = nil
    players[me] = nil
    apps[me] = nil
    Send(C.MSG .. "|X")
    UpdateMini()
    RefreshPage()
end

local function Apply(leader)
    if not EnsureDB() or leader == OwnName() then
        return
    end
    if MyRoleString() == "" then
        print("|cffa8b394Aeternum|r: Bitte oben zuerst mindestens eine Rolle wählen.")
        return
    end
    db.applied[leader] = true
    apps[leader] = apps[leader] or {}
    apps[leader][OwnName()] = { role = MyRoleString(), class = PlayerClass() or "", level = PlayerLevel(), seen = Now() }
    SendApplication(leader)
    miniDismissed = false
    UpdateMini()
    RefreshPage()
end

local function Withdraw(leader)
    if not EnsureDB() then
        return
    end
    db.applied[leader] = nil
    if apps[leader] then
        apps[leader][OwnName()] = nil
    end
    Send(table.concat({ C.MSG, "W", leader }, "|"))
    UpdateMini()
    RefreshPage()
end

-- Anfrage im Gildenchat (nur auf Klick, eigene Gruppe oder Gruppe, bei der man angemeldet ist)
C.CHAT_COOLDOWN = 120 -- Sperre des Chat-Buttons in Sekunden
local chatReadyAt = 0

local function ChatRemaining()
    return math.max(0, chatReadyAt - Now())
end

local Remaining

C.CHAT_ROLE = { T = "Tank", H = "Heiler", D = "DD" }

-- Startzeit als "18.12. 20:00" (leer, wenn keine gesetzt ist)
local function StartText(g)
    if g and (g.startAt or 0) > 0 and type(date) == "function" then
        if date("%d.%m.", g.startAt) == date("%d.%m.", Now()) then
            return date("%H:%M", g.startAt) .. " Uhr"
        end
        return date("%d.%m. %H:%M", g.startAt)
    end
    return ""
end

local function GuildText(leader)
    if leader == OwnName() and db and db.search and db.search.solo then
        local p = players[leader]
        if not p then
            return nil
        end
        local range = p.max > 0 and string.format(" (%d-%d)", p.min, p.max) or ""
        local start = StartText(p)
        return string.format("[Suche] %s (Lv %d) sucht Gruppe: %s%s. %sEinladung per Flüstern oder im Addon.",
            RoleName(p.role), p.level, ActivityName(p), range, start ~= "" and ("Start: " .. start .. ". ") or "")
    end
    local g = groups[leader]
    if not g then
        return nil
    end
    local range = g.max > 0 and string.format(" (%d-%d)", g.min, g.max) or ""
    if leader == OwnName() then
        local rem = Remaining(g)
        local parts = {}
        for _, role in ipairs(ROLE_ORDER) do
            if rem[role] > 0 then
                parts[#parts + 1] = string.format("%s %d", C.CHAT_ROLE[role], rem[role])
            end
        end
        local what = #parts > 0 and table.concat(parts, ", ") or "Mitspieler gesucht"
        local start = StartText(g)
        return string.format("[Suche] %s%s: %s%s. %sAnmeldung im Addon oder flüstern.",
            ActivityName(g), range, what, "",
            start ~= "" and ("Start: " .. start .. ". ") or "")
    end
    local roles = MyRoleString()
    if roles == "" then
        return nil
    end
    return string.format("[Aeternum Gruppensuche] %s (%s, Lv %d) möchte zu %s's Gruppe: %s%s.",
        OwnName(), RoleName(roles), PlayerLevel(), leader, ActivityName(g), range)
end

-- Nur per Klick, mit Sperre
local function PostToGuild(leader)
    if not ns.initialized or type(SendChatMessage) ~= "function"
        or type(IsInGuild) ~= "function" or not IsInGuild()
        or ChatRemaining() > 0 then
        return
    end
    local text = GuildText(leader)
    if not text then
        return
    end
    local ok = pcall(SendChatMessage, text, "GUILD")
    if ok then
        chatReadyAt = Now() + C.CHAT_COOLDOWN
        if db then
            db.chatReadyAt = chatReadyAt
        end
    end
end

local function Invite(name)
    if type(name) ~= "string" or name == "" then
        return
    end
    if C_PartyInfo and type(C_PartyInfo.InviteUnit) == "function" then
        C_PartyInfo.InviteUnit(name)
    elseif type(InviteUnit) == "function" then
        InviteUnit(name)
    end
end

local function Whisper(name)
    if type(ChatFrame_SendTell) == "function" then
        ChatFrame_SendTell(name)
    elseif type(ChatFrame_OpenChat) == "function" then
        ChatFrame_OpenChat("/w " .. name .. " ")
    end
end

-- ---------------------------------------------------------------------------------------------
-- Anzeigetexte
-- ---------------------------------------------------------------------------------------------

-- Dungeongruppen: ein Symbol je Mitglied. Schlachtzüge (und alles über 5 Mitglieder): je Rolle ein Symbol mit Anzahl.
local function MemberIcons(g)
    local out = {}
    if g.cat == "raid" or #g.members > 5 then
        local count = { T = 0, H = 0, D = 0 }
        for _, m in ipairs(g.members) do
            local first = m:sub(1, 1)
            count[first] = (count[first] or 0) + 1
        end
        for _, role in ipairs({ "T", "H", "D" }) do
            if count[role] > 0 then
                out[#out + 1] = RoleIcons(role) .. " " .. count[role]
            end
        end
        return table.concat(out, "  ")
    end
    for _, m in ipairs(g.members) do
        out[#out + 1] = RoleIcons(m)
    end
    return table.concat(out, " ")
end

-- Noch gesuchte Rollen: gesuchte Anzahl minus die Mitglieder (ohne den Leiter) mit bekannter Rolle.
-- Hat ein Mitglied mehrere Rollen, zählt es für die Rolle mit dem größten Rest.
Remaining = function(g)
    local rem = { T = g.need.T, H = g.need.H, D = g.need.D }
    for i = 2, #g.members do
        local best
        for letter in g.members[i]:gmatch("[THD]") do
            if rem[letter] > 0 and (not best or rem[letter] > rem[best]) then
                best = letter
            end
        end
        if best then
            rem[best] = rem[best] - 1
        end
    end
    return rem
end

local function NeedText(g)
    local asked = g.need.T + g.need.H + g.need.D
    if asked == 0 then
        return ""
    end
    local rem = Remaining(g)
    local parts = {}
    for _, r in ipairs(ROLE_ORDER) do
        if rem[r] > 0 then
            parts[#parts + 1] = string.format("%d %s", rem[r], ROLES[r])
        end
    end
    local text = #parts > 0 and table.concat(parts, ", ") or "komplett"
    return "Sucht: " .. text
end

-- Komplett-Prüfung und 15-Minuten-Rückfrage-Dialog für eigene Suchen
C.IsGroupComplete = function(g)
    if not g then
        return false
    end
    local asked = (g.need and ((g.need.T or 0) + (g.need.H or 0) + (g.need.D or 0))) or 0
    if asked > 0 then
        local rem = Remaining(g)
        if rem.T <= 0 and rem.H <= 0 and rem.D <= 0 then
            return true
        end
    end
    local def = (g.cat ~= "custom" and C.DEF[g.cat]) and C.DEF[g.cat][g.act] or nil
    if def and def.size and def.size > 0 and g.members and #g.members >= def.size then
        return true
    end
    return false
end

C.OwnActivityName = function()
    if not db or not db.search then
        return "Unbekannt"
    end
    local entry = db.search.solo and BuildOwnPlayer() or BuildOwnGroup()
    return entry and ActivityName(entry) or "Unbekannt"
end

C.CheckCompleteAndStop = function()
    if not db or not db.search or db.search.solo then
        return false
    end
    local g = BuildOwnGroup()
    if g and C.IsGroupComplete(g) then
        local act = ActivityName(g)
        StopSearch()
        print("|cffa8b394Aeternum|r: Deine Gruppe für " .. act .. " ist komplett – Gruppensuche wurde automatisch beendet.")
        return true
    end
    return false
end

if type(StaticPopupDialogs) == "table" then
    StaticPopupDialogs["AETERNUM_LFG_RENEW"] = {
        text = "Deine Gruppensuche für \"%s\" läuft seit 15 Minuten.\n\nSuchst du noch weiter?",
        button1 = "Ja, weiter suchen",
        button2 = "Nein, beenden",
        OnAccept = function()
            C.renewAnswered = true
            C.renewPending = false
            C.renewDeadline = 0
            if db and db.search then
                db.search.renewAt = Now() + C.RENEW_INTERVAL
                SendGroup()
            end
        end,
        OnCancel = function(_, _, reason)
            if reason == "clicked" then
                C.renewAnswered = true
                C.renewPending = false
                C.renewDeadline = 0
                if db and db.search then
                    StopSearch()
                    print("|cffa8b394Aeternum|r: Gruppensuche wurde beendet.")
                end
            elseif reason == "timeout" then
                if not C.renewAnswered then
                    C.renewPending = false
                    C.renewDeadline = 0
                    if db and db.search then
                        local act = C.OwnActivityName()
                        StopSearch()
                        print(string.format("|cffa8b394Aeternum|r: Keine Antwort auf die Rückfrage – Gruppensuche für %s wurde automatisch beendet.", act))
                    end
                end
            end
        end,
        timeout = C.RENEW_TIMEOUT,
        whileDead = true,
        hideOnEscape = false,
        preferredIndex = 3,
    }
end

-- Ist links ein Dungeon/Schlachtzug gewählt, steht er nicht nochmal in der Liste
local function ActivityShown()
    return category == "custom" or not selected[category]
end

local function GroupLine(g)
    local what, range = "", ""
    if ActivityShown() then
        what = ActivityName(g) .. (g.max > 0 and string.format(" (%d-%d)", g.min, g.max) or "") .. "  "
    end
    local start = StartText(g)
    if start ~= "" then
        range = "|cffffd24dStart " .. start .. "|r  "
    end
    return string.format("%s  %s%s%s|cffdfe3d4%s|r", ColoredName(g.leader), what, range, MemberIcons(g) .. "  ", NeedText(g))
end

local function InMyParty(name)
    if type(UnitInParty) ~= "function" then
        return false
    end
    local ok, inParty = pcall(UnitInParty, name)
    if ok and inParty then
        return true
    end
    ok, inParty = pcall(UnitInRaid or UnitInParty, name)
    return ok and inParty and true or false
end

local function SortedApplicants(leader)
    local list = {}
    for name, a in pairs(apps[leader] or {}) do
        -- wer schon in der eigenen Gruppe ist, muss nicht mehr als Anmeldung erscheinen
        if not (leader == OwnName() and name ~= leader and InMyParty(name)) then
            list[#list + 1] = { name = name, a = a }
        end
    end
    table.sort(list, function(x, y)
        return x.a.seen < y.a.seen or (x.a.seen == y.a.seen and x.name < y.name)
    end)
    return list
end

local function ApplicantLine(entry)
    local a = entry.a
    local lvl = a.level > 0 and (" Lv " .. a.level) or ""
    return string.format("%s  %s|cffdfe3d4%s|r", ColoredName(entry.name, a.class), RoleIcons(a.role), lvl)
end

local function InRange(g)
    if db and db.showAll then
        return true
    end
    if g.cat == "custom" or g.max == 0 then
        return true
    end
    local lvl = PlayerLevel()
    return lvl >= g.min and lvl <= g.max
end

-- ---------------------------------------------------------------------------------------------
-- Kleines Fenster
-- ---------------------------------------------------------------------------------------------

local mini
local miniSections = {}

-- Abschnitte des kleinen Fensters: { leader, header, body, chat }
local function MiniContent()
    local sections = {}
    local me = OwnName()
    local function AddGroup(leader, title, myRole)
        local g = groups[leader]
        if not g then
            return
        end
        local start = StartText(g)
        local header = string.format("|cffffd24d%s|r: %s%s", title, ActivityName(g),
            start ~= "" and (" |cffffd24d(Start " .. start .. ")|r") or "")
        if myRole and myRole ~= "" then
            header = header .. "  " .. RoleIcons(myRole)
        end
        local lines = { MemberIcons(g) .. "  " .. NeedText(g) }
        local list = SortedApplicants(leader)
        if #list == 0 then
            lines[#lines + 1] = "|cff9aa28eNoch keine Anmeldungen|r"
        end
        for _, entry in ipairs(list) do
            lines[#lines + 1] = ApplicantLine(entry)
        end
        sections[#sections + 1] = { leader = leader, header = header, body = table.concat(lines, "\n"), chat = true }
    end
    if db and db.search and db.search.solo then
        local p = players[me]
        if p then
            local start = StartText(p)
            sections[#sections + 1] = {
                leader = me,
                header = string.format("|cffffd24dDu suchst eine Gruppe|r: %s%s  %s", ActivityName(p),
                    start ~= "" and (" |cffffd24d(Start " .. start .. ")|r") or "", RoleIcons(p.role)),
                body = "", chat = true,
            }
        end
    elseif db and db.search then
        AddGroup(me, "Deine Gruppe")
    end
    if db then
        for leader in pairs(db.applied) do
            if groups[leader] then
                local mine = apps[leader] and apps[leader][me]
                AddGroup(leader, "Angemeldet bei " .. ColoredName(leader), mine and mine.role or MyRoleString())
            end
        end
    end
    return sections
end

local function GetMiniSection(i)
    local sec = miniSections[i]
    if sec then
        return sec
    end
    sec = CreateFrame("Frame", nil, mini)
    sec:SetWidth(280)
    sec.header = sec:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    sec.header:SetPoint("TOPLEFT", sec, "TOPLEFT", 0, 0)
    sec.header:SetJustifyH("LEFT")
    sec.body = sec:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    sec.body:SetJustifyH("LEFT")
    sec.body:SetSpacing(2)
    sec.body:SetWidth(280)
    sec.chat = MakeFlatButton(sec, "Gildenpost", 90, 20)
    sec.chat:SetPoint("TOPRIGHT", sec, "TOPRIGHT", 0, 0)
    sec.chat:SetScript("OnClick", function(self)
        if self.arg then
            PostToGuild(self.arg)
            UpdateChatButtons()
        end
    end)
    sec.chat:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Im Gildenchat posten", 1, 0.82, 0)
        GameTooltip:AddLine(string.format("Cooldown: %d Sekunden", C.CHAT_COOLDOWN), 0.64, 0.67, 0.60)
        GameTooltip:Show()
    end)
    sec.chat:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    miniSections[i] = sec
    return sec
end

local function EnsureMini()
    if mini then
        return
    end
    mini = CreateFrame("Frame", "AeternumGroupFinderMini", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    mini:SetSize(320, 80)
    mini:SetFrameStrata("MEDIUM")
    mini:SetClampedToScreen(true)
    mini:SetMovable(true)
    mini:EnableMouse(true)
    mini:RegisterForDrag("LeftButton")
    mini:SetScript("OnDragStart", mini.StartMoving)
    mini:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        if EnsureDB() then
            local p, _, rp, x, y = self:GetPoint()
            db.miniPos = { p, rp, x, y }
        end
    end)
    if type(mini.SetBackdrop) == "function" then
        mini:SetBackdrop({
            bgFile = C.WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        mini:SetBackdropColor(0.09, 0.11, 0.10, 0.92)
        mini:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.95)
    end
    local pos = db and db.miniPos
    if type(pos) == "table" and pos[1] then
        mini:SetPoint(pos[1], UIParent, pos[2] or pos[1], pos[3] or 0, pos[4] or 0)
    else
        mini:SetPoint("TOP", UIParent, "TOP", 0, -180)
    end

    local title = mini:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    title:SetPoint("TOPLEFT", mini, "TOPLEFT", 10, -8)
    title:SetText("Aeternum – Gruppensuche")
    title:SetTextColor(0.72, 0.77, 0.63)

    local close = CreateFrame("Button", nil, mini, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", mini, "TOPRIGHT", 2, 2)
    close:SetScript("OnClick", function()
        miniDismissed = true
        mini:Hide()
    end)

    local open = CreateFrame("Button", nil, mini, "UIPanelButtonTemplate")
    open:SetSize(90, 20)
    open:SetPoint("BOTTOMRIGHT", mini, "BOTTOMRIGHT", -10, 8)
    open:SetText("Öffnen")
    open:SetScript("OnClick", function()
        GF.Open()
    end)
    mini:Hide()
end

local function MainFrameShown()
    local f = _G.AeternumMainFrame
    return f and f:IsShown()
end

UpdateMini = function()
    if not EnsureDB() then
        return
    end
    local sections = MiniContent()
    if #sections == 0 then
        if mini then
            mini:Hide()
        end
        return
    end
    if MainFrameShown() or miniDismissed then
        if mini and MainFrameShown() then
            mini:Hide()
        end
        return
    end
    EnsureMini()
    local y = 28
    for i, s in ipairs(sections) do
        local sec = GetMiniSection(i)
        sec:ClearAllPoints()
        sec:SetPoint("TOPLEFT", mini, "TOPLEFT", 12, -y)
        sec.header:SetWidth(s.chat and 182 or 296)
        sec.header:SetText(s.header)
        sec.chat.arg = s.leader
        sec.chat:SetShown(s.chat and true or false)
        local h1 = math.max(s.chat and 20 or 0, sec.header:GetStringHeight())
        local h = h1
        if s.body ~= "" then
            sec.body:ClearAllPoints()
            sec.body:SetPoint("TOPLEFT", sec, "TOPLEFT", 0, -(h1 + 3))
            sec.body:SetText(s.body)
            sec.body:Show()
            h = h1 + 3 + sec.body:GetStringHeight()
        else
            sec.body:Hide()
        end
        sec:SetSize(296, h)
        sec:Show()
        y = y + h + 10
    end
    for i = #sections + 1, #miniSections do
        miniSections[i]:Hide()
    end
    mini:SetSize(320, math.max(70, y + 24))
    mini:Show()
    UpdateChatButtons()
end

function GF.Open()
    if not MainFrameShown() and ns.UI and type(ns.UI.ToggleMainFrame) == "function" then
        ns.UI:ToggleMainFrame()
    end
    if ns.UI and type(ns.UI.SelectTab) == "function" then
        ns.UI:SelectTab(C.MODULE_ID)
    end
    if mini then
        mini:Hide()
    end
end

-- ---------------------------------------------------------------------------------------------
-- Hauptseite
-- ---------------------------------------------------------------------------------------------

W.actRows, W.grpRows, W.appRows = {}, {}, {}
W.catButtons = {}
W.roleButtons = {}
-- Rechtsklick-Menü der Aktivitätsliste (in Build gesetzt)
C.BOTTOM_BASE_HEIGHT = 134
C.TITLE_ROW_HEIGHT = 44

W.needBoxes = {}
local refreshPending = false

local function MakePanel(parent)
    local panel = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    if type(panel.SetBackdrop) == "function" then
        panel:SetBackdrop({
            bgFile = C.WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 16,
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

MakeFlatButton = function(parent, text, width, height)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(width, height or 24)
    btn:RegisterForClicks("LeftButtonUp")
    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetTexture(C.WHITE)
    btn.bg:SetAllPoints(btn)
    ns:PixelSize(btn.bg) -- Pixel-Snapping aus (verhindert Flackern beim Verschieben)
    local function Line()
        local t = btn:CreateTexture(nil, "BORDER")
        ns:PixelSize(t)
        t:SetTexture(C.WHITE)
        t:SetVertexColor(0.29, 0.33, 0.31, 0.80)
        return t
    end
    local top = Line()
    local px = ns:PixelSize(top)
    top:SetHeight(px)
    top:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    local left = Line()
    left:SetWidth(px)
    left:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    local right = Line()
    right:SetWidth(px)
    right:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)
    btn.bottomBorder = btn:CreateTexture(nil, "BORDER")
    btn.bottomBorder:SetTexture(C.WHITE)
    ns:PixelSize(btn.bottomBorder)
    btn.bottomBorder:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    btn.bottomBorder:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)
    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(C.WHITE)
    hl:SetVertexColor(1, 1, 1, 0.08)
    hl:SetAllPoints(btn)
    btn.label = btn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    btn.label:SetPoint("CENTER", btn, "CENTER", 0, 0)
    btn.label:SetText(text)
    StyleFlat(btn, false)
    return btn
end

local function MakeScroll(panel, top)
    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 6, -(top or 6))
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -26, 6)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(10, 10)
    scroll:SetScrollChild(child)
    scroll:SetScript("OnSizeChanged", function(self, w)
        child:SetWidth(math.max(10, w or 10))
    end)
    return scroll, child
end

-- Eingabefeld ohne Blizzard-Vorlage: Text sicher mittig (für kurze Zahlen/Uhrzeiten)
local function MakeCenterEdit(parent, width, numeric, maxLetters)
    local box = CreateFrame("EditBox", nil, parent)
    box:SetSize(width, 22)
    box:SetAutoFocus(false)
    box:SetMaxLetters(maxLetters or 5)
    box:SetFontObject(AeternumGameFontHighlight)
    box:SetJustifyH("CENTER")
    box:SetTextInsets(0, 0, 0, 0)
    if numeric then
        box:SetNumeric(true)
    end
    local bg = box:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(C.WHITE)
    bg:SetAllPoints(box)
    bg:SetVertexColor(0.05, 0.06, 0.06, 0.85)
    local function Line(a, b, c, d)
        local t = box:CreateTexture(nil, "BORDER")
        ns:PixelSize(t)
        t:SetTexture(C.WHITE)
        t:SetVertexColor(0.29, 0.33, 0.31, 0.80)
        t:SetPoint(a, box, a, 0, 0)
        t:SetPoint(b, box, b, 0, 0)
        return t
    end
    local px = ns:PixelSize(bg)
    Line("TOPLEFT", "TOPRIGHT"):SetHeight(px)
    Line("BOTTOMLEFT", "BOTTOMRIGHT"):SetHeight(px)
    Line("TOPLEFT", "BOTTOMLEFT"):SetWidth(px)
    Line("TOPRIGHT", "BOTTOMRIGHT"):SetWidth(px)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    return box
end

local function MakeEdit(parent, width, numeric, maxLetters)
    local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    box:SetSize(width, 20)
    box:SetAutoFocus(false)
    box:SetMaxLetters(maxLetters or 40)
    if numeric then
        box:SetNumeric(true)
    end
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    return box
end

local function ActivityList()
    local out = {}
    for _, cat in ipairs(C.CATS) do
        if cat.id == category and cat.list then
            for _, e in ipairs(cat.list) do
                local d = C.DEF[category][e[1]]
                if (db and db.showAll) or (PlayerLevel() >= d.min and PlayerLevel() <= d.max) then
                    out[#out + 1] = d
                end
            end
        end
    end
    -- Wie im Client: höchste Stufe oben
    table.sort(out, function(a, b)
        if a.min ~= b.min then
            return a.min > b.min
        end
        if a.max ~= b.max then
            return a.max > b.max
        end
        return InstanceName(a) < InstanceName(b)
    end)
    return out
end

local function GetActRow(i)
    local row = W.actRows[i]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, W.actChild)
    row:SetHeight(26)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.hl = row:CreateTexture(nil, "HIGHLIGHT")
    row.hl:SetTexture(C.WHITE)
    row.hl:SetVertexColor(0.66, 0.70, 0.58, 0.12)
    row.hl:SetAllPoints(row)
    row.sel = row:CreateTexture(nil, "BACKGROUND")
    row.sel:SetTexture(C.WHITE)
    row.sel:SetVertexColor(0.30, 0.34, 0.31, 0.9)
    row.sel:SetAllPoints(row)
    row.range = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    row.range:SetPoint("RIGHT", row, "RIGHT", -10, 0)
    row.range:SetJustifyH("RIGHT")
    row.range:SetTextColor(0.60, 0.64, 0.56)
    row.text = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    row.text:SetPoint("LEFT", row, "LEFT", 6, 0)
    row.text:SetPoint("RIGHT", row.range, "LEFT", -8, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row:SetScript("OnEnter", function(self)
        if (self.groupCount or 0) + (self.regCount or 0) > 0 then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(self.fullName or "", 1, 0.82, 0)
            GameTooltip:AddLine(string.format("%d Gruppen", self.groupCount or 0), 0.85, 0.85, 0.80)
            GameTooltip:AddLine(string.format("%d Spieler", self.regCount or 0), 0.85, 0.85, 0.80)
            GameTooltip:Show()
        end
    end)
    row:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            if W.OpenActMenu then
                W.OpenActMenu()
            end
            return
        end
        selected[category] = (selected[category] == self.key) and nil or self.key
        if EnsureDB() then
            db.selected = { dungeon = selected.dungeon, raid = selected.raid }
        end
        RefreshPage()
    end)
    W.actRows[i] = row
    return row
end

local function GetRow(pool, parent, i)
    local row = pool[i]
    if row then
        return row
    end
    row = CreateFrame("Frame", nil, parent)
    row.text = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    row.text:SetPoint("LEFT", row, "LEFT", 6, 0)
    row.text:SetPoint("RIGHT", row, "RIGHT", -92, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row.toggle = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    row.toggle:SetPoint("RIGHT", row, "RIGHT", -12, 0)
    ns.UI:SetActiveColor(row.toggle)
    row.toggle:Hide()
    row.note = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    row.note:SetJustifyH("LEFT")
    row.note:SetWordWrap(false)
    row.btn = MakeFlatButton(row, "", 82, 18)
    row.btn:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    row.btn:SetScript("OnClick", function(self)
        local action, arg = self.action, self.arg
        if action == "apply" then
            Apply(arg)
        elseif action == "withdraw" then
            Withdraw(arg)
        elseif action == "stop" then
            StopSearch()
        elseif action == "invite" then
            Invite(arg)
        end
    end)
    -- Sprechblase: Spieler anflüstern
    row.whisper = MakeFlatButton(row, "", 26, 20)
    row.whisper:SetPoint("RIGHT", row.btn, "LEFT", -6, 0)
    row.whisper.icon = row.whisper:CreateTexture(nil, "ARTWORK")
    row.whisper.icon:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-Chat-Up")
    row.whisper.icon:SetSize(16, 16)
    row.whisper.icon:SetPoint("CENTER", row.whisper, "CENTER", 0, 0)
    row.whisper:SetScript("OnClick", function(self)
        if self.arg then
            Whisper(self.arg)
        end
    end)
    row.whisper:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Anflüstern", 1, 0.82, 0)
        GameTooltip:Show()
    end)
    row.whisper:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture(C.WHITE)
    row.bg:SetAllPoints(row)
    pool[i] = row
    return row
end

local function SortedGroups()
    local list = {}
    for _, g in pairs(groups) do
        if g.cat == category and InRange(g) and (category == "custom" or not selected[category] or g.act == selected[category]) then
            list[#list + 1] = g
        end
    end
    local me = OwnName()
    table.sort(list, function(a, b)
        if (a.leader == me) ~= (b.leader == me) then
            return a.leader == me
        end
        if a.min ~= b.min then
            return a.min < b.min
        end
        return a.leader < b.leader
    end)
    return list
end

local function SortedPlayers()
    local list = {}
    for _, p in pairs(players) do
        if p.leader ~= OwnName() and InMyParty(p.leader) then
            -- schon in meiner Gruppe
        elseif p.cat == category and InRange(p) and (category == "custom" or not selected[category] or p.act == selected[category]) then
            list[#list + 1] = p
        end
    end
    local me = OwnName()
    table.sort(list, function(a, b)
        if (a.leader == me) ~= (b.leader == me) then
            return a.leader == me
        end
        if a.min ~= b.min then
            return a.min < b.min
        end
        return a.leader < b.leader
    end)
    return list
end

-- Rechtsklick-Menü für Spieler (Nachricht senden, Gruppeneinladung)
local M = {} -- Kontextmenü der Spielerzeilen: frame, catcher, title, name, invite
local function HideMenu()
    if M.menuFrame then
        M.menuFrame:Hide()
        M.menuCatcher:Hide()
    end
end

local function EnsureMenu()
    if M.menuFrame then
        return
    end
    M.menuCatcher = CreateFrame("Button", nil, UIParent)
    M.menuCatcher:SetAllPoints(UIParent)
    M.menuCatcher:SetFrameStrata("FULLSCREEN_DIALOG")
    M.menuCatcher:RegisterForClicks("AnyUp")
    M.menuCatcher:SetScript("OnClick", HideMenu)
    M.menuCatcher:Hide()
    M.menuFrame = CreateFrame("Frame", "AeternumGroupFinderMenu", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    M.menuFrame:SetSize(170, 82)
    M.menuFrame:SetFrameStrata("FULLSCREEN_DIALOG")
    M.menuFrame:SetFrameLevel(M.menuCatcher:GetFrameLevel() + 5)
    M.menuFrame:EnableMouse(true)
    if type(M.menuFrame.SetBackdrop) == "function" then
        M.menuFrame:SetBackdrop({
            bgFile = C.WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        M.menuFrame:SetBackdropColor(0.07, 0.08, 0.08, 0.96)
        M.menuFrame:SetBackdropBorderColor(0.50, 0.54, 0.46, 1)
    end
    M.menuTitle = M.menuFrame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    M.menuTitle:SetPoint("TOPLEFT", M.menuFrame, "TOPLEFT", 12, -10)
    M.menuTitle:SetPoint("RIGHT", M.menuFrame, "RIGHT", -12, 0)
    M.menuTitle:SetJustifyH("LEFT")
    local function Item(text, y, onClick)
        local b = CreateFrame("Button", nil, M.menuFrame)
        b:SetHeight(20)
        b:SetPoint("TOPLEFT", M.menuFrame, "TOPLEFT", 6, y)
        b:SetPoint("TOPRIGHT", M.menuFrame, "TOPRIGHT", -6, y)
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(C.WHITE)
        hl:SetVertexColor(0.66, 0.70, 0.58, 0.22)
        hl:SetAllPoints(b)
        local fs = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
        fs:SetPoint("LEFT", b, "LEFT", 6, 0)
        fs:SetText(text)
        b:SetScript("OnClick", function()
            local name = M.menuName
            HideMenu()
            if name then
                onClick(name)
            end
        end)
        return b
    end
    Item("Nachricht senden", -32, Whisper)
    M.menuInvite = Item("Gruppeneinladung", -54, Invite)
    M.menuFrame:Hide()
end

local function ShowPlayerMenu(name, noInvite)
    if type(name) ~= "string" or name == "" or name == OwnName() then
        return
    end
    EnsureMenu()
    M.menuName = name
    M.menuTitle:SetText(ColoredName(name))
    M.menuInvite:SetShown(not noInvite)
    M.menuFrame:SetHeight(noInvite and 60 or 82)
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    M.menuFrame:ClearAllPoints()
    M.menuFrame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale - 6, y / scale + 6)
    M.menuCatcher:Show()
    M.menuFrame:Show()
end

-- Zeile reagiert auf Rechtsklick (nur für fremde Spieler)
local function EnableRowMenu(row, name, noInvite)
    if name and name ~= OwnName() then
        row:EnableMouse(true)
        row:SetScript("OnMouseUp", function(_, button)
            if button == "RightButton" then
                ShowPlayerMenu(name, noInvite)
            end
        end)
    end
end

local function ResetRow(row)
    row:EnableMouse(false)
    row:SetScript("OnMouseUp", nil)
    row.toggle:Hide()
end

local function SetGroupRow(row, y, g)
    ResetRow(row)
    local hasNote = (g.note or "") ~= ""
    local height = hasNote and 46 or 28
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", W.grpChild, "TOPLEFT", 0, -y)
    row:SetPoint("TOPRIGHT", W.grpChild, "TOPRIGHT", 0, -y)
    row:SetHeight(height)
    row.bg:SetVertexColor(0.16, 0.19, 0.17, 0.9)
    row.text:SetText(GroupLine(g))
    EnableRowMenu(row, g.leader, true) -- Gruppe: nur Nachricht, keine Einladung
    local me = OwnName()
    local own = g.leader == me
    -- Gruppe: nur Flüstern (kein Einladen); eigene Gruppe: nichts
    row.whisper.arg = g.leader
    row.whisper:SetShown(not own)
    row.text:ClearAllPoints()
    if hasNote then
        row.text:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -8)
    else
        row.text:SetPoint("LEFT", row, "LEFT", 6, 0)
    end
    row.text:SetPoint("RIGHT", own and row or row.whisper, own and "RIGHT" or "LEFT", own and -4 or -6, 0)
    row.note:ClearAllPoints()
    if hasNote then
        row.note:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 7)
        row.note:SetPoint("RIGHT", row, "RIGHT", -6, 0)
        row.note:SetText(g.note)
        row.note:Show()
    else
        row.note:Hide()
    end
    row.btn:SetShown(not own)
    if own then
        row.btn.action, row.btn.arg = nil, nil
    elseif db and db.applied[g.leader] then
        row.btn.label:SetText("Abmelden")
        row.btn.action, row.btn.arg = "withdraw", g.leader
    else
        row.btn.label:SetText("Anmelden")
        row.btn.action, row.btn.arg = "apply", g.leader
    end
    row:Show()
    return height
end

local function SetPlayerRow(row, y, p)
    ResetRow(row)
    local hasNote = (p.note or "") ~= ""
    local height = hasNote and 46 or 28
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", W.grpChild, "TOPLEFT", 0, -y)
    row:SetPoint("TOPRIGHT", W.grpChild, "TOPRIGHT", 0, -y)
    row:SetHeight(height)
    row.bg:SetVertexColor(0.16, 0.19, 0.17, 0.9)
    local own = p.leader == OwnName()
    local line = ApplicantLine({ name = p.leader, a = { role = p.role, class = p.class, level = p.level } })
    local start = StartText(p)
    if start ~= "" then
        line = line .. "  |cffffd24dStart " .. start .. "|r"
    end
    if ActivityShown() then
        line = line .. "  " .. ActivityName(p) .. (p.max > 0 and string.format(" (%d-%d)", p.min, p.max) or "")
    end
    row.text:SetText(line)
    EnableRowMenu(row, p.leader)
    row.whisper.arg = p.leader
    row.whisper:SetShown(not own)
    row.text:ClearAllPoints()
    if hasNote then
        row.text:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -8)
    else
        row.text:SetPoint("LEFT", row, "LEFT", 6, 0)
    end
    row.text:SetPoint("RIGHT", own and row or row.whisper, own and "RIGHT" or "LEFT", own and -4 or -6, 0)
    row.note:ClearAllPoints()
    if hasNote then
        row.note:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 7)
        row.note:SetPoint("RIGHT", row, "RIGHT", -6, 0)
        row.note:SetText(p.note)
        row.note:Show()
    else
        row.note:Hide()
    end
    row.btn:SetShown(not own)
    if not own then
        row.btn.label:SetText("Einladen")
        row.btn.action, row.btn.arg = "invite", p.leader
    end
    row:Show()
    return height
end

local function SetApplicantRow(row, y, g, entry)
    ResetRow(row)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", W.appChild, "TOPLEFT", 0, -y)
    row:SetPoint("TOPRIGHT", W.appChild, "TOPRIGHT", 0, -y)
    row:SetHeight(26)
    row.bg:SetVertexColor(0.16, 0.19, 0.17, 0.9)
    row.text:SetText(ApplicantLine(entry) .. "  |cff9aa28e→|r  " .. ColoredName(g.leader) .. (ActivityShown() and ("  " .. ActivityName(g)) or ""))
    EnableRowMenu(row, entry.name)
    row.whisper.arg = entry.name
    row.whisper:Show()
    row.note:Hide()
    row.text:ClearAllPoints()
    row.text:SetPoint("LEFT", row, "LEFT", 6, 0)
    row.text:SetPoint("RIGHT", row.whisper, "LEFT", -6, 0)
    row.btn:Show()
    row.btn.label:SetText("Einladen")
    row.btn.action, row.btn.arg = "invite", entry.name
    row:Show()
end

local function RefreshActivities()
    local list = category == "custom" and {} or ActivityList()
    -- je Aktivität: Anzahl Gruppen und Anzahl Anmeldungen (Einzelspieler + Anmeldungen bei Gruppen)
    local counts, regs = {}, {}
    for _, g in pairs(groups) do
        if g.cat == category then
            counts[g.act] = (counts[g.act] or 0) + 1
            regs[g.act] = (regs[g.act] or 0) + #SortedApplicants(g.leader)
        end
    end
    for _, p in pairs(players) do
        if p.cat == category and not (p.leader ~= OwnName() and InMyParty(p.leader)) then
            regs[p.act] = (regs[p.act] or 0) + 1
        end
    end
    for i, d in ipairs(list) do
        local row = GetActRow(i)
        row.key = d.key
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", W.actChild, "TOPLEFT", 0, -(i - 1) * 26)
        row:SetPoint("TOPRIGHT", W.actChild, "TOPRIGHT", 0, -(i - 1) * 26)
        local n = counts[d.key]
        local range = d.min == d.max and tostring(d.min) or (d.min .. " - " .. d.max)
        local size = category == "raid" and (" · " .. d.size .. " Spieler") or ""
        row.range:SetText(string.format("(%s%s)", range, size))
        local reg = regs[d.key]
        local extra = ""
        if (n or 0) > 0 or (reg or 0) > 0 then
            extra = string.format("  |cff9aa28e(|r|cffffd24dG%d|r |cff9aa28e/|r |cff8fd18fS%d|r|cff9aa28e)|r", n or 0, reg or 0)
        end
        row.text:SetText(InstanceName(d) .. extra)
        row.groupCount, row.regCount, row.fullName = n or 0, reg or 0, InstanceName(d)
        -- Außerhalb des eigenen Levelbereichs (nur sichtbar bei "Alle Levelbereiche"): grau
        local lvl = PlayerLevel()
        local inRange = lvl >= d.min and lvl <= d.max
        if selected[category] == d.key then
            -- gewählt: immer gut lesbar, auch wenn außerhalb des Levelbereichs
            row.text:SetTextColor(1, 1, 1)
            row.range:SetTextColor(0.82, 0.86, 0.78)
        else
            row.text:SetTextColor(inRange and 1 or 0.45, inRange and 1 or 0.45, inRange and 1 or 0.45)
            row.range:SetTextColor(inRange and 0.60 or 0.38, inRange and 0.64 or 0.40, inRange and 0.56 or 0.36)
        end
        row.sel:SetShown(selected[category] == d.key)
        row:Show()
    end
    for i = #list + 1, #W.actRows do
        W.actRows[i]:Hide()
    end
    W.actChild:SetHeight(math.max(10, #list * 26))
    W.hintText:SetShown(category == "custom" or #list == 0)
    if category == "custom" then
        W.hintText:SetText("Benutzerdefiniert: Titel unten eingeben und die Suche starten.")
    elseif #list == 0 then
        W.hintText:SetText("Keine Aktivität in deinem Levelbereich. Aktiviere oben „Alle Level“, um alle anzuzeigen.")
    end
end

local function SetHeadingRow(row, y, text, key)
    ResetRow(row)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", W.grpChild, "TOPLEFT", 0, -y)
    row:SetPoint("TOPRIGHT", W.grpChild, "TOPRIGHT", 0, -y)
    row:SetHeight(24)
    row.bg:SetVertexColor(0.24, 0.27, 0.22, 0.95)
    row.btn:Hide()
    row.whisper:Hide()
    row.note:Hide()
    row.text:ClearAllPoints()
    row.text:SetPoint("LEFT", row, "LEFT", 8, 0)
    row.text:SetPoint("RIGHT", row, "RIGHT", -30, 0)
    row.text:SetText("|cffffd24d" .. text .. "|r")
    -- Auf- und zuklappen (Minus = offen, Plus = zugeklappt), Zustand wird gespeichert
    local collapsed = db and db.collapsed and db.collapsed[key]
    row.toggle:SetText(collapsed and "+" or "-")
    row.toggle:Show()
    row:EnableMouse(true)
    row:SetScript("OnMouseUp", function()
        if EnsureDB() then
            db.collapsed = db.collapsed or {}
            db.collapsed[key] = not db.collapsed[key] or nil
            RefreshPage()
        end
    end)
    row:Show()
end

-- Eine Liste: oben die Gruppen, darunter die einzelnen Anmeldungen bei diesen Gruppen
local function RefreshList()
    local groupList = SortedGroups()
    local applicants = {}
    for _, g in ipairs(groupList) do
        for _, entry in ipairs(SortedApplicants(g.leader)) do
            applicants[#applicants + 1] = { g = g, entry = entry }
        end
    end
    local me = OwnName()
    for i, item in ipairs(applicants) do
        item.order = i
    end
    table.sort(applicants, function(a, b)
        local am, bm = a.entry.name == me, b.entry.name == me
        if am ~= bm then
            return am
        end
        return a.order < b.order
    end)
    local playerList = SortedPlayers()
    local y, n = 0, 0
    local function Next()
        n = n + 1
        return GetRow(W.grpRows, W.grpChild, n)
    end
    local collapsed = db and db.collapsed or {}
    SetHeadingRow(Next(), y, string.format("Gruppen (%d)", #groupList), "groups")
    y = y + 28
    if not collapsed.groups then
        for _, g in ipairs(groupList) do
            y = y + SetGroupRow(Next(), y, g) + 4
        end
    end
    y = y + 10
    SetHeadingRow(Next(), y, string.format("Spieler (%d)", #playerList + #applicants), "players")
    y = y + 28
    if not collapsed.players then
        for _, p in ipairs(playerList) do
            y = y + SetPlayerRow(Next(), y, p) + 4
        end
        for _, item in ipairs(applicants) do
            SetApplicantRow(Next(), y, item.g, item.entry)
            y = y + 30
        end
    end
    for i = n + 1, #W.grpRows do
        W.grpRows[i]:Hide()
    end
    W.grpChild:SetHeight(math.max(10, y))
end

-- Was fehlt noch, bevor die Suche gestartet werden kann? (nil = alles da)
local function StartBlockReason()
    local missing = {}
    if category == "custom" then
        if Clean(W.titleBox:GetText() or "", C.TITLE_CHARS) == "" then
            missing[#missing + 1] = "Titel eingeben"
        end
    elseif not (selected[category] and C.DEF[category][selected[category]]) then
        missing[#missing + 1] = (category == "raid" and "Schlachtzug" or "Dungeon") .. " links auswählen"
    end
    if IsAlone() and MyRoleString() == "" then
        missing[#missing + 1] = "oben mindestens eine Rolle wählen"
    end
    return #missing > 0 and missing or nil
end

local function RefreshControls()
    for _, cat in ipairs(C.CATS) do
        if cat.id == category then
            W.catButtons.main.label:SetText(cat.label)
            W.catButtons.main.label:SetTextColor(1, 0.82, 0) -- gleiche Farbe wie die aktive Auswahl im Menü
        end
    end
    for _, r in ipairs(ROLE_ORDER) do
        local allowed = (C.CLASS_ROLES[PlayerClass()] or {})[r]
        local on = allowed and MyRoles()[r]
        local b = W.roleButtons[r]
        -- Kein Rahmen: ausgewählt = farbig, nicht ausgewählt = farblos, nicht wählbar = farblos und abgedunkelt
        b.check:SetChecked(allowed and on and true or false)
        if allowed then
            b.check:Enable()
        else
            b.check:Disable()
        end
        -- Alle Icons farbig (Auswahl zeigt das Kästchen); nicht wählbare Rollen nur blasser
        b.icon:SetDesaturated(false)
        b.icon:SetVertexColor(1, 1, 1)
        b.icon:SetAlpha(allowed and 1 or 0.45)
    end
    local searching = db and db.search ~= nil
    if searching then
        local sa = db.search.startAt or 0
        W.startTime:SetText(sa > 0 and date("%H:%M", sa) or "")
        W.needBoxes.T.SetValue(W.needBoxes.T, db.search.needT or 0)
        W.needBoxes.H.SetValue(W.needBoxes.H, db.search.needH or 0)
        W.needBoxes.D.SetValue(W.needBoxes.D, db.search.needD or 0)
    end
    -- Notiz und Titel sind während der Suche gesperrt (zeigen den Stand der laufenden Suche)
    for _, e in ipairs({ W.noteBox, W.titleBox }) do
        local value = searching and ((e == W.noteBox) and db.search.note or db.search.title) or nil
        if value and e:GetText() ~= value then
            e:SetText(value)
        end
        if e.SetEnabled then
            e:SetEnabled(not searching)
        end
        if searching then
            e:ClearFocus()
        end
        e:SetAlpha(searching and 0.6 or 1)
    end
    if W.startTime.SetEnabled then
        W.startTime:SetEnabled(not searching)
    end
    W.startTime:SetAlpha(searching and 0.6 or 1)
    for _, box in pairs(W.needBoxes) do
        box.locked = searching and true or false
        box:SetAlpha(searching and 0.6 or 1)
    end
    W.startBtn.label:SetText(searching and "Suche beenden" or "Suche starten")
    -- Hervorgehoben: Umriss-Button, Start goldgerahmt, Beenden gedämpft rot
    local er, eg, eb = 1, 0.82, 0.30
    local br, bgc, bb = 0.19, 0.17, 0.09
    local tr, tg, tb = 1, 0.88, 0.50
    if searching then
        er, eg, eb = 0.80, 0.38, 0.30
        br, bgc, bb = 0.22, 0.11, 0.10
        tr, tg, tb = 1, 0.82, 0.76
    end
    W.startBtn.bg:SetVertexColor(br, bgc, bb, 1)
    W.startBtn.bottomBorder:SetVertexColor(er, eg, eb, 0)
    W.startBtn.label:SetTextColor(tr, tg, tb)
    for _, e in ipairs(W.startBtn.edges) do
        e:SetVertexColor(er, eg, eb, 1)
    end
    -- Start erst aktiv, wenn alles Nötige gewählt ist (Beenden ist immer möglich)
    local missing = (not searching) and StartBlockReason() or nil
    W.startBtn.missing = missing
    if missing then
        W.startBtn:Disable()
        W.startBtn:SetAlpha(0.45)
    else
        W.startBtn:Enable()
        W.startBtn:SetAlpha(1)
    end
    local custom = category == "custom"
    if W.showAllCheck then
        W.showAllCheck:SetChecked(db and db.showAll and true or false)
        if custom then
            W.showAllCheck:Disable()
            W.showAllCheck:SetAlpha(0.45)
        else
            W.showAllCheck:Enable()
            W.showAllCheck:SetAlpha(1)
        end
    end
    if W.showAllLabel then
        W.showAllLabel:SetAlpha(custom and 0.45 or 1)
    end
    W.titleBox:SetShown(custom)
    W.titleBox.hint:SetShown(custom)
    if W.optFrame and W.bottomPanel then
        local off = custom and C.TITLE_ROW_HEIGHT or 0
        W.optFrame:ClearAllPoints()
        W.optFrame:SetPoint("TOPLEFT", W.bottomPanel, "TOPLEFT", 0, -off)
        W.optFrame:SetPoint("TOPRIGHT", W.bottomPanel, "TOPRIGHT", 0, -off)
        W.bottomPanel:SetHeight(C.BOTTOM_BASE_HEIGHT + off)
    end
    W.titleBox.caption:SetShown(category == "custom")
    UpdateChatButtons()
end

UpdateChatButtons = function()
    local left = ChatRemaining()
    local function Style(b, idleText)
        if left > 0 then
            b.label:SetText(string.format("%d s", left))
            b:Disable()
            b.label:SetTextColor(0.45, 0.47, 0.43)
        else
            b.label:SetText(idleText or "Gildenpost")
            b:Enable()
            b.label:SetTextColor(0.64, 0.67, 0.60)
        end
    end
    for _, sec in ipairs(miniSections) do
        if sec:IsShown() and sec.chat:IsShown() then
            Style(sec.chat)
        end
    end
    -- Großer Button unten neben "Suche starten": nur mit laufender Suche
    if W.chatBtn then
        Style(W.chatBtn)
        if not (db and db.search) then
            W.chatBtn:Disable()
            W.chatBtn.label:SetText("Gildenpost")
            W.chatBtn.label:SetTextColor(0.45, 0.47, 0.43)
        end
    end
end

RefreshPage = function()
    if ns.GroupFinderWindow and type(ns.GroupFinderWindow.QueueRefresh) == "function" then
        ns.GroupFinderWindow:QueueRefresh()
    end
    if not W.rootFrame or not W.rootFrame:IsVisible() or refreshPending or not EnsureDB() then
        return
    end
    refreshPending = true
    local function Run()
        refreshPending = false
        if not W.rootFrame:IsVisible() then
            return
        end
        RefreshControls()
        RefreshActivities()
        RefreshList()
        UpdateChatButtons()
    end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(0.1, Run)
    else
        Run()
    end
end

local function ReadNumber(box, lo, hi, default)
    return ToNumber(box:GetText(), lo, hi, default)
end

local function OnStartClick()
    if not EnsureDB() then
        return
    end
    if db.search then
        StopSearch()
        return
    end
    local s = { cat = category }
    if category == "custom" then
        local title = Clean(W.titleBox:GetText(), C.TITLE_CHARS)
        if title == "" then
            print("|cffa8b394Aeternum|r: Bitte zuerst einen Titel eingeben.")
            return
        end
        s.title, s.act, s.min, s.max = title, "", 0, 0
    else
        local key = selected[category]
        local d = key and C.DEF[category][key]
        if not d then
            print("|cffa8b394Aeternum|r: Bitte zuerst links einen Eintrag auswählen.")
            return
        end
        s.act, s.title, s.min, s.max = d.key, "", d.min, d.max
    end
    s.note = Clean(W.noteBox:GetText(), C.NOTE_CHARS)
    -- Startzeit (optional): Uhrzeit HH:MM, gilt heute bzw. morgen, falls sie schon vorbei ist
    local tText = W.startTime:GetText() or ""
    s.startAt = 0
    if tText:match("%S") then
        local hh, mi = tText:match("^%s*(%d%d?)[:%.](%d%d)%s*$")
        hh, mi = tonumber(hh), tonumber(mi)
        if not hh or hh > 23 or mi > 59 then
            print("|cffa8b394Aeternum|r: Startzeit bitte als Uhrzeit eingeben, z. B. 20:00.")
            return
        end
        local now = Now()
        local cur = date("*t", now)
        local t = time({ year = cur.year, month = cur.month, day = cur.day, hour = hh, min = mi })
        if t < now - 3600 then
            t = t + 86400
        end
        s.startAt = t
    end
    s.needT, s.needH, s.needD = W.needBoxes.T.value, W.needBoxes.H.value, W.needBoxes.D.value
    if IsAlone() then
        s.needT, s.needH, s.needD = 0, 0, 0
        if MyRoleString() == "" then
            print("|cffa8b394Aeternum|r: Bitte oben zuerst mindestens eine Rolle wählen.")
            return
        end
        s.solo = true
    end
    StartSearch(s)
end

local function Build(parent)
    W.rootFrame = parent
    EnsureDB()
    -- Gespeicherte Auswahl (Kategorie, Dungeon, Schlachtzug) wiederherstellen
    if db then
        if db.category == "dungeon" or db.category == "raid" or db.category == "custom" then
            category = db.category
        end
        if type(db.selected) == "table" then
            for _, cat in ipairs({ "dungeon", "raid" }) do
                local key = db.selected[cat]
                if type(key) == "string" and C.DEF[cat][key] then
                    selected[cat] = key
                end
            end
        end
    end

    -- Kategorie: ein großer Button rechts neben der Rollenauswahl, öffnet ein Auswahlmenü
    local catMain = MakeFlatButton(parent, "", 180, 36)
    catMain:SetPoint("TOPLEFT", parent, "TOPLEFT", 196, -2)
    catMain.label:SetFontObject(AeternumGameFontNormalLarge)
    catMain.label:ClearAllPoints()
    catMain.label:SetPoint("CENTER", catMain, "CENTER", -8, 0)
    catMain.arrow = catMain:CreateTexture(nil, "OVERLAY")
    catMain.arrow:SetTexture("Interface\\Buttons\\Arrow-Down-Up")
    catMain.arrow:SetSize(16, 16)
    catMain.arrow:SetPoint("RIGHT", catMain, "RIGHT", -8, 0)
    ns:PixelSize(catMain.arrow)
    W.catButtons.main = catMain

    local catCatcher = CreateFrame("Button", nil, UIParent)
    catCatcher:SetAllPoints(UIParent)
    catCatcher:SetFrameStrata("FULLSCREEN_DIALOG")
    catCatcher:RegisterForClicks("AnyUp")
    catCatcher:Hide()
    local catMenu = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    catMenu:SetFrameStrata("FULLSCREEN_DIALOG")
    catMenu:SetFrameLevel(catCatcher:GetFrameLevel() + 5)
    catMenu:EnableMouse(true)
    catMenu:SetSize(180, 12 + #C.CATS * 28)
    if type(catMenu.SetBackdrop) == "function" then
        catMenu:SetBackdrop({
            bgFile = C.WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        catMenu:SetBackdropColor(0.07, 0.08, 0.08, 0.96)
        catMenu:SetBackdropBorderColor(0.50, 0.54, 0.46, 1)
    end
    catMenu:Hide()
    local function CloseCatMenu()
        catMenu:Hide()
        catCatcher:Hide()
    end
    catCatcher:SetScript("OnClick", CloseCatMenu)
    catMenu.items = {}
    for n, cat in ipairs(C.CATS) do
        local b = CreateFrame("Button", nil, catMenu)
        b:SetHeight(26)
        b:SetPoint("TOPLEFT", catMenu, "TOPLEFT", 6, -6 - (n - 1) * 28)
        b:SetPoint("TOPRIGHT", catMenu, "TOPRIGHT", -6, -6 - (n - 1) * 28)
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(C.WHITE)
        hl:SetVertexColor(0.66, 0.70, 0.58, 0.22)
        hl:SetAllPoints(b)
        b.fs = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        b.fs:SetPoint("LEFT", b, "LEFT", 8, 0)
        b.fs:SetText(cat.label)
        b:SetScript("OnClick", function()
            CloseCatMenu()
            category = cat.id
            if EnsureDB() then
                db.category = category
            end
            RefreshPage()
        end)
        catMenu.items[cat.id] = b
    end
    catMain:SetScript("OnClick", function()
        if catMenu:IsShown() then
            CloseCatMenu()
            return
        end
        for id, b in pairs(catMenu.items) do
            if id == category then
                b.fs:SetTextColor(1, 0.82, 0)
            else
                b.fs:SetTextColor(0.93, 0.94, 0.89)
            end
        end
        catMenu:ClearAllPoints()
        catMenu:SetPoint("TOPLEFT", catMain, "BOTTOMLEFT", 0, -2)
        catCatcher:Show()
        catMenu:Show()
    end)

    -- Rechtsklick-Menü der Aktivitätsliste: "Alle Levelbereiche" an/aus
    local function ToggleShowAll()
        if not EnsureDB() then
            return
        end
        db.showAll = not db.showAll
        if not db.showAll then
            local lvl = PlayerLevel()
            -- Eintrag außerhalb des eigenen Levelbereichs: laufende Suche beenden, Auswahl entfernen
            local s = db.search
            if s and s.cat ~= "custom" and (s.max or 0) > 0 and (lvl < s.min or lvl > s.max) then
                StopSearch()
            end
            for _, cat in ipairs({ "dungeon", "raid" }) do
                local d = selected[cat] and C.DEF[cat][selected[cat]]
                if d and (lvl < d.min or lvl > d.max) then
                    selected[cat] = nil
                end
            end
            db.selected = { dungeon = selected.dungeon, raid = selected.raid }
        end
        RefreshPage()
    end
    local actCatcher = CreateFrame("Button", nil, UIParent)
    actCatcher:SetAllPoints(UIParent)
    actCatcher:SetFrameStrata("FULLSCREEN_DIALOG")
    actCatcher:RegisterForClicks("AnyUp")
    actCatcher:Hide()
    local actMenu = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    actMenu:SetFrameStrata("FULLSCREEN_DIALOG")
    actMenu:SetFrameLevel(actCatcher:GetFrameLevel() + 5)
    actMenu:EnableMouse(true)
    actMenu:SetSize(210, 34)
    if type(actMenu.SetBackdrop) == "function" then
        actMenu:SetBackdrop({
            bgFile = C.WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        actMenu:SetBackdropColor(0.07, 0.08, 0.08, 0.96)
        actMenu:SetBackdropBorderColor(0.50, 0.54, 0.46, 1)
    end
    actMenu:Hide()
    local function CloseActMenu()
        actMenu:Hide()
        actCatcher:Hide()
    end
    actCatcher:SetScript("OnClick", CloseActMenu)
    local item = CreateFrame("Button", nil, actMenu)
    item:SetHeight(22)
    item:SetPoint("TOPLEFT", actMenu, "TOPLEFT", 6, -6)
    item:SetPoint("TOPRIGHT", actMenu, "TOPRIGHT", -6, -6)
    local ihl = item:CreateTexture(nil, "HIGHLIGHT")
    ihl:SetTexture(C.WHITE)
    ihl:SetVertexColor(0.66, 0.70, 0.58, 0.22)
    ihl:SetAllPoints(item)
    item.check = item:CreateTexture(nil, "OVERLAY")
    item.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    item.check:SetSize(22, 22)
    item.check:SetPoint("LEFT", item, "LEFT", 0, 0)
    item.fs = item:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    item.fs:SetPoint("LEFT", item, "LEFT", 24, 0)
    item.fs:SetText("Alle Levelbereiche anzeigen")
    item:SetScript("OnClick", function()
        CloseActMenu()
        ToggleShowAll()
    end)
    W.OpenActMenu = function()
        item.check:SetShown(db and db.showAll and true or false)
        local x, y = GetCursorPosition()
        local scale = UIParent:GetEffectiveScale()
        actMenu:ClearAllPoints()
        actMenu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale - 6, y / scale + 6)
        actCatcher:Show()
        actMenu:Show()
    end

    -- Eigene Rolle (oben, wie im Dungeonbrowser des Clients)
    local prev
    for i = 1, #ROLE_ORDER do
        local r = ROLE_ORDER[i]
        local btn = CreateFrame("Button", nil, parent)
        btn:SetSize(36, 36)
        if prev then
            btn:SetPoint("LEFT", prev, "RIGHT", 26, 0)
        else
            btn:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, -2) -- linksbündig mit der Liste darunter
        end
        btn.icon = btn:CreateTexture(nil, "ARTWORK")
        ns:PixelSize(btn.icon)
        btn.icon:SetAllPoints(btn)
        SetBigRoleTexture(btn.icon, r)
        local function Toggle()
            if not (C.CLASS_ROLES[PlayerClass()] or {})[r] or not EnsureDB() then
                return
            end
            local set = {}
            for k, v in pairs(MyRoles()) do
                set[k] = v
            end
            set[r] = not set[r] or nil
            SaveRoles(set)
            for leader in pairs(db.applied) do
                local mine = apps[leader] and apps[leader][OwnName()]
                if mine then
                    mine.role = MyRoleString()
                end
                SendApplication(leader)
            end
            SendPartyRoles()
            if db.search then
                SendGroup()
            end
            RefreshPage()
        end
        btn:SetScript("OnClick", Toggle)
        -- Kästchen unten links wie im Dungeonbrowser des Clients
        btn.check = CreateFrame("CheckButton", nil, btn, "UICheckButtonTemplate")
        btn.check:SetSize(20, 20)
        btn.check:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", -6, -10)
        btn.check:SetScript("OnClick", function(self)
            self:SetChecked(not self:GetChecked()) -- Zustand setzt RefreshPage anhand der gespeicherten Rollen
            Toggle()
        end)
        btn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(ROLES[r], 1, 0.82, 0)
            if (C.CLASS_ROLES[PlayerClass()] or {})[r] then
                GameTooltip:AddLine("Klick: Rolle an-/abwählen (Mehrfachauswahl möglich)", 0.64, 0.67, 0.60, true)
            else
                GameTooltip:AddLine("Für deine Klasse nicht verfügbar.", 0.80, 0.40, 0.40, true)
            end
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
        W.roleButtons[r] = btn
        prev = btn
    end

    local body = CreateFrame("Frame", nil, parent)
    body:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    body:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

    -- Unten: eigene Suche
    local bottom = MakePanel(body)
    W.bottomPanel = bottom
    bottom:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
    bottom:SetHeight(C.BOTTOM_BASE_HEIGHT)

    -- Links: Aktivitäten
    local left = MakePanel(body)
    -- Links: Rollenauswahl darüber, Aktivitätsliste darunter; rechts startet die Liste Gruppen/Spieler schon weiter oben
    left:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -52)
    left:SetPoint("BOTTOMLEFT", bottom, "TOPLEFT", 0, 6)
    left:SetWidth(380)

    W.showAllCheck = CreateFrame("CheckButton", "AeternumGroupFinderShowAllCheck", left, "UICheckButtonTemplate")
    W.showAllCheck:SetSize(22, 22)
    W.showAllCheck:SetPoint("TOPLEFT", left, "TOPLEFT", 8, -5)
    W.showAllCheck:SetHitRectInsets(0, -80, 0, 0)
    W.showAllCheck:SetChecked(db and db.showAll and true or false)
    W.showAllCheck:SetScript("OnClick", ToggleShowAll)
    W.showAllCheck:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Alle Levelbereiche", 1, 0.82, 0)
        GameTooltip:AddLine("Zeigt auch Instanzen außerhalb deines eigenen Levelbereichs (ausgegraut).", 0.64, 0.67, 0.60, true)
        GameTooltip:Show()
    end)
    W.showAllCheck:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    W.showAllLabel = left:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    W.showAllLabel:SetPoint("LEFT", W.showAllCheck, "RIGHT", 2, 0)
    W.showAllLabel:SetText("Alle Level")
    W.showAllLabel:SetTextColor(0.87, 0.89, 0.83)

    local actBarLine = left:CreateTexture(nil, "BORDER")
    actBarLine:SetTexture(C.WHITE)
    actBarLine:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    actBarLine:SetHeight(ns:PixelSize(actBarLine))
    actBarLine:SetPoint("TOPLEFT", left, "TOPLEFT", 6, -30)
    actBarLine:SetPoint("TOPRIGHT", left, "TOPRIGHT", -6, -30)

    W.actScroll, W.actChild = MakeScroll(left, 34)
    -- Rechtsklick auch auf leerer Fläche der Liste
    for _, f in ipairs({ left, W.actScroll, W.actChild }) do
        f:EnableMouse(true)
        f:SetScript("OnMouseUp", function(_, button)
            if button == "RightButton" then
                W.OpenActMenu()
            end
        end)
    end
    W.hintText = left:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    W.hintText:SetPoint("TOPLEFT", left, "TOPLEFT", 12, -40)
    W.hintText:SetWidth(340)
    W.hintText:SetJustifyH("LEFT")

    -- Rechts: Gruppen mit Anmeldungen
    local right = MakePanel(body)
    right:SetPoint("TOPLEFT", body, "TOPLEFT", 388, 0)
    right:SetPoint("BOTTOMRIGHT", bottom, "TOPRIGHT", 0, 6)
    W.grpScroll, W.grpChild = MakeScroll(right)
    W.appScroll, W.appChild = nil, W.grpChild

    -- Formular: eine Beschriftungsspalte links, Werte in einer Spalte daneben, feste Zeilen
    local LABEL_X, VALUE_X = 16, 96
    local ROW0, ROW1, ROWS, ROW2 = -14, -44, -76, -108
    -- Alles Optionale hängt an diesem Anker; bei "Benutzerdefiniert" rutscht es unter die Titel-Zeile
    local opt = CreateFrame("Frame", nil, bottom)
    opt:SetPoint("TOPLEFT", bottom, "TOPLEFT", 0, 0)
    opt:SetPoint("TOPRIGHT", bottom, "TOPRIGHT", 0, 0)
    opt:SetHeight(1)
    W.optFrame = opt
    local function RowLabel(text, y)
        local fs = bottom:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        fs:SetPoint("LEFT", opt, "TOPLEFT", LABEL_X, y)
        fs:SetText(text)
        fs:SetTextColor(0.72, 0.77, 0.63)
        return fs
    end

    -- Überschrift für den ganzen Bereich
    local optHead = bottom:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    optHead:SetPoint("LEFT", opt, "TOPLEFT", LABEL_X, ROW0)
    optHead:SetText("Optional")
    optHead:SetTextColor(0.72, 0.77, 0.63)
    local optLine = bottom:CreateTexture(nil, "BORDER")
    ns:PixelSize(optLine)
    optLine:SetTexture(C.WHITE)
    optLine:SetVertexColor(0.29, 0.33, 0.31, 0.80)
    optLine:SetHeight(1)
    optLine:SetPoint("LEFT", optHead, "RIGHT", 10, 0)
    optLine:SetPoint("RIGHT", opt, "TOPRIGHT", -16, ROW0)

    -- Zeile 1: Notiz
    RowLabel("Notiz", ROW1)
    W.noteBox = MakeEdit(bottom, 290, false, C.NOTE_CHARS)
    W.noteBox:SetPoint("LEFT", opt, "TOPLEFT", VALUE_X + 6, ROW1)

    -- Zeile 2: Startzeit
    RowLabel("Start", ROWS)
    W.startTime = MakeCenterEdit(bottom, 46, false, 5)
    W.startTime:SetPoint("LEFT", opt, "TOPLEFT", VALUE_X + 2, ROWS)
    W.startTime:SetJustifyH("CENTER")
    W.startTime:SetTextInsets(0, 0, 0, 0)
    local startUnit = bottom:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    startUnit:SetPoint("LEFT", W.startTime, "RIGHT", 8, 0)
    startUnit:SetText("Uhr")
    local function StartTip(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Startzeit", 1, 0.82, 0)
        GameTooltip:AddLine("Uhrzeit als HH:MM, z. B. 20:00.", 0.64, 0.67, 0.60, true)
        GameTooltip:AddLine("Gilt heute, bzw. morgen, falls die Uhrzeit schon vorbei ist.", 0.64, 0.67, 0.60, true)
        GameTooltip:Show()
    end
    W.startTime:SetScript("OnEnter", StartTip)
    W.startTime:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    -- Zeile 2: Gesucht (Linksklick +1, Rechtsklick -1) und Titel für Benutzerdefiniert
    RowLabel("Gesucht", ROW2)
    local nextX = VALUE_X
    for _, role in ipairs(ROLE_ORDER) do
        local holder = CreateFrame("Frame", nil, bottom)
        holder:SetSize(24, 24)
        holder:SetPoint("LEFT", opt, "TOPLEFT", nextX, ROW2)
        local icon = holder:CreateTexture(nil, "ARTWORK")
        ns:PixelSize(icon)
        icon:SetAllPoints(holder)
        SetRoleTexture(icon, role)
        holder:EnableMouse(true)
        holder:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(ROLES[role], 1, 0.82, 0)
            GameTooltip:AddLine("Wie viele dieser Rolle du noch suchst.", 0.64, 0.67, 0.60, true)
            GameTooltip:Show()
        end)
        holder:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
        local box = MakeFlatButton(bottom, "0", 44, 26)
        box:SetPoint("LEFT", holder, "RIGHT", 6, 0)
        box:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        box.value = 0
        box.SetValue = function(self, v)
            self.value = math.max(0, math.min(40, math.floor(tonumber(v) or 0)))
            self.label:SetText(tostring(self.value))
        end
        box:SetScript("OnClick", function(self, mouseButton)
            if self.locked then
                return
            end
            self:SetValue(self.value + (mouseButton == "RightButton" and -1 or 1))
        end)
        box:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(ROLES[role], 1, 0.82, 0)
            GameTooltip:AddLine("Linksklick: +1, Rechtsklick: -1", 0.64, 0.67, 0.60)
            GameTooltip:Show()
        end)
        box:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
        W.needBoxes[role] = box
        nextX = nextX + 24 + 6 + 44 + 24
    end

    -- Titel (nur bei "Benutzerdefiniert", Pflichtangabe): eigene Zeile über dem Optionalen
    W.titleBox = MakeEdit(bottom, 290, false, C.TITLE_CHARS)
    W.titleBox:SetPoint("LEFT", bottom, "TOPLEFT", VALUE_X + 6, -22)
    W.titleBox.caption = bottom:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    W.titleBox.caption:SetPoint("LEFT", bottom, "TOPLEFT", LABEL_X, -22)
    W.titleBox.caption:SetText("Titel")
    ns.UI:SetActiveColor(W.titleBox.caption)
    W.titleBox.hint = bottom:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    W.titleBox.hint:SetPoint("LEFT", W.titleBox, "RIGHT", 10, 0)
    W.titleBox.hint:SetText("Pflichtangabe")

    -- Rechts: Start-Button mittig neben den Zeilen 1 und 2
    W.startBtn = MakeFlatButton(bottom, "Suche starten", 160, 34)
    W.startBtn:SetPoint("RIGHT", opt, "TOPRIGHT", -16, -64)
    W.startBtn:SetScript("OnClick", OnStartClick)
    W.startBtn:SetScript("OnEnter", function(self)
        if self.missing then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Noch nötig:", 1, 0.82, 0)
            for _, text in ipairs(self.missing) do
                GameTooltip:AddLine("- " .. text, 0.85, 0.85, 0.80)
            end
            GameTooltip:Show()
        end
    end)
    W.startBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    W.titleBox:HookScript("OnTextChanged", function()
        RefreshControls()
    end)
    W.startBtn.label:SetFontObject(AeternumGameFontNormalLarge)
    W.startBtn.edges = {}
    for _, e in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true },
        { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
        local t = W.startBtn:CreateTexture(nil, "OVERLAY")
        ns:PixelSize(t)
        t:SetTexture(C.WHITE)
        t:SetPoint(e[1], W.startBtn, e[1], 0, 0)
        t:SetPoint(e[2], W.startBtn, e[2], 0, 0)
        if e[3] then
            t:SetHeight(2)
        else
            t:SetWidth(2)
        end
        W.startBtn.edges[#W.startBtn.edges + 1] = t
    end

    -- Gildenchat-Post (manuell, mit Sperre) links neben "Suche starten"
    W.chatBtn = MakeFlatButton(bottom, "Gildenpost", 120, 28)
    W.chatBtn:SetPoint("RIGHT", W.startBtn, "LEFT", -10, 0)
    W.chatBtn.label:SetFontObject(AeternumGameFontNormal)
    W.chatBtn:SetScript("OnClick", function()
        if db and db.search then
            PostToGuild(OwnName())
            UpdateChatButtons()
        end
    end)
    W.chatBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Suche im Gildenchat posten", 1, 0.82, 0)
        GameTooltip:AddLine(string.format("Cooldown: %d Sekunden", C.CHAT_COOLDOWN), 0.64, 0.67, 0.60)
        if not (db and db.search) then
            GameTooltip:AddLine("Nur mit laufender Suche.", 0.80, 0.40, 0.40)
        end
        GameTooltip:Show()
    end)
    W.chatBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    local info = bottom:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    info:SetPoint("BOTTOMRIGHT", bottom, "BOTTOMRIGHT", -16, 10)
    info:SetText("Nur Gildenmitglieder sehen die Suche.")

    if type(ns.RegisterUIReset) == "function" then
        ns:RegisterUIReset(function()
            if EnsureDB() then
                db.miniPos = nil
                db.showAll = nil
                db.category = nil
                db.selected = nil
            end
            category = "dungeon"
            ClearSelection()
            if mini then
                mini:ClearAllPoints()
                mini:SetPoint("TOP", UIParent, "TOP", 0, -180)
            end
            RefreshPage()
        end)
    end
end

local lastQuery = 0
local function OnShow()
    if EnsureDB() then
        miniDismissed = false
        if mini then
            mini:Hide()
        end
        local t = Now()
        if t - lastQuery > 120 then
            lastQuery = t
            Send(C.MSG .. "|Q")
        end
    end
    if W.actScroll and W.actChild then
        local w = W.actScroll:GetWidth()
        if w and w > 10 then
            W.actChild:SetWidth(w)
        end
    end
    if W.grpScroll and W.grpChild then
        local w = W.grpScroll:GetWidth()
        if w and w > 10 then
            W.grpChild:SetWidth(w)
        end
    end
    RefreshPage()
end

ns:RegisterModule({
    id = C.MODULE_ID,
    title = "Gruppensuche",
    order = 15,
    icon = "Interface\\Icons\\INV_Misc_GroupLooking",
    Build = Build,
    OnShow = OnShow,
})

-- ---------------------------------------------------------------------------------------------
-- Hintergrund: Lebenszeichen, Aufräumen, kleines Fenster
-- ---------------------------------------------------------------------------------------------

local tick = 0
local lastChatRemaining = 0
local lastMainShown = false

local function Cleanup()
    local now = Now()
    local changed = false
    local online, hasRoster = {}, false
    if type(GetNumGuildMembers) == "function" and type(GetGuildRosterInfo) == "function" then
        local okN, total = pcall(GetNumGuildMembers)
        total = (okN and tonumber(total)) or 0
        for i = 1, total do
            local okR, name, _, _, _, _, _, _, _, isOnline = pcall(GetGuildRosterInfo, i)
            if okR and type(name) == "string" and name ~= "" then
                hasRoster = true
                online[ns:StripRealm(name)] = isOnline and true or false
            end
        end
    end
    for leader, g in pairs(groups) do
        if leader ~= OwnName() and ((hasRoster and not online[leader] and now - g.seen > 75) or now - g.seen > C.STALE_AFTER) then
            groups[leader] = nil
            apps[leader] = nil
            if db and db.applied[leader] then
                db.applied[leader] = nil
            end
            changed = true
        end
    end
    for name, p in pairs(players) do
        if name ~= OwnName() and ((hasRoster and not online[name] and now - p.seen > 75) or now - p.seen > C.STALE_AFTER) then
            players[name] = nil
            changed = true
        end
    end
    for leader, list in pairs(apps) do
        for name, a in pairs(list) do
            if name ~= OwnName() and ((hasRoster and not online[name] and now - a.seen > 75) or now - a.seen > C.STALE_AFTER) then
                list[name] = nil
                changed = true
            end
        end
    end
    return changed
end

local loggedIn, sinceLogin = false, 0

-- Gespeicherte Suche wiederherstellen und Gruppen/Anmeldungen neu abfragen
local function RestoreAfterLogin()
    chatReadyAt = tonumber(db.chatReadyAt) or 0
    if db.search then
        if db.search.solo then
            players[OwnName()] = BuildOwnPlayer()
        else
            groups[OwnName()] = BuildOwnGroup()
        end
        miniDismissed = false
    end
    UpdateMini()
    RefreshPage()
end

local function QueryAfterLogin()
    Send(C.MSG .. "|Q")
    if db.search then
        SendGroup()
    end
    for leader in pairs(db.applied) do
        SendApplication(leader)
    end
end

local function OnTick()
    if not ns.initialized then
        return
    end
    tick = tick + 1
    if not EnsureDB() then
        return
    end
    db.lastSeen = Now() -- letztes Lebenszeichen für die Offline-Ablaufregel beim nächsten Login
    if db.search then
        local now = Now()
        if not db.search.renewAt then
            db.search.renewAt = now + C.RENEW_INTERVAL
        end
        if C.renewPending then
            if now >= (C.renewDeadline or 0) then
                if type(StaticPopup_Hide) == "function" then
                    StaticPopup_Hide("AETERNUM_LFG_RENEW")
                end
                C.renewPending = false
                C.renewDeadline = 0
                if not C.renewAnswered and db.search then
                    local act = C.OwnActivityName()
                    StopSearch()
                    print(string.format("|cffa8b394Aeternum|r: Keine Antwort auf die Rückfrage – Gruppensuche für %s wurde automatisch beendet.", act))
                end
            end
        elseif now >= db.search.renewAt then
            C.renewPending = true
            C.renewAnswered = false
            C.renewDeadline = now + C.RENEW_TIMEOUT
            local act = C.OwnActivityName()
            local shown = (type(StaticPopup_Show) == "function") and StaticPopup_Show("AETERNUM_LFG_RENEW", act) or nil
            if not shown then
                C.renewPending = false
                C.renewDeadline = 0
                StopSearch()
                print(string.format("|cffa8b394Aeternum|r: Gruppensuche für %s ist nach 15 Minuten abgelaufen.", act))
            end
        end
    end
    local changed = false
    if tick % 30 == 0 then
        changed = Cleanup()
    end
    if tick % C.HEARTBEAT == 0 then
        if db.search and not C.renewPending then
            SendGroup()
        end
        for leader in pairs(db.applied) do
            SendApplication(leader)
            local mine = apps[leader] and apps[leader][OwnName()]
            if mine then
                mine.seen = Now()
            end
        end
    end
    local mainShown = MainFrameShown() and true or false
    if changed or mainShown ~= lastMainShown then
        lastMainShown = mainShown
        UpdateMini()
    end
    if changed then
        refreshPending = false
        RefreshPage()
    end
    local rem = ChatRemaining()
    if rem > 0 or lastChatRemaining > 0 then
        lastChatRemaining = rem
        if (W.rootFrame and W.rootFrame:IsVisible()) or (mini and mini:IsShown()) then
            UpdateChatButtons()
        end
    end
end

-- ---------------------------------------------------------------------------------------------
-- Öffentliche Daten- und Aktions-Bridge für das optionale Ingame-Fenster
-- ---------------------------------------------------------------------------------------------

function GF.GetLiveEntries(levelOnly)
    EnsureDB()
    local me = OwnName()
    local lvl = PlayerLevel()
    local list = {}
    for _, g in pairs(groups) do
        local inRange = (g.cat == "custom" or g.max == 0 or (lvl >= g.min and lvl <= g.max))
        if not levelOnly or inRange then
            list[#list + 1] = {
                kind = "group",
                leader = g.leader,
                leaderColored = ColoredName(g.leader),
                cat = g.cat,
                act = g.act,
                activity = ActivityName(g),
                min = g.min,
                max = g.max,
                memberCount = #g.members,
                memberIcons = MemberIcons(g),
                needText = NeedText(g),
                note = g.note or "",
                startText = StartText(g),
                applicants = #SortedApplicants(g.leader),
                own = (g.leader == me),
                applied = (db and db.applied and db.applied[g.leader]) and true or false,
                inRange = inRange,
            }
        end
    end
    for _, p in pairs(players) do
        if p.leader == me or not InMyParty(p.leader) then
            local inRange = (p.cat == "custom" or p.max == 0 or (lvl >= p.min and lvl <= p.max))
            if not levelOnly or inRange then
                list[#list + 1] = {
                    kind = "player",
                    leader = p.leader,
                    leaderColored = ColoredName(p.leader, p.class),
                    cat = p.cat,
                    act = p.act,
                    activity = ActivityName(p),
                    min = p.min,
                    max = p.max,
                    level = p.level or 0,
                    role = p.role or "",
                    roleIcons = RoleIcons(p.role),
                    note = p.note or "",
                    startText = StartText(p),
                    own = (p.leader == me),
                    applied = false,
                    inRange = inRange,
                }
            end
        end
    end
    table.sort(list, function(a, b)
        if a.kind ~= b.kind then
            return a.kind == "group"
        end
        if a.own ~= b.own then
            return a.own
        end
        if a.inRange ~= b.inRange then
            return a.inRange
        end
        local amin = (a.min and a.min > 0) and a.min or 999
        local bmin = (b.min and b.min > 0) and b.min or 999
        if amin ~= bmin then
            return amin < bmin
        end
        if a.activity ~= b.activity then
            return a.activity < b.activity
        end
        return a.leader < b.leader
    end)
    return list
end

function GF.WhisperPlayer(name)
    Whisper(name)
end

function GF.InvitePlayer(name)
    Invite(name)
end

function GF.RequestLiveSync()
    if not ns.initialized then
        return
    end
    local now = Now()
    if GF._lastWinQuery and (now - GF._lastWinQuery) < 15 then
        return
    end
    GF._lastWinQuery = now
    Send(C.MSG .. "|Q")
end

function GF:Init()
    if self.initialized then
        return
    end
    self.initialized = true

    local eventFrame = CreateFrame("Frame")
    eventFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
    -- Rollenzuweisung durch den Gruppenleiter (Ereignis existiert nicht in jedem Client)
    pcall(eventFrame.RegisterEvent, eventFrame, "PLAYER_ROLES_ASSIGNED")
    eventFrame:SetScript("OnEvent", function(_, event)
        if not ns.initialized then
            return
        end
        if event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ROLES_ASSIGNED" then
            if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
                C_Timer.After(1.5, SendPartyRoles)
            end
            ScheduleRegroup()
        end
    end)

    if type(C_Timer) == "table" and type(C_Timer.NewTicker) == "function" then
        C_Timer.NewTicker(1, OnTick)
    end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(3, function()
            -- Gespeicherte Suche nach dem Login wieder anzeigen (ohne Auto-Post)
            if not ns.initialized or not EnsureDB() then
                return
            end
            chatReadyAt = tonumber(db.chatReadyAt) or 0
            if db.search then
                local now = Now()
                local offlineSecs = (db.lastSeen and db.lastSeen > 0) and (now - db.lastSeen) or 0
                if offlineSecs > C.OFFLINE_LIMIT or (db.search.renewAt and now >= db.search.renewAt) then
                    db.search = nil
                    Send(C.MSG .. "|X")
                    print("|cffa8b394Aeternum|r: Deine vorherige Gruppensuche ist abgelaufen und wurde entfernt.")
                elseif not db.search.solo and C.CheckCompleteAndStop() then
                    -- bereits komplett: durch CheckCompleteAndStop beendet
                else
                    db.search.autoPost = nil
                    db.search.autoMinutes = nil
                    db.search.nextPost = nil
                    if not db.search.renewAt then
                        db.search.renewAt = now + C.RENEW_INTERVAL
                    end
                    if db.search.solo then
                        players[OwnName()] = BuildOwnPlayer()
                    else
                        groups[OwnName()] = BuildOwnGroup()
                    end
                    miniDismissed = false
                    UpdateMini()
                    RefreshPage()
                end
            end
        end)
        C_Timer.After(25, function()
            if not ns.initialized or not EnsureDB() then
                return
            end
            Send(C.MSG .. "|Q")
            if db.search then
                SendGroup()
            end
            for leader in pairs(db.applied) do
                SendApplication(leader)
            end
        end)
    end
end
