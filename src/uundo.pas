unit uUndo;

{ Undo for the last file operations (Ctrl+Z): rename, move, copy, Move to
  Trash, New folder and New document. Each step remembers what it did, and
  undoing checks first that things are still as it left them: nothing is
  ever overwritten to undo something. Permanent deletes cannot be undone.

  What undoing does:
    rename, move   - renames or moves the item back
    copy           - moves the copies to the Trash (so even that can be undone
                     by hand from the Trash)
    Move to Trash  - restores the items from the Trash
    new folder or document - moves it to the Trash }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, DateUtils, uUtils, uPlatform, uFileItems;

type
  TUndoKind = (ukRename, ukMove, ukCopy, ukTrash, ukCreate);

  TUndoStep = class
  public
    Kind: TUndoKind;
    { rename, move: Old=New;  copy: Source=Copy;  trash: Original=;
      create: Path= }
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
  another drive are added to AMoveBack as Item=DestinationFolder, for the
  caller to queue as (verified) move jobs. }
procedure UndoStep(AStep: TUndoStep; ADirs, AErrors, AMoveBack: TStrings);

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

procedure UndoStep(AStep: TUndoStep; ADirs, AErrors, AMoveBack: TStrings);
var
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
      AMoveBack.Add(AFrom + '=' + ExtractFileDir(ATo))
    else
      AErrors.Add('Cannot put back ' + Name(ATo) + ': ' + LastErrorText);
  end;

begin
  ToTrash := TStringList.Create;
  try
    for I := 0 to AStep.Pairs.Count - 1 do
    begin
      A := AStep.Pairs.Names[I];
      B := AStep.Pairs.ValueFromIndex[I];
      case AStep.Kind of
        ukRename, ukMove:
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
        ukTrash:
          begin
            T := FindTrashed(A, AStep.When);
            if T = '' then
              AErrors.Add(Name(A) + ' is no longer in the Trash.')
            else
              PutBack(T, A, True);
          end;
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
