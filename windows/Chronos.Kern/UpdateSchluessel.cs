// UpdateSchluessel.cs – öffentlicher Schlüssel, mit dem jedes Windows-Update signiert sein muss
// Kontext: Benutzerkontext. Wird von scripts/update-schluessel-erstellen.sh geschrieben, nicht von Hand ändern.
// Der private Schlüssel liegt nur im Schlüsselbund des Release-Macs („Chronos Update-Signatur“), nie im Repo.
// Leer: Es ist noch kein Schlüssel erstellt, die App installiert dann kein Update.

namespace Chronos.Kern;

public static class UpdateSchluessel
{
    public const string Oeffentlich = """
-----BEGIN PUBLIC KEY-----
MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE0YOUTrHkChaaIN1i9PbA9tFX0XyC
WE4fWlu48PZ/eirDS1Cx6j30ZWJNTNYdvTt2GMdNH7Gn8HPJ0eP+cVlQVg==
-----END PUBLIC KEY-----
""";
}
