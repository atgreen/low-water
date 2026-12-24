#!/bin/sh
# SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
# SPDX-License-Identifier: GPL-3.0-or-later
# Run in the release containers after installing curl and CA certificates.
set -eu
case "$1" in
    rpm)
        file=egcl-0.1.1-1.x86_64.rpm
        sha=71fb57ded919124970c15db8dacb7f0510efac7f6106a511d247819169c0ce6d
        ;;
    deb)
        file=egcl_0.1.1-1_amd64.deb
        sha=68b5963f1447fb994afa6a60506d38dd8286e4e37c14d09f76904d87d167f180
        ;;
    *) exit 2 ;;
esac
cd /tmp
curl -fsSL --retry 3 -o "$file" "https://github.com/atgreen/evergreen/releases/download/v0.1.1/$file"
echo "$sha  $file" | sha256sum -c -
case "$1" in
    rpm) dnf install -y "./$file" ;;
    deb) apt-get install -y "./$file" ;;
esac
egcl --version
