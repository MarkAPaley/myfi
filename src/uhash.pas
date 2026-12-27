unit uHash;

{ The one hash engine shared by Properties, copy verification and the copy log.
  MD5 and SHA-1 come from FPC's hash package, CRC32 from its crc unit.
  SHA-256 and SHA-512 use the system's crypto library when there is one
  (OpenSSL's libcrypto on Linux, CNG's bcrypt.dll on Windows), loaded at run
  time and checked against known answers first; otherwise the implementation
  here (FIPS 180-4), about a third as fast. Setting MYFI_BUILTIN_HASH=1 forces
  the built-in one. }

{$mode objfpc}{$H+}
{$Q-}{$R-}

interface

uses
  Classes, SysUtils, SyncObjs, md5, sha1, crc;

type
  THashAlgo = (haMD5, haSHA1, haSHA256, haSHA512, haCRC32);
  THashAlgos = set of THashAlgo;

  TSHA256Ctx = record
    H: array[0..7] of DWord;
    Buf: array[0..63] of byte;
    BufLen: Integer;
    Total: QWord;
  end;

  TSHA512Ctx = record
    H: array[0..7] of QWord;
    Buf: array[0..127] of byte;
    BufLen: Integer;
    Total: QWord;
  end;

  { Feeds one stream of bytes to several algorithms at once, so a file is
    read only once whatever is being computed. }
  TMultiHasher = class
  private
    FAlgos: THashAlgos;
    FCRC: cardinal;
    FFast256, FFast512: Pointer;     // system library contexts, when used
    FFinished: Boolean;
    FMD5: TMD5Context;
    FResults: array[THashAlgo] of String;
    FSHA1: TSHA1Context;
    FSHA256: TSHA256Ctx;
    FSHA512: TSHA512Ctx;

  public
    constructor Create(AAlgos: THashAlgos);
    function Digest(AAlgo: THashAlgo): String;
    procedure Finish;
    procedure Update(const ABuf; ALen: LongInt);
    destructor Destroy; override;
    property Algos: THashAlgos read FAlgos;
  end;

  { Hashes on its own thread, so a file's next block can be read (and the
    last one written) while this one is hashed. Post hands over a block,
    first waiting until the one before is done; the caller must leave a
    posted block alone until the next Post or Wait returns (two buffers,
    used in turn, do that). Wait before reading a digest or freeing the
    hasher. }
  TPipedHasher = class(TThread)
  private
    FBuf: Pointer;
    FGo, FIdle: TEvent;
    FHasher: TMultiHasher;
    FLen: LongInt;

  protected
    procedure Execute; override;

  public
    constructor Create;
    procedure Post(AHasher: TMultiHasher; const ABuf; ALen: LongInt);
    procedure Wait;
    destructor Destroy; override;
  end;

{ The SHA-256 / SHA-512 engine in use: 'OpenSSL', 'Windows CNG' or 'built-in'. }
function HashEngineName: String;

const
  HashAlgoNames: array[THashAlgo] of String =
    ('MD5', 'SHA-1', 'SHA-256', 'SHA-512', 'CRC32');

procedure SHA256Init(out C: TSHA256Ctx);
procedure SHA256Update(var C: TSHA256Ctx; const ABuf; ALen: LongInt);
function SHA256FinalHex(var C: TSHA256Ctx): String;
procedure SHA512Init(out C: TSHA512Ctx);
procedure SHA512Update(var C: TSHA512Ctx; const ABuf; ALen: LongInt);
function SHA512FinalHex(var C: TSHA512Ctx): String;

function SHA256OfString(const S: rawbytestring): String;
function SHA512OfString(const S: rawbytestring): String;

{ Hashes a whole file. AProgress, if assigned, is called with bytes done and
  may set ACancel to stop; returns False when cancelled or unreadable. }
type
  THashProgress = procedure(ADone: int64; var ACancel: Boolean) of object;

function HashFile(const AFileName: String; AAlgos: THashAlgos;
  out AHasher: TMultiHasher; AProgress: THashProgress = nil): Boolean;

implementation

uses
  dynlibs, uPlatform;

  { ---------- the system's crypto library ---------- }

var
  FastLib: TLibHandle = NilHandle;
  FastName: String = 'built-in';

{$IFDEF WINDOWS}
type
  TBCryptOpenAlgorithmProvider = function(out AAlg: Pointer;
    AAlgId, AImpl: pwidechar; AFlags: cardinal): LongInt; stdcall;
  TBCryptCreateHash = function(AAlg: Pointer; out AHash: Pointer;
    AObj: Pointer; AObjLen: cardinal; ASecret: Pointer;
    ASecretLen, AFlags: cardinal): LongInt; stdcall;
  TBCryptHashData = function(AHash: Pointer; AInput: Pointer;
    ALen, AFlags: cardinal): LongInt; stdcall;
  TBCryptFinishHash = function(AHash: Pointer; AOut: Pointer;
    ALen, AFlags: cardinal): LongInt; stdcall;
  TBCryptDestroyHash = function(AHash: Pointer): LongInt; stdcall;

var
  BOpen: TBCryptOpenAlgorithmProvider;
  BCreate: TBCryptCreateHash;
  BData: TBCryptHashData;
  BFinish: TBCryptFinishHash;
  BDestroy: TBCryptDestroyHash;
  Alg256, Alg512: Pointer;
  // opened once; safe to share between threads

function LoadFast: Boolean;
begin
  Result := False;
  FastLib := LoadLibrary('bcrypt.dll');
  if FastLib = NilHandle then Exit;
  Pointer(BOpen) := GetProcAddress(FastLib, 'BCryptOpenAlgorithmProvider');
  Pointer(BCreate) := GetProcAddress(FastLib, 'BCryptCreateHash');
  Pointer(BData) := GetProcAddress(FastLib, 'BCryptHashData');
  Pointer(BFinish) := GetProcAddress(FastLib, 'BCryptFinishHash');
  Pointer(BDestroy) := GetProcAddress(FastLib, 'BCryptDestroyHash');
  if not (Assigned(BOpen) and Assigned(BCreate) and Assigned(BData) and
    Assigned(BFinish) and Assigned(BDestroy)) then Exit;
  if BOpen(Alg256, 'SHA256', nil, 0) <> 0 then Exit;
  if BOpen(Alg512, 'SHA512', nil, 0) <> 0 then Exit;
  FastName := 'Windows CNG';
  Result := True;
end;

function FastNew(AAlgo: THashAlgo): Pointer;
var
  Alg: Pointer;
begin
  Result := nil;
  if AAlgo = haSHA256 then Alg := Alg256 else Alg := Alg512;
  // A nil object buffer lets CNG allocate it (Windows 7 and later).
  if BCreate(Alg, Result, nil, 0, nil, 0, 0) <> 0 then Result := nil;
end;

procedure FastUpdate(AH: Pointer; const ABuf; ALen: LongInt);
begin
  BData(AH, @ABuf, ALen, 0);
end;

function FastFinal(AH: Pointer; AOut: pbyte; ALen: Integer): Boolean;
begin
  Result := BFinish(AH, AOut, ALen, 0) = 0;
  BDestroy(AH);
end;

procedure FastFree(AH: Pointer);
begin
  BDestroy(AH);
end;
{$ELSE}
type
  TEVPNew = function: Pointer; cdecl;
  TEVPFree = procedure(ACtx: Pointer); cdecl;
  TEVPMd = function: Pointer; cdecl;
  TEVPInit = function(ACtx, AType, AEngine: Pointer): Integer; cdecl;
  TEVPUpdate = function(ACtx: Pointer; AData: Pointer; ALen: PtrUInt): Integer; cdecl;
  TEVPFinal = function(ACtx: Pointer; AOut: PByte; var ALen: Cardinal): Integer; cdecl;

var
  ENew: TEVPNew;
  EFree: TEVPFree;
  ESHA256, ESHA512: TEVPMd;
  EInit: TEVPInit;
  EUpdate: TEVPUpdate;
  EFinal: TEVPFinal;

function LoadFast: Boolean;
const
  Names: array[0..3] of string = ('libcrypto.so.3', 'libcrypto.so.1.1',
    'libcrypto.3.dylib', 'libcrypto.so');
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(Names) do
  begin
    FastLib := LoadLibrary(Names[I]);
    if FastLib <> NilHandle then Break;
  end;
  if FastLib = NilHandle then Exit;
  Pointer(ENew) := GetProcAddress(FastLib, 'EVP_MD_CTX_new');
  Pointer(EFree) := GetProcAddress(FastLib, 'EVP_MD_CTX_free');
  Pointer(ESHA256) := GetProcAddress(FastLib, 'EVP_sha256');
  Pointer(ESHA512) := GetProcAddress(FastLib, 'EVP_sha512');
  Pointer(EInit) := GetProcAddress(FastLib, 'EVP_DigestInit_ex');
  Pointer(EUpdate) := GetProcAddress(FastLib, 'EVP_DigestUpdate');
  Pointer(EFinal) := GetProcAddress(FastLib, 'EVP_DigestFinal_ex');
  Result := Assigned(ENew) and Assigned(EFree) and Assigned(ESHA256) and
    Assigned(ESHA512) and Assigned(EInit) and Assigned(EUpdate) and Assigned(EFinal);
  if Result then FastName := 'OpenSSL';
end;

function FastNew(AAlgo: THashAlgo): Pointer;
var
  MD: Pointer;
begin
  Result := ENew();
  if Result = nil then Exit;
  if AAlgo = haSHA256 then MD := ESHA256() else MD := ESHA512();
  if (MD = nil) or (EInit(Result, MD, nil) <> 1) then
  begin
    EFree(Result);
    Result := nil;
  end;
end;

procedure FastUpdate(AH: Pointer; const ABuf; ALen: LongInt);
begin
  EUpdate(AH, @ABuf, ALen);
end;

function FastFinal(AH: Pointer; AOut: PByte; ALen: Integer): Boolean;
var
  N: Cardinal;
begin
  N := 0;
  Result := (EFinal(AH, AOut, N) = 1) and (Integer(N) = ALen);
  EFree(AH);
end;

procedure FastFree(AH: Pointer);
begin
  EFree(AH);
end;
{$ENDIF}

var
  FastOK: Boolean = False;

function DigestLen(AAlgo: THashAlgo): Integer;
begin
  if AAlgo = haSHA256 then Result := 32 else Result := 64;
end;

{ Finishes and frees a library context; '' if the library failed. }
function FastFinalHex(AH: Pointer; AAlgo: THashAlgo): String;
var
  D: array[0..63] of byte;
  I: Integer;
begin
  Result := '';
  if not FastFinal(AH, @D[0], DigestLen(AAlgo)) then Exit;
  for I := 0 to DigestLen(AAlgo) - 1 do
    Result := Result + LowerCase(IntToHex(D[I], 2));
end;

function HashEngineName: String;
begin
  Result := FastName;
end;

const
  K256: array[0..63] of DWord = (
    $428a2f98, $71374491, $b5c0fbcf, $e9b5dba5, $3956c25b,
    $59f111f1, $923f82a4, $ab1c5ed5,
    $d807aa98, $12835b01, $243185be, $550c7dc3, $72be5d74,
    $80deb1fe, $9bdc06a7, $c19bf174,
    $e49b69c1, $efbe4786, $0fc19dc6, $240ca1cc, $2de92c6f,
    $4a7484aa, $5cb0a9dc, $76f988da,
    $983e5152, $a831c66d, $b00327c8, $bf597fc7, $c6e00bf3,
    $d5a79147, $06ca6351, $14292967,
    $27b70a85, $2e1b2138, $4d2c6dfc, $53380d13, $650a7354,
    $766a0abb, $81c2c92e, $92722c85,
    $a2bfe8a1, $a81a664b, $c24b8b70, $c76c51a3, $d192e819,
    $d6990624, $f40e3585, $106aa070,
    $19a4c116, $1e376c08, $2748774c, $34b0bcb5, $391c0cb3,
    $4ed8aa4a, $5b9cca4f, $682e6ff3,
    $748f82ee, $78a5636f, $84c87814, $8cc70208, $90befffa,
    $a4506ceb, $bef9a3f7, $c67178f2);

  K512: array[0..79] of QWord = (
    QWord($428a2f98d728ae22), QWord($7137449123ef65cd),
    QWord($b5c0fbcfec4d3b2f), QWord($e9b5dba58189dbbc),
    QWord($3956c25bf348b538), QWord($59f111f1b605d019),
    QWord($923f82a4af194f9b), QWord($ab1c5ed5da6d8118),
    QWord($d807aa98a3030242), QWord($12835b0145706fbe),
    QWord($243185be4ee4b28c), QWord($550c7dc3d5ffb4e2),
    QWord($72be5d74f27b896f), QWord($80deb1fe3b1696b1),
    QWord($9bdc06a725c71235), QWord($c19bf174cf692694),
    QWord($e49b69c19ef14ad2), QWord($efbe4786384f25e3),
    QWord($0fc19dc68b8cd5b5), QWord($240ca1cc77ac9c65),
    QWord($2de92c6f592b0275), QWord($4a7484aa6ea6e483),
    QWord($5cb0a9dcbd41fbd4), QWord($76f988da831153b5),
    QWord($983e5152ee66dfab), QWord($a831c66d2db43210),
    QWord($b00327c898fb213f), QWord($bf597fc7beef0ee4),
    QWord($c6e00bf33da88fc2), QWord($d5a79147930aa725),
    QWord($06ca6351e003826f), QWord($142929670a0e6e70),
    QWord($27b70a8546d22ffc), QWord($2e1b21385c26c926),
    QWord($4d2c6dfc5ac42aed), QWord($53380d139d95b3df),
    QWord($650a73548baf63de), QWord($766a0abb3c77b2a8),
    QWord($81c2c92e47edaee6), QWord($92722c851482353b),
    QWord($a2bfe8a14cf10364), QWord($a81a664bbc423001),
    QWord($c24b8b70d0f89791), QWord($c76c51a30654be30),
    QWord($d192e819d6ef5218), QWord($d69906245565a910),
    QWord($f40e35855771202a), QWord($106aa07032bbd1b8),
    QWord($19a4c116b8d2d0c8), QWord($1e376c085141ab53),
    QWord($2748774cdf8eeb99), QWord($34b0bcb5e19b48a8),
    QWord($391c0cb3c5c95a63), QWord($4ed8aa4ae3418acb),
    QWord($5b9cca4f7763e373), QWord($682e6ff3d6b2b8a3),
    QWord($748f82ee5defb2fc), QWord($78a5636f43172f60),
    QWord($84c87814a1f0ab72), QWord($8cc702081a6439ec),
    QWord($90befffa23631e28), QWord($a4506cebde82bde9),
    QWord($bef9a3f7b2c67915), QWord($c67178f2e372532b),
    QWord($ca273eceea26619c), QWord($d186b8c721c0c207),
    QWord($eada7dd6cde0eb1e), QWord($f57d4f7fee6ed178),
    QWord($06f067aa72176fba), QWord($0a637dc5a2c898a6),
    QWord($113f9804bef90dae), QWord($1b710b35131c471b),
    QWord($28db77f523047d84), QWord($32caab7b40c72493),
    QWord($3c9ebe0a15c9bebc), QWord($431d67c49c100d4c),
    QWord($4cc5d4becb3e42b6), QWord($597f299cfc657e2a),
    QWord($5fcb6fab3ad6faec), QWord($6c44198c4a475817));

  { ---------- SHA-256 ---------- }

procedure SHA256Block(var C: TSHA256Ctx; P: pbyte);
var
  W: array[0..63] of DWord;
  A, B, CC, D, E, F, G, H, T1, T2, S0, S1: DWord;
  I: Integer;
begin
  for I := 0 to 15 do W[I] :=
      (DWord(P[I * 4]) shl 24) or (DWord(P[I * 4 + 1]) shl 16) or
      (DWord(P[I * 4 + 2]) shl 8) or DWord(P[I * 4 + 3]);
  for I := 16 to 63 do
  begin
    S0 := RorDWord(W[I - 15], 7) xor RorDWord(W[I - 15], 18) xor
      (W[I - 15] shr 3);
    S1 := RorDWord(W[I - 2], 17) xor RorDWord(W[I - 2], 19) xor
      (W[I - 2] shr 10);
    W[I] := W[I - 16] + S0 + W[I - 7] + S1;
  end;
  A := C.H[0]; B := C.H[1]; CC := C.H[2]; D := C.H[3];
  E := C.H[4]; F := C.H[5]; G := C.H[6]; H := C.H[7];
  for I := 0 to 63 do
  begin
    S1 := RorDWord(E, 6) xor RorDWord(E, 11) xor RorDWord(E, 25);
    T1 := H + S1 + ((E and F) xor ((not E) and G)) + K256[I] + W[I];
    S0 := RorDWord(A, 2) xor RorDWord(A, 13) xor RorDWord(A, 22);
    T2 := S0 + ((A and B) xor (A and CC) xor (B and CC));
    H := G; G := F; F := E; E := D + T1;
    D := CC; CC := B; B := A; A := T1 + T2;
  end;
  Inc(C.H[0], A); Inc(C.H[1], B); Inc(C.H[2], CC); Inc(C.H[3], D);
  Inc(C.H[4], E); Inc(C.H[5], F); Inc(C.H[6], G); Inc(C.H[7], H);
end;

function SHA256FinalHex(var C: TSHA256Ctx): String;
var
  Bits: QWord;
  Pad: array[0..71] of byte;
  PadLen, I: Integer;
begin
  Bits := C.Total * 8;
  FillChar(Pad, SizeOf(Pad), 0);
  Pad[0] := $80;
  if C.BufLen < 56 then PadLen := 56 - C.BufLen else PadLen := 120 - C.BufLen;
  for I := 0 to 7 do Pad[PadLen + I] := byte(Bits shr (56 - I * 8));
  SHA256Update(C, Pad, PadLen + 8);
  Result := '';
  for I := 0 to 7 do Result := Result + LowerCase(IntToHex(C.H[I], 8));
end;

procedure SHA256Init(out C: TSHA256Ctx);
begin
  C.H[0] := $6a09e667; C.H[1] := $bb67ae85; C.H[2] := $3c6ef372;
  C.H[3] := $a54ff53a;
  C.H[4] := $510e527f; C.H[5] := $9b05688c; C.H[6] := $1f83d9ab;
  C.H[7] := $5be0cd19;
  C.BufLen := 0;
  C.Total := 0;
  FillChar(C.Buf, SizeOf(C.Buf), 0);
end;

procedure SHA256Update(var C: TSHA256Ctx; const ABuf; ALen: LongInt);
var
  P: pbyte;
  Take: Integer;
begin
  P := @ABuf;
  Inc(C.Total, ALen);
  while ALen > 0 do
  begin
    if (C.BufLen = 0) and (ALen >= 64) then
    begin
      SHA256Block(C, P);
      Inc(P, 64);
      Dec(ALen, 64);
      Continue;
    end;
    Take := 64 - C.BufLen;
    if Take > ALen then Take := ALen;
    Move(P^, C.Buf[C.BufLen], Take);
    Inc(C.BufLen, Take);
    Inc(P, Take);
    Dec(ALen, Take);
    if C.BufLen = 64 then
    begin
      SHA256Block(C, @C.Buf[0]);
      C.BufLen := 0;
    end;
  end;
end;

{ ---------- SHA-512 ---------- }

function SHA256OfString(const S: rawbytestring): String;
var
  C: TSHA256Ctx;
begin
  SHA256Init(C);
  if S <> '' then SHA256Update(C, S[1], Length(S));
  Result := SHA256FinalHex(C);
end;

procedure SHA512Block(var C: TSHA512Ctx; P: pbyte);
var
  W: array[0..79] of QWord;
  A, B, CC, D, E, F, G, H, T1, T2, S0, S1: QWord;
  I, J: Integer;
begin
  for I := 0 to 15 do
  begin
    W[I] := 0;
    for J := 0 to 7 do W[I] := (W[I] shl 8) or P[I * 8 + J];
  end;
  for I := 16 to 79 do
  begin
    S0 := RorQWord(W[I - 15], 1) xor RorQWord(W[I - 15], 8) xor
      (W[I - 15] shr 7);
    S1 := RorQWord(W[I - 2], 19) xor RorQWord(W[I - 2], 61) xor
      (W[I - 2] shr 6);
    W[I] := W[I - 16] + S0 + W[I - 7] + S1;
  end;
  A := C.H[0]; B := C.H[1]; CC := C.H[2]; D := C.H[3];
  E := C.H[4]; F := C.H[5]; G := C.H[6]; H := C.H[7];
  for I := 0 to 79 do
  begin
    S1 := RorQWord(E, 14) xor RorQWord(E, 18) xor RorQWord(E, 41);
    T1 := H + S1 + ((E and F) xor ((not E) and G)) + K512[I] + W[I];
    S0 := RorQWord(A, 28) xor RorQWord(A, 34) xor RorQWord(A, 39);
    T2 := S0 + ((A and B) xor (A and CC) xor (B and CC));
    H := G; G := F; F := E; E := D + T1;
    D := CC; CC := B; B := A; A := T1 + T2;
  end;
  Inc(C.H[0], A); Inc(C.H[1], B); Inc(C.H[2], CC); Inc(C.H[3], D);
  Inc(C.H[4], E); Inc(C.H[5], F); Inc(C.H[6], G); Inc(C.H[7], H);
end;

function SHA512FinalHex(var C: TSHA512Ctx): String;
var
  Bits: QWord;
  Pad: array[0..143] of byte;
  PadLen, I: Integer;
begin
  Bits := C.Total * 8;
  FillChar(Pad, SizeOf(Pad), 0);
  Pad[0] := $80;
  if C.BufLen < 112 then PadLen := 112 - C.BufLen else PadLen :=
      240 - C.BufLen;
  // 128-bit length: upper 64 bits stay zero (files below 2 exabytes)
  for I := 0 to 7 do Pad[PadLen + 8 + I] := byte(Bits shr (56 - I * 8));
  SHA512Update(C, Pad, PadLen + 16);
  Result := '';
  for I := 0 to 7 do Result := Result + LowerCase(IntToHex(C.H[I], 16));
end;

procedure SHA512Init(out C: TSHA512Ctx);
begin
  C.H[0] := QWord($6a09e667f3bcc908); C.H[1] := QWord($bb67ae8584caa73b);
  C.H[2] := QWord($3c6ef372fe94f82b); C.H[3] := QWord($a54ff53a5f1d36f1);
  C.H[4] := QWord($510e527fade682d1); C.H[5] := QWord($9b05688c2b3e6c1f);
  C.H[6] := QWord($1f83d9abfb41bd6b); C.H[7] := QWord($5be0cd19137e2179);
  C.BufLen := 0;
  C.Total := 0;
  FillChar(C.Buf, SizeOf(C.Buf), 0);
end;

function SHA512OfString(const S: rawbytestring): String;
var
  C: TSHA512Ctx;
begin
  SHA512Init(C);
  if S <> '' then SHA512Update(C, S[1], Length(S));
  Result := SHA512FinalHex(C);
end;

procedure SHA512Update(var C: TSHA512Ctx; const ABuf; ALen: LongInt);
var
  P: pbyte;
  Take: Integer;
begin
  P := @ABuf;
  Inc(C.Total, ALen);
  while ALen > 0 do
  begin
    if (C.BufLen = 0) and (ALen >= 128) then
    begin
      SHA512Block(C, P);
      Inc(P, 128);
      Dec(ALen, 128);
      Continue;
    end;
    Take := 128 - C.BufLen;
    if Take > ALen then Take := ALen;
    Move(P^, C.Buf[C.BufLen], Take);
    Inc(C.BufLen, Take);
    Inc(P, Take);
    Dec(ALen, Take);
    if C.BufLen = 128 then
    begin
      SHA512Block(C, @C.Buf[0]);
      C.BufLen := 0;
    end;
  end;
end;

{ ---------- TMultiHasher ---------- }

constructor TMultiHasher.Create(AAlgos: THashAlgos);
begin
  inherited Create;
  FAlgos := AAlgos;
  if haMD5 in FAlgos then MD5Init(FMD5);
  if haSHA1 in FAlgos then SHA1Init(FSHA1);
  if haSHA256 in FAlgos then
  begin
    if FastOK then FFast256 := FastNew(haSHA256);
    if FFast256 = nil then SHA256Init(FSHA256);
  end;
  if haSHA512 in FAlgos then
  begin
    if FastOK then FFast512 := FastNew(haSHA512);
    if FFast512 = nil then SHA512Init(FSHA512);
  end;
  FCRC := crc32(0, nil, 0);
end;

destructor TMultiHasher.Destroy;
begin
  if FFast256 <> nil then FastFree(FFast256);
  if FFast512 <> nil then FastFree(FFast512);
  inherited Destroy;
end;

function TMultiHasher.Digest(AAlgo: THashAlgo): String;
begin
  Finish;
  Result := FResults[AAlgo];
end;

procedure TMultiHasher.Finish;
var
  DMD5: TMD5Digest;
  DSHA1: TSHA1Digest;
begin
  if FFinished then Exit;
  FFinished := True;
  if haMD5 in FAlgos then
  begin
    MD5Final(FMD5, DMD5);
    FResults[haMD5] := LowerCase(MD5Print(DMD5));
  end;
  if haSHA1 in FAlgos then
  begin
    SHA1Final(FSHA1, DSHA1);
    FResults[haSHA1] := LowerCase(SHA1Print(DSHA1));
  end;
  if haSHA256 in FAlgos then if FFast256 <> nil then
    begin
      FResults[haSHA256] := FastFinalHex(FFast256, haSHA256);
      FFast256 := nil;
    end
    else
      FResults[haSHA256] := SHA256FinalHex(FSHA256);
  if haSHA512 in FAlgos then if FFast512 <> nil then
    begin
      FResults[haSHA512] := FastFinalHex(FFast512, haSHA512);
      FFast512 := nil;
    end
    else
      FResults[haSHA512] := SHA512FinalHex(FSHA512);
  if haCRC32 in FAlgos then FResults[haCRC32] := LowerCase(IntToHex(FCRC, 8));
end;

procedure TMultiHasher.Update(const ABuf; ALen: LongInt);
begin
  if ALen <= 0 then Exit;
  if haMD5 in FAlgos then MD5Update(FMD5, pbyte(@ABuf)^, ALen);
  if haSHA1 in FAlgos then SHA1Update(FSHA1, pbyte(@ABuf)^, ALen);
  if haSHA256 in FAlgos then if FFast256 <> nil then
      FastUpdate(FFast256, ABuf, ALen)
    else SHA256Update(FSHA256, ABuf, ALen);
  if haSHA512 in FAlgos then if FFast512 <> nil then
      FastUpdate(FFast512, ABuf, ALen)
    else SHA512Update(FSHA512, ABuf, ALen);
  if haCRC32 in FAlgos then FCRC := crc32(FCRC, pbyte(@ABuf), ALen);
end;

{ ---------- TPipedHasher ---------- }

constructor TPipedHasher.Create;
begin
  FGo := TEvent.Create(nil, True, False, '');
  FIdle := TEvent.Create(nil, True, True, '');
  inherited Create(False);
end;

destructor TPipedHasher.Destroy;
begin
  Wait;
  Terminate;
  FGo.SetEvent;
  inherited Destroy;      // waits for Execute to end
  FGo.Free;
  FIdle.Free;
end;

procedure TPipedHasher.Execute;
begin
  while True do
  begin
    FGo.WaitFor(INFINITE);
    FGo.ResetEvent;
    if Terminated then Break;
    FHasher.Update(FBuf^, FLen);
    FIdle.SetEvent;
  end;
end;

procedure TPipedHasher.Post(AHasher: TMultiHasher; const ABuf; ALen: LongInt);
begin
  Wait;
  if ALen <= 0 then Exit;
  FIdle.ResetEvent;
  FHasher := AHasher;
  FBuf := @ABuf;
  FLen := ALen;
  FGo.SetEvent;
end;

procedure TPipedHasher.Wait;
begin
  FIdle.WaitFor(INFINITE);
end;

function HashFile(const AFileName: String; AAlgos: THashAlgos;
  out AHasher: TMultiHasher; AProgress: THashProgress): Boolean;
const
  BufSize = 1024 * 1024;
var
  FD: THandle;
  Bufs: array[0..1] of pbyte;
  K: Integer;
  N: LongInt;
  Done: int64;
  Cancel: Boolean;
  Pipe: TPipedHasher;
begin
  Result := False;
  AHasher := TMultiHasher.Create(AAlgos);
  FD := OpenRead(AFileName);
  if FD = feInvalidHandle then Exit;
  GetMem(Bufs[0], BufSize);
  GetMem(Bufs[1], BufSize);
  Pipe := TPipedHasher.Create;
  try
    Done := 0;
    Cancel := False;
    K := 0;
    // Read one buffer while the other is hashed.
    repeat
      N := FileRead(FD, Bufs[K]^, BufSize);
      if N < 0 then Exit;
      if N > 0 then
      begin
        Pipe.Post(AHasher, Bufs[K]^, N);
        K := 1 - K;
        Inc(Done, N);
        if Assigned(AProgress) then
        begin
          AProgress(Done, Cancel);
          if Cancel then Exit;
        end;
      end;
    until N = 0;
    Pipe.Wait;
    AHasher.Finish;
    Result := True;
  finally
    Pipe.Free;            // waits for the last block first
    FreeMem(Bufs[0]);
    FreeMem(Bufs[1]);
    FileClose(FD);
  end;
end;

{ Uses the library only if it gives the known answers ("abc", FIPS 180-2). }
procedure InitFast;
var
  H: Pointer;
  S: ansistring;
begin
  if GetEnvironmentVariable('MYFI_BUILTIN_HASH') = '1' then Exit;
  if not LoadFast then
  begin
    Exit;
  end;
  S := 'abc';
  H := FastNew(haSHA256);
  if H = nil then Exit;
  FastUpdate(H, S[1], 3);
  if FastFinalHex(H, haSHA256) <>
    'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad' then
    Exit;
  H := FastNew(haSHA512);
  if H = nil then Exit;
  FastUpdate(H, S[1], 3);
  if FastFinalHex(H, haSHA512) <>
    'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a' +
    '2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f' then
    Exit;
  FastOK := True;
end;

initialization
  InitFast;
  if not FastOK then FastName := 'built-in';
end.
