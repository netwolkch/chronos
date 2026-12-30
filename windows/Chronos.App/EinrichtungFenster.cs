// EinrichtungFenster.cs – Einrichtung beim ersten Start, auch aus der Warnung erreichbar
// Kontext: Benutzerkontext. Windows fragt nicht, ob ein Programm den Bildschirm aufnehmen darf. Die Zustimmung holt Chronos
// darum hier selbst ein, vorher wird nichts aufgenommen. Die Liste prüft sich alle 2 s neu.

using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Chronos.Kern;
using Chronos.Windows;
using static Chronos.Kern.Texte;

namespace Chronos.App;

public sealed class EinrichtungFenster : Window
{
    private enum Stand { Ok, Offen, Warnung }

    private sealed record Lage(bool Zugestimmt, bool An, string AufnahmeText, bool AufnahmeOk, bool Autostart, string FehlendeSprachen,
                               string? Videoformat, bool? BitLocker, bool UpdateTaeglich, string? Fehler);

    private readonly StackPanel liste = new() { Margin = new Thickness(24, 0, 24, 0) };
    private readonly DispatcherTimer uhr = new() { Interval = TimeSpan.FromSeconds(2) };
    private readonly Button schliessen;
    private readonly TextBlock fuss = Bau.Hinweis("");
    private Lage? gezeigt;
    private bool? bitLocker;
    private string? fehler;

    public EinrichtungFenster()
    {
        Title = L("Chronos einrichten", "Set Up Chronos");
        (Width, Height, MinWidth, MinHeight) = (620, 720, 520, 480);
        WindowStartupLocation = WindowStartupLocation.CenterScreen;

        var kopf = Bau.Stapel(Bau.Titel(Title), Bau.Hinweis(L(
            "Chronos nimmt deinen Bildschirm lokal auf, damit du später wiederfindest, was du gesehen hast.",
            "Chronos records your screen locally so you can find again what you have seen.")));
        kopf.Margin = new Thickness(24, 20, 24, 8);
        schliessen = Bau.Knopf("", Close, wichtig: true);
        schliessen.IsDefault = true;
        var unten = new DockPanel { Margin = new Thickness(24, 8, 24, 16) };
        DockPanel.SetDock(schliessen, Dock.Right);
        unten.Children.Add(schliessen);
        fuss.VerticalAlignment = VerticalAlignment.Center;
        unten.Children.Add(fuss);

        var alles = new DockPanel();
        DockPanel.SetDock(kopf, Dock.Top);
        DockPanel.SetDock(unten, Dock.Bottom);
        alles.Children.Add(kopf);
        alles.Children.Add(unten);
        alles.Children.Add(new ScrollViewer { Content = liste, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        Content = alles;

        uhr.Tick += (_, _) => Pruefen();
        Loaded += (_, _) => { Pruefen(); uhr.Start(); _ = Task.Run(() => bitLocker = BitLockerAn()); };
        Closed += (_, _) => uhr.Stop();
    }

    private void Pruefen()
    {
        var o = Daten.Oberflaeche;
        var (bild, zustand) = Lagebild.Lesen(Daten.Ablage, Steuerung.Erwartet);
        var neu = new Lage(o.Zugestimmt, o.AufnahmeAn, bild.Text, bild.Art is LagebildArt.Laeuft or LagebildArt.Ruht or LagebildArt.Pausiert,
                           Autostart.IstEin, string.Join(", ", Texterkennung.FehlendeSprachen(Daten.Konfiguration().OcrSprachen)),
                           zustand?.Videoformat, bitLocker, UpdateModell.Taeglich, Steuerung.Fehler ?? fehler);
        // Nur bei einer Änderung neu bauen, sonst verlöre ein Knopf alle 2 s den Fokus. Die Zeit im Text ändert sich dauernd
        if (gezeigt is not null && neu with { AufnahmeText = "" } == gezeigt with { AufnahmeText = "" }) return;
        gezeigt = neu;
        Zeigen(neu);
    }

    private void Zeigen(Lage l)
    {
        liste.Children.Clear();
        var laeuft = l is { Zugestimmt: true, An: true };
        Schritt(laeuft ? l.AufnahmeOk ? Stand.Ok : Stand.Warnung : Stand.Offen, L("Bildschirm aufnehmen", "Record the Screen"), laeuft
            ? L("Chronos speichert alle paar Sekunden ein Bild deiner Bildschirme, wenn sich etwas geändert hat, und erkennt den Text darin. "
                + "Das Symbol neben der Uhr zeigt, ob aufgenommen wird. Dort kannst du jederzeit pausieren.",
                "Chronos saves an image of your screens every few seconds when something has changed and recognises the text in it. "
                + "The icon next to the clock shows whether it is recording. You can pause there at any time.")
            : L("Chronos speichert alle paar Sekunden ein Bild deiner Bildschirme und erkennt den Text darin. Alles bleibt auf diesem Gerät, "
                + "in deinem Benutzerordner. Passwort-Manager werden ausgelassen, private Browserfenster nicht. Weitere Apps kannst du ausschliessen. "
                + "Auf Bildern sind auch Nachrichten und Daten anderer Personen zu sehen: Kläre vorher ab, ob du sie aufnehmen darfst.",
                "Chronos saves an image of your screens every few seconds and recognises the text in it. Everything stays on this device, "
                + "in your user folder. Password managers are skipped, private browser windows are not. You can exclude more apps. "
                + "Images also show messages and data of other people: make sure you are allowed to record them."),
            laeuft ? null : Bau.Knopf(L("Einverstanden, Aufnahme starten", "I Agree, Start Recording"), () =>
            {
                Steuerung.Einschalten();
                Versuchen(() => Autostart.Ein(AutostartBefehl));
            }, wichtig: true),
            laeuft && !l.AufnahmeOk ? Bau.Hinweis(l.AufnahmeText, warnung: true) : null,
            laeuft && !l.AufnahmeOk ? Bau.Knopf(L("Neu starten", "Restart"), Steuerung.NeuStarten) : null,
            laeuft && !l.AufnahmeOk && File.Exists(Daten.Ablage.Protokoll) ? Bau.Knopf(L("Protokoll öffnen", "Open Log"), () => Oeffnen(Daten.Ablage.Protokoll)) : null,
            l.Fehler is null ? null : Bau.Hinweis(l.Fehler, warnung: true));

        Schritt(l.Autostart ? Stand.Ok : Stand.Offen, L("Bei der Anmeldung starten", "Start at Sign-in"),
            l.Autostart ? L("Chronos startet automatisch.", "Chronos starts automatically.")
                        : L("Chronos startet nicht von selbst. Hast du es im Task-Manager abgeschaltet, schalte es dort wieder ein.",
                            "Chronos does not start on its own. If you turned it off in Task Manager, turn it on again there."),
            l.Autostart ? null : Bau.Knopf(L("Einschalten", "Turn On"), () => Versuchen(() => Autostart.Ein(AutostartBefehl))));

        var ohneText = l.FehlendeSprachen != "";
        Schritt(ohneText ? Stand.Warnung : Stand.Ok, L("Texterkennung", "Text Recognition"), ohneText
            ? L($"Windows kann diese Sprachen noch nicht lesen: {l.FehlendeSprachen}. Füge sie unter Zeit und Sprache › Sprache und Region hinzu "
                + "(Optionen › Optische Zeichenerkennung) und starte die Aufnahme neu.",
                $"Windows cannot read these languages yet: {l.FehlendeSprachen}. Add them in Time & language › Language & region "
                + "(options › optical character recognition) and restart the recording.")
            : L("Deutsch und Englisch sind installiert. Der Text wird auf diesem Gerät erkannt.", "German and English are installed. Text is recognised on this device."),
            ohneText ? Bau.Knopf(L("Spracheinstellungen öffnen", "Open Language Settings"), () => Oeffnen("ms-settings:regionlanguage")) : null);

        if (l.Videoformat is { } format)
            Schritt(Stand.Ok, "Video", format == "HEVC"
                ? L("HEVC, das sparsamere Format.", "HEVC, the more compact format.")
                : L($"{format}, weil dieses Gerät kein HEVC schreiben oder lesen kann. Es funktioniert gleich, die Videos brauchen nur mehr Platz.",
                    $"{format}, because this device cannot write or read HEVC. It works the same, the videos just need more space."));

        Schritt(l.BitLocker switch { true => Stand.Ok, false => Stand.Warnung, null => Stand.Offen }, "BitLocker", l.BitLocker switch
        {
            true => L("Die Festplatte ist verschlüsselt.", "The disk is encrypted."),
            false => L("BitLocker ist aus. Bilder und Text liegen unverschlüsselt auf der Festplatte. Wende dich an deine IT.",
                       "BitLocker is off. Images and text are stored unencrypted on the disk. Please contact your IT."),
            null => L("Der Zustand liess sich nicht feststellen. Bilder und Text liegen in deinem Benutzerordner, den Schutz bei Diebstahl gibt BitLocker.",
                      "The state could not be determined. Images and text are in your user folder, BitLocker protects them against theft."),
        });

        Schritt(l.UpdateTaeglich ? Stand.Ok : Stand.Offen, L("Nach Updates suchen (freiwillig)", "Check for Updates (Optional)"),
            L("Fragt einmal am Tag bei GitHub nach einer neuen Version. Aus deinen Aufnahmen wird nichts gesendet, installiert wird erst auf Klick.",
              "Asks GitHub for a new version once a day. Nothing from your recordings is sent, updates are only installed when you click."),
            l.UpdateTaeglich ? null : Bau.Knopf(L("Einschalten", "Turn On"), () => Versuchen(() => UpdateModell.Taeglich = true)));

        var fertig = laeuft && l is { AufnahmeOk: true, Autostart: true } && !ohneText;
        schliessen.Content = fertig ? L("Fertig", "Done") : L("Später", "Later");
        fuss.Text = fertig ? L("Alles bereit.", "All set.") : L("Du findest die Einrichtung jederzeit unter Einstellungen › Allgemein.", "You can find setup at any time in Settings › General.");
    }

    private void Schritt(Stand stand, string titel, string text, params UIElement?[] teile)
    {
        var (zeichen, farbe, name) = stand switch
        {
            Stand.Ok => ("\uE73E", "SystemFillColorSuccessBrush", L("Erledigt", "Done")),
            Stand.Warnung => ("\uE7BA", "Warnfarbe", L("Achtung", "Attention")),
            _ => ("\uEA3A", "TextFillColorSecondaryBrush", L("Offen", "To do")),
        };
        var symbol = new TextBlock { Text = zeichen, Width = 30, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 0, 0) };
        symbol.SetResourceReference(StyleProperty, "Symbol");
        symbol.SetResourceReference(TextBlock.ForegroundProperty, farbe);
        System.Windows.Automation.AutomationProperties.SetName(symbol, name);
        var inhalt = Bau.Stapel(new TextBlock { Text = titel, FontWeight = FontWeights.SemiBold }, Bau.Hinweis(text));
        foreach (var t in teile.OfType<UIElement>())
        {
            if (t is Button b) b.HorizontalAlignment = HorizontalAlignment.Left;
            inhalt.Children.Add(t);
        }
        var reihe = new DockPanel();
        DockPanel.SetDock(symbol, Dock.Left);
        reihe.Children.Add(symbol);
        reihe.Children.Add(inhalt);
        liste.Children.Add(Bau.Karte(reihe));
    }

    internal static string AutostartBefehl => $"\"{Environment.ProcessPath}\" --hintergrund";

    private void Versuchen(Action a)
    {
        try { a(); fehler = null; } catch (Exception e) { fehler = e.Message; }
        Pruefen();
    }

    internal static void Oeffnen(string ziel)
    {
        try { using var _ = Process.Start(new ProcessStartInfo(ziel) { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception) { }
    }

    /// <summary>Über den Explorer, der braucht dafür keine Administratorrechte. null = unbekannt.</summary>
    private static bool? BitLockerAn()
    {
        try
        {
            dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")!)!;
            var laufwerk = Path.GetPathRoot(Daten.Ablage.Ordner)!;
            object? wert = shell.NameSpace(laufwerk).Self.ExtendedProperty("System.Volume.BitLockerProtection");
            // 1 ein, 2 aus, 3 wird verschlüsselt, 4 wird entschlüsselt, 5 angehalten, 6 ein und gesperrt
            return wert is null ? null : Convert.ToInt32(wert) switch { 1 or 3 or 6 => true, 2 or 4 or 5 => false, _ => null };
        }
        catch (Exception) { return null; }
    }
}
