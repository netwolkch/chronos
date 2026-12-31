// KIModell.swift – Einstellungen der KI im UI: Schalter, Dienst, Schlüssel, Modellliste
// Kontext: Benutzerkontext, UI. Ein gemeinsames Modell für Einstellungen › KI, „KI fragen“, Menü und Kürzel. Speichert
// sofort in ki.json. Eine Verbindung entsteht nur über `tuer(…)`, und die prüft den Schalter vor jeder Anfrage.

import ChronosKern
import SwiftUI

@MainActor
final class KIModell: ObservableObject {
    static let shared = KIModell()

    @Published var k: KIKonfiguration {
        didSet {
            guard k != oldValue else { return }
            Self.freigabe.setzen(k)
            if k.adresse?.ursprung != oldValue.adresse?.ursprung { schluesselPruefen() }
            if k.adressText != oldValue.adressText || k.schnittstelle != oldValue.schnittstelle { modelle = []; test = .keiner }
            do {
                try Daten.shared.ablage.anlegen()
                try k.speichern(Daten.shared.ablage.ki)
                meldung = nil
            } catch { meldung = L("Nicht gespeichert: \(error.localizedDescription)", "Not saved: \(error.localizedDescription)") }
        }
    }
    @Published private(set) var schluesselDa = false
    /// Steigt mit jedem neuen oder entfernten Schlüssel, damit kein Gespräch mit dem alten weiterläuft.
    private(set) var schluesselStand = 0
    @Published private(set) var modelle: [String] = []
    @Published private(set) var test = Test.keiner
    @Published var meldung: String?

    enum Test: Equatable { case keiner, laeuft, ok(Int), fehler(String) }

    /// Nachgestellter Dienst für die Vorschau-Bilder (Vorschau.swift).
    static var testDienst: KIDienst?

    /// Aktueller Stand für die Tür, von jedem Thread lesbar.
    private final class Freigabe: @unchecked Sendable {
        private let lock = NSLock()
        private var basis: String?
        func setzen(_ k: KIKonfiguration) { lock.lock(); basis = k.darfVerbinden ? k.adresse?.basis : nil; lock.unlock() }
        func gilt(_ b: String) -> Bool { lock.lock(); defer { lock.unlock() }; return basis == b }
    }
    nonisolated private static let freigabe = Freigabe()

    private init() {
        k = .laden(Daten.shared.ablage.ki)
        Self.freigabe.setzen(k)
        schluesselPruefen()
    }

    // MARK: Hinweis bestätigen

    func einschalten() {
        k.bestaetigteAdresse = k.adresse?.basis
        k.eingeschaltet = true
    }

    // MARK: Schlüssel

    private func schluesselPruefen() {
        schluesselDa = k.adresse.map { Schluesselbund.vorhanden($0.ursprung) } ?? false
    }

    func schluesselSichern(_ s: String) -> Bool {
        guard let a = k.adresse else { return false }
        do {
            try Schluesselbund.sichern(s.trimmingCharacters(in: .whitespacesAndNewlines), konto: a.ursprung)
            meldung = nil
            schluesselStand += 1
        } catch { meldung = L("Schlüsselbund: \(error.localizedDescription)", "Keychain: \(error.localizedDescription)"); return false }
        schluesselPruefen()
        return true
    }

    func schluesselEntfernen() {
        guard let a = k.adresse else { return }
        schluesselStand += 1
        do { try Schluesselbund.entfernen(a.ursprung) } catch {
            meldung = L("Schlüsselbund: \(error.localizedDescription)", "Keychain: \(error.localizedDescription)")
        }
        schluesselPruefen()
        test = .keiner
    }

    // MARK: Verbindung

    /// Die Tür nach draussen für die aktuelle Adresse. Liest den Schlüssel ausserhalb des Main-Threads, weil macOS
    /// dabei nachfragen kann.
    func tuer() async throws -> KITuer {
        guard k.darfVerbinden, let a = k.adresse else { throw KIFehler.nichtErlaubt }
        let dienst: KIDienst
        if let t = Self.testDienst { dienst = t } else {
            let s = try await Task.detached(priority: .userInitiated) { try Schluesselbund.lesen(a.ursprung) }.value
            dienst = HTTPDienst(adresse: a, schnittstelle: k.schnittstelle, modell: k.modell, schluessel: s)
        }
        return KITuer(dienst: dienst) { Self.freigabe.gilt(a.basis) }
    }

    /// Fragt nur die Liste der Modelle ab. Aus den Aufnahmen geht nichts hinaus.
    func testen() {
        guard test != .laeuft else { return }
        test = .laeuft
        let fuer = (k.adressText, k.schnittstelle)
        Task {
            let ergebnis: Result<[String], Error>
            do { ergebnis = .success(try await tuer().modelle()) } catch { ergebnis = .failure(error) }
            guard fuer == (k.adressText, k.schnittstelle) else { return }
            switch ergebnis {
            case let .success(m): modelle = m; test = .ok(m.count)
            case let .failure(e): test = .fehler(Self.text(e))
            }
        }
    }

    static func text(_ e: Error) -> String { (e as? KIFehler)?.text ?? e.localizedDescription }
}
