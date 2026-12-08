#!/bin/bash
# Step 0: toolchain inside the dedicated WSL distro "VLCModernBuild" (Ubuntu 24.04 official WSL rootfs).
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
VER=${VLC_VERSION:-3.0.24}; B=${VLC_WORK:-/mnt/d/VLCModern/Build/libvlc-$VER}; mkdir -p $B
apt-get update -qq
apt-get install -y -qq --no-install-recommends build-essential gcc-mingw-w64-i686 g++-mingw-w64-i686 mingw-w64-tools \
  autoconf automake libtool gettext autopoint pkg-config nasm yasm flex bison cmake ninja-build python3 wget curl \
  ca-certificates unzip bzip2 xz-utils patch git gperf help2man texinfo file >/dev/null
# VLC needs the posix thread model (winpthreads) only where its contribs ask for it; default win32 model like VideoLAN.
update-alternatives --set i686-w64-mingw32-gcc /usr/bin/i686-w64-mingw32-gcc-win32 >/dev/null
update-alternatives --set i686-w64-mingw32-g++ /usr/bin/i686-w64-mingw32-g++-win32 >/dev/null
apt-get clean
dpkg-query -W -f='${Package}=${Version}\n' gcc-mingw-w64-i686-win32 binutils-mingw-w64-i686 mingw-w64-i686-dev gcc autoconf automake libtool gettext nasm yasm pkg-config cmake > $B/TOOLCHAIN_VERSIONS.txt
i686-w64-mingw32-gcc --version | head -1 >> $B/TOOLCHAIN_VERSIONS.txt
cat $B/TOOLCHAIN_VERSIONS.txt