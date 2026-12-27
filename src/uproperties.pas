unit uProperties;

{ The Properties dialog. Each tab is a registered class, so new tabs plug in
  without touching the dialog: the fix for Nautilus losing its Digests and
  Sharing tabs. Built-in tabs: General, Hashes, Permissions, Open With, Sharing. }

{$mode objfpc}{$H+}
{$codepage utf8}
// Literals such as ' — ' are UTF-8: without the directive above they were
// re-encoded as Latin-1 when joined to a file name (the title-bar mojibake).
// The joins now pass through UnicodeString; that round trip is lossless.
{$WARN 4104 OFF}{$WARN 4105 OFF}

interface

uses
  LCLType, Classes, SysUtils, Math, Forms, Controls, StdCtrls,
  ExtCtrls, ComCtrls, Graphics,
  Clipbrd, Dialogs, Buttons, LazUTF8, {$IFDEF UNIX}BaseUnix,
  users,{$ENDIF} uOwned, uUtils, uPlatform, uHash, uFileItems, uDialogs;

type
  TPropTab = class
  protected
    FEm: Integer;
    FIsDir: Boolean;
    FPath: String;
    FSheet: TTabSheet;
    function AddLabel(const S: String; X, Y, W: Integer;
      ABold: Boolean = False): TLabel;
    function AddValue(const S: String; X, Y, W: Integer): TEdit;

  public
    class function Applies(const APath: String; AIsDir: Boolean): Boolean;
      virtual;
    class function Title: String; virtual; abstract;
    constructor Create(const APath: String; AIsDir: Boolean;
      ASheet: TTabSheet; AEm: Integer); virtual;
    procedure Activated; virtual;     // tab became visible
    procedure Build; virtual; abstract;
    procedure Shutdown; virtual;      // dialog closing: stop any work
  end;

  TPropTabClass = class of TPropTab;

procedure RegisterPropTab(AClass: TPropTabClass);
{ ATab, if given, is the title of the tab to open on (e.g. 'Open With'). }
procedure ShowProperties(const APath: String; const ATab: String = '');

implementation

{$IFDEF UNIX}
uses
  uOpenWith;    // Open With and Allow launching

{$ENDIF}

var
  TabClasses: TList = nil;

procedure RegisterPropTab(AClass: TPropTabClass);
begin
  if TabClasses = nil then TabClasses := TList.Create;
  TabClasses.Add(Pointer(AClass));
end;

{ ---------- TPropTab ---------- }

constructor TPropTab.Create(const APath: String; AIsDir: Boolean;
  ASheet: TTabSheet; AEm: Integer);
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

function TPropTab.AddLabel(const S: String; X, Y, W: Integer;
  ABold: Boolean): TLabel;
begin
  Result := TLabel.Create(FSheet);
  Result.Parent := FSheet;
  Result.AutoSize := False;
  Result.Caption := S;
  Result.Layout := tlCenter;
  if ABold then Result.Font.Style := [fsBold];
  Result.SetBounds(X, Y, W, Round(FEm * 1.8));
end;

function TPropTab.AddValue(const S: String; X, Y, W: Integer): TEdit;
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

class function TPropTab.Applies(const APath: String; AIsDir: Boolean): Boolean;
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
    Bytes: int64;
    Files, Dirs: int64;
    Path: String;
    procedure Walk(const P: String);
  end;

  TGeneralTab = class(TPropTab)
  private
    FSizeValue: TEdit;
    FThread: TStatThread;
    FTimer: TTimer;
    procedure Tick(Sender: TObject);
  public
    class function Title: String; override;
    procedure Build; override;
    procedure Shutdown; override;
  end;

procedure TStatThread.Execute;
begin
  Walk(Path);
end;

procedure TStatThread.Walk(const P: String);
var
  Entries: TDirEntries;
  Err: String;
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

function ModeString(M: longword): String;
const
  Flags: array[0..8] of char = ('r', 'w', 'x', 'r', 'w', 'x', 'r', 'w', 'x');
var
  I: Integer;
begin
  Result := '';
  for I := 0 to 8 do if (M and (1 shl (8 - I))) <> 0 then
      Result := Result + Flags[I] else Result := Result + '-';
end;

{ The attributes Windows shows, in words. }
function AttrString(A: longword): String;
const
  Names: array[0..4] of String =
    ('Read-only', 'Hidden', 'System', 'Archive', 'Compressed');
  Bits: array[0..4] of longword = ($1, $2, $4, $20, $800);
var
  I: Integer;
begin
  Result := '';
  for I := Low(Bits) to High(Bits) do if A and Bits[I] <> 0 then
    begin
      if Result <> '' then Result := Result + ', ';
      Result := Result + Names[I];
    end;
  if Result = '' then Result := '(none)';
end;

procedure TGeneralTab.Build;
var
  St, LSt: TFileInfo;
  Born: TDateTime;
  Y, LW, VW: Integer;
  FreeB, TotalB: int64;
  Mime, Kind, S: String;
  Item: TFileItem;
  ItemOwner: specialize TOwned<TFileItem>;

  procedure Row(const ALabel, AValue: String);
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
  Item := ItemOwner.Own(TFileItem.Create);
  Item.Name := ExtractFileName(FPath);
  Item.IsDir := FIsDir;
  Item.Ext := ExtOf(Item.Name);
  ResolveKind(Item);
  Kind := Item.Kind;
  Row('Name', PathDisplayName(FPath));
  Row('Location', ExtractFileDir(FPath));
  if LSt.IsLink then Row('Link to', ReadLinkTarget(FPath));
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
    Row('Size', FormatSize(St.Size) + '  (' + FormatCount(St.Size) +
      ' bytes)');
  end;
  if CreatedTime(FPath, Born) then
    Row('Created', FormatDateTime('yyyy-mm-dd hh:nn:ss', Born))
  else
    Row('Created', 'not recorded');
  Row('Modified', FormatDateTime('yyyy-mm-dd hh:nn:ss', St.MTime));
  Row('Accessed', FormatDateTime('yyyy-mm-dd hh:nn:ss', St.ATime));
  {$IFDEF UNIX}
  Row('Owner', GetUserName(St.Uid) + ' : ' + GetGroupName(St.Gid));
  Row('Permissions', ModeString(St.Mode) + Format('  (%s)',
    [OctStr(St.Mode and &777, 3)]));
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
    [FormatSize(FThread.Bytes), FormatCount(FThread.Files),
    FormatCount(FThread.Dirs)]);
  if FThread.Finished then FTimer.Enabled := False
  else
    FSizeValue.Text := FSizeValue.Text + '  (counting…)';
end;

class function TGeneralTab.Title: String;
begin
  Result := 'General';
end;

{ ---------- Drive ---------- }

type
  { For the root of a drive or mounted volume: what it is and how full. }
  TDriveTab = class(TPropTab)
  public
    class function Applies(const APath: String; AIsDir: Boolean): Boolean;
      override;
    class function Title: String; override;
    procedure Build; override;
  end;

class function TDriveTab.Applies(const APath: String;
  AIsDir: Boolean): Boolean;
begin
  Result := AIsDir and IsVolumeRoot(APath);
end;

class function TDriveTab.Title: String;
begin
  Result := 'Drive';
end;

procedure TDriveTab.Build;
var
  Y, LW, VW: Integer;
  FreeB, TotalB, UsedB: int64;
  Device, FsType, VolLabel: String;
  Bar: TProgressBar;

  procedure Row(const ALabel, AValue: String);
  begin
    AddLabel(ALabel, FEm, Y, LW, True);
    AddValue(AValue, FEm + LW, Y, VW);
    Inc(Y, Round(FEm * 1.9));
  end;

  function Bytes(N: int64): String;
  begin
    Result := FormatSize(N) + '  (' + FormatCount(N) + ' bytes)';
  end;

begin
  LW := 9 * FEm;
  VW := FSheet.ClientWidth - LW - 2 * FEm;
  if VW < 20 * FEm then VW := 30 * FEm;
  Y := FEm;
  VolumeDetails(FPath, Device, FsType, VolLabel);
  {$IFDEF WINDOWS}
  Row('Drive', ExcludeTrailingPathDelimiter(FPath));
  {$ELSE}
  Row('Mounted at', FPath);
  if Device <> '' then Row('Device', Device);
  {$ENDIF}
  if VolLabel = '' then VolLabel := '(none)';
  Row('Label', VolLabel);
  if FsType <> '' then Row('File system', FsType);
  if not DiskSpace(FPath, FreeB, TotalB) or (TotalB <= 0) then
  begin
    Row('Capacity', 'unknown');
    Exit;
  end;
  UsedB := Max(0, TotalB - FreeB);
  Inc(Y, FEm div 2);
  Row('Capacity', Bytes(TotalB));
  Row('Used', Bytes(UsedB) + Format('  — %d%%',
    [Round(UsedB * 100 / TotalB)]));
  Row('Free', Bytes(FreeB));
  Inc(Y, FEm div 2);
  Bar := TProgressBar.Create(FSheet);
  Bar.Parent := FSheet;
  Bar.Min := 0;
  Bar.Max := 1000;
  Bar.Position := Round(UsedB * 1000 / TotalB);
  Bar.SetBounds(FEm, Y, LW + VW, Round(FEm * 1.2));
end;

{ ---------- Hashes ---------- }

type
  THashThread = class(TThread)
  protected
    procedure Execute; override;

  public
    DoneBytes: int64;
    Hasher: TMultiHasher;
    OK: Boolean;
    Path: String;
    procedure Progress(ADone: int64; var ACancel: Boolean);
    destructor Destroy; override;
  end;

  THashTab = class(TPropTab)
  private
    FBar: TProgressBar;
    FCancel, FCompare: TButton;
    FEdits: array[THashAlgo] of TEdit;
    FInput: TEdit;
    FReady, FStarted: Boolean;
    FStatus: TLabel;
    FThread: THashThread;
    FTimer: TTimer;
    FTotal: int64;
    procedure CancelClick(Sender: TObject);
    procedure CompareClick(Sender: TObject);
    procedure InputChange(Sender: TObject);
    procedure RunCompare;
    procedure Start;
    procedure Tick(Sender: TObject);

  public
    class function Applies(const APath: String; AIsDir: Boolean): Boolean;
      override;
    class function Title: String; override;
    procedure Activated; override;
    procedure Build; override;
    procedure Shutdown; override;
  end;

procedure THashThread.Execute;
begin
  OK := HashFile(Path, [haMD5, haSHA1, haSHA256, haSHA512, haCRC32],
    Hasher, @Progress);
end;

procedure THashThread.Progress(ADone: int64; var ACancel: Boolean);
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

class function THashTab.Applies(const APath: String; AIsDir: Boolean): Boolean;
begin
  Result := not AIsDir;
end;

procedure THashTab.Build;
var
  A: THashAlgo;
  Y, LW, VW, BL: Integer;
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
  AddLabel('Check', FEm, Y, LW, True);
  FInput := TEdit.Create(FSheet);
  FInput.Parent := FSheet;
  FInput.Font.Name := 'Monospace';
  FInput.TextHint := 'Paste a published checksum here';
  FInput.OnChange := @InputChange;
  FInput.SetBounds(FEm + LW, Y, VW, Round(FEm * 1.8));
  Inc(Y, Round(FEm * 2.4));
  FBar := TProgressBar.Create(FSheet);
  FBar.Parent := FSheet;
  FBar.Max := 1000;
  FBar.SetBounds(FEm, Y + FEm div 2, LW + VW - 22 * FEm, Round(FEm * 1.2));
  FCancel := TButton.Create(FSheet);
  FCancel.Parent := FSheet;
  FCancel.Caption := 'Cancel';
  FCancel.OnClick := @CancelClick;
  // placed with Compare below
  FCompare := TButton.Create(FSheet);
  FCompare.Parent := FSheet;
  FCompare.Caption := 'Compare with clipboard';
  FCompare.OnClick := @CompareClick;
  FCompare.Enabled := False;
  PlaceButtonsRight([FCancel, FCompare], FEm + LW + VW, Y, 7 * FEm, FEm, BL);
  FBar.Width := Max(4 * FEm, BL - 2 * FEm);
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
begin
  // Line breaks become spaces so a whole SHA256SUMS file fits the one-line
  // field; setting the text runs the comparison through InputChange.
  FInput.Text := Trim(StringReplace(StringReplace(Clipboard.AsText,
    #13, ' ', [rfReplaceAll]), #10, ' ', [rfReplaceAll]));
  RunCompare;
end;

procedure THashTab.InputChange(Sender: TObject);
begin
  RunCompare;
end;

{ Every hexadecimal word in the text is a candidate, so all the usual checksum
  formats work without being told which one: a bare hash, GNU "hash  file" or
  "hash *file" with spaces or tabs, BSD "SHA256 (file) = hash", and a whole
  SUMS file with one line per file. }
procedure THashTab.RunCompare;
const
  Seps = [' ', #9, #10, #13, '=', '(', ')', '*', ',', ';', ':'];
var
  Text, Tok: String;
  A, Hit: THashAlgo;
  Found: Boolean;
  I, J: Integer;
begin
  if not FReady then Exit;
  Text := LowerCase(FInput.Text);
  Found := False;
  Hit := Low(THashAlgo);
  I := 1;
  while (I <= Length(Text)) and not Found do
  begin
    while (I <= Length(Text)) and (Text[I] in Seps) do Inc(I);
    J := I;
    while (J <= Length(Text)) and not (Text[J] in Seps) do Inc(J);
    Tok := Copy(Text, I, J - I);
    I := J;
    if Tok = '' then Continue;
    for A := Low(THashAlgo) to High(THashAlgo) do if Tok = FEdits[A].Text then
      begin
        Hit := A;
        Found := True;
        Break;
      end;
  end;
  for A := Low(THashAlgo) to High(THashAlgo) do if Found and (A = Hit) then
      FEdits[A].Color := TColor($B0F0B0)
    else
      FEdits[A].Color := clDefault;
  if Trim(Text) = '' then
  begin
    FInput.Color := clDefault;
    FStatus.Caption :=
      'Done. Paste a published checksum into Check, or use Compare with clipboard.';
  end
  else if Found then
  begin
    FInput.Color := TColor($B0F0B0);
    FStatus.Caption := 'Match: this is the file''s ' +
      HashAlgoNames[Hit] + '.';
  end
  else
  begin
    FInput.Color := TColor($B0B0F0);
    FStatus.Caption := 'No match: none of these hashes appears in the text.';
  end;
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
  if FTotal > 0 then FBar.Position := Round(FThread.DoneBytes * 1000 / FTotal);
  if not FThread.Finished then Exit;
  FTimer.Enabled := False;
  FCancel.Enabled := False;
  if FThread.OK then
  begin
    for A := Low(THashAlgo) to High(THashAlgo) do
      FEdits[A].Text := FThread.Hasher.Digest(A);
    FBar.Position := FBar.Max;
    FCompare.Enabled := True;
    FReady := True;
    RunCompare;  // sets the status, and checks anything pasted while hashing
  end
  else if FThread.Terminated then FStatus.Caption := 'Cancelled.'
  else
    FStatus.Caption := 'Could not read the file.';
end;

class function THashTab.Title: String;
begin
  Result := 'Hashes';
end;

{$IFDEF UNIX}
{ ---------- Permissions ---------- }

type
  TPermTab = class(TPropTab)
  private
    FChecks: array[0..8] of TCheckBox;
    FLaunch: TCheckBox;
    FMode: TMode;
    FOctal: TLabel;
    FSyncing: Boolean;
    procedure ApplyClick(Sender: TObject);
    procedure CheckChange(Sender: TObject);
    function CurrentBits: TMode;
    procedure LaunchChange(Sender: TObject);

  public
    class function Title: String; override;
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
    MessageDlg('Could not change permissions: ' +
      SysErrorMessage(fpgeterrno), mtError, [mbOK], 0);
end;

procedure TPermTab.Build;
const
  Who: array[0..2] of String = ('Owner', 'Group', 'Others');
  What: array[0..2] of String = ('Read', 'Write', 'Execute');
var
  St: Stat;
  R, C, Y, X0, CW: Integer;
  Btn: TButton;
  Mine: Boolean;
begin
  // A broken link, or a file that has just been deleted.
  if FpStat(FPath, St) <> 0 then
  begin
    AddLabel('Permissions could not be read: ' + SysErrorMessage(fpgeterrno),
      FEm, FEm, 50 * FEm);
    Exit;
  end;
  FMode := St.st_mode;
  Mine := St.st_uid = FpGetuid;
  AddLabel('Owner: ' + GetUserName(St.st_uid) + '    Group: ' +
    GetGroupName(St.st_gid),
    FEm, FEm, 40 * FEm);
  X0 := FEm + 8 * FEm;
  CW := 8 * FEm;
  Y := FEm * 3;
  for C := 0 to 2 do AddLabel(What[C], X0 + C * CW, Y, CW, True);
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
  if not FIsDir then
  begin
    // Applies at once: Execute wherever Read is allowed, or no Execute at all.
    FLaunch := TCheckBox.Create(FSheet);
    FLaunch.Parent := FSheet;
    FLaunch.Caption := 'Allow launching this file as a program';
    FLaunch.Enabled := Mine;
    FLaunch.OnChange := @LaunchChange;
    FLaunch.SetBounds(FEm, Y + FEm div 2, 36 * FEm, Round(FEm * 1.8));
    Inc(Y, Round(FEm * 2.4));
  end;
  FOctal := AddLabel('', FEm, Y + FEm div 2, 30 * FEm);
  CheckChange(nil);
  Btn := TButton.Create(FSheet);
  Btn.Parent := FSheet;
  Btn.Caption := 'Apply';
  Btn.Enabled := Mine;
  Btn.OnClick := @ApplyClick;
  SizeButton(Btn, FEm, Y + FEm * 3, 8 * FEm, FEm);
  if not Mine then AddLabel('Only the owner can change permissions.',
      Btn.Left + Btn.Width + FEm,
      Y + FEm * 3, 30 * FEm);
end;

procedure TPermTab.LaunchChange(Sender: TObject);
var
  Bits: TMode;
  I: Integer;
begin
  if FSyncing then Exit;
  // Saved at once, as in Nautilus. Only the Execute column changes on screen,
  // so other ticks not yet applied stay pending for Apply.
  Bits := LaunchModeBits(FMode, FLaunch.Checked);
  FSyncing := True;
  try
    if FpChmod(FPath, Bits and &7777) <> 0 then
    begin
      FLaunch.Checked := not FLaunch.Checked;
      MessageDlg('Could not change permissions: ' +
        SysErrorMessage(fpgeterrno), mtError, [mbOK], 0);
      Exit;
    end;
    FMode := Bits;
    for I := 0 to 2 do FChecks[I * 3 + 2].Checked :=
        (Bits and (1 shl (6 - I * 3))) <> 0;
  finally
    FSyncing := False;
  end;
  CheckChange(nil);
end;

procedure TPermTab.CheckChange(Sender: TObject);
begin
  if (FLaunch <> nil) and not FSyncing then
  begin
    FSyncing := True;
    try
      FLaunch.Checked := FChecks[2].Checked;  // owner Execute
    finally
      FSyncing := False;
    end;
  end;
  FOctal.Caption := 'Mode: ' + ModeString(CurrentBits) + '   (' +
    OctStr(CurrentBits and &777, 3) + ')';
end;

function TPermTab.CurrentBits: TMode;
var
  I: Integer;
begin
  Result := FMode and not TMode(&777);
  for I := 0 to 8 do if FChecks[I].Checked then
      Result := Result or (1 shl (8 - I));
end;

class function TPermTab.Title: String;
begin
  Result := 'Permissions';
end;

{ ---------- Open With ---------- }

{ Lists the apps of ListOpenWithApps. Set as default writes the user's
  mimeapps.list through xdg-mime; Add and Remove write its Added and Removed
  Associations, which every GIO program (Nautilus, xdg-open) reads too. }

type
  TOpenWithTab = class(TPropTab)
  private
    FApps: TListBox;
    FDefault: String;          // desktop id of the default app
    FDefaultLabel: TLabel;
    FFilled: Boolean;
    FIds, FFiles: TStringList; // parallel to FApps.Items
    FMime: String;
    FOpenBtn, FDefaultBtn, FAddBtn, FRemoveBtn: TButton;
    FStatus: TLabel;
    procedure AddClick(Sender: TObject);
    procedure DefaultClick(Sender: TObject);
    procedure Fill;
    procedure OpenClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure SelChange(Sender: TObject; User: Boolean);

  public
    class function Applies(const APath: String; AIsDir: Boolean): Boolean;
      override;
    class function Title: String; override;
    procedure Activated; override;
    procedure Build; override;
    destructor Destroy; override;
  end;

class function TOpenWithTab.Applies(const APath: String;
  AIsDir: Boolean): Boolean;
begin
  Result := not AIsDir;
end;

class function TOpenWithTab.Title: String;
begin
  Result := 'Open With';
end;

destructor TOpenWithTab.Destroy;
begin
  FIds.Free;
  FFiles.Free;
  inherited Destroy;
end;

procedure TOpenWithTab.Activated;
begin
  if not FFilled then Fill;
end;

procedure TOpenWithTab.Build;
var
  W: Integer;
begin
  FIds := TStringList.Create;
  FFiles := TStringList.Create;
  W := 50 * FEm;
  FDefaultLabel := AddLabel('', FEm, FEm, W);
  FApps := TListBox.Create(FSheet);
  FApps.Parent := FSheet;
  FApps.OnSelectionChange := @SelChange;
  FApps.OnDblClick := @OpenClick;
  FApps.SetBounds(FEm, Round(FEm * 3.2), W, 14 * FEm);
  FOpenBtn := TButton.Create(FSheet);
  FOpenBtn.Parent := FSheet;
  FOpenBtn.Caption := 'Open';
  FOpenBtn.Enabled := False;
  FOpenBtn.OnClick := @OpenClick;
  SizeButton(FOpenBtn, FEm, Round(FEm * 17.8), 8 * FEm, FEm);
  FDefaultBtn := TButton.Create(FSheet);
  FDefaultBtn.Parent := FSheet;
  FDefaultBtn.Caption := 'Set as default';
  FDefaultBtn.Enabled := False;
  FDefaultBtn.OnClick := @DefaultClick;
  SizeButton(FDefaultBtn, FOpenBtn.Left + FOpenBtn.Width + FEm,
    FOpenBtn.Top, 12 * FEm, FEm);
  // Add and Remove at the list's right edge, on the same row.
  FAddBtn := TButton.Create(FSheet);
  FAddBtn.Parent := FSheet;
  FAddBtn.Caption := 'Add application…';
  FAddBtn.OnClick := @AddClick;
  FRemoveBtn := TButton.Create(FSheet);
  FRemoveBtn.Parent := FSheet;
  FRemoveBtn.Caption := 'Remove from list';
  FRemoveBtn.Enabled := False;
  FRemoveBtn.OnClick := @RemoveClick;
  SizeButton(FRemoveBtn, 0, FOpenBtn.Top, 8 * FEm, FEm);
  FRemoveBtn.Left := FEm + W - FRemoveBtn.Width;
  SizeButton(FAddBtn, 0, FOpenBtn.Top, 8 * FEm, FEm);
  FAddBtn.Left := FRemoveBtn.Left - FEm - FAddBtn.Width;
  FStatus := AddLabel('', FEm, FOpenBtn.Top + FOpenBtn.Height + FEm div 2, W);
end;

procedure TOpenWithTab.Fill;
var
  Names: TStringList;
  NamesOwner: specialize TOwned<TStringList>;
  Keep: String;
  I: Integer;
begin
  FFilled := True;
  Keep := '';
  if FApps.ItemIndex >= 0 then Keep := FIds[FApps.ItemIndex];
  FApps.Items.Clear;
  Names := NamesOwner.Own(TStringList.Create);
  ListOpenWithApps(FPath, FMime, FDefault, FIds, FFiles, Names);
  for I := 0 to Names.Count - 1 do if FIds[I] = FDefault then
      FApps.Items.Add(Names[I] + '   (default)')
    else
      FApps.Items.Add(Names[I]);
  if FMime = '' then FDefaultLabel.Caption :=
      'The type of this file is unknown.'
  else if FDefault <> '' then FDefaultLabel.Caption :=
      'Type: ' + FMime + '     Default: ' +
      DesktopName(FindDesktopFile(FDefault), FDefault)
  else
    FDefaultLabel.Caption := 'Type: ' + FMime + '     No default application';
  if FApps.Items.Count = 0 then
    FStatus.Caption := 'No installed application says it opens this type.'
  else
    FStatus.Caption := 'Double-click an application to open the file with it.';
  if Keep <> '' then FApps.ItemIndex := FIds.IndexOf(Keep);
  SelChange(nil, False);
end;

procedure TOpenWithTab.SelChange(Sender: TObject; User: Boolean);
var
  Sel: Boolean;
begin
  Sel := FApps.ItemIndex >= 0;
  FOpenBtn.Enabled := Sel;
  FDefaultBtn.Enabled := Sel and (FIds[FApps.ItemIndex] <> FDefault);
  // The default stays listed: choose another default first.
  FRemoveBtn.Enabled := FDefaultBtn.Enabled;
  FAddBtn.Enabled := FMime <> '';
end;

procedure TOpenWithTab.AddClick(Sender: TObject);
var
  Id, Name, Err: String;
begin
  if FMime = '' then Exit;
  if not PickApplication(ExtractFileName(FPath) + ' (' + FMime +
    ')', Id, Name) then Exit;
  if not SetOpenWithListed(FMime, Id, True, Err) then
  begin
    MessageDlg('Could not add ' + Name + ': ' + Err, mtError, [mbOK], 0);
    Exit;
  end;
  Fill;
  FApps.ItemIndex := FIds.IndexOf(Id);
  SelChange(nil, False);
  if FApps.ItemIndex >= 0 then
    FStatus.Caption := Name + ' is now in the list for ' + FMime + ' files.'
  else
    FStatus.Caption := Name +
      ' was added, but the system does not list it: its ' +
      'desktop file may be faulty.';
end;

procedure TOpenWithTab.RemoveClick(Sender: TObject);
var
  Id, Name, Err: String;
begin
  if FApps.ItemIndex < 0 then Exit;
  Id := FIds[FApps.ItemIndex];
  if Id = FDefault then Exit;
  Name := DesktopName(FFiles[FApps.ItemIndex], Id);
  if not SetOpenWithListed(FMime, Id, False, Err) then
  begin
    MessageDlg('Could not remove ' + Name + ': ' + Err, mtError, [mbOK], 0);
    Exit;
  end;
  Fill;
  FStatus.Caption := Name + ' is no longer listed for ' + FMime + ' files.';
end;

procedure TOpenWithTab.OpenClick(Sender: TObject);
begin
  if FApps.ItemIndex < 0 then Exit;
  OpenWithApp(FFiles[FApps.ItemIndex], FPath);
  FStatus.Caption := 'Opened with ' + FApps.Items[FApps.ItemIndex] + '.';
end;

procedure TOpenWithTab.DefaultClick(Sender: TObject);
var
  Output, Id: String;
begin
  if FApps.ItemIndex < 0 then Exit;
  Id := FIds[FApps.ItemIndex];
  if RunCapture('xdg-mime', ['default', Id, FMime], Output) <> 0 then
  begin
    MessageDlg('Could not set the default application: ' +
      Trim(Output), mtError, [mbOK], 0);
    Exit;
  end;
  Fill;
  FStatus.Caption := 'Files of type ' + FMime + ' now open with ' +
    DesktopName(FFiles[FIds.IndexOf(Id)], Id) + '.';
end;

{ ---------- Sharing (Samba usershares) ---------- }

type
  TShareTab = class(TPropTab)
  private
    FExisting: String;
    FName, FComment: TEdit;
    FShareBtn, FUnshareBtn: TButton;
    FStatus: TLabel;
    FWritable, FGuest: TCheckBox;
    procedure LoadExisting;
    function Prerequisites(out AWhy: String): Boolean;
    procedure ShareClick(Sender: TObject);
    procedure UnshareClick(Sender: TObject);

  public
    class function Applies(const APath: String; AIsDir: Boolean): Boolean;
      override;
    class function Title: String; override;
    procedure Build; override;
  end;

class function TShareTab.Applies(const APath: String;
  AIsDir: Boolean): Boolean;
begin
  Result := AIsDir;
end;

procedure TShareTab.Build;
var
  Y, LW: Integer;
  Why: String;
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
  SizeButton(FShareBtn, FEm + LW, Y, 10 * FEm, FEm);
  FUnshareBtn := TButton.Create(FSheet);
  FUnshareBtn.Parent := FSheet;
  FUnshareBtn.Caption := 'Stop sharing';
  FUnshareBtn.OnClick := @UnshareClick;
  SizeButton(FUnshareBtn, FShareBtn.Left + FShareBtn.Width +
    FEm, Y, 10 * FEm, FEm);
  Inc(Y, Max(Round(FEm * 2.8), FShareBtn.Height + FEm div 2));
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
  Output, Line, Section: String;
  Lines: TStringList;
  LinesOwner: specialize TOwned<TStringList>;
  I: Integer;
  Match: Boolean;
begin
  FExisting := '';
  if FindExe('net') = '' then Exit;
  if RunCapture('net', ['usershare', 'info'], Output) <> 0 then Exit;
  Lines := LinesOwner.Own(TStringList.Create);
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
  if FExisting <> '' then
  begin
    FName.Text := FExisting;
    FStatus.Caption := 'This folder is shared as "' + FExisting + '".';
  end;
end;

function TShareTab.Prerequisites(out AWhy: String): Boolean;
var
  Groups: String;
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
    AWhy := 'You are not in the "sambashare" group. Run: sudo usermod -aG sambashare $USER' + ', then log out and back in.';
    Exit(False);
  end;
  Result := True;
end;

procedure TShareTab.ShareClick(Sender: TObject);
var
  Output, Acl, Guest: String;
begin
  if Trim(FName.Text) = '' then Exit;
  if FWritable.Checked then Acl := 'Everyone:F' else Acl := 'Everyone:R';
  if FGuest.Checked then Guest := 'guest_ok=y' else Guest := 'guest_ok=n';
  if (FExisting <> '') and (FExisting <> Trim(FName.Text)) then
    RunCapture('net', ['usershare', 'delete', FExisting], Output);
  if RunCapture('net', ['usershare', 'add', Trim(FName.Text),
    FPath, FComment.Text, Acl, Guest], Output) = 0 then
  begin
    FExisting := Trim(FName.Text);
    FStatus.Caption := 'Shared as "' + FExisting + '".';
  end
  else
    FStatus.Caption := 'Sharing failed: ' + Trim(Output);
end;

class function TShareTab.Title: String;
begin
  Result := 'Sharing';
end;

procedure TShareTab.UnshareClick(Sender: TObject);
var
  Output: String;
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
  SizeButton(Btn, FEm, Y + FEm * 2, 8 * FEm, FEm);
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
  for I := 0 to Tabs.Count - 1 do TPropTab(Tabs[I]).Shutdown;
end;

procedure TPropForm.PageChange(Sender: TObject);
begin
  if Pages.ActivePageIndex >= 0 then
    TPropTab(Tabs[Pages.ActivePageIndex]).Activated;
end;

procedure ShowProperties(const APath, ATab: String);
var
  F: TPropForm;
  Em, I: Integer;
  IsDir: Boolean;
  Cls: TPropTabClass;
  Sheet: TTabSheet;
  Tab: TPropTab;
  St: TFileInfo;
  CloseBtn: TBitBtn;
  BH: Integer;
begin
  IsDir := FileInfo(APath, St) and St.IsDir;
  F := TPropForm.CreateNew(Application);
  F.Tabs := TList.Create;
  try
    F.Caption := PathDisplayName(APath) + ' — Properties';
    F.BorderStyle := bsDialog;
    F.Position := poOwnerFormCenter;
    Em := DialogEm(F);
    F.ClientWidth := 56 * Em;
    F.ClientHeight := 30 * Em;
    F.Pages := TPageControl.Create(F);
    F.Pages.Parent := F;
    F.Pages.SetBounds(Em div 2, Em div 2, F.ClientWidth - Em,
      F.ClientHeight - Em * 4);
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
    CloseBtn := MakeButton(F, 'Close', mrClose);
    CloseBtn.Cancel := True;
    CloseBtn.Default := True;
    // A taller button than planned makes the window taller, not the tabs
    // shorter.
    BH := ButtonHeight([CloseBtn], Em);
    F.ClientHeight := F.ClientHeight + Max(0, BH - Em * 2);
    PlaceButtonsRight([CloseBtn], F.ClientWidth - Em, F.ClientHeight -
      BH - Round(Em * 0.9), 8 * Em, Em);
    if F.Tabs.Count > 0 then
    begin
      F.Pages.ActivePageIndex := 0;
      for I := 0 to F.Pages.PageCount - 1 do
        if (ATab <> '') and (F.Pages.Pages[I].Caption = ATab) then
          F.Pages.ActivePageIndex := I;
      TPropTab(F.Tabs[F.Pages.ActivePageIndex]).Activated;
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
  RegisterPropTab(TDriveTab);
  RegisterPropTab(THashTab);
  {$IFDEF UNIX}
  RegisterPropTab(TPermTab);
  RegisterPropTab(TOpenWithTab);
  RegisterPropTab(TShareTab);
  {$ELSE}
  RegisterPropTab(TAttrTab);
  {$ENDIF}
finalization
  TabClasses.Free;
end.
