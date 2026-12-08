#!/usr/bin/env python3
"""Acquire exact pinned source archives or Linux cross-build dependencies.

No latest-version query, administrator install, source execution or system edit.
Debian package extraction needs dpkg-deb. The host also needs Python 3, Perl,
make, bash, pkg-config and the ordinary Linux runtime libraries used by GCC.
"""
from __future__ import annotations
import argparse, hashlib, json, pathlib, re, shutil, subprocess, urllib.parse, urllib.request

HERE = pathlib.Path(__file__).resolve().parent

def digest(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()

def fetch(url, path, size, sha):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() and path.stat().st_size == size and digest(path) == sha:
        return
    stage = path.with_name(path.name + '.partial')
    try:
        request = urllib.request.Request(url, headers={'User-Agent': 'VLCModern-pinned-build'})
        with urllib.request.urlopen(request, timeout=45) as response, stage.open('xb') as dest:
            final = urllib.parse.urlsplit(response.url)
            if final.scheme != 'https' or final.hostname not in {
                'ffmpeg.org', 'github.com', 'codeload.github.com', 'deb.debian.org'}:
                raise ValueError('Unapproved source redirect')
            count = 0
            while chunk := response.read(1024 * 1024):
                count += len(chunk)
                if count > size:
                    raise ValueError('Pinned source size exceeded')
                dest.write(chunk)
        if stage.stat().st_size != size or digest(stage) != sha:
            raise ValueError('Pinned source hash or size mismatch')
        stage.replace(path)
    finally:
        stage.unlink(missing_ok=True)

def relocate_autotools(root):
    usr = root / 'usr'
    paths = list((usr / 'bin').glob('*')) + [usr / 'share/autoconf/autom4te.cfg']
    # Package-provided Perl/shell/config files contain fixed Debian data paths.
    # Replace only the original path, once; never edit ELF executables.
    mapping = {prefix: str(usr / prefix.removeprefix('/usr/')) for prefix in (
        '/usr/share/autoconf', '/usr/share/automake-1.17',
        '/usr/share/aclocal-1.17', '/usr/share/aclocal', '/usr/share/libtool')}
    for path in paths:
        if not path.is_file() or path.is_symlink():
            continue
        raw = path.read_bytes()
        if raw.startswith(b'\x7fELF') or b'\x00' in raw:
            continue
        text = raw.decode('utf-8')
        pattern = '|'.join(re.escape(value) for value in sorted(mapping, key=len, reverse=True))
        text = re.sub(pattern, lambda match: mapping[match.group(0)], text)
        if text.encode() != raw:
            path.write_text(text, encoding='utf-8')

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('kind', choices=['sources', 'toolchain'])
    parser.add_argument('--output', type=pathlib.Path, required=True)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    if args.kind == 'sources':
        lock = json.loads((HERE / 'win7-build-lock.json').read_text())
        for item in lock['sources']:
            fetch(item['url'], output / item['name'], item['size'], item['sha256'])
            print(item['id'], 'verified', flush=True)
    else:
        if not shutil.which('dpkg-deb'):
            raise SystemExit('dpkg-deb is required for local package extraction')
        lock = json.loads((HERE / 'build-host-lock.json').read_text())
        for group, items in lock['groups'].items():
            folder = output / group
            extracted = folder / 'extracted'
            if extracted.exists():
                raise SystemExit('Choose a fresh toolchain output folder; refusing to modify existing tools')
            for item in items:
                archive = folder / pathlib.PurePosixPath(item['Filename']).name
                fetch(lock['source'] + item['Filename'], archive, int(item['Size']), item['SHA256'])
                subprocess.run(['dpkg-deb', '-x', str(archive), str(extracted)], check=True)
                print(item['Package'], item['Version'], 'verified/extracted', flush=True)
            if group == 'host':
                relocate_autotools(extracted)
        (output / 'BUILD-TOOLS-RECEIPT.json').write_text(json.dumps(lock, indent=2) + '\n')

if __name__ == '__main__':
    main()
