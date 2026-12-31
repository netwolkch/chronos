// Einstellungen.swift – Bereiche Allgemein, Ausnahmen, Speicher, Status, Erweitert (Design Q12); KI: KIEinstellungen.swift
// Kontext: Benutzerkontext, UI. Schreibt einstellungen.json; die Aufnahme lädt sie im nächsten Takt neu
// (Ausnahmen, Intervall, Retention sofort; Schwelle, Heartbeat, Segmentlänge, OCR erst nach Neustart).

import AppKit
import ChronosKern
import ServiceManagement
import SwiftUI

@MainActor
final class EinstellungenModell: ObservableObject {
    @Published var k: Konfiguration
    @Published var gespeichert: Konfiguration
    @Published var meldung: String?
    @Published var status: Statusbericht?
    @Published var messung: Messbericht?
    @Published var lage: Lagebild?
    @Published var aufraeumenText: String?
    @Published var aufraeumenLaeuft = false
    @Published var anmeldungStatus: String = ""
    @Published var anmeldungAktiv = false
    @Published var anmeldungPrueft = false

    let daten = Daten.shared

    /// einstellungen.json war beim Laden nicht lesbar. Dann wird nicht gespeichert, sonst überschreibt der
    /// angezeigte Standard die eigenen Ausnahmen.
    private var unlesbar = false

    init() {
        let k = Daten.shared.konfig()
        self.k = k
        gespeichert = k
        unlesbar = (try? Daten.shared.konfigLaden()) == nil
        if unlesbar { meldung = Self.unlesbarText }
        anmeldungAktualisieren()
    }

    static var unlesbarText: String {
        L("einstellungen.json ist nicht lesbar. Angezeigt wird der Standard, gespeichert wird nichts. Korrigiere oder lösche die Datei und öffne die Einstellungen neu.",
          "einstellungen.json cannot be read. Defaults are shown and nothing is saved. Fix or delete the file and reopen the settings.")
    }

    var geaendert: Bool { k != gespeichert }

    func neuLaden() {
        k = daten.konfig()
        gespeichert = k
        unlesbar = (try? daten.konfigLaden()) == nil
        if unlesbar { meldung = Self.unlesbarText }
    }

    func speichern() {
        guard !unlesbar else { meldung = Self.unlesbarText; return }
        do {
            try daten.speichern(k)
            gespeichert = k
            meldung = L("Gespeichert.", "Saved.")
        } catch { meldung = L("Nicht gespeichert: \(error.localizedDescription)", "Not saved: \(error.localizedDescription)") }
    }

    func anmeldungAktualisieren() {
        guard Anmeldung.imBundle else {
            anmeldungStatus = L("Nur in der installierten Chronos.app verfügbar", "Only available in the installed Chronos.app")
            anmeldungAktiv = false
            return
        }
        let a = Anmeldung.agent.status
        anmeldungAktiv = a == .enabled
        anmeldungStatus = L("Aufnahme: \(Anmeldung.text(a)) · Menüleiste: \(Anmeldung.text(Anmeldung.app.status))", "Recording: \(Anmeldung.text(a)) · Menu bar: \(Anmeldung.text(Anmeldung.app.status))")
    }

    /// Fertige Texte im Modell sind noch in der alten Sprache.
    func spracheGeaendert() {
        meldung = nil
        aufraeumenText = nil
        anmeldungAktualisieren()
        statusLaden()
    }

    func anmeldungSetzen(_ an: Bool) {
        do {
            if an { try Anmeldung.einschalten() } else { try Anmeldung.ausschalten() }
        } catch { meldung = L("Anmeldeobjekte: \(error.localizedDescription)", "Login items: \(error.localizedDescription)") }
        anmeldungAktualisieren()
        guard an, anmeldungAktiv, !anmeldungPrueft else { return }
        anmeldungPrueft = true
        Task {
            if let f = await Anmeldung.startSichern() { meldung = L("Anmeldeobjekte: \(f)", "Login items: \(f)") }
            anmeldungPrueft = false
            anmeldungAktualisieren()
        }
    }

    func statusLaden() {
        let ablage = daten.ablage
        Task {
            let (s, mb) = await Task.detached(priority: .utility) {
                (try? Berichte.status(ablage: ablage), try? Berichte.messung(ablage: ablage, tage: 7))
            }.value
            status = s
            messung = mb
            lage = Lagebild.lesen(ablage, erwartet: Anmeldung.aufnahmeErwartet).0
        }
    }

    func aufraeumen(trocken: Bool) {
        aufraeumenLaeuft = true
        aufraeumenText = nil
        let ablage = daten.ablage
        let a = Auftrag(art: .aufraeumen, trocken: trocken)
        Task {
            let text: String = await Task.detached(priority: .utility) {
                guard Auftraege.aufnahmeLaeuft(ablage) else {
                    return L("Die Aufnahme läuft nicht (oder ist eine ältere Version). Aufräumen läuft über die Aufnahme, weil sie die Datenbank schreibt.", "The recording is not running (or is an older version). Cleanup runs through the recording because it writes the database.")
                }
                do { try Auftraege.einreichen(ablage, a) } catch { return L("Auftrag nicht schreibbar: \(error.localizedDescription)", "Could not write the job: \(error.localizedDescription)") }
                guard let e = Auftraege.abwarten(ablage, id: a.id, timeout: 120) else {
                    return L("Die Aufnahme hat nicht innert 2 Minuten geantwortet.", "The recording did not respond within 2 minutes.")
                }
                guard e.ok, let b = e.bericht else { return e.meldung ?? L("Fehlgeschlagen", "Failed") }
                if b.segmente == 0 { return trocken ? L("Es gibt nichts aufzuräumen.", "There is nothing to clean up.") : L("Nichts gelöscht, alles innerhalb der Grenzen.", "Nothing deleted, everything is within the limits.") }
                let was = trocken ? L("Würde löschen", "Would delete") : L("Gelöscht", "Deleted")
                let menge = L("\(b.segmente) Segmente", "\(b.segmente) segments")
                return "\(was): \(menge), \(Format.zahl(Int64(b.frames))) \(L("Frames", "frames")), \(formatBytes(b.bytesVideo))\(b.wegenDeckel ? L(" (Speicherdeckel)", " (storage limit)") : "")"
            }.value
            aufraeumenText = text
            aufraeumenLaeuft = false
            statusLaden()
        }
    }
}

enum Bereich: String, CaseIterable, Identifiable {
    case allgemein, ausnahmen, ki, speicher, status, erweitert
    var id: String { rawValue }
    var titel: String {
        switch self {
        case .allgemein: return L("Allgemein", "General")
        case .ausnahmen: return L("Ausnahmen", "Exclusions")
        case .ki: return L("KI", "AI")
        case .speicher: return L("Speicher", "Storage")
        case .status: return "Status"
        case .erweitert: return L("Erweitert", "Advanced")
        }
    }
    var symbol: String {
        switch self {
        case .allgemein: return "gearshape"
        case .ausnahmen: return "eye.slash"
        case .ki: return "sparkles"
        case .speicher: return "internaldrive"
        case .status: return "waveform.path.ecg"
        case .erweitert: return "slider.horizontal.3"
        }
    }
}

/// Seitenleiste mit Bereichen, wie in den Systemeinstellungen.
struct EinstellungenAnsicht: View {
    @StateObject var m = EinstellungenModell()
    @StateObject private var bereich: Lokal<Bereich?>
    @ObservedObject private var sprachwahl = Sprachwahl.shared
    var einrichtungOeffnen: () -> Void

    init(bereich: Bereich = .allgemein, einrichtungOeffnen: @escaping () -> Void = {}) {
        _bereich = StateObject(wrappedValue: Lokal(bereich))
        self.einrichtungOeffnen = einrichtungOeffnen
    }

    var body: some View {
        NavigationSplitView {
            List(Bereich.allCases, selection: $bereich.v) { b in Label(b.titel, systemImage: b.symbol).tag(b) }
                .navigationSplitViewColumnWidth(190)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch bereich.v ?? .allgemein {
                case .allgemein: Allgemein(m: m, einrichtungOeffnen: einrichtungOeffnen)
                case .ausnahmen: Ausnahmen(m: m)
                case .ki: KIEinstellungen(ki: .shared)
                case .speicher: Speicher(m: m)
                case .status: StatusBereich(m: m)
                case .erweitert: Erweitert(m: m)
                }
            }
            .navigationTitle((bereich.v ?? .allgemein).titel)
        }
        .frame(minWidth: 760, minHeight: 520)
        .tint(Farben.beere)
        .sprachig(sprachwahl.sprache) // Modell und Bereich bleiben, auch ungespeicherte Änderungen
        .onChange(of: sprachwahl.sprache) { _, _ in m.spracheGeaendert() }
        .onAppear { m.neuLaden(); m.statusLaden() }
    }
}

// MARK: Allgemein

struct Allgemein: View {
    @ObservedObject var m: EinstellungenModell
    @ObservedObject private var sprachwahl = Sprachwahl.shared
    @ObservedObject private var ki = KIModell.shared
    var einrichtungOeffnen: () -> Void

    var body: some View {
        Form {
            Section {
                Toggle(L("Chronos bei der Anmeldung starten", "Start Chronos at login"), isOn: Binding(get: { m.anmeldungAktiv }, set: { m.anmeldungSetzen($0) }))
                    .disabled(!Anmeldung.imBundle || m.anmeldungPrueft)
                Text(m.anmeldungPrueft ? L("Prüft, ob die Aufnahme startet …", "Checking that the recording starts …") : m.anmeldungStatus)
                    .font(.caption).foregroundStyle(.secondary)
                if Anmeldung.imBundle && Anmeldung.agent.status == .requiresApproval {
                    Button(L("Anmeldeobjekte öffnen …", "Open Login Items …")) { SMAppService.openSystemSettingsLoginItems() }
                }
            } footer: {
                Text(L("Startet die Aufnahme im Hintergrund und das Symbol in der Menüleiste. Beides erscheint unter Systemeinstellungen › Allgemein › Anmeldeobjekte.", "Starts the recording in the background and the icon in the menu bar. Both appear in System Settings › General › Login Items & Extensions."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker(L("Sprache", "Language"), selection: Binding(get: { sprachwahl.wahl }, set: { sprachwahl.setzen($0) })) {
                    ForEach(Sprachwahl.Wahl.allCases) { Text($0.titel).tag($0) }
                }
            } footer: {
                Text(L("Gilt sofort. Dialoge von macOS (z. B. Sichern) wechseln nach einem Neustart von Chronos.", "Applies immediately. macOS dialogs (e.g. Save) switch after restarting Chronos."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            UpdateAbschnitt()
            Section(L("Tastenkürzel", "Keyboard Shortcuts")) {
                LabeledContent(L("Suche", "Search")) { KuerzelRekorder(art: .suche) }
                LabeledContent(L("Zeitleiste", "Timeline")) { KuerzelRekorder(art: .zeitleiste) }
                if ki.k.bereit { LabeledContent(Ansicht.fragen.titel) { KuerzelRekorder(art: .fragen) } }
                ForEach(Tastenregistrierung.shared.fehler, id: \.self) { Text($0).foregroundStyle(.red).font(.caption) }
            }
            Section {
                Button(L("Einrichtung öffnen …", "Open Setup …"), action: einrichtungOeffnen)
            } footer: {
                Text(L("Prüft FileVault, Freigabe Bildschirmaufnahme, Start bei Anmeldung und Mitteilungen.", "Checks FileVault, screen recording permission, start at login and notifications."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let t = m.meldung { Text(t).font(.caption).foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
        .onAppear { m.anmeldungAktualisieren() }
    }
}

// MARK: Ausnahmen

struct Ausnahmen: View {
    @ObservedObject var m: EinstellungenModell

    var body: some View {
        Form {
            Section {
                AppListe(apps: $m.k.excludedBundleIDs, fest: ["ch.netwolk.chronos"], prompt: L("Ausschliessen", "Exclude"))
            } header: { Text(L("Ausgeschlossene Apps", "Excluded Apps")) } footer: {
                Text(L("Fenster dieser Apps werden schon beim Screenshot aus dem Bild entfernt. Ist eine davon im Vordergrund, wird der Bildschirm ausgelassen.", "Windows of these apps are removed from the image when the screenshot is taken. If one of them is in front, that display is skipped."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                TitelListe(titel: $m.k.excludedWindowTitles)
            } header: { Text(L("Private Fenster", "Private Windows")) } footer: {
                Text(L("Fenster mit diesen Wörtern im Titel werden ausgeblendet (Gross- und Kleinschreibung egal).", "Windows with these words in the title are hidden (not case-sensitive)."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Speichernzeile(m: m, hinweis: L("Wirkt in der laufenden Aufnahme nach wenigen Sekunden.", "Takes effect in the running recording within a few seconds."))
        }
        .formStyle(.grouped)
    }
}

/// Liste von Apps mit Plus und Minus (Ausnahmen und „Nicht für KI“).
struct AppListe: View {
    @Binding var apps: [String]
    /// Lassen sich nicht entfernen.
    var fest: Set<String> = []
    var prompt: String
    var hoehe: CGFloat = 150
    @StateObject private var auswahl = Lokal<Set<String>>([])

    var body: some View {
        List(selection: $auswahl.v) {
            ForEach(apps, id: \.self) { b in
                HStack {
                    Image(nsImage: AppSymbole.symbol(b)).resizable().frame(width: 18, height: 18)
                    Text(AppSymbole.name(b))
                    Spacer()
                    Text(b).font(.caption).foregroundStyle(.tertiary)
                }
                .tag(b)
            }
        }
        .frame(minHeight: hoehe)
        HStack {
            Button { waehlen() } label: { Image(systemName: "plus") }.help(L("App hinzufügen", "Add app"))
            Button {
                apps.removeAll { auswahl.v.contains($0) && !fest.contains($0) }
                auswahl.v = []
            } label: { Image(systemName: "minus") }.disabled(auswahl.v.isEmpty).help(L("Ausgewählte entfernen", "Remove selected"))
            Spacer()
        }
        .buttonStyle(.borderless)
    }

    func waehlen() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowsMultipleSelection = true
        p.prompt = prompt
        guard p.runModal() == .OK else { return }
        for url in p.urls {
            if let b = Bundle(url: url)?.bundleIdentifier, !apps.contains(b) { apps.append(b) }
        }
    }
}

/// Liste von Wörtern, die in Fenstertiteln vorkommen (Ausnahmen und „Nicht für KI“).
struct TitelListe: View {
    @Binding var titel: [String]
    @StateObject private var auswahl = Lokal<Set<String>>([])
    @StateObject private var neu = Lokal<String>("")

    var body: some View {
        List(selection: $auswahl.v) {
            ForEach(titel, id: \.self) { Text($0).tag($0) }
        }
        .frame(minHeight: 90)
        HStack {
            TextField(L("Titel enthält …", "Title contains …"), text: $neu.v).onSubmit(hinzufuegen)
            Button(L("Hinzufügen", "Add"), action: hinzufuegen).disabled(neu.v.trimmingCharacters(in: .whitespaces).isEmpty)
            Button { titel.removeAll { auswahl.v.contains($0) }; auswahl.v = [] } label: { Image(systemName: "minus") }
                .disabled(auswahl.v.isEmpty).help(L("Ausgewählte entfernen", "Remove selected"))
        }
    }

    func hinzufuegen() {
        let t = neu.v.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !titel.contains(t) else { return }
        titel.append(t)
        neu.v = ""
    }
}

struct Speichernzeile: View {
    @ObservedObject var m: EinstellungenModell
    var hinweis: String

    var body: some View {
        HStack {
            Text(m.geaendert ? hinweis : (m.meldung ?? hinweis)).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(L("Zurücksetzen", "Revert")) { m.neuLaden() }.disabled(!m.geaendert)
            Button(L("Speichern", "Save")) { m.speichern() }.keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent).disabled(!m.geaendert)
        }
    }
}

// MARK: Speicher

struct Speicher: View {
    @ObservedObject var m: EinstellungenModell

    var body: some View {
        Form {
            Section(L("Aufbewahrung", "Retention")) {
                LabeledContent(L("Aufnahmen behalten", "Keep recordings for")) {
                    HStack {
                        TextField("", value: $m.k.retentionTage, format: .number).frame(width: 70).multilineTextAlignment(.trailing)
                        Stepper("", value: $m.k.retentionTage, in: 1...3650, step: 30).labelsHidden()
                        Text(L("Tage", "days"))
                    }
                }
                LabeledContent(L("Höchstens belegen", "Use at most")) {
                    HStack {
                        TextField("", value: $m.k.speicherDeckelGB, format: .number).frame(width: 70).multilineTextAlignment(.trailing)
                        Stepper("", value: $m.k.speicherDeckelGB, in: 5...4000, step: 10).labelsHidden()
                        Text("GB")
                    }
                }
                Text(L("Wird der Platz knapp, löscht Chronos die ältesten ganzen Tage zuerst, nie den heutigen. Aufgeräumt wird täglich ab 03:00 (bzw. beim nächsten Start).", "When space runs out, Chronos deletes the oldest full days first, never today. Cleanup runs daily from 03:00 (or at the next start)."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Belegt", "Used")) {
                if let s = m.status {
                    LabeledContent("Video", value: formatBytes(s.bytesVideo))
                    LabeledContent("Index", value: formatBytes(s.bytesIndex))
                    LabeledContent(L("Zeitraum", "Period"), value: s.erster.map { "\(Format.zeit($0)) \(L("bis", "to")) \(Format.zeit(s.letzter ?? $0))" } ?? "–")
                    LabeledContent(L("Ordner", "Folder")) {
                        Button(s.datenordner.replacingOccurrences(of: NSHomeDirectory(), with: "~")) {
                            NSWorkspace.shared.open(URL(fileURLWithPath: s.datenordner))
                        }.buttonStyle(.link)
                    }
                } else { ProgressView().controlSize(.small) }
                HStack {
                    Button(L("Jetzt aufräumen", "Clean Up Now")) { m.aufraeumen(trocken: false) }.disabled(m.aufraeumenLaeuft || m.geaendert)
                    Button(L("Nur prüfen", "Check Only")) { m.aufraeumen(trocken: true) }.disabled(m.aufraeumenLaeuft || m.geaendert)
                    if m.aufraeumenLaeuft { ProgressView().controlSize(.small) }
                }
                if let t = m.aufraeumenText { Text(t).font(.caption).foregroundStyle(.secondary) }
                Text(L("Einzelne Zeitbereiche löschen geht bewusst nur im Terminal: chronos loeschen --letzte 15m", "Deleting a specific time range is deliberately only possible in Terminal: chronos loeschen --letzte 15m"))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Speichernzeile(m: m, hinweis: L("Grenzen gelten ab dem nächsten Aufräumen.", "Limits apply from the next cleanup."))
        }
        .formStyle(.grouped)
    }
}

// MARK: Status

struct StatusBereich: View {
    @ObservedObject var m: EinstellungenModell

    var body: some View {
        Form {
            Section(L("Aufnahme", "Recording")) {
                if let l = m.lage {
                    LabeledContent(L("Zustand", "State")) {
                        Text(l.text).foregroundStyle(l.art == .warnung ? .red : .primary)
                    }
                }
                if let s = m.status {
                    LabeledContent(L("Bildschirmaufnahme", "Screen recording"), value: s.berechtigungBildschirm.map { $0 ? L("freigegeben", "allowed") : L("nicht freigegeben", "not allowed") } ?? L("unbekannt", "unknown"))
                    if !s.bildschirme.isEmpty { LabeledContent(L("Bildschirme", "Displays"), value: s.bildschirme.joined(separator: ", ")) }
                    if let r = s.ramMB { LabeledContent(L("RAM der Aufnahme", "Recording RAM"), value: String(format: "%.0f MB", r)) }
                }
            }
            Section(L("Heute", "Today")) {
                if let s = m.status {
                    LabeledContent(L("Frames heute", "Frames today"), value: Format.zahl(s.framesHeute))
                    LabeledContent(L("Frames total", "Total frames"), value: Format.zahl(s.frames))
                    LabeledContent(L("Speicher belegt", "Storage used"), value: formatBytes(s.bytesVideo + s.bytesIndex))
                    LabeledContent(L("OCR-Rückstand", "OCR backlog"), value: "\(Format.zahl(s.ocrOffen)) \(L("Frames", "frames"))\(s.ocrFehler > 0 ? " · \(s.ocrFehler) \(L("Fehler", "errors"))" : "")")
                } else { ProgressView().controlSize(.small) }
            }
            Section(L("Letzte 7 Tage", "Last 7 Days")) {
                if let x = m.messung, x.aktiveMinuten > 0 {
                    LabeledContent(L("CPU Mittel / Max", "CPU average / max"), value: String(format: L("%.1f %% / %.0f %% eines Kerns", "%.1f%% / %.0f%% of one core"), x.cpuMittel, x.cpuMax))
                    LabeledContent(L("RAM Max", "RAM max"), value: String(format: "%.0f MB", x.ramMaxMB))
                    LabeledContent(L("Video pro Frame", "Video per frame"), value: String(format: "%.1f KB", x.kbProFrame))
                    LabeledContent(L("Frames pro aktive Stunde", "Frames per active hour"), value: String(format: "%.0f", x.framesProStunde))
                    LabeledContent(L("Hochrechnung", "Projection"), value: String(format: L("%.1f GB pro Monat", "%.1f GB per month"), x.hochrechnungMonatGB))
                } else { Text(L("Noch keine Messwerte.", "No measurements yet.")).foregroundStyle(.secondary) }
            }
            HStack {
                Spacer()
                Button(L("Aktualisieren", "Refresh")) { m.statusLaden() }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Erweitert

struct Erweitert: View {
    @ObservedObject var m: EinstellungenModell
    @StateObject private var neugestartet = Lokal<Bool>(false)

    var body: some View {
        Form {
            Section {
                zahl(L("Intervall am Netz", "Interval on power"), $m.k.intervallSekunden, "s", L("Sekunden zwischen zwei Screenshots", "Seconds between two screenshots"))
                zahl(L("Intervall im Akkubetrieb", "Interval on battery"), $m.k.intervallAkkuSekunden, "s", "")
                zahl(L("Änderungsschwelle", "Change threshold"), $m.k.changeThreshold, "", L("Anteil geänderter Bildpunkte im Hash (0.012 = 1,2 %). Kleiner: mehr Frames, Text früher gefunden.", "Share of changed pixels in the hash (0.012 = 1.2%). Lower: more frames, text found sooner."))
                zahl("Heartbeat", $m.k.heartbeatSekunden, "s", L("Spätestens so oft ein Frame, auch ohne Änderung", "At least one frame this often, even without changes"))
            } header: { Text(L("Aufnahme", "Recording")) }
            Section("Video") {
                LabeledContent(L("Zielbreite bei 16:9", "Target width at 16:9")) {
                    HStack {
                        TextField("", value: $m.k.zielBreite, format: .number.grouping(.never)).frame(width: 80).multilineTextAlignment(.trailing)
                        Text("px")
                    }
                }
                zahl(L("HEVC-Qualität", "HEVC quality"), $m.k.hevcQualitaet, "", L("0 bis 1, Standard 0.6", "0 to 1, default 0.6"))
            }
            Section(L("Texterkennung", "Text Recognition")) {
                Picker(L("Stufe", "Level"), selection: $m.k.ocrStufe) {
                    Text(L("Genau", "Accurate")).tag("genau")
                    Text(L("Schnell", "Fast")).tag("schnell")
                }
                LabeledContent(L("Warteschlange im Speicher", "Queue in memory")) {
                    HStack {
                        TextField("", value: $m.k.ocrWarteschlangeMax, format: .number).frame(width: 60).multilineTextAlignment(.trailing)
                        Text(L("Frames", "frames"))
                    }
                }
            }
            Section {
                HStack {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    Text(L("Neustart der Aufnahme nötig: Schwelle, Heartbeat und Texterkennung gelten erst danach.", "Restart required: threshold, heartbeat and text recognition only apply after restarting the recording."))
                        .font(.caption)
                    Spacer()
                    Button(neugestartet.v ? L("Neu gestartet", "Restarted") : L("Aufnahme neu starten", "Restart Recording")) {
                        Anmeldung.aufnahmeNeuStarten()
                        neugestartet.v = true
                    }
                    .disabled(m.geaendert)
                }
                Speichernzeile(m: m, hinweis: L("Was die Werte bewirken, steht in docs/technik.md.", "See docs/technik.md for what these values do."))
            }
        }
        .formStyle(.grouped)
    }

    func zahl(_ titel: String, _ wert: Binding<Double>, _ einheit: String, _ hilfe: String) -> some View {
        LabeledContent {
            HStack {
                TextField("", value: wert, format: .number.precision(.fractionLength(0...4))).frame(width: 80)
                    .multilineTextAlignment(.trailing)
                if !einheit.isEmpty { Text(einheit) }
            }
        } label: {
            Text(titel)
            if !hilfe.isEmpty { Text(hilfe).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
