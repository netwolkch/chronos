// Symbol.swift – Logo „Zeitring“: Menüleisten-Symbol in drei Zuständen und das App-Symbol
// Kontext: Benutzerkontext. Der Tag als Ring aus Abschnitten (wie die Zeitleiste), der Abschnitt in Beere
// mit dem Punkt ist „jetzt“. Alles wird gezeichnet, es gibt keine Bilddateien.
//
// Zustände: normal = Ring mit Punkt · pausiert = Ring blass mit Pause-Balken · Warnung = mit Ausrufezeichen.
// Das Menüleisten-Symbol ist ein Vorlagenbild (template): macOS färbt es passend zur Menüleiste.

import AppKit
import ChronosKern

enum Symbol {
    enum Zustand { case normal, pausiert, warnung }

    /// Zeichnet Bögen auf einen Kreis. Winkel in Grad ab 12 Uhr im Uhrzeigersinn, Ursprung unten links.
    private static func bogen(_ ctx: CGContext, mitte: CGPoint, radius: CGFloat, breite: CGFloat,
                              _ abschnitte: [(CGFloat, CGFloat)], farbe: CGColor) {
        ctx.setStrokeColor(farbe)
        ctx.setLineWidth(breite)
        ctx.setLineCap(.butt)
        for (von, bis) in abschnitte {
            ctx.addArc(center: mitte, radius: radius, startAngle: (90 - von) * .pi / 180,
                       endAngle: (90 - bis) * .pi / 180, clockwise: true)
            ctx.strokePath()
        }
    }

    private static func punkt(_ mitte: CGPoint, radius: CGFloat, winkel: CGFloat) -> CGPoint {
        CGPoint(x: mitte.x + radius * sin(winkel * .pi / 180), y: mitte.y + radius * cos(winkel * .pi / 180))
    }

    private static func kreis(_ ctx: CGContext, _ m: CGPoint, _ r: CGFloat) {
        ctx.fillEllipse(in: CGRect(x: m.x - r, y: m.y - r, width: 2 * r, height: 2 * r))
    }

    // MARK: Menüleiste

    private static var cache: [Zustand: NSImage] = [:]

    /// Symbol für die Menüleiste (18 pt).
    static func menueleiste(_ z: Zustand) -> NSImage {
        if let i = cache[z] { return beschriftet(i, z) }
        let bild = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.translateBy(x: rect.minX, y: rect.minY)
            ctx.scaleBy(x: rect.width / 18, y: rect.height / 18)
            let m = CGPoint(x: 9, y: 9)
            let ring: [(CGFloat, CGFloat)] = [(22, 84), (106, 152), (174, 246), (268, 322)]
            let schwarz = CGColor(gray: 0, alpha: 1)
            bogen(ctx, mitte: m, radius: 6.4, breite: 2.2, ring, farbe: z == .normal ? schwarz : CGColor(gray: 0, alpha: 0.45))
            ctx.setFillColor(schwarz)
            func balken(_ x: CGFloat, _ y: CGFloat, _ b: CGFloat, _ h: CGFloat) {
                ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: b, height: h), cornerWidth: b / 2, cornerHeight: b / 2, transform: nil))
                ctx.fillPath()
            }
            switch z {
            case .normal:
                kreis(ctx, punkt(m, radius: 6.4, winkel: 352), 2.1)
            case .pausiert:
                balken(6.4, 5.9, 1.9, 6.2)
                balken(9.7, 5.9, 1.9, 6.2)
            case .warnung:
                balken(8, 7.9, 2, 5)
                kreis(ctx, CGPoint(x: 9, y: 5.7), 1.15)
            }
            return true
        }
        bild.isTemplate = true
        cache[z] = bild
        return beschriftet(bild, z)
    }

    /// Bei jedem Abruf, weil die Sprache wechseln kann.
    private static func beschriftet(_ bild: NSImage, _ z: Zustand) -> NSImage {
        bild.accessibilityDescription = switch z {
        case .normal: "Chronos"
        case .pausiert: L("Chronos, pausiert", "Chronos, paused")
        case .warnung: L("Chronos, Warnung", "Chronos, warning")
        }
        return bild
    }

    // MARK: App-Symbol

    /// App-Symbol: Zeitring auf Navy, abgerundetes Quadrat (macOS-Raster: 824 von 1024).
    static func appSymbol(pixel: Int) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixel, pixelsHigh: pixel, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        func rgb(_ h: UInt32) -> CGColor {
            CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let g = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = g
        let ctx = g.cgContext
        // Koordinaten: das Feld ist 100 × 100
        let feld = CGFloat(pixel) * 824 / 1024
        ctx.translateBy(x: (CGFloat(pixel) - feld) / 2, y: (CGFloat(pixel) - feld) / 2)
        ctx.scaleBy(x: feld / 100, y: feld / 100)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100), cornerWidth: 22.5, cornerHeight: 22.5, transform: nil))
        ctx.clip()
        let verlauf = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(0x1D3A63), rgb(0x02203F)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(verlauf, start: CGPoint(x: 0, y: 100), end: CGPoint(x: 100, y: 0), options: [])

        let m = CGPoint(x: 50, y: 50)
        let radius: CGFloat = 28, breite: CGFloat = 9.5
        let ring: [(CGFloat, CGFloat)] = [(8, 57), (65, 91), (99, 170), (178, 212), (220, 266)]
        bogen(ctx, mitte: m, radius: radius, breite: breite, ring, farbe: rgb(0xA7BCCC))
        bogen(ctx, mitte: m, radius: radius, breite: breite, [(274, 352)], farbe: rgb(0xD0709D))
        ctx.setFillColor(rgb(0xFFFFFF))
        kreis(ctx, punkt(m, radius: radius, winkel: 352), 7.5)
        return rep
    }

    /// App-Symbol für Ansichten (Einrichtung, leere Suche).
    static let appBild: NSImage = {
        let i = NSImage(size: NSSize(width: 128, height: 128))
        i.addRepresentation(appSymbol(pixel: 256))
        return i
    }()

    /// Schreibt ein .iconset (für iconutil im Bauskript). Kleinste Stufe ist 64 Pixel: Bei 16 und 32 Pixeln
    /// erkennt macOS die Form nicht und legt einen grauen Rahmen darum; ohne sie verkleinert es eine grössere Stufe.
    static func iconsetSchreiben(_ ordner: URL) throws {
        try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        for basis in [32, 128, 256, 512] {
            for faktor in [1, 2] where basis * faktor >= 64 {
                let name = faktor == 1 ? "icon_\(basis)x\(basis).png" : "icon_\(basis)x\(basis)@2x.png"
                try appSymbol(pixel: basis * faktor).representation(using: .png, properties: [:])!
                    .write(to: ordner.appendingPathComponent(name))
            }
        }
    }
}
