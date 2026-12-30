#!/bin/zsh
# scripts/agent.sh – Aufnahme als LaunchAgent für die Testwoche (NUR Phase 1)
# Ab Phase 2 startet Chronos.app die Aufnahme selbst (SMAppService, Label ch.netwolk.chronos.aufnahme).
# Nach `scripts/bauen.sh --installieren` dieses Skript nicht mehr verwenden: Es zeigt auf
# Contents/MacOS/chronos, das auf APFS ohne Gross-/Kleinschreibung jetzt die UI wäre.
# Kontext: Benutzerkontext. LaunchAgent in ~/Library/LaunchAgents, läuft in deiner Sitzung, kein Root.
#
#   scripts/agent.sh installieren   Agent anlegen und starten (startet auch nach dem Anmelden)
#   scripts/agent.sh neustart       z. B. nach dem Freigeben der Berechtigungen
#   scripts/agent.sh stoppen        anhalten (bleibt installiert, startet beim nächsten Anmelden)
#   scripts/agent.sh entfernen      anhalten und Agent löschen (Daten bleiben)
#   scripts/agent.sh status
#
# Warum ein Agent und nicht das Terminal: Startest du `chronos aufnahme` im Terminal, gehört die
# Freigabe "Bildschirmaufnahme" dem Terminal. Über launchd gestartet, ist Chronos.app selbst der
# verantwortliche Prozess und bekommt einen eigenen Eintrag in den Systemeinstellungen.

emulate -R zsh
setopt pipe_fail

LABEL=ch.netwolk.chronos
PLIST=$HOME/Library/LaunchAgents/$LABEL.plist
APPBIN=$HOME/Applications/Chronos.app/Contents/MacOS/chronos
LOGS=$HOME/Library/Logs/Chronos
DOMAIN=gui/$(id -u)

case ${1:-status} in
  installieren)
    [[ -x $APPBIN ]] || { print -u2 "Erst bauen: scripts/bauen.sh --installieren"; exit 1 }
    mkdir -p ${PLIST:h} $LOGS
    cat > $PLIST <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APPBIN</string><string>aufnahme</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>ProcessType</key><string>Background</string>
  <key>LowPriorityIO</key><true/>
  <key>StandardOutPath</key><string>$LOGS/aufnahme.log</string>
  <key>StandardErrorPath</key><string>$LOGS/aufnahme.log</string>
</dict>
</plist>
EOF
    launchctl bootout $DOMAIN/$LABEL 2>/dev/null
    launchctl bootstrap $DOMAIN $PLIST && print "Agent installiert und gestartet. Log: $LOGS/aufnahme.log"
    print "Freigabe prüfen: Systemeinstellungen > Datenschutz & Sicherheit > Bildschirm- & Systemaudioaufnahme:"
    print "                 \"Chronos\" bzw. \"chronos\" einschalten, danach: scripts/agent.sh neustart"
    ;;
  neustart) launchctl kickstart -k $DOMAIN/$LABEL && print "Neu gestartet." ;;
  stoppen)  launchctl bootout $DOMAIN/$LABEL && print "Gestoppt (startet beim nächsten Anmelden wieder)." ;;
  entfernen)
    launchctl bootout $DOMAIN/$LABEL 2>/dev/null
    rm -f $PLIST && print "Agent entfernt. Daten liegen weiter in ~/Library/Application Support/Chronos."
    ;;
  status)
    if launchctl print $DOMAIN/$LABEL >/dev/null 2>&1; then
      launchctl print $DOMAIN/$LABEL | grep -E "state =|pid =|last exit code" | sed 's/^\s*/  /'
    else
      print "Agent nicht geladen."
    fi
    ;;
  *) print -u2 "Unbekannt: $1 (installieren | neustart | stoppen | entfernen | status)"; exit 2 ;;
esac
