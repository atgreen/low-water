(load (merge-pathnames "bootstrap.lisp" *load-truename*))
(load-low-water-system "low-water/desktop")
(sb-ext:save-lisp-and-die (first (uiop:command-line-arguments))
                         :executable t :toplevel #'low-water::packaged-main)
