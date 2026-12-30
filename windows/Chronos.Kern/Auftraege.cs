// Auftraege.cs – Aufträge an die laufende Aufnahme (Löschen, Aufräumen)
// Kontext: Benutzerkontext. Die Aufnahme ist der einzige Schreiber von index.db. Befehle und Oberfläche legen einen Auftrag
// als Datei ab, die Aufnahme führt ihn im Takt aus und legt das Ergebnis daneben. Läuft keine Aufnahme, führt der Aufrufer aus.
//   auftraege/<id>.auftrag.json · auftraege/<id>.ergebnis.json

namespace Chronos.Kern;

public enum AuftragArt { Loeschen, Aufraeumen }

public sealed record Auftrag(string Id, AuftragArt Art, double? Von, double? Bis, bool Trocken, double Erstellt)
{
    public static Auftrag Neu(AuftragArt art, double? von = null, double? bis = null, bool trocken = false) =>
        new(Guid.NewGuid().ToString(), art, von, bis, trocken, Zeit.Jetzt);
}

public sealed record AuftragErgebnis(string Id, bool Ok, string? Meldung = null, RetentionBericht? Bericht = null);

public static class Auftraege
{
    /// <summary>Die ID wird Teil eines Dateinamens: nur GUIDs, damit nichts ausserhalb des Ordners landet.</summary>
    internal static bool IdGueltig(string? id) => Guid.TryParseExact(id, "D", out _);

    private static string AuftragPfad(Ablage a, string id) => Path.Combine(a.Auftraege, id + ".auftrag.json");
    private static string ErgebnisPfad(Ablage a, string id) => Path.Combine(a.Auftraege, id + ".ergebnis.json");

    /// <summary>Offene Aufträge, älteste zuerst. Nach einer Stunde wartet niemand mehr, dann verfallen sie.</summary>
    public static List<Auftrag> Offene(Ablage a)
    {
        if (!Directory.Exists(a.Auftraege)) return [];
        var liste = new List<Auftrag>();
        foreach (var pfad in Directory.GetFiles(a.Auftraege, "*.auftrag.json"))
        {
            if (Json.LesenOderNull<Auftrag>(pfad) is { } auftrag && Zeit.Jetzt - auftrag.Erstellt <= 3600 && IdGueltig(auftrag.Id)) liste.Add(auftrag);
            else Datei.LoeschenVersuchen(pfad);
        }
        foreach (var pfad in Directory.GetFiles(a.Auftraege, "*.ergebnis.json"))
            if (DateTime.UtcNow - File.GetLastWriteTimeUtc(pfad) > TimeSpan.FromHours(1)) Datei.LoeschenVersuchen(pfad);
        return [.. liste.OrderBy(x => x.Erstellt)];
    }

    public static void Erledigt(Ablage a, AuftragErgebnis e)
    {
        if (!IdGueltig(e.Id)) return;
        Json.Schreiben(ErgebnisPfad(a, e.Id), e);
        Datei.LoeschenVersuchen(AuftragPfad(a, e.Id));
    }

    /// <summary>Über die laufende Aufnahme, sonst direkt in diesem Prozess. Blockiert, nicht im UI-Thread aufrufen.</summary>
    public static RetentionBericht Ausfuehren(Ablage a, Auftrag auftrag, double timeout = 60)
    {
        a.Anlegen(); // ohne Ordner sähe die Sperre belegt aus
        using var sperre = Sperre.Versuchen(a.Sperre);
        if (sperre is not null)
        {
            using var index = new Index(a.Datenbank);
            index.OffeneSegmenteAbschliessen();
            return Direkt(a, index, auftrag, Konfiguration.Laden(a.Einstellungen));
        }
        Directory.CreateDirectory(a.Auftraege);
        Json.Schreiben(AuftragPfad(a, auftrag.Id), auftrag);
        for (var ende = Zeit.Jetzt + timeout; Zeit.Jetzt < ende; Thread.Sleep(250))
        {
            if (Json.LesenOderNull<AuftragErgebnis>(ErgebnisPfad(a, auftrag.Id)) is not { } e) continue;
            Datei.LoeschenVersuchen(ErgebnisPfad(a, auftrag.Id));
            return e is { Ok: true, Bericht: { } b } ? b : throw new InvalidOperationException(e.Meldung ?? "Auftrag fehlgeschlagen");
        }
        Datei.LoeschenVersuchen(AuftragPfad(a, auftrag.Id));
        throw new TimeoutException(Texte.L("Die Aufnahme hat nicht geantwortet.", "The recorder did not respond."));
    }

    internal static RetentionBericht Direkt(Ablage a, Index index, Auftrag auftrag, Konfiguration k)
    {
        var aufraeumer = new Aufraeumer(a, index);
        if (auftrag.Art == AuftragArt.Loeschen)
            return auftrag is { Von: { } von, Bis: { } bis } && von <= bis
                ? aufraeumer.Bereich(von, bis, auftrag.Trocken) : throw new ArgumentException("Bereich fehlt oder ist ungültig");
        var r = aufraeumer.Retention(k.RetentionTage, Aufraeumer.Deckel(a, k), trocken: auftrag.Trocken);
        if (!auftrag.Trocken) { aufraeumer.VerwaisteVideosLoeschen(); Aufraeumer.Merken(a); }
        return r;
    }
}
