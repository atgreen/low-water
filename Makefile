.PHONY: all deps binary play check smoke gallery package score clean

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

check: | deps
	$(SBCL) --noinform --script check.lisp

smoke: all | deps
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --smoke

package: build/low-water-linux-x86_64.tar.gz

build/low-water-linux-x86_64.tar.gz: $(BINARY_DIR)/low-water $(BINARY_DIR)/low-water-native.so $(BINARY_DIR)/README.md $(BINARY_DIR)/docs/multigr8.md
	tar -C build -czf $@ $(patsubst build/%,%,$^)

$(BINARY_DIR)/README.md: README.md
	mkdir -p $(@D)
	cp $< $@

$(BINARY_DIR)/docs/multigr8.md: docs/multigr8.md
	mkdir -p $(@D)
	cp $< $@

gallery: all | deps
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 $(SBCL) --noinform --script launch.lisp --gallery build/gallery

# Re-render assets/music/ from the Gloopy projects in music/. Needs Gloopy (see
# docs/multigr8.md) and fetches the public-domain VSCO 2 CE orchestral samples.
score:
	tools/fetch-orchestra.sh && tools/render-score.sh

clean:
	rm -rf build/low-water-native.so $(BINARY_DIR) build/low-water-linux-x86_64.tar.gz
