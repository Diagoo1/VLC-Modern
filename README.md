<p align="center"><img src="res/app_icon.png" width="120" alt="VLC Modern icon"></p>
<h1 align="center">VLC Modern</h1>
<p align="center">A native Windows media player built with Delphi, VCL, and LibVLC.</p>
<p align="center"><a href="#screenshots"><img alt="Screenshots" src="https://img.shields.io/badge/Screenshots-243850?style=for-the-badge&amp;logo=openstreetmap&amp;logoColor=white"></a>&nbsp;<a href="#build-from-source"><img alt="Build from source" src="https://img.shields.io/badge/Build%20from%20source-243850?style=for-the-badge&amp;logo=git&amp;logoColor=white"></a>&nbsp;<a href="https://diagoo1.github.io/VLC-Modern/#download"><img alt="Download" src="https://img.shields.io/badge/Download-1262A3?style=for-the-badge&amp;logo=windows&amp;logoColor=white"></a>&nbsp;<a href="README_AR.md"><img src="docs/screenshots/badge-ar-1.png" alt="العربية" height="28"></a></p>

<p align="center"><a href="https://github.com/Diagoo1/VLC-Modern/releases/tag/v1.0.18"><img src="https://img.shields.io/badge/Release-v1.0.18-1473E6" alt="Release: v1.0.18"></a> <img src="https://img.shields.io/badge/Platform-Windows%207%E2%80%9311%20x86-1473E6" alt="Platform: Windows 7–11 x86"> <img src="https://img.shields.io/badge/Language-Delphi%2013-E62431" alt="Language: Delphi 13"> <img src="https://img.shields.io/badge/UI-VCL-6D4AFF" alt="UI: VCL"> <img src="https://img.shields.io/badge/Playback-LibVLC%203.0.24-E56A16" alt="Playback: LibVLC 3.0.24"> <img src="https://img.shields.io/badge/Theme-Dark%20%7C%20Light-333333" alt="Theme: Dark | Light"></p>

> **v1.0.18 — the latest release** (steady live channels on Stalker portals, sound no longer drops at the start, steadier seek bar, faster start). Since 1.0.15: Online videos start in seconds and seek smoothly, YouTube playlists open with **Play all**, the next video in the queue is ready before you need it, and TikTok, SoundCloud and Vimeo links play. Choose an EXE to install in Program Files or a Portable ZIP to run from any folder.

<p align="center"><a href="https://github.com/Diagoo1/VLC-Modern/releases/download/v1.0.18/VLC-Modern-v1.0.18-Setup-Full-Windows.exe"><img alt="Full Setup &#183; EXE" src="https://img.shields.io/badge/Full%20Setup%20%C2%B7%20EXE-1262A3?style=for-the-badge&amp;logo=windows&amp;logoColor=white"></a>&nbsp;<a href="https://github.com/Diagoo1/VLC-Modern/releases/download/v1.0.18/VLC-Modern-v1.0.18-Portable-Full-Windows.zip"><img alt="Full Portable &#183; ZIP" src="https://img.shields.io/badge/Full%20Portable%20%C2%B7%20ZIP-243850?style=for-the-badge&amp;logo=files&amp;logoColor=white"></a></p>

<p align="center"><a href="https://github.com/Diagoo1/VLC-Modern/releases/download/v1.0.18/VLC-Modern-v1.0.18-Setup-Lite-Windows.exe"><img alt="Lite Setup &#183; EXE" src="https://img.shields.io/badge/Lite%20Setup%20%C2%B7%20EXE-1262A3?style=for-the-badge&amp;logo=windows&amp;logoColor=white"></a>&nbsp;<a href="https://github.com/Diagoo1/VLC-Modern/releases/download/v1.0.18/VLC-Modern-v1.0.18-Portable-Lite-Windows.zip"><img alt="Lite Portable &#183; ZIP" src="https://img.shields.io/badge/Lite%20Portable%20%C2%B7%20ZIP-243850?style=for-the-badge&amp;logo=files&amp;logoColor=white"></a></p>

- **Full** includes every LibVLC playback plugin.
- **Lite** includes the player, its core libraries and a starter set of plugins. Download the matching full plugin set during setup or later from **Preferences → Components**. If a download fails, Setup still installs the player.
- **FFmpeg** (precise clipping on 64-bit Windows) and the **YouTube** helpers are optional downloads in **Preferences → Components**, for both editions.
- **Updates.** VLC Modern checks for new releases on startup, or open **Preferences → Updates → Check for updates**. Portable copies download only the files that changed and verify each one with SHA-256; installed copies update through Setup and reopen automatically. Your settings and library are never touched.

<p align="center"><a href="https://diagoo1.github.io/VLC-Modern/#download"><img alt="Download for Windows" src="https://img.shields.io/badge/Download%20for%20Windows-1262A3?style=for-the-badge&amp;logo=windows&amp;logoColor=white"></a>&nbsp;<a href="https://github.com/Diagoo1/VLC-Modern/issues/new"><img alt="Report a bug" src="https://img.shields.io/badge/Report%20a%20bug-243850?style=for-the-badge&amp;logo=github&amp;logoColor=white"></a>&nbsp;<a href="https://github.com/Diagoo1/VLC-Modern/releases/tag/v1.0.18"><img alt="v1.0.18" src="https://img.shields.io/badge/v1.0.18-243850?style=for-the-badge&amp;logo=github&amp;logoColor=white"></a></p>

---

## Screenshots

| Dark theme | Light theme |
| --- | --- |
| [![Main player in the dark theme with the timeline preview](docs/screenshots/player.png)](docs/screenshots/player.png) | [![Main player in the light theme with the timeline preview](docs/screenshots/light-player.png)](docs/screenshots/light-player.png) |

**Main player.** Point at the timeline and the preview card shows the exact frame for that position, even on a film you have never opened before. The video keeps its own colors in both themes.

### New in 1.0.15

| | |
| --- | --- |
| [![Chapter marks on the timeline](docs/screenshots/chapters-en-dark.png)](docs/screenshots/chapters-en-dark.png) | [![Edit Subtitle Line dialog over the video](docs/screenshots/subtitle-edit-en-dark.png)](docs/screenshots/subtitle-edit-en-dark.png) |
| [![Floating mini player above the taskbar with its controls](docs/screenshots/floating-en-dark.png)](docs/screenshots/floating-en-dark.png) | [![Subtitle Tools menu](docs/screenshots/subtitle-tools-en-dark.png)](docs/screenshots/subtitle-tools-en-dark.png) |
| [![Taskbar preview with playback buttons](docs/screenshots/taskbar-en-dark.png)](docs/screenshots/taskbar-en-dark.png) | [![Music card with cover art](docs/screenshots/audio-en-dark.png)](docs/screenshots/audio-en-dark.png) |

**Chapter marks** now appear on the timeline for YouTube and other online videos. **Edit Subtitle Line** fixes a typo in the line on screen and shows it at once. The **mini player** stays on top with its own controls and reopens where you left it. **Subtitle Tools** gathers line jumping, copying, editing, timing shift and frame-rate conversion in one menu. Point at the **taskbar** button for a live preview with playback buttons.

### Live TV and IPTV

| Dark theme | Light theme |
| --- | --- |
| [![Live TV channels in the dark theme](docs/screenshots/iptv-en-live-dark.png)](docs/screenshots/iptv-en-live-dark.png) | [![Live TV channels in the light theme](docs/screenshots/iptv-en-live-light.png)](docs/screenshots/iptv-en-live-light.png) |
| [![Movies library in the dark theme](docs/screenshots/iptv-en-grid-dark.png)](docs/screenshots/iptv-en-grid-dark.png) | [![Movies library in the light theme](docs/screenshots/iptv-en-grid-light.png)](docs/screenshots/iptv-en-grid-light.png) |

Connect an Xtream Codes or Stalker / MAC provider, open an M3U URL or file, or try the playback samples. Channels, movies and series are sorted into their own sections with logos, posters, favorites and a TV Guide.

### Preferences and updates

| Dark theme | Light theme |
| --- | --- |
| [![General preferences in the dark theme](docs/screenshots/preferences.png)](docs/screenshots/preferences.png) | [![General preferences in the light theme](docs/screenshots/light-preferences.png)](docs/screenshots/light-preferences.png) |
| [![Updates page in the dark theme](docs/screenshots/updates-en-dark.png)](docs/screenshots/updates-en-dark.png) | [![Updates page in the light theme](docs/screenshots/updates-en-light.png)](docs/screenshots/updates-en-light.png) |

Choose **Light**, **Dark**, or **Follow system** under **Preferences → General → Theme**. Each screenshot opens at full size.

The IPTV source workflow was informed by [IPTVnator](https://github.com/4gray/iptvnator). The screenshots above show VLC Modern; the video and artwork in them are original cartoon demo art. See the [IPTVnator project site](https://4gray.github.io/iptvnator/) for its own interface and features.

[Browse all full-size screenshots and captions →](docs/SCREENSHOTS.md)

## Features

| Area | Features |
| --- | --- |
| Playback | Local media, network streams, YouTube and other online videos, playlists, playback speed, frame stepping and fullscreen controls |
| Audio and video | Equalizer, audio filters, picture adjustments and HDR-to-SDR tone mapping |
| Subtitles | Track selection, external subtitle files, margins, synchronization and quick line editing |
| Live TV | Xtream Codes, Stalker / MAC and M3U sources, movies and series libraries, favorites and TV Guide |
| Updates | In-app update checks; portable copies fetch only changed files, installed copies update through Setup |
| Windows interface | Dark and light themes, Arabic and English interfaces, custom menus, timeline preview and taskbar playback controls |

## Build from source

1. Install Delphi 13 with its Win32 compiler, the Windows SDK (for `rc.exe`), and PowerShell 7.
2. Provide the pinned helper binaries, which are not stored in the repository: `runtime\sqlite\sqlite3.dll` (x86), `runtime\xz\x86\iptvxz.dll` (built from `native/xz`), and `runtime\native\x86\MediaNative.dll` + `DecoderHost.exe` with `runtime\native\NATIVE_PROVENANCE.json` (built by `native/build_native.py`). The build checks each one against the SHA-256 pinned in `tools/build.ps1`.
3. Put `dcc32` on PATH and run `build.bat` from the repository root.
4. Place the matching **32-bit LibVLC 3.0.x** runtime files (3.0.24 is the tested engine) beside the executable.

```text
bin/
  VLCModern.exe
  libvlc.dll
  libvlccore.dll
  plugins/
```

Obtain the runtime from [VideoLAN](https://www.videolan.org/vlc/).

## Project layout

| Path | Contents |
| --- | --- |
| `src/core` | Playback, IPTV, updates and settings |
| `src/forms` | Main window and dialogs |
| `src/ui` | Custom controls, menus, and rendering |
| `res` | Application icon, startup artwork, fonts and embedded layouts |
| `lang` | Interface translations |
| `native` | Small native helpers (C/C++) |
| `clients/web` | Web remote |
| `installer` | Inno Setup script for the Setup editions |
| `tools` | Build, release and runtime scripts |

## Copyright and notices

VLC Modern © 2026 Tarek Sadek. All rights reserved.

The source code is published so you can read it, learn from it and report problems; it is not open source. You may download the official releases and use them free of charge. Copying, modifying or redistributing VLC Modern needs written permission. See [LICENSE](LICENSE) for the full terms and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the components it uses.

Playback is powered by [LibVLC](https://www.videolan.org/vlc/libvlc.html), © VideoLAN and the VLC authors, licensed under LGPL-2.1-or-later. Every release package lists the licence texts and corresponding sources of its third-party components in its `licenses` folder. VLC is a trademark of VideoLAN. VLC Modern is an independent project and is not affiliated with or endorsed by VideoLAN.
