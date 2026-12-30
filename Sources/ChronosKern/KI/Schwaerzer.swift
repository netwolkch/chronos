// Schwaerzer.swift – ersetzt IBAN, Karten- und AHV-Nummern, API-Schlüssel, Passwörter und Codes im Text, bevor er hinausgeht
// Kontext: Benutzerkontext, reine Logik (testbar). Eine Hilfe, keine Garantie: Der Text kommt aus der OCR, und
// falsch gelesene Zeichen können ein Geheimnis unkenntlich machen. Lieber einmal zu viel schwärzen als zu wenig.
// Immer auf den ganzen Text anwenden und erst danach kürzen, sonst bleibt ein halbes Geheimnis stehen.

import Foundation

public enum Schwaerzer {
    static let iban = "[IBAN geschwärzt]", karte = "[Kartennummer geschwärzt]", ahv = "[AHV-Nummer geschwärzt]", geheim = "[Geheimnis geschwärzt]"

    public static func schwaerzen(_ text: String) -> String {
        var t = text
        // Zuerst die Werte mit Namen: Sie enthalten + und /, die allgemeinen Muster liessen Reste stehen
        for r in befehle { t = ersetzen(t, r) { s, m in s.substring(with: m.range(at: 1)) + geheim } }
        for r in schluessel { t = ersetzen(t, r) { _, _ in geheim } }
        // Nur der Wert, die Bezeichnung bleibt lesbar
        for r in bezeichnet { t = ersetzen(t, r) { s, m in s.substring(with: m.range(at: 1)) + geheim } }
        t = ersetzen(t, ahvNummer) { s, m in
            let z = s.substring(with: m.range)
            return z.contains { !$0.isNumber } || istEAN(z) ? ahv : z
        }
        t = ersetzen(t, ahvGelesen) { _, _ in ahv }
        t = ibanSchwaerzen(t)
        for r in ibanGelesen { t = ersetzen(t, r) { s, m in s.substring(with: m.range(at: 1)) + iban } }
        t = ersetzen(t, ziffern) { s, m in
            let z = s.substring(with: m.range)
            return istKarte(z) ? karte : z
        }
        t = ersetzen(t, karteGelesen) { s, m in
            let z = s.substring(with: m.range), gruppen = z.split { !$0.isLetter && !$0.isNumber }
            // Runde Zahlen nebeneinander sind eine Achse oder Tabelle
            return (15...17).contains(gruppen.map(\.count).reduce(0, +)) && !gruppen.allSatisfy({ $0.last == "0" }) ? karte : z
        }
        return t
    }

    private static func regex(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: o)
    }

    private static let schluessel: [NSRegularExpression] = [
        regex("-----BEGIN [A-Z ]*PRIVATE KEY-----[\\s\\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\\z)"),
        regex("\\beyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}(?:\\.[A-Za-z0-9_-]*)?"),                  // JWT
        regex("\\b(?:sk|pk|rk)[-_][A-Za-z0-9_-]{16,}"),                                               // OpenAI, Anthropic, Stripe
        regex("\\b(?:gh[pousr]_|github_pat_|glpat-|xox[abeprs]-|hf_|npm_)[A-Za-z0-9_-]{10,}"),
        regex("\\b(?:AKIA|ASIA)[0-9A-Z]{13,18}\\b"),                                                     // 16, die OCR verliert Zeichen
        regex("\\bAIza[0-9A-Za-z_-]{30,}"),
        regex("\\bSG\\.[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}"),                                          // SendGrid
        // Ohne jede Bezeichnung: Gross, klein, Ziffer und Sonderzeichen in einem Wort. Punkt, Schrägstrich und = fehlen
        // in der Liste, sonst träfe es Adressen, Pfade und Code. „admin@SRV-01“ bleibt
        regex("(?<![^\\s\"'„“«(|])(?=\\S*[0-9])(?=\\S*[a-z])(?=\\S*[A-Z])(?=\\S*[!$&#*?+@])(?![@&]|[A-Za-z]&|[a-z0-9_-]+@[A-Z0-9_-]+(?![A-Za-z0-9!$%&#*?+@_-]))[A-Za-zäöüÄÖÜ0-9!$%&#*?+@_-]{8,40}(?![^\\s\"'“”»)|,;.])"),
        regex("(?<![A-Za-z0-9_.~-])[A-Za-z0-9_.-]{3,4}Q~[A-Za-z0-9_.~-]{20,}"),                          // Entra ID (Azure)
        regex("\\$(?:[0-9][a-z]?|y|argon2[a-z]*)\\$[^\\s:\"']{8,}|\\$[0-9][a-z]?S[^\\s:\"']*\\$[^\\s:\"']{8,}"),                                       // Hashes von Passwörtern
        regex("(?<![A-Z0-9-])(?=[A-Z-]*[0-9])[A-Z0-9]{5}(?:-[A-Z0-9]{5}){4}(?![A-Z0-9-])"),              // Lizenzschlüssel
        regex("(?<![A-Za-z0-9+/])(?=[A-Za-z+/]*[0-9])[A-Za-z0-9+/]{30,}={1,2}"),                         // Base64
        // Lange Zufallszeichen mit Ziffern, Gross- und Kleinbuchstaben
        regex("(?<![A-Za-z0-9_-])(?=[A-Za-z0-9_-]*[0-9])(?=[A-Za-z0-9_-]*[a-z])(?=[A-Za-z0-9_-]*[A-Z])[A-Za-z0-9_-]{32,}"),
    ]

    // Bausteine für Werte mit Bezeichnung. Ein schon geschwärzter Wert bleibt stehen (KITuer schwärzt ein zweites Mal).
    private static let offen = "(?!\\[(?:Geheimnis|IBAN|Kartennummer|AHV-Nummer) geschwärzt)"
    private static let passwort = "(?:passwor[dt]|kennwort|passwd|passphrase|pwd|(?<![a-z])pw|mot de passe|pre-?shared[ -]?key)"
    /// Nur mit Trennzeichen und auffälligem Wert, die Wörter haben auch andere Bedeutungen
    private static let mehrdeutig = "(?:(?<![a-z])pass|(?<![a-z])psk|community|(?:wlan|wi-?fi|netzwerk|sicherheits|geheimer)[ -]?schl(?:ü|ue)ssel)"
    private static let schluesselwort = "(?:api[ _-]?key|secret[ _-]?key|api[ _-]?schl(?:ü|ue)ssel|secret|token|bearer)"
    /// Ziffer irgendwo oder Sonderzeichen vor dem Ende („falsch!“ ist kein Passwort)
    private static let auffaellig = "(?=[^\\s\"']*[0-9]|[^\\s\"']*[!$%&#@+*][^\\s\"'])"
    /// Gross- und Kleinbuchstaben oder Sonderzeichen, dazu eine Ziffer
    private static let passwortartig = "(?=\\S*[0-9])(?=\\S*[a-zA-Z])(?=(?-i:\\S*[a-z]\\S*[A-Z]|\\S*[A-Z]\\S*[a-z])|\\S*[!$%&#@+*])"
    private static let codewort = "(?:(?:best(?:ä|ae)tigungs|sicherheits|verifizierungs|verification|security|einmal|one-time|single-use|reset|login|anmelde|zugangs|access|auth[a-z]*|2fa|mfa|sms)[ -]?(?:code|pin|passcode)|(?:ihr|dein|your)[ ]code|(?-i:\\b(?:PIN[12]?|[mM]?TAN|OTP)\\b)|\\bpin-?code|\\bpuk[12]?\\b|schl(?:ü|ue)ssel(?:box|safe|tresor)|(?<![a-z0-9_-])(?<!(?:exit|error|fehler|status|return|response|http|zip|plz|land)[ -])code(?=[ ]?:)|(?:t(?:ü|ue)r|alarm|safe|tresor|zutritts|geb(?:ä|ae)ude)[ -]?code)"

    /// Befehle, Konfigurationen und Adressen. Gruppe 1 bleibt stehen, der Rest wird ersetzt.
    private static let befehle: [NSRegularExpression] = [
        // AccountKey=, SharedAccessKey=, aws_secret_access_key =, PrivateKey = (WireGuard)
        "((?:accountkey|sharedaccesskey|access[ _]?key|privatekey|presharedkey|client[ _]?secret)[ \\t]*[=:][ \\t]*[\"']?)\(offen)[A-Za-z0-9+/_~.=|-]{16,}",
        "([?&]sig=)\(offen)[^&\\s]{8,}",
        "(authorization:[ ]*basic[ ]+)\(offen)\\S{8,}",
        "(cookie:[ ]*[^\\s=;]+=)\(offen)[^\\n]{8,}",
        "(hooks\\.slack\\.com/services/|webhook\\.office\\.com/)\(offen)\\S{8,}",
        // Cisco, Fortinet: password 7 …, secret 5 …, set password ENC …, snmp-server community …, radius … key …
        "(\\b(?:password|passwd|secret|psksecret|passphrase)[ ]+(?:ENC|[0-9])[ ]+)\(offen)\(auffaellig)\\S{6,}",
        "(\\bsnmp-server[ ]+community[ ]+)\(offen)\\S{4,}",
        "(\\b(?:radius|tacacs)[^\\n]{0,60}\\bkey[ ]+(?:[0-9][ ]+)?)\(offen)\\S{4,}",
        // Windows und Unix: Passwort als Argument
        "(/user:\\S+[ ]+)\(offen)(?!/)\\S{4,}",
        "(convertto-securestring[ ]+(?:-string[ ]+)?[\"'])\(offen)[^\"'\\n]{4,}",
        "(\\bmysql(?:dump|admin)?\\b[^\\n]{0,60}[ ]-p)\(offen)\\S{4,}",
        "(\\b(?:sshpass|psexec)\\b[^\\n]{0,80}?[ ]-p[ ]*[\"']?)\(offen)[^\\s\"']{4,}",
        // WLAN-Netzwerkschlüssel der Router: 20 Ziffern, oft in Vierergruppen
        "((?:wlan|wi-?fi|netzwerk|wpa)[ -]?(?:netzwerk)?schl(?:ü|ue)ssel[ ]?(?:\\([^)\\n]{0,12}\\))?[ \\t:]*\\n?[ \\t]*)\(offen)[0-9]{4}(?:[ ]?[0-9]{4}){2,7}(?![0-9])",
        "(app[ -]?passwor[dt][^\\n]{0,40}?[ \\t:]*\\n?[ \\t]*)(?-i:[a-z]{4}(?:[ ][a-z]{4}){3})(?![a-z])",
        // Schlüssel für die Anmeldung in zwei Schritten: JBSW Y3DP …
        "((?:schl(?:ü|ue)ssel|\\bkey|secret)[ \\t]*[:=]?\\s*)(?-i:(?=[A-Z ]*[2-7])(?:[A-Z2-7]{4}[ ]?){4,})(?![A-Za-z0-9])",
    ].map { regex($0, .caseInsensitive) }
    /// Mehrere Zeilen mit Codes unter einer Überschrift
    private static let codezeile = "[ \\t]*(?=[^\\n]*[0-9])(?:[0-9]{1,2}[.)][ ]+)?[a-z0-9]{4,10}(?:[ -]{1,4}[a-z0-9]{4,10}){0,7}[ \\t]*"

    /// Gruppe 1 bleibt stehen, der Rest wird ersetzt.
    private static let bezeichnet: [NSRegularExpression] = [
        // Passwort: Wert · Passwort (neu): Wert · Passwort für admin = Wert. Ein Leerzeichen im Wert (OCR) geht mit, wenn eine Ziffer folgt
        "(\(passwort)[^\\n:=]{0,30}[:=][ \\t]*[\"']?)\(offen)[^\\s\"';]{4,}(?:[ ](?=[^\\s\"']*[0-9])[^\\s\"']+)?",
        // JSON: "password": "Wert"
        "(\(passwort)[\"'][ ]?:[ ]?[\"'])\(offen)[^\"'\\n]{4,}",
        // Passwort → Wert, Passwort - Wert, DB_PASS=Wert, PSK: Wert, Community: Wert
        "((?:\(passwort)|\(mehrdeutig))[ \\t]*(?:[:=→|]|[-=]>|[-–][ ])[ \\t]*[\"']?)\(offen)\(auffaellig)[^\\s\"']{6,}",
        // Passwort lautet Wert
        "(\(passwort)[^\\n:=]{0,30}?\\b(?:lautet|ist|is|auf|zu|to)\\b[ \\t]*)\(offen)\(auffaellig)[^\\s\"']{6,}",
        // api_key=Wert, Bearer Wert, Passwort Wert
        "((?:\(schluesselwort)|\(passwort))\\b[\"']?[ \\t]*[:=]?[ \\t]*[\"']?)\(offen)(?=[^\\s\"']*[0-9!$%&#@+*])[^\\s\"']{8,}",
        "(\(passwort)[ \\t]+)\(offen)\(passwortartig)[^\\s\"']{6,}",
        // Formular: Bezeichnung auf einer Zeile, Wert allein auf der nächsten
        "((?:\(schluesselwort)|\(passwort))[^\\n]{0,20}\\n[ \\t]*)\(offen)\(auffaellig)[^\\s\"']{6,}(?=[ \\t]*(?:\\n|\\z))",
        "(\(passwort)[^\\n:=]{0,20}[:=][ \\t]*\\n[ \\t]*)\(offen)[^\\s\"']{6,}(?=[ \\t]*(?:\\n|\\z))",
        // Die OCR liest Formulare auch spaltenweise: erst die Bezeichnungen, dann die Werte
        "(\(passwort)[^\\n]{0,45}\\n(?:[^\\n]{0,60}\\n){0,3}?[ \\t]*)\(offen)\(passwortartig)\\S{8,}(?=[ \\t]*(?:\\n|\\z))",
        // Benutzer: admin / Wert
        "((?:benutzer(?:name)?|user(?:name)?|login|konto|account)[ \\t]*[:=][ \\t]*[^\\s/|]+[ \\t]*[/|][ \\t]*)\(offen)\(passwortartig)\\S{8,}",
        // admin / Wert, ohne Bezeichnung
        "((?<![\\w/.\\\\-])(?:admin(?:istrator)?|root|user|benutzer|sa)[ ]?/[ ]?)\(offen)\(passwortartig)\\S{8,}",
        // https://user:Wert@host und curl -u user:Wert
        "(://[^/\\s:@]+:)\(offen)[^/\\s@]+(?=@)",
        "((?:\\bcurl[ ]?-u|[ ]-u|--user)[ =]?[\"']?[^\\s:\"']+:)\(offen)[^\\s\"']{4,}",
        // Hex nur mit Bezeichnung, sonst verschwindet jeder Git-Hash
        "((?:schl(?:ü|ue)ssel|\\bkey|secret|token)\\b[^\\n]{0,15}[ \\t:=\\n])\(offen)[0-9a-f]{24,}(?![0-9a-z])",
        // BitLocker und ähnliche Wiederherstellungsschlüssel, auch über zwei Zeilen
        "()(?<![0-9])(?:[0-9]{6}[ ]?-\\s?){3,}[0-9]{6}(?![0-9])",
        // Wiederherstellungscodes
        "((?:wiederherstellungs|backup|recovery|notfall|ersatz|sicherungs)[ -]?codes?[^\\n]{0,40}\\n)\(offen)\(codezeile)(?:\\n\(codezeile)(?=\\n|\\z)){0,15}",
        // Prüfnummer der Karte
        "(\\b(?:cvv|cvc)2?\\b[^\\n0-9\\[]{0,10}\\n?[ \\t]*)[0-9]{3,4}(?![0-9])",
        // PIN, TAN und Einmalcodes
        "(\(codewort)[^\\n0-9\\[]{0,25}\\n?[ \\t]*)(?:[0-9]{3}[ -][0-9]{3}|[0-9]{4,8})(?![0-9])",
        "()(?<![0-9])[0-9]{4,8}(?=[ ](?:als|ist|is|as)[ ][^\\n]{0,25}(?:sicherheits|best(?:ä|ae)tigungs|verifizierungs|security|verification)[ -]?code)",
        "()(?<![0-9])[0-9]{4,8}(?=[ ](?:ist|is)[ ](?:ihr|dein|your)[^\\n]{0,25}(?:code|pin))",
    ].map { regex($0, .caseInsensitive) }
    private static let ahvNummer = regex("(?<![0-9.])756([. ]?)[0-9]{4}\\1[0-9]{4}\\1[0-9]{2}(?![0-9])")
    private static let ziffern = regex("(?<![0-9])(?:[0-9][ \\u00a0-]{0,2}){12,18}[0-9](?![0-9])")

    // Falsch gelesen: Ziffern als Buchstaben, eine zu viel oder zu wenig, andere Trennzeichen. Ohne Prüfziffer, dafür
    // muss die Gliederung stimmen.
    private static let z = "[0-9OoIlSB]"
    private static let ahvGelesen = regex("(?<![0-9.])756[ .,]{1,2}\\n?\(z){4}[ .,]{1,2}\\n?\(z){4}[ .,]{1,2}\\n?\(z){2}(?![0-9])")
    private static let karteGelesen = regex("(?<![0-9A-Za-z.])(?=(?:[^0-9\\n]*[0-9]){6})(?:2[2-7]|[3-6]\(z))\(z){1,3}(?:[ \\u00a0-]{1,2}\(z){3,5}){1}(?:[ \\u00a0-]{1,2}|\\n)\(z){3,5}[ \\u00a0-]{1,2}\(z){3,5}(?![0-9A-Za-z])")
    private static let ibanGelesen: [NSRegularExpression] = {
        let trenner = "[ .\\u00a0-]{0,2}"
        let laender = "(?:CH|LI|DE|AT|FR|IT|ES|PT|NL|BE|LU|GB|IE|DK|SE|NO|FI|PL|CZ|SK|SI|HR|HU|RO|BG|GR|EE|LV|LT|MT|CY|MC|SM|TR|RS)"
        return [
            // Höchstens vier Buchstaben für die Bank (NL, GB, IT), danach nur Ziffern
            regex("((?<![A-Za-z0-9])(?:IBAN[: ]{0,3})?)(?:\(laender)|C[ ]H)\(trenner)\(z)[ ]?\(z)(?:\(trenner)[A-Z]){0,4}(?:\(trenner)\(z)){10,30}(?![A-Za-z0-9])", .caseInsensitive),
            // Mit Bezeichnung reicht eine lange Zahl, auch ohne Land oder abgeschnitten
            regex("(\\bIBAN\\b[^\\n0-9\\[]{0,12})(?:[0-9]\(trenner)){11,}[0-9](?![0-9])", .caseInsensitive),
        ]
    }()

    private static func ersetzen(_ t: String, _ r: NSRegularExpression, _ neu: (NSString, NSTextCheckingResult) -> String) -> String {
        let s = t as NSString
        let treffer = r.matches(in: t, range: NSRange(location: 0, length: s.length))
        guard !treffer.isEmpty else { return t }
        let m = NSMutableString(string: t)
        for x in treffer.reversed() { m.replaceCharacters(in: x.range, with: neu(s, x)) }
        return m as String
    }

    /// Prüfziffer der AHV-Nummer (EAN-13), nötig ohne Punkte: Sonst wäre jede lange Zahl mit 756 verdächtig.
    private static func istEAN(_ s: String) -> Bool {
        let z = s.compactMap(\.wholeNumberValue)
        return z.count == 13 && z.enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 1 ? 3 : 1) } % 10 == 0
    }

    // MARK: Kartennummern

    static func istKarte(_ s: String) -> Bool {
        let z = s.compactMap(\.wholeNumberValue)
        guard (13...19).contains(z.count), (2...6).contains(z[0]) else { return false }
        var summe = 0
        for (i, n) in z.reversed().enumerated() {
            let d = i % 2 == 1 ? n * 2 : n
            summe += d > 9 ? d - 9 : d
        }
        return summe % 10 == 0
    }

    // MARK: IBAN

    /// Längen der Länder, die hier am ehesten vorkommen. Für sie reicht das Muster ohne gültige Prüfziffer, weil die
    /// OCR leicht eine Ziffer falsch liest.
    private static let laengen = ["CH": 21, "LI": 21, "DE": 22, "AT": 20, "FR": 27, "IT": 27]
    private static let ibanAnfang = regex("(?<![A-Za-z0-9])[A-Z]{2}[ \\u00a0]?[0-9OIl]{2}(?=[ \\u00a0]?[0-9A-Z])")

    private static func ibanSchwaerzen(_ t: String) -> String {
        let s = t as NSString
        var stellen: [NSRange] = []
        for x in ibanAnfang.matches(in: t, range: NSRange(location: 0, length: s.length)) {
            // Buchstaben und Ziffern ab hier sammeln, einzelne Leerzeichen dazwischen sind erlaubt
            var zeichen: [Character] = [], ende: [Int] = []
            var i = x.range.location, luecke = false, umbruch: Int?
            while i < s.length, zeichen.count < 34 {
                let c = Character(UnicodeScalar(s.character(at: i)) ?? "\u{0}")
                if c.isASCII, c.isLetter || c.isNumber { zeichen.append(c); ende.append(i + 1); luecke = false }
                else if c == " " || c == "\u{a0}", !luecke { luecke = true }
                // Ein Zeilenumbruch mitten in einer bei uns üblichen IBAN
                else if c == "\n", umbruch == nil, let n = laengen[String(zeichen.prefix(2))], (8..<n).contains(zeichen.count) { umbruch = zeichen.count; luecke = true }
                else { break }
                i += 1
            }
            func grenze(_ n: Int) -> Bool {
                let e = ende[n - 1]
                guard e < s.length, let u = UnicodeScalar(s.character(at: e)) else { return true }
                return !CharacterSet.alphanumerics.contains(u)
            }
            var laenge: Int?
            if let n = laengen[String(zeichen.prefix(2))], zeichen.count >= n {
                let ziffern = zeichen[2..<n].filter { $0.isNumber || "OIlSB".contains($0) }.count
                // Über zwei Zeilen strenger, dort kann auch etwas anderes folgen
                if umbruch == nil ? ziffern >= (n - 2) * 6 / 10 : grenze(n) && (ziffern >= n - 3 || gueltig(zeichen.prefix(n))) { laenge = n }
            }
            if laenge == nil, zeichen.count >= 15 {
                laenge = (15...zeichen.count).reversed().first { (umbruch == nil || $0 <= umbruch!) && grenze($0) && gueltig(zeichen.prefix($0)) }
            }
            if let n = laenge {
                let stelle = NSRange(location: x.range.location, length: ende[n - 1] - x.range.location)
                // Zwei Treffer können sich überlappen („AT12 CH93 0076 …“), dann zusammen ersetzen
                if let l = stellen.last, stelle.location < NSMaxRange(l) { stellen[stellen.count - 1] = NSUnionRange(l, stelle) }
                else { stellen.append(stelle) }
            }
        }
        let m = NSMutableString(string: t)
        for r in stellen.reversed() { m.replaceCharacters(in: r, with: iban) }
        return m as String
    }

    /// Prüfziffer nach ISO 13616 (Rest 1 bei Division durch 97).
    static func gueltig(_ z: ArraySlice<Character>) -> Bool {
        let a = Array(z)
        var rest = 0
        for c in a[4...] + a[..<4] {
            guard c.isASCII, let v = Int(String(c), radix: 36) else { return false }
            rest = (rest * (v > 9 ? 100 : 10) + v) % 97
        }
        return rest == 1
    }
}
