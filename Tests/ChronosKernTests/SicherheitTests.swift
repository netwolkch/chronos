// SicherheitTests.swift – Prüfungen aus dem Sicherheitsaudit vom 24.12.2026
// Kontext: Temp-Ordner, keine Freigaben nötig.

import Foundation
import Testing
@testable import ChronosKern

@Suite struct SicherheitTests {
    /// Minimales ZIP ohne Kompression. `symlink` setzt Unix-Rechte 0o120777 in den externen Attributen.
    static func zip(_ eintraege: [(name: String, symlink: Bool)], lokalerName: ((String) -> String)? = nil) -> Data {
        var d = Data(), zentral = Data()
        func u16(_ v: Int, _ z: inout Data) { z.append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]) }
        func u32(_ v: Int, _ z: inout Data) { u16(v & 0xFFFF, &z); u16(v >> 16 & 0xFFFF, &z) }
        for e in eintraege {
            let lokal = d.count
            let name = Data(e.name.utf8), lname = Data((lokalerName?(e.name) ?? e.name).utf8)
            u32(0x0403_4b50, &d); u16(20, &d); u16(0, &d); u16(0, &d); u16(0, &d); u16(0, &d)
            u32(0, &d); u32(0, &d); u32(0, &d); u16(lname.count, &d); u16(0, &d); d.append(lname)
            u32(0x0201_4b50, &zentral); u16(3 << 8 | 20, &zentral); u16(20, &zentral); u16(0, &zentral); u16(0, &zentral)
            u16(0, &zentral); u16(0, &zentral); u32(0, &zentral); u32(0, &zentral); u32(0, &zentral)
            u16(name.count, &zentral); u16(0, &zentral); u16(0, &zentral); u16(0, &zentral); u16(0, &zentral)
            u32((e.symlink ? 0o120777 : 0o100644) << 16, &zentral); u32(lokal, &zentral); zentral.append(name)
        }
        let start = d.count
        d.append(zentral)
        u32(0x0605_4b50, &d); u16(0, &d); u16(0, &d); u16(eintraege.count, &d); u16(eintraege.count, &d)
        u32(zentral.count, &d); u32(start, &d); u16(0, &d)
        return d
    }

    @Test func zipEintraege() throws {
        let gut = Self.zip([("Chronos.app/", false), ("Chronos.app/Contents/Info.plist", false), ("__MACOSX/._Chronos.app", false)])
        #expect(try ZipEintraege.lesen(gut).map(\.name) == ["Chronos.app/", "Chronos.app/Contents/Info.plist", "__MACOSX/._Chronos.app"])
        try ZipEintraege.pruefen(ZipEintraege.lesen(gut))

        let schlecht: [[(name: String, symlink: Bool)]] = [
            [("Chronos.app/x", false), ("Chronos.app/Contents/Helpers", true)],      // Symlink
            [("Chronos.app/x", false), ("../LaunchAgents/x.plist", false)],          // ausserhalb
            [("Chronos.app/x", false), ("Chronos.app/../../x", false)],
            [("Chronos.app/x", false), ("/Users/x/Library/x", false)],               // absolut
            [("Chronos.app/x", false), ("Chronos.app//x", false)],
            [("Chronos.app/x", false), ("Chronos.app\\..\\x", false)],
            [("Anderes.app/x", false)],                                               // keine Chronos.app
        ]
        for z in schlecht {
            #expect(throws: UpdateFehler.entpacken) { try ZipEintraege.pruefen(ZipEintraege.lesen(Self.zip(z))) }
        }
        // Lokaler Kopf mit anderem Namen als im Verzeichnis: ditto sähe etwas anderes
        let verschieden = Self.zip([("Chronos.app/aaaa", false)], lokalerName: { _ in "../../aaaa" })
        #expect(throws: UpdateFehler.entpacken) { try ZipEintraege.lesen(verschieden) }
        #expect(throws: UpdateFehler.entpacken) { try ZipEintraege.lesen(Data("kein zip".utf8)) }
        #expect(throws: UpdateFehler.entpacken) { try ZipEintraege.lesen(gut.prefix(gut.count - 4)) }
    }

    /// Ein ZIP mit Symlink wird abgelehnt, bevor ditto etwas anlegt.
    @Test func auspackenOhneDitto() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let zip = o.appendingPathComponent("a.zip")
        try Self.zip([("Chronos.app/", false), ("Chronos.app/Contents", true)]).write(to: zip)
        #expect(throws: UpdateFehler.entpacken) {
            try UpdatePruefung.auspacken(zip, in: o, vorbild: o, version: Version("9.0.0")!)
        }
        #expect(!FileManager.default.fileExists(atPath: o.appendingPathComponent("neu").path))
    }

    @Test func neuesGeschuetztesFenster() {
        var k = Konfiguration()
        k.excludedBundleIDs = ["com.agilebits.onepassword7"]
        k.excludedWindowTitles = ["privat"]
        let alt = Konfiguration.SichtbaresFenster(id: 1, bundleID: "com.apple.Safari", titel: "Start")
        let pw = Konfiguration.SichtbaresFenster(id: 2, bundleID: "com.agilebits.onepassword7", titel: nil)
        let privat = Konfiguration.SichtbaresFenster(id: 3, bundleID: "com.apple.Safari", titel: "Privates Surfen")
        #expect(!k.unbekanntGeschuetzt([alt], ausgeschlossen: []))
        #expect(k.unbekanntGeschuetzt([alt, pw], ausgeschlossen: []))
        #expect(!k.unbekanntGeschuetzt([alt, pw], ausgeschlossen: [2]))
        #expect(k.unbekanntGeschuetzt([privat], ausgeschlossen: [2]))
    }

    @Test func kiSperreBeiKaputtenEinstellungen() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let ablage = Ablage(ordner: o)
        var ki = KIKonfiguration(); ki.gesperrteApps = ["a.b"]
        // Fehlt die Datei, gelten die Standards
        #expect(try KISperre.laden(ki: ki, ablage: ablage).gilt(bundleID: "a.b", titel: nil))
        var k = Konfiguration(); k.excludedBundleIDs = ["c.d"]
        let e = JSONEncoder()
        try e.encode(k).write(to: ablage.einstellungen)
        #expect(try KISperre.laden(ki: ki, ablage: ablage).gilt(bundleID: "c.d", titel: nil))
        // Falscher Typ: Lieber keine Antwort als eine ohne die eigenen Ausnahmen
        try Data("{\"retentionTage\": \"30\", \"excludedBundleIDs\": [\"c.d\"]}".utf8).write(to: ablage.einstellungen)
        #expect(throws: KIFehler.einstellungen) { try KISperre.laden(ki: ki, ablage: ablage) }
    }

    @Test func auftragsIDs() {
        #expect(Auftraege.idGueltig(UUID().uuidString.lowercased()))
        #expect(!Auftraege.idGueltig("../../Library/LaunchAgents/x"))
        #expect(!Auftraege.idGueltig(""))
    }

    @Test func segmentPfade() {
        #expect(Ablage.segmentPfadSicher("video/2026-12-24/1030-d1.mov"))
        #expect(Ablage.segmentPfadSicher("video/2026-12-24/1030-d1-b.mov"))
        #expect(!Ablage.segmentPfadSicher("video/../../index.db"))
        #expect(!Ablage.segmentPfadSicher("/Users/x/Documents/a.mov"))
        #expect(!Ablage.segmentPfadSicher("einstellungen.json"))
        #expect(!Ablage.segmentPfadSicher("video//a.mov"))
    }

    @Test func schluesselNichtInFehlertext() {
        let d = HTTPDienst(adresse: try! KIAdresse("https://x.ch/v1/"), schnittstelle: .openai, modell: "m", schluessel: "sk-geheim")
        #expect(d.ohneSchluessel(KIFehler.dienst(400, "Ungültig: sk-geheim")) as? KIFehler == .dienst(400, "Ungültig: …"))
        #expect(d.ohneSchluessel(KIFehler.limit) as? KIFehler == .limit)
    }
}
