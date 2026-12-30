# Konzept: Chronos für Windows

Stand: 24.12.2026. Die ganze App ist gebaut und hat die Tests auf einem echten Windows-Gerät bestanden (0.3.9). Getroffene Annahmen und die Testliste stehen in [windows-annahmen.md](windows-annahmen.md).

## Ziel

Chronos für Windows mit demselben Umfang wie auf dem Mac. **Entscheid 23.12.2026:** Es wird gleich die ganze App gebaut und danach getestet, kein separater Versuch ohne Oberfläche.

**Geräte:** Notebooks mit Intel oder AMD (x64), Windows 11. ARM vorerst nicht.

**Umfang der ersten Version:** Aufnahme, Ausnahmen, Texterkennung, Suche, Zeitleiste, Fragen (KI), Einstellungen, Einrichtung, Symbol im Infobereich, Deutsch und Englisch, Hell und Dunkel, Aufbewahrung. Update in der App erst, wenn Signatur und Verteilung geklärt sind.

## Empfehlung in Kürze

| Teil | Empfehlung | Grund |
| --- | --- | --- |
| Aufbau | Eigene Windows-App, gleiches Datenformat | Fast alles Schwierige hängt am Betriebssystem |
| Sprache | C# mit .NET 10, Oberfläche WPF (Entscheid 23.12.2026) | Windows-Funktionen und Oberfläche aus einer Hand, Support bis November 2028 |
| Bildschirm | Desktop Duplication | Kein gelber Rahmen, keine Paketidentität nötig |
| Texterkennung | Windows.Media.Ocr | Entscheid 23.12.2026: genügt, ist in Windows enthalten |
| Video | HEVC, sonst H.264 | HEVC spart Platz (Entscheid 23.12.2026), H.264 geht auf jedem Gerät |
| Index | SQLite mit demselben Schema | Suche, Zeitleiste und KI-Regeln bleiben gleich |

## Aufbau und Sprache

| Möglichkeit | Dafür | Dagegen |
| --- | --- | --- |
| **C# / .NET 10, eigene App (Empfehlung)** | Windows-Funktionen und Oberfläche aus einer Hand, viele Beispiele | Regeln wie das Schwärzen gibt es zweimal |
| Gemeinsamer Kern in Swift | Regeln nur einmal | Swift auf Windows ist wenig verbreitet, Zugriff auf Windows-Funktionen ist mühsam, SwiftUI gibt es dort nicht |
| Rust | Sparsam, keine Laufzeitumgebung nötig | Kein offiziell unterstützter Weg zu einer Windows-Oberfläche gefunden, siehe unten |
| Electron | Eine Oberfläche für beide | Hoher Speicherbedarf für ein Programm, das immer läuft |

**Rust im Detail:** Aufnahme, Video, Index und Schwärzen gehen in Rust gut, der Aufwand ist dort ähnlich. Der Unterschied liegt in der Oberfläche, und die ist auf dem Mac rund die Hälfte des Codes. Für WinUI fand sich keine offizielle Unterstützung für Rust, für WPF gibt es keine. Es bliebe eine Weboberfläche (Tauri): eine zusätzliche Sprache und eine eigene Brücke für Zeitleiste und Bilder. Rust wäre die bessere Wahl, wenn die Aufnahme in C# die Zielwerte für Last oder Speicher verfehlt. Die Aufnahme ist darum ein eigener Prozess, der sich einzeln ersetzen lässt.

**Damit die beiden Versionen nicht auseinanderlaufen**, teilen sie Testdaten statt Code: Beispiele für Schwärzen, Suchsyntax und Bildvergleich liegen als JSON in `gemeinsam/`, und beide Versionen müssen sie bestehen. Der Mac-Code gibt die Ergebnisse vor.

Der Code kommt ins selbe Repo, in den Ordner `windows/`.

## Technik im Einzelnen

### Bildschirm aufnehmen

Die Roadmap nannte bisher Windows.Graphics.Capture. Dort zeichnet Windows einen gelben Rahmen um das Aufgenommene. Ihn abzuschalten braucht laut Microsoft eine Freigabe des Benutzers und einen Eintrag im Paketmanifest, und fordert eine andere App den Rahmen an, bleibt er sichtbar [1]. **Desktop Duplication** kennt nach heutigem Wissen keinen Rahmen (prüfen).

Zu beachten:

- Bei gesperrtem Bildschirm, Benutzerkontensteuerung und Wechsel der Auflösung bricht der Zugriff ab und muss neu aufgebaut werden [2].
- Notebooks mit zwei Grafikkarten und Bildschirme mit unterschiedlicher Skalierung oder HDR separat prüfen.

### Ausnahmen

**Das ist der wichtigste Unterschied zum Mac.** macOS entfernt ausgenommene Fenster schon beim Screenshot. Windows kann das nicht für fremde Fenster: Nur ein Programm selbst darf seine Fenster ausblenden [3]. Chronos muss es also nachträglich tun:

1. Fensterliste lesen, Bild holen, Fensterliste nochmals lesen.
2. Ist ein ausgenommenes Fenster im Vordergrund, wird der Bildschirm ganz ausgelassen (wie auf dem Mac).
3. Liegt eines im Hintergrund, wird sein sichtbarer Teil geschwärzt. Was ein sicher dichtes Fenster davor verdeckt, bleibt im Bild. Das geschieht im Arbeitsspeicher, vor Texterkennung und Video.
4. Hat sich zwischen den beiden Listen an geschützten Fenstern oder am vordersten Fenster etwas verändert, wird das Bild verworfen. Vor jedem Bild beobachtet Chronos die Fenster 400 ms lang alle 50 ms und nimmt nur auf, wenn sie so lange ruhig waren. So sind Animationen vorbei.
5. Im Zweifel nicht aufnehmen, zum Beispiel wenn sich ein Fenster keiner App zuordnen lässt.

Apps werden am Namen der Programmdatei erkannt, zum Beispiel `1Password.exe`. Ob private Fenster von Edge, Chrome und Firefox auf Windows am Titel erkennbar sind, ist eine der ersten Prüfungen.

Windows fragt den Benutzer nicht nach einer Freigabe für die Bildschirmaufnahme. Die Zustimmung muss Chronos darum selbst einholen und die laufende Aufnahme deutlich anzeigen.

### Texterkennung

**Windows.Media.Ocr**, in Windows enthalten.

- Das Sprachpaket muss installiert sein [4]. Die Einrichtung prüft Deutsch und Englisch und sagt, was fehlt.
- Laut Microsoft brauchen Desktop-Apps dafür eine Paketidentität [5]. Ob es auch ohne geht, früh prüfen. Sonst hilft ein kleines signiertes Zusatzpaket [6].
- Es gibt eine Höchstgrösse für Bilder. Grössere Bildschirme werden in überlappende Teile zerlegt.
- Die Texterkennung liest anders falsch als Apple Vision. Das Schwärzen wird darum mit ihrem Text neu geprüft.

### Video

**HEVC wie auf dem Mac, mit H.264 als Ersatz.** Beim Start schreibt und liest die Aufnahme ein kurzes Probevideo. Klappt das mit HEVC nicht, nimmt sie H.264 und zeigt es unter Status an. Der H.264-Encoder gehört seit Windows 7 zu Windows, ein Hardware-Encoder wird benutzt, wenn einer da ist [7]. So läuft Chronos auch auf Geräten, auf denen HEVC abgeschaltet ist. Bekannt ist das von einigen Geräten von HP und Dell [8].

Übernommen wird: Full HD für jedes Format ohne Hochskalieren, Segmente von 5 Minuten, eine Datei, die nach einem Absturz lesbar bleibt.

**Vorab prüfen:** `windows/hevc-pruefen.ps1` läuft als SYSTEM über die Geräteverwaltung und meldet pro Notebook eine Zeile JSON (Exitcode 0 = ja, 1 = nein, 2 = unklar). Es prüft, ob ein HEVC-Encoder angemeldet ist und der Grafiktreiber HEVC lesen kann, schreibt aber kein Video. Einzelne Geräte von Hand: In Edge `edge://gpu` öffnen, Abschnitt „Video Acceleration Information“.

### Übernommen vom Mac

- Datenbankschema samt Volltextsuche, Ordnerstruktur und Format der Textboxen
- Takt (2 s, im Akkubetrieb 4 s), Bildvergleich, spätestens alle 60 s ein Bild
- Texterkennung auf dem Originalbild, höchstens 3 Bilder im Arbeitsspeicher
- Pause, Sperre, Aufbewahrung und Speicherdeckel

Im Feld `app_bundle_id` steht auf Windows der Name der Programmdatei.

Ablage: `%LOCALAPPDATA%\Chronos`. Den Schutz, den auf dem Mac FileVault gibt, übernimmt BitLocker. Ob es auf allen Geräten aktiv ist, muss die IT bestätigen.

## Ablauf

1. **Grundlage:** gemeinsame Testdaten als JSON (Schwärzen, Suche, Bildvergleich), Schema, Suche, KI-Regeln und Schwärzen in C#. Automatische Tests. **Gebaut.**
2. **Aufnahme:** Bildschirm, Ausnahmen, Texterkennung, Video, Index. Als eigener Prozess mit den Befehlen `aufnahme`, `status` und `messung`. **Gebaut.**
3. **Oberfläche:** Infobereich, Suche, Zeitleiste, Fragen, Einstellungen, Einrichtung. **Gebaut.**
4. **Test auf dem Gerät:** zuerst Ausnahmen, dann Last und Texterkennung, dann drei normale Arbeitstage.

**Bauen und testen ohne Gerät:** Auf diesem Mac lässt sich die App nicht starten. Tests, Selbsttest und Bilder der Oberfläche können auf einem Windows-Rechner von GitHub Actions laufen (`.github/workflows/windows.yml`, nur von Hand, noch nie gelaufen, verbraucht Minuten des GitHub-Kontos). Aufnahme, Last und mehrere Bildschirme zeigt erst ein echtes Gerät.

**Kommt das Gerät früher,** wird die Aufnahme sofort darauf ausprobiert, auch wenn die Oberfläche noch fehlt. Die Ausnahmen sind das grösste Risiko, und Fehler dort sind früh am billigsten.

## Woran wir den Erfolg messen

Die Zielwerte sind Vorschläge. Mac-Werte aus dem eigenen Messprotokoll (Median, aktive Minuten).

| Messgrösse | Mac heute | Ziel Windows |
| --- | --- | --- |
| Suche im Alltag | gut | drei Arbeitstage lang wird Gesuchtes gefunden |
| CPU, Prozent eines Kerns | 2.9 | Median unter 10 |
| Arbeitsspeicher | 80 MB | unter 300 MB |
| Texterkennung pro Bild | 0.6 s | unter 2 s |
| Rückstand der Texterkennung | keiner | nach 5 Minuten Ruhe abgebaut |
| Ausgenommene Fenster im Bild | – | **0 in 200 Wechseln**, auch beim schnellen Umschalten und Verschieben |
| Akku | nicht gemessen | kein spürbarer Unterschied, mit und ohne messen |

**Abbruch:** Taucht ein ausgenommenes Fenster auch nur einmal auf und lässt sich das nicht sicher beheben, geht es nicht weiter.

## Verteilung, nach dem Test

- **Signatur:** Smart App Control kann unsignierte Programme blockieren, und SmartScreen warnt bei neuen Programmen auch mit Zertifikat, bis genug Vertrauen aufgebaut ist [9]. Microsofts Signierdienst (Artifact Signing) steht Organisationen in der Schweiz offen [10].
- **Verteilung:** Bei zentral verwalteten Geräten am besten über die IT, dann entfällt der Weg über SmartScreen voraussichtlich (prüfen).
- **Update:** Eine Windows-Datei darf am selben Release liegen, wenn sie anders heisst. Die Mac-App sucht genau `Chronos-<Version>.zip`.

## Risiken

| Risiko | Umgang |
| --- | --- |
| Virenschutz stuft Chronos als Spionageprogramm ein | Mit der IT vorab klären, Ausnahme statt Umgehung |
| Ausgenommenes Fenster rutscht durch | Regeln oben, automatischer Test, Abbruchkriterium |
| Grundlegendes Problem zeigt sich erst, wenn alles gebaut ist | Aufnahme zuerst bauen und so früh wie möglich auf dem Gerät prüfen |
| Zwei Versionen laufen auseinander | Gemeinsame Testdaten |
| Aufnahmen enthalten Kunden- und Personendaten | Vor einer Verteilung an alle interne Regeln und Datenschutz klären |

## Quellen

Abgerufen am 23.12.2026.

1. [IsBorderRequired](https://learn.microsoft.com/en-us/uwp/api/windows.graphics.capture.graphicscapturesession.isborderrequired)
2. [Desktop Duplication: AcquireNextFrame](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_2/nf-dxgi1_2-idxgioutputduplication-acquirenextframe)
3. [SetWindowDisplayAffinity](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwindowdisplayaffinity)
4. [OCR-Sprachen](https://learn.microsoft.com/en-us/uwp/api/windows.media.ocr.ocrengine.availablerecognizerlanguages?view=winrt-22621)
5. [Windows.Media.Ocr](https://learn.microsoft.com/uwp/api/windows.media.ocr)
6. [Paketidentität für bestehende Apps](https://learn.microsoft.com/en-us/windows/apps/desktop/modernize/grant-identity-to-nonpackaged-apps)
7. [H.264-Encoder](https://learn.microsoft.com/en-us/windows/win32/medfound/h-264-video-encoder)
8. [HP und Dell](https://www.tomshardware.com/pc-components/gpus/dell-and-hp-disable-hardware-h-265-decoding-on-select-pcs-due-to-rising-royalty-costs-companies-could-save-big-on-hevc-royalties-but-at-the-expense-of-users), [Lenovo, unbestätigt](https://devinthreethousand.substack.com/p/hevc-hardware-support-being-removed)
9. [SmartScreen und Smart App Control](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation)
10. [Artifact Signing](https://learn.microsoft.com/azure/artifact-signing/quickstart)

Support von .NET 10: [Microsoft](https://dotnet.microsoft.com/en-us/platform/support/policy/dotnet-core).
