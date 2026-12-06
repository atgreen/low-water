(in-package #:low-water)

(sb-alien:define-alien-routine lw-open sb-alien:int
  (smoke sb-alien:int) (requested-interval sb-alien:int))
(sb-alien:define-alien-routine lw-close sb-alien:void)
(sb-alien:define-alien-routine lw-poll sb-alien:int)
(sb-alien:define-alien-routine lw-window-events sb-alien:unsigned-int)
(sb-alien:define-alien-routine lw-print-graphics-info sb-alien:void)
(sb-alien:define-alien-routine lw-mouse-x sb-alien:float)
(sb-alien:define-alien-routine lw-mouse-y sb-alien:float)
(sb-alien:define-alien-routine lw-begin sb-alien:void
  (x sb-alien:float) (z sb-alien:float) (yaw sb-alien:float) (pitch sb-alien:float))
(sb-alien:define-alien-routine lw-box sb-alien:void
  (x sb-alien:float) (y sb-alien:float) (z sb-alien:float)
  (width sb-alien:float) (height sb-alien:float) (depth sb-alien:float)
  (material sb-alien:int))
(sb-alien:define-alien-routine lw-hud sb-alien:void
  (health sb-alien:int) (flash sb-alien:int)
  (objective sb-alien:c-string) (prompt sb-alien:c-string))
(sb-alien:define-alien-routine lw-hud-ok sb-alien:int)
(sb-alien:define-alien-routine lw-scene-ok sb-alien:int)
(sb-alien:define-alien-routine lw-present sb-alien:int)
(sb-alien:define-alien-routine lw-ticks-ns sb-alien:unsigned-long-long)
(sb-alien:define-alien-routine lw-delay-ns sb-alien:void (delay sb-alien:unsigned-long-long))
(sb-alien:define-alien-routine lw-audio-queued sb-alien:int)
(sb-alien:define-alien-routine lw-audio-push sb-alien:int
  (pcm sb-alien:system-area-pointer) (bytes sb-alien:int))

(defun draw-block (block)
  (lw-box (float (world-box-x block) 1.0) (float (world-box-y block) 1.0)
          (float (world-box-z block) 1.0) (float (world-box-width block) 1.0)
          (float (world-box-height block) 1.0) (float (world-box-depth block) 1.0)
          (world-box-material block)))

(defun mission-hud (game)
  (case (game-status game)
    (:won (values "EVACUATION CHANNEL OPEN" "R  RESTART"))
    (:lost (values "SIGNAL LOST"
                   (if (game-checkpoint game) "R  RETRY CHECKPOINT" "R  RESTART")))
    (otherwise
     (values (if (game-gate-open game) "REACH EVACUATION CONTROL" "DRAIN THE INTAKE")
             (case (available-panel game)
               (:gate "E  CYCLE FLOODGATE")
               (:evacuation "E  OPEN CHANNEL")
               (otherwise (if (plusp (game-checkpoint-message-time game))
                              "CHECKPOINT SET" "")))))))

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
  (multiple-value-bind (objective prompt) (mission-hud game)
    (lw-hud (max 0 (game-health game)) (if (> (game-shot-time game) 0.18) 1 0)
            objective prompt))
  (when (and check-scene (zerop (lw-hud-ok)))
    (error "OpenGL framebuffer did not show the mission objective.")))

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
  (let* ((aim (<= 135 frame 197))
         (yaw (if aim
                  (atan (- (game-enemy-x game) (game-x game))
                        (- (game-z game) (game-enemy-z game)))
                  0.0)))
    (step-game game (/ 1.0 60)
               (if (or (<= 1 frame 59) (<= 61 frame 73) (<= 198 frame 295)) 1 0) 0
               (/ (- yaw (game-yaw game)) 0.0025) 0
               aim (or (= frame 60) (= frame 296)))))

(defun run-frames (smoke timing vsync gc-count)
  (let ((game (make-game))
        (mixer (make-mixer))
        (buffer (make-array (* 2 +audio-block+) :element-type 'single-float))
        (samples (when timing (map-into (make-array +timing-capacity+) #'make-frame-sample)))
        (frame 0) (sample-count 0) heard-warning mixed-combat
        (previous (lw-ticks-ns)))
    (loop
      for start = (lw-ticks-ns)
      for gc-start = sb-ext:*gc-run-time*
      for collections-start = (aref gc-count 0)
      for dt = (min 0.05d0 (/ (- start previous) 1000000000d0))
      for input = (lw-poll)
      until (or (logbitp 7 input) (and smoke (= frame 360)))
      do (setf previous start)
         (when (logbitp 6 input) (setf game (retry-game game)))
         (if smoke
             (advance-smoke-encounter game frame)
             (step-game game dt (input-axis input 0 1) (input-axis input 2 3)
                        (lw-mouse-x) (lw-mouse-y) (logbitp 4 input) (logbitp 5 input)))
         (when (member :warning (game-events game)) (setf heard-warning t))
         (let* ((updated (when timing (lw-ticks-ns)))
                (mixed (progn
                         (fill-audio mixer game buffer)
                         (when (> (mixer-combat mixer) 0.5) (setf mixed-combat t))
                         (when timing (lw-ticks-ns))))
                (drawn (progn
                         (render-game game (and smoke (zerop frame)))
                         (when timing (lw-ticks-ns))))
                (presented (progn
                             (when (zerop (lw-present))
                               (error "SDL failed to swap the OpenGL window."))
                             (lw-ticks-ns))))
           (unless vsync (pace-frame start presented))
           (when (and timing (>= frame +timing-warmup+))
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
                     (* (- sb-ext:*gc-run-time* gc-start)
                        (/ 1000000000 internal-time-units-per-second)))
               (incf sample-count))))
         (incf frame))
    (when timing (print-frame-times samples sample-count vsync))
    (when smoke
      (assert (= frame 360))
      (assert (= sample-count (- frame +timing-warmup+)))
      (assert (game-gate-open game))
      (assert (zerop (game-enemy-health game)))
      (assert (eq :won (game-status game)))
      (assert heard-warning)
      (assert (plusp (mixer-cursor mixer)))
      (assert mixed-combat)
      (format t "Offscreen framebuffer, encounter completion and SDL dummy audio passed.~%"))))

(defun desktop-loop (smoke timing vsync)
  (let* ((gc-count (vector 0))
         (hook (lambda () (incf (aref gc-count 0)))))
    (when timing (push hook sb-ext:*after-gc-hooks*))
    (unwind-protect (run-frames smoke timing vsync gc-count)
      (when timing
        (setf sb-ext:*after-gc-hooks* (remove hook sb-ext:*after-gc-hooks*))))))

(defvar *native-library* nil)

(defun packaged-main ()
  (let ((*native-library* (merge-pathnames "low-water-native.so" (truename "/proc/self/exe"))))
    (apply #'play (rest sb-ext:*posix-argv*))))

(defun play (&rest arguments)
  (unless (every (lambda (argument) (member argument '("--smoke" "--timing" "--vsync" "--no-vsync") :test #'equal))
                 arguments)
    (error "Usage: sbcl --script launch.lisp [--smoke] [--timing] [--vsync | --no-vsync]"))
  (when (and (member "--vsync" arguments :test #'equal)
             (member "--no-vsync" arguments :test #'equal))
    (error "Choose either --vsync or --no-vsync."))
  (when (and (member "--smoke" arguments :test #'equal)
             (member "--vsync" arguments :test #'equal))
    (error "Offscreen smoke checks require software pacing for the audio clock."))
  (let* ((smoke (member "--smoke" arguments :test #'equal))
         (timing (or smoke (member "--timing" arguments :test #'equal)))
         (library (or *native-library*
                      (asdf:system-relative-pathname "low-water" "build/low-water-native.so"))))
    (unless (probe-file library) (error "Run make before launching Low Water."))
    (sb-alien:load-shared-object library)
    ;; Native graphics drivers assume the default C floating-point environment.
    (sb-int:with-float-traps-masked (:invalid :divide-by-zero :overflow :underflow :inexact)
      (let* ((requested-interval (if (member "--vsync" arguments :test #'equal) 1 0))
             (platform (lw-open (if smoke 1 0) requested-interval)))
        (when (zerop platform) (error "Unable to start Low Water."))
        (unwind-protect
             (progn
               (when timing (lw-print-graphics-info))
               (desktop-loop smoke timing (= platform 2)))
          (lw-close))))))
