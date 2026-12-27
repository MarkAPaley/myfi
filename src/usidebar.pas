unit uSidebar;

{ The sidebar: places, bookmarks and drives in one owner-drawn list, with its
  own right-click menu, keyboard cursor, drive commands and Trash state.
  The main window places it (DoLayout), handles drops on it and hears about
  what it does through its events; everything else lives here. }

{$mode objfpc}{$H+}
{$codepage utf8}
// UTF-8 literals such as '…' join file names through UnicodeString, as in uMain.
{$WARN 4104 OFF}{$WARN 4105 OFF}

interface

uses
  Classes, SysUtils, Types, Math, Forms, Controls, Graphics,
  StdCtrls, Menus, Dialogs,
  LCLType, LCLProc, LazUTF8, StrUtils,
  uOwned, uUtils, uPlatform, uBookmarks, uFilePane, uJobs,
  uDialogs, uProperties, uWait, uMenuItems;

type
  TPlaceKind = (plHeader, plPlace, plBookmark, plDrive, plVolume);
  // plVolume: not mounted

  TPlace = class
  public
    BookmarkIndex: Integer;
    Caption: String;
    Device: String;            // plVolume: the device to mount, e.g. /dev/sdc1
    Kind: TPlaceKind;
    Path: String;
  end;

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
    Output, Note, MountPoint: String;
    Target: String;
    // the device to mount, or the folder to unmount
    constructor Create(AAction: TDriveAction; const ATarget: String);
  end;

  TActivePaneFunc = function: TFilePane of object;
  // AHold: keep the text a while (ShowNote), else just show it.
  TSidebarNoteEvent = procedure(const AText: String; AHold: Boolean) of object;
  TSidebarPathEvent = procedure(const APath: String) of object;

  { TSidebar }

  TSidebar = class(TListBox)
  private
    FBookmarks: TBookmarkList;
    FDriveBusy: Boolean;       // a TDriveThread is running
    FDriveSettle: Integer;
    // CheckDrives calls left to recheck lsblk after a change
    FDriveSig: String;         // the drive list last shown, to notice changes
    FDropIndex: Integer;       // row under a drag, or -1
    FEm: Integer;
    FKeyRow: Integer;          // row under the keyboard, or -1
    FMenu: TPopupMenu;
    FMenuClosed: QWord;        // when it closed (its command runs just after)
    FMenuIndex: Integer;       // the row the menu (or Enter) acts on
    FMenuOpen: Boolean;        // the menu is up: keep the list still
    FOnActivePane: TActivePaneFunc;
    FOnChanged: TNotifyEvent;
    FOnEmptyTrash: TNotifyEvent;
    FOnNote: TSidebarNoteEvent;
    FOnPathChanged: TSidebarPathEvent;
    FOnReleasePath: TSidebarPathEvent;
    FPlaces: TList;
    FTrashFull: Boolean;       // the Trash holds something: shown in bold
    FVolumeSig: String;        // the unmounted volumes last shown
    function ActivePane: TFilePane;
    function AddItem(AParent: TMenuItem; const ACaption: String;
      AHandler: TNotifyEvent; const AShortcut: String = '';
      ATag: PtrInt = 0): TMenuItem;
    procedure DrawPlace(Control: TWinControl; Index: Integer;
      ARect: TRect; State: TOwnerDrawState);
    procedure EmptyTrashClick(Sender: TObject);
    procedure EnterExit(Sender: TObject);
    procedure MenuClose(Sender: TObject);
    procedure MountClick(Sender: TObject);
    procedure MouseUpEvent(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure MouseWheelEvent(Sender: TObject; Shift: TShiftState;
      WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
    procedure MoveCursor(AIndex, ADir: Integer);
    procedure MoveDownClick(Sender: TObject);
    procedure MoveUpClick(Sender: TObject);
    procedure Note(const AText: String; AHold: Boolean = False);
    procedure OpenClick(Sender: TObject);
    procedure PropertiesClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure RenameClick(Sender: TObject);
    procedure RunDriveThread(T: TDriveThread; const AMessage: String);
    procedure SetDropIndex(AIndex: Integer);
    procedure SetEm(AEm: Integer);
    procedure UnmountClick(Sender: TObject);

  public
    constructor Create(AOwner: TComponent); override;
    procedure CheckDrives;
    function FitWidth(ACanvas: TCanvas): Integer;
    procedure FocusPlaceOf(const ADir: String);
    function HandleKey(var Key: word; Shift: TShiftState): Boolean;
    function PlaceAt(X, Y: Integer): TPlace;
    procedure Rebuild;
    procedure UpdateTrashState;
    destructor Destroy; override;
    property Bookmarks: TBookmarkList read FBookmarks;
    property DriveBusy: Boolean read FDriveBusy;
    property DropIndex: Integer read FDropIndex write SetDropIndex;
    property Em: Integer read FEm write SetEm;
    // The pane the sidebar opens places in.
    property OnActivePane: TActivePaneFunc
      read FOnActivePane write FOnActivePane;
    // The rows changed: the window may lay out again (the width fits them).
    property OnChanged: TNotifyEvent read FOnChanged write FOnChanged;
    property OnEmptyTrash: TNotifyEvent read FOnEmptyTrash write FOnEmptyTrash;
    property OnNote: TSidebarNoteEvent read FOnNote write FOnNote;
    // Properties may have changed APath: panes showing it reload.
    property OnPathChanged: TSidebarPathEvent
      read FOnPathChanged write FOnPathChanged;
    // APath is about to be unmounted: panes showing it must leave.
    property OnReleasePath: TSidebarPathEvent
      read FOnReleasePath write FOnReleasePath;
    property TrashFull: Boolean read FTrashFull;
  end;

function IsTrashPlace(P: TPlace): Boolean;

implementation

{ Caption=Path (or Caption=Device) lines in natural order of the caption. }
function CompareDriveNames(List: TStringList;
  Index1, Index2: Integer): Integer;
begin
  Result := NaturalCompare(List.Names[Index1], List.Names[Index2]);
end;

{ The drive list as Rebuild records it. }
function DriveSignature: String;
var
  L: TStringList;
  LOwner: specialize TOwned<TStringList>;
begin
  L := LOwner.Own(TStringList.Create);
  ListDrives(L);
  Result := L.Text + VolumeSignature;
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
function SidePropertiesPath(P: TPlace): String;
begin
  Result := '';
  if (P = nil) or not (P.Kind in [plPlace, plBookmark, plDrive]) then Exit;
  if (P.Path = '') or IsTrashPlace(P) or not DirectoryExists(P.Path) then Exit;
  Result := P.Path;
end;

{ The unmounted volumes as Rebuild records them. }
function UnmountedVolumesText: String;
var
  L: TStringList;
  LOwner: specialize TOwned<TStringList>;
begin
  L := LOwner.Own(TStringList.Create);
  ListUnmountedVolumes(L);
  Result := L.Text;
end;

{ ---------- TDriveThread ---------- }

constructor TDriveThread.Create(AAction: TDriveAction; const ATarget: String);
begin
  Action := AAction;
  Target := ATarget;
  inherited Create(False);
end;

procedure TDriveThread.Execute;
var
  Fallback: String;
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

{ ---------- TSidebar ---------- }

constructor TSidebar.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FPlaces := TList.Create;
  FBookmarks := TBookmarkList.Create;
  FBookmarks.Load;
  FKeyRow := -1;
  FDropIndex := -1;
  Style := lbOwnerDrawFixed;
  // DrawPlace draws the keyboard cursor itself (as the blue row): the
  // dotted focus rectangle is too faint to see.
  Options := Options - [lboDrawFocusRect];
  OnDrawItem := @DrawPlace;
  OnMouseUp := @MouseUpEvent;
  OnMouseWheel := @MouseWheelEvent;
  OnEnter := @EnterExit;
  OnExit := @EnterExit;
  TabStop := False;
  BorderStyle := bsNone;

  FMenu := TPopupMenu.Create(Self);
  FMenu.OnClose := @MenuClose;
  AddItem(FMenu.Items, 'Open', @OpenClick);                             // 0
  AddItem(FMenu.Items, 'Rename bookmark…', @RenameClick);               // 1
  AddItem(FMenu.Items, 'Remove bookmark', @RemoveClick);                // 2
  AddItem(FMenu.Items, '-', nil);                                       // 3
  AddItem(FMenu.Items, 'Move up', @MoveUpClick);                        // 4
  AddItem(FMenu.Items, 'Move down', @MoveDownClick);                    // 5
  AddItem(FMenu.Items, '-', nil);                                       // 6
  AddItem(FMenu.Items, 'Unmount', @UnmountClick, '', 0);                // 7
  AddItem(FMenu.Items, 'Eject (safe to remove)', @UnmountClick, '', 1); // 8
  AddItem(FMenu.Items, {$IFDEF WINDOWS}'Empty Recycle Bin…'
    {$ELSE}'Empty Trash…'{$ENDIF}, @EmptyTrashClick);                                                  // 9
  AddItem(FMenu.Items, 'Mount', @MountClick);                           // 10
  AddItem(FMenu.Items, '-', nil);                                       // 11
  AddItem(FMenu.Items, 'Properties', @PropertiesClick, 'Alt+Enter');    // 12
end;

function TSidebar.ActivePane: TFilePane;
begin
  if Assigned(FOnActivePane) then Result := FOnActivePane() else Result := nil;
end;

function TSidebar.AddItem(AParent: TMenuItem; const ACaption: String;
  AHandler: TNotifyEvent; const AShortcut: String; ATag: PtrInt): TMenuItem;
begin
  Result := NewMenuItem(AParent);
  Result.Caption := ACaption;
  Result.OnClick := AHandler;
  Result.Tag := ATag;
  // Shown for reference only: the menu is never attached to a control, so
  // Alt+Enter itself is handled in HandleKey.
  if AShortcut <> '' then Result.ShortCut := TextToShortCut(AShortcut);
  AParent.Add(Result);
end;

{ Whether a drive needs a fresh look; called by the main window's watch timer.
  A drive plugged in, ejected or unmounted elsewhere updates the sidebar.
  Not while its menu is open: it acts on the entry it opened on.
  udev creates a disk's links before it has finished probing it, so lsblk
  may not yet know its file system, and a mounter may still be at work:
  after a change, ask lsblk again for a few calls until it has settled. }
procedure TSidebar.CheckDrives;
begin
  if FMenuOpen or (GetTickCount64 - FMenuClosed <= 2000) then Exit;
  if DriveSignature <> FDriveSig then
  begin
    Rebuild;
    FDriveSettle := 6;                  // about 9 seconds
  end
  else if FDriveSettle > 0 then
  begin
    Dec(FDriveSettle);
    if UnmountedVolumesText <> FVolumeSig then Rebuild;
  end;
end;

procedure TSidebar.DrawPlace(Control: TWinControl; Index: Integer;
  ARect: TRect; State: TOwnerDrawState);
var
  C: TCanvas;
  P: TPlace;
  Shown, Blue: Boolean;
  TS: TTextStyle;
begin
  C := Canvas;
  P := TPlace(Items.Objects[Index]);
  Shown := (P.Kind <> plHeader) and (P.Path <> '') and
    (ActivePane <> nil) and (ActivePane.Dir = P.Path);
  // One blue row: the keyboard cursor while the sidebar has the focus
  // (the folder being shown gets a pale tint then), else the folder shown.
  if Focused and (FKeyRow >= 0) then Blue := Index = FKeyRow
  else
    Blue := Shown;
  Blue := Blue or (Index = FDropIndex);
  C.Font.Color := clWindowText;
  if Blue then
  begin
    C.Brush.Color := clHighlight;
    C.Font.Color := clHighlightText;
  end
  else if Shown then C.Brush.Color :=
      TColor(BlendColorRGB(ColorToRGB(clWindow),
      ColorToRGB(clHighlight), 0.18))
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
      C.Pen.Color := TColor(BlendColorRGB(ColorToRGB(clWindow),
        ColorToRGB(clWindowText), 0.25));
      C.Pen.Width := 1;
      C.Line(ARect.Left + FEm div 2, ARect.Top + 1, ARect.Right -
        FEm div 2, ARect.Top + 1);
    end;
    C.Font.Style := [fsBold];
    C.Font.Color := TColor(BlendColorRGB(ColorToRGB(clWindow),
      ColorToRGB(clWindowText), 0.55));
    C.TextRect(ARect, ARect.Left + FEm div 2, ARect.Top,
      UTF8UpperCase(P.Caption), TS);
    C.Font.Style := [];
  end
  else
  begin
    if not Blue and (((P.Kind = plBookmark) and (P.Path = '')) or
      (P.Kind = plVolume)) then C.Font.Color :=
        TColor(BlendColorRGB(ColorToRGB(clWindow),
        ColorToRGB(clWindowText), 0.55));
    if FTrashFull and IsTrashPlace(P) then C.Font.Style := [fsBold];
    C.TextRect(ARect, ARect.Left + FEm + FEm div 2, ARect.Top, P.Caption, TS);
    C.Font.Style := [];
  end;
end;

procedure TSidebar.EmptyTrashClick(Sender: TObject);
begin
  if Assigned(FOnEmptyTrash) then FOnEmptyTrash(Self);
end;

procedure TSidebar.EnterExit(Sender: TObject);
begin
  Invalidate;   // shows or hides the keyboard cursor
end;

{ The width that shows every row whole: the text as DrawPlace places it,
  plus a margin on the right. ACanvas carries the sidebar's font. }
function TSidebar.FitWidth(ACanvas: TCanvas): Integer;
var
  I, TW: Integer;
  P: TPlace;
begin
  Result := 8 * FEm;
  for I := 0 to FPlaces.Count - 1 do
  begin
    P := TPlace(FPlaces[I]);
    if P.Kind = plHeader then
    begin
      ACanvas.Font.Style := [fsBold];
      TW := FEm div 2 + ACanvas.TextWidth(UTF8UpperCase(P.Caption));
    end
    else
    begin
      if IsTrashPlace(P) then ACanvas.Font.Style :=
          [fsBold]    // bold when full
      else ACanvas.Font.Style := [];
      TW := FEm + FEm div 2 + ACanvas.TextWidth(P.Caption);
    end;
    Result := Max(Result, TW + FEm);
  end;
  ACanvas.Font.Style := [];
end;

{ Into the sidebar from the keyboard (Ctrl+B), on the place showing ADir or
  else the first one. }
procedure TSidebar.FocusPlaceOf(const ADir: String);
var
  I: Integer;
begin
  if not (Visible and CanFocus) then Exit;
  FKeyRow := -1;
  for I := 0 to Items.Count - 1 do
    if (TPlace(Items.Objects[I]).Kind <> plHeader) and
      (TPlace(Items.Objects[I]).Path = ADir) then
    begin
      FKeyRow := I;
      Break;
    end;
  if FKeyRow < 0 then MoveCursor(0, 1) else MoveCursor(FKeyRow, 0);
  SetFocus;
  Invalidate;
end;

{ Keys while the sidebar has the focus; True when the key was used. }
function TSidebar.HandleKey(var Key: word; Shift: TShiftState): Boolean;
var
  R: TRect;
  Rows: Integer;
begin
  Result := True;
  Rows := Max(1, ClientHeight div Max(1, ItemHeight));
  if FKeyRow >= Items.Count then FKeyRow := -1;
  case Key of
    VK_UP: if Shift = [] then MoveCursor(FKeyRow - 1, -1) else Result := False;
    VK_DOWN: if Shift = [] then
        MoveCursor(FKeyRow + 1, 1) else Result := False;
    VK_PRIOR: MoveCursor(FKeyRow - Rows, -1);
    VK_NEXT: MoveCursor(FKeyRow + Rows, 1);
    VK_HOME: MoveCursor(0, 1);
    VK_END: MoveCursor(Items.Count - 1, -1);
    VK_RETURN:
      if (Shift = []) and (FKeyRow >= 0) then
      begin
        FMenuIndex := FKeyRow;
        OpenClick(nil);              // opens or mounts, then goes to the files
      end
      else if (Shift = [ssAlt]) and (FKeyRow >= 0) then
      begin
        FMenuIndex := FKeyRow;
        PropertiesClick(nil);
      end;
    VK_TAB, VK_RIGHT, VK_ESCAPE:
      if (Shift = []) or (Key = VK_TAB) then
      begin
        if ActivePane <> nil then ActivePane.FocusGrid;
      end
      else
        Result := False;
    VK_APPS, VK_F10:
      if ((Key = VK_APPS) or (Shift = [ssShift])) and (FKeyRow >= 0) then
      begin
        R := ItemRect(FKeyRow);
        MouseUpEvent(Self, mbRight, [], R.Left + FEm * 2,
          (R.Top + R.Bottom) div 2);
      end
      else
        Result := False;
    else
      Result := False;
  end;
end;

procedure TSidebar.MenuClose(Sender: TObject);
begin
  FMenuOpen := False;
  FMenuClosed := GetTickCount64;
end;

{ Mounts the volume under the menu and opens it in the active pane.
  udisks may ask for a password for an internal disk. }
procedure TSidebar.MountClick(Sender: TObject);
var
  P: TPlace;
  Device, DriveName, MountPoint, Err: String;
  OK: Boolean;
  T: TDriveThread;
begin
  if (FMenuIndex < 0) or (FMenuIndex >= Items.Count) then Exit;
  P := TPlace(Items.Objects[FMenuIndex]);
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
  Note('');
  Rebuild;
  if not OK then
  begin
    MessageDlg('Could not mount ' + DriveName + ':' + LineEnding +
      Err, mtError, [mbOK], 0);
    Exit;
  end;
  Note(DriveName + ' was mounted.', True);
  if (MountPoint <> '') and DirectoryExists(MountPoint) and
    (ActivePane <> nil) then
  begin
    ActivePane.Navigate(MountPoint);
    ActivePane.FocusGrid;
  end;
end;

procedure TSidebar.MouseUpEvent(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
  P: TPlace;
  Pt: TPoint;
begin
  I := ItemAtPos(Point(X, Y), True);
  if I < 0 then Exit;
  P := TPlace(Items.Objects[I]);
  if P.Kind = plHeader then Exit;
  FMenuIndex := I;
  if Button = mbRight then
  begin
    FMenu.Items[1].Visible := P.Kind = plBookmark;
    FMenu.Items[2].Visible := P.Kind = plBookmark;
    FMenu.Items[3].Visible := P.Kind = plBookmark;
    FMenu.Items[4].Visible := P.Kind = plBookmark;
    FMenu.Items[5].Visible := P.Kind = plBookmark;
    // Drives: Unmount always; Eject only for local disks (not network mounts).
    FMenu.Items[6].Visible :=
      (P.Kind in [plDrive, plVolume]) or IsTrashPlace(P);
    FMenu.Items[10].Visible := P.Kind = plVolume;
    FMenu.Items[9].Visible := IsTrashPlace(P);
    FMenu.Items[9].Enabled := FTrashFull;
    {$IFDEF WINDOWS}
    // Windows has no unmount to speak of; Eject only where it makes sense.
    FMenu.Items[7].Visible := False;
    FMenu.Items[8].Visible := (P.Kind = plDrive) and CanEjectDrive(P.Path);
    // No separator over nothing (an internal disk has no drive commands).
    FMenu.Items[6].Visible := FMenu.Items[8].Visible or IsTrashPlace(P);
    {$ELSE}
    FMenu.Items[7].Visible := P.Kind = plDrive;
    FMenu.Items[8].Visible := (P.Kind = plDrive) and (Pos('/gvfs/', P.Path) = 0);
    {$ENDIF}
    FMenu.Items[11].Visible := SidePropertiesPath(P) <> '';
    FMenu.Items[12].Visible := FMenu.Items[11].Visible;
    Pt := ClientToScreen(Point(X, Y));
    FMenuOpen := True;
    FMenu.PopUp(Pt.X, Pt.Y);
  end
  else if Button = mbLeft then
  begin
    FKeyRow := I;
    OpenClick(Self);
    // The arrow keys go on from here; Tab or Right goes to the files.
    if CanFocus then SetFocus;
    Invalidate;
  end;
end;

{ The wheel scrolls the sidebar (Ctrl+wheel still zooms). }
procedure TSidebar.MouseWheelEvent(Sender: TObject; Shift: TShiftState;
  WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
begin
  if ssCtrl in Shift then Exit;
  TopIndex := EnsureRange(TopIndex - Sign(WheelDelta) * 3, 0,
    Max(0, Items.Count - 1));
  Handled := True;
end;

{ Puts the keyboard cursor on the first row from AIndex, going ADir (+1 or
  -1; 0 means AIndex or the next one down), that is not a heading, scrolls it
  into view, and opens it if it is a folder that is there now. Unmounted
  disks and network bookmarks wait for Enter. }
procedure TSidebar.MoveCursor(AIndex, ADir: Integer);
var
  N, Rows, Step: Integer;
  P: TPlace;
begin
  N := Items.Count;
  if N = 0 then Exit;
  Step := ADir;
  if Step = 0 then Step := 1;
  AIndex := EnsureRange(AIndex, 0, N - 1);
  while (AIndex >= 0) and (AIndex < N) and
    (TPlace(Items.Objects[AIndex]).Kind = plHeader) do Inc(AIndex, Step);
  if (AIndex < 0) or (AIndex >= N) then Exit;    // only headings that way
  FKeyRow := AIndex;
  // The list's own item follows the cursor; DrawPlace paints it blue.
  ItemIndex := AIndex;
  Rows := Max(1, ClientHeight div Max(1, ItemHeight));
  if AIndex < TopIndex then TopIndex := AIndex
  else if AIndex >= TopIndex + Rows then TopIndex := AIndex - Rows + 1;
  Invalidate;
  if (ADir = 0) or (ActivePane = nil) then Exit;
  P := TPlace(Items.Objects[AIndex]);
  if (P.Kind <> plVolume) and (P.Path <> '') and DirectoryExists(P.Path) and
    not SamePath(P.Path, ActivePane.Dir) then ActivePane.Navigate(P.Path);
end;

procedure TSidebar.MoveDownClick(Sender: TObject);
var
  P: TPlace;
begin
  P := TPlace(Items.Objects[FMenuIndex]);
  if P.Kind <> plBookmark then Exit;
  FBookmarks.Move(P.BookmarkIndex, 1);
  FBookmarks.Save;
  Rebuild;
end;

procedure TSidebar.MoveUpClick(Sender: TObject);
var
  P: TPlace;
begin
  P := TPlace(Items.Objects[FMenuIndex]);
  if P.Kind <> plBookmark then Exit;
  FBookmarks.Move(P.BookmarkIndex, -1);
  FBookmarks.Save;
  Rebuild;
end;

procedure TSidebar.Note(const AText: String; AHold: Boolean);
begin
  if Assigned(FOnNote) then FOnNote(AText, AHold);
end;

procedure TSidebar.OpenClick(Sender: TObject);
var
  P: TPlace;
begin
  if (FMenuIndex < 0) or (FMenuIndex >= Items.Count) or (ActivePane = nil) then
    Exit;
  P := TPlace(Items.Objects[FMenuIndex]);
  if P.Kind = plVolume then
  begin
    MountClick(nil);
    Exit;
  end;
  if P.Path = '' then
  begin
    MessageDlg('This bookmark points to a network location (' +
      FBookmarks[P.BookmarkIndex].URI +
      '). Open it once in Nautilus or with "gio mount" ' +
      'and it will appear under Drives.', mtInformation, [mbOK], 0);
    Exit;
  end;
  {$IFDEF WINDOWS}
  if IsTrashPlace(P) then
  begin
    if not OpenRecycleBin then Note('Could not open the Recycle Bin.');
    Exit;
  end;
  {$ENDIF}
  ActivePane.Navigate(P.Path);
  // A click leaves the focus in the sidebar, for the arrow keys.
  if Sender <> Self then ActivePane.FocusGrid;
end;

{ The place under X, Y that a drop can go to, or nil. }
function TSidebar.PlaceAt(X, Y: Integer): TPlace;
var
  I: Integer;
begin
  Result := nil;
  I := ItemAtPos(Point(X, Y), True);
  if I < 0 then Exit;
  Result := TPlace(Items.Objects[I]);
  {$IFDEF WINDOWS}
  if IsTrashPlace(Result) then Exit;   // a drop there goes to the Recycle Bin
  {$ENDIF}
  if (Result.Kind = plHeader) or (Result.Path = '') or not
    DirectoryExists(Result.Path) then Result := nil;
end;

procedure TSidebar.PropertiesClick(Sender: TObject);
var
  Path: String;
begin
  if (FMenuIndex < 0) or (FMenuIndex >= Items.Count) then Exit;
  Path := SidePropertiesPath(TPlace(Items.Objects[FMenuIndex]));
  if Path = '' then Exit;
  ShowProperties(Path);
  if Assigned(FOnPathChanged) then FOnPathChanged(Path);
end;

procedure TSidebar.Rebuild;

  procedure Add(AKind: TPlaceKind; const ACaption, APath: String;
    ABookmark: Integer = -1);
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
  Keys: array[0..5] of String =
    ('DESKTOP', 'DOCUMENTS', 'DOWNLOAD', 'MUSIC', 'PICTURES', 'VIDEOS');
var
  I: Integer;
  Xdg, Drives, Volumes: TStringList;
  XdgOwner, DrivesOwner, VolumesOwner: specialize TOwned<TStringList>;
  D: String;
begin
  // The list holds pointers to the places: let go of them first, so
  // nothing paints a freed one.
  Items.Clear;
  for I := 0 to FPlaces.Count - 1 do TPlace(FPlaces[I]).Free;
  FPlaces.Clear;
  Add(plHeader, 'Places', '');
  Add(plPlace, 'Home', HomeDir);
  Xdg := XdgOwner.Own(XdgUserDirs);
  for I := Low(Keys) to High(Keys) do
  begin
    D := Xdg.Values[Keys[I]];
    if (D <> '') and DirectoryExists(D) then
      Add(plPlace, ExtractFileName(D), D);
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

  Drives := DrivesOwner.Own(TStringList.Create);
  Volumes := VolumesOwner.Own(TStringList.Create);
  ListDrives(Drives);
  FDriveSig := Drives.Text + VolumeSignature;
  // Disks that are attached but not mounted come after, dimmed: a click
  // mounts one.
  ListUnmountedVolumes(Volumes);
  FVolumeSig := Volumes.Text;
  Drives.CustomSort(@CompareDriveNames);
  Volumes.CustomSort(@CompareDriveNames);
  if Drives.Count + Volumes.Count > 0 then Add(plHeader, 'Drives', '');
  for I := 0 to Drives.Count - 1 do
    Add(plDrive, Drives.Names[I], Drives.ValueFromIndex[I]);
  for I := 0 to Volumes.Count - 1 do
  begin
    Add(plVolume, Volumes.Names[I], '');
    TPlace(FPlaces[FPlaces.Count - 1]).Device := Volumes.ValueFromIndex[I];
  end;

  UpdateTrashState;
  Items.BeginUpdate;
  try
    Items.Clear;
    for I := 0 to FPlaces.Count - 1 do
      Items.AddObject(TPlace(FPlaces[I]).Caption, TObject(FPlaces[I]));
  finally
    Items.EndUpdate;
  end;
  if Assigned(FOnChanged) then FOnChanged(Self);
  // the sidebar fits its widest row
end;

procedure TSidebar.RemoveClick(Sender: TObject);
var
  P: TPlace;
begin
  P := TPlace(Items.Objects[FMenuIndex]);
  if P.Kind <> plBookmark then Exit;
  FBookmarks.Delete(P.BookmarkIndex);
  FBookmarks.Save;
  Rebuild;
end;

procedure TSidebar.RenameClick(Sender: TObject);
var
  P: TPlace;
  S: String;
begin
  P := TPlace(Items.Objects[FMenuIndex]);
  if P.Kind <> plBookmark then Exit;
  S := FBookmarks[P.BookmarkIndex].DisplayName;
  if TextDialog('Rename bookmark', 'Label:', S) then
  begin
    FBookmarks[P.BookmarkIndex].Caption := Trim(S);
    FBookmarks.Save;
    Rebuild;
  end;
end;

{ Runs T to the end with the hourglass up, keeping the window alive. }
procedure TSidebar.RunDriveThread(T: TDriveThread; const AMessage: String);
begin
  FDriveBusy := True;
  Enabled := False;     // one drive command at a time
  BeginWait;
  try
    if AMessage <> '' then Note(AMessage);
    while not T.Finished do
    begin
      Application.ProcessMessages;
      Sleep(20);
    end;
    T.WaitFor;
  finally
    Enabled := True;
    EndWait;
    FDriveBusy := False;
  end;
end;

procedure TSidebar.SetDropIndex(AIndex: Integer);
begin
  if AIndex = FDropIndex then Exit;
  FDropIndex := AIndex;
  Invalidate;
end;

procedure TSidebar.SetEm(AEm: Integer);
begin
  FEm := AEm;
  ItemHeight := Round(FEm * 1.6);
end;

{ Unmount (Tag 0) or eject (Tag 1) the drive under the menu. On Linux with
  gio, as Nautilus does: no root needed for removable and network drives.
  On Windows only Eject is offered, as Explorer does. }
procedure TSidebar.UnmountClick(Sender: TObject);
var
  P: TPlace;
  Path, Output, Fallback, DriveName: String;
  Eject, OK: Boolean;
  T: TDriveThread;
begin
  if (FMenuIndex < 0) or (FMenuIndex >= Items.Count) then Exit;
  P := TPlace(Items.Objects[FMenuIndex]);
  if P.Kind <> plDrive then Exit;
  Path := ExcludeTrailingPathDelimiter(P.Path);
  DriveName := P.Caption;    // P is freed when the sidebar is rebuilt
  P := nil;
  Eject := TMenuItem(Sender).Tag = 1;
  if (Jobs.ActiveCount > 0) and
    (MessageDlg('Copies or moves are still running. ' +
    'If one uses this drive, ' + IfThen(Eject, 'ejecting', 'unmounting') +
    ' will fail or cut it short.' + LineEnding + LineEnding +
    IfThen(Eject, 'Eject', 'Unmount') + ' anyway?', mtWarning,
    [mbYes, mbNo], 0) <> mrYes) then Exit;
  // A pane showing the drive would keep it busy: the window sends it home.
  if Assigned(FOnReleasePath) then FOnReleasePath(Path);
  if FDriveBusy then Exit;
  if Eject then T := TDriveThread.Create(daEject, Path)
  else
    T := TDriveThread.Create(daUnmount, Path);
  try
    RunDriveThread(T, IfThen(Eject, 'Ejecting ', 'Unmounting ') +
      DriveName + '…');
    OK := T.OK;
    Output := T.Output;
    Fallback := T.Note;
  finally
    T.Free;
  end;
  Rebuild;
  if not OK then MessageDlg('Could not ' +
      IfThen(Eject, 'eject ', 'unmount ') + DriveName + ':' +
      LineEnding + Trim(Output), mtError, [mbOK], 0)
  else if Eject and (Fallback = '') then
    Note('OK to remove ' + DriveName + ': it was ejected.', True)
  else
    Note(DriveName + ' was unmounted' + Fallback + '.', True);
end;

{ Whether the home Trash holds anything; Trash is drawn in bold when it
  does. A peek at the first entry, so it is cheap to do often. }
procedure TSidebar.UpdateTrashState;
var
  SR: TSearchRec;
  Full: Boolean;
  D: String;
begin
  Full := False;
  {$IFDEF WINDOWS}
  Full := RecycleBinHasItems;
  {$ENDIF}
  D := TrashFilesFolder;
  if (D <> '') and (FindFirst(CombinePath(D, '*'), faAnyFile, SR) = 0) then try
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
    Invalidate;
  end;
end;

destructor TSidebar.Destroy;
var
  I: Integer;
begin
  inherited Destroy;
  // After the list is gone, so nothing paints a freed place.
  for I := 0 to FPlaces.Count - 1 do TPlace(FPlaces[I]).Free;
  FPlaces.Free;
  FBookmarks.Free;
end;

end.
