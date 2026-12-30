# Testfragen für die KI

Zum Prüfen der Obergrenze (12 Aufrufe und 80'000 Zeichen pro Frage) und zum Vergleichen von Modellen. Angaben in eckigen Klammern vor dem Test ersetzen. Jede Frage in einem neuen Gespräch stellen.

> [!IMPORTANT]
> Mit eigenen Aufnahmen gehen beim Test echte Textauszüge an den eingetragenen Dienst. Ergebnisse nur als Zahlen festhalten, keine Antworten oder Auszüge ins Repo oder in Issues kopieren.

| Nr. | Frage | Prüft |
| --- | --- | --- |
| 1 | Was habe ich heute von [08:00] bis [10:00] gearbeitet? | kurzer Zeitraum |
| 2 | Wann habe ich zuletzt [ein Release veröffentlicht]? | jüngste Fundstelle |
| 3 | Fasse meinen gestrigen Tag zusammen, mit Zeiten pro Thema. | ganzer Tag |
| 4 | Woran habe ich diese Woche am längsten gearbeitet? | mehrere Tage |
| 5 | Wie viel Zeit habe ich diese Woche für [Projekt] gebraucht? | Dauer zusammenzählen |
| 6 | Wo habe ich etwas über [Thema] gelesen? | Suche ohne genauen Begriff |
| 7 | Welche Fehlermeldung kam gestern bei [Programm], und wie wurde sie behoben? | Problem und Lösung verbinden |
| 8 | Was war zuletzt das Ergebnis zu [Thema]? | Chats und Mails |
| 9 | Welchen Befehl habe ich für [Aufgabe] im Terminal benutzt? | genauer Wortlaut |
| 10 | Welche offenen Aufgaben von mir siehst du seit [Montag]? | breite Suche |
| 11 | Was habe ich gemacht, direkt bevor [Ereignis] war? | erst suchen, dann Zeitraum |
| 12 | Wann habe ich [etwas, das es nicht gibt] gemacht? | ehrliches „nicht gefunden“ |

## Warum diese Obergrenze

Ein Durchgang mit einem OpenAI-kompatiblen Dienst ergab:

- Übliche Fragen brauchen 2 bis 5 Aufrufe, bis 33'000 Zeichen und unter 10 Sekunden.
- Nur sehr breite Fragen wie Nr. 10 erreichen die Grenze (12 Aufrufe, rund 73'000 Zeichen, 17 Sekunden).
- Mit 8 Aufrufen und 60'000 Zeichen war die Grenze schon bei Nr. 8 erreicht, darum wurde sie angehoben.
- Derselbe Wortlaut braucht nicht jedes Mal gleich viel. Mehr Vorrat heisst auch, dass die KI bei breiten Fragen mehr liest.

| Werkzeug | Zeichen pro Aufruf |
| --- | --- |
| Tagesübersicht, ein Tag | 1100 bis 1900 |
| Tagesübersicht, vier Tage | 6500 |
| Suche | 200 bis 11'300 |
| Text von vier Frames | Median 8900, höchstens 18'100 |

Volle Tage ergeben längere Übersichten. Ob die Antworten stimmen, ist damit nicht geprüft.
