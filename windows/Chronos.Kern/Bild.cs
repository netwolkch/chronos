// Bild.cs – Schwärzen, Verkleinern und dHash eines Bilds im Arbeitsspeicher
// Kontext: Benutzerkontext, im Aufnahme-Pfad. Alle 2 s ein Bild mit bis zu 15 Mio. Pixeln, darum ohne Zwischenbilder.

using System.Runtime.InteropServices;

namespace Chronos.Kern;

public sealed partial class Bild
{
    /// <summary>Übermalt ein Rechteck schwarz. Koordinaten im Bild, was übersteht, wird abgeschnitten.</summary>
    public void Schwaerzen(Rechteck r)
    {
        var (von, bis) = (Math.Max(0, r.X), Math.Min(Breite, r.Rechts));
        if (von >= bis) return;
        var pixel = MemoryMarshal.Cast<byte, uint>(Bgra.AsSpan());
        for (var y = Math.Max(0, r.Y); y < Math.Min(Hoehe, r.Unten); y++) pixel.Slice(y * Breite + von, bis - von).Fill(0xFF000000);
    }

    /// <summary>Verkleinert mit Mittelung über die Fläche, damit Text lesbar bleibt. Vergrössert nie.</summary>
    public Bild Verkleinern(int breite, int hoehe)
    {
        if (breite == Breite && hoehe == Hoehe) return this;
        if (breite > Breite || hoehe > Hoehe || breite < 1 || hoehe < 1) throw new ArgumentException("Nur verkleinern");
        var (x, y) = (Gewichte(Breite, breite), Gewichte(Hoehe, hoehe));
        var ziel = new byte[breite * hoehe * 4];
        // Eine Stelle mehr, weil die letzte Quellspalte noch auf die nächste Zielspalte zeigt (mit Gewicht 0)
        var zeile = new int[(breite + 1) * 3];
        var (aktuell, naechste) = (new long[breite * 3], new long[breite * 3]);
        for (var sy = 0; sy < Hoehe; sy++)
        {
            Array.Clear(zeile);
            var quelle = Bgra.AsSpan(sy * Breite * 4, Breite * 4);
            for (var sx = 0; sx < Breite; sx++)
            {
                var (g, i, w0) = (sx * 4, x.Ziel[sx] * 3, x.Anteil[sx]);
                var w1 = 256 - w0;
                int b = quelle[g], gr = quelle[g + 1], r = quelle[g + 2];
                zeile[i] += b * w0; zeile[i + 1] += gr * w0; zeile[i + 2] += r * w0;
                zeile[i + 3] += b * w1; zeile[i + 4] += gr * w1; zeile[i + 5] += r * w1;
            }
            var (dy, v0) = (y.Ziel[sy], y.Anteil[sy]);
            for (var i = 0; i < aktuell.Length; i++)
            {
                aktuell[i] += (long)zeile[i] * v0;
                naechste[i] += (long)zeile[i] * (256 - v0);
            }
            if (sy + 1 < Hoehe && y.Ziel[sy + 1] == dy) continue;
            for (var dx = 0; dx < breite; dx++)
            {
                var teiler = (long)x.Summe[dx] * y.Summe[dy];
                var z = (dy * breite + dx) * 4;
                for (var k = 0; k < 3; k++) ziel[z + k] = (byte)((aktuell[dx * 3 + k] + teiler / 2) / teiler);
                ziel[z + 3] = 255;
            }
            (aktuell, naechste) = (naechste, aktuell);
            Array.Clear(naechste);
        }
        return new Bild(breite, hoehe, ziel);
    }

    /// <summary>Für jede Quellspalte die Zielspalte und ihr Anteil daran (0…256), der Rest geht an die nächste.</summary>
    private static (int[] Ziel, int[] Anteil, int[] Summe) Gewichte(int quelle, int ziel)
    {
        var (z, a, s) = (new int[quelle], new int[quelle], new int[ziel + 1]);
        for (var i = 0; i < quelle; i++)
        {
            z[i] = (int)((long)i * ziel / quelle);
            // Ende der Quellspalte in Zielspalten, mal 256
            var grenze = (long)(z[i] + 1) * quelle;
            a[i] = (long)(i + 1) * ziel <= grenze ? 256 : (int)((grenze - (long)i * ziel) * 256 / ziel);
            s[z[i]] += a[i];
            s[z[i] + 1] += 256 - a[i];
        }
        return (z, a, s);
    }

    public DHash Hash()
    {
        if (Breite < DHash.Breite || Hoehe < DHash.Hoehe) throw new ArgumentException("Bild zu klein");
        var klein = Verkleinern(DHash.Breite, DHash.Hoehe).Bgra;
        var grau = new byte[DHash.Breite * DHash.Hoehe];
        for (var i = 0; i < grau.Length; i++) grau[i] = (byte)((klein[i * 4] * 29 + klein[i * 4 + 1] * 150 + klein[i * 4 + 2] * 77) >> 8);
        return new DHash(grau);
    }
}
