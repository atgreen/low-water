;;;; Scaffold the Low Water score as Gloopy composition directories.
;;;;
;;;;   sbcl --script music/compose.lisp
;;;;
;;;; This writes music/mission, music/title and music/stingers: Gloopy projects
;;;; whose instruments are SFZ files played by Gloopy's embedded sfizz engine
;;;; (oscillator regions only, no third-party samples), with clips as .notes
;;;; files and Gloopy's built-in Chorus/Delay/Reverb/Waveshaper/Compressor
;;;; inserts. After scaffolding, the project folders are the source of truth:
;;;; open them in Gloopy to edit. Re-running this script overwrites them.
;;;; tools/render-score.sh renders the projects into assets/music/.
;;;;
;;;; Key D minor. Mission cue 100 BPM, 16 bars, looped twice in the arrangement
;;;; so the render can take the second pass as a seamless loop. Track names
;;;; carry the stem prefix (explore-, tension-, combat-) used by the renderer.

(defpackage #:low-water-score (:use #:cl))
(in-package #:low-water-score)

(defvar *root* (merge-pathnames "./" (directory-namestring *load-truename*)))
(defvar *random* (sb-ext:seed-random-state 1859))

(defun rnd (lo hi) (+ lo (random (float (- hi lo) 1d0) *random*)))
(defun human (velocity &optional (spread 0.06))
  (max 0.05 (min 1.0 (+ velocity (rnd (- spread) spread)))))

;;; ------------------------------------------------------------------
;;; Musical material (beats are quarter notes within a 4/4 bar)

(defparameter *harmony*
  ;; bar beat beats bass voicing
  '((0 0 4 38 (57 62 65)) (1 0 4 34 (58 62 65)) (2 0 4 41 (57 60 65)) (3 0 4 36 (55 60 64))
    (4 0 4 38 (57 62 65)) (5 0 4 34 (58 62 65)) (6 0 4 43 (58 62 67))
    (7 0 2 33 (57 62 64)) (7 2 2 33 (57 61 64))
    (8 0 4 34 (58 62 65)) (9 0 4 36 (55 60 64)) (10 0 4 33 (57 60 64)) (11 0 4 38 (57 62 65))
    (12 0 4 43 (58 62 67)) (13 0 4 34 (58 62 65)) (14 0 4 33 (57 62 64)) (15 0 4 33 (57 61 64)))
  "Dm Bb F C | Dm Bb Gm Asus4-A | Bb C Am Dm | Gm Bb Asus4 A")

(defparameter *theme*
  ;; bar beat beats pitch: the main theme, two eight-bar phrases.
  '((0 0 1 69) (0 1 2 74) (0 3 1 76)
    (1 0 3 77) (1 3 1/2 76) (1 7/2 1/2 74)
    (2 0 2 72) (2 2 1 69) (2 3 1 72)
    (3 0 3 67) (3 3 1 64)
    (4 0 1 69) (4 1 2 74) (4 3 1 76)
    (5 0 2 77) (5 2 1 79) (5 3 1 77)
    (6 0 3/2 74) (6 3/2 1/2 72) (6 2 2 70)
    (7 0 2 74) (7 2 2 73)
    (8 0 3/2 77) (8 3/2 1/2 79) (8 2 1 77) (8 3 1 74)
    (9 0 2 76) (9 2 1 72) (9 3 1 76)
    (10 0 2 81) (10 2 1 79) (10 3 1 76)
    (11 0 2 77) (11 2 1 76) (11 3 1 74)
    (12 0 1 70) (12 1 1 74) (12 2 2 79)
    (13 0 2 77) (13 2 1 74) (13 3 1 77)
    (14 0 2 76) (14 2 2 74)
    (15 0 3 73) (15 3 1 64)))

(defun at (bar beat) (+ (* 4 bar) beat))

(defun segments ()
  (loop for (bar beat beats bass voicing) in *harmony*
        collect (list (at bar beat) beats bass voicing)))

(defun pad-lines (&key (transpose 0))
  "Three voice-led lines; repeated pitches tie across chord changes."
  (let ((lines (list nil nil nil)))
    (loop for (start beats nil voicing) in (segments) do
      (loop for v from 0 for pitch in voicing do
        (let ((last (first (nth v lines))))
          (if (and last (= (first last) (+ pitch transpose))
                   (= (+ (second last) (third last)) start))
              (incf (third last) beats)
              (push (list (+ pitch transpose) start beats) (nth v lines))))))
    (loop for line in lines
          append (mapcar (lambda (n) (list (first n) (second n) (third n) (human 0.7)))
                         (reverse line)))))

(defun theme-notes (&key (transpose 0) (bars '(0 15)) (velocity 0.85) (legato 0.95) (offset 0))
  (loop for (bar beat beats pitch) in *theme*
        when (<= (first bars) bar (second bars))
          collect (list (+ pitch transpose) (+ offset (at bar beat)) (* legato beats)
                        (human (+ velocity (if (zerop beat) 0.06 0.0) (if (= bar 10) 0.08 0.0)) 0.04))))

(defun bar-of (beat) (floor beat 4))

;;; ------------------------------------------------------------------
;;; Instruments (sfizz SFZ, oscillators only)

(defparameter *instruments*
  '(("pad" . "// Supersaw pad through a slowly opening resonant low-pass, plus a hollow square an octave down.
<group> amp_veltrack=40
<region> sample=*saw oscillator_multi=7 oscillator_detune=22 width=100
 fil_type=lpf_2p cutoff=420 resonance=3 fil_keytrack=40
 fileg_attack=1.8 fileg_decay=2.5 fileg_sustain=45 fileg_depth=1900 fileg_release=1.6
 lfo01_freq=0.13 lfo01_cutoff=260
 ampeg_attack=0.9 ampeg_sustain=100 ampeg_release=1.7 volume=-15
<region> sample=*square transpose=-12 fil_type=lpf_2p cutoff=380 resonance=1
 ampeg_attack=1.2 ampeg_sustain=100 ampeg_release=1.7 volume=-21
")
    ("strings" . "// Brighter ensemble pad for the high string layer.
<group> amp_veltrack=50
<region> sample=*saw oscillator_multi=5 oscillator_detune=14 width=100
 fil_type=lpf_2p cutoff=1100 resonance=1.5 fil_keytrack=60
 fileg_attack=2.0 fileg_sustain=70 fileg_depth=1500 fileg_release=2.0
 lfo01_freq=5.0 lfo01_delay=0.6 lfo01_fade=0.8 lfo01_pitch=8
 ampeg_attack=1.4 ampeg_sustain=100 ampeg_release=2.2 volume=-16
")
    ("sub" . "// Sub bass drone: sine with a soft low-passed triangle for definition.
<region> sample=*sine ampeg_attack=0.5 ampeg_sustain=100 ampeg_release=1.2 volume=-8
<region> sample=*triangle fil_type=lpf_2p cutoff=260 ampeg_attack=0.6 ampeg_sustain=100 ampeg_release=1.2 volume=-14
")
    ("pulse" . "// Tension ostinato: short filtered saw pulses with a velocity-driven filter.
<group> amp_veltrack=75
<region> sample=*saw oscillator_multi=3 oscillator_detune=10 width=40
 fil_type=lpf_2p cutoff=200 resonance=5 fil_keytrack=60 fil_veltrack=1500
 fileg_decay=0.11 fileg_sustain=0 fileg_depth=2400 fileg_release=0.05
 ampeg_attack=0.002 ampeg_decay=0.18 ampeg_sustain=30 ampeg_release=0.06 volume=-9
<region> sample=*sine transpose=-12 ampeg_attack=0.002 ampeg_decay=0.2 ampeg_sustain=40 ampeg_release=0.06 volume=-12
")
    ("drive" . "// Combat bass: detuned saw growl with a plucked filter, sine sub and an FM bite.
<group> amp_veltrack=60
<region> sample=*saw oscillator_multi=3 oscillator_detune=12
 fil_type=lpf_2p cutoff=170 resonance=4 fil_veltrack=1200
 fileg_decay=0.09 fileg_sustain=12 fileg_depth=2900 fileg_release=0.05
 ampeg_attack=0.002 ampeg_decay=0.2 ampeg_sustain=60 ampeg_release=0.05 volume=-10
<region> sample=*sine ampeg_attack=0.002 ampeg_sustain=100 ampeg_release=0.05 volume=-7
<region> sample=*sine oscillator_mode=2 oscillator_ratio=1 oscillator_mod_depth=220
 ampeg_attack=0.001 ampeg_decay=0.12 ampeg_sustain=0 ampeg_release=0.03 volume=-15
")
    ("stab" . "// Gated power-chord stabs.
<group> amp_veltrack=60
<region> sample=*saw oscillator_multi=5 oscillator_detune=18 width=100
 fil_type=lpf_2p cutoff=700 resonance=2 fileg_decay=0.14 fileg_sustain=20 fileg_depth=2000
 ampeg_attack=0.003 ampeg_decay=0.15 ampeg_sustain=50 ampeg_release=0.07 volume=-17
")
    ("pluck" . "// Plucked arpeggio: saw with a fast-closing filter, triangle shimmer above.
<group> amp_veltrack=65
<region> sample=*saw oscillator_multi=2 oscillator_detune=7 width=60
 fil_type=lpf_2p cutoff=480 resonance=2.5 fil_keytrack=100
 fileg_decay=0.22 fileg_sustain=0 fileg_depth=3200 fileg_release=0.2
 ampeg_attack=0.001 ampeg_decay=1.0 ampeg_sustain=0 ampeg_release=0.45 volume=-10
<region> sample=*triangle transpose=12 ampeg_attack=0.001 ampeg_decay=0.35 ampeg_sustain=0 ampeg_release=0.2 volume=-21
")
    ("bell" . "// Glassy FM bell (inharmonic 3.5 ratio) with an octave shimmer partial.
<group> amp_veltrack=55
<region> sample=*sine oscillator_mode=2 oscillator_ratio=3.5 oscillator_mod_depth=170
 ampeg_attack=0.002 ampeg_decay=3.2 ampeg_sustain=0 ampeg_release=2.0 volume=-8
<region> sample=*sine transpose=12 oscillator_mode=2 oscillator_ratio=1.41 oscillator_mod_depth=70
 ampeg_attack=0.002 ampeg_decay=0.9 ampeg_sustain=0 ampeg_release=0.6 volume=-18
")
    ("lead" . "// Heroic lead: detuned saws with delayed vibrato over a hollow square sub-octave.
<group> amp_veltrack=45
<region> sample=*saw oscillator_multi=3 oscillator_detune=12 width=30
 fil_type=lpf_2p cutoff=850 resonance=2 fil_keytrack=100
 fileg_attack=0.01 fileg_decay=0.5 fileg_sustain=40 fileg_depth=2100 fileg_release=0.2
 lfo01_freq=5.3 lfo01_delay=0.28 lfo01_fade=0.4 lfo01_pitch=14
 ampeg_attack=0.012 ampeg_decay=0.4 ampeg_sustain=80 ampeg_release=0.25 volume=-10
<region> sample=*square transpose=-12 fil_type=lpf_2p cutoff=1300
 ampeg_attack=0.012 ampeg_sustain=80 ampeg_release=0.25 volume=-19
")
    ("flute" . "// Soft breathy lead for the title's first phrase.
<group> amp_veltrack=40
<region> sample=*triangle fil_type=lpf_2p cutoff=1800 fil_keytrack=50
 lfo01_freq=4.8 lfo01_delay=0.35 lfo01_fade=0.5 lfo01_pitch=10
 ampeg_attack=0.06 ampeg_sustain=90 ampeg_release=0.35 volume=-8
<region> sample=*sine transpose=12 ampeg_attack=0.08 ampeg_sustain=60 ampeg_release=0.3 volume=-22
<region> sample=*noise fil_type=bpf_2p cutoff=2400 resonance=1.5
 ampeg_attack=0.04 ampeg_decay=0.25 ampeg_sustain=20 ampeg_release=0.2 volume=-31
")
    ("swell" . "// Dissonant cluster swell: rises over about two bars and stops on the downbeat.
<group> amp_veltrack=30
<region> sample=*saw oscillator_multi=5 oscillator_detune=32 width=100
 fil_type=lpf_2p cutoff=220 resonance=6
 fileg_attack=4.6 fileg_sustain=100 fileg_depth=3800 fileg_release=0.1
 ampeg_attack=4.6 ampeg_sustain=100 ampeg_release=0.09 volume=-16
")
    ("powerdown" . "// Defeat: a low cluster that sags in pitch while its filter closes.
<region> sample=*saw oscillator_multi=5 oscillator_detune=20 width=100
 pitcheg_attack=3.2 pitcheg_sustain=100 pitcheg_depth=-300
 fil_type=lpf_2p cutoff=140 resonance=3 fileg_decay=2.8 fileg_sustain=0 fileg_depth=3000
 ampeg_attack=0.01 ampeg_decay=3.4 ampeg_sustain=0 ampeg_release=0.6 volume=-12
")
    ("storm" . "// Storm bed: rain hiss (60), rain on metal (61), wind (62), rumble (63), thunder (64).
<group> loop_mode=one_shot pitch_keytrack=0
<region> key=60 sample=*noise width=100 fil_type=bpf_2p cutoff=3800 resonance=0.7
 lfo01_freq=0.21 lfo01_volume=3 ampeg_attack=3 ampeg_hold=20 ampeg_decay=0 ampeg_sustain=100 ampeg_release=5 volume=-24
<region> key=61 sample=*noise width=100 fil_type=hpf_2p cutoff=6500
 lfo01_freq=7.3 lfo01_volume=6 ampeg_attack=3 ampeg_hold=20 ampeg_release=5 volume=-33
<region> key=62 sample=*noise width=100 fil_type=bpf_2p cutoff=650 resonance=4
 lfo01_freq=0.09 lfo01_cutoff=900 lfo02_freq=0.31 lfo02_volume=5 ampeg_attack=4 ampeg_hold=20 ampeg_release=6 volume=-23
<region> key=63 sample=*noise fil_type=lpf_2p cutoff=110 resonance=1
 lfo01_freq=0.17 lfo01_volume=6 ampeg_attack=4 ampeg_hold=20 ampeg_release=6 volume=-9
<region> key=64 sample=*noise fil_type=lpf_2p cutoff=160 resonance=1 width=100
 lfo01_freq=2.7 lfo01_volume=7 ampeg_attack=0.25 ampeg_decay=5.5 ampeg_sustain=0 ampeg_release=1 volume=-3
<region> key=64 sample=*noise fil_type=hpf_2p cutoff=1800 width=100
 ampeg_attack=0.002 ampeg_decay=0.45 ampeg_sustain=0 volume=-14
")
    ("kit" . "// Industrial kit built from sfizz oscillators and noise. Keys follow GM where possible.
<group> loop_mode=one_shot pitch_keytrack=0 amp_veltrack=80
// 36 kick: sine with a fast pitch drop and a click
<region> key=36 sample=*sine pitch_keycenter=31 pitcheg_decay=0.055 pitcheg_sustain=0 pitcheg_depth=2700
 ampeg_attack=0.001 ampeg_decay=0.6 ampeg_sustain=0 ampeg_release=0.05 volume=-1
<region> key=36 sample=*noise fil_type=lpf_2p cutoff=3500 ampeg_decay=0.015 ampeg_sustain=0 volume=-15
// 37 heartbeat kick: rounder, softer
<region> key=37 sample=*sine pitch_keycenter=29 pitcheg_decay=0.08 pitcheg_sustain=0 pitcheg_depth=1400
 ampeg_attack=0.003 ampeg_decay=0.55 ampeg_sustain=0 volume=-5
// 38 snare: pitched body, band-passed noise, bright sizzle
<region> key=38 sample=*sine pitch_keycenter=54 pitcheg_decay=0.03 pitcheg_sustain=0 pitcheg_depth=500
 ampeg_decay=0.14 ampeg_sustain=0 volume=-7
<region> key=38 sample=*noise fil_type=bpf_2p cutoff=3000 resonance=0.9 ampeg_decay=0.28 ampeg_sustain=0 volume=-4
<region> key=38 sample=*noise fil_type=hpf_2p cutoff=7500 ampeg_decay=0.09 ampeg_sustain=0 volume=-11
// 40 ghost snare / roll stroke
<region> key=40 sample=*noise fil_type=bpf_2p cutoff=3400 resonance=1 ampeg_decay=0.12 ampeg_sustain=0 volume=-8
<region> key=40 sample=*sine pitch_keycenter=55 ampeg_decay=0.06 ampeg_sustain=0 volume=-14
// 41, 43, 45 toms
<region> key=41 sample=*sine pitch_keycenter=40 pitcheg_decay=0.09 pitcheg_sustain=0 pitcheg_depth=900 ampeg_decay=0.7 ampeg_sustain=0 volume=-3
<region> key=43 sample=*sine pitch_keycenter=45 pitcheg_decay=0.08 pitcheg_sustain=0 pitcheg_depth=900 ampeg_decay=0.6 ampeg_sustain=0 volume=-4
<region> key=45 sample=*sine pitch_keycenter=50 pitcheg_decay=0.07 pitcheg_sustain=0 pitcheg_depth=900 ampeg_decay=0.5 ampeg_sustain=0 volume=-5
<region> lokey=41 hikey=45 sample=*noise fil_type=lpf_2p cutoff=1400 ampeg_decay=0.05 ampeg_sustain=0 volume=-16
// 42 closed hat, 46 open hat: high-passed noise over an inharmonic FM ring
<region> key=42 sample=*noise fil_type=hpf_2p cutoff=8200 ampeg_decay=0.05 ampeg_sustain=0 volume=-9
<region> key=42 sample=*sine pitch_keycenter=98 oscillator_mode=2 oscillator_ratio=1.47 oscillator_mod_depth=600
 fil_type=hpf_2p cutoff=6000 ampeg_decay=0.035 ampeg_sustain=0 volume=-20
<region> key=46 sample=*noise fil_type=hpf_2p cutoff=7200 ampeg_decay=0.42 ampeg_sustain=0 volume=-10
<region> key=46 sample=*sine pitch_keycenter=98 oscillator_mode=2 oscillator_ratio=1.47 oscillator_mod_depth=600
 fil_type=hpf_2p cutoff=6000 ampeg_decay=0.3 ampeg_sustain=0 volume=-20
// 49 crash
<region> key=49 sample=*noise width=100 fil_type=hpf_2p cutoff=3600 ampeg_decay=2.6 ampeg_sustain=0 volume=-9
<region> key=49 sample=*sine pitch_keycenter=88 oscillator_mode=2 oscillator_ratio=1.61 oscillator_mod_depth=900
 fil_type=hpf_2p cutoff=2500 ampeg_decay=1.6 ampeg_sustain=0 volume=-19
// 51, 52 metallic clanks: inharmonic FM pairs with a struck transient
<region> key=51 sample=*sine pitch_keycenter=57 oscillator_mode=2 oscillator_ratio=1.414 oscillator_mod_depth=480 ampeg_decay=0.8 ampeg_sustain=0 volume=-8
<region> key=51 sample=*sine pitch_keycenter=74 oscillator_mode=2 oscillator_ratio=2.76 oscillator_mod_depth=260 ampeg_decay=0.45 ampeg_sustain=0 volume=-14
<region> key=52 sample=*sine pitch_keycenter=62 oscillator_mode=2 oscillator_ratio=1.73 oscillator_mod_depth=520 ampeg_decay=0.7 ampeg_sustain=0 volume=-8
<region> key=52 sample=*sine pitch_keycenter=80 oscillator_mode=2 oscillator_ratio=2.31 oscillator_mod_depth=240 ampeg_decay=0.4 ampeg_sustain=0 volume=-15
<region> lokey=51 hikey=52 sample=*noise fil_type=bpf_2p cutoff=2600 resonance=2 ampeg_decay=0.025 ampeg_sustain=0 volume=-12
// 54 clock tick
<region> key=54 sample=*sine pitch_keycenter=100 oscillator_mode=2 oscillator_ratio=3.1 oscillator_mod_depth=300 ampeg_decay=0.03 ampeg_sustain=0 volume=-14
// 57 boom: sub drop with a dark noise bloom
<region> key=57 sample=*sine pitch_keycenter=26 pitcheg_decay=0.25 pitcheg_sustain=0 pitcheg_depth=1800 ampeg_decay=2.2 ampeg_sustain=0 volume=-1
<region> key=57 sample=*noise width=100 fil_type=lpf_2p cutoff=420 ampeg_decay=0.7 ampeg_sustain=0 volume=-9
// 60 riser (one bar at 100 BPM), 61 reverse cymbal (one bar), 62 riser (one bar at 80 BPM)
<region> key=60 sample=*noise width=100 fil_type=bpf_2p cutoff=260 resonance=4 fileg_attack=2.35 fileg_sustain=100 fileg_depth=4600
 ampeg_attack=2.35 ampeg_sustain=100 ampeg_release=0.04 volume=-12
<region> key=61 sample=*noise width=100 fil_type=hpf_2p cutoff=3800 ampeg_attack=2.3 ampeg_sustain=100 ampeg_release=0.03 volume=-15
<region> key=62 sample=*noise width=100 fil_type=bpf_2p cutoff=240 resonance=4 fileg_attack=2.95 fileg_sustain=100 fileg_depth=4600
 ampeg_attack=2.95 ampeg_sustain=100 ampeg_release=0.05 volume=-13
")))

(defun instrument-text (name)
  (or (cdr (assoc name *instruments* :test #'string=)) (error "No instrument ~A" name)))

;;; ------------------------------------------------------------------
;;; Composition writer

(defun write-file (path text)
  (ensure-directories-exist path)
  (with-open-file (out path :direction :output :if-exists :supersede)
    (write-string text out)))

(defun notes-text (notes)
  (with-output-to-string (s)
    (format s "# pitch	start	length	velocity~%")
    (dolist (n (sort (copy-list notes) (lambda (a b) (or (< (second a) (second b))
                                                         (and (= (second a) (second b)) (< (first a) (first b)))))))
      (destructuring-bind (pitch start length velocity) n
        (format s "~D	~,4F	~,4F	~,3F~%" pitch (float start 1d0) (float length 1d0) (float velocity 1d0))))))

(defstruct track name instrument notes (volume 0.8) (pan 0.0) effects)

(defun fx (type &rest params) (cons type params))

(defun write-project (directory title bpm content-beats arrangement-beats tracks)
  (let ((dir (merge-pathnames directory *root*)))
    (when (probe-file dir) (uiop-free-delete dir))
    (write-file (merge-pathnames "gloopy.toml" dir)
                (with-output-to-string (s)
                  (format s "format = \"gloopy-composition\"~%version = 1~%title = ~S~%bpm = ~D~%ts_num = 4~%ts_den = 4~%swing = 0.5~%"
                          title bpm)
                  (dolist (tr tracks)
                    (format s "~%[[tracks]]~%id = ~S~%file = \"tracks/~A.toml\"~%" (track-name tr) (track-name tr)))
                  (format s "~%[mixer]~%file = \"mixer/inserts.toml\"~%")))
    (write-file (merge-pathnames ".gitignore" dir) (format nil ".gloopy-cache/~%exports/~%stems/~%*.wav~%"))
    (loop for tr in tracks for i from 1 do
      (let ((name (track-name tr)))
        (write-file (merge-pathnames (format nil "instruments/~A.sfz" (track-instrument tr)) dir)
                    (instrument-text (track-instrument tr)))
        (write-file (merge-pathnames (format nil "clips/~A/~A.notes" name name) dir)
                    (notes-text (track-notes tr)))
        (write-file (merge-pathnames (format nil "tracks/~A.toml" name) dir)
                    (with-output-to-string (s)
                      (format s "id = ~S~%name = ~S~%type = 0~%default_pitch = 60~%volume = ~,3F~%pan = ~,3F~%mute = false~%solo = false~%mixer_insert = \"ins-~D\"~%~%"
                              name name (track-volume tr) (track-pan tr) i)
                      (format s "[generator]~%type = \"sfz\"~%path = \"instruments/~A.sfz\"~%~%" (track-instrument tr))
                      (format s "[[clips]]~%id = ~S~%name = ~S~%ctype = 0~%start = 0~%length = ~D~%content_length = ~D~%looped = true~%notes = \"clips/~A/~A.notes\"~%"
                              name name arrangement-beats content-beats name name)))))
    (write-file (merge-pathnames "mixer/inserts.toml" dir)
                (with-output-to-string (s)
                  (format s "[[inserts]]~%id = \"master\"~%name = \"Master\"~%volume = 1.0~%pan = 0.0~%mute = false~%solo = false~%")
                  (loop for tr in tracks for i from 1 do
                    (format s "~%[[inserts]]~%id = \"ins-~D\"~%name = ~S~%volume = 1.0~%pan = 0.0~%mute = false~%solo = false~%"
                            i (track-name tr)))))
    (write-file (merge-pathnames "mixer/effects.toml" dir)
                (with-output-to-string (s)
                  (loop for tr in tracks for i from 1 do
                    (loop for (type . params) in (track-effects tr) for slot from 0 do
                      (format s "[[effects]]~%insert = ~D~%slot = ~D~%type = ~S~%bypassed = false~%" i slot type)
                      (loop for (key value) on params by #'cddr
                            do (format s "~S = ~,4F~%" key (float value 1d0)))
                      (terpri s)))))
    dir))

(defun uiop-free-delete (dir)
  ;; Remove generated files only (keeps the scaffolder independent of ASDF).
  (dolist (sub '("tracks/" "clips/" "mixer/" "instruments/"))
    (let ((path (merge-pathnames sub dir)))
      (when (probe-file path) (sb-ext:delete-directory path :recursive t)))))

;;; ------------------------------------------------------------------
;;; Common effect chains (Gloopy built-ins)

(defun hall (wet &key (room 0.88) (damp 0.45)) (fx "Reverb" "Room" room "Damp" damp "Wet" wet))
(defun echo (beats feedback mix) (fx "Delay" "Time ms" 300 "Sync bt" beats "Feedbk" feedback "Mix" mix))
(defun chorus (mix) (fx "Chorus" "Rate" 0.25 "Sync bt" 0 "Depth" 4 "Mix" mix))
(defun drive (amount mix) (fx "Waveshaper" "Drive" amount "Mix" mix))
(defun squash (threshold ratio) (fx "Compressor" "Thresh dB" threshold "Ratio" ratio "Attack ms" 8 "Release ms" 120 "Makeup dB" 0))

;;; ------------------------------------------------------------------
;;; Mission cue

(defun every-16th (fn &key (bars '(0 15)))
  "Collect notes from (fn bar step) for each 16th step of the given bars."
  (loop for bar from (first bars) to (second bars)
        append (loop for step below 16 append (funcall fn bar step))))

(defun chord-of-bar-beat (bar beat)
  (let ((b (at bar beat)))
    (find-if (lambda (s) (and (<= (first s) b) (< b (+ (first s) (second s))))) (segments))))

(defun mission-tracks ()
  (let ((pattern #(0 2 3 5 4 2 3 1)))
    (list
     ;; ---------------- exploration: pads, sub, arps, theme fragments, sparse metal
     (make-track :name "explore-pad" :instrument "pad" :volume 0.82
                 :notes (pad-lines) :effects (list (chorus 0.35) (hall 0.38 :room 0.9)))
     (make-track :name "explore-sub" :instrument "sub" :volume 0.62
                 :notes (loop for (start beats bass) in (segments)
                              collect (list bass start beats 0.75)))
     (make-track :name "explore-arp" :instrument "pluck" :volume 0.5 :pan -0.1
                 :notes (loop for (start beats nil voicing) in (segments)
                              for bar = (bar-of start)
                              when (or (<= 4 bar 7) (<= 12 bar 15))
                                append (let ((tones (append voicing (mapcar (lambda (p) (+ p 12)) voicing))))
                                         (loop for e below (* 2 beats)
                                               for step = (+ (* 2 (- start (* 4 bar))) e)
                                               collect (list (nth (aref pattern (mod step 8)) tones)
                                                             (+ start (* 1/2 e)) 0.45
                                                             (human (if (evenp e) 0.72 0.55))))))
                 :effects (list (echo 0.75 0.42 0.32) (hall 0.3)))
     (make-track :name "explore-bell" :instrument "bell" :volume 0.48 :pan 0.15
                 :notes (append (theme-notes :transpose 12 :bars '(0 3) :velocity 0.7)
                                (theme-notes :transpose 12 :bars '(8 10) :velocity 0.7))
                 :effects (list (echo 0.75 0.45 0.3) (hall 0.42 :room 0.92)))
     (make-track :name "explore-metal" :instrument "kit" :volume 0.42 :pan 0.3
                 :notes (append
                         ;; distant clanks deep in the barrier, every other bar
                         (loop for bar from 1 below 16 by 2
                               collect (list (if (zerop (mod bar 4)) 51 52) (at bar (if (< bar 8) 2.5 3)) 0.5 (human 0.5)))
                         ;; reverse cymbal swells into the phrase starts
                         (list (list 61 (at 7 0) 4 0.55) (list 61 (at 15 0) 4 0.55)))
                 :effects (list (hall 0.6 :room 0.93 :damp 0.6)))
     ;; ---------------- tension: pulsing ostinato, ticking hats, heartbeat, swells
     (make-track :name "tension-pulse" :instrument "pulse" :volume 0.9
                 :notes (every-16th
                         (lambda (bar step)
                           (let* ((chord (chord-of-bar-beat bar (/ step 4)))
                                  (root (+ 12 (third chord)))
                                  (accent #(1 .45 .7 .45 .9 .45 .7 .5 1 .45 .7 .45 .9 .5 .75 .55)))
                             (list (list (if (member step '(6 14)) (+ root 12) root)
                                         (at bar (/ step 4)) 0.18 (human (aref accent step) 0.04))))))
                 :effects (list (echo 0.5 0.2 0.12) (hall 0.18 :room 0.7)))
     (make-track :name "tension-hats" :instrument "kit" :volume 0.75 :pan 0.2
                 :notes (append
                         (every-16th (lambda (bar step)
                                       (list (list 42 (+ (at bar (/ step 4)) (if (zerop (mod step 4)) 0 (rnd -0.02 0.02)))
                                                   0.1 (human (case (mod step 4) (0 0.62) (2 0.5) (t 0.32)) 0.05)))))
                         (loop for bar below 16 append (list (list 54 (at bar 1) 0.1 0.55) (list 54 (at bar 3) 0.1 0.5))))
                 :effects (list (echo 0.5 0.25 0.12) (hall 0.2 :room 0.75)))
     (make-track :name "tension-heart" :instrument "kit" :volume 0.85
                 :notes (loop for bar below 16 append (list (list 37 (at bar 0) 0.25 0.8) (list 37 (at bar 0.75) 0.25 0.55)))
                 :effects (list (hall 0.15 :room 0.7)))
     (make-track :name "tension-swell" :instrument "swell" :volume 0.7
                 :notes (loop for target in '(4 8 12 16)
                              for chord = (chord-of-bar-beat (mod target 16) 0)
                              for root = (+ 24 (third chord) (if (> (third chord) 37) -12 0))
                              append (loop for p in (list (1- root) root (+ root 6) (+ root 13))
                                           collect (list p (at (- target 2) 0) 7.96 0.7)))
                 :effects (list (hall 0.4 :room 0.9)))
     (make-track :name "tension-fx" :instrument "kit" :volume 0.7
                 :notes (list (list 61 (at 7 0) 4 0.7) (list 61 (at 15 0) 4 0.7))
                 :effects (list (hall 0.35)))
     ;; ---------------- combat: drums, driving bass, stabs, lead statement of the theme
     (make-track :name "combat-drums" :instrument "kit" :volume 0.85
                 :notes (every-16th
                         (lambda (bar step)
                           (let ((beat (/ step 4)) (notes nil) (fill (member bar '(7 15))))
                             (flet ((hit (key vel &optional (jitter 0)) (push (list key (+ (at bar beat) jitter) 0.25 (human vel 0.04)) notes)))
                               ;; kick: K . . . S . K . K . . K S . . .
                               (when (if fill (member step '(0 6 8)) (member step '(0 6 8 11))) (hit 36 0.95))
                               (when (and (= bar 15) (member step '(0 8))) (hit 36 1.0))
                               ;; snare on 2 and 4, ghost before 4, roll into the loop
                               (when (and (member step '(4 12)) (not (and (= bar 15) (= step 12)))) (hit 38 0.95))
                               (when (and (= step 15) (not fill) (oddp bar)) (hit 40 0.35))
                               (when (and (= bar 15) (>= step 8)) (hit 40 (+ 0.35 (* 0.08 (- step 8)))))
                               ;; tom fill on bar 8's last beat
                               (when (and (= bar 7) (>= step 12)) (hit (nth (- step 12) '(45 45 43 41)) 0.9))
                               ;; hats: 16ths, open hat on the last offbeat, humanized
                               (unless (or (= step 14) (and fill (>= step 12)))
                                 (hit 42 (case (mod step 4) (0 0.75) (2 0.6) (t 0.42)) (if (zerop (mod step 4)) 0 (rnd -0.015 0.015))))
                               (when (and (= step 14) (not fill)) (hit 46 0.6)))
                             notes)))
                 :effects (list (drive 2.2 0.25) (squash -14 3) (hall 0.12 :room 0.6)))
     (make-track :name "combat-metal" :instrument "kit" :volume 0.62
                 :notes (append
                         (loop for bar below 16
                               collect (list (if (evenp bar) 51 52) (at bar (if (evenp bar) 0.75 2.5)) 0.5 (human 0.75)))
                         (list (list 49 (at 0 0) 2 0.9) (list 57 (at 0 0) 2 0.95)
                               (list 49 (at 8 0) 2 0.9) (list 57 (at 8 0) 2 0.95)
                               (list 60 (at 7 0) 4 0.75) (list 60 (at 15 0) 4 0.8)))
                 :effects (list (echo 0.75 0.3 0.18) (hall 0.32 :room 0.85)))
     (make-track :name "combat-bass" :instrument "drive" :volume 0.72
                 :notes (every-16th
                         (lambda (bar step)
                           (let* ((chord (chord-of-bar-beat bar (/ step 4)))
                                  (root (third chord))
                                  (accent #(1 .55 .7 .55 .85 .55 .7 .6 1 .55 .7 .55 .85 .6 .75 .65)))
                             (list (list (if (member step '(6 14)) (+ root 12) root)
                                         (at bar (/ step 4)) 0.2 (human (aref accent step) 0.04))))))
                 :effects (list (drive 3 0.3)))
     (make-track :name "combat-stabs" :instrument "stab" :volume 0.5
                 :notes (loop for bar below 16
                              append (loop for eighth below 8
                                           for chord = (chord-of-bar-beat bar (/ eighth 2))
                                           for root = (let ((r (+ 12 (third chord)))) (if (> r 50) (- r 12) r))
                                           unless (and (member bar '(7 15)) (>= eighth 6))
                                             append (loop for p in (list root (+ root 7) (+ root 12))
                                                          collect (list p (at bar (/ eighth 2)) 0.3
                                                                        (human (if (evenp eighth) 0.75 0.55) 0.04)))))
                 :effects (list (chorus 0.25) (hall 0.2 :room 0.75)))
     (make-track :name "combat-lead" :instrument "lead" :volume 0.72
                 :notes (theme-notes :velocity 0.85)
                 :effects (list (echo 0.75 0.33 0.2) (hall 0.24 :room 0.85)))
     (make-track :name "combat-bell" :instrument "bell" :volume 0.3 :pan -0.2
                 :notes (theme-notes :transpose 12 :velocity 0.6)
                 :effects (list (hall 0.35 :room 0.9))))))

;;; ------------------------------------------------------------------
;;; Title cue (80 BPM, same harmony and theme, stormy)

(defun title-tracks ()
  (list
   (make-track :name "title-storm" :instrument "storm" :volume 0.75
               :notes (append
                       ;; overlapping bed notes cross-fade every 32 beats so the loop has no seam
                       (loop for key in '(60 61 62 63)
                             append (list (list key 0 32 0.8) (list key 32 32 0.8)))
                       (list (list 64 0.5 4 0.6) (list 64 34 4 0.9)))
               :effects (list (hall 0.3 :room 0.92 :damp 0.6)))
   (make-track :name "title-pad" :instrument "pad" :volume 0.78
               :notes (pad-lines) :effects (list (chorus 0.4) (hall 0.45 :room 0.93)))
   (make-track :name "title-sub" :instrument "sub" :volume 0.55
               :notes (loop for (start beats bass) in (segments) collect (list bass start beats 0.7)))
   (make-track :name "title-strings" :instrument "strings" :volume 0.5
               :notes (remove-if (lambda (n) (< (second n) 32)) (pad-lines :transpose 12))
               :effects (list (hall 0.45 :room 0.93)))
   (make-track :name "title-flute" :instrument "flute" :volume 0.7 :pan -0.05
               :notes (theme-notes :bars '(0 7) :velocity 0.7)
               :effects (list (echo 0.75 0.38 0.25) (hall 0.42 :room 0.92)))
   (make-track :name "title-lead" :instrument "lead" :volume 0.62
               :notes (theme-notes :bars '(8 15) :velocity 0.75)
               :effects (list (echo 0.75 0.38 0.24) (hall 0.4 :room 0.92)))
   (make-track :name "title-bell" :instrument "bell" :volume 0.36 :pan 0.25
               :notes (append (theme-notes :bars '(0 3) :velocity 0.55)
                              (theme-notes :transpose 12 :bars '(8 15) :velocity 0.5))
               :effects (list (echo 0.75 0.45 0.3) (hall 0.45 :room 0.93)))
   (make-track :name "title-arp" :instrument "pluck" :volume 0.42 :pan -0.2
               :notes (loop for (start beats nil voicing) in (segments)
                            when (>= start 16)
                              append (loop for q below beats
                                           collect (list (nth (mod (+ q (floor start 4)) 3) (mapcar (lambda (p) (+ p 12)) voicing))
                                                         (+ start q) 0.8 (human 0.55))))
               :effects (list (echo 0.75 0.45 0.35) (hall 0.4)))
   (make-track :name "title-drums" :instrument "kit" :volume 0.55
               :notes (append
                       (loop for bar from 8 below 16
                             append (list (list 41 (at bar 0) 0.5 (human 0.8)) (list 43 (at bar 2.5) 0.5 (human 0.55))
                                          (list 41 (at bar 3) 0.5 (human 0.6))))
                       (list (list 57 (at 8 0) 2 0.9) (list 49 (at 8 0) 2 0.5)
                             (list 62 (at 7 0) 4 0.6) (list 62 (at 15 0) 4 0.6)))
               :effects (list (hall 0.38 :room 0.9)))))

;;; ------------------------------------------------------------------
;;; Stingers: victory (beats 0-14) resolves the theme in D major; defeat at beat 20.

(defun stinger-tracks ()
  (let ((chords '((0 4 34 (58 62 65)) (4 4 36 (60 64 67)) (8 2 38 (62 67 69)) (10 4 38 (62 66 69)))))
    (list
     (make-track :name "victory-pad" :instrument "pad" :volume 0.85
                 :notes (loop for (start beats bass voicing) in chords
                              append (cons (list (+ bass 12) start beats 0.8)
                                           (mapcar (lambda (p) (list p start beats 0.8)) voicing)))
                 :effects (list (chorus 0.35) (hall 0.42 :room 0.92)))
     (make-track :name "victory-strings" :instrument "strings" :volume 0.5
                 :notes (loop for (start beats nil voicing) in chords
                              append (mapcar (lambda (p) (list (+ p 12) start beats 0.75)) voicing))
                 :effects (list (hall 0.45 :room 0.92)))
     (make-track :name "victory-bass" :instrument "sub" :volume 0.6
                 :notes (loop for (start beats bass) in chords collect (list bass start beats 0.8)))
     (make-track :name "victory-lead" :instrument "lead" :volume 0.75
                 :notes '((70 0 1 0.8) (74 1 1 0.85) (77 2 2 0.9)
                          (72 4 1 0.85) (76 5 1 0.9) (79 6 2 0.95)
                          (81 8 1 1.0) (79 9 1 0.9) (78 10 4 1.0))
                 :effects (list (echo 0.75 0.3 0.2) (hall 0.35 :room 0.9)))
     (make-track :name "victory-bell" :instrument "bell" :volume 0.4
                 :notes '((82 0 1 0.6) (86 1 1 0.6) (89 2 2 0.6) (84 4 1 0.6) (88 5 1 0.6) (91 6 2 0.65)
                          (93 8 1 0.7) (91 9 1 0.65) (90 10 4 0.75) (86 10.5 3 0.5))
                 :effects (list (hall 0.45 :room 0.93)))
     (make-track :name "victory-drums" :instrument "kit" :volume 0.8
                 :notes (append '((57 0 2 1.0) (49 0 2 0.8) (36 0 0.5 0.9)
                                  (41 3 0.5 0.6) (43 3.5 0.5 0.7)
                                  (36 8 0.5 0.9) (60 6 4 0.7)
                                  (57 10 2 1.0) (49 10 2 0.95) (36 10 0.5 1.0) (45 9.5 0.5 0.8) (43 9.75 0.5 0.85))
                                (loop for e below 8 collect (list 38 (+ 4 (* 1/2 e)) 0.25 (+ 0.4 (* 0.07 e))))
                                (loop for e below 4 collect (list 40 (+ 8 (* 1/4 e)) 0.25 (+ 0.5 (* 0.1 e)))))
                 :effects (list (squash -14 3) (hall 0.3 :room 0.88)))
     (make-track :name "defeat-pad" :instrument "powerdown" :volume 0.85
                 :notes '((38 20 6 0.9) (45 20 6 0.85) (51 20 6 0.7) (50 20 6 0.6))
                 :effects (list (hall 0.4 :room 0.9 :damp 0.6)))
     (make-track :name "defeat-bell" :instrument "bell" :volume 0.42
                 :notes '((62 20.5 1 0.6) (61 22 2 0.55))
                 :effects (list (hall 0.5 :room 0.93)))
     (make-track :name "defeat-drums" :instrument "kit" :volume 0.85
                 :notes '((57 20 2 1.0) (51 20 0.5 0.7) (41 20 0.5 0.9) (52 21.5 0.5 0.45))
                 :effects (list (hall 0.4 :room 0.9 :damp 0.6))))))

(write-project "mission/" "Low Water - Mission" 100 64 128 (mission-tracks))
(write-project "title/" "Low Water - Title" 80 64 128 (title-tracks))
(write-project "stingers/" "Low Water - Stingers" 100 32 32 (stinger-tracks))
(format t "Wrote Gloopy projects under ~A~%" *root*)
