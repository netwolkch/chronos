// BildschirmAufnahme.cs – ein Bild pro Bildschirm über Desktop Duplication, sonst über GDI
// Kontext: Benutzerkontext, Prozess mit PerMonitorV2 (DuplicateOutput1 verlangt das).
//
// Datenschutz: Das Bild muss dem Stand beim Aufruf entsprechen, sonst passt es nicht zur Fensterliste, nach der
// geschwärzt wird. Darum zuerst auf die laufende Komposition warten (DwmFlush), dann alle Änderungen abholen,
// bis keine mehr da ist. Nach jedem Fehler wird die alte Kopie weggeworfen.

using System.ComponentModel;
using System.Numerics;
using System.Runtime.InteropServices;
using Chronos.Kern;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Direct3D;
using Windows.Win32.Graphics.Direct3D11;
using Windows.Win32.Graphics.Dxgi;
using Windows.Win32.Graphics.Dxgi.Common;
using Windows.Win32.Graphics.Gdi;
using Windows.Win32.System.Com;

namespace Chronos.Windows;

public sealed class BildschirmAufnahme : IBildschirmAufnahme
{
    private const int ZugriffVerweigert = unchecked((int)0x80070005), ZugriffVerloren = unchecked((int)0x887A0026);
    private const long GdiMs = 60_000, UnbenutztMs = 300_000;

    private readonly Lock sperre = new();
    private readonly Dictionary<string, Duplizierung> quellen = [];
    private readonly Dictionary<string, long> gdiBis = [];

    /// <summary>"Desktop Duplication" oder "GDI", für Status und Selbsttest.</summary>
    public string LetzterWeg { get; private set; } = "";

    public Bild Aufnehmen(BildschirmInfo bildschirm)
    {
        lock (sperre)
        {
            var jetzt = Environment.TickCount64;
            // Ausgesteckte Bildschirme und geänderte Auflösungen
            foreach (var id in quellen.Where(q => jetzt - q.Value.Benutzt > UnbenutztMs || q.Key == bildschirm.Id && q.Value.Rahmen != bildschirm.Rahmen)
                                      .Select(q => q.Key).ToList()) Verwerfen(id);

            for (var versuch = 0; versuch < 2 && jetzt >= gdiBis.GetValueOrDefault(bildschirm.Id); versuch++)
            {
                try
                {
                    if (!quellen.TryGetValue(bildschirm.Id, out var quelle)) quellen[bildschirm.Id] = quelle = new(bildschirm.Rahmen);
                    quelle.Benutzt = jetzt;
                    if (quelle.Holen() is not { } bild) break; // noch kein erstes Bild, für dieses Mal GDI
                    LetzterWeg = "Desktop Duplication";
                    return bild;
                }
                catch (Exception e)
                {
                    Verwerfen(bildschirm.Id);
                    if (e.HResult == ZugriffVerweigert) throw; // sicherer Desktop
                    // Verlorener Zugriff ist üblich (Auflösung, Vollbild). Alles andere geht auf diesem Gerät wohl nicht
                    // (Hybrid-Grafik, Remotedesktop): eine Weile GDI statt alle 2 s ein neues Grafikgerät.
                    if (e.HResult != ZugriffVerloren) gdiBis[bildschirm.Id] = jetzt + GdiMs;
                }
            }
            LetzterWeg = "GDI";
            return Gdi(bildschirm.Rahmen);
        }
    }

    private void Verwerfen(string id)
    {
        if (quellen.Remove(id, out var q)) q.Dispose();
    }

    public void Dispose()
    {
        lock (sperre)
            foreach (var id in quellen.Keys.ToList()) Verwerfen(id);
    }

    private static unsafe Bild Gdi(Rechteck r)
    {
        PInvoke.DwmFlush();
        HDC schirm = default, speicher = default;
        HBITMAP bitmap = default;
        HGDIOBJ vorher = default;
        try
        {
            schirm = PInvoke.GetDC(default);
            speicher = PInvoke.CreateCompatibleDC(schirm);
            if (schirm.IsNull || speicher.IsNull) throw new InvalidOperationException("GDI: kein Gerätekontext");
            void* pixel;
            bitmap = Bitmap(speicher, r.Breite, r.Hoehe, &pixel);
            vorher = PInvoke.SelectObject(speicher, new HGDIOBJ(bitmap.Value));
            if (!PInvoke.BitBlt(speicher, 0, 0, r.Breite, r.Hoehe, schirm, r.X, r.Y, ROP_CODE.SRCCOPY))
                throw new Win32Exception(Marshal.GetLastPInvokeError(), "GDI: Bildschirm nicht lesbar");
            PInvoke.GdiFlush();
            return Pixel.Bild((byte*)pixel, r.Breite * 4, r.Breite, r.Hoehe, DXGI_MODE_ROTATION.DXGI_MODE_ROTATION_IDENTITY);
        }
        finally
        {
            if (!vorher.IsNull) PInvoke.SelectObject(speicher, vorher);
            if (!bitmap.IsNull) PInvoke.DeleteObject(new HGDIOBJ(bitmap.Value));
            if (!speicher.IsNull) PInvoke.DeleteDC(speicher);
            if (!schirm.IsNull) _ = PInvoke.ReleaseDC(default, schirm);
        }
    }

    /// <summary>32-Bit-Bitmap, oberste Zeile zuerst.</summary>
    internal static unsafe HBITMAP Bitmap(HDC dc, int breite, int hoehe, void** pixel)
    {
        var info = new BITMAPINFO();
        info.bmiHeader.biSize = (uint)sizeof(BITMAPINFOHEADER);
        info.bmiHeader.biWidth = breite;
        info.bmiHeader.biHeight = -hoehe;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        var b = PInvoke.CreateDIBSection(dc, &info, DIB_USAGE.DIB_RGB_COLORS, pixel, default, 0);
        return b.IsNull ? throw new InvalidOperationException("GDI: keine Bitmap") : b;
    }
}

/// <summary>Desktop Duplication eines Bildschirms samt Grafikgerät und letzter Kopie im Arbeitsspeicher.</summary>
internal sealed unsafe class Duplizierung : IDisposable
{
    private const int KeinNeuesBild = unchecked((int)0x887A0027);

    public Rechteck Rahmen { get; }
    public long Benutzt { get; set; }

    private ID3D11Device* geraet;
    private ID3D11DeviceContext* kontext;
    private IDXGIOutputDuplication* duplizierung;
    private ID3D11Texture2D* kopie;
    private DXGI_MODE_ROTATION drehung;
    private bool hatBild;

    public Duplizierung(Rechteck rahmen)
    {
        Rahmen = rahmen;
        IDXGIAdapter* adapter = null;
        IDXGIOutput* ausgang = null;
        IDXGIOutput5* ausgang5 = null;
        try
        {
            Suchen(rahmen, out adapter, out ausgang);
            fixed (ID3D11Device** g = &geraet)
            fixed (ID3D11DeviceContext** k = &kontext)
                // Mit eigenem Adapter muss die Treiberart UNKNOWN sein
                PInvoke.D3D11CreateDevice(adapter, D3D_DRIVER_TYPE.D3D_DRIVER_TYPE_UNKNOWN, default, default, null, 0,
                                          PInvoke.D3D11_SDK_VERSION, g, null, k).ThrowOnFailure();
            ausgang->QueryInterface(out ausgang5).ThrowOnFailure();
            // Nur BGRA verlangen: Bei HDR rechnet Windows um, statt 16-Bit-Gleitkomma zu liefern
            var format = DXGI_FORMAT.DXGI_FORMAT_B8G8R8A8_UNORM;
            fixed (IDXGIOutputDuplication** d = &duplizierung)
                ausgang5->DuplicateOutput1((IUnknown*)geraet, 0, 1, &format, d);
            DXGI_OUTDUPL_DESC beschreibung;
            duplizierung->GetDesc(&beschreibung);
            drehung = beschreibung.Rotation;
        }
        catch
        {
            Dispose();
            throw;
        }
        finally
        {
            Com.Frei(ref ausgang5);
            Com.Frei(ref ausgang);
            Com.Frei(ref adapter);
        }
    }

    /// <summary>Der Ausgang mit genau diesem Rahmen und die Grafikkarte, an der er hängt.</summary>
    private static void Suchen(Rechteck rahmen, out IDXGIAdapter* adapter, out IDXGIOutput* ausgang)
    {
        IDXGIFactory1* fabrik = null;
        PInvoke.CreateDXGIFactory1(out fabrik).ThrowOnFailure();
        try
        {
            IDXGIAdapter1* a = null;
            for (uint i = 0; fabrik->EnumAdapters1(i, &a).Succeeded; i++)
            {
                IDXGIOutput* o = null;
                for (uint j = 0; ((IDXGIAdapter*)a)->EnumOutputs(j, &o).Succeeded; j++)
                {
                    var d = o->GetDesc();
                    var r = d.DesktopCoordinates;
                    if (d.AttachedToDesktop && new Rechteck(r.left, r.top, r.right - r.left, r.bottom - r.top) == rahmen)
                    {
                        adapter = (IDXGIAdapter*)a;
                        ausgang = o;
                        return;
                    }
                    Com.Frei(ref o);
                }
                Com.Frei(ref a);
            }
        }
        finally { Com.Frei(ref fabrik); }
        throw new InvalidOperationException("Kein Grafikausgang mit diesem Rahmen");
    }

    /// <summary>Aktuelles Bild. null, wenn Windows nach dem Aufbau noch keines geliefert hat.</summary>
    public Bild? Holen()
    {
        PInvoke.DwmFlush();
        var ende = Environment.TickCount64 + 500;
        // Läuft ein Video, käme immer wieder etwas Neues: nach 10 Bildern ist das letzte aktuell genug
        for (var i = 0; i < 10; i++)
        {
            var warten = !hatBild ? (uint)Math.Max(0, ende - Environment.TickCount64) : i == 0 ? 8u : 0u;
            DXGI_OUTDUPL_FRAME_INFO info;
            IDXGIResource* bild = null;
            var hr = duplizierung->AcquireNextFrame(warten, &info, &bild);
            if (hr.Value == KeinNeuesBild) break;
            hr.ThrowOnFailure();
            try
            {
                // 0 = nur der Mauszeiger hat sich bewegt. Direkt nach dem Aufbau ist ein solches Bild leer.
                if (info.LastPresentTime != 0) Kopieren(bild);
            }
            finally
            {
                Com.Frei(ref bild);
                // Ein Fehler hier zeigt sich beim nächsten AcquireNextFrame wieder
                _ = duplizierung->ReleaseFrame();
            }
        }
        return hatBild ? Auslesen() : null;
    }

    private void Kopieren(IDXGIResource* bild)
    {
        ID3D11Texture2D* textur = null;
        bild->QueryInterface(out textur).ThrowOnFailure();
        try
        {
            if (kopie == null)
            {
                D3D11_TEXTURE2D_DESC d;
                textur->GetDesc(&d);
                if (d.Format != DXGI_FORMAT.DXGI_FORMAT_B8G8R8A8_UNORM) throw new InvalidOperationException($"Bildformat {d.Format}");
                var gedreht = drehung is DXGI_MODE_ROTATION.DXGI_MODE_ROTATION_ROTATE90 or DXGI_MODE_ROTATION.DXGI_MODE_ROTATION_ROTATE270;
                if ((gedreht ? (d.Height, d.Width) : (d.Width, d.Height)) != ((uint)Rahmen.Breite, (uint)Rahmen.Hoehe))
                    throw new InvalidOperationException("Bildgrösse passt nicht zum Bildschirm");
                d.MipLevels = 1;
                d.ArraySize = 1;
                d.SampleDesc = new() { Count = 1 };
                d.Usage = D3D11_USAGE.D3D11_USAGE_STAGING;
                d.BindFlags = 0;
                d.CPUAccessFlags = D3D11_CPU_ACCESS_FLAG.D3D11_CPU_ACCESS_READ;
                d.MiscFlags = 0;
                fixed (ID3D11Texture2D** k = &kopie) geraet->CreateTexture2D(&d, null, k);
            }
            kontext->CopyResource((ID3D11Resource*)kopie, (ID3D11Resource*)textur);
            hatBild = true;
        }
        finally { Com.Frei(ref textur); }
    }

    private Bild Auslesen()
    {
        D3D11_MAPPED_SUBRESOURCE zugriff;
        kontext->Map((ID3D11Resource*)kopie, 0, D3D11_MAP.D3D11_MAP_READ, 0, &zugriff);
        try { return Pixel.Bild((byte*)zugriff.pData, (int)zugriff.RowPitch, Rahmen.Breite, Rahmen.Hoehe, drehung); }
        finally { kontext->Unmap((ID3D11Resource*)kopie, 0); }
    }

    public void Dispose()
    {
        hatBild = false;
        Com.Frei(ref duplizierung);
        Com.Frei(ref kopie);
        Com.Frei(ref kontext);
        Com.Frei(ref geraet);
    }
}

internal static unsafe class Pixel
{
    private const uint Deckend = 0xFF000000;

    /// <summary>Lückenlose, aufrechte und deckende Kopie. breite und hoehe gelten für das aufrechte Bild.</summary>
    public static Bild Bild(byte* quelle, int zeile, int breite, int hoehe, DXGI_MODE_ROTATION drehung)
    {
        var daten = GC.AllocateUninitializedArray<byte>(breite * hoehe * 4);
        fixed (byte* d = daten)
        {
            var ziel = (uint*)d;
            uint* Zeile(int y) => (uint*)(quelle + (long)y * zeile);
            switch (drehung)
            {
                // Windows zeigt die Fläche um diesen Winkel im Uhrzeigersinn gedreht an
                case DXGI_MODE_ROTATION.DXGI_MODE_ROTATION_ROTATE90:
                    for (var y = 0; y < breite; y++)
                        for (uint* von = Zeile(y), nach = ziel + (breite - 1 - y), ende = von + hoehe; von < ende; von++, nach += breite) *nach = *von | Deckend;
                    break;
                case DXGI_MODE_ROTATION.DXGI_MODE_ROTATION_ROTATE180:
                    for (var y = 0; y < hoehe; y++)
                        for (uint* von = Zeile(y), nach = ziel + (long)(hoehe - y) * breite - 1, ende = von + breite; von < ende; von++, nach--) *nach = *von | Deckend;
                    break;
                case DXGI_MODE_ROTATION.DXGI_MODE_ROTATION_ROTATE270:
                    for (var y = 0; y < breite; y++)
                        for (uint* von = Zeile(y), nach = ziel + (long)(hoehe - 1) * breite + y, ende = von + hoehe; von < ende; von++, nach -= breite) *nach = *von | Deckend;
                    break;
                default:
                    for (var y = 0; y < hoehe; y++) Decken(new(Zeile(y), breite), new(ziel + (long)y * breite, breite));
                    break;
            }
        }
        return new(breite, hoehe, daten);
    }

    private static void Decken(ReadOnlySpan<uint> von, Span<uint> nach)
    {
        var maske = new Vector<uint>(Deckend);
        var x = 0;
        for (; x <= von.Length - Vector<uint>.Count; x += Vector<uint>.Count) (new Vector<uint>(von[x..]) | maske).CopyTo(nach[x..]);
        for (; x < von.Length; x++) nach[x] = von[x] | Deckend;
    }
}
