// Konfiguration.swift – Einstellungen aus einstellungen.json
// Kontext: Benutzerkontext. Fehlende Werte nehmen den Standard, die Datei darf also unvollständig sein.

import Foundation

public struct Konfiguration: Codable, Equatable, Sendable {
    /// Sekunden zwischen zwei Screenshots am Netz.
    public var intervallSekunden: Double = 2
    /// Sekunden zwischen zwei Screenshots im Akkubetrieb.
    public var intervallAkkuSekunden: Double = 4
    /// Anteil abweichender dHash-Bits (0…1), ab dem ein Frame als geändert gilt.
    public var changeThreshold: Double = 0.012
    /// Höchstens so viele Sekunden ohne gespeicherten Frame, auch wenn sich nichts ändert.
    public var heartbeatSekunden: Double = 60
    /// Länge eines Videosegments in Minuten (ausgerichtet auf die Uhrzeit).
    public var segmentMinuten: Double = 5
    /// Zielbreite im Video in Pixel, bezogen auf 16:9: 1920 heisst Full HD (kurze Seite 1080) für jedes Format. Kleinere Bildschirme werden nicht vergrössert.
    public var zielBreite: Int = 1920
    /// HEVC-Qualität 0…1 (VideoToolbox, konstante Qualität).
    public var hevcQualitaet: Double = 0.6
    /// Höchster Abstand zwischen Keyframes in Frames.
    public var keyframeIntervall: Int = 60
    /// Sprachen für Vision.
    public var ocrSprachen: [String] = ["de-DE", "en-US"]
    /// "genau" (accurate) oder "schnell" (fast).
    public var ocrStufe: String = "genau"
    /// Höchstens so viele Original-Frames warten im Speicher auf OCR. Weitere werden später aus dem Video nachgeholt.
    public var ocrWarteschlangeMax: Int = 3
    /// Bundle-ID von Chronos. Die Aufnahme hat dieselbe mit „.aufnahme“ am Ende.
    public static let eigeneID = "ch.netwolk.chronos"
    /// Ausgeschlossene Apps (Bundle-IDs). Ihre Fenster werden aus dem Bild entfernt.
    public var excludedBundleIDs: [String] = [
        "com.1password.1password",
        "com.1password.1password7",
        "com.agilebits.onepassword7",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.apple.systempreferences",
        "com.apple.SystemSettings",
        eigeneID,
        "com.andyotto.flashback",
    ]
    /// Fenster mit diesen Teilen im Titel werden aus dem Bild entfernt (Gross-/Kleinschreibung egal).
    public var excludedWindowTitles: [String] = ["Private Browsing", "Incognito", "InPrivate", "Private Window",
                                                 "Privates Surfen", "Inkognito", "Privates Fenster"]
    /// Retention in Tagen (Phase 2: täglicher Job; Phase 1: `chronos aufraeumen`).
    public var retentionTage: Int = 365
    /// Harter Speicherdeckel in GB.
    public var speicherDeckelGB: Double = 180

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let s = Konfiguration()
        intervallSekunden = try c.decodeIfPresent(Double.self, forKey: .intervallSekunden) ?? s.intervallSekunden
        intervallAkkuSekunden = try c.decodeIfPresent(Double.self, forKey: .intervallAkkuSekunden) ?? s.intervallAkkuSekunden
        changeThreshold = try c.decodeIfPresent(Double.self, forKey: .changeThreshold) ?? s.changeThreshold
        heartbeatSekunden = try c.decodeIfPresent(Double.self, forKey: .heartbeatSekunden) ?? s.heartbeatSekunden
        segmentMinuten = try c.decodeIfPresent(Double.self, forKey: .segmentMinuten) ?? s.segmentMinuten
        zielBreite = try c.decodeIfPresent(Int.self, forKey: .zielBreite) ?? s.zielBreite
        hevcQualitaet = try c.decodeIfPresent(Double.self, forKey: .hevcQualitaet) ?? s.hevcQualitaet
        keyframeIntervall = try c.decodeIfPresent(Int.self, forKey: .keyframeIntervall) ?? s.keyframeIntervall
        ocrSprachen = try c.decodeIfPresent([String].self, forKey: .ocrSprachen) ?? s.ocrSprachen
        ocrStufe = try c.decodeIfPresent(String.self, forKey: .ocrStufe) ?? s.ocrStufe
        ocrWarteschlangeMax = try c.decodeIfPresent(Int.self, forKey: .ocrWarteschlangeMax) ?? s.ocrWarteschlangeMax
        excludedBundleIDs = try c.decodeIfPresent([String].self, forKey: .excludedBundleIDs) ?? s.excludedBundleIDs
        excludedWindowTitles = try c.decodeIfPresent([String].self, forKey: .excludedWindowTitles) ?? s.excludedWindowTitles
        retentionTage = try c.decodeIfPresent(Int.self, forKey: .retentionTage) ?? s.retentionTage
        speicherDeckelGB = try c.decodeIfPresent(Double.self, forKey: .speicherDeckelGB) ?? s.speicherDeckelGB
    }

    /// Liest die Datei. Fehlt sie, gilt der Standard. Ist sie kaputt, wird ein Fehler geworfen.
    public static func laden(_ url: URL) throws -> Konfiguration {
        guard FileManager.default.fileExists(atPath: url.path) else { return Konfiguration() }
        return try JSONDecoder().decode(Konfiguration.self, from: Data(contentsOf: url))
    }

    /// Schreibt die Datei nur, wenn sie noch fehlt (Vorlage mit allen Standardwerten).
    public static func vorlageSchreiben(_ url: URL) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(Konfiguration()).write(to: url, options: .atomic)
    }

    /// Prüft, ob ein Fenstertitel privat ist.
    public func istPrivat(titel: String?) -> Bool {
        guard let t = titel?.lowercased(), !t.isEmpty else { return false }
        return excludedWindowTitles.contains { t.contains($0.lowercased()) }
    }

    public struct SichtbaresFenster: Equatable, Sendable {
        public let id: UInt32
        public let bundleID: String?
        public let titel: String?

        public init(id: UInt32, bundleID: String?, titel: String?) { self.id = id; self.bundleID = bundleID; self.titel = titel }
    }

    /// Ist nach dem Screenshot ein geschütztes Fenster (ausgeschlossene App oder privater Titel) sichtbar, das im
    /// Ausschluss des Screenshots fehlte? Dann kann es im Bild sein, und der Frame wird verworfen.
    public func unbekanntGeschuetzt(_ fenster: [SichtbaresFenster], ausgeschlossen: Set<UInt32>) -> Bool {
        fenster.contains { !ausgeschlossen.contains($0.id) && (istAusgeschlossen(bundleID: $0.bundleID) || istPrivat(titel: $0.titel)) }
    }

    public func istAusgeschlossen(bundleID: String?) -> Bool {
        guard let b = bundleID else { return false }
        // Chronos selbst nie aufnehmen, auch wenn der Eintrag in einstellungen.json fehlt
        return b == Self.eigeneID || b.hasPrefix(Self.eigeneID + ".") || excludedBundleIDs.contains(b)
    }
}
