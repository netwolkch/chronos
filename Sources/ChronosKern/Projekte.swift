// Projekte.swift – Zeit pro Projekt an einem Tag: Abschnitte, gemerkte Zuordnungen (projekte.json), Summen
// Kontext: Benutzerkontext. Reine Logik und eine eigene Datei, nur die Oberfläche schreibt sie. PROTOTYP, nur Mac.
// Regeln:
//   - Die KI ordnet höchstens Abschnitte einem Namen zu, gerechnet wird immer hier. Die Summe über alles ist gleich
//     wie in der Tagesübersicht, was niemand zuordnet, bleibt als «nicht zugeordnet» sichtbar.
//   - Was von Hand zugeordnet ist, geht vor der KI.
//   - Gemerkte Zuordnungen überleben die Aufnahmen (dafür sind sie da) und enthalten einen Teil des Fenstertitels.

import Foundation

/// Ein Fenster ohne Unterbruch im Vordergrund.
public struct Tagesabschnitt: Identifiable, Equatable, Sendable {
    /// Ein Frame aus der Mitte: Er zeigt das Fenster eher fertig geladen als der erste.
    public let id: Int64
    public let zeit: Double
    public let von: Double
    public let bis: Double
    public let sekunden: Double
    public let appName: String?
    public let bundleID: String?
    /// Einzeilig, leer wenn unbekannt.
    public let titel: String
    public let displayID: String?

    /// Gleiches Fenster: gleiche App, gleicher Titel.
    public var fenster: String { (bundleID ?? appName ?? "") + "\u{1}" + titel }

    /// `frames`: ein Bildschirm, zeitlich sortiert. Dauer pro Frame wie in `Tagesuebersicht`.
    public static func bilden(_ frames: [FrameInfo], luecke: Double = 150) -> [Tagesabschnitt] {
        var liste: [Tagesabschnitt] = []
        var anfang = 0, sekunden = 0.0
        for (i, f) in frames.enumerated() {
            let n = i + 1 < frames.count ? frames[i + 1] : nil
            let abstand = n.map { $0.zeit - f.zeit } ?? .infinity
            let dauer = abstand > luecke ? 2 : abstand
            sekunden += dauer
            let titel = Tagesuebersicht.einzeilig(f.fensterTitel ?? "")
            if let n, abstand <= luecke, n.bundleID == f.bundleID, n.appName == f.appName, Tagesuebersicht.einzeilig(n.fensterTitel ?? "") == titel { continue }
            let mitte = frames[(anfang + i) / 2]
            liste.append(Tagesabschnitt(id: mitte.id, zeit: mitte.zeit, von: frames[anfang].zeit, bis: f.zeit + dauer, sekunden: sekunden,
                                        appName: f.appName, bundleID: f.bundleID, titel: titel, displayID: f.displayID))
            anfang = i + 1
            sekunden = 0
        }
        return liste
    }
}

// MARK: Gedächtnis

/// Eine Zuordnung von Hand: für künftige Tage gemerkt oder nur für einen Tag.
public struct Projektregel: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var projekt: String
    public var appName: String?
    public var bundleID: String?
    /// Teil des Fenstertitels, Gross- und Kleinschreibung egal. Leer: jedes Fenster der App.
    public var titel: String
    /// JJJJ-MM-TT: gilt nur an diesem Tag und nur für genau diesen Titel.
    public var tag: String?
    public var erstellt: Double

    public init(projekt: String, fuer a: Tagesabschnitt, titel: String, tag: String? = nil, erstellt: Double = Date().timeIntervalSince1970) {
        id = UUID().uuidString.lowercased()
        self.projekt = Tagesuebersicht.einzeilig(projekt)
        appName = a.appName; bundleID = a.bundleID
        self.titel = Tagesuebersicht.einzeilig(titel)
        self.tag = tag
        self.erstellt = erstellt
    }

    public func gilt(_ a: Tagesabschnitt, tag t: String) -> Bool {
        guard (bundleID ?? appName) == (a.bundleID ?? a.appName) else { return false }
        if let tag { return tag == t && titel == a.titel }
        return titel.isEmpty || a.titel.range(of: titel, options: .caseInsensitive) != nil
    }
}

extension [Projektregel] {
    /// Nur für den Tag vor gemerkt, sonst gilt die neuste.
    public func passende(_ a: Tagesabschnitt, tag: String) -> Projektregel? {
        filter { $0.gilt(a, tag: tag) }.max { ($0.tag == nil ? 0 : 1, $0.erstellt) < ($1.tag == nil ? 0 : 1, $1.erstellt) }
    }

    /// Alle Projektnamen, alphabetisch und ohne Doppelte.
    public var projektnamen: [String] {
        var gesehen = Set<String>()
        return sorted { $0.erstellt > $1.erstellt }.map(\.projekt).filter { gesehen.insert(Projekttag.schluessel($0)).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

public struct ProjektSpeicher: Sendable {
    public let ablage: Ablage
    public init(ablage: Ablage) { self.ablage = ablage }

    /// Wirft bei unlesbarer Datei: Als leer behandelt, überschriebe die nächste Änderung alles Gemerkte.
    public func lesen() throws -> [Projektregel] {
        guard FileManager.default.fileExists(atPath: ablage.projekte.path) else { return [] }
        return try JSONDecoder().decode([Projektregel].self, from: Data(contentsOf: ablage.projekte))
    }

    /// Ersetzt eine frühere Zuordnung für dasselbe Fenster (gleiche App, gleicher Titelteil, gleicher Tag).
    @discardableResult
    public func setzen(_ r: Projektregel) throws -> [Projektregel] {
        try aendern { l in
            l.removeAll { ($0.bundleID ?? $0.appName) == (r.bundleID ?? r.appName) && $0.titel.lowercased() == r.titel.lowercased() && $0.tag == r.tag }
            l.append(r)
        }
    }

    @discardableResult
    public func entfernen(_ id: String) throws -> [Projektregel] { try aendern { $0.removeAll { $0.id == id } } }

    private func aendern(_ block: (inout [Projektregel]) -> Void) throws -> [Projektregel] {
        try ablage.anlegen()
        var l = try lesen()
        block(&l)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(l).write(to: ablage.projekte, options: .atomic)
        return l
    }
}

// MARK: Zuordnung der KI

/// Was die KI zu einem Tag geliefert hat. Enthält keine Zeiten: Die rechnet Chronos.
public struct Projektvorschlag: Equatable, Sendable {
    public var projekt: [Int64: String] = [:]
    /// Ein Satz pro Projekt, Schlüssel wie `Projekttag.schluessel`.
    public var taetigkeit: [String: String] = [:]
    public init() {}

    /// Liest {"projekte":[{"name":"…","taetigkeit":"…","abschnitte":[4711]}]}, auch mit Text oder Codezaun darum herum.
    /// Unbekannte Nummern fallen weg, bei doppelten gilt die erste Nennung. nil: keine brauchbare Antwort.
    public init?(antwort: String, bekannt: Set<Int64>) {
        guard let a = antwort.firstIndex(of: "{"), let b = antwort.lastIndex(of: "}"), a < b,
              let o = (try? JSONSerialization.jsonObject(with: Data(antwort[a...b].utf8))) as? [String: Any],
              let liste = o["projekte"] as? [[String: Any]] else { return nil }
        for p in liste {
            let name = Tagesuebersicht.einzeilig(p["name"] as? String ?? "")
            guard !name.isEmpty else { continue }
            var neu = false
            for w in p["abschnitte"] as? [Any] ?? [] {
                // Manche Modelle schicken „F4711“ oder Zahlen als Text
                let id = (w as? NSNumber)?.int64Value ?? (w as? String).flatMap { Int64($0.trimmingCharacters(in: CharacterSet(charactersIn: "[]F "))) }
                guard let id, bekannt.contains(id), projekt[id] == nil else { continue }
                projekt[id] = String(name.prefix(80))
                neu = true
            }
            let t = Tagesuebersicht.einzeilig(p["taetigkeit"] as? String ?? "")
            if neu, !t.isEmpty { taetigkeit[Projekttag.schluessel(String(name.prefix(80)))] = String(t.prefix(300)) }
        }
    }
}

// MARK: Ergebnis

/// Der Tag nach Projekt: gemerkte Zuordnungen zuerst, dann der Vorschlag der KI, der Rest bleibt offen.
public struct Projekttag: Equatable, Sendable {
    public struct Fenster: Identifiable, Equatable, Sendable {
        public var id: String
        public var abschnitte: [Tagesabschnitt]
        /// Nach dieser Zuordnung von Hand, nil bei einem Vorschlag der KI.
        public var regel: Projektregel?
        public var sekunden: Double { abschnitte.reduce(0) { $0 + $1.sekunden } }
        /// Der längste Abschnitt, dorthin springt die Zeitleiste.
        public var laengster: Tagesabschnitt { abschnitte.max { $0.sekunden < $1.sekunden }! }
    }

    public struct Projekt: Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var taetigkeit: String?
        public var fenster: [Fenster]
        public var sekunden: Double { fenster.reduce(0) { $0 + $1.sekunden } }
    }

    /// Längste zuerst.
    public var projekte: [Projekt] = []
    public var offen: [Fenster] = []
    public var sekunden: Double { projekte.reduce(offenSekunden) { $0 + $1.sekunden } }
    public var offenSekunden: Double { offen.reduce(0) { $0 + $1.sekunden } }

    public static func schluessel(_ name: String) -> String { name.trimmingCharacters(in: .whitespaces).lowercased() }

    public init(abschnitte: [Tagesabschnitt], tag: String, regeln: [Projektregel], vorschlag: Projektvorschlag = Projektvorschlag()) {
        // Von Hand geschriebene Namen gehen vor der Schreibweise der KI
        var namen = Dictionary(regeln.map { (Self.schluessel($0.projekt), $0) }, uniquingKeysWith: { $0.erstellt > $1.erstellt ? $0 : $1 }).mapValues(\.projekt)
        var nach: [String: [String: Fenster]] = [:]
        for a in abschnitte {
            let regel = regeln.passende(a, tag: tag)
            let name = regel?.projekt ?? vorschlag.projekt[a.id]
            let k = name.map(Self.schluessel) ?? ""
            if let name, namen[k] == nil { namen[k] = name }
            nach[k, default: [:]][a.fenster, default: Fenster(id: a.fenster, abschnitte: [], regel: regel)].abschnitte.append(a)
        }
        func sortiert(_ f: [String: Fenster]) -> [Fenster] { f.values.sorted { ($1.sekunden, $0.id) < ($0.sekunden, $1.id) } }
        offen = sortiert(nach.removeValue(forKey: "") ?? [:])
        projekte = nach.map { Projekt(id: $0, name: namen[$0] ?? $0, taetigkeit: vorschlag.taetigkeit[$0], fenster: sortiert($1)) }
            .sorted { ($1.sekunden, $0.id) < ($0.sekunden, $1.id) }
    }

    /// Zum Kopieren.
    public func text(titel: String) -> String {
        var z = ["\(titel) · \(Tagesuebersicht.dauer(sekunden))", ""]
        z += projekte.map { "\($0.name): \(Tagesuebersicht.dauer($0.sekunden))" + ($0.taetigkeit.map { " · \($0)" } ?? "") }
        if !offen.isEmpty { z.append(L("Nicht zugeordnet", "Unassigned") + ": " + Tagesuebersicht.dauer(offenSekunden)) }
        return z.joined(separator: "\n")
    }
}
