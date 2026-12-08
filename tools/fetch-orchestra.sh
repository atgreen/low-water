#!/bin/sh
# SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
# SPDX-License-Identifier: GPL-3.0-or-later
# Fetch the orchestral samples the score's SFZ instruments play: the Versilian
# Community Sample Library (VSCO 2 CE, CC0), sparse-checked-out at a pinned commit
# under ~/.local/share/low-water/samples, and link it as music/sfz/VSCO-2-CE.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
lib=${VSCO_ROOT:-$HOME/.local/share/low-water/samples/VSCO-2-CE}
commit=440300901dfe9275fd84e0b7763af1f8443ae62e
if [ ! -d "$lib/.git" ]; then
    mkdir -p "$(dirname "$lib")"
    git clone -q --filter=blob:none --no-checkout https://github.com/sgossner/VSCO-2-CE.git "$lib"
fi
cd "$lib"
git sparse-checkout init --no-cone
git sparse-checkout set '/LICENSE' '/README.md' \
    '/Strings/Violin Section/' '/Strings/Viola Section/' '/Strings/Cello Section/' \
    '/Strings/Solo Contrabass/' '/Strings/Solo Violin/' '/Strings/Harp/' \
    '/Brass/F Horn/' '/Brass/Trumpet/' '/Brass/Tenor Trombone/' '/Brass/Tuba/' \
    '/Woodwinds/Flute/' '/Woodwinds/Clarinet/' '/Percussion/Timpani/' '/Percussion/Glock/' \
    '/Percussion/BDrumNewhit_*' '/Percussion/cymbal-crash1_*' '/Percussion/gongHit_*' \
    '/Percussion/susCymb1-*' '/Percussion/Snare2-*' '/Percussion/Anvil_*' '/Percussion/BrakeDrum1_*'
git fetch -q --depth 1 origin "$commit" 2>/dev/null || true
git checkout -q "$commit"
ln -sfn "$lib" "$here/music/sfz/VSCO-2-CE"
echo "VSCO 2 CE ready at $lib"
