// KiModell.cs – Einstellungen der KI in der Oberfläche: Schalter, Dienst, Schlüssel, Modellliste
// Kontext: Benutzerkontext, UI-Thread. Ein gemeinsamer Stand für Einstellungen › KI und „KI fragen“. Speichert sofort in
// ki.json. Eine Verbindung entsteht nur über Tuer(), und die prüft den Schalter vor jeder Anfrage.

using System.IO;
using Chronos.Kern;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public static class KiModell
{
    /// <summary>Adresse, mit der Chronos gerade verbinden darf. Von jedem Thread lesbar.</summary>
    private static volatile string? freigabe;

    /// <summary>Nur über Aendern ändern.</summary>
    public static KiKonfiguration K { get; } = KiKonfiguration.Laden(Daten.Ablage.Ki);
    public static bool SchluesselDa { get; private set; }
    /// <summary>Steigt mit jedem neuen oder entfernten Schlüssel, damit kein Gespräch mit dem alten weiterläuft.</summary>
    public static int SchluesselStand { get; private set; }
    public static IReadOnlyList<string> Modelle { get; private set; } = [];
    public static bool TestLaeuft { get; private set; }
    /// <summary>Ergebnis des letzten Verbindungstests, null = keiner.</summary>
    public static (bool Gut, string Text)? Test { get; private set; }
    /// <summary>Fehler beim Speichern.</summary>
    public static string? Meldung { get; private set; }

    /// <summary>Irgendetwas davon hat sich geändert.</summary>
    public static event Action? Geaendert;

    static KiModell()
    {
        Freigeben();
        SchluesselPruefen();
    }

    private static void Freigeben() => freigabe = K.DarfVerbinden ? K.Adresse?.Basis : null;

    public static void Aendern(Action<KiKonfiguration> tun)
    {
        var (ursprung, adresse, art) = (K.Adresse?.Ursprung, K.AdressText, K.Schnittstelle);
        tun(K);
        Freigeben();
        if (K.Adresse?.Ursprung != ursprung) SchluesselPruefen();
        if (K.AdressText != adresse || K.Schnittstelle != art) (Modelle, Test) = ([], null);
        try
        {
            Daten.Ablage.Anlegen();
            K.Speichern(Daten.Ablage.Ki);
            Meldung = null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Meldung = L("Nicht gespeichert: ", "Not saved: ") + e.Message; }
        Geaendert?.Invoke();
    }

    /// <summary>Der Hinweis, was hinausgeht, ist für die aktuelle Adresse bestätigt.</summary>
    public static void Einschalten() => Aendern(k => (k.BestaetigteAdresse, k.Eingeschaltet) = (k.Adresse?.Basis, true));

    // Schlüssel

    private static void SchluesselPruefen()
    {
        try { SchluesselDa = K.Adresse is { } a && !string.IsNullOrEmpty(Daten.Geheimnisse.Lesen(a.Ursprung)); }
        catch (Exception) { SchluesselDa = false; }
    }

    public static bool SchluesselSichern(string s)
    {
        if (K.Adresse is not { } a || s.Trim() == "") return false;
        return Geheim(() => Daten.Geheimnisse.Schreiben(a.Ursprung, s.Trim()));
    }

    public static void SchluesselEntfernen()
    {
        if (K.Adresse is { } a) Geheim(() => Daten.Geheimnisse.Loeschen(a.Ursprung));
    }

    private static bool Geheim(Action tun)
    {
        var gut = true;
        Meldung = null;
        try { tun(); }
        catch (Exception e)
        {
            // Nur die Art des Fehlers: Im Text könnte der Schlüssel stehen
            Meldung = L("Die Windows-Anmeldeinformationsverwaltung meldet einen Fehler: ", "Windows Credential Manager reported an error: ") + e.GetType().Name;
            gut = false;
        }
        SchluesselStand++;
        Test = null;
        SchluesselPruefen();
        Geaendert?.Invoke();
        return gut;
    }

    // Verbindung

    /// <summary>Die Tür nach draussen für die aktuelle Adresse.</summary>
    public static async Task<KiTuer> Tuer()
    {
        if (!K.DarfVerbinden || K.Adresse is not { } a) throw new KiFehler(KiFehlerArt.NichtErlaubt);
        var (art, modell) = (K.Schnittstelle, K.Modell);
        string? schluessel;
        try { schluessel = await Task.Run(() => Daten.Geheimnisse.Lesen(a.Ursprung)); }
        catch (Exception e)
        {
            throw new KiFehler(KiFehlerArt.Lokal, L("Der API-Schlüssel ist nicht lesbar: ", "The API key cannot be read: ") + e.GetType().Name);
        }
        return new(new KiHttpDienst(a, art, modell, schluessel), () => freigabe == a.Basis);
    }

    /// <summary>Fragt nur die Liste der Modelle ab. Aus den Aufnahmen geht nichts hinaus.</summary>
    public static async Task Testen()
    {
        if (TestLaeuft) return;
        (TestLaeuft, Test) = (true, null);
        Geaendert?.Invoke();
        var fuer = (K.AdressText, K.Schnittstelle, SchluesselStand);
        IReadOnlyList<string> modelle = [];
        (bool, string) ergebnis;
        try
        {
            var tuer = await Tuer();
            modelle = await Task.Run(() => tuer.Modelle());
            ergebnis = (true, modelle.Count == 1 ? L("Verbindung steht, 1 Modell", "Connected, 1 model")
                                                 : L($"Verbindung steht, {modelle.Count} Modelle", $"Connected, {modelle.Count} models"));
        }
        catch (Exception e) { ergebnis = (false, e.Message); }
        TestLaeuft = false;
        if (fuer == (K.AdressText, K.Schnittstelle, SchluesselStand)) (Modelle, Test) = (modelle, ergebnis);
        Geaendert?.Invoke();
    }
}
