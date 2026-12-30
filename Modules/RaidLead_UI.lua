local _, ns = ...

-- UI für das Raid-Leiter-Toolkit:
--   * Kompakter, frei verschiebbarer Raid-Lead-Button (nur für Raid-Leader / GM-Sandbox)
--   * Ausklappbares Schnellmenü (3 Bereiche + Schnell-Zielmarkierung)
--   * Kompaktes Status-/Auswerte-Panel mit explizitem „In /raid posten“-Button
--   * Optional dauerhaft sichtbares, kampfsicheres Cooldown-Mini-Fenster

ns.RaidLeadUI = ns.RaidLeadUI or {}
local UI = ns.RaidLeadUI

local K = {
    WHITE = "Interface\\Buttons\\WHITE8x8",
    ICON_CROWN = "Interface\\GroupFrame\\UI-Group-LeaderIcon",
    ICON_MARKS = "Interface\\TargetingFrame\\UI-RaidTargetingIcons",
    MARK_ORDER = {
        { idx = 8, tip = "Totenkopf" },
        { idx = 7, tip = "Kreuz" },
        { idx = 6, tip = "Viereck" },
        { idx = 5, tip = "Mond" },
        { idx = 4, tip = "Dreieck" },
        { idx = 3, tip = "Diamant" },
        { idx = 2, tip = "Kreis" },
        { idx = 1, tip = "Stern" },
        { idx = 0, tip = "Markierung löschen" },
    },
    MENU_W = 228,
    PANEL_W = 490,
    PANEL_H = 400,
    CD_W = 248,
    CD_H = 186,
}

local S = {
    initialized = false,
    btn = nil,
    menu = nil,
    panel = nil,
    cdFrame = nil,
    cdRows = {},
    cdTimer = 0,
    reportRows = {},
    activeTool = "buffs",
    activeChatLines = {},
    showHistory = false,
    toolbars = {},
}

local function RL()
    return ns.RaidLead
end

local function ApplyBackdrop(frame, r, g, b, borderR, borderG, borderB)
    if type(frame.SetBackdrop) == "function" then
        frame:SetBackdrop({
            bgFile = K.WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        frame:SetBackdropColor(r, g, b, (ns.UI and ns.UI.GetOpacity and ns.UI:GetOpacity()) or 0.94)
        if ns.UI and type(ns.UI.RegisterBackdrop) == "function" then
            ns.UI:RegisterBackdrop(frame, r, g, b)
        end
        frame:SetBackdropBorderColor(borderR or 0.34, borderG or 0.38, borderB or 0.35, 0.95)
    end
end

local function SavePos(frame, dbKey)
    local rl = RL()
    if not frame or not rl then
        return
    end
    local point, _, relPoint, x, y = frame:GetPoint()
    if point then
        rl:GetDB()[dbKey] = {
            point = point,
            relPoint = relPoint or point,
            x = math.floor((x or 0) + 0.5),
            y = math.floor((y or 0) + 0.5),
        }
    end
end

local function RestorePos(frame, dbKey, defPoint, defRelPoint, defX, defY)
    local rl = RL()
    local pos = rl and rl:GetDB()[dbKey] or nil
    frame:ClearAllPoints()
    if type(pos) == "table" and pos.point then
        frame:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, tonumber(pos.x) or 0, tonumber(pos.y) or 0)
    else
        frame:SetPoint(defPoint, UIParent, defRelPoint or defPoint, defX, defY)
    end
end

local function MakeDraggable(frame, dbKey)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        if not (type(InCombatLockdown) == "function" and InCombatLockdown()) then
            self:StartMoving()
        end
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePos(self, dbKey)
    end)
end

local function SetMarkTexCoord(tex, idx)
    if idx <= 0 then
        tex:SetTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
        tex:SetTexCoord(0, 1, 0, 1)
        return
    end
    tex:SetTexture(K.ICON_MARKS)
    local zero = idx - 1
    local col = zero % 4
    local row = math.floor(zero / 4)
    tex:SetTexCoord(col * 0.25, (col + 1) * 0.25, row * 0.25, (row + 1) * 0.25)
end

local function FormatRemaining(sec)
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    if sec <= 0 then
        return "Bereit"
    end
    if sec >= 60 then
        return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
    end
    return string.format("%ds", sec)
end

-- ---------------------------------------------------------------------------
-- Status- / Auswerte-Panel

local function GetReportLine(idx)
    local fs = S.reportRows[idx]
    if fs then
        return fs
    end
    fs = S.panel.scrollChild:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    fs:SetJustifyH("LEFT")
    fs:SetJustifyV("TOP")
    fs:SetWordWrap(true)
    S.reportRows[idx] = fs
    return fs
end

local function RenderCurrentReport()
    local rl = RL()
    if not rl or not S.panel or not S.panel:IsShown() then
        return
    end

    local tool = S.activeTool
    local report
    if tool == "buffs" then
        report = rl:RunBuffCheck()
    elseif tool == "gear" then
        report = rl:BuildGearReport()
    elseif tool == "consumables" then
        report = rl:BuildConsumableReport()
    elseif tool == "ready" then
        report = rl:BuildReadyReport()
    elseif tool == "keys" then
        report = rl:BuildKeyReport()
    elseif tool == "position" then
        report = rl:BuildPositionReport()
    elseif tool == "attendance" then
        report = rl:BuildAttendanceReport(S.showHistory)
    elseif tool == "groups" then
        report = rl:BuildGroupCheckReport()
    elseif tool == "wipe" then
        report = rl:BuildWipeReport()
    else
        report = rl:RunBuffCheck()
    end

    local isSb = rl:IsSandboxActive()
    S.panel.title:SetText(report.title or "Raid-Lead")
    S.panel.badge:SetShown(isSb)
    S.panel.summary:SetText(report.summary or "")

    for id, bar in pairs(S.toolbars) do
        bar:SetShown(id == tool)
    end

    local width = math.max(200, (S.panel.scroll:GetWidth() or (K.PANEL_W - 44)) - 8)
    S.panel.scrollChild:SetWidth(width)
    local y = -4
    local lines = report.lines or {}
    for i, item in ipairs(lines) do
        local fs = GetReportLine(i)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", S.panel.scrollChild, "TOPLEFT", 2, y)
        fs:SetWidth(width - 4)
        fs:SetText(item.text or "")
        fs:SetTextColor(item.r or 0.90, item.g or 0.92, item.b or 0.86)
        fs:Show()
        local h = tonumber(fs:GetStringHeight()) or 14
        if h < 14 then h = 14 end
        y = y - math.ceil(h) - 6
    end
    for i = #lines + 1, #S.reportRows do
        S.reportRows[i]:Hide()
    end
    S.panel.scrollChild:SetHeight(math.max(1, -y + 8))

    S.activeChatLines = report.chatLines or {}
    local hasChat = #S.activeChatLines > 0
    S.panel.postBtn:SetEnabled(hasChat)
    S.panel.postBtn:SetAlpha(hasChat and 1 or 0.45)
    S.panel.footerHint:SetText(isSb
        and "Sandbox: Ausgabe nur lokal im Chat"
        or (hasChat and "Klick postet Report in /raid" or "Keine offenen Warnungen zum Posten"))
end

local function OpenTool(tool, triggerScan)
    local rl = RL()
    if not rl or not S.panel then
        return
    end
    if S.menu then
        S.menu:Hide()
    end
    S.activeTool = tool
    S.showHistory = false
    if triggerScan then
        if tool == "gear" then
            rl:StartGearCheck()
        elseif tool == "consumables" then
            rl:StartConsumableCheck()
        end
    end
    S.panel:Show()
    S.panel.scroll:SetVerticalScroll(0)
    RenderCurrentReport()
end

local function BuildPanel()
    local tpl = BackdropTemplateMixin and "BackdropTemplate" or nil
    local f = CreateFrame("Frame", "AeternumRaidLeadPanel", UIParent, tpl)
    f:SetSize(K.PANEL_W, K.PANEL_H)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:EnableMouse(true)
    ApplyBackdrop(f, 0.08, 0.10, 0.09, 0.45, 0.50, 0.44)
    RestorePos(f, "panelPos", "CENTER", "CENTER", 0, 40)
    MakeDraggable(f, "panelPos")

    f.title = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -10)
    f.title:SetTextColor(1, 0.82, 0.30)
    f.title:SetText("Raid-Lead")

    f.badge = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    f.badge:SetPoint("LEFT", f.title, "RIGHT", 8, 0)
    f.badge:SetTextColor(1.0, 0.58, 0.20)
    f.badge:SetText("[SANDBOX]")
    f.badge:Hide()

    local close = ns.UI.CreateButton(f, "×", 22, 22)
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -8)
    close:SetLook("plain")
    close:SetScript("OnClick", function() f:Hide() end)

    f.summary = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    f.summary:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -32)
    f.summary:SetPoint("TOPRIGHT", f, "TOPRIGHT", -36, -32)
    f.summary:SetJustifyH("LEFT")
    f.summary:SetTextColor(0.72, 0.77, 0.63)

    local sepTop = f:CreateTexture(nil, "ARTWORK")
    sepTop:SetTexture(K.WHITE)
    sepTop:SetVertexColor(0.32, 0.36, 0.33, 0.8)
    sepTop:SetHeight(1)
    sepTop:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -48)
    sepTop:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -48)

    local barHost = CreateFrame("Frame", nil, f)
    barHost:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -52)
    barHost:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -52)
    barHost:SetHeight(28)

    local function NewBar(id)
        local b = CreateFrame("Frame", nil, barHost)
        b:SetAllPoints(barHost)
        b:Hide()
        S.toolbars[id] = b
        return b
    end

    -- Toolbars je Werkzeug
    for _, id in ipairs({ "buffs", "position", "wipe" }) do
        local b = NewBar(id)
        local ref = ns.UI.CreateButton(b, "Aktualisieren", 110, 22)
        ref:SetPoint("LEFT", b, "LEFT", 0, 0)
        ref.label:SetFontObject("AeternumGameFontNormalSmall")
        ref:SetScript("OnClick", RenderCurrentReport)
    end

    do
        local b = NewBar("consumables")
        local btn = ns.UI.CreateButton(b, "Erneut scannen", 118, 22)
        btn:SetPoint("LEFT", b, "LEFT", 0, 0)
        btn.label:SetFontObject("AeternumGameFontNormalSmall")
        btn:SetScript("OnClick", function()
            if RL() then RL():StartConsumableCheck() end
        end)
    end

    do
        local b = NewBar("gear")
        local dd = ns.UI:CreateDropdown(b, 210, "Pflichtitem wählen", RL() and RL():GetDB().reqItemId or 15138, function()
            local opts = {}
            for _, it in ipairs((RL() and RL():GetConstants().REQ_ITEMS) or {}) do
                opts[#opts + 1] = { key = it.id, label = it.label }
            end
            return opts
        end, function(val)
            if RL() then RL():StartGearCheck(val) end
        end, true)
        dd:SetPoint("LEFT", b, "LEFT", 0, 0)
        local btn = ns.UI.CreateButton(b, "Erneut scannen", 118, 22)
        btn:SetPoint("LEFT", dd, "RIGHT", 8, 0)
        btn.label:SetFontObject("AeternumGameFontNormalSmall")
        btn:SetScript("OnClick", function()
            if RL() then RL():StartGearCheck() end
        end)
    end

    do
        local b = NewBar("keys")
        local dd = ns.UI:CreateDropdown(b, 290, "Raid wählen", RL() and RL():GetDB().keyId or "ony", function()
            local opts = {}
            for _, it in ipairs((RL() and RL():GetConstants().RAID_KEYS) or {}) do
                opts[#opts + 1] = { key = it.id, label = it.label }
            end
            return opts
        end, function(val)
            if RL() then
                RL():GetDB().keyId = val
                RenderCurrentReport()
            end
        end, true)
        dd:SetPoint("LEFT", b, "LEFT", 0, 0)
        local btn = ns.UI.CreateButton(b, "Prüfen", 80, 22)
        btn:SetPoint("LEFT", dd, "RIGHT", 8, 0)
        btn.label:SetFontObject("AeternumGameFontNormalSmall")
        btn:SetScript("OnClick", RenderCurrentReport)
    end

    do
        local b = NewBar("ready")
        local bRc = ns.UI.CreateButton(b, "Ready-Check", 104, 22)
        bRc:SetPoint("LEFT", b, "LEFT", 0, 0)
        bRc.label:SetFontObject("AeternumGameFontNormalSmall")
        bRc:SetScript("OnClick", function() if RL() then RL():StartReadyCheck() end end)

        local b10 = ns.UI.CreateButton(b, "Pull 10s", 74, 22)
        b10:SetPoint("LEFT", bRc, "RIGHT", 6, 0)
        b10.label:SetFontObject("AeternumGameFontNormalSmall")
        b10:SetScript("OnClick", function() if RL() then RL():StartPullTimer(10) end end)

        local b5 = ns.UI.CreateButton(b, "Pull 5s", 66, 22)
        b5:SetPoint("LEFT", b10, "RIGHT", 6, 0)
        b5.label:SetFontObject("AeternumGameFontNormalSmall")
        b5:SetScript("OnClick", function() if RL() then RL():StartPullTimer(5) end end)

        local bCancel = ns.UI.CreateButton(b, "Abbruch", 70, 22)
        bCancel:SetLook("plain")
        bCancel:SetPoint("LEFT", b5, "RIGHT", 6, 0)
        bCancel.label:SetFontObject("AeternumGameFontNormalSmall")
        bCancel:SetScript("OnClick", function() if RL() then RL():CancelPullTimer() end end)
    end

    do
        local b = NewBar("groups")
        local bAa = ns.UI.CreateButton(b, "Auto-Assist vergeben", 150, 22)
        bAa:SetPoint("LEFT", b, "LEFT", 0, 0)
        bAa.label:SetFontObject("AeternumGameFontNormalSmall")
        bAa:SetScript("OnClick", function()
            if RL() then RL():RunAutoAssist() end
            RenderCurrentReport()
        end)
        local ref = ns.UI.CreateButton(b, "Aktualisieren", 104, 22)
        ref:SetLook("plain")
        ref:SetPoint("LEFT", bAa, "RIGHT", 8, 0)
        ref.label:SetFontObject("AeternumGameFontNormalSmall")
        ref:SetScript("OnClick", RenderCurrentReport)
    end

    do
        local b = NewBar("attendance")
        local bSave = ns.UI.CreateButton(b, "Snapshot speichern", 142, 22)
        bSave:SetPoint("LEFT", b, "LEFT", 0, 0)
        bSave.label:SetFontObject("AeternumGameFontNormalSmall")
        bSave:SetScript("OnClick", function()
            if RL() then RL():TakeAttendanceSnapshot() end
            S.showHistory = true
            RenderCurrentReport()
        end)
        local bHist = ns.UI.CreateButton(b, "Verlauf anzeigen", 120, 22)
        bHist:SetLook("plain")
        bHist:SetPoint("LEFT", bSave, "RIGHT", 8, 0)
        bHist.label:SetFontObject("AeternumGameFontNormalSmall")
        bHist:SetScript("OnClick", function()
            S.showHistory = not S.showHistory
            RenderCurrentReport()
        end)
    end

    local listBg = CreateFrame("Frame", nil, f, tpl)
    listBg:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -84)
    listBg:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 40)
    ApplyBackdrop(listBg, 0.05, 0.07, 0.06, 0.28, 0.32, 0.30)

    f.scroll = CreateFrame("ScrollFrame", "AeternumRaidLeadReportScroll", listBg, "UIPanelScrollFrameTemplate")
    f.scroll:SetPoint("TOPLEFT", listBg, "TOPLEFT", 6, -6)
    f.scroll:SetPoint("BOTTOMRIGHT", listBg, "BOTTOMRIGHT", -26, 6)
    f.scroll:EnableMouseWheel(true)
    f.scroll:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll() or 0
        local maxS = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(maxS, cur - delta * 36)))
    end)

    f.scrollChild = CreateFrame("Frame", nil, f.scroll)
    f.scrollChild:SetSize(K.PANEL_W - 60, 1)
    f.scroll:SetScrollChild(f.scrollChild)

    f.postBtn = ns.UI.CreateButton(f, "In /raid posten", 126, 24)
    f.postBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 10)
    f.postBtn.label:SetFontObject("AeternumGameFontNormalSmall")
    f.postBtn:SetScript("OnClick", function()
        if RL() and #S.activeChatLines > 0 then
            RL():PostReportToRaid(S.activeChatLines)
        end
    end)

    f.footerHint = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    f.footerHint:SetPoint("LEFT", f, "BOTTOMLEFT", 12, 22)
    f.footerHint:SetPoint("RIGHT", f.postBtn, "LEFT", -8, 0)
    f.footerHint:SetJustifyH("LEFT")
    f.footerHint:SetTextColor(0.62, 0.66, 0.58)

    if type(UISpecialFrames) == "table" then
        table.insert(UISpecialFrames, "AeternumRaidLeadPanel")
    end
    f:Hide()
    S.panel = f
end

-- ---------------------------------------------------------------------------
-- Live Raid-Cooldown-Mini-Fenster (kampfsicher!)

local function GetCdRow(idx)
    local r = S.cdRows[idx]
    if r then
        return r
    end
    r = CreateFrame("Frame", nil, S.cdFrame.content)
    r:SetHeight(20)
    r:SetPoint("TOPLEFT", S.cdFrame.content, "TOPLEFT", 0, -(idx - 1) * 20)
    r:SetPoint("TOPRIGHT", S.cdFrame.content, "TOPRIGHT", 0, -(idx - 1) * 20)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(16, 16)
    r.icon:SetPoint("LEFT", r, "LEFT", 2, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.time = r:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    r.time:SetPoint("RIGHT", r, "RIGHT", -2, 0)
    r.time:SetWidth(52)
    r.time:SetJustifyH("RIGHT")
    r.text = r:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    r.text:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
    r.text:SetPoint("RIGHT", r.time, "LEFT", -4, 0)
    r.text:SetJustifyH("LEFT")
    r.text:SetWordWrap(false)
    S.cdRows[idx] = r
    return r
end

local function RefreshCooldownFrame()
    local rl = RL()
    if not rl or not S.cdFrame then
        return
    end
    local show = rl:CanShowButton() and rl:GetDB().showCdFrame == true
    if not show then
        S.cdFrame:Hide()
        return
    end
    S.cdFrame:Show()
    local list = rl:GetCooldownList()
    local count = #list
    S.cdFrame.empty:SetShown(count == 0)
    for i, item in ipairs(list) do
        local row = GetCdRow(i)
        row.icon:SetTexture(item.icon)
        local cr, cg, cb = ns:GetClassColor(item.class, nil, 0.90, 0.92, 0.86)
        row.text:SetText(item.name .. (item.noAddon and " *" or ""))
        row.text:SetTextColor(cr, cg, cb)
        row.time:SetText(FormatRemaining(item.rem))
        if item.rem <= 0 then
            row.time:SetTextColor(0.45, 0.88, 0.52)
        elseif item.rem <= 120 then
            row.time:SetTextColor(1.00, 0.82, 0.30)
        else
            row.time:SetTextColor(0.94, 0.42, 0.36)
        end
        row:Show()
    end
    for i = count + 1, #S.cdRows do
        S.cdRows[i]:Hide()
    end
    local h = math.max(66, math.min(260, 32 + count * 20 + 8))
    S.cdFrame:SetHeight(h)
end

local function BuildCooldownFrame()
    local tpl = BackdropTemplateMixin and "BackdropTemplate" or nil
    local f = CreateFrame("Frame", "AeternumRaidCooldownFrame", UIParent, tpl)
    f:SetSize(K.CD_W, K.CD_H)
    f:SetFrameStrata("MEDIUM")
    f:EnableMouse(true)
    ApplyBackdrop(f, 0.08, 0.10, 0.09, 0.34, 0.38, 0.35)
    RestorePos(f, "cdPos", "RIGHT", "RIGHT", -24, 0)
    MakeDraggable(f, "cdPos")

    local title = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -8)
    title:SetTextColor(1, 0.82, 0.30)
    title:SetText("Raid-Cooldowns")

    local syncBtn = ns.UI.CreateButton(f, "Sync", 42, 16)
    syncBtn:SetLook("plain")
    syncBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -26, -6)
    syncBtn.label:SetFontObject("AeternumGameFontNormalSmall")
    syncBtn:SetScript("OnClick", function()
        if RL() then RL():RequestCooldownSync() end
    end)

    local close = ns.UI.CreateButton(f, "×", 16, 16)
    close:SetLook("plain")
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)
    close:SetScript("OnClick", function()
        if RL() then RL():SetCooldownFrameVisible(false) end
    end)

    f.content = CreateFrame("Frame", nil, f)
    f.content:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -28)
    f.content:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 6)

    f.empty = f.content:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    f.empty:SetPoint("CENTER", f.content, "CENTER", 0, 0)
    f.empty:SetTextColor(0.60, 0.64, 0.56)
    f.empty:SetText("Keine Cooldowns erfasst.\nKlick auf „Sync“ zum Abfragen.")

    f:SetScript("OnUpdate", function(_, elapsed)
        S.cdTimer = S.cdTimer + (elapsed or 0)
        if S.cdTimer >= 1.0 then
            S.cdTimer = 0
            RefreshCooldownFrame()
        end
    end)

    f:Hide()
    S.cdFrame = f
end

-- ---------------------------------------------------------------------------
-- Schnellmenü & Raid-Lead-Button

local function BuildMenu()
    local tpl = BackdropTemplateMixin and "BackdropTemplate" or nil
    local m = CreateFrame("Frame", "AeternumRaidLeadMenu", UIParent, tpl)
    m:SetWidth(K.MENU_W)
    m:SetFrameStrata("DIALOG")
    m:SetClampedToScreen(true)
    m:EnableMouse(true)
    ApplyBackdrop(m, 0.08, 0.10, 0.09, 0.45, 0.50, 0.44)

    local y = -8
    local function Heading(text)
        local fs = m:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        fs:SetPoint("TOPLEFT", m, "TOPLEFT", 10, y)
        fs:SetTextColor(0.66, 0.70, 0.58)
        fs:SetText(text)
        y = y - 16
    end
    local function Item(label, onClick)
        local b = ns.UI.CreateButton(m, label, K.MENU_W - 16, 22)
        b:SetLook("plain")
        b:SetPoint("TOPLEFT", m, "TOPLEFT", 8, y)
        b.label:SetFontObject("AeternumGameFontNormalSmall")
        b:SetScript("OnClick", onClick)
        y = y - 24
        return b
    end

    Heading("Pre-Pull & Readiness")
    Item("Smart Buff-Check", function() OpenTool("buffs") end)
    Item("Gear- & Haltbarkeit", function() OpenTool("gear", true) end)
    Item("Verbrauch & Reagenzien", function() OpenTool("consumables", true) end)
    Item("Ready-Check & Pull-Timer", function() OpenTool("ready") end)

    y = y - 4
    Heading("Logistik & Organisation")
    Item("Zugangs- & Schlüssel-Check", function() OpenTool("keys") end)
    Item("Positions- & AFK-Radar", function() OpenTool("position") end)
    Item("1-Klick Attendance-Snapshot", function() OpenTool("attendance") end)
    Item("Auto-Assist & Gruppen-Check", function() OpenTool("groups") end)

    y = y - 4
    Heading("Kampf & Wipe-Recovery")
    Item("Raid-Cooldowns (Fenster)", function()
        local rl = RL()
        if rl then
            local nextVis = not (rl:GetDB().showCdFrame == true)
            rl:SetCooldownFrameVisible(nextVis)
            if nextVis then rl:RequestCooldownSync() end
        end
        m:Hide()
    end)
    Item("Wipe-Status", function() OpenTool("wipe") end)

    y = y - 6
    Heading("Schnell-Zielmarkierung")
    local markX = 8
    for _, mk in ipairs(K.MARK_ORDER) do
        local mb = CreateFrame("Button", nil, m)
        mb:SetSize(20, 20)
        mb:SetPoint("TOPLEFT", m, "TOPLEFT", markX, y)
        local tex = mb:CreateTexture(nil, "ARTWORK")
        tex:SetAllPoints(mb)
        SetMarkTexCoord(tex, mk.idx)
        local hl = mb:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(K.WHITE)
        hl:SetVertexColor(1, 1, 1, 0.25)
        hl:SetAllPoints(mb)
        mb:SetScript("OnClick", function()
            if RL() then RL():SetTargetMark(mk.idx) end
        end)
        mb:SetScript("OnEnter", function(self)
            if GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:ClearLines()
                GameTooltip:AddLine(mk.tip, 1, 1, 1)
                GameTooltip:Show()
            end
        end)
        mb:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        markX = markX + 23
    end
    y = y - 28

    m:SetHeight(-y + 6)
    m:Hide()
    S.menu = m
end

local function RefreshVisibility()
    local rl = RL()
    if not rl or not S.btn then
        return
    end
    local show = rl:CanShowButton()
    S.btn:SetShown(show)
    local isSb = rl:IsSandboxActive()
    S.btn.testTag:SetShown(isSb)
    if not show then
        if S.menu then S.menu:Hide() end
        if S.panel then S.panel:Hide() end
    end
    RefreshCooldownFrame()
end

local function BuildButton()
    local tpl = BackdropTemplateMixin and "BackdropTemplate" or nil
    local b = CreateFrame("Button", "AeternumRaidLeadButton", UIParent, tpl)
    b:SetSize(118, 28)
    b:SetFrameStrata("MEDIUM")
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ApplyBackdrop(b, 0.12, 0.16, 0.14, 0.66, 0.70, 0.58)
    RestorePos(b, "buttonPos", "TOP", "TOP", 0, -90)
    MakeDraggable(b, "buttonPos")

    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(K.WHITE)
    hl:SetVertexColor(1, 0.82, 0.30, 0.12)
    hl:SetAllPoints(b)

    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetSize(16, 16)
    icon:SetPoint("LEFT", b, "LEFT", 8, 0)
    icon:SetTexture(K.ICON_CROWN)

    local label = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    label:SetPoint("LEFT", icon, "RIGHT", 6, 0)
    label:SetTextColor(1, 0.82, 0.30)
    label:SetText("Raid-Lead")

    b.testTag = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    b.testTag:SetPoint("BOTTOM", b, "TOP", 0, 2)
    b.testTag:SetTextColor(1.0, 0.58, 0.20)
    b.testTag:SetText("SANDBOX")
    b.testTag:Hide()

    b:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            if S.panel then
                if S.panel:IsShown() then
                    S.panel:Hide()
                else
                    OpenTool(S.activeTool or "buffs")
                end
            end
            return
        end
        if S.menu:IsShown() then
            S.menu:Hide()
        else
            S.menu:ClearAllPoints()
            local _, cy = self:GetCenter()
            local h = UIParent:GetHeight() or 768
            if cy and cy < h * 0.45 then
                S.menu:SetPoint("BOTTOMLEFT", self, "TOPLEFT", 0, 4)
            else
                S.menu:SetPoint("TOPLEFT", self, "BOTTOMLEFT", 0, -4)
            end
            S.menu:Show()
        end
    end)

    b:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Aeternum Raid-Lead-Toolkit", 1, 0.82, 0.30)
            GameTooltip:AddLine("Linksklick: Schnellmenü", 0.87, 0.89, 0.83)
            GameTooltip:AddLine("Rechtsklick: Auswertefenster", 0.87, 0.89, 0.83)
            GameTooltip:AddLine("Ziehen: Position verschieben", 0.66, 0.70, 0.58)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)

    b:Hide()
    S.btn = b
end

function UI:ResetPositions()
    if S.btn then RestorePos(S.btn, "buttonPos", "TOP", "TOP", 0, -90) end
    if S.panel then RestorePos(S.panel, "panelPos", "CENTER", "CENTER", 0, 40) end
    if S.cdFrame then RestorePos(S.cdFrame, "cdPos", "RIGHT", "RIGHT", -24, 0) end
end

function UI:Init()
    if S.initialized then
        return
    end
    S.initialized = true

    BuildButton()
    BuildMenu()
    BuildPanel()
    BuildCooldownFrame()

    local rl = RL()
    if rl then
        rl:RegisterOnChange(function(kind)
            if kind == "visibility" or kind == "sandbox" or kind == "cdframe" then
                RefreshVisibility()
            end
            if kind == "cooldowns" then
                RefreshCooldownFrame()
            end
            if S.panel and S.panel:IsShown() and (kind == S.activeTool or kind == "sandbox" or kind == "ready") then
                RenderCurrentReport()
            end
        end)
    end
    RefreshVisibility()
end
