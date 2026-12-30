// Zustand.cs – Zustandsdatei, Pause, Messprotokoll und was das Symbol im Infobereich daraus anzeigt
// Kontext: Benutzerkontext. Die Aufnahme schreibt zustand.json alle ~10 s, Oberfläche und Befehle lesen.

using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using static Chronos.Kern.Texte;

namespace Chronos.Kern;

/// <summary>Ausgelassen: Auf allen Bildschirmen liegt eine ausgenommene App oder ein privates Fenster vorne.</summary>
public enum Lage { Laeuft, Ausgelassen, Pausiert, Gesperrt, Bildschirmschoner, KeineFrames, Beendet }

public sealed class Zustand
{
    public int Pid { get; set; }
    public double Gestartet { get; set; }
    public double Aktualisiert { get; set; }
    public Lage Lage { get; set; }
    public string? Meldung { get; set; }
    public double? LetzterScreenshot { get; set; }
    public double? LetzterFrame { get; set; }
    /// <summary>-1 = unbegrenzt</summary>
    public double? PauseBis { get; set; }
    public bool AufAkku { get; set; }
    public double Intervall { get; set; }
    public List<string> Bildschirme { get; set; } = [];
    /// <summary>HEVC oder H.264</summary>
    public string? Videoformat { get; set; }

    public static Zustand? Lesen(Ablage a) => Json.LesenOderNull<Zustand>(a.Zustand);
}

public static class Pause
{
    /// <summary>null = keine Pause, PositiveInfinity = bis auf Weiteres.</summary>
    public static double? Bis(Ablage a)
    {
        if (!File.Exists(a.Pause)) return null;
        var s = Datei.LesenOderNull(a.Pause)?.Trim();
        // Gesperrte Datei oder unlesbarer Inhalt: im Zweifel pausiert bleiben. Eben gelöscht heisst aber fortsetzen
        if (s is null && !File.Exists(a.Pause)) return null;
        if (!double.TryParse(s, CultureInfo.InvariantCulture, out var t)) return double.PositiveInfinity;
        if (t > Zeit.Jetzt) return t;
        Datei.LoeschenVersuchen(a.Pause);
        return null;
    }

    public static void Setzen(Ablage a, double? minuten)
    {
        a.Anlegen();
        Datei.Schreiben(a.Pause, minuten is { } m ? (Zeit.Jetzt + m * 60).ToString(CultureInfo.InvariantCulture) : "unbegrenzt");
    }

    public static void Aufheben(Ablage a) => File.Delete(a.Pause);
}

/// <summary>Eine Zeile im Messprotokoll, pro Minute.</summary>
public sealed record Messpunkt(double T, double Dauer, double Cpu, double RamMB, int Screenshots, int Gespeichert, int Heartbeat, int Verworfen,
                               int OcrFertig, int OcrNachgeholt, int OcrUebersprungen, double OcrSekunden, long OcrRueckstand,
                               bool Aktiv, bool Akku, double AufnahmeMs)
{
    public void Anhaengen(string pfad) => File.AppendAllText(pfad, JsonSerializer.Serialize(this, Json.Kompakt) + "\n");

    public static List<Messpunkt> Lesen(string pfad, double seit)
    {
        var liste = new List<Messpunkt>();
        foreach (var zeile in (Datei.LesenOderNull(pfad) ?? "").Split('\n', StringSplitOptions.RemoveEmptyEntries))
        {
            try { if (JsonSerializer.Deserialize<Messpunkt>(zeile, Json.Kompakt) is { } p && p.T >= seit) liste.Add(p); }
            catch (JsonException) { /* halbe Zeile nach einem Absturz */ }
        }
        return liste;
    }
}

public enum LagebildArt { Laeuft, Pausiert, Ruht, Warnung, Gestoppt }

public sealed record Lagebild(LagebildArt Art, string Text)
{
    public static string DauerText(double s) => s switch
    {
        < 60 => $"{Math.Max(0, (int)s)} s",
        < 3600 => $"{(int)(s / 60)} min",
        < 86_400 => $"{(int)(s / 3600)} h",
        < 172_800 => L("1 Tag", "1 day"),
        _ => L($"{(int)(s / 86_400)} Tagen", $"{(int)(s / 86_400)} days"),
    };

    public static string Uhrzeit(double t, double jetzt)
    {
        var (d, heute) = (Zeit.Lokal(t), Zeit.Lokal(jetzt).Date);
        return d.ToString(d.Date == heute ? "HH:mm" : "ddd HH:mm", Kultur);
    }

    /// <param name="erwartet">Soll die Aufnahme laufen? Sonst ist „gestoppt“ keine Warnung.</param>
    public static Lagebild Bestimmen(Zustand? z, bool prozessLebt, bool erwartet, double jetzt)
    {
        static Lagebild Warnung(string text) => new(LagebildArt.Warnung, text);
        static Lagebild Ruht(string text) => new(LagebildArt.Ruht, text);
        if (!prozessLebt) return erwartet
            ? Warnung(L("Aufnahme läuft nicht", "Recording is not running"))
            : new(LagebildArt.Gestoppt, L("Aufnahme gestoppt", "Recording stopped"));
        if (z is null || z.Lage == Lage.Beendet) return Ruht(L("Aufnahme startet …", "Recording is starting …"));
        if (jetzt - z.Aktualisiert > 60)
        {
            var d = DauerText(jetzt - z.Aktualisiert);
            return Warnung(L($"Aufnahme meldet sich seit {d} nicht", $"Recording has not responded for {d}"));
        }
        switch (z.Lage)
        {
            case Lage.KeineFrames: return Warnung(L("Keine Bilder vom Bildschirm", "No images from the screen"));
            case Lage.Pausiert when z.PauseBis is > 0 and { } bis:
                return new(LagebildArt.Pausiert, L($"Pausiert bis {Uhrzeit(bis, jetzt)}", $"Paused until {Uhrzeit(bis, jetzt)}"));
            case Lage.Pausiert: return new(LagebildArt.Pausiert, L("Pausiert", "Paused"));
            case Lage.Gesperrt: return Ruht(L("Ruht · Bildschirm gesperrt", "Idle · screen locked"));
            case Lage.Bildschirmschoner: return Ruht(L("Ruht · Bildschirmschoner", "Idle · screen saver"));
            case Lage.Ausgelassen: return Ruht(L($"Ruht · {z.Meldung ?? "?"} im Vordergrund (ausgenommen)", $"Idle · {z.Meldung ?? "?"} in front (excluded)"));
        }
        if (z.LetzterScreenshot is { } s && jetzt - s > 30)
            return Warnung(L($"Seit {DauerText(jetzt - s)} kein Bild", $"No image for {DauerText(jetzt - s)}"));
        var letzter = z.LetzterFrame is { } f ? L($" · letztes Bild vor {DauerText(jetzt - f)}", $" · last image {DauerText(jetzt - f)} ago") : "";
        return new(LagebildArt.Laeuft, L("Aufnahme läuft", "Recording") + letzter);
    }

    public static (Lagebild Bild, Zustand? Zustand) Lesen(Ablage a, bool erwartet)
    {
        var z = Zustand.Lesen(a);
        return (Bestimmen(z, Sperre.Gehalten(a.Sperre), erwartet, Zeit.Jetzt), z);
    }
}

public static class Prozess
{
    public static double CpuSekunden() { using var p = Process.GetCurrentProcess(); return p.TotalProcessorTime.TotalSeconds; }
    /// <summary>Eigener Speicher (private Bytes) in MB.</summary>
    public static double RamMB() { using var p = Process.GetCurrentProcess(); return p.PrivateMemorySize64 / 1_048_576.0; }
}
