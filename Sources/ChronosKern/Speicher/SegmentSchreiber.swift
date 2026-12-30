// SegmentSchreiber.swift – schreibt Frames als HEVC in eine MOV-Datei (ein Segment)
// Kontext: Benutzerkontext, im Prozess `chronos aufnahme`.
//
// - Encoder: AVAssetWriter mit HEVC. Auf Apple Silicon läuft das über den Hardware-Encoder (VideoToolbox).
// - Variable Framerate: pts = Aufnahmezeit − Segmentbeginn in Sekunden.
// - Fragmentiertes MOV (alle 10 s): Stürzt der Prozess ab, bleibt die Datei bis auf die letzten
//   Sekunden lesbar. Beim Abschliessen schreibt AVFoundation eine normale MOV-Datei.
// - Verkleinern auf die Zielbreite mit VTPixelTransferSession (GPU), nicht auf der CPU.

import AVFoundation
import CoreVideo
import Foundation
import VideoToolbox

public enum SpeicherFehler: Error, CustomStringConvertible {
    case writer(String)
    public var description: String { switch self { case let .writer(m): return "Encoder: \(m)" } }
}

public final class SegmentSchreiber: @unchecked Sendable {
    public let url: URL
    public let breite: Int
    public let hoehe: Int
    public let start: Double
    public private(set) var frames = 0
    public private(set) var letztePTS: Double = -1

    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var transfer: VTPixelTransferSession?

    public init(url: URL, breite: Int, hoehe: Int, start: Double, qualitaet: Double, keyframeIntervall: Int) throws {
        self.url = url; self.breite = breite; self.hoehe = hoehe; self.start = start
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieFragmentInterval = CMTime(seconds: 10, preferredTimescale: 600)
        let einstellungen: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: breite,
            AVVideoHeightKey: hoehe,
            AVVideoCompressionPropertiesKey: [
                AVVideoQualityKey: qualitaet,
                AVVideoMaxKeyFrameIntervalKey: keyframeIntervall,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoExpectedSourceFrameRateKey: 1,
            ] as [String: Any],
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: einstellungen)
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: breite,
            kCVPixelBufferHeightKey as String: hoehe,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        guard writer.canAdd(input) else { throw SpeicherFehler.writer("Video-Input nicht möglich") }
        writer.add(input)
        guard writer.startWriting() else {
            throw SpeicherFehler.writer(writer.error?.localizedDescription ?? "startWriting fehlgeschlagen")
        }
        writer.startSession(atSourceTime: .zero)
        var s: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &s)
        if let s {
            VTSessionSetProperty(s, key: kVTPixelTransferPropertyKey_DownsamplingMode, value: kVTDownsamplingMode_Average)
        }
        transfer = s
    }

    /// Hängt einen Frame an. Liefert den pts in Sekunden oder nil, wenn der Encoder gerade nicht bereit ist.
    public func anhaengen(_ quelle: CVPixelBuffer, zeit: Double) throws -> Double? {
        guard writer.status == .writing else {
            throw SpeicherFehler.writer(writer.error?.localizedDescription ?? "Status \(writer.status.rawValue)")
        }
        guard input.isReadyForMoreMediaData else { return nil }
        // pts streng steigend halten (Uhr kann springen).
        let pts = max(zeit - start, letztePTS + 0.001)
        let ziel: CVPixelBuffer
        if CVPixelBufferGetWidth(quelle) == breite && CVPixelBufferGetHeight(quelle) == hoehe {
            ziel = quelle
        } else {
            guard let pool = adaptor.pixelBufferPool else { throw SpeicherFehler.writer("kein Pixelbuffer-Pool") }
            var out: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
            guard let out, let transfer else { throw SpeicherFehler.writer("Pixelbuffer nicht verfügbar") }
            let rc = VTPixelTransferSessionTransferImage(transfer, from: quelle, to: out)
            guard rc == noErr else { throw SpeicherFehler.writer("Skalieren fehlgeschlagen (\(rc))") }
            ziel = out
        }
        guard adaptor.append(ziel, withPresentationTime: CMTime(seconds: pts, preferredTimescale: 600)) else {
            throw SpeicherFehler.writer(writer.error?.localizedDescription ?? "append fehlgeschlagen")
        }
        frames += 1
        letztePTS = pts
        return pts
    }

    /// Schliesst die Datei ab. Ohne Frames wird die Datei gelöscht.
    public func abschliessen() async {
        if let t = transfer { VTPixelTransferSessionInvalidate(t); transfer = nil }
        guard writer.status == .writing else { return }
        if frames == 0 {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            return
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: letztePTS + 0.5, preferredTimescale: 600))
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            writer.finishWriting { k.resume() }
        }
        if writer.status != .completed {
            Log.speicher.error("Segment \(self.url.lastPathComponent) nicht sauber abgeschlossen: \(self.writer.error?.localizedDescription ?? "?")")
        }
    }
}
