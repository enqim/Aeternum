local _, ns = ...

-- Versionsprüfung: Hat ein anderer Gildenspieler eine neuere Addon-Version, erscheint
-- genau eine Chatnachricht. Die Versionen der anderen Spieler liefert der bestehende
-- Austausch in Sync.lua (VER/VREQ, gespeichert in AeternumDB.addonVersions).
--
-- Geprüft wird
--   * nach dem Login/Reload (nachdem der Austausch Zeit hatte),
--   * danach immer, wenn sich der Datenstand ändert (Daten empfangen).
-- Gemeldet wird nur die höchste gefundene Version, nie je Spieler. Dieselbe oder eine
-- niedrigere Version wird in einer Sitzung nicht noch einmal gemeldet.
-- Verglichen wird nur, wenn beide Versionen eindeutig aus Zahlen bestehen und dasselbe
-- Schema haben: Code-Releases (SemVer, z. B. 0.5.0) und Daten-Updates (Datum, z. B. 2026.12.16)
-- werden nie gegeneinander verglichen. Sonst wird nicht geraten und nichts gemeldet.
-- Versionen, die länger als 14 Tage nicht gesehen wurden, bleiben außen vor.

ns.VersionCheck = ns.VersionCheck or {}
local VC = ns.VersionCheck

local LOGIN_DELAY = 45     -- Sekunden nach dem Start: Zeit für den Versionsaustausch
local CHECK_DELAY = 3      -- Sammelzeit nach Senden/Empfangen, bündelt viele Ereignisse
local MAX_AGE = 14 * 24 * 3600 -- Sekunden, so alt darf die letzte Meldung eines Spielers sein
local started = false
local scheduled = false
local reportedVersion = nil -- höchste bereits gemeldete Version dieser Sitzung (Zahlenliste)

-- "v0.3.1", "0.3", "1.2.10" -> { 0, 3, 1 }; alles andere (Zusätze, Hashes) -> nil
local function ParseVersion(text)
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

-- "date" (Daten-Update, erste Zahl >= 2000) oder "semver" (Code-Release)
local function Scheme(parts)
    return parts[1] >= 2000 and "date" or "semver"
end

-- -1, 0, 1 (a kleiner, gleich, größer als b)
local function Compare(a, b)
    for i = 1, math.max(#a, #b) do
        local x, y = a[i] or 0, b[i] or 0
        if x ~= y then
            return x < y and -1 or 1
        end
    end
    return 0
end

local function Prefix()
    return "|cffa8b394Aeternum|r: "
end

local function Print(text)
    if type(DEFAULT_CHAT_FRAME) == "table" and type(DEFAULT_CHAT_FRAME.AddMessage) == "function" then
        DEFAULT_CHAT_FRAME:AddMessage(Prefix() .. text)
    elseif type(print) == "function" then
        print("Aeternum: " .. text)
    end
end

-- Höchste Version unter den anderen Gildenspielern; nil, wenn keine eindeutig vergleichbar ist
local function FindNewest(scheme)
    local versions = type(AeternumDB) == "table" and AeternumDB.addonVersions
    local now = type(time) == "function" and time() or 0
    if type(versions) ~= "table" then
        return nil
    end
    local best, bestText, bestCount
    for name, rec in pairs(versions) do
        local text = type(rec) == "table" and rec.v or nil
        local parsed = ParseVersion(text)
        local fresh = type(rec) == "table" and type(rec.t) == "number" and now - rec.t <= MAX_AGE
        if parsed and fresh and Scheme(parsed) == scheme and ns:IsGuildMember(name) then
            if not best or Compare(parsed, best) > 0 then
                best, bestText, bestCount = parsed, text, 1
            elseif Compare(parsed, best) == 0 then
                bestCount = bestCount + 1
            end
        end
    end
    return best, bestText, bestCount
end

function VC:Check()
    local own = ns:GetVersion()
    local ownParsed = ParseVersion(own)
    if not ownParsed then
        return false -- Entwicklungsstand oder nicht eindeutig: nicht raten
    end
    local newest, newestText, count = FindNewest(Scheme(ownParsed))
    if not newest or Compare(newest, ownParsed) <= 0 then
        return false
    end
    if reportedVersion and Compare(newest, reportedVersion) <= 0 then
        return false -- diese oder eine höhere Version wurde schon gemeldet
    end
    reportedVersion = newest
    local who = count == 1 and "1 Gildenmitglied nutzt" or (count .. " Gildenmitglieder nutzen")
    Print(string.format("Es gibt eine neuere Version des Addons: %s (du hast %s). %s sie bereits. Bitte aktualisiere das Addon.",
        newestText, own, who))
    return true
end

function VC:GetUpdateInfo()
    local own = ns:GetVersion()
    local ownParsed = ParseVersion(own)
    if not ownParsed then
        return {
            own = own,
            isLocal = true,
            isOutdated = false,
            newest = nil,
            newestCount = 0,
        }
    end
    local newest, newestText, count = FindNewest(Scheme(ownParsed))
    local outdated = (newest ~= nil and Compare(newest, ownParsed) > 0)
    return {
        own = own,
        isLocal = false,
        isOutdated = outdated,
        newest = newestText,
        newestCount = count or 0,
    }
end

-- Prüfung kurz verzögern und bündeln, damit viele Nachrichten nur eine Prüfung auslösen
local function ScheduleCheck(delay)
    if scheduled or not started then
        return
    end
    scheduled = true
    local function Run()
        scheduled = false
        pcall(VC.Check, VC)
    end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(delay or CHECK_DELAY, Run)
    else
        Run()
    end
end

local function Start()
    if started then
        return
    end
    started = true

    -- Jede Änderung am Datenstand (auch eine neu gemeldete Version) löst eine gebündelte Prüfung aus
    ns:RegisterSyncListener(function()
        ScheduleCheck(CHECK_DELAY)
    end)

    -- Nach dem Login/Reload einmal prüfen
    ScheduleCheck(LOGIN_DELAY)
end

local function TryStart(tries)
    if started then
        return
    end
    if ns.initialized then
        Start()
    elseif tries < 60 and type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(5, function()
            TryStart(tries + 1)
        end)
    end
end

local starter = CreateFrame("Frame")
starter:RegisterEvent("PLAYER_LOGIN")
starter:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    TryStart(0)
end)

VC.ParseVersion = ParseVersion
VC.Compare = Compare
