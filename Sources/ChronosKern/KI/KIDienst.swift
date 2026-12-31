// KIDienst.swift – Verbindung zum KI-Dienst: Nachrichten, HTTP, Streaming
// Kontext: Benutzerkontext, nur UI. Die einzige Stelle in Chronos, die eine Netzwerkverbindung aufbaut. Aufgerufen wird
// sie nur über KITuer (KITuer.swift). Zwei Schnittstellen: OpenAI-kompatibel (chat/completions) und Anthropic (messages).

import Foundation

/// Ein Teil einer Nachricht. Bewusst eine Liste statt eines einzelnen Textes, damit später weitere Arten dazukommen
/// können (Design Q2).
public enum KITeil: Equatable, Sendable {
    case text(String)
    /// `eingabe` ist JSON, so wie es der Dienst geliefert hat.
    case aufruf(id: String, name: String, eingabe: String)
    case ergebnis(id: String, text: String)
    /// Denkblock von Claude (JSON). Muss innerhalb einer Frage unverändert zurück.
    case denken(String)
}

public struct KINachricht: Equatable, Sendable {
    public enum Rolle: Sendable { case nutzer, ki }
    public var rolle: Rolle
    public var teile: [KITeil]
    public init(_ rolle: Rolle, _ teile: [KITeil]) { self.rolle = rolle; self.teile = teile }
}

public struct KIWerkzeugBeschreibung: Sendable {
    public let name: String
    public let text: String
    /// JSON-Schema der Eingabe.
    public let schema: String
}

public struct KIAnfrage: Sendable {
    public var system: String
    public var nachrichten: [KINachricht]
    public var werkzeuge: [KIWerkzeugBeschreibung]
    /// false: Die KI muss jetzt antworten (Obergrenze erreicht).
    public var werkzeugeErlaubt: Bool
}

public struct KIAntwort: Equatable, Sendable {
    public enum Ende: Sendable { case fertig, werkzeuge, abgeschnitten, abgelehnt }
    public var teile: [KITeil]
    public var ende: Ende
    public init(teile: [KITeil], ende: Ende) { self.teile = teile; self.ende = ende }

    public var text: String {
        teile.compactMap { if case let .text(t) = $0 { return t } else { return nil } }.joined()
    }
}

public enum KIFehler: Error, Equatable {
    case nichtErlaubt
    case schluessel                 // 401, 403
    case nichtGefunden              // 404: Adresse oder Modell
    case limit                      // 429
    case umleitung
    case keineVerbindung(String)
    case dienst(Int, String)
    case unverstaendlich
    case abgelehnt
    case leer
    case zuordnung                  // Projekte: Antwort ohne lesbare Zuordnung
    case einstellungen              // einstellungen.json nicht lesbar: ohne die Ausnahmen geht nichts hinaus

    public var text: String {
        switch self {
        case .nichtErlaubt: return L("Die KI ist ausgeschaltet oder die Adresse ist noch nicht bestätigt (Einstellungen › KI).", "AI is turned off or the address has not been confirmed yet (Settings › AI).")
        case .schluessel: return L("Der Dienst lehnt den API-Schlüssel ab. Prüfe ihn in Einstellungen › KI.", "The service rejected the API key. Check it in Settings › AI.")
        case .nichtGefunden: return L("Adresse oder Modell gibt es beim Dienst nicht. Prüfe beides in Einstellungen › KI.", "The service does not know this address or model. Check both in Settings › AI.")
        case .limit: return L("Das Limit des Dienstes ist erreicht. Versuche es in einer Minute noch einmal.", "The service's limit has been reached. Try again in a minute.")
        case .umleitung: return L("Der Dienst wollte auf eine andere Adresse umleiten. Chronos folgt nicht, damit nichts an einen fremden Server geht.", "The service tried to redirect to another address. Chronos does not follow, so nothing goes to an unknown server.")
        case let .keineVerbindung(t): return L("Keine Verbindung zum Dienst: \(t)", "Could not connect to the service: \(t)")
        case let .dienst(n, t): return L("Der Dienst meldet einen Fehler", "The service reported an error") + (n > 0 ? " (\(n))" : "") + (t.isEmpty ? "." : ": \(t)")
        case .unverstaendlich: return L("Die Antwort des Dienstes ist unvollständig oder nicht lesbar. Passt die Schnittstelle in Einstellungen › KI?", "The service's answer is incomplete or not readable. Is the interface in Settings › AI correct?")
        case .abgelehnt: return L("Der Dienst hat die Antwort verweigert.", "The service declined to answer.")
        case .leer: return L("Der Dienst hat keine Antwort geliefert. Versuche es noch einmal.", "The service returned no answer. Try again.")
        case .zuordnung: return L("Die KI hat keine lesbare Zuordnung geliefert. Versuche es noch einmal oder wähle ein anderes Modell.", "The AI returned no readable assignment. Try again or choose another model.")
        case .einstellungen: return L("Deine Einstellungen (einstellungen.json) sind nicht lesbar. Ohne die Ausnahmen darin geht nichts an die KI.", "Your settings (einstellungen.json) cannot be read. Without the exclusions in them, nothing goes to the AI.")
        }
    }
}

public protocol KIDienst: Sendable {
    /// Schickt die Anfrage und liefert die ganze Antwort. `text` meldet den Text, sobald er eintrifft.
    func antworten(_ a: KIAnfrage, text: @escaping @Sendable (String) -> Void) async throws -> KIAntwort
    func modelle() async throws -> [String]
}

public final class HTTPDienst: NSObject, KIDienst, URLSessionTaskDelegate, @unchecked Sendable {
    let adresse: KIAdresse
    let schnittstelle: Schnittstelle
    let modell: String
    private let schluessel: String?
    private let sitzung: URLSession
    /// Modelle, die Werkzeuge nur mit `reasoning_effort: none` annehmen. Gemerkt bis zum Beenden, damit nicht jede
    /// Anfrage zweimal hinausgeht.
    private static let ohneDenkenLock = NSLock()
    nonisolated(unsafe) private static var ohneDenken: Set<String> = []
    private var ohneDenken: Bool {
        get { Self.ohneDenkenLock.withLock { Self.ohneDenken.contains("\(adresse.basis) \(modell)") } }
        set { Self.ohneDenkenLock.withLock { if newValue { Self.ohneDenken.insert("\(adresse.basis) \(modell)") } } }
    }

    public init(adresse: KIAdresse, schnittstelle: Schnittstelle, modell: String, schluessel: String?,
                protokolle: [AnyClass]? = nil) {
        self.adresse = adresse
        self.schnittstelle = schnittstelle
        self.modell = modell
        self.schluessel = schluessel.flatMap { $0.isEmpty ? nil : $0 }
        // Ohne Cookies und Zwischenspeicher: Es bleibt nichts von den Fragen auf der Platte.
        let k = URLSessionConfiguration.ephemeral
        k.httpCookieStorage = nil
        k.urlCache = nil
        k.timeoutIntervalForRequest = 180
        k.timeoutIntervalForResource = 600
        if let protokolle { k.protocolClasses = protokolle }
        sitzung = URLSession(configuration: k)
        super.init()
    }

    deinit { sitzung.finishTasksAndInvalidate() }

    /// Keine Umleitungen: Schlüssel und Text gingen sonst an einen anderen Server.
    public func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse,
                           newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    private func anfrage(_ ende: String) -> URLRequest {
        var r = URLRequest(url: adresse.url(ende))
        r.setValue("Chronos", forHTTPHeaderField: "User-Agent")
        switch schnittstelle {
        case .openai:
            if let schluessel { r.setValue("Bearer \(schluessel)", forHTTPHeaderField: "Authorization") }
        case .anthropic:
            r.setValue(adresse.host == "api.anthropic.com" ? "2026-10-21" : "2023-06-01", forHTTPHeaderField: "anthropic-version")
            // Langdock verlangt auch auf der Anthropic-Schnittstelle Bearer, sonst gilt x-api-key
            if let schluessel {
                if adresse.host == "langdock.com" || adresse.host.hasSuffix(".langdock.com") { r.setValue("Bearer \(schluessel)", forHTTPHeaderField: "Authorization") }
                else { r.setValue(schluessel, forHTTPHeaderField: "x-api-key") }
            }
        }
        return r
    }

    public func modelle() async throws -> [String] {
        do {
            let (d, a) = try await sitzung.data(for: anfrage("models"), delegate: self)
            try Self.pruefen(a, d)
            guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let l = o["data"] as? [[String: Any]]
            else { throw KIFehler.unverstaendlich }
            return Array(Set(l.compactMap { $0["id"] as? String })).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        } catch { throw ohneSchluessel(Self.uebersetzen(error)) }
    }

    public func antworten(_ a: KIAnfrage, text: @escaping @Sendable (String) -> Void) async throws -> KIAntwort {
        do {
            do { return try await senden(a, text: text) } catch let KIFehler.dienst(400, t)
                where schnittstelle == .openai && !ohneDenken && t.contains("reasoning_effort") {
                // Neuere OpenAI-Modelle denken von sich aus und lehnen das hier zusammen mit Werkzeugen ab.
                // Das Feld nur dann mitschicken: Andere Modelle und Server kennen es nicht.
                ohneDenken = true
                return try await senden(a, text: text)
            }
        } catch { throw ohneSchluessel(error) }
    }

    /// Manche Dienste wiederholen den Schlüssel in der Fehlermeldung. Die landet im UI und im Verlauf.
    func ohneSchluessel(_ e: Error) -> Error {
        guard let schluessel, case let KIFehler.dienst(n, t) = e else { return e }
        return KIFehler.dienst(n, t.replacingOccurrences(of: schluessel, with: "…"))
    }

    private func senden(_ a: KIAnfrage, text: @escaping @Sendable (String) -> Void) async throws -> KIAntwort {
        var leser: KIStromLeser
        var r: URLRequest
        switch schnittstelle {
        case .openai:
            r = anfrage("chat/completions")
            var k = OpenAIFormat.koerper(a, modell: modell)
            if ohneDenken { k["reasoning_effort"] = "none" }
            r.httpBody = try JSONSerialization.data(withJSONObject: k, options: .sortedKeys)
            leser = OpenAIFormat.Leser()
        case .anthropic:
            r = anfrage("messages")
            r.httpBody = try JSONSerialization.data(withJSONObject: AnthropicFormat.koerper(a, modell: modell), options: .sortedKeys)
            leser = AnthropicFormat.Leser()
        }
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        do {
            let (strom, antwort) = try await sitzung.bytes(for: r, delegate: self)
            if (antwort as? HTTPURLResponse)?.statusCode != 200 {
                var d = Data()
                for try await b in strom { d.append(b); if d.count > 20_000 { break } }
                try Self.pruefen(antwort, d)
            }
            // Selbst an \n trennen: `lines` trennt auch an U+2028, das in JSON unmaskiert vorkommen darf.
            var zeile = Data()
            for try await b in strom {
                if b != 0x0A { zeile.append(b); continue }
                if let t = try leser.zeile(zeile) { text(t) }
                zeile.removeAll(keepingCapacity: true)
                if leser.fertig { break }
            }
            if !leser.fertig, !zeile.isEmpty, let t = try leser.zeile(zeile) { text(t) }
            return try leser.antwort()
        } catch { throw Self.uebersetzen(error) }
    }

    static func pruefen(_ a: URLResponse, _ d: Data) throws {
        guard let n = (a as? HTTPURLResponse)?.statusCode else { throw KIFehler.unverstaendlich }
        switch n {
        case 200..<300: return
        case 300..<400: throw KIFehler.umleitung
        case 401, 403: throw KIFehler.schluessel
        case 404: throw KIFehler.nichtGefunden
        case 429: throw KIFehler.limit
        default: throw KIFehler.dienst(n, meldung(try? JSONSerialization.jsonObject(with: d)))
        }
    }

    /// Fehlertext aus {"error": {"message": …}}, {"error": "…"} oder {"message": …}.
    static func meldung(_ o: Any?) -> String {
        guard let o = o as? [String: Any] else { return "" }
        let t = (o["error"] as? [String: Any])?["message"] as? String ?? o["error"] as? String ?? o["message"] as? String ?? ""
        return String(t.prefix(300))
    }

    static func uebersetzen(_ e: Error) -> Error {
        if e is KIFehler || e is CancellationError { return e }
        if let u = e as? URLError { return u.code == .cancelled ? CancellationError() : KIFehler.keineVerbindung(u.localizedDescription) }
        return KIFehler.keineVerbindung(e.localizedDescription)
    }
}

/// Setzt die Antwort aus den Zeilen eines Server-Sent-Events-Stroms zusammen.
protocol KIStromLeser {
    /// Verarbeitet eine Zeile und liefert neuen sichtbaren Text.
    mutating func zeile(_ d: Data) throws -> String?
    var fertig: Bool { get }
    func antwort() throws -> KIAntwort
}

func ssePayload(_ d: Data) -> Data? {
    guard d.starts(with: Data("data:".utf8)) else { return nil }
    var r = d.dropFirst(5)
    while let c = r.first, c == 0x20 { r = r.dropFirst() }
    while let c = r.last, c == 0x0D || c == 0x20 { r = r.dropLast() }
    return r.isEmpty ? nil : Data(r)
}

private func objekt(_ json: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
}

// MARK: OpenAI-kompatibel

enum OpenAIFormat {
    /// Nur Felder, die alle kompatiblen Server kennen (Langdock lehnt z. B. stream_options ab).
    static func koerper(_ a: KIAnfrage, modell: String) -> [String: Any] {
        var n: [[String: Any]] = [["role": "system", "content": a.system]]
        for x in a.nachrichten {
            var texte: [String] = [], aufrufe: [[String: Any]] = []
            for t in x.teile {
                switch t {
                case let .text(s): texte.append(s)
                case let .aufruf(id, name, eingabe):
                    aufrufe.append(["id": id, "type": "function", "function": ["name": name, "arguments": eingabe.isEmpty ? "{}" : eingabe]])
                case let .ergebnis(id, text): n.append(["role": "tool", "tool_call_id": id, "content": text])
                case .denken: break
                }
            }
            if x.rolle == .nutzer {
                if !texte.isEmpty { n.append(["role": "user", "content": texte.joined(separator: "\n")]) }
            } else {
                var m: [String: Any] = ["role": "assistant", "content": texte.joined()]
                if !aufrufe.isEmpty { m["tool_calls"] = aufrufe }
                n.append(m)
            }
        }
        return ["model": modell, "messages": n, "stream": true, "tool_choice": a.werkzeugeErlaubt ? "auto" : "none",
                "tools": a.werkzeuge.map { ["type": "function", "function": ["name": $0.name, "description": $0.text, "parameters": objekt($0.schema)]] }]
    }

    struct Leser: KIStromLeser {
        private var text = ""
        private var aufrufe: [Int: (id: String, name: String, eingabe: String)] = [:]
        private var grund: String?
        private(set) var fertig = false

        mutating func zeile(_ d: Data) throws -> String? {
            guard let p = ssePayload(d) else { return nil }
            if p == Data("[DONE]".utf8) { fertig = true; return nil }
            guard let o = (try? JSONSerialization.jsonObject(with: p)) as? [String: Any] else { throw KIFehler.unverstaendlich }
            if let e = o["error"], !(e is NSNull) { throw KIFehler.dienst(0, HTTPDienst.meldung(o)) }
            guard let w = (o["choices"] as? [[String: Any]])?.first else { return nil }
            if let g = w["finish_reason"] as? String { grund = g }
            guard let delta = w["delta"] as? [String: Any] else { return nil }
            for t in delta["tool_calls"] as? [[String: Any]] ?? [] {
                let i = t["index"] as? Int ?? aufrufe.count
                var x = aufrufe[i] ?? ("", "", "")
                if let id = t["id"] as? String, !id.isEmpty { x.id = id }
                let f = t["function"] as? [String: Any]
                if let n = f?["name"] as? String, !n.isEmpty { x.name = n }
                if let a = f?["arguments"] as? String { x.eingabe += a }
                aufrufe[i] = x
            }
            guard let neu = delta["content"] as? String, !neu.isEmpty else { return nil }
            text += neu
            return neu
        }

        func antwort() throws -> KIAntwort {
            // Ohne finish_reason ist die Verbindung mittendrin abgebrochen
            guard let grund else { throw KIFehler.unverstaendlich }
            var teile: [KITeil] = text.isEmpty ? [] : [.text(text)]
            if grund == "content_filter" { return KIAntwort(teile: teile, ende: .abgelehnt) }
            if grund == "length" { return KIAntwort(teile: teile, ende: .abgeschnitten) }
            // Manche Server melden „stop“, obwohl sie Werkzeuge aufrufen
            for (i, x) in aufrufe.sorted(by: { $0.key < $1.key }) {
                teile.append(.aufruf(id: x.id.isEmpty ? "aufruf_\(i)" : x.id, name: x.name, eingabe: x.eingabe))
            }
            return KIAntwort(teile: teile, ende: aufrufe.isEmpty ? .fertig : .werkzeuge)
        }
    }
}

// MARK: Anthropic

enum AnthropicFormat {
    static func koerper(_ a: KIAnfrage, modell: String) -> [String: Any] {
        let n: [[String: Any]] = a.nachrichten.map { x in
            ["role": x.rolle == .nutzer ? "user" : "assistant", "content": x.teile.map { t -> [String: Any] in
                switch t {
                case let .text(s): return ["type": "text", "text": s]
                case let .aufruf(id, name, eingabe): return ["type": "tool_use", "id": id, "name": name, "input": objekt(eingabe)]
                case let .ergebnis(id, text): return ["type": "tool_result", "tool_use_id": id, "content": text]
                case let .denken(json): return objekt(json)
                }
            }]
        }
        return ["model": modell, "max_tokens": 16_000, "stream": true, "system": a.system, "messages": n,
                "tool_choice": ["type": a.werkzeugeErlaubt ? "auto" : "none"],
                "tools": a.werkzeuge.map { ["name": $0.name, "description": $0.text, "input_schema": objekt($0.schema)] }]
    }

    struct Leser: KIStromLeser {
        private var bloecke: [Int: [String: Any]] = [:]
        private var eingaben: [Int: String] = [:]
        private var grund: String?
        private(set) var fertig = false

        mutating func zeile(_ d: Data) throws -> String? {
            guard let p = ssePayload(d) else { return nil }
            guard let o = (try? JSONSerialization.jsonObject(with: p)) as? [String: Any] else { throw KIFehler.unverstaendlich }
            let i = o["index"] as? Int ?? 0
            switch o["type"] as? String {
            case "content_block_start":
                bloecke[i] = o["content_block"] as? [String: Any]
                let t = bloecke[i]?["text"] as? String
                return t?.isEmpty == false ? t : nil
            case "content_block_delta":
                guard let x = o["delta"] as? [String: Any] else { return nil }
                func anhaengen(_ feld: String) -> String? {
                    guard let s = x[feld] as? String else { return nil }
                    bloecke[i, default: [:]][feld] = (bloecke[i]?[feld] as? String ?? "") + s
                    return s
                }
                switch x["type"] as? String {
                case "text_delta": return anhaengen("text")
                case "thinking_delta": _ = anhaengen("thinking")
                case "signature_delta": _ = anhaengen("signature")
                case "input_json_delta": eingaben[i, default: ""] += x["partial_json"] as? String ?? ""
                default: break
                }
            case "message_delta":
                if let g = (o["delta"] as? [String: Any])?["stop_reason"] as? String { grund = g }
            case "message_stop": fertig = true
            case "error": throw KIFehler.dienst(0, HTTPDienst.meldung(o))
            default: break
            }
            return nil
        }

        func antwort() throws -> KIAntwort {
            guard let grund else { throw KIFehler.unverstaendlich }
            var teile: [KITeil] = []
            for (i, b) in bloecke.sorted(by: { $0.key < $1.key }) {
                switch b["type"] as? String {
                case "text": if let t = b["text"] as? String, !t.isEmpty { teile.append(.text(t)) }
                case "thinking", "redacted_thinking":
                    if let j = try? JSONSerialization.data(withJSONObject: b, options: .sortedKeys) { teile.append(.denken(String(decoding: j, as: UTF8.self))) }
                case "tool_use" where grund == "tool_use":
                    teile.append(.aufruf(id: b["id"] as? String ?? "", name: b["name"] as? String ?? "", eingabe: eingaben[i] ?? "{}"))
                default: break
                }
            }
            switch grund {
            case "tool_use": return KIAntwort(teile: teile, ende: .werkzeuge)
            case "max_tokens", "model_context_window_exceeded": return KIAntwort(teile: teile, ende: .abgeschnitten)
            case "refusal": return KIAntwort(teile: teile, ende: .abgelehnt)
            case "end_turn", "stop_sequence": return KIAntwort(teile: teile, ende: .fertig)
            default: throw KIFehler.unverstaendlich
            }
        }
    }
}
