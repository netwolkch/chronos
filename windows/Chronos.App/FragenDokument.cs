// FragenDokument.cs – Antwort der KI (Markdown) als FlowDocument
// Kontext: Benutzerkontext, UI-Thread. Klickbar sind nur Belege, die es im Gespräch gibt. Links nach aussen und Bilder
// macht schon KiMarkdown zu normalem Text.

using System.Windows;
using System.Windows.Automation;
using System.Windows.Documents;
using System.Windows.Media;
using Chronos.Kern;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public static class FragenDokument
{
    private static readonly FontFamily Fest = new("Cascadia Mono, Consolas");

    public static FlowDocument Bauen(string markdown, IReadOnlyList<KiBeleg> belege, FontFamily schrift, double groesse, Action<KiBeleg> klick)
    {
        // Alles ausdrücklich setzen: Ein FlowDocument erbt sonst Farben und Blocksatz aus seinem eigenen Stil
        var d = new FlowDocument { PagePadding = new(0), TextAlignment = TextAlignment.Left, FontFamily = schrift, FontSize = groesse, Background = null };
        d.SetResourceReference(TextElement.ForegroundProperty, "TextFillColorPrimaryBrush");
        foreach (var b in KiMarkdown.Bloecke(markdown))
        {
            switch (b)
            {
                case KiBlock.Titel t:
                    d.Blocks.Add(Absatz(t.Text, new(0, 6, 0, 6), fett: true));
                    break;
                case KiBlock.Code c:
                    var code = new Paragraph { FontFamily = Fest, FontSize = groesse - 1, Padding = new(8), Margin = new(0, 0, 0, 8) };
                    code.SetResourceReference(TextElement.BackgroundProperty, "ControlFillColorSecondaryBrush");
                    Zeilen(code.Inlines, c.Text, t => new Run(t));
                    d.Blocks.Add(code);
                    break;
                case KiBlock.Punkt p:
                    var art = p.Nummer is null ? TextMarkerStyle.Disc : TextMarkerStyle.Decimal;
                    var rand = p.Einzug * 18.0;
                    if (d.Blocks.LastBlock is not List l || l.MarkerStyle != art || l.Margin.Left != rand)
                    {
                        l = new List { MarkerStyle = art, StartIndex = Math.Max(1, p.Nummer ?? 1), Margin = new(rand, 0, 0, 8), Padding = new(24, 0, 0, 0) };
                        d.Blocks.Add(l);
                    }
                    l.ListItems.Add(new ListItem(Absatz(p.Text, new(0, 0, 0, 3))));
                    break;
                case KiBlock.Absatz a:
                    d.Blocks.Add(Absatz(a.Text, new(0, 0, 0, 8)));
                    break;
            }
        }
        return d;

        Paragraph Absatz(string text, Thickness rand, bool fett = false)
        {
            var p = new Paragraph { Margin = rand };
            if (fett) p.FontWeight = FontWeights.SemiBold;
            foreach (var l in KiMarkdown.Laeufe(text)) Zeilen(p.Inlines, l.Text, t => Lauf(l with { Text = t }));
            return p;
        }

        static void Zeilen(InlineCollection ziel, string text, Func<string, Inline> bauen)
        {
            foreach (var (z, i) in text.Split('\n').Select((z, i) => (z, i)))
            {
                if (i > 0) ziel.Add(new LineBreak());
                if (z != "") ziel.Add(bauen(z));
            }
        }

        Inline Lauf(KiLauf l)
        {
            if (l.Beleg is { } id) return belege.FirstOrDefault(b => b.Id == id) is { } b ? Verweis(l.Text, b) : new Run(l.Text);
            var r = new Run(l.Text);
            if (l.Fett) r.FontWeight = FontWeights.SemiBold;
            if (l.Kursiv) r.FontStyle = FontStyles.Italic;
            if (l.Code) { r.FontFamily = Fest; r.SetResourceReference(TextElement.BackgroundProperty, "ControlFillColorSecondaryBrush"); }
            return r;
        }

        Hyperlink Verweis(string nummer, KiBeleg b)
        {
            // Nummer auf farbigem Grund, mit schmalen Leerzeichen als Rand. Ohne NavigateUri, es zählt nur der Klick
            var h = new Hyperlink(new Run($"\u2009{nummer}\u2009")) { FontSize = groesse - 2, FontWeight = FontWeights.SemiBold, TextDecorations = null };
            h.SetResourceReference(TextElement.ForegroundProperty, "AccentTextFillColorPrimaryBrush");
            h.SetResourceReference(TextElement.BackgroundProperty, "ControlFillColorSecondaryBrush");
            h.ToolTip = string.Join(" · ", new[] { b.Titel, b.AppName, BildFormat.Zeitpunkt(b.Zeit) }.Where(s => !string.IsNullOrEmpty(s)));
            AutomationProperties.SetName(h, L($"Beleg {nummer}", $"Source {nummer}"));
            h.Click += (_, _) => klick(b);
            return h;
        }
    }
}
