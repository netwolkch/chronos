// Nachgestellt.cs – Windows für die Tests: eine Fensterwelt mit eigener Uhr, Video und OCR im Speicher
// Kontext: Tests, läuft überall.

using Chronos.Kern;

/// <summary>Fenster gehen zu beliebigen Zeiten auf und zu und blenden danach noch aus, auch während Chronos arbeitet.</summary>
sealed class Fensterwelt : ISystem, IBildschirmAufnahme
{
    /// <summary>Farbe geschützter Fenster. Taucht sie im Video auf, ist etwas durchgerutscht.</summary>
    public const byte Geheim = 201;
    public static readonly TimeSpan Ausblenden = TimeSpan.FromMilliseconds(250);

    public TimeSpan Uhr;
    public List<BildschirmInfo> Schirme = [new("A", "Links", true, new(0, 0, 320, 200)), new("B", "Rechts", false, new(320, 0, 200, 320))];
    public List<Fenster> Offen = [];
    public bool IstGesperrt, KameraKaputt;
    public string? KaputterSchirm;
    private TimeSpan? vorschauWeg;

    /// <summary>Alt+Tab: Solange offen und beim Ausblenden ist überall Geschütztes zu sehen.</summary>
    public void VorschauOeffnen() => Offen.Insert(0, new(1, "explorer.exe", "Explorer", null, new(0, 0, 520, 320), false, true));
    public void VorschauSchliessen() { if (Offen.RemoveAll(f => f.Vorschau) > 0) vorschauWeg = Uhr + Ausblenden; }
    /// <summary>Wird bei jedem Schritt der Uhr aufgerufen.</summary>
    public Action? BeiSchritt;
    private readonly List<(Fenster F, TimeSpan Bis)> blenden = [];

    public void Vergehen(TimeSpan d)
    {
        for (var ende = Uhr + d; Uhr < ende;)
        {
            Uhr += TimeSpan.FromMilliseconds(Math.Min(10, (ende - Uhr).TotalMilliseconds));
            BeiSchritt?.Invoke();
        }
    }

    private readonly Dictionary<nint, TimeSpan> einblenden = [];
    /// <summary>Kommt nach vorne. Bis es ganz da ist, sieht man, was dahinter liegt. Geschütztes ist sofort da, der strengere Fall.</summary>
    public void Oeffnen(Fenster f) { Offen.Insert(0, f); einblenden[f.Handle] = Uhr + Ausblenden; }
    private bool Durchscheinend(Fenster f) => f.AppName != "Geheim" && (!f.Deckt || einblenden.GetValueOrDefault(f.Handle) > Uhr);

    public void Schliessen(Fenster f) { Offen.Remove(f); blenden.Add((f, Uhr + Ausblenden)); }
    public void Verschieben(Fenster f, Rechteck r) { Offen[Offen.IndexOf(f)] = f with { Rahmen = r }; blenden.Add((f, Uhr + Ausblenden)); einblenden[f.Handle] = Uhr + Ausblenden; }

    public IReadOnlyList<BildschirmInfo> Bildschirme() => [.. Schirme];
    public IReadOnlyList<Fenster> Fensterliste() { var l = Offen.ToList(); Vergehen(TimeSpan.FromMilliseconds(5)); return l; }
    public bool Gesperrt() => IstGesperrt;
    public bool Bildschirmschoner() => false;
    public bool AufAkku() => false;

    public Bild Aufnehmen(BildschirmInfo b)
    {
        if (KameraKaputt || KaputterSchirm == b.Id) throw new InvalidOperationException("Kamera kaputt");
        blenden.RemoveAll(x => x.Bis < Uhr);
        var (w, h) = (b.Rahmen.Breite, b.Rahmen.Hoehe);
        var p = new byte[w * h * 4];
        // Hinten beginnen, Ausblendende zuoberst
        foreach (var f in Enumerable.Reverse(Offen).Concat(blenden.Select(x => x.F)))
        {
            if (f.Programm?.StartsWith("app") == true && Durchscheinend(f)) continue;
            var farbe = f.AppName == "Geheim" ? Geheim : (byte)(20 + Math.Abs(f.Handle.GetHashCode() * 37) % 150);
            for (var y = Math.Max(0, f.Rahmen.Y - b.Rahmen.Y); y < Math.Min(h, f.Rahmen.Unten - b.Rahmen.Y); y++)
                for (var x = Math.Max(0, f.Rahmen.X - b.Rahmen.X); x < Math.Min(w, f.Rahmen.Rechts - b.Rahmen.X); x++)
                    p.AsSpan((y * w + x) * 4, 4).Fill(farbe);
        }
        if (Offen.Any(f => f.Vorschau) || Uhr < vorschauWeg) p.AsSpan().Fill(Geheim);
        Vergehen(TimeSpan.FromMilliseconds(30));
        return new Bild(w, h, p);
    }

    public void Dispose() { }
}

sealed class SpeicherVideo : IVideo
{
    public sealed class Schreiber(SpeicherVideo v, string pfad, double start) : IVideoSchreiber
    {
        public double Start => start;
        public double LetztePts { get; private set; }
        public int Frames { get; private set; }
        public bool Zu { get; private set; }
        public double? Anhaengen(Bild bild, double zeit)
        {
            if (v.Kaputt) throw new IOException("Encoder kaputt");
            LetztePts = zeit - start;
            Frames++;
            v.Bilder.Add((pfad, LetztePts, bild));
            File.AppendAllText(pfad, "x");
            return LetztePts;
        }
        public void Abschliessen() => Zu = true;
        public void Dispose() { }
    }

    public bool Kaputt;
    public List<(string Pfad, double Pts, Bild Bild)> Bilder = [];
    public List<Schreiber> Alle = [];
    public string Format => "HEVC";
    public IVideoSchreiber Oeffnen(string pfad, int breite, int hoehe, double start, double qualitaet, int keyframeIntervall)
    {
        var s = new Schreiber(this, pfad, start);
        Alle.Add(s);
        return s;
    }
    public Bild Lesen(string pfad, double pts) => Bilder.First(b => b.Pfad == pfad && Math.Abs(b.Pts - pts) < 0.01).Bild;
}

sealed class FesteErkennung(Func<Bild, string> text) : ITexterkennung
{
    public OcrErgebnis Erkennen(Bild bild) => new([.. text(bild).Split('\n').Select((t, i) => new TextBox(0.1, 0.9 - i * 0.05, 0.5, 0.03, t, 1))]);
}
