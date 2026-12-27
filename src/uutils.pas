unit uUtils;

{ Shared helpers for myfi: path joining, natural Unicode-aware comparison,
  extensions, size formatting, URI encoding, process launching, XDG folders. }

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses
  Classes, SysUtils, Process, LazUTF8, LazFileUtils, uOwned, uPlatform;

type
  TFilePath = record
    { Joins a directory and a name with exactly one separator between them.
      An absolute AName is returned unchanged. }    class function Combine(
      const ADir, AName: String): String; static;
  end;

function CombinePath(const ADir, AName: String): String;
function ParentDir(const APath: String): String;
{ A path's last part, for titles and Name fields; a root, which has none,
  is shown whole (Z:\, /). }
function PathDisplayName(const APath: String): String;
{ Drops trailing separators (a root keeps its own: "/", "C:\"); on Windows
  also turns "/" into "\". }
function NormalizeDir(const APath: String): String;
function IsAbsolutePath(const APath: String): Boolean;
{ True for "/" and, on Windows, for "C:\" and "\\server\share". }
function IsRootDir(const APath: String): Boolean;
{ Same path: case-insensitive on Windows. }
function SamePath(const A, B: String): Boolean;

{ Natural, case-insensitive, Unicode-aware compare: 'file2' < 'file10'. }
function NaturalCompare(const A, B: String): Integer;

{ Splits a file name into base and extension. Compound extensions such as
  tar.gz count as one. A leading dot alone (".bashrc") is not an extension.
  AExt is returned without its dot, in the original case. }
procedure SplitExt(const AName: String; out ABase, AExt: String);
function ExtOf(const AName: String): String;          // lower case, no dot

function FormatSize(ABytes: int64): String;
function FormatCount(N: int64): String;

function URIEncodePath(const APath: String): String;   // file:///... form
function URIDecode(const S: String): String;
{ The local path in a file:// URI, or '' when it is not one. }
function URIToPath(const AURI: String): String;

function ShellQuote(const S: String): String;

{ Runs a program, waits, and captures stdout (and stderr if AMergeErr).
  Returns the exit code, or -1 if the program could not be started. }
function RunCapture(const AExe: String; const AArgs: array of String;
  out AOutput: String; AMergeErr: Boolean = True;
  const ADir: String = ''): Integer;
{ Starts a program fully detached from myfi (no zombie, no shared lifetime). }
procedure LaunchDetached(const AExe: String; const AArgs: array of String;
  const ADir: String = '');
{ Runs a shell command line detached, in ADir. }
procedure LaunchShell(const ACommand, ADir: String);
function FindExe(const AName: String): String;

function HomeDir: String;
{ Standard XDG user folders (Desktop, Documents, ...), resolved from
  ~/.config/user-dirs.dirs. Keys are the XDG names (DESKTOP, DOCUMENTS ...). }
function XdgUserDirs: TStringList;
function XdgUserDir(const AKey: String): String;

{ Writes AText to AFileName atomically: temporary file, fsync, rename. }
procedure AtomicWriteText(const AFileName, AText: String);

function UniqueName(const ADir, AName: String): String;

{ Two paths kept as one string (undo records, copy results). Not "A=B":
  paths may hold "=" (network mounts: sftp:host=…); #1 never appears in one. }
const
  PairSep = #1;

function MakePair(const A, B: String): String;
function PairFirst(const S: String): String;
function PairSecond(const S: String): String;

function PathIsUnder(const APath, ARoot: String): Boolean;
function BlendColorRGB(C1, C2: LongInt; AFraction: double): LongInt;

function FreeSpaceInfo(const APath: String; out AFree, ATotal: int64): Boolean;
function StatDev(const APath: String): QWord;

{$IFDEF WINDOWS}
{ SysUtils' versions give up on reparse points they cannot resolve (OneDrive
  placeholders, Wine's links into Linux folders); these ask the file system
  directly.  Units list uUtils after SysUtils, so these are the ones used. }
function DirectoryExists(const APath: String): Boolean;
function FileExists(const APath: String): Boolean;
{$ENDIF}
function FileSizeOf(const APath: String): int64;

implementation

class function TFilePath.Combine(const ADir, AName: String): String;
var
  N: String;
  SB: TStringBuilder;
  SBOwner: specialize TOwned<TStringBuilder>;
begin
  if AName = '' then Exit(ADir);
  if (ADir = '') or IsAbsolutePath(AName) then Exit(AName);
  N := AName;
  {$IFDEF WINDOWS}
  N := StringReplace(N, '/', '\', [rfReplaceAll]);
  {$ENDIF}
  while (Length(N) > 0) and (N[1] = PathDelim) do Delete(N, 1, 1);
  SB := SBOwner.Own(TStringBuilder.Create(Length(ADir) + Length(N) + 1));
  SB.Append(ADir);
  if not (ADir[Length(ADir)] in AllowDirectorySeparators) then
    SB.Append(PathDelim);
  SB.Append(N);
  Result := SB.ToString;
end;

function CombinePath(const ADir, AName: String): String;
begin
  Result := TFilePath.Combine(ADir, AName);
end;

function IsDigitByte(C: char): Boolean; inline;
begin
  Result := (C >= '0') and (C <= '9');
end;

function NaturalCompare(const A, B: String): Integer;
var
  IA, IB, SA, SB, LA, LB: Integer;
  ChunkA, ChunkB, DA, db: String;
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
      db := Copy(B, SB, IB - SB);
      while (Length(DA) > 1) and (DA[1] = '0') do Delete(DA, 1, 1);
      while (Length(db) > 1) and (db[1] = '0') do Delete(db, 1, 1);
      if Length(DA) <> Length(db) then
        Exit(Ord(Length(DA) > Length(db)) * 2 - 1);
      Result := CompareStr(DA, db);
      if Result <> 0 then Exit(Ord(Result > 0) * 2 - 1);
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
      if Result <> 0 then Exit(Ord(Result > 0) * 2 - 1);
    end;
  end;
  if (IA > LA) and (IB > LB) then
    Result := UTF8CompareStr(A, B)   // equal ignoring case: stable tie-break
  else if IA > LA then Result := -1
  else
    Result := 1;
end;

function IsAbsolutePath(const APath: String): Boolean;
begin
  {$IFDEF WINDOWS}
  Result := ((Length(APath) >= 3) and (APath[2] = ':') and
    (APath[3] in ['\', '/'])) or ((APath <> '') and (APath[1] in ['\', '/']));
  {$ELSE}
  Result := (APath <> '') and (APath[1] = '/');
  {$ENDIF}
end;

{$IFDEF WINDOWS}
{ Length of the root part of a normalized Windows path: 3 for "C:\", the
  length of "\\server\share" for a UNC path, 1 for "\", else 0. }
function RootLength(const P: String): Integer;
var
  I, Seps: Integer;
begin
  Result := 0;
  if (Length(P) >= 2) and (P[2] = ':') then
  begin
    if (Length(P) >= 3) and (P[3] = '\') then Result := 3 else Result := 2;
  end
  else if Copy(P, 1, 2) = '\\' then
  begin
    Seps := 0;
    I := 3;
    while I <= Length(P) do
    begin
      if P[I] = '\' then
      begin
        Inc(Seps);
        if Seps = 2 then Exit(I - 1);
      end;
      Inc(I);
    end;
    Result := Length(P);
  end
  else if (P <> '') and (P[1] = '\') then Result := 1;
end;
{$ENDIF}

function NormalizeDir(const APath: String): String;
{$IFDEF WINDOWS}
var
  R: Integer;
begin
  Result := StringReplace(APath, '/', '\', [rfReplaceAll]);
  if Result = '' then Exit('\');
  if (Length(Result) = 2) and (Result[2] = ':') then Result := Result + '\';
  R := RootLength(Result);
  while (Length(Result) > R) and (Length(Result) > 1) and
    (Result[Length(Result)] = '\') do Delete(Result, Length(Result), 1);
  if (Length(Result) >= 2) and (Result[2] = ':') then
    Result[1] := UpCase(Result[1]);
end;
{$ELSE}
begin
  Result := APath;
  while (Length(Result) > 1) and (Result[Length(Result)] = PathDelim) do
    Delete(Result, Length(Result), 1);
  if Result = '' then
    Result := PathDelim;
end;
{$ENDIF}

function IsRootDir(const APath: String): Boolean;
{$IFDEF WINDOWS}
var
  P: String;
begin
  P := NormalizeDir(APath);
  Result := RootLength(P) >= Length(P);
end;
{$ELSE}
begin
  Result := NormalizeDir(APath) = PathDelim;
end;
{$ENDIF}

function SamePath(const A, B: String): Boolean;
begin
  {$IFDEF WINDOWS}
  Result := UTF8LowerCase(NormalizeDir(A)) = UTF8LowerCase(NormalizeDir(B));
  {$ELSE}
  Result := NormalizeDir(A) = NormalizeDir(B);
  {$ENDIF}
end;

function ParentDir(const APath: String): String;
var
  P: String;
  I: Integer;
begin
  P := NormalizeDir(APath);
  if IsRootDir(P) then Exit(P);
  I := Length(P);
  while (I > 0) and (P[I] <> PathDelim) do Dec(I);
  {$IFDEF WINDOWS}
  if I <= RootLength(P) then Result := Copy(P, 1, RootLength(P))
  else
    Result := Copy(P, 1, I - 1);
  if Result = '' then Result := P;
  {$ELSE}
  if I <= 1 then
    Result := PathDelim
  else
    Result := Copy(P, 1, I - 1);
  {$ENDIF}
end;

const
  CompoundExts: array[0..7] of String =
    ('.tar.gz', '.tar.xz', '.tar.bz2', '.tar.zst', '.tar.lz',
    '.tar.lzma', '.tar.7z', '.tar.z');

procedure AtomicWriteText(const AFileName, AText: String);
var
  Tmp: String;
  FD: THandle;
  Data: rawbytestring;
  Written: LongInt;
begin
  ForceDirectories(ExtractFileDir(AFileName));
  Tmp := AFileName + '.tmp';
  Data := AText;
  FD := CreateWrite(Tmp, &644);
  if FD = feInvalidHandle then
    raise EInOutError.CreateFmt('Cannot write %s', [Tmp]);
  try
    if Length(Data) > 0 then
    begin
      Written := FileWrite(FD, Data[1], Length(Data));
      if Written <> Length(Data) then
        raise EInOutError.CreateFmt('Short write to %s', [Tmp]);
    end;
    FlushToDisk(FD);
  finally
    FileClose(FD);
  end;
  if not RenameEntry(Tmp, AFileName) then
    raise EInOutError.CreateFmt('Cannot replace %s', [AFileName]);
end;

function BlendColorRGB(C1, C2: LongInt; AFraction: double): LongInt;
var
  R, G, B: Integer;
begin
  R := Round((C1 and $FF) * (1 - AFraction) + (C2 and $FF) * AFraction);
  G := Round(((C1 shr 8) and $FF) * (1 - AFraction) +
    ((C2 shr 8) and $FF) * AFraction);
  B := Round(((C1 shr 16) and $FF) * (1 - AFraction) +
    ((C2 shr 16) and $FF) * AFraction);
  Result := R or (G shl 8) or (B shl 16);
end;

function ExtOf(const AName: String): String;
var
  B: String;
begin
  SplitExt(AName, B, Result);
  Result := UTF8LowerCase(Result);
end;

function FileSizeOf(const APath: String): int64;
var
  Info: TFileInfo;
begin
  if FileInfo(APath, Info) then Result := Info.Size
  else
    Result := -1;
end;

function IsRunnable(const ACandidate: String): Boolean;
begin
  {$IFDEF WINDOWS}
  Result := FileExists(ACandidate) and not DirectoryExists(ACandidate);
  {$ELSE}
  Result := FileIsExecutable(ACandidate) and not DirectoryExists(ACandidate);
  {$ENDIF}
end;

function FindExe(const AName: String): String;
var
  Dirs, Exts: TStringList;
  DirsOwner, ExtsOwner: specialize TOwned<TStringList>;
  I, J: Integer;
  Candidate: String;
begin
  Result := '';
  Exts := ExtsOwner.Own(TStringList.Create);
  Dirs := DirsOwner.Own(TStringList.Create);
  Exts.Add('');
  {$IFDEF WINDOWS}
  // "7z" means 7z.exe; a name that already has an extension is taken as is.
  if ExtractFileExt(AName) = '' then
  begin
    Exts.Delimiter := ';';
    Exts.StrictDelimiter := True;
    Exts.DelimitedText := GetEnvironmentVariable('PATHEXT');
    if Exts.Count = 0 then Exts.DelimitedText := '.COM;.EXE;.BAT;.CMD';
    Exts.Insert(0, '.exe');
  end;
  {$ENDIF}
  if (Pos(PathDelim, AName) > 0) {$IFDEF WINDOWS} or
    (Pos('/', AName) > 0){$ENDIF} then
  begin
    for J := 0 to Exts.Count - 1 do if IsRunnable(AName + Exts[J]) then
        Exit(AName + Exts[J]);
    Exit;
  end;
  Dirs.Delimiter := PathSeparator;
  Dirs.StrictDelimiter := True;
  Dirs.DelimitedText := GetEnvironmentVariable('PATH');
  {$IFDEF WINDOWS}
  Dirs.Insert(0, ExtractFileDir(ParamStr(0)));   // tools shipped beside myfi
  {$ENDIF}
  for I := 0 to Dirs.Count - 1 do
  begin
    if Dirs[I] = '' then Continue;
    for J := 0 to Exts.Count - 1 do
    begin
      Candidate := CombinePath(Trim(Dirs[I]), AName + Exts[J]);
      if IsRunnable(Candidate) then Exit(Candidate);
    end;
  end;
end;

function FormatCount(N: int64): String;
begin
  Result := Format('%.0n', [N * 1.0]);
end;

function PathDisplayName(const APath: String): String;
begin
  Result := ExtractFileName(ExcludeTrailingPathDelimiter(APath));
  if Result = '' then Result := APath;
end;

function FormatSize(ABytes: int64): String;
const
  Units: array[0..5] of String = ('bytes', 'kB', 'MB', 'GB', 'TB', 'PB');
var
  V: double;
  U: Integer;
begin
  if ABytes < 0 then Exit('');
  if ABytes < 1000 then Exit(IntToStr(ABytes) + ' bytes');
  V := ABytes;
  U := 0;
  while (V >= 1000) and (U < High(Units)) do
  begin
    V := V / 1000;
    Inc(U);
  end;
  if V >= 100 then Result := Format('%.0f %s', [V, Units[U]])
  else
    Result := Format('%.1f %s', [V, Units[U]]);
end;

{$IFDEF WINDOWS}
function DirectoryExists(const APath: String): Boolean;
var
  Info: TFileInfo;
begin
  Result := (APath <> '') and uPlatform.FileInfo(APath, Info) and Info.IsDir;
end;

function FileExists(const APath: String): Boolean;
var
  Info: TFileInfo;
begin
  Result := (APath <> '') and uPlatform.FileInfo(APath, Info) and
    not Info.IsDir;
end;
{$ENDIF}

function FreeSpaceInfo(const APath: String; out AFree, ATotal: int64): Boolean;
begin
  Result := DiskSpace(APath, AFree, ATotal);
end;

function HomeDir: String;
begin
  {$IFDEF WINDOWS}
  Result := GetEnvironmentVariable('USERPROFILE');
  {$ELSE}
  Result := GetEnvironmentVariable('HOME');
  {$ENDIF}
  if Result = '' then Result := GetUserDir;
  Result := NormalizeDir(Result);
end;

procedure LaunchDetached(const AExe: String; const AArgs: array of String;
  const ADir: String);
var
  P: TProcess;
  POwner: specialize TOwned<TProcess>;
  I: Integer;
begin
  P := POwner.Own(TProcess.Create(nil));
  {$IFDEF WINDOWS}
  // Windows processes never become zombies: start it and let go.
  P.Executable := AExe;
  if FindExe(AExe) <> '' then P.Executable := FindExe(AExe);
  for I := Low(AArgs) to High(AArgs) do P.Parameters.Add(AArgs[I]);
  if ADir <> '' then P.CurrentDirectory := ADir;
  P.Options := [];
  P.ShowWindow := swoShowNormal;
  {$ELSE}
  // sh starts the program in the background and exits at once, so the
  // program is re-parented to init and never becomes our zombie.
  P.Executable := '/bin/sh';
  P.Parameters.Add('-c');
  P.Parameters.Add('setsid "$0" "$@" >/dev/null 2>&1 </dev/null &');
  P.Parameters.Add(AExe);
  for I := Low(AArgs) to High(AArgs) do
    P.Parameters.Add(AArgs[I]);
  if ADir <> '' then
    P.CurrentDirectory := ADir;
  P.Options := [poWaitOnExit];
  {$ENDIF}
  P.Execute;
end;

procedure LaunchShell(const ACommand, ADir: String);
{$IFDEF WINDOWS}
var
  P: TProcess;
  POwner: specialize TOwned<TProcess>;
  Shell: String;
begin
  // cmd /S /C "…" strips exactly the outer quotes, so the command keeps its
  // own quoting.  No console of its own: a program that wants one (a
  // terminal, "start") opens it.
  Shell := GetEnvironmentVariable('ComSpec');
  if Shell = '' then Shell := 'cmd.exe';
  P := POwner.Own(TProcess.Create(nil));
  P.Executable := Shell;
  P.SkipCommandLineQuotes := True;
  P.Parameters.Add('/S');
  P.Parameters.Add('/C');
  P.Parameters.Add('"' + ACommand + '"');
  if ADir <> '' then P.CurrentDirectory := ADir;
  P.Options := [poNoConsole];
  P.Execute;
end;
{$ELSE}
begin
  LaunchDetached('/bin/sh', ['-c', ACommand], ADir);
end;
{$ENDIF}

function PathIsUnder(const APath, ARoot: String): Boolean;
var
  R, P: String;
begin
  R := NormalizeDir(ARoot);
  P := APath;
  {$IFDEF WINDOWS}
  R := UTF8LowerCase(R);
  P := UTF8LowerCase(NormalizeDir(P));
  if IsRootDir(R) and (R[Length(R)] = PathDelim) then
    Exit(Copy(P, 1, Length(R)) = R);
  {$ELSE}
  if R = PathDelim then
    Exit(True);
  {$ENDIF}
  Result := (P = R) or (Copy(P, 1, Length(R) + 1) = R + PathDelim);
end;

function RunCapture(const AExe: String; const AArgs: array of String;
  out AOutput: String; AMergeErr: Boolean; const ADir: String): Integer;
var
  P: TProcess;
  POwner: specialize TOwned<TProcess>;
  Buf: array[0..65535] of byte;
  N: LongInt;
  OutS: TMemoryStream;
  OutSOwner: specialize TOwned<TMemoryStream>;
  S: rawbytestring;
  I: Integer;
begin
  AOutput := '';
  Result := -1;
  P := POwner.Own(TProcess.Create(nil));
  OutS := OutSOwner.Own(TMemoryStream.Create);
  P.Executable := AExe;
  for I := Low(AArgs) to High(AArgs) do P.Parameters.Add(AArgs[I]);
  if ADir <> '' then P.CurrentDirectory := ADir;
  {$IFDEF WINDOWS}
  if FindExe(AExe) <> '' then P.Executable := FindExe(AExe);
  P.Options := [poUsePipes, poNoConsole];
  {$ELSE}
  P.Options := [poUsePipes];
  {$ENDIF}
  if AMergeErr then P.Options := P.Options + [poStderrToOutPut];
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
    else if P.Running then Sleep(5);
  until (N = 0) and not P.Running;
  repeat
    N := P.Output.Read(Buf, SizeOf(Buf));
    if N > 0 then OutS.WriteBuffer(Buf, N);
  until N <= 0;
  P.WaitOnExit;
  Result := P.ExitStatus;
  SetLength(S, OutS.Size);
  if OutS.Size > 0 then Move(OutS.Memory^, S[1], OutS.Size);
  SetCodePage(S, CP_UTF8, False);
  AOutput := S;
end;

function ShellQuote(const S: String): String;
begin
  {$IFDEF WINDOWS}
  // cmd.exe: a Windows path cannot hold a double quote.
  Result := '"' + S + '"';
  {$ELSE}
  Result := '''' + StringReplace(S, '''', '''\''''', [rfReplaceAll]) + '''';
  {$ENDIF}
end;

procedure SplitExt(const AName: String; out ABase, AExt: String);
var
  Lower: String;
  I, P: Integer;
begin
  Lower := UTF8LowerCase(AName);
  for I := Low(CompoundExts) to High(CompoundExts) do
    if (Length(Lower) > Length(CompoundExts[I])) and
      (Copy(Lower, Length(Lower) - Length(CompoundExts[I]) + 1, MaxInt) =
      CompoundExts[I]) then
    begin
      P := Length(AName) - Length(CompoundExts[I]) + 1;
      ABase := Copy(AName, 1, P - 1);
      AExt := Copy(AName, P + 1, MaxInt);
      Exit;
    end;
  P := Length(AName);
  while (P > 0) and (AName[P] <> '.') do Dec(P);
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

function StatDev(const APath: String): QWord;
begin
  Result := VolumeKey(APath);
end;

function MakePair(const A, B: String): String;
begin
  Result := A + PairSep + B;
end;

function PairFirst(const S: String): String;
var
  P: Integer;
begin
  P := Pos(PairSep, S);
  if P = 0 then Exit(S);
  Result := Copy(S, 1, P - 1);
end;

function PairSecond(const S: String): String;
var
  P: Integer;
begin
  P := Pos(PairSep, S);
  if P = 0 then Exit('');
  Result := Copy(S, P + 1, MaxInt);
end;

function UniqueName(const ADir, AName: String): String;
var
  Base, Ext, Candidate: String;
  N: Integer;
begin
  Candidate := CombinePath(ADir, AName);
  if not PathExistsL(Candidate) then Exit(Candidate);
  SplitExt(AName, Base, Ext);
  N := 2;
  repeat
    if Ext <> '' then Candidate :=
        CombinePath(ADir, Format('%s (%d).%s', [Base, N, Ext]))
    else
      Candidate := CombinePath(ADir, Format('%s (%d)', [Base, N]));
    Inc(N);
  until not PathExistsL(Candidate);
  Result := Candidate;
end;

function URIDecode(const S: String): String;
var
  I, V: Integer;
  Buf: rawbytestring;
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

function URIEncodePath(const APath: String): String;
const
  Safe = ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~', '/'];
var
  SB: TStringBuilder;
  SBOwner: specialize TOwned<TStringBuilder>;
  I: Integer;
  P: String;
begin
  P := APath;
  {$IFDEF WINDOWS}
  // file:///C:/dir for a drive path, file://server/share for a UNC one.
  P := StringReplace(P, '\', '/', [rfReplaceAll]);
  if Copy(P, 1, 2) = '//' then Delete(P, 1, 2)
  else
    P := '/' + P;
  {$ENDIF}
  SB := SBOwner.Own(TStringBuilder.Create(Length(P) + 16));
  SB.Append('file://');
  for I := 1 to Length(P) do
    if (P[I] in Safe) {$IFDEF WINDOWS} or ((I = 3) and (P[I] = ':')){$ENDIF} then
      SB.Append(P[I])
    else
      SB.Append('%' + IntToHex(Ord(P[I]), 2));
  Result := SB.ToString;
end;

function URIToPath(const AURI: String): String;
begin
  if Copy(AURI, 1, 7) <> 'file://' then Exit('');
  Result := URIDecode(Copy(AURI, 8, MaxInt));
  {$IFDEF WINDOWS}
  if (Length(Result) >= 3) and (Result[1] = '/') and (Result[3] = ':') then
    Delete(Result, 1, 1)                       // /C:/dir
  else if (Result <> '') and (Result[1] <> '/') then
    Result := '//' + Result;                   // server/share
  Result := StringReplace(Result, '/', '\', [rfReplaceAll]);
  {$ENDIF}
end;

function XdgUserDir(const AKey: String): String;
var
  SL: TStringList;
  SLOwner: specialize TOwned<TStringList>;
begin
  SL := SLOwner.Own(XdgUserDirs);
  Result := SL.Values[AKey];
end;

function XdgUserDirs: TStringList;
var
  SL: TStringList;
  SLOwner: specialize TOwned<TStringList>;
  I, Eq: Integer;
  Line, Key, Val, FileName: String;
begin
  Result := TStringList.Create;
  {$IFDEF WINDOWS}
  WindowsUserDirs(Result);
  Exit;
  {$ENDIF}
  FileName := CombinePath(CombinePath(HomeDir, '.config'), 'user-dirs.dirs');
  if not FileExists(FileName) then Exit;
  SL := SLOwner.Own(TStringList.Create);
  SL.LoadFromFile(FileName);
  for I := 0 to SL.Count - 1 do
  begin
    Line := Trim(SL[I]);
    if (Line = '') or (Line[1] = '#') then Continue;
    Eq := Pos('=', Line);
    if (Eq = 0) or (Copy(Line, 1, 4) <> 'XDG_') then Continue;
    Key := Copy(Line, 5, Eq - 5);
    if Copy(Key, Length(Key) - 3, 4) = '_DIR' then
      Key := Copy(Key, 1, Length(Key) - 4);
    Val := Trim(Copy(Line, Eq + 1, MaxInt));
    if (Length(Val) >= 2) and (Val[1] = '"') and (Val[Length(Val)] = '"') then
      Val := Copy(Val, 2, Length(Val) - 2);
    if Copy(Val, 1, 5) = '$HOME' then Val := HomeDir + Copy(Val, 6, MaxInt);
    Val := NormalizeDir(Val);
    if Val <> HomeDir then   // an entry pointing at ~ means "not set"
      Result.Values[Key] := Val;
  end;
end;

{$IFDEF UNIX}
initialization
  // Free Pascal treats "\" as a folder separator on every system, so
  // ExtractFileName('/x/a\b.txt') gave 'b.txt'. On Linux "\" is an ordinary
  // character in a name; only "/" separates folders.
  AllowDirectorySeparators := ['/'];
{$ENDIF}

end.
