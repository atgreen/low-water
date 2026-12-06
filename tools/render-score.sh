#!/bin/sh
# Render the Gloopy score projects in music/ into the game's 48 kHz music assets.
#
#   tools/render-score.sh [assets-dir]
#
# Needs Gloopy 0.6.1 (see docs/multigr8.md; GLOOPY_ROOT overrides its location) and the
# VSCO 2 CE samples linked by tools/fetch-orchestra.sh.
# Renders go to build/score-render/; the finished WAVs to assets/music/.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
root=${GLOOPY_ROOT:-$HOME/.local/share/low-water/tools/gloopy-0.6.1}
out=${1:-$here/assets/music}
work=$here/build/score-render
gloopy() { LD_LIBRARY_PATH="$root/usr/lib64" "$root/usr/bin/gloopy" "$@" 2>/dev/null; }

[ -x "$root/usr/bin/gloopy" ] || { echo "Gloopy not found at $root" >&2; exit 1; }
[ -d "$here/music/sfz/VSCO-2-CE/Strings" ] || { echo "Orchestral samples missing: run tools/fetch-orchestra.sh" >&2; exit 1; }
rm -rf "$work"
mkdir -p "$work/mission"
for project in mission title stingers; do
    gloopy validate "$here/music/$project" >/dev/null || { echo "gloopy validate failed: music/$project" >&2; exit 1; }
done
# The mission and title clips loop twice; the post-processor keeps the second pass.
# One render per stem group (explore-, tension-, combat- track names), muting the
# rest. The copies sit beside a link to music/sfz so their ../sfz paths resolve.
ln -s "$here/music/sfz" "$work/sfz"
n=0
for group in explore tension combat; do
    n=$((n + 1))
    copy="$work/mission-$group"
    cp -r "$here/music/mission" "$copy"
    for track in "$copy"/tracks/*.toml; do
        case $(basename "$track") in
            "$group"-*) ;;
            *) sed -i 's/^mute = false$/mute = true/' "$track" ;;
        esac
    done
    gloopy render "$copy" "$work/mission/$n-$group.wav" >/dev/null
done
gloopy render "$here/music/title" "$work/title.wav" >/dev/null
gloopy render "$here/music/stingers" "$work/victory.wav" --range 0 16 >/dev/null
gloopy render "$here/music/stingers" "$work/defeat.wav" --range 20 28 >/dev/null
sbcl --noinform --script "$here/tools/score-post.lisp" "$work" "$out"
