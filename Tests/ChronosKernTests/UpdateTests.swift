// UpdateTests.swift – Update: Versionen, Abfrage ohne Anmeldung, Weiterleitung, Signaturprüfung, Austausch der App
// Kontext: Temp-Ordner, nachgestellter Server. Der Austausch läuft mit einer Attrappe und erfundenem Label.
import Foundation
import Testing
@testable import ChronosKern

final class GitHubAttrappe: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var antworten: [String: (Int, [String: String], Data)] = [:] // Schlüssel: Test + URL
    static let lock = NSLock()
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        // Ein Anmelde-Header wäre ein Fehler: Die Abfrage ist anonym
        let anonym = request.value(forHTTPHeaderField: "Authorization") == nil
        let k = (request.value(forHTTPHeaderField: "X-Test") ?? "") + " " + request.url!.absoluteString
        Self.lock.lock(); let (c, h, d) = (anonym ? Self.antworten[k] : nil) ?? (404, [:], Data()); Self.lock.unlock()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: c, httpVersion: nil, headerFields: h)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: d)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite struct UpdateTests {
    func dienst(_ test: String, _ a: [String: (Int, [String: String], Data)]) -> UpdateDienst {
        GitHubAttrappe.lock.lock()
        for (u, x) in a { GitHubAttrappe.antworten["\(test) \(u)"] = x }
        GitHubAttrappe.lock.unlock()
        let k = URLSessionConfiguration.ephemeral
        k.protocolClasses = [GitHubAttrappe.self]
        k.httpAdditionalHeaders = ["X-Test": test]
        return UpdateDienst(konfiguration: k)
    }

    @discardableResult func sh(_ s: String) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-f", "-c", s]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit(); return p.terminationStatus
    }

    @Test func versionen() {
        #expect(Version("v0.3.10")! > Version("0.3.9")!)
        #expect(Version("1.0.0")! > Version("0.99.99")!)
        #expect(!(Version("0.3.1")! < Version("v0.3.1")!))
        for s in ["", "1.2", "1.2.3.4", "1.2.x", "1..3", "v1.2.3-beta"] { #expect(Version(s) == nil, "\(s)") }
    }

    let latest = "https://api.github.com/repos/netwolkch/chronos/releases/latest"
    let datei = "https://api.github.com/repos/netwolkch/chronos/releases/assets/7"
    func json(_ url: String, digest: String) -> Data {
        Data(#"{"tag_name":"v9.0.0","html_url":"https://github.com/x","assets":[{"name":"Chronos-9.0.0.zip.sha256","url":"\#(url)8"},{"name":"Chronos-9.0.0.zip","url":"\#(url)","digest":"sha256:\#(digest)"}]}"#.utf8)
    }

    @Test func abfrageUndDownload() async throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let inhalt = Data("zip".utf8)
        let d = dienst("gut", [latest: (200, [:], json(datei, digest: UpdatePruefung.sha256(inhalt))),
                               datei: (200, [:], inhalt)])
        let r = try await d.neuesterRelease()
        #expect(r.version.description == "9.0.0")
        #expect(try Data(contentsOf: try await d.laden(r, nach: o)) == inhalt)
    }

    @Test func fehler() async throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        for (n, f) in [(401, UpdateFehler.server(401)), (403, .gesperrt), (429, .gesperrt), (404, .keinRelease), (500, .server(500))] {
            await #expect(throws: f) { try await dienst("f\(n)", [latest: (n, [:], Data())]).neuesterRelease() }
        }
        // Nur Dateien von GitHub
        await #expect(throws: UpdateFehler.unlesbar) { try await dienst("fremd", [latest: (200, [:], json("https://boese.example/7", digest: "00"))]).neuesterRelease() }
        let d = dienst("kaputt", [latest: (200, [:], json(datei, digest: "00")), datei: (200, [:], Data("x".utf8))])
        let r = try await d.neuesterRelease()
        await #expect(throws: UpdateFehler.pruefsumme) { try await d.laden(r, nach: o) }
    }

    @Test func weiterleitungNurHttps() {
        func folgt(_ u: String) -> Bool { UpdateDienst.Weiterleitung.folgen(URLRequest(url: URL(string: u)!)) != nil }
        #expect(folgt("https://release-assets.githubusercontent.com/a"))
        #expect(!folgt("http://api.github.com/b"))
    }

    /// Ad hoc signierte Attrappen: Die Anforderung ist dort der Hash, nur dieselbe App besteht.
    @Test func signatur() async throws { try await UpdatePruefung.imEigenenThread { try signaturPruefen() } }

    func signaturPruefen() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        try sh("""
            cd '\(o.path)'
            for n in a b; do
              for d in $n/Chronos.app $n/Chronos.app/Contents/Helpers/ChronosAufnahme.app; do
                mkdir -p $d/Contents/MacOS; cp /usr/bin/true $d/Contents/MacOS/x
                plutil -create xml1 $d/Contents/Info.plist
                plutil -insert CFBundleExecutable -string x $d/Contents/Info.plist
                plutil -insert CFBundleIdentifier -string t.$n $d/Contents/Info.plist
                plutil -insert CFBundleShortVersionString -string 9.0.0 $d/Contents/Info.plist
              done
              codesign -f -s - $n/Chronos.app/Contents/Helpers/ChronosAufnahme.app; codesign -f -s - $n/Chronos.app
              ditto -c -k --keepParent $n/Chronos.app $n.zip
            done
            """)
        let a = o.appendingPathComponent("a/Chronos.app"), b = o.appendingPathComponent("b/Chronos.app")
        func packen(_ zip: String, _ v: String, _ n: String) throws -> URL {
            let z = o.appendingPathComponent(n); try FileManager.default.createDirectory(at: z, withIntermediateDirectories: true)
            return try UpdatePruefung.auspacken(o.appendingPathComponent(zip), in: z, vorbild: a, version: Version(v)!)
        }
        #expect(try packen("a.zip", "9.0.0", "1").lastPathComponent == "Chronos.app")
        #expect(throws: UpdateFehler.signatur) { try packen("b.zip", "9.0.0", "2") }
        #expect(throws: UpdateFehler.falscheVersion) { try packen("a.zip", "9.0.1", "3") }
        #expect(throws: UpdateFehler.entpacken) { try packen("fehlt.zip", "9.0.0", "4") }
        #expect(!UpdatePruefung.gleicheHerkunft(b, wie: a))
        // Nachträglich verändert
        try sh("print x >> '\(a.path)/Contents/Helpers/ChronosAufnahme.app/Contents/MacOS/x'")
        #expect(!UpdatePruefung.gleicheHerkunft(a, wie: a))
    }

    /// Das Skript mit einer Attrappe von `open` (Funktion vorangestellt).
    @Test(arguments: [true, false]) func tausch(oeffnet: Bool) async throws {
        try await UpdatePruefung.imEigenenThread { try tauschPruefen(oeffnet) }
    }

    func tauschPruefen(_ oeffnet: Bool) throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        try sh("cd '\(o.path)'; mkdir -p ziel/Chronos.app tmp/neu/Chronos.app; print alt > ziel/Chronos.app/v; print neu > tmp/neu/Chronos.app/v")
        let ziel = o.appendingPathComponent("ziel/Chronos.app")
        let kopf = "emulate -R zsh\nopen() { [[ $(<$1/v) == alt ]] || return \(oeffnet ? 0 : 1) }\n"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-f", "-c", kopf + UpdateTausch.skript, "t", ziel.path, o.appendingPathComponent("tmp/neu/Chronos.app").path, "999999", "ch.netwolk.chronos.gibtesnicht"]
        p.standardOutput = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == (oeffnet ? 0 : 1))
        #expect(try String(contentsOf: ziel.appendingPathComponent("v"), encoding: .utf8) == (oeffnet ? "neu\n" : "alt\n"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: o.appendingPathComponent("ziel").path) == ["Chronos.app"])
    }
}
