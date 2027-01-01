local _, ns = ...

-- Terminplaner, Teil 2: Oberfläche (Kalender, Listen, Detailansicht, Dialoge).
-- Teil 1 (Daten, Nachrichten, Erinnerungen, Client-Kalender) steht in Planner_Core.lua.

local RP = ns.Planner
local I = RP.I
local K, S = I.K, I.S
local WHITE = I.WHITE
local ROLES = I.ROLES
local ROLE_ORDER = I.ROLE_ORDER
local KINDS = I.KINDS
local KIND_NAME = I.KIND_NAME
local KindOf = I.KindOf
local NeedOf = I.NeedOf
local CountText = I.CountText
local SetRoleTexture = I.SetRoleTexture
local RoleIconText = I.RoleIconText
local RoleIconButton = I.RoleIconButton
local Now = I.Now
local OwnName = I.OwnName
local Clean = I.Clean
local NewId = I.NewId
local DaysInMonth = I.DaysInMonth
local Weekday = I.Weekday
local MakeTs = I.MakeTs
local Parts = I.Parts
local TimeStr = I.TimeStr
local DateStr = I.DateStr
local IsLeader = I.IsLeader
local IsMember = I.IsMember
local CanManage = I.CanManage
local IsEligible = I.IsEligible
local Raids = I.Raids
local CountRaids = I.CountRaids
local StatusOf = I.StatusOf
local Lists = I.Lists
local RaidSize = I.RaidSize
local BuildRoster = I.BuildRoster
local Respond = I.Respond
local MakePanelBackdrop = I.MakePanelBackdrop
local MakeButton = I.MakeButton
local DefaultRole = I.DefaultRole
local MemberDefaultRole = I.MemberDefaultRole
local KaderNoAddon = I.KaderNoAddon
local SetTip = I.SetTip
local ApplyRaid = I.ApplyRaid
local ApplySignup = I.ApplySignup
local ApplyWait = I.ApplyWait
local ApplyInvite = I.ApplyInvite
local SendAll = I.SendAll
local OnMessage = I.OnMessage
local GroupState = I.GroupState
local CheckReminders = I.CheckReminders
local Step = I.Step
local RefreshAll

-- ---------------------------------------------------------------------------------------------
-- Oberfläche: Kalender
-- ---------------------------------------------------------------------------------------------

K.CELL_W, K.CELL_H = 72, 56
-- { y, m, d }
S.cells = {}
local detail = {}
local board = { cards = {}, filter = {} }
S.mode = "R" -- Ansicht: "cal" (Kalender) oder Terminart "R", "D", "G"
local menu = { buttons = {} }
K.MENU_W = 184
K.MENU_ITEMS = {
    { id = "cal", text = "Kalender", icon = "Interface\\Icons\\INV_Misc_PocketWatch_01" },
    { id = "R", text = "Raids", icon = "Interface\\AddOns\\Aeternum\\Media\\raid_111.tga" },
    { id = "D", text = "Dungeons", icon = "Interface\\Icons\\achievement_dungeon_classicdungeonmaster" },
    { id = "Q", text = "Gruppen", icon = "Interface\\Icons\\INV_Misc_Map_01" },
    { id = "G", text = "Allgemein", icon = "Interface\\AddOns\\Aeternum\\Media\\Emblem.tga", bg = { 0.19, 0.22, 0.21 } },
    { id = "teams", text = "Raid-Teams", icon = "Interface\\Icons\\INV_Banner_02", leaderOnly = true },
}
S.inputCount = 0

local function MakeInput(parent, width, numeric, maxLetters)
    S.inputCount = S.inputCount + 1
    -- flaches Eingabefeld ohne Vorlage: Rahmen und Text liegen genau im Feld, Zahlen stehen mittig
    local box = CreateFrame("EditBox", "AeternumPlannerInput" .. S.inputCount, parent)
    box:SetSize(width, 22)
    box:SetAutoFocus(false)
    box:SetFontObject("AeternumGameFontHighlight")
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
    local minTs = Now() - (K.KEEP_AFTER or 7 * 86400)
    for _, r in pairs(Raids()) do
        if r.st ~= "D" and type(r.ts) == "number" and r.ts >= minTs then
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
    return S.selRaidId and Raids()[S.selRaidId] or nil
end

local function GoToday()
    local t = Parts(Now())
    S.viewYear, S.viewMonth = t.year, t.month
    S.selDate = { t.year, t.month, t.day }
    S.selRaidId = nil
end

local function ShiftMonth(delta)
    S.viewMonth = S.viewMonth + delta
    if S.viewMonth < 1 then
        S.viewMonth = 12
        S.viewYear = S.viewYear - 1
    elseif S.viewMonth > 12 then
        S.viewMonth = 1
        S.viewYear = S.viewYear + 1
    end
end

-- Datumsauswahl: kleiner Kalender, Tag anklicken

local function DateText(d)
    return string.format("%s, %02d.%02d.%d", K.WEEKDAYS[Weekday(d[1], d[2], d[3])], d[3], d[2], d[1])
end

local function RefreshDatePicker()
    local p = S.datePicker
    if not p or not p:IsShown() then
        return
    end
    p.month:SetText(string.format("%s %d", K.MONTHS[S.pickM], S.pickY))
    local first = Weekday(S.pickY, S.pickM, 1)
    local days = DaysInMonth(S.pickY, S.pickM)
    local t = Parts(Now())
    local sel = p.owner and p.owner.date
    for i = 1, 42 do
        local b = p.days[i]
        local d = i - (first - 1)
        if d >= 1 and d <= days then
            b.day = d
            b.label:SetText(tostring(d))
            local isSel = sel and sel[1] == S.pickY and sel[2] == S.pickM and sel[3] == d
            local isToday = t.year == S.pickY and t.month == S.pickM and t.day == d
            local past = DayKey(S.pickY, S.pickM, d) < DayKey(t.year, t.month, t.day)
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
    if S.datePicker then
        S.datePicker:Hide()
    end
    if S.datePickerCatcher then
        S.datePickerCatcher:Hide()
    end
end

local function OpenDatePicker(owner)
    if not S.datePicker then
        S.datePickerCatcher = CreateFrame("Button", nil, UIParent)
        S.datePickerCatcher:SetAllPoints(UIParent)
        S.datePickerCatcher:SetFrameStrata("DIALOG")
        S.datePickerCatcher:SetFrameLevel(70)
        S.datePickerCatcher:SetScript("OnClick", CloseDatePicker)
        S.datePickerCatcher:Hide()

        local p = CreateFrame("Frame", nil, UIParent)
        p:SetFrameStrata("DIALOG")
        p:SetFrameLevel(80)
        p:SetSize(7 * 30 + 20, 28 + 20 + 6 * 26 + 16)
        p:EnableMouse(true)
        MakePanelBackdrop(p, 0.06, 0.08, 0.07, 0.99)
        p.month = p:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        p.month:SetPoint("TOP", p, "TOP", 0, -10)
        ns.UI:SetActiveColor(p.month)
        local prev = MakeButton(p, "<", 26, 20)
        prev:SetPoint("TOPLEFT", p, "TOPLEFT", 8, -7)
        prev:SetScript("OnClick", function()
            S.pickM = S.pickM - 1
            if S.pickM < 1 then
                S.pickM, S.pickY = 12, S.pickY - 1
            end
            RefreshDatePicker()
        end)
        local nextB = MakeButton(p, ">", 26, 20)
        nextB:SetPoint("TOPRIGHT", p, "TOPRIGHT", -8, -7)
        nextB:SetScript("OnClick", function()
            S.pickM = S.pickM + 1
            if S.pickM > 12 then
                S.pickM, S.pickY = 1, S.pickY + 1
            end
            RefreshDatePicker()
        end)
        for i = 1, 7 do
            local fs = p:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
            fs:SetPoint("TOPLEFT", p, "TOPLEFT", 10 + (i - 1) * 30, -34)
            fs:SetWidth(30)
            fs:SetText(K.WEEKDAYS[i])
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
            b.label = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            b.label:SetPoint("CENTER")
            b:SetScript("OnClick", function(self)
                local o = p.owner
                if self.day and o then
                    o.date = { S.pickY, S.pickM, self.day }
                    o.dateBtn.label:SetText(DateText(o.date))
                end
                CloseDatePicker()
            end)
            p.days[i] = b
        end
        p:SetScript("OnHide", function()
            if S.datePickerCatcher then
                S.datePickerCatcher:Hide()
            end
        end)
        p:Hide()
        S.datePicker = p
    end
    S.datePicker.owner = owner
    local d = owner.date or { Parts(Now()).year, Parts(Now()).month, 1 }
    S.pickY, S.pickM = d[1], d[2]
    S.datePicker:ClearAllPoints()
    S.datePicker:SetPoint("TOPLEFT", owner.dateBtn, "BOTTOMLEFT", 0, -2)
    S.datePickerCatcher:Show()
    S.datePicker:Show()
    RefreshDatePicker()
end

-- Standardbesetzung (Tank/Heiler/Schaden) je Gruppengröße für neue Termine
K.NEED_DEFAULT = {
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

local function OpenEdit(raid, defaultKind, prefill)
    if not S.editDialog then
        S.editDialog = CreateFrame("Frame", "AeternumPlannerEdit", UIParent)
        local f = S.editDialog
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
        f.title = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        f.title:SetPoint("TOP", f, "TOP", 0, -14)
        ns.UI:SetActiveColor(f.title)
        local function Label(text, y)
            local fs = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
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
            for _, it in ipairs(K.MENU_ITEMS) do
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
                b.label:SetFontObject("AeternumGameFontNormal")
            end
            b:SetScript("OnClick", function()
                if not f.raidId then
                    if kind == "R" and not IsLeader(OwnName()) then
                        return
                    end
                    f.kind = kind
                    f.ShowKind()
                end
            end)
            if kind == "R" then
                pcall(b.SetMotionScriptsWhileDisabled, b, true)
                b:HookScript("OnEnter", function(self)
                    if not f.raidId and not IsLeader(OwnName()) and GameTooltip then
                        GameTooltip:SetOwner(self, "ANCHOR_TOP")
                        GameTooltip:ClearLines()
                        GameTooltip:AddLine("Raid", 1, 0.82, 0.30)
                        GameTooltip:AddLine("Raids können nur von Gildenmeister, Offizieren und Raid-Leads angelegt werden.", 0.9, 0.9, 0.9, true)
                        GameTooltip:Show()
                    end
                end)
                b:HookScript("OnLeave", function()
                    if GameTooltip then
                        GameTooltip:Hide()
                    end
                end)
            end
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
                    f.raidTitle = Clean(raid.de or raid.name, K.TITLE_MAX)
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
                    f.dungeonTitle = Clean(ns.Dungeons:DisplayName(d), K.TITLE_MAX)
                    f.ApplyDefaultNeed()
                    f.UpdateFields()
                end
            end, true, 10)
            f.dungeonDrop:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -122)
        end
        f.titleBox = MakeInput(f, 330, false, K.TITLE_MAX)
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
            if S.datePicker and S.datePicker:IsShown() then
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
        local colon = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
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
            f.need[role] = math.max(0, math.min(K.NEED_MAX, f.need[role] + delta))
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
            f.seriesBtn.label:SetFontObject("AeternumGameFontNormalSmall")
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
            f.calBtn.label:SetFontObject("AeternumGameFontNormalSmall")
            f.calBtn:SetLook(f.cal and "active" or "plain")
        end
        f.calBtn:SetScript("OnClick", function()
            f.cal = not f.cal
            f.ShowCal()
        end)
        f.invGroup = CreateFrame("Frame", nil, f)
        f.invGroup:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -426)
        f.invGroup:SetSize(340, 92)
        f.invKaderCheck = CreateFrame("CheckButton", "AeternumPlannerInvKaderCheck", f.invGroup, "UICheckButtonTemplate")
        f.invKaderCheck:SetSize(24, 24)
        f.invKaderCheck:SetPoint("TOPLEFT", f.invGroup, "TOPLEFT", 2, 0)
        f.invKaderLabel = f.invGroup:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        f.invKaderLabel:SetPoint("LEFT", f.invKaderCheck, "RIGHT", 4, 0)
        f.invKaderLabel:SetText("Gesamten Raid-Kader einladen")
        f.invKaderLabel:SetTextColor(0.87, 0.89, 0.83)
        f.invTeamCheck = CreateFrame("CheckButton", "AeternumPlannerInvTeamCheck", f.invGroup, "UICheckButtonTemplate")
        f.invTeamCheck:SetSize(24, 24)
        f.invTeamCheck:SetPoint("TOPLEFT", f.invGroup, "TOPLEFT", 2, -26)
        f.invTeamLabel = f.invGroup:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        f.invTeamLabel:SetPoint("LEFT", f.invTeamCheck, "RIGHT", 4, 0)
        f.invTeamLabel:SetText("Eigenes Raid-Team einladen (0)")
        f.invTeamLabel:SetTextColor(0.87, 0.89, 0.83)
        f.editTeamBtn = MakeButton(f.invGroup, "Team", 56, 20)
        f.editTeamBtn:SetLook("plain")
        f.editTeamBtn:SetPoint("TOPRIGHT", f.invGroup, "TOPRIGHT", -4, -28)
        f.editTeamBtn:SetScript("OnClick", function()
            f:Hide()
            if type(RP.OpenTeams) == "function" then
                RP.OpenTeams()
            end
        end)
        f.invPollCheck = CreateFrame("CheckButton", "AeternumPlannerInvPollCheck", f.invGroup, "UICheckButtonTemplate")
        f.invPollCheck:SetSize(24, 24)
        f.invPollCheck:SetPoint("TOPLEFT", f.invGroup, "TOPLEFT", 2, -52)
        f.invPollCheck:Hide()
        f.invPollLabel = f.invGroup:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        f.invPollLabel:SetPoint("LEFT", f.invPollCheck, "RIGHT", 4, 0)
        f.invPollLabel:SetText("Abstimmungs-Stimmen übernehmen")
        f.invPollLabel:SetTextColor(0.87, 0.89, 0.83)
        f.invPollLabel:Hide()
        f.invNoticeHint = f.invGroup:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        f.invNoticeHint:SetPoint("TOPLEFT", f.invGroup, "TOPLEFT", 6, -54)
        f.invNoticeHint:SetWidth(328)
        f.invNoticeHint:SetJustifyH("LEFT")
        f.invNoticeHint:SetWordWrap(true)
        f.invNoticeHint:SetTextColor(0.62, 0.66, 0.58)
        f.invNoticeHint:SetText("Gildenleitung, Offiziere, andere Raid-Leads und Gildenbanker werden automatisch zur Kenntnisnahme informiert.")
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
            local def = size and K.NEED_DEFAULT[size]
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
            if f.invGroup and f.invGroup:IsShown() then
                local teamList = RP.GetOwnTeam and RP.GetOwnTeam() or {}
                local tc = #teamList
                f.invTeamLabel:SetText(string.format("Eigenes Raid-Team einladen (%d)", tc))
                Set(f.invKaderCheck)
                f.invKaderCheck:SetEnabled(on)
                f.invKaderLabel:SetAlpha(on and 1 or 0.4)
                local teamOn = on and tc > 0
                f.invTeamCheck:SetAlpha(teamOn and 1 or 0.4)
                f.invTeamCheck:EnableMouse(teamOn)
                f.invTeamCheck:SetEnabled(teamOn)
                f.invTeamLabel:SetAlpha(teamOn and 1 or 0.4)
                if tc == 0 then
                    f.invTeamCheck:SetChecked(false)
                end
                if f.invPollCheck and f.pollPrefill then
                    local hasVotes = type(f.pollPrefill.pollVotes) == "table" and #f.pollPrefill.pollVotes > 0
                    local pollOn = on and hasVotes
                    f.invPollCheck:SetAlpha(pollOn and 1 or 0.4)
                    f.invPollCheck:EnableMouse(pollOn)
                    f.invPollCheck:SetEnabled(pollOn)
                    f.invPollLabel:SetAlpha(pollOn and 1 or 0.4)
                    if not hasVotes then
                        f.invPollCheck:SetChecked(false)
                    end
                end
            end
        end
        function f.ShowKind()
            local canRaid = IsLeader(OwnName())
            if not f.raidId and not canRaid and f.kind == "R" then
                f.kind = "D"
            end
            local kind = f.kind
            for k, b in pairs(f.kindBtns) do
                -- Beim Bearbeiten nur die Terminart des Termins zeigen (nicht änderbar)
                b:ClearAllPoints()
                if f.raidId then
                    b:SetShown(k == kind)
                    b:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -44)
                    b:SetAlpha(1)
                    if type(b.SetEnabled) == "function" then
                        pcall(b.SetEnabled, b, true)
                    end
                else
                    b:Show()
                    b:SetPoint("TOPLEFT", f, "TOPLEFT", 26 + (b.kindIndex - 1) * 84, -44)
                    local locked = (k == "R" and not canRaid)
                    b:SetAlpha(locked and 0.35 or 1)
                    if type(b.SetEnabled) == "function" then
                        pcall(b.SetEnabled, b, not locked)
                    end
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
            local showInv = (not f.raidId) and (kind == "R") and IsLeader(OwnName())
            local showPoll = showInv and (f.pollPrefill ~= nil)
            if f.invGroup then
                f.invGroup:SetShown(showInv)
                f.invGroup:SetHeight(showPoll and 118 or 92)
            end
            if f.invPollCheck then
                f.invPollCheck:SetShown(showPoll)
                f.invPollLabel:SetShown(showPoll)
            end
            if f.invNoticeHint then
                f.invNoticeHint:ClearAllPoints()
                f.invNoticeHint:SetPoint("TOPLEFT", f.invGroup, "TOPLEFT", 6, showPoll and -80 or -54)
            end
            f:SetHeight(showPoll and 618 or (showInv and 592 or 500))
            f.UpdateFields()
        end
        f.error = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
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
            GameTooltip:AddLine("Einladungen & Kenntnisnahme", 1, 0.82, 0.30)
            GameTooltip:AddLine("Nur die oben gewählten Gruppen (Raid-Kader und/oder eigenes Raid-Team) erhalten eine direkte Einladung. Gildenleitung, Offiziere, andere Raid-Leads und Gildenbanker werden automatisch zur Kenntnisnahme informiert – außer sie stehen selbst im eingeladenen Raid-Team.", 0.9, 0.9, 0.9, true)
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
            local title = Clean(kind == "R" and f.raidTitle or (kind == "D" and f.dungeonTitle or f.titleBox:GetText()), K.TITLE_MAX)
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
            if count > 1 and CountRaids() + count > K.MAX_RAIDS then
                f.error:SetText("Zu viele Termine gespeichert, die Serie passt nicht mehr hinein.")
                return
            end
            local note = Clean(f.noteBox:GetText(), K.NOTE_MAX)
            local invKader, invTeam, sc = false, false, nil
            if not f.raidId and kind == "R" and IsLeader(OwnName()) then
                invKader = f.invKaderCheck and f.invKaderCheck:GetChecked() and true or false
                invTeam = f.invTeamCheck and f.invTeamCheck:GetChecked() and true or false
                if invKader and invTeam then
                    sc = "B"
                elseif invKader then
                    sc = "K"
                elseif invTeam then
                    sc = "T"
                else
                    sc = "N"
                end
            end
            local ok, id
            local ids = {}
            local seriesId = count > 1 and NewId() or nil
            for k = 0, count - 1 do
                local okK, idK = RP.SaveRaid(f.raidId, { title = title, ts = MakeTs(y, m, d + 7 * k, h, mi), note = note, need = (kind ~= "G") and f.need or nil, kind = kind, sr = seriesId, sc = sc })
                if not okK then
                    f.error:SetText("Speichern nicht möglich (keine Berechtigung).")
                    return
                end
                ids[#ids + 1] = idK
                if not f.raidId and idK and Raids()[idK] then
                    -- Ersteller ist automatisch angemeldet
                    local nr = Raids()[idK]
                    Respond(nr, "Y", RP.RoleFor and RP.RoleFor(nr) or nil)
                    if invTeam and RP.InviteTeam and RP.GetOwnTeam then
                        RP.InviteTeam(nr, RP.GetOwnTeam())
                    end
                    if k == 0 and f.pollPrefill and f.invPollCheck and f.invPollCheck:GetChecked()
                        and type(f.pollPrefill.pollVotes) == "table" then
                        local me = OwnName()
                        for _, v in ipairs(f.pollPrefill.pollVotes) do
                            if type(v) == "table" and (v.st == "Y" or v.st == "V") and type(v.name) == "string" and v.name ~= "" then
                                if v.name == me then
                                    Respond(nr, v.st, v.role)
                                elseif RP.ApplyPollSignup then
                                    RP.ApplyPollSignup(nr, v.name, v.role, v.st)
                                end
                            end
                        end
                    end
                end
                if k == 0 then
                    ok, id = okK, idK
                end
            end
            local savedCb = f.pollPrefill and f.pollPrefill.onSaved or nil
            f.pollPrefill = nil
            if type(savedCb) == "function" and id then
                pcall(savedCb, id)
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
            S.selRaidId = id
            S.selDate = { y, m, d }
            S.viewYear, S.viewMonth = y, m
            local isNew = not f.raidId
            f:Hide()
            RefreshAll()
            if isNew and id then
                RP.OpenRaid(id) -- neuer Termin: gleich in dessen Detailansicht (in der passenden Terminart)
            end
        end)
        f:Hide()
    end
    local f = S.editDialog
    f.raidId = raid and raid.id or nil
    f.pollPrefill = (not raid and type(prefill) == "table") and prefill or nil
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
                if Clean(ns.Dungeons:DisplayName(d), K.TITLE_MAX) == raid.title then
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
        local wantKind = defaultKind or "R"
        if wantKind == "R" and not IsLeader(OwnName()) then
            wantKind = "D"
        end
        if f.pollPrefill and IsLeader(OwnName()) then
            wantKind = "R"
        end
        f.kind = wantKind
        f.raidTitle, f.dungeonTitle = "", ""
        f.titleBox:SetText("")
        if f.pollPrefill and wantKind == "R" then
            f.raidTitle = Clean(f.pollPrefill.raidTitle or "", K.TITLE_MAX)
            if f.raidDrop then
                f.raidDrop:SetValue(f.pollPrefill.raidKey or f.pollPrefill.raidTitle)
            end
            local t = Parts(tonumber(f.pollPrefill.ts) or Now())
            f.date = { t.year, t.month, t.day }
            f.hour:SetText(tostring(t.hour))
            f.min:SetText(string.format("%02d", t.min))
            f.noteBox:SetText(Clean(f.pollPrefill.note or "", K.NOTE_MAX))
            if f.invKaderCheck then
                f.invKaderCheck:SetChecked(false)
            end
            if f.invTeamCheck then
                local teamList = RP.GetOwnTeam and RP.GetOwnTeam() or {}
                f.invTeamCheck:SetChecked(#teamList > 0)
            end
            if f.invPollCheck and f.invPollLabel then
                local yesCnt, maybeCnt = 0, 0
                for _, v in ipairs(f.pollPrefill.pollVotes or {}) do
                    if v.st == "Y" then
                        yesCnt = yesCnt + 1
                    elseif v.st == "V" then
                        maybeCnt = maybeCnt + 1
                    end
                end
                f.invPollLabel:SetText(string.format("Abstimmungs-Stimmen übernehmen (%d Ja, %d Vorl.)", yesCnt, maybeCnt))
                f.invPollCheck:SetChecked(yesCnt + maybeCnt > 0)
            end
        else
            if f.raidDrop then
                f.raidDrop:SetValue(nil)
            end
            if f.dungeonDrop then
                f.dungeonDrop:SetValue(nil)
            end
            local d = S.selDate or { S.viewYear, S.viewMonth, 1 }
            f.date = { d[1], d[2], d[3] }
            f.hour:SetText("20")
            f.min:SetText("00")
            f.noteBox:SetText("")
            if f.invKaderCheck then
                f.invKaderCheck:SetChecked(true)
            end
            if f.invTeamCheck then
                f.invTeamCheck:SetChecked(false)
            end
        end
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
    if not S.inviteDialog then
        S.inviteDialog = CreateFrame("Frame", "AeternumPlannerInvite", UIParent)
        local f = S.inviteDialog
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
        f.title = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        f.title:SetPoint("TOP", f, "TOP", 0, -14)
        f.title:SetText("Spieler zusätzlich einladen")
        ns.UI:SetActiveColor(f.title)
        f.info = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        f.info:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -44)
        f.info:SetWidth(340)
        f.info:SetJustifyH("LEFT")
        f.info:SetTextColor(0.72, 0.77, 0.63)
        f.info:SetText("Für Spieler mit anderem Gildenrang. Sie bekommen dann die Einladung zum Raid.")
        f.box = MakeInput(f, 200, false, 24)
        f.box:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -92)
        f.add = MakeButton(f, "Einladen", 90, 24)
        f.add:SetPoint("LEFT", f.box, "RIGHT", 10, 0)
        f.msg = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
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
    S.inviteDialog.raidId = raid.id
    S.inviteDialog.msg:SetText("")
    S.inviteDialog.box:SetText("")
    S.inviteDialog:Show()
end

-- Externen Spieler (nicht in der Gilde / ohne Addon) ins Roster eintragen
local function OpenExternal(raid)
    if not S.extDialog then
        S.extDialog = CreateFrame("Frame", "AeternumPlannerExternal", UIParent)
        local f = S.extDialog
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
        f.title = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        f.title:SetPoint("TOP", f, "TOP", 0, -14)
        f.title:SetText("Externen Spieler hinzufügen")
        ns.UI:SetActiveColor(f.title)
        f.info = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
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
        f.msg = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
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
    S.extDialog.raidId = raid.id
    S.extDialog.msg:SetText("")
    S.extDialog.box:SetText("")
    S.extDialog.role = "D"
    S.extDialog.ShowRole()
    S.extDialog:Show()
end

local function RefreshCalendar()
    if not S.rootFrame then
        return
    end
    S.monthLabel:SetText(string.format("%s %d", K.MONTHS[S.viewMonth], S.viewYear))
    local byDay = RaidsByDay()
    local own = OwnName()
    local first = Weekday(S.viewYear, S.viewMonth, 1)
    local prevM, prevY = S.viewMonth - 1, S.viewYear
    if prevM < 1 then
        prevM, prevY = 12, S.viewYear - 1
    end
    local nextM, nextY = S.viewMonth + 1, S.viewYear
    if nextM > 12 then
        nextM, nextY = 1, S.viewYear + 1
    end
    local prevDays = DaysInMonth(prevY, prevM)
    local curDays = DaysInMonth(S.viewYear, S.viewMonth)
    local today = Parts(Now())
    local pastCutoff = Now() - (K.ACTIVE_GRACE or 0)
    for i = 1, 42 do
        local cell = S.cells[i]
        local offset = i - first + 1 -- Tag im angezeigten Monat
        local y, m, d, other
        if offset < 1 then
            y, m, d, other = prevY, prevM, prevDays + offset, true
        elseif offset > curDays then
            y, m, d, other = nextY, nextM, offset - curDays, true
        else
            y, m, d, other = S.viewYear, S.viewMonth, offset, false
        end
        cell.date = { y, m, d }
        cell.num:SetText(tostring(d))
        cell.num:SetTextColor(other and 0.40 or 0.85, other and 0.43 or 0.87, other and 0.40 or 0.80)
        local isToday = today.year == y and today.month == m and today.day == d
        local isSel = S.selDate and S.selDate[1] == y and S.selDate[2] == m and S.selDate[3] == d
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
                if r.ts < pastCutoff then
                    fs:SetTextColor(0.48, 0.50, 0.47)
                    if r.st == "C" then
                        text = text .. " (aus)"
                    end
                elseif r.st == "C" then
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

K.CARD_H = 74
K.CARD_GAP = 6
K.ROW_H = 18
S.pickRoles = {}  -- gewählte Rolle je Raid
S.needRole = {}   -- Raid-Id -> Hinweis "Rolle wählen" anzeigen

local function ColorCode(r, g, b)
    return string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

local function ShortDate(ts)
    local t = Parts(ts)
    return string.format("%s %02d.%02d. %s", K.WEEKDAYS[Weekday(t.year, t.month, t.day)], t.day, t.month, TimeStr(ts))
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
    return S.pickRoles[raid.id] or (su and (su.s == "Y" or su.s == "V") and su.r) or DefaultRole()
end

RP.RoleFor = RoleFor

local function SelectRaid(id)
    S.selRaidId = id
    local raid = Raids()[id]
    if raid then
        local t = Parts(raid.ts)
        S.selDate = { t.year, t.month, t.day }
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
        S.needRole[raid.id] = true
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
        S.needRole[raid.id] = true
        RefreshAll()
    end
end

local function DoWait(raid)
    local role = RoleFor(raid)
    if role then
        RP.SelfWait(raid, role)
    else
        S.needRole[raid.id] = true
        RefreshAll()
    end
end

local function GetCard(i)
    local card = board.cards[i]
    if card then
        return card
    end
    card = CreateFrame("Frame", nil, board.child)
    card:SetHeight(K.CARD_H)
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

    card.when = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    card.when:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -7)
    card.when:SetJustifyH("RIGHT")
    card.title = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    card.title:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -4)
    card.title:SetPoint("TOPRIGHT", card.when, "TOPLEFT", -8, 0)
    card.title:SetJustifyH("LEFT")
    card.title:SetWordWrap(false)
    card.roles = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    card.roles:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -24)
    card.roles:SetJustifyH("LEFT")
    card.lists = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    card.lists:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -27)
    card.lists:SetJustifyH("RIGHT")
    card.classes = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    card.classes:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -43)
    card.classes:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -43)
    card.classes:SetHeight(12)
    card.classes:SetJustifyH("LEFT")
    card.classes:SetWordWrap(false)
    card.me = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    card.me:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -56)
    card.me:SetJustifyH("LEFT")
    card.me:SetWordWrap(false)

    card.me:SetPoint("RIGHT", card, "RIGHT", -10, 0)
    card.keyWarn = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    card.keyWarn:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -56)
    card.keyWarn:SetJustifyH("RIGHT")
    card.keyWarn:SetWordWrap(false)
    card.keyWarn:Hide()

    -- Hervorgehobene BiS-Gear-Box unten in der Raid-Ankündigung (nur bei Treffern sichtbar)
    card.bisBox = CreateFrame("Button", nil, card)
    card.bisBox:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -(K.CARD_H - 2))
    card.bisBox:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -(K.CARD_H - 2))
    card.bisBox:RegisterForClicks("LeftButtonUp")
    card.bisBg = card.bisBox:CreateTexture(nil, "BACKGROUND")
    card.bisBg:SetTexture(WHITE)
    card.bisBg:SetVertexColor(0.10, 0.13, 0.15, 0.96)
    card.bisBg:SetAllPoints(card.bisBox)
    card.bisAccent = card.bisBox:CreateTexture(nil, "BORDER")
    card.bisAccent:SetTexture(WHITE)
    card.bisAccent:SetVertexColor(0.95, 0.78, 0.28, 1)
    card.bisAccent:SetWidth(2)
    card.bisAccent:SetPoint("TOPLEFT")
    card.bisAccent:SetPoint("BOTTOMLEFT")
    card.bisTop = card.bisBox:CreateTexture(nil, "BORDER")
    card.bisTop:SetTexture(WHITE)
    card.bisTop:SetVertexColor(0.95, 0.78, 0.28, 0.35)
    card.bisTop:SetHeight(1)
    card.bisTop:SetPoint("TOPLEFT")
    card.bisTop:SetPoint("TOPRIGHT")
    card.bisTitle = card.bisBox:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    card.bisTitle:SetPoint("TOPLEFT", card.bisBox, "TOPLEFT", 8, -4)
    card.bisTitle:SetPoint("TOPRIGHT", card.bisBox, "TOPRIGHT", -8, -4)
    card.bisTitle:SetJustifyH("LEFT")
    card.bisTitle:SetWordWrap(false)
    card.bisChips = {}
    card.GetBisChip = function(j)
        local chip = card.bisChips[j]
        if chip then
            return chip
        end
        chip = CreateFrame("Button", nil, card.bisBox)
        chip:SetHeight(18)
        chip:RegisterForClicks("LeftButtonUp")
        local chl = chip:CreateTexture(nil, "HIGHLIGHT")
        chl:SetTexture(WHITE)
        chl:SetVertexColor(1, 0.82, 0.30, 0.14)
        chl:SetAllPoints(chip)
        chip.icon = chip:CreateTexture(nil, "ARTWORK")
        chip.icon:SetSize(14, 14)
        chip.icon:SetPoint("LEFT", chip, "LEFT", 2, 0)
        chip.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        chip.text = chip:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        chip.text:SetPoint("LEFT", chip.icon, "RIGHT", 4, 0)
        chip.text:SetJustifyH("LEFT")
        chip.text:SetWordWrap(false)
        chip:SetScript("OnEnter", function(self)
            local it = self.item
            if not it or not GameTooltip then
                return
            end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local ok = pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. tostring(it.id))
            if not ok or GameTooltip:NumLines() == 0 then
                GameTooltip:ClearLines()
                GameTooltip:AddLine(it.name or ("Item #" .. tostring(it.id)), 1, 0.82, 0.30)
            end
            GameTooltip:AddLine(" ")
            local left = (it.slotLabel or "") .. (it.rank == 1 and " · BiS #1" or " · Alternative")
            GameTooltip:AddDoubleLine(left, it.boss or "", 1, 0.82, 0.30, 0.85, 0.88, 0.82)
            GameTooltip:AddLine("Klick: Item-Tooltip öffnen · Shift-Klick: In Chat verlinken", 0.55, 0.59, 0.50)
            GameTooltip:Show()
        end)
        chip:SetScript("OnLeave", function()
            if GameTooltip then
                GameTooltip:Hide()
            end
        end)
        chip:SetScript("OnClick", function(self)
            local it = self.item
            if not it then
                return
            end
            local link
            if C_Item and type(C_Item.GetItemInfo) == "function" then
                local _, l = C_Item.GetItemInfo(it.id)
                link = l
            end
            if type(link) ~= "string" and type(GetItemInfo) == "function" then
                local _, l = GetItemInfo(it.id)
                link = l
            end
            if type(link) ~= "string" then
                link = string.format("%s|Hitem:%d::::::::60:::::|h[%s]|h|r", self.qc or "|cffe6eadc", it.id, it.name or ("Item #" .. tostring(it.id)))
            end
            if type(IsShiftKeyDown) == "function" and IsShiftKeyDown() and type(ChatEdit_InsertLink) == "function" then
                ChatEdit_InsertLink(link)
            elseif type(SetItemRef) == "function" then
                pcall(SetItemRef, "item:" .. tostring(it.id), link, "LeftButton")
            elseif ItemRefTooltip then
                ItemRefTooltip:SetOwner(UIParent, "ANCHOR_PRESERVE")
                pcall(ItemRefTooltip.SetHyperlink, ItemRefTooltip, "item:" .. tostring(it.id))
                ItemRefTooltip:Show()
            end
        end)
        card.bisChips[j] = chip
        return chip
    end
    card.bisBox:SetScript("OnClick", function()
        if card.raidId then
            SelectRaid(card.raidId)
        end
    end)
    card.bisBox:SetScript("OnEnter", function(self)
        local bis = card.bisData
        if not bis or not bis.items or #bis.items == 0 or not GameTooltip then
            return
        end
        local qColors = { [2] = "|cff1eff00", [3] = "|cff0070dd", [4] = "|cffa335ee", [5] = "|cffff8000" }
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("BiS-Gear – " .. (bis.specLabel or ""), 1, 0.82, 0.30)
        for _, it in ipairs(bis.items) do
            local qc = qColors[it.qual] or "|cffe6eadc"
            local right = (it.slotLabel or "") .. (it.boss and it.boss ~= "" and (" · " .. it.boss) or "") .. (it.rank == 1 and " · BiS #1" or " · Alt.")
            GameTooltip:AddDoubleLine(qc .. (it.name or "") .. "|r", right, 1, 1, 1, 0.65, 0.68, 0.62)
        end
        GameTooltip:AddLine("Nicht angelegt · Klick öffnet Raid-Details", 0.55, 0.59, 0.50, true)
        GameTooltip:Show()
    end)
    card.bisBox:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    card.bisBox:Hide()

    board.cards[i] = card
    return card
end

-- Detailansicht eines Termins (ersetzt die Kartenliste) ----------------------------------------

K.SLOT_H = 21
local GROUP_GAP = 8
K.GROUP_HEAD = 18
K.BAR_H = 84
S.slotFrames = {}   -- Roster-Felder: 1..n Plätze, danach "nicht eingeteilt"
S.groupFrames = {}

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

-- Eigene Fenster für die Listen unter dem Roster (P nicht eingeteilt, V vorläufig, W Warteliste, N abgelehnt, K Raidkader ohne Addon)
local LW = { wins = {}, slots = {}, order = { "P", "V", "W", "N", "K" } }
local function GetListRow(index)
    local row = detail.rows[index]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, detail.body)
    row:SetHeight(K.ROW_H)
    row:RegisterForClicks("RightButtonUp")
    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" and detail.canManage and self.menuName then
            RP.ShowMemberMenu(SelectedRaid(), self.menuName)
        end
    end)
    row.text = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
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

-- Eigene Fenster für die Listen unter dem Roster: P nicht eingeteilt, V vorläufig, W Warteliste, N abgelehnt, K Raidkader
LW.info = {
    P = { title = "Nicht eingeteilt", color = { 0.72, 0.77, 0.63 }, hint = "Spieler per Drag & Drop ins Roster ziehen oder aus dem Roster hierher." },
    V = { title = "Vorläufig", color = { 0.45, 0.72, 0.95 }, hint = "Hierher ziehen = vorläufig. Zum Einteilen erst nach „Nicht eingeteilt“ ziehen (oder Rechtsklick), dann ins Roster." },
    W = { title = "Warteliste", color = { 0.95, 0.65, 0.30 }, hint = "Hierher ziehen = Warteliste. Zum Einteilen erst nach „Nicht eingeteilt“ ziehen (oder Rechtsklick), dann ins Roster." },
    N = { title = "Abgelehnt", color = { 0.60, 0.60, 0.58 }, hint = "Hierher ziehen = abgelehnt. Zum Einteilen erst nach „Nicht eingeteilt“ ziehen (oder Rechtsklick), dann ins Roster." },
    K = { title = "Raidkader", color = { 0.62, 0.78, 0.62 }, hint = "Alle Raid-Kader-Mitglieder ohne bisherigen Status. Zum Aufnehmen nach „Nicht eingeteilt“ oder direkt auf einen Raid-Platz ziehen (oder Rechtsklick)." },
}

local function DropTarget()
    for _, key in ipairs(LW.order) do
        if key ~= "K" then
            local w = LW.wins[key]
            if w and w:IsShown() and Over(w) then
                return "list", key
            end
        end
    end
    if not Over(detail.scroll) then
        return nil
    end
    for _, sf in ipairs(S.slotFrames) do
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
    if not detail.canManage or not self.name or S.dragState then
        return
    end
    S.dragState = { name = self.name, from = self.fromKind }
    local r, g, b = ClassColorOf(ns:GetRoster(30), self.name)
    detail.ghost.text:SetText(RoleIconText(self.role or "D", 16) .. " " .. ColorCode(r, g, b) .. self.name .. "|r")
    detail.ghost:Show()
end

local function StopDrag()
    local d = S.dragState
    S.dragState = nil
    detail.ghost:Hide()
    for _, sf in ipairs(S.slotFrames) do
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
    local fromList = d.from and d.from ~= "P" -- aus Vorläufig/Warteliste/Abgelehnt/Raidkader gezogen
    if kind == "list" then
        if target == "K" then
            return
        elseif target == "P" then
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
        elseif d.from == "K" then
            RP.SetStatus(raid, d.name, "Y", target)
        end
    elseif kind == "wait" then
        RP.SetStatus(raid, d.name, "W")
    end
end

local function RequiredKeyFor(raid)
    if not raid or KindOf(raid) == "G" then
        return nil
    end
    if not (ns.Keys and type(ns.Keys.GetRequiredPersonalKey) == "function") then
        return nil
    end
    return ns.Keys:GetRequiredPersonalKey(raid.title)
end

local function CountMissingKeys(raid, roles)
    local reqKey = RequiredKeyFor(raid)
    if not reqKey or not (ns.Keys and type(ns.Keys.GetPersonalKeyStatus) == "function") then
        return nil, 0, 0, 0
    end
    local missing, unknown, total = 0, 0, 0
    if roles then
        for _, role in ipairs(ROLE_ORDER) do
            local list = roles[role]
            if list then
                for _, name in ipairs(list) do
                    total = total + 1
                    local ks = ns.Keys:GetPersonalKeyStatus(name, reqKey.key)
                    if ks == "missing" then
                        missing = missing + 1
                    elseif ks == "unknown" then
                        unknown = unknown + 1
                    end
                end
            end
        end
    end
    return reqKey, missing, unknown, total
end

local function NewSlot(parent)
    local sf = CreateFrame("Button", nil, parent)
    sf:SetHeight(K.SLOT_H - 2)
    sf:RegisterForDrag("LeftButton")
    sf.bg = sf:CreateTexture(nil, "BACKGROUND")
    sf.bg:SetTexture(WHITE)
    sf.bg:SetAllPoints(sf)
    sf.icon = sf:CreateTexture(nil, "ARTWORK")
    sf.icon:SetSize(16, 16)
    sf.icon:SetPoint("LEFT", sf, "LEFT", 6, 0)
    sf.text = sf:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    sf.text:SetPoint("LEFT", sf.icon, "RIGHT", 6, 0)
    sf.text:SetPoint("RIGHT", sf, "RIGHT", -18, 0)
    sf.text:SetJustifyH("LEFT")
    sf.text:SetWordWrap(false)
    sf.dot = sf:CreateTexture(nil, "ARTWORK")
    sf.dot:SetTexture(WHITE)
    sf.dot:SetSize(8, 8)
    sf.dot:SetPoint("RIGHT", sf, "RIGHT", -6, 0)
    sf.dot:Hide()
    sf.keyWarn = CreateFrame("Frame", nil, sf)
    sf.keyWarn:SetSize(14, 14)
    sf.keyWarn:SetPoint("RIGHT", sf, "RIGHT", -5, 0)
    sf.keyIcon = sf.keyWarn:CreateTexture(nil, "ARTWORK")
    sf.keyIcon:SetAllPoints(sf.keyWarn)
    sf.keyIcon:SetTexture(ns.Keys and ns.Keys.ICON_KEY or "Interface\\Icons\\INV_Misc_Key_14")
    sf.keyIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    sf.keySlashBg = sf.keyWarn:CreateTexture(nil, "OVERLAY", nil, 1)
    sf.keySlashBg:SetSize(18, 4)
    sf.keySlashBg:SetTexture(WHITE)
    sf.keySlashBg:SetPoint("CENTER", sf.keyWarn, "CENTER", 0, 0)
    sf.keySlashBg:SetVertexColor(0, 0, 0, 0.80)
    sf.keySlash = sf.keyWarn:CreateTexture(nil, "OVERLAY", nil, 2)
    sf.keySlash:SetSize(18, 2)
    sf.keySlash:SetTexture(WHITE)
    sf.keySlash:SetPoint("CENTER", sf.keyWarn, "CENTER", 0, 0)
    local rotOk = pcall(sf.keySlash.SetRotation, sf.keySlash, math.rad(45))
    if rotOk then
        pcall(sf.keySlashBg.SetRotation, sf.keySlashBg, math.rad(45))
    else
        sf.keySlashBg:Hide()
        sf.keySlash:SetSize(14, 14)
        sf.keySlash:SetTexture("Interface\\RaidFrame\\ReadyCheck-NotReady")
    end
    sf.keyWarn:Hide()
    sf:SetScript("OnEnter", function(self)
        if (self.state or self.ext or self.keyStatus == "missing" or self.keyStatus == "unknown") and GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            GameTooltip:AddLine(self.name or "", 1, 0.82, 0.30)
            if self.ext then
                GameTooltip:AddLine("Externer Spieler (nicht angemeldet)", 0.9, 0.9, 0.9, true)
            end
            if self.state then
                GameTooltip:AddLine(self.state == "in" and "In deiner Gruppe" or (self.state == "pending" and "Eingeladen, noch nicht beigetreten" or (self.state == "missing" and "Nicht gefunden: nicht online oder Name falsch geschrieben" or "Nicht in deiner Gruppe")), 0.9, 0.9, 0.9, true)
            end
            if self.reqKey then
                if self.keyStatus == "missing" then
                    GameTooltip:AddLine("Fehlt: " .. self.reqKey.name, 0.95, 0.35, 0.32, true)
                    GameTooltip:AddLine(self.reqKeyKind == "D" and "Schlüssel muss noch bis Dungeonbeginn erhalten werden." or "Schlüssel muss noch bis Raidbeginn erhalten werden.", 0.95, 0.78, 0.45, true)
                elseif self.keyStatus == "unknown" then
                    GameTooltip:AddLine(self.reqKey.name .. ": Status unbekannt", 0.95, 0.72, 0.30, true)
                    GameTooltip:AddLine("Keine Schlüsseldaten synchronisiert (kein Addon oder veraltete Version) – bis Beginn prüfen.", 0.75, 0.78, 0.70, true)
                elseif self.keyStatus == "have" then
                    GameTooltip:AddLine(self.reqKey.name .. ": vorhanden", 0.45, 0.90, 0.45, true)
                end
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
    local sf = S.slotFrames[i]
    if not sf then
        sf = NewSlot(detail.body)
        S.slotFrames[i] = sf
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
        local raid = SelectedRaid()
        local reqKey = RequiredKeyFor(raid)
        if reqKey and ns.Keys and type(ns.Keys.GetPersonalKeyStatus) == "function" then
            local ks = ns.Keys:GetPersonalKeyStatus(p.name, reqKey.key)
            sf.reqKey, sf.reqKeyKind, sf.keyStatus = reqKey, KindOf(raid), ks
            if ks == "missing" then
                pcall(sf.keyIcon.SetDesaturated, sf.keyIcon, true)
                sf.keyIcon:SetVertexColor(0.85, 0.85, 0.85, 0.95)
                sf.keySlash:SetVertexColor(0.95, 0.24, 0.22, 1)
                sf.keyWarn:SetAlpha(1)
                sf.keyWarn:Show()
            elseif ks == "unknown" then
                pcall(sf.keyIcon.SetDesaturated, sf.keyIcon, true)
                sf.keyIcon:SetVertexColor(0.72, 0.72, 0.72, 0.82)
                sf.keySlash:SetVertexColor(0.95, 0.68, 0.24, 0.92)
                sf.keyWarn:SetAlpha(0.85)
                sf.keyWarn:Show()
            else
                sf.keyWarn:Hide()
            end
        else
            sf.reqKey, sf.reqKeyKind, sf.keyStatus = nil, nil, nil
            sf.keyWarn:Hide()
        end
        local dotShown = sf.dot:IsShown()
        local keyShown = sf.keyWarn:IsShown()
        if keyShown then
            sf.keyWarn:ClearAllPoints()
            sf.keyWarn:SetPoint("RIGHT", sf, "RIGHT", dotShown and -18 or -5, 0)
        end
        sf.text:ClearAllPoints()
        sf.text:SetPoint("LEFT", sf.icon, "RIGHT", 6, 0)
        local rightPad = (dotShown and keyShown and -35) or (keyShown and -22) or (dotShown and -18) or -6
        sf.text:SetPoint("RIGHT", sf, "RIGHT", rightPad, 0)
    else
        sf.state = nil
        sf.ext = nil
        sf.reqKey, sf.reqKeyKind, sf.keyStatus = nil, nil, nil
        sf.dot:Hide()
        sf.keyWarn:Hide()
        sf.name, sf.role = nil, nil
        sf.icon:Hide()
        sf.text:ClearAllPoints()
        sf.text:SetPoint("LEFT", sf.icon, "RIGHT", 6, 0)
        sf.text:SetPoint("RIGHT", sf, "RIGHT", -6, 0)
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
    if S.rootFrame then
        f:SetPoint("TOPLEFT", S.rootFrame, "TOPRIGHT", 10 + k * 24, -k * 24)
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
    local kind = KindOf(SelectedRaid())
    local keys = {}
    for _, key in ipairs(LW.order) do
        if key ~= "K" or kind == "R" then
            keys[#keys + 1] = key
        end
    end
    local anyClosed = false
    for _, key in ipairs(keys) do
        if not LW.Open(key) then
            anyClosed = true
        end
    end
    for _, key in ipairs(keys) do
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
    f.title = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -14)
    f.title:SetTextColor(c[1], c[2], c[3])
    f.hint = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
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
    f.empty = f.content:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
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
    if S.rootFrame and type(S.rootFrame.HookScript) == "function" then
        S.rootFrame:HookScript("OnHide", function()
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
    f.hint:SetText(detail.canManage and LW.info[key].hint or "Nur Ansicht (Verschieben und Einteilen nur für Verwalter).")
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
        FillSlot(sf, p, 0, 2 + col * (colW + 6), 2 + row * K.SLOT_H, colW, roster, f.content)
    end
    for i = n + 1, #slots do
        slots[i]:Hide()
        slots[i].name = nil
        slots[i].state = nil
        slots[i].keyStatus = nil
        slots[i].reqKey = nil
        slots[i].reqKeyKind = nil
        slots[i].keyWarn:Hide()
    end
    f.content:SetHeight(math.max(30, math.ceil(n / cols) * K.SLOT_H + 8))
end

-- Namen einer Liste als Spielerdatensätze (Rolle für das Symbol)
function LW.PlayersOf(raid, names)
    local out = {}
    for _, name in ipairs(names) do
        local su = raid.su[name]
        local ex = (not su) and raid.ex and raid.ex[name] or nil
        out[#out + 1] = { name = name, role = (su and su.r) or (ex and ex.r) or MemberDefaultRole(name), ext = ex and true or nil }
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
        row.text:SetPoint("LEFT", row, "LEFT", tog and 36 or 12, 0)
        row.tog:SetShown(tog ~= nil)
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
        y = y + K.ROW_H
    end

    local slotsUsed = 0
    local function UseSlot()
        slotsUsed = slotsUsed + 1
        return GetSlot(slotsUsed)
    end
    for _, g in ipairs(S.groupFrames) do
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
        local gh = K.GROUP_HEAD + 5 * K.SLOT_H + 4
        for gi = 1, groups do
            local g = S.groupFrames[gi]
            if not g then
                g = CreateFrame("Frame", nil, body)
                g.bg = g:CreateTexture(nil, "BACKGROUND")
                g.bg:SetTexture(WHITE)
                g.bg:SetVertexColor(0.12, 0.15, 0.14, 1)
                g.bg:SetAllPoints(g)
                g.title = g:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
                g.title:SetPoint("TOPLEFT", g, "TOPLEFT", 8, -6)
                g.title:SetTextColor(0.72, 0.77, 0.63)
                S.groupFrames[gi] = g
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
                FillSlot(UseSlot(), L.slotOf[slot], slot, gx + 4, gy + K.GROUP_HEAD + (k - 1) * K.SLOT_H, gw - 8, roster)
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
            y = y + K.ROW_H
            local cols = math.max(1, math.min(4, math.floor((width + GROUP_GAP) / (150 + GROUP_GAP))))
            local cw = math.min(210, math.floor((width - GROUP_GAP * (cols - 1)) / cols))
            local poolRows = winP and 0 or math.ceil(#L.pool / cols)
            detail.poolZone:ClearAllPoints()
            detail.poolZone:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -zoneTop)
            detail.poolZone:SetPoint("RIGHT", body, "RIGHT", 0, 0)
            detail.poolZone:SetHeight(K.ROW_H + (winP and 0 or math.max(1, poolRows) * K.SLOT_H) + 4)
            detail.poolZone:Show()
            detail.poolTog:SetShown(canManage)
            detail.poolText:ClearAllPoints()
            detail.poolText:SetPoint("TOPLEFT", detail.poolZone, "TOPLEFT", canManage and 36 or 12, -3)
            detail.poolText:SetText(string.format("Nicht eingeteilt (%d)", #L.pool))
            if not winP then
                for i, p in ipairs(L.pool) do
                    local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
                    FillSlot(UseSlot(), p, 0, col * (cw + GROUP_GAP) + 4, y + row * K.SLOT_H, cw - 8, roster)
                end
            end
            y = y + (winP and 4 or (math.max(1, poolRows) * K.SLOT_H + 8))
        end
    end

    -- Vorläufig Angemeldete (zählen nicht in die Einteilung)
    tentative = tentative or {}
    y = y + 6
    if LW.Open("V") then
        LW.Fill("V", LW.PlayersOf(raid, tentative), roster)
    end
    AddRow(string.format("Vorläufig (%d)", #tentative), 0.45, 0.72, 0.95, nil, nil, kind ~= "G" and "V" or nil)
    if kind == "G" then
        for _, name in ipairs(tentative) do
            local r, g, b = ClassColorOf(roster, name)
            AddRow("   " .. name .. ExtMark(raid, name), r, g, b, name, true)
        end
    end

    -- Warteliste (hierhin ziehen = auf die Warteliste setzen) und Abgelehnt
    y = y + 6
    local waitTop = y
    if LW.Open("W") then
        LW.Fill("W", LW.PlayersOf(raid, wait), roster)
    end
    AddRow(string.format("Warteliste (%d)", #wait), 0.95, 0.65, 0.30, nil, nil, kind ~= "G" and "W" or nil)
    if kind == "G" then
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
    if LW.Open("N") then
        LW.Fill("N", LW.PlayersOf(raid, declined), roster)
    end
    AddRow(string.format("Abgelehnt (%d)", #declined), 0.60, 0.60, 0.58, nil, nil, kind ~= "G" and "N" or nil)
    if kind == "G" then
        for _, name in ipairs(declined) do
            AddRow("   " .. name .. ExtMark(raid, name), 0.60, 0.60, 0.58, name)
        end
    end

    -- Raidkader ohne bekanntes Addon (nur per Doppelpfeil-Fenster; Verschieben/Aufnehmen nur für Verwalter)
    if kind == "R" then
        y = y + 6
        local kader = KaderNoAddon(raid, roster)
        if LW.Open("K") then
            LW.Fill("K", LW.PlayersOf(raid, kader), roster)
        end
        AddRow(string.format("Raidkader (%d)", #kader), 0.62, 0.78, 0.62, nil, nil, "K")
    elseif LW.wins["K"] and LW.wins["K"]:IsShown() then
        LW.wins["K"]:Hide()
    end
    for i = rowsUsed + 1, #detail.rows do
        detail.rows[i]:Hide()
    end
    for i = slotsUsed + 1, #S.slotFrames do
        S.slotFrames[i]:Hide()
        S.slotFrames[i].name = nil
        S.slotFrames[i].keyStatus = nil
        S.slotFrames[i].reqKey = nil
        S.slotFrames[i].reqKeyKind = nil
        S.slotFrames[i].keyWarn:Hide()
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
    dv.allBtn:SetShown(kind ~= "G")
    local dvSuffix = raid.st == "C" and "  |cffd96660AUSGESETZT|r" or (raid.ts < Now() and "  |cff80e680LÄUFT|r" or "")
    dv.title:SetText(raid.title .. dvSuffix)
    dv.when:SetText(DateStr(raid.ts))
    dv.by:SetText("Erstellt von " .. (raid.by or "?"))
    local infoText = raid.note or ""
    local reqKey, missCount, unkCount, totalConfirmed = CountMissingKeys(raid, roles)
    if reqKey then
        local keyNote
        if missCount > 0 or unkCount > 0 then
            local kParts = {}
            if missCount > 0 then
                kParts[#kParts + 1] = string.format("|cfff25c54%s fehlt: %d|r", reqKey.name, missCount)
            end
            if unkCount > 0 then
                kParts[#kParts + 1] = string.format("|cfff2b34dUnbestätigt: %d|r", unkCount)
            end
            keyNote = table.concat(kParts, " · ")
        elseif totalConfirmed > 0 then
            keyNote = "|cff73e673" .. reqKey.name .. ": alle vorhanden|r"
        end
        if keyNote then
            infoText = infoText ~= "" and (infoText .. "  ·  " .. keyNote) or keyNote
        end
    end
    dv.info:SetText(infoText)
    if S.needRole[raid.id] and canRespond and not RoleFor(raid) then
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

-- Nächster EU-Raid-Reset (Mittwoch 05:00 Uhr), bevorzugt über C_DateAndTime.GetSecondsUntilWeeklyReset()
local function WeeklyResetTs()
    local now = Now()
    if type(C_DateAndTime) == "table" and type(C_DateAndTime.GetSecondsUntilWeeklyReset) == "function" then
        local ok, sec = pcall(C_DateAndTime.GetSecondsUntilWeeklyReset)
        if ok and type(sec) == "number" and sec > 0 then
            return now + sec
        end
    end
    local t = Parts(now)
    -- Weekday(): 1=Mo, 2=Di, 3=Mi, ..., 7=So
    local wd = Weekday(t.year, t.month, t.day)
    local daysAhead = (3 - wd) % 7
    if daysAhead == 0 and t.hour >= 5 then
        daysAhead = 7
    end
    return time({ year = t.year, month = t.month, day = t.day + daysAhead, hour = 5, min = 0, sec = 0 })
end

-- Filter der Liste: Terminart der Ansicht, gewählter Raid/Dungeon, Raid-Leiter, Zeitraum, "nur meine" (nur Nicht-Raids)
local function RaidMatches(r, kind)
    if KindOf(r) ~= kind then
        return false
    end
    local key = board.filter[kind]
    if key then
        if kind == "R" then
            local def = ns.Raids and ns.Raids:Get(key)
            if not def or (r.title ~= Clean(def.de or def.name, K.TITLE_MAX) and r.title ~= Clean(def.name, K.TITLE_MAX)) then
                return false
            end
        elseif kind == "D" then
            local d = ns.Dungeons and ns.Dungeons:Get(key)
            if not d or Clean(ns.Dungeons:DisplayName(d), K.TITLE_MAX) ~= r.title then
                return false
            end
        end
    end
    if kind == "R" then
        if board.leaderFilter and r.by ~= board.leaderFilter then
            return false
        end
        if board.raidWeek and r.ts > WeeklyResetTs() then
            return false
        end
        if board.next10Days and r.ts > Now() + 10 * 86400 then
            return false
        end
    elseif board.onlyMine then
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
    local cutoff = Now() - (K.ACTIVE_GRACE or 0)
    for _, r in pairs(Raids()) do
        if r.st ~= "D" and r.ts >= cutoff and (kind == nil or RaidMatches(r, kind)) then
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
    local cutoff = Now() - (K.ACTIVE_GRACE or 0)
    for _, r in pairs(Raids()) do
        if r.st ~= "D" and r.ts >= cutoff then
            local k = KindOf(r)
            counts[k] = counts[k] + 1
        end
    end
    return counts
end

local function RefreshDetail()
    if not S.rootFrame then
        return
    end
    local own = OwnName()
    local member = IsMember(own)
    detail.newBtn:SetShown(member)

    local all = UpcomingRaids(S.mode)
    board.empty:SetShown(#all == 0)
    board.count:SetText(string.format("%d %s", #all, #all == 1 and "Termin" or "Termine"))
    board.mineBtn:SetLook(board.onlyMine and "active" or "plain")
    board.mineBtn:SetShown(S.mode ~= "R" and (CountsByKind()[S.mode] or 0) > 0) -- in Raids ersetzt durch eigene Filterleiste
    local hasFilter = board.filter[S.mode] ~= nil
        or (S.mode == "R" and (board.leaderFilter ~= nil or board.raidWeek or board.next10Days))
        or (S.mode ~= "R" and board.onlyMine)
    if #all == 0 then
        board.empty:SetText(hasFilter and "Keine Termine für diesen Filter." or (member and "Keine Termine vorhanden.\nMit „Neuer Termin“ einen Termin anlegen." or "Keine Termine vorhanden."))
    end

    local width = board.scroll:GetWidth()
    if type(width) ~= "number" or width < 100 then
        width = 340
    end
    board.child:SetWidth(width)
    local roster = ns:GetRoster(30)
    local ownClassTok = nil
    if type(UnitClass) == "function" then
        _, ownClassTok = UnitClass("player")
    end
    local ownCr, ownCg, ownCb = 0.95, 0.78, 0.28
    if ns.GetClassColor and ownClassTok then
        ownCr, ownCg, ownCb = ns:GetClassColor(ownClassTok, nil, ownCr, ownCg, ownCb)
    end
    local ownClassHex = ColorCode(ownCr, ownCg, ownCb)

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
        if KindOf(raid) == "R" and type(raid.by) == "string" and raid.by ~= "" then
            local lr, lg, lb = ClassColorOf(roster, raid.by)
            title = title .. "  |cff8a9080/|r  " .. ColorCode(lr, lg, lb) .. raid.by .. "|r"
        end
        if raid.st == "C" then
            title = title .. "  |cffd96660AUSGESETZT|r"
        elseif raid.ts < Now() then
            title = title .. "  |cff80e680LÄUFT|r"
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

        if S.needRole[raid.id] and canRespond and not RoleFor(raid) then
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

        local reqKey, missCount, unkCount = CountMissingKeys(raid, roles)
        card.me:ClearAllPoints()
        card.me:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -56)
        if reqKey and (missCount > 0 or unkCount > 0) then
            if missCount > 0 and unkCount > 0 then
                card.keyWarn:SetText(string.format("|cfff25c54%s fehlt: %d|r |cfff2b34d(+%d ?)|r", reqKey.name, missCount, unkCount))
            elseif missCount > 0 then
                card.keyWarn:SetText(string.format("|cfff25c54%s fehlt: %d|r", reqKey.name, missCount))
            else
                card.keyWarn:SetText(string.format("|cfff2b34d%s unbestätigt: %d|r", reqKey.name, unkCount))
            end
            card.keyWarn:Show()
            card.me:SetPoint("RIGHT", card.keyWarn, "LEFT", -8, 0)
        else
            card.keyWarn:Hide()
            card.me:SetPoint("RIGHT", card, "RIGHT", -10, 0)
        end

        local cardH = K.CARD_H
        local bis = (board.showBis and KindOf(raid) == "R" and ns.BiSScore and type(ns.BiSScore.GetRaidBiSDrops) == "function")
            and ns.BiSScore:GetRaidBiSDrops(raid.title) or nil
        if bis and bis.items and #bis.items > 0 then
            local qColors = { [2] = "|cff1eff00", [3] = "|cff0070dd", [4] = "|cffa335ee", [5] = "|cffff8000" }
            local availW = math.max(120, cw - 36)
            card.bisData = bis
            card.bisAccent:SetVertexColor(ownCr, ownCg, ownCb, 1)
            card.bisTop:SetVertexColor(ownCr, ownCg, ownCb, 0.35)
            card.bisTitle:SetText(ownClassHex .. "BiS-Gear|r  |cff9aa392(" .. (bis.specLabel or "") .. ")|r")
            local cx, cy = 8, 19
            for j, it in ipairs(bis.items) do
                local chip = card.GetBisChip(j)
                local qc = qColors[it.qual] or "|cffe6eadc"
                local bossSuffix = (it.boss and it.boss ~= "") and (" (" .. it.boss .. ")") or ""
                local iconTex = (type(GetItemIcon) == "function" and GetItemIcon(it.id))
                    or (C_Item and type(C_Item.GetItemIconByID) == "function" and C_Item.GetItemIconByID(it.id))
                    or "Interface\\Icons\\INV_Misc_QuestionMark"
                chip.item = it
                chip.qc = qc
                chip.icon:SetTexture(iconTex)
                chip.text:SetWidth(0)
                chip.text:SetText(qc .. it.name .. "|r|cff9aa392" .. bossSuffix .. "|r")
                local tw = chip.text:GetStringWidth() or 0
                if tw < 10 then
                    tw = #(it.name .. bossSuffix) * 6.2
                end
                local maxTextW = math.max(40, availW - 26)
                if tw > maxTextW then
                    chip.text:SetWidth(maxTextW)
                    tw = maxTextW
                end
                local chipW = math.min(availW, math.ceil(14 + 4 + tw + 8))
                if cx > 8 and (cx - 8 + chipW) > availW then
                    cx = 8
                    cy = cy + 20
                end
                chip:ClearAllPoints()
                chip:SetPoint("TOPLEFT", card.bisBox, "TOPLEFT", cx, -cy)
                chip:SetSize(chipW, 18)
                chip:Show()
                cx = cx + chipW + 10
            end
            for j = #bis.items + 1, #card.bisChips do
                card.bisChips[j]:Hide()
                card.bisChips[j].item = nil
            end
            local boxH = cy + 18 + 6
            card.bisBox:SetHeight(boxH)
            card.bisBox:Show()
            cardH = K.CARD_H + boxH + 6
        else
            card.bisData = nil
            for j = 1, #card.bisChips do
                card.bisChips[j]:Hide()
                card.bisChips[j].item = nil
            end
            card.bisBox:Hide()
        end
        card:SetHeight(cardH)
        y = y + cardH + K.CARD_GAP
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
    if not S.calView then
        return
    end
    local w, h = S.calView:GetWidth(), S.calView:GetHeight()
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
    for i, fs in ipairs(S.calView.weekdays) do
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", S.calView, "TOPLEFT", (i - 1) * cw, -34)
        fs:SetWidth(cw)
    end
    local maxLines = math.max(1, math.min(8, math.floor((ch - 22) / 13)))
    for i, cell in ipairs(S.cells) do
        local col, row = (i - 1) % 7, math.floor((i - 1) / 7)
        cell:SetSize(cw - 2, ch - 2)
        cell:ClearAllPoints()
        cell:SetPoint("TOPLEFT", S.calView, "TOPLEFT", col * cw, -top - row * ch)
        cell.maxLines = maxLines
        for _, fs in ipairs(cell.lines) do
            fs:SetWidth(cw - 10)
        end
    end
end

local function RefreshCalSyncDialog()
    local f = S.calSyncDialog
    if not f or not f:IsShown() or f.refreshing then
        return
    end
    f.refreshing = true
    local own = OwnName()
    local now = Now()
    local list = {}
    for _, r in pairs(Raids()) do
        if type(r) == "table" and r.st == "A" and type(r.ts) == "number" and r.ts > now and CanManage(r, own) then
            list[#list + 1] = r
        end
    end
    table.sort(list, function(a, b)
        if a.ts ~= b.ts then
            return a.ts < b.ts
        end
        return tostring(a.id or "") < tostring(b.id or "")
    end)

    local statuses = (RP.Cal and type(RP.Cal.GetStatuses) == "function") and RP.Cal.GetStatuses(list) or {}
    local openCount, syncedCount, foundCount = 0, 0, 0
    for i, r in ipairs(list) do
        local row = f.rows[i]
        if not row then
            row = CreateFrame("Button", nil, f.scrollChild)
            row:SetHeight(28)
            row:RegisterForClicks("LeftButtonUp")
            row.bg = row:CreateTexture(nil, "BACKGROUND")
            row.bg:SetTexture(WHITE)
            row.bg:SetAllPoints(row)
            row.hl = row:CreateTexture(nil, "HIGHLIGHT")
            row.hl:SetTexture(WHITE)
            row.hl:SetVertexColor(0.66, 0.70, 0.58, 0.16)
            row.hl:SetAllPoints(row)
            row.sep = row:CreateTexture(nil, "ARTWORK")
            row.sep:SetTexture(WHITE)
            row.sep:SetVertexColor(0.55, 0.60, 0.52, 0.22)
            row.sep:SetHeight(ns:PixelSize(row.sep))
            row.sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
            row.sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

            row.icon = row:CreateTexture(nil, "ARTWORK")
            row.icon:SetSize(16, 16)
            row.icon:SetPoint("LEFT", row, "LEFT", 6, 0)

            row.date = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
            row.date:SetPoint("LEFT", row, "LEFT", 28, 0)
            row.date:SetWidth(104)
            row.date:SetJustifyH("LEFT")
            row.date:SetWordWrap(false)

            row.kind = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
            row.kind:SetPoint("LEFT", row.date, "RIGHT", 4, 0)
            row.kind:SetWidth(70)
            row.kind:SetJustifyH("LEFT")
            row.kind:SetWordWrap(false)

            row.status = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
            row.status:SetPoint("RIGHT", row, "RIGHT", -6, 0)
            row.status:SetWidth(88)
            row.status:SetJustifyH("RIGHT")
            row.status:SetWordWrap(false)

            row.title = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            row.title:SetPoint("LEFT", row.kind, "RIGHT", 4, 0)
            row.title:SetPoint("RIGHT", row.status, "LEFT", -8, 0)
            row.title:SetJustifyH("LEFT")
            row.title:SetWordWrap(false)

            row:SetScript("OnEnter", function(self)
                local ev = self.raid
                if not ev or not GameTooltip then
                    return
                end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                GameTooltip:AddLine(ev.title or "", 1, 0.82, 0.30)
                GameTooltip:AddLine(DateStr(ev.ts), 0.90, 0.92, 0.86)
                GameTooltip:AddLine((KIND_NAME[KindOf(ev)] or "Termin") .. " · Erstellt von " .. (ev.by or "?"), 0.72, 0.77, 0.63)
                GameTooltip:AddLine(" ")
                if self.calStatus == "synced" then
                    GameTooltip:AddLine("Bereits im Ingame-Kalender abgeglichen.", 0.45, 0.90, 0.45, true)
                    GameTooltip:AddLine("Klick: Anmeldungen jetzt abgleichen.", 0.75, 0.78, 0.70, true)
                elseif self.calStatus == "found" then
                    GameTooltip:AddLine("Im Ingame-Kalender bereits vorhanden (noch nicht lokal verknüpft).", 0.50, 0.82, 0.95, true)
                    GameTooltip:AddLine("Klick: Mit Ingame-Kalender verknüpfen & Anmeldungen abgleichen.", 0.75, 0.78, 0.70, true)
                else
                    GameTooltip:AddLine("Noch nicht im Ingame-Kalender eingetragen.", 1, 0.82, 0.30, true)
                    GameTooltip:AddLine("Klick: Als Gildenereignis im WoW-Kalender eintragen.", 0.75, 0.78, 0.70, true)
                end
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", function()
                if GameTooltip then
                    GameTooltip:Hide()
                end
            end)
            row:SetScript("OnClick", function(self)
                if not self.raidId or not RP.Cal or type(RP.Cal.SyncOne) ~= "function" then
                    return
                end
                f.awaitingServer = true
                RP.Cal.SyncOne(self.raidId, function()
                    if S.calSyncDialog and S.calSyncDialog:IsShown() then
                        RefreshCalSyncDialog()
                    end
                end)
                RefreshCalSyncDialog()
            end)

            f.rows[i] = row
        end

        local calStatus = statuses[r.id] or "open"
        row.raid = r
        row.raidId = r.id
        row.calStatus = calStatus
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", f.scrollChild, "TOPLEFT", 0, -(i - 1) * 28)
        row:SetPoint("TOPRIGHT", f.scrollChild, "TOPRIGHT", 0, -(i - 1) * 28)
        row.bg:SetVertexColor(0.66, 0.70, 0.58, (i % 2 == 0) and 0.05 or 0)
        row.date:SetText(ShortDate(r.ts))
        row.date:SetTextColor(0.85, 0.87, 0.82)
        row.kind:SetText(KIND_NAME[KindOf(r)] or "")
        row.kind:SetTextColor(0.72, 0.77, 0.63)
        row.title:SetText(r.title or "")
        row.title:SetTextColor(0.93, 0.94, 0.89)

        if calStatus == "synced" then
            syncedCount = syncedCount + 1
            row.icon:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
            row.icon:SetVertexColor(1, 1, 1, 1)
            row.status:SetText("Abgeglichen")
            row.status:SetTextColor(0.45, 0.90, 0.45)
        elseif calStatus == "found" then
            foundCount = foundCount + 1
            row.icon:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
            row.icon:SetVertexColor(0.65, 0.90, 1, 1)
            row.status:SetText("Im Kalender")
            row.status:SetTextColor(0.50, 0.82, 0.95)
        else
            openCount = openCount + 1
            row.icon:SetTexture("Interface\\Buttons\\UI-PlusButton-Up")
            row.icon:SetVertexColor(1, 0.82, 0.30, 1)
            row.status:SetText("Offen")
            row.status:SetTextColor(1, 0.82, 0.30)
        end
        row:Show()
    end

    for i = #list + 1, #f.rows do
        f.rows[i]:Hide()
        f.rows[i].raid = nil
        f.rows[i].raidId = nil
    end
    f.scrollChild:SetHeight(math.max(1, #list * 28))
    f.empty:SetShown(#list == 0)

    if #list == 0 then
        f.summary:SetText("")
    elseif foundCount > 0 then
        f.summary:SetText(string.format("|cffffd14d%d offen|r  ·  |cff80d1f2%d im Kalender|r  ·  |cff73e673%d abgeglichen|r", openCount, foundCount, syncedCount))
    else
        f.summary:SetText(string.format("|cffffd14d%d offen|r  ·  |cff73e673%d abgeglichen|r", openCount, syncedCount))
    end
    f.refreshing = false
end

function RP.OpenCalSync()
    if not S.calSyncDialog then
        local f = CreateFrame("Frame", "AeternumPlannerCalSyncDialog", UIParent)
        f:SetSize(540, 420)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
        f:SetFrameStrata("DIALOG")
        f:SetFrameLevel(45)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        MakePanelBackdrop(f, 0.06, 0.08, 0.07, 0.98)
        if type(UISpecialFrames) == "table" then
            table.insert(UISpecialFrames, "AeternumPlannerCalSyncDialog")
        end

        f.title = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -14)
        f.title:SetText("Termine mit Ingame-Kalender synchronisieren")
        ns.UI:SetActiveColor(f.title)

        local closeBtn = MakeButton(f, "X", 24, 24)
        closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -12)
        closeBtn:SetLook("plain")
        closeBtn:SetScript("OnClick", function()
            f:Hide()
        end)

        f.hint = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        f.hint:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -38)
        f.hint:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -38)
        f.hint:SetJustifyH("LEFT")
        f.hint:SetWordWrap(true)
        f.hint:SetTextColor(0.75, 0.78, 0.70)
        f.hint:SetText("Einzelklick überträgt einen Termin als Gildenereignis in den WoW-Kalender. Ingame-Anmeldungen landen im Addon zunächst auf der Warteliste (Vorläufig unter Vorläufig).")

        f.summary = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        f.summary:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -66)
        f.summary:SetJustifyH("LEFT")

        local hdr = CreateFrame("Frame", nil, f)
        hdr:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -84)
        hdr:SetPoint("TOPRIGHT", f, "TOPRIGHT", -34, -84)
        hdr:SetHeight(18)

        local function HdrText(text, justify)
            local fs = hdr:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
            fs:SetJustifyH(justify)
            fs:SetWordWrap(false)
            fs:SetTextColor(0.66, 0.70, 0.58)
            fs:SetText(text)
            return fs
        end
        local hIcon = HdrText("", "CENTER")
        hIcon:SetPoint("LEFT", hdr, "LEFT", 0, 0)
        hIcon:SetWidth(26)
        local hDate = HdrText("Datum / Zeit", "LEFT")
        hDate:SetPoint("LEFT", hdr, "LEFT", 28, 0)
        hDate:SetWidth(104)
        local hKind = HdrText("Art", "LEFT")
        hKind:SetPoint("LEFT", hDate, "RIGHT", 4, 0)
        hKind:SetWidth(70)
        local hStatus = HdrText("Status", "RIGHT")
        hStatus:SetPoint("RIGHT", hdr, "RIGHT", -6, 0)
        hStatus:SetWidth(88)
        local hTitle = HdrText("Termin", "LEFT")
        hTitle:SetPoint("LEFT", hKind, "RIGHT", 4, 0)
        hTitle:SetPoint("RIGHT", hStatus, "LEFT", -8, 0)

        local hLine = f:CreateTexture(nil, "ARTWORK")
        hLine:SetTexture(WHITE)
        hLine:SetVertexColor(0.29, 0.33, 0.31, 0.85)
        hLine:SetHeight(ns:PixelSize(hLine))
        hLine:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 0, -2)
        hLine:SetPoint("TOPRIGHT", hdr, "BOTTOMRIGHT", 0, -2)

        local scroll = CreateFrame("ScrollFrame", "AeternumPlannerCalSyncScroll", f, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -106)
        scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -34, 48)
        scroll:EnableMouseWheel(true)
        scroll:SetScript("OnMouseWheel", function(self, delta)
            local cur = self:GetVerticalScroll() or 0
            local maxS = self:GetVerticalScrollRange() or 0
            self:SetVerticalScroll(math.max(0, math.min(maxS, cur - delta * 28 * 3)))
        end)
        f.scroll = scroll
        f.scrollChild = CreateFrame("Frame", nil, scroll)
        f.scrollChild:SetSize(492, 1)
        scroll:SetScrollChild(f.scrollChild)
        scroll:SetScript("OnSizeChanged", function(_, w)
            if type(w) == "number" and w > 100 then
                f.scrollChild:SetWidth(w)
            end
        end)

        f.empty = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
        f.empty:SetPoint("CENTER", f, "CENTER", 0, -10)
        f.empty:SetWidth(360)
        f.empty:SetText("Keine kommenden Termine vorhanden, die du synchronisieren darfst.")
        f.empty:Hide()

        f.refreshBtn = MakeButton(f, "Neu prüfen", 110, 26)
        f.refreshBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 12)
        f.refreshBtn:SetLook("plain")
        f.refreshBtn:SetScript("OnClick", function()
            f.awaitingServer = true
            if RP.Cal and type(RP.Cal.OpenServerCache) == "function" then
                RP.Cal.OpenServerCache()
            end
            RefreshCalSyncDialog()
        end)

        f.closeFooterBtn = MakeButton(f, "Schließen", 110, 26)
        f.closeFooterBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 12)
        f.closeFooterBtn:SetScript("OnClick", function()
            f:Hide()
        end)

        f.rows = {}
        f.awaitingServer = false
        f.refreshPending = false
        f.refreshing = false
        pcall(f.RegisterEvent, f, "CALENDAR_UPDATE_EVENT_LIST")
        f:SetScript("OnEvent", function(self)
            if not self:IsShown() or not self.awaitingServer or self.refreshPending then
                return
            end
            if RP.Cal and type(RP.Cal.IsScanning) == "function" and RP.Cal.IsScanning() then
                return
            end
            self.awaitingServer = false
            self.refreshPending = true
            if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
                C_Timer.After(0.3, function()
                    self.refreshPending = false
                    if self:IsShown() then
                        RefreshCalSyncDialog()
                    end
                end)
            else
                self.refreshPending = false
                RefreshCalSyncDialog()
            end
        end)
        f:Hide()
        S.calSyncDialog = f
    end

    S.calSyncDialog.awaitingServer = true
    if RP.Cal and type(RP.Cal.OpenServerCache) == "function" then
        RP.Cal.OpenServerCache()
    end
    S.calSyncDialog:Show()
    RefreshCalSyncDialog()
end

-- Menü: Zähler (kommende Termine) und gewählte Ansicht
local function RefreshMenu()
    detail.newBtn:SetShown(IsMember(OwnName()))
    if detail.syncCalBtn then
        detail.syncCalBtn:SetShown(S.mode == "cal" and IsMember(OwnName()) and RP.Cal ~= nil and RP.Cal.Available())
    end
    local canTeams = (I.CanViewTeams and I.CanViewTeams(OwnName())) or IsLeader(OwnName())
    if not canTeams and (S.mode == "teams" or S.mode == "polls") then
        S.mode = "R"
    end
    if detail.pollsBtn then
        local showPollsBtn = canTeams and (S.mode == "teams" or S.mode == "polls")
        detail.pollsBtn:SetShown(showPollsBtn)
        if showPollsBtn then
            local openCnt, unansweredCnt = 0, 0
            if RP.GetPollBadgeCounts then
                openCnt, unansweredCnt = RP.GetPollBadgeCounts()
            end
            detail.pollsBtn.label:SetText(openCnt > 0 and ("Terminabstimmung (" .. openCnt .. ")") or "Terminabstimmung")
            detail.pollsBtn:SetLook(S.mode == "polls" and "active" or (unansweredCnt > 0 and "action" or "plain"))
        end
    end
    local counts = CountsByKind()
    local total = counts.R + counts.D + counts.Q + counts.G
    for id, b in pairs(menu.buttons) do
        local n
        if id == "teams" then
            b:SetShown(canTeams)
            if IsLeader(OwnName()) and not (I.IsOfficerOrGM and I.IsOfficerOrGM(OwnName())) then
                n = RP.GetOwnTeam and #RP.GetOwnTeam() or 0
            else
                n = RP.GetAllTeams and #RP.GetAllTeams() or 0
            end
        else
            n = id == "cal" and total or counts[id] or 0
        end
        b.count:SetText(tostring(n))
        local active = (id == S.mode) or (id == "teams" and S.mode == "polls")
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
    if newMode == S.mode then
        return
    end
    S.mode = newMode
    if newMode ~= "cal" then
        S.selRaidId = nil
    end
    RefreshAll()
end

RefreshAll = function()
    if not S.rootFrame or not S.rootFrame:IsVisible() or not board.mineBtn or not S.calView or not detail.view then
        return -- noch im Aufbau oder nicht sichtbar
    end
    RefreshMenu()
    if S.calSyncDialog and S.calSyncDialog:IsShown() then
        RefreshCalSyncDialog()
    end
    local showCal = S.mode == "cal"
    local showTeams = S.mode == "teams"
    local showPolls = S.mode == "polls"
    S.calView:SetShown(showCal)
    if S.teamsView then
        S.teamsView:SetShown(showTeams)
    end
    if S.pollsView then
        S.pollsView:SetShown(showPolls)
    end
    board.panel:SetShown(not showCal and not showTeams and not showPolls)
    if showTeams then
        for _, key in ipairs(LW.order) do
            if LW.wins[key] then
                LW.wins[key]:Hide()
            end
        end
        if type(RP.RefreshTeamsView) == "function" then
            RP.RefreshTeamsView()
        end
        return
    end
    if showPolls then
        for _, key in ipairs(LW.order) do
            if LW.wins[key] then
                LW.wins[key]:Hide()
            end
        end
        if type(RP.RefreshPollsView) == "function" then
            RP.RefreshPollsView()
        end
        return
    end
    if showCal then
        LayoutCalendar()
        RefreshCalendar()
        return
    end
    -- gewählter Termin: Detailansicht statt Liste (er muss zur Ansicht passen und darf nicht gelöscht sein)
    local raid = SelectedRaid()
    if raid and (raid.st == "D" or KindOf(raid) ~= S.mode) then
        raid = nil
        S.selRaidId = nil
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
    local hasAny = (CountsByKind()[S.mode] or 0) > 0 -- ohne Termine im Bereich keine Filter
    local isRaidList = (S.mode == "R")
    local showRaidBar = isRaidList and hasAny
    if board.dropR then
        board.dropR:SetShown(showRaidBar)
    end
    if board.dropLeader then
        board.dropLeader:SetShown(showRaidBar)
        if showRaidBar then
            board.dropLeader:SetValue(board.leaderFilter)
        end
    end
    if board.chkWeek then
        board.chkWeek:SetShown(showRaidBar)
        board.chkWeek:SetChecked(board.raidWeek == true)
    end
    if board.chk10d then
        board.chk10d:SetShown(showRaidBar)
        board.chk10d:SetChecked(board.next10Days == true)
    end
    if board.chkBis then
        board.chkBis:SetShown(showRaidBar)
        board.chkBis:SetChecked(board.showBis == true)
    end
    if board.dropD then
        board.dropD:SetShown(S.mode == "D" and hasAny)
    end
    board.mineBtn:ClearAllPoints()
    board.mineBtn:SetPoint("TOPLEFT", board.lv, "TOPLEFT", (S.mode == "D") and 300 or 0, -2)
    board.mineBtn:SetShown(not isRaidList and hasAny)
    local listTop = showRaidBar and -58 or -36
    if board.raidCheckStrip and board.raidCheckStrip.frame then
        board.raidCheckStrip.frame:SetShown(isRaidList)
        if isRaidList then
            local stripY = showRaidBar and -58 or -2
            board.raidCheckStrip.frame:ClearAllPoints()
            board.raidCheckStrip.frame:SetPoint("TOPLEFT", board.lv, "TOPLEFT", 0, stripY)
            board.raidCheckStrip.frame:SetPoint("TOPRIGHT", board.lv, "TOPRIGHT", -24, stripY)
            local okRefresh = pcall(board.raidCheckStrip.Refresh, board.raidCheckStrip)
            if okRefresh then
                local okH, h = pcall(board.raidCheckStrip.GetHeight, board.raidCheckStrip)
                if okH and type(h) == "number" and h > 0 then
                    listTop = stripY - h - 6
                end
            end
        end
    end
    board.scroll:ClearAllPoints()
    board.scroll:SetPoint("TOPLEFT", board.lv, "TOPLEFT", 0, listTop)
    board.scroll:SetPoint("BOTTOMRIGHT", board.lv, "BOTTOMRIGHT", -24, 0)
    board.empty:ClearAllPoints()
    board.empty:SetPoint("TOPLEFT", board.lv, "TOPLEFT", 4, listTop - 12)
    RefreshDetail()
end
RP.SetRefreshAll(RefreshAll)

-- Aufbau --------------------------------------------------------------------------------------

local function Build(parent)
    S.rootFrame = parent
    local t = Parts(Now())
    S.viewYear, S.viewMonth = t.year, t.month
    S.selDate = { t.year, t.month, t.day }

    -- Menü links: Kalender, Raids, Dungeon, Allgemein und unten "Neuer Termin"
    local m = CreateFrame("Frame", nil, parent)
    m:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    m:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0)
    m:SetWidth(K.MENU_W)
    menu.frame = m
    m.bg = m:CreateTexture(nil, "BACKGROUND")
    m.bg:SetTexture(WHITE)
    m.bg:SetVertexColor(0.08, 0.10, 0.09, 1)
    m.bg:SetAllPoints(m)
    for i, item in ipairs(K.MENU_ITEMS) do
        local b = MakeButton(m, "", K.MENU_W, 58)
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
        b.label:SetFontObject("AeternumGameFontNormal")
        b.label:ClearAllPoints()
        b.label:SetPoint("LEFT", b.icon, "RIGHT", 14, 0)
        b.label:SetText(item.text)
        b.count = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        b.count:SetPoint("RIGHT", b, "RIGHT", -14, 0)
        b.mode = item.id
        b:SetScript("OnClick", function(self)
            SwitchMode(self.mode)
        end)
        menu.buttons[item.id] = b
    end
    detail.newBtn = MakeButton(m, "Neuer Termin", K.MENU_W, 40)
    detail.newBtn:SetPoint("BOTTOMLEFT", m, "BOTTOMLEFT", 0, 0)
    detail.newBtn.label:SetFontObject("AeternumGameFontNormal")
    detail.newBtn:SetScript("OnClick", function()
        OpenEdit(nil, KIND_NAME[S.mode] and S.mode or "R")
    end)
    detail.syncCalBtn = MakeButton(m, "Termine synchronisieren", K.MENU_W, 34)
    detail.syncCalBtn:SetPoint("BOTTOMLEFT", detail.newBtn, "TOPLEFT", 0, 6)
    detail.syncCalBtn.label:SetFontObject("AeternumGameFontNormal")
    detail.syncCalBtn:SetLook("plain")
    detail.syncCalBtn:SetScript("OnClick", function()
        RP.OpenCalSync()
    end)
    SetTip(detail.syncCalBtn, "Termine synchronisieren", "Öffnet die Übersicht deiner kommenden Termine zum Abgleich mit dem WoW-Ingame-Kalender.")
    detail.syncCalBtn:Hide()
    detail.pollsBtn = MakeButton(m, "Terminabstimmung", K.MENU_W, 34)
    detail.pollsBtn:SetPoint("BOTTOMLEFT", detail.newBtn, "TOPLEFT", 0, 6)
    detail.pollsBtn.label:SetFontObject("AeternumGameFontNormal")
    detail.pollsBtn:SetLook("plain")
    detail.pollsBtn:SetScript("OnClick", function()
        SwitchMode("polls")
    end)
    SetTip(detail.pollsBtn, "Terminabstimmung", "Abstimmung zur Terminsuche für dein Raid-Team öffnen.")
    detail.pollsBtn:Hide()

    -- Inhaltsbereich rechts neben dem Menü
    local area = CreateFrame("Frame", nil, parent)
    area:SetPoint("TOPLEFT", parent, "TOPLEFT", K.MENU_W + 14, 0)
    area:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

    -- Raid-Teams Ansicht (nur für Raid-Leads, Offiziere und Gildenleitung)
    S.teamsView = CreateFrame("Frame", nil, area)
    S.teamsView:SetAllPoints(area)
    S.teamsView:Hide()
    if type(RP.BuildTeamsView) == "function" then
        RP.BuildTeamsView(S.teamsView)
    end

    -- Terminabstimmung Ansicht (unter Raid-Teams)
    S.pollsView = CreateFrame("Frame", nil, area)
    S.pollsView:SetAllPoints(area)
    S.pollsView:Hide()
    if type(RP.BuildPollsView) == "function" then
        RP.BuildPollsView(S.pollsView)
    end

    -- Kalenderansicht (füllt den ganzen Bereich)
    S.calView = CreateFrame("Frame", nil, area)
    S.calView:SetAllPoints(area)
    local prev = MakeButton(S.calView, "<", 28, 24)
    prev:SetPoint("TOPLEFT", S.calView, "TOPLEFT", 0, 0)
    prev:SetScript("OnClick", function()
        ShiftMonth(-1)
        RefreshAll()
    end)
    S.monthLabel = S.calView:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    S.monthLabel:SetPoint("LEFT", prev, "RIGHT", 6, 0)
    S.monthLabel:SetWidth(170)
    S.monthLabel:SetJustifyH("CENTER")
    S.monthLabel:SetTextColor(0.93, 0.94, 0.89)
    local nextBtn = MakeButton(S.calView, ">", 28, 24)
    nextBtn:SetPoint("LEFT", S.monthLabel, "RIGHT", 6, 0)
    nextBtn:SetScript("OnClick", function()
        ShiftMonth(1)
        RefreshAll()
    end)
    local todayBtn = MakeButton(S.calView, "Heute", 60, 24)
    todayBtn:SetPoint("LEFT", nextBtn, "RIGHT", 8, 0)
    todayBtn:SetLook("plain")
    todayBtn:SetScript("OnClick", function()
        GoToday()
        RefreshAll()
    end)

    local calInfoBtn = CreateFrame("Button", nil, S.calView)
    calInfoBtn:SetSize(22, 22)
    calInfoBtn:SetPoint("TOPRIGHT", S.calView, "TOPRIGHT", -2, -1)
    calInfoBtn:RegisterForClicks("LeftButtonUp")
    local ciIcon = calInfoBtn:CreateTexture(nil, "ARTWORK")
    ciIcon:SetTexture("Interface\\FriendsFrame\\InformationIcon")
    ciIcon:SetAllPoints(calInfoBtn)
    ciIcon:SetVertexColor(0.66, 0.70, 0.58, 1)
    local ciHl = calInfoBtn:CreateTexture(nil, "HIGHLIGHT")
    ciHl:SetTexture("Interface\\FriendsFrame\\InformationIcon")
    ciHl:SetAllPoints(calInfoBtn)
    ciHl:SetVertexColor(1, 1, 1, 0.35)
    ciHl:SetBlendMode("ADD")
    calInfoBtn:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText("Zusammenspiel mit dem WoW-Ingame-Kalender")
            GameTooltip:Show()
        end
    end)
    calInfoBtn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    calInfoBtn:SetScript("OnClick", function()
        if not S.calInfoDialog then
            local f = CreateFrame("Frame", "AeternumPlannerCalInfoDialog", UIParent)
            f:SetSize(480, 340)
            f:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
            f:SetFrameStrata("DIALOG")
            f:SetFrameLevel(50)
            f:EnableMouse(true)
            f:SetMovable(true)
            f:RegisterForDrag("LeftButton")
            f:SetScript("OnDragStart", f.StartMoving)
            f:SetScript("OnDragStop", f.StopMovingOrSizing)
            MakePanelBackdrop(f, 0.06, 0.08, 0.07, 0.98)
            if type(UISpecialFrames) == "table" then
                table.insert(UISpecialFrames, "AeternumPlannerCalInfoDialog")
            end

            local ttl = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
            ttl:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -14)
            ttl:SetText("Kalender & Ingame-Synchronisierung")
            ns.UI:SetActiveColor(ttl)

            local xBtn = MakeButton(f, "X", 24, 24)
            xBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -12)
            xBtn:SetLook("plain")
            xBtn:SetScript("OnClick", function() f:Hide() end)

            local sections = {
                { "Vorrang des Addon-Kalenders", "Der Aeternum-Terminplaner ist immer führend. Termine, Einteilungen und Löschungen werden ausschließlich hier vorgenommen." },
                { "Zweck des WoW-Ingame-Kalenders", "Dient als schnelle Terminübersicht – insbesondere auch für Gildenmitglieder ohne Addon." },
                { "Anmeldungen aus dem Ingame-Kalender", "Wer sich im WoW-Kalender anmeldet und im Addon noch keinen Status hat, wird automatisch auf die Warteliste (bei „Vorläufig“ unter Vorläufig) übernommen. Der Raid-Leiter entscheidet anschließend im Addon über die Einteilung." },
                { "Keine Überschreibung", "Nachträgliche Statusänderungen oder Absagen im Ingame-Kalender werden nicht zurückgespielt und überschreiben keinen vorhandenen Addon-Status." },
                { "Archiv & Historie", "Vergangene Termine werden hier 7 Tage lang ausgegraut angezeigt und nach Sicherung über die WoW-Bridge lokal aufgeräumt. Im WoW-Ingame-Kalender bleiben sie erhalten." },
            }
            local y = -46
            for _, sec in ipairs(sections) do
                local h = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
                h:SetPoint("TOPLEFT", f, "TOPLEFT", 16, y)
                h:SetWidth(448)
                h:SetJustifyH("LEFT")
                h:SetTextColor(0.66, 0.70, 0.58)
                h:SetText(sec[1])
                y = y - 16
                local body = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
                body:SetPoint("TOPLEFT", f, "TOPLEFT", 16, y)
                body:SetWidth(448)
                body:SetJustifyH("LEFT")
                body:SetWordWrap(true)
                body:SetSpacing(2)
                body:SetTextColor(0.87, 0.89, 0.83)
                body:SetText(sec[2])
                local bh = tonumber(body:GetStringHeight())
                y = y - ((bh and bh > 0) and (bh + 12) or 36)
            end

            local closeBtn = MakeButton(f, "Schließen", 110, 26)
            closeBtn:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
            closeBtn:SetScript("OnClick", function() f:Hide() end)

            f:SetHeight(math.max(260, math.ceil(-y + 58)))
            f:Hide()
            S.calInfoDialog = f
        end
        if S.calInfoDialog:IsShown() then
            S.calInfoDialog:Hide()
        else
            S.calInfoDialog:Show()
            S.calInfoDialog:Raise()
        end
    end)
    S.calView.weekdays = {}
    for i = 1, 7 do
        local fs = S.calView:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        fs:SetText(K.WEEKDAYS[i])
        fs:SetTextColor(0.66, 0.70, 0.58)
        S.calView.weekdays[i] = fs
    end
    for i = 1, 42 do
        local cell = CreateFrame("Button", nil, S.calView)
        cell:SetSize(K.CELL_W - 2, K.CELL_H - 2)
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
        cell.num = cell:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        cell.num:SetPoint("TOPLEFT", cell, "TOPLEFT", 4, -3)
        cell.lines = {}
        cell.maxLines = 2
        for line = 1, 8 do
            local fs = cell:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
            fs:SetPoint("TOPLEFT", cell, "TOPLEFT", 4, -18 - (line - 1) * 13)
            fs:SetWidth(K.CELL_W - 10)
            fs:SetJustifyH("LEFT")
            fs:SetWordWrap(false)
            cell.lines[line] = fs
        end
        -- Klick wählt nur den Tag aus (Markierung); es öffnet sich kein Termin
        cell:SetScript("OnClick", function(self)
            local d = self.date
            if d then
                S.selDate = { d[1], d[2], d[3] }
                if d[2] ~= S.viewMonth or d[1] ~= S.viewYear then
                    S.viewYear, S.viewMonth = d[1], d[2]
                end
                RefreshAll()
            end
        end)
        S.cells[i] = cell
    end
    S.calView:SetScript("OnSizeChanged", function()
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
    -- Filter: Raids (2-zeilig: Raid + Raid-Leiter Dropdowns; Woche / 10 Tage / BiS Checkboxen) bzw. Dungeons + "Nur meine"
    board.showBis = ns:GetFilter("planner", "showBis", true)
    board.raidWeek = false
    board.next10Days = false
    board.leaderFilter = nil
    if ns.UI and ns.UI.CreateDropdown then
        board.dropR = ns.UI:CreateDropdown(lv, 210, "Alle Raids", nil, function()
            -- Raidname mit Größe, rechts die Anzahl kommender Termine
            local counts = {}
            local cutoff = Now() - (K.ACTIVE_GRACE or 0)
            for _, r in pairs(Raids()) do
                if r.st ~= "D" and r.ts >= cutoff and KindOf(r) == "R" then
                    counts[r.title] = (counts[r.title] or 0) + 1
                end
            end
            local out = {}
            for _, raid in ipairs(ns.Raids and ns.Raids.list or {}) do
                local name = raid.de or raid.name
                local n = (counts[Clean(name, K.TITLE_MAX)] or 0)
                if raid.de and raid.name ~= raid.de then
                    n = n + (counts[Clean(raid.name, K.TITLE_MAX)] or 0)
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

        board.dropLeader = ns.UI:CreateDropdown(lv, 185, "Alle Raid-Leiter", nil, function()
            local roster = ns:GetRoster(30)
            local counts = {}
            local cutoff = Now() - (K.ACTIVE_GRACE or 0)
            for _, r in pairs(Raids()) do
                if r.st ~= "D" and r.ts >= cutoff and KindOf(r) == "R" and type(r.by) == "string" and r.by ~= "" then
                    counts[r.by] = (counts[r.by] or 0) + 1
                end
            end
            local names = {}
            for name in pairs(counts) do
                names[#names + 1] = name
            end
            table.sort(names, function(a, b)
                return ns:LowerUTF8(a) < ns:LowerUTF8(b)
            end)
            local out = {}
            for _, name in ipairs(names) do
                local r, g, b = ClassColorOf(roster, name)
                out[#out + 1] = {
                    key = name,
                    label = name,
                    right = tostring(counts[name]),
                    r = r, g = g, b = b,
                }
            end
            return out
        end, function(key)
            board.leaderFilter = key
            RefreshAll()
        end)
        board.dropLeader:SetPoint("LEFT", board.dropR, "RIGHT", 8, 0)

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
    local function MakeRaidCheck(name, labelText, anchorTo, xOff, yOff, onToggle)
        local chk = CreateFrame("CheckButton", name, lv, "UICheckButtonTemplate")
        chk:SetSize(22, 22)
        if anchorTo then
            chk:SetPoint("LEFT", anchorTo, "RIGHT", xOff, yOff or 0)
        else
            chk:SetPoint("TOPLEFT", lv, "TOPLEFT", xOff, yOff)
        end
        local lbl = lv:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        lbl:SetPoint("LEFT", chk, "RIGHT", 3, 0)
        lbl:SetText(labelText)
        lbl:SetTextColor(0.87, 0.89, 0.83)
        chk.label = lbl
        chk:HookScript("OnShow", function() lbl:Show() end)
        chk:HookScript("OnHide", function() lbl:Hide() end)
        chk:SetScript("OnClick", function(self)
            onToggle(self:GetChecked() and true or false)
        end)
        chk:Hide()
        lbl:Hide()
        return chk
    end
    board.chkWeek = MakeRaidCheck("AeternumPlannerChkWeek", "Diese Raid-Woche", nil, 0, -31, function(on)
        board.raidWeek = on
        if on then
            board.next10Days = false
            if board.chk10d then
                board.chk10d:SetChecked(false)
            end
        end
        RefreshAll()
    end)
    board.chk10d = MakeRaidCheck("AeternumPlannerChk10d", "Nächste 10 Tage", board.chkWeek.label, 14, 0, function(on)
        board.next10Days = on
        if on then
            board.raidWeek = false
            if board.chkWeek then
                board.chkWeek:SetChecked(false)
            end
        end
        RefreshAll()
    end)
    board.chkBis = MakeRaidCheck("AeternumPlannerChkBis", "Mit BiS-Info", board.chk10d.label, 14, 0, function(on)
        board.showBis = on
        ns:SetFilter("planner", "showBis", on)
        RefreshAll()
    end)
    board.chkBis:SetChecked(board.showBis == true)
    board.mineBtn = MakeButton(lv, "Nur meine", 110, 24)
    board.mineBtn:SetPoint("TOPLEFT", lv, "TOPLEFT", 300, -2)
    board.mineBtn:SetLook("plain")
    board.mineBtn:SetScript("OnClick", function()
        board.onlyMine = not board.onlyMine
        RefreshAll()
    end)
    board.count = lv:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    board.count:SetPoint("TOPRIGHT", lv, "TOPRIGHT", -26, -8)
    board.count:SetJustifyH("RIGHT")
    board.count:SetTextColor(0.64, 0.67, 0.60)
    if ns.RaidCheckUI and type(ns.RaidCheckUI.CreatePlannerStrip) == "function" then
        board.raidCheckStrip = ns.RaidCheckUI:CreatePlannerStrip(lv, function()
            RefreshAll()
        end)
        board.raidCheckStrip.frame:Hide()
    end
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
    board.empty = lv:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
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
        S.selRaidId = nil
        RefreshAll()
    end)
    dv.title = dv:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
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
    SetTip(dv.allBtn, "Listen-Fenster", "Öffnet alle Fenster für Nicht eingeteilt, Vorläufig, Warteliste, Abgelehnt und (bei Raids) Raidkader auf einmal. Noch einmal klicken schließt sie wieder.")
    dv.when = dv:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    dv.when:SetPoint("BOTTOMLEFT", dv.title, "BOTTOMRIGHT", 16, 1)
    dv.when:SetTextColor(0.90, 0.92, 0.86)
    dv.by = dv:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    dv.by:SetPoint("BOTTOMLEFT", dv.when, "BOTTOMRIGHT", 14, 0)
    dv.by:SetTextColor(0.55, 0.59, 0.50)
    dv.me = dv:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    dv.me:SetPoint("TOPRIGHT", dv, "TOPRIGHT", 0, -30)
    dv.me:SetJustifyH("RIGHT")
    dv.info = dv:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    dv.info:SetPoint("TOPLEFT", dv, "TOPLEFT", 106, -33)
    dv.info:SetPoint("RIGHT", dv.me, "LEFT", -10, 0)
    dv.info:SetJustifyH("LEFT")
    dv.info:SetWordWrap(false)
    dv.info:SetTextColor(0.72, 0.77, 0.63)

    -- Inhalt (Roster bzw. Liste), scrollt für sich
    detail.scroll = CreateFrame("ScrollFrame", "AeternumPlannerDetailScroll", dv, "UIPanelScrollFrameTemplate")
    detail.scroll:SetPoint("TOPLEFT", dv, "TOPLEFT", 0, -54)
    detail.scroll:SetPoint("BOTTOMRIGHT", dv, "BOTTOMRIGHT", -24, K.BAR_H + 8)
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
    detail.poolText = detail.poolZone:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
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
    dv.bar:SetHeight(K.BAR_H)
    dv.bar.bg = dv.bar:CreateTexture(nil, "BACKGROUND")
    dv.bar.bg:SetTexture(WHITE)
    dv.bar.bg:SetVertexColor(0.08, 0.10, 0.09, 1)
    dv.bar.bg:SetAllPoints(dv.bar)
    local bar = dv.bar

    detail.roleLabel = bar:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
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
            S.pickRoles[raid.id] = self.role
            S.needRole[raid.id] = nil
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
                    if S.selRaidId == id then
                        S.selRaidId = nil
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
    detail.ghost.text = detail.ghost:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    detail.ghost.text:SetPoint("LEFT", detail.ghost, "LEFT", 8, 0)
    detail.ghost:Hide()
    detail.ghost:SetScript("OnUpdate", function(self)
        local x, y = GetCursorPosition()
        local scale = UIParent:GetEffectiveScale()
        if type(x) == "number" and type(scale) == "number" and scale > 0 then
            self:ClearAllPoints()
            self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale + 10, y / scale - 6)
        end
        for _, sf in ipairs(S.slotFrames) do
            sf.hl:SetShown(sf:IsShown() and sf.slotIndex ~= nil and sf.slotIndex > 0 and Over(sf))
        end
    end)

    parent:HookScript("OnShow", function()
        RefreshAll()
    end)
    if ns.BiSScore and type(ns.BiSScore.RegisterOnChange) == "function" then
        ns.BiSScore:RegisterOnChange(function()
            if S.rootFrame and S.rootFrame:IsShown() then
                RefreshAll()
            end
        end)
    end
    if ns.Keys and type(ns.Keys.RegisterOnChange) == "function" then
        ns.Keys:RegisterOnChange(function()
            if S.rootFrame and S.rootFrame:IsShown() then
                RefreshAll()
            end
        end)
    end
    RefreshAll()
end

local function OnShow()
    RefreshAll()
    pcall(RP.Cal.Poll)
end

ns:RegisterModule({
    id = K.MODULE_ID,
    title = "Terminplaner",
    order = 16,
    icon = "Interface\\Icons\\INV_Misc_PocketWatch_01",
    Build = Build,
    OnShow = OnShow,
})

-- Öffnet das Hauptfenster im Terminplaner direkt in den Details des Termins (z. B. aus dem Erinnerungsfenster)
function RP.OpenRaid(id)
    local raid = Raids()[id]
    if not raid then
        return
    end
    S.mode = KindOf(raid)
    S.selRaidId = id
    board.scrollTo = id
    local t = Parts(raid.ts)
    S.selDate = { t.year, t.month, t.day }
    ns.UI:OpenTab(K.MODULE_ID)
    RefreshAll()
end

function RP.OpenTeams()
    if not ((I.CanViewTeams and I.CanViewTeams(OwnName())) or IsLeader(OwnName())) then
        return
    end
    S.mode = "teams"
    S.selRaidId = nil
    ns.UI:OpenTab(K.MODULE_ID)
    RefreshAll()
end

function RP.OpenPolls(pollId)
    if not ((I.CanViewTeams and I.CanViewTeams(OwnName())) or IsLeader(OwnName())) then
        return
    end
    S.mode = "polls"
    S.selRaidId = nil
    if pollId and type(RP.SelectPoll) == "function" then
        RP.SelectPoll(pollId)
    end
    ns.UI:OpenTab(K.MODULE_ID)
    RefreshAll()
end

function RP.BackToTeams()
    S.mode = "teams"
    S.selRaidId = nil
    RefreshAll()
end

function RP.OpenEditWithPrefill(prefill)
    OpenEdit(nil, "R", prefill)
end

RP.RefreshUI = RefreshAll
RP.OpenDatePicker = OpenDatePicker
RP.CloseDatePicker = CloseDatePicker
RP.DateText = DateText
RP.MakeInput = MakeInput
RP.HoldRepeat = HoldRepeat

-- Position und Größe der Listenfenster mit den übrigen Anzeige-Einstellungen zurücksetzen
if type(ns.RegisterUIReset) == "function" then
    ns:RegisterUIReset(function()
        if type(AeternumDB) == "table" then
            AeternumDB.plannerWindows = nil
        end
        for _, f in pairs(LW.wins) do
            LW.Place(f)
        end
        board.leaderFilter = nil
        board.raidWeek = false
        board.next10Days = false
        board.showBis = true
        ns:SetFilter("planner", "showBis", true)
        RefreshAll()
    end)
end

-- Für Tests
RP.OpenEdit = OpenEdit
RP._test = {
    GetEdit = function() return S.editDialog end, SwitchMode = SwitchMode, CountsByKind = CountsByKind, KindOf = KindOf,
    ApplyRaid = ApplyRaid, ApplySignup = ApplySignup, ApplyWait = ApplyWait, ApplyInvite = ApplyInvite,
    OnMessage = OnMessage, Lists = Lists, StatusOf = StatusOf, Weekday = Weekday, DaysInMonth = DaysInMonth,
    GetListWindow = LW.Get, BuildRoster = BuildRoster, SelectRaid = SelectRaid, IsEligible = IsEligible, IsLeader = IsLeader, CanManage = CanManage, IsMember = IsMember, Respond = Respond, CheckReminders = CheckReminders, SendAll = SendAll,
}
