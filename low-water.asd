;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(asdf:defsystem "low-water"
  :description "Low Water: an original first-person shooter in Common Lisp"
  :author "Anthony Green <green@moxielogic.com>"
  :license "GPL-3.0-or-later"
  :serial t
  :components ((:file "src/game") (:file "src/progress") (:file "src/audio")))

(asdf:defsystem "low-water/desktop"
  :depends-on ("low-water")
  :serial t
  :components ((:file "src/native") (:file "src/input") (:file "src/scene") (:file "src/hud")
               (:file "src/desktop")))

;;; The same game over a platform written entirely in Common Lisp: SDL3 and
;;; OpenGL are called directly, with no C of our own (native/platform.c is kept
;;; as the reference).
(asdf:defsystem "low-water/pure"
  :depends-on ("low-water")
  :serial t
  :components ((:file "src/pure/data") (:file "src/pure/ffi") (:file "src/pure/platform")
               (:file "src/input") (:file "src/scene") (:file "src/hud") (:file "src/desktop")))
