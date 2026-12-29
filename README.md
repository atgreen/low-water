<!-- SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com> -->
<!-- SPDX-License-Identifier: GPL-3.0-or-later -->

# Low Water

<p align="center">
  <img src="docs/images/title.gif" alt="The Low Water title screen: water laps at the foot of the logo over the flooded service lock while rain falls">
</p>

An original single-player first-person shooter written in Common Lisp. A storm surge has shorted the control core of a coastal flood barrier, and its maintenance machines, still running their flood-emergency routine, now seal and defend every space against you, the last technician on shift. The campaign runs through four missions and 21 sectors on the way to the core: Intake Station, Tidal Locks, Storm Deck and Control Core, ending in a fight with the core's maintenance rig.

The game is rendered with lit, procedurally textured geometry, HDR bloom, fog, storm lightning and Gerstner-wave water surfaces. Its orchestral score was composed in [Gloopy](https://github.com/atgreen/gloopy) with public-domain samples.

## Install

Download a package from the [releases page](https://github.com/atgreen/low-water/releases):

| System | Package | Install |
|---|---|---|
| Windows 10/11 x64 | `low-water-VERSION-setup.exe` | Run the installer; it adds Start-menu and desktop shortcuts. A ZIP with the same files is also published. |
| Fedora and other RPM distributions | `low-water-VERSION-1.fcNN.x86_64.rpm` | `sudo dnf install ./low-water-*.x86_64.rpm` |
| Debian 13 and Ubuntu with SDL 3 | `low-water_VERSION-1_amd64.deb` | `sudo apt install ./low-water_*_amd64.deb` |
| Other Linux x86-64 | `low-water-VERSION-linux-x86_64.tar.gz` | Unpack and run `./low-water`; needs SDL 3.2+ and an OpenGL 3.3 driver from your distribution |

Each release also carries `checksums.sha256` and a software bill of materials. Linux x86-64 packages use [Evergreen Common Lisp 0.1.1](https://github.com/atgreen/evergreen/releases/tag/v0.1.1) (EGCL). Windows packages use SBCL. Each executable includes the game and score and runs offline without a separate Lisp installation.

## Build from source

For the Linux release build, follow the [EGCL instructions](#evergreen-common-lisp-on-linux-x86-64).

### SBCL

Build from source with SBCL, ocicl, make, SDL 3.2+ and an OpenGL 3.3 driver; there is no C to compile. Follow the [ocicl installation instructions](https://github.com/ocicl/ocicl#installation). On Fedora 44, install the other build dependencies and build the executable:

```sh
sudo dnf install sbcl make SDL3 libglvnd-glx mesa-dri-drivers
ocicl setup
make binary
./build/low-water-linux-x86_64/low-water
```

`make binary` builds the executable. Run `make play` to launch directly from source or `make package` to create `build/low-water-linux-x86_64.tar.gz`.

The SBCL build and test targets run `make deps` to install the versions pinned in `ocicl.csv`. Low Water uses CFFI for SDL3 and OpenGL, bordeaux-threads for the audio thread, and float-features. Commit future changes to `ocicl.csv` and keep the downloaded `ocicl/` directory local.

To publish a release, add a section for the version to [CHANGELOG.md](CHANGELOG.md), then push a tag such as `v1.0.0`; that section becomes the release notes. The [release workflow](.github/workflows/release.yaml) checks both Lisp builds. It uses EGCL for the Fedora RPM, Debian package and Linux archive, and SBCL with ocicl for the Windows ZIP and NSIS installer. It publishes checksums and the SBOM for the ocicl dependencies. If the repository has an `RPM_GPG_PRIVATE_KEY` secret (a base64-encoded private key), the RPMs and DEBs are signed. Run the workflow by hand with a version number for a dry run that builds everything without publishing.

For the rootless Fedora build and audio workflow, see [Developing in multigr8](docs/multigr8.md).

### Evergreen Common Lisp on Linux x86-64

With EGCL 0.1.1, GNU Make, SDL 3.2+ and an OpenGL 3.3 driver installed, run:

```sh
make egcl
./build/egcl/low-water
```

The EGCL build uses the runtime's FFI and threads directly. It needs neither
SBCL nor ocicl. The executable includes the game and its audio assets. It
loads `libSDL3.so.0` at startup and gets OpenGL entry points from SDL.
Use `make egcl EGCL=/path/to/egcl` to select a compiler.
Run `make egcl-package` to create `build/egcl/low-water-linux-x86_64.tar.gz`.
Stripping the executable removes the appended game image and breaks it.

`make egcl-play MISSION=1 SECTOR=1` starts in the first sector.
`make egcl-check` runs the gameplay and mixer tests without a display.
`make egcl-smoke` runs the offscreen campaigns with software rendering and
dummy audio. Add `MISSION=2` to limit it to Tidal Locks. The EGCL renderer
copies active vertex and audio data into foreign buffers because Lisp arrays
can move during garbage collection. Frame timing on EGCL excludes GC counters.

### In a web browser

EGCL also builds the game for WebAssembly. It needs WebGL 2 and Memory64, which
recent desktop versions of Chrome and Firefox have. The browser keeps your progress
in the site's IndexedDB storage, so it is still there when you reload the page.
A private window forgets it when it closes.
On a touch screen, hold the device sideways. Drag on the left half to move (past
the ring to sprint) and on the right half to look; FIRE and AIM also look as you
drag them.

```sh
# In an Evergreen checkout (needs SBCL, Node 24+ and a nightly Rust with rust-src)
runtime/wasm/build.sh

# Here (also needs opusenc, from opus-tools)
EGCL_SOURCE=path/to/evergreen tools/web-site.sh
python3 -m http.server -d build/web/low-water 8000
```

Then open <http://localhost:8000/>. The page must come from a web server, over HTTPS
or from `localhost`. `.github/workflows/pages.yaml` builds, tests and publishes the
same files on GitHub Pages.

## Controls and objective

The game opens on the title screen. Press **Enter** or click to begin.

| Input | Action |
| --- | --- |
| Mouse | Look and aim |
| W, A, S, D | Move |
| Left mouse | Fire |
| Right mouse (hold) | Aim down sights |
| Shift (hold) | Sprint forward |
| Ctrl or C (hold) | Crouch |
| Space | Jump |
| E | Use a nearby panel |
| 1, 2, 3, 4 or mouse wheel | Sidearm, burst carbine, scattergun, harpoon gun (once recovered) |
| R | Reload, or retry from the checkpoint after a loss |
| Escape | Pause (Escape resumes, Backspace restarts the mission, Q returns to the campaign screen) |
| Up, Down, Left, Right, Enter | Choose a mission and the difficulty on the campaign screen |
| F11 | Toggle fullscreen |

The HUD shows your sector, objective, integrity, water and ammunition, and shows a prompt when a control is within reach. Each sector has a main control (the floodgate, a bypass, a lock control) that opens its gate, and ends at a pressure hatch in the far wall; the machines hold that hatch shut until every one is destroyed, and the objective counts them down. Use its console to walk through to the next sector. Checkpoints are set when you enter a sector and when you open its route; a retry always restores at least 70 integrity. Integrity recovers slowly after a few seconds out of combat. Crew log terminals in each sector tell what happened on the shift, with a hint or two. The results screen rates your time, accuracy, losses and salvage caches found.

### Water

The storm surge is overtopping the barrier, so water rises over the deck in every sector, and each surge, marked by lightning and thunder, adds a rush. The water gauge above your integrity shows the depth and whether it is rising, surging or being pumped. Deep water slows you and stops you sprinting; once it is over your head your integrity drains until you drown, so climb, and don't crouch in deep water. Depth counts from where you stand, so walkways and stairs buy time. A sector's main control runs the pumps; once open, it can run them again every 40 seconds. Rounds splash where they enter the water and leave bubble trails underneath.

### Missions

1. **Intake Station.** Drain the flooded intake and reach the evacuation relay. Reset the surge gallery's breakers west then east. The finale floods the control deck to the waist before the reserve machines arrive.
2. **Tidal Locks.** Lock chambers flood and drain at a valve: flood one to float up to a walkway out of reach when dry, or to drown the machines inside. Its gate seals while it holds water.
3. **Storm Deck.** Out on the barrier crest under open sky. Waves break across the deck every half minute after a horn: shelter in the lee of a breakwater, parapet or wall, or get up on a walkway, or be thrown several metres.
4. **Control Core.** The pumps are dead and the halls flood fast; climb to the walkways and stay there. The last chamber holds the maintenance rig.

### Machines

- **Crawlers** chirp as they approach, then crouch with a warning hiss, their sensor flaring red, and leap. Sidestep or jump the leap and the crawler skids past, exposed for a moment. A round through its forward sensor bar does double damage and breaks the pounce.
- **Sentinels** whine as they charge and paint you with a red targeting laser. The laser stops tracking just before the shot, so a quick sidestep dodges it; breaking line of sight works too. Their optic heads take double damage.
- **Skitters** are small, fast machines that weave in, bite and scuttle back out; some lie dormant in pools and surface once the bed drains.
- **Wardens** (from Tidal Locks) advance behind a curved shield that turns frontal fire. They turn slowly: get behind them to hit the core in their back. Close in they rear up and slam the floor; back off, then hit them while they vent with the shield down.
- **Eels** live only where the water is deeper than about 0.45 m: in flooded locks, and anywhere once the surge runs deep. They hunt anyone wading or swimming, rear out of the water to bite and dive away. Draining their water or standing on a walkway puts you out of reach, and they never hold a hatch.
- **Drones** (from Storm Deck) hover over parapets and circle you, flaring a red sight half a second before each bolt. Two hits bring one down.
- **The maintenance rig** guards the core. Only its three glowing coolant cores can be hurt. It turns slowly to keep its front cores on you, so circle for the last one. Jump its knee-high cutting beam or stand on the walkway ring; it launches skitters once a core is gone and sweeps two beams once two are.

Amber chevrons around the crosshair point toward nearby crawlers and skitters, red chevrons mark a machine about to strike, teal markers point to the last machines in a sector, and red markers show the direction of any damage you take.

### Weapons, salvage and upgrades

The sidearm never runs dry; the carbine, scattergun and harpoon gun draw on limited reserves, shown after the slash on the ammunition panel. When a weapon runs out it falls back to the sidearm. Destroyed machines drop salvage: amber ammunition packs and green repair cells. You recover the scattergun in the Intake Station's screen racks and the harpoon gun in the Tidal Locks' eel cistern; both carry into later missions. The harpoon gun fires one heavy bolt that runs through its first target into a second, and hits eels twice as hard.

Each mission hides two salvage caches off the route: crates with a glowing teal band that give a full resupply. Finding both in a mission earns a permanent upgrade, kept with your progress for every mission: an extended carbine magazine (Intake Station), a scattergun choke (Tidal Locks), quick reloads (Storm Deck) and armour plating (Control Core).

### Score and sound

The orchestral score is composed in Gloopy. The projects are in `music/`: `mission` (C minor, 90 BPM, 16 bars), `title` (72 BPM) and `stingers` (victory and defeat). The mission cue has three synchronized layers that follow encounter intensity and change only at bar boundaries. Exploration uses hushed strings, harp and woodwinds. Tension adds spiccato low strings, tremolo violas and a timpani heartbeat. Combat brings driving violins, horns and trumpets on the theme, and heavy percussion. The instruments are SFZ mappings of the [Versilian Community Sample Library (VSCO 2 CE)](https://github.com/sgossner/VSCO-2-CE), which is public domain (CC0). `music/orchestra.lisp` generated the mappings and the initial projects; edit the projects in Gloopy from now on.

The rendered 48 kHz stems are committed in `assets/music/` and are built into the executable, so the game needs neither Gloopy nor the samples at runtime. Weapon, machine, water and storm effects and the per-sector ambience are synthesized in Lisp at startup. Positional sounds are panned and attenuated relative to the listener, and warnings duck the music.

To edit the score, open a project in `music/` in Gloopy, then re-render the game assets:

```sh
make score    # fetch the samples (about 1.3 GB, pinned), then render; GLOOPY_ROOT and VSCO_ROOT override locations
```

`tools/fetch-orchestra.sh` sparse-clones the sample library to `~/.local/share/low-water/samples/` and links it as `music/sfz/VSCO-2-CE`, which git ignores. The render takes about six minutes on one CPU. `tools/score-post.lisp` resamples Gloopy's 44.1 kHz output to 48 kHz, wraps the reverb tails into seamless loops, and trims the stingers.

## Campaign, progress and difficulty

Press Enter on the title screen to open the campaign screen. Pick an unlocked mission to read its briefing, then press Enter to deploy. Finishing a mission unlocks the next and records your best time and caches found. The results screen leads straight into the next briefing, and the last mission ends with an epilogue and credits.

The difficulty row sets how fast the surge rises and how much damage you take. Relaxed slows the surge to 70% and cuts damage to 60%; Hard raises them to 125% and 135%. Progress, best times, caches, upgrades and the difficulty are saved to `$XDG_DATA_HOME/low-water/progress.lisp` (normally `~/.local/share/low-water/progress.lisp`). Delete that file to start the campaign afresh. Automated runs (`--smoke`, `--screenshots`, `--gallery`) never read or write it.

## Verification

```sh
make check
make smoke              # every mission in turn
make smoke MISSION=2    # one mission
make balance            # headless autopilot and human-like playtests, all missions
```

`make check` runs headlessly and checks collision, wall-blocked shots, the gate, combat and weak points, every machine's behaviour, the flood, pumps and drowning, walkways and stairs, lock chambers, waves, the campaign's saving and difficulty, the arsenal and upgrades, bar-aligned audio changes, and left/right warning placement. `make smoke` uses SDL's offscreen video and dummy audio drivers with Mesa software rendering. For each mission it checks pixels from the first frame, drives the whole route through normal game updates with an autopilot (which aims at weak points, flanks wardens and the rig, works valves, jumps beams and follows stair-aware paths), and requires victory with every machine destroyed. `--smoke` drives every playable mission in turn; `--mission N` limits `--smoke` and `--screenshots` to one mission. `make balance` runs the smoke autopilot and six imperfect, human-like playthroughs headlessly, and reports deaths, lowest integrity and peak water per sector for difficulty tuning. `make title-gif` captures the title screen over exactly one loop of its animation and encodes `docs/images/title.gif` with `tools/make-gif.lisp`, cross-fading the loop's seam. `make gallery` renders the title, campaign, briefing and credits screens, sectors from every mission, each machine and mechanic, and the results, defeat and damage screens to `build/gallery/` as PPM images for art review. `--screenshots DIR` captures frames during the full smoke route instead. For the extracted executable, the smoke equivalent is:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 ./low-water --smoke
```

The offscreen smoke test renders at 960×540 and records timing for the opening sector only. Later sectors run without the frame limiter for route verification. Timing skips the first 60 frames and retains the latest 3,600 samples. The report shows median, p95, and maximum durations for the whole frame, input and update, audio, drawing submission, buffer swap, and the pacing delay. It also shows the stage breakdown and encounter intensity of the three slowest retained frames. SBCL garbage collections and GC CPU time are reported separately, including for those slowest frames. GC CPU time can overlap with any stage and is distinct from wall time. OpenGL can defer graphics work until the swap, so these CPU-side measurements can show where the thread waited but do not measure GPU execution time.

For a desktop pass, run `./low-water --timing` (or `sbcl --noinform --script launch.lisp --timing` from source). Check mouse capture and resizing, play the encounter through, and listen with stereo headphones. Turn toward and away from the machine to check that the warning moves between channels and remains distinct as the combat layer comes in. Quit with Escape to see frame timings. The game defaults to a 60 Hz software deadline. Run the same route with `./low-water --timing --vsync` to compare VSync. The existing `--no-vsync` flag explicitly selects the default. Software pacing may show tearing, and a compositor or graphics driver can still block a swap with VSync disabled. The report identifies the SDL video driver, OpenGL renderer, and any SDL window events recorded on or immediately adjacent to each of the three slowest frames. Physical audio, interactive focus and input, and GPU performance still need this desktop pass.

To record a session with its sound, run `make record` (or `./low-water --record run.mp4`) and play; quitting writes the video, here `build/playthrough.mp4`. It needs `ffmpeg` on the `PATH`. Frames are scaled to at most 1280×720 and kept at 60 per second against the wall clock, so the picture stays in step with the audio. It uses libx264 if ffmpeg has it, then NVENC, OpenH264, and MPEG-4 in that order. `--record` also works with `--smoke`, but the autopilot runs faster than real time after its opening sector, so most of the route goes by quickly.

The title screen shows the version in its top-right corner, and `./low-water --version` prints it; `--help` lists the options. The version comes from `low-water.asd`, marked `-dev` when built from a checkout past that release's tag, and a release tag must match it.

To test one sector, start straight in it with `make play MISSION=1 SECTOR=4` (or `./low-water --mission 1 --sector 4`). This skips the title and arms you as a runner who had reached that sector. A run started this way saves no records.

For a human intake playtest, run `./low-water --playtest` and save the terminal output after quitting. It reports sector splits, active run time, deaths, and the outcome. Time on the death screen is excluded. The walkthrough can also emit splits with `--smoke --playtest` and labels those times as simulated.

## License

Low Water is free software: you can redistribute it and/or modify it under the
terms of the GNU General Public License as published by the Free Software
Foundation, either version 3 of the License, or (at your option) any later
version. See [LICENSE](LICENSE). Each source file carries an SPDX header;
[REUSE.toml](REUSE.toml) covers the files that cannot (music renders, images and
the Gloopy score projects).

Copyright 2026 Anthony Green <green@moxielogic.com>
