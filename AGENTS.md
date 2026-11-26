# AGENTS.md

## What this repo is

A single Dynamo graph, `00.00 DXF-to-Revit Conversion.dyn`. There is no
package, build, test suite, lint config, or CI. All conversion
logic lives in one embedded Python node (PythonNet3/CPython3), not in the
visible graph wiring: 4 input nodes -> Python node `Nodes[0].Code` -> Watch.
Editing node connections changes almost nothing; edit the Python code.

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
- Preserve the Dynamo input order: `IN[0]` template `.rte`, `IN[1]` DXF
  folder, `IN[2]` output folder, `IN[3]` master price lookup CSV.

## Runtime requirements (hardcoded names)

- Revit 2027 + Dynamo 4.0.2 + CPython3, with a Revit project already open
  (uses `DocumentManager.Instance.CurrentDBDocument`).
- Template must contain level `Floor Level`; non-template floor plans
  `Floor Plan`, `Price Zones`, `Stand Plots`; wall types `Open Wall - RX`
  and `Closed Wall - RX`.
- Each input DXF must be ASCII, declare `$INSUNITS` (0/unitless is rejected),
  have wall polylines on `Expo_BoothOutline`, and `TEXT` entities on
  `Expo_BoothNumber` (required; one room per text entity).
- Each DXF expects a sidecar `<same basename>.csv` in the same folder:
  required `Number` column matched to `Room.Number`; every other header is
  a room parameter name.
- The master lookup CSV requires `Current` and `New` columns, mapped into
  the `Product Code` parameter. Conflicting or half-empty rows abort setup.
- Units: Revit API is internal feet. Metric constants are metres converted
  with `UnitUtils`; geometry and `Custom Area` values are square feet.
  Undersized 1x1 ft stands are expanded to 2x2 ft geometry while `Custom
  Area` is kept at 1.0 sq ft.

## Running and output

- There is no way to test without Revit. To verify, open Revit, load the
  `.dyn` in Dynamo, set the four inputs, and run. A syntax-only check:
  extract the code and run `python3 -m py_compile` (imports won't execute).
- Writes `<dxf basename>.rvt` plus `DXF_to_RVT_<timestamp>.log` and
  `conversion_issues_<date>_<HHMM>.csv` to the output folder.
- All `.dxf` files in the input folder are processed sorted
  case-insensitively. A per-file failure is logged and the batch continues;
  setup errors (bad template/lookup/output) abort the batch.
- Pipeline order: walls from `Expo_BoothOutline` -> rooms numbered from
  `Expo_BoothNumber` -> room tags -> sidecar CSV parameters -> re-apply
  small-square `Custom Area` -> reclassify walls to `Closed Wall - RX`
  where rooms exist on both sides -> DXF layer visibility -> save/close.
- Input defaults in the graph are generic `C:\Path\To\...` placeholders.
  Set all four inputs at run time; never commit real or company paths.
