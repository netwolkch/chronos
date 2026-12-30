// SchwaerzerLesefehler.swift – Lesefehler in IBANs
// Kontext: Die Beispiele zum Schwärzen stehen in gemeinsam/schwaerzen.json (GemeinsamTests). Neue Lücken dort ergänzen.
import Testing
@testable import ChronosKern

@Suite struct SchwaerzerLesefehler {
    /// IBAN mit typischen Lesefehlern: Buchstabe statt Ziffer, Ziffer falsch, zu viel oder zu wenig, Leerzeichen zu viel.
    @Test func ibanFalschGelesen() {
        let iban = "CH93 0076 2011 6238 5295 7"
        #expect(!Schwaerzer.schwaerzen("CH93 OO76 2Ol1 623B S295 7").contains("623B"))
        for i in iban.indices where iban[i].isNumber {
            let vor = iban[..<i], nach = iban[iban.index(after: i)...]
            for t in ["\(vor)\(nach)", "\(vor)4\(nach)", "\(vor)\(iban[i])7\(nach)", "\(vor)\(iban[i]) \(nach)"] {
                let e = Schwaerzer.schwaerzen("Konto \(t) Betrag")
                #expect(e.filter(\.isNumber).count <= 2, "\(t) → \(e)")
            }
        }
    }
}
