#!/usr/bin/env python3
"""What a new LibVLC brings, and what the program can do with it: VideoLAN's own notes, new plugins, options and functions.
Usage: libvlc_whatsnew.py SOURCE REF CACHE CURRENT_VERSION PACKAGE_DIR CURRENT_RUNTIME OUT.md   (prints a summary)"""
import re, sys, urllib.request
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import libvlc_report as rep

FREE, OURS, NO = 'comes by itself', 'needs a switch in the program', 'not for this program'
# what a plugin of each folder means for us
FOLDER = {'audio_filter': (OURS, 'add its name to the chain in PlayerSettings.pas (AudioOptions, AddFilter) and a switch in the audio settings'),
          'spatializer': (OURS, 'as an audio filter: PlayerSettings.pas, AudioOptions'), 'video_filter': (OURS, 'add it in PlayerSettings.pas (VideoFilters) and a switch in the picture settings'),
          'stream_out': (OURS, 'usable in Convert (ConvertForm.pas) and recording'), 'services_discovery': (OURS, 'a source of media for the library'),
          'codec': (FREE, 'more files play'), 'demux': (FREE, 'more files play'), 'packetizer': (FREE, 'more files play'), 'access': (FREE, 'more addresses open'), 'access_output': (FREE, ''), 'mux': (OURS, 'one more output type in Convert'),
          'video_output': (FREE, 'chosen automatically; name it in PlayerSettings.pas only to force it'), 'audio_output': (FREE, 'chosen automatically'), 'd3d11': (FREE, 'faster picture'), 'd3d9': (FREE, 'faster picture'), 'video_chroma': (FREE, ''), 'stream_filter': (FREE, 'streams'), 'stream_extractor': (FREE, 'archives'),
          'nvdec': (FREE, 'faster picture on NVIDIA'), 'x86': (FREE, ''), 'spu': (OURS, 'text or pictures over the film'), 'keystore': (FREE, ''), 'misc': (FREE, ''), 'meta_engine': (FREE, 'more tags and covers'), 'text_renderer': (FREE, 'subtitles')}
SECTION = ((r'interface|qt|macos|mac os|ios|android|skins|lua|web ?plugin|linux|unix|tvos|snap|flatpak|build|developer|translation|removed', NO), (r'libvlc', OURS), (r'video filter|audio filter|effects', OURS))
OTHER = r'\b(macOS|Mac OS|iOS|tvOS|Android|Linux|VAAPI|VDPAU|Wayland|X11|XCB|Qt|Skins|UWP|Flatpak|Snap|AudioToolbox|VideoToolbox|MediaCodec|PulseAudio|ALSA|Pipewire|OS/2|NPAPI|KDE|GNOME|ncurses|Raspberry|RISC-V|AArch64|ARM|SVE)\b'


def version(s): return tuple(map(int, re.findall(r'\d+', s)[:3]))


def notes(text, current):
    """[(section, note)] of every version after the current one"""
    out, take, section, body = [], False, '', None
    for line in text.splitlines() + ['']:
        if m := re.match(r'Changes between (\S+) and (\S+?):', line): take = version(m[2]) > version(current); section = ''; continue
        if not take or set(line) <= {'-', '='} and line: continue
        if m := re.match(r'\s{0,3}[*-]\s+(.*)', line): out.append([section, m[1].strip()])
        elif re.match(r'\s+\S', line) and out and out[-1][0] == section: out[-1][1] += ' ' + line.strip()
        elif re.match(r'\S.*:\s*$', line): section = line.strip().rstrip(':')
    return out


def brief(text):
    """{function: first sentence of its description}"""
    out = {}
    for m in re.finditer(r'/\*\*((?:(?!\*/).)*)\*/\s*(?:LIBVLC_API|LIBVLC_DEPRECATED)[^;{}/]*?\b(libvlc_\w+)\s*\(', text, re.S):
        d = ' '.join(x.strip(' *') for x in m[1].splitlines()).strip(); d = re.split(r'(?<=\.)\s|\\(?:param|return|note|warning|version|see|bug)|\s@\w+', re.sub(r'\\(brief|ref|c)\s*', '', d))[0]; out[m[2]] = d.strip()[:200]
    return out


def main():
    src, ref, cache, current, pkg, old, dest = Path(sys.argv[1]), sys.argv[2], Path(sys.argv[3]), sys.argv[4], Path(sys.argv[5]), Path(sys.argv[6]), Path(sys.argv[7])
    f = cache / f'headers-{ref}' / 'NEWS'; f.parent.mkdir(parents=True, exist_ok=True)
    if not f.exists():
        with urllib.request.urlopen(f'https://raw.githubusercontent.com/videolan/vlc/{ref}/NEWS', timeout=60) as r: f.write_bytes(r.read(1 << 22))
    news = {FREE: [], OURS: [], NO: []}
    for sec, n in notes(f.read_text(encoding='utf-8', errors='replace'), current):
        kind = FREE if re.match(r'(Fix|Improve|Update|Use)\b', n) and not re.search(OTHER, n) and not re.search(SECTION[0][0], sec, re.I) else NO if re.search(OTHER, n) and not re.search(r'windows|direct3d|d3d', n, re.I) else next((k for p, k in SECTION if re.search(p, sec, re.I)), FREE); news[kind].append(f'{sec}: {n}' if sec else n)
    plug = lambda d: {p.name: p.parent.name for p in (d / 'plugins').rglob('*.dll')}
    was, now = plug(old), plug(pkg); gained = {n: d for n, d in now.items() if n not in was}
    names = {p[3:-11].split('_')[0] for p in now if p.endswith('_plugin.dll')}
    opts = sorted(n for n in rep.runtime_strings(pkg) - rep.runtime_strings(old) if '-' in n and not n.endswith('-') and n.split('-')[0] in names | {'sub', 'audio', 'video', 'network', 'input'})
    base = rep.json.loads((Path(__file__).resolve().parent / 'libvlc-runtime.json').read_text(encoding='utf-8'))['bindings']
    ot, nt = rep.headers(base, cache), rep.headers(ref, cache); of, nf = rep.api(ot)[0], rep.api(nt)[0]; used = rep.program(src)[0]; about = brief(nt)
    guide = {u for k, v in rep.json.loads((Path(__file__).resolve().parent / 'libvlc-guide.json').read_text(encoding='utf-8')).items() if k != 'note' for u in v.get('use', [])}
    fresh = sorted(n for n in nf if n not in of); idle = sorted(n for n in nf if n in of and n not in used and not re.search(r'compatib|does nothing|nothing useful|always returns', about.get(n, ''), re.I) and re.search(rf'LIBVLC_API[^;/]*\b{n}\b', nt))
    md = [f'# What LibVLC {ref} brings (we are on {current})', '']
    for k in (FREE, OURS): md += [f"## VideoLAN's notes: {k}", *([f'- {x}' for x in news[k]] or ['- none']), '']
    md += ['## New plugins', *([f"- {n} ({d}): " + ': '.join(x for x in FOLDER.get(d, (NO, '')) if x) for n, d in sorted(gained.items(), key=lambda x: (x[1], x[0]))] or ['- none']), '', '## New options (names found in the files; for libvlc_new, or a media option with ":")', '- ' + (', '.join(opts) or 'none'), '']
    line = lambda n: f'- {n}: {about.get(n, "")}' + (' (used by the port guide)' if n in guide else '')
    md += ['## New functions (declare in LibVLC.pas as optional, so that an older engine still loads)', *(map(line, fresh) if fresh else ['- none']), '', '## Functions we could already use today and do not', *map(line, idle), '', f'## {NO}', *(f'- {x}' for x in news[NO]), '']
    dest.write_text('\n'.join(md), encoding='utf-8')
    print(f"  VideoLAN's notes: {len(news[FREE])} come by themselves, {len(news[OURS])} need a switch in the program, {len(news[NO])} are not for us")
    print(f'  new: {len(gained)} plugins, {len(opts)} options, {len(fresh)} functions')
    switch = [n[3:-11] for n, d in gained.items() if FOLDER.get(d, (NO,))[0] == OURS]
    if switch: print('  could become features: ' + ', '.join(sorted(switch)))
    if opts and len(opts) < 15: print('  new options: ' + ', '.join(opts))


if __name__ == '__main__': main()
