// Zeitbereich.cs – Zeitangaben für `loeschen` lesen
// Kontext: Benutzerkontext, reine Logik.
//   --letzte 15m | 1h | 2h30m | 45      (Zahl ohne Einheit = Minuten)
//   --von 14:00 --bis 14:20 [--tag 21.12.2026]   (ohne --tag: heute)
//   --von "20.12.2026 23:50" --bis "21.12.2026 00:10"

using System.Globalization;
using System.Text.RegularExpressions;

namespace Chronos.Kern;

public static partial class Zeitbereich
{
    [GeneratedRegex(@"^(?:(\d+(?:\.\d+)?)(d|h|min|m|s))+$", RegexOptions.CultureInvariant)]
    private static partial Regex DauerMuster();

    /// <summary>Dauer in Sekunden, null = nicht lesbar.</summary>
    public static double? Dauer(string text)
    {
        var t = text.ToLowerInvariant().Replace(" ", "");
        if (double.TryParse(t, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var n)) return n > 0 ? n * 60 : null;
        if (DauerMuster().Match(t) is not { Success: true } m) return null;
        var s = m.Groups[1].Captures.Zip(m.Groups[2].Captures, (z, e) => double.Parse(z.Value, CultureInfo.InvariantCulture)
            * e.Value switch { "d" => 86_400, "h" => 3600, "s" => 1, _ => 60 }).Sum();
        return s > 0 ? s : null;
    }

    private static DateTime? Lesen(string text, params string[] formate) =>
        DateTime.TryParseExact(text.Trim(), formate, CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? d : null;

    public static DateTime? Datum(string text) => Lesen(text, "d.M.yyyy", "yyyy-MM-dd");

    private static double Zeitpunkt(string text, DateTime tag) =>
        Lesen(text, "H:mm", "H:mm:ss") is { } uhr ? Zeit.VonLokal(tag + uhr.TimeOfDay)
        : Lesen(text, "d.M.yyyy H:mm", "d.M.yyyy H:mm:ss", "yyyy-MM-dd H:mm") is { } d ? Zeit.VonLokal(d)
        : throw new FormatException($"Zeitangabe nicht lesbar: {text}");

    /// <summary>Wirft FormatException mit verständlichem Text.</summary>
    public static (double Von, double Bis) AusArgumenten(string? von, string? bis, string? letzte, string? tag, double jetzt)
    {
        if (letzte is not null) return (jetzt - (Dauer(letzte) ?? throw new FormatException($"Zeitangabe nicht lesbar: {letzte}")), jetzt);
        if (tag is null && (von is null || bis is null)) throw new FormatException("Bereich fehlt: --von und --bis, --letzte oder --tag angeben.");
        var basis = tag is null ? Zeit.Lokal(jetzt).Date : Datum(tag) ?? throw new FormatException($"Zeitangabe nicht lesbar: {tag}");
        var a = von is null ? Zeit.VonLokal(basis) : Zeitpunkt(von, basis);
        var b = bis is null ? Zeit.VonLokal(basis.AddDays(1)) : Zeitpunkt(bis, basis);
        return b >= a ? (a, b) : throw new FormatException("--bis liegt vor --von.");
    }
}
