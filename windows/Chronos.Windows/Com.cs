// Com.cs – kleine Helfer für COM-Zeiger
// Kontext: Benutzerkontext. CsWin32 erzeugt rohe Zeiger statt RCWs, damit jede Freigabe sofort und sichtbar geschieht:
// Der Prozess läuft wochenlang, auf den Garbage Collector ist bei Texturen und Videobildern kein Verlass.

using Windows.Win32.System.Com;

namespace Chronos.Windows;

internal static unsafe class Com
{
    /// <summary>Gibt den Zeiger frei und setzt ihn auf null. Mehrfaches Aufrufen schadet nicht.</summary>
    public static void Frei<T>(ref T* zeiger) where T : unmanaged
    {
        if (zeiger == null) return;
        ((IUnknown*)zeiger)->Release();
        zeiger = null;
    }
}
