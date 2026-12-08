(load (merge-pathnames "bootstrap.lisp" *load-truename*))
;; LOW_WATER_PLATFORM=lisp runs over the all-Lisp platform (src/pure/) instead
;; of the C one in native/platform.c.
(load-low-water-system (if (equal (uiop:getenv "LOW_WATER_PLATFORM") "lisp")
                           "low-water/pure"
                           "low-water/desktop"))
(apply #'low-water:play (uiop:command-line-arguments))
