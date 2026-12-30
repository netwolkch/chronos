// SegmentPlaner.cs – wann ein neues Video beginnt, wie es heisst und wie gross es ist
// Kontext: Benutzerkontext, reine Logik. Gleiche Regeln wie Sources/ChronosKern/Speicher/SegmentPlaner.swift,
// gemeinsam/aufnahme.json prüft beide Fassungen. Unterschied: Windows schreibt .mp4 statt .mov.

using System.Globalization;

namespace Chronos.Kern;

public sealed class SegmentPlaner(double dauerMinuten, TimeZoneInfo zone)
{
    private readonly double dauer = Math.Max(60, dauerMinuten * 60);

    /// <summary>Beginn des Zeitblocks (lokale Uhrzeit, damit Blöcke auf :00/:05 liegen). Zeiten in Sekunden seit 1970.</summary>
    public double BlockBeginn(double zeit)
    {
        var tag = Lokal(zeit).Date;
        // In einzelnen Ländern beginnt der Tag der Zeitumstellung erst um 1 Uhr
        while (zone.IsInvalidTime(tag)) tag = tag.AddMinutes(30);
        var mitternacht = new DateTimeOffset(tag, zone.GetUtcOffset(tag)).ToUnixTimeSeconds();
        return mitternacht + Math.Floor((zeit - mitternacht) / dauer) * dauer;
    }

    public bool BrauchtNeues(double? segmentStart, (int, int)? segmentGroesse, double zeit, (int, int) groesse) =>
        segmentStart is not { } s || segmentGroesse != groesse || BlockBeginn(zeit) != BlockBeginn(s);

    /// <summary>Ist das Segment abgelaufen, auch ohne neues Bild?</summary>
    public bool IstAbgelaufen(double segmentStart, double jetzt) => BlockBeginn(jetzt) != BlockBeginn(segmentStart);

    /// <summary>Relativer Pfad, z. B. video/2026-12-20/1110-d1.mp4. Variante 0 = ohne Suffix, 1 = -b, 2 = -c …</summary>
    public string Pfad(double start, string bildschirm, int variante = 0)
    {
        var zeit = Lokal(start).ToString("yyyy-MM-dd'/'HHmm", CultureInfo.InvariantCulture);
        return $"video/{zeit}-{bildschirm}{(variante == 0 ? "" : "-" + (char)('a' + Math.Min(variante, 25)))}.mp4";
    }

    private DateTime Lokal(double zeit) => TimeZoneInfo.ConvertTime(DateTimeOffset.UnixEpoch.AddSeconds(zeit), zone).DateTime;

    /// <summary>Full HD für jeden Bildschirm: kurze Seite 9/16 der Zielbreite, nie vergrössert, beide Masse gerade.</summary>
    public static (int Breite, int Hoehe) ZielGroesse(int breite, int hoehe, int zielBreite)
    {
        if (breite <= 0 || hoehe <= 0) return (2, 2);
        var faktor = Math.Min(1, zielBreite * 9.0 / 16 / Math.Min(breite, hoehe));
        int Gerade(int mass) =>
            Math.Max(2, Math.Min(mass - mass % 2, (int)Math.Round(mass * faktor / 2, MidpointRounding.AwayFromZero) * 2));
        return (Gerade(breite), Gerade(hoehe));
    }
}
