#!/bin/zsh
# Tests/Integration/companion.zsh – Flashback Companion (fb) gegen eine von Chronos erzeugte Datenbank
# Kontext: Benutzerkontext. Arbeitet nur in einem Temp-Ordner, berührt weder echte Daten noch ~/.config/fb,
# sendet nichts ins Netz.
#
# Aufruf:  Tests/Integration/companion.zsh [PFAD_ZUM_COMPANION]
#          (Standard: $FB_COMPANION oder ../flashback-companion neben diesem Repo)

emulate -R zsh
setopt pipe_fail
export TZ=Europe/Zurich LC_CTYPE=de_CH.UTF-8 NO_COLOR=1 COLUMNS=140

ROOT=${0:A:h:h:h}
COMPANION=${1:-${FB_COMPANION:-$ROOT/../flashback-companion}}
[[ -x $COMPANION/bin/fb ]] || { print -u2 "Companion nicht gefunden: $COMPANION (Pfad als Argument oder FB_COMPANION setzen)"; exit 2 }
for w in sqlite3 jq; do (( $+commands[$w] )) || { print -u2 "Werkzeug $w fehlt"; exit 2 }; done

ARBEIT=$(mktemp -d "${TMPDIR:-/tmp}/chronos-int.XXXXXX")
trap 'rm -rf -- "$ARBEIT"' EXIT

print "Baue chronos …"
swift build --package-path $ROOT -c debug >/dev/null || { print -u2 "Build fehlgeschlagen"; exit 1 }
BIN=$(swift build --package-path $ROOT --show-bin-path)/chronos

export FB_QUELLE=recall-lite
export FB_RECALL_DIR=$ARBEIT/daten
export FB_CONFIG_DIR=$ARBEIT/config
export TMPDIR=$ARBEIT/tmp
mkdir -p $FB_CONFIG_DIR $TMPDIR
cp $COMPANION/config/kunden-regeln.beispiel.json $FB_CONFIG_DIR/kunden-regeln.json
$BIN testdaten $FB_RECALL_DIR >/dev/null || { print -u2 "Testdaten fehlgeschlagen"; exit 1 }
FB=$COMPANION/bin/fb

integer ok=0 fehler=0
pruefe() {
  local name=$1; shift
  if "$@" >/dev/null 2>&1; then (( ok++ )); print -r -- "  ✔ $name"
  else (( fehler++ )); print -r -- "  ✘ $name"; fi
}
jq_wahr() { print -r -- "$1" | jq -e "$2"; }

print "Schema"
pruefe "frame.url vorhanden"            eval "sqlite3 '$FB_RECALL_DIR/index.db' 'SELECT url FROM frame LIMIT 1'"
pruefe "frame_text.rowid = frame.id"    test "$(sqlite3 $FB_RECALL_DIR/index.db 'SELECT count(*) FROM frame_text t LEFT JOIN frame f ON f.id = t.rowid WHERE f.id IS NULL')" = 0
pruefe "WAL-Modus"                      test "$(sqlite3 $FB_RECALL_DIR/index.db 'PRAGMA journal_mode')" = wal

print "fb tag (FB_QUELLE=recall-lite)"
TAG=$($FB tag 17.12.2026 --json)
pruefe "Blöcke vorhanden"                 jq_wahr "$TAG" '.bloecke | length >= 3'
pruefe "08:00 Contoso über Fenstertitel"  jq_wahr "$TAG" '.bloecke[] | select(.block == 32) | .kunde == "Contoso AG"'
pruefe "08:15 Fabrikam über Hostname"     jq_wahr "$TAG" '.bloecke[] | select(.block == 33) | .kunde == "Fabrikam GmbH"'
pruefe "loginwindow ignoriert"            jq_wahr "$TAG" '[.bloecke[].fenster[].app] | index("loginwindow") == null'
pruefe "Contoso 15 min"                   jq_wahr "$TAG" '.totals[] | select(.kunde == "Contoso AG") | .sek >= 840'
pruefe "Tabellenausgabe"                  eval "$FB tag 17.12.2026 | grep -q 'Total pro Kunde'"

print "fb suche (FB_QUELLE=recall-lite)"
S=$($FB suche muller --json)
pruefe "Umlaut-unabhängig (muller → Müller)" jq_wahr "$S" 'length >= 1 and (.[0].fenster | test("Müller"))'
pruefe "Text-Dedupe: 1 FTS-Zeile für 60 Frames" test "$(sqlite3 $FB_RECALL_DIR/index.db "SELECT count(*) FROM frame_text WHERE frame_text MATCH 'drucker'")" = 1
U=$($FB suche contoso --json)
pruefe "URL kommt im Treffer mit"          jq_wahr "$U" 'any(.[]; (.url // "") | test("intune"))'
pruefe "--app filtert"                     jq_wahr "$($FB suche admin --app terminal --json)" 'length >= 1 and all(.[]; .app == "Terminal")'
pruefe "Lesende Kopie verändert nichts"    test "$(sqlite3 $FB_RECALL_DIR/index.db 'SELECT count(*) FROM frame')" = 246

print ""
print "Ergebnis: $ok ok, $fehler Fehler"
(( fehler == 0 ))
