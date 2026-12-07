(in-package #:low-water)

;;; Campaign progress: which missions are unlocked, best times, and the chosen
;;; difficulty. Stored as a small readable plist under the XDG data directory.

(defstruct progress
  (unlocked 1)
  (best (make-list (length *missions*) :initial-element nil))
  (difficulty :standard))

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
                  (difficulty (getf plist :difficulty :standard)))
             (make-progress
              :unlocked (if (integerp unlocked) (max 1 (min unlocked (length *missions*))) 1)
              :best (loop for i below (length *missions*)
                          for time = (and (listp best) (nth i best))
                          collect (and (realp time) (plusp time) (float time 1d0)))
              :difficulty (if (assoc difficulty *difficulties*) difficulty :standard))))))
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
                           :difficulty (progress-difficulty progress))
                     out))))
        (rename-file temporary path)
        t)
    (error (condition)
      (warn "Could not save progress to ~A: ~A" path condition)
      nil)))

(defun record-mission (progress mission seconds)
  "Note a completed MISSION in SECONDS: keep the best time and unlock the next.
Returns true if this run set a new best time."
  (let* ((best (nth mission (progress-best progress)))
         (record (or (null best) (< seconds best))))
    (when record
      (setf (nth mission (progress-best progress)) (float seconds 1d0)))
    (setf (progress-unlocked progress)
          (min (length *missions*) (max (progress-unlocked progress) (+ mission 2))))
    record))

(defun mission-unlocked-p (progress index)
  (and (< index (progress-unlocked progress)) (mission-playable-p index)))
