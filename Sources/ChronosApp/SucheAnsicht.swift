// SucheAnsicht.swift – Suche zweispaltig: links Treffer, rechts grosse Vorschau mit markiertem Wort
// Kontext: Benutzerkontext, UI. Design Q7 (zweispaltig), Q10 (Zeitraum, App-Filter, Suchsyntax).
// Tastatur: Suchfeld hat den Fokus, ↑/↓ wandert durch die Treffer, ↩ springt in die Zeitleiste.
// Look: Die linke Spalte ist Milchglas mit Schleier (Text), rechts schwebt die Aktionsleiste als Glas über dem Bild.

import ChronosKern
import SwiftUI

struct SucheAnsicht: View {
    @ObservedObject var m: SucheModell
    var fokusZaehler: Int
    /// Höhe der durchsichtigen Titelleiste.
    var oben: CGFloat
    @ObservedObject private var ki = KIModell.shared
    @FocusState private var feldFokus: Bool
    @StateObject private var eigenZeigen = Lokal<Bool>(false)
    @Environment(\.accessibilityReduceMotion) private var ruhig

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                kopf
                trefferListe
            }
            .padding(.top, oben)
            .background { Fenstergrund() }
            .ignoresSafeArea() // HSplitView setzt den sicheren Bereich für seine Teile neu
            .frame(minWidth: HauptAnsicht.spalteMin, idealWidth: 400, maxWidth: 560)
            FrameVorschau(m: m.vorschau, hervorheben: m.anfrage.hervorheben, oben: oben, zurZeitleiste: m.zurZeitleiste)
                .ignoresSafeArea()
                .frame(minWidth: 480, maxWidth: .infinity)
                .layoutPriority(1)
        }
        .onAppear { feldFokus = true; m.appsLaden() }
        .onChange(of: fokusZaehler) { _, _ in feldFokus = true }
    }

    // MARK: Kopf: Suchfeld und Filter

    var kopf: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("Suchen", "Search"), text: $m.text, prompt: Text(L("Wort, \"Phrase\", app:teams …", "Word, \"phrase\", app:teams …")))
                    .textFieldStyle(.plain)
                    .focused($feldFokus)
                    .onSubmit { m.zurZeitleiste() }
                    .onKeyPress(.downArrow) { m.auswahlVerschieben(1); return .handled }
                    .onKeyPress(.upArrow) { m.auswahlVerschieben(-1); return .handled }
                if m.laedt { ProgressView().controlSize(.small) }
                if !m.text.isEmpty {
                    Button { m.text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help(L("Suchfeld leeren", "Clear search field")).accessibilityLabel(L("Suchfeld leeren", "Clear search field"))
                }
            }
            .font(.title3)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: .capsule)
            .overlay(Capsule().strokeBorder(feldFokus ? AnyShapeStyle(Farben.beere.opacity(0.7)) : AnyShapeStyle(.separator), lineWidth: feldFokus ? 1.5 : 1))

            Umbruch {
                ForEach(Zeitraum.allCases) { z in
                    Button(z == .eigen && m.zeitraum == .eigen ? eigenText : z.titel) {
                        m.zeitraum = z
                        if z == .eigen { eigenZeigen.v = true }
                    }
                    .buttonStyle(ChipStil(gewaehlt: m.zeitraum == z))
                    .accessibilityAddTraits(m.zeitraum == z ? .isSelected : [])
                    .popover(isPresented: Binding(get: { z == .eigen && eigenZeigen.v }, set: { eigenZeigen.v = $0 })) {
                        Form {
                            DatePicker(L("Von", "From"), selection: $m.eigenVon, displayedComponents: .date)
                            DatePicker(L("Bis", "To"), selection: $m.eigenBis, in: m.eigenVon..., displayedComponents: .date)
                        }
                        .padding()
                        .frame(width: 260)
                    }
                }
                appMenue
            }
            if !trefferText.isEmpty {
                Text(trefferText).font(.caption).foregroundStyle(m.fehler == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    var eigenText: String {
        "\(Format.datum(m.eigenVon)) – \(Format.datum(m.eigenBis))"
    }

    var trefferText: String {
        if let f = m.fehler { return f }
        if m.anfrage.istLeer && m.appFilter.isEmpty { return "" }
        let n = m.treffer.count >= 300 ? "300+" : "\(m.treffer.count)"
        let eins = m.gruppen.count == 1
        let fenster = eins ? L("Fenster", "window") : L("Fenstern", "windows")
        let g = m.gruppen.count == m.treffer.count ? "" : " in \(m.gruppen.count) \(fenster)"
        return m.treffer.count == 1 ? L("1 Treffer", "1 result") : L("\(n) Treffer", "\(n) results") + g
    }

    var appMenue: some View {
        Menu {
            if m.apps.isEmpty { Text(L("Keine Apps im Zeitraum", "No apps in this period")) }
            ForEach(m.apps) { a in
                let id = a.bundleID ?? a.name
                Toggle(isOn: Binding(get: { m.appFilter.contains(id) },
                                     set: { an in if an { m.appFilter.insert(id) } else { m.appFilter.remove(id) } })) {
                    Label { Text("\(a.name)  ·  \(Format.zahl(a.anzahl))") } icon: { Image(nsImage: AppSymbole.symbol(a.bundleID)) }
                }
            }
            if !m.appFilter.isEmpty {
                Divider()
                Button(L("Alle Apps", "All apps")) { m.appFilter = [] }
            }
        } label: {
            HStack(spacing: 4) {
                Text(appFilterText)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(ChipStil(gewaehlt: !m.appFilter.isEmpty))
        .fixedSize()
        .accessibilityLabel(L("App-Filter: \(appFilterText)", "App filter: \(appFilterText)"))
    }

    var appFilterText: String {
        switch m.appFilter.count {
        case 0: return L("Alle Apps", "All apps")
        case 1: return m.apps.first { ($0.bundleID ?? $0.name) == m.appFilter.first }?.name ?? "1 App"
        default: return "\(m.appFilter.count) Apps"
        }
    }

    // MARK: Trefferliste

    /// Treffer nach Tag, Reihenfolge bleibt (neueste zuerst).
    var tage: [(tag: Date, gruppen: [TrefferGruppe])] {
        var r: [(tag: Date, gruppen: [TrefferGruppe])] = []
        for g in m.gruppen {
            let t = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: g.bis))
            if r.last?.tag == t { r[r.count - 1].gruppen.append(g) } else { r.append((t, [g])) }
        }
        return r
    }

    @ViewBuilder var trefferListe: some View {
        if m.gruppen.isEmpty {
            leer
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2, pinnedViews: .sectionHeaders) {
                        ForEach(tage, id: \.tag) { t in
                            Section {
                                ForEach(t.gruppen) { g in
                                    Button { m.auswahl = g.id } label: { TrefferZeile(g: g, gewaehlt: m.auswahl == g.id) }
                                        .buttonStyle(.plain)
                                        .simultaneousGesture(TapGesture(count: 2).onEnded { m.auswahl = g.id; m.zurZeitleiste() })
                                        .accessibilityAddTraits(m.auswahl == g.id ? .isSelected : [])
                                        .id(g.id)
                                }
                            } header: {
                                Text(Format.tag(t.tag))
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                    .accessibilityAddTraits(.isHeader)
                                    .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background { Fenstergrund() } // zeigt den Schreibtisch, nicht die Treffer, die darunter durchlaufen
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                }
                .onChange(of: m.auswahl) { _, id in
                    guard let id else { return }
                    if ruhig { proxy.scrollTo(id) } else { withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(id) } }
                }
            }
        }
    }

    @ViewBuilder var leer: some View {
        VStack(spacing: 14) {
            if m.anfrage.istLeer && m.appFilter.isEmpty {
                Image(nsImage: Symbol.appBild).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text(L("Wonach suchst du?", "What are you looking for?")).font(.title3.weight(.semibold))
                    Text(L("Findet genaue Wörter. Bleibt auf deinem Gerät.", "Finds exact words. Stays on your device."))
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    hilfe(L("\"Drucker Müller\"", "\"printer Miller\""), L("exakte Phrase", "exact phrase"))
                    hilfe("SRV-*", L("Wortanfang", "start of a word"))
                    hilfe(L("ticket -erledigt", "ticket -done"), L("ohne ein Wort", "without a word"))
                    hilfe("app:teams", L("nur in einer App", "only in one app"))
                }
                .font(.callout)
            } else if !m.laedt {
                Image(systemName: "magnifyingglass").font(.system(size: 30)).foregroundStyle(.tertiary)
                Text(L("Keine Treffer", "No Results")).font(.title3.weight(.semibold))
                Text(L("Anderer Zeitraum? Gross- und Kleinschreibung und Akzente spielen keine Rolle.", "Try another period? Upper and lower case and accents don't matter."))
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if ki.k.bereit, !m.anfrage.istLeer {
                    Button { m.kiFragen(m.text) } label: { Label(L("KI dazu fragen", "Ask AI About This"), systemImage: Ansicht.fragen.symbol) }
                        .buttonStyle(ChipStil())
                        .help(L("Übernimmt den Text. Gesendet wird erst, wenn du es sagst.", "Takes over the text. Nothing is sent until you send it."))
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func hilfe(_ beispiel: String, _ text: String) -> some View {
        GridRow {
            Text(beispiel).monospaced()
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(.quaternary, in: .rect(cornerRadius: 6))
            Text(text).foregroundStyle(.secondary)
        }
    }
}

struct TrefferZeile: View {
    let g: TrefferGruppe
    let gewaehlt: Bool
    var t: Treffer { g.neuester }

    /// Nur Uhrzeiten: Der Tag steht in der Überschrift.
    var zeitText: String {
        let bis = Format.zeit(g.bis, mitDatum: false)
        guard g.treffer.count > 1 else { return bis }
        let von = Format.zeit(g.von, mitDatum: false)
        return von == bis ? bis : "\(von)–\(bis)"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Miniatur(id: t.id, bundleID: t.bundleID)
                .frame(width: 84, height: 54)
                .clipShape(.rect(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.separator))
                .overlay(alignment: .bottomTrailing) {
                    Image(nsImage: AppSymbole.symbol(t.bundleID)).resizable().frame(width: 20, height: 20).offset(x: 5, y: 4)
                }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(t.fensterTitel?.isEmpty == false ? t.fensterTitel! : (t.appName ?? "–"))
                        .font(.body.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(zeitText).font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
                Text(Format.auszug(t.auszug)).font(.caption).lineLimit(2).multilineTextAlignment(.leading)
                HStack(spacing: 4) {
                    if let app = t.appName, t.fensterTitel?.isEmpty == false { Text(app) }
                    if let b = t.bildschirm { Text("· \(b)") }
                    if g.treffer.count > 1 { Text(L("· \(g.treffer.count) Treffer", "· \(g.treffer.count) results")) }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(9)
        .background(gewaehlt ? AnyShapeStyle(Farben.beere.opacity(0.18)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
    }
}
