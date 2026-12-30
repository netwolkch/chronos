#!/bin/zsh
# scripts/update-schluessel-erstellen.sh – Schlüssel für die Signatur der Windows-Updates, einmal pro Release-Mac
# Kontext: Benutzerkontext, kein sudo. Version 1.0, 24.12.2026.
#
# - Legt einen ECDSA-Schlüssel (P-256) an. Der private Teil kommt in den Login-Schlüsselbund
#   (Eintrag „Chronos Update-Signatur“) und verlässt diesen Mac nie, auch nicht ins Repo.
# - Schreibt den öffentlichen Teil nach windows/Chronos.Kern/UpdateSchluessel.cs. Diese Datei committen,
#   danach baut scripts/windows-bauen.sh ein Setup, das nur noch so signierte Updates installiert.
# - scripts/release.sh signiert damit jedes Setup (Asset Chronos-Setup-<Version>.exe.sig).
#
# Ist der Schlüssel weg, kann kein Windows-Chronos mehr per Update aktualisiert werden: einmal von Hand neu installieren.
# Sicherung: Schlüsselbundverwaltung › „Chronos Update-Signatur“ exportieren oder das Passwort sicher ablegen.

emulate -R zsh
setopt err_exit pipe_fail

ROOT=${0:A:h:h}
DIENST="Chronos Update-Signatur"
ZIEL=$ROOT/windows/Chronos.Kern/UpdateSchluessel.cs

fehler() { print -u2 "✘ $1"; exit 1 }

if security find-generic-password -s $DIENST -a chronos >/dev/null 2>&1; then
  fehler "Im Schlüsselbund gibt es „$DIENST“ schon. Ein neuer Schlüssel würde alle installierten Windows-Versionen vom Update aussperren. Zuerst den alten Eintrag bewusst löschen."
fi

ARBEIT=$(mktemp -d)
trap 'rm -rf -- "$ARBEIT"' EXIT
umask 077

# PKCS#8 als DER, für den Schlüsselbund in einer Zeile Base64 (ein mehrzeiliges Passwort gibt security als Hex zurück)
openssl ecparam -name prime256v1 -genkey -noout -out $ARBEIT/ec.pem
openssl pkcs8 -topk8 -nocrypt -in $ARBEIT/ec.pem -outform DER -out $ARBEIT/privat.der
OEFFENTLICH=$(openssl pkey -in $ARBEIT/ec.pem -pubout)
[[ $OEFFENTLICH == "-----BEGIN PUBLIC KEY-----"* ]] || fehler "Öffentlichen Schlüssel nicht lesbar."

security add-generic-password -s $DIENST -a chronos -l $DIENST \
  -j "Privater Schlüssel für die Signatur der Windows-Updates von Chronos (scripts/release.sh)" \
  -w "$(base64 < $ARBEIT/privat.der | tr -d '\n')"

cat > $ZIEL <<CS
// UpdateSchluessel.cs – öffentlicher Schlüssel, mit dem jedes Windows-Update signiert sein muss
// Kontext: Benutzerkontext. Wird von scripts/update-schluessel-erstellen.sh geschrieben, nicht von Hand ändern.
// Der private Schlüssel liegt nur im Schlüsselbund des Release-Macs („Chronos Update-Signatur“), nie im Repo.
// Leer: Es ist noch kein Schlüssel erstellt, die App installiert dann kein Update.

namespace Chronos.Kern;

public static class UpdateSchluessel
{
    public const string Oeffentlich = """
$OEFFENTLICH
""";
}
CS

print "✔ Schlüssel im Schlüsselbund („$DIENST“), öffentlicher Teil in ${ZIEL#$ROOT/}."
print "  Jetzt: Datei committen und pushen, dann scripts/windows-bauen.sh und scripts/release.sh."
print "  Ältere Windows-Versionen prüfen nur die Prüfsumme und holen dieses Release noch normal. Ab dann gilt die Signatur."
