(asdf:defsystem "low-water"
  :description "Low Water encounter prototype"
  :serial t
  :components ((:file "src/game") (:file "src/audio")))

(asdf:defsystem "low-water/desktop"
  :depends-on ("low-water")
  :components ((:file "src/desktop")))
