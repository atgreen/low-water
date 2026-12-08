<!-- SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com> -->
<!-- SPDX-License-Identifier: GPL-3.0-or-later -->

# Low Water development in multigr8

The development sandbox has Fedora 44 x86-64, SBCL, ocicl, GCC, and GitHub CLI. It has a small memory and disk budget and no desktop display or sound device. Keep native dependencies under the project’s ignored `build/` directory. Keep DAW tools under your home directory. The game’s source checkout stays separate from both.

## First checks

From the Low Water checkout:

```sh
git status --short --branch
command -v sbcl ocicl cc pkg-config dnf rpm2archive gh
ocicl setup
make check
```

A named repository checkout may already have credentials for `git push`. If GitHub requests credentials and `gh auth status` shows no login, sign in with `gh auth login --hostname github.com --git-protocol https --web`, then run `gh auth setup-git --hostname github.com`. Complete the one-time approval in your browser. Keep credentials out of commands and logs.

## SDL3, OpenGL, and Mesa without root

If `build/sysroot/usr/lib64/pkgconfig/sdl3.pc` already exists, skip to the environment exports. Otherwise, download the Fedora packages and extract them into a private sysroot. These commands assume the Fedora 44 base image and its existing system libraries.

```sh
mkdir -p build/native-rpms build/sysroot
dnf --setopt="persistdir=$PWD/build/dnf/state" \
    --setopt="system_cachedir=$PWD/build/dnf/system" \
    --setopt="cachedir=$PWD/build/dnf/cache" \
    --setopt="*.sslcacert=$CURL_CA_BUNDLE" \
    --disablerepo=fedora-cisco-openh264 download --destdir=build/native-rpms \
    SDL3.x86_64 SDL3-devel.x86_64 libglvnd.x86_64 libglvnd-devel.x86_64 \
    libglvnd-core-devel.x86_64 libglvnd-egl.x86_64 libglvnd-glx.x86_64 \
    libglvnd-opengl.x86_64 mesa-dri-drivers.x86_64 mesa-libEGL.x86_64 \
    mesa-libGL.x86_64 mesa-libgbm.x86_64 mesa-filesystem.x86_64 \
    spirv-tools-libs.x86_64 libdrm.x86_64 \
    elfutils-libelf.x86_64 libpciaccess.x86_64 libX11-devel.x86_64 \
    libXau-devel.x86_64 libxcb-devel.x86_64 xorg-x11-proto-devel.noarch \
    libX11-xcb.x86_64 libwayland-client.x86_64 lm_sensors-libs.x86_64 libxshmfence.x86_64

for package in build/native-rpms/*.rpm; do
    rpm2archive -n - < "$package" | tar -C build/sysroot -xf - || break
done
```

Retain TLS verification. `CURL_CA_BUNDLE` is the trust bundle provided by the sandbox. If a hostname is refused, report the hostname. To diagnose libraries on a different base image, run `ldd` on `build/low-water-native.so` and `build/sysroot/usr/lib64/libEGL_mesa.so.0` under the environment below and check for missing libraries.

Export the environment in each new terminal, from the project root:

```sh
export PKG_CONFIG_SYSROOT_DIR="$PWD/build/sysroot"
export PKG_CONFIG_LIBDIR="$PWD/build/sysroot/usr/lib64/pkgconfig"
export LD_LIBRARY_PATH="$PWD/build/sysroot/usr/lib64"
export LIBGL_DRIVERS_PATH="$PWD/build/sysroot/usr/lib64/dri"
export __EGL_VENDOR_LIBRARY_FILENAMES="$PWD/build/sysroot/usr/share/glvnd/egl_vendor.d/50_mesa.json"
export LP_NUM_THREADS=1

make check
make smoke
make package
SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 \
    ./build/low-water-linux-x86_64/low-water --smoke
```

The smoke run uses Mesa llvmpipe, SDL offscreen video, and dummy audio. It verifies the automated route and audio submission. Run desktop input, listening, display, and reference-GPU tests on a physical desktop. Build and test sequentially in the sandbox. For large work, check `/sys/fs/cgroup/memory.current` and `memory.max`. Use `multigr8-build` if a container image is needed.

## LispIndex and Gloopy

The index lives at [ocicl/LispIndex](https://github.com/ocicl/LispIndex). Clone it outside the game checkout:

```sh
mkdir -p "$HOME/git"
git clone --depth 1 https://github.com/ocicl/LispIndex.git "$HOME/git/LispIndex"
```

Gloopy v0.6.1 is available as a [Fedora 44 release RPM](https://github.com/atgreen/gloopy/releases/tag/v0.6.1). Reuse the release and extracted directory if present. For a new installation:

```sh
tools="$HOME/.local/share/low-water/tools"
rpm_name=gloopy-0.6.1-1.fc44.x86_64.rpm
gloopy_root="$tools/gloopy-0.6.1"
mkdir -p "$gloopy_root" build/gloopy-rpms
gh release download v0.6.1 --repo atgreen/gloopy --pattern "$rpm_name" --dir "$tools"
digest=$(gh api repos/atgreen/gloopy/releases/tags/v0.6.1 \
    --jq '.assets[] | select(.name == "gloopy-0.6.1-1.fc44.x86_64.rpm") | .digest')
printf '%s  %s\n' "${digest#sha256:}" "$tools/$rpm_name" | sha256sum -c &&
    rpm2archive -n - < "$tools/$rpm_name" | tar -C "$gloopy_root" -xf -

dnf --setopt="persistdir=$PWD/build/dnf/state" \
    --setopt="system_cachedir=$PWD/build/dnf/system" \
    --setopt="cachedir=$PWD/build/dnf/cache" \
    --setopt="*.sslcacert=$CURL_CA_BUNDLE" \
    --disablerepo=fedora-cisco-openh264 download --destdir=build/gloopy-rpms \
    grpc.x86_64 grpc-cpp.x86_64 protobuf.x86_64 re2.x86_64 abseil-cpp.x86_64
for package in build/gloopy-rpms/*.rpm; do
    rpm2archive -n - < "$package" | tar -C "$gloopy_root" -xf - || break
done
```

Extract the whole RPM: the score uses Gloopy's bundled sfizz player and effects data, not only the binary. If `gh` is refused for the release (an HTTP 403 from api.github.com), download the same asset with `curl -L` from `https://github.com/atgreen/gloopy/releases/download/v0.6.1/$rpm_name` and fetch the digest from `https://api.github.com/repos/atgreen/gloopy/releases/tags/v0.6.1`. Keep the sha256 check either way.

Use Gloopy’s library path only for Gloopy. The score projects are `music/mission`, `music/title` and `music/stingers`. Validate one and re-render all of them into `assets/music/`:

```sh
gloopy_root="$HOME/.local/share/low-water/tools/gloopy-0.6.1"
LD_LIBRARY_PATH="$gloopy_root/usr/lib64" "$gloopy_root/usr/bin/gloopy" validate music/mission
make score
```

`make score` runs `tools/render-score.sh`, which validates each project, exports the mission stems and renders the title and stingers into `build/score-render/`. It then runs `tools/score-post.lisp` to write the 48 kHz loops into `assets/music/`. A full render takes about six minutes on one CPU. Headless rendering can print an ALSA warning about `/dev/snd/seq` and still succeed.

The tests and Gloopy commands above were exercised with the staged libraries. If you need to reclaim disk space, the downloaded RPMs and DNF cache under `build/` can be removed after extraction. Retain the sysroot and the Gloopy runtime for the next session.
