# Sicherheit / Security

## Deutsch

Chronos zeichnet den Bildschirm auf. Lücken können darum sehr persönliche Daten betreffen.

**Bitte melde sie vertraulich, nicht als Issue:** auf GitHub unter [Security › Report a vulnerability](https://github.com/netwolkch/chronos/security/advisories/new).

Hilfreich sind Version, Betriebssystem, Schritte zum Nachstellen und mögliche Folgen. Schicke keine echten Aufnahmen, Passwörter oder Daten anderer Personen mit.

Dazu gehört zum Beispiel:

- Eine ausgenommene App oder ein privates Fenster (Mac) taucht in einer Aufnahme auf
- Daten gehen an einen Dienst, obwohl die KI ausgeschaltet ist
- Ein fremdes Update lässt sich installieren

Bekannte Grenzen sind keine Lücken: Aufnahmen liegen unverschlüsselt im Benutzerordner (dafür FileVault oder BitLocker einschalten), und unter Windows werden private Browserfenster aufgenommen, solange man sie nicht ausnimmt. Mehr dazu in [technik.md](docs/technik.md#datenschutz) und [windows-annahmen.md](docs/windows-annahmen.md#bekannte-grenzen).

Behoben werden Lücken nur in der neuesten Version.

## English

Chronos records the screen, so vulnerabilities may expose very personal data.

**Please report them privately, not as an issue:** on GitHub under [Security › Report a vulnerability](https://github.com/netwolkch/chronos/security/advisories/new).

Please include the version, operating system, steps to reproduce and possible impact. Do not send real recordings, passwords or other people's data.

Known limits are not vulnerabilities: recordings are stored unencrypted in your user folder (turn on FileVault or BitLocker), and on Windows private browser windows are recorded unless you exclude them.

Fixes are only made in the latest version.
