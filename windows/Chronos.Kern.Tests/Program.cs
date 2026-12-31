// Program.cs – prüft den C#-Kern gegen gemeinsam/*.json, die Ergebnisse gibt der Mac-Code vor
// Kontext: Entwicklung, läuft auf Mac und Windows, ohne Pakete:
//   dotnet run --project windows/Chronos.Kern.Tests
// Exitcode 0 = alles gleich, 1 = Abweichungen.

using System.Runtime.CompilerServices;
using System.Text.Json.Nodes;
using Chronos.Kern;

var (geprueft, falsch) = (0, 0);
void Gleich<T>(string was, T ist, T soll)
{
    geprueft++;
    if (EqualityComparer<T>.Default.Equals(ist, soll)) return;
    falsch++;
    Console.WriteLine($"FALSCH {was}\n  ist:  {ist}\n  soll: {soll}");
}
static JsonNode Lesen(string name, [CallerFilePath] string hier = "") =>
    JsonNode.Parse(File.ReadAllText(Path.Combine(Path.GetDirectoryName(hier)!, "../../gemeinsam", name)))!;
static string S(JsonNode? n) => (string)n!;

// Schwärzen
var schwaerzen = Lesen("schwaerzen.json");
foreach (var g in schwaerzen["geheim"]!.AsArray().Concat(schwaerzen["weitere"]!.AsArray()))
    Gleich($"Schwärzen {g!["name"] ?? g["text"]}", Schwaerzer.Schwaerzen(S(g["text"])), S(g["ergebnis"]));
foreach (var g in schwaerzen["geheim"]!.AsArray())
{
    var einmal = Schwaerzer.Schwaerzen(S(g!["text"]));
    Gleich($"Reste {g["name"]}", g["weg"]!.AsArray().Any(w => einmal.Contains(S(w))), false);
    Gleich($"Zweimal {g["name"]}", Schwaerzer.Schwaerzen(einmal), einmal);
}
foreach (var t in schwaerzen["normal"]!.AsArray()) Gleich("Normaler Text", Schwaerzer.Schwaerzen(S(t)), S(t));

// Suche
foreach (var s in Lesen("suche.json").AsArray())
{
    var a = Suchanfrage.Lesen(S(s!["eingabe"]));
    static string Begriffe(IEnumerable<Suchbegriff> l) => string.Join("|", l.Select(b => $"{b.Text}/{b.Praefix}"));
    static string Soll(JsonNode? n) => string.Join("|", n!.AsArray().Select(b => $"{b!["text"]}/{(bool)b["praefix"]!}"));
    static string Texte(JsonNode? n) => string.Join("|", n!.AsArray().Select(S));
    var was = $"Suche {s["eingabe"]}";
    Gleich(was, Begriffe(a.Positiv), Soll(s["positiv"]));
    Gleich(was, Begriffe(a.Negativ), Soll(s["negativ"]));
    Gleich(was, string.Join("|", a.Apps), Texte(s["apps"]));
    Gleich(was, a.FtsAusdruck, (string?)s["fts"]);
    Gleich(was, string.Join("|", a.Hervorheben), Texte(s["hervorheben"]));
}
Gleich("Wörter", string.Join("|", Suchanfrage.Woerter("SRV-FAB Müller")), "srv|fab|müller");

// Tagesübersicht
foreach (var u in Lesen("uebersicht.json").AsArray())
{
    var t = new Tagesuebersicht([.. u!["frames"]!.AsArray().Select((f, i) =>
        new FrameInfo(i, (double)f!["zeit"]!, (string?)f["app"], (string?)f["programm"], (string?)f["titel"], "", 0, "d"))]);
    Gleich("Übersicht Sekunden", t.Sekunden, (double)u["sekunden"]!);
    Gleich("Übersicht Text", t.Text("Tag"), S(u["text"]));
    Gleich("Übersicht CSV", t.Csv(TimeZoneInfo.FindSystemTimeZoneById("Europe/Zurich")), S(u["csv"]));
}

// Aufnahme
var aufnahme = Lesen("aufnahme.json");
foreach (var g in aufnahme["groessen"]!.AsArray())
    Gleich($"Grösse {g!["quelle"]}", SegmentPlaner.ZielGroesse((int)g["quelle"]![0]!, (int)g["quelle"]![1]!, (int)g["zielBreite"]!),
           ((int)g["ziel"]![0]!, (int)g["ziel"]![1]!));
var planer = new SegmentPlaner(5, TimeZoneInfo.FindSystemTimeZoneById("Europe/Zurich"));
foreach (var (b, i) in aufnahme["bloecke"]!.AsArray().Select((b, i) => (b!, i)))
{
    Gleich("Block", planer.BlockBeginn((double)b["zeit"]!), (double)b["beginn"]!);
    Gleich("Pfad", planer.Pfad((double)b["zeit"]!, "d1", i % 3), S(b["ordnerUndName"]) + ".mp4");
}
Gleich("Neues Video am Anfang", planer.BrauchtNeues(null, null, 1000, (100, 100)), true);
Gleich("Gleiches Video", planer.BrauchtNeues(900, (100, 100), 1100, (100, 100)), false);
Gleich("Neues Video bei anderer Grösse", planer.BrauchtNeues(900, (100, 100), 1100, (200, 100)), true);
Gleich("Neues Video im nächsten Block", planer.BrauchtNeues(900, (100, 100), 1200, (100, 100)), true);
var hashes = aufnahme["hashes"]!.AsArray().Select(h =>
{
    var (a, b, c) = ((int)h!["a"]!, (int)h["b"]!, (int)h["c"]!);
    return new DHash([.. from y in Enumerable.Range(0, 32) from x in Enumerable.Range(0, 33) select (byte)((x * a + y * b + x * y % c) % 256)]);
}).ToArray();
foreach (var (h, i) in aufnahme["hashes"]!.AsArray().Select((h, i) => (h!, i)))
{
    Gleich($"Hash {i}", hashes[i].ToString(), S(h["hash"]));
    Gleich($"Abstand {i}", hashes[i].Abstand(hashes[0]), (double)h["abstandZumErsten"]!);
}
var pruefer = new AenderungsPruefer(0.012, 60);
foreach (var s in aufnahme["ablauf"]!.AsArray())
    Gleich($"Ablauf {s!["zeit"]}", pruefer.Pruefe(hashes[(int)s["hash"]!], S(s["kontext"]), (double)s["zeit"]!).ToString().ToLowerInvariant(), S(s["entscheid"]));

// Aufnahme, Ausnahmen, Datenbank
AufnahmeTests.Laufen((was, ok) => Gleich(was, ok, true));
LesezeichenTests.Laufen((was, ok) => Gleich(was, ok, true));
ZeitstrahlTests.Laufen((was, ok) => Gleich(was, ok, true));
await UpdateTests.Laufen((was, ok) => Gleich(was, ok, true));
await KiTests.Laufen((was, ok) => Gleich(was, ok, true));

Console.WriteLine($"{geprueft} Prüfungen, {falsch} falsch");
return falsch == 0 ? 0 : 1;
