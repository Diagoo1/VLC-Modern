#!/usr/bin/env python3
"""Prepare an optional, pinned official VLC 3 playback runtime; never execute it.

The complete publisher ZIP is retained for provenance. Extraction rejects links,
path traversal, duplicates and overlarge packages. The application still performs
its own manifest, architecture, OS and ABI checks before choosing this runtime.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import shutil
import stat
import urllib.request
import zipfile

from package_runtime import emit, safe_name

VERSION = '3.0.24'
PINS = {
    'x86': ('win32', 81365541, '8511356afd680817f3aea624c63032d0936f3d77b2175fb36c8fc16adf9744e8'),
    'x64': ('win64', 82765861, 'fcf30850371ad10c9373cc4f0f4501e7dee49e3e9ae9f20c72fb2661a1ca6323'),
}


def digest(path: Path) -> str:
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def prepare(arch: str, output: Path, cache: Path) -> dict:
    platform, length, expected = PINS[arch]
    filename = f'vlc-{VERSION}-{platform}.zip'
    url = f'https://download.videolan.org/pub/videolan/vlc/{VERSION}/{platform}/{filename}'
    cache.mkdir(parents=True, exist_ok=True)
    archive = cache / filename
    if not archive.exists() or archive.stat().st_size != length or digest(archive) != expected:
        temporary = cache / (filename + '.part')
        try:
            count = 0
            with urllib.request.urlopen(url, timeout=90) as response, temporary.open('wb') as stream:
                while data := response.read(1024 * 1024):
                    count += len(data)
                    if count > length:
                        raise ValueError('Publisher archive exceeds its pinned size')
                    stream.write(data)
            if count != length or digest(temporary) != expected:
                raise ValueError('Publisher archive SHA256 or size mismatch')
            temporary.replace(archive)
        finally:
            temporary.unlink(missing_ok=True)
    destination = output / f'vlc-{VERSION}-{arch}'
    if destination.exists():
        raise FileExistsError(f'Refusing to overwrite an existing package: {destination}')
    destination.mkdir(parents=True)
    try:
        seen = set()
        total = 0
        with zipfile.ZipFile(archive) as package:
            for entry in package.infolist():
                path = PurePosixPath(entry.filename)
                if path.is_absolute() or not path.parts or path.parts[0] != f'vlc-{VERSION}':
                    raise ValueError('Unexpected publisher archive root')
                if entry.is_dir():
                    continue
                relative = PurePosixPath(*path.parts[1:]).as_posix()
                mode = entry.external_attr >> 16
                total += entry.file_size
                if (not safe_name(relative) or relative.casefold() in seen or
                        stat.S_ISLNK(mode) or total > 512 * 1024 * 1024 or
                        entry.file_size > 256 * 1024 * 1024 or len(seen) >= 4094):
                    raise ValueError(f'Unsafe or excessive publisher archive entry: {relative}')
                seen.add(relative.casefold())
                target = destination.joinpath(*PurePosixPath(relative).parts)
                target.parent.mkdir(parents=True, exist_ok=True)
                with package.open(entry) as source, target.open('xb') as stream:
                    shutil.copyfileobj(source, stream, 1024 * 1024)
        provenance = {
            'publisher': 'VideoLAN', 'version': VERSION, 'architecture': arch,
            'archive_url': url, 'archive_sha256': expected, 'archive_bytes': length,
            'checksum_url': url + '.sha256',
            'corresponding_source_url': f'https://download.videolan.org/pub/videolan/vlc/{VERSION}/vlc-{VERSION}.tar.xz',
            'license': 'VideoLAN upstream licenses; see COPYING.txt and bundled publisher notices',
            'contents': 'Complete publisher ZIP, with provenance and an application manifest added; no binary modified.',
            'minimum_windows': '6.1.7601',
            'validation': 'Archive SHA256 and PE architecture inspected. Windows/Delphi execution is NOT_RUN.',
        }
        (destination / 'RUNTIME_PROVENANCE.json').write_text(json.dumps(provenance, indent=2) + '\n', encoding='utf-8')
        manifest = emit(destination, 'playback', f'videolan-vlc-{VERSION}-{arch}', VERSION, url,
                        provenance['license'], '6.1.7601')
        output.mkdir(parents=True, exist_ok=True)
        result_zip = output / f'VLCModern_LibVLC_{VERSION}_{arch}.zip'
        with zipfile.ZipFile(result_zip, 'x', zipfile.ZIP_DEFLATED, compresslevel=6) as package:
            for path in sorted(destination.rglob('*')):
                if path.is_file():
                    package.write(path, (Path(destination.name) / path.relative_to(destination)).as_posix())
        return {'architecture': arch, 'directory': str(destination.resolve()),
                'zip': str(result_zip.resolve()), 'zip_bytes': result_zip.stat().st_size,
                'zip_sha256': digest(result_zip), **manifest, **provenance}
    except Exception:
        shutil.rmtree(destination)
        raise


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--arch', choices=PINS, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--cache', type=Path, required=True)
    args = parser.parse_args()
    print(json.dumps(prepare(args.arch, args.output.resolve(), args.cache.resolve()), indent=2))


if __name__ == '__main__':
    main()
