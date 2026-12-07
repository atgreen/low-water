(asdf:defsystem "low-water"
  :description "Low Water: an original first-person shooter in Common Lisp"
  :serial t
  :components ((:file "src/game") (:file "src/progress") (:file "src/audio")))

(asdf:defsystem "low-water/desktop"
  :depends-on ("low-water")
  :serial t
  :components ((:file "src/native") (:file "src/scene") (:file "src/hud") (:file "src/desktop")))
