;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(in-package #:low-water)

;;; Campaign progress: which missions are unlocked, best times, the chosen
;;; difficulty, and the music and effects volumes (0 to 10). Stored as a small readable plist under the XDG data directory.

(defstruct progress
  (unlocked 1)
  (best (make-list (length *missions*) :initial-element nil))
  (difficulty :standard)
  ;; Most salvage caches found in each mission, and the upgrades earned.
  (caches (make-list (length *missions*) :initial-element 0))
  (upgrades nil)
  (music-volume 10) (effects-volume 10))

(defun progress-path ()
  (uiop:xdg-data-home "low-water/progress.lisp"))

(defun load-progress (&optional (path (progress-path)))
  "Read saved progress, or fresh progress if the file is missing or unreadable."
  (or (ignore-errors
       (with-open-file (in path :if-does-not-exist nil)
         (when in
           (let* ((*read-eval* nil)
                  (plist (with-standard-io-syntax (let ((*read-eval* nil)) (read in))))
                  (unlocked (getf plist :unlocked 1))
                  (best (getf plist :best))
                  (caches (getf plist :caches))
                  (upgrades (getf plist :upgrades))
                  (difficulty (getf plist :difficulty :standard))
                  (music (getf plist :music-volume 10))
                  (effects (getf plist :effects-volume 10)))
             (make-progress
              :unlocked (if (integerp unlocked) (max 1 (min unlocked (length *missions*))) 1)
              :best (loop for i below (length *missions*)
                          for time = (and (listp best) (nth i best))
                          collect (and (realp time) (plusp time) (float time 1d0)))
              :difficulty (if (assoc difficulty *difficulties*) difficulty :standard)
              :caches (loop for i below (length *missions*)
                            for n = (and (listp caches) (nth i caches))
                            collect (if (and (integerp n) (<= 0 n 99)) n 0))
              :music-volume (if (and (integerp music) (<= 0 music 10)) music 10)
              :effects-volume (if (and (integerp effects) (<= 0 effects 10)) effects 10)
              :upgrades (remove-if-not (lambda (u) (find u *missions* :key #'mission-upgrade))
                                       (if (listp upgrades) upgrades nil)))))))
      (make-progress)))

(defun save-progress (progress &optional (path (progress-path)))
  "Write PROGRESS atomically. Failures are reported but never stop the game."
  (handler-case
      (let ((temporary (make-pathname :type "tmp" :defaults path)))
        (ensure-directories-exist path)
        (with-open-file (out temporary :direction :output :if-exists :supersede)
          (with-standard-io-syntax
            (let ((*print-readably* nil))
              (prin1 (list :unlocked (progress-unlocked progress)
                           :best (progress-best progress)
                           :difficulty (progress-difficulty progress)
                           :caches (progress-caches progress)
                           :upgrades (progress-upgrades progress)
                           :music-volume (progress-music-volume progress)
                           :effects-volume (progress-effects-volume progress))
                     out))))
        (rename-file temporary path)
        t)
    (error (condition)
      (warn "Could not save progress to ~A: ~A" path condition)
      nil)))

(defun record-mission (progress mission seconds &optional (caches 0))
  "Note a completed MISSION in SECONDS with CACHES salvage caches found: keep the
best time, unlock the next, and grant the mission's upgrade if every cache was
found. Returns true if this run set a new best time."
  (setf (nth mission (progress-caches progress)) (max caches (nth mission (progress-caches progress))))
  (let ((m (aref *missions* mission)))
    (when (and (plusp (mission-cache-count m)) (>= caches (mission-cache-count m)))
      (pushnew (mission-upgrade m) (progress-upgrades progress))))
  (let* ((best (nth mission (progress-best progress)))
         (record (or (null best) (< seconds best))))
    (when record
      (setf (nth mission (progress-best progress)) (float seconds 1d0)))
    (setf (progress-unlocked progress)
          (min (length *missions*) (max (progress-unlocked progress) (+ mission 2))))
    record))

(defun mission-unlocked-p (progress index)
  (and (< index (progress-unlocked progress)) (mission-playable-p index)))
