// Kodierer.cs – ein Encoder von Media Foundation, Bild für Bild angesteuert
// Kontext: Benutzerkontext, im Aufnahmeprozess. Ein Objekt gehört einem Thread.
//
// Hardware-Encoder arbeiten asynchron: Sie melden über Ereignisse, wann sie ein Bild annehmen und wann eines fertig ist.
// Der Encoder bekommt gleichmässige Zeiten (30 Bilder/s) statt der echten Lücken von 2 bis 60 s, damit die
// Bitratensteuerung sich normal verhält. Die echten Zeiten schreibt der Aufrufer in die Datei.

using System.Diagnostics;
using Chronos.Kern;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Media.MediaFoundation;
using Windows.Win32.System.Com;
using Windows.Win32.System.Variant;

namespace Chronos.Windows;

internal static unsafe class MediaFoundation
{
    private static readonly Lazy<bool> gestartet = new(() =>
    {
        // Auch Threads ohne eigenes COM gehören damit zum MTA
        PInvoke.CoIncrementMTAUsage(out _).ThrowOnFailure();
        PInvoke.MFStartup(PInvoke.MF_VERSION, 0).ThrowOnFailure();
        return true;
    });

    /// <summary>Einmal pro Prozess. Beendet wird Media Foundation mit dem Prozess.</summary>
    public static void Starten() => _ = gestartet.Value;

    public static IMFMediaType* Videotyp(in Guid format)
    {
        IMFMediaType* t = null;
        PInvoke.MFCreateMediaType(&t).ThrowOnFailure();
        t->SetGUID(PInvoke.MF_MT_MAJOR_TYPE, PInvoke.MFMediaType_Video);
        t->SetGUID(PInvoke.MF_MT_SUBTYPE, format);
        return t;
    }
}

/// <param name="Format">"HEVC" oder "H.264"</param>
internal sealed record EncoderWahl(string Format, string Name, bool Hardware)
{
    public Guid Untertyp => Format == "HEVC" ? PInvoke.MFVideoFormat_HEVC : PInvoke.MFVideoFormat_H264;
    public override string ToString() => $"{Format}, {Name}{(Hardware ? "" : " (Software)")}";
}

internal sealed unsafe class Kodierer : IDisposable
{
    private const int BilderProSekunde = 30;
    private const long BildDauer = 10_000_000 / BilderProSekunde;
    private const uint Fehlerereignis = 1, BrauchtEingabe = 601, HatAusgabe = 602, Geleert = 603; // MediaEventType

    private readonly int breite, hoehe;
    private IMFActivate* aktivierung;
    private IMFTransform* encoder;
    private IMFMediaEventGenerator* ereignisse; // null = synchron
    private uint eingang, ausgang;
    private bool liefertProben, geleert;
    private uint ausgabeGroesse;
    private int offeneEingaben, geduldMs = 1000;
    private readonly List<(long Nummer, byte[] Daten)> fertige = [];

    // MARK: Auswahl

    /// <summary>Alle Encoder für das Format, Hardware zuerst. NVIDIA nach Intel und AMD: In Notebooks ist das die
    /// zweite Grafikkarte, und die würde für ein Bild alle 2 s dauernd geweckt.</summary>
    public static List<EncoderWahl> Verfuegbare(string format)
    {
        MediaFoundation.Starten();
        var liste = new List<EncoderWahl>();
        foreach (var hardware in (bool[])[true, false])
            Durchgehen(format, hardware, (_, name) => { liste.Add(new(format, name, hardware)); return false; });
        return [.. liste.Distinct().OrderBy(e => !e.Hardware).ThenBy(e => e.Name.Contains("NVIDIA", StringComparison.OrdinalIgnoreCase))];
    }

    private delegate bool Pruefung(IMFActivate* a, string name);

    /// <summary>Ruft fund für jeden Encoder auf, bis er true liefert. Dann gehört der Zeiger dem Aufrufer.</summary>
    private static void Durchgehen(string format, bool hardware, Pruefung fund)
    {
        var typ = new MFT_REGISTER_TYPE_INFO { guidMajorType = PInvoke.MFMediaType_Video, guidSubtype = new EncoderWahl(format, "", false).Untertyp };
        var flags = MFT_ENUM_FLAG.MFT_ENUM_FLAG_SORTANDFILTER | (hardware ? MFT_ENUM_FLAG.MFT_ENUM_FLAG_HARDWARE
            : MFT_ENUM_FLAG.MFT_ENUM_FLAG_SYNCMFT | MFT_ENUM_FLAG.MFT_ENUM_FLAG_ASYNCMFT | MFT_ENUM_FLAG.MFT_ENUM_FLAG_LOCALMFT);
        IMFActivate** gefunden = null;
        uint anzahl = 0;
        PInvoke.MFTEnumEx(PInvoke.MFT_CATEGORY_VIDEO_ENCODER, flags, null, &typ, &gefunden, &anzahl).ThrowOnFailure();
        try
        {
            var genommen = false;
            for (uint i = 0; i < anzahl; i++)
                if (genommen || !(genommen = fund(gefunden[i], Name(gefunden[i])))) Com.Frei(ref gefunden[i]);
        }
        finally { PInvoke.CoTaskMemFree(gefunden); }
    }

    private static string Name(IMFActivate* a)
    {
        PWSTR text = default;
        try
        {
            a->GetAllocatedString(PInvoke.MFT_FRIENDLY_NAME_Attribute, out text, out _);
            return text.ToString();
        }
        catch (Exception) { return "ohne Namen"; }
        finally { PInvoke.CoTaskMemFree(text.Value); }
    }

    // MARK: Aufbau

    public Kodierer(EncoderWahl wahl, int breite, int hoehe, double qualitaet, int keyframeIntervall)
    {
        if (breite % 2 != 0 || hoehe % 2 != 0) throw new ArgumentException("Video braucht gerade Masse");
        (this.breite, this.hoehe) = (breite, hoehe);
        MediaFoundation.Starten();
        try
        {
            IMFActivate* a = null;
            Durchgehen(wahl.Format, wahl.Hardware, (kandidat, name) =>
            {
                if (name != wahl.Name) return false;
                a = kandidat;
                return true;
            });
            aktivierung = a;
            if (a == null) throw new InvalidOperationException($"Encoder {wahl} ist nicht mehr da");
            encoder = (IMFTransform*)a->ActivateObject(IMFTransform.IID_Guid);
            Entsperren();
            uint e = 0, u = 0;
            // E_NOTIMPL heisst: Die Kennungen sind 0 und 0
            if (encoder->GetStreamIDs(1, &e, 1, &u).Succeeded) (eingang, ausgang) = (e, u);

            // Erst die Steuerung, dann Ausgang, dann Eingang: Einige Werte gelten nur vor SetOutputType
            var bitrate = (uint)Math.Min(100e6, (double)breite * hoehe * BilderProSekunde * (0.1 + 0.4 * qualitaet) * (wahl.Format == "HEVC" ? 0.6 : 1));
            Steuern(qualitaet, keyframeIntervall, bitrate);
            TypenSetzen(wahl, bitrate);
            AusgabeLesen();
            encoder->ProcessMessage(MFT_MESSAGE_TYPE.MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
            encoder->ProcessMessage(MFT_MESSAGE_TYPE.MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    private void Entsperren()
    {
        IMFAttributes* a = null;
        try { encoder->GetAttributes(&a); }
        catch (NotImplementedException) { return; } // synchron, ohne Attribute
        try
        {
            a->SetUINT32(PInvoke.MF_LOW_LATENCY, 1);
            if (a->GetUINT32(PInvoke.MF_TRANSFORM_ASYNC, out var asynchron).Failed || asynchron == 0) return;
            a->SetUINT32(PInvoke.MF_TRANSFORM_ASYNC_UNLOCK, 1);
            encoder->QueryInterface(out ereignisse).ThrowOnFailure();
        }
        finally { Com.Frei(ref a); }
    }

    private void Steuern(double qualitaet, int keyframeIntervall, uint bitrate)
    {
        if (encoder->QueryInterface(out ICodecAPI* api).Failed) return; // dann gilt die Bitrate im Medientyp
        try
        {
            bool Setzen(in Guid was, uint wert)
            {
                var v = new VARIANT { vt = VARENUM.VT_UI4, ulVal = wert };
                return api->SetValue(was, v).Succeeded;
            }
            if (!Setzen(typeof(CODECAPI_AVEncCommonRateControlMode).GUID, (uint)eAVEncCommonRateControlMode.eAVEncCommonRateControlMode_Quality)
                || !Setzen(typeof(CODECAPI_AVEncCommonQuality).GUID, (uint)Math.Clamp(Math.Round(qualitaet * 100), 1, 100)))
            {
                Setzen(typeof(CODECAPI_AVEncCommonRateControlMode).GUID, (uint)eAVEncCommonRateControlMode.eAVEncCommonRateControlMode_UnconstrainedVBR);
                Setzen(typeof(CODECAPI_AVEncCommonMeanBitRate).GUID, bitrate);
            }
            Setzen(typeof(CODECAPI_AVEncMPVGOPSize).GUID, (uint)Math.Max(1, keyframeIntervall));
            Setzen(typeof(CODECAPI_AVEncMPVDefaultBPictureCount).GUID, 0);
            // Dokumentiert als BOOL, einzelne Encoder nehmen nur UI4
            var ja = new VARIANT { vt = VARENUM.VT_BOOL, boolVal = VARIANT_BOOL.VARIANT_TRUE };
            if (api->SetValue(typeof(CODECAPI_AVLowLatencyMode).GUID, ja).Failed) Setzen(typeof(CODECAPI_AVLowLatencyMode).GUID, 1);
        }
        finally { Com.Frei(ref api); }
    }

    private void TypenSetzen(EncoderWahl wahl, uint bitrate)
    {
        IMFMediaType* aus = null, ein = null;
        try
        {
            aus = MediaFoundation.Videotyp(wahl.Untertyp);
            Gemeinsam(aus);
            aus->SetUINT32(PInvoke.MF_MT_AVG_BITRATE, bitrate);
            // Bei HEVC gibt es nur Main, das ist der Standard
            if (wahl.Format != "HEVC") aus->SetUINT32(PInvoke.MF_MT_MPEG2_PROFILE, (uint)eAVEncH264VProfile.eAVEncH264VProfile_High);
            encoder->SetOutputType(ausgang, aus, 0);
            ein = MediaFoundation.Videotyp(PInvoke.MFVideoFormat_NV12);
            Gemeinsam(ein);
            ein->SetUINT32(PInvoke.MF_MT_DEFAULT_STRIDE, (uint)breite);
            encoder->SetInputType(eingang, ein, 0);
        }
        finally
        {
            Com.Frei(ref aus);
            Com.Frei(ref ein);
        }
    }

    private void Gemeinsam(IMFMediaType* t)
    {
        t->SetUINT64(PInvoke.MF_MT_FRAME_SIZE, (ulong)(uint)breite << 32 | (uint)hoehe);
        t->SetUINT64(PInvoke.MF_MT_FRAME_RATE, (ulong)BilderProSekunde << 32 | 1);
        t->SetUINT64(PInvoke.MF_MT_PIXEL_ASPECT_RATIO, 1UL << 32 | 1);
        t->SetUINT32(PInvoke.MF_MT_INTERLACE_MODE, (uint)MFVideoInterlaceMode.MFVideoInterlace_Progressive);
        t->SetUINT32(PInvoke.MF_MT_YUV_MATRIX, (uint)MFVideoTransferMatrix.MFVideoTransferMatrix_BT709);
        t->SetUINT32(PInvoke.MF_MT_VIDEO_NOMINAL_RANGE, (uint)MFNominalRange.MFNominalRange_16_235);
        t->SetUINT32(PInvoke.MF_MT_VIDEO_PRIMARIES, (uint)MFVideoPrimaries.MFVideoPrimaries_BT709);
        t->SetUINT32(PInvoke.MF_MT_TRANSFER_FUNCTION, (uint)MFVideoTransferFunction.MFVideoTransFunc_709);
    }

    private void AusgabeLesen()
    {
        MFT_OUTPUT_STREAM_INFO info;
        encoder->GetOutputStreamInfo(ausgang, &info);
        const uint liefert = (uint)(_MFT_OUTPUT_STREAM_INFO_FLAGS.MFT_OUTPUT_STREAM_PROVIDES_SAMPLES | _MFT_OUTPUT_STREAM_INFO_FLAGS.MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES);
        liefertProben = (info.dwFlags & liefert) != 0;
        ausgabeGroesse = Math.Max(info.cbSize, (uint)(breite * hoehe * 3 / 2));
    }

    // MARK: Betrieb

    /// <summary>Gibt ein Bild ein. false, wenn der Encoder gerade keines annimmt.</summary>
    public bool Eingeben(Bild bild, long nummer)
    {
        if (ereignisse != null && !Warten(() => offeneEingaben > 0, 3000)) return false;
        IMFSample* probe = null;
        try
        {
            probe = Probe(bild, nummer);
            var hr = encoder->ProcessInput(eingang, probe, 0);
            if (hr == HRESULT.MF_E_NOTACCEPTING && ereignisse == null)
            {
                while (Abholen()) { }
                hr = encoder->ProcessInput(eingang, probe, 0);
            }
            if (hr == HRESULT.MF_E_NOTACCEPTING) return false;
            hr.ThrowOnFailure();
        }
        finally { Com.Frei(ref probe); }

        if (ereignisse == null)
        {
            while (Abholen()) { }
            return true;
        }
        offeneEingaben--;
        // Hält der Encoder trotz niedriger Latenz Bilder zurück, nicht jedes Mal lange warten: Es kommt dann mit dem nächsten
        if (!Warten(() => fertige.Count > 0 && fertige[^1].Nummer >= nummer, geduldMs)) geduldMs = 200;
        return true;
    }

    /// <summary>Fertige Bilder als Annex B, in der Reihenfolge der Eingabe.</summary>
    public List<(long Nummer, byte[] Daten)> Fertige()
    {
        var liste = fertige.ToList();
        fertige.Clear();
        return liste;
    }

    /// <summary>Holt am Schluss alles heraus, was der Encoder noch zurückhält.</summary>
    public void Leeren()
    {
        encoder->ProcessMessage(MFT_MESSAGE_TYPE.MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0);
        encoder->ProcessMessage(MFT_MESSAGE_TYPE.MFT_MESSAGE_COMMAND_DRAIN, 0);
        if (ereignisse != null) Warten(() => geleert, 5000);
        else while (Abholen()) { }
    }

    /// <summary>Parametersätze aus dem Medientyp, falls sie nicht im Bitstrom stehen.</summary>
    public byte[] Parameterkopf()
    {
        IMFMediaType* t = null;
        encoder->GetOutputCurrentType(ausgang, &t);
        try
        {
            if (((IMFAttributes*)t)->GetBlobSize(PInvoke.MF_MT_MPEG_SEQUENCE_HEADER, out var laenge).Failed || laenge == 0) return [];
            var daten = new byte[laenge];
            ((IMFAttributes*)t)->GetBlob(PInvoke.MF_MT_MPEG_SEQUENCE_HEADER, daten).ThrowOnFailure();
            return daten;
        }
        finally { Com.Frei(ref t); }
    }

    private IMFSample* Probe(Bild bild, long nummer)
    {
        IMFSample* probe = null;
        IMFMediaBuffer* puffer = null;
        try
        {
            var laenge = (uint)(breite * hoehe * 3 / 2);
            PInvoke.MFCreateAlignedMemoryBuffer(laenge, 63, &puffer).ThrowOnFailure(); // 63 = auf 64 Bytes ausgerichtet
            byte* daten;
            puffer->Lock(&daten, null, null);
            try { Farbe.NachNv12(bild, daten); }
            finally { puffer->Unlock(); }
            puffer->SetCurrentLength(laenge);
            PInvoke.MFCreateSample(&probe).ThrowOnFailure();
            probe->AddBuffer(puffer);
            probe->SetSampleTime(nummer * BildDauer);
            probe->SetSampleDuration(BildDauer);
            return probe;
        }
        catch
        {
            Com.Frei(ref probe);
            throw;
        }
        finally { Com.Frei(ref puffer); }
    }

    private bool Warten(Func<bool> fertig, int ms)
    {
        var uhr = Stopwatch.StartNew();
        while (!fertig())
        {
            if (Ereignis()) continue;
            if (uhr.ElapsedMilliseconds > ms) return false;
            Thread.Sleep(1);
        }
        return true;
    }

    /// <summary>Verarbeitet ein Ereignis. false, wenn keines ansteht.</summary>
    private bool Ereignis()
    {
        IMFMediaEvent* e = null;
        var hr = ereignisse->GetEvent(MEDIA_EVENT_GENERATOR_GET_EVENT_FLAGS.MF_EVENT_FLAG_NO_WAIT, &e);
        if (hr == HRESULT.MF_E_NO_EVENTS_AVAILABLE) return false;
        hr.ThrowOnFailure();
        try
        {
            uint art;
            e->GetType(&art);
            switch (art)
            {
                case BrauchtEingabe: offeneEingaben++; break;
                case HatAusgabe: Abholen(); break;
                case Geleert: geleert = true; break;
                case Fehlerereignis:
                    HRESULT status;
                    e->GetStatus(&status);
                    status.ThrowOnFailure();
                    throw new InvalidOperationException("Encoder meldet einen Fehler");
            }
        }
        finally { Com.Frei(ref e); }
        return true;
    }

    /// <summary>Holt ein fertiges Bild ab. false, wenn der Encoder zuerst mehr Eingaben braucht.</summary>
    private bool Abholen()
    {
        var aus = new MFT_OUTPUT_DATA_BUFFER { dwStreamID = ausgang };
        IMFSample* probe = null;
        IMFMediaBuffer* puffer = null;
        try
        {
            if (!liefertProben)
            {
                PInvoke.MFCreateSample(&probe).ThrowOnFailure();
                PInvoke.MFCreateAlignedMemoryBuffer(ausgabeGroesse, 15, &puffer).ThrowOnFailure();
                probe->AddBuffer(puffer);
                Com.Frei(ref puffer);
                aus.pSample = probe;
            }
            uint status;
            var hr = encoder->ProcessOutput(0, 1, &aus, &status);
            probe = aus.pSample;
            if (hr == HRESULT.MF_E_TRANSFORM_NEED_MORE_INPUT) return false;
            if (hr == HRESULT.MF_E_TRANSFORM_STREAM_CHANGE)
            {
                IMFMediaType* neu = null;
                encoder->GetOutputAvailableType(ausgang, 0, &neu);
                try { encoder->SetOutputType(ausgang, neu, 0); }
                finally { Com.Frei(ref neu); }
                AusgabeLesen();
                return true;
            }
            hr.ThrowOnFailure();
            if (probe == null) return true;

            long zeit;
            probe->GetSampleTime(&zeit);
            probe->ConvertToContiguousBuffer(&puffer);
            byte* daten;
            uint laenge;
            puffer->Lock(&daten, null, &laenge);
            try { fertige.Add(((zeit + BildDauer / 2) / BildDauer, new ReadOnlySpan<byte>(daten, (int)laenge).ToArray())); }
            finally { puffer->Unlock(); }
            return true;
        }
        finally
        {
            Com.Frei(ref puffer);
            Com.Frei(ref probe);
            var meldungen = aus.pEvents;
            Com.Frei(ref meldungen);
        }
    }

    public void Dispose()
    {
        // Asynchrone Encoder halten eigene Threads, bis man sie ausdrücklich beendet
        if (encoder != null && encoder->QueryInterface(out IMFShutdown* ende).Succeeded)
        {
            _ = ende->Shutdown();
            Com.Frei(ref ende);
        }
        Com.Frei(ref ereignisse);
        Com.Frei(ref encoder);
        Com.Frei(ref aktivierung);
    }
}
