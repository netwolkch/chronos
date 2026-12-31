// ProjekteAnsicht.swift – Tagesübersicht nach Projekt: Vorschlag der KI, Zuweisen von Hand, Gemerktes
// Kontext: Benutzerkontext, UI. PROTOTYP, nur Mac. Rechnen, Regeln und Ablauf liegen im Kern (Projekte, KIProjekte).
// Gesendet wird nur auf Klick. Vorschläge der KI bleiben im Arbeitsspeicher wie Gespräche (Design Q9), Zuordnungen
// von Hand stehen in projekte.json. Ohne KI rechnet die Ansicht allein mit dem Gemerkten.

import ChronosKern
import SwiftUI

@MainActor
final class ProjektModell: ObservableObject {
    static let shared = ProjektModell()

    struct Lauf {
        enum Zustand: Equatable { case laeuft, fertig, fehler(String) }
        /// Stand beim Klick: Nur zu diesen Abschnitten passt der Vorschlag. Bis ein neuer da ist, bleibt der frühere.
        var abschnitte: [Tagesabschnitt]
        var zeit = Date()
        var zustand = Zustand.laeuft
        var vorschlag = Projektvorschlag()
        var gesendet: [KIGesendet] = []
    }

    @Published var nachProjekt = false
    @Published private(set) var regeln: [Projektregel] = []
    @Published private(set) var fehler: String?
    @Published private(set) var laeufe: [String: Lauf] = [:]
    /// Was nicht an die KI geht, zum Kennzeichnen in der Liste.
    @Published private(set) var sperre = KISperre()
    private var aufgaben: [String: Task<Void, Never>] = [:]
    /// Letzter gelungener Lauf, für «Abbrechen».
    private var gelungen: [String: Lauf] = [:]
    private let speicher = ProjektSpeicher(ablage: Daten.shared.ablage)

    func laden() {
        ausfuehren { try $0.lesen() }
        sperre = (try? KISperre.laden(ki: KIModell.shared.k, ablage: Daten.shared.ablage)) ?? sperre
    }
    func setzen(_ r: Projektregel) { ausfuehren { try $0.setzen(r) } }
    func entfernen(_ r: Projektregel) { ausfuehren { try $0.entfernen(r.id) } }

    private func ausfuehren(_ block: (ProjektSpeicher) throws -> [Projektregel]) {
        do { regeln = try block(speicher); fehler = nil } catch {
            fehler = L("Zuordnungen nicht lesbar oder nicht speicherbar: \(error.localizedDescription)", "Assignments could not be read or saved: \(error.localizedDescription)")
        }
    }

    static func tagText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
    static func schluessel(_ m: ZeitleisteModell) -> String { tagText(m.tag) + "|" + (m.bildschirm?.displayID ?? "") }

    // MARK: KI

    func zusammenfassen(_ m: ZeitleisteModell) {
        let k = Self.schluessel(m), tag = Self.tagText(m.tag), von = m.tagVon, bis = m.tagBis
        guard laeufe[k]?.zustand != .laeuft else { return }
        let abschnitte = Tagesabschnitt.bilden(m.frames)
        let lauf = Lauf(abschnitte: gelungen[k]?.abschnitte ?? abschnitte, vorschlag: gelungen[k]?.vorschlag ?? Projektvorschlag())
        let start = lauf.zeit
        laeufe[k] = lauf
        laden()
        let regeln = regeln
        aufgaben[k] = Task {
            do {
                let ablage = Daten.shared.ablage
                let sperre = try KISperre.laden(ki: KIModell.shared.k, ablage: ablage)
                let tuer = try await KIModell.shared.tuer()
                let w = try KIWerkzeuge(ablage: ablage)
                w.eingrenzen(von: von, bis: bis, sperre: sperre)
                try Task.checkCancellation()
                let v = try await KIProjekte.zuordnen(abschnitte, tag: tag, regeln: regeln,
                                                      sprache: Sprache.aktuell == .deutsch ? "Deutsch in Schweizer Rechtschreibung (ss statt ß)" : "Englisch",
                                                      tuer: tuer, werkzeuge: w) { e in
                    if case let .gesendet(g) = e { Task { @MainActor in self.aendern(k, start) { if !$0.gesendet.contains(g) { $0.gesendet.append(g) } } } }
                }
                aendern(k, start) { $0.abschnitte = abschnitte; $0.vorschlag = v; $0.zustand = .fertig }
                if let l = laeufe[k], l.zeit == start { gelungen[k] = l }
            } catch {
                if Task.isCancelled { return }
                aendern(k, start) { $0.zustand = .fehler(KIModell.text(error)) }
            }
        }
    }

    /// Ein verworfener oder neu gestarteter Lauf darf den aktuellen nicht überschreiben.
    private func aendern(_ k: String, _ start: Date, _ tun: (inout Lauf) -> Void) {
        guard var l = laeufe[k], l.zeit == start else { return }
        tun(&l)
        laeufe[k] = l
    }

    func stoppen(_ m: ZeitleisteModell) {
        let k = Self.schluessel(m)
        aufgaben[k]?.cancel()
        laeufe[k] = gelungen[k]
    }

    /// Alle Vorschläge vergessen, laufende abbrechen. Gemerkte Zuordnungen bleiben.
    func verwerfen() {
        aufgaben.values.forEach { $0.cancel() }
        aufgaben = [:]
        laeufe = [:]
        gelungen = [:]
    }
}

struct ProjekteAnsicht: View {
    @ObservedObject var m: ZeitleisteModell
    @ObservedObject private var p = ProjektModell.shared
    @ObservedObject private var ki = KIModell.shared
    @StateObject private var offen = Lokal<Set<String>>([Self.offenID])
    @StateObject private var seite: Lokal<Seite>
    @StateObject private var kopiert = Lokal<Bool>(false)

    enum Seite: Equatable { case liste, zuweisen(Projekttag.Fenster), gemerkt, gesendet }
    static let offenID = "\u{1}offen"

    init(m: ZeitleisteModell, seite: Seite = .liste) {
        self.m = m
        _seite = StateObject(wrappedValue: Lokal(seite))
    }

    var lauf: ProjektModell.Lauf? { p.laeufe[ProjektModell.schluessel(m)] }
    var tag: Projekttag {
        Projekttag(abschnitte: lauf?.abschnitte ?? Tagesabschnitt.bilden(m.frames), tag: ProjektModell.tagText(m.tag), regeln: p.regeln, vorschlag: lauf?.vorschlag ?? Projektvorschlag())
    }

    var body: some View {
        let t = tag
        VStack(alignment: .leading, spacing: 0) {
            if let f = p.fehler { hinweis(f).padding(.horizontal, 14).padding(.top, 10) }
            switch seite.v {
            case .liste: liste(t)
            case let .zuweisen(f): Zuweisen(m: m, fenster: f, namen: namen(t)) { seite.v = .liste }
            case .gemerkt: gemerkt
            case .gesendet: gesendet
            }
        }
        .onAppear { p.laden() }
    }

    /// Bekannte Namen für das Menü: Gemerktes und was die KI heute genannt hat.
    func namen(_ t: Projekttag) -> [String] {
        var gesehen = Set<String>()
        return (p.regeln.projektnamen + t.projekte.map(\.name)).filter { gesehen.insert(Projekttag.schluessel($0)).inserted }
    }

    func hinweis(_ t: String) -> some View {
        Label { Text(t).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
        }
        .font(.callout)
    }

    // MARK: Liste

    @ViewBuilder func liste(_ t: Projekttag) -> some View {
        if ki.k.bereit { kiZeile.padding(.horizontal, 14).padding(.vertical, 10); Divider() }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                let laengste = max(t.offenSekunden, t.projekte.first?.sekunden ?? 1)
                ForEach(t.projekte) { gruppe($0.id, $0.name, $0.taetigkeit, $0.sekunden, $0.fenster, Farben.app($0.id), laengste) }
                if !t.offen.isEmpty {
                    gruppe(Self.offenID, L("Nicht zugeordnet", "Unassigned"), nil, t.offenSekunden, t.offen, Color.secondary.opacity(0.5), laengste)
                }
            }
            .padding(.vertical, 8)
        }
        Divider()
        HStack(spacing: 14) {
            Button(kopiert.v ? L("Kopiert", "Copied") : L("Kopieren", "Copy")) {
                BildAktionen.text(t.text(titel: Format.tag(m.tag)))
                kopiert.v = true
            }
            Spacer()
            Group {
                if lauf?.gesendet.isEmpty == false { Button(L("Gesendeter Text", "Sent Text")) { seite.v = .gesendet } }
                if !p.regeln.isEmpty { Button(L("Gemerkt (\(p.regeln.count))", "Remembered (\(p.regeln.count))")) { seite.v = .gemerkt } }
            }
            .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    @ViewBuilder var kiZeile: some View {
        switch lauf?.zustand {
        case .laeuft:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(lauf?.gesendet.isEmpty == false ? L("Ordnet zu …", "Assigning …") : L("Überlegt …", "Thinking …")).foregroundStyle(.secondary)
                Spacer()
                Button(L("Abbrechen", "Stop")) { p.stoppen(m) }
            }
            .font(.callout)
        case let .fehler(f):
            VStack(alignment: .leading, spacing: 8) {
                hinweis(f)
                Button(L("Nochmals versuchen", "Try Again")) { p.zusammenfassen(m) }.buttonStyle(ChipStil())
            }
        case .fertig:
            HStack {
                Text(L("Vorschlag von \(ki.k.dienstName), Stand \(Format.zeit(lauf!.zeit.timeIntervalSince1970, mitDatum: false)). Zeiten von Chronos.", "Suggested by \(ki.k.dienstName) at \(Format.zeit(lauf!.zeit.timeIntervalSince1970, mitDatum: false)). Times by Chronos."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L("Neu", "Redo")) { p.zusammenfassen(m) }.help(L("Nochmals mit KI zusammenfassen", "Summarize with AI again"))
            }
        case nil:
            VStack(alignment: .leading, spacing: 7) {
                Button { p.zusammenfassen(m) } label: { Label(L("Mit KI zusammenfassen", "Summarize with AI"), systemImage: "sparkles") }
                    .buttonStyle(.borderedProminent).disabled(m.frames.isEmpty)
                Text(L("Fenstertitel, Textauszüge und deine Projektnamen gehen an \(ki.k.dienstName), nie Bilder.", "Window titles, text excerpts and your project names go to \(ki.k.dienstName), never images."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder func gruppe(_ id: String, _ name: String, _ taetigkeit: String?, _ sekunden: Double, _ fenster: [Projekttag.Fenster], _ farbe: Color, _ laengste: Double) -> some View {
        let auf = offen.v.contains(id)
        Button { if auf { offen.v.remove(id) } else { offen.v.insert(id) } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(auf ? 90 : 0))
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(name).fontWeight(.medium).lineLimit(1)
                        Spacer()
                        Text(Tagesuebersicht.dauer(sekunden)).monospacedDigit()
                    }
                    GeometryReader { g in
                        Capsule().fill(farbe).frame(width: max(3, g.size.width * sekunden / max(1, laengste)))
                    }
                    .frame(height: 5)
                    if let taetigkeit { Text(taetigkeit).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name), \(Tagesuebersicht.dauer(sekunden))\(taetigkeit.map { ", \($0)" } ?? "")")
        .accessibilityHint(auf ? L("Fenster ausblenden", "Hide windows") : L("Fenster anzeigen", "Show windows"))
        if auf {
            VStack(spacing: 5) { ForEach(fenster) { zeile($0) } }
                .padding(.leading, 36).padding(.trailing, 14).padding(.bottom, 8)
        }
    }

    func zeile(_ f: Projekttag.Fenster) -> some View {
        let a = f.laengster, titel = a.titel.isEmpty ? (a.appName ?? "–") : a.titel
        return HStack(spacing: 7) {
            Button { m.springen(zu: a.zeit, displayID: a.displayID) } label: {
                HStack(spacing: 7) {
                    Image(nsImage: AppSymbole.symbol(a.bundleID)).resizable().frame(width: 16, height: 16).accessibilityHidden(true)
                    Text(titel).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(L("\(titel)\nIn der Zeitleiste zeigen", "\(titel)\nShow in timeline"))
            if ki.k.bereit, p.sperre.gilt(bundleID: a.bundleID, titel: a.titel) {
                Image(systemName: "lock").help(L("Geht nicht an die KI", "Not sent to the AI")).accessibilityLabel(L("Geht nicht an die KI", "Not sent to the AI"))
            }
            Text(Tagesuebersicht.dauer(f.sekunden)).monospacedDigit().fixedSize()
            Button { seite.v = .zuweisen(f) } label: { Image(systemName: f.regel == nil ? "tag" : "tag.fill") }
                .buttonStyle(.borderless)
                .help(f.regel == nil ? L("Projekt zuweisen", "Assign project") : L("Von Hand zugewiesen, ändern", "Assigned by hand, change"))
                .accessibilityLabel(L("Projekt zuweisen", "Assign project"))
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    // MARK: Gemerktes

    func kopf(_ t: String) -> some View {
        HStack(spacing: 8) {
            Button { seite.v = .liste } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless)
                .help(L("Zurück", "Back")).accessibilityLabel(L("Zurück", "Back"))
            Text(t).fontWeight(.medium)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    @ViewBuilder var gemerkt: some View {
        kopf(L("Gemerkte Zuordnungen", "Remembered Assignments"))
        Divider()
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(p.regeln.sorted { $0.erstellt > $1.erstellt }) { r in
                    HStack(spacing: 10) {
                        Image(nsImage: AppSymbole.symbol(r.bundleID)).resizable().frame(width: 22, height: 22).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.projekt).fontWeight(.medium).lineLimit(1)
                            Text(beschreibung(r)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Button { p.entfernen(r) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .help(L("Zuordnung löschen", "Delete assignment")).accessibilityLabel(L("Zuordnung löschen", "Delete assignment"))
                    }
                }
            }
            .padding(14)
        }
        Divider()
        Text(L("Liegt nur auf diesem Mac und bleibt, bis du es löschst, auch wenn die Aufnahmen schon weg sind.", "Stored only on this Mac and kept until you delete it, even after the recordings are gone."))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.vertical, 9)
    }

    func beschreibung(_ r: Projektregel) -> String {
        let app = r.appName ?? r.bundleID ?? "–"
        if let t = r.tag { return L("Nur am \(t): \(app), «\(r.titel)»", "Only on \(t): \(app), “\(r.titel)”") }
        return r.titel.isEmpty ? L("\(app), alle Fenster", "\(app), all windows") : L("\(app), Titel enthält «\(r.titel)»", "\(app), title contains “\(r.titel)”")
    }

    // MARK: Gesendetes

    @ViewBuilder var gesendet: some View {
        kopf(L("Gesendeter Text", "Sent Text"))
        Divider()
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Dazu ging die Anleitung für die KI hinaus.", "The instructions for the AI were sent as well.")).font(.caption).foregroundStyle(.secondary)
                ForEach(lauf?.gesendet ?? []) { g in
                    Text(g.taetigkeit).font(.caption.weight(.semibold))
                    Text(g.text).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(14)
        }
    }
}

/// Ein Fenster einem Projekt zuweisen, für diesen Tag oder auch für künftige.
struct Zuweisen: View {
    @ObservedObject var m: ZeitleisteModell
    @ObservedObject private var p = ProjektModell.shared
    let fenster: Projekttag.Fenster
    let namen: [String]
    var schliessen: () -> Void
    @StateObject private var projekt: Lokal<String>
    @StateObject private var merken: Lokal<Bool>
    @StateObject private var titel: Lokal<String>
    @FocusState private var fokus: Bool

    init(m: ZeitleisteModell, fenster: Projekttag.Fenster, namen: [String], schliessen: @escaping () -> Void) {
        self.m = m; self.fenster = fenster; self.namen = namen; self.schliessen = schliessen
        _projekt = StateObject(wrappedValue: Lokal(fenster.regel?.projekt ?? ""))
        _merken = StateObject(wrappedValue: Lokal(fenster.regel?.tag == nil))
        _titel = StateObject(wrappedValue: Lokal(fenster.regel?.titel ?? fenster.laengster.titel))
    }

    var a: Tagesabschnitt { fenster.laengster }
    var regel: Projektregel {
        merken.v ? Projektregel(projekt: projekt.v, fuer: a, titel: titel.v) : Projektregel(projekt: projekt.v, fuer: a, titel: a.titel, tag: ProjektModell.tagText(m.tag))
    }
    var passt: Bool { regel.gilt(a, tag: ProjektModell.tagText(m.tag)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: AppSymbole.symbol(a.bundleID)).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.titel.isEmpty ? (a.appName ?? "–") : a.titel).fontWeight(.medium).lineLimit(2)
                    Text("\(a.appName ?? "–") · \(Tagesuebersicht.dauer(fenster.sekunden))").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                TextField(L("Projekt", "Project"), text: $projekt.v, prompt: Text(L("Kunde oder Projekt", "Client or project")))
                    .textFieldStyle(.roundedBorder).focused($fokus).onSubmit(sichern)
                if !namen.isEmpty {
                    Menu(L("Wählen", "Choose")) { ForEach(namen, id: \.self) { n in Button(n) { projekt.v = n } } }.fixedSize()
                }
            }
            Toggle(L("Für andere Tage merken", "Remember for other days"), isOn: $merken.v)
            if merken.v {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("Gilt in \(a.appName ?? "–"), wenn der Fenstertitel das enthält:", "Applies in \(a.appName ?? "–") when the window title contains:")).font(.callout)
                    TextField(L("Teil des Fenstertitels", "Part of the window title"), text: $titel.v, prompt: Text(L("leer: alle Fenster dieser App", "empty: all windows of this app")))
                        .textFieldStyle(.roundedBorder).onSubmit(sichern)
                    Text(passt ? L("Kürze den Titel auf das, was gleich bleibt, zum Beispiel den Kundennamen. Gilt auch für frühere Tage.", "Shorten the title to what stays the same, for example the client name. Also applies to earlier days.")
                               : L("Das kommt im Titel dieses Fensters nicht vor.", "This does not occur in this window's title."))
                        .font(.caption).foregroundStyle(passt ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            HStack {
                if let r = fenster.regel {
                    Button(L("Zuordnung löschen", "Delete Assignment"), role: .destructive) { p.entfernen(r); if p.fehler == nil { schliessen() } }
                }
                Spacer()
                Button(L("Abbrechen", "Cancel"), action: schliessen)
                Button(L("Zuweisen", "Assign"), action: sichern).buttonStyle(.borderedProminent).disabled(!bereit)
            }
        }
        .padding(14)
        .onAppear { fokus = true }
    }

    var bereit: Bool { !projekt.v.trimmingCharacters(in: .whitespaces).isEmpty && passt }

    func sichern() {
        guard bereit else { return }
        let alt = fenster.regel
        p.setzen(regel)
        guard p.fehler == nil else { return }
        // Beim Ändern ersetzt die neue Zuordnung die alte, auch mit anderem Titelteil
        if let alt, p.regeln.contains(where: { $0.id == alt.id }) { p.entfernen(alt) }
        schliessen()
    }
}
