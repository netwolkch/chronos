<p align="center">
  <img src="docs/bilder/symbol.png" width="112" alt="Symbol von Chronos: ein Ring aus Abschnitten">
</p>

<h1 align="center">Chronos</h1>

<p align="center">
  <strong>Finde wieder, was du auf deinem Mac gesehen hast.</strong><br>
  Chronos merkt sich, was auf deinem Bildschirm war, und macht es durchsuchbar. Alles bleibt auf deinem Mac, solange du die KI nicht einschaltest.
</p>

<p align="center">
  <strong>Deutsch</strong> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/netwolkch/chronos/releases/latest/download/Chronos.zip">Für Mac laden</a> ·
  <a href="https://github.com/netwolkch/chronos/releases/latest/download/Chronos-Setup.exe">Für Windows laden</a> ·
  <a href="#installation">Installation</a> ·
  <a href="#windows">Windows</a> ·
  <a href="docs/technik.md">Technische Dokumentation</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/bilder/suche-dunkel.png">
  <img src="docs/bilder/suche-hell.png" alt="Suche nach „velotour“: links vier Treffer aus Kalender, Vorschau, Notizen und Mail, rechts der gefundene Bildschirm mit markiertem Wort">
</picture>

Die Website von letzter Woche, die Zahl aus einer Präsentation, die Nachricht, die du nicht mehr findest: Du hast es gesehen, weisst aber nicht mehr, wo. In Chronos suchst du nach einem Wort und siehst den Bildschirm von damals.

## Was Chronos kann

- **Suchen:** Findet deutschen und englischen Text, der auf dem Bildschirm lesbar war, auch in Bildern und PDFs. Eingrenzen lässt sich nach Zeitraum und App.
- **Zurückblättern:** Die Zeitleiste zeigt deinen Tag, eingefärbt nach App. Fahre mit der Maus darüber oder geh Bild für Bild zurück.
- **Wiederfinden:** Setz ein Lesezeichen mit Notiz an eine Stelle der Zeitleiste und spring später dorthin zurück.
- **Tagesübersicht:** Wie lange war welche App, welches Fenster vorne? Zum Kopieren oder als CSV für die Zeiterfassung, ganz ohne KI. Auf dem Mac gibt es sie als Prototyp auch nach Projekt: Die KI schlägt auf Klick eine Zuordnung vor, Korrekturen merkt sich Chronos.
- **KI fragen, wenn du willst:** Mit einem eigenen KI-Zugang (z. B. Langdock, Anthropic oder OpenAI) stellst du ganze Fragen wie „Woran habe ich gestern gearbeitet?“ und bekommst Antworten mit Belegen. Standardmässig ist das aus.
- **Weiterverwenden:** Text direkt aus dem alten Bild markieren und kopieren, oder das Bild als PNG sichern.
- **Pausieren:** Für 15 Minuten, eine Stunde, bis morgen früh oder bis du fortsetzt.
- **Ausnehmen:** Apps und private Fenster, die nie aufgenommen werden sollen. Passwort-Apps und private Browserfenster sind es von Anfang an.
- **Löschen:** Die letzten 15 Minuten oder die letzte Stunde, direkt im Menü.
- **Aufräumen:** Löscht alte Aufnahmen selbst, standardmässig nach einem Jahr oder ab 180 GB.

Chronos lebt in der Menüleiste, spricht Deutsch und Englisch und passt sich an Hell und Dunkel an.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/bilder/zeitleiste-dunkel.png">
  <img src="docs/bilder/zeitleiste-hell.png" alt="Zeitleiste eines Vormittags: der Bildschirm von 09:05 Uhr, darunter farbige Abschnitte pro App und eine kleine Vorschau">
</picture>

## Deine Daten

- **Alles bleibt lokal, ausser du schaltest die KI ein.** Deine Aufnahmen und Texte verlassen den Mac sonst nie, auch die Texterkennung läuft auf deinem Mac. Schaltest du die Suche nach Updates ein, fragt Chronos einmal am Tag bei GitHub nach einer neuen Version. Ab Werk ist sie aus.
- **Mit KI gehen Textauszüge hinaus, nie Bilder.** Sie gehen an den Dienst, den du einträgst, und nur wenn du eine Frage stellst. Was gesendet wurde, steht unter jeder Antwort. Apps und Fenster kannst du davon ausnehmen, siehe [KI und Datenschutz](docs/technik.md#ki-fragen).
- **Kein Ton.** Chronos macht Bilder, keine Tonaufnahmen.
- **Nur eine Pflicht-Freigabe:** die Bildschirmaufnahme. Chronos kann deinen Mac nicht steuern.
- **Gesperrt heisst Pause.** Bei gesperrtem Bildschirm oder Bildschirmschoner nimmt Chronos nichts auf.

> [!IMPORTANT]
> Chronos verschlüsselt die Aufnahmen nicht selbst. Schalte FileVault ein, damit sie auf der Festplatte geschützt sind. Die Einrichtung prüft das für dich.

Auf dem Bildschirm sind oft auch Daten anderer Leute. Kläre vor dem Einsatz bei der Arbeit, ob du das aufnehmen darfst.

## Installation

Du brauchst einen Mac mit Apple Silicon und macOS 26 oder neuer. Für Windows siehe [Windows](#windows).

1. [`Chronos.zip`](https://github.com/netwolkch/chronos/releases/latest/download/Chronos.zip) laden (immer die neueste Version), entpacken und `Chronos.app` in den Ordner „Programme“ verschieben.
2. Chronos öffnen. macOS blockiert den ersten Start, weil die App nicht von Apple geprüft ist.
3. In Systemeinstellungen › Datenschutz & Sicherheit ganz unten auf „Dennoch öffnen“ klicken.
4. Der Einrichtung folgen. In den Systemeinstellungen heisst der Eintrag für die Bildschirmaufnahme „Chronos Aufnahme“.

Lieber selbst bauen? Das geht mit drei Befehlen, siehe [Selbst bauen](docs/technik.md#selbst-bauen).

> [!NOTE]
> Chronos ist ein junges Projekt. Das fertige Release läuft bisher auf zwei Macs.

## Bedienung

| Taste | Was passiert |
| --- | --- |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>F</kbd> | Suche öffnen (änderbar) |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>Z</kbd> | Zeitleiste öffnen (änderbar) |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>S</kbd> | „KI fragen“ öffnen (änderbar, nur mit eingerichteter KI) |
| <kbd>↩</kbd> | Treffer in der Zeitleiste zeigen |
| <kbd>←</kbd> <kbd>→</kbd> | Ein Bild zurück oder vor, mit <kbd>⇧</kbd> zehn, mit <kbd>⌥</kbd> zum App-Wechsel |
| <kbd>⌘</kbd> <kbd>C</kbd> | Im Bild markierten Text kopieren |
| <kbd>⌘</kbd> <kbd>N</kbd> | In „KI fragen“: neue Frage |
| <kbd>⌘</kbd> <kbd>D</kbd> | In der Zeitleiste: Lesezeichen setzen und finden |
| <kbd>Esc</kbd> | Fenster schliessen |

So suchst du genauer:

| Eingabe | Findet |
| --- | --- |
| `"Reservation Hotel"` | genau diese Wortfolge |
| `velo*` | alle Wörter, die so beginnen |
| `velotour -hotel` | Velotour, aber ohne Hotel |
| `velotour app:mail` | nur in Mail |

**KI einrichten:** Einstellungen › KI öffnen, einschalten, API-Schlüssel eintragen und ein Modell wählen. Danach erscheint die Ansicht „KI fragen“.

**Etwas Falsches aufgenommen?** Im Menü der Menüleiste: „Letzte Aufnahmen löschen“. Chronos löscht ganze 5-Minuten-Abschnitte und sagt dir vorher, ab wann. Andere Zeiträume löschst du im Terminal, siehe [Zeitbereich löschen](docs/technik.md#terminal).

## Windows

Chronos gibt es auch für Windows 11 auf Intel und AMD, auf dem gleichen Stand wie für macOS: Suche, Zeitleiste, KI fragen, Pause und Ausnahmen, mit derselben Versionsnummer.

1. [`Chronos-Setup.exe`](https://github.com/netwolkch/chronos/releases/latest/download/Chronos-Setup.exe) laden (immer die neueste Version) und starten. Für dich allein braucht es keine Administratorrechte.
2. Warnt Windows, weil das Setup nicht signiert ist: „Weitere Informationen“ › „Trotzdem ausführen“.
3. Der Einrichtung folgen. Aufgenommen wird erst, wenn du zustimmst.

Das ist anders als auf dem Mac:

- **Private Browserfenster werden aufgenommen.** Wer das nicht will, trägt zum Beispiel „InPrivate“ bei den Ausnahmen ein. Bei Chrome hilft nur, den ganzen Browser auszunehmen. Passwort-Apps sind auch hier von Anfang an ausgenommen.
- **Tastenkürzel:** <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>Win</kbd> und dazu dieselben Buchstaben wie auf dem Mac: <kbd>F</kbd> für Suche, <kbd>Z</kbd> für Zeitleiste, <kbd>S</kbd> für „KI fragen“. Lesezeichen in der Zeitleiste: <kbd>Ctrl</kbd> <kbd>D</kbd>.
- **Verschlüsselung:** Statt FileVault schützt BitLocker die Aufnahmen auf der Festplatte. Schalte es ein.

Für die IT: Das Setup lässt sich [unbeaufsichtigt für das ganze Gerät installieren](docs/technik.md#installieren-und-aktualisieren).

## Mehr erfahren

- [Technische Dokumentation](docs/technik.md): Aufbau, Datenablage, Signierung, Tests, Releases
- [Windows: Entscheide, Grenzen und Testliste](docs/windows-annahmen.md)
- [Mögliche nächste Schritte](docs/naechste-schritte.md): Ideen für später
- [Chronos testen](docs/beta-test.md): Anleitung und Rückmeldung
- [Sicherheitslücke melden](SECURITY.md), bitte nicht als Issue

## Lizenz

Chronos steht unter der [Apache License 2.0](LICENSE). Sie gibt keine Rechte an den Namen und Logos „netwolk“ und „Chronos“ ([NOTICE](NOTICE)). Mitgelieferte fremde Bestandteile: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
