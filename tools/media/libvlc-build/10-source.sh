#!/bin/bash
# Step 1: unpack official source (checksum-verified) into the distro.
set -euo pipefail
VER=${VLC_VERSION:-3.0.24}; B=${VLC_WORK:-/mnt/d/VLCModern/Build/libvlc-$VER}; W=/root/vlcbuild
mkdir -p $W; cd $B/sources && sha256sum -c SHA256SUMS
cd $W; rm -rf vlc-$VER; tar xf $B/sources/vlc-$VER.tar.xz
