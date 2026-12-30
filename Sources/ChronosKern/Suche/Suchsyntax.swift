// Suchsyntax.swift – Eingabe im Suchfeld → FTS5-Ausdruck und Filter
// Kontext: Benutzerkontext, reine Logik (testbar).
//
//   wort wort          beide Wörter (UND)
//   "exakte phrase"    Wörter direkt hintereinander
//   SRV-*              Präfix (gilt für das letzte Wort: SRV-FAB-01, SRV-01 …)
//   -wort, -"phrase"   ausschliessen
//   app:teams          nur Apps, deren Name oder Bundle-ID „teams“ enthält (app:"Microsoft Teams")
//
// Jeder Begriff wird als FTS5-Zeichenkette in Anführungszeichen übergeben. Damit sind Sonderzeichen
// wie `C:\Windows`, Bindestriche in Hostnamen, Klammern oder AND/OR/NOT keine FTS-Syntax mehr:
// Der Tokenizer (unicode61) zerlegt sie in Wörter, und die müssen direkt hintereinander stehen.

import Foundation

public struct Suchbegriff: Equatable, Sendable {
    public var text: String
    public var praefix: Bool

    public init(_ text: String, praefix: Bool = false) { self.text = text; self.praefix = praefix }

    /// Hat der Begriff mindestens ein Wortzeichen? Sonst findet FTS5 nichts damit.
    var hatWort: Bool { text.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) } }

    var fts: String {
        let q = "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        return praefix ? q + " *" : q
    }
}

public struct Suchanfrage: Equatable, Sendable {
    public var positiv: [Suchbegriff] = []
    public var negativ: [Suchbegriff] = []
    public var apps: [String] = []

    public init() {}

    public var istLeer: Bool { positiv.isEmpty && apps.isEmpty }

    /// FTS5-Ausdruck für MATCH, oder nil, wenn es keinen positiven Begriff gibt
    /// (FTS5 kann nicht nur ausschliessen).
    public var ftsAusdruck: String? {
        guard !positiv.isEmpty else { return nil }
        var s = positiv.map(\.fts).joined(separator: " AND ")
        if negativ.count == 1 { s += " NOT " + negativ[0].fts }
        else if negativ.count > 1 { s = "(\(s)) NOT (" + negativ.map(\.fts).joined(separator: " OR ") + ")" }
        return s
    }

    /// Begriffe zum Hervorheben im Bild (Kleinbuchstaben, ohne Präfix-Stern). Das UI sucht zuerst den
    /// ganzen Begriff in der Zeile und nur, wenn er dort nicht steht, die einzelnen Wörter.
    public var hervorheben: [String] { positiv.map { $0.text.lowercased() } }

    /// Einzelne Wörter eines Begriffs (Rückfall für das Hervorheben).
    public static func woerter(_ begriff: String) -> [String] {
        begriff.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    public static func lesen(_ eingabe: String) -> Suchanfrage {
        var a = Suchanfrage()
        for roh in zerlegen(eingabe) {
            var t = roh.text
            var negiert = false
            if !roh.inAnfuehrung {
                if t.lowercased().hasPrefix("app:") {
                    let app = String(t.dropFirst(4))
                    if !app.isEmpty { a.apps.append(app) }
                    continue
                }
                if t.hasPrefix("-") && t.count > 1 { negiert = true; t.removeFirst() }
            } else {
                negiert = roh.negiert
                if let app = roh.app { a.apps.append(app); continue }
            }
            var praefix = false
            if !roh.inAnfuehrung && t.hasSuffix("*") { praefix = true; t = String(t.dropLast()) }
            if !roh.inAnfuehrung { t = t.trimmingCharacters(in: CharacterSet(charactersIn: "*")) }
            let b = Suchbegriff(t, praefix: praefix)
            guard b.hatWort else { continue }
            if negiert { a.negativ.append(b) } else { a.positiv.append(b) }
        }
        return a
    }

    struct Roh { var text: String; var inAnfuehrung: Bool; var negiert: Bool; var app: String? }

    /// Zerlegt an Leerzeichen, Anführungszeichen halten Phrasen zusammen ("…", „…“, “…”).
    static func zerlegen(_ s: String) -> [Roh] {
        let oeffnen: Set<Character> = ["\"", "„", "“", "«"]
        let schliessen: Set<Character> = ["\"", "“", "”", "»"]
        var teile: [Roh] = []
        var aktuell = ""
        var i = s.startIndex
        func abschliessen() {
            if !aktuell.isEmpty { teile.append(Roh(text: aktuell, inAnfuehrung: false, negiert: false, app: nil)) }
            aktuell = ""
        }
        while i < s.endIndex {
            let c = s[i]
            if c.isWhitespace { abschliessen(); i = s.index(after: i); continue }
            if oeffnen.contains(c) {
                // Präfix vor dem Anführungszeichen: "-" oder "app:"
                let vor = aktuell
                aktuell = ""
                var j = s.index(after: i)
                var inhalt = ""
                while j < s.endIndex && !schliessen.contains(s[j]) { inhalt.append(s[j]); j = s.index(after: j) }
                i = j < s.endIndex ? s.index(after: j) : j
                let inhaltGetrimmt = inhalt.trimmingCharacters(in: .whitespaces)
                if vor.lowercased() == "app:" {
                    if !inhaltGetrimmt.isEmpty { teile.append(Roh(text: "", inAnfuehrung: true, negiert: false, app: inhaltGetrimmt)) }
                } else if !inhaltGetrimmt.isEmpty {
                    if !vor.isEmpty && vor != "-" { teile.append(Roh(text: vor, inAnfuehrung: false, negiert: false, app: nil)) }
                    teile.append(Roh(text: inhaltGetrimmt, inAnfuehrung: true, negiert: vor == "-", app: nil))
                }
                continue
            }
            aktuell.append(c)
            i = s.index(after: i)
        }
        abschliessen()
        return teile
    }
}
