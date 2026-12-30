// KIKonfiguration.swift – Einstellungen der KI aus ki.json, Prüfung der Adresse
// Kontext: Benutzerkontext, nur UI. Eigene Datei statt einstellungen.json: Die Aufnahme kennt die KI nicht, und eine
// kaputte oder fehlende Datei heisst immer „aus“. Der API-Schlüssel steht nie hier, sondern im Schlüsselbund.

import Foundation

public enum Schnittstelle: String, Codable, CaseIterable, Sendable {
    case openai, anthropic
}

public enum KIVorlage: String, Codable, CaseIterable, Sendable {
    case langdock, anthropic, openai, eigene

    public var schnittstelle: Schnittstelle? {
        switch self {
        case .langdock, .openai: return .openai
        case .anthropic: return .anthropic
        case .eigene: return nil
        }
    }

    public var adresse: String? {
        switch self {
        case .langdock: return "https://api.langdock.com/openai/eu/v1/"
        case .anthropic: return "https://api.anthropic.com/v1/"
        case .openai: return "https://api.openai.com/v1/"
        case .eigene: return nil
        }
    }
}

/// Geprüfte Basisadresse eines KI-Dienstes, immer ohne Schrägstrich am Ende.
public struct KIAdresse: Equatable, Sendable {
    public let basis: String
    public let host: String
    /// Schema, Host und Port. Unter diesem Namen liegt der Schlüssel im Schlüsselbund: Ein Schlüssel geht so nie an
    /// einen anderen Server als den, für den er eingetragen wurde.
    public let ursprung: String

    public enum Fehler: Error, Equatable { case ungueltig, unverschluesselt }

    /// https überall, http nur für den eigenen Mac.
    public init(_ eingabe: String) throws {
        var s = eingabe.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        for ende in ["/chat/completions", "/messages", "/models"] where s.lowercased().hasSuffix(ende) { s.removeLast(ende.count) }
        while s.hasSuffix("/") { s.removeLast() }
        guard let c = URLComponents(string: s), let schema = c.scheme?.lowercased(), let h = c.host?.lowercased(), !h.isEmpty,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil, URL(string: s) != nil
        else { throw Fehler.ungueltig }
        switch schema {
        case "https": break
        case "http":
            guard ["localhost", "127.0.0.1", "::1", "[::1]"].contains(h) else { throw Fehler.unverschluesselt }
        default: throw Fehler.ungueltig
        }
        basis = s
        host = h
        ursprung = "\(schema)://\(h)" + (c.port.map { ":\($0)" } ?? "")
    }

    public func url(_ ende: String) -> URL { URL(string: basis + "/" + ende)! }
}

public struct KIKonfiguration: Codable, Equatable, Sendable {
    public var eingeschaltet = false
    public var vorlage = KIVorlage.langdock
    /// Nur für die Vorlage „Eigene“.
    public var eigeneSchnittstelle = Schnittstelle.openai
    public var eigeneAdresse = ""
    /// Modell pro Adresse, damit ein Wechsel der Vorlage nichts verliert.
    public var modelle: [String: String] = [:]
    /// Adresse, für die der Hinweis „Was geht hinaus?“ bestätigt wurde. Weicht sie ab, geht nichts hinaus.
    public var bestaetigteAdresse: String?
    /// Nicht für KI: Apps (Bundle-IDs) und Teile von Fenstertiteln.
    public var gesperrteApps: [String] = []
    public var gesperrteTitel: [String] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let s = KIKonfiguration()
        eingeschaltet = try c.decodeIfPresent(Bool.self, forKey: .eingeschaltet) ?? s.eingeschaltet
        vorlage = try c.decodeIfPresent(KIVorlage.self, forKey: .vorlage) ?? s.vorlage
        eigeneSchnittstelle = try c.decodeIfPresent(Schnittstelle.self, forKey: .eigeneSchnittstelle) ?? s.eigeneSchnittstelle
        eigeneAdresse = try c.decodeIfPresent(String.self, forKey: .eigeneAdresse) ?? s.eigeneAdresse
        modelle = try c.decodeIfPresent([String: String].self, forKey: .modelle) ?? s.modelle
        bestaetigteAdresse = try c.decodeIfPresent(String.self, forKey: .bestaetigteAdresse)
        gesperrteApps = try c.decodeIfPresent([String].self, forKey: .gesperrteApps) ?? s.gesperrteApps
        gesperrteTitel = try c.decodeIfPresent([String].self, forKey: .gesperrteTitel) ?? s.gesperrteTitel
    }

    public var schnittstelle: Schnittstelle { vorlage.schnittstelle ?? eigeneSchnittstelle }
    public var adressText: String { vorlage.adresse ?? eigeneAdresse }
    public var adresse: KIAdresse? { try? KIAdresse(adressText) }

    public var modell: String {
        get { adresse.flatMap { modelle[$0.basis] } ?? "" }
        set { if let a = adresse { modelle[a.basis] = newValue.trimmingCharacters(in: .whitespacesAndNewlines) } }
    }

    /// Darf Chronos eine Verbindung aufbauen? (eingeschaltet und Hinweis für genau diese Adresse bestätigt)
    public var darfVerbinden: Bool {
        guard eingeschaltet, let a = adresse else { return false }
        return a.basis == bestaetigteAdresse
    }

    /// Kann man Fragen stellen?
    public var bereit: Bool { darfVerbinden && !modell.isEmpty }

    /// Name für „Frage an …“.
    public var dienstName: String {
        switch vorlage {
        case .langdock: return "Langdock"
        case .anthropic: return "Anthropic"
        case .openai: return "OpenAI"
        case .eigene: return adresse?.host ?? "–"
        }
    }

    public static func laden(_ url: URL) -> KIKonfiguration {
        (try? JSONDecoder().decode(KIKonfiguration.self, from: Data(contentsOf: url))) ?? KIKonfiguration()
    }

    public func speichern(_ url: URL) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(self).write(to: url, options: .atomic)
    }
}
