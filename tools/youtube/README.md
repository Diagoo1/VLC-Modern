# Optional YouTube runtime

`build_portable_runtime.py` produced the delivered thin-launcher packages. The C launcher was cross-compiled into actual x86/x64 Windows PE files; the pinned PythonVista interpreter and upstream dependency wheels were assembled without running them on Linux. `build_win7_runtime.py` is the separate native Windows/PyInstaller recipe and was not executed here. Build status belongs to the emitted receipts, not to the shared input lock.

The runtime is optional and stays outside the player EXE. Import the complete extracted package through the player's optional-component manager. Approval is tied to the manifest digest and every file's size, SHA-256 and architecture. Activation executes the resolver version, a fixed offline dependency/Brotli/AES/TLS check, and a QuickJS expression on the target Windows host before changing the active slot. Older approved slots support verified rollback. A failed or modified selection never turns into an unapproved newer executable.

## Windows and architecture requirements

- Windows 7 SP1 or newer.
- On Windows 7, the secure-loader update KB2533623 or its replacement KB3063858, and Universal CRT KB2999226 or a superseding update.
- The x64 package intentionally uses the pinned x86 QuickJS-NG executable as an independent JavaScript subprocess and therefore requires WOW64. This is the sole declared architecture exception; all Python DLL/PYD files and the launcher match their package architecture. No x86 DLL is loaded into x64 Python.

The launcher alone uses classic MSVCRT. The complete PythonVista package requires Universal CRT; no prerequisite is installed automatically. PythonVista is an explicitly selected compatibility distribution, not a claim that current official CPython supports Windows 7. Target execution remains a separate acceptance gate; a successful local startup check cannot guarantee that YouTube or another provider will serve every item.

## Rebuild the delivered thin launcher

Use the exact source and Python archives in `build-lock.json`, the exact QuickJS x86 asset pinned in `PlatformRuntimePins.inc`, and the ten dependency wheels whose SHA-256 values appear in the pinned yt-dlp source's `bundle/requirements/default.txt`. The script rejects unknown, duplicate, missing or wrong-architecture dependency wheels. Compiler package pins are in `../media/build-host-lock.json`.

```bash
python build_portable_runtime.py \
  --architecture x86 \
  --inputs /path/to/pinned-inputs \
  --wheels /path/to/x86-wheels \
  --cc /path/to/i686-w64-mingw32-gcc-posix \
  --output /path/to/new-output
```

Repeat with `x64`, x64 wheels and `x86_64-w64-mingw32-gcc-posix`. Input names must match the lock; the QuickJS input is `quickjs-ng-x86.exe`. Output must be fresh. The recipe copies notices and build sources, emits a compiled table of runtime-file pins, packages the full tree and writes the ZIP size/hash and manifest receipt. It does not search an arbitrary latest release or publish anything.

The included source and notices preserve yt-dlp's Unlicense, Python's PSF license, Mutagen's GPL source and the other component licenses. The aggregate is not described as entirely Unlicense. Native machine tests and exact-source host tests are documented in `qa/closure_online/README.md` in the delivery root.

Primary sources: [yt-dlp](https://github.com/yt-dlp/yt-dlp), [PythonVista](https://github.com/adang1345/PythonVista), [QuickJS-NG](https://github.com/quickjs-ng/quickjs), [Microsoft Universal CRT update](https://support.microsoft.com/en-us/topic/update-for-universal-c-runtime-in-windows-c0514201-7fe6-95a3-b0a5-287930f3560c).
