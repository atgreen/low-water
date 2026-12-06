(defpackage #:low-water
  (:use #:cl)
  (:export #:play))
(in-package #:low-water)

(defstruct world-box x y z width height depth material)
(defstruct machine
  (kind :crawler) (x 5.6) (z -8.1) (health 3)
  (attack-time 0.0) (warning-time 0.0) charging
  ;; Presentation state: facing, hit flash, time since destruction, gait.
  (yaw 0.0) (hit-time 0.0) (dead-time 0.0) (stride 0.0) (step-time 0.0)
  (charge-x 0.0) (charge-z 0.0))

(defun intake-machines ()
  (list (make-machine)
        (make-machine :kind :sentinel :x 6.5 :z -9.0 :health 5 :attack-time 0.4)))

(defstruct sector
  label objective approach prompt
  (theme 0) walls gate floor water markers fittings
  start panel exit machines
  panel-route exit-route
  reserves breakers)

(defun tile-point (column row)
  (list (* 3.0 column) (* -3.0 row)))

(defun sector-from-map (label objective approach prompt map panel-route exit-route
                        &key (theme 1))
  (let* ((columns (length (first map)))
         (rows (length map))
         (floor (make-world-box :x (* 1.5 (1- columns)) :y -0.1 :z (* -1.5 (1- rows))
                                :width (* 3.0 columns) :height 0.2 :depth (* 3.0 rows)
                                :material 0))
         walls gate start panel exit machines markers water fittings reserves breakers)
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
                                                  :depth 3.0 :material (+ 8 theme)) walls))))
                       (#\G (setf gate (make-world-box :x x :y 1.6 :z z :width 3.0 :height 3.2
                                                        :depth 3.0 :material 3)))
                       (#\B (push (make-world-box :x x :y 0.60 :z z :width 1.9 :height 1.2
                                                   :depth 1.6 :material 2) walls))
                       (#\~ (push (make-world-box :x x :y 0.01 :z z :width 3.0 :height 0.02
                                                   :depth 3.0 :material 6) water))
                       (#\+
                        (push (make-world-box :x x :y 0.029 :z z :width 0.26 :height 0.02
                                              :depth 0.63 :material 7) markers)
                        (when (evenp row)
                          (push (make-world-box :x x :y 2.96 :z z :width 2.1 :height 0.13
                                                :depth 0.20 :material (if (= theme 2) 12 5))
                                fittings)))
                       (#\S (setf start point))
                       (#\P (setf panel point))
                       (#\X (setf exit point))
                       (#\K (push point breakers))
                       (#\r (push (make-machine :x x :z z :health 4) reserves))
                       (#\c (push (make-machine :x x :z z) machines))
                       (#\s (push (make-machine :kind :sentinel :x x :z z :health 5
                                                 :attack-time 0.4) machines)))))
    (assert (and start panel gate exit))
    (make-sector :label label :objective objective :approach approach
                 :prompt (concatenate 'string "E  " prompt)
                 :theme theme :walls walls :gate gate :floor floor :water water :markers markers
                 :fittings fittings
                 :start start :panel panel :exit exit :machines (nreverse machines)
                 :panel-route (mapcar (lambda (point) (apply #'tile-point point)) panel-route)
                 :exit-route (mapcar (lambda (point) (apply #'tile-point point)) exit-route)
                 :reserves (nreverse reserves) :breakers (nreverse breakers))))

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
      "#    X    #"
      "# c BBB s #"
      "#  ~ + ~  #"
      "# ~ B B ~ #"
      "#####G#####"
      "# P  +    #"
      "# +B   B  #"
      "# +    B  #"
      "#    S    #"
      "###########")
    '((2 9) (2 6)) '((5 6) (5 3) (8 3) (8 1) (5 1)))
   (sector-from-map
    "SCREEN RACKS" "REACH THE SCREEN HOIST" "CROSS THE SCREEN RACKS" "LIFT THE SCREEN"
    '("###############"
      "#           X #"
      "#      s   +  #"
      "##########  + #"
      "#  c   ~ +  + #"
      "#  + B   ~  B #"
      "###G###########"
      "#  +      P   #"
      "#  +   #  +   #"
      "#  +   #  +   #"
      "#  +   #  +   #"
      "#  S      +   #"
      "###############")
    '((10 11) (10 7)) '((3 7) (3 4) (12 4) (12 1)) :theme 1)
   (sector-from-map
    "SURGE GALLERY" "REACH THE SURGE ISOLATOR" "REACH THE CONTROL LOCK" "ISOLATE THE SURGE"
    '("#############"
      "#     X     #"
      "# s   +  c  #"
      "# BB  +  BB #"
      "# ~ ~ + ~ ~ #"
      "######G######"
      "#     +  P  #"
      "# BBB    +  #"
      "#  K    KB  #"
      "#  S        #"
      "#############")
    '((3 8) (8 8) (8 6) (9 6)) '((6 6) (6 2) (6 1)) :theme 2)
   (sector-from-map
    "RELIEF MANIFOLD" "VENT THE RELIEF MANIFOLD" "REACH THE EVACUATION RELAY" "VENT THE MANIFOLD"
    '("###############"
      "# X           #"
      "# +   s   c   #"
      "# + B   B   + #"
      "# +         + #"
      "# ######### c #"
      "############G##"
      "# P         + #"
      "# +     B   + #"
      "# +  B      + #"
      "# +         + #"
      "#          S  #"
      "###############")
    '((2 11) (2 7)) '((12 7) (12 4) (2 4) (2 1)) :theme 2)
   (sector-from-map
    "EVACUATION CONTROL" "POWER THE EVACUATION RELAY" "CLEAR THE CONTROL DECK" "POWER RELAY"
    '("#############"
      "#  r  X  r  #"
      "# s ~ + ~ s #"
      "# B B + B B #"
      "# c   +   c #"
      "######G######"
      "#  P  +     #"
      "#  +  B     #"
      "#  S        #"
      "#############")
    '((3 6)) '((6 6) (6 4) (6 2) (6 1)) :theme 3)))


(defstruct game
  (x 4.0) (z -1.0) (yaw 0.0) (pitch 0.0)
  (feet 0.0) (rise-speed 0.0) (stance 1.45) (aim 0.0) sprinting
  (sector-index 0) (breakers-reset 0)
  (health 100) (machines (intake-machines))
  (warning-x 5.6) (warning-z -8.1)
  gate-open (status :playing) (shot-time 0.0)
  (intensity 0) events finale-phase (purge-time 0.0)
  checkpoint (checkpoint-message-time 0.0)
  (weapon :sidearm) (sidearm-rounds 8) (carbine-rounds 18) (scatter-rounds 5) has-scatter
  (reload-time 0.0) (burst-left 0) (flash-time 0.0) (hit-time 0.0)
  ;; Presentation and feel. EFFECTS carries visual-only events for the renderer.
  effects (time 0.0) (water-level 1.0) (gate-time 0.0) (shake 0.0)
  (damage-time 0.0) (damage-x 0.0) (damage-z 0.0) (calm-time 0.0)
  (stride 0.0) (bob 0.0) (notice nil) (notice-time 0.0) (sector-time 0.0)
  (random (sb-ext:seed-random-state 4242)))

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
          (setf (game-checkpoint retry) snapshot
                (game-checkpoint-message-time retry) 2.0)
          retry)
        (make-game))))

(defun current-sector (game)
  (aref *intake-route* (game-sector-index game)))

(defun last-sector-p (game)
  (= (1+ (game-sector-index game)) (length *intake-route*)))

(defun threats-remain-p (game)
  (some (lambda (machine) (plusp (machine-health machine))) (game-machines game)))

(defun obstacles (game)
  (let ((sector (current-sector game)))
    (if (game-gate-open game) (sector-walls sector)
        (cons (sector-gate sector) (sector-walls sector)))))

(defconstant +scatter-sector+ 2
  "The scattergun is recovered on entering the screen racks.")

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
                (game-health game) (max 66 (game-health game)))
          (when (and (= (game-sector-index game) +scatter-sector+) (not (game-has-scatter game)))
            (setf (game-has-scatter game) t
                  (game-notice game) "SCATTERGUN RECOVERED  -  PRESS 3"
                  (game-notice-time game) 5.0))
          (set-checkpoint game)
          (emit game :gate)))))

(defun overlaps-p (x z radius block)
  (and (< (abs (- x (world-box-x block))) (+ radius (/ (world-box-width block) 2)))
       (< (abs (- z (world-box-z block))) (+ radius (/ (world-box-depth block) 2)))))

(defun move-actor (game x z dx dz radius)
  (let ((walls (obstacles game)))
    (unless (some (lambda (wall) (overlaps-p (+ x dx) z radius wall)) walls)
      (incf x dx))
    (unless (some (lambda (wall) (overlaps-p x (+ z dz) radius wall)) walls)
      (incf z dz)))
  (values x z))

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
  (ecase (machine-kind machine)
    (:crawler
     (make-world-box :x (machine-x machine) :y 0.8 :z (machine-z machine)
                     :width 0.85 :height 1.6 :depth 0.85 :material 4))
    (:sentinel
     (make-world-box :x (machine-x machine) :y 1.0 :z (machine-z machine)
                     :width 0.72 :height 2.0 :depth 0.64 :material 8))))

(defun magazine-size (weapon)
  (ecase weapon (:sidearm 8) (:carbine 18) (:scatter 5)))

(defun loaded-rounds (game)
  (ecase (game-weapon game)
    (:sidearm (game-sidearm-rounds game))
    (:carbine (game-carbine-rounds game))
    (:scatter (game-scatter-rounds game))))

(defun (setf loaded-rounds) (rounds game)
  (ecase (game-weapon game)
    (:sidearm (setf (game-sidearm-rounds game) rounds))
    (:carbine (setf (game-carbine-rounds game) rounds))
    (:scatter (setf (game-scatter-rounds game) rounds))))

(defun reload-duration (weapon)
  (ecase weapon (:sidearm 0.7) (:carbine 1.0) (:scatter 1.45)))

(defun destroy-machine (game machine)
  (setf (machine-health machine) 0 (machine-dead-time machine) 0.0
        (machine-charging machine) nil
        (game-shake game) (max (game-shake game) 0.35))
  (emit game :machine-death (machine-x machine) (machine-z machine))
  (effect game :explode (machine-x machine) (machine-z machine) (machine-kind machine)))

(defun trace-shot (game yaw pitch)
  "Fire one ray from the eye. Returns the machine hit, if any."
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
            ((> dy 1e-3) (let ((hit (/ (- 3.2 y) dy))) (when (< hit closest) (setf closest hit wall-hit t))))))
    (dolist (machine (game-machines game))
      (when (plusp (machine-health machine))
        (let ((hit (ray-box x y z dx dy dz (machine-block machine) closest)))
          (when (and hit (< hit closest))
            (setf closest hit target machine)))))
    (let ((hx (+ x (* dx closest))) (hy (+ y (* dy closest))) (hz (+ z (* dz closest))))
      (cond (target
             (effect game :hit hx hy hz dx dz))
            (wall-hit
             (effect game :impact hx hy hz dx dz)
             (emit game :impact hx hz))))
    target))

(defun damage-machine (game machine amount)
  (when (plusp (machine-health machine))
    (setf (machine-health machine) (max 0 (- (machine-health machine) amount))
          (machine-hit-time machine) 0.1
          (game-hit-time game) 0.12)
    (emit game :hit (machine-x machine) (machine-z machine))
    (if (zerop (machine-health machine))
        (destroy-machine game machine)
        (when (eq (machine-kind machine) :crawler)
          ;; Rounds stagger a crawler briefly.
          (setf (machine-attack-time machine) (max (machine-attack-time machine) 0.25))))))

(defun fire-shot (game)
  (let ((weapon (game-weapon game)))
    (emit game (ecase weapon (:sidearm :shot) (:carbine :carbine-shot) (:scatter :scatter-shot)))
    (effect game :muzzle weapon)
    (incf (game-shake game) (ecase weapon (:sidearm 0.06) (:carbine 0.05) (:scatter 0.22)))
    (flet ((jitter (spread) (* spread (- (random 2.0 (game-random game)) 1.0))))
      (if (eq weapon :scatter)
          (let ((tally nil)
                (spread (- 0.075 (* 0.025 (game-aim game)))))
            (dotimes (pellet 7)
              (let ((target (trace-shot game (+ (game-yaw game) (jitter spread))
                                        (+ (game-pitch game) (jitter (* 0.7 spread))))))
                (when target (push target tally))))
            (dolist (machine (remove-duplicates tally))
              (damage-machine game machine (count machine tally))))
          (let* ((spread (if (eq weapon :carbine) (* 0.008 (- 1.0 (game-aim game))) 0.0))
                 (target (trace-shot game (+ (game-yaw game) (jitter spread))
                                     (+ (game-pitch game) (jitter spread)))))
            (when target (damage-machine game target 1)))))))

(defun update-weapon (game dt fire weapon reload)
  (setf (game-flash-time game) (max 0.0 (- (game-flash-time game) dt))
        (game-hit-time game) (max 0.0 (- (game-hit-time game) dt))
        (game-shot-time game) (max 0.0 (- (game-shot-time game) dt)))
  (when (and (eq weapon :scatter) (not (game-has-scatter game)))
    (setf weapon nil))
  (when (and weapon (not (eq weapon (game-weapon game))))
    (setf (game-weapon game) weapon (game-burst-left game) 0
          (game-reload-time game) 0.0 (game-shot-time game) 0.16)
    (emit game :switch))
  (when (plusp (game-reload-time game))
    (setf (game-reload-time game) (max 0.0 (- (game-reload-time game) dt)))
    (when (zerop (game-reload-time game))
      (setf (loaded-rounds game) (magazine-size (game-weapon game)))))
  (cond
    ((and reload (zerop (game-reload-time game))
          (< (loaded-rounds game) (magazine-size (game-weapon game))))
     (setf (game-burst-left game) 0
           (game-reload-time game) (reload-duration (game-weapon game)))
     (emit game :reload))
    ((and (zerop (game-reload-time game)) (zerop (game-shot-time game))
          (or fire (plusp (game-burst-left game))))
     (if (zerop (loaded-rounds game))
         (progn
           (setf (game-shot-time game) 0.3 (game-burst-left game) 0)
           (emit game :dry-fire))
         (let ((carbine (eq (game-weapon game) :carbine)))
           (when carbine
             (when (zerop (game-burst-left game))
               (setf (game-burst-left game) (min 3 (loaded-rounds game))))
             (decf (game-burst-left game)))
           (decf (loaded-rounds game))
           (setf (game-shot-time game)
                 (cond ((plusp (game-burst-left game)) 0.07) (carbine 0.30)
                       ((eq (game-weapon game) :scatter) 0.78) (t 0.22))
                 (game-flash-time game) 0.065)
           (fire-shot game))))))

(defun damage-player (game amount source-x source-z)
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

(defun update-crawler (game machine dt dx dz distance)
  (when (< distance 4.4) (setf (game-intensity game) 2))
  (when (and (< distance 8.0) (<= (machine-warning-time machine) 0)
             (not (event-p game :sentinel-warning)))
    (emit-warning game machine :warning)
    (setf (machine-warning-time machine) 1.35))
  (when (< distance 6.0)
    (face-toward machine dx dz)
    (if (> distance 0.95)
        (when (<= (machine-attack-time machine) 0.6)
          (multiple-value-bind (x z)
              (move-actor game (machine-x machine) (machine-z machine)
                          (* (/ dx distance) dt 1.25) (* (/ dz distance) dt 1.25) 0.4)
            (incf (machine-stride machine)
                  (+ (abs (- x (machine-x machine))) (abs (- z (machine-z machine)))))
            (setf (machine-x machine) x (machine-z machine) z)
            (when (<= (decf (machine-step-time machine) dt) 0)
              (setf (machine-step-time machine) 0.22)
              (emit game :crawler-step x z))))
        (when (<= (machine-attack-time machine) 0)
          (setf (machine-attack-time machine) 0.85)
          (effect game :lunge (machine-x machine) (machine-z machine))
          (damage-player game 20 (machine-x machine) (machine-z machine))))))

(defun sentinel-can-see-p (game machine dx dz distance)
  (and (> distance 0.01) (< distance 8.0) (or (plusp (game-sector-index game)) (< (game-z game) -5.0))
       (notany (lambda (wall)
                 (ray-box (machine-x machine) 1.45 (machine-z machine)
                          (/ dx distance) (/ (- (eye-height game) 1.45) distance)
                          (/ dz distance) wall distance))
               (obstacles game))))

(defun update-sentinel (game machine dx dz distance)
  (let ((visible (sentinel-can-see-p game machine dx dz distance)))
    (when visible
      (face-toward machine dx dz)
      (setf (machine-charge-x machine) (game-x game) (machine-charge-z machine) (game-z game)))
    (when (or visible (machine-charging machine)) (setf (game-intensity game) 2))
    (when (<= (machine-attack-time machine) 0)
      (cond ((machine-charging machine)
             (setf (machine-charging machine) nil
                   (machine-attack-time machine) 1.35)
             (emit game :sentinel-fire (machine-x machine) (machine-z machine))
             (effect game :beam (machine-x machine) (machine-z machine)
                     (machine-charge-x machine) (machine-charge-z machine) visible)
             (when visible
               (damage-player game 14 (machine-x machine) (machine-z machine))))
            (visible
             (setf (machine-charging machine) t (machine-attack-time machine) 0.72)
             (emit-warning game machine :sentinel-warning))))))

(defun update-machines (game dt)
  (setf (game-intensity game) 0)
  (dolist (machine (game-machines game))
    (setf (machine-hit-time machine) (max 0.0 (- (machine-hit-time machine) dt)))
    (unless (plusp (machine-health machine))
      (incf (machine-dead-time machine) dt)))
  (when (game-gate-open game)
    (dolist (machine (game-machines game))
      (when (and (eq (game-status game) :playing) (plusp (machine-health machine)))
        (decf (machine-attack-time machine) dt)
        (decf (machine-warning-time machine) dt)
        (let* ((dx (- (game-x game) (machine-x machine)))
               (dz (- (game-z game) (machine-z machine)))
               (distance (sqrt (+ (* dx dx) (* dz dz)))))
          (when (< distance 8.0)
            (setf (game-intensity game) (max 1 (game-intensity game))))
          (ecase (machine-kind machine)
            (:crawler (update-crawler game machine dt dx dz distance))
            (:sentinel (update-sentinel game machine dx dz distance))))))))

(defun finale-locked-p (game)
  (and (sector-reserves (current-sector game))
       (not (eq (game-finale-phase game) :ready))))

(defun update-finale (game dt)
  (case (game-finale-phase game)
    (:defend
     (unless (threats-remain-p game)
       (setf (game-finale-phase game) :purge (game-purge-time game) 6.0)
       (emit game :surge)
       (emit game :flood)))
    (:purge
     (decf (game-purge-time game) dt)
     (when (< (game-purge-time game) 2.0) (setf (game-intensity game) 1))
     (when (<= (game-purge-time game) 0.0)
       (setf (game-finale-phase game) :reserve
             (game-machines game)
             (append (game-machines game)
                     (mapcar #'copy-machine (sector-reserves (current-sector game)))))
       (effect game :reserve)
       (emit game :surge)
       (emit game :drain)))
    (:reserve
     (unless (threats-remain-p game)
       (setf (game-finale-phase game) :ready)
       (emit game :gate)))))

(defun near-panel-p (game x z radius)
  (< (+ (expt (- (game-x game) x) 2)
        (expt (- (game-z game) z) 2))
     (* radius radius)))

(defun next-breaker (game)
  (nth (game-breakers-reset game) (sector-breakers (current-sector game))))

(defun available-panel (game)
  (when (eq (game-status game) :playing)
    (let* ((sector (current-sector game))
           (breaker (next-breaker game))
           (point (if (game-gate-open game) (sector-exit sector) (sector-panel sector))))
      (cond
        ((and breaker (near-panel-p game (first breaker) (second breaker) 1.6)) :breaker)
        ((near-panel-p game (first point) (second point) 1.6)
         (cond ((not (game-gate-open game)) (if breaker :gate-locked :gate))
               ((finale-locked-p game) :sealed)
               (t :evacuation)))))))

(defun approach-value (value target change)
  (if (< value target) (min target (+ value change)) (max target (- value change))))

(defun standing-in-water-p (game)
  (and (> (game-water-level game) 0.3)
       (some (lambda (pool) (overlaps-p (game-x game) (game-z game) 0.0 pool))
             (sector-water (current-sector game)))))

(defun update-stance (game dt forward sprint crouch jump aim)
  (setf (game-aim game) (approach-value (game-aim game) (if aim 1.0 0.0) (* dt 7.0))
        (game-stance game) (approach-value (game-stance game) (if crouch 1.0 1.45) (* dt 3.0))
        (game-sprinting game) (and sprint (plusp forward) (not (or crouch aim))))
  (when (and jump (not crouch) (zerop (game-feet game)))
    (setf (game-rise-speed game) 4.4)
    (emit game :jump))
  (when (or (plusp (game-feet game)) (plusp (game-rise-speed game)))
    (incf (game-feet game) (* dt (game-rise-speed game)))
    (decf (game-rise-speed game) (* dt 15.0))
    (when (<= (game-feet game) 0.0)
      (setf (game-feet game) 0.0 (game-rise-speed game) 0.0
            (game-shake game) (max (game-shake game) 0.08))
      (emit game :land))))

(defun update-world (game dt)
  "Advance water, gate, recovery and presentation timers."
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
        (game-notice-time game) (max 0.0 (- (game-notice-time game) dt)))
  (if (zerop (game-intensity game))
      (incf (game-calm-time game) dt)
      (setf (game-calm-time game) (min (game-calm-time game) 2.0)))
  (when (and (> (game-calm-time game) 5.0) (< 0 (game-health game) 100))
    (setf (game-health game) (min 100 (+ (game-health game) (max 1 (round (* dt 8))))))))

(defun step-game (game dt forward strafe mouse-x mouse-y fire interact &key weapon reload sprint crouch jump aim)
  (setf (game-events game) nil (game-effects game) nil)
  (when (eq (game-status game) :playing)
    (setf (game-checkpoint-message-time game)
          (max 0.0 (- (game-checkpoint-message-time game) dt)))
    (update-stance game dt forward sprint crouch jump aim)
    (let ((sensitivity (* 0.0025 (- 1.0 (* 0.40 (game-aim game))))))
      (setf (game-yaw game) (rem (+ (game-yaw game) (* mouse-x sensitivity)) (* 2 pi))
            (game-pitch game) (max -1.4 (min 1.4 (- (game-pitch game) (* mouse-y sensitivity))))))
    (let* ((pace (cond (crouch 1.9) (aim 2.4) ((game-sprinting game) 5.8) (t 3.6)))
           (speed (/ (* dt pace) (max 1 (sqrt (+ (* forward forward) (* strafe strafe))))))
           (sine (sin (game-yaw game))) (cosine (cos (game-yaw game)))
           (old-x (game-x game)) (old-z (game-z game)))
      (multiple-value-bind (x z)
          (move-actor game (game-x game) (game-z game)
                      (* speed (+ (* sine forward) (* cosine strafe)))
                      (* speed (+ (* (- cosine) forward) (* sine strafe))) 0.25)
        (setf (game-x game) x (game-z game) z)
        (let ((moved (sqrt (+ (expt (- x old-x) 2) (expt (- z old-z) 2)))))
          (when (zerop (game-feet game))
            (incf (game-bob game) (* moved 2.6))
            (incf (game-stride game) moved)
            (when (> (game-stride game) (if (game-sprinting game) 2.3 1.8))
              (setf (game-stride game) 0.0)
              (if (standing-in-water-p game)
                  (progn (emit game :footstep-water)
                         (effect game :splash x z))
                  (emit game :footstep)))))))
    (let ((panel (when interact (available-panel game))))
      (when (eq panel :breaker)
        (incf (game-breakers-reset game))
        (set-checkpoint game)
        (emit game :breaker)
        (effect game :breaker))
      (when (eq panel :gate)
        (setf (game-gate-open game) t (game-gate-time game) 0.0)
        (when (sector-reserves (current-sector game))
          (setf (game-finale-phase game) :defend))
        (set-checkpoint game)
        (emit game :gate)
        (when (sector-water (current-sector game)) (emit game :drain))
        (effect game :gate))
      (update-weapon game dt (and fire (not (game-sprinting game))) weapon reload)
      (update-machines game dt)
      (when (eq (game-status game) :playing) (update-finale game dt))
      (update-world game dt)
      (when (and (eq panel :evacuation) (eq (game-status game) :playing))
        (advance-sector game))))
  game)
