// KiKonfiguration.cs – Einstellungen der KI aus ki.json, Prüfung der Adresse
// Kontext: Benutzerkontext, nur Oberfläche. Eigene Datei statt einstellungen.json: Die Aufnahme kennt die KI nicht, und
// eine kaputte oder fehlende Datei heisst immer „aus“. Der API-Schlüssel steht nie hier, sondern in IGeheimnisse.
// Gleiche Regeln und Feldnamen wie Sources/ChronosKern/KI/KIKonfiguration.swift.

using System.Text.Json.Serialization;

namespace Chronos.Kern;

// In ki.json klein geschrieben: openai, anthropic
public enum KiSchnittstelle { Openai, Anthropic }

public enum KiVorlage { Langdock, Anthropic, Openai, Eigene }

public enum KiAdressFehlerArt { Ungueltig, Unverschluesselt }

public sealed class KiAdressFehler(KiAdressFehlerArt art) : Exception
{
    public KiAdressFehlerArt Art { get; } = art;
}

/// <summary>Geprüfte Basisadresse eines KI-Dienstes, immer ohne Schrägstrich am Ende.</summary>
public sealed record KiAdresse
{
    public string Basis { get; }
    public string Host { get; }
    /// <summary>Schema, Host und Port. Unter diesem Namen liegt der Schlüssel in IGeheimnisse: Ein Schlüssel geht so nie an
    /// einen anderen Server als den, für den er eingetragen wurde.</summary>
    public string Ursprung { get; }
    /// <summary>Der eigene PC. Nur hier ist http erlaubt, und nie über einen Proxy.</summary>
    public bool Lokal { get; }

    /// <summary>https überall, http nur für den eigenen PC. Wirft KiAdressFehler.</summary>
    public KiAdresse(string eingabe)
    {
        var s = eingabe.Trim().TrimEnd('/');
        foreach (var ende in new[] { "/chat/completions", "/messages", "/models" })
            if (s.EndsWith(ende, StringComparison.OrdinalIgnoreCase)) s = s[..^ende.Length];
        s = s.TrimEnd('/');
        // Uri macht aus \ still ein / und verschluckt Steuerzeichen. ? und # auch leer nicht, sonst landet der Pfad dahinter
        if (s.Any(c => c is '\\' or '?' or '#' || char.IsWhiteSpace(c) || char.IsControl(c)) || !s.Contains("://")
            || !Uri.TryCreate(s, UriKind.Absolute, out var u) || u.Host == "" || s.Split('/')[2].Contains('@'))
            throw new KiAdressFehler(KiAdressFehlerArt.Ungueltig);
        Host = (u.HostNameType == UriHostNameType.IPv6 ? u.Host : u.IdnHost).ToLowerInvariant();
        Lokal = Host is "localhost" or "127.0.0.1" or "[::1]";
        if (u.Scheme != Uri.UriSchemeHttps && u.Scheme != Uri.UriSchemeHttp) throw new KiAdressFehler(KiAdressFehlerArt.Ungueltig);
        if (u.Scheme == Uri.UriSchemeHttp && !Lokal) throw new KiAdressFehler(KiAdressFehlerArt.Unverschluesselt);
        Basis = s;
        Ursprung = $"{u.Scheme}://{Host}" + (u.IsDefaultPort ? "" : $":{u.Port}");
    }

    public static KiAdresse? Versuchen(string eingabe)
    {
        try { return new(eingabe); } catch (KiAdressFehler) { return null; }
    }

    public Uri Url(string ende) => new($"{Basis}/{ende}");
}

public sealed class KiKonfiguration
{
    public bool Eingeschaltet { get; set; }
    public KiVorlage Vorlage { get; set; } = KiVorlage.Langdock;
    /// <summary>Nur für die Vorlage „Eigene“.</summary>
    public KiSchnittstelle EigeneSchnittstelle { get; set; } = KiSchnittstelle.Openai;
    public string EigeneAdresse { get; set => field = value ?? ""; } = "";
    /// <summary>Modell pro Adresse, damit ein Wechsel der Vorlage nichts verliert.</summary>
    public Dictionary<string, string> Modelle { get; set => field = value ?? []; } = [];
    /// <summary>Adresse, für die der Hinweis „Was geht hinaus?“ bestätigt wurde. Weicht sie ab, geht nichts hinaus.</summary>
    public string? BestaetigteAdresse { get; set; }
    /// <summary>Nicht für KI: Namen von Programmdateien (msedge.exe) und Teile von Fenstertiteln.</summary>
    public List<string> GesperrteApps { get; set => field = value ?? []; } = [];
    public List<string> GesperrteTitel { get; set => field = value ?? []; } = [];

    [JsonIgnore]
    public KiSchnittstelle Schnittstelle => Vorlage switch
    {
        KiVorlage.Langdock or KiVorlage.Openai => KiSchnittstelle.Openai,
        KiVorlage.Anthropic => KiSchnittstelle.Anthropic,
        _ => EigeneSchnittstelle,
    };

    [JsonIgnore]
    public string AdressText => Vorlage switch
    {
        KiVorlage.Langdock => "https://api.langdock.com/openai/eu/v1/",
        KiVorlage.Anthropic => "https://api.anthropic.com/v1/",
        KiVorlage.Openai => "https://api.openai.com/v1/",
        _ => EigeneAdresse,
    };

    [JsonIgnore] public KiAdresse? Adresse => KiAdresse.Versuchen(AdressText);

    [JsonIgnore]
    public string Modell
    {
        get => Adresse is { } a ? Modelle.GetValueOrDefault(a.Basis) ?? "" : "";
        set { if (Adresse is { } a) Modelle[a.Basis] = value.Trim(); }
    }

    /// <summary>Darf Chronos eine Verbindung aufbauen? (eingeschaltet und Hinweis für genau diese Adresse bestätigt)</summary>
    [JsonIgnore] public bool DarfVerbinden => Eingeschaltet && Adresse is { } a && a.Basis == BestaetigteAdresse;

    /// <summary>Kann man Fragen stellen?</summary>
    [JsonIgnore] public bool Bereit => DarfVerbinden && Modell != "";

    /// <summary>Name für „Frage an …“.</summary>
    [JsonIgnore]
    public string DienstName => Vorlage switch
    {
        KiVorlage.Langdock => "Langdock",
        KiVorlage.Anthropic => "Anthropic",
        KiVorlage.Openai => "OpenAI",
        _ => Adresse?.Host ?? "–",
    };

    public static KiKonfiguration Laden(string pfad) => Json.LesenOderSichern<KiKonfiguration>(pfad) ?? new();

    public void Speichern(string pfad) => Json.Schreiben(pfad, this);
}
