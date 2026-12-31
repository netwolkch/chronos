// ProjekteTests.swift – Zeit pro Projekt: Abschnitte, gemerkte Zuordnungen, Vorschlag der KI, was hinausgeht
// Kontext: Temp-Ordner und ein nachgestellter Dienst. Es geht nichts ins Netz.
import Foundation
import Testing
@testable import ChronosKern

@Suite struct ProjekteTests {
    func f(_ id: Int64, _ zeit: Double, _ app: String, _ titel: String?) -> FrameInfo {
        FrameInfo(id: id, zeit: zeit, appName: app, bundleID: "b." + app, fensterTitel: titel, segmentPfad: "", pts: 0, displayID: "d")
    }
    /// Mail (180 s), Browser (60 s), Mail (2 s, dann Lücke), Word (60 + 2 s)
    var frames: [FrameInfo] {
        [f(1, 0, "Mail", "Posteingang"), f(2, 60, "Mail", "Posteingang"), f(3, 120, "Mail", "Posteingang"), f(4, 180, "Browser", "Muster AG – Portal"),
         f(5, 240, "Mail", "Posteingang"), f(6, 1000, "Word", "Offerte\nMuster AG"), f(7, 1060, "Word", "Offerte\nMuster AG")]
    }
    let tag = "2026-12-17"

    @Test func abschnitteErgebenDieselbeSummeWieDieUebersicht() {
        let a = Tagesabschnitt.bilden(frames)
        #expect(a.map(\.id) == [2, 4, 5, 6])
        #expect(a.map(\.sekunden) == [180, 60, 2, 62])
        #expect(a[3].titel == "Offerte Muster AG" && a[3].bis == 1062)
        #expect(a.reduce(0) { $0 + $1.sekunden } == Tagesuebersicht(frames: frames).sekunden)
        #expect(Tagesabschnitt.bilden([]).isEmpty)
    }

    @Test func vorschlagLesen() throws {
        let t = """
            Hier: ```json
            {"projekte":[{"name":" Muster AG ","taetigkeit":"Offerte","abschnitte":[4,"F6",999]},{"name":"Anderes","abschnitte":[6]},{"name":"","abschnitte":[2]}]}
            ```
            """
        let v = try #require(Projektvorschlag(antwort: t, bekannt: [2, 4, 5, 6]))
        #expect(v.projekt == [4: "Muster AG", 6: "Muster AG"])
        #expect(v.taetigkeit == ["muster ag": "Offerte"])
        for s in ["", "Ich weiss es nicht.", "{\"x\":1}", "{\"projekte\":[{\"name\":\"A\",\"absch"] { #expect(Projektvorschlag(antwort: s, bekannt: [1]) == nil, "\(s)") }
    }

    @Test func vonHandGehtVorUndNichtsGehtVerloren() throws {
        let a = Tagesabschnitt.bilden(frames)
        var v = Projektvorschlag()
        v.projekt = [2: "Büro", 4: "MUSTER AG", 6: "Falsch"]
        v.taetigkeit = ["muster ag": "Offerte überarbeitet"]
        let regel = Projektregel(projekt: "Muster AG", fuer: a[3], titel: "muster ag")
        let t = Projekttag(abschnitte: a, tag: tag, regeln: [regel], vorschlag: v)
        #expect(t.projekte.map(\.name) == ["Büro", "Muster AG"])
        #expect(t.projekte.map(\.sekunden) == [180, 122])
        #expect(t.offenSekunden == 2 && t.sekunden == 304)
        #expect(t.projekte[1].taetigkeit == "Offerte überarbeitet")
        #expect(t.projekte[1].fenster.map { $0.regel != nil } == [true, false])
        #expect(t.text(titel: "Tag").contains("Muster AG: 2 min · Offerte überarbeitet"))
    }

    @Test func regeln() {
        let a = Tagesabschnitt.bilden(frames), word = a[3]
        let app = Projektregel(projekt: "Alles Word", fuer: word, titel: "", erstellt: 1)
        #expect(app.gilt(word, tag: tag) && !app.gilt(a[0], tag: tag))
        let neuer = Projektregel(projekt: "Muster AG", fuer: word, titel: "MUSTER", erstellt: 2)
        let nurHeute = Projektregel(projekt: "Heute", fuer: word, titel: word.titel, tag: tag, erstellt: 0)
        #expect([neuer, app].passende(word, tag: tag)?.projekt == "Muster AG")
        #expect([neuer, app, nurHeute].passende(word, tag: tag)?.projekt == "Heute")
        #expect([neuer, app, nurHeute].passende(word, tag: "2026-12-18")?.projekt == "Muster AG")
    }

    @Test func speicher() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let s = ProjektSpeicher(ablage: Ablage(ordner: o)), a = Tagesabschnitt.bilden(frames)
        #expect(try s.lesen().isEmpty)
        try s.setzen(Projektregel(projekt: "Alt", fuer: a[3], titel: "Muster AG"))
        try s.setzen(Projektregel(projekt: "Muster AG", fuer: a[3], titel: "muster ag"))
        try s.setzen(Projektregel(projekt: "Büro", fuer: a[0], titel: ""))
        #expect(try s.lesen().map(\.projekt) == ["Muster AG", "Büro"])
        #expect(try s.lesen().projektnamen == ["Büro", "Muster AG"])
        try s.entfernen(try s.lesen()[0].id)
        #expect(try s.lesen().map(\.projekt) == ["Büro"])
        // Kaputte Datei: Fehler statt Überschreiben
        try Data("[{".utf8).write(to: Ablage(ordner: o).projekte)
        #expect(throws: (any Error).self) { try s.setzen(Projektregel(projekt: "X", fuer: a[0], titel: "")) }
        #expect(try Data(contentsOf: Ablage(ordner: o).projekte) == Data("[{".utf8))
    }

    @Test func gesperrtesGehtNieHinaus() async throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        try Testdaten.erzeugen(ordner: o)
        let ablage = Ablage(ordner: o)
        let von = zeitpunkt(2026, 12, 17, 0, 0), bis = zeitpunkt(2026, 12, 18, 0, 0)
        let l = try Leser(ablage: ablage)
        let schirm = try #require(try l.bildschirme(von: von, bis: bis).first)
        let a = Tagesabschnitt.bilden(try l.frames(von: von, bis: bis, displayID: schirm.displayID))
        let mail = try #require(a.first { $0.appName == "Microsoft Outlook" }), term = try #require(a.first { $0.appName == "Terminal" })
        let w = try KIWerkzeuge(ablage: ablage, kalender: zuerich())
        w.eingrenzen(von: von, bis: bis, sperre: KISperre(apps: ["com.microsoft.Outlook"]))
        // Die KI ordnet auch die gesperrte Nummer zu: Sie kennt sie nicht, also zählt das nicht
        let d = DrehbuchDienst([
            KIAntwort(teile: [.aufruf(id: "1", name: "tagesabschnitte", eingabe: "{}"), .aufruf(id: "2", name: "text_lesen", eingabe: "{\"frames\":[\(mail.id)]}")], ende: .werkzeuge),
            KIAntwort(teile: [.text("{\"projekte\":[{\"name\":\"Fabrik\",\"abschnitte\":[\(term.id),\(mail.id)]}]}")], ende: .fertig),
        ])
        let regeln = [Projektregel(projekt: "Server", fuer: term, titel: "SRV-FAB")]
        let s = Sammler()
        let v = try await KIProjekte.zuordnen(a, tag: tag, regeln: regeln, sprache: "Deutsch", tuer: KITuer(dienst: d, erlaubt: { true }), werkzeuge: w, melden: s.melden)
        #expect(v.projekt == [term.id: "Fabrik"])
        #expect(s.gesendet.count == 2)
        #expect(s.gesendet[0].text.contains("Bekannte Projekte: Server") && s.gesendet[0].text.contains("| Projekt: Server"), "\(s.gesendet[0].text)")
        #expect(!d.anfragen.contains { "\($0)".contains("Drucker") || "\($0)".contains("Outlook") })
        #expect(d.anfragen[0].werkzeuge.map(\.name) == ["tagesabschnitte", "text_lesen"])
        // Unlesbare Antwort ist ein Fehler, kein leerer Tag
        await #expect(throws: KIFehler.zuordnung) {
            _ = try await KIProjekte.zuordnen(a, tag: tag, regeln: [], sprache: "Deutsch",
                                              tuer: KITuer(dienst: DrehbuchDienst([KIAntwort(teile: [.text("Tut mir leid.")], ende: .fertig)]), erlaubt: { true }), werkzeuge: w, melden: { _ in })
        }
        // In «KI fragen» gibt es das Werkzeug nicht
        #expect(try KIWerkzeuge(ablage: ablage).ausfuehren("tagesabschnitte", eingabe: "{}").text.contains("gibt es nicht"))
    }
}
