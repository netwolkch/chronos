// Hilfen.swift – gemeinsame Hilfen für die Tests
// Kontext: Benutzerkontext, nur Temp-Ordner.

import CoreGraphics
import CoreText
import CoreVideo
import Foundation
@testable import ChronosKern

func tempOrdner() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("chronos-test-\(UUID().uuidString)", isDirectory: true)
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

/// Graues Bild mit optionalem Rechteck und Text (für dHash und OCR).
func testbild(breite: Int = 1600, hoehe: Int = 1000, rechteck: CGRect? = nil, text: String? = nil, schrift: CGFloat = 48) -> CGImage {
    let ctx = CGContext(data: nil, width: breite, height: hoehe, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: breite, height: hoehe))
    // Verlauf, damit dHash Struktur hat
    for i in 0..<20 {
        ctx.setFillColor(CGColor(gray: CGFloat(i) / 25, alpha: 1))
        ctx.fill(CGRect(x: i * breite / 20, y: 0, width: breite / 40, height: hoehe / 3))
    }
    if let r = rechteck {
        ctx.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.8, alpha: 1))
        ctx.fill(r)
    }
    if let text {
        let font = CTFontCreateWithName("Helvetica" as CFString, schrift, nil)
        let attr = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ])
        ctx.textPosition = CGPoint(x: 80, y: CGFloat(hoehe) * 0.6)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
    }
    return ctx.makeImage()!
}

func pixelBuffer(_ bild: CGImage) -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, bild.width, bild.height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] as CFDictionary, &pb)
    let p = pb!
    CVPixelBufferLockBaseAddress(p, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(p), width: bild.width, height: bild.height, bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(p), space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.draw(bild, in: CGRect(x: 0, y: 0, width: bild.width, height: bild.height))
    CVPixelBufferUnlockBaseAddress(p, [])
    return p
}

func zuerich() -> Calendar {
    var k = Calendar(identifier: .gregorian)
    k.timeZone = TimeZone(identifier: "Europe/Zurich")!
    return k
}

func zeitpunkt(_ j: Int, _ m: Int, _ t: Int, _ h: Int, _ min: Int, _ s: Int = 0) -> Double {
    zuerich().date(from: DateComponents(year: j, month: m, day: t, hour: h, minute: min, second: s))!.timeIntervalSince1970
}
