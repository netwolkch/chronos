// Ausnahmen.cs – was von einem Bild gespeichert werden darf (docs/windows-konzept.md, Abschnitt Ausnahmen)
// Kontext: Benutzerkontext, im Aufnahme-Pfad, reine Logik. Anders als macOS kann Windows fremde Fenster nicht aus dem Bild
// weglassen. Chronos muss sie selbst schwärzen, und Fensterliste und Bild entstehen nie genau gleichzeitig.
// Darum gilt überall: im Zweifel nicht aufnehmen.

namespace Chronos.Kern;

public sealed record FrameKontext(string? Programm, string? AppName, string? Titel)
{
    /// <summary>Für die Änderungserkennung.</summary>
    public string Schluessel => $"{Programm}\u001f{Titel}";
}

public sealed class Ausnahmen(Konfiguration konfig)
{
    /// <summary>Rand um ausgenommene Fenster, für Rahmen und Schatten.</summary>
    private const int Rand = 4;
    /// <summary>So viel schmaler zählt ein Fenster davor: In seinen runden Ecken (8 px, bei 200 % Skalierung 16) scheint durch, was dahinter liegt.</summary>
    private const int Einzug = 16;

    /// <summary>Ausgenommene App, privates Fenster oder ein Fenster, das sich keiner App zuordnen lässt.</summary>
    public bool Geschuetzt(Fenster f) => f.Programm is null || konfig.IstAusgenommen(f.Programm) || konfig.IstPrivat(f.Titel);

    /// <summary>Alle geschützten Fenster der Liste. Hat ein Programm ein privates Fenster offen, auch ein minimiertes, sind auch seine
    /// Aufklapplisten, Dialoge und Bild-im-Bild-Fenster privat. Aufgenommen werden dann nur noch seine gewöhnlichen Fenster, zu
    /// erkennen am Namen der App im Titel. Die Taskleiste kann Titel zeigen und wird mitgeschwärzt.</summary>
    public IReadOnlyList<Fenster> Geschuetzte(IReadOnlyList<Fenster> liste)
    {
        var mitPrivatem = liste.Where(f => konfig.IstPrivat(f.Titel)).Select(f => f.Programm).ToHashSet();
        bool Gilt(Fenster f) => Geschuetzt(f) || (mitPrivatem.Contains(f.Programm) && !NenntApp(f));
        var irgendeines = liste.Any(Gilt);
        return [.. liste.Where(f => Gilt(f) || (f.Taskleiste && irgendeines))];
    }

    /// <summary>„Netz – Microsoft Edge“. Edge schreibt ein unsichtbares Zeichen in seinen Namen.</summary>
    private static bool NenntApp(Fenster f) =>
        !string.IsNullOrEmpty(f.AppName) && f.Titel?.Replace("\u200B", "").Contains(f.AppName, StringComparison.OrdinalIgnoreCase) == true;

    /// <summary>Was schwarz wird: der sichtbare Teil der geschützten Fenster. Abgezogen wird nur, was ein dichtes, nicht geschütztes
    /// Fenster weiter vorne in der Liste verdeckt.</summary>
    public List<Rechteck> Flaechen(IReadOnlyList<Fenster> liste, int rand = Rand)
    {
        var geschuetzt = Geschuetzte(liste).ToHashSet();
        var davor = new List<Rechteck>();
        var flaechen = new List<Rechteck>();
        foreach (var f in liste)
        {
            if (geschuetzt.Contains(f))
            {
                if (f.Rahmen.Breite <= 0 || f.Rahmen.Hoehe <= 0) continue;
                List<Rechteck> rest = [f.Rahmen.Mit(rand)];
                foreach (var d in davor) rest = [.. rest.SelectMany(r => r.Ohne(d))];
                flaechen.AddRange(rest);
            }
            else if (f.Deckt) davor.Add(f.Rahmen.Mit(-Einzug));
        }
        return flaechen;
    }

    /// <summary>Anteil des Bildschirms, der schwarz würde (0…1), an einem Raster von Punkten gemessen.</summary>
    public double Verdeckt(BildschirmInfo b, IReadOnlyList<Fenster> liste)
    {
        const int punkte = 40;
        var rahmen = Flaechen(liste, 0);
        var n = 0;
        for (var y = 0; y < punkte; y++)
            for (var x = 0; x < punkte; x++)
                if (rahmen.Any(r => r.Enthaelt(b.Rahmen.X + (2 * x + 1) * b.Rahmen.Breite / (2 * punkte), b.Rahmen.Y + (2 * y + 1) * b.Rahmen.Hoehe / (2 * punkte)))) n++;
        return (double)n / (punkte * punkte);
    }

    /// <summary>Oberstes Anwendungsfenster, dessen Mitte auf dem Bildschirm liegt.</summary>
    public static Fenster? Vorderstes(BildschirmInfo b, IReadOnlyList<Fenster> liste) =>
        liste.FirstOrDefault(f => f.Normal && b.Rahmen.Enthaelt(f.Rahmen.X + f.Rahmen.Breite / 2, f.Rahmen.Y + f.Rahmen.Hoehe / 2));

    public static FrameKontext Kontext(BildschirmInfo b, IReadOnlyList<Fenster> liste) =>
        Vorderstes(b, liste) is { } f ? new(f.Programm, f.AppName ?? f.Programm, f.Titel) : new(null, "Desktop", null);

    /// <summary>Alt+Tab, Taskansicht und Vorschaubilder zeigen Inhalte anderer Fenster, auch ausgenommener.</summary>
    public static bool ZeigtVorschau(IReadOnlyList<Fenster> liste) => liste.Any(f => f.Vorschau);

    /// <summary>Hat sich an den geschützten Fenstern nichts geändert, auch nicht daran, was sie verdeckt? Ein Fenster, das davor erst
    /// aufgeht, ist noch halb durchsichtig.</summary>
    public bool GleicheGeschuetzte(IReadOnlyList<Fenster> a, IReadOnlyList<Fenster> b) =>
        Geschuetzte(a).Select(f => (f.Handle, f.Rahmen)).SequenceEqual(Geschuetzte(b).Select(f => (f.Handle, f.Rahmen)))
        && Davor(a).SequenceEqual(Davor(b));

    /// <summary>Anwendungsfenster und geschützte bis zum hintersten geschützten, in ihrer Reihenfolge. Die schwarze Fläche allein genügt nicht:
    /// Löst ein Fenster ein anderes am selben Platz ab, bleibt sie gleich, während das neue noch einblendet.</summary>
    private IEnumerable<(nint, Rechteck)> Davor(IReadOnlyList<Fenster> liste)
    {
        var geschuetzt = Geschuetzte(liste).Where(f => f.Rahmen.Breite > 0).ToHashSet();
        var letztes = liste.Count - 1;
        while (letztes >= 0 && !geschuetzt.Contains(liste[letztes])) letztes--;
        return liste.Take(letztes + 1).Where(f => f.Normal || f.Deckt || geschuetzt.Contains(f)).Select(f => (f.Handle, f.Rahmen));
    }

    /// <summary>Gelten beide Listen für dasselbe Bild? Auch das vorderste Fenster muss gleich geblieben sein.</summary>
    public bool Stabil(IReadOnlyList<Fenster> vorher, IReadOnlyList<Fenster> nachher, IReadOnlyList<BildschirmInfo> bildschirme) =>
        !ZeigtVorschau(vorher) && !ZeigtVorschau(nachher) && GleicheGeschuetzte(vorher, nachher)
        && bildschirme.All(b => Vorderstes(b, vorher)?.Handle == Vorderstes(b, nachher)?.Handle);

    /// <summary>Schwärzt den sichtbaren Teil jedes geschützten Fensters.</summary>
    public void Anwenden(Bild bild, BildschirmInfo b, IReadOnlyList<Fenster> liste)
    {
        foreach (var r in Flaechen(liste)) bild.Schwaerzen(r with { X = r.X - b.Rahmen.X, Y = r.Y - b.Rahmen.Y });
    }
}
