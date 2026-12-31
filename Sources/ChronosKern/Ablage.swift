// Ablage.swift – Pfade im Datenordner
// Kontext: Benutzerkontext. Alle Daten liegen unter ~/Library/Application Support/Chronos.

import Foundation

public struct Ablage: Sendable {
    /// Wurzel des Datenordners.
    public let ordner: URL

    /// Standard: ~/Library/Application Support/Chronos.
    /// Überschreibbar mit der Umgebungsvariable CHRONOS_DIR (für Tests).
    public static func standard() -> Ablage {
        if let eigen = ProcessInfo.processInfo.environment["CHRONOS_DIR"], !eigen.isEmpty {
            return Ablage(ordner: URL(fileURLWithPath: (eigen as NSString).expandingTildeInPath, isDirectory: true))
        }
        let basis = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Ablage(ordner: basis.appendingPathComponent("Chronos", isDirectory: true))
    }

    public init(ordner: URL) { self.ordner = ordner }

    public var datenbank: URL { ordner.appendingPathComponent("index.db") }
    public var videoOrdner: URL { ordner.appendingPathComponent("video", isDirectory: true) }
    public var einstellungen: URL { ordner.appendingPathComponent("einstellungen.json") }
    /// Einstellungen der KI (ohne API-Schlüssel, der liegt im Schlüsselbund).
    public var ki: URL { ordner.appendingPathComponent("ki.json") }
    public var zustand: URL { ordner.appendingPathComponent("zustand.json") }
    public var pause: URL { ordner.appendingPathComponent("pause-bis") }
    public var messprotokoll: URL { ordner.appendingPathComponent("messung.jsonl") }
    public var pidDatei: URL { ordner.appendingPathComponent("aufnahme.pid") }
    /// flock-Sperre der laufenden Aufnahme (siehe Sperre.swift).
    public var sperre: URL { ordner.appendingPathComponent("aufnahme.lock") }
    /// Lesezeichen der Zeitleiste und ihre Schreibsperre (Lesezeichen.swift).
    public var lesezeichen: URL { ordner.appendingPathComponent("lesezeichen.json") }
    public var lesezeichenSperre: URL { ordner.appendingPathComponent("lesezeichen.lock") }
    /// Zuordnungen von Fenstern zu Projekten (Projekte.swift), nur von der UI geschrieben.
    public var projekte: URL { ordner.appendingPathComponent("projekte.json") }
    /// Aufträge an die Aufnahme (Löschen, Aufräumen) und ihre Ergebnisse.
    public var auftraege: URL { ordner.appendingPathComponent("auftraege", isDirectory: true) }
    /// Zeitpunkt der letzten automatischen Retention (Unix-Zeit als Text).
    public var retentionZuletzt: URL { ordner.appendingPathComponent("retention-zuletzt") }
    /// Logordner: ~/Library/Logs/Chronos (unabhängig von CHRONOS_DIR).
    public static var logOrdner: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Chronos", isDirectory: true)
    }

    /// Absoluter Pfad zu einem relativ gespeicherten Segmentpfad.
    public func absolut(_ relativ: String) -> URL { ordner.appendingPathComponent(relativ) }

    /// Liegt ein Segmentpfad aus der Datenbank sicher unter `video/`? Vor dem Löschen prüfen.
    public static func segmentPfadSicher(_ relativ: String) -> Bool {
        let teile = relativ.split(separator: "/", omittingEmptySubsequences: false)
        return relativ.hasPrefix("video/") && !relativ.contains("\\") && !teile.contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    /// Legt den Datenordner mit Rechten 700 an.
    public func anlegen() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: ordner, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: videoOrdner, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
    }
}
