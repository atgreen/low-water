(require :asdf)
(asdf:load-asd (merge-pathnames "low-water.asd" *load-truename*))
(asdf:load-system "low-water/desktop")
(sb-ext:save-lisp-and-die "build/low-water-linux-x86_64/low-water"
                         :executable t :toplevel #'low-water::packaged-main)
