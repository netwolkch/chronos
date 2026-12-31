// ZeitleisteStrahl.cs – der Balken der Zeitleiste: Abschnitte in App-Farben, App-Symbole, Lücken, Uhrzeiten, Abspielkopf
// Kontext: Benutzerkontext. Die Abschnitte werden nur neu gezeichnet, wenn sie oder der Ausschnitt wechseln. Abspielkopf und
// Mausstrich liegen in einer eigenen Ebene, damit Spulen auch mit 20'000 Bildern pro Tag flüssig bleibt.

using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Automation.Provider;
using System.Windows.Input;
using System.Windows.Media;
using Chronos.Kern;

namespace Chronos.App;

public sealed class ZeitleisteStrahl : FrameworkElement
{
    private const double BalkenOben = 5, SkalaHoehe = 21, SymbolGroesse = 16, SymbolReihe = 22;

    private static readonly DependencyProperty GrundProperty = Pinsel("Grund"), SchriftProperty = Pinsel("Schrift");
    private static DependencyProperty Pinsel(string name) => DependencyProperty.Register(name, typeof(Brush), typeof(ZeitleisteStrahl),
        new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender));

    private readonly DrawingVisual zeiger = new();
    private IReadOnlyList<AppAbschnitt> abschnitte = [];
    private ZeitSicht sicht;
    private double? aktuell, maus;
    private readonly HashSet<string> gesucht = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>Geklickt oder gezogen: gewünschte Zeit.</summary>
    public event Action<double>? Gewaehlt;
    /// <summary>Zeit und waagrechte Stelle unter der Maus, null, wenn sie weg ist.</summary>
    public event Action<(double Zeit, double X)?>? Ueberfahren;
    /// <summary>Faktor (unter 1 = mehr Details) und Zeit, die an ihrer Stelle bleibt.</summary>
    public event Action<double, double>? Gezoomt;
    /// <summary>Ausschnitt verschieben, in Sekunden.</summary>
    public event Action<double>? Verschoben;

    /// <summary>Für die Sprachausgabe: Stelle und Anzahl Bilder, und wie man eine wählt.</summary>
    public (int Index, int Anzahl) Stelle { get; set; }
    public Action<int>? StelleWaehlen { get; set; }

    public ZeitleisteStrahl()
    {
        Focusable = true;
        AddVisualChild(zeiger);
        RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.HighQuality);
        SetResourceReference(GrundProperty, "ControlFillColorSecondaryBrush");
        SetResourceReference(SchriftProperty, "TextFillColorSecondaryBrush");
    }

    protected override int VisualChildrenCount => 1;
    protected override Visual GetVisualChild(int index) => index == 0 ? zeiger : throw new ArgumentOutOfRangeException(nameof(index));

    private Brush Schrift => GetValue(SchriftProperty) as Brush ?? Brushes.Gray;
    private double BalkenHoehe => Math.Max(8, ActualHeight - BalkenOben - SymbolReihe - SkalaHoehe);

    public void Setzen(IReadOnlyList<AppAbschnitt> neu, ZeitSicht neueSicht)
    {
        if (ReferenceEquals(neu, abschnitte) && neueSicht == sicht) return;
        (abschnitte, sicht) = (neu, neueSicht);
        InvalidateVisual();
        ZeigerZeichnen();
    }

    private IReadOnlyList<double> lesezeichen = [];
    /// <summary>Zeiten der Lesezeichen auf diesem Bildschirm.</summary>
    public IReadOnlyList<double> Lesezeichen
    {
        get => lesezeichen;
        set { if (!value.SequenceEqual(lesezeichen)) { lesezeichen = value; InvalidateVisual(); } }
    }

    public double? Aktuell
    {
        get => aktuell;
        set { if (aktuell != value) { aktuell = value; ZeigerZeichnen(); } }
    }

    protected override void OnRender(DrawingContext dc)
    {
        var (breite, hoehe) = (ActualWidth, BalkenHoehe);
        // Ganze Fläche für die Maus
        dc.DrawRectangle(Brushes.Transparent, null, new Rect(RenderSize));
        dc.DrawRoundedRectangle(GetValue(GrundProperty) as Brush, null, new Rect(0, BalkenOben, breite, hoehe), 6, 6);
        if (sicht.Breite <= 0 || breite <= 0) return;

        var dpi = VisualTreeHelper.GetDpi(this);
        double Runden(double x) => Math.Round(x * dpi.DpiScaleX) / dpi.DpiScaleX;
        var dunkel = AppFarben.IstDunkel(Schrift);
        var rechts = -1.0;
        var (sichtbar, spannen) = (new List<AppAbschnitt>(), new List<(double, double)>());
        for (var i = Zeitstrahl.ErsterAb(abschnitte, sicht.Von); i < abschnitte.Count && abschnitte[i].Von <= sicht.Bis; i++)
        {
            var a = abschnitte[i];
            var x0 = Runden(Math.Max(0, sicht.X(a.Von, breite)));
            var x1 = Runden(Math.Min(breite, sicht.X(a.Bis, breite)));
            sichtbar.Add(a);
            spannen.Add((x0, x1));
            // Schmaler als ein Pixel und schon überdeckt: Mehr Rechtecke als Pixel gibt es so nie
            if (x1 <= rechts) continue;
            x0 = Math.Max(x0, rechts);
            var b = Math.Max(1.5, x1 - x0);
            rechts = x0 + b;
            // Feine Fuge, sobald Platz dafür ist
            var r = new Rect(x0, BalkenOben, b > 5 ? b - 1.5 : b, hoehe);
            var rund = Math.Min(5, r.Width / 3);
            dc.DrawRoundedRectangle(AppFarben.Pinsel(a.Schluessel, dunkel), null, r, rund, rund);
        }

        // App-Symbole unter ihrem Abschnitt, so viele wie Platz haben
        foreach (var (i, mitte) in Zeitstrahl.Symbolreihe(spannen, breite, SymbolGroesse))
            dc.DrawImage(Symbol(sichtbar[i]), new Rect(Runden(mitte - SymbolGroesse / 2), BalkenOben + hoehe + 6, SymbolGroesse, SymbolGroesse));

        // Lesezeichen als Bändel. Nicht in Beere: Die Farbe gehört der gewählten Stelle
        var rand = new Pen(dunkel ? Brushes.Black : Brushes.White, 2.5) { LineJoin = PenLineJoin.Round };
        foreach (var t in lesezeichen.Where(t => t >= sicht.Von && t <= sicht.Bis))
        {
            var x = sicht.X(t, breite);
            var band = new StreamGeometry();
            using (var g = band.Open())
            {
                g.BeginFigure(new Point(x - 4.5, 1), isFilled: true, isClosed: true);
                g.PolyLineTo([new(x + 4.5, 1), new(x + 4.5, 15), new(x, 11), new(x - 4.5, 15)], isStroked: true, isSmoothJoin: false);
            }
            dc.DrawGeometry(null, rand, band);
            dc.DrawGeometry(dunkel ? Brushes.White : Brushes.Black, null, band);
        }

        var skala = BalkenOben + hoehe + SymbolReihe;
        var schrift = new Typeface(SystemFonts.MessageFontFamily, FontStyles.Normal, FontWeights.Normal, FontStretches.Normal);
        foreach (var t in Zeitstrahl.Marken(sicht, breite))
        {
            var x = sicht.X(t, breite);
            dc.DrawRectangle(Schrift, null, new Rect(Runden(x), skala, 1 / dpi.DpiScaleX, 3));
            if (x < 16 || x > breite - 16) continue;
            var text = new FormattedText(BildFormat.Uhr(t), Texte.Kultur, FlowDirection.LeftToRight, schrift, 11, Schrift, dpi.PixelsPerDip);
            dc.DrawText(text, new Point(x - text.Width / 2, skala + 4));
        }
    }

    /// <summary>Das echte Symbol, wenn es schon da ist. Sonst der Buchstabe, und neu zeichnen, sobald es gefunden ist.</summary>
    private ImageSource Symbol(AppAbschnitt a)
    {
        if (!string.IsNullOrEmpty(a.Programm))
        {
            var suche = AppSymbole.Suchen(a.Programm);
            if (suche is { IsCompletedSuccessfully: true, Result: { } da }) return da;
            if (!suche.IsCompleted && gesucht.Add(a.Programm)) NeuZeichnenNach(suche);
        }
        return AppSymbole.Buchstabe(a.Programm, a.AppName);
    }

    private async void NeuZeichnenNach(Task<ImageSource?> suche)
    {
        try { if (await suche is not null) InvalidateVisual(); }
        catch (Exception e) { System.Diagnostics.Debug.WriteLine(e); } // dann bleibt der Buchstabe
    }

    protected override void OnRenderSizeChanged(SizeChangedInfo i) { base.OnRenderSizeChanged(i); ZeigerZeichnen(); }
    protected override void OnDpiChanged(DpiScale alt, DpiScale neu) { base.OnDpiChanged(alt, neu); InvalidateVisual(); }

    private void ZeigerZeichnen()
    {
        using var dc = zeiger.RenderOpen();
        if (sicht.Breite <= 0 || ActualWidth <= 0) return;
        if (maus is { } m) dc.DrawRectangle(Schrift, null, new Rect(sicht.X(m, ActualWidth) - 0.5, BalkenOben, 1, BalkenHoehe));
        if (aktuell is not { } a || a < sicht.Von || a > sicht.Bis) return;
        // Beere mit hellem Rand, damit er auf jeder App-Farbe sichtbar ist
        var r = new Rect(sicht.X(a, ActualWidth) - 2, 0, 4, BalkenHoehe + 2 * BalkenOben);
        dc.DrawRoundedRectangle(Brushes.White, null, Rect.Inflate(r, 1.5, 0), 3.5, 3.5);
        dc.DrawRoundedRectangle(TryFindResource("Beere") as Brush ?? Brushes.DeepPink, null, Rect.Inflate(r, 0, -1.5), 2, 2);
    }

    // Maus

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        base.OnMouseLeftButtonDown(e);
        Focus();
        CaptureMouse();
        Gewaehlt?.Invoke(sicht.Zeit(e.GetPosition(this).X, ActualWidth));
        e.Handled = true;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        var x = Math.Clamp(e.GetPosition(this).X, 0, Math.Max(0, ActualWidth));
        maus = sicht.Zeit(x, ActualWidth);
        ZeigerZeichnen();
        if (IsMouseCaptured) Gewaehlt?.Invoke(maus.Value);
        Ueberfahren?.Invoke((maus.Value, x));
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e) { base.OnMouseLeftButtonUp(e); ReleaseMouseCapture(); }
    protected override void OnMouseLeave(MouseEventArgs e) { base.OnMouseLeave(e); MausWeg(); }
    protected override void OnLostMouseCapture(MouseEventArgs e) { base.OnLostMouseCapture(e); if (!IsMouseOver) MausWeg(); }

    private void MausWeg()
    {
        maus = null;
        ZeigerZeichnen();
        Ueberfahren?.Invoke(null);
    }

    protected override void OnMouseWheel(MouseWheelEventArgs e)
    {
        base.OnMouseWheel(e);
        var rasten = e.Delta / 120.0;
        if (Keyboard.Modifiers.HasFlag(ModifierKeys.Control)) Gezoomt?.Invoke(Math.Pow(0.8, rasten), sicht.Zeit(e.GetPosition(this).X, ActualWidth));
        else Verschoben?.Invoke(-rasten * sicht.Breite * 0.1);
        e.Handled = true;
    }

    // Sprachausgabe: ein Schieberegler über die Bilder des Tages

    protected override AutomationPeer OnCreateAutomationPeer() => new Peer(this);

    private sealed class Peer(ZeitleisteStrahl s) : FrameworkElementAutomationPeer(s), IRangeValueProvider
    {
        protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Slider;
        protected override string GetClassNameCore() => nameof(ZeitleisteStrahl);
        public override object? GetPattern(PatternInterface p) => p == PatternInterface.RangeValue ? this : base.GetPattern(p);
        public bool IsReadOnly => s.StelleWaehlen is null;
        public double Minimum => 0;
        public double Maximum => Math.Max(0, s.Stelle.Anzahl - 1);
        public double SmallChange => 1;
        public double LargeChange => 10;
        public double Value => Math.Max(0, s.Stelle.Index);
        public void SetValue(double wert)
        {
            if (s.StelleWaehlen is null) throw new ElementNotEnabledException();
            s.StelleWaehlen((int)Math.Clamp(wert, Minimum, Maximum));
        }
    }
}
