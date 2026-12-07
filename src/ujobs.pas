unit uJobs;

{ The job queue. Every long operation (copy, move, compress, extract, test)
  runs here, off the UI thread. Jobs are grouped by destination device: one
  job at a time per device (no head-thrashing on spinning disks), while jobs
  on different devices run in parallel.

  Copies are verified: the source is hashed while it is read, the
  destination is flushed and evicted from the page cache, then read back from
  disk and compared. Each file is written under a temporary name and renamed
  into place only after it verifies, so a failed copy never damages an
  existing file. }

{$mode objfpc}{$H+}
{$linklib c}

interface

uses
  Classes, SysUtils, SyncObjs, BaseUnix, Unix, Process, uUtils, uHash, uSettings;

type
  TJobState = (jsQueued, jsRunning, jsDone, jsFailed, jsCancelled);
  TConflictChoice = (ccOverwrite, ccSkip, ccKeepBoth, ccCancel);

  TJob = class;
  TJobEvent = procedure(AJob: TJob) of object;
  TConflictEvent = function(AJob: TJob; const ADest: string; out AApplyToAll: Boolean): TConflictChoice of object;

  TJobThread = class(TThread)
  private
    FJob: TJob;
  protected
    procedure Execute; override;
  public
    constructor Create(AJob: TJob);
  end;

  TJob = class
  private
    FLock: TCriticalSection;
    FDetail: string;
    FThread: TJobThread;
    // conflict hand-off to the UI thread
    FAskDest: string;
    FAskAll: Boolean;
    FAskAnswer: TConflictChoice;
    procedure DoAsk;
    procedure FinishedInMain;
    function GetDetail: string;
    procedure SetDetail(const AValue: string);
  protected
    procedure Run; virtual; abstract;
    function WaitIfPaused: Boolean;     // False when cancelled
    procedure AddError(const AMsg: string);
    function AskConflict(const ADest: string; out AAll: Boolean): TConflictChoice;
  public
    Title: string;
    State: TJobState;
    DevKey: QWord;
    Total, Done: Int64;              // progress units (bytes, or percent)
    Errors: TStringList;
    Summary: string;
    Paused: Boolean;
    CancelRequested: Boolean;
    OnFinished: TJobEvent;
    OnConflict: TConflictEvent;
    Tag: PtrInt;
    ResultDir: string;       // folder to refresh when done
    ResultName: string;      // item to put the cursor on when done
    constructor Create;
    destructor Destroy; override;
    function ProgressText: string;
    property Detail: string read GetDetail write SetDetail;
  end;

  TCopyJob = class(TJob)
  protected
    procedure Run; override;
  public
    Sources: TStringList;
    DestDir: string;
    IsMove: Boolean;
    Verify: Boolean;
    MovedFrom: TStringList;          // parent folders of moved items
    constructor Create;
    destructor Destroy; override;
  end;

  { Permanent delete (Shift+Del). Files and links first, folders deepest
    first; progress counts entries. }
  TDeleteJob = class(TJob)
  protected
    procedure Run; override;
  public
    Paths: TStringList;
    constructor Create;
    destructor Destroy; override;
  end;

  { Runs 7z (or any command) and reads "NN%" progress from -bsp1 output. }
  TProcessJob = class(TJob)
  protected
    procedure Run; override;
    function ErrorFromOutput(const AOut: string): string;
  public
    Exe: string;
    Args: TStringList;
    WorkDir: string;
    ExitCode: Integer;
    Output: string;
    constructor Create;
    destructor Destroy; override;
  end;

  TJobQueue = class
  private
    FJobs: TList;
    FOnChange: TNotifyEvent;
    FClosing: Boolean;
    procedure JobThreadDone(AJob: TJob);
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add(AJob: TJob);
    procedure Pump;                  // starts queued jobs whose device is free
    procedure ClearFinished;
    function Count: Integer;
    function Job(I: Integer): TJob;
    function ActiveCount: Integer;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

const
  POSIX_FADV_DONTNEED = 4;

function posix_fadvise(fd: cint; offset, len: off_t; advice: cint): cint; cdecl; external 'c';
function Find7z: string;

var
  Jobs: TJobQueue;

implementation

function Find7z: string;
begin
  Result := FindExe('7z');
  if Result = '' then Result := FindExe('7zz');
  if Result = '' then Result := FindExe('7za');
end;

{ ---------- TJobThread ---------- }

constructor TJobThread.Create(AJob: TJob);
begin
  FJob := AJob;
  // Freed by the main thread once it has received the completion: FPC drops
  // queued calls made by a FreeOnTerminate thread when that thread frees itself.
  FreeOnTerminate := False;
  inherited Create(False);
end;

procedure TJobThread.Execute;
begin
  try
    FJob.Run;
    if FJob.CancelRequested then
      FJob.State := jsCancelled
    else if FJob.State = jsRunning then
    begin
      if FJob.Errors.Count > 0 then FJob.State := jsFailed else FJob.State := jsDone;
    end;
  except
    on E: Exception do
    begin
      FJob.AddError(E.Message);
      FJob.State := jsFailed;
    end;
  end;
  Queue(@FJob.FinishedInMain);
end;

{ ---------- TJob ---------- }

constructor TJob.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  Errors := TStringList.Create;
  State := jsQueued;
end;

destructor TJob.Destroy;
begin
  Errors.Free;
  FLock.Free;
  inherited Destroy;
end;

function TJob.GetDetail: string;
begin
  FLock.Enter;
  try
    Result := FDetail;
    UniqueString(Result);
  finally
    FLock.Leave;
  end;
end;

procedure TJob.SetDetail(const AValue: string);
begin
  FLock.Enter;
  try
    FDetail := AValue;
    UniqueString(FDetail);
  finally
    FLock.Leave;
  end;
end;

procedure TJob.AddError(const AMsg: string);
begin
  FLock.Enter;
  try
    Errors.Add(AMsg);
  finally
    FLock.Leave;
  end;
end;

function TJob.WaitIfPaused: Boolean;
begin
  while Paused and not CancelRequested do
    Sleep(100);
  Result := not CancelRequested;
end;

procedure TJob.FinishedInMain;
begin
  // Runs in the main thread, after the worker's Execute has returned.
  if FThread <> nil then
  begin
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
  if Jobs <> nil then
    Jobs.JobThreadDone(Self);
end;

procedure TJob.DoAsk;
begin
  if Assigned(OnConflict) then
    FAskAnswer := OnConflict(Self, FAskDest, FAskAll)
  else
  begin
    FAskAnswer := ccSkip;
    FAskAll := False;
  end;
end;

function TJob.AskConflict(const ADest: string; out AAll: Boolean): TConflictChoice;
begin
  FAskDest := ADest;
  FAskAll := False;
  TThread.Synchronize(FThread, @DoAsk);
  AAll := FAskAll;
  Result := FAskAnswer;
end;

function TJob.ProgressText: string;
begin
  if Total > 0 then
    Result := Format('%d%%', [Round(Done * 100 / Total)])
  else
    Result := '';
end;

{ ---------- TCopyJob ---------- }

type
  TPlanKind = (pkDir, pkFile, pkLink);
  TPlanEntry = record
    Kind: TPlanKind;
    Src, Dst: string;
    Size: Int64;
    Mode: TMode;
    MTime: Int64;
    ATime: Int64;
    Copied: Boolean;
  end;

constructor TCopyJob.Create;
begin
  inherited Create;
  Sources := TStringList.Create;
  MovedFrom := TStringList.Create;
  MovedFrom.Sorted := True;
  MovedFrom.Duplicates := dupIgnore;
  Verify := True;
end;

destructor TCopyJob.Destroy;
begin
  Sources.Free;
  MovedFrom.Free;
  inherited Destroy;
end;

procedure TCopyJob.Run;
var
  Plan: array of TPlanEntry;
  PlanCount: Integer;
  LogLines: TStringList;
  ConflictAll: Boolean;
  ConflictAllChoice: TConflictChoice;
  Buf: PByte;

  procedure AddPlan(AKind: TPlanKind; const ASrc, ADst: string; const St: Stat);
  begin
    if PlanCount = Length(Plan) then
      SetLength(Plan, PlanCount * 2 + 64);
    Plan[PlanCount].Kind := AKind;
    Plan[PlanCount].Src := ASrc;
    Plan[PlanCount].Dst := ADst;
    Plan[PlanCount].Size := St.st_size;
    Plan[PlanCount].Mode := St.st_mode and &7777;
    Plan[PlanCount].MTime := St.st_mtime;
    Plan[PlanCount].ATime := St.st_atime;
    Plan[PlanCount].Copied := False;
    if AKind = pkFile then
      Inc(Total, St.st_size * (1 + Ord(Verify)));
    Inc(PlanCount);
  end;

  procedure Enumerate(const ASrc, ADst: string);
  var
    St: Stat;
    D: PDir;
    E: PDirent;
    N: string;
  begin
    if CancelRequested then Exit;
    if FpLStat(ASrc, St) <> 0 then
    begin
      AddError('Cannot read ' + ASrc + ': ' + SysErrorMessage(fpgeterrno));
      Exit;
    end;
    if FpS_ISLNK(St.st_mode) then
      AddPlan(pkLink, ASrc, ADst, St)
    else if FpS_ISDIR(St.st_mode) then
    begin
      AddPlan(pkDir, ASrc, ADst, St);
      D := FpOpenDir(ASrc);
      if D = nil then
      begin
        AddError('Cannot open folder ' + ASrc);
        Exit;
      end;
      try
        repeat
          E := FpReadDir(D^);
          if E = nil then Break;
          N := StrPas(PChar(@E^.d_name[0]));
          if (N = '.') or (N = '..') then Continue;
          Enumerate(CombinePath(ASrc, N), CombinePath(ADst, N));
        until False;
      finally
        FpCloseDir(D^);
      end;
    end
    else if FpS_ISREG(St.st_mode) then
      AddPlan(pkFile, ASrc, ADst, St)
    else
      AddError('Skipped special file ' + ASrc);
  end;

  function Resolve(const ADst: string; out AFinal: string): Boolean;
  var
    Choice: TConflictChoice;
    All: Boolean;
    St: Stat;
  begin
    AFinal := ADst;
    Result := True;
    if FpLStat(ADst, St) <> 0 then Exit;     // no conflict
    if ConflictAll then
      Choice := ConflictAllChoice
    else
    begin
      Choice := AskConflict(ADst, All);
      if All then
      begin
        ConflictAll := True;
        ConflictAllChoice := Choice;
      end;
    end;
    case Choice of
      ccOverwrite: ;
      ccSkip: Result := False;
      ccKeepBoth: AFinal := UniqueName(ExtractFileDir(ADst), ExtractFileName(ADst));
      ccCancel:
        begin
          CancelRequested := True;
          Result := False;
        end;
    end;
  end;

  function HashFd(FD: cint; out AHash: string): Boolean;
  var
    H: TMultiHasher;
    N: TSsize;
  begin
    Result := False;
    H := TMultiHasher.Create([haSHA256]);
    try
      repeat
        if not WaitIfPaused then Exit;
        N := FpRead(FD, Buf^, 1024 * 1024);
        if N < 0 then Exit;
        H.Update(Buf^, N);
        Inc(Done, N);
      until N = 0;
      AHash := H.Digest(haSHA256);
      Result := True;
    finally
      H.Free;
    end;
  end;

  function CopyFile(var AEntry: TPlanEntry; const ADst: string): Boolean;
  var
    FIn, FOut: cint;
    Tmp, SrcHash, DstHash, Status: string;
    N, W, Off: TSsize;
    H: TMultiHasher;
    T: TUTimBuf;
  begin
    Result := False;
    Tmp := CombinePath(ExtractFileDir(ADst), '.' + ExtractFileName(ADst) + '.myfi-part');
    FIn := FpOpen(AEntry.Src, O_RDONLY);
    if FIn < 0 then
    begin
      AddError('Cannot read ' + AEntry.Src + ': ' + SysErrorMessage(fpgeterrno));
      Exit;
    end;
    H := TMultiHasher.Create([haSHA256]);
    FOut := FpOpen(Tmp, O_WRONLY or O_CREAT or O_TRUNC, &600);
    try
      if FOut < 0 then
      begin
        AddError('Cannot write ' + ADst + ': ' + SysErrorMessage(fpgeterrno));
        Exit;
      end;
      repeat
        if not WaitIfPaused then
        begin
          FpClose(FOut); FOut := -1;
          FpUnlink(Tmp);
          Exit;
        end;
        N := FpRead(FIn, Buf^, 1024 * 1024);
        if N < 0 then
        begin
          AddError('Read error in ' + AEntry.Src + ': ' + SysErrorMessage(fpgeterrno));
          FpClose(FOut); FOut := -1;
          FpUnlink(Tmp);
          Exit;
        end;
        H.Update(Buf^, N);
        Off := 0;
        while Off < N do
        begin
          W := FpWrite(FOut, Buf[Off], N - Off);
          if W <= 0 then
          begin
            AddError('Write error in ' + ADst + ': ' + SysErrorMessage(fpgeterrno));
            FpClose(FOut); FOut := -1;
            FpUnlink(Tmp);
            Exit;
          end;
          Inc(Off, W);
        end;
        Inc(Done, N);
      until N = 0;
      SrcHash := H.Digest(haSHA256);
      if FpFsync(FOut) <> 0 then
      begin
        AddError('Could not flush ' + ADst + ' to disk: ' + SysErrorMessage(fpgeterrno));
        FpClose(FOut); FOut := -1;
        FpUnlink(Tmp);
        Exit;
      end;
      // Drop the cached pages so the verify pass really reads the disk.
      posix_fadvise(FOut, 0, 0, POSIX_FADV_DONTNEED);
      FpClose(FOut);
      FOut := -1;
      Status := 'COPIED';
      if Verify then
      begin
        FOut := FpOpen(Tmp, O_RDONLY);
        if FOut < 0 then
        begin
          AddError('Cannot re-read ' + ADst + ' to verify');
          FpUnlink(Tmp);
          Exit;
        end;
        posix_fadvise(FOut, 0, 0, POSIX_FADV_DONTNEED);
        if not HashFd(FOut, DstHash) then
        begin
          FpClose(FOut); FOut := -1;
          FpUnlink(Tmp);
          if not CancelRequested then
            AddError('Verify read failed for ' + ADst);
          Exit;
        end;
        FpClose(FOut);
        FOut := -1;
        if DstHash <> SrcHash then
        begin
          AddError('VERIFY MISMATCH: ' + ADst + ' (copy removed; source untouched)');
          LogLines.Add(Format('%s'#9'MISMATCH'#9'%d'#9'%s'#9'%s -> %s',
            [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), AEntry.Size, SrcHash, AEntry.Src, ADst]));
          FpUnlink(Tmp);
          Exit;
        end;
        Status := 'VERIFIED';
      end;
      FpChmod(Tmp, AEntry.Mode);
      T.actime := AEntry.ATime;
      T.modtime := AEntry.MTime;
      FpUtime(PChar(Tmp), @T);
      if FpRename(Tmp, ADst) <> 0 then
      begin
        AddError('Cannot put ' + ADst + ' in place: ' + SysErrorMessage(fpgeterrno));
        FpUnlink(Tmp);
        Exit;
      end;
      LogLines.Add(Format('%s'#9'%s'#9'%d'#9'%s'#9'%s -> %s',
        [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), Status, AEntry.Size, SrcHash, AEntry.Src, ADst]));
      Result := True;
    finally
      if FOut >= 0 then FpClose(FOut);
      FpClose(FIn);
      H.Free;
    end;
  end;

  procedure WriteLog;
  var
    FS: TFileStream;
    LogName, Text: string;
  begin
    if LogLines.Count = 0 then Exit;
    LogName := Settings.ConfigFile('copy.log');
    try
      if FileExists(LogName) then
        FS := TFileStream.Create(LogName, fmOpenReadWrite or fmShareDenyWrite)
      else
        FS := TFileStream.Create(LogName, fmCreate);
      try
        FS.Seek(0, soEnd);
        Text := LogLines.Text;
        FS.WriteBuffer(Text[1], Length(Text));
      finally
        FS.Free;
      end;
    except
      on E: Exception do
        AddError('Could not write copy log: ' + E.Message);
    end;
  end;

var
  I, J: Integer;
  SrcDev, DstDev: QWord;
  Name, Dst, Final: string;
  St: Stat;
  Target: string;
  CanDelete: Boolean;
  Remap: TStringList;
  Top: TStringList;
  T: TUTimBuf;
begin
  State := jsRunning;
  PlanCount := 0;
  ConflictAll := False;
  ConflictAllChoice := ccSkip;
  LogLines := TStringList.Create;
  Remap := TStringList.Create;
  Top := TStringList.Create;
  GetMem(Buf, 1024 * 1024);
  try
    DstDev := StatDev(DestDir);
    for I := 0 to Sources.Count - 1 do
    begin
      if PathIsUnder(NormalizeDir(DestDir), NormalizeDir(Sources[I])) then
      begin
        AddError('Cannot copy a folder into itself: ' + Sources[I]);
        Continue;
      end;
      if NormalizeDir(ExtractFileDir(Sources[I])) = NormalizeDir(DestDir) then
      begin
        AddError('Source and destination are the same folder: ' + Sources[I]);
        Continue;
      end;
      Top.Add(Sources[I]);
    end;

    // Fast path: a move within one device is just a rename.
    if IsMove then
    begin
      for I := Top.Count - 1 downto 0 do
      begin
        if FpLStat(Top[I], St) <> 0 then Continue;
        SrcDev := St.st_dev;
        if SrcDev <> DstDev then Continue;
        Name := ExtractFileName(NormalizeDir(Top[I]));
        Dst := CombinePath(DestDir, Name);
        Detail := Name;
        if not Resolve(Dst, Final) then
        begin
          if CancelRequested then Exit;
          Top.Delete(I);
          Continue;
        end;
        if (Final = Dst) and DirectoryExists(Dst) and FpS_ISDIR(St.st_mode) then
          Continue;  // merging into an existing folder: use the copy path
        if FpRename(Top[I], Final) = 0 then
        begin
          MovedFrom.Add(NormalizeDir(ExtractFileDir(NormalizeDir(Top[I]))));
          LogLines.Add(Format('%s'#9'MOVED'#9'-'#9'-'#9'%s -> %s',
            [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), Top[I], Final]));
          Top.Delete(I);
        end;
      end;
    end;

    // Everything else is copied (and for moves, deleted after verifying).
    for I := 0 to Top.Count - 1 do
      Enumerate(Top[I], CombinePath(DestDir, ExtractFileName(NormalizeDir(Top[I]))));
    if CancelRequested then Exit;

    for I := 0 to PlanCount - 1 do
    begin
      if not WaitIfPaused then Break;
      // Apply a "keep both" rename of a parent folder to its children.
      Dst := Plan[I].Dst;
      for J := 0 to Remap.Count - 1 do
        if PathIsUnder(Dst, Remap.Names[J]) then
        begin
          Dst := Remap.ValueFromIndex[J] + Copy(Dst, Length(Remap.Names[J]) + 1, MaxInt);
          Break;
        end;
      Detail := ExtractFileName(Plan[I].Src);
      case Plan[I].Kind of
        pkDir:
          begin
            if DirectoryExists(Dst) then
            begin
              Plan[I].Copied := True;       // merge into the existing folder
              Plan[I].Dst := Dst;
            end
            else
            begin
              if (FpLStat(Dst, St) = 0) then
              begin
                if not Resolve(Dst, Final) then Continue;
                if Final <> Dst then
                begin
                  Remap.Add(Dst + '=' + Final);
                  Dst := Final;
                end
                else
                  FpUnlink(Dst);
              end;
              if FpMkdir(Dst, Plan[I].Mode or &700) = 0 then
              begin
                Plan[I].Copied := True;
                Plan[I].Dst := Dst;
              end
              else
                AddError('Cannot create folder ' + Dst + ': ' + SysErrorMessage(fpgeterrno));
            end;
          end;
        pkLink:
          begin
            Target := FpReadLink(Plan[I].Src);
            if Resolve(Dst, Final) then
            begin
              if Final = Dst then FpUnlink(Dst);
              if FpSymlink(PChar(Target), PChar(Final)) = 0 then
                Plan[I].Copied := True
              else
                AddError('Cannot create link ' + Final);
            end;
          end;
        pkFile:
          if Resolve(Dst, Final) then
            Plan[I].Copied := CopyFile(Plan[I], Final)
          else
            Inc(Done, Plan[I].Size * (1 + Ord(Verify)));
      end;
      if CancelRequested then Break;
    end;

    // Folder dates and permissions go on last, deepest first: writing the
    // contents changes a folder's date, and a read-only folder would block
    // its own contents.
    for I := PlanCount - 1 downto 0 do
      if (Plan[I].Kind = pkDir) and Plan[I].Copied then
      begin
        T.actime := Plan[I].ATime;
        T.modtime := Plan[I].MTime;
        FpUtime(PChar(Plan[I].Dst), @T);
        FpChmod(Plan[I].Dst, Plan[I].Mode);
      end;

    if IsMove and not CancelRequested then
    begin
      for I := 0 to PlanCount - 1 do
        if Plan[I].Copied and (Plan[I].Kind <> pkDir) then
          FpUnlink(Plan[I].Src);
      // Folders deepest first; rmdir leaves any folder that still holds a
      // skipped or failed file.
      for I := PlanCount - 1 downto 0 do
        if Plan[I].Kind = pkDir then
          FpRmdir(Plan[I].Src);
      for I := 0 to Top.Count - 1 do
      begin
        CanDelete := not FileExists(Top[I]) and not DirectoryExists(Top[I]);
        if CanDelete then
          MovedFrom.Add(NormalizeDir(ExtractFileDir(NormalizeDir(Top[I]))));
      end;
    end;
  finally
    WriteLog;
    FreeMem(Buf);
    Top.Free;
    Remap.Free;
    LogLines.Free;
    Detail := '';
  end;
end;

{ ---------- TDeleteJob ---------- }

constructor TDeleteJob.Create;
begin
  inherited Create;
  Paths := TStringList.Create;
end;

destructor TDeleteJob.Destroy;
begin
  Paths.Free;
  inherited Destroy;
end;

procedure TDeleteJob.Run;
var
  Entries: TStringList;   // Objects: 1 = folder

  procedure Collect(const P: string);
  var
    St: Stat;
    D: PDir;
    E: PDirent;
    N: string;
  begin
    if CancelRequested then Exit;
    if FpLStat(P, St) <> 0 then Exit;
    if FpS_ISDIR(St.st_mode) then
    begin
      D := FpOpenDir(P);
      if D <> nil then
      try
        repeat
          E := FpReadDir(D^);
          if E = nil then Break;
          N := StrPas(PChar(@E^.d_name[0]));
          if (N = '.') or (N = '..') then Continue;
          Collect(CombinePath(P, N));
        until False;
      finally
        FpCloseDir(D^);
      end;
      Entries.AddObject(P, TObject(PtrInt(1)));   // after its contents
    end
    else
      Entries.AddObject(P, nil);
  end;

var
  I: Integer;
  R: cint;
begin
  State := jsRunning;
  Entries := TStringList.Create;
  try
    for I := 0 to Paths.Count - 1 do
      Collect(Paths[I]);
    Total := Entries.Count;
    for I := 0 to Entries.Count - 1 do
    begin
      if not WaitIfPaused then Exit;
      Detail := ExtractFileName(Entries[I]);
      if Entries.Objects[I] <> nil then
        R := FpRmdir(Entries[I])
      else
        R := FpUnlink(Entries[I]);
      if R <> 0 then
        AddError('Could not delete ' + Entries[I] + ': ' + SysErrorMessage(fpgeterrno));
      Done := I + 1;
    end;
  finally
    Entries.Free;
    Detail := '';
  end;
end;

{ ---------- TProcessJob ---------- }

function TProcessJob.ErrorFromOutput(const AOut: string): string;
var
  SL: TStringList;
  I: Integer;
  L: string;
begin
  // Keep the lines 7z or tar mark as errors; drop banner and progress noise.
  Result := '';
  SL := TStringList.Create;
  try
    SL.Text := StringReplace(AOut, #8, '', [rfReplaceAll]);
    for I := 0 to SL.Count - 1 do
    begin
      L := Trim(SL[I]);
      if (Pos('ERROR', UpperCase(L)) > 0) or (Pos('Can not', L) > 0) or
         (Pos('Cannot', L) > 0) or (Pos('Wrong password', L) > 0) or
         (Pos('tar:', L) = 1) then
      begin
        if Result <> '' then Result := Result + LineEnding;
        Result := Result + L;
      end;
    end;
    if Result = '' then
      Result := Format('%s exited with code %d.', [ExtractFileName(Exe), ExitCode]);
  finally
    SL.Free;
  end;
end;

constructor TProcessJob.Create;
begin
  inherited Create;
  Args := TStringList.Create;
  Total := 100;
end;

destructor TProcessJob.Destroy;
begin
  Args.Free;
  inherited Destroy;
end;

procedure TProcessJob.Run;
var
  P: TProcess;
  Buf: array[0..4095] of Char;
  N, I, J, Pct: Integer;
  Acc: string;
  Stopped: Boolean;
begin
  State := jsRunning;
  Acc := '';
  Stopped := False;
  P := TProcess.Create(nil);
  try
    P.Executable := Exe;
    P.Parameters.Assign(Args);
    if WorkDir <> '' then P.CurrentDirectory := WorkDir;
    P.Options := [poUsePipes, poStderrToOutPut];
    P.Execute;
    P.CloseInput;       // 7z then fails cleanly instead of waiting for a password
    repeat
      if CancelRequested and not Stopped then
      begin
        P.Terminate(1);
        Stopped := True;
      end;
      if Paused and not Stopped then
      begin
        FpKill(P.ProcessID, SIGSTOP);
        while Paused and not CancelRequested do Sleep(100);
        FpKill(P.ProcessID, SIGCONT);
      end;
      N := 0;
      if P.Output.NumBytesAvailable > 0 then
      begin
        N := P.Output.Read(Buf, SizeOf(Buf));
        if N > 0 then
        begin
          SetString(Acc, PChar(@Buf[0]), N);
          Output := Output + Acc;
          // newest "NN%" in the chunk
          for I := Length(Acc) downto 1 do
            if Acc[I] = '%' then
            begin
              J := I - 1;
              while (J >= 1) and (Acc[J] in ['0'..'9']) do Dec(J);
              if (J < I - 1) and TryStrToInt(Copy(Acc, J + 1, I - J - 1), Pct) then
              begin
                Done := Pct;
                Break;
              end;
            end;
        end;
      end
      else if P.Running then
        Sleep(50);
    until (N = 0) and not P.Running;
    repeat
      N := P.Output.Read(Buf, SizeOf(Buf));
      if N > 0 then
      begin
        SetString(Acc, PChar(@Buf[0]), N);
        Output := Output + Acc;
      end;
    until N <= 0;
    P.WaitOnExit;
    ExitCode := P.ExitStatus;
    if CancelRequested then Exit;
    if ExitCode <> 0 then
    begin
      AddError(ErrorFromOutput(Output));
    end
    else
      Done := 100;
  finally
    P.Free;
  end;
end;

{ ---------- TJobQueue ---------- }

constructor TJobQueue.Create;
begin
  inherited Create;
  FJobs := TList.Create;
end;

destructor TJobQueue.Destroy;
var
  I: Integer;
  J: TJob;
begin
  FClosing := True;
  for I := 0 to FJobs.Count - 1 do
  begin
    TJob(FJobs[I]).CancelRequested := True;
    TJob(FJobs[I]).Paused := False;
  end;
  for I := 0 to FJobs.Count - 1 do
  begin
    J := TJob(FJobs[I]);
    if J.FThread <> nil then
    begin
      J.FThread.WaitFor;
      FreeAndNil(J.FThread);   // also discards its pending completion call
    end;
    J.Free;
  end;
  FJobs.Free;
  inherited Destroy;
end;

procedure TJobQueue.Add(AJob: TJob);
begin
  FJobs.Add(AJob);
  Pump;
  if Assigned(FOnChange) then FOnChange(Self);
end;

procedure TJobQueue.JobThreadDone(AJob: TJob);
begin
  if FClosing then Exit;
  Pump;
  if Assigned(FOnChange) then FOnChange(Self);   // show the final state first
  if Assigned(AJob.OnFinished) then
    AJob.OnFinished(AJob);
end;

procedure TJobQueue.Pump;
var
  I, J: Integer;
  Busy: Boolean;
  Jb: TJob;
begin
  for I := 0 to FJobs.Count - 1 do
  begin
    Jb := TJob(FJobs[I]);
    if Jb.State <> jsQueued then Continue;
    Busy := False;
    for J := 0 to FJobs.Count - 1 do
      if (TJob(FJobs[J]).State = jsRunning) and (TJob(FJobs[J]).DevKey = Jb.DevKey) then
        Busy := True;
    if Busy then Continue;
    Jb.State := jsRunning;
    Jb.FThread := TJobThread.Create(Jb);
  end;
end;

procedure TJobQueue.ClearFinished;
var
  I: Integer;
begin
  for I := FJobs.Count - 1 downto 0 do
    if TJob(FJobs[I]).State in [jsDone, jsFailed, jsCancelled] then
    begin
      TJob(FJobs[I]).Free;
      FJobs.Delete(I);
    end;
  if Assigned(FOnChange) then FOnChange(Self);
end;

function TJobQueue.Count: Integer;
begin
  Result := FJobs.Count;
end;

function TJobQueue.Job(I: Integer): TJob;
begin
  Result := TJob(FJobs[I]);
end;

function TJobQueue.ActiveCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FJobs.Count - 1 do
    if TJob(FJobs[I]).State in [jsQueued, jsRunning] then
      Inc(Result);
end;

end.
