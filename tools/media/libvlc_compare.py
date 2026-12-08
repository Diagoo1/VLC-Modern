#!/usr/bin/env python3
"""Three-way LibVLC comparison: official OLD zip, project runtime folder, official NEW zip.

Usage: libvlc_compare.py OLD.zip RUNTIME_DIR NEW.zip OUT.json
Only LibVLC payload is compared: libvlc.dll, libvlccore.dll and plugins/**.
Reports whether the project runtime is byte-identical to the official OLD release
(i.e. no private VLC modifications) and what changes in NEW.
"""
import hashlib, json, sys, zipfile, struct
from pathlib import Path, PurePosixPath


def payload(rel):
    r = rel.lower()
    return r in ('libvlc.dll', 'libvlccore.dll') or r.startswith('plugins/')


def zip_index(path):
    out = {}
    with zipfile.ZipFile(path) as z:
        for e in z.infolist():
            if e.is_dir(): continue
            rel = PurePosixPath(*PurePosixPath(e.filename).parts[1:]).as_posix()
            if payload(rel) and not rel.endswith('plugins.dat'):
                data = z.read(e)
                out[rel.lower()] = (hashlib.sha256(data).hexdigest(), len(data), pe_machine(data))
    return out


def dir_index(root):
    out = {}
    for p in Path(root).rglob('*'):
        if p.is_file():
            rel = p.relative_to(root).as_posix()
            if payload(rel) and not rel.endswith('plugins.dat'):
                data = p.read_bytes()
                out[rel.lower()] = (hashlib.sha256(data).hexdigest(), len(data), pe_machine(data))
    return out


def pe_machine(data):
    try:
        off = struct.unpack_from('<I', data, 0x3C)[0]
        return hex(struct.unpack_from('<H', data, off + 4)[0]) if data[off:off + 4] == b'PE\0\0' else None
    except Exception:
        return None


def main():
    old, cur, new = zip_index(sys.argv[1]), dir_index(sys.argv[2]), zip_index(sys.argv[3])
    r = {
        'current_vs_official_old': {
            'identical': sorted(k for k in cur if k in old and cur[k][0] == old[k][0]),
            'modified': sorted(k for k in cur if k in old and cur[k][0] != old[k][0]),
            'extra_in_current': sorted(k for k in cur if k not in old),
            'missing_from_current': sorted(k for k in old if k not in cur),
        },
        'old_vs_new': {
            'unchanged': sorted(k for k in old if k in new and old[k][0] == new[k][0]),
            'changed': sorted(k for k in old if k in new and old[k][0] != new[k][0]),
            'removed_in_new': sorted(k for k in old if k not in new),
            'added_in_new': sorted(k for k in new if k not in old),
        },
        'machines': {'old': sorted({v[2] for v in old.values()}, key=str), 'current': sorted({v[2] for v in cur.values()}, key=str),
                     'new': sorted({v[2] for v in new.values()}, key=str)},
        'counts': {'old': len(old), 'current': len(cur), 'new': len(new)},
        'core': {k: {'old': old.get(k, [None])[0], 'current': cur.get(k, [None])[0], 'new': new.get(k, [None])[0]}
                 for k in ('libvlc.dll', 'libvlccore.dll')},
    }
    Path(sys.argv[4]).write_text(json.dumps(r, indent=1), encoding='utf-8')
    a, b = r['current_vs_official_old'], r['old_vs_new']
    print(json.dumps({'counts': r['counts'], 'machines': r['machines'],
                      'current_identical': len(a['identical']), 'current_modified': a['modified'],
                      'current_extra': a['extra_in_current'], 'current_missing': a['missing_from_current'],
                      'new_changed': len(b['changed']), 'new_unchanged': len(b['unchanged']),
                      'new_removed': b['removed_in_new'], 'new_added': b['added_in_new']}, indent=1))


if __name__ == '__main__':
    main()
