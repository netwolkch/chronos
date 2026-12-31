# Mögliche nächste Schritte

Ideen und offene Punkte, ohne feste Reihenfolge oder Termin.

## Tagesübersicht nach Projekt (Prototyp, nur Mac)

In der Zeitleiste unter Tagesübersicht › «Nach Projekt». Die KI ordnet die Abschnitte des Tages Projekten zu, die Zeiten rechnet Chronos. Zuordnungen von Hand gehen vor und werden in `projekte.json` gemerkt.

- **Offen:** Trifft die Zuordnung mit echten Tagen und echtem Dienst? Danach entscheiden, ob es bleibt und auf Windows kommt.
- **Grenzen:** Es zählt, was sichtbar war, auch ohne Eingaben, und nur ein Bildschirm. Telefonate fehlen. Es ist eine Gedächtnisstütze, keine Zeiterfassung.
- **Vorschläge der KI** bleiben im Arbeitsspeicher wie Gespräche. Gemerktes bleibt, auch wenn die Aufnahmen gelöscht sind, bis man es selbst löscht.

## KI fragen

- **Anthropic und OpenAI direkt** mit echtem Schlüssel ausprobieren. Getestet ist bisher Langdock (OpenAI-kompatibel).
- **Obergrenze** (12 Aufrufe, 80'000 Zeichen) mit vollen Arbeitstagen nochmals messen, siehe [ki-testfragen.md](ki-testfragen.md).
- **Schwärzen:** Einfache Passwörter ohne Bezeichnung (`sonnenblume77`) erkennt Chronos nicht. Namen, Adressen und andere Personendaten werden bewusst nicht geschwärzt.
- **Später eventuell:** Bilder mitschicken, mehrere gespeicherte Dienste.

## Mac

- **Notarisierung:** zurückgestellt, braucht ein Apple-Entwicklerkonto (Developer ID). Danach entfällt die Warnung beim ersten Start. Der Wechsel des Zertifikats verlangt einmal eine Installation von Hand und die Freigabe Bildschirmaufnahme neu.

## Windows

- **Messung** im Alltag über drei Tage, dann mit den Zielwerten im [Konzept](windows-konzept.md#woran-wir-den-erfolg-messen) vergleichen.
- **Signatur** des Setups, damit SmartScreen nicht mehr warnt.
- **Weitere Geräte**, auch ARM.
