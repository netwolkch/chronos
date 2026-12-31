// Zeitstrahl.cs – Rechnen für Zeitleiste und Bildansicht: Abschnitte, Sicht, Marken, Fundstellen, Lage des Bilds
// Kontext: Benutzerkontext, reine Logik ohne Oberfläche. Regeln wie ZeitleisteModell und FrameAnsicht auf dem Mac.

using System.Globalization;
using System.Text;

namespace Chronos.Kern;

/// <summary>Zusammenhängende Zeit in derselben App, für die Farbleiste.</summary>
public sealed record AppAbschnitt(double Von, double Bis, string? AppName, string? Programm)
{
    public string? Schluessel => Programm ?? AppName;
}

public static class Zeitstrahl
{
    /// <summary>Lücke zwischen zwei Bildern in Sekunden, ab der die Leiste leer bleibt (Pause, Sperre, Gerät aus).</summary>
    public const double Luecke = 150;

    /// <param name="frames">Zeitlich sortiert, wie Leser.Frames liefert.</param>
    public static List<AppAbschnitt> Abschnitte(IReadOnlyList<FrameInfo> frames)
    {
        var liste = new List<AppAbschnitt>();
        if (frames.Count == 0) return liste;
        var (start, letzter) = (frames[0], frames[0]);
        foreach (var f in frames.Skip(1))
        {
            var luecke = f.Zeit - letzter.Zeit > Luecke;
            if (luecke || (f.Programm ?? f.AppName) != (letzter.Programm ?? letzter.AppName))
            {
                liste.Add(new(start.Zeit, luecke ? letzter.Zeit + 2 : f.Zeit, start.AppName, start.Programm));
                start = f;
            }
            letzter = f;
        }
        liste.Add(new(start.Zeit, letzter.Zeit + 2, start.AppName, start.Programm));
        return liste;
    }

    /// <summary>Index des nächstgelegenen Bilds, -1 ohne Bilder.</summary>
    public static int Naechster(IReadOnlyList<FrameInfo> frames, double t)
    {
        if (frames.Count == 0) return -1;
        var i = Erster(frames.Count - 1, k => frames[k].Zeit >= t);
        return i > 0 && t - frames[i - 1].Zeit < Math.Abs(frames[i].Zeit - t) ? i - 1 : i;
    }

    /// <summary>Index des ersten Abschnitts, der bei t oder später endet. Anzahl, wenn es keinen gibt.</summary>
    public static int ErsterAb(IReadOnlyList<AppAbschnitt> abschnitte, double t) => Erster(abschnitte.Count, k => abschnitte[k].Bis >= t);

    public static AppAbschnitt? AbschnittBei(IReadOnlyList<AppAbschnitt> abschnitte, double t)
    {
        // Endet einer genau, wo der nächste beginnt, gilt der nächste
        var i = Erster(abschnitte.Count, k => abschnitte[k].Von > t) - 1;
        return i >= 0 && t <= abschnitte[i].Bis + Luecke / 2 ? abschnitte[i] : null;
    }

    /// <summary>Beginn des nächsten (richtung > 0) oder vorherigen Abschnitts.</summary>
    public static double? Wechsel(IReadOnlyList<AppAbschnitt> abschnitte, double t, int richtung)
    {
        var i = richtung > 0 ? Erster(abschnitte.Count, k => abschnitte[k].Von > t + 0.5)
                             : Erster(abschnitte.Count, k => abschnitte[k].Von >= t - 0.5) - 1;
        return i >= 0 && i < abschnitte.Count ? abschnitte[i].Von : null;
    }

    /// <summary>Neuestes Bild, das schon lesbar ist. Ist keines lesbar, gilt das letzte. null ohne Bilder.</summary>
    /// <remarks>Lesen dauert. Darum in wachsenden Schritten zurück und dann eingrenzen statt Bild für Bild.</remarks>
    public static async Task<int?> LetzterLesbarer(IReadOnlyList<FrameInfo> frames, double jetzt, Func<FrameInfo, Task<bool>> lesbar)
    {
        if (frames.Count == 0) return null;
        async Task<bool> Geht(int i) => !frames[i].WirdNochGeschrieben(jetzt) || await lesbar(frames[i]);
        var (gut, schlecht) = (frames.Count - 1, frames.Count);
        for (var schritt = 1; !await Geht(gut); schritt *= 2)
        {
            if (gut == 0) return frames.Count - 1;
            schlecht = gut;
            gut = Math.Max(0, gut - schritt);
        }
        while (schlecht - gut > 1)
        {
            var mitte = (gut + schlecht) / 2;
            if (await Geht(mitte)) gut = mitte; else schlecht = mitte;
        }
        return gut;
    }

    /// <summary>Uhrzeiten für die Skala, auf volle Schritte in lokaler Zeit, mit mindestens abstand Punkten dazwischen.</summary>
    public static List<double> Marken(ZeitSicht sicht, double breite, double abstand = 56, TimeZoneInfo? zone = null)
    {
        var marken = new List<double>();
        if (sicht.Breite <= 0 || breite <= 0) return marken;
        double[] schritte = [60, 300, 900, 1800, 3600, 7200, 10800, 21600];
        var schritt = schritte.FirstOrDefault(s => s / sicht.Breite * breite >= abstand, 21600);
        var versatz = (zone ?? TimeZoneInfo.Local).GetUtcOffset(DateTimeOffset.UnixEpoch.AddSeconds(sicht.Von)).TotalSeconds;
        for (var t = Math.Ceiling((sicht.Von + versatz) / schritt) * schritt - versatz; t <= sicht.Bis; t += schritt) marken.Add(t);
        return marken;
    }

    /// <summary>Schmalere Abschnitte bekommen kein Symbol, die Zuordnung wäre nicht mehr erkennbar.</summary>
    public const double SymbolMindestbreite = 6;

    /// <summary>Setzt die App-Symbole mittig unter ihren Abschnitt, die breitesten zuerst. Was ein gesetztes Symbol berühren würde, fällt weg.</summary>
    /// <param name="spannen">Sichtbarer Teil der Abschnitte in Punkten, von links nach rechts.</param>
    /// <returns>Index des Abschnitts und Mitte des Symbols, von links nach rechts.</returns>
    /// <remarks>Gleiche Regeln wie Symbolreihe.swift auf dem Mac.</remarks>
    public static List<(int Index, double Mitte)> Symbolreihe(IReadOnlyList<(double Von, double Bis)> spannen, double breite, double symbol, double abstand = 3)
    {
        var gesetzt = new List<(int Index, double Mitte)>();
        if (breite < symbol) return gesetzt;
        // OrderBy ist stabil: Bei gleicher Breite gilt der linke zuerst
        foreach (var i in Enumerable.Range(0, spannen.Count).Where(i => spannen[i].Bis - spannen[i].Von >= SymbolMindestbreite)
                     .OrderByDescending(i => spannen[i].Bis - spannen[i].Von))
        {
            var mitte = Math.Clamp((spannen[i].Von + spannen[i].Bis) / 2, symbol / 2, breite - symbol / 2);
            if (gesetzt.All(g => Math.Abs(g.Mitte - mitte) >= symbol + abstand)) gesetzt.Add((i, mitte));
        }
        gesetzt.Sort((a, b) => a.Mitte.CompareTo(b.Mitte));
        return gesetzt;
    }

    /// <summary>Stabile Nummer pro App (FNV-1a, wie auf dem Mac). GetHashCode ist in jedem Prozess anders.</summary>
    public static int Farbnummer(string schluessel, int anzahl)
    {
        var h = 0xcbf29ce484222325UL;
        foreach (var b in Encoding.UTF8.GetBytes(schluessel)) h = unchecked((h ^ b) * 0x100000001b3UL);
        return (int)(h % (ulong)anzahl);
    }

    /// <summary>Kleinster Index in 0..anzahl, für den die Bedingung gilt (binäre Suche), sonst anzahl.</summary>
    private static int Erster(int anzahl, Func<int, bool> gilt)
    {
        var (von, bis) = (0, anzahl);
        while (von < bis)
        {
            var mitte = (von + bis) / 2;
            if (gilt(mitte)) bis = mitte; else von = mitte + 1;
        }
        return von;
    }
}

/// <summary>Sichtbarer Ausschnitt der Zeitleiste in Sekunden.</summary>
public readonly record struct ZeitSicht(double Von, double Bis)
{
    public double Breite => Bis - Von;
    public double X(double t, double breite) => Breite > 0 ? (t - Von) / Breite * breite : 0;
    public double Zeit(double x, double breite) => Von + Math.Clamp(x / Math.Max(1, breite), 0, 1) * Breite;

    /// <summary>Die aufgenommene Zeit mit etwas Rand, mindestens eine halbe Stunde.</summary>
    public static ZeitSicht Passend(double erste, double letzte, double tagVon, double tagBis)
    {
        var rand = Math.Max(600, (letzte - erste) * 0.03);
        var von = Math.Max(tagVon, erste - rand);
        return new ZeitSicht(von, Math.Max(letzte + rand, von + 1800)).Klemmen(tagVon, tagBis);
    }

    /// <param name="faktor">Unter 1 mehr Details, über 1 weniger.</param>
    /// <param name="mitte">Zeit, die an ihrer Stelle bleibt.</param>
    public ZeitSicht Zoomen(double faktor, double mitte, double tagVon, double tagBis)
    {
        if (Breite <= 0) return this;
        var neu = Math.Min(tagBis - tagVon, Math.Max(120, Breite * faktor));
        var von = mitte - (mitte - Von) / Breite * neu;
        return new ZeitSicht(von, von + neu).Klemmen(tagVon, tagBis);
    }

    public ZeitSicht Verschieben(double sekunden, double tagVon, double tagBis) =>
        new ZeitSicht(Von + sekunden, Bis + sekunden).Klemmen(tagVon, tagBis);

    /// <summary>Rückt nur, wenn t ausserhalb liegt.</summary>
    public ZeitSicht Zeigen(double t, double tagVon, double tagBis) =>
        t >= Von && t <= Bis ? this : Verschieben(t - (Von + Bis) / 2, tagVon, tagBis);

    private ZeitSicht Klemmen(double tagVon, double tagBis)
    {
        var breite = Math.Min(Breite, tagBis - tagVon);
        var von = Math.Clamp(Von, tagVon, tagBis - breite);
        return new(von, von + breite);
    }
}

/// <summary>Suchbegriffe in erkannten Zeilen und Auszügen finden.</summary>
public static class Textfund
{
    /// <summary>Bereiche der Begriffe als Anteil 0…1 der Zeile. Geschätzt über die Zeichen, die Texterkennung liefert nur Zeilen.</summary>
    public static List<(double Von, double Bis)> Bereiche(string zeile, IEnumerable<string> begriffe)
    {
        var text = Einfach(zeile);
        var liste = new List<(double, double)>();
        foreach (var b in begriffe.Select(Einfach).Where(b => b.Length > 0))
            for (var i = text.IndexOf(b, StringComparison.Ordinal); i >= 0; i = text.IndexOf(b, i + b.Length, StringComparison.Ordinal))
                liste.Add(((double)i / text.Length, (double)(i + b.Length) / text.Length));
        return liste;
    }

    /// <summary>Begriffe, die im Bild als Ganzes vorkommen, bleiben ganz. Die übrigen werden in Wörter zerlegt.</summary>
    public static List<string> Begriffe(IReadOnlyList<TextBox> boxen, IEnumerable<string> hervorheben)
    {
        List<string>? zeilen = null;
        return [.. hervorheben.SelectMany(b =>
        {
            zeilen ??= [.. boxen.Select(z => Einfach(z.T))];
            var e = Einfach(b);
            return zeilen.Any(z => z.Contains(e, StringComparison.Ordinal)) ? [b] : Suchanfrage.Woerter(b);
        })];
    }

    /// <summary>Auszug mit \u0002…\u0003 in Teile mit und ohne Hervorhebung zerlegt.</summary>
    public static List<(string Text, bool Markiert)> Auszug(string auszug)
    {
        var teile = new List<(string, bool)>();
        var (start, markiert) = (0, false);
        for (var i = 0; i <= auszug.Length; i++)
        {
            if (i < auszug.Length && auszug[i] is not ('\u0002' or '\u0003')) continue;
            if (i > start) teile.Add((auszug[start..i], markiert));
            if (i < auszug.Length) markiert = auszug[i] == '\u0002';
            start = i + 1;
        }
        return teile;
    }

    /// <summary>Klein und ohne Akzente, wie der Index vergleicht.</summary>
    private static string Einfach(string s)
    {
        s = s.ToLowerInvariant();
        try { s = s.Normalize(NormalizationForm.FormD); }
        catch (ArgumentException) { return s; } // halbes Ersatzzeichenpaar
        return string.Concat(s.Where(c => CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark));
    }
}

/// <summary>Lage eines Bilds in seiner Fläche. Zoom 1 = ganz sichtbar. MitteX/MitteY ist die Stelle im Bild (0…1), die in der Mitte liegt.</summary>
public readonly record struct Bildlage(double BildBreite, double BildHoehe, double Breite, double Hoehe, double Zoom = 1, double MitteX = 0.5, double MitteY = 0.5)
{
    /// <summary>Punkte pro Bildpixel.</summary>
    public double Massstab => Einpassen * Zoom;
    /// <summary>Massstab bei Zoom 1.</summary>
    public double Einpassen => BildBreite > 0 && BildHoehe > 0 ? Math.Max(0, Math.Min(Breite / BildBreite, Hoehe / BildHoehe)) : 0;
    public double B => BildBreite * Massstab;
    public double H => BildHoehe * Massstab;
    public double X => Breite / 2 - Klemmen(MitteX, Breite, B) * B;
    public double Y => Hoehe / 2 - Klemmen(MitteY, Hoehe, H) * H;

    /// <summary>Zoomt so, dass die Stelle unter (x, y) dort bleibt.</summary>
    public Bildlage ZoomAuf(double zoom, double x, double y)
    {
        if (B <= 0 || H <= 0) return this;
        var (nx, ny) = ((x - X) / B, (y - Y) / H);
        var neu = this with { Zoom = Math.Clamp(zoom, 1, 16) };
        return (neu with { MitteX = nx - (x - Breite / 2) / neu.B, MitteY = ny - (y - Hoehe / 2) / neu.H }).Geklemmt;
    }

    public Bildlage Verschoben(double dx, double dy) =>
        B <= 0 || H <= 0 ? this : (Geklemmt with { MitteX = Geklemmt.MitteX - dx / B, MitteY = Geklemmt.MitteY - dy / H }).Geklemmt;

    private Bildlage Geklemmt => this with { MitteX = Klemmen(MitteX, Breite, B), MitteY = Klemmen(MitteY, Hoehe, H) };

    /// <summary>Kein leerer Rand, solange das Bild grösser als die Fläche ist. Sonst mittig.</summary>
    private static double Klemmen(double mitte, double flaeche, double bild)
    {
        if (bild <= flaeche) return 0.5;
        var halb = flaeche / 2 / bild;
        return Math.Clamp(mitte, halb, 1 - halb);
    }
}

/// <summary>Kleiner Zwischenspeicher, wirft das am längsten Unbenutzte weg. Nicht threadsicher.</summary>
public sealed class LruSpeicher<TKey, TWert>(int hoechstens) where TKey : notnull where TWert : class
{
    private readonly Dictionary<TKey, LinkedListNode<(TKey Key, TWert Wert)>> knoten = [];
    private readonly LinkedList<(TKey Key, TWert Wert)> reihe = [];

    public TWert? Holen(TKey key)
    {
        if (!knoten.TryGetValue(key, out var k)) return null;
        reihe.Remove(k);
        reihe.AddFirst(k);
        return k.Value.Wert;
    }

    public void Leeren() { knoten.Clear(); reihe.Clear(); }

    public void Setzen(TKey key, TWert wert)
    {
        if (knoten.Remove(key, out var alt)) reihe.Remove(alt);
        knoten[key] = reihe.AddFirst((key, wert));
        if (knoten.Count <= hoechstens) return;
        knoten.Remove(reihe.Last!.Value.Key);
        reihe.RemoveLast();
    }
}
