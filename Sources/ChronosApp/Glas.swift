// Glas.swift – Bausteine des Looks: Chips, umbrechende Reihe, Miniatur, Hintergrund des Fensters
// Kontext: Benutzerkontext, UI. Regeln (docs/gui-design.md, „Look“): Bedienelemente über dem Bild sind Glas
// (glassEffect, ab macOS 26), hinter Listen und Fliesstext liegt Milchglas mit Schleier (Fenstergrund). Farben
// kommen vom System oder aus `Farben`, jede mit einem Wert für Hell und Dunkel.

import AppKit
import ChronosKern
import SwiftUI

/// Filter-Chip: gewählt in Beere, sonst dezent gefüllt.
struct ChipStil: ButtonStyle {
    var gewaehlt = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(gewaehlt ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(gewaehlt ? AnyShapeStyle(Farben.beere) : AnyShapeStyle(.quaternary), in: .capsule)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Reihe, die bei Platzmangel umbricht.
struct Umbruch: Layout {
    var abstand: CGFloat = 6

    private func anordnen(_ breite: CGFloat, _ teile: Subviews) -> (CGSize, [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, zeile: CGFloat = 0, max: CGFloat = 0
        var punkte: [CGPoint] = []
        for t in teile {
            let g = t.sizeThatFits(.unspecified)
            if x > 0, x + g.width > breite { x = 0; y += zeile + abstand; zeile = 0 }
            punkte.append(CGPoint(x: x, y: y))
            x += g.width + abstand
            zeile = Swift.max(zeile, g.height)
            max = Swift.max(max, x - abstand)
        }
        return (CGSize(width: max, height: y + zeile), punkte)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        anordnen(proposal.width ?? .infinity, subviews).0
    }

    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (t, p) in zip(subviews, anordnen(r.width, subviews).1) {
            t.place(at: CGPoint(x: r.minX + p.x, y: r.minY + p.y), proposal: .unspecified)
        }
    }
}

/// Kleines Bild eines Frames. Lädt erst, wenn es sichtbar ist, und bricht ab, wenn es verschwindet.
struct Miniatur: View {
    let id: Int64
    var frame: FrameInfo?
    let bundleID: String?
    /// Wartezeit vor dem Dekodieren (beim Fahren über die Zeitleiste nicht jeden Frame holen).
    var warten: UInt64 = 0
    @StateObject private var bild = Lokal<CGImage?>(nil)

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let b = bild.v {
                Image(decorative: b, scale: 1).resizable().interpolation(.medium).scaledToFill()
            } else {
                Image(nsImage: AppSymbole.symbol(bundleID)).resizable().frame(width: 22, height: 22).opacity(0.6)
            }
        }
        .accessibilityHidden(true)
        .task(id: id) {
            let daten = Daten.shared
            if warten > 0 { try? await Task.sleep(nanoseconds: warten) }
            if Task.isCancelled { return }
            let id = id
            var info = frame
            if info == nil { info = await Task.detached(priority: .utility) { (try? daten.leser?.detail(id))?.info }.value }
            guard let info, !Task.isCancelled else { return }
            let b = try? await daten.miniaturen.bild(info)
            if !Task.isCancelled { bild.v = b }
        }
    }
}

/// Milchglas, das weichgezeichnet zeigt, was hinter dem Fenster liegt. „Transparenz reduzieren“ macht es von selbst deckend.
private struct Milchglas: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .underWindowBackground
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// Hintergrund des Hauptfensters, hinter dem Text und rund um das Bild. Der Schleier hält Text auch vor einem bunten Schreibtisch lesbar.
struct Fenstergrund: View {
    var body: some View {
        Milchglas().overlay(Color(nsColor: .windowBackgroundColor).opacity(0.2))
    }
}
