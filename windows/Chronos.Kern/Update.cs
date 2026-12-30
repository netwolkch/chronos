// Update.cs – neueste Version im öffentlichen GitHub-Repo finden und laden
// Kontext: Benutzerkontext, nur Oberfläche. Ohne Anmeldung: GitHub sieht nur die IP-Adresse und den Namen „Chronos“.
// Das Setup hat keine Authenticode-Signatur. Geprüft werden darum zwei Dinge, fehlt eines, wird nichts installiert:
// - die Prüfsumme, die GitHub nennt (schützt vor beschädigten Downloads);
// - die Signatur `Chronos-Setup-<Version>.exe.sig` mit dem eigenen Schlüssel (UpdateSchluessel.cs). Sie deckt Version und
//   Prüfsumme ab. Damit lässt ein Release, das jemand mit Schreibrechten am Repo oder mit gestohlenen Zugangsdaten anlegt,
//   sich nicht installieren, und auch kein älteres Setup unter neuer Nummer.

using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using static Chronos.Kern.Texte;

namespace Chronos.Kern;

public sealed record UpdateRelease(Version Version, Uri? Seite, Uri Datei, string Sha256, Uri Signatur);

public sealed class UpdateFehler(string text) : Exception(text);

/// <param name="schluessel">Öffentlicher Schlüssel (PEM). Nur Tests geben einen anderen als den eingebauten an.</param>
public sealed class UpdateDienst(HttpMessageHandler? handler = null, string schluessel = UpdateSchluessel.Oeffentlich)
{
    public const string Repo = "netwolkch/chronos";
    private static readonly Uri Neuester = new($"https://api.github.com/repos/{Repo}/releases/latest");
    private const long Hoechstens = 500_000_000, HoechstensSignatur = 1024;

    /// <summary>Was signiert wird. scripts/release.sh baut denselben Text.</summary>
    public static byte[] Signiert(Version version, string sha256) => System.Text.Encoding.ASCII.GetBytes($"chronos-windows-setup\n{version}\n{sha256}\n");

    private readonly HttpClient client = new(handler ?? new SocketsHttpHandler
    {
        AllowAutoRedirect = false, UseCookies = false, DefaultProxyCredentials = CredentialCache.DefaultCredentials,
    }) { Timeout = TimeSpan.FromMinutes(15) };

    /// <summary>1.2.3 oder v1.2.3, sonst null.</summary>
    public static Version? VersionLesen(string? s)
    {
        var teile = (s?.StartsWith('v') == true ? s[1..] : s ?? "").Split('.');
        return teile.Length == 3 && teile.All(t => t.Length is > 0 and < 9 && t.All(char.IsAsciiDigit)) ? new(string.Join('.', teile)) : null;
    }

    private async Task<HttpResponseMessage> Holen(Uri ziel, string art, CancellationToken ct)
    {
        for (var i = 0; i < 5; i++)
        {
            if (ziel.Scheme != "https") throw Unlesbar();
            using var r = new HttpRequestMessage(HttpMethod.Get, ziel);
            r.Headers.TryAddWithoutValidation("User-Agent", "Chronos");
            r.Headers.TryAddWithoutValidation("Accept", art);
            if (ziel.Host == Neuester.Host) r.Headers.TryAddWithoutValidation("X-GitHub-Api-Version", "2022-11-28");
            HttpResponseMessage a;
            try { a = await client.SendAsync(r, HttpCompletionOption.ResponseHeadersRead, ct); }
            catch (HttpRequestException e) { throw new UpdateFehler(L($"Keine Verbindung zu GitHub: {e.Message}", $"No connection to GitHub: {e.Message}")); }
            if (a.StatusCode == HttpStatusCode.OK) return a;
            using (a)
            {
                if ((int)a.StatusCode is 301 or 302 or 303 or 307 or 308 && a.Headers.Location is { } l) { ziel = new Uri(ziel, l); continue; }
                throw (int)a.StatusCode switch
                {
                    403 or 429 => new UpdateFehler(L("GitHub nimmt gerade keine Anfragen von diesem Anschluss an. Versuche es in einer Stunde nochmals.", "GitHub is not accepting requests from this connection right now. Try again in an hour.")),
                    404 => new UpdateFehler(L("Auf GitHub ist kein Release zu finden.", "No release was found on GitHub.")),
                    var n => new UpdateFehler(L($"GitHub antwortet mit Fehler {n}.", $"GitHub responds with error {n}.")),
                };
            }
        }
        throw Unlesbar();
    }

    private static UpdateFehler NichtSigniert() => new(L("Das Update ist nicht mit dem Schlüssel von Chronos signiert. Es wurde nicht installiert.", "The update is not signed with the Chronos key. It was not installed."));
    private static UpdateFehler Unlesbar() => new(L("Der Release auf GitHub hat nicht die erwartete Form.", "The release on GitHub does not have the expected form."));

    /// <summary>Der neueste Release. null: nichts für Windows dabei.</summary>
    public async Task<UpdateRelease?> NeuesterRelease(CancellationToken ct = default)
    {
        using var a = await Holen(Neuester, "application/vnd.github+json", ct);
        try
        {
            using var json = JsonDocument.Parse(await a.Content.ReadAsStringAsync(ct));
            var wurzel = json.RootElement;
            var version = VersionLesen(wurzel.GetProperty("tag_name").GetString()) ?? throw Unlesbar();
            var seite = wurzel.TryGetProperty("html_url", out var h) && Uri.TryCreate(h.GetString(), UriKind.Absolute, out var u) && u is { Scheme: "https", Host: "github.com" } ? u : null;
            var name = $"Chronos-Setup-{version}.exe";
            Uri? setup = null, signatur = null;
            string? summe = null;
            foreach (var datei in wurzel.GetProperty("assets").EnumerateArray())
            {
                var n = datei.GetProperty("name").GetString();
                if (n != name && n != name + ".sig") continue;
                var url = new Uri(datei.GetProperty("url").GetString()!);
                if (url.Scheme != "https" || url.Host != Neuester.Host) throw Unlesbar();
                if (n == name)
                {
                    setup = url;
                    summe = datei.TryGetProperty("digest", out var s) ? s.GetString() : null;
                    if (summe?.StartsWith("sha256:") != true || summe.Length != 71) throw Unlesbar();
                }
                else signatur = url;
            }
            if (setup is null) return null;
            if (signatur is null) throw NichtSigniert();
            return new(version, seite, setup, summe![7..].ToLowerInvariant(), signatur);
        }
        catch (Exception e) when (e is JsonException or KeyNotFoundException or InvalidOperationException or UriFormatException or ArgumentNullException) { throw Unlesbar(); }
    }

    /// <summary>Prüft die Signatur über Version und Prüfsumme mit dem eingebauten Schlüssel.</summary>
    public bool SignaturGueltig(Version version, string sha256, byte[] signatur)
    {
        if (string.IsNullOrWhiteSpace(schluessel)) return false;
        try
        {
            using var ec = ECDsa.Create();
            ec.ImportFromPem(schluessel);
            return ec.KeySize == 256 && ec.VerifyData(Signiert(version, sha256), signatur, HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence);
        }
        catch (Exception e) when (e is ArgumentException or CryptographicException) { return false; }
    }

    private async Task<byte[]> SignaturLaden(Uri ziel, CancellationToken ct)
    {
        using var a = await Holen(ziel, "application/octet-stream", ct);
        await using var von = await a.Content.ReadAsStreamAsync(ct);
        var puffer = new byte[HoechstensSignatur + 1];
        var gelesen = 0;
        for (int n; gelesen < puffer.Length && (n = await von.ReadAsync(puffer.AsMemory(gelesen), ct)) > 0;) gelesen += n;
        if (gelesen > HoechstensSignatur) throw NichtSigniert();
        return puffer[..gelesen];
    }

    /// <summary>Lädt das Setup in den Ordner. Stimmen Prüfsumme oder Signatur nicht, bleibt nichts liegen.</summary>
    public async Task<string> Laden(UpdateRelease r, string ordner, CancellationToken ct = default)
    {
        // Zuerst die Signatur: Ohne gültige wird das Setup gar nicht erst geladen
        if (!SignaturGueltig(r.Version, r.Sha256, await SignaturLaden(r.Signatur, ct))) throw NichtSigniert();
        Directory.CreateDirectory(ordner);
        var pfad = Path.Combine(ordner, $"Chronos-Setup-{r.Version}.exe");
        try
        {
            using var summe = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            using (var a = await Holen(r.Datei, "application/octet-stream", ct))
            await using (var von = await a.Content.ReadAsStreamAsync(ct))
            await using (var nach = new FileStream(pfad, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                var puffer = new byte[1 << 16];
                long gelesen = 0;
                for (int n; (n = await von.ReadAsync(puffer, ct)) > 0;)
                {
                    if ((gelesen += n) > Hoechstens) throw Unlesbar();
                    summe.AppendData(puffer, 0, n);
                    await nach.WriteAsync(puffer.AsMemory(0, n), ct);
                }
            }
            if (Convert.ToHexStringLower(summe.GetHashAndReset()) != r.Sha256) throw new UpdateFehler(L("Der Download ist beschädigt.", "The download is damaged."));
            return pfad;
        }
        catch (Exception e)
        {
            try { File.Delete(pfad); } catch (IOException) { }
            if (e is HttpRequestException) throw new UpdateFehler(L($"Der Download ist abgebrochen: {e.Message}", $"The download was interrupted: {e.Message}"));
            throw;
        }
    }
}
