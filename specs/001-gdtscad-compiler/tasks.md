# Tasks — 001-gdtscad-compiler

**Input**: [spec.md](./spec.md), [plan.md](./plan.md), [research.md](./research.md), [data-model.md](./data-model.md), [workflows.md](./workflows.md), [interview-notes.md](./interview-notes.md)
**Preset**: poc
**Approach**: Implement core features serially, then add basic tests to verify happy paths. Lightweight traceability ([FR-xxx]/[SC-xxx] tags + `learnings.md`) keeps agents informed without enterprise overhead. See spec.md §Non-Goals for intentional omissions.

## Format conventions

- `[ ]` = todo, `[x]` = done
- `[FR-xxx]` / `[SC-xxx]` / `[W-…]` = traceability tags
- Per POC preset: no `[P]` parallel markers, no `[needs: gh]` tasks, no fix-validate loop, no code-review task. Tasks run **serially in numbered order** (T001 → T035).
- `learnings.md` is appended to by each task agent — record non-obvious gotchas only, max 3 bullets per task.

## Phase 1 — Setup

Goal: a working Python package skeleton that exposes `gdtscad --help` from inside the devshell.

- [ ] T001 Create `pyproject.toml` at repo root with: `[project]` (name, version 0.0.1, python ≥ 3.12, deps: typer, pyyaml, pillow, numpy, watchdog), `[project.scripts]` (`gdtscad = "gdtscad.cli:app"`), `[build-system]` (hatchling). [Story: setup]
  Done when: `uv pip install -e .` from inside `nix develop` succeeds and `gdtscad --help` prints a Typer-rendered help page.

- [ ] T002 Create the package layout under `src/gdtscad/` per plan.md: `__init__.py`, `__main__.py` (`from .cli import app; app()`), `cli.py` (Typer app stub with one `build` command that prints "not implemented" and exits 0), and empty module files: `parser.py`, `resolver.py`, `colors.py`, `scad_gen.py`, `render.py`, `masks.py`, `callouts.py`, `drawings.py`, `dimensions.py`, `watch.py`, `errors.py`. [Story: setup]
  Done when: `python -m gdtscad build foo.yaml` runs without ImportError and prints "not implemented".

- [ ] T003 Add `tests/` directory layout: `tests/unit/`, `tests/integration/`, `tests/fixtures/`, plus `tests/conftest.py` that adds `src/` to `sys.path` for editable-install-free test runs. Add `pytest` to `pyproject.toml`'s dev dependencies. Verify `pytest tests/ -q` runs (with zero tests collected). [Story: setup]
  Done when: `pytest tests/ -q` exits 0 with "no tests ran".

- [ ] T004 Update `.gitignore` to add `.pytest_cache/`, `*.egg-info/`, and `src/gdtscad/__pycache__/`. [Story: setup]
  Done when: `.gitignore` includes these three entries; `git status` after a `pytest` run shows no untracked cache dirs.

## Phase 2 — Compiler core (parse → resolve)

Goal: a working pipeline from YAML to a `ResolvedSpec`. By the end of this phase, the compiler can read a spec, validate it, and produce a Python object the SCAD generator can consume.

- [ ] T005 Implement `src/gdtscad/parser.py`: dataclasses `RawSpec`, `RawFeature`, `RawCallout`, `RenderConfig` per data-model.md. `load_spec(path: Path) -> RawSpec` reads YAML via `yaml.safe_load`, validates top-level keys, walks `imports:` recursively (returning a list of `RawSpec`s in dependency order), rejects unknown top-level keys, and rejects duplicate feature names within a single spec's namespace (FR-011). Include unit tests in the same task. [FR-010, FR-011, FR-012, FR-013, FR-014, FR-015, FR-016, FR-017, FR-018]
  Done when: `tests/unit/test_parser.py` passes; round-trip on `tests/fixtures/m5.spec.yaml` returns expected dataclass values; circular imports raise a clear error; a fixture with two features both named `foo` raises `error: duplicate feature name 'foo' in <path>`.

- [ ] T006 Implement parameter expression evaluator in `src/gdtscad/resolver.py`: function `eval_param(expr: str, params: dict[str, float]) -> float` supporting literal numbers, parameter references, `+ - * /`, unary minus, parentheses. Use Python's `ast.parse(expr, mode="eval")` then walk the AST with a whitelist of node types (`Constant`, `Name`, `BinOp`, `UnaryOp`, `Add`, `Sub`, `Mult`, `Div`, `USub`). Reject everything else with a clear error. Cycle-detect parameter references with a visited set. [FR-018]  [T-001]
  Done when: `tests/unit/test_resolver.py::test_param_eval` passes; `a = b + c`, `b = 2`, `c = 3` resolves to `a = 5`; circular reference (`a = b`, `b = a`) raises an error naming the cycle.

- [ ] T007 Implement positioning-relation resolver in `src/gdtscad/resolver.py`: turn each `RawFeature.relations` dict into an absolute 4×4 transform. Functions: `resolve_at(vec3)`, `resolve_coaxial_with(other)`, `resolve_concentric_with(other)`, `resolve_offset_from(other, axis, distance)`, `resolve_on_face_of(other, face)`, `resolve_mirrored(other, plane)`. Use numpy 4×4 matrices; compose transforms by matrix multiplication. Include unit tests in the same task. [FR-014, FR-015]  [T-002]
  Done when: `tests/unit/test_resolver.py::test_on_face_of` passes — a 5 mm cylinder placed `on_face_of: {feature: cube_10x10x10, face: top}` ends up centered above the cube with its base at z=5.

- [ ] T008 Implement composition + pattern expansion in `src/gdtscad/resolver.py`: `union`/`difference`/`intersection` produce a `ResolvedFeature` that records its operand FQ names; `pattern: radial|linear|grid` expands into N child `ResolvedFeature`s with composed transforms (FR-013 sub-keys validated strictly — unknown fields raise). [FR-012, FR-013]
  Done when: `tests/unit/test_resolver.py::test_radial_pattern` passes — `radial: {source: foot, count: 8, axis: z, radius: 20}` produces 8 children at 45°-spaced positions on a 20 mm circle.

- [ ] T009 Implement `resolve(raw_specs: list[RawSpec]) -> ResolvedSpec` in `src/gdtscad/resolver.py`: walk features in declaration order, applying T006-T008. Compute model bbox from the resolved feature graph (numpy min/max over all primitive bboxes after transform). [FR-033]
  Done when: end-to-end resolve on `tests/fixtures/fan-clamp.spec.yaml` (created later but stubbed for now with a simple 2-feature spec) returns a `ResolvedSpec` with non-empty `parameters`, `features`, and a finite `bbox`.

- [ ] T010 Implement `src/gdtscad/colors.py`: `hash_color(fq_name: str) -> tuple[int,int,int]` using blake2b(digest_size=3). `assign_colors(features: list[str]) -> dict[str, tuple[int,int,int]]` runs the collision-avoidance pass: pairwise ΔE76 < 15 between two assigned colors → shift the later one to the next free slot in a curated 64-color palette (define the palette as a module constant; Tableau-style perceptually-spaced RGB triples). Raise an error if the palette is exhausted. [FR-040, SC-004]  [T-004]
  Done when: `tests/unit/test_colors.py` passes; two synthetic feature names that hash close together (find them by brute search in the test fixture) end up with ΔE76 ≥ 15.

- [ ] T011 Implement callout value computation in `src/gdtscad/callouts.py`: one function per type from FR-021, each taking the resolved feature(s) and returning the measurement value (float, mm or degrees). Apply global numbering (FR-023) in declaration order, expand the FR-024 default views table when `views:` is absent. Reject callouts targeting external features (FR-035) with the clear error message. [FR-020..FR-024, FR-035]  [T-003, T-008]
  Done when: `tests/unit/test_callouts.py` passes — one test per callout type with a fixture verifying the computed value; one test for the global-numbering invariant; one test for the external-rejection error.

## Phase 3 — SCAD generation + rendering

Goal: a working `gdtscad build --no-stl --view top` end-to-end on a tiny test spec, producing the `.scad` and one rendered PNG.

- [ ] T012 Implement `src/gdtscad/scad_gen.py`: walk `ResolvedSpec.features` in declaration order; emit one OpenSCAD statement per feature wrapped in `color([r/255,g/255,b/255]) translate([…]) rotate([…]) <primitive>(…);`. Emit the resolved-parameters header (`name = value;` lines) and the `// generated by gdtscad — do not edit` comment first. Plain f-string concatenation; no Jinja2. Include a unit test that snapshots the SCAD output for a fixed 2-feature input. [FR-019, FR-030, FR-031, FR-032]
  Done when: snapshot test in `tests/unit/test_scad_gen.py` passes; `openscad --check fan-clamp.scad` (stub spec) exits 0.

- [ ] T013 Implement `src/gdtscad/render.py`: function `render_view(scad_path: Path, out_png: Path, view_name: str, model_bbox, image_size, viewport_margin)` invokes `subprocess.run(["openscad", "-o", str(out_png), "--camera=…", "--imgsize=WxH", "--projection=ortho", "--colorscheme=Tomorrow", str(scad_path)])`. Compute the camera params per the data-model.md table. Capture stderr to a buffer for the caller. Raise `GdtScadError(2, "...")` if openscad is missing on PATH (FR-007). [FR-007, FR-034]
  Done when: rendering a 1-cube `.scad` to a `top.png` produces a non-empty PNG of the requested size; missing `openscad` (test via temporarily `PATH=/tmp` env override) raises exit code 2 with the exact error string from spec.md `Edge Cases`.

- [ ] T014 Wire `gdtscad/cli.py` for the slim Phase-3 build path: parse → resolve → assign colors → write `.scad` + `colors.json` → call `render_view` per requested view (default = all 7; `--view <name>` narrows to one; unknown name exits 1 listing valid names per FR-004). Skip STL (Phase 4 will add it). [FR-001, FR-002, FR-004, FR-006, FR-036]
  Done when: `gdtscad build tests/fixtures/cube.spec.yaml --no-stl --view top` produces `build/cube.scad`, `build/colors.json`, and `build/renders/top.png`; `--view foo` exits 1 with the error message; `--debug` writes `build/debug/resolved-spec.json` + `build/debug/feature-graph.json`.

## Phase 4 — Drawing post-processor

Goal: full pipeline producing seven dimensioned drawing PNGs + dimensions.md for the fan-clamp acceptance test.

- [ ] T015 Implement `src/gdtscad/masks.py`: `extract_mask(png_path, target_rgb, tolerance=8) -> np.ndarray` returns a bool mask of pixels within ±tolerance per channel of `target_rgb`. `centroid_and_bbox(mask) -> (px_xy, (xmin, ymin, xmax, ymax))` via `np.argwhere(mask).mean/min/max`. [FR-037]
  Done when: `tests/unit/test_masks.py` passes on a synthetic 100×100 PNG with three solid color rectangles — every mask is recovered with correct centroid (±1 px).

- [ ] T016 Implement `src/gdtscad/drawings.py`: `draw_view(render_png, view_name, callouts_for_view, color_assignments) -> PIL.Image` clones the render PNG, then for each callout: extract the target feature's mask, compute label position (default = centroid + 60 px radial offset outward from model centroid; override by `label_position` per FR-039), draw the leader line (Pillow `ImageDraw.line`), draw the label box and `[N] value unit` text (Pillow `ImageDraw.text`, default font). Save to `build/drawings/<view>.png`. [FR-038, FR-039]
  Done when: `tests/unit/test_drawings.py::test_single_callout` passes — a synthetic render + one callout produces a drawing PNG that contains the leader pixel and the label text (verified by reading the saved PNG, finding the leader line by color, and asserting it ends near both the feature centroid and the label position).

- [ ] T017 Implement `src/gdtscad/dimensions.py`: `write_dimensions_md(resolved_callouts, out_path)` produces the table per FR-041 — columns `#`, `Feature(s)`, `Type`, `Value`, `Views`. Sorted by `number`. Values include units. [FR-041]
  Done when: `tests/unit/test_dimensions.py` passes — given a list of three `ResolvedCallout`s, the emitted markdown matches a checked-in expected output.

- [ ] T018 Implement STL export in `src/gdtscad/render.py`: function `render_stl(scad_path, out_stl)` runs `openscad -o build/<part>.stl <scad>`. If openscad's stderr contains "PolySet has nonplanar faces" or similar manifold warnings, write `build/warnings.log` and emit a stdout warning line but exit 0 (per spec.md Edge Cases). [FR-002]
  Done when: cube fixture produces a valid binary STL ≥ 84 bytes (the minimum binary-STL header + triangle count); intentionally bad geometry (two intersecting triangles) produces `warnings.log` but exit 0.

- [ ] T019 Wire Phase 4 into `gdtscad/cli.py`: after the renders (T013-T014), for each generated view, extract masks (T015), compose drawings with callouts (T016), then emit dimensions.md (T017). Add STL emission unless `--no-stl`. [FR-001, FR-002]
  Done when: `gdtscad build tests/fixtures/cube_with_callout.spec.yaml` (a fixture with one cube + one `cube_dimension` callout) produces every output listed in FR-002.

- [ ] T020 Create `tests/fixtures/fan-clamp.spec.yaml` and `tests/fixtures/m5.spec.yaml` matching PROMPT.md §Acceptance test: cone + cylindrical skirt + two side ears with M5 passthroughs + 8-foot radial pattern with M5 mounting holes + half-cut. Include callouts covering at least 6 of the 12 types from FR-021. [Story: fixtures]
  Done when: `gdtscad build tests/fixtures/fan-clamp.spec.yaml --no-stl` produces all 7 renders + 7 drawings + dimensions.md, exit 0. Visually inspect at least the `top.png` and `iso.png` drawing once.

## Phase 5 — Watcher + remaining flags

Goal: complete CLI surface and the `--watch` loop with transitive import discovery.

- [ ] T021 Implement `src/gdtscad/watch.py`: `watch(spec_path, on_change)` uses `watchdog.Observer` to watch the union of `{spec_path}` and every transitively imported spec (re-evaluated on every rebuild — newly added imports get picked up). Debounce 200 ms (FR-003). On SIGINT, stop observers cleanly and exit 0 with no orphan processes. [FR-003, FR-017]  [W-DEV-3, W-DEV-4]
  Done when: a manual run (`gdtscad build tests/fixtures/fan-clamp.spec.yaml --watch`, edit the file, observe rebuild line) works; `pkill openscad; sleep 1; pgrep openscad` returns empty after SIGINT.

- [ ] T022 Wire `--watch`, `--no-stl`, `--debug` flags fully into `gdtscad/cli.py` (some are partly there from earlier phases — finalize). Verify `gdtscad --help` text is correct and matches PROMPT.md §CLI requirements. [FR-003, FR-005, FR-006]
  Done when: `gdtscad --help` lists `--watch`, `--view`, `--no-stl`, `--debug`; each flag's behavior matches its FR.

## Phase 6 — External SCAD escape hatch

Goal: `external:` features generate the SCAD module call, render as hatched bbox regions in drawings, and reject any callout targeting them.

- [ ] T023 Extend the parser (T005) and resolver (T009) to support `external:` features per FR-016: `{file, module, params, attach: {at, orient}, bbox: [x,y,z]}`. Validate that the file path resolves and the module name is a valid OpenSCAD identifier. [FR-016]
  Done when: parsing `tests/fixtures/external_hinge.spec.yaml` produces a `ResolvedFeature` with `external = ExternalRefData(...)`.

- [ ] T024 Extend `scad_gen.py` (T012) to emit `use <file>; <module>(<params>);` wrapped in the resolved transform for external features. Do NOT wrap in `color()` (the module's internal colors should pass through). [FR-016]
  Done when: snapshot test verifies the emitted `.scad` contains `use <relative-path>;` at the top and the module call at the correct position.

- [ ] T025 Extend `drawings.py` (T016) to detect external features (they have a known sentinel color or are listed in a `colors.json` extra field) and render them as a cross-hatched rectangle of the declared bbox size in image space, with the text "managed by <file>" above the rect. No callout numbering even if one is mistakenly assigned (caught earlier by T011's validation). [FR-035]
  Done when: a fixture with one external feature renders a drawing PNG whose region around the external bbox shows visible diagonal hatch lines and the "managed by" text.

- [ ] T026 Add the rejection test: a fixture spec declaring an external feature plus a callout targeting it. The validation in T011 should reject it with the FR-035 error message at build time. [FR-035]  [T-008]  [W-DEV-7]
  Done when: `tests/integration/test_external_rejection.py::test_callout_on_external_fails` passes; CLI exits 1 with the exact error string `error: callout '<name>' targets external feature '<feat>' — external modules cannot receive callouts (FR-035)`.

## Phase 7 — Workflow E2E tests

One integration test per workflow from workflows.md. Each test runs the CLI under a temp dir, asserts files-on-disk, exit codes, stderr contents.

- [ ] T027 `tests/integration/test_build_fan_clamp.py::test_full_build` per W-DEV-1. [W-DEV-1, SC-001, T-005]
  Done when: `pytest -k test_full_build` passes; every file listed in W-DEV-1 step 1 exists with correct size; `dimensions.md` row count equals the callout count in the fixture.

- [ ] T028 `tests/integration/test_build_fan_clamp.py::test_parameter_edit_propagates` per W-DEV-2. [W-DEV-2, SC-002]
  Done when: changing `clamp_height` and re-running yields updated values in `dimensions.md` and a regenerated `.scad` whose header shows `clamp_height = 8.0;`.

- [ ] T029 `tests/integration/test_watch.py::test_top_spec_edit` per W-DEV-3. [W-DEV-3, SC-003]
  Done when: test spawns `gdtscad … --watch` in a subprocess, writes a parameter edit, observes the rebuild line on stdout within 5 s, SIGINTs, asserts exit 0.

- [ ] T030 `tests/integration/test_watch.py::test_imported_spec_edit_rebuilds` per W-DEV-4. [W-DEV-4, SC-005]
  Done when: same shape as T029 but the edit is to `m5.spec.yaml`; rebuild observed within 2 s; stdout names `fan-clamp.spec.yaml` as the rebuilt artifact with the `(triggered by m5.spec.yaml)` annotation.

- [ ] T031 `tests/integration/test_no_stl.py::test_skips_stl_only` per W-DEV-5. [W-DEV-5, T-006]
  Done when: build with `--no-stl` produces every output except the `.stl`.

- [ ] T032 `tests/integration/test_single_view.py::test_only_requested_view` per W-DEV-6. [W-DEV-6, T-007]
  Done when: `--view top` produces only `renders/top.png` and `drawings/top.png` (plus shared `.scad`, `.stl`, `colors.json`, `dimensions.md`). `--view foo` exits 1 with the seven-name list.

- [ ] T033 `tests/integration/test_external_rejection.py::test_missing_openscad_actionable_error` per W-SYS-2. [W-SYS-2, FR-007]
  Done when: with `PATH=/usr/bin` (or any path lacking `openscad`), the build exits 2 with the exact error string from spec.md `Edge Cases`.

## Phase 8 — Acceptance + housekeeping

- [ ] T034 Run the full acceptance scenario from PROMPT.md §Acceptance test by hand: open `build/fan-clamp.scad` in the OpenSCAD GUI and confirm it renders without errors; open one of the drawing PNGs and visually confirm callouts point at the right features; change `clamp_height` and re-run, eyeball that labels update. Record any findings in `learnings.md`. [SC-001, SC-002]
  Done when: a single-paragraph note in `learnings.md` records the acceptance run, any visual nitpicks (label overlap, leader routing oddities) flagged for v2, and "All seven drawings look correct" or a concrete list of what doesn't.

- [ ] T035 Write a brief README.md update: replace the placeholder content with a "Quick start" (clone, `nix develop`, `uv pip install -e .`, `gdtscad build path/to/part.spec.yaml`) and a "What this is" paragraph (one sentence). Keep it minimal — POC. [Story: docs]
  Done when: README.md has a Quick start section and accurately describes what `gdtscad build` produces.

## Dependencies (serial — POC)

T001 → T002 → T003 → T004 → T005 → T006 → T007 → T008 → T009 → T010 → T011 → T012 → T013 → T014 → T015 → T016 → T017 → T018 → T019 → T020 → T021 → T022 → T023 → T024 → T025 → T026 → T027 → T028 → T029 → T030 → T031 → T032 → T033 → T034 → T035.

No parallelism per the POC preset. Each task includes its unit tests in the same commit (tier rule: unit tests live with the code).

## What's intentionally NOT in this task list (poc preset)

- Custom test reporter, structured test output, fix-validate loop
- Code coverage wiring
- Logging library setup, error hierarchy, config module, graceful shutdown, health checks
- CI/CD pipeline, security scanning, SBOM, pre-PR gate
- Interface contracts, complexity tracking, phase dependencies graph, critical path checkpoints
- Code review tasks (no auto-review)
- Observability, payment integration, multi-runtime E2E, MCP debug tools
- Cross-platform packaging tests (PyPI publish, conda, etc.)
- Performance benchmarks (SC-003 is verified by W-DEV-3, not by a benchmark suite)

When graduating from POC, re-run spec-kit with the `local` preset — it'll add the test infra, error hierarchy, CI, and code-review tasks that are missing here.
