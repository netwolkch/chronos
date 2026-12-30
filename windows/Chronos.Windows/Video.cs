// Video.cs – Segmente schreiben und einzelne Bilder daraus lesen
// Kontext: Benutzerkontext. Schreiben im Aufnahmeprozess, Lesen auch gleichzeitig aus der Oberfläche (nicht in deren Thread).
//
// Encoder: Media Foundation (Kodierer.cs), Datei: fragmentiertes MP4 (Mp4.cs).
// Lesen: Vom letzten Schlüsselbild bis zum gesuchten Bild wird ein kleiner Auszug gebaut und ganz dekodiert, das letzte
// Bild ist das gesuchte. So hängt nichts vom Suchen oder von den Zeiten des Decoders ab.

using Chronos.Kern;
using Microsoft.Win32.SafeHandles;
using Windows.Win32;
using Windows.Win32.Media.MediaFoundation;
using Windows.Win32.System.Com;

namespace Chronos.Windows;

public sealed class Video : IVideo
{
    private readonly EncoderWahl? wahl;

    private Video(EncoderWahl? wahl) => this.wahl = wahl;

    /// <summary>"HEVC" oder "H.264". Leer nach NurLesen().</summary>
    public string Format => wahl?.Format ?? "";
    /// <summary>Name des Encoders, für Status und Selbsttest.</summary>
    public string Encoder => wahl?.ToString() ?? "";
    /// <summary>Warum bessere Encoder nicht genommen wurden, eine Zeile pro Versuch.</summary>
    public IReadOnlyList<string> Hinweise { get; private init; } = [];

    /// <summary>Für die Oberfläche: liest beide Formate, schreibt nicht.</summary>
    public static Video NurLesen() => new(null);

    /// <summary>Nimmt den ersten Encoder, dessen Probevideo sich richtig lesen lässt: HEVC vor H.264, Hardware vor Software.</summary>
    public static Video Bestimmen(string tempOrdner) => Bestimmen(tempOrdner, "HEVC", "H.264");

    internal static Video Bestimmen(string tempOrdner, params string[] formate)
    {
        var hinweise = new List<string>();
        foreach (var format in formate)
        {
            List<EncoderWahl> encoder;
            try { encoder = Kodierer.Verfuegbare(format); }
            catch (Exception f)
            {
                hinweise.Add($"{format}: {f.Message}"); // Windows ohne Media Foundation (N-Ausgabe, Server)
                continue;
            }
            if (encoder.Count == 0) hinweise.Add($"{format}: kein Encoder vorhanden");
            foreach (var e in encoder)
            {
                try
                {
                    var video = new Video(e) { Hinweise = hinweise };
                    video.Proben(tempOrdner);
                    return video;
                }
                catch (Exception f) { hinweise.Add($"{e}: {f.Message}"); }
            }
        }
        throw new InvalidOperationException("Kein Videoencoder funktioniert. " + string.Join(" | ", hinweise));
    }

    public IVideoSchreiber Oeffnen(string pfad, int breite, int hoehe, double start, double qualitaet, int keyframeIntervall) =>
        new VideoSchreiber(wahl ?? throw new InvalidOperationException("Nur zum Lesen geöffnet"), pfad, breite, hoehe, start, qualitaet, keyframeIntervall);

    // MARK: Probe

    private void Proben(string ordner)
    {
        Directory.CreateDirectory(ordner);
        var pfad = Path.Combine(ordner, $"probe-{Guid.NewGuid():N}.mp4");
        try
        {
            // Full HD wie im Betrieb: Die Höhe 1080 ist kein Vielfaches von 16, das zeigt Fehler beim Zuschneiden
            var bilder = Enumerable.Range(0, 3).Select(i => Testbild(1920, 1080, i)).ToArray();
            var zeiten = new double[3];
            using (var s = Oeffnen(pfad, 1920, 1080, 0, 0.6, 60))
            {
                for (var i = 0; i < bilder.Length; i++)
                    zeiten[i] = s.Anhaengen(bilder[i], i * 2.35) ?? throw new InvalidOperationException("Encoder nimmt keine Bilder an");
                s.Abschliessen();
            }
            for (var i = 0; i < bilder.Length; i++)
            {
                var gelesen = Lesen(pfad, zeiten[i]);
                if (Abweichung(gelesen, bilder[i]) > 10) throw new InvalidDataException("Probevideo stimmt nicht mit dem Original überein");
                if (Abweichung(gelesen, bilder[(i + 1) % bilder.Length]) < 20) throw new InvalidDataException("Probevideo liefert das falsche Bild");
            }
        }
        finally { File.Delete(pfad); }
    }

    /// <summary>Farbige Flächen, je Nummer anders angeordnet.</summary>
    internal static Bild Testbild(int breite, int hoehe, int nummer)
    {
        var d = new byte[breite * hoehe * 4];
        for (var y = 0; y < hoehe; y++)
            for (var x = 0; x < breite; x++)
            {
                var feld = x * 8 / breite + y * 5 / hoehe * 3 + nummer * 3;
                var i = (y * breite + x) * 4;
                d[i] = (byte)(feld * 53 % 256);
                d[i + 1] = (byte)(feld * 97 % 256);
                d[i + 2] = (byte)(feld * 151 % 256);
                d[i + 3] = 255;
            }
        return new(breite, hoehe, d);
    }

    /// <summary>Mittlere Abweichung pro Farbwert, 0…255, an jedem siebten Pixel.</summary>
    internal static double Abweichung(Bild a, Bild b)
    {
        if (a.Breite != b.Breite || a.Hoehe != b.Hoehe) return 255;
        long summe = 0, anzahl = 0;
        for (var i = 0; i < a.Bgra.Length; i += 28)
            for (var k = 0; k < 3; k++, anzahl++) summe += Math.Abs(a.Bgra[i + k] - b.Bgra[i + k]);
        return (double)summe / anzahl;
    }

    // MARK: Lesen

    public Bild Lesen(string pfad, double pts)
    {
        Mp4Inhalt inhalt;
        var bilder = new List<byte[]>();
        // Der Aufnahmeprozess darf weiterschreiben, die Aufbewahrung löschen
        using (var datei = new FileStream(pfad, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        {
            inhalt = Mp4.Inhalt(datei);
            var ziel = -1;
            for (var i = 0; i < inhalt.Bilder.Count; i++)
                if (ziel < 0 || Math.Abs(inhalt.Bilder[i].Pts - pts) < Math.Abs(inhalt.Bilder[ziel].Pts - pts)) ziel = i;
            if (ziel < 0 || Math.Abs(inhalt.Bilder[ziel].Pts - pts) >= 0.01) throw new InvalidDataException($"Bild bei {pts:0.000} s ist (noch) nicht lesbar");
            var start = ziel;
            while (start > 0 && !inhalt.Bilder[start].Schluessel) start--;
            foreach (var b in inhalt.Bilder.Skip(start).Take(ziel - start + 1))
            {
                var daten = new byte[b.Laenge];
                datei.Position = b.Position;
                datei.ReadExactly(daten);
                bilder.Add(daten);
            }
        }
        return Dekodieren(Mp4.Auszug(inhalt, bilder), bilder.Count, inhalt.Breite, inhalt.Hoehe);
    }

    /// <summary>Dekodiert die ganze MP4-Datei und liefert das letzte Bild. Wirft, wenn es nicht genau so viele sind wie erwartet.</summary>
    internal static unsafe Bild Dekodieren(ReadOnlySpan<byte> mp4, int anzahl, int breite, int hoehe)
    {
        const uint erstesVideo = unchecked((uint)MF_SOURCE_READER_CONSTANTS.MF_SOURCE_READER_FIRST_VIDEO_STREAM);
        MediaFoundation.Starten();
        IStream* strom = null;
        IMFByteStream* bytes = null;
        IMFSourceReader* leser = null;
        IMFMediaType* typ = null;
        IMFSample* letzte = null;
        try
        {
            strom = PInvoke.SHCreateMemStream(mp4);
            if (strom == null) throw new OutOfMemoryException();
            PInvoke.MFCreateMFByteStreamOnStream(strom, &bytes).ThrowOnFailure();
            // Ohne Dateinamen erkennt Windows den Container sonst nur am Inhalt
            if (bytes->QueryInterface(out IMFAttributes* angaben).Succeeded)
            {
                try { angaben->SetString(PInvoke.MF_BYTESTREAM_CONTENT_TYPE, "video/mp4"); }
                finally { Com.Frei(ref angaben); }
            }
            PInvoke.MFCreateSourceReaderFromByteStream(bytes, null, &leser).ThrowOnFailure();
            typ = MediaFoundation.Videotyp(PInvoke.MFVideoFormat_NV12);
            leser->SetCurrentMediaType(erstesVideo, null, typ);
            Com.Frei(ref typ);

            var gelesen = 0;
            while (true)
            {
                IMFSample* probe = null;
                uint flags;
                leser->ReadSample(erstesVideo, 0, null, &flags, null, &probe);
                if (probe != null)
                {
                    Com.Frei(ref letzte);
                    letzte = probe;
                    gelesen++;
                }
                if ((flags & (uint)MF_SOURCE_READER_FLAG.MF_SOURCE_READERF_ERROR) != 0) throw new InvalidDataException("Decoder meldet einen Fehler");
                if ((flags & (uint)MF_SOURCE_READER_FLAG.MF_SOURCE_READERF_ENDOFSTREAM) != 0) break;
            }
            if (letzte == null || gelesen != anzahl) throw new InvalidDataException($"Decoder liefert {gelesen} statt {anzahl} Bilder");
            // Der Typ kann sich beim Dekodieren ändern (1080 → 1088 Zeilen), darum erst jetzt lesen
            leser->GetCurrentMediaType(erstesVideo, &typ);
            return Umwandeln(letzte, typ, breite, hoehe);
        }
        finally
        {
            Com.Frei(ref letzte);
            Com.Frei(ref typ);
            Com.Frei(ref leser);
            Com.Frei(ref bytes);
            Com.Frei(ref strom);
        }
    }

    private static unsafe Bild Umwandeln(IMFSample* probe, IMFMediaType* typ, int breite, int hoehe)
    {
        ulong groesse;
        typ->GetUINT64(PInvoke.MF_MT_FRAME_SIZE, out groesse);
        int volleBreite = (int)(groesse >> 32), volleHoehe = (int)(uint)groesse;
        // Sichtbarer Ausschnitt: Codecs arbeiten in Blöcken und füllen am Rand auf
        int links = 0, oben = 0;
        MFVideoArea bereich;
        if (((IMFAttributes*)typ)->GetBlob(PInvoke.MF_MT_MINIMUM_DISPLAY_APERTURE, new Span<byte>(&bereich, sizeof(MFVideoArea))).Succeeded)
            (links, oben) = (bereich.OffsetX.value & ~1, bereich.OffsetY.value & ~1);
        if (links < 0 || oben < 0 || links + breite > volleBreite || oben + hoehe > volleHoehe)
            throw new InvalidDataException($"Decoder liefert {volleBreite}×{volleHoehe} statt {breite}×{hoehe}");

        Bild Lesen(byte* daten, int zeile, long verfuegbar)
        {
            // Zuerst alle Helligkeitszeilen in voller Höhe, dann die Farbe
            // Einzelne Decoder nennen nur die sichtbare Höhe, füllen aber auf 16 Zeilen auf
            var gefuellt = (volleHoehe + 15) & ~15;
            if (verfuegbar == (long)zeile * gefuellt * 3 / 2) volleHoehe = gefuellt;
            if (zeile < volleBreite || (long)zeile * volleHoehe * 3 / 2 > verfuegbar) throw new InvalidDataException("Bilddaten zu kurz");
            var farbe = daten + (long)zeile * volleHoehe;
            return Farbe.VonNv12(daten + (long)oben * zeile + links, farbe + (long)(oben / 2) * zeile + links, zeile, breite, hoehe);
        }

        uint anzahl;
        probe->GetBufferCount(&anzahl);
        IMFMediaBuffer* puffer = null;
        IMF2DBuffer2* flaeche = null;
        try
        {
            if (anzahl == 1) probe->GetBufferByIndex(0, &puffer);
            else probe->ConvertToContiguousBuffer(&puffer);
            if (puffer->QueryInterface(out flaeche).Succeeded)
            {
                byte* daten, anfang;
                int zeile;
                uint laenge;
                flaeche->Lock2DSize(MF2DBuffer_LockFlags.MF2DBuffer_LockFlags_Read, &daten, &zeile, &anfang, &laenge);
                try { return Lesen(daten, zeile, laenge - (daten - anfang)); }
                finally { flaeche->Unlock2D(); }
            }
            else
            {
                byte* daten;
                uint laenge;
                var zeile = ((IMFAttributes*)typ)->GetUINT32(PInvoke.MF_MT_DEFAULT_STRIDE, out var schritt).Succeeded ? (int)schritt : volleBreite;
                puffer->Lock(&daten, null, &laenge);
                try { return Lesen(daten, zeile, laenge); }
                finally { puffer->Unlock(); }
            }
        }
        finally
        {
            Com.Frei(ref flaeche);
            Com.Frei(ref puffer);
        }
    }
}

internal sealed class VideoSchreiber : IVideoSchreiber
{
    private readonly Kodierer kodierer;
    private readonly SafeFileHandle datei;
    private readonly string pfad;
    private readonly bool hevc;
    private readonly int breite, hoehe;
    private readonly Dictionary<long, double> offen = []; // Nummer → pts, vom Encoder noch nicht geliefert
    private long naechste, laenge, dauerStelle;
    private uint geschrieben;
    private double geschriebenePts;
    private List<byte[]> parameter = [];
    private bool zu;

    public double Start { get; }
    public double LetztePts { get; private set; } = -1;
    public int Frames { get; private set; }

    public VideoSchreiber(EncoderWahl wahl, string pfad, int breite, int hoehe, double start, double qualitaet, int keyframeIntervall)
    {
        (this.pfad, this.breite, this.hoehe, Start) = (pfad, breite, hoehe, start);
        hevc = wahl.Format == "HEVC";
        kodierer = new(wahl, breite, hoehe, qualitaet, keyframeIntervall);
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(pfad))!);
            // CreateNew: nie eine bestehende Aufnahme überschreiben
            datei = File.OpenHandle(pfad, FileMode.CreateNew, FileAccess.Write, FileShare.Read);
        }
        catch
        {
            kodierer.Dispose();
            throw;
        }
    }

    public double? Anhaengen(Bild bild, double zeit)
    {
        ObjectDisposedException.ThrowIf(zu, this);
        if (bild.Breite != breite || bild.Hoehe != hoehe) throw new ArgumentException("Bild passt nicht zum Video");
        // Streng steigend, die Uhr kann springen. Auf Mikrosekunden gerundet wie in der Datei.
        var pts = Math.Round(Math.Max(Math.Max(0, zeit - Start), LetztePts + 0.001), 6);
        offen[naechste] = pts;
        if (!kodierer.Eingeben(bild, naechste))
        {
            offen.Remove(naechste);
            Schreiben();
            return null;
        }
        naechste++;
        Frames++;
        LetztePts = pts;
        Schreiben();
        return pts;
    }

    private void Schreiben()
    {
        foreach (var (nummer, strom) in kodierer.Fertige())
        {
            // Zugeordnet wird über die Nummer: Lässt ein Encoder ein Bild aus, darf kein anderes an seine Stelle rücken
            if (!offen.Remove(nummer, out var pts)) throw new InvalidDataException("Encoder liefert ein unbekanntes Bild");
            var (daten, schluessel) = Mp4.Umpacken(hevc, strom);
            if (daten.Length == 0) throw new InvalidDataException("Encoder liefert ein leeres Bild");
            var neue = Mp4.Parameter(hevc, strom);
            if (geschrieben == 0)
            {
                if (!schluessel) throw new InvalidDataException("Video beginnt nicht mit einem Schlüsselbild");
                parameter = neue.Count > 0 ? neue : Mp4.Parameter(hevc, kodierer.Parameterkopf());
                Anhaengen(Mp4.Dateikopf(Mp4.Beschreibung(hevc, breite, hoehe, parameter), breite, hoehe));
            }
            else if (neue.Any(n => !parameter.Any(p => p.AsSpan().SequenceEqual(n)))) throw new InvalidDataException("Encoder hat das Format gewechselt");
            else RandomAccess.Write(datei, Mp4.Dauer(pts - geschriebenePts), dauerStelle);

            var (fragment, dauer) = Mp4.Fragment(++geschrieben, pts, schluessel, daten);
            dauerStelle = laenge + dauer;
            geschriebenePts = pts;
            Anhaengen(fragment);
        }
    }

    private void Anhaengen(byte[] daten)
    {
        RandomAccess.Write(datei, daten, laenge);
        laenge += daten.Length;
    }

    /// <summary>Schreibt die letzten Bilder und schliesst die Datei. Ohne Bilder wird sie gelöscht.
    /// Wirft, wenn Bilder fehlen. Die Datei ist auch dann geschlossen und das Geschriebene lesbar.</summary>
    public void Abschliessen()
    {
        if (zu) return;
        zu = true;
        try
        {
            if (Frames > 0)
            {
                kodierer.Leeren();
                Schreiben();
            }
        }
        finally
        {
            kodierer.Dispose();
            datei.Dispose();
            if (geschrieben == 0) File.Delete(pfad);
        }
        if (geschrieben < Frames) throw new InvalidDataException($"{Frames - geschrieben} von {Frames} Bildern fehlen im Video");
    }

    public void Dispose()
    {
        // Was schon geschrieben ist, bleibt lesbar. Wer den Fehler wissen will, ruft Abschliessen selbst auf.
        try { Abschliessen(); }
        catch (Exception) { }
    }
}
