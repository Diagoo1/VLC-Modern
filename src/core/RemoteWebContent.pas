unit RemoteWebContent;

interface

uses System.SysUtils;

function ReadRemoteClientAsset(const RequestPath:string;out Content:UTF8String;
  out ContentType:string):Boolean;

implementation

uses System.Classes,System.IOUtils,System.StrUtils;

function ReadRemoteClientAsset(const RequestPath:string;out Content:UTF8String;
  out ContentType:string):Boolean;
const Names:array[0..10] of string=('index.html','style.css','app.mjs','catalog-core.mjs',
  'catalog-worker.mjs','manifest.webmanifest','icon.svg','sw.js','vendor/hls.min.js',
  'vendor/HLS-LICENSE.txt','vendor/provenance.json');
begin
  Result:=False;Content:='';ContentType:='';
  var Name:=RequestPath;
  if (Name='/client') or (Name='/client/') then Name:='/client/index.html';
  if not StartsStr('/client/',Name) then Exit;
  Name:=Copy(Name,9,MaxInt);
  var Allowed:=False;for var Candidate in Names do if Name=Candidate then begin Allowed:=True;Break;end;
  if not Allowed then Exit;
  var Path:=TPath.Combine(ExtractFilePath(ParamStr(0)),'client'+PathDelim+Name.Replace('/',PathDelim));
  // Fixed names only: no decoding, traversal, arbitrary paths or credentials.
  if not TFile.Exists(Path) then Exit;
  var Stream:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    if (Stream.Size<=0) or (Stream.Size>1024*1024) then Exit;
    SetLength(Content,Stream.Size);Stream.ReadBuffer(Content[1],Length(Content));
  finally Stream.Free;end;
  if Name.EndsWith('.html') then ContentType:='text/html; charset=utf-8'
  else if Name.EndsWith('.css') then ContentType:='text/css; charset=utf-8'
  else if Name.EndsWith('.mjs') or Name.EndsWith('.js') then ContentType:='application/javascript; charset=utf-8'
  else if Name.EndsWith('.svg') then ContentType:='image/svg+xml'
  else if Name.EndsWith('.webmanifest') then ContentType:='application/manifest+json'
  else if Name.EndsWith('.json') then ContentType:='application/json'
  else ContentType:='text/plain; charset=utf-8';
  Result:=True;
end;

end.
