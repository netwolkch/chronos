// UpdateTests.cs – Suche und Download von Updates gegen ein nachgestelltes GitHub
// Kontext: Tests, läuft überall.

using System.Net;
using System.Security.Cryptography;
using System.Text;
using Chronos.Kern;

static class UpdateTests
{
    private sealed class GitHub(Func<HttpRequestMessage, HttpResponseMessage> antwort) : HttpMessageHandler
    {
        public readonly List<(string Url, bool Angemeldet)> Anfragen = [];
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken ct)
        {
            Anfragen.Add((r.RequestUri!.ToString(), r.Headers.Authorization is not null));
            return Task.FromResult(antwort(r));
        }
    }

    private static HttpResponseMessage Text(string t, HttpStatusCode code = HttpStatusCode.OK) => new(code) { Content = new StringContent(t) };

    public static async Task Laufen(Action<string, bool> pruefe)
    {
        pruefe("Version lesen", UpdateDienst.VersionLesen("v0.3.10") > UpdateDienst.VersionLesen("0.3.9") && UpdateDienst.VersionLesen("1.2") is null
               && UpdateDienst.VersionLesen("1.2.x") is null && UpdateDienst.VersionLesen(null) is null && UpdateDienst.VersionLesen("1.-2.3") is null);

        var setup = Encoding.UTF8.GetBytes("Setup");
        var summe = Convert.ToHexStringLower(SHA256.HashData(setup));
        // Eigener Schlüssel wie aus scripts/update-schluessel-erstellen.sh, dazu ein fremder
        using var schluessel = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        using var fremd = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var pem = schluessel.ExportSubjectPublicKeyInfoPem();
        byte[] Signieren(ECDsa k, string version, string s) =>
            k.SignData(UpdateDienst.Signiert(new Version(version), s), HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence);
        var signatur = Signieren(schluessel, "0.4.0", summe);
        string Release(string name, string? digest, bool mitSignatur = true) =>
            $$"""{"tag_name":"v0.4.0","html_url":"https://github.com/x","assets":[{"name":"Chronos-0.4.0.zip","url":"https://api.github.com/a/1"},{"name":"{{name}}","url":"https://api.github.com/a/2","digest":{{(digest is null ? "null" : $"\"{digest}\"")}}}{{(mitSignatur ? $",{{\"name\":\"{name}.sig\",\"url\":\"https://api.github.com/a/3\"}}" : "")}}]}""";
        var json = Release("Chronos-Setup-0.4.0.exe", "sha256:" + summe);
        var umleitung = "https://objects.example.com/datei";
        var git = new GitHub(r =>
        {
            if (r.RequestUri!.Host != "api.github.com")
                return new(HttpStatusCode.OK) { Content = new ByteArrayContent(r.RequestUri.AbsolutePath == "/sig" ? signatur : setup) };
            if (r.RequestUri.AbsolutePath == "/a/2") return new(HttpStatusCode.Found) { Headers = { Location = new(umleitung) } };
            if (r.RequestUri.AbsolutePath == "/a/3") return new(HttpStatusCode.Found) { Headers = { Location = new("https://objects.example.com/sig") } };
            return Text(json);
        });
        var dienst = new UpdateDienst(git, pem);
        var release = await dienst.NeuesterRelease();
        pruefe("Release gefunden", release is { Version: { Major: 0, Minor: 4, Build: 0 }, Seite.Host: "github.com" } && release.Sha256 == summe
               && release.Signatur.AbsolutePath == "/a/3");

        var ordner = Path.Combine(Path.GetTempPath(), "chronos-update-test-" + Guid.NewGuid());
        async Task<bool> Scheitert(Func<Task> a) { try { await a(); return false; } catch (UpdateFehler) { return true; } }
        try
        {
            var pfad = await dienst.Laden(release!, ordner);
            pruefe("Download", File.ReadAllBytes(pfad).SequenceEqual(setup));
            pruefe("Nie angemeldet, Umleitung verfolgt", git.Anfragen.All(a => !a.Angemeldet) && git.Anfragen[^1].Url == umleitung);
            File.Delete(pfad);
            // Die Signatur deckt die Prüfsumme ab: Eine andere scheitert schon dort
            pruefe("Falsche Prüfsumme: nichts geladen", await Scheitert(() => dienst.Laden(release! with { Sha256 = new string('0', 64) }, ordner)) && Directory.GetFiles(ordner).Length == 0);
            // Signatur gültig, aber die geladene Datei ist eine andere: Die Prüfsumme fängt es ab
            setup = Encoding.UTF8.GetBytes("Anders");
            pruefe("Andere Datei: Datei weg", await Scheitert(() => dienst.Laden(release!, ordner)) && Directory.GetFiles(ordner).Length == 0);
            setup = Encoding.UTF8.GetBytes("Setup");
            pruefe("Signatur einer anderen Version", await Scheitert(() => dienst.Laden(release! with { Version = new(0, 5, 0) }, ordner)));
            signatur = Signieren(fremd, "0.4.0", summe);
            pruefe("Fremder Schlüssel: nichts geladen", await Scheitert(() => dienst.Laden(release!, ordner)) && Directory.GetFiles(ordner).Length == 0);
            signatur = new byte[2000];
            pruefe("Zu lange Signatur", await Scheitert(() => dienst.Laden(release!, ordner)));
            signatur = Signieren(schluessel, "0.4.0", summe);
            pruefe("Ohne eingebauten Schlüssel kein Update", await Scheitert(() => new UpdateDienst(git, "").Laden(release!, ordner)));
            umleitung = "http://objects.example.com/datei";
            pruefe("Keine Umleitung auf http", await Scheitert(() => dienst.Laden(release!, ordner)));
        }
        finally { Directory.Delete(ordner, true); }

        json = Release("Chronos-Setup-0.4.0.exe", null);
        pruefe("Ohne Prüfsumme kein Update", await Scheitert(() => dienst.NeuesterRelease()));
        json = Release("Chronos-Setup-0.4.0.exe", "sha256:" + summe, mitSignatur: false);
        pruefe("Ohne Signatur kein Update", await Scheitert(() => dienst.NeuesterRelease()));
        json = Release("Anderes.exe", "sha256:" + summe);
        pruefe("Release nur für den Mac", await dienst.NeuesterRelease() is null);
        json = "kein json";
        pruefe("Unlesbare Antwort", await Scheitert(() => dienst.NeuesterRelease()));
        foreach (var code in new[] { 401, 403, 404, 429, 500 })
            pruefe($"Fehler {code}", await Scheitert(() => new UpdateDienst(new GitHub(_ => Text("", (HttpStatusCode)code))).NeuesterRelease()));
    }
}
