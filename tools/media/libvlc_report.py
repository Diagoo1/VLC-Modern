#!/usr/bin/env python3
"""Will the program work with another LibVLC? Compares what the program uses with the public headers of both versions, and,
when a package is given, with its real exports, option names and plugins.
Usage: libvlc_report.py SOURCE REF CACHE [--package DIR --current RUNTIME_DIR] [--brief] [--json OUT]
Exit 0 = fits, 3 = the program must be ported first (each point is explained by libvlc-guide.json, or marked as new).
The version the Delphi declarations follow is 'bindings' in libvlc-runtime.json: change it when LibVLC.pas is ported."""
import argparse, json, os, re, sys, urllib.request
from pathlib import Path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pe_exports as pe

RAW = 'https://raw.githubusercontent.com/videolan/vlc/{}/include/vlc/{}'
UNITS = (('ms', r'\b(?:ms|milliseconds?)\b'), ('us', r'\b(?:us|µs|microseconds?)\b'))
ALIAS = {'int64_t': 'libvlc_time_t', 'unsigned int': 'int', 'unsigned': 'int'}


def headers(ref, cache):
    folder = cache / f'headers-{ref}'; todo, text = ['vlc.h'], {}
    folder.mkdir(parents=True, exist_ok=True)
    while todo:
        n = todo.pop()
        if n in text or n == 'libvlc_version.h': continue
        p = folder / n
        if not p.exists():
            with urllib.request.urlopen(RAW.format(ref, n), timeout=60) as r: p.write_bytes(r.read(1 << 22))
        text[n] = p.read_text(encoding='utf-8')
        todo += re.findall(r'#\s*include\s+[<"](?:vlc/)?((?:libvlc\w*|deprecated)\.h)[">]', text[n])
    return '\n'.join(text.values())


def units(t): return '/'.join(u for u, p in UNITS if re.search(p, t))
def bare(t): return re.sub(r'\s+', ' ', re.sub(r'/\*.*?\*/|//[^\n]*', ' ', t, flags=re.S)).strip()
def ctype(t, param):
    t = re.sub(r'\b(struct|enum|LIBVLC_API|LIBVLC_DEPRECATED)\b', ' ', t); t = re.sub(r'\s+', ' ', t.replace('*', ' * ')).strip()
    if param and re.search(r'[\w*] \w+$', t) and t not in ALIAS: t = t.rsplit(' ', 1)[0]
    return ALIAS.get(t, t)


def api(text):
    """functions {name: (return, [parameters], unit)}, types {name: (body, unit)}, constants {name: value}"""
    funcs, types, consts = {}, {}, {}
    for m in re.finditer(r'(/\*(?:(?!\*/).)*\*/\s*)?((?:LIBVLC_API|LIBVLC_DEPRECATED)[^;{}/]*?)\b(libvlc_\w+)\s*\(([^;{}]*)\)\s*;', text, re.S):
        args = [ctype(a, True) for a in bare(m[4]).split(',')]
        funcs[m[3]] = (ctype(bare(m[2]), False), [] if args in ([''], ['void']) else args, units(m[1] or ''))
    clean = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    for m in re.finditer(r'\b(struct|enum)\s*(\w*)\s*\{((?:[^{}]|\{[^{}]*\})*)\}\s*(\w*)\s*;', text):
        body = bare(m[3])
        for n in {m[2], m[4]} - {''}: types[n] = (m[1] == 'enum' or re.sub(r'\b(struct|enum)\b|\s', '', body).rstrip(','), units(m[3]))
        if m[1] == 'enum':
            v = -1
            for item in body.split(','):
                k, _, val = map(str.strip, item.partition('='))
                if not k: continue
                try: v = int(val, 0) if val else v + 1
                except ValueError: v = consts.get(val)
                consts[k] = v
                if v is None: break
    return funcs, types, consts


def program(src):
    """names the program binds {name: places used}, type and constant names it mirrors, option names it passes"""
    files = [p for d in ('src', 'native') for p in (src / d).rglob('*') if p.suffix.lower() in ('.pas', '.inc', '.cpp')]
    text = {p: p.read_text(encoding='utf-8', errors='ignore') for p in files}
    everything = '\n'.join(text.values()); calls = '\n'.join(t for p, t in text.items() if p.name != 'LibVLC.pas')
    names = set(re.findall(r"['\"]((?:libvlc|var|vlc|config|module|input|vout|aout|playlist)_[A-Za-z0-9_]+)['\"]", everything))
    used = re.findall(r'\blibvlc_\w+', calls); count = {n: used.count(n) for n in names}
    types = set(re.findall(r'\blibvlc_\w+_t\b', text[src / 'src/core/LibVLC.pas'])) | {'libvlc_media_stats_t'}
    consts = set(re.findall(r'\blibvlc_(?:[A-Z]\w*|adjust_\w+|track_\w+|meta_\w+)', text[src / 'src/core/LibVLC.pas']))
    opts = {n: pre for pre, n in re.findall(r"'(--|:)(?:no-)?([a-z][a-z0-9-]{2,})(?==|')", everything)}
    return count, types, consts, opts


def runtime_strings(root):
    out = set()
    for p in [root / 'libvlccore.dll', *(root / 'plugins').rglob('*.dll')]: out |= {m.decode() for m in re.findall(rb'\0([a-z][a-z0-9-]{2,60})(?=\0)', p.read_bytes())}
    return out


def main():
    a = argparse.ArgumentParser(); a.add_argument('source', type=Path); a.add_argument('ref'); a.add_argument('cache', type=Path)
    a.add_argument('--package', type=Path); a.add_argument('--current', type=Path); a.add_argument('--brief', action='store_true'); a.add_argument('--json', type=Path)
    a = a.parse_args(); here = Path(__file__).parent
    base = json.loads((here / 'libvlc-runtime.json').read_text(encoding='utf-8'))['bindings']
    guide = json.loads((here / 'libvlc-guide.json').read_text(encoding='utf-8'))
    (of, ot, oc), (nf, nt, nc) = api(headers(base, a.cache)), api(headers(a.ref, a.cache))
    names, types, consts, opts = program(a.source)
    exports = {n for d in ('libvlc.dll', 'libvlccore.dll') for n in pe.exports(str(a.package / d))} if a.package else None
    major = lambda ref, c: c.get('libvlc_Stopping') is not None
    issues, notes = [], []

    for n in sorted(names):
        if not n.startswith('libvlc_'):   # private libvlccore function: no header promises anything about it
            if exports is not None and n not in exports: issues.append((n, 'removed', 'private function'))
            elif major(a.ref, nc) != major(base, oc): issues.append((n, 'private', 'private function, may behave differently'))
        elif n not in nf or (exports is not None and n not in exports): issues.append((n, 'removed', ''))
        elif n in of:
            (r1, p1, u1), (r2, p2, u2) = of[n], nf[n]
            if p1 != p2 or (r1 != r2 and r1 != 'void'): issues.append((n, 'changed', f"{r1} ({', '.join(p1)})  ->  {r2} ({', '.join(p2)})"))
            if u1 and u2 and u1 != u2: issues.append((n, 'unit', f'{u1} -> {u2}'))
    for n in sorted(types & set(ot)):
        if n not in nt: issues.append((n, 'type removed', ''))
        elif ot[n] != nt[n]:   # (an enum counts through its values, below)
            if ot[n][0] != nt[n][0]: issues.append((n, 'type changed', ''))
            elif ot[n][1] and nt[n][1]: issues.append((n, 'unit', f'{ot[n][1]} -> {nt[n][1]}'))
    for n in sorted(consts & set(oc)):
        if n not in nc: issues.append((n, 'value removed', ''))
        elif oc[n] != nc[n]: issues.append((n, 'value changed', f'{oc[n]} -> {nc[n]}'))
    if a.package and a.current:
        have, will = runtime_strings(a.current), runtime_strings(a.package)
        for n in sorted(set(opts) & have - will):   # an unknown '--option' makes libvlc_new fail; an unknown ':option' is ignored
            (issues if opts[n] == '--' else notes).append((opts[n] + n, 'option removed', ''))
        lite = re.findall(r'lib\w+_plugin\.dll', (a.source / 'installer/prepare-lite.ps1').read_text(encoding='utf-8'))
        there = {p.name for p in (a.package / 'plugins').rglob('*.dll')}
        for n in sorted(set(lite) - there): issues.append((n, 'plugin removed', 'installer/prepare-lite.ps1 needs it'))

    known = {k: v for k, v in guide.items() if k != 'note'}
    def advice(n): return known.get(n)
    fresh = [i for i in issues + notes if not advice(i[0])]
    broken = [f'{n}: {r}' for n, *_ in issues if advice(n) for r in advice(n).get('use', []) if r not in nf]
    result = {'ref': a.ref, 'bindings': base, 'fits': not issues, 'issues': [dict(zip(('name', 'kind', 'detail'), i)) | {'places': names.get(i[0], 0), 'guide': advice(i[0])} for i in issues],
              'notes': [i[0] for i in notes], 'not_in_guide': [i[0] for i in fresh], 'guide_out_of_date': broken}
    if a.json: a.json.write_text(json.dumps(result, indent=1, ensure_ascii=False) + '\n', encoding='utf-8')
    if a.brief: print(json.dumps({'fits': not issues, 'issues': len({i[0] for i in issues}), 'not_in_guide': len(fresh), 'guide_out_of_date': len(broken)}))
    else:
        print(f'program uses {len(names)} functions, declared for LibVLC {base}; compared with {a.ref}')
        for n, kind, detail in issues + notes:
            g = advice(n) or {}
            print(f"  {n} [{kind}]" + (f" used in {names[n]} places" if names.get(n) else '') + (f'\n      {detail}' if detail else ''))
            print('      -> ' + ((' + '.join(g['use']) + ': ' if g.get('use') else '') + g['do'] if g else 'NOT IN THE GUIDE: study it and add it to libvlc-guide.json'))
        for b in broken: print('  guide names a function this version does not have: ' + b)
        print('FITS: the program works with this version as it is' if not issues else f'PORTING NEEDED: {len(issues)} points, {len(fresh)} not in the guide')
    return 0 if not issues else 3


if __name__ == '__main__': sys.exit(main())
