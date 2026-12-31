# Oberfläche auf dem Mac: Design

Entscheide zur Oberfläche und ihre Gründe, als Grundlage für Änderungen. Aufbau, Datenablage und Bauen stehen in [technik.md](technik.md), die Ansicht „KI fragen“ in [ki-integration-design.md](ki-integration-design.md). Die Nummern (Q3, E2 …) dienen als Verweis aus dem Code.

## Begriffe

- **Aufnahme**: Der Prozess ohne Oberfläche, der Screenshots macht, dedupliziert, HEVC schreibt und die OCR füttert. *Nicht:* Recorder, Daemon.
- **UI**: Der zweite Prozess aus `Chronos.app` mit Menüleisten-Symbol, Fenster und Einstellungen. Liest den Index nur.
- **Frame**: Ein gespeichertes Einzelbild eines Bildschirms mit Zeit, App, Fenstertitel, OCR-Text und Text-Boxen. *Nicht:* Screenshot (für gespeicherte Bilder).
- **Zeitleiste**: Die Ansicht, in der man durch die Frames in der Zeit vor- und zurückspult. *Nicht:* Timeline, Scrubber.

## Grundlegende Entscheide

### E1: Menüleisten-Symbol plus Fenster per Tastenkürzel

Das Symbol zeigt Status und Pause, ein Fenster enthält die Ansichten. Ein Dock-Symbol gibt es nur, solange das Fenster offen ist (Aktivierungs-Policy `.accessory`, mit Fenster `.regular`).

Verworfen:

- **Dock-App mit Hauptfenster:** Der Status ist nur bei offenem Fenster sichtbar, eine Warnung fällt sonst nicht auf.
- **Alles als Popover:** zu eng für Vorschaubilder und Zeitleiste.

### E2: Zwei Prozesse in einer Installation

```
Chronos.app                                   UI             ch.netwolk.chronos
  Contents/MacOS/Chronos
  Contents/Helpers/ChronosAufnahme.app        Aufnahme, CLI  ch.netwolk.chronos.aufnahme
    Contents/MacOS/chronos
  Contents/Library/LaunchAgents/ch.netwolk.chronos.aufnahme.plist   (BundleProgram → Helfer)
```

- **Grund:** Ein Absturz oder Speicherleck im UI darf die Aufnahme nicht mitreissen, und die Aufnahme bleibt schlank.
- **Zwei Bundle-IDs sind nötig:** LaunchServices startet keinen zweiten Prozess mit derselben ID (Fehler -600). Die Freigabe Bildschirmaufnahme gehört „Chronos Aufnahme“, das UI braucht keine.
- **Steuerung nur über Dateien im Datenordner**, kein XPC: `zustand.json` (lesen), `pause-bis`, `einstellungen.json` und Aufträge (schreiben). `index.db` öffnet das UI nur lesend.
- **Nie zwei Aufnahmen:** Die Aufnahme hält die Sperrdatei `aufnahme.lock` (flock).

### E3: Start bei der Anmeldung über SMAppService

Die App registriert beide Prozesse selbst: die Aufnahme als `SMAppService.agent`, das UI als `SMAppService.mainApp`. Beides ist in den Systemeinstellungen sichtbar und in Einstellungen › Allgemein schaltbar. Skripte dafür gibt es nur noch für die Entwicklung.

## Weitere Entscheide

- **Einstieg (Q3):** Suche und Zeitleiste sind gleichwertige Ansichten in einem Fenster (⌘1, ⌘2). Jedes Kürzel öffnet direkt seine Ansicht. Ein Treffer springt an seine Stelle in der Zeitleiste.
- **Suche und KI getrennt (Q19):** Suche und Zeitleiste stehen zusammen im Umschalter, „KI fragen“ abgesetzt daneben, mit Funkeln-Symbol und nur bei eingerichteter KI. So sieht man, was auf dem Gerät bleibt.
  - Der Umschalter steht in jeder Ansicht am selben Ort: auf dem Mac ganz links neben den Fensterknöpfen, auf Windows in einer eigenen Zeile. In der Mitte schöben ihn die Knöpfe der Zeitleiste weg, darum steht dort der Tag. Die linke Spalte von Suche und „KI fragen“ ist auf dem Mac mindestens so breit, dass die Knöpfe nicht über die Trennlinie ragen. `--vorschau <Ordner> --umschalter` misst beides nach.
  - Im leeren Zustand sagt je ein Satz den Unterschied: genaue Wörter auf dem Gerät, ganze Sätze über einen Dienst.
  - „KI dazu fragen“ bei „Keine Treffer“ übernimmt nur den Text. Gesendet wird nie von selbst.
  - Keine zweite Akzentfarbe: Beere heisst weiterhin nur „hier bist du“.
- **Menü (Q4):** Von oben nach unten: Statuszeile oder Warnung mit Knopf, Pause (15 Minuten, 1 Stunde, bis morgen früh, Fortsetzen), „‹App› ausschliessen“ für die vorderste App, „Letzte Aufnahmen löschen“, Ansichten, Einstellungen, Beenden. Beenden schliesst nur das UI, nicht die Aufnahme. Kennzahlen stehen in Einstellungen › Status.
- **Meldungen (Q5):** Das Symbol wechselt nur bei Abweichungen: durchgestrichen bei Pause, Ausrufezeichen bei einer Warnung. Pro Vorfall kommt genau eine Mitteilung.
- **Suche (Q7):** Links die Trefferliste mit Symbol, Titel, Zeit und Auszug, rechts die grosse Vorschau mit markiertem Wort (über `frame.boxes`). Pfeiltasten blättern, Enter springt in die Zeitleiste. Nachbar-Frames werden vorab dekodiert.
- **Zeitleiste (Q8):** Der Frame füllt das Fenster, unten liegt der Tag, eingefärbt nach App, mit App-Symbolen darunter. Lücken bleiben sichtbar. Zoom von Tag bis Minute, Pfeiltasten für den nächsten Frame, Bildschirm umschaltbar.
- **Lesezeichen (Q20):** Bändel auf der Zeitleiste mit freiwilliger Notiz (⌘D). Ein Lesezeichen hält keine Aufnahme fest, es verschwindet mit ihr, samt Notiz und Fenstertitel. Sonst überlebte Gelöschtes in der Notiz. Es liegt in `lesezeichen.json`, weil nur die Aufnahme in `index.db` schreibt.
- **Tagesübersicht (Q21):** Zeit pro App und Fenster, ohne KI, zum Kopieren und als CSV. Gezählt wird das vorderste Fenster des gewählten Bildschirms: Mehrere Bildschirme zusammen ergäben mehr Stunden, als der Tag hat. Nach einer Lücke zählt ein Bild nur 2 Sekunden.
- **Look (Q9, Q18):** Natives macOS mit SwiftUI, Systemschrift und SF Symbols. Mindestversion macOS 26 wegen Liquid Glass.
  - Bedienelemente über dem Bild sind Glas. Im Hauptfenster liegt hinter allem Milchglas, nur das aufgenommene Bild ist deckend: Der Schreibtisch schimmert durch, ein Schleier in der Fensterfarbe hält den Text lesbar. Die Tageszeile der Treffer hat denselben Grund, so verdeckt sie beim Scrollen die Treffer, ohne sich abzuheben. Verliert das Fenster den Fokus, wird das Milchglas wie überall in macOS ruhiger.
  - Hell und Dunkel folgen dem System. Eigene Farben stehen in `Farben`, je ein Wert pro Modus.
  - Beere heisst „hier bist du“: Abspielkopf, Treffer, Auswahl, wichtigster Knopf. App-Farben dürfen damit nicht verwechselbar sein.
  - Suche: Filter als Chips, Treffer nach Tag gruppiert und mit Miniatur. Die Aktionsleiste erscheint beim Darüberfahren, mit VoiceOver immer.
  - Zeitleiste: Das Bild läuft unter der Leiste durch, die Leertaste blendet sie aus.
  - Einstellungen mit Seitenleiste statt Tabs.
  - „Transparenz reduzieren“ und „Bewegung reduzieren“ werden beachtet.
- **Logo:** „Zeitring“: der Tag als Ring aus Abschnitten, der Abschnitt in Beere mit dem Punkt ist „jetzt“. In der Menüleiste ein Vorlagenbild in drei Zuständen. Gezeichnet in `Symbol.swift`.
- **Suchfilter (Q10):** Zeitraum, Apps (sortiert nach Häufigkeit) und Syntax im Feld: `"exakte Phrase"`, `präfix*`, `-wort`, `app:name`. Kein Bildschirm-Filter.
- **Frame-Aktionen (Q11):** Text im Bild markieren und kopieren, ganzen Text kopieren, Bild kopieren oder als PNG sichern.
- **Einstellungen (Q12):** Allgemein, Ausnahmen, KI, Speicher, Status und Erweitert.
- **Löschen (Q13):** Im Menü die letzten 15 Minuten oder die letzte Stunde, andere Zeiträume im Terminal mit `chronos loeschen`. Vor dem Löschen im Menü nennt eine Rückfrage den wirklichen Beginn, „Abbrechen“ ist vorgewählt. Beides entfernt die betroffenen Videosegmente ganz, statt Frames herauszuschneiden, und damit bis zu 5 Minuten Nachbar-Aufnahme pro Bildschirm. `--trocken` zeigt vorher, was betroffen ist.
- **Erster Start (Q14):** Eine Liste, die sich selbst prüft: FileVault, Bildschirmaufnahme, Start bei Anmeldung, Mitteilungen. Sie lässt sich aus der Warnung im Menü wieder öffnen.
- **Aufbewahrung (Q15):** Läuft einmal pro Tag in der Aufnahme, dem einzigen Schreiber von `index.db`. „Aufräumen jetzt“ legt nur einen Auftrag an.
- **Tastenkürzel (Q16):** ⌃⌥⌘F Suche, ⌃⌥⌘Z Zeitleiste, ⌃⌥⌘S KI fragen, alle änderbar.
- **Fensterverhalten (Q17):** Das Fenster erscheint auf dem Bildschirm mit der Maus und merkt sich die Grösse pro Bildschirm. Esc oder das Kürzel schliesst es. Nach rund 5 Minuten öffnet es frisch.

## Beim Weiterentwickeln beachten

- **Einstellungen neu laden:** Ausnahmen, Aufbewahrung und Schwellen wirken in der laufenden Aufnahme nach etwa 10 s. Intervall, Videobreite und Qualität brauchen „Aufnahme neu starten“.
- **Suchsyntax:** Sonderzeichen (`C:\Windows`, Bindestriche in Hostnamen, Anführungszeichen) müssen sauber in FTS5-Ausdrücke übersetzt werden. Neue Fälle immer mit Test.
- **Dekodieren kostet** einige zehn Millisekunden pro Frame. Ohne Vorabladen und Zwischenspeicher ruckelt das Blättern.
- **Keine Annahmen über die Dichte der Frames:** Zeitleiste und Lücken immer aus den Daten ableiten, das Intervall ist einstellbar.

## Bewusst nicht gebaut

- **Bildschirm-Filter in der Suche.**
