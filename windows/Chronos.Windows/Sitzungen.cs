// Sitzungen.cs – Signale und Prozesse, auch über Sitzungen hinweg
// Kontext: Benutzer oder SYSTEM. Das Setup läuft bei zentraler Verteilung als SYSTEM in Sitzung 0, Chronos beim Benutzer in einer anderen.
// Fensternachrichten und der Restart Manager kommen dort nicht hin, benannte Ereignisse unter Global\ schon.

using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using Chronos.Kern;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.System.RemoteDesktop;
using Windows.Win32.System.Threading;

namespace Chronos.Windows;

/// <summary>Ein Ereignis pro Sitzung. Setzen dürfen es der Benutzer selbst, Administratoren und SYSTEM.</summary>
public sealed class Signal(string name)
{
    public static readonly Signal OberflaecheBeenden = new("Chronos-Beenden"), AufnahmeStoppen = new("ChronosAufnahme-Stopp");
    private static readonly int Eigene = Sitzungen.Eigene;

    private string Name(int sitzung) => $@"Global\{name}-{sitzung}";

    public EventWaitHandle Anlegen(EventResetMode art)
    {
        var rechte = new EventWaitHandleSecurity();
        using var ich = WindowsIdentity.GetCurrent();
        SecurityIdentifier[] erlaubt = [ich.User!, new(WellKnownSidType.LocalSystemSid, null), new(WellKnownSidType.BuiltinAdministratorsSid, null)];
        foreach (var wer in erlaubt)
            rechte.AddAccessRule(new(wer, EventWaitHandleRights.FullControl, AccessControlType.Allow));
        EventWaitHandle e;
        bool neu;
        try { e = EventWaitHandleAcl.Create(false, art, Name(Eigene), out neu, rechte); }
        catch (UnauthorizedAccessException) { return Fremd(art); }   // gibt es schon und sperrt uns aus
        if (neu) return e;
        // Gab es das Ereignis schon, gelten unsere Rechte nicht. Unter Global\ kann jeder Benutzer des PCs es vorher
        // anlegen und danach setzen, also Aufnahme oder Oberfläche eines anderen beenden. Nur übernehmen, wenn es
        // vom Benutzer selbst, von SYSTEM oder von Administratoren stammt. Sonst ein eigenes, unbenanntes Ereignis:
        // Chronos läuft, ist aber von aussen nur noch über das Beenden des Prozesses zu stoppen.
        try
        {
            var besitzer = e.GetAccessControl().GetOwner(typeof(SecurityIdentifier));
            if (besitzer is SecurityIdentifier s && erlaubt.Contains(s)) return e;
        }
        catch (Exception x) when (x is UnauthorizedAccessException or InvalidOperationException) { }
        e.Dispose();
        return Fremd(art);
    }

    private EventWaitHandle Fremd(EventResetMode art)
    {
        Log.Schreiben($@"Ereignis Global\{name}-{Eigene} gehört einem anderen Benutzer und wird nicht verwendet.");
        return new EventWaitHandle(false, art);
    }

    /// <summary>false, wenn dort niemand wartet.</summary>
    public bool Setzen(int? sitzung = null)
    {
        try
        {
            if (!EventWaitHandle.TryOpenExisting(Name(sitzung ?? Eigene), out var e)) return false;
            using (e) return e.Set();
        }
        catch (UnauthorizedAccessException) { return false; }
    }
}

public static unsafe class Sitzungen
{
    private const string Oberflaeche = "Chronos", Aufnahme = "ChronosAufnahme";
    public static int Eigene { get; } = Process.GetCurrentProcess().SessionId;
    public static bool IstSystem { get { using var ich = WindowsIdentity.GetCurrent(); return ich.IsSystem; } }

    /// <summary>Beendet Oberfläche und Aufnahme, offene Videos werden abgeschlossen. Was hängt, wird abgebrochen.</summary>
    /// <param name="alle">In allen Sitzungen, aber nur Programme aus diesem Ordner. Sonst alles in der eigenen Sitzung.</param>
    public static bool Beenden(bool alle)
    {
        // Die Oberfläche zuerst, sonst startet sie die Aufnahme gleich wieder
        return Stufe(Oberflaeche, Signal.OberflaecheBeenden, 10, alle) & Stufe(Aufnahme, Signal.AufnahmeStoppen, 30, alle);
    }

    private static bool Stufe(string name, Signal signal, int sekunden, bool alle)
    {
        for (var i = 0; i < sekunden * 4; i++)
        {
            var offen = Prozesse(name, alle);
            if (offen.Count == 0) return true;
            // Immer wieder: Ein gerade startender Prozess hört noch nicht zu
            if (i % 4 == 0) foreach (var s in offen.Select(p => p.SessionId).Distinct()) signal.Setzen(s);
            Thread.Sleep(250);
        }
        foreach (var p in Prozesse(name, alle))
            try { p.Kill(); p.WaitForExit(5000); } catch (Exception e) when (e is Win32Exception or InvalidOperationException) { }
        return Prozesse(name, alle).Count == 0;
    }

    private static List<Process> Prozesse(string name, bool alle) =>
        [.. Process.GetProcessesByName(name).Where(p => p.Id != Environment.ProcessId && (alle ? AusDiesemOrdner(p) : p.SessionId == Eigene))];

    private static bool AusDiesemOrdner(Process p)
    {
        try { return p.MainModule?.FileName.StartsWith(AppContext.BaseDirectory, StringComparison.OrdinalIgnoreCase) == true; }
        catch (Exception e) when (e is Win32Exception or InvalidOperationException) { return false; } // inzwischen beendet
    }

    /// <summary>Startet das Symbol bei jedem angemeldeten Benutzer, mit dessen Rechten. Nur als SYSTEM. Liefert die Anzahl.</summary>
    public static int UeberallStarten()
    {
        if (!PInvoke.WTSEnumerateSessions(default, 0, 1, out var sitzungen, out var anzahl)) throw new Win32Exception(Marshal.GetLastPInvokeError());
        var gestartet = 0;
        try
        {
            for (var i = 0; i < anzahl; i++)
            {
                // Auch getrennte: Wer den Benutzer wechselt, bleibt angemeldet
                if (sitzungen[i].State is not (WTS_CONNECTSTATE_CLASS.WTSActive or WTS_CONNECTSTATE_CLASS.WTSDisconnected)) continue;
                HANDLE benutzer = default;
                if (!PInvoke.WTSQueryUserToken(sitzungen[i].SessionId, &benutzer)) continue; // niemand angemeldet
                try { Starten(benutzer); gestartet++; }
                catch (Win32Exception e) { Log.Schreiben($"Start in Sitzung {sitzungen[i].SessionId}: {e.Message}"); }
                finally { PInvoke.CloseHandle(benutzer); }
            }
        }
        finally { PInvoke.WTSFreeMemory(sitzungen); }
        return gestartet;
    }

    private static void Starten(HANDLE benutzer)
    {
        void* umgebung;
        if (!PInvoke.CreateEnvironmentBlock(&umgebung, benutzer, false)) throw new Win32Exception(Marshal.GetLastPInvokeError());
        try
        {
            // Windows schreibt in diesen Puffer
            var zeile = $"\"{Path.Combine(AppContext.BaseDirectory, Oberflaeche + ".exe")}\" --hintergrund\0".ToCharArray();
            fixed (char* z = zeile, tisch = @"winsta0\default", ordner = AppContext.BaseDirectory)
            {
                var start = new STARTUPINFOW { cb = (uint)sizeof(STARTUPINFOW), lpDesktop = tisch };
                PROCESS_INFORMATION prozess;
                if (!PInvoke.CreateProcessAsUser(benutzer, null, z, null, null, false, PROCESS_CREATION_FLAGS.CREATE_UNICODE_ENVIRONMENT, umgebung, ordner, &start, &prozess))
                    throw new Win32Exception(Marshal.GetLastPInvokeError());
                PInvoke.CloseHandle(prozess.hThread);
                PInvoke.CloseHandle(prozess.hProcess);
            }
        }
        finally { PInvoke.DestroyEnvironmentBlock(umgebung); }
    }
}
