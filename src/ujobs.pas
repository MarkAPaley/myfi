unit uJobs;

{ The job queue. Every long operation (copy, move, compress, extract, test)
  runs here, off the UI thread. Jobs are grouped by destination device: one
  job at a time per device (no head-thrashing on spinning disks), while jobs
  on different devices run in parallel.

  Copies are verified: the source is hashed while it is read, the
  destination is flushed and evicted from the page cache, then read back from
  disk and compared (on Windows the read-back bypasses the cache). Each file
  is written under a temporary name and renamed into place only after it
  verifies, so a failed copy never damages an existing file. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, Process, uOwned, uUtils, uPlatform,
  uHash, uSettings;

type
  TJobState = (jsQueued, jsRunning, jsDone, jsFailed, jsCancelled);
  TConflictChoice = (ccOverwrite, ccSkip, ccKeepBoth, ccCancel);

  TJob = class;
  TJobEvent = procedure(AJob: TJob) of object;
  TConflictEvent = function(AJob: TJob; const ADest: String;
    out AApplyToAll: Boolean): TConflictChoice of object;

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
    FAskAll: Boolean;
    FAskAnswer: TConflictChoice;
    // conflict hand-off to the UI thread
    FAskDest: String;
    FDetail: String;
    FLock: TCriticalSection;
    FThread: TJobThread;
    procedure DoAsk;
    procedure FinishedInMain;
    function GetDetail: String;
    procedure SetDetail(const AValue: String);

  protected
    procedure AddError(const AMsg: String);
    function AskConflict(const ADest: String;
      out AAll: Boolean): TConflictChoice;
    procedure Run; virtual; abstract;
    function WaitIfPaused: Boolean;     // False when cancelled

  public
    CancelRequested: Boolean;
    DevKey: QWord;
    Errors: TStringList;
    OnConflict: TConflictEvent;
    OnFinished: TJobEvent;
    Paused: Boolean;
    ResultDir: String;       // folder to refresh when done
    ResultName: String;      // item to put the cursor on when done
    State: TJobState;
    Summary: String;
    Tag: PtrInt;
    Title: String;
    Total, Done: int64;              // progress units (bytes, or percent)
    constructor Create;
    function ProgressText: String;
    destructor Destroy; override;
    property Detail: String read GetDetail write SetDetail;
  end;

  TCopyJob = class(TJob)
  protected
    procedure Run; override;

  public
    { The answer for every name that already exists, given up front (the
      Copy and Move dialogs); without it each clash asks. }
    ConflictPreset: Boolean;
    ConflictPresetChoice: TConflictChoice;
    DestDir: String;
    IsMove: Boolean;
    MovedFrom: TStringList;          // parent folders of moved items
    { For undo: MakePair(Source, Destination) of each item that arrived whole (for a
      move, also left its source), under its final name. Items that
      overwrote something, or merged into an existing folder, are left out:
      undo cannot give back what they replaced. }
    Results: TStringList;
    Sources: TStringList;
    { Optional, one per source: the name each gets in DestDir. With these a
      copy may go into its own folder (Duplicate). }
    TargetNames: TStringList;
    UndoJob: Boolean;                // run by Undo: not itself recorded
    VerifiedCount: Integer;          // files read back and matched
    Verify: Boolean;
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
    function ErrorFromOutput(const AOut: String): String;
    procedure Run; override;

  public
    Args: TStringList;
    Exe: String;
    ExitCode: Integer;
    Output: String;
    { The RAR a smart extract unpacks: once done, myfi offers to remove it. }
    SpentRar: String;
    WorkDir: String;
    constructor Create;
    destructor Destroy; override;
  end;

  TJobQueue = class
  private
    FClosing: Boolean;
    FJobs: TList;
    FOnChange: TNotifyEvent;
    procedure JobThreadDone(AJob: TJob);

  public
    constructor Create;
    function ActiveCount: Integer;
    procedure Add(AJob: TJob);
    procedure ClearFinished;
    function Count: Integer;
    function Job(I: Integer): TJob;
    procedure Pump;                  // starts queued jobs whose device is free
    destructor Destroy; override;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

function Find7z: String;

var
  Jobs: TJobQueue;

implementation

function Find7z: String;
begin
  Result := FindExe('7z');
  if Result = '' then Result := FindExe('7zz');
  if Result = '' then Result := FindExe('7za');
  {$IFDEF WINDOWS}
  if Result = '' then Result :=
      FindExe(CombinePath(GetEnvironmentVariable('ProgramFiles'),
      '7-Zip\7z.exe'));
  if Result = '' then Result :=
      FindExe(CombinePath(GetEnvironmentVariable('ProgramW6432'),
      '7-Zip\7z.exe'));
  if Result = '' then Result :=
      FindExe(CombinePath(GetEnvironmentVariable('ProgramFiles(x86)'),
      '7-Zip\7z.exe'));
  {$ENDIF}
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
    if FJob.CancelRequested then FJob.State := jsCancelled
    else if FJob.State = jsRunning then
    begin
      if FJob.Errors.Count > 0 then
        FJob.State := jsFailed else FJob.State := jsDone;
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

procedure TJob.AddError(const AMsg: String);
var
  Lock: TLockGuard;
begin
  Lock.Enter(FLock);
  Errors.Add(AMsg);
end;

function TJob.AskConflict(const ADest: String;
  out AAll: Boolean): TConflictChoice;
begin
  FAskDest := ADest;
  FAskAll := False;
  TThread.Synchronize(FThread, @DoAsk);
  AAll := FAskAll;
  Result := FAskAnswer;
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

procedure TJob.FinishedInMain;
begin
  // Runs in the main thread, after the worker's Execute has returned.
  if FThread <> nil then
  begin
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
  if Jobs <> nil then Jobs.JobThreadDone(Self);
end;

function TJob.GetDetail: String;
var
  Lock: TLockGuard;
begin
  Lock.Enter(FLock);
  Result := FDetail;
  UniqueString(Result);
end;

function TJob.ProgressText: String;
begin
  if Total > 0 then Result := Format('%d%%', [Round(Done * 100 / Total)])
  else
    Result := '';
end;

procedure TJob.SetDetail(const AValue: String);
var
  Lock: TLockGuard;
begin
  Lock.Enter(FLock);
  FDetail := AValue;
  UniqueString(FDetail);
end;

function TJob.WaitIfPaused: Boolean;
begin
  while Paused and not CancelRequested do Sleep(100);
  Result := not CancelRequested;
end;

destructor TJob.Destroy;
begin
  Errors.Free;
  FLock.Free;
  inherited Destroy;
end;

{ ---------- TCopyJob ---------- }

const
  ChunkSize = 1024 * 1024;     // a multiple of UncachedAlign

type
  TPlanKind = (pkDir, pkFile, pkLink);
  TPlanEntry = record
    Kind: TPlanKind;
    Src, Dst: String;
    Size: int64;
    Info: TFileInfo;         // permissions / attributes and dates to copy
    Copied: Boolean;
    Replaced: Boolean;       // overwrote or merged into something there
  end;

constructor TCopyJob.Create;
begin
  inherited Create;
  Sources := TStringList.Create;
  TargetNames := TStringList.Create;
  Results := TStringList.Create;
  MovedFrom := TStringList.Create;
  MovedFrom.Sorted := True;
  MovedFrom.Duplicates := dupIgnore;
  Verify := True;
end;

procedure TCopyJob.Run;
var
  Plan: array of TPlanEntry;
  PlanCount: Integer;
  LogLines: TStringList;
  ConflictAll: Boolean;
  ConflictAllChoice: TConflictChoice;
  Bufs: array[0..1] of pbyte;
  // used in turn: one is hashed while the other fills
  Pipe: TPipedHasher;
  Overwrote: Boolean;      // set by Resolve: the last answer was Overwrite
  Landed: TStringList;     // what this job has put in DestDir so far
  InPlace: Boolean;        // DestDir cannot rename (a phone): no .myfi-part

  procedure AddPlan(AKind: TPlanKind; const ASrc, ADst: String;
  const St: TFileInfo);
  begin
    if PlanCount = Length(Plan) then SetLength(Plan, PlanCount * 2 + 64);
    Plan[PlanCount].Kind := AKind;
    Plan[PlanCount].Src := ASrc;
    Plan[PlanCount].Dst := ADst;
    Plan[PlanCount].Size := St.Size;
    Plan[PlanCount].Info := St;
    Plan[PlanCount].Copied := False;
    Plan[PlanCount].Replaced := False;
    if AKind = pkFile then Inc(Total, St.Size * (1 + Ord(Verify)));
    Inc(PlanCount);
  end;

  procedure Enumerate(const ASrc, ADst: String);
  var
    St: TFileInfo;
    Entries: TDirEntries;
    Err: String;
    I: Integer;
  begin
    if CancelRequested then Exit;
    if not LInfo(ASrc, St, False) then
    begin
      AddError('Cannot read ' + ASrc + ': ' + LastErrorText);
      Exit;
    end;
    if St.IsLink then AddPlan(pkLink, ASrc, ADst, St)
    else if St.IsDir then
    begin
      AddPlan(pkDir, ASrc, ADst, St);
      if not ReadDirEntries(ASrc, Entries, Err) then
      begin
        AddError('Cannot open folder ' + ASrc + ': ' + Err);
        Exit;
      end;
      for I := 0 to High(Entries) do
        Enumerate(CombinePath(ASrc, Entries[I].Name),
          CombinePath(ADst, Entries[I].Name));
    end
    else if St.IsFile then AddPlan(pkFile, ASrc, ADst, St)
    else
      AddError('Skipped special file ' + ASrc);
  end;

  { Did this job put ADst there itself, or a folder it is in? }
  function LandedHere(const ADst: String): Boolean;
  var
    P: String;
  begin
    Result := False;
    P := ADst;
    while Length(P) > Length(DestDir) do
    begin
      if Landed.IndexOf(P) >= 0 then Exit(True);
      P := ExtractFileDir(P);
    end;
  end;

  function Resolve(const ADst: String; out AFinal: String): Boolean;
  var
    Choice: TConflictChoice;
    All: Boolean;
  begin
    AFinal := ADst;
    Result := True;
    Overwrote := False;
    if not PathExistsL(ADst) then Exit;     // no conflict
    if ConflictAll then
    begin
      Choice := ConflictAllChoice;
      // Sources from different folders can share a name (Find results):
      // "overwrite all" must not make one of them replace another.
      if (Choice = ccOverwrite) and LandedHere(ADst) then Choice := ccKeepBoth;
    end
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
      ccOverwrite: Overwrote := True;
      ccSkip: Result := False;
      ccKeepBoth: AFinal :=
          UniqueName(ExtractFileDir(ADst), ExtractFileName(ADst));
      ccCancel:
      begin
        CancelRequested := True;
        Result := False;
      end;
    end;
  end;

  function HashFd(FD: THandle; out AHash: String): Boolean;
  var
    H: TMultiHasher;
    N: LongInt;
    K: Integer;
  begin
    Result := False;
    H := TMultiHasher.Create([haSHA256]);
    K := 0;
    try
      repeat
        if not WaitIfPaused then Exit;
        N := FileRead(FD, Bufs[K]^, ChunkSize);
        if N < 0 then Exit;
        Pipe.Post(H, Bufs[K]^, N);
        K := 1 - K;
        Inc(Done, N);
      until N = 0;
      Pipe.Wait;
      AHash := H.Digest(haSHA256);
      Result := True;
    finally
      Pipe.Wait;           // the helper thread may still hold H
      H.Free;
    end;
  end;

  function CopyFile(var AEntry: TPlanEntry; const ADst: String): Boolean;
  var
    FIn, FOut: THandle;
    Tmp, SrcHash, DstHash, Status: String;
    N, W, Off: LongInt;
    K: Integer;
    H: TMultiHasher;

    procedure Abandon;
    begin
      if FOut <> feInvalidHandle then
      begin
        FileClose(FOut);
        FOut := feInvalidHandle;
      end;
      DeleteEntry(Tmp);
    end;

  begin
    Result := False;
    // Where nothing can be renamed, the copy is written under its own name,
    // and a failed or mismatched copy is removed all the same.
    if InPlace then Tmp := ADst
    else
      Tmp := CombinePath(ExtractFileDir(ADst), '.' +
        ExtractFileName(ADst) + '.myfi-part');
    FIn := OpenRead(AEntry.Src);
    if FIn = feInvalidHandle then
    begin
      AddError('Cannot read ' + AEntry.Src + ': ' + LastErrorText);
      Exit;
    end;
    H := TMultiHasher.Create([haSHA256]);
    K := 0;
    FOut := feInvalidHandle;
    try
      // Overwrite chosen: in place, the old file has to go first.
      if InPlace and PathExistsL(ADst) and not DeleteEntry(ADst) then
      begin
        AddError('Cannot replace ' + ADst + ': ' + LastErrorText);
        Exit;
      end;
      FOut := CreateWrite(Tmp, &600);
      if FOut = feInvalidHandle then
      begin
        AddError('Cannot write ' + ADst + ': ' + LastErrorText);
        Exit;
      end;
      repeat
        if not WaitIfPaused then
        begin
          Abandon;
          Exit;
        end;
        N := FileRead(FIn, Bufs[K]^, ChunkSize);
        if N < 0 then
        begin
          AddError('Read error in ' + AEntry.Src + ': ' + LastErrorText);
          Abandon;
          Exit;
        end;
        // Hashed on the helper thread while this thread writes it out.
        Pipe.Post(H, Bufs[K]^, N);
        Off := 0;
        while Off < N do
        begin
          W := FileWrite(FOut, Bufs[K][Off], N - Off);
          if W <= 0 then
          begin
            AddError('Write error in ' + ADst + ': ' + LastErrorText);
            Abandon;
            Exit;
          end;
          Inc(Off, W);
        end;
        Inc(Done, N);
        K := 1 - K;
      until N = 0;
      Pipe.Wait;
      SrcHash := H.Digest(haSHA256);
      if not FlushToDisk(FOut) then
      begin
        AddError('Could not flush ' + ADst + ' to disk: ' + LastErrorText);
        Abandon;
        Exit;
      end;
      // Drop the cached pages so the verify pass really reads the disk.
      DropCache(FOut);
      FileClose(FOut);
      FOut := feInvalidHandle;
      Status := 'COPIED';
      if Verify then
      begin
        Detail := 'verifying ' + ExtractFileName(AEntry.Src);
        FOut := OpenReadUncached(Tmp);
        if FOut = feInvalidHandle then
        begin
          AddError('Cannot re-read ' + ADst + ' to verify');
          DeleteEntry(Tmp);
          Exit;
        end;
        if not HashFd(FOut, DstHash) then
        begin
          Abandon;
          if not CancelRequested then
            AddError('Verify read failed for ' + ADst);
          Exit;
        end;
        FileClose(FOut);
        FOut := feInvalidHandle;
        if DstHash <> SrcHash then
        begin
          AddError('VERIFY MISMATCH: ' + ADst +
            ' (copy removed; source untouched)');
          LogLines.Add(Format('%s'#9'MISMATCH'#9'%d'#9'%s'#9'%s -> %s',
            [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now),
            AEntry.Size, SrcHash, AEntry.Src, ADst]));
          DeleteEntry(Tmp);
          Exit;
        end;
        Status := 'VERIFIED';
        Inc(VerifiedCount);
      end;
      // Dates before permissions: a read-only file may refuse new dates.
      // A phone takes neither, and the copy is already in place.
      if not InPlace then
      begin
        SetRawTimes(Tmp, AEntry.Info.RawATime, AEntry.Info.RawMTime);
        ApplyModeAndAttrs(Tmp, AEntry.Info);
        if not RenameEntry(Tmp, ADst) then
        begin
          AddError('Cannot put ' + ADst + ' in place: ' + LastErrorText);
          DeleteEntry(Tmp);
          Exit;
        end;
      end;
      LogLines.Add(Format('%s'#9'%s'#9'%d'#9'%s'#9'%s -> %s',
        [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), Status,
        AEntry.Size, SrcHash, AEntry.Src, ADst]));
      Result := True;
    finally
      Pipe.Wait;           // the helper thread may still hold H
      if FOut <> feInvalidHandle then FileClose(FOut);
      FileClose(FIn);
      H.Free;
    end;
  end;

  procedure WriteLog;
  var
    FS: TFileStream;
    LogName, Text: String;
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
      on E: Exception do AddError('Could not write copy log: ' + E.Message);
    end;
  end;

var
  I, J, N: Integer;
  SrcDev, DstDev: QWord;
  Name, Dst, Final: String;
  St: TFileInfo;
  Target: String;
  CanDelete: Boolean;
  Remap: TStringList;
  Top: TStringList;
  RawBuf: array[0..1] of Pointer;
begin
  State := jsRunning;
  PlanCount := 0;
  ConflictAll := ConflictPreset;
  if ConflictPreset then ConflictAllChoice := ConflictPresetChoice
  else
    ConflictAllChoice := ccSkip;
  LogLines := TStringList.Create;
  Remap := TStringList.Create;
  Top := TStringList.Create;
  Landed := TStringList.Create;
  {$IFDEF UNIX}
  Landed.CaseSensitive := True;
  {$ENDIF}
  Landed.Sorted := True;
  // Aligned, as unbuffered reads on Windows require.
  GetMem(RawBuf[0], ChunkSize + UncachedAlign);
  GetMem(RawBuf[1], ChunkSize + UncachedAlign);
  Bufs[0] := pbyte(Align(RawBuf[0], UncachedAlign));
  Bufs[1] := pbyte(Align(RawBuf[1], UncachedAlign));
  Pipe := TPipedHasher.Create;
  try
    DstDev := StatDev(DestDir);
    InPlace := not RenameWorksIn(DestDir);
    for I := 0 to Sources.Count - 1 do
    begin
      if PathIsUnder(NormalizeDir(DestDir), NormalizeDir(Sources[I])) then
      begin
        AddError('Cannot copy a folder into itself: ' + Sources[I]);
        Continue;
      end;
      if SamePath(ExtractFileDir(Sources[I]), DestDir) and
        (TargetNames.Count = 0) then
      begin
        AddError('Source and destination are the same folder: ' + Sources[I]);
        Continue;
      end;
      if TargetNames.Count = Sources.Count then
        Top.AddObject(Sources[I], TObject(PtrInt(I)))
      else
        Top.AddObject(Sources[I], TObject(PtrInt(-1)));
    end;

    // Fast path: a move within one device is just a rename (not on a phone).
    if IsMove and not InPlace then
    begin
      for I := Top.Count - 1 downto 0 do
      begin
        if not LInfo(Top[I], St) then Continue;
        SrcDev := St.Dev;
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
        if (Final = Dst) and DirectoryExists(Dst) and St.IsDir then
          Continue;  // merging into an existing folder: use the copy path
        if RenameEntry(Top[I], Final) then
        begin
          Landed.Add(Final);
          if not Overwrote then Results.Add(MakePair(Top[I], Final));
          MovedFrom.Add(NormalizeDir(ExtractFileDir(NormalizeDir(Top[I]))));
          LogLines.Add(Format('%s'#9'MOVED'#9'-'#9'-'#9'%s -> %s',
            [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), Top[I], Final]));
          Top.Delete(I);
        end;
      end;
    end;

    // Everything else is copied (and for moves, deleted after verifying).
    for I := 0 to Top.Count - 1 do if PtrInt(Top.Objects[I]) >= 0 then
        Enumerate(Top[I], CombinePath(DestDir, TargetNames[PtrInt(Top.Objects[I])]))
      else
        Enumerate(Top[I], CombinePath(DestDir,
          ExtractFileName(NormalizeDir(Top[I]))));
    if CancelRequested then Exit;

    for I := 0 to PlanCount - 1 do
    begin
      if not WaitIfPaused then Break;
      // Apply a "keep both" rename of a parent folder to its children.
      Dst := Plan[I].Dst;
      for J := 0 to Remap.Count - 1 do if PathIsUnder(Dst, Remap.Names[J]) then
        begin
          Dst := Remap.ValueFromIndex[J] +
            Copy(Dst, Length(Remap.Names[J]) + 1, MaxInt);
          Break;
        end;
      Detail := ExtractFileName(Plan[I].Src);
      case Plan[I].Kind of
        pkDir:
        begin
          if DirectoryExists(Dst) then
          begin
            Plan[I].Copied := True;       // merge into the existing folder
            Plan[I].Replaced := True;
            Plan[I].Dst := Dst;
          end
          else
          begin
            if PathExistsL(Dst) then
            begin
              if not Resolve(Dst, Final) then Continue;
              if Final <> Dst then
              begin
                Remap.Add(Dst + '=' + Final);
                Dst := Final;
              end
              else
              begin
                DeleteEntry(Dst);
                Plan[I].Replaced := True;
              end;
            end;
            if MakeDir(Dst, (Plan[I].Info.Mode and &7777) or &700) then
            begin
              Plan[I].Copied := True;
              Plan[I].Dst := Dst;
              Landed.Add(Dst);
            end
            else
              AddError('Cannot create folder ' + Dst + ': ' + LastErrorText);
          end;
        end;
        pkLink:
        begin
          Target := ReadLinkTarget(Plan[I].Src);
          if Resolve(Dst, Final) then
          begin
            if Final = Dst then DeleteEntry(Dst);
            Plan[I].Replaced := Overwrote;
            Plan[I].Dst := Final;
            if MakeLink(Target, Final, Plan[I].Info.LinkToDir) then
            begin
              Plan[I].Copied := True;
              Landed.Add(Final);
            end
            else
              AddError('Cannot create link ' + Final + ': ' + LastErrorText);
          end;
        end;
        pkFile:
          if Resolve(Dst, Final) then
          begin
            Plan[I].Replaced := Overwrote;
            Plan[I].Dst := Final;
            Plan[I].Copied := CopyFile(Plan[I], Final);
            if Plan[I].Copied then Landed.Add(Final);
          end
          else
            Inc(Done, Plan[I].Size * (1 + Ord(Verify)));
      end;
      if CancelRequested then Break;
    end;

    // Folder dates and permissions go on last, deepest first: writing the
    // contents changes a folder's date, and a read-only folder would block
    // its own contents.
    for I := PlanCount - 1 downto 0 do
      if (Plan[I].Kind = pkDir) and Plan[I].Copied and not InPlace then
      begin
        SetRawTimes(Plan[I].Dst, Plan[I].Info.RawATime, Plan[I].Info.RawMTime);
        ApplyModeAndAttrs(Plan[I].Dst, Plan[I].Info);
      end;

    if IsMove and not CancelRequested then
    begin
      for I := 0 to PlanCount - 1 do
        if Plan[I].Copied and (Plan[I].Kind <> pkDir) then DeleteEntry(Plan[I].Src);
      // Folders deepest first; rmdir leaves any folder that still holds a
      // skipped or failed file.
      for I := PlanCount - 1 downto 0 do if Plan[I].Kind = pkDir then
          RemoveEmptyDir(Plan[I].Src);
      for I := 0 to Top.Count - 1 do
      begin
        CanDelete := not PathExistsL(Top[I]);
        if CanDelete then
          MovedFrom.Add(NormalizeDir(ExtractFileDir(NormalizeDir(Top[I]))));
      end;
    end;

    // Top-level items that arrived whole, for undo.
    for I := 0 to PlanCount - 1 do
      if Plan[I].Copied and not Plan[I].Replaced and
        (Top.IndexOf(Plan[I].Src) >= 0) and not
        (IsMove and PathExistsL(Plan[I].Src)) then
        Results.Add(MakePair(Plan[I].Src, Plan[I].Dst));

    // Shown beside the finished job's mark. A move within one drive is a
    // rename: nothing is copied, so there is nothing to verify.
    N := 0;
    for I := 0 to PlanCount - 1 do
      if Plan[I].Copied and (Plan[I].Kind = pkFile) then Inc(N);
    if N > 0 then if not Verify then Summary := 'not verified'
      else if VerifiedCount = 1 then
        Summary := 'verified: the copy''s SHA-256 matches the original'
      else if VerifiedCount > 1 then
        Summary := Format('verified: all %d copies match their originals'' SHA-256',
          [VerifiedCount]);
  finally
    WriteLog;
    Pipe.Free;
    FreeMem(RawBuf[0]);
    FreeMem(RawBuf[1]);
    Top.Free;
    Landed.Free;
    Remap.Free;
    LogLines.Free;
    Detail := '';
  end;
end;

destructor TCopyJob.Destroy;
begin
  Sources.Free;
  TargetNames.Free;
  Results.Free;
  MovedFrom.Free;
  inherited Destroy;
end;

{ ---------- TDeleteJob ---------- }

constructor TDeleteJob.Create;
begin
  inherited Create;
  Paths := TStringList.Create;
end;

procedure TDeleteJob.Run;
var
  Entries: TStringList;   // Objects: 1 = folder

  procedure Collect(const P: String);
  var
    St: TFileInfo;
    Kids: TDirEntries;
    Err: String;
    I: Integer;
  begin
    if CancelRequested then Exit;
    if not LInfo(P, St, False) then Exit;
    if St.IsDir then
    begin
      if ReadDirEntries(P, Kids, Err) then for I := 0 to High(Kids) do
          Collect(CombinePath(P, Kids[I].Name));
      Entries.AddObject(P, TObject(PtrInt(1)));   // after its contents
    end
    else
      Entries.AddObject(P, nil);
  end;

var
  I: Integer;
  R: Boolean;
begin
  State := jsRunning;
  Entries := TStringList.Create;
  try
    for I := 0 to Paths.Count - 1 do Collect(Paths[I]);
    Total := Entries.Count;
    for I := 0 to Entries.Count - 1 do
    begin
      if not WaitIfPaused then Exit;
      Detail := ExtractFileName(Entries[I]);
      if Entries.Objects[I] <> nil then R := RemoveEmptyDir(Entries[I])
      else
        R := DeleteEntry(Entries[I]);
      if not R then AddError('Could not delete ' + Entries[I] +
          ': ' + LastErrorText);
      Done := I + 1;
    end;
  finally
    Entries.Free;
    Detail := '';
  end;
end;

destructor TDeleteJob.Destroy;
begin
  Paths.Free;
  inherited Destroy;
end;

constructor TProcessJob.Create;
begin
  inherited Create;
  Args := TStringList.Create;
  Total := 100;
end;

{ ---------- TProcessJob ---------- }

function TProcessJob.ErrorFromOutput(const AOut: String): String;
var
  SL: TStringList;
  SLOwner: specialize TOwned<TStringList>;
  I: Integer;
  L: String;
begin
  // Keep the lines 7z or tar mark as errors; drop banner and progress noise.
  Result := '';
  SL := SLOwner.Own(TStringList.Create);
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
  if Result = '' then Result :=
      Format('%s exited with code %d.', [ExtractFileName(Exe), ExitCode]);
end;

procedure TProcessJob.Run;
var
  P: TProcess;
  POwner: specialize TOwned<TProcess>;
  Buf: array[0..4095] of char;
  N, I, J, Pct: Integer;
  Acc: String;
  Stopped: Boolean;
begin
  State := jsRunning;
  Acc := '';
  Stopped := False;
  P := POwner.Own(TProcess.Create(nil));
  P.Executable := Exe;
  if FindExe(Exe) <> '' then P.Executable := FindExe(Exe);
  P.Parameters.Assign(Args);
  if WorkDir <> '' then P.CurrentDirectory := WorkDir;
  P.Options := [poUsePipes, poStderrToOutPut {$IFDEF WINDOWS},
    poNoConsole{$ENDIF}];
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
      PauseProcess(P);
      while Paused and not CancelRequested do Sleep(100);
      ResumeProcess(P);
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
        for I := Length(Acc) downto 1 do if Acc[I] = '%' then
          begin
            J := I - 1;
            while (J >= 1) and (Acc[J] in ['0'..'9']) do Dec(J);
            if (J < I - 1) and TryStrToInt(
              Copy(Acc, J + 1, I - J - 1), Pct) then
            begin
              Done := Pct;
              Break;
            end;
          end;
      end;
    end
    else if P.Running then Sleep(50);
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
end;

destructor TProcessJob.Destroy;
begin
  Args.Free;
  inherited Destroy;
end;

{ ---------- TJobQueue ---------- }

constructor TJobQueue.Create;
begin
  inherited Create;
  FJobs := TList.Create;
end;

function TJobQueue.ActiveCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FJobs.Count - 1 do
    if TJob(FJobs[I]).State in [jsQueued, jsRunning] then Inc(Result);
end;

procedure TJobQueue.Add(AJob: TJob);
begin
  FJobs.Add(AJob);
  Pump;
  if Assigned(FOnChange) then FOnChange(Self);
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

procedure TJobQueue.JobThreadDone(AJob: TJob);
begin
  if FClosing then Exit;
  Pump;
  if Assigned(FOnChange) then FOnChange(Self);   // show the final state first
  if Assigned(AJob.OnFinished) then AJob.OnFinished(AJob);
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
      if (TJob(FJobs[J]).State = jsRunning) and (TJob(FJobs[J]).DevKey = Jb.DevKey)
      then Busy := True;
    if Busy then Continue;
    Jb.State := jsRunning;
    Jb.FThread := TJobThread.Create(Jb);
  end;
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

end.
