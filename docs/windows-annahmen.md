# Windows: Annahmen, offene Punkte und Test

Stand: 24.12.2026, Version 0.3.9.

| Geprüft | Ergebnis |
| --- | --- |
| Echtes Windows-Gerät, von Hand (24.12.2026) | Tests bestanden: Selbsttest, Ausnahmen und Funktion nach der Liste unten |
| Update in der App (damals noch mit Token), 0.3.8 auf 0.3.9 (24.12.2026) | hat geklappt |
| GitHub Actions, bei jedem Bau des Setups | Selbsttest, Setup pro Person und als SYSTEM, `test-ausnahmen.ps1`: 86 Bilder, 19 mit geschwärztem Fenster, 0 mit geschütztem Inhalt |

Noch offen: Messung über drei Arbeitstage, zentrale Verteilung über eine Geräteverwaltung, Signatur, weitere Geräte.

## Entschieden (23.12.2026)

- **Browser:** Alle werden ab Werk ganz aufgenommen, auch private Fenster in Chrome, Edge und Firefox, und sind auch für die KI erlaubt. Folge: Dort angezeigte Kennwörter und Schlüssel können in Bild und Text landen, und Auszüge daraus an die KI gehen. Erkannte Geheimnisse schwärzt Chronos im Text vorher, einfache Kennwörter ohne Bezeichnung erkennt es nicht. Wer das nicht will, trägt „InPrivate“ oder `chrome.exe` in die Ausnahmen oder unter „Nicht für KI“ ein.
- **Ausgenommene Fenster im Hintergrund:** Schwarz wird nur der sichtbare Teil. Ein Fenster davor zählt nur, wenn es sicher dicht ist. Bei Store-Apps, Windows Terminal, durchscheinenden und besonders geformten Fenstern bleibt die ganze Fläche schwarz.
- **Tastenkürzel:** Ctrl+Alt+Win+F (Suche), Z (Zeitleiste) und S (Fragen), änderbar. Dieselben Buchstaben wie auf dem Mac (Entscheid 24.12.2026). Bis 0.3.9 waren S und F vertauscht, unveränderte Kürzel stellt 0.3.10 um.
- **Einwilligung:** Aufnahme und Autostart beginnen immer erst nach „Einverstanden“, auch bei zentraler Installation.
- **Texterkennung:** Deutsch vor Englisch, eine Sprache auf einmal.
- **Paket:** mit eingebauter .NET-Laufzeit, rund 80 MB.
- **Proxy:** Der Firmenproxy bekommt für die KI die Windows-Anmeldung.
- **Symbol beenden:** Die Aufnahme läuft weiter, wie auf dem Mac.
- **Signatur:** vorerst keine, zusammen mit der Verteilung nochmals anschauen.
- **Verteilung und Update:** ein `Setup.exe` für Gerät oder Person, unbeaufsichtigt installierbar. Updates über die Geräteverwaltung, bei Installation pro Person auch in der App. Schalter und Einzelheiten: [technik.md](technik.md#installieren-und-aktualisieren).

### Beim Setup angenommen

- Ist Chronos für das ganze Gerät installiert, fragt es bei jeder Anmeldung nach der Einwilligung, bis die Person zustimmt. Wer danach den Autostart abschaltet, wird in Ruhe gelassen.
- Entfernt die Geräteverwaltung die Installation für das Gerät, bleiben Autostart-Eintrag und API-Schlüssel bei den Personen zurück. Die Aufnahmen bleiben in jedem Fall.
- Das Setup entsteht mit Inno Setup. Die Autoren bitten Firmen um den Kauf einer Lizenz, verlangen sie aber nicht zwingend.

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

Die Haken stehen für den ersten Durchgang am 24.12.2026 mit 0.3.9. Für weitere Geräte dieselbe Liste nochmals durchgehen.

**Vorher mit der IT klären:** Darf auf diesem Gerät der Bildschirm aufgenommen werden, und lässt der Virenschutz das Programm zu?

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

- [x] 1Password (oder ein anderer Passwort-Manager) im Vordergrund: Der Bildschirm fehlt in der Zeitleiste
- [x] Dasselbe im Hintergrund, teilweise hinter Word: Word ist ganz zu sehen, der Rest des Passwort-Managers schwarz
- [x] Mit „InPrivate“ und „Privater Modus“ in den Ausnahmen, privates Fenster in Edge und Firefox: `ChronosAufnahme fenster` muss „geschützt“ zeigen. Auch mit offener Aufklappliste, „Speichern unter“ und Bild-im-Bild
- [x] Alt+Tab, Win+Tab, Maus über der Taskleiste, Fenster andocken: Der Inhalt geschützter Fenster taucht nirgends auf
- [x] 200 schnelle Wechsel, Verschieben, Minimieren. **Taucht ein geschütztes Fenster auch nur einmal auf: abbrechen und melden**
- [x] Zweiter Bildschirm mit anderer Skalierung: Die schwarze Fläche sitzt genau

### 3. Funktion

- [x] Einrichtung, Symbol, Pause, Sperren und Entsperren, Standby, Dock ab- und anstecken
- [x] Suche mit Umlauten, Zeitleiste blättern, Text aus dem Bild kopieren
- [x] Einrichtung bis zum Schluss, dann alle sechs Bereiche der Einstellungen einmal öffnen
- [x] Hell und dunkel, Deutsch und Englisch, 125 und 150 Prozent Skalierung
- [x] Fragen mit Langdock
- [x] Ab- und wieder anmelden: Chronos startet von selbst

### 4. Drei Arbeitstage (offen)

```powershell
& "$env:LOCALAPPDATA\Programs\Chronos\ChronosAufnahme.exe" messung
```

Die Zielwerte stehen im [Konzept](windows-konzept.md#woran-wir-den-erfolg-messen).

### Bei Problemen

Protokolle: `%LOCALAPPDATA%\Chronos\aufnahme.log` und `oberflaeche.log`. Fenstertitel stehen dort nicht drin.
