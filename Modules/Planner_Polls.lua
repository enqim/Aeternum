local _, ns = ...

-- Terminplaner, Teil 4: Terminabstimmung für Raid-Teams.
-- Sync (Gilden-Addon-Kanal, Nachrichtentyp "POLL"):
--   POLL|P|id|rev|st|leader|ping|title|note|ts1:raid1~ts2:raid2~...   Abstimmung (max. 5 Termine, höchste rev gilt)
--   POLL|V|id|name|role|ans|spec|t                                     Stimme eines Spielers (ans: Y/V/N/-, höchste t gilt)
--   POLL|N|id|ping|leader                                              Erinnerungs-Ping des Raid-Leads
--   POLL|Q                                                             Anfrage nach aktuellem Stand (beim Login)
--
-- Pro Raid-Lead ist immer höchstens eine Abstimmung aktiv (st = "A").
-- Gildenmeister & Offiziere können alle Abstimmungen lesend einsehen.

local RP = ns.Planner
local I = RP.I
local WHITE = I.WHITE
local ROLES = I.ROLES
local ROLE_ORDER = I.ROLE_ORDER
local SetRoleTexture = I.SetRoleTexture
local RoleIconText = I.RoleIconText
local Now = I.Now
local OwnName = I.OwnName
local Clean = I.Clean
local NewId = I.NewId
local DaysInMonth = I.DaysInMonth
local MakeTs = I.MakeTs
local Parts = I.Parts
local DateStr = I.DateStr
local IsLeader = I.IsLeader
local IsOfficerOrGM = I.IsOfficerOrGM
local CanViewTeams = I.CanViewTeams
local DB = I.DB
local MakePanelBackdrop = I.MakePanelBackdrop
local MakeButton = I.MakeButton
local DefaultRole = I.DefaultRole
local MemberDefaultRole = I.MemberDefaultRole
local SetTip = I.SetTip
local QueuePopup = I.QueuePopup
local PrintInfo = I.PrintInfo

local PK = {
    MSG = "POLL",
    MAX_OPTIONS = 5,
    MAX_POLLS = 30,
    MAX_MSG_BYTES = 248,
    TITLE_MAX = 26,
    NOTE_MAX = 40,
    PING_COOLDOWN = 300,
    LOGIN_DELAY = 12,
    REPLY_COOLDOWN = 90,
    PRUNE_DAYS = 14,
    EXPIRE_DAYS = 7,
    FUTURE_TOLERANCE = 300,
    LIST_ROW_H = 50,
}

local PS = {
    selectedId = nil,
    lastReply = {},
    loginSent = false,
    inited = false,
    root = nil,
    listRows = {},
    optionCards = {},
    roleBtns = {},
    createDlg = nil,
    cooldownTicker = nil,
}

-- ---------------------------------------------------------------------------------------------
-- Hilfen (UTF-8, Klassen, Specs, Raidnamen, Berechtigungen)
-- ---------------------------------------------------------------------------------------------

local function TrimUTF8Bytes(str, maxBytes)
    if type(str) ~= "string" then
        return ""
    end
    if not maxBytes or maxBytes <= 0 then
        return ""
    end
    if #str <= maxBytes then
        return str
    end
    local i = maxBytes
    while i > 0 do
        local nextByte = string.byte(str, i + 1)
        if not nextByte or nextByte < 0x80 or nextByte >= 0xC0 then
            break
        end
        i = i - 1
    end
    return str:sub(1, i)
end

local function CleanPollField(text, maxChars)
    local s = Clean(text, maxChars)
    s = s:gsub("[:]", " ")
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    return s
end

local function Polls()
    return DB().polls
end

local function PollMine(pollId)
    local store = DB().pollMine
    local own = OwnName()
    if type(store[own]) ~= "table" then
        store[own] = {}
    end
    if type(store[own][pollId]) ~= "table" then
        store[own][pollId] = {}
    end
    return store[own][pollId]
end

local function Send(body, channel, target)
    if ns.Sync and ns.Sync.Enqueue then
        ns.Sync:Enqueue(PK.MSG .. "|" .. body, channel or "GUILD", target)
    end
end

local function RaidDef(raidKey)
    if type(raidKey) ~= "string" or raidKey == "" then
        return nil
    end
    if ns.Raids and type(ns.Raids.Get) == "function" then
        return ns.Raids:Get(raidKey)
    end
    return nil
end

local function RaidDisplayName(raidKey, withSize)
    local def = RaidDef(raidKey)
    local label = def and (def.de or def.name) or tostring(raidKey or "")
    if withSize and def and def.size then
        return string.format("%s (%d)", label, def.size)
    end
    return label
end

local function IsInTeam(leader, name)
    if type(leader) ~= "string" or leader == "" or type(name) ~= "string" or name == "" then
        return false
    end
    local _, map = RP.GetTeam(leader)
    return type(map) == "table" and map[name] == true
end

local function IsMissingKaderAccess(name)
    if CanViewTeams then
        return not CanViewTeams(name)
    end
    return not IsLeader(name)
end

local function GetAddonSeen(name)
    if ns.Professions and type(ns.Professions.GetAddonLastSeen) == "function" then
        local seen = ns.Professions:GetAddonLastSeen(name)
        return seen ~= nil and seen ~= false
    end
    return false
end

local function GetOwnSpecKey()
    if ns.BiSScore and type(ns.BiSScore.GetPreferredPlayerSpec) == "function" then
        local ok, spec = pcall(ns.BiSScore.GetPreferredPlayerSpec, ns.BiSScore)
        if ok and type(spec) == "string" and spec:match("^[%a_]+$") and #spec <= 16 then
            return spec
        end
    end
    return ""
end

local function GetSpecLabel(specKey)
    if type(specKey) == "string" and specKey ~= "" and ns.BiSScore and type(ns.BiSScore.GetSpecLabel) == "function" then
        return ns.BiSScore:GetSpecLabel(specKey) or ""
    end
    return ""
end

local function GetMemberDetails(name, vote)
    local roster = ns:GetRoster(30)
    local class = roster and roster.class and roster.class[name] or nil
    local classLocal = roster and roster.classLocal and roster.classLocal[name] or nil
    local r, g, b = ns:GetClassColor(class, classLocal, 0.87, 0.89, 0.83)
    local role = (vote and ROLES[vote.r] and vote.r) or MemberDefaultRole(name)
    local specKey = (vote and type(vote.spec) == "string" and vote.spec ~= "" and vote.spec) or nil
    if not specKey and ns.BiSScore and type(ns.BiSScore.GetAllScores) == "function" then
        local all = ns.BiSScore:GetAllScores()
        local rec = type(all) == "table" and all[name] or nil
        if type(rec) == "table" and type(rec.spec) == "string" and rec.spec ~= "" then
            specKey = rec.spec
        end
    end
    return {
        name = name,
        class = class,
        classLocal = classLocal or class or "",
        r = r,
        g = g,
        b = b,
        role = role,
        specKey = specKey or "",
        specLabel = GetSpecLabel(specKey),
        hasAddon = GetAddonSeen(name),
        missingKader = IsMissingKaderAccess(name),
    }
end

local function ColorHex(r, g, b)
    local function Byte(v)
        v = math.max(0, math.min(1, tonumber(v) or 0))
        return math.floor(v * 255 + 0.5)
    end
    return string.format("|cff%02x%02x%02x", Byte(r), Byte(g), Byte(b))
end

local function FormatMemberInline(d, showRoleIcon)
    local parts = {}
    if showRoleIcon and ROLES[d.role] then
        parts[#parts + 1] = RoleIconText(d.role, 12) .. " "
    end
    parts[#parts + 1] = ColorHex(d.r, d.g, d.b) .. d.name .. "|r"
    if d.specLabel ~= "" then
        parts[#parts + 1] = " |cff9aa28e(" .. d.specLabel .. ")|r"
    end
    return table.concat(parts, "")
end

local function CanManagePoll(poll, name)
    return poll ~= nil and poll.st ~= "D" and poll.leader == name and IsLeader(name)
end

local function CanSeePoll(poll, name)
    if not poll or poll.st == "D" or type(name) ~= "string" or name == "" then
        return false
    end
    if poll.leader == name or IsInTeam(poll.leader, name) then
        return true
    end
    return IsOfficerOrGM(name)
end

local function CanVotePoll(poll, name)
    if not poll or poll.st ~= "A" or type(name) ~= "string" or name == "" then
        return false
    end
    return poll.leader == name or IsInTeam(poll.leader, name)
end

local function HasVoted(poll, name)
    local v = poll and poll.votes and poll.votes[name]
    return type(v) == "table" and type(v.a) == "string" and v.a:find("[YVN]") ~= nil
end

local function PollTeamMembers(poll)
    local members = RP.GetTeam(poll.leader)
    local out = {}
    local seen = {}
    for _, n in ipairs(members or {}) do
        if type(n) == "string" and n ~= "" and not seen[n] then
            seen[n] = true
            out[#out + 1] = n
        end
    end
    table.sort(out, function(a, b)
        return ns:LowerUTF8(a) < ns:LowerUTF8(b)
    end)
    return out
end

local function MissingKaderMembers(list)
    local out = {}
    for _, name in ipairs(list or {}) do
        if IsMissingKaderAccess(name) then
            out[#out + 1] = name
        end
    end
    return out
end

local function PollStats(poll)
    local team = PollTeamMembers(poll)
    local teamMap = {}
    for _, name in ipairs(team) do
        teamMap[name] = true
    end
    local votedCount = 0
    local missing = {}
    for _, name in ipairs(team) do
        if HasVoted(poll, name) then
            votedCount = votedCount + 1
        else
            missing[#missing + 1] = name
        end
    end
    return team, teamMap, votedCount, missing
end

local function LatestOptionTs(poll)
    local maxTs = 0
    for _, opt in ipairs(poll.options or {}) do
        local ts = tonumber(opt.ts) or 0
        if ts > maxTs then
            maxTs = ts
        end
    end
    return maxTs
end

local function CountPolls()
    local n = 0
    for _ in pairs(Polls()) do
        n = n + 1
    end
    return n
end

local function GetOwnActivePoll()
    local own = OwnName()
    for _, p in pairs(Polls()) do
        if type(p) == "table" and p.st == "A" and p.leader == own then
            return p
        end
    end
    return nil
end

local function GetOwnPollsByStatus(status)
    local own = OwnName()
    local out = {}
    for _, p in pairs(Polls()) do
        if type(p) == "table" and p.st == status and p.leader == own then
            out[#out + 1] = p
        end
    end
    return out
end

local function NotifyChanged()
    if type(RP.RefreshPollsView) == "function" and PS.root and PS.root:IsVisible() then
        RP.RefreshPollsView()
    end
    if type(RP.RefreshUI) == "function" then
        RP.RefreshUI()
    end
end

-- ---------------------------------------------------------------------------------------------
-- Serialisierung & Sync (POLL|P, POLL|V, POLL|N, POLL|Q)
-- ---------------------------------------------------------------------------------------------

local function EncodeOptions(options)
    local parts = {}
    for _, opt in ipairs(options or {}) do
        local ts = math.floor(tonumber(opt.ts) or 0)
        local key = tostring(opt.raid or ""):gsub("[^%w_]", "")
        if ts > 0 and key ~= "" then
            parts[#parts + 1] = string.format("%d:%s", ts, key)
        end
    end
    return table.concat(parts, "~")
end

local function ParseOptions(optStr)
    local out = {}
    if type(optStr) ~= "string" or optStr == "" then
        return nil
    end
    for piece in optStr:gmatch("[^~]+") do
        if #out >= PK.MAX_OPTIONS then
            return nil
        end
        local tsStr, key = piece:match("^(%d+):([%w_]+)$")
        local ts = tonumber(tsStr)
        if not ts or ts < 1000000000 or ts > 4000000000 or not key or #key > 16 then
            return nil
        end
        out[#out + 1] = { ts = math.floor(ts), raid = key }
    end
    if #out == 0 then
        return nil
    end
    return out
end

local function SerializePoll(p)
    local optStr = EncodeOptions(p.options)
    if optStr == "" then
        return nil
    end
    local title = Clean(p.title or "Terminabstimmung", PK.TITLE_MAX)
    if title == "" then
        title = "Terminabstimmung"
    end
    local note = Clean(p.note or "", PK.NOTE_MAX)
    local rev = math.floor(tonumber(p.rev) or 0)
    local ping = math.floor(tonumber(p.ping) or 0)
    local prefix = string.format("P|%s|%d|%s|%s|%d|", p.id, rev, p.st, p.leader, ping)
    local suffix = "|" .. optStr
    local budget = PK.MAX_MSG_BYTES - #prefix - #suffix - 1 -- 1 Byte Trenner zwischen Titel und Notiz
    if budget < 1 then
        return nil
    end
    if #title > budget then
        title = TrimUTF8Bytes(title, budget)
    end
    local noteBudget = math.max(0, budget - #title)
    if #note > noteBudget then
        note = TrimUTF8Bytes(note, noteBudget)
    end
    local body = prefix .. title .. "|" .. note .. suffix
    if #body + #PK.MSG + 1 > 255 then
        return nil
    end
    return body
end

local function SendPoll(p, channel, target)
    local body = SerializePoll(p)
    if body then
        Send(body, channel, target)
    end
end

local function SendVote(pollId, name, vote, channel, target)
    if type(vote) ~= "table" then
        return
    end
    local spec = (type(vote.spec) == "string" and vote.spec:match("^[%a_]+$") and #vote.spec <= 16) and vote.spec or ""
    local body = string.format("V|%s|%s|%s|%s|%s|%d", pollId, name, vote.r or "D", vote.a or "", spec, math.floor(tonumber(vote.t) or 0))
    if #body + #PK.MSG + 1 <= 255 then
        Send(body, channel, target)
    end
end

local function SendAllPolls(target)
    for _, p in pairs(Polls()) do
        if type(p) == "table" and p.id then
            SendPoll(p, "WHISPER", target)
            if p.st ~= "D" and type(p.votes) == "table" then
                for vname, v in pairs(p.votes) do
                    SendVote(p.id, vname, v, "WHISPER", target)
                end
            end
        end
    end
end

local function ApplyPoll(d)
    if type(d.id) ~= "string" or d.id == "" or #d.id > 16 or not d.id:match("^[%w]+$") then
        return false
    end
    if type(d.rev) ~= "number" or d.rev <= 0 or d.rev > Now() + PK.FUTURE_TOLERANCE then
        return false
    end
    if d.st ~= "A" and d.st ~= "C" and d.st ~= "D" then
        return false
    end
    if type(d.leader) ~= "string" or d.leader == "" or #d.leader > 32 or d.leader:find("[%c|,;~]") then
        return false
    end
    local opts = ParseOptions(d.optStr)
    if not opts then
        return false
    end
    local polls = Polls()
    local old = polls[d.id]
    if old and (tonumber(old.rev) or 0) >= d.rev then
        return false
    end
    -- 1-aktive-Abstimmung-Regel pro Raid-Lead
    if d.st == "A" then
        for otherId, other in pairs(polls) do
            if otherId ~= d.id and type(other) == "table" and other.st == "A" and other.leader == d.leader then
                if (tonumber(other.rev) or 0) > d.rev then
                    return false
                end
                other.st = "D"
            end
        end
    end
    if not old and CountPolls() >= PK.MAX_POLLS then
        -- Erst ältesten Tombstone oder abgelaufenen Poll verdrängen
        local dropId, dropRev = nil, nil
        for oid, op in pairs(polls) do
            if op.st == "D" or LatestOptionTs(op) < Now() - PK.EXPIRE_DAYS * 86400 then
                local r = tonumber(op.rev) or 0
                if not dropId or r < dropRev then
                    dropId, dropRev = oid, r
                end
            end
        end
        if not dropId then
            return false
        end
        polls[dropId] = nil
    end
    local title = Clean(d.title or "", PK.TITLE_MAX)
    if title == "" then
        title = "Terminabstimmung"
    end
    local note = Clean(d.note or "", PK.NOTE_MAX)
    local ping = math.floor(math.max(tonumber(d.ping) or 0, old and tonumber(old.ping) or 0))
    local keepVotes = (old and type(old.votes) == "table") and old.votes or {}
    local keepAdopted = (old and type(old.adopted) == "table") and old.adopted or {}
    -- Falls sich die Optionszahl geändert hätte, unpassende Stimmen entfernen
    if old and type(old.options) == "table" and #old.options ~= #opts then
        keepVotes = {}
    end
    polls[d.id] = {
        id = d.id,
        rev = math.floor(d.rev),
        st = d.st,
        leader = d.leader,
        title = title,
        note = note,
        ping = ping,
        options = opts,
        votes = d.st == "D" and {} or keepVotes,
        adopted = d.st == "D" and {} or keepAdopted,
    }
    return true
end

local function ApplyVote(poll, name, role, ans, spec, t)
    if not poll or poll.st == "D" or type(name) ~= "string" or name == "" or #name > 32 or name:find("[%c|,;~]") then
        return false
    end
    if not ROLES[role] then
        return false
    end
    local nOpts = #(poll.options or {})
    if nOpts <= 0 or type(ans) ~= "string" or #ans ~= nOpts or not ans:match("^[YVN%-]+$") then
        return false
    end
    if type(spec) ~= "string" or (spec ~= "" and (not spec:match("^[%a_]+$") or #spec > 16)) then
        spec = ""
    end
    t = tonumber(t)
    if not t or t <= 0 or t > Now() + PK.FUTURE_TOLERANCE then
        return false
    end
    poll.votes = poll.votes or {}
    local old = poll.votes[name]
    if old and (tonumber(old.t) or 0) >= t then
        return false
    end
    poll.votes[name] = { r = role, a = ans, spec = spec, t = math.floor(t) }
    return true
end

local function OnPollMessage(parts, channel, shortSender, fullSender)
    local op = parts[2]
    local from = (type(ns.ResolveGuildMemberName) == "function" and ns:ResolveGuildMemberName(shortSender)) or shortSender
    local changed = false
    if op == "P" then
        local leader = parts[6]
        if IsLeader(leader) and (channel == "WHISPER" or from == leader) then
            changed = ApplyPoll({
                id = parts[3],
                rev = tonumber(parts[4]),
                st = parts[5],
                leader = leader,
                ping = tonumber(parts[7]) or 0,
                title = parts[8] or "",
                note = parts[9] or "",
                optStr = parts[10] or "",
            })
        end
    elseif op == "V" then
        local poll = Polls()[parts[3] or ""]
        local name = parts[4]
        if poll and poll.st ~= "D" and type(name) == "string" and name ~= "" then
            local okSender
            if channel == "WHISPER" then
                okSender = ns:IsGuildMember(name)
            else
                okSender = (name == from) and (IsInTeam(poll.leader, name) or name == poll.leader)
            end
            if okSender then
                changed = ApplyVote(poll, name, parts[5], parts[6], parts[7] or "", parts[8])
            end
        end
    elseif op == "N" then
        local poll = Polls()[parts[3] or ""]
        local ping = tonumber(parts[4])
        local leader = parts[5]
        if poll and poll.st == "A" and leader == poll.leader and IsLeader(leader)
            and (channel == "WHISPER" or from == leader)
            and ping and ping > (tonumber(poll.ping) or 0) and ping <= Now() + PK.FUTURE_TOLERANCE then
            poll.ping = math.floor(ping)
            changed = true
        end
    elseif op == "Q" then
        if from ~= OwnName() and CountPolls() > 0 and (PS.lastReply[from] or 0) + PK.REPLY_COOLDOWN < Now() then
            PS.lastReply[from] = Now()
            local replyTarget = (type(fullSender) == "string" and fullSender ~= "") and fullSender or from
            local delay = 2 + math.random() * 8
            if ns.Sync and ns.Sync.After then
                ns.Sync:After(delay, function()
                    SendAllPolls(replyTarget)
                end)
            end
        end
    end
    if changed then
        NotifyChanged()
    end
end

if ns.Sync and type(ns.Sync.RegisterHandler) == "function" then
    ns.Sync:RegisterHandler(PK.MSG, OnPollMessage)
end

-- ---------------------------------------------------------------------------------------------
-- Prune, Erinnerungen & öffentliche API für Planner_Core / Planner_UI
-- ---------------------------------------------------------------------------------------------

function RP.PrunePolls()
    local now = Now()
    local pruneCutoff = now - PK.PRUNE_DAYS * 86400
    local expireCutoff = now - PK.EXPIRE_DAYS * 86400
    local polls = Polls()
    for id, p in pairs(polls) do
        if type(p) ~= "table" or type(p.options) ~= "table" or #p.options == 0 then
            polls[id] = nil
        else
            local lastTs = LatestOptionTs(p)
            local rev = tonumber(p.rev) or 0
            if p.st == "D" and rev < pruneCutoff then
                polls[id] = nil
            elseif p.st ~= "D" and lastTs > 0 and lastTs < expireCutoff then
                polls[id] = nil
            end
        end
    end
    local mine = DB().pollMine[OwnName()]
    if type(mine) == "table" then
        for id in pairs(mine) do
            if not polls[id] or polls[id].st == "D" then
                mine[id] = nil
            end
        end
    end
end

function RP.DeferPollReminder(pollId)
    if not pollId then
        return
    end
    local m = PollMine(pollId)
    local defer = (I.K and I.K.REMIND_LATER) or 7200
    m.remindAt = Now() + defer
end

function RP.MutePollReminder(pollId)
    if not pollId then
        return
    end
    PollMine(pollId).muted = true
end

function RP.IsPollPopupStale(pollId)
    local poll = pollId and Polls()[pollId] or nil
    local own = OwnName()
    if not poll or poll.st ~= "A" or own == "" then
        return true
    end
    if not IsInTeam(poll.leader, own) or poll.leader == own then
        return true
    end
    return HasVoted(poll, own)
end

local function PollPopupText(poll)
    local _, _, _, _, teamName = RP.GetTeam(poll.leader)
    local lines = {}
    if teamName and teamName ~= "" then
        lines[#lines + 1] = string.format("%s lädt sein Raid-Team „%s“ zur Terminabstimmung ein.", poll.leader, teamName)
    else
        lines[#lines + 1] = string.format("%s lädt sein Raid-Team zur Terminabstimmung ein.", poll.leader)
    end
    local raidList = {}
    local seenRaid = {}
    for _, opt in ipairs(poll.options or {}) do
        local label = RaidDisplayName(opt.raid, false)
        if not seenRaid[label] then
            seenRaid[label] = true
            raidList[#raidList + 1] = label
        end
    end
    local optWord = (#(poll.options or {}) == 1) and "Termin" or "Termine"
    lines[#lines + 1] = string.format("%d %s zur Auswahl (%s).", #(poll.options or {}), optWord, table.concat(raidList, ", "))
    if poll.note and poll.note ~= "" then
        lines[#lines + 1] = poll.note
    end
    return table.concat(lines, "\n")
end

function RP.CheckPollReminders()
    local own = OwnName()
    if own == "" then
        return
    end
    if type(RP.GetOption) == "function" and not RP.GetOption("invite") then
        return
    end
    local now = Now()
    for id, poll in pairs(Polls()) do
        if type(poll) == "table" and poll.st == "A" and poll.leader ~= own and IsInTeam(poll.leader, own) and not HasVoted(poll, own) then
            local m = PollMine(id)
            local ping = tonumber(poll.ping) or 0
            if ping > (tonumber(m.seenPing) or 0) then
                m.seenPing = ping
                if not m.muted then
                    m.remindAt = nil
                end
            end
            if not m.muted and (not m.remindAt or now >= m.remindAt) then
                QueuePopup({
                    key = "poll:" .. id .. ":" .. tostring(ping),
                    kind = "poll",
                    pollId = id,
                    title = "Terminabstimmung: " .. (poll.title or "Terminabstimmung"),
                    text = PollPopupText(poll),
                })
            end
        end
    end
end

function RP.GetPollBadgeCounts()
    local own = OwnName()
    if own == "" then
        return 0, 0
    end
    local openCnt, unansweredCnt = 0, 0
    for _, poll in pairs(Polls()) do
        if type(poll) == "table" and poll.st == "A" and CanSeePoll(poll, own) then
            openCnt = openCnt + 1
            if poll.leader ~= own and IsInTeam(poll.leader, own) and not HasVoted(poll, own) then
                unansweredCnt = unansweredCnt + 1
            end
        end
    end
    return openCnt, unansweredCnt
end

function RP.SelectPoll(pollId)
    PS.selectedId = pollId
end

function RP.InitPolls()
    if PS.inited then
        return
    end
    PS.inited = true
    local function SendLoginQuery()
        if PS.loginSent then
            return
        end
        PS.loginSent = true
        Send("Q")
    end
    if ns.Sync and type(ns.Sync.After) == "function" then
        ns.Sync:After(PK.LOGIN_DELAY, SendLoginQuery)
    elseif type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(PK.LOGIN_DELAY, SendLoginQuery)
    end
end

-- ---------------------------------------------------------------------------------------------
-- Aktionen (Erstellen, Abstimmen, Erinnern, Beenden, Wieder öffnen, Löschen)
-- ---------------------------------------------------------------------------------------------

local function SetPollStatus(poll, newSt)
    local own = OwnName()
    if not CanManagePoll(poll, own) then
        return false
    end
    if newSt == "A" then
        local active = GetOwnActivePoll()
        if active and active.id ~= poll.id then
            PrintInfo("Du hast bereits eine aktive Terminabstimmung.")
            return false
        end
    end
    poll.st = newSt
    poll.rev = math.max((tonumber(poll.rev) or 0) + 1, Now())
    SendPoll(poll)
    NotifyChanged()
    return true
end

local function PingPoll(poll)
    local own = OwnName()
    if not CanManagePoll(poll, own) or poll.st ~= "A" then
        return false
    end
    local now = Now()
    local lastPing = tonumber(poll.ping) or 0
    if lastPing > 0 and now - lastPing < PK.PING_COOLDOWN then
        local rem = math.ceil((PK.PING_COOLDOWN - (now - lastPing)) / 60)
        PrintInfo(string.format("Erinnerung erst in ca. %d Min. wieder möglich.", math.max(1, rem)))
        return false
    end
    poll.ping = math.max(lastPing + 1, now)
    Send(string.format("N|%s|%d|%s", poll.id, poll.ping, own))
    PrintInfo("Erinnerung an dein Raid-Team gesendet.")
    NotifyChanged()
    return true
end

local function CastVote(poll, optIdx, choice, roleOverride)
    local own = OwnName()
    if not CanVotePoll(poll, own) then
        return false
    end
    local nOpts = #(poll.options or {})
    if optIdx and (optIdx < 1 or optIdx > nOpts) then
        return false
    end
    poll.votes = poll.votes or {}
    local old = poll.votes[own]
    local ans = (old and type(old.a) == "string" and #old.a == nOpts) and old.a or string.rep("-", nOpts)
    local role = roleOverride or (old and ROLES[old.r] and old.r) or DefaultRole() or MemberDefaultRole(own) or "D"
    if not ROLES[role] then
        role = "D"
    end
    if optIdx then
        local cur = ans:sub(optIdx, optIdx)
        local nxt = (cur == choice) and "-" or choice
        ans = ans:sub(1, optIdx - 1) .. nxt .. ans:sub(optIdx + 1)
    end
    local spec = GetOwnSpecKey()
    if spec == "" and old and type(old.spec) == "string" then
        spec = old.spec
    end
    local t = Now()
    if old and (tonumber(old.t) or 0) >= t then
        t = old.t + 1
    end
    poll.votes[own] = { r = role, a = ans, spec = spec, t = t }
    SendVote(poll.id, own, poll.votes[own])
    NotifyChanged()
    return true
end

local function CollectVotesForOption(poll, optIdx)
    local yes, maybe, no = {}, {}, {}
    local counts = {
        Y = { total = 0, T = 0, H = 0, D = 0 },
        V = { total = 0, T = 0, H = 0, D = 0 },
        N = { total = 0, T = 0, H = 0, D = 0 },
    }
    local _, teamMap = PollStats(poll)
    for name, v in pairs(poll.votes or {}) do
        if type(v) == "table" and (teamMap[name] or name == poll.leader) then
            local ch = (type(v.a) == "string") and v.a:sub(optIdx, optIdx) or "-"
            local info = GetMemberDetails(name, v)
            if ch == "Y" then
                yes[#yes + 1] = info
                counts.Y.total = counts.Y.total + 1
                counts.Y[info.role] = (counts.Y[info.role] or 0) + 1
            elseif ch == "V" then
                maybe[#maybe + 1] = info
                counts.V.total = counts.V.total + 1
                counts.V[info.role] = (counts.V[info.role] or 0) + 1
            elseif ch == "N" then
                no[#no + 1] = info
                counts.N.total = counts.N.total + 1
                counts.N[info.role] = (counts.N[info.role] or 0) + 1
            end
        end
    end
    local roleRank = { T = 1, H = 2, D = 3 }
    local function SortList(list)
        table.sort(list, function(a, b)
            local ra, rb = roleRank[a.role] or 9, roleRank[b.role] or 9
            if ra ~= rb then
                return ra < rb
            end
            return ns:LowerUTF8(a.name) < ns:LowerUTF8(b.name)
        end)
    end
    SortList(yes)
    SortList(maybe)
    SortList(no)
    return yes, maybe, no, counts
end

local function AdoptOption(poll, optIdx)
    if not CanManagePoll(poll, OwnName()) or not RP.OpenEditWithPrefill then
        return
    end
    local opt = poll.options and poll.options[optIdx]
    if not opt then
        return
    end
    local yes, maybe = CollectVotesForOption(poll, optIdx)
    local pollVotes = {}
    for _, info in ipairs(yes) do
        pollVotes[#pollVotes + 1] = { name = info.name, role = info.role, st = "Y" }
    end
    for _, info in ipairs(maybe) do
        pollVotes[#pollVotes + 1] = { name = info.name, role = info.role, st = "V" }
    end
    local pollId = poll.id
    RP.OpenEditWithPrefill({
        raidKey = opt.raid,
        raidTitle = RaidDisplayName(opt.raid, false),
        ts = opt.ts,
        note = poll.note or "",
        pollVotes = pollVotes,
        onSaved = function(newRaidId)
            local p = Polls()[pollId]
            if p then
                p.adopted = p.adopted or {}
                p.adopted[optIdx] = newRaidId
            end
            NotifyChanged()
        end,
    })
end

-- ---------------------------------------------------------------------------------------------
-- Erstelldialog (1-5 Termine mit je eigenem Raid, Datum und Uhrzeit)
-- ---------------------------------------------------------------------------------------------

local function CloseCreateDialog()
    if RP.CloseDatePicker then
        RP.CloseDatePicker()
    end
    if PS.createDlg then
        PS.createDlg:Hide()
    end
end

local function MakeTimeStepper(parent, maxValue, stepSize, isEnabledFn)
    local b = MakeButton(parent, "", 42, 24)
    b:SetLook("plain")
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.label:SetTextColor(0.87, 0.89, 0.83)
    b.val = "0"
    b.SetText = function(self, t)
        self.val = tostring(t)
        self.label:SetText(string.format("%02d", tonumber(t) or 0))
    end
    b.GetText = function(self)
        return self.val
    end
    local function Step(delta)
        if isEnabledFn and not isEnabledFn() then
            return
        end
        local n = tonumber(b.val) or 0
        local size = (stepSize > 1 and not (IsShiftKeyDown and IsShiftKeyDown())) and stepSize or 1
        if size > 1 and delta > 0 then
            n = (math.floor(n / size) + 1) * size
        elseif size > 1 then
            n = (math.ceil(n / size) - 1) * size
        else
            n = n + delta
        end
        b:SetText(n % maxValue)
    end
    if RP.HoldRepeat then
        RP.HoldRepeat(b, Step)
    else
        b:SetScript("OnClick", function(_, btn)
            Step(btn == "RightButton" and -1 or 1)
        end)
    end
    b:EnableMouseWheel(true)
    b:SetScript("OnMouseWheel", function(_, delta)
        Step(delta > 0 and 1 or -1)
    end)
    return b
end

local function DefaultRaidKey()
    local list = ns.Raids and ns.Raids.list
    return (type(list) == "table" and list[1] and list[1].key) or "hyjal"
end

local function RaidOptions()
    local out = {}
    for _, raid in ipairs(ns.Raids and ns.Raids.list or {}) do
        local label = (raid.de or raid.name) .. "  |cff9aa28e(" .. tostring(raid.size) .. ")|r"
        out[#out + 1] = { key = raid.key, label = label, r = 1, g = 1, b = 1 }
    end
    return out
end

local function OpenCreatePollDialog()
    local own = OwnName()
    if not IsLeader(own) then
        return
    end
    if GetOwnActivePoll() then
        PrintInfo("Du hast bereits eine aktive Terminabstimmung. Bitte beende oder lösche sie zuerst.")
        return
    end
    local teamList = RP.GetOwnTeam and RP.GetOwnTeam() or {}
    if #teamList == 0 then
        PrintInfo("Dein Raid-Team ist noch leer. Bitte füge zuerst Spieler unter Raid-Teams hinzu.")
        return
    end

    if not PS.createDlg then
        local f = CreateFrame("Frame", "AeternumPlannerPollCreate", UIParent)
        f:SetSize(610, 420)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 50)
        f:SetFrameStrata("DIALOG")
        f:SetFrameLevel(30)
        -- Kein SetToplevel: Dropdown-Popups (Level 60) und DatePicker (Level 80) müssen immer darüber liegen.
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        MakePanelBackdrop(f, 0.06, 0.08, 0.07, 0.98)

        f.title = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
        f.title:SetPoint("TOP", f, "TOP", 0, -14)
        f.title:SetText("Neue Terminabstimmung")
        ns.UI:SetActiveColor(f.title)

        f.warnBox = CreateFrame("Frame", nil, f)
        f.warnBox:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -42)
        f.warnBox:SetPoint("TOPRIGHT", f, "TOPRIGHT", -18, -42)
        f.warnBox:SetHeight(46)
        MakePanelBackdrop(f.warnBox, 0.24, 0.16, 0.06, 0.95)
        f.warnText = f.warnBox:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
        f.warnText:SetPoint("TOPLEFT", f.warnBox, "TOPLEFT", 10, -7)
        f.warnText:SetPoint("BOTTOMRIGHT", f.warnBox, "BOTTOMRIGHT", -10, 7)
        f.warnText:SetJustifyH("LEFT")
        f.warnText:SetJustifyV("MIDDLE")
        f.warnText:SetWordWrap(true)
        f.warnText:SetTextColor(1, 0.72, 0.30)

        f.titleLbl = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        f.titleLbl:SetText("Titel")
        f.titleLbl:SetTextColor(0.72, 0.77, 0.63)
        f.titleBox = RP.MakeInput(f, 260, false, PK.TITLE_MAX)

        f.noteLbl = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        f.noteLbl:SetText("Notiz (optional)")
        f.noteLbl:SetTextColor(0.72, 0.77, 0.63)
        f.noteBox = RP.MakeInput(f, 290, false, PK.NOTE_MAX)

        f.optHeader = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        f.optHeader:SetText("Terminvorschläge (max. 5)")
        f.optHeader:SetTextColor(0.72, 0.77, 0.63)

        f.rows = {}
        f.optCount = 2

        local function LayoutCreateDialog()
            local warnOn = f.warnBox:IsShown()
            local y = warnOn and -98 or -44
            f.titleLbl:ClearAllPoints()
            f.titleLbl:SetPoint("TOPLEFT", f, "TOPLEFT", 20, y)
            f.titleBox:ClearAllPoints()
            f.titleBox:SetPoint("TOPLEFT", f, "TOPLEFT", 20, y - 18)
            f.noteLbl:ClearAllPoints()
            f.noteLbl:SetPoint("TOPLEFT", f, "TOPLEFT", 296, y)
            f.noteBox:ClearAllPoints()
            f.noteBox:SetPoint("TOPLEFT", f, "TOPLEFT", 296, y - 18)

            local optY = y - 54
            f.optHeader:ClearAllPoints()
            f.optHeader:SetPoint("TOPLEFT", f, "TOPLEFT", 20, optY)
            local rowY = optY - 22
            for i = 1, PK.MAX_OPTIONS do
                local r = f.rows[i]
                if i <= f.optCount then
                    r:ClearAllPoints()
                    r:SetPoint("TOPLEFT", f, "TOPLEFT", 18, rowY)
                    r.removeBtn:SetShown(f.optCount > 1)
                    r:Show()
                    rowY = rowY - 34
                else
                    r:Hide()
                end
            end
            f.addBtn:SetShown(f.optCount < PK.MAX_OPTIONS)
            if f.optCount < PK.MAX_OPTIONS then
                f.addBtn:ClearAllPoints()
                f.addBtn:SetPoint("TOPLEFT", f, "TOPLEFT", 20, rowY - 2)
                rowY = rowY - 34
            end
            local totalH = math.ceil(-rowY + 78)
            f:SetHeight(totalH)
        end
        f.Layout = LayoutCreateDialog

        for i = 1, PK.MAX_OPTIONS do
            local r = CreateFrame("Frame", nil, f)
            r:SetSize(574, 28)
            r.num = r:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            r.num:SetPoint("LEFT", r, "LEFT", 2, 0)
            r.num:SetWidth(20)
            r.num:SetText(i .. ".")
            r.num:SetTextColor(0.72, 0.77, 0.63)

            r.raidKey = DefaultRaidKey()
            r.raidDrop = ns.UI:CreateDropdown(r, 210, "Raid wählen", r.raidKey, RaidOptions, function(key)
                r.raidKey = key
            end, true)
            r.raidDrop:SetPoint("LEFT", r.num, "RIGHT", 4, 0)

            r.date = { 2026, 1, 1 }
            r.dateBtn = MakeButton(r, "", 168, 24)
            r.dateBtn:SetLook("plain")
            r.dateBtn:SetPoint("LEFT", r.raidDrop, "RIGHT", 10, 0)
            r.dateBtn.label:SetTextColor(0.87, 0.89, 0.83)
            r.dateBtn:SetScript("OnClick", function()
                if RP.OpenDatePicker then
                    RP.OpenDatePicker(r)
                end
            end)

            r.hour = MakeTimeStepper(r, 24, 1)
            r.hour:SetPoint("LEFT", r.dateBtn, "RIGHT", 10, 0)
            r.colon = r:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
            r.colon:SetPoint("LEFT", r.hour, "RIGHT", 4, 1)
            r.colon:SetText(":")
            r.min = MakeTimeStepper(r, 60, 5)
            r.min:SetPoint("LEFT", r.hour, "RIGHT", 14, 0)

            r.removeBtn = MakeButton(r, "\195\151", 24, 24)
            r.removeBtn:SetLook("plain")
            r.removeBtn:SetPoint("LEFT", r.min, "RIGHT", 10, 0)
            r.removeBtn:SetScript("OnClick", function()
                if f.optCount <= 1 then
                    return
                end
                for j = i, f.optCount - 1 do
                    local dst, src = f.rows[j], f.rows[j + 1]
                    dst.raidKey = src.raidKey
                    dst.raidDrop:SetValue(src.raidKey)
                    dst.date = { src.date[1], src.date[2], src.date[3] }
                    dst.dateBtn.label:SetText(RP.DateText(dst.date))
                    dst.hour:SetText(src.hour:GetText())
                    dst.min:SetText(src.min:GetText())
                end
                f.optCount = f.optCount - 1
                f.error:SetText("")
                LayoutCreateDialog()
            end)
            f.rows[i] = r
        end

        f.addBtn = MakeButton(f, "+ Termin hinzufügen", 164, 24)
        f.addBtn:SetLook("plain")
        f.addBtn:SetScript("OnClick", function()
            if f.optCount >= PK.MAX_OPTIONS then
                return
            end
            local prev = f.rows[f.optCount]
            local nextIdx = f.optCount + 1
            local dst = f.rows[nextIdx]
            dst.raidKey = prev.raidKey or DefaultRaidKey()
            dst.raidDrop:SetValue(dst.raidKey)
            local nextDay = Parts(MakeTs(prev.date[1], prev.date[2], prev.date[3] + 1, 12, 0))
            dst.date = { nextDay.year, nextDay.month, nextDay.day }
            dst.dateBtn.label:SetText(RP.DateText(dst.date))
            dst.hour:SetText(prev.hour:GetText())
            dst.min:SetText(prev.min:GetText())
            f.optCount = nextIdx
            f.error:SetText("")
            LayoutCreateDialog()
        end)

        f.error = f:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
        f.error:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 20, 50)
        f.error:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -20, 50)
        f.error:SetJustifyH("LEFT")
        f.error:SetTextColor(0.90, 0.45, 0.40)

        f.saveBtn = MakeButton(f, "Abstimmung starten", 160, 28)
        f.saveBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 20, 14)
        f.saveBtn:SetScript("OnClick", function()
            local me = OwnName()
            if not IsLeader(me) then
                f.error:SetText("Keine Berechtigung.")
                return
            end
            if GetOwnActivePoll() then
                f.error:SetText("Es läuft bereits eine aktive Abstimmung.")
                return
            end
            local team = RP.GetOwnTeam and RP.GetOwnTeam() or {}
            if #team == 0 then
                f.error:SetText("Dein Raid-Team ist leer.")
                return
            end
            local title = CleanPollField(f.titleBox:GetText(), PK.TITLE_MAX)
            if title == "" then
                title = "Terminabstimmung"
            end
            local note = CleanPollField(f.noteBox:GetText(), PK.NOTE_MAX)
            local now = Now()
            local opts = {}
            local seen = {}
            for i = 1, f.optCount do
                local r = f.rows[i]
                local key = r.raidKey
                if not key or key == "" then
                    f.error:SetText(string.format("Bitte bei Termin %d einen Raid wählen.", i))
                    return
                end
                local y, m, d = r.date[1], r.date[2], r.date[3]
                local h, mi = tonumber(r.hour:GetText()), tonumber(r.min:GetText())
                if not (y and m and d and h and mi) or m < 1 or m > 12 or d < 1 or d > DaysInMonth(y, m) or h > 23 or mi > 59 then
                    f.error:SetText(string.format("Datum oder Uhrzeit bei Termin %d ist ungültig.", i))
                    return
                end
                local ts = MakeTs(y, m, d, h, mi)
                if ts <= now then
                    f.error:SetText(string.format("Termin %d muss in der Zukunft liegen.", i))
                    return
                end
                local dupKey = tostring(ts) .. ":" .. tostring(key)
                if seen[dupKey] then
                    f.error:SetText(string.format("Termin %d ist doppelt eingetragen.", i))
                    return
                end
                seen[dupKey] = true
                opts[#opts + 1] = { ts = ts, raid = key }
            end
            table.sort(opts, function(a, b)
                if a.ts ~= b.ts then
                    return a.ts < b.ts
                end
                return a.raid < b.raid
            end)
            -- Vorherige beendete eigene Abstimmungen als gelöscht markieren (damit nur eine Abstimmung steht)
            for _, old in ipairs(GetOwnPollsByStatus("C")) do
                old.st = "D"
                old.rev = math.max((tonumber(old.rev) or 0) + 1, now)
                SendPoll(old)
            end
            local pollId = NewId()
            local optStr = EncodeOptions(opts)
            local ok = ApplyPoll({
                id = pollId,
                rev = now,
                st = "A",
                leader = me,
                ping = 0,
                title = title,
                note = note,
                optStr = optStr,
            })
            if not ok then
                f.error:SetText("Abstimmung konnte nicht angelegt werden.")
                return
            end
            local poll = Polls()[pollId]
            if poll then
                SendPoll(poll)
            end
            PS.selectedId = pollId
            CloseCreateDialog()
            NotifyChanged()
            PrintInfo("Terminabstimmung erstellt und an die Gilde gesendet.")
        end)

        f.cancelBtn = MakeButton(f, "Abbrechen", 120, 28)
        f.cancelBtn:SetLook("plain")
        f.cancelBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -20, 14)
        f.cancelBtn:SetScript("OnClick", CloseCreateDialog)
        f:SetScript("OnHide", function()
            if RP.CloseDatePicker then
                RP.CloseDatePicker()
            end
        end)
        f:Hide()
        PS.createDlg = f
    end

    local f = PS.createDlg
    f.error:SetText("")
    f.titleBox:SetText("Terminabstimmung")
    f.noteBox:SetText("")
    local missing = MissingKaderMembers(teamList)
    if #missing > 0 then
        local shown = {}
        for i = 1, math.min(5, #missing) do
            shown[i] = missing[i]
        end
        local suffix = (#missing > 5) and string.format(" (+%d weitere)", #missing - 5) or ""
        f.warnText:SetText(string.format("Hinweis: %s%s %s nicht den Rang „Raid-Kader“ und %s diese Abstimmung nicht sehen. Bei Bedarf auf „Raid-Kader“ befördern.",
            table.concat(shown, ", "), suffix, (#missing == 1) and "hat" or "haben", (#missing == 1) and "kann" or "können"))
        f.warnBox:Show()
    else
        f.warnBox:Hide()
    end

    local defKey = DefaultRaidKey()
    local now = Now()
    f.optCount = 2
    for i = 1, PK.MAX_OPTIONS do
        local r = f.rows[i]
        local dt = Parts(now + i * 86400)
        r.raidKey = defKey
        r.raidDrop:SetValue(defKey)
        r.date = { dt.year, dt.month, dt.day }
        r.dateBtn.label:SetText(RP.DateText(r.date))
        r.hour:SetText("20")
        r.min:SetText("00")
    end
    f.Layout()
    f:Show()
end

-- ---------------------------------------------------------------------------------------------
-- Hauptansicht (links Liste, rechts Details + Terminkarten)
-- ---------------------------------------------------------------------------------------------

local function VisiblePolls()
    local own = OwnName()
    local out = {}
    for _, p in pairs(Polls()) do
        if type(p) == "table" and CanSeePoll(p, own) then
            out[#out + 1] = p
        end
    end
    local function Priority(p)
        if p.st == "A" and p.leader == own then
            return 1
        elseif p.st == "A" and IsInTeam(p.leader, own) and not HasVoted(p, own) then
            return 2
        elseif p.st == "A" then
            return 3
        end
        return 4
    end
    table.sort(out, function(a, b)
        local pa, pb = Priority(a), Priority(b)
        if pa ~= pb then
            return pa < pb
        end
        return (tonumber(a.rev) or 0) > (tonumber(b.rev) or 0)
    end)
    return out
end

local function LayoutPanels()
    if not PS.body or not PS.listPanel or not PS.detailPanel then
        return
    end
    local w = PS.body:GetWidth() or 0
    if w < 120 then
        return
    end
    local gap = 10
    local leftW = math.max(210, math.min(280, math.floor((w - gap) * 0.30)))
    PS.listPanel:ClearAllPoints()
    PS.listPanel:SetPoint("TOPLEFT", PS.body, "TOPLEFT", 0, 0)
    PS.listPanel:SetPoint("BOTTOMLEFT", PS.body, "BOTTOMLEFT", 0, 0)
    PS.listPanel:SetWidth(leftW)
    PS.detailPanel:ClearAllPoints()
    PS.detailPanel:SetPoint("TOPLEFT", PS.listPanel, "TOPRIGHT", gap, 0)
    PS.detailPanel:SetPoint("BOTTOMRIGHT", PS.body, "BOTTOMRIGHT", 0, 0)
end

local function GetListRow(idx)
    local row = PS.listRows[idx]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, PS.listChild)
    row:SetHeight(PK.LIST_ROW_H)
    row:SetPoint("TOPLEFT", PS.listChild, "TOPLEFT", 0, -(idx - 1) * PK.LIST_ROW_H)
    row:SetPoint("TOPRIGHT", PS.listChild, "TOPRIGHT", 0, -(idx - 1) * PK.LIST_ROW_H)

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetTexture(WHITE)
    row.bg:SetAllPoints(row)
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(0.66, 0.70, 0.58, 0.14)
    hl:SetAllPoints(row)
    row.sep = row:CreateTexture(nil, "ARTWORK")
    row.sep:SetTexture(WHITE)
    row.sep:SetVertexColor(0.29, 0.33, 0.31, 0.45)
    row.sep:SetHeight(ns:PixelSize(row.sep))
    row.sep:SetPoint("BOTTOMLEFT")
    row.sep:SetPoint("BOTTOMRIGHT")

    row.badge = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.badge:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -7)
    row.badge:SetJustifyH("RIGHT")

    row.title = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -6)
    row.title:SetPoint("RIGHT", row.badge, "LEFT", -6, 0)
    row.title:SetJustifyH("LEFT")
    row.title:SetWordWrap(false)

    row.count = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.count:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -8, 7)
    row.count:SetJustifyH("RIGHT")
    row.count:SetTextColor(0.68, 0.72, 0.62)

    row.sub = row:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    row.sub:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 7)
    row.sub:SetPoint("RIGHT", row.count, "LEFT", -6, 0)
    row.sub:SetJustifyH("LEFT")
    row.sub:SetWordWrap(false)

    PS.listRows[idx] = row
    return row
end

local function SetChoiceButtonLook(btn, kind, selected)
    if selected then
        if kind == "Y" then
            btn.bg:SetVertexColor(0.18, 0.36, 0.20, 1)
            btn.bottomBorder:SetHeight(2)
            btn.bottomBorder:SetVertexColor(0.42, 0.85, 0.45, 1)
            btn.label:SetTextColor(0.75, 1, 0.75)
        elseif kind == "V" then
            btn.bg:SetVertexColor(0.36, 0.31, 0.14, 1)
            btn.bottomBorder:SetHeight(2)
            btn.bottomBorder:SetVertexColor(0.95, 0.78, 0.30, 1)
            btn.label:SetTextColor(1, 0.88, 0.45)
        else
            btn.bg:SetVertexColor(0.36, 0.18, 0.18, 1)
            btn.bottomBorder:SetHeight(2)
            btn.bottomBorder:SetVertexColor(0.90, 0.40, 0.38, 1)
            btn.label:SetTextColor(1, 0.65, 0.62)
        end
    else
        btn:SetLook("plain")
        btn.label:SetTextColor(0.72, 0.75, 0.68)
    end
end

local function GetOptionCard(idx)
    local c = PS.optionCards[idx]
    if c then
        return c
    end
    c = CreateFrame("Frame", nil, PS.optChild)
    c:EnableMouse(true)
    MakePanelBackdrop(c, 0.11, 0.14, 0.13, 0.96)

    c.accent = c:CreateTexture(nil, "OVERLAY")
    c.accent:SetTexture(WHITE)
    c.accent:SetWidth(3)
    c.accent:SetPoint("TOPLEFT", c, "TOPLEFT", 1, -1)
    c.accent:SetPoint("BOTTOMLEFT", c, "BOTTOMLEFT", 1, 1)

    c.header = c:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    c.header:SetPoint("TOPLEFT", c, "TOPLEFT", 12, -9)
    c.header:SetJustifyH("LEFT")
    c.header:SetWordWrap(false)
    c.header:SetTextColor(0.95, 0.96, 0.91)

    c.voteY = MakeButton(c, "Ja", 44, 22)
    c.voteV = MakeButton(c, "Vorl.", 48, 22)
    c.voteN = MakeButton(c, "Nein", 48, 22)
    c.voteN:SetPoint("TOPRIGHT", c, "TOPRIGHT", -10, -7)
    c.voteV:SetPoint("RIGHT", c.voteN, "LEFT", -4, 0)
    c.voteY:SetPoint("RIGHT", c.voteV, "LEFT", -4, 0)
    c.voteY.label:SetFontObject("AeternumGameFontNormalSmall")
    c.voteV.label:SetFontObject("AeternumGameFontNormalSmall")
    c.voteN.label:SetFontObject("AeternumGameFontNormalSmall")

    c.adoptBtn = MakeButton(c, "In Planer übernehmen", 156, 22)
    c.adoptBtn.label:SetFontObject("AeternumGameFontNormalSmall")

    c.counts = c:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    c.counts:SetPoint("TOPLEFT", c, "TOPLEFT", 12, -31)
    c.counts:SetPoint("TOPRIGHT", c, "TOPRIGHT", -12, -31)
    c.counts:SetJustifyH("LEFT")
    c.counts:SetWordWrap(false)

    c.yesList = c:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    c.yesList:SetPoint("TOPLEFT", c, "TOPLEFT", 12, -50)
    c.yesList:SetPoint("TOPRIGHT", c, "TOPRIGHT", -12, -50)
    c.yesList:SetJustifyH("LEFT")
    c.yesList:SetWordWrap(true)

    c.maybeList = c:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    c.maybeList:SetJustifyH("LEFT")
    c.maybeList:SetWordWrap(true)

    PS.optionCards[idx] = c
    return c
end

local function ShowOptionTooltip(owner, poll, optIdx, yes, maybe, no, missing)
    if not GameTooltip then
        return
    end
    local opt = poll.options and poll.options[optIdx]
    if not opt then
        return
    end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine(string.format("%d. %s", optIdx, RaidDisplayName(opt.raid, true)), 1, 0.82, 0.30)
    GameTooltip:AddLine(DateStr(opt.ts), 0.87, 0.89, 0.83)

    local function AddGroup(heading, list, hr, hg, hb)
        if #list == 0 then
            return
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(string.format("%s (%d):", heading, #list), hr, hg, hb)
        for _, info in ipairs(list) do
            local left = RoleIconText(info.role, 12) .. " " .. info.name
            local rightParts = {}
            if info.classLocal ~= "" then
                rightParts[#rightParts + 1] = info.classLocal
            end
            if info.specLabel ~= "" then
                rightParts[#rightParts + 1] = info.specLabel
            end
            GameTooltip:AddDoubleLine(left, table.concat(rightParts, " · "), info.r, info.g, info.b, 0.72, 0.76, 0.68)
        end
    end
    AddGroup("Ja", yes, 0.45, 0.90, 0.48)
    AddGroup("Vorläufig", maybe, 0.95, 0.80, 0.32)
    AddGroup("Nein", no, 0.90, 0.45, 0.42)

    if #missing > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(string.format("Noch ohne Antwort (%d):", #missing), 0.66, 0.70, 0.58)
        local names = {}
        for _, name in ipairs(missing) do
            local d = GetMemberDetails(name, nil)
            local tag = ""
            if d.missingKader then
                tag = " |cffff9933(kein Kader)|r"
            elseif not d.hasAddon then
                tag = " |cff888888(kein Addon)|r"
            end
            names[#names + 1] = ColorHex(d.r, d.g, d.b) .. name .. "|r" .. tag
        end
        GameTooltip:AddLine(table.concat(names, ", "), 0.85, 0.87, 0.82, true)
    end
    GameTooltip:Show()
end

local function RefreshDetail(poll)
    local own = OwnName()
    local manage = CanManagePoll(poll, own)
    local voteAllowed = CanVotePoll(poll, own)
    local header = PS.detailHeader
    if not poll then
        header:Hide()
        PS.roleBar:Hide()
        PS.optScroll:Hide()
        PS.footer:Hide()
        PS.detailEmpty:Show()
        return
    end
    PS.detailEmpty:Hide()
    header:Show()
    PS.optScroll:Show()
    PS.footer:Show()

    local team, _, votedCount, missing = PollStats(poll)
    local _, _, _, teamName = RP.GetTeam(poll.leader)
    local ld = GetMemberDetails(poll.leader, nil)
    PS.detTitle:SetText(poll.title or "Terminabstimmung")
    if poll.st == "A" then
        if manage or IsInTeam(poll.leader, own) then
            PS.detBadge:SetText("|cff6ee675Offen|r")
        else
            PS.detBadge:SetText("|cffa6ad94Offen · Nur Lesen|r")
        end
    else
        PS.detBadge:SetText("|cff9aa28eBeendet|r")
    end

    local metaParts = {
        "Raid-Lead: " .. ColorHex(ld.r, ld.g, ld.b) .. poll.leader .. "|r",
        string.format("Team: %s (%d)", (teamName and teamName ~= "") and teamName or poll.leader, #team),
        string.format("Abgestimmt: %d/%d", votedCount, #team),
    }
    PS.detMeta:SetText(table.concat(metaParts, "  \194\183  "))
    if poll.note and poll.note ~= "" then
        PS.detNote:SetText("Notiz: " .. poll.note)
        PS.detNote:Show()
        header:SetHeight(manage and 88 or 62)
    else
        PS.detNote:SetText("")
        PS.detNote:Hide()
        header:SetHeight(manage and 72 or 46)
    end

    PS.actionBar:SetShown(manage)
    if manage then
        local isOpen = poll.st == "A"
        PS.pingBtn:SetShown(isOpen)
        PS.closeBtn:SetShown(isOpen)
        PS.reopenBtn:SetShown(not isOpen)
        if isOpen then
            local rem = PK.PING_COOLDOWN - (Now() - (tonumber(poll.ping) or 0))
            if (tonumber(poll.ping) or 0) > 0 and rem > 0 then
                PS.pingBtn.label:SetText(string.format("Erinnern (%dm)", math.max(1, math.ceil(rem / 60))))
                PS.pingBtn:SetAlpha(0.6)
            else
                PS.pingBtn.label:SetText("Team erinnern")
                PS.pingBtn:SetAlpha(1)
            end
        else
            local otherActive = GetOwnActivePoll()
            PS.reopenBtn:SetAlpha((otherActive and otherActive.id ~= poll.id) and 0.45 or 1)
        end
    end

    -- Rollen-Leiste für abstimmungsberechtigte Spieler
    PS.roleBar:SetShown(voteAllowed)
    local myVote = poll.votes and poll.votes[own] or nil
    local myRole = (myVote and ROLES[myVote.r] and myVote.r) or DefaultRole() or MemberDefaultRole(own) or "D"
    if voteAllowed then
        PS.roleBar:ClearAllPoints()
        PS.roleBar:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -4)
        PS.roleBar:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -4)
        for _, role in ipairs(ROLE_ORDER) do
            local b = PS.roleBtns[role]
            b:SetLook(myRole == role and "active" or "plain")
            b:SetScript("OnClick", function()
                CastVote(poll, nil, nil, role)
            end)
        end
        local ownSpec = GetSpecLabel(GetOwnSpecKey())
        if ownSpec ~= "" then
            PS.roleSpec:SetText("Erkannte Skillung: " .. ownSpec)
        else
            PS.roleSpec:SetText("")
        end
    end

    -- Footer: fehlende Antworten + Nicht-Raid-Kader-Warnung
    local missingKader = MissingKaderMembers(team)
    local footerLines = {}
    if #missing > 0 then
        local shown = {}
        for i = 1, math.min(8, #missing) do
            local d = GetMemberDetails(missing[i], nil)
            shown[i] = ColorHex(d.r, d.g, d.b) .. missing[i] .. "|r"
        end
        local more = (#missing > 8) and string.format(" (+%d weitere)", #missing - 8) or ""
        footerLines[#footerLines + 1] = string.format("|cffa6ad94Noch ohne Antwort (%d):|r %s%s", #missing, table.concat(shown, ", "), more)
    else
        footerLines[#footerLines + 1] = "|cff6ee675Alle Team-Mitglieder haben abgestimmt.|r"
    end
    if #missingKader > 0 then
        footerLines[#footerLines + 1] = string.format("|cffff9933Hinweis: %d Team-Mitglied%s (%s) %s nicht den Rang „Raid-Kader“ und %s diese Abstimmung nicht sehen.|r",
            #missingKader, (#missingKader == 1) and "" or "er", table.concat(missingKader, ", "),
            (#missingKader == 1) and "hat" or "haben", (#missingKader == 1) and "kann" or "können")
    end
    PS.footerText:SetText(table.concat(footerLines, "\n"))
    local fh = math.max(30, math.ceil((tonumber(PS.footerText:GetStringHeight()) or 14) + 12))
    PS.footer:SetHeight(fh)
    PS.footer:EnableMouse(#missing > 0 or #missingKader > 0)
    PS.footer:SetScript("OnEnter", (#missing > 0 or #missingKader > 0) and function(self)
        if not GameTooltip then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:ClearLines()
        if #missing > 0 then
            GameTooltip:AddLine(string.format("Noch ohne Antwort (%d)", #missing), 1, 0.82, 0.30)
            local items = {}
            for _, name in ipairs(missing) do
                local d = GetMemberDetails(name, nil)
                local tag = d.missingKader and " |cffff9933(kein Kader)|r" or (not d.hasAddon and " |cff888888(kein Addon)|r" or "")
                items[#items + 1] = ColorHex(d.r, d.g, d.b) .. name .. "|r" .. tag
            end
            GameTooltip:AddLine(table.concat(items, ", "), 0.90, 0.92, 0.86, true)
        end
        if #missingKader > 0 then
            if #missing > 0 then
                GameTooltip:AddLine(" ")
            end
            GameTooltip:AddLine("Nicht Rang „Raid-Kader“", 1, 0.65, 0.20)
            GameTooltip:AddLine("Diese Spieler können Raid-Teams und Terminabstimmungen nicht sehen. Bei Bedarf auf „Raid-Kader“ befördern.", 0.90, 0.92, 0.86, true)
        end
        GameTooltip:Show()
    end or nil)
    PS.footer:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    PS.optScroll:ClearAllPoints()
    if voteAllowed then
        PS.optScroll:SetPoint("TOPLEFT", PS.roleBar, "BOTTOMLEFT", 0, -6)
    else
        PS.optScroll:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -6)
    end
    PS.optScroll:SetPoint("BOTTOMRIGHT", PS.footer, "TOPRIGHT", -24, 6)

    -- Beste Option bestimmen (meiste Ja-Zusagen)
    local bestYes = 0
    local optData = {}
    for idx = 1, #(poll.options or {}) do
        local yes, maybe, no, cnt = CollectVotesForOption(poll, idx)
        optData[idx] = { yes = yes, maybe = maybe, no = no, cnt = cnt }
        if cnt.Y.total > bestYes then
            bestYes = cnt.Y.total
        end
    end

    local cardW = math.max(300, (PS.optScroll:GetWidth() or 520) - 4)
    PS.optChild:SetWidth(cardW)
    local y = 0
    for idx, opt in ipairs(poll.options or {}) do
        local c = GetOptionCard(idx)
        local d = optData[idx]
        local isBest = bestYes > 0 and d.cnt.Y.total == bestYes
        c.accent:SetVertexColor(isBest and 0.45 or 0.30, isBest and 0.88 or 0.36, isBest and 0.48 or 0.33, isBest and 1 or 0.8)

        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", PS.optChild, "TOPLEFT", 0, -y)
        c:SetWidth(cardW)

        c.header:SetText(string.format("%d. %s  \194\183  %s", idx, RaidDisplayName(opt.raid, true), DateStr(opt.ts)))
        local rightPad = -12
        if manage then
            c.adoptBtn:Show()
            c.adoptBtn:ClearAllPoints()
            c.adoptBtn:SetPoint("TOPRIGHT", c, "TOPRIGHT", -10, -7)
            local adopted = poll.adopted and poll.adopted[idx] ~= nil
            c.adoptBtn.label:SetText(adopted and "Bereits übernommen" or "In Planer übernehmen")
            c.adoptBtn:SetLook(adopted and "plain" or "action")
            c.adoptBtn:SetScript("OnClick", function()
                AdoptOption(poll, idx)
            end)
            rightPad = -176
        else
            c.adoptBtn:Hide()
        end

        if voteAllowed then
            local myCh = (myVote and type(myVote.a) == "string") and myVote.a:sub(idx, idx) or "-"
            c.voteY:Show(); c.voteV:Show(); c.voteN:Show()
            c.voteN:ClearAllPoints()
            if manage then
                c.voteN:SetPoint("RIGHT", c.adoptBtn, "LEFT", -8, 0)
                rightPad = -332
            else
                c.voteN:SetPoint("TOPRIGHT", c, "TOPRIGHT", -10, -7)
                rightPad = -166
            end
            SetChoiceButtonLook(c.voteY, "Y", myCh == "Y")
            SetChoiceButtonLook(c.voteV, "V", myCh == "V")
            SetChoiceButtonLook(c.voteN, "N", myCh == "N")
            c.voteY:SetScript("OnClick", function() CastVote(poll, idx, "Y", myRole) end)
            c.voteV:SetScript("OnClick", function() CastVote(poll, idx, "V", myRole) end)
            c.voteN:SetScript("OnClick", function() CastVote(poll, idx, "N", myRole) end)
        else
            c.voteY:Hide(); c.voteV:Hide(); c.voteN:Hide()
        end
        c.header:ClearAllPoints()
        c.header:SetPoint("TOPLEFT", c, "TOPLEFT", 12, -9)
        c.header:SetPoint("RIGHT", c, "TOPRIGHT", rightPad, -9)

        c.counts:SetText(string.format(
            "|cff6ee675Ja: %d|r  (%s %d  %s %d  %s %d)   |cff888888|||r   |cfff0c846Vorl.: %d|r  (%d/%d/%d)   |cff888888|||r   |cffe66c6cNein: %d|r",
            d.cnt.Y.total,
            RoleIconText("T", 12), d.cnt.Y.T,
            RoleIconText("H", 12), d.cnt.Y.H,
            RoleIconText("D", 12), d.cnt.Y.D,
            d.cnt.V.total, d.cnt.V.T, d.cnt.V.H, d.cnt.V.D,
            d.cnt.N.total
        ))

        if #d.yes > 0 then
            local parts = {}
            for _, info in ipairs(d.yes) do
                parts[#parts + 1] = FormatMemberInline(info, true)
            end
            c.yesList:SetText("|cff6ee675Ja:|r " .. table.concat(parts, ", "))
        else
            c.yesList:SetText("|cff7a8074Noch keine festen Zusagen.|r")
        end

        local curY = 50 + math.max(14, math.ceil(tonumber(c.yesList:GetStringHeight()) or 14))
        if #d.maybe > 0 then
            local parts = {}
            for _, info in ipairs(d.maybe) do
                parts[#parts + 1] = FormatMemberInline(info, true)
            end
            c.maybeList:ClearAllPoints()
            c.maybeList:SetPoint("TOPLEFT", c, "TOPLEFT", 12, -(curY + 4))
            c.maybeList:SetPoint("TOPRIGHT", c, "TOPRIGHT", -12, -(curY + 4))
            c.maybeList:SetText("|cfff0c846Vorläufig:|r " .. table.concat(parts, ", "))
            c.maybeList:Show()
            curY = curY + 4 + math.max(14, math.ceil(tonumber(c.maybeList:GetStringHeight()) or 14))
        else
            c.maybeList:Hide()
        end

        local cardH = math.max(82, curY + 10)
        c:SetHeight(cardH)
        c:SetScript("OnEnter", function(self)
            ShowOptionTooltip(self, poll, idx, d.yes, d.maybe, d.no, missing)
        end)
        c:SetScript("OnLeave", function()
            if GameTooltip then
                GameTooltip:Hide()
            end
        end)
        c:Show()
        y = y + cardH + 8
    end
    for i = #(poll.options or {}) + 1, #PS.optionCards do
        PS.optionCards[i]:Hide()
    end
    PS.optChild:SetHeight(math.max(1, y))
end

function RP.RefreshPollsView()
    if not PS.root then
        return
    end
    local own = OwnName()
    local allowed = (CanViewTeams and CanViewTeams(own)) or IsLeader(own)
    if not allowed then
        return
    end
    LayoutPanels()

    local isLead = IsLeader(own)
    PS.newPollBtn:SetShown(isLead)
    if isLead then
        local active = GetOwnActivePoll()
        local ownTeam = RP.GetOwnTeam and RP.GetOwnTeam() or {}
        local canCreate = (active == nil) and (#ownTeam > 0)
        PS.newPollBtn:SetAlpha(canCreate and 1 or 0.45)
        PS.newPollBtn:SetScript("OnEnter", function(self)
            if not GameTooltip then
                return
            end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Neue Terminabstimmung", 1, 0.82, 0.30)
            if active then
                GameTooltip:AddLine("Du hast bereits eine aktive Abstimmung. Beende oder lösche sie zuerst.", 0.90, 0.72, 0.35, true)
            elseif #ownTeam == 0 then
                GameTooltip:AddLine("Dein Raid-Team ist noch leer. Bitte zuerst Spieler unter Raid-Teams hinzufügen.", 0.90, 0.72, 0.35, true)
            else
                GameTooltip:AddLine("Erstellt eine Terminsuche (max. 5 Termine mit je eigenem Raid) für dein Raid-Team.", 0.90, 0.92, 0.86, true)
            end
            GameTooltip:Show()
        end)
        PS.newPollBtn:SetScript("OnLeave", function()
            if GameTooltip then
                GameTooltip:Hide()
            end
        end)
    end

    local list = VisiblePolls()
    PS.listTitle:SetText(string.format("Abstimmungen (%d)", #list))

    local selected = nil
    for _, p in ipairs(list) do
        if p.id == PS.selectedId then
            selected = p
            break
        end
    end
    if not selected and #list > 0 then
        selected = list[1]
        PS.selectedId = selected.id
    elseif not selected then
        PS.selectedId = nil
    end

    for i, p in ipairs(list) do
        local row = GetListRow(i)
        local team, _, votedCount = PollStats(p)
        local _, _, _, teamName = RP.GetTeam(p.leader)
        local ld = GetMemberDetails(p.leader, nil)
        row.title:SetText(p.title or "Terminabstimmung")
        row.title:SetTextColor(0.93, 0.94, 0.89)
        local subLabel = (teamName and teamName ~= "") and (p.leader .. " \194\183 " .. teamName) or p.leader
        row.sub:SetText(ColorHex(ld.r, ld.g, ld.b) .. subLabel .. "|r")
        row.count:SetText(string.format("%d/%d", votedCount, #team))
        if p.st == "A" then
            if p.leader ~= own and IsInTeam(p.leader, own) and not HasVoted(p, own) then
                row.badge:SetText("|cffffd14dAbstimmen!|r")
            elseif p.leader == own or IsInTeam(p.leader, own) then
                row.badge:SetText("|cff6ee675Offen|r")
            else
                row.badge:SetText("|cffa6ad94Nur Lesen|r")
            end
        else
            row.badge:SetText("|cff9aa28eBeendet|r")
        end
        if p.id == PS.selectedId then
            row.bg:SetVertexColor(0.46, 0.53, 0.47, 0.35)
        else
            row.bg:SetVertexColor(1, 1, 1, (i % 2 == 0) and 0.03 or 0)
        end
        row:SetScript("OnClick", function()
            PS.selectedId = p.id
            RP.RefreshPollsView()
        end)
        row:Show()
    end
    for i = #list + 1, #PS.listRows do
        PS.listRows[i]:Hide()
    end
    PS.listChild:SetHeight(math.max(1, #list * PK.LIST_ROW_H))
    PS.listEmpty:SetShown(#list == 0)

    RefreshDetail(selected)
end

function RP.BuildPollsView(parent)
    PS.root = parent

    -- Kopfzeile
    local backBtn = MakeButton(parent, "< Raid-Teams", 112, 24)
    backBtn:SetLook("plain")
    backBtn:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -2)
    backBtn:SetScript("OnClick", function()
        if type(RP.BackToTeams) == "function" then
            RP.BackToTeams()
        end
    end)

    local heading = parent:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    heading:SetPoint("LEFT", backBtn, "RIGHT", 12, 0)
    heading:SetText("Terminabstimmung")
    heading:SetTextColor(0.87, 0.90, 0.78)

    local newBtn = MakeButton(parent, "+ Neue Abstimmung", 148, 24)
    newBtn:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -2)
    newBtn:SetScript("OnClick", OpenCreatePollDialog)
    PS.newPollBtn = newBtn

    -- Hauptbereich (links Liste, rechts Details)
    local body = CreateFrame("Frame", nil, parent)
    body:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -34)
    body:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    PS.body = body

    local listPanel = CreateFrame("Frame", nil, body)
    MakePanelBackdrop(listPanel, 0.09, 0.11, 0.10, 0.95)
    PS.listPanel = listPanel

    PS.listTitle = listPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    PS.listTitle:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 12, -10)
    PS.listTitle:SetTextColor(0.87, 0.90, 0.78)

    local listScroll = CreateFrame("ScrollFrame", "AeternumPlannerPollsListScroll", listPanel, "UIPanelScrollFrameTemplate")
    listScroll:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 8, -32)
    listScroll:SetPoint("BOTTOMRIGHT", listPanel, "BOTTOMRIGHT", -28, 8)
    listScroll:EnableMouseWheel(true)
    local listChild = CreateFrame("Frame", nil, listScroll)
    listChild:SetSize(200, 1)
    listScroll:SetScrollChild(listChild)
    listScroll:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll() or 0
        local max = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(max, cur - delta * PK.LIST_ROW_H * 2)))
    end)
    listScroll:SetScript("OnSizeChanged", function(_, w)
        if w and w > 0 then
            listChild:SetWidth(math.floor(w + 0.5))
        end
    end)
    PS.listChild = listChild

    PS.listEmpty = listPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    PS.listEmpty:SetPoint("CENTER", listPanel, "CENTER", -6, -8)
    PS.listEmpty:SetWidth(180)
    PS.listEmpty:SetText("Keine Abstimmungen\nvorhanden.")

    -- Rechtes Detail-Panel
    local detailPanel = CreateFrame("Frame", nil, body)
    MakePanelBackdrop(detailPanel, 0.09, 0.11, 0.10, 0.95)
    PS.detailPanel = detailPanel

    PS.detailEmpty = detailPanel:CreateFontString(nil, "ARTWORK", "AeternumGameFontDisable")
    PS.detailEmpty:SetPoint("CENTER", detailPanel, "CENTER", 0, 0)
    PS.detailEmpty:SetText("Wähle links eine Abstimmung aus\noder starte eine neue.")

    local header = CreateFrame("Frame", nil, detailPanel)
    header:SetPoint("TOPLEFT", detailPanel, "TOPLEFT", 10, -8)
    header:SetPoint("TOPRIGHT", detailPanel, "TOPRIGHT", -10, -8)
    header:SetHeight(72)
    PS.detailHeader = header

    PS.detBadge = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormal")
    PS.detBadge:SetPoint("TOPRIGHT", header, "TOPRIGHT", -2, -2)
    PS.detBadge:SetJustifyH("RIGHT")

    PS.detTitle = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalLarge")
    PS.detTitle:SetPoint("TOPLEFT", header, "TOPLEFT", 2, -1)
    PS.detTitle:SetPoint("RIGHT", PS.detBadge, "LEFT", -8, 0)
    PS.detTitle:SetJustifyH("LEFT")
    PS.detTitle:SetWordWrap(false)
    ns.UI:SetActiveColor(PS.detTitle)

    PS.detMeta = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    PS.detMeta:SetPoint("TOPLEFT", header, "TOPLEFT", 2, -23)
    PS.detMeta:SetPoint("TOPRIGHT", header, "TOPRIGHT", -2, -23)
    PS.detMeta:SetJustifyH("LEFT")
    PS.detMeta:SetWordWrap(false)
    PS.detMeta:SetTextColor(0.76, 0.80, 0.70)

    PS.detNote = header:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    PS.detNote:SetPoint("TOPLEFT", header, "TOPLEFT", 2, -39)
    PS.detNote:SetPoint("TOPRIGHT", header, "TOPRIGHT", -2, -39)
    PS.detNote:SetJustifyH("LEFT")
    PS.detNote:SetWordWrap(false)
    PS.detNote:SetTextColor(0.86, 0.88, 0.82)

    local actionBar = CreateFrame("Frame", nil, header)
    actionBar:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 2)
    actionBar:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 2)
    actionBar:SetHeight(24)
    PS.actionBar = actionBar

    PS.pingBtn = MakeButton(actionBar, "Team erinnern", 122, 22)
    PS.pingBtn:SetLook("plain")
    PS.pingBtn.label:SetFontObject("AeternumGameFontNormalSmall")
    PS.pingBtn:SetPoint("LEFT", actionBar, "LEFT", 0, 0)
    PS.pingBtn:SetScript("OnClick", function()
        local p = PS.selectedId and Polls()[PS.selectedId]
        if p then
            PingPoll(p)
        end
    end)

    PS.closeBtn = MakeButton(actionBar, "Beenden", 86, 22)
    PS.closeBtn:SetLook("plain")
    PS.closeBtn.label:SetFontObject("AeternumGameFontNormalSmall")
    PS.closeBtn:SetPoint("LEFT", PS.pingBtn, "RIGHT", 6, 0)
    PS.closeBtn:SetScript("OnClick", function()
        local p = PS.selectedId and Polls()[PS.selectedId]
        if p then
            SetPollStatus(p, "C")
        end
    end)

    PS.reopenBtn = MakeButton(actionBar, "Wieder öffnen", 112, 22)
    PS.reopenBtn:SetLook("plain")
    PS.reopenBtn.label:SetFontObject("AeternumGameFontNormalSmall")
    PS.reopenBtn:SetPoint("LEFT", actionBar, "LEFT", 0, 0)
    PS.reopenBtn:SetScript("OnClick", function()
        local p = PS.selectedId and Polls()[PS.selectedId]
        if p then
            SetPollStatus(p, "A")
        end
    end)

    PS.deleteBtn = MakeButton(actionBar, "Löschen", 84, 22)
    PS.deleteBtn:SetLook("plain")
    PS.deleteBtn.label:SetFontObject("AeternumGameFontNormalSmall")
    PS.deleteBtn:SetPoint("RIGHT", actionBar, "RIGHT", 0, 0)
    PS.deleteBtn:SetScript("OnClick", function()
        local p = PS.selectedId and Polls()[PS.selectedId]
        if not p or not CanManagePoll(p, OwnName()) then
            return
        end
        ns.UI:ShowInputDialog({
            id = "PollDelete",
            title = "Abstimmung löschen",
            text = string.format("Möchtest du die Terminabstimmung „%s“ wirklich für alle löschen?", p.title or "Terminabstimmung"),
            accept = "Löschen",
            cancel = "Abbrechen",
            noBox = true,
            onAccept = function()
                SetPollStatus(p, "D")
                PS.selectedId = nil
                NotifyChanged()
                return true
            end,
        })
    end)

    -- Rollen-Auswahlleiste
    local roleBar = CreateFrame("Frame", nil, detailPanel)
    roleBar:SetHeight(30)
    MakePanelBackdrop(roleBar, 0.12, 0.15, 0.14, 0.90)
    PS.roleBar = roleBar

    local roleLbl = roleBar:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    roleLbl:SetPoint("LEFT", roleBar, "LEFT", 10, 0)
    roleLbl:SetText("Deine Rolle:")
    roleLbl:SetTextColor(0.76, 0.80, 0.70)

    local prev = roleLbl
    for _, role in ipairs(ROLE_ORDER) do
        local b = MakeButton(roleBar, ROLES[role], 86, 22)
        b:SetPoint("LEFT", prev, "RIGHT", 8, 0)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(16, 16)
        b.icon:SetPoint("LEFT", b, "LEFT", 6, 0)
        SetRoleTexture(b.icon, role)
        b.label:ClearAllPoints()
        b.label:SetPoint("LEFT", b.icon, "RIGHT", 5, 0)
        b.label:SetFontObject("AeternumGameFontNormalSmall")
        PS.roleBtns[role] = b
        prev = b
    end

    PS.roleSpec = roleBar:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    PS.roleSpec:SetPoint("RIGHT", roleBar, "RIGHT", -10, 0)
    PS.roleSpec:SetJustifyH("RIGHT")
    PS.roleSpec:SetTextColor(0.66, 0.70, 0.58)

    -- Footer (fehlende Antworten & Warnung)
    local footer = CreateFrame("Frame", nil, detailPanel)
    footer:SetPoint("BOTTOMLEFT", detailPanel, "BOTTOMLEFT", 10, 8)
    footer:SetPoint("BOTTOMRIGHT", detailPanel, "BOTTOMRIGHT", -10, 8)
    footer:SetHeight(34)
    MakePanelBackdrop(footer, 0.08, 0.10, 0.09, 0.90)
    PS.footer = footer

    PS.footerText = footer:CreateFontString(nil, "ARTWORK", "AeternumGameFontNormalSmall")
    PS.footerText:SetPoint("TOPLEFT", footer, "TOPLEFT", 10, -6)
    PS.footerText:SetPoint("BOTTOMRIGHT", footer, "BOTTOMRIGHT", -10, 6)
    PS.footerText:SetJustifyH("LEFT")
    PS.footerText:SetJustifyV("MIDDLE")
    PS.footerText:SetWordWrap(true)

    -- Scrollbereich für Terminkarten
    local optScroll = CreateFrame("ScrollFrame", "AeternumPlannerPollsOptionsScroll", detailPanel, "UIPanelScrollFrameTemplate")
    optScroll:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -6)
    optScroll:SetPoint("BOTTOMRIGHT", footer, "TOPRIGHT", -24, 6)
    optScroll:EnableMouseWheel(true)
    local optChild = CreateFrame("Frame", nil, optScroll)
    optChild:SetSize(480, 1)
    optScroll:SetScrollChild(optChild)
    optScroll:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll() or 0
        local max = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(max, cur - delta * 54)))
    end)
    PS.optScroll = optScroll
    PS.optChild = optChild

    body:SetScript("OnSizeChanged", function()
        LayoutPanels()
        if parent:IsVisible() then
            RP.RefreshPollsView()
        end
    end)

    -- Cooldown-Label live aktualisieren, solange Ansicht sichtbar ist
    parent:SetScript("OnShow", function()
        if not PS.cooldownTicker and type(C_Timer) == "table" and type(C_Timer.NewTicker) == "function" then
            PS.cooldownTicker = C_Timer.NewTicker(15, function()
                if PS.root and PS.root:IsVisible() then
                    RP.RefreshPollsView()
                end
            end)
        end
    end)

    if type(ns.RegisterRosterListener) == "function" then
        ns:RegisterRosterListener(function()
            if PS.root and PS.root:IsVisible() then
                RP.RefreshPollsView()
            end
        end)
    end
    if type(ns.RegisterSyncListener) == "function" then
        ns:RegisterSyncListener(function()
            if PS.root and PS.root:IsVisible() then
                RP.RefreshPollsView()
            end
        end)
    end

    parent:Hide()
end
