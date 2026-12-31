// KIWerkzeuge.swift – was die KI auf diesem Mac tun darf: suchen, Zeitraum überblicken, Text eines Frames lesen
// Kontext: Benutzerkontext, nur UI. Liest index.db nur (eigene Verbindung, damit die Suche im Fenster nicht wartet).
// Hier und nur hier werden durchgesetzt:
//   - der Zeitraum-Chip als harte Grenze
//   - „Nicht für KI“ sowie die Ausnahmen der Aufnahme (auch für Frames von vor der Ausnahme)
//   - das Schwärzen, immer am ganzen Text und vor dem Kürzen
// Gesperrte Frames werden nie erwähnt. Grenze der Sperre: Ein Frame zeigt den ganzen Bildschirm, bekannt ist aber nur
// das vorderste Fenster. Text eines gesperrten Fensters im Hintergrund kann darum in einem anderen Frame stehen.

import Foundation

/// Apps und Titel, deren Frames die KI nie sieht.
public struct KISperre: Equatable, Sendable {
    public var apps: Set<String>
    public var titel: [String]

    public init(apps: Set<String> = [], titel: [String] = []) {
        self.apps = apps
        self.titel = titel.map { $0.lowercased() }.filter { !$0.isEmpty }.sorted()
    }

    public init(ki: KIKonfiguration, aufnahme: Konfiguration) {
        self.init(apps: Set(ki.gesperrteApps + aufnahme.excludedBundleIDs), titel: ki.gesperrteTitel + aufnahme.excludedWindowTitles)
    }

    /// Mit den Ausnahmen aus einstellungen.json. Ist die Datei kaputt, wirft es: Lieber keine Antwort als eine ohne die
    /// eigenen Ausnahmen (wie KiSperre.Laden unter Windows).
    public static func laden(ki: KIKonfiguration, ablage: Ablage) throws -> KISperre {
        guard let aufnahme = try? Konfiguration.laden(ablage.einstellungen) else { throw KIFehler.einstellungen }
        return KISperre(ki: ki, aufnahme: aufnahme)
    }

    public func gilt(bundleID: String?, titel t: String?) -> Bool {
        if let b = bundleID, apps.contains(b) { return true }
        guard let t = t?.lowercased(), !t.isEmpty else { return false }
        return titel.contains { t.contains($0) }
    }
}

/// Ein Frame, den die KI gefunden hat. Nur auf solche darf eine Antwort verweisen.
public struct KIBeleg: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let zeit: Double
    public let appName: String?
    public let bundleID: String?
    public let titel: String?
    public let displayID: String?
}

public final class KIWerkzeuge: @unchecked Sendable {
    /// Ergebnis eines Aufrufs: Text für die KI und was das UI dazu anzeigt.
    public struct Ergebnis: Sendable {
        public let taetigkeit: String
        public let text: String
    }

    static let hoechstensTage = 31.0
    static let hoechstensStellen = 25
    static let hoechstensAbschnitte = 150
    static let zeichenProFrame = 6000

    private let db: SQLiteDB
    private let kalender: Calendar
    private let lock = NSLock()
    /// Eigene Sperre: Das UI liest die Belege, auch während eine Abfrage läuft.
    private let gefundenLock = NSLock()
    private var _gefunden: [Int64: KIBeleg] = [:]
    private var von = 0.0, bis = Double.greatestFiniteMagnitude
    private var sperre = KISperre()
    /// Für `tagesabschnitte`: der Tag, um den es geht. nil in «KI fragen».
    private var tag: (abschnitte: [Tagesabschnitt], projekte: [String], zugeordnet: [Int64: String])?

    public init(ablage: Ablage, kalender: Calendar = .current) throws {
        db = try Schema.lesend(ablage.datenbank.path)
        self.kalender = kalender
    }

    /// Grenzen für die nächste Frage.
    public func eingrenzen(von: Double, bis: Double, sperre: KISperre) {
        lock.lock(); defer { lock.unlock() }
        self.von = von; self.bis = bis; self.sperre = sperre
    }

    /// Der Tag für die Zuordnung zu Projekten (KIProjekte). Gesperrtes filtert erst das Werkzeug.
    func tagSetzen(_ abschnitte: [Tagesabschnitt], projekte: [String], zugeordnet: [Int64: String]) {
        lock.lock(); defer { lock.unlock() }
        tag = (abschnitte, projekte, zugeordnet)
    }

    public var gefunden: [Int64: KIBeleg] {
        gefundenLock.lock(); defer { gefundenLock.unlock() }
        return _gefunden
    }

    private func merken(_ b: KIBeleg) {
        gefundenLock.lock(); defer { gefundenLock.unlock() }
        _gefunden[b.id] = b
    }

    public static let beschreibungen: [KIWerkzeugBeschreibung] = [
        .init(name: "suchen",
              text: "Durchsucht den Text aller gespeicherten Bildschirme (OCR), Fenstertitel und App-Namen. Es ist eine reine Wortsuche ohne Bedeutung: Gib mehrere Begriffe an, auch Synonyme, andere Wortformen und die englische Entsprechung. Es genügt, wenn ein Begriff vorkommt, mehr Übereinstimmungen stehen weiter oben. Einzelne Wörter ab 4 Zeichen finden auch längere Wörter mit diesem Anfang. Ein Eintrag aus mehreren Wörtern ist eine exakte Wortfolge.",
              schema: """
              {"type":"object","properties":{"begriffe":{"type":"array","items":{"type":"string"},"description":"1 bis 12 Suchbegriffe"},"von":{"type":"string","description":"Beginn in Ortszeit, JJJJ-MM-TT oder JJJJ-MM-TTTHH:MM. Weglassen für keine Grenze."},"bis":{"type":"string","description":"Ende in Ortszeit, gleich wie von. Ein Datum ohne Uhrzeit schliesst den ganzen Tag ein."},"app":{"type":"string","description":"Nur Apps, deren Name das enthält"}},"required":["begriffe"]}
              """),
        .init(name: "tagesuebersicht",
              text: "Zeigt, welche Apps und Fenster in einem Zeitraum im Vordergrund waren, zeitlich geordnet und mit Dauer. Guter Anfang für Fragen wie «Was habe ich gestern gemacht?». Höchstens 31 Tage pro Aufruf.",
              schema: """
              {"type":"object","properties":{"von":{"type":"string","description":"Beginn in Ortszeit, JJJJ-MM-TT oder JJJJ-MM-TTTHH:MM"},"bis":{"type":"string","description":"Ende in Ortszeit. Ein Datum ohne Uhrzeit schliesst den ganzen Tag ein."}},"required":["von","bis"]}
              """),
        .init(name: "text_lesen",
              text: "Liefert den ganzen erkannten Text von 1 bis 4 Frames, die suchen oder tagesuebersicht gefunden hat.",
              schema: """
              {"type":"object","properties":{"frames":{"type":"array","items":{"type":"integer"},"description":"Nummern der Frames ohne F, z. B. [4711]"}},"required":["frames"]}
              """),
    ]

    static let hoechstensTagesabschnitte = 250

    /// Für die Zuordnung zu Projekten: nur der eine Tag und der Text daraus.
    static let fuerProjekte: [KIWerkzeugBeschreibung] = [
        .init(name: "tagesabschnitte",
              text: "Liefert die Abschnitte des Tages (Nummer, Zeit, Dauer, App, Fenstertitel) und die bekannten Projekte.",
              schema: #"{"type":"object","properties":{}}"#),
    ] + beschreibungen.filter { $0.name == "text_lesen" }

    /// Führt einen Aufruf aus. Fehler gehen als Text an die KI, damit sie es anders versuchen kann.
    public func ausfuehren(_ name: String, eingabe: String) -> Ergebnis {
        lock.lock(); defer { lock.unlock() }
        let roh = eingabe.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let e = (try? JSONSerialization.jsonObject(with: Data((roh.isEmpty ? "{}" : roh).utf8))) as? [String: Any] else {
            return Ergebnis(taetigkeit: name, text: "Fehler: Die Eingabe ist kein gültiges JSON-Objekt.")
        }
        do {
            switch name {
            case "suchen": return try suchen(e)
            case "tagesuebersicht": return try uebersicht(e)
            case "tagesabschnitte" where tag != nil: return tagesabschnitte()
            case "text_lesen": return try lesen(e)
            default: return Ergebnis(taetigkeit: name, text: "Fehler: Dieses Werkzeug gibt es nicht.")
            }
        } catch let f as Eingabefehler {
            return Ergebnis(taetigkeit: name, text: "Fehler: \(f.text)")
        } catch {
            Log.index.error("KI-Werkzeug \(name, privacy: .public) fehlgeschlagen")
            return Ergebnis(taetigkeit: name, text: "Fehler: Die Abfrage ist fehlgeschlagen.")
        }
    }

    struct Eingabefehler: Error { let text: String }

    // MARK: Zeit

    /// JJJJ-MM-TT, optional mit THH:MM[:SS] und Zeitzone. `ende`: Ein blosses Datum meint das Ende des Tages.
    static func zeit(_ s: String, ende: Bool, kalender: Calendar) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "T")
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = kalender
        f.timeZone = kalender.timeZone
        f.isLenient = false
        for muster in ["yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"] {
            f.dateFormat = muster
            if let d = f.date(from: t) { return d.timeIntervalSince1970 }
        }
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: t) else { return nil }
        return (ende ? kalender.date(byAdding: .day, value: 1, to: d)! : d).timeIntervalSince1970
    }

    /// Verlangter Zeitraum, beschnitten auf den Zeitraum-Chip.
    private func bereich(_ e: [String: Any]) throws -> (Double, Double) {
        func lies(_ k: String, ende: Bool) throws -> Double? {
            guard let s = e[k] as? String, !s.isEmpty else { return nil }
            guard let t = Self.zeit(s, ende: ende, kalender: kalender) else {
                throw Eingabefehler(text: "«\(k)» ist keine Zeitangabe wie 2026-12-17 oder 2026-12-17T08:30.")
            }
            return t
        }
        let a = max(von, try lies("von", ende: false) ?? von), b = min(bis, try lies("bis", ende: true) ?? bis)
        guard a <= b else { throw Eingabefehler(text: "Der Zeitraum ist leer oder liegt ausserhalb des erlaubten Zeitraums.") }
        return (a, b)
    }

    private func format(_ muster: String, _ t: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_CH")
        f.calendar = kalender
        f.timeZone = kalender.timeZone
        f.dateFormat = muster
        return f.string(from: Date(timeIntervalSince1970: t))
    }

    private func spanne(_ a: Double, _ b: Double) -> String {
        let x = format("EE dd.MM.yyyy HH:mm", a), y = format("HH:mm", b)
        return x.hasSuffix(y) ? x : "\(x)–\(y)"
    }

    // MARK: Sperre in SQL (damit gesperrte Frames die Obergrenze nicht aufbrauchen; massgebend ist KISperre.gilt)

    private func sperrSQL() -> (String, [Any?]) {
        guard !sperre.apps.isEmpty else { return ("", []) }
        let a = sperre.apps.sorted()
        return (" AND (f.app_bundle_id IS NULL OR f.app_bundle_id NOT IN (\(a.map { _ in "?" }.joined(separator: ","))))", a)
    }

    private func beleg(_ r: SQLZeile) -> KIBeleg {
        KIBeleg(id: r.i(0)!, zeit: r.d(1) ?? 0, appName: r.s(2), bundleID: r.s(3), titel: r.s(4), displayID: r.s(5))
    }

    private func name(_ b: KIBeleg) -> String {
        let t = Schwaerzer.schwaerzen(b.titel ?? "").replacingOccurrences(of: "\n", with: " ")
        return (b.appName ?? "Unbekannte App") + (t.isEmpty ? "" : " | \(t.prefix(160))")
    }

    /// Aufeinanderfolgende Frames im selben Fenster auf demselben Bildschirm.
    private struct Stelle { var bester: KIBeleg; var rang: Int; var von: Double; var bis: Double; var ids: [Int64] }

    /// `zeilen` zeitlich aufsteigend, mit Rang (kleiner ist besser).
    private func zusammenfassen(_ zeilen: [(KIBeleg, Int)], luecke: Double) -> [Stelle] {
        var stellen: [Stelle] = []
        var offen: [String: Int] = [:]
        for (b, rang) in zeilen {
            let k = [b.displayID, b.bundleID ?? b.appName, b.titel].map { $0 ?? "" }.joined(separator: "\u{1}")
            if let i = offen[k], b.zeit - stellen[i].bis <= luecke {
                stellen[i].bis = b.zeit
                stellen[i].ids.append(b.id)
                if rang < stellen[i].rang { stellen[i].rang = rang; stellen[i].bester = b }
            } else {
                offen[k] = stellen.count
                stellen.append(Stelle(bester: b, rang: rang, von: b.zeit, bis: b.zeit, ids: [b.id]))
            }
        }
        return stellen
    }

    // MARK: suchen

    private func suchen(_ e: [String: Any]) throws -> Ergebnis {
        let begriffe = ((e["begriffe"] as? [Any])?.compactMap { $0 as? String } ?? (e["begriffe"] as? String).map { [$0] } ?? [])
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"*\n\t")) }
            .map { Suchbegriff($0, praefix: $0.count >= 4 && Suchanfrage.woerter($0).count == 1) }
            .filter(\.hatWort).prefix(12)
        guard !begriffe.isEmpty else { throw Eingabefehler(text: "«begriffe» fehlt oder enthält keine Wörter.") }
        let (a, b) = try bereich(e)
        var (wo, werte) = sperrSQL()
        werte = [begriffe.map(\.fts).joined(separator: " OR "), a, b] + werte
        if let app = e["app"] as? String, !app.isEmpty {
            wo += " AND f.app_name LIKE ? ESCAPE '\\'"
            werte.append("%" + app.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_") + "%")
        }
        let zeilen = try db.abfrage("""
            SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.display_id
            FROM frame_text JOIN frame f ON f.id = frame_text.rowid JOIN segment s ON s.id = f.segment_id
            WHERE frame_text MATCH ? AND f.captured_at BETWEEN ? AND ?\(wo)
            ORDER BY bm25(frame_text), f.captured_at DESC LIMIT 2000
            """, werte).map(beleg)
        let erlaubt = zeilen.enumerated().filter { !sperre.gilt(bundleID: $1.bundleID, titel: $1.titel) }
            .map { ($1, $0) }.sorted { $0.0.zeit < $1.0.zeit }
        let alle = zusammenfassen(erlaubt, luecke: 300).sorted { $0.rang < $1.rang }
        let liste = begriffe.map { L("„\($0.text)“", "“\($0.text)”") }.joined(separator: ", ")
        let was = L("Suche nach \(liste)", "Search for \(liste)")
        guard !alle.isEmpty else { return Ergebnis(taetigkeit: was, text: "Keine Treffer. Versuche andere Begriffe oder einen anderen Zeitraum.") }
        var teile = [(alle.count == 1 ? "1 Fundstelle" : "\(alle.count) Fundstellen, die besten zuerst") + (alle.count > Self.hoechstensStellen ? " (gezeigt: \(Self.hoechstensStellen), grenze Zeitraum oder App ein)" : "") + ":"]
        for s in alle.prefix(Self.hoechstensStellen) {
            merken(s.bester)
            let voll = try db.wert("SELECT text FROM frame_text WHERE rowid = ?", [s.bester.id]) as? String ?? ""
            teile.append("[F\(s.bester.id)] \(spanne(s.von, s.bis)) | \(name(s.bester))\n\(Self.auszug(Schwaerzer.schwaerzen(voll), begriffe.map(\.text)))")
        }
        return Ergebnis(taetigkeit: was, text: teile.joined(separator: "\n\n"))
    }

    /// Zeilen rund um die Begriffe, höchstens `laenge` Zeichen. Ohne Treffer im Text (nur im Titel) der Anfang.
    static func auszug(_ text: String, _ begriffe: [String], laenge: Int = 400) -> String {
        func falten(_ s: String) -> String { s.lowercased().folding(options: .diacriticInsensitive, locale: nil) }
        let zeilen = text.split(separator: "\n").map(String.init)
        let woerter = begriffe.map(falten)
        let treffer = zeilen.indices.filter { i in let z = falten(zeilen[i]); return woerter.contains { z.contains($0) } }
        var nehmen = Set<Int>(), summe = 0
        for i in treffer.isEmpty ? Array(zeilen.indices) : treffer.flatMap({ [$0, $0 - 1, $0 + 1] }) where zeilen.indices.contains(i) && !nehmen.contains(i) {
            summe += min(zeilen[i].count, 200) + 1
            if summe > laenge, !nehmen.isEmpty { break }
            nehmen.insert(i)
        }
        return nehmen.sorted().map { String(zeilen[$0].prefix(200)) }.joined(separator: "\n")
    }

    // MARK: tagesuebersicht

    private func uebersicht(_ e: [String: Any]) throws -> Ergebnis {
        guard e["von"] is String, e["bis"] is String else { throw Eingabefehler(text: "«von» und «bis» fehlen.") }
        let (a, b0) = try bereich(e)
        let b = min(b0, Date().timeIntervalSince1970 + 3600)
        guard b - a <= Self.hoechstensTage * 86_400 + 7200 else { throw Eingabefehler(text: "Der Zeitraum ist länger als 31 Tage. Teile ihn auf.") }
        let was = L("Übersicht \(format("d.M. HH:mm", a)) bis \(format("d.M. HH:mm", b))", "Overview \(format("d.M. HH:mm", a)) to \(format("d.M. HH:mm", b))")
        let (wo, werte) = sperrSQL()
        var alle: [Stelle] = []
        // Tageweise, damit nie ein ganzer Monat im Speicher liegt
        var t = a
        while t <= b {
            let ende = min(b, t + 86_400)
            let zeilen = try db.abfrage("""
                SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.display_id
                FROM frame f JOIN segment s ON s.id = f.segment_id
                WHERE f.captured_at >= ? AND f.captured_at <\(ende == b ? "=" : "") ?\(wo) ORDER BY f.captured_at
                """, [t, ende] + werte).map(beleg)
            alle += zusammenfassen(zeilen.filter { !sperre.gilt(bundleID: $0.bundleID, titel: $0.titel) }.map { ($0, 0) }, luecke: 120)
            if ende == b { break }
            t = ende
        }
        guard !alle.isEmpty else { return Ergebnis(taetigkeit: was, text: "In diesem Zeitraum gibt es keine Aufnahmen.") }
        func dauer(_ s: Double) -> String { s < 60 ? "unter 1 min" : s < 5400 ? "\(Int((s / 60).rounded())) min" : String(format: "%.1f h", s / 3600) }
        var summen: [String: Double] = [:]
        for s in alle { summen[s.bester.appName ?? "Unbekannte App", default: 0] += s.bis - s.von }
        let apps = summen.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) \(dauer($0.value))" }.joined(separator: ", ")
        let gezeigt = alle.sorted { $0.bis - $0.von > $1.bis - $1.von }.prefix(Self.hoechstensAbschnitte).sorted { $0.von < $1.von }
        var zeilen = ["Dauer pro App: \(apps)", "Abschnitte" + (alle.count > gezeigt.count ? " (die \(gezeigt.count) längsten von \(alle.count))" : "") + ":"]
        for s in gezeigt {
            // Ein Frame aus der Mitte zeigt das Fenster eher fertig geladen als der erste
            let id = s.ids[s.ids.count / 2]
            merken(KIBeleg(id: id, zeit: id == s.bester.id ? s.bester.zeit : try db.wert("SELECT captured_at FROM frame WHERE id = ?", [id]) as? Double ?? s.von,
                                    appName: s.bester.appName, bundleID: s.bester.bundleID, titel: s.bester.titel, displayID: s.bester.displayID))
            zeilen.append("[F\(id)] \(spanne(s.von, s.bis)) (\(dauer(s.bis - s.von))) | \(name(s.bester))")
        }
        return Ergebnis(taetigkeit: was, text: zeilen.joined(separator: "\n"))
    }

    // MARK: tagesabschnitte

    private func tagesabschnitte() -> Ergebnis {
        let was = L("Abschnitte des Tages", "Sections of the day")
        guard let tag else { return Ergebnis(taetigkeit: was, text: "Kein Tag gewählt.") }
        let alle = tag.abschnitte.filter { $0.zeit >= von && $0.zeit <= bis && !sperre.gilt(bundleID: $0.bundleID, titel: $0.titel) }
        guard !alle.isEmpty else { return Ergebnis(taetigkeit: was, text: "An diesem Tag gibt es keine Abschnitte.") }
        let gezeigt = alle.sorted { $0.sekunden > $1.sekunden }.prefix(Self.hoechstensTagesabschnitte).sorted { $0.von < $1.von }
        var zeilen: [String] = []
        if !tag.projekte.isEmpty { zeilen.append("Bekannte Projekte: " + tag.projekte.joined(separator: "; ")) }
        zeilen.append("Abschnitte" + (alle.count > gezeigt.count ? " (die \(gezeigt.count) längsten von \(alle.count))" : "") + ":")
        for a in gezeigt {
            let b = KIBeleg(id: a.id, zeit: a.zeit, appName: a.appName, bundleID: a.bundleID, titel: a.titel, displayID: a.displayID)
            merken(b)
            let dauer = a.sekunden < 60 ? "unter 1 min" : "\(Int((a.sekunden / 60).rounded())) min"
            zeilen.append("[F\(a.id)] \(format("HH:mm", a.von))–\(format("HH:mm", a.bis)) (\(dauer)) | \(name(b))" + (tag.zugeordnet[a.id].map { " | Projekt: \($0)" } ?? ""))
        }
        return Ergebnis(taetigkeit: was, text: zeilen.joined(separator: "\n"))
    }

    // MARK: text_lesen

    private func lesen(_ e: [String: Any]) throws -> Ergebnis {
        // Manche Modelle schicken „F4711“ oder Zahlen als Text
        let ids = (e["frames"] as? [Any] ?? []).compactMap { w -> Int64? in
            (w as? NSNumber)?.int64Value ?? (w as? String).flatMap { Int64($0.trimmingCharacters(in: CharacterSet(charactersIn: "[]F "))) }
        }.prefix(4)
        guard !ids.isEmpty else { throw Eingabefehler(text: "«frames» fehlt.") }
        var teile: [String] = []
        for id in ids {
            guard gefunden[id] != nil else { teile.append("F\(id): nicht verfügbar. Lies nur Frames, die du gefunden hast."); continue }
            guard let r = try db.abfrage("""
                SELECT f.id, f.captured_at, f.app_name, f.app_bundle_id, f.window_title, s.display_id, f.boxes
                FROM frame f JOIN segment s ON s.id = f.segment_id WHERE f.id = ? AND f.captured_at BETWEEN ? AND ?
                """, [id, von, bis]).first, case let b = beleg(r), !sperre.gilt(bundleID: b.bundleID, titel: b.titel)
            else { teile.append("F\(id): nicht verfügbar."); continue }
            let text = Schwaerzer.schwaerzen(OCRErgebnis(boxen: r.b(6).flatMap { try? OCRErgebnis.boxenLesen($0) } ?? []).text)
            teile.append("[F\(id)] \(spanne(b.zeit, b.zeit)) | \(name(b))\n" + (text.isEmpty ? "(kein Text erkannt)" : String(text.prefix(Self.zeichenProFrame)))
                + (text.count > Self.zeichenProFrame ? "\n[gekürzt]" : ""))
        }
        let n = ids.count
        return Ergebnis(taetigkeit: n == 1 ? L("Text eines Frames", "Text of one frame") : L("Text von \(n) Frames", "Text of \(n) frames"), text: teile.joined(separator: "\n\n"))
    }
}
