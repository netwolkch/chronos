// UpdateTausch.swift – ersetzt Chronos.app, nachdem sich die Menüleiste beendet hat
// Kontext: Benutzerkontext, kein sudo. Eine laufende App kann sich nicht selbst ersetzen, darum ein kleines Skript,
// das weiterläuft. Ablauf wie in scripts/bauen.sh: Aufnahme sauber beenden, tauschen, neu anmelden, öffnen.
// Scheitert das Tauschen oder Öffnen, kommt die alte Version zurück. Protokoll: ~/Library/Logs/Chronos/update.log

import Foundation

public enum UpdateTausch {
    /// Argumente: Ziel, neue App, PID der Menüleiste, Label der Aufnahme
    static let skript = #"""
    emulate -R zsh
    ziel=$1 neu=$2 pid=$3 dienst=gui/$(id -u)/$4
    alt=${ziel:h}/.Chronos-vorher-$$.app
    print "[$(date '+%F %T')] Update: $ziel"
    laeuft() { launchctl print $dienst 2>/dev/null | grep -qE '^[[:space:]]pid = ' }
    warten() { local n=$1; shift; while (( n-- > 0 )); do "$@" || return 0; sleep 0.5; done; return 1 }
    menueleiste() { kill -0 $pid 2>/dev/null }
    warten 120 menueleiste || { print "Die Menüleiste hat sich nicht beendet, abgebrochen."; exit 1 }

    launchctl print $dienst >/dev/null 2>&1 && aktiv=1 || aktiv=0
    if (( aktiv )); then
      launchctl kill SIGTERM $dienst 2>/dev/null
      warten 120 laeuft || { print "Die Aufnahme hat sich nicht beendet, abgebrochen."; open $ziel; exit 1 }
    fi
    zurueck() {
      print "$1 Die vorherige Version kommt zurück."
      [[ -d $alt ]] && { rm -rf -- $ziel; mv -- $alt $ziel }
      (( aktiv )) && $ziel/Contents/MacOS/Chronos --neu-anmelden
      open $ziel
      exit 1
    }
    mv -- $ziel $alt || zurueck "Ersetzen fehlgeschlagen."
    mv -- $neu $ziel || zurueck "Ersetzen fehlgeschlagen."
    if (( aktiv )); then $ziel/Contents/MacOS/Chronos --neu-anmelden || print "Die Aufnahme liess sich nicht neu anmelden."; fi
    open $ziel || zurueck "Die neue Version startet nicht."
    rm -rf -- $alt ${neu:h:h}
    print "Fertig."
    """#

    /// Startet das Skript. Danach muss sich die App beenden.
    public static func starten(ziel: URL, neu: URL, pid: Int32, label: String, protokoll: URL) throws {
        try FileManager.default.createDirectory(at: protokoll.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: protokoll.path) { FileManager.default.createFile(atPath: protokoll.path, contents: nil) }
        let log = try FileHandle(forWritingTo: protokoll)
        try log.seekToEnd()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-f", "-c", skript, "chronos-update", ziel.path, neu.path, String(pid), label]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = log
        p.standardError = log
        try p.run()
    }

    /// Lässt sich die App an diesem Ort ersetzen? (nicht aus dem Download-Ordner heraus „versetzt“ gestartet)
    public static func ersetzbar(_ app: URL) -> Bool {
        app.pathExtension == "app" && !app.path.contains("/AppTranslocation/")
            && FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
            && FileManager.default.isWritableFile(atPath: app.path)
    }
}
