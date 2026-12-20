local _, ns = ...

-- Kleines Fenster: online Gildenmitglieder in meinem Gebiet (laut Gildenliste) mit Rolle, Name und Level.
-- Linksklick flüstert, Rechtsklick lädt ein. Aufruf über das Menü des Minimap-Buttons (Rechtsklick).
-- Solange das Fenster zu ist, läuft nichts: Ereignisse werden nur beim Öffnen registriert, es gibt keinen Takt.

ns.ZoneMembers = ns.ZoneMembers or {}
local ZM = ns.ZoneMembers

local FRAME_NAME = "AeternumZoneFrame"
local WIDTH, ROW_H, MAX_ROWS = 225, 22, 15
local FONT = "Fonts\\ARIALN.TTF"
local ROLE_TEXTURE = "Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES"
local ROLE_PIXELS = { T = { 0, 19, 22, 41 }, H = { 20, 39, 1, 20 }, D = { 20, 39, 22, 41 } }
local ROLE_WORD = { Tank = "T", Heiler = "H", DD = "D" }
local ICON = 16

local frame, rows, emptyText, titleText
local list = {}
local offset = 0
local scrollBar
local settingBar = false
local queued = false
local autoHiding = false
local collapseBtn
local ctl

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
    for i = 1, GetNumGuildMembers() or 0 do
        local fullName, _, _, level, _, zone, _, _, online, _, classToken = GetGuildRosterInfo(i)
        if online and type(fullName) == "string" and type(zone) == "string" and zone ~= ""
            and (zone == z1 or zone == z2) then
            local name = ns:StripRealm(fullName)
            if name ~= "" and name ~= own and name ~= ownUnit then
                list[#list + 1] = { name = name, level = level, class = classToken, role = roles[name] }
            end
        end
    end
    table.sort(list, function(a, b)
        return a.name < b.name
    end)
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

local function Collapsed()
    return type(AeternumDB) == "table" and AeternumDB.zoneListCollapsed == true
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
        titleText:SetText("Gildies der Zone (" .. #list .. ")")
        frame:SetHeight(42)
        return
    end
    local total = #list
    local maxOffset = math.max(0, total - MAX_ROWS)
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
    local nameX = 6 + (maxIcons > 0 and maxIcons * (ICON + 1) + 4 or 0)
    for i = 1, MAX_ROWS do
        local row = rows[i]
        local e = list[offset + i]
        row.name:ClearAllPoints()
        row.name:SetPoint("LEFT", row, "LEFT", nameX, 0)
        row.name:SetPoint("RIGHT", row, "RIGHT", -30, 0)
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
    frame:SetHeight(44 + math.max(1, math.min(total, MAX_ROWS)) * ROW_H + 10)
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
    titleText = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    Style(titleText, 14)
    titleText:SetPoint("LEFT", logo, "RIGHT", 6, 0)
    titleText:SetPoint("RIGHT", header, "RIGHT", -54, 0)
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

    emptyText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    emptyText:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -48)
    emptyText:SetWidth(WIDTH - 28)
    Style(emptyText, 13)
    emptyText:SetJustifyH("LEFT")
    emptyText:SetTextColor(0.55, 0.55, 0.60)

    rows = {}
    for i = 1, MAX_ROWS do
        local r = CreateFrame("Button", nil, frame)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -42 - (i - 1) * ROW_H)
        r:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -42 - (i - 1) * ROW_H)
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
        r.level = r:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        r.level:SetPoint("RIGHT", r, "RIGHT", -4, 0)
        r.level:SetJustifyH("RIGHT")
        r.level:SetTextColor(0.62, 0.62, 0.66)
        r:SetScript("OnClick", function(self, button)
            if not self.entry then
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

    -- schmale Scrollleiste rechts, nur sichtbar bei mehr als MAX_ROWS Einträgen
    scrollBar = CreateFrame("Slider", nil, frame)
    scrollBar:SetOrientation("VERTICAL")
    scrollBar:SetWidth(6)
    scrollBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -3, -42)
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
        Collect()
        Render()
    end)
    frame:SetScript("OnHide", function(self)
        self:UnregisterAllEvents()
        queued = false
        wipe(list)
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
-- Der Ereignis-Frame ist nur registriert, solange das Fenster gewünscht ist.
function ZM:SetWanted(wanted)
    if type(AeternumDB) ~= "table" then
        return
    end
    AeternumDB.zoneListOpen = wanted and true or nil
    if not ctl then
        return
    end
    if wanted then
        ctl:RegisterEvent("PLAYER_ENTERING_WORLD")
    else
        ctl:UnregisterAllEvents()
    end
end

-- Nach Ladebildschirm: in Instanzen ausblenden, draußen wieder einblenden
local function Sync()
    if type(AeternumDB) ~= "table" or not AeternumDB.zoneListOpen then
        if ctl then
            ctl:UnregisterAllEvents()
        end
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

ctl = CreateFrame("Frame")
ctl:RegisterEvent("PLAYER_ENTERING_WORLD")
ctl:SetScript("OnEvent", Sync)

function ZM:Toggle()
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
