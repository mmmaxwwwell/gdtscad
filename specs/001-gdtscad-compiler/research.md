# Research — gdtscad Compiler

**Preset**: poc — research is intentionally brief, one short paragraph per major decision.

## Language: Python 3.12

- **Decision**: Python 3.12, pinned by the project's `flake.nix` devshell.
- **Rationale**: PROMPT.md said "Python 3.11+"; the devshell ships 3.12. Python is the right call here because (a) the post-processor needs numpy + Pillow, both first-class in Python, (b) the user already has Python tooling in their stack, (c) compile-time CSG math is light — no need for a faster language.
- **Rejected**: Rust (faster, but Pillow/numpy ergonomics would cost more dev time than the runtime would save for a POC).

## CLI: Typer

- **Decision**: Typer (built on Click).
- **Rationale**: PROMPT.md allowed either. Typer gives us type-hinted command definitions and free `--help` text. Single command (`build`) with four flags — the framework's overhead is essentially zero.
- **Rejected**: Argparse (more boilerplate for the same UX). Plain Click (Typer's parent — Typer's type-hint integration is strictly nicer).

## YAML parser: PyYAML (safe_load)

- **Decision**: PyYAML, using `yaml.safe_load`.
- **Rationale**: stdlib-adjacent, ubiquitous, and `safe_load` blocks the well-known constructor injection vectors. We don't need YAML 1.2 niceties; YAML 1.1 is enough for our schema.
- **Rejected**: ruamel.yaml (preserves round-trips and comments, but we never write YAML back, only read).

## Image work: Pillow + numpy

- **Decision**: Pillow for I/O and drawing primitives (lines, text, hatch); numpy for mask arithmetic (broadcasting RGB-equality with tolerance, centroid via `np.argwhere(mask).mean(axis=0)`, bbox via `np.argwhere(mask).min/max`).
- **Rationale**: Pillow's `ImageDraw` handles leader lines and labels with no fuss; numpy mask math is one-liners. Together, ~50 LoC for the post-processor.
- **Rejected**: OpenCV (overkill for our needs, heavyweight install). Cairo (better drawing quality but adds another binary dep).

## OpenSCAD invocation

- **Decision**: `subprocess.run(["openscad", "-o", out_png, "--camera=…", "--imgsize=…", "--projection=ortho", "--colorscheme=DeterministicScheme", in_scad], …)` per view. Discover binary from `$PATH` only (FR-007). The devshell guarantees it exists.
- **Rationale**: OpenSCAD CLI is the rendering engine — the spec calls this out. Per-view invocations are independently parallelizable (defer that optimisation; it's a v2 win).
- **Camera parameters**: For each view, set `--camera=tx,ty,tz,rx,ry,rz,d` with `tx,ty,tz` = model centroid, `rx,ry,rz` = view-specific euler angles, `d` = chosen so the viewport spans `bbox_max_dim * margin` (default 1.2). See `data-model.md` for the per-view angle table.
- **Colorscheme**: pick `Tomorrow` or `DeterministicScheme`; pinned to ensure background and edge colors don't drift between OpenSCAD releases. The actual feature colors come from our `color(…)` directives, so the scheme only affects background.
- **Rejected**: OpenSCAD's Python bindings (don't exist in any maintained form). CadQuery (different DSL, doesn't read `.scad`).

## Color hashing + collision avoidance

- **Decision**: Stable hash (`hashlib.blake2b(fq_name.encode(), digest_size=3).digest()` → 3 bytes → RGB). Pairwise ΔE76 < 15 triggers a shift to the next free slot in a curated 64-color palette (e.g. Tableau 20 + extensions, manually tuned for perceptual spacing). FR-040.
- **Rationale**: blake2b is fast and stable across Python versions. ΔE76 is one line of `numpy` math. The palette is small enough to be exhaustive-search.
- **Rejected**: Pure HSV slicing (deterministic but doesn't account for human perception). MurmurHash (non-stdlib).

## File watching

- **Decision**: `watchdog` library, debounce 200 ms. Watch the union of `{top spec}` and all transitively imported specs. Re-resolve the import graph on every rebuild so newly-added imports are picked up.
- **Rationale**: `watchdog` is the de-facto Python file-watching library; cross-platform; well-tested. Debounce avoids double-builds on editor save-and-format.
- **Rejected**: Raw `inotify`/`fsevents` (platform-specific). Polling (lazy and slow).

## SCAD generation strategy

- **Decision**: Walk the resolved feature graph in declaration order, emitting one `color([r,g,b]/255) <primitive>(...)` line per feature wrapped in any necessary `translate()` / `rotate()` from the resolution pass. Use Jinja2 ONLY if templating gets non-trivial; start with plain string formatting.
- **Rationale**: Spec is small (~12 features for the acceptance test); plain f-strings + a single buffer is sufficient and trivially debuggable.
- **Rejected**: Jinja2 (premature for v1). AST-based emission (overkill for OpenSCAD's textual format).

## User preferences captured (for auto-unblocking)

- **No env-var overrides for OpenSCAD path** — the user is committed to Nix. Don't try to add `$OPENSCAD_BIN` as a fallback when an OpenSCAD-related blocker hits.
- **Global callout numbering** — not per-view. If during implementation it seems "easier" to renumber per view, the user has explicitly rejected that.
- **Watcher must cover transitive imports** — top-only watching is rejected.
- **Color collision avoidance is mandatory** — even though it adds a curated-palette dep, pure-hash colors are rejected because of the silent-merge failure mode.
- **POC preset means basic-tests-only** — no fix-validate loop, no structured test output. Don't add custom test infrastructure during implementation; if the tests get gnarly, that's a signal to graduate from POC, not to over-engineer.
