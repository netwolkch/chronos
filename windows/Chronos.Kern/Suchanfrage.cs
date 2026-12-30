// Suchanfrage.cs – Eingabe im Suchfeld → FTS5-Ausdruck und Filter
// Kontext: Benutzerkontext, reine Logik. Gleiche Regeln wie Sources/ChronosKern/Suche/Suchsyntax.swift,
// gemeinsam/suche.json prüft beide Fassungen.
//
//   wort wort · "exakte phrase" · SRV-* · -wort · app:teams
//
// Jeder Begriff geht in Anführungszeichen an FTS5, Sonderzeichen sind damit keine Syntax mehr.

using System.Globalization;
using System.Text;

namespace Chronos.Kern;

public sealed record Suchbegriff(string Text, bool Praefix = false)
{
    internal string Fts => "\"" + Text.Replace("\"", "\"\"") + "\"" + (Praefix ? " *" : "");
}

public sealed class Suchanfrage
{
    public List<Suchbegriff> Positiv { get; } = [];
    public List<Suchbegriff> Negativ { get; } = [];
    public List<string> Apps { get; } = [];

    public bool IstLeer => Positiv.Count == 0 && Apps.Count == 0;

    /// <summary>Ausdruck für MATCH, oder null ohne positiven Begriff (FTS5 kann nicht nur ausschliessen).</summary>
    public string? FtsAusdruck
    {
        get
        {
            if (Positiv.Count == 0) return null;
            var s = string.Join(" AND ", Positiv.Select(b => b.Fts));
            return Negativ.Count switch
            {
                0 => s,
                1 => $"{s} NOT {Negativ[0].Fts}",
                _ => $"({s}) NOT ({string.Join(" OR ", Negativ.Select(b => b.Fts))})",
            };
        }
    }

    /// <summary>Begriffe zum Hervorheben im Bild, klein geschrieben.</summary>
    public IEnumerable<string> Hervorheben => Positiv.Select(b => b.Text.ToLowerInvariant());

    /// <summary>Einzelne Wörter eines Begriffs (Rückfall für das Hervorheben).</summary>
    public static List<string> Woerter(string begriff)
    {
        var woerter = new List<string>();
        var wort = new StringBuilder();
        foreach (var r in begriff.ToLowerInvariant().EnumerateRunes())
        {
            if (IstWortzeichen(r)) wort.Append(r.ToString());
            else if (wort.Length > 0) { woerter.Add(wort.ToString()); wort.Clear(); }
        }
        if (wort.Length > 0) woerter.Add(wort.ToString());
        return woerter;
    }

    public static Suchanfrage Lesen(string eingabe)
    {
        var a = new Suchanfrage();
        foreach (var roh in Zerlegen(eingabe))
        {
            if (roh.App is { } app) { a.Apps.Add(app); continue; }
            var (t, negiert, praefix) = (roh.Text, roh.Negiert, false);
            if (!roh.InAnfuehrung)
            {
                if (t.StartsWith("app:", StringComparison.OrdinalIgnoreCase))
                {
                    if (t.Length > 4) a.Apps.Add(t[4..]);
                    continue;
                }
                if (t.StartsWith('-') && t.Length > 1) { negiert = true; t = t[1..]; }
                praefix = t.EndsWith('*');
                t = t.Trim('*');
            }
            // Ohne Wortzeichen findet FTS5 nichts
            if (t.EnumerateRunes().Any(IstWortzeichen)) (negiert ? a.Negativ : a.Positiv).Add(new Suchbegriff(t, praefix));
        }
        return a;
    }

    private sealed record Roh(string Text, bool InAnfuehrung = false, bool Negiert = false, string? App = null);

    /// <summary>Zerlegt an Leerzeichen, Anführungszeichen halten Phrasen zusammen ("…", „…“, “…”, «…»).</summary>
    private static List<Roh> Zerlegen(string s)
    {
        const string oeffnen = "\"„“«", schliessen = "\"“”»";
        var teile = new List<Roh>();
        var aktuell = "";
        void Abschliessen() { if (aktuell != "") teile.Add(new Roh(aktuell)); aktuell = ""; }
        for (var i = 0; i < s.Length; i++)
        {
            var c = s[i];
            if (char.IsWhiteSpace(c)) { Abschliessen(); continue; }
            if (!oeffnen.Contains(c)) { aktuell += c; continue; }
            // Vor dem Anführungszeichen kann "-" oder "app:" stehen
            var vor = aktuell;
            aktuell = "";
            var ende = s.IndexOfAny(schliessen.ToCharArray(), i + 1);
            if (ende < 0) ende = s.Length;
            var inhalt = s[(i + 1)..ende];
            i = ende;
            var (von, bis) = (0, inhalt.Length);
            while (von < bis && IstLeerraum(inhalt[von])) von++;
            while (bis > von && IstLeerraum(inhalt[bis - 1])) bis--;
            inhalt = inhalt[von..bis];
            if (inhalt == "") continue;
            if (vor.Equals("app:", StringComparison.OrdinalIgnoreCase)) { teile.Add(new Roh("", App: inhalt)); continue; }
            if (vor is not ("" or "-")) teile.Add(new Roh(vor));
            teile.Add(new Roh(inhalt, InAnfuehrung: true, Negiert: vor == "-"));
        }
        Abschliessen();
        return teile;
    }

    private static bool IstLeerraum(char c) => c == '\t' || char.GetUnicodeCategory(c) == UnicodeCategory.SpaceSeparator;

    private static bool IstWortzeichen(Rune r) => Rune.IsLetterOrDigit(r) || Rune.GetUnicodeCategory(r)
        is UnicodeCategory.NonSpacingMark or UnicodeCategory.SpacingCombiningMark or UnicodeCategory.EnclosingMark
        or UnicodeCategory.LetterNumber or UnicodeCategory.OtherNumber;
}
