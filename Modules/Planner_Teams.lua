local _, ns = ...

-- Terminplaner, Teil 3: Raid-Teams (kuratieren für Raid-Leads, Gesamtübersicht für Leitung, Offiziere, Raid-Kader & Gildenbanker).

local RP = ns.Planner
local I = RP.I
local MakePanelBackdrop = I.MakePanelBackdrop
local MakeButton = I.MakeButton
local OwnName = I.OwnName
local IsLeader = I.IsLeader
local IsOfficerOrGM = I.IsOfficerOrGM
local IsKaderRank = I.IsKaderRank
local CanViewTeams = I.CanViewTeams
local RankOf = I.RankOf
local WHITE = I.WHITE

local ROW_H = 26
local LEADER_ROW_H = 40
local ADDON_ICON_SIZE = 16
local ADDON_TEX = "Interface\\AddOns\\Aeternum\\Media\\Emblem.tga"
local ROLE_NAMES = { T = "Tank", H = "Heiler", D = "DD" }

local state = {
    root = nil,
    tab = nil,
    selectedLeader = nil,
    kaderOnly = true,
    lvl60Only = false,
    search = "",
    teamRows = {},
    guildRows = {},
    leaderRows = {},
    memberRows = {},
}

local function MemberMeta(name)
    local roster = ns:GetRoster(30)
    local class = roster and roster.class and roster.class[name] or nil
    local level = roster and roster.level and roster.level[name] or nil
    local rank = RankOf(name) or ""
    local roleKey = type(ns.GetNoteRole) == "function" and ns:GetNoteRole(name) or nil
    return class, level, rank, roleKey
end

local function IsMissingKaderAccess(name)
    if CanViewTeams then
        return not CanViewTeams(name)
    end
    return not IsLeader(name)
end

local function GetAddonSeen(name)
    if ns.Professions and type(ns.Professions.GetAddonLastSeen) == "function" then
        return ns.Professions:GetAddonLastSeen(name)
    end
    return nil
end

local function FormatTimestamp(ts)
    if type(ts) == "number" and ts > 1000000000 and type(date) == "function" then
        return date("%d.%m. %H:%M", ts)
    end
    return "-"
end

local function CreateScrollArea(parent, name, topOffset, rowStep)
    local sf = CreateFrame("ScrollFrame", name, parent, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, topOffset)
    sf:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -28, 8)
    sf:EnableMouseWheel(true)
    local child = CreateFrame("Frame", nil, sf)
    child:SetSize(200, 1)
    sf:SetScrollChild(child)
    local step = rowStep or ROW_H
    sf:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll() or 0
        local max = self:GetVerticalScrollRange() or 0
        local nxt = math.max(0, math.min(max, cur - delta * step * 3))
        self:SetVerticalScroll(nxt)
    end)
    sf:SetScript("OnSizeChanged", function(_, w)
        if w and w > 0 then
            child:SetWidth(math.floor(w + 0.5))
        end
    end)
    return sf, child
end

local function CreateBaseRow(child, index)
    local row = CreateFrame("Button", nil, child)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -(index - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", child, "TOPRIGHT", 0, -(index - 1) * ROW_H)

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture(WHITE)
    row.bg:SetAllPoints(row)
    row.bg:SetVertexColor(1, 1, 1, (index % 2 == 0) and 0.03 or 0)

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetAllPoints(row)
    hl:SetVertexColor(0.66, 0.70, 0.58, 0.14)

    row.sep = row:CreateTexture(nil, "ARTWORK")
    row.sep:SetTexture(WHITE)
    row.sep:SetVertexColor(0.29, 0.33, 0.31, 0.45)
    row.sep:SetHeight(ns:PixelSize(row.sep))
    row.sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    row.sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

    row.name = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row.meta = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.meta:SetJustifyH("RIGHT")
    row.meta:SetWordWrap(false)
    row.meta:SetTextColor(0.68, 0.72, 0.62)

    return row
end

local function GetRow(pool, child, index, withAction, actionText, withAddon)
    local row = pool[index]
    if row then
        return row
    end
    row = CreateBaseRow(child, index)
    local rightAnchor = row
    local rightPoint = "RIGHT"
    local rightOffset = -6
    if withAction then
        row.btn = MakeButton(row, actionText, 24, 20)
        row.btn:SetLook("plain")
        row.btn:SetPoint("RIGHT", row, "RIGHT", -2, 0)
        rightAnchor = row.btn
        rightPoint = "LEFT"
        rightOffset = -6
    end
    if withAddon then
        row.addonIcon = row:CreateTexture(nil, "ARTWORK")
        row.addonIcon:SetSize(ADDON_ICON_SIZE, ADDON_ICON_SIZE)
        row.addonIcon:SetTexture(ADDON_TEX)
        row.addonIcon:SetPoint("RIGHT", rightAnchor, rightPoint, rightOffset, 0)
        row.addonIcon:Hide()

        row.addonHit = CreateFrame("Frame", nil, row)
        row.addonHit:SetAllPoints(row.addonIcon)
        row.addonHit:EnableMouse(true)
        row.addonHit:SetScript("OnEnter", function(self)
            if not GameTooltip or not row.addonSeen then
                return
            end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Aeternum-Addon", 0.72, 0.77, 0.63)
            if type(row.addonSeen) == "number" and row.addonSeen > 0 and type(date) == "function" then
                GameTooltip:AddLine("Installiert (zuletzt gesehen " .. date("%d.%m.%Y", row.addonSeen) .. ")", 1, 1, 1)
            else
                GameTooltip:AddLine("Spieler nutzt das Aeternum-Addon", 1, 1, 1)
            end
            GameTooltip:Show()
        end)
        row.addonHit:SetScript("OnLeave", function()
            if GameTooltip then
                GameTooltip:Hide()
            end
        end)
        row.addonHit:Hide()

        rightAnchor = row.addonIcon
        rightPoint = "LEFT"
        rightOffset = -6
    end
    row.meta:SetPoint("RIGHT", rightAnchor, rightPoint, rightOffset, 0)
    row.name:SetPoint("LEFT", row, "LEFT", 6, 0)
    row.name:SetPoint("RIGHT", row.meta, "LEFT", -6, 0)
    pool[index] = row
    return row
end

local function GetLeaderRow(pool, child, index)
    local row = pool[index]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, child)
    row:SetHeight(LEADER_ROW_H)
    row:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -(index - 1) * LEADER_ROW_H)
    row:SetPoint("TOPRIGHT", child, "TOPRIGHT", 0, -(index - 1) * LEADER_ROW_H)

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture(WHITE)
    row.bg:SetAllPoints(row)
    row.bg:SetVertexColor(1, 1, 1, (index % 2 == 0) and 0.03 or 0)

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetAllPoints(row)
    hl:SetVertexColor(0.66, 0.70, 0.58, 0.14)

    row.sep = row:CreateTexture(nil, "ARTWORK")
    row.sep:SetTexture(WHITE)
    row.sep:SetVertexColor(0.29, 0.33, 0.31, 0.45)
    row.sep:SetHeight(ns:PixelSize(row.sep))
    row.sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    row.sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

    row.meta = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.meta:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -6)
    row.meta:SetJustifyH("RIGHT")
    row.meta:SetWordWrap(false)
    row.meta:SetTextColor(0.68, 0.72, 0.62)

    row.name = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -5)
    row.name:SetPoint("RIGHT", row.meta, "LEFT", -6, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row.sub = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.sub:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -22)
    row.sub:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -22)
    row.sub:SetJustifyH("LEFT")
    row.sub:SetWordWrap(false)

    pool[index] = row
    return row
end

local function SetAddonState(row, name)
    if not row.addonIcon then
        return
    end
    local seen = GetAddonSeen(name)
    row.addonSeen = seen
    local show = seen ~= nil and seen ~= false
    row.addonIcon:SetShown(show)
    row.addonHit:SetShown(show)
end

local function LayoutPanels(view, leftPanel, rightPanel, ratio)
    local w = view:GetWidth() or 0
    if w < 100 then
        return
    end
    local gap = 10
    local leftW = math.floor((w - gap) * ratio)
    leftPanel:ClearAllPoints()
    leftPanel:SetPoint("TOPLEFT", view, "TOPLEFT", 0, 0)
    leftPanel:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 0, 0)
    leftPanel:SetWidth(leftW)
    rightPanel:ClearAllPoints()
    rightPanel:SetPoint("TOPLEFT", leftPanel, "TOPRIGHT", gap, 0)
    rightPanel:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", 0, 0)
end

local function RefreshOwnView()
    if not state.ownTeamChild or not state.guildChild then
        return
    end
    local teamList, teamMap, _, tName, tInfo = RP.GetOwnTeam()
    state.ownTeamTitle:SetText(string.format("Mein Raid-Team (%d)", #teamList))
    if state.teamNameBox and not state.teamNameBox:HasFocus() then
        state.teamNameBox:SetText(tName or "")
    end
    if state.teamInfoBox and not state.teamInfoBox:HasFocus() then
        state.teamInfoBox:SetText(tInfo or "")
    end

    for i, name in ipairs(teamList) do
        local row = GetRow(state.teamRows, state.ownTeamChild, i, true, "\195\151", true)
        local class, level, rank, roleKey = MemberMeta(name)
        local r, g, b = ns:GetClassColor(class, nil, 0.85, 0.87, 0.82)
        row.name:SetText(level and string.format("%s |cffa6ad94(%d)|r", name, level) or name)
        row.name:SetTextColor(r, g, b)
        local parts = {}
        if roleKey and ROLE_NAMES[roleKey] then
            parts[#parts + 1] = ROLE_NAMES[roleKey]
        end
        if rank ~= "" then
            parts[#parts + 1] = rank
        end
        local missingKader = IsMissingKaderAccess(name)
        if missingKader then
            parts[#parts + 1] = "|cffff9933! Kein Kader|r"
        end
        row.meta:SetText(table.concat(parts, " \194\183 "))
        if missingKader then
            row:SetScript("OnEnter", function(self)
                if not GameTooltip then
                    return
                end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                GameTooltip:AddLine(name, r, g, b)
                GameTooltip:AddLine("Hat nicht den Rang „Raid-Kader“ – kann Raid-Teams und Terminabstimmungen nicht sehen. Bei Bedarf auf „Raid-Kader“ befördern.", 1, 0.65, 0.20, true)
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", function()
                if GameTooltip then
                    GameTooltip:Hide()
                end
            end)
        else
            row:SetScript("OnEnter", nil)
            row:SetScript("OnLeave", nil)
        end
        SetAddonState(row, name)
        row.btn:SetScript("OnClick", function()
            RP.SetTeamMember(name, false)
            RP.RefreshTeamsView()
        end)
        row:Show()
    end
    for i = #teamList + 1, #state.teamRows do
        state.teamRows[i]:Hide()
    end
    state.ownTeamChild:SetHeight(math.max(1, #teamList * ROW_H))
    state.ownTeamEmpty:SetShown(#teamList == 0)

    local own = OwnName()
    local needle = ns:LowerUTF8((state.search or ""):match("^%s*(.-)%s*$"))
    local roster = ns:GetRoster(30)
    local candidates = {}
    if roster and roster.loaded and type(roster.names) == "table" then
        for _, name in ipairs(roster.names) do
            if name ~= own and not teamMap[name] then
                local rank = RankOf(name) or ""
                local level = roster.level and tonumber(roster.level[name]) or nil
                local kaderOk = (not state.kaderOnly) or IsKaderRank(name)
                local lvlOk = (not state.lvl60Only) or (level == 60)
                if kaderOk and lvlOk then
                    if needle == ""
                        or ns:LowerUTF8(name):find(needle, 1, true) ~= nil
                        or ns:LowerUTF8(rank):find(needle, 1, true) ~= nil then
                        candidates[#candidates + 1] = name
                    end
                end
            end
        end
    end
    table.sort(candidates, function(a, b)
        return ns:LowerUTF8(a) < ns:LowerUTF8(b)
    end)

    for i, name in ipairs(candidates) do
        local row = GetRow(state.guildRows, state.guildChild, i, true, "+", true)
        local class, level, rank, roleKey = MemberMeta(name)
        local r, g, b = ns:GetClassColor(class, nil, 0.85, 0.87, 0.82)
        row.name:SetText((level and level < 60) and string.format("%s |cffa6ad94(%d)|r", name, level) or name)
        row.name:SetTextColor(r, g, b)
        local parts = {}
        if roleKey and ROLE_NAMES[roleKey] then
            parts[#parts + 1] = ROLE_NAMES[roleKey]
        end
        if rank ~= "" then
            parts[#parts + 1] = rank
        end
        row.meta:SetText(table.concat(parts, " \194\183 "))
        SetAddonState(row, name)
        row.btn:SetScript("OnClick", function()
            if RP.SetTeamMember(name, true) and IsMissingKaderAccess(name) then
                if state.metaFeedback then
                    state.metaFeedback:SetTextColor(1, 0.65, 0.20)
                    state.metaFeedback:SetText("Hinweis: " .. name .. " ist kein Raid-Kader (sieht Abstimmungen nicht).")
                    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
                        local msg = "Hinweis: " .. name .. " ist kein Raid-Kader (sieht Abstimmungen nicht)."
                        C_Timer.After(6, function()
                            if state.metaFeedback and state.metaFeedback:GetText() == msg then
                                state.metaFeedback:SetText("")
                            end
                        end)
                    end
                end
                if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
                    DEFAULT_CHAT_FRAME:AddMessage("|cffff9933Aeternum:|r Hinweis: " .. name .. " hat nicht den Rang „Raid-Kader“ und kann Raid-Teams/Terminabstimmungen nicht sehen. Bei Bedarf auf „Raid-Kader“ befördern.")
                end
            end
            RP.RefreshTeamsView()
        end)
        row:Show()
    end
    for i = #candidates + 1, #state.guildRows do
        state.guildRows[i]:Hide()
    end
    state.guildChild:SetHeight(math.max(1, #candidates * ROW_H))
    state.guildEmpty:SetShown(#candidates == 0)
end

local function RefreshAllTeamsView()
    if not state.leadersChild or not state.membersChild then
        return
    end
    local teams = RP.GetAllTeams()
    state.leadersTitle:SetText(string.format("Raid-Teams (%d)", #teams))

    local selected = nil
    for _, t in ipairs(teams) do
        if t.leader == state.selectedLeader then
            selected = t
            break
        end
    end
    if not selected and #teams > 0 then
        local own = OwnName()
        for _, t in ipairs(teams) do
            for _, m in ipairs(t.members) do
                if m == own then
                    selected = t
                    break
                end
            end
            if selected then
                break
            end
        end
        if not selected then
            selected = teams[1]
        end
        state.selectedLeader = selected.leader
    elseif not selected then
        state.selectedLeader = nil
    end

    for i, t in ipairs(teams) do
        local row = GetLeaderRow(state.leaderRows, state.leadersChild, i)
        local class, _, rank = MemberMeta(t.leader)
        local r, g, b = ns:GetClassColor(class, nil, 0.87, 0.89, 0.83)
        row.name:SetText(t.leader)
        row.name:SetTextColor(r, g, b)
        row.meta:SetText(string.format("%d Spieler", t.count))
        if t.name ~= "" then
            row.sub:SetText(t.name)
            row.sub:SetTextColor(0.82, 0.85, 0.76)
        else
            row.sub:SetText("Ohne Team-Name")
            row.sub:SetTextColor(0.50, 0.54, 0.48)
        end
        if t.leader == state.selectedLeader then
            row.bg:SetVertexColor(0.46, 0.53, 0.47, 0.35)
        else
            row.bg:SetVertexColor(1, 1, 1, (i % 2 == 0) and 0.03 or 0)
        end
        row:SetScript("OnClick", function()
            state.selectedLeader = t.leader
            RefreshAllTeamsView()
        end)
        row:SetScript("OnEnter", function(self)
            if not GameTooltip then
                return
            end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            GameTooltip:AddLine(t.name ~= "" and t.name or ("Raid-Team von " .. t.leader), 1, 0.82, 0.30)
            GameTooltip:AddLine("Raid-Lead: " .. t.leader .. (rank ~= "" and (" (" .. rank .. ")") or ""), r, g, b)
            GameTooltip:AddLine("Stand: " .. FormatTimestamp(t.updatedAt), 0.70, 0.74, 0.66)
            if t.info ~= "" then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(t.info, 0.90, 0.92, 0.86, true)
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function()
            if GameTooltip then
                GameTooltip:Hide()
            end
        end)
        row:Show()
    end
    for i = #teams + 1, #state.leaderRows do
        state.leaderRows[i]:Hide()
    end
    state.leadersChild:SetHeight(math.max(1, #teams * LEADER_ROW_H))
    state.leadersEmpty:SetShown(#teams == 0)

    if not selected then
        state.membersTitle:SetText("Team-Details")
        state.membersSub:SetText("")
        state.membersInfo:SetText("")
        state.membersInfoBox:Hide()
        state.membersScroll:ClearAllPoints()
        state.membersScroll:SetPoint("TOPLEFT", state.membersPanel, "TOPLEFT", 8, -50)
        state.membersScroll:SetPoint("BOTTOMRIGHT", state.membersPanel, "BOTTOMRIGHT", -28, 8)
        for i = 1, #state.memberRows do
            state.memberRows[i]:Hide()
        end
        state.membersChild:SetHeight(1)
        state.membersEmpty:Show()
        return
    end

    local roleCount = { T = 0, H = 0, D = 0 }
    for i, name in ipairs(selected.members) do
        local row = GetRow(state.memberRows, state.membersChild, i, false, nil, true)
        local class, level, rank, roleKey = MemberMeta(name)
        if roleKey and roleCount[roleKey] then
            roleCount[roleKey] = roleCount[roleKey] + 1
        end
        local r, g, b = ns:GetClassColor(class, nil, 0.87, 0.89, 0.83)
        row.name:SetText(level and string.format("%s |cffa6ad94(%d)|r", name, level) or name)
        row.name:SetTextColor(r, g, b)
        local parts = {}
        if roleKey and ROLE_NAMES[roleKey] then
            parts[#parts + 1] = ROLE_NAMES[roleKey]
        end
        if rank ~= "" then
            parts[#parts + 1] = rank
        end
        row.meta:SetText(table.concat(parts, " \194\183 "))
        SetAddonState(row, name)
        row:Show()
    end
    for i = #selected.members + 1, #state.memberRows do
        state.memberRows[i]:Hide()
    end
    state.membersChild:SetHeight(math.max(1, #selected.members * ROW_H))
    state.membersEmpty:SetShown(#selected.members == 0)

    if selected.name ~= "" then
        state.membersTitle:SetText(string.format("%s (%d Spieler)", selected.name, selected.count))
    else
        state.membersTitle:SetText(string.format("Raid-Team von %s (%d Spieler)", selected.leader, selected.count))
    end
    local subParts = { "Raid-Lead: " .. selected.leader, "Stand: " .. FormatTimestamp(selected.updatedAt) }
    if roleCount.T + roleCount.H + roleCount.D > 0 then
        subParts[#subParts + 1] = string.format("Notiz-Rollen: %d T / %d H / %d DD", roleCount.T, roleCount.H, roleCount.D)
    end
    state.membersSub:SetText(table.concat(subParts, " \194\183 "))

    local topOffset = -50
    if selected.info ~= "" then
        state.membersInfo:SetText(selected.info)
        state.membersInfoBox:Show()
        local ih = tonumber(state.membersInfo:GetStringHeight()) or 14
        local boxH = math.max(46, math.ceil(ih + 30))
        state.membersInfoBox:SetHeight(boxH)
        topOffset = -(48 + boxH + 6)
    else
        state.membersInfo:SetText("")
        state.membersInfoBox:Hide()
    end
    state.membersScroll:ClearAllPoints()
    state.membersScroll:SetPoint("TOPLEFT", state.membersPanel, "TOPLEFT", 8, topOffset)
    state.membersScroll:SetPoint("BOTTOMRIGHT", state.membersPanel, "BOTTOMRIGHT", -28, 8)
end

local function SetSubTab(which)
    state.tab = which
    if state.tabAllBtn then
        state.tabAllBtn:SetLook(which == "all" and "active" or "plain")
    end
    if state.tabOwnBtn then
        state.tabOwnBtn:SetLook(which == "own" and "active" or "plain")
    end
    if state.tabReqsBtn then
        state.tabReqsBtn:SetLook(which == "reqs" and "active" or "plain")
    end
    if state.allView then
        state.allView:SetShown(which == "all")
    end
    if state.ownView then
        state.ownView:SetShown(which == "own")
    end
    if state.reqsView then
        state.reqsView:SetShown(which == "reqs")
    end
    if which == "all" then
        LayoutPanels(state.allView, state.leadersPanel, state.membersPanel, 0.38)
        RefreshAllTeamsView()
    elseif which == "reqs" then
        if type(RP.RefreshReqsView) == "function" then
            RP.RefreshReqsView()
        end
    else
        LayoutPanels(state.ownView, state.ownTeamPanel, state.guildPanel, 0.46)
        RefreshOwnView()
    end
end

function RP.RefreshTeamsView()
    if not state.root then
        return
    end
    local own = OwnName()
    local allowed = (CanViewTeams and CanViewTeams(own)) or IsLeader(own)
    if not allowed then
        return
    end
    local leader = IsLeader(own)
    local officer = IsOfficerOrGM(own)
    if state.tabBar then
        state.tabBar:SetShown(true)
    end
    if state.tabOwnBtn then
        state.tabOwnBtn:SetShown(leader)
    end
    if state.tabReqsBtn then
        state.tabReqsBtn:ClearAllPoints()
        if leader and state.tabOwnBtn then
            state.tabReqsBtn:SetPoint("LEFT", state.tabOwnBtn, "RIGHT", 8, 0)
        else
            state.tabReqsBtn:SetPoint("LEFT", state.tabAllBtn, "RIGHT", 8, 0)
        end
        state.tabReqsBtn:SetShown(true)
    end
    local topY = -36
    state.allView:ClearAllPoints()
    state.allView:SetPoint("TOPLEFT", state.root, "TOPLEFT", 0, topY)
    state.allView:SetPoint("BOTTOMRIGHT", state.root, "BOTTOMRIGHT", 0, 0)
    state.ownView:ClearAllPoints()
    state.ownView:SetPoint("TOPLEFT", state.root, "TOPLEFT", 0, topY)
    state.ownView:SetPoint("BOTTOMRIGHT", state.root, "BOTTOMRIGHT", 0, 0)
    if state.reqsView then
        state.reqsView:ClearAllPoints()
        state.reqsView:SetPoint("TOPLEFT", state.root, "TOPLEFT", 0, topY)
        state.reqsView:SetPoint("BOTTOMRIGHT", state.root, "BOTTOMRIGHT", 0, 0)
    end
    if state.heading then
        state.heading:SetShown(false)
    end
    local target = state.tab
    if not leader then
        if target ~= "all" and target ~= "reqs" then
            target = "all"
        end
    elseif target ~= "all" and target ~= "own" and target ~= "reqs" then
        target = officer and "all" or "own"
    end
    SetSubTab(target)
end

function RP.BuildTeamsView(parent)
    state.root = parent

    local tabBar = CreateFrame("Frame", nil, parent)
    tabBar:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    tabBar:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 0)
    tabBar:SetHeight(28)
    state.tabBar = tabBar

    local tabAllBtn = MakeButton(tabBar, "Alle Raid-Teams", 150, 26)
    tabAllBtn:SetPoint("TOPLEFT", tabBar, "TOPLEFT", 0, 0)
    tabAllBtn:SetScript("OnClick", function()
        SetSubTab("all")
    end)
    state.tabAllBtn = tabAllBtn

    local tabOwnBtn = MakeButton(tabBar, "Mein Raid-Team", 150, 26)
    tabOwnBtn:SetPoint("LEFT", tabAllBtn, "RIGHT", 8, 0)
    tabOwnBtn:SetScript("OnClick", function()
        SetSubTab("own")
    end)
    state.tabOwnBtn = tabOwnBtn

    local tabReqsBtn = MakeButton(tabBar, "Raidanforderungen", 150, 26)
    tabReqsBtn:SetPoint("LEFT", tabOwnBtn, "RIGHT", 8, 0)
    tabReqsBtn:SetScript("OnClick", function()
        SetSubTab("reqs")
    end)
    state.tabReqsBtn = tabReqsBtn

    local heading = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    heading:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -2)
    heading:SetText("Raid-Teams")
    heading:SetTextColor(0.87, 0.90, 0.78)
    state.heading = heading

    -- Sub-View: Mein Raid-Team (links Team-Infos + Teamliste, rechts Gildenliste)
    local ownView = CreateFrame("Frame", nil, parent)
    ownView:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -36)
    ownView:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    state.ownView = ownView

    local ownTeamPanel = CreateFrame("Frame", nil, ownView)
    MakePanelBackdrop(ownTeamPanel, 0.09, 0.11, 0.10, 0.95)
    state.ownTeamPanel = ownTeamPanel
    state.ownTeamTitle = ownTeamPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    state.ownTeamTitle:SetPoint("TOPLEFT", ownTeamPanel, "TOPLEFT", 12, -10)
    state.ownTeamTitle:SetTextColor(0.87, 0.90, 0.78)

    local nameLbl = ownTeamPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    nameLbl:SetPoint("TOPLEFT", ownTeamPanel, "TOPLEFT", 12, -34)
    nameLbl:SetText("Name:")
    nameLbl:SetTextColor(0.72, 0.77, 0.63)
    local teamNameBox = CreateFrame("EditBox", "AeternumPlannerTeamNameBox", ownTeamPanel, "InputBoxTemplate")
    teamNameBox:SetHeight(20)
    teamNameBox:SetPoint("LEFT", nameLbl, "RIGHT", 14, 0)
    teamNameBox:SetPoint("RIGHT", ownTeamPanel, "RIGHT", -12, 0)
    teamNameBox:SetAutoFocus(false)
    teamNameBox:SetMaxLetters(30)
    state.teamNameBox = teamNameBox

    local infoLbl = ownTeamPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    infoLbl:SetPoint("TOPLEFT", ownTeamPanel, "TOPLEFT", 12, -58)
    infoLbl:SetText("Info:")
    infoLbl:SetTextColor(0.72, 0.77, 0.63)

    local infoBoxWrap = CreateFrame("Frame", nil, ownTeamPanel)
    infoBoxWrap:SetPoint("TOPLEFT", ownTeamPanel, "TOPLEFT", 12, -74)
    infoBoxWrap:SetPoint("TOPRIGHT", ownTeamPanel, "TOPRIGHT", -12, -74)
    infoBoxWrap:SetHeight(54)
    MakePanelBackdrop(infoBoxWrap, 0.04, 0.05, 0.05, 1)
    infoBoxWrap:EnableMouse(true)

    local teamInfoBox = CreateFrame("EditBox", "AeternumPlannerTeamInfoBox", infoBoxWrap)
    teamInfoBox:SetPoint("TOPLEFT", infoBoxWrap, "TOPLEFT", 6, -5)
    teamInfoBox:SetPoint("BOTTOMRIGHT", infoBoxWrap, "BOTTOMRIGHT", -6, 5)
    teamInfoBox:SetMultiLine(true)
    teamInfoBox:SetAutoFocus(false)
    teamInfoBox:SetMaxLetters(120)
    teamInfoBox:SetFontObject("AeternumGameFontHighlight")
    teamInfoBox:SetJustifyH("LEFT")
    infoBoxWrap:SetScript("OnMouseDown", function()
        teamInfoBox:SetFocus()
    end)
    state.teamInfoBox = teamInfoBox

    local metaFeedback = ownTeamPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    metaFeedback:SetPoint("TOPLEFT", ownTeamPanel, "TOPLEFT", 12, -136)
    metaFeedback:SetTextColor(0.40, 0.90, 0.40)
    metaFeedback:SetText("")
    state.metaFeedback = metaFeedback

    local saveMetaBtn = MakeButton(ownTeamPanel, "Speichern", 90, 22)
    saveMetaBtn:SetPoint("TOPRIGHT", ownTeamPanel, "TOPRIGHT", -12, -132)
    local function SaveMeta()
        teamNameBox:ClearFocus()
        teamInfoBox:ClearFocus()
        if RP.SetTeamMeta and RP.SetTeamMeta(teamNameBox:GetText() or "", teamInfoBox:GetText() or "") then
            metaFeedback:SetTextColor(0.40, 0.90, 0.40)
            metaFeedback:SetText("Gespeichert & synchronisiert")
            if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
                C_Timer.After(3, function()
                    if state.metaFeedback then
                        state.metaFeedback:SetText("")
                    end
                end)
            end
            RefreshOwnView()
        end
    end
    saveMetaBtn:SetScript("OnClick", SaveMeta)
    teamNameBox:SetScript("OnEnterPressed", SaveMeta)
    teamInfoBox:SetScript("OnEnterPressed", SaveMeta)
    teamNameBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    teamInfoBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

    local ownSep = ownTeamPanel:CreateTexture(nil, "ARTWORK")
    ownSep:SetTexture(WHITE)
    ownSep:SetVertexColor(0.29, 0.33, 0.31, 0.70)
    ownSep:SetHeight(ns:PixelSize(ownSep))
    ownSep:SetPoint("TOPLEFT", ownTeamPanel, "TOPLEFT", 10, -160)
    ownSep:SetPoint("TOPRIGHT", ownTeamPanel, "TOPRIGHT", -10, -160)

    local _, ownTeamChild = CreateScrollArea(ownTeamPanel, "AeternumPlannerOwnTeamScroll", -166)
    state.ownTeamChild = ownTeamChild
    state.ownTeamEmpty = ownTeamPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    state.ownTeamEmpty:SetPoint("CENTER", ownTeamPanel, "CENTER", -8, -68)
    state.ownTeamEmpty:SetText("Noch keine Spieler im Team.\nRechts mit + hinzufügen.")

    local guildPanel = CreateFrame("Frame", nil, ownView)
    MakePanelBackdrop(guildPanel, 0.09, 0.11, 0.10, 0.95)
    state.guildPanel = guildPanel
    local guildTitle = guildPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    guildTitle:SetPoint("TOPLEFT", guildPanel, "TOPLEFT", 12, -10)
    guildTitle:SetText("Gildenmitglieder hinzufügen")
    guildTitle:SetTextColor(0.87, 0.90, 0.78)

    local searchBox = CreateFrame("EditBox", "AeternumPlannerTeamSearchBox", guildPanel, "InputBoxTemplate")
    searchBox:SetSize(200, 22)
    searchBox:SetPoint("TOPLEFT", guildPanel, "TOPLEFT", 16, -32)
    searchBox:SetAutoFocus(false)
    searchBox:SetMaxLetters(40)
    local ph = searchBox:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    ph:SetPoint("LEFT", searchBox, "LEFT", 4, 0)
    ph:SetText("Name, Rang...")
    searchBox:SetScript("OnEditFocusGained", function()
        ph:Hide()
    end)
    searchBox:SetScript("OnEditFocusLost", function(self)
        if (self:GetText() or "") == "" then
            ph:Show()
        end
    end)
    searchBox:SetScript("OnTextChanged", function(self)
        local txt = self:GetText() or ""
        ph:SetShown(txt == "")
        state.search = txt
        RefreshOwnView()
    end)
    searchBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    if ns.UI and type(ns.UI.AttachSearchClearButton) == "function" then
        ns.UI:AttachSearchClearButton(searchBox)
    end

    local kaderCheck = CreateFrame("CheckButton", "AeternumPlannerTeamKaderCheck", guildPanel, "UICheckButtonTemplate")
    kaderCheck:SetSize(24, 24)
    kaderCheck:SetPoint("TOPLEFT", guildPanel, "TOPLEFT", 10, -56)
    kaderCheck:SetChecked(state.kaderOnly)
    local kaderLabel = guildPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    kaderLabel:SetPoint("LEFT", kaderCheck, "RIGHT", 2, 0)
    kaderLabel:SetText("Nur Raid-Kader")
    kaderLabel:SetTextColor(0.87, 0.89, 0.83)
    kaderCheck:SetScript("OnClick", function(self)
        state.kaderOnly = self:GetChecked() and true or false
        RefreshOwnView()
    end)

    local lvl60Check = CreateFrame("CheckButton", "AeternumPlannerTeamLvl60Check", guildPanel, "UICheckButtonTemplate")
    lvl60Check:SetSize(24, 24)
    lvl60Check:SetPoint("LEFT", kaderLabel, "RIGHT", 14, 0)
    lvl60Check:SetChecked(state.lvl60Only)
    local lvl60Label = guildPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    lvl60Label:SetPoint("LEFT", lvl60Check, "RIGHT", 2, 0)
    lvl60Label:SetText("Nur Level 60")
    lvl60Label:SetTextColor(0.87, 0.89, 0.83)
    lvl60Check:SetScript("OnClick", function(self)
        state.lvl60Only = self:GetChecked() and true or false
        RefreshOwnView()
    end)

    local _, guildChild = CreateScrollArea(guildPanel, "AeternumPlannerTeamGuildScroll", -84)
    state.guildChild = guildChild
    state.guildEmpty = guildPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    state.guildEmpty:SetPoint("CENTER", guildPanel, "CENTER", -8, -22)
    state.guildEmpty:SetText("Keine passenden Gildenmitglieder.")

    ownView:SetScript("OnSizeChanged", function(self)
        LayoutPanels(self, ownTeamPanel, guildPanel, 0.46)
    end)

    -- Sub-View: Alle Raid-Teams (Leitung, Offiziere, Raid-Leads, Raid-Kader, Gildenbanker)
    local allView = CreateFrame("Frame", nil, parent)
    allView:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -36)
    allView:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    state.allView = allView

    local leadersPanel = CreateFrame("Frame", nil, allView)
    MakePanelBackdrop(leadersPanel, 0.09, 0.11, 0.10, 0.95)
    state.leadersPanel = leadersPanel
    state.leadersTitle = leadersPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    state.leadersTitle:SetPoint("TOPLEFT", leadersPanel, "TOPLEFT", 12, -10)
    state.leadersTitle:SetTextColor(0.87, 0.90, 0.78)
    local _, leadersChild = CreateScrollArea(leadersPanel, "AeternumPlannerTeamLeadersScroll", -34, LEADER_ROW_H)
    state.leadersChild = leadersChild
    state.leadersEmpty = leadersPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    state.leadersEmpty:SetPoint("CENTER", leadersPanel, "CENTER", -8, -6)
    state.leadersEmpty:SetText("Noch keine Raid-Teams\nempfangen.")

    local membersPanel = CreateFrame("Frame", nil, allView)
    MakePanelBackdrop(membersPanel, 0.09, 0.11, 0.10, 0.95)
    state.membersPanel = membersPanel
    state.membersTitle = membersPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    state.membersTitle:SetPoint("TOPLEFT", membersPanel, "TOPLEFT", 12, -10)
    state.membersTitle:SetPoint("TOPRIGHT", membersPanel, "TOPRIGHT", -12, -10)
    state.membersTitle:SetJustifyH("LEFT")
    state.membersTitle:SetWordWrap(false)
    state.membersTitle:SetTextColor(0.87, 0.90, 0.78)
    state.membersSub = membersPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    state.membersSub:SetPoint("TOPLEFT", membersPanel, "TOPLEFT", 12, -28)
    state.membersSub:SetPoint("TOPRIGHT", membersPanel, "TOPRIGHT", -12, -28)
    state.membersSub:SetJustifyH("LEFT")
    state.membersSub:SetWordWrap(false)
    state.membersSub:SetTextColor(0.62, 0.66, 0.58)
    local membersInfoBox = CreateFrame("Frame", nil, membersPanel)
    membersInfoBox:SetPoint("TOPLEFT", membersPanel, "TOPLEFT", 10, -48)
    membersInfoBox:SetPoint("TOPRIGHT", membersPanel, "TOPRIGHT", -10, -48)
    membersInfoBox:SetHeight(48)
    MakePanelBackdrop(membersInfoBox, 0.13, 0.16, 0.14, 0.96)
    local membersInfoLabel = membersInfoBox:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    membersInfoLabel:SetPoint("TOPLEFT", membersInfoBox, "TOPLEFT", 10, -6)
    membersInfoLabel:SetText("Team-Info")
    membersInfoLabel:SetTextColor(1, 0.82, 0.30)
    state.membersInfo = membersInfoBox:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    state.membersInfo:SetPoint("TOPLEFT", membersInfoBox, "TOPLEFT", 10, -21)
    state.membersInfo:SetPoint("TOPRIGHT", membersInfoBox, "TOPRIGHT", -10, -21)
    state.membersInfo:SetJustifyH("LEFT")
    state.membersInfo:SetWordWrap(true)
    state.membersInfo:SetTextColor(0.92, 0.94, 0.88)
    membersInfoBox:Hide()
    state.membersInfoBox = membersInfoBox
    local membersScroll, membersChild = CreateScrollArea(membersPanel, "AeternumPlannerTeamMembersScroll", -50)
    state.membersScroll = membersScroll
    state.membersChild = membersChild
    state.membersEmpty = membersPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    state.membersEmpty:SetPoint("CENTER", membersPanel, "CENTER", -8, -10)
    state.membersEmpty:SetText("Wähle links ein Raid-Team aus.")

    allView:SetScript("OnSizeChanged", function(self)
        LayoutPanels(self, leadersPanel, membersPanel, 0.38)
        if state.tab == "all" and self:IsShown() then
            RefreshAllTeamsView()
        end
    end)

    ownView:Hide()
    allView:Hide()

    -- Sub-View: Raidanforderungen (je Raid-Lead & je Raid, für Raid-Kader lesend)
    local reqsView = CreateFrame("Frame", nil, parent)
    reqsView:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -36)
    reqsView:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    reqsView:Hide()
    state.reqsView = reqsView
    if type(RP.BuildReqsView) == "function" then
        RP.BuildReqsView(reqsView)
    end
end
