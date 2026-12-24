# LibVLC engine: update and VP8/VP9 plugin recipe (Win32 x86, Win7 SP1)

## Update the engine (no compiler, no WSL)
```powershell
.\tools\engine_update.ps1                          # newest 3.0.x from VideoLAN: checked, tested and staged
.\tools\engine_update.ps1 -Version 3.0.25 -Adopt   # make it the current engine and update every pin
```
1. Downloads the official Win32 ZIP and checks VideoLAN's SHA-256.
2. Compares it with the current engine; stops if a function the program calls is missing.
3. Uses every official file as published. Only if VideoLAN's VP8/VP9 plugin is empty (3.0.24 is), adds ours after checking
   that it fits the new core. Stops if a file needs more than Windows 7.
4. Encodes and decodes a VP8 and a VP9 clip with the result.
5. Stages `<RuntimeStore>\libvlc-<ver>-x86` and its Lite plugin package. A staged runtime is never overwritten.
6. `-Adopt`: the current engine becomes `rollback`; `libvlc-runtime.json`, the pins in `src/core/RuntimeComponents.pas` and the
   version texts change together, or not at all.

Then: build, test the program (`docs/ai/LIBVLC_ENGINE_GATES.json`), commit, `tools\release.ps1`, `tools\publish-prep.ps1`.
publish-prep adds the Lite plugin package when it is not online yet: upload it to `components-v1` before the release.
Previous engine: `tools\release.ps1 -Runtime rollback`.

`libvlccore.dll` has been the official file since 2026-12-08. The old patch in `tools/media/libvlc-patches` broke seek previews; it is
kept only as the source of the 3.0.20 rollback runtime and is never applied by the update.

# Rebuilding the VP8/VP9 plugin (only if engine_update says ours no longer fits)
The steps below are the recipe that produced it on 2026-12-07. They need WSL. Pass the result with `-VpxPlugin out\libvpx_plugin.dll`.
Put the official ZIP and source in `sources/` with a `SHA256SUMS` file. Their core DLL is not used.

## Environment (isolated; does not touch the default WSL distro or Windows settings)
1. Dedicated WSL2 distro `VLCModernBuild` from the official Ubuntu 24.04 WSL rootfs
   (`ubuntu-noble-wsl-amd64-wsl.rootfs.tar.gz`, sha256 8251e27f...; verify against cloud-images.ubuntu.com SHA256SUMS):
   `wsl --import VLCModernBuild D:\VLCModern\Build\libvlc-<ver>\env\distro <rootfs.tar.gz> --version 2`
   (no admin needed; the default distro stays unchanged). Build tree: `/root/vlcbuild/vlc-<ver>` inside the distro.
2. `wsl -d VLCModernBuild -u root bash /mnt/d/VLCModern/Build/libvlc-<ver>/scripts/00-env-packages.sh`
   -> exact versions in `TOOLCHAIN_VERSIONS.txt` (mingw-w64 GCC 13.2 win32 thread model, binutils 2.41.90, mingw-w64 11.0.1).
3. `10-source.sh`   verify SHA256SUMS, unpack.
4. `20-contribs.sh` VLC contrib system (fetches upstream tarballs, checks their SHA512): gettext, gcrypt(+gpg-error), vpx (+iconv, libxml2).
5. `30-build.sh`    configure with the official win32 flags (`-D__MSVCRT_VERSION__=0x700 -D_WIN32_WINNT=0x0502 -DWINVER=0x0502`,
   --enable-nls --enable-update-check --enable-sse/mmx, VLM and stream output on) and build only core, lib, libvpx plugin, vlc-cache-gen.
   Copies stripped DLLs + `libvlccore.debug.dll` to out/.
6. Verify: `python -I tools/media/libvlc_build_verify.py sources/vlc-<ver>-win32.zip out/libvlccore.dll out/libvpx_plugin.dll`
   (PE i386, same import DLL set, new imported functions listed for Win7 review, 764 exports identical, plugin entry `vlc_entry__3_0_0f`, VP8/VP9 enc+dec).
7. `.\tools\engine_update.ps1 -Version <ver> -VpxPlugin <...>\out\libvpx_plugin.dll`

Build space: distro vhdx 3.7 GB after contribs + build (rootfs download 340 MB, sources 105 MB); can be removed after packaging (`wsl --unregister VLCModernBuild`) and recreated from this recipe.
Licenses: libvlccore LGPLv2.1+ (modified source = official tarball + patches here), libvpx BSD-3, contribs per their COPYING; keep `sources/` and patches with any shipped package.
