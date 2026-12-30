#!/bin/zsh
# scripts/release.sh – baut Chronos und veröffentlicht die Version als Release auf GitHub
# Kontext: Benutzerkontext, kein sudo. Zum Veröffentlichen braucht es `gh` (angemeldet).
#
#   scripts/release.sh                    Probelauf: testen, bauen, packen, Text zeigen. Veröffentlicht nichts.
#   scripts/release.sh --veroeffentlichen dasselbe, danach Tag und Release auf GitHub anlegen
#
# Neue Version: Datei VERSION ändern, committen, pushen, scripts/windows-bauen.sh, dann dieses Skript.
# Ergebnis in build/release/: Chronos-<Version>.zip und Chronos-Setup-<Version>.exe, je mit .sha256, das Setup zusätzlich
# mit .sig (eigener Schlüssel, scripts/update-schluessel-erstellen.sh), und Text des Releases.
# Beide Dateien gehören in jeden Release: Mac und Windows suchen ihr Update im neuesten.
# Dazu kommen beide nochmals als Chronos.zip und Chronos-Setup.exe (je mit .sha256). Die Namen bleiben gleich, damit gelten immer:
#   https://github.com/netwolkch/chronos/releases/latest/download/Chronos.zip
#   https://github.com/netwolkch/chronos/releases/latest/download/Chronos-Setup.exe
#
# Die App ist nicht notarisiert (kein Entwicklerkonto). Der Text des Releases erklärt den ersten Start.

emulate -R zsh
setopt err_exit pipe_fail

ROOT=${0:A:h:h}
APP=$ROOT/build/Chronos.app
AUS=$ROOT/build/release
cd $ROOT

fehler() { print -u2 "✘ $1"; exit 1 }

case ${1:-} in
  "") ECHT=0 ;;
  --veroeffentlichen) ECHT=1 ;;
  *) sed -n '2,12p' $0; exit 2 ;;
esac

VERSION=$(<VERSION)
[[ $VERSION =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || fehler "VERSION muss die Form 1.2.3 haben, ist: $VERSION"
TAG=v$VERSION
COMMIT=$(git rev-parse HEAD)

# Beim Probelauf nur melden, beim Veröffentlichen abbrechen
hindernis() { (( ECHT )) && fehler $1; HINDERNISSE+=("$1") }
HINDERNISSE=()
command -v gh >/dev/null || fehler "gh fehlt (GitHub CLI)."
git fetch --quiet --tags origin || fehler "GitHub nicht erreichbar."
[[ -z $(git status --porcelain) ]] || hindernis "Es gibt nicht committete Änderungen."
[[ $(git branch --show-current) == main ]] || hindernis "Nicht auf main."
[[ $COMMIT == $(git rev-parse origin/main) ]] || hindernis "main und origin/main sind nicht gleich (pushen oder holen)."
git rev-parse -q --verify refs/tags/$TAG >/dev/null && hindernis "$TAG gibt es schon. Neue Nummer in VERSION setzen."
security find-identity -v -p codesigning | grep -q "\"${CHRONOS_ZERTIFIKAT:-Chronos Lokal}\"" \
  || hindernis "Signier-Zertifikat fehlt (scripts/zertifikat-erstellen.sh)."

SIGNATUR_DIENST="Chronos Update-Signatur"
SCHLUESSEL_CS=$ROOT/windows/Chronos.Kern/UpdateSchluessel.cs
grep -q "BEGIN PUBLIC KEY" $SCHLUESSEL_CS || hindernis "Kein Update-Schlüssel eingebaut (scripts/update-schluessel-erstellen.sh)."
security find-generic-password -s $SIGNATUR_DIENST -a chronos >/dev/null 2>&1 \
  || hindernis "Update-Schlüssel fehlt im Schlüsselbund (scripts/update-schluessel-erstellen.sh)."

SETUP=$ROOT/build/Chronos-Setup-$VERSION.exe
if [[ ! -f $SETUP ]]; then hindernis "Windows-Setup fehlt (scripts/windows-bauen.sh)."
elif [[ $(cat $SETUP.commit 2>/dev/null) != $COMMIT ]]; then hindernis "Windows-Setup stammt aus einem anderen Commit (scripts/windows-bauen.sh)."
fi

print "Teste …"
LOG=$(mktemp)
swift test >$LOG 2>&1 || { tail -30 $LOG >&2; rm -f $LOG; fehler "Tests fehlgeschlagen." }
tail -1 $LOG; rm -f $LOG

scripts/bauen.sh

print "Packe …"
rm -rf $AUS
mkdir -p $AUS
ZIP=$AUS/Chronos-$VERSION.zip
ditto -c -k --keepParent $APP $ZIP   # ditto erhält Signatur und Rechte
(cd $AUS && shasum -a 256 ${ZIP:t} > ${ZIP:t}.sha256)

# Gleiche Dateien unter festem Namen, für die immer gleichen Links. Die Updates in der App nehmen weiter die mit Version.
fester_name() {
  cp $1 $AUS/$2
  (cd $AUS && shasum -a 256 $2 > $2.sha256)
  DATEIEN+=($AUS/$2 $AUS/$2.sha256)
}

DATEIEN=($ZIP $ZIP.sha256)
fester_name $ZIP Chronos.zip
if [[ -f $SETUP ]]; then
  (cd ${SETUP:h} && shasum -a 256 -c ${SETUP:t}.sha256) || fehler "Prüfsumme des Windows-Setups stimmt nicht."
  cp $SETUP $SETUP.sha256 $AUS/
  DATEIEN+=($AUS/${SETUP:t} $AUS/${SETUP:t}.sha256)
  fester_name $SETUP Chronos-Setup.exe
fi

# Gegenprobe: entpacken, Signatur und Version prüfen
PROBE=$(mktemp -d)
trap 'rm -rf -- "$PROBE"' EXIT

# Windows-Setup signieren: Version und Prüfsumme, im selben Text wie UpdateDienst.Signiert (Update.cs).
# Der private Schlüssel liegt nur kurz in einer Datei mit Rechten 0600 im Probeordner, der am Schluss gelöscht wird.
if [[ -f $AUS/${SETUP:t} ]] && security find-generic-password -s $SIGNATUR_DIENST -a chronos >/dev/null 2>&1; then
  ( umask 077
    { print -- "-----BEGIN PRIVATE KEY-----"
      security find-generic-password -s $SIGNATUR_DIENST -a chronos -w | fold -w 64
      print -- "-----END PRIVATE KEY-----" } > $PROBE/schluessel.pem )
  SUMME=$(cut -d' ' -f1 $SETUP.sha256)
  printf 'chronos-windows-setup\n%s\n%s\n' $VERSION $SUMME > $PROBE/signiert.txt
  openssl dgst -sha256 -sign $PROBE/schluessel.pem -out $AUS/${SETUP:t}.sig $PROBE/signiert.txt
  rm -f $PROBE/schluessel.pem
  # Gegenprobe mit dem öffentlichen Schlüssel, der im Setup steckt
  sed -n '/BEGIN PUBLIC KEY/,/END PUBLIC KEY/p' $SCHLUESSEL_CS > $PROBE/oeffentlich.pem
  openssl dgst -sha256 -verify $PROBE/oeffentlich.pem -signature $AUS/${SETUP:t}.sig $PROBE/signiert.txt >/dev/null \
    || fehler "Signatur des Windows-Setups passt nicht zum Schlüssel in UpdateSchluessel.cs."
  DATEIEN+=($AUS/${SETUP:t}.sig)
fi
ditto -x -k $ZIP $PROBE
codesign --verify --strict --deep $PROBE/Chronos.app || fehler "Signatur im ZIP ungültig."
GEPACKT=$($PROBE/Chronos.app/Contents/Helpers/ChronosAufnahme.app/Contents/MacOS/chronos version)
[[ $GEPACKT == $VERSION ]] || fehler "Version im ZIP ist $GEPACKT statt $VERSION."

# Text: Änderungen seit dem letzten Release, danach die Installation
VORHER=$(git describe --tags --abbrev=0 --match 'v*' --exclude $TAG 2>/dev/null || true)
{
  print "## Änderungen${VORHER:+ seit $VORHER}\n"
  git log --no-merges --format='- %s' ${VORHER:+$VORHER..}HEAD
  cat <<TEXT

## Mac

Braucht macOS 26 oder neuer und Apple Silicon. Die App ist nicht von Apple notarisiert, darum blockiert macOS den ersten Start.

1. \`${ZIP:t}\` laden, entpacken und \`Chronos.app\` in den Ordner „Programme“ verschieben.
2. Chronos öffnen und die Meldung schliessen.
3. Systemeinstellungen › Datenschutz & Sicherheit, ganz unten: „Dennoch öffnen“.
4. Der Einrichtung in Chronos folgen (Anmeldestart, Bildschirmaufnahme, Mitteilungen).

**Update von einer älteren Version:** Zuerst in Chronos unter Einstellungen › Allgemein „Chronos bei der Anmeldung starten“ ausschalten und die Menüleiste beenden. Dann \`Chronos.app\` ersetzen, öffnen und den Anmeldestart wieder einschalten. Die Aufnahmen bleiben erhalten. Bequemer geht es direkt unter Einstellungen › Allgemein › Updates.

**Fester Link:** \`Chronos.zip\` ist dieselbe Datei unter festem Namen, immer die neueste: https://github.com/netwolkch/chronos/releases/latest/download/Chronos.zip

## Windows

Braucht Windows 11 auf Intel oder AMD. Das Setup hat keine Authenticode-Signatur, SmartScreen kann warnen. Das Update in der App prüft die eigene Signatur (\`${SETUP:t}.sig\`).

- **Eine Person:** \`${SETUP:t}\` starten und nur für sich installieren, ohne Administratorrechte.
- **Ganzes Gerät, unbeaufsichtigt:** als SYSTEM oder Administrator mit \`/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /ALLUSERS\`
- **Update:** dasselbe Setup in der neuen Version. Die Aufnahmen bleiben erhalten.
- **Für Skripte:** \`Chronos-Setup.exe\` ist dieselbe Datei unter festem Namen, immer die neueste: https://github.com/netwolkch/chronos/releases/latest/download/Chronos-Setup.exe

## SHA-256

- \`${ZIP:t}\`: \`$(cut -d' ' -f1 $ZIP.sha256)\`
- \`${SETUP:t}\`: \`$(cut -d' ' -f1 $SETUP.sha256 2>/dev/null)\`
TEXT
} > $AUS/text.md

print "\nFertig gepackt: $ZIP ($(du -h $ZIP | cut -f1 | tr -d ' '))"
if (( ! ECHT )); then
  print "\n--- Text des Releases ($TAG) ---"; cat $AUS/text.md
  print -- "--- Ende ---\n\nProbelauf, nichts veröffentlicht."
  (( $#HINDERNISSE )) && { print "Vor dem Veröffentlichen zu klären:"; print -rl -- "${(@)HINDERNISSE/#/  – }" }
  exit 0
fi

print "Veröffentliche $TAG …"
gh release create $TAG $DATEIEN --target $COMMIT --title "Chronos $VERSION" --notes-file $AUS/text.md
git fetch --quiet --tags origin
