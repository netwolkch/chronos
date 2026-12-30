# Testfragen für die KI

Zum Messen der Obergrenze (seit 23.12.2026: 12 Aufrufe und 80'000 Zeichen pro Frage, vorher 8 und 60'000) und zum Vergleichen von Modellen. Angaben in eckigen Klammern vor dem Test ersetzen.

| Nr. | Frage | Prüft |
| --- | --- | --- |
| 1 | Was habe ich heute von [08:00] bis [10:00] gearbeitet? | kurzer Zeitraum |
| 2 | Wann habe ich zuletzt [ein Release veröffentlicht]? | jüngste Fundstelle |
| 3 | Fasse meinen gestrigen Tag für die Zeiterfassung zusammen, mit Zeiten pro Thema. | ganzer Tag |
| 4 | Woran habe ich diese Woche am längsten gearbeitet? | mehrere Tage |
| 5 | Wie viel Zeit habe ich diese Woche für [Kunde oder Projekt] gebraucht? | Dauer zusammenzählen |
| 6 | Wo habe ich etwas über [Thema] gelesen? | Suche ohne genauen Begriff |
| 7 | Welche Fehlermeldung kam gestern bei [Programm], und wie wurde sie behoben? | Problem und Lösung verbinden |
| 8 | Mit wem habe ich zuletzt über [Thema] geschrieben, und was war das Ergebnis? | Chats und Mails |
| 9 | Welchen Befehl habe ich für [Aufgabe] im Terminal benutzt? | genauer Wortlaut |
| 10 | Welche offenen Aufgaben oder Zusagen von mir siehst du seit [Montag]? | breite Suche |
| 11 | Was habe ich gemacht, direkt bevor [Ereignis] war? | erst suchen, dann Zeitraum |
| 12 | Wann habe ich [etwas, das es nicht gibt] gemacht? | ehrliches „nicht gefunden“ |

## Textmenge der Werkzeuge (lokal gemessen, 23.12.2026)

Eigene Aufnahmen von vier Tagen, rund 1550 Bilder. Es ging nichts an einen Dienst.

| Werkzeug | Zeichen pro Aufruf |
| --- | --- |
| Tagesübersicht, ein Tag | 1100 bis 1900 |
| Tagesübersicht, vier Tage | 6500 |
| Suche | 200 bis 11'300 |
| Text von vier Frames | Median 8900, höchstens 18'100 |

## Lauf mit dem echten Dienst (23.12.2026)

Langdock mit `gpt-6.1-terra`, eigene Aufnahmen von vier Tagen, jede Frage einmal in einem neuen Gespräch.

| Nr. | Grenze | Aufrufe | Zeichen | Dauer | Grenze erreicht |
| --- | --- | --- | --- | --- | --- |
| 1 | 12 / 80'000 | 4 | 14'300 | 8 s | nein |
| 2 | 8 / 60'000 | 4 | 26'700 | 6 s | nein |
| 3 | 12 / 80'000 | 4 | 19'900 | 9 s | nein |
| 4 | 8 / 60'000 | 3 | 18'900 | 6 s | nein |
| 5 | 8 / 60'000 | 5 | 24'700 | 8 s | nein |
| 6 | 8 / 60'000 | 3 | 19'700 | 7 s | nein |
| 7 | 8 / 60'000 | 5 | 30'700 | 7 s | nein |
| 8 | 8 / 60'000 | 8 | 22'700 | 8 s | ja (Aufrufe) |
| 8 | 12 / 80'000 | 5 | 32'600 | 7 s | nein |
| 9 | 8 / 60'000 | 2 | 11'400 | 3 s | nein |
| 10 | 8 / 60'000 | 6 | 46'600 | 10 s | nein |
| 10 | 12 / 80'000 | 12 | 72'600 | 17 s | ja (Aufrufe) |
| 11 | 8 / 60'000 | 4 | 18'900 | 6 s | nein |
| 12 | 8 / 60'000 | 4 | 500 | 5 s | nein |

- Übliche Fragen brauchen 2 bis 5 Aufrufe und bis 33'000 Zeichen. Die Grenze betrifft nur breite Fragen wie Nr. 10.
- Derselbe Wortlaut braucht nicht jedes Mal gleich viel (Nr. 8 und 10). Mehr Vorrat heisst auch, dass die KI bei breiten Fragen mehr liest.
- Die Anhebung ist eine Reserve für volle Arbeitstage. Dort sind Übersicht und Treffer länger als in diesen Aufnahmen. Für den Rest gibt es „Weitersuchen“.
- Ob die Antworten stimmen, ist damit nicht geprüft.
