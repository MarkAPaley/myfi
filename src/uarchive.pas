unit uArchive;

{ Archive helpers on top of the 7z command line (tar for the tar family,
  which 7z would otherwise unpack in two layers). Listing is used for smart
  extraction and for the zip-slip safety check. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, StrUtils, uUtils, uJobs;

type
  TCompressOptions = record
    ArchiveName: string;
    Format: string;        // 'zip' or '7z'
    Level: Integer;        // 0..9
    Password: string;
    SplitSize: string;     // '' or e.g. 100m, 4g
  end;

function IsArchiveName(const AName: string): Boolean;
function IsTarFamily(const AName: string): Boolean;
function ArchiveBaseName(const AName: string): string;
function SevenZipError(const AOutput: string): string;

{ Lists the archive's top-level entries. ANeedPassword is set when the
  archive (or its file list) is encrypted and no or a wrong password was
  given. AUnsafe is set when any entry is absolute or climbs out with "..". }
function ListArchiveTop(const AArchive, APassword: string; ATop: TStrings;
  out AEncrypted, ANeedPassword, AUnsafe: Boolean; out AError: string): Boolean;

function MakeExtractJob(const AArchive, ADestDir, APassword: string): TProcessJob;
function MakeTestJob(const AArchive, APassword: string): TProcessJob;
function MakeCompressJob(const ADir: string; ANames: TStrings;
  const AOpts: TCompressOptions): TProcessJob;

implementation

const
  ArchiveExts: array[0..17] of string = ('zip', '7z', 'rar', 'tar', 'tgz', 'tar.gz',
    'tar.xz', 'txz', 'tar.bz2', 'tbz2', 'tar.zst', 'tar.lz', 'gz', 'xz', 'bz2',
    'cab', 'iso', 'jar');

function ArchiveBaseName(const AName: string): string;
var
  E: string;
begin
  SplitExt(AName, Result, E);
  if AnsiEndsText('.7z', Result) or AnsiEndsText('.zip', Result) then
    Result := ChangeFileExt(Result, '');   // name.7z.001 -> name
  if Result = '' then Result := AName + '-extracted';
end;

function IsArchiveName(const AName: string): Boolean;
var
  E: string;
  I: Integer;
begin
  E := ExtOf(AName);
  for I := Low(ArchiveExts) to High(ArchiveExts) do
    if E = ArchiveExts[I] then Exit(True);
  // split 7z/zip volumes: name.7z.001
  Result := AnsiEndsText('.7z.001', AName) or AnsiEndsText('.zip.001', AName);
end;

function IsTarFamily(const AName: string): Boolean;
var
  E: string;
begin
  E := ExtOf(AName);
  Result := (E = 'tar') or (E = 'tgz') or (E = 'txz') or (E = 'tbz2') or
    (Copy(E, 1, 4) = 'tar.');
end;

function MakeCompressJob(const ADir: string; ANames: TStrings;
  const AOpts: TCompressOptions): TProcessJob;
var
  I: Integer;
begin
  Result := TProcessJob.Create;
  Result.Title := 'Compress to ' + AOpts.ArchiveName;
  Result.DevKey := StatDev(ADir);
  Result.Exe := Find7z;
  Result.WorkDir := ADir;      // names are relative, so paths inside stay relative
  Result.Args.Add('a');
  Result.Args.Add('-t' + AOpts.Format);
  Result.Args.Add('-mx=' + IntToStr(AOpts.Level));
  if AOpts.Password <> '' then
  begin
    Result.Args.Add('-p' + AOpts.Password);
    if AOpts.Format = '7z' then
      Result.Args.Add('-mhe=on')       // hide file names too
    else
      Result.Args.Add('-mem=AES256');
  end;
  if AOpts.SplitSize <> '' then
    Result.Args.Add('-v' + AOpts.SplitSize);
  {$IFDEF WINDOWS}
  Result.Args.Add('-sccUTF-8');   // UTF-8 output, not the OEM code page
  {$ENDIF}
  Result.Args.Add('-bsp1');
  Result.Args.Add('-bso0');
  Result.Args.Add('--');
  Result.Args.Add(CombinePath(ADir, AOpts.ArchiveName));
  for I := 0 to ANames.Count - 1 do
    Result.Args.Add(ANames[I]);
end;

function MakeExtractJob(const AArchive, ADestDir, APassword: string): TProcessJob;
begin
  Result := TProcessJob.Create;
  Result.Title := 'Extract ' + ExtractFileName(AArchive);
  Result.DevKey := StatDev(ADestDir);
  if IsTarFamily(AArchive) then
  begin
    Result.Exe := 'tar';
    Result.Total := 0;     // tar gives no percentage
    Result.Args.Add('-xf');
    Result.Args.Add(AArchive);
    Result.Args.Add('-C');
    Result.Args.Add(ADestDir);
  end
  else
  begin
    Result.Exe := Find7z;
    Result.Args.Add('x');
    {$IFDEF WINDOWS}
    Result.Args.Add('-sccUTF-8');   // UTF-8 output, not the OEM code page
    {$ENDIF}
    Result.Args.Add('-bsp1');
    Result.Args.Add('-bso0');
    Result.Args.Add('-aos');          // never overwrite silently
    Result.Args.Add('-o' + ADestDir);
    if APassword <> '' then
      Result.Args.Add('-p' + APassword);
    Result.Args.Add('--');
    Result.Args.Add(AArchive);
  end;
end;

function MakeTestJob(const AArchive, APassword: string): TProcessJob;
begin
  Result := TProcessJob.Create;
  Result.Title := 'Test ' + ExtractFileName(AArchive);
  Result.DevKey := StatDev(AArchive);
  if IsTarFamily(AArchive) then
  begin
    Result.Exe := 'tar';
    Result.Total := 0;
    Result.Args.Add('-tf');
    Result.Args.Add(AArchive);
  end
  else
  begin
    Result.Exe := Find7z;
    Result.Args.Add('t');
    {$IFDEF WINDOWS}
    Result.Args.Add('-sccUTF-8');   // UTF-8 output, not the OEM code page
    {$ENDIF}
    Result.Args.Add('-bsp1');
    Result.Args.Add('-bso0');
    if APassword <> '' then
      Result.Args.Add('-p' + APassword);
    Result.Args.Add('--');
    Result.Args.Add(AArchive);
  end;
end;

{ Keeps 7-Zip's error lines and drops its banner and progress noise. }
function SevenZipError(const AOutput: string): string;
var
  SL: TStringList;
  I: Integer;
  L: string;
begin
  Result := '';
  SL := TStringList.Create;
  try
    SL.Text := StringReplace(AOutput, #8, '', [rfReplaceAll]);
    for I := 0 to SL.Count - 1 do
    begin
      L := Trim(SL[I]);
      if AnsiStartsText('ERROR', L) or AnsiContainsText(L, 'Can not open') or
         AnsiContainsText(L, 'is not archive') or AnsiContainsText(L, 'Unexpected end') or
         AnsiContainsText(L, 'Data Error') or AnsiContainsText(L, 'CRC Failed') or
         AnsiContainsText(L, 'Wrong password') then
      begin
        if Result <> '' then Result := Result + LineEnding;
        Result := Result + L;
      end;
    end;
    if Result = '' then
      for I := SL.Count - 1 downto 0 do
        if Trim(SL[I]) <> '' then
        begin
          Result := Trim(SL[I]);
          Break;
        end;
  finally
    SL.Free;
  end;
end;

function TopComponent(const APath: string; out AUnsafe: Boolean): string;
var
  P: string;
  I: Integer;
begin
  P := APath;
  {$IFDEF WINDOWS}
  // 7-Zip lists with backslashes on Windows; a drive letter is absolute.
  P := StringReplace(P, '\', '/', [rfReplaceAll]);
  AUnsafe := (Length(P) >= 2) and (P[2] = ':');
  if (P <> '') and (P[1] = '/') then AUnsafe := True;
  {$ELSE}
  AUnsafe := (P <> '') and (P[1] = '/');
  {$ENDIF}
  if Pos('../', P + '/') > 0 then
  begin
    if (P = '..') or AnsiStartsStr('../', P) or (Pos('/../', '/' + P + '/') > 0) then
      AUnsafe := True;
  end;
  while AnsiStartsStr('./', P) do
    Delete(P, 1, 2);
  while (P <> '') and (P[1] = '/') do
    Delete(P, 1, 1);
  I := Pos('/', P);
  if I > 0 then
    Result := Copy(P, 1, I - 1)
  else
    Result := P;
end;

function ListArchiveTop(const AArchive, APassword: string; ATop: TStrings;
  out AEncrypted, ANeedPassword, AUnsafe: Boolean; out AError: string): Boolean;
var
  Exe, Output, Line, T: string;
  Lines: TStringList;
  Code, I: Integer;
  InList, Bad: Boolean;
begin
  ATop.Clear;
  AEncrypted := False;
  ANeedPassword := False;
  AUnsafe := False;
  AError := '';
  Result := False;
  Lines := TStringList.Create;
  try
    if IsTarFamily(AArchive) then
    begin
      Code := RunCapture('tar', ['-tf', AArchive], Output, False);
      if Code <> 0 then
      begin
        AError := 'tar could not read the archive.';
        Exit;
      end;
      Lines.Text := Output;
      for I := 0 to Lines.Count - 1 do
      begin
        if Trim(Lines[I]) = '' then Continue;
        T := TopComponent(Lines[I], Bad);
        if Bad then AUnsafe := True;
        if (T <> '') and (ATop.IndexOf(T) < 0) then ATop.Add(T);
      end;
      Exit(True);
    end;

    Exe := Find7z;
    if Exe = '' then
    begin
      {$IFDEF WINDOWS}
      AError := 'The 7z command was not found. Install 7-Zip from https://www.7-zip.org';
      {$ELSE}
      AError := 'The 7z command was not found. Install it with: sudo apt install 7zip';
      {$ENDIF}
      Exit;
    end;
    if APassword <> '' then
      Code := RunCapture(Exe, ['l', '-slt', {$IFDEF WINDOWS}'-sccUTF-8', {$ENDIF}'-p' + APassword, '--', AArchive], Output)
    else
      Code := RunCapture(Exe, ['l', '-slt', {$IFDEF WINDOWS}'-sccUTF-8', {$ENDIF}'--', AArchive], Output);
    if (Code <> 0) and (Pos('password', LowerCase(Output)) > 0) then
    begin
      AEncrypted := True;
      ANeedPassword := True;
      Exit;
    end;
    if Code <> 0 then
    begin
      AError := SevenZipError(Output);
      Exit;
    end;
    Lines.Text := Output;
    InList := False;
    for I := 0 to Lines.Count - 1 do
    begin
      Line := Lines[I];
      if AnsiStartsStr('----------', Line) then
      begin
        InList := True;
        Continue;
      end;
      if not InList then Continue;
      if AnsiStartsStr('Path = ', Line) then
      begin
        T := TopComponent(Copy(Line, 8, MaxInt), Bad);
        if Bad then AUnsafe := True;
        if (T <> '') and (ATop.IndexOf(T) < 0) then ATop.Add(T);
      end
      else if Line = 'Encrypted = +' then
        AEncrypted := True;
    end;
    if AEncrypted and (APassword = '') then
      ANeedPassword := True;
    Result := True;
  finally
    Lines.Free;
  end;
end;

end.
