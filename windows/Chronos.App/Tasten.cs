// Tasten.cs – globale Tastenkürzel und das Feld, um sie zu ändern
// Kontext: Benutzerkontext, UI-Thread.

using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using static Chronos.Kern.Texte;

namespace Chronos.App;

/// <summary>Meldet Tastenkürzel bei Windows an und ruft die Aktion auf, auch wenn Chronos nicht vorne ist.</summary>
public sealed class Tasten : IDisposable
{
    [DllImport("user32.dll", SetLastError = true)] private static extern bool RegisterHotKey(nint fenster, int id, uint zusatz, uint taste);
    [DllImport("user32.dll")] private static extern bool UnregisterHotKey(nint fenster, int id);
    private const int WmHotkey = 0x0312;
    private const uint OhneWiederholung = 0x4000;

    // Nur für Nachrichten, HWND_MESSAGE
    private readonly HwndSource fenster = new(new HwndSourceParameters("Chronos Tasten") { ParentWindow = -3, WindowStyle = 0 });
    private readonly Dictionary<int, Action> aktionen = [];

    public Tasten() => fenster.AddHook((nint _, int nachricht, nint id, nint _, ref bool erledigt) =>
    {
        if (nachricht == WmHotkey && aktionen.TryGetValue((int)id, out var a)) { erledigt = true; a(); }
        return 0;
    });

    public static (ModifierKeys Zusatz, Key Taste)? Lesen(string text)
    {
        var teile = text.Split('+');
        var zusatz = ModifierKeys.None;
        foreach (var t in teile[..^1])
        {
            if (!Enum.TryParse<ModifierKeys>(t == "Ctrl" ? "Control" : t == "Win" ? "Windows" : t, out var z)) return null;
            zusatz |= z;
        }
        return zusatz != ModifierKeys.None && Enum.TryParse<Key>(teile[^1], out var taste) ? (zusatz, taste) : null;
    }

    public static string Schreiben(ModifierKeys z, Key t) => string.Concat(
        z.HasFlag(ModifierKeys.Control) ? "Ctrl+" : "", z.HasFlag(ModifierKeys.Alt) ? "Alt+" : "",
        z.HasFlag(ModifierKeys.Shift) ? "Shift+" : "", z.HasFlag(ModifierKeys.Windows) ? "Win+" : "", t);

    /// <summary>Ersetzt alle Kürzel. Liefert die, die schon ein anderes Programm benutzt.</summary>
    public List<string> Setzen(params (string Kuerzel, Action Aktion)[] liste)
    {
        foreach (var id in aktionen.Keys) UnregisterHotKey(fenster.Handle, id);
        aktionen.Clear();
        var vergeben = new List<string>();
        foreach (var (kuerzel, aktion) in liste)
        {
            if (kuerzel == "" || Lesen(kuerzel) is not var (zusatz, taste)) continue;
            var id = aktionen.Count + 1;
            if (RegisterHotKey(fenster.Handle, id, (uint)zusatz | OhneWiederholung, (uint)KeyInterop.VirtualKeyFromKey(taste))) aktionen[id] = aktion;
            else vergeben.Add(kuerzel);
        }
        return vergeben;
    }

    public void Dispose() { Setzen(); fenster.Dispose(); }
}

/// <summary>Zeigt ein Kürzel. Anklicken und neue Tasten drücken ändert es, Entf entfernt es.</summary>
public sealed class KuerzelFeld : TextBox
{
    public event Action<string>? Geaendert;

    public KuerzelFeld(string kuerzel, string name)
    {
        SetResourceReference(StyleProperty, typeof(TextBox));
        (Text, IsReadOnly, Width, IsReadOnlyCaretVisible) = (kuerzel, true, 170, false);
        ToolTip = L("Anklicken und neue Tasten drücken. Entf entfernt das Kürzel.", "Click and press new keys. Del removes the shortcut.");
        System.Windows.Automation.AutomationProperties.SetName(this, name);
    }

    protected override void OnGotKeyboardFocus(KeyboardFocusChangedEventArgs e) { base.OnGotKeyboardFocus(e); App.Hier.KuerzelAussetzen(); }
    protected override void OnLostKeyboardFocus(KeyboardFocusChangedEventArgs e) { base.OnLostKeyboardFocus(e); App.Hier.KuerzelAnwenden(); }

    protected override void OnPreviewKeyDown(KeyEventArgs e)
    {
        var taste = e.Key == Key.System ? e.SystemKey : e.Key;
        // Tab und Esc gehören der Bedienung des Fensters
        if (taste is Key.Tab or Key.Escape) return;
        e.Handled = true;
        if (taste is Key.LeftCtrl or Key.RightCtrl or Key.LeftAlt or Key.RightAlt or Key.LeftShift or Key.RightShift or Key.LWin or Key.RWin) return;
        var zusatz = Keyboard.Modifiers;
        if (Keyboard.IsKeyDown(Key.LWin) || Keyboard.IsKeyDown(Key.RWin)) zusatz |= ModifierKeys.Windows;
        string neu;
        if (taste is Key.Delete or Key.Back && zusatz == ModifierKeys.None) neu = "";
        else if (zusatz is ModifierKeys.None or ModifierKeys.Shift) return; // sonst wäre eine normale Taste überall blockiert
        else neu = Tasten.Schreiben(zusatz, taste);
        Text = neu;
        Geaendert?.Invoke(neu);
    }
}
