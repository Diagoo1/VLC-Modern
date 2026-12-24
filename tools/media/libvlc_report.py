#!/usr/bin/env python3
"""Will the program work with another LibVLC? Compares what the program uses with the public headers of both versions, and,
when a package is given, with its real exports, option names and plugins.
Usage: libvlc_report.py SOURCE REF CACHE [--package DIR --current RUNTIME_DIR] [--brief] [--json OUT] [--port DIR]
--port writes what a port needs: port.md (each point, its places in the code, old and new form) and port.inc (Delphi declarations).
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


PASCAL = {'void *': 'Pointer', 'char *': 'PAnsiChar', 'char **': 'PPAnsiChar', 'int': 'Integer', 'unsigned': 'Cardinal', 'unsigned int': 'Cardinal', 'unsigned *': 'PCardinal', 'unsigned int *': 'PCardinal',
          'int *': 'PInteger', 'bool': 'Boolean', 'bool *': 'PBoolean', 'float': 'Single', 'double': 'Double', 'libvlc_time_t': 'Int64', 'int64_t': 'Int64', 'uint64_t': 'UInt64', 'uint32_t': 'Cardinal', 'uint64_t *': 'Pointer',
          'size_t': 'NativeUInt', 'size_t *': 'PNativeUInt', 'ssize_t': 'NativeInt', 'ptrdiff_t': 'NativeInt', 'void **': 'PPointer', 'uintptr_t': 'NativeUInt', 'unsigned char *': 'PByte', 'uint8_t *': 'PByte'}


def split(params):   # commas outside brackets
    out, depth, cur = [], 0, ''
    for c in params:
        depth += (c == '(') - (c == ')')
        if c == ',' and not depth: out.append(cur); cur = ''
        else: cur += c
    return [x.strip() for x in out + [cur] if x.strip() not in ('', 'void')]


def pascal_type(c, enums):
    c = re.sub(r'\b(const|struct|enum|LIBVLC_API|LIBVLC_DEPRECATED)\b', ' ', c); c = re.sub(r'\s*\*', '*', re.sub(r'\s+', ' ', c)).strip(); stars = c.count('*'); name = c.rstrip('*').strip(); c = name + (' ' + '*' * stars if stars else '')
    if c in PASCAL: return PASCAL[c]
    if name in enums and not stars: return 'Integer {%s}' % name
    if re.fullmatch(r'libvlc_\w+_t', name) and stars == 1 and name not in enums: return 'Pointer {P%s}' % name
    return ('Pointer {%s}' if stars or name.endswith('_cb') else 'Integer {%s: check the size}') % c


def pascal(name, ret, params, enums, sep=': '):
    args = []
    for i, a in enumerate(split(params)):
        if m := re.fullmatch(r'(.*?\(\s*\*)\s*(\w+)\s*\).*', a, re.S): args.append(f'{m[2]}: Pointer {{callback}}'); continue
        m = re.fullmatch(r'(.*?[\s*])(\w+)\s*(\[\w*\])?', a, re.S)
        if not m or re.fullmatch(r'\s*(const|struct|enum)?\s*', m[1]) or a in PASCAL: n, c = f'p{i + 1}', a
        else: n, c = m[2], m[1] + ('*' if m[3] else '')
        if n.lower() in ('type', 'var', 'on', 'in', 'to', 'end', 'set', 'array', 'file', 'string', 'label', 'unit', 'object', 'out', 'program', 'function'): n += '_'
        args.append(f'{n}: {pascal_type(c, enums)}')
    r = pascal_type(ret, enums) if re.sub(r'\b(LIBVLC_API|LIBVLC_DEPRECATED)\b|\s', '', ret) != 'void' else ''
    return f"{name}{sep}{'function' if r else 'procedure'}{'(' + '; '.join(args) + ')' if args else ''}{': ' + r if r else ''}; cdecl;"


def port(out, src, result, old, new):
    out.mkdir(parents=True, exist_ok=True); decl = lambda t: {m[2]: (bare(m[1]), bare(m[3])) for m in re.finditer(r'((?:LIBVLC_API|LIBVLC_DEPRECATED)[^;{}/]*?)\b(libvlc_\w+)\s*\(([^;{}]*)\)\s*;', re.sub(r'/\*.*?\*/', '', t, flags=re.S))}
    od, nd = decl(old), decl(new); clean = re.sub(r'/\*.*?\*/|//[^\n]*', '', new, flags=re.S); enums = {n for m in re.finditer(r'\benum\s*(\w*)\s*\{[^{}]*\}\s*(\w*)\s*;', clean) for n in m.groups() if n} | set(re.findall(r'typedef\s+enum\s+\w+\s+(\w+)\s*;', clean))
    code = {p: p.read_text(encoding='utf-8', errors='ignore').splitlines() for p in sorted((src / 'src').rglob('*.pas'))}
    want, md = {}, [f"# Moving to LibVLC {result['ref']} (our declarations follow {result['bindings']})", '', 'Work through the points; port.inc has the new declarations for `src/core/LibVLC.pas`. When done, set `bindings` in `tools/media/libvlc-runtime.json`.', '']
    points = {}
    for i in result['issues']: points.setdefault(i['name'], []).append(i)
    for n, l in points.items():
        g = l[0]['guide'] or {}; md += [f"## {n} [{', '.join(i['kind'] for i in l)}]", g.get('do', 'Not in the guide yet: study it, then add it to libvlc-guide.json.'), '']
        for u in dict.fromkeys(([n] if n in nd else []) + g.get('use', [])):
            if u in nd: want[u] = nd[u]
        c = lambda d, k: f"{re.sub(r'LIBVLC_(API|DEPRECATED) *', '', d[k][0])} {k}({d[k][1]})"
        rows = ([f'- was: `{c(od, n)}`'] if n in od else []) + [f'- now: `{c(nd, u)}`' for u in dict.fromkeys([n] + g.get('use', [])) if u in nd] + [f"- {i['detail']}" for i in l if i['detail'] and i['kind'] != 'changed']
        at = [f"{p.relative_to(src).as_posix()}:{k}" for p, ls in code.items() for k, s in enumerate(ls, 1) if re.search(rf'\b{re.escape(n)}\b', s)]
        md += rows + ([f"- in our code: {', '.join(at)}"] if at else []) + ['']
    # the callback tables those functions take
    tables = []
    for t in sorted({x for r, p in want.values() for x in re.findall(r'\b(libvlc_\w+_cbs)\b', p)}):
        if m := re.search(rf'struct\s+{t}\s*\{{(.*?)\n\}}', clean, re.S):
            rows = []
            for f in m[1].split(';'):
                f = bare(f)
                if x := re.fullmatch(r'(.*?)\(\s*\*\s*(\w+)\s*\)\s*\((.*)\)', f, re.S): rows.append('    ' + pascal(x[2], x[1], x[3], enums))
                elif x := re.fullmatch(r'(.+?)\s*(\w+)', f, re.S): rows.append(f'    {x[2]}: {pascal_type(x[1], enums)};')
            tables += [f'  T{t} = record // must stay alive as long as LibVLC uses it; version = 0', *rows, '  end;']
    inc = [f"// Made by libvlc_report.py --port from the headers of LibVLC {result['ref']}. A start for src/core/LibVLC.pas: look at each Pointer {{...}}.", *(['type', *tables] if tables else []), 'var'] + ['  ' + pascal(n, r, p, enums) for n, (r, p) in sorted(want.items())]
    (out / 'port.md').write_text('\n'.join(md), encoding='utf-8'); (out / 'port.inc').write_text('\n'.join(inc) + '\n', encoding='utf-8')


def main():
    a = argparse.ArgumentParser(); a.add_argument('source', type=Path); a.add_argument('ref'); a.add_argument('cache', type=Path)
    a.add_argument('--package', type=Path); a.add_argument('--current', type=Path); a.add_argument('--brief', action='store_true'); a.add_argument('--json', type=Path); a.add_argument('--port', type=Path)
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
    if a.port and issues: port(a.port, a.source, result, headers(base, a.cache), headers(a.ref, a.cache))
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
