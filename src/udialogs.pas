unit uDialogs;

{ Small code-built dialogs: rename, overwrite conflict, compress options and a
  confirm-with-preview list. Each is laid out from the font height, like the
  main window. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, StdCtrls, ExtCtrls, Graphics, LCLType,
  Buttons, Dialogs, LazUTF8, uUtils, uJobs, uArchive;

function RenameDialog(const AOldName: string; out ANewName: string): Boolean;
{ A wide single-line prompt (LCL's InputQuery is too narrow for paths). }
function TextDialog(const ATitle, APrompt: string; var AValue: string;
  AMask: Boolean = False): Boolean;
function ConflictDialog(const ADest: string; out AApplyAll: Boolean): TConflictChoice;
function CompressDialog(var AOpts: TCompressOptions): Boolean;
function ConfirmListDialog(const ATitle, AIntro: string; AItems: TStrings;
  const AOkCaption: string): Boolean;

function DialogEm(AForm: TForm): Integer;

{ A dialog button with the usual icon for its result (a tick for OK, a cross
  for Cancel …); results without a usual icon get none. }
function MakeButton(AParent: TWinControl; const ACaption: string; AResult: TModalResult): TBitBtn;

{ MessageDlg with icons on its buttons. GTK2 draws LCL's MessageDlg natively,
  with text-only buttons; this uses LCL's own dialog, whose buttons carry the
  Yes / No / OK / Cancel icons. Units that list uDialogs after Dialogs get
  these instead of Dialogs' versions. }
function MessageDlg(const AMsg: string; ADlgType: TMsgDlgType;
  AButtons: TMsgDlgButtons; AHelpCtx: Longint): TModalResult; overload;
function MessageDlg(const ACaption, AMsg: string; ADlgType: TMsgDlgType;
  AButtons: TMsgDlgButtons; AHelpCtx: Longint): TModalResult; overload;

implementation

function MessageDlg(const AMsg: string; ADlgType: TMsgDlgType;
  AButtons: TMsgDlgButtons; AHelpCtx: Longint): TModalResult;
begin
  Result := MessageDlg('', AMsg, ADlgType, AButtons, AHelpCtx);
end;

function MessageDlg(const ACaption, AMsg: string; ADlgType: TMsgDlgType;
  AButtons: TMsgDlgButtons; AHelpCtx: Longint): TModalResult;
var
  F: TForm;
begin
  F := Dialogs.CreateMessageDialog(AMsg, ADlgType, AButtons);
  try
    if ACaption <> '' then F.Caption := ACaption;
    F.Position := poOwnerFormCenter;
    Result := F.ShowModal;
  finally
    F.Free;
  end;
end;

function DialogEm(AForm: TForm): Integer;
begin
  AForm.Scaled := False;
  if Application.MainForm <> nil then
    AForm.Font.Assign(Application.MainForm.Font);
  AForm.Canvas.Font := AForm.Font;
  Result := Max(10, AForm.Canvas.TextHeight('Ag'));
end;

function MakeButton(AParent: TWinControl; const ACaption: string; AResult: TModalResult): TBitBtn;
begin
  Result := TBitBtn.Create(AParent);
  Result.Parent := AParent;
  // Kind brings the icon (and its own caption and result, replaced below).
  case AResult of
    mrOK: Result.Kind := bkOK;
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

{ ---------- rename ---------- }

type
  TRenameForm = class(TForm)
  public
    AllowToggle: Boolean;
    BaseLen: Integer;
    Edit: TEdit;
    procedure ApplySelection(Data: PtrInt);
    procedure EditKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormShowEvent(Sender: TObject);
  end;

procedure TRenameForm.ApplySelection(Data: PtrInt);
begin
  if Edit.CanFocus then Edit.SetFocus;
  Edit.SelStart := 0;
  Edit.SelLength := BaseLen;
end;

procedure TRenameForm.EditKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_F2) and AllowToggle then
  begin
    // Second F2 selects the whole name, a third goes back to the base.
    if Edit.SelLength = BaseLen then
      Edit.SelectAll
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
  Em, W, Y, LW, RowH: Integer;
  NameEdit, PassEdit, SplitEdit: TEdit;
  FormatBox, LevelBox: TComboBox;
  OK, Cancel: TBitBtn;

  procedure AddLabel(const S: string);
  var
    L: TLabel;
  begin
    L := TLabel.Create(F);
    L.Parent := F;
    L.Caption := S;
    L.SetBounds(Em, Y + Em div 4, LW, RowH);
  end;

begin
  F := TForm.CreateNew(Application);
  try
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

    OK := MakeButton(F, 'Compress', mrOK);
    OK.Default := True;
    Cancel := MakeButton(F, 'Cancel', mrCancel);
    Cancel.Cancel := True;
    Cancel.SetBounds(W - Em - 7 * Em, Y, 7 * Em, Em * 2);
    OK.SetBounds(W - 2 * Em - 14 * Em, Y, 7 * Em, Em * 2);
    F.ClientWidth := W;
    F.ClientHeight := Y + Em * 3;

    Result := F.ShowModal = mrOK;
    if Result then
    begin
      AOpts.Format := FormatBox.Text;
      AOpts.ArchiveName := Trim(NameEdit.Text);
      // keep the name's extension in step with the chosen format
      if LowerCase(ExtractFileExt(AOpts.ArchiveName)) <> '.' + AOpts.Format then
        AOpts.ArchiveName := ChangeFileExt(AOpts.ArchiveName, '') + '.' + AOpts.Format;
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
  finally
    F.Free;
  end;
end;

{ ---------- confirm with preview ---------- }

function ConfirmListDialog(const ATitle, AIntro: string; AItems: TStrings;
  const AOkCaption: string): Boolean;
var
  F: TForm;
  Em, W, H: Integer;
  Lbl: TLabel;
  Memo: TMemo;
  OK, Cancel: TBitBtn;
begin
  F := TForm.CreateNew(Application);
  try
    F.Caption := ATitle;
    F.BorderStyle := bsDialog;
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
    Memo.SetBounds(Em, Em * 4 + Em div 2, W - 2 * Em, H - Em * 9);
    OK := MakeButton(F, AOkCaption, mrOK);
    Cancel := MakeButton(F, 'Cancel', mrCancel);
    Cancel.Cancel := True;
    Cancel.Default := True;
    Cancel.SetBounds(W - Em - 8 * Em, H - Em * 3, 8 * Em, Em * 2);
    OK.SetBounds(W - 2 * Em - 16 * Em, H - Em * 3, 8 * Em, Em * 2);
    F.ClientWidth := W;
    F.ClientHeight := H;
    Result := F.ShowModal = mrOK;
  finally
    F.Free;
  end;
end;

{ ---------- conflict ---------- }

function ConflictDialog(const ADest: string; out AApplyAll: Boolean): TConflictChoice;
const
  Caps: array[0..3] of string = ('Overwrite', 'Skip', 'Keep both', 'Cancel');
  Res: array[0..3] of TModalResult = (mrYes, mrNo, mrRetry, mrCancel);
var
  F: TForm;
  Em, W, Y, BW: Integer;
  Lbl, Info: TLabel;
  All: TCheckBox;
  B: array[0..3] of TBitBtn;
  I: Integer;
  MR: TModalResult;
begin
  AApplyAll := False;
  F := TForm.CreateNew(Application);
  try
    F.Caption := 'File already exists';
    F.BorderStyle := bsDialog;
    F.Position := poOwnerFormCenter;
    Em := DialogEm(F);
    W := 40 * Em;
    Lbl := TLabel.Create(F);
    Lbl.Parent := F;
    Lbl.WordWrap := True;
    Lbl.AutoSize := False;
    Lbl.Caption := ExtractFileName(ADest) + ' already exists in ' + ExtractFileDir(ADest) + '.';
    Lbl.SetBounds(Em, Em, W - 2 * Em, Em * 3);
    Info := TLabel.Create(F);
    Info.Parent := F;
    if FileExists(ADest) then
      Info.Caption := 'Existing: ' + FormatSize(FileSizeOf(ADest)) + ', modified ' +
        FormatDateTime('yyyy-mm-dd hh:nn', FileDateToDateTime(FileAge(ADest)))
    else
      Info.Caption := '';
    Info.SetBounds(Em, Em * 4 + Em div 2, W - 2 * Em, Round(Em * 1.4));
    All := TCheckBox.Create(F);
    All.Parent := F;
    All.Caption := 'Do this for all remaining conflicts';
    All.SetBounds(Em, Em * 6 + Em div 2, W - 2 * Em, Round(Em * 1.6));
    Y := Em * 9;
    BW := (W - 5 * Em) div 4;
    for I := 0 to 3 do
    begin
      B[I] := MakeButton(F, Caps[I], Res[I]);
      B[I].SetBounds(Em + I * (BW + Em), Y, BW, Em * 2);
    end;
    B[1].Default := True;
    B[3].Cancel := True;
    F.ClientWidth := W;
    F.ClientHeight := Y + Em * 3;
    MR := F.ShowModal;
    AApplyAll := All.Checked;
    case MR of
      mrYes: Result := ccOverwrite;
      mrNo: Result := ccSkip;
      mrRetry: Result := ccKeepBoth;
    else
      Result := ccCancel;
    end;
  finally
    F.Free;
  end;
end;

function RenameDialog(const AOldName: string; out ANewName: string): Boolean;
var
  F: TRenameForm;
  Em, W: Integer;
  OK, Cancel: TBitBtn;
  Lbl: TLabel;
  Base, Ext: string;
begin
  ANewName := AOldName;
  F := TRenameForm.CreateNew(Application);
  try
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
    OK := MakeButton(F, 'Rename', mrOK);
    OK.Default := True;
    Cancel := MakeButton(F, 'Cancel', mrCancel);
    Cancel.Cancel := True;
    Cancel.SetBounds(W - Em - 7 * Em, Round(Em * 5.2), 7 * Em, Round(Em * 2));
    OK.SetBounds(W - 2 * Em - 14 * Em, Round(Em * 5.2), 7 * Em, Round(Em * 2));
    F.ClientWidth := W;
    F.ClientHeight := Round(Em * 8);
    F.OnShow := @F.FormShowEvent;
    Result := (F.ShowModal = mrOK) and (Trim(F.Edit.Text) <> '') and (F.Edit.Text <> AOldName);
    if Result then
      ANewName := F.Edit.Text;
  finally
    F.Free;
  end;
end;

function TextDialog(const ATitle, APrompt: string; var AValue: string; AMask: Boolean): Boolean;
var
  F: TRenameForm;
  Em, W: Integer;
  OK, Cancel: TBitBtn;
  Lbl: TLabel;
begin
  F := TRenameForm.CreateNew(Application);
  try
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
    OK := MakeButton(F, 'OK', mrOK);
    OK.Default := True;
    Cancel := MakeButton(F, 'Cancel', mrCancel);
    Cancel.Cancel := True;
    Cancel.SetBounds(W - Em - 7 * Em, Round(Em * 5.2), 7 * Em, Round(Em * 2));
    OK.SetBounds(W - 2 * Em - 14 * Em, Round(Em * 5.2), 7 * Em, Round(Em * 2));
    F.ClientWidth := W;
    F.ClientHeight := Round(Em * 8);
    F.OnShow := @F.FormShowEvent;
    Result := F.ShowModal = mrOK;
    if Result then
      AValue := F.Edit.Text;
  finally
    F.Free;
  end;
end;

end.
