<!-- SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com> -->
<!-- SPDX-License-Identifier: GPL-3.0-or-later -->

# Low Water 1.0 release checklist

## Prototype baseline

- [x] Fedora 44 x86-64 sandbox, through `e9075d2`. SBCL gameplay and audio checks and the packaged offscreen encounter passed. SDL used Mesa llvmpipe and dummy audio. This verifies the scripted route and the rendering and audio submission paths.
- [x] Desktop prototype timing at `fc2edb7`. The supplied traces recorded 16.69 ms p95 with software pacing and 23.62 ms with VSync. Both recorded intermittent swap stalls and zero collections. Desktop hardware, display stack, and audio listening results are still needed for release validation.

## Intake first playable

- [x] Cross all six authored sectors through the packaged game loop on Fedora 44 x86-64. The offscreen run used SDL, Mesa llvmpipe, and dummy audio. It walked the service lock, filter hall, screen racks, surge gallery, relief manifold, and evacuation control, engaged machines, and opened the channel after the final deck cleared. The automated route does not measure the human first-run duration.
- [x] Verify the optional playtest report from the packaged executable. The scripted six-sector run reported 111.4 simulated active seconds and zero deaths. Collect desktop first-run splits with `--playtest` for the duration gate.
- [x] Capture the colored sector materials in the offscreen build and render a 24-second stereo preview of the original three-layer intake cue. The preview passes a digital level check. Final art review and physical listening remain open.
- [x] Compose the intake score in Gloopy 0.6.1: the mission cue with exploration, tension and combat stems, a title cue, and victory and defeat stingers, orchestrated with the public-domain VSCO 2 CE samples and Gloopy effects. `make score` re-renders `assets/music/`; the loops were checked for level, clipping and seam continuity. Headphone and speaker listening remain open.
- [x] Verify the prototype encounter foundation on Fedora 44 x86-64. The HUD build at `10257cc` passed the framebuffer check for the in-game objective. The checkpoint at `99129ba` passed loss and repeated recovery checks. The weapons at `1739e93` passed burst, reload, and dry-fire checks. The two-machine build passed the offscreen route with both warning events, both machines defeated, and the evacuation control activated.
- [x] Exercise the breaker interlock and evacuation reserve wave. Headless checks cover breaker order, checkpoint recovery, and the relay lock through the purge. The packaged offscreen walkthrough uses both breakers and defeats the reserve machines before opening the channel.
- [ ] Complete and play the 12–18 minute intake mission through its normal entry point. Verify the HUD and objective flow, two weapons, two machines, the route change, the checkpoint, and the authored finale.
- [ ] Run the playtest with at least eight target players. Record unassisted finishes, responsiveness ratings, four offscreen warning trials with music, time to finish, deaths, and route confusion. Repeat with different encounter seeds and check the recovery periods before expanding the campaign.

## Campaign

- [x] Build the four-mission campaign (Intake Station, Tidal Locks, Storm Deck, Control Core; 21 sectors) with mission select, briefings, saved progress and best times, difficulty, the hidden unlock code, crew logs, salvage caches and carried-over upgrades, and the ending and credits. `make check` covers every mechanic; `make smoke` drives each mission to victory offscreen with an autopilot, and `make balance` runs six human-like playthroughs per mission. Recorded in `.multigr8/campaign.md`.
- [ ] Play all four missions on each difficulty with a human, including checkpoints, replay, the rig fight and the ending. The human-like bot found the Storm Deck hardest (median about ten losses), partly because it never shelters from waves.
- [ ] Review the art on real hardware: water surfaces, eels, the storm sky and the rig at 1080p.

- [x] Package the campaign build at `23711ab`. `build/low-water-linux-x86_64.tar.gz` is 123 MB (sha256 `d3181b3015134caec55fef242fecdee5089d2d259471b10ccc338cc51ab5ddb3`). Unpacked in a clean directory, the packaged executable drove the Control Core mission, rig fight included, to victory offscreen.

## Release audio

- [ ] Review score, warning cues, sound effects, subtitles, visual cues, and audio controls on stereo headphones and speakers. Record credits and redistribution rights for every shipped asset.
  - Done without a listener: the 17 music files measure 48 kHz stereo with no clipped samples, peaks at or below -1.1 dBFS, negligible DC offset, positive left/right correlation and about 2 dB loss folded to mono; the runtime mixer limits its output at 0.89. `storm-exploration` averages about 7 dB louder than the other exploration layers, so check it by ear.
  - Audio controls: Music and Effects volumes (0 to 10) on the campaign screen and the pause menu, saved with progress. Music scales the score; Effects scales sound effects and ambience.
  - Visual cues: charging and winding-up machines get red direction markers, nearby crawlers and skitters amber ones, damage a red marker toward its source, and the last machines holding a hatch teal ones. There is no recorded dialogue, so nothing needs subtitles; story text is on screen.
  - Credits and rights: [CREDITS.md](CREDITS.md) covers every shipped asset (original score rendered from Gloopy with CC0 VSCO 2 CE samples, synthesized effects, generated graphics, hand-drawn font). [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) and the ocicl-collected `LISP-LICENSES.txt` cover the bundled software.
  - Still needed: a listening pass on headphones and on speakers, covering the score, warning cues and effects at several volume settings.
- [x] Consult [LispIndex](https://github.com/ocicl/LispIndex) for dependencies and evaluate the [Gloopy release](https://github.com/atgreen/gloopy/releases/tag/v0.6.1) for exporting synchronized music stems. LispIndex led to cffi, static-vectors and cl-opengl replacing hand-written bindings; harmony, zpng, skippy, random-state, cl-astar and a test framework were considered and left for later. Gloopy 0.6.1 renders the score: `make score` exports each music set's exploration, tension and combat layers over identical bar ranges, so every set's stems have the same length and stay sample-aligned when the mixer crossfades them.

## Linux release candidate

- [ ] Record the candidate commit and archive checksum. Test the exact artifact on a clean supported x86-64 desktop without SBCL, including offline launch, input capture, focus, fullscreen, device changes, saving, and checkpoint reloads.
- [ ] Record the reference Linux hardware, distro, display backend, and GPU driver. Run the busiest encounter at 1080p for 30 minutes and record frame p95, slow-stage breakdown, GC, and observed audio underruns. The release gate is p95 at or below 16.7 ms and zero observed underruns.
- [ ] Include launch instructions, credits, and third-party license notices in the verified archive. The archives now carry README.md, LICENSE, CREDITS.md, THIRD-PARTY-NOTICES.md and LISP-LICENSES.txt; tick this once the candidate archive is verified.
