#!/bin/zsh
# scripts/ocr-vergleich.zsh – OCR-Qualität Chronos gegen Flashback mit denselben Suchbegriffen
# Kontext: Benutzerkontext, liest beide Datenbanken nur (über den Companion `fb`, lesende Kopie).
#
# Aufruf:  scripts/ocr-vergleich.zsh begriffe.txt [--von 21.12.2026] [--bis 27.12.2026]
#          begriffe.txt: ein Suchbegriff pro Zeile, # = Kommentar
#
# Ausgabe pro Begriff und Quelle:
#   Gruppen  zusammengefasste Treffer von fb suche (gleiche App, gleiches Fenster, gleicher Ausschnitt)
#   Erster   frühester Treffer im Zeitraum (HH:MM am TT.MM.)
# Wichtig ist vor allem, ob ein Begriff, der sicher auf dem Bildschirm stand, überhaupt gefunden wird.
# Die Gruppenzahl ist nur grob vergleichbar: Chronos indexiert gleichen Text nur einmal (Dedupe).

emulate -R zsh
setopt pipe_fail
export NO_COLOR=1

FB=${FB_BIN:-fb}
(( $+commands[$FB] )) || [[ -x $FB ]] || { print -u2 "fb nicht gefunden (FB_BIN setzen, z. B. ~/…/flashback-companion/bin/fb)"; exit 2 }
DATEI=${1:?Begriffsdatei fehlt}; shift
ZEIT=("$@")
: ${FB_RECALL_DIR:=$HOME/Library/Application Support/Chronos}
export FB_RECALL_DIR

auswerten() {  # quelle begriff → "gruppen|erster"
  local j
  j=$(FB_QUELLE=$1 $FB suche "$2" "${ZEIT[@]}" --limit 500 --json 2>/dev/null) || { print -r -- "Fehler|"; return }
  print -r -- "$j" | jq -r 'if length == 0 then "0|–" else "\(length)|\(map(.ts_von // .ts) | min | strflocaltime("%H:%M %d.%m."))" end'
}

printf "%-32s %22s   %22s\n" "Begriff" "Flashback" "Chronos"
printf "%-32s %9s %12s   %9s %12s\n" "" "Gruppen" "Erster" "Gruppen" "Erster"
integer nur_fb=0 nur_zs=0 beide=0 keine=0
while IFS= read -r b; do
  [[ -z ${b// } || $b == \#* ]] && continue
  IFS='|' read -r fg fe <<< "$(auswerten flashback "$b")"
  IFS='|' read -r zg ze <<< "$(auswerten recall-lite "$b")"
  printf "%-32s %9s %12s   %9s %12s\n" "${b[1,32]}" "$fg" "$fe" "$zg" "$ze"
  if [[ $fg != 0 && $zg != 0 ]]; then (( beide++ )); elif [[ $fg != 0 ]]; then (( nur_fb++ )); elif [[ $zg != 0 ]]; then (( nur_zs++ )); else (( keine++ )); fi
done < $DATEI
print ""
print "Gefunden in beiden: $beide · nur Flashback: $nur_fb · nur Chronos: $nur_zs · in keinem: $keine"
