// Selbsttest.cs – prüft die Windows-Schicht kurz auf einem echten Gerät oder einem GitHub-Runner
// Kontext: Benutzerkontext, Prozess mit PerMonitorV2. Schreibt nur in tempOrdner und eine Anmeldeinformation mit Testkonto.
// Gibt nie Fenstertitel oder Bildinhalte aus, damit das Ergebnis weitergegeben werden darf.

using System.Diagnostics;
using Chronos.Kern;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Gdi;

namespace Chronos.Windows;

public static class Selbsttest
{
    private sealed class Uebersprungen(string grund) : Exception(grund);

    /// <summary>Eine Zeile pro Punkt: ok, FEHLER oder übersprungen. Liefert die Anzahl Fehler.</summary>
    public static int Ausfuehren(TextWriter aus, string tempOrdner)
    {
        var fehler = 0;
        void Punkt(string name, Func<string> pruefung)
        {
            var uhr = Stopwatch.StartNew();
            string ergebnis;
            try { ergebnis = $"ok – {name}: {pruefung()}"; }
            catch (Uebersprungen e) { ergebnis = $"übersprungen – {name}: {e.Message}"; }
            catch (Exception e)
            {
                fehler++;
                ergebnis = $"FEHLER – {name}: {e.GetType().Name} 0x{e.HResult:X8} {e.Message}";
            }
            aus.WriteLine($"{ergebnis} ({uhr.ElapsedMilliseconds} ms)");
            aus.Flush();
        }

        var system = new WindowsSystem();
        IReadOnlyList<BildschirmInfo> schirme = [];
        var gesperrt = true;
        Directory.CreateDirectory(tempOrdner);

        Punkt("Zustand", () => $"gesperrt {gesperrt = system.Gesperrt()}, Bildschirmschoner {system.Bildschirmschoner()}, Akku {system.AufAkku()}");
        Punkt("Bildschirme", () =>
        {
            schirme = system.Bildschirme();
            if (schirme.Count == 0) throw new Uebersprungen("kein Bildschirm");
            Pruefen(schirme.Count(s => s.Haupt) == 1, "nicht genau ein Hauptbildschirm");
            Pruefen(schirme.Select(s => s.Id).Distinct().Count() == schirme.Count, "Kennungen nicht eindeutig");
            return string.Join(", ", schirme.Select(s => $"{s.Name} {s.Rahmen.Breite}×{s.Rahmen.Hoehe} bei {s.Rahmen.X},{s.Rahmen.Y}"
                                                         + (s.Id.StartsWith(@"\\?\", StringComparison.Ordinal) ? "" : " (ohne Gerätepfad)")));
        });
        Punkt("Fensterliste", () =>
        {
            system.Fensterliste();
            var uhr = Stopwatch.StartNew();
            var liste = system.Fensterliste();
            var ms = uhr.ElapsedMilliseconds;
            // Dauerhaft vorhandene Vorschaufenster würden die Aufnahme verhindern, darum mit Fensterklasse
            var vorschau = liste.Where(f => f.Vorschau).Select(f => $" [{Klasse(f.Handle)} {f.Rahmen.Breite}×{f.Rahmen.Hoehe}]");
            return $"{liste.Count} Fenster, {liste.Count(f => f.Normal)} normale, {liste.Count(f => f.Vorschau)} Vorschau{string.Concat(vorschau)}, "
                + $"{liste.Count(f => f.Programm is null)} ohne Programm, zweites Lesen {ms} ms";
        });
        using (var aufnahme = new BildschirmAufnahme())
            foreach (var s in schirme)
                Punkt($"Aufnahme {s.Name}", () =>
                {
                    if (gesperrt) throw new Uebersprungen("Sitzung gesperrt oder nicht aktiv");
                    var bild = aufnahme.Aufnehmen(s);
                    Pruefen(bild.Breite == s.Rahmen.Breite && bild.Hoehe == s.Rahmen.Hoehe, "falsche Grösse");
                    var uhr = Stopwatch.StartNew();
                    for (var i = 0; i < 5; i++) aufnahme.Aufnehmen(s);
                    return $"{bild.Breite}×{bild.Hoehe} über {aufnahme.LetzterWeg}, {(Einfarbig(bild) ? "EINFARBIG" : "nicht einfarbig")}, danach {uhr.ElapsedMilliseconds / 5} ms pro Bild";
                });
        Punkt("Sprachen der Texterkennung", () => Texterkennung.FehlendeSprachen(["de-DE", "en-US"]) is { Count: > 0 } fehlen
            ? "es fehlt " + string.Join(", ", fehlen) : "Deutsch und Englisch vorhanden");
        Punkt("Texterkennung", () => Text());
        var gefilmt = 0;
        foreach (var format in (string[])["HEVC", "H.264"])
            Punkt("Video " + format, () =>
            {
                var ergebnis = Film(format, tempOrdner);
                gefilmt++;
                return ergebnis;
            });
        Punkt("Video Auswahl", () =>
        {
            if (gefilmt == 0) throw new Uebersprungen("kein Format geht, siehe oben");
            var v = Video.Bestimmen(tempOrdner);
            return v.Encoder + (v.Hinweise.Count > 0 ? ", vorher: " + string.Join(" | ", v.Hinweise) : "");
        });
        Punkt("Anmeldeinformation", () =>
        {
            var g = new Geheimnisse();
            var konto = "selbsttest-" + Guid.NewGuid().ToString("N");
            try
            {
                Pruefen(g.Lesen(konto) is null, "Testkonto gibt es schon");
                g.Schreiben(konto, "geheim äöü");
                Pruefen(g.Lesen(konto) == "geheim äöü", "gelesen ist nicht geschrieben");
            }
            finally { g.Loeschen(konto); }
            Pruefen(g.Lesen(konto) is null, "nicht gelöscht");
            return "geschrieben, gelesen, gelöscht";
        });
        Punkt("Autostart", () => Autostart.IstEin ? "ein" : "aus");
        return fehler;
    }

    private static void Pruefen(bool ok, string sonst)
    {
        if (!ok) throw new InvalidOperationException(sonst);
    }

    private static unsafe string Klasse(nint fenster)
    {
        Span<char> puffer = stackalloc char[256];
        return puffer[..Math.Max(0, PInvoke.GetClassName(new HWND((void*)fenster), puffer))].ToString();
    }

    private static bool Einfarbig(Bild b)
    {
        for (var i = 4; i < b.Bgra.Length; i += 4)
            if (!b.Bgra.AsSpan(i, 3).SequenceEqual(b.Bgra.AsSpan(0, 3))) return false;
        return true;
    }

    private static string Text()
    {
        Texterkennung ocr;
        try { ocr = new(["de-DE", "en-US"]); }
        catch (InvalidOperationException e) { throw new Uebersprungen(e.Message); }
        var bild = Textbild(1600, 900);
        ocr.Erkennen(bild); // das erste Mal lädt das Sprachmodell
        var uhr = Stopwatch.StartNew();
        var ergebnis = ocr.Erkennen(bild);
        var ms = uhr.ElapsedMilliseconds;
        // Gezeichnet ab Pixel 100,200 und 1000,600: Daran zeigt sich, ob Ursprung und Skalierung der Boxen stimmen
        var links = ergebnis.Boxen.FirstOrDefault(b => b.T.Contains("Chronos", StringComparison.OrdinalIgnoreCase));
        var rechts = ergebnis.Boxen.FirstOrDefault(b => b.T.Contains("Rechnung", StringComparison.OrdinalIgnoreCase));
        Pruefen(links is not null && rechts is not null, $"Text nicht erkannt, {ergebnis.Boxen.Count} Zeilen");
        Pruefen(Math.Abs(links!.X * 1600 - 100) < 15 && Math.Abs((1 - links.Y - links.H) * 900 - 200) < 40, "Box links am falschen Ort");
        Pruefen(Math.Abs(rechts!.X * 1600 - 1000) < 15 && Math.Abs((1 - rechts.Y - rechts.H) * 900 - 600) < 40, "Box rechts am falschen Ort");
        return $"{ergebnis.Boxen.Count} Zeilen richtig, Sprache {ocr.Sprache}, {ms} ms";
    }

    private static unsafe Bild Textbild(int breite, int hoehe)
    {
        HDC dc = default;
        HBITMAP bitmap = default;
        HFONT schrift = default;
        HBRUSH weiss = default;
        HGDIOBJ alteBitmap = default, alteSchrift = default;
        try
        {
            dc = PInvoke.CreateCompatibleDC(default);
            void* pixel;
            bitmap = BildschirmAufnahme.Bitmap(dc, breite, hoehe, &pixel);
            alteBitmap = PInvoke.SelectObject(dc, new HGDIOBJ(bitmap.Value));
            weiss = PInvoke.CreateSolidBrush(new COLORREF(0xFFFFFF));
            var alles = new RECT { right = breite, bottom = hoehe };
            _ = PInvoke.FillRect(dc, &alles, weiss);
            schrift = PInvoke.CreateFont(-32, 0, 0, 0, 400, 0, 0, 0, FONT_CHARSET.DEFAULT_CHARSET, default, default, FONT_QUALITY.ANTIALIASED_QUALITY, 0, "Segoe UI");
            alteSchrift = PInvoke.SelectObject(dc, new HGDIOBJ(schrift.Value));
            _ = PInvoke.SetBkMode(dc, BACKGROUND_MODE.TRANSPARENT);
            foreach (var (x, y, text) in ((int, int, string)[])[(100, 200, "Chronos liest diesen Text"), (1000, 600, "Rechnung Nummer 4711")])
                PInvoke.TextOut(dc, x, y, text, text.Length);
            PInvoke.GdiFlush();
            return Pixel.Bild((byte*)pixel, breite * 4, breite, hoehe, global::Windows.Win32.Graphics.Dxgi.Common.DXGI_MODE_ROTATION.DXGI_MODE_ROTATION_IDENTITY);
        }
        finally
        {
            if (!alteSchrift.IsNull) PInvoke.SelectObject(dc, alteSchrift);
            if (!alteBitmap.IsNull) PInvoke.SelectObject(dc, alteBitmap);
            if (!schrift.IsNull) PInvoke.DeleteObject(new HGDIOBJ(schrift.Value));
            if (!weiss.IsNull) PInvoke.DeleteObject(new HGDIOBJ(weiss.Value));
            if (!bitmap.IsNull) PInvoke.DeleteObject(new HGDIOBJ(bitmap.Value));
            if (!dc.IsNull) PInvoke.DeleteDC(dc);
        }
    }

    /// <summary>Unregelmässige Zeiten, Schlüsselbild mittendrin, Lesen während des Schreibens und nach dem Abschluss.</summary>
    private static string Film(string format, string ordner)
    {
        List<EncoderWahl> encoder;
        try { encoder = Kodierer.Verfuegbare(format); }
        catch (DllNotFoundException) { throw new Uebersprungen("Media Foundation fehlt"); }
        if (encoder.Count == 0) throw new Uebersprungen("kein Encoder vorhanden");
        Video video;
        try { video = Video.Bestimmen(ordner, format); }
        // Encoder in Software ohne die HEVC-Erweiterung zum Lesen: üblich auf virtuellen Maschinen
        catch (InvalidOperationException e) when (format == "HEVC" && !encoder.Any(x => x.Hardware)) { throw new Uebersprungen(e.Message); }

        const int breite = 1350, hoehe = 1080;
        var pfad = Path.Combine(ordner, $"selbsttest-{Guid.NewGuid():N}.mp4");
        double[] zeiten = [1000.0, 1002.013, 1006.5, 1066.75, 1068.75, 1130.001];
        var bilder = zeiten.Select((_, i) => Video.Testbild(breite, hoehe, i)).ToArray();
        var pts = new double[zeiten.Length];
        var sofort = 0;
        long groesse, schreibMs, leseMs;
        try
        {
            using (var s = video.Oeffnen(pfad, breite, hoehe, 1000, 0.6, 4))
            {
                var uhr = Stopwatch.StartNew();
                for (var i = 0; i < zeiten.Length; i++)
                    pts[i] = s.Anhaengen(bilder[i], zeiten[i]) ?? throw new InvalidOperationException($"Encoder nimmt Bild {i} nicht an");
                schreibMs = uhr.ElapsedMilliseconds / zeiten.Length;
                for (var i = 0; i < zeiten.Length; i++)
                    try { if (Video.Abweichung(video.Lesen(pfad, pts[i]), bilder[i]) < 10) sofort++; }
                    catch (InvalidDataException) { }
                s.Abschliessen();
            }
            var lesen = Stopwatch.StartNew();
            for (var i = 0; i < zeiten.Length; i++)
            {
                Pruefen(Math.Abs(pts[i] - (zeiten[i] - 1000)) < 0.001, "Zeit verschoben");
                var a = Video.Abweichung(Video.NurLesen().Lesen(pfad, pts[i]), bilder[i]);
                Pruefen(a < 10, $"Bild {i} weicht um {a:0.0} ab");
            }
            leseMs = lesen.ElapsedMilliseconds / zeiten.Length;
            groesse = new FileInfo(pfad).Length;
            Pruefen(sofort >= zeiten.Length - 1, $"im offenen Segment nur {sofort} von {zeiten.Length} Bildern lesbar");
            string ganz;
            try
            {
                Video.Dekodieren(File.ReadAllBytes(pfad), zeiten.Length, breite, hoehe);
                ganz = "ja";
            }
            catch (Exception e) { ganz = "nein, " + e.Message; } // nur für fremde Abspielprogramme wichtig
            return $"{video.Encoder}, offen lesbar {sofort}/{zeiten.Length}, {groesse / 1024} KB, schreiben {schreibMs} ms, lesen {leseMs} ms, Datei als Ganzes in Windows lesbar: {ganz}";
        }
        finally { File.Delete(pfad); }
    }
}
