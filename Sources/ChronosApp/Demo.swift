// Demo.swift – Bilder für die Startseite (README) mit erfundenen Inhalten
// Kontext: Benutzerkontext, nur Entwicklung. Aufruf:
//   TZ=Europe/Zurich CHRONOS_DIR=$(mktemp -d) Chronos --demo docs/bilder
// Ein ausgedachter Vormittag (Planung einer Velotour), keine echten Aufnahmen.

import AppKit
import ChronosKern
import CoreText

@MainActor
enum Demo {
    /// Erste Zeile = Überschrift, danach Text. `n` ist die Nummer des Frames im Abschnitt.
    static let abschnitte: [Testdaten.Abschnitt] = [
        .init(von: "08:00", bis: "08:35", bundle: "com.apple.mail", app: "Mail", titel: "Re: Velotour im Mai") { _ in
            "Re: Velotour im Mai\nHallo zusammen\nDie Velotour steht: Wir fahren am 14. Mai in Basel los.\nDrei Etappen, jeden Tag rund 60 Kilometer.\nDas Hotel in Rheinfelden ist reserviert, die Bestätigung hängt an.\nWer nimmt das Reparaturset mit?\nLiebe Grüsse, Mira" },
        .init(von: "08:35", bis: "09:20", bundle: "com.apple.Safari", app: "Safari", titel: "Veloroute am Rhein – Etappen und Karten") { n in
            "Veloroute am Rhein\nEtappen und Karten\nEtappe \(1 + n / 30): \(["Basel – Rheinfelden", "Rheinfelden – Laufenburg", "Laufenburg – Koblenz"][min(2, n / 30)])\nLänge: \(58 + n / 30 * 3) km, Aufstieg: \(210 + n / 30 * 45) m\nBelag: Asphalt und Naturstrasse, gut signalisiert\nVerpflegung: Cafés in jedem grösseren Ort\nTipp: Am Wochenende früh starten, der Uferweg ist beliebt." },
        .init(von: "09:20", bis: "09:45", bundle: "com.apple.Notes", app: "Notizen", titel: "Packliste Velotour") { _ in
            "Packliste Velotour\nHelm, Handschuhe, Regenjacke\nReparaturset und Pumpe\nLadegerät und Powerbank\nSonnencreme\nBadesachen für Rheinfelden\nReservation Hotel ausdrucken" },
        .init(von: "10:05", bis: "10:50", bundle: "com.apple.Terminal", app: "Terminal", titel: "fotos-sichern – zsh") { n in
            "fotos-sichern – zsh\n$ rsync -a ~/Bilder/ /Volumes/Archiv/Bilder/\nKopiere Ordner \(n + 1) von 90\n2026/09 Wanderung Engadin\n2026/10 Herbstmarkt\nNoch rund \(max(1, 45 - n / 2)) Minuten" },
        .init(von: "10:50", bis: "11:15", bundle: "com.apple.Preview", app: "Vorschau", titel: "Reservation Hotel Rheinfelden.pdf") { _ in
            "Reservation Hotel Rheinfelden\nAnreise: 14. Mai, Abreise: 15. Mai\n3 Doppelzimmer mit Frühstück\nVeloraum abschliessbar, Werkzeug vorhanden\nBestätigung für die Gruppe Velotour\nAnnullation kostenlos bis 7. Mai" },
        .init(von: "11:15", bis: "12:00", bundle: "com.apple.iCal", app: "Kalender", titel: "Kalender – Mai") { _ in
            "Mai\n14. Mai: Velotour, Etappe 1 (Basel – Rheinfelden)\n15. Mai: Velotour, Etappe 2 (Rheinfelden – Laufenburg)\n16. Mai: Velotour, Etappe 3 (Laufenburg – Koblenz)\n21. Mai: Fotos sortieren" },
    ]

    static let breite = 1920.0, hoehe = 1200.0

    static func schrift(_ i: Int) -> CTFont { CTFontCreateWithName((i == 0 ? "HelveticaNeue-Bold" : "HelveticaNeue") as CFString, i == 0 ? 44 : 30, nil) }

    static func zeile(_ s: String, _ f: CTFont, _ farbe: CGColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): f,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): farbe,
        ]))
    }

    /// Boxen genau so breit wie der gezeichnete Text, damit die Markierung der Treffer passt.
    static func boxen(_ text: String) -> [TextBox] {
        text.split(separator: "\n").enumerated().map { i, t in
            let w = CTLineGetTypographicBounds(zeile(String(t), schrift(i), CGColor(gray: 0, alpha: 1)), nil, nil, nil)
            let h = i == 0 ? 52.0 : 38.0
            let unten = i == 0 ? 880.0 : 800 - Double(i - 1) * 68
            return TextBox(x: 260 / breite, y: unten / hoehe, w: w / breite, h: h / hoehe, t: String(t), c: 1)
        }
    }

    static func zeichnen(_ ctx: CGContext, titel: String, boxen: [TextBox]) {
        let raum = CGColorSpaceCreateDeviceRGB()
        let verlauf = CGGradient(colorsSpace: raum, colors: [CGColor(red: 0.42, green: 0.58, blue: 0.72, alpha: 1),
                                                             CGColor(red: 0.80, green: 0.86, blue: 0.88, alpha: 1)] as CFArray, locations: nil)!
        ctx.drawLinearGradient(verlauf, start: .zero, end: CGPoint(x: breite, y: hoehe), options: [])
        let fenster = CGRect(x: 160, y: 130, width: breite - 320, height: hoehe - 230)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 44, color: CGColor(gray: 0, alpha: 0.35))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.addPath(CGPath(roundedRect: fenster, cornerWidth: 20, cornerHeight: 20, transform: nil)); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: fenster, cornerWidth: 20, cornerHeight: 20, transform: nil)); ctx.clip()
        ctx.setFillColor(CGColor(gray: 0.95, alpha: 1))
        ctx.fill(CGRect(x: fenster.minX, y: fenster.maxY - 64, width: fenster.width, height: 64))
        ctx.restoreGState()
        for (i, f) in [(1.0, 0.37, 0.34), (1.0, 0.74, 0.18), (0.16, 0.78, 0.25)].enumerated() {
            ctx.setFillColor(CGColor(red: f.0, green: f.1, blue: f.2, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: fenster.minX + 26 + Double(i) * 34, y: fenster.maxY - 42, width: 20, height: 20))
        }
        let kopf = zeile(titel, CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 24, nil), CGColor(gray: 0.35, alpha: 1))
        ctx.textPosition = CGPoint(x: fenster.midX - CTLineGetTypographicBounds(kopf, nil, nil, nil) / 2, y: fenster.maxY - 40)
        CTLineDraw(kopf, ctx)
        for (i, b) in boxen.enumerated() {
            ctx.textPosition = CGPoint(x: b.x * breite, y: b.y * hoehe + (i == 0 ? 12 : 9))
            CTLineDraw(zeile(b.t, schrift(i), CGColor(gray: i == 0 ? 0.1 : 0.25, alpha: 1)), ctx)
        }
    }

    static func rendern(nach ziel: URL) {
        let ablage = Daten.shared.ablage
        guard ProcessInfo.processInfo.environment["CHRONOS_DIR"] != nil else {
            print("CHRONOS_DIR setzen (Testordner), damit keine echten Daten berührt werden."); return
        }
        do {
            try FileManager.default.createDirectory(at: ziel, withIntermediateDirectories: true)
            try Testdaten.erzeugen(ordner: ablage.ordner, abschnitte: abschnitte, schritt: 30, boxen: boxen)
            try Vorschau.videosErzeugen(ablage, zeichnen: zeichnen)
        } catch { print("Demo: \(error)"); return }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        Sprachwahl.shared.anwenden(.deutsch)
        Vorschau.hover = Testdaten.zeit("10:58")
        for (endung, stil) in [("hell", NSAppearance.Name.aqua), ("dunkel", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: stil)
            let haupt = HauptModell()
            let fenster = HauptFenster.fenster(haupt)
            fenster.setContentSize(NSSize(width: 1180, height: 760))
            haupt.suche.zeitraum = .alles
            haupt.suche.text = "velotour"
            Vorschau.aufnehmen(fenster, nach: ziel.appendingPathComponent("suche-\(endung).png"), warten: 3)
            haupt.zeitleiste.springen(zu: Testdaten.zeit("09:05"))
            haupt.ansicht = .zeitleiste
            Vorschau.aufnehmen(fenster, nach: ziel.appendingPathComponent("zeitleiste-\(endung).png"), warten: 3)
            fenster.close()
        }
        try? Symbol.appSymbol(pixel: 256).representation(using: .png, properties: [:])?.write(to: ziel.appendingPathComponent("symbol.png"))
        print("Demo geschrieben: \(ziel.path)")
    }
}
