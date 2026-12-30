// Kleinteile.cs – Autostart und Ort der Installation
// Kontext: Benutzerkontext. Schreibt nur unter HKCU, braucht keine Administratorrechte.

using Microsoft.Win32;

namespace Chronos.Windows;

public static class Autostart
{
    private const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run", Name = "Chronos";
    /// <summary>Hier merkt sich Windows, was der Benutzer im Task-Manager oder in den Einstellungen abgeschaltet hat.</summary>
    private const string Freigabe = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";

    /// <param name="befehl">Ganze Befehlszeile, Pfade mit Leerzeichen in Anführungszeichen.</param>
    public static void Ein(string befehl)
    {
        using var run = Registry.CurrentUser.CreateSubKey(Run);
        run.SetValue(Name, befehl);
        // Wer hier einschaltet, will es: Die Abschaltung aus dem Task-Manager aufheben
        FreigabeLoeschen();
    }

    public static void Aus()
    {
        using var run = Registry.CurrentUser.OpenSubKey(Run, writable: true);
        run?.DeleteValue(Name, throwOnMissingValue: false);
        FreigabeLoeschen();
    }

    public static bool IstEin
    {
        get
        {
            using var run = Registry.CurrentUser.OpenSubKey(Run);
            if (run?.GetValue(Name) is not string) return false;
            using var freigabe = Registry.CurrentUser.OpenSubKey(Freigabe);
            // Erstes Byte ungerade = abgeschaltet
            return freigabe?.GetValue(Name) is not byte[] { Length: > 0 } b || (b[0] & 1) == 0;
        }
    }

    /// <summary>Nach einem Wechsel zwischen den Installationsarten zeigt der Eintrag noch auf das alte Programm.</summary>
    public static void Nachfuehren(string befehl)
    {
        using var run = Registry.CurrentUser.OpenSubKey(Run, writable: true);
        if (run?.GetValue(Name) is string alt && alt != befehl) run.SetValue(Name, befehl);
    }

    private static void FreigabeLoeschen()
    {
        using var freigabe = Registry.CurrentUser.OpenSubKey(Freigabe, writable: true);
        freigabe?.DeleteValue(Name, throwOnMissingValue: false);
    }
}

/// <summary>Wo Chronos installiert ist. Davon hängt ab, wer es aktualisiert.</summary>
public enum Einbau { Person, Geraet, Entwicklung }

public static class Installation
{
    private static string Unter(Environment.SpecialFolder o, string rest) => Path.Combine(Environment.GetFolderPath(o), rest);
    /// <summary>Ziele von setup.iss.</summary>
    private static readonly string Person = Unter(Environment.SpecialFolder.LocalApplicationData, @"Programs\Chronos"), Geraet = Unter(Environment.SpecialFolder.ProgramFiles, "Chronos");

    public static Einbau Art
    {
        get
        {
            var hier = Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory);
            return hier.Equals(Person, StringComparison.OrdinalIgnoreCase) ? Einbau.Person : hier.Equals(Geraet, StringComparison.OrdinalIgnoreCase) ? Einbau.Geraet : Einbau.Entwicklung;
        }
    }

    /// <summary>Die Installation für das ganze Gerät hat Vorrang. Ihr Programm, falls dieses hier nur die eigene Kopie einer Person ist.</summary>
    public static string? Vorrang => Art == Einbau.Person && Path.Combine(Geraet, "Chronos.exe") is var p && File.Exists(p) ? p : null;
}
