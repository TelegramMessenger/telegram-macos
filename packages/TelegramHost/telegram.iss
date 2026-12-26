#define Program "Telegram.exe"
#define Links "org.telegram.LinkHandler"
#define Data "Telegram Desktop Loom"
#define SetupKey "Software\Telegram Desktop Loom\Setup"

[Setup]
AppId={{E33FB9D9-1BD1-41DA-84A1-2FBBD8555101}
AppName=Telegram
AppVersion={#Version}
AppVerName=Telegram {#Version}
AppPublisher=Telegram FZ-LLC
AppCopyright=Telegram FZ-LLC 2014-{#GetDateTimeString('yyyy', '', '')}
AppPublisherURL=https://telegram.org
VersionInfoVersion={#Version}
DefaultDirName={autopf}\Telegram
DefaultGroupName=Telegram
AllowNoIcons=yes
PrivilegesRequired=lowest
ArchitecturesAllowed={#Architecture}
ArchitecturesInstallIn64BitMode={#Architecture}
MinVersion=10.0.17763
OutputDir={#Folder}
OutputBaseFilename={#Name}
SetupIconFile={#Icon}
UninstallDisplayIcon={app}\{#Program}
UninstallDisplayName=Telegram
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
DisableDirPage=no
DisableProgramGroupPage=no
CloseApplications=force
RestartApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "de"; MessagesFile: "compiler:Languages\German.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"
Name: "nl"; MessagesFile: "compiler:Languages\Dutch.isl"
Name: "pl"; MessagesFile: "compiler:Languages\Polish.isl"
Name: "ptbr"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "tr"; MessagesFile: "compiler:Languages\Turkish.isl"
Name: "uk"; MessagesFile: "compiler:Languages\Ukrainian.isl"

[CustomMessages]
OtherFiles=%1 holds other files. Choose an empty folder.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Registry]
Root: HKCU; Subkey: "{#SetupKey}"; ValueType: string; ValueName: "Folder"; ValueData: "{app}"; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKCU; Subkey: "{#SetupKey}"; ValueType: string; ValueName: "Accounts"; ValueData: "{app}"; Flags: uninsdeletevalue uninsdeletekeyifempty; Check: NoAccounts

[InstallDelete]
Type: filesandordirs; Name: "{app}\.telegram-update"

[Files]
Source: "{#Package}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Telegram"; Filename: "{app}\{#Program}"
Name: "{group}\{cm:UninstallProgram,Telegram}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Telegram"; Filename: "{app}\{#Program}"; Tasks: desktopicon

[Run]
Filename: "{sys}\icacls.exe"; Parameters: """{app}"" /grant *S-1-15-2-1:(OI)(CI)(RX) /q"; Flags: runhidden
Filename: "{app}\{#Program}"; Description: "{cm:LaunchProgram,Telegram}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: filesandordirs; Name: "{app}\.telegram-update"

[Code]
function NoAccounts: Boolean;
begin
  Result := not DirExists(ExpandConstant('{localappdata}\{#Data}'));
end;

function Owns(Name: String): Boolean;
var
  Folder: String;
begin
  Result := RegQueryStringValue(HKCU, '{#SetupKey}', Name, Folder)
    and (CompareText(Folder, ExpandConstant('{app}')) = 0);
end;

function HoldsOtherFiles(Folder: String): Boolean;
var
  Entry: TFindRec;
begin
  Result := False;
  if Owns('Folder') or not FindFirst(Folder + '\*', Entry) then
    Exit;
  repeat
    Result := (Entry.Name <> '.') and (Entry.Name <> '..') and (Entry.Name <> '.telegram-update') and not WildcardMatch(Lowercase(Entry.Name), 'unins???.*');
  until Result or not FindNext(Entry);
  FindClose(Entry);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  if HoldsOtherFiles(ExpandConstant('{app}')) then
    Result := FmtMessage(CustomMessage('OtherFiles'), [ExpandConstant('{app}')]);
end;

function OpensThisCopy(Name: String): Boolean;
var
  Command: String;
begin
  Result := RegQueryStringValue(HKCU, 'Software\Classes\' + Name + '\shell\open\command', '', Command)
    and (Pos(Lowercase('"' + ExpandConstant('{app}\{#Program}') + '"'), Lowercase(Command)) = 1);
end;

function SendsToThisCopy(Shortcut: String): Boolean;
var
  Shell: Variant;
begin
  Result := False;
  if FileExists(Shortcut) then
    try
      Shell := CreateOleObject('WScript.Shell');
      Result := CompareText(Shell.CreateShortcut(Shortcut).WorkingDirectory, ExpandConstant('{app}')) = 0;
    except
      Log(GetExceptionMessage);
    end;
end;

function IsRunning: Boolean;
var
  Attempt: Integer;
  Stream: TFileStream;
begin
  Result := FileExists(ExpandConstant('{app}\{#Program}'));
  for Attempt := 1 to 10 do
    if Result then
      try
        Stream := TFileStream.Create(ExpandConstant('{app}\{#Program}'), fmOpenReadWrite or fmShareExclusive);
        Stream.Free;
        Result := False;
      except
        Sleep(200);
      end;
end;

procedure WaitUntilClosed;
begin
  while IsRunning do
    if SuppressibleMsgBox(FmtMessage(SetupMessage(msgUninstallAppRunningError), ['Telegram']), mbError, MB_OKCANCEL, IDCANCEL) <> IDOK then
      Abort;
end;

procedure CurUninstallStepChanged(Step: TUninstallStep);
var
  Code: Integer;
  Folder: String;
begin
  if Step = usAppMutexCheck then
    WaitUntilClosed;
  if Step <> usUninstall then
    Exit;
  Folder := ExpandConstant('{localappdata}\{#Data}');
  if Owns('Folder') and Owns('Accounts') and FileExists(Folder + '\telegram.folder') then
    if not Exec(ExpandConstant('{app}\{#Program}'), '--remove-data --root "' + Folder + '"', '', SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
      Log('Telegram could not remove its data');
  Folder := ExpandConstant('{usersendto}\Telegram.lnk');
  if SendsToThisCopy(Folder) then
    DeleteFile(Folder);
  if OpensThisCopy('tg') then
    RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\tg');
  if OpensThisCopy('{#Links}.tg') then begin
    RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\{#Links}.tg');
    RegDeleteKeyIncludingSubkeys(HKCU, 'Software\{#Links}');
    RegDeleteValue(HKCU, 'Software\RegisteredApplications', 'Telegram');
  end;
end;
