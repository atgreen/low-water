;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(in-package #:low-water)

;;;; Foreign interface for the platform, through CFFI: SDL3 is called directly, and
;;;; every OpenGL entry point is fetched from SDL_GL_GetProcAddress once a
;;;; context exists, which works the same way on Linux and Windows. Constants
;;;; and structure offsets were read from the SDL3 and OpenGL headers.

;;; ------------------------------------------------------------------ SDL3

(defmacro define-sdl (name c-name result &rest arguments)
  `(cffi:defcfun (,c-name ,name) ,result ,@arguments))

(define-sdl sdl-init "SDL_Init" (:boolean :uint8) (flags :uint32))
(define-sdl sdl-init-subsystem "SDL_InitSubSystem" (:boolean :uint8) (flags :uint32))
(define-sdl sdl-quit "SDL_Quit" :void)
(define-sdl sdl-get-error "SDL_GetError" :string)
(define-sdl sdl-gl-set-attribute "SDL_GL_SetAttribute" (:boolean :uint8)
  (attribute :int) (value :int))
(define-sdl sdl-create-window "SDL_CreateWindow" :pointer
  (title :string) (w :int) (h :int) (flags :uint64))
(define-sdl sdl-destroy-window "SDL_DestroyWindow" :void (window :pointer))
(define-sdl sdl-gl-create-context "SDL_GL_CreateContext" :pointer
  (window :pointer))
(define-sdl sdl-gl-destroy-context "SDL_GL_DestroyContext" (:boolean :uint8)
  (context :pointer))
(define-sdl sdl-gl-get-proc-address "SDL_GL_GetProcAddress" :pointer
  (name :string))
(define-sdl sdl-gl-set-swap-interval "SDL_GL_SetSwapInterval" (:boolean :uint8) (interval :int))
(define-sdl sdl-gl-get-swap-interval "SDL_GL_GetSwapInterval" (:boolean :uint8)
  (interval :pointer))
(define-sdl sdl-gl-swap-window "SDL_GL_SwapWindow" (:boolean :uint8) (window :pointer))
(define-sdl sdl-open-audio-device-stream "SDL_OpenAudioDeviceStream" :pointer
  (device :uint32) (spec :pointer)
  (callback :pointer) (userdata :pointer))
(define-sdl sdl-destroy-audio-stream "SDL_DestroyAudioStream" :void
  (stream :pointer))
(define-sdl sdl-get-audio-stream-queued "SDL_GetAudioStreamQueued" :int
  (stream :pointer))
(define-sdl sdl-put-audio-stream-data "SDL_PutAudioStreamData" (:boolean :uint8)
  (stream :pointer) (data :pointer) (bytes :int))
(define-sdl sdl-resume-audio-stream-device "SDL_ResumeAudioStreamDevice" (:boolean :uint8)
  (stream :pointer))
(define-sdl sdl-set-window-relative-mouse-mode "SDL_SetWindowRelativeMouseMode" (:boolean :uint8)
  (window :pointer) (enabled (:boolean :uint8)))
(define-sdl sdl-get-display-for-window "SDL_GetDisplayForWindow" :uint32
  (window :pointer))
(define-sdl sdl-get-current-display-mode "SDL_GetCurrentDisplayMode" :pointer
  (display :uint32))
(define-sdl sdl-get-window-size-in-pixels "SDL_GetWindowSizeInPixels" (:boolean :uint8)
  (window :pointer) (w :pointer) (h :pointer))
(define-sdl sdl-get-current-video-driver "SDL_GetCurrentVideoDriver" :string)
(define-sdl sdl-poll-event "SDL_PollEvent" (:boolean :uint8) (event :pointer))
(define-sdl sdl-get-keyboard-state "SDL_GetKeyboardState" :pointer
  (numkeys :pointer))
(define-sdl sdl-get-mouse-state "SDL_GetMouseState" :uint32
  (x :pointer) (y :pointer))
(define-sdl sdl-set-window-fullscreen "SDL_SetWindowFullscreen" (:boolean :uint8)
  (window :pointer) (fullscreen (:boolean :uint8)))
(define-sdl sdl-get-window-flags "SDL_GetWindowFlags" :uint64
  (window :pointer))
(define-sdl sdl-get-ticks-ns "SDL_GetTicksNS" :uint64)
(define-sdl sdl-delay-precise "SDL_DelayPrecise" :void (ns :uint64))

(defconstant +sdl-init-audio+ #x10)
(defconstant +sdl-init-video+ #x20)
(defconstant +sdl-window-fullscreen+ #x1)
(defconstant +sdl-window-opengl+ #x2)
(defconstant +sdl-window-resizable+ #x20)
(defconstant +sdl-gl-doublebuffer+ 5)
(defconstant +sdl-gl-depth-size+ 6)
(defconstant +sdl-gl-context-major-version+ 17)
(defconstant +sdl-gl-context-minor-version+ 18)
(defconstant +sdl-gl-context-profile-mask+ 20)
(defconstant +sdl-gl-context-profile-core+ 1)
(defconstant +sdl-audio-f32+ #x8120)
(defconstant +sdl-audio-device-default-playback+ #xffffffff)

;;; Events: SDL_Event is a 128-byte union; these are byte offsets into it.
(defconstant +sdl-event-size+ 128)
(defconstant +sdl-event-quit+ #x100)
(defconstant +sdl-event-key-down+ #x300)
(defconstant +sdl-event-mouse-motion+ #x400)
(defconstant +sdl-event-mouse-button-down+ #x401)
(defconstant +sdl-event-mouse-wheel+ #x403)
(defconstant +sdl-event-window-exposed+ 516)
(defconstant +sdl-event-window-resized+ 518)
(defconstant +sdl-event-window-pixel-size-changed+ 519)
(defconstant +sdl-event-window-minimized+ 521)
(defconstant +sdl-event-window-restored+ 523)
(defconstant +sdl-event-window-focus-gained+ 526)
(defconstant +sdl-event-window-focus-lost+ 527)
(defconstant +sdl-event-window-display-changed+ 531)
(defconstant +sdl-event-window-display-scale-changed+ 532)
(defconstant +sdl-event-window-occluded+ 534)
(defconstant +motion-xrel+ 36)
(defconstant +motion-yrel+ 40)
(defconstant +button-button+ 24)
(defconstant +key-scancode+ 24)
(defconstant +key-repeat+ 37)
(defconstant +wheel-y+ 28)
(defconstant +display-mode-refresh-rate+ 20)

(defconstant +scancode-a+ 4)
(defconstant +scancode-c+ 6)
(defconstant +scancode-d+ 7)
(defconstant +scancode-e+ 8)
(defconstant +scancode-q+ 20)
(defconstant +scancode-r+ 21)
(defconstant +scancode-s+ 22)
(defconstant +scancode-w+ 26)
(defconstant +scancode-1+ 30)
(defconstant +scancode-2+ 31)
(defconstant +scancode-3+ 32)
(defconstant +scancode-4+ 33)
(defconstant +scancode-return+ 40)
(defconstant +scancode-escape+ 41)
(defconstant +scancode-backspace+ 42)
(defconstant +scancode-space+ 44)
(defconstant +scancode-f11+ 68)
(defconstant +scancode-right+ 79)
(defconstant +scancode-left+ 80)
(defconstant +scancode-down+ 81)
(defconstant +scancode-up+ 82)
(defconstant +scancode-kp-enter+ 88)
(defconstant +scancode-lctrl+ 224)
(defconstant +scancode-lshift+ 225)
(defconstant +scancode-rctrl+ 228)
(defconstant +scancode-rshift+ 229)
(defconstant +button-left+ 1)
(defconstant +button-lmask+ 1)
(defconstant +button-rmask+ 4)

;;; ---------------------------------------------------------------- OpenGL

(defvar *gl-functions* nil
  "(pointer-variable . C name) for every OpenGL entry point, filled by LOAD-GL-FUNCTIONS.")

(defmacro define-gl (name c-name result &rest arguments)
  "Define NAME as a call through a pointer to the OpenGL function C-NAME."
  (let ((pointer (intern (format nil "*~A-POINTER*" (symbol-name name)))))
    `(progn
       (defvar ,pointer (cffi:null-pointer))
       (pushnew (cons ',pointer ,c-name) *gl-functions* :test #'equal)
       (declaim (inline ,name))
       (defun ,name ,(mapcar #'first arguments)
         (cffi:foreign-funcall-pointer
          ,pointer ()
          ,@(loop for (argument type) in arguments append (list type argument))
          ,result)))))

(defun load-gl-functions ()
  "Fetch every OpenGL entry point from the current context. Returns true if all exist."
  (loop for (pointer . name) in *gl-functions*
        for address = (sdl-gl-get-proc-address name)
        do (when (cffi:null-pointer-p address)
             (format *error-output* "Low Water: OpenGL function ~A is unavailable~%" name)
             (return nil))
           (setf (symbol-value pointer) address)
        finally (return t)))

(define-gl gl-get-error "glGetError" :uint32)
(define-gl gl-get-string "glGetString" :string (name :uint32))
(define-gl gl-clear-color "glClearColor" :void
  (r :float) (g :float) (b :float) (a :float))
(define-gl gl-clear "glClear" :void (mask :uint32))
(define-gl gl-enable "glEnable" :void (cap :uint32))
(define-gl gl-disable "glDisable" :void (cap :uint32))
(define-gl gl-cull-face "glCullFace" :void (mode :uint32))
(define-gl gl-front-face "glFrontFace" :void (mode :uint32))
(define-gl gl-blend-func "glBlendFunc" :void (s :uint32) (d :uint32))
(define-gl gl-depth-mask "glDepthMask" :void (flag :uint8))
(define-gl gl-viewport "glViewport" :void
  (x :int) (y :int) (w :int) (h :int))
(define-gl gl-finish "glFinish" :void)
(define-gl gl-pixel-store-i "glPixelStorei" :void (name :uint32) (value :int))
(define-gl gl-read-pixels "glReadPixels" :void
  (x :int) (y :int) (w :int) (h :int)
  (format :uint32) (type :uint32) (data :pointer))
(define-gl gl-gen-textures "glGenTextures" :void (n :int) (ids :pointer))
(define-gl gl-delete-textures "glDeleteTextures" :void (n :int) (ids :pointer))
(define-gl gl-bind-texture "glBindTexture" :void (target :uint32) (id :uint32))
(define-gl gl-tex-image-2d "glTexImage2D" :void
  (target :uint32) (level :int) (internal :int) (w :int) (h :int)
  (border :int) (format :uint32) (type :uint32)
  (data :pointer))
(define-gl gl-tex-parameter-i "glTexParameteri" :void
  (target :uint32) (name :uint32) (value :int))
(define-gl gl-draw-arrays "glDrawArrays" :void
  (mode :uint32) (first :int) (count :int))
(define-gl gl-active-texture "glActiveTexture" :void (unit :uint32))
(define-gl gl-attach-shader "glAttachShader" :void (program :uint32) (shader :uint32))
(define-gl gl-bind-buffer "glBindBuffer" :void (target :uint32) (id :uint32))
(define-gl gl-bind-framebuffer "glBindFramebuffer" :void (target :uint32) (id :uint32))
(define-gl gl-bind-renderbuffer "glBindRenderbuffer" :void (target :uint32) (id :uint32))
(define-gl gl-bind-vertex-array "glBindVertexArray" :void (id :uint32))
(define-gl gl-buffer-data "glBufferData" :void
  (target :uint32) (size :int64) (data :pointer)
  (usage :uint32))
(define-gl gl-check-framebuffer-status "glCheckFramebufferStatus" :uint32
  (target :uint32))
(define-gl gl-compile-shader "glCompileShader" :void (shader :uint32))
(define-gl gl-create-program "glCreateProgram" :uint32)
(define-gl gl-create-shader "glCreateShader" :uint32 (stage :uint32))
(define-gl gl-delete-buffers "glDeleteBuffers" :void (n :int) (ids :pointer))
(define-gl gl-delete-framebuffers "glDeleteFramebuffers" :void (n :int) (ids :pointer))
(define-gl gl-delete-program "glDeleteProgram" :void (program :uint32))
(define-gl gl-delete-renderbuffers "glDeleteRenderbuffers" :void (n :int) (ids :pointer))
(define-gl gl-delete-shader "glDeleteShader" :void (shader :uint32))
(define-gl gl-delete-vertex-arrays "glDeleteVertexArrays" :void (n :int) (ids :pointer))
(define-gl gl-draw-arrays-instanced "glDrawArraysInstanced" :void
  (mode :uint32) (first :int) (count :int) (instances :int))
(define-gl gl-enable-vertex-attrib-array "glEnableVertexAttribArray" :void (index :uint32))
(define-gl gl-framebuffer-renderbuffer "glFramebufferRenderbuffer" :void
  (target :uint32) (attachment :uint32) (rbtarget :uint32)
  (id :uint32))
(define-gl gl-framebuffer-texture-2d "glFramebufferTexture2D" :void
  (target :uint32) (attachment :uint32) (textarget :uint32)
  (texture :uint32) (level :int))
(define-gl gl-gen-buffers "glGenBuffers" :void (n :int) (ids :pointer))
(define-gl gl-gen-framebuffers "glGenFramebuffers" :void (n :int) (ids :pointer))
(define-gl gl-gen-renderbuffers "glGenRenderbuffers" :void (n :int) (ids :pointer))
(define-gl gl-gen-vertex-arrays "glGenVertexArrays" :void (n :int) (ids :pointer))
(define-gl gl-get-program-info-log "glGetProgramInfoLog" :void
  (program :uint32) (size :int) (length :pointer)
  (log :pointer))
(define-gl gl-get-program-iv "glGetProgramiv" :void
  (program :uint32) (name :uint32) (value :pointer))
(define-gl gl-get-shader-info-log "glGetShaderInfoLog" :void
  (shader :uint32) (size :int) (length :pointer)
  (log :pointer))
(define-gl gl-get-shader-iv "glGetShaderiv" :void
  (shader :uint32) (name :uint32) (value :pointer))
(define-gl gl-get-uniform-location "glGetUniformLocation" :int
  (program :uint32) (name :string))
(define-gl gl-link-program "glLinkProgram" :void (program :uint32))
(define-gl gl-renderbuffer-storage "glRenderbufferStorage" :void
  (target :uint32) (format :uint32) (w :int) (h :int))
(define-gl gl-shader-source "glShaderSource" :void
  (shader :uint32) (count :int) (strings :pointer)
  (lengths :pointer))
(define-gl gl-uniform-1f "glUniform1f" :void (location :int) (v :float))
(define-gl gl-uniform-1i "glUniform1i" :void (location :int) (v :int))
(define-gl gl-uniform-1iv "glUniform1iv" :void
  (location :int) (count :int) (values :pointer))
(define-gl gl-uniform-2f "glUniform2f" :void
  (location :int) (x :float) (y :float))
(define-gl gl-uniform-3fv "glUniform3fv" :void
  (location :int) (count :int) (values :pointer))
(define-gl gl-uniform-4fv "glUniform4fv" :void
  (location :int) (count :int) (values :pointer))
(define-gl gl-use-program "glUseProgram" :void (program :uint32))
(define-gl gl-vertex-attrib-divisor "glVertexAttribDivisor" :void
  (index :uint32) (divisor :uint32))
(define-gl gl-vertex-attrib-pointer "glVertexAttribPointer" :void
  (index :uint32) (size :int) (type :uint32)
  (normalized :uint8) (stride :int) (offset :pointer))

(defconstant +gl-no-error+ 0)
(defconstant +gl-false+ 0)
(defconstant +gl-true+ 1)
(defconstant +gl-triangles+ #x4)
(defconstant +gl-array-buffer+ #x8892)
(defconstant +gl-stream-draw+ #x88e0)
(defconstant +gl-float+ #x1406)
(defconstant +gl-texture-2d+ #xde1)
(defconstant +gl-rgba16f+ #x881a)
(defconstant +gl-rgba+ #x1908)
(defconstant +gl-rgba8+ #x8058)
(defconstant +gl-unsigned-byte+ #x1401)
(defconstant +gl-rgb+ #x1907)
(defconstant +gl-linear+ #x2601)
(defconstant +gl-texture-min-filter+ #x2801)
(defconstant +gl-texture-mag-filter+ #x2800)
(defconstant +gl-texture-wrap-s+ #x2802)
(defconstant +gl-texture-wrap-t+ #x2803)
(defconstant +gl-clamp-to-edge+ #x812f)
(defconstant +gl-framebuffer+ #x8d40)
(defconstant +gl-renderbuffer+ #x8d41)
(defconstant +gl-color-attachment0+ #x8ce0)
(defconstant +gl-depth-attachment+ #x8d00)
(defconstant +gl-depth-component24+ #x81a6)
(defconstant +gl-framebuffer-complete+ #x8cd5)
(defconstant +gl-vertex-shader+ #x8b31)
(defconstant +gl-fragment-shader+ #x8b30)
(defconstant +gl-compile-status+ #x8b81)
(defconstant +gl-link-status+ #x8b82)
(defconstant +gl-color-buffer-bit+ #x4000)
(defconstant +gl-depth-buffer-bit+ #x100)
(defconstant +gl-depth-test+ #xb71)
(defconstant +gl-cull-face+ #xb44)
(defconstant +gl-back+ #x405)
(defconstant +gl-ccw+ #x901)
(defconstant +gl-blend+ #xbe2)
(defconstant +gl-src-alpha+ #x302)
(defconstant +gl-one-minus-src-alpha+ #x303)
(defconstant +gl-one+ #x1)
(defconstant +gl-texture0+ #x84c0)
(defconstant +gl-pack-alignment+ #xd05)
(defconstant +gl-version+ #x1f02)
(defconstant +gl-renderer+ #x1f01)
