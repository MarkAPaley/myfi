unit uScripts;

{ Scripts for the right-click menu, as in Nautilus: any program in a
  scripts folder appears in the Scripts submenu, and its subfolders become
  submenus of their own. Two folders are read:
    myfi's own      <config folder>/scripts
    Nautilus's      ~/.local/share/nautilus/scripts (Linux), so the
                    scripts already written for Nautilus work here too

  A script is, on Linux, a file (or a link to one) with an execute bit; on
  Windows a .bat, .cmd, .ps1 or .exe file. Names starting with "." are
  skipped. A script runs in the current folder, with the full paths of the
  selected items as its arguments, and with Nautilus's variables set:
    NAUTILUS_SCRIPT_SELECTED_FILE_PATHS  the paths, one per line
    NAUTILUS_SCRIPT_SELECTED_URIS        the same as file:// URIs
    NAUTILUS_SCRIPT_CURRENT_URI          the current folder's URI
    NAUTILUS_SCRIPT_WINDOW_GEOMETRY      the window as WxH+X+Y }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Process, uOwned, uUtils, uPlatform;

{ myfi's own scripts folder (it may not exist yet). }
function MyfiScriptsDir(const AConfigDir: string): string;

{ A README.txt in ADir on how scripts work, unless there is one. It is not
  executable, so it never shows in the menu. }
procedure WriteScriptsReadme(const ADir: string);

{ The scripts folders that exist, myfi's first. }
function ScriptDirs(const AConfigDir: string): TStringList;

{ The scripts and the subfolders of ADir, each in natural name order, as
  full paths. Subfolders are listed whatever they hold. }
procedure ListScripts(const ADir: string; ADirs, AScripts: TStrings);

{ Starts AScript in ADir for APaths (full paths) and returns its process,
  still running: the caller polls Running to learn when it ends (which also
  reaps it), then frees it. Freeing it does not stop the script. nil and
  AError when it could not be started. }
function RunScript(const AScript, ADir: string; APaths: TStrings;
  const AGeometry: string; out AError: string): TProcess;

implementation

function CompareNames(List: TStringList; I1, I2: Integer): Integer;
begin
  Result := NaturalCompare(ExtractFileName(List[I1]), ExtractFileName(List[I2]));
end;

function IsScript(const APath: string; const AInfo: TFileInfo): Boolean;
{$IFDEF WINDOWS}
var
  Ext: string;
{$ENDIF}
begin
  if not AInfo.IsFile then Exit(False);
  {$IFDEF WINDOWS}
  Ext := LowerCase(ExtractFileExt(APath));
  Result := (Ext = '.bat') or (Ext = '.cmd') or (Ext = '.ps1') or (Ext = '.exe');
  {$ELSE}
  Result := (AInfo.Mode and &111) <> 0;
  {$ENDIF}
end;

procedure ListScripts(const ADir: string; ADirs, AScripts: TStrings);
var
  Entries: TDirEntries;
  Err, Full: string;
  Info: TFileInfo;
  Dirs, Scripts: TStringList;
  DirsOwner, ScriptsOwner: specialize TOwned<TStringList>;
  I: Integer;
begin
  if not ReadDirEntries(ADir, Entries, Err) then Exit;
  Dirs := DirsOwner.Own(TStringList.Create);
  Scripts := ScriptsOwner.Own(TStringList.Create);
  for I := 0 to High(Entries) do
  begin
    if (Entries[I].Name = '') or (Entries[I].Name[1] = '.') or Entries[I].Failed then
      Continue;
    Full := CombinePath(ADir, Entries[I].Name);
    Info := Entries[I].Info;
    if Info.IsLink and not FileInfo(Full, Info) then Continue;   // broken link
    if Info.IsDir then
      Dirs.Add(Full)
    else if IsScript(Full, Info) then
      Scripts.Add(Full);
  end;
  Dirs.CustomSort(@CompareNames);
  Scripts.CustomSort(@CompareNames);
  ADirs.AddStrings(Dirs);
  AScripts.AddStrings(Scripts);
end;

function MyfiScriptsDir(const AConfigDir: string): string;
begin
  Result := CombinePath(AConfigDir, 'scripts');
end;

function RunScript(const AScript, ADir: string; APaths: TStrings;
  const AGeometry: string; out AError: string): TProcess;
var
  P: TProcess;
  Paths, URIs: string;
  I: Integer;
  {$IFDEF WINDOWS}
  Ext: string;
  {$ENDIF}
begin
  AError := '';
  Paths := '';
  URIs := '';
  for I := 0 to APaths.Count - 1 do
  begin
    Paths := Paths + APaths[I] + #10;
    URIs := URIs + URIEncodePath(APaths[I]) + #10;
  end;
  P := TProcess.Create(nil);
  try
    // GetEnvironmentString counts from 1.
    for I := 1 to GetEnvironmentVariableCount do
      if (GetEnvironmentString(I) <> '') and
         (Pos('NAUTILUS_SCRIPT_', GetEnvironmentString(I)) <> 1) then
        P.Environment.Add(GetEnvironmentString(I));
    P.Environment.Add('NAUTILUS_SCRIPT_SELECTED_FILE_PATHS=' + Paths);
    P.Environment.Add('NAUTILUS_SCRIPT_SELECTED_URIS=' + URIs);
    P.Environment.Add('NAUTILUS_SCRIPT_CURRENT_URI=' + URIEncodePath(ExcludeTrailingPathDelimiter(ADir)));
    P.Environment.Add('NAUTILUS_SCRIPT_WINDOW_GEOMETRY=' + AGeometry);
    P.CurrentDirectory := ADir;
    {$IFDEF WINDOWS}
    Ext := LowerCase(ExtractFileExt(AScript));
    if (Ext = '.bat') or (Ext = '.cmd') then
    begin
      P.Executable := GetEnvironmentVariable('ComSpec');
      if P.Executable = '' then P.Executable := 'cmd.exe';
      P.Parameters.Add('/C');
      P.Parameters.Add(AScript);
    end
    else if Ext = '.ps1' then
    begin
      P.Executable := 'powershell.exe';
      P.Parameters.Add('-NoProfile');
      P.Parameters.Add('-ExecutionPolicy');
      P.Parameters.Add('Bypass');
      P.Parameters.Add('-File');
      P.Parameters.Add(AScript);
    end
    else
      P.Executable := AScript;
    P.Parameters.AddStrings(APaths);
    P.Options := [];
    P.ShowWindow := swoShowNormal;
    {$ELSE}
    // In a session of its own, so it outlives myfi; -w keeps setsid there
    // until the script ends, so the caller sees when it does.
    P.Executable := '/bin/sh';
    P.Parameters.Add('-c');
    P.Parameters.Add('exec setsid -w "$0" "$@" >/dev/null 2>&1 </dev/null');
    P.Parameters.Add(AScript);
    P.Parameters.AddStrings(APaths);
    P.Options := [];
    {$ENDIF}
    P.Execute;
    Result := P;
  except
    on E: Exception do
    begin
      AError := E.Message;
      P.Free;
      Result := nil;
    end;
  end;
end;

function ScriptDirs(const AConfigDir: string): TStringList;
{$IFDEF UNIX}
var
  D: string;
{$ENDIF}
begin
  Result := TStringList.Create;
  if DirectoryExists(MyfiScriptsDir(AConfigDir)) then
    Result.Add(MyfiScriptsDir(AConfigDir));
  {$IFDEF UNIX}
  D := GetEnvironmentVariable('XDG_DATA_HOME');
  if D = '' then D := CombinePath(HomeDir, '.local/share');
  D := CombinePath(D, 'nautilus/scripts');
  if DirectoryExists(D) and not SamePath(D, MyfiScriptsDir(AConfigDir)) then
    Result.Add(D);
  {$ENDIF}
end;

procedure WriteScriptsReadme(const ADir: string);
var
  F: string;
begin
  F := CombinePath(ADir, 'README.txt');
  if PathExistsL(F) then Exit;
  AtomicWriteText(F,
    'myfi scripts' + LineEnding +
    '============' + LineEnding + LineEnding +
    {$IFDEF WINDOWS}
    'Each .bat, .cmd, .ps1 or .exe file in this folder appears in the Scripts' + LineEnding +
    {$ELSE}
    'Each executable file in this folder (chmod +x) appears in the Scripts' + LineEnding +
    {$ENDIF}
    'submenu of the right-click menu; subfolders become submenus. Names' + LineEnding +
    'starting with "." are hidden.' + LineEnding + LineEnding +
    'A script runs in the current folder, with the full paths of the selected' + LineEnding +
    'items as its arguments. As in Nautilus, it also gets:' + LineEnding +
    '  NAUTILUS_SCRIPT_SELECTED_FILE_PATHS  the paths, one per line' + LineEnding +
    '  NAUTILUS_SCRIPT_SELECTED_URIS        the same as file:// URIs' + LineEnding +
    '  NAUTILUS_SCRIPT_CURRENT_URI          the current folder''s URI' + LineEnding +
    '  NAUTILUS_SCRIPT_WINDOW_GEOMETRY      the window as WxH+X+Y' + LineEnding +
    {$IFDEF UNIX}
    LineEnding + 'Scripts in ~/.local/share/nautilus/scripts are listed too.' + LineEnding +
    LineEnding + 'Example (save as "Show selection", then chmod +x it):' + LineEnding +
    LineEnding +
    '  #!/bin/sh' + LineEnding +
    '  zenity --info --text="$NAUTILUS_SCRIPT_SELECTED_FILE_PATHS"' + LineEnding +
    {$ENDIF}
    '');
end;

end.
