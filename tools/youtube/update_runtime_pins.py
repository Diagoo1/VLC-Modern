#!/usr/bin/env python3
"""Validate a reviewed runtime lock and generate its Delphi constants.

This deliberately does not query /latest or silently promote a downloaded manifest.
The release owner/tag, size, SHA256, CPU, license and native smoke result must be
reviewed before editing runtime-lock.json. Changes become effective only in a new
VLC Modern build. No signing key or publisher account is needed to inspect it.
"""
from __future__ import annotations
import argparse
import json
import re
from pathlib import Path
from urllib.parse import urlsplit

NAMES = {
    'modern-x86': 'PinnedModernX86', 'modern-x64': 'PinnedModernX64',
    'modern-arm64': 'PinnedModernARM64', 'win7-x86': 'PinnedWin7X86',
    'win7-x64': 'PinnedWin7X64', 'quickjs-ng-x86': 'PinnedQuickJSX86',
}
MACHINES = {'x86': '014C', 'x64': '8664', 'arm64': 'AA64'}


def generate(lock: dict) -> str:
    assert lock['schema'] == 1, 'Unknown runtime lock schema'
    assets = lock['assets']
    assert {a['key'] for a in assets} == set(NAMES) and len(assets) == len(NAMES)
    lines = ['// Generated from runtime/youtube/runtime-lock.json; review/update with tools/youtube/update_runtime_pins.py.\nconst\n']
    for a in assets:
        url = urlsplit(a['url'])
        assert url.scheme == 'https' and url.hostname == 'github.com' and not url.username
        assert re.fullmatch(r'/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/releases/download/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+', url.path)
        assert '/latest/' not in url.path and not url.query and not url.fragment
        assert re.fullmatch(r'[a-zA-Z0-9_.-]{1,80}', a['version'])
        assert re.fullmatch(r'[0-9a-f]{64}', a['sha256'])
        assert 1024 < a['size'] <= 64 * 1024 * 1024
        assert a['architecture'] in MACHINES
        assert a['filename'] in ('yt-dlp.exe', 'qjs.exe')
        assert a['role'] == ('javascript' if a['filename'] == 'qjs.exe' else 'resolver')
        assert a['third_party_compatibility_build'] == a['key'].startswith('win7-')
        lines.extend([
            f"  {NAMES[a['key']]}: TPlatformRuntimeAsset = (\n",
            f"    Key: '{a['key']}'; Version: '{a['version']}';\n",
            f"    URL: '{a['url']}';\n",
            f"    SHA256: '{a['sha256']}'; FileName: '{a['filename']}';\n",
            f"    Size: {a['size']}; Machine: ${MACHINES[a['architecture']]}; CompatibilityBuild: {a['third_party_compatibility_build']});\n",
        ])
    return ''.join(lines)


def main() -> None:
    project = Path(__file__).resolve().parents[2]
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--lock', type=Path, default=project / 'runtime/youtube/runtime-lock.json')
    ap.add_argument('--output', type=Path, default=project / 'src/core/PlatformRuntimePins.inc')
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    result = generate(json.loads(args.lock.read_text(encoding='utf-8')))
    if args.check:
        assert args.output.read_text(encoding='utf-8') == result, 'Pins differ from reviewed runtime lock'
        print('PASS: runtime lock and compiled Delphi pins agree')
    else:
        args.output.write_text(result, encoding='utf-8')
        print('Generated', args.output)


if __name__ == '__main__':
    main()
