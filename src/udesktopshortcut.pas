unit uDesktopShortcut;

{ The desktop shortcut myfi offers to make for itself.  Adapted from OpenWP's
  DesktopEntry and DesktopShortcut units.

  Linux build: a desktop entry "myfi.desktop" in the applications menu folder
    (~/.local/share/applications) and, when there is a desktop folder, a copy
    on the desktop.  Its icon is the icon theme's file manager icon.
  Windows build: "myfi.lnk" on the desktop, showing the program's own icon.
    An existing shortcut is looked for on the user's desktop and on the one
    all users share, and a renamed one counts when it starts this program.
  Windows build under Wine: a Windows shortcut would be useless on a Linux
    desktop, so a Linux desktop entry "myfi-Wine.desktop" is made instead
    (menu folder and desktop, as for the Linux build).  It starts this copy
    of myfi.exe through wine, so it can sit beside the Linux build's own.

  Nothing here raises: failures come back as a message. }

{$mode objfpc}{$H+}

interface

type
  TShortcutKind = (skLinux, skWindows, skWine);

{ Which kind of shortcut this copy of the program makes. }
function ShortcutKind: TShortcutKind;

{ One sentence saying what MakeShortcut will make. }
function ShortcutDescription: String;

{ True when this copy was installed from the Microsoft Store (any MSIX
  package).  Always False outside Windows. }
function RunningAsStoreApp: Boolean;

{ True when the program runs under Wine. }
function RunningUnderWine: Boolean;

{ True when a shortcut of this kind exists and the program it starts is still
  there.  A shortcut to a program that has been moved or deleted does not
  count. }
function HaveShortcut: Boolean;

{ Makes (or remakes) the shortcut.  AReport says which files were written,
  or why it failed. }
function MakeShortcut(out AReport: String): Boolean;

implementation

uses
  {$IFDEF UNIX}BaseUnix,{$ENDIF}
  {$IFDEF WINDOWS}Windows, ActiveX, ComObj, ShlObj,{$ENDIF}
  Classes, SysUtils, Process;

const
  AppTitle = 'myfi';
  AppGenericName = 'File Manager';
  AppComment = 'A dual-pane file manager';
  AppCategories = 'System;Utility;FileTools;FileManager;';
  AppKeywords = 'file manager;files;folders;dual pane;';
  AppIconName = 'system-file-manager';   { from the icon theme }
  { Key in the entries this program writes: the program the entry starts,
    so a shortcut left behind by a moved or deleted program can be seen. }
  ProgramKey = 'X-myfi-Program';

  rsShortcutLinux =
    'It puts myfi in your applications menu and on your desktop.';
  rsShortcutWine = 'myfi is running under Wine, so this makes a Linux shortcut '
    + '(in your applications menu and on your desktop) that starts this ' +
    'Windows copy of myfi through Wine.';
  rsShortcutWindows = 'It puts a myfi shortcut on your desktop.';
  rsShortcutNoHome = 'Your home folder could not be found.';
  rsShortcutNoProgram = 'The program''s own location could not be found.';
  rsShortcutNotWritten = 'The shortcut could not be written.';
  rsShortcutWritten = 'Written:';
  rsShortcutNoDesktop = 'The desktop folder could not be found.';
  rsShortcutNotSaved = 'The shortcut could not be saved on the desktop:';
  rsShortcutNotMade = 'The shortcut could not be made: %s';
  rsCannotCreateFolder = 'cannot create the folder';

type
  TDesktopEntryInfo = record
    Name: String;
    GenericName: String;
    Comment: String;
    Exec: String;          { already quoted, see ExecArg }
    TryExec: String;
    WorkDir: String;       { the Path key }
    Icon: String;
    WMClass: String;       { StartupWMClass; empty for none }
    Categories: String;
    Keywords: String;
    ProgramFile: String;   { written as ProgramKey }
  end;

  { ---- desktop entry text ---- }

{ A value for a string key: backslashes and line breaks escaped. }
function EntryValue(const S: String): String;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do case S[I] of
      '\': Result := Result + '\\';
      #10: Result := Result + '\n';
      #13: Result := Result + '\r';
      #9: Result := Result + '\t';
      else
        Result := Result + S[I];
    end;
end;

{ One argument of an Exec line, quoted when it needs to be. }
function ExecArg(const S: String): String;
const
  Reserved = [' ', #9, #10, '"', '''', '\', '>', '<', '~', '|',
    '&', ';', '$', '*', '?', '#', '(', ')', '`'];
var
  I: Integer;
  NeedQuote: Boolean;
begin
  NeedQuote := S = '';
  for I := 1 to Length(S) do if S[I] in Reserved then NeedQuote := True;
  if not NeedQuote then Exit(S);
  Result := '"';
  for I := 1 to Length(S) do
  begin
    if S[I] in ['"', '`', '$', '\'] then Result := Result + '\';
    Result := Result + S[I];
  end;
  Result := Result + '"';
end;

{ The whole desktop entry, with LF line ends. }
function BuildDesktopEntry(const AInfo: TDesktopEntryInfo): String;

  procedure Add(const AKey, AValue: String; AEscape: Boolean = True);
  begin
    if AValue = '' then Exit;
    if AEscape then Result := Result + AKey + '=' + EntryValue(AValue) + #10
    else
      Result := Result + AKey + '=' + AValue + #10;
  end;

begin
  Result := '[Desktop Entry]' + #10;
  Add('Version', '1.0');
  Add('Type', 'Application');
  Add('Name', AInfo.Name);
  Add('GenericName', AInfo.GenericName);
  Add('Comment', AInfo.Comment);
  Add('Icon', AInfo.Icon);
  Add('Path', AInfo.WorkDir);
  Add('TryExec', AInfo.TryExec);
  { Exec is quoted by ExecArg; its escaped backslashes are escaped once more
    as a string value. }
  Add('Exec', AInfo.Exec);
  Add('Terminal', 'false');
  Add('StartupNotify', 'true');
  Add('StartupWMClass', AInfo.WMClass);
  Add('Categories', AInfo.Categories, False);
  Add('Keywords', AInfo.Keywords, False);
  Add(ProgramKey, AInfo.ProgramFile);
end;

function UnescapeValue(const S: String): String;
var
  I: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '\') and (I < Length(S)) then
    begin
      Inc(I);
      case S[I] of
        'n': Result := Result + #10;
        'r': Result := Result + #13;
        't': Result := Result + #9;
        's': Result := Result + ' ';
        else
          Result := Result + S[I];
      end;
    end
    else
      Result := Result + S[I];
    Inc(I);
  end;
end;

{ The value of AKey in the [Desktop Entry] group, unescaped; '' if missing. }
function EntryKey(const AText, AKey: String): String;
var
  Lines: TStringArray;
  Line: String;
  InMain: Boolean;
  P: Integer;
begin
  Result := '';
  InMain := False;
  Lines := StringReplace(AText, #13, '', [rfReplaceAll]).Split([#10]);
  for Line in Lines do
  begin
    if (Line <> '') and (Line[1] = '[') then
    begin
      InMain := Trim(Line) = '[Desktop Entry]';
      Continue;
    end;
    if not InMain then Continue;
    P := Pos('=', Line);
    if (P > 1) and (Trim(Copy(Line, 1, P - 1)) = AKey) then
      Exit(UnescapeValue(Trim(Copy(Line, P + 1, MaxInt))));
  end;
end;

{ The first word of an Exec value, unquoted; '' if none. }
function ExecProgram(const AExec: String): String;
var
  I: Integer;
begin
  Result := '';
  I := 1;
  while (I <= Length(AExec)) and (AExec[I] in [' ', #9]) do Inc(I);
  if (I <= Length(AExec)) and (AExec[I] = '"') then
  begin
    Inc(I);
    while (I <= Length(AExec)) and (AExec[I] <> '"') do
    begin
      if (AExec[I] = '\') and (I < Length(AExec)) then Inc(I);
      Result := Result + AExec[I];
      Inc(I);
    end;
  end
  else
    while (I <= Length(AExec)) and not (AExec[I] in [' ', #9]) do
    begin
      Result := Result + AExec[I];
      Inc(I);
    end;
end;

{ The program file a desktop entry starts: ProgramKey when present, else
  TryExec, else the first word of Exec.  May be a bare name such as "wine"
  that is looked up on the PATH. }
function EntryProgram(const AText: String): String;
begin
  Result := EntryKey(AText, ProgramKey);
  if Result = '' then Result := EntryKey(AText, 'TryExec');
  if Result = '' then Result := ExecProgram(EntryKey(AText, 'Exec'));
end;

{ The desktop folder named by XDG_DESKTOP_DIR in the text of
  ~/.config/user-dirs.dirs, with $HOME replaced; AHome + '/Desktop' when the
  text does not name one; '' when it names the home folder itself (meaning
  no desktop).  No trailing separator. }
function XdgDesktopFolder(const AUserDirs, AHome: String): String;
var
  Lines: TStringArray;
  Line, V: String;
  P: Integer;
begin
  Result := AHome + '/Desktop';
  Lines := StringReplace(AUserDirs, #13, '', [rfReplaceAll]).Split([#10]);
  for Line in Lines do
  begin
    P := Pos('=', Line);
    if (P = 0) or (Trim(Copy(Line, 1, P - 1)) <> 'XDG_DESKTOP_DIR') then
      Continue;
    V := Trim(Copy(Line, P + 1, MaxInt));
    if (Length(V) >= 2) and (V[1] = '"') and (V[Length(V)] = '"') then
      V := Copy(V, 2, Length(V) - 2);
    if Copy(V, 1, 5) = '$HOME' then V := AHome + Copy(V, 6, MaxInt);
    while (Length(V) > 1) and (V[Length(V)] = '/') do Delete(V, Length(V), 1);
    { "$HOME/" alone means the home folder itself: there is no desktop. }
    if V = AHome then Result := ''
    else if (V <> '') and (V[1] = '/') then Result := V;
    Exit;
  end;
end;

{ ---- files ---- }

function ProgramFile: String;
begin
  {$IFDEF UNIX}
  { Started from an AppImage, ParamStr(0) is inside its temporary mount,
    which is gone once the program ends; the AppImage runtime names the
    AppImage file itself in APPIMAGE. }
  Result := GetEnvironmentVariable('APPIMAGE');
  if (Result <> '') and FileExists(Result) then Exit;
  {$ENDIF}
  Result := ExpandFileName(ParamStr(0));
end;

{ Like ForceDirectories, which fails under Wine when the root of drive Z:
  itself cannot be examined, although the folders below it can. }
function MakeFolder(const ADir: String): Boolean;
var
  Dir, Parent: String;
begin
  if (ADir = '') or DirectoryExists(ADir) then Exit(True);
  Dir := ExcludeTrailingPathDelimiter(ADir);
  Parent := ExtractFileDir(Dir);
  if (Parent = '') or (Parent = Dir) then Exit(True);
  { a drive or the root: taken as there }
  if not MakeFolder(Parent) then Exit(False);
  Result := CreateDir(Dir) or DirectoryExists(Dir);
end;

function WriteText(const AFileName, AText: String;
  out AError: String): Boolean;
var
  F: TFileStream;
begin
  AError := '';
  try
    if not MakeFolder(ExtractFileDir(AFileName)) then
      raise Exception.Create(rsCannotCreateFolder);
    F := TFileStream.Create(AFileName, fmCreate);
    try
      if AText <> '' then F.WriteBuffer(AText[1], Length(AText));
    finally
      F.Free;
    end;
    Result := True;
  except
    on E: Exception do
    begin
      AError := AFileName + ': ' + E.Message;
      Result := False;
    end;
  end;
end;

function ReadText(const AFileName: String): String;
var
  F: TFileStream;
begin
  Result := '';
  try
    F := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
    try
      SetLength(Result, F.Size);
      if Result <> '' then F.ReadBuffer(Result[1], Length(Result));
    finally
      F.Free;
    end;
  except
    Result := '';
  end;
end;

{ ---- Wine ---- }

{$IFDEF WINDOWS}
type
  TWineUnixName = function(ADos: pwidechar): pansichar; cdecl;
  TWineDosName = function(AUnix: pansichar): pwidechar; cdecl;

var
  WineChecked: Boolean = False;
  WineFound: Boolean = False;
  WineUnixName: TWineUnixName = nil;
  WineDosName: TWineDosName = nil;
  ZIsRoot: Integer = -1;    { -1 unknown, 0 no, 1 yes }

procedure CheckWine;
var
  K: HMODULE;
begin
  if WineChecked then Exit;
  WineChecked := True;
  K := GetModuleHandle('ntdll.dll');
  if (K = 0) or (GetProcAddress(K, 'wine_get_version') = nil) then Exit;
  K := GetModuleHandle('kernel32.dll');
  Pointer(WineUnixName) := GetProcAddress(K, 'wine_get_unix_file_name');
  Pointer(WineDosName) := GetProcAddress(K, 'wine_get_dos_file_name');
  WineFound := Assigned(WineUnixName) and Assigned(WineDosName);
end;

{ Windows name of a Linux path; '' when Wine cannot map it. }
function DosName(const AUnix: String): String;
var
  W: pwidechar;
begin
  Result := '';
  CheckWine;
  if not WineFound or (AUnix = '') then Exit;
  W := WineDosName(pansichar(AUnix));
  if W = nil then Exit;
  Result := UTF8Encode(unicodestring(W));
  HeapFree(GetProcessHeap, 0, W);
end;

{ Wine reaches the Linux root through the prefix's dosdevices/z: link, so
  its Linux names look like "~/.wine/dosdevices/z:/home/...".  When Z: is
  the root (Wine's default) the plain Linux name is used instead, which is
  what a desktop entry should hold. }
function PlainUnixPath(const AUnix: String): String;
const
  Link = '/dosdevices/z:';
var
  P: Integer;
begin
  Result := AUnix;
  if ZIsRoot < 0 then if SameText(DosName('/'), 'Z:\') then ZIsRoot := 1
    else
      ZIsRoot := 0;
  if ZIsRoot = 0 then Exit;
  P := Pos(Link, LowerCase(AUnix));
  if P = 0 then Exit;
  Result := Copy(AUnix, P + Length(Link), MaxInt);
  if Result = '' then Result := '/';
end;

{ Linux name of a Windows path; '' when Wine cannot map it. }
function UnixName(const ADos: String): String;
var
  P: pansichar;
begin
  Result := '';
  CheckWine;
  if not WineFound or (ADos = '') then Exit;
  P := WineUnixName(pwidechar(UTF8Decode(ADos)));
  if P = nil then Exit;
  Result := PlainUnixPath(string(P));
  HeapFree(GetProcessHeap, 0, P);
end;

{ The Linux path in one of the variables Wine sets, such as WINEHOMEDIR:
  an NT path, "\??\Z:\home\me" or "\??\unix\home\me". }
function WineVariablePath(const AName: String): String;
var
  S: String;
begin
  S := GetEnvironmentVariable(AName);
  if Copy(S, 1, 4) = '\??\' then Delete(S, 1, 4);
  if SameText(Copy(S, 1, 5), 'unix\') or SameText(Copy(S, 1, 5), 'unix/') then
    Result := StringReplace(Copy(S, 5, MaxInt), '\', '/', [rfReplaceAll])
  else
    Result := UnixName(S);
end;
{$ENDIF}

{$IFDEF WINDOWS}
type
  // kernel32 GetCurrentPackageFullName (Windows 8 and later).
  TGetCurrentPackageFullName = function(var ALength: uint32;
    AName: pwidechar): LongInt; stdcall;
{$ENDIF}

function RunningAsStoreApp: Boolean;
{$IFDEF WINDOWS}
const
  APPMODEL_ERROR_NO_PACKAGE = 15700;
var
  GetName: TGetCurrentPackageFullName;
  Len: uint32;
begin
  // Asked with no buffer: a packaged process gets ERROR_INSUFFICIENT_BUFFER
  // and the length, any other APPMODEL_ERROR_NO_PACKAGE (Wine too). Windows
  // 7 has no such function, and nothing there is packaged.
  Pointer(GetName) := GetProcAddress(GetModuleHandle('kernel32.dll'),
    'GetCurrentPackageFullName');
  if not Assigned(GetName) then Exit(False);
  Len := 0;
  Result := GetName(Len, nil) <> APPMODEL_ERROR_NO_PACKAGE;
end;
{$ELSE}
begin
  Result := False;
end;
{$ENDIF}

function RunningUnderWine: Boolean;
begin
  {$IFDEF WINDOWS}
  CheckWine;
  Result := WineFound;
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

function ShortcutKind: TShortcutKind;
begin
  {$IFDEF WINDOWS}
  if RunningUnderWine then Result := skWine
  else
    Result := skWindows;
  {$ELSE}
  Result := skLinux;
  {$ENDIF}
end;

function ShortcutDescription: String;
begin
  case ShortcutKind of
    skLinux:
      Result := rsShortcutLinux;
    skWine:
      Result := rsShortcutWine;
    else
      Result := rsShortcutWindows;
  end;
end;

{ ---- Linux desktop entries (Linux build, and Windows build under Wine) ---- }

{ The file name, on this system, of a Linux path. }
function LocalName(const AUnix: String): String;
begin
  {$IFDEF WINDOWS}
  Result := DosName(AUnix);
  {$ELSE}
  Result := AUnix;
  {$ENDIF}
end;

function UnixHome: String;
begin
  {$IFDEF WINDOWS}
  Result := WineVariablePath('WINEHOMEDIR');
  {$ELSE}
  Result := GetEnvironmentVariable('HOME');
  {$ENDIF}
  Result := ExcludeTrailingPathDelimiter(Result);
end;

function XdgFolder(const AVariable, ADefault: String): String;
begin
  Result := GetEnvironmentVariable(AVariable);
  if (Result = '') or (Result[1] <> '/') then Result := UnixHome + ADefault;
  while (Length(Result) > 1) and (Result[Length(Result)] = '/') do
    Delete(Result, Length(Result), 1);
end;

function EntryFileName: String;
begin
  if ShortcutKind = skWine then Result := 'myfi-Wine.desktop'
  else
    Result := 'myfi.desktop';
end;

function MenuFolder: String;
begin
  Result := XdgFolder('XDG_DATA_HOME', '/.local/share') + '/applications';
end;

{ The desktop folder, or '' when there is none. }
function DesktopFolder: String;
begin
  Result := XdgDesktopFolder(
    ReadText(LocalName(XdgFolder('XDG_CONFIG_HOME', '/.config') +
    '/user-dirs.dirs')), UnixHome);
  if (Result <> '') and not DirectoryExists(LocalName(Result)) then
    Result := '';
end;

{ This program's Linux path. }
function UnixProgram: String;
begin
  {$IFDEF WINDOWS}
  Result := UnixName(ProgramFile);
  {$ELSE}
  Result := ProgramFile;
  {$ENDIF}
end;

{ True when the entry exists and its program is still there. }
function EntryIsGood(const AUnixFile: String): Boolean;
var
  Local, Prog: String;
begin
  Local := LocalName(AUnixFile);
  if (Local = '') or not FileExists(Local) then Exit(False);
  Prog := EntryProgram(ReadText(Local));
  { A bare name such as "myfi" is looked up on the PATH: trust it. }
  Result := (Prog = '') or (Prog[1] <> '/') or FileExists(LocalName(Prog));
end;

function HaveDesktopEntry: Boolean;
var
  Dirs: TStringArray;
  D, Desk: String;
begin
  if UnixHome = '' then Exit(False);
  { Under Wine several copies (32- and 64-bit, a build folder, an installed
    one) may share one entry name: only an entry on the desktop that starts
    this very program counts, so that it is offered when the desktop has
    none, or one for another copy. }
  if ShortcutKind = skWine then
  begin
    Desk := DesktopFolder;
    if Desk = '' then Exit(EntryIsGood(MenuFolder + '/' + EntryFileName));
    Desk := Desk + '/' + EntryFileName;
    Result := EntryIsGood(Desk) and
      (EntryProgram(ReadText(LocalName(Desk))) = UnixProgram);
    Exit;
  end;
  if EntryIsGood(MenuFolder + '/' + EntryFileName) then Exit(True);
  { installed for every user, e.g. by a package }
  D := GetEnvironmentVariable('XDG_DATA_DIRS');
  if D = '' then D := '/usr/local/share:/usr/share';
  Dirs := D.Split([':']);
  for D in Dirs do if (D <> '') and (D[1] = '/') and
      EntryIsGood(ExcludeTrailingPathDelimiter(D) + '/applications/' +
      EntryFileName) then Exit(True);
  Desk := DesktopFolder;
  Result := (Desk <> '') and EntryIsGood(Desk + '/' + EntryFileName);
end;

{ Runs a Linux program and waits; failures are ignored. }
procedure RunUnix(const AProgram: String; const AArgs: array of String);
{$IFDEF WINDOWS}
var
  P: TProcess;
  Exe, A: String;
begin
  { Wine starts a Linux program given by its Windows name.  Its output must
    not be piped: Wine then never sees the pipe close. }
  Exe := LocalName(AProgram);
  if (Exe = '') or not FileExists(Exe) then Exit;
  P := TProcess.Create(nil);
  try
    P.Executable := Exe;
    for A in AArgs do P.Parameters.Add(A);
    P.Options := [poWaitOnExit, poNoConsole];
    try
      P.Execute;
    except
      { not run: the shortcut still works from the menu }
    end;
  finally
    P.Free;
  end;
end;
{$ELSE}
var
  O: string;
begin
  if FileExists(AProgram) then
    RunCommand(AProgram, AArgs, O, [poNoConsole]);
end;
{$ENDIF}

{ Finds a Linux program in the usual places. }
function UnixTool(const AName: String): String;
const
  Places: array[0..2] of String = ('/usr/bin/', '/bin/', '/usr/local/bin/');
var
  D: String;
begin
  for D in Places do if FileExists(LocalName(D + AName)) then Exit(D + AName);
  Result := '';
end;

{ Desktops run a desktop entry from the desktop folder only when it is
  executable, and GNOME also wants it marked as trusted. }
procedure MakeLaunchable(const AUnixFile: String);
var
  Tool: String;
begin
  {$IFDEF UNIX}
  FpChmod(AUnixFile, &755);
  {$ELSE}
  Tool := UnixTool('chmod');
  if Tool <> '' then
    RunUnix(Tool, ['755', AUnixFile]);
  {$ENDIF}
  Tool := UnixTool('gio');
  if Tool <> '' then RunUnix(Tool, ['set', AUnixFile,
      'metadata::trusted', 'true']);
end;

function EntryInfo(const AUnixProgram: String): TDesktopEntryInfo;
var
  Prefix, Loader: String;
begin
  Result := Default(TDesktopEntryInfo);
  Result.GenericName := AppGenericName;
  Result.Comment := AppComment;
  Result.Icon := AppIconName;
  Result.Categories := AppCategories;
  Result.Keywords := AppKeywords;
  Result.WorkDir := ExtractFileDir(AUnixProgram);
  Result.ProgramFile := AUnixProgram;
  if ShortcutKind = skWine then
  begin
    Result.Name := AppTitle + ' (Wine)';
    Result.GenericName := AppGenericName + ' (Windows build, via Wine)';
    Prefix := '';
    Loader := '';
    {$IFDEF WINDOWS}
    Prefix := WineVariablePath('WINECONFIGDIR');
    Loader := WineVariablePath('WINELOADER');
    {$ENDIF}
    if Loader = '' then Loader := 'wine';
    Result.TryExec := Loader;
    Result.Exec := ExecArg(Loader) + ' ' + ExecArg(AUnixProgram) + ' %f';
    if Prefix <> '' then Result.Exec :=
        'env ' + ExecArg('WINEPREFIX=' + Prefix) + ' ' + Result.Exec;
    Result.WMClass := LowerCase(ExtractFileName(AUnixProgram));
    Result.Keywords := Result.Keywords + 'wine;';
  end
  else
  begin
    Result.Name := AppTitle;
    Result.TryExec := AUnixProgram;
    Result.Exec := ExecArg(AUnixProgram) + ' %f';
  end;
end;

function MakeDesktopEntry(out AReport: String): Boolean;
var
  Prog, Text, Err, Menu, Desk, Written: String;
begin
  Result := False;
  AReport := '';
  if UnixHome = '' then
  begin
    AReport := rsShortcutNoHome;
    Exit;
  end;
  Prog := UnixProgram;
  if Prog = '' then
  begin
    AReport := rsShortcutNoProgram;
    Exit;
  end;
  Text := BuildDesktopEntry(EntryInfo(Prog));

  Menu := MenuFolder + '/' + EntryFileName;
  if not WriteText(LocalName(Menu), Text, Err) then
  begin
    AReport := rsShortcutNotWritten + LineEnding + Err;
    Exit;
  end;
  MakeLaunchable(Menu);
  Written := LineEnding + '  ' + Menu;

  Desk := DesktopFolder;
  if Desk <> '' then
  begin
    Desk := Desk + '/' + EntryFileName;
    if WriteText(LocalName(Desk), Text, Err) then
    begin
      MakeLaunchable(Desk);
      Written := LineEnding + '  ' + Desk + Written;
    end;
  end;
  AReport := rsShortcutWritten + Written;
  Result := True;
end;

{ ---- Windows shortcut ---- }

{$IFDEF WINDOWS}
{ A shell folder (CSIDL_...), or '' when there is none. }
function ShellFolder(ACsidl: Integer): String;
var
  Buf: array[0..MAX_PATH] of widechar;
begin
  Buf[0] := #0;
  if SHGetSpecialFolderPathW(0, @Buf[0], ACsidl, False) then
    Result := UTF8Encode(unicodestring(pwidechar(@Buf[0])))
  else
    Result := '';
end;

function WindowsDesktop: String;
begin
  Result := ShellFolder(CSIDL_DESKTOPDIRECTORY);
end;

function LinkFileName: String;
begin
  Result := WindowsDesktop;
  if Result <> '' then Result :=
      IncludeTrailingPathDelimiter(Result) + AppTitle + '.lnk';
end;

{ The program a shortcut starts, or '' when the shortcut cannot be read.
  COM must be initialised. }
function LinkTarget(const ALnk: String): String;
var
  Obj: IUnknown;
  Buf: array[0..MAX_PATH] of widechar;
begin
  Result := '';
  try
    Obj := CreateComObject(CLSID_ShellLink);
    Buf[0] := #0;
    if Succeeded((Obj as IPersistFile).Load(pwidechar(UTF8Decode(ALnk)),
      STGM_READ)) and Succeeded(
      (Obj as IShellLinkW).GetPath(@Buf[0], MAX_PATH, nil, 0)) then
      Result := UTF8Encode(unicodestring(pwidechar(@Buf[0])));
  except
    Result := '';
  end;
end;

{ Looks on the user's own desktop and on the desktop every user shares.
  myfi.lnk counts unless it plainly points at a program that is gone
  (anything unreadable is given the benefit of the doubt); a shortcut of any
  other name counts when it starts this very program. }
function HaveWindowsShortcut: Boolean;
var
  Desks: array[0..1] of String;
  D, Lnk, Target, Me: String;
  SR: TSearchRec;
  Inited: Boolean;
begin
  Result := False;
  Desks[0] := WindowsDesktop;
  Desks[1] := ShellFolder(CSIDL_COMMON_DESKTOPDIRECTORY);
  Me := ProgramFile;
  Inited := Succeeded(CoInitialize(nil));
  try
    for D in Desks do
    begin
      if D = '' then Continue;
      Lnk := IncludeTrailingPathDelimiter(D) + AppTitle + '.lnk';
      if FileExists(Lnk) then
      begin
        Target := LinkTarget(Lnk);
        if (Target = '') or FileExists(Target) then Exit(True);
      end;
      if FindFirst(IncludeTrailingPathDelimiter(D) + '*.lnk',
        faAnyFile, SR) = 0 then try
        repeat
          if SameFileName(LinkTarget(IncludeTrailingPathDelimiter(D) +
            SR.Name), Me) then Exit(True);
        until FindNext(SR) <> 0;
      finally
        FindClose(SR);
      end;
    end;
  finally
    if Inited then CoUninitialize;
  end;
end;

function MakeWindowsShortcut(out AReport: String): Boolean;
var
  Lnk: String;
  Obj: IUnknown;
  Link: IShellLinkW;
  Inited: Boolean;
begin
  Result := False;
  Lnk := LinkFileName;
  if Lnk = '' then
  begin
    AReport := rsShortcutNoDesktop;
    Exit;
  end;
  Inited := Succeeded(CoInitialize(nil));
  try
    try
      Obj := CreateComObject(CLSID_ShellLink);
      Link := Obj as IShellLinkW;
      Link.SetPath(pwidechar(UTF8Decode(ProgramFile)));
      Link.SetWorkingDirectory(
        pwidechar(UTF8Decode(ExtractFileDir(ProgramFile))));
      Link.SetDescription(pwidechar(unicodestring(AppComment)));
      Link.SetIconLocation(pwidechar(UTF8Decode(ProgramFile)), 0);
      if Succeeded((Obj as IPersistFile).Save(pwidechar(UTF8Decode(Lnk)),
        True)) then
      begin
        AReport := rsShortcutWritten + LineEnding + '  ' + Lnk;
        Result := True;
      end
      else
        AReport := rsShortcutNotSaved + LineEnding + Lnk;
    except
      on E: Exception do AReport := Format(rsShortcutNotMade, [E.Message]);
    end;
  finally
    Link := nil;
    Obj := nil;
    if Inited then CoUninitialize;
  end;
end;
{$ENDIF}

function HaveShortcut: Boolean;
begin
  try
    {$IFDEF WINDOWS}
    if ShortcutKind = skWindows then Exit(HaveWindowsShortcut);
    {$ENDIF}
    Result := HaveDesktopEntry;
  except
    Result := True;     { cannot tell: do not pester }
  end;
end;

function MakeShortcut(out AReport: String): Boolean;
begin
  AReport := '';
  try
    {$IFDEF WINDOWS}
    if ShortcutKind = skWindows then Exit(MakeWindowsShortcut(AReport));
    {$ENDIF}
    Result := MakeDesktopEntry(AReport);
  except
    on E: Exception do
    begin
      AReport := Format(rsShortcutNotMade, [E.Message]);
      Result := False;
    end;
  end;
end;

end.
