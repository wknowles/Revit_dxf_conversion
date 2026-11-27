;;; RX_HEADLESS.lsp
;;; Convert one drawing per accoreconsole process:
;;;   audit -> rename non-ASCII layers -> save the DWG -> export a 2018 DXF.
;;;
;;; Usage:
;;;   accoreconsole.exe /i "drawing.dwg" /s "rx_convert_one.scr"
;;; See convert-folder.ps1 for the folder loop.
;;;
;;; QSAVE overwrites the source DWG. If you want to keep the originals,
;;; replace QSAVE with SAVEAS to an output folder.

;; Folder that contains RXLAYERSANITISE.lsp. Edit for your machine.
(if (not *rx-tools-dir*)
  (setq *rx-tools-dir* "C:/tools/"))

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

  ;; 4. Export the 2018 DXF twin next to the DWG.
  (setq dxf (rx:dxf-path))
  (if (findfile dxf)
    (vl-file-delete dxf))
  (command "_.DXFOUT" dxf "_Version" "2018")

  (if (findfile dxf)
    (princ (strcat "\nRX:CONVERT-ONE wrote " dxf))
    (princ "\nRX:CONVERT-ONE: DXFOUT did not produce the DXF"))
  (princ))
