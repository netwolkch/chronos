// Texterkennung.swift – OCR mit Apple Vision, Format der Bounding Boxes
// Kontext: Benutzerkontext, lokal. Es verlässt nichts den Mac.
//
// Format von frame.boxes (gleich wie Flashback, siehe docs/boxes.md):
//   JSON-Array, ein Objekt pro erkannter Zeile:
//   {"x":0.0276,"y":0.9814,"w":0.0218,"h":0.0116,"t":"Finder","c":1}
//   x, y, w, h  normalisiert 0…1 relativ zum Bild, Ursprung UNTEN LINKS (Vision-Konvention)
//   t           erkannter Text
//   c           Konfidenz 0…1 (auf 2 Stellen gerundet)
//   Koordinaten auf 4 Stellen gerundet (bei 3600 px Breite < 0,4 px Fehler).

import CoreGraphics
import CoreVideo
import CryptoKit
import Foundation
import Vision

public struct TextBox: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public var t: String
    public var c: Double

    public init(x: Double, y: Double, w: Double, h: Double, t: String, c: Double) {
        func r(_ v: Double, _ n: Double) -> Double { (v * n).rounded() / n }
        self.x = r(x, 10_000); self.y = r(y, 10_000); self.w = r(w, 10_000); self.h = r(h, 10_000)
        self.t = t; self.c = r(c, 100)
    }
}

public struct OCRErgebnis: Sendable {
    public var boxen: [TextBox]

    public init(boxen: [TextBox]) { self.boxen = boxen }

    /// Volltext: Zeilen in Lesereihenfolge (oben nach unten, links nach rechts), mit Zeilenumbruch.
    public var text: String {
        boxen.sorted { a, b in
            abs(a.y - b.y) > min(a.h, b.h) / 2 ? a.y > b.y : a.x < b.x
        }.map(\.t).joined(separator: "\n")
    }

    /// SHA-256 des Volltexts, die ersten 16 Hex-Zeichen. Stabil über Läufe und Rechner.
    public var textHash: String { Self.hash(text) }

    public static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public func boxesJSON() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(boxen)
    }

    public static func boxenLesen(_ d: Data) throws -> [TextBox] { try JSONDecoder().decode([TextBox].self, from: d) }
}

public struct Texterkennung: Sendable {
    public var sprachen: [String]
    public var genau: Bool

    public init(sprachen: [String], genau: Bool) {
        self.sprachen = sprachen
        self.genau = genau
    }

    private func anfrage() -> VNRecognizeTextRequest {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = genau ? .accurate : .fast
        r.recognitionLanguages = sprachen
        r.usesLanguageCorrection = true
        return r
    }

    private func auswerten(_ r: VNRecognizeTextRequest) -> OCRErgebnis {
        let boxen: [TextBox] = (r.results ?? []).compactMap { obs in
            guard let k = obs.topCandidates(1).first else { return nil }
            let s = k.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { return nil }
            let b = obs.boundingBox
            return TextBox(x: b.minX, y: b.minY, w: b.width, h: b.height, t: s, c: Double(k.confidence))
        }
        return OCRErgebnis(boxen: boxen)
    }

    public func erkenne(_ pb: CVPixelBuffer) throws -> OCRErgebnis {
        let r = anfrage()
        try VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([r])
        return auswerten(r)
    }

    public func erkenne(_ bild: CGImage) throws -> OCRErgebnis {
        let r = anfrage()
        try VNImageRequestHandler(cgImage: bild, options: [:]).perform([r])
        return auswerten(r)
    }
}
