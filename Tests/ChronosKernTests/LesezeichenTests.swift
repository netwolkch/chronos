// LesezeichenTests.swift – Lesezeichen setzen, ändern, entfernen und mit der Aufnahme verschwinden lassen; Löschen aus dem Menü
// Kontext: nur Temp-Ordner mit erfundenen Daten. Gleiche Fälle wie in LesezeichenTests.cs.

import Foundation
import Testing
@testable import ChronosKern

@Suite struct LesezeichenTests {
    func bild(_ ablage: Ablage, _ h: Int, _ m: Int) throws -> FrameInfo {
        let l = try Leser(ablage: ablage), t = zeitpunkt(2026, 12, 17, h, m)
        let b = try #require(try l.bildschirme(von: t - 60, bis: t + 60).first)
        return try #require(try l.frames(von: t, bis: t + 60, displayID: b.displayID).first)
    }

    func ablage() throws -> Ablage {
        let o = tempOrdner()
        try Testdaten.erzeugen(ordner: o)
        return Ablage(ordner: o)
    }

    @Test func setzenAendernEntfernen() throws {
        let a = try ablage(); defer { try? FileManager.default.removeItem(at: a.ordner) }
        let s = LesezeichenSpeicher(ablage: a)
        #expect(try s.lesen().isEmpty)
        let (f1, f2) = (try bild(a, 8, 2), try bild(a, 8, 16))
        try s.setzen(f1, notiz: "  Rückruf \n")
        #expect(try s.setzen(f2, notiz: "").map(\.zeit) == [f2.zeit, f1.zeit])
        // Dasselbe Bild nochmals: nur die Notiz ändert sich
        let l = try s.setzen(f1, notiz: "erledigt")
        #expect(l.count == 2 && l[1].notiz == "erledigt" && l[1].appName == f1.appName && l[1].displayID == f1.displayID)
        #expect(try s.lesen() == l)
        #expect(try s.entfernen(l[0].id).map(\.zeit) == [f1.zeit])
    }

    @Test func verschwindetMitDerAufnahme() throws {
        let a = try ablage(); defer { try? FileManager.default.removeItem(at: a.ordner) }
        let s = LesezeichenSpeicher(ablage: a)
        let (f1, f2) = (try bild(a, 8, 2), try bild(a, 8, 16))
        try s.setzen(f1, notiz: "bleibt"); try s.setzen(f2, notiz: "geht")
        let index = try Index(pfad: a.datenbank.path)
        let l = Loeschung(ablage: a, index: index), von = zeitpunkt(2026, 12, 17, 8, 17), bis = zeitpunkt(2026, 12, 17, 8, 18)
        _ = try l.ausfuehren(von: von, bis: bis, trocken: true)
        #expect(try s.lesen().count == 2)
        _ = try l.ausfuehren(von: von, bis: bis)
        #expect(try s.lesen().map(\.notiz) == ["bleibt"])
        _ = try Retention(ablage: a, index: index).ausfuehren(tage: 1, deckelBytes: nil, jetzt: Date(timeIntervalSince1970: von + 10 * 86_400))
        #expect(try s.lesen().isEmpty)
        #expect(try !String(contentsOf: a.lesezeichen, encoding: .utf8).contains("bleibt"))
    }

    @Test func unlesbareDateiBleibt() throws {
        let a = try ablage(); defer { try? FileManager.default.removeItem(at: a.ordner) }
        let s = LesezeichenSpeicher(ablage: a), f = try bild(a, 8, 2)
        try Data("{ kaputt".utf8).write(to: a.lesezeichen)
        #expect(throws: (any Error).self) { try s.setzen(f, notiz: "x") }
        #expect(try String(contentsOf: a.lesezeichen, encoding: .utf8) == "{ kaputt")
        // Löschen geht trotzdem
        let r = try Loeschung(ablage: a, index: Index(pfad: a.datenbank.path)).ausfuehren(von: f.zeit, bis: f.zeit)
        #expect(r.segmente == 1)
    }

    @Test func loeschenOhneAufnahme() throws {
        let a = try ablage(); defer { try? FileManager.default.removeItem(at: a.ordner) }
        let leser = try Leser(ablage: a), von = zeitpunkt(2026, 12, 17, 8, 16), bis = zeitpunkt(2026, 12, 17, 8, 17)
        // Ganze Abschnitte: Es beginnt früher als verlangt
        #expect(try leser.loeschbeginn(von: von, bis: bis) == zeitpunkt(2026, 12, 17, 8, 15))
        let r = try Auftraege.loeschen(a, von: von, bis: bis)
        #expect(r.segmente == 1 && r.von == zeitpunkt(2026, 12, 17, 8, 15))
        #expect(try leser.loeschbeginn(von: von, bis: bis) == nil)
        #expect(!Sperre.gehalten(a.sperre))
    }

    @Test func loeschenUeberDieAufnahme() throws {
        let a = try ablage(); defer { try? FileManager.default.removeItem(at: a.ordner) }
        let sperre = try #require(Sperre.versuchen(a.sperre)); defer { sperre.freigeben() }
        // Antwortet niemand, wird der Auftrag zurückgezogen: Er darf nicht später noch löschen
        #expect(throws: (any Error).self) { try Auftraege.loeschen(a, von: 1, bis: 2, timeout: 0.5) }
        #expect(Auftraege.offene(a).isEmpty)
    }
}
