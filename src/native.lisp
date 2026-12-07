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

;;; Input bits from lw_poll.
(defconstant +input-forward+ 0)
(defconstant +input-back+ 1)
(defconstant +input-right+ 2)
(defconstant +input-left+ 3)
(defconstant +input-fire+ 4)
(defconstant +input-use+ 5)
(defconstant +input-reload+ 6)
(defconstant +input-close+ 7)
(defconstant +input-weapon-1+ 8)
(defconstant +input-weapon-2+ 9)
(defconstant +input-restart+ 10)
(defconstant +input-sprint+ 11)
(defconstant +input-crouch+ 12)
(defconstant +input-jump+ 13)
(defconstant +input-aim+ 14)
(defconstant +input-escape+ 15)
(defconstant +input-weapon-3+ 16)
(defconstant +input-weapon-4+ 27)
(defconstant +input-enter+ 17)
(defconstant +input-click+ 18)
(defconstant +input-quit+ 19)
(defconstant +input-up+ 20)
(defconstant +input-down+ 21)
(defconstant +input-focus-lost+ 22)
(defconstant +input-menu-left+ 25)
(defconstant +input-menu-right+ 26)
(defconstant +input-wheel-up+ 23)
(defconstant +input-wheel-down+ 24)

(declaim (inline box))
(defun box (x y z w h d material &optional (yaw 0.0) (glow 0.0))
  (lw-box (float x 1.0) (float y 1.0) (float z 1.0) (float w 1.0) (float h 1.0) (float d 1.0)
          (float yaw 1.0) material (float glow 1.0)))

(declaim (inline blob))
(defun blob (x y z w h d material &optional (yaw 0.0) (glow 0.0))
  "A smooth ellipsoid, placed like BOX."
  (lw-ellipsoid (float x 1.0) (float y 1.0) (float z 1.0) (float w 1.0) (float h 1.0) (float d 1.0)
                (float yaw 1.0) material (float glow 1.0)))

(defun water-surface (x y z w d &key (swell 0.02) (opacity 1.0) breaking (material 29))
  "A rippling water surface over a W x D patch centred at X Y Z."
  (lw-water (float x 1.0) (float y 1.0) (float z 1.0) (float w 1.0) (float swell 1.0) (float d 1.0)
            (if breaking 1 0) material (float opacity 1.0)))

