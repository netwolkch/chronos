// KiEinstellungen.xaml.cs – Einstellungen › KI: Schalter, Dienst, Schlüssel, Modell, „Nicht für KI“
// Kontext: Benutzerkontext. Speichert sofort (KiModell). Beim ersten Einschalten und nach jeder neuen Adresse erklärt ein
// Hinweis, was hinausgeht. Ohne Bestätigung baut Chronos keine Verbindung auf.

using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Threading;
using Chronos.Kern;
using Microsoft.Win32;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public partial class KiEinstellungen : UserControl
{
    /// <summary>Die Felder werden gerade gefüllt, ihre Ereignisse zählen nicht.</summary>
    private bool fuellt = true;
    private bool hinweisOffen;
    /// <summary>Zuletzt geladener Stand des Felds: Übernommen wird nur, was hier geändert wurde.</summary>
    private string adresseGeladen = "";
    private string? listen;

    public KiEinstellungen()
    {
        InitializeComponent();
        Vorlage.SelectionChanged += (_, _) => { if (!fuellt && Vorlage.SelectedIndex >= 0) VorlageWaehlen((KiVorlage)Vorlage.SelectedIndex); };
        Schnittstelle.SelectionChanged += (_, _) => { if (!fuellt && Schnittstelle.SelectedIndex >= 0) KiModell.Aendern(k => k.EigeneSchnittstelle = (KiSchnittstelle)Schnittstelle.SelectedIndex); };
        Modell.AddHandler(TextBoxBase.TextChangedEvent, new TextChangedEventHandler((_, _) => { if (Modell.IsKeyboardFocusWithin) ModellUebernehmen(); }));
        Loaded += (_, _) => { KiModell.Geaendert -= Erneuern; KiModell.Geaendert += Erneuern; AdresseLaden(); Erneuern(); };
        Unloaded += (_, _) => { KiModell.Geaendert -= Erneuern; AdresseUebernehmen(nachfragen: false); Schluessel.Clear(); };
        AdresseLaden();
        Erneuern();
    }

    private static Visibility Wenn(bool an) => an ? Visibility.Visible : Visibility.Collapsed;

    private void AdresseLaden() => Adresse.Text = adresseGeladen = KiModell.K.EigeneAdresse;

    private void Erneuern()
    {
        var k = KiModell.K;
        var (adresse, eigene) = (k.Adresse, k.Vorlage == KiVorlage.Eigene);
        fuellt = true;
        try
        {
            Schalter.IsChecked = k.Eingeschaltet;
            Schalter.IsEnabled = adresse is not null || k.Eingeschaltet;
            WarnungText.Text = !k.Eingeschaltet ? ""
                : adresse is null ? L("Trage unten eine gültige Adresse ein.", "Enter a valid address below.")
                : !k.DarfVerbinden ? L("Neue Adresse, noch nicht bestätigt. Es geht nichts hinaus.", "New address, not confirmed yet. Nothing is sent.")
                : k.Modell == "" ? L("Wähle unten ein Modell, dann erscheint die Ansicht «KI fragen».", "Choose a model below, then the “Ask AI” view appears.") : "";
            Warnung.Visibility = Wenn(WarnungText.Text != "");
            BestaetigenKnopf.Visibility = Wenn(adresse is not null && !k.DarfVerbinden);

            Vorlage.SelectedIndex = (int)k.Vorlage;
            Schnittstelle.SelectedIndex = (int)k.EigeneSchnittstelle;
            SchnittstelleZeile.Visibility = Adresse.Visibility = Wenn(eigene);
            AdresseFest.Visibility = Wenn(!eigene);
            AdresseFest.Text = k.AdressText;
            AdressePruefen(Adresse.IsKeyboardFocused);

            SchluesselDa.Visibility = Wenn(KiModell.SchluesselDa);
            SchluesselNeu.Visibility = Wenn(!KiModell.SchluesselDa);
            SchluesselHinweis.Visibility = Wenn(!KiModell.SchluesselDa && eigene);
            SichernKnopf.IsEnabled = Schluessel.SecurePassword.Length > 0 && adresse is not null;

            // Beim Tippen das Feld in Ruhe lassen
            if (!ReferenceEquals(Modell.ItemsSource, KiModell.Modelle)) Modell.ItemsSource = KiModell.Modelle;
            if (Modell.Text.Trim() != k.Modell) Modell.Text = k.Modell;
            Modell.IsEnabled = adresse is not null;

            TestKnopf.IsEnabled = k.DarfVerbinden && !KiModell.TestLaeuft;
            TestText.Text = KiModell.TestLaeuft ? L("Verbindet …", "Connecting …") : KiModell.Test?.Text
                ?? (k.DarfVerbinden ? L("Holt nur die Liste der Modelle.", "Only fetches the list of models.") : L("Zuerst oben einschalten.", "Turn on above first."));
            TestText.SetResourceReference(TextBlock.ForegroundProperty, KiModell.Test switch
            {
                (true, _) => "SystemFillColorSuccessBrush", (false, _) => "Warnfarbe", _ => "TextFillColorSecondaryBrush",
            });
            Meldung.Text = KiModell.Meldung ?? "";
            Meldung.Visibility = Wenn(KiModell.Meldung is not null);
            ListenBauen(k);
        }
        finally { fuellt = false; }
    }

    // Schalter und Hinweis

    private void SchalterGeklickt(object s, RoutedEventArgs e)
    {
        var k = KiModell.K;
        if (Schalter.IsChecked != true) KiModell.Aendern(x => x.Eingeschaltet = false);
        else if (k.Adresse is { } a && a.Basis == k.BestaetigteAdresse) KiModell.Aendern(x => x.Eingeschaltet = true);
        else Nachfragen();
    }

    private void BestaetigenGeklickt(object s, RoutedEventArgs e) => Nachfragen();

    private void Nachfragen()
    {
        if (hinweisOffen || KiModell.K.Adresse is not { } a || Window.GetWindow(this) is not { } fenster) return;
        hinweisOffen = true;
        try
        {
            var antwort = MessageBox.Show(fenster,
                L("Stellst du eine Frage, sucht die KI selbst in deinen Aufnahmen. Dabei gehen ohne weitere Rückfrage hinaus: deine Frage, erkannter Text, Fenstertitel, App-Namen und Zeiten. Bilder nie. Darunter können Mails, Chats und Kundendaten sein. Was gesendet wurde, steht unter jeder Antwort.",
                  "When you ask a question, the AI searches your recordings itself. This sends, without asking again: your question, recognized text, window titles, app names and times. Never images. This can include mail, chats and customer data. Each answer lists what was sent.")
                + "\n\n" + L($"Fragen an {a.Host} einschalten?", $"Turn on questions to {a.Host}?"),
                L($"Textauszüge an {a.Host} senden?", $"Send text excerpts to {a.Host}?"), MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No);
            // Bestätigt ist nur die Adresse, die im Hinweis stand
            if (antwort == MessageBoxResult.Yes && KiModell.K.Adresse == a) KiModell.Einschalten();
        }
        finally { hinweisOffen = false; }
        Erneuern();
    }

    /// <summary>Eingeschaltet und neue Adresse: gleich nachfragen. Bis dahin geht nichts hinaus. Erst nach dem Ereignis,
    /// sonst stört das Fenster den Wechsel des Fokus.</summary>
    private void AdresseGeaendert()
    {
        if (KiModell.K is { Eingeschaltet: true, Adresse: not null, DarfVerbinden: false }) Dispatcher.BeginInvoke(DispatcherPriority.Background, Nachfragen);
    }

    // Dienst

    private void VorlageWaehlen(KiVorlage v)
    {
        Schluessel.Clear();
        KiModell.Aendern(k => k.Vorlage = v);
        AdresseGeaendert();
    }

    private void AdresseUebernehmen(bool nachfragen = true)
    {
        if (KiModell.K.Vorlage != KiVorlage.Eigene || Adresse.Text == adresseGeladen) return;
        adresseGeladen = Adresse.Text;
        Schluessel.Clear();
        KiModell.Aendern(k => k.EigeneAdresse = Adresse.Text);
        if (nachfragen) AdresseGeaendert();
    }

    private void AdressePruefen(bool tippt)
    {
        var fehler = "";
        if (KiModell.K.Vorlage == KiVorlage.Eigene && !string.IsNullOrWhiteSpace(Adresse.Text))
        {
            try { _ = new KiAdresse(Adresse.Text); }
            catch (KiAdressFehler f)
            {
                fehler = f.Art == KiAdressFehlerArt.Unverschluesselt
                    ? L("Nur https: Ohne Verschlüsselung könnte der Text unterwegs mitgelesen werden.", "https only: without encryption, the text could be read in transit.")
                    : tippt ? "" : L("Das ist keine gültige Adresse, z. B. https://ki.example.ch/v1", "This is not a valid address, e.g. https://ai.example.com/v1");
            }
        }
        AdresseFehler.Text = fehler;
        AdresseFehler.Visibility = Wenn(fehler != "");
    }

    private void AdresseVerlassen(object s, RoutedEventArgs e) { AdresseUebernehmen(); AdressePruefen(tippt: false); }
    private void AdresseTaste(object s, KeyEventArgs e) { if (e.Key == Key.Enter) { AdresseUebernehmen(); AdressePruefen(tippt: false); e.Handled = true; } }
    private void AdresseGetippt(object s, TextChangedEventArgs e) { if (!fuellt) AdressePruefen(tippt: true); }

    // Schlüssel: Der gespeicherte Wert wird nie angezeigt

    private void SchluesselSichern()
    {
        if (Schluessel.SecurePassword.Length == 0 || !KiModell.SchluesselSichern(Schluessel.Password)) return;
        Schluessel.Clear();
        if (KiModell.K.DarfVerbinden) _ = KiModell.Testen();
    }

    private void SchluesselGetippt(object s, RoutedEventArgs e) { if (!fuellt) SichernKnopf.IsEnabled = Schluessel.SecurePassword.Length > 0 && KiModell.K.Adresse is not null; }
    private void SchluesselTaste(object s, KeyEventArgs e) { if (e.Key == Key.Enter) { SchluesselSichern(); e.Handled = true; } }
    private void SichernGeklickt(object s, RoutedEventArgs e) => SchluesselSichern();
    private void EntfernenGeklickt(object s, RoutedEventArgs e) => KiModell.SchluesselEntfernen();

    // Modell und Test

    private void ModellUebernehmen()
    {
        if (fuellt || Modell.Text.Trim() == KiModell.K.Modell) return;
        KiModell.Aendern(k => k.Modell = Modell.Text);
    }

    private void ModellGewaehlt(object? s, EventArgs e) => ModellUebernehmen();
    private void ModellVerlassen(object s, KeyboardFocusChangedEventArgs e) => ModellUebernehmen();
    private void TestGeklickt(object s, RoutedEventArgs e) { ModellUebernehmen(); _ = KiModell.Testen(); }

    // Listen „Nicht für KI“

    private void ListenBauen(KiKonfiguration k)
    {
        // Nur bei Änderungen, sonst verlöre beim Tippen ein Knopf den Fokus
        var stand = string.Join("\n", k.GesperrteApps) + "\n\n" + string.Join("\n", k.GesperrteTitel);
        if (stand == listen) return;
        listen = stand;
        Fuellen(Apps, k.GesperrteApps, (x, app) => x.GesperrteApps.Remove(app));
        Fuellen(TitelListe, k.GesperrteTitel, (x, titel) => x.GesperrteTitel.Remove(titel));

        static void Fuellen(Panel ziel, List<string> werte, Action<KiKonfiguration, string> entfernen)
        {
            ziel.Children.Clear();
            foreach (var w in werte)
            {
                var knopf = new Button { Style = (Style)ziel.FindResource("SymbolKnopf"), Content = "\uE711", FontSize = 12, ToolTip = L("Entfernen", "Remove") };
                AutomationProperties.SetName(knopf, L($"{w} entfernen", $"Remove {w}"));
                knopf.Click += (_, _) => KiModell.Aendern(x => entfernen(x, w));
                DockPanel.SetDock(knopf, Dock.Right);
                var text = new TextBlock { Text = w, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
                ziel.Children.Add(new DockPanel { Margin = new(0, 0, 0, 2), Children = { knopf, text } });
            }
            if (werte.Count > 0) ((FrameworkElement)ziel.Children[^1]).Margin = new(0, 0, 0, 10);
        }
    }

    private static void AppSperren(string programm)
    {
        if (!KiModell.K.GesperrteApps.Contains(programm, StringComparer.OrdinalIgnoreCase)) KiModell.Aendern(k => k.GesperrteApps.Add(programm));
    }

    /// <summary>Menü mit den aufgenommenen Apps, dazu eine Programmdatei nach Wahl.</summary>
    private async void AppGeklickt(object s, RoutedEventArgs e)
    {
        AppKnopf.IsEnabled = false;
        List<AppAnzahl> apps = [];
        try { apps = await Task.Run(() => Daten.Leser?.Apps(0, double.MaxValue) ?? []); }
        catch (Exception x) when (x is Microsoft.Data.Sqlite.SqliteException or InvalidOperationException) { }
        AppKnopf.IsEnabled = true;
        var menue = new ContextMenu { PlacementTarget = AppKnopf, Placement = PlacementMode.Bottom, MaxHeight = 420 };
        foreach (var a in apps.Where(a => a.Programm is not null && !KiModell.K.GesperrteApps.Contains(a.Programm, StringComparer.OrdinalIgnoreCase)).Take(30))
        {
            // Als TextBlock: In einem Text wäre _ ein Tastenkürzel
            var punkt = new MenuItem { Header = new TextBlock { Text = a.Name == a.Programm ? a.Name : $"{a.Name} ({a.Programm})" } };
            punkt.Click += (_, _) => AppSperren(a.Programm!);
            menue.Items.Add(punkt);
        }
        if (menue.Items.Count > 0) menue.Items.Add(new Separator());
        var datei = new MenuItem { Header = L("Programmdatei wählen …", "Choose program file …") };
        datei.Click += (_, _) => DateiWaehlen();
        menue.Items.Add(datei);
        menue.IsOpen = true;
    }

    private void DateiWaehlen()
    {
        var d = new OpenFileDialog
        {
            Filter = L("Programme", "Programs") + " (*.exe)|*.exe", Multiselect = true,
            InitialDirectory = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
        };
        if (d.ShowDialog(Window.GetWindow(this)) != true) return;
        foreach (var f in d.FileNames) AppSperren(Path.GetFileName(f).ToLowerInvariant());
    }

    private void TitelDazu()
    {
        var t = NeuerTitel.Text.Trim();
        if (t == "") return;
        if (!KiModell.K.GesperrteTitel.Contains(t, StringComparer.OrdinalIgnoreCase)) KiModell.Aendern(k => k.GesperrteTitel.Add(t));
        NeuerTitel.Clear();
    }

    private void TitelGeklickt(object s, RoutedEventArgs e) => TitelDazu();
    private void TitelTaste(object s, KeyEventArgs e) { if (e.Key == Key.Enter) { TitelDazu(); e.Handled = true; } }
    private void TitelGetippt(object s, TextChangedEventArgs e) { if (!fuellt) TitelKnopf.IsEnabled = NeuerTitel.Text.Trim() != ""; }
}
