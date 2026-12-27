unit uFind;

{ Find files: a window of its own (it stays open beside the main window),
  searching a folder and everything under it in a background thread, with
  results listed as they are found.

  Name: part of a name, or wildcards (*.jpg;*.png); empty finds everything.
  Containing: optional text to look for inside files, plain text, read in
  chunks (case folding covers ASCII letters only). It is the slow part, so
  it is off unless you type something.
  Stay on this drive: does not descend into other mounted drives, which
  also keeps a search of / out of /proc and /sys. Links to folders are never
  followed, so a search cannot loop.
  Nothing is hidden: dotfiles and dot-folders are searched like the rest.
  Regular expression: Name and Containing are regular expressions (FPC's
  RegExpr, byte-wise: case folding covers ASCII only). A Name pattern
  matches anywhere in the name unless anchored with ^ and $. Containing is
  matched within each chunk plus the 4 KB before it, so a match longer than
  that may be missed. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  Classes, LCLType, SysUtils, Types, Math, SyncObjs, Forms,
  Controls, StdCtrls, ExtCtrls,
  Grids, Graphics, Buttons, Menus, Clipbrd, Masks, LazUTF8, RegExpr,
  LCLProc, uOwned, uUtils, uPlatform, uDialogs, uFilePane,
  uProperties, uOpenWith, uMenuItems;

type
  TFindShowEvent = procedure(const APath: String) of object;
  TFindPathsEvent = procedure(APaths: TStrings) of object;

  TFindRules = record
    Root: String;
    NamePattern: String;
    Text: String;
    MatchCase: Boolean;
    Regex: Boolean;               // Name and Text are regular expressions
    SameDrive: Boolean;
  end;

  TFindThread = class(TThread)
  private
    FCurrent: String;
    FFound: TStringList;          // path #1 size #1 mtime, waiting for the UI
    FLock: TCriticalSection;
    FNameRE, FTextRE: TRegExpr;   // when Regex: the compiled patterns, or nil
    FRootDev: QWord;
    FRules: TFindRules;
    FTextKey: rawbytestring;
    function FileContains(const APath: String): Boolean;
    function NameMatches(const AName: String): Boolean;
    procedure Walk(const ADir: String);

  protected
    procedure Execute; override;

  public
    Folders, Hits: int64;
    constructor Create(const ARules: TFindRules);
    { Takes what was found since the last call; also the folder now being read. }
    procedure Drain(AInto: TStrings; out ACurrent: String);
    destructor Destroy; override;
  end;

  TFindHit = record
    Name, Folder: String;
    Size: int64;                  // -1: a folder
    MTime: double;
    Selected: Boolean;
  end;

  TFindForm = class(TForm)
  private
    FAnchor: Integer;             // row a Shift selection runs from
    FApps: TStringList;           // desktop files of the Open With submenu
    FCase, FRegex, FSameDrive: TCheckBox;
    FCount: Integer;              // hits in FHits
    FDimColor, FHoverColor, FSelInactive: TColor;
    FDownRow: Integer;
    // row of the last mouse press (0: the header)
    FEm, FRowH: Integer;
    FFolder, FName, FText: TEdit;
    FGrid: TPaneGrid;
    // the results; only Name's border can be dragged
    FGridH, FGridW: Integer;
    // size LayoutColumns last saw: a drag survives until it changes
    FHits: array of TFindHit;
    FHoverRow: Integer;
    FMenu: TPopupMenu;
    FMouseHeld: Boolean;
    // a button is down on a row: the mouse selects
    FNameDragW: Integer;
    // Name width the user dragged; 0: fit the names on screen
    FStart, FStop: TBitBtn;
    FStatus: TLabel;
    FThread: TFindThread;
    FTimer: TTimer;
    procedure EditKeyDown(Sender: TObject; var Key: word; Shift: TShiftState);
    procedure Finish(ACancelled: Boolean);
    procedure FormCloseEvent(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormResizeEvent(Sender: TObject);
    procedure GridDblClick(Sender: TObject);
    procedure GridDrawCell(Sender: TObject; ACol, ARow: Integer;
      ARect: TRect; AState: TGridDrawState);
    procedure GridFocusChange(Sender: TObject);
    procedure GridHeaderSized(Sender: TObject; IsColumn: Boolean;
      Index: Integer);
    procedure GridKeyDown(Sender: TObject; var Key: word; Shift: TShiftState);
    procedure GridMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure GridMouseLeave(Sender: TObject);
    procedure GridMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure GridMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure GridResize(Sender: TObject);
    procedure GridSelection(Sender: TObject; ACol, ARow: Integer);
    function HitPath(I: Integer): String;
    function LastVisibleIdx: Integer;
    procedure Layout;
    procedure LayoutColumns;
    procedure MenuCopyPath(Sender: TObject);
    procedure MenuDelete(Sender: TObject);
    procedure MenuOpen(Sender: TObject);
    procedure MenuOpenWithApp(Sender: TObject);
    procedure MenuOpenWithOther(Sender: TObject);
    procedure MenuShow(Sender: TObject);
    procedure MenuTrash(Sender: TObject);
    procedure PopupAt(const AScreenPt: TPoint);
    procedure RegexClick(Sender: TObject);
    function SelectedCount: Integer;
    function SelectedPath: String;
    procedure SelectOnly(ARow: Integer);
    procedure SelectRange(AFrom, ATo: Integer);
    procedure StartClick(Sender: TObject);
    procedure StopClick(Sender: TObject);
    procedure StopSearch;
    procedure Tick(Sender: TObject);

  public
    OnShowItem: TFindShowEvent;
    OnTrash, OnDelete: TFindPathsEvent;
    constructor CreateFind(AOwner: TComponent);
    { Drops the results that are no longer there (after a Trash or Delete). }
    procedure DropMissing;
    { The selected results' paths, else the one under the cursor. }
    function SelectedPaths: TStringList;
    procedure ShowFor(const ADir: String);
    destructor Destroy; override;
  end;

{ The one Find window, made on first use. }
function FindWindow: TFindForm;

implementation

{ A compiled regular expression, case-insensitive unless AMatchCase; raises
  ERegExpr for a bad pattern. }
function MakeRegex(const APattern: String;
  AMatchCase: Boolean): TRegExpr; forward;

const
  MaxResults = 20000;
  ChunkSize = 256 * 1024;
  DateFmt = 'yyyy-mm-dd  hh:nn';
  ColTitles: array[0..3] of String = ('Name', 'Folder', 'Size', 'Modified');

var
  GFind: TFindForm = nil;

function FindWindow: TFindForm;
begin
  if GFind = nil then GFind := TFindForm.CreateFind(Application);
  Result := GFind;
end;

function MakeRegex(const APattern: String; AMatchCase: Boolean): TRegExpr;
begin
  Result := TRegExpr.Create;
  try
    Result.ModifierI := not AMatchCase;
    Result.Expression := APattern;
    Result.Compile;
  except
    Result.Free;
    raise;
  end;
end;

{ ---------- the search thread ---------- }

constructor TFindThread.Create(const ARules: TFindRules);
var
  St: TFileInfo;
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FLock := TCriticalSection.Create;
  FFound := TStringList.Create;
  FRules := ARules;
  FTextKey := ARules.Text;
  if ARules.Regex then
  begin
    // Patterns were checked by the window, so these compile.
    if ARules.NamePattern <> '' then
      FNameRE := MakeRegex(ARules.NamePattern, ARules.MatchCase);
    if ARules.Text <> '' then
      FTextRE := MakeRegex(ARules.Text, ARules.MatchCase);
  end
  else if not ARules.MatchCase then FTextKey := LowerCase(FTextKey);
  if FileInfo(ARules.Root, St) then FRootDev := St.Dev else FRootDev := 0;
end;

procedure TFindThread.Drain(AInto: TStrings; out ACurrent: String);
var
  Lock: TLockGuard;
begin
  Lock.Enter(FLock);
  AInto.AddStrings(FFound);
  FFound.Clear;
  ACurrent := FCurrent;
end;

procedure TFindThread.Execute;
begin
  Walk(FRules.Root);
end;

function TFindThread.FileContains(const APath: String): Boolean;
var
  H: System.THandle;
  Buf: rawbytestring;
  Carry: rawbytestring;
  N, Keep: Integer;
  Hay: rawbytestring;
begin
  Result := False;
  H := FileOpen(APath, fmOpenRead or fmShareDenyNone);
  if H = System.THandle(-1) then Exit;
  try
    SetLength(Buf, ChunkSize);
    Carry := '';
    if FTextRE <> nil then Keep := 4096 else Keep := Length(FTextKey) - 1;
    repeat
      if Terminated then Exit;
      N := FileRead(H, Buf[1], ChunkSize);
      if N <= 0 then Break;
      Hay := Carry + Copy(Buf, 1, N);
      if FTextRE <> nil then
      begin
        if FTextRE.Exec(Hay) then Exit(True);
      end
      else
      begin
        if not FRules.MatchCase then Hay := LowerCase(Hay);
        if Pos(FTextKey, Hay) > 0 then Exit(True);
      end;
      // Keep the tail, so a match split between chunks is still seen.
      if Keep > 0 then Carry := Copy(Hay, Max(1, Length(Hay) - Keep + 1), Keep)
      else Carry := '';
    until False;
  finally
    FileClose(H);
  end;
end;

function TFindThread.NameMatches(const AName: String): Boolean;
var
  P: String;
begin
  P := FRules.NamePattern;
  if P = '' then Exit(True);
  if FNameRE <> nil then Exit(FNameRE.Exec(AName));
  if (Pos('*', P) > 0) or (Pos('?', P) > 0) then
    Result := MatchesMaskList(AName, P, ';', FRules.MatchCase)
  else if FRules.MatchCase then Result := Pos(P, AName) > 0
  else
    Result := Pos(UTF8LowerCase(P), UTF8LowerCase(AName)) > 0;
end;

procedure TFindThread.Walk(const ADir: String);
var
  Entries: TDirEntries;
  Err, P: String;
  I: Integer;
  Found: Boolean;
begin
  if Terminated then Exit;
  FLock.Enter;
  FCurrent := ADir;
  FLock.Leave;
  Inc(Folders);
  if not ReadDirEntries(ADir, Entries, Err) then Exit;
  // unreadable: skip quietly
  for I := 0 to High(Entries) do
  begin
    if Terminated or (Hits >= MaxResults) then Exit;
    if Entries[I].Failed then Continue;
    P := CombinePath(ADir, Entries[I].Name);
    if NameMatches(Entries[I].Name) then
    begin
      if FTextKey = '' then Found := True
      else
        Found := Entries[I].Info.IsFile and FileContains(P);
      if Found then
      begin
        Inc(Hits);
        FLock.Enter;
        try
          if Entries[I].Info.IsDir then
            FFound.Add(P + #1 + '-1' + #1 + FloatToStr(Entries[I].Info.MTime))
          else
            FFound.Add(P + #1 + IntToStr(Entries[I].Info.Size) +
              #1 + FloatToStr(Entries[I].Info.MTime));
        finally
          FLock.Leave;
        end;
      end;
    end;
    // Into real folders only (never through links), and on this drive if asked.
    if Entries[I].Info.IsDir and not Entries[I].Info.IsLink and
      (not FRules.SameDrive or (Entries[I].Info.Dev = FRootDev)) then Walk(P);
  end;
end;

destructor TFindThread.Destroy;
begin
  FNameRE.Free;
  FTextRE.Free;
  FFound.Free;
  FLock.Free;
  inherited Destroy;
end;

{ ---------- the window ---------- }

constructor TFindForm.CreateFind(AOwner: TComponent);

  function MakeLabel(const S: String): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := Self;
    Result.Caption := S;
    Result.Font.Style := [fsBold];
    Result.Layout := tlCenter;
    Result.AutoSize := False;
  end;

  function MakeEdit: TEdit;
  begin
    Result := TEdit.Create(Self);
    Result.Parent := Self;
    Result.OnKeyDown := @EditKeyDown;
  end;

  function MakeCheck(const S: String; AChecked: Boolean): TCheckBox;
  begin
    Result := TCheckBox.Create(Self);
    Result.Parent := Self;
    Result.Caption := S;
    Result.Checked := AChecked;
  end;

var
  Win, Txt, Hi: LongInt;
begin
  inherited CreateNew(AOwner);
  Caption := 'Find files';
  Position := poOwnerFormCenter;
  FEm := DialogEm(Self);
  Width := 72 * FEm;
  Height := 40 * FEm;
  MakeLabel('Look in').Tag := 1;
  FFolder := MakeEdit;
  MakeLabel('Name').Tag := 2;
  FName := MakeEdit;
  FName.TextHint := 'part of a name, or *.jpg;*.png (empty: everything)';
  MakeLabel('Containing').Tag := 3;
  FText := MakeEdit;
  FText.TextHint := 'optional text inside files (slower)';
  FCase := MakeCheck('Match case', False);
  FSameDrive := MakeCheck('Stay on this drive', True);
  FRegex := MakeCheck('Regular expression', False);
  FRegex.OnClick := @RegexClick;
  FStart := MakeButton(Self, 'Find', mrNone);
  FStart.OnClick := @StartClick;
  FStop := MakeButton(Self, 'Stop', mrNone);
  FStop.OnClick := @StopClick;
  FStop.Enabled := False;

  FMenu := TPopupMenu.Create(Self);   // filled for the row it opens on
  FApps := TStringList.Create;

  // Colours as the file panes blend them, so both suit light and dark themes.
  Win := ColorToRGB(clWindow);
  Txt := ColorToRGB(clWindowText);
  Hi := ColorToRGB(clHighlight);
  FHoverColor := TColor(BlendColorRGB(Win, Hi, 0.12));
  FDimColor := TColor(BlendColorRGB(Win, Txt, 0.5));
  FSelInactive := TColor(BlendColorRGB(Win, Hi, 0.35));
  FHoverRow := -1;
  FRowH := Round(FEm * 1.55);

  FGrid := TPaneGrid.Create(Self);
  FGrid.SizableCol := 0;
  FGrid.Parent := Self;
  FGrid.DefaultDrawing := False;
  FGrid.FixedCols := 0;
  FGrid.FixedRows := 1;
  FGrid.RowCount := 1;
  FGrid.ColCount := 4;
  FGrid.Options := [goRowSelect, goThumbTracking, goSmoothScroll, goColSizing];
  FGrid.FocusRectVisible := False;
  FGrid.ScrollBars := ssAutoBoth;
  FGrid.GridLineWidth := 0;
  FGrid.TabStop := True;
  FGrid.DefaultRowHeight := FRowH;
  FGrid.RowHeights[0] := FRowH;
  FGrid.OnDrawCell := @GridDrawCell;
  FGrid.OnMouseDown := @GridMouseDown;
  FGrid.OnMouseMove := @GridMouseMove;
  FGrid.OnMouseLeave := @GridMouseLeave;
  FGrid.OnDblClick := @GridDblClick;
  FGrid.OnKeyDown := @GridKeyDown;
  FGrid.OnHeaderSized := @GridHeaderSized;
  FGrid.OnResize := @GridResize;
  FGrid.OnMouseUp := @GridMouseUp;
  FGrid.OnSelection := @GridSelection;
  FGrid.OnEnter := @GridFocusChange;
  FGrid.OnExit := @GridFocusChange;

  FStatus := TLabel.Create(Self);
  FStatus.Parent := Self;
  FStatus.AutoSize := False;
  FStatus.Layout := tlCenter;

  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 200;
  FTimer.OnTimer := @Tick;

  OnClose := @FormCloseEvent;
  OnResize := @FormResizeEvent;
  Layout;
end;

procedure TFindForm.DropMissing;
var
  I, N, Cur: Integer;
begin
  N := 0;
  Cur := FGrid.Row;
  for I := 0 to FCount - 1 do if PathExistsL(HitPath(I)) then
    begin
      if N <> I then FHits[N] := FHits[I];
      Inc(N);
    end
    else if I + 1 < FGrid.Row then Dec(Cur);
  if N = FCount then Exit;
  FCount := N;
  FHoverRow := -1;
  FAnchor := 0;
  FMouseHeld := True;   // the row moves under it: keep the selection as it is
  try
    FGrid.RowCount := 1 + FCount;
    if FCount > 0 then FGrid.Row := Max(1, Min(Cur, FCount));
  finally
    FMouseHeld := False;
  end;
  LayoutColumns;
  FGrid.Invalidate;
  if FThread = nil then FStatus.Caption :=
      Format('%s results.', [FormatCount(FCount)]);
end;

procedure TFindForm.EditKeyDown(Sender: TObject; var Key: word;
  Shift: TShiftState);
begin
  if Key = VK_RETURN then
  begin
    StartClick(nil);
    Key := 0;
  end
  else if Key = VK_ESCAPE then
  begin
    if FThread <> nil then StopClick(nil) else Close;
    Key := 0;
  end;
end;

procedure TFindForm.Finish(ACancelled: Boolean);
var
  Hits, Folders: int64;
begin
  Hits := FThread.Hits;
  Folders := FThread.Folders;
  FTimer.Enabled := False;
  FreeAndNil(FThread);
  FStart.Enabled := True;
  FStop.Enabled := False;
  if ACancelled then FStatus.Caption :=
      Format('Stopped: %s found in %s folders.',
      [FormatCount(Hits), FormatCount(Folders)])
  else if Hits >= MaxResults then
    FStatus.Caption := Format('Stopped at %s results; narrow the search.',
      [FormatCount(Hits)])
  else
    FStatus.Caption := Format(
      'Done: %s found in %s folders. Double-click one to show it.',
      [FormatCount(Hits), FormatCount(Folders)]);
end;

procedure TFindForm.FormCloseEvent(Sender: TObject;
  var CloseAction: TCloseAction);
begin
  StopSearch;
  CloseAction := caHide;   // keeps the last results for next time
end;

procedure TFindForm.FormResizeEvent(Sender: TObject);
begin
  Layout;
end;

procedure TFindForm.GridDblClick(Sender: TObject);
begin
  if FDownRow > 0 then MenuShow(nil);
end;

procedure TFindForm.GridDrawCell(Sender: TObject; ACol, ARow: Integer;
  ARect: TRect; AState: TGridDrawState);
var
  C: TCanvas;
  Pad, G: Integer;
  S: String;
  TS: TTextStyle;
  Bg, Fg: TColor;
  H: TFindHit;
begin
  C := FGrid.Canvas;
  Pad := Max(3, FEm div 3);
  TS := C.TextStyle;
  TS.SingleLine := True;
  TS.EndEllipsis := True;
  TS.Layout := tlCenter;
  TS.Clipping := True;
  TS.Opaque := False;
  if ACol = 2 then TS.Alignment := taRightJustify else TS.Alignment :=
      taLeftJustify;

  if ARow = 0 then
  begin
    C.Brush.Color := clBtnFace;
    C.FillRect(ARect);
    C.Font.Color := clBtnText;
    C.Font.Style := [fsBold];
    C.TextRect(Rect(ARect.Left + Pad, ARect.Top, ARect.Right -
      Pad, ARect.Bottom),
      ARect.Left + Pad, ARect.Top, ColTitles[ACol], TS);
    C.Font.Style := [];
    C.Pen.Color := FDimColor;
    C.Line(ARect.Left, ARect.Bottom - 1, ARect.Right, ARect.Bottom - 1);
    if ACol = FGrid.SizableCol then
    begin
      // Grip on the draggable border: two short bars.
      G := Max(3, (ARect.Bottom - ARect.Top) div 4);
      C.Line(ARect.Right - 2, ARect.Top + G, ARect.Right - 2,
        ARect.Bottom - G);
      C.Line(ARect.Right - 5, ARect.Top + G, ARect.Right - 5,
        ARect.Bottom - G);
    end;
    Exit;
  end;

  Fg := clWindowText;
  if (ARow >= 1) and (ARow <= FCount) and FHits[ARow - 1].Selected then
  begin
    if FGrid.Focused then
    begin
      Bg := clHighlight;
      Fg := clHighlightText;
    end
    else
      Bg := FSelInactive;
  end
  else if ARow = FHoverRow then Bg := FHoverColor
  else
    Bg := clWindow;
  C.Brush.Color := Bg;
  C.FillRect(ARect);
  if (ARow - 1 < 0) or (ARow - 1 >= FCount) then Exit;
  H := FHits[ARow - 1];
  C.Font.Color := Fg;
  C.Brush.Style := bsClear;
  case ACol of
    0: S := H.Name;
    1: S := H.Folder;
    2: if H.Size < 0 then S := 'folder' else S := FormatSize(H.Size);
    3: S := FormatDateTime(DateFmt, H.MTime);
  end;
  if (ACol = 2) and (H.Size < 0) and (Fg = clWindowText) then
    C.Font.Color := FDimColor;
  C.TextRect(Rect(ARect.Left + Pad, ARect.Top, ARect.Right -
    Pad, ARect.Bottom),
    ARect.Left + Pad, ARect.Top, S, TS);
  // The cursor row, when it is not simply the one selected row: a line under it.
  if (ARow = FGrid.Row) and FGrid.Focused and not
    (H.Selected and (SelectedCount = 1)) then
  begin
    if H.Selected then C.Pen.Color := clHighlightText else C.Pen.Color :=
        clHighlight;
    C.Line(ARect.Left, ARect.Bottom - 1, ARect.Right, ARect.Bottom - 1);
  end;
end;

procedure TFindForm.GridFocusChange(Sender: TObject);
begin
  FGrid.Invalidate;   // the selected row's colour follows the focus
end;

procedure TFindForm.GridHeaderSized(Sender: TObject; IsColumn: Boolean;
  Index: Integer);
begin
  if not IsColumn or (Index <> FGrid.SizableCol) then Exit;
  FNameDragW := FGrid.ColWidths[Index];
  LayoutColumns;   // Folder takes up the room again
end;

procedure TFindForm.GridKeyDown(Sender: TObject; var Key: word;
  Shift: TShiftState);
var
  R: TRect;
begin
  if Key = VK_RETURN then
  begin
    MenuShow(nil);
    Key := 0;
  end
  else if (Key = VK_DELETE) and (Shift = []) then
  begin
    MenuTrash(nil);
    Key := 0;
  end
  else if (Key = VK_DELETE) and (Shift = [ssShift]) then
  begin
    MenuDelete(nil);
    Key := 0;
  end
  else if (Key = VK_A) and (Shift = [ssCtrl]) then
  begin
    if FCount > 0 then SelectRange(1, FCount);
    Key := 0;
  end
  else if (Key = VK_SPACE) and (Shift = [ssCtrl]) then
  begin
    // Ctrl+arrows move without selecting; Ctrl+Space toggles the row.
    if (FGrid.Row >= 1) and (FGrid.Row <= FCount) then
    begin
      FHits[FGrid.Row - 1].Selected := not FHits[FGrid.Row - 1].Selected;
      FAnchor := FGrid.Row;
      FGrid.Invalidate;
    end;
    Key := 0;
  end
  else if (Key = VK_APPS) or ((Key = VK_F10) and (ssShift in Shift)) then
  begin
    if FCount > 0 then
    begin
      R := FGrid.CellRect(0, FGrid.Row);
      PopupAt(FGrid.ClientToScreen(Point(R.Left + FEm, R.Bottom)));
    end;
    Key := 0;
  end;
end;

procedure TFindForm.GridMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  ACol, ARow: Integer;
begin
  FGrid.MouseToCell(X, Y, ACol, ARow);
  FDownRow := ARow;
  if ARow = 0 then
  begin
    if FGrid.OnSizableBorder(X) then Exit;
    // the grid resizes the Name column
    // A click on Name's title re-fits it to the names on screen.
    if (Button = mbLeft) and (ACol = 0) then
    begin
      FNameDragW := 0;
      LayoutColumns;
    end;
    Exit;
  end;
  if (ARow < 1) or (ARow > FCount) then
  begin
    FDownRow := -1;
    Exit;
  end;
  // A click on a row re-fits Name to the rows on screen, as in the panes.
  LayoutColumns;
  FMouseHeld := True;
  try
    if Button = mbRight then
    begin
      // On a selected row the selection stays; elsewhere it becomes that row.
      if not FHits[ARow - 1].Selected then SelectOnly(ARow);
      FGrid.Row := ARow;
    end
    else if ssCtrl in Shift then
    begin
      FHits[ARow - 1].Selected := not FHits[ARow - 1].Selected;
      FAnchor := ARow;
      FGrid.Row := ARow;
    end
    else if (ssShift in Shift) and (FAnchor >= 1) then
    begin
      SelectRange(FAnchor, ARow);
      FGrid.Row := ARow;
    end
    else
    begin
      SelectOnly(ARow);
      FGrid.Row := ARow;
    end;
    FGrid.Invalidate;
  finally
    if Button = mbRight then FMouseHeld := False;
  end;
  if Button = mbRight then PopupAt(FGrid.ClientToScreen(Point(X, Y)));
end;

procedure TFindForm.GridMouseLeave(Sender: TObject);
begin
  if FHoverRow >= 0 then
  begin
    FHoverRow := -1;
    FGrid.Invalidate;
  end;
end;

procedure TFindForm.GridMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  ACol, ARow: Integer;
begin
  FGrid.MouseToCell(X, Y, ACol, ARow);
  if (ARow < 1) or (ARow > FCount) then ARow := -1;
  if ARow <> FHoverRow then
  begin
    if FHoverRow >= 1 then FGrid.InvalidateRow(FHoverRow);
    FHoverRow := ARow;
    if ARow >= 1 then FGrid.InvalidateRow(ARow);
  end;
end;

procedure TFindForm.GridMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  FMouseHeld := False;
end;

procedure TFindForm.GridResize(Sender: TObject);
begin
  // Scroll bars coming and going change only the client area: keep a
  // dragged Name width until the list itself changes size.
  if (FGrid.Width = FGridW) and (FGrid.Height = FGridH) then Exit;
  LayoutColumns;
end;

{ The cursor moved. By keyboard: it selects that row, Shift extends from the
  anchor, Ctrl moves without selecting. A mouse press has done its own. }
procedure TFindForm.GridSelection(Sender: TObject; ACol, ARow: Integer);
var
  Shift: TShiftState;
begin
  if FMouseHeld or (ARow < 1) or (ARow > FCount) then Exit;
  Shift := GetKeyShiftState;
  if ssCtrl in Shift then FGrid.Invalidate
  else if (ssShift in Shift) and (FAnchor >= 1) then SelectRange(FAnchor, ARow)
  else
    SelectOnly(ARow);
end;

function TFindForm.HitPath(I: Integer): String;
begin
  Result := CombinePath(FHits[I].Folder, FHits[I].Name);
end;

{ Index of the last hit on screen (it may be past the last hit). }
function TFindForm.LastVisibleIdx: Integer;
begin
  Result := FGrid.TopRow - 1 + Max(0, (FGrid.ClientHeight - FRowH) div FRowH);
end;

procedure TFindForm.Layout;
var
  I, Y, LW, H, W, BW, BH: Integer;
  C: TControl;
begin
  LW := 8 * FEm;
  H := Round(FEm * 1.9);
  W := ClientWidth;
  BW := Max(ButtonWidth(FStart, 9 * FEm), ButtonWidth(FStop, 9 * FEm));
  BH := ButtonHeight([FStart, FStop], FEm);
  for I := 0 to ControlCount - 1 do
  begin
    C := Controls[I];
    if (C is TLabel) and (C.Tag in [1..3]) then
      C.SetBounds(FEm, FEm + (C.Tag - 1) * (H + FEm div 2), LW, H);
  end;
  Y := FEm;
  FFolder.SetBounds(FEm + LW, Y, W - LW - BW - 3 * FEm, H);
  FStart.SetBounds(W - BW - FEm, Y, BW, BH);
  // Stop sits under Find, clear of it however tall the buttons measure.
  FStop.SetBounds(W - BW - FEm, Y + Max(H + FEm div 2, BH +
    FEm div 3), BW, BH);
  Inc(Y, H + FEm div 2);
  FName.SetBounds(FEm + LW, Y, W - LW - BW - 3 * FEm, H);
  Inc(Y, H + FEm div 2);
  FText.SetBounds(FEm + LW, Y, W - LW - BW - 3 * FEm, H);
  Inc(Y, H + FEm div 2);
  FCase.SetBounds(FEm + LW, Y, 12 * FEm, H);
  FSameDrive.SetBounds(FEm + LW + 13 * FEm, Y, 16 * FEm, H);
  FRegex.SetBounds(FEm + LW + 30 * FEm, Y, 18 * FEm, H);
  Inc(Y, H + FEm div 2);
  FStatus.SetBounds(FEm, ClientHeight - H - FEm div 2, W - 2 * FEm, H);
  // A wider target for the Name column's draggable border.
  varColRowBorderTolerance := Max(3, FEm div 3);
  FGrid.SetBounds(FEm, Y, W - 2 * FEm, Max(4 * FEm, FStatus.Top -
    Y - FEm div 2));
  LayoutColumns;
end;

{ Name is as wide as the longest name on screen (or as dragged); Size and
  Modified fit their text; Folder takes the rest, so long folders scroll
  only when Name leaves no room. }
procedure TFindForm.LayoutColumns;
var
  C: TCanvas;
  Avail, Pad, NameW, FolderW, SizeW, DateW, I, W: Integer;
begin
  if FRowH <= 0 then Exit;
  C := FGrid.Canvas;
  C.Font := FGrid.Font;
  Pad := Max(3, FEm div 3);
  FGridW := FGrid.Width;
  FGridH := FGrid.Height;
  Avail := FGrid.ClientWidth;
  if Avail <= 0 then Exit;
  C.Font.Style := [fsBold];
  NameW := C.TextWidth(ColTitles[0]);
  SizeW := C.TextWidth(ColTitles[2]);
  DateW := C.TextWidth(ColTitles[3]);
  C.Font.Style := [];
  // The widest sizes FormatSize writes (a measured "1.1 TB" was narrower
  // than "6.2 MB").
  SizeW := Max(SizeW, Max(C.TextWidth('999.9 MB'), C.TextWidth('999 bytes'))) +
    2 * Pad;
  DateW := Max(DateW, C.TextWidth(FormatDateTime(DateFmt,
    EncodeDate(2026, 12, 28) + EncodeTime(23, 58, 0, 0)))) + 2 * Pad;
  if FNameDragW > 0 then NameW := FNameDragW
  else
  begin
    for I := Max(0, FGrid.TopRow - 1) to Min(FCount - 1, LastVisibleIdx) do
    begin
      W := C.TextWidth(FHits[I].Name);
      if W > NameW then NameW := W;
    end;
    NameW := NameW + 3 * Pad + 1;   // the third pad clears the grip
  end;
  NameW := Max(NameW, FEm * 4);
  FolderW := Max(12 * FEm, Avail - NameW - SizeW - DateW);
  if FGrid.ColWidths[0] <> NameW then FGrid.ColWidths[0] := NameW;
  if FGrid.ColWidths[1] <> FolderW then FGrid.ColWidths[1] := FolderW;
  if FGrid.ColWidths[2] <> SizeW then FGrid.ColWidths[2] := SizeW;
  if FGrid.ColWidths[3] <> DateW then FGrid.ColWidths[3] := DateW;
end;

procedure TFindForm.MenuDelete(Sender: TObject);
var
  L: TStringList;
  LOwner: specialize TOwned<TStringList>;
begin
  if not Assigned(OnDelete) then Exit;
  L := LOwner.Own(SelectedPaths);
  if L.Count > 0 then OnDelete(L);   // runs as a job: DropMissing follows it
end;

procedure TFindForm.MenuTrash(Sender: TObject);
var
  L: TStringList;
  LOwner: specialize TOwned<TStringList>;
begin
  if not Assigned(OnTrash) then Exit;
  L := LOwner.Own(SelectedPaths);
  if L.Count = 0 then Exit;
  OnTrash(L);
  DropMissing;
end;

{ The menu for the selected row: Open With lists the file's applications,
  default first, then a way to the Properties tab where the default is set. }
procedure TFindForm.PopupAt(const AScreenPt: TPoint);
var
  P: String;
  N: Integer;

  function Add(AParent: TMenuItem; const ACaption: String;
    AHandler: TNotifyEvent; ATag: Integer = 0;
  const AKey: String = ''): TMenuItem;
  begin
    Result := NewMenuItem(FMenu);
    Result.Caption := ACaption;
    Result.OnClick := AHandler;
    Result.Tag := ATag;
    // Shown for reference: the keys are handled in GridKeyDown.
    if AKey <> '' then Result.ShortCut := TextToShortCut(AKey);
    AParent.Add(Result);
  end;

  {$IFDEF UNIX}
var
  Sub: TMenuItem;
  Ids, Names: TStringList;
  IdsOwner, NamesOwner: specialize TOwned<TStringList>;
  Mime, Def: String;
  I: Integer;
  {$ENDIF}
begin
  P := SelectedPath;
  if P = '' then Exit;
  FMenu.Items.Clear;
  FApps.Clear;
  N := SelectedCount;
  if N <= 1 then
  begin
    Add(FMenu.Items, 'Show in folder', @MenuShow, 0, 'Enter');
    Add(FMenu.Items, 'Open', @MenuOpen);
  end;
  {$IFDEF UNIX}
  if (N <= 1) and (FHits[FGrid.Row - 1].Size >= 0) then
  begin
    Sub := Add(FMenu.Items, 'Open With', nil);
    Ids := IdsOwner.Own(TStringList.Create);
    Names := NamesOwner.Own(TStringList.Create);
    ListOpenWithApps(P, Mime, Def, Ids, FApps, Names);
    for I := 0 to Names.Count - 1 do if Ids[I] = Def then
        Add(Sub, Names[I] + '  (default)', @MenuOpenWithApp, I)
      else
        Add(Sub, Names[I], @MenuOpenWithApp, I);
    if FApps.Count > 0 then Sub.AddSeparator;
    Add(Sub, 'Other application / set default…', @MenuOpenWithOther);
  end;
  {$ENDIF}
  if N > 1 then Add(FMenu.Items, Format('Copy %d paths', [N]), @MenuCopyPath)
  else
    Add(FMenu.Items, 'Copy path', @MenuCopyPath);
  Add(FMenu.Items, '-', nil);
  Add(FMenu.Items, 'Move to ' + TrashName, @MenuTrash, 0, 'Del');
  Add(FMenu.Items, 'Delete permanently…', @MenuDelete, 0, 'Shift+Del');
  FMenu.PopUp(AScreenPt.X, AScreenPt.Y);
end;

procedure TFindForm.RegexClick(Sender: TObject);
begin
  if FRegex.Checked then
  begin
    FName.TextHint :=
      'regular expression, e.g. ^IMG_\d+\.(jpe?g|png)$ (empty: everything)';
    FText.TextHint := 'optional regular expression inside files (slower)';
  end
  else
  begin
    FName.TextHint := 'part of a name, or *.jpg;*.png (empty: everything)';
    FText.TextHint := 'optional text inside files (slower)';
  end;
end;

function TFindForm.SelectedCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do if FHits[I].Selected then Inc(Result);
end;

function TFindForm.SelectedPaths: TStringList;
var
  I: Integer;
begin
  Result := TStringList.Create;
  for I := 0 to FCount - 1 do if FHits[I].Selected then Result.Add(HitPath(I));
  if (Result.Count = 0) and (SelectedPath <> '') then Result.Add(SelectedPath);
end;

procedure TFindForm.SelectOnly(ARow: Integer);
var
  I: Integer;
begin
  for I := 0 to FCount - 1 do FHits[I].Selected := (I = ARow - 1);
  FAnchor := ARow;
  FGrid.Invalidate;
end;

{ Selects rows AFrom..ATo (either order) and nothing else; the anchor stays. }
procedure TFindForm.SelectRange(AFrom, ATo: Integer);
var
  I: Integer;
begin
  for I := 0 to FCount - 1 do FHits[I].Selected :=
      (I + 1 >= Min(AFrom, ATo)) and (I + 1 <= Max(AFrom, ATo));
  FGrid.Invalidate;
end;

procedure TFindForm.MenuOpenWithApp(Sender: TObject);
{$IFDEF UNIX}
var
  I: Integer;
begin
  I := TMenuItem(Sender).Tag;
  if (SelectedPath = '') or (I < 0) or (I >= FApps.Count) then Exit;
  OpenWithApp(FApps[I], SelectedPath);
end;
{$ELSE}
begin
end;
{$ENDIF}

procedure TFindForm.MenuCopyPath(Sender: TObject);
var
  L: TStringList;
  LOwner: specialize TOwned<TStringList>;
begin
  L := LOwner.Own(SelectedPaths);
  L.LineBreak := #10;
  if L.Count > 0 then Clipboard.AsText := TrimRight(L.Text);
end;

procedure TFindForm.MenuOpen(Sender: TObject);
begin
  if SelectedPath <> '' then
    OpenWithDefault(SelectedPath, ExtractFileDir(SelectedPath));
end;

procedure TFindForm.MenuOpenWithOther(Sender: TObject);
begin
  if SelectedPath <> '' then ShowProperties(SelectedPath, 'Open With');
end;

procedure TFindForm.MenuShow(Sender: TObject);
begin
  if (SelectedPath <> '') and Assigned(OnShowItem) then
    OnShowItem(SelectedPath);
end;

function TFindForm.SelectedPath: String;
begin
  Result := '';
  if (FGrid.Row < 1) or (FGrid.Row > FCount) then Exit;
  Result := CombinePath(FHits[FGrid.Row - 1].Folder,
    FHits[FGrid.Row - 1].Name);
end;

procedure TFindForm.ShowFor(const ADir: String);
begin
  if (FThread = nil) then FFolder.Text := ADir;
  Show;
  BringToFront;
  if FName.CanFocus then
  begin
    FName.SetFocus;
    FName.SelectAll;
  end;
end;

procedure TFindForm.StartClick(Sender: TObject);
var
  R: TFindRules;

  function CheckRegex(const APattern, AField: String): Boolean;
  begin
    Result := True;
    if APattern = '' then Exit;
    try
      MakeRegex(APattern, R.MatchCase).Free;
    except
      on E: Exception do
      begin
        FStatus.Caption := AField + ': not a valid regular expression (' +
          E.Message + ')';
        Result := False;
      end;
    end;
  end;

begin
  StopSearch;
  R.Root := NormalizeDir(Trim(FFolder.Text));
  if (Copy(R.Root, 1, 1) = '~') then
    R.Root := HomeDir + Copy(R.Root, 2, MaxInt);
  if not DirectoryExists(R.Root) then
  begin
    FStatus.Caption := 'Folder not found: ' + R.Root;
    Exit;
  end;
  R.NamePattern := Trim(FName.Text);
  R.Text := FText.Text;
  R.MatchCase := FCase.Checked;
  R.Regex := FRegex.Checked;
  if R.Regex then
  begin
    // A bad pattern is reported here, not found to match nothing.
    if not CheckRegex(R.NamePattern, 'Name') then Exit;
    if not CheckRegex(R.Text, 'Containing') then Exit;
  end;
  R.SameDrive := FSameDrive.Checked;
  FCount := 0;
  FHits := nil;
  FNameDragW := 0;   // new results fit their names
  FAnchor := 0;
  FHoverRow := -1;
  FGrid.RowCount := 1;
  LayoutColumns;
  FThread := TFindThread.Create(R);
  FThread.Start;
  FStart.Enabled := False;
  FStop.Enabled := True;
  FStatus.Caption := 'Searching…';
  FTimer.Enabled := True;
end;

procedure TFindForm.StopClick(Sender: TObject);
begin
  if FThread <> nil then FThread.Terminate;
end;

procedure TFindForm.StopSearch;
begin
  FTimer.Enabled := False;
  if FThread <> nil then
  begin
    FThread.Terminate;
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
  FStart.Enabled := True;
  FStop.Enabled := False;
end;

procedure TFindForm.Tick(Sender: TObject);
var
  New: TStringList;
  NewOwner: specialize TOwned<TStringList>;
  Cur, P, Rest: String;
  I, K, Old: Integer;
  Size: int64;
  MT: double;
begin
  if FThread = nil then Exit;
  New := NewOwner.Own(TStringList.Create);
  FThread.Drain(New, Cur);
  if New.Count > 0 then
  begin
    Old := FCount;
    if FCount + New.Count > Length(FHits) then
      SetLength(FHits, Max(FCount + New.Count, 2 * Length(FHits)));
    for I := 0 to New.Count - 1 do
    begin
      K := Pos(#1, New[I]);
      P := Copy(New[I], 1, K - 1);
      Rest := Copy(New[I], K + 1, MaxInt);
      K := Pos(#1, Rest);
      Size := StrToInt64Def(Copy(Rest, 1, K - 1), 0);
      MT := StrToFloatDef(Copy(Rest, K + 1, MaxInt), 0);
      FHits[FCount].Name := ExtractFileName(P);
      FHits[FCount].Folder := ExtractFileDir(P);
      FHits[FCount].Size := Size;
      FHits[FCount].MTime := MT;
      FHits[FCount].Selected := False;
      Inc(FCount);
    end;
    FGrid.RowCount := 1 + FCount;
    // Re-fit only when new names land on screen: scrolling keeps the width.
    if Old <= LastVisibleIdx then LayoutColumns;
  end;
  if FThread.Finished then Finish(FThread.Terminated)
  else
    FStatus.Caption := Format('Searching…  %s found in %s folders  ·  %s',
      [FormatCount(FThread.Hits), FormatCount(FThread.Folders), Cur]);
end;

destructor TFindForm.Destroy;
begin
  StopSearch;
  FApps.Free;
  if GFind = Self then GFind := nil;
  inherited Destroy;
end;

end.
