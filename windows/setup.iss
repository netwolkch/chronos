; setup.iss - Setup fuer Chronos, fuer das ganze Geraet oder nur fuer eine Person (Inno Setup 6.3 oder neuer)
; Kontext: Entwicklung, gebaut auf GitHub Actions: ISCC.exe /DProgramme=<Ordner mit Chronos.exe> windows\setup.iss
;
;   Chronos-Setup-1.2.3.exe                                                          fragt: alle Benutzer oder nur ich
;   Chronos-Setup-1.2.3.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /ALLUSERS       ganzes Geraet, als SYSTEM oder Administrator
;   Chronos-Setup-1.2.3.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CURRENTUSER    nur diese Person, ohne Administratorrechte
;   /LOG="Datei" schreibt ein Protokoll, /STARTEN=0 startet Chronos danach nicht. Exitcode 0 = ok.
;   Aktualisieren = dasselbe nochmals mit der neuen Version.
; Entfernen: unins000.exe /VERYSILENT im Programmordner. Die Aufnahmen bleiben immer.

#define Version Trim(FileRead(FileOpen(SourcePath + "..\VERSION")))
#define Id "8E93942E-CAEE-4F4B-92EB-3DCC2F7C6E3E}"

[Setup]
AppId={{{#Id}
AppName=Chronos
AppVersion={#Version}
AppVerName=Chronos {#Version}
AppPublisher=netwolk
VersionInfoVersion={#Version}
DefaultDirName={autopf}\Chronos
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
; Nur Intel und AMD, ab Windows 11
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0.22000
; Chronos beendet sich selbst, siehe PrepareToInstall. Der Restart Manager reicht nicht in andere Sitzungen
CloseApplications=no
RestartApplications=no
SetupIconFile=chronos.ico
UninstallDisplayIcon={app}\Chronos.exe
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
OutputDir=..\build
OutputBaseFilename=Chronos-Setup-{#Version}

[Languages]
Name: "de"; MessagesFile: "compiler:Languages\German.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
de.AlsSystem=Als SYSTEM geht nur die Installation für das ganze Gerät: Bitte /ALLUSERS angeben.
en.AlsSystem=As SYSTEM only an installation for the whole device is possible: please pass /ALLUSERS.
de.SchonDa=Chronos ist auf diesem Gerät schon für alle Benutzer installiert.
en.SchonDa=Chronos is already installed for all users on this device.
de.Beenden=Chronos liess sich nicht beenden. Bitte abmelden, wieder anmelden und nochmals versuchen.
en.Beenden=Chronos could not be stopped. Please sign out, sign in again and retry.

[Files]
Source: "{#Programme}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
Source: "..\LICENSE"; DestDir: "{app}\Lizenzen"; DestName: "LICENSE.txt"; Flags: ignoreversion
Source: "..\NOTICE"; DestDir: "{app}\Lizenzen"; DestName: "NOTICE.txt"; Flags: ignoreversion
Source: "..\THIRD-PARTY-NOTICES.md"; DestDir: "{app}\Lizenzen"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\Chronos"; Filename: "{app}\Chronos.exe"

[Registry]
; Bei jedem Benutzer des Geraets starten. Die App entscheidet selbst, ob sie laeuft (--anmeldung)
Root: HKLM; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "Chronos"; ValueData: """{app}\Chronos.exe"" --anmeldung"; Flags: uninsdeletevalue; Check: IsAdminInstallMode

[Run]
Filename: "{app}\ChronosAufnahme.exe"; Parameters: "starten"; Flags: runhidden; Check: Starten and IstSystem
Filename: "{app}\Chronos.exe"; Parameters: "--hintergrund"; Flags: nowait runasoriginaluser; Check: Starten and not IstSystem

[UninstallRun]
Filename: "{app}\ChronosAufnahme.exe"; Parameters: "beenden --alle"; Flags: runhidden; RunOnceId: "Beenden"
; Autostart, API-Schluessel und Token liegen beim Benutzer. Bei einer Installation fuer das Geraet bleiben sie zurueck und schaden nicht
Filename: "{app}\ChronosAufnahme.exe"; Parameters: "bereinigen"; Flags: runhidden; RunOnceId: "Bereinigen"; Check: not IsAdminInstallMode

[Code]
var
  Beendet, Fertig: Boolean;

function IstSystem: Boolean;
begin
  Result := (Pos('systemprofile', Lowercase(GetEnv('USERPROFILE'))) > 0) or (CompareText(GetUserNameString, 'SYSTEM') = 0);
end;

function Starten: Boolean;
begin
  Result := ExpandConstant('{param:STARTEN|1}') <> '0';
end;

procedure Hinweis(Text: String);
begin
  Log(Text);
  SuppressibleMsgBox(Text, mbError, MB_OK, IDOK);
end;

function InitializeSetup: Boolean;
begin
  Result := True;
  if IsAdminInstallMode then exit;
  if IstSystem then
  begin
    { Sonst laege Chronos im Profil von SYSTEM, wo es niemand findet }
    Hinweis(CustomMessage('AlsSystem'));
    Result := False;
  end
  else if RegKeyExists(HKLM64, 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{' + '{#Id}' + '_is1') then
  begin
    Hinweis(CustomMessage('SchonDa'));
    Result := False;
  end;
end;

procedure WiederStarten;
var
  Code: Integer;
begin
  if IstSystem then
    Exec(ExpandConstant('{app}\ChronosAufnahme.exe'), 'starten', '', SW_HIDE, ewWaitUntilTerminated, Code)
  else
    ExecAsOriginalUser(ExpandConstant('{app}\Chronos.exe'), '--hintergrund', '', SW_SHOWNORMAL, ewNoWait, Code);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code: Integer;
  Alt: String;
begin
  Result := '';
  Alt := ExpandConstant('{app}\ChronosAufnahme.exe');
  if not FileExists(Alt) then exit;
  Beendet := True;
  if not Exec(Alt, 'beenden --alle', '', SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
    Result := CustomMessage('Beenden');
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then Fertig := True;
end;

procedure DeinitializeSetup;
begin
  { Abgebrochen, nachdem Chronos beendet wurde: Was vorher lief, soll wieder laufen }
  if Beendet and not Fertig and Starten then WiederStarten;
end;
