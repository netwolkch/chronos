// Systemzustand.swift – Sperre, Akku, Pause, Berechtigungen
// Kontext: Benutzerkontext. Alles wird pro Takt abgefragt (Polling), damit es auch ohne laufende
// AppKit-Ereignisschleife zuverlässig ist.

import CoreGraphics
import Foundation
import IOKit.ps

public enum Systemzustand {
    /// Bildschirm gesperrt (Sperrbildschirm oder Benutzerwechsel).
    public static func gesperrt() -> Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        if (d["CGSSessionScreenIsLocked"] as? Bool) == true { return true }
        if (d[kCGSessionOnConsoleKey as String] as? Bool) == false { return true }
        return false
    }

    /// Läuft der Mac gerade auf Akku?
    public static func aufAkku() -> Bool {
        guard let snap = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let typ = IOPSGetProvidingPowerSourceType(snap)?.takeUnretainedValue() as String? else { return false }
        return typ == kIOPSBatteryPowerValue
    }

    /// Pause bis zu diesem Zeitpunkt (Datei pause-bis, Inhalt Unix-Zeit oder "unbegrenzt").
    public static func pauseBis(_ ablage: Ablage) -> Date? {
        guard let s = try? String(contentsOf: ablage.pause, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty else { return nil }
        if s == "unbegrenzt" { return .distantFuture }
        guard let t = Double(s) else { return nil }
        let d = Date(timeIntervalSince1970: t)
        if d < Date() { try? FileManager.default.removeItem(at: ablage.pause); return nil }
        return d
    }

    public static func pauseSetzen(_ ablage: Ablage, minuten: Double?) throws {
        let inhalt = minuten.map { String(Date().addingTimeInterval($0 * 60).timeIntervalSince1970) } ?? "unbegrenzt"
        try inhalt.write(to: ablage.pause, atomically: true, encoding: .utf8)
    }

    public static func pauseAufheben(_ ablage: Ablage) {
        try? FileManager.default.removeItem(at: ablage.pause)
    }

    /// Berechtigung Bildschirmaufnahme für DIESEN Prozess (bzw. den verantwortlichen Prozess).
    public static func bildschirmErlaubt() -> Bool { CGPreflightScreenCaptureAccess() }

    /// Fragt einmal nach den Berechtigungen (macOS zeigt dann den Dialog bzw. trägt die App ein).
    public static func berechtigungenAnfragen() {
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
    }
}
