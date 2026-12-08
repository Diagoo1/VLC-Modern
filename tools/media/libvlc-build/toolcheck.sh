#!/bin/bash
for t in gcc g++ make autoconf automake libtool libtoolize pkg-config nasm yasm python3 wget curl flex bison autopoint gettext m4 cmake ninja i686-w64-mingw32-gcc git xz bzip2 patch tar unzip; do
  printf "%-22s %s\n" "$t" "$(command -v $t || echo MISSING)"; done
gcc --version | head -1; autoconf --version | head -1; automake --version | head -1