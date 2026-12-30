// Texterkennung.cs – Windows.Media.Ocr, Format der Boxen wie in docs/boxes.md
// Kontext: Benutzerkontext, lokal, nicht im Thread der Oberfläche. Braucht das Sprachpaket der gewünschten Sprache.
// Unterschied zum Mac: Die Engine liest nur eine Sprache auf einmal und liefert keine Konfidenz (c ist immer 1).

using System.Runtime.InteropServices.WindowsRuntime;
using Chronos.Kern;
using Windows.Globalization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using static Chronos.Kern.Texte;

namespace Chronos.Windows;

public sealed class Texterkennung : ITexterkennung
{
    /// <summary>Überlapp der Teilbilder. Wörter bis zur halben Breite davon sind in einem der beiden Teile ganz.</summary>
    private const int Ueberlapp = 400;

    private readonly OcrEngine engine;

    /// <summary>Kennung der benutzten Sprache, z. B. de-CH.</summary>
    public string Sprache => engine.RecognizerLanguage.LanguageTag;

    public Texterkennung(IReadOnlyList<string> sprachen)
    {
        engine = sprachen.Select(Installiert).OfType<Language>().Select(OcrEngine.TryCreateFromLanguage).FirstOrDefault(e => e is not null)
            ?? OcrEngine.TryCreateFromUserProfileLanguages()
            ?? throw new InvalidOperationException(L(
                "Keine Sprache für die Texterkennung installiert. Einstellungen > Zeit und Sprache > Sprache und Region > Sprache hinzufügen, Option „Optische Zeichenerkennung“.",
                "No language for text recognition installed. Settings > Time & language > Language & region > Add a language, feature “Optical character recognition”."));
    }

    public static IReadOnlyList<string> FehlendeSprachen(IReadOnlyList<string> sprachen) => [.. sprachen.Where(s => Installiert(s) is null)];

    /// <summary>Genau diese Sprache, sonst eine andere Region davon: de-DE passt auch auf de-CH.</summary>
    private static Language? Installiert(string sprache)
    {
        static string Haupt(string kennung) => kennung.Split('-')[0];
        var alle = OcrEngine.AvailableRecognizerLanguages;
        return alle.FirstOrDefault(l => l.LanguageTag.Equals(sprache, StringComparison.OrdinalIgnoreCase))
            ?? alle.FirstOrDefault(l => Haupt(l.LanguageTag).Equals(Haupt(sprache), StringComparison.OrdinalIgnoreCase));
    }

    private readonly record struct Wort(double Links, double Oben, double Rechts, double Unten, string Text)
    {
        public double Hoehe => Unten - Oben;
    }

    private readonly record struct Teil(int Start, int Laenge, double Von, double Bis);

    public OcrErgebnis Erkennen(Bild bild)
    {
        var zeilen = new List<List<Wort>>();
        var max = (int)Math.Min(OcrEngine.MaxImageDimension, 16_384);
        var spalten = Teile(bild.Breite, max);
        foreach (var hoch in Teile(bild.Hoehe, max))
            foreach (var quer in spalten)
                Verbinden(zeilen, Lesen(bild, quer, hoch), quer.Von);
        return new([.. zeilen.SelectMany(Spalten).Select(z => Box(z, bild))]);
    }

    /// <summary>Überlappende Teile. Jedes Wort gehört dem Teil, in dessen Bereich Von…Bis seine Mitte liegt, so kommt keines doppelt.</summary>
    private static List<Teil> Teile(int laenge, int max)
    {
        if (laenge <= max) return [new(0, laenge, double.MinValue, double.MaxValue)];
        var teile = new List<Teil>();
        for (var start = 0; ; start += max - Ueberlapp)
        {
            var letzter = start + max >= laenge;
            teile.Add(new(start, letzter ? laenge - start : max, start == 0 ? double.MinValue : start + Ueberlapp / 2.0,
                          letzter ? double.MaxValue : start + max - Ueberlapp / 2.0));
            if (letzter) return teile;
        }
    }

    private List<List<Wort>> Lesen(Bild bild, Teil quer, Teil hoch)
    {
        using var bitmap = SoftwareBitmap.CreateCopyFromBuffer(Ausschnitt(bild, quer, hoch).AsBuffer(), BitmapPixelFormat.Bgra8, quer.Laenge, hoch.Laenge);
        var ergebnis = engine.RecognizeAsync(bitmap).AsTask().GetAwaiter().GetResult();

        // Bei schrägem Text gelten die Rechtecke für das gerade gedrehte Bild: um die Bildmitte zurückdrehen
        var winkel = (ergebnis.TextAngle ?? 0) * Math.PI / 180;
        var (sin, cos) = Math.SinCos(winkel);
        double mx = quer.Laenge / 2.0, my = hoch.Laenge / 2.0;
        Wort Drehen(global::Windows.Foundation.Rect r, string text)
        {
            double dx = r.X + r.Width / 2 - mx, dy = r.Y + r.Height / 2 - my;
            var (x, y) = (quer.Start + mx + dx * cos - dy * sin, hoch.Start + my + dx * sin + dy * cos);
            var b = (Math.Abs(r.Width * cos) + Math.Abs(r.Height * sin)) / 2;
            var h = (Math.Abs(r.Width * sin) + Math.Abs(r.Height * cos)) / 2;
            return new(x - b, y - h, x + b, y + h, text);
        }

        var zeilen = new List<List<Wort>>();
        foreach (var zeile in ergebnis.Lines)
        {
            var woerter = zeile.Words.Select(w => Drehen(w.BoundingRect, w.Text.Trim())).Where(w => w.Text != "")
                .Where(w => (w.Links + w.Rechts) / 2 is var x && (w.Oben + w.Unten) / 2 is var y && x >= quer.Von && x < quer.Bis && y >= hoch.Von && y < hoch.Bis)
                .OrderBy(w => w.Links).ToList();
            if (woerter.Count > 0) zeilen.Add(woerter);
        }
        return zeilen;
    }

    private static byte[] Ausschnitt(Bild bild, Teil quer, Teil hoch)
    {
        if (quer.Laenge == bild.Breite && hoch.Laenge == bild.Hoehe) return bild.Bgra;
        var teil = new byte[quer.Laenge * hoch.Laenge * 4];
        for (var y = 0; y < hoch.Laenge; y++)
            bild.Bgra.AsSpan(((hoch.Start + y) * bild.Breite + quer.Start) * 4, quer.Laenge * 4).CopyTo(teil.AsSpan(y * quer.Laenge * 4));
        return teil;
    }

    /// <summary>Setzt Zeilen zusammen, die an der Grenze zum Teil links davon zerschnitten sind. Sonst würde z. B. eine IBAN dort nicht erkannt.</summary>
    private static void Verbinden(List<List<Wort>> zeilen, List<List<Wort>> neue, double grenze)
    {
        foreach (var neu in neue)
        {
            var links = grenze == double.MinValue ? null : zeilen.Find(z =>
                z[^1] is var a && neu[0] is var b && (a.Links + a.Rechts) / 2 < grenze && b.Links - a.Rechts < 1.5 * Math.Max(a.Hoehe, b.Hoehe)
                && b.Links - a.Rechts > -Math.Max(a.Hoehe, b.Hoehe) && Math.Abs(a.Oben + a.Unten - b.Oben - b.Unten) < Math.Min(a.Hoehe, b.Hoehe));
            if (links is null) zeilen.Add(neu);
            else links.AddRange(neu);
        }
    }

    /// <summary>Die Engine fasst manchmal Text aus zwei Spalten zu einer Zeile zusammen. An grossen Lücken trennen.</summary>
    private static IEnumerable<List<Wort>> Spalten(List<Wort> zeile)
    {
        var hoehe = zeile.Max(w => w.Hoehe);
        var start = 0;
        for (var i = 1; i < zeile.Count; i++)
        {
            if (zeile[i].Links - zeile[i - 1].Rechts <= 1.5 * hoehe) continue;
            yield return zeile[start..i];
            start = i;
        }
        yield return zeile[start..];
    }

    private static TextBox Box(List<Wort> zeile, Bild bild)
    {
        var links = Math.Clamp(zeile.Min(w => w.Links) / bild.Breite, 0, 1);
        var rechts = Math.Clamp(zeile.Max(w => w.Rechts) / bild.Breite, 0, 1);
        var oben = Math.Clamp(zeile.Min(w => w.Oben) / bild.Hoehe, 0, 1);
        var unten = Math.Clamp(zeile.Max(w => w.Unten) / bild.Hoehe, 0, 1);
        return new(links, 1 - unten, rechts - links, unten - oben, string.Join(' ', zeile.Select(w => w.Text)), 1);
    }
}
