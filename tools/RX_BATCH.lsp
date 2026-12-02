;;; RX_BATCH.lsp
;;; Prepare a folder of DWGs for the DWG to RVT Dynamo graph.
;;;
;;; For every DWG in a folder this file:
;;;   1. runs AUDIT and fixes errors
;;;   2. renames layers to ASCII letters, digits, space, "_", "-" and "$"
;;;   3. saves the DWG in place (QSAVE)
;;;   4. writes <name>.cad.csv beside it: the data the graph cannot read from
;;;      a linked DWG, which is units, extents, layer names and stand labels
;;;   5. closes the drawing and moves to the next one
;;;
;;; Run:
;;;   APPLOAD this file, type RXBATCH, give the DWG folder, then run SCRIPT
;;;   and pick the generated rx_batch.scr. Start from a new, unmodified
;;;   drawing so the first OPEN does not prompt to save.
;;;
;;; Why a generated script instead of a loop in here: every drawing in
;;; AutoCAD gets its own AutoLISP namespace, so the functions loaded for one
;;; drawing are gone after _.OPEN. The script re-loads this file once per
;;; drawing, which is what makes the batch survive a document switch.
;;;
;;; QSAVE overwrites the source DWG. Copy the folder first if that matters.
;;;
;;; Stand labels are read from TEXT and MTEXT on Expo_BoothNumber in model
;;; space, from block attributes (an attribute counts when either the
;;; attribute or its insert is on Expo_BoothNumber), and from TEXT and MTEXT
;;; inside a block definition, placed through each insert's position, scale
;;; and rotation. Stand text nested inside a block that is itself inside a
;;; block is reported but not collected.

;; ---------------------------------------------------------------------------
;; Settings
;; ---------------------------------------------------------------------------

(setq *rx-booth-layer* "Expo_BoothNumber")
(setq *rx-manifest-suffix* ".cad.csv")
(setq *rx-fix-audit* T)

;; ---------------------------------------------------------------------------
;; Small helpers
;; ---------------------------------------------------------------------------

(defun rx:same-layer (name)
  (and name (= (strcase name) (strcase *rx-booth-layer*))))

(defun rx:folder-slash (folder / last)
  (setq folder (vl-string-trim " \"\t" folder))
  (if (= folder "")
    folder
    (progn
      (setq folder (vl-string-translate "\\" "/" folder))
      (setq last (substr folder (strlen folder) 1))
      (if (= last "/") folder (strcat folder "/")))))

(defun rx:manifest-path ( / )
  (strcat (getvar "DWGPREFIX")
          (vl-filename-base (getvar "DWGNAME"))
          *rx-manifest-suffix*))

(defun rx:num (value / )
  (rtos value 2 6))

;; ---------------------------------------------------------------------------
;; Layer sanitising
;; ---------------------------------------------------------------------------

(defun rx:allowed-code (code)
  (or (and (<= 65 code) (<= code 90))        ; A-Z
      (and (<= 97 code) (<= code 122))       ; a-z
      (and (<= 48 code) (<= code 57))        ; 0-9
      (or (= code 32)                        ; space
          (= code 95)                        ; _
          (= code 45)                        ; -
          (= code 36))))                     ; $

(defun rx:sanitise (name / out code)
  (setq out "")
  (foreach code (vl-string->list name)
    (setq out
      (strcat out
        (if (rx:allowed-code code)
          (chr code)
          "_"))))
  (setq out (vl-string-trim " " out))
  (if (= out "") "_" out))

(defun rx:valid-name-p (name / ok code)
  (setq ok (> (strlen name) 0))
  (if ok
    (foreach code (vl-string->list name)
      (if (not (rx:allowed-code code))
        (setq ok nil))))
  (if (and ok
           (or (= " " (substr name 1 1))
               (= " " (substr name (strlen name) 1))))
    (setq ok nil))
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
  ;; -RENAME is used instead of vla-put-Name so this stays ActiveX-free.
  (command "_.-RENAME" "_Layer" old-name new-name)
  (and (tblobjname "LAYER" new-name)
       (not (tblobjname "LAYER" old-name))))

(defun rx:sanitise-layers ( / used todo plan old-name new-name renamed failed name)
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
  renamed)

(defun c:RXSANITISELAYERS ( / )
  (rx:sanitise-layers)
  (princ))

;; ---------------------------------------------------------------------------
;; Text collection
;; ---------------------------------------------------------------------------

(defun rx:strip-mtext (text / )
  (if text
    (progn
      (setq text (vl-string-translate "{}" "  " text))
      (while (vl-string-search "\\P" text)
        (setq text (vl-string-subst " " "\\P" text)))
      text)))

(defun rx:entity-text (data / text)
  (setq text (cdr (assoc 1 data)))
  (if (= "MTEXT" (cdr (assoc 0 data)))
    (rx:strip-mtext text)
    text))

;; TEXT and MTEXT on the booth layer in model space.
(defun rx:model-text-records ( / sel index entity data point records)
  (setq records '())
  (if (setq sel
            (ssget "_X"
              (list '(0 . "TEXT,MTEXT")
                    (cons 8 *rx-booth-layer*))))
    (progn
      (setq index 0)
      (while (< index (sslength sel))
        (setq entity (ssname sel index)
              data (entget entity))
        (if (/= 1 (cdr (assoc 67 data)))
          (progn
            (setq point (cdr (assoc 10 data)))
            (setq records
              (cons (list (rx:entity-text data)
                          (car point)
                          (cadr point))
                    records))))
        (setq index (1+ index)))))
  records)

;; Attributes attached to block references. The attribute keeps its own
;; position and value, so no transform is needed.
(defun rx:attribute-records
       ( / sel index entity data attribute adata point records insert-layer)
  (setq records '())
  (if (setq sel (ssget "_X" '((0 . "INSERT"))))
    (progn
      (setq index 0)
      (while (< index (sslength sel))
        (setq entity (ssname sel index)
              data (entget entity)
              insert-layer (cdr (assoc 8 data)))
        (setq attribute (entnext entity))
        (while (and attribute
                    (setq adata (entget attribute))
                    (= "ATTRIB" (cdr (assoc 0 adata))))
          (if (or (rx:same-layer (cdr (assoc 8 adata)))
                  (rx:same-layer insert-layer))
            (progn
              (setq point (cdr (assoc 10 adata)))
              (setq records
                (cons (list (cdr (assoc 1 adata))
                            (car point)
                            (cadr point))
                      records))))
          (setq attribute (entnext attribute)))
        (setq index (1+ index)))))
  records)

;; TEXT and MTEXT inside one block definition, in block coordinates.
(defun rx:block-def-text (block-name / record entity data point out)
  (setq out '())
  (if (setq record (tblobjname "BLOCK" block-name))
    (progn
      (setq entity (entnext record))
      (while entity
        (setq data (entget entity))
        (if (and (member (cdr (assoc 0 data)) '("TEXT" "MTEXT"))
                 (rx:same-layer (cdr (assoc 8 data))))
          (progn
            (setq point (cdr (assoc 10 data)))
            (setq out
              (cons (list (rx:entity-text data)
                          (car point)
                          (cadr point))
                    out))))
        (setq entity (entnext entity)))))
  out)

;; Place each block definition's stand text through its insert.
(defun rx:block-insert-records
       ( / sel index entity data name items point sx sy rot records cache
         cached item bx by wx wy)
  (setq records '()
        cache '())
  (if (setq sel (ssget "_X" '((0 . "INSERT"))))
    (progn
      (setq index 0)
      (while (< index (sslength sel))
        (setq entity (ssname sel index)
              data (entget entity)
              name (cdr (assoc 2 data)))
        (if (/= 1 (cdr (assoc 67 data)))
          (progn
            (if (setq cached (assoc name cache))
              (setq items (cdr cached))
              (progn
                (setq items (rx:block-def-text name))
                (setq cache (cons (cons name items) cache))))
            (if items
              (progn
                (setq point (cdr (assoc 10 data)))
                (setq sx (cond ((cdr (assoc 41 data))) (T 1.0)))
                (setq sy (cond ((cdr (assoc 42 data))) (T 1.0)))
                (setq rot (cond ((cdr (assoc 50 data))) (T 0.0)))
                (foreach item items
                  (setq bx (cadr item)
                        by (caddr item))
                  (setq wx
                    (+ (car point)
                       (- (* bx sx (cos rot))
                          (* by sy (sin rot)))))
                  (setq wy
                    (+ (cadr point)
                       (+ (* bx sx (sin rot))
                          (* by sy (cos rot)))))
                  (setq records
                    (cons (list (car item) wx wy) records)))))))
        (setq index (1+ index)))))
  records)

;; Block definitions that contain an insert of another block carrying stand
;; text. Those points need two transforms, so they are reported, not guessed.
(defun rx:nested-block-names ( / data name record entity edata out)
  (setq out '())
  (setq data (tblnext "BLOCK" T))
  (while data
    (setq name (cdr (assoc 2 data)))
    (if (and name
             (not (wcmatch (strcase name) "*MODEL_SPACE*"))
             (not (wcmatch (strcase name) "*PAPER_SPACE*")))
      (progn
        (setq record (tblobjname "BLOCK" name))
        (setq entity (if record (entnext record)))
        (while entity
          (setq edata (entget entity))
          (if (and (= "INSERT" (cdr (assoc 0 edata)))
                   (rx:block-def-text (cdr (assoc 2 edata))))
            (if (not (member name out))
              (setq out (cons name out))))
          (setq entity (entnext entity)))))
    (setq data (tblnext "BLOCK")))
  out)

;; ---------------------------------------------------------------------------
;; The manifest
;; ---------------------------------------------------------------------------

;; One CSV, one record per line:
;;   record,value,x,y
;;   units,4,,
;;   extmin,,0.0,0.0
;;   extmax,,42000.0,28000.0
;;   layer,Expo_BoothNumber,,
;;   booth,A101,1250.0,3400.0
;; It carries only what the graph cannot read from the linked DWG.

(defun rx:csv-escape (text / out index character)
  (setq out ""
        index 1)
  (while (<= index (strlen text))
    (setq character (substr text index 1))
    (setq out
      (strcat out
        (if (= character "\"") "\"\"" character)))
    (setq index (1+ index)))
  out)

(defun rx:csv-field (text / value)
  (setq value (if text (vl-princ-to-string text) ""))
  (if (or (vl-string-search "," value)
          (vl-string-search "\"" value))
    (strcat "\"" (rx:csv-escape value) "\"")
    value))

;; Layer names referenced by objects in the drawing. Under-reporting is safe:
;; the graph only fails when a layer it is told about is missing from the link.
(defun rx:used-layer-names ( / sel index data name out)
  (setq out '()
        index 0)
  (if (setq sel (ssget "_X"))
    (while (< index (sslength sel))
      (setq data (entget (ssname sel index)))
      (setq name (cdr (assoc 8 data)))
      (if (and name (not (member name out)))
        (setq out (cons name out)))
      (setq index (1+ index))))
  (vl-sort out '(lambda (a b) (< (strcase a) (strcase b)))))

(defun rx:write-manifest
       (path / handle units extmin extmax texts attributes blocks records
         name item)
  (setq units (getvar "INSUNITS"))
  (if (= units 0)
    (princ (strcat "\nRX WARNING: INSUNITS is 0 (unitless); "
                   "the graph will reject this drawing.")))

  (setq texts (rx:model-text-records)
        attributes (rx:attribute-records)
        blocks (rx:block-insert-records)
        records (append texts attributes blocks))

  (princ (strcat "\nRX: stand labels "
                 (itoa (length texts)) " text, "
                 (itoa (length attributes)) " attributes, "
                 (itoa (length blocks)) " block text."))

  (setq handle (open path "w"))
  (if (not handle)
    (progn
      (princ (strcat "\nRX ERROR: cannot write " path))
      nil)
    (progn
      (write-line "record,value,x,y" handle)
      (write-line (strcat "units," (itoa units) ",,") handle)

      (setq extmin (getvar "EXTMIN")
            extmax (getvar "EXTMAX"))
      (write-line
        (strcat "extmin,," (rx:num (car extmin)) "," (rx:num (cadr extmin)))
        handle)
      (write-line
        (strcat "extmax,," (rx:num (car extmax)) "," (rx:num (cadr extmax)))
        handle)

      (foreach name (rx:used-layer-names)
        (write-line (strcat "layer," (rx:csv-field name) ",,") handle))

      (foreach item records
        (write-line
          (strcat "booth,"
                  (rx:csv-field (car item)) ","
                  (rx:num (cadr item)) ","
                  (rx:num (caddr item)))
          handle))

      (close handle)
      (princ (strcat "\nRX: wrote " path))
      (length records))))

;; ---------------------------------------------------------------------------
;; One drawing
;; ---------------------------------------------------------------------------

(defun rx:process-current ( / nested)
  (setvar "FILEDIA" 0)
  (setvar "CMDDIA" 0)

  (princ "\nRX: AUDIT")
  (command "_.AUDIT" (if *rx-fix-audit* "_Yes" "_No"))

  (rx:sanitise-layers)
  (command "_.QSAVE")
  (rx:write-manifest (rx:manifest-path))

  (setq nested (rx:nested-block-names))
  (foreach name (reverse nested)
    (princ (strcat "\nRX WARNING: stand text nested inside block '"
                   name "' is not collected.")))
  (princ))

;; ---------------------------------------------------------------------------
;; Folder batch
;; ---------------------------------------------------------------------------

(defun rx:self-path ( / path)
  (setq path (findfile "RX_BATCH.lsp"))
  (if (not path)
    (progn
      (setq path (getstring T "\nFull path to RX_BATCH.lsp: "))
      (if (= path "") (setq path nil))))
  (if path (vl-string-translate "\\" "/" path) nil))

(defun rx:prompt-folder ( / folder)
  (setq folder
    (getstring T
      (strcat "\nFolder containing DWG files <"
              (getvar "DWGPREFIX") ">: ")))
  (if (= folder "")
    (rx:folder-slash (getvar "DWGPREFIX"))
    (rx:folder-slash folder)))

(defun rx:write-script (handle folder files self / name)
  (write-line "FILEDIA" handle)
  (write-line "0" handle)
  (write-line "CMDDIA" handle)
  (write-line "0" handle)
  (foreach name files
    (write-line "_.OPEN" handle)
    (write-line (strcat "\"" folder name "\"") handle)
    (write-line
      (strcat
        "(setq *rx-result* (vl-catch-all-apply (quote (lambda () (load \""
        self
        "\") (rx:process-current)))))")
      handle)
    (write-line
      "(if (vl-catch-all-error-p *rx-result*) (princ (strcat \"\\nRX ERROR: \" (vl-catch-all-error-message *rx-result*))))"
      handle)
    ;; A failed drawing must not leave the database dirty, or _.CLOSE stops
    ;; and asks whether to save, swallowing the next script line.
    (write-line "(if (/= 0 (getvar \"DBMOD\")) (command \"_.QSAVE\"))" handle)
    (write-line "_.CLOSE" handle))
  (write-line "FILEDIA" handle)
  (write-line "1" handle)
  (write-line "CMDDIA" handle)
  (write-line "1" handle))

(defun c:RXBATCH
       ( / folder files self script handle)
  (setq folder (rx:prompt-folder))
  (cond
    ((= folder "")
      (princ "\nNo DWG folder given."))

    ((not (setq files (vl-directory-files folder "*.dwg")))
      (princ (strcat "\nNo DWG files found in " folder)))

    ((not (setq self (rx:self-path)))
      (princ "\nRXBATCH: cannot find RX_BATCH.lsp; nothing written."))

    ((not (setq handle (open (setq script (strcat folder "rx_batch.scr")) "w")))
      (princ (strcat "\nCould not write " script)))

    (T
      (setq files
        (vl-sort files
          '(lambda (a b) (< (strcase a) (strcase b)))))
      (rx:write-script handle folder files self)
      (close handle)
      (princ
        (strcat "\nWrote " script " for " (itoa (length files))
                " drawing(s)."
                "\nNow run SCRIPT and choose that file."))))
  (princ))
