// Lesezeichen.swift – Lesezeichen der Zeitleiste: Stelle merken, Notiz ändern, wiederfinden
// Kontext: Benutzerkontext, UI. Gespeichert wird im Kern (LesezeichenSpeicher). Ein Lesezeichen hält keine Aufnahme fest, es
// verschwindet mit ihr. Notizen gehen nie an die KI.

import ChronosKern
import SwiftUI

@MainActor
final class LesezeichenModell: ObservableObject {
    static let shared = LesezeichenModell()
    @Published private(set) var alle: [Lesezeichen] = []
    @Published private(set) var fehler: String?
    private let speicher = LesezeichenSpeicher(ablage: Daten.shared.ablage)

    func laden() { ausfuehren { try $0.lesen() } }
    func setzen(_ f: FrameInfo, notiz: String) { ausfuehren { try $0.setzen(f, notiz: notiz) } }
    func entfernen(_ l: Lesezeichen) { ausfuehren { try $0.entfernen(l.id) } }

    func zu(_ f: FrameInfo?) -> Lesezeichen? { f.flatMap { f in alle.first { $0.gilt(zeit: f.zeit, displayID: f.displayID) } } }
    func auf(_ b: Bildschirm?) -> [Lesezeichen] { alle.filter { $0.displayID == b?.displayID } }

    private func ausfuehren(_ block: (LesezeichenSpeicher) throws -> [Lesezeichen]) {
        do { alle = try block(speicher); fehler = nil } catch let f as LesezeichenSpeicher.Belegt { fehler = f.localizedDescription } catch {
            fehler = L("Lesezeichen nicht lesbar oder nicht speicherbar: \(error.localizedDescription)", "Bookmarks could not be read or saved: \(error.localizedDescription)")
        }
    }
}

/// Oben das Lesezeichen zum Bild, das gerade zu sehen ist, darunter alle.
struct LesezeichenAnsicht: View {
    @ObservedObject var m: ZeitleisteModell
    @ObservedObject private var l = LesezeichenModell.shared
    @StateObject private var notiz = Lokal<String>("")
    @StateObject private var filter = Lokal<String>("")
    /// Beim Öffnen festgehalten: Neue Bilder sollen die Stelle nicht unter der Notiz wechseln.
    @StateObject private var bild = Lokal<FrameInfo?>(nil)
    @FocusState private var fokus: Bool
    var schliessen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let f = bild.v { aktuelles(f).padding(14); Divider() }
            if let t = l.fehler { Text(t).font(.caption).foregroundStyle(.red).padding(.horizontal, 14).padding(.top, 10) }
            if l.alle.isEmpty {
                Text(L("Noch keine Lesezeichen", "No Bookmarks Yet")).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                liste
            }
            Divider()
            Text(L("Ein Lesezeichen verschwindet mit seiner Aufnahme, spätestens nach \(tage) Tagen.", "A bookmark disappears with its recording, after \(tage) days at the latest."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).padding(.vertical, 9)
        }
        .frame(width: 360, height: 440)
        .onAppear {
            l.laden()
            bild.v = m.aktuell
            notiz.v = l.zu(m.aktuell)?.notiz ?? ""
            fokus = true
        }
    }

    var tage: Int { Daten.shared.konfig().retentionTage }

    func aktuelles(_ f: FrameInfo) -> some View {
        let vorhanden = l.zu(f)
        return VStack(alignment: .leading, spacing: 9) {
            Text("\(Format.zeit(f.zeit)) · \(f.appName ?? "–")").font(.headline).lineLimit(1)
            TextField(L("Notiz", "Note"), text: $notiz.v, prompt: Text(L("Notiz (freiwillig)", "Note (optional)")))
                .textFieldStyle(.roundedBorder)
                .focused($fokus)
                .onSubmit { sichern(f) }
            HStack {
                if let vorhanden {
                    Button(L("Entfernen", "Remove"), role: .destructive) { l.entfernen(vorhanden); notiz.v = "" }
                }
                Spacer()
                Button(vorhanden == nil ? L("Lesezeichen setzen", "Add Bookmark") : L("Notiz sichern", "Save Note")) { sichern(f) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    func sichern(_ f: FrameInfo) {
        l.setzen(f, notiz: notiz.v)
        if l.fehler == nil { schliessen() }
    }

    var gefiltert: [Lesezeichen] {
        let s = filter.v.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return l.alle }
        return l.alle.filter { z in [z.notiz, z.titel ?? "", z.appName ?? ""].contains { $0.localizedStandardContains(s) } }
    }

    var liste: some View {
        VStack(spacing: 0) {
            // Bei wenigen reicht ein Blick
            if l.alle.count > 5 {
                TextField(L("Lesezeichen filtern", "Filter bookmarks"), text: $filter.v, prompt: Text(L("Filtern", "Filter")))
                    .textFieldStyle(.roundedBorder).padding(.horizontal, 14).padding(.top, 10)
            }
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(gefiltert) { z in
                        HStack(spacing: 10) {
                            Button { m.springen(zu: z.zeit, displayID: z.displayID); schliessen() } label: { zeile(z) }.buttonStyle(.plain)
                            Button { l.entfernen(z) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary)
                                .help(L("Lesezeichen entfernen", "Remove bookmark")).accessibilityLabel(L("Lesezeichen entfernen", "Remove bookmark"))
                        }
                        .padding(.horizontal, 14).padding(.vertical, 6)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    func zeile(_ z: Lesezeichen) -> some View {
        let titel = z.titel?.isEmpty == false ? z.titel! : z.appName ?? "–"
        return HStack(spacing: 10) {
            Image(nsImage: AppSymbole.symbol(z.bundleID)).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(z.notiz.isEmpty ? titel : z.notiz).fontWeight(.medium).lineLimit(2)
                Text(z.notiz.isEmpty ? Format.zeit(z.zeit) : "\(Format.zeit(z.zeit)) · \(titel)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}
