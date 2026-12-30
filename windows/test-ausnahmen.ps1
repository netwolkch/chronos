<#
test-ausnahmen.ps1 - Echter Test: nimmt Chronos geschuetzte Fenster wirklich nie auf?
Kontext: Entwicklung, Windows, Benutzerkontext mit sichtbarem Desktop (auch GitHub Actions). Eigener Datenordner, die echten Aufnahmen
bleiben unberuehrt. Laeuft Chronos schon, vorher beenden. Waehrend des Laufs das Geraet nicht benutzen.
Ein magentafarbenes Fenster mit "InPrivate" im Titel geht dauernd auf und zu und wandert, daneben steht ein gruenes normales Fenster.
In keinem Bild darf Magenta vorkommen. Gruen muss vorkommen, und in einigen Bildern auch die schwarze Flaeche des privaten Fensters,
mindestens einmal mit dem gruenen Fenster davor. Exitcode: 0 = ok, 1 = Fehler. Nur ASCII (PowerShell 5.1).
#>
param([Parameter(Mandatory)][string]$Programmordner, [int]$Sekunden = 90)
$ErrorActionPreference = 'Stop'
if (Get-Process Chronos, ChronosAufnahme -ErrorAction SilentlyContinue) { Write-Host 'Chronos laeuft schon, bitte zuerst beenden.'; exit 1 }
$ordner = Join-Path $env:TEMP "chronos-ausnahmen-$(Get-Random)"
New-Item -ItemType Directory $ordner | Out-Null
$env:CHRONOS_DIR = $ordner
Set-Content (Join-Path $ordner 'oberflaeche.json') '{"zugestimmt":true,"aufnahmeAn":true}'
Set-Content (Join-Path $ordner 'einstellungen.json') '{"intervallSekunden":1,"changeThreshold":0,"excludedWindowTitles":["InPrivate"]}'
$app = Join-Path $Programmordner 'Chronos.exe'
$cli = Join-Path $Programmordner 'ChronosAufnahme.exe'

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Name Animation -Namespace Test -MemberDefinition @'
[System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)] public struct Info { public int Groesse, An; }
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool SystemParametersInfo(int was, int wert, ref Info info, int art);
public static bool Setzen(int an) { var i = new Info { Groesse = 8, An = an }; return SystemParametersInfo(0x49, 8, ref i, 0); }
public static int Lesen() { var i = new Info { Groesse = 8 }; SystemParametersInfo(0x48, 8, ref i, 0); return i.An; }
'@
$animation = [Test.Animation]::Lesen()
[void][Test.Animation]::Setzen(1)   # Server haben sie meist aus

function Fenster($titel, $farbe, $x, $y, $b, $h) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $titel; $f.BackColor = $farbe; $f.StartPosition = 'Manual'
    $f.SetBounds($x, $y, $b, $h)
    $f.Show()
    $f
}
$gruen = [System.Drawing.Color]::FromArgb(0, 192, 0)
$magenta = [System.Drawing.Color]::FromArgb(255, 0, 255)
# Der App-Name im Titel macht es zum gewoehnlichen Fenster, siehe Ausnahmen.cs
$name = (Get-Process -Id $PID).MainModule.FileVersionInfo.FileDescription.Trim()
$normal = Fenster "Notizen - $name" $gruen 0 0 620 600
$text = New-Object System.Windows.Forms.Label
$text.SetBounds(20, 20, 560, 60); $text.Font = New-Object System.Drawing.Font('Segoe UI', 20)
$normal.Controls.Add($text)

$ok = $true
try {
    $p = Start-Process $app '--hintergrund' -PassThru
    $zufall = New-Object Random 7
    $privat = $null; $wechsel = 0
    $ende = (Get-Date).AddSeconds($Sekunden)
    while ((Get-Date) -lt $ende) {
        $text.Text = "Notiz Nummer $($zufall.Next(10000))"
        $x = $zufall.Next(0, 800); $y = $zufall.Next(0, 500)
        switch ($zufall.Next(6)) {
            0 { if ($privat) { $privat.Close(); $privat = $null } }
            1 { if ($privat) { $privat.WindowState = 'Minimized' } }
            2 { if ($privat) { $privat.WindowState = 'Normal' } }
            3 { if ($privat) { $privat.SetBounds($x, $y, 300, 250) } }
            4 { if ($privat) { $privat.WindowState = 'Maximized' } }
            5 { if (-not $privat) { $privat = Fenster 'Bank - InPrivate' $magenta $x $y 300 250 } }
        }
        $wechsel++
        # Meist liegt das normale Fenster vorne, sonst wuerde der Bildschirm nur ausgelassen
        if ($zufall.Next(4) -gt 0) { $normal.Activate(); $normal.BringToFront() }
        $weiter = (Get-Date).AddMilliseconds($zufall.Next(60, 2500))
        while ((Get-Date) -lt $weiter) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 5 }
    }
    if ($p.HasExited) { Write-Host 'FEHLER: Chronos.exe ist abgestuerzt'; $ok = $false }
    if (-not (Get-Process ChronosAufnahme -ErrorAction SilentlyContinue)) { Write-Host 'FEHLER: Die Aufnahme laeuft nicht'; $ok = $false }
    & $cli status
    & $cli fenster
    $b = Start-Process $cli 'beenden' -PassThru -Wait -WindowStyle Hidden
    if ($b.ExitCode -ne 0 -or (Get-Process Chronos, ChronosAufnahme -ErrorAction SilentlyContinue)) { Write-Host 'FEHLER: Beenden hat nicht geklappt'; $ok = $false }
    Write-Host "Wechsel: $wechsel"
    & $cli farbsuche FF00FF 00C000
    if ($LASTEXITCODE -ne 0) { $ok = $false }
}
finally {
    [void][Test.Animation]::Setzen($animation)
    foreach ($f in $privat, $normal) { if ($f) { $f.Close() } }
    foreach ($log in 'aufnahme.log', 'oberflaeche.log') { $l = Join-Path $ordner $log; if (Test-Path $l) { Write-Host "--- $log"; Get-Content $l -Tail 60 -Encoding UTF8 } }
    Get-Process Chronos, ChronosAufnahme -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$Programmordner*" } | Stop-Process -Force
}
if ($ok) { Write-Host 'BESTANDEN'; exit 0 } else { Write-Host 'NICHT BESTANDEN'; exit 1 }
