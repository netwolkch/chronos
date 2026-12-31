// ZeitleisteAnsicht.xaml.cs – ein Bild gross, darunter der Tag als Leiste, eingefärbt nach App
// Kontext: Benutzerkontext. ←/→ vorheriges/nächstes Bild, mit Shift 10 Bilder, mit Ctrl App-Wechsel, Home/End, Leertaste blendet
// die Leiste aus, Ctrl+D setzt ein Lesezeichen. Lücken (Pause, Sperre, Gerät aus) bleiben leer. Abfragen laufen im Hintergrund, überholte zählen nicht.

using System.Diagnostics;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Threading;
using Chronos.Kern;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public partial class ZeitleisteAnsicht : UserControl, IAnsicht
{
    private readonly DispatcherTimer takt = new() { Interval = TimeSpan.FromSeconds(3) };
    private CancellationTokenSource abbruch = new();
    /// <summary>Das Öffnen des Tags läuft noch.</summary>
    private bool laedt, nachladen;
    /// <summary>Auswahl in Kalender oder Bildschirmliste kommt vom Programm, nicht vom Benutzer.</summary>
    private bool fuellt = true;

    private DateTime tag = DateTime.Today;
    private List<DateTime> tage = [];
    private string? displayId;
    private List<FrameInfo> frames = [];
    private List<AppAbschnitt> abschnitte = [];
    private int index = -1;
    private ZeitSicht sicht;
    private IReadOnlyList<string> woerter = [];
    private DateTime? verborgenSeit;
    private DateTime kalenderZu, popupZu;

    /// <summary>Wohin nach dem Laden: zu einem Bild, einer Zeit oder zum neuesten lesbaren Bild.</summary>
    private readonly record struct Ziel(long? FrameId = null, double? Zeit = null);

    public ZeitleisteAnsicht()
    {
        InitializeComponent();
        Language = XmlLanguage.GetLanguage(Kultur.Name); // Kalender in der Sprache der App
        Knoepfe.Ziel = Bildansicht;
        Bildansicht.Leeren("");
        CommandBindings.AddRange(Bildansicht.CommandBindings); // Ctrl+C und Ctrl+A gelten auch, wenn die Leiste den Fokus hat
        Bildansicht.Geaendert += KopfZeigen;
        Strahl.Gewaehlt += t => Waehlen(Zeitstrahl.Naechster(frames, t));
        Strahl.Ueberfahren += MausZeigen;
        Strahl.Gezoomt += (faktor, mitte) => SichtSetzen(sicht.Zoomen(faktor, mitte, TagVon, TagBis));
        Strahl.Verschoben += sekunden => SichtSetzen(sicht.Verschieben(sekunden, TagVon, TagBis));
        Strahl.StelleWaehlen = Waehlen;
        takt.Tick += (_, _) => Nachladen();
        LesezeichenInhalt.Geaendert += LesezeichenZeigen;
        LesezeichenInhalt.Fertig += () => LesezeichenPopup.IsOpen = false;
        LesezeichenInhalt.Gewaehlt += ZuLesezeichen;
        fuellt = false;
        TagZeigen();
        KopfZeigen();
    }

    private double TagVon => Zeit.VonLokal(tag);
    private double TagBis => Zeit.VonLokal(tag.AddDays(1));
    private FrameInfo? Aktuell => index >= 0 && index < frames.Count ? frames[index] : null;

    public void Gezeigt()
    {
        var veraltet = verborgenSeit is { } v && DateTime.UtcNow - v > TimeSpan.FromMinutes(5);
        verborgenSeit = null;
        LesezeichenInhalt.Laden();
        if (veraltet || (frames.Count == 0 && !laedt)) ZuJetzt(); else Nachladen();
        takt.Start();
        Dispatcher.BeginInvoke(DispatcherPriority.Input, () => Strahl.Focus());
    }

    public void Verborgen()
    {
        takt.Stop();
        MausZeigen(null);
        KalenderPopup.IsOpen = UebersichtPopup.IsOpen = LesezeichenPopup.IsOpen = false;
        // Nur wenn das Fenster zugeht: Dann beginnt die Zeitleiste nach 5 Minuten wieder bei jetzt, wie auf dem Mac
        if (HauptFenster.Von(this) is { IsVisible: false }) verborgenSeit = DateTime.UtcNow;
    }

    /// <summary>Öffnet Tag, Bildschirm und Bild. Die Wörter bleiben hervorgehoben, bis man den Tag wechselt oder Esc drückt.</summary>
    public async void Springen(long frameId, IReadOnlyList<string> hervorheben)
    {
        abbruch.Cancel(); // ein laufendes Laden überholen, bevor es das Bild wechselt
        var ct = (abbruch = new()).Token;
        laedt = true;
        FrameInfo? info = null;
        try { info = (await Task.Run(() => Daten.Leser?.Detail(frameId), ct))?.Info; }
        catch (Exception e) { Debug.WriteLine(e); }
        if (ct.IsCancellationRequested) return;
        if (info is null)
        {
            laedt = false;
            Strahl.Aktuell = null;
            index = -1;
            LeerZeigen(null);
            Bildansicht.Leeren(L("Bild nicht mehr vorhanden", "Image no longer exists"));
            return;
        }
        woerter = hervorheben;
        displayId = info.DisplayId;
        Laden(Zeit.Lokal(info.Zeit).Date, new(frameId, info.Zeit));
    }

    // Laden

    private void ZuJetzt() => TagOeffnen(DateTime.Today);

    private void TagOeffnen(DateTime d)
    {
        woerter = [];
        Laden(d, default);
    }

    private async void Laden(DateTime neuerTag, Ziel ziel)
    {
        abbruch.Cancel();
        var ct = (abbruch = new()).Token;
        laedt = true;
        tag = neuerTag.Date;
        TagZeigen();
        var (von, bis, gewuenscht) = (TagVon, TagBis, displayId);
        try
        {
            var (vorhanden, neueTage, bildschirme, wahl, neu) = await Task.Run(() =>
            {
                if (Daten.Leser is not { } l) return (false, [], [], null, []);
                var bs = l.Bildschirme(von, bis);
                var b = bs.Find(b => b.DisplayId == gewuenscht) ?? bs.FirstOrDefault();
                return (true, l.Tage(), bs, b, b is null ? [] : l.Frames(von, bis, b.DisplayId));
            }, ct);
            if (ct.IsCancellationRequested) return;

            tage = [.. neueTage.Select(t => DateTime.ParseExact(t, "yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture)).Order()];
            // Die Wahl des Benutzers bleibt gemerkt, auch wenn der Bildschirm an diesem Tag fehlt
            displayId ??= wahl?.DisplayId;
            fuellt = true;
            BildschirmWahl.ItemsSource = bildschirme;
            BildschirmWahl.SelectedItem = wahl;
            BildschirmWahl.Visibility = bildschirme.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
            fuellt = false;
            TagZeigen();

            (frames, abschnitte, index) = (neu, Zeitstrahl.Abschnitte(neu), -1);
            if (frames.Count == 0)
            {
                laedt = false;
                sicht = new(von, bis);
                LeisteErneuern();
                Bildansicht.Leeren("");
                LeerZeigen(vorhanden && tage.Count > 0);
                return;
            }
            LeerZeigen(null);
            LesezeichenZeigen(); // gelten für den gewählten Bildschirm
            sicht = ZeitSicht.Passend(frames[0].Zeit, frames[^1].Zeit, von, bis);
            LeisteErneuern();
            if (ziel.Zeit is { } zeit)
            {
                var i = frames.FindIndex(f => f.Id == ziel.FrameId);
                Waehlen(i >= 0 ? i : Zeitstrahl.Naechster(frames, zeit));
            }
            else await ZumEnde(ct);
            if (!ct.IsCancellationRequested) laedt = false;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception e)
        {
            Debug.WriteLine(e);
            if (ct.IsCancellationRequested) return;
            laedt = fuellt = false;
            (frames, abschnitte, index) = ([], [], -1);
            LeisteErneuern();
            LeerZeigen(null);
            Bildansicht.Leeren(L("Die Aufnahmen liessen sich nicht lesen: ", "The recordings could not be read: ") + e.Message);
        }
    }

    /// <summary>Zum neuesten Bild, das schon lesbar ist. Wählt der Benutzer unterdessen selbst, gilt seine Wahl.</summary>
    private async Task ZumEnde(CancellationToken ct)
    {
        var (liste, vorher) = (frames, index);
        var i = await Zeitstrahl.LetzterLesbarer(liste, Zeit.Jetzt, async f =>
        {
            if (ct.IsCancellationRequested) return true; // beendet die Suche, das Ergebnis zählt nicht mehr
            try { await BildDekoder.Laden(f, Vorrang.Gross, ct); return true; }
            catch (Exception e) { Debug.WriteLine(e); return false; }
        });
        if (!ct.IsCancellationRequested && ReferenceEquals(liste, frames) && index == vorher && i is { } n) Waehlen(n);
    }

    /// <summary>Holt neue Bilder von heute dazu, ohne die gewählte Stelle zu verlassen.</summary>
    private async void Nachladen()
    {
        if (laedt || nachladen) return;
        if (tag != DateTime.Today)
        {
            TagZeigen(); // nach Mitternacht heisst der Tag „Gestern“
            return;
        }
        nachladen = true;
        var (ct, von, bis) = (abbruch.Token, TagVon, TagBis);
        try
        {
            if (frames.Count == 0)
            {
                if (await Task.Run(() => Daten.Leser?.Bildschirme(von, bis).Count > 0, ct) && !ct.IsCancellationRequested && !laedt) ZuJetzt();
                return;
            }
            var letzter = frames[^1];
            var neu = await Task.Run(() => Daten.Leser?.Frames(letzter.Zeit, bis, letzter.DisplayId).FindAll(f => f.Zeit > letzter.Zeit) ?? [], ct);
            if (ct.IsCancellationRequested || laedt || neu.Count == 0) return;
            var endeSichtbar = letzter.Zeit <= sicht.Bis;
            frames.AddRange(neu);
            abschnitte = Zeitstrahl.Abschnitte(frames);
            // War das Ende zu sehen, bleibt es das, mit gleichem Zoom
            if (endeSichtbar && neu[^1].Zeit > sicht.Bis) sicht = sicht.Verschieben(neu[^1].Zeit - sicht.Bis + sicht.Breite * 0.05, von, bis);
            LeisteErneuern();
            KopfZeigen();
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { Debug.WriteLine(e); } // Datenbank kurz belegt: nächster Takt
        finally { nachladen = false; }
    }

    // Wählen

    private void Waehlen(int i)
    {
        // Beim Ziehen meldet die Maus oft dieselbe Stelle, das soll das Laden nicht neu beginnen
        if (i < 0 || i >= frames.Count || i == index) return;
        index = i;
        var f = frames[i];
        sicht = sicht.Zeigen(f.Zeit, TagVon, TagBis);
        LeisteErneuern();
        KopfZeigen();
        long[] nachbarn = [.. new[] { i + 1, i + 2, i - 1 }.Where(n => n >= 0 && n < frames.Count).Select(n => frames[n].Id)];
        Bildansicht.Zeigen(f.Id, woerter, () => nachbarn);
    }

    private void Schritt(int n) { if (index >= 0) Waehlen(Math.Clamp(index + n, 0, frames.Count - 1)); }

    private void AppWechsel(int richtung)
    {
        if (Aktuell is { } f && Zeitstrahl.Wechsel(abschnitte, f.Zeit, richtung) is { } t) Waehlen(Zeitstrahl.Naechster(frames, t));
    }

    // Anzeige

    private void SichtSetzen(ZeitSicht neu) { if (frames.Count > 0) { sicht = neu; LeisteErneuern(); } }

    private void Zoomen(double faktor) =>
        SichtSetzen(sicht.Zoomen(faktor, Aktuell is { } f && f.Zeit >= sicht.Von && f.Zeit <= sicht.Bis ? f.Zeit : (sicht.Von + sicht.Bis) / 2, TagVon, TagBis));

    private void GanzerTag() { if (frames.Count > 0) SichtSetzen(ZeitSicht.Passend(frames[0].Zeit, frames[^1].Zeit, TagVon, TagBis)); }

    private void LeisteErneuern()
    {
        Strahl.Setzen(abschnitte, sicht);
        Strahl.Aktuell = Aktuell?.Zeit;
        Strahl.Stelle = (index, frames.Count);
    }

    private void KopfZeigen()
    {
        var f = Aktuell;
        LesezeichenKnopf.Content = LesezeichenInhalt.Zu(f) is null ? "\uE8A4" : "\uE735";
        UebersichtKnopf.IsEnabled = frames.Count > 0;
        var a = f is null ? null : Zeitstrahl.AbschnittBei(abschnitte, f.Zeit);
        AppPunkt.Visibility = ZeitSchild.Visibility = f is null ? Visibility.Collapsed : Visibility.Visible;
        AppPunkt.Fill = AppFarben.Pinsel(f?.Programm ?? f?.AppName, AppFarben.IstDunkel(AppName.Foreground));
        AppName.Text = f is null ? "" : f.AppName ?? "–";
        Fenstertitel.Text = f?.Titel ?? "";
        Fenstertitel.ToolTip = string.IsNullOrEmpty(f?.Titel) ? null : f.Titel;
        ZeitText.Text = f is null ? "" : BildFormat.Sekunden(f.Zeit);
        var ausstehend = f is not null && Bildansicht.Detail is { OcrStatus: 0 } d && d.Info.Id == f.Id;
        Spanne.Text = (a is null ? "" : $"{BildFormat.Uhr(a.Von)}–{BildFormat.Uhr(a.Bis)}")
            + (ausstehend ? L(" · Texterkennung ausstehend", " · text recognition pending") : "");
        AutomationProperties.SetName(Strahl, L("Zeitleiste", "Timeline") + (f is null ? "" : $", {ZeitText.Text}, {AppName.Text}"));
    }

    private void TagZeigen()
    {
        TagKnopf.Content = BildFormat.Tag(tag);
        Zurueck.IsEnabled = tage.Exists(t => t < tag);
        Vor.IsEnabled = tage.Exists(t => t > tag);
    }

    /// <param name="aufnahmen">null = nichts anzeigen, true = nur dieser Tag ist leer, false = noch nie aufgenommen.</param>
    private void LeerZeigen(bool? aufnahmen)
    {
        Leer.Visibility = aufnahmen is null ? Visibility.Collapsed : Visibility.Visible;
        LeerTitel.Text = aufnahmen == false ? L("Noch keine Aufnahmen", "No recordings yet") : L("Keine Aufnahmen an diesem Tag", "No Recordings on This Day");
        LeerText.Text = aufnahmen == false
            ? L("Sobald die Aufnahme läuft, kannst du hier durch deinen Tag zurückspulen.", "Once recording is on, you can rewind through your day here.")
            : L("Chronos nimmt nur auf, solange der Bildschirm entsperrt ist und keine Pause läuft.", "Chronos only records while the screen is unlocked and recording is not paused.");
        KopfZeigen();
    }

    private void MausZeigen((double Zeit, double X)? stelle)
    {
        // In einer Lücke gibt es nichts zu zeigen
        var i = stelle is { } s && Zeitstrahl.AbschnittBei(abschnitte, s.Zeit) is not null ? Zeitstrahl.Naechster(frames, s.Zeit) : -1;
        if (i < 0) { MausVorschau.Visibility = Visibility.Collapsed; MausBild.FrameId = 0; return; }
        var f = frames[i];
        MausBild.FrameId = f.Id;
        MausText.Text = NotizBei(stelle!.Value.Zeit) ?? $"{f.AppName ?? "–"} · {BildFormat.Sekunden(f.Zeit)}";
        var x = Strahl.TranslatePoint(new Point(stelle!.Value.X, 0), this).X - MausVorschau.Width / 2;
        MausVorschau.Margin = new Thickness(Math.Clamp(x, 4, Math.Max(4, ActualWidth - MausVorschau.Width - 4)), 0, 0, 8);
        MausVorschau.Visibility = Visibility.Visible;
    }

    // Tasten und Knöpfe

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        // Im Kalender, in der Bildschirmliste und auf Knöpfen gelten deren eigene Tasten
        if (e.Handled || KalenderPopup.IsOpen || UebersichtPopup.IsOpen || LesezeichenPopup.IsOpen) return;
        var (ctrl, shift) = (Keyboard.Modifiers.HasFlag(ModifierKeys.Control), Keyboard.Modifiers.HasFlag(ModifierKeys.Shift));
        switch (e.Key)
        {
            case Key.Left or Key.Right:
                var richtung = e.Key == Key.Left ? -1 : 1;
                if (ctrl) AppWechsel(richtung); else Schritt(richtung * (shift ? 10 : 1));
                break;
            case Key.Home: Waehlen(0); break;
            case Key.End: if (!laedt) _ = ZumEnde(abbruch.Token); break;
            case Key.Space: LeisteUmschalten(); break;
            case Key.D when ctrl: LesezeichenOeffnen(); break;
            // Auf der Schweizer Tastatur liegt das Plus auf Shift+1
            case Key.OemPlus or Key.Add when ctrl: Zoomen(0.5); break;
            case Key.D1 when ctrl && shift: Zoomen(0.5); break;
            case Key.OemMinus or Key.Subtract when ctrl: Zoomen(2); break;
            case Key.D0 or Key.NumPad0 when ctrl: Bildansicht.Einpassen(); GanzerTag(); break;
            case Key.Escape when woerter.Count > 0 && index >= 0:
                woerter = [];
                Bildansicht.Zeigen(frames[index].Id);
                break;
            default: return;
        }
        e.Handled = true;
    }

    private void LeisteUmschalten()
    {
        var an = Leiste.Visibility != Visibility.Visible;
        Leiste.Visibility = an ? Visibility.Visible : Visibility.Collapsed;
        LeisteKnopf.IsChecked = an;
        // Ein ausgeblendetes Element verliert den Fokus, die Tasten sollen weiter gehen
        if (an) Strahl.Focus(); else { MausZeigen(null); Focus(); }
    }

    private void LeisteGeklickt(object s, RoutedEventArgs e) => LeisteUmschalten();
    private void WenigerGeklickt(object s, RoutedEventArgs e) { Zoomen(2); Strahl.Focus(); }
    private void MehrGeklickt(object s, RoutedEventArgs e) { Zoomen(0.5); Strahl.Focus(); }
    private void GanzGeklickt(object s, RoutedEventArgs e) { GanzerTag(); Strahl.Focus(); }
    private void HeuteGeklickt(object s, RoutedEventArgs e) { ZuJetzt(); Focus(); }
    private void ZurueckGeklickt(object s, RoutedEventArgs e) => Blaettern(tage.FindLast(t => t < tag));
    private void VorGeklickt(object s, RoutedEventArgs e) => Blaettern(tage.Find(t => t > tag));

    private void Blaettern(DateTime d)
    {
        if (d == default) return;
        TagOeffnen(d);
        Focus(); // Die Pfeiltasten sollen danach Bilder wechseln, nicht den Knopf
    }

    private void BildschirmGewaehlt(object s, SelectionChangedEventArgs e)
    {
        if (fuellt || BildschirmWahl.SelectedItem is not Bildschirm b) return;
        displayId = b.DisplayId;
        Laden(tag, Aktuell is { } f ? new(Zeit: f.Zeit) : default); // gleiche Zeit auf dem anderen Bildschirm
    }

    // Mit Fokus in der Liste wechselten die Pfeiltasten sonst den Bildschirm statt das Bild
    private void BildschirmlisteZu(object? s, EventArgs e) => Strahl.Focus();

    // Tagesübersicht und Lesezeichen

    /// <summary>Der Klick auf den Knopf schliesst das offene Popup und soll es nicht gleich wieder öffnen.</summary>
    private bool EbenGeschlossen => DateTime.UtcNow - popupZu < TimeSpan.FromMilliseconds(250);

    private void UebersichtGeklickt(object s, RoutedEventArgs e)
    {
        if (EbenGeschlossen) return;
        UebersichtInhalt.Zeigen(tag, BildschirmWahl.Items.Count > 1 ? (BildschirmWahl.SelectedItem as Bildschirm)?.Anzeige : null, frames);
        UebersichtPopup.IsOpen = true;
    }

    private void LesezeichenGeklickt(object s, RoutedEventArgs e) { if (!EbenGeschlossen) LesezeichenOeffnen(); }

    private void LesezeichenOeffnen()
    {
        LesezeichenPopup.IsOpen = true;
        LesezeichenInhalt.Zeigen(Aktuell);
    }

    private void LesezeichenZeigen()
    {
        Strahl.Lesezeichen = [.. LesezeichenInhalt.Alle.Where(l => l.DisplayId == displayId).Select(l => l.Zeit)];
        KopfZeigen();
    }

    /// <summary>Notiz des Lesezeichens unter der Maus.</summary>
    private string? NotizBei(double t)
    {
        var nah = 6 * sicht.Breite / Math.Max(1, Strahl.ActualWidth);
        return LesezeichenInhalt.Alle.Where(l => l.DisplayId == displayId && l.Notiz != "" && Math.Abs(l.Zeit - t) <= nah).MinBy(l => Math.Abs(l.Zeit - t))?.Notiz;
    }

    private void ZuLesezeichen(Lesezeichen l)
    {
        woerter = [];
        displayId = l.DisplayId;
        Laden(Zeit.Lokal(l.Zeit).Date, new(Zeit: l.Zeit));
    }

    private void PopupTaste(object s, KeyEventArgs e)
    {
        if (e.Key != Key.Escape) return;
        UebersichtPopup.IsOpen = LesezeichenPopup.IsOpen = false;
        e.Handled = true;
    }

    private void PopupZu(object? s, EventArgs e)
    {
        popupZu = DateTime.UtcNow;
        Strahl.Focus();
    }

    /// <summary>Lädt den Tag neu, weil Bilder fehlen können.</summary>
    public void NachLoeschen()
    {
        LesezeichenInhalt.Laden();
        Laden(tag, Aktuell is { } f ? new(Zeit: f.Zeit) : default);
    }

    // Kalender

    private void TagGeklickt(object s, RoutedEventArgs e)
    {
        // Der Klick auf den Knopf schliesst den offenen Kalender und soll ihn nicht gleich wieder öffnen
        if (DateTime.UtcNow - kalenderZu < TimeSpan.FromMilliseconds(250)) return;
        fuellt = true;
        Kalender.SelectedDate = null;
        Kalender.BlackoutDates.Clear();
        if (tage.Count > 0)
        {
            (Kalender.DisplayDateStart, Kalender.DisplayDateEnd) = (null, null);
            (Kalender.DisplayDateStart, Kalender.DisplayDateEnd) = (tage[0], tage[^1]);
            // Tage ohne Aufnahmen sind durchgestrichen und nicht wählbar
            for (var i = 1; i < tage.Count; i++)
                if ((tage[i] - tage[i - 1]).Days > 1) Kalender.BlackoutDates.Add(new CalendarDateRange(tage[i - 1].AddDays(1), tage[i].AddDays(-1)));
            Kalender.DisplayDate = tage.Contains(tag) ? tag : tage[^1];
            Kalender.SelectedDate = tage.Contains(tag) ? tag : null;
        }
        fuellt = false;
        KalenderPopup.IsOpen = true;
        Dispatcher.BeginInvoke(DispatcherPriority.Input, () => Kalender.Focus());
    }

    private void KalenderGewaehlt(object? s, SelectionChangedEventArgs e)
    {
        if (!fuellt && Kalender.SelectedDate is { } d && d.Date != tag) TagOeffnen(d);
    }

    private void KalenderMausHoch(object s, MouseButtonEventArgs e)
    {
        // Der Kalender behält sonst die Maus, der nächste Klick ginge verloren
        if (Mouse.Captured is CalendarItem or Calendar) Mouse.Capture(null);
        // Selbst nachsehen statt OriginalSource: Das wäre der Kalender, solange er die Maus hält
        for (var o = Kalender.InputHitTest(e.GetPosition(Kalender)) as System.Windows.Media.Visual as DependencyObject; o is not null and not Calendar;
             o = System.Windows.Media.VisualTreeHelper.GetParent(o))
            if (o is CalendarDayButton { IsBlackedOut: false })
            {
                // Erst nach dem Kalender, der den Tag jetzt noch übernimmt
                Dispatcher.BeginInvoke(DispatcherPriority.Input, () => KalenderPopup.IsOpen = false);
                return;
            }
    }

    private void KalenderTaste(object s, KeyEventArgs e)
    {
        if (e.Key is not (Key.Escape or Key.Enter)) return;
        KalenderPopup.IsOpen = false;
        e.Handled = true;
    }

    private void KalenderZu(object? s, EventArgs e)
    {
        kalenderZu = DateTime.UtcNow;
        Strahl.Focus();
    }
}
