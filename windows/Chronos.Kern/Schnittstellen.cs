// Schnittstellen.cs – was der Kern von Windows braucht. Chronos.Windows setzt es um, die Tests stellen es nach
// Kontext: Benutzerkontext. Alle Rechtecke in echten Pixeln des virtuellen Bildschirms (PerMonitorV2).

namespace Chronos.Kern;

public readonly record struct Rechteck(int X, int Y, int Breite, int Hoehe)
{
    public int Rechts => X + Breite;
    public int Unten => Y + Hoehe;
    public bool Schneidet(Rechteck o) => X < o.Rechts && o.X < Rechts && Y < o.Unten && o.Y < Unten;
    public bool Enthaelt(int x, int y) => x >= X && x < Rechts && y >= Y && y < Unten;
    /// <summary>Auf allen Seiten um n Pixel grösser, bei negativem n kleiner.</summary>
    public Rechteck Mit(int n) => new(X - n, Y - n, Breite + 2 * n, Hoehe + 2 * n);

    /// <summary>Was übrig bleibt, wenn o ausgeschnitten wird: höchstens vier Streifen.</summary>
    public IEnumerable<Rechteck> Ohne(Rechteck o)
    {
        if (o.Breite <= 0 || o.Hoehe <= 0 || !Schneidet(o)) { yield return this; yield break; }
        var (oben, unten) = (Math.Max(Y, o.Y), Math.Min(Unten, o.Unten));
        if (oben > Y) yield return new(X, Y, Breite, oben - Y);
        if (o.X > X) yield return new(X, oben, o.X - X, unten - oben);
        if (o.Rechts < Rechts) yield return new(o.Rechts, oben, Rechts - o.Rechts, unten - oben);
        if (unten < Unten) yield return new(X, unten, Breite, Unten - unten);
    }
}

/// <param name="Id">Bleibt über Neustarts gleich (Gerätepfad des Monitors).</param>
public sealed record BildschirmInfo(string Id, string Name, bool Haupt, Rechteck Rahmen);

/// <param name="Programm">Name der Programmdatei, klein geschrieben: msedge.exe. null = nicht feststellbar.</param>
/// <param name="AppName">Lesbarer Name: Microsoft Edge.</param>
/// <param name="Rahmen">Sichtbarer Rahmen ohne Schatten. Leer bei minimierten Fenstern und solchen auf anderen Desktops: Sie zählen nur
/// dafür, ob ein Programm private Fenster hat.</param>
/// <param name="Normal">Anwendungsfenster, das den Kontext bestimmt. Falsch bei Taskleiste, Tooltips, Menüs, Schreibtisch.</param>
/// <param name="Taskleiste">Kann mit Beschriftung die Titel aller offenen Fenster zeigen.</param>
/// <param name="Deckt">Lässt nichts durchscheinen. Nur solche Fenster geben den Teil eines geschützten Fensters frei, den sie verdecken.</param>
/// <param name="Vorschau">Alt+Tab, Taskansicht oder Vorschaubilder der Taskleiste: zeigt Inhalte anderer Fenster.</param>
public sealed record Fenster(nint Handle, string? Programm, string? AppName, string? Titel, Rechteck Rahmen, bool Normal, bool Vorschau = false, bool Taskleiste = false, bool Deckt = false);

public interface ISystem
{
    IReadOnlyList<BildschirmInfo> Bildschirme();
    /// <summary>Alle sichtbaren Fenster, vorderstes zuerst, auch kleine und Menüs. Wirft, wenn die Liste nicht lesbar ist.</summary>
    IReadOnlyList<Fenster> Fensterliste();
    bool Gesperrt();
    bool Bildschirmschoner();
    bool AufAkku();
}

/// <summary>Bild im Arbeitsspeicher, 4 Byte pro Pixel (B, G, R, A), Zeilen lückenlos, oberste zuerst.</summary>
public sealed partial class Bild(int breite, int hoehe, byte[] bgra)
{
    public int Breite { get; } = breite;
    public int Hoehe { get; } = hoehe;
    public byte[] Bgra { get; } = bgra.Length == breite * hoehe * 4 ? bgra : throw new ArgumentException("Bildgrösse passt nicht");
}

public interface IBildschirmAufnahme : IDisposable
{
    /// <summary>Aktuelles Bild des Bildschirms, aufrecht und in voller Auflösung, immer eine eigene Kopie. Wirft bei Fehlern.</summary>
    Bild Aufnehmen(BildschirmInfo bildschirm);
}

public interface ITexterkennung
{
    OcrErgebnis Erkennen(Bild bild);
}

public interface IVideoSchreiber : IDisposable
{
    double Start { get; }
    double LetztePts { get; }
    int Frames { get; }
    /// <summary>Hängt ein Bild in genau der Zielgrösse an. Liefert die Zeit im Video, null = Encoder nicht bereit.</summary>
    double? Anhaengen(Bild bild, double zeit);
    void Abschliessen();
}

public interface IVideo
{
    /// <summary>"HEVC" oder "H.264", beim Start mit einem Probevideo bestimmt.</summary>
    string Format { get; }
    IVideoSchreiber Oeffnen(string pfad, int breite, int hoehe, double start, double qualitaet, int keyframeIntervall);
    /// <summary>Das Bild genau bei pts, auch aus einem noch offenen Segment. Wirft, wenn es (noch) nicht lesbar ist.</summary>
    Bild Lesen(string pfad, double pts);
}

/// <summary>API-Schlüssel, unter Windows in der Anmeldeinformationsverwaltung.</summary>
public interface IGeheimnisse
{
    string? Lesen(string konto);
    void Schreiben(string konto, string wert);
    void Loeschen(string konto);
}

/// <summary>Eine erkannte Textzeile, Format wie docs/boxes.md: normalisiert, Ursprung unten links.</summary>
public sealed record TextBox(double X, double Y, double W, double H, string T, double C);
