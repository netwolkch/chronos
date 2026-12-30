// Hauptmenue.swift – Menü der App oben am Bildschirm (Chronos, Bearbeiten, Fenster)
// Kontext: Benutzerkontext, UI. Ohne das Menü „Bearbeiten“ kommen ⌘V, ⌘C, ⌘X, ⌘A und ⌘Z in keinem Textfeld an:
// macOS löst diese Kürzel über die Menüeinträge aus. Sichtbar nur, solange ein Fenster offen ist.

import AppKit
import ChronosKern

@MainActor
enum Hauptmenue {
    /// Einträge ohne Ziel gehen an das aktive Feld oder Fenster.
    static func bauen(ziel: AppDelegate?) -> NSMenu {
        let haupt = NSMenu()
        func menue(_ titel: String, _ eintraege: [NSMenuItem]) {
            let m = NSMenu(title: titel)
            eintraege.forEach(m.addItem)
            let e = NSMenuItem(title: titel, action: nil, keyEquivalent: "")
            e.submenu = m
            haupt.addItem(e)
        }
        func eintrag(_ titel: String, _ aktion: Selector, _ taste: String = "", _ mod: NSEvent.ModifierFlags = .command, an: AnyObject? = nil) -> NSMenuItem {
            let e = NSMenuItem(title: titel, action: aktion, keyEquivalent: taste)
            e.keyEquivalentModifierMask = mod
            e.target = an
            return e
        }
        menue("Chronos", [
            eintrag(L("Einstellungen …", "Settings …"), #selector(AppDelegate.einstellungenOeffnen), ",", an: ziel),
            .separator(),
            eintrag(L("Chronos ausblenden", "Hide Chronos"), #selector(NSApplication.hide(_:)), "h"),
            // Bewusst ohne ⌘Q: Es würde auch das Symbol in der Menüleiste beenden.
            eintrag(L("Menüleiste beenden", "Quit Menu Bar"), #selector(AppDelegate.beenden), an: ziel),
        ])
        menue(L("Bearbeiten", "Edit"), [
            eintrag(L("Widerrufen", "Undo"), Selector(("undo:")), "z"),
            eintrag(L("Wiederholen", "Redo"), Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            eintrag(L("Ausschneiden", "Cut"), #selector(NSText.cut(_:)), "x"),
            eintrag(L("Kopieren", "Copy"), #selector(NSText.copy(_:)), "c"),
            eintrag(L("Einsetzen", "Paste"), #selector(NSText.paste(_:)), "v"),
            eintrag(L("Alles auswählen", "Select All"), #selector(NSText.selectAll(_:)), "a"),
        ])
        menue(L("Fenster", "Window"), [
            eintrag(L("Schliessen", "Close"), #selector(NSWindow.performClose(_:)), "w"),
            eintrag(L("Im Dock ablegen", "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        return haupt
    }
}
