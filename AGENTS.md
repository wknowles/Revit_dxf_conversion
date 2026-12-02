# AGENTS.md

## What this repo is

A Dynamo graph, `00.00 DXF-to-Revit Conversion.dyn`, plus the AutoCAD batch
tool `tools/RX_BATCH.lsp`. There is no package, build, test suite, lint
config, or CI. All conversion logic lives in one embedded Python node
(PythonNet3/CPython3), not in the visible graph wiring: 4 input nodes ->
Python node `Nodes[0].Code` -> Watch. Editing node connections changes almost
nothing; edit the Python code.

`*.dwg`, `*.dxf`, `*.cad.csv`, `*.rvt`, logs and QA CSVs are gitignored;
sample drawings and generated output stay local.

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
  folder (DWG + `.cad.csv` manifests), `IN[2]` output folder, `IN[3]` master
  price lookup CSV (the `Master Price Zones` input node).

## Runtime requirements (hardcoded names)

- Revit 2027 + Dynamo 4.0.2 + CPython3, with a Revit project already open
  (uses `DocumentManager.Instance.CurrentDBDocument`).
- Template must contain level `Floor Level`; non-template floor plans
  `Floor Plan`, `Price Zones`, `Stand Plots`; wall types `Open Wall - RX`
  and `Closed Wall - RX`.
- The input folder contains one `<name>.dwg` per drawing and a
  `<name>.cad.csv` manifest with the same stem in the same folder, written by
  `tools/RX_BATCH.lsp`. The DWG is linked into Revit and supplies the CAD
  geometry and layer names. The manifest supplies the drawing units
  (`INSUNITS`), extents, the used layer names and one row per
  `Expo_BoothNumber` stand label. It is never imported into Revit.
- A DWG without a manifest fails that drawing before any Revit work starts
  (per-file failure, batch continues).
- After linking, the script audits the link: every layer in the manifest is
  compared with the categories Revit created. Non-ASCII names are logged;
  missing layers are logged, and more than 5 and 10% of used layers missing
  aborts that drawing. This layer audit is the pairing check.
- The manifest's extents (scaled by its units) are compared with the link
  bounding box for information only. They can be stale, exclude objects, or
  include 3D content, so a difference only warns and never aborts.
- The link is moved to `Floor Level` plus
  `LINKED_CAD_LEVEL_OFFSET_MILLIMETRES` (default 10 mm) so a floor slab at
  the same elevation cannot hide the underlay.
- The DWG is linked rather than imported, so each RVT references the DWG
  path. Moving or deleting the input folder breaks the underlay.
  `IMPORT_MODE` is `"link"`; the code also supports `"import"` but the
  workflow assumes a link. Existing RVTs are overwritten.
- `INSUNITS` must be set in the DWG (0/unitless is rejected; the manifest
  carries the value). The DWG must have wall geometry on `Expo_BoothOutline`
  and stand labels on `Expo_BoothNumber` (required; one room per label).
  Labels may be model-space `TEXT`/`MTEXT`, block attributes, or text inside
  a block definition; nested block text is reported but not collected.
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

## DWG preparation (`tools/RX_BATCH.lsp`)

One file, one command. `APPLOAD tools/RX_BATCH.lsp`, type `RXBATCH`, give the
folder that directly contains the `.dwg` files. It writes `rx_batch.scr` in
that folder; run `SCRIPT` and choose it. Start from a new, unmodified drawing
so the first `OPEN` does not prompt to save.

For every DWG the batch:

1. runs `AUDIT` and fixes errors,
2. renames layers to ASCII (allowed characters are `A-Z a-z 0-9`, space, `_`,
   `-` and `$`; anything else becomes `_`, and collisions get `_2`, `_3`, ...),
3. saves the DWG in place with `QSAVE`,
4. writes `<name>.cad.csv` beside it.

The CSV carries the data the graph cannot read from a linked DWG: `units`
(`INSUNITS`), `extmin`/`extmax`, the `layer` names used by objects, and one
`booth` row per stand label with its X/Y. Stand labels come from `TEXT` and
`MTEXT` on `Expo_BoothNumber` in model space, from block attributes (an
attribute counts when either it or its insert is on `Expo_BoothNumber`), and
from `TEXT`/`MTEXT` inside block definitions placed through each insert's
position, scale and rotation. Stand text nested inside a block that is itself
inside a block is reported but not collected.

`QSAVE` overwrites the source DWG; replace it with `SAVEAS` if the originals
must be kept.

The batch is a generated script rather than a loop inside the LISP because
each opened drawing gets its own AutoLISP namespace: the functions loaded for
one drawing are gone after `_.OPEN`, so the script re-loads this file once per
drawing and runs `RX:PROCESS-CURRENT`. A failing drawing prints `RX ERROR:`
and the batch continues; a dirty drawing is saved before `_.CLOSE` so the
close prompt cannot swallow the next script line.

The layer sanitiser is also available on its own: `APPLOAD` the file and run
`RXSANITISELAYERS` in any drawing. It uses `tblnext` and `-RENAME`, not
ActiveX. `rx_batch.scr` is generated in the DWG folder and is not tracked.

## Running and output

- Revit behaviour can only be verified in Revit. Syntax is checked with
  `python3 -m py_compile`, and the pure manifest-parsing and geometry
  functions can be exercised against a sample `.cad.csv` outside Revit.
- Writes `<dwg basename>.rvt` plus `DXF_to_RVT_<timestamp>.log` and
  `conversion_issues_<date>_<HHMM>.csv` to the output folder.
- All `.dwg` files in the input folder are processed sorted
  case-insensitively. A per-file failure is logged and the batch continues;
  setup errors (bad template/lookup/output) abort the batch.
- Pipeline order: link DWG -> layer audit -> extent sanity check (warning)
  -> align the link to Floor Level -> walls from `Expo_BoothOutline` ->
  rooms numbered from the manifest stand labels -> room tags -> sidecar CSV
  parameters -> re-apply small-square `Custom Area` -> reclassify walls
  (bisected) -> show the CAD link in floor plans and 3D views (hiding
  `Expo_*`) -> save/close.
- The issues CSV only contains drawings whose RVT was saved; failures
  appear in the log and QA summary. `qa_status` and `qa_notes` are blank
  placeholders for manual review.
- Input defaults in the graph are generic `C:\Path\To\...` placeholders.
  Set all four inputs at run time; never commit real or company paths.
