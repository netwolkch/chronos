# KI fragen: Design

In der Ansicht „KI fragen“ stellt man ganze Fragen zu den eigenen Aufnahmen. Die KI sucht dafür über lokale, nur lesende Werkzeuge und bekommt **nur Textauszüge, nie Bilder**. Der Dienst ist frei wählbar. Ab Werk ist die Funktion aus, und solange sie aus ist, baut Chronos keine Verbindung zu einer KI auf.

Dieses Dokument hält die Entscheide und ihre Gründe fest. Wo der Schutz im Code sitzt, steht in [technik.md](technik.md#ki-fragen). Die Nummern (Q10, E3 …) dienen als Verweis aus dem Code.

## Begriffe

- **Frame**: Ein gespeichertes Einzelbild eines Bildschirms mit Zeit, App, Fenstertitel und OCR-Text. *Nicht:* Screenshot.
- **KI-Dienst**: Die eingestellte Gegenstelle: Adresse, Schnittstelle, Modell und API-Schlüssel. *Nicht:* Backend, Bot.
- **Textauszug**: Der OCR-Text ausgewählter Frames samt Zeit, App und Fenstertitel, der an den KI-Dienst geht. *Nicht:* Kontext.
- **Werkzeug**: Eine lokale, nur lesende Funktion, die die KI aufrufen darf. *Nicht:* Plugin, Funktion.
- **Gespräch**: Eine Frage mit ihren Nachfragen und Antworten. *Nicht:* Chat, Session.
- **Vorlage**: Voreinstellung für Schnittstelle und Adresse eines Dienstes. *Nicht:* Profil.
- **Nicht für KI**: Apps und Titel-Muster, deren Frames lokal durchsuchbar sind, aber nie an den Dienst gehen. *Nicht:* Ausnahmen (werden gar nicht aufgenommen).
- **Schwärzen**: Automatisches Ersetzen erkannter Geheimnisse im Textauszug vor dem Senden. Eine Hilfe, keine Garantie. *Nicht:* Anonymisieren.

## Grundlegende Entscheide

### E1: Nur Textauszüge gehen hinaus, nie Bilder (Q2)

Der OCR-Text genügt für fast alle Fragen, und die Zusage ist einfach zu erklären. Auf einem Bild wäre immer alles drauf, auch die Mail am Rand. Nachteil: Diagramme, Fotos und Layout kann die KI nicht deuten.

### E2: Die KI sucht selbst über lokale Werkzeuge (Q4)

OCR-Text ist unsauber, der erste Suchbegriff trifft oft daneben. Die KI darf darum mehrmals nachfassen, bis zur Obergrenze (Q10). Gesucht wird immer auf dem Gerät. Folge: Modelle ohne Werkzeugaufrufe funktionieren nicht.

### E3: Automatisch senden, aber vollständig einsehbar (Q7)

Textauszüge gehen ohne Rückfrage hinaus. Unter jeder Antwort steht der **genaue** gesendete Text, nach dem Schwärzen. Einzelne Bestätigungen klickt man bald blind weg. Der wirksame Schutz sitzt davor, bei E4.

### E4: Liste „Nicht für KI“ plus Schwärzen (Q8)

Die Liste deckt ganze Apps ab, das Schwärzen fängt, was überall auftauchen kann, etwa einen Schlüssel im Terminal. Beides wird lokal in den Werkzeugen durchgesetzt. Von gesperrten Frames erfährt die KI nichts, auch nicht, dass es sie gibt.

## Weitere Entscheide

- **Fragearten (Q1):** Wiederfinden und Zeiträume zusammenfassen.
- **Platz (Q3):** Eigene Ansicht (⌘3), sichtbar nur mit eingerichtetem Dienst. So ist klar getrennt, was lokal bleibt und was hinausgeht. Name, Symbol und Abstand im Umschalter: siehe [gui-design.md](gui-design.md), Q19.
- **Gespräch (Q5):** Nachfragen sind möglich, frühere Textauszüge gehen dabei erneut mit. „Neue Frage“ (⌘N) beginnt von vorn.
- **KI-Dienst (Q6):** Genau ein Dienst, mit Vorlagen für Langdock, Anthropic, OpenAI und eine eigene Adresse. Chronos hängt die Pfade selbst an und fragt die Liste der Modelle ab.
- **Verlauf (Q9):** Gespräche liegen nur im Arbeitsspeicher. Ein gespeicherter Verlauf wäre eine zweite Sammlung im Klartext, in der Gelöschtes weiterleben könnte.
- **Obergrenze (Q10):** Höchstens 12 Werkzeugaufrufe und 80'000 Zeichen pro Frage. Danach antwortet die KI mit dem, was sie hat, und „Weitersuchen“ startet eine weitere Runde. Messung: [ki-testfragen.md](ki-testfragen.md).
- **Adressen (Q11):** Nur `https`, `http` einzig für localhost. Der Schlüssel darf leer sein, zum Beispiel bei einem lokalen Modell.
- **Belege (Q12):** Links das Gespräch, rechts der gewählte Beleg. Verweise gelten nur für Frames, die in diesem Gespräch gefunden wurden.
- **Zeitraum (Q13):** Die KI liest ihn aus der Frage. Der Zeitraum-Chip ist eine harte Grenze, die die Werkzeuge durchsetzen.
- **Einschalten (Q14):** Vor dem ersten Einschalten und nach jedem Wechsel der Adresse sagt ein Hinweis, was wohin geht. „Verbindung testen“ holt nur die Liste der Modelle. Aus heisst keine Verbindung, auch mit gespeichertem Schlüssel.
- **Tastenkürzel (Q15):** ⌃⌥⌘S, änderbar. Ist die KI aus, bleibt es unbelegt.

## Umsetzung

- **Eine Tür nach draussen:** Alles Gesendete läuft durch genau eine Stelle. Sie prüft Schalter und Adresse, schwärzt und hält den Text für die Anzeige fest. Neue Funktionen müssen denselben Weg nehmen.
- **Die Aufnahme kennt die KI nicht** und bleibt ohne Netzwerkcode. Darum liegen die Einstellungen in `ki.json` und nicht in `einstellungen.json`. Fehlt die Datei oder ist sie kaputt, ist die KI aus.
- **Bestätigung gehört zur Adresse:** Für jede andere Adresse geht ohne neue Bestätigung nichts hinaus.
- **Schlüssel pro Server:** Der Eintrag im Schlüsselbund trägt Schema, Host und Port. Er steht nie in einer Datei oder im Log.
- **Ausnahmen gelten mit:** Was unter „Ausnahmen“ steht, ist für die KI auch in älteren Aufnahmen gesperrt.
- **Lesezeichen bleiben hier:** Notizen gehen nie an die KI, kein Werkzeug liest sie.
- **Neuer Anfang:** Ändern sich Zeitraum, Dienst oder „Nicht für KI“, kennt die KI die Fragen davor nicht mehr. Ein Hinweis sagt es.
- **Lange Gespräche:** Ab 200'000 Zeichen fallen die ältesten Auszüge weg.

## Bekannte Grenzen

- **Nur das vorderste Fenster ist bekannt:** Text einer gesperrten App, die daneben sichtbar ist, kann hinausgehen. Für wirklich Vertrauliches sind die Ausnahmen da.
- **Schwärzen ist lückenhaft:** OCR-Fehler verfälschen Ziffern und Schlüssel. „Nicht für KI“ startet leer, und die Frage selbst wird nicht geschwärzt.
- **Falsche Antworten:** Die KI kann Belege falsch deuten. Darum sind die Frames immer daneben sichtbar.
- **Daten anderer Leute:** Ob sie an den Dienst dürfen, muss man vor dem Einschalten klären. Der Hinweis (Q14) sagt das.

## Beim Weiterentwickeln beachten

- **Anweisungen im Bildschirmtext:** Eine Webseite oder Mail kann Text enthalten, der die KI steuern will. Werkzeuge bleiben darum nur lesend, und Antworten laden nie von selbst Bilder oder Links.
- **Umleitungen:** Chronos folgt keiner Umleitung des Dienstes, sonst gingen Schlüssel und Text an einen fremden Server.
- **„OpenAI-kompatibel“ ist kein fester Standard:** Nur den gemeinsamen Kern verwenden. Langdock kennt zum Beispiel `stream_options`, `parallel_tool_calls` und `n` nicht, ältere Server verlangen `max_tokens` statt `max_completion_tokens`.
- **Neue Muster fürs Schwärzen** gehören mit Beispiel in `gemeinsam/schwaerzen.json`, damit Mac und Windows gleich bleiben. Nur erfundene Werte verwenden.

## Mögliche Ausbauten

- **Einzelne Bilder auf Klick mitschicken:** mit Vorschau genau dessen, was hinausgeht, und wählbarem Ausschnitt. Die KI darf nie selbst ein Bild anfordern.
- **Mehrere gespeicherte Dienste.**
- **`http` im Heimnetz:** nur nötig für ein Modell auf einem anderen Gerät.
- **Gespeicherter Verlauf:** bräuchte Anschluss an Aufbewahrung und Löschen.
