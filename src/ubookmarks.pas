unit uBookmarks;

{ Bookmarks shared with Nautilus and every GTK file dialog, via the same
  file: ~/.config/gtk-3.0/bookmarks. One entry per line: a percent-encoded
  URI, then an optional label. Non-local URIs are kept untouched. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, uUtils;

type
  TBookmark = class
  public
    URI: string;
    Caption: string;      // label from the file, may be empty
    function LocalPath: string;   // '' for non-local URIs
    function DisplayName: string;
  end;

  TBookmarkList = class
  private
    FItems: TList;
    function GetItem(I: Integer): TBookmark;
  public
    constructor Create;
    destructor Destroy; override;
    class function FileName: string;
    procedure Load;
    procedure Save;
    function Count: Integer;
    function IndexOfPath(const APath: string): Integer;
    procedure AddPath(const APath: string);
    procedure Delete(I: Integer);
    procedure Move(I, ADelta: Integer);
    property Items[I: Integer]: TBookmark read GetItem; default;
  end;

implementation

function TBookmark.LocalPath: string;
begin
  if Copy(URI, 1, 7) = 'file://' then
    Result := NormalizeDir(URIDecode(Copy(URI, 8, MaxInt)))
  else
    Result := '';
end;

function TBookmark.DisplayName: string;
var
  P: string;
begin
  if Caption <> '' then Exit(Caption);
  P := LocalPath;
  if P <> '' then
  begin
    Result := ExtractFileName(P);
    if Result = '' then Result := P;
  end
  else
    Result := URIDecode(URI);
end;

constructor TBookmarkList.Create;
begin
  inherited Create;
  FItems := TList.Create;
end;

destructor TBookmarkList.Destroy;
var
  I: Integer;
begin
  for I := 0 to FItems.Count - 1 do
    TBookmark(FItems[I]).Free;
  FItems.Free;
  inherited Destroy;
end;

class function TBookmarkList.FileName: string;
begin
  Result := CombinePath(CombinePath(CombinePath(HomeDir, '.config'), 'gtk-3.0'), 'bookmarks');
end;

procedure TBookmarkList.Load;
var
  SL: TStringList;
  I, Sp: Integer;
  B: TBookmark;
  Line: string;
begin
  for I := 0 to FItems.Count - 1 do
    TBookmark(FItems[I]).Free;
  FItems.Clear;
  if not FileExists(FileName) then Exit;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(FileName);
    for I := 0 to SL.Count - 1 do
    begin
      Line := Trim(SL[I]);
      if Line = '' then Continue;
      B := TBookmark.Create;
      Sp := Pos(' ', Line);
      if Sp > 0 then
      begin
        B.URI := Copy(Line, 1, Sp - 1);
        B.Caption := Trim(Copy(Line, Sp + 1, MaxInt));
      end
      else
        B.URI := Line;
      FItems.Add(B);
    end;
  finally
    SL.Free;
  end;
end;

procedure TBookmarkList.Save;
var
  SB: TStringBuilder;
  I: Integer;
begin
  SB := TStringBuilder.Create;
  try
    for I := 0 to FItems.Count - 1 do
    begin
      SB.Append(Items[I].URI);
      if Items[I].Caption <> '' then
        SB.Append(' ').Append(Items[I].Caption);
      SB.Append(#10);
    end;
    AtomicWriteText(FileName, SB.ToString);
  finally
    SB.Free;
  end;
end;

function TBookmarkList.Count: Integer;
begin
  Result := FItems.Count;
end;

function TBookmarkList.GetItem(I: Integer): TBookmark;
begin
  Result := TBookmark(FItems[I]);
end;

function TBookmarkList.IndexOfPath(const APath: string): Integer;
begin
  for Result := 0 to FItems.Count - 1 do
    if Items[Result].LocalPath = NormalizeDir(APath) then Exit;
  Result := -1;
end;

procedure TBookmarkList.AddPath(const APath: string);
var
  B: TBookmark;
begin
  if IndexOfPath(APath) >= 0 then Exit;
  B := TBookmark.Create;
  B.URI := URIEncodePath(NormalizeDir(APath));
  FItems.Add(B);
end;

procedure TBookmarkList.Delete(I: Integer);
begin
  TBookmark(FItems[I]).Free;
  FItems.Delete(I);
end;

procedure TBookmarkList.Move(I, ADelta: Integer);
var
  J: Integer;
begin
  J := I + ADelta;
  if (J < 0) or (J >= FItems.Count) then Exit;
  FItems.Exchange(I, J);
end;

end.
