// KontextTests.swift – Zuordnung von App und Fenster pro Bildschirm (ohne Bedienungshilfen)
import CoreGraphics
import Testing
@testable import ChronosKern

@Suite struct KontextTests {
    let links = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let rechts = CGRect(x: 1920, y: 0, width: 2560, height: 1440)
    // Fensterliste: vorderstes zuerst. PIDs gibt es nicht wirklich, appInfo liefert dann nil und der Besitzername gilt.
    let fenster = [
        KontextLeser.Fenster(pid: 999_001, besitzer: "Terminal", titel: "ssh SRV-FAB-01", rahmen: CGRect(x: 100, y: 100, width: 800, height: 600)),
        KontextLeser.Fenster(pid: 999_002, besitzer: "Google Chrome", titel: "Intune", rahmen: CGRect(x: 2000, y: 50, width: 1800, height: 1200)),
        KontextLeser.Fenster(pid: 999_002, besitzer: "Google Chrome", titel: "Altes Fenster", rahmen: CGRect(x: 200, y: 200, width: 1000, height: 700)),
    ]

    @Test func oberstesFensterProBildschirm() {
        let l = KontextLeser()
        #expect(l.kontext(fuer: links, fenster: fenster).appName == "Terminal")
        let k = l.kontext(fuer: rechts, fenster: fenster)
        #expect(k.appName == "Google Chrome" && k.fensterTitel == "Intune")
        #expect(k.url == nil)
    }

    /// Nach dem Wechsel zählt sofort die neue Reihenfolge, auch wenn das vorherige Fenster offen bleibt.
    @Test func wechselWirktSofort() {
        let l = KontextLeser()
        #expect(l.kontext(fuer: links, fenster: [fenster[2], fenster[0]]).appName == "Google Chrome")
        #expect(l.kontext(fuer: links, fenster: [fenster[0], fenster[2]]).appName == "Terminal")
        // Dieselbe PID gehört inzwischen einer anderen App
        let neu = KontextLeser.Fenster(pid: 999_001, besitzer: "Notizen", titel: "x", rahmen: fenster[0].rahmen)
        #expect(l.kontext(fuer: links, fenster: [neu]).appName == "Notizen")
    }

    @Test func leererBildschirm() {
        let k = KontextLeser().kontext(fuer: CGRect(x: -1920, y: 0, width: 1920, height: 1080), fenster: fenster)
        #expect(k.appName == "Schreibtisch")
    }
}
