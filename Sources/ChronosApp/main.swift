// main.swift – Start des UI-Prozesses (Chronos.app/Contents/MacOS/Chronos)
// Kontext: Benutzerkontext. Siehe App.swift.

import AppKit
import ChronosKern

let argumente = ProcessInfo.processInfo.arguments
if let i = argumente.firstIndex(of: "--iconset"), i + 1 < argumente.count {
    do { try Symbol.iconsetSchreiben(URL(fileURLWithPath: argumente[i + 1])); exit(0) } catch {
        FileHandle.standardError.write(Data("iconset: \(error)\n".utf8)); exit(1)
    }
}
if let i = argumente.firstIndex(of: "--vorschau"), i + 1 < argumente.count {
    MainActor.assumeIsolated { Vorschau.rendern(nach: URL(fileURLWithPath: argumente[i + 1])) }
    exit(0)
}
if let i = argumente.firstIndex(of: "--demo"), i + 1 < argumente.count {
    MainActor.assumeIsolated { Demo.rendern(nach: URL(fileURLWithPath: argumente[i + 1])) }
    exit(0)
}
if argumente.contains("--neu-anmelden") {
    do { try Anmeldung.aufnahmeNeuAnmelden(); print("Aufnahme: \(Anmeldung.text(Anmeldung.agent.status))"); exit(0) } catch {
        FileHandle.standardError.write(Data("Anmelden der Aufnahme fehlgeschlagen: \(error.localizedDescription)\n".utf8)); exit(1)
    }
}

_ = MainActor.assumeIsolated { Sprachwahl.shared } // setzt die Sprache, bevor Texte entstehen
let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
