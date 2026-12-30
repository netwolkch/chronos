// Index.cs – schreibender Zugriff auf index.db
// Kontext: Benutzerkontext, im Aufnahmeprozess. Ein Schloss ordnet alle Zugriffe, Aufnahme und OCR teilen sich die Verbindung.

namespace Chronos.Kern;

public sealed record NeuerFrame(long SegmentId, double Pts, double Zeit, string? Programm, string? AppName, string? Titel);
public sealed record OffenerFrame(long Id, string SegmentPfad, double Pts, double Zeit, string? DisplayId, string? AppName, string? Titel);

public sealed class Index(string pfad) : IDisposable
{
    private readonly Datenbank db = Datenbank.Oeffnen(pfad);
    private readonly Lock schloss = new();

    /// <summary>Führt einen Block allein auf der Verbindung aus.</summary>
    public T Exklusiv<T>(Func<Datenbank, T> block) { lock (schloss) return block(db); }

    public long SegmentAnlegen(string pfad, double start, int breite, int hoehe, string? displayId, string? displayName) => Exklusiv(db =>
    {
        db.Aendern("INSERT INTO segment(path, started_at, width, height, display_id, display_name) VALUES (?,?,?,?,?,?)",
                   pfad, start, breite, hoehe, displayId, displayName);
        return db.LetzteId;
    });

    public void SegmentAbschliessen(long id, double ende) =>
        Exklusiv(db => db.Aendern("UPDATE segment SET ended_at = ?, finalized = 1 WHERE id = ?", ende, id));

    public void SegmentVerwerfen(long id) =>
        Exklusiv(db => db.Aendern("DELETE FROM segment WHERE id = ? AND NOT EXISTS (SELECT 1 FROM frame WHERE segment_id = ?)", id, id));

    /// <summary>Segmente, die nach einem Absturz offen blieben. Das Video ist bis auf die letzten Sekunden lesbar.</summary>
    public int OffeneSegmenteAbschliessen() => Exklusiv(db => db.Aendern("""
        UPDATE segment SET finalized = 1,
          ended_at = COALESCE(ended_at, (SELECT max(captured_at) FROM frame WHERE segment_id = segment.id), started_at)
        WHERE finalized = 0
        """));

    public bool PfadVergeben(string pfad) => Exklusiv(db => db.Zahl("SELECT count(*) FROM segment WHERE path = ?", pfad) > 0);

    public long FrameEinfuegen(NeuerFrame f) => Exklusiv(db =>
    {
        db.Aendern("INSERT INTO frame(segment_id, pts, captured_at, app_bundle_id, app_name, window_title) VALUES (?,?,?,?,?,?)",
                   f.SegmentId, f.Pts, f.Zeit, f.Programm, f.AppName, f.Titel);
        return db.LetzteId;
    });

    /// <summary>Speichert das OCR-Ergebnis. Gleicher Text und Titel wie beim Vorgänger auf demselben Bildschirm: keine neue
    /// Zeile in der Volltextsuche. Liefert, ob indexiert wurde.</summary>
    public bool OcrSpeichern(long frameId, string? displayId, double zeit, OcrErgebnis e, string? appName, string? titel)
    {
        var (text, hash, boxen) = (e.Text, e.TextHash, e.BoxesJson());
        return Exklusiv(db =>
        {
            var vorher = db.Abfrage("""
                SELECT f.text_hash, f.window_title FROM frame f JOIN segment s ON s.id = f.segment_id
                WHERE s.display_id IS ? AND f.captured_at < ? AND f.ocr_state = 1 ORDER BY f.captured_at DESC LIMIT 1
                """, r => (Hash: r.Text(0), Titel: r.Text(1)), displayId, zeit);
            var gleich = vorher.Count > 0 && vorher[0].Hash == hash && vorher[0].Titel == titel;
            var indexieren = !gleich && (text != "" || titel is not null);
            db.Transaktion(() =>
            {
                // Frame inzwischen gelöscht: keine verwaiste Zeile in der Volltextsuche anlegen
                if (db.Aendern("UPDATE frame SET text_hash = ?, boxes = ?, ocr_state = 1 WHERE id = ?", hash, boxen, frameId) == 0) indexieren = false;
                if (indexieren) db.Aendern("INSERT OR REPLACE INTO frame_text(rowid, text, app_name, window_title) VALUES (?,?,?,?)",
                                           frameId, text, appName, titel);
            });
            return indexieren;
        });
    }

    public void OcrFehler(long frameId) => Exklusiv(db => db.Aendern("UPDATE frame SET ocr_state = 2 WHERE id = ?", frameId));

    /// <summary>Frames ohne OCR in abgeschlossenen Segmenten, älteste zuerst.</summary>
    public List<OffenerFrame> OffeneFrames(int limit) => Exklusiv(db => db.Abfrage("""
        SELECT f.id, s.path, f.pts, f.captured_at, s.display_id, f.app_name, f.window_title
        FROM frame f JOIN segment s ON s.id = f.segment_id
        WHERE f.ocr_state = 0 AND s.finalized = 1 ORDER BY f.id LIMIT ?
        """, r => new OffenerFrame(r.GetInt64(0), r.GetString(1), r.GetDouble(2), r.GetDouble(3), r.Text(4), r.Text(5), r.Text(6)), limit));

    public long OcrRueckstand() => Exklusiv(db => db.Zahl("SELECT count(*) FROM frame WHERE ocr_state = 0"));

    public void Checkpoint() => Exklusiv(db => db.Abfrage("PRAGMA wal_checkpoint(TRUNCATE)", _ => 0));

    public void Dispose() { lock (schloss) db.Dispose(); }
}
