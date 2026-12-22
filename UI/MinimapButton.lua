local _, ns = ...

ns.UI = ns.UI or {}

local BUTTON_NAME = "AeternumMinimapButton"
local EDGE_OFFSET = 5
local DEFAULT_ANGLE = 225

local minimapButton
local isDragging = false
local usingLDBIcon = false
local ldbIconRef = nil

local function IsManagedByCollector()
    return minimapButton ~= nil and minimapButton:GetParent() ~= Minimap
end

local MINIMAP_SHAPES = {
    ["ROUND"] = { true, true, true, true },
    ["SQUARE"] = { false, false, false, false },
    ["CORNER-TOPLEFT"] = { false, false, false, true },
    ["CORNER-TOPRIGHT"] = { false, false, true, false },
    ["CORNER-BOTTOMLEFT"] = { false, true, false, false },
    ["CORNER-BOTTOMRIGHT"] = { true, false, false, false },
    ["SIDE-LEFT"] = { false, true, false, true },
    ["SIDE-RIGHT"] = { true, false, true, false },
    ["SIDE-TOP"] = { false, false, true, true },
    ["SIDE-BOTTOM"] = { true, true, false, false },
    ["TRICORNER-TOPLEFT"] = { false, true, true, true },
    ["TRICORNER-TOPRIGHT"] = { true, false, true, true },
    ["TRICORNER-BOTTOMLEFT"] = { true, true, false, true },
    ["TRICORNER-BOTTOMRIGHT"] = { true, true, true, false },
}

-- Menü des Minimap-Buttons (Rechtsklick): Gildenmitglieder in der Zone, Aktuelle Gruppensuche, Einstellungen
local minimapMenu, menuCatcher
local MENU_ITEMS = {
    { "Gildies der Zone", function()
        if ns.ZoneMembers and type(ns.ZoneMembers.Toggle) == "function" then
            ns.ZoneMembers:Toggle()
        end
    end },
    { "Aktuelle Gruppensuche", function()
        if ns.GroupFinderWindow and type(ns.GroupFinderWindow.Toggle) == "function" then
            ns.GroupFinderWindow:Toggle()
        end
    end },
    { "Einstellungen", function()
        if type(ns.UI.OpenSettings) == "function" then
            ns.UI:OpenSettings()
        end
    end },
}

local function CloseMinimapMenu()
    if minimapMenu then
        minimapMenu:Hide()
    end
    if menuCatcher then
        menuCatcher:Hide()
    end
end

function ns.UI:ToggleMinimapMenu()
    if minimapMenu and minimapMenu:IsShown() then
        CloseMinimapMenu()
        return
    end
    if not minimapMenu then
        local tpl = BackdropTemplateMixin and "BackdropTemplate" or nil
        minimapMenu = CreateFrame("Frame", nil, UIParent, tpl)
        minimapMenu:SetFrameStrata("FULLSCREEN_DIALOG")
        minimapMenu:SetClampedToScreen(true)
        minimapMenu:SetSize(176, 8 + #MENU_ITEMS * 20)
        if minimapMenu.SetBackdrop then
            minimapMenu:SetBackdrop({
                bgFile = "Interface\\Buttons\\WHITE8x8",
                edgeFile = "Interface\\Buttons\\WHITE8x8",
                edgeSize = 1,
            })
            minimapMenu:SetBackdropColor(0.07, 0.09, 0.09, 0.97)
            minimapMenu:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.95)
        end
        for i, item in ipairs(MENU_ITEMS) do
            local b = CreateFrame("Button", nil, minimapMenu)
            b:SetSize(168, 20)
            b:SetPoint("TOPLEFT", minimapMenu, "TOPLEFT", 4, -4 - (i - 1) * 20)
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(b)
            hl:SetColorTexture(1, 1, 1, 0.12)
            local t = b:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
            t:SetPoint("LEFT", b, "LEFT", 6, 0)
            t:SetText(item[1])
            t:SetTextColor(0.87, 0.89, 0.83)
            b:SetScript("OnClick", function()
                CloseMinimapMenu()
                item[2]()
            end)
        end
        menuCatcher = CreateFrame("Button", nil, UIParent)
        menuCatcher:SetAllPoints(UIParent)
        menuCatcher:SetFrameStrata("FULLSCREEN")
        menuCatcher:RegisterForClicks("AnyUp")
        menuCatcher:SetScript("OnClick", CloseMinimapMenu)
        menuCatcher:Hide()
        minimapMenu:Hide()
    end
    minimapMenu:ClearAllPoints()
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale()
    minimapMenu:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", x / s, y / s)
    menuCatcher:Show()
    minimapMenu:Show()
end

function ns.UI:UpdateMinimapButtonPosition()
    if usingLDBIcon and ldbIconRef then
        if type(AeternumDB) == "table" then
            AeternumDB.minimap = type(AeternumDB.minimap) == "table" and AeternumDB.minimap or {}
            AeternumDB.minimap.minimapPos = (type(AeternumDB.minimapAngle) == "number") and AeternumDB.minimapAngle or DEFAULT_ANGLE
            AeternumDB.minimap.hide = false
            pcall(ldbIconRef.Refresh, ldbIconRef, "Aeternum", AeternumDB.minimap)
        end
        return
    end
    if not minimapButton or not Minimap or IsManagedByCollector() then
        return
    end

    local angle = (type(AeternumDB) == "table" and type(AeternumDB.minimapAngle) == "number")
        and AeternumDB.minimapAngle
        or DEFAULT_ANGLE

    local rad = math.rad(angle)
    local cosA, sinA = math.cos(rad), math.sin(rad)

    local halfW = (Minimap:GetWidth() or 140) / 2 + EDGE_OFFSET
    local halfH = (Minimap:GetHeight() or 140) / 2 + EDGE_OFFSET

    local quadrant = 1
    if cosA < 0 then
        quadrant = quadrant + 1
    end
    if sinA > 0 then
        quadrant = quadrant + 2
    end

    local shape = type(GetMinimapShape) == "function" and GetMinimapShape() or "ROUND"
    local quadrants = MINIMAP_SHAPES[shape] or MINIMAP_SHAPES["ROUND"]

    local x, y
    if quadrants[quadrant] then
        x = cosA * halfW
        y = sinA * halfH
    else
        local diagW = math.sqrt(2 * halfW * halfW) - 10
        local diagH = math.sqrt(2 * halfH * halfH) - 10
        x = math.max(-halfW, math.min(cosA * diagW, halfW))
        y = math.max(-halfH, math.min(sinA * diagH, halfH))
    end

    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

-- Zahl am Minimap-Symbol (z. B. Anzahl der Support-Gespräche); 0 blendet sie aus
local badgeCount = 0
local badgeFrame, badgeText

local function ApplyBadge()
    if not badgeFrame then
        return
    end
    if badgeCount > 0 then
        badgeText:SetText(badgeCount > 99 and "99+" or tostring(badgeCount))
        badgeFrame:Show()
    else
        badgeFrame:Hide()
    end
end

function ns.UI:SetMinimapBadge(n)
    n = tonumber(n) or 0
    if n == badgeCount and badgeFrame then
        return
    end
    badgeCount = n
    ApplyBadge()
end

local function AttachBadge(parentBtn)
    if not parentBtn then
        return
    end
    if not badgeFrame then
        badgeFrame = CreateFrame("Frame", nil, parentBtn)
        badgeFrame:SetSize(18, 18)
        badgeFrame:EnableMouse(false)
        local badgeBg = badgeFrame:CreateTexture(nil, "ARTWORK")
        badgeBg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
        badgeBg:SetAllPoints(badgeFrame)
        badgeBg:SetVertexColor(0.85, 0.12, 0.10, 1)
        badgeText = badgeFrame:CreateFontString(nil, "OVERLAY", "AeternumGameFontNormalSmall")
        badgeText:SetPoint("CENTER", badgeFrame, "CENTER", 0, 0)
        badgeText:SetTextColor(1, 1, 1)
    else
        badgeFrame:SetParent(parentBtn)
    end
    badgeFrame:SetFrameLevel((parentBtn:GetFrameLevel() or 8) + 5)
    badgeFrame:ClearAllPoints()
    badgeFrame:SetPoint("TOPRIGHT", parentBtn, "TOPRIGHT", 3, 3)
    ApplyBadge()
end

function ns.UI:InitMinimapButton()
    if minimapButton then
        return minimapButton
    end
    if not Minimap then
        return nil
    end

    -- Bevorzugt LibDataBroker-1.1 + LibDBIcon-1.0 nutzen, falls durch andere Addons/Sammler geladen
    local libStub = _G.LibStub
    if type(libStub) == "function" or (type(libStub) == "table" and type(libStub.GetLibrary) == "function") then
        local okLDB, ldb = pcall(libStub, "LibDataBroker-1.1", true)
        local okIcon, ldbIcon = pcall(libStub, "LibDBIcon-1.0", true)
        if okLDB and ldb and okIcon and ldbIcon and type(ldbIcon.Register) == "function" then
            if type(AeternumDB) ~= "table" then
                AeternumDB = {}
            end
            if type(AeternumDB.minimap) ~= "table" then
                AeternumDB.minimap = {}
            end
            if type(AeternumDB.minimap.minimapPos) ~= "number" then
                AeternumDB.minimap.minimapPos = (type(AeternumDB.minimapAngle) == "number") and AeternumDB.minimapAngle or DEFAULT_ANGLE
            end
            local dataObj = type(ldb.GetDataObjectByName) == "function" and ldb:GetDataObjectByName("Aeternum") or nil
            if not dataObj and type(ldb.NewDataObject) == "function" then
                dataObj = ldb:NewDataObject("Aeternum", {
                    type = "launcher",
                    text = "Aeternum",
                    icon = "Interface\\AddOns\\Aeternum\\Media\\Logo.tga",
                    OnClick = function(_, button)
                        if button == "LeftButton" and type(ns.UI.ToggleMainFrame) == "function" then
                            ns.UI:ToggleMainFrame()
                        elseif button == "RightButton" then
                            ns.UI:ToggleMinimapMenu()
                        end
                    end,
                    OnTooltipShow = function(tt)
                        if not tt then
                            return
                        end
                        tt:AddLine("Aeternum", 0.72, 0.77, 0.63)
                        tt:AddLine("Linksklick: Fenster öffnen/schließen", 1, 1, 1)
                        tt:AddLine("Rechtsklick: Menü", 1, 1, 1)
                        tt:AddLine("Ziehen: Position am Minimap-Rand ändern", 0.80, 0.80, 0.80)
                    end,
                })
            end
            if dataObj then
                local isReg = (type(ldbIcon.IsRegistered) == "function") and ldbIcon:IsRegistered("Aeternum") or false
                if not isReg then
                    pcall(ldbIcon.Register, ldbIcon, "Aeternum", dataObj, AeternumDB.minimap)
                end
                local btn = (type(ldbIcon.GetMinimapButton) == "function" and ldbIcon:GetMinimapButton("Aeternum"))
                    or _G["LibDBIcon10_Aeternum"]
                if btn then
                    usingLDBIcon = true
                    ldbIconRef = ldbIcon
                    minimapButton = btn
                    AttachBadge(btn)
                    return minimapButton
                end
            end
        end
    end

    -- Fallback ohne LibDBIcon: Standard-LibDBIcon-Geometrie & Sammler-Schutz
    minimapButton = CreateFrame("Button", BUTTON_NAME, Minimap)
    minimapButton:SetSize(31, 31)
    minimapButton:SetFrameStrata("MEDIUM")
    minimapButton:SetFrameLevel(8)
    minimapButton:EnableMouse(true)
    minimapButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    minimapButton:RegisterForDrag("LeftButton")

    local background = minimapButton:CreateTexture(nil, "BACKGROUND")
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    background:SetSize(25, 25)
    background:SetPoint("TOPLEFT", minimapButton, "TOPLEFT", 2, -4)
    background:SetVertexColor(0, 0, 0, 0.7)

    local icon = minimapButton:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Logo.tga")
    icon:SetSize(18, 18)
    icon:SetPoint("CENTER", minimapButton, "CENTER", 0, 1)

    local border = minimapButton:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT", minimapButton, "TOPLEFT", 0, 0)

    minimapButton.icon = icon
    minimapButton.background = background
    minimapButton.border = border

    AttachBadge(minimapButton)

    minimapButton:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")

    minimapButton:SetScript("OnMouseDown", function()
        icon:SetPoint("CENTER", minimapButton, "CENTER", 1, 0)
    end)

    minimapButton:SetScript("OnMouseUp", function()
        icon:SetPoint("CENTER", minimapButton, "CENTER", 0, 1)
    end)

    minimapButton:SetScript("OnClick", function(_, button)
        if isDragging then
            return
        end
        if button == "LeftButton" and type(ns.UI.ToggleMainFrame) == "function" then
            ns.UI:ToggleMainFrame()
        elseif button == "RightButton" then
            ns.UI:ToggleMinimapMenu()
        end
    end)

    minimapButton:SetScript("OnDragStart", function(self)
        if IsManagedByCollector() then
            return
        end
        isDragging = true
        if GameTooltip then
            GameTooltip:Hide()
        end

        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            if not mx or not my or not cx or not cy then
                return
            end

            local scale = Minimap:GetEffectiveScale() or 1
            cx = cx / scale
            cy = cy / scale

            local angle = math.deg(math.atan2(cy - my, cx - mx))
            if angle < 0 then
                angle = angle + 360
            end

            if type(AeternumDB) == "table" then
                AeternumDB.minimapAngle = angle
            end
            ns.UI:UpdateMinimapButtonPosition()
        end)
    end)

    minimapButton:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        isDragging = false
        icon:SetPoint("CENTER", minimapButton, "CENTER", 0, 1)
    end)

    minimapButton:SetScript("OnEnter", function(self)
        if isDragging or not GameTooltip then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("Aeternum", 0.72, 0.77, 0.63)
        GameTooltip:AddLine("Linksklick: Fenster öffnen/schließen", 1, 1, 1)
        GameTooltip:AddLine("Rechtsklick: Menü", 1, 1, 1)
        GameTooltip:AddLine("Ziehen: Position am Minimap-Rand ändern", 0.80, 0.80, 0.80)
        GameTooltip:Show()
    end)

    minimapButton:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    self:UpdateMinimapButtonPosition()

    local refreshFrame = CreateFrame("Frame")
    refreshFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
    refreshFrame:SetScript("OnEvent", function()
        ns.UI:UpdateMinimapButtonPosition()
    end)

    if type(Minimap.HookScript) == "function" then
        Minimap:HookScript("OnSizeChanged", function()
            ns.UI:UpdateMinimapButtonPosition()
        end)
    end

    return minimapButton
end
