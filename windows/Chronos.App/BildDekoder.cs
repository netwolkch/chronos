// BildDekoder.cs – holt Bilder aus den Videos, eines nach dem andern in einem Hintergrund-Thread
// Kontext: Benutzerkontext. Dekodieren dauert 50 bis 300 ms. Das grosse Bild geht vor Miniaturen, Vorladen kommt zuletzt.
// Wer sein Token abbricht, bekommt kein Bild mehr: So zählt beim schnellen Spulen nur das zuletzt verlangte.

using System.Windows.Media;
using System.Windows.Media.Imaging;
using Chronos.Kern;

namespace Chronos.App;

public enum Vorrang { Vorladen, Miniatur, Gross }

public static class BildDekoder
{
    /// <summary>Breite der Miniaturen in Pixeln, reicht für die Liste und die Vorschau der Zeitleiste bei 150 %.</summary>
    private const int MiniaturBreite = 320;

    private sealed record Auftrag(FrameInfo Info, Vorrang Vorrang, CancellationToken Abbruch)
    {
        public TaskCompletionSource<BitmapSource> Ergebnis { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    private static readonly Lock Schloss = new();
    // Ein grosses Bild braucht rund 8 MB, eine Miniatur 0,2 MB
    private static readonly LruSpeicher<long, BitmapSource> Grosse = new(12), Kleine = new(150);
    private static readonly List<Auftrag> Offen = [];
    private static bool arbeitet;

    /// <summary>Das grosse Bild, wenn es schon da ist.</summary>
    public static BitmapSource? ImSpeicher(long id) { lock (Schloss) return Grosse.Holen(id); }

    public static void Leeren() { lock (Schloss) { Grosse.Leeren(); Kleine.Leeren(); } }

    /// <summary>Eingefrorenes Bild. Wirft, wenn das Video fehlt oder das Bild noch nicht lesbar ist.</summary>
    public static Task<BitmapSource> Laden(FrameInfo info, Vorrang vorrang, CancellationToken abbruch = default)
    {
        lock (Schloss)
        {
            if ((vorrang == Vorrang.Miniatur ? Kleine : Grosse).Holen(info.Id) is { } da) return Task.FromResult(da);
            var a = new Auftrag(info, vorrang, abbruch);
            Offen.Add(a);
            if (!arbeitet) { arbeitet = true; Task.Run(Arbeiten); }
            return a.Ergebnis.Task;
        }
    }

    private static void Arbeiten()
    {
        while (Naechster() is { } a)
        {
            try { a.Ergebnis.SetResult(Holen(a)); }
            catch (Exception e) { a.Ergebnis.SetException(e); }
        }
    }

    private static Auftrag? Naechster()
    {
        lock (Schloss)
        {
            Offen.RemoveAll(a => a.Abbruch.IsCancellationRequested && a.Ergebnis.TrySetCanceled(a.Abbruch));
            Auftrag? bester = null;
            // Beim Vorladen der Reihe nach, sonst das zuletzt verlangte zuerst
            foreach (var a in Offen)
                if (bester is null || a.Vorrang > bester.Vorrang || (a.Vorrang == bester.Vorrang && a.Vorrang != Vorrang.Vorladen)) bester = a;
            if (bester is null) arbeitet = false; else Offen.Remove(bester);
            return bester;
        }
    }

    private static BitmapSource Holen(Auftrag a)
    {
        var id = a.Info.Id;
        BitmapSource? gross;
        lock (Schloss)
        {
            gross = Grosse.Holen(id);
            if ((a.Vorrang == Vorrang.Miniatur ? Kleine.Holen(id) : gross) is { } da) return da;
        }
        gross ??= Dekodieren(a.Info);
        if (a.Vorrang != Vorrang.Miniatur) { lock (Schloss) Grosse.Setzen(id, gross); return gross; }
        var klein = Verkleinern(gross);
        lock (Schloss) Kleine.Setzen(id, klein);
        return klein;
    }

    private static BitmapSource Dekodieren(FrameInfo info)
    {
        var leser = Daten.Leser ?? throw new InvalidOperationException("Keine Datenbank");
        var b = Daten.Video.Lesen(leser.Ablage.Absolut(info.SegmentPfad), info.Pts);
        // Bgr32: Videos haben keine Transparenz, das vierte Byte ist nicht verlässlich
        return Fest(BitmapSource.Create(b.Breite, b.Hoehe, 96, 96, PixelFormats.Bgr32, null, b.Bgra, b.Breite * 4));
    }

    private static BitmapSource Verkleinern(BitmapSource b)
    {
        var s = Math.Min(1, (double)MiniaturBreite / b.PixelWidth);
        var t = new TransformedBitmap(b, new ScaleTransform(s, s));
        // Kopieren, sonst hält die Miniatur das grosse Bild im Speicher
        var zeile = (t.PixelWidth * t.Format.BitsPerPixel + 7) / 8;
        var daten = new byte[zeile * t.PixelHeight];
        t.CopyPixels(daten, zeile, 0);
        return Fest(BitmapSource.Create(t.PixelWidth, t.PixelHeight, 96, 96, t.Format, null, daten, zeile));
    }

    private static BitmapSource Fest(BitmapSource b) { b.Freeze(); return b; }
}
