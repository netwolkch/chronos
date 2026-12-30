// Sperre.swift – verhindert, dass zwei Aufnahmen gleichzeitig laufen
// Kontext: Benutzerkontext. Phase 2 hat zwei Startwege (LaunchAgent über SMAppService, Terminal).
// Die Aufnahme hält eine exklusive flock-Sperre auf aufnahme.lock, solange sie läuft. Das
// Betriebssystem gibt sie beim Prozessende frei, auch nach einem Absturz.

import Foundation

public final class Sperre: @unchecked Sendable {
    private let fd: Int32
    public let url: URL

    private init(fd: Int32, url: URL) { self.fd = fd; self.url = url }

    /// Versucht die Sperre zu bekommen. nil = ein anderer Prozess hält sie.
    public static func versuchen(_ url: URL) -> Sperre? {
        let fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { close(fd); return nil }
        let pid = "\(getpid())\n"
        ftruncate(fd, 0)
        _ = pid.withCString { write(fd, $0, strlen($0)) }
        return Sperre(fd: fd, url: url)
    }

    /// Wartet, bis die Sperre frei ist (prüft jede `intervall` Sekunden). `abbrechen` beendet das Warten.
    public static func warten(_ url: URL, intervall: Double = 5, abbrechen: () -> Bool = { false }) -> Sperre? {
        while !abbrechen() {
            if let s = versuchen(url) { return s }
            Thread.sleep(forTimeInterval: intervall)
        }
        return nil
    }

    /// Hält gerade ein Prozess die Sperre? (für status und das UI)
    public static func gehalten(_ url: URL) -> Bool {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        if flock(fd, LOCK_SH | LOCK_NB) != 0 { return true }
        flock(fd, LOCK_UN)
        return false
    }

    public func freigeben() {
        flock(fd, LOCK_UN)
        close(fd)
    }
}
