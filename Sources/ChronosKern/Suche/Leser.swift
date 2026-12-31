// Leser.swift – lesender Zugriff auf index.db für das UI (Suche, Zeitleiste, Frame-Details)
// Kontext: Benutzerkontext, Prozess Chronos.app (UI). Öffnet die Datenbank nur lesend (query_only).
// Schreiber ist allein die Aufnahme; dank WAL liest das UI gleichzeitig ohne zu blockieren.

import Foundation

public struct Treffer: Identifiable, Equatable, Sendable {
    public let id: Int64            // frame.id
    public let zeit: Double
    public let appName: String?
    public let bundleID: String?
    public let fensterTitel: String?
    public let displayID: String?
    public let bildschirm: String?  // d1, d2 …
    /// Textauszug; Treffer sind mit \u{2} … \u{3} markiert.
    public let auszug: String
}

public struct AppAnzahl: Identifiable, Equatable, Sendable {
    public var id: String { bundleID ?? name }
    public let name: String
    public let bundleID: String?
    public let anzahl: Int64
}

public struct FrameInfo: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let zeit: Double
    public let appName: String?
    public let bundleID: String?
    public let fensterTitel: String?
    public let segmentPfad: String
    public let pts: Double
    public let displayID: String?

    /// Kann das Bild noch unterwegs sein? Die Aufnahme schreibt das Video in Teilstücken: Ein Frame ist erst lesbar,
    /// wenn ein späterer dazukommt oder das Segment (5 Minuten) schliesst.
    public func wirdNochGeschrieben(jetzt: Double = Date().timeIntervalSince1970) -> Bool { jetzt - zeit < 330 }
}

public struct FrameDetail: Equatable, Sendable {
    public let info: FrameInfo
    public let boxen: [TextBox]
    public let ocrStatus: Int64
    public let breite: Int
    public let hoehe: Int

    /// Volltext in Lesereihenfolge (aus den Boxen, gilt auch für Frames ohne eigene FTS-Zeile).
    public var text: String { OCRErgebnis(boxen: boxen).text }
}

public struct Bildschirm: Identifiable, Hashable, Sendable {
    public var id: String { displayID ?? kuerzel }
    public let displayID: String?
    public let name: String?
    public let kuerzel: String      // d1, d2 …
    public init(displayID: String?, name: String?, kuerzel: String) { (self.displayID, self.name, self.kuerzel) = (displayID, name, kuerzel) }
    public var anzeige: String { name.map { "\(kuerzel) · \($0)" } ?? kuerzel }
}

public final class Leser: @unchecked Sendable {
    public let ablage: Ablage
    private let db: SQLiteDB
    private let lock = NSLock()

    public init(ablage: Ablage) throws {
        self.ablage = ablage
        db = try Schema.lesend(ablage.datenbank.path)
    }

    private func mit<T>(_ block: (SQLiteDB) throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try block(db)
    }

    /// Kürzel aus dem Segmentpfad: video/2026-12-20/1110-d1.mov → d1 (auch 1110-d2-b.mov → d2).
    public static func kuerzel(ausPfad p: String) -> String {
        let name = (p as NSString).lastPathComponent.replacingOccurrences(of: ".mov", with: "")
        let teile = name.split(separator: "-")
        return teile.count >= 2 ? String(teile[1]) : "d1"
    }

    // MARK: Suche

    /// Sucht im Bereich [von, bis]. `apps`: Bundle-IDs (oder Namen, wenn ohne Bundle-ID) aus dem App-Filter.
    /// Ohne Suchbegriff, nur mit App-Filter: die neuesten Texte dieser Apps.
    public func suchen(_ a: Suchanfrage, von: Double, bis: Double, apps: Set<String> = [], limit: Int = 300) throws -> [Treffer] {
        guard !a.istLeer || !apps.isEmpty else { return [] }
        var wo = ["f.captured_at BETWEEN ? AND ?"]
        var werte: [Any?] = [von, bis]
        if let fts = a.ftsAusdruck {
            wo.append("frame_text MATCH ?")
            werte.append(fts)
        }
        if !apps.isEmpty {
            let platz = Array(repeating: "?", count: apps.count).joined(separator: ",")
            wo.append("(f.app_bundle_id IN (\(platz)) OR (f.app_bundle_id IS NULL AND f.app_name IN (\(platz))))")
            werte += Array(apps) as [Any?]
            werte += Array(apps) as [Any?]
        }
        for app in a.apps {
            wo.append("(f.app_name LIKE ? ESCAPE '\\' OR f.app_bundle_id LIKE ? ESCAPE '\\')")
            let muster = "%" + app.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_") + "%"
            werte += [muster, muster]
        }
        let auszug = a.ftsAusdruck != nil
            ? "snippet(frame_text, 0, char(2), char(3), '…', 14)"
            : "substr(frame_text.text, 1, 160)"
        let sql = """
            SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.display_id, s.path, \(auszug)
            FROM frame_text JOIN frame f ON f.id = frame_text.rowid JOIN segment s ON s.id = f.segment_id
            WHERE \(wo.joined(separator: " AND "))
            ORDER BY f.captured_at DESC LIMIT \(limit)
            """
        return try mit { db in
            try db.abfrage(sql, werte).map { r in
                Treffer(id: r.i(0)!, zeit: r.d(1) ?? 0, appName: r.s(2), bundleID: r.s(3), fensterTitel: r.s(4),
                        displayID: r.s(5), bildschirm: r.s(6).map(Self.kuerzel(ausPfad:)),
                        auszug: (r.s(7) ?? "").replacingOccurrences(of: "\n", with: " "))
            }
        }
    }

    /// Apps im Zeitraum, häufigste zuerst (für den App-Filter).
    public func apps(von: Double, bis: Double, limit: Int = 60) throws -> [AppAnzahl] {
        try mit { db in
            try db.abfrage("""
                SELECT COALESCE(max(app_name), app_bundle_id, '?'), app_bundle_id, count(*) AS n FROM frame
                WHERE captured_at BETWEEN ? AND ? AND app_name IS NOT NULL
                GROUP BY COALESCE(app_bundle_id, app_name) ORDER BY n DESC LIMIT ?
                """, [von, bis, limit]).map { AppAnzahl(name: $0.s(0) ?? "?", bundleID: $0.s(1), anzahl: $0.i(2) ?? 0) }
        }
    }

    // MARK: Zeitleiste

    /// Bildschirme mit Aufnahmen im Bereich, d1 zuerst.
    public func bildschirme(von: Double, bis: Double) throws -> [Bildschirm] {
        try mit { db in
            var gesehen: [String: Bildschirm] = [:]
            for r in try db.abfrage("""
                SELECT display_id, max(display_name), max(path) FROM segment
                WHERE started_at <= ? AND COALESCE(ended_at, started_at + 600) >= ? GROUP BY display_id
                """, [bis, von]) {
                let b = Bildschirm(displayID: r.s(0), name: r.s(1), kuerzel: Self.kuerzel(ausPfad: r.s(2) ?? ""))
                gesehen[b.id] = b
            }
            return gesehen.values.sorted { $0.kuerzel < $1.kuerzel }
        }
    }

    /// Alle Frames eines Bildschirms im Bereich, zeitlich sortiert.
    public func frames(von: Double, bis: Double, displayID: String?) throws -> [FrameInfo] {
        try mit { db in
            try db.abfrage("""
                SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.path, f.pts, s.display_id
                FROM frame f JOIN segment s ON s.id = f.segment_id
                WHERE f.captured_at BETWEEN ? AND ? AND s.display_id IS ?
                ORDER BY f.captured_at
                """, [von, bis, displayID]).map(Self.info)
        }
    }

    static func info(_ r: SQLZeile) -> FrameInfo {
        FrameInfo(id: r.i(0)!, zeit: r.d(1) ?? 0, appName: r.s(2), bundleID: r.s(3), fensterTitel: r.s(4),
                  segmentPfad: r.s(5) ?? "", pts: r.d(6) ?? 0, displayID: r.s(7))
    }

    /// Tage mit Aufnahmen (lokale Zeit, JJJJ-MM-TT), neueste zuerst.
    public func tage() throws -> [String] {
        try mit { db in
            try db.abfrage("SELECT DISTINCT date(started_at, 'unixepoch', 'localtime') AS t FROM segment ORDER BY t DESC")
                .compactMap { $0.s(0) }
        }
    }

    /// Zeit des jüngsten Frames (für „jetzt“ in der Zeitleiste).
    public func letzterFrame() throws -> Double? {
        try mit { db in try db.abfrage("SELECT max(captured_at) FROM frame").first?.d(0) }
    }

    /// Beginn der ältesten Aufnahme, die beim Löschen von [von, bis] mitgeht (ganze Segmente). nil: Es gibt nichts zu löschen.
    public func loeschbeginn(von: Double, bis: Double) throws -> Double? {
        try mit { db in try db.abfrage("SELECT min(started_at) FROM segment WHERE \(Loeschung.beruehrt)", [bis, von]).first?.d(0) }
    }

    // MARK: Frame

    public func detail(_ id: Int64) throws -> FrameDetail? {
        try mit { db in
            guard let r = try db.abfrage("""
                SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.path, f.pts, s.display_id,
                       f.boxes, f.ocr_state, s.width, s.height
                FROM frame f JOIN segment s ON s.id = f.segment_id WHERE f.id = ?
                """, [id]).first else { return nil }
            let boxen = r.b(8).flatMap { try? OCRErgebnis.boxenLesen($0) } ?? []
            return FrameDetail(info: Self.info(r), boxen: boxen, ocrStatus: r.i(9) ?? 0,
                               breite: Int(r.i(10) ?? 0), hoehe: Int(r.i(11) ?? 0))
        }
    }
}

/// Aufeinanderfolgende Treffer im selben Fenster auf demselben Bildschirm (Abstand höchstens `luecke`
/// Sekunden) als eine Zeile der Trefferliste. Der neueste Treffer vertritt die Gruppe.
public struct TrefferGruppe: Identifiable, Equatable, Sendable {
    public var id: Int64 { neuester.id }
    public var treffer: [Treffer]       // neueste zuerst
    public var neuester: Treffer { treffer[0] }
    public var von: Double { treffer.last!.zeit }
    public var bis: Double { treffer[0].zeit }

    /// `treffer` muss neueste zuerst sortiert sein (wie Leser.suchen liefert).
    public static func bilden(_ treffer: [Treffer], luecke: Double = 300) -> [TrefferGruppe] {
        var gruppen: [TrefferGruppe] = []
        for t in treffer {
            if var g = gruppen.last, let l = g.treffer.last,
               l.displayID == t.displayID, (l.bundleID ?? l.appName) == (t.bundleID ?? t.appName),
               l.fensterTitel == t.fensterTitel, l.zeit - t.zeit <= luecke {
                g.treffer.append(t)
                gruppen[gruppen.count - 1] = g
            } else {
                gruppen.append(TrefferGruppe(treffer: [t]))
            }
        }
        return gruppen
    }
}
