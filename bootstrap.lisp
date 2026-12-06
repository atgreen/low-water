(require :asdf)

(defun load-low-water-system (system)
  (let* ((project (uiop:pathname-directory-pathname *load-truename*))
         (runtime (uiop:xdg-data-home "ocicl/" "ocicl-runtime.lisp")))
    (unless (find-package :ocicl-runtime)
      (unless (probe-file runtime)
        (error "ocicl runtime missing. Run ocicl setup before building Low Water."))
      (load runtime))
    ;; make deps installs the pinned systems before ASDF loads them.
    (setf (symbol-value (find-symbol "*DOWNLOAD*" :ocicl-runtime)) nil
          (symbol-value (find-symbol "*LOCAL-ONLY*" :ocicl-runtime)) t)
    (uiop:with-current-directory (project)
      (asdf:load-asd (merge-pathnames "low-water.asd" project))
      (asdf:load-system system))))
