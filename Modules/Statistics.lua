local _, ns = ...

-- Statistik: Auswertungen auf Basis der vorhandenen Gilden-, Berufs-, Addon- und Skillungsdaten.

local K = {
    WHITE = "Interface\\Buttons\\WHITE8x8",
    MAX_LEVEL = 60,
    ROW_H = 20,
    LABEL_PAD = 10,
    MENU_W = 184,
    MENU_BTN_H = 44,
    FILTER_BAR_H = 34,
    SECTION_GAP = 22,
    MAX_VIEW_W = 680,
    MAX_SECTIONS = 3,
    DEFAULT_BAR = { 0.66, 0.70, 0.58 },
    GOLD = { 1.00, 0.82, 0.30 },
    GREEN = { 0.45, 0.88, 0.52 },
    BLUE = { 0.38, 0.72, 1.00 },
    RED = { 0.92, 0.48, 0.42 },
    ORANGE = { 0.92, 0.56, 0.35 },
    MUTED = { 0.55, 0.58, 0.52 },
    UNKNOWN = { 0.62, 0.72, 0.78 },
}

K.VIEWS = {
    { id = "guild",       text = "Gilde",           icon = "Interface\\AddOns\\Aeternum\\Media\\Emblem.tga", bg = { 0.19, 0.22, 0.21 } },
    { id = "levels",      text = "Stufen",          icon = "Interface\\Icons\\ability_druid_manatree" },
    { id = "classes",     text = "Klassen",         icon = "Interface\\Icons\\INV_Misc_GroupLooking" },
    { id = "professions", text = "Berufe",          icon = "Interface\\Icons\\Trade_BlackSmithing" },
    { id = "ranks",       text = "Ränge",           icon = "Interface\\Icons\\INV_Jewelry_Talisman_01" },
    { id = "roles",       text = "Rollen",          icon = "Interface\\Icons\\INV_Sword_04" },
    { id = "discord",     text = "Discord / Addon", icon = "Interface\\Icons\\INV_Misc_Note_01" },
}

K.LEVEL_BANDS = {
    { 1, 9, "Stufe 1–9" },
    { 10, 19, "Stufe 10–19" },
    { 20, 29, "Stufe 20–29" },
    { 30, 39, "Stufe 30–39" },
    { 40, 49, "Stufe 40–49" },
    { 50, 59, "Stufe 50–59" },
    { K.MAX_LEVEL, K.MAX_LEVEL, "Stufe " .. K.MAX_LEVEL },
}

K.SKILL_BANDS = {
    { 300, 999, "300 (Meister)",  K.GOLD },
    { 225, 299, "225–299 (Fachmann)", K.GREEN },
    { 150, 224, "150–224 (Experte)",  K.BLUE },
    { 1,   149, "1–149",          K.DEFAULT_BAR },
}

K.ARMOR_GROUPS = {
    { key = "PLATE",   label = "Platte",          classes = { WARRIOR = true, PALADIN = true }, color = { 0.78, 0.65, 0.50 } },
    { key = "MAIL",    label = "Schwere Rüstung", classes = { HUNTER = true, SHAMAN = true },   color = { 0.55, 0.78, 0.55 } },
    { key = "LEATHER", label = "Leder",           classes = { ROGUE = true, DRUID = true },     color = { 0.95, 0.76, 0.35 } },
    { key = "CLOTH",   label = "Stoff",           classes = { MAGE = true, PRIEST = true, WARLOCK = true }, color = { 0.52, 0.78, 0.96 } },
}

K.PROF_CRAFT = {
    alchemy = true, blacksmithing = true, enchanting = true,
    engineering = true, leatherworking = true, tailoring = true,
}

K.PROF_GATHER = {
    herbalism = true, mining = true, skinning = true,
}

K.PROF_RECIPE = {
    alchemy = true, blacksmithing = true, enchanting = true,
    engineering = true, leatherworking = true, tailoring = true,
    cooking = true,
}

K.PURE_DD_CLASSES = {
    MAGE = true, WARLOCK = true, HUNTER = true, ROGUE = true,
}

K.CLASS_LABEL_DE = {
    WARRIOR = "Krieger",
    PALADIN = "Paladin",
    HUNTER  = "Jäger",
    ROGUE   = "Schurke",
    PRIEST  = "Priester",
    SHAMAN  = "Schamane",
    MAGE    = "Magier",
    WARLOCK = "Hexenmeister",
    DRUID   = "Druide",
}

K.SPEC_ROLE = {
    WARRIOR = { protection = "T", arms = "D", fury = "D" },
    PALADIN = { holy = "H", protection = "T", retribution = "D" },
    HUNTER  = { beastmastery = "D", marksmanship = "D", survival = "D" },
    ROGUE   = { assassination = "D", combat = "D", subtlety = "D" },
    PRIEST  = { discipline = "H", holy = "H", shadow = "D" },
    SHAMAN  = { elemental = "D", enhancement = "D", restoration = "H" },
    MAGE    = { arcane = "D", fire = "D", frost = "D" },
    WARLOCK = { affliction = "D", demonology = "D", destruction = "D" },
    DRUID   = { balance = "D", feral = "FERAL", restoration = "H" },
}

K.ROLE_LABEL = { T = "Tank", H = "Heiler", D = "DD" }
K.ROLE_FROM_WORD = { Tank = "T", Heiler = "H", DD = "D" }

local S = {
    activeView = 1,
    menuButtons = {},
    rootFrame = nil,
    filterBar = nil,
    filterBars = {},
    filterRefreshers = {},
    summaryText = nil,
    scrollFrame = nil,
    content = nil,
    sections = {},
    measureFs = nil,
    lastKey = nil,
    filters = nil,
}

local function DefaultFilters()
    return {
        levels      = { class = nil, scope = "all", onlineOnly = false },
        classes     = { level = "all", group = "all", onlineOnly = false },
        professions = { skill = "all", cat = "all", lvl60Only = false },
        ranks       = { scope = "mains", lvl60Only = false },
        roles       = { level = "all", group = "all", role = nil },
        discord     = { group = "all", scope = "mains" },
    }
end

S.filters = DefaultFilters()

-- ---------------------------------------------------------------------------
-- Allgemeine Hilfsfunktionen

local function Pct(n, total)
    if not total or total <= 0 then
        return 0
    end
    return math.floor((n * 100 / total) + 0.5)
end

local function FormatDecimalDE(val)
    return (string.format("%.1f", val or 0):gsub("%.", ","))
end

local function ClassLabel(token)
    if type(token) == "string" then
        if K.CLASS_LABEL_DE[token] then
            return K.CLASS_LABEL_DE[token]
        end
        if type(LOCALIZED_CLASS_NAMES_MALE) == "table" and type(LOCALIZED_CLASS_NAMES_MALE[token]) == "string" then
            return LOCALIZED_CLASS_NAMES_MALE[token]
        end
    end
    return tostring(token or "?")
end

local function SpecLabel(specKey)
    if ns.BiSScore and type(ns.BiSScore.GetSpecLabel) == "function" then
        local lbl = ns.BiSScore:GetSpecLabel(specKey)
        if type(lbl) == "string" and lbl ~= "" then
            return lbl
        end
    end
    return tostring(specKey or "")
end

local function OwnName()
    if ns and type(ns.GetOwnName) == "function" then
        return ns:StripRealm(ns:GetOwnName() or "")
    end
    return ""
end

local function IsCharRaidKader(name, roster)
    if type(ns.IsRaidKader) == "function" then
        return ns:IsRaidKader(name)
    end
    local rank = roster and roster.rank and roster.rank[name]
    local idx = roster and roster.rankIndex and roster.rankIndex[name]
    return idx == 0 or rank == "Gildenmeister" or rank == "Offizier" or rank == "Raid-Lead"
        or rank == "Gildenbanker" or rank == "Raid-Kader"
end

local function BuildMemberLookups()
    local memberItems = (type(ns.GetMemberItems) == "function" and ns:GetMemberItems()) or {}
    local mainSet = {}
    local charDiscord = {}
    for _, item in ipairs(memberItems) do
        if type(item.main) == "string" and item.main ~= "" then
            mainSet[item.main] = true
            if type(item.discord) == "string" and item.discord ~= "" then
                charDiscord[item.main] = item.discord
            end
        end
        for _, tw in ipairs(item.twinkList or {}) do
            if type(tw) == "table" and type(tw.name) == "string" and tw.name ~= "" then
                if type(item.discord) == "string" and item.discord ~= "" then
                    charDiscord[tw.name] = item.discord
                end
            end
        end
    end
    return memberItems, mainSet, charDiscord
end

local function ParseVersion(text)
    if ns.VersionCheck and type(ns.VersionCheck.ParseVersion) == "function" then
        return ns.VersionCheck.ParseVersion(text)
    end
    if type(text) ~= "string" then
        return nil
    end
    local body = text:match("^[vV]?(%d+[%.%d]*)$")
    if not body or body:find("%.%.") or body:sub(-1) == "." then
        return nil
    end
    local parts = {}
    for number in body:gmatch("%d+") do
        parts[#parts + 1] = tonumber(number)
    end
    if #parts == 0 or #parts > 5 then
        return nil
    end
    return parts
end

local function CompareVersion(a, b)
    if ns.VersionCheck and type(ns.VersionCheck.Compare) == "function" then
        return ns.VersionCheck.Compare(a, b)
    end
    for i = 1, math.max(#a, #b) do
        local x, y = a[i] or 0, b[i] or 0
        if x ~= y then
            return x < y and -1 or 1
        end
    end
    return 0
end

local function IsSemVer(parts)
    return type(parts) == "table" and type(parts[1]) == "number" and parts[1] < 2000
end

local function FirstNoteRole(guildRoleText)
    if type(guildRoleText) ~= "string" or guildRoleText == "" then
        return nil
    end
    local first = guildRoleText:match("^[^/]+")
    return first and K.ROLE_FROM_WORD[first] or nil
end

local function ResolveCharRoleAndSpec(name, roster, guildRoles, bisScores, ownName, ownSpec)
    local classToken = roster.class and roster.class[name] or nil
    local rec = bisScores and bisScores[name] or nil
    local specKey = (type(rec) == "table" and type(rec.spec) == "string" and rec.spec ~= "") and rec.spec or nil
    if name == ownName and type(ownSpec) == "string" and ownSpec ~= "" then
        specKey = ownSpec
    end

    local roleKey = nil
    if specKey and classToken and K.SPEC_ROLE[classToken] then
        local mapped = K.SPEC_ROLE[classToken][specKey]
        if mapped == "FERAL" then
            if name == ownName and type(ns.GetOwnRole) == "function" then
                local ownR = ns:GetOwnRole()
                roleKey = (ownR == "T") and "T" or "D"
            else
                roleKey = (FirstNoteRole(guildRoles[name]) == "T") and "T" or "D"
            end
        elseif mapped then
            roleKey = mapped
        end
    end

    if not roleKey then
        if classToken and K.PURE_DD_CLASSES[classToken] then
            roleKey = "D"
        else
            roleKey = FirstNoteRole(guildRoles[name])
        end
    end

    return roleKey, specKey, classToken
end

-- ---------------------------------------------------------------------------
-- UI-Bausteine (Filterleiste & wiederverwendbare Diagramm-Sektionen)

local function CreateSection(parent)
    local sec = { rows = {} }
    sec.frame = CreateFrame("Frame", nil, parent)
    sec.title = sec.frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    sec.title:SetPoint("TOPLEFT", sec.frame, "TOPLEFT", 0, 0)
    sec.title:SetTextColor(0.93, 0.94, 0.89)
    sec.subtitle = sec.frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    sec.subtitle:SetPoint("TOPRIGHT", sec.frame, "TOPRIGHT", 0, -4)
    sec.subtitle:SetJustifyH("RIGHT")
    sec.subtitle:SetTextColor(0.64, 0.68, 0.58)
    sec.line = sec.frame:CreateTexture(nil, "ARTWORK")
    sec.line:SetTexture(K.WHITE)
    sec.line:SetVertexColor(0.66, 0.70, 0.58, 0.55)
    sec.line:SetHeight(ns:PixelSize(sec.line))
    sec.line:SetPoint("TOPLEFT", sec.frame, "TOPLEFT", 0, -24)
    sec.line:SetPoint("TOPRIGHT", sec.frame, "TOPRIGHT", 0, -24)
    return sec
end

local function GetSectionRow(sec, index)
    local row = sec.rows[index]
    if row then
        return row
    end
    row = {}
    row.label = sec.frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.label:SetJustifyH("LEFT")
    row.label:SetWordWrap(false)
    row.bar = sec.frame:CreateTexture(nil, "ARTWORK")
    row.bar:SetTexture(K.WHITE)
    row.value = sec.frame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.value:SetJustifyH("RIGHT")
    row.value:SetWordWrap(false)
    sec.rows[index] = row
    return row
end

local function MeasureLabelWidth(labels)
    S.measureFs = S.measureFs or S.rootFrame:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    S.measureFs:Hide()
    local widest = 68
    for _, text in ipairs(labels) do
        S.measureFs:SetText(tostring(text or ""))
        local w = S.measureFs:GetStringWidth() or 0
        if w > widest then
            widest = w
        end
    end
    return math.ceil(widest) + K.LABEL_PAD
end

local function RenderSection(sec, title, subtitle, rows, colW, topY, defaultValueW)
    sec.title:SetText(title or "")
    sec.subtitle:SetText(subtitle or "")
    sec.subtitle:SetShown(subtitle ~= nil and subtitle ~= "")

    local displayRows = rows
    if not displayRows or #displayRows == 0 then
        displayRows = {
            {
                label = "Keine Daten für diesen Filter.",
                valueText = "",
                fraction = nil,
                r = 0.60, g = 0.64, b = 0.56,
                fullWidth = true,
            },
        }
    end

    local labels = {}
    for i, item in ipairs(displayRows) do
        labels[i] = item.label
    end
    local labelW = MeasureLabelWidth(labels)

    for i, item in ipairs(displayRows) do
        local row = GetSectionRow(sec, i)
        local y = -32 - (i - 1) * K.ROW_H
        local hasBar = item.fraction ~= nil
        local valueSpace = item.valueW or defaultValueW or 64
        local maxLabel = item.fullWidth and colW
            or (hasBar and math.max(50, colW - valueSpace - 24) or math.max(50, colW - valueSpace - 8))
        local useLabelW = item.fullWidth and colW or math.min(labelW, maxLabel)
        if not hasBar and not item.fullWidth and (defaultValueW == nil) then
            valueSpace = math.max(40, colW - useLabelW - 8)
        end

        row.label:ClearAllPoints()
        row.label:SetPoint("TOPLEFT", sec.frame, "TOPLEFT", 0, y - 3)
        row.label:SetWidth(useLabelW)
        row.label:SetText(item.label or "")
        row.label:SetTextColor(item.labelR or item.r or 0.87, item.labelG or item.g or 0.89, item.labelB or item.b or 0.83)
        row.label:Show()

        if item.fullWidth then
            row.value:Hide()
            row.bar:Hide()
        else
            row.value:ClearAllPoints()
            row.value:SetPoint("TOPRIGHT", sec.frame, "TOPRIGHT", 0, y - 3)
            row.value:SetWidth(valueSpace)
            row.value:SetText(item.valueText or "")
            row.value:SetTextColor(0.87, 0.89, 0.83)
            row.value:Show()

            if hasBar then
                local maxW = math.max(10, colW - useLabelW - valueSpace - 14)
                local frac = math.min(1, math.max(0, tonumber(item.fraction) or 0))
                local barW = frac > 0 and math.max(2, math.floor(maxW * frac)) or 0
                if barW > 0 then
                    row.bar:ClearAllPoints()
                    row.bar:SetPoint("TOPLEFT", sec.frame, "TOPLEFT", useLabelW + 6, y - 5)
                    row.bar:SetHeight(10)
                    row.bar:SetWidth(barW)
                    row.bar:SetVertexColor(item.r or K.DEFAULT_BAR[1], item.g or K.DEFAULT_BAR[2], item.b or K.DEFAULT_BAR[3], 0.86)
                    row.bar:Show()
                else
                    row.bar:Hide()
                end
            else
                row.bar:Hide()
            end
        end
    end

    for i = #displayRows + 1, #sec.rows do
        local row = sec.rows[i]
        row.label:Hide()
        row.value:Hide()
        row.bar:Hide()
    end

    local height = 32 + #displayRows * K.ROW_H
    sec.frame:ClearAllPoints()
    sec.frame:SetPoint("TOPLEFT", S.content, "TOPLEFT", 8, -topY)
    sec.frame:SetSize(colW, height)
    sec.frame:Show()
    return topY + height
end

local function CreateSegmentGroup(parent, items, getVal, onSelect)
    local frame = CreateFrame("Frame", nil, parent)
    local buttons = {}
    local Refresh
    local x = 0
    local gap = 3
    for i, item in ipairs(items) do
        local b = ns.UI.CreateButton(frame, item.label, item.w, 22)
        b:SetPoint("LEFT", frame, "LEFT", x, 0)
        b.label:SetFontObject("AeternumGameFontNormalSmall")
        b:SetScript("OnClick", function()
            if getVal() ~= item.key then
                onSelect(item.key)
            end
            if Refresh then
                Refresh()
            end
        end)
        buttons[i] = { btn = b, key = item.key }
        x = x + item.w + gap
    end
    local totalW = math.max(1, x - gap)
    frame:SetSize(totalW, 22)

    Refresh = function()
        local cur = getVal()
        for _, entry in ipairs(buttons) do
            entry.btn:SetLook(entry.key == cur and "active" or "plain")
        end
    end
    Refresh()
    return { frame = frame, Refresh = Refresh, width = totalW }
end

local function CreateCheck(parent, name, labelText, getVal, onToggle)
    local cb = CreateFrame("CheckButton", name, parent, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb:SetChecked(getVal() and true or false)
    local fs = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    fs:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    fs:SetTextColor(0.84, 0.87, 0.80)
    fs:SetText(labelText)
    cb:SetScript("OnClick", function(self)
        onToggle(self:GetChecked() and true or false)
    end)
    local w = 22 + 4 + math.ceil(fs:GetStringWidth() or 56)
    return {
        check = cb,
        label = fs,
        width = w,
        Refresh = function()
            cb:SetChecked(getVal() and true or false)
        end,
    }
end

local function ColumnWidth()
    local width = (S.scrollFrame and S.scrollFrame:GetWidth()) or (S.rootFrame and S.rootFrame:GetWidth()) or 0
    return math.max(200, math.min(K.MAX_VIEW_W, math.floor(width - 16)))
end

-- ---------------------------------------------------------------------------
-- Datenaufbereitung je Sub-Tab

local function BuildGuildSections(roster, memberItems, colW)
    local total, online, maxLevel = 0, 0, 0
    local kaderCount, kader60 = 0, 0
    local levelSum, levelCount = 0, 0
    for _, name in ipairs(roster.names) do
        total = total + 1
        if roster.online[name] then
            online = online + 1
        end
        local level = tonumber(roster.level[name])
        if level and level > 0 then
            levelSum = levelSum + level
            levelCount = levelCount + 1
            if level >= K.MAX_LEVEL then
                maxLevel = maxLevel + 1
            end
        end
        if IsCharRaidKader(name, roster) then
            kaderCount = kaderCount + 1
            if level and level >= K.MAX_LEVEL then
                kader60 = kader60 + 1
            end
        end
    end

    local addonUsers = 0
    if type(AeternumDB) == "table" and type(AeternumDB.addonUsers) == "table" then
        for name in pairs(AeternumDB.addonUsers) do
            if ns:IsGuildMember(name) then
                addonUsers = addonUsers + 1
            end
        end
    end

    local entries = (ns.Professions and ns.Professions:GetEntries()) or {}
    local crafterNames = {}
    for _, group in pairs(entries) do
        for _, e in ipairs(group) do
            if type(e) == "table" and type(e.name) == "string" then
                crafterNames[e.name] = true
            end
        end
    end
    local crafters = 0
    for _ in pairs(crafterNames) do
        crafters = crafters + 1
    end

    local memberCount = #memberItems
    local avgLevel = levelCount > 0 and FormatDecimalDE(levelSum / levelCount) or "-"
    local rows = {
        { label = "Mitglieder",  valueText = memberCount > 0 and tostring(memberCount) or "-" },
        { label = "Charaktere",  valueText = tostring(total) },
        { label = "Online",      valueText = string.format("%d (%d%%)", online, Pct(online, total)) },
        { label = "Stufe " .. K.MAX_LEVEL, valueText = string.format("%d (%d%%)", maxLevel, Pct(maxLevel, total)) },
        { label = "Raid-Kader",  valueText = string.format("%d (%d auf 60)", kaderCount, kader60) },
        { label = "Ø Stufe",     valueText = avgLevel },
        { label = "Mit Addon",   valueText = string.format("%d (%d%%)", addonUsers, Pct(addonUsers, total)) },
        { label = "Handwerker",  valueText = tostring(crafters) },
    }
    return "", {
        { title = "Gilde", rows = rows, valueW = math.max(120, math.floor(colW * 0.45)) },
    }
end

local function BuildLevelSections(roster, mainSet)
    local f = S.filters.levels
    local bandCount, maxBand = {}, 0
    local total = 0
    local near60, near60Total, maxNear60 = {}, 0, 0
    local classSum, classCnt = {}, {}

    for _, name in ipairs(roster.names) do
        local passScope = (f.scope ~= "mains") or mainSet[name]
        local passOnline = (not f.onlineOnly) or roster.online[name]
        local tok = roster.class[name]
        local passClass = (not f.class) or (tok == f.class)
        local level = tonumber(roster.level[name])
        if passScope and passOnline and passClass and level then
            total = total + 1
            for i, band in ipairs(K.LEVEL_BANDS) do
                if level >= band[1] and level <= band[2] then
                    bandCount[i] = (bandCount[i] or 0) + 1
                    if bandCount[i] > maxBand then
                        maxBand = bandCount[i]
                    end
                    break
                end
            end
            if not f.class and type(tok) == "string" then
                classSum[tok] = (classSum[tok] or 0) + level
                classCnt[tok] = (classCnt[tok] or 0) + 1
                if level >= 50 and level <= 59 then
                    near60[tok] = (near60[tok] or 0) + 1
                    near60Total = near60Total + 1
                    if near60[tok] > maxNear60 then
                        maxNear60 = near60[tok]
                    end
                end
            end
        end
    end

    local bandRows = {}
    local cr, cg, cb
    if f.class then
        cr, cg, cb = ns:GetClassColor(f.class, nil, K.DEFAULT_BAR[1], K.DEFAULT_BAR[2], K.DEFAULT_BAR[3])
    end
    for i, band in ipairs(K.LEVEL_BANDS) do
        local n = bandCount[i] or 0
        local r, g, b = cr, cg, cb
        if not f.class then
            if band[1] == K.MAX_LEVEL then
                r, g, b = K.GOLD[1], K.GOLD[2], K.GOLD[3]
            elseif band[1] == 50 then
                r, g, b = 0.55, 0.85, 0.58
            else
                r, g, b = K.DEFAULT_BAR[1], K.DEFAULT_BAR[2], K.DEFAULT_BAR[3]
            end
        end
        bandRows[i] = {
            label = band[3],
            valueText = string.format("%d (%d%%)", n, Pct(n, total)),
            fraction = maxBand > 0 and n / maxBand or 0,
            r = r, g = g, b = b,
        }
    end

    local sections = {
        {
            title = f.class and ("Stufenverteilung – " .. ClassLabel(f.class, roster)) or "Stufenverteilung",
            subtitle = total > 0 and string.format("%d Charaktere", total) or nil,
            rows = bandRows,
            valueW = 78,
        },
    }

    if not f.class then
        local nearTokens = {}
        for tok in pairs(near60) do
            nearTokens[#nearTokens + 1] = tok
        end
        table.sort(nearTokens, function(a, b)
            if near60[a] ~= near60[b] then
                return near60[a] > near60[b]
            end
            return ClassLabel(a, roster) < ClassLabel(b, roster)
        end)
        local nearRows = {}
        for _, tok in ipairs(nearTokens) do
            local n = near60[tok]
            local r, g, b = ns:GetClassColor(tok, nil, 0.87, 0.89, 0.83)
            nearRows[#nearRows + 1] = {
                label = ClassLabel(tok, roster),
                valueText = string.format("%d (%d%%)", n, Pct(n, near60Total)),
                fraction = maxNear60 > 0 and n / maxNear60 or 0,
                r = r, g = g, b = b,
            }
        end
        sections[#sections + 1] = {
            title = "Endgame-Nachwuchs (Stufe 50–59)",
            subtitle = string.format("%d Charaktere", near60Total),
            rows = nearRows,
            valueW = 78,
        }

        local avgList = {}
        for tok, sum in pairs(classSum) do
            local cnt = classCnt[tok] or 0
            if cnt > 0 then
                avgList[#avgList + 1] = { token = tok, avg = sum / cnt, cnt = cnt }
            end
        end
        table.sort(avgList, function(a, b)
            if math.abs(a.avg - b.avg) > 0.001 then
                return a.avg > b.avg
            end
            return ClassLabel(a.token, roster) < ClassLabel(b.token, roster)
        end)
        local avgRows = {}
        for _, item in ipairs(avgList) do
            local r, g, b = ns:GetClassColor(item.token, nil, 0.87, 0.89, 0.83)
            avgRows[#avgRows + 1] = {
                label = ClassLabel(item.token, roster),
                valueText = string.format("Ø %s (%d)", FormatDecimalDE(item.avg), item.cnt),
                fraction = item.avg / K.MAX_LEVEL,
                r = r, g = g, b = b,
            }
        end
        sections[#sections + 1] = {
            title = "Durchschnittsstufe nach Klasse",
            rows = avgRows,
            valueW = 96,
        }
    end

    local summary = string.format("Basis: %d %s", total, f.scope == "mains" and "Mains" or "Chars")
    return summary, sections
end

local function BuildClassSections(roster, mainSet)
    local f = S.filters.classes
    local classCount, classOnline = {}, {}
    local baseTotal, base60 = {}, {}
    local total, maxClass = 0, 0
    local armorCount = {}

    for _, name in ipairs(roster.names) do
        local passGroup = (f.group == "all")
            or (f.group == "kader" and IsCharRaidKader(name, roster))
            or (f.group == "mains" and mainSet[name])
        local passOnline = (not f.onlineOnly) or roster.online[name]
        if passGroup and passOnline then
            local tok = roster.class[name]
            local level = tonumber(roster.level[name]) or 0
            if type(tok) == "string" then
                baseTotal[tok] = (baseTotal[tok] or 0) + 1
                if level >= K.MAX_LEVEL then
                    base60[tok] = (base60[tok] or 0) + 1
                end
            end

            local passLevel = (f.level == "all")
                or (f.level == "60" and level >= K.MAX_LEVEL)
                or (f.level == "50+" and level >= 50)
            if passLevel and type(tok) == "string" then
                total = total + 1
                classCount[tok] = (classCount[tok] or 0) + 1
                if classCount[tok] > maxClass then
                    maxClass = classCount[tok]
                end
                if roster.online[name] then
                    classOnline[tok] = (classOnline[tok] or 0) + 1
                end
                for _, ag in ipairs(K.ARMOR_GROUPS) do
                    if ag.classes[tok] then
                        armorCount[ag.key] = (armorCount[ag.key] or 0) + 1
                        break
                    end
                end
            end
        end
    end

    local tokens = {}
    for tok in pairs(classCount) do
        tokens[#tokens + 1] = tok
    end
    table.sort(tokens, function(a, b)
        if classCount[a] ~= classCount[b] then
            return classCount[a] > classCount[b]
        end
        return ClassLabel(a, roster) < ClassLabel(b, roster)
    end)

    local classRows = {}
    for _, tok in ipairs(tokens) do
        local n = classCount[tok]
        local r, g, b = ns:GetClassColor(tok, nil, 0.87, 0.89, 0.83)
        classRows[#classRows + 1] = {
            label = ClassLabel(tok, roster),
            valueText = string.format("%d (%d) · %d%%", n, classOnline[tok] or 0, Pct(n, total)),
            fraction = maxClass > 0 and n / maxClass or 0,
            r = r, g = g, b = b,
        }
    end

    local armorList, maxArmor = {}, 0
    for _, ag in ipairs(K.ARMOR_GROUPS) do
        local n = armorCount[ag.key] or 0
        if n > maxArmor then
            maxArmor = n
        end
        armorList[#armorList + 1] = { def = ag, count = n }
    end
    table.sort(armorList, function(a, b)
        if a.count ~= b.count then
            return a.count > b.count
        end
        return a.def.label < b.def.label
    end)
    local armorRows = {}
    for _, item in ipairs(armorList) do
        local c = item.def.color
        armorRows[#armorRows + 1] = {
            label = item.def.label,
            valueText = string.format("%d (%d%%)", item.count, Pct(item.count, total)),
            fraction = maxArmor > 0 and item.count / maxArmor or 0,
            r = c[1], g = c[2], b = c[3],
        }
    end

    local sections = {
        {
            title = "Klassenverteilung (Online)",
            subtitle = total > 0 and string.format("%d Charaktere", total) or nil,
            rows = classRows,
            valueW = 104,
        },
        {
            title = "Rüstungstypen",
            rows = armorRows,
            valueW = 78,
        },
    }

    if f.level == "all" then
        local ratioList = {}
        for tok, tot in pairs(baseTotal) do
            local n60 = base60[tok] or 0
            ratioList[#ratioList + 1] = { token = tok, n60 = n60, tot = tot, frac = tot > 0 and n60 / tot or 0 }
        end
        table.sort(ratioList, function(a, b)
            if math.abs(a.frac - b.frac) > 0.0001 then
                return a.frac > b.frac
            end
            if a.n60 ~= b.n60 then
                return a.n60 > b.n60
            end
            return ClassLabel(a.token, roster) < ClassLabel(b.token, roster)
        end)
        local ratioRows = {}
        for _, item in ipairs(ratioList) do
            local r, g, b = ns:GetClassColor(item.token, nil, 0.87, 0.89, 0.83)
            ratioRows[#ratioRows + 1] = {
                label = ClassLabel(item.token, roster),
                valueText = string.format("%d / %d (%d%%)", item.n60, item.tot, Pct(item.n60, item.tot)),
                fraction = item.frac,
                r = r, g = g, b = b,
            }
        end
        sections[#sections + 1] = {
            title = "Anteil Stufe 60 je Klasse",
            rows = ratioRows,
            valueW = 104,
        }
    end

    local summary = string.format("Basis: %d %s", total, f.group == "mains" and "Mains" or "Chars")
    return summary, sections
end

local function BuildProfessionSections(roster)
    local f = S.filters.professions
    local entries = (ns.Professions and ns.Professions:GetEntries()) or {}
    local meta = ns.ProfessionMeta or {}
    local maxSkill = ns.MAX_PROFESSION_SKILL or 300

    local profItems = {}
    local maxCount = 0
    local bandCounts = { 0, 0, 0, 0 }
    local totalEntries = 0
    local linkItems = {}
    local maxLinks = 0
    local uniqueChars = {}

    for profKey, group in pairs(entries) do
        local passCat = (f.cat == "all")
            or (f.cat == "craft" and K.PROF_CRAFT[profKey])
            or (f.cat == "gather" and K.PROF_GATHER[profKey])
            or (f.cat == "primary" and profKey ~= "cooking")
        if passCat then
            local seen = {}
            local baseCount, shownCount, atMax, linkCount = 0, 0, 0, 0
            for _, e in ipairs(group) do
                if type(e) == "table" and type(e.name) == "string" and not seen[e.name] then
                    seen[e.name] = true
                    local lvl = tonumber(roster.level[e.name]) or 0
                    if (not f.lvl60Only) or lvl >= K.MAX_LEVEL then
                        local skill = tonumber(e.skill) or 0
                        baseCount = baseCount + 1
                        totalEntries = totalEntries + 1
                        for bi, band in ipairs(K.SKILL_BANDS) do
                            if skill >= band[1] and skill <= band[2] then
                                bandCounts[bi] = bandCounts[bi] + 1
                                break
                            end
                        end
                        if skill >= maxSkill then
                            atMax = atMax + 1
                        end
                        local passSkill = (f.skill == "all")
                            or (f.skill == "300" and skill >= maxSkill)
                            or (f.skill == "225" and skill >= 225)
                        if passSkill then
                            shownCount = shownCount + 1
                            uniqueChars[e.name] = true
                            if e.hasLink == true then
                                linkCount = linkCount + 1
                            end
                        end
                    end
                end
            end
            if shownCount > 0 then
                local m = meta[profKey]
                local label = m and m.label or tostring(profKey)
                profItems[#profItems + 1] = {
                    key = profKey,
                    label = label,
                    baseCount = baseCount,
                    count = shownCount,
                    atMax = atMax,
                }
                if shownCount > maxCount then
                    maxCount = shownCount
                end
                if K.PROF_RECIPE[profKey] then
                    linkItems[#linkItems + 1] = {
                        label = label,
                        linkCount = linkCount,
                        total = shownCount,
                    }
                    if linkCount > maxLinks then
                        maxLinks = linkCount
                    end
                end
            end
        end
    end

    table.sort(profItems, function(a, b)
        if a.count ~= b.count then
            return a.count > b.count
        end
        return ns:LowerUTF8(a.label) < ns:LowerUTF8(b.label)
    end)

    local profRows = {}
    for _, item in ipairs(profItems) do
        local valText
        local r, g, b
        if f.skill == "all" then
            valText = string.format("%d (%d)", item.count, item.atMax)
        elseif f.skill == "300" then
            valText = string.format("%d (%d%%)", item.count, Pct(item.count, item.baseCount))
            r, g, b = K.GOLD[1], K.GOLD[2], K.GOLD[3]
        else
            valText = string.format("%d (%d%%)", item.count, Pct(item.count, item.baseCount))
            r, g, b = K.GREEN[1], K.GREEN[2], K.GREEN[3]
        end
        profRows[#profRows + 1] = {
            label = item.label,
            valueText = valText,
            fraction = maxCount > 0 and item.count / maxCount or 0,
            r = r, g = g, b = b,
        }
    end

    local sec1Title = string.format("Handwerker je Beruf (Max %d)", maxSkill)
    if f.skill == "300" then
        sec1Title = string.format("Handwerker mit Max-Skill (%d)", maxSkill)
    elseif f.skill == "225" then
        sec1Title = "Handwerker ab Skill 225"
    end

    local maxBand = 0
    for _, n in ipairs(bandCounts) do
        if n > maxBand then
            maxBand = n
        end
    end
    local bandRows = {}
    for i, band in ipairs(K.SKILL_BANDS) do
        local n = bandCounts[i]
        local c = band[4]
        bandRows[i] = {
            label = band[3],
            valueText = string.format("%d (%d%%)", n, Pct(n, totalEntries)),
            fraction = maxBand > 0 and n / maxBand or 0,
            r = c[1], g = c[2], b = c[3],
        }
    end

    local sections = {
        { title = sec1Title, rows = profRows, valueW = 78 },
        {
            title = "Skill-Stufen-Verteilung",
            subtitle = "Alle erfassten Berufseinträge im gewählten Bereich",
            rows = bandRows,
            valueW = 78,
        },
    }

    if f.cat ~= "gather" then
        table.sort(linkItems, function(a, b)
            if a.linkCount ~= b.linkCount then
                return a.linkCount > b.linkCount
            end
            if a.total ~= b.total then
                return a.total > b.total
            end
            return ns:LowerUTF8(a.label) < ns:LowerUTF8(b.label)
        end)
        local linkRows = {}
        for _, item in ipairs(linkItems) do
            linkRows[#linkRows + 1] = {
                label = item.label,
                valueText = string.format("%d / %d", item.linkCount, item.total),
                fraction = maxLinks > 0 and item.linkCount / maxLinks or 0,
                r = K.BLUE[1], g = K.BLUE[2], b = K.BLUE[3],
            }
        end
        sections[#sections + 1] = {
            title = "Geteilte Rezepte (Live-Links)",
            rows = linkRows,
            valueW = 78,
        }
    end

    local uniqueCount = 0
    for _ in pairs(uniqueChars) do
        uniqueCount = uniqueCount + 1
    end
    return string.format("Basis: %d Handwerker", uniqueCount), sections
end

local function BuildRankSections(roster, memberItems)
    local f = S.filters.ranks
    local rankCount, rankIdx, rankKader = {}, {}, {}
    local total, maxRank = 0, 0

    if f.scope == "mains" then
        for _, item in ipairs(memberItems) do
            local level = tonumber(item.level) or 0
            if ((not f.lvl60Only) or level >= K.MAX_LEVEL) and type(item.rank) == "string" and item.rank ~= "" then
                total = total + 1
                rankCount[item.rank] = (rankCount[item.rank] or 0) + 1
                if rankCount[item.rank] > maxRank then
                    maxRank = rankCount[item.rank]
                end
                if type(item.rankIndex) == "number" then
                    rankIdx[item.rank] = item.rankIndex
                end
                if IsCharRaidKader(item.main, roster) then
                    rankKader[item.rank] = true
                end
            end
        end
    else
        for _, name in ipairs(roster.names) do
            local level = tonumber(roster.level[name]) or 0
            local rank = roster.rank[name]
            if ((not f.lvl60Only) or level >= K.MAX_LEVEL) and type(rank) == "string" and rank ~= "" then
                total = total + 1
                rankCount[rank] = (rankCount[rank] or 0) + 1
                if rankCount[rank] > maxRank then
                    maxRank = rankCount[rank]
                end
                if type(roster.rankIndex[name]) == "number" then
                    rankIdx[rank] = roster.rankIndex[name]
                end
                if IsCharRaidKader(name, roster) then
                    rankKader[rank] = true
                end
            end
        end
    end

    local ranks = {}
    for name in pairs(rankCount) do
        ranks[#ranks + 1] = name
    end
    table.sort(ranks, function(a, b)
        local ia, ib = rankIdx[a] or 999, rankIdx[b] or 999
        if ia ~= ib then
            return ia < ib
        end
        return a < b
    end)

    local rows = {}
    for _, name in ipairs(ranks) do
        local n = rankCount[name]
        local isKader = rankKader[name] == true
        rows[#rows + 1] = {
            label = name,
            valueText = string.format("%d (%d%%)", n, Pct(n, total)),
            fraction = maxRank > 0 and n / maxRank or 0,
            r = isKader and 0.90 or K.DEFAULT_BAR[1],
            g = isKader and 0.80 or K.DEFAULT_BAR[2],
            b = isKader and 0.45 or K.DEFAULT_BAR[3],
        }
    end

    local summary = string.format("Basis: %d %s", total, f.scope == "mains" and "Mains" or "Chars")
    return summary, {
        { title = "Ränge", subtitle = "Gold = umfasst Raid-Kader", rows = rows, valueW = 78 },
    }
end

local function BuildRoleSections(roster, mainSet)
    local f = S.filters.roles
    local guildRoles = (type(ns.GetGuildRoles) == "function" and ns:GetGuildRoles()) or {}
    local bisScores = (ns.BiSScore and type(ns.BiSScore.GetAllScores) == "function" and ns.BiSScore:GetAllScores()) or {}
    local ownName = OwnName()
    local ownSpec = nil
    if ns.BiSScore and type(ns.BiSScore.GetPreferredPlayerSpec) == "function" then
        ownSpec = ns.BiSScore:GetPreferredPlayerSpec()
    end

    local roleCounts = { T = 0, H = 0, D = 0, NONE = 0 }
    local total = 0
    local specTotal = 0
    local specGroups = {}

    for _, name in ipairs(roster.names) do
        local level = tonumber(roster.level[name]) or 0
        local passLevel = (f.level == "all") or (level >= K.MAX_LEVEL)
        local passGroup = (f.group == "all")
            or (f.group == "kader" and IsCharRaidKader(name, roster))
            or (f.group == "mains" and mainSet[name])
        if passLevel and passGroup then
            total = total + 1
            local roleKey, specKey, classToken = ResolveCharRoleAndSpec(name, roster, guildRoles, bisScores, ownName, ownSpec)
            if roleKey and roleCounts[roleKey] ~= nil then
                roleCounts[roleKey] = roleCounts[roleKey] + 1
            else
                roleCounts.NONE = roleCounts.NONE + 1
            end

            if specKey and classToken then
                specTotal = specTotal + 1
                if (not f.role) or (roleKey == f.role) then
                    local label = ClassLabel(classToken, roster) .. " – " .. SpecLabel(specKey)
                    local groupKey = classToken .. ":" .. specKey
                    if classToken == "DRUID" and specKey == "feral" and (roleKey == "T" or roleKey == "D") then
                        label = label .. " (" .. K.ROLE_LABEL[roleKey] .. ")"
                        groupKey = groupKey .. ":" .. roleKey
                    end
                    local g = specGroups[groupKey]
                    if not g then
                        g = { label = label, class = classToken, count = 0 }
                        specGroups[groupKey] = g
                    end
                    g.count = g.count + 1
                end
            end
        end
    end

    local roleRows = {
        { label = "Tank",         valueText = string.format("%d (%d%%)", roleCounts.T, Pct(roleCounts.T, total)),       fraction = total > 0 and roleCounts.T / total or 0,       r = K.BLUE[1],  g = K.BLUE[2],  b = K.BLUE[3] },
        { label = "Heiler",       valueText = string.format("%d (%d%%)", roleCounts.H, Pct(roleCounts.H, total)),       fraction = total > 0 and roleCounts.H / total or 0,       r = K.GREEN[1], g = K.GREEN[2], b = K.GREEN[3] },
        { label = "DD",           valueText = string.format("%d (%d%%)", roleCounts.D, Pct(roleCounts.D, total)),       fraction = total > 0 and roleCounts.D / total or 0,       r = K.RED[1],   g = K.RED[2],   b = K.RED[3] },
        { label = "Keine Angabe", valueText = string.format("%d (%d%%)", roleCounts.NONE, Pct(roleCounts.NONE, total)), fraction = total > 0 and roleCounts.NONE / total or 0,    r = K.MUTED[1], g = K.MUTED[2], b = K.MUTED[3] },
    }

    local specList, specShownTotal, maxSpec = {}, 0, 0
    for _, g in pairs(specGroups) do
        specList[#specList + 1] = g
        specShownTotal = specShownTotal + g.count
        if g.count > maxSpec then
            maxSpec = g.count
        end
    end
    table.sort(specList, function(a, b)
        if a.count ~= b.count then
            return a.count > b.count
        end
        return a.label < b.label
    end)

    local specRows = {}
    for _, g in ipairs(specList) do
        local r, gr, b = ns:GetClassColor(g.class, nil, 0.87, 0.89, 0.83)
        specRows[#specRows + 1] = {
            label = g.label,
            valueText = string.format("%d (%d%%)", g.count, Pct(g.count, specShownTotal)),
            fraction = maxSpec > 0 and g.count / maxSpec or 0,
            r = r, g = gr, b = b,
        }
    end

    local roleSuffix = f.role and (" · Filter: " .. K.ROLE_LABEL[f.role]) or ""
    local summary = string.format("Basis: %d %s", total, f.group == "mains" and "Mains" or "Chars")
    return summary, {
        { title = "Aktive Hauptrolle", rows = roleRows, valueW = 78 },
        {
            title = "Skillungen (Addon-Daten)",
            subtitle = string.format("Erfasst: %d / %d Charaktere%s", specTotal, total, roleSuffix),
            rows = specRows,
            valueW = 78,
        },
    }
end

local function GetCharAddonStatus(name, addonVersions, addonUsers, ownName, ownParsed)
    if name == ownName then
        if ownParsed then
            return true, ownParsed, false
        end
        -- Lokaler Entwicklungsstand ohne Tag gilt als aktuell
        return true, nil, true
    end
    local rec = addonVersions and addonVersions[name] or nil
    if type(rec) == "table" and type(rec.v) == "string" and rec.v ~= "" then
        return true, ParseVersion(rec.v), false
    end
    if addonUsers and addonUsers[name] then
        return true, nil, false
    end
    if ns.Professions and type(ns.Professions.GetAddonLastSeen) == "function" and ns.Professions:GetAddonLastSeen(name) then
        return true, nil, false
    end
    return false, nil, false
end

local function BuildDiscordAddonSections(roster, memberItems, charDiscord)
    local f = S.filters.discord
    local addonVersions = type(AeternumDB) == "table" and AeternumDB.addonVersions or nil
    local addonUsers = type(AeternumDB) == "table" and AeternumDB.addonUsers or nil
    local ownName = OwnName()
    local ownParsed = ParseVersion(ns:GetVersion())

    -- Aktuellste bekannte SemVer-Version als Referenz bestimmen
    local curVer = IsSemVer(ownParsed) and ownParsed or nil
    if type(addonVersions) == "table" then
        for name, rec in pairs(addonVersions) do
            if type(rec) == "table" and type(rec.v) == "string" and ns:IsGuildMember(name) then
                local p = ParseVersion(rec.v)
                if IsSemVer(p) and (not curVer or CompareVersion(p, curVer) > 0) then
                    curVer = p
                end
            end
        end
    end

    local total = 0
    local withDiscord = 0
    local bucketCurrent, bucketMajor, bucketOld, bucketUnknown, bucketNone = 0, 0, 0, 0, 0

    local function ClassifyVersion(hasAddon, parsed, isDevOwn)
        if not hasAddon then
            bucketNone = bucketNone + 1
            return
        end
        if isDevOwn then
            bucketCurrent = bucketCurrent + 1
            bucketMajor = bucketMajor + 1
            return
        end
        if not parsed or not curVer then
            bucketUnknown = bucketUnknown + 1
            return
        end
        if IsSemVer(parsed) then
            local sameMajorMinor = (parsed[1] == curVer[1]) and ((parsed[2] or 0) == (curVer[2] or 0))
            if CompareVersion(parsed, curVer) >= 0 then
                bucketCurrent = bucketCurrent + 1
                if sameMajorMinor then
                    bucketMajor = bucketMajor + 1
                end
            elseif sameMajorMinor then
                bucketMajor = bucketMajor + 1
            else
                bucketOld = bucketOld + 1
            end
        else
            -- CalVer-Datenrelease gilt als alte Version
            bucketOld = bucketOld + 1
        end
    end

    if f.scope == "mains" then
        for _, item in ipairs(memberItems) do
            local isKader = IsCharRaidKader(item.main, roster)
            if not isKader then
                for _, tw in ipairs(item.twinkList or {}) do
                    if type(tw) == "table" and tw.name and IsCharRaidKader(tw.name, roster) then
                        isKader = true
                        break
                    end
                end
            end
            if (f.group ~= "kader") or isKader then
                total = total + 1
                if type(item.discord) == "string" and item.discord ~= "" then
                    withDiscord = withDiscord + 1
                end
                local hasAddon, bestParsed, devOwn = GetCharAddonStatus(item.main, addonVersions, addonUsers, ownName, ownParsed)
                for _, tw in ipairs(item.twinkList or {}) do
                    if type(tw) == "table" and tw.name then
                        local twHas, twParsed, twDev = GetCharAddonStatus(tw.name, addonVersions, addonUsers, ownName, ownParsed)
                        if twHas then
                            hasAddon = true
                            if twDev then
                                devOwn = true
                            elseif IsSemVer(twParsed) then
                                if not IsSemVer(bestParsed) or CompareVersion(twParsed, bestParsed) > 0 then
                                    bestParsed = twParsed
                                end
                            elseif twParsed and not bestParsed then
                                bestParsed = twParsed
                            end
                        end
                    end
                end
                ClassifyVersion(hasAddon, bestParsed, devOwn)
            end
        end
    else
        for _, name in ipairs(roster.names) do
            if (f.group ~= "kader") or IsCharRaidKader(name, roster) then
                total = total + 1
                if type(charDiscord[name]) == "string" and charDiscord[name] ~= "" then
                    withDiscord = withDiscord + 1
                end
                local hasAddon, parsed, devOwn = GetCharAddonStatus(name, addonVersions, addonUsers, ownName, ownParsed)
                ClassifyVersion(hasAddon, parsed, devOwn)
            end
        end
    end

    local withoutDiscord = total - withDiscord
    local discordRows = {
        { label = "Eingetragen",       valueText = string.format("%d (%d%%)", withDiscord, Pct(withDiscord, total)),       fraction = total > 0 and withDiscord / total or 0,       r = K.GREEN[1],       g = K.GREEN[2],       b = K.GREEN[3] },
        { label = "Nicht eingetragen", valueText = string.format("%d (%d%%)", withoutDiscord, Pct(withoutDiscord, total)), fraction = total > 0 and withoutDiscord / total or 0,    r = K.DEFAULT_BAR[1], g = K.DEFAULT_BAR[2], b = K.DEFAULT_BAR[3] },
    }

    local addonRows = {}
    if curVer then
        local curStr = string.format("%d.%d.%d", curVer[1], curVer[2] or 0, curVer[3] or 0)
        local mmStr = string.format("%d.%d.x", curVer[1], curVer[2] or 0)
        local oldLabel = (curVer[2] or 0) > 0
            and string.format("Alte Versionen (bis %d.%d.x)", curVer[1], (curVer[2] or 0) - 1)
            or string.format("Alte Versionen (< %d.0)", curVer[1])
        addonRows[#addonRows + 1] = {
            label = string.format("Aktuelle Version (%s)", curStr),
            valueText = string.format("%d (%d%%)", bucketCurrent, Pct(bucketCurrent, total)),
            fraction = total > 0 and bucketCurrent / total or 0,
            r = K.GREEN[1], g = K.GREEN[2], b = K.GREEN[3],
        }
        addonRows[#addonRows + 1] = {
            label = string.format("Derzeitige Hauptversion (%s)", mmStr),
            valueText = string.format("%d (%d%%)", bucketMajor, Pct(bucketMajor, total)),
            fraction = total > 0 and bucketMajor / total or 0,
            r = K.GOLD[1], g = K.GOLD[2], b = K.GOLD[3],
        }
        addonRows[#addonRows + 1] = {
            label = oldLabel,
            valueText = string.format("%d (%d%%)", bucketOld, Pct(bucketOld, total)),
            fraction = total > 0 and bucketOld / total or 0,
            r = K.ORANGE[1], g = K.ORANGE[2], b = K.ORANGE[3],
        }
        if bucketUnknown > 0 then
            addonRows[#addonRows + 1] = {
                label = "Addon aktiv (Version unbekannt)",
                valueText = string.format("%d (%d%%)", bucketUnknown, Pct(bucketUnknown, total)),
                fraction = total > 0 and bucketUnknown / total or 0,
                r = K.UNKNOWN[1], g = K.UNKNOWN[2], b = K.UNKNOWN[3],
            }
        end
    else
        addonRows[#addonRows + 1] = {
            label = "Addon aktiv",
            valueText = string.format("%d (%d%%)", total - bucketNone, Pct(total - bucketNone, total)),
            fraction = total > 0 and (total - bucketNone) / total or 0,
            r = K.GREEN[1], g = K.GREEN[2], b = K.GREEN[3],
        }
    end
    addonRows[#addonRows + 1] = {
        label = "Ohne Addon",
        valueText = string.format("%d (%d%%)", bucketNone, Pct(bucketNone, total)),
        fraction = total > 0 and bucketNone / total or 0,
        r = K.MUTED[1], g = K.MUTED[2], b = K.MUTED[3],
    }

    local summary = string.format("Basis: %d %s", total, f.scope == "mains" and "Mains" or "Chars")
    return summary, {
        { title = "Discord-Zuordnung", rows = discordRows, valueW = 78 },
        {
            title = "Aeternum-Addon & Versionen",
            subtitle = curVer and string.format("Referenz: v%d.%d.%d", curVer[1], curVer[2] or 0, curVer[3] or 0) or nil,
            rows = addonRows,
            valueW = 78,
        },
    }
end

-- ---------------------------------------------------------------------------
-- Haupt-Refresh & Menü

local function RefreshFilterBar(viewId)
    local showBar = (viewId ~= "guild")
    S.filterBar:SetShown(showBar)
    for id, bar in pairs(S.filterBars) do
        bar:SetShown(showBar and id == viewId)
    end
    S.scrollFrame:ClearAllPoints()
    S.scrollFrame:SetPoint("TOPLEFT", S.rootFrame, "TOPLEFT", K.MENU_W + 14, showBar and -(K.FILTER_BAR_H + 6) or 0)
    S.scrollFrame:SetPoint("BOTTOMRIGHT", S.rootFrame, "BOTTOMRIGHT", -26, 0)
end

local function Refresh(force)
    if not S.rootFrame or not S.rootFrame:IsVisible() then
        return
    end
    local viewDef = K.VIEWS[S.activeView]
    local viewId = viewDef and viewDef.id or "guild"
    RefreshFilterBar(viewId)

    local roster = ns:GetRoster()
    local bisRev = (ns.BiSScore and type(ns.BiSScore.GetAllScores) == "function") and "1" or "0"
    local key = table.concat({
        viewId,
        ns.rosterVersion or 0,
        ns.syncVersion or 0,
        ns.clubVersion or 0,
        bisRev,
        math.floor((S.scrollFrame and S.scrollFrame:GetWidth()) or S.rootFrame:GetWidth() or 0),
    }, ":")
    if not force and key == S.lastKey then
        return
    end
    S.lastKey = key

    local colW = ColumnWidth()
    local memberItems, mainSet, charDiscord = BuildMemberLookups()

    local summary, sections
    if viewId == "guild" then
        summary, sections = BuildGuildSections(roster, memberItems, colW)
    elseif viewId == "levels" then
        summary, sections = BuildLevelSections(roster, mainSet)
    elseif viewId == "classes" then
        summary, sections = BuildClassSections(roster, mainSet)
    elseif viewId == "professions" then
        summary, sections = BuildProfessionSections(roster)
    elseif viewId == "ranks" then
        summary, sections = BuildRankSections(roster, memberItems)
    elseif viewId == "roles" then
        summary, sections = BuildRoleSections(roster, mainSet)
    elseif viewId == "discord" then
        summary, sections = BuildDiscordAddonSections(roster, memberItems, charDiscord)
    end

    if S.summaryText then
        S.summaryText:SetText(summary or "")
        S.summaryText:SetShown(viewId ~= "guild" and summary ~= "")
    end

    local y = 4
    local used = 0
    for _, secDef in ipairs(sections or {}) do
        used = used + 1
        local sec = S.sections[used]
        if sec then
            if used > 1 then
                y = y + K.SECTION_GAP
            end
            y = RenderSection(sec, secDef.title, secDef.subtitle, secDef.rows, colW, y, secDef.valueW)
        end
    end
    for i = used + 1, #S.sections do
        S.sections[i].frame:Hide()
    end
    S.content:SetWidth(math.max(1, colW + 12))
    S.content:SetHeight(math.max(1, y + 16))

    if ns.UI and type(ns.UI.SetHeaderStats) == "function" then
        local total = #roster.names
        local online = 0
        for _, name in ipairs(roster.names) do
            if roster.online[name] then
                online = online + 1
            end
        end
        ns.UI:SetHeaderStats("statistics", string.format("Charaktere: %d (%d online)", total, online))
    end
end

local function RefreshMenu()
    for i, b in ipairs(S.menuButtons) do
        local active = i == S.activeView
        b:SetLook(active and "active" or "plain")
        b.label:SetTextColor(active and 1 or 0.80, active and 0.82 or 0.82, active and 0.30 or 0.74)
        b.icon:SetAlpha(active and 1 or 0.75)
        if b.emb then
            b.emb:SetAlpha(active and 1 or 0.75)
            b.embGlow:SetAlpha(active and 0.3 or 0.22)
        end
    end
end

local function SelectView(index)
    if index == S.activeView then
        return
    end
    S.activeView = index
    RefreshMenu()
    if S.scrollFrame then
        S.scrollFrame:SetVerticalScroll(0)
    end
    Refresh(true)
end

-- ---------------------------------------------------------------------------
-- Aufbau der Filterleisten

local function RefreshAllFilters()
    for _, fn in pairs(S.filterRefreshers) do
        fn()
    end
end

local function BuildFilterBars(parent)
    local bar = CreateFrame("Frame", nil, parent)
    bar:SetPoint("TOPLEFT", parent, "TOPLEFT", K.MENU_W + 14, 0)
    bar:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -6, 0)
    bar:SetHeight(K.FILTER_BAR_H)
    local bg = bar:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(K.WHITE)
    bg:SetVertexColor(0.08, 0.10, 0.09, 0.82)
    bg:SetAllPoints(bar)
    local sep = bar:CreateTexture(nil, "BORDER")
    sep:SetTexture(K.WHITE)
    sep:SetVertexColor(0.29, 0.33, 0.31, 0.85)
    sep:SetHeight(ns:PixelSize(sep))
    sep:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)
    sep:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    S.filterBar = bar

    S.summaryText = bar:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    S.summaryText:SetPoint("RIGHT", bar, "RIGHT", -8, 0)
    S.summaryText:SetJustifyH("RIGHT")
    S.summaryText:SetTextColor(0.66, 0.70, 0.58)

    local function NewSubBar(id)
        local sub = CreateFrame("Frame", nil, bar)
        sub:SetPoint("TOPLEFT", bar, "TOPLEFT", 6, 0)
        sub:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -120, 0)
        sub:Hide()
        S.filterBars[id] = sub
        return sub
    end

    local function OnChange()
        RefreshAllFilters()
        if S.scrollFrame then
            S.scrollFrame:SetVerticalScroll(0)
        end
        Refresh(true)
    end

    -- Stufen
    do
        local sub = NewSubBar("levels")
        local classDrop = ns.UI:CreateClassDropdown(sub, 128, S.filters.levels.class, function(key)
            S.filters.levels.class = key
            OnChange()
        end)
        classDrop:SetPoint("LEFT", sub, "LEFT", 0, 0)
        local scopeSeg = CreateSegmentGroup(sub, {
            { key = "all",   label = "Alle Chars", w = 72 },
            { key = "mains", label = "Nur Mains",  w = 72 },
        }, function() return S.filters.levels.scope end, function(key)
            S.filters.levels.scope = key
            OnChange()
        end)
        scopeSeg.frame:SetPoint("LEFT", classDrop, "RIGHT", 10, 0)
        local cbOnline = CreateCheck(sub, "AeternumStatLevelsOnline", "Nur Online",
            function() return S.filters.levels.onlineOnly end,
            function(v) S.filters.levels.onlineOnly = v; OnChange() end)
        cbOnline.check:SetPoint("LEFT", scopeSeg.frame, "RIGHT", 10, 0)
        S.filterRefreshers.levels = function()
            classDrop:SetValue(S.filters.levels.class)
            scopeSeg.Refresh()
            cbOnline.Refresh()
        end
    end

    -- Klassen
    do
        local sub = NewSubBar("classes")
        local lvlSeg = CreateSegmentGroup(sub, {
            { key = "all", label = "Alle", w = 44 },
            { key = "60",  label = "Stufe 60", w = 62 },
            { key = "50+", label = "50+", w = 38 },
        }, function() return S.filters.classes.level end, function(key)
            S.filters.classes.level = key
            OnChange()
        end)
        lvlSeg.frame:SetPoint("LEFT", sub, "LEFT", 0, 0)
        local grpSeg = CreateSegmentGroup(sub, {
            { key = "all",   label = "Alle",       w = 44 },
            { key = "kader", label = "Raid-Kader", w = 74 },
            { key = "mains", label = "Mains",      w = 50 },
        }, function() return S.filters.classes.group end, function(key)
            S.filters.classes.group = key
            OnChange()
        end)
        grpSeg.frame:SetPoint("LEFT", lvlSeg.frame, "RIGHT", 10, 0)
        local cbOnline = CreateCheck(sub, "AeternumStatClassesOnline", "Nur Online",
            function() return S.filters.classes.onlineOnly end,
            function(v) S.filters.classes.onlineOnly = v; OnChange() end)
        cbOnline.check:SetPoint("LEFT", grpSeg.frame, "RIGHT", 8, 0)
        S.filterRefreshers.classes = function()
            lvlSeg.Refresh()
            grpSeg.Refresh()
            cbOnline.Refresh()
        end
    end

    -- Berufe
    do
        local sub = NewSubBar("professions")
        local skillSeg = CreateSegmentGroup(sub, {
            { key = "all", label = "Alle",    w = 42 },
            { key = "300", label = "Max 300", w = 58 },
            { key = "225", label = "225+",    w = 44 },
        }, function() return S.filters.professions.skill end, function(key)
            S.filters.professions.skill = key
            OnChange()
        end)
        skillSeg.frame:SetPoint("LEFT", sub, "LEFT", 0, 0)
        local catSeg = CreateSegmentGroup(sub, {
            { key = "all",     label = "Alle",        w = 38 },
            { key = "craft",   label = "Herstellung", w = 74 },
            { key = "gather",  label = "Sammeln",     w = 60 },
            { key = "primary", label = "Ohne Kochen", w = 78 },
        }, function() return S.filters.professions.cat end, function(key)
            S.filters.professions.cat = key
            OnChange()
        end)
        catSeg.frame:SetPoint("LEFT", skillSeg.frame, "RIGHT", 10, 0)
        local cb60 = CreateCheck(sub, "AeternumStatProf60", "Nur 60",
            function() return S.filters.professions.lvl60Only end,
            function(v) S.filters.professions.lvl60Only = v; OnChange() end)
        cb60.check:SetPoint("LEFT", catSeg.frame, "RIGHT", 8, 0)
        S.filterRefreshers.professions = function()
            skillSeg.Refresh()
            catSeg.Refresh()
            cb60.Refresh()
        end
    end

    -- Ränge
    do
        local sub = NewSubBar("ranks")
        local scopeSeg = CreateSegmentGroup(sub, {
            { key = "mains", label = "Nur Mains",  w = 72 },
            { key = "all",   label = "Alle Chars", w = 72 },
        }, function() return S.filters.ranks.scope end, function(key)
            S.filters.ranks.scope = key
            OnChange()
        end)
        scopeSeg.frame:SetPoint("LEFT", sub, "LEFT", 0, 0)
        local cb60 = CreateCheck(sub, "AeternumStatRanks60", "Nur Stufe 60",
            function() return S.filters.ranks.lvl60Only end,
            function(v) S.filters.ranks.lvl60Only = v; OnChange() end)
        cb60.check:SetPoint("LEFT", scopeSeg.frame, "RIGHT", 10, 0)
        S.filterRefreshers.ranks = function()
            scopeSeg.Refresh()
            cb60.Refresh()
        end
    end

    -- Rollen
    do
        local sub = NewSubBar("roles")
        local lvlSeg = CreateSegmentGroup(sub, {
            { key = "all", label = "Alle",     w = 44 },
            { key = "60",  label = "Stufe 60", w = 62 },
        }, function() return S.filters.roles.level end, function(key)
            S.filters.roles.level = key
            OnChange()
        end)
        lvlSeg.frame:SetPoint("LEFT", sub, "LEFT", 0, 0)
        local grpSeg = CreateSegmentGroup(sub, {
            { key = "all",   label = "Alle",       w = 44 },
            { key = "kader", label = "Raid-Kader", w = 74 },
            { key = "mains", label = "Mains",      w = 50 },
        }, function() return S.filters.roles.group end, function(key)
            S.filters.roles.group = key
            OnChange()
        end)
        grpSeg.frame:SetPoint("LEFT", lvlSeg.frame, "RIGHT", 10, 0)
        local roleDrop = ns.UI:CreateDropdown(sub, 108, "Alle Rollen", S.filters.roles.role, function()
            return {
                { key = "T", label = "Tank",   r = K.BLUE[1],  g = K.BLUE[2],  b = K.BLUE[3] },
                { key = "H", label = "Heiler", r = K.GREEN[1], g = K.GREEN[2], b = K.GREEN[3] },
                { key = "D", label = "DD",     r = K.RED[1],   g = K.RED[2],   b = K.RED[3] },
            }
        end, function(key)
            S.filters.roles.role = key
            OnChange()
        end)
        roleDrop:SetPoint("LEFT", grpSeg.frame, "RIGHT", 10, 0)
        S.filterRefreshers.roles = function()
            lvlSeg.Refresh()
            grpSeg.Refresh()
            roleDrop:SetValue(S.filters.roles.role)
        end
    end

    -- Discord / Addon
    do
        local sub = NewSubBar("discord")
        local grpSeg = CreateSegmentGroup(sub, {
            { key = "all",   label = "Alle",       w = 48 },
            { key = "kader", label = "Raid-Kader", w = 78 },
        }, function() return S.filters.discord.group end, function(key)
            S.filters.discord.group = key
            OnChange()
        end)
        grpSeg.frame:SetPoint("LEFT", sub, "LEFT", 0, 0)
        local scopeSeg = CreateSegmentGroup(sub, {
            { key = "mains", label = "Nur Mains",  w = 72 },
            { key = "all",   label = "Alle Chars", w = 72 },
        }, function() return S.filters.discord.scope end, function(key)
            S.filters.discord.scope = key
            OnChange()
        end)
        scopeSeg.frame:SetPoint("LEFT", grpSeg.frame, "RIGHT", 10, 0)
        S.filterRefreshers.discord = function()
            grpSeg.Refresh()
            scopeSeg.Refresh()
        end
    end
end

-- ---------------------------------------------------------------------------
-- Modulaufbau & Lebenszyklus

local function Build(parent)
    S.rootFrame = parent

    -- Menü links: eine Ansicht je Statistikbereich (wie im Terminplaner)
    local m = CreateFrame("Frame", nil, parent)
    m:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    m:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0)
    m:SetWidth(K.MENU_W)
    m.bg = m:CreateTexture(nil, "BACKGROUND")
    m.bg:SetTexture(K.WHITE)
    m.bg:SetVertexColor(0.08, 0.10, 0.09, 1)
    m.bg:SetAllPoints(m)
    for i, item in ipairs(K.VIEWS) do
        local b = ns.UI.CreateButton(m, "", K.MENU_W, K.MENU_BTN_H)
        b:SetPoint("TOPLEFT", m, "TOPLEFT", 0, -(i - 1) * (K.MENU_BTN_H + 4))
        b.icon = b:CreateTexture(nil, "ARTWORK", nil, 2)
        b.icon:SetSize(30, 30)
        b.icon:SetPoint("LEFT", b, "LEFT", 14, 0)
        if item.bg then
            b.icon:SetTexture(K.WHITE)
            b.icon:SetVertexColor(item.bg[1], item.bg[2], item.bg[3], 1)
            b.emb = b:CreateTexture(nil, "ARTWORK", nil, 2)
            b.emb:SetTexture(item.icon)
            b.emb:SetSize(26, 26)
            b.emb:SetPoint("CENTER", b.icon, "CENTER", 0, 0)
            b.embGlow = b:CreateTexture(nil, "ARTWORK", nil, 3)
            b.embGlow:SetTexture(item.icon)
            b.embGlow:SetSize(26, 26)
            b.embGlow:SetPoint("CENTER", b.icon, "CENTER", 0, 0)
            b.embGlow:SetBlendMode("ADD")
        else
            b.emb = false
            b.icon:SetTexture(item.icon)
            b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        end
        b.frame = b:CreateTexture(nil, "ARTWORK", nil, 3)
        b.frame:SetTexture("Interface\\AddOns\\Aeternum\\Media\\icon_frame.tga")
        b.frame:SetSize(36, 36)
        b.frame:SetPoint("CENTER", b.icon, "CENTER", 0, 0)
        b.label:SetFontObject("AeternumGameFontNormal")
        b.label:ClearAllPoints()
        b.label:SetPoint("LEFT", b.icon, "RIGHT", 14, 0)
        b.label:SetText(item.text)
        b:SetScript("OnClick", function()
            SelectView(i)
        end)
        S.menuButtons[i] = b
    end
    RefreshMenu()

    BuildFilterBars(parent)

    S.scrollFrame = CreateFrame("ScrollFrame", "AeternumStatisticsScrollFrame", parent, "UIPanelScrollFrameTemplate")
    S.scrollFrame:SetPoint("TOPLEFT", parent, "TOPLEFT", K.MENU_W + 14, 0)
    S.scrollFrame:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -26, 0)
    S.scrollFrame:EnableMouseWheel(true)
    S.scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll() or 0
        local maxScroll = self:GetVerticalScrollRange() or 0
        local nextScroll = current - delta * K.ROW_H * 3
        if nextScroll < 0 then
            nextScroll = 0
        elseif nextScroll > maxScroll then
            nextScroll = maxScroll
        end
        self:SetVerticalScroll(nextScroll)
    end)
    S.content = CreateFrame("Frame", nil, S.scrollFrame)
    S.content:SetSize(1, 1)
    S.scrollFrame:SetScrollChild(S.content)

    for i = 1, K.MAX_SECTIONS do
        S.sections[i] = CreateSection(S.content)
        S.sections[i].frame:Hide()
    end

    parent:SetScript("OnSizeChanged", function()
        Refresh(true)
    end)

    ns:RegisterRosterListener(function()
        Refresh(false)
    end)
    if type(ns.RegisterSyncListener) == "function" then
        ns:RegisterSyncListener(function()
            Refresh(false)
        end)
    end
    if ns.BiSScore and type(ns.BiSScore.RegisterOnChange) == "function" then
        ns.BiSScore:RegisterOnChange(function()
            Refresh(true)
        end)
    end
    if type(ns.RegisterUIReset) == "function" then
        ns:RegisterUIReset(function()
            S.filters = DefaultFilters()
            RefreshAllFilters()
            Refresh(true)
        end)
    end
end

local function OnShow()
    ns:RequestGuildRoster()
    RefreshAllFilters()
    Refresh(true)
end

ns:RegisterModule({
    id = "statistics",
    title = "Statistik",
    order = 90,
    bottom = true, -- ganz unten, direkt über den Einstellungen
    Build = Build,
    OnShow = OnShow,
})
