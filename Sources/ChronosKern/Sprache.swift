// Sprache.swift – Deutsch und Englisch für alle Texte, die das UI anzeigt
// Kontext: Benutzerkontext, reine Logik (testbar). Beide Fassungen stehen direkt an der Stelle, an der der Text
// gebraucht wird: `L("Suche", "Search")`. Ohne Xcode gibt es keinen String-Katalog, und so prüft der Compiler,
// dass keine Übersetzung fehlt. Die CLI und die Aufnahme bleiben deutsch (Standard), nur das UI stellt um.

import Foundation
import Synchronization

public enum Sprache: String, CaseIterable, Sendable {
    case deutsch = "de", englisch = "en"

    private static let wert = Mutex<Sprache>(.deutsch)

    /// Sprache für `L(…)`. Darf aus jedem Thread gelesen werden.
    public static var aktuell: Sprache {
        get { wert.withLock { $0 } }
        set { wert.withLock { $0 = newValue } }
    }

    /// Erste unterstützte Sprache aus der Liste von macOS (z. B. ["fr-CH", "de-CH"] → Deutsch), sonst Englisch.
    public static func bestimmen(aus liste: [String]) -> Sprache {
        liste.lazy.compactMap(Sprache.init(kennung:)).first ?? .englisch
    }

    /// „de-CH“, „en_GB“, „en“ … → Sprache, nil bei anderen Sprachen.
    public init?(kennung: String) {
        let code = kennung.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
        self.init(rawValue: code)
    }

    /// Für Datum und Zahlen. Englisch behält die Region des Macs (Trennzeichen, Wochenanfang).
    public var locale: Locale {
        switch self {
        case .deutsch: return Locale(identifier: "de_CH")
        case .englisch: return Locale(identifier: "en_\(Locale.current.region?.identifier ?? "CH")")
        }
    }
}

/// Text in der aktuellen Sprache.
public func L(_ de: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
    Sprache.aktuell == .deutsch ? de() : en()
}
