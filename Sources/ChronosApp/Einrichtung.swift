// Einrichtung.swift – Einrichtungs-Dialog beim ersten Start (Design Q14), auch aus der Warnung erreichbar
// Kontext: Benutzerkontext, UI. Häkchen-Liste, die sich selbst prüft (alle 2 s):
//   1. FileVault (nur prüfen und warnen; `fdesetup status` braucht kein Admin)
//   2. LaunchAgent der Testwoche ersetzen (falls vorhanden)
//   3. Start bei Anmeldung (SMAppService: Aufnahme als LaunchAgent, Menüleiste als Anmeldeobjekt)
//   4. Freigabe Bildschirmaufnahme (gehört dem Aufnahme-Prozess „Chronos Aufnahme“)
//   5. Mitteilungen (für die Warnung, wenn die Aufnahme stoppt)
//   6. Tägliche Suche nach Updates (freiwillig, ab Werk aus)

import AppKit
import ChronosKern
import ServiceManagement
import SwiftUI
import UserNotifications

@MainActor
final class EinrichtungModell: ObservableObject {
    enum Stand: Equatable { case ok, offen, warnung, unbekannt }

    @Published var fileVault: Stand = .unbekannt
    @Published var alterAgent = false
    @Published var anmeldung: SMAppService.Status = .notRegistered
    @Published var anmeldungFehler: String?
    @Published var anmeldungPrueft = false
    @Published var bildschirm: Stand = .unbekannt
    @Published var bildschirmText = ""
    @Published var mitteilungen: Stand = .unbekannt
    private var timer: Timer?

    func starten() {
        pruefen()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in self?.pruefen() } }
    }

    func stoppen() { timer?.invalidate(); timer = nil }

    var alleOk: Bool { fileVault != .warnung && !alterAgent && anmeldung == .enabled && bildschirm == .ok }

    func pruefen() {
        alterAgent = Anmeldung.alterAgentVorhanden
        let vorher = anmeldung
        anmeldung = Anmeldung.imBundle ? Anmeldung.agent.status : .notFound
        // Erst jetzt in den Systemeinstellungen freigegeben: Die Aufnahme startet zum ersten Mal
        if vorher == .requiresApproval, anmeldung == .enabled { startSichern() }
        let ablage = Daten.shared.ablage
        let (lage, z) = Lagebild.lesen(ablage, erwartet: true)
        if let z, lage.warnung != .gestoppt {
            bildschirm = z.berechtigungBildschirm ? .ok : .offen
            bildschirmText = z.berechtigungBildschirm ? L("Freigegeben, die Aufnahme läuft.", "Permission granted, the recording is running.") : L("Noch nicht freigegeben.", "Permission not granted yet.")
        } else {
            bildschirm = .unbekannt
            bildschirmText = L("Wird geprüft, sobald die Aufnahme läuft.", "Will be checked once the recording is running.")
        }
        Task.detached(priority: .utility) {
            let fv = Self.fileVaultAn()
            await MainActor.run { self.fileVault = fv == nil ? .unbekannt : (fv! ? .ok : .warnung) }
        }
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().getNotificationSettings { s in
                let st: Stand = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional ? .ok
                    : s.authorizationStatus == .denied ? .warnung : .offen
                Task { @MainActor in self.mitteilungen = st }
            }
        }
    }

    nonisolated static func fileVaultAn() -> Bool? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/fdesetup")
        p.arguments = ["status"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let s = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        if s.contains("FileVault is On") { return true }
        if s.contains("FileVault is Off") { return false }
        return nil
    }

    func anmeldungEinschalten() {
        do { try Anmeldung.einschalten(); anmeldungFehler = nil } catch { anmeldungFehler = error.localizedDescription }
        pruefen()
        if anmeldung == .enabled { startSichern() }
    }

    func aufnahmeNeuStarten() {
        Anmeldung.aufnahmeNeuStarten()
        startSichern()
    }

    private func startSichern() {
        guard !anmeldungPrueft else { return }
        anmeldungPrueft = true
        Task {
            anmeldungFehler = await Anmeldung.startSichern()
            anmeldungPrueft = false
            pruefen()
        }
    }

    func mitteilungenErlauben() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            Task { @MainActor in self.pruefen() }
        }
    }
}

struct EinrichtungAnsicht: View {
    @StateObject var m = EinrichtungModell()
    @ObservedObject private var sprachwahl = Sprachwahl.shared
    @ObservedObject private var update = UpdateModell.shared
    var fertig: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: Symbol.appBild).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Chronos einrichten", "Set Up Chronos")).font(.title2.weight(.semibold))
                    Text(L("Chronos nimmt deinen Bildschirm lokal auf, damit du später wiederfindest, was du gesehen hast. Dafür braucht es ein paar Freigaben.", "Chronos records your screen locally so you can find again what you have seen. It needs a few permissions to do that."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    schritt(m.fileVault, "FileVault", m.fileVault == .warnung
                            ? L("FileVault ist aus. Screenshots und Text liegen im Klartext auf der Platte. Bitte in Systemeinstellungen › Datenschutz & Sicherheit einschalten.", "FileVault is off. Screenshots and text are stored unencrypted on disk. Please turn it on in System Settings › Privacy & Security.")
                            : L("Die Festplatte ist verschlüsselt. Screenshots und Text liegen im Klartext in deinem Benutzerordner.", "The disk is encrypted. Within your home folder, screenshots and text are stored as plain files.")) {
                        if m.fileVault == .warnung {
                            Button(L("Datenschutz & Sicherheit öffnen", "Open Privacy & Security")) {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?FileVault")!)
                            }
                        }
                    }
                    if m.alterAgent {
                        schritt(.offen, L("Aufnahme der Testwoche ersetzen", "Replace the Trial Week Recording"),
                                L("Der LaunchAgent aus Phase 1 (scripts/agent.sh) läuft noch. Er wird beendet und entfernt, die Daten bleiben.", "The LaunchAgent from phase 1 (scripts/agent.sh) is still running. It will be stopped and removed, your data stays.")) {
                            Button(L("Ersetzen", "Replace")) { Anmeldung.alterAgentEntfernen(); m.pruefen() }
                        }
                    }
                    schritt(m.anmeldung == .enabled ? .ok : .offen, L("Bei der Anmeldung starten", "Start at Login"),
                            m.anmeldung == .enabled ? L("Aufnahme und Menüleiste starten automatisch.", "The recording and the menu bar icon start automatically.")
                            : m.anmeldung == .requiresApproval ? L("macOS wartet auf deine Freigabe unter Allgemein › Anmeldeobjekte (Chronos einschalten).", "macOS is waiting for your approval in General › Login Items & Extensions (turn on Chronos).")
                            : Anmeldung.imBundle ? L("Startet die Aufnahme im Hintergrund und das Symbol in der Menüleiste.", "Starts the recording in the background and the icon in the menu bar.")
                            : L("Nur in der installierten Chronos.app möglich.", "Only possible in the installed Chronos.app.")) {
                        if m.anmeldung == .requiresApproval {
                            Button(L("Anmeldeobjekte öffnen", "Open Login Items")) { SMAppService.openSystemSettingsLoginItems() }
                        } else if m.anmeldung != .enabled {
                            Button(L("Einschalten", "Turn On")) { m.anmeldungEinschalten() }.disabled(m.alterAgent || !Anmeldung.imBundle)
                        }
                        if m.anmeldungPrueft { Text(L("Prüft, ob die Aufnahme startet …", "Checking that the recording starts …")).font(.caption).foregroundStyle(.secondary) }
                        if let f = m.anmeldungFehler { Text(f).font(.caption).foregroundStyle(.red) }
                    }
                    schritt(m.bildschirm, L("Bildschirmaufnahme freigeben", "Allow Screen Recording"),
                            L("\(m.bildschirmText) In Systemeinstellungen › Datenschutz & Sicherheit › Bildschirm- & Systemaudioaufnahme „Chronos Aufnahme“ einschalten, danach die Aufnahme neu starten. Chronos braucht keine Bedienungshilfen.", "\(m.bildschirmText) Turn on “Chronos Aufnahme” in System Settings › Privacy & Security › Screen & System Audio Recording, then restart the recording. Chronos does not need Accessibility access.")) {
                        if m.bildschirm != .ok {
                            HStack {
                                Button(L("Systemeinstellungen öffnen", "Open System Settings")) { Anmeldung.systemeinstellungenBildschirmaufnahme() }
                                Button(L("Aufnahme neu starten", "Restart Recording")) { m.aufnahmeNeuStarten() }.disabled(m.anmeldungPrueft)
                            }
                        }
                    }
                    schritt(m.mitteilungen, L("Mitteilungen", "Notifications"),
                            m.mitteilungen == .warnung ? L("Mitteilungen sind abgelehnt. Warnungen siehst du dann nur am Symbol in der Menüleiste. Einschalten unter Systemeinstellungen › Mitteilungen › Chronos.", "Notifications are denied. Warnings will only show on the menu bar icon. Turn them on in System Settings › Notifications › Chronos.")
                            : L("Damit Chronos einmal Bescheid gibt, wenn die Aufnahme stoppt (z. B. nach einem macOS-Update).", "Lets Chronos tell you once when the recording stops (e.g. after a macOS update).")) {
                        if m.mitteilungen == .offen { Button(L("Erlauben", "Allow")) { m.mitteilungenErlauben() } }
                        if m.mitteilungen == .warnung { Button(L("Systemeinstellungen öffnen", "Open System Settings")) { Anmeldung.systemeinstellungenMitteilungen() } }
                    }
                    schritt(update.automatisch ? .ok : .offen, L("Nach Updates suchen (freiwillig)", "Check for Updates (Optional)"),
                            L("Fragt einmal am Tag bei GitHub nach einer neuen Version. Aus deinen Aufnahmen wird nichts gesendet, installiert wird erst auf Klick.", "Asks GitHub for a new version once a day. Nothing from your recordings is sent, updates are only installed when you click.")) {
                        if !update.automatisch { Button(L("Einschalten", "Turn On")) { update.automatisch = true } }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            HStack {
                Text(m.alleOk ? L("Alles bereit.", "All set.") : L("Du kannst die Einrichtung jederzeit über das Menü wieder öffnen.", "You can reopen setup at any time from the menu."))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(m.alleOk ? L("Fertig", "Done") : L("Später", "Later")) { fertig() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
            .padding(16)
        }
        .frame(width: 560, height: 610)
        .tint(Farben.beere)
        .sprachig(sprachwahl.sprache)
        .onChange(of: sprachwahl.sprache) { _, _ in m.pruefen() }
        .onAppear { m.starten() }
        .onDisappear { m.stoppen() }
    }

    func schritt<Inhalt: View>(_ stand: EinrichtungModell.Stand, _ titel: String, _ text: String,
                               @ViewBuilder _ inhalt: () -> Inhalt) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                switch stand {
                case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .offen: Image(systemName: "circle").foregroundStyle(.secondary)
                case .warnung: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .unbekannt: Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                }
            }
            .font(.title3)
            VStack(alignment: .leading, spacing: 6) {
                Text(titel).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                inhalt()
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.quinary, in: .rect(cornerRadius: 14))
    }
}
