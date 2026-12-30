// Zustand.swift – Zustandsdatei und Messprotokoll der laufenden Aufnahme
// Kontext: Benutzerkontext. Die Aufnahme schreibt, `status` und `messung` lesen.
//
// zustand.json  aktueller Zustand, alle ~10 s überschrieben (Berechtigungen gelten für den
//               Aufnahme-Prozess, nicht für das Terminal, in dem `status` läuft)
// messung.jsonl eine Zeile pro Minute, Grundlage für `chronos messung`

import Foundation

public struct Zustand: Codable, Sendable {
    public enum Lage: String, Codable, Sendable {
        /// ausgelassen: Auf allen Bildschirmen liegt eine ausgeschlossene App oder ein privates Fenster vorne (Name in `meldung`)
        case laeuft, ausgelassen, pausiert, gesperrt, bildschirmschoner, keineBerechtigung, keineFrames, beendet
    }

    public var pid: Int32
    public var gestartet: Double
    public var aktualisiert: Double
    public var lage: Lage
    public var meldung: String?
    public var berechtigungBildschirm: Bool
    public var letzterScreenshot: Double?
    public var letzterFrame: Double?
    public var pauseBis: Double?
    public var aufAkku: Bool
    public var intervall: Double
    public var bildschirme: [String]
    public var ausfuehrbar: String

    public func schreiben(_ url: URL) {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? e.encode(self).write(to: url, options: .atomic)
    }

    public static func lesen(_ url: URL) -> Zustand? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Zustand.self, from: d)
    }
}

/// Eine Zeile im Messprotokoll (pro Minute).
public struct Messpunkt: Codable, Sendable {
    public var t: Double            // Ende des Messfensters (Unix-Zeit)
    public var dauer: Double        // Länge des Messfensters in s
    public var cpu: Double          // Prozent eines Kerns im Fenster
    public var ramMB: Double        // phys_footprint am Ende
    public var screenshots: Int     // aufgenommene Screenshots (alle Bildschirme)
    public var gespeichert: Int     // davon gespeichert
    public var heartbeat: Int       // davon nur wegen Heartbeat
    public var ocrFertig: Int
    public var ocrNachgeholt: Int
    public var ocrUebersprungen: Int
    public var ocrSekunden: Double
    public var ocrRueckstand: Int64
    public var aktiv: Bool          // wurde im Fenster aufgenommen (nicht gesperrt/pausiert)
    public var akku: Bool
    public var aufnahmeMs: Double   // mittlere Dauer pro Screenshot inkl. Hash und Encoding

    public static func lesen(_ url: URL, seit: Double) -> [Messpunkt] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let d = JSONDecoder()
        return text.split(separator: "\n").compactMap { try? d.decode(Messpunkt.self, from: Data($0.utf8)) }.filter { $0.t >= seit }
    }

    public func anhaengen(_ url: URL) {
        guard var zeile = try? JSONEncoder().encode(self) else { return }
        zeile.append(0x0A)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(zeile); try? h.close()
        } else {
            try? zeile.write(to: url)
        }
    }
}
