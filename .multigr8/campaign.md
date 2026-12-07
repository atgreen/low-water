# Low Water campaign plan

Four missions, 5–6 sectors each, each with its own colour theme and Gloopy score variation.
A /loop works through the steps below one verified step per iteration. Tick each step off
with a one-line note.

## Story

You are the barrier's last on-shift maintenance technician. The storm surge shorted the
station's control core, and its maintenance machines still run their flood-emergency
routine: seal and defend every space, which now includes keeping you out. Each mission
brings you closer to the core; the last one shuts it down. Told through short briefing
screens between missions and in-world signs and terminals, with no cutscenes.

## Missions

1. **Intake Station:** the existing six sectors (crawlers, sentinels, skitters; rising flood and pumps).
2. **Tidal Locks:** lock chambers and valve galleries.
   - New enemy: shielded wardens, hit from behind or on the exposed core.
   - Water twist: lock chambers you fill and empty to reach raised walkways or drown machines.
   - Water snakes: smooth, slithery eels in water deeper than about 0.4 m.
3. **Storm Deck:** the barrier crest, open to the sky.
   - New enemy: flying drones.
   - Water twist: waves sweep the deck, so you time crossings between them.
4. **Control Core:** flooded server halls with total flooding you climb away from, and a boss (the core's maintenance rig).

## Steps

- [x] 1. Balance mission 1 with the headless sim and a less perfect autopilot. *Done:* `make balance`. The hatch stays locked until a sector's machines are dead, the pumps can be re-run every 40 s, machines path around walls, stragglers hunt you, retries restore 70 integrity, and tougher machines put the imperfect bot through 2–5 deaths with real tension in the middle sectors.
- [x] 2. Campaign framework: missions, mission select, saves and best times, briefings, difficulty, story text. *Done:* `*missions*` in game.lisp (missions 2–4 show "In preparation" until they have sectors), `src/progress.lisp` saving to XDG, campaign and briefing screens, and Relaxed/Standard/Hard difficulty.
- [x] 3. Mission 2 part A: maps, theme, lock-chamber fill and drain. *Done:* walkways and stairs (tiles 1–3), lock chambers (L, v/V, D gates, Q raised control), floating and drowning machines, five Tidal Locks sectors with verdigris and algae dressing, and `--mission N` plus `make smoke MISSION=N`.
- [x] 4. Mission 2 part B: warden enemy. *Done:* a curved shield turns frontal fire, the core on its back takes double damage, it turns slowly enough to flank, rears up and slams, then vents with the core open. It is in three sectors, the autopilot flanks it, and the smoke test passes both missions.
- [x] 5. Mission 2 part C: water snakes, plus any renderer primitive they need. *Done:* the `lw_ellipsoid` primitive, and eels built as chains of overlapping tapered segments with bioluminescent spots. They only appear in water deeper than 0.45 m, strike and dive, and never hold a hatch. Smoke passes both missions.
- [x] 6. Mission 2 part D: polish, gallery review, smoke coverage. *Done:* crew log terminals (T tile) in every map sector of both missions, eel ripple wake, and Tidal Locks balanced with the human-like bot (all six runs win with 3–6 deaths). The unlock code is ↑↓↑↓←←→→ on the campaign screen.
- [x] 7. Mission 3 Storm Deck: maps, open sky, drones, sweeping waves. *Done:* open sky (cloud deck, lightning bolts, sea, rain, lamp posts), `%` parapets, five crest sectors with logs, drones built from ellipsoids, and waves with shelter. Balanced so every human-like run finishes; it is harder than missions 1–2, partly because the bot never shelters. Smoke passes all three missions.
- [x] 8. Mission 4 Control Core: maps, total flood, boss, ending and credits. *Done:* dead pumps and fast floods, `Y` exits on walkways, server-rack dressing, five sectors. The maintenance rig has three cores, slow turning, a knee-high sweeping beam (two in phase 3) and skitter launches. Ending epilogue and credits. Smoke passes all four missions. Also Gerstner water surfaces and longer wave pushes.
- [x] 9. Weapon and upgrade carry-over, and optional secrets per mission. *Done:* the harpoon gun (recovered in the eel cistern, carried on; pierces, double damage to eels), two salvage caches per mission, and a permanent upgrade per mission for finding them all (carbine magazine, scattergun choke, quick reload, plating). Smoke passes all four missions.
- [x] 10. Music and sound: a Gloopy score variation per mission, and effects for every new event. *Done (audio agent):* Gloopy scores for Tidal Locks (D Dorian), Storm Deck (G minor) and Control Core (C Phrygian) with a boss layer and an ending piece; ambience for themes 5–7; effects for every new event including the rig hum, beam whine and beam cut. Not yet heard by a person.
- [x] 11. Final pass: README, RELEASE.md and docs, gallery review, package build. *Done:* the README and release checklist cover the campaign. The gallery review (59 shots) led to billowing storm clouds and smoother ellipsoids. `make package` at `23711ab` built a 123 MB archive (sha256 d3181b30…5ddb3), which passed the Control Core smoke test unpacked in a clean directory.

## Blocked or waiting on the user

- The Storm Deck could do with a human playtest: the bot never shelters from waves, so its death counts (median about 10) overstate the difficulty.
