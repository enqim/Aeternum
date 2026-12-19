local _, ns = ...

ns.UI = ns.UI or {}

local BUTTON_NAME = "AeternumMinimapButton"
local EDGE_OFFSET = 5
local DEFAULT_ANGLE = 225

local minimapButton
local isDragging = false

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

function ns.UI:UpdateMinimapButtonPosition()
    if not minimapButton or not Minimap then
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

function ns.UI:InitMinimapButton()
    if minimapButton then
        return minimapButton
    end
    if not Minimap then
        return nil
    end

    minimapButton = CreateFrame("Button", BUTTON_NAME, Minimap)
    minimapButton:SetSize(32, 32)
    minimapButton:SetFrameStrata("MEDIUM")
    minimapButton:SetFrameLevel(8)
    minimapButton:EnableMouse(true)
    minimapButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    minimapButton:RegisterForDrag("LeftButton")

    local background = minimapButton:CreateTexture(nil, "BACKGROUND")
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    background:SetSize(20, 20)
    background:SetPoint("CENTER", minimapButton, "CENTER", 0, 0)
    background:SetVertexColor(0, 0, 0, 0.7)

    local icon = minimapButton:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Logo.tga")
    icon:SetSize(20, 20)
    icon:SetPoint("CENTER", minimapButton, "CENTER", 0, 0)

    local border = minimapButton:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT", minimapButton, "TOPLEFT", 0, 0)

    badgeFrame = CreateFrame("Frame", nil, minimapButton)
    badgeFrame:SetSize(18, 18)
    badgeFrame:SetFrameLevel(minimapButton:GetFrameLevel() + 5)
    badgeFrame:SetPoint("TOPRIGHT", minimapButton, "TOPRIGHT", 3, 3)
    local badgeBg = badgeFrame:CreateTexture(nil, "ARTWORK")
    badgeBg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    badgeBg:SetAllPoints(badgeFrame)
    badgeBg:SetVertexColor(0.85, 0.12, 0.10, 1)
    badgeText = badgeFrame:CreateFontString(nil, "OVERLAY", "AeternumGameFontNormalSmall")
    badgeText:SetPoint("CENTER", badgeFrame, "CENTER", 0, 0)
    badgeText:SetTextColor(1, 1, 1)
    ApplyBadge()

    minimapButton:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")

    minimapButton:SetScript("OnMouseDown", function()
        icon:SetPoint("CENTER", minimapButton, "CENTER", 1, -1)
    end)

    minimapButton:SetScript("OnMouseUp", function()
        icon:SetPoint("CENTER", minimapButton, "CENTER", 0, 0)
    end)

    minimapButton:SetScript("OnClick", function(_, button)
        if isDragging then
            return
        end
        if button == "LeftButton" and type(ns.UI.ToggleMainFrame) == "function" then
            ns.UI:ToggleMainFrame()
        elseif button == "RightButton" and type(ns.UI.OpenSettings) == "function" then
            ns.UI:OpenSettings()
        end
    end)

    minimapButton:SetScript("OnDragStart", function(self)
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
        icon:SetPoint("CENTER", minimapButton, "CENTER", 0, 0)
    end)

    minimapButton:SetScript("OnEnter", function(self)
        if isDragging or not GameTooltip then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("Aeternum", 0.72, 0.77, 0.63)
        GameTooltip:AddLine("Linksklick: Fenster öffnen/schließen", 1, 1, 1)
        GameTooltip:AddLine("Rechtsklick: Einstellungen öffnen", 1, 1, 1)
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
