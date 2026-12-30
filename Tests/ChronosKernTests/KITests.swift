// KITests.swift – KI: Adresse, Schwärzen, Werkzeuge (Sperre, Zeitraum), Ablauf mit Obergrenze, beide Schnittstellen
// Kontext: Temp-Ordner und ein nachgestellter Dienst (URLProtocol). Es geht nichts ins Netz.
import Foundation
import Testing
@testable import ChronosKern

@Suite struct KIKonfigurationTests {
    @Test func adressen() throws {
        #expect(try KIAdresse(" https://api.langdock.com/openai/eu/v1/ ").basis == "https://api.langdock.com/openai/eu/v1")
        #expect(try KIAdresse("https://x.ch/v1/chat/completions").url("models").absoluteString == "https://x.ch/v1/models")
        #expect(try KIAdresse("http://localhost:11434/v1").ursprung == "http://localhost:11434")
        #expect(throws: Never.self) { try KIAdresse("http://127.0.0.1:1234/v1"); try KIAdresse("http://[::1]:1234/v1") }
        for s in ["http://192.168.1.5/v1", "http://localhost.evil.com/v1", "http://api.openai.com/v1"] {
            #expect(throws: KIAdresse.Fehler.unverschluesselt) { try KIAdresse(s) }
        }
        for s in ["", "api.openai.com/v1", "ftp://x.ch", "https://", "https://nutzer:pw@x.ch/v1", "https://x.ch/v1?key=1", "file:///etc"] {
            #expect(throws: KIAdresse.Fehler.ungueltig, "\(s)") { try KIAdresse(s) }
        }
    }

    @Test func verbindenNurMitBestaetigung() throws {
        var k = KIKonfiguration()
        #expect(!k.darfVerbinden)
        k.eingeschaltet = true
        #expect(!k.darfVerbinden)
        k.bestaetigteAdresse = k.adresse?.basis
        #expect(k.darfVerbinden && !k.bereit)
        k.modell = "gpt-x"
        #expect(k.bereit)
        // Anderer Dienst: neue Bestätigung nötig, Modell ist ein anderes
        k.vorlage = .anthropic
        #expect(!k.darfVerbinden && k.modell == "")
        k.vorlage = .langdock
        #expect(k.bereit)
        k.eingeschaltet = false
        #expect(!k.darfVerbinden)
    }

    @Test func kaputteDateiHeisstAus() throws {
        let o = tempOrdner(); defer { try? FileManager.default.removeItem(at: o) }
        let u = Ablage(ordner: o).ki
        #expect(KIKonfiguration.laden(u) == KIKonfiguration())
        try Data("{\"eingeschaltet\": true, \"vorlage\": 7}".utf8).write(to: u)
        #expect(!KIKonfiguration.laden(u).eingeschaltet)
        var k = KIKonfiguration(); k.eingeschaltet = true; k.gesperrteApps = ["a.b"]
        try k.speichern(u)
        #expect(KIKonfiguration.laden(u) == k)
    }
}

/// Schreibt kurz in den Anmelde-Schlüsselbund, darum nur auf Verlangen:
/// CHRONOS_SCHLUESSELBUND_TEST=1 swift test --filter Schluesselbund
@Test(.enabled(if: ProcessInfo.processInfo.environment["CHRONOS_SCHLUESSELBUND_TEST"] != nil))
func schluesselbundHinUndZurueck() throws {
    let konto = "https://test-\(UUID().uuidString).invalid"
    defer { try? Schluesselbund.entfernen(konto) }
    #expect(try Schluesselbund.lesen(konto) == nil && !Schluesselbund.vorhanden(konto))
    try Schluesselbund.sichern("eins", konto: konto)
    try Schluesselbund.sichern("zwei", konto: konto)
    #expect(try Schluesselbund.lesen(konto) == "zwei" && Schluesselbund.vorhanden(konto))
    try Schluesselbund.entfernen(konto)
    #expect(!Schluesselbund.vorhanden(konto))
}

@Suite struct SchwaerzerTests {
    func s(_ t: String) -> String { Schwaerzer.schwaerzen(t) }

    @Test func iban() {
        #expect(s("Konto CH93 0076 2011 6238 5295 7 Betrag") == "Konto [IBAN geschwärzt] Betrag")
        #expect(s("Konto CH93 0076 2011 6238 5295 7 BETRAG 50") == "Konto [IBAN geschwärzt] BETRAG 50")
        #expect(s("CH9300762011623852957") == "[IBAN geschwärzt]")
        #expect(s("DE89 3704 0044 0532 0130 00\nnächste Zeile") == "[IBAN geschwärzt]\nnächste Zeile")
        #expect(s("GB82 WEST 1234 5698 7654 32.") == "[IBAN geschwärzt].")
        // Eine Ziffer falsch gelesen: bei uns übliche Länder trotzdem
        #expect(s("CH93 0076 2011 6238 5296 7") == "[IBAN geschwärzt]")
    }

    @Test func karten() {
        #expect(s("Visa 4111 1111 1111 1111, gültig") == "Visa [Kartennummer geschwärzt], gültig")
        #expect(s("5500-0000-0000-0004") == "[Kartennummer geschwärzt]")
        // In Vierergruppen auch mit falscher Prüfziffer (Lesefehler), am Stück nur mit richtiger
        #expect(s("Visa 4111 1111 1111 1112") == "Visa [Kartennummer geschwärzt]")
        #expect(s("Ticket 4111111111111112") == "Ticket 4111111111111112")
    }

    @Test func geheimnisse() {
        for g in ["sk-ant-api03-abcdefGHIJKL1234567890", "ghp_abcdefghijklmnopqrstuvwxyz0123456789", "AKIAIOSFODNN7EXAMPLE",
                  "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N", "aB3dE5fG7hI9jK1lM3nO5pQ7rS9tU1vW3xY5"] {
            #expect(s("x \(g) y") == "x [Geheimnis geschwärzt] y", "\(g)")
        }
        #expect(s("Passwort: Sommer2026! ok") == "Passwort: [Geheimnis geschwärzt] ok")
        #expect(s("export API_KEY=abc12345xyz") == "export API_KEY=[Geheimnis geschwärzt]")
        #expect(!s("-----BEGIN RSA PRIVATE KEY-----\nMIIEow\nabc").contains("MIIEow"))
    }

    @Test func ibanUeberZweiZeilen() {
        #expect(s("IBAN CH93 0076 2011\n6238 5295 7\nBetrag") == "IBAN [IBAN geschwärzt]\nBetrag")
        #expect(s("CH93 0076 2011\nBern, 3011") == "CH93 0076 2011\nBern, 3011")
    }

    @Test func ahv() {
        #expect(s("AHV 756.9217.0769.85 x") == "AHV [AHV-Nummer geschwärzt] x")
        #expect(s("7569217076985") == "[AHV-Nummer geschwärzt]")
        #expect(s("7569217076984") == "7569217076984")
    }

    @Test func passwoerterInVarianten() {
        for t in ["Passwort\nSommer2026!", "Passwort:\nSommer2026!", "Benutzer\nPasswort\nadmin\nSommer2026!", "Das Passwort lautet Sommer2026!",
                  "Ihr neues Passwort ist: Sommer2026!", "Passwort (neu): Sommer2026!", "Passwort für admin: Sommer2026!", "PW: Sommer2026!",
                  "Benutzer: admin / Sommer2026!", "https://admin:Sommer2026@srv01.example.com/x", "curl -u admin:Sommer2026! https://x.ch", "curl-u admin:Sommer2026! https://x.ch",
                  "\"password\": \"Sommer2026!\"", "Passwort: Sommer 2026!", "Server=db;Password=Sommer2026!;"] {
            let e = s(t)
            #expect(!e.contains("Sommer") && !e.contains("2026") && e.contains("[Geheimnis geschwärzt]"), "\(t) → \(e)")
            #expect(s(e) == e, "\(e)")
        }
        #expect(s("Passwort: KorrektPferdBatterie") == "Passwort: [Geheimnis geschwärzt]")
        #expect(s("Passwort: Ab3$xy") == "Passwort: [Geheimnis geschwärzt]")
    }

    @Test func schluesselUndCodes() {
        for (t, weg) in [("Schlüssel 3f9a1c7be2d84f60a5b3c9d1e7f20486", "3f9a"), ("AKIAIOSFODNNEXAMPLE", "AKIA"),
                         ("123456-234567-345678-456789-\n567890-678901-789012-890123", "890123"), ("Ihr Bestätigungscode lautet 482913", "482913"),
                         ("Sicherheitscode\n482 913", "482"), ("482913 ist Ihr Code", "482913"), ("PIN: 4829", "4829")] {
            let e = s(t)
            #expect(!e.contains(weg) && e.contains("[Geheimnis geschwärzt]"), "\(t) → \(e)")
            #expect(s(e) == e, "\(e)")
        }
    }

    @Test func technischerTextBleibt() {
        for t in ["commit 6487569f1c7be2d84f60a5b3c9d1e7f204861234", "Exit Code 1603", "Fehlercode 10060", "Passwort ist falsch!", "Passwort ist abgelaufen",
                  "Passwort\nAnmelden", "Passwort vergessen?\nHilfe", "https://srv01:8443/x", "123456-234567", "Token abgelaufen"] {
            #expect(s(t) == t)
        }
    }

    @Test func normalerTextBleibt() {
        for t in ["Ticket #4711 Drucker Müller", "admin@SRV-FAB-01:~$ df -h", "Rechnung 2026-12-17, CHF 1'250.00", "Tel. +41 44 123 45 67",
                  "550e8400-e29b-41d4-a716-446655440000", "Passwort vergessen?", "1766361600000", "CH-8000 Zürich"] {
            #expect(s(t) == t)
        }
        let einmal = s("CH93 0076 2011 6238 5295 7, Passwort: Sommer2026!")
        #expect(s(einmal) == einmal)
    }
}

@Suite struct KIWerkzeugTests {
    func vorbereiten(_ abschnitte: [Testdaten.Abschnitt] = Testdaten.abschnitte) throws -> (URL, KIWerkzeuge) {
        let o = tempOrdner()
        try Testdaten.erzeugen(ordner: o, abschnitte: abschnitte)
        return (o, try KIWerkzeuge(ablage: Ablage(ordner: o), kalender: zuerich()))
    }

    @Test func suchenMitOderUndGruppen() throws {
        let (o, w) = try vorbereiten(); defer { try? FileManager.default.removeItem(at: o) }
        // UND fände nichts, es kommt nie beides vor
        let e = w.ausfuehren("suchen", eingabe: #"{"begriffe":["Druck","Konformität","Quittenmus"]}"#)
        #expect(e.text.contains("2 Fundstellen"))
        #expect(e.text.contains("Ticket #4711 Drucker Müller"))
        #expect(e.text.contains("17.12.2026 08:00–08:1"))
        #expect(w.gefunden.count == 2)
        #expect(w.ausfuehren("suchen", eingabe: #"{"begriffe":["Quittenmus"]}"#).text.hasPrefix("Keine Treffer"))
        #expect(!w.ausfuehren("suchen", eingabe: #"{"begriffe":["Drucker"],"app":"term"}"#).text.contains("Outlook"))
        // Sonderzeichen brechen die Abfrage nicht
        #expect(w.ausfuehren("suchen", eingabe: #"{"begriffe":["SRV-FAB-01","\" OR (","C:\\Windows*"]}"#).text.contains("Terminal"))
    }

    @Test func zeitraumIstHarteGrenze() throws {
        let (o, w) = try vorbereiten(); defer { try? FileManager.default.removeItem(at: o) }
        w.eingrenzen(von: zeitpunkt(2026, 12, 17, 8, 0), bis: zeitpunkt(2026, 12, 17, 8, 14), sperre: KISperre())
        #expect(w.ausfuehren("suchen", eingabe: #"{"begriffe":["Drucker","SRV-FAB-01"],"von":"2026-01-01","bis":"2026-12-31"}"#).text.hasPrefix("Keine Treffer"))
        let u = w.ausfuehren("tagesuebersicht", eingabe: #"{"von":"2026-12-17","bis":"2026-12-17"}"#).text
        #expect(u.contains("Edge") && !u.contains("Terminal"))
        #expect(w.ausfuehren("suchen", eingabe: #"{"begriffe":["x"],"von":"2026-12-18"}"#).text.contains("ausserhalb"))
        // Ein früher gefundener Frame ist ausserhalb des neuen Zeitraums nicht mehr lesbar
        let id = try #require(w.gefunden.keys.first)
        w.eingrenzen(von: zeitpunkt(2026, 12, 17, 8, 30), bis: zeitpunkt(2026, 12, 17, 9, 0), sperre: KISperre())
        #expect(w.ausfuehren("text_lesen", eingabe: "{\"frames\":[\(id)]}").text == "F\(id): nicht verfügbar.")
    }

    @Test func gesperrtesTauchtNirgendsAuf() throws {
        let (o, w) = try vorbereiten(); defer { try? FileManager.default.removeItem(at: o) }
        _ = w.ausfuehren("suchen", eingabe: #"{"begriffe":["Drucker"]}"#)
        let id = try #require(w.gefunden.keys.first)
        for sperre in [KISperre(apps: ["com.microsoft.Outlook"]), KISperre(titel: ["DRUCKER MÜLLER"])] {
            w.eingrenzen(von: 0, bis: .greatestFiniteMagnitude, sperre: sperre)
            #expect(w.ausfuehren("suchen", eingabe: #"{"begriffe":["Drucker"]}"#).text.hasPrefix("Keine Treffer"))
            let u = w.ausfuehren("tagesuebersicht", eingabe: #"{"von":"2026-12-17","bis":"2026-12-17"}"#).text
            #expect(u.contains("Terminal") && !u.contains("Outlook") && !u.contains("Drucker"))
            #expect(!w.ausfuehren("text_lesen", eingabe: "{\"frames\":[\(id)]}").text.contains("Drucker"))
        }
        // Ausnahmen der Aufnahme gelten auch für ältere Frames
        var k = Konfiguration(); k.excludedBundleIDs.append("com.apple.Terminal")
        w.eingrenzen(von: 0, bis: .greatestFiniteMagnitude, sperre: KISperre(ki: KIKonfiguration(), aufnahme: k))
        #expect(w.ausfuehren("suchen", eingabe: #"{"begriffe":["SRV-FAB-01"]}"#).text.hasPrefix("Keine Treffer"))
    }

    @Test func uebersichtUndText() throws {
        let (o, w) = try vorbereiten(); defer { try? FileManager.default.removeItem(at: o) }
        let u = w.ausfuehren("tagesuebersicht", eingabe: #"{"von":"2026-12-17T08:10","bis":"2026-12-17T08:35"}"#).text
        #expect(u.contains("08:15–08:29 (15 min) | Terminal | ssh admin@SRV-FAB-01"), "\(u)")
        #expect(u.contains("08:30–08:35 (5 min) | Microsoft Outlook"), "\(u)")
        let id = try #require(w.gefunden.values.first { $0.appName == "Terminal" }?.id)
        #expect(w.ausfuehren("text_lesen", eingabe: "{\"frames\":[\"F\(id)\"]}").text.contains("df -h"))
        #expect(w.ausfuehren("text_lesen", eingabe: #"{"frames":[999999]}"#).text.contains("nicht verfügbar"))
        #expect(w.ausfuehren("tagesuebersicht", eingabe: #"{"von":"2026-01-01","bis":"2026-12-31"}"#).text.contains("31 Tage"))
        #expect(w.ausfuehren("tagesuebersicht", eingabe: #"{"von":"gestern","bis":"2026-12-17"}"#).text.contains("keine Zeitangabe"))
        #expect(w.ausfuehren("suchen", eingabe: "{kaputt").text.contains("JSON"))
        #expect(w.ausfuehren("loeschen", eingabe: "{}").text.contains("gibt es nicht"))
    }

    @Test func geschwaerztVorDemKuerzen() throws {
        let lang = String(repeating: "Zahlung Miete ", count: 13)
        let (o, w) = try vorbereiten([.init(von: "08:00", bis: "08:02", bundle: "ch.bank", app: "Bank", titel: "CH93 0076 2011 6238 5295 7") { _ in
            "\(lang)CH93 0076 2011 6238 5295 7\nPasswort: Sommer2026!"
        }])
        defer { try? FileManager.default.removeItem(at: o) }
        let a = w.ausfuehren("suchen", eingabe: #"{"begriffe":["Zahlung"]}"#).text
        let id = try #require(w.gefunden.keys.first)
        let b = w.ausfuehren("text_lesen", eingabe: "{\"frames\":[\(id)]}").text
        for t in [a, b] { #expect(!t.contains("CH93") && !t.contains("0076") && !t.contains("Sommer"), "\(t)") }
        #expect(b.contains("[IBAN geschwärzt]"))
    }

    @Test func zeitangaben() {
        let k = zuerich()
        #expect(KIWerkzeuge.zeit("2026-12-17", ende: false, kalender: k) == zeitpunkt(2026, 12, 17, 0, 0))
        #expect(KIWerkzeuge.zeit("2026-12-17", ende: true, kalender: k) == zeitpunkt(2026, 12, 18, 0, 0))
        #expect(KIWerkzeuge.zeit("2026-12-17 08:30", ende: true, kalender: k) == zeitpunkt(2026, 12, 17, 8, 30))
        #expect(KIWerkzeuge.zeit("2026-12-17T07:30:00Z", ende: false, kalender: k) == zeitpunkt(2026, 12, 17, 8, 30))
        #expect(KIWerkzeuge.zeit("17.12.2026", ende: false, kalender: k) == nil)
    }
}

/// Dienst mit vorbereiteten Antworten. Die letzte wiederholt sich.
final class DrehbuchDienst: KIDienst, @unchecked Sendable {
    var antworten: [KIAntwort]
    var anfragen: [KIAnfrage] = []
    init(_ a: [KIAntwort]) { antworten = a }

    func antworten(_ a: KIAnfrage, text: @escaping @Sendable (String) -> Void) async throws -> KIAntwort {
        anfragen.append(a)
        let r = antworten.count > 1 ? antworten.removeFirst() : antworten[0]
        if !r.text.isEmpty { text(r.text) }
        return r
    }
    func modelle() async throws -> [String] { ["a"] }
}

final class Sammler: @unchecked Sendable {
    var gesendet: [KIGesendet] = []
    var text = ""
    func melden(_ e: KIEreignis) {
        switch e {
        case let .text(t): text += t
        case .verwerfen: text = ""
        case let .gesendet(g): gesendet.append(g)
        }
    }
}

@Suite struct KIGespraechTests {
    static func aufruf(_ n: String = "1", _ begriff: String = "Drucker") -> KIAntwort {
        KIAntwort(teile: [.denken("{\"type\":\"thinking\"}"), .text("Ich suche."), .aufruf(id: n, name: "suchen", eingabe: "{\"begriffe\":[\"\(begriff)\"]}")], ende: .werkzeuge)
    }
    static let fertig = KIAntwort(teile: [.text("Am 17.12. [F1]")], ende: .fertig)

    func vorbereiten(_ a: [KIAntwort], grenze: KIGespraech.Grenze = .init(), erlaubt: Bool = true) throws -> (URL, DrehbuchDienst, KIGespraech) {
        let o = tempOrdner()
        try Testdaten.erzeugen(ordner: o)
        let d = DrehbuchDienst(a)
        return (o, d, KIGespraech(tuer: KITuer(dienst: d, erlaubt: { erlaubt }), werkzeuge: try KIWerkzeuge(ablage: Ablage(ordner: o), kalender: zuerich()), grenze: grenze))
    }

    @Test func fragenUndNachfragen() async throws {
        let (o, d, g) = try vorbereiten([Self.aufruf(), Self.fertig, Self.fertig]); defer { try? FileManager.default.removeItem(at: o) }
        let s = Sammler()
        let r = try await g.fragen("Wo?", hinweis: "Jetzt", melden: s.melden)
        #expect(r == KIErgebnis(text: "Am 17.12. [F1]", grenze: false, abgeschnitten: false))
        #expect(s.text == "Am 17.12. [F1]")     // Zwischenbemerkung verworfen
        // Angezeigt wird genau das Gesendete
        guard case let .ergebnis(_, gesendet) = d.anfragen[1].nachrichten.last!.teile[0] else { Issue.record("kein Ergebnis"); return }
        #expect(s.gesendet.map(\.text) == [gesendet])
        #expect(gesendet.contains("Drucker Müller"))
        // Innerhalb der Frage bleibt der Denkblock, bei der Nachfrage fällt er weg, der Auszug geht erneut mit
        #expect(d.anfragen[1].nachrichten[1].teile.contains(.denken("{\"type\":\"thinking\"}")))
        _ = try await g.fragen("Und wann?", hinweis: "Jetzt", melden: s.melden)
        let alles = d.anfragen[2].nachrichten
        #expect(alles.count == 5)
        #expect(!alles.flatMap(\.teile).contains { if case .denken = $0 { return true } else { return false } })
        #expect(alles.flatMap(\.teile).contains(.ergebnis(id: "1", text: gesendet)))
    }

    @Test func obergrenzeAufrufe() async throws {
        let (o, d, g) = try vorbereiten([Self.aufruf("1"), Self.aufruf("2"), Self.fertig], grenze: .init(aufrufe: 2)); defer { try? FileManager.default.removeItem(at: o) }
        let r = try await g.fragen("Wo?", hinweis: "", melden: { _ in })
        #expect(r.grenze)
        #expect(d.anfragen.map(\.werkzeugeErlaubt) == [true, true, false])
        // Weitersuchen beginnt mit neuem Vorrat
        d.antworten = [Self.fertig]
        #expect(try await !g.fragen("weiter", hinweis: "", melden: { _ in }).grenze)
    }

    @Test func obergrenzeGiltAuchWennDerDienstSieIgnoriert() async throws {
        var a = Self.aufruf(); a.teile[1] = .text("Mehr weiss ich nicht.")
        let (o, d, g) = try vorbereiten([a], grenze: .init(aufrufe: 8, zeichen: 100)); defer { try? FileManager.default.removeItem(at: o) }
        let s = Sammler()
        let r = try await g.fragen("Wo?", hinweis: "", melden: s.melden)
        #expect(r.grenze && r.text == "Mehr weiss ich nicht.")
        #expect(d.anfragen.count == 2)
        #expect(s.gesendet.count == 1 && s.gesendet[0].text.count < 300)
        #expect(!g.nachrichten.last!.teile.contains { if case .aufruf = $0 { return true } else { return false } })
    }

    @Test func ausgeschaltetGehtNichtsHinaus() async throws {
        let (o, d, g) = try vorbereiten([Self.fertig], erlaubt: false); defer { try? FileManager.default.removeItem(at: o) }
        await #expect(throws: KIFehler.nichtErlaubt) { try await g.fragen("Wo?", hinweis: "", melden: { _ in }) }
        await #expect(throws: KIFehler.nichtErlaubt) { try await KITuer(dienst: d, erlaubt: { false }).modelle() }
        #expect(d.anfragen.isEmpty)
    }

    @Test func fehlerLaesstVerlaufUnveraendert() async throws {
        let (o, d, g) = try vorbereiten([Self.fertig]); defer { try? FileManager.default.removeItem(at: o) }
        _ = try await g.fragen("Eins", hinweis: "", melden: { _ in })
        let vorher = g.nachrichten
        d.antworten = [Self.aufruf(), KIAntwort(teile: [], ende: .abgelehnt)]
        await #expect(throws: KIFehler.abgelehnt) { try await g.fragen("Zwei", hinweis: "", melden: { _ in }) }
        #expect(g.nachrichten == vorher)
        d.antworten = [KIAntwort(teile: [], ende: .fertig)]
        await #expect(throws: KIFehler.leer) { try await g.fragen("Drei", hinweis: "", melden: { _ in }) }
        #expect(g.nachrichten == vorher)
    }

    @Test func verweise() {
        let r = KIVerweise.aufloesen("Am Montag [F12]. Dann [F7, F12] und [F99] sowie (F7).", bekannt: [7, 12])
        #expect(r.ids == [12, 7])
        #expect(r.text == "Am Montag\u{a0}[1](chronos-beleg:12). Dann\u{a0}[2](chronos-beleg:7)\u{a0}[1](chronos-beleg:12) und sowie\u{a0}[2](chronos-beleg:7).")
        #expect(KIVerweise.aufloesen("Text [F1", bekannt: [1]).text == "Text")
        #expect(KIVerweise.aufloesen("Taste [F5] nicht", bekannt: []).text == "Taste nicht")
    }
}

/// Stellt den HTTP-Server nach. Antworten nach Pfad, die Anfragen bleiben zum Prüfen.
final class Server: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var antworten: [String: (Int, [String: String], String)] = [:]
    nonisolated(unsafe) static var anfragen: [String: (URLRequest, [String: Any])] = [:]
    nonisolated(unsafe) static var anzahl: [String: Int] = [:]
    static let lock = NSLock()

    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        var d = Data()
        if let s = request.httpBodyStream {
            s.open(); defer { s.close() }
            var p = [UInt8](repeating: 0, count: 4096)
            while case let n = s.read(&p, maxLength: p.count), n > 0 { d.append(contentsOf: p[..<n]) }
        }
        let u = request.url!.absoluteString
        Self.lock.lock()
        let k = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        Self.anfragen[u] = (request, k)
        Self.anzahl[u, default: 0] += 1
        // Antwort für Anfragen mit reasoning_effort: unter „URL WERT“
        let (code, kopf, text) = (k["reasoning_effort"] as? String).flatMap { Self.antworten["\(u) \($0)"] } ?? Self.antworten[u] ?? (404, [:], "")
        Self.lock.unlock()
        let a = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: kopf)!
        if (300..<400).contains(code), let l = kopf["Location"] {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: l)!), redirectResponse: a)
        }
        client?.urlProtocol(self, didReceive: a, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    static func setzen(_ u: String, _ text: String) { setzen(u, 200, text) }
    static func setzen(_ u: String, _ code: Int, _ text: String, kopf: [String: String] = [:]) {
        lock.lock(); antworten[u] = (code, kopf, text); lock.unlock()
    }
    static func anfrage(_ u: String) -> (URLRequest, [String: Any])? { lock.lock(); defer { lock.unlock() }; return anfragen[u] }
}

@Suite struct HTTPDienstTests {
    func dienst(_ host: String, _ s: Schnittstelle) -> HTTPDienst {
        HTTPDienst(adresse: try! KIAdresse("https://\(host)/v1/"), schnittstelle: s, modell: "m", schluessel: "geheim", protokolle: [Server.self])
    }
    let frage = KIAnfrage(system: "S", nachrichten: [
        KINachricht(.nutzer, [.text("Wo?")]),
        KINachricht(.ki, [.denken(#"{"type":"thinking","thinking":"","signature":"abc"}"#), .aufruf(id: "a1", name: "suchen", eingabe: #"{"begriffe":["x"]}"#)]),
        KINachricht(.nutzer, [.ergebnis(id: "a1", text: "Treffer")]),
    ], werkzeuge: KIWerkzeuge.beschreibungen, werkzeugeErlaubt: true)

    /// Neuere OpenAI-Modelle: Werkzeuge nur mit reasoning_effort none. Einmal wiederholen, danach merken.
    @Test func denkenAusWennVerlangt() async throws {
        let u = "https://denk.test/v1/chat/completions"
        Server.setzen(u, 400, #"{"error":{"message":"400 On this model, function tools conflict with the default 'reasoning_effort' in Chat Completions."}}"#)
        Server.setzen(u + " none", "data: {\"choices\":[{\"delta\":{\"content\":\"Gut\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
        #expect(try await dienst("denk.test", .openai).antworten(frage) { _ in }.text == "Gut")
        #expect(Server.anzahl[u] == 2 && Server.anfrage(u)?.1["reasoning_effort"] as? String == "none")
        #expect(try await dienst("denk.test", .openai).antworten(frage) { _ in }.text == "Gut")
        #expect(Server.anzahl[u] == 3)

        // Hilft auch das nicht, kommt der Fehler, ohne endlose Wiederholung
        let v = "https://denk2.test/v1/chat/completions"
        Server.setzen(v, 400, #"{"error":{"message":"reasoning_effort unsupported"}}"#)
        await #expect(throws: KIFehler.dienst(400, "reasoning_effort unsupported")) { try await dienst("denk2.test", .openai).antworten(frage) { _ in } }
        #expect(Server.anzahl[v] == 2)
        // Andere Fehler werden nicht wiederholt
        let w = "https://denk3.test/v1/chat/completions"
        Server.setzen(w, 400, #"{"error":{"message":"kaputt"}}"#)
        await #expect(throws: KIFehler.dienst(400, "kaputt")) { try await dienst("denk3.test", .openai).antworten(frage) { _ in } }
        #expect(Server.anzahl[w] == 1 && Server.anfrage(w)?.1["reasoning_effort"] == nil)
    }

    @Test func openai() async throws {
        Server.setzen("https://o1.test/v1/chat/completions", """
        : ping

        data: {"choices":[{"delta":{"role":"assistant","content":"Ich "}}]}

        data: {"choices":[{"delta":{"content":"suche\u{2028}."}}]}

        data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"suchen","arguments":""}}]}}]}

        data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\\"begriffe\\":"}}]}}]}

        data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"[\\"a\\"]}"}},{"index":1,"id":"c2","function":{"name":"text_lesen","arguments":"{}"}}]}}]}

        data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

        data: [DONE]

        """)
        let s = Sammler()
        let a = try await dienst("o1.test", .openai).antworten(frage) { s.melden(.text($0)) }
        #expect(s.text == "Ich suche\u{2028}.")
        #expect(a == KIAntwort(teile: [.text("Ich suche\u{2028}."), .aufruf(id: "c1", name: "suchen", eingabe: #"{"begriffe":["a"]}"#),
                                       .aufruf(id: "c2", name: "text_lesen", eingabe: "{}")], ende: .werkzeuge))
        let (r, k) = try #require(Server.anfrage("https://o1.test/v1/chat/completions"))
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer geheim")
        let n = try #require(k["messages"] as? [[String: Any]])
        #expect(n.map { $0["role"] as? String } == ["system", "user", "assistant", "tool"])
        #expect(n[3]["tool_call_id"] as? String == "a1")
        #expect((k["tools"] as? [[String: Any]])?.count == 3 && k["tool_choice"] as? String == "auto")
        #expect(k["stream_options"] == nil && k["max_tokens"] == nil)
        // Alle Schemas sind gültiges JSON
        for w in KIWerkzeuge.beschreibungen { #expect((try JSONSerialization.jsonObject(with: Data(w.schema.utf8)) as? [String: Any])?["type"] as? String == "object") }
    }

    @Test func anthropic() async throws {
        Server.setzen("https://a1.test/v1/messages", """
        event: message_start
        data: {"type":"message_start","message":{"id":"m"}}

        data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}

        data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig"}}

        data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

        data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hallo"}}

        data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"t1","name":"suchen","input":{}}}

        data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\\"begriffe\\":[\\"a\\"]}"}}

        data: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}

        data: {"type":"message_stop"}

        """)
        var f = frage; f.werkzeugeErlaubt = false
        let a = try await dienst("a1.test", .anthropic).antworten(f) { _ in }
        #expect(a.ende == .werkzeuge && a.text == "Hallo" && a.teile.count == 3)
        #expect(a.teile[0] == .denken(#"{"signature":"sig","thinking":"","type":"thinking"}"#))
        #expect(a.teile[2] == .aufruf(id: "t1", name: "suchen", eingabe: #"{"begriffe":["a"]}"#))
        let (r, k) = try #require(Server.anfrage("https://a1.test/v1/messages"))
        #expect(r.value(forHTTPHeaderField: "x-api-key") == "geheim" && r.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(r.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        #expect((k["tool_choice"] as? [String: Any])?["type"] as? String == "none")
        let n = try #require(k["messages"] as? [[String: Any]])
        let ki = try #require(n[1]["content"] as? [[String: Any]])
        #expect(ki[0]["signature"] as? String == "abc")
        #expect((ki[1]["input"] as? [String: Any])?["begriffe"] as? [String] == ["x"])
        #expect((n[2]["content"] as? [[String: Any]])?.first?["tool_use_id"] as? String == "a1")
    }

    @Test func langdockMitBearer() async throws {
        Server.setzen("https://api.langdock.com/v1/models", #"{"data":[{"id":"b"},{"id":"a"},{"id":"a"}]}"#)
        #expect(try await dienst("api.langdock.com", .anthropic).modelle() == ["a", "b"])
        let r = try #require(Server.anfrage("https://api.langdock.com/v1/models")).0
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer geheim" && r.value(forHTTPHeaderField: "x-api-key") == nil)
    }

    @Test func fehler() async throws {
        for (n, f) in [(401, KIFehler.schluessel), (404, .nichtGefunden), (429, .limit), (500, .dienst(500, "kaputt"))] {
            Server.setzen("https://f\(n).test/v1/chat/completions", n, #"{"error":{"message":"kaputt"}}"#)
            await #expect(throws: f) { try await dienst("f\(n).test", .openai).antworten(frage) { _ in } }
        }
        // Abbruch mittendrin und Fehler im Strom
        Server.setzen("https://halb.test/v1/chat/completions", "data: {\"choices\":[{\"delta\":{\"content\":\"Hal\"}}]}\n\n")
        await #expect(throws: KIFehler.unverstaendlich) { try await dienst("halb.test", .openai).antworten(frage) { _ in } }
        Server.setzen("https://strom.test/v1/messages", "data: {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}\n\n")
        await #expect(throws: KIFehler.dienst(0, "Overloaded")) { try await dienst("strom.test", .anthropic).antworten(frage) { _ in } }
        Server.setzen("https://html.test/v1/chat/completions", "<html>Anmelden</html>")
        await #expect(throws: KIFehler.unverstaendlich) { try await dienst("html.test", .openai).antworten(frage) { _ in } }
    }

    @Test func folgtKeinerUmleitung() async throws {
        Server.setzen("https://um.test/v1/models", 302, "", kopf: ["Location": "https://fremd.test/v1/models"])
        Server.setzen("https://fremd.test/v1/models", #"{"data":[{"id":"x"}]}"#)
        await #expect(throws: (any Error).self) { try await dienst("um.test", .openai).modelle() }
        #expect(Server.anfrage("https://fremd.test/v1/models") == nil)
    }
}
