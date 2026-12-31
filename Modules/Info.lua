local _, ns = ...

local DISCORD_URL = "https://discord.gg/WuK9mzfZun"
local ROW_HEIGHT = 28

local CONTACT_RANK_ORDER = {
    ["Gildenmeister"] = 1,
    ["Offizier"] = 2,
    ["Raid-Lead"] = 3,
    ["Gildenbanker"] = 4,
}

local INFO_LINES = {
    "|cffffd84dGildenmeetings:|r Sonntags, 20 Uhr im Discord",
    "|cffffd84dDiscord-Nickname:|r bitte an Spielernamen anpassen (/nick xy)",
    "|cffffd84dTwinks:|r in der Gilde willkommen, bitte in der Char-Notiz vermerken",
    "|cffffd84dGildenbank:|r Fach 1 für alle Gildis offen, weitere Infos siehe dort",
    "|cffffd84dRaids:|r für Aufnahme in den Raid-Kader bei Interesse bitte melden",
}

local rootFrame
local scrollFrame
local scrollChild
local countText
local emptyText
local motdText
local versionPanelFrame
local versionText
local versionState
local rowPool = {}

local function FormatVersionTag(raw)
    if type(raw) ~= "string" or raw == "" then
        return ""
    end
    return raw:sub(1, 1) == "v" and raw or ("v" .. raw)
end

local function RefreshVersionInfo()
    if not versionText then
        return
    end
    local changelog = type(ns.CHANGELOG) == "table" and ns.CHANGELOG or {}
    local info
    if type(ns.VersionCheck) == "table" and type(ns.VersionCheck.GetUpdateInfo) == "function" then
        info = ns.VersionCheck:GetUpdateInfo()
    else
        local rawVer = type(ns.GetVersion) == "function" and ns:GetVersion() or ""
        info = {
            own = rawVer,
            isLocal = (rawVer == ""),
            isOutdated = false,
            newest = nil,
            newestCount = 0,
        }
    end

    local ownVer = FormatVersionTag(info.own)
    if ownVer == "" then
        ownVer = (changelog[1] and changelog[1].version) or "Entwicklung"
    end
    local newestVer = FormatVersionTag(info.newest)

    versionState = {
        ownVer = ownVer,
        newestVer = newestVer,
        isLocal = info.isLocal,
        isOutdated = info.isOutdated,
        newestCount = info.newestCount or 0,
    }

    if info.isLocal then
        versionText:SetText("Deine Version: " .. ownVer .. " |cff9aa392(lokal)|r")
    elseif info.isOutdated and newestVer ~= "" then
        versionText:SetText("Deine Version: " .. ownVer .. " |cffff6655– Neu: " .. newestVer .. " (bitte updaten!)|r")
    else
        versionText:SetText("Deine Version: " .. ownVer .. " |cff73e084(aktuell)|r")
    end

    if versionPanelFrame and type(versionPanelFrame.SetBackdropBorderColor) == "function" then
        if info.isOutdated then
            versionPanelFrame:SetBackdropBorderColor(0.78, 0.36, 0.28, 0.95)
        else
            versionPanelFrame:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
        end
    end
end

local function RefreshMotd()
    if not motdText then
        return
    end
    local motd = type(GetGuildRosterMOTD) == "function" and GetGuildRosterMOTD() or ""
    if type(motd) == "string" then
        motd = motd:match("^%s*(.-)%s*$") or ""
    else
        motd = ""
    end
    if motd ~= "" then
        motdText:SetText(motd)
        motdText:SetTextColor(0.87, 0.89, 0.83)
    else
        motdText:SetText("Keine Gildennachricht des Tages hinterlegt.")
        motdText:SetTextColor(0.55, 0.59, 0.50)
    end
end

local contactsCache = nil
local contactsVersion = -1
local lastContactsRender = -1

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

    local highlight = row:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetTexture("Interface\\Buttons\\WHITE8x8")
    highlight:SetVertexColor(0.66, 0.70, 0.58, 0.12)
    highlight:SetAllPoints(row)

    row.onlineDot = row:CreateTexture(nil, "ARTWORK")
    row.onlineDot:SetSize(14, 14)
    row.onlineDot:SetPoint("LEFT", row, "LEFT", 6, 0)
    row.onlineDot:SetTexture("Interface\\FriendsFrame\\StatusIcon-Online")

    row.rankText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.rankText:SetPoint("RIGHT", row, "RIGHT", -10, 0)
    row.rankText:SetWidth(180)
    row.rankText:SetJustifyH("RIGHT")
    row.rankText:SetWordWrap(false)
    row.rankText:SetTextColor(0.75, 0.78, 0.70)

    row.nameText = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.nameText:SetPoint("LEFT", row, "LEFT", 26, 0)
    row.nameText:SetPoint("RIGHT", row.rankText, "LEFT", -10, 0)
    row.nameText:SetJustifyH("LEFT")
    row.nameText:SetWordWrap(false)

    row:SetScript("OnClick", function(self, button)
        if button == "LeftButton" and self.entry and type(self.entry.name) == "string" and self.entry.name ~= "" then
            if type(ChatFrame_SendTell) == "function" then
                ChatFrame_SendTell(self.entry.name)
            end
        end
    end)

    row:SetScript("OnEnter", function(self)
        if not self.entry or not GameTooltip then
            return
        end
        local item = self.entry
        local r, g, b = ns:GetClassColor(item.classFileName, item.localizedClass)

        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine(item.name, r, g, b)
        GameTooltip:AddLine("Rang: " .. item.rank, 0.87, 0.89, 0.83)
        GameTooltip:AddLine("Status: Online", 0.25, 0.90, 0.25)
        GameTooltip:AddLine("Linksklick zum Anflüstern", 0.72, 0.77, 0.63)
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

local function CollectOnlineContacts()
    local roster = ns:GetRoster()
    if contactsCache and contactsVersion == ns.rosterVersion then
        return contactsCache
    end

    local contacts = {}
    for _, shortName in ipairs(roster.names) do
        local rank = roster.rank[shortName]
        local rankOrder = type(rank) == "string" and CONTACT_RANK_ORDER[rank] or nil
        if roster.online[shortName] and rankOrder then
            table.insert(contacts, {
                name = shortName,
                nameLower = ns:LowerUTF8(shortName),
                rank = rank,
                rankOrder = rankOrder,
                classFileName = roster.class[shortName],
                localizedClass = roster.classLocal[shortName],
            })
        end
    end

    table.sort(contacts, function(a, b)
        if a.rankOrder ~= b.rankOrder then
            return a.rankOrder < b.rankOrder
        end
        return a.nameLower < b.nameLower
    end)

    contactsCache = contacts
    contactsVersion = ns.rosterVersion
    return contacts
end

local function RefreshContacts(resetScroll)
    if not scrollFrame or not scrollChild then
        return
    end

    local items = CollectOnlineContacts()
    if not resetScroll and lastContactsRender == contactsVersion then
        return
    end
    lastContactsRender = contactsVersion

    local count = #items
    for i = 1, count do
        local item = items[i]
        local row = GetOrCreateRow(i)
        row.entry = item

        local r, g, b = ns:GetClassColor(item.classFileName, item.localizedClass)
        row.nameText:SetText(item.name)
        row.nameText:SetTextColor(r, g, b)
        row.rankText:SetText(item.rank)
        row:Show()
    end

    for i = count + 1, #rowPool do
        rowPool[i].entry = nil
        rowPool[i]:Hide()
    end

    scrollChild:SetHeight(math.max(1, count * ROW_HEIGHT))

    if emptyText then
        if count == 0 then
            emptyText:Show()
        else
            emptyText:Hide()
        end
    end

    if countText then
        countText:SetText(string.format("%d online", count))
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

local function Build(parent)
    rootFrame = parent

    local panelTemplate = BackdropTemplateMixin and "BackdropTemplate" or nil
    local infoPanel = CreateFrame("Frame", nil, parent, panelTemplate)
    infoPanel:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    infoPanel:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -338, 0)
    infoPanel:SetHeight(198)

    -- eigener Bereich rechts daneben: Wünsche, Probleme, Kritik an die Gildenleitung
    local feedbackPanel = CreateFrame("Frame", nil, parent, panelTemplate)
    feedbackPanel:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 0)
    feedbackPanel:SetSize(330, 198)
    if type(feedbackPanel.SetBackdrop) == "function" then
        feedbackPanel:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        feedbackPanel:SetBackdropColor(0.11, 0.14, 0.13, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(feedbackPanel, 0.11, 0.14, 0.13)
        feedbackPanel:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end

    local feedbackHeading = feedbackPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    feedbackHeading:SetPoint("TOPLEFT", feedbackPanel, "TOPLEFT", 12, -12)
    feedbackHeading:SetText("Feedback")
    feedbackHeading:SetTextColor(0.72, 0.77, 0.63)

    local feedbackLine = feedbackPanel:CreateTexture(nil, "ARTWORK")
    feedbackLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    feedbackLine:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    feedbackLine:SetHeight(ns:PixelSize(feedbackLine))
    feedbackLine:SetPoint("TOPLEFT", feedbackPanel, "TOPLEFT", 10, -34)
    feedbackLine:SetPoint("TOPRIGHT", feedbackPanel, "TOPRIGHT", -10, -34)

    local feedbackText = feedbackPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    feedbackText:SetPoint("TOPLEFT", feedbackPanel, "TOPLEFT", 12, -42)
    feedbackText:SetPoint("TOPRIGHT", feedbackPanel, "TOPRIGHT", -12, -42)
    feedbackText:SetJustifyH("LEFT")
    feedbackText:SetJustifyV("TOP")
    feedbackText:SetWordWrap(true)
    feedbackText:SetTextColor(0.87, 0.89, 0.83)
    feedbackText:SetText("Wunsch, Problem oder Kritik zum Addon oder zur Gilde? Schreib es uns und bestimme, wer es lesen darf: alle Berechtigten oder nur ein Rang.\n|cffe8665aWirklich Vertrauliches schick uns lieber per Ingame-Post, Flüstern oder Discord.|r")

    local feedbackBtn = ns.UI.CreateButton(feedbackPanel, "Ticket erstellen", 306, 26)
    feedbackBtn:SetPoint("BOTTOM", feedbackPanel, "BOTTOM", 0, 14)
    feedbackBtn:SetScript("OnClick", function()
        if ns.Feedback and type(ns.Feedback.OpenCompose) == "function" then
            ns.Feedback.OpenCompose()
        end
    end)

    if type(infoPanel.SetBackdrop) == "function" then
        infoPanel:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        infoPanel:SetBackdropColor(0.11, 0.14, 0.13, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(infoPanel, 0.11, 0.14, 0.13)
        infoPanel:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end

    local discordHeading = infoPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    discordHeading:SetPoint("TOPLEFT", infoPanel, "TOPLEFT", 12, -12)
    discordHeading:SetText("Discord")
    discordHeading:SetTextColor(0.72, 0.77, 0.63)

    local discordHeaderLine = infoPanel:CreateTexture(nil, "ARTWORK")
    discordHeaderLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    discordHeaderLine:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    discordHeaderLine:SetHeight(ns:PixelSize(discordHeaderLine))
    discordHeaderLine:SetPoint("TOPLEFT", infoPanel, "TOPLEFT", 10, -34)
    discordHeaderLine:SetPoint("TOPRIGHT", infoPanel, "TOPRIGHT", -10, -34)

    local discordBox = CreateFrame("EditBox", "AeternumInfoDiscordBox", infoPanel, "InputBoxTemplate")
    discordBox:SetSize(240, 22)
    discordBox:SetPoint("TOPLEFT", infoPanel, "TOPLEFT", 16, -42)
    discordBox:SetAutoFocus(false)
    discordBox:SetText(DISCORD_URL)

    local copyHint = infoPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    copyHint:SetPoint("LEFT", discordBox, "RIGHT", 10, 0)
    copyHint:SetPoint("RIGHT", infoPanel, "RIGHT", -12, 0)
    copyHint:SetJustifyH("LEFT")
    copyHint:SetWordWrap(false)
    copyHint:SetText("Klicken & Strg+C zum Kopieren")
    copyHint:SetTextColor(0.66, 0.70, 0.58)

    local isRestoringUrl = false

    discordBox:SetScript("OnEditFocusGained", function(self)
        self:HighlightText()
    end)

    discordBox:SetScript("OnMouseUp", function(self)
        self:HighlightText()
    end)

    discordBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)

    discordBox:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
    end)

    discordBox:SetScript("OnTextChanged", function(self)
        if isRestoringUrl then
            return
        end
        if (self:GetText() or "") ~= DISCORD_URL then
            isRestoringUrl = true
            self:SetText(DISCORD_URL)
            self:HighlightText()
            isRestoringUrl = false
        end
    end)

    local hintText = infoPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    hintText:SetPoint("TOPLEFT", infoPanel, "TOPLEFT", 12, -70)
    hintText:SetPoint("TOPRIGHT", infoPanel, "TOPRIGHT", -12, -70)
    hintText:SetJustifyH("LEFT")
    hintText:SetWordWrap(false)
    hintText:SetText("Freischalt-Code für Discord findet ihr in der Gildeninfo (J) im Spiel")
    hintText:SetTextColor(0.75, 0.78, 0.70)

    local divider = infoPanel:CreateTexture(nil, "ARTWORK")
    divider:SetTexture("Interface\\Buttons\\WHITE8x8")
    divider:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    divider:SetHeight(ns:PixelSize(divider))
    divider:SetPoint("TOPLEFT", infoPanel, "TOPLEFT", 10, -92)
    divider:SetPoint("TOPRIGHT", infoPanel, "TOPRIGHT", -10, -92)

    for idx, lineText in ipairs(INFO_LINES) do
        local lineY = -96 - ((idx - 1) * 19)
        local line = infoPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        line:SetPoint("TOPLEFT", infoPanel, "TOPLEFT", 12, lineY)
        line:SetPoint("TOPRIGHT", infoPanel, "TOPRIGHT", -12, lineY)
        line:SetJustifyH("LEFT")
        line:SetWordWrap(false)
        line:SetTextColor(0.87, 0.89, 0.83)
        line:SetText(lineText)
    end

    local contactsHeading = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    contactsHeading:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -204)
    contactsHeading:SetText("Aktuell online (Ansprechpartner)")
    contactsHeading:SetTextColor(0.72, 0.77, 0.63)

    countText = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    countText:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -2, -204)
    countText:SetJustifyH("RIGHT")
    countText:SetTextColor(0.75, 0.78, 0.70)

    local listPanel = CreateFrame("Frame", nil, parent, panelTemplate)
    listPanel:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -222)
    listPanel:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 162)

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

    scrollFrame = CreateFrame("ScrollFrame", "AeternumInfoContactsScrollFrame", listPanel, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 6, -6)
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
    scrollChild:SetSize(720, 1)
    scrollFrame:SetScrollChild(scrollChild)
    scrollFrame:SetScript("OnSizeChanged", function(_, width)
        if width and width > 0 then
            scrollChild:SetWidth(width)
        end
    end)

    emptyText = listPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    emptyText:SetPoint("CENTER", listPanel, "CENTER", -10, 0)
    emptyText:SetText("Aktuell keine Ansprechpartner online.")
    emptyText:Hide()

    local motdPanel = CreateFrame("Frame", nil, parent, panelTemplate)
    motdPanel:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 92)
    motdPanel:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 92)
    motdPanel:SetHeight(64)

    if type(motdPanel.SetBackdrop) == "function" then
        motdPanel:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        motdPanel:SetBackdropColor(0.11, 0.14, 0.13, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(motdPanel, 0.11, 0.14, 0.13)
        motdPanel:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end

    local motdHeading = motdPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    motdHeading:SetPoint("TOPLEFT", motdPanel, "TOPLEFT", 12, -8)
    motdHeading:SetText("Gildennachricht des Tages")
    motdHeading:SetTextColor(0.72, 0.77, 0.63)

    local motdLine = motdPanel:CreateTexture(nil, "ARTWORK")
    motdLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    motdLine:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    motdLine:SetHeight(ns:PixelSize(motdLine))
    motdLine:SetPoint("TOPLEFT", motdPanel, "TOPLEFT", 10, -24)
    motdLine:SetPoint("TOPRIGHT", motdPanel, "TOPRIGHT", -10, -24)

    motdText = motdPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    motdText:SetPoint("TOPLEFT", motdPanel, "TOPLEFT", 12, -30)
    motdText:SetPoint("BOTTOMRIGHT", motdPanel, "BOTTOMRIGHT", -12, 6)
    motdText:SetJustifyH("LEFT")
    motdText:SetJustifyV("TOP")
    motdText:SetWordWrap(true)

    local versionPanel = CreateFrame("Frame", nil, parent, panelTemplate)
    versionPanelFrame = versionPanel
    versionPanel:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0)
    versionPanel:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    versionPanel:SetHeight(86)
    versionPanel:EnableMouse(true)

    if type(versionPanel.SetBackdrop) == "function" then
        versionPanel:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        versionPanel:SetBackdropColor(0.11, 0.14, 0.13, ns.UI:GetOpacity())
        ns.UI:RegisterBackdrop(versionPanel, 0.11, 0.14, 0.13)
        versionPanel:SetBackdropBorderColor(0.29, 0.33, 0.31, 0.90)
    end

    local verHeading = versionPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    verHeading:SetPoint("TOPLEFT", versionPanel, "TOPLEFT", 12, -8)
    verHeading:SetText("Addon-Version")
    verHeading:SetTextColor(0.72, 0.77, 0.63)

    local changelog = type(ns.CHANGELOG) == "table" and ns.CHANGELOG or {}
    versionText = versionPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    versionText:SetPoint("TOPRIGHT", versionPanel, "TOPRIGHT", -12, -8)
    versionText:SetJustifyH("RIGHT")
    versionText:SetWordWrap(false)
    versionText:SetTextColor(1.00, 0.82, 0.30)

    local verLine = versionPanel:CreateTexture(nil, "ARTWORK")
    verLine:SetTexture("Interface\\Buttons\\WHITE8x8")
    verLine:SetVertexColor(0.29, 0.33, 0.31, 0.75)
    verLine:SetHeight(ns:PixelSize(verLine))
    verLine:SetPoint("TOPLEFT", versionPanel, "TOPLEFT", 10, -24)
    verLine:SetPoint("TOPRIGHT", versionPanel, "TOPRIGHT", -10, -24)

    for i = 1, 3 do
        local entry = changelog[i]
        if type(entry) == "table" and type(entry.version) == "string" and type(entry.text) == "string" then
            local fs = versionPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
            local ly = -30 - (i - 1) * 17
            fs:SetPoint("TOPLEFT", versionPanel, "TOPLEFT", 12, ly)
            fs:SetPoint("TOPRIGHT", versionPanel, "TOPRIGHT", -12, ly)
            fs:SetJustifyH("LEFT")
            fs:SetWordWrap(false)
            local tagColor = (i == 1) and "|cffffd84d" or "|cffa8b394"
            fs:SetText(tagColor .. entry.version .. ":|r " .. entry.text)
            if i == 1 then
                fs:SetTextColor(0.90, 0.92, 0.86)
            else
                fs:SetTextColor(0.76, 0.79, 0.72)
            end
        end
    end

    versionPanel:SetScript("OnEnter", function(self)
        if not GameTooltip then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:ClearLines()
        local ownVer = (versionState and versionState.ownVer) or ""
        GameTooltip:AddLine("Aeternum – Deine Version: " .. ownVer, 1.00, 0.82, 0.30)
        if versionState and versionState.isOutdated and versionState.newestVer ~= "" then
            GameTooltip:AddLine("Neuere Version in der Gilde: " .. versionState.newestVer .. " – bitte updaten!", 1.00, 0.42, 0.33, true)
        elseif versionState and not versionState.isLocal then
            GameTooltip:AddLine("Du nutzt die aktuellste bekannte Version.", 0.45, 0.88, 0.52)
        else
            GameTooltip:AddLine("Lokale Entwicklungsversion.", 0.65, 0.70, 0.62)
        end
        for i = 1, 3 do
            local entry = changelog[i]
            if type(entry) == "table" and type(entry.version) == "string" and type(entry.text) == "string" then
                GameTooltip:AddLine(entry.version .. ": " .. entry.text, 0.90, 0.92, 0.86, true)
            end
        end
        GameTooltip:Show()
    end)
    versionPanel:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    local motdFrame = CreateFrame("Frame")
    pcall(motdFrame.RegisterEvent, motdFrame, "GUILD_MOTD")
    motdFrame:SetScript("OnEvent", function()
        RefreshMotd()
    end)

    ns:RegisterRosterListener(function()
        if rootFrame and rootFrame:IsVisible() then
            RefreshContacts(false)
            RefreshMotd()
        end
    end)

    if type(ns.RegisterSyncListener) == "function" then
        ns:RegisterSyncListener(function()
            if rootFrame and rootFrame:IsVisible() then
                RefreshVersionInfo()
            end
        end)
    end

    RefreshContacts(true)
    RefreshMotd()
    RefreshVersionInfo()
end

local function OnShow()
    ns:RequestGuildRoster()
    RefreshContacts(false)
    RefreshMotd()
    RefreshVersionInfo()
end

ns:RegisterModule({
    id = "info",
    title = "Info",
    order = 5,
    Build = Build,
    OnShow = OnShow,
})
