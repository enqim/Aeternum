local addonName, ns = ...

ns.addonName = addonName
ns.SUPPORTED_SCHEMA_VERSION = 1
ns.GUILD_NAME = "Ordo Aeternum"
ns.Modules = {}
ns.UI = ns.UI or {}
ns.syncListeners = {}
ns.initialized = false
ns.syncVersion = 0

function ns:GetVersion()
    local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    if type(getMeta) == "function" then
        local ok, version = pcall(getMeta, ns.addonName or "Aeternum", "Version")
        if ok and type(version) == "string" and version ~= "" and version:sub(1, 1) ~= "@" then
            return version
        end
    end
    return ""
end

-- Die letzten drei Release-Kurzinfos (neueste zuerst; Text = GitHub-Commit-Nachricht).
ns.CHANGELOG = {
    { version = "v1.10.4", text = "Pre-Raid-Check für Spieler, Raid-Anforderungen pro Raid-Lead, kleinere Chronik-Verbesserungen" },
    { version = "v1.10.3", text = "Hotfix: Schnell-Zielmarkierungen im Raid-Lead entfernt, Addon-Versionsbox ergänzt" },
    { version = "v1.10.2", text = "Raid-Leiter-Toolkit inkl. Raid-Lead-Button und Sandbox (/aet rltest)" },
}

function ns:GetFilter(group, key, defaultValue)
    local f = type(AeternumDB) == "table" and type(AeternumDB.filters) == "table"
        and type(AeternumDB.filters[group]) == "table" and AeternumDB.filters[group] or nil
    if f == nil or f[key] == nil then
        return defaultValue == true
    end
    return f[key] == true
end

function ns:SetFilter(group, key, value)
    if type(AeternumDB) ~= "table" then
        return
    end
    if type(AeternumDB.filters) ~= "table" then
        AeternumDB.filters = {}
    end
    if type(AeternumDB.filters[group]) ~= "table" then
        AeternumDB.filters[group] = {}
    end
    AeternumDB.filters[group][key] = value and true or false
end

function ns:GetFilterString(group, key)
    local f = type(AeternumDB) == "table" and type(AeternumDB.filters) == "table"
        and type(AeternumDB.filters[group]) == "table" and AeternumDB.filters[group] or nil
    local v = f and f[key]
    if type(v) == "string" and v ~= "" then
        return v
    end
    return nil
end

function ns:SetFilterString(group, key, value)
    if type(AeternumDB) ~= "table" then
        return
    end
    if type(AeternumDB.filters) ~= "table" then
        AeternumDB.filters = {}
    end
    if type(AeternumDB.filters[group]) ~= "table" then
        AeternumDB.filters[group] = {}
    end
    AeternumDB.filters[group][key] = (type(value) == "string" and value ~= "") and value or nil
end

local DEFAULT_MINIMAP_ANGLE = 225
local DEFAULT_TAB_ID = "info"

local syncNotifyPending = false

local UTF8_UPPER_TO_LOWER = {
    ["Ä"] = "ä",
    ["Ö"] = "ö",
    ["Ü"] = "ü",
    ["Á"] = "á",
    ["É"] = "é",
    ["Í"] = "í",
    ["Ó"] = "ó",
    ["Ú"] = "ú",
    ["À"] = "à",
    ["È"] = "è",
    ["Ì"] = "ì",
    ["Ò"] = "ò",
    ["Ù"] = "ù",
    ["Â"] = "â",
    ["Ê"] = "ê",
    ["Î"] = "î",
    ["Ô"] = "ô",
    ["Û"] = "û",
    ["Ñ"] = "ñ",
}

function ns:PixelSize(region)
    if region and type(region.SetSnapToPixelGrid) == "function" then
        pcall(region.SetSnapToPixelGrid, region, false)
        if type(region.SetTexelSnappingBias) == "function" then
            pcall(region.SetTexelSnappingBias, region, 0)
        end
    end
    local frame = region
    if region and type(region.GetParent) == "function" and type(region.GetEffectiveScale) ~= "function" then
        frame = region:GetParent()
    end
    local scale = frame and type(frame.GetEffectiveScale) == "function" and frame:GetEffectiveScale() or nil
    if type(scale) ~= "number" or scale <= 0 then
        return 1
    end
    if type(PixelUtil) == "table" and type(PixelUtil.GetNearestPixelSize) == "function" then
        local ok, size = pcall(PixelUtil.GetNearestPixelSize, 1, scale, 1)
        if ok and type(size) == "number" and size > 0 then
            return size
        end
    end
    return 1
end

function ns:StripRealm(name)
    if type(name) ~= "string" or name == "" then
        return ""
    end
    return name:match("^[^-]+") or name
end

local lowerCache, lowerCacheCount = {}, 0

function ns:LowerUTF8(text)
    if type(text) ~= "string" then
        return ""
    end
    -- reiner ASCII-Text: string.lower reicht, die UTF-8-Ersetzungen wären wirkungslos
    if not string.find(text, "[\128-\255]") then
        return string.lower(text)
    end
    local cached = lowerCache[text]
    if cached then
        return cached
    end
    local lowered = string.lower(text)
    for upperChar, lowerChar in pairs(UTF8_UPPER_TO_LOWER) do
        lowered = lowered:gsub(upperChar, lowerChar)
    end
    if lowerCacheCount >= 4000 then
        lowerCache, lowerCacheCount = {}, 0
    end
    lowerCache[text] = lowered
    lowerCacheCount = lowerCacheCount + 1
    return lowered
end

function ns:TruncateUTF8(text, maxChars)
    if type(text) ~= "string" or text == "" then
        return ""
    end
    if not maxChars or maxChars <= 0 then
        return ""
    end

    local count = 0
    local pos = 1
    local len = #text
    local cutPos = nil

    while pos <= len do
        local b = string.byte(text, pos)
        local charLen = 1
        if b >= 0xF0 then
            charLen = 4
        elseif b >= 0xE0 then
            charLen = 3
        elseif b >= 0xC0 then
            charLen = 2
        end
        count = count + 1
        if count == maxChars - 2 then
            cutPos = pos - 1
        end
        if count > maxChars then
            if maxChars <= 3 then
                return string.rep(".", maxChars)
            end
            local safeEnd = cutPos or (pos - 1)
            return text:sub(1, safeEnd) .. "..."
        end
        pos = pos + charLen
    end

    return text
end

local function ResolveClassToken(classFileName, localizedClass)
    if type(classFileName) == "string" and classFileName ~= "" then
        return classFileName
    end
    if type(localizedClass) == "string" and localizedClass ~= "" then
        if type(LOCALIZED_CLASS_NAMES_MALE) == "table" then
            for token, label in pairs(LOCALIZED_CLASS_NAMES_MALE) do
                if label == localizedClass then
                    return token
                end
            end
        end
        if type(LOCALIZED_CLASS_NAMES_FEMALE) == "table" then
            for token, label in pairs(LOCALIZED_CLASS_NAMES_FEMALE) do
                if label == localizedClass then
                    return token
                end
            end
        end
    end
    return nil
end

function ns:GetClassColor(classFileName, localizedClass, fallbackR, fallbackG, fallbackB)
    local token = ResolveClassToken(classFileName, localizedClass)
    if type(RAID_CLASS_COLORS) == "table" and type(token) == "string" then
        local color = RAID_CLASS_COLORS[token]
        if color then
            return color.r or 1, color.g or 1, color.b or 1
        end
    end
    return fallbackR or 1, fallbackG or 1, fallbackB or 1
end

function ns:RegisterSyncListener(fn)
    if type(fn) ~= "function" then
        return
    end
    for _, existing in ipairs(self.syncListeners) do
        if existing == fn then
            return
        end
    end
    table.insert(self.syncListeners, fn)
end

function ns:NotifySyncUpdated()
    self.syncVersion = self.syncVersion + 1
    if syncNotifyPending then
        return
    end
    syncNotifyPending = true

    local function Fire()
        syncNotifyPending = false
        for _, fn in ipairs(ns.syncListeners) do
            pcall(fn)
        end
    end

    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(0.5, Fire)
    else
        Fire()
    end
end

function ns:RegisterModule(mod)
    if type(mod) ~= "table" then
        return
    end
    if type(mod.id) ~= "string" or mod.id == "" then
        return
    end
    if type(mod.title) ~= "string" or mod.title == "" then
        return
    end
    if type(mod.order) ~= "number" then
        return
    end
    if type(mod.Build) ~= "function" then
        return
    end

    for _, existing in ipairs(self.Modules) do
        if existing.id == mod.id then
            return
        end
    end

    table.insert(self.Modules, mod)
end

function ns:GetDataSchemaVersion()
    local data = self.Data
    if type(data) ~= "table" then
        return nil
    end

    local version = (type(data.meta) == "table" and data.meta.schemaVersion) or data.schemaVersion
    if type(version) == "number" then
        return version
    end

    return tonumber(version)
end

function ns:GetDataUpdatedAtDisplay()
    local data = self.Data
    if type(data) ~= "table" then
        return "Keine Daten"
    end

    local meta = type(data.meta) == "table" and data.meta or nil
    local display = (meta and meta.updatedAtDisplay) or data.updatedAtDisplay
    if type(display) == "string" and display ~= "" then
        return display
    end

    local rawUpdated = (meta and meta.updatedAt) or data.updatedAt
    if type(rawUpdated) == "string" and rawUpdated ~= "" then
        local year, month, day, hour, minute = rawUpdated:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d)")
        if year and month and day and hour and minute then
            return string.format("%s.%s.%s %s:%s UTC", day, month, year, hour, minute)
        end
        return rawUpdated
    end

    return "Keine Daten"
end

-- Setzt nur Oberflaechen-Einstellungen zurueck (Filter, Transparenz, Fenstergroesse,
-- Position, Minimap-Winkel, letzter Tab, Terminerinnerungen). Gespeicherte Daten (Scoreboard, Berufe,
-- Sync-Cache ...) bleiben unberuehrt.
local uiResetHandlers = {}
function ns:RegisterUIReset(fn)
    if type(fn) == "function" then
        uiResetHandlers[#uiResetHandlers + 1] = fn
    end
end

-- ---------------------------------------------------------------------------------------------
-- Schriftgröße der Addon-Fenster
-- Alle Texte des Addons verwenden eigene Schriftobjekte (AeternumGameFont...), die den Blizzard-Schriften
-- entsprechen. Nur diese werden skaliert, die Schrift des restlichen Spiels bleibt unverändert.
-- ---------------------------------------------------------------------------------------------

ns.FONT_SCALE_MIN, ns.FONT_SCALE_MAX = 0.8, 1.3
local FONT_SOURCES = {
    "GameFontNormal", "GameFontNormalSmall", "GameFontNormalLarge", "GameFontDisable",
    "GameFontHighlight", "GameFontHighlightLarge", "NumberFontNormalSmall",
}
local scaledFonts = setmetatable({}, { __mode = "k" }) -- Textfelder mit fester Größe (Überschriften)

for _, source in ipairs(FONT_SOURCES) do
    local base = _G[source]
    if type(base) == "table" and type(CreateFont) == "function" then
        local obj = CreateFont("Aeternum" .. source)
        obj:CopyFontObject(base)
    end
end

function ns:GetFontScale()
    local v = type(AeternumDB) == "table" and tonumber(AeternumDB.fontScale) or 1
    if v < ns.FONT_SCALE_MIN then
        v = ns.FONT_SCALE_MIN
    elseif v > ns.FONT_SCALE_MAX then
        v = ns.FONT_SCALE_MAX
    end
    return v
end

function ns:ApplyFontScale()
    local scale = self:GetFontScale()
    for _, source in ipairs(FONT_SOURCES) do
        local base, obj = _G[source], _G["Aeternum" .. source]
        if type(base) == "table" and type(obj) == "table" then
            local path, size, flags = base:GetFont()
            if path and size then
                obj:SetFont(path, math.floor(size * scale * 10 + 0.5) / 10, flags)
            end
        end
    end
    for fs, d in pairs(scaledFonts) do
        fs:SetFont(d.path, math.floor(d.size * scale * 10 + 0.5) / 10, d.flags)
    end
end

function ns:SetFontScale(value)
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    value = tonumber(value) or 1
    if math.abs(value - 1) < 0.001 then
        AeternumDB.fontScale = nil
    else
        AeternumDB.fontScale = value
    end
    self:ApplyFontScale()
end

-- Text mit fester Grundgröße (z. B. Fensterüberschriften): Schrift setzen und bei Änderung mitskalieren
function ns:SetScaledFont(fontString, size, flags)
    local path = fontString:GetFont()
    if not path then
        return
    end
    scaledFonts[fontString] = { path = path, size = size, flags = flags or "" }
    fontString:SetFont(path, math.floor(size * self:GetFontScale() * 10 + 0.5) / 10, flags or "")
end

function ns:ResetUISettings()
    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    AeternumDB.filters = nil
    AeternumDB.transparency = nil
    AeternumDB.menuIcons = nil
    AeternumDB.fontScale = nil
    AeternumDB.nameplateIcon = nil
    AeternumDB.zoneAuto = nil
    AeternumDB.zoneListPos = nil
    AeternumDB.zoneListCollapsed = nil
    AeternumDB.zoneSort = nil
    AeternumDB.zoneRows = nil
    AeternumDB.lfgWinAuto = nil
    AeternumDB.lfgWinLevelOnly = nil
    AeternumDB.lfgWinPos = nil
    AeternumDB.lfgWinCollapsed = nil
    AeternumDB.lfgWinOpen = nil
    if type(AeternumDB.raidCheck) == "table" then
        AeternumDB.raidCheck.autoButton = true
        AeternumDB.raidCheck.buttonPos = nil
        AeternumDB.raidCheck.panelPos = nil
    end
    AeternumDB.point = nil
    AeternumDB.size = nil
    AeternumDB.minimapAngle = DEFAULT_MINIMAP_ANGLE
    AeternumDB.lastTab = DEFAULT_TAB_ID
    if ns.Planner and ns.Planner.SetOption then
        for _, key in ipairs({ "invite", "notice", "day", "hour", "soon" }) do
            ns.Planner.SetOption(key, true)
        end
    end

    ns:ApplyFontScale()
    if ns.RefreshNameplateIcons then
        ns:RefreshNameplateIcons()
    end

    -- Offene Oberflaeche (Filter, Fenster, Regler) live auf Standard setzen
    for _, fn in ipairs(uiResetHandlers) do
        pcall(fn)
    end
    if ns.UI and type(ns.UI.ApplyMenuLayout) == "function" then
        ns.UI:ApplyMenuLayout()
    end
    if ns.UI and type(ns.UI.UpdateMinimapButtonPosition) == "function" then
        ns.UI:UpdateMinimapButtonPosition()
    end
end

local function RegisterSlashCommands()
    SLASH_AETERNUM1 = "/aet"
    SLASH_AETERNUM2 = "/aeternum"

    SlashCmdList["AETERNUM"] = function(msg)
        local cmd = string.lower((msg or ""):match("^%s*(.-)%s*$"))
        if cmd == "" then
            if ns.UI and type(ns.UI.ToggleMainFrame) == "function" then
                ns.UI:ToggleMainFrame()
            end
        elseif cmd == "reset" then
            if type(AeternumDB) ~= "table" then
                AeternumDB = {}
            end
            AeternumDB.minimapAngle = DEFAULT_MINIMAP_ANGLE
            AeternumDB.point = nil
            AeternumDB.size = nil
            if type(AeternumDB.raidLead) == "table" then
                AeternumDB.raidLead.buttonPos = nil
                AeternumDB.raidLead.panelPos = nil
                AeternumDB.raidLead.cdPos = nil
            end
            if type(AeternumDB.raidCheck) == "table" then
                AeternumDB.raidCheck.buttonPos = nil
                AeternumDB.raidCheck.panelPos = nil
            end

            if ns.UI then
                if type(ns.UI.ResetPosition) == "function" then
                    ns.UI:ResetPosition()
                end
                if type(ns.UI.UpdateMinimapButtonPosition) == "function" then
                    ns.UI:UpdateMinimapButtonPosition()
                end
            end
            if ns.RaidLeadUI and type(ns.RaidLeadUI.ResetPositions) == "function" then
                ns.RaidLeadUI:ResetPositions()
            end
            if ns.RaidCheckUI and type(ns.RaidCheckUI.ResetPositions) == "function" then
                ns.RaidCheckUI:ResetPositions()
            end

            if DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cff00ccffAeternum:|r Fensterposition, Fenstergröße und Minimap-Winkel zurückgesetzt.")
            end
        elseif cmd == "syncdiscord" then
            if ns.Sync and type(ns.Sync.ImportLocalDiscordData) == "function" then
                ns.Sync:ImportLocalDiscordData(false)
            end
            if ns.Sync and type(ns.Sync.RequestDiscordSync) == "function" then
                ns.Sync:RequestDiscordSync(true)
            end
            if DEFAULT_CHAT_FRAME and ns.Sync and type(ns.Sync.GetDiscordSyncStatus) == "function" then
                local st = ns.Sync:GetDiscordSyncStatus()
                local verText = (st.version > 0 and type(date) == "function" and st.version > 1000000000)
                    and date("%d.%m.%Y %H:%M", st.version)
                    or (st.version > 0 and tostring(st.version) or "keiner")
                local extra = ""
                if st.transferTotal and st.transferTotal > 0 then
                    extra = string.format(" | Empfang: %d/%d Chunks", st.transferReceived or 0, st.transferTotal)
                end
                local localFlag = st.hasLocalImport and " | lokale DiscordImport.lua aktiv" or ""
                DEFAULT_CHAT_FRAME:AddMessage(string.format(
                    "|cff00ccffAeternum:|r Discord-Sync angestoßen. Stand: %s (%d Profile, %d Chars%s%s).",
                    verText, st.profileCount or 0, st.charCount or 0, localFlag, extra))
            elseif DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cff00ccffAeternum:|r Sync-Modul nicht verfügbar.")
            end
        elseif cmd == "chronik" or cmd:sub(1, 8) == "chronik " then
            local raw = (msg or ""):match("^%s*(.-)%s*$") or ""
            local text = cmd:sub(1, 8) == "chronik " and (raw:match("^%S+%s+(.+)$") or "") or ""
            if text ~= "" then
                if ns.Chronicle and type(ns.Chronicle.AddManualEvent) == "function" then
                    local ok, info = ns.Chronicle:AddManualEvent(text)
                    if DEFAULT_CHAT_FRAME then
                        if ok then
                            DEFAULT_CHAT_FRAME:AddMessage("|cff00ccffAeternum:|r Chronik-Eintrag hinzugefügt: " .. tostring(info))
                        else
                            DEFAULT_CHAT_FRAME:AddMessage("|cffff5555Aeternum:|r " .. tostring(info))
                        end
                    end
                end
            elseif ns.UI and type(ns.UI.OpenTab) == "function" then
                ns.UI:OpenTab("chronicle")
            end
        elseif cmd == "rl" then
            if ns.RaidLead and type(ns.RaidLead.ToggleHidden) == "function" then
                ns.RaidLead:ToggleHidden()
            end
        elseif cmd == "rltest" then
            if ns.RaidLead and type(ns.RaidLead.ToggleSandbox) == "function" then
                ns.RaidLead:ToggleSandbox()
            end
        elseif cmd == "rc" then
            if ns.RaidCheckUI and type(ns.RaidCheckUI.TogglePopup) == "function" then
                ns.RaidCheckUI:TogglePopup()
            end
        elseif cmd == "rctest" then
            if ns.RaidCheck and type(ns.RaidCheck.ToggleTestMode) == "function" then
                ns.RaidCheck:ToggleTestMode()
            end
        else
            if DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cff00ccffAeternum:|r /aet (Fenster) | /aet reset | /aet syncdiscord | /aet chronik [Text] | /aet rl | /aet rltest | /aet rc | /aet rctest")
            end
        end
    end
end

function ns:Init()
    if self.initialized then
        return
    end
    self.initialized = true

    if type(AeternumDB) ~= "table" then
        AeternumDB = {}
    end
    self:ApplyFontScale()
    if type(AeternumDB.minimapAngle) ~= "number" then
        AeternumDB.minimapAngle = DEFAULT_MINIMAP_ANGLE
    end
    if type(AeternumDB.lastTab) ~= "string" or AeternumDB.lastTab == "" then
        AeternumDB.lastTab = DEFAULT_TAB_ID
    end

    if self.Roster and type(self.Roster.Init) == "function" then
        self.Roster:Init()
    end
    self:RequestGuildRoster()

    if self.Sync and type(self.Sync.Init) == "function" then
        self.Sync:Init()
    end
    if self.Professions and type(self.Professions.Init) == "function" then
        self.Professions:Init()
    end
    if self.RecipeBook and type(self.RecipeBook.Init) == "function" then
        self.RecipeBook:Init()
    end
    if self.GroupFinder and type(self.GroupFinder.Init) == "function" then
        self.GroupFinder:Init()
    end
    if self.Planner and type(self.Planner.Init) == "function" then
        self.Planner:Init()
    end
    if self.Chronicle and type(self.Chronicle.Init) == "function" then
        self.Chronicle:Init()
    end
    if self.RaidLead and type(self.RaidLead.Init) == "function" then
        self.RaidLead:Init()
    end
    if self.RaidCheck and type(self.RaidCheck.Init) == "function" then
        self.RaidCheck:Init()
    end
    if self.ZoneMembers and type(self.ZoneMembers.Init) == "function" then
        self.ZoneMembers:Init()
    end
    if self.GroupFinderWindow and type(self.GroupFinderWindow.Init) == "function" then
        self.GroupFinderWindow:Init()
    end

    table.sort(self.Modules, function(a, b)
        if a.order ~= b.order then
            return a.order < b.order
        end
        return a.id < b.id
    end)

    if self.UI and type(self.UI.InitMainFrame) == "function" then
        self.UI:InitMainFrame()
    end
    if self.UI and type(self.UI.InitMinimapButton) == "function" then
        self.UI:InitMinimapButton()
    end
    if self.RaidLeadUI and type(self.RaidLeadUI.Init) == "function" then
        self.RaidLeadUI:Init()
    end
    if self.RaidCheckUI and type(self.RaidCheckUI.Init) == "function" then
        self.RaidCheckUI:Init()
    end

    RegisterSlashCommands()
end

local guardFrame = CreateFrame("Frame")
guardFrame:RegisterEvent("PLAYER_LOGIN")
guardFrame:RegisterEvent("PLAYER_GUILD_UPDATE")

guardFrame:SetScript("OnEvent", function(self, event, unit)
    if event == "PLAYER_GUILD_UPDATE" and unit ~= nil and unit ~= "player" then
        return
    end

    if type(GetGuildInfo) == "function" and GetGuildInfo("player") == ns.GUILD_NAME then
        self:UnregisterEvent("PLAYER_LOGIN")
        self:UnregisterEvent("PLAYER_GUILD_UPDATE")
        self:SetScript("OnEvent", nil)
        ns:Init()
    end
end)
