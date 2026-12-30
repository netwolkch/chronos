// Bericht.cs – Auswertung für `status`, `messung` und den Bereich Status der Einstellungen
// Kontext: Benutzerkontext, liest nur.

namespace Chronos.Kern;

public sealed record Statusbericht(string Ordner, Lagebild Lage, Zustand? Zustand, long Frames, long FramesHeute, long Segmente, long OcrOffen,
                                   long OcrFehler, long BytesVideo, long BytesIndex, double? Erster, double? Letzter)
{
    public static Statusbericht Erstellen(Ablage a, bool erwartet)
    {
        var (lage, zustand) = Lagebild.Lesen(a, erwartet);
        var bericht = new Statusbericht(a.Ordner, lage, zustand, 0, 0, 0, 0, 0, Datei.OrdnerGroesse(a.VideoOrdner),
                                        Datei.Groesse(a.Datenbank) + Datei.Groesse(a.Datenbank + "-wal"), null, null);
        if (!File.Exists(a.Datenbank)) return bericht;
        using var db = Datenbank.Lesend(a.Datenbank);
        var (erster, letzter) = db.Abfrage("SELECT min(captured_at), max(captured_at) FROM frame", r => (r.Kommazahl(0), r.Kommazahl(1)))[0];
        return bericht with
        {
            Frames = db.Zahl("SELECT count(*) FROM frame"),
            FramesHeute = db.Zahl("SELECT count(*) FROM frame WHERE captured_at >= ?", Zeit.VonLokal(DateTime.Today)),
            Segmente = db.Zahl("SELECT count(*) FROM segment"),
            OcrOffen = db.Zahl("SELECT count(*) FROM frame WHERE ocr_state = 0"),
            OcrFehler = db.Zahl("SELECT count(*) FROM frame WHERE ocr_state = 2"),
            Erster = erster, Letzter = letzter,
        };
    }
}

/// <summary>Mittelwerte nur aus Minuten, in denen aufgenommen wurde. CPU in Prozent eines Kerns.</summary>
public sealed record Messbericht(int Tage, int AktiveMinuten, double CpuMedian, double CpuP95, double CpuMax, double RamMittelMB, double RamMaxMB,
                                 double AufnahmeMs, double OcrMs, double ScreenshotsProMinute, double AnteilGespeichert, int Verworfen,
                                 int OcrUebersprungen, long Frames, double KBProFrame, double GBProMonat)
{
    public static Messbericht Erstellen(Ablage a, int tage)
    {
        var seit = Zeit.Jetzt - tage * 86_400.0;
        var alle = Messpunkt.Lesen(a.Messprotokoll, seit);
        var aktiv = alle.Where(p => p.Aktiv).ToList();
        var cpu = aktiv.Select(p => p.Cpu).Order().ToList();
        double Anteil(double q) => cpu.Count == 0 ? 0 : cpu[Math.Min(cpu.Count - 1, (int)(cpu.Count * q))];
        var ocr = alle.Sum(p => p.OcrFertig + p.OcrNachgeholt);
        var bilder = aktiv.Sum(p => p.Screenshots);

        long frames = 0, bytes = 0;
        var aktiveTage = 0;
        if (File.Exists(a.Datenbank))
        {
            using var db = Datenbank.Lesend(a.Datenbank);
            foreach (var (tag, n) in db.Abfrage("SELECT date(captured_at, 'unixepoch', 'localtime') AS t, count(*) FROM frame WHERE captured_at >= ? GROUP BY t",
                                                r => (r.GetString(0), r.GetInt64(1)), seit))
            {
                frames += n;
                bytes += Datei.OrdnerGroesse(Path.Combine(a.VideoOrdner, tag));
                if (n > 100) aktiveTage++;
            }
        }
        return new(tage, aktiv.Count, Anteil(0.5), Anteil(0.95), cpu.LastOrDefault(),
                   aktiv.Count > 0 ? aktiv.Average(p => p.RamMB) : 0, alle.Count > 0 ? alle.Max(p => p.RamMB) : 0,
                   aktiv.Where(p => p.Screenshots > 0).Select(p => p.AufnahmeMs).DefaultIfEmpty().Average(),
                   ocr > 0 ? alle.Sum(p => p.OcrSekunden) / ocr * 1000 : 0,
                   aktiv.Count > 0 ? (double)bilder / aktiv.Count : 0, bilder > 0 ? (double)aktiv.Sum(p => p.Gespeichert) / bilder : 0,
                   aktiv.Sum(p => p.Verworfen), alle.Sum(p => p.OcrUebersprungen), frames, frames > 0 ? bytes / 1000.0 / frames : 0,
                   // 220 Arbeitstage im Jahr
                   bytes / 1e9 / Math.Max(1, aktiveTage) * 220 / 12);
    }
}
