# SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
# SPDX-License-Identifier: GPL-3.0-or-later

.PHONY: all deps binary play record credits check smoke gallery title-gif balance package score clean windows-toolchain windows-sdl windows package-windows

SBCL ?= sbcl
OCICL ?= ocicl
BINARY_DIR := build/low-water-linux-x86_64
WINDOWS_DIR := build/low-water-windows-x86_64
LISP_SOURCES := $(wildcard src/*.lisp) $(wildcard src/platform/*.lisp) $(wildcard assets/music/*.wav) low-water.asd bootstrap.lisp ocicl.csv

all: binary

# EGCL supplies its own FFI and threads. Keep this executable separate
# from the SBCL build and pass game arguments to the image.
EGCL ?= egcl
EGCL_BINARY := build/egcl/low-water
.PHONY: egcl egcl-play egcl-check egcl-smoke egcl-package
egcl: $(EGCL_BINARY)

$(EGCL_BINARY): package.lisp $(filter-out ocicl.csv,$(LISP_SOURCES))
	mkdir -p $(@D)
	LOW_WATER_OUTPUT=$@.tmp $(EGCL) --no-init --load $<
	mv -f $@.tmp $@

egcl-play: egcl
	$(EGCL_BINARY) $(if $(MISSION),--mission $(MISSION)) $(if $(SECTOR),--sector $(SECTOR))

egcl-check:
	$(EGCL) --no-init --load check.lisp

egcl-smoke: egcl
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(EGCL_BINARY) --smoke $(if $(MISSION),--mission $(MISSION))

egcl-package: build/egcl/low-water-linux-x86_64.tar.gz

build/egcl/low-water-linux-x86_64.tar.gz: $(EGCL_BINARY) README.md LICENSE CREDITS.md docs/multigr8.md
	tar -czf $@ --mode='u+rw,go+rX' --transform='s,^build/egcl/,,' --transform='s,^,low-water-linux-x86_64/,' $^

deps:
	$(OCICL) install

binary: $(BINARY_DIR)/low-water

$(BINARY_DIR)/low-water: package.lisp $(LISP_SOURCES) | deps
	mkdir -p $(@D)
	$(SBCL) --noinform --script $< $@.tmp
	mv $@.tmp $@

# make play MISSION=1 SECTOR=4 starts straight in that sector (no records are saved).
play: | deps
	$(SBCL) --noinform --script launch.lisp $(if $(MISSION),--mission $(MISSION)) $(if $(SECTOR),--sector $(SECTOR))

# make record plays normally and saves the session, with its audio, to build/playthrough.mp4.
record: | deps
	mkdir -p build
	$(SBCL) --noinform --script launch.lisp --record build/playthrough.mp4

check: | deps
	$(SBCL) --noinform --script check.lisp

# make smoke drives every playable mission in turn; make smoke MISSION=2 drives one.
smoke: | deps
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --smoke $(if $(MISSION),--mission $(MISSION))

package: build/low-water-linux-x86_64.tar.gz

build/low-water-linux-x86_64.tar.gz: $(BINARY_DIR)/low-water $(BINARY_DIR)/README.md $(BINARY_DIR)/LICENSE $(BINARY_DIR)/CREDITS.md $(BINARY_DIR)/docs/multigr8.md
	tar -C build -czf $@ $(patsubst build/%,%,$^)

$(BINARY_DIR)/README.md: README.md
	mkdir -p $(@D)
	cp $< $@

# CREDITS.md with the license texts of the pinned Common Lisp libraries, as
# ocicl collects them, appended: the one credits file shipped in each SBCL archive.
credits: build/CREDITS.md

build/CREDITS.md: CREDITS.md ocicl.csv | deps
	mkdir -p $(@D)
	{ cat CREDITS.md; printf '\n### Common Lisp libraries\n\n```\n'; $(OCICL) collect-licenses; printf '```\n'; } > $@.tmp
	mv $@.tmp $@

$(BINARY_DIR)/CREDITS.md $(WINDOWS_DIR)/CREDITS.md: build/CREDITS.md
	mkdir -p $(@D)
	cp $< $@

$(BINARY_DIR)/LICENSE: LICENSE
	mkdir -p $(@D)
	cp $< $@

$(BINARY_DIR)/docs/multigr8.md: docs/multigr8.md
	mkdir -p $(@D)
	cp $< $@

# Headless balance check: the smoke autopilot, then six imperfect "human-like"
# playthroughs (reaction delay, aim error, slower movement) reporting deaths,
# lowest integrity and peak flood per sector.
balance: deps
	$(SBCL) --noinform --non-interactive --load tools/sim.lisp --end-toplevel-options --mission 1
	$(SBCL) --noinform --non-interactive --load tools/sim.lisp --end-toplevel-options --mission 2
	$(SBCL) --noinform --non-interactive --load tools/sim.lisp --end-toplevel-options --mission 3
	$(SBCL) --noinform --non-interactive --load tools/sim.lisp --end-toplevel-options --mission 4
	$(SBCL) --noinform --non-interactive --load tools/sim-human.lisp

# The README's title animation: one seamless loop of the title screen.
title-gif: | deps
	rm -rf build/title-loop
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --title-loop build/title-loop
	$(SBCL) --script tools/make-gif.lisp build/title-loop 98 12.5 docs/images/title.gif

gallery: | deps
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --gallery build/gallery

# Re-render assets/music/ from the Gloopy projects in music/. Needs Gloopy (see
# docs/multigr8.md) and fetches the public-domain VSCO 2 CE orchestral samples.
score:
	tools/fetch-orchestra.sh && tools/render-score.sh

# Windows x86-64 build. tools/windows-toolchain.sh extracts Fedora's MinGW
# SDL3.dll without root; it is the only native library shipped. The executable
# must be saved by Windows SBCL: set WINDOWS_SBCL to its sbcl.exe, run under
# $(WINE) unless WINE is set empty on a Windows host.
MINGW_ROOT ?= build/mingw-sysroot
MINGW_SYSROOT := $(MINGW_ROOT)/usr/x86_64-w64-mingw32/sys-root
WINE ?= wine
WINDOWS_SBCL ?=

windows-toolchain:
	tools/windows-toolchain.sh

windows-sdl: $(WINDOWS_DIR)/SDL3.dll

$(WINDOWS_DIR)/SDL3.dll: | windows-toolchain
	mkdir -p $(@D)
	cp $(MINGW_SYSROOT)/mingw/bin/SDL3.dll $@

windows: windows-sdl $(WINDOWS_DIR)/low-water.exe

$(WINDOWS_DIR)/low-water.exe: package.lisp $(LISP_SOURCES)
	@test -n "$(WINDOWS_SBCL)" || { echo "Set WINDOWS_SBCL to a Windows sbcl.exe (run under WINE=$(WINE))."; exit 1; }
	mkdir -p $(@D)
	$(WINE) "$(WINDOWS_SBCL)" --noinform --script package.lisp $@.tmp.exe
	mv $@.tmp.exe $@

package-windows: build/low-water-windows-x86_64.zip

build/low-water-windows-x86_64.zip: windows $(WINDOWS_DIR)/README.md $(WINDOWS_DIR)/LICENSE $(WINDOWS_DIR)/CREDITS.md
	rm -f $@
	cd build && zip -qr $(notdir $@) $(notdir $(WINDOWS_DIR))

$(WINDOWS_DIR)/README.md: README.md
	mkdir -p $(@D)
	cp $< $@

$(WINDOWS_DIR)/LICENSE: LICENSE
	mkdir -p $(@D)
	cp $< $@

clean:
	rm -f $(EGCL_BINARY) $(EGCL_BINARY).tmp
	rm -rf $(BINARY_DIR) build/low-water-linux-x86_64.tar.gz build/windows $(WINDOWS_DIR) build/low-water-windows-x86_64.zip
