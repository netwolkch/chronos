// LesezeichenAnsicht.xaml.cs – Lesezeichen der Zeitleiste: Stelle merken, Notiz ändern, wiederfinden
// Kontext: Benutzerkontext. Gespeichert wird im Kern (LesezeichenSpeicher). Ein Lesezeichen hält keine Aufnahme fest, es
// verschwindet mit ihr. Notizen gehen nie an die KI.

using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Chronos.Kern;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public sealed class LesezeichenZeile(Lesezeichen l)
{
    public Lesezeichen Lesezeichen { get; } = l;
    public string? AppName => Lesezeichen.AppName;
    public string? Programm => Lesezeichen.Programm;
    private string Fenster => string.IsNullOrEmpty(Lesezeichen.Titel) ? AppName ?? "–" : Lesezeichen.Titel;
    public string Titel => Lesezeichen.Notiz == "" ? Fenster : Lesezeichen.Notiz;
    public string Unterzeile => BildFormat.Zeitpunkt(Lesezeichen.Zeit) + (Lesezeichen.Notiz == "" ? "" : " · " + Fenster);
    public string Ansage => $"{Titel}, {Unterzeile}";
}

public partial class LesezeichenAnsicht : UserControl
{
    private List<Lesezeichen> alle = [];
    /// <summary>Beim Öffnen festgehalten: Neue Bilder sollen die Stelle nicht unter der Notiz wechseln.</summary>
    private FrameInfo? bild;

    /// <summary>Die Liste hat sich geändert.</summary>
    public event Action? Geaendert;
    public event Action<Lesezeichen>? Gewaehlt;
    public event Action? Fertig;

    public LesezeichenAnsicht() => InitializeComponent();

    private static LesezeichenSpeicher Speicher => new(Daten.Ablage);
    public IReadOnlyList<Lesezeichen> Alle => alle;
    public Lesezeichen? Zu(FrameInfo? f) => f is null ? null : alle.Find(l => l.Gilt(f.Zeit, f.DisplayId));

    public void Laden() => Ausfuehren(s => s.Lesen());

    public void Zeigen(FrameInfo? f)
    {
        bild = f;
        Filter.Clear();
        Laden();
        Notiz.Text = Zu(f)?.Notiz ?? "";
        var tage = Daten.Konfiguration().RetentionTage;
        Regel.Text = L($"Ein Lesezeichen verschwindet mit seiner Aufnahme, spätestens nach {tage} Tagen.", $"A bookmark disappears with its recording, after {tage} days at the latest.");
        // Erst wenn das Popup offen ist, nimmt das Feld den Fokus an
        Dispatcher.BeginInvoke(DispatcherPriority.Input, () => { if (bild is not null) { Notiz.Focus(); Notiz.SelectAll(); } });
    }

    private bool Ausfuehren(Func<LesezeichenSpeicher, List<Lesezeichen>> aktion)
    {
        string? fehler = null;
        try { alle = aktion(Speicher); }
        catch (Exception e) when (e is System.IO.IOException or UnauthorizedAccessException or System.Text.Json.JsonException)
        {
            fehler = L("Lesezeichen nicht lesbar oder nicht speicherbar: ", "Bookmarks could not be read or saved: ") + e.Message;
        }
        Meldung.Text = fehler ?? "";
        Meldung.Visibility = fehler is null ? Visibility.Collapsed : Visibility.Visible;
        Erneuern();
        Geaendert?.Invoke();
        return fehler is null;
    }

    private void Erneuern()
    {
        Bild.Visibility = bild is null ? Visibility.Collapsed : Visibility.Visible;
        if (bild is { } f)
        {
            BildTitel.Text = $"{BildFormat.Zeitpunkt(f.Zeit)} · {f.AppName ?? "–"}";
            var vorhanden = Zu(f) is not null;
            EntfernenKnopf.Visibility = vorhanden ? Visibility.Visible : Visibility.Collapsed;
            SichernKnopf.Content = vorhanden ? L("Notiz sichern", "Save Note") : L("Lesezeichen setzen", "Add Bookmark");
        }
        // Bei wenigen reicht ein Blick
        Filter.Visibility = alle.Count > 5 ? Visibility.Visible : Visibility.Collapsed;
        Leer.Visibility = alle.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        var s = Filter.Text.Trim();
        bool Passt(string? t) => t is not null && Kultur.CompareInfo.IndexOf(t, s, CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace) >= 0;
        Liste.ItemsSource = alle.Where(l => s == "" || Passt(l.Notiz) || Passt(l.Titel) || Passt(l.AppName)).Select(l => new LesezeichenZeile(l)).ToList();
    }

    private void Sichern()
    {
        if (bild is { } f && Ausfuehren(s => s.Setzen(f, Notiz.Text))) Fertig?.Invoke();
    }

    private void NotizTaste(object s, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        e.Handled = true;
        Sichern();
    }

    private void NotizGeaendert(object s, TextChangedEventArgs e) => Platzhalter.Visibility = Notiz.Text == "" ? Visibility.Visible : Visibility.Collapsed;
    private void FilterGeaendert(object s, TextChangedEventArgs e) => Erneuern();
    private void SichernGeklickt(object s, RoutedEventArgs e) => Sichern();

    private void EntfernenGeklickt(object s, RoutedEventArgs e)
    {
        if (Zu(bild) is { } l && Ausfuehren(x => x.Entfernen(l.Id))) Notiz.Clear();
    }

    private void ZeileEntfernen(object s, RoutedEventArgs e)
    {
        if (s is FrameworkElement { DataContext: LesezeichenZeile z }) Ausfuehren(x => x.Entfernen(z.Lesezeichen.Id));
    }

    private void ZeileGeklickt(object s, RoutedEventArgs e)
    {
        if (s is not FrameworkElement { DataContext: LesezeichenZeile z }) return;
        Fertig?.Invoke();
        Gewaehlt?.Invoke(z.Lesezeichen);
    }
}
