# Interview Notes — 001-gdtscad-compiler

**Preset**: poc
**Nix available**: yes
**Code-review-graph**: wired at phase 0, watcher active, CLAUDE.md stanza installed
**Payment integration**: none
**Branching strategy**: feature branch (`001-gdtscad-compiler`) created by the spec-kit script; will merge to main at the end (poc preset's direct-to-main override is honored conceptually — the branch is just a scratchpad)

## Seed material

The user provided `PROMPT.md` at the repo root as a fairly complete spec. The interview was scoped to just the genuinely ambiguous bits (4 questions), not a full enterprise-style probe.

## Key decisions (with rationale)

- **Callout numbering: global, not per-view.** `[3]` for `cone_taper_angle` shows up as `[3]` on every view. dimensions.md has one row per callout. The user explicitly chose this over per-view numbering — they preferred the cleaner cross-view experience even though it requires the callout numbering pass to be a single global scan rather than per-render. Implication: callout identity is `<spec-stem>:<callout-name>` (so imports don't collide).

- **OpenSCAD discovery: PATH only.** User explicitly said "we're using nix" — the devshell guarantees `openscad` exists, no env-var override is needed. Implication: error message on missing binary should point the user at `nix develop`, not at a download URL.

- **Watcher tracks transitive imports.** Editing `m5.spec.yaml` rebuilds anything that imports it. Implication: the watcher needs to walk the import graph at build time and watch every resolved spec, not just the top file.

- **Color hashing: hash + collision-avoidance pass.** Pure hash would silently merge two features into one mask if their colors collide. The collision pass runs at color-assignment time (not at extraction time) and uses a curated 64-color fallback palette. Implication: ΔE76 threshold of 15 picked as a default; tunable later if the user hits a part where it's too tight.

## Alternatives considered and rejected

- **Per-view callout numbering** — rejected for cleaner cross-view experience.
- **`$OPENSCAD_BIN` env var override** — rejected because the user is committed to Nix; one fewer config surface is better.
- **Top-spec-only watching** — rejected as surprising/easy to forget when imports are edited.
- **Pure hash for colors (no collision avoidance)** — rejected because silent mask-merging would be a debugging nightmare.

## POC infrastructure decisions (deferred per preset)

The poc preset explicitly skips: logging library, error hierarchy, config module, auth, CORS, rate limiting, observability, migration, API versioning, CI/CD, security scanning, graceful shutdown, health checks, config versioning, security headers, branching strategy, process architecture. These remain in the spec-kit knowledge base — when this graduates from POC, re-run spec-kit with the `local` preset to walk through them.

## Surprising / non-obvious items

- **Bbox calibration source**: model bbox is computed from the resolved feature graph (geometric math), not from rendered pixels. This is non-obvious because the post-processor *also* uses bboxes (in image space). Two different bboxes — model-space (mm) for camera setup, image-space (px) for label placement. Don't conflate them.
- **External SCAD modules reject callouts**: the compiler validates that no callout targets an `external:` feature. PROMPT.md says "external modules never get callouts" but it's worth re-stating that the compiler *rejects* such specs rather than silently ignoring the callout.
- **Color tolerance at mask extraction**: even with pure hash + collision avoidance, OpenSCAD anti-aliases edges. The mask extractor must use a small RGB tolerance around the assigned color, not exact equality.
- **Units are not configurable in v1**: everything is mm. Documented as an assumption; revisit if a user wants imperial.

## What the user pushed back on

Nothing — the four clarification questions all had user-preferred options selected. No directional disagreements with PROMPT.md.
