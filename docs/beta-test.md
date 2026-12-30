# Chronos testen: Anleitung für die Beta

Danke fürs Mitmachen! Die Installation dauert rund zehn Minuten. Danach arbeitest du normal weiter und meldest, was auffällt.

## Vor dem Start

- **Gerät:** Mac mit Apple Silicon und macOS 26 oder neuer, oder Windows 11 auf Intel oder AMD.
- **Verschlüsselung:** FileVault (Mac) oder BitLocker (Windows) muss eingeschaltet sein. Chronos verschlüsselt die Aufnahmen nicht selbst.
- **Andere Leute:** Auf deinem Bildschirm sind auch Daten anderer Personen. Kläre im Zweifel vorher, ob du sie aufnehmen darfst. Pausiere bei Bedarf, zum Beispiel wenn in einer Videokonferenz jemand seinen Bildschirm teilt.

## Installieren

Alle Dateien liegen unter [Releases](https://github.com/netwolkch/chronos/releases/latest).

### Mac

1. `Chronos-<Version>.zip` laden, entpacken und `Chronos.app` in den Ordner „Programme“ verschieben. Erst danach öffnen.
2. macOS blockiert den ersten Start, weil die App nicht von Apple geprüft ist. Meldung schliessen.
3. Systemeinstellungen › Datenschutz & Sicherheit, ganz unten: „Dennoch öffnen“.
4. Der Einrichtung folgen. Die Bildschirmaufnahme gibst du für „Chronos Aufnahme“ frei.

### Windows

1. `Chronos-Setup-<Version>.exe` laden, starten und nur für dich installieren. Administratorrechte braucht es nicht.
2. Warnt Windows, weil das Setup nicht signiert ist: „Weitere Informationen“ › „Trotzdem ausführen“.
3. Der Einrichtung folgen. Aufgenommen wird erst nach „Einverstanden“.

> [!WARNING]
> Unter Windows nimmt Chronos auch **private Browserfenster** auf. Willst du das nicht, trage „InPrivate“ (Edge) oder „Privater Modus“ (Firefox) bei den Ausnahmen ein. Bei Chrome hilft nur, den ganzen Browser auszunehmen.

## Das kannst du ausprobieren

| | Mac | Windows |
| --- | --- | --- |
| Suche | <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>F</kbd> | <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>Win</kbd> <kbd>F</kbd> |
| Zeitleiste | <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>Z</kbd> | <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>Win</kbd> <kbd>Z</kbd> |

- Etwas suchen, das du gestern oder letzte Woche gesehen hast
- In der Zeitleiste zurückblättern und Text aus einem alten Bild kopieren
- Eigene Ausnahmen eintragen und prüfen, ob diese Apps wirklich fehlen
- Sperren, Standby, Dock und zweiter Bildschirm: Läuft die Aufnahme danach weiter?
- Achte auf Akku, Lüfter und Tempo

Die KI-Ansicht „Fragen“ ist aus und für den Test nicht nötig. Schaltest du sie mit eigenem API-Schlüssel ein, gehen Textauszüge an den Dienst, den du einträgst, siehe [KI und Datenschutz](technik.md#ki-fragen).

## Rückmeldung geben

Erstelle ein [Issue](https://github.com/netwolkch/chronos/issues). Issues sind öffentlich. Hilfreich sind: Version, Gerät, was du gemacht hast und was passiert ist. Auch „läuft problemlos“ hilft.

**Taucht eine ausgenommene App trotzdem in einer Aufnahme auf, pausiere Chronos und melde es sofort.** Solche Fehler und andere Sicherheitslücken gehören nicht in ein Issue, sondern [vertraulich gemeldet](../SECURITY.md).

Bei Fehlern hilft das Protokoll. Es enthält keine Bildinhalte, aber zum Beispiel Namen von Apps:

- Mac: `~/Library/Logs/Chronos/aufnahme.log`
- Windows: `%LOCALAPPDATA%\Chronos\aufnahme.log` und `oberflaeche.log`

Schau das Protokoll durch, bevor du es anhängst. Verschicke keine Screenshots mit persönlichen Daten, Kundendaten oder Passwörtern.

## Aktualisieren

- **Windows:** Das neue Setup laden und starten.
- **Mac:** Einstellungen › Allgemein: „Chronos bei der Anmeldung starten“ ausschalten, dann „Menüleiste beenden“. `Chronos.app` ersetzen, öffnen und den Anmeldestart wieder einschalten.
- **Bequemer:** Unter Einstellungen › Allgemein › Updates aktualisiert sich Chronos auf Klick, siehe [Update in der App](technik.md#update-in-der-app).

Die Aufnahmen bleiben dabei erhalten.

## Wieder entfernen

- **Mac:** Einstellungen › Allgemein: „Chronos bei der Anmeldung starten“ ausschalten, „Menüleiste beenden“, dann `Chronos.app` löschen.
- **Windows:** Windows-Einstellungen › Apps › Chronos.

Die Aufnahmen bleiben auf dem Gerät, bis du diesen Ordner löschst (endgültig):

- Mac: `~/Library/Application Support/Chronos`
- Windows: `%LOCALAPPDATA%\Chronos`

Hast du für Version 0.3.11 oder älter einen GitHub-Token erstellt, widerrufe ihn auf GitHub.
