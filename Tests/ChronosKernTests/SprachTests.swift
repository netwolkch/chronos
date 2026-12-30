// SprachTests.swift – Sprachwahl aus der macOS-Liste
import ChronosKern
import Foundation
import Testing

@Suite struct SprachTests {
    @Test func bestimmen() {
        #expect(Sprache.bestimmen(aus: ["de-CH", "fr-CH"]) == .deutsch)
        #expect(Sprache.bestimmen(aus: ["en-GB", "de-CH"]) == .englisch)
        #expect(Sprache.bestimmen(aus: ["fr-CH", "de-CH", "en"]) == .deutsch) // erste unterstützte
        #expect(Sprache.bestimmen(aus: ["fr-CH", "it-CH"]) == .englisch)
        #expect(Sprache.bestimmen(aus: []) == .englisch)
        #expect(Sprache(kennung: "de_AT") == .deutsch)
        #expect(Sprache(kennung: "den") == nil)
    }

    /// Die CLI und die Aufnahme stellen nichts um und bleiben deutsch.
    @Test func standardIstDeutsch() {
        #expect(Sprache.aktuell == .deutsch)
        #expect(L("Suche", "Search") == "Suche")
    }
}
