# AGENTS.md

## What this repo is

A Dynamo graph, `00.00 DXF-to-Revit Conversion.dyn`, plus AutoCAD helper
scripts in `tools/`. There is no package, build, test suite, lint config, or
CI. All conversion logic lives in one embedded Python node
(PythonNet3/CPython3), not in the visible graph wiring: 4 input nodes ->
Python node `Nodes[0].Code` -> Watch. Editing node connections changes almost
nothing; edit the Python code.

`*.dwg`, `*.dxf`, `*.rvt`, logs and QA CSVs are gitignored; sample drawings
and generated output stay local.

## Editing the .dyn

- The `.dyn` is CRLF JSON. Extract `Nodes[0].Code` with Python `json`, edit
  it as normal Python, then write it back. Do not hand-edit the escaped
  string in place.
- Preserve CRLF and verify with `python3 -m json.tool` after every change.
- Keep `OUT = main()` at module scope. Dynamo does not run
  `if __name__ == "__main__"`.
- `BatchFailuresPreprocessor.__namespace__` must remain unique per run
  (`uuid4`); PythonNet3 raises a duplicate-type error if the graph is run
  twice in one session.
- Revit 2027 `ElementId` uses `.Value`, not `.IntegerValue`. Use the existing
  helpers instead of reading either directly.
- Preserve the Dynamo input order: `IN[0]` template `.rte`, `IN[1]` input
  folder (DWG + DXF twins), `IN[2]` output folder, `IN[3]` master price
  lookup CSV (the `Master Price Zones` input node).

## Runtime requirements (hardcoded names)

- Revit 2027 + Dynamo 4.0.2 + CPython3, with a Revit project already open
  (uses `DocumentManager.Instance.CurrentDBDocument`).
- Template must contain level `Floor Level`; non-template floor plans
  `Floor Plan`, `Price Zones`, `Stand Plots`; wall types `Open Wall - RX`
  and `Closed Wall - RX`.
- The input folder contains one `<name>.dwg` per drawing and a
  `<name>.dxf` twin with the same stem in the same folder (stem matching is
  case-insensitive). The DWG is linked into Revit and supplies the CAD
  geometry and layer names. The DXF is parsed as text only and supplies
  `$INSUNITS`, `$EXTMIN`/`$EXTMAX`, the used layer names and the
  `Expo_BoothNumber` `TEXT` records. The DXF is never imported into Revit,
  so its layer names may contain any characters.
- A DWG without a DXF twin, or with a twin meaningfully older than the DWG
  (more than `DXF_TWIN_MTIME_MARGIN_SECONDS`, to absorb copy order), fails
  that drawing before any Revit work starts (per-file failure, batch
  continues).
- After linking, the script audits the link: every layer used by the DXF is
  compared with the categories Revit created. Non-ASCII names are logged;
  missing layers are logged, and more than 5 and 10% of used layers missing
  aborts that drawing. This layer audit is the pairing check.
- The DXF's `$EXTMIN`/`$EXTMAX` (scaled by `$INSUNITS`) is compared with the
  link bounding box for information only. That metadata can be stale, exclude
  objects, or include 3D content, so a difference only warns and never
  aborts.
- The link is moved to `Floor Level` plus
  `LINKED_CAD_LEVEL_OFFSET_MILLIMETRES` (default 10 mm) so a floor slab at
  the same elevation cannot hide the underlay.
- The DWG is linked rather than imported, so each RVT references the DWG
  path. Moving or deleting the input folder breaks the underlay.
  `IMPORT_MODE` is `"link"`; the code also supports `"import"` but the
  workflow assumes a link. Existing RVTs are overwritten.
- `$INSUNITS` is required in the DXF (0/unitless is rejected). The DWG must
  have wall geometry on `Expo_BoothOutline` and `TEXT` entities on
  `Expo_BoothNumber` (required; one room per text entity).
- The sidecar `<same stem>.csv` is optional. If present, its required
  `Number` column is matched to `Room.Number` and every other header is a
  room parameter name. If absent, the step is skipped with one informational
  log line and no QA issue.
- The master lookup CSV requires `Current` and `New` columns, mapped into
  the `Product Code` parameter. Conflicting or half-empty rows abort setup.
- Units: Revit API is internal feet. Metric constants are metres converted
  with `UnitUtils`; geometry and `Custom Area` values are square feet.
  Undersized 1x1 ft stands are expanded to 2x2 ft geometry while `Custom
  Area` is kept at 1.0 sq ft.
- Wall creation and open/closed classification are failure-isolated. A wall
  that Revit refuses to create or retype is skipped and named in the log;
  the drawing still saves its RVT.

## Headless DWG preparation (optional)

Pick whichever route your machine allows; none of them needs PowerShell.

**In AutoCAD, one drawing at a time.** `APPLOAD tools/RX_HEADLESS.lsp`, open a
DWG, run `RXCONVERTONE`.

**In AutoCAD, whole folder.** `APPLOAD tools/RX_HEADLESS.lsp`, run
`RXWRITESCR`. It asks for the DWG folder and the folder containing
`RX_HEADLESS.lsp`, then writes `rx_batch.scr` in the DWG folder. Run
`SCRIPT`, choose that file, and AutoCAD opens each DWG, runs
`RX:CONVERT-ONE` and closes it. Start from a new, unmodified drawing so the
first `OPEN` does not prompt to save. `RXWRITESCR` is non-recursive: point it
at the folder that directly contains the `.dwg` files. Each opened drawing
loads `RX_HEADLESS.lsp` from the tools folder you gave it, so the batch fails
loudly with `RX ERROR:` if that path is wrong.

**Headless with accoreconsole.** `tools/convert-folder.ps1` loops
`accoreconsole.exe` over a folder when PowerShell is allowed. For one file:
`accoreconsole.exe /i "drawing.dwg" /s "tools/rx_convert_one.scr"`.

Each route runs `tools/RX_HEADLESS.lsp`:

1. `AUDIT` and fix errors,
2. rename layers to ASCII with `tools/RXLAYERSANITISE.lsp` (allowed
   characters are `A-Z a-z 0-9`, space, `_`, `-` and `$`; anything else
   becomes `_`, and collisions get `_2`, `_3`, ...),
3. save the DWG in place with `QSAVE`,
4. export a DXF twin beside it (current `DXFOUT` default version).

That produces the DWG/DXF pair the graph expects, with layer names that
Revit's CAD translator handles. `QSAVE` overwrites the source DWG; replace it
with `SAVEAS` if the originals must be kept. Edit `*rx-tools-dir*` in
`RX_HEADLESS.lsp` and the `(load ...)` path in `rx_convert_one.scr` for your
machine.

`tools/rx_convert_one.scr` is the committed accoreconsole script.
`rx_batch.scr` is generated by `RXWRITESCR` in the DWG folder and is not
tracked.

The sanitiser is also loadable in AutoCAD with `APPLOAD` followed by
`RXSANITISELAYERS`. It uses `tblnext` and `-RENAME`, not ActiveX.

## Running and output

- Revit behaviour can only be verified in Revit. Syntax is checked with
  `python3 -m py_compile`, and the pure DXF parsing/geometry functions can be
  exercised against a sample `.dxf` outside Revit.
- Writes `<dwg basename>.rvt` plus `DXF_to_RVT_<timestamp>.log` and
  `conversion_issues_<date>_<HHMM>.csv` to the output folder.
- All `.dwg` files in the input folder are processed sorted
  case-insensitively. A per-file failure is logged and the batch continues;
  setup errors (bad template/lookup/output) abort the batch.
- Pipeline order: link DWG -> layer audit -> extent sanity check (warning)
  -> align the link to Floor Level -> walls from `Expo_BoothOutline` ->
  rooms numbered from `Expo_BoothNumber` -> room tags -> sidecar CSV
  parameters -> re-apply small-square `Custom Area` -> reclassify walls
  (bisected) -> show the CAD link in floor plans and 3D views (hiding
  `Expo_*`) -> save/close.
- The issues CSV only contains drawings whose RVT was saved; failures
  appear in the log and QA summary. `qa_status` and `qa_notes` are blank
  placeholders for manual review.
- Input defaults in the graph are generic `C:\Path\To\...` placeholders.
  Set all four inputs at run time; never commit real or company paths.
