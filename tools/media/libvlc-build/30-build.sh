#!/bin/bash
# Step 3: configure (core-affecting options = official win32 configure.sh) and build libvlccore + libvpx_plugin only.
set -euo pipefail
VER=${VLC_VERSION:-3.0.24}; B=${VLC_WORK:-/mnt/d/VLCModern/Build/libvlc-$VER}; W=/root/vlcbuild/vlc-$VER; OUT=$B/out
FL="-D__MSVCRT_VERSION__=0x700 -D_WIN32_WINNT=0x0502 -DWINVER=0x0502"
export CFLAGS="$FL -g -O2" CXXFLAGS="$FL -g -O2" CPPFLAGS="$FL"
export PKG_CONFIG_LIBDIR=$W/contrib/i686-w64-mingw32/lib/pkgconfig
mkdir -p $W/win32 && cd $W/win32
if [ ! -f config.status ]; then
../configure --host=i686-w64-mingw32 --with-contrib=../contrib/i686-w64-mingw32 \
  --enable-sse --enable-mmx --enable-nls --enable-update-check --enable-vpx \
  --disable-vlc --disable-lua --disable-qt --disable-skins2 --disable-avcodec --disable-avformat --disable-swscale \
  --disable-postproc --disable-a52 --disable-mad --disable-dvdread --disable-dvdnav --disable-dbus --disable-notify \
  --disable-samplerate --disable-sdl-image --disable-taglib --disable-gnutls --disable-chromecast > ../../configure.log
fi
grep -E '^#define (ENABLE_NLS|UPDATE_CHECK|ENABLE_VLM|ENABLE_SOUT|HAVE_ICONV|CAN_COMPILE_SSE|CAN_COMPILE_MMX)' config.h
make -j6 -C compat >/dev/null
make -j6 -C src >/dev/null
make -C modules module.rc.lo >/dev/null
make -j6 -C modules libvpx_plugin.la >/dev/null
mkdir -p $OUT
cp src/.libs/libvlccore.dll $OUT/libvlccore.dll; cp modules/.libs/libvpx_plugin.dll $OUT/libvpx_plugin.dll
cp src/.libs/libvlccore.dll $OUT/libvlccore.debug.dll
i686-w64-mingw32-strip --strip-debug $OUT/libvlccore.dll $OUT/libvpx_plugin.dll
ls -l $OUT; grep -m1 'configured with\|^  \$ ' config.log | head -2
make -j6 -C lib >/dev/null
make -C bin vlc-cache-gen.exe >/dev/null && cp bin/.libs/vlc-cache-gen.exe $OUT/ 2>/dev/null || cp bin/vlc-cache-gen.exe $OUT/
