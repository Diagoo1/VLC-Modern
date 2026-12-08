# Optional Windows 7 media toolkit

This directory contains the pinned recipe used to produce real Windows PE `ffmpeg.exe` and `ffprobe.exe` binaries for x86 and x64. The build host is Linux. Cross-compilation and PE inspection do **not** mean the programs have been executed on Windows 7.

## What is in the package

The source lock fixes FFmpeg 7.1.6, x264, zimg 3.0.6 and dav1d 1.5.5 by archive size, SHA-256 and upstream commit or release. The programs statically link x264, zimg and dav1d. They use the classic Windows MSVCRT, without a Universal CRT DLL dependency. The x86 package requires an SSE2 CPU; x64 already includes SSE2 in its architecture contract.

The selected configuration supports the actual application commands: local split A/V stream copy; MP4/Matroska/TS muxing; finite private HLS staging; H.264/AAC clip and SDR output; `zscale`, `tonemap`, `sidedata`, exact frame `settb`/`select`, scaling, automatic rotation, sample trimming/resampling, F32LE PCM and raw frame output. The recipe checks the required internal FFmpeg capability macros before linking. FFmpeg's configure muxer names are `pcm_f32le`/`pcm_s16le`; their command line format names are `f32le`/`s16le`.

These are separate optional components. They are not embedded in the player's EXE, and the player does not load them to perform ordinary LibVLC playback. Use the player's optional-component manager to import an extracted complete package. Exact manifest approval, hashes, PE architecture, OS/CPU compatibility, and both native `-version` checks are required before the active selection changes. The previous approved version stays available.

## Reproduce the cross-build

Use a Linux x86_64 build host with Python 3.11+, Perl, GNU make, bash, pkg-config, dpkg-deb, and the ordinary Linux libraries required by the extracted GCC tools. No administrator package installation or system-file modification is performed by the acquisition helper.

```bash
python prepare_build_inputs.py toolchain --output ./build-inputs
python prepare_build_inputs.py sources --output ./sources
python build_win7_media_tools.py \
  --sources ./sources \
  --toolchain ./build-inputs/mingw/extracted \
  --host-tools ./build-inputs/host/extracted \
  --work ./build-work \
  --output ./optional-media \
  --architecture both --jobs 3
```

The toolchain helper downloads only the exact Debian package pins in `build-host-lock.json` and extracts them locally. It relocates the packaged autotools data paths. The source helper downloads only `win7-build-lock.json` assets. Neither helper searches for a newer release.

Build output includes the two EXEs, compact approval manifest, license/copyright notices, source links and build provenance, plus a ZIP and external receipt. A fresh build extracts verified archives; a resumed build verifies all original source members against those archives. Upstream internal file symlinks are materialized safely and cannot escape the source directory. Build output is not represented as bit-for-bit reproducible until a second independent build demonstrates that property.

The separate `vlc-media-win7-corresponding-source.zip` contains the exact four upstream source archives, recipes, locks, required build configuration evidence, and binary receipts. Keep it available alongside redistributed GPL media-tool binaries and preserve the notices.

## Native acceptance still required

The shipped player's import gate executes the programs on the actual target host. The developer fixture `qa/closure_online/run_native.ps1` additionally exercises Windows Job/process containment, cancellation, exact argument passing, streaming quotas, token reduction, atomic publishing and approved runtime rollback. Run it for both architectures with Delphi on Windows. That fixture uses an isolated temporary portable root and does not modify the user's real approved runtime selection.

Actual 4K playback speed, GPU decode, HDR output, device audio, Windows 7 network updates and live provider behavior require their own target-machine checks. No cross-build or host FFmpeg fixture proves those device or provider properties.

## Sources

- FFmpeg release source: <https://ffmpeg.org/releases/>
- FFmpeg command and probe options: <https://ffmpeg.org/ffmpeg.html>, <https://ffmpeg.org/ffprobe.html>
- x264: <https://code.videolan.org/videolan/x264>, pinned mirror archive in the source lock.
- zimg: <https://github.com/sekrit-twc/zimg>
- dav1d: <https://code.videolan.org/videolan/dav1d>, pinned VideoLAN GitHub mirror archive in the source lock.

