// FrameAnsicht.swift – ein Frame gross, mit markierten Suchtreffern und markierbarem Text
// Kontext: Benutzerkontext, UI. Die OCR-Boxen (frame.boxes, eine Box pro Textzeile, Ursprung unten links,
// siehe docs/boxes.md) liegen als Ebene über dem Bild:
//   - Suchtreffer: Bereich des Wortes in der Zeile, geschätzt über den Zeichenanteil (Vision liefert nur
//     Zeilen), in Beere hinterlegt.
//   - Text markieren: Rechteck aufziehen, alle berührten Zeilen sind markiert. ⌘C kopiert sie.

import AppKit
import ChronosKern
import SwiftUI

struct FrameAnsicht: View {
    let bild: CGImage?
    let detail: FrameDetail?
    var hervorheben: [String] = []
    var laedt = false
    var fehler: String?
    /// Das Bild kommt noch (Uhr statt Warnzeichen).
    var wartet = false
    var leerText: String?
    @Binding var markiert: Set<Int>
    /// Freizuhaltende Höhe oben (durchsichtige Titelleiste).
    var oben: CGFloat = 0
    /// Höhe der schwebenden Bedienung unten. Passt das Bild darüber, rückt es hoch, sonst läuft es darunter durch.
    var verdeckt: CGFloat = 0
    var rand: CGFloat = 0

    @StateObject private var ziehen = Lokal<CGRect?>(nil)

    var body: some View {
        GeometryReader { geo in
            let rahmen = bildRahmen(in: geo.size)
            ZStack(alignment: .topLeading) {
                Fenstergrund() // nur das Bild selbst ist deckend
                if let bild {
                    Image(decorative: bild, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: rahmen.width, height: rahmen.height)
                        .clipShape(.rect(cornerRadius: rand > 0 ? 10 : 0))
                        .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
                        .offset(x: rahmen.minX, y: rahmen.minY)
                    ebenen(rahmen)
                } else if laedt {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: fehler == nil ? "photo" : wartet ? "clock" : "exclamationmark.triangle")
                            .font(.largeTitle).foregroundStyle(.tertiary)
                        Text(fehler ?? leerText ?? L("Kein Frame gewählt", "No frame selected")).foregroundStyle(.secondary).font(.callout)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let z = ziehen.v {
                    Rectangle().strokeBorder(Farben.beere, lineWidth: 1)
                        .background(Farben.beere.opacity(0.08))
                        .frame(width: z.width, height: z.height).offset(x: z.minX, y: z.minY)
                }
            }
            .contentShape(Rectangle())
            .gesture(markierGeste(rahmen))
            .onTapGesture(count: 1) { markiert.removeAll() }
        }
        .clipped()
        .onCopyCommand {
            guard let t = markierterText, !t.isEmpty else { return [] }
            return [NSItemProvider(object: t as NSString)]
        }
    }

    var boxen: [TextBox] { detail?.boxen ?? [] }

    /// Markierte Zeilen in Lesereihenfolge.
    var markierterText: String? {
        guard !markiert.isEmpty else { return nil }
        return OCRErgebnis(boxen: markiert.sorted().compactMap { boxen.indices.contains($0) ? boxen[$0] : nil }).text
    }

    func bildRahmen(in g: CGSize) -> CGRect {
        guard let bild, g.width > 0, g.height > 0 else { return .zero }
        let w = max(1, g.width - 2 * rand), h = max(1, g.height - oben - 2 * rand)
        let s = min(w / CGFloat(bild.width), h / CGFloat(bild.height))
        let bw = CGFloat(bild.width) * s, bh = CGFloat(bild.height) * s
        return CGRect(x: (g.width - bw) / 2, y: oben + rand + max(0, (h - verdeckt - bh) / 2), width: bw, height: bh)
    }

    /// Box (normalisiert, Ursprung unten links) → Rechteck in der Ansicht.
    static func rechteck(_ b: TextBox, in r: CGRect) -> CGRect {
        CGRect(x: r.minX + b.x * r.width, y: r.minY + (1 - b.y - b.h) * r.height, width: b.w * r.width, height: b.h * r.height)
    }

    /// Bereiche der Suchbegriffe innerhalb einer Zeile (Schätzung über den Zeichenanteil).
    static func trefferBereiche(_ b: TextBox, woerter begriffe: [String]) -> [ClosedRange<Double>] {
        var r: [ClosedRange<Double>] = []
        for begriff in begriffe { r += bereiche(b, [begriff]) }
        return r
    }

    static func bereiche(_ b: TextBox, _ woerter: [String]) -> [ClosedRange<Double>] {
        let t = b.t.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        let n = Double(max(1, t.count))
        var r: [ClosedRange<Double>] = []
        for w in woerter {
            let wort = w.folding(options: .diacriticInsensitive, locale: nil)
            guard !wort.isEmpty else { continue }
            var suche = t.startIndex..<t.endIndex
            while let f = t.range(of: wort, range: suche) {
                let a = Double(t.distance(from: t.startIndex, to: f.lowerBound)) / n
                let e = Double(t.distance(from: t.startIndex, to: f.upperBound)) / n
                r.append(a...e)
                suche = f.upperBound..<t.endIndex
            }
        }
        return r
    }

    /// Begriffe, die im Frame als Ganzes vorkommen, bleiben ganz; die übrigen werden in Wörter zerlegt.
    var hervorhebenImFrame: [String] {
        let zeilen = boxen.map { $0.t.lowercased().folding(options: .diacriticInsensitive, locale: nil) }
        return hervorheben.flatMap { b -> [String] in
            let f = b.folding(options: .diacriticInsensitive, locale: nil)
            return zeilen.contains { $0.contains(f) } ? [b] : Suchanfrage.woerter(b)
        }
    }

    @ViewBuilder func ebenen(_ r: CGRect) -> some View {
        let woerter = hervorhebenImFrame
        ForEach(Array(boxen.enumerated()), id: \.offset) { i, b in
            let z = Self.rechteck(b, in: r)
            if markiert.contains(i) {
                Rectangle().fill(Color.accentColor.opacity(0.28))
                    .frame(width: z.width + 4, height: z.height + 2).offset(x: z.minX - 2, y: z.minY - 1)
            }
            if !woerter.isEmpty {
                ForEach(Array(Self.trefferBereiche(b, woerter: woerter).enumerated()), id: \.offset) { _, bereich in
                    let x = z.minX + z.width * bereich.lowerBound
                    let w = max(4, z.width * (bereich.upperBound - bereich.lowerBound))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Farben.beere.opacity(0.28))
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Farben.beere, lineWidth: 1.5))
                        .frame(width: w + 4, height: z.height + 4).offset(x: x - 2, y: z.minY - 2)
                }
            }
        }
    }

    func markierGeste(_ r: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { g in
                let rect = CGRect(x: min(g.startLocation.x, g.location.x), y: min(g.startLocation.y, g.location.y),
                                  width: abs(g.location.x - g.startLocation.x), height: abs(g.location.y - g.startLocation.y))
                ziehen.v = rect
                markiert = Set(boxen.indices.filter { Self.rechteck(boxen[$0], in: r).intersects(rect) })
            }
            .onEnded { _ in ziehen.v = nil }
    }
}

/// Knöpfe zu einem Frame: Text kopieren, Bild kopieren, als PNG sichern. Ohne eigenen Rahmen, damit sie in der
/// Titelleiste (Zeitleiste) und in der Glas-Leiste (Suche) gleich funktionieren.
struct FrameKnoepfe: View {
    let bild: CGImage?
    let detail: FrameDetail?
    let markiert: Set<Int>

    var body: some View {
        let textTitel = markiert.isEmpty ? L("Ganzen Text kopieren", "Copy all text") : L("Markierung kopieren", "Copy selection")
        Button {
            guard let d = detail else { return }
            let t = markiert.isEmpty ? d.text
                : OCRErgebnis(boxen: markiert.sorted().compactMap { d.boxen.indices.contains($0) ? d.boxen[$0] : nil }).text
            BildAktionen.text(t)
        } label: { Label(textTitel, systemImage: "doc.on.doc") }
            .disabled(detail?.boxen.isEmpty ?? true)
            .help(L("\(textTitel). Markieren: im Bild ein Rechteck aufziehen, ⌘C kopiert", "\(textTitel). To select: drag a rectangle in the image, ⌘C copies"))
        Button { if let bild { BildAktionen.kopieren(bild) } } label: { Label(L("Bild kopieren", "Copy image"), systemImage: "photo.on.rectangle") }
            .disabled(bild == nil).help(L("Bild kopieren", "Copy image"))
        Button {
            if let bild, let d = detail { BildAktionen.sichern(bild, vorschlag: BildAktionen.dateiname(d.info)) }
        } label: { Label(L("Als PNG sichern …", "Save as PNG …"), systemImage: "square.and.arrow.down") }
            .disabled(bild == nil).help(L("Als PNG sichern", "Save as PNG"))
    }
}

/// Grosse Vorschau mit schwebender Aktionsleiste (rechte Spalte von Suche und Fragen).
struct FrameVorschau: View {
    @ObservedObject var m: VorschauModell
    var hervorheben: [String] = []
    /// Höhe der durchsichtigen Titelleiste.
    var oben: CGFloat
    /// ↩ springt in die Zeitleiste. Aus, solange ↩ etwas anderes tut (Frage senden).
    var eingabetaste = true
    var leerText: String?
    var zurZeitleiste: () -> Void
    /// Zu Beginn sichtbar, danach nur noch, solange die Maus über der Vorschau ist.
    @StateObject private var aktionenZeigen = Lokal<Bool>(true)
    @Environment(\.accessibilityReduceMotion) private var ruhig
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        FrameAnsicht(bild: m.bild, detail: m.detail, hervorheben: hervorheben,
                     laedt: m.laedt, fehler: m.fehler, leerText: leerText, markiert: $m.markiert,
                     oben: oben, verdeckt: 68, rand: 20)
            .overlay(alignment: .bottom) {
                if m.id != nil {
                    let sichtbar = aktionenZeigen.v || !m.markiert.isEmpty || voiceOver
                    ViewThatFits(in: .horizontal) {
                        aktionsleiste(mitInfo: true)
                        aktionsleiste(mitInfo: false)
                    }
                    .padding(.bottom, 18)
                    .padding(.horizontal, 12)
                    .opacity(sichtbar ? 1 : 0)
                    .animation(ruhig ? nil : .easeOut(duration: 0.15), value: sichtbar)
                }
            }
            .onHover { aktionenZeigen.v = $0 }
    }

    func aktionsleiste(mitInfo: Bool) -> some View {
        HStack(spacing: 12) {
            if mitInfo, let d = m.detail {
                HStack(spacing: 8) {
                    Image(nsImage: AppSymbole.symbol(d.info.bundleID)).resizable().frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(d.info.fensterTitel ?? d.info.appName ?? "–").font(.callout.weight(.medium)).lineLimit(1)
                        Text(Format.zeit(d.info.zeit) + (d.ocrStatus == 0 ? L(" · Texterkennung ausstehend", " · text recognition pending") : ""))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    }
                    .frame(maxWidth: 220, alignment: .leading)
                }
                .fixedSize()
            }
            HStack(spacing: 14) { FrameKnoepfe(bild: m.bild, detail: m.detail, markiert: m.markiert) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .font(.title3)
                .tint(.primary)
            Button(action: zurZeitleiste) {
                Text(L("In der Zeitleiste zeigen", "Show in Timeline") + (eingabetaste ? "  ↩" : ""))
            }
            .keyboardShortcut(eingabetaste ? KeyboardShortcut(.return, modifiers: []) : nil)
            .buttonStyle(ChipStil(gewaehlt: true))
            .accessibilityLabel(L("In der Zeitleiste zeigen", "Show in Timeline"))
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 44)
        .fixedSize(horizontal: true, vertical: false)
        .glassEffect(.regular, in: .capsule)
    }
}
