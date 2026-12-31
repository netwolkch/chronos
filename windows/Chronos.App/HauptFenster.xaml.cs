// HauptFenster.xaml.cs – Fenster mit den Ansichten Suche, Zeitleiste und KI fragen
// Kontext: Benutzerkontext. Die Ansichten entstehen beim ersten Öffnen. Schliessen versteckt das Fenster nur, damit Suche und
// Gespräch noch da sind, wenn man gleich zurückkommt. Nach 5 Minuten beginnen die Ansichten von selbst frisch.

using System.Windows;
using System.Windows.Controls;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public enum Ansicht { Suche, Zeitleiste, Fragen }

/// <summary>Eine Ansicht im Hauptfenster.</summary>
public interface IAnsicht
{
    /// <summary>Sichtbar geworden: neu laden, was sich geändert hat, und den Fokus setzen.</summary>
    void Gezeigt();
    /// <summary>Nicht mehr sichtbar: Timer anhalten.</summary>
    void Verborgen();
}

public partial class HauptFenster : Window
{
    private readonly Dictionary<Ansicht, UserControl> ansichten = [];
    public Ansicht Aktuell { get; private set; }

    public HauptFenster()
    {
        InitializeComponent();
        KiModell.Geaendert += FragenZeigen;
        Closed += (_, _) => KiModell.Geaendert -= FragenZeigen;
        Closing += (_, e) => { if (!endgueltig) { e.Cancel = true; Hide(); } };
        IsVisibleChanged += (_, _) => { if (!IsVisible) (Inhalt.Content as IAnsicht)?.Verborgen(); };
    }

    private bool endgueltig;

    /// <summary>Beim Sprachwechsel: wirklich schliessen.</summary>
    public void EndgueltigSchliessen() { endgueltig = true; (Inhalt.Content as IAnsicht)?.Verborgen(); Close(); }

    private void FragenZeigen()
    {
        KnopfFragen.Visibility = FragenAnsicht.Bereit ? Visibility.Visible : Visibility.Collapsed;
        if (Aktuell == Ansicht.Fragen && IsVisible && !FragenAnsicht.Bereit) Zeigen(Ansicht.Suche);
    }

    private T Hole<T>(Ansicht a) where T : UserControl, new()
    {
        if (!ansichten.TryGetValue(a, out var v)) ansichten[a] = v = new T();
        return (T)v;
    }

    public void Zeigen(Ansicht a)
    {
        KnopfFragen.Visibility = FragenAnsicht.Bereit ? Visibility.Visible : Visibility.Collapsed;
        KnopfFragen.ToolTip = L($"Antwortet in ganzen Sätzen. Textauszüge gehen an {KiModell.K.DienstName}.", $"Answers in full sentences. Text excerpts go to {KiModell.K.DienstName}.");
        if (a == Ansicht.Fragen && !FragenAnsicht.Bereit) a = Ansicht.Suche;
        UserControl neu = a switch
        {
            Ansicht.Suche => Hole<SucheAnsicht>(a),
            Ansicht.Zeitleiste => Hole<ZeitleisteAnsicht>(a),
            _ => Hole<FragenAnsicht>(a),
        };
        if (!ReferenceEquals(Inhalt.Content, neu)) (Inhalt.Content as IAnsicht)?.Verborgen();
        Aktuell = a;
        Inhalt.Content = neu;
        (a switch { Ansicht.Suche => KnopfSuche, Ansicht.Zeitleiste => KnopfZeitleiste, _ => KnopfFragen }).IsChecked = true;
        Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
        ((IAnsicht)neu).Gezeigt();
    }

    /// <summary>Übergibt einen Text an „KI fragen“. Gesendet wird erst, wenn der Benutzer es selbst tut.</summary>
    public void KiVorbereiten(string text)
    {
        if (!FragenAnsicht.Bereit) return;
        Zeigen(Ansicht.Fragen);
        Hole<FragenAnsicht>(Ansicht.Fragen).Vorbereiten(text);
    }

    /// <summary>Nach dem Löschen: nichts mehr zeigen, was es nicht mehr gibt, auch nicht aus dem Zwischenspeicher.</summary>
    public void NachLoeschen()
    {
        BildDekoder.Leeren();
        if (ansichten.GetValueOrDefault(Ansicht.Suche) is SucheAnsicht s) s.NachLoeschen();
        if (ansichten.GetValueOrDefault(Ansicht.Zeitleiste) is ZeitleisteAnsicht z) z.NachLoeschen();
    }

    /// <summary>Öffnet die Zeitleiste bei einem Bild. Die Wörter werden im Bild hervorgehoben.</summary>
    public void BildZeigen(long frameId, IReadOnlyList<string>? hervorheben = null)
    {
        Zeigen(Ansicht.Zeitleiste);
        Hole<ZeitleisteAnsicht>(Ansicht.Zeitleiste).Springen(frameId, hervorheben ?? []);
    }

    /// <summary>Das Hauptfenster, in dem ein Element steckt.</summary>
    public static HauptFenster? Von(DependencyObject o) => GetWindow(o) as HauptFenster;

    private void SucheGewaehlt(object s, RoutedEventArgs e) { if (Aktuell != Ansicht.Suche) Zeigen(Ansicht.Suche); }
    private void ZeitleisteGewaehlt(object s, RoutedEventArgs e) { if (Aktuell != Ansicht.Zeitleiste) Zeigen(Ansicht.Zeitleiste); }
    private void FragenGewaehlt(object s, RoutedEventArgs e) { if (Aktuell != Ansicht.Fragen) Zeigen(Ansicht.Fragen); }
}
