// KiDienst.cs – Verbindung zum KI-Dienst: Nachrichten, HTTP, Streaming
// Kontext: Benutzerkontext, nur Oberfläche. Aufgerufen wird sie nur über KiTuer (KiGespraech.cs). Zwei Schnittstellen:
// OpenAI-kompatibel (chat/completions) und Anthropic (messages). Gleich wie Sources/ChronosKern/KI/KIDienst.swift.

using System.Collections.Concurrent;
using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using static Chronos.Kern.Texte;

namespace Chronos.Kern;

/// <summary>Ein Teil einer Nachricht. Bewusst eine Liste statt eines einzelnen Textes, damit später weitere Arten dazukommen können.</summary>
public abstract record KiTeil
{
    public sealed record Text(string Inhalt) : KiTeil;
    /// <param name="Eingabe">JSON, so wie es der Dienst geliefert hat.</param>
    public sealed record Aufruf(string Id, string Name, string Eingabe) : KiTeil;
    public sealed record Ergebnis(string Id, string Inhalt) : KiTeil;
    /// <summary>Denkblock von Claude (JSON). Muss innerhalb einer Frage unverändert zurück.</summary>
    public sealed record Denken(string Json) : KiTeil;
}

public enum KiRolle { Nutzer, Ki }

public sealed record KiNachricht(KiRolle Rolle, IReadOnlyList<KiTeil> Teile);

/// <param name="Schema">JSON-Schema der Eingabe.</param>
public sealed record KiWerkzeugBeschreibung(string Name, string Text, string Schema);

/// <param name="WerkzeugeErlaubt">false: Die KI muss jetzt antworten (Obergrenze erreicht).</param>
public sealed record KiAnfrage(string System, IReadOnlyList<KiNachricht> Nachrichten, IReadOnlyList<KiWerkzeugBeschreibung> Werkzeuge, bool WerkzeugeErlaubt);

public enum KiEnde { Fertig, Werkzeuge, Abgeschnitten, Abgelehnt }

public sealed record KiAntwort(IReadOnlyList<KiTeil> Teile, KiEnde Ende)
{
    public string Text => string.Concat(Teile.OfType<KiTeil.Text>().Select(t => t.Inhalt));
}

public enum KiFehlerArt
{
    NichtErlaubt,
    Schluessel,      // 401, 403
    NichtGefunden,   // 404: Adresse oder Modell
    Limit,           // 429
    Umleitung, KeineVerbindung, Dienst, Unverstaendlich, Abgelehnt, Leer,
    /// <summary>Ein Auszug liess sich nicht schwärzen, er ging darum nicht hinaus.</summary>
    NichtGeschwaerzt,
    /// <summary>Hier auf dem PC, der ganze Text steht in Detail.</summary>
    Lokal,
}

public sealed class KiFehler(KiFehlerArt art, string detail = "", int code = 0) : Exception
{
    public KiFehlerArt Art { get; } = art;
    public string Detail { get; } = detail;
    public int Code { get; } = code;

    /// <summary>Verständlicher Text für die Oberfläche.</summary>
    public override string Message => Art switch
    {
        KiFehlerArt.NichtErlaubt => L("Die KI ist ausgeschaltet oder die Adresse ist noch nicht bestätigt (Einstellungen › KI).", "AI is turned off or the address has not been confirmed yet (Settings › AI)."),
        KiFehlerArt.Schluessel => L("Der Dienst lehnt den API-Schlüssel ab. Prüfe ihn in Einstellungen › KI.", "The service rejected the API key. Check it in Settings › AI."),
        KiFehlerArt.NichtGefunden => L("Adresse oder Modell gibt es beim Dienst nicht. Prüfe beides in Einstellungen › KI.", "The service does not know this address or model. Check both in Settings › AI."),
        KiFehlerArt.Limit => L("Das Limit des Dienstes ist erreicht. Versuche es in einer Minute noch einmal.", "The service's limit has been reached. Try again in a minute."),
        KiFehlerArt.Umleitung => L("Der Dienst wollte auf eine andere Adresse umleiten. Chronos folgt nicht, damit nichts an einen fremden Server geht.", "The service tried to redirect to another address. Chronos does not follow, so nothing goes to an unknown server."),
        KiFehlerArt.KeineVerbindung => L($"Keine Verbindung zum Dienst: {Detail}", $"Could not connect to the service: {Detail}"),
        KiFehlerArt.Dienst => L("Der Dienst meldet einen Fehler", "The service reported an error") + (Code > 0 ? $" ({Code})" : "") + (Detail == "" ? "." : $": {Detail}"),
        KiFehlerArt.Unverstaendlich => L("Die Antwort des Dienstes ist unvollständig oder nicht lesbar. Passt die Schnittstelle in Einstellungen › KI?", "The service's answer is incomplete or not readable. Is the interface in Settings › AI correct?"),
        KiFehlerArt.Abgelehnt => L("Der Dienst hat die Antwort verweigert.", "The service declined to answer."),
        KiFehlerArt.Leer => L("Der Dienst hat keine Antwort geliefert. Versuche es noch einmal.", "The service returned no answer. Try again."),
        KiFehlerArt.Lokal => Detail,
        _ => L("Ein Textauszug liess sich nicht auf Passwörter und Nummern prüfen. Chronos hat ihn nicht gesendet und die Frage abgebrochen.", "A text excerpt could not be checked for passwords and numbers. Chronos did not send it and stopped the question."),
    };
}

public interface IKiDienst
{
    /// <summary>Schickt die Anfrage und liefert die ganze Antwort. <paramref name="text"/> meldet den Text, sobald er eintrifft.</summary>
    Task<KiAntwort> Antworten(KiAnfrage a, Action<string> text, CancellationToken ct);
    Task<List<string>> Modelle(CancellationToken ct);
}

public sealed class KiHttpDienst(KiAdresse adresse, KiSchnittstelle schnittstelle, string modell, string? schluessel,
                                 HttpMessageHandler? handler = null) : IKiDienst
{
    private static readonly TimeSpan Ohnedaten = TimeSpan.FromSeconds(180), Gesamt = TimeSpan.FromSeconds(600);

    // Je einer für alle Gespräche. Lokal ohne Proxy: http ginge sonst unverschlüsselt über einen fremden Rechner
    private static readonly Lazy<HttpClient> Entfernt = new(() => Bauen(Verbindung(true))), Lokal = new(() => Bauen(Verbindung(false)));

    /// <summary>Modelle, die Werkzeuge nur mit reasoning_effort none annehmen. Gemerkt bis zum Beenden, damit nicht jede
    /// Anfrage zweimal hinausgeht.</summary>
    private static readonly ConcurrentDictionary<string, bool> OhneDenken = new();
    private readonly string merkname = $"{adresse.Basis} {modell}";

    private readonly HttpClient client = handler is not null ? Bauen(handler) : (adresse.Lokal ? Lokal : Entfernt).Value;
    private readonly string? schluessel = string.IsNullOrEmpty(schluessel) ? null : schluessel;

    /// <summary>Keine Umleitungen: Schlüssel und Text gingen sonst an einen anderen Server. Keine Cookies.</summary>
    private static SocketsHttpHandler Verbindung(bool proxy) => new()
    {
        AllowAutoRedirect = false, UseCookies = false, UseProxy = proxy, PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        // Firmenproxys verlangen oft die Windows-Anmeldung
        DefaultProxyCredentials = proxy ? CredentialCache.DefaultCredentials : null,
    };

    private static HttpClient Bauen(HttpMessageHandler h) => new(h) { Timeout = Timeout.InfiniteTimeSpan };

    private HttpRequestMessage Anfrage(HttpMethod art, string ende)
    {
        // Unerlaubte Zeichen im Kopf: .NET würde den Schlüssel in der Fehlermeldung zeigen oder still weglassen
        if (schluessel?.Any(c => c is < '!' or > '~') == true) throw new KiFehler(KiFehlerArt.Schluessel);
        var r = new HttpRequestMessage(art, adresse.Url(ende));
        r.Headers.TryAddWithoutValidation("User-Agent", "Chronos");
        var bearer = true;
        if (schnittstelle == KiSchnittstelle.Anthropic)
        {
            r.Headers.TryAddWithoutValidation("anthropic-version", adresse.Host == "api.anthropic.com" ? "2026-10-21" : "2023-06-01");
            // Langdock verlangt auch auf der Anthropic-Schnittstelle Bearer, sonst gilt x-api-key
            bearer = adresse.Host == "langdock.com" || adresse.Host.EndsWith(".langdock.com", StringComparison.Ordinal);
        }
        if (schluessel is not null) r.Headers.TryAddWithoutValidation(bearer ? "Authorization" : "x-api-key", bearer ? $"Bearer {schluessel}" : schluessel);
        return r;
    }

    public Task<List<string>> Modelle(CancellationToken ct) => MitFrist(async frist =>
    {
        using var r = Anfrage(HttpMethod.Get, "models");
        using var a = await client.SendAsync(r, HttpCompletionOption.ResponseHeadersRead, frist.Token).ConfigureAwait(false);
        await Pruefen(a, frist.Token).ConfigureAwait(false);
        var o = KiJson.Lesen(await a.Content.ReadAsByteArrayAsync(frist.Token).ConfigureAwait(false));
        if (o.Liste("data") is not { } l) throw new KiFehler(KiFehlerArt.Unverstaendlich);
        return l.Select(m => m.Text("id")).OfType<string>().Distinct()
            .Order(StringComparer.Create(CultureInfo.InvariantCulture, CompareOptions.NumericOrdering | CompareOptions.IgnoreCase)).ToList();
    }, ct);

    public async Task<KiAntwort> Antworten(KiAnfrage a, Action<string> text, CancellationToken ct)
    {
        try { return await Senden(a, text, ct).ConfigureAwait(false); }
        catch (KiFehler f) when (f is { Art: KiFehlerArt.Dienst, Code: 400 } && schnittstelle == KiSchnittstelle.Openai
                                 && !OhneDenken.ContainsKey(merkname) && f.Detail.Contains("reasoning_effort"))
        {
            // Neuere OpenAI-Modelle denken von sich aus und lehnen das hier zusammen mit Werkzeugen ab.
            // Das Feld nur dann mitschicken: Andere Modelle und Server kennen es nicht.
            OhneDenken[merkname] = true;
            return await Senden(a, text, ct).ConfigureAwait(false);
        }
    }

    private Task<KiAntwort> Senden(KiAnfrage a, Action<string> text, CancellationToken ct) => MitFrist(async frist =>
    {
        var openai = schnittstelle == KiSchnittstelle.Openai;
        var k = openai ? OpenAiFormat.Koerper(a, modell) : AnthropicFormat.Koerper(a, modell);
        if (openai && OhneDenken.ContainsKey(merkname)) k["reasoning_effort"] = "none";
        IKiStromLeser leser = openai ? new OpenAiFormat.Leser() : new AnthropicFormat.Leser();

        using var r = Anfrage(HttpMethod.Post, openai ? "chat/completions" : "messages");
        r.Content = new StringContent(k.ToJsonString(Json.Kompakt), new MediaTypeHeaderValue("application/json"));
        r.Headers.TryAddWithoutValidation("Accept", "text/event-stream");
        using var antwort = await client.SendAsync(r, HttpCompletionOption.ResponseHeadersRead, frist.Token).ConfigureAwait(false);
        await Pruefen(antwort, frist.Token).ConfigureAwait(false);

        using var strom = await antwort.Content.ReadAsStreamAsync(frist.Token).ConfigureAwait(false);
        // Selbst an \n trennen: Umlaute können auf zwei Pakete verteilt sein
        var zeile = new MemoryStream();
        var puffer = new byte[8192];
        void Fertig()
        {
            if (leser.Zeile(zeile.GetBuffer().AsSpan(0, (int)zeile.Length)) is { Length: > 0 } t) text(t);
            zeile.SetLength(0);
        }
        while (!leser.Fertig)
        {
            frist.CancelAfter(Ohnedaten);
            var n = await strom.ReadAsync(puffer, frist.Token).ConfigureAwait(false);
            if (n == 0) { if (zeile.Length > 0) Fertig(); break; }
            for (var i = 0; i < n && !leser.Fertig; i++)
            {
                if (puffer[i] == '\n') Fertig(); else zeile.WriteByte(puffer[i]);
            }
        }
        return leser.Antwort();
    }, ct);

    /// <summary>Begrenzt die Dauer und übersetzt Fehler. Ein Abbruch durch den Benutzer bleibt OperationCanceledException.</summary>
    private static async Task<T> MitFrist<T>(Func<CancellationTokenSource, Task<T>> tun, CancellationToken ct)
    {
        using var gesamt = new CancellationTokenSource(Gesamt);
        using var frist = CancellationTokenSource.CreateLinkedTokenSource(ct, gesamt.Token);
        frist.CancelAfter(Ohnedaten);
        try { return await tun(frist).ConfigureAwait(false); }
        catch (Exception) when (ct.IsCancellationRequested) { throw new OperationCanceledException(ct); }
        catch (OperationCanceledException) { throw new KiFehler(KiFehlerArt.KeineVerbindung, L("Der Dienst antwortet nicht.", "The service does not respond.")); }
        catch (HttpRequestException e) { throw new KiFehler(KiFehlerArt.KeineVerbindung, Netzfehler(e)); }
        catch (IOException) { throw new KiFehler(KiFehlerArt.KeineVerbindung, L("Die Verbindung brach ab.", "The connection was lost.")); }
        // InvalidOperationException: ungültige Zeichen in einem JSON-Text
        catch (Exception e) when (e is JsonException or InvalidOperationException) { throw new KiFehler(KiFehlerArt.Unverstaendlich); }
    }

    private static string Netzfehler(HttpRequestException e) => e.HttpRequestError switch
    {
        HttpRequestError.NameResolutionError => L("Der Server wurde nicht gefunden.", "The server was not found."),
        HttpRequestError.ConnectionError => L("Der Server ist nicht erreichbar.", "The server cannot be reached."),
        HttpRequestError.SecureConnectionError => L("Das Zertifikat des Servers ist ungültig oder die Verschlüsselung passt nicht.", "The server's certificate is invalid or the encryption does not match."),
        HttpRequestError.ProxyTunnelError => L("Der Proxy lässt die Verbindung nicht zu.", "The proxy does not allow the connection."),
        _ => L("Die Verbindung brach ab.", "The connection was lost."),
    };

    private async Task Pruefen(HttpResponseMessage a, CancellationToken ct)
    {
        var n = (int)a.StatusCode;
        switch (n)
        {
            case >= 200 and < 300: return;
            case >= 300 and < 400: throw new KiFehler(KiFehlerArt.Umleitung);
            case 401 or 403: throw new KiFehler(KiFehlerArt.Schluessel);
            case 404: throw new KiFehler(KiFehlerArt.NichtGefunden);
            case 429: throw new KiFehler(KiFehlerArt.Limit);
        }
        var puffer = new byte[20_000];
        using var strom = await a.Content.ReadAsStreamAsync(ct).ConfigureAwait(false);
        var laenge = await strom.ReadAtLeastAsync(puffer, puffer.Length, throwOnEndOfStream: false, ct).ConfigureAwait(false);
        var t = "";
        try { t = KiJson.Meldung(KiJson.Lesen(puffer.AsSpan(0, laenge))); } catch (JsonException) { }
        // Manche Dienste wiederholen den Schlüssel in der Meldung
        throw new KiFehler(KiFehlerArt.Dienst, schluessel is null ? t : t.Replace(schluessel, "…"), n);
    }
}

/// <summary>Nachsichtiges Lesen: Fehlt ein Feld oder hat es einen anderen Typ, kommt null.</summary>
internal static class KiJson
{
    /// <summary>Wirft JsonException.</summary>
    public static JsonNode? Lesen(ReadOnlySpan<byte> d) => JsonNode.Parse(d, null, new JsonDocumentOptions { AllowDuplicateProperties = false });

    /// <summary>Objekt aus JSON-Text, leer wenn es keines ist.</summary>
    public static JsonObject Objekt(string json)
    {
        try { return Lesen(Encoding.UTF8.GetBytes(json)) as JsonObject ?? []; } catch (JsonException) { return []; }
    }

    public static JsonNode? Feld(this JsonNode? n, string name) => (n as JsonObject)?[name];
    public static JsonArray? Liste(this JsonNode? n, string name) => n.Feld(name) as JsonArray;
    public static string? Text(this JsonNode? n, string name) => n.Feld(name).AlsText();
    public static string? AlsText(this JsonNode? n) => n is JsonValue v && v.TryGetValue(out string? s) ? s : null;
    public static int? Zahl(this JsonNode? n, string name) => n.Feld(name) is JsonValue v && v.TryGetValue(out int i) ? i : null;

    /// <summary>Fehlertext aus {"error": {"message": …}}, {"error": "…"} oder {"message": …}.</summary>
    public static string Meldung(JsonNode? o) => Kuerzen(o.Feld("error").Text("message") ?? o.Text("error") ?? o.Text("message") ?? "", 300);

    /// <summary>Höchstens n Zeichen, ohne ein Emoji zu zerschneiden.</summary>
    public static string Kuerzen(string t, int n) => t.Length <= n ? t : t[..(n > 0 && char.IsHighSurrogate(t[n - 1]) ? n - 1 : n)];
}

/// <summary>Setzt die Antwort aus den Zeilen eines Server-Sent-Events-Stroms zusammen.</summary>
internal interface IKiStromLeser
{
    /// <summary>Verarbeitet eine Zeile und liefert neuen sichtbaren Text.</summary>
    string? Zeile(ReadOnlySpan<byte> d);
    bool Fertig { get; }
    KiAntwort Antwort();
}

internal static class Sse
{
    /// <summary>Inhalt einer Zeile „data: …“, sonst leer.</summary>
    public static ReadOnlySpan<byte> Inhalt(ReadOnlySpan<byte> d) => d.StartsWith("data:"u8) ? d[5..].Trim(" \r"u8) : default;
}

internal static class OpenAiFormat
{
    /// <summary>Nur Felder, die alle kompatiblen Server kennen (Langdock lehnt z. B. stream_options ab).</summary>
    public static JsonObject Koerper(KiAnfrage a, string modell)
    {
        var n = new JsonArray(new JsonObject { ["role"] = "system", ["content"] = a.System });
        foreach (var x in a.Nachrichten)
        {
            var texte = new List<string>();
            var aufrufe = new JsonArray();
            foreach (var t in x.Teile)
            {
                switch (t)
                {
                    case KiTeil.Text s: texte.Add(s.Inhalt); break;
                    case KiTeil.Aufruf c:
                        aufrufe.Add((JsonNode)new JsonObject
                        {
                            ["id"] = c.Id, ["type"] = "function",
                            ["function"] = new JsonObject { ["name"] = c.Name, ["arguments"] = c.Eingabe == "" ? "{}" : c.Eingabe },
                        });
                        break;
                    case KiTeil.Ergebnis e:
                        n.Add((JsonNode)new JsonObject { ["role"] = "tool", ["tool_call_id"] = e.Id, ["content"] = e.Inhalt });
                        break;
                }
            }
            if (x.Rolle == KiRolle.Nutzer)
            {
                if (texte.Count > 0) n.Add((JsonNode)new JsonObject { ["role"] = "user", ["content"] = string.Join("\n", texte) });
                continue;
            }
            var m = new JsonObject { ["role"] = "assistant", ["content"] = string.Concat(texte) };
            if (aufrufe.Count > 0) m["tool_calls"] = aufrufe;
            n.Add((JsonNode)m);
        }
        return new JsonObject
        {
            ["model"] = modell, ["messages"] = n, ["stream"] = true, ["tool_choice"] = a.WerkzeugeErlaubt ? "auto" : "none",
            ["tools"] = new JsonArray([.. a.Werkzeuge.Select(w => new JsonObject
            {
                ["type"] = "function",
                ["function"] = new JsonObject { ["name"] = w.Name, ["description"] = w.Text, ["parameters"] = KiJson.Objekt(w.Schema) },
            })]),
        };
    }

    public sealed class Leser : IKiStromLeser
    {
        private readonly StringBuilder text = new();
        private readonly SortedDictionary<int, (string Id, string Name, string Eingabe)> aufrufe = [];
        private string? grund;
        public bool Fertig { get; private set; }

        public string? Zeile(ReadOnlySpan<byte> d)
        {
            var p = Sse.Inhalt(d);
            if (p.IsEmpty) return null;
            if (p.SequenceEqual("[DONE]"u8)) { Fertig = true; return null; }
            var o = KiJson.Lesen(p) as JsonObject ?? throw new KiFehler(KiFehlerArt.Unverstaendlich);
            if (o["error"] is not null) throw new KiFehler(KiFehlerArt.Dienst, KiJson.Meldung(o));
            if (o.Liste("choices") is not { Count: > 0 } wahl) return null;
            grund = wahl[0].Text("finish_reason") ?? grund;
            var delta = wahl[0].Feld("delta");
            foreach (var t in delta.Liste("tool_calls") ?? [])
            {
                var i = t.Zahl("index") ?? aufrufe.Count;
                var x = aufrufe.GetValueOrDefault(i, (Id: "", Name: "", Eingabe: ""));
                if (t.Text("id") is { Length: > 0 } id) x.Id = id;
                if (t.Feld("function").Text("name") is { Length: > 0 } name) x.Name = name;
                x.Eingabe += t.Feld("function").Text("arguments");
                aufrufe[i] = x;
            }
            var neu = delta.Text("content");
            text.Append(neu);
            return neu;
        }

        public KiAntwort Antwort()
        {
            // Ohne finish_reason ist die Verbindung mittendrin abgebrochen
            if (grund is null) throw new KiFehler(KiFehlerArt.Unverstaendlich);
            var teile = new List<KiTeil>();
            if (text.Length > 0) teile.Add(new KiTeil.Text(text.ToString()));
            if (grund == "content_filter") return new(teile, KiEnde.Abgelehnt);
            if (grund == "length") return new(teile, KiEnde.Abgeschnitten);
            // Manche Server melden „stop“, obwohl sie Werkzeuge aufrufen
            foreach (var (i, x) in aufrufe) teile.Add(new KiTeil.Aufruf(x.Id == "" ? $"aufruf_{i}" : x.Id, x.Name, x.Eingabe));
            return new(teile, aufrufe.Count == 0 ? KiEnde.Fertig : KiEnde.Werkzeuge);
        }
    }
}

internal static class AnthropicFormat
{
    public static JsonObject Koerper(KiAnfrage a, string modell) => new()
    {
        ["model"] = modell, ["max_tokens"] = 16_000, ["stream"] = true, ["system"] = a.System,
        ["messages"] = new JsonArray([.. a.Nachrichten.Select(x => new JsonObject
        {
            ["role"] = x.Rolle == KiRolle.Nutzer ? "user" : "assistant",
            ["content"] = new JsonArray([.. x.Teile.Select(Teil)]),
        })]),
        ["tool_choice"] = new JsonObject { ["type"] = a.WerkzeugeErlaubt ? "auto" : "none" },
        ["tools"] = new JsonArray([.. a.Werkzeuge.Select(w => new JsonObject
        {
            ["name"] = w.Name, ["description"] = w.Text, ["input_schema"] = KiJson.Objekt(w.Schema),
        })]),
    };

    private static JsonObject Teil(KiTeil t) => t switch
    {
        KiTeil.Text s => new() { ["type"] = "text", ["text"] = s.Inhalt },
        KiTeil.Aufruf c => new() { ["type"] = "tool_use", ["id"] = c.Id, ["name"] = c.Name, ["input"] = KiJson.Objekt(c.Eingabe) },
        KiTeil.Ergebnis e => new() { ["type"] = "tool_result", ["tool_use_id"] = e.Id, ["content"] = e.Inhalt },
        KiTeil.Denken d => KiJson.Objekt(d.Json),
        _ => throw new InvalidOperationException(),
    };

    public sealed class Leser : IKiStromLeser
    {
        private readonly SortedDictionary<int, JsonObject> bloecke = [];
        private readonly Dictionary<int, string> eingaben = [];
        private string? grund;
        public bool Fertig { get; private set; }

        public string? Zeile(ReadOnlySpan<byte> d)
        {
            var p = Sse.Inhalt(d);
            if (p.IsEmpty) return null;
            var o = KiJson.Lesen(p) as JsonObject ?? throw new KiFehler(KiFehlerArt.Unverstaendlich);
            var i = o.Zahl("index") ?? 0;
            switch (o.Text("type"))
            {
                case "content_block_start":
                    bloecke[i] = o["content_block"]?.DeepClone() as JsonObject ?? [];
                    return bloecke[i].Text("text");
                case "content_block_delta":
                    var x = o["delta"];
                    string? Anhaengen(string feld)
                    {
                        if (x.Text(feld) is not { } s) return null;
                        if (!bloecke.TryGetValue(i, out var b)) bloecke[i] = b = [];
                        b[feld] = b.Text(feld) + s;
                        return s;
                    }
                    switch (x.Text("type"))
                    {
                        case "text_delta": return Anhaengen("text");
                        case "thinking_delta": Anhaengen("thinking"); break;
                        case "signature_delta": Anhaengen("signature"); break;
                        case "input_json_delta": eingaben[i] = eingaben.GetValueOrDefault(i) + x.Text("partial_json"); break;
                    }
                    break;
                case "message_delta": grund = o["delta"].Text("stop_reason") ?? grund; break;
                case "message_stop": Fertig = true; break;
                case "error": throw new KiFehler(KiFehlerArt.Dienst, KiJson.Meldung(o));
            }
            return null;
        }

        public KiAntwort Antwort()
        {
            var ende = grund switch
            {
                "tool_use" => KiEnde.Werkzeuge,
                "max_tokens" or "model_context_window_exceeded" => KiEnde.Abgeschnitten,
                "refusal" => KiEnde.Abgelehnt,
                "end_turn" or "stop_sequence" => KiEnde.Fertig,
                _ => throw new KiFehler(KiFehlerArt.Unverstaendlich),
            };
            var teile = new List<KiTeil>();
            foreach (var (i, b) in bloecke)
            {
                switch (b.Text("type"))
                {
                    case "text": if (b.Text("text") is { Length: > 0 } t) teile.Add(new KiTeil.Text(t)); break;
                    case "thinking" or "redacted_thinking": teile.Add(new KiTeil.Denken(b.ToJsonString(Json.Kompakt))); break;
                    case "tool_use" when ende == KiEnde.Werkzeuge:
                        teile.Add(new KiTeil.Aufruf(b.Text("id") ?? "", b.Text("name") ?? "", eingaben.GetValueOrDefault(i, "{}")));
                        break;
                }
            }
            return new(teile, ende);
        }
    }
}
