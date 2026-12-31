// Tastenkuerzel.swift – globale Tastenkürzel für Suche, Zeitleiste und Fragen
// Kontext: Benutzerkontext. Carbon RegisterEventHotKey braucht keine Freigabe (keine Bedienungshilfen,
// kein Eingabe-Monitoring): macOS meldet nur genau die registrierte Tastenkombination.
//
// Standard: ⌃⌥⌘F Suche, ⌃⌥⌘Z Zeitleiste, ⌃⌥⌘S Fragen (nur mit eingerichteter KI). Änderbar in Einstellungen ›
// Allgemein. Bis Version 0.2 lag die Suche auf ⌃⌥⌘S, `umstellen()` räumt diesen alten Standard einmal weg.

import AppKit
import Carbon.HIToolbox
import ChronosKern
import SwiftUI

struct Tastenkuerzel: Codable, Equatable {
    var keyCode: UInt32
    var modifier: UInt32      // Carbon: cmdKey, optionKey, controlKey, shiftKey
    var taste: String         // Anzeige, z. B. "S"

    static func standard(_ art: Art) -> Tastenkuerzel {
        let (code, taste) = switch art {
        case .suche: (kVK_ANSI_F, "F")
        case .zeitleiste: (kVK_ANSI_Z, "Z")
        case .fragen: (kVK_ANSI_S, "S")
        }
        return Tastenkuerzel(keyCode: UInt32(code), modifier: UInt32(cmdKey | optionKey | controlKey), taste: taste)
    }

    var anzeige: String {
        var s = ""
        if modifier & UInt32(controlKey) != 0 { s += "⌃" }
        if modifier & UInt32(optionKey) != 0 { s += "⌥" }
        if modifier & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifier & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + (keyCode == UInt32(kVK_Space) ? L("Leertaste", "Space") : taste)
    }

    /// Für NSMenuItem.keyEquivalent (nur Anzeige im Menü).
    var menueTaste: String { keyCode == UInt32(kVK_Space) ? " " : taste.lowercased() }
    var menueModifier: NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if modifier & UInt32(controlKey) != 0 { m.insert(.control) }
        if modifier & UInt32(optionKey) != 0 { m.insert(.option) }
        if modifier & UInt32(shiftKey) != 0 { m.insert(.shift) }
        if modifier & UInt32(cmdKey) != 0 { m.insert(.command) }
        return m
    }

    init(keyCode: UInt32, modifier: UInt32, taste: String) {
        self.keyCode = keyCode; self.modifier = modifier; self.taste = taste
    }

    /// Aus einem Tastendruck (Rekorder). nil ohne ⌘, ⌃ oder ⌥.
    init?(event: NSEvent) {
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        guard m & UInt32(cmdKey | optionKey | controlKey) != 0 else { return nil }
        let zeichen: String
        switch Int(event.keyCode) {
        case kVK_Space: zeichen = "Leertaste"
        case kVK_Return: zeichen = "↩"
        default: zeichen = (event.charactersIgnoringModifiers ?? "?").uppercased()
        }
        self.init(keyCode: UInt32(event.keyCode), modifier: m, taste: zeichen)
    }

    // MARK: Speichern

    enum Art: String, CaseIterable { case suche, zeitleiste, fragen }

    static func laden(_ art: Art) -> Tastenkuerzel {
        if let d = UserDefaults.standard.data(forKey: "kuerzel.\(art.rawValue)"),
           let k = try? JSONDecoder().decode(Tastenkuerzel.self, from: d) { return k }
        return standard(art)
    }

    /// Einmalig: Wer ⌃⌥⌘S ausdrücklich für die Suche gespeichert hat (Knopf „Standard“), bekommt den neuen
    /// Standard. Eigene Kürzel bleiben.
    static func umstellen() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "kuerzel.umgestellt") else { return }
        d.set(true, forKey: "kuerzel.umgestellt")
        let alt = laden(.suche), s = standard(.fragen)
        if alt.keyCode == s.keyCode, alt.modifier == s.modifier { d.removeObject(forKey: "kuerzel.suche") }
    }

    static func speichern(_ k: Tastenkuerzel, _ art: Art) {
        UserDefaults.standard.set(try? JSONEncoder().encode(k), forKey: "kuerzel.\(art.rawValue)")
        Tastenregistrierung.shared.neuRegistrieren()
    }
}

/// Registriert die Kürzel bei macOS und ruft die Aktionen auf.
final class Tastenregistrierung {
    static let shared = Tastenregistrierung()
    private var refs: [EventHotKeyRef] = []
    private var handlerInstalliert = false
    fileprivate var aktionen: [UInt32: () -> Void] = [:]
    var suche: () -> Void = {}
    var zeitleiste: () -> Void = {}
    var fragen: () -> Void = {}
    /// Das Kürzel für „KI fragen“ ist nur belegt, wenn die KI eingerichtet ist.
    var fragenAktiv = false { didSet { if fragenAktiv != oldValue { neuRegistrieren() } } }
    private var belegt: [Tastenkuerzel] = []
    var fehler: [String] { belegt.map { L("\($0.anzeige) ist schon belegt", "\($0.anzeige) is already in use") } }

    func neuRegistrieren() {
        if !handlerInstalliert {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, ereignis, _ in
                var id = EventHotKeyID()
                GetEventParameter(ereignis, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
                DispatchQueue.main.async { Tastenregistrierung.shared.aktionen[id.id]?() }
                return noErr
            }, 1, &spec, nil, nil)
            handlerInstalliert = true
        }
        for r in refs { UnregisterEventHotKey(r) }
        refs.removeAll()
        belegt.removeAll()
        aktionen = [1: { [weak self] in self?.suche() }, 2: { [weak self] in self?.zeitleiste() },
                    3: { [weak self] in self?.fragen() }]
        for (id, art) in [(UInt32(1), Tastenkuerzel.Art.suche), (2, .zeitleiste), (3, .fragen)] where art != .fragen || fragenAktiv {
            let k = Tastenkuerzel.laden(art)
            var ref: EventHotKeyRef?
            let rc = RegisterEventHotKey(k.keyCode, k.modifier, EventHotKeyID(signature: OSType(0x4348524E), id: id),
                                         GetApplicationEventTarget(), 0, &ref)
            if rc == noErr, let ref { refs.append(ref) } else { belegt.append(k) }
        }
    }
}

/// Knopf, der beim Klick die nächste Tastenkombination aufnimmt.
/// (Zustand in einem ObservableObject statt @State: Das @State-Makro fehlt in den Command Line Tools.)
final class RekorderModell: ObservableObject {
    let art: Tastenkuerzel.Art
    @Published var kuerzel: Tastenkuerzel
    @Published var nimmtAuf = false
    private var monitor: Any?

    init(art: Tastenkuerzel.Art) {
        self.art = art
        kuerzel = Tastenkuerzel.laden(art)
    }

    func umschalten() {
        if nimmtAuf { stoppen(); return }
        nimmtAuf = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.keyCode == UInt16(kVK_Escape) { self.stoppen(); return nil }
            if let k = Tastenkuerzel(event: e) {
                self.kuerzel = k
                Tastenkuerzel.speichern(k, self.art)
                self.stoppen()
            }
            return nil
        }
    }

    func standard() {
        kuerzel = .standard(art)
        Tastenkuerzel.speichern(kuerzel, art)
    }

    func stoppen() {
        nimmtAuf = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}

struct KuerzelRekorder: View {
    @StateObject private var m: RekorderModell

    init(art: Tastenkuerzel.Art) { _m = StateObject(wrappedValue: RekorderModell(art: art)) }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: m.umschalten) {
                Text(m.nimmtAuf ? L("Tastenkombination drücken …", "Press shortcut …") : m.kuerzel.anzeige)
                    .frame(minWidth: 150)
                    .foregroundStyle(m.nimmtAuf ? Farben.beereText : .primary)
            }
            Button(L("Standard", "Default"), action: m.standard).buttonStyle(.borderless).foregroundStyle(Farben.beereText)
        }
        .onDisappear(perform: m.stoppen)
    }
}
