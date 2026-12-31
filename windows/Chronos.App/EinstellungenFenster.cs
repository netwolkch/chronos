// EinstellungenFenster.cs – Bereiche Allgemein, Ausnahmen, KI, Speicher, Status, Erweitert
// Kontext: Benutzerkontext. Schreibt einstellungen.json, die Aufnahme lädt sie nach wenigen Sekunden neu.
// Ausnahmen werden sofort gespeichert, Zahlenwerte erst mit „Speichern“.

using System.IO;
using System.Windows;
using System.Windows.Controls;
using Chronos.Kern;
using Chronos.Windows;
using Microsoft.Win32;
using static Chronos.Kern.Texte;
using TextBox = System.Windows.Controls.TextBox;

namespace Chronos.App;

public enum Bereich { Allgemein, Ausnahmen, Ki, Speicher, Status, Erweitert }

public sealed class EinstellungenFenster : Window
{
    private readonly ScrollViewer inhalt = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(28, 20, 28, 20), Focusable = false };
    private readonly TextBlock meldung = Bau.Hinweis("");
    private Konfiguration k = new();
    private bool lesbar;

    public EinstellungenFenster(Bereich bereich)
    {
        Title = L("Chronos – Einstellungen", "Chronos – Settings");
        (Width, Height, MinWidth, MinHeight) = (860, 680, 700, 480);
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        var auswahl = new ListBox { Width = 190, Margin = new Thickness(8, 12, 0, 12), BorderThickness = new Thickness(0) };
        System.Windows.Automation.AutomationProperties.SetName(auswahl, L("Bereiche", "Sections"));
        foreach (var (symbol, name) in new[]
        {
            ("\uE713", L("Allgemein", "General")), ("\uED1A", L("Ausnahmen", "Exclusions")), ("", L("KI", "AI")),
            ("\uEDA2", L("Speicher", "Storage")), ("\uE9D9", "Status"), ("\uE9E9", L("Erweitert", "Advanced")),
        })
        {
            FrameworkElement s = symbol == "" ? new KiSymbol() : new TextBlock { Text = symbol };
            if (s is TextBlock) s.SetResourceReference(StyleProperty, "Symbol");
            s.Margin = new Thickness(0, 0, 10, 0);
            var eintrag = new ListBoxItem { Content = Bau.Reihe(s, new TextBlock { Text = name, VerticalAlignment = VerticalAlignment.Center }), Padding = new Thickness(10, 8, 10, 8) };
            System.Windows.Automation.AutomationProperties.SetName(eintrag, name);
            auswahl.Items.Add(eintrag);
        }
        auswahl.SelectionChanged += (_, _) => Zeigen((Bereich)auswahl.SelectedIndex);
        var alles = new DockPanel();
        DockPanel.SetDock(auswahl, Dock.Left);
        alles.Children.Add(auswahl);
        alles.Children.Add(inhalt);
        Content = alles;
        auswahl.SelectedIndex = (int)bereich;
    }

    private void Zeigen(Bereich b)
    {
        Melden("");
        offen.Clear();
        try { k = Konfiguration.Laden(Daten.Ablage.Einstellungen); lesbar = true; }
        catch (Exception e)
        {
            // Eine kaputte Datei nie mit Standardwerten überschreiben, darin können Ausnahmen stehen
            (k, lesbar) = (new(), false);
            Melden(L($"einstellungen.json ist nicht lesbar: {e.Message} Die Aufnahme arbeitet mit den letzten gültigen Werten weiter.",
                     $"einstellungen.json is not readable: {e.Message} The recorder keeps using the last valid values."), true);
        }
        (meldung.Parent as Panel)?.Children.Remove(meldung);
        var seite = b switch
        {
            Bereich.Allgemein => Allgemein(), Bereich.Ausnahmen => Ausnahmen(), Bereich.Ki => Bau.Stapel(Bau.Titel(L("KI", "AI")), new KiEinstellungen()),
            Bereich.Speicher => Speicher(), Bereich.Status => Status(), _ => Erweitert(),
        };
        seite.MaxWidth = 640;
        seite.HorizontalAlignment = HorizontalAlignment.Stretch;
        seite.Children.Add(meldung);
        inhalt.Content = seite;
        inhalt.ScrollToTop();
    }

    private void Melden(string text, bool warnung = false)
    {
        meldung.Text = text;
        meldung.SetResourceReference(TextBlock.ForegroundProperty, warnung ? "Warnfarbe" : "TextFillColorSecondaryBrush");
    }

    private readonly List<Action<Konfiguration>> offen = [];

    private void Aendern(Action<Konfiguration> a) => offen.Add(a);

    /// <summary>Überträgt nur die Änderungen auf den aktuellen Stand der Datei: Eine Ausnahme aus dem Menü des Symbols darf nicht verloren gehen.</summary>
    private void Speichern()
    {
        if (!lesbar) return;
        try
        {
            Daten.Ablage.Anlegen();
            var frisch = Konfiguration.Laden(Daten.Ablage.Einstellungen);
            offen.ForEach(a => a(frisch));
            frisch.Speichern(Daten.Ablage.Einstellungen);
            offen.Clear();
            Melden(L("Gespeichert.", "Saved."));
        }
        catch (Exception e)
        {
            Melden(L($"Nicht gespeichert: {e.Message}", $"Not saved: {e.Message}"), true);
            // Wer eine App ausschliesst, muss es merken, wenn das nicht gelungen ist
            MessageBox.Show(this, e.Message, L("Nicht gespeichert", "Not Saved"), MessageBoxButton.OK, MessageBoxImage.Error);
        }
    }

    // MARK: Allgemein

    private StackPanel Allgemein()
    {
        var o = Daten.Oberflaeche;
        var an = new CheckBox { IsChecked = o is { Zugestimmt: true, AufnahmeAn: true } };
        an.Click += async (_, _) =>
        {
            if (an.IsChecked == true && !o.Zugestimmt) { an.IsChecked = false; App.Hier.EinrichtungZeigen(); return; }
            an.IsEnabled = false;
            try { if (an.IsChecked == true) Steuerung.Einschalten(); else await Steuerung.Ausschalten(); }
            catch (Exception e) { Melden(e.Message, true); }
            finally { an.IsEnabled = true; }
            if (Steuerung.Fehler is { } fehler) Melden(fehler, true);
            App.Hier.Aktualisieren();
        };
        var start = new CheckBox { IsChecked = Autostart.IstEin };
        start.Click += (_, _) =>
        {
            try { if (start.IsChecked == true) Autostart.Ein(EinrichtungFenster.AutostartBefehl); else Autostart.Aus(); }
            catch (Exception e) { Melden(e.Message, true); }
            start.IsChecked = Autostart.IstEin;
        };
        var sprache = new ComboBox { MinWidth = 170, ItemsSource = new[] { L("Wie Windows", "Same as Windows"), "Deutsch", "English" } };
        sprache.SelectedIndex = o.Sprache switch { "de" => 1, "en" => 2, _ => 0 };
        sprache.SelectionChanged += (_, _) =>
        {
            o.Sprache = sprache.SelectedIndex switch { 1 => "de", 2 => "en", _ => null };
            o.Speichern();
            Dispatcher.BeginInvoke(App.Hier.SpracheGeaendert);
        };
        var vergeben = Bau.Hinweis("", warnung: true);
        void KuerzelPruefen() => vergeben.Text = App.Hier.VergebeneKuerzel is { Count: > 0 } v
            ? L($"Schon von einem anderen Programm belegt: {string.Join(", ", v)}", $"Already used by another program: {string.Join(", ", v)}") : "";
        UIElement Kuerzel(string name, string wert, Action<string> setzen)
        {
            var f = new KuerzelFeld(wert, name);
            f.Geaendert += neu => { setzen(neu); o.Speichern(); App.Hier.KuerzelAnwenden(); KuerzelPruefen(); App.Hier.KuerzelAussetzen(); };
            return Bau.Zeile(name, f);
        }
        KuerzelPruefen();
        return Bau.Stapel(
            Bau.Titel(L("Allgemein", "General")),
            Bau.Zeile(L("Aufnahme eingeschaltet", "Recording turned on"), an, L("Für kurze Unterbrüche nimm die Pause im Menü des Symbols.", "For short breaks use pause in the icon menu.")),
            Bau.Zeile(L("Chronos bei der Anmeldung starten", "Start Chronos at sign-in"), start),
            Bau.Zeile(L("Sprache", "Language"), sprache),
            Bau.Abschnitt(L("Tastenkürzel", "Keyboard Shortcuts")),
            Kuerzel(L("Suche", "Search"), o.KuerzelSuche, w => o.KuerzelSuche = w),
            Kuerzel(L("Zeitleiste", "Timeline"), o.KuerzelZeitleiste, w => o.KuerzelZeitleiste = w),
            Kuerzel(L("KI fragen", "Ask AI"), o.KuerzelFragen, w => o.KuerzelFragen = w),
            vergeben,
            Bau.Abschnitt("Updates"),
            new UpdateAbschnitt(App.Hier.Update),
            Bau.Abschnitt(L("Einrichtung", "Setup")),
            Bau.Hinweis(L("Prüft Aufnahme, Autostart, Texterkennung und BitLocker.", "Checks recording, autostart, text recognition and BitLocker.")),
            Bau.Reihe(Bau.Knopf(L("Einrichtung öffnen …", "Open Setup …"), App.Hier.EinrichtungZeigen)),
            Bau.Hinweis($"Chronos {typeof(App).Assembly.GetName().Version?.ToString(3)}"));
    }

    // MARK: Ausnahmen

    private StackPanel Ausnahmen()
    {
        var apps = new Eintragsliste(k.AusgenommeneApps, L("Ausgeschlossene Apps", "Excluded apps"), "programm.exe", a => { Aendern(c => a(c.AusgenommeneApps)); Speichern(); }, text => Path.GetFileName(text.Trim()).ToLowerInvariant());
        var titel = new Eintragsliste(k.AusgenommeneTitel, L("Wörter im Titel", "Words in the title"), L("Titel enthält …", "Title contains …"), a => { Aendern(c => a(c.AusgenommeneTitel)); Speichern(); }, text => text.Trim());
        var laufende = Bau.Knopf(L("Laufende App wählen …", "Choose Running App …"), () => { });
        laufende.Click += (_, _) => LaufendeAppsZeigen(laufende, apps);
        var suchen = Bau.Knopf(L("Programmdatei suchen …", "Browse for Program …"), () =>
        {
            var d = new OpenFileDialog { Filter = L("Programme", "Programs") + "|*.exe", Multiselect = true };
            if (d.ShowDialog(this) == true) foreach (var datei in d.FileNames) apps.Hinzufuegen(datei);
        });
        var seite = Bau.Stapel(
            Bau.Titel(L("Ausnahmen", "Exclusions")),
            Bau.Abschnitt(L("Ausgeschlossene Apps", "Excluded Apps")),
            Bau.Hinweis(L("Ist eine dieser Apps im Vordergrund, wird der Bildschirm ausgelassen. Liegt sie im Hintergrund, wird ihr Fenster im Bild geschwärzt, "
                          + "soweit es zu sehen ist. Liegt etwas halb Durchsichtiges davor, wird auch das schwarz. Chronos selbst ist immer ausgeschlossen.",
                          "If one of these apps is in front, that display is skipped. If it is in the background, its window is blacked out in the image, "
                          + "as far as it is visible. Anything see-through in front of it is blacked out too. Chronos itself is always excluded.")),
            apps, Bau.Reihe(laufende, suchen),
            Bau.Abschnitt(L("Private Fenster", "Private Windows")),
            Bau.Hinweis(L("Fenster mit diesen Wörtern im Titel gelten auch als ausgeschlossen. Gross- und Kleinschreibung ist egal.",
                          "Windows with these words in the title are also excluded. Not case-sensitive.")),
            titel, Bau.Hinweis(L("Änderungen gelten nach wenigen Sekunden.", "Changes apply within a few seconds.")));
        apps.IsEnabled = titel.IsEnabled = laufende.IsEnabled = suchen.IsEnabled = lesbar;
        return seite;
    }

    private static void LaufendeAppsZeigen(Button knopf, Eintragsliste apps)
    {
        var m = new ContextMenu { PlacementTarget = knopf };
        foreach (var f in new WindowsSystem().Fensterliste().Where(f => f is { Normal: true, Programm: not null }).DistinctBy(f => f.Programm)
                     .Where(f => !f.Programm!.StartsWith("chronos")).OrderBy(f => f.AppName))
        {
            var e = new MenuItem { Header = $"{f.AppName}  ({f.Programm})".Replace("_", "__") };
            e.Click += (_, _) => apps.Hinzufuegen(f.Programm!);
            m.Items.Add(e);
        }
        m.IsOpen = true;
    }

    // MARK: Speicher

    private StackPanel Speicher()
    {
        var ergebnis = Bau.Hinweis("");
        var belegt = new StackPanel();
        async Task Laden()
        {
            var b = await Task.Run(() => Statusbericht.Erstellen(Daten.Ablage, Steuerung.Erwartet));
            belegt.Children.Clear();
            belegt.Children.Add(Bau.Wert("Video", Bytes(b.BytesVideo)));
            belegt.Children.Add(Bau.Wert("Index", Bytes(b.BytesIndex)));
            if (b is { Erster: { } von, Letzter: { } bis })
                belegt.Children.Add(Bau.Wert(L("Zeitraum", "Period"), $"{Zeit.Lokal(von).ToString("d", Kultur)} – {Zeit.Lokal(bis).ToString("d", Kultur)}"));
        }
        async Task Aufraeumen(bool trocken)
        {
            ergebnis.Text = L("Läuft …", "Working …");
            try
            {
                var r = await Task.Run(() => Auftraege.Ausfuehren(Daten.Ablage, Auftrag.Neu(AuftragArt.Aufraeumen, trocken: trocken), 120));
                ergebnis.Text = r.Segmente == 0 ? L("Es gibt nichts aufzuräumen.", "There is nothing to clean up.")
                    : $"{(trocken ? L("Würde löschen", "Would delete") : L("Gelöscht", "Deleted"))}: {Zahl(r.Frames)} {L("Bilder", "images")}, {Bytes(r.BytesVideo)}";
            }
            catch (Exception e) { ergebnis.Text = e.Message; }
            await Laden();
        }
        _ = Laden();
        return Bau.Stapel(
            Bau.Titel(L("Speicher", "Storage")),
            Bau.Abschnitt(L("Aufbewahrung", "Retention")),
            Bau.Zahl(L("Aufnahmen behalten", "Keep recordings for"), k.RetentionTage, 1, 3650, L("Tage", "days"), w => Aendern(c => c.RetentionTage = (int)w)),
            Bau.Zahl(L("Höchstens belegen", "Use at most"), k.SpeicherDeckelGB, 1, 10_000, "GB", w => Aendern(c => c.SpeicherDeckelGB = w)),
            Bau.Hinweis(L("Wird der Platz knapp, löscht Chronos die ältesten ganzen Tage zuerst, nie den heutigen. Aufgeräumt wird täglich ab 03:00 oder beim nächsten Start.",
                          "When space runs out, Chronos deletes the oldest full days first, never today. Cleanup runs daily from 03:00 or at the next start.")),
            SpeichernKnopf(),
            Bau.Abschnitt(L("Belegt", "Used")), belegt,
            Bau.Reihe(Bau.Knopf(L("Nur prüfen", "Check Only"), () => Aufraeumen(true)), Bau.Knopf(L("Jetzt aufräumen", "Clean Up Now"), () => Aufraeumen(false)),
                      Bau.Knopf(L("Ordner öffnen", "Open Folder"), () => { Daten.Ablage.Anlegen(); EinrichtungFenster.Oeffnen(Daten.Ablage.Ordner); })),
            ergebnis,
            Bau.Hinweis(L("Die letzten 15 Minuten oder die letzte Stunde löschst du im Menü des Symbols. Andere Zeitbereiche im Terminal: ChronosAufnahme loeschen --von 14:00 --bis 14:20", "Delete the last 15 minutes or the last hour from the icon menu. For other time ranges, use the terminal: ChronosAufnahme loeschen --von 14:00 --bis 14:20")));
    }

    private Button SpeichernKnopf()
    {
        var b = Bau.Knopf(L("Speichern", "Save"), Speichern, wichtig: true);
        (b.HorizontalAlignment, b.IsEnabled) = (HorizontalAlignment.Left, lesbar);
        return b;
    }

    // MARK: Status

    private StackPanel Status()
    {
        var werte = Bau.Stapel(Bau.Hinweis(L("Wird geladen …", "Loading …")));
        async Task Laden()
        {
            var (b, m) = await Task.Run(() => (Statusbericht.Erstellen(Daten.Ablage, Steuerung.Erwartet), Messbericht.Erstellen(Daten.Ablage, 7)));
            werte.Children.Clear();
            void Neu(params UIElement[] teile) { foreach (var t in teile) werte.Children.Add(t); }
            Neu(Bau.Abschnitt(L("Aufnahme", "Recording")), Bau.Wert(L("Zustand", "State"), b.Lage.Text));
            if (b.Zustand is { } z)
                Neu(Bau.Wert(L("Bildschirme", "Displays"), z.Bildschirme.Count > 0 ? string.Join("\n", z.Bildschirme) : "–"),
                    Bau.Wert(L("Videoformat", "Video format"), z.Videoformat ?? "–"),
                    Bau.Wert(L("Intervall", "Interval"), $"{z.Intervall:0.#} s{(z.AufAkku ? L(" (Akku)", " (battery)") : "")}"));
            Neu(Bau.Abschnitt(L("Bilder", "Images")), Bau.Wert(L("Heute", "Today"), Zahl(b.FramesHeute)), Bau.Wert(L("Insgesamt", "Total"), Zahl(b.Frames)),
                Bau.Wert(L("Text noch nicht erkannt", "Text not recognised yet"), Zahl(b.OcrOffen)), Bau.Wert(L("Fehler bei der Texterkennung", "Text recognition errors"), Zahl(b.OcrFehler)),
                Bau.Wert(L("Speicher", "Storage"), Bytes(b.BytesVideo + b.BytesIndex)), Bau.Abschnitt(L("Letzte 7 Tage", "Last 7 Days")));
            if (m.AktiveMinuten == 0) Neu(Bau.Hinweis(L("Noch keine Messwerte.", "No measurements yet.")));
            else Neu(Bau.Wert("CPU", L($"Median {m.CpuMedian.ToString("0.0", Kultur)} %, höchstens {m.CpuMax:0} % eines Kerns", $"median {m.CpuMedian.ToString("0.0", Kultur)}%, at most {m.CpuMax:0}% of one core")),
                     Bau.Wert(L("Arbeitsspeicher", "Memory"), L($"höchstens {m.RamMaxMB:0} MB", $"at most {m.RamMaxMB:0} MB")),
                     Bau.Wert(L("Texterkennung pro Bild", "Text recognition per image"), $"{m.OcrMs / 1000:0.0} s"),
                     Bau.Wert(L("Verworfen, weil sich Fenster bewegten", "Discarded because windows were moving"), Zahl(m.Verworfen)),
                     Bau.Wert(L("Hochrechnung", "Projection"), L($"{m.GBProMonat.ToString("0.0", Kultur)} GB pro Monat", $"{m.GBProMonat.ToString("0.0", Kultur)} GB per month")));
        }
        _ = Laden();
        return Bau.Stapel(Bau.Titel("Status"), werte, Bau.Reihe(Bau.Knopf(L("Aktualisieren", "Refresh"), Laden),
            Bau.Knopf(L("Protokoll öffnen", "Open Log"), () => { if (File.Exists(Daten.Ablage.Protokoll)) EinrichtungFenster.Oeffnen(Daten.Ablage.Protokoll); })));
    }

    // MARK: Erweitert

    private StackPanel Erweitert() => Bau.Stapel(
        Bau.Titel(L("Erweitert", "Advanced")),
        Bau.Abschnitt(L("Aufnahme", "Recording")),
        Bau.Zahl(L("Intervall am Netz", "Interval on power"), k.IntervallSekunden, 1, 60, "s", w => Aendern(c => c.IntervallSekunden = w)),
        Bau.Zahl(L("Intervall im Akkubetrieb", "Interval on battery"), k.IntervallAkkuSekunden, 1, 60, "s", w => Aendern(c => c.IntervallAkkuSekunden = w)),
        Bau.Zahl(L("Änderungsschwelle", "Change threshold"), k.ChangeThreshold, 0, 1, "", w => Aendern(c => c.ChangeThreshold = w),
                 L("Anteil, ab dem ein Bild als geändert gilt. 0.012 heisst 1,2 %. Kleiner bedeutet mehr Bilder.", "Share from which an image counts as changed. 0.012 means 1.2%. Lower means more images.")),
        Bau.Zahl(L("Spätestens ein Bild alle", "At least one image every"), k.HeartbeatSekunden, 10, 3600, "s", w => Aendern(c => c.HeartbeatSekunden = w)),
        Bau.Abschnitt("Video"),
        Bau.Zahl(L("Zielbreite bei 16:9", "Target width at 16:9"), k.ZielBreite, 640, 7680, "px", w => Aendern(c => c.ZielBreite = (int)w),
                 L("1920 speichert jeden Bildschirm in Full HD. Kleinere werden nicht vergrössert.", "1920 stores every display in Full HD. Smaller ones are not enlarged.")),
        Bau.Zahl(L("Qualität", "Quality"), k.HevcQualitaet, 0.1, 1, "", w => Aendern(c => c.HevcQualitaet = w), L("0.1 bis 1, Standard 0.6", "0.1 to 1, default 0.6")),
        Bau.Abschnitt(L("Texterkennung", "Text Recognition")),
        Bau.Zahl(L("Bilder im Arbeitsspeicher", "Images in memory"), k.OcrWarteschlangeMax, 1, 20, "", w => Aendern(c => c.OcrWarteschlangeMax = (int)w)),
        Bau.Hinweis(L("Schwelle, Mindestabstand und Texterkennung gelten erst nach einem Neustart der Aufnahme.", "Threshold, minimum interval and text recognition only apply after restarting the recording.")),
        Bau.Reihe(SpeichernKnopf(), Bau.Knopf(L("Aufnahme neu starten", "Restart Recording"), async () =>
        {
            await Steuerung.NeuStarten();
            Melden(Steuerung.Fehler ?? L("Neu gestartet.", "Restarted."), Steuerung.Fehler is not null);
        })));
}

/// <summary>Liste von Texten mit Hinzufügen und Entfernen. Jede Änderung wird sofort gespeichert.</summary>
public sealed class Eintragsliste : StackPanel
{
    private readonly List<string> eintraege;
    private readonly Action<Action<List<string>>> geaendert;
    private readonly Func<string, string> aufbereiten;
    private readonly ListBox liste = new() { Height = 170, SelectionMode = SelectionMode.Extended };

    public Eintragsliste(List<string> eintraege, string name, string beispiel, Action<Action<List<string>>> geaendert, Func<string, string> aufbereiten)
    {
        (this.eintraege, this.geaendert, this.aufbereiten) = (eintraege, geaendert, aufbereiten);
        System.Windows.Automation.AutomationProperties.SetName(liste, name);
        var feld = new TextBox { Width = 260, Margin = new Thickness(0, 4, 8, 4), ToolTip = beispiel };
        System.Windows.Automation.AutomationProperties.SetName(feld, beispiel);
        var neu = Bau.Knopf(L("Hinzufügen", "Add"), () => { Hinzufuegen(feld.Text); feld.Clear(); });
        feld.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Enter) { Hinzufuegen(feld.Text); feld.Clear(); } };
        var weg = Bau.Knopf(L("Ausgewählte entfernen", "Remove Selected"), () =>
        {
            var auswahl = liste.SelectedItems.Cast<string>().ToHashSet(StringComparer.OrdinalIgnoreCase);
            eintraege.RemoveAll(auswahl.Contains);
            Fuellen();
            geaendert(l => l.RemoveAll(auswahl.Contains));
        });
        Children.Add(liste);
        Children.Add(Bau.Reihe(feld, neu, weg));
        Fuellen();
    }

    private void Fuellen() => liste.ItemsSource = eintraege.Order(StringComparer.CurrentCultureIgnoreCase).ToList();

    public void Hinzufuegen(string text)
    {
        text = aufbereiten(text);
        if (text == "" || eintraege.Contains(text, StringComparer.OrdinalIgnoreCase)) return;
        eintraege.Add(text);
        Fuellen();
        geaendert(l => { if (!l.Contains(text, StringComparer.OrdinalIgnoreCase)) l.Add(text); });
    }
}
