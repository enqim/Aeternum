local _, ns = ...

local SLIDER_NAME = "AeternumTransparencySlider"

local sliderRef
local labelRef
local iconsCheck
local roleStatus
local SyncRole = function() end
local initializing = false

if type(StaticPopupDialogs) == "table" then
    StaticPopupDialogs["AETERNUM_CONFIRM_RESET_SETTINGS"] = {
        text = "Alle Aeternum-Einstellungen (Filter, Fensterbreite und -position, Transparenz, Menüsymbole, Minimap-Button) auf Standard zurücksetzen? Gespeicherte Daten bleiben erhalten.",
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
    sliderRef:SetValue(current)
    labelRef:SetText(string.format("Transparenz des Fensters: %d %%", current))
    initializing = false
    SyncRole()
end

local function Build(parent)
    local title = parent:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, -8)
    title:SetText("Einstellungen")
    title:SetTextColor(0.72, 0.77, 0.63)

    local function CreatePanel(y, height, heading, half)
        local panel = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        if half == "left" then
            panel:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, y)
            panel:SetPoint("TOPRIGHT", parent, "TOP", -4, y)
        elseif half == "right" then
            panel:SetPoint("TOPLEFT", parent, "TOP", 4, y)
            panel:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -8, y)
        else
            panel:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, y)
            panel:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -8, y)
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
        local h = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        h:SetPoint("TOPLEFT", panel, "TOPLEFT", 14, -12)
        h:SetTextColor(0.72, 0.77, 0.63)
        h:SetText(heading)
        return panel
    end

    -- Abschnitt 1: Darstellung
    local look = CreatePanel(-44, 150, "Darstellung", "left")

    labelRef = look:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    labelRef:SetPoint("TOPLEFT", look, "TOPLEFT", 14, -40)
    labelRef:SetTextColor(0.87, 0.89, 0.83)

    local slider = CreateFrame("Slider", SLIDER_NAME, look, "OptionsSliderTemplate")
    slider:SetPoint("TOPLEFT", look, "TOPLEFT", 18, -76)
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

    local hint = look:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    hint:SetPoint("TOPLEFT", look, "TOPLEFT", 14, -112)
    hint:SetTextColor(0.75, 0.78, 0.70)
    hint:SetText("0 % = undurchsichtig (Standard), höchstens 50 % durchsichtig.")

    slider:SetScript("OnValueChanged", function(_, value)
        local percent = math.floor((tonumber(value) or 0) + 0.5)
        labelRef:SetText(string.format("Transparenz des Fensters: %d %%", percent))
        if not initializing then
            ns.UI:SetTransparency(percent / 100)
        end
    end)

    -- Abschnitt 1b: Standardrolle des aktuellen Charakters (Gruppensuche, Mitgliederliste)
    local role = CreatePanel(-44, 150, "Meine Standardrolle", "right")
    local roleHint = role:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    roleHint:SetPoint("TOPLEFT", role, "TOPLEFT", 14, -34)
    roleHint:SetPoint("RIGHT", role, "RIGHT", -14, 0)
    roleHint:SetJustifyH("LEFT")
    roleHint:SetWordWrap(true)
    roleHint:SetTextColor(0.75, 0.78, 0.70)
    roleHint:SetText("Gilt für den aktuellen Charakter in Gruppensuche und Mitgliederliste.")
    local roleButtons = {}
    for i, def in ipairs({ { "T", "Tank" }, { "H", "Heiler" }, { "D", "DD" } }) do
        local b = ns.UI.CreateButton(role, def[2], 88, 30)
        b:SetPoint("TOPLEFT", role, "TOPLEFT", 14 + (i - 1) * 94, -66)
        b:SetScript("OnClick", function()
            ns:SetOwnRole(def[1])
            SyncRole()
        end)
        roleButtons[def[1]] = b
    end
    local useNote = ns.UI.CreateButton(role, "Gildennotiz verwenden", 160, 22)
    useNote:SetLook("plain")
    useNote:SetPoint("TOPLEFT", role, "TOPLEFT", 14, -102)
    useNote:SetScript("OnClick", function()
        ns:SetOwnRole(nil)
        SyncRole()
    end)
    roleStatus = role:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    roleStatus:SetPoint("LEFT", useNote, "RIGHT", 10, 0)
    roleStatus:SetTextColor(0.55, 0.59, 0.50)
    SyncRole = function()
        local setting = type(ns.GetOwnRoleSetting) == "function" and ns:GetOwnRoleSetting() or nil
        for key, b in pairs(roleButtons) do
            b:SetLook(setting == key and "active" or "plain")
        end
        if setting then
            roleStatus:SetText("")
        else
            local noteRole = type(ns.GetOwnRole) == "function" and ns:GetOwnRole() or nil
            roleStatus:SetText(noteRole and ("Notiz: " .. ({ T = "Tank", H = "Heiler", D = "DD" })[noteRole]) or "Keine Vorgabe")
        end
    end

    -- Abschnitt 2: Hauptmenü
    local menu = CreatePanel(-214, 80, "Hauptmenü")

    iconsCheck = CreateFrame("CheckButton", "AeternumMenuIconsCheck", menu, "UICheckButtonTemplate")
    iconsCheck:SetSize(24, 24)
    iconsCheck:SetPoint("TOPLEFT", menu, "TOPLEFT", 12, -36)
    iconsCheck:SetChecked(ns.UI:GetMenuIcons())
    local iconsLabel = menu:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    iconsLabel:SetPoint("LEFT", iconsCheck, "RIGHT", 4, 0)
    iconsLabel:SetTextColor(0.87, 0.89, 0.83)
    iconsLabel:SetText("Symbole im Hauptmenü anzeigen")
    iconsCheck:SetScript("OnClick", function(self)
        ns.UI:SetMenuIcons(self:GetChecked() and true or false)
    end)

    -- Abschnitt 3: Zurücksetzen
    local reset = CreatePanel(-314, 120, "Zurücksetzen")

    local resetHint = reset:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    resetHint:SetPoint("TOPLEFT", reset, "TOPLEFT", 14, -40)
    resetHint:SetTextColor(0.75, 0.78, 0.70)
    resetHint:SetText("Setzt Filter, Fensterbreite/-höhe, Position, Transparenz, Menüsymbole und Minimap-Button auf Standard.")

    local resetButton = CreateFrame("Button", "AeternumResetSettingsButton", reset, "UIPanelButtonTemplate")
    resetButton:SetSize(200, 24)
    resetButton:SetPoint("TOPLEFT", reset, "TOPLEFT", 14, -72)
    resetButton:SetText("Auf Standard zurücksetzen")
    resetButton:SetScript("OnClick", function()
        if type(StaticPopup_Show) == "function" then
            StaticPopup_Show("AETERNUM_CONFIRM_RESET_SETTINGS")
        end
    end)

    SyncSlider()
end

ns:RegisterUIReset(function()
    SyncSlider()
end)

local function OnShow()
    SyncSlider()
end

ns:RegisterModule({
    id = "settings",
    title = "Einstellungen",
    order = 100,
    gear = true,
    Build = Build,
    OnShow = OnShow,
})
