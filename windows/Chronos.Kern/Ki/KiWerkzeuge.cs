// KiWerkzeuge.cs – was die KI auf diesem PC tun darf: suchen, Zeitraum überblicken, Text eines Frames lesen
// Kontext: Benutzerkontext, nur Oberfläche. Liest index.db nur (eigene Verbindung, damit die Suche im Fenster nicht wartet).
// Gleich wie Sources/ChronosKern/KI/KIWerkzeuge.swift. Hier und nur hier werden durchgesetzt:
//   - der gewählte Zeitraum als harte Grenze
//   - „Nicht für KI“ sowie die Ausnahmen der Aufnahme (auch für Frames von vor der Ausnahme)
//   - das Schwärzen, immer am ganzen Text und vor dem Kürzen
// Gesperrte Frames werden nie erwähnt. Grenze der Sperre: Ein Frame zeigt den ganzen Bildschirm, bekannt ist aber nur
// das vorderste Fenster. Text eines gesperrten Fensters im Hintergrund kann darum in einem anderen Frame stehen.

using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Microsoft.Data.Sqlite;
using static Chronos.Kern.Texte;

namespace Chronos.Kern;

/// <summary>Apps und Titel, deren Frames die KI nie sieht. Gross- und Kleinschreibung egal.</summary>
public sealed class KiSperre : IEquatable<KiSperre>
{
    public IReadOnlyList<string> Apps { get; }
    public IReadOnlyList<string> Titel { get; }

    public KiSperre(IEnumerable<string>? apps = null, IEnumerable<string>? titel = null)
    {
        static string[] Ordnen(IEnumerable<string>? l) =>
            [.. (l ?? []).Where(s => !string.IsNullOrEmpty(s)).Select(s => s.ToLowerInvariant()).Distinct().Order(StringComparer.Ordinal)];
        (Apps, Titel) = (Ordnen(apps), Ordnen(titel));
    }

    public KiSperre(KiKonfiguration ki, Konfiguration aufnahme)
        : this(ki.GesperrteApps.Concat(aufnahme.AusgenommeneApps), ki.GesperrteTitel.Concat(aufnahme.AusgenommeneTitel)) { }

    /// <summary>Mit den Ausnahmen aus einstellungen.json. Ist die Datei kaputt, wirft es: Lieber keine Antwort als eine
    /// ohne die eigenen Ausnahmen.</summary>
    public static KiSperre Laden(KiKonfiguration ki, Ablage ablage)
    {
        try { return new(ki, Konfiguration.Laden(ablage.Einstellungen)); }
        catch (Exception e) when (e is IOException or JsonException)
        {
            throw new KiFehler(KiFehlerArt.Lokal, L("Deine Einstellungen (einstellungen.json) sind nicht lesbar. Ohne die Ausnahmen darin geht nichts an die KI.",
                                                     "Your settings (einstellungen.json) cannot be read. Without the exclusions in them, nothing goes to the AI."));
        }
    }

    public bool Gilt(string? programm, string? titel) =>
        programm is not null && Apps.Contains(programm, StringComparer.OrdinalIgnoreCase)
        || !string.IsNullOrEmpty(titel) && Titel.Any(t => titel.Contains(t, StringComparison.OrdinalIgnoreCase));

    public bool Equals(KiSperre? o) => o is not null && Apps.SequenceEqual(o.Apps) && Titel.SequenceEqual(o.Titel);
    public override bool Equals(object? o) => Equals(o as KiSperre);
    public override int GetHashCode() => HashCode.Combine(Apps.Count, Titel.Count);
}

/// <summary>Ein Frame, den die KI gefunden hat. Nur auf solche darf eine Antwort verweisen.</summary>
/// <param name="Begriffe">Womit die KI ihn gefunden hat, klein geschrieben, zum Hervorheben im Bild.</param>
public sealed record KiBeleg(long Id, double Zeit, string? AppName, string? Programm, string? Titel, string? DisplayId, IReadOnlyList<string> Begriffe);

/// <summary>Darf aus mehreren Threads benutzt werden.</summary>
public sealed class KiWerkzeuge(Ablage ablage, TimeZoneInfo? zone = null) : IDisposable
{
    /// <summary>Ergebnis eines Aufrufs: Text für die KI und was die Oberfläche dazu anzeigt.</summary>
    public sealed record Ergebnis(string Taetigkeit, string Text);

    private const int HoechstensTage = 31, HoechstensStellen = 25, HoechstensAbschnitte = 150, ZeichenProFrame = 6000;
    private static readonly CultureInfo DeCh = CultureInfo.GetCultureInfo("de-CH");

    private readonly Datenbank db = Datenbank.Lesend(ablage.Datenbank);
    private readonly TimeZoneInfo zone = zone ?? TimeZoneInfo.Local;
    private readonly Lock schloss = new();
    /// <summary>Eigenes Schloss: Die Oberfläche liest die Belege, auch während eine Abfrage läuft.</summary>
    private readonly Lock gefundenSchloss = new();
    private readonly Dictionary<long, KiBeleg> gefunden = [];
    private double von, bis = double.MaxValue;
    private KiSperre sperre = new();

    /// <summary>Nur die Tests setzen etwas anderes ein.</summary>
    internal Func<string, string> Schwaerzen { get; init; } = Schwaerzer.Schwaerzen;

    /// <summary>Grenzen für die nächste Frage.</summary>
    public void Eingrenzen(double von, double bis, KiSperre sperre)
    {
        lock (schloss) (this.von, this.bis, this.sperre) = (von, bis, sperre);
    }

    /// <summary>Kopie der bisher gefundenen Frames.</summary>
    public Dictionary<long, KiBeleg> Gefunden { get { lock (gefundenSchloss) return new(gefunden); } }

    private void Merken(KiBeleg b)
    {
        lock (gefundenSchloss)
        {
            // Die Übersicht kennt keine Begriffe, die einer früheren Suche behalten
            if (b.Begriffe.Count == 0 && gefunden.TryGetValue(b.Id, out var alt)) b = b with { Begriffe = alt.Begriffe };
            gefunden[b.Id] = b;
        }
    }

    public static IReadOnlyList<KiWerkzeugBeschreibung> Beschreibungen { get; } =
    [
        new("suchen",
            "Durchsucht den Text aller gespeicherten Bildschirme (OCR), Fenstertitel und App-Namen. Es ist eine reine Wortsuche ohne Bedeutung: Gib mehrere Begriffe an, auch Synonyme, andere Wortformen und die englische Entsprechung. Es genügt, wenn ein Begriff vorkommt, mehr Übereinstimmungen stehen weiter oben. Einzelne Wörter ab 4 Zeichen finden auch längere Wörter mit diesem Anfang. Ein Eintrag aus mehreren Wörtern ist eine exakte Wortfolge.",
            """
            {"type":"object","properties":{"begriffe":{"type":"array","items":{"type":"string"},"description":"1 bis 12 Suchbegriffe"},"von":{"type":"string","description":"Beginn in Ortszeit, JJJJ-MM-TT oder JJJJ-MM-TTTHH:MM. Weglassen für keine Grenze."},"bis":{"type":"string","description":"Ende in Ortszeit, gleich wie von. Ein Datum ohne Uhrzeit schliesst den ganzen Tag ein."},"app":{"type":"string","description":"Nur Apps, deren Name das enthält"}},"required":["begriffe"]}
            """),
        new("tagesuebersicht",
            "Zeigt, welche Apps und Fenster in einem Zeitraum im Vordergrund waren, zeitlich geordnet und mit Dauer. Guter Anfang für Fragen wie «Was habe ich gestern gemacht?». Höchstens 31 Tage pro Aufruf.",
            """
            {"type":"object","properties":{"von":{"type":"string","description":"Beginn in Ortszeit, JJJJ-MM-TT oder JJJJ-MM-TTTHH:MM"},"bis":{"type":"string","description":"Ende in Ortszeit. Ein Datum ohne Uhrzeit schliesst den ganzen Tag ein."}},"required":["von","bis"]}
            """),
        new("text_lesen",
            "Liefert den ganzen erkannten Text von 1 bis 4 Frames, die suchen oder tagesuebersicht gefunden hat.",
            """
            {"type":"object","properties":{"frames":{"type":"array","items":{"type":"integer"},"description":"Nummern der Frames ohne F, z. B. [4711]"}},"required":["frames"]}
            """),
    ];

    private sealed class EingabeFehler(string text) : Exception(text);

    /// <summary>Führt einen Aufruf aus. Fehler gehen als Text an die KI, damit sie es anders versuchen kann. Nur wenn das
    /// Schwärzen hängen bleibt, wirft es KiFehler und die ganze Frage bricht ab.</summary>
    public Ergebnis Ausfuehren(string name, string eingabe, CancellationToken ct = default)
    {
        lock (schloss)
        {
            try
            {
                JsonObject? e = null;
                try { e = KiJson.Lesen(Encoding.UTF8.GetBytes(string.IsNullOrWhiteSpace(eingabe) ? "{}" : eingabe)) as JsonObject; } catch (JsonException) { }
                if (e is null) return new(name, "Fehler: Die Eingabe ist kein gültiges JSON-Objekt.");
                return name switch
                {
                    "suchen" => Suchen(e, ct),
                    "tagesuebersicht" => Uebersicht(e, ct),
                    "text_lesen" => TextLesen(e, ct),
                    _ => new(name, "Fehler: Dieses Werkzeug gibt es nicht."),
                };
            }
            catch (EingabeFehler f) { return new(name, $"Fehler: {f.Message}"); }
            catch (RegexMatchTimeoutException) { throw new KiFehler(KiFehlerArt.NichtGeschwaerzt); }
            catch (Exception e) when (e is SqliteException or InvalidOperationException or ArgumentException)
            {
                Log.Schreiben($"KI-Werkzeug fehlgeschlagen: {e.GetType().Name}");
                return new(name, "Fehler: Die Abfrage ist fehlgeschlagen.");
            }
        }
    }

    // Zeit

    /// <summary>JJJJ-MM-TT, optional mit THH:MM[:SS] und Zeitzone.</summary>
    /// <param name="ende">Ein blosses Datum meint das Ende des Tages.</param>
    internal static double? ZeitLesen(string s, bool ende, TimeZoneInfo zone)
    {
        var t = s.Trim().Replace(' ', 'T');
        var c = CultureInfo.InvariantCulture;
        if (DateTime.TryParseExact(t, ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"], c, DateTimeStyles.None, out var d)) return Zeit.VonLokal(d, zone);
        if (DateTimeOffset.TryParseExact(t, "yyyy-MM-dd'T'HH:mm:ssK", c, DateTimeStyles.None, out var o)) return Zeit.Von(o);
        if (!DateTime.TryParseExact(t, "yyyy-MM-dd", c, DateTimeStyles.None, out d)) return null;
        return Zeit.VonLokal(ende ? d.AddDays(1) : d, zone);
    }

    /// <summary>Verlangter Zeitraum, beschnitten auf den gewählten.</summary>
    private (double Von, double Bis) Bereich(JsonObject e)
    {
        double? Lies(string k, bool ende)
        {
            if (e.Text(k) is not { Length: > 0 } s) return null;
            return ZeitLesen(s, ende, zone) ?? throw new EingabeFehler($"«{k}» ist keine Zeitangabe wie 2026-12-17 oder 2026-12-17T08:30.");
        }
        var (a, b) = (Math.Max(von, Lies("von", false) ?? von), Math.Min(bis, Lies("bis", true) ?? bis));
        if (a > b) throw new EingabeFehler("Der Zeitraum ist leer oder liegt ausserhalb des erlaubten Zeitraums.");
        return (a, b);
    }

    private string Format(string muster, double t) => Zeit.Lokal(t, zone).ToString(muster, DeCh);

    private string Spanne(double a, double b)
    {
        var (x, y) = (Format("ddd dd.MM.yyyy HH:mm", a), Format("HH:mm", b));
        return x.EndsWith(y, StringComparison.Ordinal) ? x : $"{x}–{y}";
    }

    // Sperre in SQL, damit gesperrte Frames die Obergrenze nicht aufbrauchen. Massgebend ist KiSperre.Gilt
    private string SperrSql => sperre.Apps.Count == 0 ? ""
        : $" AND (f.app_bundle_id IS NULL OR lower(f.app_bundle_id) NOT IN ({string.Join(",", sperre.Apps.Select(_ => "?"))}))";

    private static KiBeleg Beleg(SqliteDataReader r) => new(r.GetInt64(0), r.GetDouble(1), r.Text(2), r.Text(3), r.Text(4), r.Text(5), []);

    private string Name(KiBeleg b)
    {
        var t = KiJson.Kuerzen(Schwaerzen(b.Titel ?? "").Replace('\n', ' '), 160);
        return (b.AppName ?? "Unbekannte App") + (t == "" ? "" : " | " + t);
    }

    /// <summary>Aufeinanderfolgende Frames im selben Fenster auf demselben Bildschirm.</summary>
    private sealed class Stelle(KiBeleg bester, int rang)
    {
        public KiBeleg Bester = bester;
        public int Rang = rang;
        public readonly double Von = bester.Zeit;
        public double Bis = bester.Zeit;
        public readonly List<long> Ids = [bester.Id];
    }

    /// <param name="zeilen">Zeitlich aufsteigend, mit Rang (kleiner ist besser).</param>
    private static List<Stelle> Zusammenfassen(IEnumerable<(KiBeleg Beleg, int Rang)> zeilen, double luecke)
    {
        var stellen = new List<Stelle>();
        var offen = new Dictionary<(string?, string?, string?), Stelle>();
        foreach (var (b, rang) in zeilen)
        {
            var k = (b.DisplayId, b.Programm ?? b.AppName, b.Titel);
            if (offen.TryGetValue(k, out var s) && b.Zeit - s.Bis <= luecke)
            {
                s.Bis = b.Zeit;
                s.Ids.Add(b.Id);
                if (rang < s.Rang) (s.Rang, s.Bester) = (rang, b);
            }
            else stellen.Add(offen[k] = new(b, rang));
        }
        return stellen;
    }

    // suchen

    private Ergebnis Suchen(JsonObject e, CancellationToken ct)
    {
        var roh = e["begriffe"] is JsonArray l ? l.Select(n => n.AlsText()).OfType<string>() : e.Text("begriffe") is { } eines ? [eines] : [];
        var begriffe = roh.Select(b => b.Trim(' ', '"', '*', '\n', '\t'))
            .Select(b => (Text: b, Woerter: Suchanfrage.Woerter(b).Count)).Where(b => b.Woerter > 0).Take(12)
            .Select(b => new Suchbegriff(b.Text, b.Text.Length >= 4 && b.Woerter == 1)).ToList();
        if (begriffe.Count == 0) throw new EingabeFehler("«begriffe» fehlt oder enthält keine Wörter.");
        var (a, b) = Bereich(e);
        var wo = SperrSql;
        var werte = new List<object?> { string.Join(" OR ", begriffe.Select(x => x.Fts)), a, b };
        werte.AddRange(sperre.Apps);
        if (e.Text("app") is { Length: > 0 } app)
        {
            wo += @" AND f.app_name LIKE ? ESCAPE '\'";
            werte.Add("%" + app.Replace(@"\", @"\\").Replace("%", @"\%").Replace("_", @"\_") + "%");
        }
        var zeilen = db.Abfrage($"""
            SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.display_id
            FROM frame_text JOIN frame f ON f.id = frame_text.rowid JOIN segment s ON s.id = f.segment_id
            WHERE frame_text MATCH ? AND f.captured_at BETWEEN ? AND ?{wo}
            ORDER BY bm25(frame_text), f.captured_at DESC LIMIT 2000
            """, Beleg, [.. werte]);
        var alle = Zusammenfassen(zeilen.Select((z, i) => (z, i)).Where(z => !sperre.Gilt(z.z.Programm, z.z.Titel)).OrderBy(z => z.z.Zeit), 300)
            .OrderBy(s => s.Rang).ToList();
        var was = L($"Suche nach {string.Join(", ", begriffe.Select(x => $"„{x.Text}“"))}", $"Search for {string.Join(", ", begriffe.Select(x => $"“{x.Text}”"))}");
        if (alle.Count == 0) return new(was, "Keine Treffer. Versuche andere Begriffe oder einen anderen Zeitraum.");
        var teile = new List<string>
        {
            (alle.Count == 1 ? "1 Fundstelle" : $"{alle.Count} Fundstellen, die besten zuerst")
            + (alle.Count > HoechstensStellen ? $" (gezeigt: {HoechstensStellen}, grenze Zeitraum oder App ein)" : "") + ":",
        };
        List<string> texte = [.. begriffe.Select(x => x.Text)], klein = [.. texte.Select(t => t.ToLowerInvariant())];
        foreach (var s in alle.Take(HoechstensStellen))
        {
            ct.ThrowIfCancellationRequested();
            var voll = db.Abfrage("SELECT text FROM frame_text WHERE rowid = ?", r => r.Text(0), s.Bester.Id).FirstOrDefault() ?? "";
            var zeile = $"[F{s.Bester.Id}] {Spanne(s.Von, s.Bis)} | {Name(s.Bester)}\n{Auszug(Schwaerzen(voll), texte)}";
            Merken(s.Bester with { Begriffe = klein });
            teile.Add(zeile);
        }
        return new(was, string.Join("\n\n", teile));
    }

    /// <summary>Zeilen rund um die Begriffe, höchstens <paramref name="laenge"/> Zeichen. Ohne Treffer im Text (nur im Titel) der Anfang.</summary>
    internal static string Auszug(string text, IReadOnlyList<string> begriffe, int laenge = 400)
    {
        // Ohne Gross- und Kleinschreibung und ohne Akzente, wie die Volltextsuche
        static string Falten(string s) =>
            string.Concat(s.ToLowerInvariant().Normalize(NormalizationForm.FormD).Where(c => char.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark));
        var zeilen = text.Split('\n', StringSplitOptions.RemoveEmptyEntries);
        var woerter = begriffe.Select(Falten).ToList();
        var treffer = Enumerable.Range(0, zeilen.Length).Where(i => Falten(zeilen[i]) is var z && woerter.Any(w => z.Contains(w, StringComparison.Ordinal))).ToList();
        var nehmen = new SortedSet<int>();
        var summe = 0;
        foreach (var i in treffer.Count == 0 ? Enumerable.Range(0, zeilen.Length) : treffer.SelectMany(i => new[] { i, i - 1, i + 1 }))
        {
            if (i < 0 || i >= zeilen.Length || nehmen.Contains(i)) continue;
            summe += Math.Min(zeilen[i].Length, 200) + 1;
            if (summe > laenge && nehmen.Count > 0) break;
            nehmen.Add(i);
        }
        return string.Join("\n", nehmen.Select(i => KiJson.Kuerzen(zeilen[i], 200)));
    }

    // tagesuebersicht

    private Ergebnis Uebersicht(JsonObject e, CancellationToken ct)
    {
        if (e.Text("von") is not { Length: > 0 } || e.Text("bis") is not { Length: > 0 }) throw new EingabeFehler("«von» und «bis» fehlen.");
        var (a, b) = Bereich(e);
        b = Math.Min(b, Zeit.Jetzt + 3600);
        if (b - a > HoechstensTage * 86_400 + 7200) throw new EingabeFehler("Der Zeitraum ist länger als 31 Tage. Teile ihn auf.");
        var (x, y) = (Format("d.M. HH:mm", a), Format("d.M. HH:mm", b));
        var was = L($"Übersicht {x} bis {y}", $"Overview {x} to {y}");
        var alle = new List<Stelle>();
        // Tageweise, damit nie ein ganzer Monat im Speicher liegt
        for (var t = a; t <= b;)
        {
            ct.ThrowIfCancellationRequested();
            var ende = Math.Min(b, t + 86_400);
            var zeilen = db.Abfrage($"""
                SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.display_id
                FROM frame f JOIN segment s ON s.id = f.segment_id
                WHERE f.captured_at >= ? AND f.captured_at {(ende == b ? "<=" : "<")} ?{SperrSql} ORDER BY f.captured_at
                """, Beleg, [t, ende, .. sperre.Apps]);
            alle.AddRange(Zusammenfassen(zeilen.Where(z => !sperre.Gilt(z.Programm, z.Titel)).Select(z => (z, 0)), 120));
            if (ende == b) break;
            t = ende;
        }
        if (alle.Count == 0) return new(was, "In diesem Zeitraum gibt es keine Aufnahmen.");
        static string Dauer(double s) => s < 60 ? "unter 1 min" : s < 5400 ? $"{(int)Math.Round(s / 60, MidpointRounding.AwayFromZero)} min"
            : (s / 3600).ToString("0.0", CultureInfo.InvariantCulture) + " h";
        var apps = alle.GroupBy(s => s.Bester.AppName ?? "Unbekannte App").Select(g => (g.Key, Summe: g.Sum(s => s.Bis - s.Von)))
            .OrderByDescending(g => g.Summe).Take(12).Select(g => $"{g.Key} {Dauer(g.Summe)}");
        var gezeigt = alle.OrderByDescending(s => s.Bis - s.Von).Take(HoechstensAbschnitte).OrderBy(s => s.Von).ToList();
        var text = new List<string>
        {
            $"Dauer pro App: {string.Join(", ", apps)}",
            "Abschnitte" + (alle.Count > gezeigt.Count ? $" (die {gezeigt.Count} längsten von {alle.Count})" : "") + ":",
        };
        foreach (var s in gezeigt)
        {
            ct.ThrowIfCancellationRequested();
            // Ein Frame aus der Mitte zeigt das Fenster eher fertig geladen als der erste
            var id = s.Ids[s.Ids.Count / 2];
            var zeit = id == s.Bester.Id ? s.Bester.Zeit
                : db.Abfrage("SELECT captured_at FROM frame WHERE id = ?", r => r.GetDouble(0), id) is [var z, ..] ? z : s.Von;
            text.Add($"[F{id}] {Spanne(s.Von, s.Bis)} ({Dauer(s.Bis - s.Von)}) | {Name(s.Bester)}");
            Merken(s.Bester with { Id = id, Zeit = zeit });
        }
        return new(was, string.Join("\n", text));
    }

    // text_lesen

    private Ergebnis TextLesen(JsonObject e, CancellationToken ct)
    {
        // Manche Modelle schicken „F4711“ oder Zahlen als Text
        static long? Nummer(JsonNode? n) => n is not JsonValue v ? null : v.TryGetValue(out long i) ? i
            : v.TryGetValue(out double d) && Math.Abs(d) < 1e15 ? (long)d
            : v.TryGetValue(out string? s) && long.TryParse(s.Trim('[', ']', 'F', ' '), NumberStyles.None, CultureInfo.InvariantCulture, out i) ? i : null;
        var ids = (e.Liste("frames") ?? []).Select(Nummer).OfType<long>().Take(4).ToList();
        if (ids.Count == 0) throw new EingabeFehler("«frames» fehlt.");
        var bekannt = Gefunden;
        var teile = new List<string>();
        foreach (var id in ids)
        {
            ct.ThrowIfCancellationRequested();
            if (!bekannt.ContainsKey(id)) { teile.Add($"F{id}: nicht verfügbar. Lies nur Frames, die du gefunden hast."); continue; }
            var zeilen = db.Abfrage("""
                SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.display_id, f.boxes
                FROM frame f JOIN segment s ON s.id = f.segment_id WHERE f.id = ? AND f.captured_at BETWEEN ? AND ?
                """, r => (Beleg: Beleg(r), Boxen: r.Bytes(6)), id, von, bis);
            if (zeilen is not [var (b, boxen), ..] || sperre.Gilt(b.Programm, b.Titel)) { teile.Add($"F{id}: nicht verfügbar."); continue; }
            var roh = "";
            try { if (boxen is not null) roh = OcrErgebnis.AusJson(boxen).Text; } catch (JsonException) { }
            var text = Schwaerzen(roh);
            teile.Add($"[F{id}] {Spanne(b.Zeit, b.Zeit)} | {Name(b)}\n" + (text == "" ? "(kein Text erkannt)" : KiJson.Kuerzen(text, ZeichenProFrame))
                      + (text.Length > ZeichenProFrame ? "\n[gekürzt]" : ""));
        }
        return new(ids.Count == 1 ? L("Text eines Frames", "Text of one frame") : L($"Text von {ids.Count} Frames", $"Text of {ids.Count} frames"), string.Join("\n\n", teile));
    }

    public void Dispose() { lock (schloss) db.Dispose(); }
}
