local _, ns = ...

-- Gildenlogo an den Namensplaketten von Gildenmitgliedern (offene Welt), damit man sie sofort erkennt.
-- Erkannt wird über den Gildennamen, den der Client für die Einheit liefert; Schriftfarbe und Plakette
-- selbst bleiben unverändert (wichtig im PvP). Es gibt keinen Takt: nur Ereignisse beim Erscheinen und
-- Verschwinden einer Plakette. Ein-/ausschaltbar unter Einstellungen -> Allgemein (Standard: an).

local TEXTURE = "Interface\\AddOns\\Aeternum\\Media\\Logo.tga"
local ICON_SIZE = 32
local MAX_RETRIES = 2
local RETRY_DELAY = 1

function ns:GetNameplateIcon()
    return not (type(AeternumDB) == "table" and AeternumDB.nameplateIcon == false)
end

local function IsGuildmate(unit)
    if type(unit) ~= "string" or type(UnitExists) ~= "function" or not UnitExists(unit) then
        return false, false
    end
    if not UnitIsPlayer(unit) or UnitIsUnit(unit, "player") then
        return false, false
    end
    local guild = GetGuildInfo(unit)
    if guild == nil then
        return false, true -- Gilde (noch) nicht bekannt: später erneut prüfen
    end
    return guild == ns.GUILD_NAME, false
end

local function GetPlate(unit)
    if type(C_NamePlate) == "table" and type(C_NamePlate.GetNamePlateForUnit) == "function" then
        local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
        if ok then
            return plate
        end
    end
    return nil
end

local function PlateIcon(plate)
    local icon = plate.AeternumGuildIcon
    if not icon then
        icon = plate:CreateTexture(nil, "OVERLAY")
        icon:SetTexture(TEXTURE)
        icon:SetSize(ICON_SIZE, ICON_SIZE)
        plate.AeternumGuildIcon = icon
    end
    -- links vom Namen der Blizzard-Plakette; wird sie von einem Plaketten-Addon (Plater, ElvUI ...) ausgeblendet
    -- und ersetzt, sitzt das Logo mittig über der Plakette. Interna fremder Addons werden nicht angefasst.
    local blizz = plate.UnitFrame
    local nameText = blizz and blizz.name
    local blizzVisible = blizz and type(blizz.IsShown) == "function" and blizz:IsShown()
        and (type(blizz.GetAlpha) ~= "function" or blizz:GetAlpha() > 0.01)
    icon:ClearAllPoints()
    if blizzVisible and nameText and type(nameText.GetObjectType) == "function" then
        icon:SetPoint("RIGHT", nameText, "LEFT", -2, 0)
    else
        icon:SetPoint("BOTTOM", plate, "TOP", 0, 2)
    end
    return icon
end

local function Update(unit, attempt)
    local plate = GetPlate(unit)
    if not plate then
        return
    end
    local mate, retry = false, false
    if ns.initialized and ns:GetNameplateIcon() then
        mate, retry = IsGuildmate(unit)
    end
    if mate then
        PlateIcon(plate):Show()
        -- Plaketten-Addons ändern die Plakette oft erst nach unserem Ereignis: Position kurz danach nochmal setzen
        if (attempt or 0) == 0 and type(C_Timer) == "table" and type(C_Timer.After) == "function" then
            C_Timer.After(0.2, function()
                if GetPlate(unit) == plate and plate.AeternumGuildIcon and plate.AeternumGuildIcon:IsShown() then
                    PlateIcon(plate)
                end
            end)
        end
    elseif plate.AeternumGuildIcon then
        plate.AeternumGuildIcon:Hide()
    end
    if retry and (attempt or 0) < MAX_RETRIES and type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(RETRY_DELAY, function()
            -- nur wenn die Plakette noch zu derselben Einheit gehört
            if GetPlate(unit) == plate then
                Update(unit, (attempt or 0) + 1)
            end
        end)
    end
end

local function Remove(unit)
    local plate = GetPlate(unit)
    if plate and plate.AeternumGuildIcon then
        plate.AeternumGuildIcon:Hide()
    end
end

-- Alle sichtbaren Plaketten neu bewerten (z. B. nach Umschalten der Option)
function ns:RefreshNameplateIcons()
    if type(C_NamePlate) ~= "table" or type(C_NamePlate.GetNamePlates) ~= "function" then
        return
    end
    for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
        local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
        if unit then
            Update(unit, 0)
        elseif plate.AeternumGuildIcon then
            plate.AeternumGuildIcon:Hide()
        end
    end
end

function ns:SetNameplateIcon(enabled)
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    if enabled then
        AeternumDB.nameplateIcon = nil
    else
        AeternumDB.nameplateIcon = false
    end
    self:RefreshNameplateIcons()
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("NAME_PLATE_UNIT_ADDED")
frame:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:SetScript("OnEvent", function(_, event, unit)
    if event == "PLAYER_ENTERING_WORLD" then
        ns:RefreshNameplateIcons() -- nach Zonenwechsel
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        Update(unit, 0)
    else
        Remove(unit)
    end
end)
