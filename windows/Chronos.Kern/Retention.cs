// Retention.cs – alte Daten löschen (Alter und Speicherdeckel) und Zeitbereiche löschen
// Kontext: Benutzerkontext, im Aufnahmeprozess. Gelöscht werden immer ganze Segmente.
//
//  1. Segmente älter als retentionTage auswählen
//  2. Liegt der Speicher noch über dem Deckel: ganze Tage, älteste zuerst, nie heute
//  3. Volltext, Frames und Segmente löschen, dann Videodateien und leere Tagesordner
//  4. Lesezeichen ohne Bild entfernen (Lesezeichen.cs)

using System.Globalization;

namespace Chronos.Kern;

public sealed class RetentionBericht
{
    public int Segmente { get; set; }
    public long Frames { get; set; }
    public long BytesVideo { get; set; }
    public List<string> Tage { get; set; } = [];
    public bool WegenDeckel { get; set; }
    public double? Von { get; set; }
    public double? Bis { get; set; }
}

public sealed class Aufraeumer(Ablage ablage, Index index, TimeZoneInfo? zone = null)
{
    private sealed record Segment(long Id, string Pfad, double Start, double? Ende, long Bytes);

    private string Tag(double t) => Zeit.Lokal(t, zone).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    private List<Segment> Segmente(Datenbank db, string wo = "1", params object?[] werte) =>
        db.Abfrage($"SELECT id, path, started_at, ended_at FROM segment WHERE {wo} ORDER BY started_at",
                   r => new Segment(r.GetInt64(0), r.GetString(1), r.GetDouble(2), r.Kommazahl(3), Datei.Groesse(ablage.Absolut(r.GetString(1)))), werte);

    public RetentionBericht Retention(int tage, long? deckelBytes, double? jetzt = null, bool trocken = false) => index.Exklusiv(db =>
    {
        var t = jetzt ?? Zeit.Jetzt;
        var alle = Segmente(db);
        var weg = alle.Where(s => s.Start < t - tage * 86_400.0).ToHashSet();
        var bericht = new RetentionBericht();
        if (deckelBytes is { } deckel)
        {
            var bleibt = alle.Where(s => !weg.Contains(s)).ToList();
            var total = Datei.Groesse(ablage.Datenbank) + Datei.Groesse(ablage.Datenbank + "-wal") + bleibt.Sum(s => s.Bytes);
            foreach (var tag in bleibt.GroupBy(s => Tag(s.Start)).OrderBy(g => g.Key, StringComparer.Ordinal))
            {
                if (total <= deckel || tag.Key == Tag(t)) continue;
                foreach (var s in tag) { weg.Add(s); total -= s.Bytes; }
                bericht.WegenDeckel = true;
            }
        }
        Loeschen(db, [.. alle.Where(weg.Contains)], trocken, bericht);
        return bericht;
    });

    /// <summary>Segmente, die einen Bereich berühren. Werte: bis, von.</summary>
    internal const string Beruehrt = "started_at <= ? AND COALESCE(ended_at, (SELECT max(captured_at) FROM frame WHERE segment_id = segment.id), started_at) >= ?";

    /// <summary>Löscht alle Segmente, die den Bereich berühren. Offene muss die Aufnahme vorher schliessen.</summary>
    public RetentionBericht Bereich(double von, double bis, bool trocken = false) => index.Exklusiv(db =>
    {
        var bericht = new RetentionBericht();
        Loeschen(db, Segmente(db, Beruehrt, bis, von), trocken, bericht);
        return bericht;
    });

    private void Loeschen(Datenbank db, List<Segment> auswahl, bool trocken, RetentionBericht bericht)
    {
        if (auswahl.Count == 0) return;
        var ids = string.Join(",", auswahl.Select(s => s.Id));
        bericht.Segmente = auswahl.Count;
        bericht.BytesVideo = auswahl.Sum(s => s.Bytes);
        bericht.Tage = [.. auswahl.Select(s => Tag(s.Start)).Distinct().Order(StringComparer.Ordinal)];
        bericht.Frames = db.Zahl($"SELECT count(*) FROM frame WHERE segment_id IN ({ids})");
        bericht.Von = auswahl.Min(s => s.Start);
        bericht.Bis = auswahl.Max(s => s.Ende ?? s.Start);
        if (trocken) return;

        db.Transaktion(() =>
        {
            db.Aendern($"DELETE FROM frame_text WHERE rowid IN (SELECT id FROM frame WHERE segment_id IN ({ids}))");
            db.Aendern($"DELETE FROM frame WHERE segment_id IN ({ids})");
            db.Aendern($"DELETE FROM segment WHERE id IN ({ids})");
        });
        foreach (var s in auswahl.Where(s => Ablage.SegmentPfadSicher(s.Pfad))) VideoLoeschen(ablage.Absolut(s.Pfad));
        db.Abfrage("PRAGMA incremental_vacuum", _ => 0);
        // Die Aufnahmen sind schon weg: Ein Fehler hier darf das Löschen nicht als gescheitert melden
        try { new LesezeichenSpeicher(ablage).Aufraeumen(db); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Text.Json.JsonException) { Log.Schreiben($"Lesezeichen nicht aufgeräumt: {e.Message}"); }
    }

    private static void VideoLoeschen(string pfad)
    {
        // Die Oberfläche liest ein Video nur kurz, ein zweiter Versuch genügt meist
        for (var i = 0; i < 5 && !Datei.LoeschenVersuchen(pfad); i++) Thread.Sleep(100);
        try { Directory.Delete(Path.GetDirectoryName(pfad)!); } catch (IOException) { /* nicht leer oder schon weg */ }
    }

    /// <summary>Videos ohne Eintrag in der Datenbank. Windows löscht keine Datei, die gerade jemand ansieht, sie bleiben sonst liegen.</summary>
    public int VerwaisteVideosLoeschen() => index.Exklusiv(db =>
    {
        var bekannt = db.Abfrage("SELECT path FROM segment", r => Path.GetFullPath(ablage.Absolut(r.GetString(0)))).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var verwaist = Directory.Exists(ablage.VideoOrdner)
            ? Directory.GetFiles(ablage.VideoOrdner, "*.mp4", SearchOption.AllDirectories).Where(p => !bekannt.Contains(Path.GetFullPath(p))).ToList() : [];
        verwaist.ForEach(VideoLoeschen);
        return verwaist.Count;
    });

    // Fällig einmal pro Tag ab 03:00, oder wenn der letzte Lauf über 24 h her ist

    public static bool Faellig(double? letzter, double jetzt, TimeZoneInfo? zone = null)
    {
        // Ein Lauf in der Zukunft heisst: Die Uhr wurde zurückgestellt
        if (letzter is not { } l || jetzt - l >= 86_400 || l > jetzt + 60) return true;
        var heute3 = Zeit.VonLokal(Zeit.Lokal(jetzt, zone).Date.AddHours(3), zone);
        return jetzt >= heute3 && l < heute3;
    }

    /// <summary>So viel bleibt auf dem Laufwerk frei, auch wenn der Speicherdeckel höher liegt.</summary>
    public const long Reserve = 10_000_000_000;

    public static long Deckel(Ablage a, Konfiguration k)
    {
        var belegt = Datei.OrdnerGroesse(a.VideoOrdner) + Datei.Groesse(a.Datenbank) + Datei.Groesse(a.Datenbank + "-wal");
        return (long)Math.Min(k.SpeicherDeckelGB * 1e9, Math.Max(0, (double)belegt + a.FreierPlatz() - Reserve));
    }

    public static double? LetzterLauf(Ablage a) =>
        double.TryParse(Datei.LesenOderNull(a.RetentionZuletzt)?.Trim(), CultureInfo.InvariantCulture, out var t) ? t : null;

    public static void Merken(Ablage a) => Datei.Schreiben(a.RetentionZuletzt, Zeit.Jetzt.ToString(CultureInfo.InvariantCulture));
}
