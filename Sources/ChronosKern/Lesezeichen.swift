// Lesezeichen.swift – gemerkte Stellen der Zeitleiste mit Notiz, in lesezeichen.json im Datenordner
// Kontext: Benutzerkontext. Eigene Datei, weil nur die Aufnahme in index.db schreibt. Die Oberfläche setzt und entfernt
// Lesezeichen, die Aufnahme (oder die CLI) räumt nach jedem Löschen auf. lesezeichen.lock verhindert, dass beide zugleich schreiben.
// Regel: Ein Lesezeichen hält keine Aufnahme fest. Verschwindet das Bild (Aufbewahrung, Speicherdeckel, Löschen),
// verschwindet auch das Lesezeichen, samt Notiz und Fenstertitel.

import Foundation

public struct Lesezeichen: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// Aufnahmezeit des Bilds. Mit dem Bildschirm zusammen eindeutig, anders als die ID in der Datenbank, die neu vergeben werden kann.
    public var zeit: Double
    public var displayID: String?
    public var appName: String?
    public var bundleID: String?
    public var titel: String?
    public var notiz: String
    public var erstellt: Double

    public init(frame f: FrameInfo, notiz: String) {
        id = UUID().uuidString.lowercased()
        zeit = f.zeit; displayID = f.displayID; appName = f.appName; bundleID = f.bundleID; titel = f.fensterTitel
        self.notiz = notiz
        erstellt = Date().timeIntervalSince1970
    }

    public func gilt(zeit t: Double, displayID d: String?) -> Bool { d == displayID && abs(zeit - t) < 0.001 }
}

public struct LesezeichenSpeicher: Sendable {
    public struct Belegt: LocalizedError {
        public var errorDescription: String? { L("Die Lesezeichen sind gerade belegt. Versuche es nochmals.", "The bookmarks are busy. Please try again.") }
    }

    public let ablage: Ablage
    public init(ablage: Ablage) { self.ablage = ablage }

    /// Neueste Stelle zuerst. Wirft bei unlesbarer Datei: Als leere Liste behandelt, überschriebe die nächste Änderung sie.
    public func lesen() throws -> [Lesezeichen] {
        guard FileManager.default.fileExists(atPath: ablage.lesezeichen.path) else { return [] }
        return try JSONDecoder().decode([Lesezeichen].self, from: Data(contentsOf: ablage.lesezeichen)).sorted { $0.zeit > $1.zeit }
    }

    /// Setzt ein Lesezeichen. Hat das Bild schon eines, ändert sich nur die Notiz.
    @discardableResult
    public func setzen(_ f: FrameInfo, notiz: String) throws -> [Lesezeichen] {
        let n = notiz.trimmingCharacters(in: .whitespacesAndNewlines)
        return try aendern { l in
            if let i = l.firstIndex(where: { $0.gilt(zeit: f.zeit, displayID: f.displayID) }) { l[i].notiz = n } else { l.append(Lesezeichen(frame: f, notiz: n)) }
        }
    }

    @discardableResult
    public func entfernen(_ id: String) throws -> [Lesezeichen] { try aendern { $0.removeAll { $0.id == id } } }

    /// Entfernt Lesezeichen, deren Bild es nicht mehr gibt.
    func aufraeumen(_ db: SQLiteDB) throws {
        guard try !lesen().isEmpty else { return }
        try aendern { l in
            l = try l.filter { z in
                try db.zahl("SELECT count(*) FROM frame f JOIN segment s ON s.id = f.segment_id WHERE f.captured_at BETWEEN ? AND ? AND s.display_id IS ?",
                            [z.zeit - 0.001, z.zeit + 0.001, z.displayID]) > 0
            }
        }
    }

    private func aendern(_ block: (inout [Lesezeichen]) throws -> Void) throws -> [Lesezeichen] {
        try ablage.anlegen()
        var sperre = Sperre.versuchen(ablage.lesezeichenSperre)
        for _ in 0..<40 where sperre == nil {
            Thread.sleep(forTimeInterval: 0.05)
            sperre = Sperre.versuchen(ablage.lesezeichenSperre)
        }
        guard let sperre else { throw Belegt() }
        defer { sperre.freigeben() }
        let alt = try lesen()
        var neu = alt
        try block(&neu)
        neu.sort { $0.zeit > $1.zeit }
        guard neu != alt else { return neu }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(neu).write(to: ablage.lesezeichen, options: .atomic)
        return neu
    }
}
