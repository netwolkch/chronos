// UpdatePruefung.swift – entpacken und prüfen, ob ein Update wirklich von uns stammt
// Kontext: Benutzerkontext. Verlangt wird die Signatur-Anforderung (Designated Requirement) des laufenden Chronos:
// gleiche Bundle-ID und gleiches Zertifikat. Bei einem ad hoc signierten Build ist das der Hash genau dieses Builds,
// dann besteht kein Update die Prüfung (gewollt).

import CryptoKit
import Foundation
import Security

public enum UpdatePruefung {
    static let helfer = "Contents/Helpers/ChronosAufnahme.app"

    static func sha256(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    /// Führt blockierende Arbeit auf einem eigenen Thread aus. Die Signaturprüfung wartet auf weitere Threads und
    /// kann hängen, wenn sie einen aus dem Vorrat von Swift Concurrency belegt.
    public static func imEigenenThread<T: Sendable>(_ arbeit: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            Thread { c.resume(with: Result(catching: arbeit)) }.start()
        }
    }

    /// Entpackt das ZIP und liefert die geprüfte Chronos.app. `vorbild` ist das installierte Chronos.
    public static func auspacken(_ zip: URL, in ordner: URL, vorbild: URL, version: Version) throws -> URL {
        // Vor ditto: Das ZIP ist noch nicht geprüft und darf nichts ausserhalb von `neu` anlegen
        guard let daten = try? Data(contentsOf: zip, options: .mappedIfSafe) else { throw UpdateFehler.entpacken }
        try ZipEintraege.pruefen(ZipEintraege.lesen(daten))
        let ziel = ordner.appendingPathComponent("neu")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, ziel.path]
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        let app = ziel.appendingPathComponent("Chronos.app")
        guard p.terminationStatus == 0,
              (try? FileManager.default.attributesOfItem(atPath: app.path)[.type] as? FileAttributeType) == .typeDirectory
        else { throw UpdateFehler.entpacken }
        guard gleicheHerkunft(app, wie: vorbild),
              gleicheHerkunft(app.appendingPathComponent(helfer), wie: vorbild.appendingPathComponent(helfer))
        else { throw UpdateFehler.signatur }
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleShortVersionString"] as? String == version.description else { throw UpdateFehler.falscheVersion }
        return app
    }

    /// Ist `neu` unversehrt und erfüllt es die Signatur-Anforderung von `vorbild`?
    public static func gleicheHerkunft(_ neu: URL, wie vorbild: URL) -> Bool {
        func code(_ u: URL) -> SecStaticCode? {
            var c: SecStaticCode?
            return SecStaticCodeCreateWithPath(u as CFURL, [], &c) == errSecSuccess ? c : nil
        }
        var anforderung: SecRequirement?
        guard let a = code(vorbild), let b = code(neu),
              SecCodeCopyDesignatedRequirement(a, [], &anforderung) == errSecSuccess, let anforderung
        else { return false }
        let streng = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(b, streng, anforderung) == errSecSuccess
    }
}
