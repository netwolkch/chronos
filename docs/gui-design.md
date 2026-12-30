# Chronos GUI (Phase 2): Design

Chronos bekommt in Phase 2 eine Bedienoberfläche, die in der **Menüleiste** lebt. Ein Klick auf das Symbol zeigt den Zustand der Aufnahme, Pause, „App ausschliessen“ sowie die Einträge Suche, Zeitleiste und Einstellungen. Suche und Zeitleiste sind zwei Ansichten **im selben Fenster** und haben je ein globales Tastenkürzel (⌃⌥⌘S, ⌃⌥⌘Z). Die **Aufnahme** bleibt ein eigener Prozess ohne Oberfläche. Das UI ist ein zweiter Prozess aus derselben `Chronos.app`, der `index.db` nur liest und über Dateien steuert. Beide starten über `SMAppService` bei der Anmeldung. Der Look ist natives macOS (SwiftUI, Liquid Glass) mit Beere als Akzentfarbe. Entstanden in einer Grill-Session am 21.12.2026, während die Testwoche von Phase 1 lief.

## Begriffe

- **Aufnahme**: Der Prozess ohne Oberfläche, der Screenshots macht, dedupliziert, HEVC schreibt und die OCR füttert. Heute `chronos aufnahme` als LaunchAgent `ch.netwolk.chronos`. *Nicht:* Recorder, Daemon.
- **UI**: Der zweite Prozess aus `Chronos.app` mit Menüleisten-Symbol, Fenster und Einstellungen. Liest nur.
- **Frame**: Ein gespeichertes Einzelbild eines Bildschirms mit Zeit, App, Fenstertitel, OCR-Text und Wort-Boxen. *Nicht:* Screenshot (für gespeicherte Bilder).
- **Zeitleiste**: Die Ansicht, in der man durch die Frames in der Zeit vor- und zurückspult. *Nicht:* Timeline, Scrubber.

## Warum

Phase 1 hat einen Kern und ein CLI, gesucht wird über den Flashback Companion (`fb suche`, `fb tag`). Es fehlen ein UI, die tägliche Retention und ein Login-Item (Stand Phase 1). Der Nutzer will, so wörtlich, dass das „GUI“ in der Menubar lebt und ein Klick darauf mehrere Optionen zeigt: „Suche, Zeitleiste, Settings, etc.“ Suche und Zeitleiste sollen sich auf ein Tastenkürzel legen lassen. Die Warnung nach einem macOS-Update (Freigabe weg) soll sichtbar werden, statt nur in `chronos status` zu stehen.

## Festgelegte Entscheide

### E1: Grundform: Menüleisten-Symbol plus Fenster per Tastenkürzel

**Entscheid:** Menüleisten-Symbol mit Status und Pause, dazu ein Fenster für Suche und Zeitleiste, das per Tastenkürzel oder Menü öffnet. Ein Dock-Symbol gibt es nur, solange das Fenster offen ist (Aktivierungs-Policy `.accessory`, beim Öffnen des Fensters `.regular`).

| Option | UX | Korrektheit | Risiko | Kosten |
| --- | --- | --- | --- | --- |
| **A: Menüleiste + Fenster per Kürzel** | **good** | **good** | **good** | **good** |
| B: Dock-App mit Hauptfenster | mixed | good | mixed | good |
| C: Nur Menüleiste, alles als Popover | poor | mixed | good | good |

A ist auf allen Achsen gleich gut oder besser. Verworfen: B, weil der Status nur bei offenem Fenster sichtbar ist und eine fehlende Warnung dann nicht auffällt. C, weil ein Popover zu eng ist für Vorschaubilder und eine Zeitleiste.

### E2: Zwei Prozesse im selben Bundle

**Entscheid:** Die Aufnahme bleibt ein eigener Prozess ohne Oberfläche (LaunchAgent). Das UI ist ein eigener Prozess aus derselben `Chronos.app` (gleiche Bundle-ID `ch.netwolk.chronos`, gleiche Signatur „Chronos Lokal“). Das UI öffnet `index.db` **nur lesend** (WAL erlaubt gleichzeitiges Lesen) und dekodiert Frames selbst aus den Videosegmenten. Gesteuert wird ausschliesslich über Dateien im Datenordner: `zustand.json` (lesen, alle ~10 s aktualisiert), `pause-bis` (schreiben), `einstellungen.json` (schreiben, die Aufnahme lädt neu, siehe Risiken) und eine Anforderungsdatei für „Aufräumen jetzt“. Kein XPC.

| Option | UX | Korrektheit | Risiko | Kosten |
| --- | --- | --- | --- | --- |
| **A: Zwei Prozesse, ein Bundle** | **good** | **good** | **good** | **good** |
| B: Ein Prozess (UI macht auch die Aufnahme) | good | mixed | poor | good |
| C: Zwei getrennte Apps mit eigener Bundle-ID | mixed | good | mixed | good |

Ein Absturz oder Speicherleck im UI (Vorschaubilder, Video-Dekodierung) darf die Aufnahme nicht mitreissen, und die Aufnahme bleibt schlank für die CPU- und RAM-Ziele (< 5 % CPU, < 500 MB). Schwächste Stelle: Zwei Startwege müssen zusammenpassen, damit nie zwei Aufnahmen gleichzeitig laufen. Die Aufnahme hält deshalb eine Sperrdatei (z. B. `flock` auf `aufnahme.lock`) und beendet sich, wenn sie diese nicht bekommt. Verworfen: B, weil ein Fehler im Fenster die Erinnerung unbemerkt stoppt. C, weil das zwei Einträge in den Systemeinstellungen und zwei Installationen bedeutet.

Folge: Die App braucht einen Startmodus. Vorschlag: `Chronos.app` ohne Argumente startet das UI, der LaunchAgent startet dieselbe ausführbare Datei mit `aufnahme`. Die Freigabe Bildschirmaufnahme braucht nur die Aufnahme. Das UI braucht keine, weil es nur gespeicherte Daten liest.

**Abweichung beim Bau (Dezember 2026):** Ein Bundle mit *einer* Bundle-ID geht nicht. Läuft die Aufnahme, scheitert `open Chronos.app` mit `_LSOpenURLsWithCompletionHandler() failed with error -600`: LaunchServices startet keinen zweiten Prozess mit derselben Bundle-ID. Umgesetzt ist deshalb eine Mischform aus A und C, weiterhin *eine* Installation:

```
Chronos.app                                   UI            ch.netwolk.chronos
  Contents/MacOS/Chronos
  Contents/Helpers/ChronosAufnahme.app        Aufnahme, CLI  ch.netwolk.chronos.aufnahme
    Contents/MacOS/chronos
  Contents/Library/LaunchAgents/ch.netwolk.chronos.aufnahme.plist   (BundleProgram → Helfer)
```

Folgen: Die Freigabe Bildschirmaufnahme gehört „Chronos Aufnahme“ und muss nach dem Umstieg von der Testwoche einmal neu erteilt werden. Der LaunchAgent heisst `ch.netwolk.chronos.aufnahme`. Die Sperrdatei `aufnahme.lock` (flock) verhindert zwei Aufnahmen; eine Aufnahme aus der Testwoche (ohne Sperre) wird an ihrer PID in `zustand.json` erkannt, und die neue wartet, bis sie endet.

### E3: Start bei Anmeldung über SMAppService

**Entscheid:** Beide Prozesse werden aus der App über `SMAppService` registriert. Der LaunchAgent der Aufnahme liegt im Bundle unter `Contents/Library/LaunchAgents/ch.netwolk.chronos.aufnahme.plist` (siehe Abweichung bei E2) und wird mit `SMAppService.agent(plistName:)` registriert. Das UI registriert sich selbst mit `SMAppService.mainApp` als Anmeldeobjekt. Beides ist sichtbar unter Systemeinstellungen › Allgemein › Anmeldeobjekte und schaltbar in Einstellungen › Allgemein. `scripts/agent.sh` bleibt nur für die Entwicklung.

| Option | UX | Korrektheit | Risiko | Kosten |
| --- | --- | --- | --- | --- |
| **A: Beides über SMAppService** | **good** | **good** | **mixed** | **good** |
| B: Aufnahme weiter über agent.sh, UI über SMAppService | mixed | mixed | good | good |
| C: Beide als LaunchAgents per Skript | poor | mixed | good | good |

Schwächste Achse ist das Risiko: Noch ungeprüft ist, ob `SMAppService` mit dem selbst signierten Zertifikat ohne Notarisierung auf diesem Mac sauber funktioniert. Klappt es nicht, fällt man auf B zurück, ohne dass sich am UI etwas ändert. Verworfen: B, weil es zwei Orte zum Ein- und Ausschalten gibt. C, weil der Nutzer dann Skripte statt einen Schalter bedient.

## Weitere Entscheide

- **Einstieg (Q3):** Suche und Zeitleiste sind gleichwertig: ein Fenster mit zwei Ansichten, oben umschaltbar (⌘1 Suche, ⌘2 Zeitleiste). Jedes der zwei Kürzel öffnet das Fenster direkt in seiner Ansicht. Ein Treffer in der Suche springt im selben Fenster an seine Stelle in der Zeitleiste.
- **Menüleisten-Menü (Q4):** Von oben nach unten: Statuszeile (nicht klickbar), z. B. „Aufnahme läuft · letzter Frame vor 3 s“, „Pausiert bis 14:30“ oder die Warnung (z. B. „Bildschirmaufnahme nicht freigegeben“ mit Knopf „Systemeinstellungen öffnen“ bzw. „Einrichtung öffnen“). Dann ein Pause-Untermenü mit 15 Min, 1 Stunde, bis morgen früh und Fortsetzen. Dann „‹App› ausschliessen“ für die vorderste App, schreibt die Bundle-ID in `excludedBundleIDs`. Dann Suche, Zeitleiste, Einstellungen, Beenden (beendet nur das UI, nicht die Aufnahme). Die Kurzwerte (Frames heute, Speicher belegt, OCR-Rückstand) stehen nicht im Menü, sondern in Einstellungen › Status.
- **Meldungen (Q5):** Das Symbol bleibt ruhig und wechselt nur bei Abweichungen: Pause ist durchgestrichen, eine Warnung zeigt ein Ausrufezeichen. Bei einer Warnung (`keineBerechtigung`, `keineFrames`, Aufnahme hängt, d. h. `zustand.json` älter als ~60 s, oder läuft gar nicht) kommt zusätzlich **eine** Mitteilung, einmal pro Vorfall und nicht wiederholt. Kein dauernder Aufnahme-Indikator.
- **Suche-Ansicht (Q7):** Zweispaltig. Links die Trefferliste: App-Symbol, Fenstertitel, Zeit („heute 14:32“), Textauszug mit hervorgehobenem Wort. Rechts eine grosse Vorschau des gewählten Frames, das Wort über `frame.boxes` markiert. Pfeiltasten wandern durch die Liste, Enter springt in die Zeitleiste. Die Nachbar-Frames werden vorab dekodiert, damit das Durchblättern flüssig bleibt.
- **Zeitleiste-Ansicht (Q8):** Der Frame füllt das Fenster. Unten eine Leiste über den Tag, eingefärbt nach App, Lücken für Pause und Sperre sichtbar. Zoom per Pinch oder Scroll von Tag bis Minute. Pfeiltasten springen zum vorherigen und nächsten Frame, oben wählt man den Tag, der Bildschirm (d1/d2 …) ist umschaltbar.
- **Look (Q9, Q18, überarbeitet am 22.12.2026):** Natives macOS mit SwiftUI: Systemschrift, SF Symbols, Systemfarben. Mindestversion ist macOS 26 wegen Liquid Glass (`glassEffect`). Keine Work Sans. Regeln:
  - Bedienelemente über dem Bild sind Glas (Titelleiste, Aktionsleiste, Zeitleiste). Hinter Trefferlisten und Fliesstext liegt ein deckender Hintergrund, damit der Text lesbar bleibt.
  - Hell und Dunkel folgen dem System. Eigene Farben stehen in `Farben` und haben je einen Wert pro Modus; Beere als Text (`beereText`) ist im Dunkelmodus heller als Beere als Fläche.
  - Beere heisst „hier bist du“: Abspielkopf, Treffer, Auswahl, wichtigster Knopf.
  - Suche: Filter als Chips, Treffer nach Tag gruppiert und mit Miniatur. Die Aktionsleiste erscheint, wenn die Maus über der Vorschau ist (mit VoiceOver immer).
  - Zeitleiste: Das Bild läuft unter der Leiste durch, die Leertaste blendet sie aus. Beim Darüberfahren erscheint eine kleine Vorschau.
  - Einstellungen mit Seitenleiste statt Tabs.
  - „Transparenz reduzieren“ und „Bewegung reduzieren“ werden beachtet.
- **Logo (22.12.2026):** „Zeitring“: der Tag als Ring aus Abschnitten wie in der Zeitleiste, der Abschnitt in Beere mit dem Punkt ist „jetzt“. App-Symbol auf Navy, in der Menüleiste als Vorlagenbild in drei Zuständen (Punkt, Pause-Balken, Ausrufezeichen). Gezeichnet in `Symbol.swift`. Verworfen: Zurückspulen (gefiel ebenfalls, in der Menüleiste aber schwächer), Bildstapel, Lupe mit Uhr.
- **Suchfilter (Q10):** Zeitraum als Knöpfe neben dem Suchfeld (Heute, Gestern, 7 Tage, 30 Tage, Alles, eigener Bereich), ein App-Filter (mehrere Apps wählbar, mit Symbol, sortiert nach Häufigkeit im Zeitraum) und Suchsyntax im Feld: „exakte Phrase“, Präfix `SRV-*`, `-wort` zum Ausschliessen, `app:teams`. Kein Bildschirm-Filter.
- **Frame-Aktionen (Q11):** Text direkt im Bild markieren und kopieren (über die OCR-Boxen), „Ganzen Text kopieren“, Bild kopieren und als PNG sichern. **Kein Löschen im UI** und **kein „Frag Chronos“** (KI-Abfragen bleiben bewusst im Terminal über `fb frage`). *Seit 22.12.2026 überholt: Die KI hat eine eigene Ansicht „Fragen“, siehe [ki-integration-design.md](ki-integration-design.md).*
- **Löschen von versehentlich Aufgenommenem (Q13):** Neuer CLI-Befehl in Phase 2: `chronos loeschen --von 14:00 --bis 14:20` bzw. `--letzte 15m`. Er löscht die Index-Zeilen (inkl. FTS) und die betroffenen Videosegmente **ganz**, statt Frames herauszuschneiden. Er kostet also bis zu 5 Minuten Nachbar-Aufnahme pro Segment und Bildschirm. Er sollte vor dem Löschen zeigen, welche Segmente betroffen sind (`--trocken` wie bei `aufraeumen`).
- **Einstellungen (Q12):** Bereiche Allgemein (Start bei Anmeldung, Tastenkürzel), Ausnahmen (App-Liste mit + / −, Titel-Muster für private Fenster), Speicher (Retention in Tagen und GB, belegter Platz, „Aufräumen jetzt“), Status (Kurzwerte, Berechtigung, Messwerte der letzten 7 Tage wie `chronos messung`) und **Erweitert** mit `changeThreshold`, `hevcQualitaet`, `zielBreite`, `intervallSekunden`, `ocrStufe`, `ocrWarteschlangeMax` und dem Hinweis „Neustart der Aufnahme nötig“ samt Knopf dafür.
- **Erster Start (Q14):** Ein kurzer Einrichtungs-Dialog mit einer Häkchen-Liste, die sich selbst prüft: FileVault (nur prüfen und warnen, `fdesetup status`), Bildschirmaufnahme (Knopf öffnet die Stelle in den Systemeinstellungen, das Häkchen erscheint, sobald `zustand.json` `berechtigungBildschirm: true` meldet), Start bei Anmeldung (SMAppService) und Mitteilungen. Erst danach startet die Aufnahme. Der Dialog lässt sich aus der Warnung im Menü wieder öffnen.
- **Retention (Q15):** Sie läuft in der Aufnahme, einmal pro Tag: beim ersten Frame nach 03:00 bzw. beim Start, falls der letzte Lauf länger als 24 h her ist, mit niedriger Priorität. Die Aufnahme bleibt der einzige Schreiber von `index.db`. „Aufräumen jetzt“ in den Einstellungen legt eine Anforderungsdatei an, die die Aufnahme abholt.
- **Tastenkürzel (Q16):** ⌃⌥⌘S öffnet die Suche, ⌃⌥⌘Z die Zeitleiste. Beide sind in Einstellungen › Allgemein änderbar. *Seit 22.12.2026 überholt: ⌃⌥⌘F öffnet die Suche, ⌃⌥⌘S „Fragen“ (Q15 in [ki-integration-design.md](ki-integration-design.md)).*
- **Fensterverhalten (Q17):** Ein normales Fenster auf dem Bildschirm mit der Maus, die Grösse wird pro Bildschirm gemerkt. Esc oder das Kürzel ein zweites Mal schliesst es. Den letzten Zustand (letzte Suche, Stelle in der Zeitleiste) merkt es sich rund 5 Minuten, danach öffnet es frisch (leeres Suchfeld bzw. Zeitleiste bei „jetzt“).

## Gesicherte Fakten (aus dem Code)

- `zustand.json` enthält `lage` (laeuft, pausiert, gesperrt, bildschirmschoner, keineBerechtigung, keineFrames, beendet), `meldung`, `berechtigungBildschirm`, `letzterScreenshot`, `letzterFrame`, `pauseBis`, `aufAkku`, `intervall`, `bildschirme`, `pid` und `aktualisiert`. Die Aufnahme schreibt die Datei atomar alle ~10 s (`Sources/ChronosKern/Messung/Zustand.swift`).
- `messung.jsonl` hat eine Zeile pro Minute mit CPU, RAM, Screenshots, gespeichert, Heartbeat, OCR-Werten und Rückstand. Das ist die Quelle für Einstellungen › Status.
- Die Pause läuft heute über die Datei `pause-bis` (`chronos pause`/`weiter`).
- `index.db` ist SQLite im WAL-Modus mit FTS5, Verknüpfung `frame_text.rowid = frame.id`, Wort-Boxen in `frame.boxes` (siehe `docs/boxes.md`).
- Die Videos liegen als 5-Minuten-Segmente pro Bildschirm in `video/JJJJ-MM-TT/HHMM-dN.mov`, HEVC, fragmentiert.
- Gebaut wird nur mit den Command Line Tools (Swift 6, kein Xcode). SwiftUI und `SMAppService` sind im SDK enthalten. Tests laufen mit Swift Testing.

## Risiken

- **SMAppService mit selbst signiertem Zertifikat** ist noch ungeprüft (E3). Zuerst einen kleinen Versuch machen. Ausweg: Die Aufnahme läuft weiter über `agent.sh`.
- **Doppelte Aufnahme** über zwei Startwege (E2). Gegenmittel ist die Sperrdatei `aufnahme.lock` in der Aufnahme (umgesetzt, getestet).
- **Getrennte Bundle-IDs** (Abweichung bei E2): die Freigabe muss beim Umstieg einmal neu erteilt werden; im Menü erscheint dann die Warnung samt Knopf.
- ~~**Ausnahmen werden erst nach einem Neustart wirksam.**~~ Gelöst: Die Aufnahme prüft alle ~10 s die Änderungszeit von `einstellungen.json` und lädt neu. Ausnahmen, Retention und Schwellen wirken sofort; Intervall, Videobreite und Qualität erst nach „Aufnahme neu starten“.
- **Suchsyntax:** Sonderzeichen (`C:\Windows`, Bindestriche in Hostnamen, Anführungszeichen) müssen sauber in FTS5-Ausdrücke übersetzt werden, sonst bricht die Abfrage oder findet nichts. Dafür braucht es eigene Tests mit den Begriffen aus der Testwoche.
- **Dekodierkosten:** Vorschau und Zeitleiste dekodieren Frames aus HEVC (einige zehn ms pro Frame). Ohne Vorabladen und Cache ruckelt das Durchblättern. Das UI muss unter dem RAM-Ziel bleiben, gilt aber getrennt von der Aufnahme.
- **Löschen per CLI** entfernt ganze Segmente und damit auch unbeteiligte Minuten (bis 5 Min pro Bildschirm).
- **Werte der Testwoche** (Intervall, Schwelle) können sich noch ändern. Das UI darf keine festen Annahmen über die Frame-Dichte treffen (Zeitleiste und Lücken immer aus den Daten).

## Zurückgestellt

Keine Frage wurde zurückgestellt. Bewusst nicht in Phase 2:

- **Löschen im UI** (pro Frame oder als Bereich): Wird wieder aktuell, wenn `chronos loeschen` im Alltag zu umständlich ist (dann Option „Letzte 15 Min / 1 Stunde löschen“ im Menü).
- **„Frag Chronos“ (KI) im UI:** Umgesetzt am 22.12.2026, siehe [ki-integration-design.md](ki-integration-design.md).
- **Bildschirm-Filter in der Suche.**
- **Browser-URL** (`frame.url`): bleibt leer, Phase 3 über eine enge Quelle (Browser-Erweiterung).

## Offene Punkte

- Farbpalette der Apps in der Zeitleiste: feste Farben pro häufiger App oder aus dem App-Symbol abgeleitet. Die Farben dürfen nicht mit dem Akzent Beere verwechselbar sein.
- Ob der Companion (`fb`) nach Phase 2 noch gebraucht wird oder nur noch für `fb frage` bleibt.
