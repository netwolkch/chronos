// Modelle.swift – Zustand von Suche, Zeitleiste und Vorschau (ein Fenster, drei Ansichten; Fragen: FragenModell.swift)
// Kontext: Benutzerkontext, UI. Datenbankabfragen und Video-Dekodierung laufen ausserhalb des Main-Threads.

import AppKit
import ChronosKern
import Combine
import SwiftUI

enum Ansicht: String, CaseIterable, Identifiable {
    case suche, zeitleiste, fragen
    var id: String { rawValue }
    var titel: String {
        switch self {
        case .suche: return L("Suche", "Search")
        case .zeitleiste: return L("Zeitleiste", "Timeline")
        case .fragen: return L("KI fragen", "Ask AI")
        }
    }
    var symbol: String {
        switch self {
        case .suche: return "magnifyingglass"
        case .zeitleiste: return "clock.arrow.circlepath"
        case .fragen: return "sparkles"
        }
    }
}

@MainActor
final class HauptModell: ObservableObject {
    @Published var ansicht: Ansicht = .suche
    let suche = SucheModell()
    let zeitleiste = ZeitleisteModell()
    let fragen = FragenModell()
    /// Wird gesetzt, wenn das Fenster nach mehr als 5 Minuten neu öffnet (Suchfeld fokussieren).
    @Published var fokusZaehler = 0
    private var beobachtung: AnyCancellable?

    init() {
        let springen: (Double, String?) -> Void = { [weak self] t, display in
            guard let self else { return }
            self.zeitleiste.springen(zu: t, displayID: display)
            self.ansicht = .zeitleiste
        }
        suche.springen = springen
        fragen.springen = springen
        // Nur vorbereiten: Gesendet wird erst, wenn der Benutzer es selbst tut
        suche.kiFragen = { [weak self] text in
            guard let self else { return }
            self.fragen.text = text
            self.ansicht = .fragen
            self.fokusZaehler += 1
        }
        // KI ausgeschaltet oder Adresse nicht mehr bestätigt: laufende Frage abbrechen, Ansicht verschwindet
        beobachtung = KIModell.shared.$k.map(\.bereit).removeDuplicates().sink { [weak self] bereit in
            guard let self, !bereit else { return }
            self.fragen.neueFrage()
            ProjektModell.shared.verwerfen()
            if self.ansicht == .fragen { self.ansicht = .suche }
        }
    }

    /// Nach dem Löschen: nichts mehr zeigen, was es nicht mehr gibt, auch nicht aus dem Zwischenspeicher.
    func nachLoeschen() {
        Daten.shared.dekoder.leeren()
        Daten.shared.miniaturen.leeren()
        suche.planen()
        zeitleiste.laden(behalteZeit: zeitleiste.aktuelleZeit)
        LesezeichenModell.shared.laden()
        ProjektModell.shared.verwerfen()
    }

    func frisch() {
        suche.zuruecksetzen()
        fragen.neueFrage()
        ProjektModell.shared.verwerfen()
        zeitleiste.zuJetzt()
        fokusZaehler += 1
    }
}

// MARK: Suche

enum Zeitraum: String, CaseIterable, Identifiable {
    case heute, gestern, sieben, dreissig, alles, eigen
    var id: String { rawValue }
    var titel: String {
        switch self {
        case .heute: return L("Heute", "Today")
        case .gestern: return L("Gestern", "Yesterday")
        case .sieben: return L("7 Tage", "7 days")
        case .dreissig: return L("30 Tage", "30 days")
        case .alles: return L("Alles", "All")
        case .eigen: return L("Eigener", "Custom")
        }
    }

    /// Beginn und Ende in Sekunden. `von`/`bis` gelten nur für den eigenen Zeitraum.
    func bereich(von: Date, bis: Date) -> (Double, Double) {
        let k = Calendar.current
        let jetzt = Date()
        let heute = k.startOfDay(for: jetzt)
        let ende = jetzt.timeIntervalSince1970 + 3600
        switch self {
        case .heute: return (heute.timeIntervalSince1970, ende)
        case .gestern: return (k.date(byAdding: .day, value: -1, to: heute)!.timeIntervalSince1970, heute.timeIntervalSince1970)
        case .sieben: return (k.date(byAdding: .day, value: -7, to: heute)!.timeIntervalSince1970, ende)
        case .dreissig: return (k.date(byAdding: .day, value: -30, to: heute)!.timeIntervalSince1970, ende)
        case .alles: return (0, ende)
        case .eigen:
            return (k.startOfDay(for: von).timeIntervalSince1970,
                    k.date(byAdding: .day, value: 1, to: k.startOfDay(for: bis))!.timeIntervalSince1970)
        }
    }
}

/// Grosse Vorschau eines Frames: Text, Boxen und Bild (Suche und Fragen).
@MainActor
final class VorschauModell: ObservableObject {
    @Published private(set) var id: Int64?
    @Published private(set) var detail: FrameDetail?
    @Published private(set) var bild: CGImage?
    @Published private(set) var laedt = false
    @Published private(set) var fehler: String?
    @Published var markiert: Set<Int> = []
    private var aufgabe: Task<Void, Never>?
    private let daten = Daten.shared

    /// Zeigt den Frame; danach werden die Bilder von `nachbarn` vorgeladen, damit Pfeiltasten flüssig sind.
    func zeigen(_ neu: Int64?, nachbarn: @escaping () -> [Int64] = { [] }) {
        aufgabe?.cancel()
        id = neu
        markiert = []
        guard let neu else { detail = nil; bild = nil; fehler = nil; laedt = false; return }
        laedt = true
        fehler = nil
        aufgabe = Task { [daten] in
            let d = await Task.detached(priority: .userInitiated) { try? daten.leser?.detail(neu) }.value
            if Task.isCancelled { return }
            detail = d ?? nil
            guard let d else { bild = nil; laedt = false; fehler = L("Frame nicht mehr vorhanden", "Frame no longer exists"); return }
            if let b = daten.dekoder.zwischengespeichert(d.info) { bild = b } else { bild = nil }
            do {
                let b = try await daten.dekoder.bild(d.info)
                if Task.isCancelled { return }
                bild = b
            } catch {
                if Task.isCancelled { return }
                fehler = bildFehlerText(d.info)
            }
            laedt = false
            let ids = nachbarn()
            Task.detached(priority: .utility) {
                daten.dekoder.vorladen(ids.compactMap { try? daten.leser?.detail($0)?.info })
            }
        }
    }
}

@MainActor
final class SucheModell: ObservableObject {
    @Published var text = "" { didSet { if text != oldValue { planen() } } }
    @Published var zeitraum: Zeitraum = .sieben { didSet { planen(); appsLaden() } }
    @Published var eigenVon = Calendar.current.date(byAdding: .day, value: -7, to: Date())! { didSet { if zeitraum == .eigen { planen(); appsLaden() } } }
    @Published var eigenBis = Date() { didSet { if zeitraum == .eigen { planen(); appsLaden() } } }
    @Published var appFilter: Set<String> = [] { didSet { planen() } }
    @Published private(set) var apps: [AppAnzahl] = []
    @Published private(set) var treffer: [Treffer] = []
    /// Treffer im selben Fenster kurz hintereinander, als eine Zeile der Liste (Design Q7).
    @Published private(set) var gruppen: [TrefferGruppe] = []
    @Published var auswahl: Int64? { didSet { if auswahl != oldValue { vorschau.zeigen(auswahl) { [weak self] in self?.nachbarn ?? [] } } } }
    @Published private(set) var laedt = false
    @Published private(set) var fehler: String?
    let vorschau = VorschauModell()

    var springen: (Double, String?) -> Void = { _, _ in }
    /// Übergibt den Suchtext an „KI fragen“, ohne ihn zu senden.
    var kiFragen: (String) -> Void = { _ in }
    private var suchAufgabe: Task<Void, Never>?
    private let daten = Daten.shared

    var anfrage: Suchanfrage { .lesen(text) }

    var bereich: (Double, Double) { zeitraum.bereich(von: eigenVon, bis: eigenBis) }

    func zuruecksetzen() {
        text = ""
        appFilter = []
        treffer = []
        gruppen = []
        auswahl = nil
        appsLaden()
    }

    /// Sucht 200 ms nach der letzten Eingabe.
    func planen() {
        suchAufgabe?.cancel()
        let a = anfrage, b = bereich, f = appFilter
        guard !a.istLeer || !f.isEmpty else {
            treffer = []; gruppen = []; auswahl = nil; laedt = false; fehler = nil
            return
        }
        laedt = true
        suchAufgabe = Task { [daten] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Task.isCancelled { return }
            let ergebnis: Result<[Treffer], Error> = await Task.detached(priority: .userInitiated) {
                guard let l = daten.leser else { return .success([]) }
                // Ohne Suchbegriff, nur mit App-Filter: neueste Texte der gewählten Apps
                return Result { try l.suchen(a, von: b.0, bis: b.1, apps: f) }
            }.value
            if Task.isCancelled { return }
            laedt = false
            switch ergebnis {
            case let .success(t):
                fehler = nil
                treffer = t
                gruppen = TrefferGruppe.bilden(t)
                if !gruppen.contains(where: { $0.id == auswahl }) { auswahl = gruppen.first?.id }
            case let .failure(e):
                fehler = L("Suche fehlgeschlagen: \(e)", "Search failed: \(e)")
                treffer = []
                gruppen = []
            }
        }
    }

    func appsLaden() {
        let b = bereich
        Task { [daten] in
            let a = await Task.detached(priority: .utility) { (try? daten.leser?.apps(von: b.0, bis: b.1)) ?? [] }.value
            apps = a
        }
    }

    func auswahlVerschieben(_ schritt: Int) {
        guard !gruppen.isEmpty else { return }
        let i = gruppen.firstIndex { $0.id == auswahl } ?? -1
        auswahl = gruppen[max(0, min(gruppen.count - 1, i + schritt))].id
    }

    func zurZeitleiste() {
        guard let t = treffer.first(where: { $0.id == auswahl }) else { return }
        springen(t.zeit, t.displayID)
    }

    private var nachbarn: [Int64] {
        guard let i = gruppen.firstIndex(where: { $0.id == auswahl }) else { return [] }
        return [i - 1, i + 1, i + 2].filter { gruppen.indices.contains($0) }.map { gruppen[$0].id }
    }
}

// MARK: Zeitleiste

/// Ein zusammenhängender Abschnitt derselben App (für die Farbleiste).
struct Abschnitt: Identifiable, Equatable {
    var id: Double { von }
    let von: Double
    let bis: Double
    let app: String?
    let bundleID: String?
}

/// Frische Bilder sind noch nicht lesbar, das ist kein Fehler. Bei älteren fehlt wohl das Video.
func bildFehlerText(_ f: FrameInfo) -> String {
    f.wirdNochGeschrieben() ? L("Bild wird noch geschrieben", "Image is still being written")
        : L("Bild nicht lesbar (Video fehlt?)", "Image not readable (video missing?)")
}

@MainActor
final class ZeitleisteModell: ObservableObject {
    @Published var tag = Calendar.current.startOfDay(for: Date())
    @Published var bildschirme: [Bildschirm] = [] // von aussen setzt sie nur die Vorschau
    @Published var bildschirm: Bildschirm? { didSet { if bildschirm != oldValue && !ladeSperre { laden(behalteZeit: aktuelleZeit) } } }
    @Published private(set) var frames: [FrameInfo] = []
    @Published private(set) var abschnitte: [Abschnitt] = []
    @Published private(set) var index: Int?
    @Published var sichtVon: Double = 0
    @Published var sichtBis: Double = 0
    @Published private(set) var detail: FrameDetail?
    @Published private(set) var bild: CGImage?
    @Published private(set) var bildLaedt = false
    @Published private(set) var bildFehler: String?
    /// Das gewählte Bild ist noch nicht lesbar, wird es aber gleich (die Aufnahme schreibt noch).
    @Published private(set) var bildKommtNoch = false
    @Published private(set) var laedt = false
    @Published var markiert: Set<Int> = []

    private let daten = Daten.shared
    private var bildAufgabe: Task<Void, Never>?
    private var ladeSperre = false
    private(set) var ladeZaehler = 0
    /// Lücke zwischen zwei Frames, ab der die Leiste leer bleibt (Pause, Sperre, Mac aus).
    static let luecke: Double = 150

    var aktuelleZeit: Double? { index.map { frames[$0].zeit } }
    var aktuell: FrameInfo? { index.map { frames[$0] } }
    var tagVon: Double { tag.timeIntervalSince1970 }
    var tagBis: Double { Calendar.current.date(byAdding: .day, value: 1, to: tag)!.timeIntervalSince1970 }

    func zuJetzt() {
        tag = Calendar.current.startOfDay(for: Date())
        laden(behalteZeit: nil, zumEnde: true)
    }

    func tagWechseln(_ schritt: Int) {
        tag = Calendar.current.date(byAdding: .day, value: schritt, to: tag)!
        laden(behalteZeit: nil, zumEnde: schritt < 0)
    }

    func tagSetzen(_ d: Date) {
        tag = Calendar.current.startOfDay(for: d)
        laden(behalteZeit: nil, zumEnde: true)
    }

    /// Springt zu einer Zeit (z. B. aus der Suche). `displayID`: Bildschirm des Treffers.
    func springen(zu t: Double, displayID: String? = nil) {
        tag = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: t))
        laden(behalteZeit: t, displayID: displayID)
    }

    func laden(behalteZeit: Double?, zumEnde: Bool = false, displayID: String? = nil) {
        let von = tagVon, bis = tagBis
        let gewuenscht = displayID ?? bildschirm?.displayID
        ladeZaehler += 1
        let nr = ladeZaehler
        laedt = true
        Task { [daten] in
            let (bs, fs, ende): ([Bildschirm], [FrameInfo], Int?) = await Task.detached(priority: .userInitiated) {
                guard let l = daten.leser else { return ([], [], nil) }
                let bs = (try? l.bildschirme(von: von, bis: bis)) ?? []
                let b = bs.first { $0.displayID == gewuenscht } ?? bs.first
                let fs = b.map { (try? l.frames(von: von, bis: bis, displayID: $0.displayID)) ?? [] } ?? []
                // Zum Ende heisst: zum neuesten Bild, das schon lesbar ist
                let ende = zumEnde && behalteZeit == nil ? await daten.dekoder.letzterLesbarer(fs) : nil
                return (bs, fs, ende)
            }.value
            guard nr == ladeZaehler else { return }
            laedt = false
            ladeSperre = true
            bildschirme = bs
            bildschirm = bs.first { $0.displayID == gewuenscht } ?? bs.first
            ladeSperre = false
            frames = fs
            abschnitte = Self.abschnitte(fs)
            if fs.isEmpty {
                index = nil
                sichtVon = von; sichtBis = bis
                detail = nil; bild = nil; bildFehler = nil; bildKommtNoch = false
                return
            }
            let ziel = behalteZeit ?? (zumEnde ? fs[ende ?? fs.count - 1].zeit : fs.first!.zeit)
            sichtAnpassen(ganzerTag: true)
            waehlen(zeit: ziel)
        }
    }

    /// Holt neue Frames von heute dazu, ohne die gewählte Stelle zu verlassen, und versucht ein noch nicht
    /// lesbares Bild erneut. Die Ansicht ruft das alle paar Sekunden auf, solange sie sichtbar ist.
    func nachladen() async {
        guard !laedt, Calendar.current.isDateInToday(tag) else { return }
        let nr = ladeZaehler, bis = tagBis
        guard let letzter = frames.last else {
            let von = tagVon
            let da = await Task.detached { [daten] in !((try? daten.leser?.bildschirme(von: von, bis: bis)) ?? []).isEmpty }.value
            if da, nr == ladeZaehler { laden(behalteZeit: nil, zumEnde: true) }
            return
        }
        let neu = await Task.detached { [daten] in
            ((try? daten.leser?.frames(von: letzter.zeit, bis: bis, displayID: letzter.displayID)) ?? []).filter { $0.zeit > letzter.zeit }
        }.value
        guard nr == ladeZaehler, !laedt else { return }
        if let n = neu.last {
            let endeSichtbar = letzter.zeit <= sichtBis
            frames += neu
            abschnitte = Self.abschnitte(frames)
            // War das Ende zu sehen, bleibt es das (gleicher Zoom)
            if endeSichtbar, n.zeit > sichtBis { verschieben(n.zeit - sichtBis + (sichtBis - sichtVon) * 0.05) }
        }
        guard let f = aktuell, !bildLaedt else { return }
        if bildKommtNoch {
            bildLaden(erneut: true)
        } else if let d = detail, d.info.id == f.id, d.ocrStatus == 0, f.wirdNochGeschrieben() {
            let d = await Task.detached { [daten] in try? daten.leser?.detail(f.id) }.value
            if let d, aktuell?.id == f.id, d.ocrStatus != 0 { detail = d }
        }
    }

    /// Sicht auf die aufgenommene Zeit des Tages (mit etwas Rand), nicht auf 24 h.
    func sichtAnpassen(ganzerTag: Bool) {
        guard let a = frames.first?.zeit, let b = frames.last?.zeit else { return }
        let rand = max(600, (b - a) * 0.03)
        sichtVon = max(tagVon, a - rand)
        sichtBis = min(tagBis, max(b + rand, sichtVon + 1800))
    }

    static func abschnitte(_ fs: [FrameInfo]) -> [Abschnitt] {
        var r: [Abschnitt] = []
        var start: FrameInfo?
        var letzter: FrameInfo?
        for f in fs {
            if let s = start, let l = letzter {
                let gleich = (l.bundleID ?? l.appName) == (f.bundleID ?? f.appName)
                if !gleich || f.zeit - l.zeit > luecke {
                    let ende = f.zeit - l.zeit > luecke ? l.zeit + 2 : f.zeit
                    r.append(Abschnitt(von: s.zeit, bis: ende, app: s.appName, bundleID: s.bundleID))
                    start = f
                }
            } else { start = f }
            letzter = f
        }
        if let s = start, let l = letzter { r.append(Abschnitt(von: s.zeit, bis: l.zeit + 2, app: s.appName, bundleID: s.bundleID)) }
        return r
    }

    func waehlen(zeit t: Double) {
        if let i = naechster(t) { waehlen(index: i) }
    }

    /// Nächstgelegener Frame (binäre Suche).
    func naechster(_ t: Double) -> Int? {
        guard !frames.isEmpty else { return nil }
        var lo = 0, hi = frames.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if frames[mid].zeit < t { lo = mid + 1 } else { hi = mid }
        }
        var i = lo
        if i > 0 && abs(frames[i - 1].zeit - t) < abs(frames[i].zeit - t) { i -= 1 }
        return i
    }

    func waehlen(index i: Int) {
        guard frames.indices.contains(i) else { return }
        index = i
        let t = frames[i].zeit
        // Aktuelle Stelle sichtbar halten
        let breite = sichtBis - sichtVon
        if t < sichtVon || t > sichtBis {
            sichtVon = max(tagVon, t - breite / 2)
            sichtBis = sichtVon + breite
        }
        bildLaden()
    }

    func schritt(_ n: Int) {
        guard let i = index else { return }
        waehlen(index: max(0, min(frames.count - 1, i + n)))
    }

    /// Springt zum nächsten App-Wechsel.
    func abschnittSchritt(_ n: Int) {
        guard let t = aktuelleZeit else { return }
        if n > 0, let a = abschnitte.first(where: { $0.von > t + 0.5 }) { waehlen(zeit: a.von) }
        if n < 0 {
            let vorher = abschnitte.filter { $0.von < t - 0.5 }
            if let a = vorher.last { waehlen(zeit: a.von) }
        }
    }

    func zoomen(_ faktor: Double, um mitte: Double? = nil) {
        let m = mitte ?? aktuelleZeit ?? (sichtVon + sichtBis) / 2
        let breite = min(tagBis - tagVon, max(120, (sichtBis - sichtVon) * faktor))
        var von = m - (m - sichtVon) / (sichtBis - sichtVon) * breite
        von = max(tagVon, min(von, tagBis - breite))
        sichtVon = von
        sichtBis = von + breite
    }

    func verschieben(_ sekunden: Double) {
        let breite = sichtBis - sichtVon
        let von = max(tagVon, min(sichtVon + sekunden, tagBis - breite))
        sichtVon = von
        sichtBis = von + breite
    }

    /// `erneut`: stiller Versuch für ein Bild, das noch geschrieben wird (der Hinweis bleibt bis dahin stehen).
    func bildLaden(erneut: Bool = false) {
        bildAufgabe?.cancel()
        if !erneut { markiert = [] }
        guard let f = aktuell else { return }
        if let b = daten.dekoder.zwischengespeichert(f) { bild = b; bildFehler = nil; bildKommtNoch = false } else if !erneut { bildLaedt = true }
        bildAufgabe = Task { [daten] in
            // Kurz warten: Beim schnellen Scrubben nicht jeden Zwischenframe dekodieren
            if daten.dekoder.zwischengespeichert(f) == nil { try? await Task.sleep(nanoseconds: 40_000_000) }
            if Task.isCancelled { return }
            let d = await Task.detached(priority: .userInitiated) { try? daten.leser?.detail(f.id) }.value
            if Task.isCancelled { return }
            detail = d ?? nil
            do {
                let b = try await daten.dekoder.bild(f)
                if Task.isCancelled { return }
                bild = b
                bildFehler = nil
                bildKommtNoch = false
            } catch {
                if Task.isCancelled { return }
                bild = nil
                bildKommtNoch = f.wirdNochGeschrieben()
                bildFehler = bildFehlerText(f)
            }
            bildLaedt = false
            if let i = index {
                daten.dekoder.vorladen([i + 1, i + 2, i - 1, i + 3].filter { frames.indices.contains($0) }.map { frames[$0] })
            }
        }
    }
}
