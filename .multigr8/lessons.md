# Lessons for working on Low Water in multigr8

- The sandbox has 1 CPU and 1 GiB. A full `make smoke` on llvmpipe takes 5–10 minutes; run it in the background and never alongside another SBCL or Gloopy render.
- Use `make gallery` (seconds) for art review instead of the full smoke route. Convert its PPMs to PNG with a small stdlib-only Python script (no numpy/PIL here) and look at them.
- Stage the sysroot per docs/multigr8.md; `build/` is ignored and lost between sessions.
- The `gh` token stand-in is refused for atgreen/gloopy release downloads (HTTP 403); `curl -L` the release asset and verify its sha256 instead.
- Music is composed in Gloopy (`music/`) with the VSCO 2 CE (CC0) orchestral samples, fetched outside the repo by `tools/fetch-orchestra.sh` and rendered with `make score` (~6 minutes), and the WAVs in `assets/music/` are baked into the executable. Never hand-synthesize the score in Lisp.
- Map sectors run toward +z (start row at the bottom, exit at row 1); spawn with yaw = pi. Sector 0 runs toward -z.
- When several agents share the working tree, commit with pathspecs only, and test your own files against HEAD in a temporary `git worktree` if someone else's file is mid-edit.

## Balancing
- `make balance` runs two headless autopilots in seconds to a few minutes, with no rendering. The perfect smoke autopilot only proves the game can be finished; difficulty needs the imperfect bot in `tools/sim-human.lisp`. That bot has a reaction delay, aim error and lag, a field-of-view penalty and only occasional dodges, and it uses `path-toward` to get around walls.
- Bot bugs look like balance problems. Check a `STUCK` dump or a trace (`(defparameter cl-user::*debug* t)`) before retuning the game.
- Sentinel range is the most sensitive difficulty setting: 11 m was trivial and 14 m was brutal. 12.5 m works.
- Never let `sort` loose on a list that `remove-if-not` might share with game state; copy it first.
- Run `tools/sim.lisp` and check that it printed `RESULT WON` before committing. It loads the desktop system, so it catches redefinitions that `make check` (core system only) cannot. Example: a `wall-top` in game.lisp was silently replaced by scene.lisp's version. Never chain `git commit` after a command whose failure you do not test.
- `make smoke` runs each mission as a separate SBCL process that compiles the source when it starts. Editing `src/` while it runs makes later missions test half-written code. Stay off the source until the run finishes, or write new work to files that aren't loaded yet.
- Any new machine kind must be added to every `ecase` on `machine-kind` and `machine-mode`. A warden reached the crawler-only `:recover` mode through `damage-machine`.
- Tune each mission with `tools/sim-human.lisp --end-toplevel-options --mission N`. If the bot loops on deaths at one spot, the usual cause is two sentinels covering a gate landing, or a checkpoint saved in a bad spot.
- New `machine-kind` values also need cases in `smoke-aim-height` (desktop.lisp), `update-lock` drowning, `draw-world` dispatch and the explode debris. Eels and drones use `machine-lift` for their hitbox height.
- Movement and support used different radii (collision 0.25, standing 0.12), so a runner could drop off a ledge and stay wedged in its side. `move-actor` now ignores walls the actor already overlaps. When a bot jitters in place, test `move-actor` at that spot first.
- The smoke route has a frame cap (now 7000) and finale-specific asserts. Long boss missions and reserve-less finales need both adjusted.
- Collision boxes for things that draw themselves (the rig) use `+hidden-material+`, so `draw-world` and the dressing skip them.

