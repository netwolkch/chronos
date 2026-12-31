// Auftraege.swift – Aufträge an die laufende Aufnahme (Löschen, Aufräumen)
// Kontext: Benutzerkontext. Die Aufnahme ist der einzige Schreiber von index.db und hält offene
// Segmente. CLI und UI schreiben deshalb einen Auftrag als Datei, die Aufnahme holt ihn im Takt ab,
// führt ihn aus und legt das Ergebnis daneben. Läuft keine Aufnahme, führt der Aufrufer selbst aus.
//
//   auftraege/<id>.auftrag.json    von CLI/UI geschrieben
//   auftraege/<id>.ergebnis.json   von der Aufnahme geschrieben, danach löscht sie den Auftrag

import Foundation

public struct Auftrag: Codable, Sendable, Equatable {
    public enum Art: String, Codable, Sendable { case loeschen, aufraeumen }
    public var id: String
    public var art: Art
    public var von: Double?
    public var bis: Double?
    public var trocken: Bool
    public var erstellt: Double

    public init(art: Art, von: Double? = nil, bis: Double? = nil, trocken: Bool = false) {
        id = UUID().uuidString.lowercased()
        self.art = art; self.von = von; self.bis = bis; self.trocken = trocken
        erstellt = Date().timeIntervalSince1970
    }
}

public struct AuftragErgebnis: Codable, Sendable, Equatable {
    public var id: String
    public var ok: Bool
    public var meldung: String?
    public var bericht: RetentionBericht?

    public init(id: String, ok: Bool, meldung: String? = nil, bericht: RetentionBericht? = nil) {
        self.id = id; self.ok = ok; self.meldung = meldung; self.bericht = bericht
    }
}

public enum Auftraege {
    /// Die ID wird Teil eines Dateinamens: nur UUIDs, damit nichts ausserhalb des Ordners landet.
    static func idGueltig(_ id: String) -> Bool { UUID(uuidString: id) != nil }

    static func auftragURL(_ a: Ablage, _ id: String) -> URL { a.auftraege.appendingPathComponent("\(id).auftrag.json") }
    static func ergebnisURL(_ a: Ablage, _ id: String) -> URL { a.auftraege.appendingPathComponent("\(id).ergebnis.json") }

    private static func ordnerAnlegen(_ a: Ablage) throws {
        try FileManager.default.createDirectory(at: a.auftraege, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    public static func einreichen(_ a: Ablage, _ auftrag: Auftrag) throws {
        try ordnerAnlegen(a)
        try JSONEncoder().encode(auftrag).write(to: auftragURL(a, auftrag.id), options: .atomic)
    }

    /// Offene Aufträge, älteste zuerst. Aufträge älter als eine Stunde verfallen (niemand wartet mehr).
    public static func offene(_ a: Ablage, jetzt: Date = Date()) -> [Auftrag] {
        let fm = FileManager.default
        guard let namen = try? fm.contentsOfDirectory(atPath: a.auftraege.path) else { return [] }
        var liste: [Auftrag] = []
        for n in namen where n.hasSuffix(".auftrag.json") {
            let url = a.auftraege.appendingPathComponent(n)
            guard let d = try? Data(contentsOf: url), let auftrag = try? JSONDecoder().decode(Auftrag.self, from: d) else {
                try? fm.removeItem(at: url); continue
            }
            if jetzt.timeIntervalSince1970 - auftrag.erstellt > 3600 || !idGueltig(auftrag.id) { try? fm.removeItem(at: url); continue }
            liste.append(auftrag)
        }
        // Alte Ergebnisse aufräumen
        for n in namen where n.hasSuffix(".ergebnis.json") {
            let url = a.auftraege.appendingPathComponent(n)
            if let m = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
               jetzt.timeIntervalSince(m) > 3600 { try? fm.removeItem(at: url) }
        }
        return liste.sorted { $0.erstellt < $1.erstellt }
    }

    public static func erledigt(_ a: Ablage, _ e: AuftragErgebnis) {
        guard idGueltig(e.id) else { return }
        try? ordnerAnlegen(a)
        try? JSONEncoder().encode(e).write(to: ergebnisURL(a, e.id), options: .atomic)
        try? FileManager.default.removeItem(at: auftragURL(a, e.id))
    }

    public static func ergebnis(_ a: Ablage, id: String) -> AuftragErgebnis? {
        guard let d = try? Data(contentsOf: ergebnisURL(a, id)) else { return nil }
        return try? JSONDecoder().decode(AuftragErgebnis.self, from: d)
    }

    /// Wartet auf das Ergebnis (blockierend). nil nach `timeout`; der Auftrag wird dann zurückgezogen.
    public static func abwarten(_ a: Ablage, id: String, timeout: Double) -> AuftragErgebnis? {
        let ende = Date().addingTimeInterval(timeout)
        while Date() < ende {
            if let e = ergebnis(a, id: id) {
                try? FileManager.default.removeItem(at: ergebnisURL(a, id))
                return e
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        try? FileManager.default.removeItem(at: auftragURL(a, id))
        return nil
    }

    public struct Fehler: LocalizedError {
        let text: String
        public var errorDescription: String? { text }
    }

    /// Löscht [von, bis] über die laufende Aufnahme, sonst direkt in diesem Prozess. Blockiert, nicht im Main-Thread aufrufen.
    public static func loeschen(_ a: Ablage, von: Double, bis: Double, timeout: Double = 60) throws -> RetentionBericht {
        if alteAufnahmeLaeuft(a) {
            throw Fehler(text: L("Die laufende Aufnahme ist eine ältere Version. Starte Chronos neu und versuche es nochmals.", "The running recording is an older version. Restart Chronos and try again."))
        }
        // Mit der Sperre in der Hand kann keine Aufnahme dazwischen starten
        if let sperre = Sperre.versuchen(a.sperre) {
            defer { sperre.freigeben() }
            let index = try Index(pfad: a.datenbank.path)
            _ = try index.offeneSegmenteAbschliessen()
            return try Loeschung(ablage: a, index: index).ausfuehren(von: von, bis: bis)
        }
        let auftrag = Auftrag(art: .loeschen, von: von, bis: bis)
        try einreichen(a, auftrag)
        guard let e = abwarten(a, id: auftrag.id, timeout: timeout) else {
            throw Fehler(text: L("Die Aufnahme hat nicht geantwortet.", "The recorder did not respond."))
        }
        guard e.ok, let b = e.bericht else { throw Fehler(text: e.meldung ?? L("Fehlgeschlagen", "Failed")) }
        return b
    }

    /// Läuft eine Aufnahme, die Aufträge abholt (Phase 2, hält die Sperre)?
    public static func aufnahmeLaeuft(_ a: Ablage) -> Bool { Sperre.gehalten(a.sperre) }

    /// Läuft eine Aufnahme ohne Sperre (Phase 1)? Die holt keine Aufträge ab.
    public static func alteAufnahmeLaeuft(_ a: Ablage) -> Bool {
        guard !aufnahmeLaeuft(a), let z = Zustand.lesen(a.zustand), z.lage != .beendet else { return false }
        return Prozessmessung.laeuft(pid: z.pid)
    }
}
