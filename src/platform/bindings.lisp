;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Keep the game's GL and memory names private to Low Water. SBCL uses
;;; cl-opengl and CFFI. EGCL implements the same calls with EGCL-FFI.
(defpackage #:lw-memory
  (:use)
  (:import-from #+egcl #:egcl-ffi #-egcl #:cffi
                #:mem-ref #:inc-pointer #:null-pointer #:null-pointer-p)
  (:export #:mem-ref #:inc-pointer #:null-pointer #:null-pointer-p))

(defpackage #:lw-gl
  (:use #:cl)
  #-egcl (:import-from #:gl #:attach-shader #:bind-buffer #:bind-framebuffer #:bind-renderbuffer
           #:bind-texture #:bind-vertex-array #:blend-func #:clear #:clear-color #:compile-shader
           #:create-program #:create-shader #:cull-face #:delete-buffers #:delete-framebuffers
           #:delete-program #:delete-renderbuffers #:delete-shader #:delete-textures
           #:delete-vertex-arrays #:depth-mask #:disable #:draw-arrays #:enable
           #:enable-vertex-attrib-array #:finish #:framebuffer-renderbuffer #:framebuffer-texture-2d
           #:front-face #:gen-buffer #:gen-framebuffer #:gen-renderbuffer #:gen-texture
           #:gen-vertex-array #:get-program #:get-program-info-log #:get-shader
           #:get-shader-info-log #:get-string #:get-uniform-location #:link-program #:pixel-store
           #:renderbuffer-storage #:shader-source #:tex-image-2d #:tex-parameter #:uniformf
           #:uniformi #:use-program #:viewport)
  #-egcl (:import-from #:%gl #:active-texture #:blit-framebuffer #:buffer-data #:check-framebuffer-status
           #:draw-arrays-instanced #:get-error #:read-pixels #:uniform-1iv #:uniform-3fv
           #:uniform-4fv #:vertex-attrib-divisor #:vertex-attrib-pointer)
  (:export #:active-texture #:attach-shader #:bind-buffer #:bind-framebuffer #:bind-renderbuffer
           #:bind-texture #:bind-vertex-array #:blend-func #:blit-framebuffer #:buffer-data
           #:check-framebuffer-status #:clear #:clear-color #:compile-shader #:create-program
           #:create-shader #:cull-face #:delete-buffers #:delete-framebuffers #:delete-program
           #:delete-renderbuffers #:delete-shader #:delete-textures #:delete-vertex-arrays
           #:depth-mask #:disable #:draw-arrays #:draw-arrays-instanced #:enable
           #:enable-vertex-attrib-array #:finish #:framebuffer-renderbuffer #:framebuffer-texture-2d
           #:front-face #:gen-buffer #:gen-framebuffer #:gen-renderbuffer #:gen-texture
           #:gen-vertex-array #:get-error #:get-program #:get-program-info-log #:get-shader
           #:get-shader-info-log #:get-string #:get-uniform-location #:link-program #:pixel-store
           #:read-pixels #:renderbuffer-storage #:shader-source #:tex-image-2d #:tex-parameter
           #:uniform-1iv #:uniform-3fv #:uniform-4fv #:uniformf #:uniformi #:use-program
           #:vertex-attrib-divisor #:vertex-attrib-pointer #:viewport))
