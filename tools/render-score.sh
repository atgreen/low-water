#!/bin/sh
# SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
# SPDX-License-Identifier: GPL-3.0-or-later
# Render the Gloopy score projects in music/ into the game's 48 kHz music assets.
#
#   tools/render-score.sh [project...]    (default: all of music/)
#
# Needs Gloopy 0.6.1 (see docs/multigr8.md; GLOOPY_ROOT overrides its location) and the
# VSCO 2 CE samples linked by tools/fetch-orchestra.sh.
# Renders go to build/score-render/; the finished WAVs to assets/music/.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
root=${GLOOPY_ROOT:-$HOME/.local/share/low-water/tools/gloopy-0.6.1}
out=${SCORE_OUT:-$here/assets/music}
work=$here/build/score-render
gloopy() { LD_LIBRARY_PATH="$root/usr/lib64" "$root/usr/bin/gloopy" "$@" 2>/dev/null; }

[ -x "$root/usr/bin/gloopy" ] || { echo "Gloopy not found at $root" >&2; exit 1; }
[ -d "$here/music/sfz/VSCO-2-CE/Strings" ] || { echo "Orchestral samples missing: run tools/fetch-orchestra.sh" >&2; exit 1; }
projects=${*:-mission tidal storm core title stingers credits}
rm -rf "$work"
mkdir -p "$work"
for project in $projects; do
    gloopy validate "$here/music/$project" >/dev/null || { echo "gloopy validate failed: music/$project" >&2; exit 1; }
done
# Looped cues play twice in their arrangement; the post-processor keeps the second
# pass. Each is rendered once per stem group (the explore-, tension-, combat- and
# boss- prefixes of its track names) with the other groups muted. The copies sit
# beside a link to music/sfz so their ../sfz paths resolve.
ln -s "$here/music/sfz" "$work/sfz"
for project in $projects; do
    case $project in
        mission|tidal|storm|core)
            mkdir -p "$work/$project"
            n=0
            for group in $(ls "$here/music/$project/tracks" | sed 's/-.*//' | sort -u); do
                n=$((n + 1))
                copy="$work/$project-$group"
                cp -r "$here/music/$project" "$copy"
                for track in "$copy"/tracks/*.toml; do
                    case $(basename "$track") in
                        "$group"-*) ;;
                        *) sed -i 's/^mute = false$/mute = true/' "$track" ;;
                    esac
                done
                gloopy render "$copy" "$work/$project/$n-$group.wav" >/dev/null
                rm -rf "$copy"
            done ;;
        title) gloopy render "$here/music/title" "$work/title.wav" >/dev/null ;;
        stingers)
            gloopy render "$here/music/stingers" "$work/victory.wav" --range 0 16 >/dev/null
            gloopy render "$here/music/stingers" "$work/defeat.wav" --range 20 28 >/dev/null ;;
        credits) gloopy render "$here/music/credits" "$work/credits.wav" --range 0 48 >/dev/null ;;
        *) echo "Unknown score project: $project" >&2; exit 1 ;;
    esac
done
sbcl --noinform --script "$here/tools/score-post.lisp" "$work" "$out"
