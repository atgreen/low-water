;; Headless route simulation: the make smoke autopilot without rendering.
;; Headless smoke-route simulation: same autopilot as make smoke, no rendering.
(load (merge-pathnames "../bootstrap.lisp" *load-truename*))
(load-low-water-system "low-water/desktop")
(in-package #:low-water)
(let ((game (make-game)) (playback (make-route-playback)) (frame 0) (low 100)
      (sector -1) (damage 0) (health 100))
  (loop while (and (eq (game-status game) :playing) (< frame 40000))
        do (if (zerop (game-sector-index game))
               (advance-smoke-encounter game frame)
               (advance-smoke-route game playback))
           (when (< (game-health game) health) (incf damage (- health (game-health game))))
           (setf health (game-health game))
           (setf low (min low (game-health game)))
           (when (/= sector (game-sector-index game))
             (setf sector (game-sector-index game))
             (format t "frame ~5D enter sector ~D health ~D~%" frame sector (game-health game)))
           (incf frame))
  (format t "player ~,2F ~,2F phase ~A gate ~A~%" (game-x game) (game-z game) (game-finale-phase game) (game-gate-open game)) (dolist (m (game-machines game)) (when (plusp (machine-health m)) (format t "  ~A ~,2F ~,2F d~A mode ~A~%" (machine-kind m) (machine-x m) (machine-z m) (machine-delay m) (machine-mode m))))
  (format t "RESULT ~A at frame ~D sector ~D lowest health ~D total damage ~D alive ~D~%"
          (game-status game) frame (game-sector-index game) low damage
          (count-if (lambda (m) (plusp (machine-health m))) (game-machines game))))
