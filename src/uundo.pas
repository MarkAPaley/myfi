unit uUndo;

{ Undo for the last file operations (Ctrl+Z): rename, move, copy, Move to
  Trash, New folder, New document and Touch. Each step remembers what it did, and
  undoing checks first that things are still as it left them: nothing is
  ever overwritten to undo something. Permanent deletes cannot be undone.

  What undoing does:
    rename, move   - renames or moves the item back
    copy           - moves the copies to the Trash (so even that can be undone
                     by hand from the Trash)
    Move to Trash  - restores the items from the Trash
    new folder or document - moves it to the Trash
    touch          - puts the old modified time back, unless the item was
                     changed again since }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, DateUtils, uUtils, uPlatform, uFileItems;

type
  TUndoKind = (ukRename, ukMove, ukCopy, ukTrash, ukCreate, ukTouch);

  TUndoStep = class
  public
    Kind: TUndoKind;
    { MakePair(A, B) each. rename, move: Old, New;  copy: Source, Copy;
      trash: Original, '';  create: Path, '';
      touch: Path, 'OldATime,OldMTime,NewMTime' (raw stamps) }
    Pairs: TStringList;
    Title: string;
    When: TDateTime;        // trash: when the items went in (a little before)
    constructor Create(AKind: TUndoKind; const ATitle: string);
    destructor Destroy; override;
  end;

  TUndoStack = class
  private
    FSteps: TList;
  public
    constructor Create;
    function Count: Integer;
    function Peek: TUndoStep;            // nil when empty
    function Pop: TUndoStep;             // the caller frees it
    procedure Push(AStep: TUndoStep);    // takes ownership
    destructor Destroy; override;
  end;

const
  MaxUndoSteps = 50;

{ Reverses AStep as far as it can. Folders that changed are added to ADirs;
  what could not be undone, and why, to AErrors. Items that must go back to
  another drive are added to AMoveBack as MakePair(Item, DestinationFolder), for the
  caller to queue as (verified) move jobs. }
procedure UndoStep(AStep: TUndoStep; ADirs, AErrors, AMoveBack: TStrings);

{ Renames a set of items at once, MakePair(Old, New) (full paths). Two
  phases through temporary names, so swaps and chains (a->b, b->c) work. A
  new name may be taken only by another item of the set. If anything fails,
  every item already renamed is put back and the result is False. ADone
  receives the pairs that were renamed (unchanged ones are skipped). }
function RenameSet(APairs, ADone, AErrors: TStrings): Boolean;

implementation

constructor TUndoStep.Create(AKind: TUndoKind; const ATitle: string);
begin
  inherited Create;
  Kind := AKind;
  Title := ATitle;
  When := IncSecond(Now, -2);
  Pairs := TStringList.Create;
end;

destructor TUndoStep.Destroy;
begin
  Pairs.Free;
  inherited Destroy;
end;

constructor TUndoStack.Create;
begin
  inherited Create;
  FSteps := TList.Create;
end;

function TUndoStack.Count: Integer;
begin
  Result := FSteps.Count;
end;

function TUndoStack.Peek: TUndoStep;
begin
  if FSteps.Count = 0 then Exit(nil);
  Result := TUndoStep(FSteps[FSteps.Count - 1]);
end;

function TUndoStack.Pop: TUndoStep;
begin
  Result := Peek;
  if Result <> nil then FSteps.Delete(FSteps.Count - 1);
end;

procedure TUndoStack.Push(AStep: TUndoStep);
begin
  if (AStep = nil) or (AStep.Pairs.Count = 0) then
  begin
    AStep.Free;
    Exit;
  end;
  FSteps.Add(AStep);
  while FSteps.Count > MaxUndoSteps do
  begin
    TUndoStep(FSteps[0]).Free;
    FSteps.Delete(0);
  end;
end;

destructor TUndoStack.Destroy;
var
  I: Integer;
begin
  for I := 0 to FSteps.Count - 1 do
    TUndoStep(FSteps[I]).Free;
  FSteps.Free;
  inherited Destroy;
end;

function RenameSet(APairs, ADone, AErrors: TStrings): Boolean;
var
  Olds, News, Temps: TStringList;
  I, K, Moved: Integer;
  O, N, T: string;
begin
  Result := False;
  Olds := TStringList.Create;
  News := TStringList.Create;
  Temps := TStringList.Create;
  try
    for I := 0 to APairs.Count - 1 do
    begin
      O := PairFirst(APairs[I]);
      N := PairSecond(APairs[I]);
      if O = N then Continue;
      Olds.Add(O);
      News.Add(N);
    end;
    // Every target must be free, or about to be freed by this same set.
    for I := 0 to News.Count - 1 do
    begin
      if not PathExistsL(Olds[I]) then
      begin
        AErrors.Add('"' + ExtractFileName(Olds[I]) + '" is no longer there.');
        Exit;
      end;
      if PathExistsL(News[I]) and (Olds.IndexOf(News[I]) < 0) and
         not SameText(News[I], Olds[I]) then
      begin
        AErrors.Add('"' + ExtractFileName(News[I]) + '" already exists.');
        Exit;
      end;
    end;
    // Phase 1: every item to a temporary name beside it.
    Moved := 0;
    for I := 0 to Olds.Count - 1 do
    begin
      K := 0;
      repeat
        T := CombinePath(ExtractFileDir(Olds[I]), Format('.myfi-rename-%d-%d', [I, K]));
        Inc(K);
      until not PathExistsL(T);
      if not RenameEntry(Olds[I], T) then
      begin
        AErrors.Add('Cannot rename "' + ExtractFileName(Olds[I]) + '": ' + LastErrorText);
        for K := Moved - 1 downto 0 do RenameEntry(Temps[K], Olds[K]);
        Exit;
      end;
      Temps.Add(T);
      Inc(Moved);
    end;
    // Phase 2: temporary names to the new ones.
    for I := 0 to Temps.Count - 1 do
      if not RenameEntry(Temps[I], News[I]) then
      begin
        AErrors.Add('Cannot rename "' + ExtractFileName(Olds[I]) + '" to "' +
          ExtractFileName(News[I]) + '": ' + LastErrorText);
        for K := I - 1 downto 0 do RenameEntry(News[K], Temps[K]);
        for K := 0 to Temps.Count - 1 do RenameEntry(Temps[K], Olds[K]);
        Exit;
      end;
    for I := 0 to Olds.Count - 1 do
      ADone.Add(MakePair(Olds[I], News[I]));
    Result := True;
  finally
    Temps.Free;
    News.Free;
    Olds.Free;
  end;
end;

procedure UndoStep(AStep: TUndoStep; ADirs, AErrors, AMoveBack: TStrings);
var
  Back, Done: TStringList;
  ToTrash: TStringList;
  I: Integer;
  A, B, T, Err: string;

  function Name(const P: string): string;
  begin
    Result := '"' + ExtractFileName(ExcludeTrailingPathDelimiter(P)) + '"';
  end;

  procedure Touched(const P: string);
  begin
    ADirs.Add(ExtractFileDir(ExcludeTrailingPathDelimiter(P)));
  end;

  { Puts AFrom back at ATo, if ATo is free. AMayMove: when a rename cannot
    (another drive), hand it to the caller as a move job. }
  procedure PutBack(const AFrom, ATo: string; AMayMove: Boolean);
  begin
    if PathExistsL(ATo) then
    begin
      AErrors.Add(Name(ATo) + ' is in ' + ExtractFileDir(ATo) +
        ' again; it was left as it is.');
      Exit;
    end;
    if not ForceDirectories(ExtractFileDir(ATo)) then
    begin
      AErrors.Add('Cannot recreate ' + ExtractFileDir(ATo) + ': ' + LastErrorText);
      Exit;
    end;
    if RenameEntry(AFrom, ATo) then
    begin
      Touched(AFrom);
      Touched(ATo);
      ForgetTrashed(AFrom);
    end
    else if AMayMove then
      AMoveBack.Add(MakePair(AFrom, ExtractFileDir(ATo)))
    else
      AErrors.Add('Cannot put back ' + Name(ATo) + ': ' + LastErrorText);
  end;

  { Puts the old times back on AP, if its modified time is still the one
    the touch gave it: a file changed since is left as it is. }
  procedure UndoTouch(const AP, ATimes: string);
  var
    Parts: TStringList;
    Info: TFileInfo;
  begin
    Parts := TStringList.Create;
    try
      Parts.StrictDelimiter := True;
      Parts.CommaText := ATimes;
      if Parts.Count <> 3 then Exit;
      if not FileInfo(AP, Info) then
        AErrors.Add(Name(AP) + ' is no longer in ' + ExtractFileDir(AP) + '.')
      else if Info.RawMTime <> StrToInt64(Parts[2]) then
        AErrors.Add(Name(AP) + ' has changed since; its time was left as it is.')
      else if SetRawTimes(AP, StrToInt64(Parts[0]), StrToInt64(Parts[1])) then
        Touched(AP)
      else
        AErrors.Add('Cannot set the time of ' + Name(AP) + ': ' + LastErrorText);
    finally
      Parts.Free;
    end;
  end;

begin
  ToTrash := TStringList.Create;
  try
    // Renames go back all together, so a batch that swapped names undoes too.
    if AStep.Kind = ukRename then
    begin
      Back := TStringList.Create;
      Done := TStringList.Create;
      try
        for I := 0 to AStep.Pairs.Count - 1 do
          Back.Add(MakePair(PairSecond(AStep.Pairs[I]), PairFirst(AStep.Pairs[I])));
        if RenameSet(Back, Done, AErrors) then
          for I := 0 to Done.Count - 1 do
            Touched(PairFirst(Done[I]));
      finally
        Done.Free;
        Back.Free;
      end;
      Exit;
    end;
    for I := 0 to AStep.Pairs.Count - 1 do
    begin
      A := PairFirst(AStep.Pairs[I]);
      B := PairSecond(AStep.Pairs[I]);
      case AStep.Kind of
        ukMove:
          if not PathExistsL(B) then
            AErrors.Add(Name(B) + ' is no longer in ' + ExtractFileDir(B) + '.')
          else
            PutBack(B, A, AStep.Kind = ukMove);
        ukCopy:
          if PathExistsL(B) then
            ToTrash.Add(B);
        ukCreate:
          if PathExistsL(A) then
            ToTrash.Add(A);
        ukTouch:
          UndoTouch(A, B);
        ukTrash:
          begin
            T := FindTrashed(A, AStep.When);
            if T = '' then
              AErrors.Add(Name(A) + ' is no longer in the Trash.')
            else
              PutBack(T, A, True);
          end;
      else ;   // ukRename was handled above
      end;
    end;
    if ToTrash.Count > 0 then
    begin
      if TrashPaths(ToTrash, Err) then
        for I := 0 to ToTrash.Count - 1 do
          Touched(ToTrash[I])
      else
        AErrors.Add('Could not move to Trash: ' + Err);
    end;
  finally
    ToTrash.Free;
  end;
end;

end.
