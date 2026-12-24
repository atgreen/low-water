;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(in-package #:low-water)

;;; Heads-up display and full-screen menus. Coordinates here have their origin
;;; at the top-left corner; the native layer's origin is bottom-left.

(defvar *hud-width* 960)
(defvar *hud-height* 540)

(defparameter +white+ '(.93 .96 .98))
(defparameter +teal+ '(.32 .96 .80))
(defparameter +amber+ '(1.0 .72 .26))
(defparameter +red+ '(1.0 .27 .22))
(defparameter +dim+ '(.55 .63 .68))

(defun hud-scale ()
  (max 2 (round (min (/ *hud-height* 330) (/ *hud-width* 560)))))

(defun rect (x top w h color &optional (alpha 1.0))
  (destructuring-bind (r g b) color
    (lw-hud-rect (float x 1.0) (float (- *hud-height* top h) 1.0) (float w 1.0) (float h 1.0)
                 (float r 1.0) (float g 1.0) (float b 1.0) (float alpha 1.0))))

(defun panel (x top w h &optional (alpha 0.62))
  (lw-hud-gradient (float x 1.0) (float (- *hud-height* top h) 1.0) (float w 1.0) (float h 1.0)
                   .01 .025 .035 (float alpha 1.0) .03 .06 .075 (float (* 0.8 alpha) 1.0)))

(defun text-width (string scale)
  (max 0 (- (* 6 scale (length string)) scale)))

(defun text (x top scale string color &optional (alpha 1.0) (shadow t))
  (destructuring-bind (r g b) color
    (when shadow
      (lw-hud-text (float (+ x (max 1 (floor scale 2))) 1.0)
                   (float (- *hud-height* top (* 7 scale) (max 1 (floor scale 2))) 1.0)
                   (float scale 1.0) string 0.0 0.0 0.0 (float (* 0.6 alpha) 1.0)))
    (lw-hud-text (float x 1.0) (float (- *hud-height* top (* 7 scale)) 1.0) (float scale 1.0)
                 string (float r 1.0) (float g 1.0) (float b 1.0) (float alpha 1.0))))

(defun centered-text (top scale string color &optional (alpha 1.0))
  (text (floor (- *hud-width* (text-width string scale)) 2) top scale string color alpha))

(defun message-stack (top lines)
  "Draw LINES centred and stacked down from TOP on one backing plate; returns the
top of the space below it. Each line is (SCALE STRING COLOR ALPHA [PRESENCE]):
PRESENCE, which defaults to ALPHA, fades the plate, so a blinking line keeps a
steady plate."
  (if (null lines)
      top
      (let* ((unit (hud-scale))
             (pad (* 3 unit))
             (w (reduce #'max lines :key (lambda (line) (text-width (second line) (first line)))))
             (h (- (reduce #'+ lines :key (lambda (line) (+ (* 7 (first line)) (* 3 unit)))) (* 3 unit)))
             (presence (reduce #'max lines :key (lambda (line) (or (fifth line) (fourth line))))))
        (panel (- (floor (- *hud-width* w) 2) pad) (- top pad) (+ w (* 2 pad)) (+ h (* 2 pad))
               (* 0.62 presence))
        (let ((y top))
          (loop for (scale string color alpha) in lines
                do (centered-text y scale string color alpha)
                   (incf y (+ (* 7 scale) (* 3 unit)))))
        (+ top h (* 2 pad)))))

(defun glow-text (x top scale string color alpha)
  "Large text with a soft halo."
  (destructuring-bind (r g b) color
    (loop for (dx dy a) in '((-2 0 .10) (2 0 .10) (0 -2 .10) (0 2 .10) (-4 0 .05) (4 0 .05)
                             (0 -4 .05) (0 4 .05))
          do (lw-hud-text (float (+ x dx) 1.0) (float (- *hud-height* top (* 7 scale) dy) 1.0)
                          (float scale 1.0) string (float r 1.0) (float g 1.0) (float b 1.0)
                          (float (* a alpha) 1.0))))
  (text x top scale string color alpha))

;;; ------------------------------------------------------------- in-game

(defun weapon-label (weapon)
  (ecase weapon (:sidearm "SIDEARM") (:carbine "BURST CARBINE") (:scatter "SCATTERGUN") (:harpoon "HARPOON GUN")))

(defun objective-text (game)
  (let ((sector (current-sector game)))
    (case (game-finale-phase game)
      (:defend (if (threats-remain-p game) "CLEAR THE CONTROL DECK" "REACH THE RELAY"))
      (:purge "SURGE PURGE - RELOAD AND PREPARE")
      (:reserve "CLEAR THE RESERVE MACHINES")
      (:ready "OPEN THE EVACUATION CHANNEL")
      (otherwise
       (cond ((and (game-gate-open game) (threats-remain-p game))
              (format nil "CLEAR THE MACHINES  -  ~D LEFT"
                      (holding-machines game)))
             ((game-gate-open game) (sector-approach sector))
             ((next-breaker game)
              (if (zerop (game-breakers-reset game))
                  "RESET THE WEST BREAKER" "RESET THE EAST BREAKER"))
             (t (sector-objective sector)))))))

(defun prompt-text (game)
  (let ((sector (current-sector game)))
    (case (available-panel game)
      (:gate (values (subseq (sector-prompt sector) 3) t))
      (:breaker (values "RESET BREAKER" t))
      (:pumps (values "RUN THE PUMPS" t))
      (:valve-fill (values "FLOOD THE LOCK" t))
      (:valve-drain (values "DRAIN THE LOCK" t))
      (:hatch-sealed (let ((left (holding-machines game)))
                       (values (format nil "HATCH HELD BY MACHINES  -  ~D LEFT" left) nil)))
      (:pumps-charging (values (format nil "PUMPS RECHARGING  ~D" (ceiling (game-pump-cooldown game))) nil))
      (:pumps-locked (values "PUMPS OVERRIDDEN BY THE PURGE" nil))
      (:gate-locked (values "RESET BOTH BREAKERS FIRST" nil))
      (:evacuation (values (if (last-sector-p game) (mission-final-prompt (current-mission game))
                               "ENTER NEXT SECTOR")
                           t))
      (:sealed (values (if (eq (game-finale-phase game) :purge)
                           "WAIT FOR THE PURGE" "CONTROL LOCKED DURING ALERT")
                       nil)))))

(defun draw-crosshair (game)
  (let* ((cx (floor *hud-width* 2)) (cy (floor *hud-height* 2))
         (aim (game-aim game))
         (gap (round (+ 4 (* 7 (- 1.0 aim)) (* 40 (game-flash-time game))
                        (if (eq (game-weapon game) :scatter) 8 0))))
         (alpha (- 0.9 (* 0.55 aim)))
         (color (if (plusp (game-hit-time game)) +red+ +white+)))
    (rect (- cx 1) (- cy 1) 2 2 color alpha)
    (rect (+ cx gap) cy 8 1 color alpha)
    (rect (- cx gap 8) cy 8 1 color alpha)
    (rect cx (+ cy gap) 1 8 color alpha)
    (rect cx (- cy gap 8) 1 8 color alpha)
    (when (plusp (game-hit-time game))
      ;; Hit marker; a weak-point hit draws a larger gold one.
      (let* ((crit (plusp (game-crit-time game)))
             (k (if crit (min 1.0 (/ (game-crit-time game) 0.12)) (/ (game-hit-time game) 0.12)))
             (c (if crit +amber+ +white+))
             (far (if crit 17 12)) (size (if crit 3 2)))
        (loop for i from 6 to far
              do (rect (+ cx i) (+ cy i) size size c k)
                 (rect (- cx i 1) (+ cy i) size size c k)
                 (rect (+ cx i) (- cy i 1) size size c k)
                 (rect (- cx i 1) (- cy i 1) size size c k))))
    (when (plusp (game-kill-time game))
      ;; Kill confirmation: a red X that flies outward and fades.
      (let* ((k (/ (game-kill-time game) 0.4))
             (near (round (+ 10 (* 14 (- 1.0 k))))) (far (+ near 10)))
        (loop for i from near to far
              do (rect (+ cx i) (+ cy i) 3 3 +red+ k)
                 (rect (- cx i 2) (+ cy i) 3 3 +red+ k)
                 (rect (+ cx i) (- cy i 2) 3 3 +red+ k)
                 (rect (- cx i 2) (- cy i 2) 3 3 +red+ k))))))

(defun draw-direction-marker (game source-x source-z color alpha &optional (radius 90))
  "A chevron on a ring around the crosshair pointing toward a world position."
  (let* ((dx (- source-x (game-x game))) (dz (- source-z (game-z game)))
         (yaw (game-yaw game))
         (right (+ (* dx (cos yaw)) (* dz (sin yaw))))
         (forward (+ (* dx (sin yaw)) (* dz (- (cos yaw)))))
         (angle (atan right forward))
         (cx (floor *hud-width* 2)) (cy (floor *hud-height* 2)))
    (dotimes (i 5)
      (let* ((a (+ angle (* 0.06 (- i 2))))
             (r (- radius (* 3 (abs (- i 2)))))
             (x (+ cx (* r (sin a)))) (y (- cy (* r (cos a)))))
        (rect (- x 3) (- y 3) 6 6 color (* alpha (- 1.0 (* 0.15 (abs (- i 2))))))))))

(defun draw-threat-cues (game)
  ;; Pair essential warnings with an accessible visual cue.
  (let ((left (remove-if (lambda (machine) (or (not (plusp (machine-health machine)))
                                                (eq (machine-kind machine) :eel)))
                         (game-machines game))))
    (when (and (game-gate-open game) left (<= (length left) 2))
      ;; Point the way to the last machines holding the hatch.
      (dolist (machine left)
        (when (machine-active-p game machine)
          (draw-direction-marker game (machine-x machine) (machine-z machine) +teal+
                                 (+ 0.35 (* 0.2 (sin (* 3 (game-time game))))) 120)))))
  (dolist (machine (game-machines game))
    (when (and (machine-active-p game machine) (game-gate-open game))
      (let ((distance (sqrt (+ (expt (- (machine-x machine) (game-x game)) 2)
                               (expt (- (machine-z machine) (game-z game)) 2)))))
        (cond ((or (machine-charging machine) (eq (machine-mode machine) :windup))
               (draw-direction-marker game (machine-x machine) (machine-z machine) +red+ 0.95 70))
              ((and (member (machine-kind machine) '(:crawler :skitter)) (< distance 8.0))
               (draw-direction-marker game (machine-x machine) (machine-z machine) +amber+
                                      (* 0.8 (- 1.0 (/ distance 8.0))) 80))))))
  (when (> (game-damage-time game) 0.0)
    (draw-direction-marker game (game-damage-x game) (game-damage-z game) +red+
                           (min 1.0 (game-damage-time game)) 110)))

(defparameter +water-blue+ '(.36 .72 .98))

(defun flood-critical-p (game)
  "Should the runner be told to run the pumps now?"
  (and (> (game-flood game) 0.9) (not (plusp (game-pumping game))) (game-gate-open game)
       (zerop (game-pump-cooldown game)) (eq (game-status game) :playing)
       (not (eq (game-finale-phase game) :purge))))

(defun draw-flood (game scale)
  "Water gauge above the integrity panel: depth, what it is doing, and how close
it is to the runner's head."
  (let* ((flood (game-flood game))
         (k (min 1.0 (/ flood 1.4)))
         (x 24) (bottom (- *hud-height* 24 (* 17 scale) 18))
         (w (+ (text-width "WATER 0.0M" scale) (text-width "DROWNING" scale) (* 6 scale)))
         (pumping (plusp (game-pumping game)))
         (under (head-under-p game))
         (critical (> flood 0.9))
         (state (cond (under "DROWNING") (pumping "PUMPING") ((plusp (game-surge-rise game)) "SURGE")
                      (t "RISING")))
         (color (cond (pumping +teal+) ((or critical under) +red+) (t +water-blue+)))
         (pulse (if (and (or critical under) (not pumping))
                    (+ 0.55 (* 0.45 (sin (* 9 (game-time game))))) 1.0)))
    (panel (- x 10) (- bottom (* 13 scale)) (+ w 20) (+ (* 13 scale) 6))
    (text x (- bottom (* 11 scale)) scale (format nil "WATER ~,1FM" flood) +dim+ 0.9)
    (text (- (+ x w) (text-width state scale)) (- bottom (* 11 scale)) scale state color pulse)
    (let ((bar-h (max 2 (* 2 scale))) (top (- bottom (* 3 scale))))
      (rect x top w bar-h '(.12 .16 .18) 0.8)
      (rect x top (round (* w k)) bar-h color (* 0.95 pulse))
      ;; Marks at the waist and at the chin.
      (rect (+ x (round (* w (/ 0.7 1.4)))) (- top scale) 1 (+ bar-h (* 2 scale)) +dim+ 0.8)
      (rect (+ x w -1) (- top scale) 2 (+ bar-h (* 2 scale)) +red+ 0.8))))

(defun draw-underwater (game)
  (when (head-under-p game)
    (let ((k (min 1.0 (* 3 (game-drowning game)))))
      (rect 0 0 *hud-width* *hud-height* '(.03 .16 .18) (* 0.72 k))
      (centered-text (floor *hud-height* 3) (* 2 (hud-scale)) "DROWNING" +red+
                     (* k (+ 0.5 (* 0.5 (sin (* 7 (game-time game))))))))))

(defun draw-health (game scale)
  (let* ((health (max 0 (game-health game)))
         (x 24) (bottom (- *hud-height* 24))
         (segments 10) (seg-w (* 7 scale)) (seg-h (* 4 scale)) (gap scale)
         (low (< health 35))
         (color (if low +red+ +teal+))
         (pulse (if low (+ 0.6 (* 0.4 (sin (* 8 (game-time game))))) 1.0))
         (w (+ (* segments (+ seg-w gap)) (* 16 scale))))
    (panel (- x 10) (- bottom (* 17 scale)) (+ w 20) (+ (* 17 scale) 10))
    (text x (- bottom (* 15 scale)) scale "INTEGRITY" +dim+ 0.9)
    (text (+ x (* (+ seg-w gap) segments) (* 2 scale)) (- bottom (* 6 scale) 2)
          (* 1 scale) (format nil "~3D" health) color pulse)
    (dotimes (i segments)
      (let ((fill (max 0.0 (min 1.0 (- (/ health 10.0) i)))))
        (rect (+ x (* i (+ seg-w gap))) (- bottom seg-h) seg-w seg-h '(.12 .16 .18) 0.8)
        (when (plusp fill)
          (rect (+ x (* i (+ seg-w gap))) (- bottom seg-h) (round (* seg-w fill)) seg-h color pulse))))))

(defun draw-ammo (game scale)
  (let* ((weapon (game-weapon game))
         (rounds (loaded-rounds game))
         (size (magazine-size weapon game))
         (big (* 2 scale))
         (count (format nil "~2,'0D" rounds))
         (label (weapon-label weapon))
         (right (- *hud-width* 24)) (bottom (- *hud-height* 24))
         ;; The sidearm never runs dry, so it has no reserve column.
         (reserve (unless (eq weapon :sidearm) (reserve-rounds game weapon)))
         (reserve-text (cond ((null reserve) nil) ((zerop reserve) "EMPTY") (t (format nil "~D" reserve))))
         (column (if reserve (+ (* 6 scale) (max (text-width "RESERVE" scale) (text-width reserve-text scale))) 0))
         (pip (+ scale 1))
         (w (max (+ (text-width count big) column) (text-width label scale) (* size (+ pip 2))))
         (empty (zerop rounds))
         ;; Rows from the bottom up: magazine pips, round count, weapon name.
         (pips-top (- bottom (* 2 pip)))
         (count-top (- pips-top (* 16 scale)))
         (label-top (- count-top (* 10 scale))))
    (panel (- right w 10) (- label-top 8) (+ w 20) (+ (- bottom label-top) 10))
    (text (- right (text-width label scale)) label-top scale label +dim+ 0.9)
    (text (- right w) count-top big count (if empty +red+ +white+))
    (when reserve
      ;; A separate, labelled reserve column beside the magazine count.
      (let ((x (- right (- column (* 6 scale)))))
        (rect (- x (* 3 scale)) count-top 1 (* 14 scale) +dim+ 0.5)
        (text x count-top scale "RESERVE" +dim+ 0.8)
        (text x (+ count-top (* 8 scale)) scale reserve-text (if (zerop reserve) +red+ +white+))))
    ;; One pip per round in the magazine.
    (dotimes (i size)
      (rect (- right (* (1+ i) (+ pip 2)) -2) pips-top pip (* 2 pip)
            (if (< i rounds) +amber+ '(.2 .24 .26)) 0.9))
    (when (plusp (game-reload-time game))
      (let* ((k (- 1.0 (/ (game-reload-time game) (reload-duration weapon game))))
             (bw (* 60 scale)) (x (floor (- *hud-width* bw) 2)) (top (+ (floor *hud-height* 2) (* 22 scale))))
        (centered-text (- top (* 10 scale)) scale "RELOADING" +amber+ 0.9)
        (rect x top bw (max 2 (floor scale 1)) '(.15 .18 .2) 0.8)
        (rect x top (round (* bw k)) (max 2 (floor scale 1)) +amber+ 0.95)))
    (when (and empty (zerop (game-reload-time game)))
      (centered-text (+ (floor *hud-height* 2) (* 14 scale)) scale
                     (if (and reserve (zerop reserve)) "NO RESERVE  -  PRESS 1" "R  RELOAD") +red+
                     (+ 0.55 (* 0.45 (sin (* 10 (game-time game)))))))))

(defun draw-objective (game scale)
  (let* ((sector (current-sector game))
         (header (format nil "SECTOR ~D/~D  ~A" (1+ (game-sector-index game))
                         (sector-count game) (sector-label sector)))
         (objective (objective-text game))
         (w (max (text-width header scale) (text-width objective scale)))
         (x 24) (top 22))
    (panel (- x 10) (- top 8) (+ w 22) (+ (* 20 scale) 10))
    (rect (- x 10) (- top 8) (max 3 scale) (+ (* 20 scale) 10) +teal+)
    (text (+ x 2) top scale header +dim+ 0.9)
    (text (+ x 2) (+ top (* 10 scale)) scale objective +white+)
    (when (eq (game-finale-phase game) :purge)
      (let ((k (max 0.0 (game-purge-time game))))
        (rect (+ x 2) (+ top (* 18 scale)) (round (* w (/ k 6.0))) (max 2 (floor scale 2)) +amber+)))))

(defun draw-prompt (game scale top)
  "Draw the control prompt at TOP; returns the top of the space below it."
  (multiple-value-bind (prompt usable) (prompt-text game)
    (if (null prompt)
        top
        (let* ((key-w (* 9 scale))
               (w (+ (text-width prompt scale) (if usable (+ key-w (* 3 scale)) 0)))
               (x (floor (- *hud-width* w) 2)))
          (panel (- x 12) (- top 8) (+ w 24) (+ (* 7 scale) 16) 0.75)
          (when usable
            (rect x (- top 3) key-w (+ (* 7 scale) 6) +amber+ 0.95)
            (text (+ x (* 2 scale)) top scale "E" '(.05 .05 .05) 1.0 nil)
            (incf x (+ key-w (* 3 scale))))
          (text x top scale prompt (if usable +white+ +amber+))
          (+ top (* 7 scale) 16)))))

(defun upper-messages (game scale)
  "The lines for the band above the crosshair, most urgent first. Warnings
replace the sector title and notices, so only one message shows at a time."
  (let* ((blink (+ 0.55 (* 0.45 (sin (* 12 (game-time game))))))
         (pulse (+ 0.55 (* 0.45 (sin (* 9 (game-time game))))))
         (warnings (append (when (wave-incoming-p game)
                             (list (list (* 2 scale) "WAVE INCOMING  -  TAKE COVER" +water-blue+ blink 1.0)))
                           (when (flood-critical-p game)
                             (list (list scale "FLOOD CRITICAL  -  RUN THE PUMPS" +red+ pulse 1.0)))))
         (sector-intro (- 4.0 (game-sector-time game)))
         (notice (when (plusp (game-notice-time game))
                   (list scale (game-notice game) +amber+ (min 1.0 (game-notice-time game))))))
    (cond (warnings)
          ((and (plusp sector-intro) (eq (game-status game) :playing))
           (let ((alpha (min 1.0 sector-intro (* 2 (game-sector-time game)))))
             (list* (list scale (format nil "SECTOR ~D" (1+ (game-sector-index game))) +teal+ alpha)
                    (list (* 2 scale) (sector-label (current-sector game)) +white+ alpha)
                    (when notice (list notice)))))
          (notice (list notice))
          ((plusp (game-checkpoint-message-time game))
           (list (list scale "CHECKPOINT SAVED" +teal+ (min 1.0 (game-checkpoint-message-time game))))))))

(defun draw-notices (game scale)
  (message-stack (floor *hud-height* 5) (upper-messages game scale))
  (when (wave-incoming-p game)
    ;; Point toward the side the wave breaks from.
    (draw-direction-marker game (+ (game-x game) (* -100.0 (game-wave-dir game))) (game-z game)
                           +water-blue+ (+ 0.55 (* 0.45 (sin (* 12 (game-time game))))) 95)))

(defun draw-lower-messages (game scale)
  "The prompt, pickups and crew log below the crosshair, stacked so they never overlap."
  (let ((top (+ (floor *hud-height* 2) (* 30 scale))))
    (when (eq (game-status game) :playing)
      (setf top (draw-prompt game scale top)))
    (when (plusp (game-pickup-time game))
      (setf top (message-stack (+ top (* 3 scale))
                               (list (list scale (game-pickup-text game) +teal+
                                           (min 1.0 (* 2 (game-pickup-time game))))))))
    (when (eq (game-status game) :playing)
      (draw-terminal-log game scale (+ top (* 3 scale))))))

(defun draw-terminal-log (game scale top)
  (let ((log (terminal-log game)))
    (when log
      (let* ((w (+ (reduce #'max log :key (lambda (line) (text-width line scale))) (* 12 scale)))
             (x (floor (- *hud-width* w) 2)))
        (panel x top w (+ (* (1+ (length log)) 10 scale) (* 8 scale)) 0.8)
        (text (+ x (* 6 scale)) (+ top (* 4 scale)) scale "CREW LOG" +teal+ 0.95)
        (loop for line in log for i from 1
              do (text (+ x (* 6 scale)) (+ top (* 4 scale) (* i 10 scale)) scale line +white+ 0.9))))))

(defun draw-boss-bar (game scale)
  "The rig's three coolant cores across the top of the screen."
  (let ((rig (find :rig (game-machines game) :key #'machine-kind)))
    (when (and rig (plusp (machine-health rig)) (game-gate-open game))
      (let* ((w (* 6 scale 30)) (x (floor (- *hud-width* w) 2)) (top (* 34 scale))
             (seg (floor (- w (* 4 scale)) 3)))
        (panel (- x 8) (- top 6) (+ w 16) (* 18 scale) 0.7)
        (centered-text top scale "MAINTENANCE RIG  -  COOLANT CORES" +red+ 0.95)
        (loop for health in (machine-cores rig) for i from 0
              for bx = (+ x (* i (+ seg (* 2 scale))))
              do (rect bx (+ top (* 10 scale)) seg (* 3 scale) '(.15 .1 .1) 0.9)
                 (rect bx (+ top (* 10 scale)) (round (* seg (/ health 6.0))) (* 3 scale) +amber+ 0.95))))))

(defun draw-game-hud (game)
  (let ((scale (hud-scale)))
    (draw-underwater game)
    (when (eq (game-status game) :playing)
      (draw-crosshair game)
      (draw-threat-cues game)
      (draw-boss-bar game scale))
    (draw-lower-messages game scale)
    (draw-objective game scale)
    (draw-flood game scale)
    (draw-health game scale)
    (draw-ammo game scale)
    (draw-notices game scale)))

(defun hud-check-pixel ()
  "A pixel inside the objective accent bar, in native (bottom-left) coordinates."
  (values (+ 14 1) (- *hud-height* 22)))

;;; ---------------------------------------------------------------- screens

(defun draw-logo (top alpha time)
  (let* ((scale (max 4 (floor (* *hud-width* 0.6) (* 6 9))))
         (title "LOW WATER")
         (x (floor (- *hud-width* (text-width title scale)) 2)))
    (glow-text x top scale title '(.86 .95 1.0) alpha)
    ;; A waterline cuts across the lower half of the letters. The water's bed
    ;; stays at the foot of the letters; only its surface rises and falls.
    (let* ((line-top (+ top (* 5 scale) (round (* scale 0.5 (sin (* time 0.8))))))
           (bed (+ top (* 7 scale))))
      (lw-hud-gradient (float (- x (* 2 scale)) 1.0) (float (- *hud-height* bed) 1.0)
                       (float (+ (text-width title scale) (* 4 scale)) 1.0) (float (- bed line-top) 1.0)
                       .05 .35 .40 (float (* .55 alpha) 1.0) .25 .95 .85 (float (* .0 alpha) 1.0))
      (rect (- x (* 2 scale)) line-top (+ (text-width title scale) (* 4 scale)) (max 1 (floor scale 4))
            +teal+ (* 0.8 alpha)))
    (+ top (* 7 scale))))

(defun draw-title-screen (time fade-in)
  (let* ((scale (hud-scale))
         (alpha (min 1.0 fade-in))
         (top (floor *hud-height* 5)))
    (let ((h (float *hud-height* 1.0)) (w (float *hud-width* 1.0)))
      (lw-hud-gradient 0.0 (* 0.55 h) w (* 0.45 h) 0.0 0.0 0.0 0.0 0.0 0.01 0.02 0.78)
      (lw-hud-gradient 0.0 0.0 w (* 0.5 h) 0.0 0.01 0.02 0.8 0.0 0.0 0.0 0.0))
    (let ((bottom (draw-logo top alpha time)))
      (centered-text (+ bottom (* 6 scale)) scale "THE BARRIER IS FAILING.  THE CHANNEL MUST OPEN."
                     +dim+ alpha)
      (let ((blink (+ 0.55 (* 0.45 (sin (* time 3.2))))))
        (centered-text (+ bottom (* 26 scale)) (* 2 scale) "PRESS ENTER" +amber+ (* alpha blink))
        (centered-text (+ bottom (* 46 scale)) scale "OR CLICK TO BEGIN" +dim+ (* alpha 0.8))))
    ;; Controls card.
    (let* ((lines '(("MOUSE" "LOOK")        ("WASD" "MOVE")
                    ("LMB" "FIRE")          ("RMB" "AIM")
                    ("SHIFT" "SPRINT")      ("CTRL" "CROUCH")
                    ("SPACE" "JUMP")        ("E" "USE")
                    ("R" "RELOAD")          ("1 - 4" "WEAPONS")
                    ("ESC" "PAUSE")         ("F11" "FULLSCREEN")))
           (col-w (* 6 scale 20)) (rows (ceiling (length lines) 2))
           (w (* 2 col-w)) (h (* rows 10 scale))
           (x (floor (- *hud-width* w) 2))
           (card-top (- *hud-height* h (* 30 scale))))
      (panel (- x 16) (- card-top 12) (+ w 32) (+ h 18) (* 0.6 alpha))
      (loop for (key action) in lines for i from 0
            for cx = (+ x (* (mod i 2) col-w)) for cy = (+ card-top (* (floor i 2) 10 scale))
            do (text cx cy scale key +amber+ alpha)
               (text (+ cx (* 6 scale 7)) cy scale action +white+ (* 0.85 alpha))))
    (centered-text (- *hud-height* (* 12 scale)) scale
                   "A FREE SOFTWARE GAME IN COMMON LISP  --  HTTPS://GITHUB.COM/ATGREEN/LOW-WATER" +dim+ (* 0.7 alpha))
    (let ((version (string-upcase (format nil "V~A" *version*))))
      (text (- *hud-width* (text-width version scale) (* 6 scale)) (* 6 scale) scale
            version +dim+ (* 0.6 alpha)))))

;;; ------------------------------------------------------------ campaign screens

(defun dim-backdrop (alpha)
  (let ((h (float *hud-height* 1.0)) (w (float *hud-width* 1.0)))
    (lw-hud-gradient 0.0 0.0 w h 0.0 0.01 0.02 (* 0.78 alpha) 0.0 0.0 0.0 (* 0.9 alpha))))

(defparameter +menu-rows+ (+ 3 (length *missions*))
  "Mission rows, then the difficulty, music volume and effects volume rows.")

(defun volume-label (name level)
  "NAME and a ten-step bar for LEVEL, such as MUSIC   < ######---- >."
  (format nil "~13A< ~A~A >" name (make-string level :initial-element #\#)
          (make-string (- 10 level) :initial-element #\-)))

(defun draw-mission-select (progress cursor time fade-in &optional banner (banner-alpha 0.0))
  (let* ((scale (hud-scale)) (alpha (min 1.0 (* 2 fade-in)))
         (w (* 6 scale 52)) (x (floor (- *hud-width* w) 2))
         ;; Vertical rhythm, in glyph pixels (a line of text is 7 tall).
         (mission-h (* 26 scale)) (mission-pitch (* 32 scale))
         (setting-h (* 13 scale)) (setting-pitch (* 17 scale))
         (missions (length *missions*))
         (height (+ (* 21 scale) (* 6 scale) (* 7 scale) (* 16 scale)
                    (- (* missions mission-pitch) (* 6 scale))
                    (* 14 scale)
                    (- (* 3 setting-pitch) (* 4 scale))))
         ;; Centred in the space above the key hints.
         (top (max (* 8 scale) (floor (- *hud-height* (* 24 scale) height) 2)))
         (list-top (+ top (* 50 scale)))
         (settings-top (+ list-top (- (* missions mission-pitch) (* 6 scale)) (* 14 scale))))
    (dim-backdrop alpha)
    (centered-text top (* 3 scale) "CAMPAIGN" +white+ alpha)
    (centered-text (+ top (* 27 scale)) scale "THE LAST SHIFT AT THE BARRIER" +dim+ alpha)
    (flet ((row-panel (y h selected)
             (panel (- x (* 4 scale)) y (+ w (* 8 scale)) h (* (if selected 0.85 0.55) alpha))
             (when selected (rect (- x (* 4 scale)) y (max 2 scale) h +amber+ alpha))))
      (loop for mission across *missions* for i from 0
            for y = (+ list-top (* i mission-pitch))
            for ty = (+ y (* 4 scale))
            for open = (mission-unlocked-p progress i)
            for best = (nth i (progress-best progress))
            do (row-panel y mission-h (= i cursor))
               (text x ty scale (mission-code mission) (if open +amber+ +dim+) alpha)
               (text (+ x (* 6 scale 4)) ty scale (mission-name mission)
                     (if open +white+ +dim+) (* alpha (if open 1.0 0.6)))
               (let ((status (cond ((not (mission-playable-p i)) "IN PREPARATION")
                                   ((not open) "LOCKED")
                                   (best (format nil "BEST ~A" (format-time best)))
                                   (t "NEW"))))
                 (text (- (+ x w) (text-width status scale)) ty scale status
                       (cond (best +teal+) (open +amber+) (t +dim+)) alpha))
               (text (+ x (* 6 scale 4)) (+ ty (* 11 scale)) scale
                     (mission-goal mission) +dim+ (* alpha (if open 0.8 0.4))))
      ;; Difficulty, then the music and effects volumes.
      (loop for (label hint) in (list (list (format nil "DIFFICULTY   < ~A >"
                                                    (difficulty-label (progress-difficulty progress)))
                                              "ENTER TO CHANGE")
                                        (list (volume-label "MUSIC" (progress-music-volume progress))
                                              "LEFT / RIGHT")
                                        (list (volume-label "EFFECTS" (progress-effects-volume progress))
                                              "LEFT / RIGHT"))
            for i from 0
            for y = (+ settings-top (* i setting-pitch))
            for ty = (+ y (* 3 scale))
            for selected = (= cursor (+ missions i))
            do (row-panel y setting-h selected)
               (text x ty scale label (if selected +white+ +dim+) alpha)
               (text (- (+ x w) (text-width hint scale)) ty scale hint +dim+ (* 0.7 alpha))))
    (when (and banner (plusp banner-alpha))
      (centered-text (- *hud-height* (* 34 scale)) (* 2 scale) banner +teal+ banner-alpha))
    (centered-text (- *hud-height* (* 16 scale)) scale
                   "UP / DOWN  SELECT     ENTER  CONFIRM     ESC  BACK" +dim+
                   (* alpha (+ 0.7 (* 0.3 (sin (* 3 time))))))))

(defun draw-briefing (index difficulty time-in)
  (let* ((scale (hud-scale)) (mission (aref *missions* index))
         (alpha (min 1.0 (* 2 time-in)))
         (w (* 6 scale 72)) (x (floor (- *hud-width* w) 2))
         (top (floor *hud-height* 6)))
    (dim-backdrop alpha)
    (text x top scale (format nil "MISSION ~D OF ~D" (1+ index) (length *missions*)) +teal+ alpha)
    (glow-text x (+ top (* 10 scale)) (* 3 scale) (mission-name mission) +white+ alpha)
    (text x (+ top (* 34 scale)) scale (format nil "OBJECTIVE  -  ~A" (mission-goal mission)) +amber+ alpha)
    (rect x (+ top (* 44 scale)) w 1 +dim+ (* 0.6 alpha))
    ;; Briefing types out line by line.
    (let ((shown (* 40 (max 0.0 (- time-in 0.4)))))
      (loop for line in (mission-briefing mission) for i from 0
            for start = (reduce #'+ (subseq (mission-briefing mission) 0 i) :key #'length)
            for visible = (max 0 (min (length line) (floor (- shown start))))
            when (plusp visible)
              do (text x (+ top (* 52 scale) (* i 11 scale)) scale (subseq line 0 visible) +white+
                       (* 0.92 alpha))))
    (text x (- *hud-height* (* 50 scale)) scale
          (format nil "DIFFICULTY  ~A" (difficulty-label difficulty)) +dim+ alpha)
    (centered-text (- *hud-height* (* 34 scale)) (* 2 scale) "PRESS ENTER TO DEPLOY" +amber+
                   (* alpha (+ 0.55 (* 0.45 (sin (* time-in 3.2))))))
    (centered-text (- *hud-height* (* 10 scale)) scale "ESC  BACK TO CAMPAIGN" +dim+ (* 0.7 alpha))))

(defparameter *credits*
  '((:title "THE BARRIER HOLDS")
    (:line "THE CORE IS DARK.  ONE BY ONE THE MACHINES STAND STILL.")
    (:line "THE CHANNEL DRAINS, THE LOCKS SETTLE, THE STORM BLOWS ITSELF OUT.")
    (:line "BY MORNING THE CITY BEHIND THE BARRIER IS DRY.")
    (:line "NOBODY THERE WILL EVER KNOW YOUR NAME.  THAT WAS THE JOB.")
    (:gap)
    (:title "LOW WATER")
    (:line "A FREE SOFTWARE GAME IN COMMON LISP")
    (:line "HTTPS://GITHUB.COM/ATGREEN/LOW-WATER")
    (:gap)
    (:head "RUNS ON")
    #+egcl (:line "EGCL, SDL 3 AND OPENGL")
    #-egcl (:line "SBCL, SDL 3 AND OPENGL")
    #+egcl (:line "EGCL-FFI AND EGCL-THREAD")
    #-egcl (:line "CFFI, CL-OPENGL AND OTHER OPEN SOURCE LISP LIBRARIES")
    (:head "SCORE")
    (:line "COMPOSED IN GLOOPY")
    (:line "WITH THE VERSILIAN COMMUNITY SAMPLE LIBRARY (CC0)")
    (:head "BUILT WITH")
    (:line "CLAUDE CODE")
    (:gap)
    (:title "THANK YOU FOR PLAYING")))

(defun draw-credits (time-in)
  "The ending: an epilogue and credits rolling up over the title scene."
  (let* ((scale (hud-scale)) (alpha (min 1.0 time-in))
         (y (- *hud-height* (* time-in 24 scale))))
    (dim-backdrop alpha)
    (dolist (entry *credits*)
      (destructuring-bind (kind &optional text) entry
        (let ((size (case kind (:title (* 3 scale)) (t scale)))
              (step (case kind (:title (* 30 scale)) (:head (* 16 scale)) (:gap (* 24 scale)) (t (* 12 scale)))))
          (when (and text (< (- (* 30 scale)) y *hud-height*))
            (centered-text y size text
                           (case kind (:title +white+) (:head +teal+) (t +dim+))
                           (* alpha (min 1.0 (/ (max 0.0 (- *hud-height* y)) (* 40 scale))))))
          (incf y step))))
    (centered-text (- *hud-height* (* 12 scale)) scale "ENTER  CONTINUE" +amber+
                   (* alpha (+ 0.5 (* 0.5 (sin (* 3 time-in))))))))

(defun draw-pause-screen (progress row)
  "The pause menu, with the music and effects volumes (ROW 0 or 1 selected)."
  (let ((scale (hud-scale)) (top (floor *hud-height* 3)))
    (rect 0 0 *hud-width* *hud-height* '(0 0 0) 0.55)
    (centered-text top (* 3 scale) "PAUSED" +white+)
    (loop for (key action) in '(("ESC" "RESUME") ("BACKSPACE" "RESTART MISSION") ("Q" "QUIT TO TITLE"))
          for i from 0
          for line = (format nil "~A  ~A" key action)
          do (centered-text (+ top (* 34 scale) (* i 12 scale)) scale line
                            (if (zerop i) +amber+ +white+)))
    (loop for (name level) in (list (list "MUSIC" (progress-music-volume progress))
                                    (list "EFFECTS" (progress-effects-volume progress)))
          for i from 0
          do (centered-text (+ top (* 80 scale) (* i 12 scale)) scale (volume-label name level)
                            (if (= i row) +white+ +dim+)))
    (centered-text (+ top (* 108 scale)) scale "UP / DOWN  SELECT     LEFT / RIGHT  VOLUME" +dim+)))

(defun draw-lost-screen (game time-in)
  (let* ((scale (hud-scale)) (alpha (min 1.0 (* 1.5 time-in))))
    (rect 0 0 *hud-width* *hud-height* '(.12 0 0) (* 0.35 alpha))
    (let ((top (floor *hud-height* 3)))
      (glow-text (floor (- *hud-width* (text-width "SIGNAL LOST" (* 4 scale))) 2) top (* 4 scale)
                 "SIGNAL LOST" +red+ alpha)
      (when (eq (game-loss-cause game) :drowned)
        (centered-text (+ top (* 28 scale)) scale "THE GALLERY FLOODED" +water-blue+ alpha))
      (centered-text (+ top (* 40 scale)) scale
                     (if (game-checkpoint game) "R  RETRY FROM CHECKPOINT" "R  RESTART") +white+
                     (* alpha (+ 0.6 (* 0.4 (sin (* 4 time-in))))))
      (centered-text (+ top (* 52 scale)) scale "Q  QUIT TO TITLE" +dim+ alpha))))

(defun format-time (seconds)
  (multiple-value-bind (minutes secs) (floor (round seconds) 60)
    (format nil "~D:~2,'0D" minutes secs)))

(defun run-rank (seconds deaths accuracy)
  (cond ((and (zerop deaths) (< seconds 600) (> accuracy 0.6)) "S  FLOODMASTER")
        ((and (<= deaths 1) (> accuracy 0.45)) "A  SEAWALL")
        ((<= deaths 3) "B  RUNNER")
        (t "C  SURVIVOR")))

(defun draw-results-screen (time-in seconds deaths kills shots hits &key (mission 0) best record (caches 0))
  (let* ((scale (hud-scale))
         (alpha (min 1.0 (* 0.8 time-in)))
         (accuracy (if (plusp shots) (/ hits shots) 0.0))
         (top (floor *hud-height* 6)))
    (rect 0 0 *hud-width* *hud-height* '(0 .02 .03) (* 0.6 alpha))
    (let ((m (aref *missions* mission)))
      (centered-text top scale (format nil "~A  -  MISSION COMPLETE" (mission-name m)) +teal+ alpha)
      (glow-text (floor (- *hud-width* (text-width (mission-outcome m) (* 4 scale))) 2) (+ top (* 12 scale))
                 (* 4 scale) (mission-outcome m) +white+ alpha))
    (let* ((rows (list (list "TIME" (if record (format nil "~A  NEW BEST" (format-time seconds))
                                        (format-time seconds)))
                       (list "BEST" (if best (format-time best) "--"))
                       (list "SALVAGE CACHES" (let ((total (mission-cache-count (aref *missions* mission))))
                                                (if (and (plusp total) (>= caches total))
                                                    (format nil "~D/~D  ~A" caches total
                                                            (mission-upgrade-label (aref *missions* mission)))
                                                    (format nil "~D/~D" caches total))))
                       (list "MACHINES DESTROYED" (format nil "~D" kills))
                       (list "ACCURACY" (format nil "~D%" (round (* 100 accuracy))))
                       (list "SIGNAL LOSSES" (format nil "~D" deaths))
                       (list "RATING" (run-rank seconds deaths accuracy))))
           (w (* 6 scale 34)) (x (floor (- *hud-width* w) 2))
           (row-top (+ top (* 56 scale))))
      (panel (- x 20) (- row-top 14) (+ w 40) (+ (* (length rows) 12 scale) 20) (* 0.7 alpha))
      (loop for (label value) in rows for i from 0
            for y = (+ row-top (* i 12 scale))
            for shown = (min 1.0 (max 0.0 (- (* 2 time-in) 1.0 (* 0.4 i))))
            do (text x y scale label +dim+ (* alpha shown))
               (text (- (+ x w) (text-width value scale)) y scale value
                     (if (= i 6) +amber+ +white+) (* alpha shown)))
      (centered-text (+ row-top (* (length rows) 12 scale) (* 22 scale)) scale
                     (if (mission-playable-p (1+ mission)) "ENTER  NEXT MISSION" "ENTER  CONTINUE") +amber+
                     (* alpha (+ 0.6 (* 0.4 (sin (* 3 time-in))))))
      (centered-text (- *hud-height* (* 14 scale)) scale
                     (mission-epilogue (aref *missions* mission)) +dim+
                     (* alpha 0.8)))))
