// main.swift – CLI `chronos`
// Kontext: Benutzerkontext. Kein Befehl braucht Admin-Rechte oder sudo.
//
//   chronos aufnahme              Aufnahme im Vordergrund (Ctrl-C beendet sauber)
//   chronos status [--json]       Frames, Speicher, OCR-Rückstand, Berechtigungen
//   chronos messung [--tage N] [--json]
//   chronos pause [MINUTEN]       pausieren (ohne Zahl: bis `weiter`)
//   chronos weiter                Pause aufheben
//   chronos aufraeumen [--trocken] Retention von Hand (Alter + Speicherdeckel)
//   chronos loeschen --von HH:MM --bis HH:MM | --letzte 15m [--tag TT.MM.JJJJ] [--trocken]
//                                 Zeitbereich löschen (ganze Segmente)
//   chronos konfiguration         Pfad und aktive Werte der Einstellungen
//   chronos testdaten ORDNER      Testdatenbank für den Companion-Integrationstest

import AppKit
import Foundation
import ChronosKern

/// Aus der Info.plist des Bundles (Datei VERSION, eingesetzt von scripts/bauen.sh). Über den Symlink in ~/.local/bin
/// findet Bundle.main das Bundle nicht zuverlässig, darum vom aufgelösten Programmpfad aus. Ohne Bundle: „Entwicklung“.
let version: String = {
    let programm = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    let plist = programm.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    return NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String ?? "Entwicklung"
}()
let ablage = Ablage.standard()
var argumente = Array(CommandLine.arguments.dropFirst())
let befehl = argumente.isEmpty ? "hilfe" : argumente.removeFirst()

func fehler(_ text: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("chronos: \(text)\n".utf8))
    exit(code)
}

func option(_ name: String) -> Bool {
    if let i = argumente.firstIndex(of: name) { argumente.remove(at: i); return true }
    return false
}

func wert(_ name: String) -> String? {
    guard let i = argumente.firstIndex(of: name), i + 1 < argumente.count else { return nil }
    let w = argumente[i + 1]
    argumente.removeSubrange(i...(i + 1))
    return w
}

func json<T: Encodable>(_ w: T) {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try! e.encode(w), as: UTF8.self))
}

func konfigLaden() -> Konfiguration {
    do { return try Konfiguration.laden(ablage.einstellungen) } catch {
        fehler("einstellungen.json ist ungültig: \(error)")
    }
}

func zeitText(_ t: Double?) -> String {
    guard let t else { return "–" }
    let f = DateFormatter()
    f.dateFormat = "dd.MM.yyyy HH:mm:ss"
    return f.string(from: Date(timeIntervalSince1970: t))
}

func janein(_ b: Bool?) -> String { b == nil ? "unbekannt" : (b! ? "ja" : "NEIN") }

func zahl(_ n: Int64) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.groupingSeparator = "'"
    return f.string(from: NSNumber(value: n)) ?? "\(n)"
}

// MARK: Befehle

func aufnahme() -> Never {
    let vonLaunchd = getppid() == 1
    if vonLaunchd {
        // Über launchd (SMAppService) gestartet: Ausgabe ins Log, da kein Terminal da ist.
        let log = Ablage.logOrdner.appendingPathComponent("aufnahme.log")
        try? FileManager.default.createDirectory(at: Ablage.logOrdner, withIntermediateDirectories: true)
        freopen(log.path, "a", stdout)
        freopen(log.path, "a", stderr)
        setvbuf(stdout, nil, _IOLBF, 0)
    }
    do { try ablage.anlegen() } catch { fehler("Datenordner nicht anlegbar: \(error)") }
    Log.aufKonsole = true
    // Nur eine Aufnahme gleichzeitig. Über launchd warten wir, bis die andere endet (z. B. die
    // Aufnahme der Testwoche), statt zu beenden und von launchd neu gestartet zu werden.
    var sperre = Sperre.versuchen(ablage.sperre)
    if sperre == nil {
        guard vonLaunchd else { fehler("Aufnahme läuft bereits (Sperre \(ablage.sperre.path)).") }
        Log.konsole("Eine andere Aufnahme läuft. Warte, bis sie endet …")
        sperre = Sperre.warten(ablage.sperre)
    }
    // Ältere Aufnahme ohne Sperre (Phase 1, LaunchAgent der Testwoche)?
    if let z = Zustand.lesen(ablage.zustand), z.lage != .beendet, z.pid != getpid(), kill(z.pid, 0) == 0 {
        guard vonLaunchd else { fehler("Aufnahme läuft bereits (PID \(z.pid), ältere Version ohne Sperre).") }
        Log.konsole("Ältere Aufnahme (PID \(z.pid)) läuft noch. Warte, bis sie endet …")
        while kill(z.pid, 0) == 0 { Thread.sleep(forTimeInterval: 5) }
    }
    let konfig = konfigLaden()
    do { try Konfiguration.vorlageSchreiben(ablage.einstellungen) } catch {
        fehler("Einstellungen nicht anlegbar: \(error)")
    }
    // Verbindung zum Fenstersystem herstellen, ohne Dock-Symbol.
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    Systemzustand.berechtigungenAnfragen()
    if !Systemzustand.bildschirmErlaubt() {
        Log.konsole("""
            Bildschirmaufnahme ist für diesen Prozess nicht freigegeben.
            Systemeinstellungen > Datenschutz & Sicherheit > Bildschirm- & Systemaudioaufnahme.
            Freigeben und neu starten. Die Aufnahme wartet bis dahin.
            """)
    }

    let rec: Aufnahme
    do { rec = try Aufnahme(ablage: ablage, konfig: konfig) } catch { fehler("Start fehlgeschlagen: \(error)") }
    try? "\(getpid())\n".write(to: ablage.pidDatei, atomically: true, encoding: .utf8)

    var signale: [DispatchSourceSignal] = []
    var anzahl = 0
    for s in [SIGINT, SIGTERM] {
        signal(s, SIG_IGN)
        let q = DispatchSource.makeSignalSource(signal: s, queue: .main)
        q.setEventHandler {
            anzahl += 1
            if anzahl > 1 { FileHandle.standardError.write(Data("Sofort beendet.\n".utf8)); exit(130) }
            rec.anhalten()
        }
        q.resume()
        signale.append(q)
    }
    Task.detached {
        await rec.laufen()
        try? FileManager.default.removeItem(at: ablage.pidDatei)
        sperre?.freigeben()
        exit(0)
    }
    RunLoop.main.run()
    exit(0)
}

func status() {
    let alsJSON = option("--json")
    let b: Statusbericht
    do { b = try Berichte.status(ablage: ablage) } catch { fehler("Status nicht lesbar: \(error)") }
    if alsJSON { json(b); return }
    print("Chronos \(version)")
    print("Datenordner:      \(b.datenordner)")
    print("Aufnahme:         \(b.laeuft ? "läuft (PID \(b.pid!))" : "gestoppt") · Zustand \(b.lage)\(b.meldung.map { " (\($0))" } ?? "")")
    if let w = b.warnung { print("⚠︎ WARNUNG:       \(w)") }
    if let r = b.ramMB { print("RAM Aufnahme:     \(String(format: "%.0f MB", r))") }
    print("Berechtigung:     Bildschirmaufnahme \(janein(b.berechtigungBildschirm))")
    print("                  (Stand der Aufnahme. Gilt für den Prozess, der aufnimmt, nicht für dieses Terminal.)")
    if !b.bildschirme.isEmpty { print("Bildschirme:      \(b.bildschirme.joined(separator: ", "))") }
    print("Letzter Frame:    \(b.letzterFrameVorSek.map { String(format: "vor %.0f s", $0) } ?? "–")")
    print("Frames:           \(zahl(b.frames)) total, \(zahl(b.framesHeute)) heute, \(zahl(b.segmente)) Segmente")
    print("Zeitraum:         \(zeitText(b.erster)) bis \(zeitText(b.letzter))")
    print("OCR:              \(zahl(b.ocrOffen)) offen, \(zahl(b.ocrFehler)) Fehler, \(zahl(b.ftsZeilen)) Texte im Index")
    print("Speicher:         Video \(formatBytes(b.bytesVideo)) · Index \(formatBytes(b.bytesIndex)) · total \(formatBytes(b.bytesVideo + b.bytesIndex))")
}

func messung() {
    let alsJSON = option("--json")
    let tage = Int(wert("--tage") ?? "7") ?? 7
    let m: Messbericht
    do { m = try Berichte.messung(ablage: ablage, tage: tage) } catch { fehler("Messung nicht lesbar: \(error)") }
    if alsJSON { json(m); return }
    func ok(_ b: Bool) -> String { b ? "✔" : "✘" }
    print("Messung der letzten \(tage) Tage · \(m.messpunkte) Messminuten, davon \(m.aktiveMinuten) mit Aufnahme")
    print("")
    print("Last (nur Minuten mit Aufnahme, % eines Kerns)")
    print(String(format: "  CPU   Mittel %.1f %%  · 95%% %.1f %% · Max %.1f %%   %@ Ziel < 5 %%", m.cpuMittel, m.cpuP95, m.cpuMax, ok(m.cpuMittel < 5)))
    print(String(format: "  RAM   Mittel %.0f MB · Max %.0f MB              %@ Ziel < 500 MB", m.ramMittelMB, m.ramMaxMB, ok(m.ramMaxMB < 500)))
    print(String(format: "  Aufnahme %.0f ms pro Screenshot (inkl. Hash und Encoding) · OCR %.0f ms pro Frame", m.aufnahmeMsProScreenshot, m.ocrMsProFrame))
    print("")
    print("Frames")
    print(String(format: "  %.1f Screenshots/min · %.0f %% gespeichert (davon %.0f %% nur Heartbeat) · %.0f Frames pro aktive Stunde",
                 m.screenshotsProMinute, m.gespeichertAnteil * 100, m.heartbeatAnteil * 100, m.framesProStunde))
    if m.ocrUebersprungen > 0 { print("  OCR-Schlange voll: \(m.ocrUebersprungen) Frames aus dem Video nachgeholt") }
    print("")
    print("Speicher")
    print(String(format: "  %.1f KB Video pro Frame · %.1f KB Index pro Frame", m.kbProFrame, m.bytesIndexProFrame / 1000))
    print("  Tag          Frames   Video      aktive h")
    for t in m.tage {
        print("  \(t.tag)  \(String(format: "%7lld", t.frames))   \(formatBytes(t.bytesVideo).padding(toLength: 9, withPad: " ", startingAt: 0))  \(String(format: "%.1f", t.aktiveStunden))")
    }
    print(String(format: "  Pro aktiven Tag: Video %@ · Index %@", formatBytes(Int64(m.videoProAktivTag)), formatBytes(Int64(m.indexProAktivTag))))
    print(String(format: "  Hochrechnung (220 Tage): %.1f GB/Jahr · %.1f GB/Monat   %@ Ziel ≤ 15 GB/Monat",
                 m.hochrechnungJahrGB, m.hochrechnungMonatGB, ok(m.hochrechnungMonatGB <= 15)))
}

/// Führt einen Auftrag über die laufende Aufnahme aus, sonst direkt in diesem Prozess.
func auftragAusfuehren(_ a: Auftrag, direkt: () throws -> RetentionBericht) -> RetentionBericht {
    if Auftraege.alteAufnahmeLaeuft(ablage) {
        fehler("Die laufende Aufnahme ist eine ältere Version und holt keine Aufträge ab. Erst neu installieren oder stoppen.")
    }
    if Auftraege.aufnahmeLaeuft(ablage) {
        do { try Auftraege.einreichen(ablage, a) } catch { fehler("Auftrag nicht schreibbar: \(error)") }
        guard let e = Auftraege.abwarten(ablage, id: a.id, timeout: 60) else {
            fehler("Die Aufnahme hat den Auftrag nicht innert 60 s erledigt.")
        }
        guard e.ok, let b = e.bericht else { fehler(e.meldung ?? "Auftrag fehlgeschlagen") }
        return b
    }
    do { return try direkt() } catch { fehler("\(error)") }
}

func aufraeumen() {
    let trocken = option("--trocken")
    let k = konfigLaden()
    let r = auftragAusfuehren(Auftrag(art: .aufraeumen, trocken: trocken)) {
        let index = try Index(pfad: ablage.datenbank.path)
        let r = try Retention(ablage: ablage, index: index)
            .ausfuehren(tage: k.retentionTage, deckelBytes: Int64(k.speicherDeckelGB * 1e9), trocken: trocken)
        if !trocken { RetentionPlan.merken(ablage) }
        return r
    }
    print("\(trocken ? "Würde löschen" : "Gelöscht"): \(r.segmente) Segmente, \(zahl(Int64(r.frames))) Frames, \(formatBytes(r.bytesVideo)) Video\(r.wegenDeckel ? " (Speicherdeckel erreicht)" : "")")
    if !r.tage.isEmpty { print("Tage: \(r.tage.joined(separator: ", "))") }
}

func loeschen() {
    let trocken = option("--trocken")
    let bereich: (Double, Double)
    do {
        bereich = try Zeitbereich.ausArgumenten(von: wert("--von"), bis: wert("--bis"), letzte: wert("--letzte"), tag: wert("--tag"))
    } catch { fehler("\(error)\nBeispiel: chronos loeschen --von 14:00 --bis 14:20,  --letzte 15m  oder  --tag 21.12.2026") }
    let r = auftragAusfuehren(Auftrag(art: .loeschen, von: bereich.0, bis: bereich.1, trocken: trocken)) {
        try Loeschung(ablage: ablage, index: try Index(pfad: ablage.datenbank.path))
            .ausfuehren(von: bereich.0, bis: bereich.1, trocken: trocken)
    }
    print("Bereich:  \(zeitText(bereich.0)) bis \(zeitText(bereich.1))")
    if r.segmente == 0 { print("Keine Aufnahmen in diesem Bereich."); return }
    print("\(trocken ? "Würde löschen" : "Gelöscht"): \(r.segmente) Segmente (\(zeitText(r.von)) bis \(zeitText(r.bis))), \(zahl(Int64(r.frames))) Frames, \(formatBytes(r.bytesVideo)) Video")
    print("Ganze 5-Minuten-Segmente werden gelöscht, deshalb kann der gelöschte Bereich grösser sein.")
    if trocken { print("Nichts gelöscht (--trocken). Ohne --trocken ausführen, um zu löschen.") }
}

func hilfe() {
    print("""
    Chronos \(version) – lokale Bildschirm-Erinnerung (CLI)

      chronos aufnahme                 Aufnahme im Vordergrund, Ctrl-C beendet sauber
      chronos status [--json]          Frames, Speicher, OCR-Rückstand, Berechtigungen
      chronos messung [--tage N] [--json]
                                       CPU, RAM, Speicher pro Tag, Frames pro Stunde
      chronos pause [MINUTEN]          Aufnahme pausieren (ohne Zahl: bis `weiter`)
      chronos weiter                   Pause aufheben
      chronos aufraeumen [--trocken]   Retention: älter als retentionTage, Speicherdeckel
      chronos loeschen --von 14:00 --bis 14:20 [--tag 21.12.2026] [--trocken]
      chronos loeschen --tag 21.12.2026 [--trocken]   (ganzer Tag)
      chronos loeschen --letzte 15m [--trocken]
                                       Zeitbereich löschen (ganze 5-Minuten-Segmente)
      chronos konfiguration            Einstellungen anzeigen

    Suche über den Companion:  FB_QUELLE=recall-lite FB_RECALL_DIR="\(ablage.ordner.path)" fb suche …
    Datenordner: \(ablage.ordner.path)   (CHRONOS_DIR überschreibt)
    Log:         log stream --predicate 'subsystem == "\(Log.subsystem)"' --level info
    """)
}

switch befehl {
case "aufnahme": aufnahme()
case "status": status()
case "messung": messung()
case "pause":
    let min = argumente.first.flatMap(Double.init)
    do { try ablage.anlegen(); try Systemzustand.pauseSetzen(ablage, minuten: min) } catch { fehler("\(error)") }
    print(min.map { "Pausiert für \(Int($0)) Minuten." } ?? "Pausiert bis `chronos weiter`.")
case "weiter":
    Systemzustand.pauseAufheben(ablage)
    print("Pause aufgehoben.")
case "aufraeumen": aufraeumen()
case "loeschen": loeschen()
case "konfiguration":
    print("Datei: \(ablage.einstellungen.path)\(FileManager.default.fileExists(atPath: ablage.einstellungen.path) ? "" : " (fehlt, Standardwerte)")")
    json(konfigLaden())
case "testdaten":
    guard let ziel = argumente.first else { fehler("Zielordner fehlt") }
    do {
        let n = try Testdaten.erzeugen(ordner: URL(fileURLWithPath: ziel))
        print("\(n) Frames in \(ziel)/index.db")
    } catch { fehler("\(error)") }
case "version", "--version": print(version)
case "hilfe", "--help", "-h": hilfe()
default: hilfe(); exit(2)
}
