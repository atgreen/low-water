(require :asdf)
(asdf:load-asd (merge-pathnames "low-water.asd" *load-truename*))
(asdf:load-system "low-water/desktop")
(apply #'low-water:play (uiop:command-line-arguments))
