#!/usr/bin/env python3
"""Prepare/build our own Win7 yt-dlp runtime from pinned upstream source.

Build on Windows 7 SP1 with KB2533623/KB3063858 (or its superseding servicing
update). All tools live in --work; nothing is installed system-wide. PythonVista
is an explicit third-party CPython compatibility runtime. This recipe has NOT
been executed on Windows in the source-review environment. It emits a candidate,
never overwrites the shipping runtime pins, and never publishes a release.
"""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request
import zipfile

MAX_UNPACKED = 512 * 1024 * 1024


def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def obtain(asset: dict, cache: Path) -> Path:
    target = cache / asset['name']
    if target.exists() and target.stat().st_size == asset['size'] and sha(target) == asset['sha256']:
        return target
    if not asset['url'].startswith('https://github.com/') or not (
            '/releases/download/' in asset['url'] or
            ('/archive/' in asset['url'] and asset.get('commit') and
             asset['url'].endswith('/' + asset['commit'] + '.tar.gz'))):
        raise ValueError('Build input is not a pinned GitHub release or commit archive')
    fd, temp_name = tempfile.mkstemp(prefix=asset['name'] + '-', dir=cache)
    temp = Path(temp_name)
    try:
        deadline = time.monotonic() + 180
        size = 0
        with os.fdopen(fd, 'wb') as output, urllib.request.urlopen(asset['url'], timeout=15) as source:
            while chunk := source.read(256 * 1024):
                size += len(chunk)
                if size > asset['size'] or time.monotonic() >= deadline:
                    raise RuntimeError('Pinned build download size/deadline exceeded')
                output.write(chunk)
        if size != asset['size'] or sha(temp) != asset['sha256']:
            raise RuntimeError('Pinned build input SHA256 verification failed')
        os.replace(temp, target)
    finally:
        temp.unlink(missing_ok=True)
    return target


def relative(name: str) -> Path:
    name = name.replace('\\', '/')
    parts = PurePosixPath(name).parts
    if not parts or name.startswith('/') or any(p in ('.', '..') or ':' in p for p in parts):
        raise ValueError('Unsafe build archive path')
    return Path(*parts)


def extract_zip(source: Path, target: Path) -> None:
    with zipfile.ZipFile(source) as archive:
        total = 0
        for member in archive.infolist():
            path = target / relative(member.filename)
            if (member.external_attr >> 16) & 0o170000 == 0o120000:
                raise ValueError('Archive symlinks are not accepted')
            total += member.file_size
            if total > MAX_UNPACKED:
                raise ValueError('Build archive is too large')
            if member.is_dir():
                path.mkdir(parents=True, exist_ok=True)
            else:
                path.parent.mkdir(parents=True, exist_ok=True)
                with archive.open(member) as src, path.open('wb') as out:
                    shutil.copyfileobj(src, out)


def extract_tar(source: Path, target: Path) -> None:
    with tarfile.open(source, 'r:gz') as archive:
        total = 0
        for member in archive:
            path = target / relative(member.name)
            if member.isdir():
                path.mkdir(parents=True, exist_ok=True)
                continue
            if not member.isfile():
                raise ValueError('Build source archive contains a link or special file')
            total += member.size
            if total > MAX_UNPACKED:
                raise ValueError('Build source archive is too large')
            path.parent.mkdir(parents=True, exist_ok=True)
            with archive.extractfile(member) as src, path.open('wb') as out:
                shutil.copyfileobj(src, out)


def run(python: Path, arguments: list[str], cwd: Path, env: dict, timeout: int = 900) -> None:
    subprocess.run([str(python), *arguments], cwd=cwd, env=env, check=True, timeout=timeout)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--arch', choices=['x86', 'x64'], required=True)
    ap.add_argument('--work', type=Path, required=True)
    ap.add_argument('--cache', type=Path)
    ap.add_argument('--prepare-only', action='store_true')
    ap.add_argument('--allow-newer-build-host', action='store_true', help='Build remains unverified for Windows 7')
    args = ap.parse_args()
    lock = json.loads(Path(__file__).with_name('build-lock.json').read_text(encoding='utf-8'))
    work = args.work.resolve()
    work.mkdir(parents=True, exist_ok=False)
    cache = (args.cache or work / 'downloads').resolve()
    cache.mkdir(parents=True, exist_ok=True)
    python_archive = obtain(lock['python'][args.arch], cache)
    source_archive = obtain(lock['yt_dlp_source'], cache)
    extract_zip(python_archive, work / 'python')
    extract_tar(source_archive, work / 'source')
    roots = list((work / 'source').glob('*/bundle/pyinstaller.py'))
    if len(roots) != 1:
        raise RuntimeError('Pinned source has no unique build entry point')
    source = roots[0].parents[1]
    python = work / 'python/tools/python.exe'
    if not python.exists() or not (python.parent / 'api-ms-win-core-path-l1-1-0.dll').exists():
        raise RuntimeError('Win7 CPython compatibility files are incomplete')
    provenance = {'arch': args.arch, 'inputs': lock, 'status': 'PREPARED_NOT_BUILT',
                  'native_windows7_smoke': 'NOT_RUN', 'byte_reproducibility': 'NOT_VERIFIED'}
    receipt = work / 'build-receipt.json'
    receipt.write_text(json.dumps(provenance, indent=2) + '\n', encoding='utf-8')
    if args.prepare_only:
        print('Prepared pinned inputs; Windows build NOT_RUN:', work)
        return
    if sys.platform != 'win32':
        raise RuntimeError('Native Windows is required; use --prepare-only on this host')
    version = sys.getwindowsversion()
    if not args.allow_newer_build_host and not (version.major == 6 and version.minor == 1 and version.service_pack_major >= 1):
        raise RuntimeError('Use a serviced Windows 7 SP1 VM to build the compatibility artifact')
    env = os.environ.copy()
    for key in ['PYTHONHOME', 'PYTHONPATH', 'PYTHONSTARTUP', 'PIP_CONFIG_FILE']:
        env.pop(key, None)
    env['PYTHONNOUSERSITE'] = '1'
    env['PIP_CONFIG_FILE'] = os.devnull
    env['PIP_DISABLE_PIP_VERSION_CHECK'] = '1'
    run(python, ['-I', '-m', 'ensurepip', '--upgrade'], source, env)
    for requirement in ['pip.txt', f'win-{args.arch}-pyinstaller.txt', 'default.txt']:
        run(python, ['-I', '-m', 'pip', 'install', '--isolated', '--require-hashes',
            '--only-binary=:all:', '-r', str(source / 'bundle/requirements' / requirement)], source, env)
    # No curl-cffi binary dependency in this lean build; core extractor, EJS,
    # verified TLS/certifi, and ordinary HTTPS/HLS playback remain available.
    run(python, ['devscripts/make_lazy_extractors.py'], source, env)
    shim = python.parent / 'api-ms-win-core-path-l1-1-0.dll'
    run(python, ['-m', 'bundle.pyinstaller', '--clean', '--noupx',
        '--add-binary', str(shim) + ';.'], source, env)
    binary = source / 'dist' / ('yt-dlp_x86.exe' if args.arch == 'x86' else 'yt-dlp.exe')
    if not binary.exists():
        raise RuntimeError('Build produced no resolver binary')
    out = work / 'candidate'
    out.mkdir()
    shutil.copy2(binary, out / 'yt-dlp.exe')
    shutil.copy2(source / 'THIRD_PARTY_LICENSES.txt', out / 'THIRD_PARTY_LICENSES.txt')
    run(python, ['-m', 'pip', 'freeze', '--all'], source, env)
    subprocess.run([str(out / 'yt-dlp.exe'), '--ignore-config', '--no-plugin-dirs', '--no-update', '--version'],
                   env=env, check=True, timeout=30)
    provenance.update(status='BUILT_VERSION_CHECK_PASSED', size=binary.stat().st_size, sha256=sha(binary),
                      native_windows7_smoke='PLAYBACK_NOT_RUN')
    receipt.write_text(json.dumps(provenance, indent=2) + '\n', encoding='utf-8')
    print('Built candidate only. Run acceptance matrix before promoting a new runtime pin:', out)


if __name__ == '__main__':
    main()
