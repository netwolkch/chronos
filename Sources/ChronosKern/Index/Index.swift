// Index.swift – schreibender Zugriff auf index.db
// Kontext: Benutzerkontext, im Prozess `chronos aufnahme`.
// Alle Zugriffe laufen über eine serielle Queue, damit Aufnahme und OCR sich nicht in die Quere kommen.

import Foundation

public struct NeuerFrame: Sendable {
    public var segmentID: Int64
    public var pts: Double
    public var capturedAt: Double
    public var bundleID: String?
    public var appName: String?
    public var fensterTitel: String?
    public var url: String?

    public init(segmentID: Int64, pts: Double, capturedAt: Double, bundleID: String?, appName: String?,
                fensterTitel: String?, url: String?) {
        self.segmentID = segmentID; self.pts = pts; self.capturedAt = capturedAt
        self.bundleID = bundleID; self.appName = appName; self.fensterTitel = fensterTitel; self.url = url
    }
}

public struct OffenerFrame: Sendable {
    public let frameID: Int64
    public let segmentPfad: String
    public let pts: Double
    public let capturedAt: Double
    public let displayID: String?
    public let appName: String?
    public let fensterTitel: String?
}

public enum OCRStatus: Int64 { case offen = 0, fertig = 1, fehler = 2 }

public final class Index: @unchecked Sendable {
    public let db: SQLiteDB
    private let queue = DispatchQueue(label: "ch.netwolk.chronos.index")

    public init(pfad: String) throws {
        db = try SQLiteDB(pfad: pfad)
        try Schema.einrichten(db)
    }

    private func sync<T>(_ block: () throws -> T) rethrows -> T { try queue.sync(execute: block) }

    /// Führt einen Block exklusiv auf der Verbindung aus (gleiche Queue wie alle anderen Zugriffe).
    /// Im Block keine anderen Index-Methoden aufrufen (Deadlock), nur `db` direkt.
    public func exklusiv<T>(_ block: (SQLiteDB) throws -> T) rethrows -> T { try sync { try block(db) } }

    // MARK: Segmente

    public func segmentAnlegen(pfad: String, start: Double, breite: Int, hoehe: Int,
                               displayID: String?, displayName: String?) throws -> Int64 {
        try sync {
            try db.abfrage("INSERT INTO segment(path, started_at, width, height, display_id, display_name) VALUES (?,?,?,?,?,?)",
                           [pfad, start, breite, hoehe, displayID, displayName])
            return db.letzteID
        }
    }

    public func segmentAbschliessen(id: Int64, ende: Double) throws {
        try sync {
            try db.abfrage("UPDATE segment SET ended_at = ?, finalized = 1 WHERE id = ?", [ende, id])
        }
    }

    /// Segmente, die beim letzten Lauf nicht abgeschlossen wurden (Absturz), als abgeschlossen markieren.
    /// Die Videodatei ist dank fragmentiertem MOV bis auf die letzten Sekunden lesbar.
    @discardableResult
    public func offeneSegmenteAbschliessen() throws -> Int {
        try sync {
            try db.abfrage("""
                UPDATE segment SET finalized = 1,
                  ended_at = COALESCE(ended_at, (SELECT max(captured_at) FROM frame WHERE segment_id = segment.id), started_at)
                WHERE finalized = 0
                """)
            return db.geaendert
        }
    }

    public func pfadVergeben(_ pfad: String) throws -> Bool {
        try sync { try db.zahl("SELECT count(*) FROM segment WHERE path = ?", [pfad]) > 0 }
    }

    // MARK: Frames

    public func frameEinfuegen(_ f: NeuerFrame) throws -> Int64 {
        try sync {
            try db.abfrage("""
                INSERT INTO frame(segment_id, pts, captured_at, app_bundle_id, app_name, window_title, url)
                VALUES (?,?,?,?,?,?,?)
                """, [f.segmentID, f.pts, f.capturedAt, f.bundleID, f.appName, f.fensterTitel, f.url])
            return db.letzteID
        }
    }

    /// Text-Hash und Fenstertitel des letzten erkannten Frames auf demselben Bildschirm vor `vor`.
    public func vorgaengerText(displayID: String?, vor: Double) throws -> (hash: String?, titel: String?)? {
        try sync {
            let z = try db.abfrage("""
                SELECT f.text_hash, f.window_title FROM frame f JOIN segment s ON s.id = f.segment_id
                WHERE s.display_id IS ? AND f.captured_at < ? AND f.ocr_state = 1
                ORDER BY f.captured_at DESC LIMIT 1
                """, [displayID, vor])
            guard let r = z.first else { return nil }
            return (r.s(0), r.s(1))
        }
    }

    /// Speichert das OCR-Ergebnis. `indexieren == false`: Text gleich wie beim Vorgänger, keine neue FTS-Zeile.
    public func ocrSpeichern(frameID: Int64, text: String, textHash: String, boxes: Data,
                             indexieren: Bool, appName: String?, fensterTitel: String?) throws {
        try sync {
            try db.transaktion {
                try db.abfrage("UPDATE frame SET text_hash = ?, boxes = ?, ocr_state = 1 WHERE id = ?",
                               [textHash, boxes, frameID])
                // Frame inzwischen gelöscht (chronos loeschen, Retention): keine verwaiste FTS-Zeile anlegen.
                if indexieren && db.geaendert > 0 {
                    try db.abfrage("INSERT OR REPLACE INTO frame_text(rowid, text, app_name, window_title) VALUES (?,?,?,?)",
                                   [frameID, text, appName, fensterTitel])
                }
            }
        }
    }

    public func ocrFehler(frameID: Int64) throws {
        try sync { try db.abfrage("UPDATE frame SET ocr_state = 2 WHERE id = ?", [frameID]) }
    }

    /// Frames ohne OCR in abgeschlossenen Segmenten, älteste zuerst.
    public func offeneFrames(limit: Int, ausser: Set<Int64> = []) throws -> [OffenerFrame] {
        try sync {
            try db.abfrage("""
                SELECT f.id, s.path, f.pts, f.captured_at, s.display_id, f.app_name, f.window_title
                FROM frame f JOIN segment s ON s.id = f.segment_id
                WHERE f.ocr_state = 0 AND s.finalized = 1
                ORDER BY f.id LIMIT ?
                """, [limit + ausser.count]).compactMap { r in
                guard let id = r.i(0), !ausser.contains(id) else { return nil }
                return OffenerFrame(frameID: id, segmentPfad: r.s(1) ?? "", pts: r.d(2) ?? 0, capturedAt: r.d(3) ?? 0,
                                    displayID: r.s(4), appName: r.s(5), fensterTitel: r.s(6))
            }.prefix(limit).map { $0 }
        }
    }

    public func ocrRueckstand() throws -> Int64 {
        try sync { try db.zahl("SELECT count(*) FROM frame WHERE ocr_state = 0") }
    }

    public func checkpoint() {
        sync { _ = try? db.abfrage("PRAGMA wal_checkpoint(TRUNCATE)") }
    }
}
