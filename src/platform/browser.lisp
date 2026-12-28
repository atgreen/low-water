;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

;;; The platform in a web page, for EGCL on WebAssembly. Lisp runs in a
;;; worker and never returns to its event loop, so the page (web/game.mjs)
;;; draws. The LW-GL functions append commands and their data to one
;;; single-float vector, which LW-PRESENT sends. Input, the window's size and
;;; the sound queue are in shared memory.
(in-package #:low-water)

;;; ---------------------------------------------------------------- worker

(defparameter +worker-source+
  "globalThis.lowWater = ((signatures, tracks) => {
  const state = new Int32Array(new SharedArrayBuffer(4 * 16));
  const sound = new Float32Array(new SharedArrayBuffer(4 * (1 << 16)));
  // Room for one piece of music at a time, as 16-bit samples.
  const music = new Int16Array(new SharedArrayBuffer(12 << 20));
  const [HELD, PRESSED, DX, DY, WIDTH, HEIGHT, DONE, HEARD, MIXED, READY, TRACK, SAMPLES] =
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
  let sent = 0;
  postMessage({ game: { state, sound, music, tracks: tracks.split(' '), signatures: JSON.parse(signatures) } });
  // The page answers when it has a context, or has none.
  Atomics.wait(state, READY, 0);
  return {
    ready: () => Atomics.load(state, READY),
    poll: () => [Atomics.load(state, HELD) | Atomics.exchange(state, PRESSED, 0),
      Atomics.exchange(state, DX, 0), Atomics.exchange(state, DY, 0),
      state[WIDTH], state[HEIGHT], Atomics.load(state, TRACK), state[SAMPLES]].join(' '),
    music: () => music.subarray(0, state[SAMPLES]),
    taken: () => { Atomics.store(state, TRACK, 0); },
    commands: (data) => postMessage({ commands: data }, [data.buffer]),
    // Let one frame wait while the page draws another.
    present: () => {
      postMessage({ present: ++sent });
      for (;;) {
        const done = Atomics.load(state, DONE);
        if (sent - done <= 1) return;
        Atomics.wait(state, DONE, done);
      }
    },
    capture: (wanted) => postMessage({ capture: wanted }),
    queued: () => (Atomics.load(state, MIXED) - Atomics.load(state, HEARD)) | 0,
    push: (samples) => {
      const at = Atomics.load(state, MIXED);
      const start = at & (sound.length - 1);
      const first = Math.min(samples.length, sound.length - start);
      sound.set(samples.subarray(0, first), start);
      sound.set(samples.subarray(first), 0);
      Atomics.store(state, MIXED, (at + samples.length) | 0);
    },
  };
})")

(defvar *page* nil "The worker's half, a JavaScript object.")
(defvar *page-methods* (make-hash-table :test 'equal))

(defun page (name &rest arguments)
  ;; Hold each method, since a lookup is another trip to JavaScript.
  (apply #'egcl-js:js-call
         (or (gethash name *page-methods*)
             (setf (gethash name *page-methods*) (egcl-js:js-ref *page* name)))
         arguments))

;;; -------------------------------------------------------------- commands

(defconstant +stream-floats+ (ash 1 18))
(declaim (type (simple-array single-float (*)) *stream*) (type fixnum *stream-end*))
(defvar *stream* (make-array 0 :element-type 'single-float))
(defvar *stream-end* 0)
(eval-when (:compile-toplevel :load-toplevel :execute)
  (defvar *gl-signatures* nil "(number method result-kind argument-kinds), newest first."))
(defvar *gl-names* 0 "The last object name given out.")

(defun send-commands ()
  (when (plusp *stream-end*)
    (let ((data (egcl-js:js-typed-array *stream* 0 *stream-end*)))
      (page "commands" data)
      (egcl-js:js-release data))
    (setf *stream-end* 0)))

(defun reserve-commands (count)
  "Make room for one whole command."
  (declare (type fixnum count))
  (when (> (+ *stream-end* count) (length *stream*))
    (send-commands)
    (assert (<= count (length *stream*)))))

(declaim (inline command-float))
(defun command-float (value)
  (declare (type single-float value) (optimize speed (safety 0)))
  (setf (aref *stream* *stream-end*) value)
  (incf *stream-end*))

(defun command-vector (vector count)
  (declare (type fixnum count))
  (assert (<= 0 count (length vector)))
  (command-float (float count 1f0))
  (if (typep vector '(simple-array single-float (*)))
      (replace *stream* (the (simple-array single-float (*)) vector) :start1 *stream-end* :end2 count)
      (dotimes (i count)
        (setf (aref *stream* (+ *stream-end* i)) (float (aref vector i) 1f0))))
  (incf *stream-end* count))

(defun command-string (string)
  (command-vector (map 'vector #'char-code string) (length string)))

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun note-gl (method result arguments)
    "The number of METHOD, which the page learns from *GL-SIGNATURES*."
    (or (first (find method *gl-signatures* :key #'second :test #'string=))
        (let ((number (length *gl-signatures*)))
          (push (list number method result arguments) *gl-signatures*)
          number))))

;;; Argument kinds: i a number or enumerated constant, f a float, b a
;;; boolean, s a string, d floats and n integers (a vector, then how many of
;;; its elements), and the kinds of object, B T P S F R V U. RESULT is the
;;; kind of object that the method makes. Lisp chooses the object's name.
(defmacro define-gl (name method result &rest arguments)
  (let ((vars nil) (forms nil) (sizes nil) (number (gensym)))
    (dolist (kind arguments)
      (let ((v (gensym)))
        (push v vars)
        (ecase kind
          ((#\d #\n)
           (let ((n (gensym)))
             (push n vars) (push n sizes)
             (push `(command-vector ,v ,n) forms)))
          (#\s (push `(length ,v) sizes) (push `(command-string ,v) forms))
          (#\f (push `(command-float (float ,v 1f0)) forms))
          (#\b (push `(command-float (if ,v 1f0 0f0)) forms))
          ((#\i #\B #\T #\P #\S #\F #\R #\V #\U)
           (push `(command-float (float (the fixnum (gl-enum ,v)) 1f0)) forms)))))
    `(let ((,number (float (note-gl ,method ,(if result (string result) "") ,(coerce arguments 'string)) 1f0)))
       (declare (type single-float ,number))
       (defun ,name ,(reverse vars)
         (reserve-commands (+ ,(+ 2 (length arguments)) ,@sizes))
         (command-float ,number)
         ,@(when result `((command-float (float (the fixnum (incf *gl-names*)) 1f0))))
         ,@(reverse forms)
         ,(if result '*gl-names* nil)))))

(define-gl lw-gl:create-shader "createShader" #\S #\i)
(define-gl lw-gl:delete-shader "deleteShader" nil #\S)
(define-gl lw-gl:compile-shader "compileShader" nil #\S)
(define-gl gl-shader-source "shaderSource" nil #\S #\s)
(define-gl lw-gl:create-program "createProgram" #\P)
(define-gl lw-gl:attach-shader "attachShader" nil #\P #\S)
(define-gl lw-gl:delete-program "deleteProgram" nil #\P)
(define-gl lw-gl:link-program "linkProgram" nil #\P)
(define-gl lw-gl:use-program "useProgram" nil #\P)
(define-gl lw-gl:get-uniform-location "getUniformLocation" #\U #\P #\s)
(define-gl lw-gl:uniformi "uniform1i" nil #\U #\i)
(define-gl gl-uniform-1f "uniform1f" nil #\U #\f)
(define-gl gl-uniform-2f "uniform2f" nil #\U #\f #\f)
(define-gl gl-uniform-1iv "uniform1iv" nil #\U #\n)
(define-gl gl-uniform-3fv "uniform3fv" nil #\U #\d)
(define-gl gl-uniform-4fv "uniform4fv" nil #\U #\d)
(define-gl lw-gl:active-texture "activeTexture" nil #\i)
(define-gl lw-gl:gen-texture "createTexture" #\T)
(define-gl gl-delete-texture "deleteTexture" nil #\T)
(define-gl lw-gl:bind-texture "bindTexture" nil #\i #\T)
(define-gl lw-gl:tex-parameter "texParameteri" nil #\i #\i #\i)
(define-gl gl-tex-image-2d "texImage2D" nil #\i #\i #\i #\i #\i #\i #\i #\i #\T)
(define-gl lw-gl:gen-framebuffer "createFramebuffer" #\F)
(define-gl gl-delete-framebuffer "deleteFramebuffer" nil #\F)
(define-gl lw-gl:bind-framebuffer "bindFramebuffer" nil #\i #\F)
(define-gl lw-gl:framebuffer-texture-2d "framebufferTexture2D" nil #\i #\i #\i #\T #\i)
(define-gl lw-gl:gen-renderbuffer "createRenderbuffer" #\R)
(define-gl gl-delete-renderbuffer "deleteRenderbuffer" nil #\R)
(define-gl lw-gl:bind-renderbuffer "bindRenderbuffer" nil #\i #\R)
(define-gl lw-gl:renderbuffer-storage "renderbufferStorage" nil #\i #\i #\i #\i)
(define-gl lw-gl:framebuffer-renderbuffer "framebufferRenderbuffer" nil #\i #\i #\i #\R)
(define-gl lw-gl:gen-buffer "createBuffer" #\B)
(define-gl gl-delete-buffer "deleteBuffer" nil #\B)
(define-gl lw-gl:bind-buffer "bindBuffer" nil #\i #\B)
(define-gl gl-buffer-data "bufferData" nil #\i #\d #\i)
(define-gl lw-gl:gen-vertex-array "createVertexArray" #\V)
(define-gl gl-delete-vertex-array "deleteVertexArray" nil #\V)
(define-gl lw-gl:bind-vertex-array "bindVertexArray" nil #\V)
(define-gl lw-gl:vertex-attrib-pointer "vertexAttribPointer" nil #\i #\i #\i #\b #\i #\i)
(define-gl lw-gl:vertex-attrib-divisor "vertexAttribDivisor" nil #\i #\i)
(define-gl lw-gl:enable-vertex-attrib-array "enableVertexAttribArray" nil #\i)
(define-gl lw-gl:viewport "viewport" nil #\i #\i #\i #\i)
(define-gl lw-gl:clear-color "clearColor" nil #\f #\f #\f #\f)
(define-gl gl-clear "clear" nil #\i)
(define-gl lw-gl:enable "enable" nil #\i)
(define-gl lw-gl:disable "disable" nil #\i)
(define-gl lw-gl:cull-face "cullFace" nil #\i)
(define-gl lw-gl:front-face "frontFace" nil #\i)
(define-gl lw-gl:blend-func "blendFunc" nil #\i #\i)
(define-gl lw-gl:depth-mask "depthMask" nil #\b)
(define-gl lw-gl:draw-arrays "drawArrays" nil #\i #\i #\i)
(define-gl lw-gl:draw-arrays-instanced "drawArraysInstanced" nil #\i #\i #\i #\i)
(define-gl lw-gl:finish "finish" nil)

(defun lw-gl:shader-source (shader source)
  ;; WebGL 2 has the shading language of OpenGL ES 3.
  (let ((body (position #\Newline source)))
    (gl-shader-source shader (format nil "#version 300 es~%precision highp float;~%precision highp int;~A"
                                     (subseq source body)))))
(defun lw-gl:uniformf (location x &optional y)
  (if y (gl-uniform-2f location x y) (gl-uniform-1f location x)))
(defun lw-gl:uniform-1iv (location count data) (gl-uniform-1iv location data count))
(defun lw-gl:uniform-3fv (location count data) (gl-uniform-3fv location data (* 3 count)))
(defun lw-gl:uniform-4fv (location count data) (gl-uniform-4fv location data (* 4 count)))
(defun lw-gl:tex-image-2d (target level internal w h border format type data)
  (declare (ignore data))
  (gl-tex-image-2d target level internal w h border format type 0))
(defun lw-gl:buffer-data (target bytes data usage)
  (gl-buffer-data target data (truncate bytes 4) usage))
(defun lw-gl:clear (&rest flags)
  (gl-clear (reduce #'logior flags :key #'gl-enum)))
(defun lw-gl:delete-textures (names) (mapc #'gl-delete-texture names))
(defun lw-gl:delete-framebuffers (names) (mapc #'gl-delete-framebuffer names))
(defun lw-gl:delete-renderbuffers (names) (mapc #'gl-delete-renderbuffer names))
(defun lw-gl:delete-buffers (names) (mapc #'gl-delete-buffer names))
(defun lw-gl:delete-vertex-arrays (names) (mapc #'gl-delete-vertex-array names))

;;; Answers would need a trip to the page. It checks shaders, framebuffers
;;; and errors itself, and stops the game if one is bad.
(defun lw-gl:get-error () 0)
(defun lw-gl:get-shader (shader property) (declare (ignore shader property)) t)
(defun lw-gl:get-program (program property) (declare (ignore program property)) t)
(defun lw-gl:get-shader-info-log (shader) (declare (ignore shader)) "")
(defun lw-gl:get-program-info-log (program) (declare (ignore program)) "")
(defun lw-gl:check-framebuffer-status (target) (declare (ignore target)) :framebuffer-complete)

;;; --------------------------------------------------------- window and input

(defparameter *tracks*
  ;; In the order that a player can need them.
  '("title" "mission-exploration" "mission-tension" "mission-combat" "victory" "defeat"
    "tidal-exploration" "tidal-tension" "tidal-combat" "storm-exploration" "storm-tension" "storm-combat"
    "core-exploration" "core-tension" "core-combat" "core-boss" "credits")
  "The score's files, which the page fetches and decodes one at a time.")
(defvar *track* 0 "One more than the index of the track that waits in shared memory, or 0.")
(defvar *track-samples* 0)
(defvar *stems* nil "(name . samples) of the stems of sets that are not complete.")

(defun fade-music-in (mixer source)
  "SOURCE was silent until now. Do not start it with a jump."
  (when (eq (mixer-main mixer) source)
    (setf (mixer-main-pos mixer) 0 (mixer-main-gain mixer) 0f0
          (mixer-main-step mixer) (/ 1f0 (* 1.5f0 +sample-rate+)))))

(defun complete-music-set (mixer set)
  "Give SET its stems when all of them are here, so that they start together."
  (flet ((stem (layer)
           (let ((name (format nil "~A-~A" (music-set-prefix set) layer)))
             (cdr (assoc name *stems* :test #'string=)))))
    (let ((stems (list (stem "exploration") (stem "tension") (stem "combat")))
          (boss (stem "boss")))
      (when (and (every #'identity stems) (or boss (null (music-set-boss-sector set))))
        (setf (music-set-boss set) boss (music-set-stems set) (coerce stems 'simple-vector)
              *stems* (remove-if (lambda (entry) (or (member (cdr entry) stems) (eq (cdr entry) boss))) *stems*))
        (when (eq set (mixer-set mixer)) (fade-music-in mixer :mission))))))

(defun receive-music (mixer)
  "Take the track that the page has decoded, if there is one."
  (when (plusp *track*)
    (let* ((name (nth (1- *track*) *tracks*))
           (samples (make-array *track-samples* :element-type '(signed-byte 16)))
           (shared (page "music"))
           (set (find-if (lambda (set) (eql 0 (search (music-set-prefix set) name))) *music-sets*)))
      (egcl-js:js-replace samples shared)
      (egcl-js:js-release shared)
      (page "taken")
      (setf *track* 0)
      (cond ((null set)
             (cond ((string= name "title") (setf *title-cue* samples) (fade-music-in mixer :title))
                   ((string= name "victory") (setf *victory-cue* samples))
                   ((string= name "defeat") (setf *defeat-cue* samples))
                   (t (setf *credits-cue* samples))))
            ;; The mixer counts on the length.
            ((/= (length samples) (* 2 (music-set-frames set)))
             (warn "~A has ~D samples, not ~D" name (length samples) (* 2 (music-set-frames set))))
            (t (push (cons name samples) *stems*)
               (complete-music-set mixer set))))))

(defun open-platform () nil)
(defmacro with-driver-float-traps (&body body) `(progn ,@body))
(defun transfer-floats (count)
  (make-array count :element-type 'single-float :initial-element 0f0))

(defun signatures-json ()
  (format nil "[~{~A~^,~}]"
          (loop for (nil method result arguments) in (reverse *gl-signatures*)
                collect (format nil "[\"~A\",\"~A\",\"~A\"]" method result arguments))))

(defun lw-ticks-ns ()
  (* (get-internal-real-time) #.(floor 1000000000 internal-time-units-per-second)))
(defun lw-delay-ns (delay) (declare (ignore delay)) nil) ; LW-PRESENT paces frames.
