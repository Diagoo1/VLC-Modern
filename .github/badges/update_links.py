"""Points the README download buttons at the latest release. Standard library only."""
import json
import os
import pathlib
import re
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[2]
REPO = os.environ.get('GITHUB_REPOSITORY', 'Diagoo1/VLC-Modern')
NAMES = ('Setup-Full-Windows.exe', 'Portable-Full-Windows.zip',
         'Setup-Lite-Windows.exe', 'Portable-Lite-Windows.zip')


def latest():
    req = urllib.request.Request('https://api.github.com/repos/%s/releases/latest' % REPO,
                                 headers={'Accept': 'application/vnd.github+json', 'User-Agent': 'readme-links'})
    token = os.environ.get('GITHUB_TOKEN')
    if token:
        req.add_header('Authorization', 'Bearer ' + token)
    with urllib.request.urlopen(req, timeout=30) as res:
        return json.load(res)


def main():
    release = latest()
    tag = release['tag_name']
    have = {a['name'] for a in release['assets']}
    # a release that lacks one of the four packages must not break the buttons
    if not re.fullmatch(r'v\d+(\.\d+)+', tag) or not all('VLC-Modern-%s-%s' % (tag, n) in have for n in NAMES):
        print('left unchanged: %s has no complete set of packages' % tag)
        return
    for name in ('README.md', 'README_AR.md'):
        path = ROOT / name
        old = path.read_text(encoding='utf-8')
        new = re.sub(r'releases/download/v[\d.]+/VLC-Modern-v[\d.]+-', 'releases/download/%s/VLC-Modern-%s-' % (tag, tag), old)
        new = re.sub(r'(Get-FileHash \.\\VLC-Modern-)v[\d.]+-', lambda m: m.group(1) + tag + '-', new)
        if new != old:
            path.write_text(new, encoding='utf-8', newline='\n')
            print(name, '->', tag)


if __name__ == '__main__':
    main()
