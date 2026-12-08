;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

;;;; Post-process Gloopy renders into the game's music assets.
;;;;
;;;;   sbcl --script tools/score-post.lisp <render-dir> <assets/music>
;;;;
;;;; tools/render-score.sh calls this after Gloopy has written:
;;;;   <render-dir>/<project>/*.wav one render per stem group of a looped mission cue
;;;;   <render-dir>/title.wav       the title mix (two passes of the loop)
;;;;   <render-dir>/victory.wav     stingers project, beats 0-16
;;;;   <render-dir>/defeat.wav      stingers project, beats 20-28
;;;;   <render-dir>/credits.wav     the campaign ending
;;;;
;;;; Gloopy 0.6.1 renders 44.1 kHz 24-bit stereo with a 2 s tail. The game runs
;;;; at 48 kHz, so this sums the mission tracks into exploration/tension/combat
;;;; stems by name prefix, cuts the second pass of each looped cue (its start
;;;; already carries the reverb and delay tails of the first pass, so the loop
;;;; point is seamless), resamples with a windowed-sinc polyphase filter, sets
;;;; levels and writes 16-bit stereo WAVs with TPDF dither.

(defpackage #:low-water-score-post (:use #:cl))
(in-package #:low-water-score-post)

(deftype buffer () '(simple-array single-float (*)))

(defconstant +in-rate+ 44100)
(defconstant +out-rate+ 48000)
(defconstant +up+ 160)    ; 48000/44100 = 160/147
(defconstant +down+ 147)
(defconstant +half+ 24)   ; filter half-width in input samples

;;; ------------------------------------------------------------------
;;; WAV input (PCM 16/24-bit) and output (16-bit)

(defun read-bytes (path)
  (with-open-file (in path :element-type '(unsigned-byte 8))
    (let ((data (make-array (file-length in) :element-type '(unsigned-byte 8))))
      (read-sequence data in)
      data)))

(defun u32 (data i) (logior (aref data i) (ash (aref data (+ i 1)) 8) (ash (aref data (+ i 2)) 16) (ash (aref data (+ i 3)) 24)))
(defun u16 (data i) (logior (aref data i) (ash (aref data (+ i 1)) 8)))

(defun read-wav (path)
  "Return (values left right rate) as single-float buffers."
  (let ((data (read-bytes path)) (i 12) channels rate bits start size)
    (declare (type (simple-array (unsigned-byte 8) (*)) data))
    (loop while (< (+ i 8) (length data))
          do (let ((id (map 'string #'code-char (subseq data i (+ i 4)))) (n (u32 data (+ i 4))))
               (cond ((string= id "fmt ")
                      (setf channels (u16 data (+ i 10)) rate (u32 data (+ i 12)) bits (u16 data (+ i 22))))
                     ((string= id "data") (setf start (+ i 8) size n)))
               (incf i (+ 8 n (logand n 1)))))
    (assert (and start (member bits '(16 24)) (member channels '(1 2))) () "Unsupported WAV ~A" path)
    (let* ((width (/ bits 8)) (frame (* width channels))
           (frames (floor (min size (- (length data) start)) frame))
           (left (make-array frames :element-type 'single-float))
           (right (make-array frames :element-type 'single-float))
           (scale (if (= bits 24) (/ 1.0 8388608.0) (/ 1.0 32768.0))))
      (flet ((sample (offset)
               (let ((v (if (= bits 24)
                            (logior (aref data offset) (ash (aref data (+ offset 1)) 8) (ash (aref data (+ offset 2)) 16))
                            (u16 data offset)))
                     (top (if (= bits 24) #x800000 #x8000)))
                 (* scale (if (>= v top) (- v (* 2 top)) v)))))
        (dotimes (f frames)
          (let ((o (+ start (* f frame))))
            (setf (aref left f) (sample o)
                  (aref right f) (if (= channels 2) (sample (+ o width)) (aref left f))))))
      (values left right rate))))

(defun write-wav (path left right)
  (declare (type buffer left right))
  (ensure-directories-exist path)
  (let* ((frames (length left)) (bytes (* 4 frames))
         (out (make-array (+ 44 bytes) :element-type '(unsigned-byte 8)))
         (state 2463534242))
    (declare (type (unsigned-byte 32) state))
    (flet ((put (i value n) (dotimes (k n) (setf (aref out (+ i k)) (ldb (byte 8 (* 8 k)) value))))
           (tag (i s) (loop for c across s for k from 0 do (setf (aref out (+ i k)) (char-code c))))
           (rand ()
             (setf state (logand #xffffffff (logxor state (ash state 13)))
                   state (logxor state (ash state -17))
                   state (logand #xffffffff (logxor state (ash state 5))))
             (/ state 4294967296.0)))
      (tag 0 "RIFF") (put 4 (+ 36 bytes) 4) (tag 8 "WAVEfmt ") (put 16 16 4)
      (put 20 1 2) (put 22 2 2) (put 24 +out-rate+ 4) (put 28 (* 4 +out-rate+) 4) (put 32 4 2) (put 34 16 2)
      (tag 36 "data") (put 40 bytes 4)
      (dotimes (f frames)
        (loop for channel in (list left right) for c from 0
              do (let* ((x (+ (* 32767.0 (aref channel f)) (- (rand) (rand))))
                        (v (max -32768 (min 32767 (round x)))))
                   (put (+ 44 (* 4 f) (* 2 c)) (logand v #xffff) 2)))))
    (with-open-file (s path :direction :output :element-type '(unsigned-byte 8) :if-exists :supersede)
      (write-sequence out s))
    path))

;;; ------------------------------------------------------------------
;;; Resampling 44.1 kHz -> 48 kHz

(defun bessel-i0 (x)
  (loop with sum = 1d0 with term = 1d0
        for k from 1 to 40
        do (setf term (* term (expt (/ x (* 2 k)) 2))) (incf sum term)
        finally (return sum)))

(defparameter *phases*
  ;; Kaiser-windowed sinc, cutoff 20.5 kHz, one row of taps per output phase.
  (let ((table (make-array (* +up+ 2 +half+) :element-type 'single-float))
        (fc (/ 20500d0 +in-rate+)) (beta 8.6d0))
    (dotimes (p +up+ table)
      (let ((frac (/ p (float +up+ 1d0))))
        (dotimes (m (* 2 +half+))
          (let* ((x (+ frac (- (1- +half+) m)))          ; t - j for j = i - (half-1) + m
                 (r (/ x +half+))
                 (window (if (< (abs r) 1d0) (/ (bessel-i0 (* beta (sqrt (- 1d0 (* r r))))) (bessel-i0 beta)) 0d0))
                 (sinc (if (< (abs x) 1d-12) 1d0 (/ (sin (* pi 2 fc x)) (* pi 2 fc x)))))
            (setf (aref table (+ (* p 2 +half+) m)) (float (* 2 fc sinc window) 1.0))))))))

(defun resample (input start frames)
  "Resample INPUT (44.1 kHz) from input sample START into FRAMES samples at 48 kHz."
  (declare (type buffer input) (type fixnum start frames) (optimize (speed 3) (safety 0)))
  (let ((out (make-array frames :element-type 'single-float))
        (table *phases*) (n (length input)) (width (* 2 +half+)))
    (declare (type buffer table out) (type fixnum n width))
    (dotimes (k frames out)
      (multiple-value-bind (whole phase) (floor (* k +down+) +up+)
        (declare (type fixnum whole phase))
        (let ((j0 (- (+ start whole) (1- +half+))) (base (* phase width)) (acc 0.0))
          (declare (type fixnum j0 base) (type single-float acc))
          (dotimes (m width)
            (let ((j (+ j0 m)))
              (when (< -1 j n)
                (incf acc (* (aref input j) (aref table (+ base m)))))))
          (setf (aref out k) acc))))))

;;; ------------------------------------------------------------------
;;; Cues

(defun add-into (sum x)
  (declare (type buffer sum x))
  (dotimes (i (min (length sum) (length x)) sum) (incf (aref sum i) (aref x i))))

(defun peak (&rest buffers)
  (loop for b in buffers maximize (loop for x across b maximize (abs x))))

(defun rms-db (&rest buffers)
  (let ((sum 0d0) (n 0))
    (dolist (b buffers) (loop for x across b do (incf sum (* x x)) (incf n)))
    (* 10 (log (max 1d-20 (/ sum n)) 10))))

(defun scale! (gain &rest buffers)
  (dolist (b buffers) (dotimes (i (length b)) (setf (aref b i) (* gain (aref b i))))))

(defun fade-out! (seconds &rest buffers)
  (dolist (b buffers)
    (let* ((n (length b)) (len (min n (round (* seconds +out-rate+)))))
      (dotimes (i len)
        (let ((x (/ (float i) len)))
          (setf (aref b (- n 1 i)) (* (aref b (- n 1 i)) x x)))))))

(defun seam (left right)
  "Loop-point jump relative to the cue's median sample-to-sample step."
  (let* ((n (length left))
         (jump (max (abs (- (aref left 0) (aref left (1- n)))) (abs (- (aref right 0) (aref right (1- n))))))
         (steps (sort (loop for i from 1 below n by 97 collect (abs (- (aref left i) (aref left (1- i))))) #'<)))
    (values jump (nth (floor (length steps) 2) steps) (car (last steps)))))

(defconstant +seam+ 2400 "Loop-end crossfade in output frames (50 ms; a multiple of 160).")

(defun loop-cue (left right beats beat-in beat-out)
  "Cut the second pass of a twice-rendered loop of BEATS beats (BEAT-IN samples
per beat at 44.1 kHz, BEAT-OUT at 48 kHz) and resample it. The last 50 ms
cross-fade into the end of the first pass, which leads sample-exactly into the
loop start; sfizz starts unison oscillators at random phases, so sustained
notes would otherwise not line up across the loop point."
  (let* ((frames (* beats beat-out))
         (seam-in (/ (* (- frames +seam+) +down+) +up+)))
    (flet ((cut (channel)
             (let ((loop (resample channel (* beats beat-in) frames))
                   (lead (resample channel seam-in +seam+)))
               (dotimes (i +seam+ loop)
                 (let* ((w (* 0.5 (- 1.0 (cos (/ (* pi i) +seam+)))))
                        (k (+ i (- frames +seam+))))
                   (setf (aref loop k) (float (+ (* (- 1.0 w) (aref loop k)) (* w (aref lead i))) 1.0)))))))
      (values (cut left) (cut right)))))

(defun db (x) (* 20 (log (max x 1e-9) 10)))

(defparameter *loops*
  ;; project, beats per loop, samples per beat at 44.1 kHz and at 48 kHz
  '(("mission" 64 29400 32000)     ; Intake Station, 90 BPM, 16 bars
    ("tidal" 32 36750 40000)       ; Tidal Locks, 72 BPM, 8 bars
    ("storm" 48 22050 24000)       ; Storm Deck, 120 BPM, 12 bars
    ("core" 32 26460 28800)))      ; Control Core, 100 BPM, 8 bars (plus a boss layer)

(defparameter *stem-names* '(("explore" . "exploration") ("tension" . "tension") ("combat" . "combat") ("boss" . "boss")))

(defun process-loop (render out project beats beat-in beat-out report)
  "Sum PROJECT's per-group renders into stems, cut and resample the second pass,
and scale them together so the louder of the full mixes peaks at 0.85."
  (let ((groups nil))
    (dolist (path (directory (merge-pathnames (format nil "~A/*.wav" project) render)))
      (let* ((name (pathname-name path))
             (slug (subseq name (1+ (position #\- name))))
             (stem (find-if (lambda (g) (eql 0 (search (car g) slug))) *stem-names*)))
        (unless stem (error "~A track ~A has no stem prefix" project name))
        (multiple-value-bind (l r rate) (read-wav path)
          (assert (= rate +in-rate+))
          (format t "  ~28A -> ~8A RMS ~6,1F dB  peak ~6,1F dB~%" name (car stem) (rms-db l r) (db (peak l r)))
          (let ((entry (assoc (car stem) groups :test #'string=)))
            (if entry
                (progn (add-into (second entry) l) (add-into (third entry) r))
                (push (list (car stem) l r) groups))))))
    (let* ((cut (loop for (name l r) in groups
                      collect (multiple-value-bind (a b) (loop-cue l r beats beat-in beat-out) (list name a b))))
           (frames (length (second (first cut))))
           (mixes (loop for top in '("combat" "boss")
                        when (assoc top cut :test #'string=)
                          collect (let ((l (make-array frames :element-type 'single-float :initial-element 0.0))
                                        (r (make-array frames :element-type 'single-float :initial-element 0.0)))
                                    (dolist (c cut)
                                      (when (member (first c) (list "explore" "tension" top) :test #'string=)
                                        (add-into l (second c)) (add-into r (third c))))
                                    (list top l r))))
           (gain (/ 0.85 (loop for (nil l r) in mixes maximize (peak l r)))))
      (dolist (c cut)
        (scale! gain (second c) (third c))
        (write-wav (merge-pathnames (format nil "~A-~A.wav" project (cdr (assoc (first c) *stem-names* :test #'string=))) out)
                   (second c) (third c))
        (push (list (format nil "~A ~A" project (first c)) (second c) (third c)) report))
      (dolist (m mixes)
        (scale! gain (second m) (third m))
        (push (list (format nil "~A full mix (~A)" project (first m)) (second m) (third m)) report))
      report)))

(defun main (render-dir out-dir)
  (let ((render (uiop-dir render-dir)) (out (uiop-dir out-dir)) (report nil))
    ;; Looped mission cues, each rendered twice per stem group.
    (loop for (project beats beat-in beat-out) in *loops*
          when (probe-file (merge-pathnames (format nil "~A/" project) render))
            do (setf report (process-loop render out project beats beat-in beat-out report)))
    ;; Title: 16 bars at 72 BPM, rendered twice.
    (when (probe-file (merge-pathnames "title.wav" render))
      (multiple-value-bind (l r) (read-wav (merge-pathnames "title.wav" render))
        (multiple-value-bind (a b) (loop-cue l r 64 36750 40000)
          (scale! (/ 0.8 (peak a b)) a b)
          (write-wav (merge-pathnames "title.wav" out) a b)
          (push (list "title" a b) report))))
    ;; One-shots with a fade at the end: stingers and the campaign ending.
    (loop for (name seconds fade target) in '(("victory" 10.5 1.8 0.88) ("defeat" 4.6 1.2 0.8) ("credits" 42.5 2.5 0.88))
          when (probe-file (merge-pathnames (format nil "~A.wav" name) render))
            do (multiple-value-bind (l r) (read-wav (merge-pathnames (format nil "~A.wav" name) render))
                 (let* ((frames (min (round (* seconds +out-rate+)) (floor (* (length l) +up+) +down+)))
                        (a (resample l 0 frames)) (b (resample r 0 frames)))
                   (fade-out! fade a b)
                   (scale! (/ target (peak a b)) a b)
                   (write-wav (merge-pathnames (format nil "~A.wav" name) out) a b)
                   (push (list name a b) report))))
    (format t "~%~34A ~8A ~9A ~8A ~A~%" "cue" "seconds" "peak dB" "RMS dB" "loop seam (jump / median step / max step)")
    (dolist (entry (reverse report))
      (destructuring-bind (name l r) entry
        (multiple-value-bind (jump median biggest) (seam l r)
          (format t "~34A ~8,2F ~9,2F ~8,2F ~,4F / ~,4F / ~,4F~%" name (/ (length l) (float +out-rate+))
                  (db (peak l r)) (rms-db l r) jump median biggest))))))

(defun uiop-dir (string)
  (let ((s (if (char= (char string (1- (length string))) #\/) string (concatenate 'string string "/"))))
    (pathname s)))

(let ((args (last sb-ext:*posix-argv* 2))) (main (first args) (second args)))
