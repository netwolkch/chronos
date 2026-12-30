// AufnahmeTests.cs – Ausnahmen, Ablauf der Aufnahme, Datenbank, Aufbewahrung und Bildverarbeitung
// Kontext: Tests, läuft überall. Das Wichtigste ist NichtsRutschtDurch.

using Chronos.Kern;

static class AufnahmeTests
{
    private static Fenster F(int id, string? programm, Rechteck r, string? titel = "T", bool normal = true, bool vorschau = false, string? app = null, bool deckt = false) =>
        new(id, programm, app ?? programm, titel, r, normal, vorschau, Deckt: deckt);

    private static (Ablage, string) Ordner()
    {
        var o = Path.Combine(Path.GetTempPath(), "chronos-test-" + Guid.NewGuid());
        return (new Ablage(o), o);
    }

    public static void Laufen(Action<string, bool> pruefe)
    {
        Regeln(pruefe);
        NichtsRutschtDurch(pruefe);
        Ablauf(pruefe);
        Aufbewahrung(pruefe);
        Bilder(pruefe);
        Angaben(pruefe);
    }

    private static void Regeln(Action<string, bool> pruefe)
    {
        var a = new Ausnahmen(new Konfiguration { AusgenommeneTitel = ["InPrivate"] });
        var schirm = new BildschirmInfo("A", "A", true, new(0, 0, 100, 100));
        var geheim = F(1, "1Password.exe", new(10, 10, 30, 30));
        var offen = F(2, "winword.exe", new(0, 0, 100, 100));
        pruefe("Ausgenommene App, Schreibweise egal", a.Geschuetzt(geheim) && !a.Geschuetzt(offen));
        pruefe("Privates Fenster", a.Geschuetzt(F(3, "msedge.exe", default, "Neue Registerkarte – [InPrivate]")));
        pruefe("Ohne App im Zweifel geschützt", a.Geschuetzt(F(4, null, default)));
        pruefe("Chronos selbst, auch bei leerer Liste", new Ausnahmen(new() { AusgenommeneApps = [] }).Geschuetzt(F(5, "chronos.exe", default)));
        const string edge = "Microsoft Edge";
        Fenster privat = F(20, "msedge.exe", default, "Bank InPrivate – Microsoft\u200B Edge", app: edge), liste = F(21, "msedge.exe", new(0, 9, 9, 9), null, normal: false, app: edge),
            normal = F(22, "msedge.exe", new(0, 0, 9, 9), "Netz – Microsoft\u200B Edge", app: edge), dialog = F(24, "msedge.exe", new(0, 0, 9, 9), "Speichern unter", app: edge),
            fremd = F(23, "a.exe", new(0, 0, 9, 9), null), leiste = new(25, "explorer.exe", "Explorer", null, new(0, 90, 100, 10), false, Taskleiste: true);
        pruefe("Dialog und Aufklappliste, privates Fenster minimiert", a.Geschuetzte([liste, dialog, normal, fremd, privat, leiste]).SequenceEqual([liste, dialog, privat, leiste]));
        pruefe("Ohne privates Fenster nichts davon", a.Geschuetzte([liste, dialog, normal, fremd, leiste]).Count == 0);
        pruefe("Browser ab Werk ganz erlaubt, auch private Fenster", new Ausnahmen(new()).Geschuetzte([privat, dialog, normal, F(26, "chrome.exe", new(0, 0, 9, 9))]).Count == 0
               && !new KiSperre(new(), new Konfiguration()).Gilt("msedge.exe", privat.Titel));
        pruefe("Verdeckt", a.Verdeckt(schirm, [F(27, null, new(0, 0, 100, 50)), F(28, null, new(0, 25, 100, 50))]) is > 0.74 and < 0.76);
        pruefe("Vorderstes ohne Tooltips", Ausnahmen.Vorderstes(schirm, [F(9, "x.exe", new(0, 0, 90, 90), normal: false), offen]) == offen);
        pruefe("Bewegung nicht stabil", !a.Stabil([geheim], [geheim with { Rahmen = new(11, 10, 30, 30) }], [schirm]));
        pruefe("Neu dazugekommen nicht stabil", !a.Stabil([offen], [offen, geheim], [schirm]));
        pruefe("Anderes Fenster vorne nicht stabil", !a.Stabil([offen, F(6, "a.exe", new(0, 0, 90, 90))], [F(6, "a.exe", new(0, 0, 90, 90)), offen], [schirm]));
        pruefe("Titelwechsel bleibt stabil", a.Stabil([offen], [offen with { Titel = "Neu" }], [schirm]));
        pruefe("Titel wird privat: nicht stabil", !a.Stabil([offen], [offen with { Titel = "InPrivate" }], [schirm]));
        pruefe("Alt+Tab nie", !a.Stabil([F(7, "explorer.exe", default, vorschau: true)], [offen], [schirm]));

        var bild = new Bild(100, 100, [.. Enumerable.Repeat((byte)200, 40_000)]);
        // „offen“ davor ist nicht als dicht gemeldet: Das ganze Rechteck wird schwarz
        a.Anwenden(bild, schirm with { Rahmen = new(5, 0, 100, 100) }, [offen, geheim]);
        byte P(int x, int y) => bild.Bgra[(y * 100 + x) * 4];
        pruefe("Schwarz mit Rand, Versatz des Bildschirms", P(1, 6) == 0 && P(38, 43) == 0 && P(0, 6) == 200 && P(39, 20) == 200 && P(20, 44) == 200 && P(20, 5) == 200);

        // Dichtes Fenster davor: Nur was hinausschaut wird schwarz, mit 16 px Einzug für die runden Ecken
        var halb = F(30, "word.exe", new(20, 0, 80, 100), deckt: true);
        var teil = new Bild(100, 100, [.. Enumerable.Repeat((byte)200, 40_000)]);
        a.Anwenden(teil, schirm, [halb, F(31, "keepass.exe", new(0, 0, 100, 100))]);
        byte Q(int x, int y) => teil.Bgra[(y * 100 + x) * 4];
        pruefe("Nur der sichtbare Teil", Q(10, 50) == 0 && Q(35, 50) == 0 && Q(36, 50) == 200 && Q(83, 83) == 200 && Q(84, 50) == 0 && Q(50, 15) == 0 && Q(50, 84) == 0);
        var hinten = F(32, "keepass.exe", new(40, 40, 10, 10));
        pruefe("Ganz verdeckt: nichts schwarz", a.Flaechen([halb, hinten]).Count == 0);
        pruefe("Dichtes Fenster dahinter zählt nicht", a.Flaechen([hinten, halb]).Count == 1);
        pruefe("Geschütztes Fenster deckt kein anderes", a.Flaechen([F(33, "keepass.exe", new(0, 0, 100, 100), deckt: true), hinten]).Count == 2);
        pruefe("Etwas geht davor auf: nicht stabil", !a.Stabil([offen, geheim], [offen, F(34, "tooltip.exe", new(0, 0, 90, 90), normal: false, deckt: true), geheim], [schirm]));
        pruefe("Ein Fenster löst ein anderes ab: nicht stabil", !a.GleicheGeschuetzte([halb, hinten], [halb with { Handle = 35 }, hinten]));
        var menue = hinten with { Normal = false };
        pruefe("Fenster kommt vor ein geschütztes Menü: nicht stabil", !a.GleicheGeschuetzte([menue, halb], [halb, menue]) && a.GleicheGeschuetzte([halb, menue], [halb, menue]));
        // Ausschneiden gegen eine Rechnung Pixel für Pixel
        var zufall = new Random(1);
        Rechteck Z() => new(zufall.Next(-3, 12), zufall.Next(-3, 12), zufall.Next(1, 14), zufall.Next(1, 14));
        var stimmt = true;
        for (var n = 0; n < 3000; n++)
        {
            var (r, o) = (Z(), Z());
            var rest = r.Ohne(o).ToList();
            for (var y = -4; y < 27; y++)
                for (var x = -4; x < 27; x++) stimmt &= rest.Count(s => s.Enthaelt(x, y)) == (r.Enthaelt(x, y) && !o.Enthaelt(x, y) ? 1 : 0);
        }
        pruefe("Rechteck ausschneiden", stimmt);
    }

    /// <summary>Zufällige Fensterwechsel zu beliebigen Zeiten, auch mitten im Takt. Kein Pixel eines geschützten Fensters darf ins Video.</summary>
    private static void NichtsRutschtDurch(Action<string, bool> pruefe)
    {
        // Zum Ausprobieren der Grenze: CHRONOS_MINDESTDAUER=0
        var mindestens = int.Parse(Environment.GetEnvironmentVariable("CHRONOS_MINDESTDAUER") ?? "70");
        var laeufe = int.Parse(Environment.GetEnvironmentVariable("CHRONOS_LAEUFE") ?? "24");
        // Lange Läufe aufteilen: CHRONOS_AB=150 beginnt beim 150. Lauf
        var ab = int.Parse(Environment.GetEnvironmentVariable("CHRONOS_AB") ?? "0");
        int durchgerutscht = 0, gespeichert = 0, wechsel = 0;
        for (var lauf = ab; lauf < ab + laeufe; lauf++)
        {
            var (ablage, ordner) = Ordner();
            var zufall = new Random(lauf);
            var welt = new Fensterwelt();
            var video = new SpeicherVideo();
            var id = 10;
            Rechteck R() => new(zufall.Next(-40, 440), zufall.Next(-40, 200), zufall.Next(30, 200), zufall.Next(30, 160));
            Fenster Neu() => zufall.Next(5) switch
            {
                0 => F(++id, "1password.exe", R(), app: "Geheim"),
                1 => F(++id, "msedge.exe", R(), "Bank – InPrivate", app: "Geheim"),
                2 => F(++id, null, R(), app: "Geheim", normal: zufall.Next(2) == 0),
                _ => F(++id, $"app{id}.exe", R(), deckt: zufall.Next(4) > 0),
            };
            // Im Mittel alle 0,6 bis 8 s ein Wechsel
            var takt = zufall.Next(60, 800);
            var letzter = TimeSpan.Zero;
            welt.BeiSchritt = () =>
            {
                if (zufall.Next(takt) != 0) return;
                // Kürzer als eine Kontrolle (50 ms) sichtbar: das kann Chronos nicht bemerken
                if (welt.Uhr - letzter < TimeSpan.FromMilliseconds(mindestens)) return;
                letzter = welt.Uhr;
                wechsel++;
                if (welt.Offen.Any(x => x.Vorschau)) { welt.VorschauSchliessen(); return; }
                var f = welt.Offen.Count > 0 ? welt.Offen[zufall.Next(welt.Offen.Count)] : null;
                switch (zufall.Next(5))
                {
                    case 4: welt.VorschauOeffnen(); break;
                    case 0 when f is not null: welt.Verschieben(f, R()); break;
                    case 1 when f is not null: welt.Schliessen(f); break;
                    // Schon ganz vorne: Windows tut nichts, also auch keine Animation
                    case 2 when f is not null && f != welt.Offen[0]: welt.Offen.Remove(f); welt.Oeffnen(f); break;
                    default: if (welt.Offen.Count < 6) welt.Oeffnen(Neu()); break;
                }
            };
            var konfig = new Konfiguration { ChangeThreshold = 0, AusgenommeneTitel = ["InPrivate"] };
            ablage.Anlegen();
            konfig.Speichern(ablage.Einstellungen);
            using (var rec = new Aufnahme(ablage, konfig, welt, welt, video, new FesteErkennung(_ => "x"), welt.Vergehen, () => welt.Uhr))
            {
                for (var n = 0; n < 250; n++)
                {
                    rec.Takt(1_800_000_000 + welt.Uhr.TotalSeconds);
                    welt.Vergehen(TimeSpan.FromSeconds(1.5));
                }
            }
            foreach (var (_, _, bild) in video.Bilder)
            {
                gespeichert++;
                for (var i = 0; i < bild.Bgra.Length; i += 4) if (bild.Bgra[i] == Fensterwelt.Geheim) { durchgerutscht++; break; }
            }
            Directory.Delete(ordner, true);
        }
        Console.WriteLine($"  Fensterwelt: {wechsel} Wechsel, {gespeichert} Bilder gespeichert, {durchgerutscht} mit geschütztem Inhalt");
        pruefe("Kein geschütztes Fenster im Video", durchgerutscht == 0);
        pruefe("Es wird trotzdem aufgenommen", gespeichert > 1000 && wechsel > 1000);
    }

    private static void Ablauf(Action<string, bool> pruefe)
    {
        var (ablage, ordner) = Ordner();
        var welt = new Fensterwelt { Offen = [F(1, "winword.exe", new(0, 0, 320, 200), "Bericht", app: "Word"), F(2, "msedge.exe", new(330, 10, 150, 200), "Netz", app: "Edge")] };
        var video = new SpeicherVideo();
        var t = Zeit.VonLokal(new DateTime(2026, 12, 9, 11, 12, 0));
        var gelesen = 0;
        ablage.Anlegen();
        var mitTitel = new Konfiguration { AusgenommeneTitel = ["InPrivate"] };
        mitTitel.Speichern(ablage.Einstellungen);
        using (var rec = new Aufnahme(ablage, mitTitel, welt, welt, video, new FesteErkennung(_ => $"Text {Interlocked.Increment(ref gelesen)}"), welt.Vergehen, () => welt.Uhr))
        {
            rec.Takt(t);
            rec.Takt(t + 2);
            pruefe("Unverändert nur einmal gespeichert", video.Bilder.Count == 2);
            welt.Offen[0] = welt.Offen[0] with { Titel = "Anderes Dokument" };
            rec.Takt(t + 4);
            pruefe("Neuer Titel zählt als Änderung", video.Bilder.Count == 3);
            rec.Takt(t + 70);
            pruefe("Nach 60 s ein Bild pro Bildschirm", video.Bilder.Count == 5);
            rec.Takt(t + 200);
            pruefe("Neuer Zeitblock, neues Video", video.Alle.Count == 4 && video.Alle[0].Zu);
            rec.Ocr.Leeren(TimeSpan.FromSeconds(5));
            rec.ZustandSchreiben();
            pruefe("Zustand läuft", Kern.Zustand(ablage) is { Lage: Lage.Laeuft, Videoformat: "HEVC", Bildschirme: ["d1: Links", "d2: Rechts"] });

            Pause.Setzen(ablage, 15);
            rec.Takt(t + 210);
            pruefe("Pause", Kern.Zustand(ablage) is { Lage: Lage.Pausiert, PauseBis: > 0 } && video.Bilder.Count == 7);
            Pause.Aufheben(ablage);
            welt.IstGesperrt = true;
            rec.Takt(t + 212);
            pruefe("Gesperrt", Kern.Zustand(ablage)!.Lage == Lage.Gesperrt && video.Bilder.Count == 7);
            welt.IstGesperrt = false;

            // Nur auf einem Bildschirm ausgenommen: der andere läuft weiter
            welt.Offen.Insert(0, F(3, "keepass.exe", new(0, 0, 300, 180), app: "KeePass"));
            rec.Takt(t + 214);
            pruefe("Ausgenommen vorne: Bildschirm ausgelassen", video.Bilder.Count == 8 && Kern.Zustand(ablage)!.Lage == Lage.Laeuft);
            welt.Offen.Insert(0, F(4, "msedge.exe", new(330, 10, 150, 200), "Konto InPrivate", app: "Edge"));
            rec.Takt(t + 216);
            pruefe("Auf allen ausgelassen, ohne Titel", video.Bilder.Count == 8 && Kern.Zustand(ablage) is { Lage: Lage.Ausgelassen, Meldung: "KeePass" or "Edge" });
            welt.Offen.RemoveRange(0, 2);

            // Durchsichtiges Fenster ohne App über allem: melden statt schwarze Bilder speichern
            welt.Offen.Insert(0, F(5, null, new(0, 0, 520, 320), normal: false));
            var bisher = video.Bilder.Count;
            rec.Takt(t + 217);
            pruefe("Ganz verdeckt gilt als ausgelassen", Kern.Zustand(ablage)!.Lage == Lage.Ausgelassen && video.Bilder.Count == bisher);
            welt.Offen.RemoveAt(0);
            ablage.FreiFuerTests = () => 1_000_000_000;
            rec.PlatzPruefen();
            rec.Takt(t + 217.2);
            pruefe("Festplatte voll: anhalten und melden", Kern.Zustand(ablage)!.Lage == Lage.KeineFrames && video.Bilder.Count == bisher);
            pruefe("Deckel lässt Reserve frei", Aufraeumer.Deckel(ablage, new()) == 0);
            ablage.FreiFuerTests = null;
            rec.PlatzPruefen();
            welt.Vergehen(TimeSpan.FromSeconds(1));
            welt.KaputterSchirm = "B";
            for (var i = 0; i < 15; i++) rec.Takt(t + 217.3 + i * 0.01);
            pruefe("Ein Bildschirm von zweien fällt aus", Kern.Zustand(ablage) is { Lage: Lage.KeineFrames, Meldung: "Rechts: Kamera kaputt" });
            welt.KaputterSchirm = null;
            rec.Takt(t + 217.9);
            pruefe("Beide wieder da", Kern.Zustand(ablage)!.Lage == Lage.Laeuft);

            welt.KameraKaputt = true;
            for (var i = 0; i < 16; i++) rec.Takt(t + 218 + i * 2);
            pruefe("Störung wird sichtbar", Kern.Zustand(ablage) is { Lage: Lage.KeineFrames, Meldung: "Links: Kamera kaputt" });
            welt.KameraKaputt = false;
            welt.Vergehen(TimeSpan.FromSeconds(1));
            rec.Takt(t + 252);
            pruefe("Und wieder in Ordnung", Kern.Zustand(ablage)!.Lage == Lage.Laeuft);
            video.Kaputt = true;
            var vorher = video.Bilder.Count;
            rec.Takt(t + 320);
            video.Kaputt = false;
            rec.Takt(t + 322);
            pruefe("Encoder kaputt: neues Video, weiter", video.Bilder.Count == vorher + 2);

            // Einstellungen im Lauf ändern
            new Konfiguration { AusgenommeneApps = ["winword.exe"] }.Speichern(ablage.Einstellungen);
            rec.Takt(t + 400);
            pruefe("Neue Ausnahme gilt sofort", video.Bilder.Count == vorher + 3);
            File.WriteAllText(ablage.Einstellungen, "{ kaputt");
            File.SetLastWriteTimeUtc(ablage.Einstellungen, DateTime.UtcNow.AddMinutes(1));
            rec.Takt(t + 470);
            pruefe("Kaputte Einstellungen: alte Ausnahme bleibt", video.Bilder.Count == vorher + 4);

            // Löschen über einen Auftrag, während die Aufnahme läuft
            using (Sperre.Versuchen(ablage.Sperre))
            {
                pruefe("Zweite Aufnahme unmöglich", Sperre.Versuchen(ablage.Sperre) is null && Sperre.Gehalten(ablage.Sperre));
                var loeschen = Task.Run(() => Auftraege.Ausfuehren(ablage, Auftrag.Neu(AuftragArt.Loeschen, t, t + 100), 10));
                for (var i = 0; i < 100 && !loeschen.IsCompleted; i++) { Thread.Sleep(30); rec.AuftraegeAbarbeiten(); }
                var r = loeschen.Result;
                pruefe("Auftrag Löschen", r is { Segmente: 2, Frames: 5 });
            }
            pruefe("Sperre wieder frei", !Sperre.Gehalten(ablage.Sperre));
            rec.Beenden();
            // Was bei voller Schlange offen blieb, kommt aus dem Video. Ein Bild absichtlich wieder öffnen
            using (var db = Datenbank.Oeffnen(ablage.Datenbank)) db.Aendern("UPDATE frame SET ocr_state = 0 WHERE id = (SELECT max(id) FROM frame)");
            rec.Ocr.Nachholen(100);
            rec.Ocr.Leeren(TimeSpan.FromSeconds(10));
            pruefe("Offene Bilder nachgeholt", rec.Ocr.Zaehler is { Nachgeholt: > 0, Fehler: 0 });
        }
        using (var leser = new Leser(ablage))
        {
            var frames = leser.Frames(0, 4e9, "A");
            pruefe("Frames in der Datenbank", frames.Count > 0 && frames.All(f => f.Zeit > t + 100) && frames[0].Programm == "winword.exe");
            pruefe("Bildschirme", leser.Bildschirme(0, 4e9) is [{ Kuerzel: "d1", Name: "Links" }, { Kuerzel: "d2" }]);
            var treffer = leser.Suchen(Suchanfrage.Lesen("text app:word"), 0, 4e9);
            pruefe("Suche findet mit App-Filter", treffer.Count > 0 && treffer.All(x => x.AppName == "Word") && treffer[0].Auszug.Contains('\u0002'));
            pruefe("Gelöschtes ist auch im Volltext weg", leser.Abfrage("SELECT count(*) FROM frame_text WHERE rowid NOT IN (SELECT id FROM frame)", r => r.GetInt64(0))[0] == 0);
            pruefe("Detail mit Text", leser.Detail(treffer[0].Id) is { Ocr.Text: var x } && x.StartsWith("Text"));
            pruefe("Apps", leser.Apps(0, 4e9).Any(a => a is { Name: "Word", Programm: "winword.exe" }));
        }
        pruefe("Nichts offen geblieben", video.Alle.All(s => s.Zu) && Kern.Zustand(ablage)!.Lage == Lage.Beendet);
        pruefe("Bericht", Statusbericht.Erstellen(ablage, false) is { Frames: > 0, OcrOffen: 0, Lage.Art: LagebildArt.Gestoppt });
        pruefe("Messung", Messbericht.Erstellen(ablage, 7) is { AktiveMinuten: >= 0 });
        Directory.Delete(ordner, true);
    }

    private static void Aufbewahrung(Action<string, bool> pruefe)
    {
        var (ablage, ordner) = Ordner();
        ablage.Anlegen();
        var jetzt = Zeit.VonLokal(new DateTime(2026, 12, 20, 12, 0, 0));
        using (var index = new Chronos.Kern.Index(ablage.Datenbank))
        {
            for (var tag = 0; tag < 10; tag++)
            {
                var start = jetzt - tag * 86_400;
                var pfad = $"video/tag{tag}/1200-d1.mp4";
                Directory.CreateDirectory(Path.GetDirectoryName(ablage.Absolut(pfad))!);
                File.WriteAllBytes(ablage.Absolut(pfad), new byte[100_000]);
                var s = index.SegmentAnlegen(pfad, start, 10, 10, "A", "A");
                var f = index.FrameEinfuegen(new(s, 0, start, "a.exe", "A", "T"));
                index.OcrSpeichern(f, "A", start, new([new(0, 0, 1, 1, $"tag{tag}", 1)]), "A", "T");
                index.SegmentAbschliessen(s, start + 10);
            }
            // Gleicher Text und Titel wie vorher: kein zweiter Eintrag im Volltext
            var s0 = index.SegmentAnlegen("video/tag0/1300-d1.mp4", jetzt + 60, 10, 10, "A", "A");
            var f0 = index.FrameEinfuegen(new(s0, 0, jetzt + 60, "a.exe", "A", "T"));
            pruefe("Doppelter Text nur einmal im Index", !index.OcrSpeichern(f0, "A", jetzt + 60, new([new(0, 0, 1, 1, "tag0", 1)]), "A", "T"));
            pruefe("Gelöschter Frame ohne Volltext", !index.OcrSpeichern(9999, "A", jetzt + 70, new([new(0, 0, 1, 1, "weg", 1)]), "A", "T"));

            var a = new Aufraeumer(ablage, index);
            pruefe("Nur prüfen löscht nichts", a.Retention(7, null, jetzt, trocken: true).Segmente == 2 && File.Exists(ablage.Absolut("video/tag9/1200-d1.mp4")));
            pruefe("Alter", a.Retention(7, null, jetzt) is { Segmente: 2, Frames: 2 } && !Directory.Exists(ablage.Absolut("video/tag9")));
            var db = Datei.Groesse(ablage.Datenbank) + Datei.Groesse(ablage.Datenbank + "-wal");
            pruefe("Speicherdeckel, älteste zuerst", a.Retention(365, db + 350_000, jetzt) is { WegenDeckel: true, Segmente: 5 } && File.Exists(ablage.Absolut("video/tag2/1200-d1.mp4")));
            a.Retention(365, 0, jetzt);
            pruefe("Heute bleibt immer", File.Exists(ablage.Absolut("video/tag0/1200-d1.mp4")) && !File.Exists(ablage.Absolut("video/tag1/1200-d1.mp4")));
            File.WriteAllText(ablage.Absolut("video/tag0/verwaist.mp4"), "x");
            pruefe("Verwaiste Videos", a.VerwaisteVideosLoeschen() == 1 && File.Exists(ablage.Absolut("video/tag0/1200-d1.mp4")));
        }
        pruefe("Lesend wirklich nur lesend", Wirft(() => { using var db = Datenbank.Lesend(ablage.Datenbank); db.Aendern("DELETE FROM frame"); }));
        Directory.Delete(ordner, true);

        double L(int tag, int h) => Zeit.VonLokal(new DateTime(2026, 12, tag, h, 0, 0));
        pruefe("Fällig nie gelaufen, ab 3 Uhr, nach 24 h", Aufraeumer.Faellig(null, L(20, 1)) && Aufraeumer.Faellig(L(19, 22), L(20, 3))
               && !Aufraeumer.Faellig(L(19, 22), L(20, 2)) && !Aufraeumer.Faellig(L(20, 4), L(20, 23)) && Aufraeumer.Faellig(L(19, 1), L(20, 1)));
    }

    private static void Bilder(Action<string, bool> pruefe)
    {
        var zufall = new Random(3);
        var gleichmaessig = true;
        foreach (var (w, h, zw, zh) in new[] { (2560, 1440, 1920, 1080), (1367, 769, 1366, 768), (100, 80, 33, 32), (640, 400, 640, 200), (33, 32, 33, 32) })
        {
            var p = new byte[w * h * 4];
            Array.Fill(p, (byte)173);
            gleichmaessig &= new Bild(w, h, p).Verkleinern(zw, zh) is var z && z.Breite == zw && z.Hoehe == zh && z.Bgra.Where((_, i) => i % 4 != 3).All(b => b == 173);
        }
        pruefe("Gleichmässige Fläche bleibt gleich hell", gleichmaessig);
        // Mittelwert bleibt erhalten, ein Verlauf bleibt ein Verlauf
        var verlauf = new Bild(300, 90, [.. from y in Enumerable.Range(0, 90) from x in Enumerable.Range(0, 300) from k in Enumerable.Range(0, 4) select (byte)(x * 255 / 299)]);
        var klein = verlauf.Verkleinern(77, 31);
        pruefe("Verlauf bleibt steigend", Enumerable.Range(1, 76).All(x => klein.Bgra[x * 4] > klein.Bgra[(x - 1) * 4])
               && Math.Abs(klein.Bgra.Where((_, i) => i % 4 == 0).Average(b => (double)b) - verlauf.Bgra.Where((_, i) => i % 4 == 0).Average(b => (double)b)) < 1);

        var gross = new byte[2560 * 1440 * 4];
        zufall.NextBytes(gross);
        var bild = new Bild(2560, 1440, gross);
        bild.Hash(); bild.Verkleinern(1920, 1080);
        var uhr = System.Diagnostics.Stopwatch.StartNew();
        bild.Hash();
        var hashMs = uhr.Elapsed.TotalMilliseconds;
        uhr.Restart();
        bild.Verkleinern(1920, 1080);
        Console.WriteLine($"  2560×1440: Hash {hashMs:F0} ms, Verkleinern {uhr.Elapsed.TotalMilliseconds:F0} ms");
        var kopie = new Bild(2560, 1440, [.. gross]);
        kopie.Schwaerzen(new(100, 100, 4, 4));
        pruefe("Kleine Änderung unter der Schwelle", kopie.Hash().Abstand(bild.Hash()) < 0.012);
    }

    private static void Angaben(Action<string, bool> pruefe)
    {
        var datei = Path.Combine(Path.GetTempPath(), $"chronos-{Guid.NewGuid()}.json");
        File.WriteAllText(datei, "{ kaputt");
        pruefe("Kaputte Einstellungen bleiben erhalten", Json.LesenOderSichern<Zustand>(datei) is null && File.ReadAllText(datei + ".defekt") == "{ kaputt");
        File.Delete(datei); File.Delete(datei + ".defekt");
        pruefe("Uhr zurückgestellt: Aufräumen ist fällig", Aufraeumer.Faellig(2_000_000_000, 1_900_000_000));
        pruefe("Dauer", Zeitbereich.Dauer("15m") == 900 && Zeitbereich.Dauer("2h30m") == 9000 && Zeitbereich.Dauer("45") == 2700
               && Zeitbereich.Dauer("1 min") == 60 && Zeitbereich.Dauer("x") is null && Zeitbereich.Dauer("0") is null && Zeitbereich.Dauer("5m3") is null);
        var jetzt = Zeit.VonLokal(new DateTime(2026, 12, 21, 15, 0, 0));
        pruefe("Bereich heute", Zeitbereich.AusArgumenten("14:00", "14:20", null, null, jetzt) == (jetzt - 3600, jetzt - 2400));
        pruefe("Ganzer Tag", Zeitbereich.AusArgumenten(null, null, null, "20.12.2026", jetzt) is var (v, b) && b - v == 86_400);
        pruefe("Fehlerhafte Bereiche", Wirft(() => Zeitbereich.AusArgumenten("14:20", "14:00", null, null, jetzt)) && Wirft(() => Zeitbereich.AusArgumenten("14:00", null, null, null, jetzt))
               && Wirft(() => Zeitbereich.AusArgumenten("25:00", "26:00", null, null, jetzt)));

        static Zustand Z(Lage l, double vor = 2) => new() { Lage = l, Aktualisiert = 1000 - vor, LetzterScreenshot = 1000 - vor, LetzterFrame = 990 };
        LagebildArt Art(Zustand? z, bool lebt = true, bool erwartet = true) => Lagebild.Bestimmen(z, lebt, erwartet, 1000).Art;
        pruefe("Lagebild", Art(Z(Lage.Laeuft)) == LagebildArt.Laeuft && Art(Z(Lage.Laeuft), lebt: false) == LagebildArt.Warnung
               && Art(Z(Lage.Laeuft), false, false) == LagebildArt.Gestoppt && Art(Z(Lage.Laeuft, 45)) == LagebildArt.Warnung
               && Art(Z(Lage.Pausiert, 90)) == LagebildArt.Warnung && Art(Z(Lage.KeineFrames)) == LagebildArt.Warnung && Art(null) == LagebildArt.Ruht);
        pruefe("Sprache", Texte.Bestimmen(["fr-CH", "de-CH"]) == Sprache.De && Texte.Bestimmen(["it"]) == Sprache.En && Texte.AusKennung("en_GB") == Sprache.En);
        pruefe("Textreihenfolge", new OcrErgebnis([new(0.6, 0.9, 0.1, 0.02, "b", 1), new(0.1, 0.5, 0.1, 0.02, "c", 1), new(0.1, 0.905, 0.1, 0.02, "a", 1)]).Text == "a\nb\nc");
    }

    private static bool Wirft(Action a) { try { a(); return false; } catch (Exception) { return true; } }

    private static class Kern { public static Zustand? Zustand(Ablage a) => global::Chronos.Kern.Zustand.Lesen(a); }
}
