// Zeitbereich.swift – Zeitangaben für `chronos loeschen` lesen
// Kontext: Benutzerkontext, reine Logik (testbar).
//
//   --letzte 15m | 1h | 2h30m | 45      (Zahl ohne Einheit = Minuten)
//   --von 14:00 --bis 14:20 [--tag 21.12.2026]   (ohne --tag: heute)
//   --von "20.12.2026 23:50" --bis "21.12.2026 00:10"

import Foundation

public enum ZeitbereichFehler: Error, CustomStringConvertible, Equatable {
    case fehlt, ungueltig(String), umgekehrt

    public var description: String {
        switch self {
        case .fehlt: return "Bereich fehlt: --von und --bis oder --letzte angeben."
        case let .ungueltig(w): return "Zeitangabe nicht lesbar: \(w)"
        case .umgekehrt: return "--bis liegt vor --von."
        }
    }
}

public enum Zeitbereich {
    /// Dauer wie „15m“, „1h“, „2h30m“, „45“ in Sekunden.
    public static func dauer(_ text: String) -> Double? {
        let t = text.lowercased().replacingOccurrences(of: " ", with: "")
        if let n = Double(t), n > 0 { return n * 60 }
        var sekunden = 0.0, zahl = "", gefunden = false
        var i = t.startIndex
        while i < t.endIndex {
            let c = t[i]
            if c.isNumber || c == "." { zahl.append(c); i = t.index(after: i); continue }
            guard let n = Double(zahl) else { return nil }
            let rest = t[i...]
            if rest.hasPrefix("min") { sekunden += n * 60; i = t.index(i, offsetBy: 3) }
            else if c == "m" { sekunden += n * 60; i = t.index(after: i) }
            else if c == "h" { sekunden += n * 3600; i = t.index(after: i) }
            else if c == "s" { sekunden += n; i = t.index(after: i) }
            else if c == "d" { sekunden += n * 86_400; i = t.index(after: i) }
            else { return nil }
            zahl = ""; gefunden = true
        }
        guard zahl.isEmpty, gefunden, sekunden > 0 else { return nil }
        return sekunden
    }

    /// „14:20“ (am Tag `tag`) oder „21.12.2026 14:20“.
    public static func zeitpunkt(_ text: String, tag: Date, kalender: Calendar = .current) -> Date? {
        let teile = text.trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init)
        var basis = tag
        var uhr = teile.last ?? ""
        if teile.count == 2 {
            guard let d = datum(teile[0], kalender: kalender) else { return nil }
            basis = d
            uhr = teile[1]
        } else if teile.count != 1 { return nil }
        let hm = uhr.split(separator: ":").compactMap { Int($0) }
        guard (2...3).contains(hm.count), (0...23).contains(hm[0]), (0...59).contains(hm[1]) else { return nil }
        let s = hm.count == 3 ? hm[2] : 0
        return kalender.date(bySettingHour: hm[0], minute: hm[1], second: s, of: basis)
    }

    /// „21.12.2026“ oder „2026-12-21“.
    public static func datum(_ text: String, kalender: Calendar = .current) -> Date? {
        let f = DateFormatter()
        f.calendar = kalender
        f.timeZone = kalender.timeZone
        f.locale = Locale(identifier: "de_CH")
        for format in ["dd.MM.yyyy", "d.M.yyyy", "yyyy-MM-dd"] {
            f.dateFormat = format
            if let d = f.date(from: text) { return kalender.startOfDay(for: d) }
        }
        return nil
    }

    public static func ausArgumenten(von: String?, bis: String?, letzte: String?, tag: String?,
                                     jetzt: Date = Date(), kalender: Calendar = .current) throws -> (Double, Double) {
        if let letzte {
            guard let d = dauer(letzte) else { throw ZeitbereichFehler.ungueltig(letzte) }
            return (jetzt.timeIntervalSince1970 - d, jetzt.timeIntervalSince1970)
        }
        var basis = kalender.startOfDay(for: jetzt)
        if let tag {
            guard let d = datum(tag, kalender: kalender) else { throw ZeitbereichFehler.ungueltig(tag) }
            basis = d
        }
        // Nur --tag (oder --tag mit einer Grenze): fehlende Grenze ist Tagesanfang bzw. Tagesende
        guard von != nil || bis != nil || tag != nil else { throw ZeitbereichFehler.fehlt }
        guard tag != nil || (von != nil && bis != nil) else { throw ZeitbereichFehler.fehlt }
        let tagesende = kalender.date(byAdding: .day, value: 1, to: basis)!
        guard let a = von.map({ zeitpunkt($0, tag: basis, kalender: kalender) }) ?? basis else { throw ZeitbereichFehler.ungueltig(von!) }
        guard let b = bis.map({ zeitpunkt($0, tag: basis, kalender: kalender) }) ?? tagesende else { throw ZeitbereichFehler.ungueltig(bis!) }
        guard b >= a else { throw ZeitbereichFehler.umgekehrt }
        return (a.timeIntervalSince1970, b.timeIntervalSince1970)
    }
}
