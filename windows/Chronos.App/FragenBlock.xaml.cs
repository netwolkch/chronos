// FragenBlock.xaml.cs – eine Frage im Gespräch: Schritte, Antwort, Belege, gesendeter Text
// Kontext: Benutzerkontext, UI-Thread. Zeigt nur an, den Ablauf steuert FragenAnsicht.

using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Chronos.Kern;
using TextBox = System.Windows.Controls.TextBox;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public partial class FragenBlock : UserControl
{
    private readonly Dictionary<long, Button> zeilen = [];
    private string? gezeigt;

    public FragenEintrag Eintrag { get; }
    /// <summary>Ein Beleg wurde gewählt, true = gleich in der Zeitleiste zeigen.</summary>
    public event Action<KiBeleg, bool>? Gewaehlt;
    /// <summary>„Weitersuchen“ oder „Nochmals versuchen“.</summary>
    public event Action? Weiter;

    public FragenBlock(FragenEintrag eintrag)
    {
        InitializeComponent();
        Eintrag = eintrag;
        Frage.Text = eintrag.Frage;
        AutomationProperties.SetName(Frage, L("Frage: ", "Question: ") + eintrag.Frage);
        Erneuern(letzter: true);
    }

    private static Visibility Wenn(bool an) => an ? Visibility.Visible : Visibility.Collapsed;

    public void Erneuern(bool letzter)
    {
        var e = Eintrag;
        var laeuft = e.Zustand == FragenZustand.Laeuft;
        NeuerAnfang.Visibility = Wenn(e.NeuerAnfang);
        if (gezeigt != e.Antwort)
        {
            Antwort.Document = FragenDokument.Bauen(e.Antwort, e.Belege, FontFamily, Antwort.FontSize, b => Gewaehlt?.Invoke(b, false));
            Antwort.Visibility = Wenn(e.Antwort != "");
            gezeigt = e.Antwort;
        }

        Laeuft.Visibility = Wenn(laeuft && e.Antwort == "");
        Balken.IsIndeterminate = laeuft && e.Antwort == ""; // Die Animation läuft sonst auch unsichtbar weiter
        for (var i = Schritte.Children.Count; i < e.Gesendet.Count; i++)
        {
            var t = new TextBlock { Text = "✓ " + e.Gesendet[i].Taetigkeit, FontSize = 13, TextWrapping = TextWrapping.Wrap, Margin = new(0, 0, 0, 6) };
            t.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorSecondaryBrush");
            Schritte.Children.Add(t);
        }
        var stand = e.Gesendet.Count == 0 ? L("Überlegt …", "Thinking …") : L("Wertet aus …", "Evaluating …");
        if (LaeuftText.Text != stand) LaeuftText.Text = stand;

        Meldung.Text = e.Zustand switch
        {
            FragenZustand.Fehler => e.Fehler,
            FragenZustand.Abgebrochen => L("Abgebrochen.", "Stopped."),
            FragenZustand.Fertig when e.Grenze => L("Die Obergrenze für diese Frage ist erreicht.", "The limit for this question has been reached."),
            FragenZustand.Fertig when e.Abgeschnitten => L("Die Antwort wurde abgeschnitten.", "The answer was cut off."),
            _ => "",
        };
        MeldungZeile.Visibility = Wenn(Meldung.Text != "");
        WarnSymbol.Visibility = Wenn(e.Zustand == FragenZustand.Fehler);
        WeiterKnopf.Content = e.Zustand == FragenZustand.Fehler ? L("Nochmals versuchen", "Try Again") : L("Weitersuchen", "Keep Searching");
        WeiterKnopf.Visibility = Wenn(letzter && (e.Zustand == FragenZustand.Fehler || e is { Zustand: FragenZustand.Fertig, Grenze: true }));

        if (laeuft) return;
        if (zeilen.Count == 0) BelegeBauen();
        Fuss.Visibility = Visibility.Visible;
        KopierKnopf.Visibility = Wenn(e.Antwort != "");
        var n = e.Gesendet.Sum(g => (long)g.Text.Length);
        GesendetKnopf.Content = n == 0 ? L("Gesendet: nur die Frage", "Sent: only the question")
            : L($"Gesendeter Text ({Zahl(n)} Zeichen)", $"Sent text ({Zahl(n)} characters)");
    }

    // Belege

    private void BelegeBauen()
    {
        foreach (var (b, i) in Eintrag.Belege.Select((b, i) => (b, i)))
        {
            var titel = string.IsNullOrEmpty(b.Titel) ? b.AppName ?? "–" : b.Titel;
            var zeit = BildFormat.Zeitpunkt(b.Zeit);
            var nummer = new TextBlock { Text = $"{i + 1}", FontSize = 12, FontWeight = FontWeights.SemiBold, MinWidth = 18, VerticalAlignment = VerticalAlignment.Center };
            nummer.SetResourceReference(TextBlock.ForegroundProperty, "AccentTextFillColorPrimaryBrush");
            var bild = new BildMiniatur { FrameId = b.Id, Width = 60, Height = 38, CornerRadius = new(4), BorderThickness = new(1), Margin = new(4, 0, 10, 0) };
            bild.SetResourceReference(Border.BorderBrushProperty, "ControlStrokeColorDefaultBrush");
            var oben = new TextBlock { Text = titel, FontSize = 13, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis };
            var unten = new TextBlock { Text = string.IsNullOrEmpty(b.Titel) || b.AppName is null ? zeit : $"{b.AppName} · {zeit}", FontSize = 12, TextTrimming = TextTrimming.CharacterEllipsis };
            unten.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorSecondaryBrush");
            var inhalt = new DockPanel();
            DockPanel.SetDock(nummer, Dock.Left);
            DockPanel.SetDock(bild, Dock.Left);
            inhalt.Children.Add(nummer);
            inhalt.Children.Add(bild);
            inhalt.Children.Add(new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { oben, unten } });
            var knopf = new Button
            {
                Style = (Style)FindResource("BelegKnopf"), Content = inhalt,
                ToolTip = L("Doppelklick zeigt das Bild in der Zeitleiste", "Double-click shows the image in the timeline"),
            };
            AutomationProperties.SetName(knopf, L($"Beleg {i + 1}: {titel}, {zeit}", $"Source {i + 1}: {titel}, {zeit}"));
            knopf.Click += (_, _) => Gewaehlt?.Invoke(b, false);
            knopf.MouseDoubleClick += (_, _) => Gewaehlt?.Invoke(b, true);
            zeilen[b.Id] = knopf;
            BelegListe.Children.Add(knopf);
        }
    }

    public void Markieren(long? id)
    {
        foreach (var (i, k) in zeilen) k.Tag = i == id ? "gewaehlt" : null;
    }

    // Fuss

    private void GesendetGeklickt(object s, RoutedEventArgs e)
    {
        // Erst beim Öffnen bauen, es können 80'000 Zeichen sein. Nummer 0 ist der Hinweis
        for (var i = GesendetListe.Children.Count - 1; i < Eintrag.Gesendet.Count; i++)
        {
            var g = Eintrag.Gesendet[i];
            var feld = new TextBox
            {
                Text = g.Text, IsReadOnly = true, TextWrapping = TextWrapping.Wrap, MaxHeight = 220, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                FontFamily = new FontFamily("Cascadia Mono, Consolas"), FontSize = 12,
            };
            AutomationProperties.SetName(feld, g.Taetigkeit);
            var teil = new StackPanel { Margin = new(0, 10, 0, 0) };
            teil.Children.Add(new TextBlock { Text = g.Taetigkeit, FontSize = 12, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, Margin = new(0, 0, 0, 4) });
            teil.Children.Add(feld);
            GesendetListe.Children.Add(teil);
        }
        GesendetListe.Visibility = Wenn(GesendetKnopf.IsChecked == true);
    }

    /// <summary>Antwort ohne Link-Adressen, die Belege als Liste darunter.</summary>
    private void KopierenGeklickt(object s, RoutedEventArgs e)
    {
        var text = Regex.Replace(Eintrag.Antwort, $@"\]\({KiVerweise.Schema}:[0-9]+\)", "]").Replace('\u00a0', ' ');
        if (Eintrag.Belege.Count > 0)
            text += "\n\n" + string.Join("\n", Eintrag.Belege.Select((b, i) => $"[{i + 1}] "
                + string.Join(" · ", new[] { b.Titel, b.AppName, BildFormat.Zeitpunkt(b.Zeit) }.Where(t => !string.IsNullOrEmpty(t)))));
        BildAktionen.TextKopieren(text.ReplaceLineEndings());
    }

    private void WeiterGeklickt(object s, RoutedEventArgs e) => Weiter?.Invoke();

    /// <summary>Das Textfeld verschluckt das Mausrad, gescrollt werden soll aber das Gespräch.</summary>
    private void AntwortRad(object s, MouseWheelEventArgs e)
    {
        if (e.Handled) return;
        e.Handled = true;
        RaiseEvent(new MouseWheelEventArgs(e.MouseDevice, e.Timestamp, e.Delta) { RoutedEvent = MouseWheelEvent, Source = this });
    }
}
