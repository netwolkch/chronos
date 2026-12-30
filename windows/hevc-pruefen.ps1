<#
hevc-pruefen.ps1 - Kann dieses Notebook HEVC (H.265) in Hardware schreiben und lesen?
Kontext: Windows 11 x64, SYSTEM oder Administrator, Windows PowerShell 5.1 oder PowerShell 7, 64 Bit.
Liest nur, aendert nichts, sendet nichts. Ausgabe: eine Zeile JSON.
Exitcode: 0 = HEVC geht, 1 = HEVC geht nicht, 2 = unklar (als angemeldeter Benutzer wiederholen)

H.264 dient als Gegenprobe: Findet das Skript nicht einmal das, sagt auch das Ergebnis zu HEVC nichts aus.
Nur ASCII, damit PowerShell 5.1 die Datei richtig liest.
#>
$ErrorActionPreference = 'Stop'
# Ein unerwarteter Fehler darf nie wie "HEVC geht nicht" aussehen
trap { Write-Output (@{ ergebnis = 'unklar'; hinweis = "$_" } | ConvertTo-Json -Compress); exit 2 }
if ([IntPtr]::Size -ne 8) {
    Write-Output '{"ergebnis":"unklar","hinweis":"32-Bit-PowerShell. Bitte die 64-Bit-Version verwenden."}'
    exit 2
}

$code = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class HevcPruefung
{
    static readonly Guid KategorieEncoder = new Guid("f79eac7d-e545-4387-bdee-d647d7bde42a");
    static readonly Guid Video = new Guid("73646976-0000-0010-8000-00aa00389b71");
    static readonly Guid AttributName = new Guid("314ffbae-5b41-4c95-9c19-4e7d586face3");
    public static readonly Guid Hevc = new Guid("43564548-0000-0010-8000-00aa00389b71");
    public static readonly Guid H264 = new Guid("34363248-0000-0010-8000-00aa00389b71");

    [StructLayout(LayoutKind.Sequential)]
    struct TypInfo { public Guid Haupt; public Guid Unter; }

    [DllImport("mfplat.dll")] static extern int MFStartup(uint version, uint flags);
    [DllImport("mfplat.dll")] static extern int MFShutdown();
    [DllImport("mfplat.dll")] static extern int MFTEnumEx(Guid kategorie, uint flags, IntPtr ein, ref TypInfo aus, out IntPtr liste, out uint anzahl);
    [DllImport("dxgi.dll")] static extern int CreateDXGIFactory1(ref Guid iid, out IntPtr fabrik);
    [DllImport("d3d11.dll")] static extern int D3D11CreateDevice(IntPtr adapter, int art, IntPtr software, uint flags, IntPtr stufen, uint anzahl,
                                                                 uint sdk, out IntPtr geraet, IntPtr stufe, IntPtr kontext);

    // COM-Methoden direkt ueber ihre Stelle in der Tabelle, das spart lange Schnittstellen
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int NameLesen(IntPtr o, ref Guid k, out IntPtr text, out uint laenge);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int AdapterHolen(IntPtr o, uint nr, out IntPtr adapter);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate uint ProfilAnzahl(IntPtr o);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int ProfilHolen(IntPtr o, uint nr, out Guid profil);

    static T Methode<T>(IntPtr o, int stelle)
    {
        IntPtr tabelle = Marshal.ReadIntPtr(o);
        return (T)(object)Marshal.GetDelegateForFunctionPointer(Marshal.ReadIntPtr(tabelle, stelle * IntPtr.Size), typeof(T));
    }

    /// Namen der Hardware-Encoder
    public static string[] Encoder(Guid format)
    {
        Marshal.ThrowExceptionForHR(MFStartup(0x00020070, 1));
        try
        {
            TypInfo aus = new TypInfo(); aus.Haupt = Video; aus.Unter = format;
            IntPtr liste; uint n;
            Marshal.ThrowExceptionForHR(MFTEnumEx(KategorieEncoder, 0x44, IntPtr.Zero, ref aus, out liste, out n)); // HARDWARE | SORTANDFILTER
            List<string> namen = new List<string>();
            for (int i = 0; i < n; i++)
            {
                IntPtr o = Marshal.ReadIntPtr(liste, i * IntPtr.Size);
                Guid k = AttributName; IntPtr text; uint laenge;
                // IMFAttributes::GetAllocatedString
                if (Methode<NameLesen>(o, 13)(o, ref k, out text, out laenge) >= 0) { namen.Add(Marshal.PtrToStringUni(text)); Marshal.FreeCoTaskMem(text); }
                else namen.Add("ohne Namen");
                Marshal.Release(o);
            }
            if (liste != IntPtr.Zero) Marshal.FreeCoTaskMem(liste);
            return namen.ToArray();
        }
        finally { MFShutdown(); }
    }

    /// Alle Leseprofile aller Grafikkarten
    public static Guid[] Leseprofile()
    {
        List<Guid> alle = new List<Guid>();
        Guid iid = new Guid("770aae78-f26f-4dba-a829-253c83d1b387"); // IDXGIFactory1
        IntPtr fabrik;
        Marshal.ThrowExceptionForHR(CreateDXGIFactory1(ref iid, out fabrik));
        IntPtr adapter;
        for (uint a = 0; Methode<AdapterHolen>(fabrik, 7)(fabrik, a, out adapter) >= 0; a++) // IDXGIFactory::EnumAdapters
        {
            IntPtr geraet;
            if (D3D11CreateDevice(adapter, 0, IntPtr.Zero, 0, IntPtr.Zero, 0, 7, out geraet, IntPtr.Zero, IntPtr.Zero) >= 0)
            {
                Guid vid = new Guid("10ec4d5b-975a-4689-b9e4-d0aac30fe333"); // ID3D11VideoDevice
                IntPtr v;
                if (Marshal.QueryInterface(geraet, ref vid, out v) >= 0)
                {
                    uint n = Methode<ProfilAnzahl>(v, 11)(v);
                    for (uint i = 0; i < n; i++) { Guid g; if (Methode<ProfilHolen>(v, 12)(v, i, out g) >= 0) alle.Add(g); }
                    Marshal.Release(v);
                }
                Marshal.Release(geraet);
            }
            Marshal.Release(adapter);
        }
        Marshal.Release(fabrik);
        return alle.ToArray();
    }
}
'@

$hinweise = @()
$encHevc = @(); $encH264 = @(); $lesen = @()
try {
    Add-Type -TypeDefinition $code
    try { $encHevc = @([HevcPruefung]::Encoder([HevcPruefung]::Hevc)); $encH264 = @([HevcPruefung]::Encoder([HevcPruefung]::H264)) }
    catch { $hinweise += "Encoder: $($_.Exception.Message)" }
    try { $lesen = @([HevcPruefung]::Leseprofile()) }
    catch { $hinweise += "Grafik: $($_.Exception.Message)" }
} catch { $hinweise += "Add-Type: $($_.Exception.Message)" }

# ja / nein / unklar, mit H.264 als Gegenprobe
function Urteil([bool]$hevc, [bool]$h264) { if ($hevc) { 'ja' } elseif ($h264) { 'nein' } else { 'unklar' } }
$schreibenOk = Urteil ($encHevc.Count -gt 0) ($encH264.Count -gt 0)
# Profile der Grafiktreiber zum Lesen, 8 Bit: HEVC Main und H.264
$lesenOk = Urteil ($lesen -contains [guid]'5b11d51b-2f4c-4452-bcc3-09f2a1160cc0') ($lesen -contains [guid]'1b81be68-a0c7-11d3-b984-00c04f2e73c5')

# Windows-Erweiterung. Ueber den Ordner, weil Get-AppxPackage in PowerShell 7 als SYSTEM nicht immer geht
$erweiterung = 'unklar'
try {
    $ordner = @(Get-ChildItem -LiteralPath (Join-Path $env:ProgramW6432 'WindowsApps') -Directory -Filter 'Microsoft.HEVCVideoExtension*')
    $erweiterung = if ($ordner.Count -gt 0) { ($ordner | Select-Object -Last 1).Name } else { 'fehlt' }
} catch { $hinweise += 'WindowsApps nicht lesbar (SYSTEM noetig)' }

$ergebnis = if ($schreibenOk -eq 'ja' -and $lesenOk -eq 'ja') { 'ja' } elseif ($schreibenOk -eq 'nein' -or $lesenOk -eq 'nein') { 'nein' } else { 'unklar' }

$modell = ''; $grafik = @(); $build = ''
try {
    $p = Get-CimInstance Win32_ComputerSystemProduct
    $modell = "$($p.Vendor) $($p.Version) ($($p.Name))"
    $grafik = @(Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.Name) $($_.DriverVersion)" })
    $build = (Get-CimInstance Win32_OperatingSystem).BuildNumber
} catch { $hinweise += "Geraeteangaben: $($_.Exception.Message)" }

[pscustomobject]@{
    ergebnis = $ergebnis; schreiben = $schreibenOk; lesen = $lesenOk; erweiterung = $erweiterung
    computer = $env:COMPUTERNAME; modell = $modell; windowsBuild = $build; grafik = $grafik
    encoderHevc = $encHevc; encoderH264 = $encH264; leseprofile = $lesen.Count; hinweise = $hinweise
} | ConvertTo-Json -Compress

exit $(switch ($ergebnis) { 'ja' { 0 } 'nein' { 1 } default { 2 } })
