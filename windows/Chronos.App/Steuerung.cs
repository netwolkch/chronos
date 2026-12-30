// Steuerung.cs – startet, überwacht und beendet den Aufnahmeprozess
// Kontext: Benutzerkontext, UI-Thread. Die Aufnahme ist ein eigener Prozess (ChronosAufnahme.exe). Sie läuft weiter, wenn die
// Oberfläche abstürzt, und umgekehrt.

using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using Chronos.Kern;
using Chronos.Windows;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public static class Steuerung
{
    private const string Programm = "ChronosAufnahme";
    private static readonly List<DateTime> Starts = [];
    private static Process? gestartet;

    public static bool Erwartet => Daten.Oberflaeche is { Zugestimmt: true, AufnahmeAn: true };
    public static bool Laeuft => Sperre.Gehalten(Daten.Ablage.Sperre);
    /// <summary>Auch ein eben gestarteter Prozess zählt, der die Sperre noch nicht hält.</summary>
    private static bool LaeuftOderStartet => Laeuft || gestartet is { HasExited: false };
    /// <summary>Weshalb der letzte Start nicht ging.</summary>
    public static string? Fehler { get; private set; }

    public static void Einschalten()
    {
        Daten.Oberflaeche.Zugestimmt = Daten.Oberflaeche.AufnahmeAn = true;
        Daten.Oberflaeche.Speichern();
        Starts.Clear();
        Starten();
    }

    public static async Task Ausschalten()
    {
        Daten.Oberflaeche.AufnahmeAn = false;
        // Auch wenn sich das nicht speichern lässt, hört die Aufnahme jetzt auf
        try { Daten.Oberflaeche.Speichern(); } finally { await Beenden(); }
    }

    public static async Task NeuStarten()
    {
        if (!await Beenden()) return;
        Starts.Clear();
        Starten();
    }

    /// <summary>Alle paar Sekunden: startet die Aufnahme neu, wenn sie abgestürzt ist. Nach drei Versuchen in fünf Minuten ist Schluss,
    /// dann zeigt das Symbol die Warnung.</summary>
    public static void Ueberwachen()
    {
        if (!Erwartet || Laeuft) return;
        Starts.RemoveAll(s => DateTime.UtcNow - s > TimeSpan.FromMinutes(5));
        // Der letzte Start braucht einen Moment, bis er die Sperre hält
        if (Starts.Count >= 3 || (Starts.Count > 0 && DateTime.UtcNow - Starts[^1] < TimeSpan.FromSeconds(10))) return;
        Starten();
    }

    private static void Starten()
    {
        if (!Erwartet || Laeuft) return;
        Starts.Add(DateTime.UtcNow);
        try
        {
            gestartet?.Dispose();
            gestartet = Process.Start(new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory, Programm + ".exe"), "aufnahme")
            {
                UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = AppContext.BaseDirectory,
            });
            Fehler = null;
        }
        catch (Win32Exception e) { Fehler = L($"Die Aufnahme startet nicht: {e.Message}", $"The recorder does not start: {e.Message}"); }
    }

    /// <summary>Wartet, bis offene Videos geschlossen sind. Hängt die Aufnahme, wird sie nach 30 s abgebrochen. false = läuft immer noch.</summary>
    public static async Task<bool> Beenden()
    {
        for (var i = 0; i < 120 && LaeuftOderStartet; i++)
        {
            if (i % 4 == 0) Signal.AufnahmeStoppen.Setzen();
            await Task.Delay(250);
        }
        if (LaeuftOderStartet)
        {
            var pid = Zustand.Lesen(Daten.Ablage)?.Pid;
            foreach (var p in Prozesse().Where(p => p.Id == pid || p.Id == gestartet?.Id))
                try { p.Kill(); p.WaitForExit(5000); } catch (Exception e) when (e is Win32Exception or InvalidOperationException) { }
        }
        var ok = !LaeuftOderStartet;
        Fehler = ok ? null : L("Die Aufnahme lässt sich nicht beenden. Bitte ab- und wieder anmelden.", "The recorder cannot be stopped. Please sign out and in again.");
        return ok;
    }

    private static List<Process> Prozesse()
    {
        using var ich = Process.GetCurrentProcess();
        return [.. Process.GetProcessesByName(Programm).Where(p => p.SessionId == ich.SessionId)];
    }
}
