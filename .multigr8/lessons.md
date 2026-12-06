# Lessons for working on Low Water in multigr8

- The sandbox has 1 CPU and 1 GiB. A full `make smoke` on llvmpipe takes 5–10 minutes; run it in the background and never alongside another SBCL or Gloopy render.
- Use `make gallery` (seconds) for art review instead of the full smoke route. Convert its PPMs to PNG with a small stdlib-only Python script (no numpy/PIL here) and look at them.
- Stage the sysroot per docs/multigr8.md; `build/` is ignored and lost between sessions.
- The `gh` token stand-in is refused for atgreen/gloopy release downloads (HTTP 403); `curl -L` the release asset and verify its sha256 instead.
- Music is composed in Gloopy (`music/`) with the VSCO 2 CE (CC0) orchestral samples, fetched outside the repo by `tools/fetch-orchestra.sh` and rendered with `make score` (~6 minutes), and the WAVs in `assets/music/` are baked into the executable. Never hand-synthesize the score in Lisp.
- Map sectors run toward +z (start row at the bottom, exit at row 1); spawn with yaw = pi. Sector 0 runs toward -z.
- When several agents share the working tree, commit with pathspecs only, and test your own files against HEAD in a temporary `git worktree` if someone else's file is mid-edit.
