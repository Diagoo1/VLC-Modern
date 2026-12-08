unit GeneratedMediaFile;

interface

type
  IGeneratedMediaFile=interface
    ['{EBBEB33B-16AC-4D89-ADDB-BC9C84B86060}']
    function Path:string;
    procedure Keep;
  end;

function NewGeneratedSubtitleFile:IGeneratedMediaFile;

implementation

uses Winapi.Windows, System.SysUtils, System.IOUtils;

type
  TGeneratedMediaFile=class(TInterfacedObject,IGeneratedMediaFile)
  private
    FPath:string;
    FKeep:Boolean;
  public
    constructor Create;
    destructor Destroy;override;
    function Path:string;
    procedure Keep;
  end;

constructor TGeneratedMediaFile.Create;
begin
  inherited Create;
  FPath:=TPath.Combine(TPath.GetTempPath,'VLCModern_dual_'+TGUID.NewGuid.ToString+'.ass');
end;

destructor TGeneratedMediaFile.Destroy;
begin
  // Called even when a queued completion is discarded during shutdown.
  if not FKeep and (FPath<>'') then Winapi.Windows.DeleteFile(PChar(FPath));
  inherited;
end;

function TGeneratedMediaFile.Path:string;
begin Result:=FPath;end;
procedure TGeneratedMediaFile.Keep;
begin FKeep:=True;end;
function NewGeneratedSubtitleFile:IGeneratedMediaFile;
begin Result:=TGeneratedMediaFile.Create;end;

end.
