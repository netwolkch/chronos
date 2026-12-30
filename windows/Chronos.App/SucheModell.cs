// SucheModell.cs – Zeitraum der Suche, Zeilen der Trefferliste und Auszug mit Fundstellen
// Kontext: Benutzerkontext. Gegenstück zu Zeitraum und TrefferZeile auf dem Mac.

using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using Chronos.Kern;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public enum SucheZeitraum { Heute, Gestern, Sieben, Dreissig, Alles, Eigen }

public static class SucheZeitraumErweiterung
{
    /// <summary>Beginn und Ende in Sekunden. eigenVon und eigenBis gelten nur für den eigenen Zeitraum, beide Tage zählen ganz.</summary>
    public static (double Von, double Bis) Bereich(this SucheZeitraum z, DateTime eigenVon, DateTime eigenBis)
    {
        var heute = DateTime.Today;
        var ende = Zeit.Jetzt + 3600;
        return z switch
        {
            SucheZeitraum.Heute => (Zeit.VonLokal(heute), ende),
            SucheZeitraum.Gestern => (Zeit.VonLokal(heute.AddDays(-1)), Zeit.VonLokal(heute)),
            SucheZeitraum.Sieben => (Zeit.VonLokal(heute.AddDays(-7)), ende),
            SucheZeitraum.Dreissig => (Zeit.VonLokal(heute.AddDays(-30)), ende),
            SucheZeitraum.Eigen => (Zeit.VonLokal(eigenVon.Date), Zeit.VonLokal(eigenBis.Date.AddDays(1))),
            _ => (0, ende),
        };
    }
}

/// <summary>Eine Zeile der Trefferliste.</summary>
public sealed class SucheZeile(TrefferGruppe gruppe)
{
    private readonly Treffer t = gruppe.Neuester;

    public long Id => t.Id;
    public string? Programm => t.Programm;
    public string? AppName => t.AppName;
    public string Auszug => t.Auszug;
    public string Titel => string.IsNullOrEmpty(t.Titel) ? t.AppName ?? "–" : t.Titel;
    /// <summary>Überschrift, nach der die Liste gruppiert.</summary>
    public string Tag { get; } = BildFormat.Tag(Zeit.Lokal(gruppe.Bis));

    /// <summary>Nur Uhrzeiten, der Tag steht in der Überschrift.</summary>
    public string Uhrzeit { get; } = BildFormat.Uhr(gruppe.Von) is var von && BildFormat.Uhr(gruppe.Bis) is var bis && von == bis ? bis : $"{von}–{bis}";

    public string Unterzeile { get; } = string.Join(" · ", new[]
    {
        string.IsNullOrEmpty(gruppe.Neuester.Titel) ? null : gruppe.Neuester.AppName,
        gruppe.Neuester.Bildschirm,
        gruppe.Treffer.Count > 1 ? L($"{gruppe.Treffer.Count} Treffer", $"{gruppe.Treffer.Count} results") : null,
    }.Where(s => !string.IsNullOrEmpty(s)));

    /// <summary>Für die Sprachausgabe.</summary>
    public override string ToString() => $"{Titel}, {Tag} {Uhrzeit}, {Unterzeile}";
}

/// <summary>Füllt einen TextBlock mit einem Auszug: &lt;TextBlock l:SucheAuszug.Text="{Binding Auszug}" /&gt;</summary>
public static class SucheAuszug
{
    public static readonly DependencyProperty TextProperty = DependencyProperty.RegisterAttached("Text", typeof(string), typeof(SucheAuszug),
        new PropertyMetadata(null, Fuellen));

    public static string? GetText(DependencyObject o) => (string?)o.GetValue(TextProperty);
    public static void SetText(DependencyObject o, string? wert) => o.SetValue(TextProperty, wert);

    private static void Fuellen(DependencyObject o, DependencyPropertyChangedEventArgs e)
    {
        if (o is not TextBlock block) return;
        block.Inlines.Clear();
        foreach (var (text, markiert) in Textfund.Auszug(e.NewValue as string ?? ""))
        {
            var lauf = new Run(text);
            if (markiert)
            {
                lauf.FontWeight = FontWeights.SemiBold;
                lauf.SetResourceReference(TextElement.BackgroundProperty, "Fundstelle");
            }
            block.Inlines.Add(lauf);
        }
    }
}
