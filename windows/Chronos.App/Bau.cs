// Bau.cs – Bausteine für Einstellungen und Einrichtung
// Kontext: Benutzerkontext, UI-Thread. Die Formulare bestehen aus lauter gleichen Zeilen, im Code sind sie kürzer als in XAML.

using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Chronos.Kern.Texte;

namespace Chronos.App;

internal static class Bau
{
    private static TextBlock Text(string text, string stil)
    {
        var t = new TextBlock { Text = text };
        t.SetResourceReference(FrameworkElement.StyleProperty, stil);
        return t;
    }

    public static TextBlock Titel(string text)
    {
        var t = Text(text, "Titel");
        t.Margin = new Thickness(0, 0, 0, 8);
        return t;
    }
    public static TextBlock Abschnitt(string text) => Text(text, "Abschnitt");
    public static TextBlock Hinweis(string text, bool warnung = false)
    {
        var t = Text(text, "Hinweis");
        t.Margin = new Thickness(0, 2, 0, 6);
        if (warnung) t.SetResourceReference(TextBlock.ForegroundProperty, "Warnfarbe");
        return t;
    }

    public static Button Knopf(string text, Action aktion, bool wichtig = false)
    {
        var k = new Button { Content = text, Margin = new Thickness(0, 4, 8, 4) };
        if (wichtig) k.SetResourceReference(FrameworkElement.StyleProperty, "AccentButtonStyle");
        k.Click += (_, _) => aktion();
        return k;
    }

    /// <summary>Sperrt den Knopf, solange die Arbeit läuft, damit sie nicht zweimal startet.</summary>
    public static Button Knopf(string text, Func<Task> aktion, bool wichtig = false)
    {
        Button? k = null;
        // Ausdrücklich als Action: Eine async-Lambda wählte sonst wieder diese Überladung, ohne Ende
        Action ablauf = async () =>
        {
            k!.IsEnabled = false;
            try { await aktion(); } finally { k.IsEnabled = true; }
        };
        k = Knopf(text, ablauf, wichtig);
        return k;
    }

    public static StackPanel Reihe(params UIElement[] teile)
    {
        var r = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var t in teile) r.Children.Add(t);
        return r;
    }

    public static StackPanel Stapel(params UIElement[] teile)
    {
        var s = new StackPanel();
        foreach (var t in teile) s.Children.Add(t);
        return s;
    }

    public static Border Karte(params UIElement[] teile)
    {
        var b = new Border { Child = Stapel(teile) };
        b.SetResourceReference(FrameworkElement.StyleProperty, "Karte");
        return b;
    }

    /// <summary>Links die Bezeichnung, rechts das Steuerelement, darunter ein Hinweis.</summary>
    public static UIElement Zeile(string name, UIElement rechts, string? hinweis = null)
    {
        var g = new Grid { Margin = new Thickness(0, 4, 0, 4) };
        g.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var links = Stapel(new TextBlock { Text = name, TextWrapping = TextWrapping.Wrap });
        links.VerticalAlignment = VerticalAlignment.Center;
        links.Margin = new Thickness(0, 0, 16, 0);
        if (hinweis is not null) links.Children.Add(Hinweis(hinweis));
        if (AutomationProperties.GetName(rechts) == "") AutomationProperties.SetName(rechts, name);
        if (rechts is FrameworkElement e) e.VerticalAlignment = VerticalAlignment.Center; // sonst wächst das Feld mit dem Hinweis
        Grid.SetColumn(rechts, 1);
        g.Children.Add(links);
        g.Children.Add(rechts);
        return g;
    }

    public static UIElement Wert(string name, string wert) =>
        Zeile(name, new TextBlock { Text = wert, TextWrapping = TextWrapping.Wrap, MaxWidth = 380, TextAlignment = TextAlignment.Right });

    /// <summary>Zahlenfeld. Ungültiges wird nicht übernommen, beim Verlassen steht wieder der gültige Wert da.</summary>
    public static UIElement Zahl(string name, double wert, double min, double max, string einheit, Action<double> setzen, string? hinweis = null)
    {
        static string Schreiben(double d) => d.ToString("0.####", CultureInfo.InvariantCulture);
        var feld = new TextBox { Text = Schreiben(wert), Width = 90, TextAlignment = TextAlignment.Right };
        AutomationProperties.SetName(feld, name);
        feld.TextChanged += (_, _) =>
        {
            if (!double.TryParse(feld.Text.Replace(',', '.'), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) || d < min || d > max) return;
            wert = d;
            setzen(d);
        };
        feld.LostFocus += (_, _) => feld.Text = Schreiben(wert);
        feld.ToolTip = L($"{Schreiben(min)} bis {Schreiben(max)}", $"{Schreiben(min)} to {Schreiben(max)}");
        return Zeile(name, Reihe(feld, new TextBlock { Text = einheit, Width = 42, Margin = new Thickness(8, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center }), hinweis);
    }
}
