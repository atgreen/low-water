# Low Water — Product requirements

*Working title · First draft · December 2026*

## Product

Low Water is an original, offline single-player FPS set inside a coastal flood barrier during a night storm. You play a maintenance runner trying to reopen the evacuation channel while rogue industrial machines sweep the facility. Every gate you cycle changes the water level, opening a new route for you and sometimes for the machines.

The target player enjoys responsive first-person combat and compact campaigns with a strong sense of place. The pace is brisk, with short firefights, quiet stretches where listening pays off, and a few large scripted moments. The release target is a complete Linux game written in Common Lisp. Windows and macOS are stretch goals after Linux release readiness.

## Research and design choices

- Valve's Left 4 Dead presentation describes using peaks and valleys in enemy pressure to vary pacing across repeat runs. Low Water will apply that idea to solo play by selecting when and where eligible encounters occur inside authored spaces. Difficulty remains a player setting. [Michael Booth, The AI Systems of Left 4 Dead](https://cdn.fastly.steamstatic.com/apps/valve/2009/ai_systems_of_l4d_mike_booth.pdf)
- Raven's Black Ops 6 campaign brief emphasizes varied mission structures and fluid movement. Low Water will deliver that variety through changes in objectives, routes, and staging, with the same controls throughout. [Raven Software campaign reveal](https://blog.playstation.com/2024/06/09/call-of-duty-black-ops-6-hits-ps5-on-october-25/)
- Trepang2 and Selaco drew strongly positive Steam reviews with single-player action and authored set pieces, and Turbo Overkill provides another positive example at a faster movement pace. This shows an audience for several kinds of focused FPS, while leaving Low Water's exact pace and appeal to playtesting. [Trepang2](https://store.steampowered.com/app/1164940/TREPANG2/) · [Selaco](https://store.steampowered.com/app/1592280/Selaco/) · [Turbo Overkill](https://store.steampowered.com/app/1328350/Turbo_Overkill/)

## Core play

1. Read the room through sightlines, machinery, and enemy sounds.
2. Move through a compact space and deal with threats using three distinct weapons across the campaign. The initial arsenal is a sidearm, burst carbine, and close-range scattergun.
3. Change a gate or pump state to advance the objective. Authored water states open and close routes and create new angles for the next encounter.
4. Recover, resupply, and move on. Checkpoints precede major encounters and preserve the mission state, loadout, and encounter seed on reload.

Controls include sprint, crouch, jump, and aim down sights. Combat should give immediate visual and audio feedback for firing, impacts, damage, and enemy state changes. Three machine archetypes create distinct pressures: a fast crawler, a ranged sentinel, and a heavy machine that signals its approach before entering view. The encounter system can shift reinforcement timing and choose among authored entrances, with a cooldown after peaks. Mandatory set pieces stay authored. Every encounter seed must preserve access to the objective and a viable route.

## Content and scope

| Milestone | Player-facing deliverable |
| --- | --- |
| First playable | One 12–18 minute mission through the intake station. Two weapons, two enemy archetypes, one meaningful water-state change, one authored finale, a checkpoint, and a representative adaptive score. |
| Linux 1.0 | Three connected missions, provisionally 45–75 minutes total on a first run. The intake teaches the loop, the pump galleries test route choice under pressure, and the spillway resolves the evacuation. Three weapons, three enemy archetypes, three difficulty presets, mission replay, and a complete ending. |
| Stretch | Windows and macOS builds, each with its own distribution and hardware validation. |

Use stylized 3D industrial environments with clear silhouettes, high-contrast materials, and readable navigation in low light. Build the changing water with authored states and visual transitions. Multiplayer, partner AI, procedural maps, and physics-driven flooding are outside the release scope.

## Audio

- **Score.** Commission or license a cohesive original score with a recognizable theme. Start with sparse industrial percussion and low synth textures. Build each mission cue from synchronized exploration, tension, and combat stems. Transitions follow encounter intensity, align to musical boundaries, and settle after the fight. Preserve room for cues during the loudest combat.
- **Weapons and environments.** Author distinct firing, reload, dry-fire, and impact sounds with variation for repeated actions. Give pump rooms, metal catwalks, and exterior storm spaces identifiable acoustic signatures.
- **Threats.** Give each enemy archetype a distinctive warning sound. Position mono sources in 3D with distance falloff and basic wall occlusion. Prioritize nearby threats in a crowded mix. Pair essential warnings with an accessible visual cue.
- **Mix and settings.** Provide separate master, music, effects, and dialogue controls, subtitles for mission dialogue, and a reduced dynamic range option. Validate the mix on stereo headphones and speakers. Track redistribution and promotional rights for all shipped audio.

## Technical and release requirements

- Gameplay, encounter logic, and mission state are authored in Common Lisp. Start with SBCL and ASDF. Prototype SDL3 for native windows and input, OpenGL 3.3 core for rendering, and a native audio backend for spatial mixing and synchronized stems. Choose the audio backend after testing simultaneous playback, buffering, and device recovery on Linux. Keep native calls behind small interfaces. [SDL3 supported platforms](https://wiki.libsdl.org/SDL3/README-platforms)
- Ship an x86-64 Linux package that launches on a clean supported system without a Lisp development environment. Store settings and saves in user-writable locations. Validate mouse capture, focus changes, fullscreen, audio device changes, and checkpoint recovery. Select and record the reference Linux hardware and supported distro versions during the prototype.
- Target 60 FPS at 1080p on the reference Linux machine. Measure frame times including garbage collection during the busiest encounter. Offer configurable FOV, mouse sensitivity, key bindings, camera shake, and head bob.
- Keep credits and asset licenses with the release. Select storefront, pricing, and release date after the first playable and a review of production capacity.

## Project resources

- Consult `~/git/LispIndex` for Common Lisp libraries and reference material when evaluating dependencies for the prototype.
- Evaluate `~/git/gloopy`, a programmable DAW, for composing the score and exporting synchronized exploration, tension, and combat stems. Test stem playback and transitions in the game on Linux during the audio prototype.

## Validation gates

1. **Prototype.** Package a Linux build that boots into a graybox room, captures mouse input, supports shooting and collision, and plays a spatial threat cue over synchronized music layers. Record the hardware, build instructions, and frame-time baseline.
2. **First playable.** Recruit at least eight target players. At least six finish the mission without coaching, at least six rate combat responsiveness 4/5 or higher, and at least six identify the direction of three of four offscreen audio cues with music enabled. Run repeat sessions under different encounter seeds and verify that players regain breathing room after peaks. Log deaths, route confusion, and cue failures before committing to the other missions.
3. **Release candidate.** Complete all missions on every difficulty, including checkpoint reloads and mission replay. Verify installation and offline play on clean supported Linux systems. During a 30-minute stress run on reference hardware, maintain a 95th-percentile frame time of 16.7 ms or less at the target settings, with zero observed audio buffer underruns. Review the mix, controls, subtitles, credits, and asset rights before release.

## Open production decisions

Team size and asset budget are unknown. This draft assumes a small-team production and a compact campaign. The first playable tests that scope before more levels or final audio assets are commissioned. Storefront, price, supported Linux environments, final audio backend, and port commitments remain open.
