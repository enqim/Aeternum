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
local activeTab = "gear" -- "gear", "enchants", "consumables"
local selectedPhase = "p1"
local gearTab, consBtn, enchTab, consHeaders, consEmpty = nil, nil, nil, {}, {}
local phaseHost
local phaseButtons = {}
local consRows = { {}, {}, {} }
local specButtons = {}
local headingText, subText, emptyText
local classHost, specHost

local selectedClass, selectedSpec, selectedSlot
local scoreUI = {}
local currentScore = nil
local reportUI = {}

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

local function SafeGetItemInfo(item)
    if not item then
        return nil
    end
    local fn = (C_Item and type(C_Item.GetItemInfo) == "function" and C_Item.GetItemInfo)
        or (type(GetItemInfo) == "function" and GetItemInfo)
        or nil
    if fn then
        local ok, n1, n2, n3, n4, n5, n6, n7, n8, n9 = pcall(fn, item)
        if ok and n1 ~= nil then
            return n1, n2, n3, n4, n5, n6, n7, n8, n9
        end
    end
    return nil
end

local function GearItemInfo(id)
    local meta = type(ns.BiSGearItems) == "table" and ns.BiSGearItems[id] or nil
    local gName, _, gQual = SafeGetItemInfo(id)
    if not gName and C_Item and type(C_Item.GetItemNameByID) == "function" then
        gName = C_Item.GetItemNameByID(id)
    end
    local name = (type(gName) == "string" and gName ~= "" and gName) or (meta and meta.nameDE) or nil
    local qual = gQual or (meta and meta.qual) or nil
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

local function IsViewingOwnClass()
    if type(UnitClass) ~= "function" then
        return false
    end
    local _, playerClass = UnitClass("player")
    return selectedClass ~= nil and selectedClass == playerClass
end

local function MatchLabel(match)
    if match == "bis1" then
        return "|cff4ef280Beste Wahl|r"
    elseif match == "bisHigher" then
        return "|cff4ef280Phase 1 (T1) BiS|r"
    elseif match == "bisAlt" then
        return "|cff73e066Alternative|r"
    elseif match == "stat" then
        return "|cfff2cc4dStat-Vergleich|r"
    elseif match == "fallback" then
        return "|cffa0a898Effekt-Schätzwert|r"
    elseif match == "empty" then
        return "|cffeb6b52Leer|r"
    end
    return ""
end

local function SlotBarColor(sr)
    if not sr or sr.handledBy2H then
        return nil
    end
    if sr.match == "bis1" or sr.match == "bisHigher" then
        return 0.30, 0.95, 0.50, 0.95
    elseif sr.match == "bisAlt" or (sr.ratio or 0) >= 0.80 then
        return 0.45, 0.88, 0.40, 0.95
    elseif (sr.ratio or 0) >= 0.55 then
        return 0.95, 0.80, 0.30, 0.95
    elseif sr.match == "empty" then
        return 0.35, 0.38, 0.36, 0.70
    end
    return 0.92, 0.42, 0.32, 0.95
end

local function RecomputeScore()
    if activeTab == "gear" and IsViewingOwnClass() and ns.BiSScore and HasGearDataForClass(selectedClass) and selectedSpec then
        currentScore = ns.BiSScore:Compute(selectedClass, selectedSpec, selectedPhase)
    else
        currentScore = nil
    end
end

local function UpdateScoreBarFill()
    if not scoreUI.barBg or not scoreUI.barFill then
        return
    end
    local w = scoreUI.barBg:GetWidth() or 0
    if w <= 2 then
        return
    end
    local ratio = 0
    if currentScore and ns.BiSScore and ns.BiSScore.SCALE_MAX and ns.BiSScore.SCALE_MAX > 0 then
        ratio = math.max(0, math.min(1, (currentScore.score or 0) / ns.BiSScore.SCALE_MAX))
    end
    if ratio <= 0 then
        scoreUI.barFill:Hide()
    else
        scoreUI.barFill:SetWidth(math.max(2, w * ratio))
        if currentScore and ns.BiSScore then
            local r, g, b = ns.BiSScore:ScoreColor(currentScore.score)
            scoreUI.barFill:SetVertexColor(r, g, b, 0.95)
        end
        scoreUI.barFill:Show()
    end
end

local function ShowScoreTooltip(owner)
    if not currentScore or not ns.BiSScore then
        return
    end
    local S = ns.BiSScore
    GameTooltip:SetOwner(owner, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine("Aeternum BiS-Readiness-Score", 1, 0.82, 0)
    GameTooltip:AddLine(ClassLabel(currentScore.class) .. " – " .. (SPEC_LABEL[currentScore.spec] or currentScore.spec), 0.75, 0.78, 0.70)
    GameTooltip:AddLine(" ")

    local p1 = (currentScore.phase == "p1") and currentScore or S:Compute(currentScore.class, currentScore.spec, "p1")
    local pre = (currentScore.phase == "preraid") and currentScore or S:Compute(currentScore.class, currentScore.spec, "preraid")
    if p1 then
        local r, g, b = S:ScoreColor(p1.score)
        GameTooltip:AddDoubleLine("Phase 1 (T1):", string.format("%s / 10.000", S:FormatScore(p1.score)), 0.9, 0.9, 0.88, r, g, b)
    end
    if pre then
        local r, g, b = S:ScoreColor(pre.score)
        GameTooltip:AddDoubleLine("Pre-Raid:", string.format("%s / 10.000", S:FormatScore(pre.score)), 0.9, 0.9, 0.88, r, g, b)
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(
        "BiS-Treffer:",
        string.format("%d Beste Wahl · %d Alt. (von %d)", currentScore.bisExact or 0, currentScore.bisAlt or 0, currentScore.bisTotal or 0),
        0.75, 0.78, 0.70, 0.93, 0.94, 0.89
    )
    if (currentScore.enchantTotal or 0) > 0 then
        local er, eg, eb = 0.45, 0.88, 0.40
        if (currentScore.enchanted or 0) < currentScore.enchantTotal then
            er, eg, eb = 0.95, 0.80, 0.30
        end
        GameTooltip:AddDoubleLine(
            "Verzauberungen:",
            string.format("%d / %d", currentScore.enchanted or 0, currentScore.enchantTotal),
            0.75, 0.78, 0.70, er, eg, eb
        )
        if type(currentScore.missingEnchants) == "table" and #currentScore.missingEnchants > 0 then
            GameTooltip:AddLine("Fehlt: " .. table.concat(currentScore.missingEnchants, ", "), 0.64, 0.67, 0.60, true)
        end
    end

    if type(currentScore.upgrades) == "table" and #currentScore.upgrades > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Größte Upgrades (" .. ((currentScore.phase == "p1") and "Phase 1 (T1)" or "Pre-Raid") .. "):", 0.72, 0.77, 0.63)
        for _, up in ipairs(currentScore.upgrades) do
            GameTooltip:AddDoubleLine(
                up.label .. ": " .. (up.bisName or "?"),
                string.format("+%s Pkt", S:FormatScore(up.gain)),
                0.88, 0.90, 0.86, 0.45, 0.88, 0.40
            )
        end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Rein lokale Berechnung auf Basis deiner Ausrüstung.", 0.55, 0.58, 0.53)
    GameTooltip:Show()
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
        local _, link = SafeGetItemInfo(id)
        if type(link) == "string" and link ~= "" then
            return link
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
        if currentScore and ns.BiSScore and btn.def.gearKey and type(currentScore.slots) == "table" then
            local sr = currentScore.slots[btn.def.gearKey]
            if sr then
                GameTooltip:AddLine(" ")
                if sr.handledBy2H then
                    GameTooltip:AddLine("Zweihandwaffe angelegt (zählt über Waffe)", 0.64, 0.67, 0.60)
                else
                    local pct = math.floor((sr.ratio or 0) * 100 + 0.5)
                    local slotMax = sr.slotMaxPoints or 0
                    local slotPts = sr.slotPoints or 0
                    local headerLeft
                    if slotMax > 0 then
                        headerLeft = string.format(
                            "Dein Slot: %d %% (%s / %s Pkt)",
                            pct,
                            ns.BiSScore:FormatScore(slotPts),
                            ns.BiSScore:FormatScore(slotMax)
                        )
                    else
                        headerLeft = string.format("Dein Slot: %d %%", pct)
                    end
                    GameTooltip:AddDoubleLine(headerLeft, MatchLabel(sr.match), 0.93, 0.94, 0.89)
                    if sr.eqItem and sr.eqItem.id then
                        local eqName = sr.eqItem.name
                        local eqQual = (sr.eqItem.qual and sr.eqItem.qual > 0) and sr.eqItem.qual or nil
                        if (not eqName or eqName == "") and type(sr.eqItem.link) == "string" then
                            eqName = sr.eqItem.link:match("%[(.-)%]")
                        end
                        if (not eqName or eqName == "") and btn.def.token and type(GetInventorySlotInfo) == "function" and type(GetInventoryItemLink) == "function" then
                            local okS, sId = pcall(GetInventorySlotInfo, btn.def.token)
                            if okS and sId then
                                local okL, liveLink = pcall(GetInventoryItemLink, "player", sId)
                                if okL and type(liveLink) == "string" then
                                    eqName = liveLink:match("%[(.-)%]")
                                end
                            end
                        end
                        if not eqQual and sr.eqItem.link then
                            local _, _, gQual = SafeGetItemInfo(sr.eqItem.link)
                            if tonumber(gQual) then
                                eqQual = tonumber(gQual)
                            end
                        end
                        local fallbackName, fallbackQual = GearItemInfo(sr.eqItem.id)
                        eqName = (eqName and eqName ~= "") and eqName or fallbackName
                        eqQual = eqQual or fallbackQual
                        local er, eg, eb = QualityRGB(eqQual)
                        GameTooltip:AddLine("Angelegt: " .. eqName, er, eg, eb)
                    end
                    local eqEP = sr.eqEP or math.floor((sr.eqVal or 0) + 0.5)
                    local bisEP = sr.bisEP or math.floor((sr.refVal or 0) + 0.5)
                    if sr.match == "bis1" or sr.match == "bisHigher" then
                        if bisEP > 0 then
                            GameTooltip:AddLine(string.format("Nutzwert: BiS-Referenz (%d EP)", bisEP), 0.72, 0.77, 0.63)
                        end
                    elseif sr.match == "fallback" then
                        GameTooltip:AddLine("Nutzwert: Keine direkten Stats (Effekt-Schätzwert)", 0.64, 0.67, 0.60)
                    elseif bisEP > 0 and (sr.match == "stat" or (sr.match == "bisAlt" and eqEP > 0)) then
                        GameTooltip:AddLine(string.format("Nutzwert: %d EP von %d EP", eqEP, bisEP), 0.75, 0.78, 0.70)
                    end
                    if (sr.gain or 0) > 0 then
                        GameTooltip:AddLine(
                            string.format("Potenzial: +%s Pkt durch Beste Wahl", ns.BiSScore:FormatScore(sr.gain)),
                            0.45, 0.88, 0.40
                        )
                    end
                    if sr.enchanted ~= nil then
                        if sr.enchanted then
                            GameTooltip:AddLine("Verzauberung: Aktiv", 0.45, 0.88, 0.40)
                        else
                            GameTooltip:AddLine("Verzauberung: Fehlt", 0.95, 0.80, 0.30)
                        end
                    end
                end
            end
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

    btn.scoreBar = btn:CreateTexture(nil, "OVERLAY", nil, 2)
    btn.scoreBar:SetTexture(WHITE)
    btn.scoreBar:SetHeight(3)
    btn.scoreBar:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 2, 1)
    btn.scoreBar:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 1)
    btn.scoreBar:Hide()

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
        if btn.scoreBar then
            local sr = (currentScore and btn.def.gearKey and type(currentScore.slots) == "table")
                and currentScore.slots[btn.def.gearKey] or nil
            local r, g, b, a = SlotBarColor(sr)
            if r then
                btn.scoreBar:SetVertexColor(r, g, b, a)
                btn.scoreBar:Show()
            else
                btn.scoreBar:Hide()
            end
        end
        return
    end
    if btn.scoreBar then
        btn.scoreBar:Hide()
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

local function ApplyDetailLayout(showCard)
    local headY = showCard and -152 or -74
    local subY = showCard and -156 or -78
    local lineY = showCard and -182 or -104
    local emptyY = showCard and -218 or -140
    local listStartY = showCard and 190 or 112
    headingText:ClearAllPoints()
    headingText:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 14, headY)
    subText:ClearAllPoints()
    subText:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -14, subY)
    if scoreUI.detailLine then
        scoreUI.detailLine:ClearAllPoints()
        scoreUI.detailLine:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 10, lineY)
        scoreUI.detailLine:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -10, lineY)
    end
    emptyText:ClearAllPoints()
    emptyText:SetPoint("TOP", detailPanel, "TOP", 0, emptyY)
    return listStartY
end

local function UpdateScoreCard()
    if not scoreUI.card then
        return false
    end
    local showCard = (activeTab == "gear") and (currentScore ~= nil) and (ns.BiSScore ~= nil)
    scoreUI.card:SetShown(showCard)
    if not showCard then
        return false
    end
    local S = ns.BiSScore
    local phaseLabel = (selectedPhase == "p1") and "Phase 1 (T1)" or "Pre-Raid"
    local r, g, b = S:ScoreColor(currentScore.score)
    scoreUI.title:SetText(string.format("BiS-Score (%s): %s / 10.000", phaseLabel, S:FormatScore(currentScore.score)))
    scoreUI.title:SetTextColor(r, g, b)

    if (currentScore.enchantTotal or 0) > 0 then
        scoreUI.enchantText:SetText(string.format("Verzauberungen: %d / %d", currentScore.enchanted or 0, currentScore.enchantTotal))
        if (currentScore.enchanted or 0) >= currentScore.enchantTotal then
            scoreUI.enchantText:SetTextColor(0.45, 0.88, 0.40)
        else
            scoreUI.enchantText:SetTextColor(0.95, 0.80, 0.30)
        end
    else
        scoreUI.enchantText:SetText("")
    end

    UpdateScoreBarFill()

    if type(currentScore.upgrades) == "table" and #currentScore.upgrades > 0 then
        local parts = {}
        for _, up in ipairs(currentScore.upgrades) do
            parts[#parts + 1] = string.format("%s (+%s)", up.label, S:FormatScore(up.gain))
        end
        scoreUI.upgradesText:SetText("Größte Upgrades: " .. table.concat(parts, " · "))
        scoreUI.upgradesText:SetTextColor(0.75, 0.78, 0.70)
    else
        scoreUI.upgradesText:SetText(string.format("Alle Slots auf BiS-Niveau! (BiS-Treffer: %d / %d)", (currentScore.bisExact or 0) + (currentScore.bisAlt or 0), currentScore.bisTotal or 0))
        scoreUI.upgradesText:SetTextColor(0.45, 0.88, 0.40)
    end
    return true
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

    local showCard = UpdateScoreCard()
    local listStartY = ApplyDetailLayout(showCard)

    if reportUI.btn then
        local hasFb = ns.Feedback and type(ns.Feedback.Send) == "function"
        local canReport = hasFb and selectedClass ~= nil and selectedSpec ~= nil and (activeTab == "consumables" or def ~= nil)
        reportUI.btn:SetShown(canReport and true or false)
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
        local phaseLabel = (selectedPhase == "p1") and "Phase 1 (T1)" or "Pre-Raid"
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
            row:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 8, -(listStartY + (index - 1) * ROW_H))
            row:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -8, -(listStartY + (index - 1) * ROW_H))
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
    if ns.BiSScore and type(ns.BiSScore.GetTalentTabPoints) == "function" then
        local pts = ns.BiSScore:GetTalentTabPoints()
        if type(pts) == "table" and pts[tab] ~= nil then
            return pts[tab]
        end
    end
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
        local mine = nil
        if selectedClass == playerClass then
            if ns.BiSScore and type(ns.BiSScore.GetPreferredPlayerSpec) == "function" then
                mine = ns.BiSScore:GetPreferredPlayerSpec()
            else
                mine = PlayerSpec(playerClass)
            end
        end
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
        activeTab = "gear"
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
    RecomputeScore()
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
        GameTooltip:AddLine("Best-in-Slot-Ausrüstung (Phase 1 (T1) & Pre-Raid). Daten werden klassenweise gepflegt.", 0.64, 0.67, 0.60, true)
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

    -- Info-Button (?) und kompaktes Erklär-Overlay zum BiS-Score
    local infoBtn = CreateFrame("Button", nil, parent)
    infoBtn:SetSize(22, 22)
    infoBtn:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -2, -2)
    infoBtn:RegisterForClicks("LeftButtonUp")
    local infoIcon = infoBtn:CreateTexture(nil, "ARTWORK")
    infoIcon:SetTexture("Interface\\FriendsFrame\\InformationIcon")
    infoIcon:SetAllPoints(infoBtn)
    infoIcon:SetVertexColor(0.66, 0.70, 0.58, 1)
    local infoHl = infoBtn:CreateTexture(nil, "HIGHLIGHT")
    infoHl:SetTexture("Interface\\FriendsFrame\\InformationIcon")
    infoHl:SetAllPoints(infoBtn)
    infoHl:SetVertexColor(1, 1, 1, 0.35)
    infoHl:SetBlendMode("ADD")

    local infoFrame = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    infoFrame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -30)
    infoFrame:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    infoFrame:SetFrameLevel((parent:GetFrameLevel() or 1) + 20)
    infoFrame:EnableMouse(true)
    if type(infoFrame.SetBackdrop) == "function" then
        infoFrame:SetBackdrop({
            bgFile = WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        infoFrame:SetBackdropColor(0.09, 0.11, 0.10, 0.97)
        infoFrame:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end
    infoFrame:Hide()

    local infoScroll = CreateFrame("ScrollFrame", "AeternumBiSInfoScroll", infoFrame, "UIPanelScrollFrameTemplate")
    infoScroll:SetPoint("TOPLEFT", infoFrame, "TOPLEFT", 12, -12)
    infoScroll:SetPoint("BOTTOMRIGHT", infoFrame, "BOTTOMRIGHT", -30, 12)
    local infoChild = CreateFrame("Frame", nil, infoScroll)
    infoChild:SetSize(600, 1)
    infoScroll:SetScrollChild(infoChild)
    infoScroll:EnableMouseWheel(true)
    infoScroll:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll() or 0
        local maxS = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(maxS, cur - delta * 40)))
    end)

    local INFO_BLOCKS = {
        { head = "Aeternum BiS-Score (0 – 10.000)" },
        { text = "Der Score misst auf einer Skala von 0 bis 10.000 (0,00 % bis 100,00 %), wie nah deine angelegte Ausrüstung an der Best-in-Slot-Vorgabe deiner Skillung liegt." },
        { text = "Phase 1 (T1) ist der aktuell freigeschaltete Raid-Content (Tiefengrabhügel, Hyjalgipfel, Onyxias Hort & aktuelle Phase-1-Items) und dient als Standard-Ansicht. Pre-Raid entspricht dem besten erreichbaren Einstiegs-Gear vor den Raids (T0/T0.5, 5er-Dungeons, Quests, Handwerk & Ruf). Ein Phase-1-(T1)-BiS-Teil zählt im Pre-Raid ebenfalls als 100 %." },
        { head = "Lineares Anteilsmodell (Item-EP / BiS-EP)" },
        { text = "Jeder Gegenstand erhält einen skillungsbezogenen Nutzwert in Effektiven Punkten (EP) aus seinen Stats (Stärke, Beweglichkeit, Zaubermacht, Trefferwert, Krit usw.). Dein Slot-Anteil ist einfach: angelegte EP ÷ BiS-EP." },
        { text = "Beispiel: Erreicht deine Hose 70 EP und die BiS-Hose 100 EP, zählt dieser Slot exakt 70 % (7.000). Die genaue Rechnung siehst du direkt im Slot-Tooltip." },
        { head = "BiS-Treffer, Effekt-Items & Schätzwerte" },
        { text = "Direkte BiS-Treffer zählen 100 % (Alternativen je nach Rang mindestens 90 % bzw. 85 %). Ist BiS #1 ein Spezial-Effekt-Item mit wenigen Basis-Stats (z. B. Wolfskopfhelm oder Meuteverprügler), wird das BiS-EP aus der stärksten hinterlegten Alternative (+5 %) bzw. einem Stufe-60-Mindestbudget gebildet." },
        { text = "Hat ein getragenes Item selbst gar keine direkten Stats (z. B. unbekanntes Proc-Trinket oder Relikt), greift ein konservativer Effekt-Schätzwert nach Item-Level und Qualität (maximal 68 %)." },
        { head = "Slot-Gewichtung, Paare & Zweihandwaffen" },
        { text = "Wichtige Slots (Waffe, Brust, Kopf, Beine) wiegen stärker als kleinere Slots (Armschienen, Hals, Umhang). Ringe und Schmuck werden paarweise automatisch in der besten Zuordnung gewertet; Zweihandwaffen werden fair gegen Einhand + Nebenhand zusammengefasst." },
        { head = "Verzauberungen & Scoreboard-Abgleich" },
        { text = "Verzauberungen fließen bewusst nicht in die Gear-Zahl ein, sondern stehen getrennt daneben (Anzahl verzauberter Slots aus der BiS-Verzauberungsliste)." },
        { text = "Im Scoreboard unter GearScore wird stets nur die aktuell höchste freigeschaltete Raid-Phase gewertet (derzeit Phase 1 (T1)). Der Abgleich erfolgt automatisch mit allen Gildenmitgliedern, die das aktuelle Aeternum-Addon nutzen." },
    }
    local infoRows = {}
    for i, blk in ipairs(INFO_BLOCKS) do
        local isHead = blk.head ~= nil
        local fs = infoChild:CreateFontString(nil, "ARTWORK", isHead and "AeternumGameFontNormal" or "AeternumGameFontHighlight")
        fs:SetJustifyH("LEFT")
        fs:SetJustifyV("TOP")
        fs:SetSpacing(3)
        fs:SetWordWrap(true)
        fs:SetText(isHead and blk.head or blk.text)
        if isHead then
            fs:SetTextColor(0.66, 0.70, 0.58)
        else
            fs:SetTextColor(0.87, 0.89, 0.83)
        end
        infoRows[i] = { fs = fs, isHead = isHead }
    end

    local function LayoutInfoOverlay()
        if not infoFrame:IsShown() then
            return
        end
        local w = math.max(300, (infoScroll:GetWidth() or 600) - 4)
        infoChild:SetWidth(w)
        local y = 0
        for _, row in ipairs(infoRows) do
            if row.isHead and y > 0 then
                y = y + 10
            end
            row.fs:ClearAllPoints()
            row.fs:SetPoint("TOPLEFT", infoChild, "TOPLEFT", 0, -y)
            row.fs:SetWidth(w)
            local h = type(row.fs.GetStringHeight) == "function" and row.fs:GetStringHeight() or 0
            if type(h) ~= "number" or h <= 0 then
                h = row.isHead and 16 or 32
            end
            y = y + h + (row.isHead and 5 or 6)
        end
        infoChild:SetHeight(math.max(1, y + 8))
    end

    infoScroll:SetScript("OnSizeChanged", function(_, width)
        if width and width > 40 then
            LayoutInfoOverlay()
        end
    end)
    infoBtn:SetScript("OnClick", function()
        if infoFrame:IsShown() then
            infoFrame:Hide()
        else
            infoFrame:Show()
            infoScroll:SetVerticalScroll(0)
            LayoutInfoOverlay()
        end
    end)
    infoBtn:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText("Wie funktioniert der BiS-Score?")
            GameTooltip:Show()
        end
    end)
    infoBtn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    scoreUI.infoBtn = infoBtn
    scoreUI.infoFrame = infoFrame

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
    phaseHost:SetSize(198, 24)
    local phases = (type(ns.BiSGearPhases) == "table" and #ns.BiSGearPhases > 0) and ns.BiSGearPhases or {
        { key = "preraid", label = "Pre-Raid" },
        { key = "p1", label = "Phase 1 (T1)" },
    }
    local px = 0
    for i, ph in ipairs(phases) do
        local bw = (ph.key == "p1") and 106 or 88
        local pb = MakeFlatButton(phaseHost, ph.label, bw)
        pb.phaseKey = ph.key
        pb:SetPoint("TOPLEFT", phaseHost, "TOPLEFT", px, 0)
        pb:SetScript("OnClick", function(self)
            if selectedPhase ~= self.phaseKey then
                selectedPhase = self.phaseKey
                ns.BiSPage.Refresh()
            end
        end)
        phaseButtons[i] = pb
        px = px + bw + 4
    end
    phaseHost:SetShown(activeTab == "gear")

    detailPanel:HookScript("OnSizeChanged", function()
        if activeTab == "consumables" then
            RefreshDetail()
        elseif activeTab == "gear" and scoreUI.card and scoreUI.card:IsShown() then
            UpdateScoreBarFill()
        end
    end)

    specHost = CreateFrame("Frame", nil, detailPanel)
    specHost:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 10, -40)
    specHost:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -10, -40)
    specHost:SetHeight(24)

    -- Kompakte BiS-Readiness-Score-Karte (nur im Gear-Tab bei eigener Klasse sichtbar)
    local card = CreateFrame("Frame", nil, detailPanel, BackdropTemplateMixin and "BackdropTemplate" or nil)
    card:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 10, -70)
    card:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -10, -70)
    card:SetHeight(74)
    if type(card.SetBackdrop) == "function" then
        card:SetBackdrop({
            bgFile = WHITE,
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        card:SetBackdropColor(0.06, 0.08, 0.07, 0.88)
        card:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end
    card:EnableMouse(true)
    card:SetScript("OnEnter", ShowScoreTooltip)
    card:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    card:Hide()

    local scoreTitle = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    scoreTitle:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -10)
    scoreTitle:SetJustifyH("LEFT")

    local enchantText = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    enchantText:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -12)
    enchantText:SetJustifyH("RIGHT")

    local barBg = CreateFrame("Frame", nil, card)
    barBg:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -34)
    barBg:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -34)
    barBg:SetHeight(9)
    local barBgTex = barBg:CreateTexture(nil, "BACKGROUND")
    barBgTex:SetTexture(WHITE)
    barBgTex:SetAllPoints(barBg)
    barBgTex:SetVertexColor(0.14, 0.17, 0.16, 0.95)
    local barFill = barBg:CreateTexture(nil, "ARTWORK")
    barFill:SetTexture(WHITE)
    barFill:SetPoint("TOPLEFT", barBg, "TOPLEFT", 0, 0)
    barFill:SetPoint("BOTTOMLEFT", barBg, "BOTTOMLEFT", 0, 0)
    barFill:SetWidth(2)
    barFill:Hide()
    barBg:SetScript("OnSizeChanged", UpdateScoreBarFill)

    local upgradesText = card:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    upgradesText:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -50)
    upgradesText:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -50)
    upgradesText:SetJustifyH("LEFT")
    upgradesText:SetWordWrap(false)

    scoreUI.card = card
    scoreUI.title = scoreTitle
    scoreUI.enchantText = enchantText
    scoreUI.barBg = barBg
    scoreUI.barFill = barFill
    scoreUI.upgradesText = upgradesText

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
    scoreUI.detailLine = line

    emptyText = detailPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    emptyText:SetPoint("TOP", detailPanel, "TOP", 0, -140)
    emptyText:Hide()

    -- Kompakter Melde-Button (sendet strukturiert über Support -> Gildenleitung / WoW-Bridge)
    local REPORT_TYPES = {
        { key = "better",  label = "Besseres Item" },
        { key = "error",   label = "Fehler / Quelle" },
        { key = "forever", label = "Nicht auf Forever" },
    }
    local function CleanInline(text)
        return (tostring(text or ""):gsub("[|~%c]", " "):match("^%s*(.-)%s*$") or "")
    end
    local function ResolveItemName(id)
        if not id then
            return nil
        end
        if C_Item and type(C_Item.GetItemNameByID) == "function" then
            local ok, n = pcall(C_Item.GetItemNameByID, id)
            if ok and type(n) == "string" and n ~= "" then
                return n
            end
        end
        if type(GetItemInfo) == "function" then
            local ok, n = pcall(GetItemInfo, id)
            if ok and type(n) == "string" and n ~= "" then
                return n
            end
        end
        return nil
    end
    local function ResolveSpellName(id)
        if not id then
            return nil
        end
        if C_Spell and type(C_Spell.GetSpellName) == "function" then
            local ok, n = pcall(C_Spell.GetSpellName, id)
            if ok and type(n) == "string" and n ~= "" then
                return n
            end
        end
        if type(GetSpellInfo) == "function" then
            local ok, n = pcall(GetSpellInfo, id)
            if ok and type(n) == "string" and n ~= "" then
                return n
            end
        end
        return nil
    end
    local function FormatProposalInput(raw, area)
        local s = tostring(raw or ""):match("^%s*(.-)%s*$") or ""
        if s == "" then
            return ""
        end
        local itemId, itemName = s:match("|Hitem:(%d+):[^|]*|h%[(.-)%]|h")
        if itemId then
            return CleanInline(string.format("#%s %s", itemId, itemName))
        end
        local spellId, spellName = s:match("|Hspell:(%d+)[^|]*|h%[(.-)%]|h")
        if spellId then
            return CleanInline(string.format("#%s %s", spellId, spellName))
        end
        local numStr = s:match("^#?(%d+)$")
        if numStr then
            local id = tonumber(numStr)
            local name = (area == "enchants") and ResolveSpellName(id) or ResolveItemName(id)
            if not name and area == "enchants" then
                name = ResolveItemName(id)
            end
            if name and name ~= "" then
                return CleanInline(string.format("#%d (%s)", id, name))
            end
            return "#" .. numStr
        end
        return CleanInline(s)
    end
    local function GetEquippedInfo(slotToken)
        if not slotToken or type(GetInventorySlotInfo) ~= "function" or type(GetInventoryItemID) ~= "function" then
            return nil, nil
        end
        local okS, slotId = pcall(GetInventorySlotInfo, slotToken)
        if not okS or not slotId then
            return nil, nil
        end
        local okI, itemId = pcall(GetInventoryItemID, "player", slotId)
        if not okI or not itemId then
            return nil, nil
        end
        return itemId, ResolveItemName(itemId)
    end
    local function BuildReportContext()
        local def = selectedSlot
        local classTok = selectedClass or ""
        local specKey = selectedSpec or ""
        local ctx = {
            area = activeTab,
            classToken = classTok,
            classLabel = ClassLabel(classTok),
            specKey = specKey,
            specLabel = SPEC_LABEL[specKey] or specKey,
            phase = (activeTab == "gear") and selectedPhase or nil,
            phaseLabel = (selectedPhase == "p1") and "Phase 1 (T1)" or "Pre-Raid",
            slotKey = nil,
            slotLabel = "Verbrauchsgüter",
            slotToken = nil,
            currentText = "-",
        }
        if activeTab == "gear" and def then
            ctx.slotKey = def.gearKey or def.token
            ctx.slotLabel = def.label
            ctx.slotToken = def.token
            local gChoices = GetGearChoices(def)
            if type(gChoices) == "table" and #gChoices > 0 then
                local ids = {}
                for i = 1, math.min(6, #gChoices) do
                    ids[#ids + 1] = "#" .. tostring(gChoices[i].id)
                end
                ctx.currentText = table.concat(ids, ", ")
            end
        elseif activeTab == "enchants" and def then
            ctx.slotKey = def.key or def.token
            ctx.slotLabel = def.label
            ctx.slotToken = def.token
            local eChoices = GetChoices(def.key)
            if type(eChoices) == "table" and #eChoices > 0 then
                local ids = {}
                for i = 1, math.min(6, #eChoices) do
                    ids[#ids + 1] = "#" .. tostring(eChoices[i])
                end
                ctx.currentText = table.concat(ids, ", ")
            end
        elseif activeTab == "consumables" then
            local data = GetConsumables()
            if type(data) == "table" then
                local parts = {}
                for _, group in ipairs(CONS_GROUPS) do
                    local list = data[group.key]
                    if type(list) == "table" and #list > 0 then
                        local ids = {}
                        for i = 1, math.min(4, #list) do
                            ids[#ids + 1] = "#" .. tostring(list[i])
                        end
                        parts[#parts + 1] = group.label .. ": " .. table.concat(ids, ",")
                    end
                end
                if #parts > 0 then
                    ctx.currentText = table.concat(parts, "; ")
                end
            end
        end
        return ctx
    end
    local function EnsureReportDialog()
        if reportUI.dlg then
            return reportUI.dlg
        end
        local f = CreateFrame("Frame", "AeternumBiSReportDialog", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        f:SetSize(446, 366)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 50)
        f:SetFrameStrata("DIALOG")
        f:SetFrameLevel(35)
        f:SetClampedToScreen(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", function(self) self:StartMoving() end)
        f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
        if type(f.SetBackdrop) == "function" then
            f:SetBackdrop({
                bgFile = WHITE,
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true, tileSize = 16, edgeSize = 16,
                insets = { left = 4, right = 4, top = 4, bottom = 4 },
            })
            f:SetBackdropColor(0.08, 0.10, 0.09, 0.98)
            f:SetBackdropBorderColor(0.49, 0.54, 0.47, 1)
        end

        local head = CreateFrame("Frame", nil, f)
        head:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -8)
        head:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -8)
        head:SetHeight(32)
        local hbg = head:CreateTexture(nil, "BACKGROUND")
        hbg:SetTexture(WHITE); hbg:SetVertexColor(0.11, 0.13, 0.13, 1); hbg:SetAllPoints(head)
        local hline = head:CreateTexture(nil, "BORDER")
        hline:SetTexture(WHITE); hline:SetVertexColor(0.72, 0.77, 0.63, 0.55); hline:SetHeight(ns:PixelSize(hline))
        hline:SetPoint("BOTTOMLEFT"); hline:SetPoint("BOTTOMRIGHT")
        local hlogo = head:CreateTexture(nil, "ARTWORK")
        hlogo:SetSize(24, 24); hlogo:SetPoint("LEFT", head, "LEFT", 8, 0)
        hlogo:SetTexture("Interface\\AddOns\\Aeternum\\Media\\Logo.tga")
        local hname = head:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        hname:SetPoint("LEFT", hlogo, "RIGHT", 8, 0); hname:SetText("Aeternum")
        ns:SetScaledFont(hname, 16, "OUTLINE"); hname:SetTextColor(0.93, 0.94, 0.89)
        local hguild = head:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        hguild:SetPoint("BOTTOMLEFT", hname, "BOTTOMRIGHT", 5, 1)
        hguild:SetText("– " .. (ns.GUILD_NAME or "")); hguild:SetTextColor(0.66, 0.70, 0.58)
        head:EnableMouse(true); head:RegisterForDrag("LeftButton")
        head:SetScript("OnDragStart", function() f:StartMoving() end)
        head:SetScript("OnDragStop", function() f:StopMovingOrSizing() end)

        local titleFs = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        titleFs:SetPoint("TOP", f, "TOP", 0, -48)
        titleFs:SetText("BiS-Fehler / Item melden")
        ns.UI:SetActiveColor(titleFs)

        reportUI.ctxText = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        reportUI.ctxText:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -74)
        reportUI.ctxText:SetPoint("TOPRIGHT", f, "TOPRIGHT", -20, -74)
        reportUI.ctxText:SetJustifyH("LEFT")
        reportUI.ctxText:SetWordWrap(false)
        reportUI.ctxText:SetTextColor(0.90, 0.92, 0.86)

        reportUI.curText = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        reportUI.curText:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -92)
        reportUI.curText:SetPoint("TOPRIGHT", f, "TOPRIGHT", -20, -92)
        reportUI.curText:SetJustifyH("LEFT")
        reportUI.curText:SetWordWrap(false)
        reportUI.curText:SetTextColor(0.66, 0.70, 0.58)

        local typeLbl = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        typeLbl:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -116)
        typeLbl:SetText("Meldeart")
        typeLbl:SetTextColor(0.72, 0.77, 0.63)

        reportUI.typeBtns = {}
        reportUI.selectedType = "better"
        local tx = 20
        for _, rt in ipairs(REPORT_TYPES) do
            local tb = ns.UI.CreateButton(f, rt.label, 132, 24)
            tb.label:SetFontObject("AeternumGameFontNormalSmall")
            tb:SetPoint("TOPLEFT", f, "TOPLEFT", tx, -132)
            tb.typeKey = rt.key
            tb.typeLabel = rt.label
            tb:SetScript("OnClick", function(self)
                reportUI.selectedType = self.typeKey
                for _, other in ipairs(reportUI.typeBtns) do
                    other:SetLook(other.typeKey == reportUI.selectedType and "active" or "plain")
                end
            end)
            reportUI.typeBtns[#reportUI.typeBtns + 1] = tb
            tx = tx + 137
        end

        local propLbl = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        propLbl:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -166)
        propLbl:SetText("Vorschlag (Name, ID oder Shift-Klick auf Item)")
        propLbl:SetTextColor(0.72, 0.77, 0.63)

        reportUI.itemBox = CreateFrame("EditBox", "AeternumBiSReportItemBox", f, "InputBoxTemplate")
        reportUI.itemBox:SetAutoFocus(false)
        reportUI.itemBox:SetSize(306, 22)
        reportUI.itemBox:SetMaxLetters(120)
        reportUI.itemBox:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -184)
        reportUI.itemBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

        reportUI.eqBtn = ns.UI.CreateButton(f, "Angelegt", 88, 22)
        reportUI.eqBtn:SetLook("plain")
        reportUI.eqBtn.label:SetFontObject("AeternumGameFontNormalSmall")
        reportUI.eqBtn:SetPoint("LEFT", reportUI.itemBox, "RIGHT", 8, 0)
        reportUI.eqBtn:SetScript("OnClick", function()
            local ctx = reportUI.ctx
            if not ctx or ctx.area ~= "gear" then
                return
            end
            local eqId, eqName = GetEquippedInfo(ctx.slotToken)
            if eqId then
                reportUI.itemBox:SetText(eqName and string.format("#%d %s", eqId, eqName) or ("#" .. tostring(eqId)))
                reportUI.err:SetText("")
            end
        end)

        local noteLbl = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        noteLbl:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -216)
        noteLbl:SetText("Kommentar / Quelle (z. B. Boss, Quest, Begründung)")
        noteLbl:SetTextColor(0.72, 0.77, 0.63)

        local noteWrap = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
        noteWrap:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -234)
        noteWrap:SetSize(406, 68)
        if type(noteWrap.SetBackdrop) == "function" then
            noteWrap:SetBackdrop({
                bgFile = WHITE,
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true, tileSize = 16, edgeSize = 12,
                insets = { left = 3, right = 3, top = 3, bottom = 3 },
            })
            noteWrap:SetBackdropColor(0.05, 0.06, 0.06, 1)
            noteWrap:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
        end
        local noteSf = CreateFrame("ScrollFrame", "AeternumBiSReportNoteScroll", noteWrap, "UIPanelScrollFrameTemplate")
        noteSf:SetPoint("TOPLEFT", noteWrap, "TOPLEFT", 6, -5)
        noteSf:SetPoint("BOTTOMRIGHT", noteWrap, "BOTTOMRIGHT", -24, 5)
        reportUI.noteBox = CreateFrame("EditBox", nil, noteSf)
        reportUI.noteBox:SetMultiLine(true)
        reportUI.noteBox:SetAutoFocus(false)
        reportUI.noteBox:SetFontObject(ChatFontNormal or AeternumGameFontHighlight)
        reportUI.noteBox:SetWidth(370)
        reportUI.noteBox:SetHeight(56)
        reportUI.noteBox:SetMaxLetters(260)
        noteSf:SetScrollChild(reportUI.noteBox)
        noteSf:EnableMouse(true)
        noteSf:SetScript("OnMouseDown", function() reportUI.noteBox:SetFocus() end)
        reportUI.noteBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

        reportUI.err = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        reportUI.err:SetPoint("BOTTOM", f, "BOTTOM", 0, 48)
        reportUI.err:SetTextColor(0.90, 0.45, 0.40)

        local clearErr = function()
            if reportUI.err then
                reportUI.err:SetText("")
            end
        end
        reportUI.itemBox:SetScript("OnTextChanged", clearErr)
        reportUI.noteBox:HookScript("OnTextChanged", clearErr)

        local sendBtn = ns.UI.CreateButton(f, "Absenden", 130, 26)
        sendBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -8, 14)
        sendBtn:SetScript("OnClick", function()
            local ctx = reportUI.ctx
            if not ctx or not ns.Feedback or type(ns.Feedback.Send) ~= "function" then
                reportUI.err:SetText("Support-Modul nicht verfügbar.")
                return
            end
            local proposal = FormatProposalInput(reportUI.itemBox:GetText(), ctx.area)
            local note = CleanInline(reportUI.noteBox:GetText())
            if proposal == "" and note == "" then
                reportUI.err:SetText("Bitte ein Item oder einen Kommentar eingeben.")
                return
            end
            local typeLabel = "Besseres Item"
            for _, rt in ipairs(REPORT_TYPES) do
                if rt.key == reportUI.selectedType then
                    typeLabel = rt.label
                    break
                end
            end
            local title
            if ctx.area == "gear" then
                title = string.format("[BiS] %s %s - %s (%s)", ctx.classLabel, ctx.specLabel, ctx.slotLabel, ctx.phase == "p1" and "P1" or "Pre")
            elseif ctx.area == "enchants" then
                title = string.format("[BiS-VZ] %s %s - %s", ctx.classLabel, ctx.specLabel, ctx.slotLabel)
            else
                title = string.format("[BiS-Cons] %s %s", ctx.classLabel, ctx.specLabel)
            end
            local body = table.concat({
                "Typ: " .. typeLabel,
                "Bereich: " .. ctx.area,
                "Klasse: " .. ctx.classToken,
                "Spec: " .. ctx.specKey,
                "Phase: " .. (ctx.phase or "-"),
                "Slot: " .. (ctx.slotKey or "-"),
                "Vorschlag: " .. (proposal ~= "" and proposal or "-"),
                "Aktuell: " .. (ctx.currentText ~= "" and ctx.currentText or "-"),
                "Hinweis: " .. (note ~= "" and note or "-"),
            }, "\n")
            local ok, err = ns.Feedback.Send(title, body, "G")
            if ok then
                f:Hide()
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff00ccffAeternum:|r BiS-Meldung wurde an die BiS-Pflege (Gildenleitung) gesendet.")
                end
            else
                reportUI.err:SetText(err or "Meldung konnte nicht gesendet werden.")
            end
        end)

        local cancelBtn = ns.UI.CreateButton(f, "Abbrechen", 130, 26)
        cancelBtn:SetLook("plain")
        cancelBtn:SetPoint("BOTTOMLEFT", f, "BOTTOM", 8, 14)
        cancelBtn:SetScript("OnClick", function() f:Hide() end)

        f:SetScript("OnHide", function()
            reportUI.itemBox:ClearFocus()
            reportUI.noteBox:ClearFocus()
        end)
        if type(UISpecialFrames) == "table" then
            table.insert(UISpecialFrames, "AeternumBiSReportDialog")
        end
        if not reportUI.linkHooked and type(hooksecurefunc) == "function" then
            reportUI.linkHooked = true
            pcall(hooksecurefunc, "ChatEdit_InsertLink", function(link)
                if reportUI.dlg and reportUI.dlg:IsShown() and reportUI.itemBox and reportUI.itemBox:HasFocus() and type(link) == "string" then
                    reportUI.itemBox:SetText(FormatProposalInput(link, reportUI.ctx and reportUI.ctx.area or "gear"))
                    reportUI.err:SetText("")
                end
            end)
        end
        reportUI.dlg = f
        return f
    end
    local function OpenReportDialog()
        if not selectedClass or not selectedSpec then
            return
        end
        if activeTab ~= "consumables" and not selectedSlot then
            return
        end
        local f = EnsureReportDialog()
        local ctx = BuildReportContext()
        reportUI.ctx = ctx
        local phasePart = ctx.phase and (" · " .. ctx.phaseLabel) or ""
        reportUI.ctxText:SetText(string.format("%s – %s · %s%s", ctx.classLabel, ctx.specLabel, ctx.slotLabel, phasePart))
        reportUI.curText:SetText("Aktuell: " .. ctx.currentText)
        reportUI.selectedType = "better"
        for _, tb in ipairs(reportUI.typeBtns) do
            tb:SetLook(tb.typeKey == reportUI.selectedType and "active" or "plain")
        end
        reportUI.itemBox:SetText("")
        reportUI.noteBox:SetText("")
        reportUI.err:SetText("")
        local isGear = (ctx.area == "gear")
        local eqId = isGear and GetEquippedInfo(ctx.slotToken) or nil
        reportUI.eqBtn:SetShown(isGear)
        reportUI.itemBox:SetWidth(isGear and 306 or 400)
        if isGear then
            reportUI.eqBtn:SetAlpha(eqId and 1 or 0.45)
            reportUI.eqBtn:EnableMouse(eqId ~= nil)
            reportUI.eqBtn:SetEnabled(eqId ~= nil)
        end
        f:Show()
        f:Raise()
    end

    local reportBtn = ns.UI.CreateButton(detailPanel, "Fehler / Item melden", 152, 24)
    reportBtn:SetLook("plain")
    reportBtn.label:SetFontObject("AeternumGameFontNormalSmall")
    reportBtn:SetPoint("BOTTOMRIGHT", detailPanel, "BOTTOMRIGHT", -10, 8)
    reportBtn:SetFrameLevel(detailPanel:GetFrameLevel() + 5)
    reportBtn:SetScript("OnClick", OpenReportDialog)
    reportBtn:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("BiS-Fehler oder Item vorschlagen", 1, 0.82, 0.30)
            GameTooltip:AddLine("Sendet eine strukturierte Meldung inkl. Klasse, Spec, Slot und Item-ID an die Gildenleitung / WoW-Bridge.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end
    end)
    reportBtn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    reportBtn:Hide()
    reportUI.btn = reportBtn

    if not scoreUI.registered and ns.BiSScore and type(ns.BiSScore.RegisterOnChange) == "function" then
        scoreUI.registered = true
        ns.BiSScore:RegisterOnChange(function()
            if rootFrame and rootFrame:IsShown() then
                ns.BiSPage.Refresh()
            end
        end)
    end

    Relayout()
    ns.BiSPage.Refresh()
end

local function OnShow()
    if scoreUI.infoFrame then
        scoreUI.infoFrame:Hide()
    end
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
