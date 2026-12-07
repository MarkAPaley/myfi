unit uFilePane;

{ One file pane: optional tab strip, editable path bar and the Detail grid.
  The grid is owner-drawn: gridlines, hover, cursor frame, selection, a
  drawn folder/file glyph, dimmed "empty" folders. Column widths come from
  LayoutColumns, which measures text at the current font: no anchors. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Math, Controls, Graphics, Grids, ExtCtrls, StdCtrls,
  ComCtrls, LCLType, LCLIntf, Menus, Forms, BaseUnix, LazUTF8,
  uUtils, uSettings, uFileItems, uEmptyDirs;

type
  TColId = (ciName, ciType, ciSize, ciDate);

  TPaneTab = class
  public
    Dir: string;
    CursorName: string;
    Back, Forward: TStringList;
    constructor Create(const ADir: string);
    destructor Destroy; override;
  end;

  TFilePane = class;
  TPaneOpenEvent = procedure(APane: TFilePane; AItem: TFileItem) of object;
  TPaneMenuEvent = procedure(APane: TFilePane; const AScreenPt: TPoint; ABackground: Boolean) of object;
  TPaneZoomEvent = procedure(APane: TFilePane; ADelta: Integer) of object;

  TFilePane = class(TCustomPanel)
  private
    FIndex: Integer;
    FTabsCtl: TTabControl;
    FPathEdit: TEdit;
    FGrid: TDrawGrid;
    FItems: TFileList;
    FTabs: TList;
    FCurTab: Integer;
    FDir: string;
    FCols: array of TColId;
    FHoverRow: Integer;
    FAnchorRow: Integer;
    FActive: Boolean;
    FTypeAhead: string;
    FTypeAheadTick: QWord;
    FDirStamp: Int64;
    FSizeGen: Integer;
    FEm, FRowH: Integer;
    FLineColor, FHoverColor, FDimColor, FSelInactive, FFolderColor: TColor;
    FHeaderMenu: TPopupMenu;
    FError: string;
    FOnActivate: TNotifyEvent;
    FOnChange: TNotifyEvent;
    FOnOpen: TPaneOpenEvent;
    FOnMenu: TPaneMenuEvent;
    FOnZoom: TPaneZoomEvent;
    procedure GridDrawCell(Sender: TObject; ACol, ARow: Integer; ARect: TRect; AState: TGridDrawState);
    procedure GridMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure GridMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure GridMouseLeave(Sender: TObject);
    procedure GridDblClick(Sender: TObject);
    procedure GridKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure GridUTF8KeyPress(Sender: TObject; var UTF8Key: TUTF8Char);
    procedure GridEnter(Sender: TObject);
    procedure GridSelectCell(Sender: TObject; ACol, ARow: Integer; var CanSelect: Boolean);
    procedure GridMouseWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint; var Handled: Boolean);
    procedure GridResize(Sender: TObject);
    procedure PathKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure PathEnter(Sender: TObject);
    procedure TabsChange(Sender: TObject);
    procedure HeaderKindClick(Sender: TObject);
    procedure ComputeColors;
    procedure DrawGlyph(C: TCanvas; const R: TRect; AItem: TFileItem);
    procedure HeaderClick(ACol: Integer);
    function RowOfY(Y: Integer): Integer;
    procedure Changed;
    procedure SyncTabStrip;
    function CurTab: TPaneTab;
    function ReadDirStamp: Int64;
    procedure ApplySortFromSettings;
  protected
    procedure Paint; override;
  public
    SortCol: TSortColumn;
    SortDesc: Boolean;
    SortByKind: Boolean;
    constructor CreatePane(AOwner: TComponent; AIndex: Integer);
    destructor Destroy; override;
    procedure LoadTabs(const ATabs: TStrings; AActive: Integer);
    procedure SaveTabs(ATabs: TStrings; out AActive: Integer);
    procedure Navigate(const ADir: string; AAddHistory: Boolean = True; const ASelectName: string = '');
    procedure Reload;
    procedure CheckForChanges;
    procedure GoUp;
    procedure GoBack;
    procedure GoForward;
    procedure NewTab;
    procedure CloseTab;
    procedure NextTab;
    procedure LayoutPane(AEm: Integer);
    procedure LayoutColumns;
    procedure FocusGrid;
    procedure FocusPath;
    procedure SetActive(AValue: Boolean);
    procedure SelectAll(AValue: Boolean);
    procedure SelectName(const AName: string);
    procedure CalculateFolderSizes(AOnlyCursor: Boolean);
    procedure ApplyFolderSize(AGen: Integer; const AName: string; ASize: Int64);
    function CursorItem: TFileItem;
    function SelectedItems: TList;          // caller frees list (not items)
    function SelectedPaths: TStringList;    // caller frees
    function SelectionCount: Integer;
    function EmptyFolderCount: Integer;
    function StatusText: string;
    function PathOf(AItem: TFileItem): string;
    property Dir: string read FDir;
    property Items: TFileList read FItems;
    property Grid: TDrawGrid read FGrid;
    property PathEdit: TEdit read FPathEdit;
    property Active: Boolean read FActive;
    property Index: Integer read FIndex;
    property ErrorText: string read FError;
    property OnActivate: TNotifyEvent read FOnActivate write FOnActivate;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
    property OnOpen: TPaneOpenEvent read FOnOpen write FOnOpen;
    property OnMenu: TPaneMenuEvent read FOnMenu write FOnMenu;
    property OnZoom: TPaneZoomEvent read FOnZoom write FOnZoom;
  end;

const
  DateFmt = 'yyyy-mm-dd  hh:nn';

implementation

const
  ColTitles: array[TColId] of string = ('Name', 'Type', 'Size', 'Modified');

type
  TSizeThread = class(TThread)
  private
    FPane: TFilePane;
    FGen: Integer;
    FDir: string;
    FNames: TStringList;
    FCurName: string;
    FCurSize: Int64;
    procedure Post;
    function SumTree(const APath: string): Int64;
  protected
    procedure Execute; override;
  public
    constructor Create(APane: TFilePane; AGen: Integer; const ADir: string; ANames: TStrings);
    destructor Destroy; override;
  end;

{ ---------- TPaneTab ---------- }

constructor TPaneTab.Create(const ADir: string);
begin
  inherited Create;
  Dir := ADir;
  Back := TStringList.Create;
  Forward := TStringList.Create;
end;

destructor TPaneTab.Destroy;
begin
  Back.Free;
  Forward.Free;
  inherited Destroy;
end;

{ ---------- TSizeThread ---------- }

constructor TSizeThread.Create(APane: TFilePane; AGen: Integer; const ADir: string; ANames: TStrings);
begin
  FPane := APane;
  FGen := AGen;
  FDir := ADir;
  FNames := TStringList.Create;
  FNames.Assign(ANames);
  FreeOnTerminate := True;
  inherited Create(False);
end;

destructor TSizeThread.Destroy;
begin
  FNames.Free;
  inherited Destroy;
end;

function TSizeThread.SumTree(const APath: string): Int64;
var
  D: PDir;
  E: PDirent;
  N, Full: string;
  St: Stat;
begin
  Result := 0;
  D := FpOpenDir(APath);
  if D = nil then Exit;
  try
    repeat
      if Terminated then Exit;
      E := FpReadDir(D^);
      if E = nil then Break;
      N := StrPas(PChar(@E^.d_name[0]));
      if (N = '.') or (N = '..') then Continue;
      Full := CombinePath(APath, N);
      if FpLStat(Full, St) <> 0 then Continue;
      if FpS_ISDIR(St.st_mode) then
        Inc(Result, SumTree(Full))
      else
        Inc(Result, St.st_size);
    until False;
  finally
    FpCloseDir(D^);
  end;
end;

procedure TSizeThread.Post;
begin
  FPane.ApplyFolderSize(FGen, FCurName, FCurSize);
end;

procedure TSizeThread.Execute;
var
  I: Integer;
begin
  for I := 0 to FNames.Count - 1 do
  begin
    if Terminated then Exit;
    FCurName := FNames[I];
    FCurSize := SumTree(CombinePath(FDir, FNames[I]));
    Synchronize(@Post);
  end;
end;

{ ---------- TFilePane ---------- }

constructor TFilePane.CreatePane(AOwner: TComponent; AIndex: Integer);
var
  MI: TMenuItem;
begin
  inherited Create(AOwner);
  FIndex := AIndex;
  BevelOuter := bvNone;
  Caption := '';
  FItems := TFileList.Create;
  FTabs := TList.Create;
  FHoverRow := -1;
  FAnchorRow := 1;

  FTabsCtl := TTabControl.Create(Self);
  FTabsCtl.Parent := Self;
  FTabsCtl.TabStop := False;
  FTabsCtl.OnChange := @TabsChange;
  FTabsCtl.Visible := False;

  FPathEdit := TEdit.Create(Self);
  FPathEdit.Parent := Self;
  FPathEdit.OnKeyDown := @PathKeyDown;
  FPathEdit.OnEnter := @PathEnter;

  FGrid := TDrawGrid.Create(Self);
  FGrid.Parent := Self;
  FGrid.DefaultDrawing := False;
  FGrid.FixedCols := 0;
  FGrid.FixedRows := 1;
  FGrid.RowCount := 1;
  FGrid.ColCount := 4;
  FGrid.Options := [goRowSelect, goThumbTracking, goSmoothScroll];
  FGrid.FocusRectVisible := False;
  FGrid.ScrollBars := ssAutoVertical;   // columns always fit: never a horizontal bar
  FGrid.BorderStyle := bsNone;
  FGrid.GridLineWidth := 0;
  FGrid.TabStop := True;
  FGrid.OnDrawCell := @GridDrawCell;
  FGrid.OnMouseDown := @GridMouseDown;
  FGrid.OnMouseMove := @GridMouseMove;
  FGrid.OnMouseLeave := @GridMouseLeave;
  FGrid.OnDblClick := @GridDblClick;
  FGrid.OnKeyDown := @GridKeyDown;
  FGrid.OnUTF8KeyPress := @GridUTF8KeyPress;
  FGrid.OnEnter := @GridEnter;
  FGrid.OnSelectCell := @GridSelectCell;
  FGrid.OnMouseWheel := @GridMouseWheel;
  FGrid.OnResize := @GridResize;

  FHeaderMenu := TPopupMenu.Create(Self);
  MI := TMenuItem.Create(FHeaderMenu);
  MI.Caption := 'Sort Type by Kind';
  MI.OnClick := @HeaderKindClick;
  FHeaderMenu.Items.Add(MI);

  SetLength(FCols, 4);
  FCols[0] := ciName; FCols[1] := ciType; FCols[2] := ciSize; FCols[3] := ciDate;
  ApplySortFromSettings;
  ComputeColors;
end;

destructor TFilePane.Destroy;
var
  I: Integer;
begin
  Inc(FSizeGen);
  for I := 0 to FTabs.Count - 1 do
    TPaneTab(FTabs[I]).Free;
  FTabs.Free;
  FItems.Free;
  inherited Destroy;
end;

procedure TFilePane.ApplySortFromSettings;
begin
  SortCol := Settings.Panes[FIndex].SortCol;
  SortDesc := Settings.Panes[FIndex].SortDesc;
  SortByKind := Settings.Panes[FIndex].SortByKind;
end;

procedure TFilePane.ComputeColors;
var
  Win, Txt, Hi: LongInt;
begin
  Win := ColorToRGB(clWindow);
  Txt := ColorToRGB(clWindowText);
  Hi := ColorToRGB(clHighlight);
  // Gridlines: a subtle blend of text and background, so they adapt to
  // light and dark themes alike.
  FLineColor := TColor(BlendColorRGB(Win, Txt, 0.16));
  FHoverColor := TColor(BlendColorRGB(Win, Hi, 0.12));
  FDimColor := TColor(BlendColorRGB(Win, Txt, 0.5));
  FSelInactive := TColor(BlendColorRGB(Win, Hi, 0.35));
  FFolderColor := TColor(BlendColorRGB($3DA5E8, Txt, 0.1));  // amber folder
end;

function TFilePane.CurTab: TPaneTab;
begin
  if (FCurTab >= 0) and (FCurTab < FTabs.Count) then
    Result := TPaneTab(FTabs[FCurTab])
  else
    Result := nil;
end;

procedure TFilePane.LoadTabs(const ATabs: TStrings; AActive: Integer);
var
  I: Integer;
  D: string;
begin
  for I := 0 to FTabs.Count - 1 do
    TPaneTab(FTabs[I]).Free;
  FTabs.Clear;
  for I := 0 to ATabs.Count - 1 do
  begin
    D := ATabs[I];
    while (D <> PathDelim) and not DirectoryExists(D) do
      D := ParentDir(D);
    FTabs.Add(TPaneTab.Create(D));
  end;
  if FTabs.Count = 0 then
    FTabs.Add(TPaneTab.Create(HomeDir));
  FCurTab := EnsureRange(AActive, 0, FTabs.Count - 1);
  Navigate(CurTab.Dir, False);
end;

procedure TFilePane.SaveTabs(ATabs: TStrings; out AActive: Integer);
var
  I: Integer;
begin
  ATabs.Clear;
  for I := 0 to FTabs.Count - 1 do
    ATabs.Add(TPaneTab(FTabs[I]).Dir);
  AActive := FCurTab;
end;

procedure TFilePane.SyncTabStrip;
var
  I: Integer;
  N: string;
begin
  FTabsCtl.Tabs.BeginUpdate;
  try
    while FTabsCtl.Tabs.Count > FTabs.Count do
      FTabsCtl.Tabs.Delete(FTabsCtl.Tabs.Count - 1);
    for I := 0 to FTabs.Count - 1 do
    begin
      N := ExtractFileName(TPaneTab(FTabs[I]).Dir);
      if N = '' then N := PathDelim;
      if I < FTabsCtl.Tabs.Count then
      begin
        if FTabsCtl.Tabs[I] <> N then FTabsCtl.Tabs[I] := N;
      end
      else
        FTabsCtl.Tabs.Add(N);
    end;
  finally
    FTabsCtl.Tabs.EndUpdate;
  end;
  if FTabsCtl.TabIndex <> FCurTab then
    FTabsCtl.TabIndex := FCurTab;
  if FTabsCtl.Visible <> (FTabs.Count > 1) then
  begin
    FTabsCtl.Visible := FTabs.Count > 1;
    LayoutPane(FEm);
  end;
end;

procedure TFilePane.TabsChange(Sender: TObject);
begin
  if (FTabsCtl.TabIndex < 0) or (FTabsCtl.TabIndex = FCurTab) then Exit;
  if CursorItem <> nil then
    CurTab.CursorName := CursorItem.Name;
  FCurTab := FTabsCtl.TabIndex;
  Navigate(CurTab.Dir, False, CurTab.CursorName);
  FocusGrid;
end;

procedure TFilePane.NewTab;
var
  T: TPaneTab;
begin
  T := TPaneTab.Create(FDir);
  if CursorItem <> nil then
    CurTab.CursorName := CursorItem.Name;
  FTabs.Insert(FCurTab + 1, T);
  FCurTab := FCurTab + 1;
  if (CursorItem <> nil) and CursorItem.IsDir then
    Navigate(PathOf(CursorItem), False)
  else
    Navigate(FDir, False);
end;

procedure TFilePane.CloseTab;
begin
  if FTabs.Count <= 1 then Exit;
  TPaneTab(FTabs[FCurTab]).Free;
  FTabs.Delete(FCurTab);
  if FCurTab >= FTabs.Count then FCurTab := FTabs.Count - 1;
  Navigate(CurTab.Dir, False, CurTab.CursorName);
end;

procedure TFilePane.NextTab;
begin
  if FTabs.Count <= 1 then Exit;
  if CursorItem <> nil then
    CurTab.CursorName := CursorItem.Name;
  FCurTab := (FCurTab + 1) mod FTabs.Count;
  Navigate(CurTab.Dir, False, CurTab.CursorName);
end;

function TFilePane.ReadDirStamp: Int64;
var
  St: Stat;
begin
  if FpStat(FDir, St) = 0 then
    Result := Int64(St.st_mtime) * 1000000000 + St.st_mtime_nsec
  else
    Result := -1;
end;

procedure TFilePane.Navigate(const ADir: string; AAddHistory: Boolean; const ASelectName: string);
var
  Target, PrevDir, PrevName: string;
  T: TPaneTab;
begin
  Target := ADir;
  if Copy(Target, 1, 7) = 'file://' then
    Target := URIDecode(Copy(Target, 8, MaxInt));
  if (Target = '~') or (Copy(Target, 1, 2) = '~/') then
    Target := HomeDir + Copy(Target, 2, MaxInt);
  Target := NormalizeDir(Target);
  if not DirectoryExists(Target) then
  begin
    FError := 'Folder not found: ' + Target;
    FPathEdit.Text := FDir;
    Changed;
    Exit;
  end;
  PrevDir := FDir;
  PrevName := '';
  T := CurTab;
  if AAddHistory and (PrevDir <> '') and (PrevDir <> Target) and (T <> nil) then
  begin
    T.Back.Add(PrevDir);
    if T.Back.Count > 50 then T.Back.Delete(0);
    T.Forward.Clear;
  end;
  // Going up: put the cursor on the folder we came from.
  if (ASelectName = '') and (PrevDir <> '') and (ParentDir(PrevDir) = Target) then
    PrevName := ExtractFileName(PrevDir)
  else
    PrevName := ASelectName;
  FDir := Target;
  if T <> nil then T.Dir := Target;
  FPathEdit.Text := FDir;
  Settings.AddRecent(FDir);
  Reload;
  if PrevName <> '' then
    SelectName(PrevName)
  else if FGrid.RowCount > 1 then
    FGrid.Row := 1;
  SyncTabStrip;
  Changed;
end;

procedure TFilePane.Reload;
var
  CurName, Err: string;
  Sel: TStringList;
  I, TopRowKeep: Integer;
begin
  Inc(FSizeGen);   // results from older size threads are ignored
  CurName := '';
  if CursorItem <> nil then CurName := CursorItem.Name;
  TopRowKeep := FGrid.TopRow;
  Sel := TStringList.Create;
  try
    Sel.Sorted := True;
    for I := 0 to FItems.Count - 1 do
      if FItems[I].Selected then Sel.Add(FItems[I].Name);
    if ScanFolder(FDir, FItems, Err) then
      FError := ''
    else
      FError := 'Cannot read folder: ' + Err;
    FItems.Sort(SortCol, SortDesc, SortByKind);
    for I := 0 to FItems.Count - 1 do
      FItems[I].Selected := Sel.IndexOf(FItems[I].Name) >= 0;
  finally
    Sel.Free;
  end;
  FDirStamp := ReadDirStamp;
  FGrid.RowCount := 1 + FItems.Count;
  FHoverRow := -1;
  LayoutColumns;
  if CurName <> '' then
  begin
    I := FItems.IndexOfName(CurName);
    if I >= 0 then
    begin
      if (TopRowKeep >= 1) and (TopRowKeep < FGrid.RowCount) then
        FGrid.TopRow := TopRowKeep;
      FGrid.Row := I + 1;
    end;
  end;
  FGrid.Invalidate;
  Changed;
end;

procedure TFilePane.CheckForChanges;
begin
  if FDir = '' then Exit;
  if not DirectoryExists(FDir) then
  begin
    Navigate(ParentDir(FDir), False);
    Exit;
  end;
  if ReadDirStamp <> FDirStamp then
    Reload;
end;

procedure TFilePane.GoUp;
begin
  if FDir <> PathDelim then
    Navigate(ParentDir(FDir));
end;

procedure TFilePane.GoBack;
var
  T: TPaneTab;
  D: string;
begin
  T := CurTab;
  if (T = nil) or (T.Back.Count = 0) then Exit;
  D := T.Back[T.Back.Count - 1];
  T.Back.Delete(T.Back.Count - 1);
  T.Forward.Add(FDir);
  Navigate(D, False);
end;

procedure TFilePane.GoForward;
var
  T: TPaneTab;
  D: string;
begin
  T := CurTab;
  if (T = nil) or (T.Forward.Count = 0) then Exit;
  D := T.Forward[T.Forward.Count - 1];
  T.Forward.Delete(T.Forward.Count - 1);
  T.Back.Add(FDir);
  Navigate(D, False);
end;

procedure TFilePane.Changed;
begin
  if Assigned(FOnChange) then FOnChange(Self);
end;

{ ---------- layout ---------- }

procedure TFilePane.LayoutPane(AEm: Integer);
var
  Y, Pad, PathH, TabsH, W: Integer;
begin
  if AEm <= 0 then Exit;
  FEm := AEm;
  FRowH := Round(AEm * 1.55);
  Pad := Max(2, AEm div 4);
  W := ClientWidth;
  Y := 3;  // room for the active-pane accent line
  if FTabsCtl.Visible then
  begin
    TabsH := Round(AEm * 2.1);
    FTabsCtl.SetBounds(0, Y, W, TabsH);
    Inc(Y, TabsH);
  end;
  PathH := Round(AEm * 1.9);
  FPathEdit.SetBounds(Pad, Y + Pad, W - 2 * Pad, PathH);
  Inc(Y, PathH + 2 * Pad);
  FGrid.SetBounds(0, Y, W, Max(0, ClientHeight - Y));
  FGrid.DefaultRowHeight := FRowH;
  if FGrid.RowCount > 0 then
    FGrid.RowHeights[0] := FRowH;
  LayoutColumns;
end;

procedure TFilePane.GridResize(Sender: TObject);
begin
  LayoutColumns;
end;

procedure TFilePane.LayoutColumns;
var
  C: TCanvas;
  Avail, Pad, TypeW, SizeW, DateW, MinName, NameW, I, W: Integer;
  ShowSize, ShowDate: Boolean;
  Cols: array of TColId;
begin
  if (FEm <= 0) or not FGrid.HandleAllocated then Exit;
  C := FGrid.Canvas;
  C.Font := FGrid.Font;
  Pad := FEm;
  Avail := FGrid.ClientWidth;
  if Avail <= 0 then Exit;
  TypeW := C.TextWidth(ColTitles[ciType] + ' ▲');
  for I := 0 to Min(FItems.Count, 3000) - 1 do   // enough to size the column
  begin
    W := C.TextWidth(FItems[I].DisplayType);
    if W > TypeW then TypeW := W;
  end;
  TypeW := Min(TypeW, C.TextWidth('.abcdefghij')) + Pad;
  SizeW := Max(C.TextWidth('999.9 MB'), C.TextWidth(ColTitles[ciSize] + ' ▲')) + Pad;
  DateW := Max(C.TextWidth(FormatDateTime(DateFmt, EncodeDate(2026, 12, 28) + EncodeTime(23, 58, 0, 0))),
    C.TextWidth(ColTitles[ciDate] + ' ▲')) + Pad;
  MinName := 12 * FEm;
  // Breakpoints: Date drops first, then Size. Name and Type always stay.
  ShowDate := Avail - TypeW - SizeW - DateW >= MinName;
  ShowSize := Avail - TypeW - SizeW - IfThen(ShowDate, DateW, 0) >= MinName;
  SetLength(Cols, 2);
  Cols[0] := ciName; Cols[1] := ciType;
  if ShowSize then
  begin
    SetLength(Cols, Length(Cols) + 1);
    Cols[High(Cols)] := ciSize;
  end;
  if ShowDate then
  begin
    SetLength(Cols, Length(Cols) + 1);
    Cols[High(Cols)] := ciDate;
  end;
  FCols := Cols;
  if FGrid.ColCount <> Length(FCols) then
    FGrid.ColCount := Length(FCols);
  NameW := Avail - TypeW - IfThen(ShowSize, SizeW, 0) - IfThen(ShowDate, DateW, 0);
  for I := 0 to High(FCols) do
  begin
    case FCols[I] of
      ciName: W := Max(NameW, FEm * 4);
      ciType: W := TypeW;
      ciSize: W := SizeW;
      ciDate: W := DateW;
    else
      W := 0;
    end;
    if FGrid.ColWidths[I] <> W then
      FGrid.ColWidths[I] := W;
  end;
end;

procedure TFilePane.Paint;
begin
  inherited Paint;
  // Accent line marks the active pane.
  if FActive then
    Canvas.Brush.Color := clHighlight
  else
    Canvas.Brush.Color := FLineColor;
  Canvas.FillRect(Rect(0, 0, ClientWidth, 3));
end;

procedure TFilePane.SetActive(AValue: Boolean);
begin
  if FActive = AValue then Exit;
  FActive := AValue;
  Invalidate;
  FGrid.Invalidate;
end;

procedure TFilePane.FocusGrid;
begin
  if FGrid.CanFocus then
    FGrid.SetFocus;
end;

procedure TFilePane.FocusPath;
begin
  if FPathEdit.CanFocus then
  begin
    FPathEdit.SetFocus;
    FPathEdit.SelectAll;
  end;
end;

{ ---------- drawing ---------- }

procedure TFilePane.DrawGlyph(C: TCanvas; const R: TRect; AItem: TFileItem);
var
  S, X, Y, Tab: Integer;
  Pts: array[0..4] of TPoint;
begin
  S := R.Bottom - R.Top;
  X := R.Left;
  Y := R.Top;
  C.Pen.Width := 1;
  if AItem.IsDir then
  begin
    Tab := S div 3;
    C.Pen.Color := TColor(BlendColorRGB(ColorToRGB(FFolderColor), 0, 0.35));
    if AItem.EmptyTree then
      C.Brush.Style := bsClear      // hollow folder = empty
    else
    begin
      C.Brush.Style := bsSolid;
      C.Brush.Color := FFolderColor;
    end;
    C.Rectangle(X, Y + S div 6, X + Tab + 1, Y + S div 6 + S div 5 + 1);
    C.Rectangle(X, Y + S div 6 + S div 6, X + S, Y + S - S div 8);
    C.Brush.Style := bsSolid;
  end
  else
  begin
    Tab := S div 4;
    C.Pen.Color := FDimColor;
    C.Brush.Color := clWindow;
    Pts[0] := Point(X + S div 8, Y);
    Pts[1] := Point(X + S - S div 8 - Tab, Y);
    Pts[2] := Point(X + S - S div 8, Y + Tab);
    Pts[3] := Point(X + S - S div 8, Y + S - 1);
    Pts[4] := Point(X + S div 8, Y + S - 1);
    C.Polygon(Pts);
    C.Line(X + S - S div 8 - Tab, Y, X + S - S div 8 - Tab, Y + Tab);
    C.Line(X + S - S div 8 - Tab, Y + Tab, X + S - S div 8, Y + Tab);
  end;
  if AItem.IsLink then
  begin
    // small arrow in the bottom-left corner marks a symbolic link
    if AItem.LinkBroken then C.Pen.Color := clRed else C.Pen.Color := clWindowText;
    C.Line(X, Y + S - 1, X + S div 2, Y + S div 2 - 1);
    C.Line(X + S div 2, Y + S div 2 - 1, X + S div 4, Y + S div 2 - 1);
    C.Line(X + S div 2, Y + S div 2 - 1, X + S div 2, Y + S * 3 div 4 - 1);
  end;
end;

procedure TFilePane.GridDrawCell(Sender: TObject; ACol, ARow: Integer; ARect: TRect;
  AState: TGridDrawState);
var
  C: TCanvas;
  Item: TFileItem;
  Col: TColId;
  S, Arrow: string;
  Bg, Fg: TColor;
  TX, G, Pad: Integer;
  TS: TTextStyle;
  IsCursor: Boolean;
begin
  C := FGrid.Canvas;
  if (ACol < 0) or (ACol > High(FCols)) then Exit;
  Col := FCols[ACol];
  Pad := Max(3, FEm div 3);
  TS := C.TextStyle;
  TS.SingleLine := True;
  TS.EndEllipsis := True;
  TS.Layout := tlCenter;
  TS.Clipping := True;
  TS.Opaque := False;

  if ARow = 0 then
  begin
    C.Brush.Color := clBtnFace;
    C.FillRect(ARect);
    C.Font.Color := clBtnText;
    C.Font.Style := [fsBold];
    S := ColTitles[Col];
    Arrow := '';
    if ((Col = ciName) and (SortCol = scName)) or ((Col = ciType) and (SortCol = scType)) or
       ((Col = ciSize) and (SortCol = scSize)) or ((Col = ciDate) and (SortCol = scDate)) then
    begin
      if SortDesc then Arrow := ' ▼' else Arrow := ' ▲';
      if (Col = ciType) and SortByKind then S := 'Kind';
    end;
    if Col in [ciSize] then TS.Alignment := taRightJustify else TS.Alignment := taLeftJustify;
    C.TextRect(Rect(ARect.Left + Pad, ARect.Top, ARect.Right - Pad, ARect.Bottom),
      ARect.Left + Pad, ARect.Top, S + Arrow, TS);
    C.Font.Style := [];
    C.Pen.Color := FDimColor;
    C.Line(ARect.Left, ARect.Bottom - 1, ARect.Right, ARect.Bottom - 1);
    Exit;
  end;

  if ARow - 1 >= FItems.Count then Exit;
  Item := FItems[ARow - 1];
  IsCursor := (ARow = FGrid.Row);

  Fg := clWindowText;
  if Item.Selected then
  begin
    if FActive then
    begin
      Bg := clHighlight;
      Fg := clHighlightText;
    end
    else
      Bg := FSelInactive;
  end
  else if ARow = FHoverRow then
    Bg := FHoverColor
  else
    Bg := clWindow;
  C.Brush.Color := Bg;
  C.FillRect(ARect);

  if not Item.Selected then
  begin
    if Settings.DimDotfiles and (Item.Name <> '') and (Item.Name[1] = '.') then
      Fg := FDimColor;
  end;
  C.Font.Color := Fg;
  TS.Alignment := taLeftJustify;
  case Col of
    ciName:
      begin
        G := FRowH - 2 * Max(2, FRowH div 5);
        DrawGlyph(C, Rect(ARect.Left + Pad, ARect.Top + (FRowH - G) div 2,
          ARect.Left + Pad + G, ARect.Top + (FRowH - G) div 2 + G), Item);
        C.Brush.Style := bsClear;
        TX := ARect.Left + Pad * 2 + G;
        C.TextRect(Rect(TX, ARect.Top, ARect.Right - Pad, ARect.Bottom), TX, ARect.Top, Item.Name, TS);
      end;
    ciType:
      begin
        C.Brush.Style := bsClear;
        if Item.IsDir then
        begin
          if not Item.Selected then C.Font.Color := FDimColor;
          S := 'Folder';
        end
        else
          S := Item.DisplayType;
        C.TextRect(Rect(ARect.Left + Pad, ARect.Top, ARect.Right - Pad, ARect.Bottom),
          ARect.Left + Pad, ARect.Top, S, TS);
      end;
    ciSize:
      begin
        C.Brush.Style := bsClear;
        TS.Alignment := taRightJustify;
        if Item.IsDir then
        begin
          if Item.SizeBusy then S := '…'
          else if Item.Size >= 0 then S := FormatSize(Item.Size)
          else if Item.EmptyTree then S := 'empty'
          else S := '';
          if not Item.Selected and (Item.Size < 0) then C.Font.Color := FDimColor;
        end
        else
          S := FormatSize(Item.Size);
        C.TextRect(Rect(ARect.Left + Pad, ARect.Top, ARect.Right - Pad, ARect.Bottom),
          ARect.Left + Pad, ARect.Top, S, TS);
      end;
    ciDate:
      begin
        C.Brush.Style := bsClear;
        C.TextRect(Rect(ARect.Left + Pad, ARect.Top, ARect.Right - Pad, ARect.Bottom),
          ARect.Left + Pad, ARect.Top, FormatDateTime(DateFmt, Item.MTime), TS);
      end;
  end;
  C.Brush.Style := bsSolid;

  // 1-pixel horizontal gridline at every zoom level.
  C.Pen.Width := 1;
  C.Pen.Color := FLineColor;
  C.Line(ARect.Left, ARect.Bottom - 1, ARect.Right, ARect.Bottom - 1);

  // Cursor frame (separate from selection, as in Double Commander).
  if IsCursor then
  begin
    if FActive then C.Pen.Color := clHighlight else C.Pen.Color := FDimColor;
    C.Line(ARect.Left, ARect.Top, ARect.Right, ARect.Top);
    C.Line(ARect.Left, ARect.Bottom - 1, ARect.Right, ARect.Bottom - 1);
    if ACol = 0 then
      C.Line(ARect.Left, ARect.Top, ARect.Left, ARect.Bottom);
    if ACol = High(FCols) then
      C.Line(ARect.Right - 1, ARect.Top, ARect.Right - 1, ARect.Bottom);
  end;
end;

{ ---------- mouse ---------- }

function TFilePane.RowOfY(Y: Integer): Integer;
var
  ACol, ARow: Integer;
  Last: TRect;
begin
  Result := -1;
  if FGrid.RowCount <= 1 then
  begin
    if Y < FRowH then Result := 0;
    Exit;
  end;
  Last := FGrid.CellRect(0, FGrid.RowCount - 1);
  if (Last.Bottom > 0) and (Y >= Last.Bottom) then Exit;  // background
  FGrid.MouseToCell(0, Y, ACol, ARow);
  Result := ARow;
  if Result >= FGrid.RowCount then Result := -1;
end;

procedure TFilePane.HeaderClick(ACol: Integer);
var
  NewCol: TSortColumn;
begin
  if (ACol < 0) or (ACol > High(FCols)) then Exit;
  case FCols[ACol] of
    ciName: NewCol := scName;
    ciType: NewCol := scType;
    ciSize: NewCol := scSize;
  else
    NewCol := scDate;
  end;
  if NewCol = SortCol then
    SortDesc := not SortDesc
  else
  begin
    SortCol := NewCol;
    SortDesc := False;
  end;
  Settings.Panes[FIndex].SortCol := SortCol;
  Settings.Panes[FIndex].SortDesc := SortDesc;
  Reload;
end;

procedure TFilePane.HeaderKindClick(Sender: TObject);
begin
  SortByKind := not SortByKind;
  SortCol := scType;
  Settings.Panes[FIndex].SortByKind := SortByKind;
  Settings.Panes[FIndex].SortCol := SortCol;
  Reload;
end;

procedure TFilePane.GridMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
var
  ACol, ARow, R, I: Integer;
  P: TPoint;
begin
  if Assigned(FOnActivate) then FOnActivate(Self);
  FGrid.MouseToCell(X, Y, ACol, ARow);
  R := RowOfY(Y);
  if R = 0 then
  begin
    if Button = mbLeft then
      HeaderClick(ACol)
    else if Button = mbRight then
    begin
      FHeaderMenu.Items[0].Checked := SortByKind;
      P := FGrid.ClientToScreen(Point(X, Y));
      FHeaderMenu.PopUp(P.X, P.Y);
    end;
    Exit;
  end;
  if R < 0 then
  begin
    // empty area below the rows
    if Button = mbLeft then SelectAll(False);
    if Button = mbRight then
    begin
      P := FGrid.ClientToScreen(Point(X, Y));
      if Assigned(FOnMenu) then FOnMenu(Self, P, True);
    end;
    Exit;
  end;
  if Button = mbLeft then
  begin
    if ssCtrl in Shift then
    begin
      // Starting a multi-selection keeps the item clicked before it.
      if (SelectionCount = 0) and (CursorItem <> nil) and (FGrid.Row <> R) then
        CursorItem.Selected := True;
      FItems[R - 1].Selected := not FItems[R - 1].Selected;
      FAnchorRow := R;
    end
    else if ssShift in Shift then
    begin
      for I := 1 to FItems.Count do
        FItems[I - 1].Selected := (I >= Min(FAnchorRow, R)) and (I <= Max(FAnchorRow, R));
    end
    else
    begin
      SelectAll(False);
      FAnchorRow := R;
    end;
    FGrid.Row := R;
    FGrid.Invalidate;
    Changed;
  end
  else if Button = mbRight then
  begin
    if not FItems[R - 1].Selected then
      SelectAll(False);
    FGrid.Row := R;
    FAnchorRow := R;
    FGrid.Invalidate;
    P := FGrid.ClientToScreen(Point(X, Y));
    if Assigned(FOnMenu) then FOnMenu(Self, P, False);
  end;
end;

procedure TFilePane.GridMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  R, Old: Integer;
begin
  R := RowOfY(Y);
  if R = 0 then R := -1;
  if R <> FHoverRow then
  begin
    Old := FHoverRow;
    FHoverRow := R;
    if Old > 0 then FGrid.InvalidateRow(Old);
    if R > 0 then FGrid.InvalidateRow(R);
  end;
end;

procedure TFilePane.GridMouseLeave(Sender: TObject);
var
  Old: Integer;
begin
  Old := FHoverRow;
  FHoverRow := -1;
  if Old > 0 then FGrid.InvalidateRow(Old);
end;

procedure TFilePane.GridDblClick(Sender: TObject);
var
  P: TPoint;
  R: Integer;
begin
  P := FGrid.ScreenToClient(Mouse.CursorPos);
  R := RowOfY(P.Y);
  if (R > 0) and Assigned(FOnOpen) then
    FOnOpen(Self, FItems[R - 1]);
end;

procedure TFilePane.GridMouseWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint; var Handled: Boolean);
begin
  if ssCtrl in Shift then
  begin
    Handled := True;
    if Assigned(FOnZoom) then FOnZoom(Self, Sign(WheelDelta));
  end;
end;

procedure TFilePane.GridEnter(Sender: TObject);
begin
  if Assigned(FOnActivate) then FOnActivate(Self);
end;

procedure TFilePane.GridSelectCell(Sender: TObject; ACol, ARow: Integer; var CanSelect: Boolean);
begin
  CanSelect := True;
  FGrid.Invalidate;
  Changed;
end;

{ ---------- keyboard ---------- }

procedure TFilePane.GridKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  Item: TFileItem;
begin
  Item := CursorItem;
  case Key of
    VK_RETURN:
      if (Shift = []) and (Item <> nil) then
      begin
        if Assigned(FOnOpen) then FOnOpen(Self, Item);
        Key := 0;
      end;
    VK_BACK:
      if Shift = [] then
      begin
        GoUp;
        Key := 0;
      end;
    VK_INSERT:
      if (Shift = []) and (Item <> nil) then
      begin
        Item.Selected := not Item.Selected;
        if FGrid.Row < FGrid.RowCount - 1 then FGrid.Row := FGrid.Row + 1;
        FGrid.Invalidate;
        Changed;
        Key := 0;
      end;
    VK_SPACE:
      if (Shift = []) and (Item <> nil) then
      begin
        if Item.IsDir then CalculateFolderSizes(True);
        Key := 0;
      end;
    VK_A:
      if Shift = [ssCtrl] then
      begin
        SelectAll(True);
        Key := 0;
      end;
    VK_ESCAPE:
      if Shift = [] then
      begin
        SelectAll(False);
        Key := 0;
      end;
    VK_UP, VK_DOWN, VK_PRIOR, VK_NEXT, VK_HOME, VK_END:
      if ssShift in Shift then
      begin
        // Shift+arrow extends the selection from the anchor.
        if Item <> nil then Item.Selected := True;
      end
      else
        FAnchorRow := FGrid.Row;
  end;
end;

procedure TFilePane.GridUTF8KeyPress(Sender: TObject; var UTF8Key: TUTF8Char);
var
  I, Start: Integer;
  Prefix: string;
begin
  // Type-ahead: typing jumps to the first matching name (never a search).
  if (UTF8Key = '') or (Ord(UTF8Key[1]) < 32) then Exit;
  if GetTickCount64 - FTypeAheadTick > 1000 then
    FTypeAhead := '';
  FTypeAheadTick := GetTickCount64;
  FTypeAhead := FTypeAhead + UTF8Key;
  Prefix := UTF8LowerCase(FTypeAhead);
  UTF8Key := '';
  if FItems.Count = 0 then Exit;
  // A fresh first letter moves on from the cursor, so repeating it cycles.
  if UTF8Length(FTypeAhead) > 1 then
    Start := Max(0, FGrid.Row - 1)
  else
    Start := FGrid.Row;
  for I := 0 to FItems.Count - 1 do
    if UTF8Copy(UTF8LowerCase(FItems[(Start + I) mod FItems.Count].Name), 1,
         UTF8Length(Prefix)) = Prefix then
    begin
      FGrid.Row := ((Start + I) mod FItems.Count) + 1;
      Break;
    end;
end;

procedure TFilePane.PathKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_RETURN then
  begin
    Navigate(Trim(FPathEdit.Text));
    FocusGrid;
    Key := 0;
  end
  else if Key = VK_ESCAPE then
  begin
    FPathEdit.Text := FDir;
    FocusGrid;
    Key := 0;
  end;
end;

procedure TFilePane.PathEnter(Sender: TObject);
begin
  if Assigned(FOnActivate) then FOnActivate(Self);
end;

{ ---------- selection & queries ---------- }

procedure TFilePane.SelectAll(AValue: Boolean);
var
  I: Integer;
begin
  for I := 0 to FItems.Count - 1 do
    FItems[I].Selected := AValue;
  FGrid.Invalidate;
  Changed;
end;

procedure TFilePane.SelectName(const AName: string);
var
  I: Integer;
begin
  I := FItems.IndexOfName(AName);
  if I >= 0 then
    FGrid.Row := I + 1
  else if FGrid.RowCount > 1 then
    FGrid.Row := 1;
end;

function TFilePane.CursorItem: TFileItem;
begin
  if (FGrid.Row >= 1) and (FGrid.Row - 1 < FItems.Count) then
    Result := FItems[FGrid.Row - 1]
  else
    Result := nil;
end;

function TFilePane.SelectedItems: TList;
var
  I: Integer;
begin
  Result := TList.Create;
  for I := 0 to FItems.Count - 1 do
    if FItems[I].Selected then Result.Add(FItems[I]);
  if (Result.Count = 0) and (CursorItem <> nil) then
    Result.Add(CursorItem);
end;

function TFilePane.SelectedPaths: TStringList;
var
  L: TList;
  I: Integer;
begin
  Result := TStringList.Create;
  L := SelectedItems;
  try
    for I := 0 to L.Count - 1 do
      Result.Add(PathOf(TFileItem(L[I])));
  finally
    L.Free;
  end;
end;

function TFilePane.SelectionCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FItems.Count - 1 do
    if FItems[I].Selected then Inc(Result);
end;

function TFilePane.EmptyFolderCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  // Protected folders (XDG folders, mount points, .git …) are never offered.
  for I := 0 to FItems.Count - 1 do
    if FItems[I].IsDir and FItems[I].EmptyTree and not FItems[I].IsLink and
       not IsProtectedFolder(PathOf(FItems[I])) then Inc(Result);
end;

function TFilePane.PathOf(AItem: TFileItem): string;
begin
  Result := CombinePath(FDir, AItem.Name);
end;

function TFilePane.StatusText: string;
var
  Dirs, Files, Sel, I: Integer;
  SelBytes: Int64;
  SB: TStringBuilder;
begin
  if FError <> '' then Exit(FError);
  Dirs := 0; Files := 0; Sel := 0; SelBytes := 0;
  for I := 0 to FItems.Count - 1 do
  begin
    if FItems[I].IsDir then Inc(Dirs) else Inc(Files);
    if FItems[I].Selected then
    begin
      Inc(Sel);
      if FItems[I].Size > 0 then Inc(SelBytes, FItems[I].Size);
    end;
  end;
  SB := TStringBuilder.Create;
  try
    SB.Append(Format('%d folders, %d files', [Dirs, Files]));
    if Sel > 0 then
      SB.Append(Format('  ·  %d selected (%s)', [Sel, FormatSize(SelBytes)]));
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

{ ---------- folder sizes ---------- }

procedure TFilePane.CalculateFolderSizes(AOnlyCursor: Boolean);
var
  Names: TStringList;
  I: Integer;
begin
  Names := TStringList.Create;
  try
    if AOnlyCursor then
    begin
      if (CursorItem <> nil) and CursorItem.IsDir then
        Names.Add(CursorItem.Name);
    end
    else
      for I := 0 to FItems.Count - 1 do
        if FItems[I].IsDir and (FItems[I].Selected or (SelectionCount = 0)) then
          Names.Add(FItems[I].Name);
    for I := 0 to Names.Count - 1 do
      FItems[FItems.IndexOfName(Names[I])].SizeBusy := True;
    if Names.Count > 0 then
    begin
      TSizeThread.Create(Self, FSizeGen, FDir, Names);
      FGrid.Invalidate;
    end;
  finally
    Names.Free;
  end;
end;

procedure TFilePane.ApplyFolderSize(AGen: Integer; const AName: string; ASize: Int64);
var
  I: Integer;
begin
  if AGen <> FSizeGen then Exit;    // the folder was reloaded meanwhile
  I := FItems.IndexOfName(AName);
  if I < 0 then Exit;
  FItems[I].Size := ASize;
  FItems[I].SizeBusy := False;
  FGrid.InvalidateRow(I + 1);
  Changed;
end;

end.
