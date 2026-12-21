local _, ns = ...

-- Kleines Fenster: online Gildenmitglieder in meinem Gebiet (laut Gildenliste) mit Rolle, Name und Level.
-- Linksklick flüstert, Rechtsklick lädt ein. Aufruf über das Menü des Minimap-Buttons (Rechtsklick).
-- Solange das Fenster zu ist, läuft nichts: Ereignisse werden nur beim Öffnen registriert, es gibt keinen Takt.

ns.ZoneMembers = ns.ZoneMembers or {}
local ZM = ns.ZoneMembers

local FRAME_NAME = "AeternumZoneFrame"
local WIDTH, ROW_H, MAX_ROWS = 270, 22, 20 -- MAX_ROWS: Zeilen, die es höchstens gibt (Obergrenze der Einstellung)
local DEFAULT_ROWS, MIN_ROWS = 15, 5
local FONT = "Fonts\\ARIALN.TTF"
local ROLE_TEXTURE = "Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES"
local ROLE_PIXELS = { T = { 0, 19, 22, 41 }, H = { 20, 39, 1, 20 }, D = { 20, 39, 22, 41 } }
local ROLE_WORD = { Tank = "T", Heiler = "H", DD = "D" }
local ICON = 16
local HEADER_H = 20
local ROLE_RANK = { Tank = 1, Heiler = 2, DD = 3 }

-- Eigener Status (wird an die Gilde gesendet): 0 = keiner. 5 = unsichtbar: andere Addon-Nutzer blenden mich in ihrer Liste aus.
local STATUS = {
    { id = 0, label = "Kein Status", tex = "Interface\\FriendsFrame\\StatusIcon-Online" },
    { id = 1, label = "Hilfe", tex = "Interface\\GossipFrame\\ActiveQuestIcon", tint = { 1, 0.15, 0.15 } },
    { id = 2, label = "Suche Questpartner", tex = "Interface\\GossipFrame\\AvailableQuestIcon" },
    { id = 3, label = "Suche Dungeonpartner", tex = "Interface\\Icons\\Spell_Holy_MindVision", crop = true },
    { id = 4, label = "Bitte nicht stören", tex = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_7" },
    { id = 5, label = "Unsichtbar", tex = "Interface\\Icons\\Ability_Stealth", crop = true },
}

-- Symbole des Spiele-Clients; Item-Symbole haben einen Rand, der abgeschnitten wird
local function SetStatusTexture(tex, info)
    tex:SetTexture(info.tex)
    if info.crop then
        tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    else
        tex:SetTexCoord(0, 1, 0, 1)
    end
    -- Einfärben (rotes Fragezeichen für "Hilfe"): das gelbe Original ergibt mit Rot ein leuchtendes Rot
    if info.tint then
        tex:SetVertexColor(info.tint[1], info.tint[2], info.tint[3])
    else
        tex:SetVertexColor(1, 1, 1)
    end
end
local HIDDEN = 5
local DND = 4 -- "Bitte nicht stören": Flüstern und Einladen aus der Liste gesperrt
local MSG = "ZS"
local QUERY_GAP = 120
local statuses = {} -- Status der anderen: Name -> 1..5
local lastQuery = 0
local statusBtn, statusMenu, menuCatcher
local colHeader, colBtns, UpdateHeader

local frame, rows, emptyText, titleText
local list = {}
local offset = 0
local scrollBar
local settingBar = false
local queued = false
local autoHiding = false
local collapseBtn
local ctl

-- Beschreibung für Einstellungen und Fensterlogo
function ZM:ShowInfo(owner, anchor)
    if not GameTooltip then
        return
    end
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    local function Head(text)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(text, 0.72, 0.77, 0.63)
    end
    local function Text(text)
        GameTooltip:AddLine(text, 0.88, 0.88, 0.90, true)
    end
    GameTooltip:AddLine("Gildies der Zone", 1, 0.82, 0)
    Text("Alle online Gildenmitglieder in deiner Zone mit Rolle, Name, Status und Level.")
    Head("In der Liste")
    Text("- Linksklick flüstert, Rechtsklick lädt ein")
    Text("- Spalten lassen sich sortieren")
    Text("- Twinks zeigen ihren Main im Tooltip")
    Head("Status")
    Text("Mit dem Status-Knopf im Kopf zeigst du, ob du Hilfe, Quest- oder Dungeonpartner suchst oder nicht gestört werden willst. Du kannst dich auch ausblenden. Das sehen nur Gildenmitglieder mit diesem Addon.")
    Head("Einblenden")
    Text("Das Fenster lässt sich jederzeit per Rechtsklick auf den Minimap-Button einblenden.")
    Text("In Instanzen wird es ausgeblendet und danach wieder eingeblendet.")
    GameTooltip:Show()
end

function ZM:HideInfo()
    if GameTooltip then
        GameTooltip:Hide()
    end
end

local function Msg(text)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ccffAeternum:|r " .. tostring(text))
    end
end

local function OwnZones()
    local a = type(GetRealZoneText) == "function" and GetRealZoneText() or nil
    local b = type(GetZoneText) == "function" and GetZoneText() or nil
    return a, b
end

local function OwnStatus()
    local v = type(AeternumDB) == "table" and tonumber(AeternumDB.zoneStatus) or 0
    if v < 0 or v > 5 then
        v = 0
    end
    return v
end

-- Twink -> Main aus der Mitgliederliste (dieselbe Zuordnung wie im Reiter Mitglieder); nur neu berechnet, wenn sich die Liste ändert
local mainOf, mainSource = {}, nil
local function MainMap()
    if type(ns.GetMemberItems) ~= "function" then
        return mainOf
    end
    local items = ns:GetMemberItems()
    if items ~= mainSource then
        mainSource = items
        wipe(mainOf)
        for _, item in ipairs(items or {}) do
            for _, name in ipairs(item.otherTwinks or {}) do
                mainOf[name] = item.main
            end
        end
    end
    return mainOf
end

-- Sortierung: Spalte anklicken = aufwärts, nochmal = abwärts, nochmal = zurück zum Standard (Name aufwärts)
local function GetSort()
    local sv = type(AeternumDB) == "table" and AeternumDB.zoneSort
    if type(sv) == "table" and sv[1] and (sv[2] == 1 or sv[2] == -1) then
        return sv[1], sv[2]
    end
    return nil, nil
end

local function SortValue(e, key)
    if key == "name" then
        return ns:LowerUTF8(e.name)
    elseif key == "role" then
        local first = type(e.role) == "string" and e.role:match("[^/]+") or nil
        return first and ROLE_RANK[first] or nil
    elseif key == "status" then
        return e.status
    elseif key == "level" then
        return e.level
    end
    return nil
end

local function SortList()
    local key, dir = GetSort()
    table.sort(list, function(a, b)
        if key then
            local va, vb = SortValue(a, key), SortValue(b, key)
            if va ~= vb then
                if va == nil then
                    return false -- leere Werte immer ans Ende
                elseif vb == nil then
                    return true
                end
                if dir == 1 then
                    return va < vb
                end
                return va > vb
            end
        end
        return ns:LowerUTF8(a.name) < ns:LowerUTF8(b.name)
    end)
end

-- Online-Mitglieder mit derselben Zone wie ich, ohne mich selbst
local function Collect()
    wipe(list)
    if type(GetNumGuildMembers) ~= "function" or type(GetGuildRosterInfo) ~= "function" then
        return
    end
    local z1, z2 = OwnZones()
    if (z1 == nil or z1 == "") and (z2 == nil or z2 == "") then
        return
    end
    local own = ns:GetOwnName()
    local ownUnit = type(UnitName) == "function" and UnitName("player") or nil
    local roles = ns:GetGuildRoles() or {}
    local mains = MainMap()
    for i = 1, GetNumGuildMembers() or 0 do
        local fullName, _, _, level, _, zone, _, _, online, _, classToken = GetGuildRosterInfo(i)
        if not online and type(fullName) == "string" then
            statuses[ns:StripRealm(fullName)] = nil -- Status gilt nur online; beim Einloggen wird er neu gesendet
        end
        if online and type(fullName) == "string" and type(zone) == "string" and zone ~= ""
            and (zone == z1 or zone == z2) then
            local name = ns:StripRealm(fullName)
            if name ~= "" then
                -- ich selbst stehe nicht in der Liste
                if name ~= own and name ~= ownUnit and statuses[name] ~= HIDDEN then
                    list[#list + 1] = { name = name, level = level, class = classToken, role = roles[name],
                        status = statuses[name], main = mains[name] }
                end
            end
        end
    end
    SortList()
end

-- Rollen-Symbole als Texturen, senkrecht mittig in der Zeile (Text-Einschübe säßen auf der Schriftlinie)
local function SetRoleIcons(row, role)
    local n = 0
    if type(role) == "string" then
        for word in role:gmatch("[^/]+") do
            local key = ROLE_WORD[word]
            if key and n < 3 then
                n = n + 1
                local p = ROLE_PIXELS[key]
                local t = row.icons[n]
                t:SetTexCoord(p[1] / 64, p[2] / 64, p[3] / 64, p[4] / 64)
                t:Show()
            end
        end
    end
    for i = n + 1, 3 do
        row.icons[i]:Hide()
    end
end

-- Rollen-Symbole als Text (nur für den Tooltip)
local function RoleText(role, size)
    if type(role) ~= "string" then
        return ""
    end
    local out = {}
    for word in role:gmatch("[^/]+") do
        local key = ROLE_WORD[word]
        if key and #out < 3 then
            local p = ROLE_PIXELS[key]
            out[#out + 1] = string.format("|T%s:%d:%d:0:0:64:64:%d:%d:%d:%d|t", ROLE_TEXTURE, size, size,
                p[1], p[2], p[3], p[4])
        end
    end
    return table.concat(out, "")
end

-- Zeile für den Main im Tooltip: Rolle, Name in Klassenfarbe, Level
local function MainLine(main)
    local class = (ns:GetGuildClasses() or {})[main]
    local level = (ns:GetGuildLevels() or {})[main]
    local role = (ns:GetGuildRoles() or {})[main]
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    local name = main
    if c then
        name = string.format("|cff%02x%02x%02x%s|r", math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5),
            math.floor(c.b * 255 + 0.5), main)
    end
    local icons = RoleText(role, 14)
    return (icons ~= "" and (icons .. " ") or "") .. name, level and tostring(level) or nil
end

local function Whisper(entry)
    if type(ChatFrame_SendTell) == "function" then
        ChatFrame_SendTell(entry.name)
    end
end

local function Invite(entry)
    if C_PartyInfo and type(C_PartyInfo.InviteUnit) == "function" then
        C_PartyInfo.InviteUnit(entry.name)
    elseif type(InviteUnit) == "function" then
        InviteUnit(entry.name)
    end
end

-- schlanke, nicht fette Schrift; bleibt über die Schriftgröße in den Einstellungen skalierbar
local function Style(fs, size)
    fs:SetFont(FONT, size, "")
    ns:SetScaledFont(fs, size, "")
end

-- Wie viele Spieler ohne Scrollen sichtbar sind (Einstellungen, 5 bis 20, Standard 15)
local function VisibleRows()
    local v = type(AeternumDB) == "table" and tonumber(AeternumDB.zoneRows) or DEFAULT_ROWS
    v = math.floor(v + 0.5)
    return math.max(MIN_ROWS, math.min(MAX_ROWS, v))
end

local function Collapsed()
    return type(AeternumDB) == "table" and AeternumDB.zoneListCollapsed == true
end

local function StatusInfo(id)
    return STATUS[(id or 0) + 1] or STATUS[1]
end

local function UpdateStatusButton()
    if statusBtn then
        SetStatusTexture(statusBtn.tex, StatusInfo(OwnStatus()))
    end
end

local function SendStatus()
    if not ns.initialized then
        return
    end
    if ns.Sync and type(ns.Sync.Enqueue) == "function" and type(IsInGuild) == "function" and IsInGuild() then
        ns.Sync:Enqueue(MSG .. "|S|" .. OwnStatus(), "GUILD")
    end
end

local function SendQuery()
    if not ns.initialized then
        return
    end
    local now = type(GetTime) == "function" and GetTime() or 0
    if now - lastQuery < QUERY_GAP then
        return
    end
    lastQuery = now
    if ns.Sync and type(ns.Sync.Enqueue) == "function" and type(IsInGuild) == "function" and IsInGuild() then
        ns.Sync:Enqueue(MSG .. "|Q", "GUILD")
    end
end

-- Nachrichten anderer Addon-Nutzer: Status setzen, Anfrage beantworten (nur wer einen Status hat)
local function OnMessage(parts, channel, sender)
    if not ns.initialized then
        return
    end
    if channel ~= "GUILD" or type(sender) ~= "string" or sender == "" then
        return
    end
    if parts[2] == "S" then
        local code = tostring(parts[3] or "")
        if code:match("^[0-5]$") then
            local v = tonumber(code)
            statuses[sender] = v > 0 and v or nil
            if frame and frame:IsShown() then
                ZM.Queue()
            end
        end
    elseif parts[2] == "Q" then
        if OwnStatus() > 0 and ns.Sync and type(ns.Sync.After) == "function" then
            ns.Sync:After(math.random(1, 6), SendStatus)
        end
    end
end

if ns.Sync and type(ns.Sync.RegisterHandler) == "function" then
    ns.Sync:RegisterHandler(MSG, OnMessage)
end

-- Fenster fest an der oberen linken Ecke verankern, damit der Kopf beim Ändern der Höhe stehen bleibt
local function PinTopLeft()
    local l, t = frame:GetLeft(), frame:GetTop()
    if l and t then
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l, t)
    end
end

local function Render()
    if not frame then
        return
    end
    PinTopLeft()
    UpdateStatusButton()
    local folded = Collapsed()
    collapseBtn.draw(collapseBtn, folded and "down" or "up")
    if folded then
        for i = 1, MAX_ROWS do
            rows[i].entry = nil
            rows[i]:Hide()
        end
        emptyText:Hide()
        if scrollBar then
            scrollBar:Hide()
        end
        if colHeader then
            colHeader:Hide()
        end
        titleText:SetText("Gildies der Zone (" .. #list .. ")")
        frame:SetHeight(42)
        return
    end
    if colHeader then
        colHeader:Show()
    end
    local total = #list
    local visible = VisibleRows()
    local maxOffset = math.max(0, total - visible)
    if offset > maxOffset then
        offset = maxOffset
    end
    -- Scrollleiste nur, wenn mehr Einträge da sind als Zeilen
    if scrollBar then
        if maxOffset > 0 and not folded then
            settingBar = true
            scrollBar:SetMinMaxValues(0, maxOffset)
            scrollBar:SetValue(offset)
            settingBar = false
            scrollBar:Show()
        else
            scrollBar:Hide()
        end
    end
    local maxIcons = 0
    for _, e in ipairs(list) do
        local n = 0
        if type(e.role) == "string" then
            for word in e.role:gmatch("[^/]+") do
                if ROLE_WORD[word] then
                    n = n + 1
                end
            end
        end
        maxIcons = math.max(maxIcons, math.min(n, 3))
    end
    local roleW = math.max(40, maxIcons * (ICON + 1))
    local nameX = 6 + roleW + 4
    UpdateHeader(nameX, roleW)
    for i = 1, MAX_ROWS do
        local row = rows[i]
        local e = i <= visible and list[offset + i] or nil
        row.name:ClearAllPoints()
        row.name:SetPoint("LEFT", row, "LEFT", nameX, 0)
        row.name:SetPoint("RIGHT", row, "RIGHT", -52, 0)
        if e then
            row.entry = e
            SetRoleIcons(row, e.role)
            local c = e.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[e.class]
            if c then
                row.name:SetTextColor(c.r, c.g, c.b)
            else
                row.name:SetTextColor(0.88, 0.88, 0.90)
            end
            row.name:SetText(e.name)
            if e.status and e.status > 0 then
                SetStatusTexture(row.status, StatusInfo(e.status))
                row.status:Show()
            else
                row.status:Hide()
            end
            row.level:SetText(e.level and tostring(e.level) or "")
            row:Show()
        else
            row.entry = nil
            row:Hide()
        end
    end
    titleText:SetText("Gildies der Zone (" .. total .. ")")
    if total == 0 then
        emptyText:SetText("Keine Gildenmitglieder in deiner Zone.")
        emptyText:Show()
    else
        emptyText:Hide()
    end
    frame:SetHeight(44 + HEADER_H + math.max(1, math.min(total, visible)) * ROW_H + 10)
end

local function Refresh()
    queued = false
    if frame and frame:IsShown() then
        Collect()
        Render()
    end
end

local function Queue()
    if queued then
        return
    end
    queued = true
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(0.5, Refresh)
    else
        Refresh()
    end
end

ZM.Queue = Queue

local function CloseStatusMenu()
    if statusMenu then
        statusMenu:Hide()
    end
    if menuCatcher then
        menuCatcher:Hide()
    end
end

local function SetOwnStatus(id)
    if type(AeternumDB) ~= "table" then
        return
    end
    if id > 0 then
        AeternumDB.zoneStatus = id
    else
        AeternumDB.zoneStatus = nil
    end
    SendStatus()
    Refresh() -- aktualisiert Knopf und Liste (Unsichtbar: ich verschwinde aus meiner eigenen Liste)
end

local function ToggleStatusMenu()
    if statusMenu and statusMenu:IsShown() then
        CloseStatusMenu()
        return
    end
    if not statusMenu then
        local tpl = BackdropTemplateMixin and "BackdropTemplate" or nil
        statusMenu = CreateFrame("Frame", nil, UIParent, tpl)
        statusMenu:SetFrameStrata("FULLSCREEN_DIALOG")
        statusMenu:SetClampedToScreen(true)
        statusMenu:SetSize(190, 8 + #STATUS * 24)
        if statusMenu.SetBackdrop then
            statusMenu:SetBackdrop({
                bgFile = "Interface\\Buttons\\WHITE8x8",
                edgeFile = "Interface\\Buttons\\WHITE8x8",
                edgeSize = 1,
            })
            statusMenu:SetBackdropColor(0.07, 0.07, 0.08, 0.98)
            statusMenu:SetBackdropBorderColor(0.24, 0.24, 0.27, 1)
        end
        statusMenu.items = {}
        for i, st in ipairs(STATUS) do
            local b = CreateFrame("Button", nil, statusMenu)
            b:SetSize(182, 24)
            b:SetPoint("TOPLEFT", statusMenu, "TOPLEFT", 4, -4 - (i - 1) * 24)
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(b)
            hl:SetColorTexture(1, 1, 1, 0.08)
            local ic = b:CreateTexture(nil, "ARTWORK")
            ic:SetSize(ICON, ICON)
            ic:SetPoint("LEFT", b, "LEFT", 6, 0)
            SetStatusTexture(ic, st)
            b.text = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            b.text:SetPoint("LEFT", ic, "RIGHT", 8, 0)
            b.text:SetText(st.label)
            b:SetScript("OnClick", function()
                CloseStatusMenu()
                SetOwnStatus(st.id)
            end)
            statusMenu.items[i] = b
        end
        menuCatcher = CreateFrame("Button", nil, UIParent)
        menuCatcher:SetAllPoints(UIParent)
        menuCatcher:SetFrameStrata("FULLSCREEN")
        menuCatcher:RegisterForClicks("AnyUp")
        menuCatcher:SetScript("OnClick", CloseStatusMenu)
        menuCatcher:Hide()
        statusMenu:Hide()
    end
    -- aktuellen Status hervorheben
    local cur = OwnStatus()
    for i, b in ipairs(statusMenu.items) do
        if STATUS[i].id == cur then
            b.text:SetTextColor(1, 0.82, 0)
        else
            b.text:SetTextColor(0.88, 0.88, 0.90)
        end
    end
    statusMenu:ClearAllPoints()
    statusMenu:SetPoint("TOPRIGHT", statusBtn, "BOTTOMRIGHT", 0, -2)
    menuCatcher:Show()
    statusMenu:Show()
end

-- Eigener Tooltip (statt GameTooltip), damit das Status-Symbol samt Einfärbung neben dem Text stehen kann
local rowTip
local function ShowRowTip(row)
    local e = row.entry
    local hasStatus = e and e.status and e.status > 0
    if not e or not (hasStatus or e.main) then
        if rowTip then
            rowTip:Hide()
        end
        return
    end
    if not rowTip then
        local tpl = BackdropTemplateMixin and "BackdropTemplate" or nil
        rowTip = CreateFrame("Frame", nil, UIParent, tpl)
        rowTip:SetFrameStrata("TOOLTIP")
        rowTip:SetClampedToScreen(true)
        if rowTip.SetBackdrop then
            rowTip:SetBackdrop({
                bgFile = "Interface\\Buttons\\WHITE8x8",
                edgeFile = "Interface\\Buttons\\WHITE8x8",
                edgeSize = 1,
            })
            rowTip:SetBackdropColor(0.07, 0.07, 0.08, 0.98)
            rowTip:SetBackdropBorderColor(0.24, 0.24, 0.27, 1)
        end
        rowTip.name = rowTip:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        rowTip.name:SetTextColor(1, 1, 1)
        rowTip.main = rowTip:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        rowTip.main:SetTextColor(0.72, 0.77, 0.63)
        rowTip.level = rowTip:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        rowTip.level:SetTextColor(0.88, 0.88, 0.90)
        rowTip.icon = rowTip:CreateTexture(nil, "ARTWORK")
        rowTip.icon:SetSize(ICON, ICON)
        rowTip.status = rowTip:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        rowTip.status:SetTextColor(0.88, 0.88, 0.90)
        rowTip:Hide()
    end
    local t = rowTip
    local pad, lineH = 8, 18
    local y = -pad
    t.name:ClearAllPoints()
    t.name:SetPoint("TOPLEFT", t, "TOPLEFT", pad, y)
    t.name:SetText(e.name)
    local width = t.name:GetStringWidth()
    y = y - lineH
    t.main:Hide()
    t.level:Hide()
    if e.main then
        local text, level = MainLine(e.main)
        t.main:ClearAllPoints()
        t.main:SetPoint("TOPLEFT", t, "TOPLEFT", pad, y)
        t.main:SetText("Twink von " .. text)
        t.main:Show()
        local w = t.main:GetStringWidth()
        if level then
            t.level:ClearAllPoints()
            t.level:SetPoint("TOPRIGHT", t, "TOPRIGHT", -pad, y)
            t.level:SetText(level)
            t.level:Show()
            w = w + 14 + t.level:GetStringWidth()
        end
        width = math.max(width, w)
        y = y - lineH
    end
    t.icon:Hide()
    t.status:Hide()
    if hasStatus then
        local info = StatusInfo(e.status)
        SetStatusTexture(t.icon, info)
        t.icon:ClearAllPoints()
        t.icon:SetPoint("TOPLEFT", t, "TOPLEFT", pad, y - 1)
        t.icon:Show()
        t.status:ClearAllPoints()
        t.status:SetPoint("LEFT", t.icon, "RIGHT", 6, 0)
        if e.status == DND then
            t.status:SetText(info.label .. " |cff9a9aa0(Flüstern und Einladen gesperrt)|r")
        else
            t.status:SetText(info.label)
        end
        t.status:Show()
        width = math.max(width, ICON + 6 + t.status:GetStringWidth())
        y = y - lineH
    end
    t:SetSize(width + pad * 2 + (e.main and 2 or 0), -y + pad - 2)
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", row, "TOPRIGHT", 8, 0)
    t:Show()
end

local function Build()
    if frame then
        return
    end
    local tpl = BackdropTemplateMixin and "BackdropTemplate" or nil
    frame = CreateFrame("Frame", FRAME_NAME, UIParent, tpl)
    frame:SetWidth(WIDTH)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:EnableMouseWheel(true)
    if frame.SetBackdrop then
        frame:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Buttons\\WHITE8x8",
            edgeSize = 1,
        })
        frame:SetBackdropBorderColor(0.24, 0.24, 0.27, 1)
        frame:SetBackdropColor(0.09, 0.09, 0.10, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(frame, 0.09, 0.09, 0.10)
    end
    local pos = type(AeternumDB) == "table" and AeternumDB.zoneListPos
    frame:ClearAllPoints()
    -- immer an der oberen linken Ecke verankert: beim Zu-/Aufklappen bleibt der Kopf an derselben Stelle
    if type(pos) == "table" and pos[1] == "TOPLEFT" then
        frame:SetPoint("TOPLEFT", UIParent, pos[2], pos[3], pos[4])
    else
        frame:SetPoint("TOPLEFT", UIParent, "CENTER", -WIDTH / 2, 120)
    end

    -- Kopf wie im Hauptfenster: Logo und Titel, Linie darunter, Schließen oben rechts
    local header = CreateFrame("Frame", nil, frame, tpl)
    header:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, -6)
    header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -6)
    header:SetHeight(30)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    header:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        PinTopLeft()
        local p, _, rp, x, y = frame:GetPoint()
        if type(AeternumDB) == "table" then
            AeternumDB.zoneListPos = { p, rp, x, y }
        end
    end)
    local bg = header:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(header)
    bg:SetTexture("Interface\\Buttons\\WHITE8x8")
    bg:SetVertexColor(0.05, 0.05, 0.06, 1)
    local line = header:CreateTexture(nil, "BORDER")
    line:SetTexture("Interface\\Buttons\\WHITE8x8")
    line:SetVertexColor(0.24, 0.24, 0.27, 1)
    line:SetHeight(ns:PixelSize(line))
    line:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 0)
    line:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 0)
    local logo = header:CreateTexture(nil, "ARTWORK")
    logo:SetSize(22, 22)
    logo:SetPoint("LEFT", header, "LEFT", 6, 0)
    logo:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Logo.tga")
    local logoHit = CreateFrame("Button", nil, header)
    logoHit:SetAllPoints(logo)
    logoHit:SetScript("OnEnter", function(self)
        ZM:ShowInfo(self, "ANCHOR_BOTTOMRIGHT")
    end)
    logoHit:SetScript("OnLeave", function()
        ZM:HideInfo()
    end)
    titleText = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    Style(titleText, 14)
    titleText:SetPoint("LEFT", logo, "RIGHT", 6, 0)
    titleText:SetPoint("RIGHT", header, "RIGHT", -76, 0)
    titleText:SetJustifyH("LEFT")
    titleText:SetWordWrap(false)
    titleText:SetTextColor(0.92, 0.92, 0.94)
    -- gleich große, flache Symbol-Knöpfe: Pfeil (Zu-/Aufklappen) und Kreuz (Schließen)
    local function IconButton(point, rel, relPoint, x)
        local b = CreateFrame("Button", nil, frame)
        b:SetSize(20, 20)
        b:SetPoint(point, rel, relPoint, x, 0)
        b:SetFrameLevel(header:GetFrameLevel() + 5)
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(b)
        hl:SetColorTexture(1, 1, 1, 0.10)
        b.bars = {}
        for i = 1, 2 do
            local t = b:CreateTexture(nil, "ARTWORK")
            t:SetColorTexture(0.80, 0.80, 0.84, 1)
            t:SetSize(12, 2)
            b.bars[i] = t
        end
        b.fallback = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        b.fallback:SetPoint("CENTER", b, "CENTER", 0, 0)
        b.fallback:SetTextColor(0.80, 0.80, 0.84)
        return b
    end
    -- Striche per Drehung: Kreuz = zwei Striche um +-45 Grad, Pfeil = zwei Striche nach oben/unten geknickt
    local function DrawIcon(b, kind)
        local canRotate = type(b.bars[1].SetRotation) == "function"
        for i = 1, 2 do
            b.bars[i]:SetShown(canRotate)
        end
        b.fallback:SetShown(not canRotate)
        if not canRotate then
            b.fallback:SetText(kind == "close" and "x" or (kind == "up" and "^" or "v"))
            return
        end
        local rad = math.rad
        if kind == "close" then
            b.bars[1]:SetPoint("CENTER", b, "CENTER", 0, 0)
            b.bars[2]:SetPoint("CENTER", b, "CENTER", 0, 0)
            b.bars[1]:SetRotation(rad(45))
            b.bars[2]:SetRotation(rad(-45))
        else
            local dy = (kind == "up") and 1 or -1
            b.bars[1]:ClearAllPoints()
            b.bars[2]:ClearAllPoints()
            b.bars[1]:SetSize(8, 2)
            b.bars[2]:SetSize(8, 2)
            b.bars[1]:SetPoint("CENTER", b, "CENTER", -3, -dy)
            b.bars[2]:SetPoint("CENTER", b, "CENTER", 3, -dy)
            b.bars[1]:SetRotation(rad(dy * -35))
            b.bars[2]:SetRotation(rad(dy * 35))
        end
    end
    local close = IconButton("TOPRIGHT", header, "TOPRIGHT", -6)
    close:ClearAllPoints()
    close:SetPoint("RIGHT", header, "RIGHT", -6, 0)
    DrawIcon(close, "close")
    close:SetScript("OnClick", function()
        frame:Hide()
    end)

    collapseBtn = IconButton("RIGHT", close, "LEFT", -2)
    collapseBtn.draw = DrawIcon
    collapseBtn:SetScript("OnClick", function()
        if type(AeternumDB) == "table" then
            AeternumDB.zoneListCollapsed = (not Collapsed()) or nil
        end
        Render()
    end)

    -- Status-Knopf: zeigt meinen Status, öffnet die Auswahl
    statusBtn = IconButton("RIGHT", collapseBtn, "LEFT", -2)
    for _, t in ipairs(statusBtn.bars) do
        t:Hide()
    end
    statusBtn.fallback:Hide()
    statusBtn.tex = statusBtn:CreateTexture(nil, "ARTWORK")
    statusBtn.tex:SetSize(ICON, ICON)
    statusBtn.tex:SetPoint("CENTER", statusBtn, "CENTER", 0, 0)
    statusBtn:SetScript("OnClick", ToggleStatusMenu)
    statusBtn:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Dein Status", 1, 0.82, 0)
            GameTooltip:AddLine(StatusInfo(OwnStatus()).label, 0.88, 0.88, 0.90)
            GameTooltip:Show()
        end
    end)
    statusBtn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    UpdateStatusButton()

    emptyText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    emptyText:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -48 - HEADER_H)
    emptyText:SetWidth(WIDTH - 28)
    Style(emptyText, 13)
    emptyText:SetJustifyH("LEFT")
    emptyText:SetTextColor(0.55, 0.55, 0.60)

    rows = {}
    for i = 1, MAX_ROWS do
        local r = CreateFrame("Button", nil, frame)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -42 - HEADER_H - (i - 1) * ROW_H)
        r:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -42 - HEADER_H - (i - 1) * ROW_H)
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        local hl = r:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(r)
        hl:SetColorTexture(1, 1, 1, 0.07)
        r.icons = {}
        for k = 1, 3 do
            local t = r:CreateTexture(nil, "ARTWORK")
            t:SetTexture(ROLE_TEXTURE)
            t:SetSize(ICON, ICON)
            t:SetPoint("LEFT", r, "LEFT", 4 + (k - 1) * (ICON + 1), 0)
            t:Hide()
            r.icons[k] = t
        end
        r.name = r:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        r.name:SetJustifyH("LEFT")
        r.name:SetWordWrap(false)
        r.status = r:CreateTexture(nil, "ARTWORK")
        r.status:SetSize(ICON, ICON)
        r.status:SetPoint("RIGHT", r, "RIGHT", -30, 0)
        r.status:Hide()
        r.level = r:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        r.level:SetPoint("RIGHT", r, "RIGHT", -4, 0)
        r.level:SetJustifyH("RIGHT")
        r.level:SetTextColor(0.62, 0.62, 0.66)
        r:SetScript("OnEnter", function(self)
            ShowRowTip(self)
        end)
        r:SetScript("OnLeave", function()
            if rowTip then
                rowTip:Hide()
            end
        end)
        r:SetScript("OnClick", function(self, button)
            if not self.entry or self.entry.isSelf or self.entry.status == DND then
                return
            end
            if button == "RightButton" then
                Invite(self.entry)
            else
                Whisper(self.entry)
            end
        end)
        rows[i] = r
    end

    -- Spaltenkopf über der Liste: Klick sortiert aufwärts, abwärts, zurück zum Standard
    colHeader = CreateFrame("Frame", nil, frame)
    colHeader:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -42)
    colHeader:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -42)
    colHeader:SetHeight(HEADER_H)
    local hline = colHeader:CreateTexture(nil, "BORDER")
    hline:SetTexture("Interface\\Buttons\\WHITE8x8")
    hline:SetVertexColor(0.24, 0.24, 0.27, 1)
    hline:SetHeight(ns:PixelSize(hline))
    hline:SetPoint("BOTTOMLEFT", colHeader, "BOTTOMLEFT", 0, 0)
    hline:SetPoint("BOTTOMRIGHT", colHeader, "BOTTOMRIGHT", 0, 0)
    colBtns = {}
    local function Chevron(parent)
        local c = CreateFrame("Frame", nil, parent)
        c:SetSize(10, 10)
        c.bars = {}
        for i = 1, 2 do
            local t = c:CreateTexture(nil, "ARTWORK")
            t:SetColorTexture(0.92, 0.92, 0.94, 1)
            t:SetSize(6, 2)
            c.bars[i] = t
        end
        c.fallback = c:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        c.fallback:SetPoint("CENTER", c, "CENTER", 0, 0)
        return c
    end
    local function SetChevron(c, dir)
        if dir == 0 then
            c:Hide()
            return
        end
        c:Show()
        local canRotate = type(c.bars[1].SetRotation) == "function"
        for i = 1, 2 do
            c.bars[i]:SetShown(canRotate)
        end
        c.fallback:SetShown(not canRotate)
        if not canRotate then
            c.fallback:SetText(dir == 1 and "^" or "v")
            return
        end
        c.bars[1]:ClearAllPoints()
        c.bars[2]:ClearAllPoints()
        c.bars[1]:SetPoint("CENTER", c, "CENTER", -2, dir == 1 and -1 or 1)
        c.bars[2]:SetPoint("CENTER", c, "CENTER", 2, dir == 1 and -1 or 1)
        c.bars[1]:SetRotation(math.rad(dir == 1 and -40 or 40))
        c.bars[2]:SetRotation(math.rad(dir == 1 and 40 or -40))
    end
    local function Column(key, text)
        local b = CreateFrame("Button", nil, colHeader)
        b:SetHeight(HEADER_H)
        b.text = false
        if key == "status" then
            b.icon = b:CreateTexture(nil, "ARTWORK")
            b.icon:SetSize(12, 12)
            b.icon:SetTexture("Interface\\FriendsFrame\\StatusIcon-Online")
            b.icon:SetPoint("CENTER", b, "CENTER", 0, 0)
        else
            b.text = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            Style(b.text, 12)
            b.text:SetText(text)
            b.text:SetJustifyH((key == "level") and "RIGHT" or "LEFT")
        end
        b.chev = Chevron(b)
        b.key = key
        b:SetScript("OnClick", function(self)
            local k, d = GetSort()
            local nk, nd
            if k ~= self.key then
                nk, nd = self.key, 1
            elseif d == 1 then
                nk, nd = self.key, -1
            end
            if type(AeternumDB) == "table" then
                AeternumDB.zoneSort = nk and { nk, nd } or nil
            end
            SortList()
            Render()
        end)
        colBtns[key] = b
        return b
    end
    Column("role", "Rolle")
    Column("name", "Name")
    Column("status")
    Column("level", "Lv")
    UpdateHeader = function(nameX, roleW)
        local sk, sd = GetSort()
        local function Place(key, left, width)
            local b = colBtns[key]
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", colHeader, "TOPLEFT", left, 0)
            b:SetWidth(width)
            local active = (sk == key)
            if b.text then
                b.text:ClearAllPoints()
                if key == "level" then
                    b.text:SetPoint("RIGHT", b, "RIGHT", 0, 0)
                else
                    b.text:SetPoint("LEFT", b, "LEFT", 0, 0)
                end
                if active then
                    b.text:SetTextColor(1, 1, 1)
                else
                    b.text:SetTextColor(0.62, 0.62, 0.66)
                end
            end
            b.chev:ClearAllPoints()
            if key == "level" then
                b.chev:SetPoint("RIGHT", b.text, "LEFT", -2, 0)
            elseif key == "status" then
                b.chev:SetPoint("RIGHT", b.icon, "LEFT", 0, 0)
            else
                b.chev:SetPoint("LEFT", b.text, "RIGHT", 2, 0)
            end
            SetChevron(b.chev, active and sd or 0)
        end
        local w = WIDTH - 20 -- Breite der Zeilen (8 links, 12 rechts)
        Place("role", 4, roleW)
        Place("name", nameX, math.max(30, w - nameX - 84))
        Place("status", w - 49, 22)
        Place("level", w - 40, 36)
    end

    -- schmale Scrollleiste rechts, nur sichtbar bei mehr Einträgen als sichtbaren Zeilen
    scrollBar = CreateFrame("Slider", nil, frame)
    scrollBar:SetOrientation("VERTICAL")
    scrollBar:SetWidth(6)
    scrollBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -3, -42 - HEADER_H)
    scrollBar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -3, 10)
    scrollBar:SetMinMaxValues(0, 1)
    scrollBar:SetValueStep(1)
    scrollBar:SetObeyStepOnDrag(true)
    local track = scrollBar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints(scrollBar)
    track:SetColorTexture(1, 1, 1, 0.06)
    scrollBar:SetThumbTexture("Interface\\Buttons\\WHITE8x8")
    local thumb = scrollBar:GetThumbTexture()
    thumb:SetVertexColor(0.55, 0.55, 0.60, 0.9)
    thumb:SetSize(6, 28)
    scrollBar:SetScript("OnValueChanged", function(_, value)
        if settingBar then
            return
        end
        local v = math.floor((value or 0) + 0.5)
        if v ~= offset then
            offset = v
            Render()
        end
    end)
    scrollBar:Hide()

    frame:SetScript("OnMouseWheel", function(_, delta)
        offset = math.max(0, offset - delta)
        Render()
    end)
    frame:SetScript("OnEvent", function()
        Queue()
    end)
    frame:SetScript("OnShow", function(self)
        self:RegisterEvent("GUILD_ROSTER_UPDATE")
        self:RegisterEvent("ZONE_CHANGED_NEW_AREA")
        offset = 0
        ns:RequestGuildRoster()
        SendQuery()
        Collect()
        Render()
    end)
    frame:SetScript("OnHide", function(self)
        self:UnregisterAllEvents()
        queued = false
        wipe(list)
        CloseStatusMenu()
        if rowTip then
            rowTip:Hide()
        end
        -- vom Spieler geschlossen (X, Esc, Menü): nicht mehr gewünscht; durch eine Instanz ausgeblendet: bleibt gewünscht
        if not autoHiding then
            ZM:SetWanted(false)
        end
    end)
    frame:Hide()
end

local function InInstance()
    if type(IsInInstance) ~= "function" then
        return false
    end
    return (IsInInstance()) and true or false
end

-- Gewünscht = vom Spieler geöffnet; wird gespeichert, damit das Fenster nach Reload/Relog wieder da ist.
function ZM:SetWanted(wanted)
    if type(AeternumDB) ~= "table" then
        return
    end
    if wanted then
        AeternumDB.zoneListOpen = true
    else
        AeternumDB.zoneListOpen = nil
    end
end

-- Automatisch anzeigen (Einstellungen > Allgemein), Standard: an
function ZM:GetAuto()
    return not (type(AeternumDB) == "table" and AeternumDB.zoneAuto == false)
end

-- Nach Ladebildschirm: in Instanzen ausblenden, draußen wieder einblenden
local function Sync()
    if not ns.initialized then
        if frame and frame:IsShown() then
            autoHiding = true
            frame:Hide()
            autoHiding = false
        end
        return
    end
    if type(AeternumDB) ~= "table" or not AeternumDB.zoneListOpen then
        return
    end
    if InInstance() then
        if frame and frame:IsShown() then
            autoHiding = true
            frame:Hide()
            autoHiding = false
        end
        return
    end
    Build()
    if not frame:IsShown() then
        frame:Show()
    else
        Queue()
    end
end

function ZM:SetAuto(on)
    if not ns.initialized or type(AeternumDB) ~= "table" then
        return
    end
    if on then
        AeternumDB.zoneAuto = nil
        AeternumDB.zoneListOpen = true
        Sync()
    else
        AeternumDB.zoneAuto = false
    end
end

-- Erster Ladebildschirm der Sitzung: bei "automatisch anzeigen" Fenster einschalten, eigenen Status senden.
-- Erst nach bestandener Gildenprüfung (ns:Init -> ZM:Init) aktiv; auf Nicht-Gilden-Charakteren bleibt alles aus.
local sessionStarted = false
local enteredWorld = false
local function OnEnteringWorld()
    if not ns.initialized then
        return
    end
    if not sessionStarted then
        sessionStarted = true
        if ZM:GetAuto() and type(AeternumDB) == "table" then
            AeternumDB.zoneListOpen = true
        end
        if OwnStatus() > 0 and ns.Sync and type(ns.Sync.After) == "function" then
            ns.Sync:After(math.random(3, 10), SendStatus)
        end
    end
    Sync()
end

function ZM:Init()
    if enteredWorld then
        OnEnteringWorld()
    end
end

ctl = CreateFrame("Frame")
ctl:RegisterEvent("PLAYER_ENTERING_WORLD")
ctl:SetScript("OnEvent", function()
    enteredWorld = true
    if ns.initialized then
        OnEnteringWorld()
    end
end)

function ZM:GetRows()
    return VisibleRows()
end

function ZM:SetRows(n)
    if type(AeternumDB) ~= "table" then
        return
    end
    n = math.max(MIN_ROWS, math.min(MAX_ROWS, math.floor((tonumber(n) or DEFAULT_ROWS) + 0.5)))
    if n == DEFAULT_ROWS then
        AeternumDB.zoneRows = nil
    else
        AeternumDB.zoneRows = n
    end
    if frame and frame:IsShown() then
        Render()
    end
end

function ZM:Toggle()
    if not ns.initialized then
        return
    end
    Build()
    if frame:IsShown() then
        frame:Hide() -- OnHide setzt "nicht gewünscht"
        return
    end
    if InInstance() then
        Msg("In Instanzen nicht verfügbar.")
        return
    end
    self:SetWanted(true)
    frame:Show()
end
