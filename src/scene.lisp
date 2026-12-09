;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(in-package #:low-water)

;;; World presentation: decorated architecture, lighting, machines, the
;;; first-person weapon and particles. Everything here is visual only; the
;;; simulation lives in game.lisp.

;; Material ids shared with the renderer's tables in src/platform/data.lisp.
(defconstant +floor+ 0)
(defconstant +olive+ 2)
(defconstant +hazard+ 3)
(defconstant +red-paint+ 4)
(defconstant +green-light+ 5)
(defconstant +water+ 6)
(defconstant +amber-light+ 7)
(defconstant +gunmetal+ 8)
(defconstant +orange-light+ 12)
(defconstant +red-light+ 13)
(defconstant +white-light+ 14)
(defconstant +pipe+ 15)
(defconstant +yellow-paint+ 16)
(defconstant +grate+ 17)
(defconstant +cyan-glow+ 18)
(defconstant +red-glow+ 19)
(defconstant +spark-glow+ 20)
(defconstant +rain-glow+ 21)
(defconstant +rubber+ 22)
(defconstant +ceiling+ 23)
(defconstant +enamel+ 24)
(defconstant +blue-paint+ 25)
(defconstant +wreck+ 26)
(defconstant +steel+ 27)
(defconstant +black-steel+ 28)
(defconstant +flood-water+ 29)
(defconstant +lightning+ 30)
(defconstant +dark-red+ 31)
(defconstant +tidal-concrete+ 32)
(defconstant +verdigris+ 33)
(defconstant +algae+ 34)
(defconstant +warden-armour+ 35)
(defconstant +eel-skin+ 36)
(defconstant +sea-green+ 37)
(defconstant +core-panel+ 39)
(defconstant +violet-paint+ 40)

(defun hash01 (&rest numbers)
  "A stable pseudo-random value in [0, 1) for a set of world coordinates."
  (let ((h 2166136261))
    (dolist (n numbers)
      (setf h (logand #xffffffff (* (logxor h (logand #xffffffff (round (* n 97)))) 16777619))))
    (/ (mod (logand #xffffffff (* (logxor h (ash h -15)) 2246822519)) 100003) 100003.0)))

;;; ------------------------------------------------------------- dressing

(defstruct dressing
  boxes lights vents (ceiling 3.2) lamps
  ;; Soft coloured fill lights in a grid over the floor, in the sector's accent colour.
  keys)

(defparameter +sector-accents+
  #((0.30 0.62 0.70) (0.78 0.46 0.20) (0.40 0.66 0.40) (0.62 0.36 0.78)
    (0.76 0.30 0.26) (0.34 0.46 0.86) (0.74 0.34 0.48))
  "Key light colours; each sector takes one so neighbouring rooms feel different. None
is warm white, which is kept for the way forward.")

(defparameter +accent-paints+
  (vector +sea-green+ +yellow-paint+ +verdigris+ +violet-paint+ +red-paint+ +blue-paint+ +dark-red+)
  "The wall band paint that goes with each accent colour.")

(defun way-forward (game)
  "Where the runner should head now, as X Z: the next breaker, then the gate
control, then the exit hatch, set a metre out from its wall."
  (let ((sector (current-sector game)))
    (cond ((next-breaker game) (values-list (next-breaker game)))
          ((not (game-gate-open game)) (values-list (sector-panel sector)))
          (t (multiple-value-bind (x z nx nz) (sector-hatch sector :exit)
               (values (+ x nx) (+ z nz)))))))

(defparameter +way-forward-light+ '(3.4 3.0 2.2)
  "Warm white, kept for the way forward: no sector accent uses it.")

(defun draw-way-forward-lamp (game)
  "A caged work lamp over the way forward: hung from the ceiling indoors, on a
mast out on the open deck."
  (multiple-value-bind (x z) (way-forward game)
    (let* ((sector (current-sector game))
           (ceiling (or (ceiling-height sector x z) (dressing-ceiling (sector-dressing sector))))
           (y (way-forward-lamp-height sector x z)))
      (if (open-sky-p sector)
          (box (+ x 0.6) 1.6 z 0.1 3.2 0.1 +black-steel+)
          (box x (/ (+ ceiling y) 2) z 0.04 (- ceiling y) 0.04 +black-steel+))
      (box x y z 0.7 0.12 0.4 +black-steel+)
      (box x (- y 0.07) z 0.6 0.04 0.3 +white-light+ 0.0 3.4))))

(defun way-forward-lamp-height (sector x z)
  "Hung at the usual height, or just under a crawlway ceiling."
  (min 2.95 (- (or (ceiling-height sector x z) 9.0) 0.3)))

(defun sector-place (sector)
  "The index of SECTOR's mission and its 0-based index within that mission."
  (loop for mission across *missions* for mission-index from 0
        for index = (position sector (mission-sectors mission))
        when index return (values mission-index index)
        finally (return (values 0 0))))

(defun sector-number (sector)
  "SECTOR's 1-based place in its mission."
  (1+ (nth-value 1 (sector-place sector))))

(defun accent-index (sector)
  ;; Step through the palette by place, so no two sectors of a mission share a colour
  ;; (missions have fewer sectors than there are colours), and each mission starts
  ;; somewhere new.
  (multiple-value-bind (mission index) (sector-place sector)
    (mod (+ index (* 2 mission)) (length +sector-accents+))))

(defun sector-accent (sector)
  (aref +sector-accents+ (accent-index sector)))

(defun sector-key-lights (sector top)
  "A grid of soft fill lights about every 12 m, hung low enough to reach the floor
and the undersides of the beams."
  (let* ((floor (sector-floor sector))
         (w (world-box-width floor)) (d (world-box-depth floor))
         (nx (max 1 (round w 12.0))) (nz (max 1 (round d 12.0)))
         (strength (if (open-sky-p sector) 0.0 (if (= (sector-theme sector) 7) 1.5 1.1))))
    (when (plusp strength)
      (destructuring-bind (r g b) (sector-accent sector)
        (loop for i below nx
              nconc (loop for j below nz
                          for x = (+ (- (world-box-x floor) (/ w 2)) (* (/ w nx) (+ i 0.5)))
                          for z = (+ (- (world-box-z floor) (/ d 2)) (* (/ d nz) (+ j 0.5)))
                          ;; Fainter towards the walls, so the middle of the room and the
                          ;; way forward stand out.
                          for edge = (max (abs (/ (- x (world-box-x floor)) (/ w 2)))
                                          (abs (/ (- z (world-box-z floor)) (/ d 2))))
                          for k = (* strength (- 1.0 (* 0.5 edge)))
                          collect (list x (* 0.6 top) z 13.0 (* k r) (* k g) (* k b))))))))

(defvar *dressing-cache* (make-hash-table))

(defun wall-top (sector)
  (reduce #'max (sector-walls sector)
          :key (lambda (wall) (+ (world-box-y wall) (/ (world-box-height wall) 2)))
          :initial-value 3.0))

(defun inside-floor-p (sector x z)
  (let ((floor (sector-floor sector)))
    (and (< (abs (- x (world-box-x floor))) (- (/ (world-box-width floor) 2) 0.05))
         (< (abs (- z (world-box-z floor))) (- (/ (world-box-depth floor) 2) 0.05)))))

(defun open-point-p (sector x z)
  (and (inside-floor-p sector x z)
       (notany (lambda (wall) (overlaps-p x z 0.02 wall))
               (cons (sector-gate sector) (sector-walls sector)))))

(defun theme-lamp-color (theme)
  (aref #((0.95 1.02 1.1) (1.05 1.45 1.55) (1.7 1.05 .62) (1.0 1.6 1.25)
           (0.95 1.02 1.1) (0.85 1.55 1.3) (1.2 1.25 1.45) (1.25 0.9 1.65))
        theme))

(defun dress-wall-face (sector wall nx nz boxes lights top)
  "Add pilasters, plinths, pipes and lamps along one exposed face of WALL."
  (let* ((wx (world-box-x wall)) (wz (world-box-z wall))
         (half-w (/ (world-box-width wall) 2)) (half-d (/ (world-box-depth wall) 2))
         (along-x (zerop nx))
         (span (if along-x half-w half-d))
         (face-x (+ wx (* nx half-w))) (face-z (+ wz (* nz half-d)))
         (material (world-box-material wall))
         (pipes (< (hash01 face-x face-z 3) 0.62))
         (segments (max 1 (round (/ (* 2 span) 1.5))))
         (length (/ (* 2 span) segments)))
    (dotimes (i segments)
      (let* ((offset (+ (- span) (* length (+ i 0.5))))
             (cx (if along-x (+ wx offset) face-x))
             (cz (if along-x face-z (+ wz offset)))
             (probe-x (+ cx (* nx 0.45))) (probe-z (+ cz (* nz 0.45))))
        (when (and (open-point-p sector probe-x probe-z)
                   ;; Keep the hatches clear of pilasters and pipes.
                   (notany (lambda (kind)
                             (multiple-value-bind (hx hz) (sector-hatch sector kind)
                               (< (+ (expt (- cx hx) 2) (expt (- cz hz) 2)) (expt 1.6 2))))
                           '(:exit :entry)))
          (flet ((on-face (depth-out y w h d mat &optional (glow 0.0) (along 0.0))
                   (let ((x (+ cx (* nx depth-out) (if along-x along 0.0)))
                         (z (+ cz (* nz depth-out) (if along-x 0.0 along))))
                     (push (list x y z (if along-x w d) h (if along-x d w) mat glow) boxes))))
            ;; Poured plinth and a hazard kick strip; the tidal locks are slimed with algae.
            (on-face 0.06 0.16 length 0.32 0.12 material)
            (when (= (sector-theme sector) 5)
              (on-face 0.04 0.55 length 0.5 0.06 +algae+))
            (when (= (sector-theme sector) 7)
              ;; The core: banks of server cabinets with rows of status lights, cable trays above.
              ;; Shallow enough (0.2 m) that the player's 0.25 m radius keeps them outside.
              (on-face 0.09 1.1 (* 0.92 length) 2.2 0.18 +core-panel+)
              (on-face 0.19 1.1 (* 0.86 length) 2.0 0.02 +black-steel+)
              (dotimes (row 6)
                (dotimes (led 4)
                  (let ((roll (hash01 cx cz row led)))
                    (on-face 0.205 (+ 0.45 (* 0.28 row)) 0.06 0.03 0.01
                             (cond ((< roll 0.55) +green-light+) ((< roll 0.8) +sea-green+)
                                   ((< roll 0.93) +amber-light+) (t +red-light+))
                             (+ 0.8 (* 1.6 roll))
                             (- (* 0.18 led) 0.27)))))
              (on-face 0.24 (- top 0.12) length 0.06 0.36 +grate+))
            (when (< (hash01 cx cz 11) 0.22)
              (on-face 0.07 0.40 length 0.12 0.04 +hazard+))
            ;; A painted band in the sector's colour runs round the room; in the core it
            ;; sits above the cabinets.
            (if (= (sector-theme sector) 7)
                (on-face 0.2 2.32 length 0.12 0.03 (aref +accent-paints+ (accent-index sector)))
                (on-face 0.07 1.05 length 0.14 0.03 (aref +accent-paints+ (accent-index sector))))
            ;; Steel pilaster at every other bay with a bolted cap.
            (when (evenp (round (+ (/ cx 1.5) (/ cz 1.5))))
              (on-face 0.09 (/ top 2) 0.32 top 0.18 +black-steel+ 0.0 (- (/ length 2)))
              (on-face 0.2 (- top 0.35) 0.42 0.12 0.06 +gunmetal+ 0.0 (- (/ length 2))))
            (when pipes
              (on-face 0.22 (- top 0.62) length 0.2 0.2 (if (= (sector-theme sector) 5) +verdigris+ +pipe+))
              (on-face 0.17 (- top 0.92) length 0.1 0.1 +steel+)
              (when (< (hash01 cx cz 5) 0.3)
                ;; A valve wheel on the main run.
                (on-face 0.36 (- top 0.62) 0.36 0.36 0.05 +dark-red+)))
            (let ((h (hash01 cx cz 7))
                  ;; The core's cabinets cover the wall, so its fittings would poke through them.
                  (bare (/= (sector-theme sector) 7)))
              (cond
                ((< h 0.16)
                 ;; Caged sodium lamp.
                 (when bare
                   (on-face 0.10 2.15 0.46 0.34 0.14 +black-steel+)
                   (on-face 0.19 2.15 0.36 0.10 0.06 +orange-light+ 3.2))
                 (push (list (+ cx (* nx 0.45)) 2.05 (+ cz (* nz 0.45)) 5.5 1.9 0.95 0.38) lights))
                ((not bare))
                ((< h 0.30)
                 ;; Junction box with a status light.
                 (on-face 0.12 1.35 0.55 0.7 0.18 +olive+)
                 (on-face 0.22 1.58 0.07 0.07 0.04 (if (< h 0.23) +green-light+ +red-light+) 2.0))
                ((< h 0.40)
                 ;; Vertical conduit.
                 (on-face 0.1 (/ top 2) 0.09 top 0.09 +gunmetal+ 0.0 0.3))))))))
    (values boxes lights)))

(defun stencil (boxes text x y z nx nz pixel material)
  "Paint TEXT centred on the wall face at X Y Z whose normal is NX NZ, as boxes of
PIXEL metres per glyph dot. Returns BOXES with the dots pushed on."
  (let* ((rx nz) (rz (- nx))            ; the reader's right, facing the wall
         (width (* pixel (1- (* 6 (length text)))))
         (left (- (/ width 2))))
    (loop for char across text for i from 0
          for index = (position char +glyph-chars+)
          when index
            do (let ((glyph (aref +glyphs+ index)))
                 (dotimes (row 7)
                   (let ((bits (aref glyph row)) (col 0))
                     (loop while (< col 5)
                           do (if (not (logbitp (- 4 col) bits))
                                  (incf col)
                                  (let ((run col))
                                    (loop while (and (< col 5) (logbitp (- 4 col) bits)) do (incf col))
                                    (let ((along (+ left (* pixel (+ (* 6 i) run (/ (- col run) 2.0)))))
                                          (length (* pixel (- col run))))
                                      (push (list (+ x (* rx along)) (- y (* pixel (- row 3))) (+ z (* rz along))
                                                  (if (zerop nx) length 0.02) pixel (if (zerop nx) 0.02 length)
                                                  material 0.0)
                                            boxes)))))))))
    boxes))

(defun stencil-faces (sector text-width)
  "Wall faces with a clear run long enough for a stencil TEXT-WIDTH wide: lists of
the face point and its normal, at least 10 m apart."
  (let (faces)
    (dolist (wall (sector-walls sector))
      (when (and (> (world-box-height wall) 2.0) (/= (world-box-material wall) +hidden-material+))
        (loop for (nx nz) in '((1 0) (-1 0) (0 1) (0 -1))
              for half = (/ (if (zerop nx) (world-box-width wall) (world-box-depth wall)) 2)
              for fx = (+ (world-box-x wall) (* nx (/ (world-box-width wall) 2)))
              for fz = (+ (world-box-z wall) (* nz (/ (world-box-depth wall) 2)))
              when (and (> (* 2 half) (+ text-width 1.0))
                        (loop for k from -0.5 to 0.5 by 0.1
                              for along = (* k (+ text-width 0.6))
                              always (open-point-p sector (+ fx (* nz along) (* nx 0.45))
                                                   (+ fz (* (- nx) along) (* nz 0.45))))
                        (notany (lambda (kind)
                                  (multiple-value-bind (hx hz) (sector-hatch sector kind)
                                    (< (+ (expt (- fx hx) 2) (expt (- fz hz) 2)) (expt 4.0 2))))
                                '(:exit :entry))
                        ;; Keep clear of anything the runner has to find and use.
                        (notany (lambda (point)
                                  (and point (< (+ (expt (- fx (first point)) 2) (expt (- fz (second point)) 2))
                                                (expt (+ 2.0 (/ text-width 2)) 2))))
                                (list* (sector-panel sector) (sector-valve sector) (sector-terminal sector)
                                       (append (sector-breakers sector)
                                               ;; Nor over a set piece.
                                               (remove nil (mapcar #'rest (sector-set-pieces sector))))))
                        (notany (lambda (face) (< (+ (expt (- fx (first face)) 2) (expt (- fz (second face)) 2))
                                                  (expt 10.0 2)))
                                faces))
                do (push (list fx fz nx nz) faces))))
    (nreverse faces)))

(defun sector-lamp-points (sector)
  (or (mapcar (lambda (fitting) (list (world-box-x fitting) (world-box-z fitting)))
              (sector-fittings sector))
      '((2.0 -2.0) (6.0 -2.0) (2.0 -7.2) (6.0 -7.2))))

(defun dress-ceilings (sector boxes lights lamp-color)
  "Ceiling slabs at each tile's own height. Round a tall bay the walls carry on up,
ribbed, with a gallery ledge at the usual ceiling height and sodium lamps high on
the walls; where a lower ceiling meets a higher one, a downstand closes the gap."
  (let* ((grid (sector-ceilings sector))
         (material (theme-wall-material (sector-theme sector)))
         ;; Set pieces that hang on a wall have it to themselves.
         (claimed (loop for kind in '(:burst-main :sluice-wheel)
                        for piece = (set-piece sector kind)
                        when piece collect (rest piece))))
    (destructuring-bind (rows columns) (array-dimensions grid)
      (flet ((height (r c) (if (array-in-bounds-p grid r c) (aref grid r c) 0.0)))
        (dotimes (r rows)
          ;; One slab for each run of equal height along the row.
          (let ((c 0))
            (loop while (< c columns)
                  do (let ((h (height r c)) (start c))
                       (loop while (and (< c columns) (= (height r c) h)) do (incf c))
                       (when (plusp h)
                         (destructuring-bind (x0 z) (tile-point start r)
                           (let ((x1 (first (tile-point (1- c) r))))
                             (push (list (/ (+ x0 x1) 2) (+ h 0.1) z (+ (- x1 x0) 3.0) 0.2 3.0 +ceiling+ 0.0)
                                   boxes))))))))
        (dotimes (r rows)
          (dotimes (c columns)
            (let ((h (height r c)))
              (when (plusp h)
                (destructuring-bind (x z) (tile-point c r)
                  (loop for (dc dr) in '((1 0) (-1 0) (0 1) (0 -1))
                        for nx = (float dc 1.0) for nz = (float (- dr) 1.0)
                        for beside = (height (+ r dr) (+ c dc))
                        for wall = (not (plusp beside))
                        for low = (if wall +room-height+ beside)
                        when (> h (+ low 0.01))
                          do (flet ((on-edge (out y along tall thick mat &optional (glow 0.0) (shift 0.0))
                                      ;; A box on this edge, OUT metres beyond it (into the
                                      ;; neighbour), SHIFT along it.
                                      (let ((bx (+ x (* nx (+ 1.5 out)) (* nz shift)))
                                            (bz (+ z (* nz (+ 1.5 out)) (* nx shift))))
                                        (push (list bx y bz (if (zerop nx) along thick) tall
                                                    (if (zerop nx) thick along) mat glow)
                                              boxes))))
                               (on-edge (if wall 0.1 0.0) (/ (+ low h) 2) (if wall 3.2 3.0) (- h low)
                                        0.2 material)
                               (when (and wall (> h (+ +room-height+ 1.5))
                                          (notany (lambda (at) (and (< (abs (- x (first at))) 7.0)
                                                                    (< (abs (- z (second at))) 2.0)))
                                                  claimed))
                                 ;; Rib, gallery ledge with its railing, and now and then a lamp.
                                 (on-edge -0.1 (/ (+ low h) 2) 0.3 (- h low) 0.2 +black-steel+)
                                 (on-edge -0.45 (- +room-height+ 0.05) 3.0 0.1 0.9 +grate+)
                                 (on-edge -0.12 (- +room-height+ 0.2) 3.0 0.2 0.24 +black-steel+)
                                 (on-edge -0.88 (+ +room-height+ 1.0) 3.0 0.05 0.05 +yellow-paint+)
                                 (on-edge -0.88 (+ +room-height+ 0.5) 3.0 0.04 0.04 +black-steel+)
                                 (on-edge -0.88 (+ +room-height+ 0.5) 0.05 1.0 0.05 +black-steel+)
                                 (when (< (hash01 x z nx nz 17) 0.34)
                                   (on-edge -0.12 (- h 1.2) 0.46 0.34 0.2 +black-steel+ 0.0 0.8)
                                   (on-edge -0.22 (- h 1.2) 0.36 0.1 0.06 +orange-light+ 3.2 0.8)
                                   (push (list (- (+ x (* nx 1.0)) (* nz -0.8)) (- h 1.4) (+ z (* nz 1.0) (* nx 0.8))
                                               6.0 1.9 0.95 0.38)
                                         lights)))))
                  (when (and (> h (+ +room-height+ 1.5)) (evenp r) (evenp c))
                    ;; Fill light up in the bay, so its height reads.
                    (push (list x (- h 1.2) z (* 1.4 h)
                                (* 0.9 (first lamp-color)) (* 0.9 (second lamp-color)) (* 0.9 (third lamp-color)))
                          lights)))))))))
    (values boxes lights)))

(defconstant +main-height+ 5.0 "Centre height of the burst main's pipe.")

(defun burst-curtain-z (z flow)
  "Where the burst main's curtain falls, for the main over tile Z: further out from
the wall the harder it pours."
  (- (+ z 1.5) 1.45 (* 0.4 flow)))

(defun dress-burst-main (x z boxes lights)
  "The fixed parts of a burst water main high on the north wall of tile X Z: the
pipe split open over the tile, its flanges and hangers, one hanger torn loose,
the blown-off access panel on the floor, and a sodium lamp above."
  (let ((zp (- (+ z 1.5) 0.75)) (y +main-height+))
    (flet ((add (bx by bz w h d material &optional (glow 0.0))
             (push (list bx by bz w h d material glow) boxes)))
      ;; The pipe, either side of the split.
      (dolist (side '(-1 1))
        (add (+ x (* side 3.375)) y zp 6.25 1.2 1.2 +pipe+)
        (dolist (along '(3.0 6.0))
          (add (+ x (* side along)) y zp 0.2 1.45 1.45 +black-steel+))
        (add (+ x (* side 4.5)) 6.0 zp 0.08 0.8 0.3 +black-steel+))
      ;; The split: a dark throat and torn plates curled back from it.
      (add x y zp 0.5 1.0 1.0 +black-steel+)
      (loop for (dx dy dz w h d) in '((-0.32 0.42 -0.5 0.18 0.5 0.06) (0.3 -0.4 -0.55 0.2 0.45 0.06)
                                      (-0.3 -0.45 -0.45 0.16 0.35 0.06) (0.34 0.38 -0.4 0.06 0.4 0.2))
            do (add (+ x dx) (+ y dy) (+ zp dz) w h d +pipe+))
      ;; A hanger torn loose: its strap stops short and the bar dangles below.
      (add (+ x 1.2) 6.15 zp 0.08 0.5 0.3 +black-steel+)
      (push (list (+ x 1.55) 3.95 (- zp 0.7) 0.06 1.1 0.06 +black-steel+ 0.0 0.0 0.45) boxes)
      ;; Water staining down the wall under the split.
      (add x 2.4 (- (+ z 1.5) 0.02) 1.8 4.8 0.02 +algae+)
      ;; The access panel the burst blew off, and a bent plate.
      (push (list (- x 2.6) 0.03 (- z 0.9) 1.1 0.06 0.8 +gunmetal+ 0.0 0.5) boxes)
      (push (list (+ x 2.2) 0.03 (- z 0.4) 0.6 0.04 0.5 +pipe+ 0.0 -0.8) boxes)
      ;; A sodium lamp above the pipe lights the falling water from behind.
      (add (- x 1.8) 5.95 (- (+ z 1.5) 0.1) 0.46 0.34 0.2 +black-steel+)
      (add (- x 1.8) 5.95 (- (+ z 1.5) 0.21) 0.36 0.1 0.04 +orange-light+ 3.2)
      (push (list (- x 1.8) 5.6 (- zp 0.3) 7.0 1.9 0.95 0.38) lights))
    (values boxes lights)))

(defun tide-height (sector)
  "How high the surge can climb in SECTOR's mission: where its tide line is left."
  (mission-flood-cap (aref *missions* (sector-place sector))))

(defconstant +wheel-height+ 3.6 "Height of the sluice wheel's hub.")
(defconstant +wheel-radius+ 2.6)

(defun dress-sluice-wheel (x z boxes lights)
  "The fixed parts of the lock's sluice wheel, on the south wall of tile X Z: the
axle bracket, painted depth marks beside it, and a lamp to light it."
  (let ((face (- z 1.5)))
    (flet ((add (bx by bz w h d material &optional (glow 0.0))
             (push (list bx by bz w h d material glow) boxes)))
      (add x +wheel-height+ (+ face 0.15) 1.2 1.2 0.3 +black-steel+)
      (add x +wheel-height+ (+ face 0.5) 0.4 0.4 0.7 +steel+)
      ;; Depth marks every 0.4 m, the last at the chamber's full level in red.
      (add (- x 3.3) 0.75 (+ face 0.02) 0.06 1.5 0.03 +enamel+)
      (dolist (y '(0.4 0.8))
        (add (- x 3.3) y (+ face 0.03) 0.45 0.06 0.03 +enamel+))
      (add (- x 3.3) +lock-full+ (+ face 0.03) 0.8 0.08 0.03 +red-paint+)
      ;; A flood lamp high on the wall above it.
      (add x 6.6 (+ face 0.12) 0.7 0.2 0.24 +black-steel+)
      (add x 6.5 (+ face 0.2) 0.6 0.04 0.16 +white-light+ 2.4)
      (push (list x 5.6 (+ face 1.6) 9.0 1.9 0.95 0.38) lights))
    (values boxes lights)))

(defun draw-sluice-wheel (game x z)
  "The lock's sluice wheel, turned by the water in the chamber: a toothed rim of
straight segments, six spokes and a hub; its counterweight drops as the water rises."
  (let* ((level (game-lock-level game))
         (angle (* 5.0 level))
         (zc (+ (- z 1.5) 0.75)) (r +wheel-radius+) (hy +wheel-height+)
         (segments 24) (step (/ (* 2 pi) segments)))
    (flet ((part (a radius w h d material &optional (roll a))
             ;; A box centred RADIUS out along angle A, rolled to ROLL.
             (box (+ x (* radius (cos a))) (+ hy (* radius (sin a))) zc w h d material 0.0 0.0 roll)))
      (dotimes (k segments)
        (let ((a (+ angle (* k step))))
          ;; Rim and inner flange, laid along the circle; a tooth on each segment.
          (part a r (* 1.06 r step) 0.3 0.36 +verdigris+ (+ a (/ pi 2)))
          (part a (- r 0.3) (* 1.06 (- r 0.3) step) 0.12 0.26 +verdigris+ (+ a (/ pi 2)))
          (part (+ a (/ step 2)) (+ r 0.24) 0.2 0.22 0.3 +black-steel+ (+ a (/ step 2) (/ pi 2)))))
      (dotimes (spoke 6)
        (let ((a (+ angle (* spoke (/ pi 3)))) (length (- r 0.75)))
          (part a (+ 0.45 (/ length 2)) length 0.2 0.22 +black-steel+)))
      (box x hy zc 0.9 0.9 0.5 +black-steel+ 0.0 0.0 angle)
      (box x hy (+ zc 0.28) 0.5 0.5 0.1 +hazard+ 0.0 0.0 angle))
    ;; The counterweight on its chain, beside the wheel.
    (let* ((cx (+ x 3.3)) (top (or (ceiling-height (current-sector game) cx zc) 7.2))
           (wy (- 5.0 (* 2.6 level))) (wtop (+ wy 0.45)))
      (box cx (- top 0.3) zc 0.5 0.5 0.5 +black-steel+)
      (box cx (/ (+ (- top 0.3) wtop) 2) zc 0.06 (- top 0.3 wtop) 0.06 +steel+)
      (box cx wy zc 0.7 0.9 0.6 +olive+)
      (box cx wy (- zc 0.31) 0.72 0.2 0.02 +hazard+))))

(defun dress-tide-line (sector boxes height)
  "A tide line round every wall at HEIGHT: a band of weed with a pale salt crust
along its top, where the surge stood before."
  (dolist (wall (sector-walls sector) boxes)
    (when (and (> (world-box-height wall) 2.0) (/= (world-box-material wall) +hidden-material+))
      (loop for (nx nz) in '((1 0) (-1 0) (0 1) (0 -1))
            for along-x = (zerop nx)
            for span = (/ (if along-x (world-box-width wall) (world-box-depth wall)) 2)
            for fx = (+ (world-box-x wall) (* nx (/ (world-box-width wall) 2)))
            for fz = (+ (world-box-z wall) (* nz (/ (world-box-depth wall) 2)))
            do (loop for offset from (+ (- span) 0.75) below span by 1.5
                     for cx = (if along-x (+ (world-box-x wall) offset) fx)
                     for cz = (if along-x fz (+ (world-box-z wall) offset))
                     when (and (open-point-p sector (+ cx (* nx 0.45)) (+ cz (* nz 0.45)))
                               (notany (lambda (kind)
                                         (multiple-value-bind (hx hz) (sector-hatch sector kind)
                                           (< (+ (expt (- cx hx) 2) (expt (- cz hz) 2)) (expt 1.6 2))))
                                       '(:exit :entry)))
                       do (flet ((band (out y h material)
                                   (push (list (+ cx (* nx out)) y (+ cz (* nz out))
                                               (if along-x 1.5 0.03) h (if along-x 0.03 1.5) material 0.0)
                                         boxes)))
                            (band 0.03 (- height 0.12) 0.24 +algae+)
                            (band 0.045 (+ height 0.03) 0.07 +enamel+)))))))

(defun dress-lockers (x z boxes tide)
  "A bank of crew lockers on the west wall of tile X Z, left by the surge: one
tipped over, one standing open with its owner's jacket still in it, a hard hat
and papers on the floor."
  (let ((face (- x 1.5)))
    (flet ((add (bx by bz w h d material &optional (yaw 0.0))
             (push (list bx by bz w h d material 0.0 yaw) boxes)))
      (loop for i below 5
            for lz = (- (+ z 1.8) (* 0.9 i))
            do (case i
                 (3)                    ; the one that went over
                 (1
                  ;; Open: a dark inside, the jacket, the door swung out, the name above.
                  (add (+ face 0.225) 0.95 lz 0.45 1.9 0.86 +black-steel+)
                  (add (+ face 0.225) 0.95 (+ lz 0.42) 0.45 1.9 0.02 +blue-paint+)
                  (add (+ face 0.225) 0.95 (- lz 0.42) 0.45 1.9 0.02 +blue-paint+)
                  (add (+ face 0.3) 1.2 lz 0.14 0.8 0.42 +yellow-paint+)
                  (add (+ face 0.3) 1.62 lz 0.04 0.04 0.3 +steel+)
                  (add (+ face 0.85) 0.95 (+ lz 0.47) 0.8 1.8 0.02 +blue-paint+ 0.25)
                  (add (+ face 0.462) 1.84 lz 0.01 0.1 0.7 +enamel+)
                  (setf boxes (stencil boxes "REYES" (+ face 0.47) 1.84 lz 1 0 0.012 +black-steel+)))
                 (t
                  (add (+ face 0.225) 0.95 lz 0.45 1.9 0.86 +blue-paint+)
                  (dotimes (slit 3)
                    (add (+ face 0.455) (+ 1.45 (* 0.08 slit)) lz 0.01 0.03 0.4 +black-steel+))
                  (add (+ face 0.455) 1.84 lz 0.01 0.06 0.3 +enamel+))))
      ;; Weed left across the fronts where the water stood.
      (add (+ face 0.47) (- tide 0.1) z 0.01 0.2 4.5 +algae+)
      ;; The tipped locker, door to the floor, and what fell out of it.
      (add (- x 0.05) 0.23 (- z 0.9) 1.9 0.45 0.86 +blue-paint+)
      (dotimes (slit 3)
        (add (+ x 0.45 (* 0.08 slit)) 0.46 (- z 0.9) 0.03 0.01 0.4 +black-steel+))
      (add (+ x 0.6) 0.08 (+ z 0.9) 0.3 0.16 0.34 +yellow-paint+)
      (add (+ x 0.6) 0.015 (+ z 0.9) 0.42 0.03 0.46 +yellow-paint+)
      (loop for (dx dz yaw) in '((1.1 -0.2 0.4) (1.4 0.5 -0.7) (0.9 -1.8 1.2) (1.7 -1.1 0.1) (0.5 1.5 -0.3))
            do (add (+ x dx) 0.006 (+ z dz) 0.21 0.005 0.3 +enamel+ yaw)))
    boxes))

(defun draw-burst-main (fx x z time dynamic)
  "The burst main pouring: a translucent curtain with bright streaks running down
it, a jet from the split, foam where it lands, and its own flickering light."
  (let ((flow (fx-main-flow fx)))
    (when (> flow 0.01)
      (let* ((w (+ 0.3 (* 1.5 flow))) (thick (+ 0.08 (* 0.18 flow)))
             (top (- +main-height+ 0.6)) (zc (burst-curtain-z z flow))
             (flicker (+ 0.85 (* 0.15 (sin (* 23.0 time))))))
        (box x (/ top 2) zc w top thick +water+)
        ;; White water inside the sheet, so it reads as a torrent and not as glass.
        (box x (/ top 2) zc (* 0.8 w) top (* 0.5 thick) +rain-glow+ 0.0 (* 0.22 flow flicker))
        (box x (- top 0.15) (/ (+ zc (- (+ z 1.5) 1.1)) 2) (* 0.6 w) 0.3 (+ 0.3 (* 0.4 flow)) +water+)
        (dotimes (i 18)
          (let* ((speed (+ 6.0 (* 3.0 (hash01 i 2))))
                 (len (+ 0.4 (* 0.6 (hash01 i 3))))
                 (y (- top (mod (+ (* time speed) (* top (hash01 i 4))) top))))
            (box (+ x (* w (- (hash01 i 1) 0.5))) (max (/ len 2) y)
                 (+ zc (* thick (- (hash01 i 5) 0.5))) 0.035 len 0.035
                 +rain-glow+ 0.0 (* 0.8 flow))))
        (box x 0.03 zc (+ w 1.4) 0.04 (+ 0.8 (* 1.2 flow)) +rain-glow+ 0.0 (* 0.3 flow flicker))
        (push (list x 1.8 (- zc 1.0) 6.5 (* 0.35 flow flicker) (* 0.75 flow flicker) (* 0.95 flow flicker))
              (car dynamic))))))

(defun update-burst-main (fx game dt)
  "Ease the main's flow toward what the breakers allow, and throw spray where it
lands; once shut it only drips."
  (let ((main (burst-main (current-sector game))))
    (when main
      (destructuring-bind (x z) (rest main)
        (let ((target (burst-flow game)))
          (setf (fx-main-flow fx)
                (if (< (game-sector-time game) 0.2)
                    target
                    (approach-value (fx-main-flow fx) target (* 0.6 dt)))))
        (let* ((flow (fx-main-flow fx)) (zc (burst-curtain-z z flow)) (w (+ 0.3 (* 1.5 flow))))
          (dotimes (i (floor (+ (* dt 120 flow) (fx-random fx 1.0))))
            (spawn fx :droplet (+ x (- (fx-random fx w) (/ w 2))) 0.1 zc
                   (- (fx-random fx 3.0) 1.5) (+ 1.0 (fx-random fx (* 2.5 flow))) (- (fx-random fx 3.0) 1.5)
                   0.6 0.04 +rain-glow+))
          (when (and (< flow 0.05) (< (fx-random fx 1.0) (* dt 4)))
            (spawn fx :drip x (- +main-height+ 0.6) (- (+ z 1.5) 1.3) 0.0 -1.0 0.0 1.2 0.02 +rain-glow+)))))))

(defun build-dressing (sector)
  (let* ((top (wall-top sector))
         (floor (sector-floor sector))
         (theme (sector-theme sector))
         (lamp-color (theme-lamp-color theme))
         boxes lights vents)
    ;; Ceiling slab and cross beams, unless this is the open deck.
    (unless (open-sky-p sector)
      (if (sector-ceilings sector)
          (multiple-value-setq (boxes lights) (dress-ceilings sector boxes lights lamp-color))
          (push (list (world-box-x floor) (+ top 0.1) (world-box-z floor)
                      (world-box-width floor) 0.2 (world-box-depth floor) +ceiling+ 0.0)
                boxes))
      (let* ((x0 (- (world-box-x floor) (/ (world-box-width floor) 2)))
             (count (floor (world-box-width floor) 3.0)))
        (loop for i from 1 below count
              for x = (+ x0 (* 3.0 i) -1.5)
              do (push (list x (- top 0.1) (world-box-z floor) 0.24 0.2
                             (world-box-depth floor) +black-steel+ 0.0)
                       boxes))))
    ;; Walls.
    (dolist (wall (remove +hidden-material+ (sector-walls sector) :key #'world-box-material))
      (if (> (world-box-height wall) 2.0)
          (loop for (nx nz) in '((1 0) (-1 0) (0 1) (0 -1))
                do (multiple-value-setq (boxes lights)
                     (dress-wall-face sector wall nx nz boxes lights top)))
          (cond
           ((eql (world-box-material wall) +parapet-material+)
            ;; Parapet: wet concrete with a coping stone and railing posts.
            (let ((x (world-box-x wall)) (z (world-box-z wall))
                  (w (world-box-width wall)) (d (world-box-depth wall)) (h (world-box-height wall)))
              (push (list x (* h 0.5) z w h d +parapet-material+ 0.0) boxes)
              (push (list x (+ h 0.05) z (+ w 0.1) 0.1 (+ d 0.1) +steel+ 0.0) boxes)
              ;; Thin rails along both axes join into continuous runs with neighbours.
              (dolist (post '((0.0 0.0) (1.0 0.0) (-1.0 0.0) (0.0 1.0) (0.0 -1.0)))
                (push (list (+ x (first post)) (+ h 0.45) (+ z (second post)) 0.06 0.8 0.06 +black-steel+ 0.0)
                      boxes))
              (push (list x (+ h 0.84) z w 0.05 0.06 +yellow-paint+ 0.0) boxes)
              (push (list x (+ h 0.84) z 0.06 0.05 d +yellow-paint+ 0.0) boxes)))
           (t
          (if (eql (world-box-material wall) +walkway-material+)
          ;; Walkways and stairs: a poured slab with a grated top and hazard nosing.
          (let ((x (world-box-x wall)) (z (world-box-z wall))
                (w (world-box-width wall)) (d (world-box-depth wall)) (h (world-box-height wall)))
            (push (list x (* h 0.5) z w h d +walkway-material+ 0.0) boxes)
            (push (list x (+ h 0.01) z (* w 0.9) 0.02 (* d 0.9) +grate+ 0.0) boxes)
            (dolist (side '((1 0) (-1 0) (0 1) (0 -1)))
              (destructuring-bind (sx sz) side
                (push (list (+ x (* sx (- (/ w 2) 0.06))) (+ h 0.012) (+ z (* sz (- (/ d 2) 0.06)))
                            (if (zerop sx) w 0.1) 0.025 (if (zerop sz) d 0.1) +hazard+ 0.0)
                      boxes))))
          ;; Machinery blocks become pump housings, or server racks in the core.
          (if (= (sector-theme sector) 7)
          (let ((x (world-box-x wall)) (z (world-box-z wall))
                (w (world-box-width wall)) (d (world-box-depth wall)) (h (world-box-height wall)))
            (push (list x (* h 0.5) z w h d +core-panel+ 0.0) boxes)
            (push (list x (+ h 0.04) z (* w 0.9) 0.08 (* d 0.9) +black-steel+ 0.0) boxes)
            (dolist (side '(-1 1))
              (dotimes (row 4)
                (dotimes (led 5)
                  (let ((roll (hash01 x z side row led)))
                    (push (list (+ x (* 0.3 (- led 2))) (+ 0.25 (* 0.24 row)) (+ z (* side (+ 0.01 (/ d 2))))
                                0.07 0.03 0.02
                                (if (< roll 0.7) +green-light+ (if (< roll 0.9) +sea-green+ +red-light+))
                                (+ 0.7 (* 1.5 roll)))
                          boxes))))))
          (let ((x (world-box-x wall)) (z (world-box-z wall))
                (w (world-box-width wall)) (d (world-box-depth wall)) (h (world-box-height wall)))
            (push (list x (* h 0.5) z w h d +olive+ 0.0) boxes)
            (push (list x (+ h 0.06) z (* w 0.8) 0.12 (* d 0.8) +gunmetal+ 0.0) boxes)
            (push (list x (+ h 0.32) (- z (* d 0.15)) 0.42 0.42 0.42 +steel+ 0.0) boxes)
            (push (list (+ x (* w 0.3)) (+ h 0.55) (+ z (* d 0.2)) 0.18 1.1 0.18 +pipe+ 0.0) boxes)
            (push (list x (* h 0.62) (- z (/ d 2) 0.005) (* w 0.6) 0.09 0.01 +hazard+ 0.0) boxes)
            (push (list (- x (* w 0.32)) (* h 0.82) (- z (/ d 2) 0.012) 0.08 0.08 0.02
                        +green-light+ 2.0)
                  boxes))))))))
    (let ((main (burst-main sector)))
      (when main
        (multiple-value-setq (boxes lights) (dress-burst-main (second main) (third main) boxes lights))))
    (let ((wheel (set-piece sector :sluice-wheel)))
      (when wheel
        (multiple-value-setq (boxes lights) (dress-sluice-wheel (second wheel) (third wheel) boxes lights))))
    (when (set-piece sector :tide-line)
      (setf boxes (dress-tide-line sector boxes (tide-height sector))))
    (let ((lockers (set-piece sector :lockers)))
      (when lockers
        (setf boxes (dress-lockers (second lockers) (third lockers) boxes (tide-height sector)))))
    ;; Wayfinding: the sector's number and name stencilled large on up to three walls.
    (let* ((text (format nil "~2,'0D  ~A" (sector-number sector) (sector-label sector)))
           (pixel 0.07)
           (width (* pixel (1- (* 6 (length text))))))
      (loop for (fx fz nx nz) in (stencil-faces sector width) repeat 3
            do ;; A dark board, edged in the sector's paint, carries the lettering.
               (push (list (+ fx (* nx 0.21)) 1.55 (+ fz (* nz 0.21))
                           (if (zerop nx) (+ width 0.5) 0.03) 0.85 (if (zerop nx) 0.03 (+ width 0.5))
                           +black-steel+ 0.0)
                     boxes)
               (dolist (dy '(-0.46 0.46))
                 (push (list (+ fx (* nx 0.215)) (+ 1.55 dy) (+ fz (* nz 0.215))
                             (if (zerop nx) (+ width 0.5) 0.03) 0.07 (if (zerop nx) 0.03 (+ width 0.5))
                             (aref +accent-paints+ (accent-index sector)) 0.0)
                       boxes))
               (setf boxes (stencil boxes text (+ fx (* nx 0.23)) 1.55 (+ fz (* nz 0.23)) nx nz pixel
                                    (if (= (sector-theme sector) 7) +yellow-paint+ +enamel+)))))
    ;; Ceiling lamps over the marked route; out on the deck, lamp posts instead.
    (dolist (point (sector-lamp-points sector))
      (destructuring-bind (x z) point
        (if (open-sky-p sector)
            (let ((px (+ x 1.2)))
              (push (list px 1.6 z 0.14 3.2 0.14 +black-steel+ 0.0) boxes)
              (push (list (- px 0.35) 3.2 z 0.8 0.08 0.1 +black-steel+ 0.0) boxes)
              (push (list (- px 0.7) 3.12 z 0.36 0.1 0.22 +white-light+ 2.0) boxes)
              (push (list (- px 0.7) 2.9 z 8.0 (first lamp-color) (second lamp-color) (third lamp-color))
                    lights))
            (let* ((ceiling (or (ceiling-height sector x z) top))
                   (hang (min top ceiling)))
              (when (> ceiling hang)
                ;; Up in a tall bay the lamp hangs on a rod at the usual height.
                (push (list x (/ (+ ceiling hang) 2) z 0.05 (- ceiling hang) 0.05 +black-steel+ 0.0) boxes))
              (push (list x (- hang 0.08) z 1.5 0.12 0.34 +black-steel+ 0.0) boxes)
              (push (list x (- hang 0.15) z 1.3 0.04 0.18 +white-light+ 2.2) boxes)
              (push (list x (- hang 0.45) z 7.5 (first lamp-color) (second lamp-color) (third lamp-color))
                    lights)))))
    ;; Storm vents in the ceiling let lightning and rain in.
    (let ((spots (remove-if-not (lambda (point) (and (not (open-sky-p sector))
                                                     (open-point-p sector (first point) (second point))
                                                     (< (abs (- (or (ceiling-height sector (first point) (second point))
                                                                    top)
                                                                top))
                                                        0.01)))
                                (loop for (x z) in (sector-lamp-points sector)
                                      collect (list (+ x 1.5) (- z 1.5))))))
      (loop for (x z) in spots for i from 0
            when (or (zerop i) (< (hash01 x z 13) 0.4))
              do (push (list x z) vents)
                 (push (list x (+ top 0.02) z 1.3 0.1 1.3 +grate+ 0.0) boxes)))
    (make-dressing :boxes (coerce (nreverse boxes) 'vector) :lights lights :vents vents
                   :keys (sector-key-lights sector top)
                   :ceiling top)))

(defun sector-dressing (sector)
  (or (gethash sector *dressing-cache*)
      (setf (gethash sector *dressing-cache*) (build-dressing sector))))

;;; ------------------------------------------------------------ particles

(defstruct particle
  (kind :spark) (x 0.0) (y 0.0) (z 0.0) (vx 0.0) (vy 0.0) (vz 0.0)
  (life 0.0) (span 1.0) (size 0.05) (material +spark-glow+) (yaw 0.0))

(defstruct flash-light x y z radius r g b (life 0.0) (span 0.1))

(defstruct fx
  (particles (make-array 0 :adjustable t :fill-pointer t))
  (lights nil) (rng (seeded-random-state 77))
  (storm-time 6.0) (flash 0.0) (thunder-delay -1.0) (drip-time 0.0)
  (time 0.0) (beams nil) (bolts nil)
  ;; Each machine's health when first seen, to tell when it is badly hurt.
  (full-health (make-hash-table :test 'eq))
  ;; How hard the burst main is pouring, eased toward BURST-FLOW.
  (main-flow 1.0))

(defun fx-random (fx range)
  (random range (fx-rng fx)))

(defun spawn (fx kind x y z vx vy vz span size material)
  (let ((particles (fx-particles fx)))
    (when (< (fill-pointer particles) 900)
      (vector-push-extend
       (make-particle :kind kind :x (float x 1.0) :y (float y 1.0) :z (float z 1.0)
                      :vx (float vx 1.0) :vy (float vy 1.0) :vz (float vz 1.0)
                      :span (float span 1.0) :size (float size 1.0) :material material
                      :yaw (fx-random fx 6.28))
       particles))))

(defun spray (fx kind count x y z &key (speed 3.0) (up 1.5) (span 0.5) (size 0.04)
                                       (material +spark-glow+) (dx 0.0) (dz 0.0))
  (dotimes (i count)
    (let ((angle (fx-random fx 6.283)) (s (+ 0.3 (fx-random fx 1.0))))
      (spawn fx kind x y z
             (+ (* dx speed) (* s speed 0.6 (cos angle)))
             (+ (* up (fx-random fx 1.0)) (* 0.4 s))
             (+ (* dz speed) (* s speed 0.6 (sin angle)))
             (+ (* span 0.5) (fx-random fx span)) size material))))

(defun add-flash (fx x y z radius r g b span)
  (push (make-flash-light :x x :y y :z z :radius radius :r r :g g :b b :life span :span span)
        (fx-lights fx)))

(defun react-to-effects (fx game)
  (dolist (effect (game-effects game))
    (destructuring-bind (kind &rest args) effect
      (case kind
        (:beam-cut (destructuring-bind (x z) args
                     (spray fx :spark 14 x 0.9 z :speed 3.0 :up 1.5 :span 0.35 :size 0.025)
                     (add-flash fx x 0.9 z 3.0 3.0 0.3 0.2 0.12)))
        (:wave-hit (destructuring-bind (x z) args
                     (spray fx :droplet 40 x 1.2 z :speed 3.0 :up 3.0 :span 0.9 :size 0.04
                                                   :material +rain-glow+)))
        (:bolt (destructuring-bind (x y z tx ty tz) args
                 (push (list x y z tx ty tz 0.12) (fx-bolts fx))
                 (add-flash fx x y z 3.0 3.0 0.4 0.2 0.08)))
        (:shield (destructuring-bind (x y z dx dz) args
                   (spray fx :spark 9 x y z :speed 3.5 :up 1.8 :dx (* -0.8 dx) :dz (* -0.8 dz)
                                            :span 0.25 :size 0.02)
                   (add-flash fx x y z 2.5 0.8 1.2 1.8 0.07)))
        (:slam (destructuring-bind (x z) args
                 (spray fx :debris 10 x 0.2 z :speed 3.5 :up 2.0 :span 0.9 :size 0.08 :material +ceiling+)
                 (spray fx :droplet 20 x 0.15 z :speed 3.0 :up 2.4 :span 0.6 :size 0.03
                                               :material +rain-glow+)
                 (add-flash fx x 0.6 z 5.0 2.4 1.2 0.4 0.15)))
        (:crit (destructuring-bind (x y z dx dz) args
                 (spray fx :spark 14 x y z :speed 4.0 :up 2.6 :dx (- dx) :dz (- dz) :span 0.35 :size 0.025)
                 (add-flash fx x y z 3.5 2.4 1.5 .4 0.1)))
        ((:windup :pounce) (destructuring-bind (x z) args
                             (spray fx :spark 4 x 0.2 z :speed 1.2 :up 0.8 :span 0.25 :size 0.02)))
        ((:skid :stagger) (destructuring-bind (x z) args
                            (spray fx :spark 10 x 0.15 z :speed 2.5 :up 1.0 :span 0.35 :size 0.02)
                            (spray fx :droplet 6 x 0.15 z :speed 1.2 :up 1.6 :span 0.4 :size 0.025
                                                          :material +rain-glow+)))
        (:emerge (destructuring-bind (x z) args
                   (spray fx :droplet 22 x 0.2 z :speed 1.6 :up 3.6 :span 0.8 :size 0.03
                                                 :material +rain-glow+)
                   (add-flash fx x 0.5 z 3.0 1.6 0.8 0.2 0.25)))
        (:pickup (destructuring-bind (x z kind) args
                   (spray fx :spark 10 x 0.4 z :speed 1.5 :up 2.5 :span 0.4 :size 0.02)
                   (if (eq kind :repair)
                       (add-flash fx x 0.8 z 4.0 0.4 2.2 1.0 0.25)
                       (add-flash fx x 0.8 z 4.0 2.2 1.4 0.3 0.25))))
        (:hit (destructuring-bind (x y z dx dz) args
                (spray fx :spark 7 x y z :speed 3.0 :up 2.2 :dx (- dx) :dz (- dz) :span 0.3 :size 0.02)
                (add-flash fx x y z 2.5 1.2 0.8 .35 0.08)))
        (:impact (destructuring-bind (x y z dx dz) args
                   (spray fx :spark 4 x y z :speed 2.0 :up 1.2 :dx (* -0.6 dx) :dz (* -0.6 dz)
                                            :span 0.25 :size 0.03)
                   (spray fx :debris 3 x y z :speed 1.2 :up 1.0 :span 0.6 :size 0.035
                                             :material +ceiling+)))
        (:explode (destructuring-bind (x z machine-kind) args
                    (if (eq machine-kind :eel)
                        ;; Eels are flesh, not machinery: a thrashing splash, no fireball.
                        (progn (spray fx :droplet 26 x 0.6 z :speed 2.2 :up 3.5 :span 0.8 :size 0.035
                                                             :material +rain-glow+)
                               (spray fx :debris 6 x 0.6 z :speed 1.5 :up 2.0 :span 1.2 :size 0.06
                                                           :material +eel-skin+))
                    (let ((y (case machine-kind (:sentinel 1.5) (:skitter 0.3) (:drone 2.2) (t 0.7))))
                      (spray fx :spark 28 x y z :speed 5.0 :up 4.5 :span 0.8 :size 0.03)
                      (spray fx :debris 14 x y z :speed 4.0 :up 4.5 :span 2.2 :size 0.12
                                                 :material (case machine-kind
                                                             (:sentinel +enamel+)
                                                             (:skitter +yellow-paint+)
                                                             (:warden +warden-armour+)
                                                             (:drone +enamel+)
                                                             (t +red-paint+)))
                      (add-flash fx x y z 8.0 3.2 1.7 0.6 0.4)))))
        (:muzzle (let* ((yaw (game-yaw game)) (pitch (game-pitch game))
                        (x (+ (game-x game) (* 0.6 (sin yaw)) (* 0.15 (cos yaw))))
                        (z (+ (game-z game) (* -0.6 (cos yaw)) (* 0.15 (sin yaw))))
                        (y (+ (eye-height game) (* 0.6 (sin pitch)) -0.12)))
                   (add-flash fx x y z (if (eq (first args) :scatter) 8.0 6.0) 3.4 2.2 1.0 0.06)
                   (spray fx :spark (if (eq (first args) :scatter) 6 2) x y z
                          :speed 2.5 :up 0.6 :dx (sin yaw) :dz (- (cos yaw)) :span 0.12 :size 0.02)))
        (:short (destructuring-bind (x z) args
                  (spray fx :spark 10 x 0.6 z :speed 2.0 :up 2.5 :span 0.4 :size 0.025)
                  (add-flash fx x 0.8 z 3.0 1.0 1.6 2.4 0.12)))
        (:valve (destructuring-bind (x z) args
                  (spray fx :droplet 16 x 1.0 z :speed 1.4 :up 2.4 :span 0.6 :size 0.03
                                                :material +rain-glow+)))
        (:shot-splash
         (destructuring-bind (x y z) args
           (spray fx :droplet 9 x (+ y 0.02) z :speed 0.9 :up 2.6 :span 0.45 :size 0.025
                                                :material +rain-glow+)))
        (:bubbles
         ;; A column of bubbles along the round's path, rising and wobbling.
         (destructuring-bind (x1 y1 z1 x2 y2 z2) args
           (let* ((length (sqrt (+ (expt (- x2 x1) 2) (expt (- y2 y1) 2) (expt (- z2 z1) 2))))
                  (count (min 40 (max 2 (round (* 5 length))))))
             (dotimes (i count)
               (let ((k (/ (+ i (fx-random fx 1.0)) count)))
                 (spawn fx :bubble (+ x1 (* k (- x2 x1))) (+ y1 (* k (- y2 y1))) (+ z1 (* k (- z2 z1)))
                        (- (fx-random fx 0.2) 0.1) (+ 0.15 (fx-random fx 0.3)) (- (fx-random fx 0.2) 0.1)
                        (+ 0.8 (fx-random fx 1.0)) (+ 0.012 (fx-random fx 0.02)) +rain-glow+))))))
        (:surge (setf (fx-flash fx) (max (fx-flash fx) 1.1)
                      (fx-thunder-delay fx) 0.35
                      (fx-storm-time fx) (max (fx-storm-time fx) 6.0)))
        (:splash (destructuring-bind (x z) args
                   (spray fx :droplet 7 x (max 0.25 (+ (game-flood game) 0.05)) z :speed 1.0 :up 2.2 :span 0.45 :size 0.025
                                                 :material +rain-glow+)))
        (:beam (destructuring-bind (x z tx tz visible) args
                 (declare (ignore visible))
                 (push (list x z tx tz 0.18) (fx-beams fx))
                 (add-flash fx x 1.6 z 6.0 4.0 0.5 0.3 0.15)))
        (:reserve (dolist (machine (game-machines game))
                    (when (and (plusp (machine-health machine)) (eq (machine-kind machine) :crawler))
                      (spray fx :droplet 12 (machine-x machine) 0.3 (machine-z machine)
                             :speed 1.5 :up 3.0 :span 0.7 :size 0.03 :material +rain-glow+))))
        (:breaker (add-flash fx (game-x game) 1.4 (game-z game) 5.0 1.0 2.5 1.8 0.4))))))

(defun update-fx (fx game dt events-out)
  "Advance particles, lights and the storm. Pushes timed sound events onto EVENTS-OUT."
  (incf (fx-time fx) dt)
  (let ((particles (fx-particles fx)) (keep 0))
    (dotimes (i (fill-pointer particles))
      (let ((p (aref particles i)))
        (incf (particle-life p) dt)
        (when (< (particle-life p) (particle-span p))
          (let ((gravity (ecase (particle-kind p)
                           ((:spark :droplet) 9.0) (:debris 11.0) (:rain 0.0) (:drip 7.0)
                           (:bubble -1.2) (:smoke -0.6))))
            (decf (particle-vy p) (* gravity dt))
            (when (member (particle-kind p) '(:spark :debris))
              (let ((drag (- 1.0 (* 1.5 dt))))
                (setf (particle-vx p) (* drag (particle-vx p)) (particle-vz p) (* drag (particle-vz p)))))
            (incf (particle-x p) (* dt (particle-vx p)))
            (incf (particle-y p) (* dt (particle-vy p)))
            (incf (particle-z p) (* dt (particle-vz p)))
            (when (eq (particle-kind p) :bubble)
              ;; Bubbles wobble up and burst at the surface.
              (incf (particle-x p) (* dt 0.25 (sin (* 13 (+ (particle-life p) (particle-yaw p))))))
              (when (or (null game) (> (particle-y p) (- (game-flood game) 0.01)))
                (setf (particle-life p) (particle-span p))))
            (when (< (particle-y p) (/ (particle-size p) 2))
              (case (particle-kind p)
                (:debris (setf (particle-y p) (/ (particle-size p) 2)
                               (particle-vy p) (* -0.35 (particle-vy p))
                               (particle-vx p) (* 0.6 (particle-vx p))
                               (particle-vz p) (* 0.6 (particle-vz p))))
                (:spark (setf (particle-y p) 0.01 (particle-vy p) (* -0.3 (particle-vy p))))
                (t (setf (particle-life p) (particle-span p)))))
            (when (< (particle-life p) (particle-span p))
              (setf (aref particles keep) p)
              (incf keep))))))
    (setf (fill-pointer particles) keep))
  (setf (fx-lights fx)
        (delete-if (lambda (light) (<= (decf (flash-light-life light) dt) 0)) (fx-lights fx)))
  (setf (fx-beams fx)
        (delete-if (lambda (beam) (<= (decf (fifth beam) dt) 0)) (fx-beams fx)))
  (setf (fx-bolts fx)
        (delete-if (lambda (bolt) (<= (decf (seventh bolt) dt) 0)) (fx-bolts fx)))
  ;; Lightning through the storm vents, followed by thunder.
  (setf (fx-flash fx) (max 0.0 (- (fx-flash fx) (* dt 3.5))))
  (when (<= (decf (fx-storm-time fx) dt) 0)
    (setf (fx-storm-time fx) (+ 7.0 (fx-random fx 12.0))
          (fx-flash fx) (+ 0.6 (fx-random fx 0.5))
          (fx-thunder-delay fx) (+ 0.4 (fx-random fx 1.6))))
  (when (and (> (fx-flash fx) 0.3) (< (fx-random fx 1.0) (* dt 9)))
    (setf (fx-flash fx) (max (fx-flash fx) 0.9)))
  (when (and (>= (fx-thunder-delay fx) 0) (< (decf (fx-thunder-delay fx) dt) 0))
    (push :thunder (car events-out)))
  ;; Rain through the vents and drips from the ceiling.
  (when game
    (let ((dressing (sector-dressing (current-sector game))))
      (when (open-sky-p (current-sector game))
        ;; Driving rain all around the runner.
        (dotimes (i (floor (+ (* dt 260) (fx-random fx 1.0))))
          (spawn fx :rain (+ (game-x game) (- (fx-random fx 16.0) 8.0)) 6.0
                 (+ (game-z game) (- (fx-random fx 16.0) 8.0)) 1.5 -12.0 0.6 0.55 0.012 +rain-glow+)))
      (dolist (vent (dressing-vents dressing))
        (when (< (fx-random fx 1.0) (* dt 22))
          (destructuring-bind (x z) vent
            (spawn fx :rain (+ x (- (fx-random fx 1.2) 0.6)) (dressing-ceiling dressing)
                   (+ z (- (fx-random fx 1.2) 0.6)) 0.0 -9.0 0.0 0.4 0.012 +rain-glow+))))
      (when (<= (decf (fx-drip-time fx) dt) 0)
        (setf (fx-drip-time fx) (+ 0.05 (fx-random fx 0.35)))
        (let* ((lamps (sector-lamp-points (current-sector game)))
               (lamp (nth (floor (fx-random fx (float (length lamps)))) lamps)))
          (let ((x (+ (first lamp) (- (fx-random fx 3.0) 1.5))) (z (+ (second lamp) (- (fx-random fx 3.0) 1.5))))
            (spawn fx :drip x (- (or (ceiling-height (current-sector game) x z) (dressing-ceiling dressing)) 0.2)
                   z 0.0 -1.0 0.0 1.2 0.015 +rain-glow+))))
      (update-burst-main fx game dt)
      ;; Spray flung off a breaking wave's crest.
      (let ((front (game-wave-front game)))
        (when front
          (let* ((floor (sector-floor (current-sector game)))
                 (depth (world-box-depth floor)) (z0 (world-box-z floor)))
            (dotimes (i (floor (* dt 220)))
              (spawn fx :droplet front 1.8 (+ z0 (- (fx-random fx depth) (/ depth 2)))
                     (* (game-wave-dir game) (+ 2.0 (fx-random fx 3.0))) (+ 1.5 (fx-random fx 2.5)) 0.0
                     0.6 0.04 +rain-glow+)))))
      ;; Venting wardens blow steam off their cores.
      (dolist (machine (game-machines game))
        (when (and (eq (machine-kind machine) :warden) (eq (machine-mode machine) :vent)
                   (plusp (machine-health machine)) (< (fx-random fx 1.0) (* dt 30)))
          (multiple-value-bind (ox oz) (rotate-offset (machine-yaw machine) 0.0 0.6)
            (spawn fx :droplet (+ (machine-x machine) ox) 1.2 (+ (machine-z machine) oz)
                   (- (fx-random fx 0.6) 0.3) (+ 1.5 (fx-random fx 1.0)) (- (fx-random fx 0.6) 0.3)
                   0.6 0.05 +rain-glow+))))
      ;; Machines down to half health or less smoke and spit sparks.
      (dolist (machine (game-machines game))
        (let* ((health (machine-health machine))
               (full (or (gethash machine (fx-full-health fx))
                         (setf (gethash machine (fx-full-health fx)) health))))
          (when (and (plusp health) (> full 1) (<= (* 2 health) full) (machine-active-p game machine)
                     (not (eq (machine-kind machine) :eel)))
            (let ((y (case (machine-kind machine) (:sentinel 2.1) (:skitter 0.5) (:drone 2.3) (:rig 2.4) (t 1.3))))
              (when (< (fx-random fx 1.0) (* dt 9))
                (spawn fx :smoke (+ (machine-x machine) (- (fx-random fx 0.3) 0.15)) y
                       (+ (machine-z machine) (- (fx-random fx 0.3) 0.15))
                       (- (fx-random fx 0.3) 0.15) (+ 0.5 (fx-random fx 0.4)) (- (fx-random fx 0.3) 0.15)
                       (+ 0.8 (fx-random fx 0.6)) (+ 0.07 (fx-random fx 0.06)) +black-steel+))
              (when (< (fx-random fx 1.0) (* dt 3))
                (spray fx :spark 4 (machine-x machine) y (machine-z machine)
                       :speed 1.8 :up 2.2 :span 0.35 :size 0.02))))))
      ;; Wrecks keep sparking.
      (dolist (machine (game-machines game))
        (when (and (not (plusp (machine-health machine))) (< (machine-dead-time machine) 30)
                   (< (fx-random fx 1.0) (* dt 2.5)))
          (spray fx :spark 3 (machine-x machine) 0.5 (machine-z machine)
                 :speed 1.5 :up 2.0 :span 0.4 :size 0.025))))))

(defun draw-particles (fx)
  (loop for p across (fx-particles fx)
        for fade = (- 1.0 (/ (particle-life p) (particle-span p)))
        do (ecase (particle-kind p)
             (:spark (box (particle-x p) (particle-y p) (particle-z p)
                          (particle-size p) (particle-size p) (* 3 (particle-size p))
                          +spark-glow+ (atan (particle-vx p) (- (particle-vz p))) (* 2.6 fade)))
             (:bubble (box (particle-x p) (particle-y p) (particle-z p)
                           (particle-size p) (particle-size p) (particle-size p)
                           +rain-glow+ (particle-yaw p) (* 0.9 (min 1.0 (* 4 fade)))))
             ((:rain :drip :droplet)
              (box (particle-x p) (particle-y p) (particle-z p)
                   (particle-size p) (if (eq (particle-kind p) :droplet) (particle-size p) 0.32)
                   (particle-size p) +rain-glow+ 0.0 (* 0.55 (min 1.0 (* 3 fade)))))
             (:debris (box (particle-x p) (particle-y p) (particle-z p)
                           (particle-size p) (* 0.6 (particle-size p)) (particle-size p)
                           (particle-material p) (particle-yaw p)))
             ;; Chunky smoke puffs that swell, then shrink away as they rise.
             (:smoke (let ((s (* (particle-size p) (+ 0.6 (* 1.6 (particle-life p))) (min 1.0 (* 3 fade)))))
                       (box (particle-x p) (particle-y p) (particle-z p) s s s
                            (particle-material p) (+ (particle-yaw p) (particle-life p))))))))

;;; ---------------------------------------------------------------- lights

(defun choose-lights (game fx dynamic eye-x eye-z)
  "Submit up to 16 lights: transient ones first, then the nearest fixtures."
  (let ((count 0))
    (flet ((light (x y z radius r g b)
             (when (< count 16)
               (incf count)
               (lw-light (float x 1.0) (float y 1.0) (float z 1.0) (float radius 1.0)
                         (float r 1.0) (float g 1.0) (float b 1.0)))))
      ;; The way forward always makes the cut, even mid-fight.
      (multiple-value-bind (x z) (way-forward game)
        (apply #'light x (- (way-forward-lamp-height (current-sector game) x z) 0.25) z 10.0
               +way-forward-light+))
      (dolist (l (fx-lights fx))
        (let ((k (/ (flash-light-life l) (flash-light-span l))))
          (light (flash-light-x l) (flash-light-y l) (flash-light-z l) (flash-light-radius l)
                 (* k (flash-light-r l)) (* k (flash-light-g l)) (* k (flash-light-b l)))))
      (dolist (l dynamic) (apply #'light l))
      (flet ((nearest (lights)
               (sort (copy-list lights)
                     #'< :key (lambda (l) (- (+ (abs (- (first l) eye-x)) (abs (- (third l) eye-z)))
                                             (fourth l))))))
        (let ((dressing (sector-dressing (current-sector game))))
          ;; The three nearest key lights always make the cut, ahead of the fixtures.
          (loop for l in (nearest (dressing-keys dressing)) repeat 3 do (apply #'light l))
          (dolist (l (nearest (dressing-lights dressing))) (apply #'light l)))))))

;;; ----------------------------------------------------------------- world

(defun draw-dressing (dressing)
  (loop for (x y z w h d material glow yaw roll) across (dressing-boxes dressing)
        do (box x y z w h d material (or yaw 0.0) glow (or roll 0.0))))

(defun water-height (game)
  "Height of the pool water in the filter beds."
  (+ -0.14 (* 0.46 (game-water-level game))))

(defun waterline (game)
  "The highest standing water: the beds or the surge over the whole deck."
  (max (water-height game) (game-flood game)))

(defun draw-gate (game sector time dynamic)
  (let* ((gate (sector-gate sector))
         (x (world-box-x gate)) (z (world-box-z gate))
         (w (world-box-width gate)) (h (world-box-height gate)) (d (world-box-depth gate))
         (open (min 1.0 (/ (game-gate-time game) 1.6)))
         (lift (* h (if (game-gate-open game) (* open open (- 3 (* 2 open))) 0.0)))
         ;; Under open sky there is nothing above to hide the leaf, so it sinks
         ;; into a slot in the deck instead of rising.
         (sinks (open-sky-p sector))
         (leaf-y (+ (world-box-y gate) (if sinks (- lift) lift)))
         (thin (< d 1.0)))
    (when sinks
      (box x 0.012 z (* w 0.98) 0.02 (* d 0.6) +black-steel+))
    (when (< lift (- h 0.05))
      (box x leaf-y z (* w 0.96) h (* d 0.55) +hazard+)
      ;; Ribs across the leaf.
      (dotimes (i 3)
        (box x (+ leaf-y (* (- i 1) 0.9)) z (* w 0.98) 0.14 (* d 0.65) +black-steel+)))
    ;; Frame posts and lintel beacon.
    (let ((post (if thin 0.18 0.3)))
      ;; Every gate sits in a wall running along x, so the posts flank it in x.
      (if (>= w d)
          (progn (box (- x (/ w 2)) (/ h 2) z post h (+ d 0.12) +black-steel+)
                 (box (+ x (/ w 2)) (/ h 2) z post h (+ d 0.12) +black-steel+))
          (progn (box x (/ h 2) (- z (/ d 2)) (+ w 0.12) h post +black-steel+)
                 (box x (/ h 2) (+ z (/ d 2)) (+ w 0.12) h post +black-steel+))))
    (let* ((moving (and (game-gate-open game) (< (game-gate-time game) 2.5)))
           (on (if moving (if (plusp (sin (* time 14))) 1.0 0.25) 0.6))
           (beacon-y (- h 0.25)))
      (box x beacon-y z 0.22 0.16 (+ d 0.3) (if (game-gate-open game) +green-light+ +amber-light+)
           0.0 (* 3.0 on))
      (when moving (push (list x beacon-y z 6.0 (* 2.2 on) (* 1.3 on) 0.3) (car dynamic))))))

(defun draw-console (x z material glow &key (height 1.0) (base 0.0))
  (box x (+ base (/ height 2)) z 0.5 height 0.42 +gunmetal+)
  (box x (+ base height 0.05) z 0.56 0.1 0.48 +black-steel+)
  (box x (+ base height 0.12) z 0.42 0.04 0.3 material 0.0 glow)
  (box x (+ base 0.03) z 0.8 0.06 0.7 +hazard+))

(defun draw-controls (game sector time dynamic)
  (let ((pulse (+ 1.6 (* 0.8 (sin (* time 4))))))
    (destructuring-bind (x z) (sector-panel sector)
      (let ((done (game-gate-open game)))
        ;; Once open it is a pump control: amber while it recharges, green when ready.
        (draw-console x z (cond ((not done) +amber-light+)
                                ((plusp (game-pump-cooldown game)) +red-light+)
                                (t +green-light+))
                      (if (and done (zerop (game-pump-cooldown game))) pulse 1.5)
                      :base (ground-height game x z))
        (push (list x 1.4 z 3.2 (if done 0.3 1.6) (if done 1.4 0.9) (if done 0.9 0.25))
              (car dynamic))))
    (loop for (x z) in (sector-breakers sector) for i from 0
          for reset = (< i (game-breakers-reset game))
          for next = (= i (game-breakers-reset game))
          do (box x 0.75 z 0.75 1.5 0.45 +olive+)
             (box x 1.55 z 0.85 0.1 0.55 +black-steel+)
             (box (- x 0.18) (if reset 1.2 0.72) (- z 0.26) 0.1 0.34 0.1 +yellow-paint+)
             (box (+ x 0.18) 1.3 (- z 0.24) 0.12 0.12 0.05
                  (if reset +green-light+ +red-light+) 0.0 (if next pulse 1.6))
             (when next (push (list x 1.4 z 2.6 1.6 0.3 0.15) (car dynamic))))
    ;; Hidden salvage caches: a battered crate with a teal strip, until found.
    (dolist (point (sector-caches sector))
      (unless (cache-found-p game point)
        (destructuring-bind (x z) point
          (let ((y (ground-height game x z)) (pulse (+ 1.2 (* 0.6 (sin (* 3 time))))))
            (box x (+ y 0.25) z 0.7 0.5 0.5 +olive+ 0.4)
            (box x (+ y 0.51) z 0.72 0.04 0.52 +black-steel+ 0.4)
            (box x (+ y 0.3) z 0.71 0.06 0.51 +sea-green+ 0.4 pulse)
            (push (list x (+ y 0.8) z 2.0 0.2 0.9 0.7) (car dynamic))))))
    ;; Crew log terminal: a slim pedestal with a softly glowing screen.
    (let ((terminal (sector-terminal sector)))
      (when terminal
        (destructuring-bind (x z) terminal
          (box x 0.55 z 0.36 1.1 0.3 +black-steel+)
          (box x 1.18 z 0.5 0.34 0.08 +gunmetal+ 0.0)
          (box x 1.18 z 0.42 0.26 0.1 +white-light+ 0.0 (+ 0.9 (* 0.2 (sin (* time 2.0)))))
          (push (list x 1.4 z 2.4 0.5 0.8 1.0) (car dynamic)))))
    ;; Lock gates: steel leaves that rise out of the floor slot while the chamber holds water.
    (let ((sealed (lock-sealed-p game)))
      (dolist (door (sector-lock-doors sector))
        (let ((x (world-box-x door)) (z (world-box-z door)))
          (box x 0.01 z 2.9 0.02 0.4 +black-steel+)
          (box (- x 1.45) 1.6 z 0.3 3.2 0.5 +black-steel+)
          (box (+ x 1.45) 1.6 z 0.3 3.2 0.5 +black-steel+)
          (when sealed
            (box x 0.7 z 2.7 1.4 0.24 +steel+)
            (box x 1.2 z 2.6 0.14 0.26 +hazard+)
            (box x 0.35 z 2.6 0.1 0.26 +black-steel+))
          (box x 2.9 z 0.4 0.14 0.6 (if sealed +red-light+ +green-light+) 0.0 1.6))))
    (let ((valve (sector-valve sector)))
      (when valve
        (destructuring-bind (x z) valve
          (let* ((filling (game-lock-filling game))
                 (y (ground-height game x z))
                 (spin (* (if filling 1.0 -1.0) 2.0 (game-lock-level game))))
            ;; A bronze valve wheel on a pedestal, lit sea-green while it floods.
            (box x (+ y 0.5) z 0.5 1.0 0.5 +blue-paint+)
            (box x (+ y 1.05) z 0.9 0.08 0.9 +verdigris+ spin)
            (box x (+ y 1.05) z 0.12 0.1 0.95 +verdigris+ spin)
            (box x (+ y 1.05) z 0.95 0.1 0.12 +verdigris+ spin)
            (box x (+ y 1.2) z 0.2 0.12 0.2 (if filling +sea-green+ +amber-light+) 0.0 pulse)
            (push (list x (+ y 1.6) z 3.0 (if filling 0.3 1.4) (if filling 1.6 0.9) (if filling 1.3 0.25))
                  (car dynamic))))))
    (let* ((locked (hatch-locked-p game))
           (ready (and (game-gate-open game) (not locked)))
           (material (cond (ready +green-light+) (locked +red-light+) (t +amber-light+)))
           (glow (if ready pulse 1.2))
           (transit (game-transit game))
           (open (if transit (min 1.0 (/ transit 0.5)) 0.0)))
      (multiple-value-bind (fx fz nx nz) (sector-hatch sector :exit)
        (let ((base (ground-height game (+ fx (* nx 1.0)) (+ fz (* nz 1.0)))))
          (draw-hatch fx fz nx nz open material glow base)
          ;; The release console stands beside the hatch, clear of the doorway.
          (let ((cx (+ fx (* nx 0.35) (* nz -1.6))) (cz (+ fz (* nz 0.35) (* nx 1.6))))
            (draw-console cx cz material glow :height 1.05 :base base)))
        (push (list (+ fx (* nx 0.6)) 2.6 (+ fz (* nz 0.6)) (if ready 5.5 3.5)
                    (if (eq material +red-light+) 2.0 (if ready 0.35 1.6))
                    (if (eq material +red-light+) 0.15 (if ready 1.8 0.9))
                    (if ready 1.0 0.2))
              (car dynamic))))
    ;; The hatch the runner came through, sealing behind them.
    (multiple-value-bind (fx fz nx nz) (sector-hatch sector :entry)
      (let ((closing (if (plusp (game-sector-index game))
                         (max 0.0 (- 1.0 (/ (game-sector-time game) 1.4)))
                         0.0)))
        (draw-hatch fx fz nx nz closing +red-light+ 1.2)))))

(defun draw-hatch (fx fz nx nz open material glow &optional (base 0.0))
  "A pressure hatch set into the wall face at FX FZ, facing along NX NZ.
OPEN runs from 0 (sealed) to 1 (leaf slid fully aside)."
  (let* ((yaw (if (zerop nx) 0.0 (/ pi 2)))
         (tx (- nz)) (tz nx)            ; along the wall
         (w 1.5) (h 2.3))
    (flet ((at (along out y width height depth material &optional (g 0.0))
             (box (+ fx (* tx along) (* nx out)) (+ base y) (+ fz (* tz along) (* nz out))
                  width height depth material yaw g)))
      ;; Dark passage behind the opening.
      (at 0 0.025 (/ h 2) w h 0.03 +lightning+ 0.0)
      ;; Guide strip running away down the dark passage.
      (at 0 0.04 0.02 0.12 0.02 0.01 +green-light+ (* 1.5 open))
      ;; Frame: posts, lintel, sill and hazard chevrons.
      (at (- (/ w 2) -0.14) 0.08 (/ (+ h 0.2) 2) 0.28 (+ h 0.2) 0.16 +gunmetal+)
      (at (+ (/ w -2) -0.14) 0.08 (/ (+ h 0.2) 2) 0.28 (+ h 0.2) 0.16 +gunmetal+)
      (at 0 0.08 (+ h 0.12) (+ w 0.56) 0.24 0.16 +gunmetal+)
      (at 0 0.1 (+ h 0.12) (* w 0.8) 0.08 0.17 +hazard+)
      (at 0 0.06 0.03 (+ w 0.2) 0.06 0.12 +steel+)
      ;; Status lamp over the door.
      (at 0 0.18 (+ h 0.36) 0.3 0.12 0.08 material glow)
      ;; Leaf: slides along the wall into the pocket.
      (let ((slide (* (+ w 0.1) open)))
        (when (< open 0.99)
          (at slide 0.05 (/ h 2) w h 0.1 +steel+)
          (at slide 0.105 (/ h 2) (* w 0.85) 0.12 0.02 +hazard+)
          (at slide 0.105 (* h 0.78) (* w 0.3) 0.32 0.02 +black-steel+)
          (at (+ slide (* w 0.32)) 0.11 (* h 0.48) 0.06 0.34 0.04 +gunmetal+))))))

(defun rotate-offset (yaw dx dz)
  (values (- (* (cos yaw) dx) (* (sin yaw) dz))
          (+ (* (sin yaw) dx) (* (cos yaw) dz))))

(defun draw-crawler (machine time)
  (let* ((x (machine-x machine)) (z (machine-z machine)) (yaw (machine-yaw machine))
         (alive (plusp (machine-health machine)))
         (dead (machine-dead-time machine))
         (glow (* 9.0 (machine-hit-time machine)))
         (phase (* 7.0 (machine-stride machine)))
         (sink (if alive 0.0 (min 0.42 (* 1.6 dead))))
         (bob (if alive (* 0.03 (sin (* 2 phase))) 0.0))
         (mode (and alive (machine-mode machine)))
         ;; Crouch to wind up, flatten in the leap, sag while recovering.
         (crouch (case mode
                   (:windup (+ 0.18 (* 0.03 (sin (* time 60)))))
                   (:pounce -0.12) (:recover 0.12) (t 0.0)))
         (body-y (- (+ 0.78 bob) sink crouch))
         (hull (if alive +red-paint+ +wreck+)))
    (flet ((part (dx y dz w h d material &optional (g glow) (extra-yaw 0.0))
             (multiple-value-bind (ox oz) (rotate-offset yaw dx dz)
               (box (+ x ox) y (+ z oz) w h d material (+ yaw extra-yaw) g))))
      (part 0 body-y 0 0.72 0.42 0.92 hull)
      (part 0 (+ body-y 0.26) 0.05 0.6 0.12 0.7 +black-steel+)
      (part 0 (+ body-y 0.36) 0.22 0.08 0.12 0.3 (if alive +yellow-paint+ +wreck+))
      (part 0 (+ body-y 0.05) -0.55 0.42 0.3 0.26 +gunmetal+)
      ;; Sensor bar.
      (part 0 (+ body-y 0.08) -0.69 0.32 0.06 0.03 (if alive +red-light+ +black-steel+)
            (cond ((not alive) 0.0)
                  ((eq mode :windup) (+ 9.0 (* 5.0 (sin (* time 40))) glow))
                  ((eq mode :recover) (+ 0.6 glow))
                  (t (+ 3.0 (* 1.5 (sin (* time 9))) glow))))
      ;; Mandibles.
      (part -0.14 (- body-y 0.12) -0.72 0.07 0.07 0.22 +steel+)
      (part 0.14 (- body-y 0.12) -0.72 0.07 0.07 0.22 +steel+)
      ;; Exhaust stacks.
      (part -0.2 (+ body-y 0.38) 0.38 0.09 0.2 0.09 +pipe+)
      (part 0.2 (+ body-y 0.38) 0.38 0.09 0.2 0.09 +pipe+)
      ;; Six legs: thigh out from the hull, shin down to the foot.
      (loop for (side along offset) in '((-1 -0.32 0.0) (1 -0.32 3.14) (-1 0.02 3.14)
                                          (1 0.02 0.0) (-1 0.34 0.0) (1 0.34 3.14))
            for lift = (if alive (* 0.14 (max 0.0 (sin (+ phase offset)))) 0.0)
            for swing = (if alive (* 0.08 (cos (+ phase offset))) 0.0)
            for spread = (if alive 0.62 0.8)
            do (part (* side 0.48) (+ body-y 0.08) (+ along swing) 0.4 0.08 0.1 +gunmetal+)
               (part (* side spread) (+ (* 0.5 (+ body-y 0.1)) lift (- (* 0.5 sink)))
                     (+ along (* 1.4 swing)) 0.08 (max 0.1 (- body-y sink -0.05)) 0.08
                     +black-steel+)
               (part (* side spread) (+ 0.03 lift) (+ along (* 1.4 swing)) 0.14 0.06 0.16 +rubber+)))))

(defun draw-skitter (machine time)
  (let* ((x (machine-x machine)) (z (machine-z machine)) (yaw (machine-yaw machine))
         (alive (plusp (machine-health machine)))
         (dead (machine-dead-time machine))
         (glow (* 9.0 (machine-hit-time machine)))
         (phase (* 11.0 (machine-stride machine)))
         (body-y (if alive (+ 0.3 (* 0.025 (sin (* 2 phase)))) (max 0.08 (- 0.3 (* 2 dead))))))
    (flet ((part (dx y dz w h d material &optional (g glow))
             (multiple-value-bind (ox oz) (rotate-offset yaw dx dz)
               (box (+ x ox) y (+ z oz) w h d material yaw g))))
      ;; A low wedge of a hull with a single sensor eye.
      (part 0 body-y 0 0.42 0.16 0.52 (if alive +yellow-paint+ +wreck+))
      (part 0 (+ body-y 0.1) 0.06 0.3 0.06 0.34 +black-steel+)
      (part 0 (+ body-y 0.02) -0.27 0.2 0.1 0.1 +gunmetal+)
      (part 0 (+ body-y 0.03) -0.325 0.1 0.05 0.02 (if alive +orange-light+ +black-steel+)
            (if alive (+ 4.0 (* 2.0 (sin (* time 14))) glow) 0.0))
      ;; Four quick legs.
      (loop for (side along offset) in '((-1 -0.16 0.0) (1 -0.16 3.14) (-1 0.18 3.14) (1 0.18 0.0))
            for lift = (if alive (* 0.08 (max 0.0 (sin (+ phase offset)))) 0.0)
            do (part (* side 0.3) (+ (* 0.5 body-y) lift) along 0.22 0.05 0.05 +black-steel+)
               (part (* side 0.4) (* 0.5 (+ 0.02 lift body-y -0.05)) along 0.04
                     (max 0.05 (- body-y 0.05)) 0.04 +gunmetal+)))))

(defun draw-warden (machine time)
  (let* ((x (machine-x machine)) (z (machine-z machine)) (yaw (machine-yaw machine))
         (alive (plusp (machine-health machine)))
         (dead (machine-dead-time machine))
         (glow (* 9.0 (machine-hit-time machine)))
         (mode (and alive (machine-mode machine)))
         (sink (if alive 0.0 (min 0.5 (* 1.2 dead))))
         (rear (if (eq mode :windup) (* 0.25 (min 1.0 (- 1.0 (/ (max 0.0 (machine-mode-time machine)) 0.75))))
                   0.0))
         (lower (if (eq mode :vent) 0.62 0.0))
         (body-y (- 0.95 sink))
         (armour (if alive +warden-armour+ +wreck+)))
    (flet ((part (dx y dz w h d material &optional (g glow) (extra 0.0))
             (multiple-value-bind (ox oz) (rotate-offset yaw dx dz)
               (box (+ x ox) y (+ z oz) w h d material (+ yaw extra) g))))
      ;; Twin tracks.
      (dolist (side '(-1 1))
        (part (* side 0.48) (- 0.2 (* 0.5 sink)) 0.0 0.26 0.4 1.2 +rubber+)
        (part (* side 0.48) (- 0.32 (* 0.5 sink)) 0.0 0.3 0.12 1.05 +gunmetal+))
      ;; Squat armoured hull with a hazard band and a sensor slit.
      (part 0 body-y 0.05 0.86 0.9 0.9 armour)
      (part 0 (+ body-y 0.5) 0.1 0.66 0.14 0.7 +black-steel+)
      (part 0 (+ body-y 0.2) -0.46 0.7 0.08 0.02 (if alive +hazard+ +wreck+))
      (part 0 (+ body-y 0.38) -0.46 0.4 0.06 0.02 (if alive +red-light+ +black-steel+)
            (if alive (if (eq mode :windup) (+ 8.0 (* 4.0 (sin (* time 40)))) 2.5) 0.0))
      ;; The core on its back, glowing hotter when it vents.
      (part 0 (+ body-y 0.1) 0.52 0.42 0.42 0.14 +black-steel+)
      (part 0 (+ body-y 0.1) 0.6 0.3 0.3 0.04 (if alive +orange-light+ +black-steel+)
            (if alive (+ (if (eq mode :vent) 7.0 2.4) (* 0.6 (sin (* time 6))) glow) 0.0))
      ;; Sensor turret riding above the shield, its eye flaring as it rears to slam.
      (part 0 (+ body-y 0.72) -0.05 0.4 0.24 0.36 armour)
      (part 0 (+ body-y 0.74) -0.24 0.3 0.06 0.02 (if alive +red-light+ +black-steel+)
            (if alive (if (eq mode :windup) (+ 9.0 (* 4.0 (sin (* time 40)))) 3.0) 0.0))
      ;; Venting opens a port on its chest: the core shows through, and so it can be hit.
      (when (eq mode :vent)
        (part 0 (+ body-y 0.05) -0.47 0.34 0.3 0.02 +orange-light+ (+ 6.0 (* 2.0 (sin (* time 12))))))
      ;; Curved shield: five riveted plates on an arc, raised in the rear-up, dropped to vent.
      (when alive
        (loop for i from -2 to 2
              for angle = (* i 0.32)
              for ox = (* 0.95 (sin angle)) for oz = (- (* 0.95 (cos angle)))
              for y = (+ 0.82 rear (- lower))
              do (part ox y (+ oz 0.25) 0.38 1.2 0.08 +steel+ glow (- angle))
                 (part ox (+ y 0.62) (+ oz 0.27) 0.4 0.06 0.1 +hazard+ 0.0 (- angle))
                 (part (+ ox (* 0.2 (cos angle))) y (+ oz 0.25 (* 0.2 (sin angle))) 0.04 1.2 0.11
                       +gunmetal+ 0.0 (- angle))))
      ;; Shield arm struts.
      (part -0.38 (+ body-y 0.15 rear (- (* 0.5 lower))) -0.4 0.08 0.08 0.5 +gunmetal+)
      (part 0.38 (+ body-y 0.15 rear (- (* 0.5 lower))) -0.4 0.08 0.08 0.5 +gunmetal+))))

(defun draw-eel (machine time game)
  "A smooth, sinuous eel: a chain of tapering ellipsoids laid along the path its
head has swum, rippling side to side, with glowing eyes and a wake where its
back breaks the surface."
  (let* ((alive (plusp (machine-health machine)))
         (surface (local-water game (machine-x machine) (machine-z machine)))
         (glow (* 9.0 (machine-hit-time machine)))
         (head-y (if alive (machine-lift machine) (max 0.05 (- (machine-lift machine) (* 0.8 (machine-dead-time machine))))))
         (points (cons (list (machine-x machine) (machine-z machine)) (machine-trail machine)))
         (count (min 16 (1- (length points)))))
    (loop for i from 0 below count
          for (ax az) = (nth i points)
          for (bx bz) = (nth (1+ i) points)
          for k = (/ i 15.0)
          for dx = (- ax bx) for dz = (- az bz)
          for heading = (atan dx (- dz))
          for length = (max 0.08 (sqrt (+ (* dx dx) (* dz dz))))
          ;; Lateral ripple travelling down the body, growing toward the tail.
          for sway = (if alive (* (+ 0.03 (* 0.12 k)) (sin (- (* 9.0 time) (* 0.8 i) (machine-phase machine)))) 0.0)
          for px = (+ (* 0.5 (+ ax bx)) (* sway (cos heading)))
          for pz = (+ (* 0.5 (+ az bz)) (* sway (sin heading)))
          ;; The body trails down from the head and sinks a little toward the tail.
          for py = (+ (* (- 1.0 (min 1.0 (* 3 k))) (- head-y (- surface 0.14))) (- surface 0.14) (* -0.12 k))
          for radius = (* 0.16 (- 1.0 (* 0.78 k)))
          ;; Long, overlapping segments read as one continuous body.
          do (blob px py pz (* 2 radius) (* 1.7 radius) (* 2.4 length) +eel-skin+ heading glow)
             ;; A low dorsal fin ridge, and bioluminescent spots to track them by in murky water.
             (when (< 1 i 14)
               (blob px (+ py (* 0.72 radius)) pz (* 0.45 radius) (* 0.9 radius) (* 2.0 length) +algae+ heading))
             (when (and alive (zerop (mod i 3)) (< 0 i 14))
               (dolist (side '(-1 1))
                 (blob (+ px (* side 0.6 radius (cos heading))) (+ py (* 0.35 radius))
                       (+ pz (* side 0.6 radius (sin heading)))
                       0.035 0.035 0.035 +sea-green+ heading (+ 2.5 (* 1.0 (sin (- (* 3 time) i))))))))
    ;; Head: a rounded snout, jaw, and two glowing eyes.
    (let* ((yaw (machine-yaw machine))
           (x (machine-x machine)) (z (machine-z machine))
           (striking (eq (machine-mode machine) :strike))
           (pitch-up (if striking 0.08 0.0)))
      (multiple-value-bind (fx fz) (rotate-offset yaw 0.0 -0.12)
        (blob (+ x fx) head-y (+ z fz) 0.3 0.22 0.42 +eel-skin+ yaw glow)
        (blob (+ x fx) (- head-y 0.08 pitch-up) (+ z fz) 0.24 0.1 0.36 +dark-red+ yaw)
        (dolist (side '(-1 1))
          (multiple-value-bind (ex ez) (rotate-offset yaw (* side 0.1) -0.24)
            (blob (+ x ex) (+ head-y 0.06) (+ z ez) 0.06 0.06 0.06 +sea-green+ yaw
                  (if alive (+ 4.0 (* 1.5 (sin (* time 7)))) 0.0)))))
      ;; Wake: a fading V of foam patches spreading behind the head as it swims shallow.
      (when (and alive (> head-y (- surface 0.3)))
        (loop for j from 1 to 4
              for (tx tz) = (nth (* 2 j) points)
              for spread = (* 0.12 j)
              when tx
                do (dolist (side '(-1 1))
                     (blob (+ tx (* side spread (cos yaw))) (+ surface 0.005) (+ tz (* side spread (sin yaw)))
                           (+ 0.12 (* 0.05 j)) 0.012 0.1 +rain-glow+ (+ yaw (* side 0.5))
                           (* 0.35 (- 1.0 (* 0.2 j))))))))))

(defun draw-drone (machine time)
  (let* ((alive (plusp (machine-health machine)))
         (dead (machine-dead-time machine))
         (x (machine-x machine)) (z (machine-z machine)) (yaw (machine-yaw machine))
         (y (if alive (machine-lift machine) (max 0.15 (- (machine-lift machine) (* 4.5 dead dead)))))
         (glow (* 9.0 (machine-hit-time machine)))
         (charging (and alive (eq (machine-mode machine) :windup)))
         (tilt (if alive (* 0.15 (sin (+ (* 1.3 time) (machine-phase machine)))) 0.6)))
    ;; Rounded hull, an underslung sensor pod and a red eye that flares to fire.
    (blob x y z 0.5 0.22 0.55 (if alive +enamel+ +wreck+) yaw glow)
    (blob x (+ y 0.08) z 0.3 0.12 0.3 +gunmetal+ yaw)
    (multiple-value-bind (ex ez) (rotate-offset yaw 0.0 -0.27)
      (blob (+ x ex) (- y 0.02) (+ z ez) 0.14 0.12 0.1 (if alive +red-light+ +black-steel+) yaw
            (cond ((not alive) 0.0) (charging (+ 9.0 (* 5.0 (sin (* time 50))))) (t 2.2))))
    (box x (- y 0.13) z 0.12 0.04 0.12 (if alive +white-light+ +black-steel+) yaw (if alive 1.2 0.0))
    ;; Four arms with spinning rotor discs.
    (loop for (ax az) in '((0.38 0.38) (-0.38 0.38) (0.38 -0.38) (-0.38 -0.38))
          for i from 0
          do (multiple-value-bind (ox oz) (rotate-offset yaw ax az)
               (let ((ry (+ y 0.04 (* tilt (if (plusp az) 0.12 -0.12)))))
                 (box (+ x (* 0.5 ox)) (+ y 0.03) (+ z (* 0.5 oz)) 0.05 0.04 0.3 +black-steel+
                      (+ yaw (atan ax az)))
                 (blob (+ x ox) ry (+ z oz) 0.12 0.08 0.12 +gunmetal+ yaw)
                 (when alive
                   (blob (+ x ox) (+ ry 0.06) (+ z oz) 0.42 0.012 0.42 +steel+
                         (+ (* 40.0 time) i) 0.0)))))))

(defun draw-rig (machine time dynamic)
  "The core's maintenance rig: an anchored base, an armoured column and turning
head, three glowing coolant cores on pods, and its sweeping cutting beam."
  (let* ((x (machine-x machine)) (z (machine-z machine)) (yaw (machine-yaw machine))
         (alive (plusp (machine-health machine)))
         (glow (* 6.0 (machine-hit-time machine)))
         (armour (if alive +core-panel+ +wreck+)))
    (flet ((part (dx y dz w h d material &optional (g 0.0) (spin 0.0))
             (multiple-value-bind (ox oz) (rotate-offset (+ yaw spin) dx dz)
               (box (+ x ox) y (+ z oz) w h d material (+ yaw spin) g))))
      ;; A work floodlight hangs over it; its head glows red while it lives.
      (push (list x 4.2 z 11.0 1.7 1.6 1.8) (car dynamic))
      (when alive (push (list x 3.0 z 4.0 2.0 0.2 0.15) (car dynamic)))
      ;; Anchored base with hazard skirting and four clamp feet.
      (box x 0.2 z 3.0 0.4 3.0 +black-steel+ 0.0)
      (box x 0.42 z 2.8 0.06 2.8 +hazard+ 0.0)
      (dolist (a '(0.785 2.356 3.927 5.498))
        (multiple-value-bind (ox oz) (rotate-offset a 0.0 1.6)
          (box (+ x ox) 0.25 (+ z oz) 0.6 0.5 0.6 +gunmetal+ a)))
      ;; Armoured column and the head that turns to track the runner.
      (part 0 1.4 0 2.2 2.0 2.2 armour glow)
      (part 0 2.55 0 1.6 0.5 1.6 +black-steel+)
      (part 0 2.95 0 1.1 0.4 1.1 armour glow)
      (part 0 2.95 -0.56 0.7 0.12 0.04 (if alive +red-light+ +black-steel+) (if alive 4.0 0.0))
      ;; Coolant pods: each core glows until it bursts.
      (loop for health in (machine-cores machine) for angle in *rig-core-angles*
            do (multiple-value-bind (ox oz) (rotate-offset (+ yaw angle) 0.0 -1.1)
                 (box (+ x ox) 1.45 (+ z oz) 0.7 0.9 0.7 +gunmetal+ (+ yaw angle))
                 (multiple-value-bind (cx cz) (rotate-offset (+ yaw angle) 0.0 -1.62)
                   (if (plusp health)
                       (progn
                         (blob (+ x cx) 1.45 (+ z cz) 0.62 0.74 0.42 +orange-light+ (+ yaw angle)
                               (+ 5.0 (* 1.5 (sin (* 5 time))) (* 0.5 (- 6 health))))
                         (push (list (+ x cx) 1.45 (+ z cz) 3.5 2.2 1.0 0.25) (car dynamic)))
                       (blob (+ x cx) 1.45 (+ z cz) 0.58 0.7 0.38 +wreck+ (+ yaw angle))))))
      ;; The cutting beam, sweeping at knee height.
      (when alive
        (dolist (a (rig-beam-angles machine))
          (let ((dx (sin a)) (dz (- (cos a))))
            (box (+ x (* 8.5 dx)) 0.9 (+ z (* 8.5 dz)) 0.06 0.06 14.0 +red-glow+ a 6.0)
            (box (+ x (* 1.6 dx)) 0.9 (+ z (* 1.6 dz)) 0.3 0.3 0.3 +red-light+ a 6.0)))))))

(defun draw-pickups (game time dynamic)
  (dolist (pickup (game-pickups game))
    (destructuring-bind (kind x z) pickup
      (let* ((bob (+ 0.32 (* 0.06 (sin (+ (* 3 time) x z)))))
             (spin (* 1.4 time))
             (pulse (+ 2.0 (* 1.2 (sin (* 5 time))))))
        (ecase kind
          (:ammo
           (box x bob z 0.34 0.2 0.22 +olive+ spin)
           (box x (+ bob 0.11) z 0.3 0.03 0.18 +amber-light+ spin pulse)
           (push (list x 0.6 z 2.2 (* 0.5 pulse) (* 0.3 pulse) (* 0.06 pulse)) (car dynamic)))
          (:repair
           (box x bob z 0.26 0.3 0.26 +enamel+ spin)
           (box x bob z 0.28 0.07 0.1 +green-light+ spin pulse)
           (box x bob z 0.1 0.07 0.28 +green-light+ spin pulse)
           (push (list x 0.6 z 2.2 (* 0.1 pulse) (* 0.55 pulse) (* 0.25 pulse)) (car dynamic))))))))

(defun draw-sentinel (machine time game)
  (let* ((x (machine-x machine)) (z (machine-z machine)) (yaw (machine-yaw machine))
         (alive (plusp (machine-health machine)))
         (glow (* 9.0 (machine-hit-time machine)))
         (charging (and alive (machine-charging machine)))
         (charge (if charging (- 1.0 (/ (max 0.0 (machine-attack-time machine)) 0.72)) 0.0))
         (dead (machine-dead-time machine))
         (head-y (if alive (+ 1.55 (* 0.03 (sin (* time 1.7)))) (max 0.35 (- 1.55 (* 4 dead))))))
    (flet ((part (dx y dz w h d material &optional (g glow) (spin 0.0))
             (multiple-value-bind (ox oz) (rotate-offset (+ yaw spin) dx dz)
               (box (+ x ox) y (+ z oz) w h d material (+ yaw spin) g))))
      ;; Tripod base, fixed to the floor.
      (dolist (angle '(0.0 2.094 4.189))
        (multiple-value-bind (ox oz) (rotate-offset angle 0 0.42)
          (box (+ x ox) 0.1 (+ z oz) 0.16 0.2 0.5 +black-steel+ angle)
          (box (+ x (* 0.5 ox)) 0.3 (+ z (* 0.5 oz)) 0.12 0.4 0.12 +gunmetal+ angle)))
      (box x 0.5 z 0.42 0.25 0.42 +gunmetal+ 0.0 glow)
      (when alive (box x 0.95 z 0.16 0.9 0.16 +steel+ 0.0 glow))
      ;; Turret head tracks the runner.
      (part 0 head-y 0 0.62 0.46 0.62 (if alive +enamel+ +wreck+))
      (part 0 (+ head-y 0.27) 0.06 0.44 0.08 0.44 +black-steel+)
      (part 0 head-y 0.33 0.3 0.28 0.1 +gunmetal+)
      (part 0 (- head-y 0.04) -0.42 0.11 0.11 0.36 +black-steel+)
      (part -0.22 (+ head-y 0.12) -0.32 0.04 0.04 0.02 +hazard+)
      (part 0 (+ head-y 0.09) -0.315 0.36 0.08 0.02
            (cond ((not alive) +black-steel+) (charging +red-light+) (t +cyan-glow+))
            (if alive (+ (if charging (+ 2.0 (* 8.0 charge)) 1.6) glow) 0.0))
      (when (and alive (not charging))
        (part 0 (+ head-y 0.09) -0.322 0.08 0.06 0.01 +white-light+ (+ 1.0 (* 2.0 (max 0.0 (sin (* time 3))))))))
    (when charging
      ;; Telegraph: a thin targeting laser from the lens to the locked position.
      (let ((tx (machine-charge-x machine)) (tz (machine-charge-z machine)))
        (when (> (+ (expt (- tx x) 2) (expt (- tz z) 2)) 0.09)
          (beam-box x (+ head-y 0.09) z tx (- (eye-height game) 0.25) tz (+ 0.012 (* 0.02 charge))
                    +red-glow+ (+ 0.6 (* 2.5 charge) (* 1.5 charge (if (plusp (sin (* time 40))) 1 0)))))))))

(defun beam-box (x0 y0 z0 x1 y1 z1 thick material glow)
  "A square bar THICK across from X0 Y0 Z0 to X1 Y1 Z1, sloping as it needs to."
  (let* ((dx (- x1 x0)) (dy (- y1 y0)) (dz (- z1 z0))
         (run (sqrt (+ (* dx dx) (* dz dz)))))
    ;; Laid along the box's x axis: roll lifts it to the slope, yaw turns it to bearing.
    (box (+ x0 (* 0.5 dx)) (+ y0 (* 0.5 dy)) (+ z0 (* 0.5 dz))
         (sqrt (+ (* run run) (* dy dy))) thick thick material
         (atan dz dx) glow (atan dy run))))

(defun draw-bolts (fx)
  (dolist (bolt (fx-bolts fx))
    (destructuring-bind (x y z tx ty tz life) bolt
      (let* ((dx (- tx x)) (dy (- ty y)) (dz (- tz z))
             (flat (max 0.01 (sqrt (+ (* dx dx) (* dz dz)))))
             (len (sqrt (+ (* flat flat) (* dy dy))))
             (k (/ life 0.12)))
        ;; A short bright dash travelling from the drone toward its mark.
        (loop for seg from 0 below 6
              for a = (/ seg 6.0) for b = (/ (+ seg 0.7) 6.0)
              do (let ((m (* 0.5 (+ a b))))
                   (box (+ x (* m dx)) (+ y (* m dy)) (+ z (* m dz))
                        (* 0.05 k) (* 0.05 k) (* (- b a) len) +red-glow+ (atan dx (- dz)) (* 10.0 k))))))))

(defun draw-beams (fx game)
  (dolist (beam (fx-beams fx))
    (destructuring-bind (x z tx tz life) beam
      (let ((k (/ life 0.18)))
        (beam-box x 1.64 z tx (- (eye-height game) 0.25) tz (* 0.09 k) +red-glow+ (* 14.0 k))))))

(defun draw-water (game sector)
  (let ((top (water-height game)))
    (when (> top 0.004)
      (dolist (pool (sector-water sector))
        (box (world-box-x pool) (/ (- top 0.2) 2) (world-box-z pool)
             (world-box-width pool) (+ top 0.2) (world-box-depth pool)
             (if (eq (game-finale-phase game) :purge) +flood-water+ +water+)))))
  ;; Lock chamber water, with a streak of foam where the valve pours in.
  (let ((level (game-lock-level game)))
    (when (> level 0.004)
      (let ((opacity (min 1.0 (/ level 0.3))))
        (dolist (lock (sector-locks sector))
          (water-surface (world-box-x lock) level (world-box-z lock)
                         (world-box-width lock) (world-box-depth lock)
                         :swell 0.03 :opacity (max 0.04 opacity))))))
  ;; Surge water over the whole deck.
  (let ((flood (game-flood game)) (floor (sector-floor sector)))
    (when (> flood 0.002)
      ;; A thin film is nearly clear and thickens to full murk by knee depth, so
      ;; the water fades in as it rises and fades out as the pumps drain it.
      (let ((opacity (min 1.0 (/ flood 0.3))))
        (water-surface (world-box-x floor) flood (world-box-z floor)
                       (- (world-box-width floor) 0.1) (- (world-box-depth floor) 0.1)
                       :swell (min 0.06 (* 0.08 flood)) :opacity (max 0.04 opacity))))))

(defun draw-markers (sector time)
  (dolist (marker (sector-markers sector))
    (let ((pulse (+ 0.9 (* 0.9 (max 0.0 (sin (- (* time 3.0) (* 0.9 (world-box-z marker)))))))))
      (box (world-box-x marker) 0.012 (world-box-z marker)
           (world-box-width marker) 0.02 (world-box-depth marker) +amber-light+ 0.0 pulse))))

(defun draw-world (game fx time)
  (let* ((sector (current-sector game))
         (dressing (sector-dressing sector))
         (dynamic (list nil)))
    (draw-block-floor sector)
    (when (open-sky-p sector)
      (draw-storm-sky game fx time sector)
      (draw-wave game time))
    (dolist (wall (sector-walls sector))
      (when (and (> (world-box-height wall) 2.0) (/= (world-box-material wall) +hidden-material+))
        (box (world-box-x wall) (world-box-y wall) (world-box-z wall)
             (world-box-width wall) (world-box-height wall) (world-box-depth wall)
             (world-box-material wall))))
    (draw-dressing dressing)
    (dolist (vent (dressing-vents dressing))
      (box (first vent) (+ (dressing-ceiling dressing) 0.12) (second vent) 1.2 0.05 1.2
           +lightning+ 0.0 (+ 0.08 (* 6.0 (fx-flash fx))))
      (when (> (fx-flash fx) 0.1)
        (push (list (first vent) (- (dressing-ceiling dressing) 0.3) (second vent) 12.0
                    (* 3.0 (fx-flash fx)) (* 3.4 (fx-flash fx)) (* 4.2 (fx-flash fx)))
              (car dynamic))))
    (draw-markers sector time)
    (draw-way-forward-lamp game)
    (draw-gate game sector time dynamic)
    (draw-controls game sector time dynamic)
    (let ((main (burst-main sector)))
      (when main (draw-burst-main fx (second main) (third main) time dynamic)))
    (let ((wheel (set-piece sector :sluice-wheel)))
      (when wheel (draw-sluice-wheel game (second wheel) (third wheel))))
    (draw-water game sector)
    (draw-pickups game time dynamic)
    (dolist (machine (game-machines game))
      (when (or (machine-active-p game machine) (not (plusp (machine-health machine))))
        (let ((*hostile* (plusp (machine-health machine))))
          (ecase (machine-kind machine)
            (:sentinel (draw-sentinel machine time game))
            (:crawler (draw-crawler machine time))
            (:skitter (draw-skitter machine time))
            (:warden (draw-warden machine time))
            (:eel (draw-eel machine time game))
            (:drone (draw-drone machine time))
            (:rig (draw-rig machine time dynamic)))))
      (when (and (machine-active-p game machine) (not (member (machine-kind machine) '(:skitter :eel :rig))))
        (let ((charging (or (machine-charging machine) (eq (machine-mode machine) :windup))))
          (push (list (machine-x machine) (if (eq (machine-kind machine) :sentinel) 1.6 0.9)
                      (machine-z machine) (if charging 4.0 2.2)
                      (if charging 2.6 (if (eq (machine-kind machine) :sentinel) 0.2 1.1))
                      (if charging 0.2 (if (eq (machine-kind machine) :sentinel) 0.8 0.1))
                      (if charging 0.1 (if (eq (machine-kind machine) :sentinel) 0.9 0.05)))
                (car dynamic)))))
    (when (member (game-finale-phase game) '(:defend :purge :reserve))
      ;; Rotating alarm beacons wash the deck in red.
      (let ((sweep (max 0.0 (sin (* time 5.0)))))
        (destructuring-bind (x z) (sector-exit sector)
          (push (list x 2.6 (+ z 2.0) 9.0 (* 3.0 sweep) (* 0.25 sweep) (* 0.15 sweep)) (car dynamic)))))
    (draw-beams fx game)
    (draw-bolts fx)
    (draw-particles fx)
    (car dynamic)))

(defun draw-storm-sky (game fx time sector)
  "Out on the crest: a low churning cloud deck, the sea heaving below the
parapets, distant barrier pylons, and lightning striking out at sea."
  (declare (ignore game))
  (let* ((floor (sector-floor sector))
         (cx (world-box-x floor)) (cz (world-box-z floor))
         (flash (fx-flash fx)))
    ;; The sea, well below the deck, its swell rolling.
    (water-surface cx -3.2 cz 320.0 320.0 :swell 0.55)
    ;; Cloud deck: clusters of soft billows drifting overhead, lit from within
    ;; when lightning fires.
    (loop for i from 0 below 22
          for a = (* i 0.2856)
          for r = (+ 26.0 (* 26.0 (hash01 i 3)))
          for bx = (+ cx (* r (cos a)) (* 6.0 (sin (+ (* 0.05 time) i))))
          for bz = (+ cz (* r (sin a)))
          for by = (+ 24.0 (* 6.0 (hash01 i 5)))
          for glow = (+ 0.035 (* flash (+ 0.7 (* 0.8 (hash01 i 11)))))
          do (dotimes (j 4)
               (let ((size (+ 14.0 (* 12.0 (hash01 i j 7)))))
                 (blob (+ bx (* 9.0 (- (hash01 i j 1) 0.5)))
                       (+ by (* 2.5 (hash01 i j 2)))
                       (+ bz (* 9.0 (- (hash01 i j 3) 0.5)))
                       size (* 0.32 size) (* 0.8 size) +lightning+ (* 6.28 (hash01 i j 4)) glow))))
    (box cx 34.0 cz 600.0 2.0 600.0 +lightning+ 0.0 (+ 0.025 (* 0.8 flash)))
    ;; Barrier pylons marching off into the murk.
    (loop for i from -3 to 3
          unless (zerop i)
            do (box (+ cx (* i 55.0)) 6.0 (+ cz -70.0) 6.0 18.0 6.0 +black-steel+)
               (box (+ cx (* i 55.0)) 15.4 (+ cz -70.0) 1.2 0.6 1.2 +red-light+ 0.0 1.5))
    ;; A bolt striking the sea while the flash is bright.
    (when (> flash 0.45)
      (let* ((seed (floor (fx-storm-time fx)))
             (bx (+ cx (* 80.0 (- (hash01 seed 1) 0.5))))
             (bz (+ cz -60.0 (* 30.0 (hash01 seed 2))))
             (y 30.0) (x bx) (z bz))
        (loop for k from 0 below 9
              for ny = (- y 3.6)
              for nx = (+ x (* 3.0 (- (hash01 seed k 3) 0.5)))
              for nz = (+ z (* 3.0 (- (hash01 seed k 4) 0.5)))
              do (let ((dx (- nx x)) (dy (- ny y)) (dz (- nz z)))
                   (box (* 0.5 (+ x nx)) (* 0.5 (+ y ny)) (* 0.5 (+ z nz))
                        0.25 (sqrt (+ (* dx dx) (* dy dy) (* dz dz))) 0.25 +lightning+
                        (atan dx (- dz)) (* 12.0 flash)))
                 (setf x nx y ny z nz))))))

(defun draw-wave (game time)
  "A wave breaking across the deck: a Gerstner-water surface lying just under
the deck that the breaking crest lifts as it travels, with a steep leaning face,
a long back slope and foam where it peaks."
  (declare (ignore time))
  (let ((front (game-wave-front game)))
    (when front
      (let* ((floor (sector-floor (current-sector game))))
        (lw-set-breaker (float front 1.0) (float (game-wave-dir game) 1.0) 1.9 1)
        (water-surface (world-box-x floor) -0.04 (world-box-z floor)
                       (world-box-width floor) (world-box-depth floor)
                       :swell 0.0 :breaking t)))))

(defun draw-block-floor (sector)
  (let ((floor (sector-floor sector)))
    (box (world-box-x floor) (world-box-y floor) (world-box-z floor)
         (world-box-width floor) (world-box-height floor) (world-box-depth floor) +floor+)))

;;; ---------------------------------------------------------------- weapon

(defun draw-weapon (game sway-x sway-y)
  (let* ((weapon (game-weapon game))
         (kick (* (float (game-flash-time game) 1.0) (if (eq weapon :scatter) 1.4 0.55)))
         (reload (game-reload-time game))
         (reload-k (if (plusp reload) (sin (* pi (min 1.0 (/ reload (reload-duration weapon game))))) 0.0))
         (lower (+ (* 0.22 reload-k) (if (game-sprinting game) 0.08 0.0)))
         (aim (float (game-aim game) 1.0))
         (bob (game-bob game))
         (bob-x (* 0.012 (sin bob) (- 1.0 aim)))
         (bob-y (* 0.010 (abs (cos bob)) (- 1.0 aim)))
         (x (+ (* 0.19 (- 1.0 aim)) bob-x sway-x (if (game-sprinting game) 0.05 0.0)))
         (y (- (+ -0.2 (* (if (eq weapon :sidearm) 0.115 0.10) aim) kick bob-y sway-y) lower))
         (z (- 0.55 (* 0.5 kick) (* 0.06 aim)))
         ;; Turned a little toward the crosshair so the side of the gun shows; square on
         ;; when aiming down the sights.
         (turn (* 0.16 (- 1.0 aim))))
    (lw-begin-weapon)
    (flet ((part (dx dy dz w h d material &optional (g 0.0))
             (multiple-value-bind (ox oz) (rotate-offset turn dx dz)
               (box (+ x ox) (+ y dy) (+ z oz) w h d material turn g))))
      ;; Sleeve, cuff and glove.
      (part 0.06 -0.13 -0.2 0.12 0.12 0.34 +rubber+)
      (part 0.05 -0.115 -0.04 0.125 0.125 0.04 +blue-paint+)
      (part 0.0 -0.07 -0.02 0.085 0.09 0.11 +black-steel+)
      (ecase weapon
        (:sidearm
         ;; Steel slide with rear serrations and an ejection port, over a black frame.
         (part 0 0.0 0.06 0.07 0.06 0.27 +steel+)
         (part 0 0.031 0.06 0.06 0.004 0.25 +gunmetal+)
         (dolist (side '(-1 1))
           (dotimes (i 4)
             (part (* side 0.0355) 0.0 (+ -0.055 (* 0.018 i)) 0.003 0.042 0.007 +black-steel+))
           (part (* side 0.0355) 0.012 0.1 0.003 0.022 0.055 +black-steel+))
         (part 0 -0.04 0.02 0.064 0.035 0.22 +black-steel+)
         (part 0 -0.058 0.12 0.05 0.014 0.07 +gunmetal+)
         (part 0 -0.1 -0.04 0.058 0.13 0.075 +rubber+)
         (part 0 -0.088 0.055 0.03 0.01 0.07 +black-steel+)
         (part 0 -0.07 0.088 0.03 0.03 0.008 +black-steel+)
         (part 0 -0.055 0.04 0.012 0.03 0.012 +gunmetal+)
         (part 0 0.0 0.2 0.03 0.03 0.01 +black-steel+)
         (part 0 0.038 0.17 0.01 0.016 0.01 +green-light+ 2.5)
         (part -0.016 0.038 -0.05 0.008 0.016 0.01 +green-light+ 2.5)
         (part 0.016 0.038 -0.05 0.008 0.016 0.01 +green-light+ 2.5))
        (:carbine
         ;; Olive receiver on a notched rail, vented handguard, curved magazine, stock and scope.
         (part 0 0.0 0.02 0.075 0.085 0.3 +olive+)
         (part 0 0.048 0.05 0.04 0.012 0.34 +gunmetal+)
         (dotimes (i 10)
           (part 0 0.055 (+ -0.1 (* 0.03 i)) 0.042 0.004 0.008 +black-steel+))
         (part 0 -0.005 0.27 0.07 0.07 0.22 +black-steel+)
         (dolist (side '(-1 1))
           (dotimes (i 3)
             (part (* side 0.0355) -0.005 (+ 0.2 (* 0.05 i)) 0.003 0.03 0.025 +olive+)))
         (part 0 0.0 0.43 0.03 0.03 0.12 +black-steel+)
         (part 0 0.0 0.495 0.045 0.045 0.03 +gunmetal+)
         (part 0 -0.1 0.08 0.05 0.12 0.07 +black-steel+)
         (part 0 -0.17 0.1 0.05 0.06 0.066 +black-steel+)
         (part 0 -0.105 0.08 0.052 0.012 0.072 +hazard+)
         (part 0 -0.09 -0.05 0.055 0.11 0.065 +rubber+)
         (part 0 -0.03 -0.2 0.06 0.09 0.16 +rubber+)
         (part 0 -0.03 -0.285 0.064 0.1 0.012 +rubber+)
         (part 0 0.085 0.03 0.05 0.05 0.15 +black-steel+)
         (part 0 0.06 -0.01 0.03 0.02 0.02 +gunmetal+)
         (part 0 0.06 0.08 0.03 0.02 0.02 +gunmetal+)
         (part 0 0.085 0.106 0.052 0.052 0.01 +gunmetal+)
         (part 0 0.085 -0.046 0.052 0.052 0.01 +gunmetal+)
         (part 0 0.085 -0.05 0.042 0.042 0.004 +cyan-glow+ 0.03)
         (when (> aim 0.6) (part 0 0.085 -0.053 0.006 0.006 0.003 +red-light+ 2.5))
         (part -0.04 0.0 0.18 0.006 0.016 0.08 +orange-light+ 1.4))
        (:harpoon
         ;; A pneumatic harpoon gun: verdigris body banded in steel, a blue air tank with
         ;; a pressure gauge, and the barbed bolt itself.
         (part 0 0.0 0.05 0.08 0.085 0.32 +verdigris+)
         (dolist (z '(-0.06 0.08 0.19))
           (part 0 0.0 z 0.084 0.089 0.018 +steel+))
         (part 0 0.0 0.36 0.05 0.05 0.34 +steel+)
         (dolist (z '(0.3 0.42 0.52))
           (part 0 0.0 z 0.056 0.056 0.016 +verdigris+))
         (part 0 -0.065 0.12 0.07 0.07 0.3 +blue-paint+)
         (part 0 -0.065 0.25 0.074 0.012 0.04 +hazard+)
         (part -0.037 -0.065 0.04 0.004 0.04 0.04 +enamel+)
         (part -0.039 -0.06 0.04 0.003 0.022 0.004 +red-light+ 1.2)
         (part 0 -0.1 -0.04 0.06 0.13 0.075 +rubber+)
         (part 0 0.055 0.05 0.03 0.03 0.12 +black-steel+)
         (when (plusp (game-harpoon-rounds game))
           (part 0 0.0 0.58 0.018 0.018 0.22 +steel+)
           (part 0 0.0 0.7 0.04 0.04 0.05 +gunmetal+)
           (part 0.022 0.0 0.675 0.012 0.01 0.035 +steel+)
           (part -0.022 0.0 0.675 0.012 0.01 0.035 +steel+))
         (part -0.042 0.02 0.12 0.006 0.016 0.06 +sea-green+ 1.6))
        (:scatter
         ;; Black receiver with steel side plates, a ribbed barrel over the magazine
         ;; tube, a dark red pump and a shell carrier.
         (part 0 0.0 0.04 0.085 0.09 0.3 +black-steel+)
         (dolist (side '(-1 1))
           (part (* side 0.0435) 0.005 0.04 0.003 0.06 0.22 +steel+))
         (part 0 0.012 0.04 0.088 0.02 0.25 +gunmetal+)
         (part 0 0.025 0.36 0.045 0.045 0.36 +black-steel+)
         (part 0 0.05 0.36 0.012 0.008 0.36 +gunmetal+)
         (part 0 -0.025 0.32 0.04 0.04 0.3 +steel+)
         (let ((pump (+ 0.25 (* 0.12 (min 1.0 (* 3 (game-shot-time game)))))))
           (part 0 -0.03 pump 0.075 0.065 0.16 +dark-red+)
           (dotimes (i 4)
             (part 0 -0.03 (+ pump -0.06 (* 0.04 i)) 0.078 0.068 0.008 +black-steel+)))
         (part 0 0.025 0.545 0.055 0.055 0.025 +gunmetal+)
         (part 0 -0.07 -0.12 0.065 0.11 0.2 +rubber+)
         (part 0 -0.07 -0.225 0.068 0.115 0.012 +black-steel+)
         (part 0 0.052 0.52 0.01 0.012 0.01 +amber-light+ 2.0)
         (part 0 0.055 -0.06 0.03 0.02 0.02 +black-steel+)
         (dotimes (i (game-scatter-rounds game))
           (part -0.047 (- 0.03 (* 0.024 i)) 0.0 0.018 0.018 0.05 +red-paint+)
           (part -0.047 (- 0.03 (* 0.024 i)) -0.028 0.019 0.019 0.008 +yellow-paint+))))
      (when (> (game-flash-time game) 0.03)
        (let ((muzzle (ecase weapon (:sidearm 0.2) (:carbine 0.44) (:scatter 0.52) (:harpoon 0.55)))
              (size (if (eq weapon :scatter) 0.22 0.13)))
          (part 0 0.0 (+ muzzle 0.06) size (* 0.8 size) (* 1.3 size) +spark-glow+ 9.0)
          (part 0 0.0 (+ muzzle 0.1) (* 0.45 size) (* 1.6 size) (* 0.4 size) +amber-light+ 7.0))))
    (lw-end-weapon)))
