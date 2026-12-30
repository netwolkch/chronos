# Format von `frame.boxes`

`frame.boxes` ist ein BLOB mit UTF-8-JSON: ein Array mit einem Objekt pro erkannter Textzeile. Das Format entspricht dem von Flashback.

```json
[{"c":1,"h":0.0116,"t":"Finder","w":0.0218,"x":0.0276,"y":0.9814}]
```

| Feld | Bedeutung |
| --- | --- |
| `x`, `y` | linke **untere** Ecke, normalisiert 0…1 relativ zum Bild (Vision-Konvention, Ursprung unten links) |
| `w`, `h` | Breite und Höhe, normalisiert 0…1 |
| `t` | erkannter Text der Zeile |
| `c` | Konfidenz 0…1, auf 2 Stellen gerundet |

- Die Koordinaten sind auf 4 Stellen gerundet. Bei 3600 px Breite ist der Fehler kleiner als 0,4 px.
- Die Koordinaten beziehen sich auf das ganze Bild. Sie gelten deshalb für den Original-Frame und für den verkleinerten Frame im Video gleichermassen.
- Umrechnung in Pixel mit Ursprung oben links (für das UI in Phase 2): `px = x·B`, `py = (1 − y − h)·H`, `pw = w·B`, `ph = h·H`.
- Leeres Array `[]`: OCR ist gelaufen, aber es wurde kein Text gefunden (`ocr_state = 1`).
- `NULL`: OCR noch offen (`ocr_state = 0`) oder fehlgeschlagen (`ocr_state = 2`).

Der Volltext in `frame_text.text` besteht aus den Zeilen in Lesereihenfolge (oben nach unten, links nach rechts), getrennt durch Zeilenumbrüche. `text_hash` sind die ersten 16 Hex-Zeichen von SHA-256 über diesen Volltext.
