# Feature Specification: gdtscad Compiler

**Feature Branch**: `001-gdtscad-compiler`
**Created**: 2026-05-25
**Status**: Draft
**Preset**: poc
**Input**: User description: see [PROMPT.md](../../PROMPT.md) at repo root — a GD&T-style declarative DSL that compiles to OpenSCAD with auto-generated dimensioned drawings.

## Clarifications

### Session 2026-05-25

- Q: How should `polygon` and `polyhedron` primitives encode their point data in YAML? → A: Inline lists. `polygon: { points: [[x,y], ...], extrude_height: <number> }`; `polyhedron: { points: [[x,y,z], ...], faces: [[i,j,k], ...] }`. Direct mirror of OpenSCAD's native arguments, no external file format in v1.
- Q: How should `pattern` parameters be specified per kind? → A: Per-kind sub-keys with strict validation. `radial: { source, count, axis, radius }`, `linear: { source, count, axis, step }`, `grid: { source, rows, cols, spacing: [x, y] }`. Unknown fields rejected at parse time.

## User Scenarios & Testing *(mandatory)*

### User Story 1 — One-command build (Priority: P1)

A developer authoring a parametric part writes a YAML spec describing features (cubes, cylinders, cones, etc.) and the relations between them. They run `gdtscad build path/to/part.spec.yaml` once and get a complete deliverable: the generated `.scad`, a compiled `.stl`, seven view PNGs, seven dimensioned drawing PNGs, and a Markdown dimensions table.

**Why this priority**: This is the entire reason the tool exists. Without it, nothing else matters.

**Independent Test**: Author the `fan-clamp` reference spec from PROMPT.md §Acceptance test (cone + skirt + ears + radial foot pattern + half-cut), run `gdtscad build`, and verify every output listed in the directory tree under PROMPT.md §CLI requirements appears in `build/` with correct content.

**Workflows**: W-DEV-1 (cold build), W-DEV-5 (`--no-stl`), W-DEV-6 (`--view top`).

---

### User Story 2 — Edit-rebuild loop with `--watch` (Priority: P2)

The same developer iterates on dimensions: they change `clamp_height` from 6.5 to 8.0 in the spec, save, and within a few seconds all seven drawings reflect the new value with no manual SCAD edits.

**Why this priority**: Iteration speed is what makes a DSL feel better than hand-writing SCAD. The watcher must include transitively imported spec files (e.g. editing `m5.spec.yaml` re-triggers a build of any spec that imports it).

**Independent Test**: Run `gdtscad build fan-clamp.spec.yaml --watch`, change a parameter in the top spec, observe rebuild. Then change a parameter in an imported spec, observe the same rebuild.

**Workflows**: W-DEV-3 (top-spec edit), W-DEV-4 (imported-spec edit).

---

### User Story 3 — Explicit callout authoring (Priority: P2)

The developer declares typed callouts in the spec (`hole_diameter`, `vertical_total_height`, `distance_between_centers`, etc.) and assigns each to specific views. The compiler computes the numeric value from the resolved spec at compile time — never read from pixels, never authored by hand — and labels the drawing.

**Why this priority**: Hand-authoring dimension numbers is the failure mode this tool exists to prevent. If callout values can drift from the model, the whole drawing is untrustworthy.

**Independent Test**: Author a spec with one callout per supported measurement type. Change a parameter that drives one of them. Verify the drawing's label updates to the new value without any other edits.

**Workflows**: W-DEV-2 (parameter edit propagates to every dependent label).

---

### User Story 4 — External SCAD escape hatch (Priority: P3)

For complex hand-written geometry (a hinge, a thread, a vendor-supplied bracket), the developer references an existing `.scad` module via `external:` with a declared bounding box. The drawing shows that region as a greyed cross-hatched volume labelled "managed by `<file>`" — never callout-numbered.

**Why this priority**: Without this, the DSL hits a wall at the first feature it can't natively describe. With it, the DSL stays useful even for parts that mix declarative and imperative geometry.

**Independent Test**: Author a spec with one external module reference (bbox + file path + attach point). Verify the generated SCAD includes the module instantiation and the drawing renders the bbox region with hatch + label.

**Workflows**: W-DEV-7 (callout-on-external rejection edge); the happy path is covered by an extension to W-DEV-1's fixture in Phase 6.

---

### Edge Cases

For each major flow, the spec defines the expected failure behavior so agents have a reference when they hit ambiguity.

- **Missing OpenSCAD binary**: `openscad` is provided by the Nix devshell and discovered via `$PATH`. If the user runs `gdtscad` outside the devshell and the binary is absent, the CLI exits non-zero with a single line pointing at the flake (`error: 'openscad' not found on PATH — run inside 'nix develop' or install OpenSCAD ≥ 2021.01`).
- **OpenSCAD render failure (e.g. self-intersecting geometry)**: capture `openscad`'s stderr verbatim, write it to `build/openscad.log`, and exit non-zero. The partial `.scad` is preserved so the developer can open it in the GUI.
- **STL not manifold**: the build does not fail (OpenSCAD will still emit an STL), but `gdtscad build` prints a warning line and writes the issue to `build/warnings.log`.
- **Color collision between two feature masks**: detected at color-assignment time, not at mask extraction. The collision-avoidance pass (see FR-040) guarantees pairwise perceptual distance ≥ a fixed threshold; if the palette is exhausted, the build fails with an actionable error naming the colliding features.
- **Callout assigned to a view where the feature is invisible** (e.g. a back-side hole on the `front` view): mask area for that feature on that view is zero → the callout is silently dropped from that view. Dimensions table still lists the callout (with its other views).
- **Imported spec missing or unparseable**: fail with `error: import '<path>' not found from '<importing-file>'` or `error: import '<path>' parse failed: <yaml error>`. Don't render anything.
- **Parameter expression references undefined name**: fail at compile time with `error: parameter '<name>' references undefined '<other>'`. Don't render.
- **Two callouts resolve to the same number** (only relevant if a callout is reused across multiple specs via imports): treat the callout identity as `<spec-path>:<callout-name>` so they remain distinct.
- **`--view <name>` for an unknown view**: list the seven valid view names and exit non-zero.

## Requirements *(mandatory)*

### Functional Requirements

**CLI surface**

- **FR-001**: System MUST expose a single command `gdtscad build <spec-file>` that produces the complete output directory in one invocation.
- **FR-002**: System MUST write all outputs to a sibling directory of the spec file named `build/`, with the exact structure documented in PROMPT.md §CLI requirements (`part.scad`, `part.stl`, `renders/{top,bottom,front,back,left,right,iso}.png`, `drawings/{…}.png`, `dimensions.md`, `colors.json`).
- **FR-003**: System MUST support the flag `--watch` to re-run the build whenever the input spec OR any transitively imported spec is modified.
  - Example: top-level `fan-clamp.spec.yaml` imports `m5.spec.yaml`. Editing either file triggers a single rebuild.
- **FR-004**: System MUST support `--view <name>` to generate only one of the seven views (`top|bottom|front|back|left|right|iso`); unknown names exit non-zero with the list of valid names.
- **FR-005**: System MUST support `--no-stl` to skip STL export for faster iteration.
- **FR-006**: System MUST support `--debug` to emit intermediate JSON dumps of the resolved spec (`build/debug/resolved-spec.json`, `build/debug/feature-graph.json`).
- **FR-007**: System MUST discover the OpenSCAD binary from `$PATH` only. If absent, fail with the error message from "Edge Cases" above.

**Spec language — primitives**

- **FR-010**: Spec MUST support these primitive feature types, each centered on the origin by default:
  - `cube` with `x, y, z` dimensions
  - `cylinder` with `d` (or `d1` + `d2`) and `h`, centered on the z-axis and centered in z
  - `cone` with `d_large`, `d_small`, `h` (explicit "tapered cylinder")
  - `sphere` with `d`
  - `polygon` with `points: [[x, y], ...]` and `extrude_height: <number>`; compiled to `linear_extrude(<h>) polygon([…])`
  - `polyhedron` with `points: [[x, y, z], ...]` and `faces: [[i, j, k], ...]` (escape hatch for arbitrary geometry)
- **FR-011**: Each primitive MUST be assigned a unique user-supplied name within its spec's namespace; the name is used for callouts, color assignment, and relations.

**Spec language — composition**

- **FR-012**: Spec MUST support `union`, `difference`, and `intersection` of named features, producing new named features.
- **FR-013**: Spec MUST support `pattern` operations with per-kind sub-keys; unknown fields for a given kind are rejected at parse time.
  - `radial: { source: <feature>, count: <int>, axis: x|y|z, radius: <number> }` — N copies arranged around `axis` at the given radius
  - `linear: { source: <feature>, count: <int>, axis: x|y|z, step: <number> }` — N copies stepped along `axis`
  - `grid: { source: <feature>, rows: <int>, cols: <int>, spacing: [x, y] }` — rows × cols copies in the XY plane

**Spec language — positioning relations** (declarative, no transform stacks)

- **FR-014**: Spec MUST support the following positioning relations:
  - `at: [x, y, z]` — absolute position from origin
  - `coaxial_with: <feature>` — share axis
  - `concentric_with: <feature>`
  - `offset_from: { feature, axis, distance }`
  - `on_face_of: { feature, face }` where face is one of `top|bottom|+x|-x|+y|-y`
  - `mirrored: { feature, plane }` where plane is one of `xy|yz|xz`
- **FR-015**: Spec MUST support orientation overrides: `axis: x|y|z` (default `z` for cylinders/cones) and `rotate: [rx, ry, rz]` as a last resort.

**Spec language — external modules**

- **FR-016**: Spec MUST support an `external:` block referencing a user-supplied `.scad` file, with `module`, `params`, `attach: { at, orient }`, and a required `bbox: [x, y, z]`. The generated SCAD instantiates the module; the drawing renders the bbox region greyed and cross-hatched, labelled "managed by `<file>`" (see FR-035).

**Spec language — imports and parameters**

- **FR-017**: Spec MUST support `imports: [<other.spec.yaml>, …]` resolving each path relative to the importing file. Imported parameters and features are available under a namespace derived from the imported spec's file stem.
- **FR-018**: Spec MUST support a `parameters:` block whose entries are either literal numbers or expression strings. Expressions consist of: literal numbers, parameter name references (any name defined in `parameters:` or an imported spec's `<stem>.<name>`), the four arithmetic operators `+ - * /`, unary minus, and parentheses. No function calls (no `sqrt`, `min`, `max`, `sin`, etc.) in v1 — keeps the grammar trivial and the evaluator pure. Expressions are evaluated at compile time; circular references fail with a clear error.
- **FR-019**: All resolved parameter values MUST appear as `name = value;` lines at the top of the generated SCAD for debuggability.

**Callout language**

- **FR-020**: Spec MUST support an explicit `callouts:` block. The compiler does NOT auto-detect callouts. Each callout has a `type`, a `target` (one or two feature references), an optional `views:` list (default: auto-select based on type per FR-024), an optional `label_position` override (2D image coordinates), and a `value` field that MUST be left empty in the spec and is filled by the compiler.
- **FR-021**: Spec MUST support these callout types:
  - `vertical_total_height` (target: feature) → z-extent
  - `horizontal_total_width` (target: feature, axis required) → x or y extent
  - `distance_between_centers` (targets: feature_a, feature_b, optional `axis: x|y|z|euclidean`, default `euclidean`) — distance between the two features' centroids
  - `distance_between_faces` (targets: feature_a.face, feature_b.face)
  - `hole_diameter` (target: feature) — cylindrical hole
  - `hole_depth` (target: feature) — cylindrical hole
  - `outer_diameter` (target: feature)
  - `inner_diameter` (target: feature)
  - `cube_dimension` (targets: feature, axis) — x/y/z extent of a cube
  - `radius_of_pattern` (target: feature) — radial pattern
  - `angle_between_features` (targets: feature_a, feature_b)
  - `thread_diameter` (target: feature) — informational, not modeled
- **FR-022**: System MUST compute each callout's numeric `value` from the resolved spec at compile time (never from pixels, never hand-authored), and MUST include the unit (mm for lengths, degrees for angles).
- **FR-023**: System MUST number callouts **globally** across all views — `[N]` for a given callout is the same `N` on every view it appears on, and the dimensions table has one row per callout. Numbering starts at `[1]` and increments in declaration order.
- **FR-024**: For each callout type, the system MUST have a deterministic default set of views. The spec's `views:` field overrides the default. Default mapping:

  | Callout type | Default views |
  |---|---|
  | `vertical_total_height` | `front`, `left` |
  | `horizontal_total_width` | depends on `axis`: x → `front` + `top`; y → `left` + `top` |
  | `distance_between_centers` | `top` + `iso` |
  | `distance_between_faces` | view normal to the faces' axis |
  | `hole_diameter` | `top` |
  | `hole_depth` | `front` |
  | `outer_diameter` | `top` |
  | `inner_diameter` | `top` |
  | `cube_dimension` | depends on axis: x → `front`; y → `left`; z → `front` |
  | `radius_of_pattern` | `top`, `iso` |
  | `angle_between_features` | `top` |
  | `thread_diameter` | `top` |

**Generated SCAD**

- **FR-030**: System MUST generate a `.scad` file that loads in the OpenSCAD GUI without errors when given the same OpenSCAD version that ships in the project's devshell (≥ 2021.01).
- **FR-031**: System MUST wrap every primitive feature in an OpenSCAD `color(<rgb>) { … }` directive so the renders carry per-feature color tagging. Color is ignored by STL export.
- **FR-032**: System MUST never hand-edit the generated `.scad` — it is regenerated from scratch on every build. The header MUST include a `// generated by gdtscad — do not edit` line.
- **FR-033**: System MUST compute the model bounding box from the resolved feature graph (not from the rendered images) and use it both for OpenSCAD camera setup and for pixel-to-mm calibration.

**Rendering pipeline**

- **FR-034**: For each of the seven views, system MUST invoke OpenSCAD with explicit `--camera`, `--imgsize`, `--projection=ortho`, `--colorscheme=…` (deterministic) producing one PNG in `build/renders/<view>.png`. Defaults: 2000×2000 px, viewport sized to model bbox × 1.2. Both are configurable via spec-level keys (`render: { image_size, viewport_margin }`).
- **FR-035**: System MUST render external SCAD modules as their declared bbox with a cross-hatch fill and a single-line "managed by `<file>`" annotation. External modules MUST NOT receive callouts even if the user declares one targeting them — the compiler rejects such callouts at validation time with a clear error.
- **FR-036**: System MUST emit `build/colors.json` mapping feature name → `[R, G, B]` (0–255).

**Drawing post-processor**

- **FR-037**: For each view, system MUST read the rendered PNG and `colors.json`, extract one mask per feature by RGB match with a per-channel tolerance of ±8 (chosen to absorb OpenSCAD anti-aliasing at edges; verifiable: the collision-avoidance ΔE76 ≥ 15 threshold guarantees this tolerance can't accidentally merge masks), and compute centroid and axis-aligned bounding box of each mask in image space.
- **FR-038**: For each callout assigned to a given view, system MUST place a label with `[N]` + value + unit, draw a leader line from the feature mask to the label, and write the result to `build/drawings/<view>.png`.
- **FR-039**: Default label placement is "centroid + 60 px radial offset outward from the model centroid" (places the label outside the feature mask in most common cases for a 2000×2000 viewport). The spec's `label_position: [px_x, px_y]` override (in image-pixel coordinates) bypasses the default. Force-directed leader routing is out of scope for v1.
- **FR-040**: System MUST assign each feature a unique RGB color derived from a stable hash of its fully-qualified name (`<spec-stem>:<feature-name>`). If two assigned colors are within ΔE76 < 15, the system MUST shift the later one to the next free slot in a curated 64-color palette. If the palette is exhausted, the build fails with the error from "Edge Cases" above.

**Dimensions table**

- **FR-041**: System MUST emit `build/dimensions.md`, one row per callout (sorted by callout number). Columns: `#`, `Feature(s)`, `Type`, `Value`, `Views`. Values include units.

### Key Entities

- **Spec**: a parsed YAML file containing `parameters`, `imports`, `features`, `callouts`, optional `render` block. Each spec defines a namespace.
- **Resolved feature graph**: a flat list of features with all positioning relations resolved into absolute transforms; the only thing the SCAD generator and the callout value-resolver consume. Two clear compiler passes: parse → resolve.
- **Callout**: a typed measurement with a target (feature ref or pair), a list of views, an optional label position, and a computed value.
- **View**: one of seven named cameras (`top|bottom|front|back|left|right|iso`) with orthographic projection.
- **External module reference**: a pointer to a hand-written `.scad` file plus a bbox; rendered as a hatched region in drawings.

## Non-Goals

Explicitly excluded from v1, even though users might reasonably expect them. Each has a one-line rationale.

- **Tolerances / GD&T conformance** — OpenSCAD models nominal geometry only; no ASME Y14.5 compliance is sought.
- **GUI** — CLI only. The OpenSCAD GUI is fine for previewing the generated SCAD.
- **Two-way sync between SCAD and spec** — SCAD is regenerated; hand edits to the `.scad` are always lost.
- **Auto-detection of features from SCAD** — the user always declares features explicitly.
- **Auto-suggesting callouts** — the compiler never proposes a callout; the spec is the source of truth.
- **Force-directed leader routing** — v1 uses centroid + fixed offset; routing improvements are v2 work.
- **PDF/DXF export of drawings** — PNG only in v1.
- **LLM-assisted spec editing** (`gdtscad edit "make the foot screws M6"`) — out of scope; treated as a downstream tool that talks to gdtscad via files.
- **Cross-spec callout deduplication beyond namespacing** — see edge case for "two callouts resolve to the same number".

## Success Criteria *(mandatory)*

- **SC-001**: The end-to-end acceptance scenario from PROMPT.md §Acceptance test passes: a developer authors the `fan-clamp` spec, runs `gdtscad build fan-clamp.spec.yaml`, and verifies every output (`.scad` opens in GUI, `.stl` manifold, 7 view PNGs at configured resolution, 7 drawing PNGs with numbered callouts, `dimensions.md` listing every callout with correct values). [validates FR-001 through FR-041]
- **SC-002**: Modifying a single parameter (`clamp_height: 6.5 → 8.0`) and re-running `gdtscad build` updates every dimension label that depends on it, with zero hand edits to the generated `.scad`. [validates FR-019, FR-022, FR-032]
- **SC-003**: `gdtscad build fan-clamp.spec.yaml --watch` re-runs in under 5 seconds wall time after a parameter change on a 12-feature spec on a typical developer laptop. [validates FR-003]
- **SC-004**: Color collision is detectable: a curated test spec with two features whose names hash to perceptually close colors triggers the collision-avoidance pass; both features still get correctly-extracted masks. [validates FR-040, FR-037]
- **SC-005**: Watch correctly tracks imports: editing `m5.spec.yaml` (imported by `fan-clamp.spec.yaml`) re-triggers a build of `fan-clamp.spec.yaml` within 2 seconds. [validates FR-003, FR-017]

## Assumptions

- Single-user CLI tool; no concurrency, no daemon, no multi-user.
- OpenSCAD ≥ 2021.01 is the target. The devshell pins this version; the CLI assumes it's discoverable on `$PATH`.
- All dimensions are in millimetres (units are not configurable in v1).
- Image renders are deterministic enough that the post-processor can rely on exact RGB color match for mask extraction (within OpenSCAD's anti-aliasing — colors at the feature interior are pure; edges may be mixed, and the mask extractor uses a small RGB tolerance around the assigned color).
- Python ≥ 3.12 (pinned by the project's Nix devshell flake). PROMPT.md said 3.11+ as a floor; the devshell raises it to 3.12.
- POC preset: no logging library, no error hierarchy, no config module, no auth, no observability, no CI/CD. Stack defaults from PROMPT.md (Click/Typer, PyYAML, Pillow, numpy) apply. Detailed infrastructure decisions are deliberately deferred — when this graduates from POC, re-run spec-kit with the `local` preset to fill them in.

## Testing

POC-level: basic tests proving the happy path works. Skipped: contract tests, e2e harnesses beyond the acceptance scenario, security tests.

- **T-001**: Unit test the parameter resolver (parameter A references parameter B references a literal — final value is correct).
- **T-002**: Unit test the resolved feature graph (a `cylinder` positioned `on_face_of` a `cube` ends up with the expected absolute transform).
- **T-003**: Unit test each callout-type value computation (one fixture per type from FR-021).
- **T-004**: Unit test the color collision avoidance pass (two synthetic feature names that hash close together end up with ΔE76 ≥ 15).
- **T-005**: Integration test that `gdtscad build` on the `fan-clamp` reference spec produces every file listed in FR-002 and `dimensions.md` contains the expected callout values.
- **T-006**: Integration test that `--no-stl` skips `.stl` but still produces every other output.
- **T-007**: Integration test that `--view top` produces only `build/renders/top.png` and `build/drawings/top.png`.
- **T-008**: Integration test that a spec declaring a callout targeting an `external:` feature fails validation with the clear error described in FR-035.
