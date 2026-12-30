// KontextLeser.swift – App, Bundle-ID und Fenstertitel pro Bildschirm
// Kontext: Benutzerkontext. Braucht nur die Freigabe "Bildschirmaufnahme" (für Fenstertitel aus der
// Fensterliste). Bewusst OHNE Bedienungshilfen (Accessibility): Diese Freigabe erlaubt unter macOS 27
// die volle Steuerung des Macs und ist für Chronos zu weitgehend.
//
// - Pro Bildschirm gilt das oberste normale Fenster. Die Fensterliste wird in jedem Takt neu abgefragt.
// - Bewusst nicht NSWorkspace.frontmostApplication: Der Wert kam im Aufnahme-Prozess über eine Stunde lang veraltet
//   zurück. War es eine ausgeschlossene App, wurde jedes Bild ausgelassen (23.12.2026).
// - Keine URL: frame.url bleibt leer. Die Adresszeile des Browsers ist im Bild und damit über die
//   OCR durchsuchbar. Eine URL-Quelle mit enger Berechtigung (z. B. Browser-Erweiterung) ist Phase 3.

import AppKit
import CoreGraphics
import Foundation

public struct FrameKontext: Equatable, Sendable {
    public var bundleID: String?
    public var appName: String?
    public var fensterTitel: String?
    public var url: String?
    public var pid: pid_t = 0

    public init(bundleID: String? = nil, appName: String? = nil, fensterTitel: String? = nil, url: String? = nil, pid: pid_t = 0) {
        self.bundleID = bundleID; self.appName = appName; self.fensterTitel = fensterTitel; self.url = url; self.pid = pid
    }

    /// Schlüssel für die Änderungserkennung.
    public var schluessel: String { [bundleID ?? "", fensterTitel ?? "", url ?? ""].joined(separator: "\u{1F}") }
}

public final class KontextLeser: @unchecked Sendable {
    private var appCache: [pid_t: (besitzer: String?, bundle: String?, name: String?)] = [:]

    public init() {}

    public struct Fenster: Sendable {
        public let pid: pid_t
        public let besitzer: String?
        public let titel: String?
        public let rahmen: CGRect

        public init(pid: pid_t, besitzer: String?, titel: String?, rahmen: CGRect) {
            self.pid = pid; self.besitzer = besitzer; self.titel = titel; self.rahmen = rahmen
        }
    }

    /// Sichtbare normale Fenster (Ebene 0), vorderstes zuerst.
    public func fensterliste() -> [Fenster] {
        guard let liste = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return liste.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? Int32,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 40, r.height > 40,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return Fenster(pid: pid, besitzer: w[kCGWindowOwnerName as String] as? String,
                           titel: w[kCGWindowName as String] as? String, rahmen: r)
        }
    }

    /// Alle Fenster auf dem Bildschirm, jede Ebene (auch Panels wie Schnellzugriffe von Passwort-Apps),
    /// mit Fensternummer und Bundle-ID. Für die Nachprüfung nach dem Screenshot.
    public func sichtbareFenster() -> [Konfiguration.SichtbaresFenster] {
        guard let liste = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return liste.compactMap { w in
            guard let nr = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? Int32 else { return nil }
            let besitzer = w[kCGWindowOwnerName as String] as? String
            return Konfiguration.SichtbaresFenster(id: UInt32(truncatingIfNeeded: nr), bundleID: appInfo(pid: pid, besitzer: besitzer).bundle,
                                                   titel: w[kCGWindowName as String] as? String)
        }
    }

    /// Läuft der Bildschirmschoner? (Fenster von ScreenSaverEngine auf dem Bildschirm, beliebige Ebene)
    public func bildschirmschonerAktiv() -> Bool {
        guard let liste = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        return liste.contains { ($0[kCGWindowOwnerName as String] as? String) == "ScreenSaverEngine" }
    }

    /// Mit dem Namen des Besitzers, weil macOS eine PID nach dem Beenden neu vergibt.
    func appInfo(pid: pid_t, besitzer: String?) -> (bundle: String?, name: String?) {
        if let c = appCache[pid], c.besitzer == besitzer { return (c.bundle, c.name) }
        let app = NSRunningApplication(processIdentifier: pid)
        let r = (app?.bundleIdentifier, app?.localizedName)
        appCache[pid] = (besitzer, r.0, r.1)
        if appCache.count > 300 { appCache.removeAll() }
        return r
    }

    /// Kontext für einen Bildschirm. `fenster` ist die Fensterliste, vorderstes zuerst.
    public func kontext(fuer bildschirm: CGRect, fenster: [Fenster]) -> FrameKontext {
        guard let f = fenster.first(where: { bildschirm.contains(CGPoint(x: $0.rahmen.midX, y: $0.rahmen.midY)) }) else {
            return FrameKontext(appName: "Schreibtisch")
        }
        return kontext(f)
    }

    func kontext(_ f: Fenster) -> FrameKontext {
        let (b, n) = appInfo(pid: f.pid, besitzer: f.besitzer)
        return FrameKontext(bundleID: b, appName: n ?? f.besitzer, fensterTitel: f.titel, pid: f.pid)
    }
}
