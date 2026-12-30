#!/bin/zsh
# scripts/bauen.sh – baut Chronos.app (Release), signiert sie und installiert sie auf Wunsch
# Kontext: Benutzerkontext, kein sudo.
#
#   scripts/bauen.sh                 baut nach build/Chronos.app
#   scripts/bauen.sh --installieren  zusätzlich nach ~/Applications und Symlink ~/.local/bin/chronos
#
# Aufbau (Phase 2):
#   Chronos.app                                  UI (Menüleiste, Suche, Zeitleiste)   ch.netwolk.chronos
#     Contents/MacOS/Chronos
#     Contents/Helpers/ChronosAufnahme.app       Aufnahme und CLI                     ch.netwolk.chronos.aufnahme
#       Contents/MacOS/chronos
#     Contents/Library/LaunchAgents/ch.netwolk.chronos.aufnahme.plist   (SMAppService.agent)
# Zwei Bundle-IDs, weil LaunchServices keinen zweiten Prozess mit derselben ID startet (Fehler -600).
# Die Freigabe Bildschirmaufnahme gehört deshalb „Chronos Aufnahme“.
#
# Signatur: Zertifikat "Chronos Lokal" (scripts/zertifikat-erstellen.sh). Fehlt es, wird ad hoc
# signiert. Das geht, aber macOS fragt dann nach jedem Build neu nach den Freigaben.

emulate -R zsh
setopt err_exit pipe_fail

ROOT=${0:A:h:h}
NAME=${CHRONOS_ZERTIFIKAT:-"Chronos Lokal"}
APP=$ROOT/build/Chronos.app
HELFER=$APP/Contents/Helpers/ChronosAufnahme.app
ZIEL=$HOME/Applications/Chronos.app
BINLINK=$HOME/.local/bin/chronos
DOMAIN=gui/$(id -u)

print "Baue Release …"
swift build --package-path $ROOT -c release 2>&1 | grep -v "search path" | tail -3
BINS=$(swift build --package-path $ROOT -c release --show-bin-path)

rm -rf $APP
mkdir -p $APP/Contents/{MacOS,Resources,Library/LaunchAgents} $HELFER/Contents/{MacOS,Resources}
cp $BINS/ChronosApp $APP/Contents/MacOS/Chronos
cp $ROOT/Ressourcen/Info.plist $APP/Contents/Info.plist
cp $ROOT/Ressourcen/ch.netwolk.chronos.aufnahme.plist $APP/Contents/Library/LaunchAgents/
cp $BINS/chronos $HELFER/Contents/MacOS/chronos
cp $ROOT/Ressourcen/Aufnahme/Info.plist $HELFER/Contents/Info.plist
cp $ROOT/LICENSE $ROOT/NOTICE $ROOT/THIRD-PARTY-NOTICES.md $APP/Contents/Resources/

# Version: eine Quelle (Datei VERSION). Die Build-Nummer ist die Anzahl Commits plus 100 und steigt damit immer:
# Das Repo hat mit 0.4.0 neu begonnen, vorher gab es Builds bis rund 60.
VERSION=$(<$ROOT/VERSION)
BUILD=$(( 100 + $(git -C $ROOT rev-list --count HEAD 2>/dev/null || print 0) ))
for P in $APP/Contents/Info.plist $HELFER/Contents/Info.plist; do
  plutil -replace CFBundleShortVersionString -string $VERSION $P
  plutil -replace CFBundleVersion -string $BUILD $P
done

# App-Symbol zeichnen (Zeitring, Symbol.swift)
TMP=$(mktemp -d)
$APP/Contents/MacOS/Chronos --iconset $TMP/Chronos.iconset >/dev/null
iconutil -c icns -o $APP/Contents/Resources/Chronos.icns $TMP/Chronos.iconset
cp $APP/Contents/Resources/Chronos.icns $HELFER/Contents/Resources/Chronos.icns
rm -rf $TMP

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
  IDENT=$NAME
else
  IDENT=-
  print -u2 "⚠︎ Zertifikat \"$NAME\" fehlt, signiere ad hoc. Freigaben gehen beim nächsten Build verloren."
  print -u2 "  Einmalig: scripts/zertifikat-erstellen.sh"
fi
# Innen nach aussen: erst die Aufnahme, dann die ganze App
# Hardened Runtime: Andere Programme können keinen eigenen Code in Chronos laden (Freigabe, Schlüsselbund)
codesign --force --options runtime --sign "$IDENT" --identifier ch.netwolk.chronos.aufnahme --timestamp=none $HELFER
codesign --force --options runtime --sign "$IDENT" --identifier ch.netwolk.chronos --timestamp=none $APP
codesign --verify --strict --deep $APP
print "Signiert mit: $IDENT"
codesign -d -r- $HELFER 2>&1 | sed -n 's/^designated => /Anforderung Aufnahme (bleibt gleich, solange das Zertifikat gleich bleibt): /p'
print "Gebaut: $APP ($VERSION, Build $BUILD)"

if [[ ${1:-} == --installieren ]]; then
  mkdir -p $HOME/Applications ${BINLINK:h}

  # Testwoche (Phase 1): Der alte LaunchAgent startet ~/Applications/Chronos.app/Contents/MacOS/chronos.
  # Auf APFS (ohne Gross-/Kleinschreibung) wäre das nach dem Ersetzen die UI. Darum entfernen.
  ALT=$HOME/Library/LaunchAgents/ch.netwolk.chronos.plist
  if [[ -f $ALT ]] || launchctl print $DOMAIN/ch.netwolk.chronos >/dev/null 2>&1; then
    print "Entferne den LaunchAgent der Testwoche (Daten bleiben) …"
    launchctl bootout $DOMAIN/ch.netwolk.chronos 2>/dev/null || true
    rm -f $ALT
  fi

  # Neue Aufnahme kurz anhalten, falls sie schon läuft (sie hält die Binärdatei offen)
  if launchctl print $DOMAIN/ch.netwolk.chronos.aufnahme >/dev/null 2>&1; then NEUSTART=1; else NEUSTART=0; fi
  (( NEUSTART )) && launchctl kill SIGTERM $DOMAIN/ch.netwolk.chronos.aufnahme 2>/dev/null || true
  # Umstieg: Bis 0.3.0 hiess die Kennung ch.christophkuendig.chronos. Diese Aufnahme ebenfalls sauber beenden.
  VORGAENGER=$DOMAIN/ch.christophkuendig.chronos.aufnahme
  if launchctl print $VORGAENGER >/dev/null 2>&1; then UMSTIEG=1; else UMSTIEG=0; fi
  (( UMSTIEG )) && launchctl kill SIGTERM $VORGAENGER 2>/dev/null || true
  # Warten, bis jede Aufnahme sauber beendet ist (Segmente, OCR-Schlange), höchstens 30 s
  for i in {1..30}; do pgrep -qf "chronos aufnahme" || break; sleep 1; done
  (( UMSTIEG )) && launchctl bootout $VORGAENGER 2>/dev/null || true
  pkill -f "Chronos.app/Contents/MacOS/Chronos" 2>/dev/null || true

  rm -rf $ZIEL
  cp -R $APP $ZIEL
  ln -sf $ZIEL/Contents/Helpers/ChronosAufnahme.app/Contents/MacOS/chronos $BINLINK
  print "Installiert: $ZIEL"
  print "CLI:         $BINLINK$([[ :$PATH: == *:${BINLINK:h}:* ]] || print -n "  (⚠︎ ${BINLINK:h} ist nicht im PATH)")"
  if (( NEUSTART )); then
    # Neu anmelden statt nur neu starten: macOS hat die Signatur des alten Builds hinterlegt
    $ZIEL/Contents/MacOS/Chronos --neu-anmelden || print -u2 "⚠︎ Bitte in Chronos › Einstellungen › Allgemein den Start bei der Anmeldung aus- und wieder einschalten."
    for i in {1..15}; do pgrep -qf "chronos aufnahme" && break; sleep 1; done
    if pgrep -qf "chronos aufnahme"; then print "Aufnahme läuft."; else print -u2 "⚠︎ Die Aufnahme läuft nicht."; fi
    open $ZIEL
  else
    print "Starte Chronos mit der Einrichtung (Bei der Anmeldung starten, Freigabe Bildschirmaufnahme) …"
    open $ZIEL --args --einrichtung
  fi
fi
