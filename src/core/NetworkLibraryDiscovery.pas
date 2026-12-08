unit NetworkLibraryDiscovery;

interface

uses System.SysUtils;

type
  TNetworkLibraryLocation=record
    Path,Name,Provider:string;
    Container:Boolean;
  end;

// Call on a background worker only. Uses the Windows network providers under
// the current logon; does not scan address ranges or request/store passwords.
function DiscoverNetworkLibraries(const Cancel:TFunc<Boolean>):TArray<TNetworkLibraryLocation>;

implementation

uses Winapi.Windows,System.Classes,System.Generics.Collections,System.StrUtils;

type
  PDiscoveryResource=^TDiscoveryResource;
  TDiscoveryResource=record
    Scope,ResourceType,DisplayType,Usage:DWORD;
    LocalName,RemoteName,Comment,Provider:PWideChar;
  end;

function OpenNetworkEnum(Scope,Kind,Usage:DWORD; Resource:PDiscoveryResource;
  out Handle:THandle):DWORD;stdcall;external 'mpr.dll' name 'WNetOpenEnumW';
function EnumNetworkResources(Handle:THandle;var Count:DWORD;Buffer:Pointer;
  var Bytes:DWORD):DWORD;stdcall;external 'mpr.dll' name 'WNetEnumResourceW';
function CloseNetworkEnum(Handle:THandle):DWORD;stdcall;external 'mpr.dll' name 'WNetCloseEnum';

function DiscoverNetworkLibraries(const Cancel:TFunc<Boolean>):TArray<TNetworkLibraryLocation>;
var Found:TList<TNetworkLibraryLocation>;Seen:TDictionary<string,Boolean>;Started:UInt64;
  function Stopped:Boolean;
  begin Result:=(Assigned(Cancel) and Cancel()) or (Found.Count>=256) or
    (GetTickCount64-Started>15000);end;
  procedure Enumerate(Scope:DWORD;Parent:PDiscoveryResource;Depth:Integer);
  var Handle:THandle;Data:TBytes;Count,Bytes,Status:DWORD;R:PDiscoveryResource;
  begin
    if Stopped or (Depth>3) then Exit;
    Handle:=0;
    if OpenNetworkEnum(Scope,1 {RESOURCETYPE_DISK},0,Parent,Handle)<>NO_ERROR then Exit;
    try
      SetLength(Data,65536);
      repeat
        if Stopped then Exit;
        Count:=DWORD(-1);Bytes:=Length(Data);
        Status:=EnumNetworkResources(Handle,Count,@Data[0],Bytes);
        if Status=ERROR_MORE_DATA then
        begin
          if (Bytes>262144) or (Bytes<=Cardinal(Length(Data))) then Exit;
          SetLength(Data,Bytes);Continue;
        end;
        if Status=ERROR_NO_MORE_ITEMS then Exit;
        if (Status<>NO_ERROR) or (Count>Cardinal(Length(Data) div SizeOf(TDiscoveryResource))) then Exit;
        for var I:=0 to Integer(Count)-1 do
        begin
          if Stopped then Exit;
          R:=PDiscoveryResource(NativeUInt(@Data[0])+NativeUInt(I)*SizeOf(TDiscoveryResource));
          var Path:='';if R.RemoteName<>nil then Path:=Copy(string(R.RemoteName),1,2048);
          var Key:=LowerCase(Path);
          if StartsStr('\\',Path) and not StartsStr('\\?\',Path) and
            not StartsStr('\\.\',Path) and not Path.Contains(#0) and not Seen.ContainsKey(Key) then
          begin
            Seen.Add(Key,True);
            var Item:=Default(TNetworkLibraryLocation);Item.Path:=Path;Item.Name:=Path;
            if R.Comment<>nil then
              if Trim(string(R.Comment))<>'' then Item.Name:=Copy(string(R.Comment),1,256)+' — '+Path;
            if R.Provider<>nil then Item.Provider:=Copy(string(R.Provider),1,256);
            Item.Container:=(R.Usage and 2 {RESOURCEUSAGE_CONTAINER})<>0;
            Found.Add(Item);
          end;
          if (R.Usage and 2)<>0 then Enumerate(2 {RESOURCE_GLOBALNET},R,Depth+1);
        end;
      until Count=0;
    finally CloseNetworkEnum(Handle);end;
  end;
begin
  Started:=GetTickCount64;Found:=TList<TNetworkLibraryLocation>.Create;
  Seen:=TDictionary<string,Boolean>.Create;
  try
    Enumerate(1 {RESOURCE_CONNECTED},nil,0);
    Enumerate(3 {RESOURCE_REMEMBERED},nil,0);
    Enumerate(2 {RESOURCE_GLOBALNET},nil,0);
    Result:=Found.ToArray;
  finally Seen.Free;Found.Free;end;
end;

end.
