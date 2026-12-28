;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(in-package #:low-water)

;;;; The platform in Common Lisp: an SDL3 window, input and audio stream, and
;;;; the OpenGL 3.3 renderer (instanced boxes, ellipsoids and Gerstner water,
;;;; HDR bloom, tone mapping and FXAA, and the HUD), behind the lw- functions
;;;; the game calls.

;;; ----------------------------------------------------------- library

#-egcl
(defun open-platform ()
  "Load SDL3; OpenGL itself is reached through SDL once a context exists."
  ;; On Windows, prefer the SDL3.dll shipped beside the executable.
  (cffi:load-foreign-library
   #+windows (let ((local (merge-pathnames "SDL3.dll" #+sbcl sb-ext:*runtime-pathname*
                                                      #-sbcl (uiop:argv0))))
               (if (probe-file local) (namestring local) "SDL3.dll"))
   #+darwin "libSDL3.0.dylib"
   #-(or windows darwin) "libSDL3.so.0"))

;;; ------------------------------------------------------------- state

(defvar *window* (lw-memory:null-pointer))
(defvar *gl-context* (lw-memory:null-pointer))
(defvar *audio-stream* (lw-memory:null-pointer))
(defvar *scratch* (lw-memory:null-pointer) "Foreign scratch memory for out-parameters and events.")
(declaim (type fixnum *window-width* *window-height* *fbo-width* *fbo-height*)
         (type single-float *mouse-x* *mouse-y* *render-scale*))
(defvar *window-width* 0)
(defvar *window-height* 0)
(defvar *smoke-mode* nil)
(defvar *mouse-x* 0f0)
(defvar *mouse-y* 0f0)
(defvar *window-events* 0)
(defvar *render-scale* 1f0)
(defvar *fbo-width* 0)
(defvar *fbo-height* 0)
(defvar *last-scene-ok* t)

(defun null-sap-p (pointer) (lw-memory:null-pointer-p pointer))

;;; SBCL uses static vectors. EGCL transfers ordinary vectors to foreign
;;; memory at the point of use. Neither saves process addresses in the image.

(declaim (inline transfer-floats pointer))
#-egcl
(defun transfer-floats (count)
  (static-vectors:make-static-vector count :element-type 'single-float :initial-element 0f0))

(defun pointer (vector)
  "Pass data to the backend. EGCL copies the active elements at the call."
  #+egcl vector
  #-egcl
  (static-vectors:static-vector-pointer vector))

;;; ---------------------------------------------------------- batches

(defconstant +instance-floats+ 10 "center xyz, size whd, yaw, material, glow, roll")

(defstruct (batch (:constructor make-batch (capacity)))
  "Instances in a transfer vector, allocated by ALLOCATE-BUFFERS when the platform opens."
  (data (make-array 0 :element-type 'single-float) :type (simple-array single-float (*)))
  (count 0 :type fixnum)
  (capacity 0 :type fixnum))

(defvar *opaque* (make-batch 8192))
(defvar *translucent* (make-batch 2048))
(defvar *additive* (make-batch 4096))
(defvar *weapon* (make-batch 512))
(defvar *rounded* (make-batch 2048))
(defvar *surfaces* (make-batch 32))
(declaim (type batch *opaque* *translucent* *additive* *weapon* *rounded* *surfaces*))
(defvar *weapon-mode* nil)
(defvar *hostile* nil
  "True while drawing a live machine: its solid parts get a warm rim and edge
outline so it reads against dark rooms. The shader sees it as material + 64.")

;;; Frame state read by LW-END-SCENE.
(declaim (type (simple-array single-float (3)) *cam* *cam-right* *cam-up* *cam-look* *fog* *sky* *ground*)
         (type (simple-array single-float (64)) *lights-pos*)
         (type (simple-array single-float (48)) *lights-color*)
         (type (simple-array single-float (4)) *breaker-state*)
         (type fixnum *light-count* *scene-theme*)
         (type single-float *cam-focal* *cam-aspect* *frame-time* *frame-flash* *scene-water* *scene-torch*))
(defvar *cam* (make-array 3 :element-type 'single-float :initial-element 0f0))
(defvar *cam-right* (make-array 3 :element-type 'single-float :initial-element 0f0))
(defvar *cam-up* (make-array 3 :element-type 'single-float :initial-element 0f0))
(defvar *cam-look* (make-array 3 :element-type 'single-float :initial-element 0f0))
(defvar *fog* (make-array 3 :element-type 'single-float :initial-element 0f0))
(defvar *sky* (make-array 3 :element-type 'single-float :initial-element 0f0))
(defvar *ground* (make-array 3 :element-type 'single-float :initial-element 0f0))
(defvar *cam-focal* 1f0)
(defvar *cam-aspect* 1f0)
(defvar *scene-theme* 0)
(defvar *frame-time* 0f0)
(defvar *frame-flash* 0f0)
(defvar *scene-water* 0f0)
(defvar *scene-torch* 0f0)
(defvar *lights-pos* (make-array 64 :element-type 'single-float :initial-element 0f0))
(defvar *lights-color* (make-array 48 :element-type 'single-float :initial-element 0f0))
(defvar *light-count* 0)
(defvar *breaker-state* (make-array 4 :element-type 'single-float :initial-element 0f0))

(defconstant +hud-floats+ 6 "x y r g b a")
(defconstant +hud-capacity+ 16384)
(declaim (type (simple-array single-float (*)) *hud-vertices*) (type fixnum *hud-count*))
(defvar *hud-vertices* (make-array 0 :element-type 'single-float) "Vertex data from ALLOCATE-BUFFERS.")
(defvar *hud-count* 0)

(declaim (inline batch-add))
(defun batch-add (batch x y z w h d yaw material glow &optional (roll 0f0))
  (declare (type batch batch) (type single-float x y z w h d yaw material glow roll)
           (optimize speed (safety 0)))
  (let ((n (batch-count batch)))
    (when (< n (batch-capacity batch))
      (let ((data (batch-data batch)) (i (* n +instance-floats+)))
        (macrolet ((put (offset value) `(setf (aref data (+ i ,offset)) ,value)))
          (put 0 x) (put 1 y) (put 2 z) (put 3 w) (put 4 h) (put 5 d) (put 6 yaw) (put 7 material) (put 8 glow)
          (put 9 roll))
        (setf (batch-count batch) (1+ n))))))

;;; ------------------------------------------------------------- GL objects

(defvar *programs* nil)
(defvar *scene-program* 0)
(defvar *bright-program* 0)
(defvar *blur-program* 0)
(defvar *composite-program* 0)
(defvar *fxaa-program* 0)
(defvar *hud-program* 0)
(defvar *cube-vao* 0)
(defvar *instance-vbo* 0)
(defvar *empty-vao* 0)
(defvar *hud-vao* 0)
(defvar *hud-vbo* 0)
(defvar *scene-fbo* 0)
(defvar *scene-color* 0)
(defvar *scene-depth* 0)
(defvar *bloom-fbo* (make-array 4 :initial-element 0))
(defvar *bloom-tex* (make-array 4 :initial-element 0))
(defvar *ldr-fbo* 0)
(defvar *ldr-tex* 0)
(defvar *uniforms* (make-hash-table :test 'equal) "(program . name) -> location")

;;; Both GL backends find entry points through SDL once a context exists.

(defmacro with-out-int ((var) &body body)
  "Run BODY with VAR naming a foreign int out-parameter; returns its value."
  `(let ((,var *scratch*))
     (setf (lw-memory:mem-ref ,var :int32 0) 0)
     ,@body
     (lw-memory:mem-ref ,var :int32 0)))

#-egcl
(defun gl-enum (keyword) (cffi:foreign-enum-value '%gl:enum keyword))

(defun gl-error-free-p ()
  (zerop (gl-enum (lw-gl:get-error))))

(defun uniform (program name)
  (or (gethash (cons program name) *uniforms*)
      (setf (gethash (cons program name) *uniforms*) (lw-gl:get-uniform-location program name))))

(defun compile-shader (stage source)
  (let ((shader (lw-gl:create-shader stage)))
    (lw-gl:shader-source shader source)
    (lw-gl:compile-shader shader)
    (if (lw-gl:get-shader shader :compile-status)
        shader
        (progn (format *error-output* "Low Water shader: ~A~%" (lw-gl:get-shader-info-log shader))
               (lw-gl:delete-shader shader)
               0))))

(defun link-program (vertex-source fragment-source)
  (let ((vertex (compile-shader :vertex-shader vertex-source))
        (fragment (compile-shader :fragment-shader fragment-source)))
    (if (or (zerop vertex) (zerop fragment))
        (progn (lw-gl:delete-shader vertex) (lw-gl:delete-shader fragment) 0)
        (let ((program (lw-gl:create-program)))
          (lw-gl:attach-shader program vertex)
          (lw-gl:attach-shader program fragment)
          (lw-gl:link-program program)
          (lw-gl:delete-shader vertex)
          (lw-gl:delete-shader fragment)
          (if (lw-gl:get-program program :link-status)
              program
              (progn (format *error-output* "Low Water renderer: ~A~%" (lw-gl:get-program-info-log program))
                     (lw-gl:delete-program program)
                     0))))))

(defun make-texture (w h internal format type)
  (let ((texture (lw-gl:gen-texture)))
    (lw-gl:bind-texture :texture-2d texture)
    (lw-gl:tex-image-2d :texture-2d 0 internal w h 0 format type (lw-memory:null-pointer))
    (lw-gl:tex-parameter :texture-2d :texture-min-filter :linear)
    (lw-gl:tex-parameter :texture-2d :texture-mag-filter :linear)
    (lw-gl:tex-parameter :texture-2d :texture-wrap-s :clamp-to-edge)
    (lw-gl:tex-parameter :texture-2d :texture-wrap-t :clamp-to-edge)
    texture))

(defun make-fbo (color-texture depth-buffer)
  (let ((fbo (lw-gl:gen-framebuffer)))
    (lw-gl:bind-framebuffer :framebuffer fbo)
    (lw-gl:framebuffer-texture-2d :framebuffer :color-attachment0 :texture-2d color-texture 0)
    (when (plusp depth-buffer)
      (lw-gl:framebuffer-renderbuffer :framebuffer :depth-attachment :renderbuffer depth-buffer))
    fbo))

(defun release-targets ()
  (when (plusp *scene-fbo*)
    (lw-gl:delete-framebuffers (list* *scene-fbo* *ldr-fbo* (coerce *bloom-fbo* 'list)))
    (lw-gl:delete-textures (list* *scene-color* *ldr-tex* (coerce *bloom-tex* 'list)))
    (lw-gl:delete-renderbuffers (list *scene-depth*))
    (setf *scene-fbo* 0)))

(defun ensure-targets ()
  (let ((w (max 8 (truncate (* *window-width* *render-scale*))))
        (h (max 8 (truncate (* *window-height* *render-scale*)))))
    (when (and (plusp *scene-fbo*) (= w *fbo-width*) (= h *fbo-height*))
      (return-from ensure-targets t))
    (release-targets)
    (setf *fbo-width* w *fbo-height* h
          *scene-color* (make-texture w h :rgba16f :rgba :float)
          *scene-depth* (lw-gl:gen-renderbuffer))
    (lw-gl:bind-renderbuffer :renderbuffer *scene-depth*)
    (lw-gl:renderbuffer-storage :renderbuffer :depth-component24 w h)
    (setf *scene-fbo* (make-fbo *scene-color* *scene-depth*))
    (dotimes (i 4)
      (let* ((divisor (if (< i 2) 4 16))
             (bw (max 1 (floor w divisor))) (bh (max 1 (floor h divisor))))
        (setf (aref *bloom-tex* i) (make-texture bw bh :rgba16f :rgba :float)
              (aref *bloom-fbo* i) (make-fbo (aref *bloom-tex* i) 0))))
    (setf *ldr-tex* (make-texture w h :rgba8 :rgba :unsigned-byte)
          *ldr-fbo* (make-fbo *ldr-tex* 0))
    (let ((status (gl-enum (lw-gl:check-framebuffer-status :framebuffer))))
      (lw-gl:bind-framebuffer :framebuffer 0)
      (if (= status (gl-enum :framebuffer-complete))
          t
          (progn (format *error-output* "Low Water: framebuffer incomplete (#x~X)~%" status) nil)))))

(defmacro with-transfer-vector ((name count &key element-type) &body body)
  #+egcl `(let ((,name (make-array ,count :element-type ,element-type))) ,@body)
  #-egcl `(static-vectors:with-static-vector (,name ,count :element-type ,element-type) ,@body))

(defun setup-renderer ()
  (clrhash *uniforms*)
  #-egcl (setf %gl:*gl-get-proc-address* #'sdl-gl-get-proc-address)
  (setf *scene-program* (link-program +scene-vertex-source+ +scene-fragment-source+)
        *bright-program* (link-program +fullscreen-vertex-source+ +bright-fragment-source+)
        *blur-program* (link-program +fullscreen-vertex-source+ +blur-fragment-source+)
        *composite-program* (link-program +fullscreen-vertex-source+ +composite-fragment-source+)
        *fxaa-program* (link-program +fullscreen-vertex-source+ +fxaa-fragment-source+)
        *hud-program* (link-program +hud-vertex-source+ +hud-fragment-source+))
  (when (some #'zerop (list *scene-program* *bright-program* *blur-program* *composite-program*
                            *fxaa-program* *hud-program*))
    (return-from setup-renderer nil))
  (lw-gl:use-program *scene-program*)
  (with-transfer-vector (albedos 123 :element-type 'single-float)
    (replace albedos +material-albedos+)
    (lw-gl:uniform-3fv (uniform *scene-program* "albedos") 41 (pointer albedos)))
  (with-transfer-vector (kinds 41 :element-type '(signed-byte 32))
    (replace kinds +material-kinds+)
    (lw-gl:uniform-1iv (uniform *scene-program* "kinds") 41 (pointer kinds)))
  (setf *cube-vao* (lw-gl:gen-vertex-array))
  (lw-gl:bind-vertex-array *cube-vao*)
  (setf *instance-vbo* (lw-gl:gen-buffer))
  (lw-gl:bind-buffer :array-buffer *instance-vbo*)
  (let ((stride (* 4 +instance-floats+)))
    (lw-gl:vertex-attrib-pointer 0 3 :float nil stride 0)
    (lw-gl:vertex-attrib-pointer 1 3 :float nil stride 12)
    (lw-gl:vertex-attrib-pointer 2 3 :float nil stride 24)
    (lw-gl:vertex-attrib-pointer 3 1 :float nil stride 36))
  (dotimes (i 4)
    (lw-gl:enable-vertex-attrib-array i)
    (lw-gl:vertex-attrib-divisor i 1))
  (setf *empty-vao* (lw-gl:gen-vertex-array)
        *hud-vao* (lw-gl:gen-vertex-array))
  (lw-gl:bind-vertex-array *hud-vao*)
  (setf *hud-vbo* (lw-gl:gen-buffer))
  (lw-gl:bind-buffer :array-buffer *hud-vbo*)
  (lw-gl:vertex-attrib-pointer 0 2 :float nil 24 0)
  (lw-gl:vertex-attrib-pointer 1 4 :float nil 24 8)
  (lw-gl:enable-vertex-attrib-array 0)
  (lw-gl:enable-vertex-attrib-array 1)
  (lw-gl:bind-vertex-array 0)
  (gl-error-free-p))

;;; ----------------------------------------------------- window and input

(defun allocate-buffers ()
  "Foreign memory and transfer vectors are made at run time, so a saved executable
never holds pointers from the build."
  (setf *scratch* #+egcl (egcl-ffi:foreign-alloc 4096) #-egcl (cffi:foreign-alloc :uint8 :count 4096)
        *hud-vertices* (transfer-floats (* +hud-capacity+ +hud-floats+))
        *cam* (transfer-floats 3) *cam-right* (transfer-floats 3) *cam-up* (transfer-floats 3)
        *cam-look* (transfer-floats 3) *fog* (transfer-floats 3) *sky* (transfer-floats 3)
        *ground* (transfer-floats 3) *lights-pos* (transfer-floats 64)
        *lights-color* (transfer-floats 48) *breaker-state* (transfer-floats 4))
  (dolist (batch (list *opaque* *translucent* *additive* *weapon* *rounded* *surfaces*))
    (setf (batch-data batch) (transfer-floats (* (batch-capacity batch) +instance-floats+)))))

#-egcl-js
(progn
(defun lw-close ()
  (unless (null-sap-p *audio-stream*) (sdl-destroy-audio-stream *audio-stream*))
  (unless (null-sap-p *gl-context*)
    (release-targets)
    (lw-gl:delete-buffers (list *instance-vbo* *hud-vbo*))
    (lw-gl:delete-vertex-arrays (list *cube-vao* *empty-vao* *hud-vao*))
    (dolist (program (list *scene-program* *bright-program* *blur-program* *composite-program*
                           *fxaa-program* *hud-program*))
      (lw-gl:delete-program program))
    (sdl-gl-destroy-context *gl-context*))
  (unless (null-sap-p *window*) (sdl-destroy-window *window*))
  (setf *audio-stream* (lw-memory:null-pointer) *gl-context* (lw-memory:null-pointer) *window* (lw-memory:null-pointer))
  (sdl-quit)
  #+egcl
  (unless (null-sap-p *scratch*)
    (egcl-ffi:foreign-free *scratch*)
    (setf *scratch* (egcl-ffi:null-pointer))))

(defun lw-open (smoke requested-interval)
  "Open the window, GL context and audio stream. Returns 1 with software pacing,
2 with a swap interval, or 0 on failure."
  (setf *smoke-mode* (plusp smoke))
  (when (null-sap-p *scratch*)
    (allocate-buffers))
  (flet ((fail ()
           (format *error-output* "Low Water platform initialization failed: ~A~%" (sdl-get-error))
           (lw-close)
           (return-from lw-open 0)))
    (unless (sdl-init +sdl-init-video+) (fail))
    (sdl-gl-set-attribute +sdl-gl-context-major-version+ 3)
    (sdl-gl-set-attribute +sdl-gl-context-minor-version+ 3)
    (sdl-gl-set-attribute +sdl-gl-context-profile-mask+ +sdl-gl-context-profile-core+)
    (sdl-gl-set-attribute +sdl-gl-depth-size+ 24)
    (sdl-gl-set-attribute +sdl-gl-doublebuffer+ 1)
    (setf *window* (sdl-create-window "Low Water" (if *smoke-mode* 960 1280) (if *smoke-mode* 540 720)
                                      (logior +sdl-window-opengl+ +sdl-window-resizable+)))
    (when (null-sap-p *window*) (fail))
    (setf *gl-context* (sdl-gl-create-context *window*))
    (when (null-sap-p *gl-context*) (fail))
    (unless (setup-renderer)
      (format *error-output* "Low Water: OpenGL renderer initialization failed~%")
      (fail))
    (let* ((interval (if (sdl-gl-set-swap-interval requested-interval) requested-interval 0))
           (observed (with-out-int (p) (unless (sdl-gl-get-swap-interval p)
                                         (setf (lw-memory:mem-ref p :int32 0) interval)))))
      (when (/= observed requested-interval)
        (format *error-output* "Low Water: requested swap interval ~D, active interval ~D~%"
                requested-interval observed))
      (when (sdl-init-subsystem +sdl-init-audio+)
        (let ((spec (lw-memory:inc-pointer *scratch* 32)))
          (setf (lw-memory:mem-ref spec :uint32 0) +sdl-audio-f32+
                (lw-memory:mem-ref spec :int32 4) 2
                (lw-memory:mem-ref spec :int32 8) 48000)
          (setf *audio-stream* (sdl-open-audio-device-stream +sdl-audio-device-default-playback+ spec
                                                             (lw-memory:null-pointer) (lw-memory:null-pointer)))))
      (when (null-sap-p *audio-stream*)
        (format *error-output* "Low Water audio unavailable: ~A~%" (sdl-get-error))
        (when *smoke-mode* (fail)))
      (if (zerop observed) 1 2))))

(defun lw-capture-mouse (capture)
  (if (or *smoke-mode* (sdl-set-window-relative-mouse-mode *window* (/= capture 0))) 1 0))

(defun lw-print-graphics-info ()
  (let ((mode (sdl-get-current-display-mode (sdl-get-display-for-window *window*))))
    (sdl-get-window-size-in-pixels *window* *scratch* (lw-memory:inc-pointer *scratch* 4))
    (format t "SDL video driver: ~A, window: ~Dx~D" (sdl-get-current-video-driver)
            (lw-memory:mem-ref *scratch* :int32 0) (lw-memory:mem-ref *scratch* :int32 4))
    (unless (null-sap-p mode)
      (let ((rate (lw-memory:mem-ref mode :float +display-mode-refresh-rate+)))
        (when (plusp rate) (format t ", desktop: ~,2F Hz" rate))))
    (format t "~%OpenGL: ~A, renderer: ~A~%" (lw-gl:get-string :version) (lw-gl:get-string :renderer))
    (finish-output)))

(defun window-event-bit (type)
  "Bit order matches WINDOW-EVENT-NAMES in the timing report."
  (case type
    (#.+sdl-event-window-focus-lost+ 1)
    (#.+sdl-event-window-focus-gained+ 2)
    (#.+sdl-event-window-minimized+ 4)
    (#.+sdl-event-window-restored+ 8)
    (#.+sdl-event-window-occluded+ 16)
    (#.+sdl-event-window-exposed+ 32)
    ((#.+sdl-event-window-resized+ #.+sdl-event-window-pixel-size-changed+) 64)
    ((#.+sdl-event-window-display-changed+ #.+sdl-event-window-display-scale-changed+) 128)
    (t 0)))

(defun lw-window-events () *window-events*)

(defun lw-poll ()
  "Drain SDL's events into the input bits decoded by src/desktop.lisp."
  (let ((input 0) (event (lw-memory:inc-pointer *scratch* 1024)))
    (declare (type fixnum input))
    (setf *mouse-x* 0f0 *mouse-y* 0f0 *window-events* 0)
    (loop while (sdl-poll-event event)
          do (let ((type (lw-memory:mem-ref event :uint32 0)))
               (setf *window-events* (logior *window-events* (window-event-bit type)))
               (cond
                 ((= type +sdl-event-quit+) (setf input (logior input (ash 1 7))))
                 ((= type +sdl-event-window-focus-lost+) (setf input (logior input (ash 1 22))))
                 ((= type +sdl-event-mouse-motion+)
                  (incf *mouse-x* (lw-memory:mem-ref event :float +motion-xrel+))
                  (incf *mouse-y* (lw-memory:mem-ref event :float +motion-yrel+)))
                 ((= type +sdl-event-mouse-button-down+)
                  (when (= (lw-memory:mem-ref event :uint8 +button-button+) +button-left+)
                    (setf input (logior input (ash 1 4) (ash 1 18)))))
                 ((and (= type +sdl-event-key-down+) (zerop (lw-memory:mem-ref event :uint8 +key-repeat+)))
                  (let ((bit (case (lw-memory:mem-ref event :uint32 +key-scancode+)
                               (#.+scancode-e+ 5) (#.+scancode-r+ 6) (#.+scancode-1+ 8) (#.+scancode-2+ 9)
                               (#.+scancode-backspace+ 10) (#.+scancode-space+ 13)
                               (#.+scancode-escape+ 15) (#.+scancode-3+ 16) (#.+scancode-4+ 27)
                               ((#.+scancode-return+ #.+scancode-kp-enter+) 17)
                               (#.+scancode-q+ 19) (#.+scancode-up+ 20) (#.+scancode-down+ 21)
                               (#.+scancode-left+ 25) (#.+scancode-right+ 26)
                               (#.+scancode-f11+
                                (sdl-set-window-fullscreen
                                 *window* (zerop (logand (sdl-get-window-flags *window*)
                                                         +sdl-window-fullscreen+)))
                                nil))))
                    (when bit (setf input (logior input (ash 1 bit))))))
                 ((= type +sdl-event-mouse-wheel+)
                  (let ((y (lw-memory:mem-ref event :float +wheel-y+)))
                    (unless (zerop y)
                      (setf input (logior input (ash 1 (if (plusp y) 23 24))))))))))
    (let ((keys (sdl-get-keyboard-state (lw-memory:null-pointer))))
      (flet ((down (code) (/= 0 (lw-memory:mem-ref keys :uint8 code))))
        (when (down +scancode-w+) (setf input (logior input 1)))
        (when (down +scancode-s+) (setf input (logior input 2)))
        (when (down +scancode-d+) (setf input (logior input 4)))
        (when (down +scancode-a+) (setf input (logior input 8)))
        (when (or (down +scancode-lshift+) (down +scancode-rshift+)) (setf input (logior input (ash 1 11))))
        (when (or (down +scancode-lctrl+) (down +scancode-rctrl+) (down +scancode-c+))
          (setf input (logior input (ash 1 12))))))
    (let ((buttons (sdl-get-mouse-state (lw-memory:null-pointer) (lw-memory:null-pointer))))
      (when (logtest buttons +button-lmask+) (setf input (logior input (ash 1 4))))
      (when (logtest buttons +button-rmask+) (setf input (logior input (ash 1 14)))))
    input)))

#+egcl-js
(progn
(defun lw-close ()
  (setf *page* nil *stream-end* 0)
  (clrhash *page-methods*))

(defun lw-open (smoke requested-interval)
  "Start the page's half. The display always paces frames. Returns 2, or 0 on failure."
  (declare (ignore requested-interval))
  (setf *smoke-mode* (plusp smoke) *stream* (transfer-floats +stream-floats+) *stream-end* 0 *gl-names* 0)
  (allocate-buffers)
  (setf *page* (egcl-js:js-call (egcl-js:js-eval +worker-source+) (signatures-json)
                               (format nil "~{~A~^ ~}" *tracks*)))
  (cond ((/= 1 (page "ready")) 0)
        (t (setup-renderer) 2)))

(defun lw-capture-mouse (capture) (page "capture" (/= capture 0)) 1)
(defun lw-print-graphics-info () (format t "WebGL 2, ~Dx~D~%" *window-width* *window-height*))
(defun lw-window-events () 0)

(defun lw-poll ()
  "The input bits decoded by src/desktop.lisp, which the page makes."
  (with-input-from-string (in (page "poll"))
    (let ((input (read in)))
      ;; Motion is in sixteenths of a pixel.
      (setf *mouse-x* (/ (read in) 16f0) *mouse-y* (/ (read in) 16f0)
            *window-width* (read in) *window-height* (read in)
            *track* (read in) *track-samples* (read in))
      input))))

(defun lw-mouse-x () *mouse-x*)
(defun lw-mouse-y () *mouse-y*)
(defun lw-width () *window-width*)
(defun lw-height () *window-height*)
(defun lw-set-render-scale (scale)
  (setf *render-scale* (max 0.2f0 (min 1f0 (float scale 1f0)))))

;;; ---------------------------------------------------------------- scene


(defun theme-vector (v start)
  "Fill V with three floats of the current theme from START (0 fog, 3 sky, 6 ground)."
  (let ((theme (aref +themes+ *scene-theme*)))
    (dotimes (i 3 v) (setf (aref v i) (float (aref theme (+ start i)) 1f0)))))

(defun lw-begin (x y z yaw pitch zoom theme time flash water-level torch)
  #-egcl-js
  (progn
    (sdl-get-window-size-in-pixels *window* *scratch* (lw-memory:inc-pointer *scratch* 4))
    (setf *window-width* (lw-memory:mem-ref *scratch* :int32 0)
          *window-height* (lw-memory:mem-ref *scratch* :int32 4)))
  (let* ((yaw (float yaw 1f0)) (pitch (float pitch 1f0))
         (sy (sin yaw)) (cy (cos yaw)) (sp (sin pitch)) (cp (cos pitch)))
    (setf (aref *cam* 0) (float x 1f0) (aref *cam* 1) (float y 1f0) (aref *cam* 2) (float z 1f0)
          (aref *cam-right* 0) cy (aref *cam-right* 1) 0f0 (aref *cam-right* 2) sy
          (aref *cam-up* 0) (- (* sy sp)) (aref *cam-up* 1) cp (aref *cam-up* 2) (* cy sp)
          (aref *cam-look* 0) (* sy cp) (aref *cam-look* 1) sp (aref *cam-look* 2) (- (* cy cp))))
  (setf *cam-focal* (+ 1.43f0 (* (float zoom 1f0) 0.60f0))
        *cam-aspect* (/ (float *window-width* 1f0) (float (max 1 *window-height*) 1f0))
        *scene-theme* (if (<= 0 theme 7) theme 0)
        *frame-time* (float time 1f0) *frame-flash* (float flash 1f0)
        *scene-water* (float water-level 1f0) *scene-torch* (float torch 1f0)
        *light-count* 0 *weapon-mode* nil
        (aref *breaker-state* 3) 0f0)
  (dolist (batch (list *opaque* *translucent* *additive* *weapon* *rounded* *surfaces*))
    (setf (batch-count batch) 0)))

(defun lw-light (x y z radius r g b)
  (let ((n *light-count*))
    (when (< n 16)
      (setf (aref *lights-pos* (* 4 n)) (float x 1f0) (aref *lights-pos* (+ 1 (* 4 n))) (float y 1f0)
            (aref *lights-pos* (+ 2 (* 4 n))) (float z 1f0) (aref *lights-pos* (+ 3 (* 4 n))) (float radius 1f0)
            (aref *lights-color* (* 3 n)) (float r 1f0) (aref *lights-color* (+ 1 (* 3 n))) (float g 1f0)
            (aref *lights-color* (+ 2 (* 3 n))) (float b 1f0)
            *light-count* (1+ n)))))

(declaim (inline material-index))
(defun material-index (material)
  (if (and (typep material 'fixnum) (< -1 material 41)) material 0))

(defun lw-box (x y z w h d yaw material glow &optional (roll 0f0))
  "A box centred at X Y Z, W H D in size, turned by ROLL about its own z axis and
then by YAW about the vertical."
  (declare (type single-float x y z w h d yaw glow roll) (optimize speed))
  (let* ((m (material-index material))
         (batch (cond (*weapon-mode* *weapon*)
                      ((<= 18 m 21) *additive*)
                      ((or (= m 6) (= m 29)) *translucent*)
                      (t *opaque*))))
    (batch-add batch x y z w h d yaw (float (if (and *hostile* (eq batch *opaque*)) (+ m 64) m) 1f0) glow
               roll)))

(defun lw-ellipsoid (x y z w h d yaw material glow)
  (declare (type single-float x y z w h d yaw glow) (optimize speed))
  (let ((m (material-index material)))
    (batch-add *rounded* x y z w h d yaw (float (if *hostile* (+ m 64) m) 1f0) glow)))

(defun lw-water (x y z w amplitude d breaking material opacity)
  (batch-add *surfaces* (float x 1f0) (float y 1f0) (float z 1f0) (float w 1f0) (float amplitude 1f0)
             (float d 1f0) (if (zerop breaking) 0f0 1f0) (float (material-index material) 1f0)
             (- (float opacity 1f0))))

(defun lw-set-breaker (front direction height active)
  (setf (aref *breaker-state* 0) (float front 1f0) (aref *breaker-state* 1) (float direction 1f0)
        (aref *breaker-state* 2) (float height 1f0) (aref *breaker-state* 3) (if (zerop active) 0f0 1f0)))

(defun lw-begin-weapon () (setf *weapon-mode* t))
(defun lw-end-weapon () (setf *weapon-mode* nil))

(defun draw-batch (batch vertices)
  (declare (type batch batch) (type fixnum vertices))
  (let ((n (batch-count batch)) (data (batch-data batch)))
    (when (plusp n)
      (lw-gl:buffer-data :array-buffer (* n +instance-floats+ 4) (pointer data) :stream-draw)
      (lw-gl:draw-arrays-instanced :triangles 0 vertices n))))

(defun fullscreen-pass (program fbo w h)
  (lw-gl:bind-framebuffer :framebuffer fbo)
  (lw-gl:viewport 0 0 w h)
  (lw-gl:use-program program)
  (lw-gl:bind-vertex-array *empty-vao*)
  (lw-gl:draw-arrays :triangles 0 3))

(defun bind-texture (program name unit texture)
  (lw-gl:active-texture (+ (gl-enum :texture0) unit))
  (lw-gl:bind-texture :texture-2d texture)
  (lw-gl:uniformi (uniform program name) unit))


(defun lw-end-scene (damage fade exposure desaturate)
  "Draw the submitted scene and post-process it into the window."
  (when (or (<= *window-width* 0) (<= *window-height* 0) (not (ensure-targets)))
    (return-from lw-end-scene nil))
  (let* ((p *scene-program*) (fog (theme-vector *fog* 0))
         (sky (theme-vector *sky* 3)) (ground (theme-vector *ground* 6))
         (theme (aref +themes+ *scene-theme*)))
    (lw-gl:bind-framebuffer :framebuffer *scene-fbo*)
    (lw-gl:viewport 0 0 *fbo-width* *fbo-height*)
    (lw-gl:clear-color (aref fog 0) (aref fog 1) (aref fog 2) 1f0)
    (lw-gl:clear :color-buffer-bit :depth-buffer-bit)
    (lw-gl:enable :depth-test)
    (lw-gl:enable :cull-face)
    (lw-gl:cull-face :back)
    (lw-gl:front-face :ccw)
    (lw-gl:disable :blend)
    (lw-gl:use-program p)
    (progn
      (lw-gl:uniform-3fv (uniform p "eye") 1 (pointer *cam*))
      (lw-gl:uniform-3fv (uniform p "rightAxis") 1 (pointer *cam-right*))
      (lw-gl:uniform-3fv (uniform p "upAxis") 1 (pointer *cam-up*))
      (lw-gl:uniform-3fv (uniform p "lookAxis") 1 (pointer *cam-look*))
      (lw-gl:uniform-3fv (uniform p "rightAxisV") 1 (pointer *cam-right*))
      (lw-gl:uniformf (uniform p "aspect") *cam-aspect*)
      (lw-gl:uniformf (uniform p "focal") *cam-focal*)
      (lw-gl:uniformi (uniform p "viewModel") 0)
      (lw-gl:uniformf (uniform p "time") *frame-time*)
      (lw-gl:uniformf (uniform p "flash") *frame-flash*)
      (lw-gl:uniformf (uniform p "fogDensity") (float (aref theme 9) 1f0))
      (lw-gl:uniformf (uniform p "waterLevel") *scene-water*)
      (lw-gl:uniformf (uniform p "tideLevel") (float (aref theme 10) 1f0))
      (lw-gl:uniformf (uniform p "torch") *scene-torch*)
      (lw-gl:uniform-3fv (uniform p "fogColor") 1 (pointer fog))
      (lw-gl:uniform-3fv (uniform p "ambientSky") 1 (pointer sky))
      (lw-gl:uniform-3fv (uniform p "ambientGround") 1 (pointer ground))
      (lw-gl:uniform-4fv (uniform p "lightPos") 16 (pointer *lights-pos*))
      (lw-gl:uniform-3fv (uniform p "lightColor") 16 (pointer *lights-color*))
      (lw-gl:uniformi (uniform p "lightCount") *light-count*)
      (lw-gl:bind-vertex-array *cube-vao*)
      (lw-gl:bind-buffer :array-buffer *instance-vbo*)
      (draw-batch *opaque* 36)
      (when (plusp (batch-count *rounded*))
        (lw-gl:uniformi (uniform p "shape") 1)
        (draw-batch *rounded* (* 20 12 6))
        (lw-gl:uniformi (uniform p "shape") 0))
      (lw-gl:enable :blend)
      (lw-gl:depth-mask nil)
      (lw-gl:blend-func :src-alpha :one-minus-src-alpha)
      (draw-batch *translucent* 36)
      (when (plusp (batch-count *surfaces*))
        (lw-gl:uniform-4fv (uniform p "breaker") 1 (pointer *breaker-state*))
        (lw-gl:uniformi (uniform p "shape") 2)
        ;; Water is seen from above and, underwater, from below.
        (lw-gl:disable :cull-face)
        (draw-batch *surfaces* (* 96 96 6))
        (lw-gl:enable :cull-face)
        (lw-gl:uniformi (uniform p "shape") 0))
      (lw-gl:blend-func :one :one)
      (lw-gl:disable :cull-face)
      (draw-batch *additive* 36)
      (lw-gl:depth-mask t)
      (lw-gl:disable :blend)
      (when (plusp (batch-count *weapon*))
        ;; The weapon's frame has z forward, a mirror of the world's, which flips the
        ;; winding: cull front faces so the near side of each part is the one drawn.
        (lw-gl:enable :cull-face)
        (lw-gl:cull-face :front)
        (lw-gl:clear :depth-buffer-bit)
        (lw-gl:uniformi (uniform p "viewModel") 1)
        (lw-gl:uniformf (uniform p "torch") 0f0)
        (draw-batch *weapon* 36)
        (lw-gl:cull-face :back)
        (lw-gl:uniformi (uniform p "viewModel") 0)))
    (lw-gl:disable :cull-face)
    (lw-gl:disable :depth-test)
    (setf *last-scene-ok* (gl-error-free-p))
    ;; Bloom: threshold at quarter resolution, then two blur radii.
    (let* ((w *fbo-width*) (h *fbo-height*)
           (bw (max 1 (floor w 4))) (bh (max 1 (floor h 4)))
           (ww (max 1 (floor w 16))) (wh (max 1 (floor h 16)))
           (blur *blur-program*) (composite *composite-program*))
      (lw-gl:use-program *bright-program*)
      (bind-texture *bright-program* "source" 0 *scene-color*)
      (lw-gl:uniformf (uniform *bright-program* "texel") (/ 1f0 w) (/ 1f0 h))
      (fullscreen-pass *bright-program* (aref *bloom-fbo* 0) bw bh)
      (lw-gl:use-program blur)
      (flet ((pass (source dx dy target tw th)
               (bind-texture blur "source" 0 source)
               (lw-gl:uniformf (uniform blur "direction") dx dy)
               (fullscreen-pass blur target tw th)))
        (pass (aref *bloom-tex* 0) (/ 1f0 bw) 0f0 (aref *bloom-fbo* 1) bw bh)
        (pass (aref *bloom-tex* 1) 0f0 (/ 1f0 bh) (aref *bloom-fbo* 0) bw bh)
        (pass (aref *bloom-tex* 0) (/ 1f0 ww) 0f0 (aref *bloom-fbo* 3) ww wh)
        (pass (aref *bloom-tex* 3) 0f0 (/ 1f0 wh) (aref *bloom-fbo* 2) ww wh))
      (lw-gl:use-program composite)
      (bind-texture composite "scene" 0 *scene-color*)
      (bind-texture composite "bloom" 1 (aref *bloom-tex* 0))
      (bind-texture composite "bloomWide" 2 (aref *bloom-tex* 2))
      (lw-gl:uniformf (uniform composite "time") *frame-time*)
      (lw-gl:uniformf (uniform composite "damage") (float damage 1f0))
      (lw-gl:uniformf (uniform composite "flash") *frame-flash*)
      (lw-gl:uniformf (uniform composite "fade") (float fade 1f0))
      (lw-gl:uniformf (uniform composite "exposure") (float exposure 1f0))
      (lw-gl:uniformf (uniform composite "desaturate") (float desaturate 1f0))
      (fullscreen-pass composite *ldr-fbo* w h)
      (lw-gl:use-program *fxaa-program*)
      (bind-texture *fxaa-program* "source" 0 *ldr-tex*)
      (lw-gl:uniformf (uniform *fxaa-program* "texel") (/ 1f0 w) (/ 1f0 h))
      (fullscreen-pass *fxaa-program* 0 *window-width* *window-height*)
      (lw-gl:active-texture (gl-enum :texture0)))))

;;; ------------------------------------------------------------------ HUD


(defun hud-flush ()
  (when (plusp *hud-count*)
    (lw-gl:buffer-data :array-buffer (* *hud-count* +hud-floats+ 4) (pointer *hud-vertices*) :stream-draw)
    (lw-gl:draw-arrays :triangles 0 *hud-count*)
    (setf *hud-count* 0)))

(defun lw-hud-begin ()
  (lw-gl:bind-framebuffer :framebuffer 0)
  (lw-gl:viewport 0 0 *window-width* *window-height*)
  (lw-gl:disable :depth-test)
  (lw-gl:enable :blend)
  (lw-gl:blend-func :src-alpha :one-minus-src-alpha)
  (lw-gl:use-program *hud-program*)
  (lw-gl:bind-vertex-array *hud-vao*)
  (lw-gl:bind-buffer :array-buffer *hud-vbo*)
  (lw-gl:uniformf (uniform *hud-program* "viewport") (float *window-width* 1f0) (float *window-height* 1f0)))

(defun lw-hud-end ()
  (hud-flush)
  (lw-gl:disable :blend)
  (lw-gl:bind-vertex-array 0))

(declaim (inline hud-vertex))
(defun hud-vertex (x y r g b a)
  (declare (type single-float x y r g b a) (optimize speed (safety 0)))
  (let ((v *hud-vertices*) (i (* *hud-count* +hud-floats+)))
    (macrolet ((put (offset value) `(setf (aref v (+ i ,offset)) ,value)))
      (put 0 x) (put 1 y) (put 2 r) (put 3 g) (put 4 b) (put 5 a))
    (incf *hud-count*)))

(defun lw-hud-gradient (x y w h r0 g0 b0 a0 r1 g1 b1 a1)
  "A rectangle with a vertical gradient; y grows upward from the bottom edge."
  (let ((x (float x 1f0)) (y (float y 1f0)) (w (float w 1f0)) (h (float h 1f0))
        (r0 (float r0 1f0)) (g0 (float g0 1f0)) (b0 (float b0 1f0)) (a0 (float a0 1f0))
        (r1 (float r1 1f0)) (g1 (float g1 1f0)) (b1 (float b1 1f0)) (a1 (float a1 1f0)))
    (when (> (+ *hud-count* 6) +hud-capacity+) (hud-flush))
    (hud-vertex x y r0 g0 b0 a0)
    (hud-vertex (+ x w) y r0 g0 b0 a0)
    (hud-vertex x (+ y h) r1 g1 b1 a1)
    (hud-vertex x (+ y h) r1 g1 b1 a1)
    (hud-vertex (+ x w) y r0 g0 b0 a0)
    (hud-vertex (+ x w) (+ y h) r1 g1 b1 a1)))

(defun lw-hud-rect (x y w h r g b a)
  (lw-hud-gradient x y w h r g b a r g b a))

(defun lw-hud-text (x y scale text r g b a)
  "Draw TEXT with its baseline-left corner at X Y; returns the advance width."
  (let* ((x (float x 1f0)) (y (float y 1f0)) (scale (float scale 1f0)) (start x))
    (loop for char across text
          for index = (position (char-upcase char) +glyph-chars+)
          do (when index
               (let ((glyph (aref +glyphs+ index)))
                 (dotimes (row 7)
                   (let ((bits (aref glyph row)) (col 0))
                     (loop while (< col 5)
                           do (if (not (logbitp (- 4 col) bits))
                                  (incf col)
                                  (let ((run col))
                                    (incf col)
                                    (loop while (and (< col 5) (logbitp (- 4 col) bits)) do (incf col))
                                    (lw-hud-rect (+ x (* run scale)) (+ y (* (- 6 row) scale))
                                                 (* (- col run) scale) scale r g b a))))))))
             (incf x (* 6 scale)))
    (- x start)))

;;; ----------------------------------------------------- checks and capture

#-egcl-js
(defun lw-read-pixel (x y)
  (lw-gl:bind-framebuffer :framebuffer 0)
  (setf (lw-memory:mem-ref *scratch* :uint32 0) 0)
  (lw-gl:read-pixels x y 1 1 :rgba :unsigned-byte *scratch*)
  (if (not (gl-error-free-p))
      -1
      (logior (ash (lw-memory:mem-ref *scratch* :uint8 0) 16) (ash (lw-memory:mem-ref *scratch* :uint8 1) 8)
              (lw-memory:mem-ref *scratch* :uint8 2))))

(defun lw-scene-ok () (if *last-scene-ok* 1 0))

#-egcl-js
(defun lw-screenshot (path)
  "Write the window to PATH as a binary PPM. Returns 1 on success."
  (let ((w *window-width*) (h *window-height*))
    (when (or (<= w 0) (<= h 0)) (return-from lw-screenshot 0))
    (with-transfer-vector (pixels (* w h 3) :element-type '(unsigned-byte 8))
      (lw-gl:bind-framebuffer :framebuffer 0)
      (lw-gl:pixel-store :pack-alignment 1)
      (lw-gl:read-pixels 0 0 w h :rgb :unsigned-byte (pointer pixels))
      (with-open-file (out path :direction :output :element-type '(unsigned-byte 8) :if-exists :supersede)
        (write-sequence (map '(vector (unsigned-byte 8)) #'char-code (format nil "P6~%~D ~D~%255~%" w h)) out)
        (loop with row = (* w 3)
              for y from (1- h) downto 0
              do (write-sequence pixels out :start (* y row) :end (* (1+ y) row))))
      1)))

(defun lw-finish-drawing () (lw-gl:finish))
#-egcl-js
(progn
  (defun lw-present () (if (sdl-gl-swap-window *window*) 1 0))
  (defun lw-ticks-ns () (sdl-get-ticks-ns))
  (defun lw-delay-ns (delay) (sdl-delay-precise delay))
  (defun lw-audio-queued ()
    (if (null-sap-p *audio-stream*) -1 (sdl-get-audio-stream-queued *audio-stream*))))
#+egcl-js
(progn
  (defun lw-present () (send-commands) (page "present") 1)
  (defun lw-audio-queued () (* 4 (page "queued")))
  (defun lw-audio-push (samples bytes)
    (declare (ignore bytes))
    (let ((data (egcl-js:js-typed-array samples)))
      (page "push" data)
      (egcl-js:js-release data))
    1))
(defun lw-make-audio-buffer (samples)
  "The audio thread's mixing buffer."
  (transfer-floats samples))

#-egcl
(defun lw-audio-push (samples bytes)
  "Queue BYTES of SAMPLES, a buffer from LW-MAKE-AUDIO-BUFFER, on the audio stream."
  (if (and (not (null-sap-p *audio-stream*))
           (sdl-put-audio-stream-data *audio-stream* (pointer samples) bytes)
           (sdl-resume-audio-stream-device *audio-stream*))
      1 0))

;;; ----------------------------------------------------------------- recording

;;; --record FILE captures play as it happens: each presented frame is scaled on
;;; the GPU to at most 1280x720, read back and sent to an ffmpeg process as raw RGB,
;;; and every block the audio thread queues is also appended to a raw float file.
;;; Frames follow the wall clock at 60 per second, repeated when the game runs slow
;;; and skipped when it runs fast, so they stay in step with the audio. Stopping
;;; muxes the two into FILE.

(defstruct recorder
  path video-path audio-path process audio width height fbo texture pixels (frames 0) start)

(defvar *recorder* nil)
(defvar *record-path* nil "Where --record should write; recording starts on the first frame.")

#-egcl-js
(progn
(defun record-encoder ()
  "Arguments for the fastest H.264 encoder this ffmpeg has, else MPEG-4 Part 2."
  (let ((encoders (uiop:run-program '("ffmpeg" "-hide_banner" "-encoders") :output :string)))
    (flet ((has (name) (search (format nil " ~A " name) encoders)))
      (cond ((has "libx264") '("-c:v" "libx264" "-preset" "veryfast" "-crf" "20"))
            ;; ffmpeg advertises NVENC even on hosts with no usable GPU.
            ((and (has "h264_nvenc")
                  (ignore-errors
                    (uiop:run-program '("ffmpeg" "-loglevel" "error" "-f" "lavfi"
                                        "-i" "color=size=320x240" "-frames:v" "1"
                                        "-c:v" "h264_nvenc" "-f" "null" "-")
                                      :output nil :error-output nil)
                    t))
             '("-c:v" "h264_nvenc" "-preset" "p4" "-cq" "21"))
            ((has "libopenh264") '("-c:v" "libopenh264" "-b:v" "8M"))
            (t '("-c:v" "mpeg4" "-q:v" "3"))))))

(defun lw-record-start (path)
  (let* ((path (namestring (merge-pathnames path)))
         (scale (min 1.0 (/ 1280.0 *window-width*) (/ 720.0 *window-height*)))
         ;; yuv420p wants even dimensions.
         (w (* 2 (floor (* scale *window-width*) 2)))
         (h (* 2 (floor (* scale *window-height*) 2)))
         (video (concatenate 'string path ".video.mkv"))
         (audio (concatenate 'string path ".audio.f32"))
         (texture (make-texture w h :rgba8 :rgba :unsigned-byte))
         (fbo (make-fbo texture 0))
         (process (uiop:launch-program
                   (append (list "ffmpeg" "-y" "-loglevel" "error" "-f" "rawvideo" "-pix_fmt" "rgb24"
                                 "-s" (format nil "~Dx~D" w h) "-r" "60" "-i" "-"
                                 "-vf" "vflip" "-pix_fmt" "yuv420p")
                           (record-encoder) (list video))
                   :input :stream :output nil :error-output :interactive :element-type '(unsigned-byte 8))))
    (lw-gl:bind-framebuffer :framebuffer 0)
    (setf *recorder*
          (make-recorder :path path :video-path video :audio-path audio :process process
                         :width w :height h :fbo fbo :texture texture
                         :audio (open audio :direction :output :element-type '(unsigned-byte 8)
                                      :if-exists :supersede)
                         :pixels #+egcl (make-array (* w h 3) :element-type '(unsigned-byte 8))
                         #-egcl (static-vectors:make-static-vector (* w h 3) :element-type '(unsigned-byte 8))
                         :start (sdl-get-ticks-ns)))
    (format t "Recording ~Dx~D to ~A.~%" w h path)
    (finish-output)))

(defun lw-record-frame ()
  "Scale down and read back the frame about to be presented, and send it as many
times as the wall clock calls for."
  (when (and *record-path* (null *recorder*) (plusp *window-width*))
    (lw-record-start (shiftf *record-path* nil)))
  (let ((recorder *recorder*))
    (when recorder
      (let ((pixels (recorder-pixels recorder))
            (w (recorder-width recorder)) (h (recorder-height recorder))
            (due (1+ (floor (* 60 (- (sdl-get-ticks-ns) (recorder-start recorder))) 1000000000))))
        (when (< (recorder-frames recorder) due)
          (lw-gl:bind-framebuffer :read-framebuffer 0)
          (lw-gl:bind-framebuffer :draw-framebuffer (recorder-fbo recorder))
          (lw-gl:blit-framebuffer 0 0 *window-width* *window-height* 0 0 w h '(:color-buffer-bit) :linear)
          (lw-gl:bind-framebuffer :framebuffer (recorder-fbo recorder))
          (lw-gl:pixel-store :pack-alignment 1)
          (lw-gl:read-pixels 0 0 w h :rgb :unsigned-byte (pointer pixels))
          (lw-gl:bind-framebuffer :framebuffer 0)
          (let ((out (uiop:process-info-input (recorder-process recorder))))
            (loop while (< (recorder-frames recorder) due)
                  do (write-sequence pixels out)
                     (incf (recorder-frames recorder)))))))))

(defun lw-record-audio (samples)
  "Append SAMPLES, the audio thread's interleaved float buffer, to the recording."
  (let ((recorder *recorder*))
    (when recorder
      (let ((out (recorder-audio recorder)))
        (loop for sample across samples
              for bits = (#+egcl egcl-prim:single-bits #-egcl sb-kernel:single-float-bits sample)
              do (dotimes (i 4) (write-byte (ldb (byte 8 (* i 8)) bits) out)))))))

(defun lw-record-stop ()
  "Finish the recording and mux its video and audio into the requested file."
  (let ((recorder *recorder*))
    (when recorder
      (setf *recorder* nil)
      (close (uiop:process-info-input (recorder-process recorder)))
      (uiop:wait-process (recorder-process recorder))
      (close (recorder-audio recorder))
      #-egcl (static-vectors:free-static-vector (recorder-pixels recorder))
      (lw-gl:delete-framebuffers (list (recorder-fbo recorder)))
      (lw-gl:delete-textures (list (recorder-texture recorder)))
      (let ((mux (uiop:launch-program
                  (list "ffmpeg" "-y" "-loglevel" "error" "-i" (recorder-video-path recorder)
                        "-f" "f32le" "-ar" "48000" "-ac" "2" "-i" (recorder-audio-path recorder)
                        "-c:v" "copy" "-c:a" "aac" "-b:a" "192k" "-shortest"
                        (recorder-path recorder))
                  :output nil :error-output :interactive)))
        (if (zerop (uiop:wait-process mux))
            (progn (delete-file (recorder-video-path recorder))
                   (delete-file (recorder-audio-path recorder))
                   (format t "Recorded ~,1F s to ~A.~%" (/ (recorder-frames recorder) 60.0)
                           (recorder-path recorder)))
            (format t "Could not mux the recording; its parts are in ~A and ~A.~%"
                    (recorder-video-path recorder) (recorder-audio-path recorder))))))))

#+egcl-js
(progn
  (defun lw-record-frame ())
  (defun lw-record-audio (samples) (declare (ignore samples)))
  (defun lw-record-stop ()))
