// DedupeTests.swift – dHash und Änderungsentscheid
import CoreGraphics
import Testing
@testable import ChronosKern

@Suite struct DHashTests {
    @Test func gleichesBildAbstandNull() {
        let a = DHash(bild: testbild())!, b = DHash(bild: testbild())!
        #expect(a.abstand(b) == 0)
        #expect(a.woerter.count == 16)
    }

    @Test func kleineAenderungUnterSchwelle() {
        let a = DHash(bild: testbild())!
        let b = DHash(bild: testbild(rechteck: CGRect(x: 1500, y: 950, width: 6, height: 6)))!
        #expect(a.abstand(b) < 0.012)
    }

    @Test func grosseAenderungUeberSchwelle() {
        let a = DHash(bild: testbild())!
        // Neues Fenster mit Inhalt (Text): deutlich über der Schwelle.
        // Hinweis: Gleichförmige Flächen ändern nur Bits an ihren Kanten.
        let b = DHash(bild: testbild(rechteck: CGRect(x: 200, y: 400, width: 900, height: 500), text: "Neues Fenster mit Inhalt", schrift: 60))!
        print("dHash-Abstand grosses Fenster:", a.abstand(b))
        #expect(a.abstand(b) > 0.012)
    }

    @Test func bitsAusGraustufen() {
        // Jede Zeile fallend: alle Bits 1
        let px = (0..<32).flatMap { _ in (0..<33).map { UInt8(255 - $0 * 7) } }
        let h = DHash(graustufen: px)
        #expect(h.woerter.allSatisfy { $0 == UInt64.max })
        let null = DHash(graustufen: [UInt8](repeating: 9, count: 33 * 32))
        #expect(h.abstand(null) == 1)
    }
}

@Suite struct AenderungsPrueferTests {
    let a = DHash(graustufen: [UInt8](repeating: 0, count: 33 * 32))
    // b unterscheidet sich in 32 Bits (3,1 %)
    var b: DHash { DHash(graustufen: (0..<32).flatMap { _ in [UInt8(1)] + [UInt8](repeating: 0, count: 32) }) }
    // c unterscheidet sich in 4 Bits (0,4 %)
    var c: DHash { DHash(graustufen: (0..<32).flatMap { y in [UInt8(y < 4 ? 1 : 0)] + [UInt8](repeating: 0, count: 32) }) }

    @Test func ablauf() {
        var p = AenderungsPruefer(schwelle: 0.012, heartbeat: 60)
        #expect(p.pruefe(hash: a, kontext: "x", zeit: 0) == .speichern(.erster))
        #expect(p.pruefe(hash: a, kontext: "x", zeit: 2) == .verwerfen)
        #expect(p.pruefe(hash: c, kontext: "x", zeit: 4) == .verwerfen)
        #expect(p.pruefe(hash: b, kontext: "x", zeit: 6) == .speichern(.aenderung))
        #expect(p.pruefe(hash: b, kontext: "y", zeit: 8) == .speichern(.kontext))
        #expect(p.pruefe(hash: b, kontext: "y", zeit: 67) == .verwerfen)
        #expect(p.pruefe(hash: b, kontext: "y", zeit: 68) == .speichern(.heartbeat))
    }

    @Test func vergleichtMitGespeichertemFrame() {
        // Kleine Schritte summieren sich: Vergleich immer mit dem zuletzt GESPEICHERTEN Hash.
        var p = AenderungsPruefer(schwelle: 0.012, heartbeat: 600)
        _ = p.pruefe(hash: a, kontext: "x", zeit: 0)
        var stufe = 0
        var gespeichert = false
        for zeile in 1...8 {   // jede Stufe ändert 4 Bits mehr gegenüber a
            stufe = zeile
            let h = DHash(graustufen: (0..<32).flatMap { y in [UInt8(y < 4 * zeile ? 1 : 0)] + [UInt8](repeating: 0, count: 32) })
            if p.pruefe(hash: h, kontext: "x", zeit: Double(zeile * 2)) != .verwerfen { gespeichert = true; break }
        }
        #expect(gespeichert)
        #expect(stufe == 4)   // 16 Bits = 1,56 % ≥ 1,2 %
    }

    @Test func zuruecksetzen() {
        var p = AenderungsPruefer(schwelle: 0.012, heartbeat: 60)
        _ = p.pruefe(hash: a, kontext: "x", zeit: 0)
        p.zuruecksetzen()
        #expect(p.pruefe(hash: a, kontext: "x", zeit: 1) == .speichern(.erster))
    }
}
