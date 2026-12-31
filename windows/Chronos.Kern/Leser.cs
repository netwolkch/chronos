// Leser.cs – lesender Zugriff auf index.db für die Oberfläche und die KI (Suche, Zeitleiste, Details)
// Kontext: Benutzerkontext. Darf aus mehreren Threads benutzt werden.

using Microsoft.Data.Sqlite;

namespace Chronos.Kern;

/// <param name="Bildschirm">d1, d2 …</param>
/// <param name="Auszug">Fundstellen stehen zwischen \u0002 und \u0003.</param>
public sealed record Treffer(long Id, double Zeit, string? AppName, string? Programm, string? Titel, string? DisplayId, string Bildschirm, string Auszug);

public sealed record AppAnzahl(string Name, string? Programm, long Anzahl)
{
    public string Id => Programm ?? Name;
}

public sealed record FrameInfo(long Id, double Zeit, string? AppName, string? Programm, string? Titel, string SegmentPfad, double Pts, string? DisplayId)
{
    /// <summary>Das Video entsteht in Teilstücken: Die neuesten Bilder sind erst etwas später lesbar.</summary>
    public bool WirdNochGeschrieben(double jetzt) => jetzt - Zeit < 330;
}

public sealed record FrameDetail(FrameInfo Info, OcrErgebnis Ocr, long OcrStatus, int Breite, int Hoehe);

public sealed record Bildschirm(string? DisplayId, string? Name, string Kuerzel)
{
    public string Anzeige => Name is null ? Kuerzel : $"{Kuerzel} · {Name}";
}

public sealed class Leser(Ablage ablage) : IDisposable
{
    private readonly Datenbank db = Datenbank.Lesend(ablage.Datenbank);
    private readonly Lock schloss = new();
    public Ablage Ablage { get; } = ablage;

    private T Mit<T>(Func<Datenbank, T> block) { lock (schloss) return block(db); }

    /// <summary>video/2026-12-20/1110-d2-b.mp4 → d2</summary>
    public static string Kuerzel(string pfad) => Path.GetFileNameWithoutExtension(pfad).Split('-') is { Length: >= 2 } t ? t[1] : "d1";

    /// <param name="apps">Aus dem App-Filter: AppAnzahl.Id. Ohne Suchbegriff kommen die neuesten Texte dieser Apps.</param>
    public List<Treffer> Suchen(Suchanfrage a, double von, double bis, IReadOnlyCollection<string>? apps = null, int limit = 300)
    {
        apps ??= [];
        if (a.IstLeer && apps.Count == 0) return [];
        var wo = new List<string> { "f.captured_at BETWEEN ? AND ?" };
        var werte = new List<object?> { von, bis };
        if (a.FtsAusdruck is { } fts) { wo.Add("frame_text MATCH ?"); werte.Add(fts); }
        if (apps.Count > 0)
        {
            var platz = string.Join(",", apps.Select(_ => "?"));
            wo.Add($"(f.app_bundle_id IN ({platz}) OR (f.app_bundle_id IS NULL AND f.app_name IN ({platz})))");
            werte.AddRange(apps); werte.AddRange(apps);
        }
        foreach (var app in a.Apps)
        {
            wo.Add(@"(f.app_name LIKE ? ESCAPE '\' OR f.app_bundle_id LIKE ? ESCAPE '\')");
            var muster = "%" + app.Replace(@"\", @"\\").Replace("%", @"\%").Replace("_", @"\_") + "%";
            werte.Add(muster); werte.Add(muster);
        }
        var auszug = a.FtsAusdruck is null ? "substr(frame_text.text, 1, 160)" : "snippet(frame_text, 0, char(2), char(3), '…', 14)";
        return Mit(db => db.Abfrage($"""
            SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.display_id, s.path, {auszug}
            FROM frame_text JOIN frame f ON f.id = frame_text.rowid JOIN segment s ON s.id = f.segment_id
            WHERE {string.Join(" AND ", wo)} ORDER BY f.captured_at DESC LIMIT {limit}
            """, r => new Treffer(r.GetInt64(0), r.GetDouble(1), r.Text(2), r.Text(3), r.Text(4), r.Text(5), Kuerzel(r.GetString(6)),
                                  (r.Text(7) ?? "").Replace('\n', ' ')), [.. werte]));
    }

    /// <summary>Apps im Zeitraum, häufigste zuerst.</summary>
    public List<AppAnzahl> Apps(double von, double bis, int limit = 60) => Mit(db => db.Abfrage("""
        SELECT COALESCE(max(app_name), app_bundle_id, '-'), app_bundle_id, count(*) AS n FROM frame
        WHERE captured_at BETWEEN ? AND ? AND app_name IS NOT NULL
        GROUP BY COALESCE(app_bundle_id, app_name) ORDER BY n DESC LIMIT ?
        """, r => new AppAnzahl(r.GetString(0), r.Text(1), r.GetInt64(2)), von, bis, limit));

    /// <summary>Bildschirme mit Aufnahmen im Bereich, d1 zuerst.</summary>
    public List<Bildschirm> Bildschirme(double von, double bis) => [.. Mit(db => db.Abfrage("""
        SELECT display_id, max(display_name), max(path) FROM segment
        WHERE started_at <= ? AND COALESCE(ended_at, started_at + 600) >= ? GROUP BY display_id
        """, r => new Bildschirm(r.Text(0), r.Text(1), Kuerzel(r.GetString(2))), bis, von)).OrderBy(b => b.Kuerzel, StringComparer.Ordinal)];

    /// <summary>Alle Frames eines Bildschirms im Bereich, zeitlich sortiert.</summary>
    public List<FrameInfo> Frames(double von, double bis, string? displayId) => Mit(db => db.Abfrage("""
        SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.path, f.pts, s.display_id
        FROM frame f JOIN segment s ON s.id = f.segment_id
        WHERE f.captured_at BETWEEN ? AND ? AND s.display_id IS ? ORDER BY f.captured_at
        """, Info, von, bis, displayId));

    private static FrameInfo Info(SqliteDataReader r) =>
        new(r.GetInt64(0), r.GetDouble(1), r.Text(2), r.Text(3), r.Text(4), r.GetString(5), r.GetDouble(6), r.Text(7));

    /// <summary>Tage mit Aufnahmen (lokal, JJJJ-MM-TT), neueste zuerst.</summary>
    public List<string> Tage() => Mit(db => db.Abfrage(
        "SELECT DISTINCT date(started_at, 'unixepoch', 'localtime') AS t FROM segment ORDER BY t DESC", r => r.GetString(0)));

    /// <summary>Beginn der ältesten Aufnahme, die beim Löschen des Bereichs mitgeht (ganze Segmente). null: Es gibt nichts zu löschen.</summary>
    public double? Loeschbeginn(double von, double bis) =>
        Mit(db => db.Abfrage($"SELECT min(started_at) FROM segment WHERE {Aufraeumer.Beruehrt}", r => r.Kommazahl(0), bis, von))[0];

    public double? LetzterFrame() => Mit(db => db.Abfrage("SELECT max(captured_at) FROM frame", r => r.Kommazahl(0)))[0];

    public FrameDetail? Detail(long id) => Mit(db => db.Abfrage("""
        SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.path, f.pts, s.display_id,
               f.boxes, f.ocr_state, s.width, s.height
        FROM frame f JOIN segment s ON s.id = f.segment_id WHERE f.id = ?
        """, r => new FrameDetail(Info(r), r.Bytes(8) is { } b ? OcrErgebnis.AusJson(b) : new([]), r.GetInt64(9), r.GetInt32(10), r.GetInt32(11)), id))
        .FirstOrDefault();

    /// <summary>Für eigene lesende Abfragen (KI-Werkzeuge).</summary>
    public List<T> Abfrage<T>(string sql, Func<SqliteDataReader, T> zeile, params object?[] werte) => Mit(db => db.Abfrage(sql, zeile, werte));

    public void Dispose() { lock (schloss) db.Dispose(); }
}

/// <summary>Aufeinanderfolgende Treffer im selben Fenster als eine Zeile der Trefferliste, der neueste vertritt sie.</summary>
public sealed record TrefferGruppe(List<Treffer> Treffer)
{
    public Treffer Neuester => Treffer[0];
    public double Von => Treffer[^1].Zeit;
    public double Bis => Treffer[0].Zeit;

    /// <param name="treffer">Neueste zuerst, wie Leser.Suchen liefert.</param>
    public static List<TrefferGruppe> Bilden(IEnumerable<Treffer> treffer, double luecke = 300)
    {
        var gruppen = new List<TrefferGruppe>();
        foreach (var t in treffer)
        {
            var l = gruppen.Count > 0 ? gruppen[^1].Treffer[^1] : null;
            if (l is not null && l.DisplayId == t.DisplayId && (l.Programm ?? l.AppName) == (t.Programm ?? t.AppName)
                && l.Titel == t.Titel && l.Zeit - t.Zeit <= luecke) gruppen[^1].Treffer.Add(t);
            else gruppen.Add(new([t]));
        }
        return gruppen;
    }
}
