;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

#-egcl (require :asdf)

(defparameter *low-water-project-directory*
  (uiop:pathname-directory-pathname *load-truename*))

#-egcl
(defun configure-low-water-dependencies ()
  (let ((runtime (uiop:xdg-data-home "ocicl/" "ocicl-runtime.lisp"))
        (vendored (merge-pathnames "ocicl/" *low-water-project-directory*)))
    (cond ((or (find-package :ocicl-runtime) (probe-file runtime))
           (unless (find-package :ocicl-runtime) (load runtime))
           ;; make deps installs the pinned systems before ASDF loads them.
           (setf (symbol-value (find-symbol "*DOWNLOAD*" :ocicl-runtime)) nil
                 (symbol-value (find-symbol "*LOCAL-ONLY*" :ocicl-runtime)) t))
          ((probe-file vendored)
           ;; No ocicl here (a CI or package build container): find the
           ;; libraries that were vendored into ocicl/ through plain ASDF.
           (asdf:initialize-source-registry
            `(:source-registry (:tree ,vendored) :inherit-configuration)))
          (t (error "Neither the ocicl runtime nor a vendored ocicl/ directory was found. Run ocicl setup and make deps.")))))

(defun load-low-water-system (system)
  #-egcl (configure-low-water-dependencies)
  (uiop:with-current-directory (*low-water-project-directory*)
    (asdf:load-asd (merge-pathnames "low-water.asd" *low-water-project-directory*))
    (asdf:load-system system)))
