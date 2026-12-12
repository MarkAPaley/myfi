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
  Nothing is hidden: dotfiles and dot-folders are searched like the rest. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  Classes, LCLType, SysUtils, Math, SyncObjs, Forms, Controls, StdCtrls, ExtCtrls,
  ComCtrls, Graphics, Buttons, Menus, Clipbrd, Masks, LazUTF8,
  uUtils, uPlatform, uDialogs;

type
  TFindShowEvent = procedure(const APath: string) of object;

  TFindRules = record
    Root: string;
    NamePattern: string;
    Text: string;
    MatchCase: Boolean;
    SameDrive: Boolean;
  end;

  TFindThread = class(TThread)
  private
    FCurrent: string;
    FFound: TStringList;          // path #1 size #1 mtime, waiting for the UI
    FLock: TCriticalSection;
    FRootDev: QWord;
    FRules: TFindRules;
    FTextKey: RawByteString;
    function FileContains(const APath: string): Boolean;
    function NameMatches(const AName: string): Boolean;
    procedure Walk(const ADir: string);

  protected
    procedure Execute; override;

  public
    Folders, Hits: Int64;
    constructor Create(const ARules: TFindRules);
    { Takes what was found since the last call; also the folder now being read. }
    procedure Drain(AInto: TStrings; out ACurrent: string);
    destructor Destroy; override;
  end;

  TFindForm = class(TForm)
  private
    FCase, FSameDrive: TCheckBox;
    FEm: Integer;
    FFolder, FName, FText: TEdit;
    FList: TListView;
    FMenu: TPopupMenu;
    FStart, FStop: TBitBtn;
    FStatus: TLabel;
    FThread: TFindThread;
    FTimer: TTimer;
    procedure EditKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Finish(ACancelled: Boolean);
    procedure FormCloseEvent(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormResizeEvent(Sender: TObject);
    procedure Layout;
    procedure ListDblClick(Sender: TObject);
    procedure ListKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure MenuCopyPath(Sender: TObject);
    procedure MenuOpen(Sender: TObject);
    procedure MenuShow(Sender: TObject);
    function SelectedPath: string;
    procedure StartClick(Sender: TObject);
    procedure StopClick(Sender: TObject);
    procedure StopSearch;
    procedure Tick(Sender: TObject);

  public
    OnShowItem: TFindShowEvent;
    constructor CreateFind(AOwner: TComponent);
    procedure ShowFor(const ADir: string);
    destructor Destroy; override;
  end;

{ The one Find window, made on first use. }
function FindWindow: TFindForm;

implementation

const
  MaxResults = 20000;
  ChunkSize = 256 * 1024;

var
  GFind: TFindForm = nil;

function FindWindow: TFindForm;
begin
  if GFind = nil then
    GFind := TFindForm.CreateFind(Application);
  Result := GFind;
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
  if not ARules.MatchCase then FTextKey := LowerCase(FTextKey);
  if FileInfo(ARules.Root, St) then FRootDev := St.Dev else FRootDev := 0;
end;

procedure TFindThread.Drain(AInto: TStrings; out ACurrent: string);
begin
  FLock.Enter;
  try
    AInto.AddStrings(FFound);
    FFound.Clear;
    ACurrent := FCurrent;
  finally
    FLock.Leave;
  end;
end;

procedure TFindThread.Execute;
begin
  Walk(FRules.Root);
end;

function TFindThread.FileContains(const APath: string): Boolean;
var
  H: System.THandle;
  Buf: RawByteString;
  Carry: RawByteString;
  N, Keep: Integer;
  Hay: RawByteString;
begin
  Result := False;
  H := FileOpen(APath, fmOpenRead or fmShareDenyNone);
  if H = System.THandle(-1) then Exit;
  try
    SetLength(Buf, ChunkSize);
    Carry := '';
    Keep := Length(FTextKey) - 1;
    repeat
      if Terminated then Exit;
      N := FileRead(H, Buf[1], ChunkSize);
      if N <= 0 then Break;
      Hay := Carry + Copy(Buf, 1, N);
      if not FRules.MatchCase then Hay := LowerCase(Hay);
      if Pos(FTextKey, Hay) > 0 then Exit(True);
      // Keep the tail, so a match split between chunks is still seen.
      if Keep > 0 then Carry := Copy(Hay, Max(1, Length(Hay) - Keep + 1), Keep)
      else Carry := '';
    until False;
  finally
    FileClose(H);
  end;
end;

function TFindThread.NameMatches(const AName: string): Boolean;
var
  P: string;
begin
  P := FRules.NamePattern;
  if P = '' then Exit(True);
  if (Pos('*', P) > 0) or (Pos('?', P) > 0) then
    Result := MatchesMaskList(AName, P, ';', FRules.MatchCase)
  else if FRules.MatchCase then
    Result := Pos(P, AName) > 0
  else
    Result := Pos(UTF8LowerCase(P), UTF8LowerCase(AName)) > 0;
end;

procedure TFindThread.Walk(const ADir: string);
var
  Entries: TDirEntries;
  Err, P: string;
  I: Integer;
  Found: Boolean;
begin
  if Terminated then Exit;
  FLock.Enter;
  FCurrent := ADir;
  FLock.Leave;
  Inc(Folders);
  if not ReadDirEntries(ADir, Entries, Err) then Exit;   // unreadable: skip quietly
  for I := 0 to High(Entries) do
  begin
    if Terminated or (Hits >= MaxResults) then Exit;
    if Entries[I].Failed then Continue;
    P := CombinePath(ADir, Entries[I].Name);
    if NameMatches(Entries[I].Name) then
    begin
      if FTextKey = '' then
        Found := True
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
            FFound.Add(P + #1 + IntToStr(Entries[I].Info.Size) + #1 +
              FloatToStr(Entries[I].Info.MTime));
        finally
          FLock.Leave;
        end;
      end;
    end;
    // Into real folders only (never through links), and on this drive if asked.
    if Entries[I].Info.IsDir and not Entries[I].Info.IsLink and
       (not FRules.SameDrive or (Entries[I].Info.Dev = FRootDev)) then
      Walk(P);
  end;
end;

destructor TFindThread.Destroy;
begin
  FFound.Free;
  FLock.Free;
  inherited Destroy;
end;

{ ---------- the window ---------- }

constructor TFindForm.CreateFind(AOwner: TComponent);

  function MakeLabel(const S: string): TLabel;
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

  function MakeCheck(const S: string; AChecked: Boolean): TCheckBox;
  begin
    Result := TCheckBox.Create(Self);
    Result.Parent := Self;
    Result.Caption := S;
    Result.Checked := AChecked;
  end;

  procedure AddMenu(const ACaption: string; AHandler: TNotifyEvent);
  var
    MI: TMenuItem;
  begin
    MI := TMenuItem.Create(FMenu);
    MI.Caption := ACaption;
    MI.OnClick := AHandler;
    FMenu.Items.Add(MI);
  end;

  procedure AddColumn(const ACaption: string; AAlign: TAlignment);
  begin
    with FList.Columns.Add do
    begin
      Caption := ACaption;
      Alignment := AAlign;
    end;
  end;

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
  FStart := MakeButton(Self, 'Find', mrNone);
  FStart.OnClick := @StartClick;
  FStop := MakeButton(Self, 'Stop', mrNone);
  FStop.OnClick := @StopClick;
  FStop.Enabled := False;

  FMenu := TPopupMenu.Create(Self);
  AddMenu('Show in folder', @MenuShow);
  AddMenu('Open', @MenuOpen);
  AddMenu('Copy path', @MenuCopyPath);

  FList := TListView.Create(Self);
  FList.Parent := Self;
  FList.ViewStyle := vsReport;
  FList.ReadOnly := True;
  FList.RowSelect := True;
  FList.MultiSelect := False;
  FList.HideSelection := False;
  AddColumn('Name', taLeftJustify);
  AddColumn('Folder', taLeftJustify);
  AddColumn('Size', taRightJustify);
  AddColumn('Modified', taLeftJustify);
  FList.OnDblClick := @ListDblClick;
  FList.OnKeyDown := @ListKeyDown;
  FList.PopupMenu := FMenu;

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

procedure TFindForm.EditKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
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
  Hits, Folders: Int64;
begin
  Hits := FThread.Hits;
  Folders := FThread.Folders;
  FTimer.Enabled := False;
  FreeAndNil(FThread);
  FStart.Enabled := True;
  FStop.Enabled := False;
  if ACancelled then
    FStatus.Caption := Format('Stopped: %s found in %s folders.', [FormatCount(Hits), FormatCount(Folders)])
  else if Hits >= MaxResults then
    FStatus.Caption := Format('Stopped at %s results; narrow the search.', [FormatCount(Hits)])
  else
    FStatus.Caption := Format('Done: %s found in %s folders. Double-click one to show it.',
      [FormatCount(Hits), FormatCount(Folders)]);
end;

procedure TFindForm.FormCloseEvent(Sender: TObject; var CloseAction: TCloseAction);
begin
  StopSearch;
  CloseAction := caHide;   // keeps the last results for next time
end;

procedure TFindForm.FormResizeEvent(Sender: TObject);
begin
  Layout;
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
  FStop.SetBounds(W - BW - FEm, Y + Max(H + FEm div 2, BH + FEm div 3), BW, BH);
  Inc(Y, H + FEm div 2);
  FName.SetBounds(FEm + LW, Y, W - LW - BW - 3 * FEm, H);
  Inc(Y, H + FEm div 2);
  FText.SetBounds(FEm + LW, Y, W - LW - BW - 3 * FEm, H);
  Inc(Y, H + FEm div 2);
  FCase.SetBounds(FEm + LW, Y, 12 * FEm, H);
  FSameDrive.SetBounds(FEm + LW + 13 * FEm, Y, 18 * FEm, H);
  Inc(Y, H + FEm div 2);
  FStatus.SetBounds(FEm, ClientHeight - H - FEm div 2, W - 2 * FEm, H);
  FList.SetBounds(FEm, Y, W - 2 * FEm, Max(4 * FEm, FStatus.Top - Y - FEm div 2));
  // Name and Folder share what Size and Modified leave.
  if FList.Columns.Count = 4 then
  begin
    FList.Columns[2].Width := 9 * FEm;
    FList.Columns[3].Width := 11 * FEm;
    I := Max(10 * FEm, FList.ClientWidth - 20 * FEm - FEm);
    FList.Columns[0].Width := I * 2 div 5;
    FList.Columns[1].Width := I - FList.Columns[0].Width;
  end;
end;

procedure TFindForm.ListDblClick(Sender: TObject);
begin
  MenuShow(nil);
end;

procedure TFindForm.ListKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_RETURN then
  begin
    MenuShow(nil);
    Key := 0;
  end;
end;

procedure TFindForm.MenuCopyPath(Sender: TObject);
begin
  if SelectedPath <> '' then Clipboard.AsText := SelectedPath;
end;

procedure TFindForm.MenuOpen(Sender: TObject);
begin
  if SelectedPath <> '' then OpenWithDefault(SelectedPath, ExtractFileDir(SelectedPath));
end;

procedure TFindForm.MenuShow(Sender: TObject);
begin
  if (SelectedPath <> '') and Assigned(OnShowItem) then OnShowItem(SelectedPath);
end;

function TFindForm.SelectedPath: string;
begin
  Result := '';
  if FList.Selected = nil then Exit;
  Result := CombinePath(FList.Selected.SubItems[0], FList.Selected.Caption);
end;

procedure TFindForm.ShowFor(const ADir: string);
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
begin
  StopSearch;
  R.Root := NormalizeDir(Trim(FFolder.Text));
  if (Copy(R.Root, 1, 1) = '~') then R.Root := HomeDir + Copy(R.Root, 2, MaxInt);
  if not DirectoryExists(R.Root) then
  begin
    FStatus.Caption := 'Folder not found: ' + R.Root;
    Exit;
  end;
  R.NamePattern := Trim(FName.Text);
  R.Text := FText.Text;
  R.MatchCase := FCase.Checked;
  R.SameDrive := FSameDrive.Checked;
  FList.Items.Clear;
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
  Cur, P, S, Rest: string;
  I, K: Integer;
  Size: Int64;
  MT: Double;
begin
  if FThread = nil then Exit;
  New := TStringList.Create;
  try
    FThread.Drain(New, Cur);
    if New.Count > 0 then
    begin
      FList.Items.BeginUpdate;
      try
        for I := 0 to New.Count - 1 do
        begin
          K := Pos(#1, New[I]);
          P := Copy(New[I], 1, K - 1);
          Rest := Copy(New[I], K + 1, MaxInt);
          K := Pos(#1, Rest);
          Size := StrToInt64Def(Copy(Rest, 1, K - 1), 0);
          MT := StrToFloatDef(Copy(Rest, K + 1, MaxInt), 0);
          with FList.Items.Add do
          begin
            Caption := ExtractFileName(P);
            SubItems.Add(ExtractFileDir(P));
            if Size < 0 then S := 'folder' else S := FormatSize(Size);
            SubItems.Add(S);
            SubItems.Add(FormatDateTime('yyyy-mm-dd  hh:nn', MT));
          end;
        end;
      finally
        FList.Items.EndUpdate;
      end;
    end;
  finally
    New.Free;
  end;
  if FThread.Finished then
    Finish(FThread.Terminated)
  else
    FStatus.Caption := Format('Searching…  %s found in %s folders  ·  %s',
      [FormatCount(FThread.Hits), FormatCount(FThread.Folders), Cur]);
end;

destructor TFindForm.Destroy;
begin
  StopSearch;
  if GFind = Self then GFind := nil;
  inherited Destroy;
end;

end.
