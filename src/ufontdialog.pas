unit uFontDialog;

{ The Font dialog: the family and the size of the text in myfi's windows.
  Adapted from OpenWP's Font dialog.

  The family list shows every font name drawn in that font.  Typing in the box
  above the list jumps to the first font that starts with what was typed (the
  list scrolls and highlights it); a click copies the name into the box.  The
  size is a drop-down that can also be typed into.  A line at the bottom
  previews the choice.  Default goes back to the system's font.  Built in
  code, laid out from the font height like the rest of myfi. }

{$mode objfpc}{$H+}
{$codepage utf8}
// Literals such as ' — ' are UTF-8: without the directive above they were
// re-encoded as Latin-1 when joined to a file name (the title-bar mojibake).
// The joins now pass through UnicodeString; that round trip is lossless.
{$WARN 4104 OFF}{$WARN 4105 OFF}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, StdCtrls, ExtCtrls, Graphics, LCLType;

{ AName and ASize hold the current choice and receive the new one; '' and 0
  mean the system's font.  ADefaultSize is the system's size, shown when
  ASize is 0.  True on OK. }
function AskFont(var AName: string; var ASize: Integer; ADefaultSize: Integer): Boolean;

{ The installed font families, sorted, without duplicates and without the
  vertical "@" variants some systems list. }
procedure CollectFontFamilies(AList: TStringList);

implementation

uses
  uDialogs;

const
  Points: array[0..16] of Integer =
    (6, 7, 8, 9, 10, 11, 12, 13, 14, 16, 18, 20, 22, 24, 28, 32, 36);
  MinSize = 6;
  MaxSize = 48;
  ListPt = 13;           { size of the names in the list }
  PreviewText = 'AaBbCc 0123 — Documents, Pictures';

type
  TFontForm = class(TForm)
  private
    FDefaultSize: Integer;
    FFamilyEdit: TEdit;
    FList: TListBox;
    FPreview: TLabel;
    FSize: TComboBox;
    FUpdating: Boolean;
    procedure DefaultClick(Sender: TObject);
    procedure DrawFontItem(Control: TWinControl; Index: Integer; ARect: TRect;
      State: TOwnerDrawState);
    procedure FamilyTyped(Sender: TObject);
    procedure FormShown(Sender: TObject);
    procedure ListClicked(Sender: TObject);
    procedure SizeChanged(Sender: TObject);
    procedure UpdatePreview;
  public
    IsDefault: Boolean;
    constructor Make(const AName: string; ASize, ADefaultSize: Integer);
    function ChosenSize: Integer;
    property FamilyText: TEdit read FFamilyEdit;
  end;

procedure CollectFontFamilies(AList: TStringList);
var
  I: Integer;
  Name: string;
begin
  AList.CaseSensitive := False;
  AList.Sorted := True;
  AList.Duplicates := dupIgnore;
  for I := 0 to Screen.Fonts.Count - 1 do
  begin
    Name := Trim(Screen.Fonts[I]);
    if (Name <> '') and (Name[1] <> '@') then
      AList.Add(Name);
  end;
end;

constructor TFontForm.Make(const AName: string; ASize, ADefaultSize: Integer);
var
  Em, W, Y, RowH, BtnW, ListH: Integer;
  Lbl, SizeLbl: TLabel;
  Ok, Cancel, Def: TButton;
  Families: TStringList;
  I: Integer;
begin
  inherited CreateNew(nil);
  FUpdating := True;
  FDefaultSize := ADefaultSize;
  Caption := 'Font';
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu];
  if Application.MainForm <> nil then
    Position := poMainFormCenter
  else
    Position := poScreenCenter;
  Em := DialogEm(Self);
  RowH := Round(Em * 1.9);
  W := Em * 30;
  Y := Em;

  Lbl := TLabel.Create(Self);
  Lbl.Parent := Self;
  Lbl.Caption := 'Font (type to find it):';
  Lbl.SetBounds(Em, Y, W - 2 * Em, Em + 4);
  Inc(Y, Em + Em div 2);
  FFamilyEdit := TEdit.Create(Self);
  FFamilyEdit.Parent := Self;
  FFamilyEdit.SetBounds(Em, Y, W - 2 * Em, RowH);
  FFamilyEdit.Text := AName;
  FFamilyEdit.OnChange := @FamilyTyped;
  Inc(Y, RowH + Em div 2);

  FList := TListBox.Create(Self);
  FList.Parent := Self;
  FList.Style := lbOwnerDrawFixed;
  FList.Canvas.Font.Size := ListPt;
  FList.ItemHeight := Max(RowH, FList.Canvas.TextHeight('Ag') + 10);
  ListH := FList.ItemHeight * 9 + 4;
  FList.SetBounds(Em, Y, W - 2 * Em, ListH);
  Families := TStringList.Create;
  try
    CollectFontFamilies(Families);
    FList.Items.Assign(Families);
  finally
    Families.Free;
  end;
  FList.OnDrawItem := @DrawFontItem;
  FList.OnClick := @ListClicked;
  Inc(Y, ListH + Em);

  SizeLbl := TLabel.Create(Self);
  SizeLbl.Parent := Self;
  SizeLbl.Caption := 'Size:';
  SizeLbl.SetBounds(Em, Y, Em * 8, Em + 4);
  FSize := TComboBox.Create(Self);
  FSize.Parent := Self;
  FSize.Style := csDropDown;
  FSize.AutoComplete := True;
  FSize.DropDownCount := 17;
  for I := Low(Points) to High(Points) do
    FSize.Items.Add(IntToStr(Points[I]));
  FSize.SetBounds(Em, Y + Em + Em div 2, Em * 7, RowH);
  if ASize > 0 then
    FSize.Text := IntToStr(ASize)
  else
    FSize.Text := IntToStr(ADefaultSize);
  FSize.OnChange := @SizeChanged;

  FPreview := TLabel.Create(Self);
  FPreview.Parent := Self;
  FPreview.AutoSize := False;
  FPreview.Alignment := taCenter;
  FPreview.Layout := tlCenter;
  FPreview.Caption := PreviewText;
  FPreview.Color := clWindow;
  FPreview.Transparent := False;
  FPreview.SetBounds(Em * 9, Y, W - Em * 10, Em * 4);
  Inc(Y, Em * 4 + Em);

  BtnW := Em * 7;
  Def := TButton.Create(Self);
  Def.Parent := Self;
  Def.Caption := 'Default';
  Def.SetBounds(Em, Y, BtnW, RowH);
  Def.OnClick := @DefaultClick;
  Ok := TButton.Create(Self);
  Ok.Parent := Self;
  Ok.Caption := 'OK';
  Ok.ModalResult := mrOk;
  Ok.Default := True;
  Ok.SetBounds(W - 2 * BtnW - 2 * Em + Em div 2, Y, BtnW, RowH);
  Cancel := TButton.Create(Self);
  Cancel.Parent := Self;
  Cancel.Caption := 'Cancel';
  Cancel.ModalResult := mrCancel;
  Cancel.Cancel := True;
  Cancel.SetBounds(W - BtnW - Em, Y, BtnW, RowH);
  Inc(Y, RowH + Em);

  ClientWidth := W;
  ClientHeight := Y;
  { Anchored only now that the form has its size, or the anchors would
    keep the distances to the form's initial, smaller edges. }
  FFamilyEdit.Anchors := [akLeft, akTop, akRight];
  FList.Anchors := [akLeft, akTop, akRight, akBottom];
  SizeLbl.Anchors := [akLeft, akBottom];
  FSize.Anchors := [akLeft, akBottom];
  FPreview.Anchors := [akLeft, akRight, akBottom];
  Def.Anchors := [akLeft, akBottom];
  Ok.Anchors := [akRight, akBottom];
  Cancel.Anchors := [akRight, akBottom];
  Constraints.MinWidth := W;
  Constraints.MinHeight := Y - ListH + FList.ItemHeight * 3;

  IsDefault := False;
  FUpdating := False;
  FamilyTyped(nil);
  OnShow := @FormShown;
  ActiveControl := FFamilyEdit;
end;

function TFontForm.ChosenSize: Integer;
begin
  Result := StrToIntDef(Trim(FSize.Text), 0);
  if Result <> 0 then
    Result := EnsureRange(Result, MinSize, MaxSize);
end;

procedure TFontForm.DefaultClick(Sender: TObject);
begin
  IsDefault := True;
  ModalResult := mrOk;
end;

procedure TFontForm.DrawFontItem(Control: TWinControl; Index: Integer; ARect: TRect;
  State: TOwnerDrawState);
var
  C: TCanvas;
  FontName: string;
begin
  C := FList.Canvas;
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
  FontName := FList.Items[Index];
  C.Font.Name := FontName;
  C.Font.Size := ListPt;
  C.Brush.Style := bsClear;
  C.TextOut(ARect.Left + 6, ARect.Top + (ARect.Bottom - ARect.Top - C.TextHeight('Ag')) div 2,
    FontName);
end;

{ Typing: highlight the first font that starts with the text. }
procedure TFontForm.FamilyTyped(Sender: TObject);
var
  I, Found: Integer;
  Typed: string;
begin
  if FUpdating then
    Exit;
  IsDefault := False;
  Typed := LowerCase(Trim(FFamilyEdit.Text));
  Found := -1;
  if Typed <> '' then
    for I := 0 to FList.Items.Count - 1 do
      if Pos(Typed, LowerCase(FList.Items[I])) = 1 then
      begin
        Found := I;
        Break;
      end;
  FUpdating := True;
  try
    FList.ItemIndex := Found;
    if Found >= 0 then
      FList.TopIndex := Found;
  finally
    FUpdating := False;
  end;
  UpdatePreview;
end;

{ The list can only scroll to the current font once it is on screen. }
procedure TFontForm.FormShown(Sender: TObject);
begin
  FamilyTyped(nil);
end;

{ Clicking: the name goes into the box. }
procedure TFontForm.ListClicked(Sender: TObject);
begin
  if FUpdating or (FList.ItemIndex < 0) then
    Exit;
  IsDefault := False;
  FUpdating := True;
  try
    FFamilyEdit.Text := FList.Items[FList.ItemIndex];
  finally
    FUpdating := False;
  end;
  UpdatePreview;
end;

procedure TFontForm.SizeChanged(Sender: TObject);
begin
  UpdatePreview;
end;

procedure TFontForm.UpdatePreview;
var
  FontName: string;
  Pt: Integer;
begin
  FontName := Trim(FFamilyEdit.Text);
  if FontName <> '' then
    FPreview.Font.Name := FontName
  else
    FPreview.Font.Name := 'default';
  Pt := ChosenSize;
  if Pt = 0 then
    Pt := FDefaultSize;
  FPreview.Font.Size := EnsureRange(Pt, MinSize, 28);   { must fit its box }
end;

function AskFont(var AName: string; var ASize: Integer; ADefaultSize: Integer): Boolean;
var
  F: TFontForm;
  NewSize: Integer;
begin
  Result := False;
  F := TFontForm.Make(AName, ASize, ADefaultSize);
  try
    if F.ShowModal <> mrOk then
      Exit;
    if F.IsDefault then
    begin
      AName := '';
      ASize := 0;
    end
    else
    begin
      AName := Trim(F.FamilyText.Text);
      NewSize := F.ChosenSize;
      { The system's own size is kept as "default", so it follows the system. }
      if NewSize = ADefaultSize then
        NewSize := 0;
      ASize := NewSize;
    end;
    Result := True;
  finally
    F.Free;
  end;
end;

end.
