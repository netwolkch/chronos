// Tagesuebersicht.swift – Zeit pro App und Fenster an einem Tag, ganz ohne KI (Anzeige, Text zum Kopieren, CSV)
// Kontext: Benutzerkontext, reine Logik ohne Oberfläche. Gleiche Regeln wie Tagesuebersicht.cs, geprüft mit
// gemeinsam/uebersicht.json. Gezählt wird, was auf EINEM Bildschirm zuvorderst war: Zwei Bildschirme zusammen
// ergäben mehr Stunden, als der Tag hat.

import Foundation

public struct Tagesuebersicht: Equatable, Sendable {
    public struct Fenster: Equatable, Sendable {
        public var titel: String
        public var sekunden: Double
        /// Erstes und letztes Mal an diesem Tag.
        public var von: Double
        public var bis: Double
    }

    public struct App: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var bundleID: String?
        public var sekunden: Double
        public var fenster: [Fenster]

        /// Für Anzeige und Text: höchstens `hoechstens` Fenster ab einer Minute, der Rest als Summe.
        public func wichtigste(_ hoechstens: Int = 8) -> (fenster: [Fenster], uebrige: Int, sekunden: Double) {
            let f = Array(fenster.prefix { $0.sekunden >= 60 }.prefix(hoechstens))
            let rest = fenster.dropFirst(f.count)
            return (f, rest.count, rest.reduce(0) { $0 + $1.sekunden })
        }
    }

    /// Längste zuerst, ebenso die Fenster darin.
    public var apps: [App] = []
    public var sekunden: Double { apps.reduce(0) { $0 + $1.sekunden } }

    /// Ein Bild zählt bis zum nächsten. Nach einer längeren Lücke (Pause, Sperre, Mac aus) nur 2 Sekunden, wie in der Zeitleiste.
    /// `frames`: ein Bildschirm, zeitlich sortiert.
    public init(frames: [FrameInfo], luecke: Double = 150) {
        var nachApp: [String: (App, [String: Fenster])] = [:]
        for (i, f) in frames.enumerated() {
            let abstand = i + 1 < frames.count ? frames[i + 1].zeit - f.zeit : .infinity
            let dauer = abstand > luecke ? 2 : abstand
            let id = f.bundleID ?? f.appName ?? ""
            let titel = Self.einzeilig(f.fensterTitel ?? "")
            var (app, fenster) = nachApp[id] ?? (App(id: id, name: f.appName ?? f.bundleID ?? "–", bundleID: f.bundleID, sekunden: 0, fenster: []), [:])
            app.sekunden += dauer
            var e = fenster[titel] ?? Fenster(titel: titel, sekunden: 0, von: f.zeit, bis: f.zeit)
            e.sekunden += dauer
            e.bis = f.zeit + dauer
            fenster[titel] = e
            nachApp[id] = (app, fenster)
        }
        apps = nachApp.values.map { app, fenster in
            var a = app
            a.fenster = fenster.values.sorted { ($1.sekunden, $0.von, $0.titel) < ($0.sekunden, $1.von, $1.titel) }
            return a
        }.sorted { ($1.sekunden, $0.id) < ($0.sekunden, $1.id) }
    }

    /// „2 h 5 min“, „45 min“, „< 1 min“
    public static func dauer(_ sekunden: Double) -> String {
        let min = Int((sekunden / 60).rounded())
        if min < 1 { return "< 1 min" }
        return min < 60 ? "\(min) min" : "\(min / 60) h \(min % 60) min"
    }

    /// Lesbarer Text für die Zwischenablage. `titel`: Tag, wie ihn die Oberfläche zeigt.
    public func text(titel: String) -> String {
        var z = ["\(titel): \(Self.dauer(sekunden))"]
        for a in apps {
            z.append("\(a.name): \(Self.dauer(a.sekunden))")
            let w = a.wichtigste()
            z += w.fenster.map { "  \(Self.fensterName($0.titel)): \(Self.dauer($0.sekunden))" }
            if w.uebrige > 0, !w.fenster.isEmpty { z.append("  \(Self.uebrigeText(w.uebrige)): \(Self.dauer(w.sekunden))") }
        }
        return z.joined(separator: "\n") + "\n"
    }

    public static func fensterName(_ titel: String) -> String { titel.isEmpty ? L("Ohne Fenstertitel", "No window title") : titel }
    public static func uebrigeText(_ n: Int) -> String { n == 1 ? L("1 weiteres Fenster", "1 more window") : L("\(n) weitere Fenster", "\(n) more windows") }

    /// Alle Fenster als Tabelle für Excel und Zeiterfassung: Strichpunkt (Excel in der Schweiz), Dauer als h:mm:ss zum Summieren.
    public func csv(zone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        func format(_ t: Double, _ muster: String) -> String { f.dateFormat = muster; return f.string(from: Date(timeIntervalSince1970: t)) }
        var zeilen = [[L("Datum", "Date"), "App", L("Fenster", "Window"), L("Von", "From"), L("Bis", "To"), L("Dauer", "Duration")].joined(separator: ";")]
        for a in apps {
            for w in a.fenster {
                let s = Int(w.sekunden.rounded())
                zeilen.append([format(w.von, "yyyy-MM-dd"), Self.feld(a.name), Self.feld(w.titel), format(w.von, "HH:mm"), format(w.bis, "HH:mm"),
                               String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)].joined(separator: ";"))
            }
        }
        return zeilen.joined(separator: "\r\n") + "\r\n"
    }

    private static func einzeilig(_ s: String) -> String {
        // Einzeln aufgezählt: In Swift ist "\r\n" EIN Zeichen, "\r\n\t".contains("\n") also falsch
        String(s.map { ["\r\n", "\r", "\n", "\t"].contains($0) ? " " : $0 }).trimmingCharacters(in: .whitespaces)
    }

    /// Fenstertitel kommen von fremden Seiten: Beginnt einer wie eine Formel, führte Excel sie aus. Das ' davor macht ihn zu Text.
    static func feld(_ s: String) -> String {
        var t = einzeilig(s)
        if let c = t.first, "=+-@".contains(c) { t = "'" + t }
        return t.contains(";") || t.contains("\"") || t.contains(",") ? "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : t
    }
}
