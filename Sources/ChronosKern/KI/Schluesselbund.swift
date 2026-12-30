// Schluesselbund.swift – API-Schlüssel der KI im Anmelde-Schlüsselbund
// Kontext: Benutzerkontext, nur UI. Ein Eintrag pro Server (KIAdresse.ursprung). macOS lässt Chronos ohne Rückfrage
// lesen, solange die Signatur (Zertifikat „Chronos Lokal“) gleich bleibt. Kann beim Lesen blockieren, wenn macOS
// nachfragt, darum nicht auf dem Main-Thread lesen.

import Foundation
import Security

public enum Schluesselbund {
    /// `update`: Token bis 0.3.11, wird nur noch gelöscht (UpdateModell.tokenAbloesen)
    public static let ki = "ch.netwolk.chronos.ki", update = "ch.netwolk.chronos.update"

    public struct Fehler: LocalizedError {
        public let status: OSStatus
        public var errorDescription: String? { SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)" }
    }

    private static func suche(_ konto: String, _ dienst: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: dienst, kSecAttrAccount as String: konto]
    }

    /// Liest den Schlüssel; nil, wenn keiner gespeichert ist.
    public static func lesen(_ konto: String, dienst: String = ki) throws -> String? {
        var q = suche(konto, dienst)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var r: CFTypeRef?
        let s = SecItemCopyMatching(q as CFDictionary, &r)
        if s == errSecItemNotFound { return nil }
        guard s == errSecSuccess, let d = r as? Data else { throw Fehler(status: s) }
        return String(data: d, encoding: .utf8)
    }

    /// Prüft nur, ob es einen Eintrag gibt (liest den Schlüssel nicht, fragt nie nach).
    public static func vorhanden(_ konto: String, dienst: String = ki) -> Bool {
        var q = suche(konto, dienst)
        q[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }

    public static func sichern(_ schluessel: String, konto: String, dienst: String = ki) throws {
        let daten = Data(schluessel.utf8)
        var s = SecItemUpdate(suche(konto, dienst) as CFDictionary, [kSecValueData as String: daten] as CFDictionary)
        if s == errSecItemNotFound {
            var q = suche(konto, dienst)
            q[kSecValueData as String] = daten
            q[kSecAttrLabel as String] = "Chronos \(dienst == ki ? "KI" : "Update") (\(konto))"
            s = SecItemAdd(q as CFDictionary, nil)
        }
        guard s == errSecSuccess else { throw Fehler(status: s) }
    }

    public static func entfernen(_ konto: String, dienst: String = ki) throws {
        let s = SecItemDelete(suche(konto, dienst) as CFDictionary)
        guard s == errSecSuccess || s == errSecItemNotFound else { throw Fehler(status: s) }
    }
}
