// Log.swift – Protokoll über os_log
// Kontext: Benutzerkontext. Anzeigen mit:
//   log stream --predicate 'subsystem == "ch.netwolk.chronos"' --level info

import Foundation
import os

public enum Log {
    public static let subsystem = "ch.netwolk.chronos"
    public static let aufnahme = Logger(subsystem: subsystem, category: "aufnahme")
    public static let speicher = Logger(subsystem: subsystem, category: "speicher")
    public static let ocr = Logger(subsystem: subsystem, category: "ocr")
    public static let index = Logger(subsystem: subsystem, category: "index")
    public static let kontext = Logger(subsystem: subsystem, category: "kontext")

    /// Wenn gesetzt, gehen wichtige Meldungen zusätzlich auf stderr (Vordergrund-Betrieb).
    nonisolated(unsafe) public static var aufKonsole = false

    public static func konsole(_ text: String) {
        guard aufKonsole else { return }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        FileHandle.standardError.write(Data("[\(f.string(from: Date()))] \(text)\n".utf8))
    }
}
