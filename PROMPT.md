# Project: `gdtscad` — A GD&T-style declarative DSL that compiles to OpenSCAD with auto-generated documentation

## Goal

Build a command-line tool that takes a single spec file (YAML, GD&T-inspired) and produces, in one invocation:

1. A generated OpenSCAD source file (`.scad`)
2. A compiled STL mesh (`.stl`)
3. Six orthographic PNG renders (top, bottom, front, back, left, right) plus one isometric
4. A dimensioned engineering drawing per view (PNG), with numbered callouts pointing to features
5. A dimensions table (Markdown) cross-referencing the callout numbers to feature names, values, and views where they appear

The user authors the spec, runs one command, gets all outputs. The generated SCAD is never edited by hand — the spec is the source of truth.

## Core principle

The spec language describes **features and relations between them**, not raw CSG operations. The compiler translates spec → SCAD using deterministic rules. An LLM (or human) editing the spec is editing geometric *intent*, not OpenSCAD code.

All geometry is centered on the origin by default. Positioning happens through explicit relations (coaxial-with, offset-from, etc.), not through arbitrary `translate()`s in spec-space.

## Spec language requirements

The DSL must support these explicit feature types (the OpenSCAD primitive set plus what we need for callouts):

**Geometric primitives (each centered at origin by default):**
- `cube` (x, y, z) — centered
- `cylinder` (d or d1+d2, h) — centered on z-axis, centered in z
- `cone` (d_large, d_small, h) — explicit "tapered cylinder"
- `sphere` (d)
- `polygon` (2D points) for linear_extrude
- `polyhedron` (escape hatch for arbitrary geometry)

**Composition:**
- `union` of features
- `difference` (subtract one feature from another)
- `intersection`
- `pattern` (radial: N copies around axis; linear: N copies along axis; grid)

**Positioning relations** (declarative, no transform stacks):
- `at: [x, y, z]` — absolute position from origin
- `coaxial_with: feature_name` — share axis
- `concentric_with: feature_name`
- `offset_from: { feature: name, axis: z, distance: 5 }`
- `on_face_of: { feature: name, face: top }`
- `mirrored: { feature: name, plane: yz }`

**Orientation:**
- `axis: x|y|z` — default for cylinders/cones is z
- `rotate: [rx, ry, rz]` only as a last resort

**External SCAD modules (escape hatch):**
- `external: { file: hinge.scad, module: hinge, params: {...}, attach: {at, orient}, bbox: [x,y,z] }`
- Drawing renders these as crossed-out greyed regions with "managed by hinge.scad" label

**Imports:**
- A spec can import other specs: `imports: [m5.spec.yaml, fan_taper.spec.yaml]`
- Imports bring in parameters and features as a namespace

**Parameters:**
- Spec has a `parameters:` section
- Parameters can be literal numbers or simple arithmetic expressions referencing other parameters
- Expressions are evaluated at compile time
- All resolved parameter values appear as `name = value;` in the generated SCAD for debuggability

## Callout language requirements

The user explicitly declares each callout — no auto-detection. Each callout is a typed measurement:

**Measurement types (must be explicit in spec):**
- `vertical_total_height`: feature → measures z-extent
- `horizontal_total_width`: feature → measures x or y extent (axis required)
- `distance_between_centers`: [feature_a, feature_b] → euclidean or axial distance
- `distance_between_faces`: [feature_a.face, feature_b.face]
- `hole_diameter`: feature → for cylindrical holes
- `hole_depth`: feature → for cylindrical holes
- `outer_diameter`: feature
- `inner_diameter`: feature
- `cube_dimension`: [feature, axis] — extent of a cube along x/y/z
- `radius_of_pattern`: feature — for radial patterns
- `angle_between_features`: [feature_a, feature_b]
- `thread_diameter`: feature — for threaded holes (informational, not modeled)

Each callout has:
- `views`: list of views where it should appear (default: auto-select based on type)
- `label_position`: optional override for where the label sits in 2D image space
- `value`: computed from spec at compile time — never authored by hand

## Rendering pipeline requirements

For each of the 7 views (6 orthographic + iso):

1. Generated SCAD assigns each feature a unique color (deterministic from feature name hash)
2. Compiler emits a `colors.json` mapping feature names → RGB
3. OpenSCAD renders each view to a PNG (orthographic projection, no perspective, fixed viewport)
4. A post-processor reads each PNG, extracts per-feature masks by color match, computes centroid and bbox of each mask
5. For each callout assigned to this view, the post-processor:
   - Reads the value from the resolved spec (not from pixels)
   - Reads label position from the mask (pixels)
   - Draws leader line from feature to label
   - Draws label with `[N]` callout number + value + units
6. Output: one drawing PNG per view + the dimensions table

Pixel-to-mm calibration is fixed by the viewport configuration. Image size and viewport extent are configurable (defaults: 2000×2000 px, viewport sized to model bbox × 1.2).

External SCAD modules render as their declared bbox with a cross-hatch fill and "managed by <file>" annotation. They never get callouts.

## CLI requirements

Single command:
```
gdtscad build path/to/part.spec.yaml
```

Outputs (in a sibling `build/` directory):
```
build/
  part.scad
  part.stl
  renders/
    top.png front.png back.png left.png right.png bottom.png iso.png
  drawings/
    top.png front.png back.png left.png right.png bottom.png iso.png
  dimensions.md
  colors.json
```

Flags:
- `--watch` — re-runs on spec changes
- `--view <name>` — only generate one view
- `--no-stl` — skip STL export for faster iteration
- `--debug` — emit intermediate JSON dumps of the resolved spec

## Non-goals

- **Tolerances.** OpenSCAD models nominal geometry. Tolerances are out of scope.
- **GUI.** CLI only.
- **Two-way sync between SCAD and spec.** SCAD is generated only.
- **GD&T conformance certification.** This is GD&T-inspired, not standards-compliant. We're not aiming to satisfy ASME Y14.5.
- **Auto-detection of features from SCAD.** The user always declares features explicitly in the spec.
- **Auto-suggesting callouts.** LLM-assisted spec editing is downstream; the compiler does not propose callouts.

## Acceptance test

The implementation is "done" when this works end-to-end:

1. Author a spec file describing a part with: a cone, a cylindrical skirt, two side ears with M5 screw passthroughs, eight feet in a radial pattern with M5 mounting holes, and a half-cut to keep only the +Y half. (This is the `fan-clamp` from the dev's own project.)
2. Run `gdtscad build fan-clamp.spec.yaml`
3. Verify:
   - The generated `fan-clamp.scad` opens and renders in OpenSCAD GUI without errors
   - The STL is solid (manifold, two volumes max: solid + air)
   - All 7 view PNGs are produced at the configured resolution
   - Each drawing PNG has visible numbered callouts pointing at the correct features
   - `dimensions.md` lists every callout with correct values
4. Modify a single parameter in the spec (e.g. change `clamp_height` from 6.5 to 8.0)
5. Re-run `gdtscad build`
6. All outputs update; dimension labels in drawings reflect the new value; no manual SCAD edits required

## Implementation hints (non-binding)

- The compiler is the hard part. Spec → resolved-feature-graph → SCAD code generation, in two clear passes. Keep them separate.
- Use OpenSCAD's `color()` directive for feature tagging; preview renders include color but STL export ignores it.
- For drawing layout, start with simple "centroid + fixed offset" label placement. Defer force-directed leader routing to v2.
- Multi-view color consistency is non-negotiable from day one. Hash feature names deterministically to colors.
- The pixel-to-mm conversion comes from the OpenSCAD camera parameters. Compute these from the model's bbox and a configurable margin.
- Tests should include a golden-file suite: spec inputs and expected SCAD + drawing outputs (PNG diffs allowed within a tolerance).

## Stack constraints

- Python 3.11+ for the compiler and post-processor (Pillow/numpy for image work)
- OpenSCAD CLI as the rendering engine (must be discoverable on PATH)
- YAML (pyyaml) for spec format
- Click or Typer for the CLI

## Stretch (out of scope for v1 but design with these in mind)

- LLM-assisted spec editing (`gdtscad edit "make the foot screws M6"`)
- Spec → drawing export to PDF or DXF
- Force-directed leader routing
- Cross-view callout deduplication (same feature shouldn't be re-numbered per view; it should keep one number across all views it appears on)
