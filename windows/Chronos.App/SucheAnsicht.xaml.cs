// SucheAnsicht.xaml.cs – Suche zweispaltig: links Treffer, rechts das grosse Bild mit hervorgehobenen Wörtern
// Kontext: Benutzerkontext. Tastatur: Das Suchfeld hat den Fokus, ↑/↓ wandert durch die Treffer, Enter springt in die Zeitleiste.
// Abfragen laufen im Hintergrund. Jede neue Eingabe bricht die vorherige Suche ab, deren Ergebnis zählt dann nicht mehr.

using System.Diagnostics;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Markup;
using Chronos.Kern;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public partial class SucheAnsicht : UserControl, IAnsicht
{
    private const int Hoechstens = 300;

    private readonly bool bereit;
    private readonly HashSet<string> appFilter = [];
    private readonly ContextMenu appMenue = new() { MaxHeight = 520, Placement = PlacementMode.Bottom };
    private List<AppAnzahl> apps = [];
    private List<SucheZeile> zeilen = [];
    private SucheZeitraum zeitraum = SucheZeitraum.Sieben;
    private Suchanfrage anfrage = Suchanfrage.Lesen("");
    private CancellationTokenSource suche = new(), appsLaden = new();
    private DateTime? verborgenSeit;
    private DateTime appsZu;

    public SucheAnsicht()
    {
        InitializeComponent();
        appMenue.PlacementTarget = AppKnopf;
        appMenue.Closed += (_, _) => appsZu = DateTime.UtcNow;
        Language = XmlLanguage.GetLanguage(Kultur.Name); // Datumsfelder in der Sprache der App
        ChipSieben.IsChecked = true;
        EigenVon.SelectedDate = DateTime.Today.AddDays(-7);
        EigenBis.SelectedDate = DateTime.Today;
        AppTextZeigen();
        bereit = true; // Vorher gemeldete Ereignisse stammen vom Aufbau
    }

    public void Gezeigt()
    {
        // Nach mehr als 5 Minuten geschlossen: frisch beginnen, wie auf dem Mac
        if (verborgenSeit is { } v && DateTime.UtcNow - v > TimeSpan.FromMinutes(5))
        {
            appFilter.Clear();
            AppTextZeigen();
            Feld.Clear();
            Suchen(0);
        }
        // Noch leer: prüfen, ob es inzwischen Aufnahmen gibt
        else if (zeilen.Count == 0) Suchen(0);
        verborgenSeit = null;
        AppsLaden();
        FeldFokus();
    }

    public void Verborgen()
    {
        // Nur wenn das Fenster zugeht, nicht beim Wechsel in die Zeitleiste
        if (HauptFenster.Von(this) is { IsVisible: false }) verborgenSeit = DateTime.UtcNow;
        appMenue.IsOpen = false;
    }

    private void FeldFokus()
    {
        // Direkt nach dem Einsetzen ist das Feld noch nicht bereit
        Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Input, () => { if (Feld.Focus()) Feld.SelectAll(); });
    }

    // Suchen

    private (double Von, double Bis) Bereich
    {
        get
        {
            var (von, bis) = (EigenVon.SelectedDate ?? DateTime.Today, EigenBis.SelectedDate ?? DateTime.Today);
            return zeitraum.Bereich(von <= bis ? von : bis, von <= bis ? bis : von);
        }
    }

    private async void Suchen(int warten = 200)
    {
        suche.Cancel();
        var ct = (suche = new()).Token;
        var a = anfrage = Suchanfrage.Lesen(Feld.Text);
        var (von, bis) = Bereich;
        string[] filter = [.. appFilter];
        var nichts = a.IstLeer && filter.Length == 0;
        BalkenZeigen(!nichts);
        if (nichts) Setzen([]);
        try
        {
            if (!nichts) await Task.Delay(warten, ct);
            var (vorhanden, treffer) = await Task.Run(() => Daten.Leser is { } l
                ? (l.LetzterFrame() is not null, nichts ? [] : l.Suchen(a, von, bis, filter, Hoechstens)) : (false, []), ct);
            if (ct.IsCancellationRequested) return;
            BalkenZeigen(false);
            if (!vorhanden)
            {
                Setzen([]);
                LeerZeigen(L("Noch keine Aufnahmen", "No recordings yet"),
                    L("Sobald die Aufnahme läuft, findest du hier jeden Text, der auf dem Bildschirm stand.", "Once recording is on, you can find any text here that was on your screen."));
            }
            else if (!nichts) Setzen(treffer);
        }
        catch (OperationCanceledException) { }
        catch (Exception e)
        {
            Debug.WriteLine(e);
            if (ct.IsCancellationRequested) return;
            BalkenZeigen(false);
            Setzen([]);
            LeerZeigen(L("Suche fehlgeschlagen", "Search failed"), e.Message);
        }
    }

    private void Setzen(List<Treffer> treffer)
    {
        var gewaehlt = Vorschau.Id;
        var gruppen = TrefferGruppe.Bilden(treffer);
        zeilen = [.. gruppen.Select(g => new SucheZeile(g))];
        if (zeilen.Count == 0) Liste.ItemsSource = null;
        else
        {
            var sicht = new ListCollectionView(zeilen);
            sicht.GroupDescriptions.Add(new PropertyGroupDescription(nameof(SucheZeile.Tag)));
            Liste.ItemsSource = sicht;
        }
        var nichtsGesucht = anfrage.IstLeer && appFilter.Count == 0;
        Liste.Visibility = zeilen.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        Hilfe.Visibility = nichtsGesucht ? Visibility.Visible : Visibility.Collapsed;
        Leer.Visibility = Visibility.Collapsed;
        Anzahl.Visibility = nichtsGesucht ? Visibility.Collapsed : Visibility.Visible;
        Anzahl.Text = AnzahlText(treffer.Count, gruppen.Count);
        if (zeilen.Count == 0)
        {
            Vorschau.Leeren();
            if (!nichtsGesucht) LeerZeigen(L("Keine Treffer", "No Results"),
                L("Anderer Zeitraum? Gross- und Kleinschreibung und Akzente spielen keine Rolle.", "Try another period? Upper and lower case and accents don't matter."),
                ki: FragenAnsicht.Bereit && !anfrage.IstLeer);
            return;
        }
        // Löst AuswahlGeaendert aus, die Wörter im Bild wechseln damit auch bei gleichem Treffer
        Liste.SelectedItem = zeilen.Find(z => z.Id == gewaehlt) ?? zeilen[0];
        Liste.ScrollIntoView(Liste.SelectedItem);
    }

    private void LeerZeigen(string titel, string text, bool ki = false)
    {
        KiKnopf.Visibility = ki ? Visibility.Visible : Visibility.Collapsed;
        Hilfe.Visibility = Liste.Visibility = Anzahl.Visibility = Visibility.Collapsed;
        Leer.Visibility = Visibility.Visible;
        (LeerTitel.Text, LeerText.Text) = (titel, text);
    }

    private static string AnzahlText(int treffer, int gruppen)
    {
        if (treffer == 1) return L("1 Treffer", "1 result");
        var n = treffer >= Hoechstens ? $"{Hoechstens}+" : Zahl(treffer);
        var fenster = gruppen == treffer ? "" : $" in {gruppen} " + (gruppen == 1 ? L("Fenster", "window") : L("Fenstern", "windows"));
        return L($"{n} Treffer", $"{n} results") + fenster;
    }

    private void BalkenZeigen(bool an)
    {
        Balken.Visibility = an ? Visibility.Visible : Visibility.Hidden;
        Balken.IsIndeterminate = an;
    }

    // Eingaben

    private void TextGeaendert(object s, TextChangedEventArgs e)
    {
        if (!bereit) return;
        var leer = Feld.Text.Length == 0;
        Platzhalter.Visibility = leer ? Visibility.Visible : Visibility.Collapsed;
        LeerenKnopf.Visibility = leer ? Visibility.Collapsed : Visibility.Visible;
        Suchen();
    }

    private void KiGeklickt(object s, RoutedEventArgs e) => HauptFenster.Von(this)?.KiVorbereiten(Feld.Text);

    public void NachLoeschen() { Vorschau.Leeren(); Suchen(0); AppsLaden(); }

    private void LeerenGeklickt(object s, RoutedEventArgs e) { Feld.Clear(); Feld.Focus(); }

    private void ZeitraumGewaehlt(object s, RoutedEventArgs e)
    {
        if (!bereit) return;
        zeitraum = ReferenceEquals(s, ChipHeute) ? SucheZeitraum.Heute : ReferenceEquals(s, ChipGestern) ? SucheZeitraum.Gestern
            : ReferenceEquals(s, ChipSieben) ? SucheZeitraum.Sieben : ReferenceEquals(s, ChipDreissig) ? SucheZeitraum.Dreissig
            : ReferenceEquals(s, ChipEigen) ? SucheZeitraum.Eigen : SucheZeitraum.Alles;
        Eigen.Visibility = zeitraum == SucheZeitraum.Eigen ? Visibility.Visible : Visibility.Collapsed;
        Suchen(0);
        AppsLaden();
    }

    private void EigenGeaendert(object? s, SelectionChangedEventArgs e)
    {
        if (!bereit || zeitraum != SucheZeitraum.Eigen) return;
        Suchen();
        AppsLaden();
    }

    private void FeldTaste(object s, KeyEventArgs e)
    {
        switch (e.Key)
        {
            case Key.Down: Verschieben(1); break;
            case Key.Up: Verschieben(-1); break;
            case Key.PageDown: Verschieben(5); break;
            case Key.PageUp: Verschieben(-5); break;
            case Key.Enter: Vorschau.ZurZeitleiste(); break;
            case Key.Escape when Feld.Text.Length > 0: Feld.Clear(); break;
            default: return;
        }
        e.Handled = true;
    }

    protected override void OnPreviewKeyDown(KeyEventArgs e)
    {
        base.OnPreviewKeyDown(e);
        if (e.Key != Key.F || Keyboard.Modifiers != ModifierKeys.Control) return;
        FeldFokus();
        e.Handled = true;
    }

    // Trefferliste

    private void Verschieben(int schritt)
    {
        if (zeilen.Count == 0) return;
        Liste.SelectedIndex = Math.Clamp(Liste.SelectedIndex + schritt, 0, zeilen.Count - 1);
        Liste.ScrollIntoView(Liste.SelectedItem);
    }

    private void AuswahlGeaendert(object s, SelectionChangedEventArgs e)
    {
        if (Liste.SelectedItem is not SucheZeile z) return;
        var i = Liste.SelectedIndex;
        long[] nachbarn = [.. new[] { i + 1, i - 1, i + 2 }.Where(n => n >= 0 && n < zeilen.Count).Select(n => zeilen[n].Id)];
        Vorschau.Zeigen(z.Id, [.. anfrage.Hervorheben], () => nachbarn);
    }

    private void ListeTaste(object s, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        Vorschau.ZurZeitleiste();
        e.Handled = true;
    }

    private void TrefferDoppelt(object s, MouseButtonEventArgs e)
    {
        if (e.ChangedButton == MouseButton.Left) Vorschau.ZurZeitleiste();
    }

    // App-Filter

    private async void AppsLaden()
    {
        appsLaden.Cancel();
        var ct = (appsLaden = new()).Token;
        var (von, bis) = Bereich;
        try
        {
            var neu = await Task.Run(() => Daten.Leser?.Apps(von, bis) ?? [], ct);
            if (ct.IsCancellationRequested) return;
            apps = neu;
            AppTextZeigen();
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { Debug.WriteLine(e); } // Der Filter bleibt, wie er war
    }

    private void AppTextZeigen()
    {
        AppText.Text = appFilter.Count switch
        {
            0 => L("Alle Apps", "All apps"),
            1 => apps.Find(a => appFilter.Contains(a.Id))?.Name ?? "1 App",
            var n => $"{n} Apps",
        };
        AppKnopf.IsChecked = appFilter.Count > 0;
        AutomationProperties.SetName(AppKnopf, L("App-Filter: ", "App filter: ") + AppText.Text);
    }

    private void AppsGeklickt(object s, RoutedEventArgs e)
    {
        AppKnopf.IsChecked = appFilter.Count > 0; // zeigt den Filter an, nicht den Klick
        // Ein Klick auf den Knopf schliesst das offene Menü und soll es nicht gleich wieder öffnen
        if (DateTime.UtcNow - appsZu < TimeSpan.FromMilliseconds(250)) return;
        appMenue.Items.Clear();
        if (apps.Count == 0) appMenue.Items.Add(new MenuItem { Header = L("Keine Apps im Zeitraum", "No apps in this period"), IsEnabled = false });
        foreach (var a in apps) appMenue.Items.Add(AppEintrag(a));
        appMenue.Items.Add(new Separator());
        var alle = new MenuItem { Header = L("Alle Apps", "All apps"), IsEnabled = appFilter.Count > 0 };
        alle.Click += (_, _) => { appFilter.Clear(); AppTextZeigen(); Suchen(0); };
        appMenue.Items.Add(alle);
        appMenue.IsOpen = true;
    }

    private MenuItem AppEintrag(AppAnzahl a)
    {
        var kopf = new StackPanel { Orientation = Orientation.Horizontal };
        kopf.Children.Add(new AppSymbol { AppName = a.Name, Programm = a.Programm, Width = 18, Height = 18, Margin = new(0, 0, 8, 0) });
        kopf.Children.Add(new TextBlock { Text = $"{a.Name}  ·  {Zahl(a.Anzahl)}", VerticalAlignment = VerticalAlignment.Center });
        var eintrag = new MenuItem { Header = kopf, IsCheckable = true, StaysOpenOnClick = true, IsChecked = appFilter.Contains(a.Id) };
        AutomationProperties.SetName(eintrag, a.Name);
        eintrag.Click += (_, _) =>
        {
            if (eintrag.IsChecked) appFilter.Add(a.Id); else appFilter.Remove(a.Id);
            ((MenuItem)appMenue.Items[^1]!).IsEnabled = appFilter.Count > 0;
            AppTextZeigen();
            Suchen();
        };
        return eintrag;
    }
}
