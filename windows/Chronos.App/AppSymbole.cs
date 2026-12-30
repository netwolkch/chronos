// AppSymbole.cs – Farbe und Symbol pro App
// Kontext: Benutzerkontext. Das Symbol kommt aus der Programmdatei (laufender Prozess, Registry „App Paths“, Windows-Ordner),
// sonst ein farbiges Kästchen mit dem Anfangsbuchstaben. Gesucht wird im Hintergrund und nur auf lokalen Laufwerken.

using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Chronos.Kern;
using Microsoft.Win32;

namespace Chronos.App;

public static class AppFarben
{
    /// <summary>Zehn gut unterscheidbare Töne wie auf dem Mac, ohne Rot-Magenta (Verwechslung mit Beere). Dunkel etwas gedämpft.</summary>
    private static readonly (double Ton, double Saettigung, double Helligkeit)[] Palette =
    [
        (30, 0.62, 0.90), (48, 0.65, 0.85), (120, 0.40, 0.64), (168, 0.55, 0.64), (192, 0.50, 0.80),
        (214, 0.56, 0.80), (238, 0.40, 0.74), (268, 0.38, 0.74), (28, 0.42, 0.58), (210, 0.18, 0.58),
    ];
    private static readonly Brush[] Hell = [.. Palette.Select(p => Fest(Farbe(p.Ton, p.Saettigung, p.Helligkeit)))];
    private static readonly Brush[] Dunkel = [.. Palette.Select(p => Fest(Farbe(p.Ton, p.Saettigung, p.Helligkeit * 0.88)))];
    private static readonly Brush Unbekannt = Fest(Color.FromArgb(128, 128, 128, 128));

    /// <param name="schluessel">Programm, sonst AppName.</param>
    public static Brush Pinsel(string? schluessel, bool dunkel = false) => string.IsNullOrEmpty(schluessel)
        ? Unbekannt : (dunkel ? Dunkel : Hell)[Zeitstrahl.Farbnummer(schluessel, Palette.Length)];

    /// <summary>Ist das Design dunkel? Erkannt an heller Schrift.</summary>
    public static bool IstDunkel(Brush? schrift) => schrift is SolidColorBrush { Color: var c } && c.R + c.G + c.B > 384;

    private static SolidColorBrush Fest(Color c) { var p = new SolidColorBrush(c); p.Freeze(); return p; }

    private static Color Farbe(double ton, double saettigung, double helligkeit)
    {
        byte Kanal(double n)
        {
            var k = (n + ton / 60) % 6;
            return (byte)Math.Round(255 * (helligkeit - helligkeit * saettigung * Math.Clamp(Math.Min(k, 4 - k), 0, 1)));
        }
        return Color.FromRgb(Kanal(5), Kanal(3), Kanal(1));
    }
}

public static class AppSymbole
{
    private static readonly ConcurrentDictionary<string, Lazy<Task<ImageSource?>>> Gefunden = new(StringComparer.OrdinalIgnoreCase);
    private static readonly ConcurrentDictionary<string, ImageSource> Buchstaben = new();

    /// <summary>Symbol aus der Programmdatei, null, wenn es keines gibt.</summary>
    /// <param name="programm">Name der Programmdatei: msedge.exe</param>
    public static Task<ImageSource?> Suchen(string programm) =>
        Gefunden.GetOrAdd(programm, p => new(() => Task.Run(() => Laden(p)))).Value;

    /// <summary>Farbiges Kästchen mit dem Anfangsbuchstaben.</summary>
    public static ImageSource Buchstabe(string? programm, string? appName)
    {
        var name = string.IsNullOrWhiteSpace(appName) ? programm ?? "" : appName;
        var zeichen = name.EnumerateRunes().Where(System.Text.Rune.IsLetterOrDigit).Select(r => r.ToString().ToUpperInvariant()).FirstOrDefault("?");
        var schluessel = programm ?? appName ?? "";
        return Buchstaben.GetOrAdd($"{schluessel}|{zeichen}", _ =>
        {
            var text = new FormattedText(zeichen, Texte.Kultur, FlowDirection.LeftToRight,
                new Typeface(new FontFamily("Segoe UI"), FontStyles.Normal, FontWeights.SemiBold, FontStretches.Normal), 20, Brushes.White, 1);
            var gruppe = new DrawingGroup();
            using (var dc = gruppe.Open())
            {
                dc.DrawRoundedRectangle(AppFarben.Pinsel(schluessel), null, new Rect(0, 0, 32, 32), 7, 7);
                dc.DrawGeometry(Brushes.White, null, text.BuildGeometry(new Point((32 - text.Width) / 2, (32 - text.Height) / 2)));
            }
            var bild = new DrawingImage(gruppe);
            bild.Freeze();
            return bild;
        });
    }

    private static ImageSource? Laden(string programm)
    {
        // Nur Dateinamen: Aus der Datenbank soll kein Pfad geöffnet werden
        if (programm.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) return null;
        foreach (var pfad in Pfade(programm))
        {
            try { if (Lokal(pfad) && File.Exists(pfad) && AusDatei(pfad) is { } b) return b; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or ExternalException) { }
        }
        return null;
    }

    private static IEnumerable<string> Pfade(string programm)
    {
        foreach (var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(programm)))
        {
            string? pfad = null;
            // Prozesse mit höheren Rechten geben ihren Pfad nicht preis
            using (p) try { pfad = p.MainModule?.FileName; } catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { }
            if (pfad is not null) yield return pfad;
        }
        foreach (var wurzel in new[] { Registry.CurrentUser, Registry.LocalMachine })
        {
            using var k = wurzel.OpenSubKey($@"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\{programm}");
            if (k?.GetValue(null) is string { Length: > 0 } pfad) yield return Environment.ExpandEnvironmentVariables(pfad.Trim('"'));
        }
        yield return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), programm);
        yield return Path.Combine(Environment.SystemDirectory, programm);
    }

    private static bool Lokal(string pfad) => Path.IsPathFullyQualified(pfad) && !pfad.StartsWith(@"\\", StringComparison.Ordinal)
        && new DriveInfo(pfad[..1]).DriveType is DriveType.Fixed or DriveType.Removable;

    private static BitmapSource? AusDatei(string pfad)
    {
        if (PrivateExtractIcons(pfad, 0, 48, 48, out var symbol, out _, 1, 0) is 0 or uint.MaxValue || symbol == 0) return null;
        try
        {
            var b = Imaging.CreateBitmapSourceFromHIcon(symbol, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
            b.Freeze();
            return b;
        }
        finally { DestroyIcon(symbol); }
    }

    [DllImport("user32.dll", EntryPoint = "PrivateExtractIconsW", CharSet = CharSet.Unicode)]
    private static extern uint PrivateExtractIcons(string datei, int index, int breite, int hoehe, out nint symbol, out uint id, uint anzahl, uint flags);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyIcon(nint symbol);
}

/// <summary>Zeigt das Symbol einer App: sofort den Buchstaben, dann das echte. &lt;l:AppSymbol Programm="{Binding Programm}" AppName="{Binding AppName}" /&gt;</summary>
public sealed class AppSymbol : Image
{
    public static readonly DependencyProperty ProgrammProperty = DependencyProperty.Register(nameof(Programm), typeof(string), typeof(AppSymbol),
        new PropertyMetadata(null, (d, _) => ((AppSymbol)d).Erneuern()));
    public static readonly DependencyProperty AppNameProperty = DependencyProperty.Register(nameof(AppName), typeof(string), typeof(AppSymbol),
        new PropertyMetadata(null, (d, _) => ((AppSymbol)d).Erneuern()));

    public string? Programm { get => (string?)GetValue(ProgrammProperty); set => SetValue(ProgrammProperty, value); }
    public string? AppName { get => (string?)GetValue(AppNameProperty); set => SetValue(AppNameProperty, value); }

    public AppSymbol() => RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.HighQuality);

    private async void Erneuern()
    {
        var p = Programm;
        var suche = string.IsNullOrEmpty(p) ? null : AppSymbole.Suchen(p);
        if (suche is { IsCompletedSuccessfully: true, Result: { } da }) { Source = da; return; }
        Source = AppSymbole.Buchstabe(p, AppName);
        if (suche is null) return;
        try { if (await suche is { } b && Programm == p) Source = b; }
        catch (Exception e) { Debug.WriteLine(e); } // dann bleibt der Buchstabe
    }
}
