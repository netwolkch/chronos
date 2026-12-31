// Lesezeichen.cs – gemerkte Stellen der Zeitleiste mit Notiz, in lesezeichen.json im Datenordner
// Kontext: Benutzerkontext. Eigene Datei, weil nur die Aufnahme in index.db schreibt. Die Oberfläche setzt und entfernt
// Lesezeichen, die Aufnahme (oder das CLI) räumt nach jedem Löschen auf. lesezeichen.lock verhindert, dass beide zugleich schreiben.
// Regel: Ein Lesezeichen hält keine Aufnahme fest. Verschwindet das Bild (Aufbewahrung, Speicherdeckel, Löschen),
// verschwindet auch das Lesezeichen, samt Notiz und Fenstertitel.

using System.Text.Json;
using static Chronos.Kern.Texte;

namespace Chronos.Kern;

/// <param name="Zeit">Aufnahmezeit des Bilds. Mit dem Bildschirm zusammen eindeutig, anders als die ID in der Datenbank, die neu vergeben werden kann.</param>
public sealed record Lesezeichen(string Id, double Zeit, string? DisplayId, string? AppName, string? Programm, string? Titel, string Notiz, double Erstellt)
{
    public bool Gilt(double zeit, string? displayId) => displayId == DisplayId && Math.Abs(Zeit - zeit) < 0.001;
}

public sealed class LesezeichenSpeicher(Ablage ablage)
{
    /// <summary>Neueste Stelle zuerst. Wirft bei unlesbarer Datei: Als leere Liste behandelt, überschriebe die nächste Änderung sie.</summary>
    public List<Lesezeichen> Lesen()
    {
        if (!File.Exists(ablage.Lesezeichen)) return [];
        var text = Datei.LesenOderNull(ablage.Lesezeichen) ?? throw new IOException(L("Die Lesezeichen sind nicht lesbar.", "The bookmarks cannot be read."));
        var liste = JsonSerializer.Deserialize<List<Lesezeichen>>(text, Json.Kompakt) ?? throw new JsonException("null");
        return [.. liste.OrderByDescending(l => l.Zeit)];
    }

    /// <summary>Setzt ein Lesezeichen. Hat das Bild schon eines, ändert sich nur die Notiz.</summary>
    public List<Lesezeichen> Setzen(FrameInfo f, string notiz) => Aendern(l =>
    {
        var i = l.FindIndex(z => z.Gilt(f.Zeit, f.DisplayId));
        if (i >= 0) l[i] = l[i] with { Notiz = notiz.Trim() };
        else l.Add(new(Guid.NewGuid().ToString(), f.Zeit, f.DisplayId, f.AppName, f.Programm, f.Titel, notiz.Trim(), Zeit.Jetzt));
    });

    public List<Lesezeichen> Entfernen(string id) => Aendern(l => l.RemoveAll(z => z.Id == id));

    /// <summary>Entfernt Lesezeichen, deren Bild es nicht mehr gibt.</summary>
    internal void Aufraeumen(Datenbank db)
    {
        if (Lesen().Count == 0) return;
        Aendern(l => l.RemoveAll(z => db.Zahl(
            "SELECT count(*) FROM frame f JOIN segment s ON s.id = f.segment_id WHERE f.captured_at BETWEEN ? AND ? AND s.display_id IS ?",
            z.Zeit - 0.001, z.Zeit + 0.001, z.DisplayId) == 0));
    }

    private List<Lesezeichen> Aendern(Action<List<Lesezeichen>> aendern)
    {
        ablage.Anlegen();
        Sperre? sperre = null;
        for (var i = 0; i < 8 && sperre is null; i++) sperre = Sperre.Versuchen(ablage.LesezeichenSperre); // wartet selbst je 250 ms
        if (sperre is null) throw new IOException(L("Die Lesezeichen sind gerade belegt. Versuche es nochmals.", "The bookmarks are busy. Please try again."));
        using (sperre)
        {
            var alt = Lesen();
            List<Lesezeichen> neu = [.. alt];
            aendern(neu);
            neu = [.. neu.OrderByDescending(l => l.Zeit)];
            if (!neu.SequenceEqual(alt)) Json.Schreiben(ablage.Lesezeichen, neu);
            return neu;
        }
    }
}
