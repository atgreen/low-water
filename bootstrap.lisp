;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(require :asdf)

(defparameter *low-water-project-directory*
  (uiop:pathname-directory-pathname *load-truename*))

(defun load-low-water-system (system)
  (let ((runtime (uiop:xdg-data-home "ocicl/" "ocicl-runtime.lisp")))
    (unless (find-package :ocicl-runtime)
      (unless (probe-file runtime)
        (error "ocicl runtime missing. Run ocicl setup before building Low Water."))
      (load runtime))
    ;; make deps installs the pinned systems before ASDF loads them.
    (setf (symbol-value (find-symbol "*DOWNLOAD*" :ocicl-runtime)) nil
          (symbol-value (find-symbol "*LOCAL-ONLY*" :ocicl-runtime)) t)
    (uiop:with-current-directory (*low-water-project-directory*)
      (asdf:load-asd (merge-pathnames "low-water.asd" *low-water-project-directory*))
      (asdf:load-system system))))
