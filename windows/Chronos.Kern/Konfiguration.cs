// Konfiguration.cs – Einstellungen aus einstellungen.json, gleiche Namen wie auf dem Mac
// Kontext: Benutzerkontext. Fehlende Werte nehmen den Standard, die Datei darf also unvollständig sein.

using System.Text.Json;
using System.Text.Json.Serialization;

namespace Chronos.Kern;

public sealed class Konfiguration
{
    public double IntervallSekunden { get; set; } = 2;
    public double IntervallAkkuSekunden { get; set; } = 4;
    /// <summary>Anteil abweichender dHash-Bits (0…1), ab dem ein Bild als geändert gilt.</summary>
    public double ChangeThreshold { get; set; } = 0.012;
    public double HeartbeatSekunden { get; set; } = 60;
    public double SegmentMinuten { get; set; } = 5;
    /// <summary>Bezogen auf 16:9: 1920 heisst kurze Seite 1080 für jedes Format.</summary>
    public int ZielBreite { get; set; } = 1920;
    /// <summary>Videoqualität 0…1, gilt auch für H.264.</summary>
    public double HevcQualitaet { get; set; } = 0.6;
    public int KeyframeIntervall { get; set; } = 60;
    public List<string> OcrSprachen { get; set; } = ["de-DE", "en-US"];
    public int OcrWarteschlangeMax { get; set; } = 3;
    /// <summary>Ausgenommene Apps: Namen der Programmdateien, Gross- und Kleinschreibung egal.</summary>
    [JsonPropertyName("excludedBundleIDs")]
    public List<string> AusgenommeneApps { get; set; } =
    [
        "1password.exe", "bitwarden.exe", "keepass.exe", "keepassxc.exe", "dashlane.exe", "nordpass.exe", "protonpass.exe",
        "credentialuibroker.exe", "systemsettings.exe",
    ];
    /// <summary>Fenster mit diesen Teilen im Titel gelten als privat. Ab Werk leer: Browser werden ganz aufgenommen, auch private Fenster.</summary>
    [JsonPropertyName("excludedWindowTitles")]
    public List<string> AusgenommeneTitel { get; set; } = [];
    public int RetentionTage { get; set; } = 365;
    public double SpeicherDeckelGB { get; set; } = 180;

    /// <summary>Fehlt die Datei, gilt der Standard. Ist sie kaputt oder nicht lesbar, fliegt eine Ausnahme.</summary>
    public static Konfiguration Laden(string pfad)
    {
        if (!File.Exists(pfad)) return new();
        var text = Datei.LesenOderNull(pfad) ?? throw new IOException($"{pfad} ist nicht lesbar");
        var k = JsonSerializer.Deserialize<Konfiguration>(text, Json.Kompakt) ?? throw new JsonException("Datei ist leer");
        if (k.AusgenommeneApps is null || k.AusgenommeneTitel is null || k.OcrSprachen is null) throw new JsonException("Liste fehlt");
        return k;
    }

    public void Speichern(string pfad) => Json.Schreiben(pfad, this);

    public bool IstPrivat(string? titel) =>
        !string.IsNullOrEmpty(titel) && AusgenommeneTitel.Any(t => t != "" && titel.Contains(t, StringComparison.OrdinalIgnoreCase));

    /// <summary>Chronos selbst nie aufnehmen, auch wenn der Eintrag in der Datei fehlt.</summary>
    public bool IstAusgenommen(string? programm) => programm is not null &&
        (programm.Equals("chronos.exe", StringComparison.OrdinalIgnoreCase) || programm.Equals("chronosaufnahme.exe", StringComparison.OrdinalIgnoreCase)
         || AusgenommeneApps.Contains(programm, StringComparer.OrdinalIgnoreCase));
}
