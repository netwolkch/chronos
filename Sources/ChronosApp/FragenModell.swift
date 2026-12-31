// FragenModell.swift – Zustand der Ansicht „KI fragen“: Gespräch mit der KI über die eigenen Aufnahmen
// Kontext: Benutzerkontext, UI. Ablauf und Schutz liegen im Kern (KIGespraech, KIWerkzeuge). Das Gespräch wird nicht
// gespeichert: Es verschwindet mit „Neue Frage“, nach 5 Minuten geschlossenem Fenster und beim Beenden (Design Q9).

import ChronosKern
import SwiftUI

struct FrageEintrag: Identifiable, Equatable {
    enum Zustand: Equatable { case laeuft, fertig, abgebrochen, fehler(String) }
    let id: Int
    let frage: String
    /// Ab hier kennt die KI die Fragen davor nicht mehr (Zeitraum, Dienst oder „Nicht für KI“ geändert).
    var neuerAnfang = false
    var zustand = Zustand.laeuft
    /// Antwort als Markdown, Verweise als nummerierte Links.
    var antwort = ""
    var belege: [KIBeleg] = []
    var gesendet: [KIGesendet] = []
    var grenze = false
    var abgeschnitten = false
}

@MainActor
final class FragenModell: ObservableObject {
    @Published var text = ""
    @Published var zeitraum = Zeitraum.alles
    @Published var eigenVon = Calendar.current.date(byAdding: .day, value: -7, to: Date())!
    @Published var eigenBis = Date()
    @Published private(set) var verlauf: [FrageEintrag] = []
    @Published private(set) var auswahl: Int64?
    let vorschau = VorschauModell()
    var springen: (Double, String?) -> Void = { _, _ in }

    var laeuft: Bool { verlauf.last?.zustand == .laeuft }

    private var aufgabe: Task<Void, Never>?
    private var gespraech: KIGespraech?
    /// Womit `gespraech` begonnen hat. Ändert sich etwas davon, fängt die nächste Frage neu an.
    private var grundlage: Grundlage?
    private var zaehler = 0

    private struct Grundlage: Equatable {
        var basis: String?, schluessel: Int, modell: String, schnittstelle: Schnittstelle, sperre: KISperre
        var zeitraum: Zeitraum, von: Double, bis: Double?
    }

    // MARK: Fragen

    func senden() {
        let f = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !f.isEmpty, !laeuft else { return }
        text = ""
        fragen(f)
    }

    func weitersuchen() { fragen(L("Such weiter.", "Keep searching.")) }

    func nochmals() {
        guard let e = verlauf.last, !laeuft else { return }
        fragen(e.frage)
    }

    private func fragen(_ frage: String) {
        guard !laeuft else { return }
        zaehler += 1
        let nr = zaehler
        verlauf.append(FrageEintrag(id: nr, frage: frage))
        let vorherige = aufgabe
        aufgabe = Task {
            // Eine abgebrochene Frage räumt zuerst auf: Beide arbeiten am selben Verlauf
            await vorherige?.value
            do {
                let g = try await vorbereiten(nr)
                let puffer = Puffer { self.uebernehmen(nr, $0, g) }
                let r = try await g.fragen(frage, hinweis: hinweis) { puffer.neu($0) }
                puffer.schliessen()
                aendern(nr) { e in
                    zeigen(r.text, in: &e, g)
                    e.gesendet = puffer.stand.gesendet
                    e.grenze = r.grenze
                    e.abgeschnitten = r.abgeschnitten
                    e.zustand = .fertig
                }
                if let b = verlauf.last?.belege.first, verlauf.last?.id == nr { waehlen(b.id) }
            } catch is CancellationError {
                aendern(nr) { $0.zustand = .abgebrochen }
            } catch {
                aendern(nr) { $0.zustand = .fehler(KIModell.text(error)) }
            }
        }
    }

    func stoppen() {
        aufgabe?.cancel()
        if laeuft { verlauf[verlauf.count - 1].zustand = .abgebrochen }
    }

    func neueFrage() {
        aufgabe?.cancel()
        aufgabe = nil
        verlauf = []
        gespraech = nil
        grundlage = nil
        text = ""
        zeitraum = .alles
        waehlen(nil)
    }

    /// Das laufende Gespräch oder ein neues, wenn sich die Grundlage geändert hat.
    private func vorbereiten(_ nr: Int) async throws -> KIGespraech {
        let ki = KIModell.shared.k
        let b = zeitraum.bereich(von: eigenVon, bis: eigenBis)
        let sperre = try KISperre.laden(ki: ki, ablage: Daten.shared.ablage)
        let g = Grundlage(basis: ki.adresse?.basis, schluessel: KIModell.shared.schluesselStand, modell: ki.modell, schnittstelle: ki.schnittstelle,
                          sperre: sperre, zeitraum: zeitraum, von: b.0,
                          bis: zeitraum == .eigen || zeitraum == .gestern ? b.1 : nil)
        if let alt = gespraech, g == grundlage {
            alt.werkzeuge.eingrenzen(von: b.0, bis: b.1, sperre: g.sperre)
            return alt
        }
        let tuer = try await KIModell.shared.tuer()
        let ablage = Daten.shared.ablage
        guard FileManager.default.fileExists(atPath: ablage.datenbank.path) else {
            throw KIFehler.dienst(0, L("Es gibt noch keine Aufnahmen.", "There are no recordings yet."))
        }
        let w = try KIWerkzeuge(ablage: ablage)
        w.eingrenzen(von: b.0, bis: b.1, sperre: g.sperre)
        try Task.checkCancellation()
        let neu = KIGespraech(tuer: tuer, werkzeuge: w)
        if gespraech != nil { aendern(nr) { $0.neuerAnfang = true } }
        gespraech = neu
        grundlage = g
        return neu
    }

    /// Datum, Zeitzone und Grenze für die KI. Steht bei jeder Frage, damit „gestern“ stimmt.
    private var hinweis: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_CH")
        f.dateFormat = "EEEE, d. MMMM yyyy, HH:mm"
        var t = "Jetzt ist \(f.string(from: Date())), Zeitzone \(TimeZone.current.identifier)."
        if zeitraum != .alles {
            let b = zeitraum.bereich(von: eigenVon, bis: eigenBis)
            f.dateFormat = "dd.MM.yyyy HH:mm"
            t += " Durchsuchbar ist nur der Zeitraum von \(f.string(from: Date(timeIntervalSince1970: b.0))) bis "
                + (zeitraum == .eigen || zeitraum == .gestern ? f.string(from: Date(timeIntervalSince1970: b.1)) : "jetzt") + "."
        }
        return t
    }

    // MARK: Antwort anzeigen

    private func aendern(_ nr: Int, _ tun: (inout FrageEintrag) -> Void) {
        guard let i = verlauf.firstIndex(where: { $0.id == nr }), verlauf[i].zustand == .laeuft else { return }
        tun(&verlauf[i])
    }

    private func uebernehmen(_ nr: Int, _ s: Puffer.Stand, _ g: KIGespraech) {
        aendern(nr) { e in
            zeigen(s.text, in: &e, g)
            e.gesendet = s.gesendet
        }
    }

    private func zeigen(_ text: String, in e: inout FrageEintrag, _ g: KIGespraech) {
        let gefunden = g.werkzeuge.gefunden
        let r = KIVerweise.aufloesen(text, bekannt: Set(gefunden.keys))
        e.antwort = r.text
        e.belege = r.ids.compactMap { gefunden[$0] }
    }

    /// Sammelt, was eintrifft, und meldet es höchstens rund 15-mal pro Sekunde.
    private final class Puffer: @unchecked Sendable {
        struct Stand { var text = ""; var gesendet: [KIGesendet] = [] }
        private let lock = NSLock()
        private var _stand = Stand()
        private var geplant = false, zu = false
        private let melden: @MainActor (Stand) -> Void
        init(_ melden: @escaping @MainActor (Stand) -> Void) { self.melden = melden }

        var stand: Stand { lock.lock(); defer { lock.unlock() }; return _stand }

        func neu(_ e: KIEreignis) {
            lock.lock(); defer { lock.unlock() }
            switch e {
            case let .text(t): _stand.text += t
            case .verwerfen: _stand.text = ""
            case let .gesendet(g): _stand.gesendet.append(g)
            }
            guard !geplant, !zu else { return }
            geplant = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 65_000_000)
                if let s = self.abholen() { self.melden(s) }
            }
        }

        private func abholen() -> Stand? {
            lock.lock(); defer { lock.unlock() }
            geplant = false
            return zu ? nil : _stand
        }

        func schliessen() { lock.lock(); zu = true; lock.unlock() }
    }

    // MARK: Belege

    /// Belege aller Antworten, für die Pfeiltasten.
    private var alleBelege: [KIBeleg] { verlauf.flatMap(\.belege) }

    func waehlen(_ id: Int64?) {
        guard id != auswahl else { return }
        auswahl = id
        vorschau.zeigen(id)
    }

    /// Aus einem Link in einer Antwort: nur Frames, die die Werkzeuge in diesem Gespräch geliefert haben (wie unter
    /// Windows). Eine Antwort kann sonst auf einen Frame zeigen, den die KI-Sperre ausgefiltert hat.
    func belegWaehlen(_ id: Int64) {
        guard alleBelege.contains(where: { $0.id == id }) else { return }
        waehlen(id)
    }

    func auswahlVerschieben(_ schritt: Int) {
        let b = alleBelege
        guard !b.isEmpty else { return }
        guard let i = b.firstIndex(where: { $0.id == auswahl }) else { waehlen(b.last?.id); return }
        waehlen(b[max(0, min(b.count - 1, i + schritt))].id)
    }

    func zurZeitleiste() {
        guard let b = alleBelege.first(where: { $0.id == auswahl }) else { return }
        springen(b.zeit, b.displayID)
    }
}
