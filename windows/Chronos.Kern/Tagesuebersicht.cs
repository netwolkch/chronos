// Tagesuebersicht.cs – Zeit pro App und Fenster an einem Tag, ganz ohne KI (Anzeige, Text zum Kopieren, CSV)
// Kontext: Benutzerkontext, reine Logik ohne Oberfläche. Gleiche Regeln wie Tagesuebersicht.swift, geprüft mit
// gemeinsam/uebersicht.json. Gezählt wird, was auf EINEM Bildschirm zuvorderst war: Zwei Bildschirme zusammen
// ergäben mehr Stunden, als der Tag hat.

using System.Globalization;
using static Chronos.Kern.Texte;

namespace Chronos.Kern;

public sealed class Tagesuebersicht
{
    /// <summary>Von und Bis: erstes und letztes Mal an diesem Tag.</summary>
    public sealed record Fenster(string Titel, double Sekunden, double Von, double Bis);

    public sealed record App(string Id, string Name, string? Programm, double Sekunden, IReadOnlyList<Fenster> Fenster)
    {
        /// <summary>Für Anzeige und Text: höchstens so viele Fenster ab einer Minute, der Rest als Summe.</summary>
        public (IReadOnlyList<Fenster> Fenster, int Uebrige, double Sekunden) Wichtigste(int hoechstens = 8)
        {
            List<Fenster> f = [.. Fenster.TakeWhile(w => w.Sekunden >= 60).Take(hoechstens)];
            return (f, Fenster.Count - f.Count, Fenster.Skip(f.Count).Sum(w => w.Sekunden));
        }
    }

    /// <summary>Längste zuerst, ebenso die Fenster darin.</summary>
    public IReadOnlyList<App> Apps { get; }
    public double Sekunden => Apps.Sum(a => a.Sekunden);

    /// <summary>Ein Bild zählt bis zum nächsten. Nach einer längeren Lücke (Pause, Sperre, Gerät aus) nur 2 Sekunden, wie in der Zeitleiste.</summary>
    /// <param name="frames">Ein Bildschirm, zeitlich sortiert.</param>
    public Tagesuebersicht(IReadOnlyList<FrameInfo> frames)
    {
        var nachApp = new Dictionary<string, (string Name, string? Programm, Dictionary<string, Fenster> Fenster)>(StringComparer.Ordinal);
        for (var i = 0; i < frames.Count; i++)
        {
            var f = frames[i];
            var abstand = i + 1 < frames.Count ? frames[i + 1].Zeit - f.Zeit : double.PositiveInfinity;
            var dauer = abstand > Zeitstrahl.Luecke ? 2 : abstand;
            var id = f.Programm ?? f.AppName ?? "";
            var titel = Einzeilig(f.Titel ?? "");
            if (!nachApp.TryGetValue(id, out var a))
                nachApp[id] = a = (f.AppName ?? f.Programm ?? "–", f.Programm, new Dictionary<string, Fenster>(StringComparer.Ordinal));
            var alt = a.Fenster.GetValueOrDefault(titel) ?? new Fenster(titel, 0, f.Zeit, f.Zeit);
            a.Fenster[titel] = alt with { Sekunden = alt.Sekunden + dauer, Bis = f.Zeit + dauer };
        }
        Apps = [.. nachApp.Select(p => new App(p.Key, p.Value.Name, p.Value.Programm, p.Value.Fenster.Values.Sum(w => w.Sekunden),
                    [.. p.Value.Fenster.Values.OrderByDescending(w => w.Sekunden).ThenBy(w => w.Von).ThenBy(w => w.Titel, StringComparer.Ordinal)]))
                .OrderByDescending(a => a.Sekunden).ThenBy(a => a.Id, StringComparer.Ordinal)];
    }

    /// <summary>„2 h 5 min“, „45 min“, „&lt; 1 min“</summary>
    public static string Dauer(double sekunden)
    {
        var min = (int)Math.Round(sekunden / 60, MidpointRounding.AwayFromZero);
        return min < 1 ? "< 1 min" : min < 60 ? $"{min} min" : $"{min / 60} h {min % 60} min";
    }

    /// <summary>Lesbarer Text für die Zwischenablage.</summary>
    /// <param name="titel">Tag, wie ihn die Oberfläche zeigt.</param>
    public string Text(string titel)
    {
        var z = new List<string> { $"{titel}: {Dauer(Sekunden)}" };
        foreach (var a in Apps)
        {
            z.Add($"{a.Name}: {Dauer(a.Sekunden)}");
            var (fenster, uebrige, rest) = a.Wichtigste();
            z.AddRange(fenster.Select(w => $"  {FensterName(w.Titel)}: {Dauer(w.Sekunden)}"));
            if (uebrige > 0 && fenster.Count > 0) z.Add($"  {UebrigeText(uebrige)}: {Dauer(rest)}");
        }
        return string.Join("\n", z) + "\n";
    }

    public static string FensterName(string titel) => titel == "" ? L("Ohne Fenstertitel", "No window title") : titel;
    public static string UebrigeText(int n) => n == 1 ? L("1 weiteres Fenster", "1 more window") : L($"{n} weitere Fenster", $"{n} more windows");

    /// <summary>Alle Fenster als Tabelle für Excel und Zeiterfassung: Strichpunkt (Excel in der Schweiz), Dauer als h:mm:ss zum Summieren.</summary>
    public string Csv(TimeZoneInfo? zone = null)
    {
        string Format(double t, string muster) => Zeit.Lokal(t, zone).ToString(muster, CultureInfo.InvariantCulture);
        var zeilen = new List<string> { string.Join(";", L("Datum", "Date"), "App", L("Fenster", "Window"), L("Von", "From"), L("Bis", "To"), L("Dauer", "Duration")) };
        foreach (var a in Apps)
            foreach (var w in a.Fenster)
            {
                var s = (int)Math.Round(w.Sekunden, MidpointRounding.AwayFromZero);
                zeilen.Add(string.Join(";", Format(w.Von, "yyyy-MM-dd"), Feld(a.Name), Feld(w.Titel), Format(w.Von, "HH:mm"), Format(w.Bis, "HH:mm"),
                                       $"{s / 3600}:{s / 60 % 60:00}:{s % 60:00}"));
            }
        return string.Join("\r\n", zeilen) + "\r\n";
    }

    private static string Einzeilig(string s) => s.Replace("\r\n", " ").Replace('\r', ' ').Replace('\n', ' ').Replace('\t', ' ').Trim();

    /// <summary>Fenstertitel kommen von fremden Seiten: Beginnt einer wie eine Formel, führte Excel sie aus. Das ' davor macht ihn zu Text.</summary>
    private static string Feld(string s)
    {
        var t = Einzeilig(s);
        if (t.Length > 0 && "=+-@".Contains(t[0])) t = "'" + t;
        return t.IndexOfAny([';', '"', ',']) >= 0 ? "\"" + t.Replace("\"", "\"\"") + "\"" : t;
    }
}
