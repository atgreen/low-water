# Low Water

A graybox prototype of an original single-player Common Lisp FPS. Enter the intake station, drain the flooded gallery, and reach the evacuation controls.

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

| Input | Action |
| --- | --- |
| Mouse | Look and aim |
| W, A, S, D | Move |
| Left mouse | Fire |
| Right mouse (hold) | Aim down sights |
| Shift (hold) | Sprint forward |
| Ctrl (hold) | Crouch |
| Space | Jump |
| E | Use a nearby panel |
| 1, 2 | Select sidearm or burst carbine |
| R | Reload, or retry from the checkpoint after a loss |
| Backspace | Restart the mission |
| Escape | Quit |

The HUD shows your objective and displays a prompt when a control is within reach. Use **E** at the amber floodgate control to drain the intake, then cross to the green bulkhead control. Follow the marked paths through the filter hall and screen racks to the surge gallery. Reset the west and east breakers in order, then use the isolator and vent the relief manifold to reach evacuation control. At the final relay, clear the first machines, reload during the audible surge purge, then defend against the reserve machines before opening the channel. The game sets checkpoints when you enter a sector and when you open its route.

The crawler warns as it approaches. The stationary sentinel gives a distinct ascending warning and lights up before firing. Leave its line of sight during the charge or destroy it.

The intake score uses an original eight-bar cue at 120 BPM. Its pad and melodic motif, tension pulses, and combat percussion are synthesized as three stems on a shared sample clock. Layer gains follow encounter intensity at musical bar boundaries. The warning uses distance attenuation and stereo panning, and temporarily reduces the music level.

### Edit or audition the score

Run `make score-stems` to generate the three aligned 48 kHz, 16-second WAVs and a Gloopy session in `build/intake-score/`. Open that directory in Gloopy to audition and edit their arrangement. To render a full-layer reference mix headlessly:

```sh
gloopy render build/intake-score build/intake-score-reference.wav --range 0 32
```

Gloopy 0.6.1's reference render adds a two-second tail. Its `export-stems` command skips audio tracks. Use the aligned WAVs in `build/intake-score/assets/audio/` for the unmodified stems. The game builds the same score in Lisp and runs without Gloopy.

## Verification

```sh
make check
make smoke
```

`make check` runs headlessly and checks collision, wall-blocked shots, the gate, combat, both mission outcomes, bar-aligned audio changes, and left/right warning placement. `make smoke` uses SDL's offscreen video and dummy audio drivers with Mesa software rendering. It checks pixels from the first frame, drives the entire intake route through normal game updates, and requires victory, both warning types, both machine types defeated in the opening, and an active combat stem. For the extracted executable, the equivalent is:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 ./low-water --smoke
```

The offscreen smoke test renders at 960×540 and records timing for the opening sector only. Later sectors run without the frame limiter for route verification. Timing skips the first 60 frames and retains the latest 3,600 samples. The report shows median, p95, and maximum durations for the whole frame, input and update, audio, drawing submission, buffer swap, and the pacing delay. It also shows the stage breakdown and encounter intensity of the three slowest retained frames. SBCL garbage collections and GC CPU time are reported separately, including for those slowest frames. GC CPU time can overlap with any stage and is distinct from wall time. OpenGL can defer graphics work until the swap, so these CPU-side measurements can show where the thread waited but do not measure GPU execution time.

For a desktop pass, run `./low-water --timing` (or `sbcl --noinform --script launch.lisp --timing` from source). Check mouse capture and resizing, play the encounter through, and listen with stereo headphones. Turn toward and away from the machine to check that the warning moves between channels and remains distinct as the combat layer comes in. Quit with Escape to see frame timings. The prototype defaults to a 60 Hz software deadline. Run the same route with `./low-water --timing --vsync` to compare VSync. The existing `--no-vsync` flag explicitly selects the default. Software pacing may show tearing, and a compositor or graphics driver can still block a swap with VSync disabled. The report identifies the SDL video driver, OpenGL renderer, and any SDL window events recorded on or immediately adjacent to each of the three slowest frames. Physical audio, interactive focus and input, and GPU performance still need this desktop pass.

The sandbox lacks `~/git/LispIndex` and `~/git/gloopy`. The prototype uses SBCL's native interface and generates its audio in Lisp.

For a human intake playtest, run `./low-water --playtest` and save the terminal output after quitting. It reports sector splits, active run time, deaths, and the outcome. Time on the death screen is excluded. The walkthrough can also emit splits with `--smoke --playtest` and labels those times as simulated.
