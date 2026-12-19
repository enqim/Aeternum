local _, ns = ...

-- Zentrale Schlachtzugsliste für alle Module (Gruppensuche, Mitglieder, Terminplaner).
-- Hier ändern, nicht in den Modulen.
--   key     kurze Kennung
--   name    englischer Name der Instanz
--   de      deutscher Name
--   min/max Levelbereich
--   size    Raidgröße
--   areaId  Gebiets-ID (der Client liefert den Namen in seiner Sprache), falls bekannt
--   shield  Zuordnung für das Schild-Symbol in der Mitgliederliste: { bit, id (Erfolgs-ID), name }

ns.Raids = {
    list = {
        {
            key = "barrow", name = "The Barrow Deeps", de = "Die Tiefengrabhügel",
            min = 60, max = 60, size = 10, areaId = 16871,
            shield = { bit = 1, id = 62035, name = "Tiefengrabhügel" },
        },
        {
            key = "hyjal", name = "Hyjal Summit", de = "Hyjalgipfel",
            min = 60, max = 60, size = 20, areaId = 16597,
            shield = { bit = 2, id = 62034, name = "Hyjalgipfel" },
        },
        {
            key = "ony", name = "Onyxia's Lair", de = "Onyxias Hort",
            min = 60, max = 60, size = 40,
            shield = { bit = 3, id = 684, name = "Onyxias Hort" },
        },
    },
}

function ns.Raids:Get(key)
    for _, r in ipairs(self.list) do
        if r.key == key then
            return r
        end
    end
    return nil
end
