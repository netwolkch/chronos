// Bericht.swift – Auswertung für `chronos status` und `chronos messung`
// Kontext: Benutzerkontext, liest nur (Datenbank lesend, Zustand und Messprotokoll als Datei).

import Foundation

public struct Statusbericht: Codable, Sendable {
    public var datenordner: String
    public var laeuft: Bool
    public var lage: String
    public var meldung: String?
    public var warnung: String?
    public var pid: Int32?
    public var ramMB: Double?
    public var berechtigungBildschirm: Bool?
    public var letzterFrameVorSek: Double?
    public var bildschirme: [String]
    public var frames: Int64
    public var framesHeute: Int64
    public var segmente: Int64
    public var ocrOffen: Int64
    public var ocrFehler: Int64
    public var ftsZeilen: Int64
    public var bytesVideo: Int64
    public var bytesIndex: Int64
    public var erster: Double?
    public var letzter: Double?
}

public struct Tageswert: Codable, Sendable {
    public var tag: String
    public var frames: Int64
    public var bytesVideo: Int64
    public var aktiveStunden: Double
}

public struct Messbericht: Codable, Sendable {
    public var zeitraumTage: Int
    public var messpunkte: Int
    public var aktiveMinuten: Int
    public var cpuMittel: Double
    public var cpuP95: Double
    public var cpuMax: Double
    public var ramMittelMB: Double
    public var ramMaxMB: Double
    public var screenshotsProMinute: Double
    public var gespeichertAnteil: Double
    public var heartbeatAnteil: Double
    public var framesProStunde: Double
    public var ocrMsProFrame: Double
    public var ocrUebersprungen: Int
    public var aufnahmeMsProScreenshot: Double
    public var kbProFrame: Double
    public var bytesIndexProFrame: Double
    public var tage: [Tageswert]
    public var videoProAktivTag: Double
    public var indexProAktivTag: Double
    public var hochrechnungJahrGB: Double   // 220 Arbeitstage
    public var hochrechnungMonatGB: Double
}

public enum Berichte {
    static func tagFormat() -> DateFormatter {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }

    public static func status(ablage: Ablage) throws -> Statusbericht {
        let z = Zustand.lesen(ablage.zustand)
        let laeuft = z.map { $0.lage != .beendet && Prozessmessung.laeuft(pid: $0.pid) } ?? false
        var b = Statusbericht(datenordner: ablage.ordner.path, laeuft: laeuft,
                              lage: laeuft ? (z?.lage.rawValue ?? "?") : "gestoppt", meldung: z?.meldung,
                              pid: laeuft ? z?.pid : nil, ramMB: nil,
                              berechtigungBildschirm: z?.berechtigungBildschirm,
                              letzterFrameVorSek: z?.letzterFrame.map { Date().timeIntervalSince1970 - $0 },
                              bildschirme: z?.bildschirme ?? [], frames: 0, framesHeute: 0, segmente: 0, ocrOffen: 0,
                              ocrFehler: 0, ftsZeilen: 0, bytesVideo: belegterPlatz(ablage.videoOrdner),
                              bytesIndex: belegterPlatz(ablage.datenbank)
                                  + belegterPlatz(URL(fileURLWithPath: ablage.datenbank.path + "-wal"))
                                  + belegterPlatz(URL(fileURLWithPath: ablage.datenbank.path + "-shm")))
        if laeuft, let p = z?.pid { b.ramMB = Prozessmessung.footprint(pid: p).map { Double($0) / 1_048_576 } }
        if laeuft, let z {
            let alter = Date().timeIntervalSince1970 - z.aktualisiert
            if alter > 60 { b.warnung = "Aufnahme meldet sich seit \(Int(alter)) s nicht mehr (hängt sie?)" }
            else if z.lage == .keineBerechtigung || z.lage == .keineFrames {
                b.warnung = "Keine Frames: Freigabe Bildschirmaufnahme prüfen (Chronos › Einstellungen › Einrichtung öffnen)"
            } else if z.lage == .laeuft, let s = z.letzterScreenshot, Date().timeIntervalSince1970 - s > 30 {
                b.warnung = "Seit \(Int(Date().timeIntervalSince1970 - s)) s kein Screenshot"
            }
        }
        if FileManager.default.fileExists(atPath: ablage.datenbank.path) {
            let db = try Schema.lesend(ablage.datenbank.path)
            let heute = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
            b.frames = try db.zahl("SELECT count(*) FROM frame")
            b.framesHeute = try db.zahl("SELECT count(*) FROM frame WHERE captured_at >= ?", [heute])
            b.segmente = try db.zahl("SELECT count(*) FROM segment")
            b.ocrOffen = try db.zahl("SELECT count(*) FROM frame WHERE ocr_state = 0")
            b.ocrFehler = try db.zahl("SELECT count(*) FROM frame WHERE ocr_state = 2")
            b.ftsZeilen = try db.zahl("SELECT count(*) FROM frame_text")
            let r = try db.abfrage("SELECT min(captured_at), max(captured_at) FROM frame").first
            b.erster = r?.d(0); b.letzter = r?.d(1)
        }
        return b
    }

    public static func messung(ablage: Ablage, tage: Int) throws -> Messbericht {
        let seit = Date().addingTimeInterval(-Double(tage) * 86_400).timeIntervalSince1970
        let punkte = Messpunkt.lesen(ablage.messprotokoll, seit: seit)
        let aktiv = punkte.filter(\.aktiv)
        let cpus = aktiv.map(\.cpu).sorted()
        func mittel(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.reduce(0, +) / Double(a.count) }
        let screenshots = aktiv.reduce(0) { $0 + $1.screenshots }
        let gespeichert = aktiv.reduce(0) { $0 + $1.gespeichert }
        let heartbeat = aktiv.reduce(0) { $0 + $1.heartbeat }
        let ocrN = punkte.reduce(0) { $0 + $1.ocrFertig + $1.ocrNachgeholt }
        let ocrS = punkte.reduce(0.0) { $0 + $1.ocrSekunden }

        // Pro Tag aus Datenbank und Videoordner
        var tageswerte: [Tageswert] = []
        var frames: Int64 = 0
        if FileManager.default.fileExists(atPath: ablage.datenbank.path) {
            let db = try Schema.lesend(ablage.datenbank.path)
            let zeilen = try db.abfrage("""
                SELECT date(captured_at, 'unixepoch', 'localtime') AS tag, count(*),
                       count(DISTINCT strftime('%H', captured_at, 'unixepoch', 'localtime') || '-' || (CAST(strftime('%M', captured_at, 'unixepoch', 'localtime') AS INTEGER) / 10))
                FROM frame WHERE captured_at >= ? GROUP BY tag ORDER BY tag
                """, [seit])
            for z in zeilen {
                let tag = z.s(0) ?? "?"
                let n = z.i(1) ?? 0
                frames += n
                tageswerte.append(Tageswert(tag: tag, frames: n,
                                            bytesVideo: belegterPlatz(ablage.videoOrdner.appendingPathComponent(tag)),
                                            aktiveStunden: Double(z.i(2) ?? 0) / 6))
            }
        }
        let video = tageswerte.reduce(Int64(0)) { $0 + $1.bytesVideo }
        let idx = belegterPlatz(ablage.datenbank) + belegterPlatz(URL(fileURLWithPath: ablage.datenbank.path + "-wal"))
        let alleFrames = (try? Schema.lesend(ablage.datenbank.path).zahl("SELECT count(*) FROM frame")) ?? frames
        let aktiveTage = max(1, tageswerte.filter { $0.aktiveStunden >= 1 }.count)
        let stunden = tageswerte.reduce(0.0) { $0 + $1.aktiveStunden }
        let videoTag = Double(video) / Double(aktiveTage)
        let idxProFrame = alleFrames > 0 ? Double(idx) / Double(alleFrames) : 0
        let idxTag = idxProFrame * Double(frames) / Double(aktiveTage)
        return Messbericht(
            zeitraumTage: tage, messpunkte: punkte.count, aktiveMinuten: aktiv.count,
            cpuMittel: mittel(cpus), cpuP95: cpus.isEmpty ? 0 : cpus[min(cpus.count - 1, Int(Double(cpus.count) * 0.95))],
            cpuMax: cpus.last ?? 0,
            ramMittelMB: mittel(punkte.map(\.ramMB)), ramMaxMB: punkte.map(\.ramMB).max() ?? 0,
            screenshotsProMinute: aktiv.isEmpty ? 0 : Double(screenshots) / Double(aktiv.count),
            gespeichertAnteil: screenshots > 0 ? Double(gespeichert) / Double(screenshots) : 0,
            heartbeatAnteil: gespeichert > 0 ? Double(heartbeat) / Double(gespeichert) : 0,
            framesProStunde: stunden > 0 ? Double(frames) / stunden : 0,
            ocrMsProFrame: ocrN > 0 ? ocrS / Double(ocrN) * 1000 : 0,
            ocrUebersprungen: punkte.reduce(0) { $0 + $1.ocrUebersprungen },
            aufnahmeMsProScreenshot: mittel(aktiv.filter { $0.screenshots > 0 }.map(\.aufnahmeMs)),
            kbProFrame: frames > 0 ? Double(video) / Double(frames) / 1000 : 0,
            bytesIndexProFrame: idxProFrame,
            tage: tageswerte, videoProAktivTag: videoTag, indexProAktivTag: idxTag,
            hochrechnungJahrGB: (videoTag + idxTag) * 220 / 1e9,
            hochrechnungMonatGB: (videoTag + idxTag) * 220 / 12 / 1e9)
    }
}
