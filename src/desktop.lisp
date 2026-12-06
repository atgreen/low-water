(in-package #:low-water)

(sb-alien:define-alien-routine lw-open sb-alien:int (smoke sb-alien:int))
(sb-alien:define-alien-routine lw-close sb-alien:void)
(sb-alien:define-alien-routine lw-poll sb-alien:int)
(sb-alien:define-alien-routine lw-mouse-x sb-alien:float)
(sb-alien:define-alien-routine lw-mouse-y sb-alien:float)
(sb-alien:define-alien-routine lw-title sb-alien:void (title sb-alien:c-string))
(sb-alien:define-alien-routine lw-begin sb-alien:void
  (x sb-alien:float) (z sb-alien:float) (yaw sb-alien:float) (pitch sb-alien:float))
(sb-alien:define-alien-routine lw-box sb-alien:void
  (x sb-alien:float) (y sb-alien:float) (z sb-alien:float)
  (width sb-alien:float) (height sb-alien:float) (depth sb-alien:float)
  (material sb-alien:int))
(sb-alien:define-alien-routine lw-hud sb-alien:void (health sb-alien:int) (flash sb-alien:int))
(sb-alien:define-alien-routine lw-scene-ok sb-alien:int)
(sb-alien:define-alien-routine lw-present sb-alien:int)
(sb-alien:define-alien-routine lw-delay sb-alien:void (milliseconds sb-alien:int))
(sb-alien:define-alien-routine lw-audio-queued sb-alien:int)
(sb-alien:define-alien-routine lw-audio-push sb-alien:int
  (pcm sb-alien:system-area-pointer) (bytes sb-alien:int))

(defun draw-block (block)
  (lw-box (float (world-box-x block) 1.0) (float (world-box-y block) 1.0)
          (float (world-box-z block) 1.0) (float (world-box-width block) 1.0)
          (float (world-box-height block) 1.0) (float (world-box-depth block) 1.0)
          (world-box-material block)))

(defun render-game (game check-scene)
  (lw-begin (float (game-x game) 1.0) (float (game-z game) 1.0)
            (float (game-yaw game) 1.0) (float (game-pitch game) 1.0))
  (lw-box 4.0 -0.1 -5.0 8.0 0.2 10.0 0)
  (lw-box 4.0 0.012 -7.0 7.58 0.018 5.55 (if (game-gate-open game) 0 6))
  (loop for z from -1 downto -9 do
    (lw-box 4.0 0.025 (float z) 0.14 0.02 0.42 7))
  (dolist (wall (obstacles game)) (draw-block wall))
  (lw-box 3.1 1.3 -3.73 0.3 0.36 0.16 (if (game-gate-open game) 5 7))
  (lw-box 4.0 1.1 -9.73 0.6 0.57 0.20 5)
  (let ((enemy (enemy-block game)))
    (if (plusp (game-enemy-health game))
        (progn
          (draw-block enemy)
          (lw-box (float (world-box-x enemy) 1.0) 1.35 (float (world-box-z enemy) 1.0)
                  0.92 0.16 0.92 7))
        (lw-box (float (world-box-x enemy) 1.0) 0.13 (float (world-box-z enemy) 1.0)
                0.85 0.26 0.85 8)))
  (when (and check-scene (zerop (lw-scene-ok)))
    (error "OpenGL framebuffer did not show the expected closed gate and floor."))
  (lw-hud (max 0 (game-health game)) (if (> (game-shot-time game) 0.18) 1 0))
  (when (zerop (lw-present)) (error "SDL failed to swap the OpenGL window.")))

(defun objective-title (game)
  (format nil "Low Water | ~A | HP ~D"
          (case (game-status game)
            (:won "Evacuation channel open. R to restart")
            (:lost "Signal lost. R to restart")
            (otherwise
             (if (game-gate-open game)
                 "Reach the green panel and press E to open the evacuation channel"
                 "Approach the amber gate panel and press E to drain the intake")))
          (max 0 (game-health game))))

(defun input-axis (input positive negative)
  (- (if (logbitp positive input) 1 0) (if (logbitp negative input) 1 0)))

(defun seconds-since (start)
  (/ (- (get-internal-real-time) start) (float internal-time-units-per-second 1d0)))

(defun fill-audio (mixer game buffer)
  (queue-effects mixer (game-events game))
  (loop with bytes = (* 4 (length buffer))
        for queued = (lw-audio-queued)
        while (<= 0 queued (* bytes 3))
        do (mix-block mixer game buffer)
           (sb-sys:with-pinned-objects (buffer)
             (when (zerop (lw-audio-push (sb-sys:vector-sap buffer) bytes))
               (warn "SDL could not queue the audio block.")
               (return)))))

(defun print-frame-times (times count)
  (let* ((samples (sort (subseq times 0 count) #'<))
         (p95 (max 0 (1- (ceiling (* 0.95 count))))))
    (format t "~D frames, including buffer swap, in ms. Median ~,2F, p95 ~,2F, max ~,2F.~%"
            count (aref samples (floor count 2)) (aref samples p95)
            (aref samples (1- count)))))

(defun advance-smoke-encounter (game frame)
  ;; Exercise the same gameplay entry point as live input.
  (let* ((aim (<= 135 frame 197))
         (yaw (if aim
                  (atan (- (game-enemy-x game) (game-x game))
                        (- (game-z game) (game-enemy-z game)))
                  0.0)))
    (step-game game (/ 1.0 60)
               (if (or (<= 1 frame 59) (<= 61 frame 73) (<= 198 frame 295)) 1 0) 0
               (/ (- yaw (game-yaw game)) 0.0025) 0
               aim (or (= frame 60) (= frame 296)))))

(defun desktop-loop (smoke timing)
  (let ((game (make-game))
        (mixer (make-mixer))
        (buffer (make-array (* 2 +audio-block+) :element-type 'single-float))
        (samples (make-array 360))
        (frame 0) (sample-count 0) last-title heard-warning mixed-combat
        (previous (get-internal-real-time)))
    (loop
      for start = (get-internal-real-time)
      for dt = (min 0.05 (seconds-since previous))
      for input = (lw-poll)
      until (or (logbitp 7 input) (and smoke (= frame 360)))
      do (setf previous start)
         (when (logbitp 6 input) (setf game (make-game)))
         (if smoke
             (advance-smoke-encounter game frame)
             (step-game game dt (input-axis input 0 1) (input-axis input 2 3)
                        (lw-mouse-x) (lw-mouse-y) (logbitp 4 input) (logbitp 5 input)))
         (when (member :warning (game-events game)) (setf heard-warning t))
         (let ((title (objective-title game)))
           (unless (equal last-title title) (lw-title title) (setf last-title title)))
         (fill-audio mixer game buffer)
         (when (> (mixer-combat mixer) 0.5) (setf mixed-combat t))
         (render-game game (and smoke (zerop frame)))
         (when (and timing (< sample-count (length samples)))
           (setf (aref samples sample-count) (* 1000 (seconds-since start)))
           (incf sample-count))
         (incf frame)
         (let ((remaining (- (/ 1d0 60) (seconds-since start))))
           (when (> remaining 0.001) (lw-delay (floor (* 1000 remaining))))))
    (when (and timing (plusp sample-count)) (print-frame-times samples sample-count))
    (when smoke
      (assert (= frame 360))
      (assert (game-gate-open game))
      (assert (zerop (game-enemy-health game)))
      (assert (eq :won (game-status game)))
      (assert heard-warning)
      (assert (plusp (mixer-cursor mixer)))
      (assert mixed-combat)
      (format t "Offscreen framebuffer, encounter completion and SDL dummy audio passed.~%"))))

(defvar *native-library* nil)

(defun packaged-main ()
  (let ((*native-library* (merge-pathnames "low-water-native.so" (truename "/proc/self/exe"))))
    (apply #'play (rest sb-ext:*posix-argv*))))

(defun play (&rest arguments)
  (unless (every (lambda (argument) (member argument '("--smoke" "--timing") :test #'equal))
                 arguments)
    (error "Usage: sbcl --script launch.lisp [--smoke] [--timing]"))
  (let* ((smoke (member "--smoke" arguments :test #'equal))
         (timing (or smoke (member "--timing" arguments :test #'equal)))
         (library (or *native-library*
                      (asdf:system-relative-pathname "low-water" "build/low-water-native.so"))))
    (unless (probe-file library) (error "Run make before launching Low Water."))
    (sb-alien:load-shared-object library)
    ;; Native graphics drivers assume the default C floating-point environment.
    (sb-int:with-float-traps-masked (:invalid :divide-by-zero :overflow :underflow :inexact)
      (when (zerop (lw-open (if smoke 1 0))) (error "Unable to start Low Water."))
      (unwind-protect (desktop-loop smoke timing) (lw-close)))))
