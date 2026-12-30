// OcrErgebnis.cs – erkannter Text mit Boxen, Format von frame.boxes wie in docs/boxes.md
// Kontext: Benutzerkontext, reine Logik.

using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Chronos.Kern;

public sealed class OcrErgebnis(IReadOnlyList<TextBox> boxen)
{
    public IReadOnlyList<TextBox> Boxen { get; } = [.. boxen.Select(b => new TextBox(
        Math.Round(b.X, 4), Math.Round(b.Y, 4), Math.Round(b.W, 4), Math.Round(b.H, 4), b.T, Math.Round(b.C, 2)))];

    /// <summary>Volltext in Lesereihenfolge: oben nach unten, innerhalb einer Zeile links nach rechts.</summary>
    public string Text
    {
        get
        {
            var zeilen = new List<List<TextBox>>();
            foreach (var b in Boxen.OrderByDescending(b => b.Y).ThenBy(b => b.X))
            {
                var erste = zeilen.Count > 0 ? zeilen[^1][0] : null;
                if (erste is not null && Math.Abs(erste.Y - b.Y) <= Math.Min(erste.H, b.H) / 2) zeilen[^1].Add(b);
                else zeilen.Add([b]);
            }
            return string.Join("\n", zeilen.SelectMany(z => z.OrderBy(b => b.X)).Select(b => b.T));
        }
    }

    /// <summary>SHA-256 des Volltexts, die ersten 16 Hex-Zeichen.</summary>
    public string TextHash => Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(Text)))[..16];

    public byte[] BoxesJson() => JsonSerializer.SerializeToUtf8Bytes(Boxen, Json.Kompakt);
    public static OcrErgebnis AusJson(byte[] daten) => new(JsonSerializer.Deserialize<List<TextBox>>(daten, Json.Kompakt) ?? []);
}
