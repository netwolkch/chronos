// UebersichtAnsicht.swift – Tagesübersicht: Zeit pro App und Fenster, zum Kopieren oder als CSV. Umschaltbar auf Projekte (ProjekteAnsicht)
// Kontext: Benutzerkontext, UI. Rechnet im Kern (Tagesuebersicht) mit den Frames der Zeitleiste, ohne KI und ohne Verbindung.
// Gilt für den gewählten Bildschirm, wie die Zeitleiste.

import AppKit
import ChronosKern
import SwiftUI
import UniformTypeIdentifiers

struct UebersichtAnsicht: View {
    @ObservedObject var m: ZeitleisteModell
    @StateObject private var offen = Lokal<Set<String>>([])
    @StateObject private var kopiert = Lokal<Bool>(false)
    @ObservedObject private var projekte = ProjektModell.shared
    @ObservedObject private var ki = KIModell.shared

    var body: some View {
        let u = Tagesuebersicht(frames: m.frames)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.tag(m.tag)).font(.headline)
                    if m.bildschirme.count > 1, let b = m.bildschirm { Text(b.anzeige).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Text(Tagesuebersicht.dauer(u.sekunden)).font(.title3.weight(.semibold)).monospacedDigit()
            }
            .padding(14)
            // Projekte gibt es mit eingerichteter KI, oder wenn schon etwas gemerkt ist
            let mitProjekten = ki.k.bereit || !projekte.regeln.isEmpty
            if mitProjekten {
                Picker(L("Gliederung", "Group by"), selection: $projekte.nachProjekt) {
                    Text(L("Nach App", "By App")).tag(false)
                    Text(L("Nach Projekt", "By Project")).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
                .padding(.horizontal, 14).padding(.bottom, 12)
            }
            Divider()
            if mitProjekten, projekte.nachProjekt { ProjekteAnsicht(m: m) } else { nachApp(u) }
        }
        .frame(width: 400, height: 480)
        .onAppear { projekte.laden() }
    }

    @ViewBuilder func nachApp(_ u: Tagesuebersicht) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(u.apps) { a in app(a, u.apps.first?.sekunden ?? 1) }
            }
            .padding(.vertical, 8)
        }
        Divider()
        HStack {
            Button(kopiert.v ? L("Kopiert", "Copied") : L("Kopieren", "Copy")) {
                BildAktionen.text(u.text(titel: Format.tag(m.tag)))
                kopiert.v = true
            }
            Button(L("Als CSV sichern …", "Save as CSV …")) { sichern(u) }
            Spacer()
        }
        .padding(.horizontal, 14).padding(.top, 11)
        Text(L("Gezählt wird das vorderste Fenster, solange aufgenommen wurde.", "Counts the frontmost window while recording was on."))
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.top, 7).padding(.bottom, 11)
    }

    @ViewBuilder func app(_ a: Tagesuebersicht.App, _ laengste: Double) -> some View {
        let auf = offen.v.contains(a.id)
        Button { if auf { offen.v.remove(a.id) } else { offen.v.insert(a.id) } } label: {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(auf ? 90 : 0))
                Image(nsImage: AppSymbole.symbol(a.bundleID)).resizable().frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(a.name).fontWeight(.medium).lineLimit(1)
                        Spacer()
                        Text(Tagesuebersicht.dauer(a.sekunden)).monospacedDigit()
                    }
                    GeometryReader { g in
                        Capsule().fill(Farben.app(a.bundleID ?? a.name)).frame(width: max(3, g.size.width * a.sekunden / max(1, laengste)))
                    }
                    .frame(height: 5)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(a.name), \(Tagesuebersicht.dauer(a.sekunden))")
        .accessibilityHint(auf ? L("Fenster ausblenden", "Hide windows") : L("Fenster anzeigen", "Show windows"))
        if auf {
            let w = a.wichtigste()
            VStack(spacing: 4) {
                ForEach(w.fenster, id: \.titel) { zeile(Tagesuebersicht.fensterName($0.titel), $0.sekunden) }
                if w.uebrige > 0 { zeile(Tagesuebersicht.uebrigeText(w.uebrige), w.sekunden) }
            }
            .padding(.leading, 66).padding(.trailing, 14).padding(.bottom, 6)
        }
    }

    func zeile(_ titel: String, _ sekunden: Double) -> some View {
        HStack {
            Text(titel).lineLimit(1).truncationMode(.middle).help(titel)
            Spacer()
            Text(Tagesuebersicht.dauer(sekunden)).monospacedDigit().fixedSize()
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    func sichern(_ u: Tagesuebersicht) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Chronos \(f.string(from: m.tag)).csv"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Mit BOM, sonst zeigt Excel Umlaute falsch
        do { try Data(("\u{FEFF}" + u.csv()).utf8).write(to: url, options: .atomic) } catch {
            let a = NSAlert()
            a.messageText = L("Die Übersicht liess sich nicht sichern", "The Overview Could Not Be Saved")
            a.informativeText = error.localizedDescription
            a.runModal()
        }
    }
}
