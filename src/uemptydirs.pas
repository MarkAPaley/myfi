unit uEmptyDirs;

{ Finding and removing empty folder trees, with the protection rules from the
  design: standard XDG folders, mount points, .git internals, application
  config folders and a user-editable protected list are never touched. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, BaseUnix, Math, uUtils, uSettings, uFileItems;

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
  MountCache: TStringList = nil;
  MountCacheTime: QWord = 0;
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

procedure LoadMounts;
var
  SL: TStringList;
  I: Integer;
  Parts: TStringArray;
begin
  if (MountCache <> nil) and (GetTickCount64 - MountCacheTime < 5000) then
    Exit;
  if MountCache = nil then
  begin
    MountCache := TStringList.Create;
    MountCache.Sorted := True;
    MountCache.Duplicates := dupIgnore;
  end;
  MountCache.Clear;
  SL := TStringList.Create;
  try
    try
      SL.LoadFromFile('/proc/self/mounts');
    except
      SL.Clear;
    end;
    for I := 0 to SL.Count - 1 do
    begin
      Parts := SL[I].Split([' ']);
      if Length(Parts) >= 2 then
        // /proc/mounts escapes spaces as \040
        MountCache.Add(StringReplace(Parts[1], '\040', ' ', [rfReplaceAll]));
    end;
  finally
    SL.Free;
  end;
  MountCacheTime := GetTickCount64;
end;

function IsMountPoint(const APath: string): Boolean;
begin
  LoadMounts;
  Result := MountCache.IndexOf(NormalizeDir(APath)) >= 0;
end;

function IsProtectedFolder(const APath: string): Boolean;
var
  P, H: string;
  Xdg: TStringList;
  I: Integer;
begin
  P := NormalizeDir(APath);
  H := HomeDir;
  if (P = PathDelim) or (P = H) then Exit(True);
  if not PathIsUnder(P, H) then
  begin
    // Outside home only user-writable scratch areas are fair game; system
    // folders are left alone entirely.
    if not (PathIsUnder(P, '/media') or PathIsUnder(P, '/mnt') or
            PathIsUnder(P, '/run/media')) then
      Exit(True);
  end;
  if IsMountPoint(P) then Exit(True);
  if (Pos('/.git/', P + '/') > 0) then Exit(True);
  if PathIsUnder(P, CombinePath(H, '.config')) or PathIsUnder(P, CombinePath(H, '.local')) or
     PathIsUnder(P, CombinePath(H, '.cache')) or PathIsUnder(P, CombinePath(H, '.var')) or
     PathIsUnder(P, CombinePath(H, 'snap')) or PathIsUnder(P, CombinePath(H, '.mozilla')) then
    Exit(True);
  Xdg := CachedXdgDirs;
  for I := 0 to Xdg.Count - 1 do
    if Xdg.ValueFromIndex[I] = P then Exit(True);
  for I := 0 to Settings.ProtectedFolders.Count - 1 do
    if PathIsUnder(P, NormalizeDir(Settings.ProtectedFolders[I])) then Exit(True);
  Result := False;
end;

{ Returns True if ADir is (or would become) empty; appends removable folders
  in post-order (deepest first). }
function Walk(const ADir: string; ADirs, AJunk: TStrings): Boolean;
var
  D: PDir;
  E: PDirent;
  N, Full: string;
  St: Stat;
  LocalJunk: TStringList;
  AllEmpty: Boolean;
begin
  Result := False;
  if IsProtectedFolder(ADir) then
  begin
    // Still look inside for prunable children, but this folder stays.
    AllEmpty := False;
  end
  else
    AllEmpty := True;
  D := FpOpenDir(ADir);
  if D = nil then Exit;
  LocalJunk := TStringList.Create;
  try
    repeat
      E := FpReadDir(D^);
      if E = nil then Break;
      N := StrPas(PChar(@E^.d_name[0]));
      if (N = '.') or (N = '..') then Continue;
      Full := CombinePath(ADir, N);
      if FpLStat(Full, St) <> 0 then
      begin
        AllEmpty := False;
        Continue;
      end;
      if FpS_ISDIR(St.st_mode) then
      begin
        if N = '.git' then
          AllEmpty := False
        else if not Walk(Full, ADirs, AJunk) then
          AllEmpty := False;
      end
      else if Settings.JunkCountsAsEmpty and FpS_ISREG(St.st_mode) and IsJunkName(N) then
        LocalJunk.Add(Full)
      else
        AllEmpty := False;
    until False;
  finally
    FpCloseDir(D^);
  end;
  try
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

function TrashPaths(APaths: TStrings; out AError: string): Boolean;
var
  Args: array of string;
  I, Code: Integer;
  Output: string;
begin
  AError := '';
  if APaths.Count = 0 then Exit(True);
  SetLength(Args, APaths.Count + 2);
  Args[0] := 'trash';
  Args[1] := '--';
  for I := 0 to APaths.Count - 1 do
    Args[I + 2] := APaths[I];
  Code := RunCapture('gio', Args, Output);
  Result := Code = 0;
  if not Result then
  begin
    if Code = -1 then
      AError := 'The "gio" command was not found.'
    else
      AError := Trim(Output);
  end;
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
      if FpRmdir(ADirs[I]) = 0 then
      begin
        Inc(Result.Removed);
        Log.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + #9'REMOVED'#9 + ADirs[I]);
      end
      else
      begin
        Inc(Result.Failed);
        Log.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + #9'KEPT'#9 + ADirs[I] +
          ' (' + SysErrorMessage(fpgeterrno) + ')');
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

finalization
  MountCache.Free;
  XdgCache.Free;
end.
