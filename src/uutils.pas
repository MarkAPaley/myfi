unit uUtils;

{ Shared helpers for myfi: path joining, natural Unicode-aware comparison,
  extensions, size formatting, URI encoding, process launching, XDG folders. }

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses
  Classes, SysUtils, BaseUnix, Unix, Process, LazUTF8, LazFileUtils;

type
  TFilePath = record
    { Joins a directory and a name with exactly one separator between them.
      An absolute AName is returned unchanged. }
    class function Combine(const ADir, AName: string): string; static;
  end;

function CombinePath(const ADir, AName: string): string;
function ParentDir(const APath: string): string;
function NormalizeDir(const APath: string): string;

{ Natural, case-insensitive, Unicode-aware compare: 'file2' < 'file10'. }
function NaturalCompare(const A, B: string): Integer;

{ Splits a file name into base and extension. Compound extensions such as
  tar.gz count as one. A leading dot alone (".bashrc") is not an extension.
  AExt is returned without its dot, in the original case. }
procedure SplitExt(const AName: string; out ABase, AExt: string);
function ExtOf(const AName: string): string;          // lower case, no dot

function FormatSize(ABytes: Int64): string;
function FormatCount(N: Int64): string;

function URIEncodePath(const APath: string): string;   // file:///... form
function URIDecode(const S: string): string;

function ShellQuote(const S: string): string;

{ Runs a program, waits, and captures stdout (and stderr if AMergeErr).
  Returns the exit code, or -1 if the program could not be started. }
function RunCapture(const AExe: string; const AArgs: array of string;
  out AOutput: string; AMergeErr: Boolean = True; const ADir: string = ''): Integer;
{ Starts a program fully detached from myfi (no zombie, no shared lifetime). }
procedure LaunchDetached(const AExe: string; const AArgs: array of string;
  const ADir: string = '');
{ Runs a shell command line detached, in ADir. }
procedure LaunchShell(const ACommand, ADir: string);
function FindExe(const AName: string): string;

function HomeDir: string;
{ Standard XDG user folders (Desktop, Documents, ...), resolved from
  ~/.config/user-dirs.dirs. Keys are the XDG names (DESKTOP, DOCUMENTS ...). }
function XdgUserDirs: TStringList;
function XdgUserDir(const AKey: string): string;

{ Writes AText to AFileName atomically: temporary file, fsync, rename. }
procedure AtomicWriteText(const AFileName, AText: string);

function UniqueName(const ADir, AName: string): string;
function PathIsUnder(const APath, ARoot: string): Boolean;
function BlendColorRGB(C1, C2: LongInt; AFraction: Double): LongInt;

function FreeSpaceInfo(const APath: string; out AFree, ATotal: Int64): Boolean;
function StatDev(const APath: string): QWord;
function FileSizeOf(const APath: string): Int64;

implementation

class function TFilePath.Combine(const ADir, AName: string): string;
var
  N: string;
  SB: TStringBuilder;
begin
  if AName = '' then
    Exit(ADir);
  if (ADir = '') or (AName[1] = PathDelim) then
    Exit(AName);
  N := AName;
  while (Length(N) > 0) and (N[1] = PathDelim) do
    Delete(N, 1, 1);
  SB := TStringBuilder.Create(Length(ADir) + Length(N) + 1);
  try
    SB.Append(ADir);
    if ADir[Length(ADir)] <> PathDelim then
      SB.Append(PathDelim);
    SB.Append(N);
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function CombinePath(const ADir, AName: string): string;
begin
  Result := TFilePath.Combine(ADir, AName);
end;

function NormalizeDir(const APath: string): string;
begin
  Result := APath;
  while (Length(Result) > 1) and (Result[Length(Result)] = PathDelim) do
    Delete(Result, Length(Result), 1);
  if Result = '' then
    Result := PathDelim;
end;

function ParentDir(const APath: string): string;
var
  P: string;
  I: Integer;
begin
  P := NormalizeDir(APath);
  if P = PathDelim then
    Exit(PathDelim);
  I := Length(P);
  while (I > 0) and (P[I] <> PathDelim) do
    Dec(I);
  if I <= 1 then
    Result := PathDelim
  else
    Result := Copy(P, 1, I - 1);
end;

function IsDigitByte(C: Char): Boolean; inline;
begin
  Result := (C >= '0') and (C <= '9');
end;

function NaturalCompare(const A, B: string): Integer;
var
  IA, IB, SA, SB, LA, LB: Integer;
  ChunkA, ChunkB, DA, DB: string;
begin
  IA := 1;
  IB := 1;
  LA := Length(A);
  LB := Length(B);
  while (IA <= LA) and (IB <= LB) do
  begin
    if IsDigitByte(A[IA]) and IsDigitByte(B[IB]) then
    begin
      SA := IA;
      while (IA <= LA) and IsDigitByte(A[IA]) do Inc(IA);
      SB := IB;
      while (IB <= LB) and IsDigitByte(B[IB]) do Inc(IB);
      DA := Copy(A, SA, IA - SA);
      DB := Copy(B, SB, IB - SB);
      while (Length(DA) > 1) and (DA[1] = '0') do Delete(DA, 1, 1);
      while (Length(DB) > 1) and (DB[1] = '0') do Delete(DB, 1, 1);
      if Length(DA) <> Length(DB) then
        Exit(Ord(Length(DA) > Length(DB)) * 2 - 1);
      Result := CompareStr(DA, DB);
      if Result <> 0 then
        Exit(Ord(Result > 0) * 2 - 1);
    end
    else
    begin
      SA := IA;
      while (IA <= LA) and not IsDigitByte(A[IA]) do Inc(IA);
      SB := IB;
      while (IB <= LB) and not IsDigitByte(B[IB]) do Inc(IB);
      ChunkA := Copy(A, SA, IA - SA);
      ChunkB := Copy(B, SB, IB - SB);
      Result := UTF8CompareText(ChunkA, ChunkB);
      if Result <> 0 then
        Exit(Ord(Result > 0) * 2 - 1);
    end;
  end;
  if (IA > LA) and (IB > LB) then
    Result := UTF8CompareStr(A, B)   // equal ignoring case: stable tie-break
  else if IA > LA then
    Result := -1
  else
    Result := 1;
end;

const
  CompoundExts: array[0..7] of string =
    ('.tar.gz', '.tar.xz', '.tar.bz2', '.tar.zst', '.tar.lz', '.tar.lzma',
     '.tar.7z', '.tar.z');

procedure SplitExt(const AName: string; out ABase, AExt: string);
var
  Lower: string;
  I, P: Integer;
begin
  Lower := UTF8LowerCase(AName);
  for I := Low(CompoundExts) to High(CompoundExts) do
    if (Length(Lower) > Length(CompoundExts[I])) and
       (Copy(Lower, Length(Lower) - Length(CompoundExts[I]) + 1, MaxInt) = CompoundExts[I]) then
    begin
      P := Length(AName) - Length(CompoundExts[I]) + 1;
      ABase := Copy(AName, 1, P - 1);
      AExt := Copy(AName, P + 1, MaxInt);
      Exit;
    end;
  P := Length(AName);
  while (P > 0) and (AName[P] <> '.') do
    Dec(P);
  if (P <= 1) or (P = Length(AName)) then
  begin
    ABase := AName;
    AExt := '';
  end
  else
  begin
    ABase := Copy(AName, 1, P - 1);
    AExt := Copy(AName, P + 1, MaxInt);
  end;
end;

function ExtOf(const AName: string): string;
var
  B: string;
begin
  SplitExt(AName, B, Result);
  Result := UTF8LowerCase(Result);
end;

function FormatSize(ABytes: Int64): string;
const
  Units: array[0..5] of string = ('bytes', 'kB', 'MB', 'GB', 'TB', 'PB');
var
  V: Double;
  U: Integer;
begin
  if ABytes < 0 then
    Exit('');
  if ABytes < 1000 then
    Exit(IntToStr(ABytes) + ' bytes');
  V := ABytes;
  U := 0;
  while (V >= 1000) and (U < High(Units)) do
  begin
    V := V / 1000;
    Inc(U);
  end;
  if V >= 100 then
    Result := Format('%.0f %s', [V, Units[U]])
  else
    Result := Format('%.1f %s', [V, Units[U]]);
end;

function FormatCount(N: Int64): string;
begin
  Result := Format('%.0n', [N * 1.0]);
end;

function URIEncodePath(const APath: string): string;
const
  Safe = ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~', '/'];
var
  SB: TStringBuilder;
  I: Integer;
begin
  SB := TStringBuilder.Create(Length(APath) + 16);
  try
    SB.Append('file://');
    for I := 1 to Length(APath) do
      if APath[I] in Safe then
        SB.Append(APath[I])
      else
        SB.Append('%' + IntToHex(Ord(APath[I]), 2));
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function URIDecode(const S: string): string;
var
  I, V: Integer;
  Buf: RawByteString;
  N: Integer;
begin
  SetLength(Buf, Length(S));
  N := 0;
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '%') and (I + 2 <= Length(S)) and
       TryStrToInt('$' + Copy(S, I + 1, 2), V) then
    begin
      Inc(N);
      Buf[N] := Chr(V);
      Inc(I, 3);
    end
    else
    begin
      Inc(N);
      Buf[N] := S[I];
      Inc(I);
    end;
  end;
  SetLength(Buf, N);
  SetCodePage(Buf, CP_UTF8, False);
  Result := Buf;
end;

function ShellQuote(const S: string): string;
begin
  Result := '''' + StringReplace(S, '''', '''\''''', [rfReplaceAll]) + '''';
end;

function FindExe(const AName: string): string;
var
  Dirs: TStringList;
  I: Integer;
  Candidate: string;
begin
  Result := '';
  if Pos(PathDelim, AName) > 0 then
  begin
    if FpAccess(AName, X_OK) = 0 then Result := AName;
    Exit;
  end;
  Dirs := TStringList.Create;
  try
    Dirs.Delimiter := ':';
    Dirs.StrictDelimiter := True;
    Dirs.DelimitedText := GetEnvironmentVariable('PATH');
    for I := 0 to Dirs.Count - 1 do
    begin
      if Dirs[I] = '' then Continue;
      Candidate := CombinePath(Dirs[I], AName);
      if (FpAccess(Candidate, X_OK) = 0) and not DirectoryExists(Candidate) then
        Exit(Candidate);
    end;
  finally
    Dirs.Free;
  end;
end;

function RunCapture(const AExe: string; const AArgs: array of string;
  out AOutput: string; AMergeErr: Boolean; const ADir: string): Integer;
var
  P: TProcess;
  Buf: array[0..65535] of Byte;
  N: LongInt;
  OutS: TMemoryStream;
  S: RawByteString;
  I: Integer;
begin
  AOutput := '';
  Result := -1;
  P := TProcess.Create(nil);
  OutS := TMemoryStream.Create;
  try
    P.Executable := AExe;
    for I := Low(AArgs) to High(AArgs) do
      P.Parameters.Add(AArgs[I]);
    if ADir <> '' then
      P.CurrentDirectory := ADir;
    P.Options := [poUsePipes];
    if AMergeErr then
      P.Options := P.Options + [poStderrToOutPut];
    try
      P.Execute;
    except
      Exit(-1);
    end;
    P.CloseInput;
    repeat
      N := 0;
      if P.Output.NumBytesAvailable > 0 then
      begin
        N := P.Output.Read(Buf, SizeOf(Buf));
        if N > 0 then OutS.WriteBuffer(Buf, N);
      end
      else if not AMergeErr and (P.Stderr.NumBytesAvailable > 0) then
        P.Stderr.Read(Buf, SizeOf(Buf))
      else if P.Running then
        Sleep(5);
    until (N = 0) and not P.Running;
    repeat
      N := P.Output.Read(Buf, SizeOf(Buf));
      if N > 0 then OutS.WriteBuffer(Buf, N);
    until N <= 0;
    P.WaitOnExit;
    Result := P.ExitStatus;
    SetLength(S, OutS.Size);
    if OutS.Size > 0 then
      Move(OutS.Memory^, S[1], OutS.Size);
    SetCodePage(S, CP_UTF8, False);
    AOutput := S;
  finally
    OutS.Free;
    P.Free;
  end;
end;

procedure LaunchDetached(const AExe: string; const AArgs: array of string;
  const ADir: string);
var
  P: TProcess;
  I: Integer;
begin
  // sh starts the program in the background and exits at once, so the
  // program is re-parented to init and never becomes our zombie.
  P := TProcess.Create(nil);
  try
    P.Executable := '/bin/sh';
    P.Parameters.Add('-c');
    P.Parameters.Add('setsid "$0" "$@" >/dev/null 2>&1 </dev/null &');
    P.Parameters.Add(AExe);
    for I := Low(AArgs) to High(AArgs) do
      P.Parameters.Add(AArgs[I]);
    if ADir <> '' then
      P.CurrentDirectory := ADir;
    P.Options := [poWaitOnExit];
    P.Execute;
  finally
    P.Free;
  end;
end;

procedure LaunchShell(const ACommand, ADir: string);
begin
  LaunchDetached('/bin/sh', ['-c', ACommand], ADir);
end;

function HomeDir: string;
begin
  Result := NormalizeDir(GetEnvironmentVariable('HOME'));
  if Result = PathDelim then
    Result := NormalizeDir(GetUserDir);
end;

function XdgUserDirs: TStringList;
var
  SL: TStringList;
  I, Eq: Integer;
  Line, Key, Val, FileName: string;
begin
  Result := TStringList.Create;
  FileName := CombinePath(CombinePath(HomeDir, '.config'), 'user-dirs.dirs');
  if not FileExists(FileName) then
    Exit;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(FileName);
    for I := 0 to SL.Count - 1 do
    begin
      Line := Trim(SL[I]);
      if (Line = '') or (Line[1] = '#') then
        Continue;
      Eq := Pos('=', Line);
      if (Eq = 0) or (Copy(Line, 1, 4) <> 'XDG_') then
        Continue;
      Key := Copy(Line, 5, Eq - 5);
      if Copy(Key, Length(Key) - 3, 4) = '_DIR' then
        Key := Copy(Key, 1, Length(Key) - 4);
      Val := Trim(Copy(Line, Eq + 1, MaxInt));
      if (Length(Val) >= 2) and (Val[1] = '"') and (Val[Length(Val)] = '"') then
        Val := Copy(Val, 2, Length(Val) - 2);
      if Copy(Val, 1, 5) = '$HOME' then
        Val := HomeDir + Copy(Val, 6, MaxInt);
      Val := NormalizeDir(Val);
      if Val <> HomeDir then   // an entry pointing at ~ means "not set"
        Result.Values[Key] := Val;
    end;
  finally
    SL.Free;
  end;
end;

function XdgUserDir(const AKey: string): string;
var
  SL: TStringList;
begin
  SL := XdgUserDirs;
  try
    Result := SL.Values[AKey];
  finally
    SL.Free;
  end;
end;

procedure AtomicWriteText(const AFileName, AText: string);
var
  Tmp: string;
  FD: cint;
  Data: RawByteString;
  Written: TSsize;
begin
  ForceDirectories(ExtractFileDir(AFileName));
  Tmp := AFileName + '.tmp';
  Data := AText;
  FD := FpOpen(Tmp, O_WRONLY or O_CREAT or O_TRUNC, &644);
  if FD < 0 then
    raise EInOutError.CreateFmt('Cannot write %s', [Tmp]);
  try
    if Length(Data) > 0 then
    begin
      Written := FpWrite(FD, Data[1], Length(Data));
      if Written <> Length(Data) then
        raise EInOutError.CreateFmt('Short write to %s', [Tmp]);
    end;
    FpFsync(FD);
  finally
    FpClose(FD);
  end;
  if FpRename(Tmp, AFileName) <> 0 then
    raise EInOutError.CreateFmt('Cannot replace %s', [AFileName]);
end;

function UniqueName(const ADir, AName: string): string;
var
  Base, Ext, Candidate: string;
  N: Integer;
begin
  Candidate := CombinePath(ADir, AName);
  if not FileExists(Candidate) and not DirectoryExists(Candidate) and
     (FpReadLink(Candidate) = '') then
    Exit(Candidate);
  SplitExt(AName, Base, Ext);
  N := 2;
  repeat
    if Ext <> '' then
      Candidate := CombinePath(ADir, Format('%s (%d).%s', [Base, N, Ext]))
    else
      Candidate := CombinePath(ADir, Format('%s (%d)', [Base, N]));
    Inc(N);
  until not FileExists(Candidate) and not DirectoryExists(Candidate);
  Result := Candidate;
end;

function PathIsUnder(const APath, ARoot: string): Boolean;
var
  R: string;
begin
  R := NormalizeDir(ARoot);
  if R = PathDelim then
    Exit(True);
  Result := (APath = R) or (Copy(APath, 1, Length(R) + 1) = R + PathDelim);
end;

function BlendColorRGB(C1, C2: LongInt; AFraction: Double): LongInt;
var
  R, G, B: Integer;
begin
  R := Round((C1 and $FF) * (1 - AFraction) + (C2 and $FF) * AFraction);
  G := Round(((C1 shr 8) and $FF) * (1 - AFraction) + ((C2 shr 8) and $FF) * AFraction);
  B := Round(((C1 shr 16) and $FF) * (1 - AFraction) + ((C2 shr 16) and $FF) * AFraction);
  Result := R or (G shl 8) or (B shl 16);
end;

function FreeSpaceInfo(const APath: string; out AFree, ATotal: Int64): Boolean;
var
  Info: TStatFS;
begin
  AFree := -1;
  ATotal := -1;
  Result := FpStatFS(PChar(APath), @Info) = 0;
  if Result then
  begin
    AFree := Int64(Info.bavail) * Int64(Info.bsize);
    ATotal := Int64(Info.blocks) * Int64(Info.bsize);
  end;
end;

function FileSizeOf(const APath: string): Int64;
var
  St: Stat;
begin
  if FpStat(APath, St) = 0 then
    Result := St.st_size
  else
    Result := -1;
end;

function StatDev(const APath: string): QWord;
var
  St: Stat;
begin
  if FpStat(APath, St) = 0 then
    Result := St.st_dev
  else
    Result := 0;
end;

end.
