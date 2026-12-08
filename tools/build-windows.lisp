;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

;;;; Save the Windows executable. Run with Windows SBCL (natively or under Wine):
;;;;   sbcl --noinform --non-interactive --load tools/build-windows.lisp <out.exe>
;;;; It finds the pinned libraries that `make deps` downloaded into ocicl/
;;;; through ASDF directly, so Windows needs no ocicl runtime. The only native
;;;; library beside the .exe is SDL3.dll.
(require :asdf)
(let ((root (merge-pathnames "../" (make-pathname :name nil :type nil :defaults *load-truename*))))
  (asdf:initialize-source-registry
   `(:source-registry (:tree ,(merge-pathnames "ocicl/" root)) :inherit-configuration))
  (asdf:load-asd (merge-pathnames "low-water.asd" root))
  (asdf:load-system "low-water/desktop"))
(sb-ext:save-lisp-and-die (car (last sb-ext:*posix-argv*))
                          :executable t :application-type :gui
                          :toplevel (find-symbol "PACKAGED-MAIN" "LOW-WATER"))
