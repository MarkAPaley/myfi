unit uOpenWith;

{ Open With and Allow launching on Linux: the applications GIO lists for a
  file, the user's own associations in mimeapps.list, the applications
  picker, and execute permission for programs and scripts. Used by the
  Properties dialog (its Open With and Permissions tabs) and by the
  right-click menus of the main and Find windows. Empty on Windows. }

{$mode objfpc}{$H+}
{$codepage utf8}
{$WARN 4104 OFF}{$WARN 4105 OFF}

interface

{$IFDEF UNIX}
uses
  LCLType, Classes, SysUtils, Math, Forms, Controls, StdCtrls,
  Dialogs, Buttons, LazUTF8,
  BaseUnix, uOwned, uUtils, uFileItems, uDialogs;

{ "Allow launching", as Nautilus has it: execute permission for whoever may
  read the file. LaunchCandidate says whether a file looks like a program
  (already executable, a #! script, an ELF binary, an AppImage, a .sh or .run
  file), so the right-click menu offers the toggle only where it makes sense. }
function LaunchCandidate(const APath: String): Boolean;
function LaunchAllowed(const APath: String): Boolean;
function SetLaunchAllowed(const APath: String; AAllow: Boolean): Boolean;

{ The applications that can open APath, from GIO ("gio mime"), the same list
  Nautilus and xdg-open use, so subclasses count: a Pascal source also lists
  the apps for text/plain. The default comes first. AIds holds desktop ids,
  AFiles their desktop files, ANames their display names. }
procedure ListOpenWithApps(const APath: String; out AMime, ADefault: String;
  AIds, AFiles, ANames: TStrings);
{ Opens APath with the application of a desktop file, detached. }
procedure OpenWithApp(const ADesktopFile, APath: String);

{ The mode with execute permission given (AAllow) or taken, as Allow
  launching does: execute wherever there is read, and always for the owner. }
function LaunchModeBits(AMode: TMode; AAllow: Boolean): TMode;

{ The Name= of a desktop file's [Desktop Entry] group, else AFallback. }
function DesktopName(const AFile, AFallback: String): String;
{ Finds a desktop id in the applications folders; '' when not installed. }
function FindDesktopFile(const AId: String): String;
{ Lists (AAdd) or stops listing AId for AMime in Open With. }
function SetOpenWithListed(const AMime, AId: String; AAdd: Boolean;
  out AError: String): Boolean;
{ The applications picker; AFor names the file and type in its prompt. }
function PickApplication(const AFor: String; out AId, AName: String): Boolean;
{$ENDIF}

implementation

{$IFDEF UNIX}
function LaunchModeBits(AMode: TMode; AAllow: Boolean): TMode;
begin
  if AAllow then // Execute wherever there is read, and always for the owner.
    Result := AMode or ((AMode and &444) shr 2) or &100
  else
    Result := AMode and not TMode(&111);
end;

function LaunchAllowed(const APath: String): Boolean;
var
  St: Stat;
begin
  Result := (FpStat(APath, St) = 0) and fpS_ISREG(St.st_mode) and
    ((St.st_mode and &100) <> 0);
end;

function SetLaunchAllowed(const APath: String; AAllow: Boolean): Boolean;
var
  St: Stat;
begin
  Result := (FpStat(APath, St) = 0) and
    (FpChmod(APath, LaunchModeBits(St.st_mode, AAllow) and &7777) = 0);
end;

function LaunchCandidate(const APath: String): Boolean;
var
  St: Stat;
  H: THandle;
  Magic: array[0..3] of char;
  Ext: String;
begin
  Result := False;
  if (FpStat(APath, St) <> 0) or not fpS_ISREG(St.st_mode) then Exit;
  if (St.st_mode and &111) <> 0 then Exit(True);
  Ext := LowerCase(ExtractFileExt(APath));
  if (Ext = '.appimage') or (Ext = '.sh') or (Ext = '.run') then Exit(True);
  H := FileOpen(APath, fmOpenRead or fmShareDenyNone);
  if H = THandle(-1) then Exit;
  try
    FillChar(Magic, SizeOf(Magic), 0);
    if FileRead(H, Magic, 4) >= 2 then
      Result := ((Magic[0] = '#') and (Magic[1] = '!')) or
        ((Magic[0] = #127) and (Magic[1] = 'E') and (Magic[2] = 'L') and
        (Magic[3] = 'F'));
  finally
    FileClose(H);
  end;
end;

{ The Name= of a desktop file's [Desktop Entry] group. }
function DesktopName(const AFile, AFallback: String): String;
var
  F: TStringList;
  FileOwner: specialize TOwned<TStringList>;
  I: Integer;
  InEntry: Boolean;
begin
  Result := AFallback;
  F := FileOwner.Own(TStringList.Create);
  try
    F.LoadFromFile(AFile);
  except
    Exit;
  end;
  InEntry := False;
  for I := 0 to F.Count - 1 do if Copy(F[I], 1, 1) = '[' then
      InEntry := Trim(F[I]) = '[Desktop Entry]'
    else if InEntry and (Copy(F[I], 1, 5) = 'Name=') then
      Exit(Trim(Copy(F[I], 6, MaxInt)));
end;


{ The folders desktop files are looked for in, the user's first. }
function UserApplicationsDir: String;
begin
  Result := GetEnvironmentVariable('XDG_DATA_HOME');
  if Result = '' then Result :=
      GetEnvironmentVariable('HOME') + '/.local/share';
  Result := ExcludeTrailingPathDelimiter(Result) + '/applications/';
end;

procedure ApplicationDirs(ADirs: TStrings);
var
  S: String;
  P: Integer;
begin
  ADirs.Clear;
  ADirs.Add(UserApplicationsDir);
  S := GetEnvironmentVariable('XDG_DATA_DIRS');
  if S = '' then S := '/usr/local/share:/usr/share';
  while S <> '' do
  begin
    P := Pos(':', S);
    if P = 0 then P := Length(S) + 1;
    if P > 1 then ADirs.Add(ExcludeTrailingPathDelimiter(Copy(S, 1, P - 1)) +
        '/applications/');
    Delete(S, 1, P);
  end;
end;

{ ~/.config/mimeapps.list: where the user's own associations are kept. }
function MimeAppsListPath: String;
begin
  Result := GetEnvironmentVariable('XDG_CONFIG_HOME');
  if Result = '' then Result := GetEnvironmentVariable('HOME') + '/.config';
  Result := ExcludeTrailingPathDelimiter(Result) + '/mimeapps.list';
end;

{ Adds AId to (AAdd) or takes it from the list of AMime in one [ASection] of
  L, the lines of mimeapps.list. Everything else is kept as it is. }
procedure EditMimeList(L: TStrings; const ASection, AMime, AId: String;
  AAdd: Boolean);
var
  I, Sec, Key, Last: Integer;
  Ids: TStringList;
  IdsOwner: specialize TOwned<TStringList>;
  S: String;
begin
  Sec := -1;
  for I := 0 to L.Count - 1 do if Trim(L[I]) = '[' + ASection + ']' then
    begin
      Sec := I;
      Break;
    end;
  if Sec < 0 then
  begin
    if not AAdd then Exit;
    if (L.Count > 0) and (Trim(L[L.Count - 1]) <> '') then L.Add('');
    L.Add('[' + ASection + ']');
    L.Add(AMime + '=' + AId + ';');
    Exit;
  end;
  Key := -1;
  Last := Sec;
  for I := Sec + 1 to L.Count - 1 do
  begin
    S := Trim(L[I]);
    if Copy(S, 1, 1) = '[' then Break;
    if S <> '' then Last := I;
    if Copy(S, 1, Length(AMime) + 1) = AMime + '=' then
    begin
      Key := I;
      Break;
    end;
  end;
  if Key < 0 then
  begin
    if AAdd then L.Insert(Last + 1, AMime + '=' + AId + ';');
    Exit;
  end;
  Ids := IdsOwner.Own(TStringList.Create);
  Ids.Delimiter := ';';
  Ids.StrictDelimiter := True;
  Ids.DelimitedText := Copy(Trim(L[Key]), Length(AMime) + 2, MaxInt);
  for I := Ids.Count - 1 downto 0 do
    if (Trim(Ids[I]) = '') or (Trim(Ids[I]) = AId) then Ids.Delete(I);
  // Added at the front: the newest choice comes first after the default.
  if AAdd then Ids.Insert(0, AId);
  if Ids.Count = 0 then L.Delete(Key)
  else
  begin
    S := '';
    for I := 0 to Ids.Count - 1 do S := S + Trim(Ids[I]) + ';';
    L[Key] := AMime + '=' + S;
  end;
end;

{ Lists (AAdd) or stops listing AId for AMime in Open With, through the
  user's mimeapps.list: [Added Associations] and [Removed Associations], as
  GIO, Nautilus and xdg-open read them. }
function SetOpenWithListed(const AMime, AId: String; AAdd: Boolean;
  out AError: String): Boolean;
var
  L: TStringList;
  LOwner: specialize TOwned<TStringList>;
  F: String;
begin
  Result := False;
  AError := '';
  F := MimeAppsListPath;
  L := LOwner.Own(TStringList.Create);
  try
    if FileExists(F) then L.LoadFromFile(F);
    EditMimeList(L, 'Added Associations', AMime, AId, AAdd);
    EditMimeList(L, 'Removed Associations', AMime, AId, not AAdd);
    ForceDirectories(ExtractFileDir(F));
    L.SaveToFile(F);
    Result := True;
  except
    on E: Exception do AError := E.Message;
  end;
end;

{ A program given as a file (an AppImage, say) gets a desktop file of its
  own, hidden from the applications menu, so Open With can list it; its id,
  or '' on failure. }
function DesktopIdForProgram(const AExe: String; out AError: String): String;
var
  Dir, Base, Id, Quoted: String;
  L: TStringList;
  LOwner: specialize TOwned<TStringList>;
  I: Integer;
  C: char;
begin
  Result := '';
  AError := '';
  Base := ExtractFileName(AExe);
  if SameText(ExtractFileExt(Base), '.AppImage') then
    Base := ChangeFileExt(Base, '');
  Id := 'myfi-';
  for I := 1 to Length(Base) do
  begin
    C := Base[I];
    if C in ['A'..'Z', 'a'..'z', '0'..'9', '.', '_'] then
      Id := Id + C else Id := Id + '_';
  end;
  Id := Id + '.desktop';
  // Exec quoting (the desktop entry spec): the path in double quotes with
  // " ` $ \ escaped, then backslashes doubled again as the file's own
  // escape, and % doubled.
  Quoted := '';
  for I := 1 to Length(AExe) do
  begin
    C := AExe[I];
    if C in ['"', '`', '$', '\'] then Quoted := Quoted + '\\' + C
    else if C = '%' then Quoted := Quoted + '%%'
    else Quoted := Quoted + C;
  end;
  Dir := UserApplicationsDir;
  L := LOwner.Own(TStringList.Create);
  L.Add('[Desktop Entry]');
  L.Add('Type=Application');
  L.Add('Name=' + Base);
  L.Add('Comment=Added by myfi for Open With');
  L.Add('Exec="' + Quoted + '" %f');
  L.Add('Terminal=false');
  L.Add('NoDisplay=true');
  try
    ForceDirectories(Dir);
    L.SaveToFile(Dir + Id);
    Result := Id;
  except
    on E: Exception do AError := E.Message;
  end;
end;

type
  TAppEntry = class
    Id, Name: String;
  end;

  { The applications picker: every installed application, a filter box,
    and a way to pick a program file instead. }
  TAppPicker = class
    Apps: TList;               // of TAppEntry, sorted by name
    ChosenId: String;
    ChosenName: String;
    Filter: TEdit;
    Form: TForm;
    List: TListBox;
    procedure BrowseClick(Sender: TObject);
    procedure FilterKey(Sender: TObject; var Key: word; Shift: TShiftState);
    procedure ListDblClick(Sender: TObject);
    procedure Load;
    procedure Refill(Sender: TObject);
    destructor Destroy; override;
  end;

function CompareApps(A, B: Pointer): Integer;
begin
  Result := UTF8CompareText(TAppEntry(A).Name, TAppEntry(B).Name);
end;

{ Reads the [Desktop Entry] group of a desktop file: its Name, and whether it
  is an application meant to be shown. }
function ReadAppEntry(const AFile: String; out AName: String): Boolean;
var
  F: TStringList;
  FileOwner: specialize TOwned<TStringList>;
  I: Integer;
  InEntry, HasExec: Boolean;
  S: String;
begin
  Result := False;
  AName := '';
  HasExec := False;
  F := FileOwner.Own(TStringList.Create);
  try
    F.LoadFromFile(AFile);
  except
    Exit;
  end;
  InEntry := False;
  for I := 0 to F.Count - 1 do
  begin
    S := Trim(F[I]);
    if Copy(S, 1, 1) = '[' then
    begin
      if InEntry then Break;
      InEntry := S = '[Desktop Entry]';
    end
    else if InEntry then
    begin
      if Copy(S, 1, 5) = 'Name=' then AName := Copy(S, 6, MaxInt)
      else if Copy(S, 1, 5) = 'Exec=' then HasExec := True
      else if (S = 'NoDisplay=true') or (S = 'Hidden=true') then Exit
      else if (Copy(S, 1, 5) = 'Type=') and (S <> 'Type=Application') then
        Exit;
    end;
  end;
  Result := HasExec and (AName <> '');
end;

procedure TAppPicker.Load;
var
  Dirs, Seen: TStringList;
  DirsOwner, SeenOwner: specialize TOwned<TStringList>;
  I: Integer;

  procedure Scan(const ADir, APrefix: String);
  var
    SR: TSearchRec;
    Id, Name: String;
    E: TAppEntry;
  begin
    if FindFirst(ADir + '*', faAnyFile, SR) <> 0 then Exit;
    try
      repeat
        if (SR.Name = '.') or (SR.Name = '..') then Continue;
        if (SR.Attr and faDirectory) <> 0 then
        begin
          // a/b.desktop has the id a-b.desktop; one level is enough.
          if APrefix = '' then Scan(ADir + SR.Name + '/', SR.Name + '-');
          Continue;
        end;
        if not SameText(ExtractFileExt(SR.Name), '.desktop') then Continue;
        Id := APrefix + SR.Name;
        if Seen.IndexOf(Id) >= 0 then Continue;   // the first folder wins
        Seen.Add(Id);
        if not ReadAppEntry(ADir + SR.Name, Name) then Continue;
        E := TAppEntry.Create;
        E.Id := Id;
        E.Name := Name;
        Apps.Add(E);
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
  end;

begin
  Dirs := DirsOwner.Own(TStringList.Create);
  Seen := SeenOwner.Own(TStringList.Create);
  Seen.Sorted := True;
  ApplicationDirs(Dirs);
  for I := 0 to Dirs.Count - 1 do Scan(Dirs[I], '');
  Apps.Sort(@CompareApps);
end;

procedure TAppPicker.Refill(Sender: TObject);
var
  I: Integer;
  F: String;
  E: TAppEntry;
begin
  F := UTF8LowerCase(Trim(Filter.Text));
  List.Items.BeginUpdate;
  try
    List.Items.Clear;
    for I := 0 to Apps.Count - 1 do
    begin
      E := TAppEntry(Apps[I]);
      if (F = '') or (Pos(F, UTF8LowerCase(E.Name)) > 0) or
        (Pos(F, LowerCase(E.Id)) > 0) then List.Items.AddObject(E.Name, E);
    end;
  finally
    List.Items.EndUpdate;
  end;
  if List.Items.Count > 0 then List.ItemIndex := 0;
end;

procedure TAppPicker.BrowseClick(Sender: TObject);
var
  D: TOpenDialog;
  DOwner: specialize TOwned<TOpenDialog>;
  Id, Err: String;
begin
  D := DOwner.Own(TOpenDialog.Create(Form));
  D.Title := 'Choose a program';
  D.Options := D.Options + [ofFileMustExist];
  if not D.Execute then Exit;
  if FpAccess(D.FileName, X_OK) <> 0 then
  begin
    MessageDlg(ExtractFileName(D.FileName) +
      ' is not allowed to run as a program. ' +
      'Allow it first (right-click it, Allow launching), then add it again.',
      mtWarning, [mbOK], 0);
    Exit;
  end;
  Id := DesktopIdForProgram(D.FileName, Err);
  if Id = '' then
  begin
    MessageDlg('Could not add ' + ExtractFileName(D.FileName) +
      ': ' + Err, mtError, [mbOK], 0);
    Exit;
  end;
  ChosenId := Id;
  ChosenName := DesktopName(FindDesktopFile(Id), Id);
  Form.ModalResult := mrOk;
end;

procedure TAppPicker.ListDblClick(Sender: TObject);
begin
  if List.ItemIndex >= 0 then Form.ModalResult := mrOk;
end;

{ Up and Down in the filter box move in the list, so typing and choosing
  need no mouse. }
procedure TAppPicker.FilterKey(Sender: TObject; var Key: word;
  Shift: TShiftState);
begin
  if (Key in [VK_UP, VK_DOWN]) and (List.Items.Count > 0) then
  begin
    if Key = VK_UP then List.ItemIndex := Max(0, List.ItemIndex - 1)
    else
      List.ItemIndex := Min(List.Items.Count - 1, List.ItemIndex + 1);
    Key := 0;
  end;
end;

destructor TAppPicker.Destroy;
var
  I: Integer;
begin
  if Apps <> nil then for I := 0 to Apps.Count - 1 do TAppEntry(Apps[I]).Free;
  Apps.Free;
  inherited Destroy;
end;

function PickApplication(const AFor: String; out AId, AName: String): Boolean;
var
  P: TAppPicker;
  Em, W, H, BH, Y: Integer;
  Lbl: TLabel;
  Browse: TButton;
  OK, Cancel: TBitBtn;
begin
  Result := False;
  AId := '';
  AName := '';
  P := TAppPicker.Create;
  P.Apps := TList.Create;
  P.Form := TForm.CreateNew(Application);
  try
    P.Load;
    P.Form.Caption := 'Add application';
    P.Form.BorderStyle := bsSizeable;
    P.Form.Position := poOwnerFormCenter;
    Em := DialogEm(P.Form);
    W := 40 * Em;
    H := 30 * Em;
    Lbl := TLabel.Create(P.Form);
    Lbl.Parent := P.Form;
    Lbl.AutoSize := False;
    Lbl.WordWrap := True;
    Lbl.Caption := 'Choose an application to list in Open With for ' +
      AFor + '.';
    Lbl.SetBounds(Em, Em, W - 2 * Em, Round(Em * 2.6));
    Y := Em + Lbl.Height + Em div 2;
    P.Filter := TEdit.Create(P.Form);
    P.Filter.Parent := P.Form;
    P.Filter.TextHint := 'Type to filter';
    P.Filter.SetBounds(Em, Y, W - 2 * Em, Round(Em * 2.2));
    P.Filter.OnChange := @P.Refill;
    P.Filter.OnKeyDown := @P.FilterKey;
    Y := Y + P.Filter.Height + Em div 2;
    P.List := TListBox.Create(P.Form);
    P.List.Parent := P.Form;
    P.List.OnDblClick := @P.ListDblClick;
    Browse := TButton.Create(P.Form);
    Browse.Parent := P.Form;
    Browse.Caption := 'Browse for a program…';
    Browse.OnClick := @P.BrowseClick;
    OK := MakeButton(P.Form, 'Add', mrOk);
    OK.Default := True;
    Cancel := MakeButton(P.Form, 'Cancel', mrCancel);
    Cancel.Cancel := True;
    BH := ButtonHeight([Browse, OK, Cancel], Em);
    PlaceButtonsRight([OK, Cancel], W - Em, H - Em - BH, 8 * Em, Em);
    SizeButton(Browse, Em, H - Em - BH, 8 * Em, Em);
    Browse.Height := BH;
    P.List.SetBounds(Em, Y, W - 2 * Em, H - Y - BH - 2 * Em);
    P.Form.ClientWidth := W;
    P.Form.ClientHeight := H;
    Lbl.Anchors := [akLeft, akTop, akRight];
    P.Filter.Anchors := [akLeft, akTop, akRight];
    P.List.Anchors := [akLeft, akTop, akRight, akBottom];
    Browse.Anchors := [akLeft, akBottom];
    OK.Anchors := [akRight, akBottom];
    Cancel.Anchors := [akRight, akBottom];
    P.Form.Constraints.MinWidth := 30 * Em;
    P.Form.Constraints.MinHeight := 18 * Em;
    P.Form.ActiveControl := P.Filter;
    P.Refill(nil);
    if P.Form.ShowModal <> mrOk then Exit;
    if P.ChosenId <> '' then
    begin
      AId := P.ChosenId;
      AName := P.ChosenName;
    end
    else if P.List.ItemIndex >= 0 then
    begin
      AId := TAppEntry(P.List.Items.Objects[P.List.ItemIndex]).Id;
      AName := TAppEntry(P.List.Items.Objects[P.List.ItemIndex]).Name;
    end;
    Result := AId <> '';
  finally
    P.Form.Free;
    P.Free;
  end;
end;

{ Finds a desktop id in the applications folders ("a-b.desktop" may also be
  a/b.desktop); '' when it is not installed. }
function FindDesktopFile(const AId: String): String;
var
  Dirs: TStringList;
  DirsOwner: specialize TOwned<TStringList>;
  Sub: String;
  I, P: Integer;
begin
  Result := '';
  Dirs := DirsOwner.Own(TStringList.Create);
  ApplicationDirs(Dirs);
  P := Pos('-', AId);
  if P > 0 then Sub := Copy(AId, 1, P - 1) + '/' + Copy(AId, P + 1, MaxInt)
  else
    Sub := '';
  for I := 0 to Dirs.Count - 1 do
  begin
    if FileExists(Dirs[I] + AId) then Exit(Dirs[I] + AId);
    if (Sub <> '') and FileExists(Dirs[I] + Sub) then Exit(Dirs[I] + Sub);
  end;
end;

{ The file's content type as GIO sees it (by name and by content), falling
  back to the shared-mime-info globs. }
function ContentTypeOf(const APath: String): String;
var
  Output: String;
  P: Integer;
begin
  Result := '';
  if RunCapture('gio', ['info', '-a', 'standard::content-type', APath],
    Output, False) = 0 then
  begin
    P := Pos('standard::content-type:', Output);
    if P > 0 then
    begin
      Result := Copy(Output, P + Length('standard::content-type:'), MaxInt);
      P := Pos(#10, Result);
      if P > 0 then SetLength(Result, P - 1);
      Result := Trim(Result);
    end;
  end;
  if Result = '' then Result := MimeTypeForName(ExtractFileName(APath));
end;

procedure ListOpenWithApps(const APath: String; out AMime, ADefault: String;
  AIds, AFiles, ANames: TStrings);
var
  Output, Id, F: String;
  Lines: TStringList;
  LinesOwner: specialize TOwned<TStringList>;
  I: Integer;
begin
  AIds.Clear;
  AFiles.Clear;
  ANames.Clear;
  ADefault := '';
  AMime := ContentTypeOf(APath);
  if AMime = '' then Exit;
  if RunCapture('xdg-mime', ['query', 'default', AMime], Output, False) =
    0 then ADefault := Trim(Output);
  Lines := LinesOwner.Own(TStringList.Create);
  // Indented lines are desktop ids: the registered list, then the
  // recommended one (the headings are translated, so they are skipped).
  if RunCapture('gio', ['mime', AMime], Output, False) = 0 then
    Lines.Text := Output;
  if ADefault <> '' then Lines.Insert(0, #9 + ADefault);
  for I := 0 to Lines.Count - 1 do
  begin
    if (Lines[I] = '') or not (Lines[I][1] in [#9, ' ']) then Continue;
    Id := Trim(Lines[I]);
    if (Id = '') or (AIds.IndexOf(Id) >= 0) then Continue;
    F := FindDesktopFile(Id);
    if F = '' then Continue;
    AIds.Add(Id);
    AFiles.Add(F);
    ANames.Add(DesktopName(F, Id));
  end;
end;

procedure OpenWithApp(const ADesktopFile, APath: String);
begin
  LaunchDetached('gio', ['launch', ADesktopFile, APath]);
end;
{$ENDIF}

end.
