unit uOwned;

{ Records that tidy up when the routine they are declared in ends: normally,
  by Exit or by an exception. Each does the work of a try/finally.

    var
      SL: TStringList;
      SLOwner: specialize TOwned<TStringList>;
    begin
      SL := SLOwner.Own(TStringList.Create);
      ...

  Several in one routine are finished in no particular order, and only at its
  end. Where the order matters, or the object has to go sooner (a file that is
  closed and then renamed), use try/finally. Never copy one that holds
  something: both copies would let go of it. }

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses
  SyncObjs;

type
  { Holds a lock until the routine ends. }
  TLockGuard = record
  private
    FLock: TCriticalSection;

  public
    class operator Finalize(var ARecord: TLockGuard);
    class operator Initialize(var ARecord: TLockGuard);
    procedure Enter(ALock: TCriticalSection);
    { Leaves the lock before the end of the routine. Safe to call twice. }
    procedure Leave;
  end;

  { Frees an object when the routine ends. }
  generic TOwned<T: class> = record
  private
    FInstance: T;

  public
    class operator Finalize(var ARecord: TOwned);
    class operator Initialize(var ARecord: TOwned);
    { Frees the object before the end of the routine. Safe to call twice. }
    procedure FreeInstance;
    { Takes AValue, which may be nil, and returns it. Frees the object held
      before. }
    function Own(AValue: T): T;
  end;

implementation

uses
  SysUtils;

procedure TLockGuard.Enter(ALock: TCriticalSection);
begin
  Leave;
  ALock.Enter;
  FLock := ALock;
end;

class operator TLockGuard.Finalize(var ARecord: TLockGuard);
begin
  ARecord.Leave;
end;

class operator TLockGuard.Initialize(var ARecord: TLockGuard);
begin
  ARecord.FLock := nil;
end;

procedure TLockGuard.Leave;
begin
  if FLock = nil then Exit;
  FLock.Leave;
  FLock := nil;
end;

class operator TOwned.Finalize(var ARecord: TOwned);
begin
  ARecord.FreeInstance;
end;

procedure TOwned.FreeInstance;
begin
  FreeAndNil(FInstance);
end;

class operator TOwned.Initialize(var ARecord: TOwned);
begin
  ARecord.FInstance := nil;
end;

function TOwned.Own(AValue: T): T;
begin
  if FInstance <> AValue then FreeInstance;
  FInstance := AValue;
  Result := AValue;
end;

end.
