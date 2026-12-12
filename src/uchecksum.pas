unit uChecksum;

{ SHA-256 checksums from the right-click menu, as jobs (progress, pause and
  cancel in the job panel):
    Copy SHA-256       the hash, or "hash  name" lines for several files,
                       for the clipboard (set by the UI when the job ends)
    Save SHA-256 file  name.ext.sha256 for one file, SHA256SUMS for several
    Verify checksums   checks every file a checksum file lists

  Files are written in sha256sum's format, so "sha256sum -c" accepts them:
  "<hash>  <name>", names relative to the checksum file's folder, and a name
  holding a backslash or a line break escaped with a leading "\" on the line.
  Reading also accepts "<hash> *<name>" (binary mode) and the BSD form
  "SHA256 (<name>) = <hash>". }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, uUtils, uPlatform, uHash, uJobs;

type
  TChecksumMode = (cmCopy, cmSave, cmVerify);
  TVerifyResult = (vrMatch, vrDiffers, vrMissing, vrUnreadable);

  TChecksumJob = class(TJob)
  private
    FBase: Int64;                  // bytes of earlier files, for progress
    function HashOf(const APath: string; out AHash: string): Boolean;
    procedure HashProgress(ADone: Int64; var ACancel: Boolean);
    procedure RunMake;
    procedure RunVerify;

  protected
    procedure Run; override;

  public
    Checked, Matched: Integer;     // cmVerify: counts
    Mode: TChecksumMode;
    Output: string;                // cmCopy: the text for the clipboard
    Paths: TStringList;            // cmCopy, cmSave: the files
    { cmVerify: one line per file the checksum file lists, its object a
      TVerifyResult. }
    Results: TStringList;
    SumFile: string;               // cmSave: written; cmVerify: read
    constructor Create;
    destructor Destroy; override;
  end;

{ True for names that look like SHA-256 checksum files. }
function IsChecksumFileName(const AName: string): Boolean;

{ One line in sha256sum's format, escaping as it does. }
function ChecksumLine(const AHash, AName: string): string;

{ Parses one line of a checksum file; False for blank lines, comments and
  lines that are not SHA-256 entries. }
function ParseChecksumLine(const ALine: string; out AHash, AName: string): Boolean;

{ Where Save writes for these files: name.ext.sha256 beside a single file,
  SHA256SUMS for several; never over an existing file. }
function ChecksumFileFor(APaths: TStrings): string;

implementation

function ChecksumFileFor(APaths: TStrings): string;
var
  Dir: string;
begin
  Dir := ExtractFileDir(APaths[0]);
  if APaths.Count = 1 then
    Result := UniqueName(Dir, ExtractFileName(APaths[0]) + '.sha256')
  else
    Result := UniqueName(Dir, 'SHA256SUMS');
end;

function ChecksumLine(const AHash, AName: string): string;
var
  N: string;
begin
  if (Pos('\', AName) > 0) or (Pos(#10, AName) > 0) or (Pos(#13, AName) > 0) then
  begin
    N := StringReplace(AName, '\', '\\', [rfReplaceAll]);
    N := StringReplace(N, #10, '\n', [rfReplaceAll]);
    N := StringReplace(N, #13, '\r', [rfReplaceAll]);
    Result := '\' + AHash + '  ' + N;
  end
  else
    Result := AHash + '  ' + AName;
end;

function IsChecksumFileName(const AName: string): Boolean;
var
  L: string;
begin
  L := LowerCase(AName);
  Result := (ExtractFileExt(L) = '.sha256') or (ExtractFileExt(L) = '.sha256sum') or
    (Pos('sha256sums', L) = 1);
end;

function IsHex64(const S: string): Boolean;
var
  I: Integer;
begin
  Result := Length(S) = 64;
  if Result then
    for I := 1 to 64 do
      if not (S[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then Exit(False);
end;

function Unescape(const S: string): string;
var
  I: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '\') and (I < Length(S)) then
    begin
      Inc(I);
      case S[I] of
        'n': Result := Result + #10;
        'r': Result := Result + #13;
      else
        Result := Result + S[I];
      end;
    end
    else
      Result := Result + S[I];
    Inc(I);
  end;
end;

function ParseChecksumLine(const ALine: string; out AHash, AName: string): Boolean;
var
  L: string;
  Escaped: Boolean;
  P: Integer;
begin
  Result := False;
  AHash := '';
  AName := '';
  L := ALine;
  if (L <> '') and (L[Length(L)] = #13) then SetLength(L, Length(L) - 1);
  if (Trim(L) = '') or (L[1] = '#') then Exit;
  // BSD: SHA256 (name) = hash
  if Copy(L, 1, 8) = 'SHA256 (' then
  begin
    P := Pos(') = ', L);
    if P = 0 then Exit;
    AName := Copy(L, 9, P - 9);
    AHash := LowerCase(Trim(Copy(L, P + 4, MaxInt)));
    Exit(IsHex64(AHash) and (AName <> ''));
  end;
  // GNU: hash  name, or hash *name; a leading \ means the name is escaped.
  Escaped := L[1] = '\';
  if Escaped then Delete(L, 1, 1);
  AHash := LowerCase(Copy(L, 1, 64));
  if not IsHex64(AHash) or (Length(L) < 67) or (L[65] <> ' ') or
     not (L[66] in [' ', '*']) then Exit;
  AName := Copy(L, 67, MaxInt);
  if Escaped then AName := Unescape(AName);
  Result := AName <> '';
end;

{ ---------- TChecksumJob ---------- }

constructor TChecksumJob.Create;
begin
  inherited Create;
  Paths := TStringList.Create;
  Results := TStringList.Create;
end;

function TChecksumJob.HashOf(const APath: string; out AHash: string): Boolean;
var
  H: TMultiHasher;
begin
  AHash := '';
  Detail := ExtractFileName(APath);
  Result := HashFile(APath, [haSHA256], H, @HashProgress);
  try
    if Result then AHash := H.Digest(haSHA256);
  finally
    H.Free;
  end;
  Inc(FBase, Max(Int64(0), FileSizeOf(APath)));
  Done := FBase;
end;

procedure TChecksumJob.HashProgress(ADone: Int64; var ACancel: Boolean);
begin
  Done := FBase + ADone;
  ACancel := not WaitIfPaused;
end;

procedure TChecksumJob.Run;
begin
  State := jsRunning;
  FBase := 0;
  try
    if Mode = cmVerify then RunVerify else RunMake;
  finally
    Detail := '';
  end;
end;

procedure TChecksumJob.RunMake;
var
  Lines: TStringList;
  I: Integer;
  Hash, LastHash, Dir: string;
  St: TFileInfo;
begin
  LastHash := '';
  Lines := TStringList.Create;
  try
    Total := 0;
    for I := 0 to Paths.Count - 1 do
      if FileInfo(Paths[I], St) and St.IsFile then Inc(Total, St.Size);
    if Mode = cmSave then Dir := ExtractFileDir(SumFile)
    else Dir := ExtractFileDir(Paths[0]);
    for I := 0 to Paths.Count - 1 do
    begin
      if CancelRequested then Exit;
      if not (FileInfo(Paths[I], St) and St.IsFile) then
      begin
        AddError('Skipped (not a file): ' + ExtractFileName(Paths[I]));
        Continue;
      end;
      if HashOf(Paths[I], Hash) then
      begin
        LastHash := Hash;
        Lines.Add(ChecksumLine(Hash, ExtractRelativePath(IncludeTrailingPathDelimiter(Dir), Paths[I])));
      end
      else if not CancelRequested then
        AddError('Cannot read ' + Paths[I] + ': ' + LastErrorText);
    end;
    if CancelRequested or (Lines.Count = 0) then Exit;
    if Mode = cmCopy then
    begin
      // One file: the bare hash, ready to paste. Several: sha256sum lines.
      if Lines.Count = 1 then
        Output := LastHash
      else
        Output := Lines.Text;
    end
    else
    begin
      Lines.LineBreak := #10;
      try
        Lines.SaveToFile(SumFile);
      except
        on E: Exception do
          AddError('Cannot write ' + SumFile + ': ' + E.Message);
      end;
    end;
  finally
    Lines.Free;
  end;
end;

procedure TChecksumJob.RunVerify;
var
  Lines, Hashes, Names: TStringList;
  I: Integer;
  Hash, Name, Path, Got, Dir: string;
  St: TFileInfo;
begin
  Lines := TStringList.Create;
  Hashes := TStringList.Create;
  Names := TStringList.Create;
  try
    try
      Lines.LoadFromFile(SumFile);
    except
      on E: Exception do
      begin
        AddError('Cannot read ' + SumFile + ': ' + E.Message);
        Exit;
      end;
    end;
    Dir := ExtractFileDir(SumFile);
    Total := 0;
    for I := 0 to Lines.Count - 1 do
      if ParseChecksumLine(Lines[I], Hash, Name) then
      begin
        Hashes.Add(Hash);
        Names.Add(Name);
        if FileInfo(CombinePath(Dir, Name), St) and St.IsFile then Inc(Total, St.Size);
      end;
    if Names.Count = 0 then
    begin
      AddError(ExtractFileName(SumFile) + ' holds no SHA-256 entries.');
      Exit;
    end;
    for I := 0 to Names.Count - 1 do
    begin
      if CancelRequested then Exit;
      Inc(Checked);
      if (Names[I] <> '') and (Names[I][1] = '/') then Path := Names[I]
      else Path := CombinePath(Dir, Names[I]);
      if not (FileInfo(Path, St) and St.IsFile) then
      begin
        AddError('MISSING   ' + Names[I]);
        Results.AddObject(Names[I], TObject(PtrInt(Ord(vrMissing))));
      end
      else if not HashOf(Path, Got) then
      begin
        if CancelRequested then Exit;
        AddError('UNREADABLE  ' + Names[I]);
        Results.AddObject(Names[I], TObject(PtrInt(Ord(vrUnreadable))));
      end
      else if Got <> Hashes[I] then
      begin
        AddError('DIFFERS   ' + Names[I]);
        Results.AddObject(Names[I], TObject(PtrInt(Ord(vrDiffers))));
      end
      else
      begin
        Inc(Matched);
        Results.AddObject(Names[I], TObject(PtrInt(Ord(vrMatch))));
      end;
    end;
  finally
    Names.Free;
    Hashes.Free;
    Lines.Free;
  end;
end;

destructor TChecksumJob.Destroy;
begin
  Paths.Free;
  Results.Free;
  inherited Destroy;
end;

end.
