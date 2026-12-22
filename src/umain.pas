unit uMain;

{ The main window. Everything is created in code and positioned by one
  routine, DoLayout, from two inputs: the client size and the font height.
  No anchors, no alignment chains. }

{$mode objfpc}{$H+}
{$codepage utf8}
// Literals such as ' — ' are UTF-8: without the directive above they were
// re-encoded as Latin-1 when joined to a file name (the title-bar mojibake).
// The joins now pass through UnicodeString; that round trip is lossless.
{$WARN 4104 OFF}{$WARN 4105 OFF}

interface

uses
  Classes, SysUtils, Types, Math, Forms, Controls, Graphics, StdCtrls, ExtCtrls,
  Buttons, Menus, Dialogs, Grids, LCLType, LCLIntf, LCLProc, Clipbrd, LazUTF8, StrUtils,
  uUtils, uPlatform, uSettings, uFileItems, uFilePane, uJobs, uBookmarks, uEmptyDirs,
  uDialogs, uArchive, uProperties, uFontDialog, uDesktopShortcut, uDragOut, uUndo, uBatchRename, uFind, uChecksum,
  uMenuItems, uWait, uScripts, uEditMenuFix, Process, base64;

type
  TPlaceKind = (plHeader, plPlace, plBookmark, plDrive, plVolume);  // plVolume: not mounted

  TPlace = class
  public
    BookmarkIndex: Integer;
    Caption: string;
    Device: string;            // plVolume: the device to mount, e.g. /dev/sdc1
    Kind: TPlaceKind;
    Path: string;
  end;

  TExtractMode = (emHere, emFolder, emOtherPane);

  { Mounts, unmounts or ejects a drive off the main thread: udisks and gio can
    take many seconds (a disk spinning up, a password prompt), and a window
    that stops answering that long gets the desktop's "Force Quit" box. }
  TDriveAction = (daMount, daUnmount, daEject);
  TDriveThread = class(TThread)
  protected
    procedure Execute; override;

  public
    Action: TDriveAction;
    OK: Boolean;
    Output, Note, MountPoint: string;
    Target: string;              // the device to mount, or the folder to unmount
    constructor Create(AAction: TDriveAction; const ATarget: string);
  end;

  { TMainForm }

  TMainForm = class(TForm)
  private
    FActive: Integer;
    FBaseFontPt: Double;
    FBookmarks: TBookmarkList;
    FClipFormat: TClipboardFormat;
    FCtxApps: TStringList;     // desktop files of the Open With submenu
    FCtxBackground: Boolean;
    FCtxMenu, FAppMenu, FSideMenu: TPopupMenu;
    FCtxPane: TFilePane;
    FCtxScripts: TStringList;  // scripts of the Scripts submenu, by Tag
    FCtxTemplates: TStringList;
    FCut: Boolean;
    FDivider: TPanel;
    FDragging: Boolean;
    FDragOutTimer: TTimer;          // hands a drag leaving the window to the desktop
    FDragPaths: TStringList;        // what an in-app drag carries, or nil
    FDriveBusy: Boolean;       // a TDriveThread is running
    FDriveSettle: Integer;     // watch ticks left to recheck lsblk after a change
    FDriveSig: string;         // the drive list last shown, to notice changes
    FDualEffective: Boolean;
    FEm: Integer;
    FJobsList: TListBox;
    FJobsPanel: TPanel;
    FJobTimer, FWatchTimer: TTimer;
    FLastJobCount: Integer;
    FMenuBtn, FBackBtn, FFwdBtn, FUpBtn, FSideBtn, FDualBtn: TSpeedButton;
    FPanes: array[0..1] of TFilePane;
    FPauseBtn, FCancelBtn, FClearBtn: TButton;
    FPlaces: TList;
    FPruning: Boolean;         // an empty-folder search is running
    FScriptRuns: TStringList;  // running scripts: their folder, Objects the TProcess
    FScriptTimer: TTimer;      // polls FScriptRuns, to reload when one ends
    FSelectPattern: string;    // last pattern of Select by pattern
    FShown: Boolean;
    FSidebar: TListBox;
    FSideContentW: Integer;    // pane content width the sidebar decision used
    FSideCursor: Integer;      // sidebar row under the keyboard, or -1
    FSideDragging: Boolean;    // the sidebar's edge is being dragged
    FSideDrop: Integer;             // sidebar row under a drag, or -1
    FSideForced: Boolean;      // shown by request: stays however narrow the window
    FSideIndex: Integer;
    FSideMenuClosed: QWord;    // when it closed (its command runs just after)
    FSideMenuOpen: Boolean;    // the sidebar menu is up: keep the list still
    FSideSplit: TPanel;        // the sidebar's draggable right edge
    FStatusBar: TPanel;
    FStatusHold: QWord;             // until then UpdateStatus keeps a note
    FStatusLabel, FFreeLabel: TLabel;
    FTopBar: TPanel;
    FTrashFull: Boolean;       // the Trash holds something: shown in bold
    FUndo: TUndoStack;
    FUriFormat: TClipboardFormat;
    FVolumeSig: string;        // the unmounted volumes last shown
    procedure ActAbout(Sender: TObject);
    procedure ActAllFolderSizes(Sender: TObject);
    procedure ActBatchRename(Sender: TObject);
    procedure ActBookmark(Sender: TObject);
    procedure ActChecksum(Sender: TObject);
    procedure ActClipCopy(Sender: TObject);
    procedure ActClipCut(Sender: TObject);
    procedure ActCloseTab(Sender: TObject);
    procedure ActCompress7z(Sender: TObject);
    procedure ActCompressDialog(Sender: TObject);
    procedure ActCompressZip(Sender: TObject);
    procedure ActCopyOther(Sender: TObject);
    procedure ActCopyPath(Sender: TObject);
    procedure ActCustom(Sender: TObject);
    procedure ActDelete(Sender: TObject);
    procedure ActDesktopShortcut(Sender: TObject);
    procedure ActDuplicate(Sender: TObject);
    procedure ActEmptyTrash(Sender: TObject);
    procedure ActExtractFolder(Sender: TObject);
    procedure ActExtractHere(Sender: TObject);
    procedure ActExtractOther(Sender: TObject);
    procedure ActFilter(Sender: TObject);
    procedure ActFind(Sender: TObject);
    procedure ActFolderSize(Sender: TObject);
    procedure ActFont(Sender: TObject);
    procedure ActInvertSelection(Sender: TObject);
    function ActivePane: TFilePane;
    procedure ActMakeLink(Sender: TObject);
    procedure ActMoveOther(Sender: TObject);
    procedure ActNewDocument(Sender: TObject);
    procedure ActNewFolder(Sender: TObject);
    procedure ActNewTab(Sender: TObject);
    // actions
    procedure ActOpen(Sender: TObject);
    procedure ActOpenConfig(Sender: TObject);
    procedure ActOpenNewTab(Sender: TObject);
    procedure ActOpenOtherPane(Sender: TObject);
    procedure ActOpenScriptsFolder(Sender: TObject);
    procedure ActOpenWithApp(Sender: TObject);
    procedure ActOpenWithOther(Sender: TObject);
    procedure ActPaste(Sender: TObject);
    procedure ActProperties(Sender: TObject);
    procedure ActQuit(Sender: TObject);
    procedure ActRecent(Sender: TObject);
    procedure ActReloadConfig(Sender: TObject);
    procedure ActRemoveEmpty(Sender: TObject);
    procedure ActRemoveEmptyHere(Sender: TObject);
    procedure ActRename(Sender: TObject);
    procedure ActReopenTab(Sender: TObject);
    procedure ActRestore(Sender: TObject);
    procedure ActSameFolder(Sender: TObject);
    procedure ActScript(Sender: TObject);
    procedure ActSelectPattern(Sender: TObject);
    procedure ActShortcuts(Sender: TObject);
    procedure ActShowCopyLog(Sender: TObject);
    procedure ActSwapPanes(Sender: TObject);
    procedure ActTerminal(Sender: TObject);
    procedure ActTestArchive(Sender: TObject);
    procedure ActToggleLaunch(Sender: TObject);
    procedure ActToggleSidebar(Sender: TObject);
    procedure ActTouch(Sender: TObject);
    procedure ActTrash(Sender: TObject);
    procedure ActUndo(Sender: TObject);
    procedure ActZoomIn(Sender: TObject);
    procedure ActZoomOut(Sender: TObject);
    procedure ActZoomReset(Sender: TObject);
    // menu building
    function AddItem(AParent: TMenuItem; const ACaption: string; AHandler: TNotifyEvent;
      const AShortcut: string = ''; ATag: PtrInt = 0): TMenuItem;
    procedure AddOpenWithMenu(const APath: string);
    function AddScriptDir(AParent: TMenuItem; const ADir: string; ADepth: Integer): Boolean;
    procedure AddScriptsMenu;
    procedure AddSeparator(AParent: TMenuItem);
    procedure AppKeyDownBefore(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure ApplyZoom;
    procedure BackClick(Sender: TObject);
    procedure BuildAppMenu;
    procedure BuildUI;
    procedure CancelClick(Sender: TObject);
    procedure ClearClick(Sender: TObject);
    procedure Compress(const AFormat: string; AAskOptions: Boolean);
    function ConfirmDelete(APaths: TStrings): Boolean;
    procedure CopyOrMoveOther(AMove: Boolean);
    function CustomApplies(AAction: TCustomAction; AItems: TList; ABackground: Boolean): Boolean;
    procedure DividerMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure DividerMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure DividerMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure DoLayout;
    procedure DragOutTimerTick(Sender: TObject);
    // drag and drop
    procedure DropInto(APaths: TStrings; const ADest: string);
    procedure DualClick(Sender: TObject);
    procedure Extract(AMode: TExtractMode);
    procedure FindDelete(APaths: TStrings);
    procedure FindDeleteFinished(AJob: TJob);
    procedure FindShowItem(const APath: string);
    procedure FindTrash(APaths: TStrings);
    procedure FormCloseQueryEvent(Sender: TObject; var CanClose: Boolean);
    procedure FormDropFilesEvent(Sender: TObject; const FileNames: array of string);
    procedure FormKeyDownEvent(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormMouseWheelEvent(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint; var Handled: Boolean);
    // form events
    procedure FormResize(Sender: TObject);
    procedure FormShowEvent(Sender: TObject);
    procedure FwdClick(Sender: TObject);
    function GetClipboardPaths(APaths: TStrings; out ACut: Boolean): Boolean;
    procedure GridDragDrop(Sender, Source: TObject; X, Y: Integer);
    procedure GridDragOver(Sender, Source: TObject; X, Y: Integer; State: TDragState;
      var Accept: Boolean);
    procedure GridEndDrag(Sender, Target: TObject; X, Y: Integer);
    procedure GridStartDrag(Sender: TObject; var DragObject: TDragObject);
    function InTrash(const ADir: string): Boolean;
    function JobConflict(AJob: TJob; const ADest: string; out AApplyToAll: Boolean): TConflictChoice;
    procedure JobFinished(AJob: TJob);
    procedure JobsChanged(Sender: TObject);
    procedure JobsDblClick(Sender: TObject);
    procedure JobsDrawItem(Control: TWinControl; Index: Integer; ARect: TRect; State: TOwnerDrawState);
    procedure JobTimerTick(Sender: TObject);
    procedure LayoutStatus;
    procedure MenuBtnClick(Sender: TObject);
    procedure OfferEmptySourceRemoval(ADirs: TStrings);
    procedure OfferShortcut(Data: PtrInt);
    function OtherPane: TFilePane;
    // pane events
    procedure PaneActivate(Sender: TObject);
    procedure PaneChange(Sender: TObject);
    procedure PaneMenu(APane: TFilePane; const AScreenPt: TPoint; ABackground: Boolean);
    function PaneOfGrid(AGrid: TObject): TFilePane;
    procedure PaneOpen(APane: TFilePane; AItem: TFileItem);
    procedure PaneZoom(APane: TFilePane; ADelta: Integer);
    procedure PauseClick(Sender: TObject);
    function PositionOnScreen(ALeft, ATop: Integer): Boolean;
    procedure PruneEmpty(const ARoots: TStrings; AIncludeRoots: Boolean; const AWhy: string);
    procedure PushUndo(AKind: TUndoKind; const ATitle: string; APairs: TStrings); overload;
    procedure PushUndo(AKind: TUndoKind; const ATitle, A, B: string); overload;
    function QueueCopy(APaths: TStrings; const ADest: string; AMove: Boolean;
      AUndoJob: Boolean = False; AStart: Boolean = True): TCopyJob;
    procedure RebuildPlaces;
    procedure RefreshPanesFor(const ADir: string; AForce: Boolean = False);
    procedure RunCustom(AAction: TCustomAction);
    procedure RunDriveThread(T: TDriveThread; const AMessage: string);
    procedure ScriptTimerTick(Sender: TObject);
    procedure SelectPatternPrompt(ASelect: Boolean);
    procedure SetActivePane(AIndex: Integer);
    procedure SetClipboardPaths(APaths: TStrings; ACut: Boolean);
    procedure SetSideDrop(AIndex: Integer);
    procedure ShowMenuAtCursor;
    procedure ShowNote(const AText: string);
    procedure SidebarDragDrop(Sender, Source: TObject; X, Y: Integer);
    procedure SidebarDragOver(Sender, Source: TObject; X, Y: Integer; State: TDragState;
      var Accept: Boolean);
    procedure SidebarDrawItem(Control: TWinControl; Index: Integer; ARect: TRect; State: TOwnerDrawState);
    procedure SidebarEnterExit(Sender: TObject);
    function SidebarFitWidth: Integer;
    function SidebarKey(var Key: Word; Shift: TShiftState): Boolean;
    procedure SidebarMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure SidebarMouseWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint; var Handled: Boolean);
    procedure SideMenuClose(Sender: TObject);
    procedure SideMount(Sender: TObject);
    procedure SideMoveCursor(AIndex, ADir: Integer);
    procedure SideMoveDown(Sender: TObject);
    procedure SideMoveUp(Sender: TObject);
    procedure SideOpen(Sender: TObject);
    function SidePlaceAt(X, Y: Integer): TPlace;
    procedure SideProperties(Sender: TObject);
    procedure SideRemove(Sender: TObject);
    procedure SideRename(Sender: TObject);
    procedure SideSplitDblClick(Sender: TObject);
    procedure SideSplitMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure SideSplitMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure SideSplitMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure SideUnmount(Sender: TObject);
    function TargetItems: TList;
    // helpers
    function TargetPaths: TStringList;
    procedure TrashList(APaths: TStrings);
    procedure UpClick(Sender: TObject);
    procedure UpdateJobsPanel;
    procedure UpdateStatus;
    procedure UpdateTrashState;
    procedure WatchTimerTick(Sender: TObject);
    procedure ZoomBy(ADelta: Integer);

  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

var
  MainForm: TMainForm;

implementation

{$IFDEF UNIX}
uses
  BaseUnix;
{$ENDIF}

const
  AppTitle = 'myfi';
  AppVersion = '0.12';
  // Set by the build modes in myfi.lpi: -dWPO in the WPO passes, -dDEBUG in
  // Default and Win64 Debug. Release builds show nothing.
  {$IF defined(WPO)}
  BuildTag = ' [WPO Build]';
  {$ELSEIF defined(DEBUG)}
  BuildTag = ' [Debug Build]';
  {$ELSE}
  BuildTag = '';
  {$ENDIF}

function MakeSpeed(AOwner: TWinControl; const ACaption, AHint: string; AClick: TNotifyEvent): TSpeedButton;
begin
  Result := TSpeedButton.Create(AOwner);
  Result.Parent := AOwner;
  Result.Caption := ACaption;
  Result.Hint := AHint;
  Result.ShowHint := True;
  Result.Flat := True;
  Result.OnClick := AClick;
end;

{ ---------- construction ---------- }

constructor TMainForm.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner, 0);
  // Sizes come from font metrics and saved pixel sizes, so LCL's design-time
  // DPI scaling must stay off (it would also grow the window every session).
  Scaled := False;
  Caption := AppTitle;
  KeyPreview := True;
  FPlaces := TList.Create;
  FCtxTemplates := TStringList.Create;
  FCtxApps := TStringList.Create;
  FCtxScripts := TStringList.Create;
  FScriptRuns := TStringList.Create;
  FScriptTimer := TTimer.Create(Self);
  FScriptTimer.Enabled := False;
  FScriptTimer.Interval := 500;
  FScriptTimer.OnTimer := @ScriptTimerTick;
  FUndo := TUndoStack.Create;
  FBookmarks := TBookmarkList.Create;
  FBookmarks.Load;
  FClipFormat := RegisterClipboardFormat('x-special/gnome-copied-files');
  FUriFormat := RegisterClipboardFormat('text/uri-list');
  FBaseFontPt := Screen.SystemFont.Size;
  if FBaseFontPt <= 0 then FBaseFontPt := 11;
  Jobs := TJobQueue.Create;
  Jobs.OnChange := @JobsChanged;
  BuildUI;
  OnResize := @FormResize;
  OnShow := @FormShowEvent;
  OnKeyDown := @FormKeyDownEvent;
  OnCloseQuery := @FormCloseQueryEvent;
  OnMouseWheel := @FormMouseWheelEvent;
  // Before any form or control: Ctrl+; works in every text field, dialogs too.
  Application.AddOnKeyDownBeforeHandler(@AppKeyDownBefore);
  // Cut, Copy, Paste and Delete in a text field's own right-click menu.
  InstallEditMenuFix;
  // Files dropped from other programs (Nautilus, the desktop, a browser).
  AllowDropFiles := True;
  OnDropFiles := @FormDropFilesEvent;
  Width := Settings.WinWidth;
  Height := Settings.WinHeight;
  // The saved position is used only if the window would still be mostly on
  // a screen (a monitor may have gone). Native Wayland toolkits ignore it.
  if Settings.HasWinPos and PositionOnScreen(Settings.WinLeft, Settings.WinTop) then
  begin
    Position := poDesigned;
    Left := Settings.WinLeft;
    Top := Settings.WinTop;
  end
  else
    Position := poDefault;
  if Settings.Maximized then WindowState := wsMaximized;
end;

function TMainForm.PositionOnScreen(ALeft, ATop: Integer): Boolean;
var
  I: Integer;
  R, Overlap: TRect;
begin
  // At least a title bar's worth of the window must land on some monitor.
  R := Rect(ALeft, ATop, ALeft + Settings.WinWidth, ATop + 40);
  for I := 0 to Screen.MonitorCount - 1 do
    if IntersectRect(Overlap, R, Screen.Monitors[I].WorkareaRect) and
      (Overlap.Right - Overlap.Left >= 100) then
      Exit(True);
  Result := False;
end;

procedure TMainForm.ActAbout(Sender: TObject);
begin
  MessageDlg(AppTitle + ' ' + AppVersion + BuildTag + LineEnding + LineEnding +
    'My file manager: dual-pane, Detail view, nothing hidden.' + LineEnding +
    'Settings: ' + Settings.ConfigDir + LineEnding + LineEnding +
    'Copyright (c) 2026 Mark A Paley. MIT License.' + LineEnding +
    'Provided "as is", without warranty of any kind, including' + LineEnding +
    'merchantability or fitness for a particular purpose.',
    mtInformation, [mbOK], 0);
end;

procedure TMainForm.ActAllFolderSizes(Sender: TObject);
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  FCtxPane.SelectAll(False);
  FCtxPane.CalculateFolderSizes(False);
end;

procedure TMainForm.ActBookmark(Sender: TObject);
var
  P: string;
  Item: TFileItem;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  Item := FCtxPane.CursorItem;
  // Tag 1: always the folder being shown, whatever is selected.
  if not FCtxBackground and (Item <> nil) and Item.IsDir and (Sender <> nil) and
    not ((Sender is TMenuItem) and (TMenuItem(Sender).Tag = 1)) then
    P := FCtxPane.PathOf(Item)
  else
    P := FCtxPane.Dir;
  FBookmarks.Load;          // pick up changes made in Nautilus meanwhile
  if FBookmarks.IndexOfPath(P) >= 0 then
  begin
    FStatusLabel.Caption := 'Already bookmarked: ' + P;
    Exit;
  end;
  FBookmarks.AddPath(P);
  try
    FBookmarks.Save;
  except
    on E: Exception do
      MessageDlg('Could not save bookmarks: ' + E.Message, mtError, [mbOK], 0);
  end;
  RebuildPlaces;
  FStatusLabel.Caption := 'Bookmarked: ' + P;
end;

procedure TMainForm.ActClipCopy(Sender: TObject);
var
  Paths: TStringList;
begin
  Paths := TargetPaths;
  try
    if Paths.Count > 0 then SetClipboardPaths(Paths, False);
  finally
    Paths.Free;
  end;
end;

procedure TMainForm.ActClipCut(Sender: TObject);
var
  Paths: TStringList;
begin
  Paths := TargetPaths;
  try
    if Paths.Count > 0 then SetClipboardPaths(Paths, True);
  finally
    Paths.Free;
  end;
end;

procedure TMainForm.ActCloseTab(Sender: TObject);
begin
  ActivePane.CloseTab;
end;

procedure TMainForm.ActCompress7z(Sender: TObject);
begin
  Compress('7z', False);
end;

procedure TMainForm.ActCompressDialog(Sender: TObject);
begin
  Compress('zip', True);
end;

procedure TMainForm.ActCompressZip(Sender: TObject);
begin
  Compress('zip', False);
end;

procedure TMainForm.ActCopyOther(Sender: TObject);
begin
  CopyOrMoveOther(False);
end;

{ Tag of the menu item: 0 full path (ExpandFileName), 1 containing folder
  (ExtractFilePath), 2 relative to the other pane's folder (ExtractRelativePath),
  3 the name alone. }
procedure TMainForm.ActCopyPath(Sender: TObject);
var
  Paths, Lines: TStringList;
  Mode, I: Integer;
  S, Base: string;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  Mode := 0;
  if Sender is TMenuItem then Mode := TMenuItem(Sender).Tag;
  if FCtxBackground then
  begin
    Clipboard.AsText := FCtxPane.Dir;
    Exit;
  end;
  Paths := TargetPaths;
  Lines := TStringList.Create;
  try
    Base := IncludeTrailingPathDelimiter(OtherPane.Dir);
    for I := 0 to Paths.Count - 1 do
    begin
      case Mode of
        1: S := ExtractFilePath(ExpandFileName(Paths[I]));
        2: S := ExtractRelativePath(Base, ExpandFileName(Paths[I]));
        3: S := ExtractFileName(ExcludeTrailingPathDelimiter(Paths[I]));
      else
        S := ExpandFileName(Paths[I]);
      end;
      // Every selected item shares one folder: list it once.
      if (Mode <> 1) or (Lines.IndexOf(S) < 0) then
        Lines.Add(S);
    end;
    Lines.LineBreak := #10;
    Clipboard.AsText := TrimRight(Lines.Text);
  finally
    Lines.Free;
    Paths.Free;
  end;
end;

procedure TMainForm.ActCustom(Sender: TObject);
begin
  RunCustom(TCustomAction(Settings.Actions[TMenuItem(Sender).Tag]));
end;

procedure TMainForm.ActDelete(Sender: TObject);
var
  Paths: TStringList;
  J: TDeleteJob;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  Paths := TargetPaths;
  try
    if Paths.Count = 0 then Exit;
    if not ConfirmDelete(Paths) then Exit;
    J := TDeleteJob.Create;
    J.Paths.Assign(Paths);
    J.Title := Format('Delete %d item(s)', [Paths.Count]);
    J.DevKey := StatDev(FCtxPane.Dir);
    J.ResultDir := FCtxPane.Dir;
    J.OnFinished := @JobFinished;
    Jobs.Add(J);
  finally
    Paths.Free;
  end;
end;

procedure TMainForm.ActExtractFolder(Sender: TObject);
begin
  Extract(emFolder);
end;

procedure TMainForm.ActExtractHere(Sender: TObject);
begin
  Extract(emHere);
end;

procedure TMainForm.ActExtractOther(Sender: TObject);
begin
  Extract(emOtherPane);
end;

procedure TMainForm.ActDesktopShortcut(Sender: TObject);
var
  Report: string;
begin
  if HaveShortcut and (MessageDlg('Desktop shortcut',
    'myfi already has a desktop shortcut.  Make it again?' + LineEnding + LineEnding +
    ShortcutDescription, mtConfirmation, [mbYes, mbCancel], 0) <> mrYes) then
    Exit;
  if MakeShortcut(Report) then
    MessageDlg('Desktop shortcut', 'The shortcut has been made.' + LineEnding + LineEnding +
      Report, mtInformation, [mbOK], 0)
  else
    MessageDlg('Desktop shortcut', Report, mtError, [mbOK], 0);
end;

procedure TMainForm.ActFont(Sender: TObject);
var
  FontName: string;
  FontSize: Integer;
begin
  FontName := Settings.FontName;
  FontSize := Settings.FontSize;
  if not AskFont(FontName, FontSize, Round(FBaseFontPt)) then
    Exit;
  Settings.FontName := FontName;
  Settings.FontSize := FontSize;
  ApplyZoom;
  Invalidate;
end;

procedure TMainForm.ActFolderSize(Sender: TObject);
begin
  FCtxPane.CalculateFolderSizes(False);
end;

{ ---------- panes ---------- }

function TMainForm.ActivePane: TFilePane;
begin
  Result := FPanes[FActive];
end;

procedure TMainForm.ActMoveOther(Sender: TObject);
begin
  CopyOrMoveOther(True);
end;

procedure TMainForm.ActNewDocument(Sender: TObject);
var
  Idx: Integer;
  Src, Dst: string;
  InS, OutS: TFileStream;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  Idx := TMenuItem(Sender).Tag;
  try
    if Idx < 0 then
    begin
      Dst := UniqueName(FCtxPane.Dir, 'New document.txt');
      TFileStream.Create(Dst, fmCreate).Free;
    end
    else
    begin
      Src := FCtxTemplates[Idx];
      Dst := UniqueName(FCtxPane.Dir, ExtractFileName(Src));
      InS := TFileStream.Create(Src, fmOpenRead or fmShareDenyNone);
      try
        OutS := TFileStream.Create(Dst, fmCreate);
        try
          OutS.CopyFrom(InS, 0);
        finally
          OutS.Free;
        end;
      finally
        InS.Free;
      end;
    end;
  except
    on E: Exception do
    begin
      MessageDlg('Could not create the document: ' + E.Message, mtError, [mbOK], 0);
      Exit;
    end;
  end;
  PushUndo(ukCreate, 'New document "' + ExtractFileName(Dst) + '"', Dst, '');
  FCtxPane.Reload;
  FCtxPane.SelectName(ExtractFileName(Dst));
  ActRename(nil);
end;

procedure TMainForm.ActNewFolder(Sender: TObject);
var
  FolderName: string;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  FolderName := 'New folder';
  if not TextDialog('New folder', 'Folder name:', FolderName) then Exit;
  FolderName := Trim(FolderName);
  if FolderName = '' then Exit;
  if not IsNameValid(FolderName) then
  begin
    MessageDlg('A name cannot contain ' + BadNameText + '.', mtError, [mbOK], 0);
    Exit;
  end;
  if not MakeDir(CombinePath(FCtxPane.Dir, FolderName), &777) then
    MessageDlg('Could not create the folder: ' + LastErrorText, mtError, [mbOK], 0)
  else
  begin
    PushUndo(ukCreate, 'New folder "' + FolderName + '"', CombinePath(FCtxPane.Dir, FolderName), '');
    FCtxPane.Reload;
    FCtxPane.SelectName(FolderName);
  end;
end;

procedure TMainForm.ActNewTab(Sender: TObject);
begin
  ActivePane.NewTab;
end;

{ ---------- actions ---------- }

procedure TMainForm.ActOpen(Sender: TObject);
begin
  if FCtxPane.CursorItem <> nil then PaneOpen(FCtxPane, FCtxPane.CursorItem);
end;

procedure TMainForm.ActOpenConfig(Sender: TObject);
begin
  ActivePane.Navigate(Settings.ConfigDir);
end;

procedure TMainForm.ActOpenNewTab(Sender: TObject);
begin
  FCtxPane.NewTab;
end;

{ Ctrl+Shift+T: the active pane's most recently closed tab. }
procedure TMainForm.ActReopenTab(Sender: TObject);
begin
  if not ActivePane.ReopenTab then
    FStatusLabel.Caption := 'No closed tab to reopen.';
  ActivePane.FocusGrid;
end;

{ Ctrl+Shift+U: the other pane shows this pane's folder, on the same item. }
procedure TMainForm.ActSameFolder(Sender: TObject);
var
  Item: TFileItem;
  CurName: string;
begin
  Item := ActivePane.CursorItem;
  if Item <> nil then CurName := Item.Name else CurName := '';
  OtherPane.Navigate(ActivePane.Dir, True, CurName);
  if not Settings.DualPane then DualClick(nil);
  ActivePane.FocusGrid;
end;

{ Ctrl+U: the two panes trade folders (each keeps its own tabs). }
procedure TMainForm.ActSwapPanes(Sender: TObject);
var
  D0, D1, N0, N1: string;
begin
  D0 := FPanes[0].Dir;
  D1 := FPanes[1].Dir;
  N0 := '';
  N1 := '';
  if FPanes[0].CursorItem <> nil then N0 := FPanes[0].CursorItem.Name;
  if FPanes[1].CursorItem <> nil then N1 := FPanes[1].CursorItem.Name;
  FPanes[0].Navigate(D1, True, N1);
  FPanes[1].Navigate(D0, True, N0);
  ActivePane.FocusGrid;
end;

procedure TMainForm.ActOpenOtherPane(Sender: TObject);
var
  Item: TFileItem;
begin
  Item := FCtxPane.CursorItem;
  if (Item = nil) or not Item.IsDir then Exit;
  FPanes[1 - FCtxPane.Index].Navigate(FCtxPane.PathOf(Item));
  if not Settings.DualPane then DualClick(nil);
end;

procedure TMainForm.ActPaste(Sender: TObject);
var
  Paths: TStringList;
  Cut: Boolean;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  Paths := TStringList.Create;
  try
    if not GetClipboardPaths(Paths, Cut) then Exit;
    QueueCopy(Paths, FCtxPane.Dir, Cut);
    if Cut then Clipboard.Clear;
  finally
    Paths.Free;
  end;
end;

procedure TMainForm.ActProperties(Sender: TObject);
var
  P: string;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  if FCtxBackground or (FCtxPane.CursorItem = nil) then
    P := FCtxPane.Dir
  else
    P := FCtxPane.PathOf(FCtxPane.CursorItem);
  ShowProperties(P);
  FCtxPane.CheckForChanges;
end;

procedure TMainForm.ActToggleLaunch(Sender: TObject);
{$IFDEF UNIX}
var
  P: string;
begin
  if (FCtxPane = nil) or (FCtxPane.CursorItem = nil) then Exit;
  P := FCtxPane.PathOf(FCtxPane.CursorItem);
  if not SetLaunchAllowed(P, not LaunchAllowed(P)) then
    MessageDlg('Could not change permissions: ' + LastErrorText, mtError, [mbOK], 0);
  FCtxPane.Reload;
end;
{$ELSE}
begin
end;
{$ENDIF}

{ The Open With submenu: the file's applications, default first, then a way
  to the Properties tab where the default is set. }
procedure TMainForm.AddOpenWithMenu(const APath: string);
{$IFDEF UNIX}
var
  Sub: TMenuItem;
  Ids, Names: TStringList;
  Mime, Def: string;
  I: Integer;
begin
  Sub := AddItem(FCtxMenu.Items, 'Open With', nil);
  Ids := TStringList.Create;
  Names := TStringList.Create;
  try
    ListOpenWithApps(APath, Mime, Def, Ids, FCtxApps, Names);
    for I := 0 to Names.Count - 1 do
      if Ids[I] = Def then
        AddItem(Sub, Names[I] + '  (default)', @ActOpenWithApp, '', I)
      else
        AddItem(Sub, Names[I], @ActOpenWithApp, '', I);
  finally
    Ids.Free;
    Names.Free;
  end;
  if FCtxApps.Count > 0 then AddSeparator(Sub);
  AddItem(Sub, 'Other application / set default…', @ActOpenWithOther);
end;
{$ELSE}
begin
end;
{$ENDIF}

procedure TMainForm.ActOpenWithApp(Sender: TObject);
{$IFDEF UNIX}
var
  I: Integer;
begin
  I := TMenuItem(Sender).Tag;
  if (FCtxPane = nil) or (FCtxPane.CursorItem = nil) or (I < 0) or (I >= FCtxApps.Count) then Exit;
  OpenWithApp(FCtxApps[I], FCtxPane.PathOf(FCtxPane.CursorItem));
end;
{$ELSE}
begin
end;
{$ENDIF}

procedure TMainForm.ActOpenWithOther(Sender: TObject);
begin
  if (FCtxPane = nil) or (FCtxPane.CursorItem = nil) then Exit;
  ShowProperties(FCtxPane.PathOf(FCtxPane.CursorItem), 'Open With');
  FCtxPane.CheckForChanges;
end;

{ "name (restored).ext", then "name (restored 2).ext" …: a free name beside
  APath for an item whose original place is taken again. }
function RestoredName(const APath: string; AIsDir: Boolean): string;
var
  Dir, Base, Ext, Tag: string;
  K: Integer;
begin
  Dir := ExtractFileDir(APath);
  Base := ExtractFileName(APath);
  Ext := '';
  if not AIsDir then
  begin
    Ext := ExtractFileExt(Base);
    Base := Copy(Base, 1, Length(Base) - Length(Ext));
  end;
  K := 1;
  repeat
    if K = 1 then Tag := ' (restored)' else Tag := Format(' (restored %d)', [K]);
    Result := CombinePath(Dir, Base + Tag + Ext);
    Inc(K);
  until not PathExistsL(Result);
end;

{ Puts the selected Trash items back where they were deleted from, making
  the folder again if it is gone. A rename, so nothing is copied. }
procedure TMainForm.ActRestore(Sender: TObject);
var
  Items: TList;
  It: TFileItem;
  Src, Dst, LastDst: string;
  Errs: TStringList;
  I, Done: Integer;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  if not FCtxPane.InTrash then Exit;
  Items := FCtxPane.SelectedItems;
  Errs := TStringList.Create;
  Done := 0;
  LastDst := '';
  try
    for I := 0 to Items.Count - 1 do
    begin
      It := TFileItem(Items[I]);
      Src := FCtxPane.PathOf(It);
      Dst := It.TrashOrigin;
      if Dst = '' then
      begin
        Errs.Add(It.Name + ': its original location is not recorded.');
        Continue;
      end;
      if PathExistsL(Dst) then
        case MessageDlg(Format('Something named "%s" is already back in %s.' + LineEnding +
            LineEnding + 'Restore this one beside it as "%s"?',
            [ExtractFileName(Dst), ExtractFileDir(Dst),
             ExtractFileName(RestoredName(Dst, It.IsDir))]),
            mtConfirmation, [mbYes, mbNo, mbCancel], 0) of
          mrYes: Dst := RestoredName(Dst, It.IsDir);
          mrNo: Continue;
        else
          Break;
        end;
      if not ForceDirectories(ExtractFileDir(Dst)) then
      begin
        Errs.Add(It.Name + ': cannot recreate ' + ExtractFileDir(Dst) + ' (' + LastErrorText + ')');
        Continue;
      end;
      if RenameEntry(Src, Dst) then
      begin
        ForgetTrashed(Src);
        Inc(Done);
        LastDst := Dst;
        RefreshPanesFor(ExtractFileDir(Dst));
      end
      else
        Errs.Add(It.Name + ': ' + LastErrorText +
          ' (if it belongs on another drive, use Move to other pane)');
    end;
  finally
    Items.Free;
  end;
  FCtxPane.ReloadWait;
  if Done = 1 then
    FStatusLabel.Caption := 'Restored to ' + LastDst
  else if Done > 1 then
    FStatusLabel.Caption := Format('Restored %d items to their original folders.', [Done]);
  if Errs.Count > 0 then
    MessageDlg('Some items were not restored:' + LineEnding + LineEnding + Errs.Text,
      mtWarning, [mbOK], 0);
  Errs.Free;
  UpdateTrashState;
end;

function IsTrashPlace(P: TPlace): Boolean;
begin
  {$IFDEF WINDOWS}
  Result := (P.Kind = plPlace) and (P.Path = RecycleBinPlace);
  {$ELSE}
  Result := (P.Kind = plPlace) and (P.Path <> '') and (P.Path = TrashFilesFolder);
  {$ENDIF}
end;

{ The folder a sidebar entry's Properties shows, or '' when it has none:
  not a heading, a drive that is not mounted, an unmounted network bookmark,
  or the Trash (its files folder would only confuse). }
function SidePropertiesPath(P: TPlace): string;
begin
  Result := '';
  if (P = nil) or not (P.Kind in [plPlace, plBookmark, plDrive]) then Exit;
  if (P.Path = '') or IsTrashPlace(P) or not DirectoryExists(P.Path) then Exit;
  Result := P.Path;
end;

{ Whether the home Trash holds anything; the sidebar shows Trash in bold
  when it does. A peek at the first entry, so it is cheap to do often. }
procedure TMainForm.UpdateTrashState;
var
  SR: TSearchRec;
  Full: Boolean;
  D: string;
begin
  Full := False;
  {$IFDEF WINDOWS}
  Full := RecycleBinHasItems;
  {$ENDIF}
  D := TrashFilesFolder;
  if (D <> '') and (FindFirst(CombinePath(D, '*'), faAnyFile, SR) = 0) then
  try
    repeat
      if (SR.Name <> '.') and (SR.Name <> '..') then
      begin
        Full := True;
        Break;
      end;
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
  if Full <> FTrashFull then
  begin
    FTrashFull := Full;
    FSidebar.Invalidate;
  end;
end;

procedure TMainForm.ActEmptyTrash(Sender: TObject);
var
  Output: string;
  OK: Boolean;
begin
  {$IFDEF WINDOWS}
  if MessageDlg('Permanently delete everything in the Recycle Bin, on every drive?' +
    LineEnding + 'This cannot be undone.', mtWarning, [mbYes, mbNo], 0) <> mrYes then Exit;
  BeginWait;
  try
    OK := EmptyRecycleBin(Output);
  finally
    EndWait;
  end;
  if not OK then
    MessageDlg('Could not empty the Recycle Bin:' + LineEnding + Output, mtError, [mbOK], 0)
  else
    FStatusLabel.Caption := 'The Recycle Bin is empty.';
  UpdateTrashState;
  Exit;
  {$ENDIF}
  if MessageDlg('Permanently delete everything in the Trash, on every drive?' +
    LineEnding + 'This cannot be undone.', mtWarning, [mbYes, mbNo], 0) <> mrYes then Exit;
  BeginWait;
  try
    OK := RunCapture('gio', ['trash', '--empty'], Output) = 0;
  finally
    EndWait;
  end;
  if not OK then
    MessageDlg('Could not empty the Trash:' + LineEnding + Trim(Output), mtError, [mbOK], 0)
  else
    FStatusLabel.Caption := 'The Trash is empty.';
  RefreshPanesFor('');
  if FCtxPane <> nil then FCtxPane.Reload;
  UpdateTrashState;
end;

{ Records an undo step from MakePair pairs (see TUndoStep). }
procedure TMainForm.PushUndo(AKind: TUndoKind; const ATitle: string; APairs: TStrings);
var
  S: TUndoStep;
begin
  S := TUndoStep.Create(AKind, ATitle);
  S.Pairs.Assign(APairs);
  FUndo.Push(S);
end;

procedure TMainForm.PushUndo(AKind: TUndoKind; const ATitle, A, B: string);
var
  S: TUndoStep;
begin
  S := TUndoStep.Create(AKind, ATitle);
  S.Pairs.Add(MakePair(A, B));
  FUndo.Push(S);
end;

{ "name (copy).ext", then "name (copy 2).ext" …: a free name in ADir. }
function CopyName(const ADir, AName: string; AIsDir: Boolean): string;
var
  Base, Ext, Tag: string;
  K: Integer;
begin
  if AIsDir then
  begin
    Base := AName;
    Ext := '';
  end
  else
    SplitExt(AName, Base, Ext);
  if Ext <> '' then Ext := '.' + Ext;
  K := 1;
  repeat
    if K = 1 then Tag := ' (copy)' else Tag := Format(' (copy %d)', [K]);
    Result := Base + Tag + Ext;
    Inc(K);
  until not PathExistsL(CombinePath(ADir, Result));
end;

{ Copies the selected items beside themselves, as "name (copy)", with the
  usual verified copy (so Ctrl+Z sends the copies to the Trash). }
procedure TMainForm.ActDuplicate(Sender: TObject);
var
  Items: TList;
  J: TCopyJob;
  It: TFileItem;
  I: Integer;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  if FCtxPane.InTrash then Exit;
  Items := FCtxPane.SelectedItems;
  try
    if Items.Count = 0 then Exit;
    J := TCopyJob.Create;
    for I := 0 to Items.Count - 1 do
    begin
      It := TFileItem(Items[I]);
      J.Sources.Add(FCtxPane.PathOf(It));
      J.TargetNames.Add(CopyName(FCtxPane.Dir, It.Name, It.IsDir));
    end;
    J.DestDir := NormalizeDir(FCtxPane.Dir);
    J.Verify := Settings.VerifyCopies;
    if Items.Count = 1 then
      J.Title := 'Duplicate ' + TFileItem(Items[0]).Name
    else
      J.Title := Format('Duplicate %d items', [Items.Count]);
    J.DevKey := StatDev(J.DestDir);
    J.ResultDir := J.DestDir;
    J.ResultName := J.TargetNames[0];
    J.OnFinished := @JobFinished;
    J.OnConflict := @JobConflict;
    Jobs.Add(J);
  finally
    Items.Free;
  end;
end;

{ Sets the modified time of the selected items to now, so a date sort puts
  them first; the cursor and selection follow them. Undoable. }
procedure TMainForm.ActTouch(Sender: TObject);
var
  Items: TList;
  It: TFileItem;
  Done: TStringList;
  P, Errs: string;
  Info: TFileInfo;
  NowRaw, OldA, OldM: Int64;
  I: Integer;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  if FCtxPane.InTrash then Exit;
  Items := TargetItems;
  Done := TStringList.Create;
  Errs := '';
  try
    if Items.Count = 0 then Exit;
    NowRaw := RawTimeNow;
    for I := 0 to Items.Count - 1 do
    begin
      It := TFileItem(Items[I]);
      P := FCtxPane.PathOf(It);
      if not FileInfo(P, Info) then
        Errs := Errs + It.Name + ': cannot read it' + LineEnding
      else if not SetRawTimes(P, Info.RawATime, NowRaw) then
        Errs := Errs + It.Name + ': ' + LastErrorText + LineEnding
      else
      begin
        OldA := Info.RawATime;
        OldM := Info.RawMTime;
        // The time it now has, read back: undo checks it is still that.
        if not FileInfo(P, Info) then Info.RawMTime := NowRaw;
        Done.Add(MakePair(P, Format('%d,%d,%d', [OldA, OldM, Info.RawMTime])));
      end;
    end;
    if Done.Count = 1 then
      PushUndo(ukTouch, 'Touch "' + ExtractFileName(PairFirst(Done[0])) + '"', Done)
    else if Done.Count > 1 then
      PushUndo(ukTouch, Format('Touch %d items', [Done.Count]), Done);
    RefreshPanesFor(FCtxPane.Dir, True);
    if Done.Count = 1 then
      FStatusLabel.Caption := 'Touched ' + ExtractFileName(PairFirst(Done[0]))
    else if Done.Count > 1 then
      FStatusLabel.Caption := Format('Touched %d items.', [Done.Count]);
    if Errs <> '' then
      MessageDlg('Could not touch:' + LineEnding + LineEnding + Errs, mtWarning, [mbOK], 0);
  finally
    Done.Free;
    Items.Free;
  end;
end;

procedure TMainForm.ActScript(Sender: TObject);
var
  Paths: TStringList;
  Script, Err: string;
  Proc: TProcess;
  I: Integer;
begin
  I := TMenuItem(Sender).Tag;
  if (I < 0) or (I >= FCtxScripts.Count) then Exit;
  if FCtxPane = nil then FCtxPane := ActivePane;
  Script := FCtxScripts[I];
  Paths := TargetPaths;
  try
    Proc := RunScript(Script, FCtxPane.Dir, Paths,
      Format('%dx%d+%d+%d', [Width, Height, Left, Top]), Err);
    if Proc <> nil then
    begin
      FStatusLabel.Caption := 'Started ' + ExtractFileName(Script);
      FScriptRuns.AddObject(FCtxPane.Dir, Proc);
      FScriptTimer.Enabled := True;
    end
    else
      MessageDlg('Could not start ' + ExtractFileName(Script) + ':' + LineEnding +
        LineEnding + Err, mtWarning, [mbOK], 0);
  finally
    Paths.Free;
  end;
end;

{ A script that ended may have changed files in ways the folder's stamp
  does not show (a time, say): its folder is read again. }
procedure TMainForm.ScriptTimerTick(Sender: TObject);
var
  I: Integer;
begin
  for I := FScriptRuns.Count - 1 downto 0 do
    if not TProcess(FScriptRuns.Objects[I]).Running then
    begin
      RefreshPanesFor(FScriptRuns[I], True);
      FScriptRuns.Objects[I].Free;
      FScriptRuns.Delete(I);
    end;
  FScriptTimer.Enabled := FScriptRuns.Count > 0;
end;

{ Shows myfi's scripts folder in the pane, made first if need be. }
procedure TMainForm.ActOpenScriptsFolder(Sender: TObject);
var
  D: string;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  D := MyfiScriptsDir(Settings.ConfigDir);
  if not ForceDirectories(D) then
  begin
    MessageDlg('Cannot make ' + D + ': ' + LastErrorText, mtWarning, [mbOK], 0);
    Exit;
  end;
  WriteScriptsReadme(D);
  FCtxPane.Navigate(D);
  FCtxPane.FocusGrid;
end;

{ Symbolic links to the selected items: Tag 0 here, as "Link to name";
  Tag 1 in the other pane, under the item's own name. }
procedure TMainForm.ActMakeLink(Sender: TObject);
var
  Items: TList;
  It: TFileItem;
  Dir, Link, Target, Errs: string;
  Made: TStringList;
  I: Integer;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  if (Sender <> nil) and (TMenuItem(Sender).Tag = 1) then
    Dir := OtherPane.Dir
  else
    Dir := FCtxPane.Dir;
  Items := FCtxPane.SelectedItems;
  Made := TStringList.Create;
  Errs := '';
  try
    for I := 0 to Items.Count - 1 do
    begin
      It := TFileItem(Items[I]);
      Target := FCtxPane.PathOf(It);
      if SamePath(Dir, FCtxPane.Dir) then
        Link := UniqueName(Dir, 'Link to ' + It.Name)
      else
        Link := UniqueName(Dir, It.Name);
      if MakeLink(Target, Link, It.IsDir) then
        Made.Add(MakePair(Link, ''))
      else
        Errs := Errs + It.Name + ': ' + LastErrorText + LineEnding;
    end;
    if Made.Count = 1 then
      PushUndo(ukCreate, 'Make link "' + ExtractFileName(PairFirst(Made[0])) + '"', Made)
    else if Made.Count > 1 then
      PushUndo(ukCreate, Format('Make %d links', [Made.Count]), Made);
    RefreshPanesFor(Dir);
    if Made.Count > 0 then
    begin
      if SamePath(ActivePane.Dir, Dir) then
        ActivePane.SelectName(ExtractFileName(PairFirst(Made[Made.Count - 1])));
      FStatusLabel.Caption := Format('Made %d link(s) in %s', [Made.Count, Dir]);
    end;
    if Errs <> '' then
      MessageDlg('Some links could not be made:' + LineEnding + LineEnding + Errs,
        mtWarning, [mbOK], 0);
  finally
    Made.Free;
    Items.Free;
  end;
end;

{ Tag 0: copy the SHA-256; 1: save a checksum file; 2: verify one. }
procedure TMainForm.ActChecksum(Sender: TObject);
var
  J: TChecksumJob;
  Items: TList;
  I: Integer;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  Items := FCtxPane.SelectedItems;
  J := TChecksumJob.Create;
  try
    for I := 0 to Items.Count - 1 do
      if not TFileItem(Items[I]).IsDir then
        J.Paths.Add(FCtxPane.PathOf(TFileItem(Items[I])));
  finally
    Items.Free;
  end;
  if J.Paths.Count = 0 then
  begin
    J.Free;
    Exit;
  end;
  J.Mode := TChecksumMode(TMenuItem(Sender).Tag);
  case J.Mode of
    cmCopy:
      J.Title := 'SHA-256 of ' + IfThen(J.Paths.Count = 1, ExtractFileName(J.Paths[0]),
        IntToStr(J.Paths.Count) + ' files');
    cmSave:
      begin
        J.SumFile := ChecksumFileFor(J.Paths);
        J.Title := 'Save ' + ExtractFileName(J.SumFile);
        J.ResultName := ExtractFileName(J.SumFile);
      end;
    cmVerify:
      begin
        J.SumFile := J.Paths[0];
        J.Title := 'Verify ' + ExtractFileName(J.SumFile);
      end;
  end;
  J.ResultDir := FCtxPane.Dir;
  J.DevKey := StatDev(FCtxPane.Dir);
  J.OnFinished := @JobFinished;
  Jobs.Add(J);
end;

procedure TMainForm.ActFind(Sender: TObject);
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  FindWindow.OnShowItem := @FindShowItem;
  FindWindow.OnTrash := @FindTrash;
  FindWindow.OnDelete := @FindDelete;
  FindWindow.ShowFor(FCtxPane.Dir);
end;

{ A Find result: open its folder in the active pane, cursor on it. }
procedure TMainForm.FindShowItem(const APath: string);
begin
  if not PathExistsL(APath) then
  begin
    FStatusLabel.Caption := 'No longer there: ' + APath;
    Exit;
  end;
  ActivePane.ClearFilter;
  ActivePane.Navigate(ExtractFileDir(APath), True, ExtractFileName(APath));
  ActivePane.SelectName(ExtractFileName(APath));
  BringToFront;
  ActivePane.FocusGrid;
end;

procedure TMainForm.ActBatchRename(Sender: TObject);
var
  Items: TList;
  Pairs, Done, Errs: TStringList;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  if FCtxPane.InTrash then Exit;
  Items := FCtxPane.SelectedItems;
  Pairs := TStringList.Create;
  Done := TStringList.Create;
  Errs := TStringList.Create;
  try
    if Items.Count = 0 then Exit;
    if not BatchRenameDialog(FCtxPane.Dir, Items, Pairs) then Exit;
    if RenameSet(Pairs, Done, Errs) then
    begin
      PushUndo(ukRename, Format('Rename %d items', [Done.Count]), Done);
      FStatusLabel.Caption := Format('Renamed %d item(s).', [Done.Count]);
    end
    else
      MessageDlg('Nothing was renamed:' + LineEnding + LineEnding + Errs.Text,
        mtError, [mbOK], 0);
    FCtxPane.Reload;
    if Done.Count > 0 then
      FCtxPane.SelectName(ExtractFileName(PairSecond(Done[0])));
  finally
    Errs.Free;
    Done.Free;
    Pairs.Free;
    Items.Free;
  end;
end;

procedure TMainForm.ActUndo(Sender: TObject);
var
  Step: TUndoStep;
  Dirs, Errs, Back, One: TStringList;
  I: Integer;
begin
  Step := FUndo.Pop;
  if Step = nil then
  begin
    FStatusLabel.Caption := 'Nothing to undo.';
    Exit;
  end;
  Dirs := TStringList.Create;
  Errs := TStringList.Create;
  Back := TStringList.Create;
  One := TStringList.Create;
  try
    BeginWait;
    try
      UndoStep(Step, Dirs, Errs, Back);
      for I := 0 to Dirs.Count - 1 do
        RefreshPanesFor(Dirs[I], Step.Kind = ukTouch);
    finally
      EndWait;
    end;
    // Items going back to another drive: verified moves, one per item.
    for I := 0 to Back.Count - 1 do
    begin
      One.Clear;
      One.Add(PairFirst(Back[I]));
      QueueCopy(One, PairSecond(Back[I]), True, True);
    end;
    if Errs.Count = 0 then
      FStatusLabel.Caption := 'Undone: ' + Step.Title
    else
    begin
      FStatusLabel.Caption := 'Partly undone: ' + Step.Title;
      MessageDlg('Undo: ' + Step.Title + LineEnding + LineEnding +
        'Some of it could not be undone:' + LineEnding + Errs.Text, mtWarning, [mbOK], 0);
    end;
  finally
    One.Free;
    Back.Free;
    Errs.Free;
    Dirs.Free;
    Step.Free;
  end;
  UpdateTrashState;
end;

procedure TMainForm.ActFilter(Sender: TObject);
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  FCtxPane.ShowFilter;
end;

procedure TMainForm.SelectPatternPrompt(ASelect: Boolean);
var
  S, Verb: string;
  N: Integer;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  if FSelectPattern = '' then FSelectPattern := '*.*';
  S := FSelectPattern;
  if ASelect then Verb := 'Select' else Verb := 'Deselect';
  if not TextDialog(Verb + ' by pattern',
    Verb + ' the names matching (wildcards * and ?, several separated by ;):', S) then Exit;
  S := Trim(S);
  if S = '' then Exit;
  FSelectPattern := S;
  N := FCtxPane.SelectByPattern(S, ASelect);
  if ASelect then
    FStatusLabel.Caption := Format('%d matched %s and were selected.', [N, S])
  else
    FStatusLabel.Caption := Format('%d matched %s and were deselected.', [N, S]);
end;

procedure TMainForm.ActSelectPattern(Sender: TObject);
begin
  SelectPatternPrompt((Sender = nil) or (TMenuItem(Sender).Tag = 1));
end;

procedure TMainForm.ActInvertSelection(Sender: TObject);
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  FCtxPane.InvertSelection;
end;

{ Unmount (Tag 0) or eject (Tag 1) the drive under the sidebar cursor. On
  Linux with gio, as Nautilus does: no root needed for removable and network
  drives. On Windows only Eject is offered, as Explorer does. }
procedure TMainForm.SideUnmount(Sender: TObject);
var
  P: TPlace;
  Path, Output, Fallback, DriveName: string;
  Eject, OK: Boolean;
  I: Integer;
  T: TDriveThread;
begin
  if (FSideIndex < 0) or (FSideIndex >= FSidebar.Items.Count) then Exit;
  P := TPlace(FSidebar.Items.Objects[FSideIndex]);
  if P.Kind <> plDrive then Exit;
  Path := ExcludeTrailingPathDelimiter(P.Path);
  DriveName := P.Caption;    // P is freed when the sidebar is rebuilt
  P := nil;
  Eject := TMenuItem(Sender).Tag = 1;
  if (Jobs.ActiveCount > 0) and (MessageDlg('Copies or moves are still running. ' +
    'If one uses this drive, ' + IfThen(Eject, 'ejecting', 'unmounting') +
    ' will fail or cut it short.' + LineEnding + LineEnding +
    IfThen(Eject, 'Eject', 'Unmount') + ' anyway?', mtWarning, [mbYes, mbNo], 0) <> mrYes) then Exit;
  // A pane showing the drive would keep it busy: send it home first.
  for I := 0 to 1 do
    if SamePath(FPanes[I].Dir, Path) or PathIsUnder(FPanes[I].Dir, NormalizeDir(Path)) then
      FPanes[I].Navigate(HomeDir);
  if FDriveBusy then Exit;
  if Eject then
    T := TDriveThread.Create(daEject, Path)
  else
    T := TDriveThread.Create(daUnmount, Path);
  try
    RunDriveThread(T, IfThen(Eject, 'Ejecting ', 'Unmounting ') + DriveName + '…');
    OK := T.OK;
    Output := T.Output;
    Fallback := T.Note;
  finally
    T.Free;
  end;
  RebuildPlaces;
  if not OK then
    MessageDlg('Could not ' + IfThen(Eject, 'eject ', 'unmount ') + DriveName + ':' +
      LineEnding + Trim(Output), mtError, [mbOK], 0)
  else if Eject and (Fallback = '') then
    ShowNote('OK to remove ' + DriveName + ': it was ejected.')
  else
    ShowNote(DriveName + ' was unmounted' + Fallback + '.');
end;

procedure TMainForm.ActQuit(Sender: TObject);
begin
  Close;
end;

procedure TMainForm.ActRecent(Sender: TObject);
var
  I: Integer;
begin
  I := TMenuItem(Sender).Tag;
  if (I >= 0) and (I < Settings.Recent.Count) then
    ActivePane.Navigate(Settings.Recent[I]);
end;

procedure TMainForm.ActReloadConfig(Sender: TObject);
begin
  Settings.LoadKindsAndActions;
  FPanes[0].Reload;
  FPanes[1].Reload;
  FStatusLabel.Caption := 'Reloaded kinds.ini and actions.ini.';
end;

procedure TMainForm.ActRemoveEmpty(Sender: TObject);
var
  Items: TList;
  Roots: TStringList;
  I: Integer;
begin
  Items := TargetItems;
  Roots := TStringList.Create;
  try
    for I := 0 to Items.Count - 1 do
      if TFileItem(Items[I]).IsDir and not TFileItem(Items[I]).IsLink then
        Roots.Add(FCtxPane.PathOf(TFileItem(Items[I])));
    if Roots.Count > 0 then
      PruneEmpty(Roots, True, 'Inside the selected folder(s),');
  finally
    Roots.Free;
    Items.Free;
  end;
end;

procedure TMainForm.ActRemoveEmptyHere(Sender: TObject);
var
  Roots: TStringList;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  Roots := TStringList.Create;
  try
    Roots.Add(FCtxPane.Dir);
    PruneEmpty(Roots, False, 'In ' + ExtractFileName(FCtxPane.Dir) + ',');
  finally
    Roots.Free;
  end;
end;

procedure TMainForm.ActRename(Sender: TObject);
var
  Item: TFileItem;
  NewName, OldPath, NewPath: string;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  if FCtxPane.SelectionCount > 1 then
  begin
    ActBatchRename(Sender);
    Exit;
  end;
  Item := FCtxPane.CursorItem;
  if Item = nil then Exit;
  if not RenameDialog(Item.Name, NewName) then Exit;
  if not IsNameValid(NewName) then
  begin
    MessageDlg('A name cannot contain ' + BadNameText + '.', mtError, [mbOK], 0);
    Exit;
  end;
  if Settings.ConfirmExtChange and not Item.IsDir and (ExtOf(NewName) <> Item.Ext) then
    if MessageDlg(Format('Change the extension from "%s" to "%s"?',
         [IfThen(Item.Ext = '', '(none)', '.' + Item.Ext),
          IfThen(ExtOf(NewName) = '', '(none)', '.' + ExtOf(NewName))]),
         mtConfirmation, [mbYes, mbNo], 0) <> mrYes then Exit;
  OldPath := FCtxPane.PathOf(Item);
  NewPath := CombinePath(FCtxPane.Dir, NewName);
  if (FileExists(NewPath) or DirectoryExists(NewPath)) and
     (UTF8LowerCase(NewName) <> UTF8LowerCase(Item.Name)) then
  begin
    MessageDlg('"' + NewName + '" already exists here.', mtError, [mbOK], 0);
    Exit;
  end;
  if not RenameEntry(OldPath, NewPath) then
    MessageDlg('Rename failed: ' + LastErrorText, mtError, [mbOK], 0)
  else
  begin
    PushUndo(ukRename, Format('Rename "%s" to "%s"', [Item.Name, NewName]), OldPath, NewPath);
    FCtxPane.Reload;
    FCtxPane.SelectName(NewName);
  end;
end;

procedure TMainForm.ActShortcuts(Sender: TObject);
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SL.Add('Tab'#9'switch pane');
    SL.Add('Enter'#9'open');
    SL.Add('Backspace'#9'parent folder');
    SL.Add('Alt+Left / Alt+Right'#9'back / forward');
    SL.Add('Alt+Up'#9'parent folder');
    SL.Add('Ctrl+L'#9'edit path');
    SL.Add('Insert'#9'select and move down');
    SL.Add('Ctrl+click'#9'toggle selection');
    SL.Add('Shift+click'#9'select a range');
    SL.Add('Ctrl+A / Esc'#9'select all / none');
    SL.Add('Shift+End / Shift+Home'#9'select to the bottom / top (Ctrl too)');
    SL.Add('Num + / Num -'#9'select / deselect by pattern (*.jpg;*.png)');
    SL.Add('Num *'#9'invert selection');
    SL.Add('Ctrl+F'#9'filter this folder (Esc clears it)');
    SL.Add('Shift+Ctrl+F, Alt+F7'#9'find files here and below');
    SL.Add('Ctrl+Z'#9'undo the last rename, move, copy, trash or new item');
    SL.Add('Shift+Ctrl+D'#9'duplicate (name (copy).ext beside it)');
    SL.Add('Space'#9'folder size');
    SL.Add('Ctrl+1 / 2 / 3 / 4'#9'sort by Name / Type / Size / Modified (again: reverse)');
    SL.Add('type letters'#9'jump to matching name');
    SL.Add('F2'#9'rename (again: whole name); several selected: batch rename');
    SL.Add('Shift+F2'#9'batch rename (counter, find/replace, case)');
    SL.Add('F3'#9'single / dual pane');
    SL.Add('F4'#9'open in Terminal');
    SL.Add('F5, Ctrl+R'#9'refresh');
    SL.Add('Shift+F5 / F6'#9'copy / move to other pane (verified)');
    SL.Add('drag and drop'#9'move (same drive) or copy; Ctrl copies, Shift moves');
    SL.Add('F7, Shift+Ctrl+N'#9'new folder');
    SL.Add('F9'#9'show / hide sidebar');
    SL.Add('Ctrl+B'#9'go to the sidebar (arrows, Enter; Tab or Esc back)');
    SL.Add('Del / Shift+Del'#9'move to the ' + TrashName + ' / delete permanently');
    SL.Add('Alt+Enter'#9'properties');
    SL.Add('F10'#9'menu');
    SL.Add('F1'#9'keyboard shortcuts');
    SL.Add('Shift+Ctrl+P'#9'pause / resume the selected job, else all');
    SL.Add('Shift+Ctrl+X'#9'cancel the selected job, else all');
    SL.Add('Shift+Ctrl+L'#9'clear finished jobs');
    SL.Add('Ctrl+C / X / V'#9'copy / cut / paste (works with ' + {$IFDEF WINDOWS}'Explorer'{$ELSE}'Nautilus'{$ENDIF} + ')');
    SL.Add('Shift+Ctrl+C'#9'copy path');
    SL.Add('Ctrl+;'#9'type date and time (in a text field)');
    SL.Add('Ctrl+D'#9'bookmark folder');
    SL.Add('Ctrl+T / Ctrl+W'#9'new tab / close tab');
    SL.Add('Ctrl+Tab'#9'next tab');
    SL.Add('Shift+Ctrl+T'#9'reopen closed tab');
    SL.Add('Ctrl+U'#9'swap the panes'' folders');
    SL.Add('Shift+Ctrl+U'#9'same folder in other pane');
    SL.Add('Ctrl+wheel, Ctrl+Num+/-, Ctrl+0'#9'zoom');
    PairsDialog('Keyboard shortcuts', SL, 'Keys', 'Does', True);
  finally
    SL.Free;
  end;
end;

procedure TMainForm.ActShowCopyLog(Sender: TObject);
var
  L: string;
begin
  L := Settings.ConfigFile('copy.log');
  if FileExists(L) then
    OpenWithDefault(L, '')
  else
    MessageDlg('No copies have been logged yet.', mtInformation, [mbOK], 0);
end;

{ The interpreter for a script file of another language, by its extension
  (lower case), or '' when it has none or the interpreter is not installed:
  a command that cannot run is not worth typing. }
function ScriptRunner(const AExt: string): string;
begin
  case AExt of
    '.pl': Result := 'perl';
    '.rb': Result := 'ruby';
    '.js', '.mjs': Result := 'node';
    '.php': Result := 'php';
    '.java': Result := 'java';   // Java 11+ runs a single source file
    '.ps1': Result := 'pwsh';
    '.lua': Result := 'lua';
    '.r': Result := 'Rscript';
  else
    Result := '';
  end;
  if (Result <> '') and (FindExe(Result) = '') then Result := '';
end;

{$IFNDEF WINDOWS}
{ The line to leave typed at the prompt for a file opened in a terminal,
  or '' for a file with nothing to run. Programs and scripts are told by
  their first bytes (an ELF header or a "#!" line), not the executable bit:
  on NTFS and FAT mounts every file has that.

  A .py file always gets python (or python3) in front of it; Perl, Ruby,
  Node, PHP, Java, PowerShell, Lua and R files get theirs when it is
  installed (ScriptRunner). Installers (.deb, .snap, .flatpak, .flatpakref,
  .msi), a Makefile and a CMakeLists.txt get the command that installs or
  builds them; .md and .html files open in their default program. Any other
  script (.sh, or any file starting "#!") runs as ./name when it can be
  run as it is. When it cannot (no execute permission, or a noexec mount),
  the program its #! line names is typed in front of it: "bash name.sh",
  "perl name.pl"; with no #! line, bash. }
function TerminalTypeAhead(const APath: string): string;
var
  Name, Ext, Head, Laz, Base, Runner: string;
  FS: TFileStream;
  I, N: Integer;
  Safe: Boolean;

  { The command that runs the script without its execute bit: from the #!
    line (env's program, not env itself), its arguments kept. }
  function Interpreter: string;
  var
    Line, Prog: string;
    Parts: TStringArray;
    K: Integer;
  begin
    Result := 'bash';
    if Copy(Head, 1, 2) <> '#!' then Exit;
    Line := Copy(Head, 3, MaxInt);
    K := Pos(#10, Line);
    if K > 0 then SetLength(Line, K - 1);
    Line := Trim(StringReplace(Line, #9, ' ', [rfReplaceAll]));
    Parts := Line.Split([' '], TStringSplitOptions.ExcludeEmpty);
    if Length(Parts) = 0 then Exit;
    K := 0;
    if ExtractFileName(Parts[0]) = 'env' then
    begin
      // #!/usr/bin/env [-S] python3 -u: the program is the first non-option.
      K := 1;
      while (K <= High(Parts)) and (Copy(Parts[K], 1, 1) = '-') do Inc(K);
      if K > High(Parts) then Exit;
    end;
    // By its bare name when PATH finds it (/bin/bash: bash), else in full.
    Prog := ExtractFileName(Parts[K]);
    if FindExe(Prog) = '' then Prog := ShellQuote(Parts[K]);
    Result := Prog;
    for K := K + 1 to High(Parts) do
      Result := Result + ' ' + Parts[K];
  end;

begin
  Result := '';
  Name := ExtractFileName(APath);
  Base := Name;
  Ext := LowerCase(ExtractFileExt(Name));
  Safe := True;
  for I := 1 to Length(Name) do
    if not (Name[I] in ['A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-', '+', ',', '@', '%', '=', ':']) then
      Safe := False;
  if not Safe then Name := ShellQuote(Name);
  if Ext = '.exe' then Exit('q4wine ./' + Name);
  if Ext = '.deb' then Exit('sudo apt install ./' + Name);
  if Ext = '.jar' then Exit('java -jar ' + Name);
  if (Ext = '.md') or (Ext = '.html') or (Ext = '.htm') then Exit('xdg-open ' + Name);
  if (Ext = '.snap') and (FindExe('snap') <> '') then
    Exit('sudo snap install --dangerous ./' + Name);   // a local snap is unsigned
  if (Ext = '.flatpak') and (FindExe('flatpak') <> '') then
    Exit('flatpak install --bundle ' + Name);
  if (Ext = '.flatpakref') and (FindExe('flatpak') <> '') then
    Exit('flatpak install ' + Name);
  if (Ext = '.msi') and (FindExe('wine') <> '') then
    Exit('wine msiexec /i ' + Name);
  if ((Base = 'Makefile') or (Base = 'makefile') or (Base = 'GNUmakefile')) and
     (FindExe('make') <> '') then
    Exit('make');
  if (Base = 'CMakeLists.txt') and (FindExe('cmake') <> '') then
    Exit('cmake -B build');
  Runner := ScriptRunner(Ext);
  if Runner <> '' then Exit(Runner + ' ' + Name);
  // A Python file through Python, executable or not: python where it is
  // installed (python-is-python3), else python3, as plain Ubuntu has.
  if Ext = '.py' then
    if FindExe('python') <> '' then Exit('python ' + Name)
    else Exit('python3 ' + Name);
  if Ext = '.lpi' then
  begin
    // lazbuild from PATH, else an fpcupdeluxe install, which needs its
    // Lazarus folder named.
    if FindExe('lazbuild') <> '' then Exit('lazbuild ' + Name);
    Laz := IncludeTrailingPathDelimiter(HomeDir) + 'fpcupdeluxe/fpcupdeluxe/lazarus';
    if FileExists(Laz + '/lazbuild') then
      Exit(ShellQuote(Laz + '/lazbuild') + ' --lazarusdir=' + ShellQuote(Laz) + ' ' + Name);
    Exit('lazbuild ' + Name);
  end;
  if (Ext = '.appimage') or (Ext = '.run') then
    Exit('./' + Name);
  Head := '';
  try
    FS := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
    try
      SetLength(Head, 256);   // room for the #! line
      N := FS.Read(Head[1], 256);
      SetLength(Head, N);
    finally
      FS.Free;
    end;
  except
    Head := '';
  end;
  if (Ext = '.sh') or (Copy(Head, 1, 2) = '#!') then
  begin
    // access() also says no on a noexec mount, where ./ would fail too.
    if FpAccess(APath, X_OK) = 0 then
      Result := './' + Name
    else
      Result := Interpreter + ' ' + Name;
  end
  else if Copy(Head, 1, 4) = #127'ELF' then
    Result := './' + Name;
end;

{ The terminal command with ACmd run in it: the flag that hands a terminal a
  command differs from one terminal to the next. }
function TerminalWithCommand(const ATerm, ACmd: string): string;
var
  Exe: string;
  P: Integer;
begin
  P := Pos(' ', ATerm);
  if P > 0 then Exe := Copy(ATerm, 1, P - 1) else Exe := ATerm;
  Exe := ExtractFileName(Exe);
  if (Exe = 'gnome-terminal') or (Exe = 'ptyxis') or (Exe = 'kgx') or
     (Exe = 'wezterm') then
    Result := ATerm + ' -- ' + ACmd
  else if (Exe = 'xfce4-terminal') or (Exe = 'terminator') or
     (Exe = 'mate-terminal') then
    Result := ATerm + ' -x ' + ACmd
  else if (Exe = 'kitty') or (Exe = 'foot') then
    Result := ATerm + ' ' + ACmd
  else
    Result := ATerm + ' -e ' + ACmd;
end;

{ A one-shot bash startup file: reads ~/.bashrc, deletes itself, then leaves
  AText typed at the first prompt (not run). Readline gets the text from a
  key binding fired by the terminal's own answer to a status query (ESC[5n
  is answered with ESC[0n), which every terminal gives. }
function WriteTypeAheadRc(const AText: string): string;
var
  B: string;
  SL: TStringList;
begin
  Result := GetTempFileName(GetTempDir(False), 'myfi-rc');
  B := StringReplace(AText, '\', '\\', [rfReplaceAll]);
  B := StringReplace(B, '"', '\"', [rfReplaceAll]);
  SL := TStringList.Create;
  try
    SL.Add('[ -f ~/.bashrc ] && . ~/.bashrc');
    SL.Add('rm -f ' + ShellQuote(Result));
    SL.Add('bind ' + ShellQuote('"\e[0n": "' + B + '"'));
    SL.Add('printf ''\033[5n''');
    SL.SaveToFile(Result);
  finally
    SL.Free;
  end;
end;
{$ENDIF}

{$IFDEF WINDOWS}
{ The line to leave typed at the prompt for a file opened in a terminal, or
  '' for a file with nothing to run. APowerShell: for PowerShell, which
  runs a program in the current folder only as .\foo and quotes with '';
  else for cmd, which quotes with "". }
function TerminalTypeAhead(const APath: string; APowerShell: Boolean): string;
var
  Name, Ext, Q, Run, Runner: string;
  I: Integer;
  Safe: Boolean;
begin
  Result := '';
  Name := ExtractFileName(APath);
  Ext := LowerCase(ExtractFileExt(Name));
  Safe := True;
  for I := 1 to Length(Name) do
    if not (Name[I] in ['A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-', '+']) then
      Safe := False;
  if Safe then
  begin
    Q := Name;
    Run := '.\' + Name;
  end
  else if APowerShell then
  begin
    Q := '''' + StringReplace(Name, '''', '''''', [rfReplaceAll]) + '''';
    Run := '& ''.\' + StringReplace(Name, '''', '''''', [rfReplaceAll]) + '''';
  end
  else
  begin
    Q := '"' + Name + '"';
    Run := '".\' + Name + '"';
  end;
  if (Ext = '.exe') or (Ext = '.bat') or (Ext = '.cmd') or (Ext = '.com') then
    Exit(Run);
  if Ext = '.ps1' then
    if APowerShell then Exit(Run)
    else Exit('powershell -ExecutionPolicy Bypass -File ' + Q);
  if Ext = '.msi' then Exit('msiexec /i ' + Q);
  if Ext = '.jar' then Exit('java -jar ' + Q);
  if Ext = '.py' then Exit('python ' + Q);
  // Perl, Ruby, Node, PHP, Java, Lua and R files, when installed.
  // (.ps1 is handled above, by PowerShell itself.)
  Runner := ScriptRunner(Ext);
  if Runner <> '' then Exit(Runner + ' ' + Q);
  if Ext = '.lpi' then Exit('lazbuild ' + Q);
  if (Ext = '.sh') and (FindExe('bash') <> '') then Exit('bash ' + Q);
  if Ext = '.md' then
    if APowerShell then Exit('Invoke-Item ' + Q)
    else Exit('start "" ' + Q);
end;

{ A PowerShell command line that leaves AText typed at its first prompt (not
  run): PSReadLine raises OnIdle while it waits for a key, and the handler
  puts the text in its buffer, once. Sent encoded, so no quote or ";" in
  it reaches cmd or Windows Terminal, which splits its own command line at ";". }
function PowerShellTypeAhead(const AText: string): string;
var
  Script: UnicodeString;
  Raw: RawByteString;
  Exe: string;
begin
  Script := UnicodeString(
    '$null = Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -Action { ' +
    'Unregister-Event -SourceIdentifier PowerShell.OnIdle; ' +
    '[Microsoft.PowerShell.PSConsoleReadLine]::Insert(''' +
    StringReplace(AText, '''', '''''', [rfReplaceAll]) + ''') }');
  SetLength(Raw, Length(Script) * 2);
  if Length(Script) > 0 then
    Move(Script[1], Raw[1], Length(Raw));
  if FindExe('pwsh') <> '' then Exe := 'pwsh' else Exe := 'powershell';
  Result := Exe + ' -NoExit -EncodedCommand ' + EncodeStringBase64(Raw);
end;
{$ENDIF}

procedure TMainForm.ActTerminal(Sender: TObject);
var
  D, Cmd: string;
  Item: TFileItem;
  TypeAhead, Exe: string;
  P: Integer;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  D := FCtxPane.Dir;
  Item := FCtxPane.CursorItem;
  // On a folder: that folder. On a file: its folder. On background: here.
  if not FCtxBackground and (Item <> nil) and Item.IsDir then
    D := FCtxPane.PathOf(Item);
  Cmd := Settings.TerminalCommand;
  if Pos('%d', Cmd) > 0 then
    Cmd := StringReplace(Cmd, '%d', ShellQuote(D), [rfReplaceAll]);
  // On a program, script or the like: its command is left typed, not run.
  if not FCtxBackground and (Item <> nil) and not Item.IsDir then
  begin
    P := Pos(' ', Settings.TerminalCommand);
    if P > 0 then Exe := Copy(Settings.TerminalCommand, 1, P - 1)
    else Exe := Settings.TerminalCommand;
    Exe := LowerCase(ChangeFileExt(ExtractFileName(Exe), ''));
    {$IFDEF WINDOWS}
    if Exe = 'wt' then
    begin
      // Windows Terminal: a PowerShell tab, whatever its default profile.
      TypeAhead := TerminalTypeAhead(FCtxPane.PathOf(Item), True);
      if TypeAhead <> '' then
        Cmd := Cmd + ' ' + PowerShellTypeAhead(TypeAhead);
    end
    else if Pos('cmd.exe', LowerCase(Settings.TerminalCommand)) > 0 then
    begin
      // A cmd window: myfi starts it, to type into its console.
      TypeAhead := TerminalTypeAhead(FCtxPane.PathOf(Item), False);
      if (TypeAhead <> '') and StartConsoleTyped('cmd.exe', D, TypeAhead) then
        Exit;
    end;
    {$ELSE}
    TypeAhead := TerminalTypeAhead(FCtxPane.PathOf(Item));
    if (TypeAhead <> '') and (FindExe('bash') <> '') then
      Cmd := TerminalWithCommand(Cmd,
        'bash --rcfile ' + ShellQuote(WriteTypeAheadRc(TypeAhead)) + ' -i');
    {$ENDIF}
  end;
  LaunchShell(Cmd, D);
end;

procedure TMainForm.ActTestArchive(Sender: TObject);
var
  Paths: TStringList;
  I: Integer;
  J: TProcessJob;
  Pw: string;
  TopItems: TStringList;
  Enc, NeedPw, Unsafe: Boolean;
  Err: string;
begin
  Paths := TargetPaths;
  TopItems := TStringList.Create;
  try
    for I := 0 to Paths.Count - 1 do
    begin
      Pw := '';
      BeginWait;
      try
        ListArchiveTop(Paths[I], '', TopItems, Enc, NeedPw, Unsafe, Err);
      finally
        EndWait;
      end;
      if NeedPw and not TextDialog(ExtractFileName(Paths[I]),
        'This archive is encrypted. Password:', Pw, True) then Continue;
      J := MakeTestJob(Paths[I], Pw);
      J.OnFinished := @JobFinished;
      Jobs.Add(J);
    end;
  finally
    TopItems.Free;
    Paths.Free;
  end;
end;

{ Hides the sidebar if it is showing, else shows it even when the window is
  too narrow for it to come by itself. }
procedure TMainForm.ActToggleSidebar(Sender: TObject);
begin
  Settings.ShowSidebar := not FSidebar.Visible;
  FSideForced := Settings.ShowSidebar;
  DoLayout;
  if (Sender = FSideBtn) or not FSidebar.Visible then
    ActivePane.FocusGrid;
end;

procedure TMainForm.ActTrash(Sender: TObject);
var
  Paths: TStringList;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  if InTrash(FCtxPane.Dir) then
  begin
    ActDelete(Sender);    // already in Trash: the only way on is out
    Exit;
  end;
  Paths := TargetPaths;
  try
    if Paths.Count = 0 then Exit;
    TrashList(Paths);
    FPanes[0].ReloadWait;   // both, as F5: the other may show the same folder
    FPanes[1].ReloadWait;
  finally
    Paths.Free;
  end;
end;

{ Moves APaths to the Trash, as one step Undo can take back. }
procedure TMainForm.TrashList(APaths: TStrings);
var
  OK: Boolean;
  Err: string;
  Step: TUndoStep;
  I: Integer;
begin
  Step := TUndoStep.Create(ukTrash, '');
  // Trashing from a drive with no Trash of its own copies the files.
  BeginWait;
  try
    OK := TrashPaths(APaths, Err);
  finally
    EndWait;
  end;
  if not OK then
    MessageDlg('Could not move to the ' + TrashName + ': ' + Err + LineEnding +
      'Use Shift+Del to delete permanently.', mtError, [mbOK], 0);
  {$IFDEF UNIX}
  // What did go to the Trash can come back (even if some did not).
  for I := 0 to APaths.Count - 1 do
    if not PathExistsL(APaths[I]) then Step.Pairs.Add(MakePair(APaths[I], ''));
  if Step.Pairs.Count = 1 then
    Step.Title := 'Move "' + ExtractFileName(PairFirst(Step.Pairs[0])) + '" to Trash'
  else
    Step.Title := Format('Move %d items to Trash', [Step.Pairs.Count]);
  FUndo.Push(Step);
  {$ELSE}
  Step.Free;   // the Recycle Bin is not undone here
  {$ENDIF}
end;

function TMainForm.ConfirmDelete(APaths: TStrings): Boolean;
begin
  Result := ConfirmListDialog('Delete permanently',
    Format('Permanently delete %d item(s)? This cannot be undone.', [APaths.Count]),
    APaths, 'Delete');
end;

{ Find results to the Trash; those already in a Trash are deleted instead
  (the only way on is out), after the usual confirmation. }
procedure TMainForm.FindTrash(APaths: TStrings);
var
  ToTrash, ToDelete: TStringList;
  I: Integer;
begin
  ToTrash := TStringList.Create;
  ToDelete := TStringList.Create;
  try
    for I := 0 to APaths.Count - 1 do
      if InTrash(ExtractFileDir(APaths[I])) then ToDelete.Add(APaths[I])
      else ToTrash.Add(APaths[I]);
    if ToTrash.Count > 0 then TrashList(ToTrash);
    if ToDelete.Count > 0 then FindDelete(ToDelete);
    RefreshPanesFor('', True);
  finally
    ToTrash.Free;
    ToDelete.Free;
  end;
end;

procedure TMainForm.FindDelete(APaths: TStrings);
var
  J: TDeleteJob;
begin
  if not ConfirmDelete(APaths) then Exit;
  J := TDeleteJob.Create;
  J.Paths.Assign(APaths);
  J.Title := Format('Delete %d item(s)', [APaths.Count]);
  J.DevKey := StatDev(ExtractFileDir(APaths[0]));
  J.OnFinished := @FindDeleteFinished;
  Jobs.Add(J);
end;

procedure TMainForm.FindDeleteFinished(AJob: TJob);
begin
  JobFinished(AJob);
  RefreshPanesFor('');   // the results may come from any folder
  FindWindow.DropMissing;
end;

procedure TMainForm.ActZoomIn(Sender: TObject);
begin
  ZoomBy(1);
end;

procedure TMainForm.ActZoomOut(Sender: TObject);
begin
  ZoomBy(-1);
end;

procedure TMainForm.ActZoomReset(Sender: TObject);
begin
  ZoomBy(0);
end;

{ ---------- menus ---------- }

function TMainForm.AddItem(AParent: TMenuItem; const ACaption: string; AHandler: TNotifyEvent;
  const AShortcut: string; ATag: PtrInt): TMenuItem;
begin
  Result := NewMenuItem(AParent);
  Result.Caption := ACaption;
  Result.OnClick := AHandler;
  Result.Tag := ATag;
  // Shown for reference only: these popups are never attached to a control,
  // so the keys themselves are handled in FormKeyDownEvent.
  if AShortcut <> '' then
    Result.ShortCut := TextToShortCut(AShortcut);
  AParent.Add(Result);
end;

procedure TMainForm.AddSeparator(AParent: TMenuItem);
begin
  AddItem(AParent, '-', nil);
end;

{ Groups are separated freely and may turn out empty: drops the separators
  at either end of AParent and all but one of any run. }
procedure TidySeparators(AParent: TMenuItem);
var
  I: Integer;
begin
  for I := AParent.Count - 1 downto 0 do
    if AParent.Items[I].IsLine and
       ((I = 0) or (I = AParent.Count - 1) or AParent.Items[I - 1].IsLine) then
      AParent.Items[I].Free;
  if (AParent.Count > 0) and AParent.Items[0].IsLine then
    AParent.Items[0].Free;
end;

{ The Scripts submenu (see uScripts): myfi's scripts, then Nautilus's, then
  a way to the scripts folder, so the menu is there to find even when empty. }
procedure TMainForm.AddScriptsMenu;
var
  Sub: TMenuItem;
  Dirs: TStringList;
  I, Before: Integer;
begin
  FCtxScripts.Clear;
  Sub := AddItem(FCtxMenu.Items, 'Scripts', nil);
  Dirs := ScriptDirs(Settings.ConfigDir);
  try
    for I := 0 to Dirs.Count - 1 do
    begin
      Before := Sub.Count;
      if Before > 0 then AddSeparator(Sub);
      if not AddScriptDir(Sub, Dirs[I], 0) and (Before > 0) then
        Sub.Items[Sub.Count - 1].Free;   // the separator, for nothing
    end;
  finally
    Dirs.Free;
  end;
  if Sub.Count > 0 then AddSeparator(Sub);
  AddItem(Sub, 'Open scripts folder', @ActOpenScriptsFolder);
end;

{ The scripts of ADir into AParent, each subfolder that holds any as a
  submenu; True when anything was added. }
function TMainForm.AddScriptDir(AParent: TMenuItem; const ADir: string; ADepth: Integer): Boolean;
var
  Dirs, Scripts: TStringList;
  Sub: TMenuItem;
  I: Integer;

  function Caption(const APath: string): string;
  begin
    Result := StringReplace(ExtractFileName(APath), '&', '&&', [rfReplaceAll]);
  end;

begin
  Result := False;
  if ADepth > 4 then Exit;
  Dirs := TStringList.Create;
  Scripts := TStringList.Create;
  try
    ListScripts(ADir, Dirs, Scripts);
    for I := 0 to Dirs.Count - 1 do
    begin
      Sub := AddItem(AParent, Caption(Dirs[I]), nil);
      if AddScriptDir(Sub, Dirs[I], ADepth + 1) then
        Result := True
      else
        Sub.Free;
    end;
    for I := 0 to Scripts.Count - 1 do
    begin
      AddItem(AParent, Caption(Scripts[I]), @ActScript, '', FCtxScripts.Count);
      FCtxScripts.Add(Scripts[I]);
      Result := True;
    end;
  finally
    Scripts.Free;
    Dirs.Free;
  end;
end;

{ ---------- layout ---------- }

procedure TMainForm.ApplyZoom;
begin
  if Settings.FontName <> '' then
    Font.Name := Settings.FontName
  else
    Font.Name := 'default';
  if Settings.FontSize > 0 then
    Font.Size := Max(6, Round(Settings.FontSize * Settings.Zoom))
  else
    Font.Size := Max(6, Round(FBaseFontPt * Settings.Zoom));
  Canvas.Font := Font;
  FEm := Max(8, Canvas.TextHeight('Ag'));
  FSidebar.ItemHeight := Round(FEm * 1.6);
  DoLayout;
end;

{ ---------- top bar ---------- }

procedure TMainForm.BackClick(Sender: TObject);
begin
  ActivePane.GoBack;
  ActivePane.FocusGrid;
end;

procedure TMainForm.BuildAppMenu;
var
  Sub: TMenuItem;
  I: Integer;
begin
  FAppMenu.Items.Clear;
  FCtxPane := ActivePane;
  AddItem(FAppMenu.Items, 'Undo last file operation', @ActUndo, 'Ctrl+Z');
  AddItem(FAppMenu.Items, 'Find files…', @ActFind, 'Ctrl+Shift+F');
  AddSeparator(FAppMenu.Items);
  AddItem(FAppMenu.Items, 'New tab', @ActNewTab, 'Ctrl+T');
  AddItem(FAppMenu.Items, 'Close tab', @ActCloseTab, 'Ctrl+W');
  AddItem(FAppMenu.Items, 'Reopen closed tab', @ActReopenTab, 'Ctrl+Shift+T');
  AddItem(FAppMenu.Items, 'Single / dual pane', @DualClick, 'F3');
  AddItem(FAppMenu.Items, 'Swap panes', @ActSwapPanes, 'Ctrl+U');
  AddItem(FAppMenu.Items, 'Same folder in other pane', @ActSameFolder, 'Ctrl+Shift+U');
  AddItem(FAppMenu.Items, 'Show / hide sidebar', @ActToggleSidebar, 'F9');
  AddSeparator(FAppMenu.Items);
  AddItem(FAppMenu.Items, 'Zoom in', @ActZoomIn).ShortCut := Menus.ShortCut(VK_ADD, [ssCtrl]);
  AddItem(FAppMenu.Items, 'Zoom out', @ActZoomOut).ShortCut := Menus.ShortCut(VK_SUBTRACT, [ssCtrl]);
  AddItem(FAppMenu.Items, 'Reset zoom', @ActZoomReset, 'Ctrl+0');
  AddItem(FAppMenu.Items, 'Font…', @ActFont);
  AddSeparator(FAppMenu.Items);
  AddItem(FAppMenu.Items, 'Calculate all folder sizes here', @ActAllFolderSizes);
  AddItem(FAppMenu.Items, 'Remove empty folders here…', @ActRemoveEmptyHere);
  Sub := AddItem(FAppMenu.Items, 'Recent folders', nil);
  for I := 0 to Settings.Recent.Count - 1 do
    AddItem(Sub, Settings.Recent[I], @ActRecent, '', I);
  AddSeparator(FAppMenu.Items);
  AddItem(FAppMenu.Items, 'Open settings folder', @ActOpenConfig);
  AddItem(FAppMenu.Items, 'Reload Kinds and actions', @ActReloadConfig);
  AddItem(FAppMenu.Items, 'Show copy log', @ActShowCopyLog);
  AddItem(FAppMenu.Items, 'Create desktop shortcut…', @ActDesktopShortcut);
  AddSeparator(FAppMenu.Items);
  AddItem(FAppMenu.Items, 'Keyboard shortcuts', @ActShortcuts, 'F1');
  AddItem(FAppMenu.Items, 'About myfi', @ActAbout);
  AddItem(FAppMenu.Items, 'Quit', @ActQuit);
end;

procedure TMainForm.BuildUI;
var
  I: Integer;
begin
  FTopBar := TPanel.Create(Self);
  FTopBar.Parent := Self;
  FTopBar.BevelOuter := bvNone;
  {$IFDEF WINDOWS}
  // Windows UI fonts carry the WGL4 symbols only; GDI does not borrow others.
  FMenuBtn := MakeSpeed(FTopBar, '≡', 'Menu (F10)', @MenuBtnClick);
  FBackBtn := MakeSpeed(FTopBar, '◄', 'Back (Alt+Left)', @BackClick);
  FFwdBtn := MakeSpeed(FTopBar, '►', 'Forward (Alt+Right)', @FwdClick);
  FUpBtn := MakeSpeed(FTopBar, '▲', 'Up (Backspace)', @UpClick);
  FSideBtn := MakeSpeed(FTopBar, '▌', 'Show / hide sidebar (F9)', @ActToggleSidebar);
  FDualBtn := MakeSpeed(FTopBar, '║', 'Single / dual pane (F3)', @DualClick);
  {$ELSE}
  FMenuBtn := MakeSpeed(FTopBar, '☰', 'Menu (F10)', @MenuBtnClick);
  FBackBtn := MakeSpeed(FTopBar, '◀', 'Back (Alt+Left)', @BackClick);
  FFwdBtn := MakeSpeed(FTopBar, '▶', 'Forward (Alt+Right)', @FwdClick);
  FUpBtn := MakeSpeed(FTopBar, '▲', 'Up (Backspace)', @UpClick);
  FSideBtn := MakeSpeed(FTopBar, '◧', 'Show / hide sidebar (F9)', @ActToggleSidebar);
  FDualBtn := MakeSpeed(FTopBar, '◫', 'Single / dual pane (F3)', @DualClick);
  {$ENDIF}

  FSidebar := TListBox.Create(Self);
  FSidebar.Parent := Self;
  FSidebar.Style := lbOwnerDrawFixed;
  // SidebarDrawItem draws the keyboard cursor itself (as the blue row): the
  // dotted focus rectangle is too faint to see.
  FSidebar.Options := FSidebar.Options - [lboDrawFocusRect];
  FSidebar.OnDrawItem := @SidebarDrawItem;
  FSidebar.OnMouseUp := @SidebarMouseUp;
  FSidebar.OnDragOver := @SidebarDragOver;
  FSidebar.OnDragDrop := @SidebarDragDrop;
  FSidebar.OnMouseWheel := @SidebarMouseWheel;
  FSidebar.OnEnter := @SidebarEnterExit;
  FSidebar.OnExit := @SidebarEnterExit;
  FSideDrop := -1;
  FSideCursor := -1;
  FDragOutTimer := TTimer.Create(Self);
  FDragOutTimer.Enabled := False;
  FDragOutTimer.Interval := 40;
  FDragOutTimer.OnTimer := @DragOutTimerTick;
  FSidebar.TabStop := False;
  FSidebar.BorderStyle := bsNone;

  for I := 0 to 1 do
  begin
    FPanes[I] := TFilePane.CreatePane(Self, I);
    FPanes[I].Parent := Self;
    FPanes[I].OnActivate := @PaneActivate;
    FPanes[I].OnChange := @PaneChange;
    FPanes[I].OnOpen := @PaneOpen;
    FPanes[I].OnMenu := @PaneMenu;
    FPanes[I].OnZoom := @PaneZoom;
    FPanes[I].Grid.OnStartDrag := @GridStartDrag;
    FPanes[I].Grid.OnEndDrag := @GridEndDrag;
    FPanes[I].Grid.OnDragOver := @GridDragOver;
    FPanes[I].Grid.OnDragDrop := @GridDragDrop;
  end;

  FDivider := TPanel.Create(Self);
  FDivider.Parent := Self;
  FDivider.BevelOuter := bvNone;
  FDivider.Cursor := crHSplit;
  FDivider.OnMouseDown := @DividerMouseDown;
  FDivider.OnMouseMove := @DividerMouseMove;
  FDivider.OnMouseUp := @DividerMouseUp;

  FSideSplit := TPanel.Create(Self);
  FSideSplit.Parent := Self;
  FSideSplit.BevelOuter := bvNone;
  FSideSplit.Cursor := crHSplit;
  FSideSplit.Hint := 'Drag to resize; double-click to fit';
  FSideSplit.ShowHint := True;
  FSideSplit.OnMouseDown := @SideSplitMouseDown;
  FSideSplit.OnMouseMove := @SideSplitMouseMove;
  FSideSplit.OnMouseUp := @SideSplitMouseUp;
  FSideSplit.OnDblClick := @SideSplitDblClick;

  FJobsPanel := TPanel.Create(Self);
  FJobsPanel.Parent := Self;
  FJobsPanel.BevelOuter := bvNone;
  FJobsPanel.Visible := False;
  FJobsList := TListBox.Create(FJobsPanel);
  FJobsList.Parent := FJobsPanel;
  FJobsList.OnDblClick := @JobsDblClick;
  FJobsList.Style := lbOwnerDrawFixed;
  FJobsList.OnDrawItem := @JobsDrawItem;
  FJobsList.TabStop := False;
  FPauseBtn := TButton.Create(FJobsPanel);
  FPauseBtn.Parent := FJobsPanel;
  FPauseBtn.Caption := 'Pause';
  FPauseBtn.OnClick := @PauseClick;
  FPauseBtn.TabStop := False;
  FPauseBtn.Hint := 'Pause or resume the selected job, else all (Shift+Ctrl+P)';
  FPauseBtn.ShowHint := True;
  FCancelBtn := TButton.Create(FJobsPanel);
  FCancelBtn.Parent := FJobsPanel;
  FCancelBtn.Caption := 'Cancel';
  FCancelBtn.OnClick := @CancelClick;
  FCancelBtn.TabStop := False;
  FCancelBtn.Hint := 'Cancel the selected job, else all (Shift+Ctrl+X)';
  FCancelBtn.ShowHint := True;
  FClearBtn := TButton.Create(FJobsPanel);
  FClearBtn.Parent := FJobsPanel;
  FClearBtn.Caption := 'Clear finished';
  FClearBtn.OnClick := @ClearClick;
  FClearBtn.TabStop := False;
  FClearBtn.Hint := 'Clear finished jobs from the list (Shift+Ctrl+L)';
  FClearBtn.ShowHint := True;

  FStatusBar := TPanel.Create(Self);
  FStatusBar.Parent := Self;
  FStatusBar.BevelOuter := bvNone;
  FStatusLabel := TLabel.Create(FStatusBar);
  FStatusLabel.Parent := FStatusBar;
  FStatusLabel.AutoSize := False;
  FStatusLabel.Layout := tlCenter;
  FFreeLabel := TLabel.Create(FStatusBar);
  FFreeLabel.Parent := FStatusBar;
  FFreeLabel.AutoSize := False;
  FFreeLabel.Layout := tlCenter;
  FFreeLabel.Alignment := taRightJustify;

  FCtxMenu := TPopupMenu.Create(Self);
  FAppMenu := TPopupMenu.Create(Self);
  FSideMenu := TPopupMenu.Create(Self);
  FSideMenu.OnClose := @SideMenuClose;
  AddItem(FSideMenu.Items, 'Open', @SideOpen);
  AddItem(FSideMenu.Items, 'Rename bookmark…', @SideRename);
  AddItem(FSideMenu.Items, 'Remove bookmark', @SideRemove);
  AddSeparator(FSideMenu.Items);
  AddItem(FSideMenu.Items, 'Move up', @SideMoveUp);
  AddItem(FSideMenu.Items, 'Move down', @SideMoveDown);
  AddSeparator(FSideMenu.Items);
  AddItem(FSideMenu.Items, 'Unmount', @SideUnmount, '', 0);
  AddItem(FSideMenu.Items, 'Eject (safe to remove)', @SideUnmount, '', 1);
  AddItem(FSideMenu.Items, {$IFDEF WINDOWS}'Empty Recycle Bin…'{$ELSE}'Empty Trash…'{$ENDIF}, @ActEmptyTrash);
  AddItem(FSideMenu.Items, 'Mount', @SideMount);
  AddSeparator(FSideMenu.Items);
  AddItem(FSideMenu.Items, 'Properties', @SideProperties, 'Alt+Enter');

  FJobTimer := TTimer.Create(Self);
  FJobTimer.Interval := 300;
  FJobTimer.OnTimer := @JobTimerTick;
  FWatchTimer := TTimer.Create(Self);
  FWatchTimer.Interval := 1500;
  FWatchTimer.OnTimer := @WatchTimerTick;
end;

procedure TMainForm.CancelClick(Sender: TObject);
var
  I: Integer;
begin
  if (FJobsList.ItemIndex >= 0) and (FJobsList.ItemIndex < Jobs.Count) then
    Jobs.Job(FJobsList.ItemIndex).CancelRequested := True
  else if MessageDlg('Cancel all jobs?', mtConfirmation, [mbYes, mbNo], 0) = mrYes then
    for I := 0 to Jobs.Count - 1 do
      Jobs.Job(I).CancelRequested := True;
end;

procedure TMainForm.ClearClick(Sender: TObject);
begin
  Jobs.ClearFinished;
  DoLayout;
end;

procedure TMainForm.Compress(const AFormat: string; AAskOptions: Boolean);
var
  Items: TList;
  Names: TStringList;
  Opts: TCompressOptions;
  Base, E: string;
  I: Integer;
  J: TProcessJob;
begin
  if Find7z = '' then
  begin
    MessageDlg('The 7z command was not found. Install it with: sudo apt install 7zip',
      mtError, [mbOK], 0);
    Exit;
  end;
  Items := TargetItems;
  Names := TStringList.Create;
  try
    if Items.Count = 0 then Exit;
    for I := 0 to Items.Count - 1 do
      Names.Add(TFileItem(Items[I]).Name);
    if Items.Count = 1 then
    begin
      if TFileItem(Items[0]).IsDir then Base := TFileItem(Items[0]).Name
      else SplitExt(TFileItem(Items[0]).Name, Base, E);
    end
    else
      Base := ExtractFileName(FCtxPane.Dir);
    if Base = '' then Base := 'archive';
    Opts.Format := AFormat;
    Opts.Level := 5;
    Opts.Password := '';
    Opts.SplitSize := '';
    Opts.ArchiveName := ExtractFileName(UniqueName(FCtxPane.Dir, Base + '.' + AFormat));
    if AAskOptions and not CompressDialog(Opts) then Exit;
    if FileExists(CombinePath(FCtxPane.Dir, Opts.ArchiveName)) then
      Opts.ArchiveName := ExtractFileName(UniqueName(FCtxPane.Dir, Opts.ArchiveName));
    J := MakeCompressJob(FCtxPane.Dir, Names, Opts);
    J.ResultDir := FCtxPane.Dir;
    J.ResultName := Opts.ArchiveName;
    J.OnFinished := @JobFinished;
    Jobs.Add(J);
  finally
    Names.Free;
    Items.Free;
  end;
end;

function TMainForm.CustomApplies(AAction: TCustomAction; AItems: TList; ABackground: Boolean): Boolean;
var
  Item: TFileItem;
  Exts: TStringList;
  I: Integer;
begin
  if ABackground then Exit(atBackground in AAction.Targets);
  if AItems.Count > 1 then
    Result := atMulti in AAction.Targets
  else
  begin
    Item := TFileItem(AItems[0]);
    if Item.IsDir then Result := atFolder in AAction.Targets
    else Result := atFile in AAction.Targets;
  end;
  if Result and (AAction.Extensions <> '') then
  begin
    Exts := TStringList.Create;
    try
      Exts.Delimiter := ',';
      Exts.StrictDelimiter := True;
      Exts.DelimitedText := StringReplace(AAction.Extensions, ' ', '', [rfReplaceAll]);
      for I := 0 to AItems.Count - 1 do
        if TFileItem(AItems[I]).IsDir or (Exts.IndexOf(TFileItem(AItems[I]).Ext) < 0) then
          Exit(False);
    finally
      Exts.Free;
    end;
  end;
end;

procedure TMainForm.DividerMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then FDragging := True;
end;

procedure TMainForm.DividerMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  P: TPoint;
  X0, Avail: Integer;
begin
  if not FDragging then Exit;
  P := ScreenToClient(Mouse.CursorPos);
  X0 := FPanes[0].Left;
  Avail := FPanes[1].Left + FPanes[1].Width - X0 - FDivider.Width;
  if Avail <= 0 then Exit;
  Settings.SplitRatio := EnsureRange((P.X - X0) / Avail, 0.15, 0.85);
  DoLayout;
end;

procedure TMainForm.DividerMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  FDragging := False;
end;

procedure TMainForm.DoLayout;
var
  W, H, Y, TopH, StatusH, JobsH, SideW, PaneX, PaneW, PaneH, DivW, LeftW, BtnW, BtnH, I, Pad: Integer;
begin
  if FEm <= 0 then Exit;
  W := ClientWidth;
  H := ClientHeight;
  Pad := Max(2, FEm div 4);
  TopH := Round(FEm * 2.0);
  StatusH := Round(FEm * 1.7);
  if Jobs.Count > 0 then
    // Room for the list, and never less than the buttons need.
    JobsH := Max(Round(FEm * 1.6) * Min(Jobs.Count, 4) + Pad * 2 + 4,
      ButtonHeight([FPauseBtn, FCancelBtn, FClearBtn], FEm) + Pad * 2)
  else
    JobsH := 0;

  // Top bar: buttons are squares measured from the font.
  FTopBar.SetBounds(0, 0, W, TopH);
  BtnW := TopH;
  FMenuBtn.SetBounds(Pad, 0, BtnW, TopH);
  FBackBtn.SetBounds(Pad + BtnW + Pad * 2, 0, BtnW, TopH);
  FFwdBtn.SetBounds(Pad + 2 * BtnW + Pad * 2, 0, BtnW, TopH);
  FUpBtn.SetBounds(Pad + 3 * BtnW + Pad * 2, 0, BtnW, TopH);
  FSideBtn.SetBounds(Pad + 4 * BtnW + Pad * 4, 0, BtnW, TopH);
  FDualBtn.SetBounds(W - Pad - BtnW, 0, BtnW, TopH);

  // Sidebar width is the user's, else that of its widest item. It collapses
  // only when the pane would no longer fit its Name and Type columns (and
  // never below 26 em), and never when shown by request (F9 or its button).
  DivW := Max(4, FEm div 3);
  if Settings.ShowSidebar then
  begin
    if Settings.SidebarWidth > 0 then
      SideW := Round(Settings.SidebarWidth * FEm)
    else
      SideW := SidebarFitWidth;
    SideW := Max(6 * FEm, Min(SideW, W - DivW - 26 * FEm));
    if Assigned(FPanes[FActive]) then
      FSideContentW := FPanes[FActive].ContentWidth;
    if not FSideForced and (W - SideW - DivW < Max(26 * FEm, FSideContentW)) then
      SideW := 0;
  end
  else
    SideW := 0;
  Y := TopH;
  PaneH := H - TopH - StatusH - JobsH;
  FSidebar.Visible := SideW > 0;
  FSideSplit.Visible := SideW > 0;
  if SideW > 0 then
  begin
    FSidebar.SetBounds(0, Y, SideW, PaneH);
    FSideSplit.SetBounds(SideW, Y, DivW, PaneH);
    PaneX := SideW + DivW;
  end
  else
    PaneX := 0;
  PaneW := W - PaneX;

  // Dual pane only when both halves get a usable width.
  FDualEffective := Settings.DualPane and (PaneW >= 2 * 26 * FEm);
  if FDualEffective then
  begin
    LeftW := Round((PaneW - DivW) * Settings.SplitRatio);
    FPanes[0].Visible := True;
    FPanes[1].Visible := True;
    FDivider.Visible := True;
    FPanes[0].SetBounds(PaneX, Y, LeftW, PaneH);
    FDivider.SetBounds(PaneX + LeftW, Y, DivW, PaneH);
    FPanes[1].SetBounds(PaneX + LeftW + DivW, Y, PaneW - LeftW - DivW, PaneH);
  end
  else
  begin
    FDivider.Visible := False;
    for I := 0 to 1 do
    begin
      FPanes[I].Visible := I = FActive;
      if I = FActive then
        FPanes[I].SetBounds(PaneX, Y, PaneW, PaneH);
    end;
  end;
  for I := 0 to 1 do
    FPanes[I].LayoutPane(FEm);

  // Jobs panel
  FJobsPanel.Visible := JobsH > 0;
  if JobsH > 0 then
  begin
    FJobsPanel.SetBounds(0, TopH + PaneH, W, JobsH);
    // Three equal buttons, measured: as wide as the widest caption needs.
    BtnW := Max(9 * FEm, Max(ButtonWidth(FPauseBtn, 0),
      Max(ButtonWidth(FCancelBtn, 0), ButtonWidth(FClearBtn, 0))));
    BtnH := Min(JobsH - 2 * Pad, ButtonHeight([FPauseBtn, FCancelBtn, FClearBtn], FEm));
    FJobsList.SetBounds(Pad, Pad, W - 3 * BtnW - 5 * Pad, JobsH - 2 * Pad);
    FJobsList.ItemHeight := Round(FEm * 1.5);
    FPauseBtn.SetBounds(W - 3 * BtnW - 3 * Pad, Pad, BtnW, BtnH);
    FCancelBtn.SetBounds(W - 2 * BtnW - 2 * Pad, Pad, BtnW, BtnH);
    FClearBtn.SetBounds(W - BtnW - Pad, Pad, BtnW, BtnH);
  end;

  // Status bar (its three parts are sized from their text in UpdateStatus)
  FStatusBar.SetBounds(0, H - StatusH, W, StatusH);
  if Assigned(FPanes[0]) then UpdateStatus;
end;

{ The sidebar's edge: a drag sets the width (kept in em, so it follows the
  zoom); a double-click goes back to fitting the widest item. }
procedure TMainForm.SideSplitDblClick(Sender: TObject);
begin
  FSideDragging := False;
  Settings.SidebarWidth := 0;
  DoLayout;
end;

procedure TMainForm.SideSplitMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and not (ssDouble in Shift) then FSideDragging := True;
end;

procedure TMainForm.SideSplitMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  P: TPoint;
begin
  if not FSideDragging or (FEm <= 0) then Exit;
  P := ScreenToClient(Mouse.CursorPos);
  Settings.SidebarWidth := Max(6 * FEm, P.X) / FEm;
  DoLayout;
end;

procedure TMainForm.SideSplitMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  FSideDragging := False;
end;

{ The width that shows every sidebar row whole: the text as SidebarDrawItem
  places it, plus a margin on the right. }
function TMainForm.SidebarFitWidth: Integer;
var
  I, TW: Integer;
  P: TPlace;
begin
  Result := 8 * FEm;
  Canvas.Font := Font;
  for I := 0 to FPlaces.Count - 1 do
  begin
    P := TPlace(FPlaces[I]);
    if P.Kind = plHeader then
    begin
      Canvas.Font.Style := [fsBold];
      TW := FEm div 2 + Canvas.TextWidth(UTF8UpperCase(P.Caption));
    end
    else
    begin
      if IsTrashPlace(P) then Canvas.Font.Style := [fsBold]    // bold when full
      else Canvas.Font.Style := [];
      TW := FEm + FEm div 2 + Canvas.TextWidth(P.Caption);
    end;
    Result := Max(Result, TW + FEm);
  end;
  Canvas.Font.Style := [];
end;

procedure TMainForm.DualClick(Sender: TObject);
begin
  Settings.DualPane := not Settings.DualPane;
  DoLayout;
  ActivePane.FocusGrid;
end;

procedure TMainForm.Extract(AMode: TExtractMode);
var
  Paths, TopItems: TStringList;
  I, Tries: Integer;
  Arc, Target, Dest, Pw, Err, SelectName: string;
  Enc, NeedPw, Unsafe, OK: Boolean;
  J: TProcessJob;
begin
  if Find7z = '' then
  begin
    MessageDlg('The 7z command was not found. Install it with: sudo apt install 7zip',
      mtError, [mbOK], 0);
    Exit;
  end;
  Paths := TargetPaths;
  TopItems := TStringList.Create;
  try
    for I := 0 to Paths.Count - 1 do
    begin
      Arc := Paths[I];
      if AMode = emOtherPane then
        Target := FPanes[1 - FCtxPane.Index].Dir
      else
        Target := FCtxPane.Dir;
      Pw := '';
      Tries := 0;
      repeat
        BeginWait;
        try
          OK := ListArchiveTop(Arc, Pw, TopItems, Enc, NeedPw, Unsafe, Err);
        finally
          EndWait;
        end;
        if NeedPw then
        begin
          Inc(Tries);
          if Tries > 3 then
          begin
            OK := False;
            Err := 'Wrong password.';
            Break;
          end;
          if not TextDialog(ExtractFileName(Arc), 'This archive is encrypted. Password:',
            Pw, True) then Exit;
        end;
      until not NeedPw;
      if not OK then
      begin
        MessageDlg('Cannot read ' + ExtractFileName(Arc) + ': ' + Err, mtError, [mbOK], 0);
        Continue;
      end;
      if Unsafe then
      begin
        MessageDlg(ExtractFileName(Arc) + ' contains paths that would write outside the ' +
          'target folder (absolute paths or ".."). Extraction refused for safety.', mtError, [mbOK], 0);
        Continue;
      end;
      // Smart: a single top-level item lands directly; loose files get a folder.
      if (AMode = emFolder) or (TopItems.Count <> 1) or
         FileExists(CombinePath(Target, TopItems[0])) or DirectoryExists(CombinePath(Target, TopItems[0])) then
      begin
        Dest := UniqueName(Target, ArchiveBaseName(ExtractFileName(Arc)));
        if not ForceDirectories(Dest) then
        begin
          MessageDlg('Could not create ' + Dest, mtError, [mbOK], 0);
          Continue;
        end;
        SelectName := ExtractFileName(Dest);
      end
      else
      begin
        Dest := Target;
        SelectName := TopItems[0];
      end;
      J := MakeExtractJob(Arc, Dest, Pw);
      J.ResultDir := Target;
      J.ResultName := SelectName;
      J.OnFinished := @JobFinished;
      Jobs.Add(J);
    end;
  finally
    TopItems.Free;
    Paths.Free;
  end;
end;

procedure TMainForm.FormCloseQueryEvent(Sender: TObject; var CanClose: Boolean);
var
  I, Act: Integer;
begin
  if FDriveBusy then
  begin
    // A drive is being mounted or unmounted: its thread must finish first.
    CanClose := False;
    Exit;
  end;
  if Jobs.ActiveCount > 0 then
  begin
    CanClose := MessageDlg('Jobs are still running. Quit and cancel them?',
      mtConfirmation, [mbYes, mbNo], 0) = mrYes;
    if not CanClose then Exit;
  end;
  Settings.Maximized := WindowState = wsMaximized;
  if WindowState = wsNormal then
  begin
    Settings.WinLeft := Left;
    Settings.WinTop := Top;
    Settings.HasWinPos := True;
  end
  else if (RestoredWidth > 0) and (RestoredHeight > 0) then
  begin
    // Maximized or minimized: keep the bounds it will un-maximize to.
    Settings.WinLeft := RestoredLeft;
    Settings.WinTop := RestoredTop;
    Settings.HasWinPos := True;
  end;
  for I := 0 to 1 do
  begin
    FPanes[I].SaveTabs(Settings.Panes[I].Tabs, Act);
    Settings.Panes[I].ActiveTab := Act;
    Settings.Panes[I].SortCol := FPanes[I].SortCol;
    Settings.Panes[I].SortDesc := FPanes[I].SortDesc;
    Settings.Panes[I].SortByKind := FPanes[I].SortByKind;
  end;
  try
    Settings.Save;
  except
    on E: Exception do
      MessageDlg('Could not save settings: ' + E.Message, mtWarning, [mbOK], 0);
  end;
end;

{ ---------- keyboard ---------- }

procedure TMainForm.FormKeyDownEvent(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  InGrid: Boolean;
  SC: TShortCut;
  I: Integer;
  A: TCustomAction;
begin
  // Zoom works everywhere.
  if (ssCtrl in Shift) and ((Key = VK_ADD) or (Key = VK_OEM_PLUS)) then
  begin
    ZoomBy(1); Key := 0; Exit;
  end;
  if (ssCtrl in Shift) and ((Key = VK_SUBTRACT) or (Key = VK_OEM_MINUS)) then
  begin
    ZoomBy(-1); Key := 0; Exit;
  end;
  if (Shift = [ssCtrl]) and ((Key = VK_0) or (Key = VK_NUMPAD0)) then
  begin
    ZoomBy(0); Key := 0; Exit;
  end;
  if (Shift = [ssCtrl]) and (Key = VK_L) then
  begin
    ActivePane.FocusPath; Key := 0; Exit;
  end;
  if (Shift = [ssCtrl]) and (Key = VK_F) then
  begin
    ActivePane.ShowFilter; Key := 0; Exit;
  end;
  if ((Shift = [ssCtrl, ssShift]) and (Key = VK_F)) or ((Shift = [ssAlt]) and (Key = VK_F7)) then
  begin
    FCtxPane := ActivePane;
    ActFind(nil); Key := 0; Exit;
  end;

  // The menu, this list and the job buttons work wherever the focus is.
  if (Shift = []) and (Key = VK_F10) then
  begin
    MenuBtnClick(nil); Key := 0; Exit;
  end;
  if (Shift = []) and (Key = VK_F1) then
  begin
    ActShortcuts(nil); Key := 0; Exit;
  end;
  if (Shift = [ssCtrl, ssShift]) and (Key in [VK_P, VK_X, VK_L]) then
  begin
    if Jobs.Count > 0 then
      case Key of
        VK_P: PauseClick(nil);
        VK_X: CancelClick(nil);
        VK_L: ClearClick(nil);
      end;
    Key := 0; Exit;
  end;

  if (ActiveControl = FSidebar) and SidebarKey(Key, Shift) then
  begin
    Key := 0; Exit;
  end;
  if (Shift = [ssCtrl]) and (Key = VK_B) then
  begin
    // Into the sidebar, on the place being shown (or the first one).
    if FSidebar.Visible and FSidebar.CanFocus then
    begin
      FSideCursor := -1;
      for I := 0 to FSidebar.Items.Count - 1 do
        if (TPlace(FSidebar.Items.Objects[I]).Kind <> plHeader) and
           (TPlace(FSidebar.Items.Objects[I]).Path = ActivePane.Dir) then
        begin
          FSideCursor := I;
          Break;
        end;
      if FSideCursor < 0 then SideMoveCursor(0, 1) else SideMoveCursor(FSideCursor, 0);
      FSidebar.SetFocus;
      FSidebar.Invalidate;
    end;
    Key := 0; Exit;
  end;

  InGrid := (ActiveControl = FPanes[0].Grid) or (ActiveControl = FPanes[1].Grid);
  if not InGrid then Exit;   // typing in the path bar is left alone

  FCtxPane := ActivePane;
  FCtxBackground := False;
  case Key of
    VK_TAB:
      if Shift = [] then
      begin
        if FDualEffective then
        begin
          SetActivePane(1 - FActive);
          ActivePane.FocusGrid;
        end;
        Key := 0;
      end
      else if Shift = [ssCtrl] then
      begin
        ActivePane.NextTab; Key := 0;
      end;
    VK_APPS:
      if Shift = [] then begin ShowMenuAtCursor; Key := 0; end;
    VK_F10:
      if Shift = [ssShift] then begin ShowMenuAtCursor; Key := 0; end;
    VK_F2:
      if Shift = [] then begin ActRename(nil); Key := 0; end
      else if Shift = [ssShift] then begin ActBatchRename(nil); Key := 0; end;
    VK_F3: if Shift = [] then begin DualClick(nil); Key := 0; end;
    VK_F4: if Shift = [] then begin ActTerminal(nil); Key := 0; end;
    VK_F5:
      if Shift = [] then begin ActivePane.ReloadWait; Key := 0; end
      else if Shift = [ssShift] then begin ActCopyOther(nil); Key := 0; end;
    VK_F6: if Shift = [] then begin ActMoveOther(nil); Key := 0; end;
    VK_F7: if Shift = [] then begin ActNewFolder(nil); Key := 0; end;
    VK_F9: if Shift = [] then begin ActToggleSidebar(nil); Key := 0; end;
    VK_DELETE:
      if Shift = [] then begin ActTrash(nil); Key := 0; end
      else if Shift = [ssShift] then begin ActDelete(nil); Key := 0; end;
    VK_RETURN:
      if Shift = [ssAlt] then begin ActProperties(nil); Key := 0; end;
    VK_LEFT:
      if Shift = [ssAlt] then begin ActivePane.GoBack; Key := 0; end;
    VK_RIGHT:
      if Shift = [ssAlt] then begin ActivePane.GoForward; Key := 0; end;
    VK_UP:
      if Shift = [ssAlt] then begin ActivePane.GoUp; Key := 0; end;
    VK_C:
      if Shift = [ssCtrl] then begin ActClipCopy(nil); Key := 0; end
      else if Shift = [ssCtrl, ssShift] then begin ActCopyPath(nil); Key := 0; end;
    VK_X: if Shift = [ssCtrl] then begin ActClipCut(nil); Key := 0; end;
    VK_V: if Shift = [ssCtrl] then begin ActPaste(nil); Key := 0; end;
    VK_D:
      if Shift = [ssCtrl] then begin ActBookmark(nil); Key := 0; end
      else if Shift = [ssCtrl, ssShift] then begin ActDuplicate(nil); Key := 0; end;
    VK_R: if Shift = [ssCtrl] then begin ActivePane.ReloadWait; Key := 0; end;
    VK_T:
      if Shift = [ssCtrl] then begin ActNewTab(nil); Key := 0; end
      else if Shift = [ssCtrl, ssShift] then begin ActReopenTab(nil); Key := 0; end;
    VK_U:
      if Shift = [ssCtrl] then begin ActSwapPanes(nil); Key := 0; end
      else if Shift = [ssCtrl, ssShift] then begin ActSameFolder(nil); Key := 0; end;
    VK_W: if Shift = [ssCtrl] then begin ActCloseTab(nil); Key := 0; end;
    VK_N: if Shift = [ssCtrl, ssShift] then begin ActNewFolder(nil); Key := 0; end;
    VK_Z: if Shift = [ssCtrl] then begin ActUndo(nil); Key := 0; end;
    // Sort by Name, Type, Size, Modified; again reverses.
    VK_1: if Shift = [ssCtrl] then begin ActivePane.SortBy(scName); Key := 0; end;
    VK_2: if Shift = [ssCtrl] then begin ActivePane.SortBy(scType); Key := 0; end;
    VK_3: if Shift = [ssCtrl] then begin ActivePane.SortBy(scSize); Key := 0; end;
    VK_4: if Shift = [ssCtrl] then begin ActivePane.SortBy(scDate); Key := 0; end;
    // Numpad + - *, as in Total Commander: select, deselect by pattern; invert.
    VK_ADD, VK_SUBTRACT, VK_MULTIPLY:
      if Shift = [] then
      begin
        ActivePane.SkipCharTick := GetTickCount64;
        if Key = VK_MULTIPLY then
          ActInvertSelection(nil)
        else
          SelectPatternPrompt(Key = VK_ADD);
        Key := 0;
      end;
  end;
  if Key = 0 then Exit;
  // User-defined shortcuts from actions.ini
  SC := ShortCut(Key, Shift);
  for I := 0 to Settings.Actions.Count - 1 do
  begin
    A := TCustomAction(Settings.Actions[I]);
    if (A.Shortcut <> '') and (TextToShortCut(A.Shortcut) = SC) then
    begin
      RunCustom(A);
      Key := 0;
      Exit;
    end;
  end;
end;

procedure TMainForm.FormMouseWheelEvent(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint; var Handled: Boolean);
begin
  if ssCtrl in Shift then
  begin
    ZoomBy(Sign(WheelDelta));
    Handled := True;
  end;
end;

procedure TMainForm.FormResize(Sender: TObject);
begin
  if WindowState <> wsMaximized then
  begin
    Settings.WinWidth := Width;
    Settings.WinHeight := Height;
  end;
  DoLayout;
end;

procedure TMainForm.FormShowEvent(Sender: TObject);
var
  I: Integer;
  StartDir: string;
begin
  if FShown then Exit;
  FShown := True;
  ApplyZoom;
  for I := 0 to 1 do
    FPanes[I].LoadTabs(Settings.Panes[I].Tabs, Settings.Panes[I].ActiveTab);
  StartDir := '';
  if ParamCount >= 1 then
  begin
    StartDir := ExpandFileName(ParamStr(1));
    if FileExists(StartDir) and not DirectoryExists(StartDir) then
      FPanes[Settings.ActivePane].Navigate(ExtractFileDir(StartDir), True, ExtractFileName(StartDir))
    else if DirectoryExists(StartDir) then
      FPanes[Settings.ActivePane].Navigate(StartDir);
  end;
  RebuildPlaces;
  SetActivePane(Settings.ActivePane);
  DoLayout;
  ActivePane.FocusGrid;
  // After the window is up, so the question is not asked over nothing.
  Application.QueueAsyncCall(@OfferShortcut, 0);
end;

procedure TMainForm.FwdClick(Sender: TObject);
begin
  ActivePane.GoForward;
  ActivePane.FocusGrid;
end;

function TMainForm.GetClipboardPaths(APaths: TStrings; out ACut: Boolean): Boolean;
var
  MS: TMemoryStream;
  SL: TStringList;
  S: RawByteString;
  I: Integer;
  Line: string;
begin
  APaths.Clear;
  ACut := False;
  {$IFDEF WINDOWS}
  // Explorer's file clipboard, so files move both ways between the two.
  if GetClipboardFiles(APaths, ACut) then
    Exit(True);
  {$ENDIF}
  MS := TMemoryStream.Create;
  SL := TStringList.Create;
  try
    if Clipboard.HasFormat(FClipFormat) and Clipboard.GetFormat(FClipFormat, MS) then
    begin
      SetLength(S, MS.Size);
      if MS.Size > 0 then Move(MS.Memory^, S[1], MS.Size);
      SetCodePage(S, CP_UTF8, False);
      SL.Text := S;
      for I := 0 to SL.Count - 1 do
      begin
        Line := Trim(SL[I]);
        if Line = '' then Continue;
        if I = 0 then
          ACut := Line = 'cut'
        else if Copy(Line, 1, 7) = 'file://' then
          APaths.Add(URIToPath(Line));
      end;
    end
    else
    begin
      SL.Text := Clipboard.AsText;
      for I := 0 to SL.Count - 1 do
      begin
        Line := Trim(SL[I]);
        if Copy(Line, 1, 7) = 'file://' then Line := URIToPath(Line);
        {$IFDEF WINDOWS}
        // A path copied from Explorer's address bar may come quoted.
        if (Length(Line) >= 2) and (Line[1] = '"') and (Line[Length(Line)] = '"') then
          Line := Copy(Line, 2, Length(Line) - 2);
        {$ENDIF}
        if IsAbsolutePath(Line) and
           (FileExists(Line) or DirectoryExists(Line)) then
          APaths.Add(Line);
      end;
    end;
  finally
    SL.Free;
    MS.Free;
  end;
  Result := APaths.Count > 0;
end;

function TMainForm.InTrash(const ADir: string): Boolean;
begin
  Result := (TrashFilesFolder <> '') and PathIsUnder(ADir, ParentDir(TrashFilesFolder));
end;

function TMainForm.JobConflict(AJob: TJob; const ADest: string; out AApplyToAll: Boolean): TConflictChoice;
begin
  Result := ConflictDialog(ADest, AApplyToAll);
end;

procedure TMainForm.JobFinished(AJob: TJob);
var
  Msg: string;
  I: Integer;
  ShownVerify: Boolean;
begin
  ShownVerify := False;
  // A job that changed files reads both panes again outright, as F5 does:
  // a folder's date does not always show the change (a phone reached
  // through MTP keeps its folders' dates; coarse file system clocks; a
  // check that ran while the job was under way).
  if not ((AJob is TChecksumJob) and (TChecksumJob(AJob).Mode <> cmSave)) then
    RefreshPanesFor('', True);
  if AJob.ResultDir <> '' then
  begin
    if (AJob.ResultName <> '') and SamePath(ActivePane.Dir, AJob.ResultDir) then
      ActivePane.SelectName(AJob.ResultName)
    else if (AJob.ResultName <> '') and SamePath(OtherPane.Dir, AJob.ResultDir) then
      OtherPane.SelectName(AJob.ResultName);
  end;
  if (AJob is TCopyJob) and not TCopyJob(AJob).UndoJob and (TCopyJob(AJob).Results.Count > 0) then
    if TCopyJob(AJob).IsMove then
      PushUndo(ukMove, AJob.Title, TCopyJob(AJob).Results)
    else
      PushUndo(ukCopy, AJob.Title, TCopyJob(AJob).Results);
  if AJob is TChecksumJob then
    with TChecksumJob(AJob) do
      case Mode of
        cmCopy:
          if Output <> '' then
          begin
            Clipboard.AsText := Output;
            if Paths.Count = 1 then
              FStatusLabel.Caption := 'SHA-256 copied: ' + Output
            else
              FStatusLabel.Caption := 'SHA-256 lines copied for ' + IntToStr(Paths.Count) + ' files.';
          end;
        cmSave:
          if PathExistsL(SumFile) and (State <> jsCancelled) then
          begin
            PushUndo(ukCreate, 'Save ' + ExtractFileName(SumFile), SumFile, '');
            FStatusLabel.Caption := 'Saved ' + SumFile;
          end;
        cmVerify:
          if (State in [jsDone, jsFailed]) and (Results.Count > 0) then
          begin
            if State = jsFailed then
              Errors.Insert(0, Format('%d of %d file(s) match.', [Matched, Checked]) + LineEnding);
            if Matched = Results.Count then
              Msg := Format('All %d file(s) match their SHA-256.', [Matched])
            else
              Msg := Format('%d of %d file(s) do not match.', [Results.Count - Matched, Results.Count]);
            VerifyResultsDialog('Verify ' + ExtractFileName(SumFile), Msg, Results,
              ['Matches', 'DIFFERENT', 'Missing', 'Unreadable']);
            ShownVerify := True;
          end;
      end;
  // Items that left the Trash take their .trashinfo with them.
  if AJob is TDeleteJob then
    for I := 0 to TDeleteJob(AJob).Paths.Count - 1 do
      ForgetTrashed(TDeleteJob(AJob).Paths[I]);
  if (AJob is TCopyJob) and TCopyJob(AJob).IsMove then
    for I := 0 to TCopyJob(AJob).Sources.Count - 1 do
      ForgetTrashed(TCopyJob(AJob).Sources[I]);
  RefreshPanesFor('');
  if (AJob.State = jsFailed) and not ShownVerify then
  begin
    Msg := AJob.Title + ' finished with problems:' + LineEnding + LineEnding;
    for I := 0 to Min(AJob.Errors.Count, 12) - 1 do
      Msg := Msg + AJob.Errors[I] + LineEnding;
    if AJob.Errors.Count > 12 then
      Msg := Msg + Format('… and %d more.', [AJob.Errors.Count - 12]);
    MessageDlg(Msg, mtWarning, [mbOK], 0);
  end;
  if (AJob is TCopyJob) and TCopyJob(AJob).IsMove and (AJob.State in [jsDone, jsFailed]) then
    OfferEmptySourceRemoval(TCopyJob(AJob).MovedFrom);
end;

{ ---------- jobs ---------- }

procedure TMainForm.JobsChanged(Sender: TObject);
begin
  UpdateJobsPanel;
  if Min(Jobs.Count, 4) <> FLastJobCount then
  begin
    FLastJobCount := Min(Jobs.Count, 4);
    DoLayout;     // the panel grows with the queue, up to four rows
  end;
  FJobTimer.Enabled := Jobs.ActiveCount > 0;
end;

procedure TMainForm.JobsDblClick(Sender: TObject);
var
  J: TJob;
begin
  if (FJobsList.ItemIndex < 0) or (FJobsList.ItemIndex >= Jobs.Count) then Exit;
  J := Jobs.Job(FJobsList.ItemIndex);
  if J.Errors.Count > 0 then
    ConfirmListDialog(J.Title, 'Problems reported:', J.Errors, 'OK');
end;

procedure TMainForm.JobTimerTick(Sender: TObject);
begin
  UpdateJobsPanel;
  if Jobs.ActiveCount = 0 then FJobTimer.Enabled := False;
end;

procedure TMainForm.LayoutStatus;
var
  W, H, Pad, FreeW, StatW: Integer;
begin
  if FEm <= 0 then Exit;
  Canvas.Font := Font;
  W := FStatusBar.ClientWidth;
  H := FStatusBar.ClientHeight;
  Pad := Max(2, FEm div 2);
  FreeW := Canvas.TextWidth(FFreeLabel.Caption) + Pad;
  StatW := Max(0, W - FreeW - 3 * Pad);
  FStatusLabel.SetBounds(Pad, 0, StatW, H);
  FFreeLabel.SetBounds(W - FreeW - Pad, 0, FreeW, H);
end;

procedure TMainForm.MenuBtnClick(Sender: TObject);
var
  P: TPoint;
begin
  BuildAppMenu;
  P := FMenuBtn.ClientToScreen(Point(0, FMenuBtn.Height));
  FAppMenu.PopUp(P.X, P.Y);
end;

{ Asked once at start-up when there is no desktop shortcut; a "No" is
  remembered (OfferDesktopShortcut in settings.ini). }
procedure TMainForm.OfferShortcut(Data: PtrInt);
var
  Report: string;
begin
  if not Settings.OfferShortcut or HaveShortcut then
    Exit;
  if MessageDlg('Desktop shortcut',
    'myfi has no desktop shortcut.  Create one now?' + LineEnding + LineEnding +
    ShortcutDescription + LineEnding + LineEnding +
    'If you choose No, myfi will not ask again; "Create desktop shortcut…" ' +
    'in the main menu makes one at any time.',
    mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
  begin
    Settings.OfferShortcut := False;
    Settings.Save;
    Exit;
  end;
  if MakeShortcut(Report) then
    MessageDlg('Desktop shortcut', 'The shortcut has been made.' + LineEnding + LineEnding +
      Report, mtInformation, [mbOK], 0)
  else
    MessageDlg('Desktop shortcut', Report + LineEnding + LineEnding +
      'You can try again from "Create desktop shortcut…" in the main menu.',
      mtError, [mbOK], 0);
end;

procedure TMainForm.OfferEmptySourceRemoval(ADirs: TStrings);
var
  Candidates, Dirs, Junk, AllDirs, AllJunk: TStringList;
  I: Integer;
begin
  Candidates := TStringList.Create;
  Dirs := TStringList.Create;
  Junk := TStringList.Create;
  AllDirs := TStringList.Create;
  AllJunk := TStringList.Create;
  try
    for I := 0 to ADirs.Count - 1 do
      if DirectoryExists(ADirs[I]) and not IsProtectedFolder(ADirs[I]) and IsEmptyTree(ADirs[I]) then
      begin
        CollectEmptyTrees(ADirs[I], True, Dirs, Junk);
        AllDirs.AddStrings(Dirs);
        AllJunk.AddStrings(Junk);
        Candidates.Add(ADirs[I]);
      end;
    if Candidates.Count = 0 then Exit;
    if Settings.AutoRemoveEmptySource or
       ConfirmListDialog('Move left empty folders',
         'The move left these folders empty. Remove them?', Candidates, 'Remove') then
    begin
      RemoveEmptyTrees(AllDirs, AllJunk);
      RefreshPanesFor('', True);
    end;
  finally
    AllJunk.Free;
    AllDirs.Free;
    Junk.Free;
    Dirs.Free;
    Candidates.Free;
  end;
end;

function TMainForm.OtherPane: TFilePane;
begin
  Result := FPanes[1 - FActive];
end;

procedure TMainForm.PaneActivate(Sender: TObject);
begin
  if Sender = FPanes[0] then SetActivePane(0) else SetActivePane(1);
end;

procedure TMainForm.PaneChange(Sender: TObject);
begin
  if Sender = ActivePane then
  begin
    UpdateStatus;
    FSidebar.Invalidate;
    Caption := PathDisplayName(ActivePane.Dir) + ' — ' + AppTitle;
    // New names may need more or less room: the sidebar may come or go.
    if ActivePane.ContentWidth <> FSideContentW then DoLayout;
  end;
end;

procedure TMainForm.PaneMenu(APane: TFilePane; const AScreenPt: TPoint; ABackground: Boolean);
var
  Items: TList;
  Item: TFileItem;
  Single, AllArchives, AnyDir, AnyFile: Boolean;
  Sub: TMenuItem;
  I: Integer;
  TplDir: string;
  SR: TSearchRec;
  A: TCustomAction;
  CustomAdded: Boolean;
begin
  PaneActivate(APane);
  FCtxPane := APane;
  FCtxBackground := ABackground;
  FCtxMenu.Items.Clear;
  if ABackground then
  begin
    if FUndo.Count > 0 then
    begin
      AddItem(FCtxMenu.Items, 'Undo: ' + FUndo.Peek.Title, @ActUndo, 'Ctrl+Z');
      AddSeparator(FCtxMenu.Items);
    end;
    if APane.InTrash then
    begin
      AddItem(FCtxMenu.Items, 'Empty Trash…', @ActEmptyTrash);
      AddSeparator(FCtxMenu.Items);
    end;
    AddItem(FCtxMenu.Items, 'New folder…', @ActNewFolder, 'F7');
    Sub := AddItem(FCtxMenu.Items, 'New document', nil);
    FCtxTemplates.Clear;
    TplDir := XdgUserDir('TEMPLATES');
    if (TplDir <> '') and (FindFirst(CombinePath(TplDir, '*'), faAnyFile, SR) = 0) then
    try
      repeat
        if (SR.Name <> '.') and (SR.Name <> '..') and ((SR.Attr and faDirectory) = 0) then
          FCtxTemplates.Add(CombinePath(TplDir, SR.Name));
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
    FCtxTemplates.Sort;
    for I := 0 to FCtxTemplates.Count - 1 do
      AddItem(Sub, ChangeFileExt(ExtractFileName(FCtxTemplates[I]), ''), @ActNewDocument, '', I);
    AddItem(Sub, 'Empty text file', @ActNewDocument, '', -1);
    AddItem(FCtxMenu.Items, 'Paste', @ActPaste, 'Ctrl+V');
    AddSeparator(FCtxMenu.Items);
    AddItem(FCtxMenu.Items, 'Open in Terminal', @ActTerminal, 'F4');
    AddItem(FCtxMenu.Items, 'Same folder in other pane', @ActSameFolder, 'Ctrl+Shift+U');
    AddSeparator(FCtxMenu.Items);
    AddItem(FCtxMenu.Items, 'Filter…', @ActFilter, 'Ctrl+F');
    AddItem(FCtxMenu.Items, 'Find files here…', @ActFind, 'Ctrl+Shift+F');
    AddSeparator(FCtxMenu.Items);
    AddItem(FCtxMenu.Items, 'Select by pattern…', @ActSelectPattern, '', 1).ShortCut :=
      Menus.ShortCut(VK_ADD, []);
    AddItem(FCtxMenu.Items, 'Deselect by pattern…', @ActSelectPattern, '', 0).ShortCut :=
      Menus.ShortCut(VK_SUBTRACT, []);
    AddItem(FCtxMenu.Items, 'Invert selection', @ActInvertSelection).ShortCut :=
      Menus.ShortCut(VK_MULTIPLY, []);
    AddSeparator(FCtxMenu.Items);
    AddItem(FCtxMenu.Items, 'Bookmark this folder', @ActBookmark, 'Ctrl+D');
    AddItem(FCtxMenu.Items, 'Copy folder path', @ActCopyPath, 'Ctrl+Shift+C');
    AddItem(FCtxMenu.Items, 'Calculate folder sizes', @ActAllFolderSizes);
    AddItem(FCtxMenu.Items, 'Remove empty folders here…', @ActRemoveEmptyHere);
    Items := TList.Create;
  end
  else
  begin
    Items := APane.SelectedItems;
    if Items.Count = 0 then
    begin
      Items.Free;
      Exit;
    end;
    Single := Items.Count = 1;
    Item := TFileItem(Items[0]);
    AllArchives := True;
    AnyDir := False;
    AnyFile := False;
    for I := 0 to Items.Count - 1 do
    begin
      if TFileItem(Items[I]).IsDir then AnyDir := True else AnyFile := True;
      if TFileItem(Items[I]).IsDir or not IsArchiveName(TFileItem(Items[I]).Name) then
        AllArchives := False;
    end;
    if APane.InTrash then
    begin
      AddItem(FCtxMenu.Items, 'Restore', @ActRestore);
      AddSeparator(FCtxMenu.Items);
    end;
    // Open
    if Single then
    begin
      AddItem(FCtxMenu.Items, 'Open', @ActOpen, 'Enter');
      if not Item.IsDir then AddOpenWithMenu(APane.PathOf(Item));
      if Item.IsDir then
      begin
        AddItem(FCtxMenu.Items, 'Open in other pane', @ActOpenOtherPane);
        AddItem(FCtxMenu.Items, 'Open in new tab', @ActOpenNewTab);
      end;
    end;
    AddItem(FCtxMenu.Items, 'Open in Terminal', @ActTerminal, 'F4');
    // Clipboard
    AddSeparator(FCtxMenu.Items);
    AddItem(FCtxMenu.Items, 'Cut', @ActClipCut, 'Ctrl+X');
    AddItem(FCtxMenu.Items, 'Copy', @ActClipCopy, 'Ctrl+C');
    Sub := AddItem(FCtxMenu.Items, 'Copy path', nil);
    AddItem(Sub, 'Full path', @ActCopyPath, 'Ctrl+Shift+C', 0);
    if Single then
      AddItem(Sub, 'Name', @ActCopyPath, '', 3)
    else
      AddItem(Sub, 'Names', @ActCopyPath, '', 3);
    AddItem(Sub, 'Containing folder', @ActCopyPath, '', 1);
    if FDualEffective and not SamePath(OtherPane.Dir, APane.Dir) then
      AddItem(Sub, 'Relative to other pane', @ActCopyPath, '', 2);
    // Copies elsewhere
    AddSeparator(FCtxMenu.Items);
    AddItem(FCtxMenu.Items, 'Copy to other pane…', @ActCopyOther, 'Shift+F5');
    AddItem(FCtxMenu.Items, 'Move to other pane…', @ActMoveOther, 'F6');
    if not APane.InTrash then
    begin
      AddItem(FCtxMenu.Items, 'Duplicate', @ActDuplicate, 'Ctrl+Shift+D');
      AddItem(FCtxMenu.Items, 'Make link here', @ActMakeLink, '', 0);
      if FDualEffective and not SamePath(OtherPane.Dir, APane.Dir) then
        AddItem(FCtxMenu.Items, 'Make link in other pane', @ActMakeLink, '', 1);
    end;
    // Changes in place
    AddSeparator(FCtxMenu.Items);
    if Single then
      AddItem(FCtxMenu.Items, 'Rename…', @ActRename, 'F2')
    else if not APane.InTrash then
      AddItem(FCtxMenu.Items, Format('Rename %d items…', [Items.Count]), @ActBatchRename, 'F2');
    if not APane.InTrash then
      AddItem(FCtxMenu.Items, 'Touch (modified now)', @ActTouch);
    {$IFDEF UNIX}
    if Single and not Item.IsDir and LaunchCandidate(APane.PathOf(Item)) then
      AddItem(FCtxMenu.Items, 'Allow launching', @ActToggleLaunch).Checked :=
        LaunchAllowed(APane.PathOf(Item));
    {$ENDIF}
    // Removal, apart from Rename so a slip of the mouse costs less
    AddSeparator(FCtxMenu.Items);
    if not APane.InTrash then
      AddItem(FCtxMenu.Items, 'Move to ' + TrashName, @ActTrash, 'Del');
    AddItem(FCtxMenu.Items, 'Delete permanently…', @ActDelete, 'Shift+Del');
    // Archives
    AddSeparator(FCtxMenu.Items);
    if AllArchives then
    begin
      AddItem(FCtxMenu.Items, 'Extract here (smart)', @ActExtractHere);
      AddItem(FCtxMenu.Items, 'Extract to folder', @ActExtractFolder);
      AddItem(FCtxMenu.Items, 'Extract to other pane', @ActExtractOther);
      AddItem(FCtxMenu.Items, 'Test archive', @ActTestArchive);
    end;
    Sub := AddItem(FCtxMenu.Items, 'Compress', nil);
    AddItem(Sub, 'To .zip', @ActCompressZip);
    AddItem(Sub, 'To .7z', @ActCompress7z);
    AddItem(Sub, 'Options…', @ActCompressDialog);
    // Tools
    AddSeparator(FCtxMenu.Items);
    if AnyDir then
    begin
      AddItem(FCtxMenu.Items, 'Calculate size', @ActFolderSize, 'Space');
      AddItem(FCtxMenu.Items, 'Remove empty folders inside…', @ActRemoveEmpty);
    end;
    if AnyFile and not APane.InTrash then
    begin
      Sub := AddItem(FCtxMenu.Items, 'Checksum (SHA-256)', nil);
      AddItem(Sub, 'Copy SHA-256', @ActChecksum, '', 0);
      if Single then
        AddItem(Sub, 'Save ' + Item.Name + '.sha256', @ActChecksum, '', 1)
      else
        AddItem(Sub, 'Save SHA256SUMS', @ActChecksum, '', 1);
      if Single and IsChecksumFileName(Item.Name) then
        AddItem(Sub, 'Verify the files listed in ' + Item.Name, @ActChecksum, '', 2);
    end;
    if Single and Item.IsDir then
      AddItem(FCtxMenu.Items, 'Bookmark', @ActBookmark);
    AddItem(FCtxMenu.Items, 'Bookmark this folder', @ActBookmark, 'Ctrl+D', 1);
  end;
  try
    CustomAdded := False;
    for I := 0 to Settings.Actions.Count - 1 do
    begin
      A := TCustomAction(Settings.Actions[I]);
      if CustomApplies(A, Items, ABackground) then
      begin
        if not CustomAdded then
        begin
          AddSeparator(FCtxMenu.Items);
          CustomAdded := True;
        end;
        AddItem(FCtxMenu.Items, A.Caption, @ActCustom, A.Shortcut, I);
      end;
    end;
    if not APane.InTrash then
    begin
      AddSeparator(FCtxMenu.Items);
      AddScriptsMenu;
    end;
    // Properties comes last, as in every other file manager.
    if ABackground or Single then
    begin
      AddSeparator(FCtxMenu.Items);
      AddItem(FCtxMenu.Items, 'Properties', @ActProperties, 'Alt+Enter');
    end;
  finally
    Items.Free;
  end;
  TidySeparators(FCtxMenu.Items);
  FCtxMenu.PopUp(AScreenPt.X, AScreenPt.Y);
end;

procedure TMainForm.PaneOpen(APane: TFilePane; AItem: TFileItem);
begin
  if AItem.IsDir then
    APane.Navigate(APane.PathOf(AItem))
  else
    OpenWithDefault(APane.PathOf(AItem), APane.Dir);
end;

procedure TMainForm.PaneZoom(APane: TFilePane; ADelta: Integer);
begin
  ZoomBy(ADelta);
end;

procedure TMainForm.PauseClick(Sender: TObject);
var
  I: Integer;
  AnyPaused: Boolean;
begin
  if (FJobsList.ItemIndex >= 0) and (FJobsList.ItemIndex < Jobs.Count) then
    Jobs.Job(FJobsList.ItemIndex).Paused := not Jobs.Job(FJobsList.ItemIndex).Paused
  else
  begin
    AnyPaused := False;
    for I := 0 to Jobs.Count - 1 do
      if Jobs.Job(I).Paused then AnyPaused := True;
    for I := 0 to Jobs.Count - 1 do
      Jobs.Job(I).Paused := not AnyPaused;
  end;
  UpdateJobsPanel;
end;

procedure TMainForm.PruneEmpty(const ARoots: TStrings; AIncludeRoots: Boolean; const AWhy: string);
var
  Dirs, Junk, AllDirs, AllJunk, Preview, Kept: TStringList;
  I: Integer;
  R: TPruneResult;
begin
  Dirs := TStringList.Create;
  Junk := TStringList.Create;
  AllDirs := TStringList.Create;
  AllJunk := TStringList.Create;
  Preview := TStringList.Create;
  Kept := TStringList.Create;
  try
    // Searching a big tree takes a moment: show that something is happening.
    if FPruning then Exit;
    FPruning := True;
    BeginWait;
    FStatusLabel.Caption := 'Looking for empty folders…';
    PaintNow(FStatusLabel);
    try
      for I := 0 to ARoots.Count - 1 do
      begin
        CollectEmptyTrees(ARoots[I], AIncludeRoots, Dirs, Junk);
        AllDirs.AddStrings(Dirs);
        AllJunk.AddStrings(Junk);
      end;
    finally
      EndWait;
      FPruning := False;
      UpdateStatus;
    end;
    if AllDirs.Count = 0 then
    begin
      MessageDlg('No removable empty folders found.', mtInformation, [mbOK], 0);
      Exit;
    end;
    for I := 0 to AllDirs.Count - 1 do
      Preview.Add('folder  ' + AllDirs[I]);
    for I := 0 to AllJunk.Count - 1 do
      Preview.Add('junk → ' + TrashName + '  ' + AllJunk[I]);
    if not ConfirmListDialog('Remove empty folders',
      Format('%s %d empty folder(s) will be removed%s.', [AWhy, AllDirs.Count,
        IfThen(AllJunk.Count > 0, Format(', and %d junk file(s) moved to the %s', [AllJunk.Count, TrashName]), '')]),
      Preview, 'Remove') then Exit;
    BeginWait;
    try
      R := RemoveEmptyTrees(AllDirs, AllJunk, Kept);
    finally
      EndWait;
    end;
    FStatusLabel.Caption := Format('Removed %d empty folder(s)%s.', [R.Removed,
      IfThen(R.Failed > 0, Format(', %d kept', [R.Failed]), '')]);
    RefreshPanesFor('', True);
    if Kept.Count > 0 then
      PairsDialog(Format('%d folder(s) kept', [R.Failed]), Kept, 'Folder', 'Why');
  finally
    Kept.Free;
    Preview.Free;
    AllJunk.Free;
    AllDirs.Free;
    Junk.Free;
    Dirs.Free;
  end;
end;

{ AStart False hands back the job unqueued, for the caller to adjust and
  then give to Jobs.Add. }
function TMainForm.QueueCopy(APaths: TStrings; const ADest: string; AMove: Boolean;
  AUndoJob: Boolean; AStart: Boolean): TCopyJob;
var
  J: TCopyJob;
begin
  Result := nil;
  if APaths.Count = 0 then Exit;
  J := TCopyJob.Create;
  J.UndoJob := AUndoJob;
  J.Sources.Assign(APaths);
  J.DestDir := NormalizeDir(ADest);
  J.IsMove := AMove;
  J.Verify := Settings.VerifyCopies;
  if APaths.Count = 1 then
    J.Title := IfThen(AMove, 'Move ', 'Copy ') + ExtractFileName(APaths[0]) + ' to ' + ExtractFileName(J.DestDir)
  else
    J.Title := Format('%s %d items to %s', [IfThen(AMove, 'Move', 'Copy'), APaths.Count,
      ExtractFileName(J.DestDir)]);
  if IsRootDir(J.DestDir) then J.Title := J.Title + J.DestDir;
  if AUndoJob then J.Title := 'Undo: ' + J.Title;
  J.DevKey := StatDev(J.DestDir);
  J.ResultDir := J.DestDir;
  J.ResultName := ExtractFileName(APaths[0]);
  J.OnFinished := @JobFinished;
  J.OnConflict := @JobConflict;
  Result := J;
  if AStart then Jobs.Add(J);
end;

{ Shift+F5 / F6: copy or move the selection to the other pane's folder,
  with the destination, verify and name-clash answer asked first. }
procedure TMainForm.CopyOrMoveOther(AMove: Boolean);
var
  Paths: TStringList;
  Dest, Verb: string;
  Verify, Ask: Boolean;
  Choice: TConflictChoice;
  J: TCopyJob;
begin
  Paths := TargetPaths;
  try
    if Paths.Count = 0 then Exit;
    Dest := FPanes[1 - FCtxPane.Index].Dir;
    Verify := Settings.VerifyCopies;
    Verb := IfThen(AMove, 'Move', 'Copy');
    if not CopyDialog(Verb, Format('%s %d item(s) to:', [Verb, Paths.Count]), Paths, AMove,
      Dest, Verify, Ask, Choice) then Exit;
    if not DirectoryExists(Dest) then
    begin
      MessageDlg('Folder not found: ' + Dest, mtError, [mbOK], 0);
      Exit;
    end;
    J := QueueCopy(Paths, Dest, AMove, False, False);
    J.Verify := Verify;
    J.ConflictPreset := not Ask;
    J.ConflictPresetChoice := Choice;
    Jobs.Add(J);
  finally
    Paths.Free;
  end;
end;

{ ---------- sidebar ---------- }

{ Caption=Path (or Caption=Device) lines in natural order of the caption. }
function CompareDriveNames(List: TStringList; Index1, Index2: Integer): Integer;
begin
  Result := NaturalCompare(List.Names[Index1], List.Names[Index2]);
end;

procedure TMainForm.RebuildPlaces;

  procedure Add(AKind: TPlaceKind; const ACaption, APath: string; ABookmark: Integer = -1);
  var
    P: TPlace;
  begin
    P := TPlace.Create;
    P.Kind := AKind;
    P.Caption := ACaption;
    P.Path := APath;
    P.BookmarkIndex := ABookmark;
    FPlaces.Add(P);
  end;

const
  Keys: array[0..5] of string = ('DESKTOP', 'DOCUMENTS', 'DOWNLOAD', 'MUSIC', 'PICTURES', 'VIDEOS');
var
  I: Integer;
  Xdg, Drives, Volumes: TStringList;
  D: string;
begin
  // The sidebar holds pointers to the places: let go of them first, so
  // nothing paints a freed one.
  FSidebar.Items.Clear;
  for I := 0 to FPlaces.Count - 1 do
    TPlace(FPlaces[I]).Free;
  FPlaces.Clear;
  Add(plHeader, 'Places', '');
  Add(plPlace, 'Home', HomeDir);
  Xdg := XdgUserDirs;
  try
    for I := Low(Keys) to High(Keys) do
    begin
      D := Xdg.Values[Keys[I]];
      if (D <> '') and DirectoryExists(D) then
        Add(plPlace, ExtractFileName(D), D);
    end;
  finally
    Xdg.Free;
  end;
  D := TrashFilesFolder;
  if (D <> '') and DirectoryExists(D) then Add(plPlace, 'Trash', D);
  {$IFDEF WINDOWS}
  Add(plPlace, 'Recycle Bin', RecycleBinPlace);
  {$ENDIF}
  {$IFDEF UNIX}
  Add(plPlace, 'Computer', PathDelim);
  {$ENDIF}

  if FBookmarks.Count > 0 then
  begin
    Add(plHeader, 'Bookmarks', '');
    for I := 0 to FBookmarks.Count - 1 do
      Add(plBookmark, FBookmarks[I].DisplayName, FBookmarks[I].LocalPath, I);
  end;

  Drives := TStringList.Create;
  Volumes := TStringList.Create;
  try
    ListDrives(Drives);
    FDriveSig := Drives.Text + VolumeSignature;
    // Disks that are attached but not mounted come after, dimmed: a click
    // mounts one.
    ListUnmountedVolumes(Volumes);
    FVolumeSig := Volumes.Text;
    Drives.CustomSort(@CompareDriveNames);
    Volumes.CustomSort(@CompareDriveNames);
    if Drives.Count + Volumes.Count > 0 then
      Add(plHeader, 'Drives', '');
    for I := 0 to Drives.Count - 1 do
      Add(plDrive, Drives.Names[I], Drives.ValueFromIndex[I]);
    for I := 0 to Volumes.Count - 1 do
    begin
      Add(plVolume, Volumes.Names[I], '');
      TPlace(FPlaces[FPlaces.Count - 1]).Device := Volumes.ValueFromIndex[I];
    end;
  finally
    Volumes.Free;
    Drives.Free;
  end;

  UpdateTrashState;
  FSidebar.Items.BeginUpdate;
  try
    FSidebar.Items.Clear;
    for I := 0 to FPlaces.Count - 1 do
      FSidebar.Items.AddObject(TPlace(FPlaces[I]).Caption, TObject(FPlaces[I]));
  finally
    FSidebar.Items.EndUpdate;
  end;
  DoLayout;    // the sidebar fits its widest row
end;

{ Reloads the panes showing ADir (or inside it, or above it) when the folder
  changed. AForce: reload them anyway, for a change the folder's own stamp
  does not show (a file's time). }
procedure TMainForm.RefreshPanesFor(const ADir: string; AForce: Boolean);
var
  I: Integer;
begin
  for I := 0 to 1 do
    if (ADir = '') or SamePath(FPanes[I].Dir, ADir) or
       PathIsUnder(FPanes[I].Dir, NormalizeDir(ADir)) or
       PathIsUnder(NormalizeDir(ADir), FPanes[I].Dir) then
    begin
      if AForce then
        FPanes[I].Reload
      else
        FPanes[I].CheckForChanges;
    end;
end;

procedure TMainForm.RunCustom(AAction: TCustomAction);
var
  Items: TList;
  Cmd, Quoted: string;
  SB: TStringBuilder;
  I: Integer;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  Items := TargetItems;
  SB := TStringBuilder.Create;
  try
    if not CustomApplies(AAction, Items, FCtxBackground) then Exit;
    for I := 0 to Items.Count - 1 do
    begin
      if I > 0 then SB.Append(' ');
      SB.Append(ShellQuote(FCtxPane.PathOf(TFileItem(Items[I]))));
    end;
    Quoted := SB.ToString;
    Cmd := AAction.Command;
    Cmd := StringReplace(Cmd, '%f', Quoted, [rfReplaceAll]);
    Cmd := StringReplace(Cmd, '%d', ShellQuote(FCtxPane.Dir), [rfReplaceAll]);
    if Items.Count > 0 then
    begin
      Cmd := StringReplace(Cmd, '%p', ShellQuote(FCtxPane.PathOf(TFileItem(Items[0]))), [rfReplaceAll]);
      Cmd := StringReplace(Cmd, '%n', ShellQuote(TFileItem(Items[0]).Name), [rfReplaceAll]);
    end;
    LaunchShell(Cmd, FCtxPane.Dir);
  finally
    SB.Free;
    Items.Free;
  end;
end;

procedure TMainForm.SetActivePane(AIndex: Integer);
begin
  FActive := AIndex and 1;
  Settings.ActivePane := FActive;
  FPanes[FActive].SetActive(True);
  FPanes[1 - FActive].SetActive(False);
  if FDualEffective then
  begin
    // A click re-fits Name to the rows on screen, as in single-pane view.
    FPanes[FActive].LayoutColumns;
    if FPanes[FActive].ContentWidth <> FSideContentW then DoLayout;
  end
  else
    DoLayout;
  FSidebar.Invalidate;
  UpdateStatus;
end;

procedure TMainForm.SetClipboardPaths(APaths: TStrings; ACut: Boolean);
var
  Gnome, Uris, Plain: TStringBuilder;
  MS: TMemoryStream;
  I: Integer;
  S: RawByteString;
begin
  {$IFDEF WINDOWS}
  if SetClipboardFiles(APaths, ACut) then
  begin
    FCut := ACut;
    Exit;
  end;
  {$ENDIF}
  Gnome := TStringBuilder.Create;
  Uris := TStringBuilder.Create;
  Plain := TStringBuilder.Create;
  MS := TMemoryStream.Create;
  try
    Gnome.Append(IfThen(ACut, 'cut', 'copy'));
    for I := 0 to APaths.Count - 1 do
    begin
      Gnome.Append(#10).Append(URIEncodePath(APaths[I]));
      Uris.Append(URIEncodePath(APaths[I])).Append(#13#10);
      if I > 0 then Plain.Append(#10);
      Plain.Append(APaths[I]);
    end;
    Clipboard.Open;
    try
      Clipboard.Clear;
      S := Gnome.ToString;
      MS.Clear;
      MS.WriteBuffer(S[1], Length(S));
      MS.Position := 0;
      Clipboard.AddFormat(FClipFormat, MS);
      S := Uris.ToString;
      MS.Clear;
      MS.WriteBuffer(S[1], Length(S));
      MS.Position := 0;
      Clipboard.AddFormat(FUriFormat, MS);
      S := Plain.ToString;
      MS.Clear;
      MS.WriteBuffer(S[1], Length(S));
      MS.Position := 0;
      Clipboard.AddFormat(PredefinedClipboardFormat(pcfText), MS);
    finally
      Clipboard.Close;
    end;
    FCut := ACut;
  finally
    MS.Free;
    Plain.Free;
    Uris.Free;
    Gnome.Free;
  end;
end;

procedure TMainForm.ShowMenuAtCursor;
var
  R: TRect;
  P: TPoint;
  G: TDrawGrid;
begin
  // Menu key / Shift+F10: the context menu for the cursor row.
  G := ActivePane.Grid;
  if ActivePane.CursorItem = nil then
    PaneMenu(ActivePane, G.ClientToScreen(Point(FEm, FEm * 2)), True)
  else
  begin
    R := G.CellRect(0, G.Row);
    P := G.ClientToScreen(Point(R.Left + 3 * FEm, R.Bottom));
    PaneMenu(ActivePane, P, False);
  end;
end;

procedure TMainForm.JobsDrawItem(Control: TWinControl; Index: Integer; ARect: TRect;
  State: TOwnerDrawState);
var
  C: TCanvas;
  TS: TTextStyle;
  Fill: PtrInt;
  BarW, BarH: Integer;
  TextR, Bar: TRect;
  Line: string;
  {$IFDEF WINDOWS}
  MarkW, Y, U: Integer;
  {$ENDIF}
begin
  C := FJobsList.Canvas;
  if odSelected in State then
  begin
    C.Brush.Color := clHighlight;
    C.Font.Color := clHighlightText;
  end
  else
  begin
    C.Brush.Color := clWindow;
    C.Font.Color := clWindowText;
  end;
  C.FillRect(ARect);
  TextR := ARect;
  TextR.Left := TextR.Left + FEm div 2;
  Fill := PtrInt(FJobsList.Items.Objects[Index]);
  if Fill > 0 then
  begin
    // A progress bar at the right end of the row; the text stops short of it.
    BarW := Min(12 * FEm, (ARect.Right - ARect.Left) div 3);
    BarH := Max(6, Round(FEm * 0.6));
    Bar := Rect(ARect.Right - FEm div 2 - BarW, (ARect.Top + ARect.Bottom - BarH) div 2,
      ARect.Right - FEm div 2, (ARect.Top + ARect.Bottom - BarH) div 2 + BarH);
    TextR.Right := Bar.Left - FEm div 2;
    C.Brush.Color := TColor(BlendColorRGB(ColorToRGB(clWindow), ColorToRGB(clWindowText), 0.12));
    C.Pen.Color := TColor(BlendColorRGB(ColorToRGB(clWindow), ColorToRGB(clWindowText), 0.35));
    C.Pen.Width := 1;
    C.Rectangle(Bar);
    if Fill > 1 then
    begin
      if odSelected in State then
        C.Brush.Color := clHighlightText
      else
        C.Brush.Color := clHighlight;
      C.FillRect(Rect(Bar.Left + 1, Bar.Top + 1,
        Bar.Left + 1 + (Bar.Right - Bar.Left - 2) * (Fill - 1) div 1000, Bar.Bottom - 1));
    end;
    if odSelected in State then C.Brush.Color := clHighlight else C.Brush.Color := clWindow;
  end;
  TS := C.TextStyle;
  TS.Layout := tlCenter;
  TS.SingleLine := True;
  TS.EndEllipsis := True;
  TS.Clipping := True;
  TS.Opaque := False;
  Line := FJobsList.Items[Index];
  {$IFDEF WINDOWS}
  // The fonts Windows is sure to have lack a tick, so the "done" mark, a
  // square-root sign standing in for one, is drawn as a tick in its place.
  if Copy(Line, 1, Length('√')) = '√' then
  begin
    MarkW := C.TextWidth('√');
    Delete(Line, 1, Length('√'));
    Y := (TextR.Top + TextR.Bottom) div 2;
    U := Max(2, MarkW div 4);
    C.Pen.Color := C.Font.Color;
    C.Pen.Width := Max(1, FEm div 8);
    C.Polyline([Point(TextR.Left, Y), Point(TextR.Left + U + U div 2, Y + U + U div 2),
      Point(TextR.Left + MarkW, Y - 2 * U)]);
    C.Pen.Width := 1;
    TextR.Left := TextR.Left + MarkW;
  end;
  {$ENDIF}
  C.TextRect(TextR, TextR.Left, TextR.Top, Line, TS);
end;

procedure TMainForm.SidebarDrawItem(Control: TWinControl; Index: Integer; ARect: TRect;
  State: TOwnerDrawState);
var
  C: TCanvas;
  P: TPlace;
  Shown, Blue: Boolean;
  TS: TTextStyle;
begin
  C := FSidebar.Canvas;
  P := TPlace(FSidebar.Items.Objects[Index]);
  Shown := (P.Kind <> plHeader) and (P.Path <> '') and (ActivePane <> nil) and
    (ActivePane.Dir = P.Path);
  // One blue row: the keyboard cursor while the sidebar has the focus
  // (the folder being shown gets a pale tint then), else the folder shown.
  if FSidebar.Focused and (FSideCursor >= 0) then
    Blue := Index = FSideCursor
  else
    Blue := Shown;
  Blue := Blue or (Index = FSideDrop);
  C.Font.Color := clWindowText;
  if Blue then
  begin
    C.Brush.Color := clHighlight;
    C.Font.Color := clHighlightText;
  end
  else if Shown then
    C.Brush.Color := TColor(BlendColorRGB(ColorToRGB(clWindow), ColorToRGB(clHighlight), 0.18))
  else
    C.Brush.Color := clWindow;
  C.FillRect(ARect);
  TS := C.TextStyle;
  TS.Layout := tlCenter;
  TS.SingleLine := True;
  TS.EndEllipsis := True;
  TS.Clipping := True;
  if P.Kind = plHeader then
  begin
    // A faint rule above every group after the first sets the groups apart.
    if Index > 0 then
    begin
      C.Pen.Color := TColor(BlendColorRGB(ColorToRGB(clWindow), ColorToRGB(clWindowText), 0.25));
      C.Pen.Width := 1;
      C.Line(ARect.Left + FEm div 2, ARect.Top + 1, ARect.Right - FEm div 2, ARect.Top + 1);
    end;
    C.Font.Style := [fsBold];
    C.Font.Color := TColor(BlendColorRGB(ColorToRGB(clWindow), ColorToRGB(clWindowText), 0.55));
    C.TextRect(ARect, ARect.Left + FEm div 2, ARect.Top, UTF8UpperCase(P.Caption), TS);
    C.Font.Style := [];
  end
  else
  begin
    if not Blue and (((P.Kind = plBookmark) and (P.Path = '')) or (P.Kind = plVolume)) then
      C.Font.Color := TColor(BlendColorRGB(ColorToRGB(clWindow), ColorToRGB(clWindowText), 0.55));
    if FTrashFull and IsTrashPlace(P) then C.Font.Style := [fsBold];
    C.TextRect(ARect, ARect.Left + FEm + FEm div 2, ARect.Top, P.Caption, TS);
    C.Font.Style := [];
  end;
end;

procedure TMainForm.SidebarMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
  P: TPlace;
  Pt: TPoint;
begin
  I := FSidebar.ItemAtPos(Point(X, Y), True);
  if I < 0 then Exit;
  P := TPlace(FSidebar.Items.Objects[I]);
  if P.Kind = plHeader then Exit;
  FSideIndex := I;
  if Button = mbRight then
  begin
    FSideMenu.Items[1].Visible := P.Kind = plBookmark;
    FSideMenu.Items[2].Visible := P.Kind = plBookmark;
    FSideMenu.Items[3].Visible := P.Kind = plBookmark;
    FSideMenu.Items[4].Visible := P.Kind = plBookmark;
    FSideMenu.Items[5].Visible := P.Kind = plBookmark;
    // Drives: Unmount always; Eject only for local disks (not network mounts).
    FSideMenu.Items[6].Visible := (P.Kind in [plDrive, plVolume]) or IsTrashPlace(P);
    FSideMenu.Items[10].Visible := P.Kind = plVolume;
    FSideMenu.Items[9].Visible := IsTrashPlace(P);
    FSideMenu.Items[9].Enabled := FTrashFull;
    {$IFDEF WINDOWS}
    // Windows has no unmount to speak of; Eject only where it makes sense.
    FSideMenu.Items[7].Visible := False;
    FSideMenu.Items[8].Visible := (P.Kind = plDrive) and CanEjectDrive(P.Path);
    // No separator over nothing (an internal disk has no drive commands).
    FSideMenu.Items[6].Visible := FSideMenu.Items[8].Visible or IsTrashPlace(P);
    {$ELSE}
    FSideMenu.Items[7].Visible := P.Kind = plDrive;
    FSideMenu.Items[8].Visible := (P.Kind = plDrive) and (Pos('/gvfs/', P.Path) = 0);
    {$ENDIF}
    FSideMenu.Items[11].Visible := SidePropertiesPath(P) <> '';
    FSideMenu.Items[12].Visible := FSideMenu.Items[11].Visible;
    Pt := FSidebar.ClientToScreen(Point(X, Y));
    FSideMenuOpen := True;
    FSideMenu.PopUp(Pt.X, Pt.Y);
  end
  else if Button = mbLeft then
  begin
    FSideCursor := I;
    SideOpen(FSidebar);
    // The arrow keys go on from here; Tab or Right goes to the files.
    if FSidebar.CanFocus then FSidebar.SetFocus;
    FSidebar.Invalidate;
  end;
end;

procedure TMainForm.SideMoveDown(Sender: TObject);
var
  P: TPlace;
begin
  P := TPlace(FSidebar.Items.Objects[FSideIndex]);
  if P.Kind <> plBookmark then Exit;
  FBookmarks.Move(P.BookmarkIndex, 1);
  FBookmarks.Save;
  RebuildPlaces;
end;

procedure TMainForm.SideMoveUp(Sender: TObject);
var
  P: TPlace;
begin
  P := TPlace(FSidebar.Items.Objects[FSideIndex]);
  if P.Kind <> plBookmark then Exit;
  FBookmarks.Move(P.BookmarkIndex, -1);
  FBookmarks.Save;
  RebuildPlaces;
end;

constructor TDriveThread.Create(AAction: TDriveAction; const ATarget: string);
begin
  Action := AAction;
  Target := ATarget;
  inherited Create(False);
end;

procedure TDriveThread.Execute;
var
  Fallback: string;
begin
  case Action of
    daMount:
      OK := MountVolume(Target, MountPoint, Output);
    daEject:
      {$IFDEF WINDOWS}
      OK := EjectDrive(Target, Output);
      {$ELSE}
      begin
        OK := RunCapture('gio', ['mount', '-e', Target], Output) = 0;
        // Not every disk can be ejected (an internal one, say): unmount it.
        if not OK and (RunCapture('gio', ['mount', '-u', Target], Fallback) = 0) then
        begin
          OK := True;
          Note := ' (it cannot be ejected, so it was only unmounted)';
        end;
      end;
      {$ENDIF}
    daUnmount:
      OK := RunCapture('gio', ['mount', '-u', Target], Output) = 0;
  end;
end;

{ Runs T to the end with the hourglass up, keeping the window alive. }
procedure TMainForm.RunDriveThread(T: TDriveThread; const AMessage: string);
begin
  FDriveBusy := True;
  FSidebar.Enabled := False;     // one drive command at a time
  BeginWait;
  try
    if AMessage <> '' then FStatusLabel.Caption := AMessage;
    while not T.Finished do
    begin
      Application.ProcessMessages;
      Sleep(20);
    end;
    T.WaitFor;
  finally
    FSidebar.Enabled := True;
    EndWait;
    FDriveBusy := False;
  end;
end;

procedure TMainForm.SidebarEnterExit(Sender: TObject);
begin
  FSidebar.Invalidate;   // shows or hides the focus frame
end;

{ The wheel scrolls the sidebar (Ctrl+wheel still zooms). }
procedure TMainForm.SidebarMouseWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint; var Handled: Boolean);
begin
  if ssCtrl in Shift then Exit;
  FSidebar.TopIndex := EnsureRange(FSidebar.TopIndex - Sign(WheelDelta) * 3, 0,
    Max(0, FSidebar.Items.Count - 1));
  Handled := True;
end;

{ Puts the keyboard cursor on the first row from AIndex, going ADir (+1 or
  -1; 0 means AIndex or the next one down), that is not a heading, scrolls it
  into view, and opens it if it is a folder that is there now. Unmounted
  disks and network bookmarks wait for Enter. }
procedure TMainForm.SideMoveCursor(AIndex, ADir: Integer);
var
  N, Rows, Step: Integer;
  P: TPlace;
begin
  N := FSidebar.Items.Count;
  if N = 0 then Exit;
  Step := ADir;
  if Step = 0 then Step := 1;
  AIndex := EnsureRange(AIndex, 0, N - 1);
  while (AIndex >= 0) and (AIndex < N) and
        (TPlace(FSidebar.Items.Objects[AIndex]).Kind = plHeader) do
    Inc(AIndex, Step);
  if (AIndex < 0) or (AIndex >= N) then Exit;    // only headings that way
  FSideCursor := AIndex;
  // The list's own item follows the cursor; SidebarDrawItem paints it blue.
  FSidebar.ItemIndex := AIndex;
  Rows := Max(1, FSidebar.ClientHeight div Max(1, FSidebar.ItemHeight));
  if AIndex < FSidebar.TopIndex then
    FSidebar.TopIndex := AIndex
  else if AIndex >= FSidebar.TopIndex + Rows then
    FSidebar.TopIndex := AIndex - Rows + 1;
  FSidebar.Invalidate;
  if ADir = 0 then Exit;
  P := TPlace(FSidebar.Items.Objects[AIndex]);
  if (P.Kind <> plVolume) and (P.Path <> '') and DirectoryExists(P.Path) and
     not SamePath(P.Path, ActivePane.Dir) then
    ActivePane.Navigate(P.Path);
end;

{ Keys while the sidebar has the focus; True when the key was used. }
function TMainForm.SidebarKey(var Key: Word; Shift: TShiftState): Boolean;
var
  R: TRect;
  Rows: Integer;
begin
  Result := True;
  Rows := Max(1, FSidebar.ClientHeight div Max(1, FSidebar.ItemHeight));
  if FSideCursor >= FSidebar.Items.Count then FSideCursor := -1;
  case Key of
    VK_UP: if Shift = [] then SideMoveCursor(FSideCursor - 1, -1) else Result := False;
    VK_DOWN: if Shift = [] then SideMoveCursor(FSideCursor + 1, 1) else Result := False;
    VK_PRIOR: SideMoveCursor(FSideCursor - Rows, -1);
    VK_NEXT: SideMoveCursor(FSideCursor + Rows, 1);
    VK_HOME: SideMoveCursor(0, 1);
    VK_END: SideMoveCursor(FSidebar.Items.Count - 1, -1);
    VK_RETURN:
      if (Shift = []) and (FSideCursor >= 0) then
      begin
        FSideIndex := FSideCursor;
        SideOpen(nil);              // opens or mounts, then goes to the files
      end
      else if (Shift = [ssAlt]) and (FSideCursor >= 0) then
      begin
        FSideIndex := FSideCursor;
        SideProperties(nil);
      end;
    VK_TAB, VK_RIGHT, VK_ESCAPE:
      if (Shift = []) or (Key = VK_TAB) then ActivePane.FocusGrid else Result := False;
    VK_APPS, VK_F10:
      if ((Key = VK_APPS) or (Shift = [ssShift])) and (FSideCursor >= 0) then
      begin
        R := FSidebar.ItemRect(FSideCursor);
        SidebarMouseUp(FSidebar, mbRight, [], R.Left + FEm * 2, (R.Top + R.Bottom) div 2);
      end
      else
        Result := False;
  else
    Result := False;
  end;
end;

{ Mounts the volume under the sidebar cursor and opens it in the active pane.
  udisks may ask for a password for an internal disk. }
procedure TMainForm.SideMount(Sender: TObject);
var
  P: TPlace;
  Device, DriveName, MountPoint, Err: string;
  OK: Boolean;
  T: TDriveThread;
begin
  if (FSideIndex < 0) or (FSideIndex >= FSidebar.Items.Count) then Exit;
  P := TPlace(FSidebar.Items.Objects[FSideIndex]);
  if P.Kind <> plVolume then Exit;
  Device := P.Device;
  DriveName := P.Caption;    // P is freed when the sidebar is rebuilt
  P := nil;
  if FDriveBusy then Exit;
  T := TDriveThread.Create(daMount, Device);
  try
    RunDriveThread(T, 'Mounting ' + DriveName + '…');
    OK := T.OK;
    MountPoint := T.MountPoint;
    Err := T.Output;
  finally
    T.Free;
  end;
  FStatusLabel.Caption := '';
  RebuildPlaces;
  if not OK then
  begin
    MessageDlg('Could not mount ' + DriveName + ':' + LineEnding + Err, mtError, [mbOK], 0);
    Exit;
  end;
  ShowNote(DriveName + ' was mounted.');
  if (MountPoint <> '') and DirectoryExists(MountPoint) then
  begin
    ActivePane.Navigate(MountPoint);
    ActivePane.FocusGrid;
  end;
end;

procedure TMainForm.SideProperties(Sender: TObject);
var
  Path: string;
begin
  if (FSideIndex < 0) or (FSideIndex >= FSidebar.Items.Count) then Exit;
  Path := SidePropertiesPath(TPlace(FSidebar.Items.Objects[FSideIndex]));
  if Path = '' then Exit;
  ShowProperties(Path);
  RefreshPanesFor(Path);
end;

procedure TMainForm.SideOpen(Sender: TObject);
var
  P: TPlace;
begin
  if (FSideIndex < 0) or (FSideIndex >= FSidebar.Items.Count) then Exit;
  P := TPlace(FSidebar.Items.Objects[FSideIndex]);
  if P.Kind = plVolume then
  begin
    SideMount(nil);
    Exit;
  end;
  if P.Path = '' then
  begin
    MessageDlg('This bookmark points to a network location (' +
      FBookmarks[P.BookmarkIndex].URI + '). Open it once in Nautilus or with "gio mount" ' +
      'and it will appear under Drives.', mtInformation, [mbOK], 0);
    Exit;
  end;
  {$IFDEF WINDOWS}
  if IsTrashPlace(P) then
  begin
    if not OpenRecycleBin then
      FStatusLabel.Caption := 'Could not open the Recycle Bin.';
    Exit;
  end;
  {$ENDIF}
  ActivePane.Navigate(P.Path);
  // A click leaves the focus in the sidebar, for the arrow keys.
  if Sender <> FSidebar then ActivePane.FocusGrid;
end;

procedure TMainForm.SideRemove(Sender: TObject);
var
  P: TPlace;
begin
  P := TPlace(FSidebar.Items.Objects[FSideIndex]);
  if P.Kind <> plBookmark then Exit;
  FBookmarks.Delete(P.BookmarkIndex);
  FBookmarks.Save;
  RebuildPlaces;
end;

procedure TMainForm.SideRename(Sender: TObject);
var
  P: TPlace;
  S: string;
begin
  P := TPlace(FSidebar.Items.Objects[FSideIndex]);
  if P.Kind <> plBookmark then Exit;
  S := FBookmarks[P.BookmarkIndex].DisplayName;
  if TextDialog('Rename bookmark', 'Label:', S) then
  begin
    FBookmarks[P.BookmarkIndex].Caption := Trim(S);
    FBookmarks.Save;
    RebuildPlaces;
  end;
end;

{ ---------- action helpers ---------- }

function TMainForm.TargetItems: TList;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  if FCtxBackground then
    Result := TList.Create
  else
    Result := FCtxPane.SelectedItems;
end;

function TMainForm.TargetPaths: TStringList;
begin
  if FCtxPane = nil then FCtxPane := ActivePane;
  if FCtxBackground then
    Result := TStringList.Create
  else
    Result := FCtxPane.SelectedPaths;
end;

procedure TMainForm.UpClick(Sender: TObject);
begin
  ActivePane.GoUp;
  ActivePane.FocusGrid;
end;

procedure TMainForm.UpdateJobsPanel;
const
  {$IFDEF WINDOWS}
  Marks: array[TJobState] of string = ('…', '►', '√', '×', '—');   // WGL4 only
  PausedMark = '||';
  {$ELSE}
  Marks: array[TJobState] of string = ('…', '▶', '✓', '✗', '—');
  PausedMark = '⏸';
  {$ENDIF}
var
  I, Sel: Integer;
  J: TJob;
  S: string;
  Lines: TStringList;
begin
  Lines := TStringList.Create;
  try
    for I := 0 to Jobs.Count - 1 do
    begin
      J := Jobs.Job(I);
      S := Marks[J.State] + '  ' + J.Title;
      if J.Paused and (J.State = jsRunning) then S := PausedMark + '  ' + J.Title;
      if J.State = jsRunning then
      begin
        if J.ProgressText <> '' then S := S + '  —  ' + J.ProgressText;
        if J.Detail <> '' then S := S + '  —  ' + J.Detail;
      end
      else if J.State = jsFailed then
        S := S + Format('  —  %d problem(s); double-click for details', [J.Errors.Count])
      else if (J.State = jsDone) and (J.Summary <> '') then
        S := S + '  —  ' + J.Summary
      else if J.State = jsQueued then
        S := S + '  —  waiting for the drive';
      // The object carries the bar's fill in thousandths, plus one; 0 = no bar.
      if (J.State = jsRunning) and (J.Total > 0) then
        Lines.AddObject(S, TObject(PtrInt(1 + Min(1000, Max(0, Round(J.Done * 1000 / J.Total))))))
      else
        Lines.Add(S);
    end;
    Sel := FJobsList.ItemIndex;
    if FJobsList.Items.Text <> Lines.Text then
    begin
      FJobsList.Items.Assign(Lines);
      if Sel < FJobsList.Items.Count then FJobsList.ItemIndex := Sel;
    end;
  finally
    Lines.Free;
  end;
end;

{ A note in the status bar that the pane's own text (which changes with
  every cursor move and reload) does not replace for a few seconds. }
procedure TMainForm.ShowNote(const AText: string);
begin
  FStatusLabel.Caption := AText;
  FStatusHold := GetTickCount64 + 6000;
end;

procedure TMainForm.UpdateStatus;
var
  P: TFilePane;
  FreeB, TotalB: Int64;
begin
  if (FStatusLabel = nil) or (FPanes[FActive] = nil) then Exit;
  P := ActivePane;
  if GetTickCount64 >= FStatusHold then
    FStatusLabel.Caption := P.StatusText;
  if (P.Dir <> '') and FreeSpaceInfo(P.Dir, FreeB, TotalB) then
    FFreeLabel.Caption := FormatSize(FreeB) + ' free of ' + FormatSize(TotalB)
  else
    FFreeLabel.Caption := '';
  LayoutStatus;
end;

procedure TMainForm.SideMenuClose(Sender: TObject);
begin
  FSideMenuOpen := False;
  FSideMenuClosed := GetTickCount64;
end;

{ The drive list as RebuildPlaces records it. }
function DriveSignature: string;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    ListDrives(L);
    Result := L.Text + VolumeSignature;
  finally
    L.Free;
  end;
end;

{ The unmounted volumes as RebuildPlaces records them. }
function UnmountedVolumesText: string;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    ListUnmountedVolumes(L);
    Result := L.Text;
  finally
    L.Free;
  end;
end;

procedure TMainForm.WatchTimerTick(Sender: TObject);
{$IFDEF WINDOWS}
const
  Ticks: Integer = 0;   // asking the Recycle Bin reads every drive's: not every tick
{$ENDIF}
var
  I: Integer;
begin
  {$IFDEF WINDOWS}
  Inc(Ticks);
  if Ticks mod 4 = 0 then
  {$ENDIF}
  UpdateTrashState;
  // A drive plugged in, ejected or unmounted elsewhere updates the sidebar.
  // Not while a sidebar menu is open: it acts on the entry it opened on.
  // udev creates a disk's links before it has finished probing it, so lsblk
  // may not yet know its file system, and a mounter may still be at work:
  // after a change, ask lsblk again for a few ticks until it has settled.
  if not FSideMenuOpen and (GetTickCount64 - FSideMenuClosed > 2000) then
    if DriveSignature <> FDriveSig then
    begin
      RebuildPlaces;
      FDriveSettle := 6;                  // about 9 seconds
    end
    else if FDriveSettle > 0 then
    begin
      Dec(FDriveSettle);
      if UnmountedVolumesText <> FVolumeSig then
        RebuildPlaces;
    end;
  for I := 0 to 1 do
    if FPanes[I].Visible or (I = FActive) then
      FPanes[I].CheckForChanges;
end;

{ Ctrl+; in any editable text field (rename, new folder, path bar, dialogs)
  types the date and time at the cursor, replacing any selection. The format
  is TimestampFormat in settings.ini; by default 2026-12-10_1742- }
procedure TMainForm.AppKeyDownBefore(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  E: TCustomEdit;
begin
  if (Key <> VK_OEM_1) or (Shift <> [ssCtrl]) then Exit;
  if not (Screen.ActiveControl is TCustomEdit) then Exit;
  E := TCustomEdit(Screen.ActiveControl);
  if E.ReadOnly then Exit;
  E.SelText := FormatDateTime(Settings.TimestampFormat, Now);
  Key := 0;
end;

{ ---------- drag and drop ---------- }

{ Copies or moves APaths into ADest. Like Nautilus: within one filesystem a
  drop moves, across filesystems it copies; Ctrl forces a copy, Shift a move. }
procedure TMainForm.DropInto(APaths: TStrings; const ADest: string);
var
  I: Integer;
  Move, AllHere: Boolean;
begin
  if (APaths = nil) or (APaths.Count = 0) or not DirectoryExists(ADest) then Exit;
  AllHere := True;
  for I := 0 to APaths.Count - 1 do
  begin
    if SamePath(APaths[I], ADest) or PathIsUnder(ADest, APaths[I]) then
    begin
      FStatusLabel.Caption := 'Cannot drop a folder into itself.';
      Exit;
    end;
    if not SamePath(ExtractFileDir(APaths[I]), ADest) then AllHere := False;
  end;
  if AllHere then Exit;    // dropped where it already is
  if (GetKeyState(VK_CONTROL) and $8000) <> 0 then
    Move := False
  else if (GetKeyState(VK_SHIFT) and $8000) <> 0 then
    Move := True
  else
    Move := StatDev(ExtractFileDir(APaths[0])) = StatDev(ADest);
  QueueCopy(APaths, ADest, Move);
end;

procedure TMainForm.FormDropFilesEvent(Sender: TObject; const FileNames: array of string);
var
  Paths: TStringList;
  I: Integer;
  Pt: TPoint;
  Dest: string;
  P: TPlace;
begin
  Paths := TStringList.Create;
  try
    for I := Low(FileNames) to High(FileNames) do
      if FileNames[I] <> '' then
        Paths.Add(ExcludeTrailingPathDelimiter(FileNames[I]));
    if Paths.Count = 0 then Exit;
    // The drop lands where the pointer is: a pane (or a folder row in it), a
    // sidebar place, or else the active pane's folder.
    Dest := ActivePane.Dir;
    if FSidebar.Visible then
    begin
      Pt := FSidebar.ScreenToClient(Mouse.CursorPos);
      if PtInRect(FSidebar.ClientRect, Pt) then
      begin
        P := SidePlaceAt(Pt.X, Pt.Y);
        if P = nil then Exit;
        Dest := P.Path;
      end;
    end;
    for I := 0 to 1 do
      if FPanes[I].Visible then
      begin
        Pt := FPanes[I].Grid.ScreenToClient(Mouse.CursorPos);
        if PtInRect(FPanes[I].Grid.ClientRect, Pt) then
          Dest := FPanes[I].DropDirAt(Pt.X, Pt.Y, Paths);
      end;
    DropInto(Paths, Dest);
  finally
    Paths.Free;
  end;
end;

procedure TMainForm.GridDragDrop(Sender, Source: TObject; X, Y: Integer);
var
  Pane: TFilePane;
begin
  Pane := PaneOfGrid(Sender);
  if (Pane = nil) or (FDragPaths = nil) then Exit;
  Pane.ShowDropRow(-1);
  DropInto(FDragPaths, Pane.DropDirAt(X, Y, FDragPaths));
end;

procedure TMainForm.GridDragOver(Sender, Source: TObject; X, Y: Integer; State: TDragState;
  var Accept: Boolean);
var
  Pane: TFilePane;
  R: Integer;
begin
  Pane := PaneOfGrid(Sender);
  // LCL sends a leave just before the drop and goes by its Accept, so a leave
  // only clears the highlight.
  if State = dsDragLeave then
  begin
    if Pane <> nil then Pane.ShowDropRow(-1);
    Exit;
  end;
  Accept := (Pane <> nil) and (FDragPaths <> nil) and (PaneOfGrid(Source) <> nil);
  if not Accept then Exit;
  R := Pane.DropRowAt(X, Y, FDragPaths);
  Pane.ShowDropRow(R);
  // Onto its own folder's background is no drop at all.
  if (R <= 0) and (PaneOfGrid(Source) = Pane) then Accept := False;
end;

procedure TMainForm.GridEndDrag(Sender, Target: TObject; X, Y: Integer);
var
  I: Integer;
begin
  for I := 0 to 1 do FPanes[I].ShowDropRow(-1);
  SetSideDrop(-1);
  FDragOutTimer.Enabled := False;
  FreeAndNil(FDragPaths);
end;

procedure TMainForm.GridStartDrag(Sender: TObject; var DragObject: TDragObject);
var
  Pane: TFilePane;
begin
  FreeAndNil(FDragPaths);
  Pane := PaneOfGrid(Sender);
  if Pane = nil then Exit;
  FDragPaths := Pane.SelectedPaths;
  if FDragPaths.Count = 0 then
    FreeAndNil(FDragPaths)
  else
    FDragOutTimer.Enabled := NativeDragSupported;
end;

{ While an in-app drag is on, watch for the pointer leaving the window: then
  end it and start a native drag other programs can take the files from. }
procedure TMainForm.DragOutTimerTick(Sender: TObject);
var
  Pt, Org: TPoint;
  Paths: TStringList;
begin
  if (FDragPaths = nil) or not DragManager.IsDragging then
  begin
    FDragOutTimer.Enabled := False;
    Exit;
  end;
  Pt := Mouse.CursorPos;
  Org := ClientToScreen(Point(0, 0));
  if PtInRect(Rect(Org.X, Org.Y, Org.X + ClientWidth, Org.Y + ClientHeight), Pt) then Exit;
  FDragOutTimer.Enabled := False;
  Paths := TStringList.Create;
  try
    Paths.Assign(FDragPaths);
    DragManager.DragStop(False);    // ends the in-app drag (GridEndDrag)
    if not StartNativeDrag(Self, Paths) then
      FStatusLabel.Caption := 'Could not start a drag to other programs.';
  finally
    Paths.Free;
  end;
end;

function TMainForm.PaneOfGrid(AGrid: TObject): TFilePane;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to 1 do
    if (FPanes[I] <> nil) and (FPanes[I].Grid = AGrid) then
      Exit(FPanes[I]);
end;

procedure TMainForm.SetSideDrop(AIndex: Integer);
begin
  if AIndex = FSideDrop then Exit;
  FSideDrop := AIndex;
  FSidebar.Invalidate;
end;

function TMainForm.SidePlaceAt(X, Y: Integer): TPlace;
var
  I: Integer;
begin
  Result := nil;
  I := FSidebar.ItemAtPos(Point(X, Y), True);
  if I < 0 then Exit;
  Result := TPlace(FSidebar.Items.Objects[I]);
  {$IFDEF WINDOWS}
  if IsTrashPlace(Result) then Exit;   // a drop there goes to the Recycle Bin
  {$ENDIF}
  if (Result.Kind = plHeader) or (Result.Path = '') or not DirectoryExists(Result.Path) then
    Result := nil;
end;

procedure TMainForm.SidebarDragDrop(Sender, Source: TObject; X, Y: Integer);
var
  P: TPlace;
begin
  SetSideDrop(-1);
  P := SidePlaceAt(X, Y);
  if (P = nil) or (FDragPaths = nil) then Exit;
  {$IFDEF WINDOWS}
  if IsTrashPlace(P) then
  begin
    TrashList(FDragPaths);
    RefreshPanesFor('', True);
    UpdateTrashState;
    Exit;
  end;
  {$ENDIF}
  DropInto(FDragPaths, P.Path);
end;

procedure TMainForm.SidebarDragOver(Sender, Source: TObject; X, Y: Integer; State: TDragState;
  var Accept: Boolean);
var
  P: TPlace;
begin
  if State = dsDragLeave then
  begin
    SetSideDrop(-1);       // see GridDragOver: a leave keeps Accept
    Exit;
  end;
  P := nil;
  if (FDragPaths <> nil) and (PaneOfGrid(Source) <> nil) then
    P := SidePlaceAt(X, Y);
  Accept := P <> nil;
  if Accept then
    SetSideDrop(FSidebar.ItemAtPos(Point(X, Y), True))
  else
    SetSideDrop(-1);
end;

procedure TMainForm.ZoomBy(ADelta: Integer);
begin
  if ADelta = 0 then
    Settings.ZoomStep := 0
  else
    Settings.ZoomStep := EnsureRange(Settings.ZoomStep + ADelta, -6, 12);
  ApplyZoom;
end;

destructor TMainForm.Destroy;
var
  I: Integer;
begin
  Application.RemoveOnKeyDownBeforeHandler(@AppKeyDownBefore);
  FJobTimer.Enabled := False;
  FWatchTimer.Enabled := False;
  FScriptTimer.Enabled := False;
  FreeAndNil(Jobs);
  for I := 0 to FPlaces.Count - 1 do
    TPlace(FPlaces[I]).Free;
  FPlaces.Free;
  FCtxTemplates.Free;
  FCtxApps.Free;
  FUndo.Free;
  FCtxScripts.Free;
  // Scripts still running are let go, not stopped.
  for I := 0 to FScriptRuns.Count - 1 do
    FScriptRuns.Objects[I].Free;
  FScriptRuns.Free;
  FBookmarks.Free;
  inherited Destroy;
end;

end.
