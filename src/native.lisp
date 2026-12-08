;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(in-package #:low-water)

;;; Bindings to native/platform.c. Keep native calls behind this small surface.

(sb-alien:define-alien-routine lw-open sb-alien:int
  (smoke sb-alien:int) (requested-interval sb-alien:int))
(sb-alien:define-alien-routine lw-close sb-alien:void)
(sb-alien:define-alien-routine lw-poll sb-alien:int)
(sb-alien:define-alien-routine lw-capture-mouse sb-alien:int (capture sb-alien:int))
(sb-alien:define-alien-routine lw-window-events sb-alien:unsigned-int)
(sb-alien:define-alien-routine lw-print-graphics-info sb-alien:void)
(sb-alien:define-alien-routine lw-mouse-x sb-alien:float)
(sb-alien:define-alien-routine lw-mouse-y sb-alien:float)
(sb-alien:define-alien-routine lw-width sb-alien:int)
(sb-alien:define-alien-routine lw-height sb-alien:int)
(sb-alien:define-alien-routine lw-set-render-scale sb-alien:void (scale sb-alien:float))
(sb-alien:define-alien-routine lw-begin sb-alien:void
  (x sb-alien:float) (y sb-alien:float) (z sb-alien:float)
  (yaw sb-alien:float) (pitch sb-alien:float) (zoom sb-alien:float) (theme sb-alien:int)
  (time sb-alien:float) (flash sb-alien:float) (water-level sb-alien:float)
  (torch sb-alien:float))
(sb-alien:define-alien-routine lw-light sb-alien:void
  (x sb-alien:float) (y sb-alien:float) (z sb-alien:float) (radius sb-alien:float)
  (r sb-alien:float) (g sb-alien:float) (b sb-alien:float))
(sb-alien:define-alien-routine lw-box sb-alien:void
  (x sb-alien:float) (y sb-alien:float) (z sb-alien:float)
  (width sb-alien:float) (height sb-alien:float) (depth sb-alien:float)
  (yaw sb-alien:float) (material sb-alien:int) (glow sb-alien:float))
(sb-alien:define-alien-routine lw-ellipsoid sb-alien:void
  (x sb-alien:float) (y sb-alien:float) (z sb-alien:float)
  (width sb-alien:float) (height sb-alien:float) (depth sb-alien:float)
  (yaw sb-alien:float) (material sb-alien:int) (glow sb-alien:float))
(sb-alien:define-alien-routine lw-water sb-alien:void
  (x sb-alien:float) (y sb-alien:float) (z sb-alien:float)
  (width sb-alien:float) (amplitude sb-alien:float) (depth sb-alien:float)
  (breaking sb-alien:int) (material sb-alien:int) (opacity sb-alien:float))
(sb-alien:define-alien-routine lw-set-breaker sb-alien:void
  (front sb-alien:float) (direction sb-alien:float) (height sb-alien:float) (active sb-alien:int))
(sb-alien:define-alien-routine lw-begin-weapon sb-alien:void)
(sb-alien:define-alien-routine lw-end-weapon sb-alien:void)
(sb-alien:define-alien-routine lw-end-scene sb-alien:void
  (damage sb-alien:float) (fade sb-alien:float) (exposure sb-alien:float)
  (desaturate sb-alien:float))
(sb-alien:define-alien-routine lw-hud-begin sb-alien:void)
(sb-alien:define-alien-routine lw-hud-end sb-alien:void)
(sb-alien:define-alien-routine lw-hud-rect sb-alien:void
  (x sb-alien:float) (y sb-alien:float) (w sb-alien:float) (h sb-alien:float)
  (r sb-alien:float) (g sb-alien:float) (b sb-alien:float) (a sb-alien:float))
(sb-alien:define-alien-routine lw-hud-gradient sb-alien:void
  (x sb-alien:float) (y sb-alien:float) (w sb-alien:float) (h sb-alien:float)
  (r0 sb-alien:float) (g0 sb-alien:float) (b0 sb-alien:float) (a0 sb-alien:float)
  (r1 sb-alien:float) (g1 sb-alien:float) (b1 sb-alien:float) (a1 sb-alien:float))
(sb-alien:define-alien-routine lw-hud-text sb-alien:float
  (x sb-alien:float) (y sb-alien:float) (scale sb-alien:float) (text sb-alien:c-string)
  (r sb-alien:float) (g sb-alien:float) (b sb-alien:float) (a sb-alien:float))
(sb-alien:define-alien-routine lw-read-pixel sb-alien:int (x sb-alien:int) (y sb-alien:int))
(sb-alien:define-alien-routine lw-scene-ok sb-alien:int)
(sb-alien:define-alien-routine lw-screenshot sb-alien:int (path sb-alien:c-string))
(sb-alien:define-alien-routine lw-finish-drawing sb-alien:void)
(sb-alien:define-alien-routine lw-present sb-alien:int)
(sb-alien:define-alien-routine lw-ticks-ns sb-alien:unsigned-long-long)
(sb-alien:define-alien-routine lw-delay-ns sb-alien:void (delay sb-alien:unsigned-long-long))
(sb-alien:define-alien-routine lw-audio-queued sb-alien:int)
(sb-alien:define-alien-routine lw-audio-push sb-alien:int
  (pcm sb-alien:system-area-pointer) (bytes sb-alien:int))

;;; Load the C platform library and its SDL dependency.
(defun open-platform (library)
  (unless (probe-file library) (error "Run make before launching Low Water."))
  (sb-alien:load-shared-object library))
