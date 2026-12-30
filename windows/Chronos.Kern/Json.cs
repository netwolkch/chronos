// Json.cs – JSON-Format und sicheres Lesen und Schreiben kleiner Dateien
// Kontext: Benutzerkontext. Aufnahme und Oberfläche greifen gleichzeitig auf dieselben Dateien zu. Windows verweigert das
// Ersetzen, solange ein anderer Prozess liest: darum mit voller Freigabe öffnen und bei Bedarf kurz wiederholen.

using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Chronos.Kern;

public static class Json
{
    public static readonly JsonSerializerOptions Kompakt = Optionen(false), Lesbar = Optionen(true);

    private static JsonSerializerOptions Optionen(bool eingerueckt) => new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        WriteIndented = eingerueckt,
        Converters = { new JsonStringEnumConverter(JsonNamingPolicy.CamelCase) },
    };

    public static void Schreiben<T>(string pfad, T wert, JsonSerializerOptions? o = null) =>
        Datei.Schreiben(pfad, JsonSerializer.Serialize(wert, o ?? Lesbar));

    /// <summary>null, wenn die Datei fehlt oder nicht lesbar ist.</summary>
    public static T? LesenOderNull<T>(string pfad) where T : class
    {
        try { return Datei.LesenOderNull(pfad) is { } t ? JsonSerializer.Deserialize<T>(t, Kompakt) : null; }
        catch (JsonException) { return null; }
    }

    /// <summary>Für Einstellungen, die später zurückgeschrieben werden: Eine vorhandene, aber unlesbare Datei bleibt daneben als
    /// „.defekt“ erhalten, sonst überschriebe die nächste Änderung sie mit Standardwerten.</summary>
    public static T? LesenOderSichern<T>(string pfad) where T : class
    {
        for (var versuch = 0; versuch < 5 && File.Exists(pfad); versuch++, Thread.Sleep(50))
            if (LesenOderNull<T>(pfad) is { } wert) return wert;
        if (!File.Exists(pfad)) return null;
        try { File.Copy(pfad, pfad + ".defekt", overwrite: true); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Schreiben($"{Path.GetFileName(pfad)} ist nicht lesbar: {e.Message}"); }
        return null;
    }
}

public static class Datei
{
    /// <summary>Schreibt erst daneben und ersetzt dann, damit niemand eine halbe Datei liest.</summary>
    public static void Schreiben(string pfad, string text)
    {
        var neu = $"{pfad}.{Environment.ProcessId}.{Environment.CurrentManagedThreadId}.neu";
        File.WriteAllText(neu, text, new UTF8Encoding(false));
        for (var versuch = 1; ; versuch++)
        {
            try { File.Move(neu, pfad, overwrite: true); return; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                if (versuch == 10) { File.Delete(neu); throw; }
                Thread.Sleep(20);
            }
        }
    }

    public static string? LesenOderNull(string pfad)
    {
        try
        {
            using var s = new FileStream(pfad, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var r = new StreamReader(s, Encoding.UTF8);
            return r.ReadToEnd();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    public static bool LoeschenVersuchen(string pfad)
    {
        try { File.Delete(pfad); return true; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }

    public static long Groesse(string pfad)
    {
        try { return new FileInfo(pfad).Length; } catch (IOException) { return 0; }
    }

    public static long OrdnerGroesse(string ordner)
    {
        if (!Directory.Exists(ordner)) return 0;
        try { return new DirectoryInfo(ordner).EnumerateFiles("*", SearchOption.AllDirectories).Sum(f => f.Length); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return 0; }
    }
}

/// <summary>Zeiten sind überall Sekunden seit 1970 (UTC), wie in der Datenbank.</summary>
public static class Zeit
{
    public static double Jetzt => Von(DateTimeOffset.UtcNow);
    public static double Von(DateTimeOffset d) => (d - DateTimeOffset.UnixEpoch).TotalSeconds;
    /// <summary>Lokale Uhrzeit als Unix-Zeit, auch wenn es sie wegen der Zeitumstellung nicht gibt.</summary>
    public static double VonLokal(DateTime d, TimeZoneInfo? zone = null)
    {
        zone ??= TimeZoneInfo.Local;
        d = DateTime.SpecifyKind(d, DateTimeKind.Unspecified);
        while (zone.IsInvalidTime(d)) d = d.AddMinutes(30);
        return Von(new DateTimeOffset(d, zone.GetUtcOffset(d)));
    }
    public static DateTime Lokal(double t, TimeZoneInfo? zone = null) =>
        TimeZoneInfo.ConvertTime(DateTimeOffset.UnixEpoch.AddSeconds(t), zone ?? TimeZoneInfo.Local).DateTime;
}
