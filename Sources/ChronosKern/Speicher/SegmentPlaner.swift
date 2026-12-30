// SegmentPlaner.swift – wann ein neues Segment beginnt und wie es heisst (reine Logik, testbar)
// Kontext: Benutzerkontext.
//
// Segmente sind auf die Uhrzeit ausgerichtet (Standard 5 min: 11:10, 11:15, …).
// Ein neues Segment beginnt, wenn
//  - der Zeitblock wechselt (auch über Mitternacht),
//  - sich die Auflösung des Bildschirms ändert.
// Dateiname: video/<JJJJ-MM-TT>/<HHMM>-<bildschirm>.mov, bei Kollision mit Suffix -b, -c, …

import Foundation

public struct SegmentPlaner: Sendable {
    public let dauer: Double
    public var kalender: Calendar

    public init(dauerMinuten: Double, kalender: Calendar = .current) {
        self.dauer = max(60, dauerMinuten * 60)
        self.kalender = kalender
    }

    /// Beginn des Zeitblocks, in den `zeit` fällt (lokale Uhrzeit, damit Blöcke auf :00/:05 liegen).
    public func blockBeginn(_ zeit: Double) -> Double {
        let d = Date(timeIntervalSince1970: zeit)
        let mitternacht = kalender.startOfDay(for: d).timeIntervalSince1970
        return mitternacht + floor((zeit - mitternacht) / dauer) * dauer
    }

    public func brauchtNeues(segmentStart: Double?, segmentGroesse: (Int, Int)?, zeit: Double, groesse: (Int, Int)) -> Bool {
        guard let s = segmentStart, let g = segmentGroesse else { return true }
        if g.0 != groesse.0 || g.1 != groesse.1 { return true }
        return blockBeginn(zeit) != blockBeginn(s)
    }

    /// Ist das Segment abgelaufen (auch ohne neuen Frame)? Für das Schliessen im Leerlauf.
    public func istAbgelaufen(segmentStart: Double, jetzt: Double) -> Bool {
        blockBeginn(jetzt) != blockBeginn(segmentStart)
    }

    /// Relativer Pfad, z. B. video/2026-12-20/1110-d1.mov. `variante` 0 = ohne Suffix, 1 = -b, 2 = -c …
    public func pfad(start: Double, bildschirm: String, variante: Int = 0) -> String {
        let c = kalender.dateComponents([.year, .month, .day, .hour, .minute], from: Date(timeIntervalSince1970: start))
        let tag = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        let zeit = String(format: "%02d%02d", c.hour!, c.minute!)
        let suffix = variante == 0 ? "" : "-" + String(UnicodeScalar(UInt8(97 + min(variante, 25))))
        return "video/\(tag)/\(zeit)-\(bildschirm)\(suffix).mov"
    }

    /// Zielgrösse im Video: Full HD für jeden Bildschirm. Die kurze Seite wird 1080 px (allgemein 9/16 der
    /// `zielBreite`), das Seitenverhältnis bleibt. Nie grösser als die Quelle, beide Masse gerade.
    public static func zielGroesse(quelle: (Int, Int), zielBreite: Int) -> (Int, Int) {
        let (w, h) = quelle
        guard w > 0, h > 0 else { return (2, 2) }
        let faktor = min(1, Double(zielBreite) * 9 / 16 / Double(min(w, h)))
        func gerade(_ mass: Int) -> Int {
            max(2, min(mass - mass % 2, Int((Double(mass) * faktor / 2).rounded()) * 2))
        }
        return (gerade(w), gerade(h))
    }
}
