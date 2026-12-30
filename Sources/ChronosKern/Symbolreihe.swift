// Symbolreihe.swift – wo unter der Farbleiste der Zeitleiste ein App-Symbol Platz hat
// Kontext: reine Logik ohne Oberfläche. Gleiche Regeln wie Zeitstrahl.Symbolreihe unter Windows.

public enum Symbolreihe {
    /// Schmalere Abschnitte bekommen kein Symbol, die Zuordnung wäre nicht mehr erkennbar.
    public static let mindestbreite = 6.0

    /// Setzt die Symbole mittig unter ihren Abschnitt, die breitesten zuerst. Was ein gesetztes Symbol berühren würde, fällt weg.
    /// - Parameter spannen: sichtbarer Teil der Abschnitte in Punkten, von links nach rechts.
    /// - Returns: Index des Abschnitts und Mitte des Symbols, von links nach rechts.
    public static func plaetze(_ spannen: [(von: Double, bis: Double)], breite: Double, symbol: Double, abstand: Double = 3) -> [(index: Int, mitte: Double)] {
        guard breite >= symbol else { return [] }
        let kandidaten = spannen.indices.filter { spannen[$0].bis - spannen[$0].von >= mindestbreite }.sorted {
            let (a, b) = (spannen[$0].bis - spannen[$0].von, spannen[$1].bis - spannen[$1].von)
            return a == b ? $0 < $1 : a > b
        }
        var gesetzt: [(index: Int, mitte: Double)] = []
        for i in kandidaten {
            let mitte = min(max((spannen[i].von + spannen[i].bis) / 2, symbol / 2), breite - symbol / 2)
            if gesetzt.allSatisfy({ abs($0.mitte - mitte) >= symbol + abstand }) { gesetzt.append((i, mitte)) }
        }
        return gesetzt.sorted { $0.mitte < $1.mitte }
    }
}
