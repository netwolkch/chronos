// Sprache.cs – Texte auf Deutsch und Englisch
// Kontext: Benutzerkontext. Verwendung: using static Chronos.Kern.Texte; L("Suche", "Search")

using System.Globalization;

namespace Chronos.Kern;

public enum Sprache { De, En }

public static class Texte
{
    public static Sprache Aktuell { get; set; } = Sprache.De;

    public static string L(string de, string en) => Aktuell == Sprache.De ? de : en;

    /// <summary>„de-CH“, „en_GB“ … → Sprache, null bei anderen Sprachen.</summary>
    public static Sprache? AusKennung(string kennung) => kennung.ToLowerInvariant().Split('-', '_')[0] switch
    {
        "de" => Sprache.De, "en" => Sprache.En, _ => null,
    };

    /// <summary>Erste unterstützte Sprache der Liste, sonst Englisch.</summary>
    public static Sprache Bestimmen(IEnumerable<string> liste) => liste.Select(AusKennung).FirstOrDefault(s => s is not null) ?? Sprache.En;

    /// <summary>Für Datum und Zahlen. Englisch in britischer Schreibweise, damit Tage vor Monaten stehen.</summary>
    public static CultureInfo Kultur => CultureInfo.GetCultureInfo(Aktuell == Sprache.De ? "de-CH" : "en-GB");

    public static string Bytes(long n) => n switch
    {
        >= 1_000_000_000 => (n / 1e9).ToString("0.0", Kultur) + " GB",
        >= 1_000_000 => (n / 1e6).ToString("0.0", Kultur) + " MB",
        >= 1_000 => (n / 1e3).ToString("0", Kultur) + " KB",
        _ => n + " B",
    };

    public static string Zahl(long n) => n.ToString("#,0", Kultur);
}
