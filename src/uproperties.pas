unit uProperties;

{ The Properties dialog. Each tab is a registered class, so new tabs plug in
  without touching the dialog: the fix for Nautilus losing its Digests and
  Sharing tabs. Built-in tabs: General, Hashes, Permissions, Sharing. }

{$mode objfpc}{$H+}
{$codepage utf8}
// Literals such as ' — ' are UTF-8: without the directive above they were
// re-encoded as Latin-1 when joined to a file name (the title-bar mojibake).
// The joins now pass through UnicodeString; that round trip is lossless.
{$WARN 4104 OFF}{$WARN 4105 OFF}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, StdCtrls, ExtCtrls, ComCtrls, Graphics,
  Clipbrd, Dialogs, {$IFDEF UNIX}BaseUnix, users,{$ENDIF} uUtils, uPlatform, uHash, uFileItems, uDialogs;

type
  TPropTab = class
  protected
    FEm: Integer;
    FIsDir: Boolean;
    FPath: string;
    FSheet: TTabSheet;
    function AddLabel(const S: string; X, Y, W: Integer; ABold: Boolean = False): TLabel;
    function AddValue(const S: string; X, Y, W: Integer): TEdit;

  public
    class function Applies(const APath: string; AIsDir: Boolean): Boolean; virtual;
    class function Title: string; virtual; abstract;
    constructor Create(const APath: string; AIsDir: Boolean; ASheet: TTabSheet; AEm: Integer); virtual;
    procedure Activated; virtual;     // tab became visible
    procedure Build; virtual; abstract;
    procedure Shutdown; virtual;      // dialog closing: stop any work
  end;
  TPropTabClass = class of TPropTab;

procedure RegisterPropTab(AClass: TPropTabClass);
procedure ShowProperties(const APath: string);

implementation

var
  TabClasses: TList = nil;

procedure RegisterPropTab(AClass: TPropTabClass);
begin
  if TabClasses = nil then TabClasses := TList.Create;
  TabClasses.Add(Pointer(AClass));
end;

{ ---------- TPropTab ---------- }

constructor TPropTab.Create(const APath: string; AIsDir: Boolean; ASheet: TTabSheet; AEm: Integer);
begin
  inherited Create;
  FPath := APath;
  FIsDir := AIsDir;
  FSheet := ASheet;
  FEm := AEm;
end;

procedure TPropTab.Activated;
begin
end;

function TPropTab.AddLabel(const S: string; X, Y, W: Integer; ABold: Boolean): TLabel;
begin
  Result := TLabel.Create(FSheet);
  Result.Parent := FSheet;
  Result.AutoSize := False;
  Result.Caption := S;
  Result.Layout := tlCenter;
  if ABold then Result.Font.Style := [fsBold];
  Result.SetBounds(X, Y, W, Round(FEm * 1.8));
end;

function TPropTab.AddValue(const S: string; X, Y, W: Integer): TEdit;
begin
  // Read-only edits: values can be selected and copied.
  Result := TEdit.Create(FSheet);
  Result.Parent := FSheet;
  Result.ReadOnly := True;
  Result.BorderStyle := bsNone;
  Result.Color := clForm;
  Result.Text := S;
  Result.SetBounds(X, Y + FEm div 6, W, Round(FEm * 1.6));
end;

class function TPropTab.Applies(const APath: string; AIsDir: Boolean): Boolean;
begin
  Result := True;
end;

procedure TPropTab.Shutdown;
begin
end;

{ ---------- General ---------- }

type
  TStatThread = class(TThread)
  protected
    procedure Execute; override;

  public
    Bytes: Int64;
    Files, Dirs: Int64;
    Path: string;
    procedure Walk(const P: string);
  end;

  TGeneralTab = class(TPropTab)
  private
    FSizeValue: TEdit;
    FThread: TStatThread;
    FTimer: TTimer;
    procedure Tick(Sender: TObject);
  public
    class function Title: string; override;
    procedure Build; override;
    procedure Shutdown; override;
  end;

procedure TStatThread.Execute;
begin
  Walk(Path);
end;

procedure TStatThread.Walk(const P: string);
var
  Entries: TDirEntries;
  Err: string;
  I: Integer;
begin
  if not ReadDirEntries(P, Entries, Err) then Exit;
  for I := 0 to High(Entries) do
  begin
    if Terminated then Exit;
    if Entries[I].Failed then Continue;
    if Entries[I].Info.IsDir then
    begin
      Inc(Dirs);
      Walk(CombinePath(P, Entries[I].Name));
    end
    else
    begin
      Inc(Files);
      Inc(Bytes, Entries[I].Info.Size);
    end;
  end;
end;

function ModeString(M: LongWord): string;
const
  Flags: array[0..8] of Char = ('r', 'w', 'x', 'r', 'w', 'x', 'r', 'w', 'x');
var
  I: Integer;
begin
  Result := '';
  for I := 0 to 8 do
    if (M and (1 shl (8 - I))) <> 0 then Result := Result + Flags[I] else Result := Result + '-';
end;

{ The attributes Windows shows, in words. }
function AttrString(A: LongWord): string;
const
  Names: array[0..4] of string = ('Read-only', 'Hidden', 'System', 'Archive', 'Compressed');
  Bits: array[0..4] of LongWord = ($1, $2, $4, $20, $800);
var
  I: Integer;
begin
  Result := '';
  for I := Low(Bits) to High(Bits) do
    if A and Bits[I] <> 0 then
    begin
      if Result <> '' then Result := Result + ', ';
      Result := Result + Names[I];
    end;
  if Result = '' then Result := '(none)';
end;

procedure TGeneralTab.Build;
var
  St, LSt: TFileInfo;
  Y, LW, VW: Integer;
  FreeB, TotalB: Int64;
  Mime, Kind, S: string;
  Item: TFileItem;

  procedure Row(const ALabel, AValue: string);
  begin
    AddLabel(ALabel, FEm, Y, LW, True);
    AddValue(AValue, FEm + LW, Y, VW);
    Inc(Y, Round(FEm * 1.9));
  end;

begin
  LW := 9 * FEm;
  VW := FSheet.ClientWidth - LW - 2 * FEm;
  if VW < 20 * FEm then VW := 30 * FEm;
  Y := FEm;
  LInfo(FPath, LSt);
  if not FileInfo(FPath, St) then St := LSt;
  Item := TFileItem.Create;
  try
    Item.Name := ExtractFileName(FPath);
    Item.IsDir := FIsDir;
    Item.Ext := ExtOf(Item.Name);
    ResolveKind(Item);
    Kind := Item.Kind;
  finally
    Item.Free;
  end;
  Row('Name', ExtractFileName(FPath));
  Row('Location', ExtractFileDir(FPath));
  if LSt.IsLink then
    Row('Link to', ReadLinkTarget(FPath));
  if FIsDir then
  begin
    Row('Kind', 'Folder');
    AddLabel('Contents', FEm, Y, LW, True);
    FSizeValue := AddValue('calculating…', FEm + LW, Y, VW);
    Inc(Y, Round(FEm * 1.9));
    FThread := TStatThread.Create(True);
    FThread.Path := FPath;
    FThread.FreeOnTerminate := False;
    FThread.Start;
    FTimer := TTimer.Create(FSheet);
    FTimer.Interval := 250;
    FTimer.OnTimer := @Tick;
  end
  else
  begin
    Mime := MimeTypeForName(ExtractFileName(FPath));
    S := Kind;
    if Mime <> '' then S := S + '  (' + Mime + ')';
    Row('Kind', S);
    Row('Size', FormatSize(St.Size) + '  (' + FormatCount(St.Size) + ' bytes)');
  end;
  Row('Modified', FormatDateTime('yyyy-mm-dd hh:nn:ss', St.MTime));
  Row('Accessed', FormatDateTime('yyyy-mm-dd hh:nn:ss', St.ATime));
  {$IFDEF UNIX}
  Row('Owner', GetUserName(St.Uid) + ' : ' + GetGroupName(St.Gid));
  Row('Permissions', ModeString(St.Mode) + Format('  (%s)', [OctStr(St.Mode and &777, 3)]));
  {$ELSE}
  Row('Attributes', AttrString(St.Attr));
  {$ENDIF}
  if FreeSpaceInfo(FPath, FreeB, TotalB) then
    Row('Drive', FormatSize(FreeB) + ' free of ' + FormatSize(TotalB));
end;

procedure TGeneralTab.Shutdown;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  if FThread <> nil then
  begin
    FThread.Terminate;
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
end;

procedure TGeneralTab.Tick(Sender: TObject);
begin
  if FThread = nil then Exit;
  FSizeValue.Text := Format('%s  —  %s files, %s folders',
    [FormatSize(FThread.Bytes), FormatCount(FThread.Files), FormatCount(FThread.Dirs)]);
  if FThread.Finished then
    FTimer.Enabled := False
  else
    FSizeValue.Text := FSizeValue.Text + '  (counting…)';
end;

class function TGeneralTab.Title: string;
begin
  Result := 'General';
end;

{ ---------- Hashes ---------- }

type
  THashThread = class(TThread)
  protected
    procedure Execute; override;

  public
    DoneBytes: Int64;
    Hasher: TMultiHasher;
    OK: Boolean;
    Path: string;
    procedure Progress(ADone: Int64; var ACancel: Boolean);
    destructor Destroy; override;
  end;

  THashTab = class(TPropTab)
  private
    FBar: TProgressBar;
    FCancel, FCompare: TButton;
    FEdits: array[THashAlgo] of TEdit;
    FStarted: Boolean;
    FStatus: TLabel;
    FThread: THashThread;
    FTimer: TTimer;
    FTotal: Int64;
    procedure CancelClick(Sender: TObject);
    procedure CompareClick(Sender: TObject);
    procedure Start;
    procedure Tick(Sender: TObject);

  public
    class function Applies(const APath: string; AIsDir: Boolean): Boolean; override;
    class function Title: string; override;
    procedure Activated; override;
    procedure Build; override;
    procedure Shutdown; override;
  end;

procedure THashThread.Execute;
begin
  OK := HashFile(Path, [haMD5, haSHA1, haSHA256, haSHA512, haCRC32], Hasher, @Progress);
end;

procedure THashThread.Progress(ADone: Int64; var ACancel: Boolean);
begin
  DoneBytes := ADone;
  ACancel := Terminated;
end;

destructor THashThread.Destroy;
begin
  Hasher.Free;
  inherited Destroy;
end;

procedure THashTab.Activated;
begin
  if not FStarted then Start;
end;

class function THashTab.Applies(const APath: string; AIsDir: Boolean): Boolean;
begin
  Result := not AIsDir;
end;

procedure THashTab.Build;
var
  A: THashAlgo;
  Y, LW, VW: Integer;
begin
  LW := 6 * FEm;
  VW := 44 * FEm;
  Y := FEm;
  for A := Low(THashAlgo) to High(THashAlgo) do
  begin
    AddLabel(HashAlgoNames[A], FEm, Y, LW, True);
    FEdits[A] := TEdit.Create(FSheet);
    FEdits[A].Parent := FSheet;
    FEdits[A].ReadOnly := True;
    FEdits[A].Font.Name := 'Monospace';
    FEdits[A].SetBounds(FEm + LW, Y, VW, Round(FEm * 1.8));
    Inc(Y, Round(FEm * 2.2));
  end;
  FBar := TProgressBar.Create(FSheet);
  FBar.Parent := FSheet;
  FBar.Max := 1000;
  FBar.SetBounds(FEm, Y + FEm div 2, LW + VW - 22 * FEm, Round(FEm * 1.2));
  FCancel := TButton.Create(FSheet);
  FCancel.Parent := FSheet;
  FCancel.Caption := 'Cancel';
  FCancel.OnClick := @CancelClick;
  FCancel.SetBounds(FEm + LW + VW - 21 * FEm, Y, 7 * FEm, Round(FEm * 2));
  FCompare := TButton.Create(FSheet);
  FCompare.Parent := FSheet;
  FCompare.Caption := 'Compare with clipboard';
  FCompare.OnClick := @CompareClick;
  FCompare.Enabled := False;
  FCompare.SetBounds(FEm + LW + VW - 13 * FEm, Y, 13 * FEm, Round(FEm * 2));
  Inc(Y, Round(FEm * 2.6));
  FStatus := AddLabel('', FEm, Y, LW + VW);
  FTimer := TTimer.Create(FSheet);
  FTimer.Enabled := False;
  FTimer.Interval := 150;
  FTimer.OnTimer := @Tick;
end;

procedure THashTab.CancelClick(Sender: TObject);
begin
  if FThread <> nil then FThread.Terminate;
end;

procedure THashTab.CompareClick(Sender: TObject);
var
  Clip: string;
  A: THashAlgo;
  Found: Boolean;
  I: Integer;
begin
  Clip := LowerCase(Trim(Clipboard.AsText));
  // Accept "hash  filename" lines as produced by sha256sum and friends.
  I := Pos(' ', Clip);
  if I > 0 then Clip := Copy(Clip, 1, I - 1);
  Found := False;
  for A := Low(THashAlgo) to High(THashAlgo) do
    if (Clip <> '') and (FEdits[A].Text = Clip) then
    begin
      FEdits[A].Color := TColor($B0F0B0);
      FStatus.Caption := 'Match: the clipboard holds this file''s ' + HashAlgoNames[A] + '.';
      Found := True;
    end
    else
      FEdits[A].Color := clDefault;
  if not Found then
    FStatus.Caption := 'No match: the clipboard does not hold any of these hashes.';
end;

procedure THashTab.Shutdown;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  if FThread <> nil then
  begin
    FThread.Terminate;
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
end;

procedure THashTab.Start;
begin
  FStarted := True;
  FTotal := Max(0, FileSizeOf(FPath));
  FThread := THashThread.Create(True);
  FThread.Path := FPath;
  FThread.FreeOnTerminate := False;
  FThread.Start;
  FStatus.Caption := 'Computing…';
  FTimer.Enabled := True;
end;

procedure THashTab.Tick(Sender: TObject);
var
  A: THashAlgo;
begin
  if FThread = nil then Exit;
  if FTotal > 0 then
    FBar.Position := Round(FThread.DoneBytes * 1000 / FTotal);
  if not FThread.Finished then Exit;
  FTimer.Enabled := False;
  FCancel.Enabled := False;
  if FThread.OK then
  begin
    for A := Low(THashAlgo) to High(THashAlgo) do
      FEdits[A].Text := FThread.Hasher.Digest(A);
    FBar.Position := FBar.Max;
    FStatus.Caption := 'Done. Copy a published checksum, then Compare with clipboard.';
    FCompare.Enabled := True;
  end
  else if FThread.Terminated then
    FStatus.Caption := 'Cancelled.'
  else
    FStatus.Caption := 'Could not read the file.';
end;

class function THashTab.Title: string;
begin
  Result := 'Hashes';
end;

{$IFDEF UNIX}
{ ---------- Permissions ---------- }

type
  TPermTab = class(TPropTab)
  private
    FChecks: array[0..8] of TCheckBox;
    FMode: TMode;
    FOctal: TLabel;
    procedure ApplyClick(Sender: TObject);
    procedure CheckChange(Sender: TObject);
    function CurrentBits: TMode;

  public
    class function Title: string; override;
    procedure Build; override;
  end;

procedure TPermTab.ApplyClick(Sender: TObject);
begin
  if FpChmod(FPath, CurrentBits and &7777) = 0 then
  begin
    FMode := CurrentBits;
    MessageDlg('Permissions changed.', mtInformation, [mbOK], 0);
  end
  else
    MessageDlg('Could not change permissions: ' + SysErrorMessage(fpgeterrno), mtError, [mbOK], 0);
end;

procedure TPermTab.Build;
const
  Who: array[0..2] of string = ('Owner', 'Group', 'Others');
  What: array[0..2] of string = ('Read', 'Write', 'Execute');
var
  St: Stat;
  R, C, Y, X0, CW: Integer;
  Btn: TButton;
  Mine: Boolean;
begin
  FpStat(FPath, St);
  FMode := St.st_mode;
  Mine := St.st_uid = FpGetuid;
  AddLabel('Owner: ' + GetUserName(St.st_uid) + '    Group: ' + GetGroupName(St.st_gid),
    FEm, FEm, 40 * FEm);
  X0 := FEm + 8 * FEm;
  CW := 8 * FEm;
  Y := FEm * 3;
  for C := 0 to 2 do
    AddLabel(What[C], X0 + C * CW, Y, CW, True);
  if FIsDir then
  begin
    AddLabel('(list)', X0, Y + Round(FEm * 1.2), CW);
    AddLabel('(create/delete)', X0 + CW, Y + Round(FEm * 1.2), CW + FEm * 2);
    AddLabel('(enter)', X0 + 2 * CW, Y + Round(FEm * 1.2), CW);
    Inc(Y, Round(FEm * 1.2));
  end;
  Inc(Y, Round(FEm * 2));
  for R := 0 to 2 do
  begin
    AddLabel(Who[R], FEm, Y, 7 * FEm, True);
    for C := 0 to 2 do
    begin
      FChecks[R * 3 + C] := TCheckBox.Create(FSheet);
      FChecks[R * 3 + C].Parent := FSheet;
      FChecks[R * 3 + C].Checked := (FMode and (1 shl (8 - (R * 3 + C)))) <> 0;
      FChecks[R * 3 + C].Enabled := Mine;
      FChecks[R * 3 + C].OnChange := @CheckChange;
      FChecks[R * 3 + C].SetBounds(X0 + C * CW, Y, 2 * FEm, Round(FEm * 1.8));
    end;
    Inc(Y, Round(FEm * 2));
  end;
  FOctal := AddLabel('', FEm, Y + FEm div 2, 30 * FEm);
  CheckChange(nil);
  Btn := TButton.Create(FSheet);
  Btn.Parent := FSheet;
  Btn.Caption := 'Apply';
  Btn.Enabled := Mine;
  Btn.OnClick := @ApplyClick;
  Btn.SetBounds(FEm, Y + FEm * 3, 8 * FEm, Round(FEm * 2));
  if not Mine then
    AddLabel('Only the owner can change permissions.', FEm + 9 * FEm, Y + FEm * 3, 30 * FEm);
end;

procedure TPermTab.CheckChange(Sender: TObject);
begin
  FOctal.Caption := 'Mode: ' + ModeString(CurrentBits) + '   (' + OctStr(CurrentBits and &777, 3) + ')';
end;

function TPermTab.CurrentBits: TMode;
var
  I: Integer;
begin
  Result := FMode and not TMode(&777);
  for I := 0 to 8 do
    if FChecks[I].Checked then Result := Result or (1 shl (8 - I));
end;

class function TPermTab.Title: string;
begin
  Result := 'Permissions';
end;

{ ---------- Sharing (Samba usershares) ---------- }

type
  TShareTab = class(TPropTab)
  private
    FExisting: string;
    FName, FComment: TEdit;
    FShareBtn, FUnshareBtn: TButton;
    FStatus: TLabel;
    FWritable, FGuest: TCheckBox;
    procedure LoadExisting;
    function Prerequisites(out AWhy: string): Boolean;
    procedure ShareClick(Sender: TObject);
    procedure UnshareClick(Sender: TObject);

  public
    class function Applies(const APath: string; AIsDir: Boolean): Boolean; override;
    class function Title: string; override;
    procedure Build; override;
  end;

class function TShareTab.Applies(const APath: string; AIsDir: Boolean): Boolean;
begin
  Result := AIsDir;
end;

procedure TShareTab.Build;
var
  Y, LW: Integer;
  Why: string;
begin
  LW := 9 * FEm;
  Y := FEm;
  AddLabel('Share name', FEm, Y, LW, True);
  FName := TEdit.Create(FSheet);
  FName.Parent := FSheet;
  FName.Text := ExtractFileName(FPath);
  FName.SetBounds(FEm + LW, Y, 24 * FEm, Round(FEm * 1.8));
  Inc(Y, Round(FEm * 2.3));
  AddLabel('Comment', FEm, Y, LW, True);
  FComment := TEdit.Create(FSheet);
  FComment.Parent := FSheet;
  FComment.SetBounds(FEm + LW, Y, 24 * FEm, Round(FEm * 1.8));
  Inc(Y, Round(FEm * 2.3));
  FWritable := TCheckBox.Create(FSheet);
  FWritable.Parent := FSheet;
  FWritable.Caption := 'Allow others to create and delete files';
  FWritable.SetBounds(FEm + LW, Y, 30 * FEm, Round(FEm * 1.8));
  Inc(Y, Round(FEm * 2));
  FGuest := TCheckBox.Create(FSheet);
  FGuest.Parent := FSheet;
  FGuest.Caption := 'Guest access (no account needed)';
  FGuest.SetBounds(FEm + LW, Y, 30 * FEm, Round(FEm * 1.8));
  Inc(Y, Round(FEm * 2.6));
  FShareBtn := TButton.Create(FSheet);
  FShareBtn.Parent := FSheet;
  FShareBtn.Caption := 'Share / Update';
  FShareBtn.OnClick := @ShareClick;
  FShareBtn.SetBounds(FEm + LW, Y, 10 * FEm, Round(FEm * 2));
  FUnshareBtn := TButton.Create(FSheet);
  FUnshareBtn.Parent := FSheet;
  FUnshareBtn.Caption := 'Stop sharing';
  FUnshareBtn.OnClick := @UnshareClick;
  FUnshareBtn.SetBounds(FEm + LW + 11 * FEm, Y, 10 * FEm, Round(FEm * 2));
  Inc(Y, Round(FEm * 2.8));
  FStatus := AddLabel('', FEm, Y, 45 * FEm);
  FStatus.WordWrap := True;
  FStatus.Height := FEm * 4;
  if not Prerequisites(Why) then
  begin
    FStatus.Caption := Why;
    FShareBtn.Enabled := False;
    FUnshareBtn.Enabled := False;
    FName.Enabled := False;
    FComment.Enabled := False;
    FWritable.Enabled := False;
    FGuest.Enabled := False;
  end
  else
  begin
    FStatus.Caption := 'This folder is not shared.';
    LoadExisting;
  end;
end;

procedure TShareTab.LoadExisting;
var
  Output, Line, Section: string;
  Lines: TStringList;
  I: Integer;
  Match: Boolean;
begin
  FExisting := '';
  if FindExe('net') = '' then Exit;
  if RunCapture('net', ['usershare', 'info'], Output) <> 0 then Exit;
  Lines := TStringList.Create;
  try
    Lines.Text := Output;
    Section := '';
    Match := False;
    for I := 0 to Lines.Count - 1 do
    begin
      Line := Trim(Lines[I]);
      if (Line <> '') and (Line[1] = '[') then
      begin
        if Match then Break;
        Section := Copy(Line, 2, Length(Line) - 2);
      end
      else if Copy(Line, 1, 5) = 'path=' then
        Match := NormalizeDir(Copy(Line, 6, MaxInt)) = NormalizeDir(FPath)
      else if Match and (Copy(Line, 1, 8) = 'comment=') then
        FComment.Text := Copy(Line, 9, MaxInt)
      else if Match and (Copy(Line, 1, 14) = 'usershare_acl=') then
        FWritable.Checked := Pos(':F', Line) > 0
      else if Match and (Copy(Line, 1, 9) = 'guest_ok=') then
        FGuest.Checked := Copy(Line, 10, 1) = 'y';
      if Match and (FExisting = '') then FExisting := Section;
    end;
  finally
    Lines.Free;
  end;
  if FExisting <> '' then
  begin
    FName.Text := FExisting;
    FStatus.Caption := 'This folder is shared as "' + FExisting + '".';
  end;
end;

function TShareTab.Prerequisites(out AWhy: string): Boolean;
var
  Groups: string;
begin
  AWhy := '';
  if FindExe('net') = '' then
  begin
    AWhy := 'Samba is not installed. Install it with: sudo apt install samba';
    Exit(False);
  end;
  RunCapture('id', ['-nG'], Groups);
  if Pos(' sambashare ', ' ' + Trim(Groups) + ' ') = 0 then
  begin
    AWhy := 'You are not in the "sambashare" group. Run: sudo usermod -aG sambashare $USER' +
      ', then log out and back in.';
    Exit(False);
  end;
  Result := True;
end;

procedure TShareTab.ShareClick(Sender: TObject);
var
  Output, Acl, Guest: string;
begin
  if Trim(FName.Text) = '' then Exit;
  if FWritable.Checked then Acl := 'Everyone:F' else Acl := 'Everyone:R';
  if FGuest.Checked then Guest := 'guest_ok=y' else Guest := 'guest_ok=n';
  if (FExisting <> '') and (FExisting <> Trim(FName.Text)) then
    RunCapture('net', ['usershare', 'delete', FExisting], Output);
  if RunCapture('net', ['usershare', 'add', Trim(FName.Text), FPath, FComment.Text, Acl, Guest],
       Output) = 0 then
  begin
    FExisting := Trim(FName.Text);
    FStatus.Caption := 'Shared as "' + FExisting + '".';
  end
  else
    FStatus.Caption := 'Sharing failed: ' + Trim(Output);
end;

class function TShareTab.Title: string;
begin
  Result := 'Sharing';
end;

procedure TShareTab.UnshareClick(Sender: TObject);
var
  Output: string;
begin
  if FExisting = '' then
  begin
    FStatus.Caption := 'This folder is not shared.';
    Exit;
  end;
  if RunCapture('net', ['usershare', 'delete', FExisting], Output) = 0 then
  begin
    FStatus.Caption := 'No longer shared.';
    FExisting := '';
  end
  else
    FStatus.Caption := 'Could not stop sharing: ' + Trim(Output);
end;

{$ELSE}
{ ---------- Attributes (Windows) ---------- }

type
  TAttrTab = class(TPropTab)
  private
    FAttr: LongWord;
    FChecks: array[0..2] of TCheckBox;
    procedure ApplyClick(Sender: TObject);
  public
    class function Title: string; override;
    procedure Build; override;
  end;

const
  AttrBits: array[0..2] of LongWord = ($1, $2, $20);   // read-only, hidden, archive
  AttrNames: array[0..2] of string = ('Read-only', 'Hidden', 'Ready for archiving');

procedure TAttrTab.ApplyClick(Sender: TObject);
var
  Info: TFileInfo;
  I: Integer;
begin
  Info := Default(TFileInfo);
  Info.Attr := FAttr;
  for I := 0 to High(AttrBits) do
    if FChecks[I].Checked then
      Info.Attr := Info.Attr or AttrBits[I]
    else
      Info.Attr := Info.Attr and not AttrBits[I];
  if ApplyModeAndAttrs(FPath, Info) then
  begin
    FAttr := Info.Attr;
    MessageDlg('Attributes changed.', mtInformation, [mbOK], 0);
  end
  else
    MessageDlg('Could not change attributes: ' + LastErrorText, mtError, [mbOK], 0);
end;

procedure TAttrTab.Build;
var
  Info: TFileInfo;
  I, Y: Integer;
  Btn: TButton;
begin
  LInfo(FPath, Info, False);
  FAttr := Info.Attr;
  Y := FEm;
  for I := 0 to High(AttrBits) do
  begin
    FChecks[I] := TCheckBox.Create(FSheet);
    FChecks[I].Parent := FSheet;
    FChecks[I].Caption := AttrNames[I];
    FChecks[I].Checked := FAttr and AttrBits[I] <> 0;
    FChecks[I].SetBounds(FEm, Y, 30 * FEm, Round(FEm * 1.8));
    Inc(Y, Round(FEm * 2.2));
  end;
  if FIsDir then
    AddLabel('These apply to the folder itself, not to what it holds.', FEm, Y, 40 * FEm);
  Btn := TButton.Create(FSheet);
  Btn.Parent := FSheet;
  Btn.Caption := 'Apply';
  Btn.OnClick := @ApplyClick;
  Btn.SetBounds(FEm, Y + FEm * 2, 8 * FEm, Round(FEm * 2));
end;

class function TAttrTab.Title: string;
begin
  Result := 'Attributes';
end;
{$ENDIF}

{ ---------- dialog ---------- }

type
  TPropForm = class(TForm)
  public
    Pages: TPageControl;
    Tabs: TList;
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure PageChange(Sender: TObject);
  end;

procedure TPropForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
var
  I: Integer;
begin
  for I := 0 to Tabs.Count - 1 do
    TPropTab(Tabs[I]).Shutdown;
end;

procedure TPropForm.PageChange(Sender: TObject);
begin
  if Pages.ActivePageIndex >= 0 then
    TPropTab(Tabs[Pages.ActivePageIndex]).Activated;
end;

procedure ShowProperties(const APath: string);
var
  F: TPropForm;
  Em, I: Integer;
  IsDir: Boolean;
  Cls: TPropTabClass;
  Sheet: TTabSheet;
  Tab: TPropTab;
  St: TFileInfo;
  CloseBtn: TButton;
begin
  IsDir := FileInfo(APath, St) and St.IsDir;
  F := TPropForm.CreateNew(Application);
  F.Tabs := TList.Create;
  try
    F.Caption := ExtractFileName(APath) + ' — Properties';
    F.BorderStyle := bsDialog;
    F.Position := poOwnerFormCenter;
    Em := DialogEm(F);
    F.ClientWidth := 56 * Em;
    F.ClientHeight := 30 * Em;
    F.Pages := TPageControl.Create(F);
    F.Pages.Parent := F;
    F.Pages.SetBounds(Em div 2, Em div 2, F.ClientWidth - Em, F.ClientHeight - Em * 4);
    for I := 0 to TabClasses.Count - 1 do
    begin
      Cls := TPropTabClass(TabClasses[I]);
      if not Cls.Applies(APath, IsDir) then Continue;
      Sheet := F.Pages.AddTabSheet;
      Sheet.Caption := Cls.Title;
      Tab := Cls.Create(APath, IsDir, Sheet, Em);
      F.Tabs.Add(Tab);
      Tab.Build;
    end;
    F.Pages.OnChange := @F.PageChange;
    F.OnClose := @F.FormClose;
    CloseBtn := TButton.Create(F);
    CloseBtn.Parent := F;
    CloseBtn.Caption := 'Close';
    CloseBtn.ModalResult := mrClose;
    CloseBtn.Cancel := True;
    CloseBtn.Default := True;
    CloseBtn.SetBounds(F.ClientWidth - 9 * Em, F.ClientHeight - Round(Em * 2.9), 8 * Em, Em * 2);
    if F.Tabs.Count > 0 then
    begin
      F.Pages.ActivePageIndex := 0;
      TPropTab(F.Tabs[0]).Activated;
    end;
    F.ShowModal;
  finally
    for I := 0 to F.Tabs.Count - 1 do
    begin
      TPropTab(F.Tabs[I]).Shutdown;
      TPropTab(F.Tabs[I]).Free;
    end;
    F.Tabs.Free;
    F.Free;
  end;
end;

initialization
  RegisterPropTab(TGeneralTab);
  RegisterPropTab(THashTab);
  {$IFDEF UNIX}
  RegisterPropTab(TPermTab);
  RegisterPropTab(TShareTab);
  {$ELSE}
  RegisterPropTab(TAttrTab);
  {$ENDIF}
finalization
  TabClasses.Free;
end.
