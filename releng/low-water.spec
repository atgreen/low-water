# SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
# SPDX-License-Identifier: GPL-3.0-or-later

Name:           low-water
Version:        0.0.0
Release:        1%{?dist}
Summary:        First-person shooter in Common Lisp

License:        GPL-3.0-or-later
URL:            https://github.com/atgreen/low-water
Source0:        low-water-%{version}.tar.gz
ExclusiveArch:  x86_64

# The executable is an SBCL image with its core appended: stripping it, or
# splitting out debug information, corrupts the core.
%global debug_package %{nil}
%global _build_id_links none
%global __strip /bin/true
%global __brp_strip %{nil}
%global __brp_strip_comment_note %{nil}
%global __brp_strip_static_archive %{nil}

BuildRequires:  sbcl
BuildRequires:  make
# cl-opengl loads libGL when the image is built.
BuildRequires:  libglvnd-glx

# SDL 3 and OpenGL are loaded at run time, so rpm cannot discover them.
Requires:       SDL3
Requires:       libglvnd-glx
Recommends:     mesa-dri-drivers

%description
Low Water is a free software first-person shooter written in Common Lisp.
The flood barrier is failing; fight its maintenance machines through four
missions to open the channel before the water rises. It runs on SDL 3 and
OpenGL 3.3 and carries its orchestral score inside the executable.

%prep
%autosetup

%build
# The Lisp libraries are vendored in ocicl/ in the source tarball.
make binary OCICL=true

%install
install -D -m 0755 build/low-water-linux-x86_64/low-water %{buildroot}%{_bindir}/low-water
install -D -m 0644 releng/low-water.desktop %{buildroot}%{_datadir}/applications/low-water.desktop
install -D -m 0644 build/CREDITS.md %{buildroot}%{_datadir}/licenses/%{name}/CREDITS.md

%files
%license LICENSE
%license %{_datadir}/licenses/%{name}/CREDITS.md
%doc README.md
%{_bindir}/low-water
%{_datadir}/applications/low-water.desktop

%changelog
* Tue Dec 08 2026 Anthony Green <green@moxielogic.com> - 0.0.0-1
- Initial package
