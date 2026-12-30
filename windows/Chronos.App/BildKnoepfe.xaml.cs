// BildKnoepfe.xaml.cs – Knöpfe zu einem Bild: Text kopieren, Bild kopieren, sichern
// Kontext: Benutzerkontext. Gleich in Suche, Zeitleiste und Fragen. Ziel im Code setzen.

using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public partial class BildKnoepfe : UserControl
{
    private BildAnsicht? ziel;

    public BildKnoepfe() { InitializeComponent(); Erneuern(); }

    public BildAnsicht? Ziel
    {
        get => ziel;
        set
        {
            if (ziel is not null) ziel.Geaendert -= Erneuern;
            ziel = value;
            if (ziel is not null) ziel.Geaendert += Erneuern;
            Erneuern();
        }
    }

    private void Erneuern()
    {
        var titel = ziel?.HatMarkierung == true ? L("Markierten Text kopieren", "Copy selected text") : L("Ganzen Text kopieren", "Copy all text");
        TextKnopf.ToolTip = titel + L(". Markieren: im Bild ein Rechteck aufziehen, Ctrl+C kopiert", ". To select: drag a rectangle in the image, Ctrl+C copies");
        AutomationProperties.SetName(TextKnopf, titel);
        TextKnopf.IsEnabled = ziel?.Detail is { Ocr.Boxen.Count: > 0 };
        BildKnopf.IsEnabled = SichernKnopf.IsEnabled = ziel?.Quelle is not null;
    }

    private void TextGeklickt(object s, RoutedEventArgs e) => ziel?.TextKopieren();
    private void BildGeklickt(object s, RoutedEventArgs e) => ziel?.BildKopieren();
    private void SichernGeklickt(object s, RoutedEventArgs e) => ziel?.Sichern();
}
