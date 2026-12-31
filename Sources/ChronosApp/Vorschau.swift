// Vorschau.swift – rendert die Ansichten mit Testdaten als PNG (Entwicklung, ohne echte Aufnahmen)
// Kontext: Benutzerkontext. Aufruf: CHRONOS_DIR=<leerer Ordner> Chronos --vorschau <Zielordner>
// Nur prüfen, ob der Umschalter in allen Ansichten am selben Ort steht: --umschalter
// Nur die Tagesübersicht nach Projekt: --projekte
// Nur ein Erscheinungsbild: --nur hell | --nur dunkel (zwei Läufe mit je eigenem CHRONOS_DIR gehen parallel).
// Die Ansicht „KI fragen“ läuft gegen einen nachgestellten KI-Dienst (VorschauDienst). Mit
// CHRONOS_KI_TEST=http://127.0.0.1:PORT/v1 spricht sie stattdessen über HTTP mit einem eigenen Testserver.
// Legt in CHRONOS_DIR die Testdatenbank (Testdaten.swift) samt passender Videos an: Jeder Frame zeigt
// seinen OCR-Text an den Positionen der Boxen. Die Fenster erscheinen dabei kurz auf dem Bildschirm, in Hell und Dunkel, Deutsch und Englisch.

import AppKit
import ChronosKern
import CoreText
import SwiftUI

@MainActor
enum Vorschau {
    /// Stelle, an der die Zeitleiste ihre Hover-Vorschau zeigt (nur beim Rendern gesetzt).
    static var hover: Double?
    /// „Gesendeter Text“ aufgeklappt (nur beim Rendern gesetzt).
    static var gesendetOffen = false

    static func rendern(nach ziel: URL) {
        let ablage = Daten.shared.ablage
        guard ProcessInfo.processInfo.environment["CHRONOS_DIR"] != nil else {
            print("CHRONOS_DIR setzen (Testordner), damit keine echten Daten berührt werden."); return
        }
        do {
            try FileManager.default.createDirectory(at: ziel, withIntermediateDirectories: true)
            try Testdaten.erzeugen(ordner: ablage.ordner)
            try videosErzeugen(ablage)
        } catch { print("Vorschau: \(error)"); return }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        hover = Testdaten.zeit("08:34")

        let argumente = ProcessInfo.processInfo.arguments
        let nur = argumente.firstIndex(of: "--nur").flatMap { $0 + 1 < argumente.count ? argumente[$0 + 1] : nil }
        for (endung, stil) in [("hell", NSAppearance.Name.aqua), ("dunkel", .darkAqua)] where nur == nil || nur == endung {
            NSApp.appearance = NSAppearance(named: stil)
            /// Ein Bild pro Sprache. Das Fenster bleibt offen, prüft also auch den Wechsel im Betrieb.
            func bild(_ f: NSWindow, _ name: String) {
                for s in Sprache.allCases {
                    Sprachwahl.shared.anwenden(s)
                    aufnehmen(f, nach: ziel.appendingPathComponent("\(name)-\(endung)-\(s.rawValue).png"), warten: s == .deutsch ? 2.5 : 1.2)
                }
            }
            KIModell.shared.k = KIKonfiguration()
            let haupt = HauptModell()
            let fenster = HauptFenster.fenster(haupt)
            fenster.setContentSize(NSSize(width: 1180, height: 760))
            if argumente.contains("--umschalter") { // nur messen, keine Bilder
                haupt.zeitleiste.springen(zu: Testdaten.zeit("08:22"))
                kiEinrichten(VorschauDienst())
                umschalterMessen(haupt, fenster)
                fenster.close()
                return
            }
            if argumente.contains("--projekte") {
                projekte(haupt, endung, ziel)
                fenster.close()
                continue
            }
            bild(fenster, "suche-leer")
            haupt.suche.zeitraum = .alles
            haupt.suche.text = "SRV-FAB*"
            bild(fenster, "suche")
            haupt.suche.text = "\"Drucker Müller\""
            bild(fenster, "suche-phrase")
            haupt.zeitleiste.springen(zu: Testdaten.zeit("08:22"))
            haupt.ansicht = .zeitleiste
            warten(1.5)
            // Popover lassen sich nicht aufnehmen, darum in eigenen Fenstern
            let z = haupt.zeitleiste
            for (hhmm, notiz) in [("08:06", "Rückruf Müller"), ("08:34", ""), ("08:22", "Speicherplatz erweitern, bevor das Backup läuft")] {
                if let i = z.naechster(Testdaten.zeit(hhmm)) { LesezeichenModell.shared.setzen(z.frames[i], notiz: notiz) }
            }
            for (ansicht, name) in [(AnyView(LesezeichenAnsicht(m: z) {}), "lesezeichen"), (AnyView(UebersichtAnsicht(m: z)), "uebersicht")] {
                for s in Sprache.allCases {
                    Sprachwahl.shared.anwenden(s) // vor dem Aufbau, wie beim echten Öffnen
                    let f = NSWindow(contentViewController: NSHostingController(rootView: ansicht.tint(Farben.beere)))
                    f.isReleasedWhenClosed = false
                    aufnehmen(f, nach: ziel.appendingPathComponent("\(name)-\(endung)-\(s.rawValue).png"), warten: 1)
                    f.close()
                }
            }
            bild(fenster, "zeitleiste")
            print("Zeitleiste: \(haupt.zeitleiste.frames.count) Frames, \(haupt.zeitleiste.abschnitte.count) Abschnitte, Index \(haupt.zeitleiste.index ?? -1), Bild \(haupt.zeitleiste.bild != nil)")
            fenster.setContentSize(NSSize(width: 900, height: 560))
            bild(fenster, "zeitleiste-klein")
            haupt.ansicht = .suche
            bild(fenster, "suche-klein")
            let kiAus = AppDelegate.einstellungenFenster(bereich: .ki, einrichtungOeffnen: {})
            bild(kiAus, "einstellungen-ki-aus")
            kiAus.close()
            UpdateModell.shared.vorschau(true)
            let update = AppDelegate.einstellungenFenster(bereich: .allgemein, einrichtungOeffnen: {})
            bild(update, "einstellungen-update")
            update.close()
            UpdateModell.shared.vorschau(false)
            haupt.ansicht = .suche
            haupt.suche.text = "Kaffeemaschine"
            fragen(haupt, fenster) { bild(fenster, $0) }
            fenster.close()
            let einstellungen = Bereich.allCases.map { (AppDelegate.einstellungenFenster(bereich: $0, einrichtungOeffnen: {}), "einstellungen-\($0.rawValue)") }
            for (f, name) in einstellungen + [(AppDelegate.einrichtungFenster(fertig: {}), "einrichtung")] {
                bild(f, name)
                f.close()
            }
        }

        for (name, z) in [("normal", Symbol.Zustand.normal), ("pausiert", .pausiert), ("warnung", .warnung)] {
            let b = Symbol.menueleiste(z)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 72, height: 72).fill()
            b.draw(in: NSRect(x: 0, y: 0, width: 72, height: 72))
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?.write(to: ziel.appendingPathComponent("symbol-\(name).png"))
        }
        try? Symbol.appSymbol(pixel: 256).representation(using: .png, properties: [:])?.write(to: ziel.appendingPathComponent("appsymbol.png"))
        print("Vorschau geschrieben: \(ziel.path)")
    }

    /// Tagesübersicht nach Projekt: vor dem Klick, Vorschlag, Zuweisen, Gemerktes, Gesendetes, Fehler.
    static func projekte(_ haupt: HauptModell, _ endung: String, _ ziel: URL) {
        let z = haupt.zeitleiste, p = ProjektModell.shared, dienst = VorschauDienst()
        z.springen(zu: Testdaten.zeit("08:22"))
        kiEinrichten(dienst)
        warten(1.5)
        p.nachProjekt = true
        func bild(_ a: some View, _ name: String) {
            let f = NSWindow(contentViewController: NSHostingController(rootView: AnyView(a.frame(width: 400, height: 480).tint(Farben.beere))))
            f.isReleasedWhenClosed = false
            aufnehmen(f, nach: ziel.appendingPathComponent("projekte-\(name)-\(endung).png"), warten: 0.8)
            f.close()
        }
        func laufen() {
            p.zusammenfassen(z)
            let ende = Date().addingTimeInterval(10)
            while p.laeufe.values.contains(where: { $0.zustand == .laeuft }), Date() < ende { warten(0.05) }
        }
        bild(UebersichtAnsicht(m: z), "vorher")
        laufen()
        bild(UebersichtAnsicht(m: z), "vorschlag")
        let tag = Projekttag(abschnitte: Tagesabschnitt.bilden(z.frames), tag: "2026-12-17", regeln: [])
        if let f = tag.offen.first(where: { $0.laengster.appName == "Microsoft Edge" }) {
            bild(ProjekteAnsicht(m: z, seite: .zuweisen(f)), "zuweisen")
            p.setzen(Projektregel(projekt: "Contoso", fuer: f.laengster, titel: "contoso"))
        }
        bild(UebersichtAnsicht(m: z), "zugewiesen")
        bild(ProjekteAnsicht(m: z, seite: .gemerkt), "gemerkt")
        bild(ProjekteAnsicht(m: z, seite: .gesendet), "gesendet")
        dienst.fehler = .limit
        laufen()
        bild(UebersichtAnsicht(m: z), "fehler")
        p.verwerfen()
        p.regeln.forEach(p.entfernen)
    }

    static func kiEinrichten(_ dienst: VorschauDienst) {
        var k = KIKonfiguration()
        if let u = ProcessInfo.processInfo.environment["CHRONOS_KI_TEST"] {
            k.vorlage = .eigene
            k.eigeneAdresse = u
        } else { KIModell.testDienst = dienst }
        k.modell = "test-modell"
        KIModell.shared.k = k
        KIModell.shared.einschalten()
        KIModell.shared.testen()
    }

    /// Fragen gegen den nachgestellten Dienst: leer, unterwegs, Antwort, gesendeter Text, Fehler.
    static func fragen(_ haupt: HauptModell, _ fenster: NSWindow, _ bild: (String) -> Void) {
        let dienst = VorschauDienst()
        kiEinrichten(dienst)
        fenster.setContentSize(NSSize(width: 1180, height: 760))
        bild("suche-ohne-treffer")
        haupt.ansicht = .zeitleiste
        fenster.setContentSize(NSSize(width: 900, height: 560))
        bild("zeitleiste-klein-ki")
        umschalterMessen(haupt, fenster)
        haupt.ansicht = .zeitleiste
        fenster.setContentSize(NSSize(width: 1700, height: 760))
        bild("zeitleiste-breit-ki")
        fenster.setContentSize(NSSize(width: 1180, height: 760))
        haupt.ansicht = .fragen
        bild("fragen-leer")
        func frage(_ t: String) {
            haupt.fragen.text = t
            haupt.fragen.senden()
            let ende = Date().addingTimeInterval(20)
            while haupt.fragen.laeuft, Date() < ende { warten(0.1) }
        }
        dienst.pause = 6
        haupt.fragen.text = "Was war mit dem Drucker von Müller?"
        haupt.fragen.senden()
        warten(1)
        bild("fragen-unterwegs")
        haupt.fragen.stoppen()
        haupt.fragen.neueFrage()
        dienst.pause = 0
        frage("Was war mit dem Drucker von Müller?")
        let e = haupt.fragen.verlauf.last
        print("Fragen: \(e.map { "\($0.zustand)" } ?? "–"), \(e?.belege.count ?? 0) Belege, \(e?.gesendet.count ?? 0) Auszüge, Modelle \(KIModell.shared.modelle.count)")
        bild("fragen")
        fenster.setContentSize(NSSize(width: 900, height: 560))
        bild("fragen-klein")
        fenster.setContentSize(NSSize(width: 1180, height: 760))
        haupt.fragen.zeitraum = .eigen
        gesendetOffen = true
        dienst.grenze = true
        frage("Und auf welchem Server war ich danach?")
        dienst.grenze = false
        bild("fragen-gesendet")
        gesendetOffen = false
        haupt.fragen.neueFrage()
        dienst.fehler = .schluessel
        frage("Was war mit dem Drucker von Müller?")
        bild("fragen-fehler")
        dienst.fehler = nil
        haupt.fragen.neueFrage()
        haupt.ansicht = .suche
    }

    /// Der Umschalter muss in jeder Ansicht am selben Ort stehen und ganz über der linken Spalte.
    /// Misst alle seine Teile, mit einem und zwei Bildschirmen.
    static func umschalterMessen(_ haupt: HauptModell, _ fenster: NSWindow) {
        /// Lage der ersten zwei Einträge mit Inhalt: Auswahl Suche/Zeitleiste und „KI fragen“.
        func lage() -> [NSRect] {
            (fenster.toolbar?.visibleItems ?? []).compactMap(\.view).filter { $0.window != nil && $0.bounds.width > 20 }
                .map { $0.convert($0.bounds, to: nil) }.sorted { $0.minX < $1.minX }.prefix(2).map { $0 }
        }
        /// Breite der linken Spalte, nil ohne Spalte (Zeitleiste).
        func spalte(_ v: NSView?) -> CGFloat? {
            guard let v else { return nil }
            if let s = v as? NSSplitView { return s.arrangedSubviews.first?.frame.width }
            return v.subviews.lazy.compactMap { spalte($0) }.first
        }
        let echte = haupt.zeitleiste.bildschirme
        for (breite, schirme) in [(900.0, 1), (1180, 1), (1700, 1), (900, 2), (1180, 2), (1700, 2)] {
            fenster.setContentSize(NSSize(width: breite, height: 760))
            haupt.zeitleiste.bildschirme = schirme == 1 ? echte : echte + [Bildschirm(displayID: "2", name: "Zweiter Bildschirm", kuerzel: "d2")]
            var spalten: [CGFloat] = []
            let orte = [Ansicht.suche, .zeitleiste, .fragen].map { a in
                haupt.ansicht = a
                warten(0.6)
                let l = lage()
                if a != .zeitleiste {
                    let b = spalte(fenster.contentView) ?? 0
                    spalten.append(b)
                    if b < (l.last?.maxX ?? 0) + 8 { print("FEHLER, Knöpfe ragen in \(a) über die Spalte: \(Int(l.last?.maxX ?? 0)) von \(Int(b))") }
                }
                return l
            }
            let gleich = orte[0].count == 2 && orte.allSatisfy { $0 == orte[0] }
            print("Umschalter \(Int(breite)) px, \(schirme) Bildschirm(e): \(gleich ? "überall gleich, x \(orte[0].map { "\(Int($0.minX))–\(Int($0.maxX))" }.joined(separator: ", "))" : "FEHLER, verschoben: \(orte)"), Spalten \(spalten.map { Int($0) })")
        }
        haupt.zeitleiste.bildschirme = echte
    }

    static func warten(_ s: Double) {
        let ende = Date().addingTimeInterval(s)
        while Date() < ende { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    /// Nimmt das eigene Fenster vom WindowServer auf. Nur so ist Glas im Bild (CALayer.render zeichnet es nicht);
    /// für eigene Fenster braucht es keine Freigabe Bildschirmaufnahme. Das SDK blendet CGWindowListCreateImage
    /// aus, darum dlsym (nur Entwicklung).
    static func aufnehmen(_ f: NSWindow, nach url: URL, warten sekunden: Double) {
        f.orderFrontRegardless()
        warten(sekunden)
        typealias Funktion = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let zeiger = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let bild = unsafeBitCast(zeiger, to: Funktion.self)(.null, 1 << 3, UInt32(f.windowNumber), 1 | 1 << 3)?.takeRetainedValue()
        else { print("Fenster nicht aufnehmbar: \(url.lastPathComponent)"); return }
        try? NSBitmapImageRep(cgImage: bild).representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Schreibt für jedes Segment der Testdatenbank ein Video, dessen Frames den OCR-Text zeigen.
    static func videosErzeugen(_ ablage: Ablage, zeichnen: ((CGContext, String, [TextBox]) -> Void)? = nil) throws {
        let db = try SQLiteDB(pfad: ablage.datenbank.path)
        let segmente = try db.abfrage("SELECT id, path, started_at, width, height FROM segment ORDER BY started_at")
        for s in segmente {
            let id = s.i(0)!, pfad = s.s(1)!, start = s.d(2)!, w = Int(s.i(3)!), h = Int(s.i(4)!)
            let schreiber = try SegmentSchreiber(url: ablage.absolut(pfad), breite: w, hoehe: h, start: start,
                                                 qualitaet: 0.6, keyframeIntervall: 60)
            for f in try db.abfrage("SELECT captured_at, app_name, window_title, boxes FROM frame WHERE segment_id = ? ORDER BY pts", [id]) {
                let boxen = f.b(3).flatMap { try? OCRErgebnis.boxenLesen($0) } ?? []
                let bild = frameBild(breite: w, hoehe: h, app: f.s(1) ?? "", titel: f.s(2) ?? "", boxen: boxen, zeichnen: zeichnen)
                while (try schreiber.anhaengen(bild, zeit: f.d(0)!)) == nil { Thread.sleep(forTimeInterval: 0.01) }
            }
            let sem = DispatchSemaphore(value: 0)
            Task.detached { await schreiber.abschliessen(); sem.signal() }
            while sem.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
    }

    static func frameBild(breite: Int, hoehe: Int, app: String, titel: String, boxen: [TextBox],
                          zeichnen: ((CGContext, String, [TextBox]) -> Void)? = nil) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, breite, hoehe, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] as CFDictionary, &pb)
        let p = pb!
        CVPixelBufferLockBaseAddress(p, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(p), width: breite, height: hoehe, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(p), space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        if let zeichnen {
            zeichnen(ctx, titel, boxen)
            CVPixelBufferUnlockBaseAddress(p, [])
            return p
        }
        let W = CGFloat(breite), H = CGFloat(hoehe)
        ctx.setFillColor(CGColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.setFillColor(CGColor(red: 0.98, green: 0.98, blue: 0.99, alpha: 1)); ctx.fill(CGRect(x: 0, y: H - 28, width: W, height: 28))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 120, y: 60, width: W - 240, height: H - 140))
        ctx.setFillColor(CGColor(red: 0.85, green: 0.87, blue: 0.9, alpha: 1)); ctx.fill(CGRect(x: 120, y: H - 120, width: W - 240, height: 40))
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ g: CGFloat, fett: Bool = false, breite: CGFloat? = nil) {
            let font = CTFontCreateWithName((fett ? "Helvetica-Bold" : "Helvetica") as CFString, g, nil)
            let attr = NSAttributedString(string: s, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.1, alpha: 1),
            ])
            let zeile = CTLineCreateWithAttributedString(attr)
            ctx.saveGState()
            if let breite {
                // Wie bei Vision: Die Box ist so breit wie der Text, also Text auf die Boxbreite ziehen.
                let w = CTLineGetTypographicBounds(zeile, nil, nil, nil)
                ctx.translateBy(x: x, y: y)
                ctx.scaleBy(x: breite / CGFloat(max(1, w)), y: 1)
                ctx.textPosition = .zero
            } else { ctx.textPosition = CGPoint(x: x, y: y) }
            CTLineDraw(zeile, ctx)
            ctx.restoreGState()
        }
        text(app, 20, H - 20, 15, fett: true)
        text(titel, 140, H - 150, 18)
        for b in boxen { text(b.t, b.x * W, b.y * H + 4, b.h * H * 0.8, breite: b.w * W) }
        CVPixelBufferUnlockBaseAddress(p, [])
        return p
    }
}

/// Nachgestellter KI-Dienst: sucht einmal, liest die gefundenen Nummern und antwortet mit Belegen.
final class VorschauDienst: KIDienst, @unchecked Sendable {
    var pause = 0.0
    var fehler: KIFehler?
    /// Sucht, bis die Obergrenze erreicht ist.
    var grenze = false

    func modelle() async throws -> [String] { ["test-klein", "test-modell"] }

    func antworten(_ a: KIAnfrage, text: @escaping @Sendable (String) -> Void) async throws -> KIAntwort {
        if let fehler { throw fehler }
        func auszuege(_ n: [KINachricht]) -> [String] { n.flatMap(\.teile).compactMap { if case let .ergebnis(_, t) = $0 { return t } else { return nil } } }
        let neue = auszuege([a.nachrichten.last!])
        if a.werkzeuge.contains(where: { $0.name == "tagesabschnitte" }) {
            guard let liste = neue.first else { return KIAntwort(teile: [.aufruf(id: "1", name: "tagesabschnitte", eingabe: "{}")], ende: .werkzeuge) }
            func nummern(_ s: String) -> String {
                liste.split(separator: "\n").filter { $0.contains(s) }.compactMap { $0.split(separator: "]").first?.dropFirst(2) }.joined(separator: ",")
            }
            return KIAntwort(teile: [.text(#"{"projekte":[{"name":"Fabrik AG","taetigkeit":"Speicherplatz auf dem Server geprüft","abschnitte":["# + nummern("SRV-FAB") + #"]},{"name":"Müller","taetigkeit":"Ticket zum Drucker im 2. OG bearbeitet","abschnitte":["# + nummern("Drucker") + "]}]}")], ende: .fertig)
        }
        if neue.isEmpty || (grenze && a.werkzeugeErlaubt) {
            return KIAntwort(teile: [
                .aufruf(id: UUID().uuidString, name: "suchen", eingabe: #"{"begriffe":["Drucker","Druck","SRV-FAB-01"]}"#),
                .aufruf(id: UUID().uuidString, name: "tagesuebersicht", eingabe: #"{"von":"2026-12-17","bis":"2026-12-17"}"#),
            ], ende: .werkzeuge)
        }
        if pause > 0 { try await Task.sleep(nanoseconds: UInt64(pause * 1e9)) }
        // An der Obergrenze enthält die letzte Nachricht keine Nummern mehr, darum alle
        let alle = auszuege(a.nachrichten).joined() as NSString
        let ids = try NSRegularExpression(pattern: "\\[F([0-9]+)\\]").matches(in: alle as String, range: NSRange(location: 0, length: alle.length))
            .map { alle.substring(with: $0.range(at: 1)) }
        guard !ids.isEmpty else { return KIAntwort(teile: [.text("Nichts gefunden.")], ende: .fertig) }
        let t = """
            Am **17. Dezember** ging es um das Ticket zum Drucker von Müller [F\(ids[0])]. Danach warst du auf dem Server [F\(ids[min(1, ids.count - 1)])]:

            - Du hast mit `df -h` den Speicherplatz geprüft [F\(ids[min(1, ids.count - 1)]), F\(ids.last!)]
            - Später ging es im Mailprogramm weiter [F\(ids.last!)]

            Ob das Problem gelöst ist, geht aus dem Text **nicht** hervor. Siehe [Seite](https://example.com).
            """
        text(t)
        return KIAntwort(teile: [.text(t)], ende: .fertig)
    }
}

extension Testdaten {
    static func zeit(_ hhmm: String) -> Double {
        var kal = Calendar(identifier: .gregorian)
        kal.timeZone = TimeZone(identifier: "Europe/Zurich")!
        let p = hhmm.split(separator: ":").map { Int($0)! }
        return kal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: p[0], minute: p[1]))!.timeIntervalSince1970
    }
}
