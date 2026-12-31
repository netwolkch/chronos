// UebersichtAnsicht.xaml.cs – Tagesübersicht: Zeit pro App und Fenster, zum Kopieren oder als CSV
// Kontext: Benutzerkontext. Rechnet im Kern (Tagesuebersicht) mit den Bildern der Zeitleiste, ohne KI und ohne Verbindung.
// Gilt für den gewählten Bildschirm, wie die Zeitleiste.

using System.IO;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Chronos.Kern;
using Microsoft.Win32;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public sealed record UebersichtFenster(string Titel, string Dauer);

public sealed record UebersichtZeile(string Name, string? Programm, string Dauer, GridLength Anteil, GridLength Rest, Brush Farbe, IReadOnlyList<UebersichtFenster> Fenster)
{
    public string Ansage => $"{Name}, {Dauer}";
}

public partial class UebersichtAnsicht : UserControl
{
    private Tagesuebersicht uebersicht = new([]);
    private DateTime tag;

    public UebersichtAnsicht() => InitializeComponent();

    /// <param name="bildschirm">null, wenn es an diesem Tag nur einen gibt.</param>
    public void Zeigen(DateTime neuerTag, string? bildschirm, IReadOnlyList<FrameInfo> frames)
    {
        (tag, uebersicht) = (neuerTag, new(frames));
        TagText.Text = BildFormat.Tag(tag);
        Schirm.Text = bildschirm ?? "";
        Schirm.Visibility = bildschirm is null ? Visibility.Collapsed : Visibility.Visible;
        Summe.Text = Tagesuebersicht.Dauer(uebersicht.Sekunden);
        KopierenKnopf.Content = L("Kopieren", "Copy");
        var laengste = Math.Max(1, uebersicht.Apps.Count > 0 ? uebersicht.Apps[0].Sekunden : 1);
        var dunkel = AppFarben.IstDunkel(TryFindResource("TextFillColorPrimaryBrush") as Brush);
        Liste.ItemsSource = uebersicht.Apps.Select(a =>
        {
            var (fenster, uebrige, rest) = a.Wichtigste();
            List<UebersichtFenster> zeilen = [.. fenster.Select(w => new UebersichtFenster(Tagesuebersicht.FensterName(w.Titel), Tagesuebersicht.Dauer(w.Sekunden)))];
            if (uebrige > 0) zeilen.Add(new(Tagesuebersicht.UebrigeText(uebrige), Tagesuebersicht.Dauer(rest)));
            return new UebersichtZeile(a.Name, a.Programm, Tagesuebersicht.Dauer(a.Sekunden), new(a.Sekunden, GridUnitType.Star),
                new(Math.Max(0, laengste - a.Sekunden), GridUnitType.Star), AppFarben.Pinsel(a.Programm ?? a.Name, dunkel), zeilen);
        }).ToList();
    }

    private void KopierenGeklickt(object s, RoutedEventArgs e)
    {
        BildAktionen.TextKopieren(uebersicht.Text(BildFormat.Tag(tag)));
        KopierenKnopf.Content = L("Kopiert", "Copied");
    }

    private void SichernGeklickt(object s, RoutedEventArgs e)
    {
        var dialog = new SaveFileDialog
        {
            FileName = $"Chronos {tag:yyyy-MM-dd}.csv", DefaultExt = ".csv", AddExtension = true, Filter = L("CSV-Datei", "CSV file") + "|*.csv",
        };
        // Der Dialog schliesst das Popup, die Daten bleiben
        if (dialog.ShowDialog(Application.Current.Windows.OfType<HauptFenster>().FirstOrDefault(f => f.IsVisible)) != true) return;
        // Mit BOM, sonst zeigt Excel Umlaute falsch
        try { File.WriteAllText(dialog.FileName, uebersicht.Csv(), new UTF8Encoding(true)); }
        catch (Exception f) when (f is IOException or UnauthorizedAccessException)
        {
            MessageBox.Show(L("Die Übersicht liess sich nicht sichern: ", "The overview could not be saved: ") + f.Message, "Chronos", MessageBoxButton.OK, MessageBoxImage.Warning);
        }
    }
}
