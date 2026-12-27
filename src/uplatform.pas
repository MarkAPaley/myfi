unit uPlatform;

{ Everything that differs between Linux and Windows, behind one interface:
  file status, folder listing, creating, renaming and deleting entries, links,
  dates and permissions, raw file I/O for verified copies, volumes and drives,
  the Trash / Recycle Bin, pausing a child process, opening a file with its
  default program, and (Windows) the file clipboard.

  Paths are UTF-8 strings throughout; on Windows they are passed to the wide
  (W) API.  Nothing here uses uUtils, which builds on this unit. }

{$mode objfpc}{$H+}
{$IFDEF UNIX}
{$linklib c}
{$ENDIF}

interface

uses
  Classes, SysUtils, Process;

type
  TFileInfo = record
    IsDir: Boolean;          // a real folder (a link to one is IsLink)
    IsLink: Boolean;         // symbolic link (or, on Windows, a junction)
    IsFile: Boolean;         // a regular file
    LinkToDir: Boolean;      // IsLink, and it points at a folder (Windows)
    Size: int64;
    MTime, ATime: TDateTime; // local time
    RawMTime, RawATime: int64; // native stamps, for SetRawTimes
    Stamp: int64;            // modification stamp at full resolution
    Mode: longword;          // Unix permission bits; synthesised on Windows
    Uid, Gid: cardinal;      // 0 on Windows
    Dev: QWord;              // device / volume key
    Attr: longword;          // Windows attributes; 0 on Linux
  end;

  TDirEntry = record
    Name: String;
    Failed: Boolean;         // the entry is there but could not be examined
    Info: TFileInfo;
  end;
  TDirEntries = array of TDirEntry;

const
  { Buffers for OpenReadUncached must be aligned to this and reads must be
    a multiple of it. }
  UncachedAlign = 4096;
  { Characters a file name may not contain. }
{$IFDEF WINDOWS}
  BadNameChars = ['\', '/', ':', '*', '?', '"', '<', '>', '|'];
  BadNameText = '\ / : * ? " < > |';
{$ELSE}
  BadNameChars = ['/'];
  BadNameText = '/';
{$ENDIF}

{ Status of APath itself (a link is reported as a link).  AWantDev: fill Dev
  (costs a volume lookup on Windows). }
function LInfo(const APath: String; out AInfo: TFileInfo;
  AWantDev: Boolean = True): Boolean;
{ Status of what APath leads to (links followed); False for a broken link. }
function FileInfo(const APath: String; out AInfo: TFileInfo): Boolean;
{ When what APath leads to was created, in local time; False where the
  filesystem keeps no such date (many on Linux, network shares often). }
function CreatedTime(const APath: String; out ATime: TDateTime): Boolean;
{ True when anything is at APath, a broken link included. }
function PathExistsL(const APath: String): Boolean;
{ The entries of ADir, without . and .., each with its LInfo. }
function ReadDirEntries(const ADir: String; out AEntries: TDirEntries;
  out AError: String): Boolean;

function MakeDir(const APath: String; AMode: longword = &777): Boolean;
function RemoveEmptyDir(const APath: String): Boolean;
{ Deletes a file or a link (a read-only file on Windows too). }
function DeleteEntry(const APath: String): Boolean;
{ Renames; an existing file at ANew is replaced.  Inside a phone or camera
  (see RenameWorksIn) only a new name in the same folder works, through
  GIO, and never onto a name that is already there. }
function RenameEntry(const AOld, ANew: String): Boolean;
{ False inside a phone or camera reached through GVFS (MTP or PTP), where
  the file system cannot rename or move anything: a copy there is written
  straight to its name, and RenameEntry renames through GIO. }
function RenameWorksIn(const ADir: String): Boolean;
function ReadLinkTarget(const APath: String): String;
function MakeLink(const ATarget, ALink: String; AToDir: Boolean): Boolean;
{ Puts AInfo's permissions (Linux) or attributes (Windows) on APath. }
function ApplyModeAndAttrs(const APath: String;
  const AInfo: TFileInfo): Boolean;
function SetRawTimes(const APath: String; AATime, AMTime: int64): Boolean;
{ The current time as a native stamp, as RawMTime holds it. }
function RawTimeNow: int64;
function LastErrorText: String;
function IsNameValid(const AName: String): Boolean;

{ Raw I/O for verified copies; handles are closed with FileClose, read with
  FileRead and written with FileWrite.  Failure is feInvalidHandle. }
function OpenRead(const APath: String): THandle;
{ Reads past the system's cache where it can, so a verify pass reads the disk. }
function OpenReadUncached(const APath: String): THandle;
function CreateWrite(const APath: String; AMode: longword = &600): THandle;
function FlushToDisk(AHandle: THandle): Boolean;
procedure DropCache(AHandle: THandle);

function VolumeKey(const APath: String): QWord;
function DiskSpace(const APath: String; out AFree, ATotal: int64): Boolean;
{ True when APath is the root of a volume (a mount point, a drive). }
function IsVolumeRoot(const APath: String): Boolean;
{ About the volume whose root is ARoot: its device (Linux, such as
  /dev/sda2; '' on Windows), file system (ext4, NTFS …) and label ('' when
  it has none). False when ARoot is no volume root. }
function VolumeDetails(const ARoot: String;
  out ADevice, AFsType, ALabel: String): Boolean;
{ The drives or mounted volumes to list in the sidebar, as Caption=Path. }
procedure ListDrives(ADrives: TStrings);
{ Volumes with a file system that are not mounted, as Caption=Device; leaves
  out system partitions (EFI, recovery, swap). Runs lsblk: call it when the
  sidebar is rebuilt, not on every tick. None on Windows. }
procedure ListUnmountedVolumes(AVolumes: TStrings);
{ A cheap fingerprint of the file systems attached, which changes when a disk
  is plugged in or removed. '' on Windows. }
function VolumeSignature: String;
{ Mounts a device as the user (udisks, or gio), and says where it landed. }
function MountVolume(const ADevice: String;
  out AMountPoint, AError: String): Boolean;

{ What the system calls the place deleted files go: for menus and messages. }
const
  TrashName = {$IFDEF WINDOWS}'Recycle Bin'{$ELSE}'Trash'{$ENDIF};

function TrashPaths(APaths: TStrings; out AError: String): Boolean;
function TrashAvailable: Boolean;
{ The folder the Trash shows its files in, or '' where it is no folder. }
function TrashFilesFolder: String;

procedure PauseProcess(AProcess: TProcess);
procedure ResumeProcess(AProcess: TProcess);

{ Opens a file or folder with its default program. }
function OpenWithDefault(const APath, ADir: String): Boolean;

{ Windows: the user's shell folders (DESKTOP, DOCUMENTS, DOWNLOAD, MUSIC,
  PICTURES, VIDEOS, TEMPLATES), as Key=Path. }
procedure WindowsUserDirs(ADirs: TStrings);

{$IFDEF WINDOWS}
{ The file clipboard Explorer uses (CF_HDROP and Preferred DropEffect). }
function SetClipboardFiles(APaths: TStrings; ACut: Boolean): Boolean;
function GetClipboardFiles(APaths: TStrings; out ACut: Boolean): Boolean;

{ Starts ACommandLine (a console program, such as cmd.exe) in a console
  window of its own, in ADir, and leaves AText typed at its first prompt
  (not run). False if it could not be started. }
function StartConsoleTyped(const ACommandLine, ADir, AText: String): Boolean;

{ The Recycle Bin is no folder myfi can show: the sidebar lists it under
  this path, opens it in Explorer, and empties it from here. }
const
  RecycleBinPlace = 'shell:RecycleBinFolder';
{ Whether the Recycle Bin, on any drive, holds anything. }
function RecycleBinHasItems: Boolean;
{ Empties the Recycle Bin on every drive, without asking. }
function EmptyRecycleBin(out AError: String): Boolean;
{ Opens the Recycle Bin in Explorer, to look in it or restore from it. }
function OpenRecycleBin: Boolean;

{ Whether the drive at ARoot (such as E:\) can be ejected: removable and
  optical drives, and external disks; never internal ones. Quick enough for
  a menu. }
function CanEjectDrive(const ARoot: String): Boolean;
{ Flushes the drive, makes sure nothing has a file open on it, and asks
  Windows to remove it, as "Safely Remove Hardware" does (an optical drive
  opens its tray). Slow: call it off the main thread. }
function EjectDrive(const ARoot: String; out AError: String): Boolean;
{$ENDIF}

implementation

uses
  {$IFDEF LINUX}Linux,{$ENDIF}
  {$IFDEF UNIX}BaseUnix, Unix, dynlibs,{$ENDIF}
  {$IFDEF WINDOWS}Windows, ShellApi, ShlObj, ActiveX,{$ENDIF}
  uOwned;

{$IFDEF UNIX}
const
  POSIX_FADV_DONTNEED = 4;

function posix_fadvise(fd: cint; offset, len: off_t; advice: cint): cint;
  cdecl; external 'c';
{$ENDIF}

{$IFDEF UNIX}
{ Reads a /proc file into AList. Those files report a size of 0 and hand
  out a page or so per read, and TStrings.LoadFromFile stops early: a drive
  mounted late sits at the end of /proc/mounts and would go unseen. Reads
  until the kernel says there is no more. Leaves AList empty on failure. }
procedure LoadProcFile(const AFileName: String; AList: TStrings);
var
  F: TFileStream;
  M: TStringStream;
  MOwner: specialize TOwned<TStringStream>;
  Buf: array[0..65535] of byte;
  N: LongInt;
begin
  AList.Clear;
  M := MOwner.Own(TStringStream.Create(''));
  try
    F := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
    try
      repeat
        N := F.Read(Buf, SizeOf(Buf));
        if N > 0 then M.WriteBuffer(Buf, N);
      until N <= 0;
    finally
      F.Free;
    end;
  except
    Exit;
  end;
  AList.Text := M.DataString;
end;
{$ENDIF}

function LastErrorText: String;
begin
  Result := SysErrorMessage(GetLastOSError);
end;

function IsNameValid(const AName: String): Boolean;
var
  I: Integer;
begin
  Result := (AName <> '') and (AName <> '.') and (AName <> '..');
  if Result then for I := 1 to Length(AName) do
      if (AName[I] in BadNameChars) or (AName[I] < ' ') then Exit(False);
  {$IFDEF WINDOWS}
  // Windows drops trailing dots and spaces, so such a name never sticks.
  if Result and (AName[Length(AName)] in ['.', ' ']) then Result := False;
{$ENDIF}
end;

{ ====================================================================== }
{$IFDEF UNIX}

procedure FillInfo(const St: Stat; out AInfo: TFileInfo);
begin
  AInfo := Default(TFileInfo);
  AInfo.IsLink := FpS_ISLNK(St.st_mode);
  AInfo.IsDir := FpS_ISDIR(St.st_mode);
  AInfo.IsFile := FpS_ISREG(St.st_mode);
  AInfo.Size := St.st_size;
  AInfo.RawMTime := St.st_mtime;
  AInfo.RawATime := St.st_atime;
  AInfo.MTime := FileDateToDateTime(St.st_mtime);
  AInfo.ATime := FileDateToDateTime(St.st_atime);
  AInfo.Stamp := int64(St.st_mtime) * 1000000000 + St.st_mtime_nsec;
  AInfo.Mode := St.st_mode;
  AInfo.Uid := St.st_uid;
  AInfo.Gid := St.st_gid;
  AInfo.Dev := St.st_dev;
end;

function LInfo(const APath: String; out AInfo: TFileInfo;
  AWantDev: Boolean): Boolean;
var
  St: Stat;
begin
  Result := FpLStat(APath, St) = 0;
  if Result then FillInfo(St, AInfo)
  else
    AInfo := Default(TFileInfo);
end;

function FileInfo(const APath: String; out AInfo: TFileInfo): Boolean;
var
  St: Stat;
begin
  Result := FpStat(APath, St) = 0;
  if Result then FillInfo(St, AInfo)
  else
    AInfo := Default(TFileInfo);
end;

function CreatedTime(const APath: String; out ATime: TDateTime): Boolean;
{$IFDEF LINUX}
const
  AT_FDCWD_ = -100;   // relative to the current folder: APath is absolute anyway
var
  X: Linux.TStatx;
begin
  ATime := 0;
  X := Default(Linux.TStatx);
  Result := (Linux.statx(AT_FDCWD_, pansichar(APath), 0,
    Linux.STATX_BTIME, X) = 0) and
    ((X.stx_mask and Linux.STATX_BTIME) <> 0) and (X.stx_btime.tv_sec <> 0);
  if Result then ATime := FileDateToDateTime(X.stx_btime.tv_sec);
end;
{$ELSE}
begin
  ATime := 0;
  Result := False;
end;
{$ENDIF}

function PathExistsL(const APath: String): Boolean;
var
  St: Stat;
begin
  Result := FpLStat(APath, St) = 0;
end;

function ReadDirEntries(const ADir: String; out AEntries: TDirEntries;
  out AError: String): Boolean;
var
  D: PDir;
  E: PDirent;
  N: rawbytestring;
  Count: Integer;
  St: Stat;
  Full: String;
begin
  AEntries := nil;
  AError := '';
  D := FpOpenDir(ADir);
  if D = nil then
  begin
    AError := SysErrorMessage(fpgeterrno);
    Exit(False);
  end;
  Count := 0;
  try
    repeat
      E := FpReadDir(D^);
      if E = nil then Break;
      N := StrPas(PChar(@E^.d_name[0]));
      SetCodePage(N, CP_UTF8, False);
      if (N = '.') or (N = '..') then Continue;
      if Count = Length(AEntries) then SetLength(AEntries, Count * 2 + 32);
      AEntries[Count].Name := N;
      if (ADir <> '') and (ADir[Length(ADir)] = '/') then Full := ADir + N
      else
        Full := ADir + '/' + N;
      if FpLStat(Full, St) = 0 then
      begin
        AEntries[Count].Failed := False;
        FillInfo(St, AEntries[Count].Info);
      end
      else
      begin
        AEntries[Count].Failed := True;
        AEntries[Count].Info := Default(TFileInfo);
      end;
      Inc(Count);
    until False;
  finally
    FpCloseDir(D^);
  end;
  SetLength(AEntries, Count);
  Result := True;
end;

function MakeDir(const APath: String; AMode: longword): Boolean;
begin
  Result := FpMkdir(APath, AMode) = 0;
end;

function RemoveEmptyDir(const APath: String): Boolean;
begin
  Result := FpRmdir(APath) = 0;
end;

function DeleteEntry(const APath: String): Boolean;
begin
  Result := FpUnlink(APath) = 0;
end;

type
  PGError = ^TGError;
  TGError = record
    Domain: longword;
    Code: LongInt;
    Message: PChar;
  end;

var
  GioTried: Boolean = False;
  g_file_new_for_path: function(APath: PChar): Pointer; cdecl = nil;
  g_file_set_display_name: function(AFile: Pointer; AName: PChar;
  ACancellable: Pointer; AError: Pointer): Pointer; cdecl = nil;
  g_object_unref: procedure(AObject: Pointer); cdecl = nil;
  g_error_free: procedure(AError: PGError); cdecl = nil;

{ GIO is loaded when first needed: wherever GVFS mounts a phone, it is
  there. }
function GioLoaded: Boolean;
var
  Lib: TLibHandle;
begin
  if not GioTried then
  begin
    GioTried := True;
    Lib := LoadLibrary('libgio-2.0.so.0');
    if Lib <> NilHandle then
    begin
      Pointer(g_file_new_for_path) :=
        GetProcAddress(Lib, 'g_file_new_for_path');
      Pointer(g_file_set_display_name) :=
        GetProcAddress(Lib, 'g_file_set_display_name');
      Pointer(g_object_unref) := GetProcAddress(Lib, 'g_object_unref');
      Pointer(g_error_free) := GetProcAddress(Lib, 'g_error_free');
    end;
  end;
  Result := Assigned(g_file_new_for_path) and
    Assigned(g_file_set_display_name) and Assigned(g_object_unref) and
    Assigned(g_error_free);
end;

{ Renames within one folder of a phone, as Nautilus does: GIO maps the
  /run/user/N/gvfs path back to its mtp:// location. }
function GioRename(const APath, ANewName: String): Boolean;
var
  F, NewF: Pointer;
  Err: PGError;
begin
  Result := False;
  if not GioLoaded then
  begin
    FpSetErrno(ESysENOSYS);
    Exit;
  end;
  F := g_file_new_for_path(PChar(APath));
  if F = nil then
  begin
    FpSetErrno(ESysEIO);
    Exit;
  end;
  Err := nil;
  NewF := g_file_set_display_name(F, PChar(ANewName), nil, @Err);
  g_object_unref(F);
  if NewF <> nil then
  begin
    g_object_unref(NewF);
    Result := True;
  end
  else
  begin
    if Err <> nil then g_error_free(Err);
    FpSetErrno(ESysEIO);
  end;
end;

function RenameEntry(const AOld, ANew: String): Boolean;
var
  OldP, NewP, Spare: String;
  N: Integer;
begin
  OldP := ExcludeTrailingPathDelimiter(AOld);
  NewP := ExcludeTrailingPathDelimiter(ANew);
  if RenameWorksIn(OldP) then Exit(FpRename(OldP, NewP) = 0);
  // A phone: a new name in the same folder only.  Renaming onto a name
  // that is there, or changing only the case of a name in one step, leaves
  // GVFS listing a file that is not there (until the phone is mounted
  // again), so the first is refused and the second goes by a spare name.
  Result := False;
  if ExtractFileDir(OldP) <> ExtractFileDir(NewP) then FpSetErrno(ESysEXDEV)
  else if SameText(OldP, NewP) then
  begin
    if OldP = NewP then Exit(True);
    N := 0;
    repeat
      Spare := IncludeTrailingPathDelimiter(ExtractFileDir(OldP)) +
        Format('.myfi-case-%d', [N]);
      Inc(N);
    until not PathExistsL(Spare);
    if not GioRename(OldP, ExtractFileName(Spare)) then Exit;
    Result := GioRename(Spare, ExtractFileName(NewP));
    if not Result then GioRename(Spare, ExtractFileName(OldP));
  end
  else if PathExistsL(NewP) then FpSetErrno(ESysEEXIST)
  else
    Result := GioRename(OldP, ExtractFileName(NewP));
end;

function RenameWorksIn(const ADir: String): Boolean;
begin
  // gvfsd-fuse answers every rename on these with EIO.
  Result := (Pos('/gvfs/mtp:', ADir) = 0) and
    (Pos('/gvfs/gphoto2:', ADir) = 0);
end;

function ReadLinkTarget(const APath: String): String;
begin
  Result := FpReadLink(APath);
end;

function MakeLink(const ATarget, ALink: String; AToDir: Boolean): Boolean;
begin
  Result := FpSymlink(PChar(ATarget), PChar(ALink)) = 0;
end;

function ApplyModeAndAttrs(const APath: String;
  const AInfo: TFileInfo): Boolean;
begin
  Result := FpChmod(APath, AInfo.Mode and &7777) = 0;
end;

function SetRawTimes(const APath: String; AATime, AMTime: int64): Boolean;
var
  T: TUTimBuf;
begin
  T.actime := AATime;
  T.modtime := AMTime;
  Result := FpUtime(PChar(APath), @T) = 0;
end;

function RawTimeNow: int64;
begin
  Result := FpTime;
end;

function OpenRead(const APath: String): THandle;
begin
  Result := FpOpen(APath, O_RDONLY);
  if cint(Result) < 0 then Result := feInvalidHandle;
end;

function OpenReadUncached(const APath: String): THandle;
begin
  Result := OpenRead(APath);
  if Result <> feInvalidHandle then
    posix_fadvise(Result, 0, 0, POSIX_FADV_DONTNEED);
end;

function CreateWrite(const APath: String; AMode: longword): THandle;
begin
  Result := FpOpen(APath, O_WRONLY or O_CREAT or O_TRUNC, AMode);
  if cint(Result) < 0 then Result := feInvalidHandle;
end;

function FlushToDisk(AHandle: THandle): Boolean;
begin
  Result := FpFsync(AHandle) = 0;
end;

procedure DropCache(AHandle: THandle);
begin
  posix_fadvise(AHandle, 0, 0, POSIX_FADV_DONTNEED);
end;

function VolumeKey(const APath: String): QWord;
var
  St: Stat;
begin
  if FpStat(APath, St) = 0 then Result := St.st_dev
  else
    Result := 0;
end;

function DiskSpace(const APath: String; out AFree, ATotal: int64): Boolean;
var
  Info: TStatFS;
begin
  AFree := -1;
  ATotal := -1;
  Result := FpStatFS(PChar(APath), @Info) = 0;
  if Result then
  begin
    AFree := int64(Info.bavail) * int64(Info.bsize);
    ATotal := int64(Info.blocks) * int64(Info.bsize);
  end;
end;

var
  MountCache: TStringList = nil;
  MountCacheTime: QWord = 0;

function Mounts: TStringList;
var
  SL: TStringList;
  SLOwner: specialize TOwned<TStringList>;
  I: Integer;
  Parts: TStringArray;
begin
  if (MountCache <> nil) and (GetTickCount64 - MountCacheTime < 5000) then
    Exit(MountCache);
  if MountCache = nil then MountCache := TStringList.Create;
  MountCache.Clear;
  SL := SLOwner.Own(TStringList.Create);
  try
    LoadProcFile('/proc/self/mounts', SL);
  except
    SL.Clear;
  end;
  for I := 0 to SL.Count - 1 do
  begin
    Parts := SL[I].Split([' ']);
    if Length(Parts) >= 2 then // /proc/mounts escapes spaces as \040
      MountCache.Add(StringReplace(Parts[1], '\040', ' ', [rfReplaceAll]));
  end;
  MountCacheTime := GetTickCount64;
  Result := MountCache;
end;

function IsVolumeRoot(const APath: String): Boolean;
begin
  Result := Mounts.IndexOf(APath) >= 0;
end;

{ /proc/mounts and /dev/disk/by-label write some characters as \ooo
  (octal): a space is \040 there, \x20 in labels. }
function UnescapeMountName(const S: String): String;
var
  I: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '\') and (I + 3 <= Length(S)) and (S[I + 1] in ['0'..'3']) and
      (S[I + 2] in ['0'..'7']) and (S[I + 3] in ['0'..'7']) then
    begin
      Result := Result + Chr((Ord(S[I + 1]) - 48) * 64 +
        (Ord(S[I + 2]) - 48) * 8 + Ord(S[I + 3]) - 48);
      Inc(I, 4);
    end
    else if (S[I] = '\') and (I + 3 <= Length(S)) and (S[I + 1] = 'x') then
    begin
      Result := Result + Chr(StrToIntDef('$' + Copy(S, I + 2, 2), Ord('?')));
      Inc(I, 4);
    end
    else
    begin
      Result := Result + S[I];
      Inc(I);
    end;
  end;
end;

function VolumeDetails(const ARoot: String;
  out ADevice, AFsType, ALabel: String): Boolean;
var
  SL: TStringList;
  SLOwner: specialize TOwned<TStringList>;
  Parts: TStringArray;
  I: Integer;
  Root, Dev, Target: String;
  SR: TSearchRec;
const
  LabelDir = '/dev/disk/by-label/';
begin
  ADevice := '';
  AFsType := '';
  ALabel := '';
  Result := False;
  Root := ARoot;
  if (Length(Root) > 1) and (Root[Length(Root)] = '/') then
    Delete(Root, Length(Root), 1);
  SL := SLOwner.Own(TStringList.Create);
  try
    LoadProcFile('/proc/self/mounts', SL);
  except
    Exit;
  end;
  // The last line for a mount point wins: a later mount hides an earlier one.
  for I := 0 to SL.Count - 1 do
  begin
    Parts := SL[I].Split([' ']);
    if (Length(Parts) >= 3) and (UnescapeMountName(Parts[1]) = Root) then
    begin
      ADevice := UnescapeMountName(Parts[0]);
      AFsType := Parts[2];
      Result := True;
    end;
  end;
  if not Result or (Copy(ADevice, 1, 5) <> '/dev/') then Exit;
  // /dev/mapper/… and the like are links themselves: compare their targets.
  Dev := FpReadLink(ADevice);
  if Dev = '' then Dev := ADevice
  else if Dev[1] <> '/' then
    Dev := ExpandFileName(ExtractFilePath(ADevice) + Dev);
  if FindFirst(LabelDir + '*', faAnyFile, SR) = 0 then try
    repeat
      Target := FpReadLink(LabelDir + SR.Name);
      if Target = '' then Continue;
      Target := ExpandFileName(LabelDir + Target);
      if (Target = ADevice) or (Target = Dev) then
      begin
        ALabel := UnescapeMountName(SR.Name);
        Break;
      end;
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
end;

function Under(const APath, ARoot: String): Boolean;
begin
  Result := Copy(APath, 1, Length(ARoot) + 1) = ARoot + '/';
end;

{ A readable name for a GVFS mount folder, such as
  mtp:host=motorola_moto_g_power_5G_-_2023_ZY22JCF565 (a phone) or
  smb-share:server=nas,share=media. Never holds '=', which would split the
  Caption=Path pair ListDrives returns. }
function GvfsCaption(const AName: String): String;
var
  Scheme, Rest, Host, Share, Server, Key, Value: String;
  Fields: TStringArray;
  I, P: Integer;
begin
  P := Pos(':', AName);
  if P = 0 then Exit(StringReplace(AName, '=', ' ', [rfReplaceAll]));
  Scheme := Copy(AName, 1, P - 1);
  Rest := Copy(AName, P + 1, MaxInt);
  Host := '';
  Share := '';
  Server := '';
  Fields := Rest.Split([',']);
  for I := 0 to High(Fields) do
  begin
    P := Pos('=', Fields[I]);
    if P = 0 then Continue;
    Key := Copy(Fields[I], 1, P - 1);
    Value := StringReplace(Copy(Fields[I], P + 1, MaxInt), '%20',
      ' ', [rfReplaceAll]);
    if Key = 'host' then Host := Value
    else if Key = 'server' then Server := Value
    else if Key = 'share' then Share := Value;
  end;
  if (Scheme = 'mtp') or (Scheme = 'gphoto2') then
  begin
    // Vendor_Model_Serial, spaces turned to underscores: drop the serial.
    P := LastDelimiter('_', Host);
    if P > 1 then Host := Copy(Host, 1, P - 1);
    Result := StringReplace(Host, '_', ' ', [rfReplaceAll]);
  end
  else if (Share <> '') and (Server <> '') then
    Result := Share + ' on ' + Server
  else if Host <> '' then Result := Host
  else if Server <> '' then Result := Server
  else
    Result := AName;
  Result := StringReplace(Result, '=', ' ', [rfReplaceAll]);
end;

{ udev's /dev/disk/by-label names, which write a space as \x20. }
function UnescapeUdev(const AName: String): String;
var
  I: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(AName) do
    if (AName[I] = '\') and (I + 3 <= Length(AName)) and (AName[I + 1] = 'x') then
    begin
      Result := Result + Chr(StrToIntDef('$' + Copy(AName, I + 2, 2),
        Ord('?')));
      Inc(I, 4);
    end
    else
    begin
      Result := Result + AName[I];
      Inc(I);
    end;
end;

{ Device=label for every labelled file system, from /dev/disk/by-label. }
procedure ReadDeviceLabels(ALabels: TStrings);
var
  SR: TSearchRec;
  Target: String;
begin
  ALabels.Clear;
  if FindFirst('/dev/disk/by-label/*', faAnyFile, SR) = 0 then try
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      Target := FpReadLink('/dev/disk/by-label/' + SR.Name);
      if Target = '' then Continue;
      if Target[1] <> '/' then
        Target := ExpandFileName('/dev/disk/by-label/' + Target);
      ALabels.Values[Target] := UnescapeUdev(SR.Name);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
end;

procedure ListDrives(ADrives: TStrings);
var
  SL, Labels: TStringList;
  SLOwner, LabelsOwner: specialize TOwned<TStringList>;
  I: Integer;
  D, Dev, Caption: String;
  Parts: TStringArray;
  SR: TSearchRec;
  Gvfs: String;
begin
  ADrives.Clear;
  // Named by the file system's label, as other file managers do, and by
  // the mount folder only when it has none (fstab often mounts by UUID).
  SL := SLOwner.Own(TStringList.Create);
  Labels := LabelsOwner.Own(TStringList.Create);
  ReadDeviceLabels(Labels);
  try
    LoadProcFile('/proc/mounts', SL);
  except
    SL.Clear;
  end;
  for I := 0 to SL.Count - 1 do
  begin
    Parts := SL[I].Split([' ']);
    if Length(Parts) < 2 then Continue;
    Dev := StringReplace(Parts[0], '\040', ' ', [rfReplaceAll]);
    D := StringReplace(Parts[1], '\040', ' ', [rfReplaceAll]);
    if not (Under(D, '/media') or Under(D, '/run/media') or Under(D, '/mnt'))
    then Continue;
    Caption := Labels.Values[Dev];
    if Caption = '' then Caption := ExtractFileName(D);
    ADrives.Add(StringReplace(Caption, '=', ' ', [rfReplaceAll]) + '=' + D);
  end;
  // Phones (MTP) and network locations (sftp, smb …) mounted by GNOME
  // appear here as folders.
  Gvfs := '/run/user/' + IntToStr(FpGetuid) + '/gvfs';
  if FindFirst(Gvfs + '/*', faDirectory, SR) = 0 then try
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      ADrives.Add(GvfsCaption(SR.Name) + '=' + Gvfs + '/' + SR.Name);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
end;

function RunQuiet(const AExe: String; const AArgs: array of String;
  out AOutput: String): Integer;
var
  P: TProcess;
  POwner: specialize TOwned<TProcess>;
  I: Integer;
  SL: TStringList;
  SLOwner: specialize TOwned<TStringList>;
begin
  AOutput := '';
  P := POwner.Own(TProcess.Create(nil));
  SL := SLOwner.Own(TStringList.Create);
  P.Executable := AExe;
  for I := Low(AArgs) to High(AArgs) do P.Parameters.Add(AArgs[I]);
  P.Options := [poUsePipes, poStderrToOutPut, poWaitOnExit];
  try
    P.Execute;
  except
    Exit(-1);
  end;
  SL.LoadFromStream(P.Output);
  AOutput := SL.Text;
  Result := P.ExitStatus;
end;

{ One line of "lsblk -P" output (KEY="value" KEY="value" ...) into
  Key=Value pairs; lsblk writes unsafe characters as \xHH. }
procedure ParseLsblkLine(const ALine: String; APairs: TStrings);
var
  I, N: Integer;
  Key, Value: String;
begin
  APairs.Clear;
  I := 1;
  N := Length(ALine);
  while I <= N do
  begin
    while (I <= N) and (ALine[I] = ' ') do Inc(I);
    Key := '';
    while (I <= N) and (ALine[I] <> '=') do
    begin
      Key := Key + ALine[I];
      Inc(I);
    end;
    Inc(I);                              // '='
    if (I > N) or (ALine[I] <> '"') then Break;
    Inc(I);                              // opening quote
    Value := '';
    while (I <= N) and (ALine[I] <> '"') do
    begin
      if (ALine[I] = '\') and (I + 3 <= N) and (ALine[I + 1] = 'x') then
      begin
        Value := Value + Chr(StrToIntDef('$' + Copy(ALine, I + 2, 2),
          Ord('?')));
        Inc(I, 4);
      end
      else
      begin
        Value := Value + ALine[I];
        Inc(I);
      end;
    end;
    Inc(I);                              // closing quote
    APairs.Values[Key] := Value;
  end;
end;

function VolumeSizeText(ABytes: int64): String;
begin
  if ABytes >= 1000000000000 then Result := Format('%.1f TB', [ABytes / 1e12])
  else if ABytes >= 1000000000 then Result := Format('%.1f GB', [ABytes / 1e9])
  else
    Result := Format('%d MB', [ABytes div 1000000]);
  Result := Result + ' volume';
end;

procedure ListUnmountedVolumes(AVolumes: TStrings);
const
  NoFs: array[0..5] of String = ('swap', 'crypto_LUKS', 'LVM2_member',
    'linux_raid_member', 'squashfs', 'zfs_member');
  SysParts: array[0..3] of String = ('EFI System', 'Microsoft reserved',
    'BIOS boot', 'Windows recovery environment');
var
  Output, Fs, Kind, PartType, Caption: String;
  Lines, Pairs: TStringList;
  LinesOwner, PairsOwner: specialize TOwned<TStringList>;
  I: Integer;
  Skip: Boolean;
begin
  AVolumes.Clear;
  if RunQuiet('lsblk', ['-P', '-b', '-o',
    'PATH,LABEL,FSTYPE,MOUNTPOINT,TYPE,SIZE,PARTTYPENAME'], Output) <> 0 then
    Exit;
  Lines := LinesOwner.Own(TStringList.Create);
  Pairs := PairsOwner.Own(TStringList.Create);
  Lines.Text := Output;
  for I := 0 to Lines.Count - 1 do
  begin
    ParseLsblkLine(Lines[I], Pairs);
    Fs := Pairs.Values['FSTYPE'];
    Kind := Pairs.Values['TYPE'];
    PartType := Pairs.Values['PARTTYPENAME'];
    if (Fs = '') or (Pairs.Values['MOUNTPOINT'] <> '') or
      (Pairs.Values['PATH'] = '') then Continue;
    if (Kind <> 'part') and (Kind <> 'disk') and (Kind <> 'rom') then Continue;
    Skip := Pos('recovery', LowerCase(PartType)) > 0;
    for Caption in NoFs do if Fs = Caption then Skip := True;
    for Caption in SysParts do if PartType = Caption then Skip := True;
    if Skip then Continue;
    Caption := Pairs.Values['LABEL'];
    if Caption = '' then Caption :=
        VolumeSizeText(StrToInt64Def(Pairs.Values['SIZE'], 0));
    AVolumes.Add(StringReplace(Caption, '=', ' ', [rfReplaceAll]) +
      '=' + Pairs.Values['PATH']);
  end;
end;

function VolumeSignature: String;

  procedure AddNames(const AMask: String);
  var
    SR: TSearchRec;
  begin
    if FindFirst(AMask, faAnyFile, SR) = 0 then try
      repeat
        if (SR.Name <> '.') and (SR.Name <> '..') then
          Result := Result + SR.Name + ' ';
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
  end;

begin
  Result := '';
  // The kernel's block devices appear the moment a disk is plugged in, even
  // one whose file system has no UUID; by-uuid follows once udev has probed
  // it, or when it is reformatted.
  AddNames('/sys/class/block/*');
  Result := Result + '| ';
  AddNames('/dev/disk/by-uuid/*');
end;

function MountVolume(const ADevice: String;
  out AMountPoint, AError: String): Boolean;
var
  Output: String;
  Code: Integer;
begin
  AMountPoint := '';
  AError := '';
  Code := RunQuiet('udisksctl', ['mount', '-b', ADevice], Output);
  if Code = -1 then                        // no udisksctl: try gio
    Code := RunQuiet('gio', ['mount', '-d', ADevice], Output);
  Result := Code = 0;
  if not Result then
  begin
    if Code = -1 then AError := 'Neither "udisksctl" nor "gio" was found.'
    else
      AError := Trim(Output);
    Exit;
  end;
  // lsblk gives the folder whatever the tool's wording.
  if RunQuiet('lsblk', ['-n', '-o', 'MOUNTPOINT', ADevice], Output) = 0 then
    AMountPoint := Trim(Output);
end;

function PathPresent(const APath: String): Boolean;
var
  St: Stat;
begin
  Result := FpLStat(APath, St) = 0;
end;

{ Percent-encodes a path for a .trashinfo Path= line (slashes kept). }
function TrashInfoEncode(const APath: String): String;
const
  Hex = '0123456789ABCDEF';
var
  I: Integer;
  C: char;
begin
  Result := '';
  for I := 1 to Length(APath) do
  begin
    C := APath[I];
    if C in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~', '/'] then
      Result := Result + C
    else
      Result := Result + '%' + Hex[Ord(C) shr 4 + 1] + Hex[Ord(C) and 15 + 1];
  end;
end;

{ Moves APath into the .Trash-<uid> at the top of its drive, as the
  freedesktop Trash specification lays it out: files/<name> and
  info/<name>.trashinfo with Path= relative to the drive's top folder. Only
  for drives other than the home folder's, whose Trash gio always handles. }
function TrashOnDrive(const APath: String; out AError: String): Boolean;
var
  Src, Top, TrashDir, Name, Base, Ext, Cand, Info, Text: String;
  N: Integer;
  H: cint;
begin
  Result := False;
  Src := ExcludeTrailingPathDelimiter(APath);
  if VolumeKey(Src) = VolumeKey(GetEnvironmentVariable('HOME')) then
  begin
    AError := 'Could not move ' + Src + ' to Trash.';
    Exit;
  end;
  Top := ExtractFileDir(Src);
  while (Top <> '/') and (Top <> '') and not IsVolumeRoot(Top) do
    Top := ExtractFileDir(Top);
  if (Top = '/') or (Top = '') then
  begin
    AError := 'Could not find the drive that holds ' + Src + '.';
    Exit;
  end;
  TrashDir := Top + '/.Trash-' + IntToStr(FpGetuid);
  if not (ForceDirectories(TrashDir + '/files') and
    ForceDirectories(TrashDir + '/info')) then
  begin
    AError := 'Could not create the Trash folder ' + TrashDir + '.';
    Exit;
  end;
  FpChmod(TrashDir, &700);    // ignored where the drive has no permissions
  // A free name: "name.ext", then "name.2.ext", "name.3.ext" ...
  Name := ExtractFileName(Src);
  Ext := ExtractFileExt(Name);
  if (Ext = Name) or DirectoryExists(Src) then Ext := '';
  Base := Copy(Name, 1, Length(Name) - Length(Ext));
  N := 1;
  repeat
    if N = 1 then Cand := Name else Cand := Base + '.' + IntToStr(N) + Ext;
    Info := TrashDir + '/info/' + Cand + '.trashinfo';
    H := -1;
    if not PathPresent(TrashDir + '/files/' + Cand) then
      H := FpOpen(Info, O_WRONLY or O_CREAT or O_EXCL, &600);   // claims the name
    Inc(N);
  until (H >= 0) or (N > 10000);
  if H < 0 then
  begin
    AError := 'Could not write to the Trash folder ' + TrashDir + '.';
    Exit;
  end;
  Text := '[Trash Info]' + #10 + 'Path=' +
    TrashInfoEncode(Copy(Src, Length(Top) + 2, MaxInt)) + #10 +
    'DeletionDate=' + FormatDateTime('yyyy-mm-dd"T"hh:nn:ss', Now) + #10;
  if (FpWrite(H, Text[1], Length(Text)) <> Length(Text)) or
    (FpClose(H) <> 0) then
  begin
    DeleteFile(Info);
    AError := 'Could not write to the Trash folder ' + TrashDir + '.';
    Exit;
  end;
  if FpRename(Src, TrashDir + '/files/' + Cand) <> 0 then
  begin
    DeleteFile(Info);
    AError := 'Could not move ' + Src + ' to Trash: ' +
      SysErrorMessage(fpgeterrno);
    Exit;
  end;
  Result := True;
end;

function TrashPaths(APaths: TStrings; out AError: String): Boolean;
var
  Args: array of String;
  I, Code: Integer;
  Output, Err: String;
begin
  AError := '';
  if APaths.Count = 0 then Exit(True);
  SetLength(Args, APaths.Count + 2);
  Args[0] := 'trash';
  Args[1] := '--';
  for I := 0 to APaths.Count - 1 do Args[I + 2] := APaths[I];
  Code := RunQuiet('gio', Args, Output);
  Result := Code = 0;
  if Result then Exit;
  if Code = -1 then
  begin
    AError := 'The "gio" command was not found.';
    Exit;
  end;
  // gio will not use a drive Trash it does not own, and on NTFS, exFAT or
  // FAT every folder belongs to whoever mounted the drive. What gio left
  // behind on another drive goes to that drive's .Trash-<uid> by hand.
  AError := '';
  Result := True;
  for I := 0 to APaths.Count - 1 do
    if PathPresent(APaths[I]) and not TrashOnDrive(APaths[I], Err) then
    begin
      Result := False;
      if AError <> '' then AError := AError + LineEnding;
      AError := AError + Err;
    end;
end;

function TrashAvailable: Boolean;
begin
  Result := True;
end;

function TrashFilesFolder: String;
begin
  Result := GetEnvironmentVariable('XDG_DATA_HOME');
  if Result = '' then Result :=
      GetEnvironmentVariable('HOME') + '/.local/share';
  Result := Result + '/Trash/files';
end;

procedure PauseProcess(AProcess: TProcess);
begin
  FpKill(AProcess.ProcessID, SIGSTOP);
end;

procedure ResumeProcess(AProcess: TProcess);
begin
  FpKill(AProcess.ProcessID, SIGCONT);
end;

function OpenWithDefault(const APath, ADir: String): Boolean;
var
  P: TProcess;
  POwner: specialize TOwned<TProcess>;
begin
  // sh starts xdg-open in the background and exits at once, so the program
  // is re-parented to init and never becomes our zombie.
  Result := True;
  P := POwner.Own(TProcess.Create(nil));
  P.Executable := '/bin/sh';
  P.Parameters.Add('-c');
  P.Parameters.Add('setsid "$0" "$@" >/dev/null 2>&1 </dev/null &');
  P.Parameters.Add('xdg-open');
  P.Parameters.Add(APath);
  if ADir <> '' then P.CurrentDirectory := ADir;
  P.Options := [poWaitOnExit];
  try
    P.Execute;
  except
    Result := False;
  end;
end;

procedure WindowsUserDirs(ADirs: TStrings);
begin
  ADirs.Clear;
end;

{$ENDIF}

{ ====================================================================== }
{$IFDEF WINDOWS}

const
  IO_REPARSE_TAG_MOUNT_POINT = $A0000003;
  IO_REPARSE_TAG_SYMLINK = $A000000C;
  SYMBOLIC_LINK_FLAG_DIRECTORY = 1;
  SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE = 2;
  FILE_FLAG_OPEN_REPARSE_POINT_ = $00200000;
  FILE_FLAG_BACKUP_SEMANTICS_ = $02000000;
  FILE_FLAG_NO_BUFFERING_ = $20000000;
  FILE_FLAG_SEQUENTIAL_SCAN_ = $08000000;
  CopyAttrs = FILE_ATTRIBUTE_READONLY or FILE_ATTRIBUTE_HIDDEN or
    FILE_ATTRIBUTE_SYSTEM or FILE_ATTRIBUTE_ARCHIVE;

function GetVolumePathNameW(lpszFileName: pwidechar;
  lpszVolumePathName: pwidechar; cchBufferLength: DWORD): BOOL;
  stdcall; external 'kernel32' name 'GetVolumePathNameW';
function GetDiskFreeSpaceExW_(lpDirectoryName: pwidechar;
  lpFreeBytesAvailable, lpTotalNumberOfBytes, lpTotalNumberOfFreeBytes:
  PQWord): BOOL; stdcall; external 'kernel32' name 'GetDiskFreeSpaceExW';

type
  TCreateSymbolicLinkW = function(lpSymlinkFileName,
    lpTargetFileName: pwidechar; dwFlags: DWORD): Boolean; stdcall;
  TNtProcessCall = function(AProcess: THandle): LongInt; stdcall;
  TSHGetKnownFolderPath = function(const rfid: TGUID; dwFlags: DWORD;
    hToken: THandle; out ppszPath: pwidechar): HRESULT; stdcall;

function W(const S: String): unicodestring; inline;
begin
  Result := UTF8Decode(S);
end;

function U(const S: unicodestring): String; inline;
begin
  Result := UTF8Encode(S);
end;

function FileTimeToRaw(const T: TFileTime): int64; inline;
begin
  Result := int64(T.dwHighDateTime) shl 32 or T.dwLowDateTime;
end;

function RawToFileTime(R: int64): TFileTime; inline;
begin
  Result.dwLowDateTime := DWORD(R and $FFFFFFFF);
  Result.dwHighDateTime := DWORD(R shr 32);
end;

function FileTimeToLocal(const T: TFileTime): TDateTime;
var
  L: TFileTime;
  S: TSystemTime;
begin
  Result := 0;
  if (T.dwLowDateTime = 0) and (T.dwHighDateTime = 0) then Exit;
  if FileTimeToLocalFileTime(T, L) and FileTimeToSystemTime(L, S) then
    Result := SystemTimeToDateTime(S);
end;

procedure FillFromAttrs(AAttr, ATag: DWORD; ASize: int64;
  const AWrite, AAccess: TFileTime; out AInfo: TFileInfo);
begin
  AInfo := Default(TFileInfo);
  AInfo.Attr := AAttr;
  AInfo.IsLink := (AAttr and FILE_ATTRIBUTE_REPARSE_POINT <> 0) and
    ((ATag = IO_REPARSE_TAG_SYMLINK) or (ATag = IO_REPARSE_TAG_MOUNT_POINT));
  AInfo.LinkToDir := AInfo.IsLink and
    (AAttr and FILE_ATTRIBUTE_DIRECTORY <> 0);
  AInfo.IsDir := (AAttr and FILE_ATTRIBUTE_DIRECTORY <> 0) and
    not AInfo.IsLink;
  AInfo.IsFile := not AInfo.IsDir and not AInfo.IsLink;
  if AInfo.IsFile then AInfo.Size := ASize;
  AInfo.RawMTime := FileTimeToRaw(AWrite);
  AInfo.RawATime := FileTimeToRaw(AAccess);
  AInfo.MTime := FileTimeToLocal(AWrite);
  AInfo.ATime := FileTimeToLocal(AAccess);
  AInfo.Stamp := AInfo.RawMTime;
  if AInfo.IsLink then AInfo.Mode := $A000 or &777
  else if AInfo.IsDir then AInfo.Mode := $4000 or &755
  else
    AInfo.Mode := $8000 or &644;
  if AAttr and FILE_ATTRIBUTE_READONLY <> 0 then
    AInfo.Mode := AInfo.Mode and not longword(&222);
end;

{ "C:\dir\" and "C:/dir" both mean C:\dir; FindFirstFileW wants no trailing
  separator. }
function StripSep(const APath: String): String;
begin
  Result := StringReplace(APath, '/', '\', [rfReplaceAll]);
  while (Length(Result) > 3) and (Result[Length(Result)] = '\') do
    Delete(Result, Length(Result), 1);
end;

{$PUSH}{$Q-}{$R-}
function Hash(const S: String): longword;
var
  I: Integer;
begin
  Result := 2166136261;          // FNV-1a
  for I := 1 to Length(S) do Result := (Result xor Ord(S[I])) * 16777619;
end;
{$POP}

function VolumeKey(const APath: String): QWord;
var
  Root: array[0..MAX_PATH] of widechar;
  Serial, MaxLen, Flags: DWORD;
  P: unicodestring;
begin
  Result := 0;
  P := W(StripSep(APath));
  if P = '' then Exit;
  if not GetVolumePathNameW(pwidechar(P), @Root[0], MAX_PATH) then
  begin
    if (Length(P) >= 2) and (P[2] = ':') then
      Result := Ord(UpCase(char(P[1])));
    Exit;
  end;
  Serial := 0;
  if GetVolumeInformationW(@Root[0], nil, 0, @Serial, MaxLen,
    Flags, nil, 0) and (Serial <> 0) then
    Result := QWord(Serial) or (QWord(1) shl 40)
  else
    // No serial (some network and Wine drives): the volume's root names it.
    Result := QWord(Hash(U(WideUpperCase(unicodestring(pwidechar(@Root[0]))))))
      or (QWord(2) shl 40);
end;

function LInfo(const APath: String; out AInfo: TFileInfo;
  AWantDev: Boolean): Boolean;
var
  fd: TWin32FindDataW;
  H: THandle;
  AD: TWin32FileAttributeData;
  P: unicodestring;
begin
  AInfo := Default(TFileInfo);
  P := W(StripSep(APath));
  Result := False;
  if P = '' then Exit;
  // FindFirstFileW gives the reparse tag; it cannot look at a drive or share root.
  if (Pos('*', P) = 0) and (Pos('?', P) = 0) then
  begin
    H := FindFirstFileW(pwidechar(P), @fd);
    if H <> INVALID_HANDLE_VALUE then
    begin
      Windows.FindClose(H);
      FillFromAttrs(fd.dwFileAttributes, fd.dwReserved0,
        int64(fd.nFileSizeHigh) shl 32 or fd.nFileSizeLow,
        fd.ftLastWriteTime, fd.ftLastAccessTime, AInfo);
      Result := True;
    end;
  end;
  if not Result then
  begin
    if not GetFileAttributesExW(pwidechar(P), GetFileExInfoStandard, @AD) then
      Exit;
    FillFromAttrs(AD.dwFileAttributes, 0, int64(AD.nFileSizeHigh) shl
      32 or AD.nFileSizeLow,
      AD.ftLastWriteTime, AD.ftLastAccessTime, AInfo);
    Result := True;
  end;
  if AWantDev then AInfo.Dev := VolumeKey(APath);
end;

function FileInfo(const APath: String; out AInfo: TFileInfo): Boolean;
var
  H: THandle;
  BI: TByHandleFileInformation;
begin
  Result := LInfo(APath, AInfo, True);
  if not Result or not AInfo.IsLink then Exit;
  // Follow the link: open what it leads to.
  H := CreateFileW(pwidechar(W(StripSep(APath))), FILE_READ_ATTRIBUTES,
    FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS_, 0);
  if H = INVALID_HANDLE_VALUE then Exit(False);
  try
    if not GetFileInformationByHandle(H, BI) then Exit(False);
    FillFromAttrs(BI.dwFileAttributes, 0, int64(BI.nFileSizeHigh) shl
      32 or BI.nFileSizeLow,
      BI.ftLastWriteTime, BI.ftLastAccessTime, AInfo);
    AInfo.Dev := QWord(BI.dwVolumeSerialNumber) or (QWord(1) shl 40);
  finally
    CloseHandle(H);
  end;
end;

function CreatedTime(const APath: String; out ATime: TDateTime): Boolean;
var
  H: THandle;
  BI: TByHandleFileInformation;
  AD: TWin32FileAttributeData;
  P: unicodestring;
begin
  ATime := 0;
  P := W(StripSep(APath));
  if P = '' then Exit(False);
  // By handle, so a link gives what it leads to, as FileInfo does.
  H := CreateFileW(pwidechar(P), FILE_READ_ATTRIBUTES,
    FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS_, 0);
  if H <> INVALID_HANDLE_VALUE then
  begin
    try
      if GetFileInformationByHandle(H, BI) then
        ATime := FileTimeToLocal(BI.ftCreationTime);
    finally
      CloseHandle(H);
    end;
  end
  else if GetFileAttributesExW(pwidechar(P), GetFileExInfoStandard, @AD) then
    ATime := FileTimeToLocal(AD.ftCreationTime);
  Result := ATime <> 0;
end;

function PathExistsL(const APath: String): Boolean;
begin
  Result := GetFileAttributesW(pwidechar(W(StripSep(APath)))) <>
    INVALID_FILE_ATTRIBUTES;
end;

function ReadDirEntries(const ADir: String; out AEntries: TDirEntries;
  out AError: String): Boolean;
var
  fd: TWin32FindDataW;
  H: THandle;
  Count: Integer;
  N: String;
  Dev: QWord;
  Pattern: String;
  Err: DWORD;
begin
  AEntries := nil;
  AError := '';
  Pattern := StripSep(ADir);
  if (Pattern <> '') and (Pattern[Length(Pattern)] <> '\') then
    Pattern := Pattern + '\';
  H := FindFirstFileW(pwidechar(W(Pattern + '*')), @fd);
  if H = INVALID_HANDLE_VALUE then
  begin
    Err := GetLastError;
    if Err = ERROR_FILE_NOT_FOUND then Exit(True);
    // an empty drive root
    AError := SysErrorMessage(Err);
    Exit(False);
  end;
  Dev := VolumeKey(ADir);
  Count := 0;
  try
    repeat
      N := U(unicodestring(pwidechar(@fd.cFileName[0])));
      if (N = '.') or (N = '..') then Continue;
      if Count = Length(AEntries) then SetLength(AEntries, Count * 2 + 32);
      AEntries[Count].Name := N;
      AEntries[Count].Failed := False;
      FillFromAttrs(fd.dwFileAttributes, fd.dwReserved0,
        int64(fd.nFileSizeHigh) shl 32 or fd.nFileSizeLow,
        fd.ftLastWriteTime, fd.ftLastAccessTime, AEntries[Count].Info);
      AEntries[Count].Info.Dev := Dev;
      Inc(Count);
    until not FindNextFileW(H, @fd);
  finally
    Windows.FindClose(H);
  end;
  SetLength(AEntries, Count);
  Result := True;
end;

function MakeDir(const APath: String; AMode: longword): Boolean;
begin
  Result := CreateDirectoryW(pwidechar(W(StripSep(APath))), nil);
end;

function RemoveEmptyDir(const APath: String): Boolean;
begin
  Result := RemoveDirectoryW(pwidechar(W(StripSep(APath))));
end;

function DeleteEntry(const APath: String): Boolean;
var
  P: unicodestring;
  A: DWORD;
begin
  P := W(StripSep(APath));
  A := GetFileAttributesW(pwidechar(P));
  if A = INVALID_FILE_ATTRIBUTES then Exit(False);
  if A and FILE_ATTRIBUTE_READONLY <> 0 then
    SetFileAttributesW(pwidechar(P), A and not FILE_ATTRIBUTE_READONLY);
  // A link to a folder (or a junction) is removed like a folder.
  if A and FILE_ATTRIBUTE_DIRECTORY <> 0 then
    Result := RemoveDirectoryW(pwidechar(P))
  else
    Result := DeleteFileW(pwidechar(P));
  if not Result and (A and FILE_ATTRIBUTE_READONLY <> 0) then
    SetFileAttributesW(pwidechar(P), A);
end;

function RenameEntry(const AOld, ANew: String): Boolean;
begin
  Result := MoveFileExW(pwidechar(W(StripSep(AOld))),
    pwidechar(W(StripSep(ANew))), MOVEFILE_REPLACE_EXISTING);
end;

function RenameWorksIn(const ADir: String): Boolean;
begin
  // A phone on Windows is a shell folder, not a path myfi can copy to.
  Result := True;
end;

function ReadLinkTarget(const APath: String): String;
var
  T: rawbytestring;
begin
  if FileGetSymLinkTarget(rawbytestring(StripSep(APath)), T) then Result := T
  else
    Result := '';
end;

function MakeLink(const ATarget, ALink: String; AToDir: Boolean): Boolean;
var
  Fn: TCreateSymbolicLinkW;
  Flags: DWORD;
begin
  Pointer(Fn) := GetProcAddress(GetModuleHandle('kernel32.dll'),
    'CreateSymbolicLinkW');
  if not Assigned(Fn) then Exit(False);
  Flags := 0;
  if AToDir then Flags := SYMBOLIC_LINK_FLAG_DIRECTORY;
  // Developer Mode allows links without elevation; older Windows rejects the flag.
  Result := Fn(pwidechar(W(StripSep(ALink))), pwidechar(W(ATarget)),
    Flags or SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE);
  if not Result and (GetLastError = ERROR_INVALID_PARAMETER) then
    Result := Fn(pwidechar(W(StripSep(ALink))), pwidechar(W(ATarget)), Flags);
end;

function ApplyModeAndAttrs(const APath: String;
  const AInfo: TFileInfo): Boolean;
var
  A: DWORD;
begin
  A := AInfo.Attr and CopyAttrs;
  if A = 0 then A := FILE_ATTRIBUTE_NORMAL;
  Result := SetFileAttributesW(pwidechar(W(StripSep(APath))), A);
end;

function SetRawTimes(const APath: String; AATime, AMTime: int64): Boolean;
var
  H: THandle;
  TA, TM: TFileTime;
begin
  H := CreateFileW(pwidechar(W(StripSep(APath))), FILE_WRITE_ATTRIBUTES,
    FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS_ or
    FILE_FLAG_OPEN_REPARSE_POINT_, 0);
  if H = INVALID_HANDLE_VALUE then Exit(False);
  try
    TA := RawToFileTime(AATime);
    TM := RawToFileTime(AMTime);
    Result := SetFileTime(H, nil, @TA, @TM);
  finally
    CloseHandle(H);
  end;
end;

function RawTimeNow: int64;
var
  T: TFileTime;
begin
  GetSystemTimeAsFileTime(T);
  Result := FileTimeToRaw(T);
end;

function OpenRead(const APath: String): THandle;
begin
  Result := CreateFileW(pwidechar(W(APath)), GENERIC_READ,
    FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN_, 0);
  if Result = INVALID_HANDLE_VALUE then Result := feInvalidHandle;
end;

function OpenReadUncached(const APath: String): THandle;
begin
  // No buffering: reads go to the disk, in aligned, sector-sized pieces.
  Result := CreateFileW(pwidechar(W(APath)), GENERIC_READ,
    FILE_SHARE_READ, nil, OPEN_EXISTING, FILE_FLAG_NO_BUFFERING_ or
    FILE_FLAG_SEQUENTIAL_SCAN_, 0);
  if Result = INVALID_HANDLE_VALUE then Result := feInvalidHandle;
end;

function CreateWrite(const APath: String; AMode: longword): THandle;
begin
  Result := CreateFileW(pwidechar(W(APath)), GENERIC_WRITE, 0,
    nil, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL or
    FILE_FLAG_SEQUENTIAL_SCAN_, 0);
  if Result = INVALID_HANDLE_VALUE then Result := feInvalidHandle;
end;

function FlushToDisk(AHandle: THandle): Boolean;
begin
  Result := FlushFileBuffers(AHandle);
end;

procedure DropCache(AHandle: THandle);
begin
  // Nothing to do: the verify pass opens the file unbuffered instead.
end;

function DiskSpace(const APath: String; out AFree, ATotal: int64): Boolean;
var
  FreeAvail, Total, TotalFree: QWord;
  P: String;
  Info: TFileInfo;
begin
  AFree := -1;
  ATotal := -1;
  // It wants a folder: for a file, ask about the folder it is in.
  P := StripSep(APath);
  if not (FileInfo(P, Info) and Info.IsDir) then P := ExtractFileDir(P);
  Result := GetDiskFreeSpaceExW_(pwidechar(W(P)), @FreeAvail,
    @Total, @TotalFree);
  if Result then
  begin
    AFree := int64(FreeAvail);
    ATotal := int64(Total);
  end;
end;

function IsVolumeRoot(const APath: String): Boolean;
var
  Root: array[0..MAX_PATH] of widechar;
  P: unicodestring;
  R: String;
begin
  P := W(StripSep(APath));
  if not GetVolumePathNameW(pwidechar(P), @Root[0], MAX_PATH) then Exit(False);
  R := U(unicodestring(pwidechar(@Root[0])));
  if (Length(R) > 3) and (R[Length(R)] = '\') then Delete(R, Length(R), 1);
  Result := SameText(R, U(P)) or SameText(R, U(P) + '\');
end;

function VolumeDetails(const ARoot: String;
  out ADevice, AFsType, ALabel: String): Boolean;
var
  Lbl, Fs: array[0..MAX_PATH] of widechar;
  Serial, MaxLen, Flags: DWORD;
  OldMode: UINT;
begin
  ADevice := '';
  AFsType := '';
  ALabel := '';
  OldMode := SetErrorMode(SEM_FAILCRITICALERRORS);   // no "insert a disk" box
  try
    Result := GetVolumeInformationW(
      pwidechar(W(IncludeTrailingPathDelimiter(ARoot))), @Lbl[0],
      MAX_PATH, @Serial, MaxLen, Flags, @Fs[0], MAX_PATH);
  finally
    SetErrorMode(OldMode);
  end;
  if Result then
  begin
    ALabel := U(unicodestring(pwidechar(@Lbl[0])));
    AFsType := U(unicodestring(pwidechar(@Fs[0])));
  end;
end;

procedure ListDrives(ADrives: TStrings);
var
  Buf: array[0..1023] of widechar;
  P: pwidechar;
  Root, Name: String;
  Lbl: array[0..MAX_PATH] of widechar;
  Serial, MaxLen, Flags: DWORD;
  Kind: UINT;
  OldMode: UINT;
begin
  ADrives.Clear;
  if GetLogicalDriveStringsW(Length(Buf) - 1, @Buf[0]) = 0 then Exit;
  // No "insert a disk" boxes for empty card readers and optical drives.
  OldMode := SetErrorMode(SEM_FAILCRITICALERRORS);
  try
    P := @Buf[0];
    while P^ <> #0 do
    begin
      Root := U(unicodestring(P));
      Kind := GetDriveTypeW(P);
      Name := '';
      // A disconnected network drive can stall the label lookup: not asked.
      if Kind in [DRIVE_FIXED, DRIVE_REMOVABLE, DRIVE_CDROM,
        DRIVE_RAMDISK] then
      begin
        Lbl[0] := #0;
        if GetVolumeInformationW(P, @Lbl[0], MAX_PATH, @Serial,
          MaxLen, Flags, nil, 0) then
          Name := U(unicodestring(pwidechar(@Lbl[0])))
        else if Kind in [DRIVE_REMOVABLE, DRIVE_CDROM] then
        begin
          Inc(P, Length(unicodestring(P)) + 1);
          Continue;                // no medium
        end;
      end
      else if Kind = DRIVE_REMOTE then Name := 'Network'
      else if Kind = DRIVE_NO_ROOT_DIR then
      begin
        Inc(P, Length(unicodestring(P)) + 1);
        Continue;
      end;
      if Name = '' then case Kind of
          DRIVE_REMOVABLE: Name := 'Removable';
          DRIVE_CDROM: Name := 'CD/DVD';
          else
            Name := 'Local Disk';
        end;
      ADrives.Add(Name + ' (' + Copy(Root, 1, 2) + ')=' + Root);
      Inc(P, Length(unicodestring(P)) + 1);
    end;
  finally
    SetErrorMode(OldMode);
  end;
end;

{ ---------- eject (Windows) ---------- }

type
  HDEVINFO_ = THandle;
  TSPDeviceInterfaceData = record
    cbSize: DWORD;
    InterfaceClassGuid: TGUID;
    Flags: DWORD;
    Reserved: ULONG_PTR;
  end;
  TSPDevInfoData = record
    cbSize: DWORD;
    ClassGuid: TGUID;
    DevInst: DWORD;
    Reserved: ULONG_PTR;
  end;
  TStorageDeviceNumber = record
    DeviceType: DWORD;
    DeviceNumber: DWORD;
    PartitionNumber: DWORD;
  end;
  TStoragePropertyQuery = record
    PropertyId: DWORD;         // 0: StorageDeviceProperty
    QueryType: DWORD;          // 0: PropertyStandardQuery
    AdditionalParameters: array[0..3] of byte;
  end;

const
  GUID_DEVINTERFACE_DISK_: TGUID = '{53F56307-B6BF-11D0-94F2-00A0C91EFB8B}';
  DIGCF_PRESENT_ = $02;
  DIGCF_DEVICEINTERFACE_ = $10;
  FSCTL_LOCK_VOLUME_ = $00090018;
  FSCTL_DISMOUNT_VOLUME_ = $00090020;
  IOCTL_STORAGE_MEDIA_REMOVAL_ = $002D4804;
  IOCTL_STORAGE_EJECT_MEDIA_ = $002D4808;
  IOCTL_STORAGE_GET_DEVICE_NUMBER_ = $002D1080;
  IOCTL_STORAGE_QUERY_PROPERTY_ = $002D1400;
  BusType1394 = 4;
  BusTypeUsb = 7;
  BusTypeSd = $0C;
  BusTypeMmc = $0D;
  CR_SUCCESS_ = 0;
  { SP_DEVICE_INTERFACE_DETAIL_DATA_W's cbSize: the fixed part as the C
    compiler packs it. }
  DetailHeadSize = {$IFDEF CPU64}8{$ELSE}6{$ENDIF};

function SetupDiGetClassDevsW(ClassGuid: PGUID; Enumerator: pwidechar;
  hwndParent: HWND; Flags: DWORD): HDEVINFO_; stdcall; external 'setupapi.dll';
function SetupDiEnumDeviceInterfaces(DeviceInfoSet: HDEVINFO_;
  DeviceInfoData: Pointer; const InterfaceClassGuid: TGUID;
  MemberIndex: DWORD; var DeviceInterfaceData: TSPDeviceInterfaceData): BOOL;
  stdcall; external 'setupapi.dll';
function SetupDiGetDeviceInterfaceDetailW(DeviceInfoSet: HDEVINFO_;
  var DeviceInterfaceData: TSPDeviceInterfaceData;
  DeviceInterfaceDetailData: Pointer; DeviceInterfaceDetailDataSize: DWORD;
  RequiredSize: PDWORD; DeviceInfoData: Pointer): BOOL; stdcall;
  external 'setupapi.dll';
function SetupDiDestroyDeviceInfoList(DeviceInfoSet: HDEVINFO_): BOOL;
  stdcall; external 'setupapi.dll';
function CM_Get_Parent(out pdnDevInst: DWORD; dnDevInst: DWORD;
  ulFlags: ULONG): DWORD; stdcall; external 'cfgmgr32.dll';
function CM_Request_Device_EjectW(dnDevInst: DWORD; pVetoType: PDWORD;
  pszVetoName: pwidechar; ulNameLength: ULONG; ulFlags: ULONG): DWORD;
  stdcall; external 'cfgmgr32.dll';

{ \\.\E: for E:\ (or E:). }
function VolumeDevicePath(const ARoot: String): unicodestring;
begin
  Result := '\\.\' + W(Copy(ARoot, 1, 2));
end;

function DriveBusType(const ARoot: String): DWORD;
var
  H: THandle;
  Q: TStoragePropertyQuery;
  Buf: array[0..1023] of byte;
  Got: DWORD;
begin
  Result := 0;
  H := CreateFileW(pwidechar(VolumeDevicePath(ARoot)), 0,
    FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
  if H = INVALID_HANDLE_VALUE then Exit;
  try
    FillChar(Q, SizeOf(Q), 0);
    FillChar(Buf, SizeOf(Buf), 0);
    // STORAGE_DEVICE_DESCRIPTOR: BusType is the DWORD at offset 28.
    if DeviceIoControl(H, IOCTL_STORAGE_QUERY_PROPERTY_, @Q,
      SizeOf(Q), @Buf[0], SizeOf(Buf), Got, nil) and (Got >= 32) then
      Result := PDWORD(@Buf[28])^;
  finally
    CloseHandle(H);
  end;
end;

function CanEjectDrive(const ARoot: String): Boolean;
var
  Sys: array[0..MAX_PATH] of widechar;
begin
  case GetDriveTypeW(pwidechar(W(Copy(ARoot, 1, 2) + '\'))) of
    DRIVE_REMOVABLE, DRIVE_CDROM:
      Result := True;
    DRIVE_FIXED:
    begin
      // An external disk on USB (or FireWire, or an SD slot), but never
      // the one Windows runs from.
      Sys[0] := #0;
      GetWindowsDirectoryW(@Sys[0], MAX_PATH);
      Result := not SameText(Copy(U(unicodestring(pwidechar(@Sys[0]))),
        1, 2), Copy(ARoot, 1, 2)) and (DriveBusType(ARoot) in
        [BusType1394, BusTypeUsb, BusTypeSd, BusTypeMmc]);
    end;
    else
      Result := False;
  end;
end;

{ The device instance of the disk whose number is ADiskNumber, or 0. }
function DiskDevInst(ADiskNumber: DWORD): DWORD;
var
  Info: HDEVINFO_;
  IfData: TSPDeviceInterfaceData;
  DevData: TSPDevInfoData;
  Detail: pbyte;
  Need, Got: DWORD;
  Index: DWORD;
  H: THandle;
  Num: TStorageDeviceNumber;
begin
  Result := 0;
  Info := SetupDiGetClassDevsW(@GUID_DEVINTERFACE_DISK_, nil,
    0, DIGCF_PRESENT_ or DIGCF_DEVICEINTERFACE_);
  if Info = INVALID_HANDLE_VALUE then Exit;
  try
    Index := 0;
    IfData := Default(TSPDeviceInterfaceData);
    IfData.cbSize := SizeOf(IfData);
    while SetupDiEnumDeviceInterfaces(Info, nil, GUID_DEVINTERFACE_DISK_,
        Index, IfData) do
    begin
      Inc(Index);
      Need := 0;
      SetupDiGetDeviceInterfaceDetailW(Info, IfData, nil, 0, @Need, nil);
      if Need = 0 then Continue;
      Detail := AllocMem(Need + 2);
      try
        PDWORD(Detail)^ := DetailHeadSize;
        DevData := Default(TSPDevInfoData);
        DevData.cbSize := SizeOf(DevData);
        if not SetupDiGetDeviceInterfaceDetailW(Info, IfData,
          Detail, Need, nil, @DevData) then Continue;
        H := CreateFileW(pwidechar(Detail + 4), 0, FILE_SHARE_READ or
          FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
        if H = INVALID_HANDLE_VALUE then Continue;
        try
          if DeviceIoControl(H, IOCTL_STORAGE_GET_DEVICE_NUMBER_,
            nil, 0, @Num, SizeOf(Num), Got, nil) and
            (Num.DeviceNumber = ADiskNumber) then
          begin
            Result := DevData.DevInst;
            Exit;
          end;
        finally
          CloseHandle(H);
        end;
      finally
        FreeMem(Detail);
      end;
    end;
  finally
    SetupDiDestroyDeviceInfoList(Info);
  end;
end;

function EjectDrive(const ARoot: String; out AError: String): Boolean;
var
  H: THandle;
  Kind: UINT;
  Got, Inst, Parent, Veto: DWORD;
  VetoName: array[0..MAX_PATH] of widechar;
  Num: TStorageDeviceNumber;
  Prevent: byte;
  Locked, HaveNum: Boolean;
  I: Integer;
begin
  Result := False;
  AError := '';
  Kind := GetDriveTypeW(pwidechar(W(Copy(ARoot, 1, 2) + '\')));
  H := CreateFileW(pwidechar(VolumeDevicePath(ARoot)),
    GENERIC_READ or GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE,
    nil, OPEN_EXISTING, 0, 0);
  if H = INVALID_HANDLE_VALUE then
    H := CreateFileW(pwidechar(VolumeDevicePath(ARoot)), GENERIC_READ,
      FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
  if H = INVALID_HANDLE_VALUE then
  begin
    AError := LastErrorText;
    Exit;
  end;
  try
    FlushFileBuffers(H);
    // The lock fails while any program has a file open on the drive; such
    // a program may be just finishing, so it is asked for a few times.
    Locked := False;
    for I := 1 to 10 do
    begin
      Locked := DeviceIoControl(H, FSCTL_LOCK_VOLUME_, nil, 0,
        nil, 0, Got, nil);
      if Locked then Break;
      Sleep(500);
    end;
    if not Locked then
    begin
      AError := 'A program still has a file open on it. Close that program (or the '
        + 'file) and try again.';
      Exit;
    end;
    DeviceIoControl(H, FSCTL_DISMOUNT_VOLUME_, nil, 0, nil, 0, Got, nil);
    Prevent := 0;
    DeviceIoControl(H, IOCTL_STORAGE_MEDIA_REMOVAL_, @Prevent,
      1, nil, 0, Got, nil);
    HaveNum := DeviceIoControl(H, IOCTL_STORAGE_GET_DEVICE_NUMBER_,
      nil, 0, @Num, SizeOf(Num), Got, nil);
    // An optical drive opens its tray; the drive itself stays.
    if Kind = DRIVE_CDROM then
    begin
      Result := DeviceIoControl(H, IOCTL_STORAGE_EJECT_MEDIA_,
        nil, 0, nil, 0, Got, nil);
      if not Result then AError := LastErrorText;
      Exit;
    end;
  finally
    CloseHandle(H);
  end;

  // A USB stick, card or disk: Windows is asked to remove the device, as
  // "Safely Remove Hardware" does. It refuses (a veto) if something is
  // still using it.
  Inst := 0;
  if HaveNum then Inst := DiskDevInst(Num.DeviceNumber);
  if (Inst <> 0) and (CM_Get_Parent(Parent, Inst, 0) = CR_SUCCESS_) then
  begin
    for I := 1 to 3 do
    begin
      Veto := 0;
      VetoName[0] := #0;
      if (CM_Request_Device_EjectW(Parent, @Veto, @VetoName[0], MAX_PATH, 0) =
        CR_SUCCESS_) and (Veto = 0) then Exit(True);
      Sleep(500);
    end;
    AError := 'Windows would not remove it: something is still using it';
    if VetoName[0] <> #0 then
      AError := AError + ' (' + U(unicodestring(pwidechar(@VetoName[0]))) + ')';
    AError := AError + '.';
    Exit;
  end;

  // No device to remove (a card reader slot, say): eject the medium.
  H := CreateFileW(pwidechar(VolumeDevicePath(ARoot)), GENERIC_READ,
    FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
  if H = INVALID_HANDLE_VALUE then
  begin
    AError := LastErrorText;
    Exit;
  end;
  try
    Result := DeviceIoControl(H, IOCTL_STORAGE_EJECT_MEDIA_,
      nil, 0, nil, 0, Got, nil);
    if not Result then AError := LastErrorText;
  finally
    CloseHandle(H);
  end;
end;

function TrashPaths(APaths: TStrings; out AError: String): Boolean;
var
  Op: TSHFileOpStructW;
  From: unicodestring;
  I, R: Integer;
begin
  AError := '';
  if APaths.Count = 0 then Exit(True);
  From := '';
  for I := 0 to APaths.Count - 1 do From := From + W(StripSep(APaths[I])) + #0;
  From := From + #0;
  FillChar(Op, SizeOf(Op), 0);
  Op.wFunc := FO_DELETE;
  Op.pFrom := pwidechar(From);
  Op.fFlags := FOF_ALLOWUNDO or FOF_NOCONFIRMATION or FOF_SILENT or
    FOF_NOERRORUI;
  R := SHFileOperationW(@Op);
  Result := (R = 0) and not Op.fAnyOperationsAborted;
  if not Result then AError :=
      Format('The Recycle Bin refused (error %d).', [R]);
end;

function TrashAvailable: Boolean;
begin
  Result := True;
end;

function TrashFilesFolder: String;
begin
  Result := '';      // the Recycle Bin is not a folder myfi can show
end;

type
  // SHQUERYRBINFO: shellapi.h packs it to 1 byte on 32-bit Windows.
  TRecycleBinInfo = {$IFDEF CPU64}record{$ELSE}packed record{$ENDIF}
    cbSize: DWORD;
    i64Size: int64;
    i64NumItems: int64;
  end;

function RecycleBinHasItems: Boolean;
var
  Info: TRecycleBinInfo;
begin
  FillChar(Info, SizeOf(Info), 0);
  Info.cbSize := SizeOf(Info);
  Result := Succeeded(SHQueryRecycleBinW(nil, LPSHQUERYRBINFO(@Info))) and
    (Info.i64NumItems > 0);
end;

function EmptyRecycleBin(out AError: String): Boolean;
var
  R: HRESULT;
begin
  AError := '';
  R := SHEmptyRecycleBinW(0, nil, SHERB_NOCONFIRMATION);
  // It fails when there was nothing to empty: only what is left counts.
  Result := Succeeded(R) or not RecycleBinHasItems;
  if not Result then AError :=
      Format('The Recycle Bin refused (error %x).', [R]);
end;

function OpenRecycleBin: Boolean;
begin
  Result := ShellExecuteW(0, 'open', 'explorer.exe', RecycleBinPlace,
    nil, SW_SHOWNORMAL) > 32;
end;

procedure CallNt(const AName: String; AProcess: TProcess);
var
  Fn: TNtProcessCall;
begin
  Pointer(Fn) := GetProcAddress(GetModuleHandle('ntdll.dll'), PChar(AName));
  if Assigned(Fn) then Fn(AProcess.ProcessHandle);
end;

procedure PauseProcess(AProcess: TProcess);
begin
  CallNt('NtSuspendProcess', AProcess);
end;

procedure ResumeProcess(AProcess: TProcess);
begin
  CallNt('NtResumeProcess', AProcess);
end;

function OpenWithDefault(const APath, ADir: String): Boolean;
var
  D: unicodestring;
  PD: pwidechar;
begin
  D := W(ADir);
  if D = '' then PD := nil else PD := pwidechar(D);
  Result := ShellExecuteW(0, nil, pwidechar(W(APath)), nil, PD,
    SW_SHOWNORMAL) > 32;
end;

function ShellFolder(ACsidl: Integer): String;
var
  Buf: array[0..MAX_PATH] of widechar;
begin
  Buf[0] := #0;
  if SHGetSpecialFolderPathW(0, @Buf[0], ACsidl, False) then
    Result := U(unicodestring(pwidechar(@Buf[0])))
  else
    Result := '';
end;

function DownloadsFolder: String;
const
  FOLDERID_Downloads: TGUID = '{374DE290-123F-4565-9164-39C4925E467B}';
var
  Fn: TSHGetKnownFolderPath;
  P: pwidechar;
begin
  Result := '';
  Pointer(Fn) := GetProcAddress(GetModuleHandle('shell32.dll'),
    'SHGetKnownFolderPath');
  if Assigned(Fn) and Succeeded(Fn(FOLDERID_Downloads, 0, 0, P)) then
  begin
    Result := U(unicodestring(P));
    CoTaskMemFree(P);
  end;
  if Result = '' then Result :=
      IncludeTrailingPathDelimiter(SysUtils.GetEnvironmentVariable(
      'USERPROFILE')) + 'Downloads';
end;

procedure WindowsUserDirs(ADirs: TStrings);

  procedure Add(const AKey, APath: String);
  begin
    if APath <> '' then ADirs.Values[AKey] :=
        ExcludeTrailingPathDelimiter(APath);
  end;

begin
  ADirs.Clear;
  Add('DESKTOP', ShellFolder(CSIDL_DESKTOPDIRECTORY));
  Add('DOCUMENTS', ShellFolder(CSIDL_PERSONAL));
  Add('DOWNLOAD', DownloadsFolder);
  Add('MUSIC', ShellFolder(CSIDL_MYMUSIC));
  Add('PICTURES', ShellFolder(CSIDL_MYPICTURES));
  Add('VIDEOS', ShellFolder(CSIDL_MYVIDEO));
  Add('TEMPLATES', ShellFolder(CSIDL_TEMPLATES));
end;

{ ---------- the file clipboard ---------- }

type
  TDropFiles = packed record
    pFiles: DWORD;
    pt: TPoint;
    fNC: BOOL;
    fWide: BOOL;
  end;

const
  DROPEFFECT_COPY = 1;
  DROPEFFECT_MOVE = 2;
  DROPEFFECT_LINK = 4;

var
  DropEffectFormat: UINT = 0;

function EffectFormat: UINT;
begin
  if DropEffectFormat = 0 then
    DropEffectFormat := RegisterClipboardFormatW('Preferred DropEffect');
  Result := DropEffectFormat;
end;

function OpenClipboardRetry: Boolean;
var
  I: Integer;
begin
  // Another program may hold the clipboard for a moment.
  for I := 1 to 10 do
  begin
    if OpenClipboard(0) then Exit(True);
    Sleep(20);
  end;
  Result := False;
end;

function GlobalFromBytes(const AData; ASize: PtrUInt): HGLOBAL;
var
  P: Pointer;
begin
  Result := GlobalAlloc(GMEM_MOVEABLE or GMEM_ZEROINIT, ASize);
  if Result = 0 then Exit;
  P := GlobalLock(Result);
  Move(AData, P^, ASize);
  GlobalUnlock(Result);
end;

function SetClipboardFiles(APaths: TStrings; ACut: Boolean): Boolean;
var
  Names, Text: unicodestring;
  I: Integer;
  Size: PtrUInt;
  H: HGLOBAL;
  P: pbyte;
  DF: TDropFiles;
  Effect: DWORD;
begin
  Result := False;
  Names := '';
  Text := '';
  for I := 0 to APaths.Count - 1 do
  begin
    Names := Names + W(APaths[I]) + #0;
    if I > 0 then Text := Text + #13#10;
    Text := Text + W(APaths[I]);
  end;
  Names := Names + #0;
  Text := Text + #0;
  if not OpenClipboardRetry then Exit;
  try
    EmptyClipboard;
    Size := SizeOf(DF) + Length(Names) * SizeOf(widechar);
    H := GlobalAlloc(GMEM_MOVEABLE or GMEM_ZEROINIT, Size);
    if H = 0 then Exit;
    P := GlobalLock(H);
    FillChar(DF, SizeOf(DF), 0);
    DF.pFiles := SizeOf(DF);
    DF.fWide := True;
    Move(DF, P^, SizeOf(DF));
    Move(Names[1], (P + SizeOf(DF))^, Length(Names) * SizeOf(widechar));
    GlobalUnlock(H);
    if SetClipboardData(CF_HDROP, H) = 0 then
    begin
      GlobalFree(H);
      Exit;
    end;
    if ACut then Effect := DROPEFFECT_MOVE
    else
      Effect := DROPEFFECT_COPY or DROPEFFECT_LINK;
    H := GlobalFromBytes(Effect, SizeOf(Effect));
    if (H <> 0) and (SetClipboardData(EffectFormat, H) = 0) then GlobalFree(H);
    H := GlobalFromBytes(Text[1], Length(Text) * SizeOf(widechar));
    if (H <> 0) and (SetClipboardData(CF_UNICODETEXT, H) = 0) then
      GlobalFree(H);
    Result := True;
  finally
    CloseClipboard;
  end;
end;

function GetClipboardFiles(APaths: TStrings; out ACut: Boolean): Boolean;
var
  H: THandle;
  N, I, len: UINT;
  Buf: unicodestring;
  P: PDWORD;
begin
  APaths.Clear;
  ACut := False;
  if not IsClipboardFormatAvailable(CF_HDROP) then Exit(False);
  if not OpenClipboardRetry then Exit(False);
  try
    H := GetClipboardData(CF_HDROP);
    if H <> 0 then
    begin
      N := DragQueryFileW(HDROP(H), $FFFFFFFF, nil, 0);
      for I := 0 to N - 1 do
      begin
        len := DragQueryFileW(HDROP(H), I, nil, 0);
        SetLength(Buf, len);
        if len > 0 then DragQueryFileW(HDROP(H), I, pwidechar(Buf), len + 1);
        if Buf <> '' then APaths.Add(U(Buf));
      end;
    end;
    H := GetClipboardData(EffectFormat);
    if H <> 0 then
    begin
      P := GlobalLock(H);
      if P <> nil then
      begin
        ACut := (P^ and DROPEFFECT_MOVE <> 0) and (P^ and DROPEFFECT_COPY = 0);
        GlobalUnlock(H);
      end;
    end;
  finally
    CloseClipboard;
  end;
  Result := APaths.Count > 0;
end;

type
  // INPUT_RECORD holding a KEY_EVENT_RECORD: 20 bytes, laid out as Windows does.
  TConKeyRecord = record
    EventType: word;
    Pad: word;
    KeyDown: longbool;
    RepeatCount: word;
    VirtualKey: word;
    ScanCode: word;
    Ch: widechar;
    ControlKeys: DWORD;
  end;

function ConAttach(AProcessId: DWORD): BOOL; stdcall;
  external 'kernel32' name 'AttachConsole';
function ConWriteInput(AInput: THandle; ARecords: Pointer;
  ACount: DWORD; out AWritten: DWORD): BOOL; stdcall;
  external 'kernel32' name 'WriteConsoleInputW';

function StartConsoleTyped(const ACommandLine, ADir, AText: String): Boolean;
var
  SI: Windows.STARTUPINFOW;
  PI: Windows.PROCESS_INFORMATION;
  Cmd, D, T: unicodestring;
  PD: pwidechar;
  Recs: array of TConKeyRecord;
  I, Tries: Integer;
  ConIn: THandle;
  Written: DWORD;
  Attached: Boolean;
begin
  FillChar(SI, SizeOf(SI), 0);
  SI.cb := SizeOf(SI);
  FillChar(PI, SizeOf(PI), 0);
  Cmd := W(ACommandLine);
  UniqueString(Cmd);   // CreateProcessW may write to the command line
  D := W(ADir);
  if D = '' then PD := nil else PD := pwidechar(D);
  Result := CreateProcessW(nil, pwidechar(Cmd), nil, nil, False,
    CREATE_NEW_CONSOLE, nil, PD, SI, PI);
  if not Result then Exit;
  try
    if AText = '' then Exit;
    // Its console takes a moment to appear (longer when Windows hands it to
    // Windows Terminal); a GUI program like myfi has none of its own to leave.
    Attached := False;
    for Tries := 1 to 60 do
    begin
      if ConAttach(PI.dwProcessId) then
      begin
        Attached := True;
        Break;
      end;
      Sleep(50);
    end;
    if not Attached then Exit;
    try
      ConIn := CreateFileW('CONIN$', GENERIC_READ or GENERIC_WRITE,
        FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
      if ConIn = INVALID_HANDLE_VALUE then Exit;
      try
        // A key down and a key up for each character.
        T := W(AText);
        SetLength(Recs, Length(T) * 2);
        FillChar(Recs[0], Length(Recs) * SizeOf(TConKeyRecord), 0);
        for I := 1 to Length(T) do
        begin
          Recs[I * 2 - 2].EventType := KEY_EVENT;
          Recs[I * 2 - 2].KeyDown := True;
          Recs[I * 2 - 2].RepeatCount := 1;
          Recs[I * 2 - 2].Ch := T[I];
          Recs[I * 2 - 1] := Recs[I * 2 - 2];
          Recs[I * 2 - 1].KeyDown := False;
        end;
        if Length(Recs) > 0 then
          ConWriteInput(ConIn, @Recs[0], Length(Recs), Written);
      finally
        CloseHandle(ConIn);
      end;
    finally
      FreeConsole;
    end;
  finally
    CloseHandle(PI.hThread);
    CloseHandle(PI.hProcess);
  end;
end;

{ Windows mounts every volume itself and gives it a letter. }
procedure ListUnmountedVolumes(AVolumes: TStrings);
begin
  AVolumes.Clear;
end;

function VolumeSignature: String;
begin
  Result := '';
end;

function MountVolume(const ADevice: String;
  out AMountPoint, AError: String): Boolean;
begin
  AMountPoint := '';
  AError := 'Not supported on Windows.';
  Result := False;
end;

{$ENDIF}

{$IFDEF UNIX}
finalization
  MountCache.Free;
{$ENDIF}
end.
