unit uDragOut;

{ Dragging files out of myfi into other programs (Nautilus, the desktop, a
  terminal, a browser's upload box). LCL's own drag and drop never leaves the
  application, so once a drag crosses the window edge myfi ends it and starts
  a native one.
  GTK2: the paths go out as text/uri-list and as plain text.
  Windows: the shell builds the data object, as Explorer's own drags do, so
  every target (Explorer, the desktop, mail, upload boxes) sees what it expects
  and an Explorer move is done by Explorer.
  Other widgetsets: NativeDragSupported is False. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms;

function NativeDragSupported: Boolean;
{ Starts a native drag of APaths (copied) from AForm. The mouse button must
  still be down. Returns False if no drag could be started. }
function StartNativeDrag(AForm: TCustomForm; APaths: TStrings): Boolean;

implementation

{$IFDEF LCLGTK2}
uses
  glib2, gdk2, gtk2, uUtils;

var
  OutPaths: TStringList = nil;
  HookedWidget: PGtkWidget = nil;

const
  InfoUris = 0;
  InfoText = 1;
  Targets: array[0..2] of TGtkTargetEntry = (
    (target: 'text/uri-list'; flags: 0; info: InfoUris),
    (target: 'UTF8_STRING';   flags: 0; info: InfoText),
    (target: 'text/plain;charset=utf-8'; flags: 0; info: InfoText));

procedure DragDataGet(Widget: PGtkWidget; Context: PGdkDragContext;
  Data: PGtkSelectionData; Info, Time: guint; UserData: gpointer); cdecl;
var
  Uris: array of PGChar;
  Strs: array of string;
  S: string;
  I: Integer;
begin
  if (OutPaths = nil) or (OutPaths.Count = 0) then Exit;
  if Info = InfoUris then
  begin
    SetLength(Strs, OutPaths.Count);
    SetLength(Uris, OutPaths.Count + 1);
    for I := 0 to OutPaths.Count - 1 do
    begin
      Strs[I] := URIEncodePath(OutPaths[I]);
      Uris[I] := PGChar(Strs[I]);
    end;
    Uris[OutPaths.Count] := nil;
    gtk_selection_data_set_uris(Data, @Uris[0]);
  end
  else
  begin
    OutPaths.LineBreak := #10;
    S := TrimRight(OutPaths.Text);
    gtk_selection_data_set_text(Data, PGChar(S), Length(S));
  end;
end;

procedure DragEnd(Widget: PGtkWidget; Context: PGdkDragContext; UserData: gpointer); cdecl;
begin
  FreeAndNil(OutPaths);
end;

function NativeDragSupported: Boolean;
begin
  Result := True;
end;

function StartNativeDrag(AForm: TCustomForm; APaths: TStrings): Boolean;
var
  W: PGtkWidget;
  TL: PGtkTargetList;
  Ctx: PGdkDragContext;
begin
  Result := False;
  if (APaths = nil) or (APaths.Count = 0) or not AForm.HandleAllocated then Exit;
  W := PGtkWidget(AForm.Handle);
  if W = nil then Exit;
  if HookedWidget <> W then
  begin
    g_signal_connect(W, 'drag-data-get', TGCallback(@DragDataGet), nil);
    g_signal_connect(W, 'drag-end', TGCallback(@DragEnd), nil);
    HookedWidget := W;
  end;
  FreeAndNil(OutPaths);
  OutPaths := TStringList.Create;
  OutPaths.Assign(APaths);
  TL := gtk_target_list_new(@Targets[0], Length(Targets));
  try
    // The receiver picks the action: Nautilus moves within a drive and copies
    // across drives, and performs the file operation itself.
    Ctx := gtk_drag_begin(W, TL, GDK_ACTION_COPY or GDK_ACTION_MOVE or GDK_ACTION_LINK,
      1, nil);
  finally
    gtk_target_list_unref(TL);
  end;
  Result := Ctx <> nil;
  if Result then
    gtk_drag_set_icon_default(Ctx)
  else
    FreeAndNil(OutPaths);
end;

finalization
  FreeAndNil(OutPaths);

{$ELSEIF defined(WINDOWS)}
uses
  Windows, ActiveX, ShlObj, ComObj;

function NativeDragSupported: Boolean;
begin
  Result := True;
end;

function StartNativeDrag(AForm: TCustomForm; APaths: TStrings): Boolean;
var
  Desktop, Folder: IShellFolder;
  FolderPidl: PItemIDList;
  Children: array of PItemIDList;
  DataObj: IDataObject;
  Dir, Name: UnicodeString;
  Eaten, Attrs: ULONG;
  Effect: DWORD;
  I, N: Integer;
begin
  Result := False;
  if (APaths = nil) or (APaths.Count = 0) or not AForm.HandleAllocated then Exit;
  // One pane's selection: every item shares this folder.
  Dir := UnicodeString(ExtractFileDir(APaths[0]));
  for I := 1 to APaths.Count - 1 do
    if not SameText(ExtractFileDir(APaths[I]), ExtractFileDir(APaths[0])) then Exit;
  if Failed(SHGetDesktopFolder(Desktop)) then Exit;
  FolderPidl := nil;
  if Failed(SHParseDisplayName(PWideChar(Dir), nil, FolderPidl, 0, nil)) then Exit;
  N := 0;
  SetLength(Children, APaths.Count);
  try
    if FolderPidl^.mkid.cb = 0 then
      Folder := Desktop
    else if Failed(Desktop.BindToObject(FolderPidl, nil, IID_IShellFolder, Folder)) then
      Exit;
    for I := 0 to APaths.Count - 1 do
    begin
      Name := UnicodeString(ExtractFileName(APaths[I]));
      Attrs := 0;
      if Failed(Folder.ParseDisplayName(AForm.Handle, nil, PWideChar(Name), Eaten,
        Children[N], Attrs)) then
        Exit;
      Inc(N);
    end;
    if Failed(Folder.GetUIObjectOf(AForm.Handle, N, Children[0], IID_IDataObject,
      nil, DataObj)) then
      Exit;
    // No drop source of our own: the shell supplies one, with drag images.
    // Modal until the drop; the target performs the copy or move.
    Effect := DROPEFFECT_NONE;
    SHDoDragDrop(AForm.Handle, DataObj, nil,
      DROPEFFECT_COPY or DROPEFFECT_MOVE or DROPEFFECT_LINK, @Effect);
    Result := True;
  finally
    for I := 0 to N - 1 do
      CoTaskMemFree(Children[I]);
    CoTaskMemFree(FolderPidl);
  end;
end;

{$ELSE}

function NativeDragSupported: Boolean;
begin
  Result := False;
end;

function StartNativeDrag(AForm: TCustomForm; APaths: TStrings): Boolean;
begin
  Result := False;
end;
{$ENDIF}

end.
