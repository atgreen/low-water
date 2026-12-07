# Low Water

An original single-player first-person shooter written in Common Lisp. A storm surge has shorted the control core of a coastal flood barrier, and its maintenance machines, still running their flood-emergency routine, now seal and defend every space against you, the last technician on shift. The campaign has four missions on the way to the core: Intake Station, Tidal Locks, Storm Deck and Control Core. Intake Station is playable now; the others show as "in preparation" on the campaign screen.

The game is rendered with lit, procedurally textured geometry, HDR bloom, fog and storm lightning. Its orchestral score was composed in [Gloopy](https://github.com/atgreen/gloopy) with public-domain samples.

## Run the Linux build

The prebuilt Linux x86-64 archive targets Fedora 44. It contains an SBCL executable and the SDL3/OpenGL bridge. Keep both files in the same directory. The game runs offline and synthesizes its temporary score and effects at startup.

On a clean Fedora 44 x86-64 desktop, install the runtime libraries and unpack the build:

```sh
sudo dnf install SDL3 libglvnd-glx mesa-dri-drivers mesa-libEGL
tar -xzf low-water-linux-x86_64.tar.gz
cd low-water-linux-x86_64
./low-water
```

Other Linux systems can build from source with SBCL, ocicl, make, a C11 compiler, pkg-config, SDL 3.2+ headers and libraries, and OpenGL development libraries. Follow the [ocicl installation instructions](https://github.com/ocicl/ocicl#installation). On Fedora 44, install the other build dependencies and build the executable:

```sh
sudo dnf install sbcl gcc make pkgconf-pkg-config SDL3-devel libglvnd-devel
ocicl setup
make binary
./build/low-water-linux-x86_64/low-water
```

`make binary` builds the executable and its adjacent native library. Run `make play` to launch directly from source or `make package` to create `build/low-water-linux-x86_64.tar.gz`.

The Lisp build and test targets run `make deps` to install the versions pinned in `ocicl.csv`. The manifest is empty because Low Water currently has no third-party Lisp systems. Commit future changes to `ocicl.csv` and keep the downloaded `ocicl/` directory local.

For the rootless Fedora build and audio workflow, see [Developing in multigr8](docs/multigr8.md).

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
| 1, 2, 3 or mouse wheel | Sidearm, burst carbine, scattergun |
| R | Reload, or retry from the checkpoint after a loss |
| Escape | Pause (Escape resumes, Backspace restarts the mission, Q returns to the campaign screen) |
| Up, Down, Left, Right, Enter | Choose a mission and the difficulty on the campaign screen |
| F11 | Toggle fullscreen |

The HUD shows your sector, objective, integrity and ammunition, and shows a prompt when a control is within reach. Use **E** at the amber floodgate control to drain the intake, then cross to the bulkhead control. Follow the pulsing amber floor markers through the filter hall and screen racks. You recover the scattergun on entering the screen racks. In the surge gallery, reset the west and east breakers in order, then use the isolator and vent the relief manifold to reach evacuation control. At the final relay, clear the first machines, reload during the surge purge while the deck floods, then defend against the reserve machines before opening the channel. Checkpoints are set when you enter a sector and when you open its route. Integrity recovers slowly after a few seconds out of combat. The results screen rates your time, accuracy and losses.

Crawlers chirp as they approach, then crouch with a warning hiss, their sensor flaring red, and leap. Sidestep or jump the leap and the crawler skids past, exposed for a moment. A round through its forward sensor bar does double damage and breaks the pounce. Sentinels whine as they charge and paint you with a red targeting laser. The laser stops tracking just before the shot, so a quick sidestep dodges it; breaking line of sight works too. Their optic heads take double damage. Skitters are small, fast machines that weave in, bite and scuttle back out; some lie dormant in the pools and surface once the bed drains. Amber chevrons around the crosshair point toward nearby crawlers and skitters, red chevrons mark a machine about to strike, and red markers show the direction of any damage you take.

The sidearm never runs dry, but the carbine and scattergun draw on limited reserves, shown after the slash on the ammunition panel. Destroyed machines drop salvage: amber ammunition packs and green repair cells. Walk over them to collect. When a weapon runs out it falls back to the sidearm. Each sector ends at a pressure hatch in the far wall; use its console to walk through to the next sector.

The storm surge is overtopping the barrier, so water rises over the deck in every sector, a little faster in each one, and each surge, marked by lightning and thunder, adds a rush. The water gauge above your integrity shows the depth and whether it is rising, surging or being pumped. Deep water slows you and stops you sprinting, and once the water is over your head your integrity drains until you drown, so don't crouch in deep water. Each sector's main control runs the pumps and drains the deck, and each breaker in the surge gallery buys a little time. In the finale, the surge purge floods the control deck to the waist for the last fight. Rounds splash where they enter the water and leave bubble trails underneath.

### Score and sound

The orchestral score is composed in Gloopy. The projects are in `music/`: `mission` (C minor, 90 BPM, 16 bars), `title` (72 BPM) and `stingers` (victory and defeat). The mission cue has three synchronized layers that follow encounter intensity and change only at bar boundaries. Exploration uses hushed strings, harp and woodwinds. Tension adds spiccato low strings, tremolo violas and a timpani heartbeat. Combat brings driving violins, horns and trumpets on the theme, and heavy percussion. The instruments are SFZ mappings of the [Versilian Community Sample Library (VSCO 2 CE)](https://github.com/sgossner/VSCO-2-CE), which is public domain (CC0). `music/orchestra.lisp` generated the mappings and the initial projects; edit the projects in Gloopy from now on.

The rendered 48 kHz stems are committed in `assets/music/` and are built into the executable, so the game needs neither Gloopy nor the samples at runtime. Weapon, machine, water and storm effects and the per-sector ambience are synthesized in Lisp at startup. Positional sounds are panned and attenuated relative to the listener, and warnings duck the music.

To edit the score, open a project in `music/` in Gloopy, then re-render the game assets:

```sh
make score    # fetch the samples (about 1.3 GB, pinned), then render; GLOOPY_ROOT and VSCO_ROOT override locations
```

`tools/fetch-orchestra.sh` sparse-clones the sample library to `~/.local/share/low-water/samples/` and links it as `music/sfz/VSCO-2-CE`, which git ignores. The render takes about six minutes on one CPU. `tools/score-post.lisp` resamples Gloopy's 44.1 kHz output to 48 kHz, wraps the reverb tails into seamless loops, and trims the stingers.

## Campaign, progress and difficulty

Press Enter on the title screen to open the campaign screen. Pick an unlocked mission to read its briefing, then press Enter to deploy. Finishing a mission unlocks the next and records your best time. The results screen leads straight into the next briefing.

The difficulty row sets how fast the surge rises and how much damage you take. Relaxed slows the surge to 70% and cuts damage to 60%; Hard raises them to 125% and 135%. Progress, best times and the difficulty are saved to `$XDG_DATA_HOME/low-water/progress.lisp` (normally `~/.local/share/low-water/progress.lisp`). Delete that file to start the campaign afresh. Automated runs (`--smoke`, `--screenshots`, `--gallery`) never read or write it.

## Verification

```sh
make check
make smoke
```

`make check` runs headlessly and checks collision, wall-blocked shots, the gate, combat, both mission outcomes, bar-aligned audio changes, and left/right warning placement. `make smoke` uses SDL's offscreen video and dummy audio drivers with Mesa software rendering. It checks pixels from the first frame, drives the entire intake route through normal game updates, and requires victory, both warning types, both machine types defeated in the opening, and an active combat stem. `make balance` runs the smoke autopilot and six imperfect, human-like playthroughs headlessly, and reports deaths, lowest integrity and peak water per sector for difficulty tuning. `make gallery` renders the title, each sector, combat, and the results, defeat and damage screens to `build/gallery/` as PPM images for art review. `--screenshots DIR` captures frames during the full smoke route instead. For the extracted executable, the smoke equivalent is:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 ./low-water --smoke
```

The offscreen smoke test renders at 960×540 and records timing for the opening sector only. Later sectors run without the frame limiter for route verification. Timing skips the first 60 frames and retains the latest 3,600 samples. The report shows median, p95, and maximum durations for the whole frame, input and update, audio, drawing submission, buffer swap, and the pacing delay. It also shows the stage breakdown and encounter intensity of the three slowest retained frames. SBCL garbage collections and GC CPU time are reported separately, including for those slowest frames. GC CPU time can overlap with any stage and is distinct from wall time. OpenGL can defer graphics work until the swap, so these CPU-side measurements can show where the thread waited but do not measure GPU execution time.

For a desktop pass, run `./low-water --timing` (or `sbcl --noinform --script launch.lisp --timing` from source). Check mouse capture and resizing, play the encounter through, and listen with stereo headphones. Turn toward and away from the machine to check that the warning moves between channels and remains distinct as the combat layer comes in. Quit with Escape to see frame timings. The game defaults to a 60 Hz software deadline. Run the same route with `./low-water --timing --vsync` to compare VSync. The existing `--no-vsync` flag explicitly selects the default. Software pacing may show tearing, and a compositor or graphics driver can still block a swap with VSync disabled. The report identifies the SDL video driver, OpenGL renderer, and any SDL window events recorded on or immediately adjacent to each of the three slowest frames. Physical audio, interactive focus and input, and GPU performance still need this desktop pass.

For a human intake playtest, run `./low-water --playtest` and save the terminal output after quitting. It reports sector splits, active run time, deaths, and the outcome. Time on the death screen is excluded. The walkthrough can also emit splits with `--smoke --playtest` and labels those times as simulated.
