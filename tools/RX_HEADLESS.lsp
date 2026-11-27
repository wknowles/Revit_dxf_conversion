;;; RX_HEADLESS.lsp
;;; Convert a drawing: audit -> rename non-ASCII layers -> save DWG ->
;;; export a DXF twin.
;;;
;;; Three ways to run, none of which needs PowerShell:
;;;
;;;   1. Manually in AutoCAD:
;;;        APPLOAD this file, open a DWG, type RXCONVERTONE.
;;;
;;;   2. Folder batch inside AutoCAD:
;;;        APPLOAD this file, type RXWRITESCR, give the DWG folder and the
;;;        folder containing RX_HEADLESS.lsp, then run SCRIPT and pick the
;;;        generated rx_batch.scr.
;;;
;;;   3. Headless with accoreconsole (one drawing per process):
;;;        accoreconsole.exe /i "drawing.dwg" /s "rx_convert_one.scr"
;;;      convert-folder.ps1 loops a folder when PowerShell is allowed.
;;;
;;; QSAVE overwrites the source DWG. If you want to keep the originals,
;;; replace QSAVE with SAVEAS to an output folder.

;; Folder that contains RXLAYERSANITISE.lsp and RX_HEADLESS.lsp.
;; Best effort: use the folder this file was found in; otherwise edit this.
(if (not *rx-tools-dir*)
  (setq *rx-tools-dir*
    (if (findfile "RX_HEADLESS.lsp")
      (strcat (vl-filename-directory (findfile "RX_HEADLESS.lsp")) "/")
      "C:/tools/")))

(defun rx:dxf-path ( / )
  (strcat (getvar "DWGPREFIX")
          (vl-filename-base (getvar "DWGNAME"))
          ".dxf"))

(defun rx:load-sanitiser ( / path)
  (setq path (strcat *rx-tools-dir* "RXLAYERSANITISE.lsp"))
  (if (findfile path)
    (progn
      (load path)
      T)
    (progn
      (princ
        (strcat "\nRX: sanitiser not found, layer names left as-is: "
                path))
      nil)))

(defun RX:CONVERT-ONE ( / dxf)
  (setvar "FILEDIA" 0)
  (setvar "CMDDIA" 0)

  ;; 1. Audit and fix the drawing.
  (command "_.AUDIT" "_Yes")

  ;; 2. Rename non-ASCII layer names (Revit may not display such layers).
  (if (rx:load-sanitiser)
    (c:RXSANITISELAYERS))

  ;; 3. Save the audited/renamed DWG in place.
  (command "_.QSAVE")

  ;; 4. Export the DXF twin next to the DWG. Accept the accuracy default so
  ;;    DXFOUT writes immediately; the version is the current default
  ;;    (usually the AutoCAD release format). The graph accepts any R2000+.
  (setq dxf (rx:dxf-path))
  (if (findfile dxf)
    (vl-file-delete dxf))
  (princ (strcat "\nRX: writing DXF " dxf))
  (command "_.DXFOUT" dxf "")

  (if (findfile dxf)
    (princ (strcat "\nRX:CONVERT-ONE wrote " dxf))
    (princ (strcat "\nRX:CONVERT-ONE: DXFOUT did not produce " dxf
                   " - check the DXFOUT prompt sequence")))
  (princ))

;; Typing a bare function name at the command line does nothing; this makes
;; the same work available as a real command.
(defun c:RXCONVERTONE ( / )
  (RX:CONVERT-ONE))

;; ---------------------------------------------------------------------------
;; Folder batch without PowerShell
;; ---------------------------------------------------------------------------
;; RXWRITESCR asks for the DWG folder and the tools folder, then writes
;; <dwg folder>\rx_batch.scr. Run SCRIPT and choose that file. AutoCAD then
;; opens each DWG, runs RX:CONVERT-ONE and closes it. Start from a new,
;; unmodified drawing so the first OPEN does not prompt to save.

(defun rx:folder-with-slash (folder / last)
  (setq folder (vl-string-trim " \"\t" folder))
  (if (= folder "")
    folder
    (progn
      (setq last (substr folder (strlen folder) 1))
      (if (or (= last "\\") (= last "/"))
        folder
        (strcat folder "\\")))))

(defun rx:lisp-path (path)
  (vl-string-translate "\\" "/" path))

(defun c:RXWRITESCR ( / folder files tools load-path script handle name)
  (setq folder (getstring T "\nFolder containing DWG files: "))
  (if folder
    (setq folder (rx:folder-with-slash folder))
    (setq folder ""))

  ;; Each opened drawing has its own Lisp namespace, so the tools folder has
  ;; to be baked into the script. Ask now, defaulting to the current value.
  (setq tools
    (getstring T
      (strcat "\nFolder containing RX_HEADLESS.lsp <"
              *rx-tools-dir* ">: ")))
  (if (and tools (/= tools ""))
    (setq *rx-tools-dir* (rx:folder-with-slash tools)))

  (setq load-path (strcat *rx-tools-dir* "RX_HEADLESS.lsp"))

  (cond
    ((= folder "")
      (princ "\nNo DWG folder given."))

    ((not (findfile load-path))
      (princ
        (strcat "\nRXWRITESCR: cannot find " load-path
                "\nNothing written. Run it again with the folder"
                " that contains RX_HEADLESS.lsp.")))

    (T
      (setq files (vl-directory-files folder "*.dwg"))
      (if (not files)
        (princ (strcat "\nNo DWG files found in " folder))
        (progn
          (setq files
            (vl-sort files
              '(lambda (a b) (< (strcase a) (strcase b)))))
          (setq script (strcat folder "rx_batch.scr"))
          (setq handle (open script "w"))
          (if (not handle)
            (princ (strcat "\nCould not write " script))
            (progn
              (write-line "FILEDIA" handle)
              (write-line "0" handle)
              (write-line "CMDDIA" handle)
              (write-line "0" handle)
              (foreach name files
                (write-line "_.OPEN" handle)
                (write-line (strcat "\"" folder name "\"") handle)
                (write-line
                  (strcat "(setq *rx-tools-dir* \""
                          (rx:lisp-path *rx-tools-dir*)
                          "\")")
                  handle)
                (write-line
                  (strcat
                    "(setq *rx-result* (vl-catch-all-apply (quote (lambda ()"
                    " (load \""
                    (rx:lisp-path load-path)
                    "\") (RX:CONVERT-ONE)))))")
                  handle)
                (write-line
                  "(if (vl-catch-all-error-p *rx-result*) (princ (strcat \"\\nRX ERROR: \" (vl-catch-all-error-message *rx-result*))))"
                  handle)
                (write-line "_.CLOSE" handle))
              (write-line "FILEDIA" handle)
              (write-line "1" handle)
              (write-line "CMDDIA" handle)
              (write-line "1" handle)
              (close handle)
              (princ
                (strcat "\nWrote " script
                        " for " (itoa (length files)) " drawing(s)."
                        "\nTools folder: " (rx:lisp-path *rx-tools-dir*)
                        "\nNow run SCRIPT and choose that file."))))))))

  (princ))

