#!/bin/bash
# Step 1: unpack official source (checksum-verified) into the distro and apply VLCModern patches.
set -euo pipefail
VER=${VLC_VERSION:-3.0.24}; B=${VLC_WORK:-/mnt/d/VLCModern/Build/libvlc-$VER}; W=/root/vlcbuild
mkdir -p $W; cd $B/sources && sha256sum -c SHA256SUMS
cd $W; rm -rf vlc-$VER; tar xf $B/sources/vlc-$VER.tar.xz
cd vlc-$VER
for p in $B/patches/*.patch; do patch -p1 --forward < "$p"; echo "applied $(basename $p)"; done
grep -n "pause.is_on && todisplay->date" src/video_output/video_output.c