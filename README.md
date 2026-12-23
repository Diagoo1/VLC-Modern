<div align="center">

<img src="res/app_icon.png" alt="VLC Modern" width="140">

# VLC Modern

**A modern, light media player for Windows.**
Video, music, live TV and subtitles in one player, powered by LibVLC.

<p><a href="README.md"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/lang-en-on.png" alt="English" height="32"></a><a href="README_AR.md"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/lang-ar-off.png" alt="العربية" height="32"></a></p>

<p>
  <a href="https://github.com/Diagoo1/VLC-Modern/releases/download/v1.0.22/VLC-Modern-v1.0.22-Setup-Full-Windows.exe"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/get-setup-en.png" alt="Setup Full" height="58"></a>
  <a href="https://github.com/Diagoo1/VLC-Modern/releases/download/v1.0.22/VLC-Modern-v1.0.22-Portable-Full-Windows.zip"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/get-portable-en.png" alt="Portable Full" height="58"></a>
</p>
<p>
  <a href="https://github.com/Diagoo1/VLC-Modern/releases/download/v1.0.22/VLC-Modern-v1.0.22-Setup-Lite-Windows.exe"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/get-setup-lite-en.png" alt="Setup Lite" height="58"></a>
  <a href="https://github.com/Diagoo1/VLC-Modern/releases/download/v1.0.22/VLC-Modern-v1.0.22-Portable-Lite-Windows.zip"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/get-portable-lite-en.png" alt="Portable Lite" height="58"></a>
</p>
<p>
  <img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/windows-en.png" alt="Windows 7 SP1 or newer" height="32">
  <a href="https://github.com/Diagoo1/VLC-Modern/releases/latest"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/release-en.png" alt="Latest release" height="32"></a>
  <a href="https://github.com/Diagoo1/VLC-Modern/releases"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/downloads-en.png" alt="Downloads" height="32"></a>
  <br>
  <a href="https://github.com/Diagoo1/VLC-Modern/releases/latest"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/verify-en.png" alt="SHA-256" height="32"></a>
  <a href="LICENSE"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/licence-en.png" alt="GPL-3.0" height="32"></a>
  <a href="https://diagoo1.github.io/VLC-Modern/?lang=en"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/website-en.png" alt="Website" height="32"></a>
</p>

</div>

<p align="center"><img src="docs/screenshots/player.png" alt="The player" width="860"></p>

## Features

| | |
|---|---|
| ▶️ **Your files** | Video and music, a docked playlist, speed control and frame stepping. |
| 📺 **Live TV** | Xtream Codes, Stalker and M3U, with movies, series, favorites and a TV Guide. |
| 🌐 **Online links** | Streams, YouTube and more, and saving videos. |
| 💬 **Subtitles** | Track selection, sync, line editing and frame-rate conversion. |
| 🎚️ **Audio and video** | Equalizer, audio filters, picture controls and HDR to SDR. |
| 🖼️ **Timeline preview** | Point at the timeline to see the frame. |
| 🪟 **Mini player and taskbar** | An always-on-top window and playback buttons in the taskbar preview. |
| ✂️ **Clip and convert** | Media conversion and precise MP4 clips with FFmpeg. |
| 🌓 **Dark and light** | Dark, light or follow the system. |
| 🌍 **Arabic and English** | A full right-to-left interface in Sidra Pro. |
| 🔄 **In-app updates** | Portable copies fetch only changed files and verify each one. |

## Choose your edition

| Edition | Good for |
|---|---|
| **Full** | Every LibVLC playback plugin from the start |
| **Lite** | Smaller; complete the plugins in **Preferences → Components** |
| **Setup (EXE)** | A normal installation |
| **Portable (ZIP)** | Extract and run `VLCModern.exe`; settings stay beside it |

FFmpeg and the YouTube helpers are optional downloads in **Preferences → Components**.

To check a download, compare it with `SHA256SUMS` on the release page:

```powershell
Get-FileHash .\VLC-Modern-v1.0.22-Setup-Full-Windows.exe -Algorithm SHA256
```

## Screenshots

| | |
|---|---|
| <img src="docs/screenshots/iptv-en-live-dark.png" alt="Live TV" width="100%"> | <img src="docs/screenshots/iptv-en-grid-dark.png" alt="Movies and series" width="100%"> |
| **Live TV** | **Movies and series** |
| <img src="docs/screenshots/chapters-en-dark.png" alt="Chapter marks" width="100%"> | <img src="docs/screenshots/subtitle-tools-en-dark.png" alt="Subtitle tools" width="100%"> |
| **Chapter marks** | **Subtitle tools** |
| <img src="docs/screenshots/floating-en-dark.png" alt="Mini player" width="100%"> | <img src="docs/screenshots/taskbar-en-dark.png" alt="Taskbar controls" width="100%"> |
| **Mini player** | **Taskbar controls** |
| <img src="docs/screenshots/audio-en-dark.png" alt="Music card" width="100%"> | <img src="docs/screenshots/light-player.png" alt="Light theme" width="100%"> |
| **Music card** | **Light theme** |

<p align="center"><a href="docs/SCREENSHOTS.md"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/screens-en.png" alt="Every screen" height="58"></a></p>

## New in 1.0.22
- 15 control bar shapes, your own accent color, and 8 music screens that move with the sound.
- Films open and resume much faster, and timeline previews show the right scene sooner.
- The player closes at once, and live channels keep reconnecting after repeated drops.

**[All releases →](https://github.com/Diagoo1/VLC-Modern/releases)**

## Build from source

1. Install Delphi 12 with its Win32 compiler, the Windows SDK and PowerShell 7.
2. Provide the helper binaries that are not in the repository: `runtime\sqlite\sqlite3.dll`, `runtime\xz\x86\iptvxz.dll` and `runtime\native\x86`. The build checks each one against its SHA-256.
3. Put `dcc32` on PATH and run `build.bat` from the repository root.
4. Put the 32-bit LibVLC 3.0.x files (3.0.24 is tested) beside the executable: `libvlc.dll`, `libvlccore.dll` and `plugins`.

## Copyright and notices

VLC Modern © 2026 Tarek Sadek, free software under **GPL-3.0-or-later**. See [LICENSE](LICENSE), [COPYRIGHT.md](COPYRIGHT.md) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Playback by [LibVLC](https://www.videolan.org/vlc/libvlc.html) © VideoLAN (LGPL-2.1-or-later). VLC is a trademark of VideoLAN; this project is independent. The IPTV source workflow was informed by [IPTVnator](https://github.com/4gray/iptvnator). Screenshots are of VLC Modern, with original demo artwork.

---
<p align="center"><a href="https://github.com/Diagoo1"><img src="https://raw.githubusercontent.com/Diagoo1/VLC-Modern/badges/signature-en.png" alt="Made with love by Tarek Sadek" height="58"></a></p>
