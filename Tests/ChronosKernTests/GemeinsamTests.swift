// GemeinsamTests.swift – Beispiele, die auf dem Mac und auf Windows dasselbe Ergebnis liefern müssen
// Kontext: liest gemeinsam/*.json. Der Mac-Code gibt die Ergebnisse vor. Nach einer gewollten Änderung neu schreiben:
//   CHRONOS_GEMEINSAM_SCHREIBEN=1 swift test --filter Gemeinsam
// Danach den Unterschied in Git ansehen und windows/ nachziehen.
import Foundation
import Testing
@testable import ChronosKern

@Suite struct GemeinsamTests {
    static let ordner = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("gemeinsam")
    static let schreiben = ProcessInfo.processInfo.environment["CHRONOS_GEMEINSAM_SCHREIBEN"] != nil

    /// Liest die Datei, rechnet die Ergebnisse neu und vergleicht sie (oder schreibt sie).
    func pruefen<T: Codable & Equatable>(_ name: String, _ rechnen: (T) -> T) throws -> T {
        let u = Self.ordner.appendingPathComponent(name)
        let alt = try JSONDecoder().decode(T.self, from: Data(contentsOf: u)), neu = rechnen(alt)
        if Self.schreiben {
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try e.encode(neu).write(to: u)
        } else { #expect(neu == alt, "\(name): Ergebnisse weichen ab") }
        return neu
    }

    /// Windows liest das Schema aus der Datei, der Mac hat es im Code.
    @Test func schema() throws {
        let datei = try String(contentsOf: Self.ordner.appendingPathComponent("schema.sql"), encoding: .utf8)
        func kern(_ s: String) -> String {
            s.split(separator: "\n").map { $0.replacingOccurrences(of: #"\s*--.*$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.joined(separator: "\n")
        }
        #expect(kern(datei) == kern(Schema.tabellen))
    }

    // MARK: Schwärzen

    struct Schwaerzen: Codable, Equatable {
        struct Geheim: Codable, Equatable { var name: String; var text: String; var weg: [String]; var ergebnis: String }
        struct Weiteres: Codable, Equatable { var text: String; var ergebnis: String }
        var geheim: [Geheim]; var normal: [String]; var weitere: [Weiteres]
    }

    @Test func schwaerzen() throws {
        let d: Schwaerzen = try pruefen("schwaerzen.json") { d in
            var d = d
            for i in d.geheim.indices { d.geheim[i].ergebnis = Schwaerzer.schwaerzen(d.geheim[i].text) }
            for i in d.weitere.indices { d.weitere[i].ergebnis = Schwaerzer.schwaerzen(d.weitere[i].text) }
            return d
        }
        for g in d.geheim {
            #expect(!g.weg.contains { g.ergebnis.contains($0) }, "\(g.name): \(g.ergebnis)")
            #expect(Schwaerzer.schwaerzen(g.ergebnis) == g.ergebnis, "\(g.name) zweimal")
        }
        for t in d.normal { #expect(Schwaerzer.schwaerzen(t) == t) }
    }

    // MARK: Suche

    struct Begriff: Codable, Equatable { var text: String; var praefix: Bool }
    struct Suche: Codable, Equatable {
        var eingabe: String; var positiv: [Begriff]; var negativ: [Begriff]; var apps: [String]; var fts: String?; var hervorheben: [String]
    }

    @Test func suche() throws {
        let _: [Suche] = try pruefen("suche.json") { $0.map { s in
            let a = Suchanfrage.lesen(s.eingabe)
            func b(_ l: [Suchbegriff]) -> [Begriff] { l.map { Begriff(text: $0.text, praefix: $0.praefix) } }
            return Suche(eingabe: s.eingabe, positiv: b(a.positiv), negativ: b(a.negativ), apps: a.apps, fts: a.ftsAusdruck, hervorheben: a.hervorheben)
        } }
    }

    // MARK: Tagesübersicht

    struct Uebersicht: Codable, Equatable {
        struct Bild: Codable, Equatable { var zeit: Double; var app: String?; var programm: String?; var titel: String? }
        var frames: [Bild]; var sekunden: Double; var text: String; var csv: String
    }

    @Test func uebersicht() throws {
        let _: [Uebersicht] = try pruefen("uebersicht.json") { $0.map { u in
            let t = Tagesuebersicht(frames: u.frames.enumerated().map { i, f in
                FrameInfo(id: Int64(i), zeit: f.zeit, appName: f.app, bundleID: f.programm, fensterTitel: f.titel, segmentPfad: "", pts: 0, displayID: "d")
            })
            return Uebersicht(frames: u.frames, sekunden: t.sekunden, text: t.text(titel: "Tag"), csv: t.csv(zone: TimeZone(identifier: "Europe/Zurich")!))
        } }
    }

    // MARK: Aufnahme

    struct Aufnahme: Codable, Equatable {
        struct Groesse: Codable, Equatable { var quelle: [Int]; var zielBreite: Int; var ziel: [Int] }
        struct Block: Codable, Equatable { var zeit: Double; var beginn: Double; var ordnerUndName: String }
        /// Graustufen: p[y][x] = (x * a + y * b + (x * y) % c) % 256
        struct Hash: Codable, Equatable { var a: Int; var b: Int; var c: Int; var hash: String; var abstandZumErsten: Double }
        struct Schritt: Codable, Equatable { var hash: Int; var kontext: String; var zeit: Double; var entscheid: String }
        var groessen: [Groesse]; var bloecke: [Block]; var hashes: [Hash]; var ablauf: [Schritt]
    }

    @Test func aufnahme() throws {
        let _: Aufnahme = try pruefen("aufnahme.json") { d in
            var d = d
            for i in d.groessen.indices {
                let g = d.groessen[i], z = SegmentPlaner.zielGroesse(quelle: (g.quelle[0], g.quelle[1]), zielBreite: g.zielBreite)
                d.groessen[i].ziel = [z.0, z.1]
            }
            let p = SegmentPlaner(dauerMinuten: 5, kalender: zuerich())
            for i in d.bloecke.indices {
                let t = d.bloecke[i].zeit
                d.bloecke[i].beginn = p.blockBeginn(t)
                // Ohne Endung: Der Mac schreibt .mov, Windows .mp4
                d.bloecke[i].ordnerUndName = String(p.pfad(start: t, bildschirm: "d1", variante: i % 3).dropLast(4))
            }
            let hashes = d.hashes.map { h in
                DHash(graustufen: (0..<32).flatMap { y in (0..<33).map { x in UInt8((x * h.a + y * h.b + (x * y) % h.c) % 256) } })
            }
            for i in hashes.indices { d.hashes[i].hash = hashes[i].description; d.hashes[i].abstandZumErsten = hashes[i].abstand(hashes[0]) }
            var pruefer = AenderungsPruefer(schwelle: 0.012, heartbeat: 60)
            for i in d.ablauf.indices {
                let s = d.ablauf[i]
                if case let .speichern(g) = pruefer.pruefe(hash: hashes[s.hash], kontext: s.kontext, zeit: s.zeit) { d.ablauf[i].entscheid = g.rawValue } else { d.ablauf[i].entscheid = "verwerfen" }
            }
            return d
        }
    }
}
