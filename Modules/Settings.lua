local _, ns = ...

local SLIDER_NAME = "AeternumTransparencySlider"
local FONT_SLIDER_NAME = "AeternumFontScaleSlider"

local fontSliderRef, fontLabelRef

local sliderRef
local labelRef
local iconsCheck
local plateCheck
local zoneCheck
local zoneRowsSlider, zoneRowsLabel
local ZONE_ROWS_SLIDER = "AeternumZoneRowsSlider"
local lfgAutoCheck, lfgAllCheck, lfgLevelCheck
local raidCheckAutoCheck
local optionChecks = {}
local SyncChar = function() end
local initializing = false

if type(StaticPopupDialogs) == "table" then
    StaticPopupDialogs["AETERNUM_CONFIRM_RESET_SETTINGS"] = {
        text = "Alle Aeternum-Einstellungen (Filter, Fensterbreite und -position, Transparenz, Schriftgröße, Menüsymbole, Namensplaketten-Logo, Ingame-Fenster, Terminerinnerungen, Minimap-Button) auf Standard zurücksetzen? Gespeicherte Daten bleiben erhalten.",
        button1 = "Ja",
        button2 = "Nein",
        OnAccept = function()
            ns:ResetUISettings()
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

local function SyncSlider()
    if not sliderRef or not labelRef then
        return
    end
    local current = math.floor(ns.UI:GetTransparency() * 100 + 0.5)
    initializing = true
    if iconsCheck then
        iconsCheck:SetChecked(ns.UI:GetMenuIcons())
    end
    if plateCheck then
        plateCheck:SetChecked(ns:GetNameplateIcon())
    end
    if zoneCheck and ns.ZoneMembers and type(ns.ZoneMembers.GetAuto) == "function" then
        zoneCheck:SetChecked(ns.ZoneMembers:GetAuto())
    end
    if zoneRowsSlider and zoneRowsLabel and ns.ZoneMembers and type(ns.ZoneMembers.GetRows) == "function" then
        local rowsNow = ns.ZoneMembers:GetRows()
        zoneRowsSlider:SetValue(rowsNow)
        zoneRowsLabel:SetText(string.format("Spieler ohne Scrollen: %d", rowsNow))
    end
    if lfgAutoCheck and ns.GroupFinderWindow and type(ns.GroupFinderWindow.GetAuto) == "function" then
        lfgAutoCheck:SetChecked(ns.GroupFinderWindow:GetAuto())
    end
    if lfgAllCheck and lfgLevelCheck and ns.GroupFinderWindow and type(ns.GroupFinderWindow.GetLevelOnly) == "function" then
        local lvlOnly = ns.GroupFinderWindow:GetLevelOnly()
        lfgAllCheck:SetChecked(not lvlOnly)
        lfgLevelCheck:SetChecked(lvlOnly)
    end
    if raidCheckAutoCheck and ns.RaidCheck and type(ns.RaidCheck.GetAutoButton) == "function" then
        raidCheckAutoCheck:SetChecked(ns.RaidCheck:GetAutoButton())
    end
    local P = ns.Planner
    if P and P.GetOption then
        for key, c in pairs(optionChecks) do
            c:SetChecked(P.GetOption(key))
        end
    end
    sliderRef:SetValue(current)
    labelRef:SetText(string.format("Transparenz des Fensters: %d %%", current))
    if fontSliderRef and fontLabelRef then
        local percent = math.floor(ns:GetFontScale() * 100 + 0.5)
        fontSliderRef:SetValue(percent)
        fontLabelRef:SetText(string.format("Schriftgröße in allen Fenstern: %d %%", percent))
    end
    initializing = false
end
ns.RefreshSettingsUI = SyncSlider

local function Build(root)
    -- Reiter "Allgemein" (bisherige Einstellungen) und "Termine"
    -- Seitenmenü links (wie im Terminplaner): Allgemein und Termine
    local MENU_W = 184
    local parent = CreateFrame("Frame", nil, root)
    parent:SetPoint("TOPLEFT", root, "TOPLEFT", MENU_W + 14, 0)
    parent:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 0, 0)
    local termine = CreateFrame("Frame", nil, root)
    termine:SetPoint("TOPLEFT", root, "TOPLEFT", MENU_W + 14, 0)
    termine:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 0, 0)
    termine:Hide()
    local charPage = CreateFrame("Frame", nil, root)
    charPage:SetPoint("TOPLEFT", root, "TOPLEFT", MENU_W + 14, 0)
    charPage:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 0, 0)
    charPage:Hide()

    local menu
    local function ShowTab(which)
        parent:SetShown(which == "general")
        termine:SetShown(which == "termine")
        charPage:SetShown(which == "char")
        if menu then
            menu:SetActive(which)
        end
    end
    menu = ns.UI:CreateSideMenu(root, {
        { id = "general", text = "Allgemein", icon = "Interface\\Icons\\INV_Misc_Gear_01" },
        { id = "char", text = "Profil", icon = "Interface\\Icons\\INV_Misc_QuestionMark" },
        { id = "termine", text = "Termine", icon = "Interface\\Icons\\INV_Misc_PocketWatch_01" },
    }, MENU_W, ShowTab)
    ns.SettingsShowTab = ShowTab
    menu:SetPoint("TOPLEFT", root, "TOPLEFT", 0, 0)
    menu:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", 0, 0)

    -- side: nil = volle Breite, "left"/"right" = linke/rechte Hälfte
    local function CreatePanel(y, height, heading, page, side)
        page = page or parent
        local panel = CreateFrame("Frame", nil, page, BackdropTemplateMixin and "BackdropTemplate" or nil)
        if side == "left" then
            panel:SetPoint("TOPLEFT", page, "TOPLEFT", 8, y)
            panel:SetPoint("TOPRIGHT", page, "TOP", -4, y)
        elseif side == "right" then
            panel:SetPoint("TOPLEFT", page, "TOP", 4, y)
            panel:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, y)
        else
            panel:SetPoint("TOPLEFT", page, "TOPLEFT", 8, y)
            panel:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, y)
        end
        panel:SetHeight(height)
        if type(panel.SetBackdrop) == "function" then
            panel:SetBackdrop({
                bgFile = "Interface\\Buttons\\WHITE8x8",
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true,
                tileSize = 16,
                edgeSize = 16,
                insets = { left = 4, right = 4, top = 4, bottom = 4 },
            })
            panel:SetBackdropColor(0.09, 0.11, 0.10, ns.UI:GetOpacity())
            ns.UI:RegisterBackdrop(panel, 0.09, 0.11, 0.10)
            panel:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
        end
        local h = panel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        h:SetPoint("TOPLEFT", panel, "TOPLEFT", 14, -12)
        h:SetTextColor(0.72, 0.77, 0.63)
        h:SetText(heading)
        return panel
    end

    -- Abschnitt 1: Darstellung
    local look = CreatePanel(-6, 126, "Darstellung", nil, "left")

    labelRef = look:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    labelRef:SetPoint("TOPLEFT", look, "TOPLEFT", 14, -32)
    labelRef:SetTextColor(0.87, 0.89, 0.83)

    local slider = CreateFrame("Slider", SLIDER_NAME, look, "OptionsSliderTemplate")
    slider:SetPoint("TOPLEFT", look, "TOPLEFT", 18, -60)
    slider:SetWidth(280)
    slider:SetMinMaxValues(0, 50)
    slider:SetValueStep(1)
    if type(slider.SetObeyStepOnDrag) == "function" then
        slider:SetObeyStepOnDrag(true)
    end
    sliderRef = slider

    local low = _G[SLIDER_NAME .. "Low"]
    local high = _G[SLIDER_NAME .. "High"]
    local text = _G[SLIDER_NAME .. "Text"]
    if low then
        low:SetText("0 %")
    end
    if high then
        high:SetText("50 %")
    end
    if text then
        text:SetText("")
    end

    local hint = look:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    hint:SetPoint("TOPLEFT", look, "TOPLEFT", 14, -92)
    hint:SetPoint("RIGHT", look, "RIGHT", -14, 0)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(true)
    hint:SetTextColor(0.75, 0.78, 0.70)
    hint:SetText("0 % = undurchsichtig (Standard), höchstens 50 % durchsichtig.")

    slider:SetScript("OnValueChanged", function(_, value)
        local percent = math.floor((tonumber(value) or 0) + 0.5)
        labelRef:SetText(string.format("Transparenz des Fensters: %d %%", percent))
        if not initializing then
            ns.UI:SetTransparency(percent / 100)
        end
    end)

    -- Abschnitt 2: Hauptmenü
    local menuPanel = CreatePanel(-6, 126, "Weitere Anzeige", nil, "right")

    iconsCheck = CreateFrame("CheckButton", "AeternumMenuIconsCheck", menuPanel, "UICheckButtonTemplate")
    iconsCheck:SetSize(24, 24)
    iconsCheck:SetPoint("TOPLEFT", menuPanel, "TOPLEFT", 12, -34)
    iconsCheck:SetChecked(ns.UI:GetMenuIcons())
    local iconsLabel = menuPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    iconsLabel:SetPoint("LEFT", iconsCheck, "RIGHT", 4, 0)
    iconsLabel:SetPoint("RIGHT", menuPanel, "RIGHT", -10, 0)
    iconsLabel:SetJustifyH("LEFT")
    iconsLabel:SetWordWrap(false)
    iconsLabel:SetTextColor(0.87, 0.89, 0.83)
    iconsLabel:SetText("Symbole im Hauptmenü anzeigen")
    iconsCheck:SetScript("OnClick", function(self)
        ns.UI:SetMenuIcons(self:GetChecked() and true or false)
    end)

    plateCheck = CreateFrame("CheckButton", "AeternumNameplateIconCheck", menuPanel, "UICheckButtonTemplate")
    plateCheck:SetSize(24, 24)
    plateCheck:SetPoint("TOPLEFT", menuPanel, "TOPLEFT", 12, -64)
    plateCheck:SetChecked(ns:GetNameplateIcon())
    local plateLabel = menuPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    plateLabel:SetPoint("LEFT", plateCheck, "RIGHT", 4, 0)
    plateLabel:SetPoint("RIGHT", menuPanel, "RIGHT", -10, 0)
    plateLabel:SetJustifyH("LEFT")
    plateLabel:SetWordWrap(false)
    plateLabel:SetTextColor(0.87, 0.89, 0.83)
    plateLabel:SetText("Gildenlogo an Namensplaketten")
    plateCheck:SetScript("OnClick", function(self)
        ns:SetNameplateIcon(self:GetChecked() and true or false)
    end)
    plateCheck:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Gildenlogo an Namensplaketten", 1, 0.82, 0)
        GameTooltip:AddLine("Zeigt neben dem Namen jedes Gildenmitglieds das Gildenlogo. Dafür müssen freundliche Namensplaketten an sein (Umschalt+V). Farbe und Plakette bleiben unverändert.", 0.85, 0.85, 0.80, true)
        GameTooltip:Show()
    end)
    plateCheck:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    -- Abschnitt 3: Schriftgröße
    local fontPanel = CreatePanel(-138, 126, "Schrift", nil, "left")

    fontLabelRef = fontPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    fontLabelRef:SetPoint("TOPLEFT", fontPanel, "TOPLEFT", 14, -30)
    fontLabelRef:SetTextColor(0.87, 0.89, 0.83)

    local fontSlider = CreateFrame("Slider", FONT_SLIDER_NAME, fontPanel, "OptionsSliderTemplate")
    fontSlider:SetPoint("TOPLEFT", fontPanel, "TOPLEFT", 18, -58)
    fontSlider:SetWidth(240)
    fontSlider:SetMinMaxValues(80, 130)
    fontSlider:SetValueStep(5)
    if type(fontSlider.SetObeyStepOnDrag) == "function" then
        fontSlider:SetObeyStepOnDrag(true)
    end
    fontSliderRef = fontSlider
    local fLow, fHigh, fText = _G[FONT_SLIDER_NAME .. "Low"], _G[FONT_SLIDER_NAME .. "High"], _G[FONT_SLIDER_NAME .. "Text"]
    if fLow then
        fLow:SetText("80 %")
    end
    if fHigh then
        fHigh:SetText("130 %")
    end
    if fText then
        fText:SetText("")
    end
    local fontHint = fontPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    fontHint:SetPoint("TOPLEFT", fontPanel, "TOPLEFT", 14, -84)
    fontHint:SetPoint("RIGHT", fontPanel, "RIGHT", -14, 0)
    fontHint:SetJustifyH("LEFT")
    fontHint:SetWordWrap(true)
    fontHint:SetTextColor(0.75, 0.78, 0.70)
    fontHint:SetText("100 % = Standard. Gilt für alle Aeternum-Fenster. Bei sehr großer Schrift kann Text in engen Spalten abgeschnitten werden.")
    fontSlider:SetScript("OnValueChanged", function(_, value)
        local percent = math.floor((tonumber(value) or 100) + 0.5)
        fontLabelRef:SetText(string.format("Schriftgröße in allen Fenstern: %d %%", percent))
        if not initializing then
            ns:SetFontScale(percent / 100)
        end
    end)

    -- Abschnitt 4: Zurücksetzen (rechts neben der Schrift)
    local reset = CreatePanel(-138, 126, "Zurücksetzen", nil, "right")

    local resetHint = reset:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    resetHint:SetPoint("TOPLEFT", reset, "TOPLEFT", 14, -30)
    resetHint:SetPoint("RIGHT", reset, "RIGHT", -14, 0)
    resetHint:SetJustifyH("LEFT")
    resetHint:SetWordWrap(true)
    resetHint:SetTextColor(0.75, 0.78, 0.70)
    resetHint:SetText("Setzt Filter, Fensterbreite/-höhe, Position, Transparenz, Schriftgröße, Menüsymbole, Ingame-Fenster, Terminerinnerungen und Minimap-Button auf Standard.")

    local resetButton = CreateFrame("Button", "AeternumResetSettingsButton", reset, "UIPanelButtonTemplate")
    resetButton:SetSize(200, 24)
    resetButton:SetPoint("BOTTOMLEFT", reset, "BOTTOMLEFT", 14, 10)
    resetButton:SetText("Auf Standard zurücksetzen")
    resetButton:SetScript("OnClick", function()
        if type(StaticPopup_Show) == "function" then
            StaticPopup_Show("AETERNUM_CONFIRM_RESET_SETTINGS")
        end
    end)

    -- Abschnitt 5: Über-Block "Ingame-Fenster" (Gildies der Zone + Aktuelle Gruppensuche)
    local winPanel = CreatePanel(-270, 128, "Ingame-Fenster", nil, nil)

    local winHint = winPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    winHint:SetPoint("TOPRIGHT", winPanel, "TOPRIGHT", -14, -12)
    winHint:SetTextColor(0.68, 0.71, 0.65)
    winHint:SetText("Ein-/Ausblenden: Rechtsklick auf den Minimap-Button")

    local winHLine = winPanel:CreateTexture(nil, "BORDER")
    winHLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    winHLine:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    winHLine:SetHeight(ns:PixelSize(winHLine))
    winHLine:SetPoint("TOPLEFT", winPanel, "TOPLEFT", 10, -26)
    winHLine:SetPoint("TOPRIGHT", winPanel, "TOPRIGHT", -10, -26)

    local winVLine = winPanel:CreateTexture(nil, "BORDER")
    winVLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    winVLine:SetVertexColor(0.29, 0.33, 0.31, 0.65)
    winVLine:SetWidth(ns:PixelSize(winVLine))
    winVLine:SetPoint("TOP", winPanel, "TOP", 0, -32)
    winVLine:SetPoint("BOTTOM", winPanel, "BOTTOM", 0, 10)

    local function MakeInfoIcon(parentFrame, anchor, onEnter, onLeave)
        local btn = CreateFrame("Button", nil, parentFrame)
        btn:SetSize(20, 20)
        btn:SetPoint("LEFT", anchor, "RIGHT", 6, 0)
        local ic = btn:CreateTexture(nil, "ARTWORK")
        ic:SetTexture("Interface\\FriendsFrame\\InformationIcon")
        ic:SetAllPoints(btn)
        ic:SetVertexColor(0.66, 0.70, 0.58, 1)
        local hl = btn:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture("Interface\\FriendsFrame\\InformationIcon")
        hl:SetAllPoints(btn)
        hl:SetVertexColor(1, 1, 1, 0.35)
        hl:SetBlendMode("ADD")
        btn:SetScript("OnEnter", onEnter)
        btn:SetScript("OnLeave", onLeave)
        return btn
    end

    -- Linke Spalte: Gildies der Zone
    local zoneTitle = winPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    zoneTitle:SetPoint("TOPLEFT", winPanel, "TOPLEFT", 14, -31)
    zoneTitle:SetTextColor(0.92, 0.92, 0.94)
    zoneTitle:SetText("Gildies der Zone")
    MakeInfoIcon(winPanel, zoneTitle, function(self)
        if ns.ZoneMembers and type(ns.ZoneMembers.ShowInfo) == "function" then
            ns.ZoneMembers:ShowInfo(self, "ANCHOR_RIGHT")
        end
    end, function()
        if ns.ZoneMembers and type(ns.ZoneMembers.HideInfo) == "function" then
            ns.ZoneMembers:HideInfo()
        end
    end)

    zoneCheck = CreateFrame("CheckButton", "AeternumZoneAutoCheck", winPanel, "UICheckButtonTemplate")
    zoneCheck:SetSize(24, 24)
    zoneCheck:SetPoint("TOPLEFT", winPanel, "TOPLEFT", 12, -50)
    zoneCheck:SetChecked(ns.ZoneMembers and type(ns.ZoneMembers.GetAuto) == "function" and ns.ZoneMembers:GetAuto())
    local zoneLabel = winPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    zoneLabel:SetPoint("LEFT", zoneCheck, "RIGHT", 4, 0)
    zoneLabel:SetPoint("RIGHT", winPanel, "TOP", -10, 0)
    zoneLabel:SetJustifyH("LEFT")
    zoneLabel:SetWordWrap(false)
    zoneLabel:SetTextColor(0.87, 0.89, 0.83)
    zoneLabel:SetText("Fenster automatisch anzeigen")
    zoneCheck:SetScript("OnClick", function(self)
        if ns.ZoneMembers and type(ns.ZoneMembers.SetAuto) == "function" then
            ns.ZoneMembers:SetAuto(self:GetChecked() and true or false)
        end
    end)

    zoneRowsLabel = winPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    zoneRowsLabel:SetPoint("TOPLEFT", winPanel, "TOPLEFT", 14, -76)
    zoneRowsLabel:SetTextColor(0.87, 0.89, 0.83)
    local zoneSlider = CreateFrame("Slider", ZONE_ROWS_SLIDER, winPanel, "OptionsSliderTemplate")
    zoneSlider:SetPoint("TOPLEFT", winPanel, "TOPLEFT", 18, -94)
    zoneSlider:SetWidth(210)
    zoneSlider:SetMinMaxValues(5, 20)
    zoneSlider:SetValueStep(1)
    if type(zoneSlider.SetObeyStepOnDrag) == "function" then
        zoneSlider:SetObeyStepOnDrag(true)
    end
    zoneRowsSlider = zoneSlider
    local zLow, zHigh, zText = _G[ZONE_ROWS_SLIDER .. "Low"], _G[ZONE_ROWS_SLIDER .. "High"], _G[ZONE_ROWS_SLIDER .. "Text"]
    if zLow then
        zLow:SetText("5")
    end
    if zHigh then
        zHigh:SetText("20")
    end
    if zText then
        zText:SetText("")
    end
    do
        local rowsNow = (ns.ZoneMembers and type(ns.ZoneMembers.GetRows) == "function") and ns.ZoneMembers:GetRows() or 15
        zoneSlider:SetValue(rowsNow)
        zoneRowsLabel:SetText(string.format("Spieler ohne Scrollen: %d", rowsNow))
    end
    zoneSlider:SetScript("OnValueChanged", function(_, value)
        local n = math.floor((tonumber(value) or 15) + 0.5)
        zoneRowsLabel:SetText(string.format("Spieler ohne Scrollen: %d", n))
        if not initializing and ns.ZoneMembers and type(ns.ZoneMembers.SetRows) == "function" then
            ns.ZoneMembers:SetRows(n)
        end
    end)

    -- Rechte Spalte: Aktuelle Gruppensuche
    local lfgTitle = winPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
    lfgTitle:SetPoint("TOPLEFT", winPanel, "TOP", 14, -31)
    lfgTitle:SetTextColor(0.92, 0.92, 0.94)
    lfgTitle:SetText("Aktuelle Gruppensuche")
    MakeInfoIcon(winPanel, lfgTitle, function(self)
        if ns.GroupFinderWindow and type(ns.GroupFinderWindow.ShowInfo) == "function" then
            ns.GroupFinderWindow:ShowInfo(self, "ANCHOR_RIGHT")
        end
    end, function()
        if ns.GroupFinderWindow and type(ns.GroupFinderWindow.HideInfo) == "function" then
            ns.GroupFinderWindow:HideInfo()
        end
    end)

    lfgAutoCheck = CreateFrame("CheckButton", "AeternumLfgWinAutoCheck", winPanel, "UICheckButtonTemplate")
    lfgAutoCheck:SetSize(24, 24)
    lfgAutoCheck:SetPoint("TOPLEFT", winPanel, "TOP", 12, -50)
    lfgAutoCheck:SetChecked(not (ns.GroupFinderWindow and type(ns.GroupFinderWindow.GetAuto) == "function") or ns.GroupFinderWindow:GetAuto())
    local lfgAutoLabel = winPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    lfgAutoLabel:SetPoint("LEFT", lfgAutoCheck, "RIGHT", 4, 0)
    lfgAutoLabel:SetPoint("RIGHT", winPanel, "TOPRIGHT", -10, 0)
    lfgAutoLabel:SetJustifyH("LEFT")
    lfgAutoLabel:SetWordWrap(false)
    lfgAutoLabel:SetTextColor(0.87, 0.89, 0.83)
    lfgAutoLabel:SetText("Fenster automatisch anzeigen")
    lfgAutoCheck:SetScript("OnClick", function(self)
        if ns.GroupFinderWindow and type(ns.GroupFinderWindow.SetAuto) == "function" then
            ns.GroupFinderWindow:SetAuto(self:GetChecked() and true or false)
        end
    end)

    local lfgFilterLabel = winPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    lfgFilterLabel:SetPoint("TOPLEFT", winPanel, "TOP", 14, -76)
    lfgFilterLabel:SetTextColor(0.75, 0.78, 0.70)
    lfgFilterLabel:SetText("Angezeigte Suchen:")

    local function UpdateLfgModeChecks()
        local lvlOnly = (ns.GroupFinderWindow and type(ns.GroupFinderWindow.GetLevelOnly) == "function") and ns.GroupFinderWindow:GetLevelOnly() or false
        lfgAllCheck:SetChecked(not lvlOnly)
        lfgLevelCheck:SetChecked(lvlOnly)
    end

    lfgAllCheck = CreateFrame("CheckButton", "AeternumLfgWinAllCheck", winPanel, "UICheckButtonTemplate")
    lfgAllCheck:SetSize(22, 22)
    lfgAllCheck:SetPoint("TOPLEFT", winPanel, "TOP", 12, -94)
    local lfgAllLabel = winPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    lfgAllLabel:SetPoint("LEFT", lfgAllCheck, "RIGHT", 2, 0)
    lfgAllLabel:SetTextColor(0.87, 0.89, 0.83)
    lfgAllLabel:SetText("Alle")
    lfgAllCheck:SetScript("OnClick", function()
        if ns.GroupFinderWindow and type(ns.GroupFinderWindow.SetLevelOnly) == "function" then
            ns.GroupFinderWindow:SetLevelOnly(false)
        end
        UpdateLfgModeChecks()
    end)

    lfgLevelCheck = CreateFrame("CheckButton", "AeternumLfgWinLevelCheck", winPanel, "UICheckButtonTemplate")
    lfgLevelCheck:SetSize(22, 22)
    lfgLevelCheck:SetPoint("TOPLEFT", winPanel, "TOP", 110, -94)
    local lfgLevelLabel = winPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    lfgLevelLabel:SetPoint("LEFT", lfgLevelCheck, "RIGHT", 2, 0)
    lfgLevelLabel:SetTextColor(0.87, 0.89, 0.83)
    lfgLevelLabel:SetText("Nur für mein Level")
    lfgLevelCheck:SetScript("OnClick", function()
        if ns.GroupFinderWindow and type(ns.GroupFinderWindow.SetLevelOnly) == "function" then
            ns.GroupFinderWindow:SetLevelOnly(true)
        end
        UpdateLfgModeChecks()
    end)
    UpdateLfgModeChecks()

    -- Abschnitt 6: Pre-Raid-Check (schwebender Ingame-Button)
    local rcPanel = CreatePanel(-404, 62, "Pre-Raid-Check", nil, nil)
    raidCheckAutoCheck = CreateFrame("CheckButton", "AeternumRaidCheckAutoCheck", rcPanel, "UICheckButtonTemplate")
    raidCheckAutoCheck:SetSize(24, 24)
    raidCheckAutoCheck:SetPoint("TOPLEFT", rcPanel, "TOPLEFT", 12, -30)
    raidCheckAutoCheck:SetChecked(not (ns.RaidCheck and type(ns.RaidCheck.GetAutoButton) == "function") or ns.RaidCheck:GetAutoButton())
    local rcLabel = rcPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    rcLabel:SetPoint("LEFT", raidCheckAutoCheck, "RIGHT", 4, 0)
    rcLabel:SetPoint("RIGHT", rcPanel, "RIGHT", -12, 0)
    rcLabel:SetJustifyH("LEFT")
    rcLabel:SetWordWrap(false)
    rcLabel:SetTextColor(0.87, 0.89, 0.83)
    rcLabel:SetText("Schwebenden Raid-Check-Button anzeigen (in Raids & ≤ 30 Min. vor bestätigtem Raid)")
    raidCheckAutoCheck:SetScript("OnClick", function(self)
        if ns.RaidCheck and type(ns.RaidCheck.SetAutoButton) == "function" then
            ns.RaidCheck:SetAutoButton(self:GetChecked() and true or false)
        end
    end)
    raidCheckAutoCheck:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Pre-Raid-Check Button", 1, 0.82, 0)
        GameTooltip:AddLine("Blendet den verschiebbaren Button automatisch in einer Raidgruppe oder bis zu 30 Minuten vor einem bestätigten Gildenraid ein. Die Leiste im Terminplaner (Raids) bleibt immer sichtbar. Zum Testen: /aet rctest.", 0.85, 0.85, 0.80, true)
        GameTooltip:Show()
    end)
    raidCheckAutoCheck:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    -- Reiter "Termine": Erinnerungsfenster
    local rem = CreatePanel(-8, 220, "Erinnerungen", termine)
    local function Check(name, y, text, key)
        local c = CreateFrame("CheckButton", name, rem, "UICheckButtonTemplate")
        c:SetSize(24, 24)
        c:SetPoint("TOPLEFT", rem, "TOPLEFT", 12, y)
        local l = rem:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        l:SetPoint("LEFT", c, "RIGHT", 4, 0)
        l:SetPoint("RIGHT", rem, "RIGHT", -10, 0)
        l:SetJustifyH("LEFT")
        l:SetWordWrap(false)
        l:SetTextColor(0.87, 0.89, 0.83)
        l:SetText(text)
        c:SetScript("OnClick", function(self)
            if ns.Planner and ns.Planner.SetOption then
                ns.Planner.SetOption(key, self:GetChecked() and true or false)
            end
        end)
        optionChecks[key] = c
    end
    Check("AeternumOptInvite", -36, "Einladungsfenster für Raids anzeigen", "invite")
    Check("AeternumOptDay", -66, "Erinnerung am Termintag (alle 2 Stunden)", "day")
    Check("AeternumOptHour", -96, "Erinnerung in den letzten 2 Stunden vor Beginn (stündlich)", "hour")
    Check("AeternumOptSoon", -126, "Erinnerung in den letzten 30 Minuten vor Beginn (alle 10 Minuten)", "soon")
    Check("AeternumOptNotice", -156, "Zur Kenntnisnahme bei neuen Raids anzeigen (Gildenleitung/Offiziere/Banker)", "notice")
    local remHint = rem:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    remHint:SetPoint("TOPLEFT", rem, "TOPLEFT", 14, -190)
    remHint:SetPoint("RIGHT", rem, "RIGHT", -14, 0)
    remHint:SetJustifyH("LEFT")
    remHint:SetWordWrap(true)
    remHint:SetTextColor(0.75, 0.78, 0.70)
    remHint:SetText("Meldungen über verschobene oder abgesagte Termine bleiben immer aktiv.")

    -- Reiter "Profil": Rolle & Skillung | Discord, darunter Twinks
    local role = CreatePanel(-8, 176, "Rolle", charPage, "left")
    local roleHint = role:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    roleHint:SetPoint("TOPLEFT", role, "TOPLEFT", 14, -32)
    roleHint:SetPoint("RIGHT", role, "RIGHT", -14, 0)
    roleHint:SetJustifyH("LEFT")
    roleHint:SetWordWrap(true)
    roleHint:SetTextColor(0.75, 0.78, 0.70)
    roleHint:SetText("Standardrolle im ganzen Addon (bei Terminen änderbar).")
    local ROLE_NAMES = { T = "Tank", H = "Heiler", D = "Schaden" }
    local SPEC_ROLES = {
        protection = { T = true },
        arms = { D = true },
        fury = { D = true },
        holy = { H = true },
        retribution = { D = true },
        discipline = { H = true },
        shadow = { D = true },
        balance = { D = true },
        feral = { T = true, D = true },
        restoration = { H = true },
        elemental = { D = true },
        enhancement = { D = true },
        beastmastery = { D = true },
        marksmanship = { D = true },
        survival = { D = true },
        assassination = { D = true },
        combat = { D = true },
        subtlety = { D = true },
        arcane = { D = true },
        fire = { D = true },
        frost = { D = true },
        affliction = { D = true },
        demonology = { D = true },
        destruction = { D = true },
    }
    local roleButtons = {}
    local rx = 14
    for _, key in ipairs({ "T", "H", "D" }) do
        local b = ns.UI.CreateButton(role, "", 92, 26)
        ns.UI.RoleIconButton(b, key, 18)
        b.label:SetFontObject("AeternumGameFontNormalSmall")
        b.label:SetText(ROLE_NAMES[key])
        b:SetPoint("TOPLEFT", role, "TOPLEFT", rx, -50)
        b:SetScript("OnClick", function()
            ns:SetOwnRole(key)
            if ns.BiSScore and type(ns.BiSScore.RefreshOwn) == "function" then
                ns.BiSScore:RefreshOwn()
            end
            SyncChar()
        end)
        roleButtons[key] = b
        rx = rx + 96
    end
    local useNote = ns.UI.CreateButton(role, "Gildennotiz", 96, 20)
    useNote:SetLook("plain")
    useNote.label:SetFontObject("AeternumGameFontNormalSmall")
    useNote:SetPoint("TOPRIGHT", role, "TOPRIGHT", -12, -7)
    useNote:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Gildennotiz verwenden", 1, 0.82, 0)
            GameTooltip:AddLine("Verwirft die manuelle Auswahl und nutzt wieder die Gildennotiz.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end
    end)
    useNote:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    useNote:SetScript("OnClick", function()
        if ns:GetNoteRole(ns:GetOwnName()) == nil then
            return
        end
        ns:SetOwnRole(nil)
        if ns.BiSScore and type(ns.BiSScore.RefreshOwn) == "function" then
            ns.BiSScore:RefreshOwn()
        end
        SyncChar()
    end)

    local roleSep = role:CreateTexture(nil, "ARTWORK")
    roleSep:SetTexture("Interface\\Buttons\\WHITE8x8")
    roleSep:SetVertexColor(0.29, 0.33, 0.31, 0.65)
    roleSep:SetHeight(ns:PixelSize(roleSep))
    roleSep:SetPoint("TOPLEFT", role, "TOPLEFT", 14, -86)
    roleSep:SetPoint("TOPRIGHT", role, "TOPRIGHT", -14, -86)

    local specTitle = role:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    specTitle:SetPoint("TOPLEFT", role, "TOPLEFT", 14, -94)
    specTitle:SetTextColor(0.72, 0.77, 0.63)
    specTitle:SetText("Skillung")

    local specAuto = ns.UI.CreateButton(role, "Talente", 96, 20)
    specAuto:SetLook("plain")
    specAuto.label:SetFontObject("AeternumGameFontNormalSmall")
    specAuto:SetPoint("TOPRIGHT", role, "TOPRIGHT", -12, -92)
    specAuto:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Talente verwenden", 1, 0.82, 0)
            GameTooltip:AddLine("Verwirft die manuelle Auswahl und nutzt wieder die Talentpunkte.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end
    end)
    specAuto:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    specAuto:SetScript("OnClick", function()
        if ns.BiSScore and type(ns.BiSScore.SetOwnSpec) == "function" then
            ns.BiSScore:SetOwnSpec(nil)
        end
        SyncChar()
    end)

    local specButtons = {}
    local sx = 14
    for i = 1, 3 do
        local b = ns.UI.CreateButton(role, "", 92, 26)
        b.label:SetFontObject("AeternumGameFontNormalSmall")
        b.label:SetWordWrap(false)
        b.label:SetWidth(86)
        b:SetPoint("TOPLEFT", role, "TOPLEFT", sx, -114)
        b:SetScript("OnClick", function(self)
            if self.specKey and ns.BiSScore and type(ns.BiSScore.SetOwnSpec) == "function" then
                ns.BiSScore:SetOwnSpec(self.specKey)
            end
            SyncChar()
        end)
        b:SetScript("OnEnter", function(self)
            if not GameTooltip or not self.specLabel then
                return
            end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:ClearLines()
            GameTooltip:AddLine(self.specLabel, 1, 0.82, 0)
            if self.specHint then
                GameTooltip:AddLine(self.specHint, 0.9, 0.9, 0.9, true)
            end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function()
            if GameTooltip then
                GameTooltip:Hide()
            end
        end)
        specButtons[i] = b
        sx = sx + 96
    end

    local specWarn = role:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    specWarn:SetPoint("TOPLEFT", role, "TOPLEFT", 14, -144)
    specWarn:SetPoint("RIGHT", role, "RIGHT", -14, 0)
    specWarn:SetJustifyH("LEFT")
    specWarn:SetWordWrap(true)
    specWarn:SetTextColor(1, 0.65, 0.20)
    specWarn:SetText("Achtung: Rolle / Skillung passen nicht optimal zueinander")
    specWarn:Hide()

    -- Discord: wird an die Gilde gesendet (außer es kommt aus dem zentralen Mapping)
    local disc = CreatePanel(-8, 176, "Discord", charPage, "right")
    local discHint = disc:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    discHint:SetPoint("TOPLEFT", disc, "TOPLEFT", 14, -32)
    discHint:SetPoint("RIGHT", disc, "RIGHT", -14, 0)
    discHint:SetJustifyH("LEFT")
    discHint:SetWordWrap(true)
    discHint:SetTextColor(0.75, 0.78, 0.70)
    local discBox = CreateFrame("EditBox", "AeternumSettingsDiscordBox", disc, "InputBoxTemplate")
    discBox:SetSize(172, 22)
    discBox:SetAutoFocus(false)
    discBox:SetMaxLetters(32)
    discBox:SetPoint("TOPLEFT", disc, "TOPLEFT", 20, -48)
    local discValue = disc:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    discValue:SetPoint("TOPLEFT", disc, "TOPLEFT", 14, -52)
    discValue:SetPoint("RIGHT", disc, "RIGHT", -14, 0)
    discValue:SetJustifyH("LEFT")
    discValue:SetWordWrap(false)
    ns.UI:SetActiveColor(discValue)
    local discSave = ns.UI.CreateButton(disc, "Speichern", 96, 24)
    discSave:SetPoint("LEFT", discBox, "RIGHT", 8, 0)
    local discFeedback = disc:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    discFeedback:SetPoint("TOPLEFT", disc, "TOPLEFT", 14, -72)
    discFeedback:SetTextColor(0.40, 0.90, 0.40)
    local discSep = disc:CreateTexture(nil, "ARTWORK")
    discSep:SetTexture("Interface\\Buttons\\WHITE8x8")
    discSep:SetVertexColor(0.29, 0.33, 0.31, 0.65)
    discSep:SetHeight(ns:PixelSize(discSep))
    discSep:SetPoint("TOPLEFT", disc, "TOPLEFT", 14, -86)
    discSep:SetPoint("TOPRIGHT", disc, "TOPRIGHT", -14, -86)
    local function SaveDiscord()
        discBox:ClearFocus()
        if ns:SaveOwnDiscord(discBox:GetText() or "") then
            discFeedback:SetText("Gespeichert & gesendet")
        end
    end
    discSave:SetScript("OnClick", SaveDiscord)
    discBox:SetScript("OnEnterPressed", SaveDiscord)
    discBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    local function SyncDiscord()
        discFeedback:SetText("")
        if type(ns.GetOwnDiscordInfo) ~= "function" then
            discBox:Hide(); discSave:Hide(); discValue:Hide()
            return
        end
        local text, mapped = ns:GetOwnDiscordInfo()
        if mapped then
            discBox:Hide()
            discSave:Hide()
            discValue:SetText(text)
            discValue:Show()
            discHint:SetText("Aus dem zentralen Mapping, hier nicht änderbar.")
        else
            discValue:Hide()
            discBox:SetText(text or "")
            discBox:Show()
            discSave:Show()
            discHint:SetText("Wird in der Mitgliederliste angezeigt.")
        end
    end

    -- Twinks: Liste aller eigenen Charaktere, Main oben. Rechtsklick: Als Main setzen / Entfernen
    local tw = CreatePanel(-192, 128, "Twinks", charPage)
    tw:ClearAllPoints()
    tw:SetPoint("TOPLEFT", charPage, "TOPLEFT", 8, -192)
    tw:SetPoint("BOTTOMRIGHT", charPage, "BOTTOMRIGHT", -8, 8)
    local twHint = tw:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    twHint:SetPoint("TOPLEFT", tw, "TOPLEFT", 14, -32)
    twHint:SetPoint("RIGHT", tw, "RIGHT", -14, 0)
    twHint:SetJustifyH("LEFT")
    twHint:SetWordWrap(true)
    twHint:SetTextColor(0.55, 0.59, 0.50)
    twHint:SetText("Rechtsklick auf einen Charakter: als Main setzen oder entfernen.  * = nicht in der Gilde.  Die Gildennotiz gilt als Vorgabe, bis du die Liste selbst änderst.")

    local ROW_H, MAX_ROWS = 28, 12
    local twRows = {}
    local twOffset = 0
    local twData = { list = {}, main = nil, current = "", meta = {} }
    local function ShowRowMenu(name)
        ns.UI:ShowContextMenu({
            { text = "Als Main setzen", onClick = function()
                ns:SetOwnMain(name)
            end },
            { text = "Entfernen", disabled = name == twData.current, onClick = function()
                -- Sicherheitsabfrage Ja/Nein
                if type(StaticPopup_Show) == "function" then
                    StaticPopup_Show("AETERNUM_REMOVE_TWINK", name, nil, name)
                else
                    ns:RemoveOwnTwink(name)
                end
            end },
        })
    end
    for i = 1, MAX_ROWS do
        local row = CreateFrame("Button", nil, tw)
        row:SetHeight(ROW_H)
        row:RegisterForClicks("RightButtonUp")
        row:EnableMouseWheel(true)
        row.hl = row:CreateTexture(nil, "HIGHLIGHT")
        row.hl:SetTexture("Interface\\Buttons\\WHITE8x8")
        row.hl:SetVertexColor(0.66, 0.70, 0.58, 0.16)
        row.hl:SetAllPoints(row)
        -- Zeilenoptik wie in der Mitgliederliste: Twinks leicht getönt, dünne Trennlinie unter jeder Zeile
        row.bg = row:CreateTexture(nil, "BACKGROUND")
        row.bg:SetTexture("Interface\\Buttons\\WHITE8x8")
        row.bg:SetAllPoints(row)
        row.name = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        row.name:SetPoint("LEFT", row, "LEFT", 8, 0)
        row.name:SetWidth(190)
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)
        row.level = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        row.level:SetPoint("LEFT", row, "LEFT", 204, 0)
        row.level:SetWidth(50)
        row.level:SetJustifyH("LEFT")
        row.tag = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        row.tag:SetPoint("LEFT", row, "LEFT", 262, 0)
        row.tag:SetJustifyH("LEFT")
        row.sep = row:CreateTexture(nil, "OVERLAY")
        row.sep:SetTexture("Interface\\Buttons\\WHITE8x8")
        row.sep:SetVertexColor(0.55, 0.60, 0.52, 0.28)
        row.sep:SetHeight(ns:PixelSize(row.sep))
        row.sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
        row.sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
        row:SetScript("OnClick", function(self, button)
            -- Der Main braucht kein Menü (ist schon Main und lässt sich nicht entfernen)
            if button == "RightButton" and self.charName and self.charName ~= twData.main then
                ShowRowMenu(self.charName)
            end
        end)
        row:SetScript("OnMouseWheel", function(_, delta)
            twOffset = math.max(0, twOffset - delta)
            ns.OwnProfileChangedHook()
        end)
        twRows[i] = row
    end

    local twMsg = tw:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    twMsg:SetTextColor(0.90, 0.45, 0.40)
    local addTw = ns.UI.CreateButton(tw, "Twink hinzufügen", 160, 26)
    addTw:SetPoint("BOTTOMLEFT", tw, "BOTTOMLEFT", 14, 10)
    addTw:SetScript("OnClick", function()
        twMsg:SetText("")
        ns.UI:ShowInputDialog({
            title = "Twink hinzufügen",
            text = "Name des Charakters (auch außerhalb der Gilde)",
            accept = "Hinzufügen",
            maxLetters = 40,
            onAccept = function(text)
                local ok, res = ns:AddOwnTwink(text)
                if ok == "confirm" then
                    -- nicht in der Gilde: Namen zur Kontrolle bestätigen lassen
                    ns.UI:ShowInputDialog({
                        id = "Confirm",
                        title = "Nicht in der Gilde",
                        text = string.format("„%s“ ist nicht in der Gilde. Das Addon kann nicht prüfen, ob es den Charakter gibt. Ist der Name richtig geschrieben?", res),
                        accept = "Ja, hinzufügen",
                        cancel = "Nein",
                        noBox = true,
                        onAccept = function()
                            local ok2, err2 = ns:AddOwnTwink(res, true)
                            if not ok2 and ns.OwnProfileMessage then
                                ns.OwnProfileMessage(err2)
                            end
                            return true
                        end,
                    })
                    return true
                end
                return ok, res
            end,
        })
    end)
    local resetTw = ns.UI.CreateButton(tw, "Twinks zurücksetzen", 170, 26)
    resetTw:SetLook("plain")
    resetTw:SetPoint("LEFT", addTw, "RIGHT", 10, 0)
    resetTw:SetScript("OnClick", function()
        ns:AskResetTwinks()
    end)
    resetTw:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Twinks zurücksetzen", 1, 0.82, 0)
            GameTooltip:AddLine("Verwirft deine Änderungen und liest Main und Twinks neu aus den Gildennotizen ein.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end
    end)
    resetTw:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    twMsg:SetPoint("LEFT", resetTw, "RIGHT", 12, 0)
    ns.OwnProfileMessage = function(text)
        twMsg:SetText(text or "")
    end

    local function SyncTwinks()
        if type(ns.GetOwnCharacters) ~= "function" then
            return
        end
        local list, mainName, currentPlayer, meta = ns:GetOwnCharacters()
        twData.list, twData.main, twData.current, twData.meta = list, mainName, currentPlayer, meta
        local areaH = (tw:GetHeight() or 0) - 62 - 46
        local visible = math.max(3, math.min(MAX_ROWS, math.floor(areaH / ROW_H)))
        twOffset = math.max(0, math.min(twOffset, math.max(0, #list - visible)))
        for i = 1, MAX_ROWS do
            local row = twRows[i]
            local name = (i <= visible) and list[twOffset + i] or nil
            if name then
                local info = ns:GetCharInfo(name)
                local r, g, b = ns:GetClassColor(info.class, nil, 0.75, 0.77, 0.72)
                row.charName = name
                row.name:SetText(name .. (info.inGuild == false and "*" or ""))
                row.name:SetTextColor(r, g, b)
                row.level:SetText(info.level and tostring(info.level) or "")
                row.level:SetTextColor(0.75, 0.78, 0.70)
                if name == mainName then
                    row.tag:SetText("Main")
                    row.tag:SetTextColor(ns.UI.ACTIVE[1], ns.UI.ACTIVE[2], ns.UI.ACTIVE[3])
                elseif meta[name] == "note" then
                    row.tag:SetText("aus Gildennotiz")
                    row.tag:SetTextColor(0.55, 0.59, 0.50)
                else
                    row.tag:SetText("")
                end
                if name == mainName then
                    row.bg:SetVertexColor(0.46, 0.53, 0.47, 0)
                else
                    row.bg:SetVertexColor(0.66, 0.70, 0.58, 0.09)
                end
                row.sep:Show()
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", tw, "TOPLEFT", 10, -62 - (i - 1) * ROW_H)
                row:SetPoint("TOPRIGHT", tw, "TOPRIGHT", -10, -62 - (i - 1) * ROW_H)
                row:Show()
            else
                row.charName = nil
                row:Hide()
            end
        end
    end
    tw:SetScript("OnSizeChanged", function()
        SyncTwinks()
    end)
    ns.OwnProfileChangedHook = function()
        SyncChar()
    end

    function SyncChar()
        SyncDiscord()
        SyncTwinks()
        local current = ns:GetOwnRole()
        for key, b in pairs(roleButtons) do
            b:SetLook(current == key and "active" or "plain")
        end
        local hasNoteRole = ns:GetNoteRole(ns:GetOwnName()) ~= nil
        useNote:SetShown(ns:GetOwnRoleSetting() ~= nil and hasNoteRole)
        local S = ns.BiSScore
        local _, classToken = UnitClass("player")
        local specs = (S and type(S.GetClassSpecs) == "function") and S:GetClassSpecs(classToken) or {}
        local savedSpec = (S and type(S.GetOwnSpecSetting) == "function") and S:GetOwnSpecSetting() or nil
        local detectedSpec = (S and type(S.DetectPlayerSpec) == "function") and S:DetectPlayerSpec() or nil
        local effectiveSpec = (S and type(S.GetPreferredPlayerSpec) == "function") and S:GetPreferredPlayerSpec() or nil
        local tabPts = (S and type(S.GetTalentTabPoints) == "function") and S:GetTalentTabPoints() or nil
        for i = 1, 3 do
            local b = specButtons[i]
            local specKey = specs[i]
            if specKey then
                local label = (S and type(S.GetSpecLabel) == "function" and S:GetSpecLabel(specKey)) or specKey
                local pts = tonumber(tabPts and tabPts[i]) or 0
                b.specKey = specKey
                b.specLabel = label
                if specKey == savedSpec then
                    b.specHint = string.format("Manuell festgelegt (%d Talentpunkte)", pts)
                elseif specKey == detectedSpec then
                    b.specHint = string.format("%d Talentpunkte – automatisch erkannt", pts)
                else
                    b.specHint = string.format("%d Talentpunkte – zum Festlegen anklicken", pts)
                end
                b.label:SetText(label)
                b:SetLook(specKey == effectiveSpec and "active" or "plain")
                b:Show()
            else
                b.specKey = nil
                b.specLabel = nil
                b.specHint = nil
                b:Hide()
            end
        end
        specAuto:SetShown(savedSpec ~= nil)
        local mismatch = (current ~= nil) and (effectiveSpec ~= nil) and SPEC_ROLES[effectiveSpec] ~= nil and (not SPEC_ROLES[effectiveSpec][current])
        specWarn:SetShown(mismatch)
        -- Menü-Symbol: Porträt des eigenen Charakters
        local b = menu and menu.buttons and menu.buttons.char
        if b and b.icon and type(SetPortraitTexture) == "function" then
            pcall(SetPortraitTexture, b.icon, "player")
            b.icon:SetTexCoord(0, 1, 0, 1)
        end
    end

    if ns.BiSScore and type(ns.BiSScore.RegisterOnChange) == "function" then
        ns.BiSScore:RegisterOnChange(function()
            if charPage:IsVisible() then
                SyncChar()
            end
        end)
    end

    ShowTab("general")
    SyncSlider()
    SyncChar()
end

ns:RegisterUIReset(function()
    SyncSlider()
    SyncChar()
end)

local function OnShow()
    SyncSlider()
    SyncChar()
end

if type(StaticPopupDialogs) == "table" then
    StaticPopupDialogs["AETERNUM_REMOVE_TWINK"] = {
        text = "Möchtest du %s wirklich aus deiner Twink-Liste entfernen?",
        button1 = YES or "Ja",
        button2 = NO or "Nein",
        OnAccept = function(_, data)
            if type(data) == "string" then
                ns:RemoveOwnTwink(data)
            end
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

-- Öffnet Einstellungen direkt im gewünschten Reiter ("general", "char", "termine")
function ns:OpenSettingsTab(which)
    ns.UI:SelectTab("settings")
    if type(ns.SettingsShowTab) == "function" then
        ns.SettingsShowTab(which)
        SyncChar()
    end
end

ns:RegisterModule({
    id = "settings",
    title = "Einstellungen",
    order = 100,
    gear = true,
    Build = Build,
    OnShow = OnShow,
})
