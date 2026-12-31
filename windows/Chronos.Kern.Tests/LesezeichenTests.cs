// LesezeichenTests.cs – Lesezeichen setzen, ändern, entfernen und mit der Aufnahme verschwinden lassen; Löschen aus dem Menü
// Kontext: Entwicklung, aufgerufen aus Program.cs, nur Temp-Ordner. Gleiche Fälle wie in LesezeichenTests.swift.

using Chronos.Kern;

static class LesezeichenTests
{
    private static bool Wirft(Action a) { try { a(); return false; } catch (Exception) { return true; } }

    public static void Laufen(Action<string, bool> pruefe)
    {
        var ordner = Path.Combine(Path.GetTempPath(), "chronos-test-" + Guid.NewGuid());
        var ablage = new Ablage(ordner);
        ablage.Anlegen();
        var speicher = new LesezeichenSpeicher(ablage);
        var acht = Zeit.VonLokal(new DateTime(2026, 12, 17, 8, 0, 0));
        using (var index = new Chronos.Kern.Index(ablage.Datenbank))
        {
            // Zwei Abschnitte zu 5 Minuten, 08:00 und 08:15
            foreach (var minute in new[] { 0, 15 })
            {
                var start = acht + minute * 60;
                var s = index.SegmentAnlegen($"video/2026-12-17/08{minute:00}-d1.mp4", start, 10, 10, "A", "A");
                for (var i = 0; i < 30; i++) index.FrameEinfuegen(new(s, i * 10, start + i * 10, "a.exe", "A", "T"));
                index.SegmentAbschliessen(s, start + 299);
            }
        }
        List<FrameInfo> bilder;
        using (var leser = new Leser(ablage)) bilder = leser.Frames(0, 4e9, "A");
        var (f1, f2) = (bilder[12], bilder[36]);

        pruefe("Ohne Lesezeichen", speicher.Lesen().Count == 0);
        speicher.Setzen(f1, "  Rückruf \n");
        pruefe("Neueste zuerst", speicher.Setzen(f2, "").Select(l => l.Zeit).SequenceEqual([f2.Zeit, f1.Zeit]));
        var liste = speicher.Setzen(f1, "erledigt");
        pruefe("Dasselbe Bild: nur die Notiz", liste is [_, { Notiz: "erledigt", AppName: "A", DisplayId: "A", Programm: "a.exe" }] && speicher.Lesen().SequenceEqual(liste));
        pruefe("Entfernen", speicher.Entfernen(liste[0].Id).Select(l => l.Zeit).SequenceEqual([f1.Zeit]));

        speicher.Setzen(f1, "bleibt");
        speicher.Setzen(f2, "geht");
        var (von, bis) = (acht + 17 * 60, acht + 18 * 60);
        using (var leser = new Leser(ablage))
        {
            pruefe("Löschen beginnt mit dem ganzen Abschnitt", leser.Loeschbeginn(von, bis) == acht + 15 * 60);
            Auftraege.Ausfuehren(ablage, Auftrag.Neu(AuftragArt.Loeschen, von, bis, trocken: true));
            pruefe("Nur prüfen lässt Lesezeichen", speicher.Lesen().Count == 2);
            pruefe("Löschen ohne Aufnahme", Auftraege.Ausfuehren(ablage, Auftrag.Neu(AuftragArt.Loeschen, von, bis)) is { Segmente: 1, Frames: 30 } r && r.Von == acht + 15 * 60);
            pruefe("Danach nichts mehr zu löschen", leser.Loeschbeginn(von, bis) is null);
        }
        pruefe("Lesezeichen geht mit der Aufnahme", speicher.Lesen() is [{ Notiz: "bleibt" }]);

        File.WriteAllText(ablage.Lesezeichen, "{ kaputt");
        pruefe("Unlesbare Datei bleibt", Wirft(() => speicher.Setzen(f1, "x")) && File.ReadAllText(ablage.Lesezeichen) == "{ kaputt");
        using (var index = new Chronos.Kern.Index(ablage.Datenbank))
            pruefe("Löschen geht trotzdem", new Aufraeumer(ablage, index).Bereich(f1.Zeit, f1.Zeit).Segmente == 1);

        using (Sperre.Versuchen(ablage.Sperre))
            pruefe("Ohne Antwort wird der Auftrag zurückgezogen",
                Wirft(() => Auftraege.Ausfuehren(ablage, Auftrag.Neu(AuftragArt.Loeschen, 1, 2), 0.5)) && Auftraege.Offene(ablage).Count == 0);
        Directory.Delete(ordner, true);
    }
}
