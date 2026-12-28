;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

;;; EGCL's collector moves Lisp vectors. Pass foreign buffers to SDL and
;;; OpenGL, copying only the live portion of each batch. No foreign address
;;; is resolved until the saved game starts.
(in-package #:low-water)

(declaim (special *audio-stream*))
(defvar *sdl-library* nil)
(defvar *sdl-names* nil)
(defvar *sdl-entries* (make-hash-table :test 'equal))
(defvar *gl-entries* (make-hash-table :test 'equal))

(defun open-platform ()
  ;; Resolve SDL eagerly so the audio thread only reads its table.
  ;; GL addresses are context-specific and belong to the render thread.
  (clrhash *gl-entries*)
  (unless *sdl-library*
    (setf *sdl-library* (egcl-ffi:load-foreign-library "libSDL3.so.0")))
  (dolist (name *sdl-names*)
    (setf (gethash name *sdl-entries*)
          (egcl-ffi:foreign-symbol-pointer name *sdl-library*))))

(defun gl-entry (name)
  (or (gethash name *gl-entries*)
      (let ((address (sdl-gl-get-proc-address name)))
        (when (egcl-ffi:null-pointer-p address)
          (error "No OpenGL entry point for ~A" name))
        (setf (gethash name *gl-entries*) address))))

(defmacro with-foreign-buffer ((var size) &body body)
  `(let ((,var (egcl-ffi:foreign-alloc ,size)))
     (unwind-protect (progn ,@body) (egcl-ffi:foreign-free ,var))))

(defun read-c-string (address)
  (unless (egcl-ffi:null-pointer-p address)
    (let ((bytes (make-array 64 :element-type '(unsigned-byte 8)
                               :fill-pointer 0 :adjustable t)))
      (loop for i from 0 for b = (egcl-ffi:mem-ref address :uint8 i)
            until (zerop b) do (vector-push-extend b bytes))
      (egcl-ext:octets-to-string bytes))))

(defmacro with-c-string ((var string) &body body)
  (let ((bytes (gensym)))
    `(let ((,bytes (egcl-ext:string-to-octets ,string :null-terminate t)))
       (with-foreign-buffer (,var (length ,bytes))
         (dotimes (i (length ,bytes))
           (egcl-ffi:mem-set (aref ,bytes i) ,var :uint8 i))
         ,@body))))

;;; The SDL declarations in ffi.lisp use one-byte C booleans and UTF-8
;;; strings. Each function here has at most one string argument.
(defmacro define-native (name entry result &rest arguments)
  (assert (<= (count :string arguments :key #'second) 1))
  (let* ((vars (mapcar #'first arguments))
         (types (mapcar #'second arguments))
         (string (find :string arguments :key #'second))
         (call `(egcl-ffi:foreign-call
                 ,(if (string= entry "SDL_" :end1 4)
                      `(gethash ,entry *sdl-entries*)
                      `(gl-entry ,entry))
                 ,(if (consp result) :uint8 result)
                 ',(loop for type in types collect
                         (case type (:enum :uint) (:bool :uint8)
                           (otherwise (if (consp type) :uint8 type))))
                 (list ,@(loop for var in vars for type in types collect
                               (cond ((or (consp type) (eq type :bool)) `(if ,var 1 0))
                                     ((eq type :enum) `(gl-enum ,var))
                                     (t var)))))))
    `(defun ,name ,vars
       ,(let ((body (cond ((consp result) `(not (zerop ,call)))
                          ((eq result :string) `(read-c-string ,call))
                          (t call))))
          (if string `(with-c-string (,(first string) ,(first string)) ,body) body)))))

(defun transfer-floats (count)
  (make-array count :element-type 'single-float :initial-element 0f0))

(defun call-with-upload (vector count type function)
  (assert (<= 0 count (length vector)))
  (with-foreign-buffer (ptr (* count 4))
    (dotimes (i count)
      (egcl-ffi:mem-set (aref vector i) ptr type (* 4 i)))
    (funcall function ptr)))


(defun lw-audio-push (samples bytes)
  (assert (= bytes (* 4 (length samples))))
  (if (and (not (egcl-ffi:null-pointer-p *audio-stream*))
           (call-with-upload samples (length samples) :float
                             (lambda (ptr) (sdl-put-audio-stream-data *audio-stream* ptr bytes)))
           (sdl-resume-audio-stream-device *audio-stream*))
      1 0))

(defmacro with-driver-float-traps (&body body)
  `(let ((old (egcl-ext:float-traps)))
     (unwind-protect (progn (egcl-ext:set-float-traps nil) ,@body)
       (egcl-ext:set-float-traps old))))

;;; A single list of C argument types suffices for the direct calls.
(defmacro define-gl (name entry result &rest types)
  `(define-native ,name ,(concatenate 'string "gl" entry) ,result
     ,@(loop for type in types collect (list (gensym) type))))

(define-gl lw-gl:get-error "GetError" :uint)
(define-gl lw-gl:get-string "GetString" :string :enum)
(define-gl lw-gl:create-shader "CreateShader" :uint :enum)
(define-gl lw-gl:delete-shader "DeleteShader" :void :uint)
(define-gl lw-gl:compile-shader "CompileShader" :void :uint)
(define-gl lw-gl:create-program "CreateProgram" :uint)
(define-gl lw-gl:attach-shader "AttachShader" :void :uint :uint)
(define-gl lw-gl:delete-program "DeleteProgram" :void :uint)
(define-gl lw-gl:link-program "LinkProgram" :void :uint)
(define-gl lw-gl:use-program "UseProgram" :void :uint)
(define-gl lw-gl:get-uniform-location "GetUniformLocation" :int :uint :string)
(define-gl lw-gl:uniformi "Uniform1i" :void :int :int)
(define-gl gl-uniform-1f "Uniform1f" :void :int :float)
(define-gl gl-uniform-2f "Uniform2f" :void :int :float :float)
(define-gl lw-gl:active-texture "ActiveTexture" :void :enum)
(define-gl lw-gl:bind-texture "BindTexture" :void :enum :uint)
(define-gl lw-gl:tex-parameter "TexParameteri" :void :enum :enum :enum)
(define-gl lw-gl:tex-image-2d "TexImage2D" :void :enum :int :enum :int :int :int :enum :enum :pointer)
(define-gl lw-gl:bind-framebuffer "BindFramebuffer" :void :enum :uint)
(define-gl lw-gl:framebuffer-texture-2d "FramebufferTexture2D" :void :enum :enum :enum :uint :int)
(define-gl lw-gl:bind-renderbuffer "BindRenderbuffer" :void :enum :uint)
(define-gl lw-gl:renderbuffer-storage "RenderbufferStorage" :void :enum :enum :int :int)
(define-gl lw-gl:framebuffer-renderbuffer "FramebufferRenderbuffer" :void :enum :enum :enum :uint)
(define-gl lw-gl:check-framebuffer-status "CheckFramebufferStatus" :uint :enum)
(define-gl lw-gl:bind-buffer "BindBuffer" :void :enum :uint)
(define-gl lw-gl:bind-vertex-array "BindVertexArray" :void :uint)
(define-gl lw-gl:vertex-attrib-pointer "VertexAttribPointer" :void :uint :int :enum :bool :int :pointer)
(define-gl lw-gl:vertex-attrib-divisor "VertexAttribDivisor" :void :uint :uint)
(define-gl lw-gl:enable-vertex-attrib-array "EnableVertexAttribArray" :void :uint)
(define-gl lw-gl:viewport "Viewport" :void :int :int :int :int)
(define-gl lw-gl:clear-color "ClearColor" :void :float :float :float :float)
(define-gl gl-clear "Clear" :void :uint)
(define-gl lw-gl:enable "Enable" :void :enum)
(define-gl lw-gl:disable "Disable" :void :enum)
(define-gl lw-gl:cull-face "CullFace" :void :enum)
(define-gl lw-gl:front-face "FrontFace" :void :enum)
(define-gl lw-gl:blend-func "BlendFunc" :void :enum :enum)
(define-gl lw-gl:depth-mask "DepthMask" :void :bool)
(define-gl lw-gl:draw-arrays "DrawArrays" :void :enum :int :int)
(define-gl lw-gl:draw-arrays-instanced "DrawArraysInstanced" :void :enum :int :int :int)
(define-gl lw-gl:pixel-store "PixelStorei" :void :enum :int)
(define-gl gl-read-pixels "ReadPixels" :void :int :int :int :int :enum :enum :pointer)
(define-gl gl-blit "BlitFramebuffer" :void :int :int :int :int :int :int :int :int :uint :enum)
(define-gl lw-gl:finish "Finish" :void)

(defun lw-gl:uniformf (location x &optional y)
  (if y (gl-uniform-2f location x y) (gl-uniform-1f location x)))

(defun lw-gl:clear (&rest flags)
  (gl-clear (reduce #'logior flags :key #'gl-enum)))

(defun lw-gl:blit-framebuffer (a b c d x y w h mask filter)
  (gl-blit a b c d x y w h (reduce #'logior mask :key #'gl-enum) filter))

(define-gl gl-shader-source "ShaderSource" :void :uint :int :pointer :pointer)
(defun lw-gl:shader-source (shader source)
  (with-c-string (text source)
    (with-foreign-buffer (strings 8)
      (egcl-ffi:mem-set text strings :pointer)
      (gl-shader-source shader 1 strings nil))))

(defmacro define-gl-status (query log-name object)
  `(progn
     (defun ,query (id property)
       (with-foreign-buffer (out 4)
         (egcl-ffi:foreign-call (gl-entry ,(concatenate 'string "glGet" object "iv"))
                                :void '(:uint :uint :pointer) (list id (gl-enum property) out))
         (plusp (egcl-ffi:mem-ref out :int))))
     (defun ,log-name (id)
       (with-foreign-buffer (out 8192)
         (egcl-ffi:foreign-call (gl-entry ,(concatenate 'string "glGet" object "InfoLog"))
                                :void '(:uint :int :pointer :pointer) (list id 8192 nil out))
         (read-c-string out)))))

(define-gl-status lw-gl:get-shader lw-gl:get-shader-info-log "Shader")
(define-gl-status lw-gl:get-program lw-gl:get-program-info-log "Program")

(defmacro define-gl-objects (gen delete suffix)
  `(progn
     (defun ,gen ()
       (with-foreign-buffer (out 4)
         (egcl-ffi:foreign-call (gl-entry ,(concatenate 'string "glGen" suffix))
                                :void '(:int :pointer) (list 1 out))
         (egcl-ffi:mem-ref out :uint)))
     (defun ,delete (ids)
       (with-foreign-buffer (out (* 4 (length ids)))
         (loop for id in ids for offset from 0 by 4
               do (egcl-ffi:mem-set id out :uint offset))
         (egcl-ffi:foreign-call (gl-entry ,(concatenate 'string "glDelete" suffix))
                                :void '(:int :pointer) (list (length ids) out))))))

(define-gl-objects lw-gl:gen-buffer lw-gl:delete-buffers "Buffers")
(define-gl-objects lw-gl:gen-texture lw-gl:delete-textures "Textures")
(define-gl-objects lw-gl:gen-framebuffer lw-gl:delete-framebuffers "Framebuffers")
(define-gl-objects lw-gl:gen-renderbuffer lw-gl:delete-renderbuffers "Renderbuffers")
(define-gl-objects lw-gl:gen-vertex-array lw-gl:delete-vertex-arrays "VertexArrays")

(defun lw-gl:buffer-data (target bytes data usage)
  (call-with-upload data (truncate bytes 4) :float
    (lambda (ptr)
      (egcl-ffi:foreign-call (gl-entry "glBufferData") :void '(:uint :size-t :pointer :uint)
                             (list (gl-enum target) bytes ptr (gl-enum usage))))))

(defmacro define-uniform (name entry width type)
  `(defun ,name (location count data)
     (call-with-upload data (* ,width count) ,type
       (lambda (ptr)
         (egcl-ffi:foreign-call (gl-entry ,entry) :void '(:int :int :pointer)
                                (list location count ptr))))))

(define-uniform lw-gl:uniform-1iv "glUniform1iv" 1 :int)
(define-uniform lw-gl:uniform-3fv "glUniform3fv" 3 :float)
(define-uniform lw-gl:uniform-4fv "glUniform4fv" 4 :float)

(defun lw-gl:read-pixels (x y w h format type destination)
  (if (egcl-ffi:pointerp destination)
      (gl-read-pixels x y w h format type destination)
      (let ((size (* w h (ecase format (:rgb 3) (:rgba 4)))))
        (assert (= size (length destination)))
        (with-foreign-buffer (out size)
          (gl-read-pixels x y w h format type out)
          (dotimes (i size)
            (setf (aref destination i) (egcl-ffi:mem-ref out :uint8 i)))))))
