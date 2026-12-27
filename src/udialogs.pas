unit uDialogs;

{ Small code-built dialogs: rename, overwrite conflict, compress options and a
  confirm-with-preview list. Each is laid out from the font height, like the
  main window. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, StdCtrls, ExtCtrls,
  Graphics, LCLType,
  Buttons, Dialogs, ComCtrls, LazUTF8, uOwned, uUtils, uJobs, uArchive;

function RenameDialog(const AOldName: String; out ANewName: String): Boolean;
{ A wide single-line prompt (LCL's InputQuery is too narrow for paths). }
function TextDialog(const ATitle, APrompt: String; var AValue: String;
  AMask: Boolean = False): Boolean;
function ConflictDialog(const ADest: String;
  out AApplyAll: Boolean): TConflictChoice;

{ Copy or Move to a folder: the destination (ADest, editable), whether to
  verify the copies (AVerify comes in as the setting, for this job only),
  and what to do when a name already exists: AAsk, or else AChoice for
  every one. A move within one drive is a rename and copies nothing, so
  there the verify box is greyed. }
{ ABrowse adds a button that picks the destination folder. }
function CopyDialog(const ATitle, APrompt: String; ASources: TStrings;
  AMove: Boolean; var ADest: String; var AVerify: Boolean;
  out AAsk: Boolean; out AChoice: TConflictChoice;
  ABrowse: Boolean = False): Boolean;
function CompressDialog(var AOpts: TCompressOptions): Boolean;
function ConfirmListDialog(const ATitle, AIntro: String;
  AItems: TStrings; const AOkCaption: String): Boolean;

{ A resizable two-column list, one row per "key<Tab>meaning" line, with a
  Close button: the keyboard shortcuts. AFilter puts a box above the list
  that keeps only the rows containing what is typed (either column, any
  case). }
procedure PairsDialog(const ATitle: String; APairs: TStrings;
  const AKeyTitle, AValueTitle: String; AFilter: Boolean = False);

{ The outcome of a checksum verify: a summary line beside one large mark,
  then one row per file with a green tick or a red cross. Each item's object
  is 0 for a match and otherwise a problem; AStatus[n] is the word for kind n. }
procedure VerifyResultsDialog(const ATitle, ASummary: String;
  AItems: TStrings; const AStatus: array of String);

function DialogEm(AForm: TForm): Integer;

{ A dialog button with the usual icon for its result (a tick for OK, a cross
  for Cancel …); results without a usual icon get none. }
function MakeButton(AParent: TWinControl; const ACaption: String;
  AResult: TModalResult): TBitBtn;

{ Button sizes measured from the button itself (text, icon and the theme's
  padding), never less than AMinW wide or two text lines tall. }
function ButtonWidth(B: TControl; AMinW: Integer): Integer;
function ButtonHeight(const AButtons: array of TControl;
  AEm: Integer): Integer;

{ Lays out a row of buttons, given left to right, ending at ARight, all as
  tall as the tallest needs; returns the row's height. AMinW is each
  button's least width. ALeft returns where the row starts. }
function PlaceButtonsRight(const AButtons: array of TControl;
  ARight, ATop, AMinW, AEm: Integer; out ALeft: Integer): Integer; overload;
function PlaceButtonsRight(const AButtons: array of TControl;
  ARight, ATop, AMinW, AEm: Integer): Integer; overload;

{ Puts one button at (X, Y), measured: at least AMinW wide. }
procedure SizeButton(B: TControl; X, Y, AMinW, AEm: Integer);

{ Width a row of these buttons needs, gaps of one Em between them. }
function ButtonsRowWidth(const AButtons: array of TControl;
  AMinW, AEm: Integer): Integer;

{ MessageDlg with icons on its buttons. GTK2 draws LCL's MessageDlg natively,
  with text-only buttons; this uses LCL's own dialog, whose buttons carry the
  Yes / No / OK / Cancel icons. Units that list uDialogs after Dialogs get
  these instead of Dialogs' versions. }
function MessageDlg(const AMsg: String; ADlgType: TMsgDlgType;
  AButtons: TMsgDlgButtons; AHelpCtx: LongInt): TModalResult; overload;
function MessageDlg(const ACaption, AMsg: String; ADlgType: TMsgDlgType;
  AButtons: TMsgDlgButtons; AHelpCtx: LongInt): TModalResult; overload;

implementation

function MessageDlg(const AMsg: String; ADlgType: TMsgDlgType;
  AButtons: TMsgDlgButtons; AHelpCtx: LongInt): TModalResult;
begin
  Result := MessageDlg('', AMsg, ADlgType, AButtons, AHelpCtx);
end;

function MessageDlg(const ACaption, AMsg: String; ADlgType: TMsgDlgType;
  AButtons: TMsgDlgButtons; AHelpCtx: LongInt): TModalResult;
var
  F: TForm;
  FormOwner: specialize TOwned<TForm>;
begin
  F := FormOwner.Own(Dialogs.CreateMessageDialog(AMsg, ADlgType, AButtons));
  if ACaption <> '' then F.Caption := ACaption;
  F.Position := poOwnerFormCenter;
  Result := F.ShowModal;
end;

var
  GIconEm: Integer = 0;   // text height the button icons are sized for

function ButtonHeight(const AButtons: array of TControl;
  AEm: Integer): Integer;
var
  I, W, H: Integer;
begin
  Result := AEm * 2;
  for I := 0 to High(AButtons) do
  begin
    if AButtons[I] is TWinControl then TWinControl(AButtons[I]).HandleNeeded;
    AButtons[I].InvalidatePreferredSize;
    W := 0;
    H := 0;
    AButtons[I].GetPreferredSize(W, H);
    Result := Max(Result, H);
  end;
end;

function ButtonsRowWidth(const AButtons: array of TControl;
  AMinW, AEm: Integer): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(AButtons) do
    Inc(Result, ButtonWidth(AButtons[I], AMinW) + IfThen(I > 0, AEm, 0));
end;

function ButtonWidth(B: TControl; AMinW: Integer): Integer;
var
  W, H: Integer;
begin
  if B is TWinControl then TWinControl(B).HandleNeeded;
  B.InvalidatePreferredSize;
  W := 0;
  H := 0;
  B.GetPreferredSize(W, H);
  Result := Max(AMinW, W);
end;

function DialogEm(AForm: TForm): Integer;
begin
  AForm.Scaled := False;
  if Application.MainForm <> nil then
    AForm.Font.Assign(Application.MainForm.Font);
  AForm.Canvas.Font := AForm.Font;
  Result := Max(10, AForm.Canvas.TextHeight('Ag'));
  GIconEm := Result;
end;

function MakeButton(AParent: TWinControl; const ACaption: String;
  AResult: TModalResult): TBitBtn;
begin
  Result := TBitBtn.Create(AParent);
  Result.Parent := AParent;
  // Kind brings the icon (and its own caption and result, replaced below).
  case AResult of
    mrOk: Result.Kind := bkOK;
    mrCancel: Result.Kind := bkCancel;
    mrYes: Result.Kind := bkYes;
    mrNo: Result.Kind := bkNo;
    mrClose: Result.Kind := bkClose;
    mrAbort: Result.Kind := bkAbort;
    mrIgnore: Result.Kind := bkIgnore;
    mrAll: Result.Kind := bkAll;
  end;
  Result.Caption := ACaption;
  Result.ModalResult := AResult;
  // The Kind's Default/Cancel flags are the caller's to set.
  Result.Default := False;
  Result.Cancel := False;
end;

function PlaceButtonsRight(const AButtons: array of TControl;
  ARight, ATop, AMinW, AEm: Integer; out ALeft: Integer): Integer;
var
  I, X, BW: Integer;
begin
  Result := ButtonHeight(AButtons, AEm);
  X := ARight;
  for I := High(AButtons) downto 0 do
  begin
    BW := ButtonWidth(AButtons[I], AMinW);
    AButtons[I].SetBounds(X - BW, ATop, BW, Result);
    X := X - BW - AEm;
  end;
  ALeft := X + AEm;
end;

function PlaceButtonsRight(const AButtons: array of TControl;
  ARight, ATop, AMinW, AEm: Integer): Integer;
var
  L: Integer;
begin
  Result := PlaceButtonsRight(AButtons, ARight, ATop, AMinW, AEm, L);
end;

procedure SizeButton(B: TControl; X, Y, AMinW, AEm: Integer);
begin
  B.SetBounds(X, Y, ButtonWidth(B, AMinW), ButtonHeight([B], AEm));
end;

{ GTK hands LCL 32-pixel stock icons for OK, Cancel …, too big for a button
  beside ordinary text. LCL's own icons come in 16, 24 and 32 pixels: take
  the one that suits the text. Used for every icon button, message boxes
  included. }
function SizedButtonGlyph(Kind: TBitBtnKind; var Handled: Boolean): TBitmap;
const
  Names: array[TBitBtnKind] of String =
    ('', 'btn_ok', 'btn_cancel', 'btn_help', 'btn_yes', 'btn_no',
    'btn_close', 'btn_abort', 'btn_retry', 'btn_ignore', 'btn_all',
    'btn_no', 'btn_yes');
var
  Em: Integer;
  Name: String;
  Png: TPortableNetworkGraphic;
  PngOwner: specialize TOwned<TPortableNetworkGraphic>;
begin
  Result := nil;
  Name := Names[Kind];
  if Name = '' then Exit;
  Em := GIconEm;
  if (Em <= 0) and (Application.MainForm <> nil) then
  begin
    Application.MainForm.Canvas.Font := Application.MainForm.Font;
    Em := Application.MainForm.Canvas.TextHeight('Ag');
  end;
  if Em >= 30 then Name := Name + '_200'
  else if Em >= 22 then Name := Name + '_150';
  Png := PngOwner.Own(TPortableNetworkGraphic.Create);
  try
    Png.LoadFromResourceName(HInstance, Name);
  except
    Exit;   // no such icon: the widgetset's own is used
  end;
  Result := TBitmap.Create;
  Result.Assign(Png);
  Handled := True;
end;

{ ---------- rename ---------- }

type
  TRenameForm = class(TForm)
  public
    AllowToggle: Boolean;
    BaseLen: Integer;
    Edit: TEdit;
    procedure ApplySelection(Data: PtrInt);
    procedure EditKeyDown(Sender: TObject; var Key: word; Shift: TShiftState);
    procedure FormShowEvent(Sender: TObject);
  end;

procedure TRenameForm.ApplySelection(Data: PtrInt);
begin
  if Edit.CanFocus then Edit.SetFocus;
  Edit.SelStart := 0;
  Edit.SelLength := BaseLen;
end;

procedure TRenameForm.EditKeyDown(Sender: TObject; var Key: word;
  Shift: TShiftState);
begin
  if (Key = VK_F2) and AllowToggle then
  begin
    // Second F2 selects the whole name, a third goes back to the base.
    if Edit.SelLength = BaseLen then Edit.SelectAll
    else
    begin
      Edit.SelStart := 0;
      Edit.SelLength := BaseLen;
    end;
    Key := 0;
  end;
end;

procedure TRenameForm.FormShowEvent(Sender: TObject);
begin
  // Applied after the widget set has finished focusing the edit, which
  // would otherwise select everything.
  Application.QueueAsyncCall(@ApplySelection, 0);
end;

{ ---------- compress ---------- }

function CompressDialog(var AOpts: TCompressOptions): Boolean;
var
  F: TForm;
  FormOwner: specialize TOwned<TForm>;
  Em, W, Y, LW, RowH: Integer;
  NameEdit, PassEdit, SplitEdit: TEdit;
  FormatBox, LevelBox: TComboBox;
  OK, Cancel: TBitBtn;

  procedure AddLabel(const S: String);
  var
    L: TLabel;
  begin
    L := TLabel.Create(F);
    L.Parent := F;
    L.Caption := S;
    L.SetBounds(Em, Y + Em div 4, LW, RowH);
  end;

begin
  F := FormOwner.Own(TForm.CreateNew(Application));
  F.Caption := 'Compress';
  F.BorderStyle := bsDialog;
  F.Position := poOwnerFormCenter;
  Em := DialogEm(F);
  W := 38 * Em;
  LW := 11 * Em;
  RowH := Round(Em * 1.9);
  Y := Em;

  AddLabel('Archive name');
  NameEdit := TEdit.Create(F);
  NameEdit.Parent := F;
  NameEdit.Text := AOpts.ArchiveName;
  NameEdit.SetBounds(Em + LW, Y, W - 2 * Em - LW, RowH);
  Inc(Y, RowH + Em div 2);

  AddLabel('Format');
  FormatBox := TComboBox.Create(F);
  FormatBox.Parent := F;
  FormatBox.Style := csDropDownList;
  FormatBox.Items.Add('zip');
  FormatBox.Items.Add('7z');
  FormatBox.ItemIndex := IfThen(AOpts.Format = '7z', 1, 0);
  FormatBox.SetBounds(Em + LW, Y, 10 * Em, RowH);
  Inc(Y, RowH + Em div 2);

  AddLabel('Compression');
  LevelBox := TComboBox.Create(F);
  LevelBox.Parent := F;
  LevelBox.Style := csDropDownList;
  LevelBox.Items.Add('Store (no compression)');
  LevelBox.Items.Add('Fast');
  LevelBox.Items.Add('Normal');
  LevelBox.Items.Add('Maximum');
  LevelBox.ItemIndex := 2;
  LevelBox.SetBounds(Em + LW, Y, 16 * Em, RowH);
  Inc(Y, RowH + Em div 2);

  AddLabel('Password');
  PassEdit := TEdit.Create(F);
  PassEdit.Parent := F;
  PassEdit.PasswordChar := '*';
  PassEdit.SetBounds(Em + LW, Y, 16 * Em, RowH);
  Inc(Y, RowH + Em div 2);

  AddLabel('Split into parts of');
  SplitEdit := TEdit.Create(F);
  SplitEdit.Parent := F;
  SplitEdit.TextHint := 'e.g. 100m or 4g; empty = one file';
  SplitEdit.SetBounds(Em + LW, Y, 16 * Em, RowH);
  Inc(Y, RowH + Em);

  OK := MakeButton(F, 'Compress', mrOk);
  OK.Default := True;
  Cancel := MakeButton(F, 'Cancel', mrCancel);
  Cancel.Cancel := True;
  F.ClientWidth := W;
  F.ClientHeight := Y + PlaceButtonsRight([OK, Cancel], W - Em,
    Y, 7 * Em, Em) + Em;

  Result := F.ShowModal = mrOk;
  if Result then
  begin
    AOpts.Format := FormatBox.Text;
    AOpts.ArchiveName := Trim(NameEdit.Text);
    // keep the name's extension in step with the chosen format
    if LowerCase(ExtractFileExt(AOpts.ArchiveName)) <> '.' + AOpts.Format then
      AOpts.ArchiveName := ChangeFileExt(AOpts.ArchiveName, '') +
        '.' + AOpts.Format;
    case LevelBox.ItemIndex of
      0: AOpts.Level := 0;
      1: AOpts.Level := 1;
      3: AOpts.Level := 9;
      else
        AOpts.Level := 5;
    end;
    AOpts.Password := PassEdit.Text;
    AOpts.SplitSize := LowerCase(Trim(SplitEdit.Text));
    Result := AOpts.ArchiveName <> '';
  end;
end;

{ ---------- confirm with preview ---------- }

function ConfirmListDialog(const ATitle, AIntro: String;
  AItems: TStrings; const AOkCaption: String): Boolean;
var
  F: TForm;
  FormOwner: specialize TOwned<TForm>;
  Em, W, H, BH: Integer;
  Lbl: TLabel;
  Memo: TMemo;
  OK, Cancel: TBitBtn;
begin
  F := FormOwner.Own(TForm.CreateNew(Application));
  F.Caption := ATitle;
  F.BorderStyle := bsSizeable;   // long lists: let it be made bigger
  F.Position := poOwnerFormCenter;
  Em := DialogEm(F);
  W := 50 * Em;
  H := 26 * Em;
  Lbl := TLabel.Create(F);
  Lbl.Parent := F;
  Lbl.WordWrap := True;
  Lbl.AutoSize := False;
  Lbl.Caption := AIntro;
  Lbl.SetBounds(Em, Em, W - 2 * Em, Em * 3);
  Memo := TMemo.Create(F);
  Memo.Parent := F;
  Memo.ReadOnly := True;
  Memo.ScrollBars := ssAutoBoth;
  Memo.WordWrap := False;
  Memo.Lines.Assign(AItems);
  OK := MakeButton(F, AOkCaption, mrOk);
  Cancel := MakeButton(F, 'Cancel', mrCancel);
  Cancel.Cancel := True;
  Cancel.Default := True;
  BH := ButtonHeight([OK, Cancel], Em);
  PlaceButtonsRight([OK, Cancel], W - Em, H - Em - BH, 8 * Em, Em);
  Memo.SetBounds(Em, Em * 4 + Em div 2, W - 2 * Em, H - Em *
    4 - Em div 2 - BH - 2 * Em);
  F.ClientWidth := W;
  F.ClientHeight := H;
  { Growing the window grows the list; the buttons stay at the corner.
    Anchored only now that the window has its size: anchors keep the
    distances to the edges as they are when set, and before this the
    window was its small default, with the buttons below its bottom. }
  Lbl.Anchors := [akLeft, akTop, akRight];
  Memo.Anchors := [akLeft, akTop, akRight, akBottom];
  OK.Anchors := [akRight, akBottom];
  Cancel.Anchors := [akRight, akBottom];
  F.Constraints.MinWidth := 30 * Em;
  F.Constraints.MinHeight := 14 * Em;
  Result := F.ShowModal = mrOk;
end;

{ ---------- verify results ---------- }

type
  TVerifyDrawer = class
    Em: Integer;
    List: TListBox;
    Status: array of String;
    procedure DrawItem(Control: TWinControl; Index: Integer;
      ARect: TRect; State: TOwnerDrawState);
    procedure PaintHead(Sender: TObject);
  end;

{ A tick or a cross in thick strokes, so no font needs the glyph. }
procedure DrawMark(C: TCanvas; const R: TRect; AGood: Boolean);
var
  S, X, Y: Integer;
begin
  S := Min(R.Right - R.Left, R.Bottom - R.Top);
  X := R.Left;
  Y := R.Top;
  C.Pen.Style := psSolid;
  C.Pen.Width := Max(3, S div 7);
  C.Pen.EndCap := pecRound;
  C.Pen.JoinStyle := pjsRound;
  if AGood then
  begin
    C.Pen.Color := TColor($28A028);   // green
    C.Polyline([Point(X + S * 15 div 100, Y + S * 55 div 100),
      Point(X + S * 40 div 100, Y + S * 80 div 100),
      Point(X + S * 85 div 100, Y + S * 20 div 100)]);
  end
  else
  begin
    C.Pen.Color := TColor($2020D8);   // red
    C.Line(X + S * 20 div 100, Y + S * 20 div 100, X + S * 80 div
      100, Y + S * 80 div 100);
    C.Line(X + S * 80 div 100, Y + S * 20 div 100, X + S * 20 div
      100, Y + S * 80 div 100);
  end;
  C.Pen.Width := 1;
end;

procedure TVerifyDrawer.DrawItem(Control: TWinControl;
  Index: Integer; ARect: TRect; State: TOwnerDrawState);
var
  C: TCanvas;
  Kind: PtrInt;
  M: Integer;
  TS: TTextStyle;
  R: TRect;
  Note: String;
begin
  C := List.Canvas;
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
  Kind := PtrInt(List.Items.Objects[Index]);
  M := ARect.Bottom - ARect.Top - Em div 2;
  DrawMark(C, Rect(ARect.Left + Em div 2, ARect.Top + Em div
    4, ARect.Left + Em div 2 + M, ARect.Top + Em div 4 + M), Kind = 0);
  TS := C.TextStyle;
  TS.Layout := tlCenter;
  TS.SingleLine := True;
  TS.EndEllipsis := True;
  TS.Clipping := True;
  TS.Opaque := False;
  R := ARect;
  R.Left := ARect.Left + Em + M;
  if (Kind >= 0) and (Kind <= High(Status)) then
    Note := Status[Kind] else Note := '';
  if Note <> '' then
  begin
    // The status sits at the right; the name has the room left of it.
    C.Font.Style := [fsBold];
    R.Right := ARect.Right - Em div 2;
    TS.Alignment := taRightJustify;
    C.TextRect(R, R.Left, R.Top, Note, TS);
    R.Right := R.Right - C.TextWidth(Note) - Em;
    C.Font.Style := [];
    TS.Alignment := taLeftJustify;
  end;
  C.TextRect(R, R.Left, R.Top, List.Items[Index], TS);
end;

procedure TVerifyDrawer.PaintHead(Sender: TObject);
var
  P: TPaintBox;
begin
  P := TPaintBox(Sender);
  DrawMark(P.Canvas, Rect(0, 0, P.Width, P.Height), P.Tag = 1);
end;

{ ---------- conflict ---------- }

function ConflictDialog(const ADest: String;
  out AApplyAll: Boolean): TConflictChoice;
const
  Caps: array[0..3] of String = ('Overwrite', 'Skip', 'Keep both', 'Cancel');
  Res: array[0..3] of TModalResult = (mrYes, mrNo, mrRetry, mrCancel);
var
  F: TForm;
  FormOwner: specialize TOwned<TForm>;
  Em, W, Y, BW, BH: Integer;
  Lbl, Info: TLabel;
  All: TCheckBox;
  B: array[0..3] of TBitBtn;
  I: Integer;
  MR: TModalResult;
begin
  AApplyAll := False;
  F := FormOwner.Own(TForm.CreateNew(Application));
  F.Caption := 'File already exists';
  F.BorderStyle := bsDialog;
  F.Position := poOwnerFormCenter;
  Em := DialogEm(F);
  W := 40 * Em;
  Lbl := TLabel.Create(F);
  Lbl.Parent := F;
  Lbl.WordWrap := True;
  Lbl.AutoSize := False;
  Lbl.Caption := ExtractFileName(ADest) + ' already exists in ' +
    ExtractFileDir(ADest) + '.';
  Lbl.SetBounds(Em, Em, W - 2 * Em, Em * 3);
  Info := TLabel.Create(F);
  Info.Parent := F;
  if FileExists(ADest) then
    Info.Caption := 'Existing: ' + FormatSize(FileSizeOf(ADest)) +
      ', modified ' + FormatDateTime('yyyy-mm-dd hh:nn',
      FileDateToDateTime(FileAge(ADest)))
  else
    Info.Caption := '';
  Info.SetBounds(Em, Em * 4 + Em div 2, W - 2 * Em, Round(Em * 1.4));
  All := TCheckBox.Create(F);
  All.Parent := F;
  All.Caption := 'Do this for all remaining conflicts';
  All.SetBounds(Em, Em * 6 + Em div 2, W - 2 * Em, Round(Em * 1.6));
  Y := Em * 9;
  for I := 0 to 3 do B[I] := MakeButton(F, Caps[I], Res[I]);
  // Four equal buttons across, each as wide as the widest needs.
  BW := (W - 5 * Em) div 4;
  for I := 0 to 3 do BW := Max(BW, ButtonWidth(B[I], 0));
  W := Max(W, 4 * BW + 5 * Em);
  BH := ButtonHeight([B[0], B[1], B[2], B[3]], Em);
  for I := 0 to 3 do B[I].SetBounds(Em + I * (BW + Em), Y, BW, BH);
  Lbl.Width := W - 2 * Em;
  Info.Width := W - 2 * Em;
  All.Width := W - 2 * Em;
  B[1].Default := True;
  B[3].Cancel := True;
  F.ClientWidth := W;
  F.ClientHeight := Y + BH + Em;
  MR := F.ShowModal;
  AApplyAll := All.Checked;
  case MR of
    mrYes: Result := ccOverwrite;
    mrNo: Result := ccSkip;
    mrRetry: Result := ccKeepBoth;
    else
      Result := ccCancel;
  end;
end;

type
  TPairsForm = class(TForm)
  public
    Filter: TEdit;
    Keys, Values: TStringList;
    List: TListView;
    procedure Fill;
    procedure FilterChange(Sender: TObject);
    procedure FilterKeyDown(Sender: TObject; var Key: word;
      Shift: TShiftState);
    procedure FormKeyDown(Sender: TObject; var Key: word; Shift: TShiftState);
    procedure ListUTF8KeyPress(Sender: TObject; var UTF8Key: TUTF8Char);
    destructor Destroy; override;
  end;

{ The rows whose key or meaning holds the filter text. }
procedure TPairsForm.Fill;
var
  I: Integer;
  Item: TListItem;
  T: String;
begin
  T := '';
  if Filter <> nil then T := UTF8LowerCase(Trim(Filter.Text));
  List.Items.BeginUpdate;
  try
    List.Items.Clear;
    for I := 0 to Keys.Count - 1 do
      if (T = '') or (Pos(T, UTF8LowerCase(Keys[I])) > 0) or
        (Pos(T, UTF8LowerCase(Values[I])) > 0) then
      begin
        Item := List.Items.Add;
        Item.Caption := Keys[I];
        Item.SubItems.Add(Values[I]);
      end;
  finally
    List.Items.EndUpdate;
  end;
end;

procedure TPairsForm.FilterChange(Sender: TObject);
begin
  Fill;
end;

{ Down goes to the list. }
procedure TPairsForm.FilterKeyDown(Sender: TObject; var Key: word;
  Shift: TShiftState);
begin
  if (Key = VK_DOWN) and (Shift = []) and (List.Items.Count > 0) then
  begin
    List.SetFocus;
    if List.Selected = nil then
    begin
      List.Selected := List.Items[0];
      List.ItemFocused := List.Items[0];
    end;
    Key := 0;
  end;
end;

{ Esc clears the filter first, then closes. Handled here, on key down,
  because LCL's Esc-for-Cancel runs on key up and only when the key down was
  not handled: once the first Esc had cleared the filter, Windows ignored the
  next one. }
procedure TPairsForm.FormKeyDown(Sender: TObject; var Key: word;
  Shift: TShiftState);
begin
  if (Key <> VK_ESCAPE) or (Shift <> []) then Exit;
  Key := 0;
  if (Filter <> nil) and (Filter.Text <> '') then
  begin
    Filter.Text := '';
    Filter.SetFocus;
  end
  else
    ModalResult := mrClose;
end;

{ Typing in the list goes on in the filter box. }
procedure TPairsForm.ListUTF8KeyPress(Sender: TObject; var UTF8Key: TUTF8Char);
begin
  if (UTF8Key < ' ') or (UTF8Key = #127) then Exit;
  Filter.SetFocus;
  Filter.Text := Filter.Text + UTF8Key;
  Filter.SelStart := UTF8Length(Filter.Text);
  UTF8Key := '';
end;

destructor TPairsForm.Destroy;
begin
  Keys.Free;
  Values.Free;
  inherited Destroy;
end;

procedure PairsDialog(const ATitle: String; APairs: TStrings;
  const AKeyTitle, AValueTitle: String; AFilter: Boolean);
var
  F: TPairsForm;
  FormOwner: specialize TOwned<TPairsForm>;
  Em, W, H, BH, KeyW, I, P, Top: Integer;
  List: TListView;
  CloseBtn: TBitBtn;
  K, V: String;
begin
  F := FormOwner.Own(TPairsForm.CreateNew(Application));
  F.Keys := TStringList.Create;
  F.Values := TStringList.Create;
  F.Caption := ATitle;
  F.BorderStyle := bsSizeable;
  F.Position := poOwnerFormCenter;
  Em := DialogEm(F);
  W := 52 * Em;
  // Never taller than the screen above the taskbar, title bar included.
  H := Min(34 * Em, Screen.WorkAreaHeight - 4 * Em);
  List := TListView.Create(F);
  List.Parent := F;
  List.ViewStyle := vsReport;
  List.ReadOnly := True;
  List.RowSelect := True;
  List.ShowColumnHeaders := True;
  List.Columns.Add.Caption := AKeyTitle;
  List.Columns.Add.Caption := AValueTitle;
  F.List := List;
  // The key column is as wide as the widest key.
  KeyW := F.Canvas.TextWidth(AKeyTitle);
  for I := 0 to APairs.Count - 1 do
  begin
    P := Pos(#9, APairs[I]);
    if P > 0 then
    begin
      K := Copy(APairs[I], 1, P - 1);
      V := Copy(APairs[I], P + 1, MaxInt);
    end
    else
    begin
      K := APairs[I];
      V := '';
    end;
    F.Keys.Add(K);
    F.Values.Add(V);
    KeyW := Max(KeyW, F.Canvas.TextWidth(K));
  end;
  Top := Em;
  if AFilter then
  begin
    F.Filter := TEdit.Create(F);
    F.Filter.Parent := F;
    F.Filter.TextHint := 'Type to filter';
    F.Filter.SetBounds(Em, Em, W - 2 * Em, F.Filter.Height);
    F.Filter.OnChange := @F.FilterChange;
    F.Filter.OnKeyDown := @F.FilterKeyDown;
    List.OnUTF8KeyPress := @F.ListUTF8KeyPress;
    Top := F.Filter.Top + F.Filter.Height + Em div 2;
  end;
  F.Fill;
  List.Columns[0].Width := KeyW + 2 * Em;
  List.Columns[1].Width := W - KeyW - 6 * Em;
  CloseBtn := MakeButton(F, 'Close', mrClose);
  CloseBtn.Cancel := True;
  CloseBtn.Default := True;
  BH := ButtonHeight([CloseBtn], Em);
  PlaceButtonsRight([CloseBtn], W - Em, H - Em - BH, 8 * Em, Em);
  List.SetBounds(Em, Top, W - 2 * Em, H - Top - 2 * Em - BH);
  F.ClientWidth := W;
  F.ClientHeight := H;
  // Anchored once the window has its size (see ConfirmListDialog).
  List.Anchors := [akLeft, akTop, akRight, akBottom];
  CloseBtn.Anchors := [akRight, akBottom];
  if F.Filter <> nil then F.Filter.Anchors := [akLeft, akTop, akRight];
  F.Constraints.MinWidth := 30 * Em;
  F.Constraints.MinHeight := 14 * Em;
  F.KeyPreview := True;
  F.OnKeyDown := @F.FormKeyDown;
  if F.Filter <> nil then F.ActiveControl :=
      F.Filter else F.ActiveControl := List;
  F.ShowModal;
end;

function RenameDialog(const AOldName: String; out ANewName: String): Boolean;
var
  F: TRenameForm;
  FormOwner: specialize TOwned<TRenameForm>;
  Em, W: Integer;
  OK, Cancel: TBitBtn;
  Lbl: TLabel;
  Base, Ext: String;
begin
  ANewName := AOldName;
  F := FormOwner.Own(TRenameForm.CreateNew(Application));
  F.Caption := 'Rename';
  F.BorderStyle := bsDialog;
  F.Position := poOwnerFormCenter;
  Em := DialogEm(F);
  W := 34 * Em;
  Lbl := TLabel.Create(F);
  Lbl.Parent := F;
  Lbl.Caption := 'New name (F2 toggles name / whole):';
  Lbl.SetBounds(Em, Em, W - 2 * Em, Round(Em * 1.4));
  F.Edit := TEdit.Create(F);
  F.Edit.Parent := F;
  F.Edit.Text := AOldName;
  F.Edit.SetBounds(Em, Round(Em * 2.6), W - 2 * Em, Round(Em * 1.9));
  F.Edit.OnKeyDown := @F.EditKeyDown;
  F.Edit.AutoSelect := False;
  F.AllowToggle := True;
  SplitExt(AOldName, Base, Ext);
  // Select only the base name, so typing never wipes out the extension.
  F.BaseLen := UTF8Length(Base);
  OK := MakeButton(F, 'Rename', mrOk);
  OK.Default := True;
  Cancel := MakeButton(F, 'Cancel', mrCancel);
  Cancel.Cancel := True;
  F.ClientWidth := W;
  F.ClientHeight := Round(Em * 5.2) + PlaceButtonsRight(
    [OK, Cancel], W - Em, Round(Em * 5.2), 7 * Em, Em) + Em;
  F.OnShow := @F.FormShowEvent;
  Result := (F.ShowModal = mrOk) and (Trim(F.Edit.Text) <> '') and
    (F.Edit.Text <> AOldName);
  if Result then ANewName := F.Edit.Text;
end;

function TextDialog(const ATitle, APrompt: String; var AValue: String;
  AMask: Boolean): Boolean;
var
  F: TRenameForm;
  FormOwner: specialize TOwned<TRenameForm>;
  Em, W: Integer;
  OK, Cancel: TBitBtn;
  Lbl: TLabel;
begin
  F := FormOwner.Own(TRenameForm.CreateNew(Application));
  F.Caption := ATitle;
  F.BorderStyle := bsDialog;
  F.Position := poOwnerFormCenter;
  Em := DialogEm(F);
  W := 46 * Em;
  Lbl := TLabel.Create(F);
  Lbl.Parent := F;
  Lbl.Caption := APrompt;
  Lbl.SetBounds(Em, Em, W - 2 * Em, Round(Em * 1.4));
  F.Edit := TEdit.Create(F);
  F.Edit.Parent := F;
  F.Edit.Text := AValue;
  F.Edit.AutoSelect := False;
  if AMask then F.Edit.PasswordChar := '*';
  F.Edit.SetBounds(Em, Round(Em * 2.6), W - 2 * Em, Round(Em * 1.9));
  F.BaseLen := UTF8Length(AValue);
  OK := MakeButton(F, 'OK', mrOk);
  OK.Default := True;
  Cancel := MakeButton(F, 'Cancel', mrCancel);
  Cancel.Cancel := True;
  F.ClientWidth := W;
  F.ClientHeight := Round(Em * 5.2) + PlaceButtonsRight(
    [OK, Cancel], W - Em, Round(Em * 5.2), 7 * Em, Em) + Em;
  F.OnShow := @F.FormShowEvent;
  Result := F.ShowModal = mrOk;
  if Result then AValue := F.Edit.Text;
end;

{ ---------- copy / move ---------- }

type
  TCopyForm = class(TRenameForm)
  public
    IsMove: Boolean;
    Sources: TStrings;
    VerifyBox: TCheckBox;
    procedure BrowseClick(Sender: TObject);
    procedure DestChange(Sender: TObject);
  end;

procedure TCopyForm.BrowseClick(Sender: TObject);
var
  Dir, Start: String;
begin
  Start := '';
  if DirectoryExists(Edit.Text) then Start := Edit.Text;
  if SelectDirectory('Choose a folder', Start, Dir) then Edit.Text := Dir;
  Edit.SetFocus;
end;

{ For a move, the verify box counts only when something leaves its drive. }
procedure TCopyForm.DestChange(Sender: TObject);
var
  Dev: QWord;
  I: Integer;
  Copies: Boolean;
begin
  if not IsMove then Exit;
  Copies := True;
  if DirectoryExists(Edit.Text) then
  begin
    Dev := StatDev(Edit.Text);
    Copies := False;
    for I := 0 to Sources.Count - 1 do
      if StatDev(ExtractFileDir(ExcludeTrailingPathDelimiter(Sources[I]))) <>
        Dev then
      begin
        Copies := True;
        Break;
      end;
  end;
  VerifyBox.Enabled := Copies;
end;

function CopyDialog(const ATitle, APrompt: String; ASources: TStrings;
  AMove: Boolean; var ADest: String; var AVerify: Boolean;
  out AAsk: Boolean; out AChoice: TConflictChoice; ABrowse: Boolean): Boolean;
const
  Choices: array[1..3] of TConflictChoice = (ccOverwrite, ccSkip, ccKeepBoth);
var
  F: TCopyForm;
  FormOwner: specialize TOwned<TCopyForm>;
  Em, W, Y, LW, BW, BH: Integer;
  OK, Cancel, Browse: TBitBtn;
  Lbl, ExistsLbl: TLabel;
  Exists: TComboBox;
begin
  AAsk := True;
  AChoice := ccSkip;
  F := FormOwner.Own(TCopyForm.CreateNew(Application));
  F.Caption := ATitle;
  F.BorderStyle := bsDialog;
  F.Position := poOwnerFormCenter;
  F.IsMove := AMove;
  F.Sources := ASources;
  Em := DialogEm(F);
  W := 46 * Em;
  Lbl := TLabel.Create(F);
  Lbl.Parent := F;
  Lbl.Caption := APrompt;
  Lbl.SetBounds(Em, Em, W - 2 * Em, Round(Em * 1.4));
  F.Edit := TEdit.Create(F);
  F.Edit.Parent := F;
  F.Edit.Text := ADest;
  F.Edit.AutoSelect := False;
  F.Edit.SetBounds(Em, Round(Em * 2.6), W - 2 * Em, Round(Em * 1.9));
  F.BaseLen := UTF8Length(ADest);
  Y := F.Edit.Top + F.Edit.Height + Em;
  if ABrowse then
  begin
    Browse := MakeButton(F, 'Browse…', mrNone);
    Browse.OnClick := @F.BrowseClick;
    BW := ButtonWidth(Browse, 7 * Em);
    BH := ButtonHeight([Browse], Em);
    F.Edit.Width := W - 3 * Em - BW;
    Browse.SetBounds(W - Em - BW, F.Edit.Top + (F.Edit.Height - BH) div 2,
      BW, BH);
  end;

  F.VerifyBox := TCheckBox.Create(F);
  F.VerifyBox.Parent := F;
  F.VerifyBox.Caption := 'Verify each copy (read it back)';
  F.VerifyBox.Checked := AVerify;
  F.VerifyBox.SetBounds(Em, Y, W - 2 * Em, Round(Em * 1.6));
  Y := Y + F.VerifyBox.Height + Em;

  ExistsLbl := TLabel.Create(F);
  ExistsLbl.Parent := F;
  ExistsLbl.Caption := 'If a file exists:';
  LW := F.Canvas.TextWidth(ExistsLbl.Caption) + Em;
  Exists := TComboBox.Create(F);
  Exists.Parent := F;
  Exists.Style := csDropDownList;
  Exists.Items.Add('Ask');
  Exists.Items.Add('Overwrite');
  Exists.Items.Add('Skip');
  Exists.Items.Add('Keep both');
  Exists.ItemIndex := 0;
  Exists.SetBounds(Em + LW, Y, 14 * Em, Exists.Height);
  ExistsLbl.SetBounds(Em, Y + (Exists.Height - Round(Em * 1.4)) div
    2, LW, Round(Em * 1.4));
  ExistsLbl.FocusControl := Exists;
  Y := Y + Exists.Height + Em;

  OK := MakeButton(F, 'OK', mrOk);
  OK.Default := True;
  Cancel := MakeButton(F, 'Cancel', mrCancel);
  Cancel.Cancel := True;
  F.ClientWidth := W;
  F.ClientHeight := Y + PlaceButtonsRight([OK, Cancel], W - Em,
    Y, 7 * Em, Em) + Em;
  F.Edit.OnChange := @F.DestChange;
  F.DestChange(nil);
  F.OnShow := @F.FormShowEvent;
  Result := F.ShowModal = mrOk;
  if Result then
  begin
    ADest := F.Edit.Text;
    // A greyed box (a rename) leaves the setting as it was.
    if F.VerifyBox.Enabled then AVerify := F.VerifyBox.Checked;
    AAsk := Exists.ItemIndex <= 0;
    if not AAsk then AChoice := Choices[Exists.ItemIndex];
  end;
end;

procedure VerifyResultsDialog(const ATitle, ASummary: String;
  AItems: TStrings; const AStatus: array of String);
var
  F: TForm;
  Em, W, H, BH, I, Bad, Rows, HeadH: Integer;
  Head: TPaintBox;
  Lbl: TLabel;
  List: TListBox;
  CloseBtn: TBitBtn;
  D: TVerifyDrawer;
begin
  F := TForm.CreateNew(Application);
  D := TVerifyDrawer.Create;
  try
    F.Caption := ATitle;
    F.BorderStyle := bsSizeable;
    F.Position := poOwnerFormCenter;
    Em := DialogEm(F);
    D.Em := Em;
    SetLength(D.Status, Length(AStatus));
    for I := 0 to High(AStatus) do D.Status[I] := AStatus[I];
    Bad := 0;
    for I := 0 to AItems.Count - 1 do if PtrInt(AItems.Objects[I]) <> 0 then
        Inc(Bad);
    W := 48 * Em;
    HeadH := 3 * Em;
    // The whole check's outcome: one big mark and the summary beside it.
    Head := TPaintBox.Create(F);
    Head.Parent := F;
    Head.SetBounds(Em, Em, HeadH, HeadH);
    Head.Tag := Ord(Bad = 0);
    Head.OnPaint := @D.PaintHead;
    Lbl := TLabel.Create(F);
    Lbl.Parent := F;
    Lbl.Font.Style := [fsBold];
    Lbl.Font.Height := -Round(Em * 1.2);
    Lbl.Caption := ASummary;
    Lbl.AutoSize := True;
    Lbl.Left := 2 * Em + HeadH;
    Lbl.Top := Em + (HeadH - Lbl.Height) div 2;
    List := TListBox.Create(F);
    List.Parent := F;
    List.Style := lbOwnerDrawFixed;
    List.ItemHeight := Round(Em * 2.2);
    List.Items.Assign(AItems);
    D.List := List;
    List.OnDrawItem := @D.DrawItem;
    CloseBtn := MakeButton(F, 'Close', mrClose);
    CloseBtn.Cancel := True;
    CloseBtn.Default := True;
    BH := ButtonHeight([CloseBtn], Em);
    Rows := Max(3, Min(AItems.Count, 12));
    H := 2 * Em + HeadH + Rows * List.ItemHeight + 4 + Em + BH + Em;
    PlaceButtonsRight([CloseBtn], W - Em, H - Em - BH, 8 * Em, Em);
    List.SetBounds(Em, 2 * Em + HeadH, W - 2 * Em, H - 4 * Em - HeadH - BH);
    F.ClientWidth := W;
    F.ClientHeight := H;
    // Anchored once the window has its size (see ConfirmListDialog).
    List.Anchors := [akLeft, akTop, akRight, akBottom];
    CloseBtn.Anchors := [akRight, akBottom];
    F.Constraints.MinWidth := 30 * Em;
    F.Constraints.MinHeight := 14 * Em;
    F.ActiveControl := CloseBtn;
    F.ShowModal;
  finally
    F.Free;
    D.Free;
  end;
end;

initialization
  GetDefaultBitBtnGlyph := @SizedButtonGlyph;

end.
