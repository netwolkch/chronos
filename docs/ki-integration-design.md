# KI-Integration im GUI: Design

Chronos bekommt eine dritte Ansicht **«Fragen»**, in der man in ganzen Sätzen Fragen zu den eigenen Aufnahmen stellt: «Wo habe ich den Preis für X gesehen?» oder «Was habe ich gestern Nachmittag gemacht?». Die KI sucht dafür selbst über lokale, nur lesende Werkzeuge und bekommt **nur Textauszüge, nie Bilder**. Der KI-Dienst ist frei wählbar, mit den Schnittstellen Anthropic und OpenAI-kompatibel und Vorlagen unter anderem für Langdock. Die Funktion ist standardmässig aus, und solange sie aus ist, baut Chronos keine Netzwerkverbindung auf. Entstanden in einer Grill-Session am 22.12.2026. Umgesetzt am selben Tag, Abweichungen und Ergänzungen stehen unter [Umsetzung](#umsetzung).

## Begriffe

- **Frame**: Ein gespeichertes Einzelbild eines Bildschirms mit Zeit, App, Fenstertitel und OCR-Text. *Nicht:* Screenshot.
- **KI-Dienst**: Die eingestellte Gegenstelle: Adresse, Schnittstelle (Anthropic oder OpenAI-kompatibel), Modell und API-Schlüssel. *Nicht:* Backend, Bot.
- **Textauszug**: Der OCR-Text ausgewählter Frames samt Zeit, App und Fenstertitel, der an den KI-Dienst geht. *Nicht:* Kontext.
- **Werkzeug**: Eine lokale, nur lesende Funktion von Chronos, die die KI aufrufen darf, z. B. Suche, Tagesübersicht oder Text eines Frames. *Nicht:* Plugin, Funktion.
- **Gespräch**: Eine Frage mit ihren Nachfragen und Antworten. «Neue Frage» (⌘N) beginnt ein neues. *Nicht:* Chat, Session.
- **Vorlage**: Voreinstellung, die Schnittstelle und Adresse eines KI-Dienstes ausfüllt. *Nicht:* Profil.
- **Nicht für KI**: Liste von Apps und Titel-Mustern, deren Frames zwar aufgenommen und lokal durchsuchbar sind, aber nie an den KI-Dienst gehen. *Nicht:* Ausnahmen (das sind Apps, die gar nicht aufgenommen werden).
- **Schwärzen**: Automatisches Ersetzen von IBAN, Kartennummern und API-Schlüsseln im Textauszug vor dem Senden. Eine Hilfe, keine Garantie. *Nicht:* Anonymisieren.

## Warum

Die Idee aus [naechste-schritte.md](naechste-schritte.md): Fragen zu den eigenen Aufnahmen direkt in Chronos stellen, mit möglichst frei wählbarer API-Adresse und zwei Arten von Schnittstellen, Anthropic und OpenAI-kompatibel, damit es auch mit Langdock geht.

Heute geht das nur im Terminal über `fb frage` im Companion. Die Suche im GUI ist eine reine Wortsuche, bei der alle Wörter vorkommen müssen. Eine ganze Frage findet damit meist nichts. In Phase 2 blieb «Frag Chronos» bewusst weg, bis es «eine lokale oder klar abgegrenzte KI-Quelle» gibt ([gui-design.md](gui-design.md)). Dieses Dokument legt die Abgrenzung fest.

## Festgelegte Entscheide

### E1: Nur Textauszüge gehen hinaus, nie Bilder (Q2)

**Entscheid:** An den KI-Dienst gehen nur Textauszüge und die Fragen selbst. Bilder verlassen den Mac nicht.

| Option | UX | Korrektheit | Risiko | Kosten |
| --- | --- | --- | --- | --- |
| **A: Nur Textauszüge, nie Bilder** | **mixed** | **good** | **good** | **good** |
| B: Text, einzelne Bilder nur auf ausdrücklichen Klick | good | good | mixed | mixed |
| C: Text und Bilder der besten Treffer automatisch | good | mixed | poor | poor |

Der OCR-Text trägt für beide Fragearten fast alles Nötige, und die Zusage ist einfach zu erklären. Schwächste Achse ist die Bedienung: Diagramme, Fotos und Layout kann die KI nicht deuten. Verworfen für die erste Version: B, weil auf einem Bild alles drauf ist, auch die Mail am Rand, und man das beim Klicken leicht übersieht. C, weil Bilder ohne Zutun hinausgingen und jede Frage teurer würde. Beides bleibt als Ausbau möglich, siehe [Zurückgestellt](#zurückgestellt).

### E2: Die KI sucht selbst über lokale Werkzeuge (Q4)

**Entscheid:** Die KI ruft lokale Werkzeuge auf (Suche, Tagesübersicht, Text eines Frames), wenn nötig mehrmals, mit fester Obergrenze (Q10). Gesucht wird immer auf dem Mac.

| Option | UX | Korrektheit | Risiko | Kosten |
| --- | --- | --- | --- | --- |
| **A: KI sucht selbst, mehrmals, mit Obergrenze** | **good** | **good** | **mixed** | **mixed** |
| B: Zwei feste Schritte (Suchbegriffe, dann Antwort) | mixed | mixed | good | good |
| C: Treffer von Hand wählen, KI beantwortet nur dazu | poor | mixed | good | good |

OCR-Text ist unsauber, und der erste Suchbegriff trifft oft daneben. Mit A kann die KI nachfassen, und derselbe Weg deckt Wiederfinden und Zusammenfassen ab. Schwächste Achsen sind Risiko und Kosten: Vorher ist nicht genau bekannt, welche Textauszüge hinausgehen, und jede Runde kostet Zeit und Tokens. Verworfen: B, weil ein Fehlgriff beim Suchbegriff die ganze Antwort verdirbt. C, weil man das Gesuchte dann schon fast gefunden haben muss. Folge: Modelle ohne Werkzeugaufrufe, vor allem kleine lokale, funktionieren nicht.

### E3: Automatisch senden, aber vollständig einsehbar (Q7)

**Entscheid:** Textauszüge gehen ohne Rückfrage hinaus. Unter jeder Antwort steht aufklappbar der **genaue** gesendete Text, nach dem Schwärzen.

| Option | UX | Korrektheit | Risiko | Kosten |
| --- | --- | --- | --- | --- |
| **A: Automatisch, aber einsehbar** | **good** | **good** | **mixed** | **good** |
| B: Jeden Auszug bestätigen | poor | good | good | good |
| C: Umschaltbar, Standard wie A | good | mixed | good | good |

Mehrere Bestätigungen pro Frage klickt man bald blind weg. Schwächste Achse ist das Risiko: Man sieht erst nachher, was hinausging, und zurückholen lässt es sich nicht. Der wirksame Schutz sitzt davor, bei E4. Verworfen: B aus diesem Grund. C, weil es zwei Abläufe zu bauen und zu testen gäbe, von denen einer kaum benutzt würde.

### E4: Liste «Nicht für KI» plus Schwärzen (Q8)

**Entscheid:** Eine eigene Liste mit Apps und Titel-Mustern, bedient wie die Ausnahmen, dazu automatisches Schwärzen von IBAN, Kartennummern und API-Schlüsseln. Durchgesetzt wird beides lokal in den Werkzeugen. Von gesperrten Frames erfährt die KI nichts, auch nicht, dass es sie gibt.

| Option | UX | Korrektheit | Risiko | Kosten |
| --- | --- | --- | --- | --- |
| A: Keine zusätzliche Sperre | good | good | poor | good |
| B: Eigene Liste «Nicht für KI» | good | good | mixed | good |
| **C: Liste plus Schwärzen** | **good** | **mixed** | **good** | **good** |

Die Liste deckt ganze Apps ab, das Schwärzen fängt, was überall auftauchen kann, etwa einen Schlüssel im Terminal. IBAN und Kartennummern haben Prüfziffern und lassen sich recht sicher erkennen. Schwächste Achse ist die Korrektheit: OCR-Fehler rutschen durch. Das UI nennt es darum nur eine Hilfe, nie eine Garantie. Verworfen: A, weil Mail, Kundendaten oder Lohnabrechnungen dann ungeschützt wären. B, weil Geheimnisse in erlaubten Apps stehen bleiben.

## Weitere Entscheide

- **Fragearten (Q1):** Wiederfinden («Wo habe ich … gesehen?», mit Verweis auf die Frames) und Zeitraum zusammenfassen («Was habe ich gestern Nachmittag gemacht?»). Fragen zum offenen Frame («Erkläre diese Fehlermeldung») gehören nicht zur ersten Version.
- **Platz (Q3):** Eigene dritte Ansicht «Fragen» neben Suche und Zeitleiste, ⌘3 im Fenster. Sichtbar nur, wenn die KI eingeschaltet und ein KI-Dienst eingerichtet ist. So ist klar getrennt, was lokal bleibt und was hinausgeht.
- **Gespräch (Q5):** Nachfragen sind möglich, «Neue Frage» (⌘N) beginnt von vorn. Frühere Textauszüge gehen bei jeder Nachfrage erneut mit.
- **KI-Dienst (Q6):** Genau ein Dienst, eingerichtet unter Einstellungen › KI, mit vier Vorlagen: **Langdock** (OpenAI-kompatibel, `https://api.langdock.com/openai/eu/v1/`), **Anthropic**, **OpenAI** und **Eigene** (Schnittstelle und Adresse frei). Für Langdock genügt die OpenAI-kompatible Schnittstelle. Chronos hängt `chat/completions` und `models` selbst an, mit oder ohne Schrägstrich am Ende der Adresse. Das Modell wählt man aus der abgefragten Liste.
- **Verlauf (Q9):** Gespräche werden nicht gespeichert. Sie liegen nur im Arbeitsspeicher und folgen der bestehenden Regel: Rund 5 Minuten nach dem Schliessen öffnet das Fenster frisch. Antworten lassen sich kopieren. Grund: Ein Verlauf wäre eine zweite Sammlung im Klartext, in der Gelöschtes weiterleben könnte.
- **Obergrenze (Q10):** Pro Frage höchstens 12 Werkzeugaufrufe und 80'000 Zeichen Textauszug (Startwerte waren 8 und 60'000). Danach antwortet die KI mit dem, was sie hat, sagt es, und ein Knopf «Weitersuchen» startet eine weitere Runde. Gemessen am 23.12.2026, siehe [ki-testfragen.md](ki-testfragen.md).
- **Adressen (Q11):** `https` überall, `http` nur für den eigenen Mac (localhost). Der Schlüssel darf leer sein, z. B. bei einem lokalen Modell.
- **Belege (Q12):** Zweispaltig wie die Suche: links das Gespräch, rechts gross der gewählte Beleg mit den bekannten Frame-Aktionen. Enter springt in die Zeitleiste. Chronos lässt nur Verweise auf Frames zu, die in diesem Gespräch wirklich gefunden wurden.
- **Zeitraum (Q13):** Die KI liest ihn aus der Frage und bekommt dafür Datum und Zeitzone mit. Dazu gibt es einen Zeitraum-Chip als harte Grenze, Standard «Alles». Die Werkzeuge setzen ihn lokal durch.
- **Einschalten (Q14):** Schalter in Einstellungen › KI, standardmässig aus. Beim ersten Einschalten und nach jedem Wechsel der Adresse erscheint ein kurzer Hinweis, was hinausgeht und wohin. «Verbindung testen» schickt nur eine Modell-Abfrage, keinen Text aus Aufnahmen. Aus heisst keine Verbindung, auch wenn der Schlüssel noch gespeichert ist. Die Einrichtung beim ersten Start erwähnt die KI nicht.
- **Tastenkürzel (Q15):** ⌃⌥⌘F öffnet neu die **Suche** (weil ⌘F überall Suchen heisst), ⌃⌥⌘S öffnet **«Fragen»**, ⌃⌥⌘Z bleibt die Zeitleiste. Alle änderbar. Dies ersetzt Q16 in [gui-design.md](gui-design.md).

## Umsetzung

Gebaut wie im Vorschlag unten. Beim Bauen entschieden oder anders gelöst:

- **Eigene Datei `ki.json`** statt `einstellungen.json`: Die Aufnahme liest diese Datei und soll die KI nicht kennen. Fehlt `ki.json` oder ist sie kaputt, ist die KI aus.
- **Bestätigung gehört zur Adresse:** Gespeichert ist, für welche Adresse der Hinweis bestätigt wurde. Jede andere Adresse gilt als nicht bestätigt, und es geht nichts hinaus.
- **Schlüssel pro Server:** Der Eintrag im Schlüsselbund trägt Schema, Host und Port. Ein Schlüssel geht so nie an einen anderen Server.
- **Grenze der Sperre:** Bekannt ist pro Frame nur das vorderste Fenster. Text einer gesperrten App, die daneben sichtbar ist, kann hinausgehen. Die Einstellungen sagen das.
- **Ausnahmen gelten mit:** Apps und Titel unter «Ausnahmen» sind für die KI auch in älteren Aufnahmen gesperrt.
- **Passwörter:** Geschwärzt wird auch der Wert hinter «Passwort:», «Token=» und Ähnlichem.
- **Die Frage selbst wird nicht geschwärzt.**
- **Neuer Anfang:** Ändern sich Zeitraum, Dienst oder «Nicht für KI», kennt die KI die Fragen davor nicht mehr. Im Gespräch steht dann ein Hinweis.
- **Lange Gespräche:** Ab 200'000 Zeichen fallen die ältesten Auszüge weg.
- **«Nicht für KI» startet leer.**

## Vorschlag für die Umsetzung

Stand vor dem Bauen, aus den Entscheiden abgeleitet.

- **Aufteilung:** Schnittstellen, Werkzeuge, Obergrenze, Sperrliste und Schwärzen in einen neuen Ordner `Sources/ChronosKern/KI/` (testbar ohne UI). Ansicht und Modell in `Sources/ChronosApp/`. Die Aufnahme kennt die KI nicht und bleibt ohne Netzwerkcode.
- **Eine Tür nach draussen:** Alles Gesendete läuft durch genau eine Stelle. Sie prüft Schalter und Adresse, schwärzt und hält den Text für die Anzeige nach E3 fest.
- **Werkzeuge:**
  - `suchen(begriffe, von, bis, app)`: Gruppen aus Fenster und Zeitabschnitt mit Auszug, nicht einzelne Frames.
  - `tagesuebersicht(von, bis)`: Abschnitte nach App und Fenstertitel.
  - `text(frame)`: voller OCR-Text eines gefundenen Frames, gekürzt nach Obergrenze.
- **Schlüssel:** im Schlüsselbund, nie in `einstellungen.json` und nie im Log. Schnittstelle, Adresse, Modell und «Nicht für KI» sind nicht geheim und dürfen in `einstellungen.json`.
- **Bedienung:** Antworten laufend anzeigen (Streaming) und jederzeit abbrechbar. Währenddessen steht da, was die KI gerade tut («sucht nach ‹Offerte›»). Das Eingabefeld nennt den Dienst: «Frage an Langdock …».
- **Fehler verständlich melden:** falscher Schlüssel, Modell ohne Werkzeugaufrufe, Limit erreicht, keine Verbindung.
- **Zwei Sprachen:** alle Texte als `L("de", "en")`, geprüft in Hell und Dunkel mit `--vorschau`.

**Texte, die sich ändern:** README («Deine Daten» und Tastenkürzel), Datenschutz in [technik.md](technik.md), Q11 und Q16 in [gui-design.md](gui-design.md) und Punkt 1 in [naechste-schritte.md](naechste-schritte.md). Sinngemäss fürs README: «Alles bleibt lokal, ausser du schaltest die KI ein. Dann gehen Textauszüge an den Dienst, den du einträgst, nie Bilder.»

## Gesicherte Fakten

Aus dem Code:

- Vor dieser Umsetzung gab es im Code nichts zur KI.
- Die Suche verbindet alle Begriffe mit UND (`Sources/ChronosKern/Suche/Suchsyntax.swift`). Für die Werkzeuge braucht es zusätzlich eine ODER-Suche.
- `Leser.suchen` sortiert nach Zeit, nicht nach Relevanz, und liefert höchstens 300 Treffer. `TrefferGruppe.bilden` fasst Treffer bereits zusammen.
- Chronos nimmt sich selbst nie auf. Antworten landen also nicht im Index.
- Passwort-Apps und private Fenster werden nicht aufgenommen und sind für die KI damit unauffindbar.
- Die Tastenkürzel liegen in den UserDefaults unter `kuerzel.suche` und `kuerzel.zeitleiste`. Ohne Eintrag gilt der Standard aus dem Code.

Aus der Langdock-Doku (gelesen am 22.12.2026, nicht ausprobiert):

- Die OpenAI-kompatible Schnittstelle kennt `chat/completions` und `models`, Streaming und Werkzeugaufrufe. Anmeldung mit `Authorization: Bearer`.
- Nicht unterstützt sind dort unter anderem `stream_options`, `parallel_tool_calls` und `n`. `max_tokens` ist veraltet, stattdessen gilt `max_completion_tokens`.
- Ohne Streaming bricht eine Anfrage nach 105 Sekunden ab.
- Claude-Modelle stehen auf einer eigenen Anthropic-Adresse. Welche Modelle über die gewählte Adresse kommen, zeigt erst die Modell-Liste.
- API-Schlüssel setzen ein bezahltes Abo voraus.

## Risiken

- **Verwechslung ⌃⌥⌘S:** Wer aus Gewohnheit S drückt und tippt, landet in «Fragen», und Enter sendet. Gegenmittel: Das Feld sieht klar anders aus und nennt den Dienst.
- **Umstellung der Kürzel:** Ist ⌃⌥⌘S noch ausdrücklich für die Suche gespeichert, wäre es doppelt belegt. Dieser alte Standard wird einmalig auf F umgestellt, andere eigene Kürzel bleiben. Ist die KI aus, bleibt ⌃⌥⌘S unbelegt.
- **Anweisungen im Bildschirmtext:** Eine Webseite oder Mail kann Text enthalten, der die KI steuern will. Darum sind die Werkzeuge nur lesend, und Antworten laden keine Bilder oder Links von selbst nach. Sonst könnten Daten über eine Adresse abfliessen.
- **Umleitungen:** Leitet der KI-Dienst auf eine andere Adresse um, darf Chronos nicht folgen. Schlüssel und Text gingen sonst an einen fremden Server.
- **Schwärzen ist lückenhaft:** OCR-Fehler verfälschen Ziffern und Schlüssel. Es braucht Tests mit echten OCR-Texten. Auch Fenstertitel müssen geschwärzt werden.
- **Falsche Antworten:** Die KI kann Belege falsch deuten. Darum sind die Frames immer daneben sichtbar.
- **Daten anderer Leute:** Auf dem Bildschirm stehen auch Kundendaten und Nachrichten Dritter. Ob sie an den Dienst dürfen, muss man vor dem Einschalten klären. Der Hinweis (Q14) sagt das.
- ~~**http auf localhost:**~~ Geprüft: Die gebaute App erreicht `localhost` und `127.0.0.1` ohne Eintrag in der `Info.plist`.
- **Schlüsselbund:** Mit dem selbst signierten Zertifikat fragt macOS nach jedem Update einmal nach dem Passwort. Beim früheren Update-Token bestätigt (23.12.2026), beim KI-Schlüssel zu erwarten. Siehe [technik.md](technik.md#update-in-der-app).
- **Unterschiede zwischen Diensten:** «OpenAI-kompatibel» ist kein fester Standard. Nur den gemeinsamen Kern verwenden und ältere Server mit `max_tokens` berücksichtigen.

## Zurückgestellt

Keine Frage wurde zurückgestellt. Bewusst nicht in der ersten Version:

- **Bilder automatisch mitschicken (Q2, C):** vom Nutzer als spätere Ausbauoption genannt.
- **Einzelne Bilder auf Klick mitschicken (Q2, B):** Knopf «Bild mitschicken» am Beleg, danach eine grosse Vorschau genau dessen, was hinausginge, samt Dienst und Modell, und erst dann «Senden». Die KI kann nie selbst ein Bild anfordern. Eine Auswahl «nur dieser Ausschnitt» entschärft das Risiko. Damit A nichts verbaut, muss eine Nachricht intern aus mehreren Teilen bestehen können.
- **Fragen zum offenen Frame (Q1, C):** Wird aktuell, wenn «Ganzen Text kopieren» dafür zu umständlich ist.
- **Mehrere gespeicherte KI-Dienste (Q6, B).**
- **http im Heimnetz (Q11, B):** nur nötig für ein Modell auf einem anderen Gerät.
- **Gespeicherter Verlauf (Q9, B):** bräuchte Anschluss an Retention und Löschen.

## Offene Punkte

- **Ausbau mit Bildern, B oder C?** Besprochen wurde der Weg mit Klick (B), genannt wurde C (automatisch). Die Rückfrage dazu blieb offen. Für die erste Version spielt es keine Rolle.
- ~~**Werte der Obergrenze**~~ Gemessen und angepasst (23.12.2026), siehe [ki-testfragen.md](ki-testfragen.md).
