// Aufnahme.swift – Takt: Screenshot pro Bildschirm → Dedupe → HEVC-Segment + Index → OCR-Warteschlange
// Kontext: Benutzerkontext, Prozess `chronos aufnahme` (Vordergrund oder LaunchAgent).
// Braucht nur die Freigabe "Bildschirmaufnahme" (keine Bedienungshilfen).
//
// Kein dauerhafter SCStream: Pro Takt holt SCScreenshotManager ein Einzelbild je Bildschirm.
// So zeigt macOS kein dauerhaftes Aufnahme-Symbol in der Menüleiste.

import AppKit
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import VideoToolbox

final class BildschirmZustand {
    let displayID: CGDirectDisplayID
    let uuid: String
    let kuerzel: String
    var name: String
    var pruefer: AenderungsPruefer
    var segmentID: Int64?
    var schreiber: SegmentSchreiber?
    var quelle: (Int, Int)?

    init(displayID: CGDirectDisplayID, uuid: String, kuerzel: String, name: String, pruefer: AenderungsPruefer) {
        self.displayID = displayID; self.uuid = uuid; self.kuerzel = kuerzel; self.name = name; self.pruefer = pruefer
    }
}

public final class Aufnahme: @unchecked Sendable {
    public let ablage: Ablage
    public private(set) var konfig: Konfiguration
    var konfigStand: Date?
    var retentionLaeuft = false
    private let retentionLock = NSLock()
    let index: Index
    let ocr: OCRWarteschlange
    let kontextLeser = KontextLeser()
    let planer: SegmentPlaner
    var bildschirme: [String: BildschirmZustand] = [:]   // nach UUID
    let gestartet = Date()

    private let stoppLock = NSLock()
    private var _gestoppt = false
    var gestoppt: Bool { stoppLock.lock(); defer { stoppLock.unlock() }; return _gestoppt }

    // Zustand und Messung
    var lage: Zustand.Lage = .laeuft
    var meldung: String?
    var letzterScreenshot: Double?
    var letzterFrame: Double?
    var akku = false
    var fehlerInFolge = 0
    var takte = 0
    // Messfenster
    var mStart = Date()
    var mCPU = Prozessmessung.eigeneCPUSekunden()
    var mScreenshots = 0, mGespeichert = 0, mHeartbeat = 0, mAktiv = false
    var mAufnahmeSek: Double = 0
    var mOCR = OCRWarteschlange.Zaehler()

    public init(ablage: Ablage, konfig: Konfiguration) throws {
        self.ablage = ablage
        self.konfig = konfig
        try ablage.anlegen()
        index = try Index(pfad: ablage.datenbank.path)
        let n = try index.offeneSegmenteAbschliessen()
        if n > 0 { Log.konsole("\(n) offene Segmente vom letzten Lauf abgeschlossen") }
        ocr = OCRWarteschlange(index: index, ablage: ablage,
                               erkennung: Texterkennung(sprachen: konfig.ocrSprachen, genau: konfig.ocrStufe != "schnell"),
                               maxImSpeicher: konfig.ocrWarteschlangeMax)
        planer = SegmentPlaner(dauerMinuten: konfig.segmentMinuten)
        konfigStand = Self.aenderungsdatum(ablage.einstellungen)
    }

    static func aenderungsdatum(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// Lädt einstellungen.json neu, wenn sie sich geändert hat (z. B. „App ausschliessen“ im Menü).
    /// Sofort wirksam: Ausnahmen, Intervall, Retention, Videoqualität und -breite (ab nächstem Segment).
    /// Erst nach Neustart: Änderungsschwelle, Heartbeat, Segmentlänge, OCR-Einstellungen.
    func konfigPruefen() {
        let stand = Self.aenderungsdatum(ablage.einstellungen)
        guard stand != konfigStand else { return }
        konfigStand = stand
        do {
            let neu = try Konfiguration.laden(ablage.einstellungen)
            if neu != konfig {
                konfig = neu
                Log.aufnahme.notice("Einstellungen neu geladen")
                Log.konsole("Einstellungen neu geladen (\(neu.excludedBundleIDs.count) ausgeschlossene Apps)")
            }
        } catch {
            Log.aufnahme.error("einstellungen.json ungültig, behalte alte Werte: \(String(describing: error), privacy: .public)")
            Log.konsole("einstellungen.json ungültig, behalte alte Werte: \(error)")
        }
    }

    // MARK: Aufträge und Retention

    /// Holt Aufträge von CLI und UI ab (Löschen, Aufräumen jetzt).
    func auftraegeAbarbeiten() async {
        for a in Auftraege.offene(ablage) {
            switch a.art {
            case .loeschen:
                guard let von = a.von, let bis = a.bis, von <= bis else {
                    Auftraege.erledigt(ablage, AuftragErgebnis(id: a.id, ok: false, meldung: "Bereich fehlt oder ist ungültig"))
                    continue
                }
                if !a.trocken {
                    // Offene Segmente im Bereich zuerst schliessen, damit sie ganz gelöscht werden können.
                    for b in bildschirme.values {
                        if let s = b.schreiber, s.start <= bis { await segmentSchliessen(b); b.pruefer.zuruecksetzen() }
                    }
                }
                do {
                    let r = try Loeschung(ablage: ablage, index: index).ausfuehren(von: von, bis: bis, trocken: a.trocken)
                    Auftraege.erledigt(ablage, AuftragErgebnis(id: a.id, ok: true, bericht: r))
                    Log.konsole("Auftrag Löschen\(a.trocken ? " (trocken)" : ""): \(r.segmente) Segmente, \(r.frames) Frames")
                } catch {
                    Auftraege.erledigt(ablage, AuftragErgebnis(id: a.id, ok: false, meldung: "\(error)"))
                }
            case .aufraeumen:
                do {
                    let r = try retentionAusfuehren(trocken: a.trocken)
                    Auftraege.erledigt(ablage, AuftragErgebnis(id: a.id, ok: true, bericht: r))
                } catch {
                    Auftraege.erledigt(ablage, AuftragErgebnis(id: a.id, ok: false, meldung: "\(error)"))
                }
            }
        }
    }

    func retentionAusfuehren(trocken: Bool) throws -> RetentionBericht {
        let r = try Retention(ablage: ablage, index: index)
            .ausfuehren(tage: konfig.retentionTage, deckelBytes: Int64(konfig.speicherDeckelGB * 1e9), trocken: trocken)
        if !trocken {
            RetentionPlan.merken(ablage)
            Log.konsole("Retention: \(r.segmente) Segmente, \(r.frames) Frames, \(formatBytes(r.bytesVideo)) gelöscht\(r.wegenDeckel ? " (Speicherdeckel)" : "")")
        }
        return r
    }

    /// Tägliche Retention im Hintergrund (niedrige Priorität), höchstens ein Lauf gleichzeitig.
    func retentionWennFaellig() {
        guard RetentionPlan.faellig(letzter: RetentionPlan.letzterLauf(ablage), jetzt: Date()) else { return }
        retentionLock.lock()
        if retentionLaeuft { retentionLock.unlock(); return }
        retentionLaeuft = true
        retentionLock.unlock()
        DispatchQueue.global(qos: .background).async { [self] in
            defer { retentionLock.lock(); retentionLaeuft = false; retentionLock.unlock() }
            do { _ = try retentionAusfuehren(trocken: false) } catch {
                Log.index.error("Retention fehlgeschlagen: \(String(describing: error), privacy: .public)")
                Log.konsole("Retention fehlgeschlagen: \(error)")
                RetentionPlan.merken(ablage)   // nicht jede Minute neu versuchen
            }
        }
    }

    public func anhalten() {
        stoppLock.lock(); _gestoppt = true; stoppLock.unlock()
    }

    // MARK: Hauptschleife

    public func laufen() async {
        Log.aufnahme.info("Aufnahme gestartet")
        Log.konsole("Aufnahme läuft. Daten: \(ablage.ordner.path). Beenden mit Ctrl-C.")
        zustandSchreiben()
        while !gestoppt {
            let t0 = Date()
            await takt()
            takte += 1
            if takte % 5 == 0 {
                zustandSchreiben()
                konfigPruefen()
                await auftraegeAbarbeiten()
            }
            if takte % 30 == 1 { retentionWennFaellig() }
            if takte % 10 == 0 { ocr.nachholen() }
            if Date().timeIntervalSince(mStart) >= 60 { messpunkt() }
            let intervall = akku ? konfig.intervallAkkuSekunden : konfig.intervallSekunden
            while !gestoppt && Date().timeIntervalSince(t0) < intervall {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        Log.konsole("Beende: Segmente abschliessen, OCR-Warteschlange leeren …")
        for b in bildschirme.values { await segmentSchliessen(b) }
        ocr.leeren(timeout: 20)
        messpunkt()
        index.checkpoint()
        lage = .beendet
        zustandSchreiben()
        Log.aufnahme.info("Aufnahme beendet")
        Log.konsole("Beendet. OCR-Rückstand: \((try? index.ocrRueckstand()) ?? 0) Frames (werden beim nächsten Start nachgeholt).")
    }

    func lageSetzen(_ neu: Zustand.Lage, _ text: String? = nil) {
        if neu != lage || text != meldung {
            let t = text.map { ": \($0)" } ?? ""
            Log.aufnahme.notice("Zustand \(neu.rawValue, privacy: .public)\(t, privacy: .public)")
            Log.konsole("Zustand: \(neu.rawValue)\(t)")
            lage = neu
            meldung = text
            zustandSchreiben()
        }
    }

    func alleZuruecksetzen() {
        for b in bildschirme.values { b.pruefer.zuruecksetzen() }
    }

    func takt() async {
        let jetzt = Date().timeIntervalSince1970
        akku = Systemzustand.aufAkku()

        // Abgelaufene Segmente schliessen, auch wenn kein neuer Frame kommt.
        for b in bildschirme.values {
            if let s = b.schreiber, planer.istAbgelaufen(segmentStart: s.start, jetzt: jetzt) { await segmentSchliessen(b) }
        }

        if let bis = Systemzustand.pauseBis(ablage) {
            lageSetzen(.pausiert, bis == .distantFuture ? "unbegrenzt" : "bis \(DateFormatter.localizedString(from: bis, dateStyle: .none, timeStyle: .short))")
            alleZuruecksetzen(); return
        }
        if Systemzustand.gesperrt() { lageSetzen(.gesperrt); alleZuruecksetzen(); return }
        if !Systemzustand.bildschirmErlaubt() {
            lageSetzen(.keineBerechtigung, "Bildschirmaufnahme nicht freigegeben")
            return
        }
        let fenster = kontextLeser.fensterliste()
        if kontextLeser.bildschirmschonerAktiv() { lageSetzen(.bildschirmschoner); alleZuruecksetzen(); return }

        // Fenster, die schon vor dem Schnappschuss sichtbar waren. Neue geschützte Fenster erkennt die Nachprüfung
        // nach dem Screenshot. (Fenster, die ScreenCaptureKit nicht auflistet, sind hier enthalten und gelten nicht als neu.)
        let vorher = Set(kontextLeser.sichtbareFenster().map(\.id))
        let inhalt: SCShareableContent
        do {
            inhalt = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            fehler("Inhalt nicht lesbar: \(error.localizedDescription)")
            return
        }
        mAktiv = true
        let ausschluss = inhalt.windows.filter {
            konfig.istAusgeschlossen(bundleID: $0.owningApplication?.bundleIdentifier) || konfig.istPrivat(titel: $0.title)
        }
        var ok = 0
        var ausgelassen: String?
        for display in inhalt.displays {
            if CGDisplayIsAsleep(display.displayID) != 0 { continue }
            let b = zustand(fuer: display)
            let k = kontextLeser.kontext(fuer: CGDisplayBounds(display.displayID), fenster: fenster)
            if konfig.istAusgeschlossen(bundleID: k.bundleID) || konfig.istPrivat(titel: k.fensterTitel) {
                // Den Titel eines privaten Fensters nie ins Log schreiben, der Name der App genügt
                ausgelassen = k.appName ?? k.bundleID ?? "?"
                continue   // ausgeschlossene App oder privates Fenster im Vordergrund: Bildschirm auslassen
            }
            do {
                try await aufnehmen(display: display, bildschirm: b, kontext: k, ausschluss: ausschluss, vorher: vorher, zeit: jetzt)
                ok += 1
            } catch {
                Log.aufnahme.error("Screenshot \(b.kuerzel, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
        if ok > 0 || inhalt.displays.isEmpty {
            fehlerInFolge = 0
            lageSetzen(.laeuft)
        } else if let ausgelassen {
            fehlerInFolge = 0
            lageSetzen(.ausgelassen, ausgelassen)
        } else {
            fehler("Keine Screenshots möglich")
        }
    }

    func fehler(_ text: String) {
        fehlerInFolge += 1
        if fehlerInFolge >= 5 {
            // Typisch nach macOS-Update: Freigabe muss neu erteilt werden.
            lageSetzen(.keineFrames, text)
        }
    }

    func zustand(fuer d: SCDisplay) -> BildschirmZustand {
        let uuid: String = {
            guard let u = CGDisplayCreateUUIDFromDisplayID(d.displayID)?.takeRetainedValue() else { return "display-\(d.displayID)" }
            return CFUUIDCreateString(nil, u) as String
        }()
        if let b = bildschirme[uuid] { return b }
        let vergeben = Set(bildschirme.values.map(\.kuerzel))
        var n = CGDisplayIsMain(d.displayID) != 0 ? 1 : 2
        while vergeben.contains("d\(n)") { n += 1 }
        let name = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == d.displayID
        }?.localizedName ?? "Bildschirm \(n)"
        let b = BildschirmZustand(displayID: d.displayID, uuid: uuid, kuerzel: "d\(n)", name: name,
                                  pruefer: AenderungsPruefer(schwelle: konfig.changeThreshold, heartbeat: konfig.heartbeatSekunden))
        bildschirme[uuid] = b
        Log.konsole("Bildschirm \(b.kuerzel): \(name)")
        return b
    }

    func aufnehmen(display: SCDisplay, bildschirm b: BildschirmZustand, kontext k: FrameKontext,
                   ausschluss: [SCWindow], vorher: Set<UInt32>, zeit: Double) async throws {
        let t0 = Date()
        let filter = SCContentFilter(display: display, excludingWindows: ausschluss)
        let skala = Double(filter.pointPixelScale)
        let pw = Int((Double(display.width) * skala).rounded())
        let ph = Int((Double(display.height) * skala).rounded())
        let cfg = SCStreamConfiguration()
        cfg.width = pw
        cfg.height = ph
        cfg.showsCursor = false
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.captureResolution = .best
        let sb = try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: cfg)
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { throw SpeicherFehler.writer("Screenshot ohne Bild") }
        // Nachprüfen: Der Ausschluss stammt aus einem Schnappschuss vor dem Screenshot. Ist seither ein geschütztes
        // Fenster aufgegangen oder hat das vorderste Fenster gewechselt, kann Geschütztes im Bild sein oder der
        // Frame einer falschen App zugeordnet werden (dann greift auch die Sperre der KI nicht). Verwerfen wie unter
        // Windows (Ausnahmen.Stabil), der nächste Takt nimmt neu auf.
        let bekannt = vorher.union(ausschluss.map { UInt32($0.windowID) })
        let danach = kontextLeser.kontext(fuer: CGDisplayBounds(display.displayID), fenster: kontextLeser.fensterliste())
        if konfig.unbekanntGeschuetzt(kontextLeser.sichtbareFenster(), ausgeschlossen: bekannt)
            || danach.bundleID != k.bundleID || konfig.istPrivat(titel: danach.fensterTitel) {
            Log.aufnahme.info("Screenshot \(b.kuerzel, privacy: .public) verworfen: Fenster haben sich während der Aufnahme geändert")
            return
        }
        letzterScreenshot = zeit
        mScreenshots += 1
        defer { mAufnahmeSek += Date().timeIntervalSince(t0) }

        var bild: CGImage?
        VTCreateCGImageFromCVPixelBuffer(pb, options: nil, imageOut: &bild)
        guard let bild, let hash = DHash(bild: bild) else { return }
        let entscheid = b.pruefer.pruefe(hash: hash, kontext: k.schluessel, zeit: zeit)
        guard case let .speichern(grund) = entscheid else { return }

        let quelle = (CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb))
        if planer.brauchtNeues(segmentStart: b.schreiber?.start, segmentGroesse: b.quelle, zeit: zeit, groesse: quelle) {
            await segmentSchliessen(b)
            try segmentOeffnen(b, quelle: quelle, zeit: zeit)
        }
        guard let s = b.schreiber, let segID = b.segmentID else { return }
        guard let pts = try s.anhaengen(pb, zeit: zeit) else {
            Log.speicher.notice("Encoder nicht bereit, Frame verworfen")
            return
        }
        let frameID = try index.frameEinfuegen(NeuerFrame(segmentID: segID, pts: pts, capturedAt: zeit, bundleID: k.bundleID,
                                                         appName: k.appName, fensterTitel: k.fensterTitel, url: k.url))
        letzterFrame = zeit
        mGespeichert += 1
        if grund == .heartbeat { mHeartbeat += 1 }
        ocr.einreihen(frameID: frameID, displayID: b.uuid, zeit: zeit, bild: pb, appName: k.appName, fensterTitel: k.fensterTitel)
    }

    func segmentOeffnen(_ b: BildschirmZustand, quelle: (Int, Int), zeit: Double) throws {
        let ziel = SegmentPlaner.zielGroesse(quelle: quelle, zielBreite: konfig.zielBreite)
        var variante = 0
        var pfad = planer.pfad(start: zeit, bildschirm: b.kuerzel)
        while try FileManager.default.fileExists(atPath: ablage.absolut(pfad).path) || index.pfadVergeben(pfad) {
            variante += 1
            pfad = planer.pfad(start: zeit, bildschirm: b.kuerzel, variante: variante)
        }
        let s = try SegmentSchreiber(url: ablage.absolut(pfad), breite: ziel.0, hoehe: ziel.1, start: zeit,
                                     qualitaet: konfig.hevcQualitaet, keyframeIntervall: konfig.keyframeIntervall)
        b.segmentID = try index.segmentAnlegen(pfad: pfad, start: zeit, breite: ziel.0, hoehe: ziel.1,
                                               displayID: b.uuid, displayName: b.name)
        b.schreiber = s
        b.quelle = quelle
        Log.speicher.info("Neues Segment \(pfad, privacy: .public) \(ziel.0)×\(ziel.1)")
    }

    func segmentSchliessen(_ b: BildschirmZustand) async {
        guard let s = b.schreiber, let id = b.segmentID else { return }
        b.schreiber = nil
        b.segmentID = nil
        b.quelle = nil
        await s.abschliessen()
        if s.frames == 0 {
            _ = try? index.db.abfrage("DELETE FROM segment WHERE id = ? AND NOT EXISTS (SELECT 1 FROM frame WHERE segment_id = ?)", [id, id])
        } else {
            try? index.segmentAbschliessen(id: id, ende: s.start + s.letztePTS)
        }
    }

    // MARK: Zustand und Messung

    func zustandSchreiben() {
        Zustand(pid: getpid(), gestartet: gestartet.timeIntervalSince1970, aktualisiert: Date().timeIntervalSince1970,
                lage: lage, meldung: meldung,
                berechtigungBildschirm: Systemzustand.bildschirmErlaubt(),
                letzterScreenshot: letzterScreenshot, letzterFrame: letzterFrame,
                pauseBis: Systemzustand.pauseBis(ablage).map { $0 == .distantFuture ? -1 : $0.timeIntervalSince1970 },
                aufAkku: akku, intervall: akku ? konfig.intervallAkkuSekunden : konfig.intervallSekunden,
                bildschirme: bildschirme.values.map { "\($0.kuerzel): \($0.name)" }.sorted(),
                ausfuehrbar: CommandLine.arguments.first ?? "").schreiben(ablage.zustand)
    }

    func messpunkt() {
        let jetzt = Date()
        let dauer = jetzt.timeIntervalSince(mStart)
        guard dauer > 1 else { return }
        let cpu = Prozessmessung.eigeneCPUSekunden()
        let o = ocr.zaehler
        let p = Messpunkt(t: jetzt.timeIntervalSince1970, dauer: dauer, cpu: (cpu - mCPU) / dauer * 100,
                          ramMB: Double(Prozessmessung.eigenerFootprint()) / 1_048_576,
                          screenshots: mScreenshots, gespeichert: mGespeichert, heartbeat: mHeartbeat,
                          ocrFertig: o.fertig - mOCR.fertig, ocrNachgeholt: o.nachgeholt - mOCR.nachgeholt,
                          ocrUebersprungen: o.uebersprungen - mOCR.uebersprungen,
                          ocrSekunden: o.sekundenTotal - mOCR.sekundenTotal,
                          ocrRueckstand: (try? index.ocrRueckstand()) ?? -1, aktiv: mAktiv, akku: akku,
                          aufnahmeMs: mScreenshots > 0 ? mAufnahmeSek / Double(mScreenshots) * 1000 : 0)
        p.anhaengen(ablage.messprotokoll)
        Log.konsole(String(format: "Minute: %d Screenshots, %d gespeichert, CPU %.1f %%, RAM %.0f MB, OCR %d (+%d nachgeholt), Rückstand %lld",
                           p.screenshots, p.gespeichert, p.cpu, p.ramMB, p.ocrFertig, p.ocrNachgeholt, p.ocrRueckstand))
        mStart = jetzt; mCPU = cpu; mScreenshots = 0; mGespeichert = 0; mHeartbeat = 0; mAktiv = false
        mAufnahmeSek = 0; mOCR = o
    }
}
