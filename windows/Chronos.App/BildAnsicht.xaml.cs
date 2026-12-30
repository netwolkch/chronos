// BildAnsicht.xaml.cs – ein Bild gross: laden, Fundstellen hervorheben, Text markieren, kopieren, sichern
// Kontext: Benutzerkontext. Gemeinsam für Suche, Zeitleiste und Fragen. Bild und Text wechseln immer zusammen, damit
// Markierungen nie zu einem anderen Bild gehören. Bis das neue da ist, bleibt das alte stehen.

using System.Diagnostics;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Chronos.Kern;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public partial class BildAnsicht : UserControl
{
    private readonly DispatcherTimer nochmals = new() { Interval = TimeSpan.FromSeconds(3) };
    private CancellationTokenSource abbruch = new();
    private IReadOnlyList<string> hervorheben = [];
    private Func<IEnumerable<long>>? nachbarn;
    private long? gewaehlt;
    private bool laedt;

    /// <summary>Text und Angaben zum gezeigten Bild.</summary>
    public FrameDetail? Detail { get; private set; }
    /// <summary>Das gezeigte Bild, null solange es nicht lesbar ist.</summary>
    public BitmapSource? Quelle { get; private set; }
    /// <summary>Das Bild ist noch nicht lesbar, wird es aber gleich. Die Ansicht versucht es selbst wieder.</summary>
    public bool KommtNoch { get; private set; }
    public bool HatMarkierung => Flaeche.HatMarkierung;
    /// <summary>Bild, Text oder Markierung hat gewechselt.</summary>
    public event Action? Geaendert;

    public BildAnsicht()
    {
        InitializeComponent();
        Flaeche.Geaendert += () =>
        {
            ZoomKnopf.Visibility = Flaeche.IstGezoomt ? Visibility.Visible : Visibility.Collapsed;
            ZoomKnopf.Content = Flaeche.Vergroesserung.ToString("P0", Kultur);
            Geaendert?.Invoke();
        };
        nochmals.Tick += (_, _) => { if (!laedt && gewaehlt is { } id) Laden(id, still: true); };
        IsVisibleChanged += (_, _) => TimerStellen();
        CommandBindings.Add(new CommandBinding(ApplicationCommands.Copy, (_, _) => TextKopieren(), (_, e) => e.CanExecute = HatMarkierung));
        CommandBindings.Add(new CommandBinding(ApplicationCommands.SelectAll, (_, _) => Flaeche.AllesMarkieren(), (_, e) => e.CanExecute = HatText));
        Leeren();
    }

    private bool HatText => Quelle is not null && Detail is { Ocr.Boxen.Count: > 0 };

    /// <param name="hervorheben">Suchbegriffe, klein geschrieben wie Suchanfrage.Hervorheben.</param>
    /// <param name="nachbarn">Bilder, die danach vorgeladen werden, die wahrscheinlichsten zuerst.</param>
    public void Zeigen(long id, IReadOnlyList<string>? hervorheben = null, Func<IEnumerable<long>>? nachbarn = null)
    {
        this.hervorheben = hervorheben ?? [];
        this.nachbarn = nachbarn;
        gewaehlt = id;
        Laden(id, still: false);
    }

    /// <summary>Zeigt kein Bild, sondern den Text (Standard: „Kein Bild gewählt“, leer = nichts).</summary>
    public void Leeren(string? text = null)
    {
        abbruch.Cancel();
        gewaehlt = null;
        laedt = false;
        Fertig(null, null, text ?? L("Kein Bild gewählt", "No image selected"), "\uE8B9");
    }

    public void Einpassen() => Flaeche.Einpassen();
    public void MarkierungAufheben() => Flaeche.MarkierungAufheben();

    /// <summary>Kopiert die Markierung, ohne Markierung den ganzen Text.</summary>
    public void TextKopieren()
    {
        var text = HatMarkierung ? Flaeche.MarkierterText : Detail?.Ocr.Text;
        if (!string.IsNullOrEmpty(text)) BildAktionen.TextKopieren(text);
    }

    public void BildKopieren() { if (Quelle is { } b) BildAktionen.Kopieren(b); }
    public void Sichern() { if (Quelle is { } b && Detail is { } d) BildAktionen.Sichern(b, d.Info, Window.GetWindow(this)); }

    /// <param name="still">Wiederholter Versuch: Hinweis und Bild bleiben, bis es klappt.</param>
    private async void Laden(long id, bool still)
    {
        abbruch.Cancel();
        var ct = (abbruch = new()).Token;
        laedt = true;
        nochmals.Stop();
        if (!still) BalkenSpaeter(ct);
        FrameDetail? detail = null;
        BitmapSource? bild = null;
        try
        {
            // Beim schnellen Spulen nicht jedes Bild dazwischen holen
            if (!still && BildDekoder.ImSpeicher(id) is null) await Task.Delay(40, ct);
            detail = await Task.Run(() => Daten.Leser?.Detail(id), ct);
            ct.ThrowIfCancellationRequested();
            if (detail is not null) bild = await BildDekoder.Laden(detail.Info, Vorrang.Gross, ct);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { return; }
        catch (Exception e) { Debug.WriteLine(e); } // Grund ist hier unwichtig, der Hinweis folgt aus dem Alter des Bilds
        if (ct.IsCancellationRequested) return;
        laedt = false;
        var kommt = bild is null && detail?.Info.WirdNochGeschrieben(Zeit.Jetzt) == true;
        // Nichts Neues: Markierung und Zoom in Ruhe lassen
        if (still && bild is not null && ReferenceEquals(bild, Quelle) && detail?.OcrStatus == Detail?.OcrStatus) { TimerStellen(); return; }
        if (bild is not null) Fertig(detail, bild);
        else if (detail is null) Fertig(null, null, L("Bild nicht mehr vorhanden", "Image no longer exists"), "\uE7BA");
        else if (kommt) Fertig(detail, null, L("Bild wird noch geschrieben", "Image is still being written"), "\uE823");
        else Fertig(detail, null, L("Bild nicht lesbar (Video fehlt?)", "Image not readable (video missing?)"), "\uE7BA");
        if (nachbarn is not null && !still) Vorladen([.. nachbarn()], ct);
    }

    private void Fertig(FrameDetail? detail, BitmapSource? bild, string? meldung = null, string symbol = "")
    {
        (Detail, Quelle) = (detail, bild);
        KommtNoch = bild is null && detail?.Info.WirdNochGeschrieben(Zeit.Jetzt) == true;
        BalkenZeigen(false);
        Meldung.Visibility = string.IsNullOrEmpty(meldung) ? Visibility.Collapsed : Visibility.Visible;
        (MeldungText.Text, MeldungSymbol.Text) = (meldung ?? "", symbol);
        AutomationProperties.SetName(Flaeche, detail is null ? L("Bild", "Image")
            : L("Bild: ", "Image: ") + string.Join(", ", new[] { detail.Info.AppName, detail.Info.Titel, BildFormat.Zeitpunkt(detail.Info.Zeit) }.Where(s => !string.IsNullOrEmpty(s))));
        Flaeche.Setzen(bild, detail?.Ocr.Boxen ?? [], hervorheben); // löst Geaendert aus
        TimerStellen();
    }

    /// <summary>Weiter versuchen, solange Bild oder Text noch kommen und jemand hinschaut.</summary>
    private void TimerStellen()
    {
        var offen = KommtNoch || (Detail is { OcrStatus: 0 } d && d.Info.WirdNochGeschrieben(Zeit.Jetzt));
        if (offen && IsVisible && !laedt) nochmals.Start(); else nochmals.Stop();
    }

    private static async void Vorladen(long[] ids, CancellationToken ct)
    {
        foreach (var id in ids)
        {
            try
            {
                if (BildDekoder.ImSpeicher(id) is null && await Task.Run(() => Daten.Leser?.Detail(id), ct) is { } d)
                    await BildDekoder.Laden(d.Info, Vorrang.Vorladen, ct);
            }
            catch (Exception e) { Debug.WriteLine(e); if (ct.IsCancellationRequested) return; } // Vorladen darf scheitern
        }
    }

    /// <summary>Erst nach kurzer Zeit, sonst flackert der Balken beim Blättern.</summary>
    private async void BalkenSpaeter(CancellationToken ct)
    {
        try { await Task.Delay(250, ct); } catch (OperationCanceledException) { return; }
        if (laedt && !ct.IsCancellationRequested) BalkenZeigen(true);
    }

    private void BalkenZeigen(bool an)
    {
        Balken.Visibility = an ? Visibility.Visible : Visibility.Collapsed;
        Balken.IsIndeterminate = an; // Die Animation läuft sonst auch unsichtbar weiter
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.Handled) return;
        if (e.Key == Key.Escape && HatMarkierung) { MarkierungAufheben(); e.Handled = true; }
        else if (e.Key is Key.D0 or Key.NumPad0 && Keyboard.Modifiers == ModifierKeys.Control && Flaeche.IstGezoomt) { Einpassen(); e.Handled = true; }
    }

    private void MenueGeoeffnet(object s, RoutedEventArgs e)
    {
        MenueText.Header = HatMarkierung ? L("Markierten Text kopieren", "Copy selected text") : L("Ganzen Text kopieren", "Copy all text");
        MenueText.IsEnabled = MenueAlles.IsEnabled = HatText;
        MenueBild.IsEnabled = MenueSichern.IsEnabled = Quelle is not null;
    }

    private void TextGeklickt(object s, RoutedEventArgs e) => TextKopieren();
    private void AllesGeklickt(object s, RoutedEventArgs e) => Flaeche.AllesMarkieren();
    private void BildGeklickt(object s, RoutedEventArgs e) => BildKopieren();
    private void SichernGeklickt(object s, RoutedEventArgs e) => Sichern();
    private void ZoomGeklickt(object s, RoutedEventArgs e) { Einpassen(); Flaeche.Focus(); }
}
