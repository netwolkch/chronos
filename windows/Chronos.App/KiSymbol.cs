// KiSymbol.cs – Funkeln als Zeichen für die KI, wie „sparkles“ auf dem Mac
// Kontext: Benutzerkontext. Selbst gezeichnet, weil die Symbolschrift von Windows keines hat. Nimmt die Schriftfarbe der Umgebung an.

using System.Windows;
using System.Windows.Documents;
using System.Windows.Media;

namespace Chronos.App;

public sealed class KiSymbol : FrameworkElement
{
    public static readonly DependencyProperty ForegroundProperty = TextElement.ForegroundProperty.AddOwner(typeof(KiSymbol),
        new FrameworkPropertyMetadata(Brushes.Black, FrameworkPropertyMetadataOptions.Inherits | FrameworkPropertyMetadataOptions.AffectsRender));

    /// <summary>Ein grosser und zwei kleine Sterne im Feld 16 × 16.</summary>
    private static readonly Geometry Sterne = Zeichnen((9.5, 9.5, 6), (3.5, 4.5, 2.8), (8, 1.9, 1.9));

    public Brush Foreground { get => (Brush)GetValue(ForegroundProperty); set => SetValue(ForegroundProperty, value); }

    public KiSymbol()
    {
        (Width, Height) = (16, 16);
        VerticalAlignment = VerticalAlignment.Center;
    }

    protected override void OnRender(DrawingContext dc)
    {
        dc.PushTransform(new ScaleTransform(ActualWidth / 16, ActualHeight / 16));
        dc.DrawGeometry(Foreground, null, Sterne);
        dc.Pop();
    }

    private static StreamGeometry Zeichnen(params (double X, double Y, double R)[] sterne)
    {
        var form = new StreamGeometry();
        using (var g = form.Open())
            foreach (var (x, y, r) in sterne)
            {
                var k = r * 0.18; // je kleiner, desto spitzer
                g.BeginFigure(new(x, y - r), isFilled: true, isClosed: true);
                g.QuadraticBezierTo(new(x + k, y - k), new(x + r, y), true, false);
                g.QuadraticBezierTo(new(x + k, y + k), new(x, y + r), true, false);
                g.QuadraticBezierTo(new(x - k, y + k), new(x - r, y), true, false);
                g.QuadraticBezierTo(new(x - k, y - k), new(x, y - r), true, false);
            }
        form.Freeze();
        return form;
    }
}
