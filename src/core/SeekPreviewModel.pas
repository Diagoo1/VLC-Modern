unit SeekPreviewModel;

interface

uses System.SysUtils;

const
  SeekPreviewWidth = 176;
  SeekPreviewHeight = 100;
  SeekPreviewMaximumCues = 20000;
  SeekPreviewMaximumTracks = 8;
  SeekPreviewMaximumImagePixels = 4 * 1024 * 1024;

type
  TSeekPreviewHeader = record
    Name, Value: string;
  end;
  TSeekPreviewCue = record
    StartMS, EndMS: Int64;
    URL: string;
    X, Y, Width, Height: Integer;
  end;
  TSeekPreviewTrackKind = (ptkCues, ptkWebVTT, ptkHLS, ptkDASH);
  TSeekPreviewTrack = record
    ID, ManifestURL, HeaderOrigin, UserAgent, Referrer: string;
    Kind: TSeekPreviewTrackKind;
    Headers: TArray<TSeekPreviewHeader>;
    Cues: TArray<TSeekPreviewCue>;
  end;
  ISeekPreviewInput = interface
    ['{8D432F6B-DC30-49A8-A39A-CFD1BB920AC6}']
    function Path: string;
    function PositionMS: Int64;
    function Identity: string;
    function StillValid: Boolean;
  end;
  TSeekPreviewInputProc = reference to function(TargetMS: Int64;
    const Cancel: TFunc<Boolean>): ISeekPreviewInput;
  TSeekPreviewLeaseProc = reference to function: IInterface;
  TSeekPreviewSourceKind = (pskNone, pskLocal, pskRemote, pskPlatform, pskTimeShift);
  TSeekPreviewRequest = record
    SourceID, MediaPath, HeaderOrigin, UserAgent, Referrer: string;
    Kind: TSeekPreviewSourceKind;
    Headers: TArray<TSeekPreviewHeader>;
    Tracks: TArray<TSeekPreviewTrack>;
    DurationMS, TargetMS: Int64;
    SourceWidth, SourceHeight: Cardinal;
    SourceSARNum, SourceSARDen: Cardinal; // zero means unknown/square pixels
    SourceOrientation: Integer; // LibVLC 3 enum 0..7; -1 means unverified geometry
    AudioOnly, IsLive, CanSeek, LowResource, PlaybackBusy: Boolean;
    NetworkDecodeAllowed: Boolean;
    // A film of a TV source: its own bridge, one decoder kept open while the
    // pointer is about, pictures kept on disk.
    Film: Boolean;
    Drops: TFunc<Integer>; // how often the server cut the film being watched
    AcquireNetworkLease: TSeekPreviewLeaseProc;
    MaterializeInput: TSeekPreviewInputProc;
  end;
  TSeekPreviewFrame = record
    Pixels: TBytes; // top-down 176 x 100 BGRA, opaque alpha
    PositionMS: Int64;
    SourceID, Status: string;
  end;

implementation

end.
