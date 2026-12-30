// KiTests.cs – KI: Adresse, Werkzeuge (Sperre, Zeitraum, Schwärzen), Ablauf mit Obergrenze, beide Schnittstellen, Markdown
// Kontext: Entwicklung. Temp-Ordner, nachgestellter Dienst und ein HttpListener auf 127.0.0.1, es geht nichts ins Netz.
// Übertragen aus Tests/ChronosKernTests/KITests.swift, das Schwärzen selbst prüft gemeinsam/schwaerzen.json.

using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Chronos.Kern;

static class KiTests
{
    private static readonly TimeZoneInfo Zuerich = TimeZoneInfo.FindSystemTimeZoneById("Europe/Zurich");
    private static Action<string, bool> pruefe = (_, _) => { };

    public static async Task Laufen(Action<string, bool> pruefe)
    {
        KiTests.pruefe = pruefe;
        var vorher = Texte.Aktuell;
        Texte.Aktuell = Sprache.De;
        try
        {
            Adressen();
            Konfigurationen();
            Suchen();
            Zeitraum();
            Gesperrt();
            UebersichtUndText();
            GeschwaerztVorDemKuerzen();
            Zeitangaben();
            await FragenUndNachfragen();
            await Obergrenzen();
            await NichtsGehtHinaus();
            await FehlerUndAbbruch();
            Verweise();
            Markdown();
            await DenkenAusWennVerlangt();
            await OpenAi();
            await Anthropic();
            await KopfUndFehler();
            await EchteVerbindung();
        }
        finally { Texte.Aktuell = vorher; }
    }

    // Hilfen

    private static void Gleich<T>(string was, T ist, T soll) =>
        pruefe(EqualityComparer<T>.Default.Equals(ist, soll) ? was : $"{was}\n  ist:  {ist}\n  soll: {soll}", EqualityComparer<T>.Default.Equals(ist, soll));

    private static void Enthaelt(string was, string text, string teil) => pruefe(text.Contains(teil) ? was : $"{was}: «{teil}» fehlt in\n{text}", text.Contains(teil));
    private static void Ohne(string was, string text, params string[] teile) =>
        pruefe($"{was}: enthält etwas Verbotenes", !teile.Any(t => text.Contains(t, StringComparison.OrdinalIgnoreCase)));

    private static async Task Wirft(string was, KiFehlerArt art, Func<Task> tun, string? detail = null, int? code = null)
    {
        try { await tun(); pruefe($"{was}: kein Fehler", false); }
        catch (KiFehler f) { Gleich(was, (f.Art, detail is null ? null : f.Detail, code is null ? null : (int?)f.Code), (art, detail, code)); }
    }

    private static double Zeitpunkt(int m, int t, int h, int min) => Zeit.VonLokal(new DateTime(2026, m, t, h, min, 0), Zuerich);

    private sealed record Abschnitt(string Von, string Bis, string Programm, string App, string Titel, Func<int, string> Text);

    /// <summary>17.12.2026, alle 10 s ein Frame, wie Testdaten.swift.</summary>
    private static readonly Abschnitt[] Tag =
    [
        new("08:00", "08:15", "msedge.exe", "Microsoft Edge", "Intune – contoso.onmicrosoft.com", i => $"Geräte Übersicht Contoso\nKonformität {i / 6}"),
        new("08:15", "08:30", "windowsterminal.exe", "Terminal", "ssh admin@SRV-FAB-01", i => $"admin@SRV-FAB-01:~$ df -h\nZeile {i}"),
        new("08:30", "08:40", "outlook.exe", "Microsoft Outlook", "Ticket #4711 Drucker Müller", _ => "Ticket #4711 Drucker Müller\nDer Drucker im 2. OG druckt nicht."),
    ];

    private sealed class Umgebung : IDisposable
    {
        public Ablage Ablage { get; } = new(Path.Combine(Path.GetTempPath(), $"chronos-ki-{Guid.NewGuid():N}"));
        public KiWerkzeuge Werkzeuge { get; }

        public Umgebung(Abschnitt[]? abschnitte = null, Func<string, string>? schwaerzen = null)
        {
            Ablage.Anlegen();
            using (var index = new Chronos.Kern.Index(Ablage.Datenbank))
            {
                foreach (var a in abschnitte ?? Tag)
                {
                    static double Um(string s) => Zeit.VonLokal(new DateTime(2026, 12, 17) + TimeSpan.Parse(s), Zuerich);
                    var start = Um(a.Von);
                    var segment = index.SegmentAnlegen($"video/2026-12-17/{a.Von.Replace(":", "")}-d1.mp4", start, 1920, 1200, "TEST-1", "Testbildschirm");
                    var i = 0;
                    for (var t = start; t < Um(a.Bis); t += 10, i++)
                    {
                        var id = index.FrameEinfuegen(new(segment, t - start, t, a.Programm, a.App, a.Titel));
                        var boxen = a.Text(i).Split('\n').Select((z, n) => new TextBox(0.1, 0.9 - n * 0.05, 0.5, 0.03, z, 1)).ToList();
                        index.OcrSpeichern(id, "TEST-1", t, new(boxen), a.App, a.Titel);
                    }
                    index.SegmentAbschliessen(segment, Um(a.Bis));
                }
            }
            Werkzeuge = new(Ablage, Zuerich) { Schwaerzen = schwaerzen ?? Schwaerzer.Schwaerzen };
        }

        public string Ruf(string name, string eingabe) => Werkzeuge.Ausfuehren(name, eingabe).Text;
        public void Dispose()
        {
            Werkzeuge.Dispose();
            Directory.Delete(Ablage.Ordner, recursive: true);
        }
    }

    // Konfiguration

    private static void Adressen()
    {
        Gleich("Adresse Basis", new KiAdresse(" https://api.langdock.com/openai/eu/v1/ ").Basis, "https://api.langdock.com/openai/eu/v1");
        Gleich("Adresse Endung", new KiAdresse("https://x.ch/v1/chat/completions").Url("models").AbsoluteUri, "https://x.ch/v1/models");
        Gleich("Adresse Ursprung", new KiAdresse("http://localhost:11434/v1").Ursprung, "http://localhost:11434");
        Gleich("Adresse Ursprung ohne Port", new KiAdresse("https://X.ch/v1").Ursprung, "https://x.ch");
        foreach (var s in new[] { "http://127.0.0.1:1234/v1", "http://[::1]:1234/v1" }) pruefe($"Lokal {s}", KiAdresse.Versuchen(s) is { Lokal: true });
        static KiAdressFehlerArt? Art(string s) { try { _ = new KiAdresse(s); return null; } catch (KiAdressFehler f) { return f.Art; } }
        foreach (var s in new[] { "http://192.168.1.5/v1", "http://localhost.evil.com/v1", "http://api.openai.com/v1", "http://127.0.0.2/v1" })
            Gleich($"Unverschlüsselt {s}", Art(s), KiAdressFehlerArt.Unverschluesselt);
        foreach (var s in new[] { "", "api.openai.com/v1", "ftp://x.ch", "https://", "https://nutzer:pw@x.ch/v1", "https://@x.ch/v1", "https://x.ch/v1?key=1", "https://x.ch/v1?",
                                  "https://x.ch/v1#a", "file:///etc", @"https://x.ch\@evil.com/v1", "https://x.ch/v 1", "/etc", @"\\server\freigabe" })
            Gleich($"Ungültig {s}", Art(s), KiAdressFehlerArt.Ungueltig);
    }

    private static void Konfigurationen()
    {
        var k = new KiKonfiguration();
        pruefe("Standard ist aus", !k.DarfVerbinden && !k.Bereit);
        k.Eingeschaltet = true;
        pruefe("Ohne Bestätigung keine Verbindung", !k.DarfVerbinden);
        k.BestaetigteAdresse = k.Adresse?.Basis;
        pruefe("Bestätigt, ohne Modell", k.DarfVerbinden && !k.Bereit);
        k.Modell = " gpt-x ";
        pruefe("Bereit", k.Bereit && k.Modell == "gpt-x");
        k.Vorlage = KiVorlage.Anthropic;
        pruefe("Anderer Dienst braucht neue Bestätigung", !k.DarfVerbinden && k.Modell == "");
        k.Vorlage = KiVorlage.Langdock;
        pruefe("Zurück zum bestätigten Dienst", k.Bereit);
        k.Eingeschaltet = false;
        pruefe("Ausgeschaltet", !k.DarfVerbinden);

        var pfad = Path.Combine(Path.GetTempPath(), $"chronos-ki-{Guid.NewGuid():N}.json");
        try
        {
            pruefe("Fehlende Datei heisst aus", !KiKonfiguration.Laden(pfad).Eingeschaltet);
            File.WriteAllText(pfad, "{kaputt");
            pruefe("Kaputte Datei heisst aus", !KiKonfiguration.Laden(pfad).Eingeschaltet);
            File.WriteAllText(pfad, """{"eingeschaltet":true,"vorlage":"gibtsnicht"}""");
            pruefe("Unbekannte Vorlage heisst aus", !KiKonfiguration.Laden(pfad).Eingeschaltet);
            // Datei vom Mac, unvollständig und mit null
            File.WriteAllText(pfad, """{"eingeschaltet":true,"vorlage":"eigene","eigeneSchnittstelle":"openai","eigeneAdresse":"https://x.ch/v1","bestaetigteAdresse":"https://x.ch/v1","modelle":{"https://x.ch/v1":"m"},"gesperrteApps":null}""");
            var m = KiKonfiguration.Laden(pfad);
            pruefe("Datei vom Mac", m.Bereit && m.Schnittstelle == KiSchnittstelle.Openai && m.GesperrteApps.Count == 0 && m.DienstName == "x.ch");
            m.GesperrteApps.Add("a.exe");
            m.Speichern(pfad);
            var text = File.ReadAllText(pfad);
            pruefe("Hin und zurück", KiKonfiguration.Laden(pfad) is { Bereit: true, GesperrteApps: ["a.exe"] });
            pruefe("Nur gespeicherte Felder", JsonNode.Parse(text)!.AsObject().Count == 8 && text.Contains("\"openai\""));
        }
        finally { File.Delete(pfad); }
    }

    // Werkzeuge

    private static void Suchen()
    {
        using var u = new Umgebung();
        // UND fände nichts, es kommt nie beides vor
        var e = u.Ruf("suchen", """{"begriffe":["Druck","Konformität","Quittenmus"]}""");
        Enthaelt("Suche ODER", e, "2 Fundstellen");
        Enthaelt("Suche Text", e, "Ticket #4711 Drucker Müller");
        Enthaelt("Suche Zeit", e, "17.12.2026 08:00–08:1");
        Gleich("Suche Belege", u.Werkzeuge.Gefunden.Count, 2);
        pruefe("Begriffe zum Hervorheben", u.Werkzeuge.Gefunden.Values.All(b => b.Begriffe.SequenceEqual(["druck", "konformität", "quittenmus"])));
        pruefe("Keine Treffer", u.Ruf("suchen", """{"begriffe":["Quittenmus"]}""").StartsWith("Keine Treffer"));
        Ohne("App-Filter", u.Ruf("suchen", """{"begriffe":["Drucker"],"app":"term"}"""), "Outlook");
        Enthaelt("Sonderzeichen", u.Ruf("suchen", """{"begriffe":["SRV-FAB-01","\" OR (","C:\\Windows*"]}"""), "Terminal");
        Enthaelt("Nur Zeichen", u.Ruf("suchen", """{"begriffe":["***"]}"""), "keine Wörter");
        Enthaelt("Auszug ohne Akzente", KiWerkzeuge.Auszug("eins\nzwei\nMÜLLER\nvier\nfünf", ["muller"], 12), "MÜLLER");
    }

    private static void Zeitraum()
    {
        using var u = new Umgebung();
        u.Werkzeuge.Eingrenzen(Zeitpunkt(12, 17, 8, 0), Zeitpunkt(12, 17, 8, 14), new());
        pruefe("Zeitraum Suche", u.Ruf("suchen", """{"begriffe":["Drucker","SRV-FAB-01"],"von":"2026-01-01","bis":"2026-12-31"}""").StartsWith("Keine Treffer"));
        var t = u.Ruf("tagesuebersicht", """{"von":"2026-12-17","bis":"2026-12-17"}""");
        Enthaelt("Zeitraum Übersicht", t, "Edge");
        Ohne("Zeitraum Übersicht", t, "Terminal");
        Enthaelt("Ausserhalb", u.Ruf("suchen", """{"begriffe":["x"],"von":"2026-12-18"}"""), "ausserhalb");
        // Ein früher gefundener Frame ist ausserhalb des neuen Zeitraums nicht mehr lesbar
        var id = u.Werkzeuge.Gefunden.Keys.First();
        u.Werkzeuge.Eingrenzen(Zeitpunkt(12, 17, 8, 30), Zeitpunkt(12, 17, 9, 0), new());
        Gleich("Früher gefunden", u.Ruf("text_lesen", $$"""{"frames":[{{id}}]}"""), $"F{id}: nicht verfügbar.");
    }

    private static void Gesperrt()
    {
        using var u = new Umgebung();
        u.Ruf("suchen", """{"begriffe":["Drucker"]}""");
        var id = u.Werkzeuge.Gefunden.Keys.First();
        foreach (var sperre in new[] { new KiSperre(["Outlook.EXE"]), new KiSperre(titel: ["DRUCKER MÜLLER"]) })
        {
            u.Werkzeuge.Eingrenzen(0, double.MaxValue, sperre);
            pruefe("Gesperrt Suche", u.Ruf("suchen", """{"begriffe":["Drucker"]}""").StartsWith("Keine Treffer"));
            var t = u.Ruf("tagesuebersicht", """{"von":"2026-12-17","bis":"2026-12-17"}""");
            Enthaelt("Gesperrt Übersicht", t, "Terminal");
            Ohne("Gesperrt Übersicht", t, "Outlook", "Drucker");
            Ohne("Gesperrt Text", u.Ruf("text_lesen", $$"""{"frames":[{{id}}]}"""), "Drucker");
        }
        // Ausnahmen der Aufnahme gelten auch für ältere Frames, private Fenster ebenso
        var k = new Konfiguration();
        k.AusgenommeneApps.Add("WindowsTerminal.exe");
        k.AusgenommeneTitel.Add("intune");
        k.Speichern(u.Ablage.Einstellungen);
        u.Werkzeuge.Eingrenzen(0, double.MaxValue, KiSperre.Laden(new(), u.Ablage));
        pruefe("Ausnahmen der Aufnahme", u.Ruf("suchen", """{"begriffe":["SRV-FAB-01","Konformität"]}""").StartsWith("Keine Treffer"));
        pruefe("Privates Fenster", new KiSperre(new(), new Konfiguration { AusgenommeneTitel = ["InPrivate"] }).Gilt("msedge.exe", "Neuer Tab – [inprivate]"));
        pruefe("Gleiche Sperre", new KiSperre(["B", "a"]).Equals(new KiSperre(["A", "b", ""])) && !new KiSperre(["a"]).Equals(new KiSperre(["b"])));
        File.WriteAllText(u.Ablage.Einstellungen, "{kaputt");
        KiFehlerArt? art = null;
        try { KiSperre.Laden(new(), u.Ablage); } catch (KiFehler f) { art = f.Art; }
        Gleich("Kaputte Einstellungen: nichts geht hinaus", art, KiFehlerArt.Lokal);
    }

    private static void UebersichtUndText()
    {
        using var u = new Umgebung();
        var t = u.Ruf("tagesuebersicht", """{"von":"2026-12-17T08:10","bis":"2026-12-17T08:35"}""");
        Enthaelt("Übersicht 1", t, "08:15–08:29 (15 min) | Terminal | ssh admin@SRV-FAB-01");
        Enthaelt("Übersicht 2", t, "08:30–08:35 (5 min) | Microsoft Outlook");
        var id = u.Werkzeuge.Gefunden.Values.First(b => b.AppName == "Terminal").Id;
        Enthaelt("Text lesen", u.Ruf("text_lesen", $$"""{"frames":["F{{id}}"]}"""), "df -h");
        Enthaelt("Unbekannter Frame", u.Ruf("text_lesen", """{"frames":[999999]}"""), "nicht verfügbar");
        Enthaelt("Zu lang", u.Ruf("tagesuebersicht", """{"von":"2026-01-01","bis":"2026-12-31"}"""), "31 Tage");
        Enthaelt("Keine Zeit", u.Ruf("tagesuebersicht", """{"von":"gestern","bis":"2026-12-17"}"""), "keine Zeitangabe");
        Enthaelt("Kein JSON", u.Ruf("suchen", "{kaputt"), "JSON");
        Enthaelt("Kein Werkzeug", u.Ruf("loeschen", "{}"), "gibt es nicht");
        Enthaelt("Unsinnige Zeit", u.Ruf("tagesuebersicht", """{"von":"0001-01-01","bis":"9999-12-31"}"""), "Fehler");
    }

    private static void GeschwaerztVorDemKuerzen()
    {
        var lang = string.Concat(Enumerable.Repeat("Zahlung Miete ", 13));
        using var u = new Umgebung([new("08:00", "08:02", "bank.exe", "Bank", "CH93 0076 2011 6238 5295 7",
                                        _ => $"{lang}CH93 0076 2011 6238 5295 7\nPasswort: Sommer2026!")]);
        var a = u.Ruf("suchen", """{"begriffe":["Zahlung"]}""");
        var b = u.Ruf("text_lesen", $$"""{"frames":[{{u.Werkzeuge.Gefunden.Keys.First()}}]}""");
        var c = u.Ruf("tagesuebersicht", """{"von":"2026-12-17","bis":"2026-12-17"}""");
        foreach (var t in new[] { a, b, c }) Ohne("Geschwärzt vor dem Kürzen", t, "CH93", "0076", "Sommer");
        Enthaelt("Schwärzung sichtbar", b, "[IBAN geschwärzt]");
    }

    private static void Zeitangaben()
    {
        double? Z(string s, bool ende) => KiWerkzeuge.ZeitLesen(s, ende, Zuerich);
        Gleich("Datum", Z("2026-12-17", false), Zeitpunkt(12, 17, 0, 0));
        Gleich("Datum Ende", Z("2026-12-17", true), Zeitpunkt(12, 18, 0, 0));
        Gleich("Datum und Zeit", Z("2026-12-17 08:30", true), Zeitpunkt(12, 17, 8, 30));
        Gleich("Mit Zone", Z("2026-12-17T07:30:00Z", false), Zeitpunkt(12, 17, 8, 30));
        Gleich("Mit Versatz", Z("2026-12-17T08:30:00+01:00", false), Zeitpunkt(12, 17, 8, 30));
        Gleich("Andere Schreibweise", Z("17.12.2026", false), null);
        Gleich("Hinweis", KiGespraech.Hinweis(Zeitpunkt(12, 17, 8, 30), Zeitpunkt(12, 16, 0, 0), Zeitpunkt(12, 17, 0, 0), Zuerich),
               "Jetzt ist Donnerstag, 17. Dezember 2026, 08:30, Zeitzone Europe/Zurich. Durchsuchbar ist nur der Zeitraum von 16.12.2026 00:00 bis 17.12.2026 00:00.");
    }

    // Gespräch

    /// <summary>Dienst mit vorbereiteten Antworten. Die letzte wiederholt sich.</summary>
    private sealed class Drehbuch(params KiAntwort[] antworten) : IKiDienst
    {
        public Queue<KiAntwort> Rest = new(antworten);
        public readonly List<KiAnfrage> Anfragen = [];
        public Task<KiAntwort> Antworten(KiAnfrage a, Action<string> text, CancellationToken ct)
        {
            Anfragen.Add(a);
            var r = Rest.Count > 1 ? Rest.Dequeue() : Rest.Peek();
            if (r.Text != "") text(r.Text);
            return Task.FromResult(r);
        }
        public Task<List<string>> Modelle(CancellationToken ct) => Task.FromResult<List<string>>(["a"]);
    }

    private static KiAntwort Aufruf(string id = "1", string text = "Ich suche.") =>
        new([new KiTeil.Denken("{\"type\":\"thinking\"}"), new KiTeil.Text(text), new KiTeil.Aufruf(id, "suchen", """{"begriffe":["Drucker"]}""")], KiEnde.Werkzeuge);
    private static readonly KiAntwort Antwort = new([new KiTeil.Text("Am 17.12. [F1]")], KiEnde.Fertig);

    private static void Nichts(KiEreignis _) { }

    private static async Task FragenUndNachfragen()
    {
        using var u = new Umgebung();
        var d = new Drehbuch(Aufruf(), Antwort, Antwort);
        var g = new KiGespraech(new(d, () => true), u.Werkzeuge);
        var text = "";
        var gesendet = new List<KiGesendet>();
        void Melden(KiEreignis e)
        {
            if (e is KiEreignis.Text t) text += t.Neu;
            else if (e is KiEreignis.Verwerfen) text = "";
            else if (e is KiEreignis.Gesendet s) gesendet.Add(s.Auszug);
        }
        Gleich("Antwort", await g.Fragen("Wo?", "Jetzt", Melden), new KiErgebnis("Am 17.12. [F1]", false, false));
        Gleich("Zwischenbemerkung verworfen", text, "Am 17.12. [F1]");
        var hinaus = (KiTeil.Ergebnis)d.Anfragen[1].Nachrichten[^1].Teile[0];
        pruefe("Angezeigt wird genau das Gesendete", gesendet.Select(s => s.Text).SequenceEqual([hinaus.Inhalt]) && hinaus.Inhalt.Contains("Drucker Müller"));
        // Innerhalb der Frage bleibt der Denkblock, bei der Nachfrage fällt er weg, der Auszug geht erneut mit
        pruefe("Denkblock bleibt", d.Anfragen[1].Nachrichten[1].Teile.Any(t => t is KiTeil.Denken));
        await g.Fragen("Und wann?", "Jetzt", Melden);
        var alles = d.Anfragen[2].Nachrichten;
        Gleich("Verlauf", alles.Count, 5);
        pruefe("Denkblock fällt weg", !alles.SelectMany(n => n.Teile).Any(t => t is KiTeil.Denken));
        pruefe("Auszug geht erneut mit", alles.SelectMany(n => n.Teile).Contains(new KiTeil.Ergebnis("1", hinaus.Inhalt)));
        Ohne("Anleitung", KiGespraech.System, "auf ihrem Mac");
    }

    private static async Task Obergrenzen()
    {
        using var u = new Umgebung();
        Gleich("Standard der Obergrenze", new KiGrenze(), new KiGrenze(12, 80_000));
        var d = new Drehbuch(Aufruf("1"), Aufruf("2"), Antwort);
        var g = new KiGespraech(new(d, () => true), u.Werkzeuge, new(Aufrufe: 2));
        pruefe("Obergrenze gemeldet", (await g.Fragen("Wo?", "", Nichts)).Grenze);
        pruefe("Werkzeuge zuletzt verboten", d.Anfragen.Select(a => a.WerkzeugeErlaubt).SequenceEqual([true, true, false]));
        pruefe("Weitersuchen mit neuem Vorrat", !(await g.Fragen("weiter", "", Nichts)).Grenze);

        // Auch wenn der Dienst das Verbot ignoriert
        d = new Drehbuch(Aufruf(text: "Mehr weiss ich nicht."));
        g = new(new(d, () => true), u.Werkzeuge, new(8, 100));
        var gesendet = new List<KiGesendet>();
        var r = await g.Fragen("Wo?", "", e => { if (e is KiEreignis.Gesendet s) gesendet.Add(s.Auszug); });
        pruefe("Obergrenze Zeichen", r is { Grenze: true, Text: "Mehr weiss ich nicht." } && d.Anfragen.Count == 2);
        pruefe("Gekürzt", gesendet is [{ Text.Length: < 300 }]);
        pruefe("Kein offener Aufruf im Verlauf", !g.Nachrichten[^1].Teile.Any(t => t is KiTeil.Aufruf));

        // Mehr Aufrufe auf einmal als erlaubt
        d = new Drehbuch(new([.. Enumerable.Range(0, 4).Select(i => new KiTeil.Aufruf($"{i}", "suchen", """{"begriffe":["Drucker"]}"""))], KiEnde.Werkzeuge), Antwort);
        await new KiGespraech(new(d, () => true), u.Werkzeuge, new(Aufrufe: 2)).Fragen("Wo?", "", Nichts);
        Gleich("Nicht ausgeführt", d.Anfragen[1].Nachrichten[^1].Teile.Count(t => ((KiTeil.Ergebnis)t).Inhalt.StartsWith("Nicht ausgeführt")), 2);
    }

    private static async Task NichtsGehtHinaus()
    {
        using var u = new Umgebung();
        var d = new Drehbuch(Antwort);
        await Wirft("Ausgeschaltet: Frage", KiFehlerArt.NichtErlaubt, () => new KiGespraech(new(d, () => false), u.Werkzeuge).Fragen("Wo?", "", Nichts));
        await Wirft("Ausgeschaltet: Modelle", KiFehlerArt.NichtErlaubt, () => new KiTuer(d, () => false).Modelle());
        Gleich("Ausgeschaltet: nichts hinaus", d.Anfragen.Count, 0);

        // Mitten in der Frage ausgeschaltet
        var an = true;
        d = new Drehbuch(Aufruf(), Antwort);
        await Wirft("Unterwegs ausgeschaltet", KiFehlerArt.NichtErlaubt, () => new KiGespraech(new(d, () => an), u.Werkzeuge).Fragen("Wo?", "", e => { if (e is KiEreignis.Gesendet) an = false; }));
        Gleich("Unterwegs ausgeschaltet: nur die erste Anfrage", d.Anfragen.Count, 1);

        // Schwärzen bleibt hängen, im Werkzeug und an der Tür
        static string Haengt(string t) => t.Contains("Drucker") ? throw new RegexMatchTimeoutException() : t;
        using var v = new Umgebung(schwaerzen: Haengt);
        d = new Drehbuch(Aufruf(), Antwort);
        await Wirft("Schwärzen hängt im Werkzeug", KiFehlerArt.NichtGeschwaerzt, () => new KiGespraech(new(d, () => true), v.Werkzeuge).Fragen("Wo?", "", Nichts));
        Gleich("Schwärzen hängt im Werkzeug: nichts hinaus", d.Anfragen.Count, 1);
        pruefe("Ungeschwärztes ist kein Beleg", v.Werkzeuge.Gefunden.Count == 0);
        d = new Drehbuch(Aufruf(), Antwort);
        await Wirft("Schwärzen hängt an der Tür", KiFehlerArt.NichtGeschwaerzt, () => new KiGespraech(new(d, () => true) { Schwaerzen = Haengt }, u.Werkzeuge).Fragen("Wo?", "", Nichts));
        Gleich("Schwärzen hängt an der Tür: nichts hinaus", d.Anfragen.Count, 1);
    }

    private static async Task FehlerUndAbbruch()
    {
        using var u = new Umgebung();
        var d = new Drehbuch(Antwort);
        var g = new KiGespraech(new(d, () => true), u.Werkzeuge);
        await g.Fragen("Eins", "", Nichts);
        var vorher = g.Nachrichten.ToList();
        d.Rest = new([Aufruf(), new([], KiEnde.Abgelehnt)]);
        await Wirft("Abgelehnt", KiFehlerArt.Abgelehnt, () => g.Fragen("Zwei", "", Nichts));
        pruefe("Verlauf nach Ablehnung", g.Nachrichten.SequenceEqual(vorher));
        d.Rest = new([new KiAntwort([], KiEnde.Fertig)]);
        await Wirft("Leer", KiFehlerArt.Leer, () => g.Fragen("Drei", "", Nichts));
        d.Rest = new([Aufruf(), Antwort]);
        using var ab = new CancellationTokenSource();
        var n = d.Anfragen.Count;
        var abgebrochen = false;
        try { await g.Fragen("Vier", "", e => { if (e is KiEreignis.Verwerfen) ab.Cancel(); }, ab.Token); } catch (OperationCanceledException) { abgebrochen = true; }
        pruefe("Abbruch zwischen den Schritten", abgebrochen && d.Anfragen.Count == n + 1 && g.Nachrichten.SequenceEqual(vorher));
    }

    private static void Verweise()
    {
        var (t, ids) = KiVerweise.Aufloesen("Am Montag [F12]. Dann [F7, F12] und [F99] sowie (F7).", new HashSet<long> { 7, 12 });
        pruefe("Verweise Reihenfolge", ids.SequenceEqual([12, 7]));
        Gleich("Verweise Text", t, "Am Montag\u00a0[1](chronos-beleg:12). Dann\u00a0[2](chronos-beleg:7)\u00a0[1](chronos-beleg:12) und sowie\u00a0[2](chronos-beleg:7).");
        Gleich("Angefangener Verweis", KiVerweise.Aufloesen("Text [F1", new HashSet<long> { 1 }).Text, "Text");
        Gleich("Unbekannter Verweis", KiVerweise.Aufloesen("Taste [F5] nicht", new HashSet<long>()).Text, "Taste nicht");
    }

    private static void Markdown()
    {
        var b = KiMarkdown.Bloecke("Erster\nAbsatz\n\n## Titel\n- eins\n  weiter\n  - innen\n2. zwei\n```\nx  y\n```\nEnde");
        pruefe("Blöcke", b.SequenceEqual(
        [
            new KiBlock.Absatz("Erster\nAbsatz"), new KiBlock.Titel("Titel"), new KiBlock.Punkt("eins\nweiter", 0, null), new KiBlock.Punkt("innen", 1, null),
            new KiBlock.Punkt("zwei", 0, 2), new KiBlock.Code("x  y"), new KiBlock.Absatz("Ende"),
        ]));
        void L(string text, params KiLauf[] soll)
        {
            var ist = KiMarkdown.Laeufe(text);
            pruefe($"Markdown {text} → {string.Join(" ", ist)}", ist.SequenceEqual(soll));
        }
        L("a **b *c*** `d*e*`", new("a "), new("b ", Fett: true), new("c", Fett: true, Kursiv: true), new(" "), new("d*e*", Code: true));
        L("Text\u00a0[1](chronos-beleg:12).", new("Text\u00a0"), new("1", Beleg: 12), new("."));
        L("[Klick](https://evil.com/?q=1) ![Bild](https://evil.com/a.png)", new KiLauf("Klick Bild"));
        L("2 * 3 * 4 und snake_case_name \\*x\\*", new KiLauf("2 * 3 * 4 und snake_case_name *x*"));
    }

    // HTTP

    /// <summary>Stellt den Server nach. Antworten nach Adresse, die Anfragen bleiben zum Prüfen.</summary>
    private sealed class Server : HttpMessageHandler
    {
        public readonly Dictionary<string, (int Code, string Text)> Antworten = [];
        public readonly List<(HttpRequestMessage Anfrage, string Url, JsonObject Koerper)> Anfragen = [];
        public int Anzahl(string u) => Anfragen.Count(a => a.Url == u);

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken ct)
        {
            var u = r.RequestUri!.AbsoluteUri;
            var k = r.Content is null ? [] : JsonNode.Parse(await r.Content.ReadAsStringAsync(ct))!.AsObject();
            Anfragen.Add((r, u, k));
            var (code, text) = Antworten.GetValueOrDefault($"{u} {(string?)k["reasoning_effort"]}", Antworten.GetValueOrDefault(u, (404, "")));
            return new((HttpStatusCode)code) { Content = new StringContent(text) };
        }
    }

    private static readonly KiAnfrage Frage = new("S",
    [
        new(KiRolle.Nutzer, [new KiTeil.Text("Wo?")]),
        new(KiRolle.Ki, [new KiTeil.Denken("""{"type":"thinking","thinking":"","signature":"abc"}"""), new KiTeil.Aufruf("a1", "suchen", """{"begriffe":["x"]}""")]),
        new(KiRolle.Nutzer, [new KiTeil.Ergebnis("a1", "Treffer")]),
    ], KiWerkzeuge.Beschreibungen, true);

    private static KiHttpDienst Dienst(Server s, string host, KiSchnittstelle art = KiSchnittstelle.Openai, string? schluessel = "geheim") =>
        new(new($"https://{host}/v1/"), art, "m", schluessel, s);
    private static Task<KiAntwort> Fragen(KiHttpDienst d, KiAnfrage? a = null, Action<string>? text = null) => d.Antworten(a ?? Frage, text ?? (_ => { }), default);
    private static string? Kopf(HttpRequestMessage r, string name) => r.Headers.TryGetValues(name, out var w) ? string.Join(",", w) : null;

    /// <summary>Neuere OpenAI-Modelle: Werkzeuge nur mit reasoning_effort none. Einmal wiederholen, danach merken.</summary>
    private static async Task DenkenAusWennVerlangt()
    {
        var s = new Server();
        const string u = "https://denk.test/v1/chat/completions", v = "https://denk2.test/v1/chat/completions", w = "https://denk3.test/v1/chat/completions";
        s.Antworten[u] = (400, """{"error":{"message":"400 On this model, function tools conflict with the default 'reasoning_effort' in Chat Completions."}}""");
        s.Antworten[u + " none"] = (200, "data: {\"choices\":[{\"delta\":{\"content\":\"Gut\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
        Gleich("Denken aus", (await Fragen(Dienst(s, "denk.test"))).Text, "Gut");
        pruefe("Denken aus: zweite Anfrage", s.Anzahl(u) == 2 && (string?)s.Anfragen[^1].Koerper["reasoning_effort"] == "none");
        await Fragen(Dienst(s, "denk.test"));
        Gleich("Denken aus: gemerkt", s.Anzahl(u), 3);
        s.Antworten[v] = (400, """{"error":{"message":"reasoning_effort unsupported"}}""");
        await Wirft("Denken aus hilft nicht", KiFehlerArt.Dienst, () => Fragen(Dienst(s, "denk2.test")), "reasoning_effort unsupported", 400);
        Gleich("Denken aus: keine Schleife", s.Anzahl(v), 2);
        s.Antworten[w] = (400, """{"error":{"message":"kaputt"}}""");
        await Wirft("Anderer Fehler 400", KiFehlerArt.Dienst, () => Fragen(Dienst(s, "denk3.test")), "kaputt", 400);
        pruefe("Anderer Fehler: nicht wiederholt", s.Anzahl(w) == 1 && s.Anfragen[^1].Koerper["reasoning_effort"] is null);
    }

    private static async Task OpenAi()
    {
        var s = new Server();
        s.Antworten["https://o1.test/v1/chat/completions"] = (200, """
            : ping

            data: {"choices":[{"delta":{"role":"assistant","content":"Ich "}}]}

            data: {"choices":[{"delta":{"content":"süche§."}}]}

            data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"suchen","arguments":""}}]}}]}

            data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\"begriffe\":"}}]}}]}

            data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"[\"a\"]}"}},{"index":1,"id":"c2","function":{"name":"text_lesen","arguments":"{}"}}]}}]}

            data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

            data: [DONE]

            """.Replace('§', '\u2028'));
        var text = "";
        var a = await Fragen(Dienst(s, "o1.test"), text: t => text += t);
        Gleich("OpenAI Streaming", text, "Ich süche\u2028.");
        pruefe("OpenAI Antwort", a.Ende == KiEnde.Werkzeuge && a.Teile.SequenceEqual(
            [new KiTeil.Text("Ich süche\u2028."), new KiTeil.Aufruf("c1", "suchen", """{"begriffe":["a"]}"""), new KiTeil.Aufruf("c2", "text_lesen", "{}")]));
        var (r, _, k) = s.Anfragen[0];
        Gleich("OpenAI Schlüssel", Kopf(r, "Authorization"), "Bearer geheim");
        Gleich("OpenAI Rollen", string.Join(" ", k["messages"]!.AsArray().Select(n => (string?)n!["role"])), "system user assistant tool");
        Gleich("OpenAI Bezug", (string?)k["messages"]![3]!["tool_call_id"], "a1");
        pruefe("OpenAI Werkzeuge", k["tools"]!.AsArray().Count == 3 && (string?)k["tool_choice"] == "auto");
        pruefe("OpenAI nur bekannte Felder", !k.ContainsKey("stream_options") && !k.ContainsKey("max_tokens"));
        pruefe("Schemas", KiWerkzeuge.Beschreibungen.All(w => (string?)JsonNode.Parse(w.Schema)!["type"] == "object"));
    }

    private static async Task Anthropic()
    {
        var s = new Server();
        s.Antworten["https://a1.test/v1/messages"] = (200, """
            event: message_start
            data: {"type":"message_start","message":{"id":"m"}}

            data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}

            data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig"}}

            data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

            data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hallo"}}

            data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"t1","name":"suchen","input":{}}}

            data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"begriffe\":[\"a\"]}"}}

            data: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}

            data: {"type":"message_stop"}

            """);
        var a = await Fragen(Dienst(s, "a1.test", KiSchnittstelle.Anthropic), Frage with { WerkzeugeErlaubt = false });
        pruefe("Anthropic Antwort", a.Ende == KiEnde.Werkzeuge && a.Text == "Hallo" && a.Teile.Count == 3);
        pruefe("Anthropic Denkblock", JsonNode.DeepEquals(JsonNode.Parse(((KiTeil.Denken)a.Teile[0]).Json), JsonNode.Parse("""{"signature":"sig","thinking":"","type":"thinking"}""")));
        Gleich("Anthropic Aufruf", a.Teile[2], new KiTeil.Aufruf("t1", "suchen", """{"begriffe":["a"]}"""));
        var (r, _, k) = s.Anfragen[0];
        pruefe("Anthropic Schlüssel", Kopf(r, "x-api-key") == "geheim" && Kopf(r, "Authorization") is null);
        Gleich("Anthropic Version", Kopf(r, "anthropic-version"), "2023-06-01");
        Gleich("Anthropic Werkzeuge verboten", (string?)k["tool_choice"]!["type"], "none");
        var ki = k["messages"]![1]!["content"]!;
        pruefe("Anthropic Verlauf", (string?)ki[0]!["signature"] == "abc" && (string?)ki[1]!["input"]!["begriffe"]![0] == "x"
                                    && (string?)k["messages"]![2]!["content"]![0]!["tool_use_id"] == "a1");
    }

    private static async Task KopfUndFehler()
    {
        var s = new Server();
        s.Antworten["https://api.langdock.com/v1/models"] = (200, """{"data":[{"id":"b10"},{"id":"b9"},{"id":"a"},{"id":"a"}]}""");
        Gleich("Modelle", string.Join(" ", await Dienst(s, "api.langdock.com", KiSchnittstelle.Anthropic).Modelle(default)), "a b9 b10");
        pruefe("Langdock mit Bearer", Kopf(s.Anfragen[0].Anfrage, "Authorization") == "Bearer geheim" && Kopf(s.Anfragen[0].Anfrage, "x-api-key") is null);
        await Dienst(s, "api.langdock.com", schluessel: "").Modelle(default);
        pruefe("Ohne Schlüssel kein Kopf", Kopf(s.Anfragen[1].Anfrage, "Authorization") is null);
        await Wirft("Unerlaubte Zeichen im Schlüssel", KiFehlerArt.Schluessel, () => Dienst(s, "api.langdock.com", schluessel: "ge\nheim").Modelle(default));
        Gleich("Unerlaubte Zeichen im Schlüssel: nichts hinaus", s.Anfragen.Count, 2);

        foreach (var (n, art, detail) in new[] { (401, KiFehlerArt.Schluessel, ""), (404, KiFehlerArt.NichtGefunden, ""), (429, KiFehlerArt.Limit, ""), (302, KiFehlerArt.Umleitung, ""), (500, KiFehlerArt.Dienst, "kaputt …") })
        {
            s.Antworten[$"https://f{n}.test/v1/chat/completions"] = (n, """{"error":{"message":"kaputt geheim"}}""");
            await Wirft($"HTTP {n}", art, () => Fragen(Dienst(s, $"f{n}.test")), detail);
        }
        // Abbruch mittendrin und Fehler im Strom
        s.Antworten["https://halb.test/v1/chat/completions"] = (200, "data: {\"choices\":[{\"delta\":{\"content\":\"Hal\"}}]}\n\n");
        await Wirft("Abgerissen", KiFehlerArt.Unverstaendlich, () => Fragen(Dienst(s, "halb.test")));
        s.Antworten["https://strom.test/v1/messages"] = (200, "data: {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}\n\n");
        await Wirft("Fehler im Strom", KiFehlerArt.Dienst, () => Fragen(Dienst(s, "strom.test", KiSchnittstelle.Anthropic)), "Overloaded", 0);
        s.Antworten["https://html.test/v1/chat/completions"] = (200, "<html>Anmelden</html>");
        await Wirft("Anmeldeseite statt Antwort", KiFehlerArt.Unverstaendlich, () => Fragen(Dienst(s, "html.test")));
        s.Antworten["https://quatsch.test/v1/chat/completions"] = (200, "data: {kaputt\n\n");
        await Wirft("Kaputtes JSON", KiFehlerArt.Unverstaendlich, () => Fragen(Dienst(s, "quatsch.test")));
    }

    /// <summary>Der echte Verbindungsweg gegen einen Server auf 127.0.0.1: Umleitung, Cookies, Streaming, Abbruch.</summary>
    private static async Task EchteVerbindung()
    {
        var (server, port) = Starten();
        using var __ = server;
        var pfade = new List<string>();
        var keks = false;
        var weiter = new TaskCompletionSource();
        async Task Bedienen(HttpListenerContext c)
        {
            var pfad = c.Request.Url!.AbsolutePath;
            lock (pfade) pfade.Add(pfad);
            keks |= c.Request.Headers["Cookie"] is not null;
            c.Response.AddHeader("Set-Cookie", "spur=1; Path=/");
            if (pfad == "/um/models") { c.Response.StatusCode = 302; c.Response.AddHeader("Location", $"http://127.0.0.1:{port}/fremd/models"); }
            else if (pfad.EndsWith("/models")) c.Response.OutputStream.Write("""{"data":[{"id":"x"}]}"""u8);
            else
            {
                var teil = Encoding.UTF8.GetBytes("data: {\"choices\":[{\"delta\":{\"content\":\"Grüezi\"}}]}\n");
                // Mitten im ü trennen
                var i = Array.IndexOf(teil, (byte)0xC3) + 1;
                await c.Response.OutputStream.WriteAsync(teil.AsMemory(0, i));
                await c.Response.OutputStream.FlushAsync();
                await Task.Delay(50);
                await c.Response.OutputStream.WriteAsync(teil.AsMemory(i));
                await c.Response.OutputStream.FlushAsync();
                await weiter.Task;
                await c.Response.OutputStream.WriteAsync("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\ndata: [DONE]\n"u8.ToArray());
            }
            c.Response.Close();
        }
        var laeuft = Task.Run(async () =>
        {
            while (true)
            {
                HttpListenerContext c;
                try { c = await server.GetContextAsync(); } catch (Exception e) when (e is HttpListenerException or ObjectDisposedException or InvalidOperationException) { return; }
                _ = Task.Run(async () => { try { await Bedienen(c); } catch (Exception e) when (e is HttpListenerException or IOException or ObjectDisposedException or InvalidOperationException) { } });
            }
        });
        KiHttpDienst D(string pfad) => new(new($"http://127.0.0.1:{port}/{pfad}"), KiSchnittstelle.Openai, "m", null);

        await Wirft("Folgt keiner Umleitung", KiFehlerArt.Umleitung, () => D("um").Modelle(default));
        pruefe("Fremde Adresse nie gefragt", !pfade.Contains("/fremd/models"));
        Gleich("Modelle über HTTP", string.Join(" ", await D("v1").Modelle(default)), "x");
        pruefe("Keine Cookies", !keks);

        // Text kommt an, bevor die Antwort fertig ist
        var erster = new TaskCompletionSource<string>();
        var antwort = D("v1").Antworten(Frage, t => erster.TrySetResult(t), default);
        Gleich("Streaming über HTTP", await erster.Task.WaitAsync(TimeSpan.FromSeconds(10)), "Grüezi");
        pruefe("Antwort noch offen", !antwort.IsCompleted);
        weiter.SetResult();
        Gleich("Antwort über HTTP", (await antwort.WaitAsync(TimeSpan.FromSeconds(10))).Text, "Grüezi");

        weiter = new();
        using var ab = new CancellationTokenSource();
        var abgebrochen = false;
        try { await D("v1").Antworten(Frage, _ => ab.Cancel(), ab.Token).WaitAsync(TimeSpan.FromSeconds(10)); } catch (OperationCanceledException) { abgebrochen = true; }
        pruefe("Abbruch während der Antwort", abgebrochen);
        weiter.SetResult();
        server.Stop();
        await laeuft;
        await Wirft("Kein Server", KiFehlerArt.KeineVerbindung, () => D("v1").Modelle(default));
    }

    private static (HttpListener, int) Starten()
    {
        for (var versuch = 1; ; versuch++)
        {
            using var frei = new TcpListener(IPAddress.Loopback, 0);
            frei.Start();
            var port = ((IPEndPoint)frei.LocalEndpoint).Port;
            frei.Stop();
            var s = new HttpListener();
            s.Prefixes.Add($"http://127.0.0.1:{port}/");
            try { s.Start(); return (s, port); } catch (HttpListenerException) when (versuch < 5) { }
        }
    }
}
