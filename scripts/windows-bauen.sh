#!/bin/zsh
# windows-bauen.sh – baut und testet das Windows-Setup auf GitHub Actions und legt es nach build/Chronos-Setup-<Version>.exe
# Kontext: Entwicklung, Benutzerkontext. Braucht `gh`, angemeldet. Baut den Stand von main auf GitHub, also vorher pushen.
# Inno Setup und WPF laufen nur auf Windows, darum nicht auf dem Mac. Ein Lauf dauert 5 bis 10 Minuten und kostet Actions-Minuten.
set -euo pipefail
cd "${0:A:h}/.."
stand=$(git rev-parse origin/main)
[[ $(git rev-parse HEAD) == "$stand" && -z $(git status --porcelain) ]] || print -u2 "Achtung: Gebaut wird origin/main, nicht der lokale Stand."
vorher=$(gh run list --workflow windows.yml -L 1 --json databaseId -q '.[0].databaseId // 0')
gh workflow run windows.yml --ref main
id=$vorher
for _ in {1..30}; do
    sleep 2
    id=$(gh run list --workflow windows.yml -L 1 --json databaseId -q '.[0].databaseId // 0')
    [[ $id != "$vorher" ]] && break
done
[[ $id != "$vorher" ]] || { print -u2 "Der Lauf ist nicht gestartet."; exit 1; }
print "Lauf $id"
# Nicht `gh run watch`: Das gibt beim ersten Verbindungsabbruch auf, obwohl der Lauf weitergeht
ergebnis=
for _ in {1..160}; do
    ergebnis=$(gh run view "$id" --json status,conclusion -q 'select(.status == "completed").conclusion' 2>/dev/null || true)
    [[ -n $ergebnis ]] && break
    sleep 15
done
[[ $ergebnis == success ]] || { print -u2 "Gescheitert (${ergebnis:-keine Antwort}): gh run view $id --log-failed"; exit 1; }
gebaut=$(gh run view "$id" --json headSha -q .headSha)
mkdir -p build
rm -f build/Chronos-Setup-*(N)
gh run download "$id" -n setup -D build
cd build
# Den Commit braucht release.sh: Mac und Windows sollen aus demselben Stand kommen
for f in Chronos-Setup-*.exe; do shasum -a 256 "$f" | tee "$f.sha256"; print "$gebaut" > "$f.commit"; done
