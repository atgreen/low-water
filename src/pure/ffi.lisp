;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(in-package #:low-water)

;;;; Foreign interface for the pure-Lisp platform: SDL3 is called directly, and
;;;; every OpenGL entry point is fetched from SDL_GL_GetProcAddress once a
;;;; context exists, which works the same way on Linux and Windows. Constants
;;;; and structure offsets were read from the SDL3 and OpenGL headers.

;;; ------------------------------------------------------------------ SDL3

(defmacro define-sdl (name c-name result &rest arguments)
  `(sb-alien:define-alien-routine (,c-name ,name) ,result ,@arguments))

(deftype sdl-bool () '(sb-alien:boolean 8))

(define-sdl sdl-init "SDL_Init" (sb-alien:boolean 8) (flags (sb-alien:unsigned 32)))
(define-sdl sdl-init-subsystem "SDL_InitSubSystem" (sb-alien:boolean 8) (flags (sb-alien:unsigned 32)))
(define-sdl sdl-quit "SDL_Quit" sb-alien:void)
(define-sdl sdl-get-error "SDL_GetError" sb-alien:c-string)
(define-sdl sdl-gl-set-attribute "SDL_GL_SetAttribute" (sb-alien:boolean 8)
  (attribute sb-alien:int) (value sb-alien:int))
(define-sdl sdl-create-window "SDL_CreateWindow" sb-alien:system-area-pointer
  (title sb-alien:c-string) (w sb-alien:int) (h sb-alien:int) (flags (sb-alien:unsigned 64)))
(define-sdl sdl-destroy-window "SDL_DestroyWindow" sb-alien:void (window sb-alien:system-area-pointer))
(define-sdl sdl-gl-create-context "SDL_GL_CreateContext" sb-alien:system-area-pointer
  (window sb-alien:system-area-pointer))
(define-sdl sdl-gl-destroy-context "SDL_GL_DestroyContext" (sb-alien:boolean 8)
  (context sb-alien:system-area-pointer))
(define-sdl sdl-gl-get-proc-address "SDL_GL_GetProcAddress" sb-alien:system-area-pointer
  (name sb-alien:c-string))
(define-sdl sdl-gl-set-swap-interval "SDL_GL_SetSwapInterval" (sb-alien:boolean 8) (interval sb-alien:int))
(define-sdl sdl-gl-get-swap-interval "SDL_GL_GetSwapInterval" (sb-alien:boolean 8)
  (interval sb-alien:system-area-pointer))
(define-sdl sdl-gl-swap-window "SDL_GL_SwapWindow" (sb-alien:boolean 8) (window sb-alien:system-area-pointer))
(define-sdl sdl-open-audio-device-stream "SDL_OpenAudioDeviceStream" sb-alien:system-area-pointer
  (device (sb-alien:unsigned 32)) (spec sb-alien:system-area-pointer)
  (callback sb-alien:system-area-pointer) (userdata sb-alien:system-area-pointer))
(define-sdl sdl-destroy-audio-stream "SDL_DestroyAudioStream" sb-alien:void
  (stream sb-alien:system-area-pointer))
(define-sdl sdl-get-audio-stream-queued "SDL_GetAudioStreamQueued" sb-alien:int
  (stream sb-alien:system-area-pointer))
(define-sdl sdl-put-audio-stream-data "SDL_PutAudioStreamData" (sb-alien:boolean 8)
  (stream sb-alien:system-area-pointer) (data sb-alien:system-area-pointer) (bytes sb-alien:int))
(define-sdl sdl-resume-audio-stream-device "SDL_ResumeAudioStreamDevice" (sb-alien:boolean 8)
  (stream sb-alien:system-area-pointer))
(define-sdl sdl-set-window-relative-mouse-mode "SDL_SetWindowRelativeMouseMode" (sb-alien:boolean 8)
  (window sb-alien:system-area-pointer) (enabled (sb-alien:boolean 8)))
(define-sdl sdl-get-display-for-window "SDL_GetDisplayForWindow" (sb-alien:unsigned 32)
  (window sb-alien:system-area-pointer))
(define-sdl sdl-get-current-display-mode "SDL_GetCurrentDisplayMode" sb-alien:system-area-pointer
  (display (sb-alien:unsigned 32)))
(define-sdl sdl-get-window-size-in-pixels "SDL_GetWindowSizeInPixels" (sb-alien:boolean 8)
  (window sb-alien:system-area-pointer) (w sb-alien:system-area-pointer) (h sb-alien:system-area-pointer))
(define-sdl sdl-get-current-video-driver "SDL_GetCurrentVideoDriver" sb-alien:c-string)
(define-sdl sdl-poll-event "SDL_PollEvent" (sb-alien:boolean 8) (event sb-alien:system-area-pointer))
(define-sdl sdl-get-keyboard-state "SDL_GetKeyboardState" sb-alien:system-area-pointer
  (numkeys sb-alien:system-area-pointer))
(define-sdl sdl-get-mouse-state "SDL_GetMouseState" (sb-alien:unsigned 32)
  (x sb-alien:system-area-pointer) (y sb-alien:system-area-pointer))
(define-sdl sdl-set-window-fullscreen "SDL_SetWindowFullscreen" (sb-alien:boolean 8)
  (window sb-alien:system-area-pointer) (fullscreen (sb-alien:boolean 8)))
(define-sdl sdl-get-window-flags "SDL_GetWindowFlags" (sb-alien:unsigned 64)
  (window sb-alien:system-area-pointer))
(define-sdl sdl-get-ticks-ns "SDL_GetTicksNS" (sb-alien:unsigned 64))
(define-sdl sdl-delay-precise "SDL_DelayPrecise" sb-alien:void (ns (sb-alien:unsigned 64)))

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
       (defvar ,pointer (sb-sys:int-sap 0))
       (pushnew (cons ',pointer ,c-name) *gl-functions* :test #'equal)
       (declaim (inline ,name))
       (defun ,name ,(mapcar #'first arguments)
         (sb-alien:alien-funcall
          (sb-alien:sap-alien ,pointer (function ,result ,@(mapcar #'second arguments)))
          ,@(mapcar #'first arguments))))))

(defun load-gl-functions ()
  "Fetch every OpenGL entry point from the current context. Returns true if all exist."
  (loop for (pointer . name) in *gl-functions*
        for address = (sdl-gl-get-proc-address name)
        do (when (zerop (sb-sys:sap-int address))
             (format *error-output* "Low Water: OpenGL function ~A is unavailable~%" name)
             (return nil))
           (setf (symbol-value pointer) address)
        finally (return t)))

(define-gl gl-get-error "glGetError" (sb-alien:unsigned 32))
(define-gl gl-get-string "glGetString" sb-alien:c-string (name (sb-alien:unsigned 32)))
(define-gl gl-clear-color "glClearColor" sb-alien:void
  (r sb-alien:single-float) (g sb-alien:single-float) (b sb-alien:single-float) (a sb-alien:single-float))
(define-gl gl-clear "glClear" sb-alien:void (mask (sb-alien:unsigned 32)))
(define-gl gl-enable "glEnable" sb-alien:void (cap (sb-alien:unsigned 32)))
(define-gl gl-disable "glDisable" sb-alien:void (cap (sb-alien:unsigned 32)))
(define-gl gl-cull-face "glCullFace" sb-alien:void (mode (sb-alien:unsigned 32)))
(define-gl gl-front-face "glFrontFace" sb-alien:void (mode (sb-alien:unsigned 32)))
(define-gl gl-blend-func "glBlendFunc" sb-alien:void (s (sb-alien:unsigned 32)) (d (sb-alien:unsigned 32)))
(define-gl gl-depth-mask "glDepthMask" sb-alien:void (flag (sb-alien:unsigned 8)))
(define-gl gl-viewport "glViewport" sb-alien:void
  (x sb-alien:int) (y sb-alien:int) (w sb-alien:int) (h sb-alien:int))
(define-gl gl-finish "glFinish" sb-alien:void)
(define-gl gl-pixel-store-i "glPixelStorei" sb-alien:void (name (sb-alien:unsigned 32)) (value sb-alien:int))
(define-gl gl-read-pixels "glReadPixels" sb-alien:void
  (x sb-alien:int) (y sb-alien:int) (w sb-alien:int) (h sb-alien:int)
  (format (sb-alien:unsigned 32)) (type (sb-alien:unsigned 32)) (data sb-alien:system-area-pointer))
(define-gl gl-gen-textures "glGenTextures" sb-alien:void (n sb-alien:int) (ids sb-alien:system-area-pointer))
(define-gl gl-delete-textures "glDeleteTextures" sb-alien:void (n sb-alien:int) (ids sb-alien:system-area-pointer))
(define-gl gl-bind-texture "glBindTexture" sb-alien:void (target (sb-alien:unsigned 32)) (id (sb-alien:unsigned 32)))
(define-gl gl-tex-image-2d "glTexImage2D" sb-alien:void
  (target (sb-alien:unsigned 32)) (level sb-alien:int) (internal sb-alien:int) (w sb-alien:int) (h sb-alien:int)
  (border sb-alien:int) (format (sb-alien:unsigned 32)) (type (sb-alien:unsigned 32))
  (data sb-alien:system-area-pointer))
(define-gl gl-tex-parameter-i "glTexParameteri" sb-alien:void
  (target (sb-alien:unsigned 32)) (name (sb-alien:unsigned 32)) (value sb-alien:int))
(define-gl gl-draw-arrays "glDrawArrays" sb-alien:void
  (mode (sb-alien:unsigned 32)) (first sb-alien:int) (count sb-alien:int))
(define-gl gl-active-texture "glActiveTexture" sb-alien:void (unit (sb-alien:unsigned 32)))
(define-gl gl-attach-shader "glAttachShader" sb-alien:void (program (sb-alien:unsigned 32)) (shader (sb-alien:unsigned 32)))
(define-gl gl-bind-buffer "glBindBuffer" sb-alien:void (target (sb-alien:unsigned 32)) (id (sb-alien:unsigned 32)))
(define-gl gl-bind-framebuffer "glBindFramebuffer" sb-alien:void (target (sb-alien:unsigned 32)) (id (sb-alien:unsigned 32)))
(define-gl gl-bind-renderbuffer "glBindRenderbuffer" sb-alien:void (target (sb-alien:unsigned 32)) (id (sb-alien:unsigned 32)))
(define-gl gl-bind-vertex-array "glBindVertexArray" sb-alien:void (id (sb-alien:unsigned 32)))
(define-gl gl-buffer-data "glBufferData" sb-alien:void
  (target (sb-alien:unsigned 32)) (size (sb-alien:signed 64)) (data sb-alien:system-area-pointer)
  (usage (sb-alien:unsigned 32)))
(define-gl gl-check-framebuffer-status "glCheckFramebufferStatus" (sb-alien:unsigned 32)
  (target (sb-alien:unsigned 32)))
(define-gl gl-compile-shader "glCompileShader" sb-alien:void (shader (sb-alien:unsigned 32)))
(define-gl gl-create-program "glCreateProgram" (sb-alien:unsigned 32))
(define-gl gl-create-shader "glCreateShader" (sb-alien:unsigned 32) (stage (sb-alien:unsigned 32)))
(define-gl gl-delete-buffers "glDeleteBuffers" sb-alien:void (n sb-alien:int) (ids sb-alien:system-area-pointer))
(define-gl gl-delete-framebuffers "glDeleteFramebuffers" sb-alien:void (n sb-alien:int) (ids sb-alien:system-area-pointer))
(define-gl gl-delete-program "glDeleteProgram" sb-alien:void (program (sb-alien:unsigned 32)))
(define-gl gl-delete-renderbuffers "glDeleteRenderbuffers" sb-alien:void (n sb-alien:int) (ids sb-alien:system-area-pointer))
(define-gl gl-delete-shader "glDeleteShader" sb-alien:void (shader (sb-alien:unsigned 32)))
(define-gl gl-delete-vertex-arrays "glDeleteVertexArrays" sb-alien:void (n sb-alien:int) (ids sb-alien:system-area-pointer))
(define-gl gl-draw-arrays-instanced "glDrawArraysInstanced" sb-alien:void
  (mode (sb-alien:unsigned 32)) (first sb-alien:int) (count sb-alien:int) (instances sb-alien:int))
(define-gl gl-enable-vertex-attrib-array "glEnableVertexAttribArray" sb-alien:void (index (sb-alien:unsigned 32)))
(define-gl gl-framebuffer-renderbuffer "glFramebufferRenderbuffer" sb-alien:void
  (target (sb-alien:unsigned 32)) (attachment (sb-alien:unsigned 32)) (rbtarget (sb-alien:unsigned 32))
  (id (sb-alien:unsigned 32)))
(define-gl gl-framebuffer-texture-2d "glFramebufferTexture2D" sb-alien:void
  (target (sb-alien:unsigned 32)) (attachment (sb-alien:unsigned 32)) (textarget (sb-alien:unsigned 32))
  (texture (sb-alien:unsigned 32)) (level sb-alien:int))
(define-gl gl-gen-buffers "glGenBuffers" sb-alien:void (n sb-alien:int) (ids sb-alien:system-area-pointer))
(define-gl gl-gen-framebuffers "glGenFramebuffers" sb-alien:void (n sb-alien:int) (ids sb-alien:system-area-pointer))
(define-gl gl-gen-renderbuffers "glGenRenderbuffers" sb-alien:void (n sb-alien:int) (ids sb-alien:system-area-pointer))
(define-gl gl-gen-vertex-arrays "glGenVertexArrays" sb-alien:void (n sb-alien:int) (ids sb-alien:system-area-pointer))
(define-gl gl-get-program-info-log "glGetProgramInfoLog" sb-alien:void
  (program (sb-alien:unsigned 32)) (size sb-alien:int) (length sb-alien:system-area-pointer)
  (log sb-alien:system-area-pointer))
(define-gl gl-get-program-iv "glGetProgramiv" sb-alien:void
  (program (sb-alien:unsigned 32)) (name (sb-alien:unsigned 32)) (value sb-alien:system-area-pointer))
(define-gl gl-get-shader-info-log "glGetShaderInfoLog" sb-alien:void
  (shader (sb-alien:unsigned 32)) (size sb-alien:int) (length sb-alien:system-area-pointer)
  (log sb-alien:system-area-pointer))
(define-gl gl-get-shader-iv "glGetShaderiv" sb-alien:void
  (shader (sb-alien:unsigned 32)) (name (sb-alien:unsigned 32)) (value sb-alien:system-area-pointer))
(define-gl gl-get-uniform-location "glGetUniformLocation" sb-alien:int
  (program (sb-alien:unsigned 32)) (name sb-alien:c-string))
(define-gl gl-link-program "glLinkProgram" sb-alien:void (program (sb-alien:unsigned 32)))
(define-gl gl-renderbuffer-storage "glRenderbufferStorage" sb-alien:void
  (target (sb-alien:unsigned 32)) (format (sb-alien:unsigned 32)) (w sb-alien:int) (h sb-alien:int))
(define-gl gl-shader-source "glShaderSource" sb-alien:void
  (shader (sb-alien:unsigned 32)) (count sb-alien:int) (strings sb-alien:system-area-pointer)
  (lengths sb-alien:system-area-pointer))
(define-gl gl-uniform-1f "glUniform1f" sb-alien:void (location sb-alien:int) (v sb-alien:single-float))
(define-gl gl-uniform-1i "glUniform1i" sb-alien:void (location sb-alien:int) (v sb-alien:int))
(define-gl gl-uniform-1iv "glUniform1iv" sb-alien:void
  (location sb-alien:int) (count sb-alien:int) (values sb-alien:system-area-pointer))
(define-gl gl-uniform-2f "glUniform2f" sb-alien:void
  (location sb-alien:int) (x sb-alien:single-float) (y sb-alien:single-float))
(define-gl gl-uniform-3fv "glUniform3fv" sb-alien:void
  (location sb-alien:int) (count sb-alien:int) (values sb-alien:system-area-pointer))
(define-gl gl-uniform-4fv "glUniform4fv" sb-alien:void
  (location sb-alien:int) (count sb-alien:int) (values sb-alien:system-area-pointer))
(define-gl gl-use-program "glUseProgram" sb-alien:void (program (sb-alien:unsigned 32)))
(define-gl gl-vertex-attrib-divisor "glVertexAttribDivisor" sb-alien:void
  (index (sb-alien:unsigned 32)) (divisor (sb-alien:unsigned 32)))
(define-gl gl-vertex-attrib-pointer "glVertexAttribPointer" sb-alien:void
  (index (sb-alien:unsigned 32)) (size sb-alien:int) (type (sb-alien:unsigned 32))
  (normalized (sb-alien:unsigned 8)) (stride sb-alien:int) (offset sb-alien:system-area-pointer))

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
