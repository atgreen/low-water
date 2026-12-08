;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

;;;; Save the Windows executable. Run with Windows SBCL (natively or under Wine):
;;;;   sbcl --noinform --non-interactive --load tools/build-windows.lisp <out.exe>
;;;; The project has no third-party Lisp systems, so this loads ASDF directly
;;;; instead of bootstrapping ocicl. It uses the all-Lisp platform, so the
;;;; only native library beside the .exe is SDL3.dll.
(require :asdf)
(let ((root (merge-pathnames "../" (make-pathname :name nil :type nil :defaults *load-truename*))))
  (asdf:load-asd (merge-pathnames "low-water.asd" root))
  (asdf:load-system "low-water/pure"))
(sb-ext:save-lisp-and-die (car (last sb-ext:*posix-argv*))
                          :executable t :application-type :gui
                          :toplevel (find-symbol "PACKAGED-MAIN" "LOW-WATER"))
