// SymbolreiheTests.swift – Platz für die App-Symbole unter der Zeitleiste. Gleiche Fälle wie in ZeitstrahlTests.cs.

import ChronosKern
import Testing

@Suite struct SymbolreiheTests {
    func plaetze(_ s: [(von: Double, bis: Double)], breite: Double = 200) -> [[Double]] {
        Symbolreihe.plaetze(s, breite: breite, symbol: 16).map { [Double($0.index), $0.mitte] }
    }

    @Test func mittigUnterDemAbschnitt() { #expect(plaetze([(0, 100), (100, 200)]) == [[0, 50], [1, 150]]) }
    @Test func breiterGewinnt() { #expect(plaetze([(40, 50), (50, 70), (70, 78)]) == [[1, 60]]) }
    @Test func zuSchmal() { #expect(plaetze([(40, 45)]).isEmpty) }
    @Test func amRandGanzSichtbar() { #expect(plaetze([(0, 8), (192, 200)]) == [[0, 8], [1, 192]]) }
    @Test func keinPlatz() { #expect(plaetze([(0, 10)], breite: 10).isEmpty && plaetze([]).isEmpty) }
}
