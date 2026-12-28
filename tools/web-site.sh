#!/bin/sh
# SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
# SPDX-License-Identifier: GPL-3.0-or-later
# Build the browser game: a directory for any static web server.
#
#   EGCL_SOURCE=DIR tools/web-site.sh [SITE]    (default: build/web/low-water)
#
# DIR is an Evergreen checkout (https://github.com/atgreen/evergreen) in which
# runtime/wasm/build.sh has run. Also needs Node 24 or later, and opusenc for
# the music. Most of the time goes to synthesizing the sound effects.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
source=$(cd "${EGCL_SOURCE:?set it to an Evergreen checkout}" && pwd)
runtime=$source/runtime/wasm
egcl=${EGCL_WASM:-$source/target/wasm64-unknown-unknown/release/egcl}
mkdir -p "${1:-$here/build/web/low-water}"
site=$(cd "${1:-$here/build/web/low-water}" && pwd)
image=$site/low-water
LOW_WATER_OUTPUT=$image node "$runtime/egcl.mjs" "$egcl" --no-init --load "$here/package.lisp" </dev/null
gzip -9 -f "$image"
cp -f "$here"/web/* "$site"
for file in web/worker.mjs web/files.mjs web/shared.mjs web/isolate.js host.mjs javascript.mjs; do
    cp -f "$runtime/$file" "$site"
done
"$here/tools/web-music.sh" "$site"
cp -f "$here/LICENSE" "$here/CREDITS.md" "$site"
echo "Built $site"
