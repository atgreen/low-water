#!/bin/sh
# SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
# SPDX-License-Identifier: GPL-3.0-or-later
# Extract the Fedora MinGW-w64 cross compiler and SDL3 for Windows into
# build/mingw-sysroot without root, like the Linux sysroot in docs/multigr8.md.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
[ -x build/mingw-sysroot/usr/bin/x86_64-w64-mingw32-gcc ] &&
    [ -f build/mingw-sysroot/usr/x86_64-w64-mingw32/sys-root/mingw/bin/SDL3.dll ] && exit 0
mkdir -p build/mingw-rpms build/mingw-sysroot
dnf --setopt="persistdir=$PWD/build/dnf/state" \
    --setopt="system_cachedir=$PWD/build/dnf/system" \
    --setopt="cachedir=$PWD/build/dnf/cache" \
    --setopt="*.sslcacert=${CURL_CA_BUNDLE:-/etc/pki/tls/certs/ca-bundle.crt}" \
    --disablerepo=fedora-cisco-openh264 download --resolve --destdir=build/mingw-rpms \
    mingw64-gcc mingw64-SDL3
for package in build/mingw-rpms/mingw*.rpm; do
    rpm2archive -n - < "$package" | tar -C build/mingw-sysroot -xf -
done
echo "MinGW-w64 toolchain ready in build/mingw-sysroot"
