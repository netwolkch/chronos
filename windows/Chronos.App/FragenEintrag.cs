// FragenEintrag.cs – eine Frage mit Antwort, Belegen und dem gesendeten Text, dazu der wählbare Zeitraum
// Kontext: Benutzerkontext. Nur im Arbeitsspeicher, nichts davon wird gespeichert.

using System.Text;
using Chronos.Kern;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public enum FragenZustand { Laeuft, Fertig, Abgebrochen, Fehler }

public sealed class FragenEintrag(string frage)
{
    private readonly Lock schloss = new();
    private readonly StringBuilder text = new();
    private readonly List<KiGesendet> hinaus = [];
    private bool neu;

    public string Frage { get; } = frage;
    /// <summary>Ab hier kennt die KI die Fragen davor nicht mehr (Zeitraum, Dienst oder „Nicht für KI“ geändert).</summary>
    public bool NeuerAnfang { get; set; }
    public FragenZustand Zustand { get; set; }
    public string Fehler { get; set; } = "";
    /// <summary>Antwort als Markdown, Verweise als nummerierte Links.</summary>
    public string Antwort { get; private set; } = "";
    public IReadOnlyList<KiBeleg> Belege { get; private set; } = [];
    public IReadOnlyList<KiGesendet> Gesendet { get; private set; } = [];
    public bool Grenze { get; set; }
    public bool Abgeschnitten { get; set; }

    /// <summary>Nimmt entgegen, was eintrifft. Aus jedem Thread.</summary>
    public void Melden(KiEreignis e)
    {
        lock (schloss)
        {
            neu = true;
            switch (e)
            {
                case KiEreignis.Text t: text.Append(t.Neu); break;
                case KiEreignis.Verwerfen: text.Clear(); break;
                case KiEreignis.Gesendet g: hinaus.Add(g.Auszug); break;
            }
        }
    }

    /// <summary>Holt den neuen Stand in den UI-Thread. false = nichts Neues.</summary>
    public bool Uebernehmen(KiWerkzeuge? werkzeuge, string? fertig = null)
    {
        string t;
        lock (schloss)
        {
            if (!neu && fertig is null) return false;
            neu = false;
            t = fertig ?? text.ToString();
            Gesendet = [.. hinaus];
        }
        var gefunden = werkzeuge?.Gefunden ?? [];
        (Antwort, var ids) = KiVerweise.Aufloesen(t, gefunden.Keys.ToHashSet());
        Belege = [.. ids.Select(i => gefunden[i])];
        return true;
    }
}

public enum FragenZeitraum { Alles, Heute, Gestern, Sieben, Dreissig, Eigen }

public static class FragenZeitraumErweiterung
{
    public static string Titel(this FragenZeitraum z) => z switch
    {
        FragenZeitraum.Heute => L("Heute", "Today"),
        FragenZeitraum.Gestern => L("Gestern", "Yesterday"),
        FragenZeitraum.Sieben => L("7 Tage", "7 days"),
        FragenZeitraum.Dreissig => L("30 Tage", "30 days"),
        FragenZeitraum.Eigen => L("Eigener Zeitraum", "Custom period"),
        _ => L("Alle Aufnahmen", "All recordings"),
    };

    /// <summary>Beginn und Ende. Ende null = bis jetzt. <paramref name="von"/> und <paramref name="bis"/> gelten nur für den eigenen Zeitraum.</summary>
    public static (double Von, double? Bis) Bereich(this FragenZeitraum z, DateTime von, DateTime bis)
    {
        var heute = DateTime.Today;
        if (von > bis) (von, bis) = (bis, von);
        return z switch
        {
            FragenZeitraum.Heute => (Zeit.VonLokal(heute), null),
            FragenZeitraum.Gestern => (Zeit.VonLokal(heute.AddDays(-1)), Zeit.VonLokal(heute)),
            FragenZeitraum.Sieben => (Zeit.VonLokal(heute.AddDays(-7)), null),
            FragenZeitraum.Dreissig => (Zeit.VonLokal(heute.AddDays(-30)), null),
            FragenZeitraum.Eigen => (Zeit.VonLokal(von.Date), Zeit.VonLokal(bis.Date.AddDays(1))),
            _ => (0, null),
        };
    }
}
