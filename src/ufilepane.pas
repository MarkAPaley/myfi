unit uFilePane;

{ One file pane: optional tab strip, editable path bar and the Detail grid.
  The grid is owner-drawn: gridlines, hover, cursor frame, selection, a
  drawn folder/file glyph, dimmed "empty" folders. Column widths come from
  LayoutColumns, which measures text at the current font: no anchors. }

{$mode objfpc}{$H+}
{$codepage utf8}
// Literals such as ' — ' are UTF-8: without the directive above they were
// re-encoded as Latin-1 when joined to a file name (the title-bar mojibake).
// The joins now pass through UnicodeString; that round trip is lossless.
{$WARN 4104 OFF}{$WARN 4105 OFF}

interface

uses
  Classes, SysUtils, Types, Math, contnrs, Controls, Graphics,
  Grids, ExtCtrls, StdCtrls,
  ComCtrls, LCLType, LCLIntf, Menus, Forms, LazUTF8, Masks,
  uOwned, uUtils, uPlatform, uSettings, uFileItems, uEmptyDirs,
  uMenuItems, uPathEdit, uWait;

type
  TColId = (ciName, ciType, ciSize, ciDate);

  TPaneTab = class
  public
    Back, Forward: TStringList;
    CursorName: String;
    Dir: String;
    constructor Create(const ADir: String);
    destructor Destroy; override;
  end;

  { The pane's grid. Only the right border of column SizableCol can be
    dragged: the other borders show no sizing cursor, and a click on one is
    an ordinary header click. AllSizable (the Find window) frees them all. }
  TPaneGrid = class(TDrawGrid)
  protected
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
  public
    AllSizable: Boolean;
    SizableCol: Integer;
    function NearSizableBorder(X: Integer): Boolean;
    function OnSizableBorder(X: Integer): Boolean;
  end;

  TFilePane = class;
  TPaneOpenEvent = procedure(APane: TFilePane; AItem: TFileItem) of object;
  TPaneMenuEvent = procedure(APane: TFilePane; const AScreenPt: TPoint;
    ABackground: Boolean) of object;
  TPanePasteEvent = procedure(APane: TFilePane; const ADir: String) of object;
  TPaneZoomEvent = procedure(APane: TFilePane; ADelta: Integer) of object;

  TFilePane = class(TCustomPanel)
  private
    FActive: Boolean;
    FAnchorRow: Integer;
    FClosedTabs: TList;        // closed tabs, newest last, for ReopenTab
    FCols: array of TColId;
    FContentW: Integer;
    // width the Name and Type columns need, scroll bar included
    FCurTab: Integer;
    FDeferRow: Integer;
    // click on a selected row: narrow to it on release
    FDir: String;
    FDirStamp: int64;
    FDragArmed: Boolean;
    FDragStart: TPoint;
    FEm, FRowH: Integer;
    FError: String;
    FFilter: String;
    // names shown must contain this (or match it, with * ?)
    FFiltered: Integer;       // items the filter hides
    FFilterEdit: TEdit;
    FGrid: TPaneGrid;
    FGridH, FGridW: Integer;
    // size LayoutColumns last saw: a drag survives until it changes
    FHeaderMenu: TPopupMenu;
    FHoverRow: Integer;
    FIndex: Integer;
    FInTrash: Boolean;        // the folder is a Trash's files folder
    FItems: TFileList;
    FLineColor, FHoverColor, FDimColor, FSelInactive, FFolderColor: TColor;
    FNameDragDir: String;     // the folder FNameDragW was dragged in
    FNameDragW: Integer;
    // Name width the user dragged; 0: fit the names on screen
    FNotAnswering: Boolean;
    // the folder could not be read, and took over a second to say so
    FOnActivate: TNotifyEvent;
    FOnChange: TNotifyEvent;
    FOnMenu: TPaneMenuEvent;
    FOnOpen: TPaneOpenEvent;
    FOnPasteInto: TPanePasteEvent;
    FOnZoom: TPaneZoomEvent;
    FPathEdit: TPathEdit;
    FSizeGen: Integer;
    FTabs: TList;
    FTabsCtl: TTabControl;
    FTypeAhead: String;
    FTypeAheadTick: QWord;
    { The ".." row: shown first, except at the top of a drive. It is not in
      FItems, so no command ever acts on it; FUpItem only draws it. }
    FUp: Boolean;
    FUpItem: TFileItem;
    procedure ApplySortFromSettings;
    procedure Changed;
    function ColTitle(ACol: TColId): String;
    procedure ComputeColors;
    function CurTab: TPaneTab;
    procedure DoNavigate(const ADir: String; AAddHistory: Boolean;
      const ASelectName: String);
    procedure DrawGlyph(C: TCanvas; const R: TRect; AItem: TFileItem);
    procedure FilterChange(Sender: TObject);
    procedure FilterKeyDown(Sender: TObject; var Key: word;
      Shift: TShiftState);
    function FilterMatches(const AName: String): Boolean;
    function FirstItemRow: Integer;
    procedure GridDblClick(Sender: TObject);
    procedure GridDrawCell(Sender: TObject; ACol, ARow: Integer;
      ARect: TRect; AState: TGridDrawState);
    procedure GridEnter(Sender: TObject);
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
    procedure GridMouseWheel(Sender: TObject; Shift: TShiftState;
      WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
    procedure GridResize(Sender: TObject);
    procedure GridSelectCell(Sender: TObject; ACol, ARow: Integer;
      var CanSelect: Boolean);
    procedure GridShowHint(Sender: TObject; HintInfo: PHintInfo);
    procedure GridUTF8KeyPress(Sender: TObject; var UTF8Key: TUTF8Char);
    procedure HeaderClick(ACol: Integer);
    procedure HeaderKindClick(Sender: TObject);
    function IdxOfRow(ARow: Integer): Integer;
    function IsUpRow(ARow: Integer): Boolean;
    function OriginText(AItem: TFileItem): String;
    function PathCanPaste: Boolean;
    procedure PathEnter(Sender: TObject);
    function PathFolder: String;
    procedure PathKeyDown(Sender: TObject; var Key: word; Shift: TShiftState);
    procedure PathPasteInto(Sender: TObject);
    function ReadDirStamp: int64;
    function RowOfIdx(AIdx: Integer): Integer;
    function RowOfY(Y: Integer): Integer;
    procedure SelectRange(AFrom, ATo: Integer);
    procedure SyncTabStrip;
    procedure TabsChange(Sender: TObject);

  protected
    procedure Paint; override;

  public
    { Set when a numpad + - * key has been taken as a command, so its
      character does not also start type-ahead. }
    SkipCharTick: QWord;
    SortByKind: Boolean;
    SortCol: TSortColumn;
    SortDesc: Boolean;
    constructor CreatePane(AOwner: TComponent; AIndex: Integer);
    procedure ApplyFolderSize(AGen: Integer; const AName: String;
      ASize: int64);
    procedure CalculateFolderSizes(AOnlyCursor: Boolean);
    procedure CheckForChanges;
    procedure ClearFilter;
    procedure CloseTab;
    function CursorItem: TFileItem;
    function DropDirAt(X, Y: Integer; ASources: TStrings): String;
    function DropRowAt(X, Y: Integer; ASources: TStrings): Integer;
    procedure FocusGrid;
    procedure FocusPath;
    procedure GoBack;
    procedure GoForward;
    procedure GoUp;
    procedure InvertSelection;
    procedure LayoutColumns;
    procedure LayoutPane(AEm: Integer);
    procedure LoadTabs(const ATabs: TStrings; AActive: Integer);
    procedure Navigate(const ADir: String; AAddHistory: Boolean = True;
      const ASelectName: String = '');
    procedure NewTab;
    procedure NextTab;
    function PathOf(AItem: TFileItem): String;
    { Reads the folder again. }
    procedure Reload;
    procedure ReloadWait;
    { Brings back the most recently closed tab, with its history; False when
      there is none. }
    function ReopenTab: Boolean;
    procedure SaveTabs(ATabs: TStrings; out AActive: Integer);
    procedure SelectAll(AValue: Boolean);
    { Selects (or deselects) the names matching masks such as "*.jpg;*.png";
      returns how many matched. }
    function SelectByPattern(const APatterns: String;
      AValue: Boolean): Integer;
    { SelectedItems as copies, which the list owns: use these when a dialog
      will be open, as the pane may reload meanwhile and free its items. }
    function SelectedCopies: TList;         // caller frees
    function SelectedItems: TList;          // caller frees list (not items)
    function SelectedPaths: TStringList;    // caller frees
    function SelectionCount: Integer;
    procedure SelectName(const AName: String);
    procedure SetActive(AValue: Boolean);
    procedure ShowDropRow(ARow: Integer);
    procedure ShowFilter;
    procedure SortBy(ACol: TSortColumn);
    function StatusText: String;
    destructor Destroy; override;
    property Active: Boolean read FActive;
    property ContentWidth: Integer read FContentW;
    property Dir: String read FDir;
    property ErrorText: String read FError;
    property Filter: String read FFilter;
    property Grid: TPaneGrid read FGrid;
    property Index: Integer read FIndex;
    property InTrash: Boolean read FInTrash;
    property Items: TFileList read FItems;
    { The folder is on a drive that does not answer (a network drive that is
      off, say): every further question about it would wait as long again. }
    property NotAnswering: Boolean read FNotAnswering;
    property OnActivate: TNotifyEvent read FOnActivate write FOnActivate;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
    property OnMenu: TPaneMenuEvent read FOnMenu write FOnMenu;
    property OnOpen: TPaneOpenEvent read FOnOpen write FOnOpen;
    { "Paste into Folder" in the path bar's menu: ADir is the folder there. }
    property OnPasteInto: TPanePasteEvent read FOnPasteInto write FOnPasteInto;
    property OnZoom: TPaneZoomEvent read FOnZoom write FOnZoom;
    property PathEdit: TPathEdit read FPathEdit;
  end;

const
  DateFmt = 'yyyy-mm-dd  hh:nn';

implementation

procedure TPaneGrid.MouseDown(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
begin
  // On another column's border: take the click without starting a resize.
  if (CursorState = gcsColWidthChanging) and not NearSizableBorder(X) then
  begin
    Options := Options - [goColSizing];
    try
      inherited MouseDown(Button, Shift, X, Y);
    finally
      Options := Options + [goColSizing];
    end;
  end
  else
    inherited MouseDown(Button, Shift, X, Y);
end;

procedure TPaneGrid.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  // The grid offers every border for sizing; show the cursor only on ours.
  if NearSizableBorder(X) then ColSizingCursor := crHSplit
  else
    ColSizingCursor := crDefault;
  inherited MouseMove(Shift, X, Y);
end;

{ ---------- TPaneGrid ---------- }

function TPaneGrid.NearSizableBorder(X: Integer): Boolean;

  function Near(ACol: Integer): Boolean;
  begin
    Result := (ACol >= 0) and (ACol < ColCount) and
      IsFixedCellVisible(ACol, 0) and
      (Abs(X - CellRect(ACol, 0).Right) <= varColRowBorderTolerance);
  end;

var
  I: Integer;
begin
  if not AllSizable then Exit(Near(SizableCol));
  Result := False;
  for I := 0 to ColCount - 1 do if Near(I) then Exit(True);
end;

function TPaneGrid.OnSizableBorder(X: Integer): Boolean;
begin
  Result := (CursorState = gcsColWidthChanging) and NearSizableBorder(X);
end;

const
  ColTitles: array[TColId] of String = ('Name', 'Type', 'Size', 'Modified');

type
  TSizeThread = class(TThread)
  private
    FCurName: String;
    FCurSize: int64;
    FDir: String;
    FGen: Integer;
    FNames: TStringList;
    FPane: TFilePane;
    procedure Post;
    function SumTree(const APath: String): int64;

  protected
    procedure Execute; override;

  public
    constructor Create(APane: TFilePane; AGen: Integer;
      const ADir: String; ANames: TStrings);
    destructor Destroy; override;
  end;

  { ---------- TPaneTab ---------- }

constructor TPaneTab.Create(const ADir: String);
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
  FUpItem := TFileItem.Create;
  FUpItem.Name := '..';
  FUpItem.IsDir := True;
  FUpItem.Size := -1;
  FTabs := TList.Create;
  FClosedTabs := TList.Create;
  FHoverRow := -1;
  FDeferRow := -1;
  FAnchorRow := 1;

  FTabsCtl := TTabControl.Create(Self);
  FTabsCtl.Parent := Self;
  FTabsCtl.TabStop := False;
  FTabsCtl.OnChange := @TabsChange;
  FTabsCtl.Visible := False;

  FPathEdit := TPathEdit.Create(Self);
  FPathEdit.Parent := Self;
  FPathEdit.OnKeyDown := @PathKeyDown;
  FPathEdit.OnEnter := @PathEnter;
  FPathEdit.OnCanPasteInto := @PathCanPaste;
  FPathEdit.OnPasteInto := @PathPasteInto;

  FFilterEdit := TEdit.Create(Self);
  FFilterEdit.Parent := Self;
  FFilterEdit.Visible := False;
  FFilterEdit.TextHint := 'Filter this folder: part of a name, or *.jpg';
  FFilterEdit.OnChange := @FilterChange;
  FFilterEdit.OnKeyDown := @FilterKeyDown;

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
  // The wheel scrolls the list; the cursor stays on its item.
  FGrid.MouseWheelOption := mwGrid;
  // A horizontal bar appears only when names are wider than the pane.
  FGrid.ScrollBars := ssAutoBoth;
  FGrid.BorderStyle := bsNone;
  FGrid.GridLineWidth := 0;
  FGrid.TabStop := True;
  FGrid.OnDrawCell := @GridDrawCell;
  FGrid.OnMouseDown := @GridMouseDown;
  FGrid.OnMouseMove := @GridMouseMove;
  FGrid.OnHeaderSized := @GridHeaderSized;
  FGrid.OnMouseUp := @GridMouseUp;
  FGrid.OnMouseLeave := @GridMouseLeave;
  FGrid.OnDblClick := @GridDblClick;
  FGrid.OnKeyDown := @GridKeyDown;
  FGrid.OnUTF8KeyPress := @GridUTF8KeyPress;
  FGrid.OnEnter := @GridEnter;
  FGrid.OnSelectCell := @GridSelectCell;
  FGrid.OnMouseWheel := @GridMouseWheel;
  FGrid.OnResize := @GridResize;
  // Hint text comes from GridShowHint; Hint only has to be non-empty.
  FGrid.Hint := 'column titles';
  FGrid.ShowHint := True;
  FGrid.OnShowHint := @GridShowHint;

  FHeaderMenu := TPopupMenu.Create(Self);
  MI := NewMenuItem(FHeaderMenu);
  MI.Caption := 'Sort Type by Kind';
  MI.OnClick := @HeaderKindClick;
  FHeaderMenu.Items.Add(MI);

  SetLength(FCols, 4);
  FCols[0] := ciName; FCols[1] := ciType; FCols[2] := ciSize;
  FCols[3] := ciDate;
  ApplySortFromSettings;
  ComputeColors;
end;

procedure TFilePane.ApplyFolderSize(AGen: Integer; const AName: String;
  ASize: int64);
var
  I: Integer;
begin
  if AGen <> FSizeGen then Exit;    // the folder was reloaded meanwhile
  I := FItems.IndexOfName(AName);
  if I < 0 then Exit;
  FItems[I].Size := ASize;
  FItems[I].SizeBusy := False;
  FGrid.InvalidateRow(RowOfIdx(I));
  Changed;
end;

procedure TFilePane.ApplySortFromSettings;
begin
  SortCol := Settings.Panes[FIndex].SortCol;
  SortDesc := Settings.Panes[FIndex].SortDesc;
  SortByKind := Settings.Panes[FIndex].SortByKind;
end;

{ ---------- folder sizes ---------- }

procedure TFilePane.CalculateFolderSizes(AOnlyCursor: Boolean);
var
  Names: TStringList;
  NamesOwner: specialize TOwned<TStringList>;
  I: Integer;
begin
  Names := NamesOwner.Own(TStringList.Create);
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
end;

procedure TFilePane.Changed;
begin
  if Assigned(FOnChange) then FOnChange(Self);
end;

procedure TFilePane.CheckForChanges;
begin
  if FDir = '' then Exit;
  if not DirectoryExists(FDir) then
  begin
    Navigate(ParentDir(FDir), False);
    Exit;
  end;
  if ReadDirStamp <> FDirStamp then Reload;
end;

{ Hides the filter box and forgets the filter; the caller reloads if needed. }
procedure TFilePane.ClearFilter;
begin
  FFilter := '';
  FFiltered := 0;
  FFilterEdit.OnChange := nil;
  FFilterEdit.Text := '';
  FFilterEdit.OnChange := @FilterChange;
  if FFilterEdit.Visible then
  begin
    if FFilterEdit.Focused then FGrid.SetFocus;
    FFilterEdit.Visible := False;
    LayoutPane(FEm);
  end;
end;

procedure TFilePane.CloseTab;
begin
  if FTabs.Count <= 1 then Exit;
  // Kept, history and all, so Ctrl+Shift+T can bring it back.
  if CursorItem <> nil then CurTab.CursorName := CursorItem.Name;
  FClosedTabs.Add(FTabs[FCurTab]);
  if FClosedTabs.Count > 20 then
  begin
    TPaneTab(FClosedTabs[0]).Free;
    FClosedTabs.Delete(0);
  end;
  FTabs.Delete(FCurTab);
  if FCurTab >= FTabs.Count then FCurTab := FTabs.Count - 1;
  Navigate(CurTab.Dir, False, CurTab.CursorName);
end;

{ ---------- Trash ---------- }

function TFilePane.ColTitle(ACol: TColId): String;
begin
  Result := ColTitles[ACol];
  if FInTrash then case ACol of
      ciType: Result := 'Original location';
      ciDate: Result := 'Deleted';
      else;
    end;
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

function TFilePane.CursorItem: TFileItem;
var
  I: Integer;
begin
  I := IdxOfRow(FGrid.Row);
  if (I >= 0) and (I < FItems.Count) then Result := FItems[I]
  else
    Result := nil;      // the header, the ".." row or nothing
end;

function TFilePane.CurTab: TPaneTab;
begin
  if (FCurTab >= 0) and (FCurTab < FTabs.Count) then
    Result := TPaneTab(FTabs[FCurTab])
  else
    Result := nil;
end;

{ A folder as typed or pasted (a file:// address, ~) as a plain path. }
function ExpandTyped(const ADir: String): String;
begin
  Result := ADir;
  if Copy(Result, 1, 7) = 'file://' then Result := URIToPath(Result);
  if (Result = '~') or (Copy(Result, 1, 2) = '~/') {$IFDEF WINDOWS} or
    (Copy(Result, 1, 2) = '~\'){$ENDIF} then
    Result := HomeDir + Copy(Result, 2, MaxInt);
  Result := NormalizeDir(Result);
end;

procedure TFilePane.DoNavigate(const ADir: String; AAddHistory: Boolean;
  const ASelectName: String);
var
  Target, PrevDir, PrevName: String;
  T: TPaneTab;
begin
  Target := ExpandTyped(ADir);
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
  if AAddHistory and (PrevDir <> '') and (PrevDir <> Target) and
    (T <> nil) then
  begin
    T.Back.Add(PrevDir);
    if T.Back.Count > 50 then T.Back.Delete(0);
    T.Forward.Clear;
  end;
  // Going up: put the cursor on the folder we came from.
  if (ASelectName = '') and (PrevDir <> '') and
    (ParentDir(PrevDir) = Target) then PrevName := ExtractFileName(PrevDir)
  else
    PrevName := ASelectName;
  if Target <> PrevDir then ClearFilter;
  FDir := Target;
  if T <> nil then T.Dir := Target;
  FPathEdit.Text := FDir;
  Settings.AddRecent(FDir);
  Reload;
  if PrevName <> '' then SelectName(PrevName)
  else if FGrid.RowCount > 1 then FGrid.Row := FirstItemRow;
  FAnchorRow := FGrid.Row;
  SyncTabStrip;
  Changed;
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
    if AItem.LinkBroken then C.Pen.Color := clRed else C.Pen.Color :=
        clWindowText;
    C.Line(X, Y + S - 1, X + S div 2, Y + S div 2 - 1);
    C.Line(X + S div 2, Y + S div 2 - 1, X + S div 4, Y + S div 2 - 1);
    C.Line(X + S div 2, Y + S div 2 - 1, X + S div 2, Y + S * 3 div 4 - 1);
  end;
end;

function TFilePane.DropDirAt(X, Y: Integer; ASources: TStrings): String;
var
  R: Integer;
begin
  R := DropRowAt(X, Y, ASources);
  if IsUpRow(R) then Result := ParentDir(FDir)
  else if R > 0 then Result := PathOf(FItems[IdxOfRow(R)])
  else
    Result := FDir;
end;

{ The folder row a drop at (X, Y) would go into, or -1 when the drop goes
  into this pane's folder. A dragged folder is never its own target. }
function TFilePane.DropRowAt(X, Y: Integer; ASources: TStrings): Integer;
var
  R: Integer;
begin
  Result := -1;
  R := RowOfY(Y);
  if IsUpRow(R) then Exit(R);
  if (R > 0) and (IdxOfRow(R) >= 0) and (IdxOfRow(R) < FItems.Count) and
    FItems[IdxOfRow(R)].IsDir and ((ASources = nil) or
    (ASources.IndexOf(PathOf(FItems[IdxOfRow(R)])) < 0)) then Result := R;
end;

procedure TFilePane.FilterChange(Sender: TObject);
begin
  FFilter := Trim(FFilterEdit.Text);
  Reload;
  if FGrid.RowCount > 1 then FGrid.Row := FirstItemRow;
end;

procedure TFilePane.FilterKeyDown(Sender: TObject; var Key: word;
  Shift: TShiftState);
begin
  case Key of
    VK_ESCAPE:
    begin
      ClearFilter;
      Reload;
      FocusGrid;
      Key := 0;
    end;
    VK_RETURN, VK_DOWN:
    begin
      FocusGrid;
      Key := 0;
    end;
  end;
end;

{ ---------- filter ---------- }

function TFilePane.FilterMatches(const AName: String): Boolean;
begin
  if (Pos('*', FFilter) > 0) or (Pos('?', FFilter) > 0) then
    Result := MatchesMaskList(AName, FFilter, ';', False)
  else
    Result := Pos(UTF8LowerCase(FFilter), UTF8LowerCase(AName)) > 0;
end;

{ Where the cursor goes in a fresh listing: the first item, or ".." when
  the folder is empty. }
function TFilePane.FirstItemRow: Integer;
begin
  if FItems.Count > 0 then Result := RowOfIdx(0) else Result := 1;
end;

procedure TFilePane.FocusGrid;
begin
  if FGrid.CanFocus then FGrid.SetFocus;
end;

procedure TFilePane.FocusPath;
begin
  if FPathEdit.CanFocus then
  begin
    FPathEdit.SetFocus;
    FPathEdit.SelectAll;
  end;
end;

procedure TFilePane.GoBack;
var
  T: TPaneTab;
  D: String;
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
  D: String;
begin
  T := CurTab;
  if (T = nil) or (T.Forward.Count = 0) then Exit;
  D := T.Forward[T.Forward.Count - 1];
  T.Forward.Delete(T.Forward.Count - 1);
  T.Back.Add(FDir);
  Navigate(D, False);
end;

procedure TFilePane.GoUp;
begin
  if not IsRootDir(FDir) then Navigate(ParentDir(FDir));
end;

procedure TFilePane.GridDblClick(Sender: TObject);
var
  P: TPoint;
  R: Integer;
begin
  P := FGrid.ScreenToClient(Mouse.CursorPos);
  R := RowOfY(P.Y);
  if IsUpRow(R) then GoUp
  else if (R > 0) and Assigned(FOnOpen) then
    FOnOpen(Self, FItems[IdxOfRow(R)]);
end;

procedure TFilePane.GridDrawCell(Sender: TObject; ACol, ARow: Integer;
  ARect: TRect; AState: TGridDrawState);
var
  C: TCanvas;
  Item: TFileItem;
  Col: TColId;
  S, Arrow: String;
  Bg, Fg: TColor;
  TX, G, Pad: Integer;
  TS: TTextStyle;
  IsCursor, Sel: Boolean;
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
    S := ColTitle(Col);
    Arrow := '';
    if ((Col = ciName) and (SortCol = scName)) or
      ((Col = ciType) and (SortCol = scType)) or
      ((Col = ciSize) and (SortCol = scSize)) or
      ((Col = ciDate) and (SortCol = scDate)) then
    begin
      if SortDesc then Arrow := ' ▼' else Arrow := ' ▲';
      if (Col = ciType) and SortByKind then S := 'Kind';
    end;
    if Col in [ciSize] then
      TS.Alignment := taRightJustify else TS.Alignment := taLeftJustify;
    C.TextRect(Rect(ARect.Left + Pad, ARect.Top, ARect.Right -
      Pad, ARect.Bottom),
      ARect.Left + Pad, ARect.Top, S + Arrow, TS);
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

  if IsUpRow(ARow) then Item := FUpItem
  else
  begin
    if (IdxOfRow(ARow) < 0) or (IdxOfRow(ARow) >= FItems.Count) then Exit;
    Item := FItems[IdxOfRow(ARow)];
  end;
  IsCursor := (ARow = FGrid.Row);
  // With nothing selected, commands act on the cursor's item: show it so.
  Sel := Item.Selected or (IsCursor and (Item <> FUpItem) and
    (SelectionCount = 0));

  Fg := clWindowText;
  if Sel then
  begin
    if FActive then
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

  if not Sel then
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
      DrawGlyph(C, Rect(ARect.Left + Pad, ARect.Top +
        (FRowH - G) div 2, ARect.Left + Pad + G, ARect.Top +
        (FRowH - G) div 2 + G), Item);
      C.Brush.Style := bsClear;
      TX := ARect.Left + Pad * 2 + G;
      C.TextRect(Rect(TX, ARect.Top, ARect.Right - Pad, ARect.Bottom), TX,
        ARect.Top, Item.Name, TS);
    end;
    ciType:
    begin
      C.Brush.Style := bsClear;
      if Item = FUpItem then
      begin
        C.Font.Color := FDimColor;
        S := 'Up one level';
      end
      else if FInTrash then S := OriginText(Item)
      else if Item.IsDir then
      begin
        if not Sel then C.Font.Color := FDimColor;
        S := 'Folder';
      end
      else
        S := Item.DisplayType;
      C.TextRect(Rect(ARect.Left + Pad, ARect.Top, ARect.Right -
        Pad, ARect.Bottom),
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
        if not Sel and (Item.Size < 0) then C.Font.Color := FDimColor;
      end
      else
        S := FormatSize(Item.Size);
      C.TextRect(Rect(ARect.Left + Pad, ARect.Top, ARect.Right -
        Pad, ARect.Bottom),
        ARect.Left + Pad, ARect.Top, S, TS);
    end;
    ciDate:
    begin
      C.Brush.Style := bsClear;
      if Item <> FUpItem then
        C.TextRect(Rect(ARect.Left + Pad, ARect.Top, ARect.Right - Pad, ARect.Bottom),
          ARect.Left + Pad, ARect.Top, FormatDateTime(DateFmt,
          Item.MTime), TS);
    end;
  end;
  C.Brush.Style := bsSolid;

  // 1-pixel horizontal gridline at every zoom level.
  C.Pen.Width := 1;
  C.Pen.Color := FLineColor;
  C.Line(ARect.Left, ARect.Bottom - 1, ARect.Right, ARect.Bottom - 1);

  // Cursor frame: tells the cursor apart from the other selected rows.
  if IsCursor then
  begin
    if FActive then C.Pen.Color := clHighlight else C.Pen.Color := FDimColor;
    C.Line(ARect.Left, ARect.Top, ARect.Right, ARect.Top);
    C.Line(ARect.Left, ARect.Bottom - 1, ARect.Right, ARect.Bottom - 1);
    if ACol = 0 then C.Line(ARect.Left, ARect.Top, ARect.Left, ARect.Bottom);
    if ACol = High(FCols) then
      C.Line(ARect.Right - 1, ARect.Top, ARect.Right - 1, ARect.Bottom);
  end;
end;

procedure TFilePane.GridEnter(Sender: TObject);
begin
  if Assigned(FOnActivate) then FOnActivate(Self);
end;

procedure TFilePane.GridHeaderSized(Sender: TObject; IsColumn: Boolean;
  Index: Integer);
begin
  if not IsColumn or (Index <> FGrid.SizableCol) then Exit;
  FNameDragW := FGrid.ColWidths[Index];
  FNameDragDir := FDir;
  LayoutColumns;   // the other columns take up the room again
end;

{ ---------- keyboard ---------- }

procedure TFilePane.GridKeyDown(Sender: TObject; var Key: word;
  Shift: TShiftState);
var
  Item: TFileItem;
  I, R: Integer;
begin
  Item := CursorItem;
  case Key of
    VK_RETURN:
      if (Shift = []) and IsUpRow(FGrid.Row) then
      begin
        GoUp;
        Key := 0;
      end
      else if (Shift = []) and (Item <> nil) then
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
        if (SelectionCount = 0) and (FFilter <> '') then
        begin
          ClearFilter;
          Reload;
        end
        else
          SelectAll(False);
        Key := 0;
      end;
    VK_HOME, VK_END:
      if (Shift = [ssShift]) or (Shift = [ssCtrl, ssShift]) then
      begin
        // (Ctrl+)Shift+Home / End add every row from the cursor to the
        // top / bottom of the list to the selection.
        if Key = VK_END then R := FGrid.RowCount - 1 else R := FGrid.FixedRows;
        for I := 0 to FItems.Count - 1 do
          if (RowOfIdx(I) >= Min(FGrid.Row, R)) and (RowOfIdx(I) <= Max(FGrid.Row, R))
          then FItems[I].Selected := True;
        FGrid.Row := R;
        FGrid.Invalidate;
        Changed;
        Key := 0;
      end;
    VK_UP, VK_DOWN, VK_PRIOR, VK_NEXT:
      if (Shift = [ssShift]) and (FItems.Count > 0) then
      begin
        // The selection runs from the anchor to the cursor's new row.
        case Key of
          VK_UP: R := -1;
          VK_DOWN: R := 1;
          VK_PRIOR: R := -Max(1, FGrid.VisibleRowCount - 1);
          else
            R := Max(1, FGrid.VisibleRowCount - 1);
        end;
        R := EnsureRange(FGrid.Row + R, FirstItemRow, FGrid.RowCount - 1);
        SelectRange(FAnchorRow, R);
        FGrid.Row := R;
        Key := 0;
      end;
  end;
end;

procedure TFilePane.GridMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  ACol, ARow, R: Integer;
  P: TPoint;
begin
  if Assigned(FOnActivate) then FOnActivate(Self);
  FGrid.MouseToCell(X, Y, ACol, ARow);
  R := RowOfY(Y);
  if R = 0 then
  begin
    if FGrid.OnSizableBorder(X) then Exit;
    // the grid resizes the Name column
    if Button = mbLeft then HeaderClick(ACol)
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
  FDeferRow := -1;
  if IsUpRow(R) then
  begin
    // ".." takes the cursor but is never selected or dragged; its menu is
    // the folder's own.
    FDragArmed := False;
    FGrid.Row := R;
    FGrid.Invalidate;
    Changed;
    if Button = mbRight then
    begin
      P := FGrid.ClientToScreen(Point(X, Y));
      if Assigned(FOnMenu) then FOnMenu(Self, P, True);
    end;
    Exit;
  end;
  FDragArmed := (Button = mbLeft) and not (ssCtrl in Shift) and
    not (ssShift in Shift);
  FDragStart := Point(X, Y);
  if Button = mbLeft then
  begin
    if FDragArmed and FItems[IdxOfRow(R)].Selected then
      // Keep a multi-selection so it can be dragged; narrowed on release.
      FDeferRow := R
    else if ssCtrl in Shift then
    begin
      // Starting a multi-selection keeps the item clicked before it.
      if (SelectionCount = 0) and (CursorItem <> nil) and (FGrid.Row <> R) then
        CursorItem.Selected := True;
      FItems[IdxOfRow(R)].Selected := not FItems[IdxOfRow(R)].Selected;
      FAnchorRow := R;
    end
    else if ssShift in Shift then
    begin
      SelectRange(FAnchorRow, R);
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
    if not FItems[IdxOfRow(R)].Selected then SelectAll(False);
    FGrid.Row := R;
    FAnchorRow := R;
    FGrid.Invalidate;
    P := FGrid.ClientToScreen(Point(X, Y));
    if Assigned(FOnMenu) then FOnMenu(Self, P, False);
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

procedure TFilePane.GridMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  R, Old: Integer;
begin
  if FDragArmed and (ssLeft in Shift) and
    ((Abs(X - FDragStart.X) > 6) or (Abs(Y - FDragStart.Y) > 6)) then
  begin
    FDragArmed := False;
    FDeferRow := -1;
    FGrid.BeginDrag(True);
    Exit;
  end;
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

procedure TFilePane.GridMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  FDragArmed := False;
  if (Button = mbLeft) and (FDeferRow > 0) and
    (FDeferRow < FGrid.RowCount) then
  begin
    SelectAll(False);
    FAnchorRow := FDeferRow;
    FGrid.Invalidate;
    Changed;
  end;
  FDeferRow := -1;
end;

procedure TFilePane.GridMouseWheel(Sender: TObject; Shift: TShiftState;
  WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
begin
  if ssCtrl in Shift then
  begin
    Handled := True;
    if Assigned(FOnZoom) then FOnZoom(Self, Sign(WheelDelta));
  end;
end;

procedure TFilePane.GridResize(Sender: TObject);
begin
  // Scroll bars coming and going change only the client area: keep a
  // dragged Name width until the pane itself changes size.
  if (FGrid.Width = FGridW) and (FGrid.Height = FGridH) then Exit;
  LayoutColumns;
end;

procedure TFilePane.GridSelectCell(Sender: TObject; ACol, ARow: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  // Shift extends from the anchor; any other move takes it along.
  if not (ssShift in GetKeyShiftState) then FAnchorRow := ARow;
  FGrid.Invalidate;
  Changed;
end;

{ Each column title's hint names its sort key; the rows have none. The LCL
  asks just before it shows a hint, and asks again once the mouse leaves
  CursorRect (the title it was for), so the text always fits the place. }
procedure TFilePane.GridShowHint(Sender: TObject; HintInfo: PHintInfo);
var
  C, R: Integer;
begin
  HintInfo^.HintStr := '';
  if RowOfY(HintInfo^.CursorPos.Y) <> 0 then Exit;
  if FGrid.OnSizableBorder(HintInfo^.CursorPos.X) then Exit;
  FGrid.MouseToCell(HintInfo^.CursorPos.X, HintInfo^.CursorPos.Y, C, R);
  if (C < 0) or (C > High(FCols)) then Exit;
  case FCols[C] of
    ciName: HintInfo^.HintStr := 'Sort by Name (Ctrl+1; again reverses)';
    ciType: HintInfo^.HintStr :=
        'Sort by Type (Ctrl+2; again reverses). Right-click: sort Type by Kind';
    ciSize: HintInfo^.HintStr := 'Sort by Size (Ctrl+3; again reverses)';
    else
      HintInfo^.HintStr := 'Sort by Modified (Ctrl+4; again reverses)';
  end;
  HintInfo^.CursorRect := FGrid.CellRect(C, R);
end;

procedure TFilePane.GridUTF8KeyPress(Sender: TObject; var UTF8Key: TUTF8Char);
var
  I, Start: Integer;
  Prefix: String;
begin
  // Type-ahead: typing jumps to the first matching name (never a search).
  if (UTF8Key = '') or (Ord(UTF8Key[1]) < 32) then Exit;
  if (GetTickCount64 - SkipCharTick < 300) and
    ((UTF8Key = '+') or (UTF8Key = '-') or (UTF8Key = '*')) then
  begin
    SkipCharTick := 0;
    UTF8Key := '';
    Exit;
  end;
  if GetTickCount64 - FTypeAheadTick > 1000 then FTypeAhead := '';
  FTypeAheadTick := GetTickCount64;
  FTypeAhead := FTypeAhead + UTF8Key;
  Prefix := UTF8LowerCase(FTypeAhead);
  UTF8Key := '';
  if FItems.Count = 0 then Exit;
  // A fresh first letter moves on from the cursor, so repeating it cycles.
  if UTF8Length(FTypeAhead) > 1 then Start := Max(0, IdxOfRow(FGrid.Row))
  else
    Start := Max(0, IdxOfRow(FGrid.Row) + 1);
  for I := 0 to FItems.Count - 1 do
    if UTF8Copy(UTF8LowerCase(FItems[(Start + I) mod FItems.Count].Name),
      1, UTF8Length(Prefix)) = Prefix then
    begin
      FGrid.Row := RowOfIdx((Start + I) mod FItems.Count);
      FAnchorRow := FGrid.Row;   // even when Shift typed the letter
      Break;
    end;
end;

procedure TFilePane.HeaderClick(ACol: Integer);
begin
  if (ACol < 0) or (ACol > High(FCols)) then Exit;
  case FCols[ACol] of
    ciName: SortBy(scName);
    ciType: SortBy(scType);
    ciSize: SortBy(scSize);
    else
      SortBy(scDate);
  end;
end;

procedure TFilePane.HeaderKindClick(Sender: TObject);
begin
  SortByKind := not SortByKind;
  SortCol := scType;
  Settings.Panes[FIndex].SortByKind := SortByKind;
  Settings.Panes[FIndex].SortCol := SortCol;
  ReloadWait;
end;

function TFilePane.IdxOfRow(ARow: Integer): Integer;
begin
  Result := ARow - 1 - Ord(FUp);
end;

procedure TFilePane.InvertSelection;
var
  I: Integer;
begin
  for I := 0 to FItems.Count - 1 do FItems[I].Selected :=
      not FItems[I].Selected;
  FGrid.Invalidate;
  Changed;
end;

function TFilePane.IsUpRow(ARow: Integer): Boolean;
begin
  Result := FUp and (ARow = 1);
end;

procedure TFilePane.LayoutColumns;
var
  C: TCanvas;
  Avail, Pad, TypeW, SizeW, DateW, MinName, NameW, NameNeed,
  NameTextW, I, W, DPad, G, First, Last, Spare: Integer;
  ShowSize, ShowDate: Boolean;
  Cols: array of TColId;
begin
  if (FEm <= 0) or not FGrid.HandleAllocated then Exit;
  C := FGrid.Canvas;
  C.Font := FGrid.Font;
  Pad := FEm;
  FGridW := FGrid.Width;
  FGridH := FGrid.Height;
  Avail := FGrid.ClientWidth;
  if Avail <= 0 then Exit;
  TypeW := C.TextWidth(ColTitle(ciType) + ' ▲');
  for I := 0 to Min(FItems.Count, 3000) - 1 do   // enough to size the column
  begin
    if FInTrash then W := C.TextWidth(OriginText(FItems[I]))
    else
      W := C.TextWidth(FItems[I].DisplayType);
    if W > TypeW then TypeW := W;
  end;
  if FInTrash then TypeW :=
      Min(TypeW, Avail * 2 div 5) + Pad   // original folders are long
  else
    TypeW := Min(TypeW, C.TextWidth('.abcdefghij')) + Pad;
  SizeW := Max(C.TextWidth('999.9 MB'),
    C.TextWidth(ColTitles[ciSize] + ' ▲')) + Pad;
  DateW := Max(C.TextWidth(FormatDateTime(DateFmt,
    EncodeDate(2026, 12, 28) + EncodeTime(23, 58, 0, 0))),
    C.TextWidth(ColTitle(ciDate) + ' ▲')) + Pad;
  MinName := 12 * FEm;
  // Name fits its longest entry on screen: glyph and text as GridDrawCell
  // lays them out. Scrolling keeps the width; a Name header click re-fits.
  C.Font.Style := [fsBold];
  NameTextW := C.TextWidth(ColTitle(ciName) + ' ▲');
  C.Font.Style := [];
  if FRowH > 0 then
  begin
    First := Max(0, IdxOfRow(FGrid.TopRow));
    Last := Min(FItems.Count - 1, IdxOfRow(FGrid.TopRow +
      (FGrid.ClientHeight - FRowH) div FRowH));
    for I := First to Last do
    begin
      W := C.TextWidth(FItems[I].Name);
      if W > NameTextW then NameTextW := W;
    end;
  end;
  DPad := Max(3, FEm div 3);
  G := FRowH - 2 * Max(2, FRowH div 5);
  NameNeed := NameTextW + 3 * DPad + G + 1;
  // Name is as wide as it needs (or as dragged).
  if FNameDragW > 0 then NameW := FNameDragW else NameW := NameNeed;
  NameW := Max(NameW, FEm * 4);
  // Breakpoints: Date drops first, then Size. Name and Type always stay.
  // Name's real width counts, up to MinName: long names scroll instead.
  MinName := Min(MinName, NameW);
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
  if FGrid.ColCount <> Length(FCols) then FGrid.ColCount := Length(FCols);
  // Spare room goes to the last column, so the header runs the full width.
  FContentW := NameW + TypeW + GetSystemMetrics(SM_CXVSCROLL);
  Spare := Max(0, Avail - NameW - TypeW - IfThen(ShowSize, SizeW, 0) -
    IfThen(ShowDate, DateW, 0));
  for I := 0 to High(FCols) do
  begin
    case FCols[I] of
      ciName: W := NameW;
      ciType: W := TypeW;
      ciSize: W := SizeW;
      ciDate: W := DateW;
      else
        W := 0;
    end;
    if (I = High(FCols)) and (I > 0) then Inc(W, Spare);
    if FGrid.ColWidths[I] <> W then FGrid.ColWidths[I] := W;
  end;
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
  if FFilterEdit.Visible then
  begin
    FFilterEdit.SetBounds(Pad, Y, W - 2 * Pad, PathH);
    Inc(Y, PathH + Pad);
  end;
  FGrid.SetBounds(0, Y, W, Max(0, ClientHeight - Y));
  FGrid.DefaultRowHeight := FRowH;
  // A wider target for the draggable borders: both bars of the grip
  // (the setting is global: the panes and the Find window use the same).
  varColRowBorderTolerance := Max(7, AEm div 2);
  if FGrid.RowCount > 0 then FGrid.RowHeights[0] := FRowH;
  LayoutColumns;
end;

procedure TFilePane.LoadTabs(const ATabs: TStrings; AActive: Integer);
var
  I: Integer;
  D: String;
begin
  for I := 0 to FTabs.Count - 1 do TPaneTab(FTabs[I]).Free;
  FTabs.Clear;
  for I := 0 to ATabs.Count - 1 do
  begin
    D := ATabs[I];
    while not IsRootDir(D) and not DirectoryExists(D) do D := ParentDir(D);
    if not DirectoryExists(D) then D := HomeDir;
    // a drive that is gone
    FTabs.Add(TPaneTab.Create(D));
  end;
  if FTabs.Count = 0 then FTabs.Add(TPaneTab.Create(HomeDir));
  FCurTab := EnsureRange(AActive, 0, FTabs.Count - 1);
  Navigate(CurTab.Dir, False);
end;

{ The hourglass while a folder is read, up to the repaint: a slow drive would
  otherwise look like a click that did nothing. }
procedure TFilePane.Navigate(const ADir: String; AAddHistory: Boolean;
  const ASelectName: String);
begin
  BeginWait;
  try
    DoNavigate(ADir, AAddHistory, ASelectName);
    FGrid.Update;   // paint the new listing before the cursor goes back
  finally
    EndWait;
  end;
end;

procedure TFilePane.NewTab;
var
  T: TPaneTab;
begin
  T := TPaneTab.Create(FDir);
  if CursorItem <> nil then CurTab.CursorName := CursorItem.Name;
  FTabs.Insert(FCurTab + 1, T);
  FCurTab := FCurTab + 1;
  if (CursorItem <> nil) and CursorItem.IsDir then
    Navigate(PathOf(CursorItem), False)
  else
    Navigate(FDir, False);
end;

procedure TFilePane.NextTab;
begin
  if FTabs.Count <= 1 then Exit;
  if CursorItem <> nil then CurTab.CursorName := CursorItem.Name;
  FCurTab := (FCurTab + 1) mod FTabs.Count;
  Navigate(CurTab.Dir, False, CurTab.CursorName);
end;

{ The folder an item was deleted from, with the home folder shown as ~. }
function TFilePane.OriginText(AItem: TFileItem): String;
var
  H: String;
begin
  if AItem.TrashOrigin = '' then Exit('(unknown)');
  Result := ExtractFileDir(AItem.TrashOrigin);
  H := ExcludeTrailingPathDelimiter(HomeDir);
  if (Result = H) or (Copy(Result, 1, Length(H) + 1) = H + PathDelim) then
    Result := '~' + Copy(Result, Length(H) + 1, MaxInt);
end;

procedure TFilePane.Paint;
begin
  inherited Paint;
  // Accent line marks the active pane.
  if FActive then Canvas.Brush.Color := clHighlight
  else
    Canvas.Brush.Color := FLineColor;
  Canvas.FillRect(Rect(0, 0, ClientWidth, 3));
end;

function TFilePane.PathCanPaste: Boolean;
begin
  Result := PathFolder <> '';
end;

procedure TFilePane.PathEnter(Sender: TObject);
begin
  if Assigned(FOnActivate) then FOnActivate(Self);
end;

{ The folder the path bar names, typed over or not; '' if there is none. }
function TFilePane.PathFolder: String;
begin
  Result := ExpandTyped(Trim(FPathEdit.Text));
  if not IsAbsolutePath(Result) or not DirectoryExists(Result) then
    Result := '';
end;

procedure TFilePane.PathKeyDown(Sender: TObject; var Key: word;
  Shift: TShiftState);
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

function TFilePane.PathOf(AItem: TFileItem): String;
begin
  Result := CombinePath(FDir, AItem.Name);
end;

procedure TFilePane.PathPasteInto(Sender: TObject);
var
  Target: String;
begin
  Target := PathFolder;
  if (Target <> '') and Assigned(FOnPasteInto) then FOnPasteInto(Self, Target);
end;

function TFilePane.ReadDirStamp: int64;
var
  St: TFileInfo;
begin
  if FileInfo(FDir, St) then Result := St.Stamp
  else
    Result := -1;
end;

procedure TFilePane.Reload;
var
  CurName, AnchorName, Err: String;
  Sel: TStringList;
  SelOwner: specialize TOwned<TStringList>;
  I, TopRowKeep: Integer;
  Started: QWord;
begin
  Inc(FSizeGen);   // results from older size threads are ignored
  CurName := '';
  if CursorItem <> nil then CurName := CursorItem.Name;
  AnchorName := '';
  I := IdxOfRow(FAnchorRow);
  if (I >= 0) and (I < FItems.Count) then AnchorName := FItems[I].Name;
  TopRowKeep := FGrid.TopRow;
  Sel := SelOwner.Own(TStringList.Create);
  Sel.Sorted := True;
  for I := 0 to FItems.Count - 1 do if FItems[I].Selected then
      Sel.Add(FItems[I].Name);
  // The stamp is read before the folder: a change made during the scan
  // then still shows as a newer stamp, and the next check reads again.
  FDirStamp := ReadDirStamp;
  Started := GetTickCount64;
  if ScanFolder(FDir, FItems, Err) then FError := ''
  else
    FError := 'Cannot read folder: ' + Err;
  FNotAnswering := (FError <> '') and (GetTickCount64 - Started >= 1000);
  FInTrash := TrashInfoDir(FDir) <> '';
  if FInTrash then LoadTrashInfo(FDir, FItems);
  FFiltered := 0;
  if FFilter <> '' then for I := FItems.Count - 1 downto 0 do
      if not FilterMatches(FItems[I].Name) then
      begin
        FItems.Delete(I);
        Inc(FFiltered);
      end;
  FItems.Sort(SortCol, SortDesc, SortByKind);
  for I := 0 to FItems.Count - 1 do FItems[I].Selected :=
      Sel.IndexOf(FItems[I].Name) >= 0;
  FUp := (FDir <> '') and not IsRootDir(FDir);
  FGrid.RowCount := 1 + Ord(FUp) + FItems.Count;
  FHoverRow := -1;
  if FDir <> FNameDragDir then FNameDragW := 0;
  // a new folder fits its names
  LayoutColumns;
  if CurName <> '' then
  begin
    I := FItems.IndexOfName(CurName);
    if I >= 0 then
    begin
      if (TopRowKeep >= 1) and (TopRowKeep < FGrid.RowCount) then
        FGrid.TopRow := TopRowKeep;
      FGrid.Row := RowOfIdx(I);
    end;
  end;
  // The Shift anchor stays with its item too.
  I := -1;
  if AnchorName <> '' then I := FItems.IndexOfName(AnchorName);
  if I >= 0 then FAnchorRow := RowOfIdx(I) else FAnchorRow := FGrid.Row;
  LayoutColumns;   // fit Name to the rows now on screen
  FGrid.Invalidate;
  Changed;
end;

{ Reload, asked for by the user (Refresh, a sort): the folder is read again,
  so a big or slow one shows the hourglass up to the repaint. Not for the
  quiet reloads (a change noticed, the filter as it is typed): the pointer
  would flicker for nothing. }
procedure TFilePane.ReloadWait;
begin
  BeginWait;
  try
    Reload;
    FGrid.Update;
  finally
    EndWait;
  end;
end;

function TFilePane.ReopenTab: Boolean;
var
  T: TPaneTab;
  D: String;
begin
  Result := FClosedTabs.Count > 0;
  if not Result then Exit;
  T := TPaneTab(FClosedTabs[FClosedTabs.Count - 1]);
  FClosedTabs.Delete(FClosedTabs.Count - 1);
  if CursorItem <> nil then CurTab.CursorName := CursorItem.Name;
  // Its folder may be gone since: the nearest one that is left.
  D := T.Dir;
  while not IsRootDir(D) and not DirectoryExists(D) do D := ParentDir(D);
  if not DirectoryExists(D) then D := HomeDir;
  FTabs.Insert(FCurTab + 1, T);
  FCurTab := FCurTab + 1;
  if D = T.Dir then Navigate(D, False, T.CursorName)
  else
    Navigate(D, False);
end;

function TFilePane.RowOfIdx(AIdx: Integer): Integer;
begin
  Result := AIdx + 1 + Ord(FUp);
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

procedure TFilePane.SaveTabs(ATabs: TStrings; out AActive: Integer);
var
  I: Integer;
begin
  ATabs.Clear;
  for I := 0 to FTabs.Count - 1 do ATabs.Add(TPaneTab(FTabs[I]).Dir);
  AActive := FCurTab;
end;

procedure TFilePane.SelectAll(AValue: Boolean);
var
  I: Integer;
begin
  for I := 0 to FItems.Count - 1 do FItems[I].Selected := AValue;
  FGrid.Invalidate;
  Changed;
end;

{ ---------- selection & queries ---------- }

function TFilePane.SelectByPattern(const APatterns: String;
  AValue: Boolean): Integer;
var
  Masks: String;
  I: Integer;
begin
  Result := 0;
  Masks := Trim(StringReplace(APatterns, ',', ';', [rfReplaceAll]));
  if Masks = '' then Exit;
  for I := 0 to FItems.Count - 1 do
    if MatchesMaskList(FItems[I].Name, Masks, ';', False) then
    begin
      FItems[I].Selected := AValue;
      Inc(Result);
    end;
  FGrid.Invalidate;
  Changed;
end;

function TFilePane.SelectedCopies: TList;
var
  L: TList;
  LOwner: specialize TOwned<TList>;
  I: Integer;
begin
  Result := TObjectList.Create(True);
  L := LOwner.Own(SelectedItems);
  for I := 0 to L.Count - 1 do
    Result.Add(TFileItem.CreateCopy(TFileItem(L[I])));
end;

function TFilePane.SelectedItems: TList;
var
  I: Integer;
begin
  Result := TList.Create;
  for I := 0 to FItems.Count - 1 do if FItems[I].Selected then
      Result.Add(FItems[I]);
  if (Result.Count = 0) and (CursorItem <> nil) then Result.Add(CursorItem);
end;

function TFilePane.SelectedPaths: TStringList;
var
  L: TList;
  LOwner: specialize TOwned<TList>;
  I: Integer;
begin
  Result := TStringList.Create;
  L := LOwner.Own(SelectedItems);
  for I := 0 to L.Count - 1 do Result.Add(PathOf(TFileItem(L[I])));
end;

function TFilePane.SelectionCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FItems.Count - 1 do if FItems[I].Selected then Inc(Result);
end;

procedure TFilePane.SelectName(const AName: String);
var
  I: Integer;
begin
  I := FItems.IndexOfName(AName);
  if I >= 0 then FGrid.Row := RowOfIdx(I)
  else if FGrid.RowCount > 1 then FGrid.Row := FirstItemRow;
end;

{ Selects the items on rows AFrom to ATo, in either order, and no others. }
procedure TFilePane.SelectRange(AFrom, ATo: Integer);
var
  I: Integer;
begin
  for I := 0 to FItems.Count - 1 do FItems[I].Selected :=
      (RowOfIdx(I) >= Min(AFrom, ATo)) and (RowOfIdx(I) <= Max(AFrom, ATo));
  FGrid.Invalidate;
  Changed;
end;

procedure TFilePane.SetActive(AValue: Boolean);
begin
  if FActive = AValue then Exit;
  FActive := AValue;
  Invalidate;
  FGrid.Invalidate;
end;

{ Hover-highlights the row a drop would go into; 0 or less clears it. }
procedure TFilePane.ShowDropRow(ARow: Integer);
var
  Old: Integer;
begin
  if ARow = FHoverRow then Exit;
  Old := FHoverRow;
  FHoverRow := ARow;
  if Old > 0 then FGrid.InvalidateRow(Old);
  if ARow > 0 then FGrid.InvalidateRow(ARow);
end;

procedure TFilePane.ShowFilter;
begin
  if not FFilterEdit.Visible then
  begin
    FFilterEdit.Visible := True;
    LayoutPane(FEm);
  end;
  FFilterEdit.SetFocus;
  FFilterEdit.SelectAll;
end;

{ Sorts by ACol; asked again for the column already sorted on, reverses it
  (a header click, or Ctrl+1 to Ctrl+4). }
procedure TFilePane.SortBy(ACol: TSortColumn);
begin
  if ACol = SortCol then SortDesc := not SortDesc
  else
  begin
    SortCol := ACol;
    SortDesc := False;
  end;
  Settings.Panes[FIndex].SortCol := SortCol;
  Settings.Panes[FIndex].SortDesc := SortDesc;
  if ACol = scName then FNameDragW := 0;   // re-fit to the names on screen
  ReloadWait;
end;

function TFilePane.StatusText: String;
var
  Dirs, Files, Sel, I: Integer;
  SelBytes: int64;
  SB: TStringBuilder;
  SBOwner: specialize TOwned<TStringBuilder>;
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
  SB := SBOwner.Own(TStringBuilder.Create);
  SB.Append(Format('%d folders, %d files', [Dirs, Files]));
  if Sel > 0 then SB.Append(Format('  ·  %d selected (%s)',
      [Sel, FormatSize(SelBytes)]));
  if FFilter <> '' then SB.Append(
      Format('  ·  filtered: %d hidden (Esc shows all)', [FFiltered]));
  Result := SB.ToString;
end;

procedure TFilePane.SyncTabStrip;
var
  I: Integer;
  N: String;
begin
  FTabsCtl.Tabs.BeginUpdate;
  try
    while FTabsCtl.Tabs.Count > FTabs.Count do
      FTabsCtl.Tabs.Delete(FTabsCtl.Tabs.Count - 1);
    for I := 0 to FTabs.Count - 1 do
    begin
      N := ExtractFileName(TPaneTab(FTabs[I]).Dir);
      if N = '' then N := TPaneTab(FTabs[I]).Dir;     // a root: "/", "C:\"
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
  if FTabsCtl.TabIndex <> FCurTab then FTabsCtl.TabIndex := FCurTab;
  if FTabsCtl.Visible <> (FTabs.Count > 1) then
  begin
    FTabsCtl.Visible := FTabs.Count > 1;
    LayoutPane(FEm);
  end;
end;

procedure TFilePane.TabsChange(Sender: TObject);
begin
  if (FTabsCtl.TabIndex < 0) or (FTabsCtl.TabIndex = FCurTab) then Exit;
  if CursorItem <> nil then CurTab.CursorName := CursorItem.Name;
  FCurTab := FTabsCtl.TabIndex;
  Navigate(CurTab.Dir, False, CurTab.CursorName);
  FocusGrid;
end;

destructor TFilePane.Destroy;
var
  I: Integer;
begin
  Inc(FSizeGen);
  for I := 0 to FTabs.Count - 1 do TPaneTab(FTabs[I]).Free;
  FTabs.Free;
  for I := 0 to FClosedTabs.Count - 1 do TPaneTab(FClosedTabs[I]).Free;
  FClosedTabs.Free;
  FItems.Free;
  FUpItem.Free;
  inherited Destroy;
end;

{ ---------- TSizeThread ---------- }

constructor TSizeThread.Create(APane: TFilePane; AGen: Integer;
  const ADir: String; ANames: TStrings);
begin
  FPane := APane;
  FGen := AGen;
  FDir := ADir;
  FNames := TStringList.Create;
  FNames.Assign(ANames);
  FreeOnTerminate := True;
  inherited Create(False);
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

procedure TSizeThread.Post;
begin
  FPane.ApplyFolderSize(FGen, FCurName, FCurSize);
end;

function TSizeThread.SumTree(const APath: String): int64;
var
  Entries: TDirEntries;
  Err: String;
  I: Integer;
begin
  Result := 0;
  if not ReadDirEntries(APath, Entries, Err) then Exit;
  for I := 0 to High(Entries) do
  begin
    if Terminated then Exit;
    if Entries[I].Failed then Continue;
    if Entries[I].Info.IsDir then
      Inc(Result, SumTree(CombinePath(APath, Entries[I].Name)))
    else
      Inc(Result, Entries[I].Info.Size);
  end;
end;

destructor TSizeThread.Destroy;
begin
  FNames.Free;
  inherited Destroy;
end;

end.
