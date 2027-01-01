local _, ns = ...

local ROW_HEIGHT = 28


local NAME_X = 26

local PROFESSIONS = {
    alchemy = {
        label = "Alchemie",
        icon = "Interface\\Icons\\Trade_Alchemy",
        order = 1,
    },
    blacksmithing = {
        label = "Schmiedekunst",
        icon = "Interface\\Icons\\Trade_BlackSmithing",
        order = 2,
    },
    enchanting = {
        label = "Verzauberkunst",
        icon = "Interface\\Icons\\Trade_Engraving",
        order = 3,
    },
    engineering = {
        label = "Ingenieurskunst",
        icon = "Interface\\Icons\\Trade_Engineering",
        order = 4,
    },
    herbalism = {
        label = "Kräuterkunde",
        icon = "Interface\\Icons\\Trade_Herbalism",
        order = 5,
    },
    leatherworking = {
        label = "Lederverarbeitung",
        icon = "Interface\\Icons\\INV_Misc_ArmorKit_17",
        order = 6,
    },
    mining = {
        label = "Bergbau",
        icon = "Interface\\Icons\\Trade_Mining",
        order = 7,
    },
    skinning = {
        label = "Kürschnerei",
        icon = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
        order = 8,
    },
    tailoring = {
        label = "Schneiderei",
        icon = "Interface\\Icons\\Trade_Tailoring",
        order = 9,
    },
    cooking = {
        label = "Kochen",
        icon = "Interface\\Icons\\INV_Misc_Food_15",
        order = 10,
    },
}

ns.ProfessionMeta = PROFESSIONS

local function GetProfessionMeta(key)
    local meta = PROFESSIONS[key]
    if meta then
        return meta
    end

    local fallbackLabel = tostring(key or "Unbekannt")
    if fallbackLabel ~= "" then
        fallbackLabel = string.upper(fallbackLabel:sub(1, 1)) .. fallbackLabel:sub(2)
    end

    return {
        label = fallbackLabel,
        icon = "Interface\\Icons\\INV_Misc_QuestionMark",
        order = 999,
    }
end

local ADDON_ICON_SIZE = 16
local SKILL_W = 50
local BOOK_W = 68
local ACTION_SIZE = 18
local RECIPEBOOK_PROFS = {
    enchanting = true,
    blacksmithing = true,
    leatherworking = true,
    alchemy = true,
    tailoring = true,
    engineering = true,
    cooking = true,
    mining = true,
}
local RECIPEBOOK_PROF_ORDER = {
    "alchemy",
    "engineering",
    "leatherworking",
    "blacksmithing",
    "tailoring",
    "enchanting",
    "cooking",
    "mining",
}

local PROF_COLORS = {
    alchemy = { 0.35, 0.80, 0.50 },
    blacksmithing = { 0.85, 0.55, 0.30 },
    enchanting = { 0.68, 0.48, 0.92 },
    engineering = { 0.92, 0.82, 0.32 },
    herbalism = { 0.50, 0.82, 0.32 },
    leatherworking = { 0.78, 0.58, 0.38 },
    mining = { 0.62, 0.68, 0.74 },
    skinning = { 0.82, 0.68, 0.52 },
    tailoring = { 0.88, 0.42, 0.62 },
    cooking = { 0.92, 0.58, 0.38 },
}

local rootFrame
local classDropdown
local profDropdown
local scrollFrame
local scrollChild
local statusText
local emptyText
local rowPool = {}

local headerFrame
local nameHeaderText
local addonHeaderBtn
local skillHeaderText
local bookHeaderText, bookHeaderBtn
local twinkHeaderText
local actionsHeaderText

local selectedProfession = nil
local searchQuery = ""
local recipeFilter = nil
local recipeChip
local onlineCheckW, maxCheckW, recipesCheckW, searchBoxW
local resetFiltersBtn
local classFilter = nil
local sortKey = nil
local sortAsc = true
local onlineOnly = false
local maxSkillOnly = true
local recipesOnly = false
local lastRenderKey = nil
local currentAvailWidth = 700

local LOCKPICK = {
    active = false,
    btn = nil,
    boxes = {
        { skill = 70,  label = "Eisenschließkassette / Schwerer Plunder" },
        { skill = 125, label = "Stahlschließkassette" },
        { skill = 175, label = "Mithrilschließkassette" },
        { skill = 225, label = "Thorium- / Eterniumschließkassette" },
    },
}

local function RefreshLockpickButton()
    if LOCKPICK.btn then
        LOCKPICK.btn:SetLook(LOCKPICK.active and "active" or "plain")
        if LOCKPICK.btn.icon then
            LOCKPICK.btn.icon:SetAlpha(LOCKPICK.active and 1 or 0.85)
        end
    end
    local dim = LOCKPICK.active and 0.55 or 1
    if classDropdown then
        classDropdown:SetAlpha(dim)
    end
    if profDropdown then
        profDropdown:SetAlpha(dim)
    end
    if recipesCheckW then
        recipesCheckW:SetAlpha(dim)
    end
end

local function Msg(text)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ccffAeternum:|r " .. tostring(text))
    end
end

local function WhisperPlayer(player)
    if not player or type(ChatFrame_SendTell) ~= "function" then
        return
    end
    local target = (player.isOnline and player.name) or player.twink or player.name
    if type(target) == "string" and target ~= "" then
        ChatFrame_SendTell(target)
    end
end

-- Linksklick: Rezeptbuch mit den Rezepten des Handwerkers. Bei "Alle Berufe" alle Berufe des Chars.
-- Anflüstern läuft nur über die Sprechblase.
local function OpenRecipes(player)
    if not player or player.isLockpicker or LOCKPICK.active or not ns.RecipeBook or type(ns.RecipeBook.ShowCrafter) ~= "function" then
        return
    end
    local category
    if selectedProfession ~= nil then
        local profKey = (player.entry and player.entry.profKey) or selectedProfession
        if RECIPEBOOK_PROFS[profKey] then
            category = profKey
        end
    else
        category = "all" -- auch ohne eingetragene Rezepte öffnen, damit der Klick immer etwas bewirkt
    end
    if category then
        if GameTooltip then
            GameTooltip:Hide()
        end
        ns.RecipeBook:ShowCrafter(player.name, category)
    end
end

-- Fenster mit dem Namen zum Kopieren (Strg+C), z. B. für den Postversand.
local mailPopup
local function ShowMailPopup(name)
    if type(name) ~= "string" or name == "" then
        return
    end
    if not mailPopup then
        local WHITE = "Interface\\Buttons\\WHITE8x8"
        local f = CreateFrame("Frame", "AeternumMailNamePopup", UIParent)
        f:SetSize(330, 150)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
        f:SetFrameStrata("FULLSCREEN_DIALOG")
        f:SetFrameLevel(100)
        f:SetToplevel(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:SetClampedToScreen(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)

        local function Tex(parent, layer, r1, g1, b1, a1)
            local t = parent:CreateTexture(nil, layer)
            t:SetTexture(WHITE)
            t:SetVertexColor(r1, g1, b1, a1 or 1)
            return t
        end
        local function Border(parent, r1, g1, b1, a1)
            local px = 1
            local top = Tex(parent, "BORDER", r1, g1, b1, a1)
            top:SetHeight(px); top:SetPoint("TOPLEFT"); top:SetPoint("TOPRIGHT")
            local bot = Tex(parent, "BORDER", r1, g1, b1, a1)
            bot:SetHeight(px); bot:SetPoint("BOTTOMLEFT"); bot:SetPoint("BOTTOMRIGHT")
            local lft = Tex(parent, "BORDER", r1, g1, b1, a1)
            lft:SetWidth(px); lft:SetPoint("TOPLEFT"); lft:SetPoint("BOTTOMLEFT")
            local rgt = Tex(parent, "BORDER", r1, g1, b1, a1)
            rgt:SetWidth(px); rgt:SetPoint("TOPRIGHT"); rgt:SetPoint("BOTTOMRIGHT")
        end

        -- Schatten und Hintergrund
        local shadow = Tex(f, "BACKGROUND", 0, 0, 0, 0.55)
        shadow:SetPoint("TOPLEFT", f, "TOPLEFT", -4, 4)
        shadow:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 4, -4)
        local bg = Tex(f, "BACKGROUND", 0.16, 0.19, 0.17, 1)
        bg:SetAllPoints(f)
        Border(f, 0.80, 0.84, 0.70, 1)

        -- Kopfzeile
        local header = CreateFrame("Frame", nil, f)
        header:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
        header:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
        header:SetHeight(32)
        local headerBg = Tex(header, "BACKGROUND", 0.26, 0.31, 0.27, 1)
        headerBg:SetAllPoints(header)
        local accent = Tex(header, "ARTWORK", 1, 0.82, 0, 1)
        accent:SetHeight(2)
        accent:SetPoint("BOTTOMLEFT"); accent:SetPoint("BOTTOMRIGHT")
        local icon = header:CreateTexture(nil, "ARTWORK")
        icon:SetSize(20, 20)
        icon:SetPoint("LEFT", header, "LEFT", 10, 0)
        icon:SetTexture("Interface\\Icons\\INV_Letter_15")
        icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
        local title = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        title:SetPoint("LEFT", icon, "RIGHT", 8, 0)
        title:SetText("Post senden an")
        title:SetTextColor(1, 0.82, 0)

        local x = CreateFrame("Button", nil, header)
        x:SetSize(22, 22)
        x:SetPoint("RIGHT", header, "RIGHT", -6, 0)
        local xBg = Tex(x, "BACKGROUND", 0.14, 0.17, 0.16, 1)
        xBg:SetAllPoints(x)
        local xHl = Tex(x, "HIGHLIGHT", 0.85, 0.30, 0.30, 0.55)
        xHl:SetAllPoints(x)
        local xLabel = x:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        xLabel:SetPoint("CENTER", x, "CENTER", 0, 1)
        xLabel:SetText("x")
        xLabel:SetTextColor(0.93, 0.94, 0.89)
        x:SetScript("OnClick", function() f:Hide() end)

        -- Namensfeld
        local boxFrame = CreateFrame("Frame", nil, f)
        boxFrame:SetSize(290, 36)
        boxFrame:SetPoint("TOP", header, "BOTTOM", 0, -16)
        local boxBg = Tex(boxFrame, "BACKGROUND", 0.07, 0.09, 0.08, 1)
        boxBg:SetAllPoints(boxFrame)
        Border(boxFrame, 0.55, 0.60, 0.52, 1)

        local eb = CreateFrame("EditBox", nil, boxFrame)
        eb:SetPoint("TOPLEFT", boxFrame, "TOPLEFT", 8, -4)
        eb:SetPoint("BOTTOMRIGHT", boxFrame, "BOTTOMRIGHT", -8, 4)
        eb:SetFontObject("AeternumGameFontHighlightLarge")
        eb:SetJustifyH("CENTER")
        eb:SetAutoFocus(false)
        eb:SetMaxLetters(60)
        eb:SetScript("OnEscapePressed", function() f:Hide() end)
        eb:SetScript("OnEnterPressed", function() f:Hide() end)
        eb:SetScript("OnTextChanged", function(self)
            if self.fixedText and self:GetText() ~= self.fixedText then
                self:SetText(self.fixedText)
                self:HighlightText()
            end
        end)
        f.editBox = eb

        local hint = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        hint:SetPoint("TOP", boxFrame, "BOTTOM", 0, -8)
        hint:SetText("Strg+C zum Kopieren, dann im Briefkasten einfügen")
        hint:SetTextColor(0.78, 0.82, 0.72)

        -- Schließen-Button
        local close = CreateFrame("Button", nil, f)
        close:SetSize(110, 24)
        close:SetPoint("BOTTOM", f, "BOTTOM", 0, 12)
        local cBg = Tex(close, "BACKGROUND", 0.30, 0.34, 0.31, 1)
        cBg:SetAllPoints(close)
        Border(close, 0.66, 0.70, 0.58, 1)
        local cHl = Tex(close, "HIGHLIGHT", 1, 1, 1, 0.12)
        cHl:SetAllPoints(close)
        local cLabel = close:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        cLabel:SetPoint("CENTER", close, "CENTER", 0, 0)
        cLabel:SetText("Schließen")
        cLabel:SetTextColor(0.93, 0.94, 0.89)
        close:SetScript("OnClick", function() f:Hide() end)

        if type(UISpecialFrames) == "table" then
            table.insert(UISpecialFrames, "AeternumMailNamePopup")
        end
        mailPopup = f
    end
    mailPopup.editBox.fixedText = name
    mailPopup.editBox:SetText(name)
    mailPopup:Show()
    mailPopup.editBox:SetFocus()
    mailPopup.editBox:HighlightText()
end

local function ComputeLayout(availWidth, allMode)
    local w = (type(availWidth) == "number" and availWidth > 200) and availWidth or 560
    if allMode then
        local nameW = math.floor(math.max(120, math.min(175, w * 0.24)))
        local twinkW = math.floor(math.max(90, math.min(140, w * 0.18)))
        local twinkX = NAME_X + nameW + 10
        local profsX = twinkX + twinkW + 10
        local actionsX = math.max(profsX + 90 + BOOK_W + 22, w - 54)
        local bookX = actionsX - BOOK_W - 12
        local profsW = math.max(90, bookX - profsX - 10)
        return {
            allMode = true,
            availWidth = w,
            nameW = nameW,
            twinkW = twinkW,
            twinkX = twinkX,
            skillX = profsX,
            profsW = profsW,
            bookX = bookX,
            actionsX = actionsX,
        }
    end
    local nameW = math.floor(math.max(140, math.min(240, w * 0.28)))
    local twinkX = NAME_X + nameW + 10
    local skillX = twinkX + nameW + 10
    local bookX = skillX + SKILL_W + 12
    return {
        allMode = false,
        availWidth = w,
        nameW = nameW,
        twinkW = nameW,
        twinkX = twinkX,
        skillX = skillX,
        profsW = SKILL_W,
        bookX = bookX,
        actionsX = bookX + BOOK_W + 12,
    }
end

local function GetOrCreateRow(index)
    local row = rowPool[index]
    if row then
        return row
    end

    row = CreateFrame("Button", nil, scrollChild)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -((index - 1) * ROW_HEIGHT))
    row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", 0, -((index - 1) * ROW_HEIGHT))
    row:RegisterForClicks("LeftButtonUp")

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture("Interface\\Buttons\\WHITE8x8")
    row.bg:SetAllPoints(row)
    row.bg:SetVertexColor(0.46, 0.53, 0.47, 0.00)

    row.sepLine = row:CreateTexture(nil, "BORDER")
    row.sepLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    row.sepLine:SetVertexColor(0.55, 0.60, 0.52, 0.28)
    row.sepLine:SetHeight(ns:PixelSize(row.sepLine))
    row.sepLine:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    row.sepLine:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

    -- Klickfläche über die GANZE Zeile (liegt unter dem Addon-Symbol und den Aktions-Buttons)
    row.hit = CreateFrame("Button", nil, row)
    row.hit:SetAllPoints(row)
    row.hit:SetFrameLevel(row:GetFrameLevel() + 1)
    row.hit:RegisterForClicks("LeftButtonUp")
    local highlight = row.hit:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetTexture("Interface\\Buttons\\WHITE8x8")
    highlight:SetVertexColor(0.66, 0.70, 0.58, 0.12)
    highlight:SetAllPoints(row.hit)
    row.hit:SetScript("OnClick", function()
        OpenRecipes(row.player)
    end)
    row.hit:SetScript("OnEnter", function()
        local fn = row:GetScript("OnEnter")
        if fn then
            fn(row)
        end
    end)
    row.hit:SetScript("OnLeave", function()
        local fn = row:GetScript("OnLeave")
        if fn then
            fn(row)
        end
    end)

    row.onlineDot = row:CreateTexture(nil, "ARTWORK")
    row.onlineDot:SetSize(14, 14)
    row.onlineDot:SetPoint("LEFT", row, "LEFT", 6, 0)

    row.nameText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.nameText:SetPoint("LEFT", row, "LEFT", NAME_X, 0)
    row.nameText:SetJustifyH("LEFT")
    row.nameText:SetWordWrap(false)

    row.addonIcon = row:CreateTexture(nil, "ARTWORK")
    row.addonIcon:SetSize(ADDON_ICON_SIZE, ADDON_ICON_SIZE)
    row.addonIcon:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Emblem.tga")

    row.addonHit = CreateFrame("Button", nil, row)
    row.addonHit:SetAllPoints(row.addonIcon)
    row.addonHit:SetFrameLevel(row:GetFrameLevel() + 3)
    row.addonHit:RegisterForClicks("LeftButtonUp")
    row.addonHit:SetScript("OnEnter", function()
        if row.player and row.player.addonSeen then
            ns.UI:ShowAddonTooltip(row.addonHit, { row.player.name })
        end
    end)
    row.addonHit:SetScript("OnLeave", function()
        ns.UI:HideAddonTooltip()
    end)
    row.addonHit:SetScript("OnClick", function(_, button)
        if button == "LeftButton" then
            OpenRecipes(row.player)
        end
    end)

    row.twinkText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.twinkText:SetJustifyH("LEFT")
    row.twinkText:SetWordWrap(false)

    row.skillText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.skillText:SetWidth(SKILL_W)
    row.skillText:SetJustifyH("CENTER")
    row.skillText:SetWordWrap(false)

    row.bookText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.bookText:SetWidth(BOOK_W)
    row.bookText:SetJustifyH("CENTER")
    row.bookText:SetWordWrap(false)

    row.profsText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.profsText:SetJustifyH("LEFT")
    row.profsText:SetWordWrap(false)
    row.profsText:Hide()

    local function ActionButton(texture, tip, onClick, coord)
        local b = CreateFrame("Button", nil, row)
        b:SetSize(ACTION_SIZE, ACTION_SIZE)
        b:SetFrameLevel(row:GetFrameLevel() + 3)
        b:RegisterForClicks("LeftButtonUp")
        local tex = b:CreateTexture(nil, "ARTWORK")
        tex:SetAllPoints(b)
        tex:SetTexture(texture)
        tex:SetTexCoord(unpack(coord or { 0.06, 0.94, 0.06, 0.94 }))
        b.tex = tex
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(b)
        hl:SetTexture(texture)
        hl:SetTexCoord(unpack(coord or { 0.06, 0.94, 0.06, 0.94 }))
        hl:SetBlendMode("ADD")
        hl:SetAlpha(0.5)
        b:SetScript("OnClick", function()
            if row.player then
                onClick(row.player)
            end
        end)
        b:SetScript("OnEnter", function(self)
            if GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:ClearLines()
                GameTooltip:AddLine(tip, 1, 1, 1)
                GameTooltip:Show()
            end
        end)
        b:SetScript("OnLeave", function()
            if GameTooltip then
                GameTooltip:Hide()
            end
        end)
        return b
    end
    row.whisperBtn = ActionButton("Interface\\GossipFrame\\GossipGossipIcon", "Anflüstern", WhisperPlayer, { 0, 1, 0, 1 })
    row.mailBtn = ActionButton("Interface\\Icons\\INV_Letter_15", "Post senden", function(player)
        ShowMailPopup(player.name)
    end)

    row:SetScript("OnClick", function(self, button)
        if button == "LeftButton" then
            OpenRecipes(self.player)
        end
    end)

    row:SetScript("OnEnter", function(self)
        local player = self.player
        if not player or not GameTooltip then
            return
        end
        local r, g, b = ns:GetClassColor(player.class)

        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:ClearLines()
        if player.isLockpicker then
            GameTooltip:AddLine(player.level > 0 and string.format("%s (Stufe %d)", player.name, player.level) or player.name, r, g, b)
            local lpEntry = player.entry
            if lpEntry and lpEntry.skillKnown then
                if lpEntry.skill >= 300 then
                    GameTooltip:AddLine(string.format("Schlossknacken: %d / 300", lpEntry.skill), 0.50, 0.88, 0.50)
                else
                    GameTooltip:AddLine(string.format("Schlossknacken: %d / 300", lpEntry.skill), 1.00, 0.82, 0.30)
                end
                local openBoxes = {}
                for _, bx in ipairs(LOCKPICK.boxes) do
                    if lpEntry.skill >= bx.skill then
                        openBoxes[#openBoxes + 1] = string.format("%s (%d)", bx.label, bx.skill)
                    end
                end
                if #openBoxes > 0 then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("Schließkassetten:", 0.72, 0.77, 0.63)
                    for _, line in ipairs(openBoxes) do
                        GameTooltip:AddLine("• " .. line, 0.87, 0.89, 0.83)
                    end
                end
                local info = ns.Keys and type(ns.Keys.GetOwnedKeys) == "function" and ns.Keys:GetOwnedKeys(player.name) or nil
                if info and info.lockpickDoors and #info.lockpickDoors > 0 then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("Instanztüren:", 0.72, 0.77, 0.63)
                    for _, def in ipairs(info.lockpickDoors) do
                        GameTooltip:AddDoubleLine(def.instance, string.format("ab %d", def.lockpick), 0.87, 0.89, 0.83, 0.55, 0.85, 0.55)
                    end
                end
            else
                GameTooltip:AddLine("Schlossknacken: noch nicht über Addon gemeldet", 0.75, 0.78, 0.70)
                if player.level >= 16 then
                    GameTooltip:AddLine(string.format("Max. möglich bei Stufe %d: %d", player.level, math.min(300, player.level * 5)), 0.62, 0.66, 0.58)
                end
            end
            GameTooltip:AddLine(" ")
            if player.addonSeen then
                if player.isSelf then
                    GameTooltip:AddLine("Aeternum-Addon: ja (du)", 0.66, 0.70, 0.58)
                elseif type(date) == "function" and player.addonSeen > 0 then
                    GameTooltip:AddLine("Aeternum-Addon: ja (zuletzt gesehen " .. date("%d.%m.%Y", player.addonSeen) .. ")", 0.66, 0.70, 0.58)
                else
                    GameTooltip:AddLine("Aeternum-Addon: ja", 0.66, 0.70, 0.58)
                end
            else
                GameTooltip:AddLine("Aeternum-Addon: nicht gesehen", 0.65, 0.65, 0.65)
            end
            if player.twink then
                GameTooltip:AddLine("Online mit Twink: " .. player.twink, 0.30, 0.82, 0.36)
            end
            if player.isOnline then
                GameTooltip:AddLine("Status: Online", 0.25, 0.90, 0.25)
            elseif player.twink then
                GameTooltip:AddLine("Status: Online als " .. player.twink, 0.25, 0.90, 0.25)
            else
                GameTooltip:AddLine("Status: Offline", 0.65, 0.65, 0.65)
            end
            GameTooltip:Show()
            return
        end
        GameTooltip:AddLine(player.name, r, g, b)
        local entry = player.entry
        if player.allProfs then
            for _, p in ipairs(player.allProfs) do
                local line = p.skillKnown
                    and string.format("%s: %d/%d", p.profLabel, p.skill, p.maxSkill)
                    or p.profLabel
                if p.atMax then
                    GameTooltip:AddLine(line .. " – Maximalskill", 0.50, 0.88, 0.50)
                else
                    GameTooltip:AddLine(line, 1, 1, 1)
                end
            end
            if (player.recipeCount or 0) > 0 and ns.RecipeBook and type(ns.RecipeBook.CountKnownIn) == "function" then
                local parts = {}
                for _, key in ipairs(RECIPEBOOK_PROF_ORDER) do
                    local c = ns.RecipeBook:CountKnownIn(player.name, key)
                    if c > 0 then
                        parts[#parts + 1] = string.format("%s: %d", GetProfessionMeta(key).label, c)
                    end
                end
                if #parts > 0 then
                    GameTooltip:AddLine(string.format("Rezepte gesamt: %d (%s)", player.recipeCount, table.concat(parts, ", ")), 0.72, 0.77, 0.63)
                else
                    GameTooltip:AddLine(string.format("Rezepte gesamt: %d", player.recipeCount), 0.72, 0.77, 0.63)
                end
            end
        elseif entry then
            local line = entry.skillKnown
                and string.format("%s (%d/%d)", entry.profLabel, entry.skill, entry.maxSkill)
                or entry.profLabel
            if entry.atMax then
                line = line .. " – Maximalskill"
            end
            GameTooltip:AddLine(line, 1, 1, 1)
            if entry.source == "live" then
                GameTooltip:AddLine("   Quelle: Live-Meldung (Addon)", 0.55, 0.85, 0.55)
            elseif entry.source == "club" then
                GameTooltip:AddLine("   Quelle: Server (nur Beruf, ohne Skill)", 0.55, 0.75, 0.95)
            else
                GameTooltip:AddLine("   Quelle: Datenbestand", 0.65, 0.65, 0.65)
            end
        end

        if player.addonSeen then
            if player.isSelf then
                GameTooltip:AddLine("Aeternum-Addon: ja (du)", 0.66, 0.70, 0.58)
            elseif type(date) == "function" and player.addonSeen > 0 then
                GameTooltip:AddLine("Aeternum-Addon: ja (zuletzt gesehen " .. date("%d.%m.%Y", player.addonSeen) .. ")", 0.66, 0.70, 0.58)
            else
                GameTooltip:AddLine("Aeternum-Addon: ja", 0.66, 0.70, 0.58)
            end
            if not player.isSelf and not player.addonCraft then
                GameTooltip:AddLine("   hat bisher keine Berufe gemeldet", 0.80, 0.80, 0.80)
            end
        else
            GameTooltip:AddLine("Aeternum-Addon: nicht gesehen", 0.65, 0.65, 0.65)
        end

        if player.twink then
            GameTooltip:AddLine("Online mit Twink: " .. player.twink, 0.30, 0.82, 0.36)
        end
        if player.isOnline then
            GameTooltip:AddLine("Status: Online", 0.25, 0.90, 0.25)
        elseif player.twink then
            GameTooltip:AddLine("Status: Online als " .. player.twink, 0.25, 0.90, 0.25)
        else
            GameTooltip:AddLine("Status: Offline", 0.65, 0.65, 0.65)
        end
        local canOpenBook = (selectedProfession ~= nil and entry and RECIPEBOOK_PROFS[entry.profKey])
            or selectedProfession == nil
        if canOpenBook then
            GameTooltip:AddLine(selectedProfession == nil and "Linksklick: alle Rezepte im Rezeptbuch anzeigen" or "Linksklick: Rezepte im Rezeptbuch anzeigen", 0.72, 0.77, 0.63)
        end
        GameTooltip:Show()
    end)

    row:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    rowPool[index] = row
    return row
end

local function GetCraftersData()
    if ns.Professions and type(ns.Professions.GetEntries) == "function" then
        return ns.Professions:GetEntries()
    end
    return ns.Data and ns.Data.crafters
end

local function CountTotalCrafters(craftersData)
    if type(craftersData) ~= "table" then
        return 0
    end
    local seen = {}
    local total = 0
    for _, entries in pairs(craftersData) do
        if type(entries) == "table" then
            for _, e in ipairs(entries) do
                if type(e) == "table" and type(e.name) == "string" and e.name ~= "" and not seen[e.name] then
                    seen[e.name] = true
                    total = total + 1
                end
            end
        end
    end
    return total
end

local function UpdateCraftersHeaderStat()
    if not ns.UI or type(ns.UI.SetHeaderStats) ~= "function" then
        return
    end
    local total = CountTotalCrafters(GetCraftersData())
    ns.UI:SetHeaderStats("crafters", string.format("Handwerker gesamt: %d", total))
end

-- Berufe für die Tabs (alphabetisch nach Anzeigename)
local function GetProfessionOptions()
    local keys = {}
    local seen = {}
    for profKey in pairs(PROFESSIONS) do
        seen[profKey] = true
        keys[#keys + 1] = profKey
    end
    local craftersData = GetCraftersData()
    if type(craftersData) == "table" then
        for profKey, entries in pairs(craftersData) do
            if not seen[profKey] and type(entries) == "table" and #entries > 0 then
                keys[#keys + 1] = profKey
            end
        end
    end

    local list = {}
    for _, profKey in ipairs(keys) do
        local meta = GetProfessionMeta(profKey)
        list[#list + 1] = { key = profKey, label = meta.label, icon = meta.icon }
    end
    table.sort(list, function(x, y)
        return ns:LowerUTF8(x.label) < ns:LowerUTF8(y.label)
    end)
    return list
end

-- Char -> aktiver Online-Char des Spielers (wenn der Spieler mit einem anderen Char desselben Accounts online ist)
local function BuildOnlineTwinkMap()
    local map = {}
    if type(ns.GetMemberItems) == "function" then
        for _, item in ipairs(ns:GetMemberItems() or {}) do
            if item.onlineChar then
                for _, charName in ipairs(item.twinks or {}) do
                    if charName ~= item.onlineChar then
                        map[charName] = item.onlineChar
                    end
                end
                if item.main and item.main ~= item.onlineChar and not map[item.main] then
                    map[item.main] = item.onlineChar
                end
            end
        end
    end
    return map
end

-- Anzahl Chars je Beruf und davon online (unabhängig von den Listenfiltern)
local function ComputeProfessionStats()
    local stats = {}
    local craftersData = GetCraftersData()
    local onlineMembers = ns:GetOnlineGuildMembers()
    local twinkMap = BuildOnlineTwinkMap()
    if type(craftersData) ~= "table" then
        return stats
    end
    for profKey, entries in pairs(craftersData) do
        local seen = {}
        local total, online = 0, 0
        if type(entries) == "table" then
            for _, e in ipairs(entries) do
                if type(e) == "table" and type(e.name) == "string" and e.name ~= "" and not seen[e.name] then
                    seen[e.name] = true
                    total = total + 1
                    if onlineMembers[e.name] == true or twinkMap[e.name] ~= nil then
                        online = online + 1
                    end
                end
            end
        end
        stats[profKey] = { total = total, online = online }
    end
    return stats
end

local function EnsureSelectedProfession(stats)
    if selectedProfession == nil then
        return
    end
    local options = GetProfessionOptions()
    for _, opt in ipairs(options) do
        if opt.key == selectedProfession then
            return
        end
    end
    selectedProfession = nil
    ns:SetFilterString("crafters", "profession", "all")
end

local function IsSortKeyVisible(key)
    if key == "name" then
        return true
    end
    if LOCKPICK.active then
        return key == "skill" or key == "level"
    end
    if key == "recipes" then
        return true
    end
    return key == "skill" and selectedProfession ~= nil
end

local function SanitizeSortKey()
    if sortKey and not IsSortKeyVisible(sortKey) then
        sortKey = nil
        sortAsc = true
        ns:SetFilterString("crafters", "sortKey", nil)
        ns:SetFilter("crafters", "sortAsc", true)
    end
end

local function CollectLockpickers()
    local results = {}
    local roster = ns:GetRoster()
    local onlineMembers = ns:GetOnlineGuildMembers()
    local twinkMap = BuildOnlineTwinkMap()
    local guildClassesForTwink = ns:GetGuildClasses()
    local needle = ns:LowerUTF8((searchQuery or ""):match("^%s*(.-)%s*$"))
    local maxThreshold = 300
    local totalRogues = 0

    for _, name in ipairs(roster.names or {}) do
        if roster.class and roster.class[name] == "ROGUE" then
            local lp = (ns.Keys and type(ns.Keys.GetLockpicking) == "function" and ns.Keys:GetLockpicking(name)) or 0
            local lvl = tonumber(roster.level and roster.level[name]) or 0
            if lp > 0 or lvl >= 16 then
                totalRogues = totalRogues + 1
                local isOnline = onlineMembers[name] == true
                local onlineTwink = twinkMap[name]
                local effectivelyOnline = isOnline or (onlineTwink ~= nil)
                local nameLower = ns:LowerUTF8(name)
                local passMax = (not maxSkillOnly) or (lp >= maxThreshold)
                local passOnline = (not onlineOnly) or effectivelyOnline
                local passSearch = (needle == "") or (nameLower:find(needle, 1, true) ~= nil)
                if passMax and passOnline and passSearch then
                    local player = {
                        isLockpicker = true,
                        name = name,
                        nameLower = nameLower,
                        class = "ROGUE",
                        level = lvl,
                        isOnline = isOnline,
                        effectivelyOnline = effectivelyOnline,
                        twink = onlineTwink,
                        twinkClass = onlineTwink and guildClassesForTwink[onlineTwink] or nil,
                        entry = {
                            profKey = "lockpicking",
                            profLabel = "Schlossknacken",
                            skill = lp,
                            skillKnown = (lp > 0),
                            maxSkill = math.min(300, lvl * 5),
                            atMax = (lp >= maxThreshold),
                        },
                    }
                    if ns.Professions and type(ns.Professions.GetAddonLastSeen) == "function" then
                        player.addonSeen, player.isSelf = ns.Professions:GetAddonLastSeen(name)
                    end
                    results[#results + 1] = player
                end
            end
        end
    end

    if sortKey and IsSortKeyVisible(sortKey) then
        local function Value(player)
            if sortKey == "name" then
                return player.nameLower
            elseif sortKey == "level" then
                return player.level > 0 and player.level or nil
            end
            return player.entry and player.entry.skillKnown and player.entry.skill or nil
        end
        table.sort(results, function(a, b)
            local va, vb = Value(a), Value(b)
            if va ~= vb then
                if va == nil then
                    return false
                elseif vb == nil then
                    return true
                end
                if sortAsc then
                    return va < vb
                end
                return va > vb
            end
            return a.nameLower < b.nameLower
        end)
        return results, totalRogues
    end

    table.sort(results, function(a, b)
        local ka = a.entry and a.entry.skillKnown or false
        local kb = b.entry and b.entry.skillKnown or false
        if ka ~= kb then
            return ka
        end
        local sa = (a.entry and a.entry.skill) or 0
        local sb = (b.entry and b.entry.skill) or 0
        if sa ~= sb then
            return sa > sb
        end
        local tierA = a.isOnline and 2 or (a.twink and 1 or 0)
        local tierB = b.isOnline and 2 or (b.twink and 1 or 0)
        if tierA ~= tierB then
            return tierA > tierB
        end
        if (a.level or 0) ~= (b.level or 0) then
            return (a.level or 0) > (b.level or 0)
        end
        return a.nameLower < b.nameLower
    end)

    return results, totalRogues
end

local function CollectFilteredEntries()
    if LOCKPICK.active then
        return CollectLockpickers()
    end
    local results = {}
    local twinkMap = BuildOnlineTwinkMap()
    local guildClassesForTwink = ns:GetGuildClasses()
    local craftersData = GetCraftersData()
    if type(craftersData) ~= "table" then
        return results
    end

    local onlineMembers = ns:GetOnlineGuildMembers()
    local guildClasses = ns:GetGuildClasses()
    local needle = ns:LowerUTF8((searchQuery or ""):match("^%s*(.-)%s*$"))
    local maxThreshold = ns.MAX_PROFESSION_SKILL or 300

    if not selectedProfession then
        local byPlayer = {}
        local candidates = {}
        for _, profOpt in ipairs(GetProfessionOptions()) do
            local profKey, profLabel = profOpt.key, profOpt.label
            local entries = craftersData[profKey]
            if type(entries) == "table" then
                local seenInProf = {}
                for _, entry in ipairs(entries) do
                    if type(entry) == "table" and type(entry.name) == "string" and entry.name ~= "" and not seenInProf[entry.name] then
                        seenInProf[entry.name] = true
                        local isOnline = onlineMembers[entry.name] == true
                        local onlineTwink = twinkMap[entry.name]
                        local effectivelyOnline = isOnline or (onlineTwink ~= nil)
                        local skillNum = tonumber(entry.skill)
                        local entryAtMax = skillNum ~= nil and skillNum >= maxThreshold
                        local classOk = true
                        if classFilter then
                            classOk = (guildClasses[entry.name] or entry.class) == classFilter
                        end
                        local recipeOk = (not recipeFilter) or (ns.RecipeBook ~= nil and ns.RecipeBook:IsKnown(entry.name, recipeFilter.id))
                        if classOk and (not onlineOnly or effectivelyOnline) and (not maxSkillOnly or entryAtMax) and recipeOk then
                            local player = byPlayer[entry.name]
                            if not player then
                                player = {
                                    name = entry.name,
                                    nameLower = ns:LowerUTF8(entry.name),
                                    class = guildClasses[entry.name] or entry.class,
                                    isOnline = isOnline,
                                    effectivelyOnline = effectivelyOnline,
                                    twink = onlineTwink,
                                    twinkClass = onlineTwink and guildClassesForTwink[onlineTwink] or nil,
                                    allProfs = {},
                                }
                                if ns.Professions and type(ns.Professions.GetAddonLastSeen) == "function" then
                                    player.addonSeen, player.isSelf = ns.Professions:GetAddonLastSeen(entry.name)
                                    player.addonCraft = ns.Professions:HasProfessionReport(entry.name)
                                end
                                byPlayer[entry.name] = player
                                candidates[#candidates + 1] = player
                            end
                            player.allProfs[#player.allProfs + 1] = {
                                profKey = profKey,
                                profLabel = profLabel,
                                skill = skillNum or 0,
                                skillKnown = skillNum ~= nil,
                                maxSkill = tonumber(entry.maxSkill) or maxThreshold,
                                source = entry.source,
                                atMax = entryAtMax,
                            }
                        end
                    end
                end
            end
        end

        for _, player in ipairs(candidates) do
            table.sort(player.allProfs, function(a, b)
                return ns:LowerUTF8(a.profLabel) < ns:LowerUTF8(b.profLabel)
            end)
            local parts, searchLabels = {}, {}
            for _, p in ipairs(player.allProfs) do
                searchLabels[#searchLabels + 1] = ns:LowerUTF8(p.profLabel)
                if p.skillKnown and p.skill >= maxThreshold then
                    parts[#parts + 1] = "|cff80e080" .. p.profLabel .. "|r"
                elseif p.skillKnown then
                    parts[#parts + 1] = string.format("%s (%d)", p.profLabel, p.skill)
                else
                    parts[#parts + 1] = p.profLabel
                end
            end
            player.profsSummary = table.concat(parts, ", ")
            player.profsSearch = table.concat(searchLabels, "\001")
            player.entry = player.allProfs[1]
            if needle == ""
                or player.nameLower:find(needle, 1, true) ~= nil
                or player.profsSearch:find(needle, 1, true) ~= nil then
                local recipeCount, bestCat = 0, nil
                if ns.RecipeBook and type(ns.RecipeBook.CountKnownAll) == "function" then
                    recipeCount, bestCat = ns.RecipeBook:CountKnownAll(player.name)
                end
                if not recipesOnly or (recipeCount or 0) > 0 then
                    player.recipeCount = recipeCount
                    player.recipeCategory = bestCat
                    results[#results + 1] = player
                end
            end
        end
    else
        local profMeta = GetProfessionMeta(selectedProfession)
        local entries = craftersData[selectedProfession]
        if type(entries) ~= "table" then
            return results
        end

        local players = {}
        for _, entry in ipairs(entries) do
            if type(entry) == "table" and type(entry.name) == "string" and entry.name ~= "" and not players[entry.name] then
                local isOnline = onlineMembers[entry.name] == true
                local onlineTwink = twinkMap[entry.name]
                local effectivelyOnline = isOnline or (onlineTwink ~= nil)
                local skillNum = tonumber(entry.skill)
                local entryAtMax = skillNum ~= nil and skillNum >= maxThreshold
                local classOk = true
                if classFilter then
                    classOk = (guildClasses[entry.name] or entry.class) == classFilter
                end
                if classOk and (not onlineOnly or effectivelyOnline) and (not maxSkillOnly or entryAtMax) then
                    local matches = true
                    if needle ~= "" then
                        matches = ns:LowerUTF8(entry.name):find(needle, 1, true) ~= nil
                    end
                    if matches and recipeFilter then
                        matches = ns.RecipeBook ~= nil and ns.RecipeBook:IsKnown(entry.name, recipeFilter.id)
                    end
                    if matches then
                        local player = {
                            name = entry.name,
                            nameLower = ns:LowerUTF8(entry.name),
                            class = entry.class,
                            isOnline = isOnline,
                            effectivelyOnline = effectivelyOnline,
                            twink = onlineTwink,
                            twinkClass = onlineTwink and guildClassesForTwink[onlineTwink] or nil,
                            entry = {
                                profKey = selectedProfession,
                                profLabel = profMeta.label,
                                skill = skillNum or 0,
                                skillKnown = skillNum ~= nil,
                                maxSkill = tonumber(entry.maxSkill) or maxThreshold,
                                source = entry.source,
                                atMax = entryAtMax,
                            },
                        }
                        if ns.Professions and type(ns.Professions.GetAddonLastSeen) == "function" then
                            player.addonSeen, player.isSelf = ns.Professions:GetAddonLastSeen(entry.name)
                            player.addonCraft = ns.Professions:HasProfessionReport(entry.name)
                        end
                        local recipeCount = 0
                        if ns.RecipeBook and type(ns.RecipeBook.CountKnownIn) == "function" then
                            recipeCount = ns.RecipeBook:CountKnownIn(entry.name, selectedProfession)
                        end
                        if not recipesOnly or (recipeCount or 0) > 0 then
                            player.recipeCount = recipeCount
                            player.recipeCategory = RECIPEBOOK_PROFS[selectedProfession] and selectedProfession or nil
                            players[entry.name] = player
                            table.insert(results, player)
                        end
                    end
                end
            end
        end
    end

    if sortKey and IsSortKeyVisible(sortKey) then
        local function Value(player)
            if sortKey == "name" then
                return player.nameLower
            elseif sortKey == "recipes" then
                if (player.recipeCount or 0) > 0 then
                    return player.recipeCount
                end
                return nil
            end
            if player.entry and player.entry.skillKnown then
                return player.entry.skill
            end
            return nil
        end
        table.sort(results, function(a, b)
            local va, vb = Value(a), Value(b)
            if va ~= vb then
                if va == nil then
                    return false
                elseif vb == nil then
                    return true
                end
                if sortAsc then
                    return va < vb
                end
                return va > vb
            end
            return a.nameLower < b.nameLower
        end)
        return results
    end
    table.sort(results, function(a, b)
        local tierA = a.isOnline and 2 or (a.twink and 1 or 0)
        local tierB = b.isOnline and 2 or (b.twink and 1 or 0)
        if tierA ~= tierB then
            return tierA > tierB
        end
        if not a.allProfs and a.entry and b.entry and a.entry.skill ~= b.entry.skill then
            return a.entry.skill > b.entry.skill
        end
        return a.nameLower < b.nameLower
    end)

    return results
end

local function UpdateHeaders(layout)
    if not headerFrame then
        return
    end
    nameHeaderText:SetWidth(math.max(40, layout.nameW - ADDON_ICON_SIZE - 4))
    ns.UI:ApplySortLabel(nameHeaderText, "Name", sortKey == "name", sortAsc)
    addonHeaderBtn:ClearAllPoints()
    addonHeaderBtn:SetPoint("LEFT", headerFrame, "LEFT", NAME_X + layout.nameW - ADDON_ICON_SIZE, 0)

    twinkHeaderText:ClearAllPoints()
    twinkHeaderText:SetPoint("LEFT", headerFrame, "LEFT", layout.twinkX, 0)
    twinkHeaderText:SetWidth(layout.twinkW)

    skillHeaderText:ClearAllPoints()
    skillHeaderText:SetPoint("LEFT", headerFrame, "LEFT", layout.skillX, 0)
    if LOCKPICK.active then
        skillHeaderText:SetWidth(64)
        skillHeaderText:SetJustifyH("CENTER")
        ns.UI:ApplySortLabel(skillHeaderText, "Knack-Lvl", sortKey == "skill", sortAsc)
    elseif layout.allMode then
        skillHeaderText:SetWidth(layout.profsW)
        skillHeaderText:SetJustifyH("LEFT")
        skillHeaderText:SetText("Berufe")
        skillHeaderText:SetTextColor(0.66, 0.70, 0.58)
    else
        skillHeaderText:SetWidth(SKILL_W)
        skillHeaderText:SetJustifyH("CENTER")
        ns.UI:ApplySortLabel(skillHeaderText, "Skill", sortKey == "skill", sortAsc)
    end

    bookHeaderText:ClearAllPoints()
    bookHeaderText:SetPoint("LEFT", headerFrame, "LEFT", layout.bookX, 0)
    if LOCKPICK.active then
        ns.UI:ApplySortLabel(bookHeaderText, "Stufe", sortKey == "level", sortAsc)
    else
        ns.UI:ApplySortLabel(bookHeaderText, "Rezepte", sortKey == "recipes", sortAsc)
    end
    bookHeaderText:Show()
    if bookHeaderBtn then
        bookHeaderBtn:Show()
    end

    actionsHeaderText:ClearAllPoints()
    actionsHeaderText:SetPoint("LEFT", headerFrame, "LEFT", layout.actionsX - 8, 0)
end

local function HasActiveCrafterFilters()
    return (searchQuery or "") ~= ""
        or onlineOnly
        or maxSkillOnly
        or recipesOnly
        or classFilter ~= nil
        or selectedProfession ~= nil
        or recipeFilter ~= nil
        or LOCKPICK.active
end

local function RefreshList(resetScroll)
    if not scrollFrame or not scrollChild then
        return
    end

    ns:GetRoster()
    UpdateCraftersHeaderStat()

    local stats = ComputeProfessionStats()
    EnsureSelectedProfession(stats)
    if resetFiltersBtn then
        resetFiltersBtn:SetActive(HasActiveCrafterFilters())
    end
    local layout = ComputeLayout(currentAvailWidth, (not LOCKPICK.active) and (selectedProfession == nil))
    local renderKey = table.concat({
        ns.rosterVersion or 0,
        ns.syncVersion or 0,
        ns.clubVersion or 0,
        (ns.Keys and type(ns.Keys.GetRevision) == "function" and ns.Keys:GetRevision() or 0),
        LOCKPICK.active and "1" or "0",
        tostring(selectedProfession),
        layout.allMode and "1" or "0",
        recipeFilter and recipeFilter.id or "",
        searchQuery or "",
        onlineOnly and "1" or "0",
        maxSkillOnly and "1" or "0",
        recipesOnly and "1" or "0",
        tostring(classFilter),
        tostring(sortKey) .. (sortAsc and "a" or "d"),
        layout.availWidth,
    }, "|")

    if not resetScroll and renderKey == lastRenderKey then
        return
    end
    lastRenderKey = renderKey

    UpdateHeaders(layout)
    if recipeChip then
        if recipeFilter then
            recipeChip.label:SetText("Rezept: " .. recipeFilter.name .. " \195\151")
            recipeChip:SetWidth(math.min(150, math.max(90, (recipeChip.label:GetStringWidth() or 80) + 20)))
            recipeChip:Show()
        else
            recipeChip:Hide()
        end
    end

    local items, lpTotal = CollectFilteredEntries()
    local count = #items
    local maxThreshold = ns.MAX_PROFESSION_SKILL or 300
    local profTotal = LOCKPICK.active and (lpTotal or 0)
        or ((selectedProfession and stats[selectedProfession] and stats[selectedProfession].total)
        or CountTotalCrafters(GetCraftersData()))

    for i = 1, count do
        local player = items[i]
        local entry = player.entry
        local row = GetOrCreateRow(i)
        row.player = player

        if player.isOnline or player.twink then
            row.onlineDot:SetTexture("Interface\\FriendsFrame\\StatusIcon-Online")
        else
            row.onlineDot:SetTexture("Interface\\FriendsFrame\\StatusIcon-Offline")
        end

        local r, g, b = ns:GetClassColor(player.class)
        row.nameText:SetWidth(math.max(40, layout.nameW - ADDON_ICON_SIZE - 4))
        row.nameText:SetText(player.name)
        row.nameText:SetTextColor(r, g, b)
        row.nameText:SetAlpha((not player.isOnline and player.twink) and 0.75 or 1)

        row.addonIcon:ClearAllPoints()
        row.addonIcon:SetPoint("LEFT", row, "LEFT", NAME_X + layout.nameW - ADDON_ICON_SIZE, 0)
        if player.addonSeen then
            row.addonIcon:Show()
            row.addonHit:Show()
        else
            row.addonIcon:Hide()
            row.addonHit:Hide()
        end

        row.twinkText:ClearAllPoints()
        row.twinkText:SetPoint("LEFT", row, "LEFT", layout.twinkX, 0)
        row.twinkText:SetWidth(layout.twinkW)
        row.twinkText:SetAlpha(1)
        if player.twink then
            local tr, tg, tb = ns:GetClassColor(player.twinkClass)
            row.twinkText:SetText(player.twink)
            row.twinkText:SetTextColor(tr, tg, tb)
        else
            row.twinkText:SetText("")
        end

        if LOCKPICK.active then
            row.profsText:Hide()
            row.skillText:ClearAllPoints()
            row.skillText:SetPoint("LEFT", row, "LEFT", layout.skillX, 0)
            row.skillText:SetWidth(64)
            if entry and entry.skillKnown then
                row.skillText:SetText(string.format("%d", entry.skill))
                if entry.skill >= 300 then
                    row.skillText:SetTextColor(0.50, 0.88, 0.50)
                else
                    row.skillText:SetTextColor(0.87, 0.89, 0.83)
                end
            else
                row.skillText:SetText("-")
                row.skillText:SetTextColor(0.55, 0.59, 0.50)
            end
            row.skillText:Show()
            row.bookText:ClearAllPoints()
            row.bookText:SetPoint("LEFT", row, "LEFT", layout.bookX, 0)
            if (player.level or 0) > 0 then
                row.bookText:SetText(tostring(player.level))
                row.bookText:SetTextColor(0.87, 0.89, 0.83)
            else
                row.bookText:SetText("-")
                row.bookText:SetTextColor(0.55, 0.59, 0.50)
            end
            row.bookText:Show()
        elseif layout.allMode then
            row.skillText:Hide()
            row.profsText:ClearAllPoints()
            row.profsText:SetPoint("LEFT", row, "LEFT", layout.skillX, 0)
            row.profsText:SetWidth(layout.profsW)
            row.profsText:SetText(player.profsSummary or "-")
            row.profsText:SetTextColor(0.87, 0.89, 0.83)
            row.profsText:Show()
            local recipeCount = player.recipeCount or 0
            row.bookText:ClearAllPoints()
            row.bookText:SetPoint("LEFT", row, "LEFT", layout.bookX, 0)
            if recipeCount > 0 then
                row.bookText:SetText(tostring(recipeCount))
                row.bookText:SetTextColor(0.87, 0.89, 0.83)
            else
                row.bookText:SetText("-")
                row.bookText:SetTextColor(0.55, 0.59, 0.50)
            end
            row.bookText:Show()
        else
            row.profsText:Hide()
            row.skillText:ClearAllPoints()
            row.skillText:SetPoint("LEFT", row, "LEFT", layout.skillX, 0)
            row.skillText:SetWidth(SKILL_W)
            if entry and entry.skillKnown then
                row.skillText:SetText(string.format("%d", entry.skill))
                if entry.skill >= maxThreshold then
                    row.skillText:SetTextColor(0.50, 0.88, 0.50)
                else
                    row.skillText:SetTextColor(0.87, 0.89, 0.83)
                end
            else
                row.skillText:SetText("-")
                row.skillText:SetTextColor(0.55, 0.59, 0.50)
            end
            row.skillText:Show()
            local recipeCount = player.recipeCount or 0
            row.bookText:ClearAllPoints()
            row.bookText:SetPoint("LEFT", row, "LEFT", layout.bookX, 0)
            if recipeCount > 0 then
                row.bookText:SetText(tostring(recipeCount))
                row.bookText:SetTextColor(0.87, 0.89, 0.83)
            else
                row.bookText:SetText("-")
                row.bookText:SetTextColor(0.55, 0.59, 0.50)
            end
            row.bookText:Show()
        end
        row.whisperBtn:ClearAllPoints()
        row.whisperBtn:SetPoint("LEFT", row, "LEFT", layout.actionsX, 0)
        row.mailBtn:ClearAllPoints()
        row.mailBtn:SetPoint("LEFT", row.whisperBtn, "RIGHT", 8, 0)

        row:Show()
    end

    for i = count + 1, #rowPool do
        rowPool[i].player = nil
        rowPool[i]:Hide()
    end

    scrollChild:SetHeight(math.max(1, count * ROW_HEIGHT))

    if emptyText then
        if LOCKPICK.active then
            emptyText:SetText(maxSkillOnly
                and "Keine Schlossknacker mit Max-Skill (300) gefunden – ggf. „Nur Max-Skill“ deaktivieren."
                or "Keine passenden Schlossknacker gefunden.")
        else
            emptyText:SetText("Keine passenden Handwerker gefunden.")
        end
        if count == 0 then
            emptyText:Show()
        else
            emptyText:Hide()
        end
    end

    if statusText then
        if LOCKPICK.active then
            statusText:SetText(string.format("%d von %d Schlossknacker%s", count, profTotal, maxSkillOnly and " · Max-Skill (300)" or ""))
        elseif maxSkillOnly then
            statusText:SetText(string.format("%d von %d angezeigt · Max-Skill (%d)", count, profTotal, maxThreshold))
        else
            statusText:SetText(string.format("%d von %d angezeigt", count, profTotal))
        end
    end

    if resetScroll then
        scrollFrame:SetVerticalScroll(0)
    else
        local maxScroll = scrollFrame:GetVerticalScrollRange() or 0
        local current = scrollFrame:GetVerticalScroll() or 0
        if current > maxScroll then
            scrollFrame:SetVerticalScroll(maxScroll)
        end
    end
end

-- Handwerker anzeigen, die ein bestimmtes Rezept können (Aufruf aus dem Rezeptbuch).
function ns.CraftersShowRecipe(id, category, name)
    if type(id) ~= "number" or type(category) ~= "string" then
        return
    end
    LOCKPICK.active = false
    RefreshLockpickButton()
    recipeFilter = { id = id, name = tostring(name or id) }
    selectedProfession = category
    ns:SetFilterString("crafters", "profession", category)
    if profDropdown and type(profDropdown.SetValue) == "function" then
        profDropdown:SetValue(category)
    end
    searchQuery = ""
    onlineOnly, maxSkillOnly, recipesOnly, classFilter = false, false, false, nil
    if searchBoxW then
        searchBoxW:SetText("")
        searchBoxW:ClearFocus()
    end
    if onlineCheckW then
        onlineCheckW:SetChecked(false)
    end
    if maxCheckW then
        maxCheckW:SetChecked(false)
    end
    if recipesCheckW then
        recipesCheckW:SetChecked(false)
    end
    if classDropdown and type(classDropdown.SetValue) == "function" then
        classDropdown:SetValue(nil)
    end
    SanitizeSortKey()
    lastRenderKey = nil
    if ns.UI and type(ns.UI.SelectTab) == "function" then
        ns.UI:SelectTab("crafters")
    end
    RefreshList(true)
end

-- Handwerker nach Beruf vorgefiltert öffnen (z. B. Direkt-Link aus dem Pre-Raid-Check).
function ns.CraftersShowProfession(profKey)
    if type(profKey) ~= "string" or not PROFESSIONS[profKey] then
        return
    end
    LOCKPICK.active = false
    RefreshLockpickButton()
    recipeFilter = nil
    selectedProfession = profKey
    ns:SetFilterString("crafters", "profession", profKey)
    if profDropdown and type(profDropdown.SetValue) == "function" then
        profDropdown:SetValue(profKey)
    end
    searchQuery = ""
    onlineOnly, maxSkillOnly, recipesOnly, classFilter = false, false, false, nil
    if searchBoxW then
        searchBoxW:SetText("")
        searchBoxW:ClearFocus()
    end
    if onlineCheckW then
        onlineCheckW:SetChecked(false)
    end
    if maxCheckW then
        maxCheckW:SetChecked(false)
    end
    if recipesCheckW then
        recipesCheckW:SetChecked(false)
    end
    if classDropdown and type(classDropdown.SetValue) == "function" then
        classDropdown:SetValue(nil)
    end
    SanitizeSortKey()
    lastRenderKey = nil
    if ns.UI and type(ns.UI.OpenTab) == "function" then
        ns.UI:OpenTab("crafters")
    elseif ns.UI and type(ns.UI.SelectTab) == "function" then
        ns.UI:SelectTab("crafters")
    end
    RefreshList(true)
end

-- Alle Berufe zusammen: Chars gesamt und davon online
local function ComputeAllStats()
    local craftersData = GetCraftersData()
    local onlineMembers = ns:GetOnlineGuildMembers()
    local twinkMap = BuildOnlineTwinkMap()
    local seen = {}
    local total, online = 0, 0
    if type(craftersData) == "table" then
        for _, entries in pairs(craftersData) do
            if type(entries) == "table" then
                for _, e in ipairs(entries) do
                    if type(e) == "table" and type(e.name) == "string" and e.name ~= "" and not seen[e.name] then
                        seen[e.name] = true
                        total = total + 1
                        if onlineMembers[e.name] == true or twinkMap[e.name] ~= nil then
                            online = online + 1
                        end
                    end
                end
            end
        end
    end
    return { total = total, online = online }
end

-- Berufe-Auswahl: Aufklappmenü mit den Beruf-Karten im Kleinformat (Symbol, Name, online / gesamt, Balken)
local function CreateProfessionDropdown(parent, width, initial, onChange)
    local WHITE = "Interface\\Buttons\\WHITE8x8"
    local value = initial
    local dd = CreateFrame("Button", nil, parent)
    dd:SetSize(width, 24)
    dd:RegisterForClicks("LeftButtonUp")

    local bg = dd:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(WHITE)
    bg:SetVertexColor(0.09, 0.11, 0.10, 1)
    bg:SetAllPoints(dd)
    local edges = {}
    for i = 1, 4 do
        edges[i] = dd:CreateTexture(nil, "BORDER")
        edges[i]:SetTexture(WHITE)
        edges[i]:SetVertexColor(0.29, 0.33, 0.31, 1)
        ns:PixelSize(edges[i])
    end
    local px = ns:PixelSize(edges[1])
    edges[1]:SetHeight(px); edges[1]:SetPoint("TOPLEFT"); edges[1]:SetPoint("TOPRIGHT")
    edges[2]:SetHeight(px); edges[2]:SetPoint("BOTTOMLEFT"); edges[2]:SetPoint("BOTTOMRIGHT")
    edges[3]:SetWidth(px); edges[3]:SetPoint("TOPLEFT"); edges[3]:SetPoint("BOTTOMLEFT")
    edges[4]:SetWidth(px); edges[4]:SetPoint("TOPRIGHT"); edges[4]:SetPoint("BOTTOMRIGHT")
    local hl = dd:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(1, 1, 1, 0.08)
    hl:SetAllPoints(dd)

    local ddIcon = dd:CreateTexture(nil, "ARTWORK")
    ddIcon:SetSize(16, 16)
    ddIcon:SetPoint("LEFT", dd, "LEFT", 6, 0)
    ddIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local label = dd:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    local arrow = dd:CreateTexture(nil, "ARTWORK")
    arrow:SetTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up")
    arrow:SetSize(18, 18)
    arrow:SetPoint("RIGHT", dd, "RIGHT", -2, -1)

    local function Refresh()
        label:ClearAllPoints()
        if value then
            local meta = GetProfessionMeta(value)
            ddIcon:SetTexture(meta.icon)
            ddIcon:Show()
            label:SetPoint("LEFT", dd, "LEFT", 26, 0)
            label:SetText(meta.label)
        else
            ddIcon:Hide()
            label:SetPoint("LEFT", dd, "LEFT", 8, 0)
            label:SetText("Alle Berufe")
        end
        label:SetPoint("RIGHT", dd, "RIGHT", -22, 0)
        label:SetTextColor(0.87, 0.89, 0.83)
    end
    Refresh()

    local POP_W, CARD_H, CARD_GAP, SEP_GAP = 250, 34, 3, 8
    local popup, catcher
    local cards = {}
    local function Close()
        if popup then popup:Hide() end
        if catcher then catcher:Hide() end
    end
    local function Select(key)
        value = key
        Refresh()
        Close()
        if type(onChange) == "function" then
            onChange(key)
        end
    end

    local function CreateCard(index)
        local card = CreateFrame("Button", nil, popup)
        card:SetHeight(CARD_H)
        local sepGap = index > 1 and SEP_GAP or 0
        card:SetPoint("TOPLEFT", popup, "TOPLEFT", 4, -4 - (index - 1) * (CARD_H + CARD_GAP) - sepGap)
        card:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -4, -4 - (index - 1) * (CARD_H + CARD_GAP) - sepGap)
        card:RegisterForClicks("LeftButtonUp")
        card.bg = card:CreateTexture(nil, "BACKGROUND")
        card.bg:SetTexture(WHITE)
        card.bg:SetAllPoints(card)
        card.edges = {}
        for i = 1, 4 do
            local e = card:CreateTexture(nil, "BORDER")
            e:SetTexture(WHITE)
            ns:PixelSize(e)
            card.edges[i] = e
        end
        local p = ns:PixelSize(card.edges[1])
        card.edges[1]:SetHeight(p); card.edges[1]:SetPoint("TOPLEFT"); card.edges[1]:SetPoint("TOPRIGHT")
        card.edges[2]:SetHeight(p); card.edges[2]:SetPoint("BOTTOMLEFT"); card.edges[2]:SetPoint("BOTTOMRIGHT")
        card.edges[3]:SetWidth(p); card.edges[3]:SetPoint("TOPLEFT"); card.edges[3]:SetPoint("BOTTOMLEFT")
        card.edges[4]:SetWidth(p); card.edges[4]:SetPoint("TOPRIGHT"); card.edges[4]:SetPoint("BOTTOMRIGHT")
        card.mark = card:CreateTexture(nil, "ARTWORK")
        card.mark:SetTexture(WHITE)
        card.mark:SetWidth(4)
        card.mark:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
        card.mark:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
        local chl = card:CreateTexture(nil, "HIGHLIGHT")
        chl:SetTexture(WHITE)
        chl:SetVertexColor(1, 1, 1, 0.08)
        chl:SetAllPoints(card)
        card.icon = card:CreateTexture(nil, "ARTWORK")
        card.icon:SetSize(16, 16)
        card.icon:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -4)
        card.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        card.count = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        card.count:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -7)
        card.count:SetJustifyH("RIGHT")
        card.label = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        card.label:SetPoint("LEFT", card.icon, "RIGHT", 6, 0)
        card.label:SetPoint("RIGHT", card.count, "LEFT", -4, 0)
        card.label:SetJustifyH("LEFT")
        card.label:SetWordWrap(false)
        card.barBg = card:CreateTexture(nil, "ARTWORK")
        card.barBg:SetTexture(WHITE)
        card.barBg:SetVertexColor(0.06, 0.08, 0.07, 1)
        card.barBg:SetHeight(4)
        card.barBg:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 10, 5)
        card.barBg:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -8, 5)
        card.barTotal = card:CreateTexture(nil, "OVERLAY", nil, 1)
        card.barTotal:SetTexture(WHITE)
        card.barTotal:SetVertexColor(0.55, 0.60, 0.50, 0.95)
        card.barTotal:SetHeight(4)
        card.barTotal:SetPoint("BOTTOMLEFT", card.barBg, "BOTTOMLEFT", 0, 0)
        card.barOnline = card:CreateTexture(nil, "OVERLAY", nil, 2)
        card.barOnline:SetTexture(WHITE)
        card.barOnline:SetVertexColor(0.30, 0.82, 0.36, 1)
        card.barOnline:SetHeight(4)
        card.barOnline:SetPoint("BOTTOMLEFT", card.barBg, "BOTTOMLEFT", 0, 0)
        card:SetScript("OnClick", function(self)
            Select(self.key)
        end)
        cards[index] = card
        return card
    end

    local function Open()
        if not catcher then
            catcher = CreateFrame("Button", nil, UIParent)
            catcher:SetAllPoints(UIParent)
            catcher:SetFrameStrata("DIALOG")
            catcher:SetFrameLevel(50)
            catcher:SetScript("OnClick", Close)
            popup = CreateFrame("Frame", nil, UIParent)
            popup:SetFrameStrata("DIALOG")
            popup:SetFrameLevel(60)
            popup:SetClampedToScreen(true)
            popup:EnableMouse(true)
            popup:SetWidth(POP_W)
            local pbg = popup:CreateTexture(nil, "BACKGROUND")
            pbg:SetTexture(WHITE)
            pbg:SetVertexColor(0.09, 0.11, 0.10, 1)
            pbg:SetAllPoints(popup)
            local pe = {}
            for i = 1, 4 do
                pe[i] = popup:CreateTexture(nil, "BORDER")
                pe[i]:SetTexture(WHITE)
                pe[i]:SetVertexColor(0.49, 0.54, 0.47, 1)
                ns:PixelSize(pe[i])
            end
            local p2 = ns:PixelSize(pe[1])
            pe[1]:SetHeight(p2); pe[1]:SetPoint("TOPLEFT"); pe[1]:SetPoint("TOPRIGHT")
            pe[2]:SetHeight(p2); pe[2]:SetPoint("BOTTOMLEFT"); pe[2]:SetPoint("BOTTOMRIGHT")
            pe[3]:SetWidth(p2); pe[3]:SetPoint("TOPLEFT"); pe[3]:SetPoint("BOTTOMLEFT")
            pe[4]:SetWidth(p2); pe[4]:SetPoint("TOPRIGHT"); pe[4]:SetPoint("BOTTOMRIGHT")
            dd:HookScript("OnHide", Close)
        end

        local stats = ComputeProfessionStats()
        local entries = { { key = nil, label = "Alle Berufe", stat = ComputeAllStats() } }
        local maxTotal = entries[1].stat.total
        for _, opt in ipairs(GetProfessionOptions()) do
            entries[#entries + 1] = { key = opt.key, label = opt.label, icon = opt.icon, stat = stats[opt.key] or { total = 0, online = 0 } }
        end
        if maxTotal < 1 then
            maxTotal = 1
        end
        local barW = POP_W - 8 - 10 - 8

        for i, e in ipairs(entries) do
            local card = cards[i] or CreateCard(i)
            card.key = e.key
            local active = (e.key == value)
            local c = (e.key and PROF_COLORS[e.key]) or { 0.66, 0.70, 0.58 }
            local er, eg, eb = 0.29, 0.33, 0.31
            if active then
                er, eg, eb = 0.66, 0.70, 0.58
            end
            for _, edge in ipairs(card.edges) do
                edge:SetVertexColor(er, eg, eb, 1)
            end
            if active then
                card.bg:SetVertexColor(0.30, 0.34, 0.31, 1)
                card.mark:SetVertexColor(c[1], c[2], c[3], 1)
                card.label:SetTextColor(0.97, 0.98, 0.93)
            else
                card.bg:SetVertexColor(0.15, 0.18, 0.17, 1)
                card.mark:SetVertexColor(c[1], c[2], c[3], 0.55)
                card.label:SetTextColor(e.stat.total > 0 and 0.84 or 0.45, e.stat.total > 0 and 0.87 or 0.48, e.stat.total > 0 and 0.80 or 0.43)
            end
            if e.icon then
                card.icon:SetTexture(e.icon)
                card.icon:Show()
                card.icon:SetAlpha(e.stat.total > 0 and 1 or 0.45)
                card.label:ClearAllPoints()
                card.label:SetPoint("LEFT", card.icon, "RIGHT", 6, 0)
            else
                card.icon:Hide()
                card.label:ClearAllPoints()
                card.label:SetPoint("LEFT", card, "LEFT", 12, 3)
            end
            card.label:SetPoint("RIGHT", card.count, "LEFT", -4, 0)
            card.label:SetText(e.label)
            card.count:SetText(string.format("|cff4dd95c%d|r|cffa6ad94 / %d|r", e.stat.online, e.stat.total))
            if e.stat.total > 0 then
                card.barTotal:SetWidth(math.max(2, math.floor(barW * e.stat.total / maxTotal)))
                card.barTotal:Show()
            else
                card.barTotal:Hide()
            end
            if e.stat.online > 0 then
                card.barOnline:SetWidth(math.max(2, math.floor(barW * e.stat.online / maxTotal)))
                card.barOnline:Show()
            else
                card.barOnline:Hide()
            end
            card:Show()
        end
        for i = #entries + 1, #cards do
            cards[i]:Hide()
        end

        popup:SetHeight(8 + #entries * (CARD_H + CARD_GAP) - CARD_GAP + (#entries > 1 and SEP_GAP or 0))
        -- Trennlinie unter "Alle Berufe"
        if not popup.sep then
            popup.sep = popup:CreateTexture(nil, "OVERLAY")
            popup.sep:SetTexture("Interface\\Buttons\\WHITE8x8")
            popup.sep:SetVertexColor(0.49, 0.54, 0.47, 0.9)
            popup.sep:SetHeight(ns:PixelSize(popup.sep))
            popup.sep:SetPoint("TOPLEFT", popup, "TOPLEFT", 8, -4 - (CARD_H + CARD_GAP) - math.floor(SEP_GAP / 2) + 2)
            popup.sep:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -8, -4 - (CARD_H + CARD_GAP) - math.floor(SEP_GAP / 2) + 2)
        end
        popup.sep:SetShown(#entries > 1)
        popup:ClearAllPoints()
        popup:SetPoint("TOPLEFT", dd, "BOTTOMLEFT", 0, -1)
        catcher:Show()
        popup:Show()
    end

    dd:SetScript("OnClick", function()
        if popup and popup:IsShown() then
            Close()
        else
            Open()
        end
    end)
    dd.SetValue = function(_, key)
        value = key
        Refresh()
    end
    dd.Refresh = Refresh
    return dd
end

local function Build(parent)
    rootFrame = parent
    ns.CraftersRefresh = RefreshList

    -- Filter und Spielerliste über die volle Breite (Berufe stehen im Auswahlmenü)
    local main = CreateFrame("Frame", nil, parent)
    main:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    main:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    parent = main

    local controlsY = -2

    local searchLabel = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    -- zweite Zeile: Suchfeld links, "x von y angezeigt" rechts; erste Zeile nur Filter
    searchLabel:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, controlsY - 35)
    searchLabel:SetText("Suche:")
    searchLabel:SetTextColor(0.87, 0.89, 0.83)

    local searchBox = CreateFrame("EditBox", "AeternumCraftersSearchBox", parent, "InputBoxTemplate")
    searchBox:SetSize(130, 26)
    searchBox:SetPoint("LEFT", searchLabel, "RIGHT", 8, 0)
    searchBox:SetAutoFocus(false)
    searchBox:SetMaxLetters(50)

    local placeholder = searchBox:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    placeholder:SetPoint("LEFT", searchBox, "LEFT", 4, 0)
    placeholder:SetText("Name, Beruf...")
    -- Suchfeld so breit, dass der Beispieltext nicht darüber hinausgeht
    searchBox:SetWidth(ns.UI:GetSearchBoxWidth(parent))
    searchBoxW = searchBox

    searchBox:SetScript("OnEditFocusGained", function()
        placeholder:Hide()
    end)

    searchBox:SetScript("OnEditFocusLost", function(self)
        if (self:GetText() or "") == "" then
            placeholder:Show()
        end
    end)

    searchBox:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        if text == "" then
            placeholder:Show()
        else
            placeholder:Hide()
        end
        searchQuery = text
        RefreshList(true)
    end)

    searchBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)

    local searchClearBtn = ns.UI:AttachSearchClearButton(searchBox)

    onlineOnly = ns:GetFilter("crafters", "online", false)
    maxSkillOnly = ns:GetFilter("crafters", "maxSkill", true)
    recipesOnly = ns:GetFilter("crafters", "recipesOnly", false)

    local onlineCheck = CreateFrame("CheckButton", "AeternumCraftersOnlineOnlyCheck", parent, "UICheckButtonTemplate")
    onlineCheck:SetSize(24, 24)
    onlineCheck:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, controlsY - 1)
    onlineCheck:SetChecked(onlineOnly)
    onlineCheckW = onlineCheck

    local onlineLabel = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    onlineLabel:SetPoint("LEFT", onlineCheck, "RIGHT", 2, 0)
    onlineLabel:SetText("Nur Online")
    onlineLabel:SetTextColor(0.87, 0.89, 0.83)

    onlineCheck:SetScript("OnClick", function(self)
        onlineOnly = self:GetChecked() and true or false
        ns:SetFilter("crafters", "online", onlineOnly)
        RefreshList(true)
    end)

    local maxCheck = CreateFrame("CheckButton", "AeternumCraftersMaxOnlyCheck", parent, "UICheckButtonTemplate")
    maxCheck:SetSize(24, 24)
    maxCheck:SetPoint("LEFT", onlineLabel, "RIGHT", 8, 0)
    maxCheck:SetChecked(maxSkillOnly)
    maxCheckW = maxCheck

    local maxLabel = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    maxLabel:SetPoint("LEFT", maxCheck, "RIGHT", 2, 0)
    maxLabel:SetText("Nur Max-Skill")
    maxLabel:SetTextColor(0.87, 0.89, 0.83)

    classFilter = ns:GetFilterString("crafters", "class")
    selectedProfession = ns:GetFilterString("crafters", "profession")
    if selectedProfession == "all" then
        selectedProfession = nil
    end
    do
        sortKey = ns:GetFilterString("crafters", "sortKey")
        sortAsc = ns:GetFilter("crafters", "sortAsc", true)
        SanitizeSortKey()
    end

    maxCheck:SetScript("OnClick", function(self)
        maxSkillOnly = self:GetChecked() and true or false
        ns:SetFilter("crafters", "maxSkill", maxSkillOnly)
        RefreshList(true)
    end)

    local recipesCheck = CreateFrame("CheckButton", "AeternumCraftersRecipesOnlyCheck", parent, "UICheckButtonTemplate")
    recipesCheck:SetSize(24, 24)
    recipesCheck:SetPoint("LEFT", maxLabel, "RIGHT", 8, 0)
    recipesCheck:SetChecked(recipesOnly)
    recipesCheckW = recipesCheck

    local recipesLabel = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    recipesLabel:SetPoint("LEFT", recipesCheck, "RIGHT", 2, 0)
    recipesLabel:SetText("Nur mit Rezepten")
    recipesLabel:SetTextColor(0.87, 0.89, 0.83)

    recipesCheck:SetScript("OnClick", function(self)
        recipesOnly = self:GetChecked() and true or false
        ns:SetFilter("crafters", "recipesOnly", recipesOnly)
        RefreshList(true)
    end)

    classDropdown = ns.UI:CreateClassDropdown(parent, 124, classFilter, function(token)
        classFilter = token
        LOCKPICK.active = false
        RefreshLockpickButton()
        ns:SetFilterString("crafters", "class", token)
        SanitizeSortKey()
        lastRenderKey = nil
        RefreshList(true)
    end)
    classDropdown:SetPoint("LEFT", recipesLabel, "RIGHT", 8, 0)

    profDropdown = CreateProfessionDropdown(parent, 160, selectedProfession, function(key)
        selectedProfession = key
        recipeFilter = nil
        LOCKPICK.active = false
        RefreshLockpickButton()
        ns:SetFilterString("crafters", "profession", key or "all")
        SanitizeSortKey()
        lastRenderKey = nil
        RefreshList(true)
    end)
    profDropdown:SetPoint("LEFT", classDropdown, "RIGHT", 6, 0)

    LOCKPICK.btn = ns.UI.CreateButton(parent, "", 126, 24)
    LOCKPICK.btn:SetPoint("LEFT", profDropdown, "RIGHT", 8, 0)
    LOCKPICK.btn.icon = LOCKPICK.btn:CreateTexture(nil, "ARTWORK")
    LOCKPICK.btn.icon:SetSize(15, 15)
    LOCKPICK.btn.icon:SetPoint("LEFT", LOCKPICK.btn, "LEFT", 7, 0)
    LOCKPICK.btn.icon:SetTexture((ns.Keys and ns.Keys.ICON_LOCKPICK) or "Interface\\Icons\\Spell_Nature_MoonKey")
    LOCKPICK.btn.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    LOCKPICK.btn.label:SetFontObject("AeternumGameFontNormalSmall")
    LOCKPICK.btn.label:ClearAllPoints()
    LOCKPICK.btn.label:SetPoint("LEFT", LOCKPICK.btn.icon, "RIGHT", 5, 0)
    LOCKPICK.btn.label:SetText("Schlossknacker")
    LOCKPICK.btn:SetScript("OnClick", function()
        LOCKPICK.active = not LOCKPICK.active
        recipeFilter = nil
        SanitizeSortKey()
        RefreshLockpickButton()
        lastRenderKey = nil
        RefreshList(true)
    end)
    LOCKPICK.btn:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Schlossknacker (Schurken)", 1.00, 0.82, 0.30)
            GameTooltip:AddLine("Zeigt alle Schurken der Gilde mit Schlossknacken, sortiert nach Knack-Level.", 0.87, 0.89, 0.83, true)
            GameTooltip:Show()
        end
    end)
    LOCKPICK.btn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    RefreshLockpickButton()

    local function ResetAllFilters()
        LOCKPICK.active = false
        RefreshLockpickButton()
        searchQuery = ""
        searchBox:SetText("")
        searchBox:ClearFocus()
        placeholder:Show()
        onlineOnly = false
        onlineCheck:SetChecked(false)
        ns:SetFilter("crafters", "online", false)
        maxSkillOnly = false
        maxCheck:SetChecked(false)
        ns:SetFilter("crafters", "maxSkill", false)
        recipesOnly = false
        recipesCheck:SetChecked(false)
        ns:SetFilter("crafters", "recipesOnly", false)
        selectedProfession = nil
        ns:SetFilterString("crafters", "profession", "all")
        if profDropdown and type(profDropdown.SetValue) == "function" then
            profDropdown:SetValue(nil)
        end
        classFilter = nil
        ns:SetFilterString("crafters", "class", nil)
        classDropdown:SetValue(nil)
        recipeFilter = nil
        SanitizeSortKey()
        lastRenderKey = nil
        RefreshList(true)
    end

    resetFiltersBtn = ns.UI:CreateResetFiltersButton(parent, ResetAllFilters)
    resetFiltersBtn:SetPoint("LEFT", searchClearBtn, "RIGHT", 8, 0)

    statusText = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    statusText:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -4, controlsY - 37)
    statusText:SetJustifyH("RIGHT")
    statusText:SetTextColor(0.75, 0.78, 0.70)

    recipeChip = CreateFrame("Button", nil, parent)
    recipeChip:SetHeight(22)
    recipeChip:SetPoint("LEFT", resetFiltersBtn, "RIGHT", 8, 0)
    recipeChip:RegisterForClicks("LeftButtonUp")
    local chipBg = recipeChip:CreateTexture(nil, "BACKGROUND")
    chipBg:SetTexture("Interface\\Buttons\\WHITE8x8")
    chipBg:SetAllPoints(recipeChip)
    chipBg:SetVertexColor(0.24, 0.30, 0.25, 0.95)
    local chipHl = recipeChip:CreateTexture(nil, "HIGHLIGHT")
    chipHl:SetTexture("Interface\\Buttons\\WHITE8x8")
    chipHl:SetAllPoints(recipeChip)
    chipHl:SetVertexColor(1, 1, 1, 0.10)
    recipeChip.label = recipeChip:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    recipeChip.label:SetPoint("LEFT", recipeChip, "LEFT", 8, 0)
    recipeChip.label:SetPoint("RIGHT", recipeChip, "RIGHT", -8, 0)
    recipeChip.label:SetJustifyH("LEFT")
    recipeChip.label:SetWordWrap(false)
    recipeChip.label:SetTextColor(0.87, 0.89, 0.83)
    recipeChip:Hide()
    recipeChip:SetScript("OnClick", function()
        recipeFilter = nil
        lastRenderKey = nil
        RefreshList(true)
    end)
    recipeChip:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Klick: Filter entfernen", 1, 1, 1)
            GameTooltip:Show()
        end
    end)
    recipeChip:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    local listTemplate = BackdropTemplateMixin and "BackdropTemplate" or nil
    local listPanel = CreateFrame("Frame", nil, parent, listTemplate)
    listPanel:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, controlsY - 58)
    listPanel:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

    if type(listPanel.SetBackdrop) == "function" then
        listPanel:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        listPanel:SetBackdropColor(0.09, 0.11, 0.10, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(listPanel, 0.09, 0.11, 0.10)
        listPanel:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end

    local HEADER_HEIGHT = 20
    headerFrame = CreateFrame("Frame", nil, listPanel)
    headerFrame:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 6, -6)
    headerFrame:SetPoint("TOPRIGHT", listPanel, "TOPRIGHT", -28, -6)
    headerFrame:SetHeight(HEADER_HEIGHT)

    local function HeaderText(x, width, text, justify)
        local fs = headerFrame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        fs:SetPoint("LEFT", headerFrame, "LEFT", x, 0)
        fs:SetWidth(width)
        fs:SetJustifyH(justify or "LEFT")
        fs:SetWordWrap(false)
        fs:SetText(text)
        fs:SetTextColor(0.66, 0.70, 0.58)
        return fs
    end

    nameHeaderText = HeaderText(NAME_X, 160, "Name")
    twinkHeaderText = HeaderText(0, 150, "Twink")
    skillHeaderText = HeaderText(0, SKILL_W, "Skill", "CENTER")
    bookHeaderText = HeaderText(0, BOOK_W, "Rezepte", "CENTER")
    actionsHeaderText = HeaderText(0, 60, "Aktionen", "CENTER")

    addonHeaderBtn = CreateFrame("Frame", nil, headerFrame)
    addonHeaderBtn:SetSize(ADDON_ICON_SIZE - 2, ADDON_ICON_SIZE - 2)
    addonHeaderBtn:EnableMouse(true)
    local addonHeaderIcon = addonHeaderBtn:CreateTexture(nil, "ARTWORK")
    addonHeaderIcon:SetAllPoints(addonHeaderBtn)
    addonHeaderIcon:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Emblem.tga")
    addonHeaderIcon:SetAlpha(0.85)
    addonHeaderBtn:SetScript("OnEnter", function(self)
        if not GameTooltip then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("Aeternum-Addon", 0.72, 0.77, 0.63)
        GameTooltip:AddLine("Spieler nutzt das Aeternum-Addon", 1, 1, 1)
        GameTooltip:Show()
    end)
    addonHeaderBtn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    local function SetSort(key)
        if sortKey == key then
            if sortAsc then
                sortAsc = false
            else
                sortKey = nil
                sortAsc = true
            end
        else
            sortKey = key
            sortAsc = true
        end
        ns:SetFilterString("crafters", "sortKey", sortKey)
        ns:SetFilter("crafters", "sortAsc", sortAsc)
        RefreshList(true)
        UpdateHeaders(ComputeLayout(currentAvailWidth, selectedProfession == nil))
    end

    ns.UI:AttachSortButton(headerFrame, nameHeaderText, function()
        SetSort("name")
    end)
    ns.UI:AttachSortButton(headerFrame, skillHeaderText, function()
        if not selectedProfession and not LOCKPICK.active then
            return
        end
        SetSort("skill")
    end)
    bookHeaderBtn = ns.UI:AttachSortButton(headerFrame, bookHeaderText, function()
        SetSort(LOCKPICK.active and "level" or "recipes")
    end)
    local headerLine = listPanel:CreateTexture(nil, "ARTWORK")
    headerLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    headerLine:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    headerLine:SetHeight(ns:PixelSize(headerLine))
    headerLine:SetPoint("TOPLEFT", headerFrame, "BOTTOMLEFT", 0, -1)
    headerLine:SetPoint("TOPRIGHT", headerFrame, "BOTTOMRIGHT", 0, -1)

    scrollFrame = CreateFrame("ScrollFrame", "AeternumCraftersScrollFrame", listPanel, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 6, -6 - HEADER_HEIGHT - 3)
    scrollFrame:SetPoint("BOTTOMRIGHT", listPanel, "BOTTOMRIGHT", -28, 6)
    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll() or 0
        local maxScroll = self:GetVerticalScrollRange() or 0
        local nextScroll = current - (delta * ROW_HEIGHT * 3)
        if nextScroll < 0 then
            nextScroll = 0
        elseif nextScroll > maxScroll then
            nextScroll = maxScroll
        end
        self:SetVerticalScroll(nextScroll)
    end)

    scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(currentAvailWidth, 1)
    scrollFrame:SetScrollChild(scrollChild)
    scrollFrame:SetScript("OnSizeChanged", function(_, width)
        if width and width > 0 then
            local rounded = math.floor(width + 0.5)
            scrollChild:SetWidth(rounded)
            if rounded ~= currentAvailWidth then
                currentAvailWidth = rounded
                RefreshList(false)
            end
        end
    end)

    emptyText = listPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    emptyText:SetPoint("CENTER", listPanel, "CENTER", -10, 0)
    emptyText:SetText("Keine passenden Handwerker gefunden.")
    emptyText:Hide()

    ns:RegisterRosterListener(function()
        if not (rootFrame and rootFrame:IsVisible()) then
            return
        end
        if classDropdown and type(classDropdown.Refresh) == "function" then
            classDropdown:Refresh()
        end
        if profDropdown and type(profDropdown.Refresh) == "function" then
            profDropdown:Refresh()
        end
        RefreshList(false)
    end)

    if type(ns.RegisterSyncListener) == "function" then
        ns:RegisterSyncListener(function()
            if not (rootFrame and rootFrame:IsVisible()) then
                return
            end
            RefreshList(false)
        end)
    end

    if ns.Keys and type(ns.Keys.RegisterOnChange) == "function" then
        ns.Keys:RegisterOnChange(function()
            if LOCKPICK.active and rootFrame and rootFrame:IsVisible() then
                RefreshList(false)
            end
        end)
    end

    ns:RegisterUIReset(function()
        LOCKPICK.active = false
        RefreshLockpickButton()
        searchQuery = ""
        searchBox:SetText("")
        searchBox:ClearFocus()
        placeholder:Show()
        onlineOnly, maxSkillOnly, recipesOnly = false, true, false
        onlineCheck:SetChecked(false)
        maxCheck:SetChecked(true)
        recipesCheck:SetChecked(false)
        selectedProfession = nil
        recipeFilter = nil
        ns:SetFilterString("crafters", "profession", "all")
        if profDropdown and type(profDropdown.SetValue) == "function" then
            profDropdown:SetValue(nil)
        end
        classFilter = nil
        classDropdown:SetValue(nil)
        sortKey, sortAsc = nil, true
        SanitizeSortKey()
        RefreshList(true)
    end)

    RefreshList(true)
end

local function OnShow()
    ns:RequestGuildRoster()
    if classDropdown and type(classDropdown.Refresh) == "function" then
        classDropdown:Refresh()
    end
    if profDropdown and type(profDropdown.Refresh) == "function" then
        profDropdown:Refresh()
    end
    if scrollFrame then
        local w = math.floor((scrollFrame:GetWidth() or 0) + 0.5)
        if w > 0 then
            currentAvailWidth = w
            scrollChild:SetWidth(w)
        end
    end
    RefreshList(false)
end

ns:RegisterModule({
    id = "crafters",
    title = "Handwerker",
    order = 20,
    Build = Build,
    OnShow = OnShow,
})
