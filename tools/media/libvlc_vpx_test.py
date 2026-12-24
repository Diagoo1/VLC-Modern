#!/usr/bin/env python3
"""Encode a generated clip to VP8 and VP9 with the package's own vlc.exe, decode it again with the VPx plugin and compare
the picture with the original. Usage: libvlc_vpx_test.py PACKAGE_DIR WORK_DIR   (no window, no user settings)"""
import subprocess, sys
from pathlib import Path
pkg, work = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(); work.mkdir(parents=True, exist_ok=True)
W, H, N, LAG = 320, 240, 100, 26; frames = []   # VP9 keeps up to 25 frames back and VLC does not flush them
for n in range(N):
    y = bytes(((x + 4 * n) % 256) // 2 + r // 3 + 16 for r in range(H) for x in range(W))
    frames.append(y + bytes([100]) * (W * H // 4) + bytes([150]) * (W * H // 4))
clip = work / 'clip.y4m'
clip.write_bytes(f'YUV4MPEG2 W{W} H{H} F25:1 Ip A1:1 C420jpeg\n'.encode() + b''.join(b'FRAME\n' + f for f in frames))
def vlc(src, sout, *more):
    r = subprocess.run([str(pkg / 'vlc.exe'), '-I', 'dummy', '--dummy-quiet', '--ignore-config', '--no-one-instance', '--no-media-library', *more,
                        str(src), '--sout', sout, 'vlc://quit'], cwd=pkg, timeout=60, capture_output=True)
    if r.returncode: raise SystemExit(f'vlc.exe exit {r.returncode}')
def path(p): return str(p).replace('\\', '/')
for fourcc, name in (('VP80', b'V_VP8'), ('VP90', b'V_VP9')):
    webm, raw = work / f'{fourcc}.webm', work / f'{fourcc}.yuv'
    for p in (webm, raw): p.unlink(missing_ok=True)
    vlc(clip, f"#transcode{{vcodec={fourcc},vb=2000,venc=vpx}}:std{{access=file,mux=webm,dst='{path(webm)}'}}")
    if not webm.is_file() or name not in webm.read_bytes(): raise SystemExit(f'{fourcc}: nothing encoded')
    vlc(webm, f"#transcode{{vcodec=I420}}:std{{access=file,mux=dummy,dst='{path(raw)}'}}", '--codec=vpx,none')
    data = raw.read_bytes() if raw.is_file() else b''; size = W * H * 3 // 2; got = len(data) // size
    if got < N - LAG: raise SystemExit(f'{fourcc}: {got} of {N} frames decoded')
    mid = data[got // 2 * size:][:W * H]
    err = min(sum(abs(a - b) for a, b in zip(mid[::7], f[:W * H:7])) / len(mid[::7]) for f in frames)
    if err > 8: raise SystemExit(f'{fourcc}: decoded picture differs from the original ({err:.1f})')
    print(f'{fourcc}: {got}/{N} frames, mean difference {err:.2f} of 255')
