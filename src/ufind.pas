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
  uProperties, uOpenWith, uMenuItems, uWait;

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
    Ext: String;                  // lower case, no dot; '' for a folder
    Size: int64;                  // -1: a folder
    MTime: double;
    Selected: Boolean;
  end;

  TFindForm = class(TForm)
  private
    FAnchor: Integer;             // row a Shift selection runs from
    FApps: TStringList;           // desktop files of the Open With submenu
    FCase, FRegex, FSameDrive: TCheckBox;
    FComplete: Boolean;           // the last search ran to its end
    FCount: Integer;              // hits in FHits
    FDimColor, FHoverColor, FSelInactive: TColor;
    FDownRow: Integer;
    // row of the last mouse press (0: the header)
    FDragW: array[0..4] of Integer;
    // column widths the user dragged; 0: fitted by LayoutColumns
    FEm, FRowH: Integer;
    FFolder, FName, FText: TEdit;
    FFresh: TStringList;          // what a refresh has found so far
    FGrid: TPaneGrid;
    // the results; every column's border can be dragged
    FGridClientW, FGridH, FGridW: Integer;
    // sizes LayoutColumns last saw
    FHits: array of TFindHit;
    FHoverRow: Integer;
    FMenu: TPopupMenu;
    FMouseHeld: Boolean;
    // a button is down on a row: the mouse selects
    FRefreshing: Boolean;
    // FThread repeats the last search; the list stays up until it is done
    FRules: TFindRules;           // of the last search
    FSortCol: Integer;            // column sorted on; -1: as found
    FSortDesc: Boolean;
    FStale: Boolean;              // files moved: a refresh is due
    FStart, FStop: TBitBtn;
    FStatus: TLabel;
    FThread: TFindThread;
    FTimer: TTimer;
    procedure AddHits(AFound: TStrings);
    function CompareHits(const A, B: TFindHit): Integer;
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
    procedure MenuCopy(Sender: TObject);
    procedure MenuCopyPath(Sender: TObject);
    procedure MenuCut(Sender: TObject);
    procedure MenuDelete(Sender: TObject);
    procedure MenuMove(Sender: TObject);
    procedure MenuOpen(Sender: TObject);
    procedure MenuOpenWithApp(Sender: TObject);
    procedure MenuOpenWithOther(Sender: TObject);
    procedure MenuShow(Sender: TObject);
    procedure MenuTrash(Sender: TObject);
    procedure PopupAt(const AScreenPt: TPoint);
    procedure RefreshIfDue;
    procedure RegexClick(Sender: TObject);
    function SelectedCount: Integer;
    function SelectedPath: String;
    function SelectedTopPaths: TStringList;
    procedure SelectOnly(ARow: Integer);
    procedure SelectRange(AFrom, ATo: Integer);
    procedure ShowFresh;
    procedure SortBy(ACol: Integer);
    procedure SortHits(AFrom: Integer);
    procedure StartClick(Sender: TObject);
    procedure StopClick(Sender: TObject);
    procedure StopSearch;
    procedure Tick(Sender: TObject);

  public
    OnCopy, OnCut, OnMove, OnTrash, OnDelete: TFindPathsEvent;
    OnShowItem: TFindShowEvent;
    constructor CreateFind(AOwner: TComponent);
    { Drops the results that are no longer there (after a Trash or Delete). }
    procedure DropMissing;
    { Files have moved into ADirs: searches again if the last search covered
      any of them. }
    procedure FilesMovedTo(ADirs: TStrings);
    { The selected results' paths, else the one under the cursor. }
    function SelectedPaths: TStringList;
    procedure ShowFor(const ADir: String);
    destructor Destroy; override;
  end;

{ The one Find window, made on first use. }
function FindWindow: TFindForm;

{ After files have moved: drops the results that are gone, if there is a Find
  window at all. }
procedure FindDropMissing;
{ The same, and searches again if files moved into a folder that was searched:
  they may be found at their new place. }
procedure FindFilesMoved(ADirs: TStrings);

implementation

{ A compiled regular expression, case-insensitive unless AMatchCase; raises
  ERegExpr for a bad pattern. }
function MakeRegex(const APattern: String;
  AMatchCase: Boolean): TRegExpr; forward;

const
  MaxResults = 20000;
  ChunkSize = 256 * 1024;
  DateFmt = 'yyyy-mm-dd  hh:nn';
  // The columns, in the panes' order with Folder added.
  fcName = 0;
  fcType = 1;
  fcFolder = 2;
  fcSize = 3;
  fcDate = 4;
  ColTitles: array[fcName..fcDate] of String =
    ('Name', 'Type', 'Folder', 'Size', 'Modified');

var
  GFind: TFindForm = nil;

procedure FindDropMissing;
begin
  if GFind <> nil then GFind.DropMissing;
end;

procedure FindFilesMoved(ADirs: TStrings);
begin
  if GFind = nil then Exit;
  GFind.DropMissing;
  GFind.FilesMovedTo(ADirs);
end;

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
  FFresh := TStringList.Create;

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
  FGrid.AllSizable := True;
  FSortCol := -1;
  FGrid.Parent := Self;
  FGrid.DefaultDrawing := False;
  FGrid.FixedCols := 0;
  FGrid.FixedRows := 1;
  FGrid.RowCount := 1;
  FGrid.ColCount := Length(ColTitles);
  FGrid.Options := [goRowSelect, goThumbTracking, goSmoothScroll, goColSizing];
  FGrid.FocusRectVisible := False;
  FGrid.ScrollBars := ssAutoBoth;
  FGrid.GridLineWidth := 0;
  FGrid.TabStop := True;
  // The wheel scrolls the results; the selection stays.
  FGrid.MouseWheelOption := mwGrid;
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

{ Appends what the thread found (see TFindThread.FFound) to the hits. }
procedure TFindForm.AddHits(AFound: TStrings);
var
  P, Rest: String;
  I, K: Integer;
  Size: int64;
begin
  if FCount + AFound.Count > Length(FHits) then
    SetLength(FHits, Max(FCount + AFound.Count, 2 * Length(FHits)));
  for I := 0 to AFound.Count - 1 do
  begin
    K := Pos(#1, AFound[I]);
    P := Copy(AFound[I], 1, K - 1);
    Rest := Copy(AFound[I], K + 1, MaxInt);
    K := Pos(#1, Rest);
    Size := StrToInt64Def(Copy(Rest, 1, K - 1), 0);
    FHits[FCount].Name := ExtractFileName(P);
    FHits[FCount].Folder := ExtractFileDir(P);
    if Size < 0 then FHits[FCount].Ext := ''
    else
      FHits[FCount].Ext := ExtOf(FHits[FCount].Name);
    FHits[FCount].Size := Size;
    FHits[FCount].MTime := StrToFloatDef(Copy(Rest, K + 1, MaxInt), 0);
    FHits[FCount].Selected := False;
    Inc(FCount);
  end;
  FGrid.RowCount := 1 + FCount;
end;

{ Order of two hits by the sorted column. Ties go by name, then folder,
  always ascending. By type and by size, folders lead either way. }
function TFindForm.CompareHits(const A, B: TFindHit): Integer;
begin
  Result := 0;
  if (FSortCol in [fcType, fcSize]) and ((A.Size < 0) <> (B.Size < 0)) then
    Exit(Ord(B.Size < 0) * 2 - 1);
  case FSortCol of
    fcName: Result := NaturalCompare(A.Name, B.Name);
    fcType: Result := CompareStr(A.Ext, B.Ext);   // no extension comes first
    fcFolder: if A.Folder <> B.Folder then   // often equal, slow to compare
        Result := NaturalCompare(A.Folder, B.Folder);
    fcSize: Result := CompareValue(A.Size, B.Size);
    fcDate: Result := CompareValue(A.MTime, B.MTime);
  end;
  if FSortDesc then Result := -Result;
  if Result = 0 then Result := NaturalCompare(A.Name, B.Name);
  if Result = 0 then Result := NaturalCompare(A.Folder, B.Folder);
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
    if FCount > 0 then
    begin
      FGrid.Row := Max(1, Min(Cur, FCount));
      FAnchor := FGrid.Row;   // sorting keeps the cursor on this file
    end;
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

procedure TFindForm.FilesMovedTo(ADirs: TStrings);
var
  I: Integer;
begin
  if FRules.Root = '' then Exit;   // nothing searched yet
  for I := 0 to ADirs.Count - 1 do if PathIsUnder(ADirs[I], FRules.Root) then
    begin
      FStale := True;
      Break;
    end;
  RefreshIfDue;
end;

procedure TFindForm.Finish(ACancelled: Boolean);
var
  Hits, Folders: int64;
  Refreshed: Boolean;
begin
  Refreshed := FRefreshing;
  FRefreshing := False;
  Hits := FThread.Hits;
  Folders := FThread.Folders;
  FTimer.Enabled := False;
  FreeAndNil(FThread);
  FStart.Enabled := True;
  FStop.Enabled := False;
  // A search the user stopped is not started again by a move.
  if ACancelled then FStale := False
  else
    FComplete := True;
  if Refreshed and not ACancelled then ShowFresh;
  FFresh.Clear;
  if Refreshed and ACancelled then FStatus.Caption :=
      'Refresh stopped: files moved since the search may be missing.'
  else if ACancelled then FStatus.Caption :=
      Format('Stopped: %s found in %s folders.',
      [FormatCount(Hits), FormatCount(Folders)])
  else if Hits >= MaxResults then
    FStatus.Caption := Format('Stopped at %s results; narrow the search.',
      [FormatCount(Hits)])
  else if Refreshed then FStatus.Caption :=
      Format('Refreshed after the move: %s found in %s folders.',
      [FormatCount(FCount), FormatCount(Folders)])
  else
    FStatus.Caption := Format(
      'Done: %s found in %s folders. Double-click one to show it.',
      [FormatCount(Hits), FormatCount(Folders)]);
  RefreshIfDue;   // files moved while it was searching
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
  if ACol = fcSize then TS.Alignment := taRightJustify else TS.Alignment :=
      taLeftJustify;

  if ARow = 0 then
  begin
    C.Brush.Color := clBtnFace;
    C.FillRect(ARect);
    C.Font.Color := clBtnText;
    C.Font.Style := [fsBold];
    S := ColTitles[ACol];
    if ACol = FSortCol then if FSortDesc then
        S := S + ' ▼' else S := S + ' ▲';
    // The second pad on the right clears the grip.
    C.TextRect(Rect(ARect.Left + Pad, ARect.Top, ARect.Right -
      2 * Pad, ARect.Bottom), ARect.Left + Pad, ARect.Top, S, TS);
    C.Font.Style := [];
    C.Pen.Color := FDimColor;
    C.Line(ARect.Left, ARect.Bottom - 1, ARect.Right, ARect.Bottom - 1);
    // Grip on the draggable border: two short bars.
    G := Max(3, (ARect.Bottom - ARect.Top) div 4);
    C.Line(ARect.Right - 2, ARect.Top + G, ARect.Right - 2,
      ARect.Bottom - G);
    C.Line(ARect.Right - 5, ARect.Top + G, ARect.Right - 5,
      ARect.Bottom - G);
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
    fcName: S := H.Name;
    fcType: if H.Size < 0 then S := 'Folder'
      else if H.Ext <> '' then S := '.' + H.Ext
      else
        S := '';
    fcFolder: S := H.Folder;
    fcSize: if H.Size < 0 then S := '' else S := FormatSize(H.Size);
    fcDate: S := FormatDateTime(DateFmt, H.MTime);
  end;
  if (ACol = fcType) and (H.Size < 0) and (Fg = clWindowText) then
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
var
  I: Integer;
begin
  if not IsColumn or (Index < 0) or (Index > High(FDragW)) then Exit;
  // The columns to its left stay as they are too, or fitting them again
  // would move the border from where it was dropped.
  for I := 0 to Index do FDragW[I] := FGrid.ColWidths[I];
  LayoutColumns;   // Folder, unless dragged, takes up the room again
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
  else if (Key = VK_C) and (Shift = [ssCtrl]) then
  begin
    MenuCopy(nil);
    Key := 0;
  end
  else if (Key = VK_X) and (Shift = [ssCtrl]) then
  begin
    MenuCut(nil);
    Key := 0;
  end
  else if (Key = VK_F6) and (Shift = []) then
  begin
    MenuMove(nil);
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
    // the grid resizes the column
    if (Button = mbLeft) and
      (X < FGrid.CellRect(FGrid.ColCount - 1, 0).Right) then SortBy(ACol);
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
  // The vertical scroll bar coming or going changes only the client width:
  // Folder gives up the room, or Modified would be cut off.
  if (FGrid.Width = FGridW) and (FGrid.Height = FGridH) and
    (FGrid.ClientWidth = FGridClientW) then Exit;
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
  // A wider target for the draggable borders: both bars of the grip
  // (the setting is global: the panes and the Find window use the same).
  varColRowBorderTolerance := Max(7, FEm div 2);
  FGrid.SetBounds(FEm, Y, W - 2 * FEm, Max(4 * FEm, FStatus.Top -
    Y - FEm div 2));
  LayoutColumns;
end;

{ A dragged column keeps its width. Otherwise Name is as wide as the longest
  name on screen; Type fits all but the longest extensions; Size and Modified
  fit their text; Folder takes the rest, so long folders scroll only when Name
  leaves no room. }
procedure TFindForm.LayoutColumns;
var
  C: TCanvas;
  Avail, Pad, NameW, TypeW, FolderW, SizeW, DateW, I, W: Integer;

  function Dragged(ACol, AFitted: Integer): Integer;
  begin
    if FDragW[ACol] > 0 then Result := Max(FDragW[ACol], 4 * FEm)
    else
      Result := AFitted;
  end;

  procedure SetWidth(ACol, AWidth: Integer);
  begin
    if FGrid.ColWidths[ACol] <> AWidth then FGrid.ColWidths[ACol] := AWidth;
  end;

begin
  if FRowH <= 0 then Exit;
  C := FGrid.Canvas;
  C.Font := FGrid.Font;
  Pad := Max(3, FEm div 3);
  FGridW := FGrid.Width;
  FGridH := FGrid.Height;
  Avail := FGrid.ClientWidth;
  FGridClientW := Avail;
  if Avail <= 0 then Exit;
  C.Font.Style := [fsBold];
  // Room for the sort arrow, and a pad that clears the grip.
  NameW := C.TextWidth(ColTitles[fcName] + ' ▲');
  TypeW := C.TextWidth(ColTitles[fcType] + ' ▲') + Pad;
  SizeW := C.TextWidth(ColTitles[fcSize] + ' ▲') + Pad;
  DateW := C.TextWidth(ColTitles[fcDate] + ' ▲') + Pad;
  C.Font.Style := [];
  TypeW := Max(TypeW, C.TextWidth('.abcdefghij')) + 2 * Pad;
  // The widest sizes FormatSize writes (a measured "1.1 TB" was narrower
  // than "6.2 MB").
  SizeW := Max(SizeW, Max(C.TextWidth('999.9 MB'), C.TextWidth('999 bytes'))) +
    2 * Pad;
  DateW := Max(DateW, C.TextWidth(FormatDateTime(DateFmt,
    EncodeDate(2026, 12, 28) + EncodeTime(23, 58, 0, 0)))) + 2 * Pad;
  if FDragW[fcName] = 0 then
  begin
    for I := Max(0, FGrid.TopRow - 1) to Min(FCount - 1, LastVisibleIdx) do
    begin
      W := C.TextWidth(FHits[I].Name);
      if W > NameW then NameW := W;
    end;
    NameW := NameW + 3 * Pad + 1;   // the third pad clears the grip
  end;
  NameW := Dragged(fcName, Max(NameW, FEm * 4));
  TypeW := Dragged(fcType, TypeW);
  SizeW := Dragged(fcSize, SizeW);
  DateW := Dragged(fcDate, DateW);
  FolderW := Dragged(fcFolder, Max(12 * FEm, Avail - NameW -
    TypeW - SizeW - DateW));
  SetWidth(fcName, NameW);
  SetWidth(fcType, TypeW);
  SetWidth(fcFolder, FolderW);
  SetWidth(fcSize, SizeW);
  SetWidth(fcDate, DateW);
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
  Add(FMenu.Items, 'Cut', @MenuCut, 0, 'Ctrl+X');
  Add(FMenu.Items, 'Copy', @MenuCopy, 0, 'Ctrl+C');
  if N > 1 then Add(FMenu.Items, Format('Copy %d paths', [N]), @MenuCopyPath)
  else
    Add(FMenu.Items, 'Copy path', @MenuCopyPath);
  Add(FMenu.Items, '-', nil);
  Add(FMenu.Items, 'Move to folder…', @MenuMove, 0, 'F6');
  Add(FMenu.Items, 'Move to ' + TrashName, @MenuTrash, 0, 'Del');
  Add(FMenu.Items, 'Delete permanently…', @MenuDelete, 0, 'Shift+Del');
  FMenu.PopUp(AScreenPt.X, AScreenPt.Y);
end;

{ Repeats the last search (as it was run, whatever the boxes say now) if files
  have moved since. A first search still running is left to finish, and a
  hidden window waits until it is shown. }
procedure TFindForm.RefreshIfDue;
begin
  if not FStale or not Visible or not FComplete then Exit;
  StopSearch;   // an earlier refresh: it may have passed the new place already
  FStale := False;
  if not DirectoryExists(FRules.Root) then Exit;
  FFresh.Clear;
  FRefreshing := True;
  FThread := TFindThread.Create(FRules);
  FThread.Start;
  FStop.Enabled := True;
  // Find stays enabled: a new search replaces this one
  FStatus.Caption := 'Files moved: refreshing…';
  FTimer.Enabled := True;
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

{ SelectedPaths without those inside a folder that is selected as well: they
  move along with it. }
function TFindForm.SelectedTopPaths: TStringList;
var
  All: TStringList;
  AllOwner: specialize TOwned<TStringList>;
  I: Integer;
  P, Up: String;
begin
  Result := SelectedPaths;
  All := AllOwner.Own(TStringList.Create);
  All.CaseSensitive := True;
  All.Assign(Result);
  All.Sorted := True;
  for I := Result.Count - 1 downto 0 do
  begin
    P := Result[I];
    Up := ExtractFileDir(P);
    while Length(Up) < Length(P) do
    begin
      if All.IndexOf(Up) >= 0 then
      begin
        Result.Delete(I);
        Break;
      end;
      P := Up;
      Up := ExtractFileDir(P);
    end;
  end;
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

{ Puts what the refresh found in place of the list. The selection and the
  cursor stay with their files, and the list does not scroll. }
procedure TFindForm.ShowFresh;
var
  Sel: TStringList;
  SelOwner: specialize TOwned<TStringList>;
  CurPath: String;
  I, NewRow, OldTop: Integer;
  Picked, Held: Boolean;
begin
  Sel := SelOwner.Own(TStringList.Create);
  Sel.CaseSensitive := True;
  Sel.UseLocale := False;
  for I := 0 to FCount - 1 do if FHits[I].Selected then Sel.Add(HitPath(I));
  Sel.Sorted := True;
  CurPath := SelectedPath;
  Picked := FAnchor > 0;
  NewRow := FGrid.Row;
  OldTop := FGrid.TopRow;
  Held := FMouseHeld;
  FMouseHeld := True;   // the rows change under the cursor: not a selection
  try
    FHits := nil;
    FCount := 0;
    FHoverRow := -1;
    FAnchor := 0;
    AddHits(FFresh);
    SortHits(0);
    for I := 0 to FCount - 1 do
    begin
      if (Sel.Count > 0) and (Sel.IndexOf(HitPath(I)) >= 0) then
        FHits[I].Selected := True;
      if (CurPath <> '') and (HitPath(I) = CurPath) then NewRow := I + 1;
    end;
    if FCount > 0 then
    begin
      FGrid.Row := EnsureRange(NewRow, 1, FCount);
      FGrid.TopRow := EnsureRange(OldTop, 1, FCount);
      if Picked then FAnchor := FGrid.Row;
    end;
  finally
    FMouseHeld := Held;
  end;
  DropMissing;   // trashed or deleted while it was searching
  LayoutColumns;
  FGrid.Invalidate;
end;

{ A click on a title: sorts by that column, or reverses the order if it is
  sorted on already. Name is also fitted again to the names on screen. }
procedure TFindForm.SortBy(ACol: Integer);
var
  Page: Integer;
begin
  if (ACol < 0) or (ACol > High(ColTitles)) then Exit;
  if ACol = FSortCol then FSortDesc := not FSortDesc
  else
  begin
    FSortCol := ACol;
    FSortDesc := False;
  end;
  BeginWait;
  try
    SortHits(0);
  finally
    EndWait;
  end;
  // Show the row the user was on, or start again from the top.
  if FCount > 0 then
  begin
    Page := LastVisibleIdx - FGrid.TopRow + 1;
    if FAnchor = 0 then FGrid.TopRow := 1
    else if (FGrid.Row < FGrid.TopRow) or
      (FGrid.Row >= FGrid.TopRow + Page) then
      FGrid.TopRow := Max(1, FGrid.Row - Page div 2);
  end;
  if ACol = fcName then FDragW[fcName] := 0;
  LayoutColumns;
  FGrid.Invalidate;
end;

{ Puts the hits in the chosen order. Those before AFrom are in order already
  (results still arriving are merged in). The selection, the cursor and the
  Shift anchor stay with their files; the list does not scroll. }
procedure TFindForm.SortHits(AFrom: Integer);
var
  Order, Tmp: array of Integer;   // indexes into FHits

  procedure Merge(L, M, R: Integer);
  var
    I, J, K: Integer;
  begin
    I := L;
    J := M + 1;
    for K := L to R do if (J > R) or ((I <= M) and
        (CompareHits(FHits[Order[I]], FHits[Order[J]]) <= 0)) then
      begin
        Tmp[K] := Order[I];
        Inc(I);
      end
      else
      begin
        Tmp[K] := Order[J];
        Inc(J);
      end;
    for K := L to R do Order[K] := Tmp[K];
  end;

  procedure MergeSort(L, R: Integer);
  var
    M: Integer;
  begin
    if L >= R then Exit;
    M := (L + R) div 2;
    MergeSort(L, M);
    MergeSort(M + 1, R);
    Merge(L, M, R);
  end;

var
  Sorted: array of TFindHit;
  I, Cur, NewCur, NewAnchor, OldTop: Integer;
  Held: Boolean;
begin
  if (FSortCol < 0) or (FCount < 2) or (AFrom >= FCount) then Exit;
  SetLength(Order, FCount);
  SetLength(Tmp, FCount);
  for I := 0 to FCount - 1 do Order[I] := I;
  MergeSort(AFrom, FCount - 1);
  if AFrom > 0 then Merge(0, AFrom - 1, FCount - 1);

  Cur := FGrid.Row;
  NewCur := Cur;
  NewAnchor := FAnchor;
  SetLength(Sorted, Length(FHits));
  for I := 0 to FCount - 1 do
  begin
    Sorted[I] := FHits[Order[I]];
    if Order[I] = Cur - 1 then NewCur := I + 1;
    if Order[I] = FAnchor - 1 then NewAnchor := I + 1;
  end;
  FHits := Sorted;
  // Until the user picks a row, the cursor waits at the top.
  if FAnchor > 0 then
  begin
    FAnchor := NewAnchor;
    OldTop := FGrid.TopRow;
    Held := FMouseHeld;
    FMouseHeld := True;   // the cursor follows its file: not a selection
    try
      if NewCur <> Cur then
      begin
        FGrid.Row := NewCur;
        FGrid.TopRow := OldTop;
      end;
    finally
      FMouseHeld := Held;
    end;
  end;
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

{ Copies the files themselves, to paste in a folder; pasted into text, their
  paths. }
procedure TFindForm.MenuCopy(Sender: TObject);
var
  L: TStringList;
  LOwner: specialize TOwned<TStringList>;
begin
  if not Assigned(OnCopy) then Exit;
  L := LOwner.Own(SelectedTopPaths);
  if L.Count = 0 then Exit;
  OnCopy(L);
  if FThread = nil then FStatus.Caption :=
      Format('%s copied. Paste in a folder.', [FormatCount(L.Count)]);
end;

procedure TFindForm.MenuCopyPath(Sender: TObject);
var
  L: TStringList;
  LOwner: specialize TOwned<TStringList>;
begin
  L := LOwner.Own(SelectedPaths);
  L.LineBreak := #10;
  if L.Count > 0 then Clipboard.AsText := TrimRight(L.Text);
end;

{ As in the panes: the files move when they are pasted somewhere. }
procedure TFindForm.MenuCut(Sender: TObject);
var
  L: TStringList;
  LOwner: specialize TOwned<TStringList>;
begin
  if not Assigned(OnCut) then Exit;
  L := LOwner.Own(SelectedTopPaths);
  if L.Count = 0 then Exit;
  OnCut(L);
  if FThread = nil then FStatus.Caption :=
      Format('%s cut. Paste in a folder to move.', [FormatCount(L.Count)]);
end;

procedure TFindForm.MenuMove(Sender: TObject);
var
  L: TStringList;
  LOwner: specialize TOwned<TStringList>;
begin
  if not Assigned(OnMove) then Exit;
  L := LOwner.Own(SelectedTopPaths);
  if L.Count > 0 then OnMove(L);   // runs as a job: FindFilesMoved follows it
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
  RefreshIfDue;   // files moved while the window was closed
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
  FRules := R;
  FComplete := False;
  FStale := False;
  FCount := 0;
  FHits := nil;
  // New results fit their names; the sort order stays.
  FillChar(FDragW, SizeOf(FDragW), 0);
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
  if FRefreshing then FStale := True;   // still due
  FRefreshing := False;
  FStart.Enabled := True;
  FStop.Enabled := False;
end;

procedure TFindForm.Tick(Sender: TObject);
var
  New: TStringList;
  NewOwner: specialize TOwned<TStringList>;
  Cur: String;
  Old: Integer;
begin
  if FThread = nil then Exit;
  New := NewOwner.Own(TStringList.Create);
  FThread.Drain(New, Cur);
  if FRefreshing then FFresh.AddStrings(New)
  else if New.Count > 0 then
  begin
    Old := FCount;
    AddHits(New);
    SortHits(Old);
    // Re-fit only when new names land on screen: scrolling keeps the width.
    // Sorted, they can land anywhere.
    if (FSortCol >= 0) or (Old <= LastVisibleIdx) then LayoutColumns;
  end;
  if FThread.Finished then
  begin
    // Found between the Drain above and its end.
    if FRefreshing then FThread.Drain(FFresh, Cur);
    Finish(FThread.Terminated);
  end
  else if FRefreshing then FStatus.Caption :=
      Format('Files moved: refreshing…  %s folders  ·  %s',
      [FormatCount(FThread.Folders), Cur])
  else
    FStatus.Caption := Format('Searching…  %s found in %s folders  ·  %s',
      [FormatCount(FThread.Hits), FormatCount(FThread.Folders), Cur]);
end;

destructor TFindForm.Destroy;
begin
  StopSearch;
  FApps.Free;
  FFresh.Free;
  if GFind = Self then GFind := nil;
  inherited Destroy;
end;

end.
