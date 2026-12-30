// OCRWarteschlange.swift – OCR asynchron mit niedriger Priorität, ausserhalb des Aufnahme-Pfads
// Kontext: Benutzerkontext, im Prozess `chronos aufnahme`.
//
// - Live: Der Original-Frame (volle Auflösung, vor dem Encoding) wird eingereiht. Es warten höchstens
//   `maxImSpeicher` Frames im RAM (ein Retina-Frame braucht 30+ MB). Ist die Schlange voll, bleibt der
//   Frame auf ocr_state = 0.
// - Nachholen: Im Leerlauf werden offene Frames aus abgeschlossenen Segmenten aus dem Video dekodiert
//   und erkannt (schlechtere Qualität als live, aber nichts geht verloren; auch nach Absturz).
// - Dedupe: Ist der Text (text_hash) und der Fenstertitel gleich wie beim Vorgänger auf demselben
//   Bildschirm, gibt es keine neue FTS-Zeile. Der Frame bekommt trotzdem text_hash und boxes.

import AVFoundation
import CoreVideo
import Foundation

public final class OCRWarteschlange: @unchecked Sendable {
    private let index: Index
    private let ablage: Ablage
    private let erkennung: Texterkennung
    private let maxImSpeicher: Int
    private let queue = DispatchQueue(label: "ch.netwolk.chronos.ocr", qos: .utility)
    private let lock = NSLock()
    private var wartend = 0
    private var inArbeit: Set<Int64> = []
    private var nachholenLaeuft = false

    // Zähler für die Messung.
    private var _fertig = 0, _fehler = 0, _nachgeholt = 0, _uebersprungen = 0, _indexiert = 0
    private var _sekunden: Double = 0

    public struct Zaehler: Sendable {
        public var fertig = 0, fehler = 0, nachgeholt = 0, uebersprungen = 0, indexiert = 0, wartend = 0
        public var sekundenTotal: Double = 0
    }

    public init(index: Index, ablage: Ablage, erkennung: Texterkennung, maxImSpeicher: Int) {
        self.index = index
        self.ablage = ablage
        self.erkennung = erkennung
        self.maxImSpeicher = max(1, maxImSpeicher)
    }

    public var zaehler: Zaehler {
        lock.lock(); defer { lock.unlock() }
        return Zaehler(fertig: _fertig, fehler: _fehler, nachgeholt: _nachgeholt, uebersprungen: _uebersprungen,
                       indexiert: _indexiert, wartend: wartend, sekundenTotal: _sekunden)
    }

    /// Reiht einen Live-Frame ein. false = Schlange voll, Frame wird später nachgeholt.
    @discardableResult
    public func einreihen(frameID: Int64, displayID: String?, zeit: Double, bild: CVPixelBuffer,
                          appName: String?, fensterTitel: String?) -> Bool {
        lock.lock()
        guard wartend < maxImSpeicher else { _uebersprungen += 1; lock.unlock(); return false }
        wartend += 1
        inArbeit.insert(frameID)
        lock.unlock()
        queue.async { [self] in
            defer { lock.lock(); wartend -= 1; inArbeit.remove(frameID); lock.unlock() }
            let t0 = Date()
            do {
                let e = try erkennung.erkenne(bild)
                try speichern(frameID: frameID, displayID: displayID, zeit: zeit, ergebnis: e, appName: appName, titel: fensterTitel)
                lock.lock(); _fertig += 1; _sekunden += Date().timeIntervalSince(t0); lock.unlock()
            } catch {
                Log.ocr.error("OCR Frame \(frameID): \(String(describing: error))")
                try? index.ocrFehler(frameID: frameID)
                lock.lock(); _fehler += 1; lock.unlock()
            }
        }
        return true
    }

    private func speichern(frameID: Int64, displayID: String?, zeit: Double, ergebnis e: OCRErgebnis,
                           appName: String?, titel: String?) throws {
        let text = e.text
        let hash = e.textHash
        let vorher = try index.vorgaengerText(displayID: displayID, vor: zeit)
        let gleich = vorher?.hash == hash && vorher?.titel == titel
        let indexieren = !gleich && (!text.isEmpty || titel != nil)
        try index.ocrSpeichern(frameID: frameID, text: text, textHash: hash, boxes: try e.boxesJSON(),
                               indexieren: indexieren, appName: appName, fensterTitel: titel)
        if indexieren { lock.lock(); _indexiert += 1; lock.unlock() }
    }

    /// Holt im Leerlauf bis zu `anzahl` offene Frames aus abgeschlossenen Segmenten nach.
    public func nachholen(anzahl: Int = 5) {
        lock.lock()
        if nachholenLaeuft || wartend > 0 { lock.unlock(); return }
        nachholenLaeuft = true
        let ausser = inArbeit
        lock.unlock()
        queue.async { [self] in
            defer { lock.lock(); nachholenLaeuft = false; lock.unlock() }
            guard let offen = try? index.offeneFrames(limit: anzahl, ausser: ausser), !offen.isEmpty else { return }
            for f in offen {
                let t0 = Date()
                do {
                    let bild = try Self.frameAusVideo(ablage.absolut(f.segmentPfad), pts: f.pts)
                    let e = try erkennung.erkenne(bild)
                    try speichern(frameID: f.frameID, displayID: f.displayID, zeit: f.capturedAt, ergebnis: e,
                                  appName: f.appName, titel: f.fensterTitel)
                    lock.lock(); _nachgeholt += 1; _sekunden += Date().timeIntervalSince(t0); lock.unlock()
                } catch {
                    Log.ocr.error("Nachholen Frame \(f.frameID): \(String(describing: error))")
                    try? index.ocrFehler(frameID: f.frameID)
                    lock.lock(); _fehler += 1; lock.unlock()
                }
            }
        }
    }

    /// Dekodiert genau den Frame bei `pts` aus einem Segment.
    public static func frameAusVideo(_ url: URL, pts: Double) throws -> CGImage {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        gen.appliesPreferredTrackTransform = false
        var fehler: Error?
        var bild: CGImage?
        let sem = DispatchSemaphore(value: 0)
        gen.generateCGImageAsynchronously(for: CMTime(seconds: pts, preferredTimescale: 600)) { b, _, e in
            bild = b; fehler = e; sem.signal()
        }
        sem.wait()
        if let bild { return bild }
        throw fehler ?? SpeicherFehler.writer("Frame bei \(pts) s nicht lesbar")
    }

    /// Wartet, bis die Live-Schlange leer ist (höchstens `timeout` Sekunden).
    public func leeren(timeout: Double) {
        let ende = Date().addingTimeInterval(timeout)
        while Date() < ende {
            lock.lock(); let w = wartend; let n = nachholenLaeuft; lock.unlock()
            if w == 0 && !n { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }
}
