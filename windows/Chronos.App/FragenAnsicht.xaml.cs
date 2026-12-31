// FragenAnsicht.xaml.cs – Gespräch mit der KI: links Fragen, Antworten und Belege, rechts der gewählte Beleg gross
// Kontext: Benutzerkontext. Ablauf und Schutz liegen im Kern (KiGespraech, KiWerkzeuge). Das Gespräch wird nicht
// gespeichert: Es verschwindet mit „Neue Frage“, nach 5 Minuten geschlossenem Fenster und beim Beenden.
// Tastatur: Enter sendet, Shift+Enter neue Zeile. Leeres Feld: Pfeile wandern durch die Belege, Enter springt in die
// Zeitleiste. Ctrl+N neue Frage, Esc bricht ab.

using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Chronos.Kern;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public partial class FragenAnsicht : UserControl, IAnsicht
{
    /// <summary>Womit das Gespräch begonnen hat. Ändert sich etwas davon, fängt die nächste Frage neu an.</summary>
    private sealed record Grundlage(string? Basis, int Schluessel, string Modell, KiSchnittstelle Schnittstelle, KiSperre Sperre, double Von, double? Bis);

    private readonly List<FragenBlock> bloecke = [];
    /// <summary>Holt rund 15-mal pro Sekunde, was eingetroffen ist.</summary>
    private readonly DispatcherTimer takt = new() { Interval = TimeSpan.FromMilliseconds(65) };
    private readonly DispatcherTimer vergessen = new() { Interval = TimeSpan.FromMinutes(5) };
    private KiGespraech? gespraech;
    private Grundlage? grundlage;
    private Task aufgabe = Task.CompletedTask;
    private CancellationTokenSource abbruch = new();
    private Window? fenster;
    private long? auswahl;

    /// <summary>KI eingerichtet und eingeschaltet, man kann Fragen stellen.</summary>
    public static bool Bereit => KiModell.K.Bereit;

    public FragenAnsicht()
    {
        InitializeComponent();
        foreach (var z in Enum.GetValues<FragenZeitraum>()) ZeitraumWahl.Items.Add(z.Titel());
        ZeitraumWahl.SelectedIndex = 0;
        EigenVon.SelectedDate = DateTime.Today.AddDays(-7);
        EigenBis.SelectedDate = DateTime.Today;
        ZeitraumWahl.SelectionChanged += (_, _) => EigenerZeitraum.Visibility = Zeitraum == FragenZeitraum.Eigen ? Visibility.Visible : Visibility.Collapsed;
        foreach (var b in new[]
                 {
                     L("Woran habe ich gestern gearbeitet?", "What did I work on yesterday?"),
                     L("Wo habe ich zuletzt etwas über Drucker gelesen?", "Where did I last read about printers?"),
                     L("Welche Tickets hatte ich diese Woche offen?", "Which tickets did I have open this week?"),
                 })
        {
            var k = new Button { Content = b, HorizontalAlignment = HorizontalAlignment.Center, Margin = new(0, 0, 0, 6) };
            k.Click += (_, _) => { Eingabe.Text = b; Eingabe.CaretIndex = b.Length; Eingabe.Focus(); };
            Beispiele.Children.Add(k);
        }
        takt.Tick += (_, _) =>
        {
            if (Letzter is { Eintrag: { Zustand: FragenZustand.Laeuft } e } b && e.Uebernehmen(gespraech?.Werkzeuge)) b.Erneuern(letzter: true);
        };
        vergessen.Tick += (_, _) => NeueFrage();
        VorschauLeeren();
    }

    private FragenBlock? Letzter => bloecke.LastOrDefault();
    private bool Laeuft => Letzter?.Eintrag.Zustand == FragenZustand.Laeuft;
    private FragenZeitraum Zeitraum => (FragenZeitraum)Math.Max(0, ZeitraumWahl.SelectedIndex);

    public void Gezeigt()
    {
        FensterBeobachten();
        var dienst = KiModell.K.DienstName;
        Platzhalter.Text = L($"Frage an {dienst} …", $"Ask {dienst} …");
        AutomationProperties.SetName(Eingabe, Platzhalter.Text);
        LeerHinweis.Text = L($"Antwortet in ganzen Sätzen. Textauszüge gehen an {dienst}, nie Bilder. Was hinausging, steht unter jeder Antwort.",
                             $"Answers in full sentences. Text excerpts go to {dienst}, never images. Each answer lists what was sent.");
        // Erst wenn das Fenster aufgebaut ist, nimmt das Feld den Fokus an
        Dispatcher.BeginInvoke(DispatcherPriority.Input, () => Eingabe.Focus());
    }

    /// <summary>Setzt den Text ins Feld, ohne ihn zu senden.</summary>
    public void Vorbereiten(string text)
    {
        Eingabe.Text = text;
        Eingabe.CaretIndex = text.Length;
    }

    /// <summary>Eine laufende Frage darf im Hintergrund fertig werden.</summary>
    public void Verborgen() { }

    private void FensterBeobachten()
    {
        if (fenster is not null || Window.GetWindow(this) is not { } w) return;
        fenster = w;
        w.IsVisibleChanged += (_, _) => { if (w.IsVisible) vergessen.Stop(); else vergessen.Start(); };
        w.Closed += (_, _) => { vergessen.Stop(); NeueFrage(); };
    }

    // Fragen

    private void Senden()
    {
        var f = Eingabe.Text.Trim();
        if (f == "" || Laeuft) return;
        Eingabe.Clear();
        Stellen(f);
    }

    private void Stellen(string frage)
    {
        if (Laeuft) return;
        var block = new FragenBlock(new(frage));
        block.Gewaehlt += (b, zeitleiste) => { Waehlen(b); if (zeitleiste) Vorschau.ZurZeitleiste(); };
        block.Weiter += () => Stellen(block.Eintrag.Zustand == FragenZustand.Fehler ? frage : L("Such weiter.", "Keep searching."));
        if (Letzter is { } l) { l.MinHeight = 0; l.Erneuern(letzter: false); }
        bloecke.Add(block);
        Verlauf.Children.Add(block);
        abbruch = new();
        aufgabe = Ablauf(block, Zeitraum.Bereich(EigenVon.SelectedDate ?? DateTime.Today, EigenBis.SelectedDate ?? DateTime.Today), aufgabe, abbruch.Token);
        Anpassen();
        NachOben(block);
    }

    /// <summary>Die nächste Frage wartet darauf.</summary>
    private async Task Ablauf(FragenBlock block, (double Von, double? Bis) bereich, Task vorherige, CancellationToken ct)
    {
        var e = block.Eintrag;
        // Eine abgebrochene Frage räumt zuerst auf: Beide arbeiten am selben Verlauf
        await Task.WhenAny(vorherige);
        KiGespraech? g = null;
        try
        {
            ct.ThrowIfCancellationRequested();
            g = await Vorbereiten(block, bereich, ct);
            var hinweis = KiGespraech.Hinweis(Zeit.Jetzt, bereich.Von > 0 ? bereich.Von : null, bereich.Bis);
            var r = await Task.Run(() => g.Fragen(e.Frage, hinweis, e.Melden, ct), ct);
            if (e.Zustand == FragenZustand.Laeuft)
            {
                e.Uebernehmen(g.Werkzeuge, r.Text);
                (e.Grenze, e.Abgeschnitten, e.Zustand) = (r.Grenze, r.Abgeschnitten, FragenZustand.Fertig);
            }
            else e.Uebernehmen(g.Werkzeuge);
        }
        catch (Exception x)
        {
            e.Uebernehmen(g?.Werkzeuge);
            if (e.Zustand == FragenZustand.Laeuft)
                (e.Zustand, e.Fehler) = x is OperationCanceledException ? (FragenZustand.Abgebrochen, "") : (FragenZustand.Fehler, x.Message);
        }
        if (!bloecke.Contains(block)) return;
        block.Erneuern(letzter: block == Letzter);
        Anpassen();
        if (block == Letzter && e is { Zustand: FragenZustand.Fertig, Belege: [var erster, ..] }) Waehlen(erster);
    }

    /// <summary>Das laufende Gespräch oder ein neues, wenn sich die Grundlage geändert hat.</summary>
    private async Task<KiGespraech> Vorbereiten(FragenBlock block, (double Von, double? Bis) b, CancellationToken ct)
    {
        var ki = KiModell.K;
        if (!ki.Bereit) throw new KiFehler(KiFehlerArt.NichtErlaubt);
        var ablage = Daten.Ablage;
        var g = new Grundlage(ki.Adresse?.Basis, KiModell.SchluesselStand, ki.Modell, ki.Schnittstelle, KiSperre.Laden(ki, ablage), b.Von, b.Bis);
        var bis = b.Bis ?? Zeit.Jetzt + 3600;
        if (gespraech is { } alt && g == grundlage)
        {
            alt.Werkzeuge.Eingrenzen(b.Von, bis, g.Sperre);
            return alt;
        }
        if (!File.Exists(ablage.Datenbank)) throw new KiFehler(KiFehlerArt.Lokal, L("Es gibt noch keine Aufnahmen.", "There are no recordings yet."));
        var tuer = await KiModell.Tuer();
        var w = await Task.Run(() => new KiWerkzeuge(ablage));
        if (ct.IsCancellationRequested) { w.Dispose(); ct.ThrowIfCancellationRequested(); }
        w.Eingrenzen(b.Von, bis, g.Sperre);
        if (gespraech is not null)
        {
            block.Eintrag.NeuerAnfang = true;
            gespraech.Werkzeuge.Dispose();
        }
        (gespraech, grundlage) = (new(tuer, w), g);
        return gespraech;
    }

    private void Stoppen()
    {
        if (!Laeuft || Letzter is not { } b) return;
        b.Eintrag.Uebernehmen(gespraech?.Werkzeuge);
        b.Eintrag.Zustand = FragenZustand.Abgebrochen;
        abbruch.Cancel();
        b.Erneuern(letzter: true);
        Anpassen();
    }

    private void NeueFrage()
    {
        vergessen.Stop();
        abbruch.Cancel();
        if (gespraech is { } alt) Schliessen(alt, aufgabe);
        (gespraech, grundlage) = (null, null);
        bloecke.Clear();
        Verlauf.Children.Clear();
        Eingabe.Clear();
        ZeitraumWahl.SelectedIndex = 0;
        auswahl = null;
        VorschauLeeren();
        Anpassen();
    }

    /// <summary>Schliesst die Datenbank, sobald die abgebrochene Frage sie nicht mehr braucht.</summary>
    private static async void Schliessen(KiGespraech g, Task bis)
    {
        await Task.WhenAny(bis);
        g.Werkzeuge.Dispose();
    }

    // Anzeige

    private void Anpassen()
    {
        var laeuft = Laeuft;
        if (laeuft) takt.Start(); else takt.Stop();
        Leer.Visibility = bloecke.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        Rolle.Visibility = NeuKnopf.Visibility = bloecke.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
        ZeitraumWahl.IsEnabled = EigenerZeitraum.IsEnabled = !laeuft;
        StoppKnopf.Visibility = laeuft ? Visibility.Visible : Visibility.Collapsed;
        SendenKnopf.Visibility = laeuft ? Visibility.Collapsed : Visibility.Visible;
        SendenKnopf.IsEnabled = !string.IsNullOrWhiteSpace(Eingabe.Text);
    }

    /// <summary>Holt die neue Frage nach oben, danach nicht mehr scrollen: Man liest von oben mit.</summary>
    private void NachOben(FragenBlock b)
    {
        UpdateLayout();
        b.MinHeight = Math.Max(0, Rolle.ViewportHeight - 12);
        UpdateLayout();
        Rolle.ScrollToVerticalOffset(b.TranslatePoint(new(0, 0), Verlauf).Y);
    }

    private void VorschauLeeren() => Vorschau.Leeren(L("Belege zu den Antworten erscheinen hier", "Sources for the answers appear here"));

    // Belege

    private List<KiBeleg> AlleBelege => [.. bloecke.Where(b => b.Eintrag.Zustand != FragenZustand.Laeuft).SelectMany(b => b.Eintrag.Belege)];

    private void Waehlen(KiBeleg b)
    {
        auswahl = b.Id;
        foreach (var x in bloecke) x.Markieren(b.Id);
        Vorschau.Zeigen(b.Id, b.Begriffe, () => AlleBelege.Select(x => x.Id).Where(i => i != b.Id).Distinct().Take(6));
    }

    private void Verschieben(int schritt)
    {
        var alle = AlleBelege;
        if (alle.Count == 0) return;
        var i = alle.FindIndex(b => b.Id == auswahl);
        Waehlen(i < 0 ? alle[^1] : alle[Math.Clamp(i + schritt, 0, alle.Count - 1)]);
    }

    // Eingaben

    private void EingabeTaste(object s, KeyEventArgs e)
    {
        var leer = Eingabe.Text == "";
        switch (e.Key)
        {
            case Key.Enter when Keyboard.Modifiers == ModifierKeys.None:
                if (leer) Vorschau.ZurZeitleiste(); else Senden();
                break;
            // Pfeile gehören dem Text, sobald etwas im Feld steht
            case Key.Up when leer: Verschieben(-1); break;
            case Key.Down when leer: Verschieben(1); break;
            default: return;
        }
        e.Handled = true;
    }

    /// <summary>Kommt auch schon während des Aufbaus.</summary>
    private void EingabeGeaendert(object s, TextChangedEventArgs e)
    {
        if (!IsInitialized) return;
        Platzhalter.Visibility = Eingabe.Text == "" ? Visibility.Visible : Visibility.Collapsed;
        SendenKnopf.IsEnabled = !string.IsNullOrWhiteSpace(Eingabe.Text);
    }

    protected override void OnPreviewKeyDown(KeyEventArgs e)
    {
        base.OnPreviewKeyDown(e);
        if (e.Handled) return;
        if (e.Key == Key.N && Keyboard.Modifiers == ModifierKeys.Control) { NeueFrage(); Eingabe.Focus(); e.Handled = true; }
        else if (e.Key == Key.Escape && Laeuft) { Stoppen(); e.Handled = true; }
    }

    private void SendenGeklickt(object s, RoutedEventArgs e) { Senden(); Eingabe.Focus(); }
    private void StoppGeklickt(object s, RoutedEventArgs e) { Stoppen(); Eingabe.Focus(); }
    private void NeuGeklickt(object s, RoutedEventArgs e) { NeueFrage(); Eingabe.Focus(); }
}
