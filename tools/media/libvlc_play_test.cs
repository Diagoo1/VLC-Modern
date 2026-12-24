// Plays with a LibVLC 3 engine the way VLC Modern does and prints one line per check: name <tab> ok|FAIL <tab> what was seen.
// Built and started by libvlc_play_test.py. Uses memory for picture and sound: no window, nothing heard.
// Arguments: RUNTIME_DIR WORK_DIR HTTP_BASE   In WORK_DIR: clip.y4m (picture n of 250 has brightness 16 + 0.8 n, 25 per second), clip.wav, words.srt
using System; using System.Diagnostics; using System.IO; using System.Runtime.InteropServices; using System.Text; using System.Threading;
static class T {
  const string L = "libvlc"; const CallingConvention C = CallingConvention.Cdecl;
  [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr LoadLibraryExW(string f, IntPtr z, int flags);
  [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern bool SetDllDirectoryW(string d);
  [DllImport("libvlccore", CallingConvention = C)] static extern int var_SetChecked(IntPtr o, byte[] name, int type, long value);
  [DllImport(L, CallingConvention = C)] static extern IntPtr libvlc_get_version();
  [DllImport(L, CallingConvention = C)] static extern IntPtr libvlc_new(int n, IntPtr[] a);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_release(IntPtr i);
  [DllImport(L, CallingConvention = C)] static extern IntPtr libvlc_media_new_path(IntPtr i, byte[] p);
  [DllImport(L, CallingConvention = C)] static extern IntPtr libvlc_media_new_location(IntPtr i, byte[] p);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_media_add_option(IntPtr m, byte[] o);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_media_release(IntPtr m);
  [DllImport(L, CallingConvention = C)] static extern uint libvlc_media_tracks_get(IntPtr m, out IntPtr t);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_media_tracks_release(IntPtr t, uint n);
  [DllImport(L, CallingConvention = C)] static extern IntPtr libvlc_media_player_new_from_media(IntPtr m);
  [DllImport(L, CallingConvention = C)] static extern IntPtr libvlc_media_player_get_media(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_media_player_release(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern int libvlc_media_player_play(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_media_player_stop(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_media_player_set_pause(IntPtr p, int on);
  [DllImport(L, CallingConvention = C)] static extern int libvlc_media_player_get_state(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern long libvlc_media_player_get_length(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern long libvlc_media_player_get_time(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_media_player_set_time(IntPtr p, long t);
  [DllImport(L, CallingConvention = C)] static extern float libvlc_media_player_get_position(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern int libvlc_media_player_is_seekable(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern int libvlc_media_player_set_rate(IntPtr p, float r);
  [DllImport(L, CallingConvention = C)] static extern int libvlc_media_player_add_slave(IntPtr p, int type, byte[] uri, [MarshalAs(UnmanagedType.I1)] bool select);
  [DllImport(L, CallingConvention = C)] static extern int libvlc_audio_get_track_count(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern int libvlc_video_get_spu_count(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern int libvlc_video_get_spu(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern int libvlc_video_get_size(IntPtr p, uint n, out uint w, out uint h);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_video_set_adjust_int(IntPtr p, uint o, int v);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_video_set_adjust_float(IntPtr p, uint o, float v);
  [DllImport(L, CallingConvention = C)] static extern IntPtr libvlc_audio_equalizer_new();
  [DllImport(L, CallingConvention = C)] static extern int libvlc_audio_equalizer_set_preamp(IntPtr e, float v);
  [DllImport(L, CallingConvention = C)] static extern int libvlc_media_player_set_equalizer(IntPtr p, IntPtr e);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_audio_equalizer_release(IntPtr e);
  [DllImport(L, CallingConvention = C)] static extern IntPtr libvlc_media_player_event_manager(IntPtr p);
  [DllImport(L, CallingConvention = C)] static extern int libvlc_event_attach(IntPtr m, int type, EventCb f, IntPtr o);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_video_set_callbacks(IntPtr p, LockCb l, IntPtr u, IntPtr d, IntPtr o);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_video_set_format(IntPtr p, byte[] chroma, uint w, uint h, uint pitch);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_audio_set_callbacks(IntPtr p, PlayCb f, IntPtr a, IntPtr b, IntPtr c, IntPtr d, IntPtr o);
  [DllImport(L, CallingConvention = C)] static extern void libvlc_audio_set_format(IntPtr p, byte[] f, uint rate, uint ch);
  [UnmanagedFunctionPointer(C)] delegate IntPtr LockCb(IntPtr o, IntPtr planes);
  [UnmanagedFunctionPointer(C)] delegate void PlayCb(IntPtr o, IntPtr samples, uint n, long pts);
  [UnmanagedFunctionPointer(C)] delegate void EventCb(IntPtr e, IntPtr o);
  const int W = 160, H = 120, Playing = 3, Paused = 4, Ended = 6, Error = 7;
  static IntPtr pixels = Marshal.AllocHGlobal(W * H * 4 + 64), vlc; static double loud; static int sounds, ended, clock;
  static LockCb onLock = (o, planes) => { Marshal.WriteIntPtr(planes, new IntPtr((pixels.ToInt64() + 31) & ~31L)); return IntPtr.Zero; };
  static PlayCb onPlay = (o, s, n, pts) => { double e = 0; for (int i = 0; i < n * 2; i += 7) { double v = Marshal.ReadInt16(s, i * 2) / 32768.0; e += v * v; } loud = Math.Sqrt(e / (n * 2 / 7 + 1)); sounds++; };
  static EventCb onEnd = (e, o) => ended++, onClock = (e, o) => clock++;
  static byte[] U(string s) { return Encoding.UTF8.GetBytes(s + "\0"); }
  static bool all = true;
  static void Check(string name, bool ok, string seen) { all &= ok; Console.WriteLine(name + "\t" + (ok ? "ok" : "FAIL") + "\t" + seen); Console.Out.Flush(); }
  static bool Wait(int ms, Func<bool> f) { var w = Stopwatch.StartNew(); while (w.ElapsedMilliseconds < ms) { if (f()) return true; Thread.Sleep(15); } return f(); }
  // which second of the clip is on the picture, from its brightness
  static double Shown() { int at = (int)((pixels.ToInt64() + 31) & ~31L) + (W * 20 + W / 2) * 4; return Marshal.ReadByte((IntPtr)at) * 219.0 / 255 / 0.8 / 25; }
  static IntPtr Open(string what, params string[] options) {
    var m = what.Contains("://") ? libvlc_media_new_location(vlc, U(what)) : libvlc_media_new_path(vlc, U(what)); foreach (var o in options) libvlc_media_add_option(m, U(o));
    var p = libvlc_media_player_new_from_media(m); libvlc_media_release(m); libvlc_video_set_format(p, U("RV32"), W, H, W * 4); libvlc_video_set_callbacks(p, onLock, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
    libvlc_audio_set_format(p, U("S16N"), 44100, 2); libvlc_audio_set_callbacks(p, onPlay, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero); for (int i = 0; i < W * H * 4 + 64; i += 4) Marshal.WriteInt32(pixels, i, 0); loud = 0; sounds = 0; ended = 0; clock = 0; return p; }
  static void Close(IntPtr p) { libvlc_media_player_stop(p); libvlc_media_player_release(p); }
  static bool Runs(IntPtr p) { return libvlc_media_player_play(p) == 0 && Wait(12000, () => libvlc_media_player_get_state(p) == Playing && libvlc_media_player_get_time(p) > 150); }
  static bool Seek(IntPtr p, long to, out double pic) { libvlc_media_player_set_time(p, to); bool ok = Wait(5000, () => Math.Abs(Shown() - to / 1000.0) < .8 && Math.Abs(libvlc_media_player_get_time(p) - to) < 900); pic = Shown(); return ok; }
  static bool Convert(string work, string sout) { var p = Open(work + "\\clip.y4m", ":input-slave=" + new Uri(work + "\\clip.wav").AbsoluteUri, ":sout=" + sout, ":sout-mux-caching=5000");
    libvlc_media_player_play(p); bool ok = Wait(20000, () => libvlc_media_player_get_state(p) >= Ended) && libvlc_media_player_get_state(p) == Ended; Close(p); return ok; }

  static int Main(string[] a) {
    string dir = Path.GetFullPath(a[0]), work = Path.GetFullPath(a[1]), web = a[2]; SetDllDirectoryW(dir);
    foreach (var d in new[] { "libvlccore.dll", "libvlc.dll" }) if (LoadLibraryExW(Path.Combine(dir, d), IntPtr.Zero, 8) == IntPtr.Zero) { Check("load " + d, false, "Windows error " + Marshal.GetLastWin32Error()); return 1; }
    string version = Marshal.PtrToStringAnsi(libvlc_get_version()); if (!version.StartsWith("3.")) { Check("version", false, version + ": this test speaks LibVLC 3"); return 1; }
    // the start options of PlayerSettings.pas: one unknown name makes the start fail
    var o = new[] { "--quiet", "--no-video-title-show", "--no-snapshot-preview", "--no-mouse-events", "--no-osd", "--ignore-config", "--swscale-mode=2", "--sub-margin=0", "--no-freetype-bold", "--freetype-rel-fontsize=16", "--freetype-color=16777215", "--freetype-outline-thickness=4", "--freetype-shadow-opacity=128", "--freetype-background-opacity=0", "--d3d11-hdr-mode=never" };
    var args = Array.ConvertAll(o, s => { var b = U(s); var m = Marshal.AllocHGlobal(b.Length); Marshal.Copy(b, 0, m, b.Length); return m; });
    vlc = libvlc_new(args.Length, args); Check("start with our options", vlc != IntPtr.Zero, version); if (vlc == IntPtr.Zero) return 1;

    string mp4 = work + "\\clip.mp4"; File.Delete(mp4); const string code = "#transcode{vcodec=h264,venc=x264{keyint=25,preset=ultrafast},vb=600,acodec=mp4a,ab=128,channels=2,samplerate=44100}:std{";
    bool made = Convert(work, code + "access=file,mux=mp4,dst='" + mp4.Replace('\\', '/') + "'}"); Check("convert to MP4", made && File.Exists(mp4) && new FileInfo(mp4).Length > 20000, File.Exists(mp4) ? new FileInfo(mp4).Length / 1024 + " KB" : "no file"); if (!File.Exists(mp4)) return 1;
    string w = work.Replace('\\', '/'); made = Convert(work, code + "access=livehttp{seglen=2,delsegs=false,numsegs=0,index='" + w + "/live.m3u8',index-url='" + web + "live-###.ts'},mux=ts{use-key-frames},dst='" + w + "/live-###.ts'}"); Check("convert to HLS", made && File.Exists(work + "\\live.m3u8"), Directory.GetFiles(work, "live-*.ts").Length + " parts");

    double pic; var p = Open(mp4); var em = libvlc_media_player_event_manager(p); libvlc_event_attach(em, 0x109, onEnd, IntPtr.Zero); libvlc_event_attach(em, 0x10B, onClock, IntPtr.Zero);
    bool run = Runs(p); Check("play", run, "state " + libvlc_media_player_get_state(p)); if (!run) return 1;
    long len = libvlc_media_player_get_length(p); Check("length in milliseconds", len > 9500 && len < 10600, len.ToString());
    long t0 = libvlc_media_player_get_time(p); Thread.Sleep(1500); long dt = libvlc_media_player_get_time(p) - t0; Check("time runs at normal speed", dt > 1000 && dt < 2000, dt + " ms in 1500");
    Check("time events", clock > 2, clock + " events"); Check("picture", Shown() > .8, "second " + Shown().ToString("0.0")); Check("sound", sounds > 5 && loud > .05, "level " + loud.ToString("0.000"));
    uint x, y; int sz = libvlc_video_get_size(p, 0, out x, out y); Check("picture size", sz == 0 && x == 320 && y == 240, x + "x" + y);
    Check("sound tracks", libvlc_audio_get_track_count(p) == 2, libvlc_audio_get_track_count(p) + " with 'off'"); { var m = libvlc_media_player_get_media(p); IntPtr t; uint n = libvlc_media_tracks_get(m, out t); Check("track list", n == 2, n + " tracks"); if (n > 0) libvlc_media_tracks_release(t, n); libvlc_media_release(m); }
    Check("can seek", libvlc_media_player_is_seekable(p) != 0, ""); bool sk = Seek(p, 6000, out pic); Check("seek forward shows the right picture", sk, "asked 6.0, picture " + pic.ToString("0.0") + ", time " + libvlc_media_player_get_time(p)); sk = Seek(p, 1500, out pic); Check("seek back shows the right picture", sk, "asked 1.5, picture " + pic.ToString("0.0"));
    libvlc_media_player_set_pause(p, 1); Wait(3000, () => libvlc_media_player_get_state(p) == Paused); Thread.Sleep(300); t0 = libvlc_media_player_get_time(p); Thread.Sleep(700); dt = libvlc_media_player_get_time(p) - t0; Check("pause", libvlc_media_player_get_state(p) == Paused && dt == 0, "moved " + dt + " ms"); libvlc_media_player_set_pause(p, 0); Check("resume", Wait(3000, () => libvlc_media_player_get_time(p) > t0 + 200), "");
    libvlc_media_player_set_rate(p, 2); Thread.Sleep(600); t0 = libvlc_media_player_get_time(p); Thread.Sleep(1200); dt = libvlc_media_player_get_time(p) - t0; Check("double speed", dt > 1700 && dt < 3300, dt + " ms in 1200"); libvlc_media_player_set_rate(p, 1);
    Seek(p, 1500, out pic); Thread.Sleep(500); double l0 = loud; var eq = libvlc_audio_equalizer_new(); libvlc_audio_equalizer_set_preamp(eq, -18); libvlc_media_player_set_equalizer(p, eq); Check("equalizer while playing", Wait(3000, () => loud < l0 * .6), l0.ToString("0.000") + " -> " + loud.ToString("0.000")); libvlc_media_player_set_equalizer(p, IntPtr.Zero); libvlc_audio_equalizer_release(eq); Wait(2000, () => loud > l0 * .8);
    Seek(p, 3000, out pic); libvlc_media_player_set_pause(p, 0); libvlc_video_set_adjust_int(p, 0, 1); libvlc_video_set_adjust_float(p, 2, 1.6f); Check("picture adjustment while playing", Wait(3000, () => Shown() - libvlc_media_player_get_time(p) / 1000.0 > 1), "brightness 1.6: " + Shown().ToString("0.0") + " at " + (libvlc_media_player_get_time(p) / 1000.0).ToString("0.0")); libvlc_video_set_adjust_int(p, 0, 0);
    libvlc_media_player_add_slave(p, 0, U(new Uri(work + "\\words.srt").AbsoluteUri), true); Check("add subtitles while playing", Wait(4000, () => libvlc_video_get_spu_count(p) == 2 && libvlc_video_get_spu(p) >= 0), libvlc_video_get_spu_count(p) + " with 'off'");
    libvlc_media_player_set_time(p, 9000); Check("end of film", Wait(6000, () => ended > 0 && libvlc_media_player_get_state(p) == Ended), "state " + libvlc_media_player_get_state(p) + ", events " + ended); var sw = Stopwatch.StartNew(); Close(p); Check("stop and close", sw.ElapsedMilliseconds < 3000, sw.ElapsedMilliseconds + " ms");

    // as MainForm does: the effect is set on the player before it plays; karaoke silences what both speakers share, here everything
    p = Open(mp4); var kv = U("karaoke"); var ks = Marshal.AllocHGlobal(kv.Length); Marshal.Copy(kv, 0, ks, kv.Length); int rc = var_SetChecked(p, U("audio-filter"), 0x40, ks.ToInt64()); run = Runs(p); Thread.Sleep(500); Check("sound effects", rc == 0 && run && sounds > 5 && loud < .02, "karaoke leaves " + loud.ToString("0.000")); Close(p);

    p = Open(web + "clip.mp4", ":http-user-agent=VLCModern-test", ":network-caching=300"); run = Runs(p); Check("web address", run, "state " + libvlc_media_player_get_state(p)); if (run) { sk = Seek(p, 6000, out pic); Check("seek on the web", sk, "asked 6.0, picture " + pic.ToString("0.0")); } sw = Stopwatch.StartNew(); Close(p); Check("stop on the web", sw.ElapsedMilliseconds < 3000, sw.ElapsedMilliseconds + " ms");
    p = Open(web + "live.m3u8", ":http-user-agent=VLCModern-test", ":network-caching=300"); run = Runs(p) && Wait(9000, () => Shown() > 4.6 && Shown() < 7 && loud > .05); Check("HLS stream (channels), over three parts", run, "picture " + Shown().ToString("0.0") + ", sound " + loud.ToString("0.000")); Close(p);
    p = Open(web + "missing.mp4"); libvlc_media_player_play(p); Check("dead address ends", Wait(8000, () => libvlc_media_player_get_state(p) >= Ended), "state " + libvlc_media_player_get_state(p)); Close(p);
    libvlc_release(vlc); Check("shut down", true, ""); return all ? 0 : 1;
  }
}
