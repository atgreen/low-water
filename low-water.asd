;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(asdf:defsystem "low-water"
  :description "Low Water: an original first-person shooter in Common Lisp"
  :author "Anthony Green <green@moxielogic.com>"
  :license "GPL-3.0-or-later"
  :version "1.3.0"
  :depends-on (#-egcl "bordeaux-threads")
  :serial t
  :components ((:file "src/game") (:file "src/progress") (:file "src/audio")))

;; GL errors are checked once per frame (LW-SCENE-OK), not after every call.
#-egcl (pushnew :cl-opengl-no-check-error *features*)

(asdf:defsystem "low-water/desktop"
  :depends-on ("low-water" #-egcl "cffi" #-egcl "static-vectors"
               #-egcl "float-features" #-egcl "cl-opengl")
  :serial t
  :components ((:file "src/platform/data") (:file "src/platform/bindings")
               #+egcl (:file "src/platform/enums")
               #+(and egcl (not egcl-js)) (:file "src/platform/egcl")
               #+egcl-js (:file "src/platform/browser")
               #-egcl-js (:file "src/platform/ffi")
               (:file "src/platform/platform")
               (:file "src/input") (:file "src/scene") (:file "src/hud") (:file "src/desktop")))
