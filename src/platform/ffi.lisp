;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(in-package #:low-water)

;;;; SDL3 through EGCL-FFI or CFFI. Constants and structure offsets were
;;;; read from the SDL3 headers. SDL_GL_GetProcAddress supplies GL functions.

;;; ------------------------------------------------------------------ SDL3

#+egcl
(defmacro define-sdl (name c-name result &rest arguments)
  `(progn
     (pushnew ,c-name *sdl-names* :test #'equal)
     (define-native ,name ,c-name ,result ,@arguments)))

#-egcl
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
