unit uBatchRename;

{ Batch rename: one dialog for many items, with a live preview.

  The new name is built in this order:
    1. Name template and Extension template, with
         [N] the old name without extension   [E] the old extension
         [C] a counter (start, step, digits)  [D] modified date yyyy-mm-dd
         [P] the parent folder's name
       Folders have no extension: their name is the Name template alone.
    2. Find and replace on the whole new name (plain text, or a regular
       expression with $1 … in the replacement), case-sensitive or not.
    3. Case: unchanged, lower, UPPER or Title Case.

  A row is a problem, and Rename stays off, when its new name is empty,
  holds a character no name may hold, repeats another new name, or is taken
  by an item that is not being renamed. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, StdCtrls, ExtCtrls, Graphics, Grids,
  Spin, Buttons, RegExpr, LazUTF8, uUtils, uPlatform, uFileItems, uDialogs;

type
  TRenameCase = (rcKeep, rcLower, rcUpper, rcTitle);

  TRenameRules = record
    NameTemplate, ExtTemplate: string;
    CounterStart, CounterStep, CounterDigits: Integer;
    Find, Replace: string;
    UseRegex, MatchCase: Boolean;
    CaseMode: TRenameCase;
  end;

{ The new name of each item (AItems holds TFileItem), in order, into ANames.
  False, with AError, when the rules themselves are wrong (a bad regular
  expression). }
function ApplyRenameRules(const ARules: TRenameRules; const ADir: string;
  AItems: TList; ANames: TStrings; out AError: string): Boolean;

{ For each new name, '' or why it cannot be used. AExisting: the names now in
  the folder. }
procedure CheckNewNames(AItems: TList; ANames, AExisting, AProblems: TStrings);

{ Shows the dialog for AItems (TFileItem, in ADir). On Rename, APairs gets
  OldPath=NewPath for every item whose name changes. }
function BatchRenameDialog(const ADir: string; AItems: TList; APairs: TStrings): Boolean;

implementation

function DefaultRules: TRenameRules;
begin
  Result.NameTemplate := '[N]';
  Result.ExtTemplate := '[E]';
  Result.CounterStart := 1;
  Result.CounterStep := 1;
  Result.CounterDigits := 1;
  Result.Find := '';
  Result.Replace := '';
  Result.UseRegex := False;
  Result.MatchCase := False;
  Result.CaseMode := rcKeep;
end;

function NameKey(const A: string): string;
begin
  {$IFDEF WINDOWS}
  Result := UTF8LowerCase(A);
  {$ELSE}
  Result := A;
  {$ENDIF}
end;

procedure CheckNewNames(AItems: TList; ANames, AExisting, AProblems: TStrings);
var
  Seen, Olds, Existing: TStringList;
  I, J: Integer;
  N: string;
begin
  AProblems.Clear;
  Seen := TStringList.Create;
  Olds := TStringList.Create;
  Existing := TStringList.Create;
  try
    Seen.Sorted := True;
    Olds.Sorted := True;
    Existing.Sorted := True;
    Seen.CaseSensitive := True;
    Olds.CaseSensitive := True;
    Existing.CaseSensitive := True;
    for I := 0 to AItems.Count - 1 do
      Olds.Add(NameKey(TFileItem(AItems[I]).Name));
    for I := 0 to AExisting.Count - 1 do
      Existing.Add(NameKey(AExisting[I]));
    // Names wanted more than once.
    for I := 0 to ANames.Count - 1 do
    begin
      N := NameKey(ANames[I]);
      if Seen.IndexOf(N) >= 0 then Seen.Objects[Seen.IndexOf(N)] := TObject(1)
      else Seen.Add(N);
    end;
    for I := 0 to ANames.Count - 1 do
    begin
      N := ANames[I];
      if N = '' then
        AProblems.Add('empty name')
      else if (N = '.') or (N = '..') or not IsNameValid(N) then
        AProblems.Add('not a valid name')
      else
      begin
        J := Seen.IndexOf(NameKey(N));
        if (J >= 0) and (Seen.Objects[J] <> nil) then
          AProblems.Add('same as another new name')
        else if (Existing.IndexOf(NameKey(N)) >= 0) and (Olds.IndexOf(NameKey(N)) < 0) then
          AProblems.Add('already exists here')
        else
          AProblems.Add('');
      end;
    end;
  finally
    Existing.Free;
    Olds.Free;
    Seen.Free;
  end;
end;

{ Plain text replace of every occurrence, optionally ignoring case. }
function ReplacePlain(const S, AFind, AReplace: string; AMatchCase: Boolean): string;
var
  Flags: TReplaceFlags;
begin
  Flags := [rfReplaceAll];
  if not AMatchCase then Include(Flags, rfIgnoreCase);
  Result := StringReplace(S, AFind, AReplace, Flags);
end;

function SameName(const A, B: string): Boolean;
begin
  {$IFDEF WINDOWS}
  Result := UTF8LowerCase(A) = UTF8LowerCase(B);
  {$ELSE}
  Result := A = B;
  {$ENDIF}
end;

function TitleCaseOf(const S: string): string;
var
  I: Integer;
  Start: Boolean;
  Ch: string;
begin
  Result := '';
  Start := True;
  I := 1;
  while I <= Length(S) do
  begin
    Ch := Copy(S, I, UTF8CodepointSize(@S[I]));
    Inc(I, Length(Ch));
    if Start then Result := Result + UTF8UpperCase(Ch)
    else Result := Result + UTF8LowerCase(Ch);
    Start := (Ch = ' ') or (Ch = '-') or (Ch = '_') or (Ch = '.') or (Ch = '(') or (Ch = '[');
  end;
end;

function ApplyRenameRules(const ARules: TRenameRules; const ADir: string;
  AItems: TList; ANames: TStrings; out AError: string): Boolean;
var
  RE: TRegExpr;
  It: TFileItem;
  I: Integer;
  Base, Ext, NewName, NewExt, Counter, Parent: string;
begin
  Result := False;
  AError := '';
  ANames.Clear;
  RE := nil;
  try
    if ARules.UseRegex and (ARules.Find <> '') then
    begin
      RE := TRegExpr.Create(ARules.Find);
      RE.ModifierI := not ARules.MatchCase;
      try
        RE.Compile;
      except
        on E: Exception do
        begin
          AError := 'The regular expression is not valid: ' + E.Message;
          Exit;
        end;
      end;
    end;
    Parent := ExtractFileName(ExcludeTrailingPathDelimiter(ADir));
    for I := 0 to AItems.Count - 1 do
    begin
      It := TFileItem(AItems[I]);
      if It.IsDir then
      begin
        Base := It.Name;
        Ext := '';
      end
      else
        SplitExt(It.Name, Base, Ext);
      Counter := IntToStr(ARules.CounterStart + I * ARules.CounterStep);
      while Length(Counter) < ARules.CounterDigits do Counter := '0' + Counter;
      NewName := ARules.NameTemplate;
      NewName := StringReplace(NewName, '[N]', Base, [rfReplaceAll, rfIgnoreCase]);
      NewName := StringReplace(NewName, '[E]', Ext, [rfReplaceAll, rfIgnoreCase]);
      NewName := StringReplace(NewName, '[C]', Counter, [rfReplaceAll, rfIgnoreCase]);
      NewName := StringReplace(NewName, '[D]', FormatDateTime('yyyy-mm-dd', It.MTime), [rfReplaceAll, rfIgnoreCase]);
      NewName := StringReplace(NewName, '[P]', Parent, [rfReplaceAll, rfIgnoreCase]);
      if not It.IsDir then
      begin
        NewExt := ARules.ExtTemplate;
        NewExt := StringReplace(NewExt, '[E]', Ext, [rfReplaceAll, rfIgnoreCase]);
        NewExt := StringReplace(NewExt, '[N]', Base, [rfReplaceAll, rfIgnoreCase]);
        NewExt := StringReplace(NewExt, '[C]', Counter, [rfReplaceAll, rfIgnoreCase]);
        if NewExt <> '' then NewName := NewName + '.' + NewExt;
      end;
      if ARules.Find <> '' then
      begin
        if RE <> nil then
          NewName := RE.Replace(NewName, ARules.Replace, True)
        else
          NewName := ReplacePlain(NewName, ARules.Find, ARules.Replace, ARules.MatchCase);
      end;
      case ARules.CaseMode of
        rcLower: NewName := UTF8LowerCase(NewName);
        rcUpper: NewName := UTF8UpperCase(NewName);
        rcTitle: NewName := TitleCaseOf(NewName);
      else ;   // rcKeep
      end;
      ANames.Add(Trim(NewName));
    end;
    Result := True;
  finally
    RE.Free;
  end;
end;

{ ---------- the dialog ---------- }

type
  TBatchRenameForm = class(TForm)
  public
    CaseCombo: TComboBox;
    Dir: string;
    Existing, NewNames, Problems: TStringList;
    Grid: TStringGrid;
    Items: TList;
    NameEdit, ExtEdit, FindEdit, ReplaceEdit: TEdit;
    OKBtn: TBitBtn;
    RegexBox, MatchCaseBox: TCheckBox;
    StartSpin, StepSpin, DigitsSpin: TSpinEdit;
    Status: TLabel;
    procedure Changed(Sender: TObject);
    procedure FormResizeEvent(Sender: TObject);
    procedure GridPrepareCanvas(Sender: TObject; ACol, ARow: Integer; AState: TGridDrawState);
    function Rules: TRenameRules;
    destructor Destroy; override;
  end;

procedure TBatchRenameForm.Changed(Sender: TObject);
var
  Err: string;
  I, Changes, Bad: Integer;
begin
  if Grid = nil then Exit;
  Grid.RowCount := 1 + Items.Count;
  if not ApplyRenameRules(Rules, Dir, Items, NewNames, Err) then
  begin
    for I := 0 to Items.Count - 1 do
    begin
      Grid.Cells[1, I + 1] := '';
      Grid.Cells[2, I + 1] := '';
    end;
    Problems.Clear;
    Status.Caption := Err;
    OKBtn.Enabled := False;
    Grid.Invalidate;
    Exit;
  end;
  CheckNewNames(Items, NewNames, Existing, Problems);
  Changes := 0;
  Bad := 0;
  for I := 0 to Items.Count - 1 do
  begin
    Grid.Cells[1, I + 1] := NewNames[I];
    Grid.Cells[2, I + 1] := Problems[I];
    if NewNames[I] <> TFileItem(Items[I]).Name then Inc(Changes);
    if Problems[I] <> '' then Inc(Bad);
  end;
  if Bad > 0 then
    Status.Caption := Format('%d name(s) cannot be used (shown in red).', [Bad])
  else if Changes = 0 then
    Status.Caption := 'No name changes yet.'
  else
    Status.Caption := Format('%d of %d item(s) will be renamed. Ctrl+Z undoes it.',
      [Changes, Items.Count]);
  OKBtn.Enabled := (Bad = 0) and (Changes > 0);
  Grid.Invalidate;
end;

procedure TBatchRenameForm.FormResizeEvent(Sender: TObject);
var
  W: Integer;
begin
  if Grid = nil then Exit;
  W := Grid.ClientWidth - Grid.ColWidths[2];
  Grid.ColWidths[0] := Max(40, W div 2);
  Grid.ColWidths[1] := Max(40, W - Grid.ColWidths[0]);
end;

procedure TBatchRenameForm.GridPrepareCanvas(Sender: TObject; ACol, ARow: Integer;
  AState: TGridDrawState);
begin
  if (ARow = 0) or (ARow - 1 >= Problems.Count) then Exit;
  if Problems[ARow - 1] <> '' then
    Grid.Canvas.Font.Color := clRed
  else if (ACol = 1) and (NewNames[ARow - 1] = TFileItem(Items[ARow - 1]).Name) then
    Grid.Canvas.Font.Color := clGrayText;   // unchanged
end;

function TBatchRenameForm.Rules: TRenameRules;
begin
  Result := DefaultRules;
  Result.NameTemplate := NameEdit.Text;
  Result.ExtTemplate := ExtEdit.Text;
  Result.CounterStart := StartSpin.Value;
  Result.CounterStep := StepSpin.Value;
  Result.CounterDigits := DigitsSpin.Value;
  Result.Find := FindEdit.Text;
  Result.Replace := ReplaceEdit.Text;
  Result.UseRegex := RegexBox.Checked;
  Result.MatchCase := MatchCaseBox.Checked;
  Result.CaseMode := TRenameCase(Max(0, CaseCombo.ItemIndex));
end;

destructor TBatchRenameForm.Destroy;
begin
  Existing.Free;
  NewNames.Free;
  Problems.Free;
  inherited Destroy;
end;

function BatchRenameDialog(const ADir: string; AItems: TList; APairs: TStrings): Boolean;
var
  F: TBatchRenameForm;
  Em, W, Y, LW, H, I: Integer;
  CancelBtn: TBitBtn;
  BH: Integer;
  Help: TLabel;
  Entries: TDirEntries;
  Err: string;

  function Lbl(const S: string; X, AY, AW: Integer): TLabel;
  begin
    Result := TLabel.Create(F);
    Result.Parent := F;
    Result.Caption := S;
    Result.Layout := tlCenter;
    Result.AutoSize := False;
    Result.SetBounds(X, AY, AW, H);
  end;

  function Edit(const S: string; X, AY, AW: Integer): TEdit;
  begin
    Result := TEdit.Create(F);
    Result.Parent := F;
    Result.Text := S;
    Result.OnChange := @F.Changed;
    Result.SetBounds(X, AY, AW, H);
  end;

  function Spin(AMin, AMax, AValue, X, AY: Integer): TSpinEdit;
  begin
    Result := TSpinEdit.Create(F);
    Result.Parent := F;
    Result.MinValue := AMin;
    Result.MaxValue := AMax;
    Result.Value := AValue;
    Result.OnChange := @F.Changed;
    Result.SetBounds(X, AY, 6 * Em, H);
  end;

  function Check(const S: string; X, AY, AW: Integer): TCheckBox;
  begin
    Result := TCheckBox.Create(F);
    Result.Parent := F;
    Result.Caption := S;
    Result.OnChange := @F.Changed;
    Result.SetBounds(X, AY, AW, H);
  end;

begin
  Result := False;
  F := TBatchRenameForm.CreateNew(Application);
  try
    F.Dir := ADir;
    F.Items := AItems;
    F.Existing := TStringList.Create;
    F.NewNames := TStringList.Create;
    F.Problems := TStringList.Create;
    if ReadDirEntries(ADir, Entries, Err) then
      for I := 0 to High(Entries) do
        F.Existing.Add(Entries[I].Name);
    F.Caption := Format('Rename %d items', [AItems.Count]);
    F.BorderStyle := bsSizeable;
    F.Position := poOwnerFormCenter;
    Em := DialogEm(F);
    H := Round(Em * 1.9);
    W := 60 * Em;
    LW := 8 * Em;
    Y := Em;

    Lbl('Name', Em, Y, LW).Font.Style := [fsBold];
    F.NameEdit := Edit('[N]', Em + LW, Y, 20 * Em);
    Lbl('Extension', Em + LW + 21 * Em, Y, 7 * Em).Font.Style := [fsBold];
    F.ExtEdit := Edit('[E]', Em + LW + 28 * Em, Y, W - (LW + 29 * Em) - Em);
    Inc(Y, H + Em div 2);
    Help := Lbl('[N] name   [E] extension   [C] counter   [D] date modified   [P] folder name',
      Em + LW, Y, W - LW - 2 * Em);
    Help.Font.Color := clGrayText;
    Inc(Y, H + Em div 2);

    Lbl('Counter', Em, Y, LW).Font.Style := [fsBold];
    Lbl('start', Em + LW, Y, 4 * Em);
    F.StartSpin := Spin(0, 999999, 1, Em + LW + 4 * Em, Y);
    Lbl('step', Em + LW + 11 * Em, Y, 3 * Em);
    F.StepSpin := Spin(1, 1000, 1, Em + LW + 14 * Em, Y);
    Lbl('digits', Em + LW + 21 * Em, Y, 4 * Em);
    F.DigitsSpin := Spin(1, 9, 1, Em + LW + 25 * Em, Y);
    Inc(Y, H + Em);

    Lbl('Find', Em, Y, LW).Font.Style := [fsBold];
    F.FindEdit := Edit('', Em + LW, Y, 20 * Em);
    Lbl('Replace with', Em + LW + 21 * Em, Y, 7 * Em).Font.Style := [fsBold];
    F.ReplaceEdit := Edit('', Em + LW + 28 * Em, Y, W - (LW + 29 * Em) - Em);
    Inc(Y, H + Em div 2);
    F.RegexBox := Check('Regular expression ($1 … in Replace with)', Em + LW, Y, 24 * Em);
    F.MatchCaseBox := Check('Match case', Em + LW + 25 * Em, Y, 12 * Em);
    Inc(Y, H + Em);

    Lbl('Case', Em, Y, LW).Font.Style := [fsBold];
    F.CaseCombo := TComboBox.Create(F);
    F.CaseCombo.Parent := F;
    F.CaseCombo.Style := csDropDownList;
    F.CaseCombo.Items.CommaText := '"Unchanged","lower case","UPPER CASE","Title Case"';
    F.CaseCombo.ItemIndex := 0;
    F.CaseCombo.OnChange := @F.Changed;
    F.CaseCombo.SetBounds(Em + LW, Y, 14 * Em, H);
    Inc(Y, H + Em);

    F.Grid := TStringGrid.Create(F);
    F.Grid.Parent := F;
    F.Grid.ColCount := 3;
    F.Grid.FixedCols := 0;
    F.Grid.FixedRows := 1;
    F.Grid.RowCount := 1 + AItems.Count;
    F.Grid.Options := F.Grid.Options - [goEditing, goRangeSelect] + [goRowSelect];
    F.Grid.Cells[0, 0] := 'Current name';
    F.Grid.Cells[1, 0] := 'New name';
    F.Grid.Cells[2, 0] := 'Problem';
    F.Grid.ColWidths[2] := 13 * Em;
    F.Grid.DefaultRowHeight := Round(Em * 1.6);
    for I := 0 to AItems.Count - 1 do
      F.Grid.Cells[0, I + 1] := TFileItem(AItems[I]).Name;
    F.Grid.OnPrepareCanvas := @F.GridPrepareCanvas;
    F.Grid.SetBounds(Em, Y, W - 2 * Em, 16 * Em);
    Inc(Y, 16 * Em + Em div 2);

    F.Status := Lbl('', Em, Y, W - 2 * Em);
    Inc(Y, H + Em div 2);

    F.OKBtn := MakeButton(F, 'Rename', mrOK);
    F.OKBtn.Default := True;
    CancelBtn := MakeButton(F, 'Cancel', mrCancel);
    CancelBtn.Cancel := True;
    BH := PlaceButtonsRight([F.OKBtn, CancelBtn], W - Em, Y, 10 * Em, Em);
    F.ClientWidth := W;
    F.ClientHeight := Y + BH + Em;
    { Anchored only now that the window has its size (anchors keep the
      distances to the edges as they are when set). }
    F.Grid.Anchors := [akLeft, akTop, akRight, akBottom];
    F.Status.Anchors := [akLeft, akRight, akBottom];
    F.OKBtn.Anchors := [akRight, akBottom];
    CancelBtn.Anchors := [akRight, akBottom];
    F.OnResize := @F.FormResizeEvent;
    F.FormResizeEvent(nil);
    F.Changed(nil);
    F.ActiveControl := F.NameEdit;

    if F.ShowModal <> mrOK then Exit;
    APairs.Clear;
    for I := 0 to AItems.Count - 1 do
      if F.NewNames[I] <> TFileItem(AItems[I]).Name then
        APairs.Add(MakePair(CombinePath(ADir, TFileItem(AItems[I]).Name),
          CombinePath(ADir, F.NewNames[I])));
    Result := APairs.Count > 0;
  finally
    F.Free;
  end;
end;

end.
