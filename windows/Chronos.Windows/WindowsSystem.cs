// WindowsSystem.cs – Bildschirme, Fensterliste und Zustand der Sitzung
// Kontext: Benutzerkontext, Prozess mit PerMonitorV2 (app.manifest), sonst stimmen die Masse nicht.
// Von der Fensterliste hängen die Ausnahmen ab. Darum: lieber ein Fenster zu viel melden als eines zu wenig,
// und nichts aufrufen, das auf eine hängende App wartet.

using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Chronos.Kern;
using Windows.Win32;
using Windows.Win32.Devices.Display;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Dwm;
using Windows.Win32.Graphics.Gdi;
using Windows.Win32.System.RemoteDesktop;
using Windows.Win32.System.StationsAndDesktops;
using Windows.Win32.System.Threading;
using Windows.Win32.UI.WindowsAndMessaging;
using static Chronos.Kern.Texte;

namespace Chronos.Windows;

public sealed unsafe class WindowsSystem : ISystem
{
    /// <summary>Fenster von explorer.exe, die Inhalte anderer Fenster zeigen. Nicht dokumentiert, Stand Windows 10 und 11.</summary>
    private static readonly HashSet<string> VorschauKlassen =
    [
        "MultitaskingViewFrame",                                            // Alt+Tab und Taskansicht, Windows 10
        "XamlExplorerHostIslandWindow", "XamlExplorerHostIslandWindow_WASDK", // Alt+Tab, Taskansicht, Snap-Assist, Windows 11
        "TaskListThumbnailWnd",                                             // Vorschaubilder der Taskleiste
        "TaskSwitcherWnd", "TaskSwitcherOverlayWnd",                        // klassisches Alt+Tab
        "Windows.UI.Core.CoreWindow",                                       // Taskansicht einzelner Versionen
    ];

    /// <summary>Die übrigen bekannten Fenster von explorer.exe. Was hier und oben fehlt, könnte eine neue Art Vorschau sein und wird geschwärzt.</summary>
    private static readonly HashSet<string> ExplorerKlassen =
    [
        "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "Progman", "WorkerW", "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland",
        "#32768", "#32770", "tooltips_class32", "Xaml_WindowedPopupClass", "CabinetWClass", "OperationStatusWindow", "SysShadow",
        "SysDragImage", "Shell_InputSwitchTopLevelWindow",
    ];

    private static readonly HashSet<string> NieNormal =
    [
        "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "Progman", "WorkerW", "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland",
        "#32768", "tooltips_class32", "Xaml_WindowedPopupClass", "Windows.UI.Core.CoreWindow",
    ];

    private readonly Lock sperre = new();
    private readonly Dictionary<uint, (long Start, string? Programm, string? AppName)> programme = [];

    // MARK: Bildschirme

    public IReadOnlyList<BildschirmInfo> Bildschirme()
    {
        var monitore = new List<HMONITOR>();
        var griff = GCHandle.Alloc(monitore);
        try
        {
            if (!PInvoke.EnumDisplayMonitors(default, (RECT*)null, &MonitorSammeln, new LPARAM(GCHandle.ToIntPtr(griff))))
                throw new InvalidOperationException("Bildschirme nicht lesbar");
        }
        finally { griff.Free(); }

        var namen = Monitornamen();
        var liste = new List<BildschirmInfo>();
        foreach (var m in monitore)
        {
            var info = new MONITORINFOEXW();
            info.monitorInfo.cbSize = (uint)sizeof(MONITORINFOEXW);
            if (!PInvoke.GetMonitorInfo(m, (MONITORINFO*)&info)) continue; // gerade ausgesteckt
            var geraet = info.szDevice.ToString();
            var (id, name) = namen.TryGetValue(geraet, out var n) ? n : (Geraetepfad(geraet), "");
            liste.Add(new(id, name != "" ? name : L("Bildschirm ", "Display ") + (liste.Count + 1),
                          (info.monitorInfo.dwFlags & PInvoke.MONITORINFOF_PRIMARY) != 0, Rechteck(info.monitorInfo.rcMonitor)));
        }
        return liste;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static BOOL MonitorSammeln(HMONITOR monitor, HDC dc, RECT* rahmen, LPARAM ziel)
    {
        ((List<HMONITOR>)GCHandle.FromIntPtr(ziel).Target!).Add(monitor);
        return true;
    }

    /// <summary>\\.\DISPLAY1 → Gerätepfad und Name des Monitors. Leer, wenn Windows nichts liefert (z. B. Remotedesktop).</summary>
    private static Dictionary<string, (string Id, string Name)> Monitornamen()
    {
        var namen = new Dictionary<string, (string, string)>();
        const QUERY_DISPLAY_CONFIG_FLAGS aktive = QUERY_DISPLAY_CONFIG_FLAGS.QDC_ONLY_ACTIVE_PATHS;
        for (var versuch = 0; versuch < 3; versuch++)
        {
            if (PInvoke.GetDisplayConfigBufferSizes(aktive, out var anzahlPfade, out var anzahlModi) != WIN32_ERROR.ERROR_SUCCESS) return namen;
            var pfade = new DISPLAYCONFIG_PATH_INFO[anzahlPfade];
            var modi = new DISPLAYCONFIG_MODE_INFO[anzahlModi];
            var fehler = PInvoke.QueryDisplayConfig(aktive, ref anzahlPfade, pfade, ref anzahlModi, modi);
            if (fehler == WIN32_ERROR.ERROR_INSUFFICIENT_BUFFER) continue; // dazwischen wurde ein Monitor eingesteckt
            if (fehler != WIN32_ERROR.ERROR_SUCCESS) return namen;
            foreach (var p in pfade.AsSpan(0, (int)anzahlPfade))
            {
                var quelle = new DISPLAYCONFIG_SOURCE_DEVICE_NAME();
                quelle.header = new()
                {
                    type = DISPLAYCONFIG_DEVICE_INFO_TYPE.DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME,
                    size = (uint)sizeof(DISPLAYCONFIG_SOURCE_DEVICE_NAME), adapterId = p.sourceInfo.adapterId, id = p.sourceInfo.id,
                };
                var ziel = new DISPLAYCONFIG_TARGET_DEVICE_NAME();
                ziel.header = new()
                {
                    type = DISPLAYCONFIG_DEVICE_INFO_TYPE.DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME,
                    size = (uint)sizeof(DISPLAYCONFIG_TARGET_DEVICE_NAME), adapterId = p.targetInfo.adapterId, id = p.targetInfo.id,
                };
                if (PInvoke.DisplayConfigGetDeviceInfo(&quelle.header) != 0 || PInvoke.DisplayConfigGetDeviceInfo(&ziel.header) != 0) continue;
                var pfad = ziel.monitorDevicePath.ToString();
                if (pfad == "") continue;
                var name = ziel.monitorFriendlyDeviceName.ToString().Trim();
                // Eingebaute Bildschirme melden meist keinen Namen
                if (name == "" && ziel.outputTechnology is DISPLAYCONFIG_VIDEO_OUTPUT_TECHNOLOGY.DISPLAYCONFIG_OUTPUT_TECHNOLOGY_INTERNAL
                        or DISPLAYCONFIG_VIDEO_OUTPUT_TECHNOLOGY.DISPLAYCONFIG_OUTPUT_TECHNOLOGY_DISPLAYPORT_EMBEDDED
                        or DISPLAYCONFIG_VIDEO_OUTPUT_TECHNOLOGY.DISPLAYCONFIG_OUTPUT_TECHNOLOGY_LVDS)
                    name = L("Integrierter Bildschirm", "Built-in display");
                // Bei gespiegelten Bildschirmen zählt der erste
                namen.TryAdd(quelle.viewGdiDeviceName.ToString(), (pfad, name));
            }
            return namen;
        }
        return namen;
    }

    private static string Geraetepfad(string geraet)
    {
        var monitor = new DISPLAY_DEVICEW { cb = (uint)sizeof(DISPLAY_DEVICEW) };
        return PInvoke.EnumDisplayDevices(geraet, 0, ref monitor, PInvoke.EDD_GET_DEVICE_INTERFACE_NAME) && monitor.DeviceID.ToString() is { Length: > 0 } id
            ? id : geraet;
    }

    // MARK: Fenster

    public IReadOnlyList<Fenster> Fensterliste()
    {
        var liste = new List<Fenster>();
        foreach (var (fenster, versteckt) in AlleFenster())
            if (Lesen(fenster, versteckt) is { } f) liste.Add(f);
        return liste;
    }

    /// <summary>Oberste Fenster in Z-Reihenfolge. EnumWindows lässt Fenster der Oberfläche in höheren Ebenen aus
    /// (Startmenü, je nach Version auch Alt+Tab). Was nur FindWindowEx findet, liegt über allem und kommt darum zuerst.</summary>
    private static List<(HWND Fenster, bool Versteckt)> AlleFenster()
    {
        var sichtbare = new List<HWND>(512);
        var griff = GCHandle.Alloc(sichtbare);
        try
        {
            if (!PInvoke.EnumWindows(&FensterSammeln, new LPARAM(GCHandle.ToIntPtr(griff))))
                throw new Win32Exception(Marshal.GetLastPInvokeError(), "Fensterliste nicht lesbar");
        }
        finally { griff.Free(); }

        var bekannt = sichtbare.ToHashSet();
        var alle = new List<(HWND, bool)>();
        for (var versuch = 0; versuch < 3; versuch++)
        {
            alle.Clear();
            var gesehen = new HashSet<HWND>();
            HWND f = default;
            // Ändert sich die Reihenfolge unterwegs, darf das nicht im Kreis laufen
            while (!(f = PInvoke.FindWindowEx(PInvoke.GetDesktopWindow(), f, null, null)).IsNull && gesehen.Add(f))
                if (!bekannt.Contains(f)) alle.Add((f, true));
            // Verschwindet das Fenster, von dem aus gesucht wird, bricht die Suche ab: nochmals von vorne
            if (!f.IsNull || Marshal.GetLastPInvokeError() != (int)WIN32_ERROR.ERROR_INVALID_WINDOW_HANDLE) break;
        }
        alle.AddRange(sichtbare.Select(f => (f, false)));
        return alle;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static BOOL FensterSammeln(HWND fenster, LPARAM ziel)
    {
        ((List<HWND>)GCHandle.FromIntPtr(ziel).Target!).Add(fenster);
        return true;
    }

    /// <summary>null, wenn das Fenster nicht zu sehen ist.</summary>
    private Fenster? Lesen(HWND f, bool versteckt)
    {
        if (!PInvoke.IsWindowVisible(f)) return null;
        if (PInvoke.IsIconic(f)) return OhneBild(f);
        // Getarnt: angehaltene Apps, Fenster auf anderen virtuellen Desktops
        uint getarnt = 0;
        if (PInvoke.DwmGetWindowAttribute(f, DWMWINDOWATTRIBUTE.DWMWA_CLOAKED, &getarnt, sizeof(uint)).Succeeded && getarnt != 0) return OhneBild(f);
        RECT r;
        if (PInvoke.DwmGetWindowAttribute(f, DWMWINDOWATTRIBUTE.DWMWA_EXTENDED_FRAME_BOUNDS, &r, (uint)sizeof(RECT)).Failed
            && !PInvoke.GetWindowRect(f, &r)) return null;
        var rahmen = Rechteck(r);
        if (rahmen.Breite <= 0 || rahmen.Hoehe <= 0) return null;

        Span<char> puffer = stackalloc char[512];
        var klasse = puffer[..Math.Max(0, PInvoke.GetClassName(f, puffer))].ToString();
        // Liest den Titel aus dem Kern, ohne die App zu fragen
        var titel = puffer[..Math.Max(0, PInvoke.InternalGetWindowText(f, puffer))].ToString();
        var (programm, appName) = ProgrammVon(f);

        if (programm == "explorer.exe" && !VorschauKlassen.Contains(klasse) && !ExplorerKlassen.Contains(klasse)) (programm, appName) = (null, "Windows");

        var gross = rahmen is { Breite: >= 40, Hoehe: >= 40 };
        var stil = (WINDOW_EX_STYLE)PInvoke.GetWindowLong(f, WINDOW_LONG_PTR_INDEX.GWL_EXSTYLE);
        const WINDOW_EX_STYLE nebenbei = WINDOW_EX_STYLE.WS_EX_TOOLWINDOW | WINDOW_EX_STYLE.WS_EX_NOACTIVATE | WINDOW_EX_STYLE.WS_EX_TRANSPARENT;
        var vorschau = gross && programm == "explorer.exe" && VorschauKlassen.Contains(klasse);
        var normal = gross && !vorschau && !versteckt && (stil & nebenbei) == 0 && !NieNormal.Contains(klasse) && !Durchsichtig(f, stil);
        return new((nint)f.Value, programm, appName, titel != "" ? titel : null, rahmen, normal, vorschau, klasse is "Shell_TrayWnd" or "Shell_SecondaryTrayWnd",
                   normal && Dicht(f, stil, klasse));
    }

    /// <summary>Scheint durch dieses Fenster sicher nichts durch? Im Zweifel nein, dann wird mehr geschwärzt. Nicht erkennbar ist Glas,
    /// das eine App mit älteren DWM-Aufrufen selbst zeichnet.</summary>
    private static bool Dicht(HWND f, WINDOW_EX_STYLE stil, string klasse)
    {
        // Fenster ohne eigenes Bild setzt die App aus durchscheinenden Schichten zusammen: Store-Apps, Windows Terminal
        if ((stil & (WINDOW_EX_STYLE.WS_EX_LAYERED | WINDOW_EX_STYLE.WS_EX_NOREDIRECTIONBITMAP)) != 0) return false;
        if (klasse is "ApplicationFrameWindow" or "CASCADIA_HOSTING_WINDOW_CLASS") return false;
        // Ausgeschnittene Form
        RECT form;
        if (PInvoke.GetWindowRgnBox(f, &form) != GDI_REGION_TYPE.RGN_ERROR) return false;
        // Acryl zeigt verschwommen, was dahinter liegt. Vor Windows 11 22H2 gibt es die Abfrage nicht
        DWM_SYSTEMBACKDROP_TYPE grund;
        return PInvoke.DwmGetWindowAttribute(f, DWMWINDOWATTRIBUTE.DWMWA_SYSTEMBACKDROP_TYPE, &grund, sizeof(DWM_SYSTEMBACKDROP_TYPE)).Failed
               || grund != DWM_SYSTEMBACKDROP_TYPE.DWMSBT_TRANSIENTWINDOW;
    }

    /// <summary>Minimiert oder auf einem anderen Desktop: Zählt nur dafür, ob das Programm private Fenster hat.</summary>
    private Fenster? OhneBild(HWND f)
    {
        Span<char> puffer = stackalloc char[512];
        var titel = puffer[..Math.Max(0, PInvoke.InternalGetWindowText(f, puffer))].ToString();
        if (titel == "") return null;
        var (programm, appName) = ProgrammVon(f);
        return programm is null ? null : new((nint)f.Value, programm, appName, titel, default, false);
    }

    private static bool Durchsichtig(HWND f, WINDOW_EX_STYLE stil)
    {
        if ((stil & WINDOW_EX_STYLE.WS_EX_LAYERED) == 0) return false;
        byte alpha;
        LAYERED_WINDOW_ATTRIBUTES_FLAGS arten;
        return PInvoke.GetLayeredWindowAttributes(f, null, &alpha, &arten) && (arten & LAYERED_WINDOW_ATTRIBUTES_FLAGS.LWA_ALPHA) != 0 && alpha == 0;
    }

    // MARK: Programme

    private (string? Programm, string? AppName) ProgrammVon(HWND f)
    {
        uint pid = 0;
        PInvoke.GetWindowThreadProcessId(f, &pid);
        var p = Programm(pid);
        if (p.Programm != "applicationframehost.exe") return p;
        // Store-Apps stecken in einem fremden Rahmen, das Kindfenster gehört der App selbst
        HWND kind = default;
        for (var i = 0; i < 20 && !(kind = PInvoke.FindWindowEx(f, kind, "Windows.UI.Core.CoreWindow", null)).IsNull; i++)
        {
            uint kindPid = 0;
            PInvoke.GetWindowThreadProcessId(kind, &kindPid);
            if (kindPid != 0 && kindPid != pid) return Programm(kindPid);
        }
        return (null, null);
    }

    private (string? Programm, string? AppName) Programm(uint pid)
    {
        if (pid == 0) return (null, null);
        var prozess = PInvoke.OpenProcess(PROCESS_ACCESS_RIGHTS.PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
        if (prozess.IsNull) return (null, null);
        try
        {
            // Windows vergibt PIDs neu, erst zusammen mit der Startzeit sind sie eindeutig
            long start, ende, kern, benutzer;
            if (!PInvoke.GetProcessTimes(prozess, (System.Runtime.InteropServices.ComTypes.FILETIME*)&start, (System.Runtime.InteropServices.ComTypes.FILETIME*)&ende,
                                         (System.Runtime.InteropServices.ComTypes.FILETIME*)&kern, (System.Runtime.InteropServices.ComTypes.FILETIME*)&benutzer))
                return (null, null);
            lock (sperre)
                if (programme.TryGetValue(pid, out var bekannt) && bekannt.Start == start) return (bekannt.Programm, bekannt.AppName);

            var puffer = new char[32768];
            var laenge = (uint)puffer.Length;
            if (!PInvoke.QueryFullProcessImageName(prozess, PROCESS_NAME_FORMAT.PROCESS_NAME_WIN32, puffer, ref laenge) || laenge == 0) return (null, null);
            var pfad = new string(puffer, 0, (int)laenge);
            var programm = Path.GetFileName(pfad).ToLowerInvariant();
            var appName = AppName(pfad);
            lock (sperre)
            {
                if (programme.Count > 500) programme.Clear();
                programme[pid] = (start, programm, appName);
            }
            return (programm, appName);
        }
        finally { PInvoke.CloseHandle(prozess); }
    }

    private static string AppName(string pfad)
    {
        string? beschreibung = null;
        try { beschreibung = FileVersionInfo.GetVersionInfo(pfad).FileDescription?.Trim(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return string.IsNullOrEmpty(beschreibung) ? Path.GetFileNameWithoutExtension(pfad) : beschreibung;
    }

    // MARK: Zustand

    public bool Gesperrt()
    {
        // Sicherer Desktop: Benutzerkontensteuerung, Anmeldung, Strg+Alt+Entf
        var desktop = PInvoke.OpenInputDesktop(default, false, DESKTOP_ACCESS_FLAGS.DESKTOP_READOBJECTS);
        if (desktop.IsNull) return true;
        try
        {
            var name = stackalloc char[64];
            uint laenge;
            if (!PInvoke.GetUserObjectInformation(new HANDLE(desktop.Value), USER_OBJECT_INFORMATION_INDEX.UOI_NAME, name, 64 * sizeof(char), &laenge)
                || !new string(name).Equals("Default", StringComparison.OrdinalIgnoreCase)) return true;
        }
        finally { PInvoke.CloseDesktop(desktop); }

        // Sperrbildschirm und Benutzerwechsel
        PWSTR daten = default;
        uint bytes = 0;
        if (!PInvoke.WTSQuerySessionInformation(default, PInvoke.WTS_CURRENT_SESSION, WTS_INFO_CLASS.WTSSessionInfoEx, &daten, &bytes)) return true;
        try
        {
            if (bytes < sizeof(WTSINFOEXW)) return true;
            var info = (WTSINFOEXW*)daten.Value;
            if (info->Level != 1) return true;
            var sitzung = info->Data.WTSInfoExLevel1;
            return sitzung.SessionState != WTS_CONNECTSTATE_CLASS.WTSActive || (uint)sitzung.SessionFlags != PInvoke.WTS_SESSIONSTATE_UNLOCK;
        }
        finally { PInvoke.WTSFreeMemory(daten.Value); }
    }

    public bool Bildschirmschoner()
    {
        BOOL laeuft = false;
        return PInvoke.SystemParametersInfo(SYSTEM_PARAMETERS_INFO_ACTION.SPI_GETSCREENSAVERRUNNING, 0, &laeuft, default) && laeuft;
    }

    public bool AufAkku() => PInvoke.GetSystemPowerStatus(out var s) && s.ACLineStatus == 0;

    private static Rechteck Rechteck(RECT r) => new(r.left, r.top, r.right - r.left, r.bottom - r.top);
}
