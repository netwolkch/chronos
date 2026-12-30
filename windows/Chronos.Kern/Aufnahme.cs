// Aufnahme.cs – Takt: Fensterliste → Bild je Bildschirm → Fensterliste → Schwärzen → Bildvergleich → Video, Index, OCR
// Kontext: Benutzerkontext, Prozess ChronosAufnahme.exe. Einziger Schreiber von index.db. Alles Windows-Eigene steckt hinter
// den Schnittstellen, damit der Ablauf und vor allem die Ausnahmen ohne Windows prüfbar sind.

using System.Diagnostics;

namespace Chronos.Kern;

public sealed class Aufnahme : IDisposable
{
    private sealed class BildschirmZustand(BildschirmInfo info, string kuerzel, AenderungsPruefer pruefer)
    {
        public BildschirmInfo Info { get; set; } = info;
        public string Kuerzel { get; } = kuerzel;
        public AenderungsPruefer Pruefer { get; } = pruefer;
        public long SegmentId { get; set; }
        public IVideoSchreiber? Schreiber { get; set; }
        public (int, int)? Quelle { get; set; }
    }

    /// <summary>So lange laufen Animationen beim Öffnen und Schliessen eines Fensters höchstens.</summary>
    private static readonly TimeSpan Beruhigung = TimeSpan.FromMilliseconds(400);
    private static readonly TimeSpan Kontrolle = TimeSpan.FromMilliseconds(50);
    /// <summary>Dauerte eine Kontrolle länger, kann dazwischen etwas auf- und wieder zugegangen sein.</summary>
    private static readonly TimeSpan Luecke = TimeSpan.FromMilliseconds(150);
    private static readonly TimeSpan HoechstensWarten = TimeSpan.FromMilliseconds(1500);
    /// <summary>So viele Takte ohne brauchbares Bild gelten als Störung.</summary>
    private const int StoerungNach = 15;

    private readonly Ablage ablage;
    private readonly ISystem system;
    private readonly IBildschirmAufnahme kamera;
    private readonly IVideo video;
    private readonly Action<TimeSpan> warten;
    private readonly Func<TimeSpan> uhrzeit;
    private readonly Index index;
    private readonly OcrWarteschlange ocr;
    private readonly SegmentPlaner planer;
    private readonly Dictionary<string, BildschirmZustand> bildschirme = [];
    private readonly double gestartet = Zeit.Jetzt;
    private Konfiguration konfig;
    private DateTime konfigStand;
    private Task retention = Task.CompletedTask;

    private Lage lage = Lage.Laeuft;
    private string? meldung;
    private double? letzterScreenshot, letzterFrame;
    private bool akku;
    private int ohneBild;

    // Messfenster
    private readonly Stopwatch mUhr = Stopwatch.StartNew();
    private double mCpu = Prozess.CpuSekunden(), mSekunden;
    private int mScreenshots, mGespeichert, mHeartbeat, mVerworfen;
    private bool mAktiv;
    private OcrZaehler mOcr = new();

    public Aufnahme(Ablage ablage, Konfiguration konfig, ISystem system, IBildschirmAufnahme kamera, IVideo video,
                    ITexterkennung erkennung, Action<TimeSpan>? warten = null, Func<TimeSpan>? uhrzeit = null)
    {
        (this.ablage, this.konfig, this.system, this.kamera, this.video) = (ablage, konfig, system, kamera, video);
        this.warten = warten ?? Thread.Sleep;
        var seit = Stopwatch.StartNew();
        this.uhrzeit = uhrzeit ?? (() => seit.Elapsed);
        ablage.Anlegen();
        index = new Index(ablage.Datenbank);
        if (index.OffeneSegmenteAbschliessen() is > 0 and var n) Log.Schreiben($"{n} offene Segmente vom letzten Lauf abgeschlossen");
        ocr = new OcrWarteschlange(index, ablage, erkennung, video, konfig.OcrWarteschlangeMax);
        planer = new SegmentPlaner(konfig.SegmentMinuten, TimeZoneInfo.Local);
        // konfigStand bleibt leer: Der erste Takt lädt neu, falls sich seit dem Start etwas geändert hat
    }

    public void Laufen(CancellationToken stopp)
    {
        Log.Schreiben($"Aufnahme läuft ({video.Format})");
        ZustandSchreiben();
        for (long n = 1; !stopp.IsCancellationRequested; n++)
        {
            var uhr = Stopwatch.StartNew();
            try
            {
                Takt(Zeit.Jetzt);
                if (n % 5 == 0) { AuftraegeAbarbeiten(); ZustandSchreiben(); }
                if (n % 30 == 1) { PlatzPruefen(); RetentionWennFaellig(); }
                if (n % 10 == 0) ocr.Nachholen();
                if (mUhr.Elapsed.TotalSeconds >= 60) Messen();
            }
            catch (Exception e)
            {
                // Eine Störung in einem Takt darf die Aufnahme nicht beenden, sie muss aber sichtbar werden
                Log.Schreiben($"Takt: {e}");
                Stoerung(e.Message);
            }
            var rest = TimeSpan.FromSeconds(Math.Max(0.5, akku ? konfig.IntervallAkkuSekunden : konfig.IntervallSekunden)) - uhr.Elapsed;
            if (rest > TimeSpan.Zero) stopp.WaitHandle.WaitOne(rest);
        }
        Beenden();
    }

    internal void Beenden()
    {
        // Jeder Schritt für sich: Eine volle Festplatte darf nicht verhindern, dass die übrigen Videos geschlossen werden
        void Schritt(Action a) { try { a(); } catch (Exception e) { Log.Schreiben($"Beenden: {e.Message}"); } }
        foreach (var b in bildschirme.Values) Schritt(() => SegmentSchliessen(b));
        Schritt(() => ocr.Leeren(TimeSpan.FromSeconds(20)));
        Schritt(() => retention.Wait(TimeSpan.FromSeconds(20)));
        Schritt(Messen);
        Schritt(index.Checkpoint);
        lage = Lage.Beendet;
        meldung = null;
        ZustandSchreiben();
        Log.Schreiben("Aufnahme beendet");
    }

    // MARK: Takt

    /// <summary>Beobachtet die Fenster, bis sich an den geschützten eine Weile nichts mehr ändert und kein Alt+Tab offen ist. Vorher
    /// könnte ein Fenster noch ausblenden oder an seinen Platz zurückfliegen. null = kommt nicht zur Ruhe.</summary>
    private IReadOnlyList<Fenster>? RuheAbwarten(Ausnahmen ausnahmen)
    {
        var liste = system.Fensterliste();
        var ruhigSeit = uhrzeit();
        var ende = ruhigSeit + HoechstensWarten;
        while (uhrzeit() - ruhigSeit < Beruhigung)
        {
            if (uhrzeit() > ende) return null;
            var vorher = uhrzeit();
            warten(Kontrolle);
            var neu = system.Fensterliste();
            if (uhrzeit() - vorher > Luecke || Ausnahmen.ZeigtVorschau(liste) || Ausnahmen.ZeigtVorschau(neu) || !ausnahmen.GleicheGeschuetzte(liste, neu)) ruhigSeit = uhrzeit();
            liste = neu;
        }
        return liste;
    }

    internal void Takt(double jetzt)
    {
        KonfigPruefen(); // bei jedem Takt, damit neue Ausnahmen sofort gelten
        akku = system.AufAkku();
        foreach (var b in bildschirme.Values)
            if (b.Schreiber is { } s && planer.IstAbgelaufen(s.Start, jetzt)) SegmentSchliessen(b);

        if (Pause.Bis(ablage) is not null) { Ruhen(Lage.Pausiert); return; }
        if (system.Gesperrt()) { Ruhen(Lage.Gesperrt); return; }
        if (system.Bildschirmschoner()) { Ruhen(Lage.Bildschirmschoner); return; }
        if (platzKnapp) { Ruhen(Lage.KeineFrames, Texte.L("Festplatte fast voll", "Disk almost full")); return; }
        mAktiv = true;

        var ausnahmen = new Ausnahmen(konfig);
        if (RuheAbwarten(ausnahmen) is not { } vorher) { Verwerfen(); return; }
        var infos = system.Bildschirme();

        var bilder = new List<(BildschirmZustand B, BildschirmInfo Info, FrameKontext Kontext, Bild Bild, double Dauer)>();
        string? ausgelassen = null, fehler = null;
        var geschuetzt = ausnahmen.Geschuetzte(vorher);
        foreach (var info in infos)
        {
            if (Ausnahmen.Vorderstes(info, vorher) is { } vorne && geschuetzt.Contains(vorne))
            {
                // Nie den Titel eines privaten Fensters nennen, der Name der App genügt
                ausgelassen = vorne.AppName ?? vorne.Programm ?? "?";
                stoerungen.Remove(info.Id);
                continue;
            }
            if (ausnahmen.Verdeckt(info, vorher) > 0.9)
            {
                // Ein fast ganz schwarzes Bild nützt nichts und sähe trotzdem nach laufender Aufnahme aus
                ausgelassen = Texte.L("ein geschütztes Fenster über dem ganzen Bildschirm", "a protected window covering the whole display");
                stoerungen.Remove(info.Id);
                continue;
            }
            var uhr = Stopwatch.StartNew();
            Bild? bild = null;
            try
            {
                bild = kamera.Aufnehmen(info);
                if (bild.Breite != info.Rahmen.Breite || bild.Hoehe != info.Rahmen.Hoehe) throw new InvalidOperationException("Bildgrösse passt nicht zum Bildschirm");
            }
            catch (Exception e)
            {
                Log.Schreiben($"Bild {info.Name}: {e.Message}");
                fehler = SchirmStoerung(info, e);
                continue;
            }
            // Nach jedem Bild, nicht erst am Schluss: So kurz wie möglich, damit nichts unbemerkt auf- und zugeht
            if (!ausnahmen.Stabil(vorher, system.Fensterliste(), infos)) { Verwerfen(); return; }
            bilder.Add((Zustand(info), info, Ausnahmen.Kontext(info, vorher), bild, uhr.Elapsed.TotalSeconds));
        }

        foreach (var (b, info, kontext, bild, dauer) in bilder)
        {
            var uhr = Stopwatch.StartNew();
            ausnahmen.Anwenden(bild, info, vorher);
            letzterScreenshot = jetzt;
            mScreenshots++;
            try { Speichern(b, kontext, bild, jetzt); stoerungen.Remove(info.Id); }
            catch (Exception e) { Log.Schreiben($"Speichern {b.Kuerzel}: {e}"); fehler = SchirmStoerung(info, e); }
            mSekunden += dauer + uhr.Elapsed.TotalSeconds;
        }

        foreach (var id in stoerungen.Keys.Except(infos.Select(i => i.Id)).ToList()) stoerungen.Remove(id); // ausgesteckt
        // Auch wenn nur einer von mehreren Bildschirmen dauernd ausfällt, soll es auffallen
        if (stoerungen.Values.FirstOrDefault(s => s.Anzahl >= StoerungNach) is { Text: { } text }) LageSetzen(Lage.KeineFrames, text);
        else if (fehler is not null) return;
        else if (bilder.Count > 0 || infos.Count == 0) { ohneBild = 0; LageSetzen(Lage.Laeuft); }
        else { ohneBild = 0; LageSetzen(Lage.Ausgelassen, ausgelassen); }
    }

    private readonly Dictionary<string, (int Anzahl, string Text)> stoerungen = [];

    private string SchirmStoerung(BildschirmInfo info, Exception e)
    {
        var text = $"{info.Name}: {e.Message}";
        stoerungen[info.Id] = (stoerungen.GetValueOrDefault(info.Id).Anzahl + 1, text);
        return text;
    }

    private void Ruhen(Lage neu, string? text = null)
    {
        foreach (var b in bildschirme.Values) b.Pruefer.Zuruecksetzen();
        ohneBild = 0;
        stoerungen.Clear();
        LageSetzen(neu, text);
    }

    /// <summary>Die Fenster änderten sich während der Aufnahme: Nichts davon wird gespeichert.</summary>
    private void Verwerfen()
    {
        mVerworfen++;
        Stoerung("Fenster ändern sich ständig");
    }

    private void Stoerung(string text)
    {
        if (++ohneBild >= StoerungNach) LageSetzen(Lage.KeineFrames, text);
    }

    private void Speichern(BildschirmZustand b, FrameKontext kontext, Bild bild, double zeit)
    {
        var entscheid = b.Pruefer.Pruefe(bild.Hash(), kontext.Schluessel, zeit);
        if (entscheid == Entscheid.Verwerfen) return;
        double pts;
        try
        {
            if (planer.BrauchtNeues(b.Schreiber?.Start, b.Quelle, zeit, (bild.Breite, bild.Hoehe)))
            {
                SegmentSchliessen(b);
                SegmentOeffnen(b, bild, zeit);
            }
            var (breite, hoehe) = SegmentPlaner.ZielGroesse(bild.Breite, bild.Hoehe, konfigImSegment[b.Kuerzel]);
            // null = der Encoder nimmt nichts an, zum Beispiel nach dem Standby. Mit einem neuen Video beginnt auch er neu
            pts = b.Schreiber!.Anhaengen(bild.Verkleinern(breite, hoehe), zeit) ?? throw new IOException("Encoder nimmt keine Bilder an");
        }
        catch
        {
            // Sonst bliebe ein kaputter Encoder bis zum Ende des Segments
            b.Pruefer.Zuruecksetzen();
            SegmentSchliessen(b);
            throw;
        }
        var id = index.FrameEinfuegen(new(b.SegmentId, pts, zeit, kontext.Programm, kontext.AppName, kontext.Titel));
        letzterFrame = zeit;
        mGespeichert++;
        if (entscheid == Entscheid.Heartbeat) mHeartbeat++;
        ocr.Einreihen(id, b.Info.Id, zeit, bild, kontext.AppName, kontext.Titel);
    }

    /// <summary>Zielbreite, mit der das offene Segment begonnen hat. Eine neue Einstellung gilt erst ab dem nächsten.</summary>
    private readonly Dictionary<string, int> konfigImSegment = [];

    private BildschirmZustand Zustand(BildschirmInfo info)
    {
        if (bildschirme.TryGetValue(info.Id, out var b)) { b.Info = info; return b; }
        var n = info.Haupt ? 1 : 2;
        while (bildschirme.Values.Any(x => x.Kuerzel == $"d{n}")) n++;
        Log.Schreiben($"Bildschirm d{n}: {info.Name} {info.Rahmen.Breite}×{info.Rahmen.Hoehe}");
        return bildschirme[info.Id] = new(info, $"d{n}", new(konfig.ChangeThreshold, konfig.HeartbeatSekunden));
    }

    private void SegmentOeffnen(BildschirmZustand b, Bild bild, double zeit)
    {
        var (breite, hoehe) = SegmentPlaner.ZielGroesse(bild.Breite, bild.Hoehe, konfig.ZielBreite);
        var pfad = planer.Pfad(zeit, b.Kuerzel);
        for (var variante = 1; File.Exists(ablage.Absolut(pfad)) || index.PfadVergeben(pfad); variante++)
        {
            if (variante > 25) throw new IOException("Kein freier Dateiname für das Video");
            pfad = planer.Pfad(zeit, b.Kuerzel, variante);
        }
        var absolut = ablage.Absolut(pfad);
        Directory.CreateDirectory(Path.GetDirectoryName(absolut)!);
        b.Schreiber = video.Oeffnen(absolut, breite, hoehe, zeit, konfig.HevcQualitaet, konfig.KeyframeIntervall);
        b.SegmentId = index.SegmentAnlegen(pfad, zeit, breite, hoehe, b.Info.Id, b.Info.Name);
        b.Quelle = (bild.Breite, bild.Hoehe);
        konfigImSegment[b.Kuerzel] = konfig.ZielBreite;
    }

    private void SegmentSchliessen(BildschirmZustand b)
    {
        if (b.Schreiber is not { } s) return;
        var id = b.SegmentId;
        (b.Schreiber, b.SegmentId, b.Quelle) = (null, 0, null);
        try { using (s) s.Abschliessen(); }
        catch (Exception e) { Log.Schreiben($"Video nicht sauber abgeschlossen: {e.Message}"); }
        if (s.Frames == 0) index.SegmentVerwerfen(id); else index.SegmentAbschliessen(id, s.Start + s.LetztePts);
    }

    // MARK: Einstellungen, Aufträge, Aufbewahrung

    /// <summary>Sofort wirksam: Ausnahmen, Intervall, Aufbewahrung, Videoqualität und -breite (ab dem nächsten Segment).
    /// Erst nach Neustart: Schwelle, Heartbeat, Segmentlänge, Texterkennung.</summary>
    internal void KonfigPruefen()
    {
        var stand = File.GetLastWriteTimeUtc(ablage.Einstellungen);
        if (stand == konfigStand) return;
        try
        {
            konfig = Konfiguration.Laden(ablage.Einstellungen);
            konfigStand = stand;
            Log.Schreiben("Einstellungen neu geladen");
        }
        catch (Exception e) { Log.Schreiben($"einstellungen.json ungültig, alte Werte gelten weiter: {e.Message}"); konfigStand = stand; }
    }

    internal void AuftraegeAbarbeiten()
    {
        foreach (var a in Auftraege.Offene(ablage))
        {
            try
            {
                if (a is { Art: AuftragArt.Loeschen, Trocken: false, Bis: { } bis })
                    foreach (var b in bildschirme.Values.Where(b => b.Schreiber is { } s && s.Start <= bis))
                    {
                        SegmentSchliessen(b);
                        b.Pruefer.Zuruecksetzen();
                    }
                var r = Auftraege.Direkt(ablage, index, a, konfig);
                Auftraege.Erledigt(ablage, new(a.Id, true, Bericht: r));
                Log.Schreiben($"Auftrag {a.Art}{(a.Trocken ? " (nur prüfen)" : "")}: {r.Segmente} Segmente, {r.Frames} Bilder");
            }
            catch (Exception e) { Auftraege.Erledigt(ablage, new(a.Id, false, e.Message)); }
        }
    }

    private bool platzKnapp;

    /// <summary>Unter 2 GB hält die Aufnahme an, sonst blockiert sie das ganze Notebook.</summary>
    internal void PlatzPruefen() => platzKnapp = ablage.FreierPlatz() < 2_000_000_000;

    private void RetentionWennFaellig()
    {
        // Wird der Platz knapp, auch zwischendurch, höchstens stündlich
        var knapp = ablage.FreierPlatz() < Aufraeumer.Reserve / 2 && Zeit.Jetzt - (Aufraeumer.LetzterLauf(ablage) ?? 0) > 3600;
        if (!retention.IsCompleted || (!knapp && !Aufraeumer.Faellig(Aufraeumer.LetzterLauf(ablage), Zeit.Jetzt))) return;
        var k = konfig;
        retention = Task.Run(() =>
        {
            try
            {
                var r = Auftraege.Direkt(ablage, index, Auftrag.Neu(AuftragArt.Aufraeumen), k);
                if (r.Segmente > 0) Log.Schreiben($"Aufgeräumt: {r.Segmente} Segmente, {r.Frames} Bilder{(r.WegenDeckel ? " (Speicherdeckel)" : "")}");
            }
            catch (Exception e)
            {
                Log.Schreiben($"Aufräumen fehlgeschlagen: {e.Message}");
                try { Aufraeumer.Merken(ablage); } catch (IOException) { } // nicht jede Minute neu versuchen
            }
        });
    }

    // MARK: Zustand und Messung

    private void LageSetzen(Lage neu, string? text = null)
    {
        if (neu == lage && text == meldung) return;
        (lage, meldung) = (neu, text);
        Log.Schreiben($"Zustand {neu}{(text is null ? "" : ": " + text)}");
        ZustandSchreiben();
    }

    internal void ZustandSchreiben()
    {
        try
        {
            Json.Schreiben(ablage.Zustand, new Zustand
            {
                Pid = Environment.ProcessId, Gestartet = gestartet, Aktualisiert = Zeit.Jetzt, Lage = lage, Meldung = meldung,
                LetzterScreenshot = letzterScreenshot, LetzterFrame = letzterFrame,
                PauseBis = Pause.Bis(ablage) is { } p ? double.IsPositiveInfinity(p) ? -1 : p : null,
                AufAkku = akku, Intervall = akku ? konfig.IntervallAkkuSekunden : konfig.IntervallSekunden,
                Bildschirme = [.. bildschirme.Values.Select(b => $"{b.Kuerzel}: {b.Info.Name}").Order(StringComparer.Ordinal)],
                Videoformat = video.Format,
            });
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Schreiben($"Zustand nicht geschrieben: {e.Message}"); }
    }

    private void Messen()
    {
        var dauer = mUhr.Elapsed.TotalSeconds;
        if (dauer < 1) return;
        var (cpu, o) = (Prozess.CpuSekunden(), ocr.Zaehler);
        try
        {
            new Messpunkt(Zeit.Jetzt, dauer, (cpu - mCpu) / dauer * 100, Prozess.RamMB(), mScreenshots, mGespeichert, mHeartbeat, mVerworfen,
                          o.Fertig - mOcr.Fertig, o.Nachgeholt - mOcr.Nachgeholt, o.Uebersprungen - mOcr.Uebersprungen, o.Sekunden - mOcr.Sekunden,
                          index.OcrRueckstand(), mAktiv, akku, mScreenshots > 0 ? mSekunden / mScreenshots * 1000 : 0).Anhaengen(ablage.Messprotokoll);
        }
        catch (IOException e) { Log.Schreiben($"Messpunkt nicht geschrieben: {e.Message}"); }
        mUhr.Restart();
        (mCpu, mOcr, mSekunden, mScreenshots, mGespeichert, mHeartbeat, mVerworfen, mAktiv) = (cpu, o, 0, 0, 0, 0, 0, false);
    }

    internal OcrWarteschlange Ocr => ocr;

    public void Dispose()
    {
        ocr.Dispose();
        index.Dispose();
    }
}
