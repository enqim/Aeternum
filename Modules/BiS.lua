local _, ns = ...

-- Hauptmenüpunkt "Best in Slot".
-- Oben die Tabs "Gear" (noch deaktiviert) und "Verzauberungen". Links eine Charakterfenster-Darstellung
-- mit den Slots; jeder Slot zeigt das Symbol der besten Verzauberung. Rechts die Liste aller
-- Verzauberungen des gewählten Slots (beste Wahl zuerst, danach die Alternativen).
--
-- Daten: ns.BiSEnchants[KLASSE][spec][slot] = { id, id, ... }  (lua\BiS_Enchants.lua)
-- IDs werden aufgelöst über ns.Recipes.<beruf> (lua\Recipes.lua) und ns.NPCEnchants (lua\NPCEnchants.lua).

local WHITE = "Interface\\Buttons\\WHITE8x8"
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
local ROW_H = 38
local BG_DARKEN = 0.77 -- Abdunkelung des Hintergrunds (0 = keine, 1 = schwarz)
local MODEL_AMBIENT = 1.0 -- Helligkeit des 3D-Modells (Umgebungslicht, 0..1)
local MODEL_DIRECT = 0.9 -- gerichtetes Licht auf das Modell (0..1)

-- Slots wie im Charakterfenster.
-- key = Schlüssel in BiS_Enchants.lua (nil = keine Verzauberung).
-- gearKey = Schlüssel in BiS_Gear.lua (nil = kein Gear-Slot).
local LEFT_SLOTS = {
    { key = "head",      gearKey = "head",      token = "HeadSlot",     label = "Kopf" },
    { key = "neck",      gearKey = "neck",      token = "NeckSlot",     label = "Hals" },
    { key = "shoulders", gearKey = "shoulders", token = "ShoulderSlot", label = "Schultern" },
    { key = "back",      gearKey = "back",      token = "BackSlot",     label = "Rücken" },
    { key = "chest",     gearKey = "chest",     token = "ChestSlot",    label = "Brust" },
    { key = nil,         gearKey = nil,         token = "ShirtSlot",    label = "Hemd" },
    { key = nil,         gearKey = nil,         token = "TabardSlot",   label = "Wappenrock" },
    { key = "wrists",    gearKey = "wrists",    token = "WristSlot",    label = "Handgelenke" },
}
local RIGHT_SLOTS = {
    { key = "hands",   gearKey = "hands",    token = "HandsSlot",    label = "Hände" },
    { key = nil,       gearKey = "waist",    token = "WaistSlot",    label = "Taille" },
    { key = "legs",    gearKey = "legs",     token = "LegsSlot",     label = "Beine" },
    { key = "feet",    gearKey = "feet",     token = "FeetSlot",     label = "Füße" },
    { key = nil,       gearKey = "finger1",  token = "Finger0Slot",  label = "Ring 1" },
    { key = nil,       gearKey = "finger2",  token = "Finger1Slot",  label = "Ring 2" },
    { key = nil,       gearKey = "trinket1", token = "Trinket0Slot", label = "Schmuck 1" },
    { key = nil,       gearKey = "trinket2", token = "Trinket1Slot", label = "Schmuck 2" },
}
local BOTTOM_SLOTS = {
    { key = "weapon", gearKey = "mainhand", token = "MainHandSlot",      label = "Waffe" },
    { key = "shield", gearKey = "offhand",  token = "SecondaryHandSlot", label = "Schild / Nebenhand" },
    { key = "ranged", gearKey = "ranged",   token = "RangedSlot",        label = "Fernkampf" },
}

local SOURCE_LABEL = {
    enchanting = "Verzauberkunst",
    blacksmithing = "Schmiedekunst",
    leatherworking = "Lederverarbeitung",
    alchemy = "Alchemie",
    tailoring = "Schneiderei",
    engineering = "Ingenieurskunst",
    npc = "NPC",
}
local SOURCE_ORDER = { "enchanting", "blacksmithing", "leatherworking", "alchemy", "tailoring", "engineering" }

local SPEC_LABEL = {
    protection = "Schutz", arms = "Waffen", fury = "Furor",
    balance = "Gleichgewicht", feral = "Wilder Kampf", restoration = "Wiederherstellung",
    holy = "Heilig", shadow = "Schatten", discipline = "Disziplin", retribution = "Vergeltung",
    beastmastery = "Tierherrschaft", marksmanship = "Treffsicherheit", survival = "Überleben", frost = "Frost", arcane = "Arkan", fire = "Feuer", affliction = "Gebrechen", demonology = "Dämonologie", destruction = "Zerstörung", elemental = "Elementar", enhancement = "Verstärkung", assassination = "Meucheln", combat = "Kampf", subtlety = "Täuschung",
}
local SPEC_ORDER = { protection = 1, arms = 2, fury = 3, balance = 1, feral = 2, restoration = 3, discipline = 1, holy = 2, shadow = 3, retribution = 3, assassination = 1, combat = 2, subtlety = 3, elemental = 1, enhancement = 2, beastmastery = 1, marksmanship = 2, survival = 3, frost = 1, arcane = 2, fire = 3, affliction = 1, demonology = 2, destruction = 3 }

local rootFrame
local slotPanel, detailPanel, modelFrame, bgFrame, modelClip
local SetupModelControls, ApplyBackground
local slotButtons = {}
local rowPool = {}
local classDropdown
local activeTab = "enchants" -- "gear", "enchants", "consumables"
local selectedPhase = "preraid"
local gearTab, consBtn, enchTab, consHeaders, consEmpty = nil, nil, nil, {}, {}
local phaseHost
local phaseButtons = {}
local consRows = { {}, {}, {} }
local specButtons = {}
local headingText, subText, emptyText
local classHost, specHost

local selectedClass, selectedSpec, selectedSlot

-- ---------------------------------------------------------------------------
-- Daten

local function GetData()
    return type(ns.BiSEnchants) == "table" and ns.BiSEnchants or {}
end

local function ClassLabel(token)
    local names = _G.LOCALIZED_CLASS_NAMES_MALE
    if type(names) == "table" and names[token] then
        return names[token]
    end
    return token
end

local function SortedClasses()
    local list = {}
    for token in pairs(GetData()) do
        list[#list + 1] = token
    end
    table.sort(list, function(a, b)
        local la, lb = ClassLabel(a), ClassLabel(b)
        if ns.LowerUTF8 then
            la, lb = ns:LowerUTF8(la), ns:LowerUTF8(lb)
        end
        if la ~= lb then
            return la < lb
        end
        return a < b
    end)
    return list
end

local function SortedSpecs(class)
    local list = {}
    local classData = GetData()[class]
    if type(classData) == "table" then
        for spec in pairs(classData) do
            list[#list + 1] = spec
        end
    end
    table.sort(list, function(a, b)
        local oa, ob = SPEC_ORDER[a] or 99, SPEC_ORDER[b] or 99
        if oa ~= ob then
            return oa < ob
        end
        return a < b
    end)
    return list
end

-- Eintrag zu einer ID suchen: gibt entry, sourceKey zurück.
local function FindEntry(id)
    if type(ns.NPCEnchants) == "table" and ns.NPCEnchants[id] then
        return ns.NPCEnchants[id], "npc"
    end
    if type(ns.Recipes) == "table" then
        for _, key in ipairs(SOURCE_ORDER) do
            local section = ns.Recipes[key]
            if type(section) == "table" and section[id] then
                return section[id], key
            end
        end
    end
    return nil, nil
end

local function GetChoices(slotKey)
    if not slotKey or not selectedClass or not selectedSpec then
        return nil
    end
    local classData = GetData()[selectedClass]
    local specData = type(classData) == "table" and classData[selectedSpec] or nil
    local list = type(specData) == "table" and specData[slotKey] or nil
    if type(list) == "table" and #list > 0 then
        return list
    end
    return nil
end

local function GetGearChoices(slotDef)
    if not slotDef or not slotDef.gearKey or not selectedClass or not selectedSpec then
        return nil
    end
    local gData = type(ns.BiSGear) == "table" and ns.BiSGear[selectedClass] or nil
    local sData = type(gData) == "table" and gData[selectedSpec] or nil
    local pData = type(sData) == "table" and sData[selectedPhase] or nil
    local list = type(pData) == "table" and pData[slotDef.gearKey] or nil
    if type(list) == "table" and #list > 0 then
        return list
    end
    return nil
end

local function GearItemInfo(id)
    local meta = type(ns.BiSGearItems) == "table" and ns.BiSGearItems[id] or nil
    local name = meta and meta.nameDE or nil
    local qual = meta and meta.qual or nil
    if (not name or not qual) and type(GetItemInfo) == "function" then
        local ok, gName, _, gQual = pcall(GetItemInfo, id)
        if ok then
            name = name or gName
            qual = qual or gQual
        end
    end
    return name or ("ID " .. tostring(id)), qual
end

local function QualityRGB(qual)
    if qual == 2 then
        return 0.12, 1.00, 0.00
    elseif qual == 3 then
        return 0.25, 0.65, 1.00
    elseif qual == 4 then
        return 0.78, 0.42, 1.00
    elseif qual == 5 then
        return 1.00, 0.50, 0.00
    end
    return 0.90, 0.90, 0.92
end

local function IsItemEquipped(id, slotToken)
    if not id or not slotToken or type(GetInventorySlotInfo) ~= "function" or type(GetInventoryItemID) ~= "function" then
        return false
    end
    local okSlot, slotId = pcall(GetInventorySlotInfo, slotToken)
    if not okSlot or not slotId then
        return false
    end
    local okItem, equippedId = pcall(GetInventoryItemID, "player", slotId)
    return okItem and equippedId == id
end

local function HasGearDataForClass(classToken)
    return type(ns.BiSGear) == "table" and type(ns.BiSGear[classToken]) == "table"
end

-- ---------------------------------------------------------------------------
-- Symbole und Tooltips

local function IconFor(id, kind)
    local icon
    if kind == "item" then
        if type(GetItemIcon) == "function" then
            icon = GetItemIcon(id)
        end
        if not icon and C_Item and type(C_Item.GetItemIconByID) == "function" then
            icon = C_Item.GetItemIconByID(id)
        end
    else
        if type(GetSpellTexture) == "function" then
            icon = GetSpellTexture(id)
        end
        if not icon and C_Spell and type(C_Spell.GetSpellTexture) == "function" then
            icon = C_Spell.GetSpellTexture(id)
        end
    end
    return icon or QUESTION
end


-- Link für den Chat (Shift-Klick). Nutzt den Spiel-Link, sonst einen selbst gebauten.
local function BuildLink(id, kind)
    local entry = FindEntry(id)
    local name = entry and entry.nameDE or tostring(id)
    if kind == "item" then
        if type(GetItemInfo) == "function" then
            local _, link = GetItemInfo(id)
            if type(link) == "string" and link ~= "" then
                return link
            end
        end
        return string.format("|cffffffff|Hitem:%d:0:0:0:0:0:0:0:0|h[%s]|h|r", id, name)
    end
    local link
    if type(GetSpellLink) == "function" then
        link = GetSpellLink(id)
    end
    if not link and C_Spell and type(C_Spell.GetSpellLink) == "function" then
        link = C_Spell.GetSpellLink(id)
    end
    if type(link) == "string" and link ~= "" then
        return link
    end
    return string.format("|cff71d5ff|Hspell:%d|h[%s]|h|r", id, name)
end

local function InsertLink(id, kind)
    if type(ChatEdit_InsertLink) == "function" then
        ChatEdit_InsertLink(BuildLink(id, kind))
    end
end

local function ShowLinkTooltip(owner, id, kind, anchor)
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
    local ok = pcall(GameTooltip.SetHyperlink, GameTooltip, (kind == "item" and "item:" or "spell:") .. tostring(id))
    if not ok then
        GameTooltip:ClearLines()
    end
    local entry = FindEntry(id)
    if GameTooltip:NumLines() == 0 then
        GameTooltip:AddLine(entry and entry.nameDE or ("ID " .. tostring(id)), 1, 1, 1)
    end
    GameTooltip:AddLine("Shift-Klick: im Chat verlinken", 0.64, 0.67, 0.60)
    GameTooltip:Show()
end

local function ShowSlotTooltip(btn)
    GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
    GameTooltip:AddLine(btn.def.label, 1, 0.82, 0)
    if activeTab == "gear" then
        local gChoices = GetGearChoices(btn.def)
        if not gChoices then
            if not HasGearDataForClass(selectedClass) then
                GameTooltip:AddLine("Für diese Klasse sind noch keine BiS-Gear-Daten hinterlegt.", 0.64, 0.67, 0.60, true)
            else
                GameTooltip:AddLine("Kein Item für diesen Slot hinterlegt.", 0.64, 0.67, 0.60)
            end
        else
            for index, item in ipairs(gChoices) do
                local name, qual = GearItemInfo(item.id)
                local r, g, b = QualityRGB(qual)
                local tag
                if IsItemEquipped(item.id, btn.def.token) then
                    tag = "|cff66dd66Angelegt|r"
                elseif index == 1 then
                    tag = "|cff66dd66Beste Wahl|r"
                else
                    tag = "|cffa0a898Alternative|r"
                end
                GameTooltip:AddDoubleLine(name, tag, r, g, b)
                if item.src and item.src ~= "" then
                    GameTooltip:AddLine("   " .. item.src, 0.64, 0.67, 0.60)
                end
            end
            GameTooltip:AddLine("Shift-Klick: beste Wahl im Chat verlinken", 0.64, 0.67, 0.60)
        end
        GameTooltip:Show()
        return
    end
    local choices = GetChoices(btn.def.key)
    if not choices then
        GameTooltip:AddLine("Keine Verzauberung hinterlegt.", 0.64, 0.67, 0.60)
    else
        for index, id in ipairs(choices) do
            local entry, source = FindEntry(id)
            local name = entry and entry.nameDE or ("ID " .. tostring(id))
            local tag = index == 1 and "|cff66dd66Beste Wahl|r" or "|cffa0a898Alternative|r"
            GameTooltip:AddDoubleLine(name, tag, 1, 1, 1)
            if source then
                GameTooltip:AddLine("   " .. SOURCE_LABEL[source], 0.64, 0.67, 0.60)
            end
        end
        GameTooltip:AddLine("Shift-Klick: beste Wahl im Chat verlinken", 0.64, 0.67, 0.60)
    end
    GameTooltip:Show()
end

-- ---------------------------------------------------------------------------
-- Oberfläche: kleine Bausteine

local function MakePanel(parent)
    local panel = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    if type(panel.SetBackdrop) == "function" then
        panel:SetBackdrop({
            bgFile = WHITE,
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
    return panel
end

local function StyleFlat(btn, active)
    if active then
        btn.bg:SetVertexColor(0.30, 0.34, 0.31, 1)
        btn.bottomBorder:SetHeight(3)
        btn.bottomBorder:SetVertexColor(0.66, 0.70, 0.58, 1)
        btn.label:SetTextColor(0.93, 0.94, 0.89)
    else
        btn.bg:SetVertexColor(0.14, 0.17, 0.16, 1)
        btn.bottomBorder:SetHeight(ns:PixelSize(btn.bottomBorder))
        btn.bottomBorder:SetVertexColor(0.29, 0.33, 0.31, 0.80)
        btn.label:SetTextColor(0.64, 0.67, 0.60)
    end
end

local function MakeFlatButton(parent, text, width)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(width, 24)
    btn:RegisterForClicks("LeftButtonUp")

    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetTexture(WHITE)
    btn.bg:SetAllPoints(btn)

    local function BorderLine()
        local t = btn:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE)
        t:SetVertexColor(0.29, 0.33, 0.31, 0.80)
        return t
    end
    local top = BorderLine()
    local px = ns:PixelSize(top)
    top:SetHeight(px)
    top:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    local left = BorderLine()
    left:SetWidth(px)
    left:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    local right = BorderLine()
    right:SetWidth(px)
    right:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    btn.bottomBorder = btn:CreateTexture(nil, "BORDER")
    btn.bottomBorder:SetTexture(WHITE)
    btn.bottomBorder:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 0)
    btn.bottomBorder:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(1, 1, 1, 0.08)
    hl:SetAllPoints(btn)

    btn.label = btn:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    btn.label:SetPoint("CENTER", btn, "CENTER", 0, 0)
    btn.label:SetText(text)
    return btn
end

-- ---------------------------------------------------------------------------
-- Slots

local function EmptySlotTexture(token)
    if type(GetInventorySlotInfo) == "function" then
        local ok, _, texture = pcall(GetInventorySlotInfo, token)
        if ok and texture then
            return texture
        end
    end
    return QUESTION
end

local function CreateSlotButton(parent, def)
    local btn = CreateFrame("Button", nil, parent)
    btn.def = def
    btn:RegisterForClicks("LeftButtonUp")

    btn.icon = btn:CreateTexture(nil, "ARTWORK")
    btn.icon:SetPoint("CENTER", btn, "CENTER", 0, 0)
    btn.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    btn.frameTex = btn:CreateTexture(nil, "OVERLAY")
    btn.frameTex:SetTexture("Interface\\Buttons\\UI-Quickslot2")
    btn.frameTex:SetPoint("CENTER", btn, "CENTER", 0, 0)

    btn.selected = btn:CreateTexture(nil, "OVERLAY", nil, 1)
    btn.selected:SetTexture("Interface\\Buttons\\CheckButtonHilight")
    btn.selected:SetBlendMode("ADD")
    btn.selected:SetAllPoints(btn)
    btn.selected:Hide()

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
    hl:SetBlendMode("ADD")
    hl:SetAllPoints(btn)

    btn.count = btn:CreateFontString(nil, "OVERLAY", "AeternumNumberFontNormalSmall")
    btn.count:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)

    btn:SetScript("OnEnter", ShowSlotTooltip)
    btn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    btn:SetScript("OnClick", function(self)
        if IsShiftKeyDown() then
            if activeTab == "gear" then
                local gChoices = GetGearChoices(self.def)
                if gChoices and gChoices[1] then
                    InsertLink(gChoices[1].id, "item")
                end
                return
            end
            local choices = GetChoices(self.def.key)
            if choices then
                local entry = FindEntry(choices[1])
                InsertLink(choices[1], entry and entry.kind or "spell")
            end
            return
        end
        ns.BiSPage.SelectSlot(self.def)
    end)

    slotButtons[#slotButtons + 1] = btn
    return btn
end

local function SizeSlotButton(btn, size)
    btn:SetSize(size, size)
    btn.icon:SetSize(size - 2, size - 2)
    btn.frameTex:SetSize(size * 64 / 37, size * 64 / 37)
end

local function UpdateSlotButton(btn)
    if activeTab == "gear" then
        local gChoices = GetGearChoices(btn.def)
        if gChoices then
            btn.icon:SetTexture(IconFor(gChoices[1].id, "item"))
            btn.icon:SetVertexColor(1, 1, 1)
            btn.icon:SetDesaturated(false)
            btn.count:SetText(#gChoices > 1 and tostring(#gChoices) or "")
        else
            btn.icon:SetTexture(EmptySlotTexture(btn.def.token))
            btn.icon:SetVertexColor(0.55, 0.55, 0.55)
            btn.count:SetText("")
        end
        btn.selected:SetShown(selectedSlot == btn.def)
        return
    end
    local choices = GetChoices(btn.def.key)
    if choices then
        local id = choices[1]
        local entry = FindEntry(id)
        local kind = entry and entry.kind or "spell"
        btn.icon:SetTexture(IconFor(id, kind))
        btn.icon:SetVertexColor(1, 1, 1)
        btn.icon:SetDesaturated(false)
        btn.count:SetText(#choices > 1 and tostring(#choices) or "")
    else
        btn.icon:SetTexture(EmptySlotTexture(btn.def.token))
        btn.icon:SetVertexColor(0.55, 0.55, 0.55)
        btn.count:SetText("")
    end
    if selectedSlot == btn.def then
        btn.selected:Show()
    else
        btn.selected:Hide()
    end
end

local function Relayout()
    if not slotPanel or not BOTTOM_SLOTS[#BOTTOM_SLOTS].button then
        return -- Slots sind noch nicht alle erzeugt (Größenänderung während Build)
    end
    local h = slotPanel:GetHeight() or 400
    local w = slotPanel:GetWidth() or 470
    if h < 120 then
        return
    end
    local step = math.max(24, math.min(41, math.floor((h - 24) / 9)))
    local size = step - 4
    local pad = 12

    for _, btn in ipairs(slotButtons) do
        SizeSlotButton(btn, size)
    end
    for i, def in ipairs(LEFT_SLOTS) do
        def.button:ClearAllPoints()
        def.button:SetPoint("TOPLEFT", slotPanel, "TOPLEFT", pad, -(pad + (i - 1) * step))
    end
    for i, def in ipairs(RIGHT_SLOTS) do
        def.button:ClearAllPoints()
        def.button:SetPoint("TOPRIGHT", slotPanel, "TOPRIGHT", -pad, -(pad + (i - 1) * step))
    end
    local bottomWidth = #BOTTOM_SLOTS * step - 4
    for i, def in ipairs(BOTTOM_SLOTS) do
        def.button:ClearAllPoints()
        def.button:SetPoint("BOTTOMLEFT", slotPanel, "BOTTOMLEFT", (w - bottomWidth) / 2 + (i - 1) * step, pad)
    end
    if modelClip then
        modelClip:ClearAllPoints()
        modelClip:SetPoint("TOPLEFT", slotPanel, "TOPLEFT", pad + size + 8, -pad)
        modelClip:SetPoint("BOTTOMRIGHT", slotPanel, "BOTTOMRIGHT", -(pad + size + 8), pad + step)
    end
end

-- ---------------------------------------------------------------------------
-- Detailliste

local function GetRow(index)
    local row = rowPool[index]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, detailPanel)
    row:SetHeight(ROW_H)
    row:RegisterForClicks("LeftButtonUp")

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture(WHITE)
    row.bg:SetAllPoints(row)
    row.bg:SetVertexColor(0.46, 0.53, 0.47, 0.00)

    local sep = row:CreateTexture(nil, "BORDER")
    sep:SetTexture(WHITE)
    sep:SetVertexColor(0.55, 0.60, 0.52, 0.28)
    sep:SetHeight(ns:PixelSize(sep))
    sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(0.66, 0.70, 0.58, 0.12)
    hl:SetAllPoints(row)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(30, 30)
    row.icon:SetPoint("LEFT", row, "LEFT", 6, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.rank = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.rank:SetPoint("RIGHT", row, "RIGHT", -8, 5)
    row.rank:SetJustifyH("RIGHT")

    row.source = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.source:SetPoint("RIGHT", row, "RIGHT", -8, -8)
    row.source:SetJustifyH("RIGHT")
    row.source:SetTextColor(0.64, 0.67, 0.60)

    row.name = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
    row.name:SetPoint("RIGHT", row, "RIGHT", -130, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row:SetScript("OnEnter", function(self)
        if self.entryId then
            ShowLinkTooltip(self, self.entryId, self.entryKind, "ANCHOR_LEFT")
        end
    end)
    row:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    row:SetScript("OnClick", function(self)
        if not self.entryId then
            return
        end
        if IsShiftKeyDown() then
            InsertLink(self.entryId, self.entryKind)
            return
        end
        -- Im Gear-Modus keine Weiterleitung an Handwerker (reine Item-Anzeige)
        if self.entrySource == "gear" then
            return
        end
        -- Rezept eines Berufs: zu den Handwerkern, die es können
        if self.entrySource == "npc" then
            if ns.RecipeBook and type(ns.RecipeBook.ShowCategory) == "function" then
                GameTooltip:Hide()
                ns.RecipeBook:ShowCategory("npc")
            end
        elseif self.entrySource and ns.CraftersShowRecipe then
            GameTooltip:Hide()
            ns.CraftersShowRecipe(self.entryId, self.entrySource, self.entryName)
        end
    end)

    rowPool[index] = row
    return row
end

local CONS_GROUPS = {
    { key = "flask", label = "Fläschchen" },
    { key = "elixir", label = "Elixiere" },
    { key = "potion", label = "Tränke" },
}

local function GetConsumables()
    local data = type(ns.BiSConsumables) == "table" and ns.BiSConsumables[selectedClass] or nil
    return type(data) == "table" and data[selectedSpec] or nil
end

local function GetConsRow(col, index)
    local row = consRows[col][index]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, detailPanel)
    row:SetHeight(ROW_H)
    row:RegisterForClicks("LeftButtonUp")

    local sep = row:CreateTexture(nil, "BORDER")
    sep:SetTexture(WHITE)
    sep:SetVertexColor(0.55, 0.60, 0.52, 0.28)
    sep:SetHeight(ns:PixelSize(sep))
    sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(0.66, 0.70, 0.58, 0.12)
    hl:SetAllPoints(row)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(30, 30)
    row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.name = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetHeight(ROW_H - 4)

    row:SetScript("OnEnter", function(self)
        if self.entryId then
            ShowLinkTooltip(self, self.entryId, self.entryKind, "ANCHOR_LEFT")
        end
    end)
    row:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    row:SetScript("OnClick", function(self)
        if not self.entryId then
            return
        end
        if IsShiftKeyDown() then
            InsertLink(self.entryId, self.entryKind)
            return
        end
        if self.entrySource and ns.CraftersShowRecipe then
            GameTooltip:Hide()
            ns.CraftersShowRecipe(self.entryId, self.entrySource, self.entryName)
        end
    end)

    consRows[col][index] = row
    return row
end

-- Drei Spalten: Fläschchen, Elixiere, Tränke
local function RefreshConsumables()
    local data = GetConsumables()
    local gap = 8
    local width = math.floor(((detailPanel:GetWidth() or 600) - 16 - gap * 2) / 3)
    for col, group in ipairs(CONS_GROUPS) do
        local x = 8 + (col - 1) * (width + gap)
        local header = consHeaders[col]
        if not header then
            header = detailPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            header:SetTextColor(0.72, 0.77, 0.63)
            consHeaders[col] = header
            consEmpty[col] = detailPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
        end
        header:ClearAllPoints()
        header:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", x + 4, -114)
        header:SetText(group.label)
        header:Show()

        for _, row in ipairs(consRows[col]) do
            row:Hide()
        end
        local ids = data and data[group.key] or nil
        local count = type(ids) == "table" and #ids or 0
        consEmpty[col]:ClearAllPoints()
        consEmpty[col]:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", x + 4, -138)
        consEmpty[col]:SetText("Keine Angabe")
        consEmpty[col]:SetShown(count == 0)

        for index = 1, count do
            local id = ids[index]
            local row = GetConsRow(col, index)
            local entry, source = FindEntry(id)
            local kind = entry and entry.kind or "item"
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", x, -(134 + (index - 1) * ROW_H))
            row:SetWidth(width)
            row.entryId, row.entryKind = id, kind
            row.entrySource, row.entryName = source, entry and entry.nameDE or nil
            row.icon:SetTexture(IconFor(id, kind))
            row.name:SetText(entry and entry.nameDE or ("ID " .. tostring(id)))
            if index == 1 then
                row.name:SetTextColor(1, 0.85, 0.30)
            else
                row.name:SetTextColor(0.87, 0.89, 0.83)
            end
            row:Show()
        end
    end
end

local function HideConsumables()
    for col = 1, #CONS_GROUPS do
        if consHeaders[col] then
            consHeaders[col]:Hide()
        end
        if consEmpty[col] then
            consEmpty[col]:Hide()
        end
        for _, row in ipairs(consRows[col]) do
            row:Hide()
        end
    end
end

local function RefreshDetail()
    if not detailPanel then
        return
    end
    local def = selectedSlot

    if gearTab then
        StyleFlat(gearTab, activeTab == "gear")
    end
    if enchTab then
        StyleFlat(enchTab, activeTab == "enchants")
    end
    if consBtn then
        StyleFlat(consBtn, activeTab == "consumables")
    end
    if phaseHost then
        phaseHost:SetShown(activeTab == "gear")
        for _, pb in ipairs(phaseButtons) do
            StyleFlat(pb, pb.phaseKey == selectedPhase)
        end
    end

    if activeTab == "consumables" then
        for _, row in ipairs(rowPool) do
            row:Hide()
        end
        emptyText:Hide()
        headingText:SetText("Verbrauchsgüter")
        if selectedClass and selectedSpec then
            subText:SetText(ClassLabel(selectedClass) .. " – " .. (SPEC_LABEL[selectedSpec] or selectedSpec))
        else
            subText:SetText("")
        end
        RefreshConsumables()
        return
    end
    HideConsumables()

    for _, row in ipairs(rowPool) do
        row:Hide()
    end

    if activeTab == "gear" then
        local phaseLabel = (selectedPhase == "p1") and "Phase 1" or "Pre-Raid"
        headingText:SetText(def and def.label or "Gear")
        if selectedClass and selectedSpec then
            subText:SetText(ClassLabel(selectedClass) .. " – " .. (SPEC_LABEL[selectedSpec] or selectedSpec) .. " (" .. phaseLabel .. ")")
        else
            subText:SetText("")
        end
        if not HasGearDataForClass(selectedClass) then
            emptyText:SetText("Für " .. ClassLabel(selectedClass or "") .. " sind noch keine BiS-Gear-Daten hinterlegt.")
            emptyText:Show()
            return
        end
        local gChoices = def and GetGearChoices(def) or nil
        if not gChoices then
            emptyText:SetText(def and "Für diesen Slot ist kein Item hinterlegt." or "Kein Slot gewählt.")
            emptyText:Show()
            return
        end
        emptyText:Hide()
        for index, item in ipairs(gChoices) do
            local row = GetRow(index)
            local name, qual = GearItemInfo(item.id)
            local r, g, b = QualityRGB(qual)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 8, -(112 + (index - 1) * ROW_H))
            row:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -8, -(112 + (index - 1) * ROW_H))
            row.entryId, row.entryKind = item.id, "item"
            row.entrySource, row.entryName = "gear", name
            row.icon:SetTexture(IconFor(item.id, "item"))
            row.name:SetText(name)
            row.name:SetTextColor(r, g, b)
            if IsItemEquipped(item.id, def.token) then
                row.rank:SetText("Angelegt")
                row.rank:SetTextColor(0.40, 0.87, 0.40)
            elseif index == 1 then
                row.rank:SetText("Beste Wahl")
                row.rank:SetTextColor(1.00, 0.85, 0.30)
            else
                row.rank:SetText("Alternative")
                row.rank:SetTextColor(0.64, 0.67, 0.60)
            end
            row.source:SetText(item.src or "")
            row:Show()
        end
        return
    end

    local choices = def and GetChoices(def.key) or nil
    headingText:SetText(def and def.label or "")
    if selectedClass and selectedSpec then
        subText:SetText(ClassLabel(selectedClass) .. " – " .. (SPEC_LABEL[selectedSpec] or selectedSpec))
    else
        subText:SetText("")
    end

    if not choices then
        emptyText:SetText(def and "Für diesen Slot ist keine Verzauberung hinterlegt." or "Kein Slot gewählt.")
        emptyText:Show()
        return
    end
    emptyText:Hide()

    for index, id in ipairs(choices) do
        local row = GetRow(index)
        local entry, source = FindEntry(id)
        local kind = entry and entry.kind or "spell"
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 8, -(112 + (index - 1) * ROW_H))
        row:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -8, -(112 + (index - 1) * ROW_H))
        row.entryId, row.entryKind = id, kind
        row.entrySource, row.entryName = source, entry and entry.nameDE or nil
        row.icon:SetTexture(IconFor(id, kind))
        row.name:SetText(entry and entry.nameDE or ("ID " .. tostring(id)))
        row.name:SetTextColor(index == 1 and 1 or 0.87, index == 1 and 0.85 or 0.89, index == 1 and 0.30 or 0.83)
        if index == 1 then
            row.rank:SetText("Beste Wahl")
            row.rank:SetTextColor(0.40, 0.87, 0.40)
        else
            row.rank:SetText("Alternative")
            row.rank:SetTextColor(0.64, 0.67, 0.60)
        end
        row.source:SetText(source and SOURCE_LABEL[source] or "?")
        row:Show()
    end
end

local function RefreshSlots()
    for _, btn in ipairs(slotButtons) do
        UpdateSlotButton(btn)
    end
end

-- ---------------------------------------------------------------------------
-- Klasse / Spec

local function StyleSelectors()
    if classDropdown then
        classDropdown:SetValue(selectedClass)
    end
    for _, btn in ipairs(specButtons) do
        StyleFlat(btn, btn.token == selectedSpec)
    end
end

local function RebuildSpecButtons()
    for _, btn in ipairs(specButtons) do
        btn:Hide()
    end
    local x = 0
    for index, spec in ipairs(SortedSpecs(selectedClass)) do
        local btn = specButtons[index]
        if not btn then
            btn = MakeFlatButton(specHost, "", 86)
            btn:SetScript("OnClick", function(self)
                selectedSpec = self.token
                ns.BiSPage.Refresh()
            end)
            specButtons[index] = btn
        end
        btn.token = spec
        btn.label:SetText(SPEC_LABEL[spec] or spec)
        local w = math.max(86, math.ceil((btn.label:GetStringWidth() or 60) + 28))
        btn:SetWidth(w)
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", specHost, "TOPLEFT", x, 0)
        btn:Show()
        x = x + w + 4
    end
end

local function RebuildClassButtons()
    if not classDropdown then
        local function Options()
            local list = {}
            for _, token in ipairs(SortedClasses()) do
                local r, g, b = ns:GetClassColor(token, nil, 0.87, 0.89, 0.83)
                list[#list + 1] = { key = token, label = ClassLabel(token), r = r, g = g, b = b }
            end
            return list
        end
        classDropdown = ns.UI:CreateDropdown(classHost, 200, "Klasse wählen", selectedClass, Options, function(token)
            if not token then
                return
            end
            selectedClass = token
            local specs = SortedSpecs(selectedClass)
            selectedSpec = specs[1]
            RebuildSpecButtons()
            ns.BiSPage.Refresh()
        end, true)
        classDropdown:SetPoint("TOPLEFT", classHost, "TOPLEFT", 0, 0)
    end
    classDropdown:SetValue(selectedClass)
end

-- Talentreihenfolge der Klassen (Reiter 1-3) in Classic
local TALENT_TABS = {
    WARRIOR = { "arms", "fury", "protection" },
    PALADIN = { "holy", "protection", "retribution" },
    HUNTER = { "beastmastery", "marksmanship", "survival" },
    ROGUE = { "assassination", "combat", "subtlety" },
    PRIEST = { "discipline", "holy", "shadow" },
    SHAMAN = { "elemental", "enhancement", "restoration" },
    MAGE = { "arcane", "fire", "frost" },
    WARLOCK = { "affliction", "demonology", "destruction" },
    DRUID = { "balance", "feral", "restoration" },
}

-- Ausgegebene Talentpunkte eines Talentbaums (aktive Talentgruppe): Summe der Ränge aller Talente.
-- Gleiche Abfrage wie in AchievementsClassic, sie funktioniert in WoW Forever.
local function TabPoints(tab)
    if type(GetNumTalents) ~= "function" or type(GetTalentInfo) ~= "function" then
        return 0
    end
    local group
    if C_SpecializationInfo and type(C_SpecializationInfo.GetActiveSpecGroup) == "function" then
        local ok, g = pcall(C_SpecializationInfo.GetActiveSpecGroup, false, false)
        group = ok and tonumber(g) or nil
    end
    if not group and type(GetActiveTalentGroup) == "function" then
        local ok, g = pcall(GetActiveTalentGroup, false, false)
        group = ok and tonumber(g) or nil
    end
    local okCount, count = pcall(GetNumTalents, tab)
    count = okCount and tonumber(count) or 0
    local total = 0
    for index = 1, count do
        local ok, _, _, _, _, rank = pcall(GetTalentInfo, tab, index, false, false, group)
        if not ok then
            ok, _, _, _, _, rank = pcall(GetTalentInfo, tab, index)
        end
        if ok then
            total = total + (tonumber(rank) or 0)
        end
    end
    return total
end

-- Spec mit den meisten Talentpunkten, sonst nil (keine Punkte, gleich viele oder keine Talentdaten)
local function PlayerSpec(class)
    local tabs = TALENT_TABS[class]
    if not tabs then
        return nil
    end
    local best, bestPoints, tie = nil, 0, false
    for index, spec in ipairs(tabs) do
        local points = TabPoints(index)
        if points > bestPoints then
            best, bestPoints, tie = spec, points, false
        elseif points == bestPoints and points > 0 then
            tie = true
        end
    end
    if tie then
        return nil
    end
    return best
end

local function EnsureSelection()
    local classes = SortedClasses()
    local valid = false
    for _, token in ipairs(classes) do
        if token == selectedClass then
            valid = true
        end
    end
    if not valid then
        local _, playerClass = UnitClass("player")
        local hasPlayer = false
        for _, token in ipairs(classes) do
            if token == playerClass then
                hasPlayer = true
            end
        end
        selectedClass = hasPlayer and playerClass or classes[1]
        selectedSpec = nil
    end
    local specs = SortedSpecs(selectedClass)
    local specValid = false
    for _, spec in ipairs(specs) do
        if spec == selectedSpec then
            specValid = true
        end
    end
    if not specValid then
        local _, playerClass = UnitClass("player")
        local mine = selectedClass == playerClass and PlayerSpec(playerClass) or nil
        local mineValid = false
        for _, spec in ipairs(specs) do
            if spec == mine then
                mineValid = true
            end
        end
        selectedSpec = mineValid and mine or specs[1]
    end
    if not selectedSlot then
        for _, def in ipairs(LEFT_SLOTS) do
            if def.key and GetChoices(def.key) then
                selectedSlot = def
                break
            end
        end
    end
end

-- Hintergrund: exakt die Texturen des Charakterfensters (CharacterModelFrame) übernehmen.
-- Pfade, Ausschnitte, Entsättigung, Färbung und die abdunkelnde Schicht werden zur Laufzeit ausgelesen.
local function BlizzRegion(globalName, key)
    local r = _G[globalName]
    if not r and type(_G.CharacterModelFrame) == "table" then
        r = _G.CharacterModelFrame[key]
    end
    return r
end

local function CopyTexture(dst, src)
    if not src or type(src.GetTexture) ~= "function" then
        return false
    end
    local path = src:GetTexture()
    if not path then
        return false
    end
    dst:SetTexture(path)
    if type(src.GetTexCoord) == "function" then
        local ok = pcall(function()
            dst:SetTexCoord(src:GetTexCoord())
        end)
        if not ok then
            dst:SetTexCoord(0, 1, 0, 1)
        end
    end
    if type(src.IsDesaturated) == "function" then
        dst:SetDesaturated(src:IsDesaturated() and true or false)
    end
    if type(src.GetVertexColor) == "function" then
        local r, g, b, a = src:GetVertexColor()
        if r then
            dst:SetVertexColor(r, g, b, a or 1)
        end
    end
    return true
end

ApplyBackground = function()
    if not bgFrame then
        return
    end
    -- Blizzard setzt die Rasse erst beim Anzeigen des Charakterfensters.
    if type(_G.SetPaperDollBackground) == "function" and type(_G.CharacterModelFrame) == "table" then
        pcall(_G.SetPaperDollBackground, _G.CharacterModelFrame, "player")
    end

    local src = {
        tl = BlizzRegion("CharacterModelFrameBackgroundTopLeft", "BackgroundTopLeft"),
        tr = BlizzRegion("CharacterModelFrameBackgroundTopRight", "BackgroundTopRight"),
        bl = BlizzRegion("CharacterModelFrameBackgroundBotLeft", "BackgroundBotLeft")
            or BlizzRegion("CharacterModelFrameBackgroundBottomLeft", "BackgroundBottomLeft"),
        br = BlizzRegion("CharacterModelFrameBackgroundBotRight", "BackgroundBotRight")
            or BlizzRegion("CharacterModelFrameBackgroundBottomRight", "BackgroundBottomRight"),
    }

    local okTL = CopyTexture(bgFrame.tl, src.tl)
    local okTR = CopyTexture(bgFrame.tr, src.tr)
    local okBL = CopyTexture(bgFrame.bl, src.bl)
    local okBR = CopyTexture(bgFrame.br, src.br)

    if not (okTL and okTR) then
        -- Fallback: Rassenbild nach Blizzards Namensschema
        local _, raceFile = UnitRace("player")
        local base = "Interface\\DressUpFrame\\DressUpBackground-" .. tostring(raceFile or "Orc")
        bgFrame.tl:SetTexture(base .. "1")
        bgFrame.tl:SetTexCoord(0, 0.828125, 0, 0.958984375)
        bgFrame.tr:SetTexture(base .. "2")
        bgFrame.tr:SetTexCoord(0, 0.296875, 0, 0.958984375)
        bgFrame.tl:SetDesaturated(true)
        bgFrame.tr:SetDesaturated(true)
        okBL, okBR = false, false
    end

    -- Aufteilung: feste Blizzard-Maße (212x245 + 19x245 oben, 212x128 + 19x128 unten).
    -- Ausgelesene Größen waren unzuverlässig (sichtbare Naht), deshalb nicht verwendet.
    bgFrame.splitX = 212 / 231
    bgFrame.hasBottom = okBL and okBR
    bgFrame.splitY = bgFrame.hasBottom and (245 / 373) or 1
    bgFrame.bl:SetShown(bgFrame.hasBottom)
    bgFrame.br:SetShown(bgFrame.hasBottom)

    -- Abdunkelnde Schicht: die Farbe der Blizzard-Schicht lässt sich nicht auslesen (Farbtextur),
    -- deshalb fest: Grau (entsättigt) und schwarz abgedunkelt wie im Charakterfenster.
    -- Die Abdunkelung steckt direkt in den Hintergrund-Texturen (keine Schicht darüber),
    -- damit das 3D-Modell und die Slots nicht abgedunkelt werden.
    local k = 1 - BG_DARKEN
    for _, tex in ipairs({ bgFrame.tl, bgFrame.tr, bgFrame.bl, bgFrame.br }) do
        tex:SetDesaturated(true)
        tex:SetVertexColor(k, k, k, 1)
    end
    bgFrame.shade:Hide()

    bgFrame:GetScript("OnSizeChanged")(bgFrame, bgFrame:GetWidth(), bgFrame:GetHeight())
end

-- Modell: Mausrad = Zoom, linke Maustaste ziehen = drehen, mittlere Maustaste ziehen = verschieben.
local ZOOM_DEFAULT, ZOOM_MIN, ZOOM_MAX = 0.85, 0.50, 1.72

local function ApplyModelView(model)
    local w = model:GetWidth() or 230
    local h = model:GetHeight() or 215
    local maxX, maxY = math.max(0, w * 0.44), math.max(0, h * 0.44)
    model.viewOffsetX = math.max(-maxX, math.min(maxX, model.viewOffsetX or 0))
    model.viewOffsetY = math.max(-maxY, math.min(maxY, model.viewOffsetY or 0))
    if type(model.SetViewTranslation) == "function" then
        model:SetViewTranslation(model.viewOffsetX, model.viewOffsetY)
    end
end

local function ResetModelView(model)
    model.viewOffsetX, model.viewOffsetY = 0, 0
    model.zoomScale = ZOOM_DEFAULT
    if type(model.SetFacing) == "function" then
        model:SetFacing(0)
    end
    if type(model.RefreshCamera) == "function" then
        model:RefreshCamera()
    end
    if type(model.SetCamDistanceScale) == "function" then
        model:SetCamDistanceScale(model.zoomScale)
    end
    ApplyModelView(model)
end

SetupModelControls = function(model, clip)
    model.viewOffsetX, model.viewOffsetY = 0, 0
    model.zoomScale = ZOOM_DEFAULT
    model:EnableMouse(true)
    model:EnableMouseWheel(true)

    model:SetScript("OnMouseWheel", function(self, delta)
        self.zoomScale = math.max(ZOOM_MIN, math.min(ZOOM_MAX, (self.zoomScale or ZOOM_DEFAULT) - delta * 0.05))
        if type(self.RefreshCamera) == "function" then
            self:RefreshCamera()
        end
        if type(self.SetCamDistanceScale) == "function" then
            self:SetCamDistanceScale(self.zoomScale)
        end
        ApplyModelView(self)
    end)

    local function OnDrag(self)
        if not self.dragButton or not IsMouseButtonDown(self.dragButton) then
            self.dragButton = nil
            self:SetScript("OnUpdate", nil)
            return
        end
        local x, y = GetCursorPosition()
        local dx, dy = x - self.lastX, y - self.lastY
        self.lastX, self.lastY = x, y
        if self.dragButton == "LeftButton" then
            self:SetFacing((self:GetFacing() or 0) + dx * 0.01)
        elseif self.dragButton == "MiddleButton" then
            local scale = self:GetEffectiveScale() or 1
            if scale <= 0 then
                scale = 1
            end
            self.viewOffsetX = (self.viewOffsetX or 0) + dx / scale
            self.viewOffsetY = (self.viewOffsetY or 0) + dy / scale
            ApplyModelView(self)
        end
    end
    model:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" and button ~= "MiddleButton" then
            return
        end
        self.dragButton = button
        self.lastX, self.lastY = GetCursorPosition()
        self:SetScript("OnUpdate", OnDrag)
    end)
    model:SetScript("OnMouseUp", function(self, button)
        if button == self.dragButton then
            self.dragButton = nil
            self:SetScript("OnUpdate", nil)
        end
    end)
    model:SetScript("OnHide", function(self)
        self.dragButton = nil
        self:SetScript("OnUpdate", nil)
    end)

    -- Zurücksetzen (Position, Zoom, Drehung)
    local reset = CreateFrame("Button", nil, clip)
    reset:SetSize(18, 18)
    reset:SetPoint("TOPLEFT", clip, "TOPLEFT", 6, -6)
    reset:SetFrameLevel(model:GetFrameLevel() + 6)
    reset:RegisterForClicks("LeftButtonUp")
    reset:SetNormalTexture("Interface\\Buttons\\UI-RefreshButton")
    reset:SetAlpha(0.72)
    reset:SetScript("OnEnter", function(self)
        self:SetAlpha(1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Ansicht zurücksetzen", 1, 1, 1)
        GameTooltip:AddLine("Mausrad: Zoom", 0.64, 0.67, 0.60)
        GameTooltip:AddLine("Linke Maustaste ziehen: drehen", 0.64, 0.67, 0.60)
        GameTooltip:AddLine("Mittlere Maustaste ziehen: verschieben", 0.64, 0.67, 0.60)
        GameTooltip:Show()
    end)
    reset:SetScript("OnLeave", function(self)
        self:SetAlpha(0.72)
        GameTooltip:Hide()
    end)
    reset:SetScript("OnClick", function()
        ResetModelView(model)
    end)
end

-- ---------------------------------------------------------------------------
-- Seite

ns.BiSPage = ns.BiSPage or {}

function ns.BiSPage.SelectSlot(def)
    selectedSlot = def
    if activeTab == "consumables" then
        activeTab = "enchants"
    end
    RefreshSlots()
    RefreshDetail()
end

function ns.BiSPage.Refresh()
    if not rootFrame then
        return
    end
    EnsureSelection()
    -- Slot gehört zur Slot-Tabelle, Auswahl bleibt beim Wechsel der Spec erhalten
    RebuildClassButtons()
    RebuildSpecButtons()
    StyleSelectors()
    RefreshSlots()
    RefreshDetail()
end

local function RefreshModel()
    if modelFrame and type(modelFrame.SetUnit) == "function" then
        pcall(modelFrame.SetUnit, modelFrame, "player")
        if type(modelFrame.SetCamDistanceScale) == "function" then
            pcall(modelFrame.SetCamDistanceScale, modelFrame, modelFrame.zoomScale or ZOOM_DEFAULT)
        end
        pcall(ApplyModelView, modelFrame)
        if type(modelFrame.SetLight) == "function" then
            -- enabled, omni, dirX, dirY, dirZ, ambIntensity, ambRGB, dirIntensity, dirRGB
            pcall(modelFrame.SetLight, modelFrame, true, false, 0, 1, -0.5,
                MODEL_AMBIENT, 1, 1, 1, MODEL_DIRECT, 1, 1, 1)
        end
    end
end

local function Build(parent)
    rootFrame = parent

    -- Tab-Zeile: "Gear", "Verzauberungen" und "Verbrauchsgüter"
    gearTab = MakeFlatButton(parent, "Gear", 90)
    gearTab:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    StyleFlat(gearTab, activeTab == "gear")
    gearTab:SetScript("OnClick", function()
        if activeTab ~= "gear" then
            activeTab = "gear"
            if HasGearDataForClass(selectedClass) and (not selectedSlot or not GetGearChoices(selectedSlot)) then
                for _, def in ipairs(LEFT_SLOTS) do
                    if GetGearChoices(def) then
                        selectedSlot = def
                        break
                    end
                end
            end
            ns.BiSPage.Refresh()
        end
    end)
    gearTab:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Gear", 1, 0.82, 0)
        GameTooltip:AddLine("Best-in-Slot-Ausrüstung (Pre-Raid / Phase 1). Daten werden klassenweise gepflegt.", 0.64, 0.67, 0.60, true)
        GameTooltip:Show()
    end)
    gearTab:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    enchTab = MakeFlatButton(parent, "Verzauberungen", 130)
    enchTab:SetPoint("TOPLEFT", gearTab, "TOPRIGHT", 4, 0)
    StyleFlat(enchTab, activeTab == "enchants")
    enchTab:SetScript("OnClick", function()
        if activeTab ~= "enchants" then
            activeTab = "enchants"
            ns.BiSPage.Refresh()
        end
    end)

    consBtn = MakeFlatButton(parent, "Verbrauchsgüter", 130)
    consBtn:SetPoint("TOPLEFT", enchTab, "TOPRIGHT", 4, 0)
    StyleFlat(consBtn, activeTab == "consumables")
    consBtn:SetScript("OnClick", function()
        if activeTab ~= "consumables" then
            activeTab = "consumables"
            ns.BiSPage.Refresh()
        end
    end)
    consBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Verbrauchsgüter", 1, 0.82, 0)
        GameTooltip:AddLine("Beste Fläschchen, Elixiere und Tränke der gewählten Spec.", 0.64, 0.67, 0.60, true)
        GameTooltip:Show()
    end)
    consBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    local body = CreateFrame("Frame", nil, parent)
    body:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -30)
    body:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

    -- Linke Seite: Charakter mit Slots
    slotPanel = MakePanel(body)
    slotPanel:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
    slotPanel:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
    slotPanel:SetWidth(430)
    slotPanel:SetScript("OnSizeChanged", Relayout)

    -- Hintergrund wie im Charakterfenster (Texturen werden in ApplyBackground übernommen).
    bgFrame = CreateFrame("Frame", nil, slotPanel)
    bgFrame:SetFrameLevel(slotPanel:GetFrameLevel() + 1)
    bgFrame:SetPoint("TOPLEFT", slotPanel, "TOPLEFT", 4, -4)
    bgFrame:SetPoint("BOTTOMRIGHT", slotPanel, "BOTTOMRIGHT", -4, 4)
    bgFrame.tl = bgFrame:CreateTexture(nil, "BACKGROUND")
    bgFrame.tr = bgFrame:CreateTexture(nil, "BACKGROUND")
    bgFrame.bl = bgFrame:CreateTexture(nil, "BACKGROUND")
    bgFrame.br = bgFrame:CreateTexture(nil, "BACKGROUND")
    bgFrame.shade = bgFrame:CreateTexture(nil, "BORDER")
    bgFrame.shade:SetTexture(WHITE)
    bgFrame.shade:SetAllPoints(bgFrame)
    bgFrame.splitX, bgFrame.splitY, bgFrame.hasBottom = 212 / 231, 1, false
    bgFrame:SetScript("OnSizeChanged", function(self, w, h)
        if not w or not h or w <= 0 or h <= 0 then
            return
        end
        local sx = self.splitX * w
        local sy = self.splitY * h
        self.tl:ClearAllPoints()
        self.tl:SetPoint("TOPLEFT", self, "TOPLEFT", 0, 0)
        self.tl:SetPoint("BOTTOMRIGHT", self, "TOPLEFT", sx, -sy)
        self.tr:ClearAllPoints()
        self.tr:SetPoint("TOPLEFT", self, "TOPLEFT", sx, 0)
        self.tr:SetPoint("BOTTOMRIGHT", self, "TOPRIGHT", 0, -sy)
        self.bl:ClearAllPoints()
        self.bl:SetPoint("TOPLEFT", self, "TOPLEFT", 0, -sy)
        self.bl:SetPoint("BOTTOMRIGHT", self, "BOTTOMLEFT", sx, 0)
        self.br:ClearAllPoints()
        self.br:SetPoint("TOPLEFT", self, "TOPLEFT", sx, -sy)
        self.br:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", 0, 0)
    end)
    ApplyBackground()

    modelClip = CreateFrame("Frame", nil, slotPanel)
    modelClip:SetFrameLevel(slotPanel:GetFrameLevel() + 2)
    if type(modelClip.SetClipsChildren) == "function" then
        modelClip:SetClipsChildren(true)
    end

    local okModel, model = pcall(CreateFrame, "DressUpModel", nil, modelClip)
    if okModel and model then
        modelFrame = model
        modelFrame:SetAllPoints(modelClip)
        SetupModelControls(modelFrame, modelClip)
    end

    for _, def in ipairs(LEFT_SLOTS) do
        def.button = CreateSlotButton(slotPanel, def)
        def.button:SetFrameLevel(slotPanel:GetFrameLevel() + 3)
    end
    for _, def in ipairs(RIGHT_SLOTS) do
        def.button = CreateSlotButton(slotPanel, def)
        def.button:SetFrameLevel(slotPanel:GetFrameLevel() + 3)
    end
    for _, def in ipairs(BOTTOM_SLOTS) do
        def.button = CreateSlotButton(slotPanel, def)
        def.button:SetFrameLevel(slotPanel:GetFrameLevel() + 3)
    end

    -- Rechte Seite: Auswahl und Liste
    detailPanel = MakePanel(body)
    detailPanel:SetPoint("TOPLEFT", slotPanel, "TOPRIGHT", 8, 0)
    detailPanel:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)

    classHost = CreateFrame("Frame", nil, detailPanel)
    classHost:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 10, -10)
    classHost:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -10, -10)
    classHost:SetHeight(24)

    -- Phasen-Umschalter (nur im Gear-Tab sichtbar)
    phaseHost = CreateFrame("Frame", nil, classHost)
    phaseHost:SetPoint("TOPRIGHT", classHost, "TOPRIGHT", 0, 0)
    phaseHost:SetSize(184, 24)
    local phases = (type(ns.BiSGearPhases) == "table" and #ns.BiSGearPhases > 0) and ns.BiSGearPhases or {
        { key = "preraid", label = "Pre-Raid" },
        { key = "p1", label = "Phase 1" },
    }
    local px = 0
    for i, ph in ipairs(phases) do
        local pb = MakeFlatButton(phaseHost, ph.label, 88)
        pb.phaseKey = ph.key
        pb:SetPoint("TOPLEFT", phaseHost, "TOPLEFT", px, 0)
        pb:SetScript("OnClick", function(self)
            if selectedPhase ~= self.phaseKey then
                selectedPhase = self.phaseKey
                ns.BiSPage.Refresh()
            end
        end)
        phaseButtons[i] = pb
        px = px + 92
    end
    phaseHost:SetShown(activeTab == "gear")

    detailPanel:HookScript("OnSizeChanged", function()
        if activeTab == "consumables" then
            RefreshDetail()
        end
    end)

    specHost = CreateFrame("Frame", nil, detailPanel)
    specHost:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 10, -40)
    specHost:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -10, -40)
    specHost:SetHeight(24)

    headingText = detailPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    headingText:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 14, -74)
    headingText:SetTextColor(0.72, 0.77, 0.63)

    subText = detailPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    subText:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -14, -78)
    subText:SetJustifyH("RIGHT")
    subText:SetTextColor(0.75, 0.78, 0.70)

    local line = detailPanel:CreateTexture(nil, "ARTWORK")
    line:SetTexture(WHITE)
    line:SetVertexColor(0.55, 0.60, 0.52, 0.45)
    line:SetHeight(ns:PixelSize(line))
    line:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 10, -104)
    line:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -10, -104)

    emptyText = detailPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    emptyText:SetPoint("TOP", detailPanel, "TOP", 0, -140)
    emptyText:Hide()

    Relayout()
    ns.BiSPage.Refresh()
end

local function OnShow()
    ApplyBackground()
    Relayout()
    RefreshModel()
    ns.BiSPage.Refresh()
end

ns:RegisterModule({
    id = "bis",
    title = "Best in Slot",
    order = 22,
    Build = Build,
    OnShow = OnShow,
})
