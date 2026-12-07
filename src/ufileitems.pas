unit uFileItems;

{ Folder scanning, MIME lookup, Kind resolution, sorting and empty-tree tests. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, BaseUnix, contnrs, LazUTF8, uUtils, uSettings;

type
  TFileItem = class
  public
    Name: string;
    Ext: string;             // lower case, no dot
    IsDir: Boolean;
    IsLink: Boolean;
    LinkBroken: Boolean;
    Size: Int64;             // files: bytes; folders: -1 until calculated
    SizeBusy: Boolean;
    MTime: TDateTime;
    Mode: TMode;
    Uid, Gid: Cardinal;
    Dev: QWord;
    Kind: string;
    KindOrder: Integer;
    EmptyTree: Boolean;      // folder holding nothing but empty folders (or junk)
    Selected: Boolean;
    function DisplayType: string;
  end;

  TFileList = class
  private
    FItems: TFPList;
    function GetItem(I: Integer): TFileItem;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure Add(AItem: TFileItem);
    function Count: Integer;
    function IndexOfName(const AName: string): Integer;
    procedure Sort(ACol: TSortColumn; ADesc, AByKind: Boolean);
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

implementation

var
  MimeGlobs: TFPStringHashTable = nil;
  MimeLoaded: Boolean = False;

procedure LoadMimeGlobs;
var
  SL: TStringList;
  I, P1, P2: Integer;
  Line, Mime, Pat: string;
  Files: array[0..1] of string;
  F: Integer;
begin
  MimeLoaded := True;
  MimeGlobs := TFPStringHashTable.Create;
  Files[0] := '/usr/share/mime/globs2';
  Files[1] := CombinePath(HomeDir, '.local/share/mime/globs2');
  SL := TStringList.Create;
  try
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
  finally
    SL.Free;
  end;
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

destructor TFileList.Destroy;
begin
  Clear;
  FItems.Free;
  inherited Destroy;
end;

procedure TFileList.Clear;
var
  I: Integer;
begin
  for I := 0 to FItems.Count - 1 do
    TFileItem(FItems[I]).Free;
  FItems.Clear;
end;

procedure TFileList.Add(AItem: TFileItem);
begin
  FItems.Add(AItem);
end;

function TFileList.Count: Integer;
begin
  Result := FItems.Count;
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
  Result := 0;
  case GSortCol of
    scName:
      Result := NaturalCompare(A.Name, B.Name);
    scType:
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

{ ---------- scanning ---------- }

function IsJunkName(const AName: string): Boolean;
begin
  Result := Settings.JunkFiles.IndexOf(AName) >= 0;
end;

function EmptyTreeWalk(const ADir: string; var ABudget: Integer): Boolean;
var
  D: PDir;
  E: PDirent;
  N, Full: string;
  St: Stat;
begin
  Result := False;
  Dec(ABudget);
  if ABudget < 0 then Exit;
  D := FpOpenDir(ADir);
  if D = nil then Exit;
  try
    repeat
      E := FpReadDir(D^);
      if E = nil then Break;
      N := StrPas(PChar(@E^.d_name[0]));
      if (N = '.') or (N = '..') then Continue;
      Full := CombinePath(ADir, N);
      if FpLStat(Full, St) <> 0 then Exit;
      if FpS_ISDIR(St.st_mode) then
      begin
        if not EmptyTreeWalk(Full, ABudget) then Exit;
      end
      else if not (Settings.JunkCountsAsEmpty and FpS_ISREG(St.st_mode) and IsJunkName(N)) then
        Exit;
    until False;
    Result := True;
  finally
    FpCloseDir(D^);
  end;
end;

function IsEmptyTree(const ADir: string; ALimit: Integer): Boolean;
var
  Budget: Integer;
begin
  Budget := ALimit;
  Result := EmptyTreeWalk(ADir, Budget);
end;

function ScanFolder(const ADir: string; AList: TFileList; out AError: string): Boolean;
var
  D: PDir;
  E: PDirent;
  N, Full: string;
  St, Target: Stat;
  Item: TFileItem;
  B: string;
begin
  AError := '';
  AList.Clear;
  D := FpOpenDir(ADir);
  if D = nil then
  begin
    AError := SysErrorMessage(fpgeterrno);
    Exit(False);
  end;
  try
    repeat
      E := FpReadDir(D^);
      if E = nil then Break;
      N := StrPas(PChar(@E^.d_name[0]));
      SetCodePage(RawByteString(N), CP_UTF8, False);
      if (N = '.') or (N = '..') then Continue;
      Full := CombinePath(ADir, N);
      if FpLStat(Full, St) <> 0 then Continue;
      Item := TFileItem.Create;
      Item.Name := N;
      Item.IsLink := FpS_ISLNK(St.st_mode);
      if Item.IsLink then
      begin
        if FpStat(Full, Target) = 0 then
          St := Target
        else
          Item.LinkBroken := True;
      end;
      Item.IsDir := FpS_ISDIR(St.st_mode);
      Item.Mode := St.st_mode;
      Item.Uid := St.st_uid;
      Item.Gid := St.st_gid;
      Item.Dev := St.st_dev;
      Item.MTime := FileDateToDateTime(St.st_mtime);
      if Item.IsDir then
      begin
        Item.Size := -1;
        Item.Ext := '';
        if not Item.IsLink then
          Item.EmptyTree := IsEmptyTree(Full);
      end
      else
      begin
        Item.Size := St.st_size;
        SplitExt(N, B, Item.Ext);
        Item.Ext := UTF8LowerCase(Item.Ext);
      end;
      ResolveKind(Item);
      AList.Add(Item);
    until False;
  finally
    FpCloseDir(D^);
  end;
  Result := True;
end;

finalization
  MimeGlobs.Free;
end.
