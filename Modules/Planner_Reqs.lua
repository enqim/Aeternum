local _, ns = ...

-- Terminplaner, Teil 5: Raidanforderungen (je Raid-Lead & je Raid editierbar, für Raid-Kader lesend sichtbar).
-- Synchronisiert gildenweit über RP|RQ|... und wirkt sich direkt auf Raid-Lead-Scans sowie den Member-Pre-Raid-Check aus.

local RP = ns.Planner
local I = RP.I
local MakePanelBackdrop = I.MakePanelBackdrop
local MakeButton = I.MakeButton
local OwnName = I.OwnName
local IsLeader = I.IsLeader
local WHITE = I.WHITE

local DUR_OPTIONS = {
    { key = 0,  label = "Aus" },
    { key = 20, label = "20 %" },
    { key = 30, label = "30 %" },
    { key = 50, label = "50 %" },
    { key = 70, label = "70 %" },
}

local ENCH_OPTIONS = {
    { key = 0, label = "Aus" },
    { key = 1, label = "Hinweis (Gelb)" },
    { key = 2, label = "Pflicht (Rot)" },
}

local FLASK_OPTIONS = {
    { key = 0, label = "Aus" },
    { key = 1, label = "Elixiere reichen" },
    { key = 2, label = "Fläschchen Pflicht" },
}

local PROT_OPTIONS = {
    { key = "none",   label = "Keine" },
    { key = "fire",   label = "Feuerschutz" },
    { key = "shadow", label = "Schattenschutz" },
    { key = "nature", label = "Naturschutz" },
    { key = "frost",  label = "Frostschutz" },
    { key = "arcane", label = "Arkanschutz" },
    { key = "any",    label = "Beliebiger Schutztrank" },
}

local REQ_ITEM_PRESETS = {
    { key = 0,     label = "Keines" },
    { key = 15138, label = "Onyxia-Schuppenumhang (15138)" },
    { key = -1,    label = "Eigene Item-ID…" },
}

local S = {
    root = nil,
    selectedLeader = nil,
    selectedRaid = "ony",
    draft = nil,
    loadedKey = nil,
    controls = {},
}

local function LayoutPanels(parent, left, right, ratio)
    local w = parent:GetWidth() or 0
    if type(w) ~= "number" or w < 200 then
        w = 720
    end
    local gap = 10
    local lw = math.floor((w - gap) * (ratio or 0.50))
    left:ClearAllPoints()
    left:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -38)
    left:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0)
    left:SetWidth(lw)
    right:ClearAllPoints()
    right:SetPoint("TOPLEFT", left, "TOPRIGHT", gap, 0)
    right:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
end

local function GetRaidOptions()
    local out = {}
    for _, r in ipairs(ns.Raids and ns.Raids.list or {}) do
        out[#out + 1] = {
            key = r.key,
            label = r.size and string.format("%s (%der)", r.de or r.name, r.size) or (r.de or r.name),
            r = 1, g = 1, b = 1,
        }
    end
    if #out == 0 then
        out[1] = { key = "ony", label = "Onyxias Hort (40er)", r = 1, g = 1, b = 1 }
    end
    return out
end

local function GetLeaderOptions()
    local roster = ns:GetRoster(30)
    local out = {}
    local leaders = RP.GetRaidReqLeaders and RP.GetRaidReqLeaders() or {}
    for _, name in ipairs(leaders) do
        local r, g, b = 1, 1, 1
        if roster and roster.class and roster.class[name] and type(ns.GetClassColor) == "function" then
            r, g, b = ns:GetClassColor(roster.class[name], nil, r, g, b)
        end
        out[#out + 1] = { key = name, label = name, r = r, g = g, b = b }
    end
    if #out == 0 then
        out[1] = { key = "__default__", label = "Standard", r = 0.78, g = 0.82, b = 0.72 }
    end
    return out
end

local function ResolveDefaultLeader()
    local own = OwnName()
    if own ~= "" and IsLeader(own) then
        return own
    end
    if RP.GetTeamLeaderForPlayer then
        local tl = RP.GetTeamLeaderForPlayer(own)
        if tl then
            return tl
        end
    end
    local leaders = RP.GetRaidReqLeaders and RP.GetRaidReqLeaders() or {}
    if leaders[1] then
        return leaders[1]
    end
    return "__default__"
end

local function CanEditCurrent()
    local own = OwnName()
    return own ~= "" and IsLeader(own) and S.selectedLeader == own
end

local function CopyTable(src)
    local out = {}
    for k, v in pairs(src or {}) do
        out[k] = v
    end
    return out
end

local function LoadDraft(force)
    local key = tostring(S.selectedLeader or "") .. "|" .. tostring(S.selectedRaid or "")
    if not force and S.loadedKey == key and S.draft then
        return
    end
    local leader = (S.selectedLeader ~= "__default__") and S.selectedLeader or nil
    local cfg, isCustom, updAt = RP.GetRaidReqs(leader, S.selectedRaid)
    S.draft = CopyTable(cfg)
    S.isCustom = isCustom
    S.updatedAt = updAt
    S.loadedKey = key
end

local function StyleToggleGroup(group, activeVal, enabled)
    for _, item in ipairs(group) do
        local isAct = (item.key == activeVal)
        item.btn:SetLook(isAct and "active" or "plain")
        item.btn:SetEnabled(enabled)
        item.btn:SetAlpha(enabled and 1 or 0.60)
        if item.btn.label then
            if isAct then
                item.btn.label:SetTextColor(1, 0.82, 0.30)
            else
                item.btn.label:SetTextColor(0.84, 0.86, 0.80)
            end
        end
    end
end

local function ShowFeedback(text, isOk)
    local fb = S.controls.feedback
    if not fb then
        return
    end
    if isOk then
        fb:SetTextColor(0.45, 0.88, 0.52)
    else
        fb:SetTextColor(0.75, 0.78, 0.70)
    end
    fb:SetText(text or "")
end

local function UpdateItemHint()
    local hint = S.controls.reqItemHint
    if not hint or not S.draft then
        return
    end
    local id = tonumber(S.draft.reqItemId) or 0
    if id <= 0 then
        hint:SetText("")
        return
    end
    local nm = (C_Item and type(C_Item.GetItemNameByID) == "function") and C_Item.GetItemNameByID(id) or nil
    if type(nm) == "string" and nm ~= "" then
        hint:SetText(nm)
    else
        hint:SetText("Item #" .. tostring(id))
    end
end

local function RefreshControls()
    if not S.root or not S.draft then
        return
    end
    local c = S.controls
    local canEdit = CanEditCurrent()
    local d = S.draft

    if c.leaderDrop then
        c.leaderDrop:SetValue(S.selectedLeader)
    end
    if c.raidDrop then
        c.raidDrop:SetValue(S.selectedRaid)
    end
    if c.saveBtn then
        c.saveBtn:SetShown(canEdit)
    end
    if c.resetBtn then
        c.resetBtn:SetShown(canEdit)
    end
    if c.readonlyText then
        c.readonlyText:SetShown(not canEdit)
        if not canEdit then
            if S.selectedLeader == "__default__" then
                c.readonlyText:SetText("Standardvorgaben (Nur Ansicht)")
            elseif S.isCustom then
                c.readonlyText:SetText("Nur Ansicht – Vorgaben von " .. tostring(S.selectedLeader))
            else
                c.readonlyText:SetText("Nur Ansicht – " .. tostring(S.selectedLeader) .. " nutzt Standard")
            end
        end
    end

    if c.statusLine then
        local raidName = S.selectedRaid
        for _, opt in ipairs(GetRaidOptions()) do
            if opt.key == S.selectedRaid then
                raidName = opt.label
                break
            end
        end
        if S.isCustom and type(S.updatedAt) == "number" and S.updatedAt > 1000000000 and type(date) == "function" then
            c.statusLine:SetText(string.format("Eigene Vorgaben für %s · Stand %s", raidName, date("%d.%m. %H:%M", S.updatedAt)))
            c.statusLine:SetTextColor(0.45, 0.88, 0.52)
        else
            c.statusLine:SetText(string.format("Aeternum-Standardvorgaben für %s", raidName))
            c.statusLine:SetTextColor(0.68, 0.72, 0.62)
        end
    end

    StyleToggleGroup(c.durBtns, d.durRed, canEdit)
    StyleToggleGroup(c.enchBtns, d.enchMode, canEdit)
    StyleToggleGroup(c.flaskBtns, d.flaskMode, canEdit)

    if c.badItemsCheck then
        c.badItemsCheck:SetChecked(d.badItems == true)
        c.badItemsCheck:SetEnabled(canEdit)
        c.badItemsCheck:SetAlpha(canEdit and 1 or 0.60)
    end

    if c.reqItemDrop then
        local presetKey = (d.reqItemId == 0 or d.reqItemId == 15138) and d.reqItemId or -1
        c.reqItemDrop:SetValue(presetKey)
        c.reqItemDrop:SetEnabled(canEdit)
        c.reqItemDrop:SetAlpha(canEdit and 1 or 0.60)
    end
    if c.reqItemBox then
        local showBox = (d.reqItemId ~= 0 and d.reqItemId ~= 15138) or S.customItemMode == true
        c.reqItemBox:SetShown(showBox)
        c.reqItemBox:SetEnabled(canEdit)
        c.reqItemBox:SetAlpha(canEdit and 1 or 0.60)
        if not c.reqItemBox:HasFocus() then
            c.reqItemBox:SetText(d.reqItemId > 0 and tostring(d.reqItemId) or "")
        end
    end
    UpdateItemHint()

    local function SyncStepper(st, val, suffix)
        if not st then return end
        st.valText:SetText((val <= 0) and "Aus" or (tostring(val) .. (suffix or "")))
        st.valText:SetTextColor((val <= 0) and 0.60 or 0.95, (val <= 0) and 0.64 or 0.96, (val <= 0) and 0.56 or 0.90)
        st.minus:SetEnabled(canEdit and val > st.minVal)
        st.plus:SetEnabled(canEdit and val < st.maxVal)
        st.minus:SetAlpha((canEdit and val > st.minVal) and 1 or 0.45)
        st.plus:SetAlpha((canEdit and val < st.maxVal) and 1 or 0.45)
    end
    SyncStepper(c.hpStep, d.hpPot, " Stk.")
    SyncStepper(c.mpStep, d.mpPot, " Stk.")
    SyncStepper(c.foodStep, d.food, " Stk.")
    SyncStepper(c.protStep, d.protCount, " Stk.")

    if c.protDrop then
        c.protDrop:SetValue(d.protType or "none")
        c.protDrop:SetEnabled(canEdit)
        c.protDrop:SetAlpha(canEdit and 1 or 0.60)
    end
    if c.protStep then
        local pActive = canEdit and (d.protType ~= "none")
        c.protStep.minus:SetEnabled(pActive and d.protCount > 0)
        c.protStep.plus:SetEnabled(pActive and d.protCount < 10)
        c.protStep.minus:SetAlpha((pActive and d.protCount > 0) and 1 or 0.45)
        c.protStep.plus:SetAlpha((pActive and d.protCount < 10) and 1 or 0.45)
    end
end

local function CreateSectionLabel(parent, y, text)
    local fs = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    fs:SetPoint("TOPLEFT", parent, "TOPLEFT", 14, y)
    fs:SetText(text)
    fs:SetTextColor(0.78, 0.82, 0.70)
    return fs
end

local function CreateHintLabel(parent, y, text)
    local fs = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    fs:SetPoint("TOPLEFT", parent, "TOPLEFT", 14, y)
    fs:SetPoint("RIGHT", parent, "RIGHT", -14, 0)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(true)
    fs:SetText(text)
    fs:SetTextColor(0.58, 0.62, 0.54)
    return fs
end

local function CreateToggleRow(parent, y, options, getVal, setVal)
    local group = {}
    local x = 14
    for _, opt in ipairs(options) do
        local w = (#opt.label > 14) and 118 or ((#opt.label > 9) and 98 or 56)
        local b = MakeButton(parent, opt.label, w, 22)
        b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
        if b.label and b.label.SetFontObject then
            b.label:SetFontObject("AeternumGameFontNormalSmall")
        end
        b:SetScript("OnClick", function()
            if not CanEditCurrent() then return end
            setVal(opt.key)
            RefreshControls()
        end)
        group[#group + 1] = { key = opt.key, btn = b }
        x = x + w + 5
    end
    return group
end

local function CreateStepperRow(parent, y, labelText, subText, minVal, maxVal, getVal, setVal)
    local lbl = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    lbl:SetPoint("TOPLEFT", parent, "TOPLEFT", 14, y - 3)
    lbl:SetText(labelText)
    lbl:SetTextColor(0.87, 0.89, 0.83)

    if subText and subText ~= "" then
        local sub = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        sub:SetPoint("TOPLEFT", parent, "TOPLEFT", 14, y - 19)
        sub:SetText(subText)
        sub:SetTextColor(0.58, 0.62, 0.54)
    end

    local plus = MakeButton(parent, "+", 24, 22)
    plus:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -14, y)
    plus:SetScript("OnClick", function()
        if not CanEditCurrent() then return end
        local v = math.min(maxVal, getVal() + 1)
        setVal(v)
        RefreshControls()
    end)

    local valText = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    valText:SetPoint("RIGHT", plus, "LEFT", -6, 0)
    valText:SetWidth(54)
    valText:SetJustifyH("CENTER")

    local minus = MakeButton(parent, "−", 24, 22)
    minus:SetPoint("RIGHT", valText, "LEFT", -6, 0)
    minus:SetScript("OnClick", function()
        if not CanEditCurrent() then return end
        local v = math.max(minVal, getVal() - 1)
        setVal(v)
        RefreshControls()
    end)

    return { minus = minus, plus = plus, valText = valText, minVal = minVal, maxVal = maxVal }
end

function RP.RefreshReqsView()
    if not S.root then
        return
    end
    local leaders = RP.GetRaidReqLeaders and RP.GetRaidReqLeaders() or {}
    local found = false
    for _, nm in ipairs(leaders) do
        if nm == S.selectedLeader then
            found = true
            break
        end
    end
    if not found then
        S.selectedLeader = ResolveDefaultLeader()
    end
    LoadDraft(true)
    RefreshControls()
end

function RP.BuildReqsView(parent)
    S.root = parent
    S.selectedLeader = ResolveDefaultLeader()
    S.selectedRaid = "ony"
    S.customItemMode = false
    LoadDraft(true)

    local topBar = CreateFrame("Frame", nil, parent)
    topBar:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    topBar:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 0)
    topBar:SetHeight(32)

    local leaderLbl = topBar:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    leaderLbl:SetPoint("LEFT", topBar, "LEFT", 2, 0)
    leaderLbl:SetText("Raid-Lead:")
    leaderLbl:SetTextColor(0.72, 0.77, 0.63)

    local leaderDrop = ns.UI:CreateDropdown(topBar, 152, "Raid-Lead", S.selectedLeader, GetLeaderOptions, function(key)
        if key then
            S.selectedLeader = key
            S.customItemMode = false
            ShowFeedback("", false)
            LoadDraft(true)
            RefreshControls()
        end
    end, true)
    leaderDrop:SetPoint("LEFT", leaderLbl, "RIGHT", 6, 0)
    S.controls.leaderDrop = leaderDrop

    local raidLbl = topBar:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    raidLbl:SetPoint("LEFT", leaderDrop, "RIGHT", 12, 0)
    raidLbl:SetText("Raid:")
    raidLbl:SetTextColor(0.72, 0.77, 0.63)

    local raidDrop = ns.UI:CreateDropdown(topBar, 185, "Raid wählen", S.selectedRaid, GetRaidOptions, function(key)
        if key then
            S.selectedRaid = key
            S.customItemMode = false
            ShowFeedback("", false)
            LoadDraft(true)
            RefreshControls()
        end
    end, true)
    raidDrop:SetPoint("LEFT", raidLbl, "RIGHT", 6, 0)
    S.controls.raidDrop = raidDrop

    local resetBtn = MakeButton(topBar, "Standard", 82, 24)
    resetBtn:SetPoint("RIGHT", topBar, "RIGHT", 0, 0)
    resetBtn:SetScript("OnClick", function()
        if not CanEditCurrent() then return end
        if RP.ResetRaidReqs(S.selectedRaid) then
            S.customItemMode = false
            LoadDraft(true)
            ShowFeedback("Auf Standard zurückgesetzt & synchronisiert", true)
            RefreshControls()
        end
    end)
    S.controls.resetBtn = resetBtn

    local saveBtn = MakeButton(topBar, "Speichern", 96, 24)
    saveBtn:SetPoint("RIGHT", resetBtn, "LEFT", -6, 0)
    saveBtn:SetScript("OnClick", function()
        if not CanEditCurrent() then return end
        if S.controls.reqItemBox then
            S.controls.reqItemBox:ClearFocus()
            local rawId = tonumber(S.controls.reqItemBox:GetText())
            if S.customItemMode and rawId then
                S.draft.reqItemId = math.max(0, math.floor(rawId))
            end
        end
        if RP.SetRaidReqs(S.selectedRaid, S.draft) then
            LoadDraft(true)
            ShowFeedback("Gespeichert & synchronisiert", true)
            RefreshControls()
            if C_Timer and type(C_Timer.After) == "function" then
                C_Timer.After(4, function()
                    ShowFeedback("", false)
                end)
            end
        end
    end)
    S.controls.saveBtn = saveBtn

    local readonlyText = topBar:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    readonlyText:SetPoint("RIGHT", topBar, "RIGHT", -2, 0)
    readonlyText:SetTextColor(0.68, 0.72, 0.62)
    S.controls.readonlyText = readonlyText

    -- Linkes Panel: Ausrüstung & Haltbarkeit
    local leftPanel = CreateFrame("Frame", nil, parent)
    MakePanelBackdrop(leftPanel, 0.09, 0.11, 0.10, 0.95)
    local leftTitle = leftPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    leftTitle:SetPoint("TOPLEFT", leftPanel, "TOPLEFT", 14, -12)
    leftTitle:SetText("Ausrüstung & Haltbarkeit")
    leftTitle:SetTextColor(1, 0.82, 0.30)

    local leftSep = leftPanel:CreateTexture(nil, "ARTWORK")
    leftSep:SetTexture(WHITE)
    leftSep:SetVertexColor(0.29, 0.33, 0.31, 0.70)
    leftSep:SetHeight(1)
    leftSep:SetPoint("TOPLEFT", leftPanel, "TOPLEFT", 10, -34)
    leftSep:SetPoint("TOPRIGHT", leftPanel, "TOPRIGHT", -10, -34)

    CreateSectionLabel(leftPanel, -48, "Mindest-Haltbarkeit (Rot-Schwelle)")
    S.controls.durBtns = CreateToggleRow(leftPanel, -68, DUR_OPTIONS,
        function() return S.draft.durRed end,
        function(v) S.draft.durRed = v end)
    CreateHintLabel(leftPanel, -95, "Gelb-Warnung automatisch bis +30 % über der Rot-Schwelle.")

    local badCheck = CreateFrame("CheckButton", "AeternumReqBadItemsCheck", leftPanel, "UICheckButtonTemplate")
    badCheck:SetSize(24, 24)
    badCheck:SetPoint("TOPLEFT", leftPanel, "TOPLEFT", 10, -120)
    local badLabel = leftPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    badLabel:SetPoint("LEFT", badCheck, "RIGHT", 4, 0)
    badLabel:SetText("Fehl-Items prüfen (Angel, Reitgerte, Karotte)")
    badLabel:SetTextColor(0.87, 0.89, 0.83)
    badCheck:SetScript("OnClick", function(self)
        if not CanEditCurrent() then
            self:SetChecked(S.draft.badItems == true)
            return
        end
        S.draft.badItems = self:GetChecked() and true or false
    end)
    S.controls.badItemsCheck = badCheck

    CreateSectionLabel(leftPanel, -158, "Verzauberungen (10 Hauptslots)")
    S.controls.enchBtns = CreateToggleRow(leftPanel, -178, ENCH_OPTIONS,
        function() return S.draft.enchMode end,
        function(v) S.draft.enchMode = v end)

    CreateSectionLabel(leftPanel, -216, "Raid-Pflichtitem (optional)")
    local reqItemDrop = ns.UI:CreateDropdown(leftPanel, 240, "Keines", 0, function()
        return REQ_ITEM_PRESETS
    end, function(key)
        if not CanEditCurrent() then return end
        if key == -1 then
            S.customItemMode = true
        else
            S.customItemMode = false
            S.draft.reqItemId = tonumber(key) or 0
        end
        RefreshControls()
    end, true)
    reqItemDrop:SetPoint("TOPLEFT", leftPanel, "TOPLEFT", 14, -236)
    S.controls.reqItemDrop = reqItemDrop

    local reqItemBox = CreateFrame("EditBox", "AeternumReqItemIdBox", leftPanel, "InputBoxTemplate")
    reqItemBox:SetSize(82, 22)
    reqItemBox:SetPoint("LEFT", reqItemDrop, "RIGHT", 10, 0)
    reqItemBox:SetAutoFocus(false)
    reqItemBox:SetNumeric(true)
    reqItemBox:SetMaxLetters(7)
    reqItemBox:SetScript("OnTextChanged", function(self)
        if not CanEditCurrent() then return end
        local n = tonumber(self:GetText())
        if n and n >= 0 then
            S.draft.reqItemId = math.floor(n)
            UpdateItemHint()
        end
    end)
    reqItemBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    reqItemBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    reqItemBox:Hide()
    S.controls.reqItemBox = reqItemBox

    local reqItemHint = leftPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    reqItemHint:SetPoint("TOPLEFT", leftPanel, "TOPLEFT", 14, -266)
    reqItemHint:SetTextColor(0.68, 0.78, 0.62)
    S.controls.reqItemHint = reqItemHint

    local statusLine = leftPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    statusLine:SetPoint("BOTTOMLEFT", leftPanel, "BOTTOMLEFT", 14, 14)
    statusLine:SetPoint("RIGHT", leftPanel, "RIGHT", -14, 0)
    statusLine:SetJustifyH("LEFT")
    S.controls.statusLine = statusLine

    -- Rechtes Panel: Verbrauchsgüter
    local rightPanel = CreateFrame("Frame", nil, parent)
    MakePanelBackdrop(rightPanel, 0.09, 0.11, 0.10, 0.95)
    local rightTitle = rightPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    rightTitle:SetPoint("TOPLEFT", rightPanel, "TOPLEFT", 14, -12)
    rightTitle:SetText("Verbrauchsgüter")
    rightTitle:SetTextColor(1, 0.82, 0.30)

    local rightSep = rightPanel:CreateTexture(nil, "ARTWORK")
    rightSep:SetTexture(WHITE)
    rightSep:SetVertexColor(0.29, 0.33, 0.31, 0.70)
    rightSep:SetHeight(1)
    rightSep:SetPoint("TOPLEFT", rightPanel, "TOPLEFT", 10, -34)
    rightSep:SetPoint("TOPRIGHT", rightPanel, "TOPRIGHT", -10, -34)

    S.controls.hpStep = CreateStepperRow(rightPanel, -48, "Heiltränke / Steine", "Tank & Nahkampf-DD", 0, 20,
        function() return S.draft.hpPot end,
        function(v) S.draft.hpPot = v end)

    S.controls.mpStep = CreateStepperRow(rightPanel, -92, "Manatränke / Runen", "Heiler & Zauber-DD", 0, 20,
        function() return S.draft.mpPot end,
        function(v) S.draft.mpPot = v end)

    CreateSectionLabel(rightPanel, -136, "Fläschchen / Elixiere")
    S.controls.flaskBtns = CreateToggleRow(rightPanel, -156, FLASK_OPTIONS,
        function() return S.draft.flaskMode end,
        function(v) S.draft.flaskMode = v end)

    S.controls.foodStep = CreateStepperRow(rightPanel, -196, "Bufffood", "Für alle Rollen", 0, 20,
        function() return S.draft.food end,
        function(v) S.draft.food = v end)

    CreateSectionLabel(rightPanel, -242, "Schutztränke (raid-spezifisch)")
    local protDrop = ns.UI:CreateDropdown(rightPanel, 185, "Keine", "none", function()
        return PROT_OPTIONS
    end, function(key)
        if not CanEditCurrent() then return end
        local prev = S.draft.protType
        S.draft.protType = key or "none"
        if S.draft.protType == "none" then
            S.draft.protCount = 0
        elseif prev == "none" and S.draft.protCount == 0 then
            S.draft.protCount = 3
        end
        RefreshControls()
    end, true)
    protDrop:SetPoint("TOPLEFT", rightPanel, "TOPLEFT", 14, -262)
    S.controls.protDrop = protDrop

    S.controls.protStep = CreateStepperRow(rightPanel, -262, "", "", 0, 10,
        function() return S.draft.protCount end,
        function(v) S.draft.protCount = v end)

    local feedback = rightPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    feedback:SetPoint("BOTTOMLEFT", rightPanel, "BOTTOMLEFT", 14, 14)
    feedback:SetPoint("RIGHT", rightPanel, "RIGHT", -14, 0)
    feedback:SetJustifyH("LEFT")
    feedback:SetText("")
    S.controls.feedback = feedback

    parent:SetScript("OnSizeChanged", function(self)
        LayoutPanels(self, leftPanel, rightPanel, 0.50)
    end)
    LayoutPanels(parent, leftPanel, rightPanel, 0.50)
    RefreshControls()
end
