// Schwaerzer.cs – ersetzt IBAN, Karten- und AHV-Nummern, API-Schlüssel, Passwörter und Codes im Text, bevor er hinausgeht
// Kontext: Benutzerkontext, reine Logik. Gleiche Muster wie Sources/ChronosKern/KI/Schwaerzer.swift, dort steht auch,
// weshalb es sie gibt. gemeinsam/schwaerzen.json prüft beide Fassungen: Änderungen immer auf beiden Seiten machen.
// Eine Hilfe, keine Garantie. Immer auf den ganzen Text anwenden und erst danach kürzen.

using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Chronos.Kern;

public static class Schwaerzer
{
    private const string Iban = "[IBAN geschwärzt]", Karte = "[Kartennummer geschwärzt]", Ahv = "[AHV-Nummer geschwärzt]", Geheim = "[Geheimnis geschwärzt]";

    /// <summary>Wirft RegexMatchTimeoutException, wenn ein Muster hängen bleibt. Der Text darf dann nicht hinaus.</summary>
    public static string Schwaerzen(string text)
    {
        var t = text;
        // Zuerst die Werte mit Namen: Sie enthalten + und /, die allgemeinen Muster liessen Reste stehen
        foreach (var r in Befehle) t = r.Replace(t, m => m.Groups[1].Value + Geheim);
        foreach (var r in Schluessel) t = r.Replace(t, Geheim);
        // Nur der Wert, die Bezeichnung bleibt lesbar
        foreach (var r in Bezeichnet) t = r.Replace(t, m => m.Groups[1].Value + Geheim);
        t = AhvNummer.Replace(t, m => m.Value.Any(c => !char.IsAsciiDigit(c)) || IstEan(m.Value) ? Ahv : m.Value);
        t = AhvGelesen.Replace(t, Ahv);
        t = IbanSchwaerzen(t);
        foreach (var r in IbanGelesen) t = r.Replace(t, m => m.Groups[1].Value + Iban);
        t = Ziffern.Replace(t, m => IstKarte(m.Value) ? Karte : m.Value);
        t = KarteGelesen.Replace(t, m =>
        {
            var gruppen = Regex.Split(m.Value, "[^0-9A-Za-z]+");
            // Runde Zahlen nebeneinander sind eine Achse oder Tabelle
            return gruppen.Sum(g => g.Length) is >= 15 and <= 17 && !gruppen.All(g => g.EndsWith('0')) ? Karte : m.Value;
        });
        return t;
    }

    private static Regex R(string muster, RegexOptions o = RegexOptions.None) =>
        new(muster, o | RegexOptions.CultureInvariant, TimeSpan.FromSeconds(10));
    private static Regex[] OhneGrossKlein(params string[] muster) => [.. muster.Select(m => R(m, RegexOptions.IgnoreCase))];

    // Bausteine
    private const string Offen = $$"""(?!\[(?:Geheimnis|IBAN|Kartennummer|AHV-Nummer) geschwärzt)""";
    private const string Passwort = $$"""(?:passwor[dt]|kennwort|passwd|passphrase|pwd|(?<![a-z])pw|mot de passe|pre-?shared[ -]?key)""";
    private const string Mehrdeutig = $$"""(?:(?<![a-z])pass|(?<![a-z])psk|community|(?:wlan|wi-?fi|netzwerk|sicherheits|geheimer)[ -]?schl(?:ü|ue)ssel)""";
    private const string Schluesselwort = $$"""(?:api[ _-]?key|secret[ _-]?key|api[ _-]?schl(?:ü|ue)ssel|secret|token|bearer)""";
    private const string Auffaellig = $$"""(?=[^\s"']*[0-9]|[^\s"']*[!$%&#@+*][^\s"'])""";
    private const string Passwortartig = $$"""(?=\S*[0-9])(?=\S*[a-zA-Z])(?=(?-i:\S*[a-z]\S*[A-Z]|\S*[A-Z]\S*[a-z])|\S*[!$%&#@+*])""";
    private const string Codewort = $$"""(?:(?:best(?:ä|ae)tigungs|sicherheits|verifizierungs|verification|security|einmal|one-time|single-use|reset|login|anmelde|zugangs|access|auth[a-z]*|2fa|mfa|sms)[ -]?(?:code|pin|passcode)|(?:ihr|dein|your)[ ]code|(?-i:\b(?:PIN[12]?|[mM]?TAN|OTP)\b)|\bpin-?code|\bpuk[12]?\b|schl(?:ü|ue)ssel(?:box|safe|tresor)|(?<![a-z0-9_-])(?<!(?:exit|error|fehler|status|return|response|http|zip|plz|land)[ -])code(?=[ ]?:)|(?:t(?:ü|ue)r|alarm|safe|tresor|zutritts|geb(?:ä|ae)ude)[ -]?code)""";
    private const string Codezeile = $$"""[ \t]*(?=[^\n]*[0-9])(?:[0-9]{1,2}[.)][ ]+)?[a-z0-9]{4,10}(?:[ -]{1,4}[a-z0-9]{4,10}){0,7}[ \t]*""";
    private const string Z = $$"""[0-9OoIlSB]""";
    private const string Trenner = $$"""[ .\u00a0-]{0,2}""";
    private const string Laender = $$"""(?:CH|LI|DE|AT|FR|IT|ES|PT|NL|BE|LU|GB|IE|DK|SE|NO|FI|PL|CZ|SK|SI|HR|HU|RO|BG|GR|EE|LV|LT|MT|CY|MC|SM|TR|RS)""";

    private static readonly Regex[] Schluessel = [.. new[]
    {
        $$"""-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z)""",
        $$"""\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]*)?""",  // JWT
        $$"""\b(?:sk|pk|rk)[-_][A-Za-z0-9_-]{16,}""",  // OpenAI, Anthropic, Stripe
        $$"""\b(?:gh[pousr]_|github_pat_|glpat-|xox[abeprs]-|hf_|npm_)[A-Za-z0-9_-]{10,}""",
        $$"""\b(?:AKIA|ASIA)[0-9A-Z]{13,18}\b""",  // 16, die OCR verliert Zeichen
        $$"""\bAIza[0-9A-Za-z_-]{30,}""",
        $$"""\bSG\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}""",  // SendGrid
        // Ohne jede Bezeichnung: Gross, klein, Ziffer und Sonderzeichen in einem Wort. Punkt, Schrägstrich und = fehlen
        // in der Liste, sonst träfe es Adressen, Pfade und Code. „admin@SRV-01“ bleibt
        $$"""(?<![^\s"'„“«(|])(?=\S*[0-9])(?=\S*[a-z])(?=\S*[A-Z])(?=\S*[!$&#*?+@])(?![@&]|[A-Za-z]&|[a-z0-9_-]+@[A-Z0-9_-]+(?![A-Za-z0-9!$%&#*?+@_-]))[A-Za-zäöüÄÖÜ0-9!$%&#*?+@_-]{8,40}(?![^\s"'“”»)|,;.])""",
        $$"""(?<![A-Za-z0-9_.~-])[A-Za-z0-9_.-]{3,4}Q~[A-Za-z0-9_.~-]{20,}""",  // Entra ID (Azure)
        $$"""\$(?:[0-9][a-z]?|y|argon2[a-z]*)\$[^\s:"']{8,}|\$[0-9][a-z]?S[^\s:"']*\$[^\s:"']{8,}""",  // Hashes von Passwörtern
        $$"""(?<![A-Z0-9-])(?=[A-Z-]*[0-9])[A-Z0-9]{5}(?:-[A-Z0-9]{5}){4}(?![A-Z0-9-])""",  // Lizenzschlüssel
        $$"""(?<![A-Za-z0-9+/])(?=[A-Za-z+/]*[0-9])[A-Za-z0-9+/]{30,}={1,2}""",  // Base64
        // Lange Zufallszeichen mit Ziffern, Gross- und Kleinbuchstaben
        $$"""(?<![A-Za-z0-9_-])(?=[A-Za-z0-9_-]*[0-9])(?=[A-Za-z0-9_-]*[a-z])(?=[A-Za-z0-9_-]*[A-Z])[A-Za-z0-9_-]{32,}""",
    }.Select(m => R(m))];

    /// <summary>Befehle, Konfigurationen und Adressen. Gruppe 1 bleibt stehen, der Rest wird ersetzt.</summary>
    private static readonly Regex[] Befehle = OhneGrossKlein(
    [
        // AccountKey=, SharedAccessKey=, aws_secret_access_key =, PrivateKey = (WireGuard)
        $$"""((?:accountkey|sharedaccesskey|access[ _]?key|privatekey|presharedkey|client[ _]?secret)[ \t]*[=:][ \t]*["']?){{Offen}}[A-Za-z0-9+/_~.=|-]{16,}""",
        $$"""([?&]sig=){{Offen}}[^&\s]{8,}""",
        $$"""(authorization:[ ]*basic[ ]+){{Offen}}\S{8,}""",
        $$"""(cookie:[ ]*[^\s=;]+=){{Offen}}[^\n]{8,}""",
        $$"""(hooks\.slack\.com/services/|webhook\.office\.com/){{Offen}}\S{8,}""",
        // Cisco, Fortinet: password 7 …, secret 5 …, set password ENC …, snmp-server community …, radius … key …
        $$"""(\b(?:password|passwd|secret|psksecret|passphrase)[ ]+(?:ENC|[0-9])[ ]+){{Offen}}{{Auffaellig}}\S{6,}""",
        $$"""(\bsnmp-server[ ]+community[ ]+){{Offen}}\S{4,}""",
        $$"""(\b(?:radius|tacacs)[^\n]{0,60}\bkey[ ]+(?:[0-9][ ]+)?){{Offen}}\S{4,}""",
        // Windows und Unix: Passwort als Argument
        $$"""(/user:\S+[ ]+){{Offen}}(?!/)\S{4,}""",
        $$"""(convertto-securestring[ ]+(?:-string[ ]+)?["']){{Offen}}[^"'\n]{4,}""",
        $$"""(\bmysql(?:dump|admin)?\b[^\n]{0,60}[ ]-p){{Offen}}\S{4,}""",
        $$"""(\b(?:sshpass|psexec)\b[^\n]{0,80}?[ ]-p[ ]*["']?){{Offen}}[^\s"']{4,}""",
        // WLAN-Netzwerkschlüssel der Router: 20 Ziffern, oft in Vierergruppen
        $$"""((?:wlan|wi-?fi|netzwerk|wpa)[ -]?(?:netzwerk)?schl(?:ü|ue)ssel[ ]?(?:\([^)\n]{0,12}\))?[ \t:]*\n?[ \t]*){{Offen}}[0-9]{4}(?:[ ]?[0-9]{4}){2,7}(?![0-9])""",
        $$"""(app[ -]?passwor[dt][^\n]{0,40}?[ \t:]*\n?[ \t]*)(?-i:[a-z]{4}(?:[ ][a-z]{4}){3})(?![a-z])""",
        // Schlüssel für die Anmeldung in zwei Schritten: JBSW Y3DP …
        $$"""((?:schl(?:ü|ue)ssel|\bkey|secret)[ \t]*[:=]?\s*)(?-i:(?=[A-Z ]*[2-7])(?:[A-Z2-7]{4}[ ]?){4,})(?![A-Za-z0-9])""",
    ]);

    /// <summary>Werte mit Bezeichnung. Gruppe 1 bleibt stehen, der Rest wird ersetzt.</summary>
    private static readonly Regex[] Bezeichnet = OhneGrossKlein(
    [
        // Passwort: Wert · Passwort (neu): Wert · Passwort für admin = Wert. Ein Leerzeichen im Wert (OCR) geht mit, wenn eine Ziffer folgt
        $$"""({{Passwort}}[^\n:=]{0,30}[:=][ \t]*["']?){{Offen}}[^\s"';]{4,}(?:[ ](?=[^\s"']*[0-9])[^\s"']+)?""",
        // JSON: "password": "Wert"
        $$"""({{Passwort}}["'][ ]?:[ ]?["']){{Offen}}[^"'\n]{4,}""",
        // Passwort → Wert, Passwort - Wert, DB_PASS=Wert, PSK: Wert, Community: Wert
        $$"""((?:{{Passwort}}|{{Mehrdeutig}})[ \t]*(?:[:=→|]|[-=]>|[-–][ ])[ \t]*["']?){{Offen}}{{Auffaellig}}[^\s"']{6,}""",
        // Passwort lautet Wert
        $$"""({{Passwort}}[^\n:=]{0,30}?\b(?:lautet|ist|is|auf|zu|to)\b[ \t]*){{Offen}}{{Auffaellig}}[^\s"']{6,}""",
        // api_key=Wert, Bearer Wert, Passwort Wert
        $$"""((?:{{Schluesselwort}}|{{Passwort}})\b["']?[ \t]*[:=]?[ \t]*["']?){{Offen}}(?=[^\s"']*[0-9!$%&#@+*])[^\s"']{8,}""",
        $$"""({{Passwort}}[ \t]+){{Offen}}{{Passwortartig}}[^\s"']{6,}""",
        // Formular: Bezeichnung auf einer Zeile, Wert allein auf der nächsten
        $$"""((?:{{Schluesselwort}}|{{Passwort}})[^\n]{0,20}\n[ \t]*){{Offen}}{{Auffaellig}}[^\s"']{6,}(?=[ \t]*(?:\n|\z))""",
        $$"""({{Passwort}}[^\n:=]{0,20}[:=][ \t]*\n[ \t]*){{Offen}}[^\s"']{6,}(?=[ \t]*(?:\n|\z))""",
        // Die OCR liest Formulare auch spaltenweise: erst die Bezeichnungen, dann die Werte
        $$"""({{Passwort}}[^\n]{0,45}\n(?:[^\n]{0,60}\n){0,3}?[ \t]*){{Offen}}{{Passwortartig}}\S{8,}(?=[ \t]*(?:\n|\z))""",
        // Benutzer: admin / Wert
        $$"""((?:benutzer(?:name)?|user(?:name)?|login|konto|account)[ \t]*[:=][ \t]*[^\s/|]+[ \t]*[/|][ \t]*){{Offen}}{{Passwortartig}}\S{8,}""",
        // admin / Wert, ohne Bezeichnung
        $$"""((?<![\w/.\\-])(?:admin(?:istrator)?|root|user|benutzer|sa)[ ]?/[ ]?){{Offen}}{{Passwortartig}}\S{8,}""",
        // https://user:Wert@host und curl -u user:Wert
        $$"""(://[^/\s:@]+:){{Offen}}[^/\s@]+(?=@)""",
        $$"""((?:\bcurl[ ]?-u|[ ]-u|--user)[ =]?["']?[^\s:"']+:){{Offen}}[^\s"']{4,}""",
        // Hex nur mit Bezeichnung, sonst verschwindet jeder Git-Hash
        $$"""((?:schl(?:ü|ue)ssel|\bkey|secret|token)\b[^\n]{0,15}[ \t:=\n]){{Offen}}[0-9a-f]{24,}(?![0-9a-z])""",
        // BitLocker und ähnliche Wiederherstellungsschlüssel, auch über zwei Zeilen
        $$"""()(?<![0-9])(?:[0-9]{6}[ ]?-\s?){3,}[0-9]{6}(?![0-9])""",
        // Wiederherstellungscodes
        $$"""((?:wiederherstellungs|backup|recovery|notfall|ersatz|sicherungs)[ -]?codes?[^\n]{0,40}\n){{Offen}}{{Codezeile}}(?:\n{{Codezeile}}(?=\n|\z)){0,15}""",
        // Prüfnummer der Karte
        $$"""(\b(?:cvv|cvc)2?\b[^\n0-9\[]{0,10}\n?[ \t]*)[0-9]{3,4}(?![0-9])""",
        // PIN, TAN und Einmalcodes
        $$"""({{Codewort}}[^\n0-9\[]{0,25}\n?[ \t]*)(?:[0-9]{3}[ -][0-9]{3}|[0-9]{4,8})(?![0-9])""",
        $$"""()(?<![0-9])[0-9]{4,8}(?=[ ](?:als|ist|is|as)[ ][^\n]{0,25}(?:sicherheits|best(?:ä|ae)tigungs|verifizierungs|security|verification)[ -]?code)""",
        $$"""()(?<![0-9])[0-9]{4,8}(?=[ ](?:ist|is)[ ](?:ihr|dein|your)[^\n]{0,25}(?:code|pin))""",
    ]);

    private static readonly Regex AhvNummer = R($$"""(?<![0-9.])756([. ]?)[0-9]{4}\1[0-9]{4}\1[0-9]{2}(?![0-9])""");
    private static readonly Regex Ziffern = R($$"""(?<![0-9])(?:[0-9][ \u00a0-]{0,2}){12,18}[0-9](?![0-9])""");
    private static readonly Regex AhvGelesen = R($$"""(?<![0-9.])756[ .,]{1,2}\n?{{Z}}{4}[ .,]{1,2}\n?{{Z}}{4}[ .,]{1,2}\n?{{Z}}{2}(?![0-9])""");
    private static readonly Regex KarteGelesen = R($$"""(?<![0-9A-Za-z.])(?=(?:[^0-9\n]*[0-9]){6})(?:2[2-7]|[3-6]{{Z}}){{Z}}{1,3}(?:[ \u00a0-]{1,2}{{Z}}{3,5}){1}(?:[ \u00a0-]{1,2}|\n){{Z}}{3,5}[ \u00a0-]{1,2}{{Z}}{3,5}(?![0-9A-Za-z])""");
    private static readonly Regex IbanAnfang = R($$"""(?<![A-Za-z0-9])[A-Z]{2}[ \u00a0]?[0-9OIl]{2}(?=[ \u00a0]?[0-9A-Z])""");
    private static readonly Regex[] IbanGelesen = OhneGrossKlein(
    [
        $$"""((?<![A-Za-z0-9])(?:IBAN[: ]{0,3})?)(?:{{Laender}}|C[ ]H){{Trenner}}{{Z}}[ ]?{{Z}}(?:{{Trenner}}[A-Z]){0,4}(?:{{Trenner}}{{Z}}){10,30}(?![A-Za-z0-9])""",
        $$"""(\bIBAN\b[^\n0-9\[]{0,12})(?:[0-9]{{Trenner}}){11,}[0-9](?![0-9])""",
    ]);

    /// <summary>Prüfziffer der AHV-Nummer (EAN-13), nötig ohne Punkte.</summary>
    private static bool IstEan(string s) =>
        s.Length == 13 && s.Select((c, i) => (c - '0') * (i % 2 == 1 ? 3 : 1)).Sum() % 10 == 0;

    private static bool IstKarte(string s)
    {
        var z = s.Where(char.IsAsciiDigit).Select(c => c - '0').ToArray();
        if (z.Length is < 13 or > 19 || z[0] is < 2 or > 6) return false;
        return z.Reverse().Select((n, i) => i % 2 == 0 ? n : n > 4 ? n * 2 - 9 : n * 2).Sum() % 10 == 0;
    }

    /// <summary>Längen der Länder, die hier am ehesten vorkommen. Für sie reicht das Muster ohne gültige Prüfziffer.</summary>
    private static readonly Dictionary<string, int> Laengen = new() { ["CH"] = 21, ["LI"] = 21, ["DE"] = 22, ["AT"] = 20, ["FR"] = 27, ["IT"] = 27 };

    private static string IbanSchwaerzen(string t)
    {
        var stellen = new List<(int Von, int Bis)>();
        foreach (Match x in IbanAnfang.Matches(t))
        {
            // Buchstaben und Ziffern ab hier sammeln, einzelne Leerzeichen dazwischen sind erlaubt
            var zeichen = new StringBuilder();
            var ende = new List<int>();
            var luecke = false;
            int? umbruch = null;
            var land = t.Substring(x.Index, 2);
            var hatLaenge = Laengen.TryGetValue(land, out var soll);
            for (var i = x.Index; i < t.Length && zeichen.Length < 34; i++)
            {
                var c = t[i];
                if (char.IsAsciiLetterOrDigit(c)) { zeichen.Append(c); ende.Add(i + 1); luecke = false; }
                else if (c is ' ' or '\u00a0' && !luecke) luecke = true;
                // Ein Zeilenumbruch mitten in einer bei uns üblichen IBAN
                else if (c == '\n' && umbruch is null && hatLaenge && zeichen.Length >= 8 && zeichen.Length < soll) { umbruch = zeichen.Length; luecke = true; }
                else break;
            }
            var z = zeichen.ToString();
            bool Grenze(int n) => ende[n - 1] >= t.Length || !IstWortzeichen(t[ende[n - 1]]);
            var laenge = 0;
            if (hatLaenge && z.Length >= soll)
            {
                var ziffern = z[2..soll].Count(c => char.IsAsciiDigit(c) || "OIlSB".Contains(c));
                // Über zwei Zeilen strenger, dort kann auch etwas anderes folgen
                if (umbruch is null ? ziffern >= (soll - 2) * 6 / 10 : Grenze(soll) && (ziffern >= soll - 3 || Gueltig(z[..soll]))) laenge = soll;
            }
            for (var n = Math.Min(z.Length, umbruch ?? z.Length); laenge == 0 && n >= 15; n--)
                if (Grenze(n) && Gueltig(z[..n])) laenge = n;
            if (laenge == 0) continue;
            var (von, bis) = (x.Index, ende[laenge - 1]);
            // Zwei Treffer können sich überlappen („AT12 CH93 0076 …“), dann zusammen ersetzen
            if (stellen.Count > 0 && von < stellen[^1].Bis) stellen[^1] = (stellen[^1].Von, Math.Max(bis, stellen[^1].Bis));
            else stellen.Add((von, bis));
        }
        var neu = new StringBuilder(t);
        foreach (var (von, bis) in Enumerable.Reverse(stellen)) neu.Remove(von, bis - von).Insert(von, Iban);
        return neu.ToString();
    }

    private static bool IstWortzeichen(char c) => char.IsLetterOrDigit(c) || char.GetUnicodeCategory(c)
        is UnicodeCategory.NonSpacingMark or UnicodeCategory.SpacingCombiningMark or UnicodeCategory.EnclosingMark
        or UnicodeCategory.LetterNumber or UnicodeCategory.OtherNumber;

    /// <summary>Prüfziffer nach ISO 13616 (Rest 1 bei Division durch 97).</summary>
    private static bool Gueltig(string z)
    {
        var rest = 0;
        foreach (var c in z[4..] + z[..4])
            rest = char.IsAsciiDigit(c) ? (rest * 10 + c - '0') % 97 : (rest * 100 + char.ToUpperInvariant(c) - 'A' + 10) % 97;
        return rest == 1;
    }
}
