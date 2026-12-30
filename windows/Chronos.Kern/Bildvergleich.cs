// Bildvergleich.cs – dHash mit 1024 Bit und der Entscheid, ob ein Bild gespeichert wird
// Kontext: Benutzerkontext, im Aufnahme-Pfad. Gleiche Regeln wie Sources/ChronosKern/Dedupe,
// gemeinsam/aufnahme.json prüft beide Fassungen.

using System.Numerics;

namespace Chronos.Kern;

/// <summary>Bild auf 33×32 Graustufen verkleinert, je Pixel ein Bit: heller als der rechte Nachbar.</summary>
public sealed class DHash
{
    public const int Breite = 33, Hoehe = 32, BitAnzahl = (Breite - 1) * Hoehe;
    private readonly ulong[] woerter = new ulong[BitAnzahl / 64];

    public DHash(ReadOnlySpan<byte> graustufen)
    {
        if (graustufen.Length != Breite * Hoehe) throw new ArgumentException("dHash braucht 33×32 Pixel");
        var bit = 0;
        for (var y = 0; y < Hoehe; y++)
            for (var x = 0; x < Breite - 1; x++, bit++)
                if (graustufen[y * Breite + x] > graustufen[y * Breite + x + 1]) woerter[bit >> 6] |= 1UL << (bit & 63);
    }

    /// <summary>Anteil unterschiedlicher Bits, 0 = gleich, 1 = alles anders.</summary>
    public double Abstand(DHash o) => woerter.Zip(o.woerter, (a, b) => BitOperations.PopCount(a ^ b)).Sum() / (double)BitAnzahl;

    public override string ToString() => string.Concat(woerter.Select(w => w.ToString("x16")));
}

public enum Entscheid { Verwerfen, Erster, Aenderung, Kontext, Heartbeat }

/// <summary>Entscheidet pro Bildschirm. Verglichen wird mit dem zuletzt GESPEICHERTEN Bild, sonst summieren sich
/// kleine Änderungen nie auf.</summary>
public sealed class AenderungsPruefer(double schwelle, double heartbeat)
{
    private (DHash Hash, string Kontext, double Zeit)? letztes;

    public Entscheid Pruefe(DHash hash, string kontext, double zeit)
    {
        var e = letztes switch
        {
            null => Entscheid.Erster,
            { } l when hash.Abstand(l.Hash) >= schwelle => Entscheid.Aenderung,
            { } l when kontext != l.Kontext => Entscheid.Kontext,
            { } l when zeit - l.Zeit >= heartbeat => Entscheid.Heartbeat,
            _ => Entscheid.Verwerfen,
        };
        if (e != Entscheid.Verwerfen) letztes = (hash, kontext, zeit);
        return e;
    }

    /// <summary>Nach Pause oder Sperre: Das nächste Bild gilt wieder als erstes.</summary>
    public void Zuruecksetzen() => letztes = null;
}
