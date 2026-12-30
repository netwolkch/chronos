<#
test-setup.ps1 - Prueft das Setup: pro Person, als SYSTEM fuer das ganze Geraet, Aktualisieren im laufenden Betrieb, Entfernen
Kontext: NUR GitHub Actions oder ein Wegwerf-Geraet, mit Administratorrechten und angemeldetem Benutzer. Loescht %LOCALAPPDATA%\Chronos.
Exitcode: 0 = ok, 1 = Fehler. Nur ASCII (PowerShell 5.1).
#>
param([Parameter(Mandatory)][string]$Setup)
$ErrorActionPreference = 'Stop'
$script:fehler = 0
$person = "$env:LOCALAPPDATA\Programs\Chronos"; $geraet = "$env:ProgramFiles\Chronos"; $daten = "$env:LOCALAPPDATA\Chronos"
$still = '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'
$run = 'Software\Microsoft\Windows\CurrentVersion\Run'
$log = Join-Path $env:PUBLIC 'chronos-setup.log'

function Pruefe($was, $ok) { if ($ok) { Write-Host "ok     - $was" } else { Write-Host "FEHLER - $was"; $script:fehler++ } }
function Starte($datei, $argumente) {
    $p = Start-Process $datei $argumente -PassThru
    $null = $p.Handle   # sonst fehlt der Exitcode in PowerShell 5.1
    if (-not $p.WaitForExit(240000)) { $p.Kill(); return 'haengt' }
    $p.ExitCode
}
function AlsSystem($datei, $argumente) {
    $a = New-ScheduledTaskAction -Execute $datei -Argument $argumente
    Register-ScheduledTask 'ChronosTest' -Action $a -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
    Start-ScheduledTask 'ChronosTest'
    $ende = (Get-Date).AddSeconds(240)
    do { Start-Sleep 1; $i = Get-ScheduledTaskInfo 'ChronosTest'; $s = (Get-ScheduledTask 'ChronosTest').State } while (((Get-Date) -lt $ende) -and ($s -eq 'Running' -or $i.LastTaskResult -eq 267011))
    Unregister-ScheduledTask 'ChronosTest' -Confirm:$false
    $i.LastTaskResult
}
function Warte([scriptblock]$bis, $sekunden = 40) {
    $ende = (Get-Date).AddSeconds($sekunden)
    while ((Get-Date) -lt $ende) { if (& $bis) { return $true }; Start-Sleep -Milliseconds 500 }
    $false
}
function Prozess($name, $ordner) { @(Get-Process $name -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$ordner\*" }) }
function Besitzer($p) { (Invoke-CimMethod -InputObject (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)") -MethodName GetOwner).User }
function Zustimmen { New-Item -ItemType Directory -Force $daten | Out-Null; Set-Content "$daten\oberflaeche.json" '{"zugestimmt":true,"aufnahmeAn":true}' }
function AufnahmeLaeuft($ordner) { (Prozess 'ChronosAufnahme' $ordner).Count -eq 1 -and (Test-Path "$daten\aufnahme.log") -and (Get-Content "$daten\aufnahme.log" -Tail 5 -Encoding UTF8) -match 'Zustand|Bildschirm|Aufnahme l' }

try {
    Write-Host "Sitzung $((Get-Process -Id $PID).SessionId), Benutzer $env:USERNAME"
    Write-Host '--- Nur diese Person'
    Zustimmen
    Pruefe 'Setup pro Person' ((Starte $Setup ($still + '/CURRENTUSER')) -eq 0)
    Pruefe 'Dateien im Benutzerordner' (Test-Path "$person\Chronos.exe")
    Pruefe 'Eintrag im Startmenue' (Test-Path "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Chronos.lnk")
    Pruefe 'Nimmt auf' (Warte { AufnahmeLaeuft $person })
    $alt = (Prozess 'Chronos' $person).Id
    Pruefe 'Aktualisieren im laufenden Betrieb' ((Starte $Setup ($still + '/CURRENTUSER')) -eq 0)
    Pruefe 'Video sauber abgeschlossen' ((Get-Content "$daten\aufnahme.log" -Raw -Encoding UTF8) -match 'Aufnahme beendet')
    Pruefe 'Neue Instanz nimmt auf' (Warte { (Prozess 'Chronos' $person).Count -eq 1 -and (Prozess 'Chronos' $person).Id -ne $alt -and (AufnahmeLaeuft $person) })
    Set-ItemProperty "HKCU:\$run" 'Chronos' 'test'
    & cmdkey.exe /generic:ch.netwolk.chronos.ki:test /user:test /pass:test | Out-Null

    Write-Host '--- Als SYSTEM'
    Pruefe 'Ohne /ALLUSERS abgelehnt' ((AlsSystem $Setup "$still") -ne 0)
    Pruefe 'Setup fuer das Geraet' ((AlsSystem $Setup "$still /ALLUSERS /LOG=$log") -eq 0)
    Pruefe 'Dateien in Program Files' (Test-Path "$geraet\Chronos.exe")
    Pruefe 'Autostart fuer alle' ((Get-ItemProperty "HKLM:\$run").Chronos -like '*Program Files\Chronos\Chronos.exe" --anmeldung')

    Write-Host '--- Installation pro Person entfernen, Geraet bleibt'
    Pruefe 'Entfernt' ((Starte "$person\unins000.exe" $still) -eq 0 -and (Warte { -not (Test-Path "$person\Chronos.exe") }))
    Pruefe 'Laeuft nicht mehr' ((Prozess 'Chronos*' $person).Count -eq 0)
    Pruefe 'Autostart der Person weg' (-not (Get-ItemProperty "HKCU:\$run").Chronos)
    Pruefe 'Schluessel weg' (-not ((& cmdkey.exe /list) -match 'chronos'))
    Pruefe 'Aufnahmen bleiben' (Test-Path "$daten\aufnahme.log")
    Pruefe 'Pro Person abgelehnt, solange das Geraet eine hat' ((Starte $Setup ($still + '/CURRENTUSER')) -ne 0)

    Write-Host '--- Aktualisieren als SYSTEM im laufenden Betrieb'
    Pruefe 'Aktualisiert, wenn nichts laeuft' ((AlsSystem $Setup "$still /ALLUSERS /LOG=$log") -eq 0)
    Pruefe 'Nimmt beim Benutzer auf' (Warte { AufnahmeLaeuft $geraet })
    $p = (Prozess 'Chronos' $geraet)[0]; $a = (Prozess 'ChronosAufnahme' $geraet)[0]
    Pruefe 'Laeuft als Benutzer, nicht als SYSTEM' ($p -and $a -and (Besitzer $p) -eq $env:USERNAME -and (Besitzer $a) -eq $env:USERNAME)
    $vorher = @(Select-String 'Aufnahme beendet' "$daten\aufnahme.log" -Encoding UTF8).Count
    Pruefe 'Aktualisiert' ((AlsSystem $Setup "$still /ALLUSERS /LOG=$log") -eq 0)
    Pruefe 'Video sauber abgeschlossen' (@(Select-String 'Aufnahme beendet' "$daten\aufnahme.log" -Encoding UTF8).Count -eq $vorher + 1)
    Pruefe 'Neue Instanz nimmt auf' (Warte { (Prozess 'Chronos' $geraet).Count -eq 1 -and (Prozess 'Chronos' $geraet)[0].Id -ne $p.Id -and (AufnahmeLaeuft $geraet) })

    Write-Host '--- Als SYSTEM entfernen'
    Pruefe 'Entfernt' ((AlsSystem "$geraet\unins000.exe" "$still") -eq 0 -and (Warte { -not (Test-Path "$geraet\Chronos.exe") }))
    Pruefe 'Laeuft nicht mehr' ((Prozess 'Chronos*' $geraet).Count -eq 0)
    Pruefe 'Autostart weg' (-not (Get-ItemProperty "HKLM:\$run").Chronos)
}
catch { Write-Host "FEHLER - $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"; $script:fehler++ }
finally {
    if ($script:fehler) {
        foreach ($l in $log, "$daten\aufnahme.log", "$daten\oberflaeche.log") { if (Test-Path $l) { Write-Host "=== $l"; Get-Content $l -Tail 60 -Encoding UTF8 } }
        Get-Process Chronos* | Format-Table Id, SessionId, Path | Out-String | Write-Host
    }
    Get-Process Chronos, ChronosAufnahme -ErrorAction SilentlyContinue | Stop-Process -Force
    if (Test-Path $daten) { Start-Sleep 1; Remove-Item $daten -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($script:fehler) { Write-Host "$($script:fehler) Fehler"; exit 1 } else { Write-Host 'BESTANDEN'; exit 0 }
