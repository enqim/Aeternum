local _, ns = ...

-- Zentrale Dungeonliste für alle Module (Gruppensuche, Terminplaner).
-- Hier ändern, nicht in den Modulen.
--   key     kurze Kennung
--   name    englischer Name der Instanz
--   de      deutscher Name (aus AchievementsClassic, locales/classic und locales/forever)
--   min/max Levelbereich (Icy Veins "WoW Forever Dungeons Overview", Stand Dezember 2026; die Quellen weichen
--           bei einzelnen Dungeons voneinander ab)
--   size    Gruppengröße
--   areaId  Gebiets-ID (der Client liefert den Namen in seiner Sprache), falls bekannt

ns.Dungeons = {
    list = {
        { key = "rfc", name = "Ragefire Chasm", de = "Ragefireabgrund", min = 13, max = 18, size = 5 },
        { key = "hot", name = "Hall of Thanes", de = "Die Halle der Thanen", min = 13, max = 20, size = 5, areaId = 16919 },
        { key = "rol", name = "Ruins of Lordaeron", de = "Die Ruinen von Lordaeron", min = 15, max = 22, size = 5, areaId = 16611 },
        { key = "wc", name = "Wailing Caverns", de = "Höhlen des Wehklagens", min = 15, max = 24, size = 5 },
        { key = "dm", name = "Deadmines", de = "Todesminen", min = 17, max = 26, size = 5 },
        { key = "sfk", name = "Shadowfang Keep", de = "Burg Shadowfang", min = 20, max = 30, size = 5 },
        { key = "bfd", name = "Blackfathom Deeps", de = "Blackfathom-Tiefe", min = 24, max = 32, size = 5 },
        { key = "stock", name = "Stormwind Stockades", de = "Verlies von Stormwind", min = 24, max = 32, size = 5 },
        { key = "exw", name = "Excavation Site: Wetlands", de = "Ausgrabungsstätte: Sumpfland", min = 26, max = 33, size = 5, areaId = 16732 },
        { key = "dal", name = "City of Dalaran", de = "Dalaran", min = 28, max = 35, size = 5, areaId = 16560 },
        { key = "gnome", name = "Gnomeregan", de = "Gnomeregan", min = 29, max = 38, size = 5 },
        { key = "rfk", name = "Razorfen Kraul", de = "Kral von Razorfen", min = 29, max = 38, size = 5 },
        { key = "smg", name = "Scarlet Monastery - Graveyard", de = "Scharlachrotes: Friedhof", min = 30, max = 38, size = 5 },
        { key = "sml", name = "Scarlet Monastery - Library", de = "Scharlachrotes: Bibliothek", min = 33, max = 41, size = 5 },
        { key = "drown", name = "The Drowned City", de = "Die Versunkene Stadt", min = 35, max = 40, size = 5, areaId = 16550 },
        { key = "sma", name = "Scarlet Monastery - Armory", de = "Scharlachrotes: Waffenkammer", min = 36, max = 44, size = 5 },
        { key = "rfd", name = "Razorfen Downs", de = "Hügel von Razorfen", min = 37, max = 46, size = 5 },
        { key = "smc", name = "Scarlet Monastery - Cathedral", de = "Scharlachrotes: Kathedrale", min = 38, max = 46, size = 5 },
        { key = "krol", name = "Krol'dok Stronghold", de = "Feste Krol'dok", min = 40, max = 45, size = 5, areaId = 16842 },
        { key = "ulda", name = "Uldaman", de = "Uldaman", min = 41, max = 51, size = 5 },
        { key = "zf", name = "Zul'Farrak", de = "Zul'Farrak", min = 44, max = 54, size = 5 },
        { key = "mara", name = "Maraudon", de = "Maraudon", min = 46, max = 55, size = 5 },
        { key = "alcaz", name = "Alcaz Prison", de = "Gefängnis von Alcaz", min = 48, max = 53, size = 5, areaId = 16620 },
        { key = "st", name = "Sunken Temple", de = "Der Tempel von Atal'Hakkar", min = 50, max = 60, size = 5 },
        { key = "brd", name = "Blackrock Depths", de = "Schwarzfelstiefen (BRD)", min = 52, max = 60, size = 5 },
        { key = "dme", name = "Dire Maul (East)", de = "Düsterbruch (Ost)", min = 54, max = 60, size = 5 },
        { key = "bmh", name = "Blackmaw Hold", de = "Die Schwarzschlundfeste", min = 55, max = 60, size = 5, areaId = 16554 },
        { key = "lbrs", name = "Lower Blackrock Spire", de = "Untere Schwarzfelsspitze (LBRS)", min = 55, max = 60, size = 5 },
        { key = "dmw", name = "Dire Maul (West)", de = "Düsterbruch (West)", min = 56, max = 60, size = 5 },
        { key = "dmn", name = "Dire Maul (North)", de = "Düsterbruch (Nord)", min = 56, max = 60, size = 5 },
        { key = "scholo", name = "Scholomance", de = "Scholomance", min = 58, max = 60, size = 5 },
        { key = "shaper", name = "Shaper's Terrace", de = "Die Terrasse des Formers", min = 58, max = 60, size = 5, areaId = 16667 },
        { key = "stratl", name = "Stratholme (Live)", de = "Stratholme (Lebend)", min = 58, max = 60, size = 5 },
        { key = "stratu", name = "Stratholme (Undead)", de = "Stratholme (Untot)", min = 58, max = 60, size = 5 },
        { key = "ubrs", name = "Upper Blackrock Spire", de = "Obere Schwarzfelsspitze (UBRS)", min = 58, max = 60, size = 5 },
    },
}

function ns.Dungeons:Get(key)
    for _, d in ipairs(self.list) do
        if d.key == key then
            return d
        end
    end
    return nil
end

-- Anzeigename einer Instanz: Name des Clients (Gebiets-ID), sonst Deutsch im deutschen Client, sonst Englisch
function ns.Dungeons:DisplayName(d)
    if d.areaId and C_Map and type(C_Map.GetAreaInfo) == "function" then
        local ok, name = pcall(C_Map.GetAreaInfo, d.areaId)
        if ok and type(name) == "string" and name ~= "" then
            return name
        end
    end
    if type(GetLocale) == "function" and GetLocale() == "deDE" and d.de then
        return d.de
    end
    return d.name
end
