unit uBookmarks;

{ Bookmarks shared with Nautilus and every GTK file dialog, via the same
  file: ~/.config/gtk-3.0/bookmarks. One entry per line: a percent-encoded
  URI, then an optional label. Non-local URIs are kept untouched. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, uOwned, uUtils;

type
  TBookmark = class
  public
    Caption: string;      // label from the file, may be empty
    URI: string;
    function DisplayName: string;
    function LocalPath: string;   // '' for non-local URIs
  end;

  TBookmarkList = class
  private
    FItems: TList;
    function GetItem(I: Integer): TBookmark;

  public
    class function FileName: string;
    constructor Create;
    procedure AddPath(const APath: string);
    function Count: Integer;
    procedure Delete(I: Integer);
    function IndexOfPath(const APath: string): Integer;
    procedure Load;
    procedure Move(I, ADelta: Integer);
    procedure Save;
    destructor Destroy; override;
    property Items[I: Integer]: TBookmark read GetItem; default;
  end;

implementation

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

function TBookmark.LocalPath: string;
begin
  if Copy(URI, 1, 7) = 'file://' then
    Result := NormalizeDir(URIToPath(URI))
  else
    Result := '';
end;

constructor TBookmarkList.Create;
begin
  inherited Create;
  FItems := TList.Create;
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

function TBookmarkList.Count: Integer;
begin
  Result := FItems.Count;
end;

procedure TBookmarkList.Delete(I: Integer);
begin
  TBookmark(FItems[I]).Free;
  FItems.Delete(I);
end;

class function TBookmarkList.FileName: string;
begin
  {$IFDEF WINDOWS}
  // No GTK to share with: kept beside myfi's own settings.
  Result := CombinePath(GetAppConfigDir(False), 'bookmarks');
  {$ELSE}
  Result := CombinePath(CombinePath(CombinePath(HomeDir, '.config'), 'gtk-3.0'), 'bookmarks');
  {$ENDIF}
end;

function TBookmarkList.GetItem(I: Integer): TBookmark;
begin
  Result := TBookmark(FItems[I]);
end;

function TBookmarkList.IndexOfPath(const APath: string): Integer;
begin
  for Result := 0 to FItems.Count - 1 do
    if SamePath(Items[Result].LocalPath, APath) then Exit;
  Result := -1;
end;

procedure TBookmarkList.Load;
var
  SL: TStringList;
  SLOwner: specialize TOwned<TStringList>;
  I, Sp: Integer;
  B: TBookmark;
  Line: string;
begin
  for I := 0 to FItems.Count - 1 do
    TBookmark(FItems[I]).Free;
  FItems.Clear;
  if not FileExists(FileName) then Exit;
  SL := SLOwner.Own(TStringList.Create);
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
end;

procedure TBookmarkList.Move(I, ADelta: Integer);
var
  J: Integer;
begin
  J := I + ADelta;
  if (J < 0) or (J >= FItems.Count) then Exit;
  FItems.Exchange(I, J);
end;

procedure TBookmarkList.Save;
var
  SB: TStringBuilder;
  SBOwner: specialize TOwned<TStringBuilder>;
  I: Integer;
begin
  SB := SBOwner.Own(TStringBuilder.Create);
  for I := 0 to FItems.Count - 1 do
  begin
    SB.Append(Items[I].URI);
    if Items[I].Caption <> '' then
      SB.Append(' ').Append(Items[I].Caption);
    SB.Append(#10);
  end;
  AtomicWriteText(FileName, SB.ToString);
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

end.
