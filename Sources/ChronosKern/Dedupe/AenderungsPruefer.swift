// AenderungsPruefer.swift – entscheidet pro Bildschirm, ob ein Frame gespeichert wird
// Kontext: Benutzerkontext, im Aufnahme-Pfad.
//
// Gespeichert wird, wenn
//  - es der erste Frame ist,
//  - der dHash zum zuletzt GESPEICHERTEN Frame mindestens `schwelle` abweicht
//    (Vergleich mit dem gespeicherten, nicht mit dem letzten gesehenen Frame, sonst summieren
//    sich kleine Änderungen nie auf),
//  - App, Fenster oder URL gewechselt haben (wichtig für die Zeiten pro App in Zeitleiste und Tagesübersicht),
//  - seit dem letzten gespeicherten Frame `heartbeat` Sekunden vergangen sind.

import Foundation

public struct AenderungsPruefer: Sendable {
    public enum Grund: String, Sendable { case erster, aenderung, kontext, heartbeat }
    public enum Entscheid: Equatable, Sendable { case speichern(Grund), verwerfen }

    public var schwelle: Double
    public var heartbeat: Double
    public private(set) var letzterHash: DHash?
    public private(set) var letzteSpeicherung: Double?
    public private(set) var letzterKontext: String?

    public init(schwelle: Double, heartbeat: Double) {
        self.schwelle = schwelle
        self.heartbeat = heartbeat
    }

    public mutating func pruefe(hash: DHash, kontext: String, zeit: Double) -> Entscheid {
        let e: Entscheid
        if let h = letzterHash, let t = letzteSpeicherung {
            if hash.abstand(h) >= schwelle { e = .speichern(.aenderung) }
            else if kontext != letzterKontext { e = .speichern(.kontext) }
            else if zeit - t >= heartbeat { e = .speichern(.heartbeat) }
            else { e = .verwerfen }
        } else {
            e = .speichern(.erster)
        }
        if case .speichern = e {
            letzterHash = hash
            letzteSpeicherung = zeit
            letzterKontext = kontext
        }
        return e
    }

    /// Nach Pause oder Sperre: nächster Frame gilt wieder als erster.
    public mutating func zuruecksetzen() {
        letzterHash = nil
        letzteSpeicherung = nil
        letzterKontext = nil
    }
}
