#!/usr/bin/env python3
"""Does a LibVLC 3 engine behave as VLC Modern expects? Plays a generated clip (file, web address, HLS) with the current engine and
with the new one, and compares what happened. Usage: libvlc_play_test.py ENGINE_DIR CURRENT_ENGINE_DIR WORK_DIR
Exit 0 = everything the current engine does, the new one does too. 3 = something stopped working. No window, no sound, only 127.0.0.1."""
import http.server, math, os, re, struct, subprocess, sys, threading
from pathlib import Path

HERE = Path(__file__).resolve().parent
CSC = Path(os.environ['WINDIR']) / 'Microsoft.NET/Framework/v4.0.30319/csc.exe'


class Web(http.server.SimpleHTTPRequestHandler):
    """static files with byte ranges, as film servers send them"""
    protocol_version = 'HTTP/1.1'
    def log_message(self, *a): pass
    def do_GET(self):
        p = Path(self.directory) / Path(self.path.split('?')[0]).name
        if not p.is_file(): self.send_response(404); self.send_header('Content-Length', '0'); self.end_headers(); return
        data = p.read_bytes(); n = len(data); m = re.match(r'bytes=(\d+)-(\d*)', self.headers.get('Range', ''))
        a, b = (int(m[1]), min(int(m[2] or n - 1), n - 1)) if m else (0, n - 1)
        self.send_response(206 if m else 200); self.send_header('Accept-Ranges', 'bytes'); self.send_header('Content-Length', str(b - a + 1))
        if m: self.send_header('Content-Range', f'bytes {a}-{b}/{n}')
        self.send_header('Content-Type', {'.m3u8': 'application/vnd.apple.mpegurl', '.ts': 'video/mp2t'}.get(p.suffix, 'video/mp4')); self.end_headers()
        try: self.wfile.write(data[a:b + 1])
        except OSError: pass


def clip(work):
    w, h = 320, 240; uv = bytes([128]) * (w * h // 2)
    (work / 'clip.y4m').write_bytes(f'YUV4MPEG2 W{w} H{h} F25:1 Ip A1:1 C420jpeg\n'.encode() + b''.join(b'FRAME\n' + bytes([round(16 + .8 * n)]) * (w * h) + uv for n in range(250)))
    pcm = b''.join(struct.pack('<hh', v, v) for v in (int(9000 * math.sin(i * 440 * 2 * math.pi / 44100)) for i in range(441000)))
    (work / 'clip.wav').write_bytes(b'RIFF' + struct.pack('<I', 36 + len(pcm)) + b'WAVEfmt ' + struct.pack('<IHHIIHH', 16, 1, 2, 44100, 176400, 4, 16) + b'data' + struct.pack('<I', len(pcm)) + pcm)
    (work / 'words.srt').write_text('1\n00:00:00,500 --> 00:00:09,500\nTest\n', encoding='utf-8')


def run(exe, engine, work):
    work.mkdir(parents=True, exist_ok=True); clip(work)
    for p in work.glob('live*'): p.unlink()
    # (a player that hangs up in the middle is normal)
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), lambda *a: Web(*a, directory=str(work))); server.daemon_threads = True; server.handle_error = lambda *a: None
    threading.Thread(target=server.serve_forever, daemon=True).start()
    p = subprocess.Popen([str(exe), str(engine), str(work), f'http://127.0.0.1:{server.server_port}/'], stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=work, creationflags=subprocess.CREATE_NO_WINDOW)
    try: out, err = p.communicate(timeout=150)
    except subprocess.TimeoutExpired: p.kill(); out, err = p.communicate(); err += b' (stopped answering)'
    server.shutdown()
    seen = {r[0]: (r[1] == 'ok', r[2]) for l in out.decode('utf-8', 'replace').splitlines() if len(r := l.split('\t')) == 3}
    if 'shut down' not in seen: seen['ran to the end'] = (False, f'exit {p.returncode & 0xffffffff:#x} after "{list(seen)[-1] if seen else "nothing"}" {err.decode("utf-8", "replace").strip()[-300:]}')
    else: seen['ran to the end'] = (p.returncode in (0, 1), f'exit {p.returncode}')
    return seen


def main():
    new, current, work = (Path(x).resolve() for x in sys.argv[1:4]); work.mkdir(parents=True, exist_ok=True); exe = work / 'libvlc_play_test.exe'
    r = subprocess.run([str(CSC), '/nologo', '/platform:x86', '/optimize', '/warn:0', f'/out:{exe}', str(HERE / 'libvlc_play_test.cs')], capture_output=True, text=True)
    if r.returncode: raise SystemExit(r.stdout + r.stderr)
    got = {}
    jobs = [threading.Thread(target=lambda k=k, d=d: got.__setitem__(k, run(exe, d, work / k))) for k, d in (('current', current), ('new', new))]
    for j in jobs: j.start()
    for j in jobs: j.join()
    bad = []
    for name in dict.fromkeys([*got['new'], *got['current']]):
        ok, seen = got['new'].get(name, (False, 'not reached')); was, before = got['current'].get(name, (False, 'not reached'))
        if not ok and was: bad.append(name)
        print(f"  {'ok  ' if ok else 'LOST' if was else 'same'} {name}: {seen}" + ('' if ok else f'   (current engine: {before})'))
    print(f'WORKS: {len(got["new"])} checks, nothing the current engine does was lost' if not bad else f'LOST WITH THIS ENGINE: {", ".join(bad)}')
    return 3 if bad else 0


if __name__ == '__main__': sys.exit(main())
