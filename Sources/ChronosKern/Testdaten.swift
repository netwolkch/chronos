// Testdaten.swift – erzeugt eine Datenbank mit bekannten Frames für den Companion-Integrationstest
// Kontext: Benutzerkontext, nur für Tests. Schreibt über denselben Index-Code wie die Aufnahme
// (Schema, Einfügen, OCR-Speichern, Text-Dedupe), aber ohne Video und ohne Bildschirm.
//
// Tag: 17.12.2026, Zeitzone Europe/Zurich, ein Frame alle 10 s:
//   08:00–08:15  Microsoft Edge, Intune – contoso.onmicrosoft.com (mit URL)
//   08:15–08:30  Terminal, ssh admin@SRV-FAB-01
//   08:30–08:40  Microsoft Outlook, Ticket #4711 Drucker Müller (Text bleibt gleich → Dedupe)
//   08:40–08:41  loginwindow (wird vom Companion ignoriert)

import Foundation

public enum Testdaten {
    public struct Abschnitt {
        let von: String, bis: String, bundle: String, app: String, titel: String, url: String?, text: (Int) -> String

        public init(von: String, bis: String, bundle: String, app: String, titel: String, url: String? = nil,
                    text: @escaping (Int) -> String) {
            self.von = von; self.bis = bis; self.bundle = bundle; self.app = app; self.titel = titel; self.url = url; self.text = text
        }
    }

    /// Eine Box pro Zeile, alle gleich breit.
    public static func einfacheBoxen(_ text: String) -> [TextBox] {
        text.split(separator: "\n").enumerated().map {
            TextBox(x: 0.1, y: 0.9 - Double($0.offset) * 0.05, w: 0.5, h: 0.03, t: String($0.element), c: 1)
        }
    }

    public static let abschnitte: [Abschnitt] = [
        Abschnitt(von: "08:00", bis: "08:15", bundle: "com.microsoft.edgemac", app: "Microsoft Edge",
                  titel: "Intune – contoso.onmicrosoft.com", url: "https://intune.microsoft.com/#home",
                  text: { "Geräte Übersicht Contoso\nKonformität \($0 / 6)" }),
        Abschnitt(von: "08:15", bis: "08:30", bundle: "com.apple.Terminal", app: "Terminal",
                  titel: "ssh admin@SRV-FAB-01", url: nil,
                  text: { "admin@SRV-FAB-01:~$ df -h\nZeile \($0)" }),
        Abschnitt(von: "08:30", bis: "08:40", bundle: "com.microsoft.Outlook", app: "Microsoft Outlook",
                  titel: "Ticket #4711 Drucker Müller", url: nil,
                  text: { _ in "Ticket #4711 Drucker Müller\nDer Drucker im 2. OG druckt nicht." }),
        Abschnitt(von: "08:40", bis: "08:41", bundle: "com.apple.loginwindow", app: "loginwindow",
                  titel: "", url: nil, text: { _ in "" }),
    ]

    /// Legt `ordner/index.db` neu an und füllt sie. Liefert die Anzahl Frames.
    @discardableResult
    public static func erzeugen(ordner: URL, abschnitte: [Abschnitt] = Testdaten.abschnitte, schritt: Double = 10,
                                boxen: (String) -> [TextBox] = Testdaten.einfacheBoxen) throws -> Int {
        let ablage = Ablage(ordner: ordner)
        try ablage.anlegen()
        for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: ablage.datenbank.path + s) }
        let index = try Index(pfad: ablage.datenbank.path)
        var kal = Calendar(identifier: .gregorian)
        kal.timeZone = TimeZone(identifier: "Europe/Zurich")!
        func zeit(_ hhmm: String) -> Double {
            let p = hhmm.split(separator: ":").map { Int($0)! }
            return kal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: p[0], minute: p[1]))!.timeIntervalSince1970
        }
        let planer = SegmentPlaner(dauerMinuten: 5, kalender: kal)
        var segment: (id: Int64, start: Double)?
        var n = 0
        for a in abschnitte {
            var t = zeit(a.von)
            var i = 0
            while t < zeit(a.bis) {
                if segment == nil || planer.istAbgelaufen(segmentStart: segment!.start, jetzt: t) {
                    if let s = segment { try index.segmentAbschliessen(id: s.id, ende: t) }
                    let id = try index.segmentAnlegen(pfad: planer.pfad(start: t, bildschirm: "d1"), start: t,
                                                      breite: 1920, hoehe: 1200, displayID: "TEST-DISPLAY-1",
                                                      displayName: "Testbildschirm")
                    segment = (id, t)
                }
                let fid = try index.frameEinfuegen(NeuerFrame(segmentID: segment!.id, pts: t - segment!.start, capturedAt: t,
                                                             bundleID: a.bundle, appName: a.app,
                                                             fensterTitel: a.titel.isEmpty ? nil : a.titel, url: a.url))
                let text = a.text(i)
                let e = OCRErgebnis(boxen: boxen(text))
                let vorher = try index.vorgaengerText(displayID: "TEST-DISPLAY-1", vor: t)
                let titel: String? = a.titel.isEmpty ? nil : a.titel
                let gleich = vorher?.hash == e.textHash && vorher?.titel == titel
                try index.ocrSpeichern(frameID: fid, text: e.text, textHash: e.textHash, boxes: try e.boxesJSON(),
                                       indexieren: !gleich && (!e.text.isEmpty || titel != nil),
                                       appName: a.app, fensterTitel: titel)
                t += schritt; i += 1; n += 1
            }
        }
        if let s = segment { try index.segmentAbschliessen(id: s.id, ende: zeit(abschnitte.last!.bis)) }
        index.checkpoint()
        return n
    }
}
