// App.swift – Einstieg des UI: Menüleiste, Fenster, Mitteilungen
// Kontext: Benutzerkontext, Prozess Chronos.app (Contents/MacOS/Chronos). Die Aufnahme läuft getrennt als
// „Chronos Aufnahme“ (Contents/Helpers/ChronosAufnahme.app) über einen LaunchAgent (SMAppService).
// Das UI liest nur und steuert über Dateien (pause-bis, einstellungen.json, Aufträge).
//
//   Chronos.app/Contents/MacOS/Chronos --iconset ORDNER   App-Symbol als .iconset schreiben (Bauskript)
//   Chronos.app/Contents/MacOS/Chronos --vorschau ORDNER  Ansichten als PNG rendern (Entwicklung)

import AppKit
import ChronosKern
import Combine
import SwiftUI
import UserNotifications

@MainActor
enum App {
    static var dockAnzahl: Int { NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) }.count }

    static func dockZeigen(_ an: Bool) {
        NSApp.setActivationPolicy(an ? .regular : .accessory)
    }

    /// Dock-Symbol nur, solange ein Fenster offen ist (Design Q1).
    static func dockAnpassen() { dockZeigen(dockAnzahl > 0) }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    let daten = Daten.shared
    var statusItem: NSStatusItem!
    let haupt = HauptFenster()
    var einstellungen: NSWindow?
    var einrichtung: NSWindow?
    var lage = Lagebild(art: .gestoppt, text: "…")
    var gemeldet: Lagebild.Warnung?
    var timer: Timer?
    var kiBeobachtung: AnyCancellable?

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = Hauptmenue.bauen(ziel: self)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Symbol.menueleiste(.normal)
        let menue = NSMenu()
        menue.delegate = self
        menue.autoenablesItems = false
        statusItem.menu = menue

        Sprachwahl.shared.geaendert = { [weak self] in self?.spracheGeaendert() }

        let t = Tastenregistrierung.shared
        t.suche = { [weak self] in self?.haupt.umschalten(.suche) }
        t.zeitleiste = { [weak self] in self?.haupt.umschalten(.zeitleiste) }
        t.fragen = { [weak self] in self?.haupt.umschalten(.fragen) }
        Tastenkuerzel.umstellen()
        t.neuRegistrieren()
        kiBeobachtung = KIModell.shared.$k.map(\.bereit).removeDuplicates().sink { t.fragenAktiv = $0 }

        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }

        aktualisieren()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.aktualisieren() }
        }
        if !UserDefaults.standard.bool(forKey: "einrichtungFertig") || ProcessInfo.processInfo.arguments.contains("--einrichtung") {
            einrichtungZeigen()
        }
    }

    /// Wird Chronos.app erneut geöffnet (Finder, Spotlight), öffnet sich die Suche.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { haupt.zeigen(.suche) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Die Ansichten bauen sich selbst neu auf, das Menü der Menüleiste entsteht bei jedem Öffnen.
    /// Bleiben Titel, Tooltip und Hauptmenü.
    func spracheGeaendert() {
        einrichtung?.title = Self.einrichtungTitel
        NSApp.mainMenu = Hauptmenue.bauen(ziel: self)
        aktualisieren()
    }

    // MARK: Zustand und Symbol

    func aktualisieren() {
        let (l, _) = Lagebild.lesen(daten.ablage, erwartet: Anmeldung.aufnahmeErwartet)
        lage = l
        let z: Symbol.Zustand = l.art == .warnung ? .warnung : (l.art == .pausiert || l.art == .gestoppt) ? .pausiert : .normal
        statusItem.button?.image = Symbol.menueleiste(z)
        statusItem.button?.toolTip = "Chronos – \(l.text)"
        mitteilenWennNoetig(l)
        UpdateModell.shared.taeglich()
    }

    /// Eine Mitteilung pro Vorfall (Design Q5). Kurze Aussetzer (z. B. beim Neustart) zählen nicht:
    /// gemeldet wird erst, wenn die Warnung zwei Prüfungen in Folge besteht.
    var warnungSeit: (Lagebild.Warnung, Int)?
    func mitteilenWennNoetig(_ l: Lagebild) {
        guard let w = l.warnung else { gemeldet = nil; warnungSeit = nil; return }
        if let (alt, n) = warnungSeit, alt == w { warnungSeit = (w, n + 1) } else { warnungSeit = (w, 1) }
        guard (warnungSeit?.1 ?? 0) >= 2, gemeldet != w, Bundle.main.bundleIdentifier != nil else { return }
        gemeldet = w
        let inhalt = UNMutableNotificationContent()
        inhalt.title = L("Chronos nimmt nicht auf", "Chronos is not recording")
        switch w {
        case .keineBerechtigung, .keineFrames:
            inhalt.body = L("Die Freigabe Bildschirmaufnahme fehlt (oft nach einem macOS-Update). Klicken, um die Einrichtung zu öffnen.", "Screen recording permission is missing (often after a macOS update). Click to open setup.")
        case .gestoppt:
            inhalt.body = L("Die Aufnahme läuft nicht. Klicken, um die Einrichtung zu öffnen.", "The recording is not running. Click to open setup.")
        case .haengt, .keinScreenshot:
            inhalt.body = L("\(l.text). Klicken, um die Einrichtung zu öffnen.", "\(l.text). Click to open setup.")
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "warnung", content: inhalt, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse,
                                            withCompletionHandler fertig: @escaping () -> Void) {
        let update = r.notification.request.identifier == "update"
        Task { @MainActor in if update { self.einstellungenOeffnen() } else { self.einrichtungZeigen() } }
        fertig()
    }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                            withCompletionHandler fertig: @escaping (UNNotificationPresentationOptions) -> Void) {
        fertig([.banner, .sound])
    }

    // MARK: Menü (Design Q4)

    func menuNeedsUpdate(_ menue: NSMenu) {
        aktualisieren()
        menue.removeAllItems()

        let kopf = NSMenuItem(title: lage.text, action: nil, keyEquivalent: "")
        kopf.isEnabled = false
        kopf.attributedTitle = NSAttributedString(string: lage.text, attributes: [
            .font: NSFont.menuFont(ofSize: 13).withWeight(.medium),
            .foregroundColor: lage.art == .warnung ? NSColor.systemRed : NSColor.secondaryLabelColor,
        ])
        kopf.image = NSImage(systemSymbolName: symbolName(lage.art), accessibilityDescription: nil)
        menue.addItem(kopf)
        if lage.art == .warnung {
            if lage.warnung == .keineBerechtigung || lage.warnung == .keineFrames {
                menue.addItem(eintrag(L("Freigabe Bildschirmaufnahme öffnen …", "Open Screen Recording Permission …"), #selector(bildschirmFreigabe)))
            }
            menue.addItem(eintrag(L("Einrichtung öffnen …", "Open Setup …"), #selector(einrichtungOeffnen)))
        }
        menue.addItem(.separator())

        if lage.art == .pausiert {
            menue.addItem(eintrag(L("Fortsetzen", "Resume"), #selector(fortsetzen)))
        }
        let pause = NSMenuItem(title: lage.art == .pausiert ? L("Pause ändern", "Change Pause") : L("Pausieren", "Pause"), action: nil, keyEquivalent: "")
        pause.image = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: nil)
        let unter = NSMenu()
        for (titel, minuten) in [(L("15 Minuten", "15 Minutes"), 15.0), (L("1 Stunde", "1 Hour"), 60.0)] {
            let e = eintrag(titel, #selector(pausieren(_:)))
            e.representedObject = minuten
            unter.addItem(e)
        }
        let morgen = eintrag(L("Bis morgen früh (07:00)", "Until Tomorrow Morning (07:00)"), #selector(pausieren(_:)))
        morgen.representedObject = minutenBisMorgen()
        unter.addItem(morgen)
        let immer = eintrag(L("Bis ich fortsetze", "Until I Resume"), #selector(pausieren(_:)))
        immer.representedObject = -1.0
        unter.addItem(immer)
        if lage.art == .pausiert {
            unter.addItem(.separator())
            unter.addItem(eintrag(L("Fortsetzen", "Resume"), #selector(fortsetzen)))
        }
        pause.submenu = unter
        menue.addItem(pause)
        menue.addItem(ausschliessenEintrag())
        menue.addItem(loeschenEintrag())
        menue.addItem(.separator())

        let s = Tastenkuerzel.laden(.suche), z = Tastenkuerzel.laden(.zeitleiste)
        let suche = eintrag(L("Suche", "Search"), #selector(sucheOeffnen), symbol: "magnifyingglass")
        suche.keyEquivalent = s.menueTaste
        suche.keyEquivalentModifierMask = s.menueModifier
        menue.addItem(suche)
        let zeit = eintrag(L("Zeitleiste", "Timeline"), #selector(zeitleisteOeffnen), symbol: "clock.arrow.circlepath")
        zeit.keyEquivalent = z.menueTaste
        zeit.keyEquivalentModifierMask = z.menueModifier
        menue.addItem(zeit)
        if KIModell.shared.k.bereit {
            let f = Tastenkuerzel.laden(.fragen)
            let fragen = eintrag(Ansicht.fragen.titel, #selector(fragenOeffnen), symbol: Ansicht.fragen.symbol)
            fragen.keyEquivalent = f.menueTaste
            fragen.keyEquivalentModifierMask = f.menueModifier
            menue.addItem(fragen)
        }
        menue.addItem(.separator())
        if let r = UpdateModell.shared.verfuegbar {
            menue.addItem(eintrag(L("Update auf \(r.version.description) installieren …", "Install Update \(r.version.description) …"), #selector(einstellungenOeffnen), symbol: "arrow.down.circle"))
        }
        let einst = eintrag(L("Einstellungen …", "Settings …"), #selector(einstellungenOeffnen), symbol: "gearshape")
        einst.keyEquivalent = ","
        menue.addItem(einst)
        let ende = eintrag(L("Menüleiste beenden", "Quit Menu Bar"), #selector(beenden))
        ende.toolTip = L("Beendet nur das Symbol und die Fenster. Die Aufnahme läuft weiter.", "Only quits the icon and the windows. The recording keeps running.")
        menue.addItem(ende)
    }

    func symbolName(_ a: Lagebild.Art) -> String {
        switch a {
        case .laeuft: return "record.circle"
        case .pausiert: return "pause.circle"
        case .ruht: return "moon.zzz"
        case .warnung: return "exclamationmark.triangle"
        case .gestoppt: return "stop.circle"
        }
    }

    func eintrag(_ titel: String, _ aktion: Selector, symbol: String? = nil) -> NSMenuItem {
        let e = NSMenuItem(title: titel, action: aktion, keyEquivalent: "")
        e.target = self
        if let symbol { e.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return e
    }

    func minutenBisMorgen() -> Double {
        let k = Calendar.current
        var ziel = k.date(bySettingHour: 7, minute: 0, second: 0, of: Date())!
        if ziel <= Date() { ziel = k.date(byAdding: .day, value: 1, to: ziel)! }
        return ziel.timeIntervalSinceNow / 60
    }

    /// „‹App› ausschliessen“ für die vorderste App (das Menü aktiviert Chronos nicht, die App bleibt vorne).
    func ausschliessenEintrag() -> NSMenuItem {
        let app = NSWorkspace.shared.frontmostApplication
        let k = daten.konfig()
        guard let app, let b = app.bundleIdentifier, b != Bundle.main.bundleIdentifier, !b.hasPrefix("ch.netwolk.chronos") else {
            let e = NSMenuItem(title: L("Vorderste App ausschliessen", "Exclude Frontmost App"), action: nil, keyEquivalent: "")
            e.isEnabled = false
            e.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: nil)
            return e
        }
        let name = app.localizedName ?? b
        if k.istAusgeschlossen(bundleID: b) {
            let e = NSMenuItem(title: L("„\(name)“ ist ausgeschlossen", "“\(name)” Is Excluded"), action: nil, keyEquivalent: "")
            e.isEnabled = false
            e.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: nil)
            return e
        }
        let e = eintrag(L("„\(name)“ ausschliessen", "Exclude “\(name)”"), #selector(ausschliessen(_:)), symbol: "eye.slash")
        e.representedObject = b
        e.toolTip = L("Fenster von \(name) werden nicht mehr aufgenommen. Rückgängig in Einstellungen › Ausnahmen.", "Windows of \(name) will no longer be recorded. Undo in Settings › Exclusions.")
        return e
    }

    /// Zum Zurücknehmen, was gerade zu sehen war. Andere Zeitbereiche löscht `chronos loeschen`.
    func loeschenEintrag() -> NSMenuItem {
        let e = NSMenuItem(title: L("Letzte Aufnahmen löschen", "Delete Recent Recordings"), action: nil, keyEquivalent: "")
        e.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        let unter = NSMenu()
        for (titel, minuten) in [(L("Letzte 15 Minuten …", "Last 15 Minutes …"), 15.0), (L("Letzte Stunde …", "Last Hour …"), 60.0)] {
            let u = eintrag(titel, #selector(letzteLoeschen(_:)))
            u.representedObject = minuten
            unter.addItem(u)
        }
        e.submenu = unter
        return e
    }

    // MARK: Aktionen

    /// Fragt nach und nennt dabei den wirklichen Beginn: Gelöscht werden ganze Abschnitte, also meist etwas mehr als gewählt.
    @objc func letzteLoeschen(_ e: NSMenuItem) {
        guard let minuten = e.representedObject as? Double else { return }
        let ablage = daten.ablage, jetzt = Date().timeIntervalSince1970, von = jetzt - minuten * 60
        func melden(_ titel: String, _ text: String) {
            let a = NSAlert()
            a.messageText = titel
            a.informativeText = text
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
        }
        let beginn: Double?
        do { beginn = try daten.leser?.loeschbeginn(von: von, bis: jetzt) } catch {
            melden(L("Löschen fehlgeschlagen", "Could Not Delete"), error.localizedDescription)
            return
        }
        guard let beginn else {
            melden(L("Nichts zu löschen", "Nothing to Delete"), L("In dieser Zeit gibt es keine Aufnahmen.", "There are no recordings in this period."))
            return
        }
        guard Loeschfrage.zeigen(minuten: minuten, beginn: beginn, abschnitt: daten.konfig().segmentMinuten) else { return }
        // Auch was während der Rückfrage dazukam, gehört zu den letzten Minuten
        let bis = Date().timeIntervalSince1970
        Task {
            let r = await Task.detached(priority: .userInitiated) { Result { try Auftraege.loeschen(ablage, von: von, bis: bis) } }.value
            haupt.modell.nachLoeschen()
            switch r {
            case let .success(b):
                melden(L("Gelöscht", "Deleted"), b.segmente == 0 ? L("In dieser Zeit gab es keine Aufnahmen mehr.", "There were no recordings left in this period.")
                    : L("Die Aufnahmen von \(Format.zeit(b.von ?? beginn)) bis \(Format.zeit(b.bis ?? bis, mitDatum: false)) sind weg.",
                        "The recordings from \(Format.zeit(b.von ?? beginn)) to \(Format.zeit(b.bis ?? bis, mitDatum: false)) are gone."))
            case let .failure(f):
                melden(L("Löschen fehlgeschlagen", "Could Not Delete"), f.localizedDescription)
            }
        }
    }

    @objc func pausieren(_ e: NSMenuItem) {
        let m = e.representedObject as? Double ?? 15
        try? daten.ablage.anlegen()
        try? Systemzustand.pauseSetzen(daten.ablage, minuten: m < 0 ? nil : m)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.aktualisieren() }
    }

    @objc func fortsetzen() {
        Systemzustand.pauseAufheben(daten.ablage)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.aktualisieren() }
    }

    @objc func ausschliessen(_ e: NSMenuItem) {
        guard let b = e.representedObject as? String else { return }
        do {
            // Nicht `konfig()`: Bei kaputter Datei würde der Standard die eigenen Ausnahmen überschreiben
            var k = try daten.konfigLaden()
            guard !k.excludedBundleIDs.contains(b) else { return }
            k.excludedBundleIDs.append(b)
            try daten.speichern(k)
        } catch {
            let a = NSAlert()
            a.messageText = L("Ausschliessen fehlgeschlagen", "Could Not Exclude App")
            a.informativeText = error.localizedDescription
            a.runModal()
        }
    }

    @objc func sucheOeffnen() { haupt.zeigen(.suche) }
    @objc func zeitleisteOeffnen() { haupt.zeigen(.zeitleiste) }
    @objc func fragenOeffnen() { haupt.zeigen(.fragen) }
    @objc func bildschirmFreigabe() { Anmeldung.systemeinstellungenBildschirmaufnahme() }
    @objc func einrichtungOeffnen() { einrichtungZeigen() }
    @objc func beenden() { NSApp.terminate(nil) }

    static func einstellungenFenster(bereich: Bereich = .allgemein, einrichtungOeffnen: @escaping () -> Void) -> ChronosFenster {
        let f = ChronosFenster(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
                               styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        f.title = L("Einstellungen", "Settings")
        f.isReleasedWhenClosed = false
        let inhalt = NSHostingController(rootView: EinstellungenAnsicht(bereich: bereich, einrichtungOeffnen: einrichtungOeffnen))
        inhalt.sceneBridgingOptions = [.toolbars, .title]
        f.contentViewController = inhalt
        f.toolbarStyle = .unified
        f.setContentSize(NSSize(width: 780, height: 560))
        return f
    }

    static var einrichtungTitel: String { L("Chronos einrichten", "Set Up Chronos") }

    static func einrichtungFenster(fertig: @escaping () -> Void) -> ChronosFenster {
        let f = ChronosFenster(contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
                               styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        f.title = einrichtungTitel
        f.titleVisibility = .hidden
        f.titlebarAppearsTransparent = true
        f.isReleasedWhenClosed = false
        f.contentViewController = NSHostingController(rootView: EinrichtungAnsicht(fertig: fertig))
        return f
    }

    @objc func einstellungenOeffnen() {
        if einstellungen == nil {
            let f = Self.einstellungenFenster(einrichtungOeffnen: { [weak self] in self?.einrichtungZeigen() })
            f.delegate = self
            f.center()
            einstellungen = f
        }
        App.dockZeigen(true)
        NSApp.activate(ignoringOtherApps: true)
        einstellungen?.makeKeyAndOrderFront(nil)
    }

    func einrichtungZeigen() {
        if einrichtung == nil {
            let f = Self.einrichtungFenster(fertig: { [weak self] in
                UserDefaults.standard.set(true, forKey: "einrichtungFertig")
                self?.einrichtung?.close()
            })
            f.delegate = self
            f.center()
            einrichtung = f
        }
        App.dockZeigen(true)
        NSApp.activate(ignoringOtherApps: true)
        einrichtung?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ n: Notification) {
        if (n.object as? NSWindow) === einrichtung { UserDefaults.standard.set(true, forKey: "einrichtungFertig") }
        DispatchQueue.main.async { App.dockAnpassen() }
    }
}

@MainActor
enum Loeschfrage {
    static func alert(minuten: Double, beginn: Double, abschnitt: Double) -> NSAlert {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = minuten == 60 ? L("Letzte Stunde löschen?", "Delete the last hour?") : L("Letzte \(Int(minuten)) Minuten löschen?", "Delete the last \(Int(minuten)) minutes?")
        let n = Int(abschnitt.rounded(.up))
        a.informativeText = L("Chronos löscht immer ganze Abschnitte von \(n) Minuten. Darum verschwindet alles ab \(Format.zeit(beginn)) bis jetzt, auf allen Bildschirmen, samt Text und Lesezeichen. Das lässt sich nicht rückgängig machen.",
                              "Chronos always deletes whole blocks of \(n) minutes. Everything from \(Format.zeit(beginn)) until now will be gone, on all displays, including text and bookmarks. This cannot be undone.")
        // Eingabetaste und Esc brechen ab, Löschen braucht einen bewussten Klick
        let loeschen = a.addButton(withTitle: L("Löschen", "Delete"))
        loeschen.hasDestructiveAction = true
        loeschen.keyEquivalent = ""
        a.addButton(withTitle: L("Abbrechen", "Cancel")).keyEquivalent = "\r"
        return a
    }

    static func zeigen(minuten: Double, beginn: Double, abschnitt: Double) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        return alert(minuten: minuten, beginn: beginn, abschnitt: abschnitt).runModal() == .alertFirstButtonReturn
    }
}

extension NSFont {
    func withWeight(_ w: NSFont.Weight) -> NSFont {
        NSFont.systemFont(ofSize: pointSize, weight: w)
    }
}

