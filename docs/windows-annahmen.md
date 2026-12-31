# Windows: Entscheide, Grenzen und Testliste

Wie sich Chronos unter Windows verhält, was es nicht kann und was vor einem Release auf einem echten Gerät zu prüfen ist. Den technischen Aufbau beschreibt [windows-konzept.md](windows-konzept.md).

Bei jedem Bau des Setups laufen auf GitHub Actions der Selbsttest, die Installation pro Person und als SYSTEM sowie `test-ausnahmen.ps1`. Die Liste unten wurde mit 0.3.9 auf einem Gerät ganz durchgegangen, ausser der Messung im Alltag.

## Entschieden

- **Browser:** Alle werden ab Werk ganz aufgenommen, auch private Fenster in Chrome, Edge und Firefox, und sind auch für die KI erlaubt. Folge: Dort angezeigte Kennwörter und Schlüssel können in Bild und Text landen, und Auszüge daraus an die KI gehen. Erkannte Geheimnisse schwärzt Chronos im Text vorher, einfache Kennwörter ohne Bezeichnung erkennt es nicht. Wer das nicht will, trägt „InPrivate“ oder `chrome.exe` in die Ausnahmen oder unter „Nicht für KI“ ein.
- **Ausgenommene Fenster im Hintergrund:** Schwarz wird nur der sichtbare Teil. Ein Fenster davor zählt nur, wenn es sicher dicht ist. Bei Store-Apps, Windows Terminal, durchscheinenden und besonders geformten Fenstern bleibt die ganze Fläche schwarz.
- **Tastenkürzel:** Ctrl+Alt+Win+F (Suche), Z (Zeitleiste) und S (KI fragen), änderbar. Dieselben Buchstaben wie auf dem Mac.
- **Einwilligung:** Aufnahme und Autostart beginnen immer erst nach „Einverstanden“, auch bei zentraler Installation.
- **Texterkennung:** Deutsch vor Englisch, eine Sprache auf einmal.
- **Paket:** mit eingebauter .NET-Laufzeit, rund 80 MB.
- **Proxy:** Ein Proxy mit Anmeldung bekommt für die KI die Windows-Anmeldung.
- **Symbol beenden:** Die Aufnahme läuft weiter, wie auf dem Mac.
- **Signatur:** vorerst keine Authenticode-Signatur.
- **Verteilung und Update:** ein `Setup.exe` für Gerät oder Person, unbeaufsichtigt installierbar. Updates über die Geräteverwaltung, bei Installation pro Person auch in der App. Schalter und Einzelheiten: [technik.md](technik.md#installieren-und-aktualisieren).

### Verhalten des Setups

- Ist Chronos für das ganze Gerät installiert, fragt es bei jeder Anmeldung nach der Einwilligung, bis die Person zustimmt. Wer danach den Autostart abschaltet, wird in Ruhe gelassen.
- Entfernt die Geräteverwaltung die Installation für das Gerät, bleiben Autostart-Eintrag und API-Schlüssel bei den Personen zurück. Die Aufnahmen bleiben in jedem Fall.

## Bekannte Grenzen

- Ein Fenster, das kürzer als etwa 70 ms sichtbar ist, bemerkt Chronos nicht. Im nachgestellten Test (56'369 Fensterwechsel, 75'121 Bilder) rutschte sonst nichts durch.
- Ob ein Fenster durchscheint, verrät Windows nicht in jedem Fall. Zeichnet eine App selbst Glas mit älteren Aufrufen, kann Geschütztes dahinter sichtbar bleiben.
- Ist ein geschütztes Fenster offen, wird auch die Taskleiste geschwärzt, weil sie Titel zeigen kann.
- Wer private Fenster ausnimmt: Ist eines offen, auch ein minimiertes, sind Dialoge desselben Browsers ebenfalls geschützt. Bei Chrome, Brave, Vivaldi und Opera ist Inkognito am Titel nicht erkennbar.
- Unter 2 GB freiem Platz hält die Aufnahme an und meldet es. Ab 5 GB räumt sie auf, 10 GB bleiben frei.
- Mitteilungen (Toasts) gehören Windows, nicht der App. Eine Mitteilung einer ausgenommenen App kann im Bild landen.
- Fenster ohne erkennbare App gelten als geschützt. Liegt ein solches unsichtbar über dem ganzen Bildschirm, wäre alles schwarz. `ChronosAufnahme fenster` zeigt es.
- Die Namen der Fenster für Alt+Tab und Taskansicht sind bei Microsoft nicht dokumentiert und können sich mit einem Windows-Update ändern.
- Bei Remotedesktop nimmt Chronos möglicherweise nichts auf.

## Test auf einem Gerät

**Auf einem Firmengerät vorher klären:** Darf dort der Bildschirm aufgenommen werden, und lässt der Virenschutz das Programm zu?

`build/Chronos-Setup-<Version>.exe` auf dem Gerät starten und „nur für mich“ wählen. Warnt SmartScreen: Weitere Informationen › Trotzdem ausführen. Bei Installation für das ganze Gerät liegt das Programm unter `$env:ProgramFiles\Chronos`.

### 1. Gerät prüfen (5 Minuten)

```powershell
& "$env:LOCALAPPDATA\Programs\Chronos\ChronosAufnahme.exe" selbsttest
```

```powershell
& "$env:LOCALAPPDATA\Programs\Chronos\ChronosAufnahme.exe" fenster
```

Beide Ausgaben enthalten keine Fenstertitel und keine Bildinhalte. Erwartet: kein `FEHLER`, Video HEVC, Deutsch und Englisch vorhanden.

### 2. Ausnahmen (das Wichtigste)

- [ ] 1Password (oder ein anderer Passwort-Manager) im Vordergrund: Der Bildschirm fehlt in der Zeitleiste
- [ ] Dasselbe im Hintergrund, teilweise hinter Word: Word ist ganz zu sehen, der Rest des Passwort-Managers schwarz
- [ ] Mit „InPrivate“ und „Privater Modus“ in den Ausnahmen, privates Fenster in Edge und Firefox: `ChronosAufnahme fenster` muss „geschützt“ zeigen. Auch mit offener Aufklappliste, „Speichern unter“ und Bild-im-Bild
- [ ] Alt+Tab, Win+Tab, Maus über der Taskleiste, Fenster andocken: Der Inhalt geschützter Fenster taucht nirgends auf
- [ ] 200 schnelle Wechsel, Verschieben, Minimieren. **Taucht ein geschütztes Fenster auch nur einmal auf: abbrechen und melden**
- [ ] Zweiter Bildschirm mit anderer Skalierung: Die schwarze Fläche sitzt genau

### 3. Funktion

- [ ] Einrichtung, Symbol, Pause, Sperren und Entsperren, Standby, Dock ab- und anstecken
- [ ] Suche mit Umlauten, Zeitleiste blättern, Text aus dem Bild kopieren
- [ ] Einrichtung bis zum Schluss, dann alle sechs Bereiche der Einstellungen einmal öffnen
- [ ] Hell und dunkel, Deutsch und Englisch, 125 und 150 Prozent Skalierung
- [ ] „KI fragen“ mit einem eingerichteten KI-Dienst
- [ ] Letzte 15 Minuten im Menü des Symbols löschen: Die Rückfrage nennt den Beginn, danach fehlt der Abschnitt in Zeitleiste und Suche
- [ ] Lesezeichen setzen (Ctrl+D), finden, entfernen. Tagesübersicht kopieren und als CSV in Excel öffnen
- [ ] Ab- und wieder anmelden: Chronos startet von selbst

### 4. Messung im Alltag (drei Tage)

```powershell
& "$env:LOCALAPPDATA\Programs\Chronos\ChronosAufnahme.exe" messung
```

Die Zielwerte stehen im [Konzept](windows-konzept.md#woran-wir-den-erfolg-messen).

### Bei Problemen

Protokolle: `%LOCALAPPDATA%\Chronos\aufnahme.log` und `oberflaeche.log`. Fenstertitel stehen dort nicht drin.
