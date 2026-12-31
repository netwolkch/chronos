// HauptFenster.swift – das eine Fenster mit den Ansichten Suche, Zeitleiste und KI fragen
// Kontext: Benutzerkontext, UI. Design Q3 (ein Fenster, Ansichten mit ⌘1/⌘2/⌘3) und Q17:
//   - „KI fragen“ gibt es nur, wenn die KI eingeschaltet und eingerichtet ist
//   - erscheint auf dem Bildschirm mit der Maus, Grösse pro Bildschirm gemerkt
//   - Esc oder das Kürzel ein zweites Mal schliesst
//   - merkt den Zustand rund 5 Minuten, danach öffnet es frisch
//   - Dock-Symbol nur, solange ein Fenster offen ist

import AppKit
import ChronosKern
import SwiftUI

/// Fenster, das Esc als Schliessen versteht.
final class ChronosFenster: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }
}

@MainActor
final class HauptFenster: NSObject, NSWindowDelegate {
    let modell = HauptModell()
    private var fenster: ChronosFenster?
    private var geschlossenUm: Date?
    static let merkdauer: TimeInterval = 300

    var istSichtbar: Bool { fenster?.isVisible == true }

    /// Öffnet in der Ansicht oder schliesst, wenn das Fenster in genau dieser Ansicht schon vorne ist.
    func umschalten(_ ansicht: Ansicht) {
        if let f = fenster, f.isVisible, f.isKeyWindow, NSApp.isActive, modell.ansicht == ansicht {
            f.close()
            return
        }
        zeigen(ansicht)
    }

    func zeigen(_ ansicht: Ansicht) {
        let neu = fenster == nil || !(fenster!.isVisible)
        if neu, let g = geschlossenUm, Date().timeIntervalSince(g) > Self.merkdauer { modell.frisch() }
        if fenster == nil { modell.frisch() }
        modell.ansicht = ansicht == .fragen && !KIModell.shared.k.bereit ? .suche : ansicht
        let f = fenster ?? erstellen()
        if neu { platzieren(f) }
        App.dockZeigen(true)
        NSApp.activate(ignoringOtherApps: true)
        f.makeKeyAndOrderFront(nil)
        if ansicht != .zeitleiste { modell.fokusZaehler += 1 }
    }

    private func erstellen() -> ChronosFenster {
        let f = Self.fenster(modell)
        f.delegate = self
        fenster = f
        return f
    }

    /// Fenster mit durchsichtiger Titelleiste: Der Inhalt läuft darunter durch, die Bedienelemente der
    /// Titelleiste zeichnet macOS als Glas.
    static func fenster(_ modell: HauptModell) -> ChronosFenster {
        let f = ChronosFenster(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                               backing: .buffered, defer: false)
        f.title = "Chronos"
        f.titleVisibility = .hidden
        f.titlebarAppearsTransparent = true
        f.titlebarSeparatorStyle = .none
        f.isReleasedWhenClosed = false
        f.minSize = NSSize(width: 900, height: 560)
        let inhalt = NSHostingController(rootView: HauptAnsicht(m: modell))
        inhalt.sceneBridgingOptions = [.toolbars]
        inhalt.sizingOptions = []
        f.contentViewController = inhalt
        f.toolbarStyle = .unified
        return f
    }

    // MARK: Position pro Bildschirm

    private func schluessel(_ s: NSScreen) -> String {
        let nr = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? s.localizedName
        return "fenster.\(nr)"
    }

    private func platzieren(_ f: NSWindow) {
        let maus = NSEvent.mouseLocation
        let schirm = NSScreen.screens.first { NSMouseInRect(maus, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let sichtbar = schirm.visibleFrame
        if let s = UserDefaults.standard.string(forKey: schluessel(schirm)) {
            var r = NSRectFromString(s)
            r.size.width = min(r.width, sichtbar.width)
            r.size.height = min(r.height, sichtbar.height)
            if !sichtbar.contains(r) {
                r.origin = NSPoint(x: sichtbar.midX - r.width / 2, y: sichtbar.midY - r.height / 2)
            }
            f.setFrame(r, display: false)
        } else {
            let w = min(1180, sichtbar.width * 0.85), h = min(780, sichtbar.height * 0.85)
            f.setFrame(NSRect(x: sichtbar.midX - w / 2, y: sichtbar.midY - h / 2, width: w, height: h), display: false)
        }
    }

    private func merken(_ f: NSWindow) {
        guard let s = f.screen else { return }
        UserDefaults.standard.set(NSStringFromRect(f.frame), forKey: schluessel(s))
    }

    func windowDidEndLiveResize(_ n: Notification) { if let f = n.object as? NSWindow { merken(f) } }
    func windowDidMove(_ n: Notification) { if let f = n.object as? NSWindow { merken(f) } }

    func windowWillClose(_ n: Notification) {
        if let f = n.object as? NSWindow { merken(f) }
        geschlossenUm = Date()
        DispatchQueue.main.async { App.dockAnpassen() }
    }
}

struct HauptAnsicht: View {
    /// Mindestbreite der linken Spalte in Suche und „KI fragen“: Die Knöpfe der Titelleiste (bis rund 367) haben darüber Platz.
    static let spalteMin: CGFloat = 380

    @ObservedObject var m: HauptModell
    @ObservedObject private var sprachwahl = Sprachwahl.shared
    @ObservedObject private var ki = KIModell.shared

    var body: some View {
        GeometryReader { geo in
            Group {
                switch m.ansicht {
                case .suche: SucheAnsicht(m: m.suche, fokusZaehler: m.fokusZaehler, oben: geo.safeAreaInsets.top)
                case .zeitleiste: ZeitleisteAnsicht(m: m.zeitleiste, oben: geo.safeAreaInsets.top)
                case .fragen: FragenAnsicht(m: m.fragen, dienst: ki.k.dienstName, fokusZaehler: m.fokusZaehler, oben: geo.safeAreaInsets.top)
                }
            }
            .ignoresSafeArea()
        }
        .tint(Farben.beere)
        .toolbar {
            // Ganz links, nicht in der Mitte: Dort schöben ihn die Knöpfe der Zeitleiste zur Seite. Er bleibt so in jeder Ansicht am selben Ort
            ToolbarItem(placement: .navigation) {
                Picker(L("Ansicht", "View"), selection: $m.ansicht) {
                    ForEach([Ansicht.suche, .zeitleiste]) { a in Label(a.titel, systemImage: a.symbol).tag(a) }
                }
                .pickerStyle(.segmented)
                .labelStyle(.titleAndIcon)
                .fixedSize()
            }
            // Abgesetzt: Links bleibt alles auf dem Gerät, hier gehen Textauszüge an einen Dienst
            if ki.k.bereit {
                ToolbarSpacer(.fixed, placement: .navigation)
                ToolbarItem(placement: .navigation) {
                    Toggle(isOn: Binding(get: { m.ansicht == .fragen }, set: { _ in m.ansicht = .fragen; m.fokusZaehler += 1 })) {
                        // Rechts mehr Luft: Der Knopf setzt den Text sonst fast an den Rand der Kapsel
                        Label { Text(Ansicht.fragen.titel).padding(.trailing, 5) } icon: { Image(systemName: Ansicht.fragen.symbol) }
                    }
                    .toggleStyle(.button)
                    .labelStyle(.titleAndIcon)
                    .fixedSize()
                    .help(L("Antwortet in ganzen Sätzen. Textauszüge gehen an \(ki.k.dienstName).", "Answers in full sentences. Text excerpts go to \(ki.k.dienstName)."))
                }
            }
        }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background {
            // ⌘1 / ⌘2 / ⌘3 schalten die Ansicht um
            Button("") { m.ansicht = .suche; m.fokusZaehler += 1 }.keyboardShortcut("1", modifiers: .command).hidden()
            Button("") { m.ansicht = .zeitleiste }.keyboardShortcut("2", modifiers: .command).hidden()
            if ki.k.bereit {
                Button("") { m.ansicht = .fragen; m.fokusZaehler += 1 }.keyboardShortcut("3", modifiers: .command).hidden()
            }
        }
        .sprachig(sprachwahl.sprache)
    }
}
