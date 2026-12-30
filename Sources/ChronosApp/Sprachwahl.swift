// Sprachwahl.swift – Sprache des UI: wie macOS, Deutsch oder Englisch (Einstellungen › Allgemein)
// Kontext: Benutzerkontext, UI. Gespeichert wird in „AppleLanguages“ der App, also am selben Ort wie
// Systemeinstellungen › Allgemein › Sprache & Region › Apps. Damit folgen nach einem Neustart auch die Dialoge
// von macOS (Sichern, Öffnen). Die eigenen Texte wechseln sofort: Die Hauptansichten beobachten `Sprachwahl`
// und bauen sich mit `.sprachig(…)` neu auf.

import ChronosKern
import SwiftUI

@MainActor
final class Sprachwahl: ObservableObject {
    enum Wahl: String, CaseIterable, Identifiable {
        case system, deutsch, englisch
        var id: String { rawValue }
        /// Sprachnamen stehen in ihrer eigenen Sprache, damit man sie immer findet.
        var titel: String {
            switch self {
            case .system: return L("Wie macOS", "Same as macOS")
            case .deutsch: return "Deutsch"
            case .englisch: return "English"
            }
        }
        var sprache: Sprache? { self == .system ? nil : self == .deutsch ? .deutsch : .englisch }
    }

    static let shared = Sprachwahl()
    private static let schluessel = "AppleLanguages"

    @Published private(set) var wahl: Wahl
    @Published private(set) var sprache: Sprache
    /// Nach dem Wechsel (Fenstertitel, Menüleiste).
    var geaendert: () -> Void = {}

    private init() {
        let domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let eigene = (UserDefaults.standard.persistentDomain(forName: domain)?[Self.schluessel] as? [String])?.first
        switch eigene.flatMap(Sprache.init(kennung:)) {
        case .deutsch: wahl = .deutsch
        case .englisch: wahl = .englisch
        case nil: wahl = .system
        }
        sprache = Self.vomSystem()
        Sprache.aktuell = sprache
    }

    /// Liste der bevorzugten Sprachen; eine Wahl nur für Chronos geht der von macOS vor.
    private static func vomSystem() -> Sprache {
        .bestimmen(aus: UserDefaults.standard.stringArray(forKey: schluessel) ?? Locale.preferredLanguages)
    }

    func setzen(_ w: Wahl) {
        if let s = w.sprache { UserDefaults.standard.set([s.rawValue], forKey: Self.schluessel) }
        else { UserDefaults.standard.removeObject(forKey: Self.schluessel) }
        wahl = w
        anwenden(w.sprache ?? Self.vomSystem())
    }

    /// Stellt um, ohne zu speichern (auch für die Vorschau-Bilder).
    func anwenden(_ s: Sprache) {
        Sprache.aktuell = s
        sprache = s
        geaendert()
    }
}

extension View {
    /// Baut die Ansicht beim Sprachwechsel neu auf und stellt Datumsfelder und Zahlen um.
    func sprachig(_ s: Sprache) -> some View { environment(\.locale, s.locale).id(s) }
}
