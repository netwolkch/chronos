// Lagebild.swift – was die Menüleiste über die Aufnahme anzeigt (reine Logik, testbar)
// Kontext: Benutzerkontext. Grundlage sind zustand.json (alle ~10 s von der Aufnahme geschrieben)
// und ob ein Aufnahme-Prozess lebt.

import Foundation

public struct Lagebild: Equatable, Sendable {
    public enum Art: String, Equatable, Sendable {
        case laeuft, pausiert, ruht, warnung, gestoppt
    }
    /// Gründe für eine Warnung (je Vorfall höchstens eine Mitteilung).
    public enum Warnung: String, Equatable, Sendable {
        case keineBerechtigung, keineFrames, haengt, keinScreenshot, gestoppt
    }

    public var art: Art
    public var text: String
    public var warnung: Warnung?
    public var letzterFrameVor: Double?
    public var pauseBis: Date?

    public init(art: Art, text: String, warnung: Warnung? = nil, letzterFrameVor: Double? = nil, pauseBis: Date? = nil) {
        self.art = art; self.text = text; self.warnung = warnung; self.letzterFrameVor = letzterFrameVor; self.pauseBis = pauseBis
    }

    static func uhrzeit(_ d: Date, jetzt: Date, kalender: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Sprache.aktuell.locale
        f.calendar = kalender
        f.timeZone = kalender.timeZone
        f.dateFormat = kalender.isDate(d, inSameDayAs: jetzt) ? "HH:mm" : "EEE HH:mm"
        return f.string(from: d)
    }

    public static func dauerText(_ s: Double) -> String {
        if s < 60 { return "\(max(0, Int(s))) s" }
        if s < 3600 { return "\(Int(s / 60)) min" }
        if s < 86_400 { return "\(Int(s / 3600)) h" }
        let tage = Int(s / 86_400)
        return tage == 1 ? L("1 Tag", "1 day") : L("\(tage) Tagen", "\(tage) days")
    }

    /// `prozessLebt`: hält ein Prozess die Sperre bzw. lebt die PID aus zustand.json.
    /// `erwartet`: soll die Aufnahme laufen (Anmeldeobjekt registriert)? Sonst ist „gestoppt“ keine Warnung.
    public static func bestimmen(zustand z: Zustand?, prozessLebt: Bool, erwartet: Bool,
                                 jetzt: Date = Date(), kalender: Calendar = .current) -> Lagebild {
        let t = jetzt.timeIntervalSince1970
        guard let z, prozessLebt, z.lage != .beendet else {
            return erwartet
                ? Lagebild(art: .warnung, text: L("Aufnahme läuft nicht", "Recording is not running"), warnung: .gestoppt)
                : Lagebild(art: .gestoppt, text: L("Aufnahme gestoppt", "Recording stopped"))
        }
        let vor = z.letzterFrame.map { t - $0 }
        let alter = t - z.aktualisiert
        if alter > 60 {
            return Lagebild(art: .warnung, text: L("Aufnahme meldet sich seit \(dauerText(alter)) nicht", "Recording has not responded for \(dauerText(alter))"), warnung: .haengt,
                            letzterFrameVor: vor)
        }
        switch z.lage {
        case .keineBerechtigung:
            return Lagebild(art: .warnung, text: L("Bildschirmaufnahme nicht freigegeben", "Screen recording not allowed"), warnung: .keineBerechtigung,
                            letzterFrameVor: vor)
        case .keineFrames:
            return Lagebild(art: .warnung, text: L("Keine Frames: Freigabe prüfen", "No frames: check permission"), warnung: .keineFrames, letzterFrameVor: vor)
        case .pausiert:
            let bis = z.pauseBis.flatMap { $0 < 0 ? nil : Date(timeIntervalSince1970: $0) }
            let text = bis.map { L("Pausiert bis \(uhrzeit($0, jetzt: jetzt, kalender: kalender))", "Paused until \(uhrzeit($0, jetzt: jetzt, kalender: kalender))") } ?? L("Pausiert", "Paused")
            return Lagebild(art: .pausiert, text: text, letzterFrameVor: vor, pauseBis: bis)
        case .gesperrt:
            return Lagebild(art: .ruht, text: L("Ruht · Bildschirm gesperrt", "Idle · screen locked"), letzterFrameVor: vor)
        case .bildschirmschoner:
            return Lagebild(art: .ruht, text: L("Ruht · Bildschirmschoner", "Idle · screen saver"), letzterFrameVor: vor)
        case .ausgelassen:
            let app = z.meldung ?? "?"
            return Lagebild(art: .ruht, text: L("Ruht · \(app) im Vordergrund (ausgenommen)", "Idle · \(app) in front (excluded)"), letzterFrameVor: vor)
        case .laeuft, .beendet:
            if let s = z.letzterScreenshot, t - s > 30 {
                return Lagebild(art: .warnung, text: L("Seit \(dauerText(t - s)) kein Screenshot", "No screenshot for \(dauerText(t - s))"), warnung: .keinScreenshot,
                                letzterFrameVor: vor)
            }
            let frame = vor.map { L(" · letzter Frame vor \(dauerText($0))", " · last frame \(dauerText($0)) ago") } ?? ""
            return Lagebild(art: .laeuft, text: L("Aufnahme läuft\(frame)", "Recording\(frame)"), letzterFrameVor: vor)
        }
    }

    /// Liest zustand.json und prüft, ob die Aufnahme lebt.
    public static func lesen(_ ablage: Ablage, erwartet: Bool, jetzt: Date = Date()) -> (Lagebild, Zustand?) {
        let z = Zustand.lesen(ablage.zustand)
        let lebt = Sperre.gehalten(ablage.sperre) || (z.map { Prozessmessung.laeuft(pid: $0.pid) } ?? false)
        return (bestimmen(zustand: z, prozessLebt: lebt, erwartet: erwartet, jetzt: jetzt), z)
    }
}
