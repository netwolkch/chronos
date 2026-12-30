// SegmentTests.swift – Segmentierung (Planer) und HEVC-Schreiber
import AVFoundation
import Testing
@testable import ChronosKern

@Suite struct SegmentPlanerTests {
    let p = SegmentPlaner(dauerMinuten: 5, kalender: zuerich())

    @Test func bloeckeAufUhrzeitAusgerichtet() {
        #expect(p.blockBeginn(zeitpunkt(2026, 12, 9, 11, 12, 30)) == zeitpunkt(2026, 12, 9, 11, 10))
        #expect(p.blockBeginn(zeitpunkt(2026, 12, 9, 11, 15)) == zeitpunkt(2026, 12, 9, 11, 15))
    }

    @Test func neuesSegment() {
        let s = zeitpunkt(2026, 12, 9, 11, 10, 5)
        #expect(p.brauchtNeues(segmentStart: nil, segmentGroesse: nil, zeit: s, groesse: (100, 100)))
        #expect(!p.brauchtNeues(segmentStart: s, segmentGroesse: (3600, 2260), zeit: s + 200, groesse: (3600, 2260)))
        #expect(p.brauchtNeues(segmentStart: s, segmentGroesse: (3600, 2260), zeit: s + 295, groesse: (3600, 2260)))
        #expect(p.brauchtNeues(segmentStart: s, segmentGroesse: (3600, 2260), zeit: s + 10, groesse: (2560, 1440)))
        // Über Mitternacht
        let spaet = zeitpunkt(2026, 12, 9, 23, 58)
        #expect(p.istAbgelaufen(segmentStart: spaet, jetzt: zeitpunkt(2026, 12, 10, 0, 0, 1)))
        #expect(!p.istAbgelaufen(segmentStart: spaet, jetzt: zeitpunkt(2026, 12, 9, 23, 59, 59)))
    }

    @Test func pfade() {
        let t = zeitpunkt(2026, 12, 9, 11, 10, 7)
        #expect(p.pfad(start: t, bildschirm: "d1") == "video/2026-12-09/1110-d1.mov")
        #expect(p.pfad(start: t, bildschirm: "d2", variante: 1) == "video/2026-12-09/1110-d2-b.mov")
    }

    /// Full HD für jeden Bildschirm: kurze Seite 1080, nie vergrössert.
    @Test(arguments: [
        (1920, 1080, 1920, 1080), (2560, 1440, 1920, 1080), (3840, 2160, 1920, 1080), (5120, 2880, 1920, 1080), // 16:9
        (2560, 1600, 1728, 1080), (3024, 1964, 1662, 1080), (3600, 2260, 1720, 1080),                           // MacBook, 16:10
        (2560, 1080, 2560, 1080), (3440, 1440, 2580, 1080), (3840, 1600, 2592, 1080), (5120, 2160, 2560, 1080), // 21:9, 24:10
        (3840, 1080, 3840, 1080), (5120, 1440, 3840, 1080), (7680, 2160, 3840, 1080),                           // 32:9
        (1440, 2560, 1080, 1920),                                                                              // hochkant
        (1440, 900, 1440, 900), (1367, 769, 1366, 768),                                                        // kleiner als Full HD
    ])
    func zielgroesseFullHD(_ w: Int, _ h: Int, _ zw: Int, _ zh: Int) {
        #expect(SegmentPlaner.zielGroesse(quelle: (w, h), zielBreite: 1920) == (zw, zh))
    }
}

@Suite struct SegmentSchreiberTests {
    @Test func schreibtHEVCUndFrameIstLesbar() async throws {
        let ordner = tempOrdner()
        defer { try? FileManager.default.removeItem(at: ordner) }
        let url = ordner.appendingPathComponent("video/2026-12-09/1110-d1.mov")
        let ziel = SegmentPlaner.zielGroesse(quelle: (3000, 2000), zielBreite: 1920)
        let s = try SegmentSchreiber(url: url, breite: ziel.0, hoehe: ziel.1, start: 1000, qualitaet: 0.6, keyframeIntervall: 60)
        var pts: [Double] = []
        for i in 0..<5 {
            let bild = testbild(breite: 3000, hoehe: 2000, rechteck: CGRect(x: i * 300, y: 300, width: 400, height: 400))
            if let p = try s.anhaengen(pixelBuffer(bild), zeit: 1000 + Double(i) * 2) { pts.append(p) }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        await s.abschliessen()
        #expect(pts == [0, 2, 4, 6, 8])
        let asset = AVURLAsset(url: url)
        let spur = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let groesse = try await spur.load(.naturalSize)
        #expect(Int(groesse.width) == 1620 && Int(groesse.height) == 1080)
        let formate = try await spur.load(.formatDescriptions)
        #expect(CMFormatDescriptionGetMediaSubType(formate[0]) == kCMVideoCodecType_HEVC)
        // Frame 3 genau adressierbar über pts
        let bild = try OCRWarteschlange.frameAusVideo(url, pts: 4)
        #expect(bild.width == 1620)
    }

    /// Solange die Aufnahme schreibt, sind die neuesten Frames nicht lesbar: Die Zeitleiste öffnet den letzten lesbaren.
    @Test func neuesterLesbarerFrameImOffenenSegment() async throws {
        let ordner = tempOrdner()
        defer { try? FileManager.default.removeItem(at: ordner) }
        let url = ordner.appendingPathComponent("video/a.mov")
        let s = try SegmentSchreiber(url: url, breite: 640, hoehe: 400, start: 1000, qualitaet: 0.6, keyframeIntervall: 60)
        let dekoder = FrameDekoder(ablage: Ablage(ordner: ordner))
        var frames: [FrameInfo] = []
        func schreiben(_ zeiten: [Double]) async throws {
            for t in zeiten {
                let pts = try #require(try s.anhaengen(pixelBuffer(testbild(breite: 640, hoehe: 400)), zeit: 1000 + t))
                frames.append(FrameInfo(id: Int64(t) + 1, zeit: 1000 + t, appName: nil, bundleID: nil, fensterTitel: nil,
                                        segmentPfad: "video/a.mov", pts: pts, displayID: nil))
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        #expect(await dekoder.letzterLesbarer([], jetzt: 1000) == nil)
        try await schreiben([0, 2, 4])
        #expect(await dekoder.letzterLesbarer(frames, jetzt: 1005) == 2)   // noch nichts lesbar: der letzte
        try await schreiben([6, 8, 10, 12, 14])
        #expect(await dekoder.letzterLesbarer(frames, jetzt: 1015) == 5)   // bis Sekunde 10 geschrieben
        await s.abschliessen()
        #expect(await dekoder.letzterLesbarer(frames, jetzt: 1016) == 7)
        #expect(frames[7].wirdNochGeschrieben(jetzt: 1016) && !frames[7].wirdNochGeschrieben(jetzt: 1400))
    }

    @Test func leeresSegmentWirdGeloescht() async throws {
        let ordner = tempOrdner()
        defer { try? FileManager.default.removeItem(at: ordner) }
        let url = ordner.appendingPathComponent("leer.mov")
        let s = try SegmentSchreiber(url: url, breite: 640, hoehe: 400, start: 0, qualitaet: 0.5, keyframeIntervall: 60)
        await s.abschliessen()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
