unit uFileItems;

{ Folder scanning, MIME lookup, Kind resolution, sorting and empty-tree tests. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, DateUtils, contnrs, LazUTF8, uOwned, uUtils, uPlatform, uSettings;

type
  TFileItem = class
  public
    Attr: LongWord;          // Windows attributes; 0 on Linux
    Dev: QWord;
    EmptyTree: Boolean;      // folder holding nothing but empty folders (or junk)
    Ext: string;             // lower case, no dot
    IsDir: Boolean;
    IsLink: Boolean;
    Kind: string;
    KindOrder: Integer;
    LinkBroken: Boolean;
    Mode: LongWord;          // Unix permission bits (synthesised on Windows)
    MTime: TDateTime;
    Name: string;
    Selected: Boolean;
    Size: Int64;             // files: bytes; folders: -1 until calculated
    SizeBusy: Boolean;
    TrashOrigin: string;     // in a Trash: where it was deleted from, else ''
    Uid, Gid: Cardinal;
    constructor CreateCopy(ASource: TFileItem);
    function DisplayType: string;
  end;

  TFileList = class
  private
    FItems: TFPList;
    function GetItem(I: Integer): TFileItem;

  public
    constructor Create;
    procedure Add(AItem: TFileItem);
    procedure Clear;
    function Count: Integer;
    procedure Delete(I: Integer);   // frees the item
    function IndexOfName(const AName: string): Integer;
    procedure Sort(ACol: TSortColumn; ADesc, AByKind: Boolean);
    destructor Destroy; override;
    property Items[I: Integer]: TFileItem read GetItem; default;
  end;

{ Reads a folder. Nothing is ever hidden. Returns False if unreadable. }
function ScanFolder(const ADir: string; AList: TFileList; out AError: string): Boolean;
function MimeTypeForName(const AName: string): string;
procedure ResolveKind(AItem: TFileItem);
function IsJunkName(const AName: string): Boolean;

{ True when ADir contains nothing but (recursively) empty folders, and junk
  files if JunkCountsAsEmpty is on. Gives up (returns False) beyond ALimit
  folders visited, so browsing never stalls. Symlinks count as content. }
function IsEmptyTree(const ADir: string; ALimit: Integer = 64): Boolean;

{ The Trash, as freedesktop.org defines it: deleted items in <trash>/files,
  and for each a <trash>/info/<name>.trashinfo with Path= (where it came from)
  and DeletionDate=. The home Trash and the per-drive .Trash-<uid> and
  .Trash/<uid> are all recognised. }

{ The info folder belonging to ADir, or '' when ADir is no Trash files folder. }
function TrashInfoDir(const ADir: string): string;
{ Fills TrashOrigin, and replaces MTime with the deletion date, for the items
  of a Trash files folder. }
procedure LoadTrashInfo(const ADir: string; AList: TFileList);
{ Removes the .trashinfo of an item that has left the Trash (deleted, moved
  out or restored), so it does not linger. Does nothing elsewhere. }
procedure ForgetTrashed(const APath: string);
{ Reads <AInfoDir>/<AName>.trashinfo: the original path (made absolute) and
  the deletion date (0 if missing). }
function ReadTrashInfo(const AInfoDir, AName: string; out AOrigin: string;
  out ADate: TDateTime): Boolean;
{ Where in a Trash APath went when it was trashed at or after ASince: the
  item's path in <trash>/files, or ''. Looks in the home Trash and in the
  Trash of the drive APath is on; the newest match wins. }
function FindTrashed(const APath: string; ASince: TDateTime): string;

implementation

{$IFDEF UNIX}
uses
  BaseUnix;
{$ENDIF}

var
  MimeGlobs: TFPStringHashTable = nil;
  MimeLoaded: Boolean = False;

{ Where there is no shared MIME database (Windows), the common types. }
procedure AddBuiltinMime;
const
  Table: array[0..59] of string = (
    'txt=text/plain', 'log=text/plain', 'csv=text/csv', 'md=text/markdown',
    'html=text/html', 'htm=text/html', 'css=text/css', 'xml=text/xml',
    'json=application/json', 'js=text/javascript', 'ini=text/plain', 'cfg=text/plain',
    'pas=text/x-pascal', 'pp=text/x-pascal', 'c=text/x-csrc', 'h=text/x-chdr',
    'cpp=text/x-c++src', 'py=text/x-python', 'sh=application/x-shellscript',
    'bat=application/x-bat', 'pdf=application/pdf', 'doc=application/msword',
    'docx=application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls=application/vnd.ms-excel',
    'xlsx=application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt=application/vnd.ms-powerpoint', 'odt=application/vnd.oasis.opendocument.text',
    'ods=application/vnd.oasis.opendocument.spreadsheet', 'rtf=application/rtf',
    'epub=application/epub+zip', 'jpg=image/jpeg', 'jpeg=image/jpeg', 'png=image/png',
    'gif=image/gif', 'bmp=image/bmp', 'webp=image/webp', 'svg=image/svg+xml',
    'ico=image/vnd.microsoft.icon', 'tif=image/tiff', 'tiff=image/tiff',
    'mp3=audio/mpeg', 'wav=audio/x-wav', 'flac=audio/flac', 'ogg=audio/ogg',
    'm4a=audio/mp4', 'mp4=video/mp4', 'mkv=video/x-matroska', 'avi=video/x-msvideo',
    'mov=video/quicktime', 'webm=video/webm', 'wmv=video/x-ms-wmv',
    'zip=application/zip', '7z=application/x-7z-compressed', 'rar=application/vnd.rar',
    'gz=application/gzip', 'tar=application/x-tar', 'iso=application/x-cd-image',
    'exe=application/x-msdownload', 'msi=application/x-msi', 'dll=application/x-sharedlib');
var
  I, Eq: Integer;
begin
  for I := Low(Table) to High(Table) do
  begin
    Eq := Pos('=', Table[I]);
    if MimeGlobs.Find(Copy(Table[I], 1, Eq - 1)) = nil then
      MimeGlobs.Add(Copy(Table[I], 1, Eq - 1), Copy(Table[I], Eq + 1, MaxInt));
  end;
end;

procedure LoadMimeGlobs;
var
  SL: TStringList;
  SLOwner: specialize TOwned<TStringList>;
  I, P1, P2: Integer;
  Line, Mime, Pat: string;
  Files: array[0..1] of string;
  F: Integer;
begin
  MimeLoaded := True;
  MimeGlobs := TFPStringHashTable.Create;
  Files[0] := '/usr/share/mime/globs2';
  Files[1] := CombinePath(HomeDir, '.local/share/mime/globs2');
  SL := SLOwner.Own(TStringList.Create);
  for F := 0 to 1 do
  begin
    if not FileExists(Files[F]) then Continue;
    SL.LoadFromFile(Files[F]);
    for I := 0 to SL.Count - 1 do
    begin
      Line := SL[I];
      if (Line = '') or (Line[1] = '#') then Continue;
      // weight:mime/type:*.ext[:flags]
      P1 := Pos(':', Line);
      if P1 = 0 then Continue;
      P2 := Pos(':', Copy(Line, P1 + 1, MaxInt));
      if P2 = 0 then Continue;
      Mime := Copy(Line, P1 + 1, P2 - 1);
      Pat := Copy(Line, P1 + P2 + 1, MaxInt);
      if Pos(':', Pat) > 0 then
        Pat := Copy(Pat, 1, Pos(':', Pat) - 1);
      if (Copy(Pat, 1, 2) = '*.') and (Pos('*', Copy(Pat, 3, MaxInt)) = 0) and
         (Pos('[', Pat) = 0) then
      begin
        Pat := LowerCase(Copy(Pat, 3, MaxInt));
        if MimeGlobs.Find(Pat) = nil then   // first entry has highest weight
          MimeGlobs.Add(Pat, Mime);
      end;
    end;
  end;
  if MimeGlobs.Count = 0 then
    AddBuiltinMime;
end;

function MimeTypeForName(const AName: string): string;
var
  Lower: string;
  P: Integer;
  Node: THTCustomNode;
begin
  if not MimeLoaded then
    LoadMimeGlobs;
  Result := '';
  Lower := UTF8LowerCase(AName);
  // Try the longest suffix first, so tar.gz wins over gz.
  P := Pos('.', Lower);
  while P > 0 do
  begin
    Node := MimeGlobs.Find(Copy(Lower, P + 1, MaxInt));
    if Node <> nil then
      Exit(THTStringNode(Node).Data);
    Lower := Copy(Lower, P + 1, MaxInt);
    P := Pos('.', Lower);
  end;
end;

function TitleCase(const S: string): string;
begin
  Result := S;
  if Result <> '' then
    Result[1] := UpCase(Result[1]);
end;

procedure ResolveKind(AItem: TFileItem);
var
  Mime: string;
begin
  if AItem.IsDir then
  begin
    AItem.Kind := 'Folder';
    AItem.KindOrder := -1;
    Exit;
  end;
  AItem.Kind := '';
  if AItem.Ext <> '' then
    AItem.Kind := Settings.KindForExt(AItem.Ext);
  if AItem.Kind <> '' then
    AItem.KindOrder := Settings.KindNames.IndexOf(AItem.Kind)
  else
  begin
    if AItem.Ext = '' then
    begin
      // Files without an extension form their own group at the top.
      AItem.Kind := 'No extension';
      AItem.KindOrder := -1;
      Exit;
    end;
    Mime := MimeTypeForName(AItem.Name);
    if Mime <> '' then
      AItem.Kind := TitleCase(Copy(Mime, 1, Pos('/', Mime) - 1))
    else
      AItem.Kind := 'Other';
    // A fallback category that matches one of the user's Kinds (text/csv ->
    // "Text") joins that Kind; the rest sort after, alphabetically.
    AItem.KindOrder := Settings.KindNames.IndexOf(AItem.Kind);
    if AItem.KindOrder < 0 then
      AItem.KindOrder := 1000;
  end;
end;

constructor TFileItem.CreateCopy(ASource: TFileItem);
begin
  inherited Create;
  Attr := ASource.Attr;
  Dev := ASource.Dev;
  EmptyTree := ASource.EmptyTree;
  Ext := ASource.Ext;
  IsDir := ASource.IsDir;
  IsLink := ASource.IsLink;
  Kind := ASource.Kind;
  KindOrder := ASource.KindOrder;
  LinkBroken := ASource.LinkBroken;
  Mode := ASource.Mode;
  MTime := ASource.MTime;
  Name := ASource.Name;
  Selected := ASource.Selected;
  Size := ASource.Size;
  SizeBusy := ASource.SizeBusy;
  TrashOrigin := ASource.TrashOrigin;
  Uid := ASource.Uid;
  Gid := ASource.Gid;
end;

function TFileItem.DisplayType: string;
begin
  if IsDir then
    Result := 'Folder'
  else if Ext = '' then
    Result := ''
  else
    Result := '.' + Ext;
end;

{ ---------- TFileList ---------- }

constructor TFileList.Create;
begin
  inherited Create;
  FItems := TFPList.Create;
end;

procedure TFileList.Add(AItem: TFileItem);
begin
  FItems.Add(AItem);
end;

procedure TFileList.Clear;
var
  I: Integer;
begin
  for I := 0 to FItems.Count - 1 do
    TFileItem(FItems[I]).Free;
  FItems.Clear;
end;

function TFileList.Count: Integer;
begin
  Result := FItems.Count;
end;

procedure TFileList.Delete(I: Integer);
begin
  TFileItem(FItems[I]).Free;
  FItems.Delete(I);
end;

function TFileList.GetItem(I: Integer): TFileItem;
begin
  Result := TFileItem(FItems[I]);
end;

function TFileList.IndexOfName(const AName: string): Integer;
begin
  for Result := 0 to FItems.Count - 1 do
    if TFileItem(FItems[Result]).Name = AName then
      Exit;
  Result := -1;
end;

destructor TFileList.Destroy;
begin
  Clear;
  FItems.Free;
  inherited Destroy;
end;

type
  TItemCompare = function(A, B: TFileItem): Integer;

var
  GSortCol: TSortColumn;
  GSortDesc, GSortKind: Boolean;

function CompareExt(A, B: TFileItem): Integer;
begin
  // Files without an extension form their own group at the top.
  if (A.Ext = '') <> (B.Ext = '') then
    Exit(Ord(A.Ext <> '') * 2 - 1);
  Result := CompareStr(A.Ext, B.Ext);
end;

function CompareItems(A, B: TFileItem): Integer;
begin
  // Folders always on top, whatever the sort.
  if A.IsDir <> B.IsDir then
    Exit(Ord(B.IsDir) * 2 - 1);
  // By size, empty folders lead the folders, in either direction.
  if (GSortCol = scSize) and A.IsDir and (A.EmptyTree <> B.EmptyTree) then
    Exit(Ord(B.EmptyTree) * 2 - 1);
  Result := 0;
  case GSortCol of
    scName:
      Result := NaturalCompare(A.Name, B.Name);
    scType:
      if (A.TrashOrigin <> '') or (B.TrashOrigin <> '') then
        Result := NaturalCompare(A.TrashOrigin, B.TrashOrigin)
      else
      begin
        if GSortKind and not A.IsDir then
        begin
          if A.KindOrder <> B.KindOrder then
            Result := Ord(A.KindOrder > B.KindOrder) * 2 - 1
          else
            Result := UTF8CompareText(A.Kind, B.Kind);
        end;
        if Result = 0 then
          Result := CompareExt(A, B);
      end;
    scSize:
      if A.Size <> B.Size then
        Result := Ord(A.Size > B.Size) * 2 - 1;
    scDate:
      if A.MTime <> B.MTime then
        Result := Ord(A.MTime > B.MTime) * 2 - 1;
  end;
  if GSortDesc then
    Result := -Result;
  if Result = 0 then
    Result := NaturalCompare(A.Name, B.Name);
end;

procedure MergeSort(var Arr: array of Pointer; var Tmp: array of Pointer; L, R: Integer);
var
  M, I, J, K: Integer;
begin
  if R - L < 1 then Exit;
  M := (L + R) div 2;
  MergeSort(Arr, Tmp, L, M);
  MergeSort(Arr, Tmp, M + 1, R);
  I := L; J := M + 1; K := L;
  while (I <= M) and (J <= R) do
  begin
    if CompareItems(TFileItem(Arr[I]), TFileItem(Arr[J])) <= 0 then
    begin
      Tmp[K] := Arr[I]; Inc(I);
    end
    else
    begin
      Tmp[K] := Arr[J]; Inc(J);
    end;
    Inc(K);
  end;
  while I <= M do begin Tmp[K] := Arr[I]; Inc(I); Inc(K); end;
  while J <= R do begin Tmp[K] := Arr[J]; Inc(J); Inc(K); end;
  for K := L to R do Arr[K] := Tmp[K];
end;

procedure TFileList.Sort(ACol: TSortColumn; ADesc, AByKind: Boolean);
var
  Arr, Tmp: array of Pointer;
  I: Integer;
begin
  if FItems.Count < 2 then Exit;
  GSortCol := ACol;
  GSortDesc := ADesc;
  GSortKind := AByKind;
  SetLength(Arr, FItems.Count);
  SetLength(Tmp, FItems.Count);
  for I := 0 to FItems.Count - 1 do Arr[I] := FItems[I];
  MergeSort(Arr, Tmp, 0, High(Arr));
  for I := 0 to FItems.Count - 1 do FItems[I] := Arr[I];
end;

function EmptyTreeWalk(const ADir: string; var ABudget: Integer): Boolean;
var
  Entries: TDirEntries;
  Err: string;
  I: Integer;
begin
  Result := False;
  Dec(ABudget);
  if ABudget < 0 then Exit;
  if not ReadDirEntries(ADir, Entries, Err) then Exit;
  for I := 0 to High(Entries) do
  begin
    if Entries[I].Failed then Exit;
    if Entries[I].Info.IsDir then
    begin
      if not EmptyTreeWalk(CombinePath(ADir, Entries[I].Name), ABudget) then Exit;
    end
    else if not (Settings.JunkCountsAsEmpty and Entries[I].Info.IsFile and
      IsJunkName(Entries[I].Name)) then
      Exit;
  end;
  Result := True;
end;

function FindTrashed(const APath: string; ASince: TDateTime): string;
var
  Infos: TStringList;
  InfosOwner: specialize TOwned<TStringList>;
  D, Home, Uid, Origin, Best: string;
  SR: TSearchRec;
  I: Integer;
  When, BestWhen: TDateTime;
begin
  Result := '';
  Infos := InfosOwner.Own(TStringList.Create);
  Home := GetEnvironmentVariable('XDG_DATA_HOME');
  if Home = '' then Home := GetEnvironmentVariable('HOME') + '/.local/share';
  Infos.Add(Home + '/Trash/info');
  {$IFDEF UNIX}
  Uid := IntToStr(FpGetuid);
  {$ELSE}
  Uid := '';
  {$ENDIF}
  // A drive's Trash sits at its top folder: try each folder above APath.
  D := ExtractFileDir(ExcludeTrailingPathDelimiter(APath));
  while (D <> '') and (D <> PathDelim) do
  begin
    if DirectoryExists(D + '/.Trash-' + Uid + '/info') then
      Infos.Add(D + '/.Trash-' + Uid + '/info');
    if DirectoryExists(D + '/.Trash/' + Uid + '/info') then
      Infos.Add(D + '/.Trash/' + Uid + '/info');
    D := ExtractFileDir(D);
  end;
  Best := '';
  BestWhen := 0;
  for I := 0 to Infos.Count - 1 do
    if FindFirst(Infos[I] + '/*.trashinfo', faAnyFile, SR) = 0 then
    try
      repeat
        if ReadTrashInfo(Infos[I], ChangeFileExt(SR.Name, ''), Origin, When) and
           (Origin = APath) and (When >= ASince) and (When >= BestWhen) then
        begin
          Best := ExtractFileDir(Infos[I]) + '/files/' + ChangeFileExt(SR.Name, '');
          BestWhen := When;
        end;
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
  if (Best <> '') and PathExistsL(Best) then Result := Best;
end;

procedure ForgetTrashed(const APath: string);
var
  InfoDir: string;
begin
  InfoDir := TrashInfoDir(ExtractFileDir(ExcludeTrailingPathDelimiter(APath)));
  if (InfoDir <> '') and not PathExistsL(APath) then
    DeleteFile(InfoDir + PathDelim + ExtractFileName(ExcludeTrailingPathDelimiter(APath)) + '.trashinfo');
end;

function IsEmptyTree(const ADir: string; ALimit: Integer): Boolean;
var
  Budget: Integer;
begin
  Budget := ALimit;
  Result := EmptyTreeWalk(ADir, Budget);
end;

function IsJunkName(const AName: string): Boolean;
begin
  Result := Settings.JunkFiles.IndexOf(AName) >= 0;
end;

procedure LoadTrashInfo(const ADir: string; AList: TFileList);
var
  InfoDir, Origin: string;
  I: Integer;
  When: TDateTime;
begin
  InfoDir := TrashInfoDir(ADir);
  if InfoDir = '' then Exit;
  for I := 0 to AList.Count - 1 do
    if ReadTrashInfo(InfoDir, AList[I].Name, Origin, When) then
    begin
      AList[I].TrashOrigin := Origin;
      if When > 0 then AList[I].MTime := When;
    end;
end;

function ParseTrashDate(const S: string; out ADate: TDateTime): Boolean;
var
  Y, Mo, D, H, Mi, Se: Integer;
begin
  // 2026-12-10T20:37:05
  Result := (Length(S) >= 19) and TryStrToInt(Copy(S, 1, 4), Y) and
    TryStrToInt(Copy(S, 6, 2), Mo) and TryStrToInt(Copy(S, 9, 2), D) and
    TryStrToInt(Copy(S, 12, 2), H) and TryStrToInt(Copy(S, 15, 2), Mi) and
    TryStrToInt(Copy(S, 18, 2), Se) and
    TryEncodeDateTime(Y, Mo, D, H, Mi, Se, 0, ADate);
end;

function ScanFolder(const ADir: string; AList: TFileList; out AError: string): Boolean;
var
  Entries: TDirEntries;
  I: Integer;
  N, Full: string;
  St, Target: TFileInfo;
  Item: TFileItem;
  B: string;
begin
  AError := '';
  AList.Clear;
  if not ReadDirEntries(ADir, Entries, AError) then
    Exit(False);
  for I := 0 to High(Entries) do
  begin
    if Entries[I].Failed then Continue;
    N := Entries[I].Name;
    St := Entries[I].Info;
    Full := CombinePath(ADir, N);
    Item := TFileItem.Create;
    Item.Name := N;
    Item.IsLink := St.IsLink;
    if Item.IsLink then
    begin
      if FileInfo(Full, Target) then
        St := Target
      else
        Item.LinkBroken := True;
    end;
    Item.IsDir := St.IsDir;
    Item.Mode := St.Mode;
    Item.Attr := St.Attr;
    Item.Uid := St.Uid;
    Item.Gid := St.Gid;
    Item.Dev := Entries[I].Info.Dev;
    Item.MTime := St.MTime;
    if Item.IsDir then
    begin
      Item.Size := -1;
      Item.Ext := '';
      if not Item.IsLink then
        Item.EmptyTree := IsEmptyTree(Full);
    end
    else
    begin
      Item.Size := St.Size;
      SplitExt(N, B, Item.Ext);
      Item.Ext := UTF8LowerCase(Item.Ext);
    end;
    ResolveKind(Item);
    AList.Add(Item);
  end;
  Result := True;
end;

{ ---------- scanning ---------- }

function TrashInfoDir(const ADir: string): string;
var
  D, Parent, Base: string;
begin
  Result := '';
  D := ExcludeTrailingPathDelimiter(ADir);
  if ExtractFileName(D) <> 'files' then Exit;
  Parent := ExtractFileDir(D);
  Base := ExtractFileName(Parent);
  // Trash (home), .Trash-1000 (drive), or .Trash/1000 (drive, shared).
  if (Base <> 'Trash') and (Copy(Base, 1, 7) <> '.Trash-') and
     (ExtractFileName(ExtractFileDir(Parent)) <> '.Trash') then Exit;
  if DirectoryExists(Parent + PathDelim + 'info') then
    Result := Parent + PathDelim + 'info';
end;

{ Paths in a drive's Trash may be relative to the drive's top folder. }
function TrashTopDir(const AInfoDir: string): string;
var
  TrashDir: string;
begin
  TrashDir := ExtractFileDir(AInfoDir);
  if Copy(ExtractFileName(TrashDir), 1, 7) = '.Trash-' then
    Result := ExtractFileDir(TrashDir)
  else if ExtractFileName(ExtractFileDir(TrashDir)) = '.Trash' then
    Result := ExtractFileDir(ExtractFileDir(TrashDir))
  else
    Result := PathDelim;
end;

function ReadTrashInfo(const AInfoDir, AName: string; out AOrigin: string;
  out ADate: TDateTime): Boolean;
var
  F: TStringList;
  FileOwner: specialize TOwned<TStringList>;
  J: Integer;
  Line: string;
begin
  AOrigin := '';
  ADate := 0;
  F := FileOwner.Own(TStringList.Create);
  try
    F.LoadFromFile(AInfoDir + PathDelim + AName + '.trashinfo');
  except
    Exit(False);
  end;
  for J := 0 to F.Count - 1 do
  begin
    Line := F[J];
    if Copy(Line, 1, 5) = 'Path=' then
    begin
      AOrigin := URIDecode(Copy(Line, 6, MaxInt));
      if (AOrigin <> '') and (AOrigin[1] <> '/') then
        AOrigin := IncludeTrailingPathDelimiter(TrashTopDir(AInfoDir)) + AOrigin;
    end
    else if Copy(Line, 1, 13) = 'DeletionDate=' then
      ParseTrashDate(Copy(Line, 14, MaxInt), ADate);
  end;
  Result := AOrigin <> '';
end;

finalization
  MimeGlobs.Free;
end.
