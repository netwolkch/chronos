// App.xaml.cs – Einstieg der Oberfläche: Symbol im Infobereich, Fenster, Tastenkürzel
// Kontext: Benutzerkontext, Prozess Chronos.exe, höchstens einmal pro Anmeldung.
//
//   Chronos.exe                    zeigt die Suche (oder die Einrichtung beim ersten Mal)
//   Chronos.exe --hintergrund      nur das Symbol (Autostart)
//   Chronos.exe --anmeldung        Autostart für das ganze Gerät: nur, wer noch nicht zugestimmt oder den Autostart eingeschaltet hat
//   Chronos.exe --vorschau ORDNER  rendert alle Ansichten mit Demodaten als PNG (Entwicklung)

using System.IO;
using System.Windows;
using System.Windows.Threading;
using Chronos.Kern;
using Chronos.Windows;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public partial class App : Application
{
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool AllowSetForegroundWindow(int prozess);

    private Mutex? einmal;
    private Infobereich? infobereich;
    private Tasten? tasten;
    private HauptFenster? haupt;
    private EinstellungenFenster? einstellungen;
    private EinrichtungFenster? einrichtung;
    private DateTime? warnungSeit;
    private bool gemeldet;
    internal UpdateModell Update { get; } = new();

    /// <summary>Kürzel, die ein anderes Programm schon benutzt.</summary>
    public List<string> VergebeneKuerzel { get; private set; } = [];
    public static App Hier => (App)Current;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        Daten.Oberflaeche.SpracheAnwenden();
        if (e.Args is ["--vorschau", var ordner, ..]) { _ = VorschauStarten(ordner); return; }

        if (Installation.Vorrang is { } vorrang)
        {
            System.Diagnostics.Process.Start(vorrang, e.Args)?.Dispose();
            Shutdown();
            return;
        }
        var zeigen = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\Chronos-Zeigen");
        einmal = new Mutex(true, @"Local\Chronos-Oberflaeche", out var erste);
        var still = e.Args.Contains("--hintergrund") || e.Args.Contains("--anmeldung");
        if (!erste)
        {
            // Nur wer selbst vorne ist, darf das Recht weitergeben, ein Fenster nach vorne zu holen
            if (!still) { AllowSetForegroundWindow(-1); zeigen.Set(); }
            Shutdown();
            return;
        }
        // Wer den Autostart bewusst abgeschaltet hat, soll Chronos nicht über den Eintrag des Geräts wieder bekommen
        if (e.Args.Contains("--anmeldung") && Daten.Oberflaeche.Zugestimmt && !Autostart.IstEin) { Shutdown(); return; }
        if (Installation.Art != Einbau.Entwicklung)
            try { Autostart.Nachfuehren(EinrichtungFenster.AutostartBefehl); } catch (Exception f) { Protokollieren(f); }
        var beenden = Signal.OberflaecheBeenden.Anlegen(EventResetMode.AutoReset);
        DispatcherUnhandledException += (_, f) =>
        {
            Protokollieren(f.Exception);
            MessageBox.Show(f.Exception.Message, L("Unerwarteter Fehler", "Unexpected Error"), MessageBoxButton.OK, MessageBoxImage.Error);
            f.Handled = true;
        };
        // Windows beendet die Aufnahme beim Abmelden ohne Vorwarnung: vorher die Videos abschliessen lassen
        SessionEnding += (_, _) => { if (Signal.AufnahmeStoppen.Setzen()) for (var i = 0; i < 30 && Steuerung.Laeuft; i++) Thread.Sleep(100); };
        TaskScheduler.UnobservedTaskException += (_, f) => Protokollieren(f.Exception);
        ThreadPool.RegisterWaitForSingleObject(zeigen, (_, _) => Dispatcher.BeginInvoke(() => Zeigen(Ansicht.Suche)), null, -1, false);
        ThreadPool.RegisterWaitForSingleObject(beenden, (_, _) => Dispatcher.BeginInvoke(Shutdown), null, -1, false);

        infobereich = new Infobereich(this);
        tasten = new Tasten();
        KuerzelAnwenden();
        Aktualisieren();
        var uhr = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
        uhr.Tick += (_, _) => Aktualisieren();
        uhr.Start();
        if (!Daten.Oberflaeche.Zugestimmt) EinrichtungZeigen();
        else if (!still) Zeigen(Ansicht.Suche);
    }

    private static void Protokollieren(Exception e)
    {
        try { File.AppendAllText(Path.Combine(Daten.Ablage.Ordner, "oberflaeche.log"), $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {e}\n"); }
        catch (IOException) { }
    }

    private async Task VorschauStarten(string ordner)
    {
        try { await Vorschau.Rendern(ordner); Shutdown(0); }
        catch (Exception e) { Console.Error.WriteLine(e); File.WriteAllText(Path.Combine(ordner, "FEHLER.txt"), e.ToString()); Shutdown(1); }
    }

    protected override void OnExit(ExitEventArgs e)
    {
        tasten?.Dispose();
        infobereich?.Dispose();
        base.OnExit(e);
    }

    internal void Melden(string titel, string text, Action beiKlick) => infobereich?.Melden(titel, text, beiKlick);

    // MARK: Zustand

    public void Aktualisieren()
    {
        Steuerung.Ueberwachen();
        Update.TaeglichSuchen();
        var (lage, _) = Lagebild.Lesen(Daten.Ablage, Steuerung.Erwartet);
        infobereich?.Aktualisieren(lage);
        // Eine Meldung pro Vorfall. Kurze Aussetzer wie ein Neustart zählen nicht
        if (lage.Art != LagebildArt.Warnung) { (warnungSeit, gemeldet) = (null, false); return; }
        warnungSeit ??= DateTime.UtcNow;
        if (gemeldet || DateTime.UtcNow - warnungSeit < TimeSpan.FromSeconds(20)) return;
        gemeldet = true;
        infobereich?.Melden(L("Chronos nimmt nicht auf", "Chronos is not recording"),
                            L($"{lage.Text}. Klicken, um die Einrichtung zu öffnen.", $"{lage.Text}. Click to open setup."), EinrichtungZeigen);
    }

    /// <summary>Solange ein Kürzelfeld den Fokus hat, sonst finge Windows die Tasten vorher ab.</summary>
    public void KuerzelAussetzen() => tasten?.Setzen();

    public void KuerzelAnwenden()
    {
        var o = Daten.Oberflaeche;
        VergebeneKuerzel = tasten?.Setzen(
            (o.KuerzelSuche, () => Umschalten(Ansicht.Suche)), (o.KuerzelZeitleiste, () => Umschalten(Ansicht.Zeitleiste)),
            (o.KuerzelFragen, () => { if (FragenAnsicht.Bereit) Umschalten(Ansicht.Fragen); })) ?? [];
    }

    // MARK: Fenster

    public void Zeigen(Ansicht a)
    {
        haupt ??= new HauptFenster();
        haupt.Zeigen(a);
    }

    internal void NachLoeschen() => haupt?.NachLoeschen();

    /// <summary>Dasselbe Kürzel nochmals versteckt das Fenster.</summary>
    private void Umschalten(Ansicht a)
    {
        if (haupt is { IsActive: true } && haupt.Aktuell == a) haupt.Hide(); else Zeigen(a);
    }

    public void EinstellungenZeigen(Bereich bereich = Bereich.Allgemein)
    {
        if (einstellungen is null)
        {
            einstellungen = new EinstellungenFenster(bereich);
            einstellungen.Closed += (_, _) => einstellungen = null;
            einstellungen.Show();
        }
        einstellungen.Activate();
    }

    public void EinrichtungZeigen()
    {
        if (einrichtung is null)
        {
            einrichtung = new EinrichtungFenster();
            einrichtung.Closed += (_, _) => einrichtung = null;
            einrichtung.Show();
        }
        einrichtung.Activate();
    }

    /// <summary>Baut die offenen Fenster in der neuen Sprache neu auf.</summary>
    public void SpracheGeaendert()
    {
        Daten.Oberflaeche.SpracheAnwenden();
        var ansicht = haupt is { IsVisible: true } ? haupt.Aktuell : (Ansicht?)null;
        haupt?.EndgueltigSchliessen();
        haupt = null;
        var mitEinrichtung = einrichtung is not null;
        einrichtung?.Close();
        einstellungen?.Close();
        if (ansicht is { } a) Zeigen(a);
        if (mitEinrichtung) EinrichtungZeigen();
        EinstellungenZeigen();
        Aktualisieren();
    }
}
