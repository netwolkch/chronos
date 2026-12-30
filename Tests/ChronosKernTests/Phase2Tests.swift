// Phase2Tests.swift – Suchsyntax, Leser, Zeitbereich, Löschen, Retention-Plan, Lagebild, Sperre, Aufträge
import Foundation
import Testing
@testable import ChronosKern

@Suite struct SuchsyntaxTests {
    @Test func woerterUndPhrasen() {
        let a = Suchanfrage.lesen("drucker \"2. OG\" müller")
        #expect(a.positiv == [Suchbegriff("drucker"), Suchbegriff("2. OG"), Suchbegriff("müller")])
        #expect(a.ftsAusdruck == "\"drucker\" AND \"2. OG\" AND \"müller\"")
    }

    @Test func praefixNegativUndApp() {
        let a = Suchanfrage.lesen("SRV-* -test app:teams app:\"Microsoft Edge\" -\"alte phrase\"")
        #expect(a.positiv == [Suchbegriff("SRV-", praefix: true)])
        #expect(a.negativ == [Suchbegriff("test"), Suchbegriff("alte phrase")])
        #expect(a.apps == ["teams", "Microsoft Edge"])
        #expect(a.ftsAusdruck == "(\"SRV-\" *) NOT (\"test\" OR \"alte phrase\")")
    }

    @Test func sonderzeichenSindKeineSyntax() {
        let a = Suchanfrage.lesen("C:\\Windows\\System32 AND (x) \"zit\"\"at\"")
        #expect(a.positiv.map(\.text) == ["C:\\Windows\\System32", "AND", "(x)", "zit", "at"])
        #expect(a.ftsAusdruck?.contains("\"AND\"") == true)
        // Nur Satzzeichen: wird ignoriert
        #expect(Suchanfrage.lesen("- * \"\" ()").istLeer)
        #expect(Suchanfrage.lesen("„Grüezi mitenand“").positiv == [Suchbegriff("Grüezi mitenand")])
    }

    @Test func nurAusschliessenGibtKeinenAusdruck() {
        let a = Suchanfrage.lesen("-foo")
        #expect(a.ftsAusdruck == nil)
        #expect(a.istLeer)
    }

    @Test func hervorheben() {
        #expect(Suchanfrage.lesen("SRV-FAB* \"Drucker Müller\"").hervorheben == ["srv-fab", "drucker müller"])
        #expect(Suchanfrage.woerter("SRV-FAB") == ["srv", "fab"])
    }
}

@Suite struct LeserTests {
    func vorbereiten() throws -> (URL, Leser) {
        let o = tempOrdner()
        try Testdaten.erzeugen(ordner: o)
        return (o, try Leser(ablage: Ablage(ordner: o)))
    }
    let tag = (zeitpunkt(2026, 12, 17, 0, 0), zeitpunkt(2026, 12, 18, 0, 0))

    @Test func sucheMitSyntax() throws {
        let (o, l) = try vorbereiten(); defer { try? FileManager.default.removeItem(at: o) }
        let host = try l.suchen(.lesen("SRV-FAB-01"), von: tag.0, bis: tag.1)
        #expect(!host.isEmpty)
        #expect(host.allSatisfy { $0.appName == "Terminal" || $0.fensterTitel?.contains("SRV-FAB-01") == true })
        #expect(host.first!.auszug.contains("\u{2}"))
        #expect(host.first!.bildschirm == "d1")
        // Neueste zuerst
        #expect(host.map(\.zeit) == host.map(\.zeit).sorted(by: >))
        // Präfix, Umlaut ohne Diakritika, Phrase
        #expect(try !l.suchen(.lesen("SRV-F*"), von: tag.0, bis: tag.1).isEmpty)
        #expect(try l.suchen(.lesen("muller"), von: tag.0, bis: tag.1).count == 1)   // Text-Dedupe: eine Zeile
        #expect(try l.suchen(.lesen("\"Drucker Müller\""), von: tag.0, bis: tag.1).count == 1)
        #expect(try l.suchen(.lesen("\"Müller Drucker\""), von: tag.0, bis: tag.1).isEmpty)
        // Ausschliessen und App-Filter
        #expect(try l.suchen(.lesen("Ticket -Drucker"), von: tag.0, bis: tag.1).isEmpty)
        #expect(try l.suchen(.lesen("SRV-FAB-01 app:outlook"), von: tag.0, bis: tag.1).isEmpty)
        #expect(try !l.suchen(.lesen("SRV-FAB-01 app:term"), von: tag.0, bis: tag.1).isEmpty)
        #expect(try l.suchen(.lesen("SRV-FAB-01"), von: tag.0, bis: tag.1, apps: ["com.microsoft.edgemac"]).isEmpty)
        // Zeitraum
        #expect(try l.suchen(.lesen("SRV-FAB-01"), von: tag.1, bis: tag.1 + 86_400).isEmpty)
        // Sonderzeichen brechen die Abfrage nicht
        _ = try l.suchen(.lesen("C:\\Windows (x) OR NEAR \"a"), von: tag.0, bis: tag.1)
    }

    @Test func appsUndZeitleiste() throws {
        let (o, l) = try vorbereiten(); defer { try? FileManager.default.removeItem(at: o) }
        let apps = try l.apps(von: tag.0, bis: tag.1)
        #expect(apps.first?.name == "Microsoft Edge" || apps.first?.name == "Terminal")
        #expect(apps.count == 4)
        let b = try l.bildschirme(von: tag.0, bis: tag.1)
        #expect(b.map(\.kuerzel) == ["d1"])
        let frames = try l.frames(von: tag.0, bis: tag.1, displayID: b[0].displayID)
        #expect(frames.count == 41 * 6)
        #expect(frames.map(\.zeit) == frames.map(\.zeit).sorted())
        let tage = try l.tage()
        #expect(tage.count == 1, "\(tage)")   // lokale Zeitzone der Maschine
        let d = try l.detail(frames[200].id)
        #expect(d?.text.contains("Drucker") == true)
        #expect(d?.breite == 1920)
    }

    @Test func gruppen() throws {
        let (o, l) = try vorbereiten(); defer { try? FileManager.default.removeItem(at: o) }
        let t = try l.suchen(.lesen("SRV-FAB-01"), von: tag.0, bis: tag.1)
        let g = TrefferGruppe.bilden(t)
        #expect(g.count == 1)
        #expect(g[0].treffer.count == t.count)
        #expect(g[0].von < g[0].bis)
        // Lücke grösser als erlaubt trennt
        #expect(TrefferGruppe.bilden(t, luecke: 5).count == t.count)
    }

    @Test func kuerzelAusPfad() {
        #expect(Leser.kuerzel(ausPfad: "video/2026-12-20/1110-d2.mov") == "d2")
        #expect(Leser.kuerzel(ausPfad: "video/2026-12-20/1110-d1-b.mov") == "d1")
    }
}

@Suite struct LoeschenTests {
    @Test func bereichLoeschtGanzeSegmenteUndFTS() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        try Testdaten.erzeugen(ordner: o)
        let ablage = Ablage(ordner: o)
        let idx = try Index(pfad: ablage.datenbank.path)
        let vorher = try idx.db.zahl("SELECT count(*) FROM frame")
        // 08:16–08:17 liegt im Segment 08:15–08:20
        let l = Loeschung(ablage: ablage, index: idx)
        let trocken = try l.ausfuehren(von: zeitpunkt(2026, 12, 17, 8, 16), bis: zeitpunkt(2026, 12, 17, 8, 17), trocken: true)
        #expect(trocken.segmente == 1 && trocken.frames == 30)
        #expect(try idx.db.zahl("SELECT count(*) FROM frame") == vorher)
        let r = try l.ausfuehren(von: zeitpunkt(2026, 12, 17, 8, 16), bis: zeitpunkt(2026, 12, 17, 8, 17))
        #expect(r.segmente == 1 && r.frames == 30)
        #expect(r.von == zeitpunkt(2026, 12, 17, 8, 15))
        #expect(try idx.db.zahl("SELECT count(*) FROM frame") == vorher - 30)
        #expect(try idx.db.zahl("SELECT count(*) FROM frame_text WHERE rowid NOT IN (SELECT id FROM frame)") == 0)
        // Bereich über zwei Segmente
        let r2 = try l.ausfuehren(von: zeitpunkt(2026, 12, 17, 8, 4), bis: zeitpunkt(2026, 12, 17, 8, 6))
        #expect(r2.segmente == 2)
    }

    @Test func ocrNachLoeschenLegtKeineVerwaisteZeileAn() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let idx = try Index(pfad: o.appendingPathComponent("index.db").path)
        let s = try idx.segmentAnlegen(pfad: "video/a.mov", start: 0, breite: 10, hoehe: 10, displayID: "D", displayName: nil)
        let f = try idx.frameEinfuegen(NeuerFrame(segmentID: s, pts: 0, capturedAt: 1, bundleID: nil, appName: "A",
                                                  fensterTitel: nil, url: nil))
        try idx.db.exec("DELETE FROM segment")
        try idx.ocrSpeichern(frameID: f, text: "x", textHash: "h", boxes: Data("[]".utf8), indexieren: true, appName: "A",
                             fensterTitel: nil)
        #expect(try idx.db.zahl("SELECT count(*) FROM frame_text") == 0)
    }
}

@Suite struct ZeitbereichTests {
    let k = zuerich()
    var jetzt: Date { Date(timeIntervalSince1970: zeitpunkt(2026, 12, 21, 15, 0)) }

    @Test func ganzerTag() throws {
        var kal = Calendar(identifier: .gregorian); kal.timeZone = TimeZone(identifier: "Europe/Zurich")!
        let (a, b) = try Zeitbereich.ausArgumenten(von: nil, bis: nil, letzte: nil, tag: "17.12.2026", kalender: kal)
        #expect(b - a == 86_400)
        let (c, _) = try Zeitbereich.ausArgumenten(von: "14:00", bis: nil, letzte: nil, tag: "17.12.2026", kalender: kal)
        #expect(c - a == 14 * 3600)
        #expect(throws: ZeitbereichFehler.self) { try Zeitbereich.ausArgumenten(von: "14:00", bis: nil, letzte: nil, tag: nil) }
    }

    @Test func dauer() {
        #expect(Zeitbereich.dauer("15m") == 900)
        #expect(Zeitbereich.dauer("1h") == 3600)
        #expect(Zeitbereich.dauer("2h30m") == 9000)
        #expect(Zeitbereich.dauer("45") == 2700)
        #expect(Zeitbereich.dauer("10min") == 600)
        #expect(Zeitbereich.dauer("abc") == nil)
        #expect(Zeitbereich.dauer("5x") == nil)
        #expect(Zeitbereich.dauer("0") == nil)
    }

    @Test func vonBis() throws {
        let r = try Zeitbereich.ausArgumenten(von: "14:00", bis: "14:20", letzte: nil, tag: nil, jetzt: jetzt, kalender: k)
        #expect(r.0 == zeitpunkt(2026, 12, 21, 14, 0) && r.1 == zeitpunkt(2026, 12, 21, 14, 20))
        let t = try Zeitbereich.ausArgumenten(von: "8:05", bis: "9:00", letzte: nil, tag: "17.12.2026", jetzt: jetzt, kalender: k)
        #expect(t.0 == zeitpunkt(2026, 12, 17, 8, 5))
        let ueber = try Zeitbereich.ausArgumenten(von: "20.12.2026 23:50", bis: "21.12.2026 00:10", letzte: nil, tag: nil,
                                                  jetzt: jetzt, kalender: k)
        #expect(ueber.1 - ueber.0 == 1200)
        let l = try Zeitbereich.ausArgumenten(von: nil, bis: nil, letzte: "15m", tag: nil, jetzt: jetzt, kalender: k)
        #expect(l.1 - l.0 == 900 && l.1 == jetzt.timeIntervalSince1970)
        #expect(throws: ZeitbereichFehler.umgekehrt) {
            try Zeitbereich.ausArgumenten(von: "15:00", bis: "14:00", letzte: nil, tag: nil, jetzt: jetzt, kalender: k)
        }
        #expect(throws: ZeitbereichFehler.fehlt) {
            try Zeitbereich.ausArgumenten(von: "15:00", bis: nil, letzte: nil, tag: nil, jetzt: jetzt, kalender: k)
        }
        #expect(throws: ZeitbereichFehler.ungueltig("25:00")) {
            try Zeitbereich.ausArgumenten(von: "25:00", bis: "26:00", letzte: nil, tag: nil, jetzt: jetzt, kalender: k)
        }
    }
}

@Suite struct RetentionPlanTests {
    let k = zuerich()
    func d(_ t: Int, _ h: Int, _ m: Int = 0) -> Date { Date(timeIntervalSince1970: zeitpunkt(2026, 12, t, h, m)) }

    @Test func faellig() {
        #expect(RetentionPlan.faellig(letzter: nil, jetzt: d(21, 10), kalender: k))
        // Lief heute um 03:05 → erst morgen ab 03:00 wieder
        #expect(!RetentionPlan.faellig(letzter: d(21, 3, 5), jetzt: d(21, 23), kalender: k))
        #expect(RetentionPlan.faellig(letzter: d(21, 3, 5), jetzt: d(22, 3, 1), kalender: k))
        #expect(!RetentionPlan.faellig(letzter: d(21, 3, 5), jetzt: d(22, 2, 59), kalender: k))
        // Lief gestern Abend, heute ist es nach 3 Uhr → fällig
        #expect(RetentionPlan.faellig(letzter: d(20, 22), jetzt: d(21, 8), kalender: k))
        // Lief um 01:00, jetzt 02:00 → nicht fällig
        #expect(!RetentionPlan.faellig(letzter: d(21, 1), jetzt: d(21, 2), kalender: k))
        // Mehr als 24 h her
        #expect(RetentionPlan.faellig(letzter: d(19, 10), jetzt: d(20, 10, 1), kalender: k))
    }
}

@Suite struct LagebildTests {
    let jetzt = Date(timeIntervalSince1970: zeitpunkt(2026, 12, 21, 10, 0))
    func zustand(_ lage: Zustand.Lage, aktualisiert: Double = 5, screenshot: Double? = 2, frame: Double? = 3,
                 pause: Double? = nil) -> Zustand {
        let t = jetzt.timeIntervalSince1970
        return Zustand(pid: 1, gestartet: t - 100, aktualisiert: t - aktualisiert, lage: lage, meldung: nil,
                       berechtigungBildschirm: true, letzterScreenshot: screenshot.map { t - $0 },
                       letzterFrame: frame.map { t - $0 }, pauseBis: pause, aufAkku: false, intervall: 2,
                       bildschirme: [], ausfuehrbar: "")
    }

    @Test func zustaende() {
        let k = zuerich()
        func b(_ z: Zustand?, lebt: Bool = true, erwartet: Bool = true) -> Lagebild {
            Lagebild.bestimmen(zustand: z, prozessLebt: lebt, erwartet: erwartet, jetzt: jetzt, kalender: k)
        }
        #expect(b(zustand(.laeuft)).art == .laeuft)
        #expect(b(zustand(.laeuft)).text == "Aufnahme läuft · letzter Frame vor 3 s")
        #expect(b(zustand(.laeuft, aktualisiert: 90)).warnung == .haengt)
        #expect(b(zustand(.laeuft, screenshot: 45)).warnung == .keinScreenshot)
        #expect(b(zustand(.keineBerechtigung)).warnung == .keineBerechtigung)
        #expect(b(zustand(.keineFrames)).art == .warnung)
        #expect(b(zustand(.gesperrt)).art == .ruht)
        var aus = zustand(.ausgelassen, screenshot: 600)
        aus.meldung = "Systemeinstellungen"
        #expect(b(aus).art == .ruht && b(aus).warnung == nil)
        #expect(b(aus).text == "Ruht · Systemeinstellungen im Vordergrund (ausgenommen)")
        let p = b(zustand(.pausiert, pause: zeitpunkt(2026, 12, 21, 14, 30)))
        #expect(p.art == .pausiert && p.text == "Pausiert bis 14:30")
        #expect(b(zustand(.pausiert, pause: -1)).text == "Pausiert")
        #expect(b(zustand(.laeuft), lebt: false).warnung == .gestoppt)
        #expect(b(nil, lebt: false, erwartet: false).art == .gestoppt)
        #expect(b(zustand(.beendet), erwartet: false).art == .gestoppt)
    }
}

@Suite struct SperreUndAuftraegeTests {
    @Test func sperreExklusiv() {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let url = o.appendingPathComponent("aufnahme.lock")
        #expect(!Sperre.gehalten(url))
        let a = Sperre.versuchen(url)
        #expect(a != nil)
        #expect(Sperre.gehalten(url))
        // flock gilt pro offener Datei: ein zweiter Versuch im selben Prozess scheitert ebenfalls
        #expect(Sperre.versuchen(url) == nil)
        a?.freigeben()
        #expect(!Sperre.gehalten(url))
        #expect(Sperre.versuchen(url) != nil)
    }

    @Test func auftragHinUndZurueck() {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let ablage = Ablage(ordner: o)
        let a = Auftrag(art: .loeschen, von: 1, bis: 2, trocken: true)
        try? Auftraege.einreichen(ablage, a)
        #expect(Auftraege.offene(ablage) == [a])
        var b = RetentionBericht(); b.segmente = 3
        Auftraege.erledigt(ablage, AuftragErgebnis(id: a.id, ok: true, bericht: b))
        #expect(Auftraege.offene(ablage).isEmpty)
        #expect(Auftraege.abwarten(ablage, id: a.id, timeout: 1)?.bericht?.segmente == 3)
        #expect(Auftraege.ergebnis(ablage, id: a.id) == nil)
        // Verfallene Aufträge
        var alt = Auftrag(art: .aufraeumen); alt.erstellt -= 7200
        try? Auftraege.einreichen(ablage, alt)
        #expect(Auftraege.offene(ablage).isEmpty)
    }
}
