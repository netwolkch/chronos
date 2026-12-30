// DHash.swift – Perceptual Hash (Differenz-Hash) mit 1024 Bit
// Kontext: Benutzerkontext, im Aufnahme-Pfad. Kostet pro Frame wenige Millisekunden.
//
// Das Bild wird auf 33×32 Graustufen verkleinert. Pro Zeile wird jedes Pixel mit dem rechten
// Nachbarn verglichen: heller = 1. Das ergibt 32×32 = 1024 Bit. Der Abstand zweier Hashes ist der
// Anteil unterschiedlicher Bits (0…1) und damit direkt mit `changeThreshold` vergleichbar.

import CoreGraphics
import Foundation

public struct DHash: Equatable, Sendable, CustomStringConvertible {
    public static let breite = 33
    public static let hoehe = 32
    public static let bitAnzahl = (breite - 1) * hoehe   // 1024

    public let woerter: [UInt64]                           // 16 × 64 Bit

    /// Aus Graustufen der Grösse 33×32 (zeilenweise).
    public init(graustufen p: [UInt8]) {
        precondition(p.count == DHash.breite * DHash.hoehe, "dHash braucht 33×32 Pixel")
        var w = [UInt64](repeating: 0, count: DHash.bitAnzahl / 64)
        var bit = 0
        for y in 0..<DHash.hoehe {
            let zeile = y * DHash.breite
            for x in 0..<(DHash.breite - 1) {
                if p[zeile + x] > p[zeile + x + 1] { w[bit >> 6] |= (1 << UInt64(bit & 63)) }
                bit += 1
            }
        }
        woerter = w
    }

    /// Aus einem beliebig grossen Bild. Verkleinert mit CoreGraphics (Mittelung über die Fläche).
    public init?(bild: CGImage) {
        var px = [UInt8](repeating: 0, count: DHash.breite * DHash.hoehe)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: DHash.breite, height: DHash.hoehe,
                                      bitsPerComponent: 8, bytesPerRow: DHash.breite,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(bild, in: CGRect(x: 0, y: 0, width: DHash.breite, height: DHash.hoehe))
            return true
        }
        guard ok else { return nil }
        self.init(graustufen: px)
    }

    /// Anteil unterschiedlicher Bits, 0 = gleich, 1 = alles anders.
    public func abstand(_ o: DHash) -> Double {
        var n = 0
        for i in 0..<woerter.count { n += (woerter[i] ^ o.woerter[i]).nonzeroBitCount }
        return Double(n) / Double(DHash.bitAnzahl)
    }

    public var description: String { woerter.map { String(format: "%016llx", $0) }.joined() }
}
