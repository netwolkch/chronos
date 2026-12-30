// FrameDekoder.swift – holt einzelne Frames als Bild aus den HEVC-Segmenten (für Vorschau und Zeitleiste)
// Kontext: Benutzerkontext, Prozess Chronos.app (UI). Liest nur Videodateien.
//
// - Ein AVAssetImageGenerator pro Segment, die letzten paar bleiben offen (Blättern bleibt im Segment).
// - Bilder im NSCache (begrenzt), damit Pfeiltasten und Vorabladen der Nachbarn flüssig sind.
// - Offene Segmente (die Aufnahme schreibt noch) werden nicht zwischengespeichert: Die Datei wächst.

import AVFoundation
import CoreGraphics
import Foundation

public final class FrameDekoder: @unchecked Sendable {
    public let ablage: Ablage
    /// Längste Kante der Bilder in Pixeln (Miniaturen); 0 = volle Grösse.
    private let maxKante: CGFloat
    private let bilder = NSCache<NSNumber, CGImage>()
    private let lock = NSLock()
    private var generatoren: [(pfad: String, groesse: Int64, gen: AVAssetImageGenerator)] = []

    public init(ablage: Ablage, maxBilder: Int = 40, maxKante: CGFloat = 0) {
        self.ablage = ablage
        self.maxKante = maxKante
        bilder.countLimit = maxBilder
    }

    private func generator(_ pfad: String) -> AVAssetImageGenerator {
        let url = ablage.absolut(pfad)
        let groesse = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        lock.lock(); defer { lock.unlock() }
        if let i = generatoren.firstIndex(where: { $0.pfad == pfad }) {
            let g = generatoren.remove(at: i)
            if g.groesse == groesse { generatoren.append(g); return g.gen }
        }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        gen.appliesPreferredTrackTransform = false
        if maxKante > 0 { gen.maximumSize = CGSize(width: maxKante, height: maxKante) }
        generatoren.append((pfad, groesse, gen))
        if generatoren.count > 6 { generatoren.removeFirst() }
        return gen
    }

    public func zwischengespeichert(_ f: FrameInfo) -> CGImage? { bilder.object(forKey: NSNumber(value: f.id)) }

    /// Bild des Frames. Wirft, wenn die Videodatei fehlt oder der Frame nicht lesbar ist.
    public func bild(_ f: FrameInfo) async throws -> CGImage {
        if let b = zwischengespeichert(f) { return b }
        let gen = generator(f.segmentPfad)
        let b = try await gen.image(at: CMTime(seconds: f.pts, preferredTimescale: 600)).image
        bilder.setObject(b, forKey: NSNumber(value: f.id))
        return b
    }

    /// Index des neuesten Frames, dessen Bild schon lesbar ist. Prüft höchstens `hoechstens` Frames vom Ende her;
    /// ist keiner davon lesbar oder der letzte längst fertig, gilt der letzte.
    public func letzterLesbarer(_ frames: [FrameInfo], hoechstens: Int = 20,
                                jetzt: Double = Date().timeIntervalSince1970) async -> Int? {
        guard let letzter = frames.last else { return nil }
        guard letzter.wirdNochGeschrieben(jetzt: jetzt) else { return frames.count - 1 }
        for i in frames.indices.suffix(hoechstens).reversed() where (try? await bild(frames[i])) != nil { return i }
        return frames.count - 1
    }

    /// Lädt Bilder im Hintergrund vor (Nachbarn in Liste oder Zeitleiste).
    public func vorladen(_ frames: [FrameInfo]) {
        let offen = frames.filter { zwischengespeichert($0) == nil }
        guard !offen.isEmpty else { return }
        Task.detached(priority: .utility) { [self] in
            for f in offen { _ = try? await bild(f) }
        }
    }

    public func leeren() {
        bilder.removeAllObjects()
        lock.lock(); generatoren.removeAll(); lock.unlock()
    }
}
