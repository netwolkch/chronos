// ZipEintraege.swift – liest die Einträge eines ZIP aus dem zentralen Verzeichnis, ohne zu entpacken
// Kontext: Benutzerkontext. Läuft vor ditto: Zu diesem Zeitpunkt ist das ZIP noch nicht geprüft, die Signatur
// kommt erst nach dem Entpacken. Abgelehnt wird darum alles, was ausserhalb des Zielordners landen könnte:
// absolute Pfade, "..", Backslashes, Symlinks und Einträge, deren lokaler Kopf einen anderen Namen trägt.

import Foundation

public enum ZipEintraege {
    public struct Eintrag: Equatable, Sendable {
        public let name: String
        public let symlink: Bool

        public init(name: String, symlink: Bool = false) { self.name = name; self.symlink = symlink }
    }

    /// Liest das zentrale Verzeichnis. Alles, was nicht der erwarteten Form entspricht, wirft `UpdateFehler.entpacken`.
    public static func lesen(_ daten: Data) throws -> [Eintrag] {
        let b = [UInt8](daten)
        func u16(_ i: Int) throws -> Int {
            guard i >= 0, i + 2 <= b.count else { throw UpdateFehler.entpacken }
            return Int(b[i]) | Int(b[i + 1]) << 8
        }
        func u32(_ i: Int) throws -> Int {
            guard i >= 0, i + 4 <= b.count else { throw UpdateFehler.entpacken }
            return Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
        }
        func bytes(_ von: Int, _ laenge: Int) throws -> ArraySlice<UInt8> {
            guard von >= 0, laenge >= 0, von + laenge <= b.count else { throw UpdateFehler.entpacken }
            return b[von..<(von + laenge)]
        }

        // Ende des zentralen Verzeichnisses: am Schluss, dahinter höchstens 64 KB Kommentar
        guard b.count >= 22 else { throw UpdateFehler.entpacken }
        var ende = -1
        var i = b.count - 22
        let untergrenze = max(0, b.count - 22 - 0xFFFF)
        while i >= untergrenze {
            if try u32(i) == 0x0605_4b50 { ende = i; break }
            i -= 1
        }
        guard ende >= 0 else { throw UpdateFehler.entpacken }
        let anzahl = try u16(ende + 10), groesse = try u32(ende + 12), start = try u32(ende + 16)
        // Mehrteilige Archive und ZIP64 kommen in unseren Releases nicht vor
        guard try u16(ende + 4) == 0, try u16(ende + 6) == 0, anzahl != 0xFFFF, start != 0xFFFF_FFFF,
              start + groesse <= ende
        else { throw UpdateFehler.entpacken }

        var liste: [Eintrag] = []
        var p = start
        for _ in 0..<anzahl {
            guard try u32(p) == 0x0201_4b50 else { throw UpdateFehler.entpacken }
            let system = try u16(p + 4) >> 8   // 3 = Unix, dann stehen die Dateirechte in den oberen 16 Bit
            let nl = try u16(p + 28), xl = try u16(p + 30), kl = try u16(p + 32)
            let extern = try u32(p + 38), lokal = try u32(p + 42)
            let rohname = try bytes(p + 46, nl)
            guard let name = String(bytes: rohname, encoding: .utf8) else { throw UpdateFehler.entpacken }
            // Der lokale Kopf muss denselben Namen tragen, sonst sähe ditto etwas anderes als diese Prüfung
            guard try u32(lokal) == 0x0403_4b50, try bytes(lokal + 30, try u16(lokal + 26)).elementsEqual(rohname)
            else { throw UpdateFehler.entpacken }
            let modus = system == 3 ? (extern >> 16) & 0o170000 : 0
            liste.append(Eintrag(name: name, symlink: modus == 0o120000))
            p += 46 + nl + xl + kl
        }
        return liste
    }

    /// Liegen alle Einträge sicher unter `Chronos.app/` (oder in `__MACOSX/`, wo ditto Metadaten ablegt)?
    public static func pruefen(_ eintraege: [Eintrag]) throws {
        guard eintraege.contains(where: { $0.name.hasPrefix("Chronos.app/") }) else { throw UpdateFehler.entpacken }
        for e in eintraege {
            let teile = e.name.split(separator: "/", omittingEmptySubsequences: false)
            let leerInDerMitte = teile.dropLast().contains { $0.isEmpty }
            guard !e.symlink, !leerInDerMitte,
                  e.name.hasPrefix("Chronos.app/") || e.name.hasPrefix("__MACOSX/"),
                  !e.name.contains("\\"), !e.name.contains("\0"),
                  !teile.contains(where: { $0 == ".." || $0 == "." })
            else { throw UpdateFehler.entpacken }
        }
    }
}
