;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Turn a captured title loop (PPM frames from `low-water --title-loop DIR`)
;;; into a seamlessly looping animated GIF, with no image libraries.
;;;
;;;   sbcl --script tools/make-gif.lisp FRAME-DIR LOOP-FRAMES FPS OUT.gif
;;;
;;; The capture holds LOOP-FRAMES frames for one loop plus a few more past its
;;; end; those extra frames are cross-faded into the opening ones, so anything
;;; that does not repeat exactly (rain, ripples) joins without a jump. Frames
;;; are halved in size, share one median-cut palette, get a light ordered
;;; dither, and are LZW-encoded with the looping extension.

(defpackage #:make-gif (:use #:cl))
(in-package #:make-gif)

(declaim (optimize (speed 2) (safety 1)))

(defun read-ppm (path)
  "Width, height and an RGB byte vector from a binary P6 file."
  (with-open-file (in path :element-type '(unsigned-byte 8))
    (flet ((token ()
             (let ((chars '()))
               (loop for byte = (read-byte in)
                     do (cond ((= byte 35) (loop until (= (read-byte in) 10)))
                              ((member byte '(9 10 13 32)) (when chars (return)))
                              (t (push (code-char byte) chars))))
               (coerce (nreverse chars) 'string))))
      (assert (string= (token) "P6"))
      (let* ((w (parse-integer (token))) (h (parse-integer (token))) (max (parse-integer (token)))
             (data (make-array (* w h 3) :element-type '(unsigned-byte 8))))
        (assert (= max 255))
        (read-sequence data in)
        (values w h data)))))

(defun halve (w h data)
  "A 2x2 box-filtered copy at half size."
  (let* ((w2 (floor w 2)) (h2 (floor h 2))
         (out (make-array (* w2 h2 3) :element-type '(unsigned-byte 8))))
    (dotimes (y h2)
      (dotimes (x w2)
        (dotimes (c 3)
          (setf (aref out (+ c (* 3 (+ x (* y w2)))))
                (round (+ (aref data (+ c (* 3 (+ (* 2 x) (* 2 y w)))))
                          (aref data (+ c (* 3 (+ (* 2 x) 1 (* 2 y w)))))
                          (aref data (+ c (* 3 (+ (* 2 x) (* (1+ (* 2 y)) w)))))
                          (aref data (+ c (* 3 (+ (* 2 x) 1 (* (1+ (* 2 y)) w))))))
                       4)))))
    (values w2 h2 out)))

(defun blend (a b weight)
  "A mixed toward B by WEIGHT."
  (let ((out (make-array (length a) :element-type '(unsigned-byte 8))))
    (dotimes (i (length a) out)
      (setf (aref out i) (round (+ (* (- 1.0 weight) (aref a i)) (* weight (aref b i))))))))

;;; ---------------------------------------------------------------- palette

(defun median-cut (frames colors)
  "COLORS representative colours for all FRAMES, by median cut over a 5-bit histogram."
  (let ((histogram (make-hash-table)))
    (dolist (data frames)
      (loop for i from 0 below (length data) by 3
            do (incf (gethash (logior (ash (ash (aref data i) -3) 10)
                                      (ash (ash (aref data (+ i 1)) -3) 5)
                                      (ash (aref data (+ i 2)) -3))
                              histogram 0))))
    (let ((boxes (list (loop for key being the hash-keys of histogram using (hash-value count)
                             collect (list (ldb (byte 5 10) key) (ldb (byte 5 5) key) (ldb (byte 5 0) key) count)))))
      (flet ((spread (box channel)
               (- (reduce #'max box :key (lambda (e) (nth channel e)))
                  (reduce #'min box :key (lambda (e) (nth channel e))))))
        ;; Split the box with the widest weighted spread until there are enough.
        (loop while (< (length boxes) colors)
              do (let* ((box (first (sort (remove-if (lambda (b) (< (length b) 2)) (copy-list boxes)) #'>
                                          :key (lambda (b) (* (loop for e in b sum (fourth e))
                                                              (max (spread b 0) (spread b 1) (spread b 2)))))))
                        (channel (if box (let ((s (list (spread box 0) (spread box 1) (spread box 2))))
                                           (position (reduce #'max s) s)))))
                   (unless box (return))
                   (let* ((sorted (sort (copy-list box) #'< :key (lambda (e) (nth channel e))))
                          (half (/ (loop for e in sorted sum (fourth e)) 2))
                          (cut (max 1 (min (1- (length sorted))
                                           (loop for e in sorted for i from 1 sum (fourth e) into total
                                                 when (>= total half) return i)))))
                     (setf boxes (list* (subseq sorted 0 cut) (subseq sorted cut) (remove box boxes)))))))
      (map 'vector (lambda (box)
                     (let ((n (loop for e in box sum (fourth e))))
                       (flet ((avg (c) (min 255 (round (* 8.2 (/ (loop for e in box sum (* (nth c e) (fourth e))) n))))))
                         (list (avg 0) (avg 1) (avg 2)))))
           boxes))))

(defun nearest-table (palette)
  "For every 5-bit-per-channel colour, the index of the nearest palette entry."
  (let ((table (make-array 32768 :element-type '(unsigned-byte 8))))
    (dotimes (key 32768 table)
      (let ((r (+ 4 (* 8 (ldb (byte 5 10) key)))) (g (+ 4 (* 8 (ldb (byte 5 5) key)))) (b (+ 4 (* 8 (ldb (byte 5 0) key))))
            (best 0) (best-distance most-positive-fixnum))
        (loop for (pr pg pb) across palette for i from 0
              for d = (+ (* 3 (expt (- r pr) 2)) (* 4 (expt (- g pg) 2)) (* 2 (expt (- b pb) 2)))
              when (< d best-distance) do (setf best i best-distance d))
        (setf (aref table key) best)))))

(defparameter *bayer* #(0 8 2 10 12 4 14 6 3 11 1 9 15 7 13 5))

(defun index-frame (w h data table)
  "Palette indices for a frame, with a light 4x4 ordered dither."
  (let ((out (make-array (* w h) :element-type '(unsigned-byte 8))))
    (dotimes (y h out)
      (dotimes (x w)
        (let* ((i (* 3 (+ x (* y w))))
               (d (- (aref *bayer* (+ (mod x 4) (* 4 (mod y 4)))) 7.5)))
          (flet ((q (v) (ash (max 0 (min 255 (round (+ v d)))) -3)))
            (setf (aref out (+ x (* y w)))
                  (aref table (logior (ash (q (aref data i)) 10) (ash (q (aref data (+ i 1))) 5)
                                      (q (aref data (+ i 2))))))))))))

;;; ---------------------------------------------------------------- GIF writing

(defun lzw (indices)
  "GIF LZW data for 8-bit INDICES, as a byte vector."
  (let ((out (make-array 0 :element-type '(unsigned-byte 8) :adjustable t :fill-pointer t))
        (bits 0) (nbits 0)
        (clear 256) (end 257)
        (table (make-hash-table :size 8192)) (next 258) (width 9))
    (flet ((emit (code)
             (setf bits (logior bits (ash code nbits))) (incf nbits width)
             (loop while (>= nbits 8)
                   do (vector-push-extend (logand bits 255) out)
                      (setf bits (ash bits -8)) (decf nbits 8))))
      (emit clear)
      (let ((prefix (aref indices 0)))
        (loop for i from 1 below (length indices)
              for byte = (aref indices i)
              for key = (logior (ash prefix 8) byte)
              for code = (gethash key table)
              do (if code
                     (setf prefix code)
                     (progn
                       (emit prefix)
                       (if (< next 4096)
                           (progn (setf (gethash key table) next)
                                  (when (= next (ash 1 width)) (incf width))
                                  (incf next))
                           (progn (emit clear) (clrhash table) (setf next 258 width 9)))
                       (setf prefix byte))))
        (emit prefix))
      (emit end)
      (when (plusp nbits) (vector-push-extend (logand bits 255) out)))
    out))

(defun write-gif (path w h palette frames delay)
  (with-open-file (out path :direction :output :element-type '(unsigned-byte 8) :if-exists :supersede)
    (flet ((bytes (&rest list) (dolist (b list) (write-byte b out)))
           (u16 (n) (write-byte (ldb (byte 8 0) n) out) (write-byte (ldb (byte 8 8) n) out)))
      (map nil (lambda (c) (write-byte (char-code c) out)) "GIF89a")
      (u16 w) (u16 h) (bytes #xf7 0 0)            ; global 256-colour table
      (dotimes (i 256)
        (destructuring-bind (r g b) (if (< i (length palette)) (aref palette i) '(0 0 0))
          (bytes r g b)))
      ;; Loop forever.
      (bytes #x21 #xff 11) (map nil (lambda (c) (write-byte (char-code c) out)) "NETSCAPE2.0")
      (bytes 3 1 0 0 0)
      (dolist (indices frames)
        (bytes #x21 #xf9 4 0) (u16 delay) (bytes 0 0)
        (bytes #x2c) (u16 0) (u16 0) (u16 w) (u16 h) (bytes 0)
        (bytes 8)
        (let ((data (lzw indices)))
          (loop for start from 0 below (length data) by 255
                for size = (min 255 (- (length data) start))
                do (write-byte size out)
                   (write-sequence data out :start start :end (+ start size))))
        (bytes 0))
      (bytes #x3b))))

(defun main (directory loop-frames fps output)
  (let* ((paths (sort (mapcar #'namestring (directory (merge-pathnames "title-*.ppm" directory))) #'string<))
         (frames (mapcar (lambda (path) (multiple-value-bind (w h data) (read-ppm path)
                                          (multiple-value-list (halve w h data))))
                         paths))
         (w (first (first frames))) (h (second (first frames)))
         (pixels (map 'vector #'third frames))
         (overlap (- (length pixels) loop-frames))
         ;; Cross-fade the frames past the loop's end into its opening frames.
         (looped (loop for k below loop-frames
                       collect (if (< k overlap)
                                   (blend (aref pixels k) (aref pixels (+ k loop-frames))
                                          (- 1.0 (/ (+ k 0.5) overlap)))
                                   (aref pixels k))))
         (palette (median-cut looped 256))
         (table (nearest-table palette)))
    (assert (plusp overlap) () "Capture at least one frame past the loop.")
    (write-gif output w h palette (mapcar (lambda (data) (index-frame w h data table)) looped)
               (round 100 fps))
    (format t "~A: ~Dx~D, ~D frames, ~D colours~%" output w h loop-frames (length palette))))

(let ((args (rest sb-ext:*posix-argv*)))
  (main (pathname (concatenate 'string (string-right-trim "/" (first args)) "/"))
        (parse-integer (second args))
        (let ((*read-default-float-format* 'double-float)) (read-from-string (third args)))
        (fourth args)))
