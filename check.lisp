;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(load (merge-pathnames "bootstrap.lisp" *load-truename*))
(load-low-water-system "low-water")
(in-package #:low-water)

(defun check-prototype ()
  (let* ((crawler (make-machine)) (game (make-game :machines (list crawler))))
    (flet ((tick (&key (forward 0) (strafe 0) (mouse-x 0) fire interact)
             (step-game game (/ 1.0 60) forward strafe mouse-x 0 fire interact)))
      (assert (= 0 (game-intensity game)))
      (tick :interact t)
      (assert (not (game-gate-open game)))
      (dotimes (i 60) (tick :forward 1))
      (assert (<= -3.54 (game-z game) -3.4))
      (setf (machine-x crawler) (game-x game))
      (tick :fire t)
      (assert (= 3 (machine-health crawler)))
      (tick :interact t)
      (assert (game-gate-open game))
      (assert (member :gate (game-events game)))
      (dotimes (i 25) (tick :forward 1))
      (assert (< (game-z game) -4.5))
      (assert (= 2 (game-intensity game)))
      (dotimes (i 42)
        ;; Track the crawler: it is low, weaves and leaps.
        (let ((dx (- (machine-x crawler) (game-x game))) (dz (- (machine-z crawler) (game-z game))))
          (setf (game-yaw game) (atan dx (- dz))
                (game-pitch game) (atan (- 0.7 (eye-height game))
                                        (max 0.3 (sqrt (+ (* dx dx) (* dz dz)))))))
        (tick :fire t))
      (assert (= 0 (machine-health crawler)))
      (assert (= 0 (game-intensity game)))
      (setf (game-yaw game) 0.0 (game-pitch game) 0.0)
      (tick :mouse-x 20)
      (assert (plusp (game-yaw game)))
      (tick :mouse-x -20)
      (dotimes (i 67) (tick :forward 1))
      (tick :interact t)
      ;; The exit hatch opens and the runner walks through it into the next sector.
      (assert (game-transit game))
      (assert (= 0 (game-sector-index game)))
      (dotimes (i 100) (tick))
      (assert (null (game-transit game)))
      (assert (eq :playing (game-status game)))
      (assert (= 1 (game-sector-index game)))
      (assert (not (game-gate-open game)))
      (assert (= 1 (game-sector-index (game-checkpoint game)))))
    (setf crawler (make-machine :x 4.0 :z -7.8)
          game (make-game :gate-open t :health 20 :x 4.0 :z -7.0
                          :machines (list crawler)))
    (step-game game 0.016 0 0 0 0 nil nil)
    (assert (eq :lost (game-status game)))
    (assert (event-p game :warning)))
  (let* ((crawler (make-machine))
         (game (make-game :x 4.0 :z -3.5 :health 80 :machines (list crawler))))
    (step-game game 0.016 0 0 0 0 nil t)
    (assert (game-checkpoint game))
    (setf (game-x game) 5.6 (game-z game) -7.4
          (machine-x crawler) 5.6 (machine-z crawler) -8.1
          (machine-attack-time crawler) 0.0 (game-health game) 20)
    (step-game game 0.016 0 0 0 0 nil nil)
    (assert (eq :lost (game-status game)))
    (let ((retry (retry-game game)))
      (assert (eq :playing (game-status retry)))
      (assert (game-gate-open retry))
      (assert (= 80 (game-health retry)))
      (assert (= -3.5 (game-z retry)))
      (assert (= 3 (machine-health (first (game-machines retry)))))
      (setf (game-health retry) 1 (game-status retry) :lost
            (machine-health (first (game-machines retry))) 0)
      (let ((second-retry (retry-game retry)))
        (assert (= 80 (game-health second-retry)))
        (assert (= 3 (machine-health (first (game-machines second-retry))))))))
  ;; A sentinel turned away comes round before it can lock on, then charges.
  (let* ((sentinel (make-machine :kind :sentinel :x 6.5 :z -9.0 :yaw 0.0))
         (game (make-game :x 4.0 :z -6.0 :gate-open t :machines (list sentinel))))
    (step-game game 0.05 0 0 0 0 nil nil)
    (assert (not (machine-charging sentinel)))
    (dotimes (i 20) (step-game game 0.05 0 0 0 0 nil nil))
    (assert (machine-charging sentinel))
    (assert (< (facing-error sentinel -2.5 3.0) 0.3)))
  ;; Out of sight, its head sweeps.
  (let* ((sentinel (make-machine :kind :sentinel :x 6.5 :z -9.0 :yaw 0.0))
         (game (make-game :x 4.0 :z -6.0 :gate-open t :machines (list sentinel))))
    (setf (game-x game) 30.0 (game-z game) -40.0)
    (let ((yaws (loop repeat 60 do (step-game game 0.05 0 0 0 0 nil nil)
                      collect (machine-yaw sentinel))))
      (assert (> (- (reduce #'max yaws) (reduce #'min yaws)) 0.3))
      (assert (not (machine-charging sentinel)))))
  (let* ((sentinel (make-machine :kind :sentinel :x 6.5 :z -9.0 :yaw (float (atan -2.5 -3.0) 1.0)))
         (game (make-game :x 4.0 :z -6.0 :gate-open t :machines (list sentinel))))
    (step-game game 0.05 0 0 0 0 nil nil)
    (assert (machine-charging sentinel))
    (assert (event-p game :sentinel-warning))
    (assert (= 6.5 (game-warning-x game)))
    (setf (game-z game) -3.0)
    (dotimes (i 16) (step-game game 0.05 0 0 0 0 nil nil))
    (assert (= 100 (game-health game)))
    (setf (game-z game) -6.0 (machine-attack-time sentinel) 0.0)
    (dotimes (i 16) (step-game game 0.05 0 0 0 0 nil nil))
    (assert (= 86 (game-health game))))
  (let ((game (make-game)))
    (step-game game 0.05 1 0 0 0 t nil :sprint t)
    (assert (game-sprinting game))
    (assert (< (game-z game) -1.25))
    (assert (= 8 (loaded-rounds game)))
    (step-game game 0.05 1 0 0 0 nil nil :sprint t :crouch t)
    (assert (not (game-sprinting game)))
    (assert (< (eye-height game) 1.4))
    (step-game game 0.05 0 0 0 0 nil nil :jump t :aim t)
    (assert (plusp (game-feet game)))
    (assert (plusp (game-aim game)))
    (dotimes (i 60) (step-game game (/ 1.0 60) 0 0 0 0 nil nil))
    (assert (zerop (game-feet game)))
    (assert (zerop (game-aim game))))
  (let ((game (make-game :weapon :carbine)))
    (step-game game 0.016 0 0 0 0 t nil)
    (assert (member :carbine-shot (game-events game)))
    (assert (= 17 (loaded-rounds game)))
    (dotimes (i 12) (step-game game (/ 1.0 60) 0 0 0 0 nil nil))
    (assert (= 15 (loaded-rounds game)))
    (assert (zerop (game-burst-left game)))
    (step-game game 0.016 0 0 0 0 nil nil :reload t)
    (assert (member :reload (game-events game)))
    (dotimes (i 61) (step-game game (/ 1.0 60) 0 0 0 0 t nil :reload nil))
    (assert (>= (loaded-rounds game) 17))
    (step-game game 0.016 0 0 0 0 nil nil :weapon :sidearm)
    (assert (= 8 (loaded-rounds game)))
    (setf (loaded-rounds game) 0 (game-shot-time game) 0.0)
    (step-game game 0.016 0 0 0 0 t nil)
    (assert (member :dry-fire (game-events game))))
  (let* ((game (make-game :warning-x 7.0 :warning-z -1.0))
         (mixer (make-mixer))
         (buffer (make-array (* 2 +audio-block+) :element-type 'single-float)))
    (multiple-value-bind (left right) (pan-warning game)
      (assert (> right left)))
    (setf (game-yaw game) pi)
    (multiple-value-bind (left right) (pan-warning game)
      (assert (> left right)))
    (setf (game-yaw game) 0.0 (game-intensity game) 2
          (mixer-cursor mixer) (- +bar-length+ 16))
    (mix-block mixer game buffer)
    (assert (= 2 (mixer-bar-intensity mixer)))
    (assert (plusp (mixer-combat mixer)))
    ;; A burst of combat between bar lines still brings the combat layer in at the
    ;; next bar, even if the fight is over by then.
    (let ((quiet (make-mixer)) (burst (make-game)))
      (setf (mixer-cursor quiet) 16 (game-intensity burst) 2)
      (mix-block quiet burst buffer)
      (setf (game-intensity burst) 0 (mixer-cursor quiet) (- +bar-length+ 16))
      (mix-block quiet burst buffer)
      (assert (= 2 (mixer-bar-intensity quiet))))
    (queue-effects mixer '(:warning :shot))
    (mix-block mixer game buffer)
    (assert (< 0 (mixer-warning mixer) 12000))
    (assert (loop for i below (length buffer) by 2
                  thereis (/= (aref buffer i) (aref buffer (1+ i)))))
    (assert (every (lambda (sample) (<= -1.0 sample 1.0)) buffer)))
  (format t "Gameplay and audio checks passed.~%"))

(defun check-finale ()
  (let* ((index (1- (length *intake-route*)))
         (sector (aref *intake-route* index))
         (game (make-game :sector-index index
                          :machines (mapcar #'copy-machine (sector-machines sector)))))
    (destructuring-bind (x z) (sector-panel sector)
      (setf (game-x game) x (game-z game) z))
    (step-game game 0.01 0 0 0 0 nil t)
    (assert (eq :defend (game-finale-phase game)))
    (dolist (machine (game-machines game)) (setf (machine-health machine) 0))
    (destructuring-bind (x z) (sector-exit sector)
      (setf (game-x game) x (game-z game) z))
    (step-game game 0.01 0 0 0 0 nil t)
    (assert (eq :purge (game-finale-phase game)))
    (assert (member :surge (game-events game)))
    (assert (eq :sealed (available-panel game)))
    (dotimes (i 121) (step-game game 0.05 0 0 0 0 nil nil))
    (assert (eq :reserve (game-finale-phase game)))
    (assert (= (count-if (lambda (machine) (plusp (machine-health machine))) (game-machines game))
               (length (sector-reserves sector))))
    (setf (game-status game) :lost)
    (let ((retry (retry-game game)))
      (assert (eq :defend (game-finale-phase retry)))
      (assert (zerop (game-purge-time retry)))
      (assert (= (length (game-machines retry)) (length (sector-machines sector))))
      (assert (every (lambda (machine) (plusp (machine-health machine))) (game-machines retry))))
    (setf (game-status game) :playing)
    (dolist (machine (game-machines game)) (setf (machine-health machine) 0))
    (step-game game 0.01 0 0 0 0 nil t)
    (assert (eq :ready (game-finale-phase game)))
    (assert (eq :playing (game-status game)))
    (step-game game 0.01 0 0 0 0 nil t)
    (assert (eq :won (game-status game))))
  (format t "Evacuation finale and checkpoint checks passed.~%"))

(defun check-surge-breakers ()
  (let* ((index (position-if #'sector-breakers *intake-route*))
         (sector (aref *intake-route* index))
         (game (make-game :sector-index index :machines nil)))
    (flet ((visit (point)
             (setf (game-x game) (first point) (game-z game) (second point))
             (step-game game 0.01 0 0 0 0 nil t)))
      ;; The burst main pours full until the breakers choke it back.
      (assert (burst-main sector))
      (assert (= 1.0 (burst-flow game)))
      (visit (sector-panel sector))
      (assert (eq :gate-locked (available-panel game)))
      (visit (second (sector-breakers sector)))
      (assert (zerop (game-breakers-reset game)))
      (visit (first (sector-breakers sector)))
      (assert (= 1 (game-breakers-reset game)))
      (assert (< 0.0 (burst-flow game) 0.5))
      (setf (game-status game) :lost)
      (setf game (retry-game game))
      (assert (= 1 (game-breakers-reset game)))
      (visit (sector-panel sector))
      (assert (not (game-gate-open game)))
      (visit (second (sector-breakers sector)))
      (visit (sector-panel sector))
      (assert (game-gate-open game))
      ;; Isolating the surge shuts it off.
      (assert (zerop (burst-flow game)))))
  (format t "Surge breaker order, burst main and recovery checks passed.~%"))

(defun check-combat ()
  ;; A round through a sentinel's optic head counts double.
  (let* ((sentinel (make-machine :kind :sentinel :x 4.0 :z -7.0 :health 5))
         (game (make-game :x 4.0 :z -4.5 :gate-open t :machines (list sentinel))))
    (setf (game-pitch game) (atan (- 1.6 (eye-height game)) 2.5))
    (step-game game 0.016 0 0 0 0 t nil)
    (assert (= 3 (machine-health sentinel)))
    (assert (plusp (game-crit-time game))))
  ;; A crawler winds up, then leaps; a runner who sidesteps is missed.
  (flet ((pounce-damage (strafe)
           (let* ((crawler (make-machine :x 4.0 :z -7.6 :alert t))
                  (game (make-game :x 4.0 :z -4.5 :gate-open t :gate-time 5.0
                                   :machines (list crawler))))
             (dotimes (i 70) (step-game game (/ 1.0 60) 0 (if (member (machine-mode crawler) '(:windup :pounce)) strafe 0) 0 0 nil nil))
             (- 100 (game-health game)))))
    (assert (>= (pounce-damage 0) 24))
    (assert (zerop (pounce-damage 1))))
  ;; Empty reserves fall back to the sidearm; salvage restores them.
  (let ((game (make-game :weapon :carbine :carbine-rounds 0 :carbine-reserve 0)))
    (step-game game 0.016 0 0 0 0 t nil)
    (assert (eq :sidearm (game-weapon game)))
    (setf (game-pickups game) (list (list :ammo (game-x game) (game-z game))))
    (step-game game 0.016 0 0 0 0 nil nil)
    (assert (= 12 (game-carbine-reserve game)))
    (assert (null (game-pickups game))))
  ;; Pool ambushers stay dormant and untargetable until the bed drains.
  (let* ((sector (aref *intake-route* 1))
         (game (make-game :sector-index 1 :gate-open t :gate-time 0.0
                          :machines (mapcar #'copy-machine (sector-machines sector))))
         (ambushers (remove-if #'zerop (game-machines game) :key #'machine-delay)))
    (assert ambushers)
    (assert (notany (lambda (machine) (machine-active-p game machine)) ambushers))
    (setf (game-gate-time game) 4.9)
    (assert (every (lambda (machine) (machine-active-p game machine)) ambushers)))
  (format t "Weak point, pounce, reserve and ambush checks passed.~%"))

(defun check-flood ()
  ;; The surge rises on its own; a runner who waits drowns.
  (let ((game (make-game :machines nil)))
    (loop repeat 4000 while (eq :playing (game-status game))
          do (step-game game 0.05 0 0 0 0 nil nil))
    (assert (eq :lost (game-status game)))
    (assert (eq :drowned (game-loss-cause game)))
    (assert (head-under-p game))
    ;; Retrying never drops the runner back into a drowning deck.
    (setf (game-checkpoint game) (copy-game-state game))
    (assert (<= (game-flood (retry-game game)) 0.4)))
  ;; Deep water slows the runner and stops sprinting.
  (let ((game (make-game :machines nil :flood 1.0)))
    (step-game game 0.05 1 0 0 0 nil nil :sprint t)
    (assert (not (game-sprinting game)))
    (assert (< (wading-factor game) 0.6)))
  ;; The main control runs the pumps and drains the deck.
  (let ((game (make-game :machines nil :flood 0.8 :x 4.0 :z -3.5)))
    (step-game game 0.05 0 0 0 0 nil t)
    (assert (game-gate-open game))
    (dotimes (i 120) (step-game game 0.05 0 0 0 0 nil nil))
    (assert (< (game-flood game) 0.1)))
  (format t "Rising flood, drowning and pump checks passed.~%"))

(defun check-campaign ()
  (let ((path (merge-pathnames (format nil "low-water-check-~D/progress.lisp" (random 1000000 (make-random-state t)))
                               (uiop:temporary-directory))))
    (unwind-protect
         (progn
           ;; A missing save starts a fresh campaign with only the first mission open.
           (let ((progress (load-progress path)))
             (assert (= 1 (progress-unlocked progress)))
             (assert (mission-unlocked-p progress 0))
             (assert (not (mission-unlocked-p progress 1)))
             ;; Completing a mission records the time and unlocks the next.
             (assert (record-mission progress 0 900d0))
             (assert (not (record-mission progress 0 950d0)))
             (assert (record-mission progress 0 800d0))
             (assert (= 2 (progress-unlocked progress)))
             (setf (progress-difficulty progress) :hard)
             (assert (= 10 (progress-music-volume progress) (progress-effects-volume progress)))
             (setf (progress-music-volume progress) 3 (progress-effects-volume progress) 0)
             (assert (save-progress progress path)))
           (let ((progress (load-progress path)))
             (assert (= 800d0 (first (progress-best progress))))
             (assert (= 2 (progress-unlocked progress)))
             (assert (eq :hard (progress-difficulty progress)))
             (assert (= 3 (progress-music-volume progress)))
             (assert (= 0 (progress-effects-volume progress))))
           ;; Corrupt or hostile files fall back to defaults and never evaluate code.
           (with-open-file (out path :direction :output :if-exists :supersede)
             (write-string "(:unlocked #.(error \"evaluated\") :best" out))
           (assert (= 1 (progress-unlocked (load-progress path)))))
      (uiop:delete-directory-tree (uiop:pathname-directory-pathname path) :validate t
                                  :if-does-not-exist :ignore)))
  ;; Volume settings: full volume leaves the mix untouched, zero silences it.
  (assert (= 1.0 (volume-gain 10)))
  (assert (= 0.0 (volume-gain 0)))
  (assert (< 0.0 (volume-gain 3) (volume-gain 7) 1.0))
  (let ((mixer (make-mixer)))
    (set-mixer-volumes mixer 5 0)
    (assert (= (volume-gain 5) (mixer-music-volume mixer)))
    (assert (= 0.0 (mixer-effects-volume mixer))))
  ;; Difficulty scales the damage taken and the rate the surge rises.
  (flet ((hit (difficulty)
           (let ((game (make-game :difficulty difficulty :machines nil)))
             (damage-player game 20 0.0 0.0)
             (- 100 (game-health game)))))
    (assert (< (hit :relaxed) (hit :standard) (hit :hard))))
  (assert (< (flood-rate (make-game :difficulty :relaxed)) (flood-rate (make-game))
             (flood-rate (make-game :difficulty :hard))))
  ;; Missions start at their first sector; a retry without a checkpoint restarts the mission.
  (let ((game (begin-mission 0 :difficulty :hard)))
    (assert (and (zerop (game-mission game)) (zerop (game-sector-index game))))
    (assert (eq :hard (game-difficulty game)))
    (setf (game-status game) :lost)
    (assert (eq :hard (game-difficulty (retry-game game)))))
  (assert (mission-playable-p 0))
  ;; --sector: straight into Surge Gallery, armed as a runner who got there.
  (let* ((game (skip-to-sector (begin-mission 0) 3))
         (sector (current-sector game)))
    (assert (= 3 (game-sector-index game)))
    (assert (equal (sector-start sector) (list (game-x game) (game-z game))))
    (assert (= (length (sector-machines sector)) (length (game-machines game))))
    (assert (and (game-has-scatter game) (plusp (game-scatter-reserve game))))
    (assert (not (game-has-harpoon game))))
  (assert (game-has-harpoon (skip-to-sector (begin-mission 1) 4)))
  (format t "Campaign progress, difficulty and mission start checks passed.~%"))

(defun check-platforms ()
  ;; A test room: stairs climb east to a walkway; the gate leads on to the exit.
  (let* ((sector (sector-from-map "TEST" "TEST" "TEST" "TEST"
                                  '("#######"
                                    "#  X  #"
                                    "#     #"
                                    "###G###"
                                    "# P   #"
                                    "#S1233#"
                                    "#######")
                                  '((1 5)) '((3 1))))
         (*missions* (vector (make-mission :name "TEST" :sectors (vector sector)))))
    (let ((game (make-game :machines nil)))
      (destructuring-bind (x z) (sector-start sector)
        (setf (game-x game) x (game-z game) z (game-yaw game) (/ pi 2)))
      ;; Walk east up the stairs onto the walkway.
      (dotimes (i 150) (step-game game (/ 1.0 60) 1 0 0 0 nil nil))
      (assert (> (game-x game) 12.0))
      (assert (< 1.1 (game-feet game) 1.3))
      ;; A crawler on the floor below cannot bite a runner on the walkway.
      (let ((crawler (make-machine :x (game-x game) :z (+ (game-z game) 1.6) :alert t)))
        (setf (game-machines game) (list crawler) (game-gate-open game) t)
        (dotimes (i 120) (step-game game (/ 1.0 60) 0 0 0 0 nil nil))
        (assert (= 100 (game-health game))))
      ;; Walking back west drops the runner off the end of the stairs to the floor.
      (setf (game-machines game) nil (game-yaw game) (* 1.5 pi))
      (dotimes (i 200) (step-game game (/ 1.0 60) 1 0 0 0 nil nil))
      (assert (< (game-x game) 4.0))
      (assert (zerop (game-feet game)))
      ;; Dropping off a walkway's side never leaves the runner wedged against it.
      (setf (game-x game) 12.3 (game-z game) -15.0 (game-feet game) 0.0)
      (multiple-value-bind (x z) (move-actor game 12.3 -15.0 0.0 0.2 0.25 0.0)
        (declare (ignore x))
        (assert (> z -15.0)))
      ;; Raised ground keeps the runner's head out of the surge longer.
      (setf (game-x game) 15.0 (game-feet game) 1.2 (game-flood game) 1.5)
      (assert (not (head-under-p game)))
      (assert (< (water-depth game) 0.4))
      ;; The autopilot's path search climbs the stairs; a machine's does not.
      (setf (game-x game) 3.0 (game-feet game) 0.0)
      (let ((step (path-toward game 3.0 -15.0 15.0 -15.0 0.3 t)))
        (assert (> (first step) 3.0)))))
  (format t "Walkway, stair and climbing checks passed.~%"))

(defun check-locks ()
  ;; A lock chamber beside a 1.2 m walkway carrying the main control.
  (let* ((sector (sector-from-map "TEST" "TEST" "TEST" "TEST"
                                  '("#########"
                                    "#   X   #"
                                    "#       #"
                                    "####G####"
                                    "#V LL333#"
                                    "#S LL3Q3#"
                                    "#########")
                                  '((1 4 :use) (4 4) (6 4)) '((4 2) (4 1))))
         (*missions* (vector (make-mission :name "TEST" :sectors (vector sector)))))
    (let ((game (make-game :machines nil)))
      (destructuring-bind (x z) (sector-start sector) (setf (game-x game) x (game-z game) z))
      ;; The walkway is out of reach while the chamber is dry.
      (setf (game-x game) 12.0 (game-z game) -13.0 (game-yaw game) (/ pi 2))
      (dotimes (i 60) (step-game game (/ 1.0 60) 1 0 0 0 nil nil))
      (assert (< (game-x game) 13.6))
      (assert (zerop (game-feet game)))
      ;; Work the valve: the chamber floods.
      (setf (game-x game) 3.0 (game-z game) -12.0)
      (step-game game 0.05 0 0 0 0 nil t)
      (assert (game-lock-filling game))
      (dotimes (i 140) (step-game game 0.05 0 0 0 0 nil nil))
      (assert (> (game-lock-level game) 1.2))
      ;; Swim out over the chamber and float up onto the walkway.
      (setf (game-x game) 12.0 (game-z game) -14.6)
      (dotimes (i 30) (step-game game (/ 1.0 60) 0 0 0 0 nil nil))
      (assert (> (game-feet game) 0.7))
      (assert (not (head-under-p game)))
      (dotimes (i 110) (step-game game (/ 1.0 60) 1 0 0 0 nil nil))
      (assert (> (game-x game) 16.5))
      (assert (< 1.1 (game-feet game) 1.3))
      (assert (eq :gate (available-panel game)))
      ;; A crawler caught in the flooded chamber shorts out.
      (let ((crawler (make-machine :x 12.0 :z -15.0 :health 4)))
        (setf (game-machines game) (list crawler) (game-gate-open game) t (game-gate-time game) 5.0)
        (dotimes (i 100) (step-game game 0.05 0 0 0 0 nil nil))
        (assert (zerop (machine-health crawler))))
      ;; Draining lowers the swimmer back to the floor of the chamber.
      (setf (game-x game) 3.0 (game-z game) -12.0 (game-feet game) 0.0)
      (step-game game 0.05 0 0 0 0 nil t)
      (assert (not (game-lock-filling game)))
      (dotimes (i 120) (step-game game 0.05 0 0 0 0 nil nil))
      (assert (zerop (game-lock-level game)))))
  (format t "Lock chamber, floating and drowning checks passed.~%"))

(defun check-wardens ()
  (flet ((setup (&key (yaw 0.0) (x 4.0) (z -7.0))
           ;; A warden at X Z facing YAW (0 faces -z), the runner at 4, -3.5 looking -z.
           (let* ((warden (make-machine :kind :warden :x x :z z :health 8 :yaw yaw))
                  (game (make-game :x 4.0 :z -3.5 :gate-open t :gate-time 5.0 :machines (list warden))))
             (setf (game-pitch game) (atan (- 1.1 (eye-height game)) (- (game-z game) z)))
             (values game warden))))
    ;; Facing the runner (yaw pi faces +z), the shield turns every round.
    (multiple-value-bind (game warden) (setup :yaw (float pi 1.0))
      (setf (machine-alert warden) nil (machine-x warden) 4.0)
      (step-game game 0.016 0 0 0 0 t nil)
      (assert (= 8 (machine-health warden)))
      (assert (event-p game :shield)))
    ;; From behind, rounds strike the core for double damage.
    (multiple-value-bind (game warden) (setup :yaw 0.0)
      (setf (machine-alert warden) nil)
      (setf (game-x game) 4.0)
      (step-game game 0.016 0 0 0 0 t nil)
      (assert (= 6 (machine-health warden))))
    ;; Close in, it rears up and slams; backing away avoids it, standing still does not.
    (flet ((slam-damage (back)
             (multiple-value-bind (game warden) (setup :yaw (float pi 1.0) :z -5.4)
               (setf (machine-alert warden) t)
               (dotimes (i 60)
                 (step-game game (/ 1.0 60) (if (and back (eq (machine-mode warden) :windup)) -1 0)
                            0 0 0 nil nil))
               (values (- 100 (game-health game)) warden))))
      (multiple-value-bind (damage warden) (slam-damage nil)
        (assert (>= damage 28))
        ;; Venting after the slam, its shield is down: a frontal round hits the core.
        (assert (eq :vent (machine-mode warden))))
      (assert (zerop (slam-damage t)))))
  (format t "Warden shield, flank, slam and vent checks passed.~%"))

(defun check-eels ()
  (let* ((sector (sector-from-map "TEST" "TEST" "TEST" "TEST"
                                  '("#########"
                                    "#   X   #"
                                    "#       #"
                                    "####G####"
                                    "#V LLL33#"
                                    "#S LeL3P#"
                                    "#########")
                                  '((1 4 :use)) '((4 1))))
         (*missions* (vector (make-mission :name "TEST" :sectors (vector sector)))))
    (let* ((game (make-game :machines (mapcar #'copy-machine (sector-machines sector))))
           (eel (first (game-machines game))))
      (assert (eq :eel (machine-kind eel)))
      ;; A dry chamber hides the eel: it cannot be hit and does not hold the hatch.
      (assert (not (machine-active-p game eel)))
      (assert (not (threats-remain-p game)))
      ;; Flood the chamber and swim in: the eel comes out, closes in and bites.
      (setf (game-lock-filling game) t (game-lock-level game) 1.22)
      (assert (machine-active-p game eel))
      (setf (game-x game) 10.0 (game-z game) -13.5 (game-feet game) 0.77)
      (let ((health (game-health game)))
        (dotimes (i 240) (step-game game (/ 1.0 60) 0 0 0 0 nil nil))
        (assert (< (game-health game) health)))
      ;; It never leaves the deep water of the chamber.
      (assert (in-lock-p game (machine-x eel) (machine-z eel)))
      ;; Its body has laid a trail to follow.
      (assert (> (length (machine-trail eel)) 3))
      ;; A runner up on the dry walkway is out of its reach.
      (setf (game-x game) 21.0 (game-z game) -15.0 (game-feet game) 1.2 (game-health game) 100)
      (dotimes (i 240) (step-game game (/ 1.0 60) 0 0 0 0 nil nil))
      (assert (= 100 (game-health game)))
      ;; Drained, it slips away out of reach again.
      (setf (game-lock-filling game) nil (game-lock-level game) 0.0)
      (assert (not (machine-active-p game eel)))))
  (format t "Eel habitat, hunting, reach and hatch checks passed.~%"))

(defun check-drones ()
  (let* ((sector (sector-from-map "TEST" "TEST" "TEST" "TEST"
                                  '("#########"
                                    "%   X   %"
                                    "%       %"
                                    "%  %%%  %"
                                    "%   f   %"
                                    "####G####"
                                    "% P S   %"
                                    "#########")
                                  '((2 6)) '((4 1)) :theme 6))
         (*missions* (vector (make-mission :name "TEST" :sectors (vector sector))))
         (game (make-game :machines (mapcar #'copy-machine (sector-machines sector))
                          :gate-open t :gate-time 5.0 :x 12.0 :z -6.0))
         (drone (first (game-machines game))))
    (assert (eq :drone (machine-kind drone)))
    (assert (open-sky-p sector))
    ;; It hovers, circles the runner and fires; the bolts hurt.
    (dotimes (i 600) (step-game game (/ 1.0 60) 0 0 0 0 nil nil))
    (assert (< (game-health game) 100))
    (assert (> (machine-lift drone) 1.9))
    ;; It flies over the low parapets that block a runner.
    (setf (machine-x drone) 12.0 (machine-z drone) -12.0)
    (multiple-value-bind (x z) (move-actor game 12.0 -12.0 0.0 1.8 0.35 2.0)
      (declare (ignore x))
      (assert (> z -10.5)))
    (multiple-value-bind (x z) (move-actor game 12.0 -7.0 0.0 -2.0 0.25 0.0)
      (declare (ignore x))
      (assert (> z -7.4)))
    ;; Rounds aimed at its hover height bring it down.
    (setf (game-x game) 12.0 (game-z game) -6.0 (machine-x drone) 12.0 (machine-z drone) -10.0
          (machine-mode drone) nil (game-yaw game) 0.0)
    (dotimes (i 30)
      (setf (game-pitch game) (atan (- (machine-lift drone) (eye-height game))
                                    (- (game-z game) (machine-z drone)))
            (machine-x drone) 12.0 (machine-z drone) -10.0)
      (step-game game (/ 1.0 60) 0 0 0 0 t nil))
    (assert (zerop (machine-health drone))))
  (format t "Drone hover, fire, flight and shoot-down checks passed.~%"))

(defun check-waves ()
  (let* ((sector (sector-from-map "TEST" "TEST" "TEST" "TEST"
                                  '("###########"
                                    "%    X    %"
                                    "%         %"
                                    "%   B     %"
                                    "%      33 %"
                                    "#####G#####"
                                    "% P  S    %"
                                    "###########")
                                  '((2 6)) '((5 1)) :theme 6))
         (*missions* (vector (make-mission :name "TEST" :sectors (vector sector)))))
    (flet ((wave-damage (x z &key (feet 0.0))
             (let ((game (make-game :machines nil :gate-open t :x x :z z :feet feet
                                    :wave-time 0.01 :wave-dir 1.0)))
               (setf (game-wave-dir game) 1.0)
               (dotimes (i 300) (step-game game (/ 1.0 60) 0 0 0 0 nil nil))
               (- 100 (game-health game)))))
      ;; Caught in the open, a wave hurts.
      (assert (>= (wave-damage 20.0 -6.0) 14))
      ;; In the lee of a breakwater (down-wave of it) the runner is spared.
      (assert (zerop (wave-damage 13.6 -9.0)))
      ;; ...but on the side facing the wave it is no shelter at all.
      (assert (plusp (wave-damage 10.4 -9.0)))
      ;; A wave that catches the runner carries them several metres.
      (let ((game (make-game :machines nil :gate-open t :x 20.0 :z -6.0 :wave-time 0.01 :wave-dir 1.0)))
        (setf (game-wave-dir game) 1.0)
        (dotimes (i 300) (step-game game (/ 1.0 60) 0 0 0 0 nil nil))
        (assert (> (game-x game) 24.0)))
      ;; Up on a walkway the wave runs underneath.
      (assert (zerop (wave-damage 22.0 -12.0 :feet 1.2)))))
  (format t "Wave strike, shelter and walkway checks passed.~%"))

(defun check-arsenal ()
  ;; The harpoon bolt runs through its first mark into a second.
  (let* ((near (make-machine :x 4.0 :z -6.0 :health 9 :alert nil))
         (far (make-machine :x 4.0 :z -8.0 :health 9 :alert nil))
         (game (make-game :x 4.0 :z -3.5 :gate-open t :gate-time 5.0 :machines (list near far)
                          :weapon :harpoon :has-harpoon t)))
    (setf (game-pitch game) (atan (- 0.7 (eye-height game)) 3.0))
    (step-game game 0.016 0 0 0 0 t nil)
    (assert (< (machine-health near) 9))
    (assert (< (machine-health far) 9)))
  ;; Later missions start with the harpoon gun carried over.
  (assert (game-has-harpoon (begin-mission 2)))
  (assert (not (game-has-harpoon (begin-mission 1))))
  ;; Upgrades change the arsenal.
  (let ((game (make-game :upgrades '(:extended-magazine :quick-reload :plating))))
    (assert (= 24 (magazine-size :carbine game)))
    (assert (< (reload-duration :carbine game) (reload-duration :carbine)))
    (damage-player game 20 0.0 0.0)
    (assert (> (game-health game) 80)))
  ;; Finding every cache in a mission earns its upgrade.
  (let ((progress (make-progress)))
    (record-mission progress 0 900d0 1)
    (assert (null (progress-upgrades progress)))
    (record-mission progress 0 950d0 2)
    (assert (member :extended-magazine (progress-upgrades progress)))
    (assert (= 2 (first (progress-caches progress)))))
  ;; A cache is collected by walking up to it, once.
  (let* ((mission (aref *missions* 0))
         (index (position-if #'sector-caches (mission-sectors mission)))
         (point (first (sector-caches (aref (mission-sectors mission) index))))
         (game (make-game :sector-index index :machines nil :health 50)))
    (setf (game-x game) (first point) (game-z game) (second point))
    (step-game game 0.016 0 0 0 0 nil nil)
    (step-game game 0.016 0 0 0 0 nil nil)
    (assert (= 1 (length (game-caches-found game))))
    (assert (= 80 (game-health game))))
  (format t "Harpoon, carry-over, cache and upgrade checks passed.~%"))

(check-prototype)
(check-finale)
(check-surge-breakers)
(check-combat)
(check-flood)
(check-campaign)
(check-platforms)
(check-locks)
(check-wardens)
(check-eels)
(check-drones)
(check-waves)
(check-arsenal)
