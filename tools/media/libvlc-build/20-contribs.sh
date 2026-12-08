#!/bin/bash
# Step 2: VLC contribs needed by libvlccore (nls, update-check) and libvpx_plugin; sources fetched and SHA512-checked by VLC's contrib system.
set -euo pipefail
VER=${VLC_VERSION:-3.0.24}; W=/root/vlcbuild/vlc-$VER
FL="-D__MSVCRT_VERSION__=0x700 -D_WIN32_WINNT=0x0502 -DWINVER=0x0502"
export CFLAGS="$FL" CXXFLAGS="$FL" CPPFLAGS="$FL"
cd $W/contrib; mkdir -p win32; cd win32
../bootstrap --host=i686-w64-mingw32 --build=x86_64-pc-linux-gnu
make -j6 .gettext .gcrypt .vpx
ls ../i686-w64-mingw32/lib/ | grep -E 'libintl|libgcrypt|libgpg|libvpx|libiconv|libxml' 