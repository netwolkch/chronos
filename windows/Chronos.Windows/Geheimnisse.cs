// Geheimnisse.cs – API-Schlüssel in der Anmeldeinformationsverwaltung von Windows
// Kontext: Benutzerkontext. Windows verschlüsselt den Eintrag für diesen Benutzer, er bleibt auf diesem Gerät.
// Zu sehen unter Systemsteuerung > Anmeldeinformationsverwaltung > Windows-Anmeldeinformationen.

using System.ComponentModel;
using System.Runtime.InteropServices;
using Chronos.Kern;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Security.Credentials;

namespace Chronos.Windows;

public sealed unsafe class Geheimnisse : IGeheimnisse
{
    private static string Ziel(string konto) => "ch.netwolk.chronos.ki:" + konto;

    public string? Lesen(string konto)
    {
        if (!PInvoke.CredRead(Ziel(konto), CRED_TYPE.CRED_TYPE_GENERIC, out var eintrag))
        {
            NichtGefunden("lesbar");
            return null;
        }
        try { return new string((char*)eintrag->CredentialBlob, 0, (int)eintrag->CredentialBlobSize / sizeof(char)); }
        finally { PInvoke.CredFree(eintrag); }
    }

    public void Schreiben(string konto, string wert)
    {
        fixed (char* ziel = Ziel(konto), benutzer = konto, daten = wert)
        {
            var eintrag = new CREDENTIALW
            {
                Type = CRED_TYPE.CRED_TYPE_GENERIC, TargetName = ziel, UserName = benutzer, Persist = CRED_PERSIST.CRED_PERSIST_LOCAL_MACHINE,
                CredentialBlob = (byte*)daten, CredentialBlobSize = (uint)(wert.Length * sizeof(char)),
            };
            if (!PInvoke.CredWrite(eintrag, 0)) throw Fehler("schreibbar");
        }
    }

    public void Loeschen(string konto)
    {
        if (!PInvoke.CredDelete(Ziel(konto), CRED_TYPE.CRED_TYPE_GENERIC)) NichtGefunden("löschbar");
    }

    /// <summary>Beim Entfernen von Chronos: Schlüssel der KI, und der Token für Updates aus Versionen bis 0.3.11.</summary>
    public static void AlleLoeschen()
    {
        uint anzahl;
        CREDENTIALW** liste;
        if (!PInvoke.CredEnumerate(Ziel("*"), out anzahl, out liste)) { NichtGefunden("lesbar"); return; }
        try { for (var i = 0; i < anzahl; i++) PInvoke.CredDelete(liste[i]->TargetName.ToString(), CRED_TYPE.CRED_TYPE_GENERIC); }
        finally { PInvoke.CredFree(liste); }
    }

    /// <summary>Fehlt der Eintrag, ist das in Ordnung. Jeder andere Fehler fliegt.</summary>
    private static void NichtGefunden(string was)
    {
        if (Marshal.GetLastPInvokeError() != (int)WIN32_ERROR.ERROR_NOT_FOUND) throw Fehler(was);
    }

    private static Win32Exception Fehler(string was) => new(Marshal.GetLastPInvokeError(), $"Anmeldeinformation nicht {was}");
}
