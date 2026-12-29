<!-- SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com> -->
<!-- SPDX-License-Identifier: GPL-3.0-or-later -->

# Changelog

All notable changes to Low Water are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- The game runs in web browsers, built with EGCL for WebAssembly. `tools/web-site.sh` makes the site.
- The browser game keeps campaign progress, best times and settings in IndexedDB, so a reload no longer loses them.
- Touch controls for phones and tablets held sideways: a stick that appears under the left thumb, drag to look, buttons for fire, aim, jump, crouch, use, reload and weapons, and a pad with OK and Back in menus.

## [1.3.0] - 2026-12-24

### Added

- Low Water now runs on [Evergreen Common Lisp](https://github.com/atgreen/evergreen/releases/tag/v0.1.1) (EGCL) on Linux x86-64. The port uses EGCL's built-in foreign function interface and threads for graphics, input and audio.
- Build from source with `make egcl` and run the gameplay and audio tests with `make egcl-check`. These targets need no ocicl dependencies.

### Changed

- The Fedora RPM, Debian package and Linux archive are built with EGCL 0.1.1. The executable includes the Lisp runtime and game assets. As before, Linux players need SDL 3.2+ and an OpenGL 3.3 driver.
- The Windows installer and ZIP still use SBCL. The SBCL build also remains available from source on Linux.

## [1.2.2] - 2026-12-12

- Includes the quieter title theme from 1.2.1, with softer strings and less storm noise.
- Fixes Windows packaging on runners without `unzip`. The 1.2.1 build stopped before publication.

## [1.2.1] - 2026-12-12

### Changed

- The title theme opens with a softer solo violin an octave lower, with
  more space between phrases. Horns take the lead in the second half,
  and the storm recedes behind the orchestra.

## [1.2.0] - 2026-12-09

A level-design release: sectors no longer share one floor plan, rooms rise
and fall, the way forward is lit, and the first set pieces arrive.

### Added

- Ceilings vary: each indoor sector has a tall bay, 5.6 to 8 m, over its
  combat room, with a railed gallery ledge, ribs and lamps high on the walls,
  and a low crawlway in its start room.
- A warm caged work lamp hangs over the way forward (the next breaker, the
  gate control, then the exit), and that colour is kept for it alone.
- Set pieces: a burst water main pours into Surge Gallery's breaker room and
  chokes back with each breaker reset; a great sluice wheel in Lock Approach
  turns as the lock floods, beside depth marks and a counterweight; Drowning
  Chamber has a tide line at the surge's highest level and an abandoned bank
  of crew lockers.
- `--mission M --sector N` (or `make play MISSION=M SECTOR=N`) starts play
  straight in one sector, for testing; such runs save no records.
- The version shows on the title screen; `--version` prints it and `--help`
  lists the options.

### Changed

- Eight sectors are redrawn with off-centre gates and exits seen early but
  reached the long way round; at most one sector per mission runs straight
  from gate to exit.
- Combat rooms have a foothold of cover just inside the gate, machines no
  longer wait beside it, and mirrored rows of cover are broken up.
- Fights use two kinds of machine, three at a mission's climax, and each new
  kind first appears beside a familiar one.
- No two sectors of a mission share an accent colour, coloured fill light
  fades toward the walls, and floors, ceilings and concrete are lighter.
- Sentinel heads turn smoothly, sweep while they cannot see you, and fire
  only once they face you; their lasers slope from the lens to your height.
- The campaign screen is spaced out and centred.
- Storm deck gates sink into the deck instead of rising into the sky.

### Fixed

- `--help` and `--version` on the packaged executable were answered by the
  SBCL runtime instead of the game.

## [1.1.0] - 2026-12-08

A polish release: machines, weapons and rooms read better, kills land harder,
and play sessions can be recorded with sound.

### Added

- `--record FILE` (and `make record`) saves a play session with its sound as a
  video through ffmpeg.
- A red X at the crosshair confirms each kill, and in human play the world
  slows for 60 ms as it lands.
- Machines at half health or less trail smoke and spit sparks.
- Each indoor sector has its own accent colour: soft coloured key lights, a
  painted band round the walls, and wall signs with the sector's number and
  name.

### Changed

- Live machines have a warm rim light and edge outline, so they stand out in
  dark rooms and through fog.
- Each weapon has its own body colour and details, its own lighting, and turns
  slightly toward the crosshair so its side shows.
- Centre-screen messages sit on a backing plate, and only one shows at a time;
  pickups no longer cover the use prompt.
- The ammo readout shows the reserve in a labelled column, reads EMPTY when it
  runs out, and has larger magazine pips.
- The ceiling beams and the core's cable trays sit higher and are thinner, so
  they no longer fill the view from the walkways.

### Fixed

- The held weapon was drawn inside out, showing the far faces of every part.

## [1.0.0] - 2026-12-08

The first release of Low Water, a free software first-person shooter written
entirely in Common Lisp. You are the last technician on shift at a failing
flood barrier. Its own maintenance machines hold the gates, and the water is
rising.

### Campaign

- Four missions and 21 sectors, from the flooding intake station through the
  tidal locks and the storm deck to the control core, joined by walkable hatches
  and transit corridors.
- Briefings, an epilogue, and end credits; terminal logs in each sector tell
  the story of the barrier.
- Three difficulty levels (relaxed, standard and hard) that scale the damage
  taken and how fast the water rises.
- Saved progress: unlocked missions, best times, salvage caches found, and
  upgrades, with checkpoints inside each mission.
- Two hidden salvage caches per mission. Finding both earns a permanent
  upgrade: an extended carbine magazine, a scattergun choke, quick reload, or
  armour plating.

### Machines

- Crawlers that wind up and pounce, quick skitters, and sentinels that charge a
  beam you can sidestep.
- Shielded wardens that must be flanked, with a slam attack and a vulnerable
  vent.
- Slithering eels that hunt in the flooded locks.
- Storm drones that hover and strafe the deck.
- The maintenance rig: the final fight against a machine with a rotating beam
  and three coolant cores.

### Weapons

- Sidearm, burst carbine, scattergun, and the harpoon gun, which pierces and
  hits eels twice as hard. Weapons carry over between missions.
- Weak points, hit flashes, debris, and splashes and bubble trails for shots
  into water.

### Water

- Rising floodwater that fades in, which you must pump out, outrun, or climb
  above. You can drown.
- Lock chambers that you flood and drain to float up to higher walkways, valve
  galleries, breakers, and surge purges.
- Breaking storm waves on the deck that knock you back, and shelters to hide
  behind.
- Underwater view and sound: muffled audio, a heartbeat, and a drowning gauge.

### Graphics

- An OpenGL 3.3 renderer with lit, procedurally textured geometry, HDR bloom,
  fog, FXAA and storm lightning.
- Gerstner-wave water surfaces, billowing storm clouds, and eight visual themes
  across the missions.
- A HUD with an objective panel, a flood gauge, direction markers for threats
  and damage, and a boss health bar.

### Audio

- An adaptive orchestral score composed in Gloopy with the public-domain VSCO 2
  CE samples, with exploration, tension and combat layers for each mission and
  a boss layer. Layer changes land on bar lines.
- Synthesized sound effects and ambience: weapons, machines, rain, thunder,
  water, and positional warning cues.
- Music and effects volume settings on the campaign screen and the pause menu.

### Platform

- Everything, including the SDL 3 and OpenGL platform layer, is Common Lisp:
  SDL 3 is bound with CFFI, OpenGL comes from cl-opengl, and buffers are handed
  over as static vectors. There is no C to compile.
- Runs on SBCL. The executable is a single file with the score inside it.
- Windows installer and ZIP, Fedora RPM, Debian package, and a Linux archive,
  built from tags by GitHub Actions with checksums and a software bill of
  materials.

### Development

- `make check` runs 13 headless test suites; `make smoke` drives an autopilot
  through every mission with real rendering and audio; `make balance` runs
  human-like bots to tune difficulty; `make gallery` renders screenshots for art
  review.
- Licensed under the GNU GPL, version 3 or later, with SPDX headers throughout.
  `CREDITS.md` records the origin and terms of every shipped asset and bundled
  library.

[1.3.0]: https://github.com/atgreen/low-water/releases/tag/v1.3.0
[1.2.2]: https://github.com/atgreen/low-water/releases/tag/v1.2.2
[1.2.1]: https://github.com/atgreen/low-water/releases/tag/v1.2.1
[1.2.0]: https://github.com/atgreen/low-water/releases/tag/v1.2.0
[1.1.0]: https://github.com/atgreen/low-water/releases/tag/v1.1.0
[1.0.0]: https://github.com/atgreen/low-water/releases/tag/v1.0.0
