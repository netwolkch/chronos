// Daten.cs – was alle Ansichten teilen: Datenordner, Leser, Video, Einstellungen
// Kontext: Benutzerkontext, Prozess Chronos.exe. Die Oberfläche liest die Datenbank nur und steuert die Aufnahme über
// Dateien (pause-bis, einstellungen.json, Aufträge).

using System.Globalization;
using System.IO;
using System.Windows.Markup;
using Chronos.Kern;
using Chronos.Windows;

namespace Chronos.App;

public static class Daten
{
    private static Leser? leser;
    private static readonly Lock Schloss = new();

    public static Ablage Ablage { get; set; } = Ablage.Standard();
    public static IVideo Video { get; set; } = Chronos.Windows.Video.NurLesen();
    public static IGeheimnisse Geheimnisse { get; set; } = new Geheimnisse();

    /// <summary>null, solange noch nie aufgenommen wurde. Wird nicht geschlossen, gehört allen. Von jedem Thread.</summary>
    public static Leser? Leser
    {
        get
        {
            lock (Schloss)
            {
                if (leser is null && File.Exists(Ablage.Datenbank))
                {
                    // Beim allerersten Start legt die Aufnahme die Tabellen vielleicht gerade erst an
                    try { var neu = new Leser(Ablage); neu.LetzterFrame(); leser = neu; }
                    catch (Microsoft.Data.Sqlite.SqliteException) { }
                }
                return leser;
            }
        }
    }

    /// <summary>Aktuelle Einstellungen. Ist die Datei kaputt, gilt der Standard, sie wird aber nicht überschrieben.</summary>
    public static Konfiguration Konfiguration()
    {
        try { return Kern.Konfiguration.Laden(Ablage.Einstellungen); }
        catch (Exception e) when (e is IOException or System.Text.Json.JsonException) { return new(); }
    }

    public static OberflaecheEinstellungen Oberflaeche { get; } =
        (Json.LesenOderSichern<OberflaecheEinstellungen>(Ablage.Oberflaeche) ?? new()).Umstellen();
}

/// <summary>oberflaeche.json: betrifft nur dieses Programm, nicht die Aufnahme.</summary>
public sealed class OberflaecheEinstellungen
{
    /// <summary>"de", "en" oder null = wie Windows.</summary>
    public string? Sprache { get; set; }
    /// <summary>Hat der Benutzer der Aufnahme zugestimmt? Vorher wird nichts aufgenommen.</summary>
    public bool Zugestimmt { get; set; }
    /// <summary>Soll die Aufnahme laufen?</summary>
    public bool AufnahmeAn { get; set; }
    /// <summary>Dieselben Buchstaben wie auf dem Mac.</summary>
    public string KuerzelSuche { get; set; } = "Ctrl+Alt+Win+F";
    public string KuerzelZeitleiste { get; set; } = "Ctrl+Alt+Win+Z";
    public string KuerzelFragen { get; set; } = "Ctrl+Alt+Win+S";
    public bool KuerzelUmgestellt { get; set; }

    /// <summary>Einmal am Tag nach Updates suchen. null: noch nicht entschieden, dann geht keine Anfrage hinaus.</summary>
    public bool? UpdateTaeglich { get; set; }
    /// <summary>Bis 0.3.11, galt nur zusammen mit einem Token. Wird nur noch gelesen, siehe UpdateModell.TokenAbloesen.</summary>
    public bool? UpdateAutomatisch { get; set; }
    public DateTimeOffset? UpdateGesucht { get; set; }
    public string? UpdateGemeldet { get; set; }

    /// <summary>Einmalig: Bis 0.3.9 waren S und F vertauscht, und die Datei enthält auch unveränderte Werte. Eigene Kürzel bleiben.</summary>
    public OberflaecheEinstellungen Umstellen()
    {
        if (!KuerzelUmgestellt && (KuerzelSuche, KuerzelFragen) == ("Ctrl+Alt+Win+S", "Ctrl+Alt+Win+F"))
            (KuerzelSuche, KuerzelFragen) = (KuerzelFragen, KuerzelSuche);
        KuerzelUmgestellt = true;
        return this;
    }

    public void Speichern()
    {
        Daten.Ablage.Anlegen();
        Json.Schreiben(Daten.Ablage.Oberflaeche, this);
    }

    public void SpracheAnwenden() => Texte.Aktuell = (Sprache is null ? null : Texte.AusKennung(Sprache))
        ?? Texte.Bestimmen([CultureInfo.InstalledUICulture.Name, CultureInfo.CurrentUICulture.Name]);
}

/// <summary>Zweisprachiger Text in XAML: Text="{l:T 'Suche', 'Search'}". Beim Sprachwechsel werden die Fenster neu gebaut.</summary>
[MarkupExtensionReturnType(typeof(string))]
public sealed class TExtension(string de, string en) : MarkupExtension
{
    public override object ProvideValue(IServiceProvider _) => Texte.L(de, en);
}
