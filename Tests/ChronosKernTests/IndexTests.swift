// IndexTests.swift – Schema (verbindlich), FTS, Retention, Konfiguration, OCR
import Foundation
import Testing
@testable import ChronosKern

@Suite struct SchemaTests {
    func spalten(_ db: SQLiteDB, _ t: String) throws -> [String] {
        try db.abfrage("PRAGMA table_info(\(t))").compactMap { $0.s(1) }
    }

    @Test func schemaWieVorgabe() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let idx = try Index(pfad: o.appendingPathComponent("index.db").path)
        #expect(try spalten(idx.db, "segment") == ["id", "path", "started_at", "ended_at", "width", "height",
                                                   "finalized", "display_id", "display_name"])
        #expect(try spalten(idx.db, "frame") == ["id", "segment_id", "pts", "captured_at", "app_bundle_id", "app_name",
                                                 "window_title", "url", "text_hash", "ocr_state", "boxes"])
        #expect(try spalten(idx.db, "frame_text") == ["text", "app_name", "window_title"])
        let indizes = Set(try idx.db.abfrage("SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'").compactMap { $0.s(0) })
        #expect(indizes == ["idx_frame_time", "idx_frame_segment", "idx_frame_pending", "idx_frame_app",
                            "idx_segment_started", "idx_segment_display"])
        #expect(try idx.db.zahl("PRAGMA auto_vacuum") == 2)
        #expect(try idx.db.wert("PRAGMA journal_mode") as? String == "wal")
        let fts = try idx.db.wert("SELECT sql FROM sqlite_master WHERE name = 'frame_text'") as? String
        #expect(fts?.contains("remove_diacritics 2") == true)
        // Zweites Öffnen ist idempotent
        _ = try Index(pfad: o.appendingPathComponent("index.db").path)
    }

    @Test func frameTextUeberRowidUndCascade() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let idx = try Index(pfad: o.appendingPathComponent("index.db").path)
        let s = try idx.segmentAnlegen(pfad: "video/a.mov", start: 0, breite: 10, hoehe: 10, displayID: "D", displayName: "X")
        let f = try idx.frameEinfuegen(NeuerFrame(segmentID: s, pts: 0, capturedAt: 1, bundleID: "b", appName: "Safari",
                                                  fensterTitel: "Zürich", url: "https://x.ch"))
        try idx.ocrSpeichern(frameID: f, text: "Grüezi Müller", textHash: "h", boxes: Data("[]".utf8), indexieren: true,
                             appName: "Safari", fensterTitel: "Zürich")
        let id = try idx.db.zahl("SELECT f.id FROM frame_text t JOIN frame f ON f.id = t.rowid WHERE frame_text MATCH 'muller'")
        #expect(id == f)
        #expect(try idx.db.zahl("SELECT ocr_state FROM frame WHERE id = ?", [f]) == 1)
        #expect(try idx.ocrRueckstand() == 0)
        try idx.db.exec("DELETE FROM segment")
        #expect(try idx.db.zahl("SELECT count(*) FROM frame") == 0)
    }

    @Test func offeneSegmenteNachAbsturz() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let idx = try Index(pfad: o.appendingPathComponent("index.db").path)
        let s = try idx.segmentAnlegen(pfad: "video/a.mov", start: 100, breite: 10, hoehe: 10, displayID: nil, displayName: nil)
        _ = try idx.frameEinfuegen(NeuerFrame(segmentID: s, pts: 50, capturedAt: 150, bundleID: nil, appName: nil, fensterTitel: nil, url: nil))
        #expect(try idx.offeneSegmenteAbschliessen() == 1)
        let r = try idx.db.abfrage("SELECT finalized, ended_at FROM segment").first!
        #expect(r.i(0) == 1 && r.d(1) == 150)
        #expect(try idx.offeneFrames(limit: 10).count == 1)
    }
}

@Suite struct RetentionTests {
    /// Legt pro Tag ein Segment mit 2 Frames und einer Videodatei von `bytes` an.
    func befuellen(_ ablage: Ablage, _ idx: Index, tage: [Double], bytes: Int = 1_000_000) throws {
        let planer = SegmentPlaner(dauerMinuten: 5)
        for t in tage {
            let pfad = planer.pfad(start: t, bildschirm: "d1")
            let url = ablage.absolut(pfad)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: bytes).write(to: url)
            let s = try idx.segmentAnlegen(pfad: pfad, start: t, breite: 10, hoehe: 10, displayID: "D", displayName: nil)
            for i in 0..<2 {
                let f = try idx.frameEinfuegen(NeuerFrame(segmentID: s, pts: Double(i), capturedAt: t + Double(i), bundleID: nil,
                                                          appName: "A", fensterTitel: nil, url: nil))
                try idx.ocrSpeichern(frameID: f, text: "wort\(Int(t))", textHash: "\(t)", boxes: Data(), indexieren: true,
                                     appName: "A", fensterTitel: nil)
            }
        }
    }

    @Test func loeschtNachAlter() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let ablage = Ablage(ordner: o); try ablage.anlegen()
        let idx = try Index(pfad: ablage.datenbank.path)
        let jetzt = Date()
        let alt = jetzt.addingTimeInterval(-400 * 86_400).timeIntervalSince1970
        let neu = jetzt.addingTimeInterval(-10 * 86_400).timeIntervalSince1970
        try befuellen(ablage, idx, tage: [alt, neu])
        let r = Retention(ablage: ablage, index: idx)

        let trocken = try r.ausfuehren(tage: 365, deckelBytes: nil, jetzt: jetzt, trocken: true)
        #expect(trocken.segmente == 1 && trocken.frames == 2)
        #expect(try idx.db.zahl("SELECT count(*) FROM segment") == 2)

        let b = try r.ausfuehren(tage: 365, deckelBytes: nil, jetzt: jetzt)
        #expect(b.segmente == 1 && b.frames == 2 && !b.wegenDeckel)
        #expect(try idx.db.zahl("SELECT count(*) FROM segment") == 1)
        #expect(try idx.db.zahl("SELECT count(*) FROM frame") == 2)
        #expect(try idx.db.zahl("SELECT count(*) FROM frame_text") == 2)   // FTS mit gelöscht
        #expect(try idx.db.zahl("SELECT count(*) FROM frame_text WHERE frame_text MATCH ?", ["wort\(Int(alt))"]) == 0)
        let pfadAlt = SegmentPlaner(dauerMinuten: 5).pfad(start: alt, bildschirm: "d1")
        #expect(!FileManager.default.fileExists(atPath: ablage.absolut(pfadAlt).path))
        #expect(!FileManager.default.fileExists(atPath: ablage.absolut(pfadAlt).deletingLastPathComponent().path))
    }

    @Test func speicherdeckelLoeschtAeltesteTageAberNieHeute() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let ablage = Ablage(ordner: o); try ablage.anlegen()
        let idx = try Index(pfad: ablage.datenbank.path)
        let jetzt = Date()
        let tage = [5, 4, 3, 2, 1, 0].map { jetzt.addingTimeInterval(-Double($0) * 86_400).timeIntervalSince1970 }
        try befuellen(ablage, idx, tage: tage, bytes: 1_000_000)
        idx.checkpoint()   // WAL leeren, sonst zählt er mehrere MB mit
        let r = Retention(ablage: ablage, index: idx)
        // 6 × ~1 MB + DB; Deckel 3,5 MB → die 3 ältesten Tage fallen weg
        let b = try r.ausfuehren(tage: 365, deckelBytes: 3_500_000, jetzt: jetzt)
        #expect(b.wegenDeckel)
        #expect(b.segmente == 3)
        let rest = try idx.db.abfrage("SELECT started_at FROM segment ORDER BY started_at").compactMap { $0.d(0) }
        #expect(rest == Array(tage.suffix(3)))
        // Deckel kleiner als heute allein: heute bleibt trotzdem
        let c = try r.ausfuehren(tage: 365, deckelBytes: 1, jetzt: jetzt)
        #expect(c.segmente == 2)
        #expect(try idx.db.zahl("SELECT count(*) FROM segment") == 1)
    }
}

@Suite struct KonfigurationTests {
    @Test func teilweiseDatei() throws {
        let k = try JSONDecoder().decode(Konfiguration.self, from: Data(#"{"changeThreshold":0.02}"#.utf8))
        #expect(k.changeThreshold == 0.02)
        #expect(k.intervallSekunden == 2 && k.heartbeatSekunden == 60 && k.retentionTage == 365)
    }

    @Test func privateFenster() {
        let k = Konfiguration()
        #expect(k.istPrivat(titel: "Google – Chrome (Incognito)"))
        #expect(k.istPrivat(titel: "Neuer Tab – InPrivate"))
        #expect(!k.istPrivat(titel: "Posteingang"))
        #expect(k.istAusgeschlossen(bundleID: "com.1password.1password"))
        #expect(k.istAusgeschlossen(bundleID: "ch.netwolk.chronos"))
        var ohne = Konfiguration(); ohne.excludedBundleIDs = []
        #expect(ohne.istAusgeschlossen(bundleID: Konfiguration.eigeneID)) // sich selbst nimmt Chronos nie auf
        #expect(!ohne.istAusgeschlossen(bundleID: "com.apple.Safari"))
    }
}

@Suite struct OCRTests {
    @Test func erkenntTextUndBoxenFormat() throws {
        let bild = testbild(breite: 1600, hoehe: 1000, text: "Ticket 4711 Drucker Müller", schrift: 40)
        let e = try Texterkennung(sprachen: ["de-DE", "en-US"], genau: true).erkenne(pixelBuffer(bild))
        #expect(e.text.contains("4711"))
        #expect(e.text.contains("Müller"))
        let b = try #require(e.boxen.first)
        #expect(b.x > 0 && b.x < 0.2 && b.y > 0.5 && b.y < 0.7)   // Ursprung unten links
        let json = String(decoding: try e.boxesJSON(), as: UTF8.self)
        #expect(json.hasPrefix(#"[{"c":"#))
        #expect(try OCRErgebnis.boxenLesen(e.boxesJSON()) == e.boxen)
        #expect(e.textHash.count == 16)
        #expect(OCRErgebnis.hash("abc") == OCRErgebnis.hash("abc"))
    }
}
