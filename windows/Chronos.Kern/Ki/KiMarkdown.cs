// KiMarkdown.cs – einfaches Markdown der Antworten: Absätze, Listen, Überschriften, Code, fett, kursiv, Belege
// Kontext: Benutzerkontext, reine Logik. Links ausser Belegen und Bilder werden zu normalem Text: Über eine Adresse
// könnten sonst Daten abfliessen (Anweisungen im Bildschirmtext).

using System.Text.RegularExpressions;

namespace Chronos.Kern;

public abstract record KiBlock
{
    public sealed record Absatz(string Text) : KiBlock;
    /// <param name="Einzug">0 bis 4.</param>
    /// <param name="Nummer">null = Aufzählungspunkt.</param>
    public sealed record Punkt(string Text, int Einzug, int? Nummer) : KiBlock;
    public sealed record Titel(string Text) : KiBlock;
    public sealed record Code(string Text) : KiBlock;
}

/// <summary>Ein Stück Text mit gleicher Auszeichnung.</summary>
/// <param name="Beleg">Frame, auf den eine Nummer verweist.</param>
public sealed record KiLauf(string Text, bool Fett = false, bool Kursiv = false, bool Code = false, long? Beleg = null);

public static partial class KiMarkdown
{
    [GeneratedRegex(@"^(?:[-*•]|([0-9]{1,3})[.)])\s+")] private static partial Regex Marke();
    [GeneratedRegex(@"^#{1,6}\s+")] private static partial Regex Raute();
    // Mit Zeitgrenze: Der Text kommt von aussen
    [GeneratedRegex("""
        \\(?<zeichen>[\\`*_\[\]()#.!>~|{}+-])
        |`(?<code>[^`\n]+)`
        |!?\[(?<text>(?:[^\[\]\\]|\\.)*)\]\((?<ziel>[^()\s]*(?:\([^()\s]*\)[^()\s]*)*)(?:\s+"[^"]*")?\)
        |(?<f>\*\*|__)(?=\S)(?<fett>.+?)(?<=\S)\k<f>(?![*_])
        |(?<![\w*])\*(?=[^\s*])(?<kursiv>[^*]+?)(?<=\S)\*(?![\w*])
        |(?<![\w_])_(?=[^\s_])(?<kursiv>[^_]+?)(?<=\S)_(?![\w_])
        """, RegexOptions.IgnorePatternWhitespace | RegexOptions.Singleline, 1000)]
    private static partial Regex Auszeichnung();

    public static List<KiBlock> Bloecke(string text)
    {
        var r = new List<KiBlock>();
        var absatz = new List<string>();
        List<string>? code = null;
        void Fertig() { if (absatz.Count > 0) r.Add(new KiBlock.Absatz(string.Join("\n", absatz))); absatz.Clear(); }
        foreach (var zeile in text.ReplaceLineEndings("\n").Split('\n'))
        {
            var z = zeile.Trim();
            if (z.StartsWith("```", StringComparison.Ordinal))
            {
                if (code is not null) { r.Add(new KiBlock.Code(string.Join("\n", code))); code = null; } else { Fertig(); code = []; }
                continue;
            }
            if (code is not null) { code.Add(zeile); continue; }
            if (z == "") { Fertig(); continue; }
            var einzug = zeile.TakeWhile(c => c is ' ' or '\t').Count() / 2;
            if (Marke().Match(z) is { Success: true } m)
            {
                Fertig();
                r.Add(new KiBlock.Punkt(z[m.Length..], Math.Min(einzug, 4), m.Groups[1].Success ? int.Parse(m.Groups[1].ValueSpan) : null));
            }
            else if (Raute().Match(z) is { Success: true } u) { Fertig(); r.Add(new KiBlock.Titel(z[u.Length..])); }
            else if (einzug > 0 && absatz.Count == 0 && r is [.., KiBlock.Punkt p]) r[^1] = p with { Text = p.Text + "\n" + z };
            else absatz.Add(z);
        }
        if (code is not null) r.Add(new KiBlock.Code(string.Join("\n", code)));
        Fertig();
        return r;
    }

    public static List<KiLauf> Laeufe(string text)
    {
        var r = new List<KiLauf>();
        try { Zerlegen(text, new(""), r, 0); }
        catch (RegexMatchTimeoutException) { return [new(text)]; }
        return r;
    }

    private static void Zerlegen(string text, KiLauf stil, List<KiLauf> r, int tiefe)
    {
        void Dazu(string t)
        {
            if (t == "") return;
            if (r is [.., var l] && l with { Text = "" } == stil) r[^1] = l with { Text = l.Text + t };
            else r.Add(stil with { Text = t });
        }
        if (tiefe > 5) { Dazu(text); return; }
        var stelle = 0;
        foreach (Match m in Auszeichnung().Matches(text))
        {
            Dazu(text[stelle..m.Index]);
            stelle = m.Index + m.Length;
            var g = m.Groups;
            if (g["zeichen"].Success) Dazu(g["zeichen"].Value);
            else if (g["code"].Success) r.Add(stil with { Text = g["code"].Value, Code = true });
            else if (g["fett"].Success) Zerlegen(g["fett"].Value, stil with { Fett = true }, r, tiefe + 1);
            else if (g["kursiv"].Success) Zerlegen(g["kursiv"].Value, stil with { Kursiv = true }, r, tiefe + 1);
            else if (g["ziel"].Value.StartsWith(KiVerweise.Schema + ":", StringComparison.Ordinal)
                     && long.TryParse(g["ziel"].ValueSpan[(KiVerweise.Schema.Length + 1)..], out var id)) r.Add(stil with { Text = g["text"].Value, Beleg = id });
            else Zerlegen(g["text"].Value, stil, r, tiefe + 1);
        }
        Dazu(text[stelle..]);
    }
}
