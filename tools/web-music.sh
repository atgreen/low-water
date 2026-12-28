#!/bin/sh
# SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
# SPDX-License-Identifier: GPL-3.0-or-later
# Compress the score for the browser build, whose page fetches it.
#
#   tools/web-music.sh SITE    (writes SITE/music/*.opus)
#
# Needs opusenc, from opus-tools. Ogg Opus keeps the exact number of samples,
# so the layers stay in step and the loops have no gap.
set -eu
[ $# = 1 ] || { echo "usage: $0 SITE" >&2; exit 2; }
here=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$1/music"
for wav in "$here"/assets/music/*.wav; do
    "${OPUSENC:-opusenc}" --quiet --music --bitrate 128 "$wav" "$1/music/$(basename "$wav" .wav).opus"
done
