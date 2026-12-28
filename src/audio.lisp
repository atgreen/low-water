;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

;;;; Low Water audio: the Gloopy-rendered score, synthesized effects and
;;;; ambience, and the runtime mixer.
;;;;
;;;; Music is composed in Gloopy (music/) and rendered into assets/music/ by
;;;; tools/render-score.sh. Those WAVs are read here at load time, so a saved
;;;; image carries them and the game never needs Gloopy. Sound effects and the
;;;; per-sector ambience beds are synthesized below, also at load time.

(in-package #:low-water)

;;; ------------------------------------------------------------------
;;; Timing

(defconstant +sample-rate+ 48000)
(defconstant +beat-length+ 32000 "Samples per beat of the mission cue (90 BPM).")
(defconstant +bar-length+ (* 4 +beat-length+))
(defconstant +mission-bars+ 16)
(defconstant +phrase-length+ (* +mission-bars+ +bar-length+) "Mission loop length in frames.")
(defconstant +audio-block+ 512)
(defconstant +ambience-length+ (* 10 +sample-rate+))

(deftype sample-buffer () '(simple-array single-float (*)))
(deftype pcm16 () "Music and ambience are kept as 16-bit PCM to halve their memory." '(simple-array (signed-byte 16) (*)))
(defconstant +pcm-scale+ (/ 1.0 32768.0))

(defun to-pcm16 (buffer)
  (let ((out (make-array (length buffer) :element-type '(signed-byte 16))))
    (dotimes (i (length buffer) out)
      (setf (aref out i) (max -32768 (min 32767 (round (* 32768.0 (aref buffer i)))))))))

#+sbcl (declaim (sb-ext:muffle-conditions sb-ext:compiler-note))

(defun make-buffer (n) (make-array n :element-type 'single-float :initial-element 0.0))
(defun sec (seconds) (max 0 (round (* seconds +sample-rate+))))
(defun midi-frequency (note) (float (* 440d0 (expt 2d0 (/ (- note 69) 12d0))) 1.0))

(defvar *audio-random* (seeded-random-state 1859))
(defmacro with-seed ((seed) &body body)
  `(let ((*audio-random* (seeded-random-state ,seed))) ,@body))
(defun rnd (lo hi)
  (let ((lo (float lo 1.0)) (hi (float hi 1.0)))
    (if (>= lo hi) lo (+ lo (random (- hi lo) *audio-random*)))))
(defun rnd-seed () (random 1000000 *audio-random*))

;;; ------------------------------------------------------------------
;;; DSP building blocks

(#+sbcl sb-ext:defglobal #-sbcl defparameter **sine** (make-array 4097 :element-type 'single-float :initial-element 0.0))
(declaim (type sample-buffer **sine**))
(dotimes (i 4097) (setf (aref **sine** i) (float (sin (/ (* 2 pi i) 4096)) 1.0)))

(declaim (inline tsin))
(defun tsin (phase)
  "Sine of PHASE in cycles, for -16 < PHASE < 900."
  (declare (type single-float phase) (optimize (speed 3) (safety 0)))
  (let* ((x (* (+ phase 16.0) 4096.0))
         (i (truncate (the (single-float 0.0 4.0e6) x)))
         (f (- x (float i 1.0)))
         (j (logand i 4095))
         (tab **sine**))
    (+ (aref tab j) (* f (- (aref tab (1+ j)) (aref tab j))))))

(defun seed-state (seed)
  (let ((s (logand (* (+ seed 7919) 2654435761) #xffffffff))) (if (zerop s) 1 s)))

(defmacro white! (state)
  "Advance a 32-bit xorshift STATE and return white noise in [-1, 1)."
  `(progn
     (setf ,state (logand #xffffffff (logxor ,state (ash ,state 13))))
     (setf ,state (logxor ,state (ash ,state -17)))
     (setf ,state (logand #xffffffff (logxor ,state (ash ,state 5))))
     (- (* (float ,state 1.0) 4.656613e-10) 1.0)))

(declaim (inline soft-clip blep-saw frac))
(defun soft-clip (x)
  (declare (type single-float x))
  (cond ((> x 3.0) 1.0) ((< x -3.0) -1.0)
        (t (let ((x2 (* x x))) (/ (* x (+ 27.0 x2)) (+ 27.0 (* 9.0 x2)))))))

(defun blep-saw (ph dt)
  (declare (type single-float ph dt))
  (let ((y (- (* 2.0 ph) 1.0)))
    (cond ((< ph dt) (let ((x (/ ph dt))) (- y (- (+ x x) (* x x) 1.0))))
          ((> ph (- 1.0 dt)) (let ((x (/ (- ph 1.0) dt))) (- y (+ (* x x) x x 1.0))))
          (t y))))

(defun frac (x) (declare (type single-float x)) (- x (ffloor x)))

(defun svf-coefficients (cutoff resonance)
  "TPT state-variable filter coefficients: (values k a1 a2 a3)."
  (declare (type single-float cutoff resonance))
  (let* ((fc (max 10.0 (min cutoff 19000.0)))
         (g (tan (* 3.1415927 (/ fc 48000.0))))
         (k (- 2.0 (* 2.0 (max 0.0 (min resonance 0.97)))))
         (a1 (/ 1.0 (+ 1.0 (* g (+ g k)))))
         (a2 (* g a1)))
    (values k a1 a2 (* g a2))))

(defmacro svf! (in ic1 ic2 a1 a2 a3)
  "Advance a TPT state-variable filter; returns the low-pass and band-pass outputs."
  (let ((v1 (gensym)) (v2 (gensym)) (v3 (gensym)))
    `(let* ((,v3 (- ,in ,ic2))
            (,v1 (+ (* ,a1 ,ic1) (* ,a2 ,v3)))
            (,v2 (+ ,ic2 (* ,a2 ,ic1) (* ,a3 ,v3))))
       (declare (type single-float ,v1 ,v2 ,v3))
       (setf ,ic1 (- (* 2.0 ,v1) ,ic1) ,ic2 (- (* 2.0 ,v2) ,ic2))
       (values ,v2 ,v1))))

;;; A track is a stereo scratch bus with reverb and delay sends.
(defstruct (track (:constructor %make-track (n l r rev dly)))
  (n 0 :type fixnum)
  (l (make-buffer 0) :type sample-buffer) (r (make-buffer 0) :type sample-buffer)
  (rev (make-buffer 0) :type sample-buffer) (dly (make-buffer 0) :type sample-buffer))

(defun make-track (n) (%make-track n (make-buffer n) (make-buffer n) (make-buffer n) (make-buffer n)))

(defmacro with-floats ((&rest vars) &body body)
  `(let ,(mapcar (lambda (v) `(,v (float ,v 1.0))) vars)
     (declare (type single-float ,@vars))
     ,@body))

(defmacro with-track ((track &key (gain 1.0) (pan 0.0) (rev 0.0) (dly 0.0)) &body body)
  "Bind the track's buses and constant-power pan gains for EMIT!, EMIT2! and ADVANCE!."
  `(let* ((%track ,track)
          (%l (track-l %track)) (%r (track-r %track))
          (%rv (track-rev %track)) (%dl (track-dly %track))
          (%n (track-n %track))
          (%g (float ,gain 1.0))
          (%p (max -1.0 (min 1.0 (float ,pan 1.0))))
          (%gl (* %g (sqrt (max 0.0 (- 1.0 %p)))))
          (%gr (* %g (sqrt (max 0.0 (+ 1.0 %p)))))
          (%gv (* %g (float ,rev 1.0)))
          (%gd (* %g (float ,dly 1.0))))
     (declare (type sample-buffer %l %r %rv %dl) (type fixnum %n)
              (type single-float %g %p %gl %gr %gv %gd)
              (ignorable %l %r %rv %dl %n %g %p %gl %gr %gv %gd))
     ,@body))

(defmacro emit! (i x)
  `(let ((%v ,x) (%i ,i))
     (declare (type single-float %v) (type fixnum %i))
     (incf (aref %l %i) (* %v %gl)) (incf (aref %r %i) (* %v %gr))
     (incf (aref %rv %i) (* %v %gv)) (incf (aref %dl %i) (* %v %gd))))

(defmacro emit2! (i xl xr)
  `(let ((%vl ,xl) (%vr ,xr) (%i ,i))
     (declare (type single-float %vl %vr) (type fixnum %i))
     (incf (aref %l %i) (* %vl %gl)) (incf (aref %r %i) (* %vr %gr))
     (let ((%m (* 0.5 (+ %vl %vr))))
       (incf (aref %rv %i) (* %m %gv)) (incf (aref %dl %i) (* %m %gd)))))

(defmacro advance! (i) `(progn (incf ,i) (when (>= ,i %n) (setf ,i 0))))

(defun render-tone (track start length f0 f1 &key (wave :sine) (gain 0.3) (pan 0.0) (rev 0.0) (dly 0.0)
                                                (attack 0.002) (decay 0.0) (release 0.02) (sweep 0.0)
                                                (fm-ratio 0.0) (fm-index 0.0) (fm-decay 0.0)
                                                (cutoff 0.0) (cutoff-end nil) (resonance 0.1)
                                                (vibrato-rate 0.0) (vibrato-depth 0.0)
                                                (tremolo-rate 0.0) (tremolo-depth 0.0) (drive 0.0) swell)
  "A pitched voice gliding from F0 to F1 (exponentially over LENGTH, or with time
constant SWEEP towards F1), optional FM, resonant low-pass and saturation."
  (declare (optimize (speed 3) (safety 0)))
  (let ((start (round start)) (total (max 1 (round length)))
        (kind (ecase wave (:sine 0) (:saw 1) (:square 2) (:tri 3)))
        (cutoff-end (float (or cutoff-end cutoff) 1.0)))
    (declare (type fixnum start total kind) (type single-float cutoff-end))
    (with-floats (f0 f1 attack decay release sweep fm-ratio fm-index fm-decay cutoff resonance
                  vibrato-rate vibrato-depth tremolo-rate tremolo-depth drive)
      (with-track (track :gain gain :pan pan :rev rev :dly dly)
        (let ((idx (mod start %n)) (ph 0.0) (pm 0.0) (dt 0.0) (dm 0.0)
              (ic1 0.0) (ic2 0.0) (a1 0.0) (a2 0.0) (a3 0.0)
              (att (max 1.0 (* attack 48000.0))) (rel (max 1.0 (* release 48000.0)))
              (dec-mul (if (> decay 0.0) (exp (/ -1.0 (* decay 48000.0))) 1.0))
              (fm-mul (if (> fm-decay 0.0) (exp (/ -1.0 (* fm-decay 48000.0))) 1.0))
              (level 1.0) (fm-level 1.0) (trem 1.0)
              (filter (> cutoff 0.0))
              (norm (if (> drive 0.0) (/ 1.0 (soft-clip (+ 1.0 drive))) 1.0)))
          (declare (type fixnum idx)
                   (type single-float ph pm dt dm ic1 ic2 a1 a2 a3 att rel dec-mul fm-mul level fm-level trem norm))
          (dotimes (s total)
            (declare (type fixnum s))
            (when (zerop (logand s 15))
              (let* ((tm (/ (float s 1.0) 48000.0))
                     (x (/ (float s 1.0) (float total 1.0)))
                     (f (if (> sweep 0.0)
                            (+ f1 (* (- f0 f1) (exp (- (/ tm sweep)))))
                            (* f0 (expt (/ f1 f0) x))))
                     (f (if (> vibrato-depth 0.0)
                            (* f (+ 1.0 (* vibrato-depth (tsin (frac (* vibrato-rate tm))))))
                            f)))
                (declare (type single-float tm x f))
                (setf dt (/ f 48000.0) dm (* dt fm-ratio)
                      trem (if (> tremolo-depth 0.0)
                               (- 1.0 (* tremolo-depth 0.5 (+ 1.0 (tsin (frac (* tremolo-rate tm))))))
                               1.0))
                (when filter
                  (multiple-value-bind (k b1 b2 b3)
                      (svf-coefficients (* cutoff (expt (/ cutoff-end cutoff) x)) resonance)
                    (declare (ignore k))
                    (setf a1 b1 a2 b2 a3 b3)))))
            (let* ((osc (case kind
                          (0 (tsin (+ ph (* fm-index fm-level (tsin pm)))))
                          (1 (blep-saw ph dt))
                          (2 (let ((p2 (+ ph 0.5))) (- (blep-saw ph dt) (blep-saw (if (>= p2 1.0) (- p2 1.0) p2) dt))))
                          (t (- (* 4.0 (abs (- ph 0.5))) 1.0))))
                   (y (if filter (values (svf! osc ic1 ic2 a1 a2 a3)) osc))
                   (y (if (> drive 0.0) (* norm (soft-clip (* y (+ 1.0 drive)))) y))
                   (env (* (min 1.0 (/ (float s 1.0) att)) level trem
                           (if (> (float s 1.0) (- (float total 1.0) rel)) (/ (float (- total s) 1.0) rel) 1.0)
                           (if swell (let ((x (/ (float s 1.0) (float total 1.0)))) (* x x)) 1.0))))
              (declare (type single-float osc y env))
              (emit! idx (* env y)))
            (setf level (* level dec-mul) fm-level (* fm-level fm-mul))
            (incf ph dt) (when (>= ph 1.0) (decf ph 1.0))
            (incf pm dm) (when (>= pm 1.0) (decf pm 1.0))
            (advance! idx)))))))

(defun render-noise (track start length &key (gain 0.3) (pan 0.0) (rev 0.0) (dly 0.0)
                                          (mode :lp) (f0 1000.0) (f1 nil) (resonance 0.2) (sweep 0.0)
                                          (attack 0.001) (decay 0.0) (release 0.02) swell
                                          (am-rate 0.0) (am-depth 0.0) (wander 0.0) brown
                                          (crackle 0.0) crackle-only stereo (seed (rnd-seed)))
  "Filtered white or brown noise with an envelope, optional smooth random
amplitude/cutoff motion (AM-RATE, WANDER) and sparse crackle impulses."
  (declare (optimize (speed 3) (safety 0)))
  (let* ((start (round start)) (total (max 1 (round length)))
         (kind (ecase mode (:lp 0) (:bp 1) (:hp 2)))
         (sl (seed-state seed)) (sr (seed-state (+ seed 7777))) (sm (seed-state (+ seed 31)))
         (f1 (float (or f1 f0) 1.0)))
    (declare (type fixnum start total kind) (type (unsigned-byte 32) sl sr sm) (type single-float f1))
    (with-floats (f0 resonance sweep attack decay release am-rate am-depth wander crackle)
      (with-track (track :gain gain :pan pan :rev rev :dly dly)
        (let ((idx (mod start %n))
              (l1 0.0) (l2 0.0) (r1 0.0) (r2 0.0) (k 2.0) (a1 0.0) (a2 0.0) (a3 0.0)
              (bl 0.0) (br 0.0) (cl 0.0) (cr 0.0)
              (am 0.5) (am-target 0.5) (am-timer 0)
              (am-period (if (> am-rate 0.0) (max 1 (round (/ 48000.0 am-rate))) 100000000))
              (am-coef (min 1.0 (/ (* 4.0 (max am-rate 0.05)) 48000.0)))
              (level 1.0) (dec (if (> decay 0.0) (exp (/ -1.0 (* decay 48000.0))) 1.0))
              (att (max 1.0 (* attack 48000.0))) (rel (max 1.0 (* release 48000.0)))
              (cprob (/ crackle 48000.0))
              (white-p (not crackle-only)))
          (declare (type fixnum idx am-timer am-period)
                   (type single-float l1 l2 r1 r2 k a1 a2 a3 bl br cl cr am am-target am-coef level dec att rel cprob))
          (dotimes (s total)
            (declare (type fixnum s))
            (when (zerop (logand s 15))
              (let* ((x (/ (float s 1.0) (float total 1.0)))
                     (fc (if (> sweep 0.0)
                             (+ f1 (* (- f0 f1) (exp (- (/ (/ (float s 1.0) 48000.0) sweep)))))
                             (* f0 (expt (/ f1 f0) x))))
                     (fc (if (> wander 0.0) (* fc (expt 2.0 (* wander (- (* 2.0 am) 1.0)))) fc)))
                (declare (type single-float x fc))
                (multiple-value-bind (kk b1 b2 b3) (svf-coefficients fc resonance)
                  (setf k kk a1 b1 a2 b2 a3 b3))))
            (when (> am-rate 0.0)
              (when (<= (decf am-timer) 0)
                (setf am-timer am-period am-target (* 0.5 (+ 1.0 (white! sm)))))
              (incf am (* am-coef (- am-target am))))
            (let ((nl (if white-p (white! sl) 0.0))
                  (nr (if (and stereo white-p) (white! sr) 0.0)))
              (declare (type single-float nl nr))
              (when brown
                (setf bl (+ (* 0.985 bl) (* 0.15 nl)) nl bl)
                (when stereo (setf br (+ (* 0.985 br) (* 0.15 nr)) nr br)))
              (when (> cprob 0.0)
                (when (< (* 0.5 (+ 1.0 (white! sm))) cprob) (setf cl (white! sm)))
                (when (and stereo (< (* 0.5 (+ 1.0 (white! sm))) cprob)) (setf cr (white! sm)))
                (incf nl (* 2.0 cl)) (incf nr (* 2.0 cr))
                (setf cl (* cl 0.55) cr (* cr 0.55)))
              (unless stereo (setf nr nl))
              (let* ((env (* (min 1.0 (/ (float s 1.0) att)) level
                             (if (> (float s 1.0) (- (float total 1.0) rel)) (/ (float (- total s) 1.0) rel) 1.0)
                             (if swell (let ((x (/ (float s 1.0) (float total 1.0)))) (* x x)) 1.0)
                             (if (> am-rate 0.0) (+ (- 1.0 am-depth) (* am-depth 2.0 am)) 1.0)))
                     (yl (multiple-value-bind (lo bd) (svf! nl l1 l2 a1 a2 a3)
                           (case kind (0 lo) (1 (* k bd)) (t (- nl (* k bd) lo)))))
                     (yr (if stereo
                             (multiple-value-bind (lo bd) (svf! nr r1 r2 a1 a2 a3)
                               (case kind (0 lo) (1 (* k bd)) (t (- nr (* k bd) lo))))
                             yl)))
                (declare (type single-float env yl yr))
                (emit2! idx (* env yl) (* env yr))))
            (setf level (* level dec))
            (advance! idx)))))))

(defun render-metal (track start length &key (base 420.0) (gain 0.2) (pan 0.0) (rev 0.0) (dly 0.0)
                                          (hp 7000.0) (resonance 0.2) (decay 0.05) (release 0.005))
  "Six inharmonic square oscillators through a high-pass: hats, rattles, clinks."
  (declare (optimize (speed 3) (safety 0)))
  (let ((start (round start)) (total (max 1 (round length)))
        (phases (make-buffer 6)) (incs (make-buffer 6)))
    (declare (type fixnum start total) (type sample-buffer phases incs))
    (with-floats (base hp resonance decay release)
      (loop for ratio in '(1.0 1.4471 1.617 1.9265 2.5028 2.6637) for i from 0
            do (setf (aref incs i) (/ (* base ratio) 48000.0) (aref phases i) (rnd 0 1)))
      (with-track (track :gain gain :pan pan :rev rev :dly dly)
        (multiple-value-bind (k a1 a2 a3) (svf-coefficients hp resonance)
          (declare (type single-float k a1 a2 a3))
          (let ((idx (mod start %n)) (ic1 0.0) (ic2 0.0) (level 1.0)
                (dec (exp (/ -1.0 (* (max decay 0.0005) 48000.0))))
                (rel (max 1.0 (* release 48000.0))))
            (declare (type fixnum idx) (type single-float ic1 ic2 level dec rel))
            (dotimes (s total)
              (let ((x 0.0))
                (declare (type single-float x))
                (dotimes (i 6)
                  (let ((p (+ (aref phases i) (aref incs i))))
                    (when (>= p 1.0) (decf p 1.0))
                    (setf (aref phases i) p)
                    (incf x (if (< p 0.5) 0.16 -0.16))))
                (multiple-value-bind (lo bd) (svf! x ic1 ic2 a1 a2 a3)
                  (let ((y (- x (* k bd) lo))
                        (env (* level (min 1.0 (/ (float s 1.0) 24.0))
                                (if (> (float s 1.0) (- (float total 1.0) rel)) (/ (float (- total s) 1.0) rel) 1.0))))
                    (emit! idx (* env y)))))
              (setf level (* level dec))
              (advance! idx))))))))

(defun render-resonator (track start length f0 ratios decays amps &key (gain 0.3) (pan 0.0) (rev 0.0) (dly 0.0)
                                                                      (strike 0.003) (strike-gain 0.4) (seed (rnd-seed)))
  "Modal synthesis: decaying sine partials at F0 x RATIOS plus a noise strike."
  (declare (optimize (speed 3) (safety 0)))
  (let* ((start (round start)) (total (max 1 (round length)))
         (count (length ratios))
         (phases (make-buffer count)) (incs (make-buffer count))
         (levels (make-buffer count)) (muls (make-buffer count))
         (state (seed-state seed)))
    (declare (type fixnum start total count) (type sample-buffer phases incs levels muls)
             (type (unsigned-byte 32) state))
    (with-floats (f0 strike strike-gain)
      (loop for ratio in ratios for d in decays for a in amps for i from 0
            do (setf (aref incs i) (min 0.45 (/ (* f0 ratio) 48000.0))
                     (aref phases i) (rnd 0 1)
                     (aref levels i) (float a 1.0)
                     (aref muls i) (exp (/ -1.0 (* (float d 1.0) 48000.0)))))
      (with-track (track :gain gain :pan pan :rev rev :dly dly)
        (let ((idx (mod start %n)) (hit 1.0) (hit-mul (exp (/ -1.0 (* (max strike 0.0002) 48000.0))))
              (fade (max 1.0 (* 0.004 48000.0))))
          (declare (type fixnum idx) (type single-float hit hit-mul fade))
          (dotimes (s total)
            (let ((x (* strike-gain hit (white! state))))
              (declare (type single-float x))
              (dotimes (i count)
                (let ((p (+ (aref phases i) (aref incs i))))
                  (when (>= p 1.0) (decf p 1.0))
                  (setf (aref phases i) p)
                  (incf x (* (aref levels i) (tsin p)))
                  (setf (aref levels i) (* (aref levels i) (aref muls i)))))
              (emit! idx (* x (min 1.0 (/ (float s 1.0) 12.0))
                            (if (> (float s 1.0) (- (float total 1.0) fade)) (/ (float (- total s) 1.0) fade) 1.0))))
            (setf hit (* hit hit-mul))
            (advance! idx)))))))

(defun freeverb (input out-l out-r &key (room 0.84) (damp 0.3) (wet 1.0) (predelay 0.02) (passes 1))
  "Schroeder/Moorer reverb (Freeverb tunings at 48 kHz) of the mono INPUT into OUT-L/OUT-R.
With PASSES 2 the input is treated as a loop and the second pass is kept."
  (declare (optimize (speed 3) (safety 0)) (type sample-buffer input out-l out-r) (type fixnum passes))
  (let* ((n (length input))
         (sizes (make-array 24 :element-type 'fixnum :initial-element 1))
         (pos (make-array 24 :element-type 'fixnum :initial-element 0))
         (store (make-buffer 16))
         (bufs (make-array 24))
         (pd (min (sec predelay) (max 0 (1- n)))))
    (declare (type fixnum n pd) (type (simple-array fixnum (24)) sizes pos) (type sample-buffer store))
    (loop for tuning in '(1116 1188 1277 1356 1422 1491 1557 1617) for k from 0
          do (setf (aref sizes k) (round (* tuning 1.0884))
                   (aref sizes (+ k 8)) (round (* (+ tuning 23) 1.0884))))
    (loop for tuning in '(556 441 341 225) for k from 16
          do (setf (aref sizes k) (round (* tuning 1.0884))
                   (aref sizes (+ k 4)) (round (* (+ tuning 23) 1.0884))))
    (dotimes (k 24) (setf (svref bufs k) (make-buffer (aref sizes k))))
    (with-floats (room damp wet)
      (let ((d2 (- 1.0 damp)) (gain (* 3.0 wet)))
        (declare (type single-float d2 gain))
        (dotimes (pass passes)
          (let ((write (= pass (1- passes))))
            (dotimes (i n)
              (let* ((j (- i pd))
                     (x (+ 1.0e-15 (* 0.015 (cond ((>= j 0) (aref input j))
                                                   ((> passes 1) (aref input (+ j n)))
                                                   (t 0.0)))))
                     (outs (make-array 2 :element-type 'single-float)))
                (declare (type fixnum j) (type single-float x) (dynamic-extent outs))
                (dotimes (channel 2)
                  (let ((acc 0.0))
                    (declare (type single-float acc))
                    (dotimes (c 8)
                      (let* ((k (+ c (* 8 channel)))
                             (b (svref bufs k)) (p (aref pos k)) (o (aref (the sample-buffer b) p))
                             (fs (+ (* o d2) (* (aref store k) damp))))
                        (declare (type fixnum k p) (type single-float o fs))
                        (setf (aref store k) fs
                              (aref (the sample-buffer b) p) (+ x (* fs room)))
                        (incf acc o)
                        (setf (aref pos k) (if (>= (1+ p) (aref sizes k)) 0 (1+ p)))))
                    (dotimes (a 4)
                      (let* ((k (+ 16 a (* 4 channel)))
                             (b (svref bufs k)) (p (aref pos k)) (bo (aref (the sample-buffer b) p)))
                        (declare (type fixnum k p) (type single-float bo))
                        (setf (aref (the sample-buffer b) p) (+ acc (* bo 0.5))
                              acc (- bo acc)
                              (aref pos k) (if (>= (1+ p) (aref sizes k)) 0 (1+ p)))))
                    (setf (aref outs channel) acc)))
                (when write
                  (incf (aref out-l i) (* gain (aref outs 0)))
                  (incf (aref out-r i) (* gain (aref outs 1))))))))))))

(defun pingpong (input out-l out-r &key (time 0.3) (feedback 0.4) (damp 0.3) (passes 1))
  "Stereo ping-pong delay of the mono INPUT with damped cross feedback."
  (declare (optimize (speed 3) (safety 0)) (type sample-buffer input out-l out-r) (type fixnum passes))
  (let* ((n (length input)) (d (max 1 (sec time)))
         (bl (make-buffer d)) (br (make-buffer d)) (j 0) (lpl 0.0) (lpr 0.0))
    (declare (type fixnum n d j) (type single-float lpl lpr))
    (with-floats (feedback damp)
      (let ((c (- 1.0 damp)))
        (dotimes (pass passes)
          (dotimes (i n)
            (let ((yl (aref bl j)) (yr (aref br j)))
              (setf lpl (+ lpl (* c (- yl lpl))) lpr (+ lpr (* c (- yr lpr))))
              (setf (aref bl j) (+ (aref input i) (* feedback lpr))
                    (aref br j) (* feedback lpl))
              (when (= pass (1- passes))
                (incf (aref out-l i) yl) (incf (aref out-r i) yr))
              (incf j) (when (>= j d) (setf j 0)))))))))

(defun nonzero-p (buffer) (find-if (lambda (x) (/= x 0.0)) buffer))

(defun peak-of (buffer) (loop for x across buffer maximize (abs x)))

(defun rms-of (buffer)
  (sqrt (/ (loop for x across buffer sum (* x x)) (max 1 (length buffer)))))

;;; ------------------------------------------------------------------
;;; Sounds

(defstruct (sound (:constructor %make-sound (data channels frames)))
  (data (make-array 2 :element-type '(signed-byte 16) :initial-element 0) :type pcm16)
  (channels 1 :type fixnum) (frames 0 :type fixnum))

(defun finish-sound (track &key stereo (room 0.6) (damp 0.45) (peak 0.5) (delay 0.0) (feedback 0.3))
  "Render the track's sends, fold to mono or interleave, normalize and trim."
  (let ((l (track-l track)) (r (track-r track)))
    (when (and (> delay 0.0) (nonzero-p (track-dly track)))
      (pingpong (track-dly track) l r :time delay :feedback feedback))
    (when (nonzero-p (track-rev track))
      (freeverb (track-rev track) l r :room room :damp damp :predelay 0.008))
    (let* ((n (track-n track))
           (last (or (loop for i from (1- n) downto 0
                           when (> (max (abs (aref l i)) (abs (aref r i))) 1.0e-4) return i)
                     0))
           (frames (max 2 (min n (+ last 64))))
           (channels (if stereo 2 1))
           (data (make-buffer (* channels frames))))
      (dotimes (i frames)
        (let ((fade (min 1.0 (/ (float (- frames i) 1.0) 64.0))))
          (if stereo
              (setf (aref data (* 2 i)) (* fade (aref l i)) (aref data (1+ (* 2 i))) (* fade (aref r i)))
              (setf (aref data i) (* fade 0.5 (+ (aref l i) (aref r i)))))))
      (let ((p (peak-of data)))
        (when (> p 0.0)
          (let ((g (/ peak p))) (dotimes (i (length data)) (setf (aref data i) (* g (aref data i)))))))
      (%make-sound (to-pcm16 data) channels frames))))

(defmacro defsound (name (variant &key (seconds 1.0) stereo (room 0.6) (damp 0.45) (peak 0.5) (delay 0.0) (feedback 0.3))
                    &body body)
  "Define (NAME VARIANT) rendering BODY into the track TR, deterministic per variant."
  `(defun ,name (,variant)
     (with-seed ((+ 101 (* 7919 ,variant) ,(sxhash (symbol-name name))))
       (let ((tr (make-track (sec ,seconds))))
         (declare (ignorable tr))
         ,@body
         (finish-sound tr :stereo ,stereo :room ,room :damp ,damp :peak ,peak :delay ,delay :feedback ,feedback)))))

;;; Weapons

(defsound sfx-shot (v :seconds 0.9 :stereo t :room 0.55 :damp 0.5 :peak 0.62)
  (let ((p (rnd 0.94 1.06)))
    (render-noise tr 0 (sec 0.02) :mode :hp :f0 (* 2600 p) :decay 0.003 :gain 1.0 :rev 0.3)
    (render-noise tr 0 (sec 0.12) :mode :bp :f0 (* 1250 p) :resonance 0.35 :decay 0.024 :gain 0.75 :rev 0.45)
    (render-tone tr 0 (sec 0.22) (* 170 p) (* 55 p) :sweep 0.018 :decay 0.05 :gain 0.85 :drive 1.0)
    (render-resonator tr (sec 0.004) (sec 0.5) (* 1350 p) '(1 1.47 2.31 3.1) '(0.09 0.07 0.05 0.04) '(1 0.7 0.5 0.3)
                      :gain 0.06 :rev 0.9 :strike-gain 0.0 :pan (rnd -0.3 0.3))
    (render-metal tr (sec 0.045) (sec 0.05) :base (* 900 p) :hp 3000 :decay 0.01 :gain 0.25)))

(defsound sfx-carbine (v :seconds 0.7 :stereo t :room 0.5 :damp 0.4 :peak 0.66)
  (let ((p (rnd 0.95 1.05)))
    (render-noise tr 0 (sec 0.02) :mode :hp :f0 (* 4200 p) :decay 0.0035 :gain 1.1 :rev 0.25)
    (render-noise tr 0 (sec 0.1) :mode :bp :f0 (* 1900 p) :resonance 0.3 :decay 0.02 :gain 0.8 :rev 0.4)
    (render-tone tr 0 (sec 0.16) (* 210 p) (* 70 p) :sweep 0.012 :decay 0.04 :gain 0.95 :drive 1.6)
    (render-resonator tr (sec 0.003) (sec 0.4) (* 1700 p) '(1 1.53 2.47) '(0.07 0.05 0.04) '(1 0.6 0.4)
                      :gain 0.05 :rev 0.9 :strike-gain 0.0)
    (render-metal tr (sec 0.032) (sec 0.04) :base (* 1100 p) :hp 3500 :decay 0.008 :gain 0.3)))

(defsound sfx-scatter (v :seconds 1.6 :stereo t :room 0.75 :damp 0.45 :peak 0.72)
  (let ((p (rnd 0.95 1.05)))
    (render-tone tr 0 (sec 0.45) (* 120 p) (* 38 p) :sweep 0.04 :decay 0.18 :gain 1.0 :drive 2.0 :rev 0.3)
    (render-noise tr 0 (sec 0.4) :mode :lp :f0 2600 :f1 380 :decay 0.12 :gain 1.1 :rev 0.5)
    (render-noise tr 0 (sec 0.03) :mode :hp :f0 1800 :decay 0.006 :gain 0.9)
    ;; pump rack: slide back, slide forward
    (dolist (at '(0.45 0.62))
      (render-noise tr (sec at) (sec 0.05) :mode :bp :f0 (rnd 1300 1700) :resonance 0.4 :decay 0.03 :gain 0.4 :pan -0.15)
      (render-metal tr (sec at) (sec 0.04) :base (rnd 650 750) :hp 2200 :decay 0.015 :gain 0.35 :pan -0.15)
      (render-resonator tr (sec (+ at 0.01)) (sec 0.15) (rnd 2000 2400) '(1 1.6 2.7) '(0.03 0.02 0.015) '(1 0.6 0.4)
                        :gain 0.12 :pan -0.15))))

(defsound sfx-reload (v :seconds 1.15 :stereo t :room 0.4 :damp 0.5 :peak 0.45)
  (let ((p (rnd 0.96 1.04)))
    ;; mag release and out
    (render-metal tr (sec 0.05) (sec 0.03) :base (* 1200 p) :hp 2500 :decay 0.008 :gain 0.5 :pan 0.2)
    (render-noise tr (sec 0.08) (sec 0.18) :mode :bp :f0 2000 :attack 0.05 :decay 0.06 :gain 0.25 :pan 0.2)
    ;; mag seated
    (render-tone tr (sec 0.48) (sec 0.06) (* 320 p) (* 150 p) :sweep 0.01 :decay 0.02 :gain 0.6 :pan 0.1)
    (render-metal tr (sec 0.48) (sec 0.03) :base (* 950 p) :hp 2000 :decay 0.01 :gain 0.45 :pan 0.1)
    (render-resonator tr (sec 0.485) (sec 0.12) (* 1800 p) '(1 1.7 2.9) '(0.03 0.02 0.01) '(1 0.5 0.3) :gain 0.15 :pan 0.1)
    ;; slide back and release
    (render-noise tr (sec 0.76) (sec 0.09) :mode :bp :f0 1500 :f1 4200 :resonance 0.3 :attack 0.01 :decay 0.05 :gain 0.35)
    (render-metal tr (sec 0.86) (sec 0.04) :base (* 1300 p) :hp 3000 :decay 0.012 :gain 0.6)
    (render-resonator tr (sec 0.862) (sec 0.15) (* 3200 p) '(1 1.45 2.2) '(0.04 0.03 0.02) '(1 0.6 0.3)
                      :gain 0.2 :rev 0.3)))

(defsound sfx-dry-fire (v :seconds 0.2 :peak 0.38)
  (let ((p (rnd 0.93 1.07)))
    (render-metal tr 0 (sec 0.03) :base (* 1500 p) :hp 3000 :decay 0.006 :gain 0.6)
    (render-resonator tr 0 (sec 0.08) (* 3100 p) '(1 1.53) '(0.02 0.012) '(1 0.5) :gain 0.25)))

(defsound sfx-switch (v :seconds 0.5 :stereo t :peak 0.36)
  (render-noise tr 0 (sec 0.2) :mode :bp :f0 1200 :attack 0.08 :decay 0.05 :gain 0.3 :pan -0.2 :seed (+ v 5))
  (render-metal tr (sec 0.15) (sec 0.03) :base (rnd 1000 1300) :hp 2500 :decay 0.008 :gain 0.45)
  (render-resonator tr (sec 0.28) (sec 0.14) (rnd 1500 1800) '(1 1.6 2.4) '(0.035 0.02 0.015) '(1 0.5 0.3) :gain 0.3))

;;; Player

(defsound sfx-damage (v :seconds 0.55 :stereo t :room 0.4 :peak 0.58)
  (let ((p (rnd 0.9 1.1)))
    (render-tone tr 0 (sec 0.2) (* 115 p) (* 55 p) :sweep 0.02 :decay 0.08 :gain 0.9 :drive 1.2)
    (render-noise tr 0 (sec 0.12) :mode :lp :f0 900 :decay 0.04 :gain 0.7)
    ;; grunt-like: a buzzy glottal source through a vowel formant, no voice
    (render-tone tr (sec 0.02) (sec 0.3) (* 125 p) (* 95 p) :wave :saw :cutoff 750 :cutoff-end 450 :resonance 0.75
                                                             :attack 0.02 :decay 0.12 :gain 0.35)
    (render-noise tr (sec 0.02) (sec 0.25) :mode :bp :f0 (* 950 p) :f1 (* 600 p) :resonance 0.6 :attack 0.015 :decay 0.09 :gain 0.3)))

(defsound sfx-footstep-concrete (v :seconds 0.25 :peak 0.24)
  (render-noise tr 0 (sec 0.1) :mode :lp :f0 (rnd 350 480) :decay 0.028 :gain 0.7)
  (render-noise tr 0 (sec 0.06) :mode :hp :f0 3200 :decay 0.012 :crackle 900 :gain 0.25)
  (render-tone tr 0 (sec 0.06) (rnd 85 100) 55 :sweep 0.01 :decay 0.025 :gain 0.35))

(defsound sfx-footstep-metal (v :seconds 0.35 :peak 0.26)
  (render-noise tr 0 (sec 0.06) :mode :lp :f0 600 :decay 0.02 :gain 0.5)
  (render-resonator tr 0 (sec 0.3) (rnd 260 380) '(1 2.17 3.41 4.93 6.3) '(0.12 0.08 0.06 0.05 0.035)
                    '(1 0.7 0.5 0.35 0.25) :gain 0.3 :strike-gain 0.2)
  (render-metal tr 0 (sec 0.05) :base (rnd 500 700) :hp 4000 :decay 0.02 :gain 0.2))

(defsound sfx-footstep-water (v :seconds 0.45 :peak 0.3)
  (render-noise tr 0 (sec 0.18) :mode :bp :f0 500 :f1 2200 :resonance 0.3 :attack 0.005 :decay 0.08 :gain 0.6)
  (render-noise tr 0 (sec 0.1) :mode :lp :f0 300 :decay 0.04 :gain 0.35)
  (dotimes (i 3)
    (let ((f (rnd 450 800)))
      (render-tone tr (sec (rnd 0.03 0.2)) (sec 0.03) f (* f 2.1) :decay 0.012 :gain 0.15))))

(defsound sfx-jump (v :seconds 0.3 :peak 0.24)
  (render-noise tr 0 (sec 0.15) :mode :bp :f0 1500 :attack 0.02 :decay 0.05 :gain 0.35)
  (render-metal tr (sec 0.02) (sec 0.06) :base 800 :hp 5000 :decay 0.03 :gain 0.2)
  (render-tone tr 0 (sec 0.08) 140 90 :decay 0.03 :gain 0.2))

(defsound sfx-land (v :seconds 0.4 :peak 0.42)
  (render-tone tr 0 (sec 0.2) (rnd 95 110) 48 :sweep 0.02 :decay 0.07 :gain 0.85)
  (render-noise tr 0 (sec 0.15) :mode :lp :f0 520 :decay 0.05 :gain 0.6)
  (render-metal tr (sec 0.01) (sec 0.08) :base 760 :hp 4500 :decay 0.03 :gain 0.2))

;;; World

(defsound sfx-gate (v :seconds 3.6 :stereo t :room 0.88 :damp 0.5 :peak 0.6)
  (flet ((clank (at f)
           (render-resonator tr (sec at) (sec 2.0) f '(1 1.52 2.47 3.33 4.4) '(1.2 0.9 0.7 0.5 0.4) '(1 0.7 0.5 0.35 0.25)
                             :gain 0.45 :rev 0.6 :strike-gain 0.6)
           (render-tone tr (sec at) (sec 0.8) 70 40 :sweep 0.06 :decay 0.35 :gain 0.6 :rev 0.3)))
    (clank 0.0 140)
    (render-noise tr (sec 0.1) (sec 2.5) :mode :hp :f0 2600 :attack 0.3 :release 0.6 :am-rate 6 :am-depth 0.3
                                         :gain 0.12 :stereo t :rev 0.3)
    (render-tone tr (sec 0.1) (sec 2.5) 55 62 :wave :saw :cutoff 320 :resonance 0.4 :attack 0.25 :release 0.5
                                              :tremolo-rate 7 :tremolo-depth 0.2 :gain 0.25 :rev 0.3)
    (render-tone tr (sec 0.1) (sec 2.5) 220 330 :attack 0.4 :release 0.5 :gain 0.04 :rev 0.4)
    (clank 2.65 110)))

(defsound sfx-breaker (v :seconds 2.8 :stereo t :room 0.75 :peak 0.62)
  (render-tone tr 0 (sec 0.5) 80 45 :sweep 0.03 :decay 0.15 :gain 0.95 :drive 1.5 :rev 0.3)
  (render-resonator tr 0 (sec 0.6) 700 '(1 1.43 2.2 3.1) '(0.2 0.15 0.1 0.08) '(1 0.6 0.4 0.3) :gain 0.35 :strike-gain 0.7 :rev 0.4)
  (render-tone tr (sec 0.05) (sec 2.5) 50 50 :wave :saw :cutoff 900 :resonance 0.3 :attack 0.25 :decay 1.3 :release 0.4
                                             :gain 0.3 :rev 0.3)
  (render-tone tr (sec 0.05) (sec 2.5) 100 100 :wave :square :cutoff 1600 :attack 0.2 :decay 1.0 :release 0.4
                                               :tremolo-rate 50 :tremolo-depth 0.4 :gain 0.1)
  (render-noise tr (sec 0.03) (sec 1.6) :mode :hp :f0 3000 :crackle 50 :crackle-only t :decay 0.6 :gain 0.6 :stereo t))

(defsound sfx-surge (v :seconds 3.4 :stereo t :room 0.85 :damp 0.55 :peak 0.55)
  ;; A storm surge against the barrier, heard every half minute: a lightning
  ;; crack, a swell of rushing water and a low boom. Varied so it never repeats.
  (let ((delay (rnd 0.0 0.4)))
    (render-noise tr (sec delay) (sec 0.35) :mode :hp :f0 (rnd 1400 2200) :decay 0.07 :crackle 250 :gain 0.45
                                            :stereo t :rev 0.5 :pan (rnd -0.5 0.5))
    (render-noise tr (sec (+ delay 0.05)) (sec 2.6) :mode :lp :f0 120 :brown t :attack 0.15 :decay 1.0
                                                   :am-rate 3 :am-depth 0.6 :gain 0.8 :stereo t :rev 0.3)
    (render-noise tr (sec 0.3) (sec 2.9) :mode :bp :f0 (rnd 600 900) :f1 (rnd 350 500) :resonance 0.15 :attack 0.9
                                         :release 1.4 :am-rate 6 :am-depth 0.4 :gain 0.55 :stereo t :rev 0.3)
    (render-noise tr (sec 0.6) (sec 2.4) :mode :hp :f0 2500 :attack 0.7 :release 1.2 :gain 0.12 :stereo t :rev 0.4)
    (render-tone tr (sec (+ delay 0.1)) (sec 1.2) 70 34 :sweep 0.15 :decay 0.5 :gain 0.45 :rev 0.3)))

(defsound sfx-drain (v :seconds 4.4 :stereo t :room 0.82 :damp 0.55 :peak 0.5)
  (render-noise tr 0 (sec 4.0) :mode :lp :f0 520 :f1 240 :resonance 0.3 :brown t :am-rate 4 :am-depth 0.7
                               :attack 0.2 :decay 2.2 :release 1.0 :gain 0.6 :stereo t :rev 0.3)
  (dotimes (i 60)
    (let* ((at (* 3.5 (expt (rnd 0 1) 1.6))) (f (rnd 200 600)))
      (render-tone tr (sec at) (sec (rnd 0.03 0.06)) f (* f 1.8) :decay 0.02 :gain (rnd 0.1 0.2)
                                                                 :pan (rnd -0.6 0.6) :rev 0.4)))
  (render-noise tr (sec 3.3) (sec 0.6) :mode :bp :f0 300 :f1 1200 :resonance 0.4 :attack 0.1 :release 0.2 :gain 0.3 :rev 0.3))

(defsound sfx-flood (v :seconds 4.4 :stereo t :room 0.82 :damp 0.5 :peak 0.55)
  (render-noise tr 0 (sec 4.0) :mode :bp :f0 800 :resonance 0.1 :attack 1.0 :release 1.2 :am-rate 5 :am-depth 0.4
                               :gain 0.55 :stereo t :rev 0.3)
  (render-noise tr 0 (sec 4.0) :mode :lp :f0 300 :brown t :attack 1.2 :release 1.2 :gain 0.5 :stereo t)
  (dotimes (i 10)
    (render-noise tr (sec (rnd 0.3 3.5)) (sec 0.3) :mode :bp :f0 (rnd 1500 3000) :decay 0.08 :gain 0.3
                                                   :pan (rnd -0.7 0.7) :rev 0.3)))

(defsound sfx-checkpoint (v :seconds 1.8 :stereo t :room 0.7 :peak 0.34)
  (render-tone tr 0 (sec 1.2) (midi-frequency 74) (midi-frequency 74) :fm-ratio 2.0 :fm-index 0.8 :fm-decay 0.3
                                                                      :decay 0.5 :gain 0.4 :rev 0.5 :pan -0.2)
  (render-tone tr (sec 0.14) (sec 1.4) (midi-frequency 81) (midi-frequency 81) :fm-ratio 2.0 :fm-index 0.8 :fm-decay 0.3
                                                                               :decay 0.6 :gain 0.35 :rev 0.5 :pan 0.2))

(defsound sfx-thunder (v :seconds 6.5 :stereo t :room 0.92 :damp 0.6 :peak 0.6)
  (when (zerop (mod v 2))
    (render-noise tr 0 (sec 0.4) :mode :hp :f0 1500 :decay 0.08 :crackle 200 :gain 0.5 :stereo t :rev 0.4))
  (render-noise tr (sec 0.05) (sec 5.5) :mode :lp :f0 140 :resonance 0.2 :brown t :attack 0.25 :decay 1.8
                                       :am-rate 3 :am-depth 0.8 :gain 1.0 :stereo t :rev 0.3)
  (render-noise tr (sec 0.1) (sec 5.0) :mode :lp :f0 60 :brown t :attack 0.4 :decay 2.0 :gain 0.8 :am-rate 1.5 :am-depth 0.6))

(defsound sfx-ui-select (v :seconds 0.35 :peak 0.3)
  (render-tone tr 0 (sec 0.15) 880 880 :fm-ratio 2 :fm-index 1 :fm-decay 0.05 :decay 0.06 :gain 0.4)
  (render-tone tr (sec 0.06) (sec 0.25) 1320 1320 :fm-ratio 2 :fm-index 0.8 :fm-decay 0.05 :decay 0.09 :gain 0.35))

(defsound sfx-ui-move (v :seconds 0.1 :peak 0.2)
  (render-tone tr 0 (sec 0.06) 1400 1400 :decay 0.015 :gain 0.4)
  (render-noise tr 0 (sec 0.02) :mode :hp :f0 6000 :decay 0.004 :gain 0.1))

;;; Machines (positional, mono)

(defsound sfx-crawler-warning (v :seconds 0.24 :peak 0.62)
  ;; Insect-like: three quick descending chirps over a ticking skitter.
  (let ((p (rnd 0.95 1.05)))
    (dotimes (i 3)
      (render-tone tr (sec (* i 0.045)) (sec 0.04) (* p 2700) (* p 1650) :wave :square :cutoff 5200
                                                                         :decay 0.016 :gain 0.45))
    (dotimes (i 6)
      (render-metal tr (sec (rnd 0 0.19)) (sec 0.012) :base (rnd 1800 2600) :hp 5000 :decay 0.004 :gain 0.35))
    (render-tone tr 0 (sec 0.2) (* p 300) (* p 260) :wave :saw :cutoff 1500 :tremolo-rate 60 :tremolo-depth 1.0
                                                    :gain 0.18)))

(defsound sfx-sentinel-warning (v :seconds 1.05 :peak 0.6)
  ;; A tonal charging whine that climbs more than two octaves.
  (render-tone tr 0 (sec 1.0) 260 1300 :wave :saw :cutoff 3500 :resonance 0.5 :attack 0.05 :release 0.05
                                       :tremolo-rate 14 :tremolo-depth 0.4 :gain 0.32)
  (render-tone tr 0 (sec 1.0) 520 2600 :attack 0.05 :release 0.05 :gain 0.16)
  (render-noise tr 0 (sec 1.0) :mode :hp :f0 6000 :swell t :gain 0.06))

(defsound sfx-sentinel-fire (v :seconds 0.8 :peak 0.62 :room 0.6)
  (render-tone tr 0 (sec 0.5) 2400 120 :sweep 0.05 :fm-ratio 1.5 :fm-index 3 :fm-decay 0.1 :decay 0.2 :gain 0.5 :rev 0.3)
  (render-noise tr 0 (sec 0.3) :mode :bp :f0 3000 :f1 500 :decay 0.1 :gain 0.4)
  (render-tone tr 0 (sec 0.3) 90 45 :sweep 0.03 :decay 0.1 :gain 0.5))

(defsound sfx-hit (v :seconds 0.35 :peak 0.46)
  (render-resonator tr 0 (sec 0.3) (rnd 1500 2300) '(1 1.59 2.41 3.17) '(0.12 0.09 0.07 0.05) '(1 0.7 0.5 0.35)
                    :gain 0.4 :strike-gain 0.3)
  (render-noise tr 0 (sec 0.2) :mode :hp :f0 4000 :crackle 400 :crackle-only t :decay 0.06 :gain 0.5)
  (render-noise tr 0 (sec 0.02) :mode :hp :f0 3000 :decay 0.003 :gain 0.5))

(defsound sfx-impact (v :seconds 0.4 :peak 0.4)
  (render-noise tr 0 (sec 0.1) :mode :lp :f0 800 :decay 0.03 :gain 0.6)
  (render-noise tr 0 (sec 0.3) :mode :lp :f0 2500 :crackle 150 :crackle-only t :decay 0.1 :gain 0.4)
  (render-tone tr 0 (sec 0.06) 180 90 :decay 0.02 :gain 0.3)
  (when (= v 3)
    (render-tone tr (sec 0.01) (sec 0.25) 3200 1800 :decay 0.1 :gain 0.08)))

(defsound sfx-machine-death (v :seconds 1.9 :peak 0.72 :room 0.7)
  (render-tone tr 0 (sec 0.9) 100 35 :sweep 0.06 :decay 0.3 :gain 0.9 :drive 2.0 :rev 0.2)
  (render-noise tr 0 (sec 0.8) :mode :lp :f0 3000 :f1 300 :decay 0.15 :gain 0.9 :rev 0.3)
  (dotimes (i 6)
    (render-resonator tr (sec (rnd 0.1 0.9)) (sec 0.3) (rnd 400 1200) '(1 1.5 2.3) '(0.08 0.05 0.03) '(1 0.5 0.3)
                      :gain 0.15 :strike-gain 0.3))
  (render-noise tr (sec 0.05) (sec 1.4) :mode :hp :f0 3000 :crackle 120 :crackle-only t :attack 0.05 :decay 0.6 :gain 0.5)
  (render-tone tr 0 (sec 1.2) 120 60 :wave :square :cutoff 2000 :decay 0.5 :tremolo-rate 30 :tremolo-depth 0.6 :gain 0.1))

(defsound sfx-crawler-step (v :seconds 0.1 :peak 0.16)
  (dotimes (i (+ 2 (mod v 2)))
    (render-metal tr (sec (rnd 0 0.05)) (sec 0.01) :base (rnd 1500 2500) :hp 4500 :decay 0.003 :gain 0.5))
  (render-resonator tr 0 (sec 0.05) (rnd 2700 3300) '(1 1.4) '(0.012 0.008) '(1 0.5) :gain 0.12))

;;; Gameplay events

(defsound sfx-crit (v :seconds 0.6 :peak 0.5)
  ;; A bright, ringing weak-point ping layered over the normal hit.
  (let ((f (rnd 3000 3500)))
    (render-resonator tr 0 (sec 0.55) f '(1 2.76 5.4) '(0.28 0.16 0.08) '(1 0.5 0.25) :gain 0.45 :strike-gain 0.2)
    (render-tone tr 0 (sec 0.25) (* f 0.8) (* f 0.8) :fm-ratio 3.5 :fm-index 1.5 :fm-decay 0.05 :decay 0.08 :gain 0.25)
    (render-noise tr 0 (sec 0.02) :mode :hp :f0 6000 :decay 0.003 :gain 0.4)))

(defsound sfx-pounce (v :seconds 0.55 :peak 0.55)
  ;; Hydraulic lunge: a released-pressure hiss with a piston thunk.
  (let ((p (rnd 0.94 1.06)))
    (render-noise tr 0 (sec 0.35) :mode :hp :f0 (* 2400 p) :attack 0.008 :decay 0.1 :gain 0.6)
    (render-noise tr 0 (sec 0.25) :mode :bp :f0 (* 1400 p) :f1 (* 4200 p) :resonance 0.4 :attack 0.01 :decay 0.08 :gain 0.4)
    (render-tone tr 0 (sec 0.15) (* 150 p) (* 60 p) :sweep 0.02 :decay 0.05 :gain 0.6 :drive 1.0)
    (render-metal tr (sec 0.02) (sec 0.04) :base (* 1300 p) :hp 3500 :decay 0.01 :gain 0.3)))

(defsound sfx-skitter-step (v :seconds 0.06 :peak 0.1)
  ;; Lighter and higher than a crawler step; several play at once.
  (dotimes (i (+ 1 (mod v 2)))
    (render-metal tr (sec (rnd 0 0.025)) (sec 0.008) :base (rnd 2600 3600) :hp 6500 :decay 0.002 :gain 0.5))
  (render-resonator tr 0 (sec 0.03) (rnd 4200 5000) '(1 1.5) '(0.006 0.004) '(1 0.4) :gain 0.1))

(defsound sfx-emerge (v :seconds 1.2 :peak 0.5 :room 0.7)
  ;; A wet surfacing splash with a servo whine as the machine unfolds.
  (render-noise tr 0 (sec 0.5) :mode :bp :f0 450 :f1 2600 :resonance 0.3 :attack 0.01 :decay 0.15 :gain 0.6 :rev 0.3)
  (render-noise tr 0 (sec 0.2) :mode :lp :f0 350 :decay 0.06 :gain 0.4)
  (dotimes (i 6)
    (let ((f (rnd 400 900)))
      (render-tone tr (sec (rnd 0.05 0.5)) (sec 0.03) f (* f 2.0) :decay 0.012 :gain 0.12)))
  (render-tone tr (sec 0.15) (sec 0.8) 380 950 :wave :square :cutoff 2600 :resonance 0.3 :attack 0.1 :release 0.2
                                             :tremolo-rate 22 :tremolo-depth 0.3 :gain 0.12 :rev 0.3))

(defsound sfx-pickup (v :seconds 0.7 :peak 0.36)
  ;; A short rising confirmation: two soft FM chimes a fifth apart.
  (render-tone tr 0 (sec 0.35) (midi-frequency 76) (midi-frequency 76) :fm-ratio 2.0 :fm-index 0.7 :fm-decay 0.08
                                                                     :decay 0.12 :gain 0.4)
  (render-tone tr (sec 0.07) (sec 0.5) (midi-frequency 83) (midi-frequency 83) :fm-ratio 2.0 :fm-index 0.6 :fm-decay 0.08
                                                                             :decay 0.18 :gain 0.38)
  (render-metal tr 0 (sec 0.02) :base 1500 :hp 4000 :decay 0.005 :gain 0.15))

(defsound sfx-hatch (v :seconds 3.2 :stereo t :room 0.85 :damp 0.5 :peak 0.62)
  ;; A heavy pressure door unsealing: latch clunks, a burst of escaping
  ;; pressure, the slab groaning open, and a final stop.
  (dolist (at '(0.0 0.12))
    (render-tone tr (sec at) (sec 0.3) 95 50 :sweep 0.03 :decay 0.08 :gain 0.6 :drive 1.2)
    (render-resonator tr (sec at) (sec 0.5) (rnd 500 650) '(1 1.47 2.3) '(0.15 0.1 0.07) '(1 0.6 0.4) :gain 0.3 :strike-gain 0.5 :rev 0.3))
  (render-noise tr (sec 0.2) (sec 1.4) :mode :hp :f0 2200 :f1 900 :attack 0.02 :decay 0.45 :gain 0.6 :stereo t :rev 0.3)
  (render-tone tr (sec 0.5) (sec 2.0) 48 40 :wave :saw :cutoff 260 :cutoff-end 520 :resonance 0.7 :attack 0.3 :release 0.6
                                           :gain 0.28 :rev 0.5)
  (render-resonator tr (sec 2.6) (sec 1.0) 120 '(1 1.52 2.47 3.33) '(0.9 0.6 0.4 0.3) '(1 0.7 0.5 0.35) :gain 0.45 :strike-gain 0.6 :rev 0.5)
  (render-tone tr (sec 2.6) (sec 0.6) 70 38 :sweep 0.05 :decay 0.25 :gain 0.55 :rev 0.3))

(defsound sfx-flood-alarm (v :seconds 1.9 :stereo t :room 0.8 :damp 0.5 :peak 0.58)
  ;; Rising water: three urgent klaxon whoops.
  (dotimes (i 3)
    (let ((at (* i 0.5)))
      (render-tone tr (sec at) (sec 0.44) 360 820 :wave :square :cutoff 3200 :resonance 0.3 :attack 0.02 :release 0.06
                                                 :gain 0.4 :rev 0.4 :pan -0.15)
      (render-tone tr (sec at) (sec 0.44) 540 1230 :wave :saw :cutoff 2800 :attack 0.02 :release 0.06 :gain 0.18
                                                  :rev 0.4 :pan 0.15))))

(defsound sfx-footstep-wade (v :seconds 0.7 :peak 0.32)
  ;; Wading through deep water: a heavy slosh, a dark surge and a few bubbles.
  (render-noise tr 0 (sec 0.45) :mode :bp :f0 300 :f1 1300 :resonance 0.25 :attack 0.04 :decay 0.16 :gain 0.6)
  (render-noise tr 0 (sec 0.5) :mode :lp :f0 260 :brown t :attack 0.05 :decay 0.18 :gain 0.6)
  (dotimes (i 4)
    (let ((f (rnd 300 650)))
      (render-tone tr (sec (rnd 0.08 0.4)) (sec 0.04) f (* f 1.8) :decay 0.015 :gain 0.12))))

;;; Campaign machines and set pieces

(defsound sfx-shield (v :seconds 0.9 :peak 0.55 :room 0.6)
  ;; A round glancing off a warden's shield or the rig's armour.
  (let ((f (rnd 520 780)))
    (render-resonator tr 0 (sec 0.85) f '(1 1.51 2.38 3.2 4.6) '(0.5 0.35 0.25 0.18 0.12) '(1 0.75 0.5 0.35 0.25)
                      :gain 0.45 :strike-gain 0.5 :rev 0.25)
    (render-tone tr (sec 0.01) (sec 0.22) (rnd 3200 3800) (rnd 1500 1900) :decay 0.1 :gain 0.12)
    (render-noise tr 0 (sec 0.2) :mode :hp :f0 4000 :crackle 300 :crackle-only t :decay 0.05 :gain 0.4)))

(defsound sfx-slam (v :seconds 1.7 :peak 0.78 :room 0.75)
  ;; A warden's ground slam: a deep impact, cracking deck and settling debris.
  (render-tone tr 0 (sec 1.0) 75 28 :sweep 0.05 :decay 0.35 :gain 1.0 :drive 2.0 :rev 0.2)
  (render-noise tr 0 (sec 0.6) :mode :lp :f0 1400 :f1 200 :decay 0.18 :gain 0.9 :rev 0.3)
  (render-noise tr (sec 0.02) (sec 1.2) :mode :lp :f0 2200 :crackle 90 :crackle-only t :decay 0.4 :gain 0.5)
  (render-resonator tr 0 (sec 1.0) (rnd 160 200) '(1 1.47 2.2 3.1) '(0.6 0.4 0.3 0.2) '(1 0.6 0.4 0.3) :gain 0.35 :rev 0.4))

(defsound sfx-eel-strike (v :seconds 0.75 :peak 0.55)
  ;; An eel lunging out of the water: a rush, a spray and a wet snap.
  (render-noise tr 0 (sec 0.3) :mode :bp :f0 400 :f1 1600 :resonance 0.3 :attack 0.08 :release 0.05 :gain 0.45)
  (render-noise tr (sec 0.12) (sec 0.4) :mode :bp :f0 700 :f1 2800 :resonance 0.2 :attack 0.005 :decay 0.1 :gain 0.6)
  (render-noise tr (sec 0.12) (sec 0.3) :mode :hp :f0 3500 :decay 0.08 :gain 0.25)
  (render-noise tr (sec 0.2) (sec 0.06) :mode :lp :f0 600 :decay 0.02 :gain 0.6)
  (dotimes (i 4)
    (let ((f (rnd 350 800)))
      (render-tone tr (sec (rnd 0.15 0.5)) (sec 0.035) f (* f 2.0) :decay 0.014 :gain 0.12))))

(defsound sfx-drone-fire (v :seconds 0.45 :peak 0.5)
  ;; A drone's bolt: lighter and higher than the sentinel's discharge.
  (render-tone tr 0 (sec 0.3) 3400 650 :sweep 0.03 :fm-ratio 2.5 :fm-index 2 :fm-decay 0.05 :decay 0.09 :gain 0.5)
  (render-noise tr 0 (sec 0.08) :mode :bp :f0 4200 :decay 0.03 :gain 0.35)
  (render-tone tr 0 (sec 0.12) 170 90 :decay 0.04 :gain 0.35))

(defsound sfx-drone-warning (v :seconds 0.7 :peak 0.55)
  ;; A drone spinning up: a buzzing rotor whine, lighter and quicker than the sentinel's charge.
  (render-tone tr 0 (sec 0.65) 900 2300 :attack 0.04 :release 0.05 :tremolo-rate 32 :tremolo-depth 0.6 :gain 0.3)
  (render-tone tr 0 (sec 0.65) 945 2420 :attack 0.04 :release 0.05 :gain 0.15)
  (render-tone tr 0 (sec 0.65) 110 150 :wave :square :cutoff 1800 :tremolo-rate 32 :tremolo-depth 0.8 :gain 0.12))

(defsound sfx-wave-warning (v :seconds 3.4 :stereo t :room 0.93 :damp 0.4 :peak 0.6)
  ;; A barrier foghorn: one long low blast across the deck.
  (render-tone tr 0 (sec 2.4) 98 98 :wave :saw :cutoff 650 :resonance 0.3 :attack 0.25 :release 0.6 :gain 0.45 :rev 0.6
                                 :pan -0.1)
  (render-tone tr 0 (sec 2.4) 147 147 :wave :saw :cutoff 750 :attack 0.3 :release 0.6 :gain 0.3 :rev 0.6 :pan 0.1)
  (render-tone tr 0 (sec 2.4) 49 49 :attack 0.3 :release 0.6 :gain 0.3))

(defsound sfx-wave (v :seconds 3.2 :stereo t :room 0.6 :damp 0.5 :peak 0.68)
  ;; A wave breaking across the deck: the crash, the roar of the run-off and spray.
  (render-noise tr 0 (sec 3.0) :mode :bp :f0 450 :f1 900 :resonance 0.1 :attack 0.25 :decay 1.1 :am-rate 7 :am-depth 0.4
                               :gain 0.9 :stereo t :rev 0.2)
  (render-noise tr (sec 0.15) (sec 1.6) :mode :hp :f0 2500 :attack 0.05 :decay 0.5 :gain 0.35 :stereo t)
  (render-noise tr 0 (sec 2.5) :mode :lp :f0 180 :brown t :attack 0.1 :decay 0.8 :gain 0.7 :stereo t)
  (render-tone tr (sec 0.2) (sec 0.8) 80 36 :sweep 0.1 :decay 0.3 :gain 0.5))

(defsound sfx-wave-hit (v :seconds 2.0 :stereo t :room 0.5 :peak 0.7)
  ;; The runner slammed and carried: an impact, then a muffled churning roar.
  (render-tone tr 0 (sec 0.4) 110 45 :sweep 0.03 :decay 0.12 :gain 0.9 :drive 1.5)
  (render-noise tr 0 (sec 1.8) :mode :lp :f0 900 :f1 350 :attack 0.03 :decay 0.6 :am-rate 9 :am-depth 0.5 :gain 0.8 :stereo t)
  (dotimes (i 10)
    (let ((f (rnd 250 650)))
      (render-tone tr (sec (rnd 0.1 1.4)) (sec 0.05) f (* f 2.0) :decay 0.02 :gain 0.1 :pan (rnd -0.6 0.6)))))

(defsound sfx-harpoon (v :seconds 0.8 :stereo t :room 0.5 :peak 0.62)
  ;; A pneumatic thunk, the gas venting, and the bolt hissing away.
  (let ((p (rnd 0.95 1.05)))
    (render-tone tr 0 (sec 0.2) (* 140 p) (* 55 p) :sweep 0.015 :decay 0.06 :gain 0.9 :drive 1.2)
    (render-noise tr 0 (sec 0.08) :mode :lp :f0 1500 :decay 0.02 :gain 0.7)
    (render-noise tr (sec 0.01) (sec 0.35) :mode :hp :f0 3000 :attack 0.005 :decay 0.08 :gain 0.35 :stereo t)
    (render-noise tr (sec 0.03) (sec 0.6) :mode :bp :f0 (* 3200 p) :f1 (* 1300 p) :resonance 0.35 :attack 0.02 :decay 0.2
                                          :gain 0.3 :pan 0.2)
    (render-metal tr 0 (sec 0.04) :base (* 900 p) :hp 2500 :decay 0.012 :gain 0.3)))

(defsound sfx-core-burst (v :seconds 2.2 :stereo t :room 0.75 :peak 0.72)
  ;; A coolant core rupturing: a pressure blast, venting coolant and arcing.
  (render-tone tr 0 (sec 0.8) 90 32 :sweep 0.06 :decay 0.28 :gain 0.9 :drive 2.0 :rev 0.2)
  (render-noise tr 0 (sec 0.5) :mode :lp :f0 3500 :f1 400 :decay 0.12 :gain 0.9 :rev 0.3)
  (render-noise tr (sec 0.05) (sec 1.9) :mode :bp :f0 2600 :f1 1500 :resonance 0.2 :attack 0.02 :decay 0.7 :gain 0.45
                                         :stereo t :rev 0.3)
  (render-noise tr 0 (sec 1.2) :mode :hp :f0 3000 :crackle 140 :crackle-only t :decay 0.4 :gain 0.5 :stereo t)
  (render-resonator tr 0 (sec 1.0) (rnd 300 420) '(1 1.5 2.31 3.4) '(0.5 0.35 0.25 0.15) '(1 0.6 0.4 0.3) :gain 0.3 :rev 0.4))

(defsound sfx-rig-down (v :seconds 5.2 :stereo t :room 0.88 :damp 0.45 :peak 0.8)
  ;; The rig dying: a chain of blasts, falling wreckage, and the core powering down.
  (dolist (at '(0.0 0.35 0.8))
    (render-tone tr (sec at) (sec 1.0) (rnd 80 110) 30 :sweep 0.06 :decay 0.3 :gain 0.85 :drive 2.0 :rev 0.3)
    (render-noise tr (sec at) (sec 0.7) :mode :lp :f0 3000 :f1 300 :decay 0.15 :gain 0.8 :stereo t :rev 0.3))
  (dotimes (i 10)
    (render-resonator tr (sec (rnd 0.3 2.4)) (sec 0.6) (rnd 200 900) '(1 1.5 2.3) '(0.25 0.15 0.1) '(1 0.5 0.3)
                      :gain 0.18 :strike-gain 0.4 :pan (rnd -0.8 0.8) :rev 0.3))
  (render-tone tr (sec 0.4) (sec 3.4) 220 28 :wave :saw :cutoff 2200 :cutoff-end 140 :resonance 0.5 :attack 0.05
                                     :release 0.5 :gain 0.4 :rev 0.4)
  (render-tone tr (sec 0.4) (sec 3.0) 50 50 :attack 0.05 :decay 1.2 :gain 0.3)
  (render-noise tr (sec 0.3) (sec 2.0) :mode :hp :f0 3000 :crackle 60 :crackle-only t :decay 0.7 :gain 0.4 :stereo t)
  (render-resonator tr (sec 3.6) (sec 1.6) 95 '(1 1.52 2.47 3.33) '(1.2 0.8 0.5 0.3) '(1 0.7 0.5 0.35) :gain 0.5
                    :strike-gain 0.6 :rev 0.6)
  (render-tone tr (sec 3.6) (sec 1.0) 70 30 :sweep 0.06 :decay 0.35 :gain 0.6 :rev 0.3))

(defsound sfx-beam-cut (v :seconds 0.6 :peak 0.62)
  ;; The rig's cutting beam striking the runner: a searing hiss and an electric zap.
  (render-noise tr 0 (sec 0.45) :mode :hp :f0 3500 :f1 1800 :attack 0.003 :decay 0.12 :gain 0.7)
  (render-tone tr 0 (sec 0.18) 2800 700 :sweep 0.025 :fm-ratio 3.1 :fm-index 3 :fm-decay 0.04 :decay 0.06 :gain 0.55)
  (render-noise tr 0 (sec 0.3) :mode :hp :f0 4500 :crackle 500 :crackle-only t :decay 0.08 :gain 0.6)
  (render-tone tr 0 (sec 0.12) 140 70 :sweep 0.02 :decay 0.04 :gain 0.4))

;;; ------------------------------------------------------------------
;;; Effect table

(defstruct effect
  (variants #() :type simple-vector) (priority 1 :type fixnum) (gain 1.0 :type single-float)
  (pitch 0.03 :type single-float) (jitter 0.1 :type single-float) (warning nil))

(defun build-effects ()
  (let ((table (make-hash-table :test 'eq)))
    (flet ((def (kind maker count &key (priority 1) (gain 1.0) (pitch 0.03) (jitter 0.12) warning)
             (setf (gethash kind table)
                   (make-effect :variants (coerce (loop for v below count collect (funcall maker v)) 'simple-vector)
                                :priority priority :gain (float gain 1.0) :pitch (float pitch 1.0)
                                :jitter (float jitter 1.0) :warning warning))))
      (def :shot #'sfx-shot 3 :priority 2 :gain 0.95)
      (def :carbine-shot #'sfx-carbine 3 :priority 2 :gain 0.9)
      (def :scatter-shot #'sfx-scatter 2 :priority 2 :gain 1.0 :pitch 0.02)
      (def :reload #'sfx-reload 2 :priority 2 :gain 0.85 :pitch 0.015)
      (def :dry-fire #'sfx-dry-fire 3 :priority 2 :gain 0.8)
      (def :switch #'sfx-switch 2 :priority 2 :gain 0.8 :pitch 0.02)
      (def :damage #'sfx-damage 3 :priority 2 :gain 1.0)
      (def :footstep-concrete #'sfx-footstep-concrete 4 :priority 0 :gain 0.75 :pitch 0.05 :jitter 0.25)
      (def :footstep-metal #'sfx-footstep-metal 4 :priority 0 :gain 0.7 :pitch 0.05 :jitter 0.25)
      (def :footstep-water #'sfx-footstep-water 3 :priority 0 :gain 0.8 :pitch 0.06 :jitter 0.25)
      (def :jump #'sfx-jump 2 :priority 1 :gain 0.7)
      (def :land #'sfx-land 2 :priority 1 :gain 0.85)
      (def :gate #'sfx-gate 1 :priority 2 :gain 1.0 :pitch 0.0)
      (def :breaker #'sfx-breaker 1 :priority 2 :gain 1.0 :pitch 0.02)
      (def :surge #'sfx-surge 3 :priority 1 :gain 0.8 :pitch 0.05 :jitter 0.15)
      (def :drain #'sfx-drain 1 :priority 2 :gain 0.9 :pitch 0.0)
      (def :flood #'sfx-flood 1 :priority 2 :gain 0.9 :pitch 0.0)
      (def :checkpoint #'sfx-checkpoint 1 :priority 2 :gain 0.8 :pitch 0.0 :jitter 0.0)
      (def :thunder #'sfx-thunder 2 :priority 1 :gain 0.75 :pitch 0.06)
      (def :ui-select #'sfx-ui-select 1 :priority 3 :gain 0.8 :pitch 0.0 :jitter 0.0)
      (def :ui-move #'sfx-ui-move 1 :priority 3 :gain 0.7 :pitch 0.01 :jitter 0.0)
      (def :warning #'sfx-crawler-warning 3 :priority 3 :gain 1.1 :pitch 0.02 :jitter 0.05 :warning t)
      (def :sentinel-warning #'sfx-sentinel-warning 2 :priority 3 :gain 1.1 :pitch 0.01 :jitter 0.05 :warning t)
      (def :sentinel-fire #'sfx-sentinel-fire 2 :priority 2 :gain 1.0)
      (def :hit #'sfx-hit 4 :priority 2 :gain 0.9 :pitch 0.05)
      (def :impact #'sfx-impact 4 :priority 1 :gain 0.8 :pitch 0.06)
      (def :machine-death #'sfx-machine-death 2 :priority 2 :gain 1.0 :pitch 0.04)
      (def :crawler-step #'sfx-crawler-step 4 :priority 0 :gain 0.8 :pitch 0.08 :jitter 0.25)
      (def :crit #'sfx-crit 3 :priority 2 :gain 0.85 :pitch 0.04)
      (def :pounce #'sfx-pounce 3 :priority 2 :gain 1.0 :pitch 0.04)
      (def :skitter-step #'sfx-skitter-step 4 :priority 0 :gain 0.55 :pitch 0.1 :jitter 0.3)
      (def :emerge #'sfx-emerge 2 :priority 2 :gain 0.95 :pitch 0.05)
      (def :pickup #'sfx-pickup 1 :priority 2 :gain 0.8 :pitch 0.0 :jitter 0.0)
      (def :hatch #'sfx-hatch 1 :priority 2 :gain 1.0 :pitch 0.0)
      (def :flood-alarm #'sfx-flood-alarm 1 :priority 3 :gain 0.9 :pitch 0.0 :jitter 0.0)
      (def :footstep-wade #'sfx-footstep-wade 4 :priority 0 :gain 0.8 :pitch 0.06 :jitter 0.25)
      (def :shield #'sfx-shield 3 :priority 2 :gain 0.85 :pitch 0.05)
      (def :slam #'sfx-slam 2 :priority 2 :gain 1.0 :pitch 0.04)
      (def :eel-strike #'sfx-eel-strike 3 :priority 2 :gain 0.95 :pitch 0.05)
      (def :drone-fire #'sfx-drone-fire 3 :priority 2 :gain 0.85 :pitch 0.05)
      (def :drone-warning #'sfx-drone-warning 2 :priority 3 :gain 1.05 :pitch 0.02 :jitter 0.05 :warning t)
      (def :wave-warning #'sfx-wave-warning 1 :priority 3 :gain 1.0 :pitch 0.0 :jitter 0.0)
      (def :wave #'sfx-wave 2 :priority 2 :gain 1.0 :pitch 0.04)
      (def :wave-hit #'sfx-wave-hit 2 :priority 2 :gain 1.0 :pitch 0.04)
      (def :harpoon-shot #'sfx-harpoon 3 :priority 2 :gain 0.95 :pitch 0.03)
      (def :core-burst #'sfx-core-burst 2 :priority 2 :gain 1.0 :pitch 0.04)
      (def :rig-down #'sfx-rig-down 1 :priority 3 :gain 1.0 :pitch 0.0 :jitter 0.0)
      (def :beam-cut #'sfx-beam-cut 3 :priority 3 :gain 1.0 :pitch 0.04 :jitter 0.08))
    table))

(defparameter *effects* (build-effects))

;;; ------------------------------------------------------------------
;;; Ambience beds: 10 s seamless stereo loops, one per sector theme

(defun fold-loop (data frames fade)
  "Cross-fade the FADE frames rendered past FRAMES into the loop start."
  (declare (type sample-buffer data))
  (let ((out (make-buffer (* 2 frames))))
    (dotimes (i frames out)
      (dotimes (c 2)
        (let ((x (aref data (+ c (* 2 i)))))
          (setf (aref out (+ c (* 2 i)))
                (if (< i fade)
                    (let ((w (/ (float i 1.0) fade)))
                      (+ (* (sqrt w) x) (* (sqrt (- 1.0 w)) (aref data (+ c (* 2 (+ i frames)))))))
                    x)))))))

(defun interleave (l r)
  (let ((out (make-buffer (* 2 (length l)))))
    (dotimes (i (length l) out)
      (setf (aref out (* 2 i)) (aref l i) (aref out (1+ (* 2 i))) (aref r i)))))

(defun render-drips (tr length count &key (gain 0.09))
  (dotimes (i count)
    (let ((f (rnd 1100 1900)))
      (render-tone tr (rnd 0 (- length (sec 0.2))) (sec 0.07) f (* f 0.62) :sweep 0.012 :decay 0.022
                   :gain (rnd (* 0.5 gain) gain) :pan (rnd -0.8 0.8) :rev 1.0))))

(defun render-groan (tr start &key (gain 0.06) (f (rnd 38 52)))
  (render-tone tr start (sec (rnd 2.2 3.2)) f (* f (rnd 0.85 0.95)) :wave :saw :cutoff (rnd 220 300)
               :cutoff-end (rnd 600 900) :resonance 0.85 :attack 1.0 :release 1.1 :vibrato-rate 0.7
               :vibrato-depth 0.02 :gain gain :pan (rnd -0.7 0.7) :rev 0.9))

(defun make-ambience (theme)
  (with-seed ((+ 500 theme))
    (let* ((n +ambience-length+) (x (sec 1.0)) (total (+ n x)) (tr (make-track total)))
      (case theme
        (0 ; service lock: storm against the barrier, rain on concrete, drips
         (render-noise tr 0 total :mode :bp :f0 3200 :resonance 0.1 :am-rate 0.4 :am-depth 0.4 :gain 0.09 :stereo t)
         (render-noise tr 0 total :mode :bp :f0 4500 :crackle 300 :crackle-only t :gain 0.06 :stereo t)
         (render-noise tr 0 total :mode :lp :f0 120 :brown t :am-rate 0.3 :am-depth 0.7 :gain 0.45 :stereo t)
         (render-tone tr 0 total 50 50 :gain 0.012)
         (render-drips tr n 8)
         (render-groan tr (sec 4.0)))
        (1 ; filter hall / screen racks: running water, pump hum, cavernous drips
         (render-noise tr 0 total :mode :bp :f0 700 :resonance 0.3 :am-rate 6 :am-depth 0.6 :gain 0.12 :stereo t :rev 0.2)
         (dotimes (i 40)
           (let ((f (rnd 400 900)))
             (render-tone tr (rnd 0 (- n (sec 0.1))) (sec 0.025) f (* f 2.0) :decay 0.01 :gain (rnd 0.02 0.04)
                          :pan (rnd -0.6 0.6) :rev 0.5)))
         (render-tone tr 0 total 60 60 :gain 0.035 :tremolo-rate 0.5 :tremolo-depth 0.3)
         (render-tone tr 0 total 120 120 :wave :saw :cutoff 400 :gain 0.025 :tremolo-rate 0.3 :tremolo-depth 0.4)
         (render-noise tr 0 total :mode :lp :f0 900 :am-rate 0.3 :am-depth 0.5 :gain 0.05 :stereo t)
         (render-drips tr n 12 :gain 0.1))
        (2 ; surge gallery / relief manifold: mains buzz, transformer hum, crackles
         (render-tone tr 0 total 50 50 :wave :square :cutoff 2000 :resonance 0.2 :tremolo-rate 0.2 :tremolo-depth 0.3 :gain 0.025)
         (render-tone tr 0 total 100 100 :gain 0.04)
         (render-tone tr 0 total 200 200 :gain 0.015 :tremolo-rate 0.7 :tremolo-depth 0.5)
         (dotimes (i 4)
           (render-noise tr (rnd 0 (- n (sec 1.0))) (sec (rnd 0.3 0.9)) :mode :hp :f0 3000 :crackle 40 :crackle-only t
                         :gain 0.25 :pan (rnd -0.6 0.6) :rev 0.3))
         (render-noise tr 0 total :mode :lp :f0 110 :brown t :am-rate 0.3 :am-depth 0.6 :gain 0.35 :stereo t)
         (render-groan tr (sec 2.0) :gain 0.05)
         (render-drips tr n 4))
        (5 ; tidal locks: slow tidal sloshing, cavernous drips, distant lock gates
         (render-noise tr 0 total :mode :bp :f0 480 :resonance 0.3 :am-rate 0.25 :am-depth 0.85 :gain 0.16 :stereo t :rev 0.4)
         (render-noise tr 0 total :mode :lp :f0 150 :brown t :am-rate 0.2 :am-depth 0.7 :gain 0.4 :stereo t)
         (render-drips tr n 16 :gain 0.11)
         (dolist (at '(2.5 7.2))
           (render-resonator tr (sec at) (sec 2.5) (rnd 70 95) '(1 1.52 2.47 3.3) '(1.6 1.1 0.8 0.5) '(1 0.6 0.4 0.3)
                             :gain 0.12 :strike-gain 0.3 :rev 1.0 :pan (rnd -0.7 0.7)))
         (render-groan tr (sec 4.5) :gain 0.05 :f 36))
        (6 ; storm deck: open sky, gusting wind, heavy rain, surf against the barrier below
         (render-noise tr 0 total :mode :bp :f0 600 :resonance 0.65 :am-rate 0.35 :am-depth 0.85 :wander 1.5 :gain 0.16 :stereo t)
         (render-noise tr 0 total :mode :bp :f0 3200 :resonance 0.1 :am-rate 0.6 :am-depth 0.35 :gain 0.12 :stereo t)
         (render-noise tr 0 total :mode :bp :f0 5500 :crackle 900 :crackle-only t :gain 0.08 :stereo t)
         (render-noise tr 0 total :mode :lp :f0 320 :brown t :am-rate 0.12 :am-depth 0.9 :gain 0.55 :stereo t)
         (render-noise tr 0 total :mode :lp :f0 90 :brown t :am-rate 0.2 :am-depth 0.6 :gain 0.35 :stereo t))
        (7 ; control core: server hum, cooling fans, electrical buzz, relay clicks
         (render-tone tr 0 total 60 60 :gain 0.03 :tremolo-rate 0.5 :tremolo-depth 0.2)
         (render-tone tr 0 total 120 120 :wave :saw :cutoff 500 :gain 0.025)
         (render-tone tr 0 total 180 180 :gain 0.012 :tremolo-rate 0.3 :tremolo-depth 0.5)
         (render-noise tr 0 total :mode :bp :f0 900 :resonance 0.2 :am-rate 40 :am-depth 0.15 :gain 0.09 :stereo t :rev 0.2)
         (render-noise tr 0 total :mode :hp :f0 4000 :am-rate 0.4 :am-depth 0.3 :gain 0.025 :stereo t)
         (render-tone tr 0 total 100 100 :wave :square :cutoff 2400 :resonance 0.2 :tremolo-rate 0.7 :tremolo-depth 0.6 :gain 0.014)
         (dotimes (i 12)
           (render-metal tr (rnd 0 (- n (sec 0.1))) (sec 0.02) :base (rnd 1500 2600) :hp 3500 :decay 0.004
                         :gain (rnd 0.08 0.18) :pan (rnd -0.8 0.8) :rev 0.4))
         (dotimes (i 3)
           (render-noise tr (rnd 0 (- n (sec 1.0))) (sec (rnd 0.2 0.6)) :mode :hp :f0 3000 :crackle 30 :crackle-only t
                         :gain 0.2 :pan (rnd -0.6 0.6))))
        (t ; evacuation control: exposed to the storm, wind howl, rain on metal
         (render-noise tr 0 total :mode :bp :f0 520 :resonance 0.6 :am-rate 0.25 :am-depth 0.8 :wander 1.2 :gain 0.12 :stereo t)
         (render-noise tr 0 total :mode :bp :f0 5000 :crackle 500 :crackle-only t :gain 0.07 :stereo t)
         (render-noise tr 0 total :mode :bp :f0 2800 :resonance 0.1 :am-rate 0.5 :am-depth 0.4 :gain 0.08 :stereo t)
         (render-noise tr 0 total :mode :lp :f0 130 :brown t :am-rate 0.2 :am-depth 0.7 :gain 0.5 :stereo t)
         (render-tone tr 0 total 40 40 :gain 0.03)
         (render-groan tr (sec 1.0))
         (render-groan tr (sec 6.0) :gain 0.04)))
      (freeverb (track-rev tr) (track-l tr) (track-r tr) :room 0.9 :damp 0.5 :wet 0.8 :passes 2)
      (let* ((loop (fold-loop (interleave (track-l tr) (track-r tr)) n x))
             (g (/ 0.03 (max 1.0e-6 (rms-of loop)))))
        (dotimes (i (length loop) loop) (setf (aref loop i) (* g (aref loop i))))))))

(defparameter *ambience*
  (coerce (loop for theme below 8 collect (to-pcm16 (make-ambience (if (= theme 4) 0 theme)))) 'simple-vector)
  "One looping bed per sector theme (theme 4 is unused and shares the service lock's).")

(defun make-underwater ()
  "A 6 s seamless loop heard with the head under water: a muffled rumble,
bubbles and a 70 BPM lub-dub heartbeat (exactly seven beats per loop)."
  (with-seed (909)
    (let* ((n (sec 6.0)) (x (sec 0.5)) (total (+ n x)) (tr (make-track total)))
      (render-noise tr 0 total :mode :lp :f0 180 :brown t :am-rate 0.5 :am-depth 0.5 :gain 0.7 :stereo t)
      (render-noise tr 0 total :mode :bp :f0 420 :resonance 0.3 :am-rate 2 :am-depth 0.6 :gain 0.05 :stereo t)
      (dotimes (beat 8)
        (let ((at (round (* beat (/ n 7)))))
          (render-tone tr at (sec 0.16) 70 42 :sweep 0.03 :decay 0.06 :gain 0.75)
          (render-tone tr (+ at (sec 0.28)) (sec 0.14) 62 40 :sweep 0.03 :decay 0.05 :gain 0.45)))
      (dotimes (i 28)
        (let ((f (rnd 250 700)))
          (render-tone tr (rnd 0 (- n (sec 0.1))) (sec (rnd 0.03 0.07)) f (* f (rnd 1.6 2.4)) :decay 0.02
                       :gain (rnd 0.04 0.12) :pan (rnd -0.7 0.7) :rev 0.5)))
      (freeverb (track-rev tr) (track-l tr) (track-r tr) :room 0.7 :damp 0.8 :wet 0.6 :passes 2)
      (let* ((loop (fold-loop (interleave (track-l tr) (track-r tr)) n x))
             (g (/ 0.08 (max 1.0e-6 (rms-of loop)))))
        (dotimes (i (length loop) loop) (setf (aref loop i) (* g (aref loop i))))))))

(defparameter *underwater* (make-underwater))

(defun make-rig-loop (seconds builder)
  "A seamless mono loop for the rig's continuous sounds."
  (with-seed (77)
    (let* ((n (sec seconds)) (x (sec 0.25)) (tr (make-track (+ n x))))
      (funcall builder tr (+ n x))
      (let ((stereo (fold-loop (interleave (track-l tr) (track-r tr)) n x))
            (mono (make-buffer n)))
        (dotimes (i n) (setf (aref mono i) (* 0.5 (+ (aref stereo (* 2 i)) (aref stereo (1+ (* 2 i)))))))
        (let ((g (/ 0.25 (max 1e-6 (rms-of mono))))) (dotimes (i n mono) (setf (aref mono i) (* g (aref mono i)))))))))

(defparameter *rig-hum*
  (make-rig-loop 2.0 (lambda (tr total)
                       (render-tone tr 0 total 45 45 :wave :saw :cutoff 320 :resonance 0.4 :gain 0.5 :tremolo-rate 2 :tremolo-depth 0.3)
                       (render-tone tr 0 total 90 90 :gain 0.3)
                       (render-tone tr 0 total 135 135 :wave :square :cutoff 900 :gain 0.06 :tremolo-rate 4 :tremolo-depth 0.5)))
  "The rig's engine hum, heard while it lives.")

(defparameter *main-roar*
  (make-rig-loop 3.0 (lambda (tr total)
                       (render-noise tr 0 total :mode :lp :f0 700 :gain 0.6 :brown t :wander 0.3 :am-rate 3 :am-depth 0.2)
                       (render-noise tr 0 total :mode :bp :f0 2400 :gain 0.25 :am-rate 7 :am-depth 0.4)
                       (render-noise tr 0 total :mode :hp :f0 6000 :gain 0.06)))
  "A burst main's water roaring down onto concrete.")

(defparameter *rig-beam*
  (make-rig-loop 1.0 (lambda (tr total)
                       (render-tone tr 0 total 880 880 :wave :saw :cutoff 4200 :resonance 0.3 :gain 0.3
                                    :vibrato-rate 9 :vibrato-depth 0.006)
                       (render-tone tr 0 total 1760 1760 :gain 0.15 :tremolo-rate 12 :tremolo-depth 0.4)
                       (render-noise tr 0 total :mode :hp :f0 5000 :gain 0.05)))
  "The cutting beam's whine, loudest as the beam sweeps past the listener.")


;;; ------------------------------------------------------------------
;;; Music: Gloopy renders in assets/music/ (48 kHz 16-bit stereo)

(defparameter *source-directory*
  (make-pathname :name nil :type nil :version nil
                 :defaults #.(or *compile-file-truename* *load-truename*))
  "This file's directory at compile time, the fallback for locating assets.")

(defun music-path (name)
  (let ((relative (format nil "assets/music/~A.wav" name)))
    (or (ignore-errors (asdf:system-relative-pathname "low-water" relative))
        (merge-pathnames (concatenate 'string "../" relative) *source-directory*))))

(defun read-music (name &optional (frames nil))
  "Read assets/music/NAME.wav as interleaved stereo 16-bit PCM."
  (let ((path (music-path name)))
    (if (not (probe-file path))
        (progn (warn "Missing music asset ~A; using silence." path)
               (make-array (* 2 (or frames +bar-length+)) :element-type '(signed-byte 16) :initial-element 0))
        (with-open-file (in path :element-type '(unsigned-byte 8))
          (let ((bytes (make-array (file-length in) :element-type '(unsigned-byte 8))))
            (read-sequence bytes in)
            (flet ((u32 (i) (logior (aref bytes i) (ash (aref bytes (+ i 1)) 8)
                                    (ash (aref bytes (+ i 2)) 16) (ash (aref bytes (+ i 3)) 24)))
                   (u16 (i) (logior (aref bytes i) (ash (aref bytes (+ i 1)) 8))))
              (let ((i 12) start size)
                (loop while (< (+ i 8) (length bytes))
                      do (let ((id (map 'string #'code-char (subseq bytes i (+ i 4)))) (n (u32 (+ i 4))))
                           (cond ((string= id "fmt ")
                                  (assert (and (= 1 (u16 (+ i 8))) (= 2 (u16 (+ i 10)))
                                               (= +sample-rate+ (u32 (+ i 12))) (= 16 (u16 (+ i 22))))
                                          () "~A must be 48 kHz 16-bit stereo PCM" path))
                                 ((string= id "data") (setf start (+ i 8) size n)))
                           (incf i (+ 8 n (logand n 1)))))
                (let* ((count (floor (min size (- (length bytes) start)) 2))
                       (count (if frames (min count (* 2 frames)) count))
                       (out (make-array (if frames (* 2 frames) count) :element-type '(signed-byte 16)
                                                                       :initial-element 0)))
                  (dotimes (k count out)
                    (let ((v (u16 (+ start (* 2 k)))))
                      (setf (aref out k) (if (>= v 32768) (- v 65536) v))))))))))))

;; In a browser the page fetches the score while the game runs. RECEIVE-MUSIC
;; (src/platform/browser.lisp) puts it here, and until then there is none.
(defstruct (music-set (:constructor make-music-set (prefix bar-length bars &key boss-sector)))
  "A mission's looping stems (exploration, tension, combat) and, optionally, a
boss stem that replaces the combat layer in sector BOSS-SECTOR."
  prefix (bar-length 0 :type fixnum) (bars 0 :type fixnum) (stems #() :type simple-vector) boss boss-sector)

(defun load-music-set (set)
  #-egcl-js
  (let ((frames (* (music-set-bar-length set) (music-set-bars set))) (prefix (music-set-prefix set)))
    (setf (music-set-stems set)
          (vector (read-music (format nil "~A-exploration" prefix) frames)
                  (read-music (format nil "~A-tension" prefix) frames)
                  (read-music (format nil "~A-combat" prefix) frames)))
    (when (music-set-boss-sector set)
      (setf (music-set-boss set) (read-music (format nil "~A-boss" prefix) frames))))
  set)

(defun music-set-frames (set) (* (music-set-bar-length set) (music-set-bars set)))

(defparameter *music-sets*
  ;; One per mission: Intake Station, Tidal Locks, Storm Deck, Control Core.
  (vector (load-music-set (make-music-set "mission" +bar-length+ +mission-bars+))
          (load-music-set (make-music-set "tidal" 160000 8))       ; 72 BPM
          (load-music-set (make-music-set "storm" 96000 12))       ; 120 BPM
          (load-music-set (make-music-set "core" 115200 8 :boss-sector 4)))) ; 100 BPM

(defun make-stems ()
  "Mission 1's three stems (exploration, tension, combat), each exactly one loop."
  (music-set-stems (svref *music-sets* 0)))

(defparameter *mission-stems* (make-stems))
(defun load-cue (name)
  #+egcl-js (progn name (make-array 0 :element-type '(signed-byte 16)))
  #-egcl-js (read-music name))

(defparameter *title-cue* (load-cue "title"))
(defparameter *victory-cue* (load-cue "victory"))
(defparameter *defeat-cue* (load-cue "defeat"))
(defparameter *credits-cue* (load-cue "credits") "Played instead of the stinger when the campaign is complete.")

;;; ------------------------------------------------------------------
;;; Positional panning

(defun %positional-gains (lx lz cos-yaw sin-yaw sx sz)
  (declare (type single-float lx lz cos-yaw sin-yaw sx sz))
  (let* ((dx (- sx lx)) (dz (- sz lz))
         (d (sqrt (+ (* dx dx) (* dz dz))))
         (right (+ (* dx cos-yaw) (* dz sin-yaw)))
         (front (- (* dx sin-yaw) (* dz cos-yaw)))
         (pan (if (< d 0.05) 0.0 (* 0.85 (max -1.0 (min 1.0 (/ right d))))))
         (behind (if (and (< front 0.0) (> d 0.05)) (+ 1.0 (* 0.2 (/ front d))) 1.0))
         (gain (* behind (/ 1.0 (+ 1.0 (* 0.16 d)))))
         (angle (* (+ pan 1.0) 0.7853982)))
    (declare (type single-float dx dz d right front pan behind gain angle))
    (values (* gain 1.4142135 (cos angle)) (* gain 1.4142135 (sin angle)) d)))

(defun positional-gains (listener-x listener-z yaw source-x source-z)
  "Left and right gains for a mono source: distance falloff, constant-power pan
(the listener's right is (cos yaw, sin yaw)), and a slight drop behind."
  (let ((yaw (float yaw 1.0)))
    (multiple-value-bind (l r)
        (%positional-gains (float listener-x 1.0) (float listener-z 1.0) (cos yaw) (sin yaw)
                           (float source-x 1.0) (float source-z 1.0))
      (values l r))))

(defun pan-warning (game)
  "Compatibility wrapper: gains for the game's last warning position."
  (positional-gains (game-x game) (game-z game) (game-yaw game)
                    (funcall 'game-warning-x game) (funcall 'game-warning-z game)))

;;; ------------------------------------------------------------------
;;; Mixer

(defstruct voice
  (active nil) (data (make-array 2 :element-type '(signed-byte 16) :initial-element 0) :type pcm16) (channels 1 :type fixnum)
  (frames 0 :type fixnum) (pos 0 :type fixnum) (rate 65536 :type fixnum)
  (gain 1.0 :type single-float) (left 1.0 :type single-float) (right 1.0 :type single-float)
  (positional nil) (x 0.0 :type single-float) (z 0.0 :type single-float)
  (lowpass 1.0 :type single-float) (state-l 0.0 :type single-float) (state-r 0.0 :type single-float)
  (priority 0 :type fixnum) (warning nil))

(defconstant +voices+ 24)

(defstruct (mixer (:constructor make-mixer ()))
  (lock #+egcl (egcl-thread:make-mutex :name "mixer") #-egcl (bt:make-lock "mixer"))
  (thread nil) (running nil)
  (stems *mission-stems* :type simple-vector)
  (set (svref *music-sets* 0)) (boss nil) (boss-on nil) (game nil)
  (rig-pos 0 :type fixnum) (rig-hum 0.0 :type single-float) (rig-beam 0.0 :type single-float)
  (rig-left 0.0 :type single-float) (rig-right 0.0 :type single-float)
  ;; The burst main's roar: loop position, level and stereo gains.
  (burst-pos 0 :type fixnum) (burst-level 0.0 :type single-float)
  (burst-left 0.0 :type single-float) (burst-right 0.0 :type single-float)
  (cursor 0 :type fixnum) (bar-intensity 0 :type fixnum)
  ;; The highest intensity the game asked for since the last bar line.
  (peak-intensity 0 :type fixnum)
  (tension 0.0 :type single-float) (combat 0.0 :type single-float)
  (cue :mission) (active :mission)
  (main :mission) (main-pos 0 :type fixnum) (main-gain 1.0 :type single-float) (main-step 0.0 :type single-float)
  (fade nil) (fade-pos 0 :type fixnum) (fade-gain 0.0 :type single-float) (fade-step 0.0 :type single-float)
  (pause 0.0 :type single-float) (lp-l 0.0 :type single-float) (lp-r 0.0 :type single-float)
  (duck 1.0 :type single-float) (warning 0 :type fixnum)
  (theme 0 :type fixnum) (amb-theme 0 :type fixnum) (amb-pos 0 :type fixnum)
  (amb-old -1 :type fixnum) (amb-old-pos 0 :type fixnum) (amb-mix 1.0 :type single-float)
  (amb-gain 0.0 :type single-float)
  (limiter 0.0 :type single-float)
  ;; Player volume settings as gains: MUSIC scales the score, EFFECTS the sound
  ;; effects and ambience.
  (music-volume 1.0 :type single-float) (effects-volume 1.0 :type single-float)
  (flood 0.0 :type single-float) (under 0.0 :type single-float) (drowning 0.0 :type single-float)
  (uw-pos 0 :type fixnum)
  (uw-l1 0.0 :type single-float) (uw-l2 0.0 :type single-float)
  (uw-r1 0.0 :type single-float) (uw-r2 0.0 :type single-float)
  (thunder (* 14 +sample-rate+) :type fixnum)
  (voices (coerce (loop repeat +voices+ collect (make-voice)) 'simple-vector) :type simple-vector)
  (random (seeded-random-state 77))
  (music (make-buffer (* 2 +audio-block+)) :type sample-buffer)
  (bed (make-buffer (* 2 +audio-block+)) :type sample-buffer)
  (fx (make-buffer (* 2 +audio-block+)) :type sample-buffer))

(defconstant +rise+ (/ 1.0 (* 0.15 +sample-rate+)) "Layer fade-in rate per sample (one-pole).")
(defconstant +fall+ (/ 1.0 (* 1.0 +sample-rate+)) "Layer fade-out rate per sample (one-pole).")

(defun cue-data (cue)
  (ecase cue (:title *title-cue*) (:victory *victory-cue*) (:defeat *defeat-cue*) (:credits *credits-cue*)))

(defun start-voice (mixer effect left right &key positional (x 0.0) (z 0.0) (gain 1.0))
  (let* ((voices (mixer-voices mixer))
         (priority (effect-priority effect))
         (slot (or (find nil voices :key #'voice-active)
                   ;; steal the lowest-priority, oldest voice, never one that outranks us
                   (let ((best nil))
                     (loop for v across voices
                           when (and (<= (voice-priority v) priority)
                                     (or (null best)
                                         (< (voice-priority v) (voice-priority best))
                                         (and (= (voice-priority v) (voice-priority best))
                                              (> (voice-pos v) (voice-pos best)))))
                             do (setf best v))
                     best))))
    (when slot
      (let* ((state (mixer-random mixer))
             (variants (effect-variants effect))
             (sound (svref variants (random (length variants) state)))
             (pitch (effect-pitch effect)) (jitter (effect-jitter effect))
             (rate (* 65536.0 (+ 1.0 (if (> pitch 0.0) (- (random (* 2.0 pitch) state) pitch) 0.0))))
             (g (* (float gain 1.0) (effect-gain effect)
                   (if (> jitter 0.0) (- 1.0 (random jitter state)) 1.0))))
        (setf (voice-active slot) t
              (voice-data slot) (sound-data sound) (voice-channels slot) (sound-channels sound)
              (voice-frames slot) (sound-frames sound) (voice-pos slot) 0 (voice-rate slot) (round rate)
              (voice-gain slot) g (voice-left slot) (float left 1.0) (voice-right slot) (float right 1.0)
              (voice-positional slot) positional (voice-x slot) (float x 1.0) (voice-z slot) (float z 1.0)
              (voice-lowpass slot) 1.0 (voice-state-l slot) 0.0 (voice-state-r slot) 0.0
              (voice-priority slot) priority (voice-warning slot) (effect-warning effect))
        slot))))

(defun queue-effects (mixer events)
  "Start voices for a frame's events: keywords, or (kind x z) lists for sources
in the world. Unknown or malformed events are ignored. Safe to call while the
audio thread mixes."
  (when events
    (#+egcl egcl-thread:with-mutex #-egcl bt:with-lock-held ((mixer-lock mixer))
      (%queue-effects mixer events))))

(defun drone-near-p (mixer x z)
  "True when a drone is within 2 m of (X, Z) in the game the mixer listens to."
  (let ((game (mixer-game mixer)))
    (and game
         (some (lambda (m) (and (eq (machine-kind m) :drone)
                                (< (+ (expt (- (machine-x m) x) 2) (expt (- (machine-z m) z) 2)) 4.0)))
               (game-machines game)))))

(defun %queue-effects (mixer events)
  ;; The exit hatch is the main sound when the game emits :gate alongside it.
  (when (member :hatch events)
    (setf events (remove :gate events)))
  (dolist (event events)
    (let* ((kind (if (consp event) (car event) event))
           (x (and (consp event) (consp (cdr event)) (second event)))
           (z (and (consp event) (consp (cdr event)) (consp (cddr event)) (third event)))
           (positional (and (realp x) (realp z))))
      (case kind
        (:victory (setf (mixer-cue mixer) :victory))
        (:defeat (setf (mixer-cue mixer) :defeat))
        (t
         (let* ((kind (if (and (eq kind :sentinel-warning) positional (drone-near-p mixer x z)) :drone-warning kind))
                (key (case kind
                       (:footstep (if (member (mixer-theme mixer) '(1 2)) :footstep-metal :footstep-concrete))
                       (:footstep-water (if (> (mixer-flood mixer) 0.3) :footstep-wade :footstep-water))
                       (t kind)))
                (effect (and (keywordp key) (gethash key *effects*))))
           (when effect
             (if positional
                 (start-voice mixer effect 0.0 0.0 :positional t :x x :z z)
                 (start-voice mixer effect 1.0 1.0)))))))))

(defun transition (mixer cue)
  "Switch the playing music source when the requested cue changes."
  (let ((old (mixer-main mixer)))
    (flet ((fade-out (seconds)
             (when old
               (setf (mixer-fade mixer) old (mixer-fade-pos mixer) (mixer-main-pos mixer)
                     (mixer-fade-gain mixer) (mixer-main-gain mixer)
                     (mixer-fade-step mixer) (/ -1.0 (* seconds +sample-rate+)))))
           (start (source gain seconds)
             (setf (mixer-main mixer) source (mixer-main-pos mixer) 0 (mixer-main-gain mixer) gain
                   (mixer-main-step mixer) (if (> seconds 0) (/ 1.0 (* seconds +sample-rate+)) 0.0))))
      (ecase cue
        (:mission
         (unless (eq old :mission)
           (fade-out 0.5)
           (start :mission 0.0 0.3)
           (setf (mixer-cursor mixer) 0 (mixer-tension mixer) 0.0 (mixer-combat mixer) 0.0
                 (mixer-bar-intensity mixer) 0 (mixer-peak-intensity mixer) 0)))
        (:title
         (unless (member old '(:title :victory :credits))
           (fade-out 1.0)
           (start :title 0.0 1.5)))
        ((:victory :defeat :credits)
         (fade-out 0.3)
         (start cue 1.0 0.0)))
      (setf (mixer-active mixer) cue))))

(defun render-music (mixer intensity frames)
  (declare (optimize (speed 3) (safety 0)) (type fixnum intensity frames))
  (let ((out (mixer-music mixer)))
    (declare (type sample-buffer out))
    (fill out 0.0)
    (dotimes (which 2)
      (let ((source (if (zerop which) (mixer-main mixer) (mixer-fade mixer)))
            (gain (if (zerop which) (mixer-main-gain mixer) (mixer-fade-gain mixer)))
            (step (if (zerop which) (mixer-main-step mixer) (mixer-fade-step mixer)))
            (pos (if (zerop which) (mixer-main-pos mixer) (mixer-fade-pos mixer))))
        (declare (type single-float gain step) (type fixnum pos))
        (cond
          ((and (eq source :mission) (zerop (length (music-set-stems (mixer-set mixer)))))) ; not here yet
          ((eq source :mission)
           (let* ((set (mixer-set mixer))
                  (stems (music-set-stems set))
                  (e (svref stems 0)) (te (svref stems 1)) (normal (svref stems 2))
                  (boss (or (music-set-boss set) normal))
                  (bar (music-set-bar-length set)) (frames-in-loop (music-set-frames set))
                  (wanted (mixer-boss mixer))
                  (boss-on nil)
                  (cursor (mixer-cursor mixer)) (bi (mixer-bar-intensity mixer))
                  ;; Intensity flickers as machines move in and out of range, so the
                  ;; layer chosen at a bar line is the peak since the previous one.
                  (peak (max (mixer-peak-intensity mixer) intensity))
                  (tn (mixer-tension mixer)) (cb (mixer-combat mixer)))
             (declare (type pcm16 e te normal boss) (type fixnum cursor bi bar frames-in-loop peak)
                      (type single-float tn cb))
             (setf boss-on (and wanted (music-set-boss set) (mixer-boss-on mixer)))
             (dotimes (f frames)
               (when (zerop (rem cursor bar))
                 ;; Layer changes, and the boss layer, take effect only on a bar line.
                 (setf boss-on (and wanted (music-set-boss set) t)
                       bi (if boss-on 2 (max 0 (min 2 peak)))
                       peak intensity))
               (let ((tt (if (>= bi 1) 1.0 0.0)) (tc (if (>= bi 2) 1.0 0.0)))
                 (incf tn (* (if (> tt tn) +rise+ +fall+) (- tt tn)))
                 (incf cb (* (if (> tc cb) +rise+ +fall+) (- tc cb))))
               (let* ((i (* 2 cursor)) (co (if boss-on boss normal))
                      (g (* gain +pcm-scale+)))
                 (declare (type pcm16 co))
                 (incf (aref out (* 2 f)) (* g (+ (aref e i) (* tn (aref te i)) (* cb (aref co i)))))
                 (incf (aref out (1+ (* 2 f)))
                       (* g (+ (aref e (1+ i)) (* tn (aref te (1+ i))) (* cb (aref co (1+ i)))))))
               (setf gain (max 0.0 (min 1.0 (+ gain step))))
               (incf cursor) (when (>= cursor frames-in-loop) (setf cursor 0)))
             (setf (mixer-cursor mixer) cursor (mixer-bar-intensity mixer) bi (mixer-boss-on mixer) boss-on
                   (mixer-peak-intensity mixer) peak
                   (mixer-tension mixer) tn (mixer-combat mixer) cb)))
          (source
           (let* ((data (cue-data source)) (n (floor (length data) 2)) (looping (eq source :title)))
             (declare (type pcm16 data) (type fixnum n))
             (dotimes (f frames)
               (when (and looping (>= pos n)) (setf pos 0))
               (when (< pos n)
                 (let ((g (* gain +pcm-scale+)))
                   (incf (aref out (* 2 f)) (* g (aref data (* 2 pos))))
                   (incf (aref out (1+ (* 2 f))) (* g (aref data (1+ (* 2 pos)))))))
               (setf gain (max 0.0 (min 1.0 (+ gain step))))
               (incf pos)))))
        (if (zerop which)
            (setf (mixer-main-gain mixer) gain (mixer-main-pos mixer) pos)
            (setf (mixer-fade-gain mixer) gain (mixer-fade-pos mixer) pos))))
    ;; Chain the stinger into the title; retire finished sources.
    (let ((main (mixer-main mixer)))
      (when (member main '(:victory :defeat :credits))
        (let ((n (floor (length (the pcm16 (cue-data main))) 2)))
          (cond ((and (member main '(:victory :credits)) (>= (mixer-main-pos mixer) (- n (* 2 +sample-rate+))))
                 (setf (mixer-fade mixer) main (mixer-fade-pos mixer) (mixer-main-pos mixer)
                       (mixer-fade-gain mixer) 1.0 (mixer-fade-step mixer) (/ -1.0 (* 2 +sample-rate+))
                       (mixer-main mixer) :title (mixer-main-pos mixer) 0 (mixer-main-gain mixer) 0.0
                       (mixer-main-step mixer) (/ 1.0 (* 3 +sample-rate+))))
                ((>= (mixer-main-pos mixer) n) (setf (mixer-main mixer) nil))))))
    (when (and (mixer-fade mixer) (<= (mixer-fade-gain mixer) 0.0))
      (setf (mixer-fade mixer) nil))))

(defun render-ambience (mixer theme frames)
  (declare (optimize (speed 3) (safety 0)) (type fixnum theme frames))
  (let ((out (mixer-bed mixer)))
    (declare (type sample-buffer out))
    (when (/= theme (mixer-amb-theme mixer))
      (setf (mixer-amb-old mixer) (mixer-amb-theme mixer) (mixer-amb-old-pos mixer) (mixer-amb-pos mixer)
            (mixer-amb-theme mixer) theme (mixer-amb-mix mixer) 0.0))
    (let* ((target (case (mixer-active mixer) ((:mission :paused) 1.0) ((:victory :defeat) 0.35) (t 0.0)))
           (g0 (mixer-amb-gain mixer))
           (g1 (+ g0 (* (- target g0) (min 1.0 (/ (float frames 1.0) (* 1.5 +sample-rate+))))))
           (m0 (mixer-amb-mix mixer))
           (m1 (min 1.0 (+ m0 (/ (float frames 1.0) (* 2.0 +sample-rate+)))))
           (new (svref *ambience* (mixer-amb-theme mixer)))
           (old-index (mixer-amb-old mixer))
           (old (if (>= old-index 0) (svref *ambience* old-index) new))
           (pos (mixer-amb-pos mixer)) (opos (mixer-amb-old-pos mixer))
           (n (floor (length new) 2)) (on (floor (length old) 2)))
      (declare (type single-float target g0 g1 m0 m1) (type pcm16 new old)
               (type fixnum old-index pos opos n on))
      (dotimes (f frames)
        (let* ((u (/ (float f 1.0) (float frames 1.0)))
               (g (+ g0 (* u (- g1 g0))))
               (m (+ m0 (* u (- m1 m0))))
               (a (* g m +pcm-scale+)) (b (if (>= old-index 0) (* g (- 1.0 m) +pcm-scale+) 0.0)))
          (setf (aref out (* 2 f)) (+ (* a (aref new (* 2 pos))) (* b (aref old (* 2 opos))))
                (aref out (1+ (* 2 f))) (+ (* a (aref new (1+ (* 2 pos)))) (* b (aref old (1+ (* 2 opos))))))
          (incf pos) (when (>= pos n) (setf pos 0))
          (incf opos) (when (>= opos on) (setf opos 0))))
      (setf (mixer-amb-gain mixer) g1 (mixer-amb-mix mixer) m1 (mixer-amb-pos mixer) pos
            (mixer-amb-old-pos mixer) opos)
      (when (>= m1 1.0) (setf (mixer-amb-old mixer) -1)))))

(defun render-voices (mixer lx lz cos-yaw sin-yaw frames)
  (declare (optimize (speed 3) (safety 0)) (type single-float lx lz cos-yaw sin-yaw) (type fixnum frames))
  (let ((out (mixer-fx mixer)) (warning 0) (step (/ 1.0 (float frames 1.0))))
    (declare (type sample-buffer out) (type fixnum warning) (type single-float step))
    (fill out 0.0)
    (loop for v across (the simple-vector (mixer-voices mixer))
          when (voice-active v)
            do (let* ((data (voice-data v)) (stereo (= 2 (voice-channels v)))
                      (last (1- (voice-frames v))) (pos (voice-pos v)) (rate (voice-rate v))
                      (gl0 (voice-left v)) (gr0 (voice-right v)) (gl1 gl0) (gr1 gr0)
                      (lp (voice-lowpass v)) (sl (voice-state-l v)) (sr (voice-state-r v)))
                 (declare (type pcm16 data) (type fixnum last pos rate)
                          (type single-float gl0 gr0 gl1 gr1 lp sl sr))
                 (if (voice-positional v)
                     (multiple-value-bind (l r d) (%positional-gains lx lz cos-yaw sin-yaw (voice-x v) (voice-z v))
                       (declare (type single-float l r d))
                       (setf gl1 (* l (voice-gain v)) gr1 (* r (voice-gain v))
                             lp (max 0.25 (min 1.0 (- 1.0 (* 0.03 d)))))
                       (when (zerop pos) (setf gl0 gl1 gr0 gr1)))
                     (setf gl1 (voice-gain v) gr1 (voice-gain v) gl0 gl1 gr0 gr1))
                 (dotimes (f frames)
                   (let ((i (ash pos -16)))
                     (declare (type fixnum i))
                     (when (>= i last) (setf (voice-active v) nil) (return))
                     (let* ((fr (* (float (logand pos #xffff) 1.0) 1.5258789e-5))
                            (u (* f step))
                            (gl (+ gl0 (* u (- gl1 gl0)))) (gr (+ gr0 (* u (- gr1 gr0))))
                            (xl 0.0) (xr 0.0))
                       (declare (type single-float fr u gl gr xl xr))
                       (if stereo
                           (let ((j (* 2 i)))
                             (setf xl (+ (aref data j) (* fr (- (aref data (+ j 2)) (aref data j))))
                                   xr (+ (aref data (1+ j)) (* fr (- (aref data (+ j 3)) (aref data (1+ j)))))))
                           (setf xl (+ (aref data i) (* fr (- (aref data (1+ i)) (aref data i)))) xr xl))
                       (setf xl (* xl +pcm-scale+) xr (* xr +pcm-scale+))
                       (incf sl (* lp (- xl sl))) (incf sr (* lp (- xr sr)))
                       (incf (aref out (* 2 f)) (* gl sl))
                       (incf (aref out (1+ (* 2 f))) (* gr sr))
                       (incf pos rate))))
                 (setf (voice-pos v) pos (voice-left v) gl1 (voice-right v) gr1
                       (voice-lowpass v) lp (voice-state-l v) sl (voice-state-r v) sr)
                 (when (and (voice-active v) (voice-warning v))
                   (setf warning (max warning (floor (- (ash last 16) pos) rate))))))
    (setf (mixer-warning mixer) warning)))

(defun render-rig (mixer game lx lz cos-yaw sin-yaw frames)
  "While a rig lives, add its hum and the whine of its sweeping beam (or beams),
placed at the rig and loudest as a beam points at the listener."
  (declare (optimize (speed 3) (safety 0)) (type single-float lx lz cos-yaw sin-yaw) (type fixnum frames))
  (let* ((rig (find-if (lambda (m) (and (eq (machine-kind m) :rig) (plusp (machine-health m))))
                       (game-machines game)))
         (h0 (mixer-rig-hum mixer)) (b0 (mixer-rig-beam mixer))
         (l0 (mixer-rig-left mixer)) (r0 (mixer-rig-right mixer))
         (h1 0.0) (b1 0.0) (l1 l0) (r1 r0))
    (declare (type single-float h0 b0 l0 r0 h1 b1 l1 r1))
    (when rig
      (let ((rx (float (machine-x rig) 1.0)) (rz (float (machine-z rig) 1.0)))
        (multiple-value-bind (l r) (%positional-gains lx lz cos-yaw sin-yaw rx rz)
          (setf l1 l r1 r h1 1.0))
        (let* ((bearing (float (atan (- lx rx) (- rz lz)) 1.0))
               (angles (if (fboundp 'rig-beam-angles)
                           (funcall 'rig-beam-angles rig)
                           (list (funcall 'machine-angle rig))))
               (near (loop for a in angles
                           maximize (let ((d (- (mod (+ (- (float a 1.0) bearing) 3.1415927) 6.2831855) 3.1415927)))
                                      (declare (type single-float d))
                                      (exp (- (* (/ d 0.45) (/ d 0.45))))))))
          (setf b1 (+ 0.06 (* 0.94 (float near 1.0)))))))
    (when (or (> h0 1.0e-4) (> h1 0.0))
      (let ((out (mixer-fx mixer)) (hum *rig-hum*) (beam *rig-beam*) (pos (mixer-rig-pos mixer))
            (step (/ 1.0 (float frames 1.0))))
        (declare (type sample-buffer out hum beam) (type fixnum pos) (type single-float step))
        (dotimes (f frames)
          (let* ((u (* f step))
                 (h (+ h0 (* u (- h1 h0)))) (b (+ b0 (* u (- b1 b0))))
                 (gl (+ l0 (* u (- l1 l0)))) (gr (+ r0 (* u (- r1 r0))))
                 (x (+ (* 0.35 h (aref hum (mod pos (length hum))))
                       (* 0.65 h b (aref beam (mod pos (length beam)))))))
            (declare (type single-float u h b gl gr x))
            (incf (aref out (* 2 f)) (* gl x))
            (incf (aref out (1+ (* 2 f))) (* gr x))
            (incf pos)))
        (setf (mixer-rig-pos mixer) (mod pos 96000))))
    (setf (mixer-rig-hum mixer) h1 (mixer-rig-beam mixer) b1 (mixer-rig-left mixer) l1 (mixer-rig-right mixer) r1)))

(defun render-burst-main (mixer game lx lz cos-yaw sin-yaw frames)
  "The burst main roars from where it pours, as hard as it is pouring."
  (declare (optimize (speed 3) (safety 0)) (type single-float lx lz cos-yaw sin-yaw) (type fixnum frames))
  (let* ((main (burst-main (current-sector game)))
         (g0 (mixer-burst-level mixer)) (l0 (mixer-burst-left mixer)) (r0 (mixer-burst-right mixer))
         (target (if main (float (burst-flow game) 1.0) 0.0))
         ;; Eased over about half a second, as the water itself chokes back.
         (g1 (+ g0 (* 0.02 (- target g0))))
         (l1 l0) (r1 r0))
    (declare (type single-float g0 l0 r0 target g1 l1 r1))
    (when main
      (multiple-value-bind (l r)
          (%positional-gains lx lz cos-yaw sin-yaw (float (second main) 1.0) (float (third main) 1.0))
        (setf l1 l r1 r)))
    (when (> (max g0 g1) 1.0e-3)
      (let ((out (mixer-fx mixer)) (roar *main-roar*) (pos (mixer-burst-pos mixer))
            (step (/ 1.0 (float frames 1.0))))
        (declare (type sample-buffer out roar) (type fixnum pos) (type single-float step))
        (dotimes (f frames)
          (let* ((u (* f step))
                 (x (* 0.5 (+ g0 (* u (- g1 g0))) (aref roar (mod pos (length roar))))))
            (declare (type single-float u x))
            (incf (aref out (* 2 f)) (* (+ l0 (* u (- l1 l0))) x))
            (incf (aref out (1+ (* 2 f))) (* (+ r0 (* u (- r1 r0))) x))
            (incf pos)))
        (setf (mixer-burst-pos mixer) (mod pos 144000))))
    (setf (mixer-burst-level mixer) (if (< g1 1.0e-3) 0.0 g1)
          (mixer-burst-left mixer) l1 (mixer-burst-right mixer) r1)))

(defun mix-chunk (mixer game buffer offset frames)
  (declare (optimize (speed 3) (safety 0)) (type sample-buffer buffer) (type fixnum offset frames))
  (let* ((status (game-status game))
         (requested (mixer-cue mixer))
         (cue (cond ((and (eq requested :mission) (eq status :won)) :victory)
                    ((and (eq requested :mission) (eq status :lost)) :defeat)
                    (t requested)))
         (mission (let ((m (if (fboundp 'game-mission) (funcall 'game-mission game) 0)))
                    (if (typep m '(integer 0 3)) m 0)))
         ;; Completing the last mission plays the campaign's ending piece.
         (cue (if (and (eq cue :victory) (= mission 3) (> (length *credits-cue*) (* 2 +bar-length+))) :credits cue))
         (paused (eq cue :paused))
         (theme (let ((s (ignore-errors (sector-theme (current-sector game)))))
                  (if (typep s '(integer 0 7)) s 0)))
         (intensity (let ((i (game-intensity game))) (if (typep i 'fixnum) i 0)))
         (yaw (float (game-yaw game) 1.0)))
    (declare (type fixnum theme intensity) (type single-float yaw))
    (setf (mixer-theme mixer) theme (mixer-game mixer) game)
    ;; Each mission has its own score; the Control Core's boss sector forces its boss layer.
    (let ((set (svref *music-sets* mission)))
      (unless (eq set (mixer-set mixer))
        (setf (mixer-set mixer) set (mixer-stems mixer) (music-set-stems set)
              (mixer-cursor mixer) 0 (mixer-boss-on mixer) nil))
      (setf (mixer-boss mixer)
            (and (music-set-boss-sector set) (eq (game-status game) :playing)
                 (eql (game-sector-index game) (music-set-boss-sector set)))))
    (unless (or paused (eq cue (mixer-active mixer))
                (not (member cue '(:mission :title :victory :defeat :credits))))
      (transition mixer cue))
    (when (and paused (not (member (mixer-active mixer) '(:mission :title))))
      (setf paused nil))
    (render-music mixer intensity frames)
    (render-ambience mixer theme frames)
    ;; Thunder arrives as :thunder events, synchronized with lightning on screen.
    (render-voices mixer (float (game-x game) 1.0) (float (game-z game) 1.0) (cos yaw) (sin yaw) frames)
    (render-rig mixer game (float (game-x game) 1.0) (float (game-z game) 1.0) (cos yaw) (sin yaw) frames)
    (render-burst-main mixer game (float (game-x game) 1.0) (float (game-z game) 1.0) (cos yaw) (sin yaw) frames)
    ;; Flood depth (for wading) and the drowning state, when the game has them.
    (let ((flood (if (fboundp 'game-flood) (funcall 'game-flood game) 0.0))
          (drowning (if (fboundp 'game-drowning) (funcall 'game-drowning game) 0.0)))
      (setf (mixer-flood mixer) (if (realp flood) (float flood 1.0) 0.0)
            (mixer-drowning mixer) (if (realp drowning) (float drowning 1.0) 0.0)))
    (let* ((music (mixer-music mixer)) (bed (mixer-bed mixer)) (fx (mixer-fx mixer))
           (under (and (eq (mixer-active mixer) :mission) (not paused) (fboundp 'head-under-p)
                       (funcall 'head-under-p game)))
           (w0 (mixer-under mixer))
           (w1 (+ w0 (* (- (if under 1.0 0.0) w0)
                        (min 1.0 (/ (float frames 1.0) (* (if under 0.08 0.35) +sample-rate+))))))
           (heart (+ 0.7 (* 0.06 (min 10.0 (mixer-drowning mixer)))))
           (water *underwater*) (wn (floor (length water) 2)) (wpos (mixer-uw-pos mixer))
           (ul1 (mixer-uw-l1 mixer)) (ul2 (mixer-uw-l2 mixer)) (ur1 (mixer-uw-r1 mixer)) (ur2 (mixer-uw-r2 mixer))
           (p0 (mixer-pause mixer))
           (p1 (+ p0 (* (- (if paused 1.0 0.0) p0) (min 1.0 (/ (float frames 1.0) (* 0.2 +sample-rate+))))))
           (d0 (mixer-duck mixer))
           (dt (if (plusp (mixer-warning mixer)) 0.56 1.0))
           (d1 (+ d0 (* (- dt d0) (min 1.0 (/ (float frames 1.0) (* (if (< dt d0) 0.03 0.4) +sample-rate+))))))
           (lpl (mixer-lp-l mixer)) (lpr (mixer-lp-r mixer)) (env (mixer-limiter mixer))
           (release (exp (/ -1.0 (* 0.15 +sample-rate+))))
           (mv (mixer-music-volume mixer)) (ev (mixer-effects-volume mixer)))
      (declare (type sample-buffer music bed fx water) (type fixnum wn wpos)
               (type single-float p0 p1 d0 dt d1 lpl lpr env release w0 w1 heart ul1 ul2 ur1 ur2 mv ev))
      (dotimes (f frames)
        (let* ((u (/ (float f 1.0) (float frames 1.0)))
               (p (+ p0 (* u (- p1 p0))))
               (duck (+ d0 (* u (- d1 d0))))
               (a (- 1.0 (* 0.93 p)))
               (g (* duck (- 1.0 (* 0.6 p))))
               (ml (+ (* mv (aref music (* 2 f))) (* ev (aref bed (* 2 f)))))
               (mr (+ (* mv (aref music (1+ (* 2 f)))) (* ev (aref bed (1+ (* 2 f)))))))
          (declare (type single-float u p duck a g ml mr))
          (incf lpl (* a (- ml lpl))) (incf lpr (* a (- mr lpr)))
          (let* ((w (+ w0 (* u (- w1 w0))))
                 ;; Under water everything is muffled by two one-pole stages (about
                 ;; 450 Hz when fully under), ducked, and the underwater bed fades in.
                 (b (- 1.0 (* 0.94 w)))
                 (dry-l (+ (* g lpl) (* ev (aref fx (* 2 f)))))
                 (dry-r (+ (* g lpr) (* ev (aref fx (1+ (* 2 f)))))))
            (declare (type single-float w b dry-l dry-r))
            (incf ul1 (* b (- dry-l ul1))) (incf ul2 (* b (- ul1 ul2)))
            (incf ur1 (* b (- dry-r ur1))) (incf ur2 (* b (- ur1 ur2)))
            (setf dry-l (* ul2 (- 1.0 (* 0.45 w))) dry-r (* ur2 (- 1.0 (* 0.45 w))))
            (when (> w 1.0e-4)
              (incf dry-l (* ev w heart (aref water (* 2 wpos))))
              (incf dry-r (* ev w heart (aref water (1+ (* 2 wpos))))))
            (incf wpos) (when (>= wpos wn) (setf wpos 0))
          (let* ((l dry-l)
                 (r dry-r)
                 (level (max (abs l) (abs r))))
            (declare (type single-float l r level))
            (setf env (if (> level env) level (* env release)))
            (let ((limit (if (> env 0.89) (/ 0.89 env) 1.0)))
              (setf (aref buffer (+ offset (* 2 f))) (max -1.0 (min 1.0 (* l limit)))
                    (aref buffer (+ offset 1 (* 2 f))) (max -1.0 (min 1.0 (* r limit)))))))))
      (flet ((flush (x) (if (< (abs x) 1.0e-20) 0.0 x)))
        (setf (mixer-under mixer) w1 (mixer-uw-pos mixer) wpos
              (mixer-uw-l1 mixer) (flush ul1) (mixer-uw-l2 mixer) (flush ul2)
              (mixer-uw-r1 mixer) (flush ur1) (mixer-uw-r2 mixer) (flush ur2)))
      (setf (mixer-pause mixer) p1 (mixer-duck mixer) d1 (mixer-lp-l mixer) lpl (mixer-lp-r mixer) lpr
            (mixer-limiter mixer) (if (< env 1.0e-20) 0.0 env)))))

(defun volume-gain (step)
  "Gain for a volume setting from 0 to 10, on a roughly perceptual (squared) curve."
  (let ((k (/ (max 0 (min 10 step)) 10.0))) (* k k)))

(defun set-mixer-volumes (mixer music effects)
  "Apply volume settings (0 to 10) to MIXER. Safe while the audio thread mixes."
  (#+egcl egcl-thread:with-mutex #-egcl bt:with-lock-held ((mixer-lock mixer))
    (setf (mixer-music-volume mixer) (volume-gain music)
          (mixer-effects-volume mixer) (volume-gain effects))))

(defun mix-block (mixer game buffer)
  "Fill the interleaved stereo BUFFER with music, ambience and effects."
  (declare (type sample-buffer buffer))
  (let ((frames (floor (length buffer) 2)))
    (#+egcl egcl-thread:with-mutex #-egcl bt:with-lock-held ((mixer-lock mixer))
      (loop for offset from 0 below frames by +audio-block+
            do (mix-chunk mixer game buffer (* 2 offset) (min +audio-block+ (- frames offset)))))
    buffer))

;;; ------------------------------------------------------------------
;;; Audio thread: keeps the device queue topped up independently of frame
;;; rate, so a slow frame or a GC pause on the game thread does not starve
;;; playback.

(defun start-audio-thread (mixer game-function queued-function push-function
                           &key (blocks 5) (period 0.003) (buffer-function #'make-buffer))
  "Mix on a background thread. GAME-FUNCTION returns the game to listen from;
QUEUED-FUNCTION returns the bytes queued on the device (negative if unavailable);
PUSH-FUNCTION takes the sample buffer and its size in bytes and returns true on success. The
thread keeps about BLOCKS blocks of +AUDIO-BLOCK+ frames queued. BUFFER-FUNCTION
makes the single-float mixing buffer from a sample count."
  (stop-audio-thread mixer)
  (let* ((buffer (funcall buffer-function (* 2 +audio-block+)))
         (bytes (* 4 (length buffer)))
         (target (* bytes blocks)))
    (flet ((top-up ()
             (loop for queued = (funcall queued-function)
                   while (and (mixer-running mixer) (<= 0 queued) (< queued target))
                   do (mix-block mixer (funcall game-function) buffer)
                      (let ((ok (funcall push-function buffer bytes)))
                        (when (or (null ok) (eql ok 0)) (return))))))
      (setf (mixer-running mixer) t
            (mixer-thread mixer)
            ;; WebAssembly has no Lisp threads. PUMP-AUDIO mixes there.
            #+egcl-js #'top-up
            #-egcl-js
            (#+egcl egcl-thread:make-thread #-egcl bt:make-thread
             (lambda ()
               (loop while (mixer-running mixer)
                     do (handler-case (top-up)
                          (error (condition)
                            (warn "Audio thread: ~A" condition)
                            (sleep 0.05)))
                        (sleep period)))
             :name "low-water audio")))
    #+egcl-js period
    mixer))

(defun pump-audio (mixer)
  "Mix from the game's loop where there is no audio thread."
  #+egcl-js (when (mixer-running mixer) (funcall (mixer-thread mixer)))
  #-egcl-js mixer)

(defun stop-audio-thread (mixer)
  "Stop and join the audio thread, if one is running."
  (let ((thread (mixer-thread mixer)))
    (setf (mixer-running mixer) nil (mixer-thread mixer) nil)
    #+egcl-js thread
    #-egcl-js
    (when (and thread (#+egcl egcl-thread:thread-alive-p #-egcl bt:thread-alive-p thread))
      (ignore-errors (#+egcl egcl-thread:join-thread #-egcl bt:join-thread thread)))
    mixer))
