// BildVorschau.xaml.cs – grosses Bild mit Angaben, Knöpfen und „In der Zeitleiste zeigen“
// Kontext: Benutzerkontext. Rechte Spalte von Suche und Fragen.

using System.Windows;
using System.Windows.Controls;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public partial class BildVorschau : UserControl
{
    private IReadOnlyList<string> woerter = [];

    /// <summary>Das gewählte Bild, auch solange es noch lädt.</summary>
    public long? Id { get; private set; }

    public BildVorschau()
    {
        InitializeComponent();
        Knoepfe.Ziel = Bildansicht;
        Bildansicht.Geaendert += Erneuern;
    }

    public void Zeigen(long id, IReadOnlyList<string>? hervorheben = null, Func<IEnumerable<long>>? nachbarn = null)
    {
        if (Id != id) Bildansicht.Einpassen();
        (Id, woerter) = (id, hervorheben ?? []);
        Bildansicht.Zeigen(id, woerter, nachbarn);
    }

    public void Leeren(string? text = null)
    {
        (Id, woerter) = (null, []);
        Bildansicht.Leeren(text);
    }

    public void ZurZeitleiste() { if (Id is { } id) HauptFenster.Von(this)?.BildZeigen(id, woerter); }

    private void Erneuern()
    {
        Leiste.Visibility = Bildansicht.Detail is null ? Visibility.Collapsed : Visibility.Visible;
        if (Bildansicht.Detail is not { } d) return;
        (AppBild.AppName, AppBild.Programm) = (d.Info.AppName, d.Info.Programm);
        Titel.Text = string.IsNullOrEmpty(d.Info.Titel) ? d.Info.AppName ?? "–" : d.Info.Titel;
        Zeile.Text = BildFormat.Zeitpunkt(d.Info.Zeit) + (d.OcrStatus == 0 ? L(" · Texterkennung ausstehend", " · text recognition pending") : "");
    }

    private void ZeitleisteGeklickt(object s, RoutedEventArgs e) => ZurZeitleiste();
}
