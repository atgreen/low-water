(load (merge-pathnames "../bootstrap.lisp" *load-truename*))
(load-low-water-system "low-water")
(in-package #:low-water)

(defun write-little-endian (stream number bytes)
  (dotimes (i bytes)
    (write-byte (ldb (byte 8 (* i 8)) number) stream)))

(defun write-wave-tag (stream tag)
  (loop for character across tag do (write-byte (char-code character) stream)))

(defun write-stem (pathname samples)
  (ensure-directories-exist pathname)
  (with-open-file (stream pathname :direction :output :if-exists :supersede
                                   :element-type '(unsigned-byte 8))
    (let ((bytes (* 2 (length samples))))
      (write-wave-tag stream "RIFF")
      (write-little-endian stream (+ 36 bytes) 4)
      (write-wave-tag stream "WAVEfmt ")
      (write-little-endian stream 16 4)
      (write-little-endian stream 1 2)
      (write-little-endian stream 1 2)
      (write-little-endian stream +sample-rate+ 4)
      (write-little-endian stream (* 2 +sample-rate+) 4)
      (write-little-endian stream 2 2)
      (write-little-endian stream 16 2)
      (write-wave-tag stream "data")
      (write-little-endian stream bytes 4)
      (loop for sample across samples
            do (write-little-endian stream (round (* sample 32767)) 2)))))

(defun write-score-track (directory id title samples)
  (let* ((track (merge-pathnames (format nil "tracks/~A.toml" id) directory))
         (beats (/ (length samples) +beat-length+)))
    (write-stem (merge-pathnames (format nil "assets/audio/~A.wav" id) directory) samples)
    (ensure-directories-exist track)
    (with-open-file (stream track :direction :output :if-exists :supersede)
      (format stream "id = ~S~%name = ~S~%type = 1~%volume = 1.0~%pan = 0.0~%~%" id title)
      (format stream "[generator]~%type = ~S~%~%[[clips]]~%id = ~S~%name = ~S~%"
              "none" id title)
      (format stream "ctype = 1~%start = 0~%length = ~D~%content_length = ~D~%looped = false~%"
              beats beats)
      (format stream "audio_file = ~S~%audio_rate = ~D~%audio_gain = 1.0~%"
              (format nil "assets/audio/~A.wav" id) +sample-rate+))))

(let* ((directory (uiop:ensure-directory-pathname (first (uiop:command-line-arguments))))
       (project (merge-pathnames "gloopy.toml" directory)))
  (ensure-directories-exist project)
  (with-open-file (stream project :direction :output :if-exists :supersede)
    (format stream "format = ~S~%version = 1~%title = ~S~%bpm = ~D~%swing = 0.5~%"
            "gloopy-composition" "Low Water - Intake" (/ (* 60 +sample-rate+) +beat-length+))
    (loop for (id title) in '(("exploration" "Exploration") ("tension" "Tension") ("combat" "Combat"))
          for samples across (make-stems)
          do (write-score-track directory id title samples)
             (format stream "~%[[tracks]]~%id = ~S~%file = ~S~%" id (format nil "tracks/~A.toml" id))))
  (format t "Wrote aligned intake stems and a Gloopy session to ~A~%" directory))
