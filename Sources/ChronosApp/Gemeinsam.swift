// Gemeinsam.swift – Farben, Datenzugang, Anmeldeobjekte, Formatierung und App-Symbole für das UI
// Kontext: Benutzerkontext, Prozess Chronos.app (UI). Liest index.db nur; schreibt einstellungen.json,
// pause-bis und Aufträge. Kein Admin, keine Freigabe nötig (das UI nimmt nichts auf).

import AppKit
import ChronosKern
import ServiceManagement
import SwiftUI

// MARK: Farben

enum Farben {
    /// Akzentfarbe Beere, je ein Wert für Hell und Dunkel.
    static let beereNS = NSColor(name: "Beere") { a in
        istDunkel(a)
            ? NSColor(srgbRed: 0xC4 / 255, green: 0x2A / 255, blue: 0x68 / 255, alpha: 1)
            : NSColor(srgbRed: 0xA3 / 255, green: 0x1C / 255, blue: 0x54 / 255, alpha: 1)
    }
    static let beere = Color(nsColor: beereNS)

    /// Beere für Text auf Fensterhintergrund: im Dunkelmodus heller, damit der Kontrast reicht.
    static let beereText = Color(nsColor: NSColor(name: "BeereText") { a in
        istDunkel(a) ? NSColor(srgbRed: 0xF0 / 255, green: 0x7F / 255, blue: 0xAE / 255, alpha: 1) : beereNS
    })

    static func istDunkel(_ a: NSAppearance) -> Bool { a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    /// Zehn gut unterscheidbare Töne (Farbton, Sättigung, Helligkeit), ohne Rot-Magenta (Verwechslung mit dem
    /// Akzent Beere). Im Dunkelmodus etwas dunkler, damit die Leiste nicht leuchtet.
    private static let palette: [Color] = [
        (30, 0.62, 0.90),  // Orange
        (48, 0.65, 0.85),  // Bernstein
        (120, 0.40, 0.64), // Grün
        (168, 0.55, 0.64), // Petrol
        (192, 0.50, 0.80), // Cyan
        (214, 0.56, 0.80), // Blau
        (238, 0.40, 0.74), // Indigo
        (268, 0.38, 0.74), // Violett
        (28, 0.42, 0.58),  // Braun
        (210, 0.18, 0.58), // Schiefer
    ].map { (h: Double, s: Double, b: Double) in
        Color(nsColor: NSColor(name: nil) { a in
            NSColor(hue: h / 360, saturation: s, brightness: istDunkel(a) ? b * 0.88 : b, alpha: 1)
        })
    }

    /// Feste Farbe pro App für die Zeitleiste. Stabil über Starts (FNV-1a statt hashValue, das pro Prozess
    /// zufällig ist).
    static func app(_ schluessel: String?) -> Color {
        guard let s = schluessel, !s.isEmpty else { return Color.gray.opacity(0.5) }
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return palette[Int(h % UInt64(palette.count))]
    }
}

// MARK: Lokaler Ansichtszustand

/// Ersatz für @State: Das SwiftUI-Makro für @State fehlt in den Command Line Tools (nur in Xcode).
/// Verwendung: `@StateObject private var x = Lokal<Bool>(false)`, dann `x.v` und `$x.v`.
final class Lokal<T>: ObservableObject {
    @Published var v: T
    init(_ v: T) { self.v = v }
}

// MARK: Daten

/// Gemeinsamer Zugang zu Datenordner, Leser und Frame-Dekoder.
final class Daten: @unchecked Sendable {
    static let shared = Daten()
    let ablage = Ablage.standard()
    let dekoder: FrameDekoder
    /// Kleine Bilder für die Trefferliste und die Hover-Vorschau der Zeitleiste.
    let miniaturen: FrameDekoder
    private var _leser: Leser?
    private let lock = NSLock()

    private init() {
        dekoder = FrameDekoder(ablage: ablage)
        miniaturen = FrameDekoder(ablage: ablage, maxBilder: 300, maxKante: 480)
    }

    /// Leser auf index.db; nil, solange es noch keine Datenbank gibt.
    var leser: Leser? {
        lock.lock(); defer { lock.unlock() }
        if let l = _leser { return l }
        guard FileManager.default.fileExists(atPath: ablage.datenbank.path) else { return nil }
        _leser = try? Leser(ablage: ablage)
        return _leser
    }

    /// Nur zum Anzeigen: bei kaputter Datei der Standard. Wer ändern und speichern will, nimmt `konfigLaden()`,
    /// sonst überschreibt der Standard die eigenen Ausnahmen.
    func konfig() -> Konfiguration { (try? konfigLaden()) ?? Konfiguration() }

    func konfigLaden() throws -> Konfiguration { try Konfiguration.laden(ablage.einstellungen) }

    /// Schreibt einstellungen.json vollständig (sortierte Schlüssel). Die Aufnahme lädt sie im nächsten Takt neu.
    func speichern(_ k: Konfiguration) throws {
        try ablage.anlegen()
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(k).write(to: ablage.einstellungen, options: .atomic)
    }
}

// MARK: Anmeldeobjekte (SMAppService)

enum Anmeldung {
    static let agentLabel = "ch.netwolk.chronos.aufnahme"
    static let agentPlist = "ch.netwolk.chronos.aufnahme.plist"
    /// LaunchAgent der Testwoche (Phase 1, scripts/agent.sh).
    static let alterLabel = "ch.netwolk.chronos"
    static var alterAgent: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(alterLabel).plist")
    }

    static var agent: SMAppService { .agent(plistName: agentPlist) }
    static var app: SMAppService { .mainApp }

    static var imBundle: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    static func text(_ s: SMAppService.Status) -> String {
        switch s {
        case .enabled: return L("aktiv", "active")
        case .requiresApproval: return L("wartet auf Freigabe in den Anmeldeobjekten", "waiting for approval in Login Items")
        case .notRegistered: return L("nicht eingerichtet", "not set up")
        case .notFound: return L("nicht gefunden (App nicht im Programme-Ordner?)", "not found (app not in the Applications folder?)")
        @unknown default: return L("unbekannt", "unknown")
        }
    }

    static var alterAgentVorhanden: Bool { FileManager.default.fileExists(atPath: alterAgent.path) }

    /// Soll eine Aufnahme laufen? (für die Warnung „Aufnahme läuft nicht“)
    static var aufnahmeErwartet: Bool {
        guard imBundle else { return alterAgentVorhanden }
        return agent.status == .enabled || alterAgentVorhanden
    }

    static func einschalten() throws {
        try agent.register()
        try app.register()
    }

    /// Meldet die Aufnahme ab und wieder an (nach einem Update). macOS merkt sich beim Anmelden die Signatur
    /// des Programms; ein neuer Build startet sonst nicht (OS_REASON_CODESIGNING, „needs LWCR update“).
    ///
    /// macOS behält den Hash des alten Builds auch nach dem Abmelden. Blockiert es deshalb den Start, fordert launchd
    /// den neuen Hash erst beim zweiten Versuch an, rund 30 s später (dann „last exit code = 78“). Erst eine
    /// Neuanmeldung danach greift. Sie zu wiederholen, bevor es so weit ist, hilft nicht.
    static func aufnahmeNeuAnmelden() throws {
        for _ in 0..<3 {
            try abUndAnmelden()
            guard agent.status == .enabled else { return }
            if warten(5, bis: { agentZustand().contains("state = running") }) { return }
            _ = warten(45, bis: { let z = agentZustand(); return z.contains("last exit code = 78") || z.contains("state = running") })
            if agentZustand().contains("state = running") { return }
        }
        throw NSError(domain: "Chronos", code: 1, userInfo: [NSLocalizedDescriptionKey: L("Die Aufnahme startet nicht.", "The recording does not start.")])
    }

    private static let sicherung = NSLock()

    /// Prüft nach dem Einschalten, ob die Aufnahme wirklich startet. Blockiert macOS sie wegen der Signatur eines
    /// früheren Builds (Exit-Code 78, siehe `aufnahmeNeuAnmelden`), wird sie neu angemeldet. Kann über eine Minute
    /// dauern, darum im Hintergrund. Liefert nil oder den Fehlertext.
    static func startSichern() async -> String? {
        await Task.detached(priority: .userInitiated) { startPruefen() }.value
    }

    private static func startPruefen() -> String? {
        guard imBundle, sicherung.try() else { return nil } // eine Prüfung läuft schon
        defer { sicherung.unlock() }
        guard agent.status == .enabled else { return nil }
        _ = warten(45, bis: { let z = agentZustand(); return blockiert(z) || z.contains("state = running") || agent.status != .enabled })
        guard agent.status == .enabled, blockiert(agentZustand()) else { return nil }
        do { try aufnahmeNeuAnmelden(); return nil } catch { return error.localizedDescription }
    }

    private static func blockiert(_ zustand: String) -> Bool {
        zustand.contains("last exit code = 78") && !zustand.contains("state = running")
    }

    private static func warten(_ sekunden: Double, bis fertig: () -> Bool) -> Bool {
        let ende = Date().addingTimeInterval(sekunden)
        while Date() < ende { if fertig() { return true }; Thread.sleep(forTimeInterval: 0.5) }
        return false
    }

    private static func agentZustand() -> String {
        let p = Process(), rohr = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["print", "gui/\(getuid())/\(agentLabel)"]
        p.standardOutput = rohr
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let d = rohr.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }

    private static func abUndAnmelden() throws {
        // Auf die vollzogene Abmeldung warten: Sonst steht der Status noch auf „aktiv“, das Anmelden bleibt
        // wirkungslos und die alte Signatur hinterlegt.
        let abgemeldet = DispatchSemaphore(value: 0)
        agent.unregister { _ in abgemeldet.signal() }
        _ = abgemeldet.wait(timeout: .now() + 10)
        for _ in 0..<20 where agent.status == .enabled || launchctl(["print", "gui/\(getuid())/\(agentLabel)"]) == 0 {
            Thread.sleep(forTimeInterval: 0.5)
        }
        var fehler: Error?
        for _ in 0..<10 {
            Thread.sleep(forTimeInterval: 1)
            do { try agent.register(); fehler = nil } catch let e { fehler = e }
            if agent.status == .enabled || agent.status == .requiresApproval { return }
        }
        if let fehler { throw fehler }
    }

    static func ausschalten() throws {
        try? app.unregister()
        try agent.unregister()
    }

    @discardableResult
    static func launchctl(_ argumente: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = argumente
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus } catch { return -1 }
    }

    /// Entfernt den LaunchAgent der Testwoche (die Aufnahme beendet sich sauber, Daten bleiben).
    static func alterAgentEntfernen() {
        launchctl(["bootout", "gui/\(getuid())/\(alterLabel)"])
        try? FileManager.default.removeItem(at: alterAgent)
    }

    /// Startet die Aufnahme neu (nach Freigabe oder geänderten Einstellungen).
    static func aufnahmeNeuStarten() {
        let uid = getuid()
        if launchctl(["kickstart", "-k", "gui/\(uid)/\(agentLabel)"]) != 0 {
            launchctl(["kickstart", "-k", "gui/\(uid)/\(alterLabel)"])
        }
    }

    static func systemeinstellungenBildschirmaufnahme() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    /// Systemeinstellungen › Mitteilungen, direkt beim Eintrag von Chronos (sonst die Liste aller Apps).
    static func systemeinstellungenMitteilungen() {
        let id = Bundle.main.bundleIdentifier ?? "ch.netwolk.chronos"
        let mitApp = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!
        if !NSWorkspace.shared.open(mitApp) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
        }
    }
}

// MARK: Formatierung

enum Format {
    static let kalender = Calendar.current

    static func zeit(_ t: Double, mitDatum: Bool = true) -> String {
        let d = Date(timeIntervalSince1970: t)
        let f = DateFormatter()
        f.locale = Sprache.aktuell.locale
        f.dateFormat = "HH:mm"
        let uhr = f.string(from: d)
        guard mitDatum else { return uhr }
        if kalender.isDateInToday(d) { return L("heute \(uhr)", "today \(uhr)") }
        if kalender.isDateInYesterday(d) { return L("gestern \(uhr)", "yesterday \(uhr)") }
        f.dateFormat = kalender.isDate(d, equalTo: Date(), toGranularity: .year) ? L("EE d. MMM HH:mm", "EE d MMM HH:mm") : L("d.M.yyyy HH:mm", "d MMM yyyy HH:mm")
        return f.string(from: d)
    }

    static func sekundenzeit(_ t: Double) -> String {
        let f = DateFormatter()
        f.locale = Sprache.aktuell.locale
        f.dateFormat = "HH:mm:ss"
        return f.string(from: Date(timeIntervalSince1970: t))
    }

    static func tag(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Sprache.aktuell.locale
        if kalender.isDateInToday(d) { f.dateFormat = L("'Heute,' d. MMMM", "'Today,' d MMMM") }
        else if kalender.isDateInYesterday(d) { f.dateFormat = L("'Gestern,' d. MMMM", "'Yesterday,' d MMMM") }
        else { f.dateFormat = L("EEEE, d. MMMM yyyy", "EEEE, d MMMM yyyy") }
        return f.string(from: d)
    }

    /// Kurzes Datum für den eigenen Zeitraum der Suche.
    static func datum(_ d: Date) -> String {
        d.formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: Sprache.aktuell.locale))
    }

    static func zahl(_ n: Int64) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Sprache.aktuell.locale
        if Sprache.aktuell == .deutsch { f.groupingSeparator = "'" }
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    /// Textauszug mit \u{2}…\u{3}-Markierung → AttributedString mit hervorgehobenen Treffern.
    static func auszug(_ s: String) -> AttributedString {
        var a = AttributedString()
        var markiert = false
        var puffer = ""
        func flush() {
            guard !puffer.isEmpty else { return }
            var teil = AttributedString(puffer)
            if markiert {
                teil.foregroundColor = Farben.beereText
                teil.font = .caption.weight(.semibold)
            }
            a += teil
            puffer = ""
        }
        for c in s {
            if c == "\u{2}" { flush(); markiert = true } else if c == "\u{3}" { flush(); markiert = false } else { puffer.append(c) }
        }
        flush()
        return a
    }
}

// MARK: App-Symbole

enum AppSymbole {
    private static let cache = NSCache<NSString, NSImage>()

    static func symbol(_ bundleID: String?) -> NSImage {
        let key = (bundleID ?? "?") as NSString
        if let i = cache.object(forKey: key) { return i }
        var bild: NSImage
        if let b = bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) {
            bild = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            bild = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil) ?? NSImage()
        }
        bild.size = NSSize(width: 32, height: 32)
        cache.setObject(bild, forKey: key)
        return bild
    }

    static func name(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

// MARK: Bild-Aktionen

enum BildAktionen {
    static func kopieren(_ bild: CGImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([NSImage(cgImage: bild, size: NSSize(width: bild.width, height: bild.height))])
    }

    static func text(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    @MainActor
    static func sichern(_ bild: CGImage, vorschlag: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = vorschlag
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let rep = NSBitmapImageRep(cgImage: bild)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    static func dateiname(_ f: FrameInfo) -> String {
        let fm = DateFormatter()
        fm.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Chronos \(fm.string(from: Date(timeIntervalSince1970: f.zeit)))\(f.appName.map { " \($0)" } ?? "").png"
    }
}
