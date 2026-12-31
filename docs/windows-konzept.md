# Windows: Aufbau und Entscheide

Warum Chronos für Windows so gebaut ist. Verhalten, bekannte Grenzen und die Testliste stehen in [windows-annahmen.md](windows-annahmen.md), Projekte, Bauen und Installieren in [technik.md](technik.md#windows).

**Ziel:** derselbe Umfang wie auf dem Mac, für Windows 11 auf Intel und AMD (x64). ARM vorerst nicht.

## In Kürze

| Teil | Entscheid | Grund |
| --- | --- | --- |
| Aufbau | Eigene Windows-App, gleiches Datenformat | Fast alles Schwierige hängt am Betriebssystem |
| Sprache | C# mit .NET 10, Oberfläche WPF | Windows-Funktionen und Oberfläche aus einer Hand |
| Bildschirm | Desktop Duplication | Kein gelber Rahmen, keine Paketidentität nötig |
| Texterkennung | Windows.Media.Ocr | In Windows enthalten |
| Video | HEVC, sonst H.264 | HEVC spart Platz, H.264 geht auf jedem Gerät |
| Index | SQLite mit demselben Schema | Suche, Zeitleiste und KI-Regeln bleiben gleich |

## Aufbau und Sprache

Verworfen:

- **Gemeinsamer Kern in Swift:** Zugriff auf Windows-Funktionen ist mühsam, SwiftUI gibt es dort nicht.
- **Rust:** gut für Aufnahme, Video und Index, aber ohne offiziell unterstützten Weg zu einer Windows-Oberfläche.
- **Electron:** hoher Speicherbedarf für ein Programm, das immer läuft.

Die Aufnahme ist ein eigener Prozess. Verfehlt sie einmal die Zielwerte, lässt sie sich einzeln ersetzen.

**Damit Mac und Windows nicht auseinanderlaufen**, teilen sie Testdaten statt Code: Beispiele für Schwärzen, Suchsyntax und Bildvergleich liegen als JSON in `gemeinsam/`, und beide Versionen müssen sie bestehen. Der Mac-Code gibt die Ergebnisse vor.

## Technik im Einzelnen

### Bildschirm aufnehmen

Windows.Graphics.Capture zeichnet einen gelben Rahmen um das Aufgenommene. Ihn abzuschalten braucht eine Freigabe und einen Eintrag im Paketmanifest [1]. Darum Desktop Duplication. Zu beachten:

- Bei gesperrtem Bildschirm, Benutzerkontensteuerung und Wechsel der Auflösung bricht der Zugriff ab und muss neu aufgebaut werden [2].
- Geräte mit zwei Grafikkarten und Bildschirme mit unterschiedlicher Skalierung oder HDR separat prüfen.

### Ausnahmen

**Das ist der wichtigste Unterschied zum Mac.** macOS entfernt ausgenommene Fenster schon beim Screenshot. Unter Windows darf nur ein Programm selbst seine Fenster ausblenden [3]. Chronos tut es darum nachträglich:

1. Fensterliste lesen, Bild holen, Fensterliste nochmals lesen.
2. Ist ein ausgenommenes Fenster im Vordergrund, wird der Bildschirm ganz ausgelassen.
3. Liegt eines im Hintergrund, wird sein sichtbarer Teil geschwärzt. Was ein sicher dichtes Fenster davor verdeckt, bleibt im Bild. Das geschieht im Arbeitsspeicher, vor Texterkennung und Video.
4. Hat sich zwischen den beiden Listen an geschützten Fenstern oder am vordersten Fenster etwas verändert, wird das Bild verworfen. Vor jedem Bild beobachtet Chronos die Fenster 400 ms lang alle 50 ms und nimmt nur auf, wenn sie so lange ruhig waren.
5. Im Zweifel nicht aufnehmen, zum Beispiel wenn sich ein Fenster keiner App zuordnen lässt.

Apps werden am Namen der Programmdatei erkannt, zum Beispiel `1Password.exe`. Er steht auch im Feld `app_bundle_id`.

Änderungen an diesen Regeln immer mit `windows/test-ausnahmen.ps1` prüfen: **Ein geschütztes Fenster darf nie im Bild landen.**

Windows fragt nicht nach einer Freigabe für die Bildschirmaufnahme. Chronos holt die Zustimmung darum selbst ein und zeigt die laufende Aufnahme an.

### Texterkennung

- Das Sprachpaket muss installiert sein [4]. Die Einrichtung prüft Deutsch und Englisch und sagt, was fehlt.
- Es gibt eine Höchstgrösse für Bilder. Grössere Bildschirme werden in überlappende Teile zerlegt.
- Windows liest anders falsch als Apple Vision. Neue Muster fürs Schwärzen darum mit beiden prüfen.

### Video

Beim Start schreibt und liest die Aufnahme ein kurzes Probevideo. Klappt das mit HEVC nicht, nimmt sie H.264 [5] und zeigt es unter Status an. Auf einzelnen Geräten ist HEVC vom Hersteller abgeschaltet.

`windows/hevc-pruefen.ps1` prüft das vorab ohne Video: eine Zeile JSON pro Gerät, Exitcode 0 = ja, 1 = nein, 2 = unklar.

### Übernommen vom Mac

- Datenbankschema samt Volltextsuche, Ordnerstruktur und Format der Text-Boxen
- Takt (2 s, im Akkubetrieb 4 s), Bildvergleich, spätestens alle 60 s ein Bild
- Texterkennung auf dem Originalbild, höchstens 3 Bilder im Arbeitsspeicher
- Full HD ohne Hochskalieren, Segmente von 5 Minuten, nach einem Absturz lesbar
- Pause, Sperre, Aufbewahrung und Speicherdeckel

Ablage: `%LOCALAPPDATA%\Chronos`. Den Schutz, den auf dem Mac FileVault gibt, übernimmt BitLocker.

## Woran wir den Erfolg messen

Richtwerte im Alltag, eigene Werte zeigt `ChronosAufnahme.exe messung`.

| Messgrösse | Ziel |
| --- | --- |
| CPU, Prozent eines Kerns | Median unter 10 |
| Arbeitsspeicher | unter 300 MB |
| Texterkennung pro Bild | unter 2 s |
| Rückstand der Texterkennung | nach 5 Minuten Ruhe abgebaut |
| Ausgenommene Fenster im Bild | **0 in 200 Wechseln**, auch beim schnellen Umschalten und Verschieben |
| Akku | kein spürbarer Unterschied |

## Verteilung

- **Signatur:** Das Setup hat keine Authenticode-Signatur. Smart App Control kann es blockieren, und SmartScreen warnt [6].
- **Update:** Die Dateien für Mac und Windows liegen am selben Release. Jede App sucht genau ihren Dateinamen mit Versionsnummer.

## Quellen

1. [IsBorderRequired](https://learn.microsoft.com/en-us/uwp/api/windows.graphics.capture.graphicscapturesession.isborderrequired)
2. [Desktop Duplication: AcquireNextFrame](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_2/nf-dxgi1_2-idxgioutputduplication-acquirenextframe)
3. [SetWindowDisplayAffinity](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwindowdisplayaffinity)
4. [OCR-Sprachen](https://learn.microsoft.com/en-us/uwp/api/windows.media.ocr.ocrengine.availablerecognizerlanguages?view=winrt-22621)
5. [H.264-Encoder](https://learn.microsoft.com/en-us/windows/win32/medfound/h-264-video-encoder)
6. [SmartScreen und Smart App Control](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation)
