// ZeitstrahlTests.cs – prüft das Rechnen hinter Zeitleiste und Bildansicht (Chronos.Kern/Zeitstrahl.cs)
// Kontext: Entwicklung, aufgerufen aus Program.cs.

using Chronos.Kern;

static class ZeitstrahlTests
{
    private static FrameInfo F(long id, double zeit, string app = "a.exe") => new(id, zeit, app, app, null, "video/x/1000-d1.mp4", 0, "d");
    private static bool Etwa(double a, double b) => Math.Abs(a - b) < 1e-6;

    public static void Laufen(Action<string, bool> pruefe)
    {
        // Abschnitte: App-Wechsel schliesst an, Lücke bleibt leer
        FrameInfo[] frames = [F(1, 1000), F(2, 1010), F(3, 1020, "b.exe"), F(4, 2000, "b.exe"), F(5, 2010, "b.exe")];
        var a = Zeitstrahl.Abschnitte(frames);
        pruefe("Abschnitte", a.Select(x => (x.Von, x.Bis, x.Programm)).SequenceEqual(
            [(1000, 1020, "a.exe"), (1020, 1022, "b.exe"), (2000, 2012, "b.exe")]));
        pruefe("Abschnitte leer", Zeitstrahl.Abschnitte([]).Count == 0);
        pruefe("Abschnitt an der Grenze", Zeitstrahl.AbschnittBei(a, 1020)?.Programm == "b.exe");
        pruefe("Abschnitt in der Lücke", Zeitstrahl.AbschnittBei(a, 1500) is null && Zeitstrahl.AbschnittBei(a, 900) is null);
        pruefe("Erster sichtbarer Abschnitt", Zeitstrahl.ErsterAb(a, 1500) == 2 && Zeitstrahl.ErsterAb(a, 3000) == 3);
        pruefe("Wechsel vor", Zeitstrahl.Wechsel(a, 1000, 1) == 1020 && Zeitstrahl.Wechsel(a, 2000, 1) is null);
        pruefe("Wechsel zurück", Zeitstrahl.Wechsel(a, 2010, -1) == 2000 && Zeitstrahl.Wechsel(a, 2000, -1) == 1020 && Zeitstrahl.Wechsel(a, 1000, -1) is null);

        // App-Symbole unter der Leiste, gleiche Fälle wie in SymbolreiheTests.swift
        bool Reihe((double, double)[] spannen, double breite, params (int, double)[] soll) => Zeitstrahl.Symbolreihe(spannen, breite, 16).SequenceEqual(soll);
        pruefe("Symbole mittig", Reihe([(0, 100), (100, 200)], 200, (0, 50), (1, 150)));
        pruefe("Symbole: breiter gewinnt", Reihe([(40, 50), (50, 70), (70, 78)], 200, (1, 60)));
        pruefe("Symbole: zu schmal", Reihe([(40, 45)], 200));
        pruefe("Symbole am Rand", Reihe([(0, 8), (192, 200)], 200, (0, 8), (1, 192)));
        pruefe("Symbole ohne Platz", Reihe([(0, 10)], 10) && Reihe([], 200));

        // Nächstes Bild
        pruefe("Nächster", new[] { (0.0, 0), (1004, 0), (1006, 1), (1020, 2), (1600, 3), (9999, 4) }.All(p => Zeitstrahl.Naechster(frames, p.Item1) == p.Item2));
        pruefe("Nächster ohne Bilder", Zeitstrahl.Naechster([], 5) == -1);

        // Letztes lesbares Bild
        var viele = Enumerable.Range(0, 300).Select(i => F(i, 1000 + 2 * i)).ToList();
        foreach (var grenze in new[] { 299, 298, 290, 200, 160 })
        {
            var versuche = 0;
            var i = Zeitstrahl.LetzterLesbarer(viele, 1600, f => { versuche++; return Task.FromResult(f.Id <= grenze); }).Result;
            pruefe($"Letzter lesbarer {grenze}", i == grenze && versuche <= 16);
        }
        pruefe("Keiner lesbar", Zeitstrahl.LetzterLesbarer(viele[..5], 1010, _ => Task.FromResult(false)).Result == 4);
        pruefe("Längst fertig", Zeitstrahl.LetzterLesbarer(viele, 99999, _ => Task.FromResult(false)).Result == 299);
        pruefe("Ohne Bilder", Zeitstrahl.LetzterLesbarer([], 0, _ => Task.FromResult(true)).Result is null);

        // Sicht
        const double tag = 86400;
        var s = ZeitSicht.Passend(30000, 60000, 0, tag);
        pruefe("Sicht passend", Etwa(s.Von, 29100) && Etwa(s.Bis, 60900));
        pruefe("Sicht am Tagesende", ZeitSicht.Passend(tag - 60, tag - 10, 0, tag) is { Bis: tag } k && k.Breite >= 660);
        var z = s.Zoomen(0.5, 40000, 0, tag);
        pruefe("Zoom hält die Stelle", Etwa(z.X(40000, 1000), s.X(40000, 1000)) && Etwa(z.Breite, s.Breite / 2));
        pruefe("Zoom begrenzt", Etwa(s.Zoomen(1000, 40000, 0, tag).Breite, tag) && Etwa(s.Zoomen(0.00001, 40000, 0, tag).Breite, 120));
        pruefe("Hin und zurück", Etwa(s.Zeit(s.X(45678, 777), 777), 45678) && Etwa(s.Zeit(-5, 777), s.Von) && Etwa(s.Zeit(9999, 777), s.Bis));
        pruefe("Verschieben begrenzt", s.Verschieben(-99999, 0, tag).Von == 0 && s.Verschieben(99999, 0, tag).Bis == tag);
        pruefe("Zeigen", s.Zeigen(40000, 0, tag) == s && s.Zeigen(70000, 0, tag) is var n && n.Von < 70000 && n.Bis > 70000);

        // Marken in lokaler Zeit, auch in Zonen mit halben Stunden
        var indien = TimeZoneInfo.CreateCustomTimeZone("Test", TimeSpan.FromMinutes(330), null, null);
        var marken = Zeitstrahl.Marken(new(0, tag), 1500, zone: indien);
        pruefe("Marken", marken.Count == 24 && marken.All(m => (m + 19800) % 3600 == 0));
        pruefe("Marken nahe", Zeitstrahl.Marken(new(0, 600), 1000, zone: TimeZoneInfo.Utc).Count == 11);
        pruefe("Marken ohne Sicht", Zeitstrahl.Marken(default, 1000).Count == 0);

        // Farbe: fester Wert, damit sie über Starts gleich bleibt
        pruefe("Farbnummer", Zeitstrahl.Farbnummer("", 10) == (int)(0xcbf29ce484222325UL % 10) && Zeitstrahl.Farbnummer("a", 1000) == (int)(0xaf63dc4c8601ec8cUL % 1000));

        // Text
        pruefe("Fundstelle", Textfund.Bereiche("Drücker Müller", ["muller"]) is [var f1] && Etwa(f1.Von, 8.0 / 14) && Etwa(f1.Bis, 1));
        pruefe("Mehrere Fundstellen", Textfund.Bereiche("aa aa", ["AA", ""]).Count == 2);
        TextBox[] boxen = [new(0, 0, 1, 1, "Server SRV-01 läuft", 1)];
        pruefe("Begriffe", Textfund.Begriffe(boxen, ["srv-01", "server steht"]).SequenceEqual(["srv-01", "server", "steht"]));
        pruefe("Auszug", Textfund.Auszug("ab \u0002cd\u0003 ef\u0002g\u0003").SequenceEqual([("ab ", false), ("cd", true), (" ef", false), ("g", true)]));
        pruefe("Auszug leer", Textfund.Auszug("").Count == 0);

        // Lage des Bilds
        var l = new Bildlage(2000, 1000, 1000, 1000);
        pruefe("Eingepasst", Etwa(l.X, 0) && Etwa(l.Y, 250) && Etwa(l.B, 1000) && Etwa(l.H, 500));
        var g = l.ZoomAuf(4, 300, 400);
        pruefe("Bildzoom hält die Stelle", Etwa((300 - g.X) / g.B, 0.3) && Etwa((400 - g.Y) / g.H, 0.3));
        pruefe("Kein leerer Rand", g.Verschoben(99999, 99999) is var r && Etwa(r.X, 0) && Etwa(r.Y, 0));
        pruefe("Verschieben", Etwa(g.Verschoben(10, 0).X, g.X + 10));
        pruefe("Zurück auf ganz", Etwa(g.ZoomAuf(0.1, 0, 0).X, 0) && Etwa(g.ZoomAuf(0.1, 0, 0).Y, 250));
        pruefe("Ohne Bild", new Bildlage(0, 0, 100, 100).ZoomAuf(2, 5, 5).B == 0);

        // Zwischenspeicher
        var lru = new LruSpeicher<int, string>(2);
        lru.Setzen(1, "a"); lru.Setzen(2, "b"); lru.Holen(1); lru.Setzen(3, "c");
        pruefe("Zwischenspeicher", lru.Holen(1) == "a" && lru.Holen(2) is null && lru.Holen(3) == "c");
    }
}
