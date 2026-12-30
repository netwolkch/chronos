// UpdateModell.cs – Updates über GitHub: tägliche Suche, Installation auf Klick
// Kontext: Benutzerkontext, UI-Thread. Die tägliche Suche ist aus, bis man sie einschaltet. Vorher geht keine Anfrage hinaus. Installiert wird nie ohne Klick.
// Ist Chronos für das ganze Gerät installiert, kann die App sich nicht ersetzen und meldet neue Versionen nur.

using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using Chronos.Kern;
using Chronos.Windows;
using static Chronos.Kern.Texte;

namespace Chronos.App;

internal enum UpdateStand { Keiner, Sucht, Aktuell, Bereit, Laedt, Fehler }

internal sealed class UpdateModell
{
    public UpdateStand Stand { get; private set; }
    public string Fehler { get; private set; } = "";
    public UpdateRelease? Release { get; private set; }
    public event Action? Geaendert;
    private bool abgeloest;

    public static Version Installiert { get; } = typeof(App).Assembly.GetName().Version is { } v ? new(v.Major, v.Minor, v.Build) : new(0, 0, 0);
    public bool Beschaeftigt => Stand is UpdateStand.Sucht or UpdateStand.Laedt;
    public static bool Taeglich
    {
        get => Daten.Oberflaeche.UpdateTaeglich == true;
        set { Daten.Oberflaeche.UpdateTaeglich = value; Daten.Oberflaeche.Speichern(); }
    }

    private void Melden(UpdateStand s, string fehler = "") { (Stand, Fehler) = (s, fehler); Geaendert?.Invoke(); }

    /// <summary>
    /// Umstieg: Bis 0.3.11 brauchte die Suche einen GitHub-Token. Wer einen hinterlegt hat, sucht weiter täglich
    /// (ausser es war abgeschaltet). Der Token wird nicht mehr gebraucht und darum gelöscht.
    /// </summary>
    private void TokenAbloesen()
    {
        if (abgeloest) return;
        abgeloest = true;
        const string konto = "https://api.github.com";
        try
        {
            if (Daten.Geheimnisse.Lesen(konto) is null) return;
            if (Daten.Oberflaeche.UpdateTaeglich is null) Taeglich = Daten.Oberflaeche.UpdateAutomatisch ?? true;
            Daten.Geheimnisse.Loeschen(konto);
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or IOException or UnauthorizedAccessException) { } // beim nächsten Start nochmals
    }

    /// <summary>Nur beim Rendern der Vorschau.</summary>
    public void VorschauStand()
    {
        Stand = UpdateStand.Bereit;
        Release = new(new(9, 9, 9), new("https://github.com/"), new("https://api.github.com/"), "", new("https://api.github.com/"));
    }

    /// <summary>Wird laufend aufgerufen, sucht höchstens einmal in 24 Stunden.</summary>
    public void TaeglichSuchen()
    {
        TokenAbloesen();
        var o = Daten.Oberflaeche;
        if (!Taeglich || Beschaeftigt || (o.UpdateGesucht is { } z && (DateTimeOffset.Now - z).Duration() < TimeSpan.FromDays(1))) return;
        _ = Suchen(melden: true);
    }

    public async Task Suchen(bool melden = false)
    {
        if (Beschaeftigt) return;
        Melden(UpdateStand.Sucht);
        var o = Daten.Oberflaeche;
        try
        {
            o.UpdateGesucht = DateTimeOffset.Now;
            o.Speichern();
            Aufraeumen();
            var r = await new UpdateDienst().NeuesterRelease();
            Release = r is not null && r.Version > Installiert ? r : null;
            Melden(Release is null ? UpdateStand.Aktuell : UpdateStand.Bereit);
            if (Release is null || !melden || o.UpdateGemeldet == Release.Version.ToString()) return;
            o.UpdateGemeldet = Release.Version.ToString();
            o.Speichern();
            App.Hier.Melden(L($"Chronos {Release.Version} ist da", $"Chronos {Release.Version} is available"),
                            L("Klicken, um die Einstellungen zu öffnen.", "Click to open settings."), () => App.Hier.EinstellungenZeigen());
        }
        catch (Exception e) { Melden(UpdateStand.Fehler, e.Message); }
    }

    private static string Ordner => Path.Combine(Path.GetTempPath(), "Chronos-Update");

    private static void Aufraeumen()
    {
        try { if (Directory.Exists(Ordner)) Directory.Delete(Ordner, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    /// <summary>Lädt, prüft und startet das Setup. Es beendet Chronos selbst und öffnet danach die neue Version.</summary>
    public async Task Installieren()
    {
        if (Beschaeftigt || Release is not { } gefunden || Installation.Art != Einbau.Person) return;
        Melden(UpdateStand.Laedt);
        try
        {
            var dienst = new UpdateDienst();
            // Seit der Suche kann eine neuere Version erschienen sein
            var r = await dienst.NeuesterRelease() is { } neu && neu.Version > gefunden.Version ? neu : gefunden;
            var setup = await dienst.Laden(r, Ordner);
            using var p = Process.Start(new ProcessStartInfo(setup)
            {
                UseShellExecute = false,
                ArgumentList = { "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/CURRENTUSER", $"/LOG={Path.Combine(Daten.Ablage.Ordner, "update.log")}" },
            })!;
            await p.WaitForExitAsync();
            // Hierher kommt es nur, wenn das Setup Chronos nicht beendet hat
            throw new UpdateFehler(L($"Das Setup ist gescheitert (Code {p.ExitCode}). Einzelheiten stehen in update.log.", $"Setup failed (code {p.ExitCode}). See update.log for details."));
        }
        catch (Exception e) { Melden(UpdateStand.Fehler, e.Message); }
    }
}

/// <summary>Abschnitt in Einstellungen › Allgemein.</summary>
internal sealed class UpdateAbschnitt : StackPanel
{
    private readonly UpdateModell m;

    public UpdateAbschnitt(UpdateModell modell)
    {
        m = modell;
        Aufbauen();
        Loaded += (_, _) => { m.Geaendert -= Aufbauen; m.Geaendert += Aufbauen; Aufbauen(); };
        Unloaded += (_, _) => m.Geaendert -= Aufbauen;
    }

    private void Aufbauen()
    {
        Children.Clear();
        var taeglich = new CheckBox { IsChecked = UpdateModell.Taeglich };
        taeglich.Click += (_, _) => UpdateModell.Taeglich = taeglich.IsChecked == true;
        Children.Add(Bau.Zeile(L("Täglich nach Updates suchen", "Check for updates daily"), taeglich));

        var bereit = m.Stand == UpdateStand.Bereit ? m.Release : null;
        var selbst = Installation.Art == Einbau.Person;
        var knopf = bereit is not null && selbst
            ? Bau.Knopf(L($"{bereit.Version} installieren", $"Install {bereit.Version}"), m.Installieren, wichtig: true)
            : Bau.Knopf(L("Jetzt suchen", "Check Now"), () => m.Suchen());
        knopf.IsEnabled = !m.Beschaeftigt;
        var text = Bau.Hinweis(m.Stand switch
        {
            UpdateStand.Sucht => L("Sucht …", "Checking …"),
            UpdateStand.Laedt => L("Lädt und prüft, danach startet Chronos neu …", "Downloading and verifying, then Chronos restarts …"),
            UpdateStand.Aktuell => L($"Chronos ist aktuell ({UpdateModell.Installiert}).", $"Chronos is up to date ({UpdateModell.Installiert})."),
            UpdateStand.Bereit when !selbst => L($"Version {bereit!.Version} ist da. Deine IT verteilt sie auf dieses Gerät.", $"Version {bereit!.Version} is available. Your IT department rolls it out to this device."),
            _ => "",
        });
        text.VerticalAlignment = VerticalAlignment.Center;
        text.Margin = new Thickness(4, 0, 12, 0);
        var reihe = Bau.Reihe(knopf, text);
        if (bereit?.Seite is { } seite)
            reihe.Children.Add(Bau.Knopf(L("Was ist neu?", "What’s New?"), () => EinrichtungFenster.Oeffnen(seite.ToString())));
        Children.Add(reihe);
        if (m.Stand == UpdateStand.Fehler) Children.Add(Bau.Hinweis(m.Fehler, warnung: true));
        Children.Add(Bau.Hinweis(L(
            "Chronos verbindet sich dafür mit GitHub und sendet nichts aus deinen Aufnahmen. Installiert wird erst auf Klick.",
            "Chronos connects to GitHub for this and sends nothing from your recordings. Updates are only installed when you click.")));
    }
}
