#!/usr/bin/env python3
"""Create a verified optional offline pack; never append it to VLCModern.exe.

Run on an internet-connected computer, extract the resulting ZIP on the target
computer, then select YouTube playback components and hold Shift while clicking
Synchronize. The app verifies the pinned hash and CPU of both files again.
"""
from __future__ import annotations
import argparse
import hashlib
import json
from pathlib import Path
import struct
import tempfile
import zipfile
from build_win7_runtime import obtain
from update_runtime_pins import generate


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--channel', choices=['win7', 'modern'], required=True)
    ap.add_argument('--arch', choices=['x86', 'x64', 'arm64'], required=True)
    ap.add_argument('--output', type=Path, required=True)
    ap.add_argument('--cache', type=Path)
    args = ap.parse_args()
    if args.channel == 'win7' and args.arch == 'arm64':
        ap.error('No Windows 7 ARM64 runtime exists')
    project = Path(__file__).resolve().parents[2]
    lock = json.loads((project / 'runtime/youtube/runtime-lock.json').read_text(encoding='utf-8'))
    generate(lock)  # validate reviewed policy before downloading anything
    keys = {f'{args.channel}-{args.arch}', 'quickjs-ng-x86'}
    assets = [a for a in lock['assets'] if a['key'] in keys]
    assert len(assets) == 2
    args.output.parent.mkdir(parents=True, exist_ok=True)
    if args.output.exists():
        raise FileExistsError('Refusing to replace an existing offline pack')
    with tempfile.TemporaryDirectory(prefix='vlc-offline-pack-') as scratch:
        cache = args.cache or Path(scratch)
        cache.mkdir(parents=True, exist_ok=True)
        downloaded = []
        for asset in assets:
            entry = dict(asset, name=asset['key'] + '.exe')
            path = obtain(entry, cache)
            data = path.read_bytes()
            pe = struct.unpack_from('<I', data, 0x3C)[0]
            expected = {'x86': 0x14C, 'x64': 0x8664, 'arm64': 0xAA64}[asset['architecture']]
            assert data[:2] == b'MZ' and data[pe:pe + 4] == b'PE\0\0'
            assert struct.unpack_from('<H', data, pe + 4)[0] == expected
            downloaded.append((asset, path))
        temp = Path(scratch) / 'pack.zip'
        with zipfile.ZipFile(temp, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=1) as archive:
            for asset, path in downloaded:
                archive.write(path, asset['key'] + '.exe')
            for notice in ['THIRD_PARTY_LICENSES_YTDLP.txt', 'LICENSE_QUICKJS_NG.txt', 'README_AR.md']:
                archive.write(project / 'runtime/youtube' / notice, notice)
            archive.writestr('PACK_INFO.json', json.dumps({'schema': 1, 'assets': assets,
                'trust': 'Informational manifest only. VLC Modern uses its compiled SHA256 pins.'}, indent=2))
        # Opening with xb avoids a race that could overwrite a user file.
        with args.output.open('xb') as dst, temp.open('rb') as src:
            while chunk := src.read(1024 * 1024):
                dst.write(chunk)
    digest = hashlib.sha256(args.output.read_bytes()).hexdigest()
    print(json.dumps({'path': str(args.output.resolve()), 'bytes': args.output.stat().st_size,
                      'sha256': digest, 'windows_runtime_test': 'NOT_RUN'}))


if __name__ == '__main__':
    main()
