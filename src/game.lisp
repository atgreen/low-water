;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(defpackage #:low-water
  (:use #:cl)
  (:export #:play))
(in-package #:low-water)

(defun build-version ()
  "The version in low-water.asd, marked -dev when built from a git checkout
that has moved on from that release's tag. Without git, or outside a
checkout (as in the release packages' builds), the plain version."
  (let* ((system (asdf:find-system "low-water"))
         (base (asdf:component-version system))
         (root (asdf:system-source-directory system))
         (described (and (probe-file (merge-pathnames ".git" root))
                         (ignore-errors
                          (uiop:run-program (list "git" "-C" (namestring root) "describe" "--tags" "--always")
                                            :output '(:string :stripped t) :error-output nil)))))
    (if (or (null described) (equal described (format nil "v~A" base)))
        base
        (format nil "~A-dev" base))))

(defparameter *version* (build-version)
  "Worked out when the game is loaded, so a saved executable keeps it.")

(defun seeded-random-state (seed)
  "A random state that always yields the same sequence for SEED, where the
implementation can seed one; elsewhere a fresh random state."
  #+sbcl (sb-ext:seed-random-state seed)
  #+(or ecl clasp) (make-random-state seed)
  #-(or sbcl ecl clasp) (progn seed (make-random-state t)))

(defstruct world-box x y z width height depth material)
(defstruct machine
  (kind :crawler) (x 5.6) (z -8.1) (health 3)
  (attack-time 0.0) (warning-time 0.0) charging
  ;; Presentation state: facing, hit flash, time since destruction, gait.
  (yaw 0.0) (hit-time 0.0) (dead-time 0.0) (stride 0.0) (step-time 0.0)
  (charge-x 0.0) (charge-z 0.0)
  ;; Behaviour: MODE is NIL, :WINDUP, :POUNCE or :RECOVER. DELAY keeps an ambusher
  ;; dormant until the gate has been open that long. PHASE desynchronises weaving.
  (mode nil) (mode-time 0.0) (delay 0.0) (phase 0.0) (emerged nil) (alert nil)
  (waypoint nil) (repath 0.0) (drown 0.0)
  ;; Sentinels: the heading a head sweeps about while it cannot see the runner.
  (watch nil)
  ;; Eels: recent head positions (newest first) for the body to follow, and head height.
  (trail nil) (lift 0.0)
  ;; The rig: health of its three coolant cores, the core a round last struck,
  ;; and the angle of its sweeping beam.
  (cores nil) (struck nil) (angle 0.0))

(defun machine-height (machine)
  (ecase (machine-kind machine) (:crawler 1.25) (:sentinel 2.0) (:skitter 0.56) (:warden 1.9) (:eel 0.4) (:drone 0.5) (:rig 2.9)))

(defun intake-machines ()
  (list (make-machine)
        (make-machine :kind :sentinel :x 6.5 :z -9.0 :health 5 :attack-time 0.4)))

(defstruct sector
  label objective approach prompt
  (theme 0) walls gate floor water markers fittings
  start panel exit machines
  panel-route exit-route
  reserves breakers
  ;; Lock chambers: boxes over the chamber floor, and the valve that floods them.
  locks valve lock-doors
  ;; A crew log terminal, and the lines it shows.
  terminal log
  ;; Hidden salvage caches.
  caches
  ;; Ceiling height over each tile, indexed (row column), 0.0 under solid wall;
  ;; NIL where the whole sector has the one ceiling on top of its walls.
  ceilings
  ;; Signature set pieces, as (kind x z), or (kind) for one that is not in one place.
  set-pieces)

(defun tile-point (column row)
  (list (* 3.0 column) (* -3.0 row)))

(defconstant +room-height+ 3.2 "Wall height, and the ceiling over most of a sector.")
(defconstant +low-ceiling+ 2.4 "A crawlway ceiling: clear of a jump from the floor, no more.")

(defun ceiling-height (sector x z)
  "The ceiling over X Z, or NIL where SECTOR has no ceiling map or X Z is in a wall."
  (let ((grid (sector-ceilings sector))
        (row (round z -3.0)) (column (round x 3.0)))
    (when (and grid (array-in-bounds-p grid row column))
      (let ((h (aref grid row column)))
        (and (plusp h) h)))))

(defun ceiling-map (map regions)
  "Heights over each tile of MAP: the room height, raised or lowered by REGIONS of
(column row columns rows height). Under a low ceiling there is no climbing, and
nothing tall stands next to it: no hatch, gate or lock gate."
  (let* ((rows (length map)) (columns (length (first map)))
         (grid (make-array (list rows columns) :element-type 'single-float :initial-element 0.0)))
    (flet ((tile (row column) (char (nth row map) column)))
      (dotimes (row rows)
        (dotimes (column columns)
          (unless (find (tile row column) "#%G")
            (setf (aref grid row column) +room-height+))))
      (loop for (column row columns* rows* height) in regions
            do (loop for r from row below (+ row rows*)
                     do (loop for c from column below (+ column columns*)
                              when (plusp (aref grid r c))
                                do (when (< height +room-height+)
                                     (assert (not (find (tile r c) "123QYRLvDfSXG")) ()
                                             "Low ceiling over ~A at ~D ~D." (tile r c) c r)
                                     (loop for (dc dr) in '((1 0) (-1 0) (0 1) (0 -1))
                                           do (assert (not (find (tile (+ r dr) (+ c dc)) "SXYGD")) ()
                                                      "Low ceiling beside ~A at ~D ~D."
                                                      (tile (+ r dr) (+ c dc)) c r)))
                                   (setf (aref grid r c) (float height 1.0))))))
    grid))

(defconstant +walkway-material+ 38
  "Platforms and stairs; any wall lower than +STEP-HEIGHT+ above the feet can be stepped onto.")

(defconstant +step-height+ 0.45)
(defconstant +hidden-material+ 30
  "Collision for something drawn by its own code (the rig): neither drawn nor dressed as a wall.")
(defconstant +lock-full+ 1.22 "Lock chamber water level when flooded: just over a 1.2 m walkway.")
(defconstant +float-depth+ 0.45 "How deep a swimmer floats below the lock surface.")

(defun theme-wall-material (theme)
  (aref #(8 9 10 11 8 32 1 39) theme))

(defconstant +parapet-material+ 23 "The storm deck's low parapet walls.")

(defun open-sky-p (sector)
  "The storm deck sectors are out on the barrier crest, under the sky."
  (= (sector-theme sector) 6))

(defun route-point (point)
  (destructuring-bind (column row &optional action) point
    (append (tile-point column row) (when action (list action)))))

(defun sector-from-map (label objective approach prompt map panel-route exit-route
                        &key (theme 1) log ceilings set-pieces)
  (let* ((columns (length (first map)))
         (rows (length map))
         (floor (make-world-box :x (* 1.5 (1- columns)) :y -0.1 :z (* -1.5 (1- rows))
                                :width (* 3.0 columns) :height 0.2 :depth (* 3.0 rows)
                                :material 0))
         walls gate start panel exit machines markers water fittings reserves breakers locks valve
         lock-doors terminal caches)
    (loop for line in map for row from 0
          do (assert (= (length line) columns))
             (loop for tile across line for column from 0
                   for point = (tile-point column row)
                   for (x z) = point do
                     (case tile
                       (#\#
                        (unless (and (plusp column) (char= (char line (1- column)) #\#))
                          (let* ((end (or (position-if (lambda (c) (char/= c #\#)) line :start column)
                                          columns))
                                 (tiles (- end column)))
                            (push (make-world-box :x (+ x (* 1.5 (1- tiles))) :y 1.6 :z z
                                                  :width (* 3.0 tiles) :height 3.2
                                                  :depth 3.0 :material (theme-wall-material theme)) walls))))
                       (#\%
                        ;; A parapet: chest-high, too high to climb, with the sea beyond.
                        (push (make-world-box :x x :y 0.6 :z z :width 3.0 :height 1.2 :depth 3.0
                                              :material +parapet-material+)
                              walls))
                       ((#\1 #\2 #\3)
                        ;; Raised walkway or stair: 0.4 m per digit.
                        (let ((h (* 0.4 (digit-char-p tile))))
                          (push (make-world-box :x x :y (/ h 2) :z z :width 3.0 :height h :depth 3.0
                                                :material +walkway-material+)
                                walls)))
                       (#\G (setf gate (make-world-box :x x :y 1.6 :z z :width 3.0 :height 3.2
                                                        :depth 3.0 :material 3)))
                       (#\B (push (make-world-box :x x :y 0.60 :z z :width 1.9 :height 1.2
                                                   :depth 1.6 :material 2) walls))
                       ((#\~ #\w)
                        (push (make-world-box :x x :y 0.01 :z z :width 3.0 :height 0.02
                                              :depth 3.0 :material 6) water)
                        (when (char= tile #\w)
                          ;; A skitter waiting in the pool until the bed drains.
                          (push (make-machine :kind :skitter :x x :z z :health 1
                                              :delay (+ 2.5 (* 0.35 (mod (+ row column) 4)))
                                              :phase (* 1.7 (+ row column)))
                                machines)))
                       (#\+
                        (push (make-world-box :x x :y 0.029 :z z :width 0.26 :height 0.02
                                              :depth 0.63 :material 7) markers)
                        (when (evenp row)
                          (push (make-world-box :x x :y 2.96 :z z :width 2.1 :height 0.13
                                                :depth 0.20 :material (if (= theme 2) 12 5))
                                fittings)))
                       (#\L (push (make-world-box :x x :y 0.0 :z z :width 3.0 :height 0.02 :depth 3.0
                                                   :material 29)
                                   locks))
                       (#\V (setf valve point))
                       (#\T (setf terminal point))
                       (#\$ (push point caches))
                       (#\v
                        ;; The valve, inside the chamber it floods.
                        (setf valve point)
                        (push (make-world-box :x x :y 0.0 :z z :width 3.0 :height 0.02 :depth 3.0
                                              :material 29)
                              locks))
                       (#\D
                        ;; The lock gate: open while the chamber is dry, shut while it holds water.
                        (push (make-world-box :x x :y 0.7 :z z :width 3.0 :height 1.4 :depth 3.0
                                              :material 3)
                              lock-doors))
                       (#\S (setf start point))
                       (#\P (setf panel point))
                       (#\Q
                        ;; The main control, up on a 1.2 m walkway.
                        (setf panel point)
                        (push (make-world-box :x x :y 0.6 :z z :width 3.0 :height 1.2 :depth 3.0
                                              :material +walkway-material+)
                              walls))
                       (#\X (setf exit point))
                       (#\Y
                        ;; The exit hatch, up on a 1.2 m walkway.
                        (setf exit point)
                        (push (make-world-box :x x :y 0.6 :z z :width 3.0 :height 1.2 :depth 3.0
                                              :material +walkway-material+)
                              walls))
                       (#\K (push point breakers))
                       (#\r (push (make-machine :x x :z z :health 4) reserves))
                       (#\q (push (make-machine :kind :skitter :x x :z z :health 1
                                                 :phase (* 1.3 (+ row column)))
                                   reserves))
                       (#\R
                        ;; The core's maintenance rig, anchored in its chamber.
                        (push (make-machine :kind :rig :x x :z z :health 18 :cores (list 6 6 6)
                                            :yaw (float pi 1.0) :attack-time 6.0)
                              machines)
                        (push (make-world-box :x x :y 1.3 :z z :width 2.5 :height 2.6 :depth 2.5
                                              :material +hidden-material+)
                              walls))
                       (#\f (push (make-machine :kind :drone :x x :z z :health 2 :lift 2.4
                                                 :phase (* 2.3 (+ row column)))
                                   machines))
                       (#\e (push (make-machine :kind :eel :x x :z z :health 3
                                                 :phase (* 1.9 (+ row column)))
                                   machines))
                       (#\W (push (make-machine :kind :warden :x x :z z :health 8
                                                 :yaw (float pi 1.0) :phase (* 0.7 (+ row column)))
                                   machines))
                       (#\c (push (make-machine :x x :z z :health 4 :phase (* 0.9 (+ row column))) machines))
                       (#\a (push (make-machine :x x :z z :health 4 :delay 3.0 :phase (* 0.9 (+ row column)))
                                   machines))
                       (#\d (push (make-machine :kind :skitter :x x :z z :health 1
                                                 :phase (* 1.3 (+ row column)))
                                   machines))
                       (#\s (push (make-machine :kind :sentinel :x x :z z :health 6
                                                 :attack-time 0.4 :phase (* 1.1 (+ row column)))
                                   machines)))))
    (assert (and start panel gate exit))
    (when locks
      ;; One chamber: the rectangle spanned by its tiles, machines' tiles included.
      (let ((x0 (reduce #'min locks :key #'world-box-x)) (x1 (reduce #'max locks :key #'world-box-x))
            (z0 (reduce #'min locks :key #'world-box-z)) (z1 (reduce #'max locks :key #'world-box-z)))
        (setf locks (list (make-world-box :x (/ (+ x0 x1) 2) :y 0.0 :z (/ (+ z0 z1) 2)
                                          :width (+ 3.0 (- x1 x0)) :height 0.02
                                          :depth (+ 3.0 (- z1 z0)) :material 29)))))
    (make-sector :label label :objective objective :approach approach
                 :prompt (concatenate 'string "E  " prompt)
                 :theme theme
                 :walls (append (loop for (kind column row) in set-pieces
                                      when (eq kind :lockers)
                                        append (apply #'locker-walls (tile-point column row)))
                                walls)
                 :gate gate :floor floor :water water :markers markers
                 :fittings fittings
                 :start start :panel panel :exit exit :machines (nreverse machines)
                 :locks locks :valve valve :lock-doors lock-doors :terminal terminal :log log :caches (nreverse caches)
                 ;; Route points are (column row) or (column row :use) to work a control there.
                 :panel-route (mapcar #'route-point panel-route)
                 :exit-route (mapcar #'route-point exit-route)
                 :reserves (nreverse reserves) :breakers (nreverse breakers)
                 :ceilings (when ceilings (ceiling-map map ceilings))
                 :set-pieces (loop for (kind column row) in set-pieces
                                   collect (cons kind (when column (tile-point column row)))))))

(defun set-piece (sector kind)
  "SECTOR's set piece of KIND, as (kind x z), or NIL."
  (find kind (sector-set-pieces sector) :key #'first))

(defun burst-main (sector)
  "SECTOR's burst water main, as (:burst-main x z): it pours onto that tile from
the wall on its north side."
  (set-piece sector :burst-main))

(defun locker-walls (x z)
  "Collision for the crew lockers against the west wall of tile X Z: the standing
row, and the one lying tipped over in front of it."
  (list (make-world-box :x (- x 1.275) :y 0.95 :z z :width 0.45 :height 1.9 :depth 4.5
                        :material +hidden-material+)
        (make-world-box :x (- x 0.0) :y 0.25 :z (- z 0.9) :width 1.9 :height 0.5 :depth 0.9
                        :material +hidden-material+)))

(defun burst-flow (game)
  "How hard the burst main pours, from 1 down to 0: each breaker reset chokes it
back, and isolating the surge shuts it off."
  (if (game-gate-open game)
      0.0
      (/ 1.0 (1+ (* 1.5 (game-breakers-reset game))))))

(defparameter *walls*
  (list (make-world-box :x 0 :y 1.5 :z -5 :width 0.4 :height 3 :depth 10 :material 1)
        (make-world-box :x 8 :y 1.5 :z -5 :width 0.4 :height 3 :depth 10 :material 1)
        (make-world-box :x 4 :y 1.5 :z 0 :width 8 :height 3 :depth 0.4 :material 1)
        (make-world-box :x 4 :y 1.5 :z -10 :width 8 :height 3 :depth 0.4 :material 1)
        (make-world-box :x 1.35 :y 1.5 :z -4 :width 2.7 :height 3 :depth 0.45 :material 1)
        (make-world-box :x 6.65 :y 1.5 :z -4 :width 2.7 :height 3 :depth 0.45 :material 1)
        (make-world-box :x 2.0 :y 0.7 :z -6.5 :width 1.3 :height 1.4 :depth 1.3 :material 2)))
(defparameter *gate*
  (make-world-box :x 4 :y 1.5 :z -4 :width 2.6 :height 3 :depth 0.45 :material 3))


(defparameter *intake-route*
  (vector
   (make-sector :label "SERVICE LOCK" :objective "DRAIN THE INTAKE"
                :approach "REACH THE SERVICE BULKHEAD" :prompt "E  CYCLE FLOODGATE"
                :walls *walls* :gate *gate* :start '(4.0 -1.0)
                :panel '(3.1 -3.73) :exit '(4.0 -9.73)
                :floor (make-world-box :x 4.0 :y -0.1 :z -5.0 :width 8.0
                                       :height 0.2 :depth 10.0 :material 0)
                :water (list (make-world-box :x 4.0 :y 0.012 :z -7.0 :width 7.58
                                             :height 0.018 :depth 5.55 :material 6))
                :markers (loop for z from -1 downto -9
                               collect (make-world-box :x 4.0 :y 0.025 :z z :width 0.14
                                                       :height 0.02 :depth 0.42 :material 7))
                :machines (intake-machines))
   (sector-from-map
    "FILTER HALL" "FIND THE FILTER BYPASS" "CROSS THE DRAINED FILTER BED" "OPEN FILTER BYPASS"
    '("###########"
      "#X   a  ~ #"
      "#   ~~  c #"
      "#3333333  #"
      "#     w~ w#"
      "##G########"
      "# +     P #"
      "# + B    $#"
      "#     B   #"
      "#  T   S  #"
      "###########")
    '((7 9) (8 6)) '((2 4) (8 3) (8 1) (1 1))
    :ceilings '((1 1 9 4 6.4) (4 6 3 2 2.4))
    :log '("SHIFT LOG 01:52  -  SURGE ALARM.  THE CORE WANTS A FULL SEAL."
           "01:58  -  THE MAINTENANCE UNITS ARE IGNORING CREW BADGES."
           "02:03  -  REYES WENT FOR THE PUMPS.  NO ANSWER SINCE."))
   (sector-from-map
    "SCREEN RACKS" "REACH THE SCREEN HOIST" "CROSS THE SCREEN RACKS" "LIFT THE SCREEN"
    '("###############"
      "#  d        X #"
      "#   d  s   +  #"
      "##########  + #"
      "#      ~ +  + #"
      "#  + B   w  B #"
      "###G###########"
      "#  +      P   #"
      "#  +   #  +   #"
      "#  +   #  +   #"
      "#  +   #  +   #"
      "#  S  T   +   #"
      "###############")
    '((10 11) (10 7)) '((3 7) (3 4) (12 4) (12 1)) :theme 1
    :ceilings '((1 1 13 2 5.6) (5 4 5 2 2.4))
    :log '("THE SCREEN RACKS ARE CHOKED WITH STORM DEBRIS."
           "SKITTERS CLEAR THE BARS.  TONIGHT THEY ARE CLEARING US OUT."
           "I LEFT THE RACK SCATTERGUN BY THE HOIST.  TAKE IT."))
   (sector-from-map
    "SURGE GALLERY" "REACH THE SURGE ISOLATOR" "REACH THE CONTROL LOCK" "ISOLATE THE SURGE"
    '("#############"
      "#  d  w  c  #"
      "# c  ~3   d #"
      "#  B  3  w~X#"
      "#     3     #"
      "##G##########"
      "# +      P  #"
      "# + B     B #"
      "#  K  B  K  #"
      "#  S  T     #"
      "#############")
    '((3 8) (9 8) (9 6)) '((2 4) (2 1) (10 1) (10 2) (11 3)) :theme 2
    :ceilings '((1 1 11 4 7.2) (5 8 3 1 2.4) (4 6 4 2 6.4))
    :set-pieces '((:burst-main 6 6))
    :log '("BREAKERS WEST, THEN EAST, OR THE ISOLATOR WILL NOT TAKE."
           "THE CORE RE-ARMS THE SEALS FASTER THAN WE CAN TRIP THEM."))
   (sector-from-map
    "RELIEF MANIFOLD" "VENT THE RELIEF MANIFOLD" "REACH THE EVACUATION RELAY" "VENT THE MANIFOLD"
    '("###############"
      "# X           #"
      "# +   s   c   #"
      "# +  B    B + #"
      "# + c    c  + #"
      "# #########   #"
      "############G##"
      "# P         + #"
      "# +     B   + #"
      "# +  B   $  + #"
      "# +         + #"
      "#       T  S  #"
      "###############")
    '((2 11) (2 7)) '((12 7) (12 4) (2 4) (2 1)) :theme 2
    :ceilings '((1 1 13 4 6.0) (3 8 5 3 2.4))
    :log '("IF THE MANIFOLD DOES NOT VENT, THE INTAKE WALL GOES."
           "THE OTHERS MADE THE CHANNEL.  I STAYED FOR THE LAST VALVE."))
   (sector-from-map
    "EVACUATION CONTROL" "POWER THE EVACUATION RELAY" "CLEAR THE CONTROL DECK" "POWER RELAY"
    '("#############"
      "#  r qXq r  #"
      "# s ~ + ~ s #"
      "#   B + B   #"
      "# c   +   c #"
      "######G######"
      "#  P  +     #"
      "#  +  B     #"
      "#  S   T    #"
      "#############")
    '((3 6)) '((6 6) (6 4) (6 2) (6 1)) :theme 3
    :ceilings '((1 1 11 4 7.2) (8 6 4 3 2.4))
    :log '("THE CHANNEL OPENS FROM THIS DECK.  THE CORE WILL FIGHT FOR IT."
           "IT PURGES THE DECK WHEN THE RELAY ARMS.  RELOAD WHILE IT FLOODS."))))


(defparameter *tidal-route*
  (vector
   (sector-from-map
    "LOCK APPROACH" "REACH THE LOCK CONTROL" "CROSS TO THE UPPER LOCK" "OPEN THE UPPER LOCK"
    '("#############"
      "#     X     #"
      "#  c   B  s #"
      "#  B  +     #"
      "#  +    c   #"
      "##G##########"
      "#3Q33LLL#   #"
      "#3333LvL#   #"
      "#3333LLLD   #"
      "#3333LLL#TS #"
      "#############")
    '((10 8) (8 8) (6 8) (6 7 :use) (4 7) (2 7) (2 6))
    '((2 4) (6 4) (6 2) (6 1)) :theme 5
    :ceilings '((1 1 11 4 6.4) (9 6 3 2 2.4) (5 6 3 4 7.2))
    :set-pieces '((:sluice-wheel 6 9))
    :log '("LOCK CHAMBERS: FLOOD TO RISE, DRAIN TO FALL.  SIMPLE."
           "THE UPPER CONTROL CAN ONLY BE REACHED ON THE WATER."))
   (sector-from-map
    "DROWNING CHAMBER" "OPEN THE CHAMBER GALLERY" "SEAL THE CHAMBER" "OPEN THE GALLERY"
    '("###############"
      "#X            #"
      "#   ######### #"
      "#   #LLLLLLL# #"
      "# s #LcLWLcL# #"
      "#   #LLLLLLL# #"
      "#   ####D#### #"
      "#     V       #"
      "########G######"
      "#  +   P      #"
      "#  +    B     #"
      "#  S  T       #"
      "###############")
    '((3 9) (7 9))
    '((8 7) (6 7 :use) (2 7) (2 1) (1 1)) :theme 5
    :ceilings '((1 1 3 7 7.2) (4 7 4 1 2.4))
    :set-pieces '((:tide-line) (:lockers 1 4))
    :log '("THREE UNITS ARE PARKED IN THE CHAMBER.  ITS VALVE IS OUTSIDE."
           "SALT WATER AND MOTORS DO NOT MIX."))
   (sector-from-map
    "VALVE GALLERY" "REACH THE GALLERY CONTROL" "CLEAR THE VALVE GALLERY" "RELEASE THE GALLERY"
    '("#############"
      "#  c     X  #"
      "#   33333 c #"
      "#   33333   #"
      "#  W B+     #"
      "#     +     #"
      "######G######"
      "#     3333Q3#"
      "#  B  3  e $#"
      "#  S 123  T #"
      "#############")
    '((4 9) (6 9) (6 7) (10 7))
    '((6 5) (10 4) (10 1) (9 1)) :theme 5
    :ceilings '((1 1 11 5 6.0) (1 7 4 1 2.4))
    :log '("WARDENS TURN SLOWLY.  GET BEHIND THEM."
           "THEY VENT AFTER THEY STRIKE.  THAT IS YOUR WINDOW."))
   (sector-from-map
    "EEL CISTERN" "REACH THE CISTERN CONTROL" "CROSS THE CISTERN" "OPEN THE CISTERN"
    '("#############"
      "#  c   X    #"
      "#  ~~~ ~~~ $#"
      "#  ~w~ ~w~ B#"
      "#  c  +     #"
      "##########G##"
      "#   #LLL33Q3#"
      "#   DLvL3333#"
      "#   #LeL3333#"
      "#TS #eLL3333#"
      "#############")
    '((2 7) (4 7) (5 7) (6 7 :use) (8 7) (10 7) (10 6))
    '((10 4) (7 4) (7 1)) :theme 5
    :ceilings '((1 1 11 4 6.4) (1 6 3 1 2.4))
    :log '("SOMETHING CAME IN WITH THE TIDE.  LONG.  FAST.  IT GLOWS."
           "THEY ONLY HUNT IN DEEP WATER.  STAY OUT OF IT WHEN YOU CAN."))
   (sector-from-map
    "SEA LOCK" "ARM THE SEA LOCK" "HOLD THE SEA LOCK" "ARM THE SEA LOCK"
    '("#############"
      "#  q qXq q  #"
      "# s   +   d #"
      "#   3 +   B #"
      "# W ~B+ ~ d #"
      "######G######"
      "#  P  +     #"
      "#  +  B  B  #"
      "#  S   T    #"
      "#############")
    '((3 6))
    '((6 6) (6 4) (6 2) (6 1)) :theme 5
    :ceilings '((1 1 11 4 7.2) (8 6 4 2 2.4))
    :log '("ARM THE SEA LOCK AND THE OUTER ROUTE TO THE CORE OPENS."
           "THE CORE IS LISTENING ON EVERY CHANNEL.  SO AM I."))))

(defparameter *storm-route*
  (vector
   (sector-from-map
    "CREST ACCESS" "OPEN THE CREST BULKHEAD" "CROSS THE CREST" "OPEN THE BULKHEAD"
    '("#############"
      "%X      c   %"
      "%%%%%%%%  f %"
      "%    B    c %"
      "%           %"
      "###G#########"
      "%  +     P  %"
      "%     B   T %"
      "%     S     %"
      "#############")
    '((9 6)) '((3 4) (9 3) (9 1) (1 1)) :theme 6
    :log '("THE CREST WALK IS THE ONLY DRY ROUTE LEFT TO THE CORE."
           "KEEP LOW BEHIND THE PARAPETS.  THE WIND WILL TRY TO TAKE YOU."))
   (sector-from-map
    "WAVE BREAK" "OPEN THE BREAKWATER GATE" "CROSS THE WAVE BREAK" "OPEN THE BREAKWATER"
    '("###############"
      "%  X          %"
      "% B    d   B  %"
      "%   B      d  %"
      "%     f    B  %"
      "%  B      B   %"
      "###########G###"
      "%   P      +  %"
      "%      B   +  %"
      "%  B      T  $%"
      "%          S  %"
      "###############")
    '((4 7)) '((11 5) (3 1)) :theme 6
    :log '("WAVES ARE BREAKING CLEAN OVER THE DECK NOW."
           "GET BEHIND A BREAKWATER BLOCK WHEN THE HORN SOUNDS."))
   (sector-from-map
    "PYLON WALK" "OPEN THE PYLON GATE" "CROSS UNDER THE PYLONS" "OPEN THE PYLON GATE"
    '("#############"
      "%  X        %"
      "%33333   c  %"
      "%3  f   f  $%"
      "%2     +    %"
      "%1     +B c %"
      "######G######"
      "%  P  +  T  %"
      "%  B  +  B  %"
      "%     S     %"
      "#############")
    '((6 7) (3 7)) '((6 5) (6 1) (3 1)) :theme 6
    :log '("THE SERVICE WALKWAY GIVES YOU THE HIGH GROUND."
           "THE INSPECTION DRONES DO NOT CARE ABOUT HIGH GROUND."))
   (sector-from-map
    "SPRAY LINE" "OPEN THE SPRAY GATE" "HOLD THE SPRAY LINE" "OPEN THE SPRAY GATE"
    '("#############"
      "%  s      X %"
      "%   %%%%%%%%%"
      "%  d      s %"
      "%%%%%%%%%   %"
      "%       d   %"
      "###G#########"
      "%  +     P  %"
      "%     T  B  %"
      "%  S        %"
      "#############")
    '((3 7) (9 7)) '((3 5) (10 5) (10 3) (2 3) (2 1) (10 1)) :theme 6
    :log '("THE CORE SHAFT IS PAST THE NEXT BULKHEAD."
           "THE SENTRIES WATCH THE WHOLE LINE.  DO NOT STOP MOVING."))
   (sector-from-map
    "CORE SHAFT" "ARM THE SHAFT HOIST" "HOLD THE SHAFT HEAD" "ARM THE SHAFT HOIST"
    '("#############"
      "%    qXq    %"
      "% f   +   f %"
      "% B   +     %"
      "% W  B+   d %"
      "######G######"
      "%  P  +  T  %"
      "%  +  B     %"
      "%  S        %"
      "#############")
    '((3 6)) '((6 6) (6 4) (6 2) (6 1)) :theme 6
    :log '("THE HOIST DROPS STRAIGHT INTO THE CORE HALLS."
           "ARM IT AND HOLD THE HEAD UNTIL THE CAGE IS UP."))))

(defparameter *core-route*
  (vector
   (sector-from-map
    "CORE INTAKE" "OPEN THE CORE INTAKE" "CLIMB TO THE UPPER HALL" "OPEN THE INTAKE GATE"
    '("#############"
      "#33333Y33333#"
      "#3  f   f  3#"
      "#2 c     c 2#"
      "#1   B+    1#"
      "######G######"
      "#33Q3  +    #"
      "#3333  B    #"
      "#3321  T S  #"
      "#############")
    '((5 8) (4 8) (2 8) (2 6) (3 6)) '((6 4) (2 4) (1 4) (1 2) (1 1) (6 1)) :theme 7
    :ceilings '((1 1 11 4 6.4) (9 6 3 1 2.4))
    :log '("THE PUMPS ARE DEAD.  THE CORE HAS OPENED ITS OWN FLOODGATES."
           "GET UP AND STAY UP.  THE FLOOR WILL NOT STAY DRY FOR LONG."))
   (sector-from-map
    "SERVER HALL" "OPEN THE SERVER HALL" "CLIMB OVER THE RACKS" "OPEN THE HALL GATE"
    '("###############"
      "#Y333333333333#"
      "#  B  f  B  2 #"
      "#  B  c  B  1 #"
      "#     +       #"
      "#######G#######"
      "#   +   333Q3 #"
      "# B + B 3     #"
      "#   +   21 T  #"
      "# S          $#"
      "###############")
    '((9 9) (9 8) (8 8) (8 6) (11 6)) '((7 4) (12 4) (12 3) (12 1) (1 1)) :theme 7
    :ceilings '((1 1 13 4 5.6) (1 6 3 2 2.4))
    :log '("EVERY RACK IN HERE IS RUNNING THE SAME ORDER: HOLD THE CORE."
           "IT IS NOT MALICE.  IT IS A FLOOD PLAN WITH NOBODY LEFT TO STOP IT."))
   (sector-from-map
    "COOLANT SHAFT" "OPEN THE COOLANT SHAFT" "CLIMB ABOVE THE COOLANT" "OPEN THE SHAFT GATE"
    '("#############"
      "#33333333333#"
      "#3  e   e  3#"
      "#2    W    Y#"
      "#1      B   #"
      "#########G###"
      "#  P     +e #"
      "#  +  B  +  #"
      "#  S     T  #"
      "#############")
    '((3 6)) '((9 4) (2 4) (1 4) (1 2) (1 1) (11 1) (11 2) (11 3)) :theme 7
    :ceilings '((1 1 11 4 8.0) (4 6 4 2 2.4))
    :log '("THE COOLANT SHAFT IS FULL OF THE THINGS FROM THE LOCKS."
           "THEY FOLLOW THE WATER UP.  KEEP ABOVE IT."))
   (sector-from-map
    "MASTER BUS" "OPEN THE MASTER BUS" "CROSS THE MASTER BUS" "OPEN THE BUS GATE"
    '("#############"
      "#Y3333333333#"
      "#  s    s  3#"
      "#   B   c  2#"
      "#      c   1#"
      "###G#########"
      "#  +    3Q33#"
      "#$ +  B 3333#"
      "#  T  S 1233#"
      "#############")
    '((7 8) (8 8) (10 8) (10 7) (9 6)) '((3 4) (11 4) (11 2) (11 1) (1 1)) :theme 7
    :ceilings '((1 1 11 4 6.4) (4 6 3 1 2.4))
    :log '("THE MAINTENANCE RIG IS IN THE CORE ROOM.  IT BUILT HALF OF THIS PLACE."
           "THE MASTER BREAKER IS BEHIND IT.  THERE IS NO OTHER WAY."))
   (sector-from-map
    "CONTROL CORE" "ENTER THE CORE CHAMBER" "DESTROY THE MAINTENANCE RIG" "OPEN THE CORE CHAMBER"
    '("###############"
      "#33333Y3333333#"
      "#3           3#"
      "#3           3#"
      "#2     R     2#"
      "#1           1#"
      "#             #"
      "#######G#######"
      "#  P  +   T   #"
      "#     S       #"
      "###############")
    '((3 8)) '((7 6) (2 6) (1 5) (1 3) (1 1) (6 1)) :theme 7
    :ceilings '((1 1 13 6 8.0) (9 8 5 2 2.4))
    :log '("ITS COOLANT CORES ARE THE ONLY SOFT PARTS.  THREE OF THEM."
           "WHEN THE BEAM COMES ROUND, GET OVER IT OR GET UP HIGH."))))

;;; ------------------------------------------------------------ campaign

(defstruct mission
  name code briefing goal outcome epilogue
  (sectors #())
  ;; Surge rise in metres per second, one per sector.
  (flood-rates #(0.010 0.011 0.012 0.013 0.014 0.016))
  ;; The sectors where the scattergun and the harpoon gun are recovered, if any.
  scatter-sector harpoon-sector
  ;; Whether the main controls run pumps, and how high the surge can climb.
  (pumps t) (flood-cap 1.7)
  ;; The prompt at the mission's final hatch.
  (final-prompt "OPEN CHANNEL")
  ;; The permanent upgrade for finding every salvage cache in the mission.
  (upgrade :extended-magazine) (upgrade-label "EXTENDED CARBINE MAGAZINE"))

(defparameter *missions*
  (vector
   (make-mission
    :name "INTAKE STATION" :code "M1"
    :briefing '("02:14.  THE STORM SURGE HAS SHORTED THE BARRIER'S CONTROL CORE."
                "ITS MAINTENANCE MACHINES ARE RUNNING THE FLOOD-EMERGENCY ROUTINE:"
                "SEAL EVERY SPACE, DEFEND EVERY SPACE.  THAT NOW MEANS AGAINST YOU."
                "YOU ARE THE LAST TECHNICIAN ON SHIFT, AND THE INTAKE IS FLOODING."
                "RUN THE PUMPS, CLEAR THE MACHINES, AND OPEN THE EVACUATION CHANNEL.")
    :goal "OPEN THE EVACUATION CHANNEL" :outcome "CHANNEL OPEN"
    :epilogue "THE CHANNEL HOLDS.  THE CORE IS STILL AWAKE."
    :sectors *intake-route* :scatter-sector 2)
   (make-mission
    :name "TIDAL LOCKS" :code "M2"
    :briefing '("THE RELAY IS LIVE, BUT THE CORE HAS SEALED THE TIDAL LOCKS."
                "WARDEN UNITS GUARD THE VALVE GALLERIES BEHIND HEAVY SHIELDS."
                "SOMETHING ELSE IS MOVING IN THE LOCK WATER.  THE LOGS CALL THEM EELS."
                "FLOOD AND DRAIN THE CHAMBERS TO REACH THE UPPER WALKWAYS."
                "OPEN THE SEA LOCK AND THE CORE'S OUTER ROUTE IS YOURS.")
    :goal "OPEN THE SEA LOCK" :outcome "SEA LOCK OPEN"
    :sectors *tidal-route* :flood-rates #(0.010 0.011 0.012 0.013 0.014) :harpoon-sector 3
    :upgrade :choke :upgrade-label "SCATTERGUN CHOKE"
    :final-prompt "OPEN THE SEA LOCK"
    :epilogue "THE LOCKS ARE OPEN.  THE ONLY WAY ON IS UP, INTO THE STORM.")
   (make-mission
    :name "STORM DECK" :code "M3"
    :briefing '("THE ONLY WAY TO THE CORE NOW RUNS ACROSS THE BARRIER CREST."
                "YOU WILL BE OUTSIDE, IN THE STORM, WITH WAVES BREAKING OVER THE DECK."
                "THE CORE HAS LAUNCHED ITS INSPECTION DRONES.  THEY FLY IN THIS."
                "TIME YOUR CROSSINGS BETWEEN THE WAVES.  DO NOT GET CAUGHT IN THE OPEN."
                "REACH THE CORE ACCESS SHAFT AT THE FAR PIER.")
    :goal "REACH THE CORE ACCESS SHAFT" :outcome "SHAFT REACHED"
    :sectors *storm-route* :flood-rates #(0.008 0.009 0.010 0.010 0.011)
    :final-prompt "RIDE THE HOIST DOWN"
    :upgrade :quick-reload :upgrade-label "QUICK RELOAD"
    :epilogue "THE STORM IS BEHIND YOU.  THE CORE IS BELOW.")
   (make-mission
    :name "CONTROL CORE" :code "M4"
    :briefing '("THE CORE HALLS ARE GOING UNDER.  THE CORE IS FLOODING ITSELF TO HOLD YOU OUT."
                "ITS MAINTENANCE RIG STANDS BETWEEN YOU AND THE MASTER BREAKER."
                "CLIMB AHEAD OF THE WATER.  KEEP MOVING."
                "SHUT THE CORE DOWN AND THE MACHINES STOP.  THE BARRIER HOLDS."
                "THIS IS THE LAST SHIFT.")
    :goal "SHUT DOWN THE CONTROL CORE" :outcome "CORE SHUT DOWN"
    :sectors *core-route* :pumps nil :flood-cap 2.0
    :final-prompt "THROW THE MASTER BREAKER"
    :upgrade :plating :upgrade-label "ARMOUR PLATING"
    :flood-rates #(0.016 0.018 0.019 0.020 0.008)
    :epilogue "THE MACHINES ARE STILL.  THE BARRIER HOLDS.  THE CITY SLEEPS THROUGH THE STORM.")))

(defun mission-playable-p (index)
  (and (< -1 index (length *missions*))
       (plusp (length (mission-sectors (aref *missions* index))))))

(defparameter *difficulties*
  ;; key, label, flood-rate multiplier, multiplier on damage taken
  '((:relaxed "RELAXED" 0.7 0.6) (:standard "STANDARD" 1.0 1.0) (:hard "HARD" 1.25 1.35)))

(defun difficulty-label (key) (second (assoc key *difficulties*)))
(defun difficulty-flood (key) (or (third (assoc key *difficulties*)) 1.0))
(defun difficulty-damage (key) (or (fourth (assoc key *difficulties*)) 1.0))

(defstruct game
  (mission 0) (difficulty :standard)
  (x 4.0) (z -1.0) (yaw 0.0) (pitch 0.0)
  (feet 0.0) (rise-speed 0.0) (stance 1.45) (aim 0.0) sprinting
  (sector-index 0) (breakers-reset 0)
  (health 100) (machines (intake-machines))
  (warning-x 5.6) (warning-z -8.1)
  gate-open (status :playing) (shot-time 0.0)
  (intensity 0) events finale-phase (purge-time 0.0)
  checkpoint (checkpoint-message-time 0.0)
  (weapon :sidearm) (sidearm-rounds 8) (carbine-rounds 18) (scatter-rounds 5) has-scatter
  (reload-time 0.0) (burst-left 0) (flash-time 0.0) (hit-time 0.0) (kill-time 0.0)
  ;; Presentation and feel. EFFECTS carries visual-only events for the renderer.
  effects (time 0.0) (water-level 1.0) (gate-time 0.0) (shake 0.0)
  (damage-time 0.0) (damage-x 0.0) (damage-z 0.0) (calm-time 0.0)
  (stride 0.0) (bob 0.0) (notice nil) (notice-time 0.0) (sector-time 0.0)
  (random (seeded-random-state 4242))
  ;; Reserve ammunition (the sidearm never runs dry), salvage on the floor as
  ;; (kind x z) lists, and weak-point feedback.
  (carbine-reserve 36) (scatter-reserve 0) pickups
  ;; The harpoon gun, recovered in the tidal locks: one bolt at a time.
  has-harpoon (harpoon-rounds 1) (harpoon-reserve 0)
  ;; Permanent upgrades earned from salvage caches, carried between missions,
  ;; and the caches found this mission as (sector-index x z).
  (upgrades nil) (caches-found nil)
  (crit-time 0.0) (crits 0) (pickup-text nil) (pickup-time 0.0)
  ;; Seconds since the runner started through the exit hatch, or NIL.
  (transit nil)
  ;; The storm surge: FLOOD is the depth of water over the deck in metres. It
  ;; rises all the time; pumps (the sector's main control and its breakers)
  ;; drain it for PUMPING seconds, and storm surges add SURGE-RISE in a rush.
  (flood 0.0) (pumping 0.0) (surge-time 24.0) (surge-rise 0.0) (pump-cooldown 0.0)
  (flood-warned nil) (drowning 0.0) (loss-cause nil)
  ;; Lock chamber water level in metres, and whether the valve is filling it.
  (lock-level 0.0) lock-filling
  ;; Storm-deck waves: seconds until the next, where its front is (NIL between
  ;; waves), which way it runs along x, and whether it has already struck.
  (wave-time 16.0) (wave-front nil) (wave-dir 1.0) (wave-struck nil)
  ;; A shove in progress (a wave carrying the runner), in metres per second.
  (push-x 0.0) (push-z 0.0))

(defun eye-height (game)
  (+ (game-feet game) (game-stance game)))

(defun event-kind (event)
  (if (consp event) (first event) event))

(defun event-p (game kind)
  (find kind (game-events game) :key #'event-kind))

(defun emit (game kind &optional x z)
  (push (if x (list kind x z) kind) (game-events game)))

(defun effect (game &rest effect)
  (push effect (game-effects game)))

(defun copy-game-state (game)
  (let ((snapshot (copy-game game)))
    (setf (game-machines snapshot) (mapcar #'copy-machine (game-machines game))
          (game-random snapshot) (make-random-state (game-random game)))
    snapshot))

(defun set-checkpoint (game)
  (let ((snapshot (copy-game-state game)))
    (setf (game-checkpoint snapshot) nil
          (game-events snapshot) nil
          (game-effects snapshot) nil
          (game-checkpoint-message-time snapshot) 0.0
          (game-checkpoint game) snapshot
          (game-checkpoint-message-time game) 2.0)
    (emit game :checkpoint)))

(defun retry-game (game)
  (let ((snapshot (game-checkpoint game)))
    (if (and snapshot (eq (game-status game) :lost))
        (let ((retry (copy-game-state snapshot)))
          ;; Never restart on the edge of death: a checkpoint saved at low
          ;; integrity would otherwise trap the runner in a loop.
          (setf (game-health retry) (max (game-health retry) 70))
          (setf (game-flood retry) (min (game-flood retry) 0.4)
                (game-drowning retry) 0.0 (game-flood-warned retry) nil
                (game-checkpoint retry) snapshot
                (game-checkpoint-message-time retry) 2.0)
          retry)
        (begin-mission (game-mission game) :difficulty (game-difficulty game)
                       :upgrades (game-upgrades game)))))

(defun current-mission (game)
  (aref *missions* (game-mission game)))

(defun current-sector (game)
  (aref (mission-sectors (current-mission game)) (game-sector-index game)))

(defun sector-count (game)
  (length (mission-sectors (current-mission game))))

(defun last-sector-p (game)
  (= (1+ (game-sector-index game)) (sector-count game)))

(defun skip-to-sector (game index)
  "Move GAME to the start of sector INDEX (0-based) of its mission, carrying the
weapons a runner would have recovered on the way."
  (when (plusp index)
    (setf (game-sector-index game) (1- index))
    (advance-sector game)
    (let ((mission (current-mission game)))
      (when (and (mission-scatter-sector mission) (> index (mission-scatter-sector mission))
                 (not (game-has-scatter game)))
        (setf (game-has-scatter game) t (game-scatter-reserve game) 10))
      (when (and (mission-harpoon-sector mission) (> index (mission-harpoon-sector mission))
                 (not (game-has-harpoon game)))
        (setf (game-has-harpoon game) t (game-harpoon-reserve game) 6))))
  game)

(defun begin-mission (index &key (difficulty :standard) upgrades)
  "A fresh game at the start of mission INDEX, carrying any UPGRADES earned."
  (if (zerop index)
      (make-game :difficulty difficulty :upgrades upgrades)
      (let* ((sector (aref (mission-sectors (aref *missions* index)) 0))
             (game (make-game :mission index :difficulty difficulty :sector-index 0 :upgrades upgrades
                              :machines (mapcar #'copy-machine (sector-machines sector))
                              :yaw (float pi 1.0)
                              ;; Later missions begin with the full arsenal.
                              :has-scatter t :scatter-reserve 10 :weapon :carbine
                              ;; The harpoon gun is carried on from the tidal locks.
                              :has-harpoon (>= index 2) :harpoon-reserve (if (>= index 2) 6 0))))
        (destructuring-bind (x z) (sector-start sector)
          (setf (game-x game) x (game-z game) z))
        (set-checkpoint game)
        (setf (game-events game) nil)
        game)))

(defun holding-machines (game)
  "How many machines still hold the sector's hatch."
  (count-if (lambda (machine) (and (plusp (machine-health machine)) (not (eq (machine-kind machine) :eel))))
            (game-machines game)))

(defun threats-remain-p (game)
  "Machines holding the sector: eels never hold a hatch, since draining their water escapes them."
  (some (lambda (machine) (and (plusp (machine-health machine)) (not (eq (machine-kind machine) :eel))))
        (game-machines game)))

(defun lock-sealed-p (game)
  "Lock gates shut while the chamber is filling or holds water."
  (or (game-lock-filling game) (> (game-lock-level game) 0.02)))

(defun obstacles (game)
  (let* ((sector (current-sector game))
         (walls (if (and (sector-lock-doors sector) (lock-sealed-p game))
                    (append (sector-lock-doors sector) (sector-walls sector))
                    (sector-walls sector))))
    (if (game-gate-open game) walls (cons (sector-gate sector) walls))))


(defun advance-sector (game)
  (if (last-sector-p game)
      (progn (setf (game-status game) :won (game-intensity game) 0)
             (emit game :victory))
      (progn
        (incf (game-sector-index game))
        (let ((sector (current-sector game)))
          (destructuring-bind (x z) (sector-start sector)
            (setf (game-x game) x (game-z game) z))
          (setf (game-machines game) (mapcar #'copy-machine (sector-machines sector))
                (game-gate-open game) nil (game-breakers-reset game) 0
                (game-finale-phase game) nil (game-purge-time game) 0.0
                (game-yaw game) (float pi 1.0) (game-pitch game) 0.0 (game-intensity game) 0
                (game-feet game) 0.0 (game-rise-speed game) 0.0
                (game-aim game) 0.0 (game-stance game) 1.45
                (game-reload-time game) 0.0 (game-shot-time game) 0.0
                (game-burst-left game) 0 (game-flash-time game) 0.0 (game-hit-time game) 0.0
                (game-water-level game) 1.0 (game-gate-time game) 0.0
                (game-damage-time game) 0.0 (game-sector-time game) 0.0
                (game-pickups game) nil
                (game-flood game) 0.0 (game-pumping game) 0.0 (game-surge-rise game) 0.0
                (game-surge-time game) 20.0 (game-flood-warned game) nil (game-drowning game) 0.0
                (game-pump-cooldown game) 0.0 (game-lock-level game) 0.0 (game-lock-filling game) nil
                (game-wave-time game) 16.0 (game-wave-front game) nil
                (game-health game) (max 66 (game-health game)))
          (when (and (eql (game-sector-index game) (mission-harpoon-sector (current-mission game)))
                     (not (game-has-harpoon game)))
            (setf (game-has-harpoon game) t (game-harpoon-reserve game) 6
                  (game-notice game) "HARPOON GUN RECOVERED  -  PRESS 4"
                  (game-notice-time game) 5.0))
          (when (and (eql (game-sector-index game) (mission-scatter-sector (current-mission game)))
                     (not (game-has-scatter game)))
            (setf (game-has-scatter game) t
                  (game-scatter-reserve game) 10
                  (game-notice game) "SCATTERGUN RECOVERED  -  PRESS 3"
                  (game-notice-time game) 5.0))
          (set-checkpoint game)
          (emit game :gate)))))

(defvar *hatch-cache* (make-hash-table :test 'equal))

(defun sector-hatch (sector kind)
  "The wall face behind the sector's exit (KIND :EXIT) or start (:ENTRY): returns
the face point and the unit normal pointing back into the room."
  (values-list
   (or (gethash (cons sector kind) *hatch-cache*)
       (setf (gethash (cons sector kind) *hatch-cache*)
             (destructuring-bind (x z) (if (eq kind :exit) (sector-exit sector) (sector-start sector))
               (let ((walls (remove-if (lambda (wall) (< (world-box-height wall) 2.0))
                                       (sector-walls sector)))
                     best)
                 (loop for (dx dz) in '((0 1) (0 -1) (1 0) (-1 0))
                       do (loop for d from 0.02 to 4.0 by 0.02
                                when (some (lambda (wall) (overlaps-p (+ x (* dx d)) (+ z (* dz d)) 0.0 wall))
                                           walls)
                                  do (when (or (null best) (< d (first best)))
                                       (setf best (list d dx dz)))
                                     (return)))
                 (destructuring-bind (d dx dz) best
                   (list (+ x (* dx d)) (+ z (* dz d)) (float (- dx) 1.0) (float (- dz) 1.0)))))))))

(defconstant +transit-time+ 1.6
  "Seconds from opening the exit hatch to arriving in the next sector.")

(defun update-transit (game dt)
  "Walk the runner through the open exit hatch, then into the next sector."
  (let ((time (incf (game-transit game) dt)))
    (multiple-value-bind (fx fz nx nz) (sector-hatch (current-sector game) :exit)
      (let ((yaw (float (atan (- nx) nz) 1.0))
            (k (min 1.0 (* dt 4.0))))
        (setf (game-yaw game) (+ (game-yaw game)
                                 (* k (- (mod (+ (- yaw (game-yaw game)) pi) (* 2 pi)) pi)))
              (game-pitch game) (* (game-pitch game) (- 1.0 k))
              (game-aim game) 0.0 (game-sprinting game) nil)
        (when (> time 0.45)
          ;; Through the doorway as the leaf clears.
          (let ((tx (- fx (* nx 0.15))) (tz (- fz (* nz 0.15)))
                (step (min 1.0 (* dt 2.6))))
            (incf (game-x game) (* step (- tx (game-x game))))
            (incf (game-z game) (* step (- tz (game-z game))))
            (incf (game-bob game) (* dt 5.0))))))
    (when (>= time +transit-time+)
      (setf (game-transit game) nil)
      (advance-sector game))))

(defun transit-fade (game)
  "Screen fade for the hatch transition: out through the door, in on arrival."
  (max (if (game-transit game) (min 1.0 (max 0.0 (/ (- (game-transit game) 0.7) 0.8))) 0.0)
       (if (and (plusp (game-sector-index game)) (< (game-sector-time game) 0.7))
           (- 1.0 (/ (game-sector-time game) 0.7))
           0.0)))

(defun overlaps-p (x z radius block)
  (and (< (abs (- x (world-box-x block))) (+ radius (/ (world-box-width block) 2)))
       (< (abs (- z (world-box-z block))) (+ radius (/ (world-box-depth block) 2)))))

(defun box-top (wall)
  (+ (world-box-y wall) (* 0.5 (world-box-height wall))))

(defun move-actor (game x z dx dz radius &optional (feet 0.0))
  "Slide X Z by DX DZ against the walls. Anything whose top is within a step of
FEET can be walked onto."
  (let ((walls (remove-if (lambda (wall) (or (<= (box-top wall) (+ feet +step-height+))
                                             ;; Never trap an actor already brushing a ledge it
                                             ;; dropped from: let it step clear.
                                             (overlaps-p x z radius wall)))
                          (obstacles game))))
    (unless (some (lambda (wall) (overlaps-p (+ x dx) z radius wall)) walls)
      (incf x dx))
    (unless (some (lambda (wall) (overlaps-p x (+ z dz) radius wall)) walls)
      (incf z dz)))
  (values x z))

(defun ground-height (game x z &optional (feet 100.0))
  "Height of whatever the runner would stand on at X Z: the floor, the top of a
platform no higher than a step above FEET, or the surface of a flooded lock."
  (let ((ground (if (in-lock-p game x z)
                    (max 0.0 (- (game-lock-level game) +float-depth+))
                    0.0)))
    (dolist (wall (obstacles game) ground)
      (let ((top (box-top wall)))
        (when (and (< top 2.0) (<= top (+ feet +step-height+)) (> top ground)
                   (overlaps-p x z 0.12 wall))
          (setf ground top))))))

(defun ray-box (x y z dx dy dz box limit)
  (let ((near 0.0) (far limit))
    (flet ((clip-axis (origin direction center width)
             (let* ((half (* width 0.5))
                    (minimum (- center half))
                    (maximum (+ center half)))
               (if (< (abs direction) 1e-6)
                   (<= minimum origin maximum)
                   (let ((a (/ (- minimum origin) direction))
                         (b (/ (- maximum origin) direction)))
                     (setf near (max near (min a b))
                           far (min far (max a b)))
                     (<= near far))))))
      (when (and (clip-axis x dx (world-box-x box) (world-box-width box))
                 (clip-axis y dy (world-box-y box) (world-box-height box))
                 (clip-axis z dz (world-box-z box) (world-box-depth box)))
        near))))

(defun machine-block (machine)
  (let ((height (machine-height machine)))
    (multiple-value-bind (width depth)
        (ecase (machine-kind machine) (:crawler (values 0.85 0.85)) (:sentinel (values 0.72 0.64))
                                      (:warden (values 1.1 1.1)) (:eel (values 0.55 0.55))
                                      (:drone (values 0.75 0.75)) (:rig (values 3.6 3.6))
                                      (:skitter (values 0.6 0.6)))
      (make-world-box :x (machine-x machine)
                      :y (if (member (machine-kind machine) '(:eel :drone)) (machine-lift machine) (* 0.5 height))
                      :z (machine-z machine)
                      :width width :height height :depth depth :material 4))))

(defconstant +eel-depth+ 0.45 "Water an eel needs to swim in, in metres.")

(defun eel-water-p (game x z)
  (> (local-water game x z) +eel-depth+))

(defun machine-active-p (game machine)
  "Alive, and not still lying dormant waiting for its ambush. Eels are only out
where the water is deep enough to hide them."
  (and (plusp (machine-health machine))
       (if (eq (machine-kind machine) :eel)
           (eel-water-p game (machine-x machine) (machine-z machine))
           (or (zerop (machine-delay machine))
               (and (game-gate-open game) (>= (game-gate-time game) (machine-delay machine)))))))

(defun warden-front-p (machine x z)
  "Does the point X Z lie on the shielded face of a warden?"
  (let ((yaw (machine-yaw machine)))
    (> (+ (* (- x (machine-x machine)) (sin yaw))
          (* (- z (machine-z machine)) (- (cos yaw))))
       0.25)))

(defparameter *rig-core-angles* '(-1.05 1.05 3.1416)
  "Where the rig's three coolant cores sit around it, relative to its facing.")

(defun rig-core-position (machine index)
  (let ((a (+ (machine-yaw machine) (nth index *rig-core-angles*))))
    (values (+ (machine-x machine) (* 1.62 (sin a))) 1.45 (- (machine-z machine) (* 1.62 (cos a))))))

(defun rig-core-at (machine x y z)
  "The index of a living core near X Y Z on the rig, or NIL."
  (loop for health in (machine-cores machine) for index from 0
        when (and (plusp health)
                  (multiple-value-bind (cx cy cz) (rig-core-position machine index)
                    (< (+ (expt (- x cx) 2) (expt (- y cy) 2) (expt (- z cz) 2)) (* 0.62 0.62))))
          return index))

(defun shield-blocks-p (machine x z &optional (y 1.0))
  "A warden's shield turns rounds striking its face unless it is venting; the
rig's armour turns everything but a round into one of its living cores."
  (case (machine-kind machine)
    (:warden (and (not (eq (machine-mode machine) :vent)) (warden-front-p machine x z)))
    (:rig (let ((core (rig-core-at machine x y z)))
            (setf (machine-struck machine) core)
            (null core)))))

(defun weak-point-p (machine x y z)
  "Does a round striking MACHINE at X Y Z land on its weak point? The crawler's
sensor bar faces its prey; the sentinel's whole optic head is exposed."
  (ecase (machine-kind machine)
    (:sentinel (> y 1.3))
    (:skitter nil)
    (:eel nil)
    (:drone nil)
    (:rig nil)
    ;; The warden's core sits in its back; it is open from the front only while venting.
    (:warden (or (eq (machine-mode machine) :vent) (not (warden-front-p machine x z))))
    (:crawler
     (let* ((yaw (machine-yaw machine))
            (sx (+ (machine-x machine) (* 0.55 (sin yaw))))
            (sz (- (machine-z machine) (* 0.55 (cos yaw)))))
       (< (+ (expt (- x sx) 2) (expt (- y 0.86) 2) (expt (- z sz) 2)) (* 0.42 0.42))))))

(defun upgraded-p (game upgrade)
  (and game (member upgrade (game-upgrades game))))

(defun magazine-size (weapon &optional game)
  (ecase weapon (:sidearm 8) (:carbine (if (upgraded-p game :extended-magazine) 24 18))
    (:scatter 5) (:harpoon 1)))

(defun loaded-rounds (game)
  (ecase (game-weapon game)
    (:sidearm (game-sidearm-rounds game))
    (:carbine (game-carbine-rounds game))
    (:scatter (game-scatter-rounds game))
    (:harpoon (game-harpoon-rounds game))))

(defun (setf loaded-rounds) (rounds game)
  (ecase (game-weapon game)
    (:sidearm (setf (game-sidearm-rounds game) rounds))
    (:carbine (setf (game-carbine-rounds game) rounds))
    (:scatter (setf (game-scatter-rounds game) rounds))
    (:harpoon (setf (game-harpoon-rounds game) rounds))))

(defun reload-duration (weapon &optional game)
  (* (if (upgraded-p game :quick-reload) 0.7 1.0)
     (ecase weapon (:sidearm 0.7) (:carbine 1.0) (:scatter 1.45) (:harpoon 1.1))))

(defun drop-salvage (game machine)
  "Destroyed machines shed salvage: ammunition packs and repair cells."
  (let* ((roll (random 1.0 (game-random game)))
         (kind (ecase (machine-kind machine)
                 (:sentinel (if (< roll 0.5) :repair :ammo))
                 (:crawler (if (< roll 0.3) :repair :ammo))
                 (:skitter (cond ((< roll 0.25) :repair) ((< roll 0.6) :ammo)))
                 (:warden (if (< roll 0.5) :repair :ammo))
                 (:eel (when (< roll 0.4) :repair))
                 (:drone (when (< roll 0.4) :ammo))
                 (:rig nil))))
    (when kind
      (push (list kind (machine-x machine) (machine-z machine)) (game-pickups game)))))

(defun destroy-machine (game machine)
  (setf (machine-health machine) 0 (machine-dead-time machine) 0.0
        (machine-charging machine) nil (machine-mode machine) nil
        (game-shake game) (max (game-shake game) (if (eq (machine-kind machine) :skitter) 0.15 0.35))
        (game-kill-time game) 0.4)
  (emit game :machine-death (machine-x machine) (machine-z machine))
  (effect game :explode (machine-x machine) (machine-z machine) (machine-kind machine))
  (drop-salvage game machine))

(defvar *passed-through* nil "A machine a piercing round has already gone through.")

(defun trace-shot (game yaw pitch)
  "Fire one ray from the eye. Returns the machine hit, if any, and whether the
round found its weak point."
  (let* ((dx (* (sin yaw) (cos pitch)))
         (dy (sin pitch))
         (dz (- (* (cos yaw) (cos pitch))))
         (x (game-x game)) (y (eye-height game)) (z (game-z game))
         (closest 20.0) target wall-hit)
    (dolist (wall (obstacles game))
      (let ((hit (ray-box x y z dx dy dz wall closest)))
        (when hit (setf closest hit wall-hit t))))
    (unless wall-hit
      ;; Floor and ceiling stop rounds too.
      (cond ((< dy -1e-3) (let ((hit (/ (- y) dy))) (when (< hit closest) (setf closest hit wall-hit t))))
            ((and (> dy 1e-3) (not (open-sky-p (current-sector game))))
             (let ((hit (/ (- 3.2 y) dy))) (when (< hit closest) (setf closest hit wall-hit t))))))
    (dolist (machine (game-machines game))
      (when (and (machine-active-p game machine) (not (eq machine *passed-through*)))
        (let ((hit (ray-box x y z dx dy dz (machine-block machine) closest)))
          (when (and hit (< hit closest))
            (setf closest hit target machine)))))
    (let* ((hx (+ x (* dx closest))) (hy (+ y (* dy closest))) (hz (+ z (* dz closest)))
           (crit (and target (weak-point-p target hx hy hz)))
           (flood (game-flood game)))
      (when (> flood 0.02)
        ;; Where the round runs underwater: from the surface (or the muzzle, if the
        ;; runner is under) to whatever it strikes or until it breaks the surface.
        (let* ((entry (cond ((<= y flood) (min 0.9 (* 0.5 closest)))
                            ((< dy -1e-3) (/ (- flood y) dy))))
               (exit (cond ((and (<= y flood) (> dy 1e-3)) (min closest (/ (- flood y) dy)))
                           (entry closest))))
          (when (and entry (< entry closest))
            (when (> y flood)
              (effect game :shot-splash (+ x (* dx entry)) flood (+ z (* dz entry))))
            (effect game :bubbles
                    (+ x (* dx entry)) (+ y (* dy entry)) (+ z (* dz entry))
                    (+ x (* dx exit)) (+ y (* dy exit)) (+ z (* dz exit))))))
      (when (and target (shield-blocks-p target hx hz hy))
        ;; Turned by the shield: sparks and a clang, no damage.
        (effect game :shield hx hy hz dx dz)
        (emit game :shield hx hz)
        (setf target nil crit nil wall-hit nil))
      (cond (target
             (effect game (if crit :crit :hit) hx hy hz dx dz))
            (wall-hit
             (effect game :impact hx hy hz dx dz)
             (emit game :impact hx hz)))
      (values target crit))))

(defun damage-rig (game machine amount)
  "A round into one of the rig's coolant cores; when a core gives out it bursts,
and the rig grows more desperate."
  (let ((core (machine-struck machine)))
    (when (and core (plusp (nth core (machine-cores machine))))
      ;; Copy first: checkpoints and the sector template share the original list.
      (setf (machine-cores machine) (copy-list (machine-cores machine)))
      (setf (nth core (machine-cores machine)) (max 0 (- (nth core (machine-cores machine)) amount))
            (machine-health machine) (reduce #'+ (machine-cores machine))
            (machine-hit-time machine) 0.1 (game-hit-time game) 0.12)
      (emit game :hit (machine-x machine) (machine-z machine))
      (when (zerop (nth core (machine-cores machine)))
        (multiple-value-bind (cx cy cz) (rig-core-position machine core)
          (declare (ignore cy))
          (effect game :explode cx cz :sentinel)
          (emit game :core-burst cx cz))
        (setf (game-shake game) (max (game-shake game) 0.5)))
      (when (zerop (machine-health machine))
        (destroy-machine game machine)
        (emit game :rig-down)))))

(defun damage-machine (game machine amount &optional crit)
  (when (eq (machine-kind machine) :rig)
    (return-from damage-machine (damage-rig game machine amount)))
  (when (plusp (machine-health machine))
    (setf (machine-health machine) (max 0 (- (machine-health machine) amount))
          (machine-hit-time machine) 0.1
          (game-hit-time game) 0.12)
    (setf (machine-alert machine) t)
    (emit game :hit (machine-x machine) (machine-z machine))
    (when crit
      (setf (game-crit-time game) 0.2)
      (incf (game-crits game))
      (emit game :crit (machine-x machine) (machine-z machine)))
    (cond ((zerop (machine-health machine))
           (destroy-machine game machine))
          ((and crit (eq (machine-kind machine) :warden) (eq (machine-mode machine) :windup))
           ;; A round into the core as it rears up staggers it into a vent.
           (setf (machine-mode machine) :vent (machine-mode-time machine) 1.4
                 (machine-attack-time machine) 2.6)
           (effect game :stagger (machine-x machine) (machine-z machine)))
          ((and crit (eq (machine-kind machine) :crawler) (member (machine-mode machine) '(:windup :pounce)))
           ;; A round through the sensor breaks a crawler's pounce.
           (setf (machine-mode machine) :recover (machine-mode-time machine) 0.9
                 (machine-attack-time machine) 1.6)
           (effect game :stagger (machine-x machine) (machine-z machine)))
          ((member (machine-kind machine) '(:crawler :skitter))
           ;; Rounds stagger crawlers and skitters briefly.
           (setf (machine-attack-time machine) (max (machine-attack-time machine) 0.25))))))

(defun fire-shot (game)
  (let ((weapon (game-weapon game)))
    (emit game (ecase weapon (:sidearm :shot) (:carbine :carbine-shot) (:scatter :scatter-shot)
                 (:harpoon :harpoon-shot)))
    (effect game :muzzle weapon)
    (incf (game-shake game) (ecase weapon (:sidearm 0.06) (:carbine 0.05) (:scatter 0.22) (:harpoon 0.14)))
    (when (eq weapon :harpoon)
      ;; A heavy bolt that runs on through its first mark into a second.
      (let ((first (trace-shot game (game-yaw game) (game-pitch game))))
        (when first
          (damage-machine game first (if (eq (machine-kind first) :eel) 10 5))
          (let ((*passed-through* first))
            (let ((second (trace-shot game (game-yaw game) (game-pitch game))))
              (when second
                (damage-machine game second (if (eq (machine-kind second) :eel) 6 3)))))))
      (return-from fire-shot nil))
    (flet ((jitter (spread) (* spread (- (random 2.0 (game-random game)) 1.0))))
      (if (eq weapon :scatter)
          (let ((tally nil) (crits nil)
                (spread (* (if (upgraded-p game :choke) 0.7 1.0) (- 0.075 (* 0.025 (game-aim game))))))
            (dotimes (pellet 7)
              (multiple-value-bind (target crit)
                  (trace-shot game (+ (game-yaw game) (jitter spread))
                              (+ (game-pitch game) (jitter (* 0.7 spread))))
                (when target
                  (push target tally)
                  (when crit (push target crits)))))
            (dolist (machine (remove-duplicates tally))
              (damage-machine game machine (+ (count machine tally) (count machine crits))
                              (member machine crits))))
          (let ((spread (if (eq weapon :carbine) (* 0.008 (- 1.0 (game-aim game))) 0.0)))
            (multiple-value-bind (target crit)
                (trace-shot game (+ (game-yaw game) (jitter spread))
                            (+ (game-pitch game) (jitter spread)))
              (when target (damage-machine game target (if crit 2 1) crit))))))))

(defun reserve-rounds (game weapon)
  (ecase weapon
    (:sidearm most-positive-fixnum)
    (:carbine (game-carbine-reserve game))
    (:scatter (game-scatter-reserve game))
    (:harpoon (game-harpoon-reserve game))))

(defun draw-reserve (game weapon rounds)
  (ecase weapon
    (:sidearm)
    (:carbine (decf (game-carbine-reserve game) rounds))
    (:scatter (decf (game-scatter-reserve game) rounds))
    (:harpoon (decf (game-harpoon-reserve game) rounds))))

(defun start-reload (game)
  (setf (game-burst-left game) 0
        (game-reload-time game) (reload-duration (game-weapon game) game))
  (emit game :reload))

(defun mission-cache-count (mission)
  (reduce #'+ (mission-sectors mission) :key (lambda (sector) (length (sector-caches sector)))))

(defun cache-found-p (game point)
  (member (list (game-sector-index game) (first point) (second point)) (game-caches-found game)
          :test #'equal))

(defun collect-caches (game)
  "Hidden salvage caches: a full resupply, and toward the mission's upgrade."
  (dolist (point (sector-caches (current-sector game)))
    (when (and (not (cache-found-p game point)) (can-reach-p game (first point) (second point))
               (near-panel-p game (first point) (second point) 1.2))
      (push (list (game-sector-index game) (first point) (second point)) (game-caches-found game))
      (setf (game-health game) (min 100 (+ (game-health game) 30))
            (game-carbine-reserve game) (min 90 (+ (game-carbine-reserve game) 18))
            (game-scatter-reserve game) (if (game-has-scatter game) (min 25 (+ (game-scatter-reserve game) 5)) 0)
            (game-harpoon-reserve game) (if (game-has-harpoon game) (min 16 (+ (game-harpoon-reserve game) 3)) 0)
            (game-notice game) (format nil "SALVAGE CACHE  ~D/~D" (length (game-caches-found game))
                                       (mission-cache-count (current-mission game)))
            (game-notice-time game) 3.0)
      (emit game :pickup (first point) (second point))
      (effect game :pickup (first point) (second point) :ammo))))

(defun collect-pickups (game)
  (let ((carbine-cap 90) (scatter-cap 25))
    (setf (game-pickups game)
          (delete-if
           (lambda (pickup)
             (destructuring-bind (kind x z) pickup
               (when (and (< (+ (expt (- (game-x game) x) 2) (expt (- (game-z game) z) 2)) 1.0)
                          (or (eq kind :ammo) (< (game-health game) 100)))
                 (ecase kind
                   (:ammo
                    (let ((carbine (min 12 (- carbine-cap (game-carbine-reserve game))))
                          (scatter (if (game-has-scatter game)
                                       (min 4 (- scatter-cap (game-scatter-reserve game))) 0)))
                      (incf (game-carbine-reserve game) (max 0 carbine))
                      (when (game-has-harpoon game)
                        (setf (game-harpoon-reserve game) (min 16 (+ 2 (game-harpoon-reserve game)))))
                      (incf (game-scatter-reserve game) (max 0 scatter))
                      (setf (game-pickup-text game)
                            (if (plusp scatter)
                                (format nil "+~D CARBINE  +~D SHELLS" (max 0 carbine) scatter)
                                (format nil "+~D CARBINE" (max 0 carbine))))))
                   (:repair
                    (setf (game-health game) (min 100 (+ (game-health game) 30))
                          (game-pickup-text game) "+30 HULL")))
                 (setf (game-pickup-time game) 1.6)
                 (emit game :pickup x z)
                 (effect game :pickup x z kind)
                 t)))
           (game-pickups game)))))

(defun update-weapon (game dt fire weapon reload)
  (setf (game-flash-time game) (max 0.0 (- (game-flash-time game) dt))
        (game-hit-time game) (max 0.0 (- (game-hit-time game) dt))
        (game-kill-time game) (max 0.0 (- (game-kill-time game) dt))
        (game-crit-time game) (max 0.0 (- (game-crit-time game) dt))
        (game-shot-time game) (max 0.0 (- (game-shot-time game) dt)))
  (when (or (and (eq weapon :scatter) (not (game-has-scatter game)))
            (and (eq weapon :harpoon) (not (game-has-harpoon game))))
    (setf weapon nil))
  (when (and weapon (not (eq weapon (game-weapon game))))
    (setf (game-weapon game) weapon (game-burst-left game) 0
          (game-reload-time game) 0.0 (game-shot-time game) 0.16)
    (emit game :switch))
  (when (plusp (game-reload-time game))
    (setf (game-reload-time game) (max 0.0 (- (game-reload-time game) dt)))
    (when (zerop (game-reload-time game))
      (let* ((weapon (game-weapon game))
             (rounds (min (- (magazine-size weapon game) (loaded-rounds game))
                          (reserve-rounds game weapon))))
        (draw-reserve game weapon rounds)
        (incf (loaded-rounds game) rounds))))
  (cond
    ((and reload (zerop (game-reload-time game))
          (< (loaded-rounds game) (magazine-size (game-weapon game) game))
          (plusp (reserve-rounds game (game-weapon game))))
     (start-reload game))
    ((and (zerop (game-reload-time game)) (zerop (game-shot-time game))
          (or fire (plusp (game-burst-left game))))
     (if (zerop (loaded-rounds game))
         (progn
           (setf (game-shot-time game) 0.3 (game-burst-left game) 0)
           (emit game :dry-fire)
           (cond ((plusp (reserve-rounds game (game-weapon game)))
                  (start-reload game))
                 (t
                  ;; Out of reserve: fall back to the sidearm.
                  (setf (game-weapon game) :sidearm (game-shot-time game) 0.25)
                  (emit game :switch)
                  (when (zerop (game-sidearm-rounds game)) (start-reload game)))))
         (let ((carbine (eq (game-weapon game) :carbine)))
           (when carbine
             (when (zerop (game-burst-left game))
               (setf (game-burst-left game) (min 3 (loaded-rounds game))))
             (decf (game-burst-left game)))
           (decf (loaded-rounds game))
           (setf (game-shot-time game)
                 (cond ((plusp (game-burst-left game)) 0.07) (carbine 0.30)
                       ((eq (game-weapon game) :scatter) 0.78)
                       ((eq (game-weapon game) :harpoon) 0.5) (t 0.22))
                 (game-flash-time game) 0.065)
           (fire-shot game))))))

(defun damage-player (game amount source-x source-z)
  (setf amount (max 1 (round (* amount (difficulty-damage (game-difficulty game))
                                (if (upgraded-p game :plating) 0.85 1.0)))))
  (decf (game-health game) amount)
  (setf (game-damage-time game) 1.0 (game-calm-time game) 0.0
        (game-damage-x game) source-x (game-damage-z game) source-z
        (game-shake game) (max (game-shake game) (* 0.02 amount)))
  (emit game :damage)
  (when (<= (game-health game) 0)
    (setf (game-status game) :lost (game-intensity game) 0)
    (emit game :defeat)))

(defun emit-warning (game machine event)
  (setf (game-warning-x game) (machine-x machine)
        (game-warning-z game) (machine-z machine)
        (game-events game) (remove :warning (game-events game) :key #'event-kind))
  (emit game event (machine-x machine) (machine-z machine)))

(defun face-toward (machine dx dz)
  (setf (machine-yaw machine) (atan dx (- dz))))

(defun clear-line-p (game x y z distance dx dz)
  "Is there an unobstructed line from X Y Z to the runner's eye?"
  (notany (lambda (wall)
            (ray-box x y z (/ dx distance) (/ (- (eye-height game) y) distance)
                     (/ dz distance) wall distance))
          (obstacles game)))

(defun walk-machine (game machine dx dz speed radius &optional (step-sound :crawler-step) (step 0.22))
  (multiple-value-bind (x z)
      (let ((drag (wade-factor (game-flood game))))
        (move-actor game (machine-x machine) (machine-z machine) (* drag dx) (* drag dz) radius))
    (let ((moved (+ (abs (- x (machine-x machine))) (abs (- z (machine-z machine))))))
      (incf (machine-stride machine) moved)
      (setf (machine-x machine) x (machine-z machine) z)
      (when (and (plusp speed) (> moved 0.001) (<= (decf (machine-step-time machine) (/ moved speed)) 0))
        (setf (machine-step-time machine) step)
        (emit game step-sound x z))
      moved)))

(defun weave (game machine amount)
  "A sideways drift so machines spread out and flank rather than queue."
  (* amount (sin (+ (* 1.3 (game-time game)) (machine-phase machine)))))

(defun path-toward (game x z tx tz &optional (radius 0.3) climb)
  "Next waypoint from X Z toward TX TZ, by breadth-first search over a 0.5 m grid
of the sector floor, so a mover can find its way around walls. With CLIMB the
mover may step up stairs and platforms (and drop off them); without it any low
block is an obstacle."
  (let* ((floor (sector-floor (current-sector game)))
         (x0 (- (world-box-x floor) (/ (world-box-width floor) 2)))
         (z0 (- (world-box-z floor) (/ (world-box-depth floor) 2)))
         (cols (floor (world-box-width floor) 0.5)) (rows (floor (world-box-depth floor) 0.5))
         (walls (obstacles game))
         (heights (make-hash-table :test 'equal)))
    (labels ((cell (x z) (cons (max 0 (min (1- cols) (floor (- x x0) 0.5)))
                               (max 0 (min (1- rows) (floor (- z z0) 0.5)))))
             (center (c) (list (+ x0 (* 0.5 (car c)) 0.25) (+ z0 (* 0.5 (cdr c)) 0.25)))
             (height (c) (or (gethash c heights)
                             (setf (gethash c heights)
                                   (destructuring-bind (cx cz) (center c)
                                     (let ((h (if (in-lock-p game cx cz)
                                                  (max 0.0 (- (game-lock-level game) +float-depth+))
                                                  0.0)))
                                       (dolist (wall walls h)
                                         (let ((top (box-top wall)))
                                           (when (and (< top 2.0) (> top h) (overlaps-p cx cz 0.05 wall))
                                             (setf h top)))))))))
             (free (c h) (destructuring-bind (cx cz) (center c)
                           (if climb
                               ;; Clear of anything too tall to step onto from height H.
                               (notany (lambda (wall) (and (> (box-top wall) (+ h +step-height+))
                                                           (overlaps-p cx cz radius wall)))
                                       walls)
                               (notany (lambda (wall) (overlaps-p cx cz radius wall)) walls))))
             (passable (from to) (and (free to (min (height from) (height to)))
                                      (or (not climb) (<= (- (height to) (height from)) +step-height+)))))
      (let* ((start (cell x z)) (goal (cell tx tz))
             (previous (make-hash-table :test 'equal))
             (queue (list start)) (tail queue))
        (setf (gethash start previous) :start)
        (loop while queue
              do (let ((c (pop queue)))
                   (when (null queue) (setf tail nil))
                   (when (equal c goal) (return))
                   (dolist (d '((1 . 0) (-1 . 0) (0 . 1) (0 . -1)))
                     (let ((n (cons (+ (car c) (car d)) (+ (cdr c) (cdr d)))))
                       (when (and (< -1 (car n) cols) (< -1 (cdr n) rows)
                                  (not (gethash n previous)) (or (equal n goal) (passable c n)))
                         (setf (gethash n previous) c)
                         (let ((link (list n)))
                           (if tail (setf (cdr tail) link tail link) (setf queue link tail link))))))))
        (if (not (gethash goal previous))
            (list tx tz)
            (let ((path (loop for c = goal then (gethash c previous)
                              until (eq c :start) collect c)))
              (center (or (nth (max 0 (- (length path) 3)) path) goal))))))))

(defun chase-vector (game machine dx dz distance)
  "Unit direction for a machine closing on the runner: straight when the way is
clear, otherwise toward a waypoint around the walls (re-planned twice a second)."
  (if (clear-line-p game (machine-x machine) 0.5 (machine-z machine) distance dx dz)
      (values (/ dx distance) (/ dz distance))
      (progn
        (when (or (null (machine-waypoint machine)) (<= (machine-repath machine) 0.0)
                  (< (+ (expt (- (first (machine-waypoint machine)) (machine-x machine)) 2)
                        (expt (- (second (machine-waypoint machine)) (machine-z machine)) 2))
                     0.04))
          (setf (machine-waypoint machine)
                (path-toward game (machine-x machine) (machine-z machine) (game-x game) (game-z game) 0.4)
                (machine-repath machine) 0.5))
        (let* ((wx (- (first (machine-waypoint machine)) (machine-x machine)))
               (wz (- (second (machine-waypoint machine)) (machine-z machine)))
               (w (max 0.01 (sqrt (+ (* wx wx) (* wz wz))))))
          (values (/ wx w) (/ wz w))))))

(defun update-crawler (game machine dt dx dz distance)
  (when (< distance 4.4) (setf (game-intensity game) 2))
  (when (and (< distance 8.0) (<= (machine-warning-time machine) 0)
             (not (event-p game :sentinel-warning)))
    (emit-warning game machine :warning)
    (setf (machine-warning-time machine) 6.0))
  (when (< distance 9.0) (setf (machine-alert machine) t))
  (when (machine-alert machine)
    (decf (machine-mode-time machine) dt)
    (ecase (machine-mode machine)
      (:windup
       ;; Crouch and track; the leap locks on a moment before it fires.
       (face-toward machine dx dz)
       (when (> (machine-mode-time machine) 0.25)
         (setf (machine-charge-x machine) (game-x game) (machine-charge-z machine) (game-z game)))
       (when (<= (machine-mode-time machine) 0)
         (let* ((tx (- (machine-charge-x machine) (machine-x machine)))
                (tz (- (machine-charge-z machine) (machine-z machine)))
                (reach (max 0.01 (sqrt (+ (* tx tx) (* tz tz))))))
           ;; Overshoot the locked point so a runner who stands still is caught.
           (setf (machine-mode machine) :pounce (machine-mode-time machine) 0.42
                 (machine-charge-x machine) (/ tx reach) (machine-charge-z machine) (/ tz reach)))
         (emit game :pounce (machine-x machine) (machine-z machine))
         (effect game :pounce (machine-x machine) (machine-z machine))))
      (:pounce
       (let ((speed 8.5))
         (walk-machine game machine (* (machine-charge-x machine) speed dt)
                       (* (machine-charge-z machine) speed dt) 0 0.4))
       (let ((ddx (- (game-x game) (machine-x machine))) (ddz (- (game-z game) (machine-z machine))))
         (cond ((and (< (+ (* ddx ddx) (* ddz ddz)) (* 0.75 0.75)) (< (game-feet game) 0.5))
                (setf (machine-mode machine) :recover (machine-mode-time machine) 0.8
                      (machine-attack-time machine) 2.0)
                (effect game :lunge (machine-x machine) (machine-z machine))
                (damage-player game 24 (machine-x machine) (machine-z machine)))
               ((<= (machine-mode-time machine) 0)
                ;; Missed: it skids and is exposed for a moment.
                (setf (machine-mode machine) :recover (machine-mode-time machine) 1.0
                      (machine-attack-time machine) 2.2)
                (effect game :skid (machine-x machine) (machine-z machine))))))
      (:recover
       (when (<= (machine-mode-time machine) 0) (setf (machine-mode machine) nil)))
      ((nil)
       (face-toward machine dx dz)
       (cond
         ((and (< 1.7 distance 3.8) (<= (machine-attack-time machine) 0)
               (clear-line-p game (machine-x machine) 0.9 (machine-z machine) distance dx dz))
          (setf (machine-mode machine) :windup (machine-mode-time machine) 0.6)
          (emit-warning game machine :warning)
          (effect game :windup (machine-x machine) (machine-z machine)))
         ((> distance 0.95)
          (when (<= (machine-attack-time machine) 0.6)
            (multiple-value-bind (ux uz) (chase-vector game machine dx dz distance)
            (let* ((side (if (> distance 2.0) (weave game machine 0.7) 0.0))
                   (vx (- ux (* side uz))) (vz (+ uz (* side ux)))
                   (norm (sqrt (+ (* vx vx) (* vz vz)))))
              (walk-machine game machine (* (/ vx norm) dt 1.9) (* (/ vz norm) dt 1.9) 1.9 0.4
                            :crawler-step 0.33)))))
         ((<= (machine-attack-time machine) 0)
          (setf (machine-attack-time machine) 0.85)
          (effect game :lunge (machine-x machine) (machine-z machine))
          ;; A crawler cannot bite a runner up on a walkway.
          (when (< (game-feet game) 0.7)
            (damage-player game 20 (machine-x machine) (machine-z machine)))))))))

(defun turn-toward (machine dx dz rate dt)
  "Turn a slow machine toward DX DZ by at most RATE radians a second."
  (let* ((want (atan dx (- dz)))
         (delta (- (mod (+ (- want (machine-yaw machine)) pi) (* 2 pi)) pi))
         (step (* rate dt)))
    (incf (machine-yaw machine) (max (- step) (min step delta)))))

(defun update-warden (game machine dt dx dz distance)
  (when (< distance 4.4) (setf (game-intensity game) 2))
  (when (< distance 12.0) (setf (machine-alert machine) t))
  (when (machine-alert machine)
    (decf (machine-mode-time machine) dt)
    (ecase (machine-mode machine)
      ((nil)
       ;; Plods in behind its shield, turning slowly: flank it.
       (turn-toward machine dx dz 0.8 dt)
       (cond ((and (< distance 2.3) (<= (machine-attack-time machine) 0))
              (setf (machine-mode machine) :windup (machine-mode-time machine) 0.75)
              (emit-warning game machine :warning)
              (effect game :windup (machine-x machine) (machine-z machine)))
             ((> distance 1.4)
              (multiple-value-bind (ux uz) (chase-vector game machine dx dz distance)
                (walk-machine game machine (* ux dt 1.15) (* uz dt 1.15) 1.15 0.55 :crawler-step 0.5)))))
      (:windup
       (turn-toward machine dx dz 0.6 dt)
       (when (<= (machine-mode-time machine) 0)
         ;; The slam: everything close in front of it is struck.
         (setf (machine-mode machine) :vent (machine-mode-time machine) 1.4
               (machine-attack-time machine) 2.6
               (game-shake game) (max (game-shake game) 0.3))
         (emit game :slam (machine-x machine) (machine-z machine))
         (effect game :slam (machine-x machine) (machine-z machine))
         (when (and (< distance 2.6) (< (game-feet game) 0.7))
           (damage-player game 28 (machine-x machine) (machine-z machine)))))
      ((:vent :recover)
       ;; Venting heat with the shield lowered: the core is open from any side.
       (when (<= (machine-mode-time machine) 0) (setf (machine-mode machine) nil))))))

(defun eel-move (game machine dx dz speed dt)
  "Swim along DX DZ (a unit vector) but never out of deep water."
  (let ((nx (+ (machine-x machine) (* dx speed dt))) (nz (+ (machine-z machine) (* dz speed dt))))
    (when (eel-water-p game nx nz)
      (walk-machine game machine (* dx speed dt) (* dz speed dt) 0.0 0.3 :skitter-step 1.0)))
  ;; Lay down the trail the body follows.
  (let ((head (first (machine-trail machine))))
    (when (or (null head)
              (> (+ (expt (- (machine-x machine) (first head)) 2)
                    (expt (- (machine-z machine) (second head)) 2))
                 (* 0.14 0.14)))
      (push (list (machine-x machine) (machine-z machine)) (machine-trail machine))
      (when (> (length (machine-trail machine)) 18)
        (setf (machine-trail machine) (subseq (machine-trail machine) 0 18))))))

(defun update-drone (game machine dt dx dz distance)
  "Inspection drones hover over the deck, circling at range; they flare a red
sight for half a second, then fire a quick bolt, and keep moving."
  (when (< distance 14.0) (setf (machine-alert machine) t))
  (when (machine-alert machine)
    (when (< distance 6.0) (setf (game-intensity game) (max (game-intensity game) 2)))
    (decf (machine-mode-time machine) dt)
    (let* ((ux (/ dx distance)) (uz (/ dz distance))
           (bob (min (+ 2.4 (* 0.25 (sin (+ (* 2.1 (game-time game)) (machine-phase machine)))))
                     ;; Under a crawlway ceiling it drops to fly beneath it.
                     (- (or (ceiling-height (current-sector game) (machine-x machine) (machine-z machine))
                            9.0)
                        0.5)))
           (eye (eye-height game))
           (visible (clear-line-p game (machine-x machine) (machine-lift machine) (machine-z machine)
                                  distance dx dz)))
      (setf (machine-lift machine) (approach-value (machine-lift machine) bob (* dt 1.5)))
      (face-toward machine dx dz)
      (case (machine-mode machine)
        (:windup
         (when (<= (machine-mode-time machine) 0)
           (setf (machine-mode machine) nil (machine-attack-time machine) 2.5)
           (emit game :drone-fire (machine-x machine) (machine-z machine))
           (effect game :bolt (machine-x machine) (machine-lift machine) (machine-z machine)
                   (game-x game) (- eye 0.2) (game-z game))
           (when visible
             (damage-player game 6 (machine-x machine) (machine-z machine)))))
        (t
         ;; Circle the runner at 5-7 m, drifting in and out, flying over low walls.
         (let* ((range (+ 6.0 (sin (+ (* 0.7 (game-time game)) (machine-phase machine)))))
                (radial (if (> distance range) 1.0 -0.8))
                (side (if (plusp (sin (+ (* 0.4 (game-time game)) (machine-phase machine)))) 1.0 -1.0))
                (vx (+ (* radial ux) (* side (- uz))))
                (vz (+ (* radial uz) (* side ux)))
                (norm (max 0.01 (sqrt (+ (* vx vx) (* vz vz))))))
           (multiple-value-bind (x z)
               (move-actor game (machine-x machine) (machine-z machine)
                           (* 3.0 dt (/ vx norm)) (* 3.0 dt (/ vz norm)) 0.35 2.0)
             (setf (machine-x machine) x (machine-z machine) z)))
         (when (and visible (< distance 10.0) (<= (machine-attack-time machine) 0))
           (setf (machine-mode machine) :windup (machine-mode-time machine) 0.65
                 (machine-charge-x machine) (game-x game) (machine-charge-z machine) (game-z game))
           (emit-warning game machine :sentinel-warning)))))))

(defun rig-phase (machine)
  "How many of the rig's cores are gone: 0, 1 or 2."
  (count-if #'zerop (machine-cores machine)))

(defun rig-beam-angles (machine)
  (if (>= (rig-phase machine) 2)
      (list (machine-angle machine) (+ (machine-angle machine) pi))
      (list (machine-angle machine))))

(defun update-rig (game machine dt dx dz distance)
  "The maintenance rig: turns slowly to keep its front cores on the runner,
sweeps a knee-high cutting beam around its chamber (two beams once two cores
are gone), and from its second phase launches skitters from its bays."
  (setf (game-intensity game) 2)
  (turn-toward machine dx dz 0.35 dt)
  (let* ((phase (rig-phase machine))
         (speed (+ 0.75 (* 0.2 phase)))
         (old (machine-angle machine))
         (new (+ old (* speed dt))))
    (setf (machine-angle machine) new)
    ;; The beam cuts at 0.9 m: jump it, or stand up on a walkway.
    (let ((bearing (atan dx (- dz))))
      (dolist (offset (if (>= phase 2) (list 0.0 pi) (list 0.0)))
        (let ((from (- (mod (+ (- (+ old offset) bearing) pi) (* 2 pi)) pi))
              (to (- (mod (+ (- (+ new offset) bearing) pi) (* 2 pi)) pi)))
          (when (and (<= from 0.0 to) (< (- to from) 1.0) (< distance 15.0)
                     (< (game-feet game) 0.5)
                     ;; Anything solid between, other than the rig's own body, shields the runner.
                     (notany (lambda (wall)
                               (and (not (overlaps-p (machine-x machine) (machine-z machine) 0.0 wall))
                                    (ray-box (machine-x machine) 0.9 (machine-z machine)
                                             (/ dx distance) 0.0 (/ dz distance) wall distance)))
                             (obstacles game)))
            (damage-player game 18 (machine-x machine) (machine-z machine))
            (effect game :beam-cut (game-x game) (game-z game))
            (emit game :beam-cut (game-x game) (game-z game))))))
    ;; Launch skitters once a core is gone.
    (when (and (plusp phase) (<= (machine-attack-time machine) 0))
      (setf (machine-attack-time machine) (if (>= phase 2) 7.0 10.0))
      (let* ((a (+ (machine-yaw machine) (random 6.28 (game-random game))))
             (x (+ (machine-x machine) (* 2.3 (sin a)))) (z (- (machine-z machine) (* 2.3 (cos a)))))
        (push (make-machine :kind :skitter :x x :z z :health 1 :alert t :emerged t
                            :phase (random 6.0 (game-random game)))
              (game-machines game))
        (emit game :emerge x z)
        (effect game :emerge x z)))))

(defun update-eel (game machine dt dx dz distance)
  (let* ((surface (local-water game (machine-x machine) (machine-z machine)))
         (swimmer (> (water-depth game) 0.25))
         (ux (/ dx distance)) (uz (/ dz distance))
         (wiggle (* 0.6 (sin (+ (* 4.0 (game-time game)) (machine-phase machine))))))
    (when (and swimmer (< distance 10.0)) (setf (machine-alert machine) t))
    (decf (machine-mode-time machine) dt)
    (when (< distance 4.0) (setf (game-intensity game) (max (game-intensity game) 2)))
    (ecase (machine-mode machine)
      ((nil)
       ;; Cruise just under the surface; hunt anyone wading or swimming.
       (setf (machine-lift machine) (approach-value (machine-lift machine) (- surface 0.12) (* dt 1.5)))
       (cond
         ((and swimmer (machine-alert machine) (< distance 1.5) (<= (machine-attack-time machine) 0))
          (setf (machine-mode machine) :strike (machine-mode-time machine) 0.4)
          (face-toward machine dx dz)
          (emit game :eel-strike (machine-x machine) (machine-z machine))
          (effect game :emerge (machine-x machine) (machine-z machine)))
         ((and swimmer (machine-alert machine))
          (multiple-value-bind (cx cz) (chase-vector game machine dx dz distance)
            (let* ((vx (- cx (* wiggle cz))) (vz (+ cz (* wiggle cx)))
                   (norm (max 0.01 (sqrt (+ (* vx vx) (* vz vz))))))
              (face-toward machine vx vz)
              (eel-move game machine (/ vx norm) (/ vz norm) 2.7 dt))))
         (t
          ;; Idle: a slow circling patrol.
          (let* ((a (+ (* 0.7 (game-time game)) (machine-phase machine)))
                 (vx (cos a)) (vz (sin a)))
            (face-toward machine vx vz)
            (eel-move game machine vx vz 1.0 dt)))))
      (:strike
       ;; Rearing up out of the water to bite.
       (setf (machine-lift machine) (approach-value (machine-lift machine) (+ surface 0.5) (* dt 4.0)))
       (when (<= (machine-mode-time machine) 0)
         (when (and (< distance 1.8) swimmer)
           (effect game :lunge (machine-x machine) (machine-z machine))
           (damage-player game 14 (machine-x machine) (machine-z machine)))
         (setf (machine-mode machine) :dive (machine-mode-time machine) 1.3
               (machine-attack-time machine) 2.6)))
      (:dive
       ;; Back under and away before circling in again.
       (setf (machine-lift machine) (approach-value (machine-lift machine) (- surface 0.35) (* dt 2.5)))
       (face-toward machine (- ux) (- uz))
       (eel-move game machine (- ux) (- uz) 2.2 dt)
       (when (<= (machine-mode-time machine) 0) (setf (machine-mode machine) nil))))))

(defun update-skitter (game machine dt dx dz distance)
  (when (< distance 4.4) (setf (game-intensity game) 2))
  (when (< distance 10.0) (setf (machine-alert machine) t))
  (when (machine-alert machine)
    (decf (machine-mode-time machine) dt)
    (face-toward machine dx dz)
    (multiple-value-bind (ux uz) (chase-vector game machine dx dz distance)
      (cond
        ((eq (machine-mode machine) :recover)
         ;; Hit and run: it scuttles back out after a bite.
         (walk-machine game machine (* ux dt -2.6) (* uz dt -2.6) 2.6 0.25 :skitter-step 0.4)
         (when (<= (machine-mode-time machine) 0) (setf (machine-mode machine) nil)))
        ((> distance 0.7)
         (when (<= (machine-attack-time machine) 0.4)
           (let* ((side (if (> distance 1.6) (* 1.6 (sin (+ (* 5.0 (game-time game)) (machine-phase machine)))) 0.0))
                  (vx (- ux (* side uz))) (vz (+ uz (* side ux)))
                  (norm (sqrt (+ (* vx vx) (* vz vz)))))
             (walk-machine game machine (* (/ vx norm) dt 3.4) (* (/ vz norm) dt 3.4) 3.4 0.25
                           :skitter-step 0.4))))
        ((<= (machine-attack-time machine) 0)
         (setf (machine-attack-time machine) 1.1
               (machine-mode machine) :recover (machine-mode-time machine) 0.45)
         (effect game :lunge (machine-x machine) (machine-z machine))
         (when (< (game-feet game) 0.7)
           (damage-player game 9 (machine-x machine) (machine-z machine))))))))

(defun sentinel-can-see-p (game machine dx dz distance)
  (and (> distance 0.01) (< distance 12.5) (or (plusp (game-sector-index game)) (< (game-z game) -5.0))
       (clear-line-p game (machine-x machine) 1.45 (machine-z machine) distance dx dz)))

(defconstant +sentinel-turn-rate+ 4.0 "How fast a sentinel's head comes round, in radians a second.")

(defun facing-error (machine dx dz)
  "How far, in radians either way, MACHINE is turned from facing DX DZ."
  (abs (- (mod (+ (- (atan dx (- dz)) (machine-yaw machine)) pi) (* 2 pi)) pi)))

(defun update-sentinel (game machine dt dx dz distance)
  (let ((visible (sentinel-can-see-p game machine dx dz distance)))
    (when visible
      (setf (machine-watch machine) (atan dx (- dz)))
      ;; The laser stops tracking just before the shot: a sidestep then dodges it.
      (when (or (not (machine-charging machine)) (> (machine-attack-time machine) 0.22))
        (setf (machine-charge-x machine) (game-x game) (machine-charge-z machine) (game-z game))))
    ;; The head comes round to its aim while charging, to the runner while it sees
    ;; them, and otherwise sweeps slowly about where it last saw them.
    (cond ((machine-charging machine)
           (turn-toward machine (- (machine-charge-x machine) (machine-x machine))
                        (- (machine-charge-z machine) (machine-z machine)) +sentinel-turn-rate+ dt))
          (visible (turn-toward machine dx dz +sentinel-turn-rate+ dt))
          (t (let* ((centre (or (machine-watch machine)
                                (setf (machine-watch machine) (machine-yaw machine))))
                    (sweep (+ centre (* 0.6 (sin (+ (* 0.5 (game-time game)) (machine-phase machine)))))))
               (turn-toward machine (sin sweep) (- (cos sweep)) 1.2 dt))))
    (when (or visible (machine-charging machine)) (setf (game-intensity game) 2))
    (when (<= (machine-attack-time machine) 0)
      (cond ((machine-charging machine)
             (setf (machine-charging machine) nil
                   (machine-attack-time machine) 1.15)
             (emit game :sentinel-fire (machine-x machine) (machine-z machine))
             (effect game :beam (machine-x machine) (machine-z machine)
                     (machine-charge-x machine) (machine-charge-z machine) visible)
             (when (and visible
                        (< (+ (expt (- (game-x game) (machine-charge-x machine)) 2)
                              (expt (- (game-z game) (machine-charge-z machine)) 2))
                           (* 0.6 0.6)))
               (damage-player game 14 (machine-x machine) (machine-z machine))))
            ((and visible (< (facing-error machine dx dz) 0.3))
             (setf (machine-charging machine) t (machine-attack-time machine) 0.72)
             (emit-warning game machine :sentinel-warning))))))

(defun update-machines (game dt)
  (setf (game-intensity game) 0)
  (dolist (machine (game-machines game))
    (setf (machine-hit-time machine) (max 0.0 (- (machine-hit-time machine) dt)))
    (unless (plusp (machine-health machine))
      (incf (machine-dead-time machine) dt)))
  (when (and (game-gate-open game)
             (<= (holding-machines game) 2))
    ;; The last stragglers come looking for the runner.
    (dolist (machine (game-machines game))
      (when (machine-active-p game machine) (setf (machine-alert machine) t))))
  (progn
    (dolist (machine (game-machines game))
      (when (and (eq (game-status game) :playing) (machine-active-p game machine)
                 ;; Machines wake when the gate opens; eels are always in their water.
                 (or (game-gate-open game) (eq (machine-kind machine) :eel)))
        (unless (machine-emerged machine)
          (setf (machine-emerged machine) t)
          (when (plusp (machine-delay machine))
            (setf (machine-attack-time machine) 0.6)
            (emit game :emerge (machine-x machine) (machine-z machine))
            (effect game :emerge (machine-x machine) (machine-z machine))))
        (decf (machine-attack-time machine) dt)
        (decf (machine-warning-time machine) dt)
        (decf (machine-repath machine) dt)
        (let* ((dx (- (game-x game) (machine-x machine)))
               (dz (- (game-z game) (machine-z machine)))
               (distance (max 0.01 (sqrt (+ (* dx dx) (* dz dz))))))
          (when (< distance 8.0)
            (setf (game-intensity game) (max 1 (game-intensity game))))
          (ecase (machine-kind machine)
            (:crawler (update-crawler game machine dt dx dz distance))
            (:skitter (update-skitter game machine dt dx dz distance))
            (:warden (update-warden game machine dt dx dz distance))
            (:eel (update-eel game machine dt dx dz distance))
            (:drone (update-drone game machine dt dx dz distance))
            (:rig (update-rig game machine dt dx dz distance))
            (:sentinel (update-sentinel game machine dt dx dz distance))))))))

(defun hatch-locked-p (game)
  "Is the sector's exit hatch still held shut, by the finale or by machines?"
  (or (finale-locked-p game) (threats-remain-p game)))

(defun finale-locked-p (game)
  (and (sector-reserves (current-sector game))
       (not (eq (game-finale-phase game) :ready))))

(defun update-finale (game dt)
  (case (game-finale-phase game)
    (:defend
     (unless (threats-remain-p game)
       (setf (game-finale-phase game) :purge (game-purge-time game) 6.0
             (game-pumping game) 0.0)
       (emit game :surge)
       (emit game :flood)))
    (:purge
     (decf (game-purge-time game) dt)
     (when (< (game-purge-time game) 2.0) (setf (game-intensity game) 1))
     (when (<= (game-purge-time game) 0.0)
       (setf (game-finale-phase game) :reserve
             (game-machines game)
             (append (game-machines game)
                     (mapcar (lambda (machine)
                               (let ((copy (copy-machine machine)))
                                 (setf (machine-alert copy) t)
                                 copy))
                             (sector-reserves (current-sector game)))))
       (effect game :reserve)
       (emit game :surge)))
    (:reserve
     (unless (threats-remain-p game)
       (setf (game-finale-phase game) :ready)
       (start-pumps game 9.0)
       (emit game :gate)))))

(defun near-panel-p (game x z radius)
  (< (+ (expt (- (game-x game) x) 2)
        (expt (- (game-z game) z) 2))
     (* radius radius)))

(defun next-breaker (game)
  (nth (game-breakers-reset game) (sector-breakers (current-sector game))))

(defun terminal-log (game)
  "The crew log to show when the runner stands at the sector's terminal."
  (let* ((sector (current-sector game)) (terminal (sector-terminal sector)))
    (when (and terminal (sector-log sector) (eq (game-status game) :playing)
               (can-reach-p game (first terminal) (second terminal)))
      (sector-log sector))))

(defun can-reach-p (game x z)
  "Is a control at X Z within arm's reach, horizontally and in height?"
  (and (near-panel-p game x z 1.6)
       (< (abs (- (game-feet game) (ground-height game x z))) 0.6)))

(defun available-panel (game)
  (when (and (eq (game-status game) :playing) (not (game-transit game)))
    (let* ((sector (current-sector game))
           (breaker (next-breaker game))
           (valve (sector-valve sector))
           (point (if (game-gate-open game) (sector-exit sector) (sector-panel sector))))
      (cond
        ((and breaker (can-reach-p game (first breaker) (second breaker))) :breaker)
        ((and valve (can-reach-p game (first valve) (second valve)))
         (if (game-lock-filling game) :valve-drain :valve-fill))
        ((and (game-gate-open game)
              (can-reach-p game (first (sector-panel sector)) (second (sector-panel sector))))
         ;; Once open, the main control can re-run the pumps after they recharge.
         (cond ((not (mission-pumps (current-mission game))) nil)
               ((eq (game-finale-phase game) :purge) :pumps-locked)
               ((plusp (game-pump-cooldown game)) :pumps-charging)
               (t :pumps)))
        ((can-reach-p game (first point) (second point))
         (cond ((not (game-gate-open game)) (if breaker :gate-locked :gate))
               ((finale-locked-p game) :sealed)
               ;; The machines hold every hatch lock until they are destroyed.
               ((threats-remain-p game) :hatch-sealed)
               (t :evacuation)))))))

(defconstant +drown-margin+ 0.05
  "Water this close below the eye means the runner's head is under.")

(defun flood-rate (game)
  "Metres per second the surge raises the deck water in the current sector."
  (* (difficulty-flood (game-difficulty game))
     (aref (mission-flood-rates (current-mission game))
           (min (game-sector-index game) (1- (length (mission-flood-rates (current-mission game))))))))


(defun in-lock-p (game x z)
  (some (lambda (lock) (overlaps-p x z 0.0 lock)) (sector-locks (current-sector game))))

(defun local-water (game x z)
  "Height of standing water at X Z: the surge, or the lock chamber if higher."
  (if (and (plusp (game-lock-level game)) (in-lock-p game x z))
      (max (game-flood game) (game-lock-level game))
      (game-flood game)))

(defun head-under-p (game)
  (> (local-water game (game-x game) (game-z game)) (- (eye-height game) +drown-margin+)))

(defun water-depth (game)
  "Depth of the water where the runner stands."
  (max 0.0 (- (local-water game (game-x game) (game-z game)) (game-feet game))))

(defun wade-factor (depth)
  "Deep water drags at the legs: full pace below the shins, half at chest depth."
  (- 1.0 (* 0.5 (min 1.0 (max 0.0 (/ (- depth 0.15) 1.0))))))

(defun wading-factor (game)
  (wade-factor (water-depth game)))

(defconstant +pump-recharge+ 40.0
  "Seconds before a sector's main control can run the pumps again.")

(defun start-pumps (game seconds)
  (unless (mission-pumps (current-mission game))
    ;; In the core the pumps are dead: the water only rises.
    (return-from start-pumps nil))
  (setf (game-pumping game) (max (game-pumping game) seconds)
        (game-pump-cooldown game) (max (game-pump-cooldown game) +pump-recharge+)
        (game-flood-warned game) nil)
  (emit game :drain))

(defconstant +wave-warning+ 3.0 "Seconds of warning before a wave breaks over the deck.")
(defconstant +wave-speed+ 9.0)

(defun wave-incoming-p (game)
  (and (open-sky-p (current-sector game)) (null (game-wave-front game))
       (< (game-wave-time game) +wave-warning+)))

(defun sheltered-p (game x z direction)
  "Is X Z in the lee of something solid against a wave running along DIRECTION
in x, or up on a walkway above its reach?"
  (or (> (game-feet game) 0.9)
      (some (lambda (wall)
              (and (>= (box-top wall) 1.0)
                   (< (abs (- z (world-box-z wall))) (+ 0.2 (/ (world-box-depth wall) 2)))
                   ;; The wall stands up-wave of the runner, within a couple of metres.
                   (let ((gap (* direction (- x (world-box-x wall)))))
                     (< 0.0 (- gap (/ (world-box-width wall) 2)) 2.2))))
            (obstacles game))))

(defun update-waves (game dt)
  "Out on the crest, waves break across the deck: a warning horn, then a wall of
water sweeping along x that throws down anyone caught in the open."
  (let* ((floor (sector-floor (current-sector game)))
         (x0 (- (world-box-x floor) (/ (world-box-width floor) 2)))
         (x1 (+ (world-box-x floor) (/ (world-box-width floor) 2))))
    (cond
      ((game-wave-front game)
       (let* ((dir (game-wave-dir game))
              (old (game-wave-front game))
              (new (+ old (* dir +wave-speed+ dt))))
         (setf (game-wave-front game) new)
         (when (and (not (game-wave-struck game))
                    (<= (min old new) (game-x game) (max old new)))
           (setf (game-wave-struck game) t)
           (unless (sheltered-p game (game-x game) (game-z game) dir)
             (damage-player game 14 (- (game-x game) dir) (game-z game))
             ;; The wave picks the runner up and carries them several metres.
             (setf (game-push-x game) (* dir 11.0) (game-push-z game) 0.0)
             (setf (game-shake game) (max (game-shake game) 0.45))
             (emit game :wave-hit)
             (effect game :wave-hit (game-x game) (game-z game))))
         (when (or (> new (+ x1 2.0)) (< new (- x0 2.0)))
           (setf (game-wave-front game) nil
                 (game-wave-time game) (+ 28.0 (random 8.0 (game-random game)))))))
      (t
       (let ((before (game-wave-time game)))
         (decf (game-wave-time game) dt)
         (when (and (>= before +wave-warning+) (< (game-wave-time game) +wave-warning+))
           (setf (game-wave-dir game) (if (< (random 1.0 (game-random game)) 0.5) 1.0 -1.0))
           (emit game :wave-warning))
         (when (<= (game-wave-time game) 0)
           (setf (game-wave-front game) (if (plusp (game-wave-dir game)) (- x0 1.0) (+ x1 1.0))
                 (game-wave-struck game) nil)
           (emit game :wave)))))))

(defun update-lock (game dt)
  "Fill or drain the lock chamber, and drown machines caught in it."
  (when (sector-locks (current-sector game))
    (setf (game-lock-level game)
          (approach-value (game-lock-level game) (if (game-lock-filling game) +lock-full+ 0.0)
                          (* dt (if (game-lock-filling game) 0.22 0.3))))
    (when (> (game-lock-level game) 0.7)
      (dolist (machine (game-machines game))
        (when (and (machine-active-p game machine)
                   (in-lock-p game (machine-x machine) (machine-z machine))
                   (not (member (machine-kind machine) '(:eel :drone)))
                   (or (not (eq (machine-kind machine) :sentinel))
                       (> (game-lock-level game) 1.1)))
          ;; Water in the works: machines in a flooded chamber short out.
          (when (>= (incf (machine-drown machine) dt) 0.7)
            (setf (machine-drown machine) 0.0 (machine-hit-time machine) 0.1)
            (effect game :short (machine-x machine) (machine-z machine))
            (when (<= (decf (machine-health machine)) 0)
              (destroy-machine game machine))))))))

(defun update-flood (game dt)
  "Raise the surge water, run the pumps, and drown a runner whose head is under."
  (let ((finale-surge (eq (game-finale-phase game) :purge)))
    (setf (game-pump-cooldown game) (max 0.0 (- (game-pump-cooldown game) dt)))
    (cond
      ((plusp (game-pumping game))
       (setf (game-pumping game) (max 0.0 (- (game-pumping game) dt))
             (game-flood game) (max 0.0 (- (game-flood game) (* dt 0.16)))
             (game-surge-rise game) 0.0))
      (t
       (incf (game-flood game) (* dt (flood-rate game)))
       ;; Storm surges overtop the barrier in a rush every half minute or so.
       (when (<= (decf (game-surge-time game) dt) 0)
         (setf (game-surge-time game) (+ 22.0 (random 12.0 (game-random game)))
               (game-surge-rise game) 0.07)
         (emit game :surge)
         (effect game :surge))
       (when (plusp (game-surge-rise game))
         (let ((rush (min (game-surge-rise game) (* dt 0.05))))
           (decf (game-surge-rise game) rush)
           (incf (game-flood game) rush)))
       (when finale-surge
         ;; The purge floods the control deck to the waist.
         (setf (game-flood game) (approach-value (game-flood game) (max (game-flood game) 0.75)
                                                 (* dt 0.14))))))
    (setf (game-flood game) (min (mission-flood-cap (current-mission game)) (game-flood game)))
    (when (and (> (game-flood game) 0.9) (not (game-flood-warned game)))
      (setf (game-flood-warned game) t)
      (emit game :flood-alarm))
    (if (head-under-p game)
        (progn
          (incf (game-drowning game) dt)
          (setf (game-calm-time game) 0.0)
          (when (> (game-drowning game) 1.0)
            ;; Lungs give out: integrity drains until the runner surfaces or is lost.
            (let ((loss (max 1 (round (* dt 22)))))
              (decf (game-health game) loss)
              (setf (game-damage-time game) (max (game-damage-time game) 0.5))
              (when (<= (game-health game) 0)
                (setf (game-status game) :lost (game-intensity game) 0
                      (game-loss-cause game) :drowned)
                (emit game :defeat)))))
        (setf (game-drowning game) 0.0))))

(defun approach-value (value target change)
  (if (< value target) (min target (+ value change)) (max target (- value change))))

(defun standing-in-water-p (game)
  (or (> (water-depth game) 0.04)
      (and (> (game-water-level game) 0.3)
           (some (lambda (pool) (overlaps-p (game-x game) (game-z game) 0.0 pool))
                 (sector-water (current-sector game))))))

(defun update-stance (game dt forward sprint crouch jump aim)
  (setf (game-aim game) (approach-value (game-aim game) (if aim 1.0 0.0) (* dt 7.0))
        (game-stance game) (approach-value (game-stance game) (if crouch 1.0 1.45) (* dt 3.0))
        (game-sprinting game) (and sprint (plusp forward) (not (or crouch aim))
                                   (< (water-depth game) 0.7)))
  (let ((ground (ground-height game (game-x game) (game-z game) (game-feet game))))
    (when (and jump (not crouch) (<= (game-feet game) ground) (zerop (game-rise-speed game)))
      (setf (game-rise-speed game) 4.4)
      (emit game :jump))
    (cond
      ((or (> (game-feet game) ground) (plusp (game-rise-speed game)))
       ;; Airborne: jumping, or walked off an edge.
       (incf (game-feet game) (* dt (game-rise-speed game)))
       (decf (game-rise-speed game) (* dt 15.0))
       (when (<= (game-feet game) ground)
         (let ((hard (< (game-rise-speed game) -3.0)))
           (setf (game-feet game) ground (game-rise-speed game) 0.0
                 (game-shake game) (max (game-shake game) (if hard 0.14 0.08)))
           (emit game :land))))
      (t
       ;; Stepping up stairs keeps the runner on the surface.
       (setf (game-feet game) ground (game-rise-speed game) 0.0)))))

(defun update-push (game dt)
  "Carry the runner along a shove that bleeds away, stopping at walls."
  (when (> (+ (abs (game-push-x game)) (abs (game-push-z game))) 0.05)
    (multiple-value-bind (x z)
        (move-actor game (game-x game) (game-z game)
                    (* dt (game-push-x game)) (* dt (game-push-z game)) 0.25 (game-feet game))
      (when (and (< (abs (- x (game-x game))) 1e-4) (< (abs (- z (game-z game))) 1e-4))
        ;; Slammed into something solid.
        (setf (game-push-x game) 0.0 (game-push-z game) 0.0))
      (setf (game-x game) x (game-z game) z))
    (let ((decay (exp (* -2.2 dt))))
      (setf (game-push-x game) (* decay (game-push-x game))
            (game-push-z game) (* decay (game-push-z game))))))

(defun update-world (game dt)
  "Advance water, gate, recovery and presentation timers."
  (update-push game dt)
  (let* ((flooded (or (not (game-gate-open game)) (eq (game-finale-phase game) :purge)))
         (target (if flooded 1.0 0.0)))
    (setf (game-water-level game)
          (approach-value (game-water-level game) target (* dt (if flooded 0.45 0.28)))))
  (when (game-gate-open game)
    (setf (game-gate-time game) (min 5.0 (+ (game-gate-time game) dt))))
  (incf (game-time game) dt)
  (incf (game-sector-time game) dt)
  (setf (game-shake game) (max 0.0 (- (game-shake game) (* dt 1.8)))
        (game-damage-time game) (max 0.0 (- (game-damage-time game) (* dt 1.4)))
        (game-notice-time game) (max 0.0 (- (game-notice-time game) dt))
        (game-pickup-time game) (max 0.0 (- (game-pickup-time game) dt)))
  (if (zerop (game-intensity game))
      (incf (game-calm-time game) dt)
      (setf (game-calm-time game) (min (game-calm-time game) 2.0)))
  (when (and (> (game-calm-time game) 5.0) (< 0 (game-health game) 100))
    (setf (game-health game) (min 100 (+ (game-health game) (max 1 (round (* dt 8))))))))

(defun step-game (game dt forward strafe mouse-x mouse-y fire interact &key weapon reload sprint crouch jump aim)
  (setf (game-events game) nil (game-effects game) nil)
  (when (and (eq (game-status game) :playing) (game-transit game))
    (update-world game dt)
    (update-transit game dt)
    (return-from step-game game))
  (when (eq (game-status game) :playing)
    (setf (game-checkpoint-message-time game)
          (max 0.0 (- (game-checkpoint-message-time game) dt)))
    (update-stance game dt forward sprint crouch jump aim)
    (let ((sensitivity (* 0.0025 (- 1.0 (* 0.40 (game-aim game))))))
      (setf (game-yaw game) (rem (+ (game-yaw game) (* mouse-x sensitivity)) (* 2 pi))
            (game-pitch game) (max -1.4 (min 1.4 (- (game-pitch game) (* mouse-y sensitivity))))))
    (let* ((pace (cond (crouch 1.9) (aim 2.4) ((game-sprinting game) 5.8) (t 3.6)))
           (speed (/ (* dt pace (wading-factor game))
                     (max 1 (sqrt (+ (* forward forward) (* strafe strafe))))))
           (sine (sin (game-yaw game))) (cosine (cos (game-yaw game)))
           (old-x (game-x game)) (old-z (game-z game)))
      (multiple-value-bind (x z)
          (move-actor game (game-x game) (game-z game)
                      (* speed (+ (* sine forward) (* cosine strafe)))
                      (* speed (+ (* (- cosine) forward) (* sine strafe))) 0.25 (game-feet game))
        (setf (game-x game) x (game-z game) z)
        (let ((moved (sqrt (+ (expt (- x old-x) 2) (expt (- z old-z) 2)))))
          (when (zerop (game-rise-speed game))
            (incf (game-bob game) (* moved 2.6))
            (incf (game-stride game) moved)
            (when (> (game-stride game) (if (game-sprinting game) 2.3 1.8))
              (setf (game-stride game) 0.0)
              (if (standing-in-water-p game)
                  (progn (emit game :footstep-water)
                         (effect game :splash x z))
                  (emit game :footstep)))))))
    (let ((panel (when interact (available-panel game))))
      (when (eq panel :pumps)
        (start-pumps game 7.0)
        (effect game :breaker))
      (when (member panel '(:valve-fill :valve-drain))
        (setf (game-lock-filling game) (eq panel :valve-fill))
        (emit game (if (game-lock-filling game) :flood :drain))
        (destructuring-bind (x z) (sector-valve (current-sector game))
          (effect game :valve x z)))
      (when (eq panel :breaker)
        (let ((cooldown (game-pump-cooldown game)))
          (start-pumps game 3.0)
          (setf (game-pump-cooldown game) cooldown))
        (incf (game-breakers-reset game))
        (set-checkpoint game)
        (emit game :breaker)
        (effect game :breaker))
      (when (eq panel :gate)
        (setf (game-gate-open game) t (game-gate-time game) 0.0)
        (when (sector-reserves (current-sector game))
          (setf (game-finale-phase game) :defend))
        ;; The main control runs the sector's pumps.
        (start-pumps game 9.0)
        (set-checkpoint game)
        (emit game :gate)
        (when (sector-water (current-sector game)) (emit game :drain))
        (effect game :gate))
      (update-weapon game dt (and fire (not (game-sprinting game))) weapon reload)
      (update-machines game dt)
      (collect-pickups game)
      (collect-caches game)
      (when (eq (game-status game) :playing)
        (update-flood game dt)
        (update-lock game dt)
        (when (open-sky-p (current-sector game)) (update-waves game dt)))
      (when (eq (game-status game) :playing) (update-finale game dt))
      (update-world game dt)
      (when (and (eq panel :evacuation) (eq (game-status game) :playing))
        (if (last-sector-p game)
            (advance-sector game)
            (progn (setf (game-transit game) 0.0)
                   (emit game :hatch)
                   (emit game :gate))))))
  game)
