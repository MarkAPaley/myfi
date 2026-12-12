unit uSettings;

{ Settings, Kind groups and custom context-menu actions. Each lives in its own
  hand-editable file in the config folder, always written atomically. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, IniFiles, uUtils;

type
  TActionTarget = (atFile, atFolder, atBackground, atMulti);
  TActionTargets = set of TActionTarget;

  TCustomAction = class
  public
    Caption: string;
    Command: string;
    Extensions: string;     // optional comma list; empty = any
    Shortcut: string;
    Targets: TActionTargets;
  end;

  TSortColumn = (scName, scType, scSize, scDate);

  TPaneState = record
    Tabs: TStringList;      // owned: one folder per tab
    ActiveTab: Integer;
    SortCol: TSortColumn;
    SortDesc: Boolean;
    SortByKind: Boolean;
  end;

  TMyfiSettings = class
  private
    FConfigDir: string;
    procedure LoadSettingsIni;
    procedure WriteDefaultActions(const AFileName: string);
    procedure WriteDefaultKinds(const AFileName: string);

  public
    Actions: TList;                    // of TCustomAction
    ActivePane: Integer;
    AutoRemoveEmptySource: Boolean;
    ConfirmExtChange: Boolean;
    DimDotfiles: Boolean;
    DualPane: Boolean;
    FontName: string;                  // '' = the system's font
    FontSize: Integer;                 // points; 0 = the system's size
    HasWinPos: Boolean;                // False until a position was saved
    JunkCountsAsEmpty: Boolean;
    JunkFiles: TStringList;
    KindNames: TStringList;            // Kind name, Objects unused
    KindOfExt: TStringList;            // "ext=Kind", sorted for lookup
    Maximized: Boolean;
    OfferShortcut: Boolean;            // ask at start-up when there is none
    Panes: array[0..1] of TPaneState;
    ProtectedFolders: TStringList;
    Recent: TStringList;
    ShowSidebar: Boolean;
    SidebarWidth: Double;              // in em; 0 = as wide as its widest item
    SplitRatio: Double;
    TerminalCommand: string;
    TimestampFormat: string;           // Ctrl+; in text fields; FormatDateTime
    VerifyCopies: Boolean;
    WinLeft, WinTop: Integer;
    WinWidth, WinHeight: Integer;
    ZoomStep: Integer;
    constructor Create;
    procedure AddRecent(const ADir: string);
    function ConfigFile(const AName: string): string;
    function KindForExt(const AExt: string): string;
    procedure Load;                  // settings.ini + kinds.ini + actions.ini
    procedure LoadKindsAndActions;   // kinds.ini + actions.ini only
    procedure Save;
    function Zoom: Double;
    destructor Destroy; override;
    property ConfigDir: string read FConfigDir;
  end;

var
  Settings: TMyfiSettings;

function DetectTerminalCommand: string;

implementation

const
  SortNames: array[TSortColumn] of string = ('name', 'type', 'size', 'date');

function DetectTerminalCommand: string;
begin
  {$IFDEF WINDOWS}
  // Runs through cmd.exe; %d is replaced by the quoted folder.
  if FindExe('wt') <> '' then
    Result := 'wt -d %d'
  else
    Result := 'start "" /D %d cmd.exe';
  Exit;
  {$ENDIF}
  if FindExe('ptyxis') <> '' then
    Result := 'ptyxis --new-window --working-directory=%d'
  else if FindExe('gnome-terminal') <> '' then
    Result := 'gnome-terminal --working-directory=%d'
  else if FindExe('kgx') <> '' then
    Result := 'kgx --working-directory=%d'
  else if FindExe('konsole') <> '' then
    Result := 'konsole --workdir %d'
  else if FindExe('xfce4-terminal') <> '' then
    Result := 'xfce4-terminal --working-directory=%d'
  else if FindExe('kitty') <> '' then
    Result := 'kitty -d %d'
  else
    Result := 'x-terminal-emulator';
end;

function ParseSort(const S: string): TSortColumn;
var
  C: TSortColumn;
begin
  for C := Low(TSortColumn) to High(TSortColumn) do
    if SameText(S, SortNames[C]) then
      Exit(C);
  Result := scName;
end;

constructor TMyfiSettings.Create;
var
  I: Integer;
begin
  inherited Create;
  FConfigDir := NormalizeDir(GetAppConfigDir(False));
  ForceDirectories(FConfigDir);
  Recent := TStringList.Create;
  JunkFiles := TStringList.Create;
  JunkFiles.CaseSensitive := False;
  ProtectedFolders := TStringList.Create;
  KindNames := TStringList.Create;
  KindNames.CaseSensitive := False;
  KindOfExt := TStringList.Create;
  KindOfExt.Sorted := True;
  KindOfExt.Duplicates := dupIgnore;
  Actions := TList.Create;
  for I := 0 to 1 do
    Panes[I].Tabs := TStringList.Create;
end;

procedure TMyfiSettings.AddRecent(const ADir: string);
var
  I: Integer;
begin
  I := Recent.IndexOf(ADir);
  if I >= 0 then
    Recent.Delete(I);
  Recent.Insert(0, ADir);
  while Recent.Count > 15 do
    Recent.Delete(Recent.Count - 1);
end;

function TMyfiSettings.ConfigFile(const AName: string): string;
begin
  Result := CombinePath(FConfigDir, AName);
end;

function TMyfiSettings.KindForExt(const AExt: string): string;
begin
  Result := KindOfExt.Values[AExt];
end;

procedure TMyfiSettings.Load;
begin
  LoadSettingsIni;
  LoadKindsAndActions;
end;

procedure TMyfiSettings.Save;
var
  Ini: TMemIniFile;
  SL: TStringList;
  P, J: Integer;
  Sec: string;
begin
  Ini := TMemIniFile.Create('');
  SL := TStringList.Create;
  try
    Ini.WriteInteger('Window', 'ZoomStep', ZoomStep);
    if HasWinPos then
    begin
      Ini.WriteInteger('Window', 'Left', WinLeft);
      Ini.WriteInteger('Window', 'Top', WinTop);
    end;
    Ini.WriteInteger('Window', 'Width', WinWidth);
    Ini.WriteInteger('Window', 'Height', WinHeight);
    Ini.WriteBool('Window', 'Maximized', Maximized);
    Ini.WriteString('Window', 'SplitRatio', FloatToStrF(SplitRatio, ffFixed, 6, 4,
      DefaultFormatSettings));
    Ini.WriteBool('Window', 'DualPane', DualPane);
    Ini.WriteBool('Window', 'ShowSidebar', ShowSidebar);
    Ini.WriteString('Window', 'SidebarWidth', FloatToStrF(SidebarWidth, ffFixed, 6, 2,
      DefaultFormatSettings));
    Ini.WriteString('Window', 'FontName', FontName);
    Ini.WriteInteger('Window', 'FontSize', FontSize);
    Ini.WriteInteger('Window', 'ActivePane', ActivePane);
    for P := 0 to 1 do
    begin
      Sec := 'Pane' + IntToStr(P);
      Ini.WriteInteger(Sec, 'TabCount', Panes[P].Tabs.Count);
      for J := 0 to Panes[P].Tabs.Count - 1 do
        Ini.WriteString(Sec, 'Tab' + IntToStr(J), Panes[P].Tabs[J]);
      Ini.WriteInteger(Sec, 'ActiveTab', Panes[P].ActiveTab);
      Ini.WriteString(Sec, 'SortBy', SortNames[Panes[P].SortCol]);
      Ini.WriteBool(Sec, 'SortDesc', Panes[P].SortDesc);
      Ini.WriteBool(Sec, 'SortByKind', Panes[P].SortByKind);
    end;
    Ini.WriteInteger('Recent', 'Count', Recent.Count);
    for J := 0 to Recent.Count - 1 do
      Ini.WriteString('Recent', 'Item' + IntToStr(J), Recent[J]);
    Ini.WriteString('Behaviour', 'TerminalCommand', TerminalCommand);
    Ini.WriteString('Behaviour', 'TimestampFormat', TimestampFormat);
    Ini.WriteBool('Behaviour', 'VerifyCopies', VerifyCopies);
    Ini.WriteBool('Behaviour', 'ConfirmExtensionChange', ConfirmExtChange);
    Ini.WriteBool('Behaviour', 'JunkCountsAsEmpty', JunkCountsAsEmpty);
    Ini.WriteBool('Behaviour', 'AutoRemoveEmptySource', AutoRemoveEmptySource);
    Ini.WriteBool('Behaviour', 'DimDotfiles', DimDotfiles);
    Ini.WriteBool('Behaviour', 'OfferDesktopShortcut', OfferShortcut);
    JunkFiles.Delimiter := ',';
    JunkFiles.StrictDelimiter := True;
    Ini.WriteString('Behaviour', 'JunkFiles', JunkFiles.DelimitedText);
    ProtectedFolders.Delimiter := ',';
    ProtectedFolders.StrictDelimiter := True;
    Ini.WriteString('Behaviour', 'ProtectedFolders', ProtectedFolders.DelimitedText);
    Ini.GetStrings(SL);
    AtomicWriteText(ConfigFile('settings.ini'), SL.Text);
  finally
    SL.Free;
    Ini.Free;
  end;
end;

procedure TMyfiSettings.WriteDefaultActions(const AFileName: string);
var
  SB: TStringBuilder;
begin
  SB := TStringBuilder.Create;
  try
    SB.AppendLine('; myfi custom context-menu actions. One section per action.');
    {$IFDEF WINDOWS}
    SB.AppendLine('; Command runs through cmd.exe in the current folder. Placeholders:');
    {$ELSE}
    SB.AppendLine('; Command runs through /bin/sh in the current folder. Placeholders:');
    {$ENDIF}
    SB.AppendLine(';   %d current folder   %p first selected path   %n first selected name');
    SB.AppendLine(';   %f all selected paths (each quoted)');
    SB.AppendLine('; AppliesTo: any of file, folder, background, multi');
    SB.AppendLine('; Extensions: optional comma list, e.g. iso,img (files only)');
    SB.AppendLine('; Shortcut: optional, e.g. Ctrl+Shift+E');
    SB.AppendLine('');
    SB.AppendLine('[Edit as text]');
    {$IFDEF WINDOWS}
    SB.AppendLine('Command=notepad %p');
    SB.AppendLine('AppliesTo=file');
    {$ELSE}
    SB.AppendLine('Command=gnome-text-editor %f');
    SB.AppendLine('AppliesTo=file,multi');
    SB.AppendLine('');
    SB.AppendLine('[Make executable]');
    SB.AppendLine('Command=chmod +x %f');
    SB.AppendLine('AppliesTo=file,multi');
    SB.AppendLine('Extensions=sh,py,run,appimage');
    {$ENDIF}
    AtomicWriteText(AFileName, SB.ToString);
  finally
    SB.Free;
  end;
end;

procedure TMyfiSettings.WriteDefaultKinds(const AFileName: string);
var
  SB: TStringBuilder;
begin
  SB := TStringBuilder.Create;
  try
    SB.AppendLine('; myfi Kind groups. One line per Kind: Name=comma-separated extensions.');
    SB.AppendLine('; Order here is the order Kinds sort in. Unlisted extensions fall back');
    SB.AppendLine('; to their general MIME category (Text, Image, Video, Audio, Application).');
    SB.AppendLine('[Kinds]');
    SB.AppendLine('Text=txt,log,cfg,ini,conf,md');
    SB.AppendLine('Document=pdf,doc,docx,odt,rtf');
    SB.AppendLine('Ebook=epub,mobi,azw,azw3,kfx,fb2,djvu,lit');
    SB.AppendLine('Image=jpg,jpeg,png,gif,webp,svg');
    SB.AppendLine('Video=mp4,mkv,webm,avi,mov');
    SB.AppendLine('Archive=zip,7z,tar.gz,tar.xz,rar');
    SB.AppendLine('Source=pas,pp,lpr,lpi,lfm,inc,c,h,py,sh');
    AtomicWriteText(AFileName, SB.ToString);
  finally
    SB.Free;
  end;
end;

function TMyfiSettings.Zoom: Double;
var
  I: Integer;
begin
  // Computed from the base every time: zoom in N steps and out N steps is exact.
  Result := 1.0;
  if ZoomStep > 0 then
    for I := 1 to ZoomStep do Result := Result * 1.1
  else
    for I := 1 to -ZoomStep do Result := Result / 1.1;
end;

destructor TMyfiSettings.Destroy;
var
  I: Integer;
begin
  for I := 0 to Actions.Count - 1 do
    TCustomAction(Actions[I]).Free;
  Actions.Free;
  for I := 0 to 1 do
    Panes[I].Tabs.Free;
  Recent.Free;
  JunkFiles.Free;
  ProtectedFolders.Free;
  KindNames.Free;
  KindOfExt.Free;
  inherited Destroy;
end;

procedure SplitList(const S: string; AList: TStrings);
var
  Parts: TStringList;
  I: Integer;
begin
  AList.Clear;
  Parts := TStringList.Create;
  try
    Parts.Delimiter := ',';
    Parts.StrictDelimiter := True;
    Parts.DelimitedText := S;
    for I := 0 to Parts.Count - 1 do
      if Trim(Parts[I]) <> '' then
        AList.Add(Trim(Parts[I]));
  finally
    Parts.Free;
  end;
end;

procedure TMyfiSettings.LoadKindsAndActions;
var
  Ini: TMemIniFile;
  Sections, Keys, Exts, Targets: TStringList;
  I, J: Integer;
  A: TCustomAction;
  KindsFile, ActionsFile: string;
begin
  // Kinds
  KindsFile := ConfigFile('kinds.ini');
  if not FileExists(KindsFile) then
    WriteDefaultKinds(KindsFile);
  KindNames.Clear;
  KindOfExt.Clear;
  Ini := TMemIniFile.Create(KindsFile);
  Keys := TStringList.Create;
  Exts := TStringList.Create;
  try
    Ini.ReadSection('Kinds', Keys);
    for I := 0 to Keys.Count - 1 do
    begin
      KindNames.Add(Keys[I]);
      SplitList(Ini.ReadString('Kinds', Keys[I], ''), Exts);
      for J := 0 to Exts.Count - 1 do
        KindOfExt.Add(LowerCase(Exts[J]) + '=' + Keys[I]);
    end;
  finally
    Exts.Free;
    Keys.Free;
    Ini.Free;
  end;

  // Custom actions
  ActionsFile := ConfigFile('actions.ini');
  if not FileExists(ActionsFile) then
    WriteDefaultActions(ActionsFile);
  for I := 0 to Actions.Count - 1 do
    TCustomAction(Actions[I]).Free;
  Actions.Clear;
  Ini := TMemIniFile.Create(ActionsFile);
  Sections := TStringList.Create;
  Targets := TStringList.Create;
  try
    Ini.ReadSections(Sections);
    for I := 0 to Sections.Count - 1 do
    begin
      A := TCustomAction.Create;
      A.Caption := Sections[I];
      A.Command := Ini.ReadString(Sections[I], 'Command', '');
      A.Shortcut := Ini.ReadString(Sections[I], 'Shortcut', '');
      A.Extensions := LowerCase(Ini.ReadString(Sections[I], 'Extensions', ''));
      SplitList(LowerCase(Ini.ReadString(Sections[I], 'AppliesTo', 'file')), Targets);
      A.Targets := [];
      if Targets.IndexOf('file') >= 0 then Include(A.Targets, atFile);
      if Targets.IndexOf('folder') >= 0 then Include(A.Targets, atFolder);
      if Targets.IndexOf('background') >= 0 then Include(A.Targets, atBackground);
      if Targets.IndexOf('multi') >= 0 then Include(A.Targets, atMulti);
      if A.Command <> '' then
        Actions.Add(A)
      else
        A.Free;
    end;
  finally
    Targets.Free;
    Sections.Free;
    Ini.Free;
  end;
end;

{ Window, pane and behaviour state. Only read at startup: in-session changes
  live in memory until Save, so re-reading this mid-session would discard them. }
procedure TMyfiSettings.LoadSettingsIni;
var
  Ini: TMemIniFile;
  J, P, N: Integer;
begin
  Ini := TMemIniFile.Create(ConfigFile('settings.ini'));
  try
    ZoomStep := Ini.ReadInteger('Window', 'ZoomStep', 0);
    WinWidth := Ini.ReadInteger('Window', 'Width', 1200);
    WinHeight := Ini.ReadInteger('Window', 'Height', 760);
    HasWinPos := Ini.ValueExists('Window', 'Left') and Ini.ValueExists('Window', 'Top');
    WinLeft := Ini.ReadInteger('Window', 'Left', 0);
    WinTop := Ini.ReadInteger('Window', 'Top', 0);
    Maximized := Ini.ReadBool('Window', 'Maximized', False);
    SplitRatio := StrToFloatDef(Ini.ReadString('Window', 'SplitRatio', '0.5'), 0.5,
      DefaultFormatSettings);
    if (SplitRatio < 0.15) or (SplitRatio > 0.85) then SplitRatio := 0.5;
    DualPane := Ini.ReadBool('Window', 'DualPane', True);
    ShowSidebar := Ini.ReadBool('Window', 'ShowSidebar', True);
    SidebarWidth := StrToFloatDef(Ini.ReadString('Window', 'SidebarWidth', '0'), 0,
      DefaultFormatSettings);
    if (SidebarWidth < 0) or (SidebarWidth > 200) then SidebarWidth := 0;
    FontName := Trim(Ini.ReadString('Window', 'FontName', ''));
    FontSize := Ini.ReadInteger('Window', 'FontSize', 0);
    if (FontSize < 0) or (FontSize > 48) then FontSize := 0;
    ActivePane := Ini.ReadInteger('Window', 'ActivePane', 0) and 1;
    for P := 0 to 1 do
    begin
      Panes[P].Tabs.Clear;
      N := Ini.ReadInteger('Pane' + IntToStr(P), 'TabCount', 0);
      for J := 0 to N - 1 do
        Panes[P].Tabs.Add(Ini.ReadString('Pane' + IntToStr(P), 'Tab' + IntToStr(J), ''));
      if Panes[P].Tabs.Count = 0 then
        Panes[P].Tabs.Add(HomeDir);
      Panes[P].ActiveTab := Ini.ReadInteger('Pane' + IntToStr(P), 'ActiveTab', 0);
      if (Panes[P].ActiveTab < 0) or (Panes[P].ActiveTab >= Panes[P].Tabs.Count) then
        Panes[P].ActiveTab := 0;
      Panes[P].SortCol := ParseSort(Ini.ReadString('Pane' + IntToStr(P), 'SortBy', 'name'));
      Panes[P].SortDesc := Ini.ReadBool('Pane' + IntToStr(P), 'SortDesc', False);
      Panes[P].SortByKind := Ini.ReadBool('Pane' + IntToStr(P), 'SortByKind', False);
    end;
    Recent.Clear;
    N := Ini.ReadInteger('Recent', 'Count', 0);
    for J := 0 to N - 1 do
      Recent.Add(Ini.ReadString('Recent', 'Item' + IntToStr(J), ''));
    TerminalCommand := Ini.ReadString('Behaviour', 'TerminalCommand', '');
    if TerminalCommand = '' then
      TerminalCommand := DetectTerminalCommand;
    // FormatDateTime: mm is month, nn is minutes (mm right after hh also means minutes).
    TimestampFormat := Ini.ReadString('Behaviour', 'TimestampFormat', 'yyyy-mm-dd_hhnn-');
    if Trim(TimestampFormat) = '' then TimestampFormat := 'yyyy-mm-dd_hhnn-';
    VerifyCopies := Ini.ReadBool('Behaviour', 'VerifyCopies', True);
    ConfirmExtChange := Ini.ReadBool('Behaviour', 'ConfirmExtensionChange', True);
    JunkCountsAsEmpty := Ini.ReadBool('Behaviour', 'JunkCountsAsEmpty', True);
    AutoRemoveEmptySource := Ini.ReadBool('Behaviour', 'AutoRemoveEmptySource', False);
    DimDotfiles := Ini.ReadBool('Behaviour', 'DimDotfiles', False);
    OfferShortcut := Ini.ReadBool('Behaviour', 'OfferDesktopShortcut', True);
    SplitList(Ini.ReadString('Behaviour', 'JunkFiles',
      'Thumbs.db,desktop.ini,.DS_Store,ehthumbs.db,.localized'), JunkFiles);
    SplitList(Ini.ReadString('Behaviour', 'ProtectedFolders', ''), ProtectedFolders);
  finally
    Ini.Free;
  end;
end;

end.
