.PHONY: all play check smoke package clean

all: build/low-water-native.so

build/low-water-native.so: native/platform.c
	mkdir -p build
	$(CC) $(CPPFLAGS) $(CFLAGS) -std=c11 -O2 -Wall -Wextra -Werror -fPIC -shared -Wl,-z,defs $$(pkg-config --cflags sdl3 gl) $< -o $@ $(LDFLAGS) $$(pkg-config --libs sdl3 gl) -lm

play: all
	sbcl --noinform --script launch.lisp

check:
	sbcl --noinform --script check.lisp

smoke: all
	SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 sbcl --noinform --script launch.lisp --smoke

package: build/low-water-linux-x86_64.tar.gz

build/low-water-linux-x86_64.tar.gz: $(wildcard src/*.lisp) low-water.asd package.lisp build/low-water-native.so README.md
	mkdir -p build/low-water-linux-x86_64
	sbcl --noinform --script package.lisp
	cp build/low-water-native.so README.md build/low-water-linux-x86_64/
	tar -C build -czf $@ low-water-linux-x86_64

clean:
	rm -rf build/low-water-native.so build/low-water-linux-x86_64 build/low-water-linux-x86_64.tar.gz
