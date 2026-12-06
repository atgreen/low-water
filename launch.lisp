(load (merge-pathnames "bootstrap.lisp" *load-truename*))
(load-low-water-system "low-water/desktop")
(apply #'low-water:play (uiop:command-line-arguments))
