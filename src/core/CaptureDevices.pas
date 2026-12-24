unit CaptureDevices;

// The cameras and microphones Windows knows (DirectShow), by the names the
// playback engine expects.

interface

type
  TCaptureKind = (ckCamera, ckMicrophone);

function CaptureDeviceNames(Kind: TCaptureKind): TArray<string>;

implementation

uses Winapi.Windows, Winapi.ActiveX, System.SysUtils, System.Variants;

type
  ICreateDevEnum = interface(IUnknown)
    ['{29840822-5B84-11D0-BD3B-00A0C911CE86}']
    function CreateClassEnumerator(const Category: TGUID; out Enum: IEnumMoniker; Flags: DWORD): HRESULT; stdcall;
  end;

const
  SystemDeviceEnum: TGUID = '{62BE5D10-60EB-11D0-BD3B-00A0C911CE86}';
  Categories: array[TCaptureKind] of TGUID = ('{860BB310-5D01-11D0-BD3B-00A0C911CE86}',
    '{33D9A762-90C8-11D0-BD43-00A0C911CE86}');

function CaptureDeviceNames(Kind: TCaptureKind): TArray<string>;
var
  Devices: ICreateDevEnum;
  List: IEnumMoniker;
  Moniker: IMoniker;
  Bag: IPropertyBag;
  Name: OleVariant;
begin
  Result := nil;
  try
    if Failed(CoCreateInstance(SystemDeviceEnum, nil, CLSCTX_INPROC_SERVER, ICreateDevEnum, Devices)) then Exit;
    // S_FALSE and no list: there is no such device.
    if (Devices.CreateClassEnumerator(Categories[Kind], List, 0) <> S_OK) or (List = nil) then Exit;
    while List.Next(1, Moniker, nil) = S_OK do
    begin
      Name := Unassigned;
      if Succeeded(Moniker.BindToStorage(nil, nil, IPropertyBag, Bag)) and
        Succeeded(Bag.Read('FriendlyName', Name, nil)) then Result := Result + [string(Name)];
      Bag := nil;
      Moniker := nil;
    end;
  except
    // A broken driver: go on with what was found.
  end;
end;

end.
