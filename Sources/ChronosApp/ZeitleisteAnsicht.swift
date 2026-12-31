// ZeitleisteAnsicht.swift – Frame gross, unten eine Leiste über den Tag, eingefärbt nach App, darunter die App-Symbole
// Kontext: Benutzerkontext, UI. Design Q8: Lücken (Pause, Sperre, Mac aus) bleiben leer, Zoom von Tag bis
// Minute (Pinch, ⌘+ / ⌘−, Knöpfe), ←/→ vorheriger/nächster Frame, ⌥←/⌥→ App-Wechsel, Tag oben, Bildschirm
// umschaltbar. Look: Das Bild läuft bis an den Rand, Titelleiste und Zeitleiste schweben als Glas darüber.
// ⌘D setzt ein Lesezeichen, die Tagesübersicht rechnet mit den geladenen Frames (ohne KI).
// Leertaste blendet die Zeitleiste aus, um den verdeckten Teil des Bildes zu sehen.

import ChronosKern
import SwiftUI

struct ZeitleisteAnsicht: View {
    @ObservedObject var m: ZeitleisteModell
    /// Höhe der durchsichtigen Titelleiste.
    var oben: CGFloat
    @FocusState private var fokus: Bool
    @StateObject private var kalender = Lokal<Bool>(false)
    @StateObject private var leisteZeigen = Lokal<Bool>(true)
    @StateObject private var uebersicht = Lokal<Bool>(false)
    @StateObject private var lesezeichenZeigen = Lokal<Bool>(false)
    @ObservedObject private var lesezeichen = LesezeichenModell.shared
    @Environment(\.accessibilityReduceMotion) private var ruhig

    static let leistenHoehe: CGFloat = 134

    var body: some View {
        ZStack(alignment: .bottom) {
            if m.frames.isEmpty && !m.laedt {
                leer
            } else {
                FrameAnsicht(bild: m.bild, detail: m.detail, laedt: m.bildLaedt, fehler: m.bildFehler, wartet: m.bildKommtNoch, markiert: $m.markiert,
                             oben: oben, verdeckt: leisteZeigen.v ? Self.leistenHoehe + 28 : 0)
                if leisteZeigen.v {
                    Leiste(m: m)
                        .frame(height: Self.leistenHoehe)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 16)
                        .transition(ruhig ? .identity : .opacity)
                }
            }
        }
        .toolbar { werkzeuge }
        .focusable()
        .focusEffectDisabled()
        .focused($fokus)
        .onAppear { fokus = true; lesezeichen.laden(); if m.ladeZaehler == 0 { m.zuJetzt() } }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if !Task.isCancelled { await m.nachladen() }
            }
        }
        .onKeyPress(.leftArrow, phases: [.down, .repeat]) { p in
            p.modifiers.contains(.option) ? m.abschnittSchritt(-1) : m.schritt(p.modifiers.contains(.shift) ? -10 : -1)
            return .handled
        }
        .onKeyPress(.rightArrow, phases: [.down, .repeat]) { p in
            p.modifiers.contains(.option) ? m.abschnittSchritt(1) : m.schritt(p.modifiers.contains(.shift) ? 10 : 1)
            return .handled
        }
        .onKeyPress(.space) { leisteUmschalten(); return .handled }
    }

    func leisteUmschalten() {
        if ruhig { leisteZeigen.v.toggle() } else { withAnimation(.easeOut(duration: 0.15)) { leisteZeigen.v.toggle() } }
    }

    @ToolbarContentBuilder var werkzeuge: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { m.tagWechseln(-1) } label: { Label(L("Vorheriger Tag", "Previous Day"), systemImage: "chevron.left") }.help(L("Vorheriger Tag", "Previous Day"))
            Button { kalender.v = true } label: { Text(Format.tag(m.tag)).fontWeight(.medium).padding(.horizontal, 4) }
                .help(L("Tag wählen", "Choose day"))
                .popover(isPresented: $kalender.v) {
                    DatePicker(L("Tag", "Day"), selection: Binding(get: { m.tag }, set: { m.tagSetzen($0); kalender.v = false }),
                               in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden().padding()
                }
            Button { m.tagWechseln(1) } label: { Label(L("Nächster Tag", "Next Day"), systemImage: "chevron.right") }
                .disabled(Calendar.current.isDateInToday(m.tag)).help(L("Nächster Tag", "Next Day"))
        }
        ToolbarSpacer(.fixed, placement: .navigation)
        ToolbarItem(placement: .navigation) {
            Button(L("Jetzt", "Now")) { m.zuJetzt() }.help(L("Zum neusten Frame", "Go to the latest frame"))
        }
        if m.bildschirme.count > 1 {
            ToolbarItem(placement: .primaryAction) {
                Picker(L("Bildschirm", "Display"), selection: $m.bildschirm) {
                    ForEach(m.bildschirme) { Text($0.anzeige).tag(Optional($0)) }
                }
                .pickerStyle(.menu)
                .help(L("Bildschirm", "Display"))
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { uebersicht.v = true } label: { Label(L("Tagesübersicht", "Day Overview"), systemImage: "chart.bar.xaxis") }
                .disabled(m.frames.isEmpty)
                .help(L("Tagesübersicht: Zeit pro App und Fenster", "Day overview: time per app and window"))
                .popover(isPresented: $uebersicht.v) { UebersichtAnsicht(m: m) }
            let gemerkt = lesezeichen.zu(m.aktuell) != nil
            Button { lesezeichenZeigen.v = true } label: { Label(L("Lesezeichen", "Bookmarks"), systemImage: gemerkt ? "bookmark.fill" : "bookmark") }
                .keyboardShortcut("d", modifiers: .command)
                .help(L("Lesezeichen setzen und finden (⌘D)", "Set and find bookmarks (⌘D)"))
                .popover(isPresented: $lesezeichenZeigen.v) { LesezeichenAnsicht(m: m) { lesezeichenZeigen.v = false; fokus = true } }
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            FrameKnoepfe(bild: m.bild, detail: m.detail, markiert: m.markiert)
            Button { leisteUmschalten() } label: {
                Label(leisteZeigen.v ? L("Zeitleiste ausblenden", "Hide Timeline") : L("Zeitleiste einblenden", "Show Timeline"),
                      systemImage: leisteZeigen.v ? "rectangle.bottomthird.inset.filled" : "rectangle")
            }
            .help(L("Zeitleiste ein- und ausblenden (Leertaste)", "Show or hide the timeline (Space)"))
        }
    }

    var leer: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock.badge.questionmark").font(.system(size: 34)).foregroundStyle(.tertiary)
            Text(L("Keine Aufnahmen an diesem Tag", "No Recordings on This Day")).font(.title3.weight(.semibold))
            Text(L("Chronos nimmt nur auf, solange der Bildschirm entsperrt ist und keine Pause läuft.", "Chronos only records while the screen is unlocked and recording is not paused."))
                .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Die Zeitleiste als Glas-Fläche: App und Zeit, Farbleiste mit Abspielkopf, App-Symbole, Uhrzeiten, Vorschau beim Darüberfahren.
struct Leiste: View {
    @ObservedObject var m: ZeitleisteModell
    @ObservedObject private var lesezeichen = LesezeichenModell.shared
    @StateObject private var pinchStart = Lokal<(Double, Double)?>(nil)
    @StateObject private var hover = Lokal<Double?>(Vorschau.hover)

    static let rand: CGFloat = 20
    static let vorschau = CGSize(width: 208, height: 130)
    static let symbol: CGFloat = 16
    /// Höhe der Reihe mit den App-Symbolen, samt Abstand zur Farbleiste.
    static let symbolReihe: CGFloat = 22

    var body: some View {
        VStack(spacing: 8) {
            kopf
            GeometryReader { geo in
                Canvas { ctx, size in zeichnen(ctx, size) }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                        m.waehlen(zeit: zeit(g.location.x, geo.size.width))
                    })
                    .simultaneousGesture(MagnifyGesture()
                        .onChanged { g in
                            if pinchStart.v == nil { pinchStart.v = (m.sichtVon, m.sichtBis) }
                            guard let s = pinchStart.v else { return }
                            m.sichtVon = s.0; m.sichtBis = s.1
                            m.zoomen(1 / Double(g.magnification))
                        }
                        .onEnded { _ in pinchStart.v = nil })
                    .onContinuousHover { p in
                        if case let .active(pt) = p { hover.v = zeit(pt.x, geo.size.width) } else { hover.v = nil }
                    }
                    .accessibilityElement()
                    .accessibilityLabel(L("Zeitleiste", "Timeline"))
                    .accessibilityValue(m.aktuelleZeit.map(Format.sekundenzeit) ?? "")
                    .accessibilityAdjustableAction { r in m.schritt(r == .increment ? 1 : -1) }
            }
        }
        .padding(.horizontal, Self.rand)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .overlay {
            GeometryReader { geo in
                if let h = hover.v, let a = abschnitt(bei: h), let i = m.naechster(h) { hoverBild(m.frames[i], a, h, geo.size.width) }
            }
            .allowsHitTesting(false)
        }
    }

    var kopf: some View {
        HStack(spacing: 8) {
            if let a = abschnitt(bei: m.aktuelleZeit) {
                Circle().fill(Farben.app(a.bundleID ?? a.app)).frame(width: 9, height: 9)
                Text(a.app ?? "–").fontWeight(.semibold).fixedSize()
                if let t = m.aktuell?.fensterTitel, !t.isEmpty { Text(t).lineLimit(1) }
                Text("\(Format.zeit(a.von, mitDatum: false))–\(Format.zeit(a.bis, mitDatum: false))").monospacedDigit().fixedSize()
                if m.detail?.ocrStatus == 0 { Text(L("· Texterkennung ausstehend", "· text recognition pending")).fixedSize() }
            }
            Spacer(minLength: 12)
            if let t = m.aktuelleZeit {
                Text(Format.sekundenzeit(t)).font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 2)
                    .background(Farben.beere, in: .capsule)
                    .fixedSize()
            }
            HStack(spacing: 10) {
                Button { m.zoomen(2) } label: { Label(L("Weniger Details", "Less Detail"), systemImage: "minus.magnifyingglass") }
                    .keyboardShortcut("-", modifiers: .command).help(L("Weniger Details (⌘−)", "Less Detail (⌘−)"))
                Button { m.zoomen(0.5) } label: { Label(L("Mehr Details", "More Detail"), systemImage: "plus.magnifyingglass") }
                    .keyboardShortcut("+", modifiers: .command).help(L("Mehr Details (⌘+)", "More Detail (⌘+)"))
                Button { m.sichtAnpassen(ganzerTag: true) } label: { Label(L("Ganzer Tag", "Whole Day"), systemImage: "arrow.left.and.right") }
                    .help(L("Ganzer Tag", "Whole Day"))
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .tint(.primary)
            .padding(.leading, 6)
        }
        .font(.callout)
        .frame(height: 26)
    }

    /// Kleine Vorschau über der Zeitleiste, an der Stelle der Maus.
    func hoverBild(_ f: FrameInfo, _ a: Abschnitt, _ t: Double, _ breite: CGFloat) -> some View {
        let v = Self.vorschau
        let x = Self.rand + CGFloat((t - m.sichtVon) / max(1, m.sichtBis - m.sichtVon)) * (breite - 2 * Self.rand)
        return VStack(spacing: 6) {
            Miniatur(id: f.id, frame: f, bundleID: f.bundleID, warten: 50_000_000)
                .frame(width: v.width, height: v.height)
                .clipShape(.rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.5)))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            Text(notiz(bei: t, breite - 2 * Self.rand) ?? "\(a.app ?? "–") · \(Format.sekundenzeit(f.zeit))").font(.caption.weight(.medium)).monospacedDigit().lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .glassEffect(.regular, in: .capsule)
        }
        .frame(width: v.width)
        .offset(x: max(0, min(x - v.width / 2, breite - v.width)), y: -(v.height + 40))
    }

    /// Notiz des Lesezeichens unter der Maus.
    func notiz(bei t: Double, _ breite: CGFloat) -> String? {
        let nah = 6 * (m.sichtBis - m.sichtVon) / Double(max(1, breite))
        return lesezeichen.auf(m.bildschirm).filter { abs($0.zeit - t) <= nah && !$0.notiz.isEmpty }.min { abs($0.zeit - t) < abs($1.zeit - t) }?.notiz
    }

    func zeit(_ x: CGFloat, _ breite: CGFloat) -> Double {
        m.sichtVon + Double(max(0, min(x, breite)) / max(1, breite)) * (m.sichtBis - m.sichtVon)
    }

    func abschnitt(bei t: Double?) -> Abschnitt? {
        guard let t else { return nil }
        return m.abschnitte.first { $0.von <= t && t <= $0.bis + ZeitleisteModell.luecke / 2 }
    }

    func zeichnen(_ ctx: GraphicsContext, _ size: CGSize) {
        let von = m.sichtVon, bis = m.sichtBis
        guard bis > von else { return }
        func x(_ t: Double) -> CGFloat { CGFloat((t - von) / (bis - von)) * size.width }
        let balkenY: CGFloat = 5, balkenH = max(8, size.height - 26 - Self.symbolReihe)

        // Hintergrund (leer = nicht aufgenommen)
        ctx.fill(Path(roundedRect: CGRect(x: 0, y: balkenY, width: size.width, height: balkenH), cornerRadius: 7),
                 with: .color(.primary.opacity(0.08)))
        // Abschnitte nach App, abgerundet und mit feiner Lücke, sobald Platz dafür ist
        let sichtbar = m.abschnitte.filter { $0.bis >= von && $0.von <= bis }
        for a in sichtbar {
            let x0 = x(max(a.von, von)), w = max(1.5, x(min(a.bis, bis)) - x0)
            let r = CGRect(x: x0, y: balkenY, width: w > 5 ? w - 1.5 : w, height: balkenH)
            ctx.fill(Path(roundedRect: r, cornerRadius: min(6, r.width / 3)), with: .color(Farben.app(a.bundleID ?? a.app)))
        }
        // App-Symbole unter ihrem Abschnitt, so viele wie Platz haben
        let spannen = sichtbar.map { (von: Double(x(max($0.von, von))), bis: Double(x(min($0.bis, bis)))) }
        for p in Symbolreihe.plaetze(spannen, breite: Double(size.width), symbol: Double(Self.symbol)) {
            let ns = AppSymbole.symbol(sichtbar[p.index].bundleID)
            // Ersatzsymbol (App fehlt): Als NSImage bliebe es im hellen Design weiss
            var bild = ctx.resolve(ns.isTemplate ? Image(systemName: "macwindow") : Image(nsImage: ns))
            if ns.isTemplate { bild.shading = .color(.primary.opacity(0.75)) }
            ctx.draw(bild, in: CGRect(x: CGFloat(p.mitte) - Self.symbol / 2, y: balkenY + balkenH + 6, width: Self.symbol, height: Self.symbol))
        }
        // Skala
        let spanne = bis - von
        let schritt: Double = spanne > 8 * 3600 ? 3600 : spanne > 3 * 3600 ? 1800 : spanne > 3600 ? 900 : spanne > 1200 ? 300 : 60
        var t = (von / schritt).rounded(.up) * schritt
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        var letzteBeschriftung: CGFloat = -100
        while t <= bis {
            let px = x(t)
            if px - letzteBeschriftung > 48, px > 16, px < size.width - 16 {
                ctx.draw(Text(fmt.string(from: Date(timeIntervalSince1970: t))).font(.caption2).foregroundStyle(.primary.opacity(0.75)),
                         at: CGPoint(x: px, y: balkenY + balkenH + Self.symbolReihe + 12), anchor: .center)
                letzteBeschriftung = px
            }
            t += schritt
        }
        // Lesezeichen als Bändel. Nicht in Beere: Die Farbe gehört der gewählten Stelle
        for l in lesezeichen.auf(m.bildschirm) where l.zeit >= von && l.zeit <= bis {
            let px = x(l.zeit), h: CGFloat = 15
            var p = Path()
            p.addLines([CGPoint(x: px - 4.5, y: 1), CGPoint(x: px + 4.5, y: 1), CGPoint(x: px + 4.5, y: h), CGPoint(x: px, y: h - 4), CGPoint(x: px - 4.5, y: h)])
            p.closeSubpath()
            ctx.stroke(p, with: .color(Color(nsColor: .windowBackgroundColor)), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            ctx.fill(p, with: .color(Color(nsColor: .labelColor)))
        }
        // Hover
        if let h = hover.v {
            ctx.fill(Path(CGRect(x: x(h) - 0.5, y: balkenY, width: 1, height: balkenH)), with: .color(.primary.opacity(0.6)))
        }
        // Abspielkopf in Beere, mit hellem Rand, damit er auf jeder App-Farbe sichtbar ist
        if let a = m.aktuelleZeit, a >= von, a <= bis {
            let r = CGRect(x: x(a) - 2, y: 0, width: 4, height: balkenH + 10)
            ctx.fill(Path(roundedRect: r.insetBy(dx: -1.5, dy: 0), cornerRadius: 3.5), with: .color(.white))
            ctx.fill(Path(roundedRect: r.insetBy(dx: 0, dy: 1.5), cornerRadius: 2), with: .color(Farben.beere))
        }
    }
}
