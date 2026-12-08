;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

(in-package #:low-water)

;;; Shared by both platforms (src/native.lisp over the C library, and the
;;; pure-Lisp src/pure/platform.lisp): input bits and drawing helpers.

;;; Every platform entry point is called out of line, so the compiled scene, HUD
;;; and desktop code works unchanged over either platform.
(declaim (notinline lw-open lw-close lw-poll lw-capture-mouse lw-window-events lw-print-graphics-info lw-mouse-x lw-mouse-y lw-width lw-height lw-set-render-scale lw-begin lw-light lw-box lw-ellipsoid lw-water lw-set-breaker lw-begin-weapon lw-end-weapon lw-end-scene lw-hud-begin lw-hud-end lw-hud-rect lw-hud-gradient lw-hud-text lw-read-pixel lw-scene-ok lw-screenshot lw-finish-drawing lw-present lw-ticks-ns lw-delay-ns lw-audio-queued lw-audio-push ))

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

