// UpdateDienst.swift – neueste Version im öffentlichen GitHub-Repo finden, laden und prüfen
// Kontext: Benutzerkontext, nur UI. Ohne Anmeldung: GitHub sieht nur die IP-Adresse und den Namen „Chronos“.
// Massgebend für die Echtheit ist die Signatur (UpdatePruefung), nicht die Prüfsumme: Die liegt am selben Ort wie das ZIP.

import Foundation

/// Version der Form 1.2.3
public struct Version: Comparable, Sendable, CustomStringConvertible {
    public let teile: [Int]
    public init?(_ s: String) {
        let t = (s.hasPrefix("v") ? String(s.dropFirst()) : s).split(separator: ".", omittingEmptySubsequences: false)
        let z = t.compactMap { $0.allSatisfy { $0.isASCII && $0.isNumber } ? Int($0) : nil }
        guard t.count == 3, z.count == 3 else { return nil }
        teile = z
    }
    public static func < (a: Version, b: Version) -> Bool { a.teile.lexicographicallyPrecedes(b.teile) }
    public var description: String { teile.map(String.init).joined(separator: ".") }
}

public struct UpdateRelease: Equatable, Sendable {
    public let version: Version
    public let seite: URL?
    let datei: URL
    let sha256: String?
}

public enum UpdateFehler: LocalizedError, Equatable {
    case keinRelease, gesperrt, server(Int), unlesbar, pruefsumme, entpacken, signatur, falscheVersion

    public var errorDescription: String? {
        switch self {
        case .keinRelease: return L("Auf GitHub ist kein Release zu finden.", "No release was found on GitHub.")
        case .gesperrt: return L("GitHub nimmt gerade keine Anfragen von diesem Anschluss an. Versuche es in einer Stunde nochmals.", "GitHub is not accepting requests from this connection right now. Try again in an hour.")
        case let .server(n): return L("GitHub antwortet mit Fehler \(n).", "GitHub responds with error \(n).")
        case .unlesbar: return L("Der Release auf GitHub hat nicht die erwartete Form.", "The release on GitHub does not have the expected form.")
        case .pruefsumme: return L("Der Download ist beschädigt.", "The download is damaged.")
        case .entpacken: return L("Das Update liess sich nicht entpacken.", "The update could not be unpacked.")
        case .signatur: return L("Das Update ist nicht mit demselben Zertifikat signiert wie dieses Chronos. Es wurde nicht installiert.", "The update is not signed with the same certificate as this Chronos. It was not installed.")
        case .falscheVersion: return L("Das Update enthält eine andere Version als angegeben. Es wurde nicht installiert.", "The update contains a different version than stated. It was not installed.")
        }
    }
}

public final class UpdateDienst: Sendable {
    public static let repo = "netwolkch/chronos"
    static let neuester = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!

    private let sitzung: URLSession

    public init(konfiguration: URLSessionConfiguration = .ephemeral) {
        konfiguration.timeoutIntervalForRequest = 30
        sitzung = URLSession(configuration: konfiguration)
    }

    private func anfrage(_ u: URL, _ art: String) -> URLRequest {
        var r = URLRequest(url: u)
        r.setValue(art, forHTTPHeaderField: "Accept")
        r.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        r.setValue("Chronos", forHTTPHeaderField: "User-Agent")
        return r
    }

    private func pruefen(_ a: URLResponse) throws {
        guard let h = a as? HTTPURLResponse else { throw UpdateFehler.unlesbar }
        switch h.statusCode {
        case 200: return
        case 403, 429: throw UpdateFehler.gesperrt
        case 404: throw UpdateFehler.keinRelease
        default: throw UpdateFehler.server(h.statusCode)
        }
    }

    /// Der neueste veröffentlichte Release.
    public func neuesterRelease() async throws -> UpdateRelease {
        let (d, a) = try await sitzung.data(for: anfrage(Self.neuester, "application/vnd.github+json"), delegate: Weiterleitung())
        try pruefen(a)
        struct Antwort: Decodable {
            struct Datei: Decodable { let name: String; let url: URL; let digest: String? }
            let tag_name: String, html_url: URL?, assets: [Datei]
        }
        guard let r = try? JSONDecoder().decode(Antwort.self, from: d), let v = Version(r.tag_name),
              let z = r.assets.first(where: { $0.name == "Chronos-\(v).zip" }),
              z.url.scheme == "https", z.url.host == Self.neuester.host
        else { throw UpdateFehler.unlesbar }
        let summe = z.digest.flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)) : nil }
        return UpdateRelease(version: v, seite: r.html_url, datei: z.url, sha256: summe)
    }

    /// Lädt das ZIP nach `ordner` und prüft die Prüfsumme, falls GitHub eine nennt.
    public func laden(_ r: UpdateRelease, nach ordner: URL) async throws -> URL {
        let (temp, a) = try await sitzung.download(for: anfrage(r.datei, "application/octet-stream"), delegate: Weiterleitung())
        defer { try? FileManager.default.removeItem(at: temp) }
        try pruefen(a)
        if let soll = r.sha256 {
            guard UpdatePruefung.sha256(try Data(contentsOf: temp, options: .mappedIfSafe)) == soll.lowercased() else { throw UpdateFehler.pruefsumme }
        }
        let ziel = ordner.appendingPathComponent("Chronos.zip")
        try FileManager.default.moveItem(at: temp, to: ziel)
        return ziel
    }

    /// Folgt Weiterleitungen nur über https.
    final class Weiterleitung: NSObject, URLSessionTaskDelegate, Sendable {
        static func folgen(_ nach: URLRequest) -> URLRequest? { nach.url?.scheme == "https" ? nach : nil }
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection a: HTTPURLResponse, newRequest r: URLRequest) async -> URLRequest? {
            Self.folgen(r)
        }
    }
}
