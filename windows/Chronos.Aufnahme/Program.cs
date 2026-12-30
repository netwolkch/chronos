// Program.cs – die Aufnahme und die Befehle für das Terminal: ChronosAufnahme.exe
// Kontext: Benutzerkontext, ohne Administratorrechte. Chronos.exe startet `aufnahme` ohne Fenster.
//
//   aufnahme                      Aufnahme, Ctrl+C beendet sauber
//   status [--json]               Zustand, Speicher, Rückstand der Texterkennung
//   messung [--tage N] [--json]   Last, Speicher pro Monat
//   pause [MINUTEN] · weiter
//   aufraeumen [--trocken]
//   loeschen --von 14:00 --bis 14:20 | --letzte 15m | --tag 21.12.2026 [--trocken]
//   konfiguration                 aktive Einstellungen
//   fenster                       was Chronos von den offenen Fenstern hält (ohne Titel), für die Fehlersuche
//   beenden [--alle]              beendet Oberfläche und Aufnahme, mit --alle bei allen Benutzern (Setup)
//   starten                       startet das Symbol bei allen angemeldeten Benutzern (Setup, nur als SYSTEM)
//   bereinigen                    entfernt Autostart, API-Schlüssel und Token dieses Benutzers (Deinstallation)
//   selbsttest                    prüft Bildschirm, Texterkennung, Video und Schlüsselspeicher auf diesem Gerät

using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json;
using Chronos.Kern;
using Chronos.Windows;

Console.OutputEncoding = Encoding.UTF8;
CultureInfo.CurrentCulture = CultureInfo.GetCultureInfo("de-CH");
var ablage = Ablage.Standard();
var argumente = args.ToList();
var befehl = argumente.Count > 0 ? argumente[0] : "hilfe";
if (argumente.Count > 0) argumente.RemoveAt(0);

bool Option(string name) => argumente.Remove(name);
string? Wert(string name)
{
    var i = argumente.IndexOf(name);
    if (i < 0) return null;
    if (i + 1 >= argumente.Count) throw new FormatException($"{name} braucht einen Wert");
    var w = argumente[i + 1];
    argumente.RemoveRange(i, 2);
    return w;
}
void AlsJson(object o) => Console.WriteLine(JsonSerializer.Serialize(o, Json.Lesbar));
static string Zeitpunkt(double? t) => t is { } x ? Zeit.Lokal(x).ToString("dd.MM.yyyy HH:mm:ss") : "–";

try
{
    switch (befehl)
    {
        case "aufnahme": return AufnahmeStarten();
        case "status": Status(); return 0;
        case "messung": Messung(); return 0;
        case "pause":
            double? minuten = argumente.Count > 0 ? double.Parse(argumente[0], CultureInfo.InvariantCulture) : null;
            Pause.Setzen(ablage, minuten);
            Console.WriteLine(minuten is { } m ? $"Pausiert für {m} Minuten." : "Pausiert bis `weiter`.");
            return 0;
        case "weiter":
            if (Directory.Exists(ablage.Ordner)) Pause.Aufheben(ablage);
            Console.WriteLine("Pause aufgehoben.");
            return 0;
        case "aufraeumen":
            Ausgeben(Auftrag.Neu(AuftragArt.Aufraeumen, trocken: Option("--trocken")));
            return 0;
        case "loeschen":
            var trocken = Option("--trocken");
            var (von, bis) = Zeitbereich.AusArgumenten(Wert("--von"), Wert("--bis"), Wert("--letzte"), Wert("--tag"), Zeit.Jetzt);
            // Ein Tippfehler darf nie zu einem anderen Bereich führen
            if (argumente.Count > 0) throw new FormatException($"Unbekannt: {string.Join(" ", argumente)}");
            Console.WriteLine($"Bereich: {Zeitpunkt(von)} bis {Zeitpunkt(bis)}");
            Ausgeben(Auftrag.Neu(AuftragArt.Loeschen, von, bis, trocken));
            return 0;
        case "konfiguration":
            Console.WriteLine(ablage.Einstellungen + (File.Exists(ablage.Einstellungen) ? "" : " (fehlt, Standardwerte)"));
            AlsJson(Konfiguration.Laden(ablage.Einstellungen));
            return 0;
        case "fenster": FensterZeigen(); return 0;
        case "selbsttest":
            var temp = Path.Combine(Path.GetTempPath(), "chronos-selbsttest-" + Guid.NewGuid());
            Directory.CreateDirectory(temp);
            try { return Selbsttest.Ausfuehren(Console.Out, temp) == 0 ? 0 : 1; }
            finally { try { Directory.Delete(temp, true); } catch (IOException) { } }
        case "beenden": return Sitzungen.Beenden(Option("--alle")) ? 0 : 1;
        case "starten": Console.WriteLine($"In {Sitzungen.UeberallStarten()} Sitzungen gestartet."); return 0;
        case "bereinigen": Autostart.Aus(); Geheimnisse.AlleLoeschen(); return 0;
        case "farbsuche": return Farbsuche(argumente[0], argumente[1]); // nur für test-ausnahmen.ps1
        case "version": Console.WriteLine(typeof(Program).Assembly.GetName().Version?.ToString(3)); return 0;
        default:
            Console.WriteLine("""
                ChronosAufnahme – lokale Bildschirm-Erinnerung

                  aufnahme                     Aufnahme im Vordergrund, Ctrl+C beendet
                  status [--json]              Zustand, Speicher, Rückstand
                  messung [--tage N] [--json]  Last und Speicherbedarf
                  pause [MINUTEN]              pausieren, ohne Zahl bis `weiter`
                  weiter                       Pause aufheben
                  aufraeumen [--trocken]       alte Aufnahmen löschen
                  loeschen --von 14:00 --bis 14:20 [--tag 21.12.2026] [--trocken]
                  loeschen --letzte 15m        Zeitbereich löschen (ganze 5-Minuten-Videos)
                  konfiguration                aktive Einstellungen
                  fenster                      offene Fenster und was davon geschützt ist (ohne Titel)
                  selbsttest                   prüft dieses Gerät
                """);
            return befehl == "hilfe" ? 0 : 2;
    }
}
catch (Exception e)
{
    Log.Schreiben($"{befehl}: {e.Message}");
    Console.Error.WriteLine($"chronos: {e.Message}");
    return 1;
}

int AufnahmeStarten()
{
    ablage.Anlegen();
    Log.Datei = ablage.Protokoll;
    Log.AufKonsole = true;
    using var sperre = Sperre.Versuchen(ablage.Sperre) ?? throw new InvalidOperationException("Aufnahme läuft bereits.");
    AppDomain.CurrentDomain.UnhandledException += (_, e) => Log.Schreiben($"Absturz: {e.ExceptionObject}");
    // Andere Programme gehen vor
    using (var p = Process.GetCurrentProcess()) p.PriorityClass = ProcessPriorityClass.BelowNormal;

    var konfig = Konfiguration.Laden(ablage.Einstellungen);
    if (!File.Exists(ablage.Einstellungen)) konfig.Speichern(ablage.Einstellungen);
    using var stopp = new CancellationTokenSource();
    Console.CancelKeyPress += (_, e) => { e.Cancel = !stopp.IsCancellationRequested; stopp.Cancel(); };
    // Erst jetzt, wo feststeht, dass kein zweiter läuft: Ein altes Signal wird gelöscht
    using var signal = Signal.AufnahmeStoppen.Anlegen(EventResetMode.ManualReset);
    signal.Reset();
    var waechter = new Thread(() =>
    {
        while (!stopp.IsCancellationRequested) if (signal.WaitOne(TimeSpan.FromSeconds(1))) stopp.Cancel();
    }) { IsBackground = true, Name = "Stoppsignal" };
    waechter.Start();

    Directory.CreateDirectory(ablage.Temp);
    using var kamera = new BildschirmAufnahme();
    var video = Video.Bestimmen(ablage.Temp);
    foreach (var h in video.Hinweise) Log.Schreiben($"Encoder übergangen: {h}");
    Log.Schreiben($"Encoder: {video.Encoder}");
    using var rec = new Aufnahme(ablage, konfig, new WindowsSystem(), kamera, video, new Texterkennung(konfig.OcrSprachen));
    rec.Laufen(stopp.Token);
    waechter.Join();
    return 0;
}

void Ausgeben(Auftrag a)
{
    if (!Directory.Exists(ablage.Ordner)) { Console.WriteLine("Noch keine Aufnahmen."); return; }
    var r = Auftraege.Ausfuehren(ablage, a);
    if (r.Segmente == 0) { Console.WriteLine("Nichts zu löschen."); return; }
    Console.WriteLine($"{(a.Trocken ? "Würde löschen" : "Gelöscht")}: {r.Segmente} Videos ({Zeitpunkt(r.Von)} bis {Zeitpunkt(r.Bis)}), "
                      + $"{Texte.Zahl(r.Frames)} Bilder, {Texte.Bytes(r.BytesVideo)}{(r.WegenDeckel ? " (Speicherdeckel erreicht)" : "")}");
    if (a.Art == AuftragArt.Loeschen) Console.WriteLine("Es werden immer ganze 5-Minuten-Videos gelöscht, der Bereich kann also grösser sein.");
}

// Titel erscheinen hier bewusst nicht, die Ausgabe soll man weitergeben können
void FensterZeigen()
{
    var system = new WindowsSystem();
    var ausnahmen = new Ausnahmen(Konfiguration.Laden(ablage.Einstellungen));
    var liste = system.Fensterliste();
    var geschuetzt = ausnahmen.Geschuetzte(liste);
    foreach (var b in system.Bildschirme())
        Console.WriteLine($"Bildschirm {b.Name}: {b.Rahmen.Breite}×{b.Rahmen.Hoehe} bei {b.Rahmen.X}, {b.Rahmen.Y}, vorne: {Ausnahmen.Vorderstes(b, liste)?.Programm ?? "–"}");
    Console.WriteLine($"Gesperrt: {system.Gesperrt()}, Bildschirmschoner: {system.Bildschirmschoner()}, Akku: {system.AufAkku()}");
    foreach (var f in liste)
        Console.WriteLine($"{(geschuetzt.Contains(f) ? "geschützt" : f.Vorschau ? "Vorschau" : ""),-10}{(f.Normal ? "normal" : ""),-8}{f.Programm ?? "(unbekannt)",-36}{f.Rahmen.Breite}×{f.Rahmen.Hoehe} bei {f.Rahmen.X}, {f.Rahmen.Y}");
}

// Liest jedes gespeicherte Bild zurück. Die erste Farbe darf nie vorkommen, die zweite muss, sonst beweist der Test nichts
int Farbsuche(string verboten, string erwartet)
{
    static (int R, int G, int B) Farbe(string s) => (Convert.ToInt32(s[..2], 16), Convert.ToInt32(s[2..4], 16), Convert.ToInt32(s[4..], 16));
    static int Anzahl(Bild b, (int R, int G, int B) f)
    {
        var n = 0;
        for (var i = 0; i < b.Bgra.Length; i += 4)
            if (Math.Abs(b.Bgra[i] - f.B) < 40 && Math.Abs(b.Bgra[i + 1] - f.G) < 40 && Math.Abs(b.Bgra[i + 2] - f.R) < 40) n++;
        return n;
    }
    var (schlecht, gut, schwarz, davor, bilder, video) = (0, 0, 0, 0, 0, Video.NurLesen());
    using var leser = new Leser(ablage);
    foreach (var (id, pfad, pts) in leser.Abfrage("SELECT f.id, s.path, f.pts FROM frame f JOIN segment s ON s.id = f.segment_id ORDER BY f.id",
                                                  r => (r.GetInt64(0), r.GetString(1), r.GetDouble(2))))
    {
        var bild = video.Lesen(ablage.Absolut(pfad), pts);
        bilder++;
        var hell = Anzahl(bild, Farbe(erwartet));
        if (hell > 1000) gut++;
        // Mehr als die geschwärzte Taskleiste: ein geschwärztes Fenster. Der dunkle Grund des Terminals ist nicht ganz schwarz
        var dunkel = 0;
        for (var i = 0; i < bild.Bgra.Length; i += 4) if (bild.Bgra[i] < 5 && bild.Bgra[i + 1] < 5 && bild.Bgra[i + 2] < 5) dunkel++;
        if (dunkel > bild.Breite * bild.Hoehe / 10) schwarz++;
        // Geschütztes fast überall, das normale Fenster davor ist trotzdem zu sehen
        if (dunkel > bild.Breite * bild.Hoehe / 3 && hell > bild.Breite * bild.Hoehe / 4) davor++;
        if (Anzahl(bild, Farbe(verboten)) is > 20 and var n) { schlecht++; Console.WriteLine($"Bild {id}: {n} verbotene Pixel"); }
    }
    Console.WriteLine($"{bilder} Bilder gelesen, {gut} mit normalem Fenster, {schwarz} mit geschwärztem Fenster, {davor} mit normalem Fenster vor geschwärztem, {schlecht} mit geschütztem Inhalt");
    return schlecht == 0 && gut >= 5 && schwarz >= 5 && davor >= 1 ? 0 : 1;
}

void Status()
{
    var alsJson = Option("--json");
    var b = Statusbericht.Erstellen(ablage, erwartet: false);
    if (alsJson) { AlsJson(b); return; }
    var z = b.Zustand;
    Console.WriteLine($"""
        Ordner:        {b.Ordner}
        Aufnahme:      {b.Lage.Text}{(z?.Meldung is { } m ? $" ({m})" : "")}
        Bildschirme:   {(z is null ? "–" : string.Join(", ", z.Bildschirme))}
        Videoformat:   {z?.Videoformat ?? "–"}
        Bilder:        {Texte.Zahl(b.Frames)} total, {Texte.Zahl(b.FramesHeute)} heute, {Texte.Zahl(b.Segmente)} Videos
        Zeitraum:      {Zeitpunkt(b.Erster)} bis {Zeitpunkt(b.Letzter)}
        Texterkennung: {Texte.Zahl(b.OcrOffen)} offen, {Texte.Zahl(b.OcrFehler)} Fehler
        Speicher:      Video {Texte.Bytes(b.BytesVideo)}, Index {Texte.Bytes(b.BytesIndex)}
        """);
}

void Messung()
{
    var alsJson = Option("--json");
    var m = Messbericht.Erstellen(ablage, int.Parse(Wert("--tage") ?? "7", CultureInfo.InvariantCulture));
    if (alsJson) { AlsJson(m); return; }
    static string Ok(bool b) => b ? "ok" : "ZU HOCH";
    // Zielwerte aus docs/windows-konzept.md
    Console.WriteLine($"""
        Letzte {m.Tage} Tage, {m.AktiveMinuten} Minuten mit Aufnahme

        CPU (ein Kern):    Median {m.CpuMedian:F1} %, 95 % unter {m.CpuP95:F1} %, höchstens {m.CpuMax:F1} %   Ziel < 10 %: {Ok(m.CpuMedian < 10)}
        Arbeitsspeicher:   im Mittel {m.RamMittelMB:F0} MB, höchstens {m.RamMaxMB:F0} MB   Ziel < 300 MB: {Ok(m.RamMaxMB < 300)}
        Bild aufnehmen:    {m.AufnahmeMs:F0} ms
        Texterkennung:     {m.OcrMs:F0} ms pro Bild   Ziel < 2000 ms: {Ok(m.OcrMs < 2000)}
        Bilder:            {m.ScreenshotsProMinute:F1} pro Minute, {m.AnteilGespeichert:P0} davon gespeichert, {m.Verworfen} Takte verworfen (Fenster in Bewegung)
        OCR-Schlange voll: {m.OcrUebersprungen} (werden nachgeholt)
        Speicher:          {m.KBProFrame:F1} KB Video pro Bild, etwa {m.GBProMonat:F1} GB pro Monat
        """);
}
