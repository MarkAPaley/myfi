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
  rmdir refuses anything not empty, so a file appearing mid-run is safe.
  AKept, when given, receives "folder<Tab>reason" for each folder kept. }
function RemoveEmptyTrees(ADirs, AJunk: TStrings; AKept: TStrings = nil): TPruneResult;

{ True when this user may remove the folder: its parent can be written to
  (and, if the parent is sticky like /tmp, one of the two is ours), and a
  folder holding junk can itself be written to, so the junk can go. }
function CanRemoveDir(const ADir: string; AHasJunk: Boolean): Boolean;

function TrashPaths(APaths: TStrings; out AError: string): Boolean;

type
  { Lets a background count be called off: shared, reference-counted, so
    the pane and the thread can each drop it in any order. }
  ICancelToken = interface
    ['{6B1E0C51-8F0B-4B8E-9C61-0E3F2A7D4C11}']
    function Cancelled: Boolean;
    procedure Cancel;
  end;

  TCancelToken = class(TInterfacedObject, ICancelToken)
  private
    FCancelled: LongInt;
  public
    function Cancelled: Boolean;
    procedure Cancel;
  end;

{ Counts what CollectEmptyTrees(ARoot, False, ...) would collect, for the
  status bar. Gives up (AComplete False) when cancelled or after about
  ABudget entries. Safe to call from a background thread. }
function CountEmptyTrees(const ARoot: string; AToken: ICancelToken;
  ABudget: Integer; out AComplete: Boolean): Integer;

{ True when nothing at or below APath can ever be removed (system folders,
  .git, application settings): searching there is wasted. }
function NothingRemovableBelow(const APath: string): Boolean;

implementation

uses
  SyncObjs{$IFDEF UNIX}, BaseUnix{$ENDIF};

function CanRemoveDir(const ADir: string; AHasJunk: Boolean): Boolean;
{$IFDEF UNIX}
const
  S_ISVTX = $200;   // sticky: only owners may remove entries
var
  Parent: string;
  PS, DS: Stat;
  Me: TUid;
begin
  Parent := ParentDir(NormalizeDir(ADir));
  Result := (Parent <> '') and (FpAccess(Parent, W_OK or X_OK) = 0);
  if not Result then Exit;
  if AHasJunk and (FpAccess(ADir, W_OK or X_OK) <> 0) then Exit(False);
  if (FpStat(Parent, PS) = 0) and (PS.st_mode and S_ISVTX <> 0) then
  begin
    Me := FpGetuid;
    Result := (PS.st_uid = Me) or ((FpStat(ADir, DS) = 0) and (DS.st_uid = Me)) or (Me = 0);
  end;
end;
{$ELSE}
begin
  Result := True;
end;
{$ENDIF}

var
  XdgCache: TStringList = nil;
  XdgCacheTime: QWord = 0;
  XdgLock: TCriticalSection = nil;

{ True when P is one of the user's standard folders. The list is cached for
  a few seconds; the lock lets background counts use it too. }
function IsXdgDir(const P: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  XdgLock.Enter;
  try
    if (XdgCache = nil) or (GetTickCount64 - XdgCacheTime > 5000) then
    begin
      XdgCache.Free;
      XdgCache := XdgUserDirs;
      XdgCacheTime := GetTickCount64;
    end;
    for I := 0 to XdgCache.Count - 1 do
      if SamePath(XdgCache.ValueFromIndex[I], P) then Exit(True);
  finally
    XdgLock.Leave;
  end;
end;

function TCancelToken.Cancelled: Boolean;
begin
  Result := InterlockedCompareExchange(FCancelled, 0, 0) <> 0;
end;

procedure TCancelToken.Cancel;
begin
  InterlockedExchange(FCancelled, 1);
end;

{ Program data that keeps empty folders on purpose: a Steam library (holds
  steamapps) or a Wine or Proton prefix (holds drive_c). }
function IsAppDataRoot(const ADir: string): Boolean;
begin
  Result := DirectoryExists(CombinePath(ADir, 'steamapps')) or
    DirectoryExists(CombinePath(ADir, 'drive_c'));
end;

{ A hidden folder directly in home (~/.steam, ~/.wine …), or anything in one:
  program data, never the user's own folders. }
function IsHiddenInHome(const P, H: string): Boolean;
var
  Rest: string;
begin
  Result := False;
  if not PathIsUnder(P, H) then Exit;
  Rest := Copy(P, Length(IncludeTrailingPathDelimiter(H)) + 1, MaxInt);
  Result := (Rest <> '') and (Rest[1] = '.');
end;

{ The rules that need no look at the disk, plus a look at ADir itself; its
  parents are taken as already checked. Used while walking down a tree. }
function SkipWhileWalking(const P, H: string): Boolean; forward;

function NothingRemovableBelow(const APath: string): Boolean;
var
  P, H, A: string;
begin
  P := NormalizeDir(APath);
  H := HomeDir;
  Result := SkipWhileWalking(P, H);
  if Result then Exit;
  // A Steam library or Wine prefix anywhere above.
  A := ParentDir(P);
  while (A <> '') and not IsRootDir(A) and not SamePath(A, H) do
  begin
    if IsAppDataRoot(A) then Exit(True);
    if SamePath(ParentDir(A), A) then Break;
    A := ParentDir(A);
  end;
end;

function SkipWhileWalking(const P, H: string): Boolean;
begin
  Result := IsHiddenInHome(P, H) or IsAppDataRoot(P) or
    (Pos(PathDelim + '.git' + PathDelim, P + PathDelim) > 0) or
    PathIsUnder(P, CombinePath(H, '.config')) or SamePath(P, CombinePath(H, '.config')) or
    PathIsUnder(P, CombinePath(H, '.local')) or SamePath(P, CombinePath(H, '.local')) or
    PathIsUnder(P, CombinePath(H, '.cache')) or SamePath(P, CombinePath(H, '.cache')) or
    PathIsUnder(P, CombinePath(H, '.var')) or SamePath(P, CombinePath(H, '.var')) or
    PathIsUnder(P, CombinePath(H, 'snap')) or SamePath(P, CombinePath(H, 'snap')) or
    PathIsUnder(P, CombinePath(H, '.mozilla')) or SamePath(P, CombinePath(H, '.mozilla'));
  {$IFDEF WINDOWS}
  Result := Result or PathIsUnder(P, CombinePath(H, 'AppData')) or SamePath(P, CombinePath(H, 'AppData'));
  {$ELSE}
  // Outside home, only the drive areas hold anything removable.
  if not Result and not SamePath(P, H) and not PathIsUnder(P, H) then
    Result := not (SamePath(P, '/media') or SamePath(P, '/mnt') or SamePath(P, '/run/media') or
      PathIsUnder(P, '/media') or PathIsUnder(P, '/mnt') or PathIsUnder(P, '/run/media')) and
      not PathIsUnder(H, P);
  {$ENDIF}
end;

function IsProtectedFolder(const APath: string): Boolean;
var
  P, H: string;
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
  if NothingRemovableBelow(P) then Exit(True);
  if PathIsUnder(P, CombinePath(H, '.config')) or PathIsUnder(P, CombinePath(H, '.local')) or
     PathIsUnder(P, CombinePath(H, '.cache')) or PathIsUnder(P, CombinePath(H, '.var')) or
     PathIsUnder(P, CombinePath(H, 'snap')) or PathIsUnder(P, CombinePath(H, '.mozilla')) then
    Exit(True);
  {$IFDEF WINDOWS}
  if PathIsUnder(P, CombinePath(H, 'AppData')) then Exit(True);
  {$ENDIF}
  if IsXdgDir(P) then Exit(True);
  for I := 0 to Settings.ProtectedFolders.Count - 1 do
    if PathIsUnder(P, NormalizeDir(Settings.ProtectedFolders[I])) then Exit(True);
  Result := False;
end;

function IsMountPoint(const APath: string): Boolean;
begin
  Result := IsVolumeRoot(NormalizeDir(APath));
end;

function RemoveEmptyTrees(ADirs, AJunk: TStrings; AKept: TStrings): TPruneResult;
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
        if AKept <> nil then
          AKept.Add('(nothing removed)'#9'the junk files could not go to the Trash: ' + Err);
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
        Err := LastErrorText;
        Log.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + #9'KEPT'#9 + ADirs[I] +
          ' (' + Err + ')');
        if AKept <> nil then AKept.Add(ADirs[I] + #9 + Err);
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

type
  { Limits for a walk made in the background; nil for none. }
  PWalkLimits = ^TWalkLimits;
  TWalkLimits = record
    Token: ICancelToken;
    Budget: Integer;        // entries left to look at
    Dev: QWord;             // stay on this device
    Stopped: Boolean;
  end;

{ Returns True if ADir is (or would become) empty; appends removable folders
  in post-order (deepest first). A walk that stops early reports False for
  every folder it did not finish, so it never claims too much. }
function Walk(const ADir: string; ADirs, AJunk: TStrings;
  ALimits: PWalkLimits = nil): Boolean;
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
  if ALimits <> nil then
  begin
    if ALimits^.Stopped then Exit;
    if ALimits^.Token.Cancelled or (ALimits^.Budget <= 0) then
    begin
      ALimits^.Stopped := True;
      Exit;
    end;
    // Another drive mounted below: its folders are never offered.
    if StatDev(ADir) <> ALimits^.Dev then Exit;
  end;
  // Program data (hidden folders in home, Steam libraries, Wine prefixes,
  // .git …): nothing in it is ever offered, so it is not searched.
  if SkipWhileWalking(NormalizeDir(ADir), HomeDir) then Exit;
  if not ReadDirEntries(ADir, Entries, Err) then Exit;
  if ALimits <> nil then Dec(ALimits^.Budget, Length(Entries) + 1);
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
        else if not Walk(Full, ADirs, AJunk, ALimits) then
          AllEmpty := False;
      end
      else if Settings.JunkCountsAsEmpty and Entries[I].Info.IsFile and IsJunkName(N) then
        LocalJunk.Add(Full)
      else
        AllEmpty := False;
    end;
    // A folder this user may not remove stays, and so does what holds it.
    if AllEmpty and not CanRemoveDir(ADir, LocalJunk.Count > 0) then
      AllEmpty := False;
    if AllEmpty and ((ALimits = nil) or not ALimits^.Stopped) then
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
  if NothingRemovableBelow(ARoot) then Exit;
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

function CountEmptyTrees(const ARoot: string; AToken: ICancelToken;
  ABudget: Integer; out AComplete: Boolean): Integer;
var
  Dirs, Junk: TStringList;
  L: TWalkLimits;
  Root: string;
  I: Integer;
begin
  Result := 0;
  AComplete := True;
  Root := NormalizeDir(ARoot);
  if NothingRemovableBelow(Root) then Exit;
  Dirs := TStringList.Create;
  Junk := TStringList.Create;
  try
    L.Token := AToken;
    L.Budget := ABudget;
    L.Dev := StatDev(Root);
    L.Stopped := False;
    // The root itself is never counted, so the device test starts below it.
    Walk(Root, Dirs, Junk, @L);
    AComplete := not L.Stopped;
    for I := 0 to Dirs.Count - 1 do
      if not SamePath(Dirs[I], Root) and not IsProtectedFolder(Dirs[I]) then
        Inc(Result);
  finally
    Junk.Free;
    Dirs.Free;
  end;
end;

initialization
  XdgLock := TCriticalSection.Create;

finalization
  XdgCache.Free;
  XdgLock.Free;
end.
