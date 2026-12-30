// Zeitring.cs – Symbol neben der Uhr, dieselbe Zeichnung wie in der Menüleiste des Macs (Sources/ChronosApp/Symbol.swift)
// Kontext: Benutzerkontext. Einfarbig wie die Symbole von Windows: weiss auf dunkler Taskleiste, schwarz auf heller.
//
// Zustände: normal = Ring mit Punkt · pausiert = Ring blass mit Pause-Balken · Warnung = Ring blass mit Ausrufezeichen.

using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using Chronos.Kern;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace Chronos.App;

internal static class Zeitring
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint FindWindowW(string klasse, string? titel);
    [DllImport("user32.dll")] private static extern uint GetDpiForWindow(nint fenster);
    [DllImport("user32.dll")] private static extern int GetSystemMetricsForDpi(int index, uint dpi);

    private static readonly (float Von, float Bis)[] Ring = [(22, 84), (106, 152), (174, 246), (268, 322)];

    /// <summary>Kantenlänge in Pixeln, passend zur Skalierung des Bildschirms mit der Taskleiste.</summary>
    public static int Groesse()
    {
        const int SM_CXSMICON = 49;
        var dpi = FindWindowW("Shell_TrayWnd", null) is var leiste and not 0 ? GetDpiForWindow(leiste) : 0;
        return Math.Max(16, GetSystemMetricsForDpi(SM_CXSMICON, dpi == 0 ? 96 : dpi));
    }

    /// <summary>Farbe der Taskleiste. Sie hat ein eigenes Design, unabhängig von dem der Apps.</summary>
    public static Color Farbe()
    {
        if (Forms.SystemInformation.HighContrast) return Color.FromArgb(SystemColors.WindowText.ToArgb());
        using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
        return k?.GetValue("SystemUsesLightTheme") is 1 ? Color.Black : Color.White;
    }

    public static Icon Symbol(LagebildArt art, int pixel, Color farbe)
    {
        // Als .ico im Speicher mit einem PNG darin. GetHicon rechnet die Deckkraft ein, Windows beim Zeichnen nochmals: Der blasse Ring verschwände fast
        using var bild = Bild(art, pixel, farbe);
        using var png = new MemoryStream();
        bild.Save(png, System.Drawing.Imaging.ImageFormat.Png);
        using var ico = new MemoryStream();
        using var w = new BinaryWriter(ico);
        w.Write((ushort)0); w.Write((ushort)1); w.Write((ushort)1);                     // Art: Symbol, ein Bild
        w.Write((byte)pixel); w.Write((byte)pixel); w.Write((ushort)0);                 // Breite, Höhe, ohne Palette
        w.Write((ushort)1); w.Write((ushort)32); w.Write((uint)png.Length); w.Write(22u); // Ebenen, Bit pro Pixel, Länge, Beginn
        w.Write(png.ToArray());
        ico.Position = 0;
        return new Icon(ico, pixel, pixel);
    }

    public static Bitmap Bild(LagebildArt art, int pixel, Color farbe)
    {
        var bild = new Bitmap(pixel, pixel, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(bild);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        // Gezeichnet wird im Raster des Macs, 18 × 18. Dessen Rand von einem halben Punkt fällt weg, Windows lässt selbst Platz
        g.ScaleTransform(pixel / 17f, pixel / 17f);
        g.TranslateTransform(-0.5f, -0.5f);

        // Ruht die Aufnahme, zum Beispiel bei gesperrtem Bildschirm, sieht das Symbol normal aus
        var normal = art is LagebildArt.Laeuft or LagebildArt.Ruht;
        using (var stift = new Pen(normal ? farbe : Color.FromArgb(115, farbe), 2.2f))
            foreach (var (von, bis) in Ring) g.DrawArc(stift, 9 - 6.4f, 9 - 6.4f, 12.8f, 12.8f, von - 90, bis - von);

        using var pinsel = new SolidBrush(farbe);
        void Kreis(float x, float y, float r) => g.FillEllipse(pinsel, x - r, y - r, 2 * r, 2 * r);
        void Balken(float x, float y, float b, float h)
        {
            using var rund = new Pen(farbe, b) { StartCap = LineCap.Round, EndCap = LineCap.Round };
            g.DrawLine(rund, x + b / 2, y + b / 2, x + b / 2, y + h - b / 2);
        }
        if (normal)
        {
            const double winkel = 352 * Math.PI / 180;
            Kreis(9 + 6.4f * (float)Math.Sin(winkel), 9 - 6.4f * (float)Math.Cos(winkel), 2.1f);
        }
        else if (art == LagebildArt.Warnung) { Balken(8, 5.1f, 2, 5); Kreis(9, 12.3f, 1.15f); }
        else { Balken(6.4f, 5.9f, 1.9f, 6.2f); Balken(9.7f, 5.9f, 1.9f, 6.2f); }
        return bild;
    }
}
