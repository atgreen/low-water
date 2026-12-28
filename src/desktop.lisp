;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(in-package #:low-water)

(defun input-axis (input positive negative)
  (- (if (logbitp positive input) 1 0) (if (logbitp negative input) 1 0)))

(defconstant +frame-ns+ 16666667)
(defconstant +timing-warmup+ 60)
(defconstant +timing-capacity+ 3600)

(defstruct frame-sample
  (frame 0) (intensity 0) (total 0) (update 0) (audio 0)
  (draw 0) (swap 0) (pacing 0) (gc-cpu 0) (collections 0) (window-events 0))

(defun milliseconds (nanoseconds)
  (/ nanoseconds 1000000d0))

(defun pace-frame (start presented)
  (let ((delay (- +frame-ns+ (- presented start))))
    (when (plusp delay) (lw-delay-ns delay))))

(defun window-event-names (mask)
  (loop for name across #("focus lost" "focus gained" "minimized" "restored"
                          "occluded" "exposed" "resized" "display changed")
        for bit from 0
        when (logbitp bit mask) collect name))

(defun report-nearby-window-events (frame samples)
  ;; SDL can deliver events from a stalled swap on the next poll.
  (loop for adjacent from (1- frame) to (1+ frame)
        for sample = (find adjacent samples :key #'frame-sample-frame)
        for events = (and sample (window-event-names (frame-sample-window-events sample)))
        when events do (format t "  SDL window events on frame ~D: ~{~A~^, ~}~%" adjacent events)))

(defun print-frame-times (samples count vsync)
  (format t "Pacing: ~A.~%~D post-warm-up frames (latest ~D retained). Times in ms.~%"
          (if vsync "VSync" "60 Hz software deadline")
          count (min count +timing-capacity+))
  (when (plusp count)
    (let* ((retained (subseq samples 0 (min count +timing-capacity+)))
           (p95 (1- (ceiling (* 95 (length retained)) 100))))
      (format t "~16A ~8A ~8A ~8A~%" "Stage" "Median" "p95" "Max")
      (loop for (label reader) in
            (list (list "Frame" #'frame-sample-total)
                  (list "Update and input" #'frame-sample-update)
                  (list "Audio" #'frame-sample-audio)
                  (list "Submit drawing" #'frame-sample-draw)
                  (list "Buffer swap" #'frame-sample-swap)
                  (list "Pacing delay" #'frame-sample-pacing)
                  (list "GC CPU" #'frame-sample-gc-cpu))
            for times = (sort (map 'vector reader retained) #'<)
            do (format t "~16A ~8,2F ~8,2F ~8,2F~%" label
                       (milliseconds (aref times (floor (length times) 2)))
                       (milliseconds (aref times p95))
                       (milliseconds (aref times (1- (length times))))))
      (format t "Frames more than 1 ms over the 60 Hz budget in retained sample: ~D/~D~%"
              (count-if (lambda (sample) (> (frame-sample-total sample) (+ +frame-ns+ 1000000)))
                        retained)
              (length retained))
      (format t "GC in retained sample: ~D collections across ~D frames, ~,2F ms CPU total.~%"
              (reduce #'+ retained :key #'frame-sample-collections)
              (count-if #'plusp retained :key #'frame-sample-collections)
              (milliseconds (reduce #'+ retained :key #'frame-sample-gc-cpu)))
      (let ((slowest (sort retained #'> :key #'frame-sample-total)))
        (dotimes (index (min 3 (length slowest)))
          (let ((sample (aref slowest index)))
            (format t "~&Frame ~D (~A), ~,2F ms [update ~,2F, audio ~,2F, draw ~,2F, swap ~,2F, pacing ~,2F, GC ~D / ~,2F CPU]~%"
                    (frame-sample-frame sample)
                    (aref #("exploration" "tension" "combat") (frame-sample-intensity sample))
                    (milliseconds (frame-sample-total sample))
                    (milliseconds (frame-sample-update sample))
                    (milliseconds (frame-sample-audio sample))
                    (milliseconds (frame-sample-draw sample))
                    (milliseconds (frame-sample-swap sample))
                    (milliseconds (frame-sample-pacing sample))
                    (frame-sample-collections sample)
                    (milliseconds (frame-sample-gc-cpu sample)))
            (report-nearby-window-events (frame-sample-frame sample) retained)))))))

(defun advance-smoke-encounter (game frame)
  ;; Exercise the same gameplay entry point as live input.
  (let ((target (when (<= 135 frame 217)
                  (find-if (lambda (machine) (machine-active-p game machine))
                           (game-machines game)))))
    (multiple-value-bind (yaw-delta pitch-delta)
        (if target (smoke-aim game target) (values (- (game-yaw game)) (- (game-pitch game))))
      (step-game game (/ 1.0 60)
                 (if (or (<= 1 frame 59) (<= 61 frame 88) (<= 218 frame 315)) 1 0) 0
                 (/ yaw-delta 0.0025) (/ pitch-delta -0.0025)
                 target (or (= frame 60) (= frame 316))
                 :weapon (when (= frame 125) :carbine)))))

(defvar *start-mission* 0
  "Mission played by --smoke and --screenshots runs, set with --mission N (1-based).")

(defvar *start-sector* nil
  "With --sector N (1-based), play starts straight in that sector of --mission's
mission, skipping the title; NIL for a normal start.")

(defstruct route-playback
  (sector-index -1) gate-open points)

(defun smoke-aim-height (machine)
  (ecase (machine-kind machine) (:crawler 0.86) (:sentinel 1.6) (:skitter 0.3) (:warden 1.1)
    ((:eel :drone) (machine-lift machine))
    (:rig 1.45)))

(defun smoke-aim-point (game machine)
  "Where to put rounds on MACHINE: for the rig, its living core nearest the runner."
  (if (eq (machine-kind machine) :rig)
      (let (best best-distance)
        (loop for health in (machine-cores machine) for index from 0
              when (plusp health)
                do (multiple-value-bind (cx cy cz) (rig-core-position machine index)
                     (declare (ignore cy))
                     (let ((d (+ (expt (- cx (game-x game)) 2) (expt (- cz (game-z game)) 2))))
                       (when (or (null best) (< d best-distance))
                         (setf best (list cx cz) best-distance d)))))
        (values-list (or best (list (machine-x machine) (machine-z machine)))))
      (values (machine-x machine) (machine-z machine))))

(defun rig-core-facing-p (game rig)
  "Does the rig's nearest living core face the runner?"
  (multiple-value-bind (cx cz) (smoke-aim-point game rig)
    (let* ((ox (- cx (machine-x rig))) (oz (- cz (machine-z rig)))
           (px (- (game-x game) (machine-x rig))) (pz (- (game-z game) (machine-z rig)))
           (lo (max 0.01 (sqrt (+ (* ox ox) (* oz oz))))) (lp (max 0.01 (sqrt (+ (* px px) (* pz pz))))))
      (> (/ (+ (* ox px) (* oz pz)) (* lo lp)) 0.6))))

(defun smoke-shot-open-p (game target)
  "Would a round reach TARGET, rather than glancing off a warden's shield or
the rig's armour?"
  (if (eq (machine-kind target) :rig)
      (rig-core-facing-p game target)
      (not (shield-blocks-p target (game-x game) (game-z game)))))

(defun smoke-flank-move (game target)
  "Forward and strafe inputs that carry the runner around behind a shielded
warden while still facing it, or NIL when the shot is already open."
  (unless (smoke-shot-open-p game target)
    (let* ((yaw (machine-yaw target))
           (rig (eq (machine-kind target) :rig))
           (flank (multiple-value-list (smoke-aim-point game target)))
           (fx (- (first flank) (machine-x target))) (fz (- (second flank) (machine-z target)))
           (fr (max 0.01 (sqrt (+ (* fx fx) (* fz fz)))))
           ;; Behind a warden; out where the rig's remaining core faces.
           (bx (if rig (+ (machine-x target) (* 4.5 (/ fx fr))) (- (machine-x target) (* 3.0 (sin yaw)))))
           (bz (if rig (+ (machine-z target) (* 4.5 (/ fz fr))) (+ (machine-z target) (* 3.0 (cos yaw)))))
           (step (path-step game bx bz))
           (dx (- (first step) (game-x game))) (dz (- (second step) (game-z game)))
           (length (max 0.01 (sqrt (+ (* dx dx) (* dz dz)))))
           (look-x (sin (game-yaw game))) (look-z (- (cos (game-yaw game)))))
      (setf dx (/ dx length) dz (/ dz length))
      (values (+ (* dx look-x) (* dz look-z))
              (+ (* dx (- look-z)) (* dz look-x))))))

(defun beam-incoming-p (game)
  "Is a rig's cutting beam about to sweep through the runner's position?"
  (some (lambda (machine)
          (and (eq (machine-kind machine) :rig) (plusp (machine-health machine))
               (let ((bearing (atan (- (game-x game) (machine-x machine))
                                    (- (machine-z machine) (game-z game)))))
                 (some (lambda (angle)
                         (< 0.0 (- (mod (+ (- bearing angle) pi) (* 2 pi)) pi) 0.32))
                       (rig-beam-angles machine)))))
        (game-machines game)))

(defun smoke-strafe (game target)
  "Sidestep while fighting."
  (declare (ignore target))
  (if (plusp (sin (* 2.2 (game-time game)))) 1 -1))

(defun smoke-aim (game target)
  "Yaw and pitch deltas that put the crosshair on TARGET's weak point."
  (multiple-value-bind (tx tz) (smoke-aim-point game target)
  (let* ((dx (- tx (game-x game)))
         (dz (- tz (game-z game)))
         (distance (max 0.01 (sqrt (+ (* dx dx) (* dz dz)))))
         (yaw (atan dx (- dz)))
         (pitch (atan (- (smoke-aim-height target) (eye-height game)) distance)))
    (values (- (mod (+ (- yaw (game-yaw game)) pi) (* 2 pi)) pi)
            (- pitch (game-pitch game))))))

(defun smoke-visible-target (game)
  (when (game-gate-open game)
    (first
     (sort
      (copy-list
      (remove-if-not
     (lambda (machine)
       (and (machine-active-p game machine)
            (multiple-value-bind (ax az) (smoke-aim-point game machine)
              (let* ((dx (- ax (game-x game)))
                     (dz (- az (game-z game)))
                     (distance (sqrt (+ (* dx dx) (* dz dz)))))
                (and (< 0.31 distance 13.0)
                     ;; Along the line a round would take, so a low wall hides a low machine.
                     (notany (lambda (wall)
                               (ray-box (game-x game) (eye-height game) (game-z game)
                                        (/ dx distance)
                                        (/ (- (smoke-aim-height machine) (eye-height game)) distance)
                                        (/ dz distance) wall (- distance 0.3)))
                             (obstacles game)))))))
     (game-machines game)))
      #'< :key (lambda (machine)
                 ;; Prefer machines a round can actually hurt over a shielded warden's face.
                 (+ (expt (- (machine-x machine) (game-x game)) 2)
                    (expt (- (machine-z machine) (game-z game)) 2)
                    (if (smoke-shot-open-p game machine) 0 400)))))))

(defun path-step (game tx tz)
  "Next waypoint for the runner toward TX TZ (autopilot)."
  (path-toward game (game-x game) (game-z game) tx tz 0.3 t))

(defun advance-smoke-route (game playback)
  (let* ((sector (current-sector game))
         (open (game-gate-open game))
         (dt 0.04))
    (when (or (/= (game-sector-index game) (route-playback-sector-index playback))
              (not (eql open (route-playback-gate-open playback))))
      (setf (route-playback-sector-index playback) (game-sector-index game)
            (route-playback-gate-open playback) open
            (route-playback-points playback) (if open (sector-exit-route sector)
                                                 (sector-panel-route sector))))
    (loop while (and (rest (route-playback-points playback))
                     (destructuring-bind (x z &optional action) (first (route-playback-points playback))
                       (and (not (eq action :use)) (near-panel-p game x z 0.12))))
          do (pop (route-playback-points playback)))
    (let* ((waypoint (first (route-playback-points playback)))
           (use-here (and waypoint (eq (third waypoint) :use)
                          (near-panel-p game (first waypoint) (second waypoint) 0.7)))
           (target (smoke-visible-target game))
           (pump (and (> (game-flood game) 0.9) open (zerop (game-pump-cooldown game))
                      (mission-pumps (current-mission game))
                      (not (eq (game-finale-phase game) :purge))))
           (straggler (and (not target) open (null (rest (route-playback-points playback)))
                           (hatch-locked-p game)
                           (find-if (lambda (machine) (machine-active-p game machine))
                                    (game-machines game))))
           (point (cond (pump (apply #'path-step game (sector-panel sector)))
                        ((and straggler (eq (machine-kind straggler) :rig))
                         ;; Circle out to where the remaining core faces.
                         (multiple-value-bind (cx cz) (smoke-aim-point game straggler)
                           (let* ((ox (- cx (machine-x straggler))) (oz (- cz (machine-z straggler)))
                                  (r (max 0.01 (sqrt (+ (* ox ox) (* oz oz))))))
                             (path-step game (+ (machine-x straggler) (* 4.5 (/ ox r)))
                                        (+ (machine-z straggler) (* 4.5 (/ oz r)))))))
                        (straggler (path-step game (machine-x straggler) (machine-z straggler)))
                        (t (let ((next (first (route-playback-points playback))))
                             ;; Between waypoints, follow a stair-aware path rather than a
                             ;; straight line, so a detour never strands the runner below a walkway.
                             (if (and next (> (+ (expt (- (first next) (game-x game)) 2)
                                                 (expt (- (second next) (game-z game)) 2))
                                              2.25))
                                 (append (path-step game (first next) (second next)) (cddr next))
                                 next))))))
      (assert point () "No smoke route for sector ~A." (sector-label sector))
      (destructuring-bind (x z &optional action) point
        (declare (ignore action))
        (let* ((dx (- (if target (machine-x target) x) (game-x game)))
               (dz (- (if target (machine-z target) z) (game-z game)))
               (distance (sqrt (+ (* dx dx) (* dz dz))))
               (yaw (if (> distance 0.001) (atan dx (- dz)) (game-yaw game)))
               (delta (- (mod (+ (- yaw (game-yaw game)) pi) (* 2 pi)) pi))
               (panel (available-panel game))
               (ready (or (eq panel :breaker) (and pump (eq panel :pumps))
                          (and use-here (member panel '(:valve-fill :valve-drain)))
                          (and (null (rest (route-playback-points playback)))
                               (member panel '(:gate :evacuation))))))
          (multiple-value-bind (yaw-delta pitch-delta)
              (if target (smoke-aim game target) (values delta (- (game-pitch game))))
          (multiple-value-bind (flank-forward flank-strafe) (and target (smoke-flank-move game target))
          (step-game game dt (cond (flank-forward flank-forward)
                                   ((or target ready) 0)
                                   ((or pump straggler) 1)
                                   (t (min 1.0 (/ distance (* 3.6 dt)))))
                     ;; Sidestep while fighting, as a player dodging pounces would.
                     (cond (flank-strafe flank-strafe) (target (smoke-strafe game target)) (t 0))
                     (/ yaw-delta 0.0025) (/ pitch-delta -0.0025)
                     (and target (smoke-shot-open-p game target))
                     (and ready (not target))
                     :reload (zerop (loaded-rounds game))
                     ;; Hop the rig's beam as it comes round.
                     :jump (beam-incoming-p game))))
          ;; A control on the route has been worked: move on.
          (when (and use-here ready (not target))
            (pop (route-playback-points playback))))))))

;;; ------------------------------------------------------------ main loop

(defstruct session
  (mode :title) (game (make-game)) (title-game nil) (mode-time 0.0) (fade 0.0)
  (elapsed 0d0) (split-start 0d0) (deaths 0) (kills 0) (shots 0) (hits 0)
  (outcome-time 0.0) (sway-x 0.0) (sway-y 0.0) (fx (make-fx)) (clock 0.0)
  (quit nil)
  ;; Seconds left of the brief slow-down that lands each kill in human play.
  (hitstop 0.0)
  ;; Campaign: the mission being played, the mission-select cursor, saved
  ;; progress (NIL in automated runs, which never write it), and the last result.
  (mission 0) (cursor 0) (progress (make-progress)) (save nil)
  (recorded nil) (record nil)
  ;; Recent arrow presses on the campaign screen, newest first, and a banner.
  (keys nil) (banner nil) (banner-time 0.0)
  ;; The selected volume row on the pause screen: 0 music, 1 effects.
  (pause-row 0))

(defparameter *unlock-code* '(:up :down :up :down :left :left :right :right)
  "The tide coming in and going out: unlocks every mission on the campaign screen.")

(defparameter *credits-code* '(:left :right :left :right :up :up :down :down)
  "Rolls the end credits from the campaign screen.")

(defun roll-credits (session)
  "Show the ending and credits over the title scene."
  (setf (session-mode session) :credits (session-mode-time session) 0.0
        (session-title-game session) (make-title-game))
  (lw-capture-mouse 0))

(defun note-menu-key (session key mixer)
  "Remember KEY; when the last presses spell the unlock code, open every mission,
and when they spell the credits code, roll the credits."
  (let ((keys (cons key (session-keys session))))
    (setf (session-keys session) (subseq keys 0 (min (length keys) (length *unlock-code*))))
    (when (equal (reverse (session-keys session)) *credits-code*)
      (setf (session-keys session) nil)
      (queue-effects mixer (list :ui-select))
      (roll-credits session)
      (return-from note-menu-key))
    (when (equal (reverse (session-keys session)) *unlock-code*)
      (setf (session-keys session) nil
            (progress-unlocked (session-progress session)) (length *missions*)
            (session-banner session) "ALL MISSIONS UNLOCKED"
            (session-banner-time session) 3.0)
      (when (session-save session) (save-progress (session-progress session)))
      (queue-effects mixer (list :checkpoint)))))

(defun cycle-weapon (game step)
  "The next weapon the runner holds, STEP places along from the current one."
  (let* ((held (append '(:sidearm :carbine)
                       (when (game-has-scatter game) '(:scatter))
                       (when (game-has-harpoon game) '(:harpoon))))
         (index (or (position (game-weapon game) held) 0)))
    (nth (mod (+ index step) (length held)) held)))

(defun menu-mode-p (session)
  "Modes drawn over the title scene rather than gameplay."
  (member (session-mode session) '(:title :missions :briefing :credits)))

(defparameter +title-sector+ 0)

(defun make-title-game ()
  (let ((sector (aref *intake-route* +title-sector+)))
    (declare (ignore sector))
    ;; The service lock with its floodgate raised: a flooded pool and two idle machines.
    (let ((game (make-game :sector-index +title-sector+ :gate-open t :gate-time 5.0
                           :water-level 1.0)))
      (setf (machine-yaw (first (game-machines game))) 2.6
            (machine-yaw (second (game-machines game))) -2.7)
      game)))

(defun set-music-cue (mixer cue)
  (unless (eq (mixer-cue mixer) cue)
    (setf (mixer-cue mixer) cue)))

(defun start-mission (session)
  (let ((game (begin-mission (session-mission session)
                             :difficulty (progress-difficulty (session-progress session))
                             :upgrades (progress-upgrades (session-progress session)))))
    (when (and *start-sector* (= (session-mission session) *start-mission*))
      (skip-to-sector game *start-sector*))
    (when (and (zerop (session-mission session)) (zerop (game-sector-index game)))
      (setf (game-notice game) "THE SURGE IS RISING  -  RUN THE PUMPS" (game-notice-time game) 6.0))
    (setf (session-game session) game))
  (setf (session-mode session) :play (session-recorded session) nil (session-record session) nil
        (session-mode-time session) 0.0 (session-fade session) 1.0
        (session-elapsed session) 0d0 (session-split-start session) 0d0
        (session-deaths session) 0 (session-kills session) 0
        (session-shots session) 0 (session-hits session) 0
        (session-outcome-time session) 0.0)
  (lw-capture-mouse 1))

(defun enter-missions (session)
  (setf (session-mode session) :missions (session-mode-time session) 0.0)
  (unless (session-title-game session) (setf (session-title-game session) (make-title-game)))
  (lw-capture-mouse 0))

(defun enter-briefing (session mission)
  (setf (session-mode session) :briefing (session-mode-time session) 0.0
        (session-mission session) mission)
  (unless (session-title-game session) (setf (session-title-game session) (make-title-game)))
  (lw-capture-mouse 0))

(defun record-result (session)
  "Bank a won mission's time in the campaign progress, once per run."
  (unless (session-recorded session)
    (setf (session-recorded session) t
          (session-record session)
          (record-mission (session-progress session) (session-mission session)
                          (session-elapsed session)
                          (length (game-caches-found (session-game session)))))
    (when (session-save session) (save-progress (session-progress session)))))

(defun cycle-difficulty (session step)
  (let* ((progress (session-progress session))
         (keys (mapcar #'first *difficulties*))
         (index (position (progress-difficulty progress) keys)))
    (setf (progress-difficulty progress) (nth (mod (+ (or index 1) step) (length keys)) keys))
    (when (session-save session) (save-progress progress))))

(defun adjust-volume (session mixer which step)
  "Change the music or effects volume (WHICH is :music or :effects) by STEP, apply
it to MIXER and save it."
  (let ((progress (session-progress session)))
    (if (eq which :music)
        (setf (progress-music-volume progress) (max 0 (min 10 (+ (progress-music-volume progress) step))))
        (setf (progress-effects-volume progress) (max 0 (min 10 (+ (progress-effects-volume progress) step)))))
    (set-mixer-volumes mixer (progress-music-volume progress) (progress-effects-volume progress))
    (when (session-save session) (save-progress progress))
    (queue-effects mixer (list :ui-move))))

(defun enter-title (session)
  (setf (session-mode session) :title (session-mode-time session) 0.0
        (session-title-game session) (make-title-game))
  (lw-capture-mouse 0))

(defun tally-events (session events)
  (dolist (event events)
    (case (event-kind event)
      ((:shot :carbine-shot :scatter-shot) (incf (session-shots session)))
      (:hit (incf (session-hits session)))
      (:machine-death (incf (session-kills session))))))

(defvar *title-loop-period* nil
  "When set, the title camera drifts on a closed path that repeats every this many
seconds, so a capture of one period loops seamlessly.")

(defun title-camera (time)
  (if *title-loop-period*
      (let ((a (/ (* 2 pi time) *title-loop-period*)))
        (values (+ 4.0 (* 0.6 (sin a))) (+ 1.5 (* 0.08 (sin (+ a 1.3))))
                (+ -0.45 (* 0.15 (sin (+ a 2.1))))
                (* 0.12 (sin (+ a 0.7))) (+ -0.12 (* 0.03 (sin (+ a 2.9))))))
      (values (+ 4.0 (* 0.6 (sin (* time 0.07)))) (+ 1.5 (* 0.08 (sin (* time 0.13))))
              (+ -0.45 (* 0.15 (sin (* time 0.05))))
              (* 0.12 (sin (* time 0.06))) (+ -0.12 (* 0.03 (sin (* time 0.09)))))))

(defun render-frame (session check)
  (let* ((title (menu-mode-p session))
         (game (if title (session-title-game session) (session-game session)))
         (fx (session-fx session))
         (time (session-clock session))
         (sector (current-sector game)))
    (multiple-value-bind (x y z yaw pitch)
        (if title
            (title-camera time)
            (let* ((shake (expt (min 1.0 (game-shake game)) 2))
                   (bob-k (if (zerop (game-rise-speed game)) (- 1.0 (* 0.7 (game-aim game))) 0.0)))
              (values (+ (game-x game) (* 0.05 shake (sin (* time 53))))
                      (+ (eye-height game) (* bob-k 0.035 (abs (sin (game-bob game))))
                         (* 0.04 shake (sin (* time 61))))
                      (+ (game-z game) (* 0.05 shake (cos (* time 47))))
                      (+ (game-yaw game) (* 0.03 shake (sin (* time 37))))
                      (+ (game-pitch game) (* 0.05 shake (sin (* time 43)))
                         (* 0.2 (game-flash-time game) (if (eq (game-weapon game) :scatter) 1.5 0.5))))))
      (lw-begin (float x 1.0) (float y 1.0) (float z 1.0) (float yaw 1.0) (float pitch 1.0)
                (if title 0.0 (float (game-aim game) 1.0)) (sector-theme sector)
                (float time 1.0) (float (fx-flash fx) 1.0) (float (waterline game) 1.0)
                (if title 0.0 0.8))
      (let ((dynamic (draw-world game fx time)))
        (choose-lights game fx dynamic x z))
      (unless (or title (eq (game-status game) :lost))
        (draw-weapon game (session-sway-x session) (session-sway-y session)))
      (let* ((low (and (not title) (< 0 (game-health game) 35)))
             (damage (if title 0.0
                         (min 1.0 (+ (* 0.7 (game-damage-time game))
                                     (if low (* 0.35 (+ 1 (sin (* 6 time)))) 0.0)))))
             (lost (and (not title) (eq (game-status game) :lost))))
        (lw-end-scene (float damage 1.0)
                      (float (max (session-fade session) (if title 0.0 (transit-fade game))) 1.0)
                      (if title 0.85 1.0)
                      (if lost (float (min 0.85 (session-outcome-time session)) 1.0) 0.0)))
      (when (and check (zerop (lw-scene-ok)))
        (error "OpenGL failed to draw the first scene."))
      (setf *hud-width* (lw-width) *hud-height* (lw-height))
      (lw-hud-begin)
      (case (session-mode session)
        (:title (draw-title-screen time (session-mode-time session)))
        (:missions (draw-mission-select (session-progress session) (session-cursor session)
                                        time (session-mode-time session)
                                        (session-banner session)
                                        (min 1.0 (session-banner-time session))))
        (:credits (draw-credits (session-mode-time session)))
        (:briefing (draw-briefing (session-mission session)
                                  (progress-difficulty (session-progress session))
                                  (session-mode-time session)))
        (t (when (and (eq (game-status game) :won) (> (session-outcome-time session) 1.5))
             (setf (session-fade session) 0.0))
           (unless (and (eq (game-status game) :won) (> (session-outcome-time session) 1.2))
             (draw-game-hud game))
           (case (game-status game)
             (:lost (draw-lost-screen game (session-outcome-time session)))
             (:won (when (> (session-outcome-time session) 1.2)
                     (draw-results-screen (- (session-outcome-time session) 1.2)
                                          (session-elapsed session) (session-deaths session)
                                          (session-kills session) (session-shots session)
                                          (session-hits session)
                                          :mission (session-mission session)
                                          :caches (length (game-caches-found game))
                                          :record (session-record session)
                                          :best (nth (session-mission session)
                                                     (progress-best (session-progress session)))))))
           (when (eq (session-mode session) :paused)
             (draw-pause-screen (session-progress session) (session-pause-row session)))))
      (lw-hud-end)
      (when (and check (not title))
        (multiple-value-bind (px py) (hud-check-pixel)
          (let ((pixel (lw-read-pixel px py)))
            (unless (and (>= pixel 0) (> (ldb (byte 8 8) pixel) 150))
              (error "OpenGL framebuffer did not show the mission objective panel (pixel #x~6,'0X)."
                     pixel))))))))

(defun handle-menu-input (session input mixer)
  "Mode transitions that do not depend on gameplay. Returns true to quit."
  (let ((game (session-game session)))
    (flet ((pressed (bit) (logbitp bit input)))
      (ecase (session-mode session)
        (:title
         (cond ((pressed +input-escape+) (setf (session-quit session) t))
               ((or (pressed +input-enter+) (pressed +input-click+))
                (queue-effects mixer (list :ui-select))
                ;; Open on the furthest mission the player has reached.
                (setf (session-cursor session)
                      (loop for i from (1- (length *missions*)) downto 0
                            when (mission-unlocked-p (session-progress session) i) return i
                            finally (return 0)))
                (enter-missions session))))
        (:missions
         (loop for (bit key) in (list (list +input-up+ :up) (list +input-down+ :down)
                                      (list +input-menu-left+ :left) (list +input-menu-right+ :right))
               when (pressed bit) do (note-menu-key session key mixer))
         (let* ((n (length *missions*)) (rows (+ n 3)) (cursor (session-cursor session)))
           (cond ((pressed +input-escape+) (queue-effects mixer (list :ui-move)) (enter-title session))
                 ((pressed +input-up+)
                  (setf (session-cursor session) (mod (1- cursor) rows))
                  (queue-effects mixer (list :ui-move)))
                 ((pressed +input-down+)
                  (setf (session-cursor session) (mod (1+ cursor) rows))
                  (queue-effects mixer (list :ui-move)))
                 ((and (= cursor n)
                       (or (pressed +input-menu-left+) (pressed +input-menu-right+)
                           (pressed +input-enter+) (pressed +input-click+)))
                  (cycle-difficulty session (if (pressed +input-menu-left+) -1 1))
                  (queue-effects mixer (list :ui-move)))
                 ((> cursor n)
                  ;; Volume rows: left and right adjust, Enter steps up and wraps.
                  (let ((which (if (= cursor (1+ n)) :music :effects)))
                    (cond ((pressed +input-menu-left+) (adjust-volume session mixer which -1))
                          ((pressed +input-menu-right+) (adjust-volume session mixer which 1))
                          ((or (pressed +input-enter+) (pressed +input-click+))
                           (let ((now (if (eq which :music)
                                          (progress-music-volume (session-progress session))
                                          (progress-effects-volume (session-progress session)))))
                             (adjust-volume session mixer which (if (= now 10) -10 1)))))))
                 ((or (pressed +input-enter+) (pressed +input-click+))
                  (if (mission-unlocked-p (session-progress session) cursor)
                      (progn (queue-effects mixer (list :ui-select))
                             (enter-briefing session cursor))
                      (queue-effects mixer (list :dry-fire)))))))
        (:credits
         (when (and (> (session-mode-time session) 1.0)
                    (or (pressed +input-enter+) (pressed +input-escape+) (pressed +input-click+)))
           (queue-effects mixer (list :ui-select))
           (setf (session-cursor session) 0)
           (enter-missions session)))
        (:briefing
         (cond ((pressed +input-escape+) (queue-effects mixer (list :ui-move)) (enter-missions session))
               ((and (> (session-mode-time session) 0.3)
                     (or (pressed +input-enter+) (pressed +input-click+)))
                (queue-effects mixer (list :ui-select))
                (start-mission session))))
        (:paused
         (cond ((or (pressed +input-up+) (pressed +input-down+))
                (setf (session-pause-row session) (- 1 (session-pause-row session)))
                (queue-effects mixer (list :ui-move)))
               ((or (pressed +input-menu-left+) (pressed +input-menu-right+))
                (adjust-volume session mixer (if (zerop (session-pause-row session)) :music :effects)
                               (if (pressed +input-menu-left+) -1 1)))
               ((or (pressed +input-escape+) (pressed +input-click+))
                (setf (session-mode session) :play)
                (lw-capture-mouse 1))
               ((pressed +input-restart+) (start-mission session))
               ((pressed +input-quit+) (enter-missions session))))
        (:play
         (case (game-status game)
           (:playing
            (when (or (pressed +input-escape+) (pressed +input-focus-lost+))
              (queue-effects mixer (list :ui-move))
              (setf (session-mode session) :paused)
              (lw-capture-mouse 0)))
           (:lost
            (cond ((pressed +input-reload+)
                   (setf (session-game session) (retry-game game)
                         (session-outcome-time session) 0.0 (session-fade session) 0.6))
                  ((pressed +input-quit+) (enter-missions session))))
           (:won
            (when (and (> (session-outcome-time session) 2.0)
                       (or (pressed +input-enter+) (pressed +input-click+)))
              (let ((next (1+ (session-mission session))))
                (cond
                  ((= next (length *missions*))
                   ;; The campaign is won: roll the ending.
                   (roll-credits session))
                  ((mission-unlocked-p (session-progress session) next)
                   (enter-briefing session next))
                  (t
                   (setf (session-cursor session) (session-mission session))
                   (enter-missions session)))))))
         (when (and (eq (session-mode session) :play) (pressed +input-restart+))
           (start-mission session)))))))

(defun music-cue (session)
  (case (session-mode session)
    ((:title :missions :briefing) :title)
    (:credits :victory)
    (:paused :paused)
    (t (case (game-status (session-game session))
         (:won :victory) (:lost :defeat) (t :mission)))))

(defun run-frames (smoke timing vsync gc-count playtest screenshots)
  (let* ((automated (or smoke screenshots))
         (session (make-session :progress (if automated (make-progress) (load-progress))
                                ;; A run started part-way through a mission sets no records.
                                :save (not (or automated *start-sector*))))
         (mixer (let ((mixer (make-mixer)) (progress (session-progress session)))
                  (set-mixer-volumes mixer (progress-music-volume progress) (progress-effects-volume progress))
                  mixer))
         (samples (when timing (map-into (make-array +timing-capacity+) #'make-frame-sample)))
         (playback (make-route-playback))
         (frame 0) (sample-count 0) (shot-index 0) (title-frames (if screenshots 150 0))
         heard-warning heard-sentinel-warning mixed-combat
         (previous (lw-ticks-ns)))
    (setf (session-mission session) *start-mission*)
    (if (or smoke *start-sector*) (start-mission session) (enter-title session))
    (when screenshots (enter-title session))
    (start-audio-thread mixer
                        (lambda () (if (menu-mode-p session)
                                       (session-title-game session)
                                       (session-game session)))
                        #'lw-audio-queued
                        (lambda (samples bytes)
                          (lw-record-audio samples)
                          (lw-audio-push samples bytes))
                        :buffer-function #'lw-make-audio-buffer)
    (unwind-protect
      (labels ((game () (session-game session))
               (capture (label)
                 (when screenshots
                   (let ((path (format nil "~A/~2,'0D-~A.ppm" screenshots shot-index label)))
                     (incf shot-index)
                     (lw-screenshot path)))))
        (loop
          for start = (lw-ticks-ns)
          for gc-start = (gc-run-time)
          for collections-start = (aref gc-count 0)
          for wall-dt = (/ (- start previous) 1000000000d0)
          for dt = (if smoke (/ 1.0 60) (float (min 0.05d0 wall-dt) 1.0))
          for old-sector = (game-sector-index (game))
          for old-status = (game-status (game))
          for input = (lw-poll)
          until (or (logbitp +input-close+ input) (session-quit session)
                    (and smoke (or (= frame (+ 7000 title-frames))
                                   (and (eq (session-mode session) :play)
                                        (not (eq (game-status (game)) :playing))
                                        (> (session-outcome-time session) (if screenshots 3.5 0.0))))))
          do (setf previous start)
             (incf (session-clock session) dt)
             (incf (session-mode-time session) dt)
             (setf (session-banner-time session) (max 0.0 (- (session-banner-time session) dt)))
             (setf (session-fade session) (max 0.0 (- (session-fade session) (* 1.4 dt))))
             (when (and screenshots (= frame (1- title-frames)))
               (start-mission session))
             (unless smoke (handle-menu-input session input mixer))
             (let ((events nil) (game (game)))
               (when (eq (session-mode session) :play)
                 (unless (eq (game-status game) :playing)
                   (incf (session-outcome-time session) dt))
                 (when (eq (game-status game) :won) (record-result session))
                 (cond
                   ((and smoke (eq (game-status game) :playing))
                    (let ((route-frame (- frame title-frames)))
                      (if (and (zerop (game-mission game)) (zerop (game-sector-index game)))
                          (advance-smoke-encounter game route-frame)
                          (advance-smoke-route game playback))))
                   ((eq (game-status game) :playing)
                    (let ((mx (lw-mouse-x)) (my (lw-mouse-y)))
                      (setf (session-sway-x session)
                            (+ (* 0.85 (session-sway-x session)) (* 0.15 (max -0.04 (min 0.04 (* -0.0006 mx)))))
                            (session-sway-y session)
                            (+ (* 0.85 (session-sway-y session)) (* 0.15 (max -0.03 (min 0.03 (* 0.0006 my))))))
                      (step-game game (if (plusp (session-hitstop session)) (* 0.1 dt) dt)
                                 (input-axis input +input-forward+ +input-back+)
                                 (input-axis input +input-right+ +input-left+)
                                 mx my (logbitp +input-fire+ input) (logbitp +input-use+ input)
                                 :weapon (cond ((logbitp +input-weapon-1+ input) :sidearm)
                                               ((logbitp +input-weapon-2+ input) :carbine)
                                               ((logbitp +input-weapon-3+ input) :scatter)
                                               ((logbitp +input-weapon-4+ input) :harpoon)
                                               ((logbitp +input-wheel-up+ input) (cycle-weapon game -1))
                                               ((logbitp +input-wheel-down+ input) (cycle-weapon game 1)))
                                 :reload (logbitp +input-reload+ input)
                                 :sprint (logbitp +input-sprint+ input)
                                 :crouch (logbitp +input-crouch+ input)
                                 :jump (logbitp +input-jump+ input)
                                 :aim (logbitp +input-aim+ input))))
                   (t (setf (game-events game) nil (game-effects game) nil)))
                 (setf events (copy-list (game-events game)))
                 (setf (session-hitstop session)
                       (if (and (not smoke) (event-p game :machine-death))
                           0.06
                           (max 0.0 (- (session-hitstop session) dt))))
                 (tally-events session events)
                 (react-to-effects (session-fx session) game)
                 (when playtest
                   (when (eq old-status :playing)
                     (incf (session-elapsed session) dt)
                     (when (eq (game-status game) :lost) (incf (session-deaths session)))
                     (when (or (/= old-sector (game-sector-index game)) (eq (game-status game) :won))
                       (format t "Playtest split: ~A | sector ~,1F s | run ~,1F s | deaths ~D~%"
                               (sector-label (aref (mission-sectors (current-mission game)) old-sector))
                               (- (session-elapsed session) (session-split-start session))
                               (session-elapsed session) (session-deaths session))
                       (setf (session-split-start session) (session-elapsed session)))))
                 (unless playtest
                   (when (eq old-status :playing)
                     (incf (session-elapsed session) dt)
                     (when (eq (game-status game) :lost) (incf (session-deaths session))))))
               (let ((holder (list events)))
                 (update-fx (session-fx session)
                            (if (menu-mode-p session) (session-title-game session) game)
                            (if (eq (session-mode session) :paused) 0.0 dt) holder)
                 (setf events (car holder)))
               (when (event-p game :warning) (setf heard-warning t))
               (when (event-p game :sentinel-warning) (setf heard-sentinel-warning t))
               (set-music-cue mixer (music-cue session))
               (when (and smoke (>= frame (+ title-frames 360)) (not screenshots))
                 (lw-set-render-scale 0.35))
               (let* ((updated (when timing (lw-ticks-ns)))
                      (mixed (progn
                               (queue-effects mixer events)
                               #+egcl-js (receive-music mixer)
                               (pump-audio mixer)
                               ;; The combat layer was selected on a bar line. (How far its fade-in gets
                               ;; depends on how long the autopilot's fights last in real time.)
                               (when (>= (mixer-bar-intensity mixer) 2) (setf mixed-combat t))
                               (when timing (lw-ticks-ns))))
                      (drawn (progn
                               (render-frame session (and smoke (= frame title-frames)))
                               (when screenshots
                                 (let ((route-frame (- frame title-frames)))
                                   (cond ((= frame 90) (capture "title"))
                                         ((member route-frame '(40 150 175 200 290))
                                          (capture (format nil "intake-~D" route-frame)))
                                         ((and (>= route-frame 0)
                                               (/= old-sector (game-sector-index game)))
                                          (setf (session-mode-time session) 0.0))
                                         ((and (plusp (game-sector-index game))
                                               (member (round (* 60 (game-sector-time game))) '(30 400 900)))
                                          (capture (format nil "sector~D-~D" (game-sector-index game)
                                                           (round (* 60 (game-sector-time game))))))
                                         ((and (eq (game-status game) :won)
                                               (< 3.3 (session-outcome-time session) 3.32))
                                          (capture "results")))))
                               (when (and smoke (>= frame (+ title-frames 360))) (lw-finish-drawing))
                               (when timing (lw-ticks-ns))))
                      (presented (progn
                                   (lw-record-frame)
                                   (when (zerop (lw-present))
                                     (error "SDL failed to swap the OpenGL window."))
                                   (lw-ticks-ns))))
                 (unless (or vsync (and smoke (>= frame (+ title-frames 360))))
                   (pace-frame start presented))
                 (when (and timing (>= frame (+ title-frames +timing-warmup+))
                            (or (not smoke) (< frame (+ title-frames 360))))
                   (let* ((finished (lw-ticks-ns))
                          (sample (aref samples (mod sample-count +timing-capacity+))))
                     (setf (frame-sample-frame sample) (1+ frame)
                           (frame-sample-intensity sample) (game-intensity game)
                           (frame-sample-total sample) (- finished start)
                           (frame-sample-update sample) (- updated start)
                           (frame-sample-audio sample) (- mixed updated)
                           (frame-sample-draw sample) (- drawn mixed)
                           (frame-sample-swap sample) (- presented drawn)
                           (frame-sample-pacing sample) (if vsync 0 (- finished presented))
                           (frame-sample-window-events sample) (lw-window-events)
                           (frame-sample-collections sample) (- (aref gc-count 0) collections-start)
                           (frame-sample-gc-cpu sample)
                           (* (- (gc-run-time) gc-start)
                              (/ 1000000000 internal-time-units-per-second)))
                     (incf sample-count)))))
             (incf frame))
        (let ((game (game)))
          (when playtest
            (format t "Playtest result (~A): ~A | ~,1F s active | ~D deaths | ~A~%"
                    (if smoke "simulated" "desktop") (game-status game) (session-elapsed session)
                    (session-deaths session) (sector-label (current-sector game))))
          (when timing (print-frame-times samples sample-count vsync))
          (when smoke
            (assert (eq :won (game-status game)) ()
                    "Route ended in ~A at frame ~D, position (~,2F, ~,2F), health ~D, remaining machines ~D."
                    (sector-label (current-sector game)) frame (game-x game) (game-z game)
                    (game-health game) (count-if (lambda (machine) (plusp (machine-health machine)))
                                                 (game-machines game)))
            (assert (last-sector-p game))
            ;; Reserve finales end ready; the rig's chamber has no reserves but adds skitters.
            (when (sector-reserves (current-sector game))
              (assert (eq :ready (game-finale-phase game)))
              (assert (= (length (game-machines game))
                         (+ (length (sector-machines (current-sector game)))
                            (length (sector-reserves (current-sector game)))))))
            (assert (= sample-count (- 360 +timing-warmup+)))
            (assert (game-gate-open game))
            (assert (every (lambda (machine) (zerop (machine-health machine)))
                           (game-machines game)))
            (assert (< (game-carbine-rounds game) 18))
            (assert (game-has-scatter game))
            (assert heard-warning)
            (assert heard-sentinel-warning)
            (assert (plusp (mixer-cursor mixer)))
            (assert mixed-combat)
            (format t "Smoke route, ~A: all ~D sectors, ~D machines destroyed, and the audio checks passed.~%"
                    (mission-name (current-mission game)) (sector-count game) (session-kills session)))))
      (stop-audio-thread mixer))))

(defun gc-run-time ()
  "Internal time units spent in garbage collection so far, where the implementation reports it."
  #+sbcl sb-ext:*gc-run-time* #-sbcl 0)

(defun desktop-loop (smoke timing vsync playtest screenshots)
  (let* ((gc-count (vector 0))
         (hook (lambda () (incf (aref gc-count 0)))))
    #+sbcl (when timing (push hook sb-ext:*after-gc-hooks*))
    (unwind-protect (run-frames smoke timing vsync gc-count playtest screenshots)
      (when timing
        #+sbcl (setf sb-ext:*after-gc-hooks* (remove hook sb-ext:*after-gc-hooks*))))))

#-egcl
(defmacro with-driver-float-traps (&body body)
  `(float-features:with-float-traps-masked (:invalid :divide-by-zero :overflow :underflow :inexact)
     ,@body))

(defun packaged-main ()
  (apply #'play (rest (uiop:raw-command-line-arguments))))

(defun play (&rest arguments)
  (when (member "--version" arguments :test #'equal)
    (format t "low-water ~A~%" *version*)
    (return-from play))
  (when (intersection '("--help" "-h") arguments :test #'equal)
    (format t "low-water ~A: a first-person shooter in Common Lisp

Usage: low-water [options]

  --mission M          Start at mission M (with --smoke or --screenshots, run only it).
  --sector N           With --mission, start play straight in sector N of it.
  --record FILE        Record the session, with sound, to a video file (needs ffmpeg).
  --playtest           Report sector splits, deaths and the outcome on quitting.
  --vsync, --no-vsync  Pace frames by the display, or in software (the default).
  --timing             Report frame timings on quitting.
  --smoke              Drive every mission with the autopilot (a test).
  --screenshots DIR    Capture frames along the smoke route to DIR.
  --version            Print the version and exit.
  --help               Print this message and exit.
" *version*)
    (return-from play))
  (let* ((one-mission nil)
         (title-loop (let ((tail (member "--title-loop" arguments :test #'equal)))
                       (when tail
                         (prog1 (second tail)
                           (setf arguments (remove (second tail)
                                                   (remove "--title-loop" arguments :test #'equal)
                                                   :test #'equal))))))
         (gallery (let ((tail (member "--gallery" arguments :test #'equal)))
                    (when tail
                      (prog1 (second tail)
                        (setf arguments (remove (second tail) (remove "--gallery" arguments :test #'equal)
                                                :test #'equal :count 1))))))
         (record (let ((tail (member "--record" arguments :test #'equal)))
                   (when tail
                     (unless (second tail) (error "--record needs a file name, such as run.mp4."))
                     (prog1 (second tail)
                       (setf arguments (remove (second tail) (remove "--record" arguments :test #'equal)
                                               :test #'equal :count 1))))))
         (screenshots (let ((tail (member "--screenshots" arguments :test #'equal)))
                        (when tail
                          (unless (second tail) (error "--screenshots needs a directory."))
                          (prog1 (second tail)
                            (setf arguments (remove (second tail) (remove "--screenshots" arguments
                                                                          :test #'equal)
                                                    :test #'equal :count 1)))))))
    (let ((tail (member "--mission" arguments :test #'equal)))
      (setf one-mission (and tail t))
      (when tail
        (let ((number (and (second tail) (parse-integer (second tail) :junk-allowed t))))
          (unless (and number (mission-playable-p (1- number)))
            (error "--mission needs the number of a playable mission (1 to ~D)."
                   (count-if-not #'zerop *missions* :key (lambda (m) (length (mission-sectors m))))))
          (setf *start-mission* (1- number)
                arguments (append (ldiff arguments tail) (cddr tail))))))
    (let ((tail (member "--sector" arguments :test #'equal)))
      (when tail
        (let* ((sectors (length (mission-sectors (aref *missions* *start-mission*))))
               (number (and (second tail) (parse-integer (second tail) :junk-allowed t))))
          (unless (and one-mission number (<= 1 number sectors))
            (error "--sector needs --mission M and a sector number of that mission (1 to ~D)." sectors))
          (setf *start-sector* (1- number)
                arguments (append (ldiff arguments tail) (cddr tail))))))
    (unless (every (lambda (argument) (member argument '("--smoke" "--timing" "--playtest" "--vsync" "--no-vsync") :test #'equal))
                   arguments)
      (error "Usage: low-water [--smoke] [--screenshots DIR] [--record FILE] [--timing] [--playtest] [--vsync | --no-vsync] [--mission M [--sector N]] [--version]"))
    (when (and (member "--vsync" arguments :test #'equal)
               (member "--no-vsync" arguments :test #'equal))
      (error "Choose either --vsync or --no-vsync."))
    (when (and (or screenshots (member "--smoke" arguments :test #'equal))
               (member "--vsync" arguments :test #'equal))
      (error "Offscreen smoke checks require software pacing for the audio clock."))
    (when (and *start-sector* (or screenshots gallery title-loop (member "--smoke" arguments :test #'equal)))
      (error "--sector is for play; the automated runs drive whole missions."))
    (let* ((smoke (or screenshots (member "--smoke" arguments :test #'equal)))
           (timing (or smoke (member "--timing" arguments :test #'equal)))
           (playtest (member "--playtest" arguments :test #'equal)))
      (when screenshots (ensure-directories-exist (uiop:ensure-directory-pathname screenshots)))
      (when (or gallery title-loop)
        (ensure-directories-exist (uiop:ensure-directory-pathname (or gallery title-loop)))
        (setf smoke t))
      (when record
        (unless (ignore-errors (progn (uiop:run-program '("ffmpeg" "-version") :output nil) t))
          (error "--record needs ffmpeg on the PATH."))
        (setf *record-path* record))
      (open-platform)
      ;; Native graphics drivers assume the default C floating-point environment.
      (with-driver-float-traps
        (let* ((requested-interval (if (member "--vsync" arguments :test #'equal) 1 0))
               (platform (lw-open (if smoke 1 0) requested-interval)))
          (when (zerop platform) (error "Unable to start Low Water."))
          (unwind-protect
               (progn
                 (when timing (lw-print-graphics-info))
                 (cond (title-loop (run-title-loop title-loop))
                       (gallery (run-gallery gallery))
                       ((and smoke (not screenshots) (not one-mission))
                        ;; --smoke without --mission drives every playable mission in turn.
                        (let ((missions (loop for i below (length *missions*)
                                              when (mission-playable-p i) collect i)))
                          (dolist (i missions)
                            (let ((*start-mission* i))
                              (lw-set-render-scale 1.0)
                              (desktop-loop smoke timing (= platform 2) playtest screenshots)))
                          (format t "Smoke: all ~D missions passed.~%" (length missions))))
                       (t (desktop-loop smoke timing (= platform 2) playtest screenshots))))
            (lw-record-stop)
            (lw-close)))))))

;;; ---------------------------------------------------------------- gallery

(defun gallery-shot (session directory label setup &key (frames 12) (mode :play))
  "Stage a scene with SETUP, settle it for FRAMES, then save DIRECTORY/LABEL.ppm."
  (setf (session-mode session) mode (session-fade session) 0.0
        (session-mode-time session) (case mode (:briefing 12.0) (:credits 9.0) (t 3.0)))
  (funcall setup)
  (dotimes (i frames)
    (incf (session-clock session) (/ 1.0 30))
    (let ((game (if (menu-mode-p session) (session-title-game session) (session-game session))))
      (when (eq mode :play)
        (setf (game-events game) nil (game-effects game) nil)
        (update-world game (/ 1.0 30)))
      (update-fx (session-fx session) game (/ 1.0 30) (list nil))
      (render-frame session nil)
      (lw-present)))
  (lw-screenshot (format nil "~A/~A.ppm" directory label)))

(defun sector-game (index &key (open nil) (at :start) (yaw pi) (pitch 0.0) (mission 0))
  (let* ((sector (aref (mission-sectors (aref *missions* mission)) index))
         (game (make-game :mission mission :sector-index index :gate-open open
                          :water-level (if open 0.0 1.0) :gate-time (if open 5.0 0.0)
                          :machines (mapcar #'copy-machine (sector-machines sector))
                          :has-scatter (>= index (mission-scatter-sector (aref *missions* 0)))
                          :scatter-reserve (if (>= index (mission-scatter-sector (aref *missions* 0))) 10 0)
                          :weapon (if (>= index (mission-scatter-sector (aref *missions* 0))) :scatter :carbine)
                          :sector-time 10.0)))
    (destructuring-bind (x z) (if (consp at) at (ecase at
                                                   (:start (sector-start sector))
                                                   (:panel (sector-panel sector))
                                                   (:exit (sector-exit sector))))
      (setf (game-x game) x (game-z game) z (game-yaw game) yaw (game-pitch game) pitch))
    game))

(defun run-title-loop (directory &key (fps 12.5) (overlap 0.5))
  "Capture the title screen over exactly one loop of its animation (the logo's
water and the blinking prompt share a 2pi/0.8 s period, and the camera is put
on a closed path of the same period), plus OVERLAP seconds for tools/make-gif.lisp
to cross-fade into the start. Lightning is held off so the loop has no jumps."
  (let* ((period (/ (* 2 pi) 0.8))
         (*title-loop-period* period)
         (session (make-session))
         (frames (round (* fps (+ period overlap))))
         (dt (/ 1.0 fps)))
    (setf (session-title-game session) (make-title-game)
          (session-mode session) :title (session-mode-time session) 10.0 (session-fade session) 0.0)
    (flet ((tick ()
             (setf (fx-storm-time (session-fx session)) 1000.0 (fx-flash (session-fx session)) 0.0)
             (update-fx (session-fx session) (session-title-game session) dt (list nil))))
      ;; Settle the rain and drips before the first captured frame.
      (dotimes (i (round (* 3 fps))) (tick))
      (dotimes (i frames)
        (setf (session-clock session) (float (* i dt) 1.0))
        (tick)
        (render-frame session nil)
        (lw-present)
        (lw-screenshot (format nil "~A/title-~3,'0D.ppm" directory i))))
    (format t "Title loop: ~D frames at ~,1F fps (one loop is ~,3F s) written to ~A~%"
            frames fps period directory)))

(defun run-gallery (directory)
  (let ((session (make-session)))
    (setf (session-title-game session) (make-title-game))
    (gallery-shot session directory "00-title" (lambda ()) :mode :title :frames 40)
    (setf (session-progress session)
          (make-progress :unlocked 2 :best (list 1012d0 nil nil nil) :difficulty :standard)
          (session-cursor session) 0)
    (gallery-shot session directory "00b-missions" (lambda ()) :mode :missions :frames 6)
    (gallery-shot session directory "00c-briefing" (lambda () (setf (session-mission session) 0))
                  :mode :briefing :frames 6)
    (gallery-shot session directory "00d-credits" (lambda ()) :mode :credits :frames 6)
    (flet ((shot (label game &rest options)
             (apply #'gallery-shot session directory label
                    (lambda () (setf (session-game session) game)) options)))
      (shot "01-lock" (sector-game 0 :yaw 0.0))
      (let ((game (sector-game 0 :open t :at '(4.0 -5.2) :yaw 0.35)))
        (setf (machine-x (first (game-machines game))) 4.6 (machine-z (first (game-machines game))) -7.3
              (machine-yaw (first (game-machines game))) 2.8
              (machine-charging (second (game-machines game))) t
              (machine-charge-x (second (game-machines game))) 4.0
              (machine-charge-z (second (game-machines game))) -5.2
              (machine-yaw (second (game-machines game))) -2.4)
        (shot "02-lock-fight" game))
      (let* ((game (sector-game 0 :open t :at '(4.0 -5.2) :yaw 0.35))
             (crawler (first (game-machines game))))
        ;; Down to a third of its health: it should smoke and spark.
        (setf (machine-x crawler) 4.6 (machine-z crawler) -7.3 (machine-yaw crawler) 2.8
              (gethash crawler (fx-full-health (session-fx session))) (machine-health crawler)
              (machine-health crawler) 1)
        (shot "02b-lock-wounded" game :frames 30))
      (shot "03-filter" (sector-game 1))
      ;; From the start, turned toward the gate control under its way-forward lamp.
      (shot "03c-filter-way" (sector-game 1 :yaw (* 0.92 pi)))
      (let* ((sector (aref (mission-sectors (aref *missions* 0)) 1))
             (face (first (stencil-faces sector 6.2))))
        ;; Stand back from the first stencilled wall and face it.
        (destructuring-bind (fx fz nx nz) face
          (shot "03b-filter-stencil" (sector-game 1 :at (list (+ fx (* 6 nx)) (+ fz (* 6 nz)))
                                                    :yaw (atan (- nx) nz)))))
      (shot "04-filter-far" (sector-game 1 :open t :at '(6.5 -12.8) :yaw (* 0.85 pi)))
      ;; Up into the filter bed's tall bay, and back along the crawlway from the control.
      (shot "04b-filter-bay" (sector-game 1 :open t :at '(12.0 -12.5) :yaw (* 0.75 pi) :pitch 0.35))
      (shot "04c-filter-low" (sector-game 1 :at '(24.0 -19.5) :yaw (* -0.5 pi)))
      (shot "05-racks" (sector-game 2))
      (shot "06-surge" (sector-game 3 :at '(9.0 -21.0) :yaw (* 0.8 pi)))
      (shot "06b-surge-main" (sector-game 3 :at '(12.0 -23.0) :yaw (* 0.66 pi) :pitch 0.3))
      (shot "07-surge-water" (sector-game 3 :open nil :at '(7.0 -12.8) :yaw (* 0.75 pi) :pitch -0.15))
      (shot "08-manifold" (sector-game 4))
      (shot "09-evac" (sector-game 5 :open t :at '(18.0 -19.5) :yaw pi))
      (let ((game (sector-game 5 :open t :at '(18.0 -14.0) :yaw pi)))
        (setf (game-status game) :won (session-outcome-time session) 4.0
              (session-elapsed session) 842d0 (session-kills session) 16
              (session-shots session) 61 (session-hits session) 38)
        (shot "10-results" game :frames 4))
      (let ((game (sector-game 2 :open t)))
        (setf (game-status game) :lost (session-outcome-time session) 1.5
              (game-checkpoint game) (copy-game game))
        (shot "11-lost" game :frames 4))
      (dolist (weapon '(:sidearm :carbine :scatter :harpoon))
        (let ((game (sector-game 2 :at '(30.0 -27.0) :yaw (* 0.9 pi))))
          (setf (game-weapon game) weapon)
          (shot (format nil "13-~(~A~)" weapon) game)))
      ;; Hatches, new machines and salvage.
      (shot "14-exit-hatch" (sector-game 1 :open t :at '(15.0 -7.5) :yaw pi))
      (let ((game (sector-game 1 :open t :at '(15.0 -3.4) :yaw pi)))
        (setf (game-transit game) 0.3)
        (shot "15-transit" game))
      (let ((game (sector-game 2 :at '(9.0 -30.6) :yaw 0.0)))
        (setf (game-sector-time game) 0.3)
        (shot "16-entry-hatch" game))
      (shot "17-gate-pass" (sector-game 1 :open t :at '(15.0 -19.0) :yaw pi))
      (let* ((game (sector-game 3 :open t :at '(18.0 -13.2) :yaw pi :pitch -0.12))
             (machines (game-machines game)))
        (loop for machine in machines
              for (x z) in '((16.4 -8.4) (19.6 -8.8) (17.0 -10.2) (19.0 -6.4) (14.0 -5.0) (22.0 -5.0))
              do (setf (machine-x machine) x (machine-z machine) z
                       (machine-yaw machine) (atan (- 18.0 x) (- z -13.2))))
        (setf (game-pickups game) '((:ammo 16.9 -11.4) (:repair 19.2 -11.6)))
        (let ((crawler (find :crawler machines :key #'machine-kind)))
          (when crawler
            (setf (machine-x crawler) 18.2 (machine-z crawler) -9.6 (machine-mode crawler) :windup
                  (machine-yaw crawler) (atan (- 18.0 18.2) (- -9.6 -13.2)))))
        (shot "18-swarm" game))
      (let ((game (sector-game 1 :open t :at '(15.0 -19.0) :yaw pi)))
        (setf (game-flood game) 0.75 (game-surge-rise game) 0.05)
        (shot "19-flood" game))
      (let ((game (sector-game 1 :open t :at '(15.0 -19.0) :yaw pi)))
        (setf (game-flood game) 0.12)
        (shot "19-flood-shallow" game))
      (let ((game (sector-game 4 :at '(20.0 -26.0) :yaw (* 0.9 pi) :pitch 0.1)))
        (setf (game-flood game) 1.0)
        (shot "20-flood-deep" game))
      (let ((game (sector-game 2 :open t)))
        (setf (game-flood game) 1.5 (game-drowning game) 0.6)
        (shot "21-drowning" game))
      ;; Rounds into and through the water: surface splashes and bubble trails.
      (loop for (label flood pitch) in '(("22-shot-water" 0.75 -0.3) ("23-shot-under" 1.6 -0.05))
            do (let ((game (sector-game 1 :open t :at '(15.0 -19.0) :yaw pi :pitch pitch)))
                 (setf (game-flood game) flood)
                 (gallery-shot session directory label
                               (lambda ()
                                 (setf (session-game session) game)
                                 (dotimes (i 4)
                                   (setf (game-effects game) nil
                                         (game-yaw game) (+ pi (* 0.07 (- i 1.5)))
                                         (game-pitch game) (+ pitch (* 0.03 i)))
                                   (fire-shot game)
                                   (react-to-effects (session-fx session) game))
                                 (setf (game-yaw game) pi (game-pitch game) pitch))
                               :frames 8)))
      ;; Tidal Locks.
      (shot "30-lock-dry" (sector-game 0 :mission 1 :at '(30.0 -24.0) :yaw (* 1.5 pi)))
      (let ((game (sector-game 0 :mission 1 :at '(20.5 -18.5) :yaw (* 1.5 pi))))
        (setf (game-lock-level game) 1.22 (game-lock-filling game) t (game-feet game) 0.77)
        (shot "31-lock-flooded" game))
      ;; The sluice wheel, dry and with the chamber full.
      (shot "31b-lock-wheel" (sector-game 0 :mission 1 :at '(18.0 -20.5) :yaw 0.0 :pitch 0.15))
      (let ((game (sector-game 0 :mission 1 :at '(18.0 -19.5) :yaw 0.0 :pitch 0.15)))
        (setf (game-lock-level game) 1.22 (game-lock-filling game) t (game-feet game) 0.77)
        (shot "31c-lock-wheel-full" game))
      (shot "32b-drowning-lockers" (sector-game 1 :mission 1 :open t :at '(8.5 -16.5) :yaw (* -0.68 pi)))
      (shot "32-drowning-chamber" (sector-game 1 :mission 1 :open t :at '(24.0 -21.0) :yaw pi))
      (let ((game (sector-game 1 :mission 1 :open t :at '(18.0 -21.0) :yaw (* 0.85 pi))))
        (setf (game-lock-level game) 0.9 (game-lock-filling game) t)
        (shot "33-chamber-flooding" game))
      (shot "34-valve-gallery" (sector-game 2 :mission 1 :at '(9.0 -27.0) :yaw (* 0.7 pi)))
      (let ((game (sector-game 2 :mission 1 :at '(19.0 -21.5) :yaw (* 0.5 pi))))
        (setf (game-feet game) 1.2)
        (shot "35-gallery-walkway" game))
      (shot "36-eel-cistern" (sector-game 3 :mission 1 :open t :at '(21.0 -12.0) :yaw (* 1.2 pi)))
      (shot "37-sea-lock" (sector-game 4 :mission 1 :open t :at '(18.0 -18.0) :yaw pi))
(loop for (label cores) in '(("49-rig" (6 6 6)) ("49b-rig-wounded" (0 3 0)))
            do (let ((game (sector-game 4 :mission 3 :open t :at '(19.5 -18.5) :yaw (* 1.0 pi) :pitch 0.18)))
                 (let ((rig (find :rig (game-machines game) :key #'machine-kind)))
                   (setf (machine-cores rig) (copy-list cores)
                         (machine-health rig) (reduce #'+ cores)
                         (machine-yaw rig) 0.2 (machine-angle rig) 2.2))
                 (shot label game)))
      (shot "50-cache" (sector-game 1 :mission 0 :at '(25.0 -21.0) :yaw (* 0.5 pi) :pitch -0.3))
      (shot "46-core-intake" (sector-game 0 :mission 3 :at '(27.0 -24.0) :yaw (* 1.4 pi) :pitch 0.05))
      (let ((game (sector-game 1 :mission 3 :open t :at '(21.0 -12.0) :yaw (* 0.9 pi) :pitch 0.0)))
        (setf (game-flood game) 0.9)
        (shot "47-server-hall-flooding" game))
      (let ((game (sector-game 0 :mission 3 :open t :at '(18.0 -3.0) :yaw 0.0 :pitch -0.25)))
        (setf (game-feet game) 1.2 (game-flood game) 1.6)
        (shot "48-core-walkway" game))
      (let ((game (sector-game 1 :mission 2 :at '(21.0 -21.0) :yaw (* 1.5 pi) :pitch 0.0)))
        (setf (game-wave-front game) 12.0 (game-wave-dir game) 1.0)
        (shot "45-wave" game))
      (let ((game (sector-game 1 :mission 2 :at '(21.0 -21.0) :yaw (* 0.5 pi))))
        (setf (game-wave-time game) 1.5 (game-wave-dir game) 1.0)
        (shot "45b-wave-warning" game :frames 3))
      (loop for (label mode) in '(("44-drone" nil) ("44b-drone-firing" :windup))
            do (let* ((game (sector-game 0 :mission 2 :open t :at '(18.0 -12.0) :yaw (* 1.0 pi) :pitch 0.12)))
                 (setf (game-machines game)
                       (list (make-machine :kind :drone :x 17.0 :z -8.8 :health 2 :lift 2.5
                                           :yaw 0.3 :mode mode :alert t)))
                 (shot label game)))
      ;; Out on the deck the gate sinks into its slot instead of rising into the sky.
      (let ((game (sector-game 0 :mission 2 :open t :at '(9.0 -22.5) :yaw pi :pitch 0.08)))
        (setf (game-gate-time game) 0.8)
        (shot "41b-storm-gate" game))
      (shot "41-storm-deck" (sector-game 0 :mission 2 :at '(18.0 -24.0) :yaw (* 1.0 pi) :pitch 0.12))
      (let ((game (sector-game 1 :mission 2 :at '(12.0 -30.0) :yaw (* 0.8 pi) :pitch 0.05)))
        (shot "42-storm-wave-break" game))
      (shot "43-storm-parapet" (sector-game 0 :mission 2 :at '(4.0 -21.0) :yaw (* 1.5 pi) :pitch -0.05))
      (shot "40-terminal" (sector-game 1 :mission 1 :at '(18.0 -31.5) :yaw (* 0.5 pi)))
      ;; Eels in the flooded cistern lock: one cruising, one rearing to strike.
      (loop for (label mode) in '(("39-eels" nil) ("39b-eel-strike" :strike))
            do (let* ((game (sector-game 3 :mission 1 :at '(16.0 -27.8) :yaw (* 0.92 pi) :pitch -0.32)))
                 (setf (game-lock-level game) 1.22 (game-lock-filling game) t (game-feet game) 0.77)
                 (loop for machine in (game-machines game)
                       when (eq (machine-kind machine) :eel)
                         do (let ((cx (if (eq mode :strike) 16.6 18.4)) (cz (if (eq mode :strike) -25.9 -24.0)))
                              (setf (machine-x machine) cx (machine-z machine) cz
                                    (machine-yaw machine) (float pi 1.0) (machine-mode machine) mode
                                    (machine-lift machine) (if (eq mode :strike) 1.6 1.1)
                                    (machine-trail machine)
                                    (loop for i from 1 to 17
                                          collect (list (+ cx (* 0.35 (sin (* 0.6 i)))) (- cz (* 0.14 i)))))
                              (setf mode (if (eq mode :strike) nil :strike))))
                 (shot label game)))
      ;; Wardens: shield up, rearing to slam, and venting with the core exposed.
      (loop for (label mode yaw) in '(("38-warden" nil 0.0) ("38b-warden-rear" :windup 0.0)
                                      ("38c-warden-vent" :vent 0.0) ("38d-warden-back" nil 3.1416))
            do (let* ((game (sector-game 2 :mission 1 :open t :at '(18.0 -13.0) :yaw (* 1.0 pi)
                                         :pitch -0.08))
                      (warden (make-machine :kind :warden :x 18.0 :z -9.6 :health 8
                                            :yaw (float yaw 1.0) :mode mode
                                            :mode-time (if (eq mode :windup) 0.2 1.0))))
                 (setf (game-machines game) (list warden))
                 (shot label game)))
      (let ((game (sector-game 3)))
        (setf (game-health game) 30 (game-damage-time game) 0.8
              (game-damage-x game) 20.0 (game-damage-z game) -22.0)
        (shot "12-hurt" game)))
    (format t "Gallery written to ~A~%" directory)))
