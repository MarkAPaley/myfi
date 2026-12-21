unit uEditMenuFix;

{ Makes Cut, Copy, Paste and Delete in a text field's own right-click menu
  work on GTK2.

  When that menu opens, the field loses the keyboard focus, and the LCL's
  focus-out handler clears the field's selection (it keeps it aside to put
  back on focus-in, so an unfocused field shows none). The menu's commands
  then find nothing selected: Copy copied nothing, Cut and Delete did nothing.
  Ctrl+C was fine: the focus never moves.

  So while a field's own menu is open, its selection is put back as soon as
  the LCL has cleared it. When the menu closes, before the command chosen
  runs, the LCL forgets what it kept: its focus-in handler would otherwise
  put that back over what a Cut or Paste just did. The field then keeps the
  cursor and selection the command left.

  InstallEditMenuFix hooks every text field in the program, dialogs too, the
  first time it gets the focus. Elsewhere than GTK2 it does nothing. }

{$mode objfpc}{$H+}

interface

procedure InstallEditMenuFix;

implementation

{$IFDEF LCLGTK2}
uses
  Classes, Controls, StdCtrls, Forms, glib2, gdk2, gtk2, Gtk2Def, Gtk2Proc;

const
  HookedKey = 'editmenufix-hooked';
  MenuKey = 'editmenufix-menu-open';

type
  THook = class
    procedure ActiveChanged(Sender: TObject; LastControl: TControl);
  end;

var
  Hook: THook = nil;

function MenuOpen(AEntry: PGtkWidget): Boolean;
begin
  Result := g_object_get_data(PGObject(AEntry), MenuKey) <> nil;
end;

procedure SetMenuOpen(AEntry: PGtkWidget; AOpen: Boolean);
begin
  if AOpen then
    g_object_set_data(PGObject(AEntry), MenuKey, Pointer(1))
  else
    g_object_set_data(PGObject(AEntry), MenuKey, nil);
end;

{ Tells the LCL where the cursor and selection are now, for it to put back. }
procedure SyncInfo(AEntry: PGtkWidget);
var
  Info: PWidgetInfo;
  A, B: gint;
begin
  Info := GetWidgetInfo(AEntry);
  if Info = nil then Exit;
  A := 0; B := 0;
  if not gtk_editable_get_selection_bounds(PGtkEditable(AEntry), @A, @B) then
  begin
    A := gtk_editable_get_position(PGtkEditable(AEntry));
    B := A;
  end;
  if A <= B then Info^.CursorPos := A else Info^.CursorPos := B;
  Info^.SelLength := Abs(B - A);
end;

{ Some time after the menu closed: if the field did not get the focus back
  (the menu was dismissed by a click elsewhere), it shows no selection,
  like any other unfocused field. }
function MenuClosedLater(Data: gpointer): gboolean; cdecl;
var
  Entry: PGtkWidget;
  P: gint;
begin
  Result := False;    // once
  Entry := PGtkWidget(Data);
  if MenuOpen(Entry) and not gtk_widget_has_focus(Entry) then
  begin
    SetMenuOpen(Entry, False);
    SyncInfo(Entry);
    P := gtk_editable_get_position(PGtkEditable(Entry));
    gtk_editable_select_region(PGtkEditable(Entry), P, P);
  end;
  g_object_unref(PGObject(Entry));
end;

procedure MenuDeactivate(Menu: PGtkWidget; Data: gpointer); cdecl;
var
  Info: PWidgetInfo;
begin
  // The selection is back in the field: nothing for the LCL to restore (it
  // restores only a cursor or selection away from the start).
  Info := GetWidgetInfo(Data);
  if Info <> nil then
  begin
    Info^.CursorPos := 0;
    Info^.SelLength := 0;
  end;
  // The command chosen runs straight after this: look again once it has.
  g_object_ref(PGObject(Data));
  g_timeout_add(250, @MenuClosedLater, Data);
end;

{ The field's own menu, built just before it opens: the selection is still
  there. }
procedure PopulatePopup(Entry: PGtkWidget; Menu: PGtkWidget; Data: gpointer); cdecl;
begin
  SetMenuOpen(Entry, True);
  g_signal_connect(PGObject(Menu), 'deactivate', TGCallback(@MenuDeactivate), Entry);
end;

{ Runs after the LCL's own focus-out handler, which cleared the selection. }
function FocusOutAfter(Entry: PGtkWidget; Event: PGdkEventFocus; Data: gpointer): gboolean; cdecl;
var
  Info: PWidgetInfo;
begin
  Result := False;
  if not MenuOpen(Entry) then Exit;
  Info := GetWidgetInfo(Entry);
  if (Info <> nil) and (Info^.SelLength > 0) then
    gtk_editable_select_region(PGtkEditable(Entry), Info^.CursorPos,
      Info^.CursorPos + Info^.SelLength);
end;

{ The field has the focus back: its menu is done with. }
function FocusIn(Entry: PGtkWidget; Event: PGdkEventFocus; Data: gpointer): gboolean; cdecl;
begin
  Result := False;
  if not MenuOpen(Entry) then Exit;
  SetMenuOpen(Entry, False);
  SyncInfo(Entry);
end;

procedure HookEdit(AEdit: TCustomEdit);
var
  Info: PWidgetInfo;
  Entry: PGtkWidget;
begin
  if (AEdit is TCustomMemo) or not AEdit.HandleAllocated then Exit;
  Info := GetWidgetInfo(PGtkWidget(AEdit.Handle));
  if Info = nil then Exit;
  Entry := Info^.CoreWidget;
  if (Entry = nil) or not GTK_IS_ENTRY(Entry) then Exit;
  if g_object_get_data(PGObject(Entry), HookedKey) <> nil then Exit;
  g_object_set_data(PGObject(Entry), HookedKey, Pointer(1));
  g_signal_connect(PGObject(Entry), 'populate-popup', TGCallback(@PopulatePopup), nil);
  g_signal_connect_after(PGObject(Entry), 'focus-out-event', TGCallback(@FocusOutAfter), nil);
  g_signal_connect(PGObject(Entry), 'focus-in-event', TGCallback(@FocusIn), nil);
end;

procedure THook.ActiveChanged(Sender: TObject; LastControl: TControl);
begin
  if Screen.ActiveControl is TCustomEdit then
    HookEdit(TCustomEdit(Screen.ActiveControl));
end;

procedure InstallEditMenuFix;
begin
  if Hook <> nil then Exit;
  Hook := THook.Create;
  Screen.AddHandlerActiveControlChanged(@Hook.ActiveChanged);
end;

finalization
  // Before the Forms unit's own finalization frees Screen.
  if Hook <> nil then
  begin
    Screen.RemoveHandlerActiveControlChanged(@Hook.ActiveChanged);
    Hook.Free;
  end;
{$ELSE}
procedure InstallEditMenuFix;
begin
end;
{$ENDIF}

end.
