// Infobereich.cs – Symbol neben der Uhr mit Menü
// Kontext: Benutzerkontext, UI-Thread. Das Menü entsteht bei jedem Öffnen neu und stimmt darum immer.

using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using Chronos.Kern;
using Chronos.Windows;
using static Chronos.Kern.Texte;
using Forms = System.Windows.Forms;

namespace Chronos.App;

public sealed class Infobereich : IDisposable
{
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(nint fenster);

    private readonly App app;
    private readonly Forms.NotifyIcon symbol = new();
    private readonly Dictionary<(LagebildArt, int, System.Drawing.Color), System.Drawing.Icon> symbole = [];
    private readonly WindowsSystem system = new();
    private ContextMenu? menue;
    private Action? beiKlickAufMeldung;

    public Infobereich(App app)
    {
        this.app = app;
        symbol.MouseUp += (_, e) =>
        {
            if (e.Button == Forms.MouseButtons.Right) MenueZeigen();
            else if (e.Button == Forms.MouseButtons.Left) app.Zeigen(Ansicht.Suche);
        };
        symbol.BalloonTipClicked += (_, _) => beiKlickAufMeldung?.Invoke();
    }

    public void Aktualisieren(Lagebild l)
    {
        // Läuft alle paar Sekunden, darum folgt das Symbol auch einem Wechsel von Design oder Skalierung
        var art = (l.Art, Zeitring.Groesse(), Zeitring.Farbe());
        if (!symbole.TryGetValue(art, out var bild)) symbole[art] = bild = Zeitring.Symbol(art.Item1, art.Item2, art.Item3);
        if (symbol.Icon != bild) symbol.Icon = bild;
        var text = "Chronos – " + l.Text;
        symbol.Text = text.Length > 120 ? text[..120] : text; // Windows erlaubt 127 Zeichen
        symbol.Visible = true;
    }

    public void Melden(string titel, string text, Action beiKlick)
    {
        beiKlickAufMeldung = beiKlick;
        symbol.ShowBalloonTip(10_000, titel, text, Forms.ToolTipIcon.Warning);
    }

    private void MenueZeigen()
    {
        menue = MenueBauen(Lagebild.Lesen(Daten.Ablage, Steuerung.Erwartet).Bild, VordersteApp());
        menue.Placement = PlacementMode.MousePoint;
        menue.IsOpen = true;
        // Ohne das bliebe das Menü offen, wenn man daneben klickt
        if (PresentationSource.FromVisual(menue) is HwndSource h) SetForegroundWindow(h.Handle);
    }

    private Fenster? VordersteApp()
    {
        try { return system.Fensterliste().FirstOrDefault(f => f.Normal && f.Programm is not null && !f.Programm.StartsWith("chronos", StringComparison.OrdinalIgnoreCase)); }
        catch (Exception) { return null; }
    }

    internal ContextMenu MenueBauen(Lagebild lage, Fenster? vorne)
    {
        var m = new ContextMenu();
        MenuItem Eintrag(ItemsControl wo, string text, Action? aktion, string? kuerzel = null)
        {
            // Unterstriche wären sonst Zugriffstasten
            var e = new MenuItem { Header = text.Replace("_", "__"), IsEnabled = aktion is not null, InputGestureText = kuerzel ?? "" };
            if (aktion is not null) e.Click += (_, _) => aktion();
            wo.Items.Add(e);
            return e;
        }
        Eintrag(m, lage.Text, null);
        if (lage.Art == LagebildArt.Warnung) Eintrag(m, L("Einrichtung öffnen …", "Open Setup …"), app.EinrichtungZeigen);
        m.Items.Add(new Separator());

        if (Steuerung.Erwartet)
        {
            void Pausieren(double? minuten) { Pause.Setzen(Daten.Ablage, minuten); app.Aktualisieren(); }
            void Fortsetzen() { Pause.Aufheben(Daten.Ablage); app.Aktualisieren(); }
            var pausiert = Pause.Bis(Daten.Ablage) is not null;
            if (pausiert) Eintrag(m, L("Fortsetzen", "Resume"), Fortsetzen);
            var pause = Eintrag(m, pausiert ? L("Pause ändern", "Change Pause") : L("Pausieren", "Pause"), () => { });
            Eintrag(pause, L("15 Minuten", "15 Minutes"), () => Pausieren(15));
            Eintrag(pause, L("1 Stunde", "1 Hour"), () => Pausieren(60));
            var morgen = DateTime.Now.Hour < 7 ? DateTime.Today.AddHours(7) : DateTime.Today.AddDays(1).AddHours(7);
            Eintrag(pause, L("Bis morgen früh (07:00)", "Until Tomorrow Morning (07:00)"), () => Pausieren((morgen - DateTime.Now).TotalMinutes));
            Eintrag(pause, L("Bis ich fortsetze", "Until I Resume"), () => Pausieren(null));
        }
        else Eintrag(m, L("Aufnahme einschalten …", "Turn On Recording …"), app.EinrichtungZeigen);

        if (vorne?.Programm is { } programm)
        {
            var name = vorne.AppName ?? programm;
            if (Daten.Konfiguration().IstAusgenommen(programm)) Eintrag(m, L($"„{name}“ ist ausgeschlossen", $"“{name}” Is Excluded"), null);
            else Eintrag(m, L($"„{name}“ ausschliessen", $"Exclude “{name}”"), () => Ausschliessen(programm)).ToolTip =
                L($"{name} wird nicht mehr aufgenommen. Rückgängig in Einstellungen › Ausnahmen.", $"{name} will no longer be recorded. Undo in Settings › Exclusions.");
        }
        m.Items.Add(new Separator());
        var o = Daten.Oberflaeche;
        Eintrag(m, L("Suche", "Search"), () => app.Zeigen(Ansicht.Suche), o.KuerzelSuche);
        Eintrag(m, L("Zeitleiste", "Timeline"), () => app.Zeigen(Ansicht.Zeitleiste), o.KuerzelZeitleiste);
        if (FragenAnsicht.Bereit) Eintrag(m, L("Fragen", "Ask"), () => app.Zeigen(Ansicht.Fragen), o.KuerzelFragen);
        m.Items.Add(new Separator());
        Eintrag(m, L("Einstellungen …", "Settings …"), () => app.EinstellungenZeigen());
        Eintrag(m, L("Symbol beenden", "Quit Icon"), app.Shutdown).ToolTip =
            L("Beendet nur das Symbol und die Fenster. Die Aufnahme läuft weiter.", "Only quits the icon and the windows. The recording keeps running.");
        return m;
    }

    private static void Ausschliessen(string programm)
    {
        try
        {
            Daten.Ablage.Anlegen();
            var k = Konfiguration.Laden(Daten.Ablage.Einstellungen);
            k.AusgenommeneApps.Add(programm);
            k.Speichern(Daten.Ablage.Einstellungen);
        }
        catch (Exception e)
        {
            // Still zu scheitern wäre hier das Schlimmste: Der Benutzer glaubt, die App sei geschützt
            MessageBox.Show(e.Message, L("Ausschliessen fehlgeschlagen", "Could Not Exclude App"), MessageBoxButton.OK, MessageBoxImage.Error);
        }
    }

    public void Dispose() { symbol.Visible = false; symbol.Dispose(); }
}
