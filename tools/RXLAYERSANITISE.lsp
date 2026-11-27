;;; RXLAYERSANITISE.LSP
;;; Rename every layer in the current drawing so its name contains only
;;; ASCII letters, digits, space, "_", "-" and "$".
;;;
;;; Any other character becomes "_". Leading/trailing spaces are trimmed.
;;; Collisions are resolved case-insensitively with _2, _3, ...
;;;
;;; ActiveX-free: uses tblnext and the -RENAME command, so it runs under
;;; AutoCAD, AutoCAD LT with AutoLISP, and accoreconsole.
;;;
;;; Command: RXSANITISELAYERS
;;; Load   : APPLOAD, or (load "RXLAYERSANITISE.lsp")

(defun rx:allowed-code (code)
  (or (and (<= 65 code) (<= code 90))        ; A-Z
      (and (<= 97 code) (<= code 122))       ; a-z
      (and (<= 48 code) (<= code 57))        ; 0-9
      (or (= code 32)                        ; space
          (= code 95)                        ; _
          (= code 45)                        ; -
          (= code 36))))                     ; $

(defun rx:trim (text)
  (while (and (> (strlen text) 0) (= " " (substr text 1 1)))
    (setq text (substr text 2)))
  (while (and (> (strlen text) 0) (= " " (substr text (strlen text) 1)))
    (setq text (substr text 1 (1- (strlen text)))))
  (if (= text "") "_" text))

(defun rx:sanitise (name / out code)
  (setq out "")
  (foreach code (vl-string->list name)
    (setq out
      (strcat out
        (if (rx:allowed-code code)
          (chr code)
          "_"))))
  (rx:trim out))

(defun rx:valid-name-p (name / ok code)
  (setq ok (> (strlen name) 0))
  (if ok
    (progn
      (foreach code (vl-string->list name)
        (if (not (rx:allowed-code code))
          (setq ok nil)))
      (if (and ok
               (or (= " " (substr name 1 1))
                   (= " " (substr name (strlen name) 1))))
        (setq ok nil))))
  ok)

(defun rx:unique-name (base used / index candidate)
  (setq index 1
        candidate base)
  (while (member (strcase candidate T) used)
    (setq index (1+ index))
    (setq candidate (strcat base "_" (itoa index))))
  candidate)

(defun rx:layer-names ( / data result)
  (setq data (tblnext "LAYER" T)
        result '())
  (while data
    (setq result (cons (cdr (assoc 2 data)) result))
    (setq data (tblnext "LAYER")))
  (reverse result))

(defun rx:rename-layer (old-name new-name / )
  ;; -RENAME is used instead of vla-put-Name so this works headlessly.
  (command "_.-RENAME" "_Layer" old-name new-name)
  (and (tblobjname "LAYER" new-name)
       (not (tblobjname "LAYER" old-name))))

(defun c:RXSANITISELAYERS
       ( / used todo plan old-name new-name renamed failed)
  (setq used '()
        todo '()
        plan '()
        renamed 0
        failed '())

  (foreach old-name (rx:layer-names)
    (if (rx:valid-name-p old-name)
      (setq used (cons (strcase old-name T) used))
      (setq todo (cons old-name todo))))

  (foreach old-name (reverse todo)
    (setq new-name (rx:unique-name (rx:sanitise old-name) used))
    (setq used (cons (strcase new-name T) used))
    (setq plan (cons (cons old-name new-name) plan)))

  (command "_.UNDO" "_Begin")
  (foreach pair (reverse plan)
    (setq old-name (car pair)
          new-name (cdr pair))
    (if (rx:rename-layer old-name new-name)
      (progn
        (setq renamed (1+ renamed))
        (princ (strcat "\n  " old-name "  ->  " new-name)))
      (setq failed (cons old-name failed))))
  (command "_.UNDO" "_End")

  (princ
    (strcat "\nRXSANITISELAYERS: "
            (itoa renamed) " renamed, "
            (itoa (length failed)) " failed."))
  (foreach name (reverse failed)
    (princ (strcat "\n  FAILED (left unchanged): " name)))
  (princ))
