local _, ns = ...

-- Scoreboard: Info-Ansicht "Wie setzt sich der Score zusammen?"
-- Der Inhalt wird aus SB.RULES erzeugt und bleibt dadurch mit den Punktwerten identisch.

local SB = ns.Scoreboard
if not SB then
    return
end

local WHITE = "Interface\\Buttons\\WHITE8x8"
local FormatPoints = SB.FormatPoints

local infoButton, infoFrame, infoScroll, infoChild
local getSub = function() return "guild" end

local TEXT_COLOR = { 0.87, 0.89, 0.83 }
local HEAD_COLOR = { 0.66, 0.70, 0.58 }

local function Pct(share)
    return string.format("%d %%", math.floor(share * 100 + 0.5))
end

------------------------------------------------------------------------
-- Inhalt: Blöcke { kind = "head"|"text"|"table", ... }
------------------------------------------------------------------------
local function BuildBlocks(sub)
    local R = SB.RULES
    local P = R.points
    local blocks = {}
    local function Head(text) blocks[#blocks + 1] = { kind = "head", text = text } end
    local function Text(text) blocks[#blocks + 1] = { kind = "text", text = text } end

    if sub == "raid" then
        Head("Raidscore")
        Text("Gezählt werden Boss-Kills in Schlachtzügen. Jeder Boss-Kill ergibt 1 Punkt, egal wie oft derselbe Boss besiegt wird.")
        Head("Bedingung")
        Text(string.format("Mindestens %s des Schlachtzugs sind Gildenmitglieder (mindestens %d). Geprüft wird bei jedem Boss-Kill.", Pct(R.raidShare), R.minGuildForShare))
        Head("Herkunft der Daten")
        Text("Die Addons zeichnen jeden Boss-Kill auf, sobald er passiert, und zwar für alle Gildenmitglieder, die dabei waren (auch ohne Addon). Die Addons gleichen die Zähler über den Gildenkanal ab, dabei gilt je Zähler der höhere Wert.")
        Head("Wertung")
        Text("Jeder Charakter wird für sich gewertet, Twinks werden nicht dem Main zugerechnet. Dieselben Kills zählen zusätzlich im Gildenscore (Raid-Boss).")
        return blocks
    end

    if sub == "chest" then
        Head("Schatzjäger")
        Text("Gezählt wird, wie viele Schatztruhen ein Charakter geplündert hat. Jede Truhe ergibt 1 Zähler, es gibt keine Punkte und keine Mindestanzahl an Gildenmitgliedern.")
        Head("Was zählt")
        Text("Truhen in der offenen Welt und in Dungeons. In Schlachtzügen, Arenen und Schlachtfeldern zählen Truhen nicht.")
        Text("Nur Truhen aus einer festen Liste (Chests.lua) zählen, keine Schlosskisten, Beutelsäcke oder Angelbeute. Die Beute muss aus einem Objekt stammen, nicht aus einem Gegner.")
        Text("Eine Truhe zählt erst, wenn wirklich etwas aus dem Lootfenster genommen wurde. Dieselbe Truhe zählt innerhalb von 60 Sekunden nur einmal; eine nachgewachsene Truhe zählt wieder.")
        Head("Wertung")
        Text("Jeder Charakter wird für sich gewertet. Die Addons gleichen die Zähler über den Gildenkanal ab (Vertrauensbasis).")
        return blocks
    end

    if sub == "gearscore" then
        Head("GearScore (BiS-Readiness-Score)")
        Text("Bewertet die angelegte Ausrüstung jedes Charakters auf einer Skala von 0 bis 10.000 (entspricht 0,00 % bis 100,00 %) relativ zur aktuell höchsten freigeschalteten Raid-Phase: Phase 1 (T1).")
        Head("Bedeutung: Phase 1 (T1) vs. Pre-Raid")
        Text("Im Scoreboard zählt stets nur die aktuell höchste freigeschaltete Raid-Phase – derzeit Phase 1 (T1) (Tiefengrabhügel, Hyjalgipfel, Onyxias Hort & aktuelle Phase-1-Items), da sie für aktive Raid-Gruppen den einheitlichen Maßstab bildet.")
        Text("Die Vergleichsstufe Pre-Raid (T0/T0.5, 5er-Dungeons, Quests, Handwerk & Ruf) dient als Einstiegs-Checkliste für Twinks und Nachzügler und bleibt im Menü Best in Slot → Gear separat auswählbar.")
        Head("Berechnung (Lineares EP-Anteilsmodell)")
        Text("Jedes Item erhält einen skillungsbezogenen Nutzwert in Effektiven Punkten (EP) aus seinen Stats. Der Slot-Anteil ergibt sich linear als angelegte EP ÷ BiS-EP (z. B. 70 EP von 100 EP = 70 %). Die genaue Rechnung steht im Slot-Tooltip unter Best in Slot.")
        Text("Direkte BiS-Treffer zählen 100 % (Alternativen mindestens 90 % bzw. 85 %). Ist BiS #1 ein Effekt-Item mit wenigen Basis-Stats, richtet sich das BiS-EP nach der stärksten hinterlegten Alternative (+5 %) bzw. einem Stufe-60-Mindestbudget. Getragene Items ganz ohne direkte Stats erhalten einen konservativen Effekt-Schätzwert (max. 68 %).")
        Text("Ring- und Schmuck-Paare werden automatisch optimal zugeordnet; Zweihandwaffen werden gegenüber Einhand + Nebenhand fair zusammengefasst. Verzauberungen werden getrennt ausgewiesen.")
        Head("Wertung & Abgleich")
        Text("Jeder Charakter wird für sich erfasst. Die Addons gleichen den aktuellen GearScore bei Ausrüstungs- oder Skillungswechsel sowie nach dem Login automatisch über den Gildenkanal ab (nur Gildenmitglieder mit aktuellem Aeternum-Addon).")
        return blocks
    end

    if sub == "keys" then
        local K = ns.Keys
        local maxPts = (K and tonumber(K.MAX_POINTS)) or 22
        local maxKeys = (K and tonumber(K.MAX_KEYS)) or 13
        Head("Schlüsselmeister")
        Text(string.format("Bewertet alle tatsächlich besessenen Instanz- und Raid-Schlüssel eines Charakters gewichtet nach Kategorie. Maximal sind %d Punkte (%d Schlüssel) erreichbar.", maxPts, maxKeys))
        Head("Punkteverteilung")
        local rows = {}
        if K and type(K.LIST) == "table" then
            for _, def in ipairs(K.LIST) do
                rows[#rows + 1] = { def.name, tostring(def.points or 1), def.instance .. " (" .. def.category .. ")" }
            end
        end
        blocks[#blocks + 1] = {
            kind = "table",
            header = { "Schlüssel", "Punkte", "Instanz (Kategorie)" },
            rows = rows,
        }
        Head("Schurken-Schlossknacken")
        Text("Schlossknacken zählt beim Schlüsselmeister nicht zur Punktzahl, damit keine Klasse einen unfairen Vorteil erhält. Der Skill wird in der Tabelle und im Tooltip lediglich informativ angezeigt.")
        Head("Erfassung & Abgleich")
        Text("Gezählt werden Schlüssel in Taschen, im Schlüsselbund, angelegt sowie in der Bank (werden beim Öffnen der Bank automatisch gespeichert). Jeder Charakter wird für sich gewertet.")
        Text("Die Addons gleichen den Schlüsselbestand nach dem Login und bei Änderungen automatisch über den Gildenkanal ab (nur Gildenmitglieder mit aktuellem Aeternum-Addon). Bei Punktgleichstand entscheidet die höhere Schlüsselanzahl.")
        return blocks
    end

    local group = string.format("mind. %d Gildenmitglieder in der Gruppe", R.openWorldMinGuild)

    Head("Gildenscore")
    Text("Punkte für gemeinsame Aktivitäten in der Gilde. Gewertet wird pro Charakter: Twinks zählen als eigener Charakter und werden nicht dem Main zugerechnet, damit Spieler ohne Twinks nicht benachteiligt sind.")

    Head("Punkteverteilung")
    blocks[#blocks + 1] = {
        kind = "table",
        header = { "Aktivität", "Punkte", "Bedingung" },
        rows = {
            { "Raid-Boss", FormatPoints(P.raid), string.format("mind. %s Gildenmitglieder im Schlachtzug; der Kill zählt für alle Gildenmitglieder, die dabei waren", Pct(R.raidShare)) },
            { "Weltboss", FormatPoints(P.world), string.format("mind. %s Gildenmitglieder in Gruppe/Schlachtzug", Pct(R.worldShare)) },
            { "Dungeon-Boss", FormatPoints(P.dungeon), string.format("mind. %d Gildenmitglieder in der Gruppe, Boss und alle Mitspieler im Levelbereich", R.dungeonMinGuild) },
            { "Elite-Kill (offene Welt)", FormatPoints(P.elite), group },
            { "Rare-Kill (offene Welt)", FormatPoints(P.rare), group },
            { "Quest (offene Welt)", FormatPoints(P.quest) .. " × Level/" .. R.maxLevel, group .. "; Quest und alle Mitspieler im Levelbereich" },
            { "Schlachtfeld gewonnen", FormatPoints(P.pvpWin), string.format("mind. %s Gildenmitglieder in Gruppe/Schlachtzug", Pct(R.pvpShare)) },
            { "Schlachtfeld verloren", FormatPoints(P.pvpLoss), string.format("mind. %s Gildenmitglieder in Gruppe/Schlachtzug", Pct(R.pvpShare)) },
        },
    }

    Head("Regeln")
    Text("Bei den Prozentregeln müssen mindestens " .. R.minGuildForShare .. " Gildenmitglieder dabei sein, allein gibt es keine Punkte.")
    Text("Mitspieler zählen nur, wenn sie sich in derselben Zone befinden (offene Welt und Schlachtzug). Wer woanders ist, spielt nicht mit.")
    Text("Levelbereich: In Dungeons und der offenen Welt gilt: Ist der Gegner oder die Quest für dich grau (zu leicht), gibt es keine Punkte. Dasselbe gilt für jeden Mitspieler, egal ob aus der Gilde oder nicht: Ist einer für den anderen zu leicht oder zu stark (zum Beispiel ein 60er mit einem 30er), gibt es keine Punkte. Level und Zone der Mitspieler müssen sicher lesbar sein, sonst gibt es keine Punkte. Ist nur der Level eines Bosses nicht lesbar, zählt der Boss. In Schlachtzügen und Schlachtfeldern wird der Levelbereich der Mitspieler nicht geprüft.")
    Text("Jeder Boss-Kill zählt, egal wie oft der Boss besiegt wird. Ein einzelner Kill zählt nie doppelt. Elites und Rares zählen einmal pro Gegner, Quests einmal.")
    Text("Raid-Kills werden für alle anwesenden Gildenmitglieder aufgezeichnet, alle anderen Aktivitäten für den eigenen Charakter. Die Addons gleichen die Punkte über den Gildenkanal ab (Vertrauensbasis).")
    Text("Der Monatswechsel richtet sich nach der Serverzeit.")
    Text("Verlässt ein Charakter die Gilde, werden nur seine Punkte gelöscht, die anderen Charaktere behalten ihre. Beim Wiedereintritt beginnt der Charakter bei 0.")
    Head("Ansicht")
    Text("Links der Monat, in der Mitte das Jahr, rechts die Gesamtwertung. Über das Auswahlfeld lassen sich frühere Monate und Jahre ansehen. Ein Klick auf eine Zeile zeigt die Aufschlüsselung nach Kategorie.")
    return blocks
end

-- Reiner Text (Tests, Fehlersuche)
local function BuildPlainText(sub)
    local lines = {}
    for _, block in ipairs(BuildBlocks(sub)) do
        if block.kind == "table" then
            lines[#lines + 1] = table.concat(block.header, " | ")
            for _, row in ipairs(block.rows) do
                lines[#lines + 1] = table.concat(row, " | ")
            end
        else
            lines[#lines + 1] = block.text
        end
    end
    return table.concat(lines, "\n")
end

------------------------------------------------------------------------
-- Darstellung
------------------------------------------------------------------------
local fsPool, texPool = {}, {}
local fsUsed, texUsed = 0, 0

local function NextFont()
    fsUsed = fsUsed + 1
    local fs = fsPool[fsUsed]
    if not fs then
        fs = infoChild:CreateFontString(nil, "ARTWORK", "AeternumGameFontHighlight")
        fs:SetJustifyV("TOP")
        fs:SetSpacing(3)
        fsPool[fsUsed] = fs
    end
    fs:ClearAllPoints()
    fs:SetJustifyH("LEFT")
    fs:SetTextColor(TEXT_COLOR[1], TEXT_COLOR[2], TEXT_COLOR[3])
    fs:Show()
    return fs
end

local function NextTexture()
    texUsed = texUsed + 1
    local tex = texPool[texUsed]
    if not tex then
        tex = infoChild:CreateTexture(nil, "BACKGROUND")
        tex:SetTexture(WHITE)
        texPool[texUsed] = tex
    end
    tex:ClearAllPoints()
    tex:Show()
    return tex
end

local function HeightOf(fs, lines)
    local h = type(fs.GetStringHeight) == "function" and fs:GetStringHeight()
    if type(h) ~= "number" or h <= 0 then
        h = 14 * (lines or 1)
    end
    return h
end

local function RefreshInfo()
    if not infoFrame or not infoFrame:IsShown() then
        return
    end
    fsUsed, texUsed = 0, 0

    local width = math.max(300, (infoChild:GetWidth() or 600))
    local COL1, COL2, PAD = 190, 100, 8
    local COL3 = math.max(120, width - COL1 - COL2 - PAD * 4)
    local y = 0

    for _, block in ipairs(BuildBlocks(getSub())) do
        if block.kind == "head" then
            y = y + (y > 0 and 10 or 0)
            local fs = NextFont()
            fs:SetPoint("TOPLEFT", infoChild, "TOPLEFT", 0, -y)
            fs:SetWidth(width)
            fs:SetText(block.text)
            fs:SetTextColor(HEAD_COLOR[1], HEAD_COLOR[2], HEAD_COLOR[3])
            y = y + HeightOf(fs) + 5
        elseif block.kind == "text" then
            local fs = NextFont()
            fs:SetPoint("TOPLEFT", infoChild, "TOPLEFT", 0, -y)
            fs:SetWidth(width)
            fs:SetText(block.text)
            y = y + HeightOf(fs, 2) + 6
        else
            local function Row(cells, isHeader, striped)
                local strings = {}
                local xs = { PAD, PAD * 2 + COL1, PAD * 3 + COL1 + COL2 }
                local ws = { COL1, COL2, COL3 }
                local maxH = 0
                for i = 1, 3 do
                    local fs = NextFont()
                    fs:SetPoint("TOPLEFT", infoChild, "TOPLEFT", xs[i], -(y + 5))
                    fs:SetWidth(ws[i])
                    fs:SetJustifyH(i == 2 and "CENTER" or "LEFT")
                    fs:SetText(cells[i])
                    if isHeader then
                        fs:SetTextColor(HEAD_COLOR[1], HEAD_COLOR[2], HEAD_COLOR[3])
                    end
                    strings[i] = fs
                    maxH = math.max(maxH, HeightOf(fs, 1))
                end
                local rowH = maxH + 10
                local bg = NextTexture()
                bg:SetPoint("TOPLEFT", infoChild, "TOPLEFT", 0, -y)
                bg:SetSize(width, rowH)
                if isHeader then
                    bg:SetVertexColor(0.30, 0.34, 0.31, 0.55)
                elseif striped then
                    bg:SetVertexColor(0.66, 0.70, 0.58, 0.07)
                else
                    bg:SetVertexColor(0, 0, 0, 0)
                end
                local line = NextTexture()
                line:SetPoint("TOPLEFT", infoChild, "TOPLEFT", 0, -(y + rowH))
                line:SetSize(width, ns:PixelSize(line))
                line:SetVertexColor(0.55, 0.60, 0.52, 0.28)
                y = y + rowH
            end
            Row(block.header, true, false)
            for index, cells in ipairs(block.rows) do
                Row(cells, false, index % 2 == 0)
            end
            y = y + 6
        end
    end

    for i = fsUsed + 1, #fsPool do
        fsPool[i]:Hide()
    end
    for i = texUsed + 1, #texPool do
        texPool[i]:Hide()
    end
    infoChild:SetHeight(math.max(1, y + 8))
end

local function BuildInfo(parent, subGetter)
    getSub = subGetter

    infoButton = CreateFrame("Button", nil, parent)
    infoButton:SetSize(22, 22)
    infoButton:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -2, -6)
    infoButton:RegisterForClicks("LeftButtonUp")
    local icon = infoButton:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\FriendsFrame\\InformationIcon")
    icon:SetAllPoints(infoButton)
    icon:SetVertexColor(0.66, 0.70, 0.58, 1)
    local hl = infoButton:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\FriendsFrame\\InformationIcon")
    hl:SetAllPoints(infoButton)
    hl:SetVertexColor(1, 1, 1, 0.35)
    hl:SetBlendMode("ADD")

    local template = BackdropTemplateMixin and "BackdropTemplate" or nil
    infoFrame = CreateFrame("Frame", nil, parent, template)
    infoFrame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -38)
    infoFrame:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 22)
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

    infoScroll = CreateFrame("ScrollFrame", "AeternumScoreboardInfoScroll", infoFrame, "UIPanelScrollFrameTemplate")
    infoScroll:SetPoint("TOPLEFT", infoFrame, "TOPLEFT", 12, -12)
    infoScroll:SetPoint("BOTTOMRIGHT", infoFrame, "BOTTOMRIGHT", -30, 12)
    infoChild = CreateFrame("Frame", nil, infoScroll)
    infoChild:SetSize(600, 1)
    infoScroll:SetScrollChild(infoChild)
    infoScroll:SetScript("OnSizeChanged", function(_, width)
        if width and width > 40 then
            infoChild:SetWidth(width - 4)
            RefreshInfo()
        end
    end)
    infoScroll:EnableMouseWheel(true)
    infoScroll:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll() or 0
        local maxScroll = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(maxScroll, current - delta * 40)))
    end)

    infoButton:SetScript("OnClick", function()
        if infoFrame:IsShown() then
            infoFrame:Hide()
        else
            infoFrame:Show()
            infoChild:SetWidth(math.max(300, (infoScroll:GetWidth() or 600) - 4))
            infoScroll:SetVerticalScroll(0)
            RefreshInfo()
        end
    end)
    infoButton:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText("Wie setzt sich der Score zusammen?")
            GameTooltip:Show()
        end
    end)
    infoButton:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
end

SB.Info = {
    Build = BuildInfo,
    Refresh = RefreshInfo,
    GetText = BuildPlainText,
}
