unit uPathEdit;

{ A text field holding a folder's path, whose right-click menu also has
  "Paste into Folder": it pastes the files on the clipboard into that folder.

  On GTK2 the command is added to the field's native menu, which is built
  each time it opens. Elsewhere the native menu cannot be added to, so an
  LCL menu with the usual editing commands takes its place. }

{$mode objfpc}{$H+}

interface

uses
  Classes, StdCtrls, Menus;

type
  TCanPasteEvent = function: Boolean of object;

  TPathEdit = class(TEdit)
  private
    FOnCanPasteInto: TCanPasteEvent;
    FOnPasteInto: TNotifyEvent;
    {$IFNDEF LCLGTK2}
    FMenu: TPopupMenu;
    FUndoItem, FCutItem, FCopyItem, FPasteItem, FDeleteItem,
    FAllItem, FIntoItem: TMenuItem;
    function AddItem(const ACaption: String;
      AOnClick: TNotifyEvent): TMenuItem;
    procedure AllClick(Sender: TObject);
    procedure CopyClick(Sender: TObject);
    procedure CutClick(Sender: TObject);
    procedure DeleteClick(Sender: TObject);
    procedure IntoClick(Sender: TObject);
    procedure MenuPopup(Sender: TObject);
    procedure PasteClick(Sender: TObject);
    procedure UndoClick(Sender: TObject);
    {$ENDIF}

  protected
    {$IFDEF LCLGTK2}
    procedure CreateWnd; override;
    {$ENDIF}

  public
    {$IFNDEF LCLGTK2}
    constructor Create(AOwner: TComponent); override;
    {$ENDIF}
    function CanPasteInto: Boolean;
    procedure PasteInto;
    { Whether the field names a folder to paste into; asked as the menu
      opens. }
    property OnCanPasteInto: TCanPasteEvent
      read FOnCanPasteInto write FOnCanPasteInto;
    property OnPasteInto: TNotifyEvent read FOnPasteInto write FOnPasteInto;
  end;

implementation

{$IFDEF LCLGTK2}
uses
  glib2, gtk2, Gtk2Def, Gtk2Proc;
{$ELSE}
uses
  Clipbrd, uMenuItems;
{$ENDIF}

const
  PasteIntoCaption = 'Paste into Folder';

function TPathEdit.CanPasteInto: Boolean;
begin
  Result := Assigned(FOnPasteInto) and
    (not Assigned(FOnCanPasteInto) or FOnCanPasteInto());
end;

procedure TPathEdit.PasteInto;
begin
  if CanPasteInto then FOnPasteInto(Self);
end;

{$IFDEF LCLGTK2}

procedure ItemActivate(Item: PGtkWidget; Data: gpointer); cdecl;
begin
  TPathEdit(Data).PasteInto;
end;

{ The field's own menu, built just before it opens. }
procedure PopulatePopup(Entry: PGtkWidget; Menu: PGtkWidget;
  Data: gpointer); cdecl;
var
  Item: PGtkWidget;
begin
  Item := gtk_separator_menu_item_new;
  gtk_widget_show(Item);
  gtk_menu_shell_append(PGtkMenuShell(Menu), Item);
  Item := gtk_menu_item_new_with_label(PasteIntoCaption);
  gtk_widget_set_sensitive(Item, TPathEdit(Data).CanPasteInto);
  g_signal_connect(PGObject(Item), 'activate', TGCallback(@ItemActivate), Data);
  gtk_widget_show(Item);
  gtk_menu_shell_append(PGtkMenuShell(Menu), Item);
end;

procedure TPathEdit.CreateWnd;
var
  Info: PWidgetInfo;
begin
  inherited CreateWnd;
  Info := GetWidgetInfo(PGtkWidget(Handle));
  if (Info <> nil) and (Info^.CoreWidget <> nil) and
    GTK_IS_ENTRY(Info^.CoreWidget) then
    g_signal_connect(PGObject(Info^.CoreWidget), 'populate-popup',
      TGCallback(@PopulatePopup), Self);
end;

{$ELSE}

constructor TPathEdit.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FMenu := TPopupMenu.Create(Self);
  FMenu.OnPopup := @MenuPopup;
  FUndoItem := AddItem('&Undo', @UndoClick);
  AddItem('-', nil);
  FCutItem := AddItem('Cu&t', @CutClick);
  FCopyItem := AddItem('&Copy', @CopyClick);
  FPasteItem := AddItem('&Paste', @PasteClick);
  FDeleteItem := AddItem('&Delete', @DeleteClick);
  AddItem('-', nil);
  FAllItem := AddItem('Select &All', @AllClick);
  AddItem('-', nil);
  FIntoItem := AddItem(PasteIntoCaption, @IntoClick);
  PopupMenu := FMenu;
end;

function TPathEdit.AddItem(const ACaption: String;
  AOnClick: TNotifyEvent): TMenuItem;
begin
  Result := NewMenuItem(FMenu);
  Result.Caption := ACaption;
  Result.OnClick := AOnClick;
  FMenu.Items.Add(Result);
end;

procedure TPathEdit.AllClick(Sender: TObject);
begin
  SelectAll;
end;

procedure TPathEdit.CopyClick(Sender: TObject);
begin
  CopyToClipboard;
end;

procedure TPathEdit.CutClick(Sender: TObject);
begin
  CutToClipboard;
end;

procedure TPathEdit.DeleteClick(Sender: TObject);
begin
  SelText := '';
end;

procedure TPathEdit.IntoClick(Sender: TObject);
begin
  PasteInto;
end;

procedure TPathEdit.MenuPopup(Sender: TObject);
begin
  // As the native menu does: the commands act on the focused field.
  if CanFocus and not Focused then SetFocus;
  FUndoItem.Enabled := CanUndo;
  FCutItem.Enabled := SelLength > 0;
  FCopyItem.Enabled := SelLength > 0;
  FPasteItem.Enabled := Clipboard.HasFormat(CF_Text);
  FDeleteItem.Enabled := SelLength > 0;
  FAllItem.Enabled := Text <> '';
  FIntoItem.Enabled := CanPasteInto;
end;

procedure TPathEdit.PasteClick(Sender: TObject);
begin
  PasteFromClipboard;
end;

procedure TPathEdit.UndoClick(Sender: TObject);
begin
  Undo;
end;

{$ENDIF}

end.
