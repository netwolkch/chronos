// FragenAnsicht.swift – Gespräch mit der KI: links Fragen, Antworten und Belege, rechts der gewählte Beleg gross
// Kontext: Benutzerkontext, UI. Design docs/ki-integration-design.md. Sieht bewusst anders aus als die Suche (Feld
// unten, Name des Dienstes im Feld), weil ↩ hier etwas an den KI-Dienst schickt.
// Tastatur: ↩ sendet, ⌥↩ neue Zeile. Leeres Feld: ↑/↓ wandert durch die Belege, ↩ springt in die Zeitleiste.
// ⌘N neue Frage, ⌘. bricht ab.

import ChronosKern
import SwiftUI

struct FragenAnsicht: View {
    @ObservedObject var m: FragenModell
    var dienst: String
    var fokusZaehler: Int
    /// Höhe der durchsichtigen Titelleiste.
    var oben: CGFloat
    @FocusState private var feldFokus: Bool
    @StateObject private var eigenZeigen = Lokal<Bool>(false)

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                kopf
                if m.verlauf.isEmpty { leer } else { gespraech }
                eingabe
            }
            .padding(.top, oben)
            .background(Color(nsColor: .windowBackgroundColor))
            .ignoresSafeArea()
            .frame(minWidth: 380, idealWidth: 470, maxWidth: 680)
            FrameVorschau(m: m.vorschau, oben: oben, eingabetaste: m.text.isEmpty,
                         leerText: L("Belege zu den Antworten erscheinen hier", "Sources for the answers appear here"), zurZeitleiste: m.zurZeitleiste)
                .ignoresSafeArea()
                .frame(minWidth: 440, maxWidth: .infinity)
                .layoutPriority(1)
        }
        .onAppear { feldFokus = true }
        .onChange(of: fokusZaehler) { _, _ in feldFokus = true }
        .environment(\.openURL, OpenURLAction { url in
            // Nur Belege: Links aus einer Antwort öffnet Chronos nie
            if url.scheme == KIVerweise.schema, let id = Int64(url.absoluteString.dropFirst(KIVerweise.schema.count + 1)) { m.belegWaehlen(id) }
            return .handled
        })
    }

    // MARK: Kopf

    var kopf: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(Zeitraum.allCases) { z in
                    Toggle(isOn: Binding(get: { m.zeitraum == z }, set: { _ in
                        m.zeitraum = z
                        if z == .eigen { eigenZeigen.v = true }
                    })) { Text(z.titel) }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                    Text(zeitraumText)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(ChipStil(gewaehlt: m.zeitraum != .alles))
            .fixedSize()
            .disabled(m.laeuft)
            .help(L("Die KI sieht nur Aufnahmen aus diesem Zeitraum", "The AI only sees recordings from this period"))
            .accessibilityLabel(L("Zeitraum: \(zeitraumText)", "Period: \(zeitraumText)"))
            .popover(isPresented: $eigenZeigen.v) {
                Form {
                    DatePicker(L("Von", "From"), selection: $m.eigenVon, displayedComponents: .date)
                    DatePicker(L("Bis", "To"), selection: $m.eigenBis, in: m.eigenVon..., displayedComponents: .date)
                }
                .padding()
                .frame(width: 260)
            }
            Spacer()
            if !m.verlauf.isEmpty {
                Button { m.neueFrage(); feldFokus = true } label: { Label(L("Neue Frage", "New Question"), systemImage: "square.and.pencil") }
                    .buttonStyle(ChipStil())
                    .keyboardShortcut("n", modifiers: .command)
                    .help(L("Neue Frage (⌘N). Das Gespräch wird nicht gespeichert.", "New question (⌘N). The conversation is not saved."))
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    var zeitraumText: String {
        switch m.zeitraum {
        case .alles: return L("Alle Aufnahmen", "All recordings")
        case .eigen: return "\(Format.datum(m.eigenVon)) – \(Format.datum(m.eigenBis))"
        default: return m.zeitraum.titel
        }
    }

    // MARK: Leer

    var beispiele: [String] {
        [L("Woran habe ich gestern gearbeitet?", "What did I work on yesterday?"),
         L("Wo habe ich zuletzt etwas über Drucker gelesen?", "Where did I last read about printers?"),
         L("Welche Tickets hatte ich diese Woche offen?", "Which tickets did I have open this week?")]
    }

    var leer: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: Ansicht.fragen.symbol).font(.system(size: 34)).foregroundStyle(Farben.beereText).accessibilityHidden(true)
            Text(L("Was möchtest du wissen?", "What would you like to know?")).font(.title3.weight(.semibold))
            VStack(spacing: 6) {
                ForEach(beispiele, id: \.self) { b in
                    Button(b) { m.text = b; feldFokus = true }.buttonStyle(ChipStil())
                }
            }
            Text(L("\(dienst) sucht in deinen Aufnahmen und bekommt dafür passende Textauszüge, nie Bilder. Was hinausging, steht unter jeder Antwort.", "\(dienst) searches your recordings and receives matching text excerpts for this, never images. Each answer lists what was sent."))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
                .padding(.top, 4)
            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Gespräch

    var gespraech: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(m.verlauf) { e in
                        AntwortBlock(e: e, m: m, letzter: e.id == m.verlauf.last?.id).id(e.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Die neue Frage nach oben holen, danach nicht mehr scrollen: Man liest von oben mit
            .onChange(of: m.verlauf.last?.id) { _, id in
                if let id { DispatchQueue.main.async { proxy.scrollTo(id, anchor: .top) } }
            }
            .onAppear { if let id = m.verlauf.last?.id { proxy.scrollTo(id, anchor: .top) } }
        }
    }

    // MARK: Eingabe

    var eingabe: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(L("Frage", "Question"), text: $m.text, prompt: Text(L("Frage an \(dienst) …", "Ask \(dienst) …")), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .focused($feldFokus)
                .onSubmit { if m.text.isEmpty { m.zurZeitleiste() } else { m.senden() } }
                .onKeyPress(.downArrow) { pfeil(1) }
                .onKeyPress(.upArrow) { pfeil(-1) }
                .padding(.vertical, 5)
            if m.laeuft {
                Button(action: m.stoppen) { Image(systemName: "stop.circle.fill").font(.title2) }
                    .keyboardShortcut(".", modifiers: .command)
                    .help(L("Abbrechen (⌘.)", "Stop (⌘.)")).accessibilityLabel(L("Abbrechen", "Stop"))
            } else {
                let bereit = !m.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(action: m.senden) {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                        .foregroundStyle(bereit ? AnyShapeStyle(Farben.beereText) : AnyShapeStyle(.tertiary))
                }
                .disabled(!bereit)
                .help(L("Senden (↩)", "Send (↩)")).accessibilityLabel(L("Senden", "Send"))
            }
        }
        .buttonStyle(.plain)
        .font(.body)
        .padding(.leading, 12)
        .padding(.trailing, 7)
        .padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(feldFokus ? AnyShapeStyle(Farben.beere.opacity(0.7)) : AnyShapeStyle(.separator), lineWidth: feldFokus ? 1.5 : 1))
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 14)
    }

    /// Pfeile gehören dem Text, sobald etwas im Feld steht.
    func pfeil(_ n: Int) -> KeyPress.Result {
        guard m.text.isEmpty else { return .ignored }
        m.auswahlVerschieben(n)
        return .handled
    }
}

/// Eine Frage mit Antwort, Belegen und dem gesendeten Text.
struct AntwortBlock: View {
    let e: FrageEintrag
    @ObservedObject var m: FragenModell
    let letzter: Bool
    @StateObject private var gesendetOffen = Lokal<Bool>(Vorschau.gesendetOffen)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if e.neuerAnfang {
                Label(L("Zeitraum, Dienst oder Sperre geändert. Die KI kennt die Fragen davor nicht mehr.", "Period, service or block list changed. The AI no longer knows the questions above."), systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(e.frage)
                .textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.quaternary, in: .rect(cornerRadius: 14))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
                .accessibilityLabel(L("Frage: \(e.frage)", "Question: \(e.frage)"))
            if !e.antwort.isEmpty { MarkdownText(text: e.antwort) }
            zustand
            if e.zustand != .laeuft, !e.belege.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(e.belege.enumerated()), id: \.element.id) { i, b in
                        Button { m.waehlen(b.id) } label: { BelegZeile(nummer: i + 1, b: b, gewaehlt: m.auswahl == b.id) }
                            .buttonStyle(.plain)
                            .simultaneousGesture(TapGesture(count: 2).onEnded { m.waehlen(b.id); m.zurZeitleiste() })
                            .accessibilityAddTraits(m.auswahl == b.id ? .isSelected : [])
                    }
                }
                .padding(.horizontal, -8)
            }
            if e.zustand != .laeuft { fuss }
        }
    }

    @ViewBuilder var zustand: some View {
        switch e.zustand {
        case .laeuft:
            if e.antwort.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(e.gesendet) { g in
                        Label(g.taetigkeit, systemImage: "checkmark").foregroundStyle(.secondary).lineLimit(2)
                    }
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.small)
                        Text(e.gesendet.isEmpty ? L("Überlegt …", "Thinking …") : L("Wertet aus …", "Evaluating …")).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
            }
        case .fertig:
            if e.grenze || e.abgeschnitten {
                HStack(spacing: 8) {
                    Text(e.grenze ? L("Die Obergrenze für diese Frage ist erreicht.", "The limit for this question has been reached.")
                                  : L("Die Antwort wurde abgeschnitten.", "The answer was cut off."))
                        .font(.caption).foregroundStyle(.secondary)
                    if letzter, e.grenze {
                        Button(L("Weitersuchen", "Keep Searching"), action: m.weitersuchen).buttonStyle(ChipStil())
                    }
                }
            }
        case .abgebrochen:
            Text(L("Abgebrochen.", "Stopped.")).font(.callout).foregroundStyle(.secondary)
        case let .fehler(t):
            VStack(alignment: .leading, spacing: 8) {
                Label { Text(t).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if letzter { Button(L("Nochmals versuchen", "Try Again"), action: m.nochmals).buttonStyle(ChipStil()) }
            }
            .font(.callout)
        }
    }

    var fuss: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Button { gesendetOffen.v.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).rotationEffect(.degrees(gesendetOffen.v ? 90 : 0))
                        Text(gesendetText)
                    }
                }
                .accessibilityValue(gesendetOffen.v ? L("offen", "expanded") : L("zu", "collapsed"))
                if !e.antwort.isEmpty {
                    Button { BildAktionen.text(kopie) } label: { Label(L("Kopieren", "Copy"), systemImage: "doc.on.doc") }
                        .help(L("Antwort mit Belegen kopieren", "Copy the answer with its sources"))
                }
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
            if gesendetOffen.v { gesendet }
        }
    }

    var gesendetText: String {
        let n = e.gesendet.reduce(0) { $0 + $1.text.count }
        return n == 0 ? L("Gesendet: nur die Frage", "Sent: only the question")
            : L("Gesendeter Text (\(Format.zahl(Int64(n))) Zeichen)", "Sent text (\(Format.zahl(Int64(n))) characters)")
    }

    var gesendet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Dazu gingen deine Frage und die Anleitung für die KI hinaus. Nachfragen schicken frühere Fragen, Antworten und Auszüge des Gesprächs erneut mit.", "Your question and the instructions for the AI were sent as well. Follow-up questions send earlier questions, answers and excerpts of the conversation again."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(e.gesendet) { g in
                VStack(alignment: .leading, spacing: 4) {
                    Text(g.taetigkeit).font(.caption.weight(.semibold))
                    ScrollView {
                        Text(g.text).font(.caption.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }
                    .frame(maxHeight: 220)
                    .fixedSize(horizontal: false, vertical: g.text.count < 500)
                    .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
                }
            }
        }
    }

    /// Antwort ohne Link-Adressen, die Belege als Liste darunter.
    var kopie: String {
        let text = e.antwort.replacingOccurrences(of: "\\]\\(\(KIVerweise.schema):[0-9]+\\)", with: "]", options: .regularExpression)
            .replacingOccurrences(of: "\u{a0}", with: " ")
        guard !e.belege.isEmpty else { return text }
        return text + "\n\n" + e.belege.enumerated().map { i, b in
            "[\(i + 1)] " + [b.titel, b.appName, Format.zeit(b.zeit)].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        }.joined(separator: "\n")
    }
}

struct BelegZeile: View {
    let nummer: Int
    let b: KIBeleg
    let gewaehlt: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text("\(nummer)").font(.caption.weight(.semibold)).foregroundStyle(Farben.beereText).monospacedDigit().frame(minWidth: 14)
            Miniatur(id: b.id, bundleID: b.bundleID)
                .frame(width: 60, height: 38)
                .clipShape(.rect(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
            VStack(alignment: .leading, spacing: 1) {
                Text(b.titel?.isEmpty == false ? b.titel! : (b.appName ?? "–")).font(.callout.weight(.medium)).lineLimit(1)
                Text([b.titel?.isEmpty == false ? b.appName : nil, Format.zeit(b.zeit)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(gewaehlt ? AnyShapeStyle(Farben.beere.opacity(0.18)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10))
        .contentShape(.rect(cornerRadius: 10))
    }
}

/// Einfaches Markdown: Absätze, Listen, Überschriften, Code. Links ausser Belegen werden zu normalem Text.
struct MarkdownText: View {
    let text: String

    enum Block { case absatz(String), punkt(String, einzug: Int, zeichen: String), titel(String), code(String) }

    static func bloecke(_ text: String) -> [Block] {
        var r: [Block] = []
        var absatz: [String] = [], code: [String]?
        func fertig() { if !absatz.isEmpty { r.append(.absatz(absatz.joined(separator: "\n"))); absatz = [] } }
        for zeile in text.components(separatedBy: "\n") {
            let z = zeile.trimmingCharacters(in: .whitespaces)
            if z.hasPrefix("```") {
                if let c = code { r.append(.code(c.joined(separator: "\n"))); code = nil } else { fertig(); code = [] }
                continue
            }
            if code != nil { code!.append(zeile); continue }
            if z.isEmpty { fertig(); continue }
            let einzug = zeile.prefix { $0 == " " || $0 == "\t" }.count / 2
            if let m = z.range(of: "^([-*•]|[0-9]{1,3}[.)])\\s+", options: .regularExpression) {
                fertig()
                let marke = z[m].trimmingCharacters(in: .whitespaces)
                r.append(.punkt(String(z[m.upperBound...]), einzug: min(einzug, 4), zeichen: marke.first!.isNumber ? marke : "•"))
            } else if let m = z.range(of: "^#{1,6}\\s+", options: .regularExpression) {
                fertig(); r.append(.titel(String(z[m.upperBound...])))
            } else if einzug > 0, absatz.isEmpty, case let .punkt(t, e, m)? = r.last {
                r[r.count - 1] = .punkt(t + "\n" + z, einzug: e, zeichen: m)
            } else { absatz.append(z) }
        }
        if let c = code { r.append(.code(c.joined(separator: "\n"))) }
        fertig()
        return r
    }

    static func inline(_ s: String) -> AttributedString {
        var a = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
        for lauf in a.runs.reversed() where lauf.link != nil {
            if lauf.link?.scheme == KIVerweise.schema {
                // Nummer auf farbigem Grund, mit schmalen Leerzeichen als Rand
                var nr = AttributedString("\u{2009}\(String(a[lauf.range].characters))\u{2009}")
                nr.link = lauf.link
                nr.font = .caption.weight(.semibold).monospacedDigit()
                nr.foregroundColor = Farben.beereText
                nr.backgroundColor = Farben.beere.opacity(0.18)
                a.replaceSubrange(lauf.range, with: nr)
            } else { a[lauf.range].link = nil }
        }
        return a
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.bloecke(text).enumerated()), id: \.offset) { _, b in
                switch b {
                case let .absatz(t): Text(Self.inline(t))
                case let .titel(t): Text(Self.inline(t)).font(.headline).padding(.top, 4).accessibilityAddTraits(.isHeader)
                case let .punkt(t, einzug, zeichen):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(zeichen).foregroundStyle(.secondary).monospacedDigit()
                        Text(Self.inline(t))
                    }
                    .padding(.leading, CGFloat(einzug) * 16)
                case let .code(t):
                    Text(t).font(.callout.monospaced()).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary, in: .rect(cornerRadius: 8))
                }
            }
        }
        .lineSpacing(2)
        .textSelection(.enabled)
        .tint(Farben.beereText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
