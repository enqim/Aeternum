local _, ns = ...

-- Oberfläche für den individuellen Pre-Raid-Check („Raid-Check“):
--   * Kompakter, frei verschiebbarer Ingame-Button (auto-sichtbar im Raid, <= 30 Min. vor bestätigtem Raid, oder /aet rctest)
--   * Aufklappbares Detail-Popup mit 5 Ampel-Kategorien und Direkt-Links zu Gilden-Handwerkern
--   * Wiederverwendbare Detail-Komponente + einklappbare Leiste im Terminplaner (Unter-Tab „Raids“)

ns.RaidCheckUI = ns.RaidCheckUI or {}
local UI = ns.RaidCheckUI

local K = {
    WHITE = "Interface\\Buttons\\WHITE8x8",
    BTN_W = 148,
    BTN_H = 28,
    PANEL_W = 486,
    PANEL_H = 428,
    STRIP_HEADER_H = 34,
    STRIP_BODY_H = 276,
    COL = {
        ok   = { 0.45, 0.88, 0.52 },
        warn = { 1.00, 0.80, 0.28 },
        bad  = { 0.94, 0.42, 0.36 },
        info = { 0.72, 0.77, 0.63 },
        text = { 0.90, 0.92, 0.86 },
        dim  = { 0.64, 0.68, 0.60 },
        gold = { 1.00, 0.82, 0.30 },
    },
}

local S = {
    initialized = false,
    btn = nil,
    popup = nil,
    popupWidget = nil,
    stripRefs = {},
    scrollSeq = 0,
}

local function RC()
    return ns.RaidCheck
end

local function StatusColor(st)
    return K.COL[st] or K.COL.info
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
        frame:SetBackdropBorderColor(borderR or 0.30, borderG or 0.34, borderB or 0.32, 0.95)
    end
end

local function SavePos(frame, dbKey)
    local rc = RC()
    if not frame or not rc then
        return
    end
    local point, _, relPoint, x, y = frame:GetPoint()
    if point then
        rc:GetDB()[dbKey] = {
            point = point,
            relPoint = relPoint or point,
            x = math.floor((x or 0) + 0.5),
            y = math.floor((y or 0) + 0.5),
        }
    end
end

local function RestorePos(frame, dbKey, defPoint, defRelPoint, defX, defY)
    local rc = RC()
    local pos = rc and rc:GetDB()[dbKey] or nil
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

local function MakeDot(parent, size)
    local dot = parent:CreateTexture(nil, "OVERLAY")
    dot:SetTexture(K.WHITE)
    dot:SetSize(size, size)
    return dot
end

local function MakeSmallButton(parent, text, width, height, onClick)
    local b
    if ns.UI and type(ns.UI.CreateButton) == "function" then
        b = ns.UI.CreateButton(parent, text, width, height or 22)
        b:SetScript("OnClick", onClick)
        return b
    end
    b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, height or 22)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

local function BuildRaidDropdownOptions()
    local rc = RC()
    local out = {}
    if rc and type(rc.GetRaidOptions) == "function" then
        for _, opt in ipairs(rc:GetRaidOptions()) do
            out[#out + 1] = {
                key = opt.key,
                label = opt.size and string.format("%s (%der)", opt.label, opt.size) or opt.label,
                r = 1, g = 1, b = 1,
            }
        end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- Wiederverwendbare Detail-Ansicht (Popup & Terminplaner-Leiste)

function UI:CreateCheckWidget(parent, opts)
    opts = opts or {}
    local frame = CreateFrame("Frame", nil, parent)
    local widget = {
        frame = frame,
        raidDrop = nil,
        roleBtns = {},
        rowPool = {},
        craftBtns = {},
        summaryDot = nil,
        summaryText = nil,
        tagText = nil,
        scrollFrame = nil,
        scrollChild = nil,
    }

    local topY = -4
    if not opts.hideRaidDrop and ns.UI and type(ns.UI.CreateDropdown) == "function" then
        widget.raidDrop = ns.UI:CreateDropdown(frame, 178, "Raid wählen", nil, BuildRaidDropdownOptions, function(key)
            if key and RC() then
                RC():SetSelectedRaid(key)
            end
        end, true)
        widget.raidDrop:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, topY)

        widget.reqDrop = ns.UI:CreateDropdown(frame, 168, "Vorgaben: Auto", "__auto__", function()
            return (RC() and RC():GetReqLeaderOptions()) or { { key = "__auto__", label = "Auto (Raid / Team)" } }
        end, function(key)
            if RC() then
                RC():SetReqLeaderOverride(key)
            end
        end, true)
        widget.reqDrop:SetPoint("LEFT", widget.raidDrop, "RIGHT", 8, 0)
        topY = topY - 28
    elseif ns.UI and type(ns.UI.CreateDropdown) == "function" then
        local reqLbl = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        reqLbl:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, topY - 5)
        reqLbl:SetText("Vorgaben:")
        reqLbl:SetTextColor(K.COL.dim[1], K.COL.dim[2], K.COL.dim[3])

        widget.reqDrop = ns.UI:CreateDropdown(frame, 178, "Auto (Raid / Team)", "__auto__", function()
            return (RC() and RC():GetReqLeaderOptions()) or { { key = "__auto__", label = "Auto (Raid / Team)" } }
        end, function(key)
            if RC() then
                RC():SetReqLeaderOverride(key)
            end
        end, true)
        widget.reqDrop:SetPoint("TOPLEFT", frame, "TOPLEFT", 78, topY)

        widget.reqSourceText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        widget.reqSourceText:SetPoint("LEFT", widget.reqDrop, "RIGHT", 10, 0)
        widget.reqSourceText:SetTextColor(K.COL.info[1], K.COL.info[2], K.COL.info[3])
        topY = topY - 28
    end

    -- Rollen-Profil-Buttons (Tank, Heiler, Nahkampf, Zauber-DD) + Aktualisieren
    local roleLabel = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    roleLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, topY - 4)
    roleLabel:SetText("Rollen-Profil:")
    roleLabel:SetTextColor(K.COL.dim[1], K.COL.dim[2], K.COL.dim[3])

    local rx = 78
    local roleDefs = (RC() and RC():GetRoleProfiles()) or {
        { key = "tank", label = "Tank" },
        { key = "healer", label = "Heiler" },
        { key = "melee", label = "Nahkampf" },
        { key = "caster", label = "Zauber-DD" },
    }
    for _, def in ipairs(roleDefs) do
        local btnW = (def.key == "melee" or def.key == "caster") and 76 or 58
        local b = MakeSmallButton(frame, def.label, btnW, 20, function()
            if RC() then
                RC():SetRoleProfile(def.key)
            end
        end)
        b:SetPoint("TOPLEFT", frame, "TOPLEFT", rx, topY)
        if b.label and b.label.SetFontObject then
            b.label:SetFontObject("AeternumGameFontNormalSmall")
        end
        widget.roleBtns[def.key] = b
        rx = rx + btnW + 4
    end

    local refreshBtn = MakeSmallButton(frame, "Neu prüfen", 78, 20, function()
        widget:Refresh()
        UI:Refresh()
    end)
    refreshBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, topY)
    if refreshBtn.label and refreshBtn.label.SetFontObject then
        refreshBtn.label:SetFontObject("AeternumGameFontNormalSmall")
    end

    local sumY = topY - 28
    if not opts.hideHeadline then
        widget.summaryDot = MakeDot(frame, 10)
        widget.summaryDot:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, sumY - 3)

        widget.summaryText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        widget.summaryText:SetPoint("LEFT", widget.summaryDot, "RIGHT", 7, 0)
        widget.summaryText:SetJustifyH("LEFT")
        widget.summaryText:SetWordWrap(false)

        widget.tagText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        widget.tagText:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, sumY - 1)
        widget.tagText:SetJustifyH("RIGHT")
        widget.tagText:SetTextColor(K.COL.gold[1], K.COL.gold[2], K.COL.gold[3])
        sumY = sumY - 22
    end

    local div = frame:CreateTexture(nil, "ARTWORK")
    div:SetTexture(K.WHITE)
    div:SetVertexColor(0.29, 0.33, 0.31, 0.80)
    div:SetHeight(1)
    div:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, sumY)
    div:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, sumY)

    S.scrollSeq = (S.scrollSeq or 0) + 1
    local scroll = CreateFrame("ScrollFrame", "AeternumRaidCheckScroll" .. S.scrollSeq, frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, sumY - 6)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -24, 0)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll() or 0
        local maxScroll = self:GetVerticalScrollRange() or 0
        local nxt = cur - (delta * 36)
        if nxt < 0 then
            nxt = 0
        elseif nxt > maxScroll then
            nxt = maxScroll
        end
        self:SetVerticalScroll(nxt)
    end)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(400, 1)
    scroll:SetScrollChild(child)
    scroll:SetScript("OnSizeChanged", function(_, w)
        if type(w) == "number" and w > 60 then
            child:SetWidth(math.floor(w + 0.5))
            if frame:IsVisible() then
                widget:Refresh()
            end
        end
    end)
    widget.scrollFrame = scroll
    widget.scrollChild = child

    local function AcquireRow(idx)
        local row = widget.rowPool[idx]
        if row then
            return row
        end
        row = CreateFrame("Frame", nil, child)
        row.dot = MakeDot(row, 8)
        row.dot:SetPoint("LEFT", row, "LEFT", 4, 0)
        row.title = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        row.title:SetJustifyH("LEFT")
        row.title:SetWordWrap(true)
        row.right = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        row.right:SetJustifyH("RIGHT")
        row.right:SetWordWrap(false)
        row.craftBtn = MakeSmallButton(row, "", 102, 18, function(self)
            if self.profKey and type(ns.CraftersShowProfession) == "function" then
                ns.CraftersShowProfession(self.profKey)
            end
        end)
        row.craftBtn:SetPoint("RIGHT", row, "RIGHT", -2, 0)
        if row.craftBtn.label and row.craftBtn.label.SetFontObject then
            row.craftBtn.label:SetFontObject("AeternumGameFontNormalSmall")
        end
        row.craftBtn:Hide()
        widget.rowPool[idx] = row
        return row
    end

    function widget:Refresh()
        local rc = RC()
        if not rc then
            return
        end
        local res = rc:Evaluate()
        if widget.raidDrop and type(widget.raidDrop.SetValue) == "function" then
            widget.raidDrop:SetValue(res.raidKey)
        end
        if widget.reqDrop and type(widget.reqDrop.SetValue) == "function" then
            widget.reqDrop:SetValue(rc:GetReqLeaderOverride() or "__auto__")
        end
        if widget.reqSourceText and res.reqInfo then
            widget.reqSourceText:SetText("Aktiv: " .. tostring(res.reqInfo.sourceLabel or "Standard"))
        end
        for key, b in pairs(widget.roleBtns) do
            if type(b.SetLook) == "function" then
                b:SetLook(key == res.roleKey and "active" or "plain")
            end
            if b.label then
                if key == res.roleKey then
                    b.label:SetTextColor(K.COL.gold[1], K.COL.gold[2], K.COL.gold[3])
                else
                    b.label:SetTextColor(0.84, 0.86, 0.80)
                end
            end
        end
        if widget.summaryDot and widget.summaryText then
            local c = StatusColor(res.overall)
            widget.summaryDot:SetVertexColor(c[1], c[2], c[3], 1)
            widget.summaryText:SetText(res.headline)
            widget.summaryText:SetTextColor(c[1], c[2], c[3])
        end
        if widget.tagText then
            local srcTxt = (res.reqInfo and res.reqInfo.sourceLabel) and ("Vorgaben: " .. tostring(res.reqInfo.sourceLabel)) or ""
            if res.testMode then
                widget.tagText:SetText(srcTxt ~= "" and (srcTxt .. " · [TEST]") or "[TEST-MODUS]")
                widget.tagText:SetTextColor(0.45, 0.76, 1.00)
            elseif res.upcoming then
                widget.tagText:SetText(string.format("Start in %d Min.%s", res.upcoming.minutesLeft or 0, srcTxt ~= "" and (" · " .. srcTxt) or ""))
                widget.tagText:SetTextColor(K.COL.gold[1], K.COL.gold[2], K.COL.gold[3])
            else
                widget.tagText:SetText(srcTxt)
                widget.tagText:SetTextColor(K.COL.dim[1], K.COL.dim[2], K.COL.dim[3])
            end
        end

        local width = math.max(260, math.floor((child:GetWidth() or 380) + 0.5))
        local rowIdx = 0
        local y = -2
        for _, cat in ipairs(res.categories) do
            rowIdx = rowIdx + 1
            local hRow = AcquireRow(rowIdx)
            hRow:SetSize(width, 20)
            hRow:SetPoint("TOPLEFT", child, "TOPLEFT", 0, y)
            local cc = StatusColor(cat.status)
            hRow.dot:SetSize(9, 9)
            hRow.dot:ClearAllPoints()
            hRow.dot:SetPoint("LEFT", hRow, "LEFT", 4, 0)
            hRow.dot:SetVertexColor(cc[1], cc[2], cc[3], 1)
            hRow.dot:Show()
            hRow.title:ClearAllPoints()
            hRow.title:SetPoint("LEFT", hRow.dot, "RIGHT", 6, 0)
            hRow.title:SetPoint("RIGHT", hRow.right, "LEFT", -6, 0)
            hRow.title:SetFontObject("AeternumGameFontNormal")
            hRow.title:SetText(cat.title)
            hRow.title:SetTextColor(0.95, 0.96, 0.92)
            hRow.right:ClearAllPoints()
            hRow.right:SetPoint("RIGHT", hRow, "RIGHT", -4, 0)
            hRow.right:SetText(cat.summary)
            hRow.right:SetTextColor(cc[1], cc[2], cc[3])
            hRow.right:Show()
            hRow.craftBtn:Hide()
            hRow:Show()
            y = y - 20

            for _, ln in ipairs(cat.lines or {}) do
                rowIdx = rowIdx + 1
                local lRow = AcquireRow(rowIdx)
                local lc = StatusColor(ln.status)
                local hasCraft = type(ln.craftProf) == "string" and ln.craftProf ~= ""
                local rightPad = hasCraft and -110 or -4
                lRow:SetSize(width, 20)
                lRow:SetPoint("TOPLEFT", child, "TOPLEFT", 0, y)
                lRow.dot:SetSize(5, 5)
                lRow.dot:ClearAllPoints()
                lRow.dot:SetPoint("LEFT", lRow, "LEFT", 20, 0)
                lRow.dot:SetVertexColor(lc[1], lc[2], lc[3], 0.95)
                lRow.dot:Show()
                lRow.title:ClearAllPoints()
                lRow.title:SetPoint("LEFT", lRow.dot, "RIGHT", 6, 0)
                lRow.title:SetPoint("RIGHT", lRow, "RIGHT", rightPad, 0)
                lRow.title:SetFontObject("AeternumGameFontNormalSmall")
                lRow.title:SetText(ln.text)
                lRow.title:SetTextColor(lc[1], lc[2], lc[3])
                lRow.right:Hide()
                if hasCraft then
                    lRow.craftBtn.profKey = ln.craftProf
                    local btnTxt = ln.craftLabel or "Handwerker"
                    if lRow.craftBtn.label then
                        lRow.craftBtn.label:SetText(btnTxt)
                    else
                        lRow.craftBtn:SetText(btnTxt)
                    end
                    lRow.craftBtn:Show()
                else
                    lRow.craftBtn:Hide()
                end
                local textH = lRow.title:GetStringHeight() or 14
                local rh = math.max(19, math.ceil(textH + 5))
                lRow:SetHeight(rh)
                lRow:Show()
                y = y - rh
            end
            y = y - 6
        end

        for i = rowIdx + 1, #widget.rowPool do
            widget.rowPool[i]:Hide()
        end
        child:SetHeight(math.max(1, -y + 6))
    end

    return widget
end

-- ---------------------------------------------------------------------------
-- Schwebender Ingame-Button & Detail-Popup

local function EnsurePopup()
    if S.popup then
        return S.popup
    end
    local f = CreateFrame("Frame", "AeternumRaidCheckPopup", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(K.PANEL_W, K.PANEL_H)
    f:SetFrameStrata("DIALOG")
    ApplyBackdrop(f, 0.08, 0.10, 0.09, 0.34, 0.38, 0.35)
    MakeDraggable(f, "panelPos")
    RestorePos(f, "panelPos", "CENTER", "CENTER", 0, 20)
    f:Hide()

    local title = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -10)
    title:SetText("Aeternum – Pre-Raid-Check")
    title:SetTextColor(K.COL.gold[1], K.COL.gold[2], K.COL.gold[3])

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -3, -3)
    close:SetScript("OnClick", function()
        f:Hide()
    end)

    local widget = UI:CreateCheckWidget(f, {})
    widget.frame:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -36)
    widget.frame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 12)
    f:SetScript("OnShow", function()
        widget:Refresh()
    end)

    S.popup = f
    S.popupWidget = widget
    return f
end

local function EnsureButton()
    if S.btn then
        return S.btn
    end
    local b = CreateFrame("Button", "AeternumRaidCheckButton", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    b:SetSize(K.BTN_W, K.BTN_H)
    b:SetFrameStrata("MEDIUM")
    ApplyBackdrop(b, 0.09, 0.12, 0.11, 0.34, 0.40, 0.36)
    MakeDraggable(b, "buttonPos")
    RestorePos(b, "buttonPos", "TOP", "TOP", -150, -90)
    b:Hide()

    b.dot = MakeDot(b, 10)
    b.dot:SetPoint("LEFT", b, "LEFT", 9, 0)

    b.label = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    b.label:SetPoint("LEFT", b.dot, "RIGHT", 6, 0)
    b.label:SetPoint("RIGHT", b, "RIGHT", -8, 0)
    b.label:SetJustifyH("LEFT")
    b.label:SetWordWrap(false)
    b.label:SetText("Raid-Check")
    b.label:SetTextColor(0.92, 0.94, 0.88)

    b:SetScript("OnClick", function()
        UI:TogglePopup()
    end)
    b:SetScript("OnEnter", function(self)
        local rc = RC()
        if not rc or not GameTooltip then
            return
        end
        local res = rc:Evaluate()
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:ClearLines()
        local c = StatusColor(res.overall)
        GameTooltip:AddLine(res.headline, c[1], c[2], c[3])
        if res.testMode then
            GameTooltip:AddLine("Test-Modus aktiv (/aet rctest zum Beenden)", 0.45, 0.76, 1.00)
        elseif res.upcoming then
            GameTooltip:AddLine(string.format("Geplanter Raid: %s (in %d Min.)", res.upcoming.title, res.upcoming.minutesLeft or 0), K.COL.gold[1], K.COL.gold[2], K.COL.gold[3])
        end
        for _, cat in ipairs(res.categories) do
            local cc = StatusColor(cat.status)
            GameTooltip:AddDoubleLine(cat.title, cat.summary, 0.90, 0.92, 0.86, cc[1], cc[2], cc[3])
        end
        GameTooltip:AddLine("Klick: Checkliste öffnen · Ziehen: Verschieben", 0.60, 0.64, 0.56)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    S.btn = b
    return b
end

function UI:TogglePopup()
    local f = EnsurePopup()
    if f:IsShown() then
        f:Hide()
    else
        f:Show()
        if S.popupWidget then
            S.popupWidget:Refresh()
        end
    end
end

function UI:ResetPositions()
    if S.btn then
        RestorePos(S.btn, "buttonPos", "TOP", "TOP", -150, -90)
    end
    if S.popup then
        RestorePos(S.popup, "panelPos", "CENTER", "CENTER", 0, 20)
    end
end

function UI:Refresh()
    local rc = RC()
    if not rc then
        return
    end
    local ctx = rc:GetActivationContext()
    local btn = EnsureButton()
    if ctx.showButton then
        local res = rc:Evaluate()
        local c = StatusColor(res.overall)
        btn.dot:SetVertexColor(c[1], c[2], c[3], 1)
        if ctx.testMode then
            btn.label:SetText(string.format("[TEST] Check %d/%d", res.greenCount, res.total))
        elseif ctx.upcoming then
            btn.label:SetText(string.format("Raid-Check %d/%d (%dm)", res.greenCount, res.total, ctx.upcoming.minutesLeft or 0))
        else
            btn.label:SetText(string.format("Raid-Check (%d/%d)", res.greenCount, res.total))
        end
        btn:SetBackdropBorderColor(c[1] * 0.72, c[2] * 0.72, c[3] * 0.72, 0.92)
        btn:Show()
    else
        btn:Hide()
        if S.popup and S.popup:IsShown() and not ctx.testMode then
            S.popup:Hide()
        end
    end

    if S.popup and S.popup:IsShown() and S.popupWidget then
        S.popupWidget:Refresh()
    end

    for _, strip in ipairs(S.stripRefs) do
        if strip.frame and strip.frame:IsVisible() then
            strip:Refresh()
        end
    end
end

-- ---------------------------------------------------------------------------
-- Einklappbare Leiste im Terminplaner (Unter-Tab „Raids“)

function UI:CreatePlannerStrip(parent, onHeightChanged)
    local frame = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    ApplyBackdrop(frame, 0.09, 0.12, 0.11, 0.30, 0.34, 0.32)

    local dot = MakeDot(frame, 10)
    dot:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -12)

    local statusText = frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    statusText:SetPoint("LEFT", dot, "RIGHT", 7, 0)
    statusText:SetJustifyH("LEFT")
    statusText:SetWordWrap(false)

    local strip = {
        frame = frame,
        widget = nil,
        raidDrop = nil,
        toggleBtn = nil,
        body = nil,
    }

    local toggleBtn = MakeSmallButton(frame, "Details", 86, 22, function()
        local rc = RC()
        if rc then
            local db = rc:GetDB()
            db.collapsedInTab = not db.collapsedInTab
        end
        strip:Refresh()
        if type(onHeightChanged) == "function" then
            onHeightChanged()
        end
    end)
    toggleBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -6)
    strip.toggleBtn = toggleBtn

    if ns.UI and type(ns.UI.CreateDropdown) == "function" then
        local drop = ns.UI:CreateDropdown(frame, 178, "Raid wählen", nil, BuildRaidDropdownOptions, function(key)
            if key and RC() then
                RC():SetSelectedRaid(key)
            end
        end, true)
        drop:SetPoint("RIGHT", toggleBtn, "LEFT", -8, 0)
        strip.raidDrop = drop
    end

    statusText:SetPoint("RIGHT", strip.raidDrop or toggleBtn, "LEFT", -8, 0)

    local body = CreateFrame("Frame", nil, frame)
    body:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -K.STRIP_HEADER_H)
    body:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -10, -K.STRIP_HEADER_H)
    body:SetHeight(K.STRIP_BODY_H - 8)
    strip.body = body

    local widget = UI:CreateCheckWidget(body, { hideRaidDrop = true, hideHeadline = true })
    widget.frame:SetAllPoints(body)
    strip.widget = widget

    function strip:IsExpanded()
        local rc = RC()
        return rc and rc:GetDB().collapsedInTab == false
    end

    function strip:GetHeight()
        return self:IsExpanded() and (K.STRIP_HEADER_H + K.STRIP_BODY_H) or K.STRIP_HEADER_H
    end

    function strip:Refresh()
        local rc = RC()
        if not rc then
            return
        end
        local res = rc:Evaluate()
        local c = StatusColor(res.overall)
        dot:SetVertexColor(c[1], c[2], c[3], 1)
        local srcTag = (res.reqInfo and res.reqInfo.sourceLabel and res.reqInfo.sourceLabel ~= "Standard")
            and ("  |cff9aa894(" .. tostring(res.reqInfo.sourceLabel) .. ")|r") or ""
        local extra = res.testMode and "  |cff73c2fb[TEST]|r" or (res.upcoming and string.format("  |cffffd14d(in %d Min.)|r", res.upcoming.minutesLeft or 0) or "")
        statusText:SetText("Raid-Check: " .. res.headline .. extra .. srcTag)
        statusText:SetTextColor(c[1], c[2], c[3])
        if strip.raidDrop and type(strip.raidDrop.SetValue) == "function" then
            strip.raidDrop:SetValue(res.raidKey)
        end
        local expanded = self:IsExpanded()
        body:SetShown(expanded)
        frame:SetHeight(self:GetHeight())
        local txt = expanded and "Einklappen" or "Details"
        if toggleBtn.label then
            toggleBtn.label:SetText(txt)
        else
            toggleBtn:SetText(txt)
        end
        if expanded then
            widget:Refresh()
        end
    end

    S.stripRefs[#S.stripRefs + 1] = strip
    return strip
end

-- ---------------------------------------------------------------------------
-- Initialisierung

function UI:Init()
    if S.initialized then
        return
    end
    S.initialized = true
    local rc = RC()
    if rc and type(rc.RegisterOnChange) == "function" then
        rc:RegisterOnChange(function()
            UI:Refresh()
        end)
    end
    EnsureButton()
    self:Refresh()
end
