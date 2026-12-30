// OcrWarteschlange.cs – Texterkennung auf einem eigenen Thread mit niedriger Priorität
// Kontext: Benutzerkontext, im Aufnahmeprozess.
//  - Live: das Original in voller Auflösung. Höchstens `max` Bilder warten im Speicher (4K = 33 MB pro Bild), weitere bleiben offen.
//  - Nachholen: Offene Bilder aus abgeschlossenen Segmenten werden im Leerlauf aus dem Video gelesen, auch nach einem Absturz.

using System.Collections.Concurrent;
using System.Diagnostics;

namespace Chronos.Kern;

public sealed record OcrZaehler(int Fertig = 0, int Fehler = 0, int Nachgeholt = 0, int Uebersprungen = 0, double Sekunden = 0);

public sealed class OcrWarteschlange : IDisposable
{
    private readonly Index index;
    private readonly Ablage ablage;
    private readonly ITexterkennung erkennung;
    private readonly IVideo video;
    private readonly int max;
    private readonly BlockingCollection<Action> arbeit = [];
    private readonly Thread thread;
    private readonly Lock schloss = new();
    private OcrZaehler zaehler = new();
    private int wartend;
    private bool nachholenLaeuft;

    public OcrWarteschlange(Index index, Ablage ablage, ITexterkennung erkennung, IVideo video, int max)
    {
        (this.index, this.ablage, this.erkennung, this.video, this.max) = (index, ablage, erkennung, video, Math.Max(1, max));
        thread = new Thread(() => { foreach (var a in arbeit.GetConsumingEnumerable()) a(); })
        { IsBackground = true, Name = "OCR", Priority = ThreadPriority.BelowNormal };
        thread.Start();
    }

    public OcrZaehler Zaehler { get { lock (schloss) return zaehler; } }
    private void Zaehlen(Func<OcrZaehler, OcrZaehler> f) { lock (schloss) zaehler = f(zaehler); }

    /// <summary>false = Schlange voll, das Bild wird später nachgeholt.</summary>
    public bool Einreihen(long frameId, string displayId, double zeit, Bild bild, string? appName, string? titel)
    {
        lock (schloss)
        {
            if (wartend >= max) { zaehler = zaehler with { Uebersprungen = zaehler.Uebersprungen + 1 }; return false; }
            wartend++;
        }
        arbeit.Add(() =>
        {
            try { Erkennen(frameId, displayId, zeit, () => bild, appName, titel, live: true); }
            finally { lock (schloss) wartend--; }
        });
        return true;
    }

    private void Erkennen(long frameId, string? displayId, double zeit, Func<Bild> bild, string? appName, string? titel, bool live)
    {
        var uhr = Stopwatch.StartNew();
        try
        {
            index.OcrSpeichern(frameId, displayId, zeit, erkennung.Erkennen(bild()), appName, titel);
            Zaehlen(z => live ? z with { Fertig = z.Fertig + 1, Sekunden = z.Sekunden + uhr.Elapsed.TotalSeconds }
                              : z with { Nachgeholt = z.Nachgeholt + 1, Sekunden = z.Sekunden + uhr.Elapsed.TotalSeconds });
        }
        catch (Exception e)
        {
            Log.Schreiben($"OCR Bild {frameId}: {e.GetType().Name} {e.Message}");
            Zaehlen(z => z with { Fehler = z.Fehler + 1 });
            try { index.OcrFehler(frameId); } catch (Exception f) { Log.Schreiben($"OCR-Fehler nicht vermerkt: {f.Message}"); }
        }
    }

    /// <summary>Holt im Leerlauf offene Bilder aus abgeschlossenen Segmenten nach.</summary>
    public void Nachholen(int anzahl = 5)
    {
        lock (schloss)
        {
            if (nachholenLaeuft || wartend > 0) return;
            nachholenLaeuft = true;
        }
        arbeit.Add(() =>
        {
            try
            {
                // Live-Bilder laufen auf demselben Thread, was hier noch offen ist, bearbeitet also niemand sonst
                foreach (var f in index.OffeneFrames(anzahl))
                {
                    lock (schloss) if (wartend > 0) return;
                    Erkennen(f.Id, f.DisplayId, f.Zeit, () => video.Lesen(ablage.Absolut(f.SegmentPfad), f.Pts), f.AppName, f.Titel, live: false);
                }
            }
            catch (Exception e) { Log.Schreiben($"Nachholen: {e.Message}"); }
            finally { lock (schloss) nachholenLaeuft = false; }
        });
    }

    /// <summary>Arbeitet Wartendes ab, höchstens so lange.</summary>
    public void Leeren(TimeSpan hoechstens)
    {
        for (var uhr = Stopwatch.StartNew(); uhr.Elapsed < hoechstens; Thread.Sleep(50))
            lock (schloss) if (wartend == 0 && !nachholenLaeuft) return;
    }

    public void Dispose()
    {
        arbeit.CompleteAdding();
        thread.Join(TimeSpan.FromSeconds(5));
    }
}
