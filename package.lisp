;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

;;;; Save the Low Water executable:
;;;;   sbcl --noinform --script package.lisp OUTPUT
;;;;   LOW_WATER_OUTPUT=OUTPUT egcl --no-init --load package.lisp
;;;; For SBCL, the pinned libraries are found in ocicl/ (filled by `make deps`) through
;;;; plain ASDF, so this needs no ocicl runtime: release builds run it in
;;;; Fedora and Debian containers and on Windows. On Windows the result is a GUI
;;;; executable that ships beside SDL3.dll.
#-egcl (require :asdf)
(let ((root (make-pathname :name nil :type nil :defaults *load-truename*)))
  #-egcl
  (asdf:initialize-source-registry
   `(:source-registry (:tree ,(merge-pathnames "ocicl/" root)) :inherit-configuration))
  (asdf:load-asd (merge-pathnames "low-water.asd" root))
  (asdf:load-system "low-water/desktop"))
#+egcl
(egcl-ext:save-lisp-and-die (uiop:getenv "LOW_WATER_OUTPUT")
                             :executable t :application t :toplevel #'low-water::packaged-main)
#-egcl
(sb-ext:save-lisp-and-die (first (uiop:command-line-arguments))
                          :executable t
                          ;; Leave the whole command line to the game: otherwise the
                          ;; runtime itself answers --version and --help.
                          :save-runtime-options t
                          #+win32 :application-type #+win32 :gui
                          :toplevel (find-symbol "PACKAGED-MAIN" "LOW-WATER"))
