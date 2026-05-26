# gdtscad

A GD&T-style declarative DSL that compiles to OpenSCAD with auto-generated documentation.

## What it does

Author a single spec file describing your part as **features and the relations between them** (GD&T-inspired, but tailored for OpenSCAD's primitive set). Run one command. Get back:

1. A generated OpenSCAD source file (`.scad`)
2. A compiled STL mesh (`.stl`)
3. Six orthographic PNG renders (top, bottom, front, back, left, right) plus one isometric
4. A dimensioned engineering drawing per view, with numbered callouts pointing to features
5. A Markdown dimensions table cross-referencing callout numbers to feature names, values, and views

The spec is the source of truth. The generated SCAD is never edited by hand — if you need to change geometry, you edit the spec.

## Why

Editing OpenSCAD code is fiddly. Transforms stack, coordinate frames drift, and any non-trivial part becomes a wall of nested `translate()` / `rotate()` / `difference()` calls that resist both human and LLM editing.

`gdtscad` moves the authoring surface up one level: you describe geometric *intent* (this hole is coaxial with that one; these eight feet form a radial pattern; this clamp has a 30° chamfer on the outer-bottom edge), and the compiler emits valid SCAD. An LLM editing the spec is editing intent — it can't write a broken `difference()` tree because the spec doesn't have one.

## Status

Pre-implementation. The full design lives in [PROMPT.md](PROMPT.md), which is the spec-kit input prompt to bootstrap the project.

## Quick start (planned)

```
gdtscad build path/to/part.spec.yaml
```

Outputs land in a sibling `build/` directory:

```
build/
  part.scad
  part.stl
  renders/{top,bottom,front,back,left,right,iso}.png
  drawings/{top,bottom,front,back,left,right,iso}.png
  dimensions.md
  colors.json
```

## Non-goals

- Tolerances. OpenSCAD models nominal geometry; tolerances live in your inspection workflow, not here.
- GUI. CLI only.
- Two-way sync between SCAD and spec. SCAD is generated, never edited.
- ASME Y14.5 conformance. GD&T-inspired, not standards-compliant.
- Auto-detection of features from existing SCAD. The user always declares features explicitly.
