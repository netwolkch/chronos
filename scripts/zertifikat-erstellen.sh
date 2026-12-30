#!/bin/zsh
# scripts/zertifikat-erstellen.sh – einmalig: lokales Code-Signing-Zertifikat "Chronos Lokal"
# Kontext: Benutzerkontext, kein sudo. Schreibt nur in den Login-Schlüsselbund.
#
# Warum: macOS bindet die Freigabe "Bildschirmaufnahme" an die Signatur.
# Mit Ad-hoc-Signatur ändert sich diese bei jedem Build, macOS fragt dann jedes Mal neu.
# Mit einem festen Zertifikat bleibt die Signatur-Anforderung gleich: einmal freigeben genügt.
#
# Das Zertifikat ist selbst signiert und gilt nur auf diesem Mac. Kein Apple-Konto, kein Xcode nötig.
# macOS fragt beim Vertrauen-Setzen einmal nach deinem Anmeldepasswort (Dialog des Systems).

emulate -R zsh
setopt err_exit pipe_fail

NAME=${CHRONOS_ZERTIFIKAT:-"Chronos Lokal"}
KEYCHAIN=$HOME/Library/Keychains/login.keychain-db

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
  print "Zertifikat \"$NAME\" ist schon vorhanden und gültig. Nichts zu tun."
  exit 0
fi

ARBEIT=$(mktemp -d)
trap 'rm -rf -- "$ARBEIT"' EXIT
PASS=$(openssl rand -hex 16)

cat > $ARBEIT/cert.cnf <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
O = Chronos (lokal)
[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

print "1/3 Schlüssel und Zertifikat erzeugen (10 Jahre gültig) …"
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config $ARBEIT/cert.cnf \
  -keyout $ARBEIT/key.pem -out $ARBEIT/cert.pem 2>/dev/null
openssl pkcs12 -export -inkey $ARBEIT/key.pem -in $ARBEIT/cert.pem -name "$NAME" \
  -out $ARBEIT/id.p12 -passout pass:$PASS

print "2/3 In den Login-Schlüsselbund importieren (nur codesign darf den Schlüssel nutzen) …"
security import $ARBEIT/id.p12 -k $KEYCHAIN -P $PASS -T /usr/bin/codesign >/dev/null

print "3/3 Für Code-Signing vertrauen (nur für deinen Benutzer, macOS fragt nach dem Passwort) …"
security add-trusted-cert -r trustRoot -p codeSign -k $KEYCHAIN $ARBEIT/cert.pem

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
  print "Fertig: \"$NAME\" ist als Code-Signing-Identität verfügbar."
  print "Weiter mit: scripts/bauen.sh --installieren"
else
  print -u2 "Zertifikat importiert, aber nicht als gültig erkannt. In der Schlüsselbundverwaltung prüfen."
  exit 1
fi
