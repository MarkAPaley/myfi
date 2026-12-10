unit uEmptyDirs;

{ Finding and removing empty folder trees, with the protection rules from the
  design: standard XDG folders, mount points, .git internals, application
  config folders and a user-editable protected list are never touched. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, uUtils, uPlatform, uSettings, uFileItems;

type
  TPruneResult = record
    Removed: Integer;
    JunkTrashed: Integer;
    Failed: Integer;
  end;

function IsProtectedFolder(const APath: string): Boolean;
function IsMountPoint(const APath: string): Boolean;

{ Collects the removable empty folders at or beneath ARoot, deepest first,
  into ADirs, and the junk files inside them into AJunk. When AIncludeRoot is
  False, ARoot itself is kept even if it ends up empty. }
procedure CollectEmptyTrees(const ARoot: string; AIncludeRoot: Boolean;
  ADirs, AJunk: TStrings);

{ Junk goes to Trash (undoable), then folders go via rmdir, deepest first.
  rmdir refuses anything not empty, so a file appearing mid-run is safe. }
function RemoveEmptyTrees(ADirs, AJunk: TStrings): TPruneResult;

function TrashPaths(APaths: TStrings; out AError: string): Boolean;

implementation

var
  XdgCache: TStringList = nil;
  XdgCacheTime: QWord = 0;

function CachedXdgDirs: TStringList;
begin
  if (XdgCache = nil) or (GetTickCount64 - XdgCacheTime > 5000) then
  begin
    XdgCache.Free;
    XdgCache := XdgUserDirs;
    XdgCacheTime := GetTickCount64;
  end;
  Result := XdgCache;
end;

function IsProtectedFolder(const APath: string): Boolean;
var
  P, H: string;
  Xdg: TStringList;
  I: Integer;
begin
  P := NormalizeDir(APath);
  H := HomeDir;
  if IsRootDir(P) or SamePath(P, H) then Exit(True);
  if not PathIsUnder(P, H) then
  begin
    // Outside home only user-writable scratch areas are fair game; system
    // folders are left alone entirely.
    {$IFDEF WINDOWS}
    // Other drives (data disks, USB sticks) are; the Windows drive is not.
    if PathIsUnder(P, NormalizeDir(ExtractFileDrive(GetEnvironmentVariable('SystemRoot')) + '\')) then
      Exit(True);
    {$ELSE}
    if not (PathIsUnder(P, '/media') or PathIsUnder(P, '/mnt') or
            PathIsUnder(P, '/run/media')) then
      Exit(True);
    {$ENDIF}
  end;
  if IsMountPoint(P) then Exit(True);
  if (Pos(PathDelim + '.git' + PathDelim, P + PathDelim) > 0) then Exit(True);
  if PathIsUnder(P, CombinePath(H, '.config')) or PathIsUnder(P, CombinePath(H, '.local')) or
     PathIsUnder(P, CombinePath(H, '.cache')) or PathIsUnder(P, CombinePath(H, '.var')) or
     PathIsUnder(P, CombinePath(H, 'snap')) or PathIsUnder(P, CombinePath(H, '.mozilla')) then
    Exit(True);
  {$IFDEF WINDOWS}
  if PathIsUnder(P, CombinePath(H, 'AppData')) then Exit(True);
  {$ENDIF}
  Xdg := CachedXdgDirs;
  for I := 0 to Xdg.Count - 1 do
    if SamePath(Xdg.ValueFromIndex[I], P) then Exit(True);
  for I := 0 to Settings.ProtectedFolders.Count - 1 do
    if PathIsUnder(P, NormalizeDir(Settings.ProtectedFolders[I])) then Exit(True);
  Result := False;
end;

function IsMountPoint(const APath: string): Boolean;
begin
  Result := IsVolumeRoot(NormalizeDir(APath));
end;

function RemoveEmptyTrees(ADirs, AJunk: TStrings): TPruneResult;
var
  I: Integer;
  Log: TStringList;
  LogName, Err: string;
begin
  Result.Removed := 0;
  Result.JunkTrashed := 0;
  Result.Failed := 0;
  Log := TStringList.Create;
  try
    if AJunk.Count > 0 then
    begin
      if TrashPaths(AJunk, Err) then
      begin
        Result.JunkTrashed := AJunk.Count;
        for I := 0 to AJunk.Count - 1 do
          Log.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + #9'TRASHED'#9 + AJunk[I]);
      end
      else
      begin
        Log.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + #9'TRASH FAILED'#9 + Err);
        Result.Failed := ADirs.Count;
        Exit;
      end;
    end;
    for I := 0 to ADirs.Count - 1 do
      if RemoveEmptyDir(ADirs[I]) then
      begin
        Inc(Result.Removed);
        Log.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + #9'REMOVED'#9 + ADirs[I]);
      end
      else
      begin
        Inc(Result.Failed);
        Log.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + #9'KEPT'#9 + ADirs[I] +
          ' (' + LastErrorText + ')');
      end;
  finally
    LogName := Settings.ConfigFile('empty-folders.log');
    try
      with TFileStream.Create(LogName, IfThen(FileExists(LogName),
        fmOpenReadWrite, fmCreate) or fmShareDenyWrite) do
      try
        Seek(0, soEnd);
        if Log.Count > 0 then
          WriteBuffer(Log.Text[1], Length(Log.Text));
      finally
        Free;
      end;
    except
      // The log is a convenience; a failed write must not undo the work.
    end;
    Log.Free;
  end;
end;

function TrashPaths(APaths: TStrings; out AError: string): Boolean;
begin
  Result := uPlatform.TrashPaths(APaths, AError);
end;

{ Returns True if ADir is (or would become) empty; appends removable folders
  in post-order (deepest first). }
function Walk(const ADir: string; ADirs, AJunk: TStrings): Boolean;
var
  Entries: TDirEntries;
  Err, N, Full: string;
  I: Integer;
  LocalJunk: TStringList;
  AllEmpty: Boolean;
begin
  Result := False;
  // A protected folder stays, but is still searched for prunable children.
  AllEmpty := not IsProtectedFolder(ADir);
  if not ReadDirEntries(ADir, Entries, Err) then Exit;
  LocalJunk := TStringList.Create;
  try
    for I := 0 to High(Entries) do
    begin
      N := Entries[I].Name;
      Full := CombinePath(ADir, N);
      if Entries[I].Failed then
        AllEmpty := False
      else if Entries[I].Info.IsDir then
      begin
        if N = '.git' then
          AllEmpty := False
        else if not Walk(Full, ADirs, AJunk) then
          AllEmpty := False;
      end
      else if Settings.JunkCountsAsEmpty and Entries[I].Info.IsFile and IsJunkName(N) then
        LocalJunk.Add(Full)
      else
        AllEmpty := False;
    end;
    if AllEmpty then
    begin
      AJunk.AddStrings(LocalJunk);
      ADirs.Add(ADir);
      Result := True;
    end;
  finally
    LocalJunk.Free;
  end;
end;

procedure CollectEmptyTrees(const ARoot: string; AIncludeRoot: Boolean;
  ADirs, AJunk: TStrings);
var
  RootEmpty: Boolean;
  I: Integer;
  Prefix: string;
begin
  ADirs.Clear;
  AJunk.Clear;
  RootEmpty := Walk(NormalizeDir(ARoot), ADirs, AJunk);
  if RootEmpty and not AIncludeRoot then
  begin
    // Root stays; drop it and the junk lying directly in it.
    I := ADirs.IndexOf(NormalizeDir(ARoot));
    if I >= 0 then ADirs.Delete(I);
    Prefix := NormalizeDir(ARoot) + PathDelim;
    for I := AJunk.Count - 1 downto 0 do
      if (Copy(AJunk[I], 1, Length(Prefix)) = Prefix) and
         (Pos(PathDelim, Copy(AJunk[I], Length(Prefix) + 1, MaxInt)) = 0) then
        AJunk.Delete(I);
  end;
end;

finalization
  XdgCache.Free;
end.
