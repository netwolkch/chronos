// BildFormat.cs – Zeiten lesbar machen, Texte und Bilder kopieren und sichern
// Kontext: Benutzerkontext. Gegenstück zu Format und BildAktionen auf dem Mac.

using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media.Imaging;
using Chronos.Kern;
using Microsoft.Win32;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public static class BildFormat
{
    public static string Uhr(double t) => Zeit.Lokal(t).ToString("HH:mm", Kultur);
    public static string Sekunden(double t) => Zeit.Lokal(t).ToString("HH:mm:ss", Kultur);

    /// <summary>„heute 14:32“, „Mo 3. Nov. 14:32“</summary>
    public static string Zeitpunkt(double t)
    {
        var d = Zeit.Lokal(t);
        if (d.Date == DateTime.Today) return L("heute ", "today ") + Uhr(t);
        if (d.Date == DateTime.Today.AddDays(-1)) return L("gestern ", "yesterday ") + Uhr(t);
        return d.ToString(d.Year == DateTime.Today.Year ? L("ddd d. MMM HH:mm", "ddd d MMM HH:mm") : L("d.M.yyyy HH:mm", "d MMM yyyy HH:mm"), Kultur);
    }

    public static string Tag(DateTime d) => d.ToString(
        d.Date == DateTime.Today ? L("'Heute,' d. MMMM", "'Today,' d MMMM")
        : d.Date == DateTime.Today.AddDays(-1) ? L("'Gestern,' d. MMMM", "'Yesterday,' d MMMM")
        : L("dddd, d. MMMM yyyy", "dddd, d MMMM yyyy"), Kultur);
}

public static class BildAktionen
{
    public static void TextKopieren(string text) => Kopieren(() => Clipboard.SetDataObject(text, true));
    public static void Kopieren(BitmapSource bild) => Kopieren(() => Clipboard.SetImage(bild));

    private static void Kopieren(Action aktion)
    {
        try { aktion(); }
        catch (ExternalException) // Ein anderes Programm hält die Zwischenablage
        {
            Melden(L("Die Zwischenablage ist gerade belegt. Versuche es nochmals.", "The clipboard is busy. Please try again."));
        }
    }

    public static async void Sichern(BitmapSource bild, FrameInfo info, Window? fenster)
    {
        var name = $"Chronos {Zeit.Lokal(info.Zeit):yyyy-MM-dd HH.mm.ss}{(info.AppName is { } a ? " " + a : "")}.png";
        var dialog = new SaveFileDialog
        {
            FileName = string.Concat(name.Split(Path.GetInvalidFileNameChars())), DefaultExt = ".png", AddExtension = true,
            Filter = L("PNG-Bild", "PNG image") + "|*.png",
        };
        if (dialog.ShowDialog(fenster) != true) return;
        try
        {
            await Task.Run(() =>
            {
                var png = new PngBitmapEncoder();
                png.Frames.Add(BitmapFrame.Create(bild));
                using var datei = File.Create(dialog.FileName);
                png.Save(datei);
            });
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ExternalException)
        {
            Melden(L("Das Bild liess sich nicht sichern: ", "The image could not be saved: ") + e.Message);
        }
    }

    private static void Melden(string text) => MessageBox.Show(text, "Chronos", MessageBoxButton.OK, MessageBoxImage.Warning);
}
