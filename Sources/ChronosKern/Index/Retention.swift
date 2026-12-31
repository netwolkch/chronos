// Retention.swift – alte Daten löschen (Alter und Speicherdeckel) und Bereiche löschen
// Kontext: Benutzerkontext. Ab Phase 2 läuft die Retention täglich in der Aufnahme (einziger
// Schreiber von index.db), von Hand mit `chronos aufraeumen`. `chronos loeschen` löscht einen
// Zeitbereich (ganze Segmente).
//
// Ablauf Retention:
//  1. Segmente älter als `retentionTage` auswählen.
//  2. Liegt der Speicher danach noch über dem Deckel: ganze Tage auswählen, älteste zuerst (nie heute).
//  3. Segmente löschen (SegmentLoescher).
//
// SegmentLoescher:
//  1. FTS-Zeilen der Frames löschen (FTS5 kennt kein ON DELETE CASCADE), dann Frames und Segmente.
//  2. Videodateien und leere Tagesordner löschen.
//  3. PRAGMA incremental_vacuum gibt freie Seiten an das Dateisystem zurück.
//  4. Lesezeichen ohne Bild entfernen (Lesezeichen.swift).
// Alle Datenbankzugriffe laufen über die Queue des Index (Index.exklusiv), damit sie sich nicht mit
// OCR-Schreibvorgängen in derselben Verbindung vermischen.

import Foundation

public struct RetentionBericht: Codable, Sendable, Equatable {
    public var segmente = 0
    public var frames = 0
    public var bytesVideo: Int64 = 0
    public var tage: [String] = []
    public var wegenDeckel = false
    public var von: Double?
    public var bis: Double?

    public init() {}
}

struct SegmentInfo { let id: Int64; let pfad: String; let start: Double; let ende: Double?; let bytes: Int64 }

enum SegmentLoescher {
    static func dateigroesse(_ url: URL) -> Int64 {
        let v = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
        return Int64(v?.totalFileAllocatedSize ?? v?.fileSize ?? 0)
    }

    static func tag(_ t: Double, _ kalender: Calendar) -> String {
        let c = kalender.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: t))
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func segmente(_ db: SQLiteDB, ablage: Ablage, wo: String = "1", _ werte: [Any?] = []) throws -> [SegmentInfo] {
        try db.abfrage("SELECT id, path, started_at, ended_at FROM segment WHERE \(wo) ORDER BY started_at", werte).map {
            SegmentInfo(id: $0.i(0)!, pfad: $0.s(1)!, start: $0.d(2)!, ende: $0.d(3),
                        bytes: dateigroesse(ablage.absolut($0.s(1)!)))
        }
    }

    /// Füllt den Bericht und löscht (ausser `trocken`). Muss innerhalb von Index.exklusiv laufen.
    static func loeschen(_ auswahl: [SegmentInfo], db: SQLiteDB, ablage: Ablage, kalender: Calendar,
                         trocken: Bool, bericht: inout RetentionBericht) throws {
        bericht.segmente = auswahl.count
        bericht.bytesVideo = auswahl.reduce(0) { $0 + $1.bytes }
        bericht.tage = Array(Set(auswahl.map { tag($0.start, kalender) })).sorted()
        guard !auswahl.isEmpty else { return }
        let ids = auswahl.map { String($0.id) }.joined(separator: ",")
        bericht.frames = Int(try db.zahl("SELECT count(*) FROM frame WHERE segment_id IN (\(ids))"))
        bericht.von = auswahl.map(\.start).min()
        bericht.bis = auswahl.map { $0.ende ?? $0.start }.max()
        if trocken { return }

        try db.transaktion {
            try db.exec("DELETE FROM frame_text WHERE rowid IN (SELECT id FROM frame WHERE segment_id IN (\(ids)))")
            try db.exec("DELETE FROM frame WHERE segment_id IN (\(ids))")
            try db.exec("DELETE FROM segment WHERE id IN (\(ids))")
        }
        let fm = FileManager.default
        for s in auswahl where Ablage.segmentPfadSicher(s.pfad) {
            let url = ablage.absolut(s.pfad)
            try? fm.removeItem(at: url)
            let ordner = url.deletingLastPathComponent()
            if let inhalt = try? fm.contentsOfDirectory(atPath: ordner.path), inhalt.filter({ !$0.hasPrefix(".") }).isEmpty {
                try? fm.removeItem(at: ordner)
            }
        }
        try db.exec("PRAGMA incremental_vacuum")
        // Die Aufnahmen sind schon weg: Ein Fehler hier darf das Löschen nicht als gescheitert melden
        do { try LesezeichenSpeicher(ablage: ablage).aufraeumen(db) } catch {
            Log.index.error("Lesezeichen nicht aufgeräumt: \(error.localizedDescription, privacy: .public)")
        }
    }
}

public struct Retention {
    public let ablage: Ablage
    public let index: Index
    public var kalender = Calendar.current

    public init(ablage: Ablage, index: Index) {
        self.ablage = ablage
        self.index = index
    }

    /// Führt die Retention aus. `trocken`: nur berechnen, nichts löschen.
    public func ausfuehren(tage: Int, deckelBytes: Int64?, jetzt: Date = Date(), trocken: Bool = false) throws -> RetentionBericht {
        let ablage = self.ablage, kalender = self.kalender
        let bericht: RetentionBericht = try index.exklusiv { db in
            let grenze = jetzt.addingTimeInterval(-Double(tage) * 86_400).timeIntervalSince1970
            let alle = try SegmentLoescher.segmente(db, ablage: ablage)
            var weg = Set(alle.filter { $0.start < grenze }.map(\.id))
            var bericht = RetentionBericht()

            if let deckel = deckelBytes {
                let dbBytes = SegmentLoescher.dateigroesse(ablage.datenbank)
                    + SegmentLoescher.dateigroesse(URL(fileURLWithPath: ablage.datenbank.path + "-wal"))
                var total = dbBytes + alle.filter { !weg.contains($0.id) }.reduce(0) { $0 + $1.bytes }
                let heute = SegmentLoescher.tag(jetzt.timeIntervalSince1970, kalender)
                let nachTag = Dictionary(grouping: alle.filter { !weg.contains($0.id) }, by: { SegmentLoescher.tag($0.start, kalender) })
                for t in nachTag.keys.sorted() where total > deckel && t != heute {
                    for s in nachTag[t]! { weg.insert(s.id); total -= s.bytes }
                    bericht.wegenDeckel = true
                }
            }
            try SegmentLoescher.loeschen(alle.filter { weg.contains($0.id) }, db: db, ablage: ablage, kalender: kalender,
                                         trocken: trocken, bericht: &bericht)
            return bericht
        }
        if !trocken && bericht.segmente > 0 {
            Log.index.info("Retention: \(bericht.segmente) Segmente, \(bericht.frames) Frames gelöscht")
        }
        return bericht
    }
}

/// Löscht alle Segmente, die den Bereich [von, bis] berühren, ganz (nicht nur die Frames im Bereich).
/// Offene Segmente (finalized = 0) muss die Aufnahme vorher schliessen.
public struct Loeschung {
    public let ablage: Ablage
    public let index: Index
    public var kalender = Calendar.current

    public init(ablage: Ablage, index: Index) {
        self.ablage = ablage
        self.index = index
    }

    /// Segmente, die [von, bis] berühren. Werte: bis, von.
    static let beruehrt = "started_at <= ? AND COALESCE(ended_at, (SELECT max(captured_at) FROM frame WHERE segment_id = segment.id), started_at) >= ?"

    public func ausfuehren(von: Double, bis: Double, trocken: Bool = false) throws -> RetentionBericht {
        let ablage = self.ablage, kalender = self.kalender
        let bericht: RetentionBericht = try index.exklusiv { db in
            let auswahl = try SegmentLoescher.segmente(
                db, ablage: ablage,
                wo: Self.beruehrt,
                [bis, von])
            var b = RetentionBericht()
            try SegmentLoescher.loeschen(auswahl, db: db, ablage: ablage, kalender: kalender, trocken: trocken, bericht: &b)
            return b
        }
        if !trocken && bericht.segmente > 0 {
            Log.index.notice("Löschen: \(bericht.segmente) Segmente, \(bericht.frames) Frames im Bereich gelöscht")
        }
        return bericht
    }
}

/// Wann die automatische Retention fällig ist: einmal pro Tag ab 03:00, oder wenn sie länger als
/// 24 h nicht lief (Mac war um 03:00 aus oder gesperrt).
public enum RetentionPlan {
    public static func faellig(letzter: Date?, jetzt: Date, kalender: Calendar = .current) -> Bool {
        guard let letzter else { return true }
        if jetzt.timeIntervalSince(letzter) >= 86_400 { return true }
        guard let heute3 = kalender.date(bySettingHour: 3, minute: 0, second: 0, of: jetzt) else { return false }
        return jetzt >= heute3 && letzter < heute3
    }

    public static func letzterLauf(_ ablage: Ablage) -> Date? {
        guard let s = try? String(contentsOf: ablage.retentionZuletzt, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), let t = Double(s) else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    public static func merken(_ ablage: Ablage, _ zeit: Date = Date()) {
        try? String(zeit.timeIntervalSince1970).write(to: ablage.retentionZuletzt, atomically: true, encoding: .utf8)
    }
}
