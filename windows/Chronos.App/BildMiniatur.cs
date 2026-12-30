// BildMiniatur.cs – kleines Bild einer Aufnahme für Trefferliste und Vorschau der Zeitleiste
// Kontext: Benutzerkontext. Lädt erst, wenn es sichtbar wird, und bricht ab, wenn es verschwindet.

using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace Chronos.App;

public sealed class BildMiniatur : Border
{
    public static readonly DependencyProperty FrameIdProperty = DependencyProperty.Register(nameof(FrameId), typeof(long), typeof(BildMiniatur),
        new PropertyMetadata(0L, (d, _) => ((BildMiniatur)d).Laden()));

    private CancellationTokenSource abbruch = new();

    public long FrameId { get => (long)GetValue(FrameIdProperty); set => SetValue(FrameIdProperty, value); }
    /// <summary>Wartezeit vor dem Laden, damit beim Darüberfahren nicht jedes Bild geholt wird.</summary>
    public int WartenMs { get; set; }

    public BildMiniatur()
    {
        Leeren();
        Loaded += (_, _) => Laden();
        Unloaded += (_, _) => abbruch.Cancel();
    }

    private void Leeren() => SetResourceReference(BackgroundProperty, "ControlFillColorSecondaryBrush");

    private async void Laden()
    {
        abbruch.Cancel();
        if (!IsLoaded || FrameId == 0) return;
        var ct = (abbruch = new()).Token;
        var id = FrameId;
        try
        {
            if (WartenMs > 0) await Task.Delay(WartenMs, ct); else Leeren();
            var info = (await Task.Run(() => Daten.Leser?.Detail(id), ct))?.Info;
            if (info is null || ct.IsCancellationRequested) return;
            var bild = await BildDekoder.Laden(info, Vorrang.Miniatur, ct);
            if (!ct.IsCancellationRequested) Background = new ImageBrush(bild) { Stretch = Stretch.UniformToFill };
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { Debug.WriteLine(e); if (!ct.IsCancellationRequested) Leeren(); } // noch nicht lesbar: Fläche bleibt leer
    }
}
