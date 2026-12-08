# SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
# SPDX-License-Identifier: GPL-3.0-or-later

.PHONY: all deps binary play play-lisp check smoke gallery title-gif balance package score clean windows-toolchain windows-native windows package-windows

SBCL ?= sbcl
OCICL ?= ocicl
BINARY_DIR := build/low-water-linux-x86_64
LISP_SOURCES := $(wildcard src/*.lisp) $(wildcard assets/music/*.wav) low-water.asd bootstrap.lisp ocicl.csv

all: build/low-water-native.so

deps:
	$(OCICL) install

build/low-water-native.so: native/platform.c
	mkdir -p build
	$(CC) $(CPPFLAGS) $(CFLAGS) -std=c11 -O2 -Wall -Wextra -Werror -fPIC -shared -Wl,-z,defs $$(pkg-config --cflags sdl3 gl) $< -o $@ $(LDFLAGS) $$(pkg-config --libs sdl3 gl) -lm

binary: $(BINARY_DIR)/low-water $(BINARY_DIR)/low-water-native.so

$(BINARY_DIR)/low-water: package.lisp $(LISP_SOURCES) | deps
	mkdir -p $(@D)
	$(SBCL) --noinform --script $< $@.tmp
	mv $@.tmp $@

$(BINARY_DIR)/low-water-native.so: build/low-water-native.so
	mkdir -p $(@D)
	cp $< $@

play: all | deps
	$(SBCL) --noinform --script launch.lisp

# The same game over the all-Lisp platform (src/pure/): no C library needed.
# LOW_WATER_PLATFORM=lisp also works with smoke, gallery and title-gif.
play-lisp: | deps
	LOW_WATER_PLATFORM=lisp $(SBCL) --noinform --script launch.lisp

check: | deps
	$(SBCL) --noinform --script check.lisp

# make smoke MISSION=2 drives a single mission; plain make smoke drives every
# playable mission in turn.
smoke: all | deps
ifdef MISSION
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --smoke --mission $(MISSION)
else
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --smoke --mission 1
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --smoke --mission 2
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --smoke --mission 3
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --smoke --mission 4
endif

package: build/low-water-linux-x86_64.tar.gz

build/low-water-linux-x86_64.tar.gz: $(BINARY_DIR)/low-water $(BINARY_DIR)/low-water-native.so $(BINARY_DIR)/README.md $(BINARY_DIR)/LICENSE $(BINARY_DIR)/docs/multigr8.md
	tar -C build -czf $@ $(patsubst build/%,%,$^)

$(BINARY_DIR)/README.md: README.md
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
title-gif: all | deps
	rm -rf build/title-loop
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --title-loop build/title-loop
	$(SBCL) --script tools/make-gif.lisp build/title-loop 98 12.5 docs/images/title.gif

gallery: all | deps
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --gallery build/gallery

# Re-render assets/music/ from the Gloopy projects in music/. Needs Gloopy (see
# docs/multigr8.md) and fetches the public-domain VSCO 2 CE orchestral samples.
score:
	tools/fetch-orchestra.sh && tools/render-score.sh

# Windows x86-64 cross-build. windows-native cross-compiles the SDL3/OpenGL bridge
# with MinGW-w64 (tools/windows-toolchain.sh extracts it without root). The
# executable must be saved by Windows SBCL: set WINDOWS_SBCL to its sbcl.exe, run
# under $(WINE) unless WINE is set empty on a Windows host.
WINDOWS_DIR := build/low-water-windows-x86_64
MINGW_ROOT ?= build/mingw-sysroot
MINGW_SYSROOT := $(MINGW_ROOT)/usr/x86_64-w64-mingw32/sys-root
MINGW_CC ?= $(MINGW_ROOT)/usr/bin/x86_64-w64-mingw32-gcc
WINE ?= wine
WINDOWS_SBCL ?=

windows-toolchain:
	tools/windows-toolchain.sh

# Windows runs over the all-Lisp platform (src/pure/), so SDL3.dll is the only
# native library it ships; native/platform.c is not cross-compiled.
windows-native: $(WINDOWS_DIR)/SDL3.dll

$(WINDOWS_DIR)/SDL3.dll: | windows-toolchain
	mkdir -p $(@D)
	cp $(MINGW_SYSROOT)/mingw/bin/SDL3.dll $@

windows: windows-native $(WINDOWS_DIR)/low-water.exe

$(WINDOWS_DIR)/low-water.exe: tools/build-windows.lisp $(LISP_SOURCES) $(wildcard src/pure/*.lisp)
	@test -n "$(WINDOWS_SBCL)" || { echo "Set WINDOWS_SBCL to a Windows sbcl.exe (run under WINE=$(WINE))."; exit 1; }
	mkdir -p $(@D)
	$(WINE) "$(WINDOWS_SBCL)" --noinform --non-interactive --load tools/build-windows.lisp $@.tmp.exe
	mv $@.tmp.exe $@

package-windows: build/low-water-windows-x86_64.zip

build/low-water-windows-x86_64.zip: windows $(WINDOWS_DIR)/README.md $(WINDOWS_DIR)/LICENSE
	rm -f $@
	cd build && zip -qr $(notdir $@) $(notdir $(WINDOWS_DIR))

$(WINDOWS_DIR)/README.md: README.md
	mkdir -p $(@D)
	cp $< $@

$(WINDOWS_DIR)/LICENSE: LICENSE
	mkdir -p $(@D)
	cp $< $@

clean:
	rm -rf build/low-water-native.so $(BINARY_DIR) build/low-water-linux-x86_64.tar.gz build/windows $(WINDOWS_DIR) build/low-water-windows-x86_64.zip
