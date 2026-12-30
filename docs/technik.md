# Chronos: technische Dokumentation

Aufbau, Bauen, Signierung, Datenablage und Tests. Was Chronos ist und kann, steht im [README](../README.md).

Weitere Dokumente: [GUI-Design](gui-design.md) · [KI-Design](ki-integration-design.md) · [Windows: Aufbau](windows-konzept.md) · [Windows: Grenzen und Testliste](windows-annahmen.md) · [Format der Text-Boxen](boxes.md) · [Mögliche nächste Schritte](naechste-schritte.md)

## Überblick

Chronos macht alle 2 s einen Screenshot pro Bildschirm, speichert nur geänderte Frames als HEVC-Video, erkennt den Text lokal mit Apple Vision und legt alles in einem SQLite-Index (FTS5) ab. Gesucht wird im Chronos-Fenster oder über den Flashback Companion (`fb`).

Technische Namen: CLI `chronos`, Bundle-IDs `ch.netwolk.chronos` (UI) und `ch.netwolk.chronos.aufnahme` (Aufnahme), Datenordner `Chronos`.

## Kontext der Komponenten

Alles läuft im Benutzerkontext. Kein Teil braucht Admin-Rechte, sudo oder ein Root-Hilfsprogramm.

| Komponente | Läuft als | Zweck |
| --- | --- | --- |
| Chronos (UI) | `Chronos.app`, Anmeldeobjekt (SMAppService.mainApp) | Menüleiste, Suche, Zeitleiste, Fragen, Einstellungen. Liest `index.db` nur, braucht keine Freigabe. Einziger Teil mit Netzwerkcode (nur für die KI und Updates) |
| `chronos aufnahme` | LaunchAgent `ch.netwolk.chronos.aufnahme` (SMAppService.agent, Helfer `Contents/Helpers/ChronosAufnahme.app`) oder Vordergrund im Terminal | Screenshots, Dedupe, HEVC, Index, OCR, tägliche Retention, Aufträge |
| `chronos status` / `messung` | Terminal, liest nur | Zustand und Messwerte |
| `chronos pause` / `weiter` / `aufraeumen` / `loeschen` | Terminal | Pause, Retention, Zeitbereich löschen (über die laufende Aufnahme) |
| `scripts/zertifikat-erstellen.sh` | Terminal, einmalig | Lokales Signier-Zertifikat im Login-Schlüsselbund |
| `scripts/bauen.sh` | Terminal | App-Bundle bauen, signieren, nach `~/Applications` installieren |
| `scripts/agent.sh` | Terminal, steuert launchd in deiner Sitzung (`gui/<uid>`) | Veraltet, nur für die Entwicklung ohne App |
| `scripts/ocr-vergleich.zsh` | Terminal, liest nur | OCR-Vergleich mit Flashback |
| `Tests/Integration/companion.zsh` | Terminal, Temp-Ordner | Companion gegen eine Chronos-Datenbank |

## Selbst bauen

Voraussetzungen: macOS 26 oder neuer (entwickelt auf macOS 27), Apple Silicon und die Command Line Tools mit Swift 6 (`xcode-select --install`). Xcode ist nicht nötig. Der Companion braucht zusätzlich `sqlite3` und `jq`.

```bash
git clone https://github.com/netwolkch/chronos.git && cd chronos
scripts/zertifikat-erstellen.sh        # einmalig, fragt einmal nach dem Anmeldepasswort
scripts/bauen.sh --installieren        # → ~/Applications/Chronos.app, CLI ~/.local/bin/chronos
```

`--installieren` ersetzt eine vorhandene Installation, startet eine laufende Aufnahme neu und öffnet Chronos, beim ersten Mal mit der Einrichtung. Dort „Bei der Anmeldung starten“ einschalten und unter Bildschirm- & Systemaudioaufnahme **„Chronos Aufnahme“** freigeben, danach „Aufnahme neu starten“. Ein LaunchAgent aus `scripts/agent.sh` wird dabei entfernt, die Daten bleiben.

Ohne Installation ausprobieren: `scripts/bauen.sh` baut nach `build/Chronos.app`. Die Ansichten lassen sich mit Testdaten als Bilder rendern: `CHRONOS_DIR=$(mktemp -d) build/Chronos.app/Contents/MacOS/Chronos --vorschau /tmp/chronos-vorschau` (Hell und Dunkel, Deutsch und Englisch; mit `--nur hell` bzw. `--nur dunkel` nur die Hälfte). „Fragen“ läuft dabei gegen einen nachgestellten KI-Dienst, mit `CHRONOS_KI_TEST=http://127.0.0.1:PORT/v1` über HTTP gegen einen eigenen Testserver.

Die Bilder der Startseite zeigen erfundene Inhalte und entstehen mit:

```bash
TZ=Europe/Zurich CHRONOS_DIR=$(mktemp -d) build/Chronos.app/Contents/MacOS/Chronos --demo docs/bilder
```

**Sprache:** Das UI gibt es auf Deutsch und Englisch. Standard ist die Sprache von macOS (bei anderen Sprachen Englisch), wählbar in Einstellungen › Allgemein › Sprache. Die CLI, das Log und der Name „Chronos Aufnahme“ in den Systemeinstellungen bleiben deutsch. Neue UI-Texte im Code immer als Paar schreiben: `L("Suche", "Search")`.

## Release veröffentlichen

Nummer in `VERSION` ändern, committen und pushen. `scripts/release.sh` testet, baut und packt nach `build/release/`, ohne etwas zu veröffentlichen (Probelauf). `scripts/release.sh --veroeffentlichen` legt danach Tag und Release mit ZIP, Setup, Prüfsummen und der Signatur des Setups (`.sig`) an. Die Signatur braucht einmal pro Release-Mac `scripts/update-schluessel-erstellen.sh`: Der private Schlüssel liegt im Login-Schlüsselbund („Chronos Update-Signatur“), der öffentliche in `windows/Chronos.Kern/UpdateSchluessel.cs`. Geht der private Schlüssel verloren, muss jede Windows-Installation einmal von Hand aktualisiert werden. Das geht nur auf `main`, ohne offene Änderungen und mit einer neuen Nummer. Die App ist nicht notarisiert: Auf einem anderen Mac muss der erste Start in den Systemeinstellungen erlaubt werden, der Text des Releases erklärt es.

### Feste Links

Diese Links zeigen immer auf die neueste Version:

- Mac: `https://github.com/netwolkch/chronos/releases/latest/download/Chronos.zip`
- Windows: `https://github.com/netwolkch/chronos/releases/latest/download/Chronos-Setup.exe`

Die Prüfsumme liegt unter demselben Link mit `.sha256`. `scripts/release.sh` legt die Dateien bei jedem Release zusätzlich unter diesen Namen ab, GitHub leitet auf den Release mit der Marke „Latest“ weiter. Ohne Anmeldung gehen die Links nur, solange das Repo öffentlich ist.

## Update in der App

Einstellungen › Allgemein › Updates. „Jetzt suchen“ fragt den neuesten Release von `netwolkch/chronos` ab, installiert wird auf Klick. Die tägliche Suche ist ab Werk aus. Man schaltet sie dort oder in der Einrichtung ein, vorher geht keine Anfrage hinaus.

**Was GitHub sieht:** die IP-Adresse und den Namen „Chronos“, keine Anmeldung und nichts aus den Aufnahmen. Ohne Anmeldung erlaubt GitHub 60 Anfragen pro Stunde und Anschluss. Bis 0.3.11 brauchte es einen Token. Neuere Versionen löschen ihn beim ersten Start, die tägliche Suche bleibt dann eingeschaltet, ausser sie war abgeschaltet.

**Prüfung vor dem Ersetzen:** Zuerst die Einträge im ZIP (nur unter `Chronos.app/`, keine absoluten Pfade, kein `..`, keine Symlinks), erst dann entpackt `ditto`. Danach Prüfsumme von GitHub, dann die Signatur. Die neue App und die Aufnahme darin müssen die Signatur-Anforderung des installierten Chronos erfüllen (gleiche Bundle-ID, gleiches Zertifikat). Ein anderes Zertifikat verlangt darum einmal eine Installation von Hand. Ein ad hoc signierter Build kann sich nicht aktualisieren.

**Ersetzen:** Die Menüleiste beendet sich, ein Skript (`UpdateTausch.swift`) beendet die Aufnahme sauber, tauscht die App, meldet die Aufnahme neu an und öffnet Chronos. Scheitert das Tauschen, kommt die alte Version zurück. Protokoll: `~/Library/Logs/Chronos/update.log`.

**Passwortabfrage nach dem Update:** Ist ein KI-Schlüssel gespeichert („Chronos KI“), kann macOS nach einem Update einmal nach dem Passwort des Schlüsselbunds fragen (meist das Anmeldepasswort). Das ist normal: Beim selbst signierten Zertifikat merkt sich der Schlüsselbund neben der Signatur-Anforderung auch die Prüfsumme (cdhash) jeder erlaubten Version. Prüfen, dass die Anfrage von Chronos kommt, dann „Immer erlauben“. Vermeiden liesse sie sich voraussichtlich nur mit einem Apple-Entwicklerkonto.

**Absturzbericht beim Update:** Nach dem Tausch kann unter `~/Library/Logs/DiagnosticReports` ein Bericht zu `chronos` mit „Launch Constraint Violation“ liegen. macOS blockiert den ersten Start, solange noch die alte Version angemeldet ist. Das Skript meldet die Aufnahme danach neu an. Die Pause dauert rund 35 Sekunden.

## Terminal

`chronos hilfe` zeigt alle Befehle, `chronos status` den Zustand und `chronos konfiguration` die Einstellungen.

**Versehentlich Aufgenommenes löschen** (nur im Terminal, bewusst nicht im UI):

```bash
chronos loeschen --letzte 15m --trocken
```

Weitere Formen: `--von 14:00 --bis 14:20`, `--tag 21.12.2026` (ganzer Tag). Gelöscht werden ganze 5-Minuten-Segmente, also bis zu 5 Minuten Nachbar-Aufnahme pro Bildschirm. Läuft die Aufnahme, erledigt sie den Auftrag selbst (sie ist der einzige Schreiber von `index.db`).

Der Befehl `chronos` ist nach `scripts/bauen.sh --installieren` da. Wer das Release als ZIP installiert hat, legt ihn so an (danach neues Terminal; `~/.local/bin` muss im `PATH` sein):

```bash
mkdir -p ~/.local/bin && ln -sf /Applications/Chronos.app/Contents/Helpers/ChronosAufnahme.app/Contents/MacOS/chronos ~/.local/bin/chronos
```

Für einen kurzen Test geht auch `chronos aufnahme` im Terminal (Ctrl-C beendet sauber). Die Freigabe gehört dann aber dem Terminal (siehe nächster Abschnitt).

## Berechtigung und Signierung

Chronos braucht **eine** Freigabe: Systemeinstellungen › Datenschutz & Sicherheit › **Bildschirm- & Systemaudioaufnahme**. Damit macht es die Screenshots und liest die Fenstertitel. Ohne sie gibt es keine Aufnahme, und `status` zeigt `keineBerechtigung`.

**Bewusst keine Bedienungshilfen:** Unter macOS 27.3 heisst diese Freigabe „Umgehen von Schutzfunktionen für System und Apps“ und erlaubt die volle Steuerung des Macs. Das ist für Chronos zu weitgehend. App und Fenster kommen aus der Fensterliste. Was dadurch fehlt: die Browser-URL als eigenes Feld (`frame.url` bleibt leer). Die Adresszeile ist im Bild und über die OCR trotzdem durchsuchbar. Hast du Chronos früher dort eingetragen, nimm es mit „−“ wieder heraus.

**Wem die Freigabe gehört:** macOS ordnet sie dem *verantwortlichen Prozess* zu. Im Terminal ist das das Terminal (bzw. iTerm). Über den LaunchAgent ist es ab Phase 2 der Helfer „Chronos Aufnahme“ (`ch.netwolk.chronos.aufnahme`), in der Testwoche war es `Chronos.app`. UI und Aufnahme haben getrennte Bundle-IDs, weil LaunchServices keinen zweiten Prozess mit derselben ID startet (Fehler -600).

**Warum ein eigenes Zertifikat:** macOS bindet die Freigabe an die Signatur-Anforderung (Designated Requirement). Bei einer Ad-hoc-Signatur ist das der Hash der Datei, der sich bei jedem Build ändert, und macOS fragt dann jedes Mal neu. `scripts/zertifikat-erstellen.sh` legt ein selbst signiertes Zertifikat „Chronos Lokal“ im Login-Schlüsselbund an, das 10 Jahre gilt. Die Anforderung lautet dann `identifier "ch.netwolk.chronos.aufnahme" and certificate root = H"…"` und bleibt über alle Builds gleich. Dafür braucht es weder ein Apple-Konto noch Xcode noch Admin-Rechte. Das Zertifikat gilt nur auf diesem Mac.

Alternativen, falls es später nötig wird: Apple Development (persönliches Team in Xcode, läuft jährlich ab) oder Developer ID mit Notarisierung, wenn die App auf weitere Macs soll.

**Nach einem macOS-Update** fragt macOS die Bildschirmaufnahme manchmal neu ab. Die Aufnahme meldet dann `keineBerechtigung` bzw. nach 5 Fehlschlägen `keineFrames`, im Log und in `chronos status` (Zeile `⚠︎ WARNUNG`). Die Menüleiste zeigt dann ein Ausrufezeichen und meldet es einmal als Mitteilung.

## Aufnahme: wie es funktioniert

1. **Takt:** Alle 2 s (im Akkubetrieb 4 s) holt `SCScreenshotManager` pro Bildschirm ein Einzelbild in voller Auflösung. Es läuft kein dauerhafter `SCStream`, deshalb erscheint kein dauerhaftes Aufnahme-Symbol in der Menüleiste.
2. **Ausnahmen:** Fenster ausgeschlossener Apps (1Password, Schlüsselbund, Passwörter, Systemeinstellungen, Chronos, Flashback) und Fenster mit „Private Browsing“, „Incognito“, „InPrivate“ oder „Private Window“ im Titel werden schon beim Screenshot aus dem Bild entfernt. Ist eine solche App im Vordergrund, wird der Bildschirm in diesem Takt ganz ausgelassen.
3. **Dedupe:** 1024-Bit-dHash (33×32 Graustufen). Gespeichert wird bei einer Abweichung ab `changeThreshold` (0.012 = 1,2 % der Bits) zum zuletzt *gespeicherten* Frame, bei einem Wechsel von App oder Fenster sowie spätestens alle 60 s (Heartbeat).
4. **Kontext:** App, Bundle-ID und Titel des obersten Fensters auf jedem Bildschirm, in jedem Takt neu aus der Fensterliste. Nicht aus `NSWorkspace`: Dessen Wert blieb im Aufnahme-Prozess hängen. Keine URL (siehe oben).
5. **Video:** HEVC über AVAssetWriter (Hardware-Encoder), verkleinert auf Full HD (kurze Seite 1080 px, Seitenverhältnis bleibt, z. B. 5120 × 1440 auf 3840 × 1080), Qualität 0.6. Segmente sind 5 Minuten lang und auf die Uhrzeit ausgerichtet: `video/2026-12-20/1110-d1.mov`. Die MOV-Datei ist fragmentiert: Nach einem Absturz bleibt sie bis auf die letzten ~10 s lesbar.
6. **OCR:** Apple Vision (`accurate`, Deutsch und Englisch) auf dem **Original-Frame vor dem Encoding**, in einer Warteschlange mit QoS `utility`. Im RAM warten höchstens 3 Frames. Ist die Schlange voll, wird der Frame später aus dem Video nachgeholt.
7. **Text-Dedupe:** Gleicher Text (`text_hash`) und gleicher Fenstertitel wie beim Vorgänger auf demselben Bildschirm ergeben keine neue FTS-Zeile.
8. **Pause und Sperre:** Pausiert (`chronos pause 15`), gesperrter Bildschirm, Bildschirmschoner oder schlafender Bildschirm heisst: keine Screenshots.

Alle Werte stehen in `einstellungen.json` (wird beim ersten Start angelegt). `chronos konfiguration` zeigt sie an.

## Datenablage

```
~/Library/Application Support/Chronos/      (Rechte 700)
├── index.db (+ -wal, -shm)     SQLite, WAL, auto_vacuum INCREMENTAL
├── video/2026-12-20/1110-d1.mov
├── einstellungen.json
├── ki.json                     Einstellungen der KI, ohne API-Schlüssel (nur UI)
├── zustand.json                 aktueller Zustand der Aufnahme (für status)
├── messung.jsonl                eine Zeile pro Minute (für messung)
└── pause-bis
~/Library/Logs/Chronos/aufnahme.log         Ausgabe des LaunchAgents
```

Das Schema ist verbindlich und mit Flashback kompatibel, ergänzt um `frame.url` (zurzeit leer, reserviert für eine spätere URL-Quelle mit enger Berechtigung). Die Verknüpfung lautet `frame_text.rowid = frame.id`. Das Format von `frame.boxes` steht in [boxes.md](boxes.md).

Log live ansehen:

```bash
log stream --predicate 'subsystem == "ch.netwolk.chronos"' --level info
```

## KI (Fragen)

Entscheide und Begründungen: [ki-integration-design.md](ki-integration-design.md). Code: `Sources/ChronosKern/KI/` (Logik, testbar) sowie `KIModell`, `FragenModell`, `FragenAnsicht` und `KIEinstellungen` in `Sources/ChronosApp/`. Die Aufnahme kennt die KI nicht.

**Ablauf:** Die KI bekommt die Frage und drei lokale, nur lesende Werkzeuge: `suchen` (ODER-Suche nach Relevanz), `tagesuebersicht` und `text_lesen`. Chronos führt die Aufrufe auf dem Mac aus und schickt die Textauszüge zurück, höchstens 12 Aufrufe und 80'000 Zeichen pro Frage. Verweise in der Antwort gelten nur für Frames, die in diesem Gespräch gefunden wurden.

**Wo der Schutz sitzt:**

| Schutz | Datei |
| --- | --- |
| Keine Verbindung ohne Schalter und ohne bestätigte Adresse, geprüft vor jeder Anfrage | `KIGespraech.swift` (`KITuer`) |
| Zeitraum, „Nicht für KI“ und die Ausnahmen der Aufnahme, auch für ältere Frames | `KIWerkzeuge.swift` |
| Schwärzen von IBAN, Karten- und AHV-Nummern, API- und Wiederherstellungsschlüsseln, Passwörtern und Einmalcodes, am ganzen Text vor dem Kürzen. Geprüfte Schreibweisen: `gemeinsam/schwaerzen.json` | `Schwaerzer.swift` |
| Nur https (http nur für localhost), keine Umleitungen, keine Cookies, kein Zwischenspeicher | `KIKonfiguration.swift`, `KIDienst.swift` |
| API-Schlüssel im Schlüsselbund, ein Eintrag pro Server | `Schluesselbund.swift` |

**Grenze von „Nicht für KI“:** Zu jedem Frame ist nur das vorderste Fenster bekannt, der Text stammt aber vom ganzen Bildschirm. Ist eine gesperrte App neben einem anderen Fenster sichtbar, kann ihr Text mit hinausgehen. Für wirklich Vertrauliches sind die Ausnahmen da: Dort wird gar nicht erst aufgenommen.

**Schnittstellen:** OpenAI-kompatibel (`chat/completions`) und Anthropic (`messages`), beide mit Streaming und Werkzeugaufrufen. Chronos hängt die Pfade selbst an. Modelle ohne Werkzeugaufrufe funktionieren nicht. Lehnt ein Modell Werkzeuge wegen `reasoning_effort` ab (neuere OpenAI-Modelle), wiederholt Chronos die Anfrage einmal mit `none` und merkt sich das bis zum Beenden.

## Suche über den Companion

In `~/.config/fb/config`:

```zsh
FB_QUELLE=recall-lite
```

Der Companion sucht die Chronos-Daten standardmässig unter `~/Library/Application Support/Chronos` (ab Companion-Commit `b345644`). Ein anderer Ordner geht mit `FB_RECALL_DIR`. Danach funktionieren `fb suche …`, `fb tag …` und `fb frage …`. Der Adapter heisst im Companion weiter `recall-lite`.

## Datenschutz

- Alles bleibt lokal, solange die KI aus ist (Standard). Eingeschaltet gehen bei jeder Frage Textauszüge an den eingetragenen Dienst, nie Bilder, siehe [KI (Fragen)](#ki-fragen). Unabhängig davon schickt `fb frage` im Companion einen Textauszug an Langdock.
- Screenshots und OCR-Text liegen **im Klartext** auf der Platte. Deshalb FileVault einschalten (Pflicht). Wer sie lesen kann: dein Benutzer und Prozesse mit Festplattenvollzugriff.
- Ausgeschlossene Apps und private Fenster landen nie im Bild. Banking-Apps oder weitere Apps über `excludedBundleIDs` ergänzen (Bundle-ID ermitteln mit `osascript -e 'id of app "Name"'`).
- Retention: Standard 365 Tage und ein Deckel von 180 GB. Die Aufnahme räumt einmal pro Tag selbst auf (erster Takt nach 03:00, oder beim Start, wenn der letzte Lauf über 24 h her ist). Von Hand: `chronos aufraeumen [--trocken]` oder Einstellungen › Speicher › „Aufräumen jetzt“.
- Bewusst keine eigene Verschlüsselung von Index und Videos (Entscheid 23.12.2026): FileVault reicht.
- Signiert mit Hardened Runtime: Andere Programme können keinen eigenen Code in Chronos laden und so die Freigabe Bildschirmaufnahme oder die Schlüssel im Schlüsselbund mitbenutzen.

## Tests

```bash
swift test                                              # Unit-Tests (Swift Testing)
~/.dotnet/dotnet run --project windows/Chronos.Kern.Tests   # C#-Kern für Windows, läuft auch auf dem Mac
Tests/Integration/companion.zsh ~/…/flashback-companion # fb tag / fb suche gegen eine Chronos-DB
```

Beispiele in `gemeinsam/*.json` prüfen den Mac-Code und den C#-Kern für Windows zugleich. Nach einer gewollten Änderung am Mac-Code die Ergebnisse mit `CHRONOS_GEMEINSAM_SCHREIBEN=1 swift test --filter Gemeinsam` neu schreiben, den Unterschied in Git ansehen und `windows/` nachziehen.

Die Unit-Tests decken ab: dHash und Änderungsentscheid, Segmentierung (Blöcke, Mitternacht, Auflösungswechsel, Pfade), den HEVC-Schreiber (Codec, Grösse, Frame per `pts` lesbar), das Schema (Spalten, Indizes, WAL, auto_vacuum, FTS-Verknüpfung, CASCADE), die Retention (Alter, Deckel, heute bleibt, FTS wird mitgelöscht), die Konfiguration und die OCR (Text und Box-Format). Seit Phase 2 zudem: Suchsyntax und FTS-Ausdrücke (Sonderzeichen, Phrasen, Ausschluss, `app:`), der lesende Zugriff für das UI (Treffer, Gruppen, Apps, Bildschirme, Zeitleiste), Löschen nach Zeitbereich, Zeitangaben der CLI, der Retention-Plan, das Lagebild für Menü und Mitteilungen sowie Sperrdatei und Aufträge. Für die KI: Adressen, Schwärzen, Sperren und Zeitraum in den Werkzeugen, Obergrenze, Abbruch, beide Schnittstellen gegen einen nachgestellten Server und keine Umleitungen. Der Schlüsselbund wird nur auf Verlangen geprüft: `CHRONOS_SCHLUESSELBUND_TEST=1 swift test`.

XCTest läuft mit den reinen Command Line Tools nicht, deshalb Swift Testing.

## Messwerte

Auf einem Mac im Alltag gemessen, Median der aktiven Minuten. Eigene Werte zeigt `chronos messung --tage 7`.

| Messgrösse | Ziel | Gemessen |
| --- | --- | --- |
| CPU (% eines Kerns) | < 5 % | 2.9 % |
| RAM | < 500 MB | 80 MB |
| Texterkennung pro Bild | – | 0.6 s |
| Video pro Frame | 10–25 KB | offen |
| Speicher pro Monat | ≤ 15 GB | offen |

Passt ein Wert nicht, hilft Einstellungen › Erweitert (oder `einstellungen.json`):

| Problem | Einstellung |
| --- | --- |
| Text zu spät oder gar nicht gefunden | `changeThreshold` senken (0.006) |
| Zu viel Speicher | `hevcQualitaet` 0.5, `changeThreshold` erhöhen |
| Kleiner Text im Bild unleserlich | `hevcQualitaet` 0.7, `zielBreite` 2560 |
| Rückstand der Texterkennung wächst | `ocrWarteschlangeMax` 5, oder `ocrStufe` „schnell“ (ungenauer) |
| CPU zu hoch | `intervallSekunden` 3 |

## Windows

Eigene App in C# mit .NET 10 und WPF, Ordner `windows/`. Aufbau und Entscheide: [windows-konzept.md](windows-konzept.md).

| Projekt | Inhalt |
| --- | --- |
| `Chronos.Kern` | Regeln, Datenbank, Ablauf der Aufnahme, KI. Ohne Windows, darum auf dem Mac prüfbar |
| `Chronos.Windows` | Fensterliste, Bildaufnahme, Texterkennung, Video, Schlüsselspeicher |
| `Chronos.Aufnahme` | `ChronosAufnahme.exe`: Aufnahme und Befehle fürs Terminal |
| `Chronos.App` | `Chronos.exe`: Oberfläche |
| `Chronos.Kern.Tests` | Tests als normales Programm |

Das Datenbankschema liegt in `gemeinsam/schema.sql`. Der Mac hat es im Code, ein Test vergleicht beide.

**Feste Versionen:** `packages.lock.json` hält alle NuGet-Pakete samt Prüfsumme fest, GitHub Actions baut nur damit. Nach einer Änderung an den Paketen `dotnet restore` ausführen und die Dateien mit committen. Inno Setup lädt der Workflow in einer festen Version mit Prüfsumme. Neue Versionen von Paketen und Actions schlägt Dependabot als Pull Request vor.

Setup auf GitHub Actions bauen und testen, es landet in `build/Chronos-Setup-<Version>.exe`. Gebaut wird `main` auf GitHub, also vorher pushen:

```bash
scripts/windows-bauen.sh
```

### Installieren und aktualisieren

Ein Setup für beide Fälle, unbeaufsichtigt mit `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART`:

| | Ganzes Gerät | Eine Person |
| --- | --- | --- |
| Schalter | `/ALLUSERS`, als SYSTEM oder Administrator | `/CURRENTUSER`, ohne Administratorrechte |
| Ort | `C:\Program Files\Chronos` | `%LOCALAPPDATA%\Programs\Chronos` |
| Start | bei jeder angemeldeten Person, sofort und bei der Anmeldung | bei dieser Person |
| Aktualisieren | neues Setup verteilen, die App meldet neue Versionen nur | Einstellungen › Allgemein › Updates |
| Entfernen | `"C:\Program Files\Chronos\unins000.exe" /VERYSILENT` | Windows-Einstellungen › Apps |

- Vor dem Austausch beendet das Setup Chronos in allen Sitzungen sauber und startet es danach mit den Rechten der jeweiligen Person.
- Die Installation für das ganze Gerät hat Vorrang vor der einer Person.
- Für Install-Skripte gibt es einen [festen Link](#feste-links) zum neuesten Setup.
- Exitcode 0 heisst ok. `/LOG="Datei"` schreibt ein Protokoll, mit `/STARTEN=0` startet Chronos danach nicht.
- Für das Update in der App müssen `Chronos-Setup-<Version>.exe` und `Chronos-Setup-<Version>.exe.sig` am neuesten Release auf GitHub hängen. Geprüft werden die Prüfsumme von GitHub und die eigene Signatur (ECDSA P-256 über Version und Prüfsumme, öffentlicher Schlüssel in `UpdateSchluessel.cs`). Fehlt die Signatur oder passt sie nicht, installiert die App nichts. Schreibrechte am Repo reichen damit nicht, um ein fremdes Setup zu verteilen.

Bilder aller Ansichten mit Demodaten, nur auf Windows: `Chronos.exe --vorschau ORDNER`.
