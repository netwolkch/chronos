// Farbe.cs – BGRA ↔ NV12 nach BT.709 im begrenzten Bereich (Y 16…235, UV 16…240)
// Kontext: Benutzerkontext, reine Logik. Schreiben und Lesen benutzen dieselbe Matrix, darum stimmen die Farben überein.
// Faktoren mit 16 Bit nach dem Komma.

using Chronos.Kern;

namespace Chronos.Windows;

internal static unsafe class Farbe
{
    private const int Rund = 1 << 15;

    /// <summary>ziel fasst breite × hoehe × 3/2 Bytes, Zeilen lückenlos.</summary>
    public static void NachNv12(Bild bild, byte* ziel)
    {
        int b = bild.Breite, h = bild.Hoehe;
        fixed (byte* quelle = bild.Bgra)
        {
            for (var y = 0; y < h; y++)
            {
                byte* von = quelle + (long)y * b * 4, nach = ziel + (long)y * b;
                for (var x = 0; x < b; x++, von += 4) nach[x] = (byte)(16 + ((von[2] * 11966 + von[1] * 40254 + von[0] * 4064 + Rund) >> 16));
            }
            var uv = ziel + (long)b * h;
            for (var y = 0; y < h; y += 2, uv += b)
            {
                byte* o = quelle + (long)y * b * 4, u = o + b * 4;
                for (var x = 0; x < b; x += 2, o += 8, u += 8)
                {
                    // Summe aus vier Pixeln, darum zwei Bit mehr schieben
                    int bl = o[0] + o[4] + u[0] + u[4], gr = o[1] + o[5] + u[1] + u[5], ro = o[2] + o[6] + u[2] + u[6];
                    uv[x] = (byte)(128 + ((-6596 * ro - 22188 * gr + 28784 * bl + Rund * 4) >> 18));
                    uv[x + 1] = (byte)(128 + ((28784 * ro - 26145 * gr - 2639 * bl + Rund * 4) >> 18));
                }
            }
        }
    }

    public static Bild VonNv12(byte* y0, byte* uv0, int zeile, int breite, int hoehe)
    {
        var daten = GC.AllocateUninitializedArray<byte>(breite * hoehe * 4);
        fixed (byte* d = daten)
            for (var y = 0; y < hoehe; y++)
            {
                byte* hell = y0 + (long)y * zeile, uv = uv0 + (long)(y / 2) * zeile, nach = d + (long)y * breite * 4;
                for (var x = 0; x < breite; x++, nach += 4)
                {
                    int c = (hell[x] - 16) * 76309 + Rund, u = uv[x & ~1] - 128, v = uv[x | 1] - 128;
                    nach[0] = Grenzen((c + 138438 * u) >> 16);
                    nach[1] = Grenzen((c - 13975 * u - 34925 * v) >> 16);
                    nach[2] = Grenzen((c + 117489 * v) >> 16);
                    nach[3] = 255;
                }
            }
        return new(breite, hoehe, daten);
    }

    private static byte Grenzen(int v) => (byte)Math.Clamp(v, 0, 255);
}
