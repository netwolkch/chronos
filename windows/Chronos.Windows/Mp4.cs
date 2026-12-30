// Mp4.cs – schreibt und liest unsere MP4-Dateien: ein Fragment (moof + mdat) pro Bild
// Kontext: Benutzerkontext, reine Logik ohne Windows-Aufrufe.
//
// Warum selbst: Der fragmentierte MP4-Schreiber von Media Foundation (FMPEG4) nimmt kein HEVC an und schreibt
// keine Startzeiten (tfdt) in die Fragmente. Bei Abständen von 2 bis 60 s wären die Zeiten nicht verlässlich.
// So ist jedes Bild sofort nach dem Schreiben lesbar, auch nach einem Absturz, und die Zeit ist auf die Mikrosekunde genau.
// Zum Lesen baut Auszug() aus wenigen Bildern eine gewöhnliche MP4-Datei im Arbeitsspeicher.

using System.Buffers.Binary;
using System.Text;

namespace Chronos.Windows;

/// <param name="Position">Stelle der Bilddaten in der Datei.</param>
internal readonly record struct Mp4Bild(double Pts, long Position, int Laenge, bool Schluessel);

/// <param name="Stsd">Beschreibung des Videos (stsd-Box) mit den Parametern für den Decoder.</param>
internal sealed record Mp4Inhalt(byte[] Stsd, int Breite, int Hoehe, IReadOnlyList<Mp4Bild> Bilder);

internal static class Mp4
{
    private const uint Takt = 1_000_000;

    // MARK: Bitstrom

    /// <summary>NAL-Einheiten eines Annex-B-Stroms, ohne Startcodes.</summary>
    public static List<Range> Einheiten(ReadOnlySpan<byte> strom)
    {
        var liste = new List<Range>();
        var start = -1;
        for (var i = 0; i + 2 < strom.Length;)
        {
            if (strom[i + 2] > 1) { i += 3; continue; }
            if (strom[i] != 0 || strom[i + 1] != 0 || strom[i + 2] != 1) { i++; continue; }
            if (start >= 0) Anfuegen(strom, i);
            start = i += 3;
        }
        if (start >= 0) Anfuegen(strom, strom.Length);
        return liste;

        void Anfuegen(ReadOnlySpan<byte> s, int ende)
        {
            while (ende > start && s[ende - 1] == 0) ende--; // Füllbytes und die vierte Stelle des Startcodes
            if (ende > start) liste.Add(start..ende);
        }
    }

    private static int Art(bool hevc, byte erstes) => hevc ? (erstes >> 1) & 0x3F : erstes & 0x1F;
    private static bool IstParameter(bool hevc, int art) => hevc ? art is 32 or 33 or 34 : art is 7 or 8;
    private static bool IstSchluessel(bool hevc, int art) => hevc ? art is >= 16 and <= 21 : art == 5;
    private static bool IstTrenner(bool hevc, int art) => art == (hevc ? 35 : 9);

    /// <summary>Parametersätze (VPS, SPS, PPS) ohne Doppelte.</summary>
    public static List<byte[]> Parameter(bool hevc, ReadOnlySpan<byte> strom)
    {
        var liste = new List<byte[]>();
        foreach (var r in Einheiten(strom))
        {
            var nal = strom[r];
            if (!IstParameter(hevc, Art(hevc, nal[0]))) continue;
            var kopie = nal.ToArray();
            if (!liste.Any(p => p.AsSpan().SequenceEqual(kopie))) liste.Add(kopie);
        }
        return liste;
    }

    /// <summary>Annex B → Längenangaben statt Startcodes. Die Parametersätze stehen im Kopf der Datei und fallen hier weg.</summary>
    public static (byte[] Daten, bool Schluessel) Umpacken(bool hevc, ReadOnlySpan<byte> strom)
    {
        var p = new Puffer();
        var schluessel = false;
        foreach (var r in Einheiten(strom))
        {
            var nal = strom[r];
            var art = Art(hevc, nal[0]);
            if (IstParameter(hevc, art) || IstTrenner(hevc, art)) continue;
            schluessel |= IstSchluessel(hevc, art);
            p.U32((uint)nal.Length);
            p.Bytes(nal);
        }
        return (p.Daten(), schluessel);
    }

    // MARK: Boxen

    private sealed class Puffer
    {
        private readonly MemoryStream s = new();
        public int Laenge => (int)s.Length;
        public byte[] Daten() => s.ToArray();
        public void Bytes(ReadOnlySpan<byte> b) => s.Write(b);
        public void Null(int anzahl) => s.Write(new byte[anzahl]);
        public void U8(int v) => s.WriteByte((byte)v);
        public void U16(int v) { Span<byte> b = stackalloc byte[2]; BinaryPrimitives.WriteUInt16BigEndian(b, (ushort)v); s.Write(b); }
        public void U32(uint v) { Span<byte> b = stackalloc byte[4]; BinaryPrimitives.WriteUInt32BigEndian(b, v); s.Write(b); }
        public void U64(ulong v) { Span<byte> b = stackalloc byte[8]; BinaryPrimitives.WriteUInt64BigEndian(b, v); s.Write(b); }
        public void Text(string t) => s.Write(Encoding.ASCII.GetBytes(t));

        public void Box(string typ, Action inhalt)
        {
            var start = s.Length;
            U32(0);
            Text(typ);
            inhalt();
            var ende = s.Length;
            s.Position = start;
            U32((uint)(ende - start));
            s.Position = ende;
        }

        /// <summary>Box mit Version und Flags.</summary>
        public void Voll(string typ, int version, uint flags, Action inhalt) => Box(typ, () => { U32((uint)version << 24 | flags); inhalt(); });
    }

    public static byte[] Beschreibung(bool hevc, int breite, int hoehe, List<byte[]> parameter)
    {
        byte[][] Von(int art) => [.. parameter.Where(n => Art(hevc, n[0]) == art)];
        var sps = Von(hevc ? 33 : 7);
        var pps = Von(hevc ? 34 : 8);
        if (sps.Length == 0 || pps.Length == 0 || hevc && Von(32).Length == 0) throw new InvalidDataException("Encoder liefert keine Parametersätze");
        var p = new Puffer();
        p.Voll("stsd", 0, 0, () =>
        {
            p.U32(1);
            p.Box(hevc ? "hvc1" : "avc1", () =>
            {
                p.Null(6); p.U16(1); p.Null(16);
                p.U16(breite); p.U16(hoehe);
                p.U32(0x00480000); p.U32(0x00480000); p.U32(0); // 72 dpi
                p.U16(1); p.Null(32); p.U16(24); p.U16(0xFFFF);
                if (hevc) p.Box("hvcC", () =>
                {
                    // Profil und Stufe stehen am Anfang des SPS, dafür zuerst die Schutzbytes (00 00 03) entfernen
                    var s = OhneSchutz(sps[0]);
                    if (s.Length < 15) throw new InvalidDataException("SPS zu kurz");
                    p.U8(1);
                    p.Bytes(s.AsSpan(3, 12));
                    p.U16(0xF000); p.U8(0xFC); p.U8(0xFD); p.U8(0xF8); p.U8(0xF8); // 4:2:0, 8 Bit
                    p.U16(0);
                    p.U8((((s[2] >> 1) & 7) + 1) << 3 | (s[2] & 1) << 2 | 3);
                    p.U8(3);
                    foreach (var art in (int[])[32, 33, 34])
                    {
                        var saetze = Von(art);
                        p.U8(0x80 | art); p.U16(saetze.Length);
                        foreach (var n in saetze) { p.U16(n.Length); p.Bytes(n); }
                    }
                });
                else p.Box("avcC", () =>
                {
                    p.U8(1); p.Bytes(sps[0].AsSpan(1, 3)); p.U8(0xFF);
                    p.U8(0xE0 | sps.Length); foreach (var n in sps) { p.U16(n.Length); p.Bytes(n); }
                    p.U8(pps.Length); foreach (var n in pps) { p.U16(n.Length); p.Bytes(n); }
                    if (sps[0][1] is 100 or 110 or 122 or 144) { p.U8(0xFD); p.U8(0xF8); p.U8(0xF8); p.U8(0); }
                });
                p.Box("colr", () => { p.Text("nclx"); p.U16(1); p.U16(1); p.U16(1); p.U8(0); }); // BT.709, begrenzter Bereich
            });
        });
        return p.Daten();
    }

    private static byte[] OhneSchutz(byte[] nal)
    {
        var aus = new List<byte>(nal.Length);
        foreach (var b in nal)
            if (!(b == 3 && aus.Count >= 2 && aus[^1] == 0 && aus[^2] == 0)) aus.Add(b);
        return [.. aus];
    }

    /// <summary>ftyp und moov. tabellen schreibt den Inhalt von stts bis stco, null = fragmentierte Datei.</summary>
    private static void Kopf(Puffer p, byte[] stsd, int breite, int hoehe, uint takt, uint dauer, Action? tabellen)
    {
        void Matrix() { foreach (var v in (uint[])[0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000]) p.U32(v); }
        p.Box("ftyp", () => { p.Text("isom"); p.U32(0x200); p.Text(tabellen is null ? "isomiso5iso6mp41" : "isomiso2mp41mp42"); });
        p.Box("moov", () =>
        {
            p.Voll("mvhd", 0, 0, () =>
            {
                p.Null(8); p.U32(takt); p.U32(dauer); p.U32(0x10000); p.U16(0x100); p.Null(10); Matrix(); p.Null(24); p.U32(2);
            });
            p.Box("trak", () =>
            {
                p.Voll("tkhd", 0, 7, () =>
                {
                    p.Null(8); p.U32(1); p.U32(0); p.U32(dauer); p.Null(16); Matrix(); p.U32((uint)breite << 16); p.U32((uint)hoehe << 16);
                });
                p.Box("mdia", () =>
                {
                    p.Voll("mdhd", 0, 0, () => { p.Null(8); p.U32(takt); p.U32(dauer); p.U16(0x55C4); p.U16(0); });
                    p.Voll("hdlr", 0, 0, () => { p.U32(0); p.Text("vide"); p.Null(12); p.Text("Video"); p.U8(0); });
                    p.Box("minf", () =>
                    {
                        p.Voll("vmhd", 0, 1, () => p.Null(8));
                        p.Box("dinf", () => p.Voll("dref", 0, 0, () => { p.U32(1); p.Voll("url ", 0, 1, () => { }); }));
                        p.Box("stbl", () =>
                        {
                            p.Bytes(stsd);
                            if (tabellen is not null) { tabellen(); return; }
                            p.Voll("stts", 0, 0, () => p.U32(0));
                            p.Voll("stsc", 0, 0, () => p.U32(0));
                            p.Voll("stsz", 0, 0, () => p.Null(8));
                            p.Voll("stco", 0, 0, () => p.U32(0));
                        });
                    });
                });
            });
            if (tabellen is null) p.Box("mvex", () => p.Voll("trex", 0, 0, () => { p.U32(1); p.U32(1); p.Null(12); }));
        });
    }

    public static byte[] Dateikopf(byte[] stsd, int breite, int hoehe)
    {
        var p = new Puffer();
        Kopf(p, stsd, breite, hoehe, Takt, 0, null);
        return p.Daten();
    }

    /// <summary>Ein Bild als Fragment. Die Dauer steht an DauerStelle und wird nachgetragen, sobald das nächste Bild kommt.</summary>
    public static (byte[] Daten, int DauerStelle) Fragment(uint nummer, double pts, bool schluessel, byte[] bild)
    {
        var p = new Puffer();
        void Moof(uint laenge) => p.Box("moof", () =>
        {
            p.Voll("mfhd", 0, 0, () => p.U32(nummer));
            p.Box("traf", () =>
            {
                p.Voll("tfhd", 0, 0x020000, () => p.U32(1)); // Stellen gelten ab moof
                p.Voll("tfdt", 1, 0, () => p.U64((ulong)Math.Round(pts * Takt)));
                p.Voll("trun", 0, 0x000701, () =>
                {
                    p.U32(1); p.U32(laenge + 8); p.U32(Takt / 2); p.U32((uint)bild.Length); p.U32(schluessel ? 0x02000000u : 0x01010000u);
                });
            });
        });
        Moof(0);
        var moof = (uint)p.Laenge;
        p = new Puffer();
        Moof(moof);
        p.Box("mdat", () => p.Bytes(bild));
        return (p.Daten(), (int)moof - 12);
    }

    public static byte[] Dauer(double sekunden)
    {
        var b = new byte[4];
        BinaryPrimitives.WriteUInt32BigEndian(b, (uint)Math.Clamp(Math.Round(sekunden * Takt), 1, uint.MaxValue));
        return b;
    }

    /// <summary>Verzeichnis einer Datei, auch einer noch offenen. Ein angefangenes Fragment am Schluss zählt nicht.</summary>
    public static Mp4Inhalt Inhalt(Stream datei)
    {
        byte[]? stsd = null;
        byte[]? moof = null;
        var bilder = new List<Mp4Bild>();
        var kopf = new byte[8];
        var laenge = datei.Length;
        for (long stelle = 0; stelle + 8 <= laenge;)
        {
            datei.Position = stelle;
            datei.ReadExactly(kopf);
            var groesse = BinaryPrimitives.ReadUInt32BigEndian(kopf);
            var typ = Encoding.ASCII.GetString(kopf, 4, 4);
            if (groesse < 8 || stelle + groesse > laenge) break;
            if (typ is "moov" or "moof")
            {
                var inhalt = new byte[groesse - 8];
                datei.ReadExactly(inhalt);
                if (typ == "moof") moof = inhalt;
                else stsd = Finden(inhalt, "trak", "mdia", "minf", "stbl", "stsd").ToArray();
            }
            else if (typ == "mdat" && moof is not null)
            {
                var zeit = Finden(moof, "traf", "tfdt");
                var lauf = Finden(moof, "traf", "trun");
                if (zeit.Length != 20 || lauf.Length != 32) throw new InvalidDataException("Fragment nicht von Chronos");
                bilder.Add(new(BinaryPrimitives.ReadUInt64BigEndian(zeit[12..]) / (double)Takt, stelle + 8, (int)groesse - 8,
                               (BinaryPrimitives.ReadUInt32BigEndian(lauf[28..]) & 0x00010000) == 0));
                moof = null;
            }
            stelle += groesse;
        }
        if (stsd is null || stsd.Length < 52) throw new InvalidDataException("Video hat noch keinen Kopf");
        return new(stsd, BinaryPrimitives.ReadUInt16BigEndian(stsd.AsSpan(48)), BinaryPrimitives.ReadUInt16BigEndian(stsd.AsSpan(50)), bilder);
    }

    /// <summary>Die ganze Box samt Kopf, gesucht über den Pfad der umgebenden Boxen. Leer, wenn sie fehlt.</summary>
    private static ReadOnlySpan<byte> Finden(ReadOnlySpan<byte> inhalt, params ReadOnlySpan<string> pfad)
    {
        while (inhalt.Length >= 8)
        {
            var groesse = BinaryPrimitives.ReadUInt32BigEndian(inhalt);
            if (groesse < 8 || groesse > inhalt.Length) return default;
            var box = inhalt[..(int)groesse];
            if (Encoding.ASCII.GetString(box[4..8]) == pfad[0]) return pfad.Length == 1 ? box : Finden(box[8..], pfad[1..]);
            inhalt = inhalt[(int)groesse..];
        }
        return default;
    }

    /// <summary>Gewöhnliche MP4-Datei aus einzelnen Bildern, das erste ein Schlüsselbild. Die Zeiten sind künstlich, 1/30 s pro Bild.</summary>
    public static byte[] Auszug(Mp4Inhalt v, IReadOnlyList<byte[]> bilder)
    {
        byte[] Bauen(uint datenAb, out int kopf)
        {
            var p = new Puffer();
            var n = (uint)bilder.Count;
            Kopf(p, v.Stsd, v.Breite, v.Hoehe, 30_000, n * 1000, () =>
            {
                p.Voll("stts", 0, 0, () => { p.U32(1); p.U32(n); p.U32(1000); });
                p.Voll("stss", 0, 0, () => { p.U32(1); p.U32(1); });
                p.Voll("stsc", 0, 0, () => { p.U32(1); p.U32(1); p.U32(n); p.U32(1); });
                p.Voll("stsz", 0, 0, () => { p.U32(0); p.U32(n); foreach (var b in bilder) p.U32((uint)b.Length); });
                p.Voll("stco", 0, 0, () => { p.U32(1); p.U32(datenAb); });
            });
            kopf = p.Laenge;
            if (datenAb > 0) p.Box("mdat", () => { foreach (var b in bilder) p.Bytes(b); });
            return p.Daten();
        }
        Bauen(0, out var laenge);
        return Bauen((uint)laenge + 8, out _);
    }
}
