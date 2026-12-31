// Ablage.cs – Pfade des Datenordners
// Kontext: Benutzerkontext. Standard %LOCALAPPDATA%\Chronos, mit CHRONOS_DIR überschreibbar (Tests).
// Der Ordner liegt im Benutzerprofil und ist damit nur für den Benutzer, SYSTEM und Administratoren lesbar.

namespace Chronos.Kern;

public sealed class Ablage(string ordner)
{
    public string Ordner { get; } = Path.GetFullPath(ordner);

    public static Ablage Standard() => new(Environment.GetEnvironmentVariable("CHRONOS_DIR") is { Length: > 0 } eigen
        ? eigen
        : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Chronos"));

    public string Datenbank => Path.Combine(Ordner, "index.db");
    public string VideoOrdner => Path.Combine(Ordner, "video");
    public string Einstellungen => Path.Combine(Ordner, "einstellungen.json");
    /// <summary>Einstellungen der KI, ohne API-Schlüssel (Anmeldeinformationsverwaltung).</summary>
    public string Ki => Path.Combine(Ordner, "ki.json");
    /// <summary>Einstellungen der Oberfläche (Sprache, Design, Tastenkürzel).</summary>
    public string Oberflaeche => Path.Combine(Ordner, "oberflaeche.json");
    public string Zustand => Path.Combine(Ordner, "zustand.json");
    public string Pause => Path.Combine(Ordner, "pause-bis");
    public string Messprotokoll => Path.Combine(Ordner, "messung.jsonl");
    public string Sperre => Path.Combine(Ordner, "aufnahme.lock");
    public string Auftraege => Path.Combine(Ordner, "auftraege");
    /// <summary>Lesezeichen der Zeitleiste und ihre Schreibsperre (Lesezeichen.cs).</summary>
    public string Lesezeichen => Path.Combine(Ordner, "lesezeichen.json");
    public string LesezeichenSperre => Path.Combine(Ordner, "lesezeichen.lock");
    public string RetentionZuletzt => Path.Combine(Ordner, "retention-zuletzt");
    /// <summary>Freie Bytes auf dem Laufwerk. Die Tests setzen etwas anderes ein.</summary>
    internal Func<long>? FreiFuerTests { get; set; }
    public long FreierPlatz()
    {
        if (FreiFuerTests is { } f) return f();
        try { return new DriveInfo(Path.GetPathRoot(Path.GetFullPath(Ordner))!).AvailableFreeSpace; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException) { return long.MaxValue / 4; }
    }

    public string Protokoll => Path.Combine(Ordner, "aufnahme.log");
    /// <summary>Für kurzlebige Dateien wie das Probevideo.</summary>
    public string Temp => Path.Combine(Ordner, "temp");

    /// <summary>Absoluter Pfad zu einem Segmentpfad aus der Datenbank (dort immer mit /).</summary>
    public string Absolut(string relativ) => Path.Combine(Ordner, relativ.Replace('/', Path.DirectorySeparatorChar));

    /// <summary>Liegt ein Segmentpfad aus der Datenbank sicher unter video/? Vor dem Löschen prüfen.</summary>
    public static bool SegmentPfadSicher(string relativ) =>
        relativ.StartsWith("video/", StringComparison.Ordinal) && !relativ.Contains('\\') && !relativ.Contains(':')
        && relativ.Split('/').All(t => t.Length > 0 && t is not "." and not "..");

    public void Anlegen()
    {
        Directory.CreateDirectory(Ordner);
        Directory.CreateDirectory(VideoOrdner);
    }
}

/// <summary>Protokoll der Aufnahme. Nie Fenstertitel oder erkannten Text hineinschreiben.</summary>
public static class Log
{
    private static readonly Lock Schloss = new();
    public static string? Datei { get; set; }
    public static bool AufKonsole { get; set; }

    public static void Schreiben(string text)
    {
        lock (Schloss)
        {
            if (AufKonsole) Console.Error.WriteLine($"[{DateTime.Now:HH:mm:ss}] {text}");
            if (Datei is null) return;
            try
            {
                if (Kern.Datei.Groesse(Datei) > 5_000_000) File.Move(Datei, Datei + ".alt", overwrite: true);
                File.AppendAllText(Datei, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {text}{Environment.NewLine}");
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
    }
}

/// <summary>Verhindert zwei Aufnahmen gleichzeitig. Das Betriebssystem gibt die Datei beim Prozessende frei, auch nach einem Absturz.</summary>
public sealed class Sperre : IDisposable
{
    private readonly FileStream datei;
    private Sperre(FileStream d) => datei = d;

    /// <summary>null = ein anderer Prozess hält sie. Mehrere Versuche, weil Gehalten() die Datei kurz öffnet.</summary>
    public static Sperre? Versuchen(string pfad)
    {
        for (var i = 0; i < 5; i++)
        {
            try { return new Sperre(new FileStream(pfad, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None)); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Thread.Sleep(50); }
        }
        return null;
    }

    public static bool Gehalten(string pfad)
    {
        if (!File.Exists(pfad)) return false;
        try { using var f = new FileStream(pfad, FileMode.Open, FileAccess.Read, FileShare.ReadWrite); return false; }
        catch (FileNotFoundException) { return false; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return true; }
    }

    public void Dispose() => datei.Dispose();
}
