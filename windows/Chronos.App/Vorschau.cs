// Vorschau.cs – rendert alle Ansichten mit Demodaten als PNG, hell und dunkel, deutsch und englisch
// Kontext: Entwicklung, `Chronos.exe --vorschau ORDNER`. Nimmt nichts auf und rührt die echten Daten nicht an.

using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Chronos.Kern;

namespace Chronos.App;

internal static class Vorschau
{
    public static async Task Rendern(string ziel)
    {
        Directory.CreateDirectory(ziel);
        var temp = Path.Combine(Path.GetTempPath(), "chronos-vorschau-" + Guid.NewGuid());
        Daten.Ablage = new Ablage(temp);
        Daten.Video = new DemoVideo();
        Daten.Geheimnisse = new DemoGeheimnisse();
        App.Hier.Update.VorschauStand();
        var treffer = Demo.Erzeugen(Daten.Ablage);
        var speicher = new LesezeichenSpeicher(Daten.Ablage);
        speicher.Setzen(Daten.Leser!.Detail(treffer)!.Info, "Rückruf Müller wegen Drucker");
        if (Daten.Leser!.Detail(treffer - 100) is { } frueher) speicher.Setzen(frueher.Info, "");
        foreach (var (sprache, design) in new[] { (Sprache.De, ThemeMode.Light), (Sprache.De, ThemeMode.Dark), (Sprache.En, ThemeMode.Light) })
        {
            Texte.Aktuell = sprache;
            Application.Current.ThemeMode = design;
            var name = $"{(sprache == Sprache.De ? "de" : "en")}-{(design == ThemeMode.Dark ? "dunkel" : "hell")}";
            await Bild(new HauptFenster(), f => f.Zeigen(Ansicht.Suche), $"{name}-suche");
            await Bild(new HauptFenster(), f => { f.Zeigen(Ansicht.Suche); ((SucheAnsicht)f.Inhalt.Content).Feld.Text = "drucker"; }, $"{name}-suche-treffer");
            await Bild(new HauptFenster(), f => { f.Zeigen(Ansicht.Suche); ((SucheAnsicht)f.Inhalt.Content).Feld.Text = "Kaffeemaschine"; }, $"{name}-suche-ohne-treffer");
            await Bild(new HauptFenster(), f => f.BildZeigen(treffer, ["drucker"]), $"{name}-zeitleiste");
            // Popups lassen sich nicht aufnehmen, darum in eigenen Fenstern
            var info = Daten.Leser!.Detail(treffer)!.Info;
            var uebersicht = new UebersichtAnsicht();
            await Bild(new Window { Content = uebersicht, SizeToContent = SizeToContent.WidthAndHeight },
                f => { f.Show(); uebersicht.Zeigen(DateTime.Today, null, Daten.Leser!.Frames(0, 4e9, info.DisplayId)); }, $"{name}-uebersicht");
            var lesezeichen = new LesezeichenAnsicht();
            await Bild(new Window { Content = lesezeichen, SizeToContent = SizeToContent.WidthAndHeight }, f => { f.Show(); lesezeichen.Zeigen(info); }, $"{name}-lesezeichen");
            await Bild(new HauptFenster(), f => f.Zeigen(Ansicht.Fragen), $"{name}-fragen");
            foreach (var b in Enum.GetValues<Bereich>()) await Bild(new EinstellungenFenster(b), f => f.Show(), $"{name}-einstellungen-{b.ToString().ToLowerInvariant()}");
            await Bild(new EinrichtungFenster(), f => f.Show(), $"{name}-einrichtung");
        }

        Symbole(Path.Combine(ziel, "symbole.png"));

        async Task Bild<T>(T fenster, Action<T> zeigen, string name) where T : Window
        {
            (fenster.WindowStartupLocation, fenster.Left, fenster.Top, fenster.ShowInTaskbar) = (WindowStartupLocation.Manual, 0, 0, false);
            zeigen(fenster);
            await Task.Delay(2000); // Laden im Hintergrund abwarten
            var inhalt = (FrameworkElement)fenster.Content;
            var bild = new RenderTargetBitmap((int)inhalt.ActualWidth, (int)inhalt.ActualHeight, 96, 96, PixelFormats.Pbgra32);
            var grund = new DrawingVisual();
            using (var d = grund.RenderOpen())
            {
                d.DrawRectangle(Application.Current.ThemeMode == ThemeMode.Dark ? new SolidColorBrush(Color.FromRgb(32, 32, 32)) : new SolidColorBrush(Color.FromRgb(243, 243, 243)),
                                null, new Rect(0, 0, bild.Width, bild.Height));
                d.DrawRectangle(new VisualBrush(inhalt) { Stretch = Stretch.None, AlignmentX = AlignmentX.Left, AlignmentY = AlignmentY.Top, ViewboxUnits = BrushMappingMode.Absolute, Viewbox = new Rect(0, 0, bild.Width, bild.Height) }, null, new Rect(0, 0, bild.Width, bild.Height));
            }
            bild.Render(grund);
            var png = new PngBitmapEncoder { Frames = { BitmapFrame.Create(bild) } };
            using (var datei = File.Create(Path.Combine(ziel, name + ".png"))) png.Save(datei);
            if (fenster is HauptFenster h) h.EndgueltigSchliessen(); else fenster.Close();
        }
    }

    /// <summary>Symbol neben der Uhr: links in echter Grösse (100 bis 200 %), rechts stark vergrössert, auf dunkler und heller Taskleiste.</summary>
    private static void Symbole(string datei)
    {
        LagebildArt[] arten = [LagebildArt.Laeuft, LagebildArt.Pausiert, LagebildArt.Warnung];
        using var bild = new System.Drawing.Bitmap(760, 480);
        using var g = System.Drawing.Graphics.FromImage(bild);
        g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = System.Drawing.Drawing2D.PixelOffsetMode.Half;
        foreach (var hell in new[] { false, true })
        {
            var x0 = hell ? 380 : 0;
            using var grund = new System.Drawing.SolidBrush(hell ? System.Drawing.Color.FromArgb(238, 238, 238) : System.Drawing.Color.FromArgb(32, 32, 32));
            g.FillRectangle(grund, x0, 0, 380, 480);
            for (var i = 0; i < arten.Length; i++)
            {
                var x = x0 + 16;
                foreach (var pixel in new[] { 16, 20, 24, 32, 128 })
                {
                    // Das fertige Symbol, gezeichnet von Windows wie in der Taskleiste, damit auch die Umwandlung geprüft ist
                    var echt = pixel == 128 ? 16 : pixel;
                    using var symbol = Zeitring.Symbol(arten[i], echt, hell ? System.Drawing.Color.Black : System.Drawing.Color.White);
                    using var b = new System.Drawing.Bitmap(echt, echt);
                    using (var flaeche = System.Drawing.Graphics.FromImage(b))
                    {
                        flaeche.FillRectangle(grund, 0, 0, echt, echt);
                        flaeche.DrawIcon(symbol, new System.Drawing.Rectangle(0, 0, echt, echt));
                    }
                    g.DrawImage(b, new System.Drawing.Rectangle(x, 16 + i * 155, pixel, pixel));
                    x += pixel + 16;
                }
            }
        }
        bild.Save(datei, System.Drawing.Imaging.ImageFormat.Png);
    }
}

/// <summary>Ein erfundener Arbeitstag, heute ab 08:00.</summary>
internal static class Demo
{
    private static readonly (string Programm, string App, string Titel, string[] Text)[] Fenster =
    [
        ("outlook.exe", "Outlook", "Posteingang – Muster AG", ["Posteingang", "Drucker im 2. OG druckt nicht", "Guten Morgen, der Drucker Müller meldet Papierstau.", "Offerte Netzwerk Muster AG"]),
        ("msedge.exe", "Microsoft Edge", "Intune – Geräte", ["Geräte | Übersicht", "Konformität 97 %", "ThinkPad-0417 · Windows 11 · konform"]),
        ("windowsterminal.exe", "Terminal", "ssh admin@srv-fab-01", ["admin@srv-fab-01:~$ df -h", "/dev/sda1   200G  148G  52G  74%", "admin@srv-fab-01:~$ systemctl status cups"]),
        ("winword.exe", "Word", "Konzept Drucker.docx", ["Konzept Druckerlandschaft", "Ausgangslage", "Heute stehen im 2. OG drei Drucker verschiedener Hersteller."]),
    ];

    /// <summary>Liefert die ID eines Bilds zum Drucker.</summary>
    public static long Erzeugen(Ablage ablage)
    {
        ablage.Anlegen();
        // Eine Adresse auf diesem PC, damit auch aus Versehen nichts hinausgeht
        new KiKonfiguration
        {
            Eingeschaltet = true, Vorlage = KiVorlage.Eigene, EigeneAdresse = "http://localhost:1/v1", BestaetigteAdresse = "http://localhost:1/v1",
            Modelle = { ["http://localhost:1/v1"] = "demo" },
        }.Speichern(ablage.Ki);
        using var index = new Chronos.Kern.Index(ablage.Datenbank);
        var planer = new SegmentPlaner(5, TimeZoneInfo.Local);
        var ende = Math.Max(Zeit.VonLokal(DateTime.Today.AddHours(1)), Zeit.Jetzt - 600);
        var beginn = Math.Max(Zeit.VonLokal(DateTime.Today), ende - 4 * 3600);
        long segment = 0, treffer = 0;
        double start = 0;
        var n = 0;
        for (var t = beginn; t < ende; t += 20, n++)
        {
            // Mittagspause
            if (n is > 300 and < 420) continue;
            var f = Fenster[n / 45 % Fenster.Length];
            if (segment == 0 || planer.IstAbgelaufen(start, t))
            {
                if (segment != 0) index.SegmentAbschliessen(segment, t);
                (segment, start) = (index.SegmentAnlegen(planer.Pfad(t, "d1"), t, 1920, 1080, "DEMO", "ThinkPad"), t);
            }
            var id = index.FrameEinfuegen(new(segment, t - start, t, f.Programm, f.App, f.Titel));
            index.OcrSpeichern(id, "DEMO", t, new([.. f.Text.Select((z, i) => new Chronos.Kern.TextBox(0.08, 0.86 - i * 0.07, Math.Min(0.8, z.Length * 0.0069), 0.034, z, 1))]), f.App, f.Titel);
            if (f.App == "Outlook") treffer = id;
        }
        index.SegmentAbschliessen(segment, ende);
        DemoVideo.Ablage = ablage;
        return treffer;
    }
}

internal sealed class DemoVideo : IVideo
{
    public static Ablage? Ablage;
    public string Format => "HEVC";
    public IVideoSchreiber Oeffnen(string pfad, int breite, int hoehe, double start, double qualitaet, int keyframeIntervall) => throw new NotSupportedException();

    /// <summary>Zeichnet die Textboxen des Bilds.</summary>
    public Bild Lesen(string pfad, double pts)
    {
        using var leser = new Leser(Ablage!);
        var relativ = Path.GetRelativePath(Ablage!.Ordner, pfad).Replace('\\', '/');
        var id = leser.Abfrage("SELECT f.id FROM frame f JOIN segment s ON s.id = f.segment_id WHERE s.path = ? ORDER BY abs(f.pts - ?) LIMIT 1", r => r.GetInt64(0), relativ, pts)[0];
        var visual = new DrawingVisual();
        using (var d = visual.RenderOpen())
        {
            d.DrawRectangle(Brushes.White, null, new Rect(0, 0, 1920, 1080));
            d.DrawRectangle(new SolidColorBrush(Color.FromRgb(0x1F, 0x3A, 0x5F)), null, new Rect(0, 0, 1920, 60));
            foreach (var b in leser.Detail(id)!.Ocr.Boxen)
                d.DrawText(new FormattedText(b.T, CultureInfo.InvariantCulture, FlowDirection.LeftToRight, new Typeface("Segoe UI"), b.H * 1080 * 0.8, Brushes.Black, 1),
                           new Point(b.X * 1920, (1 - b.Y - b.H) * 1080));
        }
        var bild = new RenderTargetBitmap(1920, 1080, 96, 96, PixelFormats.Pbgra32);
        bild.Render(visual);
        var daten = new byte[1920 * 1080 * 4];
        bild.CopyPixels(daten, 1920 * 4, 0);
        return new Bild(1920, 1080, daten);
    }
}

internal sealed class DemoGeheimnisse : IGeheimnisse
{
    private readonly Dictionary<string, string> werte = [];
    public string? Lesen(string konto) => werte.GetValueOrDefault(konto);
    public void Schreiben(string konto, string wert) => werte[konto] = wert;
    public void Loeschen(string konto) => werte.Remove(konto);
}
