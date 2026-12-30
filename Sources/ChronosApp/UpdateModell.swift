// UpdateModell.swift – Updates über GitHub: tägliche Suche, Installation auf Klick
// Kontext: Benutzerkontext, UI. Die tägliche Suche ist aus, bis man sie einschaltet. Vorher geht keine Anfrage hinaus. Installiert wird nie ohne Klick.

import AppKit
import ChronosKern
import SwiftUI
import UserNotifications

@MainActor
final class UpdateModell: ObservableObject {
    static let shared = UpdateModell()
    enum Stand: Equatable { case keiner, sucht, aktuell, bereit(UpdateRelease), laedt(UpdateRelease), fehler(String) }

    @Published private(set) var stand: Stand = .keiner
    @Published var automatisch: Bool { didSet { UserDefaults.standard.set(automatisch, forKey: "updateAutomatisch") } }

    static var installiert: Version? { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap { Version($0) } }

    private init() {
        automatisch = UserDefaults.standard.bool(forKey: "updateAutomatisch")
    }

    /// Umstieg: Bis 0.3.11 brauchte die Suche einen GitHub-Token. Wer einen hinterlegt hat, sucht weiter täglich
    /// (ausser es war abgeschaltet). Der Token wird nicht mehr gebraucht und darum gelöscht.
    /// Nicht im init: --vorschau und --demo dürfen den echten Schlüsselbund nicht berühren.
    private var abgeloest = false
    private func tokenAbloesen() {
        guard !abgeloest, Anmeldung.imBundle else { return }
        abgeloest = true
        let konto = "https://api.github.com"
        guard Schluesselbund.vorhanden(konto, dienst: Schluesselbund.update) else { return }
        if UserDefaults.standard.object(forKey: "updateAutomatisch") == nil {
            automatisch = true
        }
        UserDefaults.standard.removeObject(forKey: "updateTokenAblauf")
        try? Schluesselbund.entfernen(konto, dienst: Schluesselbund.update)
    }

    var beschaeftigt: Bool { if case .laedt = stand { return true }; return stand == .sucht }
    var verfuegbar: UpdateRelease? { if case let .bereit(r) = stand { return r }; return nil }

    /// Nur beim Rendern der Vorschau: Stand nach einer Suche zeigen, ohne GitHub zu fragen.
    func vorschau(_ gesucht: Bool) { stand = gesucht ? .aktuell : .keiner }

    /// Wird laufend aufgerufen, sucht höchstens einmal in 24 Stunden.
    func taeglich() {
        tokenAbloesen()
        guard automatisch, !beschaeftigt else { return }
        let zuletzt = UserDefaults.standard.object(forKey: "updateGesucht") as? Date ?? .distantPast
        guard abs(zuletzt.timeIntervalSinceNow) > 86_400 else { return }
        suchen(melden: true)
    }

    func suchen(melden: Bool = false) {
        guard !beschaeftigt else { return }
        stand = .sucht
        UserDefaults.standard.set(Date(), forKey: "updateGesucht")
        Task {
            do {
                let r = try await UpdateDienst().neuesterRelease()
                if let i = Self.installiert, r.version > i {
                    stand = .bereit(r)
                    if melden { mitteilen(r) }
                } else { stand = .aktuell }
            } catch { stand = .fehler(error.localizedDescription) }
        }
    }

    private func mitteilen(_ r: UpdateRelease) {
        guard UserDefaults.standard.string(forKey: "updateGemeldet") != r.version.description else { return }
        UserDefaults.standard.set(r.version.description, forKey: "updateGemeldet")
        let i = UNMutableNotificationContent()
        i.title = L("Chronos \(r.version) ist da", "Chronos \(r.version) is available")
        i.body = L("Klicken, um die Einstellungen zu öffnen und das Update zu installieren.", "Click to open settings and install the update.")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "update", content: i, trigger: nil))
    }

    /// Lädt, prüft und ersetzt. Bei Erfolg beendet sich die Menüleiste, das Skript öffnet die neue Version.
    func installieren() {
        guard case let .bereit(r) = stand else { return }
        let ziel = Bundle.main.bundleURL.resolvingSymlinksInPath()
        guard UpdateTausch.ersetzbar(ziel) else {
            stand = .fehler(L("Chronos kann sich an diesem Ort nicht ersetzen. Verschiebe die App in den Ordner „Programme“ und öffne sie neu.", "Chronos cannot replace itself in this location. Move the app to the Applications folder and reopen it."))
            return
        }
        stand = .laedt(r)
        Task {
            var ordner: URL?
            do {
                // Auf demselben Laufwerk wie die App, damit das Ersetzen ein blosses Umbenennen ist
                let o = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: ziel, create: true)
                ordner = o
                // Seit der Suche kann eine neuere Version erschienen sein
                let d = UpdateDienst(), neuester = try await d.neuesterRelease()
                let r = neuester.version > r.version ? neuester : r
                let zip = try await d.laden(r, nach: o)
                let neu = try await UpdatePruefung.imEigenenThread { try UpdatePruefung.auspacken(zip, in: o, vorbild: ziel, version: r.version) }
                let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Chronos/update.log")
                try UpdateTausch.starten(ziel: ziel, neu: neu, pid: getpid(), label: Anmeldung.agentLabel, protokoll: log)
                NSApp.terminate(nil)
            } catch {
                if let ordner { try? FileManager.default.removeItem(at: ordner) }
                stand = .fehler(error.localizedDescription)
            }
        }
    }
}

/// Abschnitt in Einstellungen › Allgemein.
struct UpdateAbschnitt: View {
    @ObservedObject private var m = UpdateModell.shared

    var body: some View {
        Section {
            Toggle(L("Täglich nach Updates suchen", "Check for updates daily"), isOn: $m.automatisch)
            HStack {
                if case let .bereit(r) = m.stand {
                    Button(L("\(r.version.description) installieren", "Install \(r.version.description)"), action: m.installieren).buttonStyle(.borderedProminent)
                } else {
                    Button(L("Jetzt suchen", "Check Now")) { m.suchen() }.disabled(m.beschaeftigt)
                }
                status
            }
            .font(.callout)
        } header: { Text("Updates") } footer: {
            Text(L("Chronos verbindet sich dafür mit GitHub und sendet nichts aus deinen Aufnahmen. Installiert wird erst auf Klick, die Aufnahme pausiert dabei kurz.", "Chronos connects to GitHub for this and sends nothing from your recordings. Updates are only installed when you click, the recording pauses briefly."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder var status: some View {
        switch m.stand {
        case .keiner: EmptyView()
        case .sucht: ProgressView().controlSize(.small)
        case .aktuell: Label(L("Chronos ist aktuell (\(UpdateModell.installiert?.description ?? "–"))", "Chronos is up to date (\(UpdateModell.installiert?.description ?? "–"))"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case let .bereit(r): if let u = r.seite, u.host == "github.com" { Link(L("Was ist neu?", "What’s new?"), destination: u) }
        case .laedt: ProgressView().controlSize(.small); Text(L("Lädt und prüft …", "Downloading and verifying …")).foregroundStyle(.secondary)
        case let .fehler(t): Text(t).foregroundStyle(.red)
        }
    }
}
