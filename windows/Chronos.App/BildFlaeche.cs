// BildFlaeche.cs – zeichnet ein Bild mit Fundstellen und markierbarem Text, mit Zoom und Verschieben
// Kontext: Benutzerkontext. Die Boxen (docs/boxes.md) sind ganze Zeilen, normalisiert, Ursprung unten links.
//   Ziehen: Zeilen markieren · Ctrl+Mausrad oder Doppelklick: Zoom · Mausrad oder mittlere Taste: verschieben

using System.Windows;
using System.Windows.Automation.Peers;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Chronos.Kern;

namespace Chronos.App;

public sealed class BildFlaeche : FrameworkElement
{
    private BitmapSource? bild;
    private IReadOnlyList<TextBox> boxen = [];
    private List<Rect> fundstellen = [];
    private readonly SortedSet<int> markiert = [];
    private Bildlage lage;
    private Point? ziehenAb, schiebenAb;
    private Rect? rahmen;

    /// <summary>Markierung oder Zoom hat gewechselt.</summary>
    public event Action? Geaendert;

    public BildFlaeche()
    {
        Focusable = true;
        ClipToBounds = true;
        FocusVisualStyle = null; // Ein Rahmen um das ganze Bild stört, der Fokus hat hier keine Position
        RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.HighQuality);
    }

    public bool HatMarkierung => markiert.Count > 0;
    public bool IstGezoomt => lage.Zoom > 1;
    /// <summary>Bildpixel zu Bildschirmpixel, 1 = Originalgrösse.</summary>
    public double Vergroesserung => lage.Massstab * VisualTreeHelper.GetDpi(this).DpiScaleX;

    public string MarkierterText => new OcrErgebnis([.. markiert.Select(i => boxen[i])]).Text;

    public void Setzen(BitmapSource? neu, IReadOnlyList<TextBox> neueBoxen, IReadOnlyList<string> hervorheben)
    {
        // Beim Blättern in gleich grossen Bildern bleibt der Ausschnitt stehen
        if (neu is null || neu.PixelWidth != bild?.PixelWidth || neu.PixelHeight != bild.PixelHeight)
            lage = new Bildlage(neu?.PixelWidth ?? 0, neu?.PixelHeight ?? 0, ActualWidth, ActualHeight);
        bild = neu;
        boxen = neueBoxen;
        markiert.Clear();
        rahmen = null;
        ziehenAb = null;
        var begriffe = hervorheben.Count == 0 ? [] : Textfund.Begriffe(boxen, hervorheben);
        fundstellen = begriffe.Count == 0 ? [] : [.. boxen.SelectMany(b => Textfund.Bereiche(b.T, begriffe)
            .Select(f => new Rect(b.X + b.W * f.Von, 1 - b.Y - b.H, b.W * (f.Bis - f.Von), b.H)))];
        Neu();
    }

    public void AllesMarkieren()
    {
        markiert.UnionWith(Enumerable.Range(0, boxen.Count));
        Neu();
    }

    public void MarkierungAufheben()
    {
        if (markiert.Count == 0) return;
        markiert.Clear();
        Neu();
    }

    public void Einpassen() { lage = lage with { Zoom = 1 }; Neu(); }

    private void Neu() { InvalidateVisual(); Geaendert?.Invoke(); }

    protected override void OnRenderSizeChanged(SizeChangedInfo i)
    {
        lage = lage with { Breite = ActualWidth, Hoehe = ActualHeight };
        base.OnRenderSizeChanged(i);
        Neu();
    }

    /// <summary>Normalisiert mit Ursprung oben links → Punkte in der Fläche.</summary>
    private Rect Punkte(double x, double y, double b, double h) => new(lage.X + x * lage.B, lage.Y + y * lage.H, Math.Max(0, b * lage.B), Math.Max(0, h * lage.H));
    private Rect Punkte(TextBox t) => Punkte(t.X, 1 - t.Y - t.H, t.W, t.H);

    protected override void OnRender(DrawingContext dc)
    {
        // Durchsichtig, aber da: sonst kommen neben dem Bild keine Mausereignisse an
        dc.DrawRectangle(Brushes.Transparent, null, new Rect(RenderSize));
        if (bild is null) return;
        dc.DrawImage(bild, new Rect(lage.X, lage.Y, lage.B, lage.H));

        dc.PushOpacity(0.32);
        foreach (var i in markiert)
        {
            var r = Punkte(boxen[i]);
            r.Inflate(2, 1);
            dc.DrawRectangle(SystemColors.HighlightBrush, null, r);
        }
        dc.Pop();

        var beere = TryFindResource("Beere") as Brush ?? Brushes.DeepPink;
        void Betonen(Rect r, double deckkraft, double linie, double rund)
        {
            dc.PushOpacity(deckkraft);
            dc.DrawRoundedRectangle(beere, null, r, rund, rund);
            dc.Pop();
            dc.DrawRoundedRectangle(null, new Pen(beere, linie), r, rund, rund);
        }
        foreach (var f in fundstellen)
        {
            var r = Punkte(f.X, f.Y, f.Width, f.Height);
            r.Width = Math.Max(4, r.Width);
            r.Inflate(2, 2);
            Betonen(r, 0.28, 1.5, 2);
        }
        if (rahmen is { } z) Betonen(z, 0.08, 1, 0);
    }

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        base.OnMouseLeftButtonDown(e);
        Focus();
        e.Handled = true;
        if (bild is null) return;
        var p = e.GetPosition(this);
        if (e.ClickCount == 2)
        {
            // Hin zur Originalgrösse, mindestens doppelt, und zurück
            var original = 1 / (VisualTreeHelper.GetDpi(this).DpiScaleX * Math.Max(1e-6, lage.Einpassen));
            ZoomSetzen(IstGezoomt ? 1 : Math.Max(2, original), p);
            return;
        }
        ziehenAb = p;
        CaptureMouse();
    }

    protected override void OnMouseDown(MouseButtonEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.ChangedButton != MouseButton.Middle || !IstGezoomt) return;
        schiebenAb = e.GetPosition(this);
        Cursor = Cursors.SizeAll;
        CaptureMouse();
        e.Handled = true;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        var p = e.GetPosition(this);
        if (schiebenAb is { } s)
        {
            lage = lage.Verschoben(p.X - s.X, p.Y - s.Y);
            schiebenAb = p;
            InvalidateVisual();
        }
        else if (ziehenAb is { } a)
        {
            if (rahmen is null && (p - a).Length < 4) return;
            var r = new Rect(a, p);
            rahmen = r;
            markiert.Clear();
            for (var i = 0; i < boxen.Count; i++) if (Punkte(boxen[i]).IntersectsWith(r)) markiert.Add(i);
            Neu();
        }
        else Cursor = bild is not null && boxen.Any(b => Punkte(b).Contains(p)) ? Cursors.IBeam : null;
    }

    protected override void OnMouseUp(MouseButtonEventArgs e)
    {
        base.OnMouseUp(e);
        if (e.ChangedButton == MouseButton.Left && ziehenAb is not null)
        {
            if (rahmen is null) MarkierungAufheben();
            ReleaseMouseCapture();
        }
        else if (e.ChangedButton == MouseButton.Middle && schiebenAb is not null) ReleaseMouseCapture();
    }

    protected override void OnLostMouseCapture(MouseEventArgs e)
    {
        base.OnLostMouseCapture(e);
        (ziehenAb, schiebenAb, rahmen, Cursor) = (null, null, null, null);
        InvalidateVisual();
    }

    protected override void OnMouseWheel(MouseWheelEventArgs e)
    {
        base.OnMouseWheel(e);
        if (bild is null) return;
        if (Keyboard.Modifiers.HasFlag(ModifierKeys.Control)) ZoomSetzen(lage.Zoom * Math.Pow(1.25, e.Delta / 120.0), e.GetPosition(this));
        else if (IstGezoomt)
        {
            var quer = Keyboard.Modifiers.HasFlag(ModifierKeys.Shift);
            lage = lage.Verschoben(quer ? e.Delta : 0, quer ? 0 : e.Delta);
            InvalidateVisual();
        }
        else return;
        e.Handled = true;
    }

    private void ZoomSetzen(double zoom, Point p)
    {
        // Knapp über 1 rastet ein, sonst bliebe das Bild kaum sichtbar vergrössert
        lage = lage.ZoomAuf(zoom < 1.05 ? 1 : zoom, p.X, p.Y);
        Neu();
    }

    protected override AutomationPeer OnCreateAutomationPeer() => new Peer(this);

    private sealed class Peer(BildFlaeche f) : FrameworkElementAutomationPeer(f)
    {
        protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Image;
        protected override string GetClassNameCore() => nameof(BildFlaeche);
    }
}
