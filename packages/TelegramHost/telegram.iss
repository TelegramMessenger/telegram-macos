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


// The updater writes the confirmed package's relative file names here. Parse
// the entire array before deleting anything; it is not a list of wildcards.
function ManifestChar(Text: String; Index: Integer): Char;
begin
  Result := #0;
  if (Index > 0) and (Index <= Length(Text)) then
    Result := Text[Index];
end;

procedure SkipSpace(Text: String; var Index: Integer);
begin
  while (ManifestChar(Text, Index) = ' ') or (ManifestChar(Text, Index) = #9)
    or (ManifestChar(Text, Index) = #10) or (ManifestChar(Text, Index) = #13) do
    Index := Index + 1;
end;

function ReadHex(Text: String; var Index: Integer; var Value: Integer): Boolean;
var
  Digit, Count: Integer;
begin
  Result := False;
  Value := 0;
  for Count := 1 to 4 do begin
    Digit := Pos(Lowercase(ManifestChar(Text, Index)), '0123456789abcdef') - 1;
    if Digit < 0 then Exit;
    Value := Value * 16 + Digit;
    Index := Index + 1;
  end;
  Result := True;
end;

function ScalarString(Code: Integer): String;
var
  Bytes: AnsiString;
begin
  // Chr in the script engine truncates to a byte on some Inno 6 releases.
  // Construct UTF-8 explicitly and decode it instead.
  if Code < $80 then begin
    SetLength(Bytes, 1);
    Bytes[1] := Chr(Code);
  end else if Code < $800 then begin
    SetLength(Bytes, 2);
    Bytes[1] := Chr($C0 or (Code shr 6));
    Bytes[2] := Chr($80 or (Code and $3F));
  end else if Code < $10000 then begin
    SetLength(Bytes, 3);
    Bytes[1] := Chr($E0 or (Code shr 12));
    Bytes[2] := Chr($80 or ((Code shr 6) and $3F));
    Bytes[3] := Chr($80 or (Code and $3F));
  end else begin
    SetLength(Bytes, 4);
    Bytes[1] := Chr($F0 or (Code shr 18));
    Bytes[2] := Chr($80 or ((Code shr 12) and $3F));
    Bytes[3] := Chr($80 or ((Code shr 6) and $3F));
    Bytes[4] := Chr($80 or (Code and $3F));
  end;
  Result := Utf8Decode(Bytes);
end;

function ReadManifestString(Text: String; var Index: Integer; var Value: String): Boolean;
var
  C: Char;
  Code, Low: Integer;
begin
  Result := False;
  Value := '';
  if ManifestChar(Text, Index) <> '"' then Exit;
  Index := Index + 1;
  while Index <= Length(Text) do begin
    if Length(Value) > 32767 then Exit;
    C := ManifestChar(Text, Index);
    Index := Index + 1;
    if C = '"' then begin
      Result := True;
      Exit;
    end;
    if C = '\' then begin
      C := ManifestChar(Text, Index);
      Index := Index + 1;
      case C of
        '"', '\', '/': Value := Value + C;
        'b': Value := Value + #8;
        'f': Value := Value + #12;
        'n': Value := Value + #10;
        'r': Value := Value + #13;
        't': Value := Value + #9;
        'u': begin
          if not ReadHex(Text, Index, Code) then Exit;
          if (Code >= $D800) and (Code <= $DBFF) then begin
            if Copy(Text, Index, 2) <> '\u' then Exit;
            Index := Index + 2;
            if not ReadHex(Text, Index, Low) then Exit;
            if (Low < $DC00) or (Low > $DFFF) then Exit;
            Value := Value + ScalarString($10000 + (Code - $D800) * 1024 + Low - $DC00);
          end else begin
            if (Code >= $DC00) and (Code <= $DFFF) then Exit;
            Value := Value + ScalarString(Code);
          end;
        end;
      else
        Exit;
      end;
    end else begin
      if Ord(C) < 32 then Exit;
      Value := Value + C;
    end;
  end;
end;

function SafeComponent(Name: String): Boolean;
var
  I, Character: Integer;
  Device: String;
begin
  Result := False;
  if Name = '' then Exit;
  if (Name[Length(Name)] = '.') or (Name[Length(Name)] = ' ') then Exit;
  for I := 1 to Length(Name) do begin
    Character := Ord(Name[I]);
    if (Character < 32) or ((Character >= 127) and (Character <= 159)) then Exit;
    case Character of
      34, 42, 47, 58, 60, 62, 63, 92, 124: Exit;
    end;
  end;
  Device := Lowercase(Name);
  I := Pos('.', Device);
  if I > 0 then Device := Copy(Device, 1, I - 1);
  Device := Trim(Device);
  if (Device = 'con') or (Device = 'prn') or (Device = 'aux') or (Device = 'nul')
    or (Device = 'conin$') or (Device = 'conout$') then Exit;
  if Length(Device) = 4 then
    if (Copy(Device, 1, 3) = 'com') or (Copy(Device, 1, 3) = 'lpt') then
      if ((Ord(Device[4]) >= 48) and (Ord(Device[4]) <= 57)) or
        (Ord(Device[4]) = 185) or (Ord(Device[4]) = 178) or (Ord(Device[4]) = 179) then Exit;
  if WildcardMatch(Lowercase(Name), 'unins???.*') then Exit;
  Result := True;
end;

function SafeRelativeName(Name: String): Boolean;
var
  Part: String;
  Split: Integer;
begin
  Result := False;
  if Pos('.telegram-update', Lowercase(Name)) = 1 then Exit;
  repeat
    Split := Pos('/', Name);
    if Split = 0 then Part := Name
    else Part := Copy(Name, 1, Split - 1);
    if not SafeComponent(Part) then Exit;
    if Split = 0 then begin
      Result := True;
      Exit;
    end;
    Delete(Name, 1, Split);
  until False;
end;

function ReadManifest(Text: String; Files: TStringList): Boolean;
var
  Index: Integer;
  Name: String;
begin
  Result := False;
  Index := 1;
  SkipSpace(Text, Index);
  if ManifestChar(Text, Index) <> '[' then Exit;
  Index := Index + 1;
  SkipSpace(Text, Index);
  if ManifestChar(Text, Index) <> ']' then
    repeat
      if not ReadManifestString(Text, Index, Name) then Exit;
      if not SafeRelativeName(Name) then Exit;
      Files.Add(Name);
      SkipSpace(Text, Index);
      if ManifestChar(Text, Index) = ']' then Break;
      if ManifestChar(Text, Index) <> ',' then Exit;
      Index := Index + 1;
      SkipSpace(Text, Index);
    until False;
  Index := Index + 1;
  SkipSpace(Text, Index);
  Result := Index > Length(Text);
end;

type
  TAttributeTag = record
    Attributes, ReparseTag: DWORD;
  end;
  TDirectoryHandles = array of THandle;

function CleanupCreateFile(Name: String; Access, Share: DWORD; Security: Integer;
  Creation, Flags: DWORD; Template: THandle): THandle;
  external 'CreateFileW@kernel32.dll stdcall';
function CleanupGetInfo(Handle: THandle; InfoClass: Integer; var Info: TAttributeTag; Size: DWORD): BOOL;
  external 'GetFileInformationByHandleEx@kernel32.dll stdcall';
function CleanupFinalPath(Handle: THandle; Buffer: String; Count, Flags: DWORD): DWORD;
  external 'GetFinalPathNameByHandleW@kernel32.dll stdcall';
function CleanupClose(Handle: THandle): BOOL;
  external 'CloseHandle@kernel32.dll stdcall';
function CleanupDisposition(Handle: THandle; InfoClass: Integer; var Disposition: DWORD; Size: DWORD): BOOL;
  external 'SetFileInformationByHandle@kernel32.dll stdcall';

function OpenChecked(Path: String; Access, Share: DWORD; Directory: Boolean; var Handle: THandle): Boolean;
var
  Info: TAttributeTag;
  Buffer: String;
  Count: DWORD;
begin
  Result := False;
  // Open the object itself, never a reparse point's target. Do not share
  // deletion; verify the resolved name as well before acting on this handle.
  Handle := CleanupCreateFile(Path, Access or $80, Share, 0, 3, $02200000, 0);
  if Handle = THandle(-1) then Exit;
  try
    if not CleanupGetInfo(Handle, 9, Info, 8) then Exit;
    if (Info.Attributes and $400) <> 0 then Exit;
    if ((Info.Attributes and $10) <> 0) <> Directory then Exit;
    Buffer := StringOfChar(#0, 32768);
    Count := CleanupFinalPath(Handle, Buffer, Length(Buffer), 0);
    if (Count = 0) or (Count >= Length(Buffer)) then Exit;
    if CompareText(Copy(Buffer, 1, Count), '\\?\' + Path) <> 0 then Exit;
    Result := True;
  finally
    if not Result then CleanupClose(Handle);
  end;
end;

function LockDirectory(Path: String; var Handles: TDirectoryHandles): Boolean;
var
  Parent: String;
  Handle: THandle;
  Count: Integer;
begin
  Result := False;
  // Only normal drive-absolute locations, never a UNC/device path or drive root.
  if (Length(Path) < 3) or (Copy(Path, 2, 2) <> ':\') then Exit;
  if Length(Path) > 3 then begin
    Parent := ExtractFileDir(Path);
    if (Parent = '') or (Parent = Path) then Exit;
    if not LockDirectory(Parent, Handles) then Exit;
  end;
  if not OpenChecked(Path, 0, 3, True, Handle) then Exit;
  Count := GetArrayLength(Handles);
  SetArrayLength(Handles, Count + 1);
  Handles[Count] := Handle;
  Result := True;
end;

procedure UnlockDirectories(var Handles: TDirectoryHandles);
var
  I: Integer;
begin
  for I := GetArrayLength(Handles) - 1 downto 0 do
    CleanupClose(Handles[I]);
  SetArrayLength(Handles, 0);
end;

procedure DeleteChecked(Path: String; Directory: Boolean);
var
  Handle: THandle;
  Disposition: DWORD;
begin
  // The deletion is attached to the checked handle, not a second path lookup.
  if not OpenChecked(Path, $10000, 3, Directory, Handle) then Exit;
  try
    Disposition := 1;
    // Windows refuses a nonempty directory. No recursive deletion here.
    if not CleanupDisposition(Handle, 4, Disposition, 4) then
      if not Directory then Log('Could not remove updated file: ' + Path);
  finally
    CleanupClose(Handle);
  end;
end;

procedure RemoveListedFile(Folder, Name: String);
var
  Split: Integer;
  Path: String;
  Handle: THandle;
begin
  // Inno Setup 6's normal Win32 paths are bounded by MAX_PATH.
  if Length(Folder) + Length(Name) + 1 >= 260 then Exit;
  Split := Pos('/', Name);
  if Split = 0 then begin
    DeleteChecked(Folder + '\' + Name, False);
    Exit;
  end;
  Path := Folder + '\' + Copy(Name, 1, Split - 1);
  if not OpenChecked(Path, 0, 3, True, Handle) then Exit;
  try
    RemoveListedFile(Path, Copy(Name, Split + 1, Length(Name)));
  finally
    CleanupClose(Handle);
  end;
  DeleteChecked(Path, True);
end;

procedure RemoveConfirmedUpdateFiles;
var
  Folder, Manifest, Text: String;
  Bytes: AnsiString;
  Size: Int64;
  Handles: TDirectoryHandles;
  ManifestHandle: THandle;
  Files: TStringList;
  I: Integer;
begin
  if not Owns('Folder') then Exit;
  Folder := ExpandConstant('{app}');
  if Length(Folder) <= 3 then Exit;
  Manifest := Folder + '\.telegram-update\installed.json';
  Files := TStringList.Create;
  try
    if not LockDirectory(Folder, Handles) then begin
      Log('Ignoring confirmed update file list: installation directory cannot be safely opened');
      Exit;
    end;
    if not LockDirectory(Folder + '\.telegram-update', Handles) then Exit;
    if not OpenChecked(Manifest, 0, 1, False, ManifestHandle) then Exit;
    try
      if not FileSize64(Manifest, Size) then Exit;
      if (Size < 2) or (Size > 16777216) then Exit;
      if not LoadStringFromFile(Manifest, Bytes) then Exit;
      Text := Utf8Decode(Bytes);
      if Utf8Encode(Text) <> Bytes then Exit;
      if not ReadManifest(Text, Files) then begin
        Log('Ignoring invalid confirmed update file list');
        Exit;
      end;
      for I := 0 to Files.Count - 1 do
        RemoveListedFile(Folder, Files[I]);
    finally
      CleanupClose(ManifestHandle);
    end;
  finally
    UnlockDirectories(Handles);
    Files.Free;
  end;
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
  RemoveConfirmedUpdateFiles;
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
