# Data Model — gdtscad Compiler

**Preset**: poc — field-list-level depth; no ERD, no state diagrams.

The compiler runs two clear passes. The input is YAML; the intermediate is a **raw spec** (dataclasses, 1:1 with YAML); the output of the resolution pass is the **resolved feature graph**, which everything downstream consumes.

## Raw spec (post-parse, pre-resolve)

```python
@dataclass
class RawSpec:
    path: Path                          # absolute path to the .spec.yaml
    namespace: str                      # spec file stem (e.g. "fan_clamp")
    parameters: dict[str, str | float]  # name → literal or expression string
    imports: list[Path]                 # resolved relative to `path.parent`
    features: list[RawFeature]
    callouts: list[RawCallout]
    render: RenderConfig                # image_size, viewport_margin, with defaults
```

```python
@dataclass
class RawFeature:
    name: str                       # unique within this spec's namespace
    kind: Literal[
        "cube", "cylinder", "cone", "sphere",
        "polygon", "polyhedron",
        "union", "difference", "intersection",
        "pattern", "external",
    ]
    params: dict[str, Any]          # kind-specific fields (raw, unvalidated)
    relations: dict[str, Any]       # at/coaxial_with/concentric_with/offset_from/on_face_of/mirrored
    orientation: dict[str, Any]     # axis / rotate
```

```python
@dataclass
class RawCallout:
    name: str                       # unique within this spec's namespace
    type: CalloutType               # one of FR-021's enum values
    target: str | tuple[str, str]   # one or two feature refs (FQ "<ns>:<feat>")
    views: list[ViewName] | None    # None → use FR-024 defaults
    label_position: tuple[int, int] | None
    extra: dict[str, Any]           # type-specific (e.g. axis for cube_dimension)
```

## Resolved feature graph (post-resolve)

This is the input to the SCAD generator AND the callout value computer. Everything is in absolute coordinates (mm); all parameter expressions are evaluated to floats.

```python
@dataclass
class ResolvedSpec:
    namespace: str
    parameters: dict[str, float]    # all expressions evaluated to floats
    features: list[ResolvedFeature]
    callouts: list[ResolvedCallout]
    render: RenderConfig
    color_assignments: dict[str, tuple[int, int, int]]  # FQ feat name → RGB
```

```python
@dataclass
class ResolvedFeature:
    fq_name: str                    # "<namespace>:<name>"
    kind: FeatureKind
    # Geometric data — only one of these is populated per kind:
    cube: CubeData | None           # x, y, z, transform
    cylinder: CylinderData | None   # d1, d2, h, transform
    cone: ConeData | None
    sphere: SphereData | None
    polygon: PolygonData | None
    polyhedron: PolyhedronData | None
    composition: CompositionData | None  # union/difference/intersection of fq_names
    pattern: PatternData | None     # radial/linear/grid
    external: ExternalRefData | None
    transform: Mat4                 # 4x4 homogeneous transform from origin to feature
    bbox: tuple[Vec3, Vec3]         # (min, max) in absolute mm
```

```python
@dataclass
class ResolvedCallout:
    number: int                     # global, 1-based, declaration order (FR-023)
    fq_name: str                    # "<ns>:<callout_name>"
    type: CalloutType
    target_fq: tuple[str, ...]      # one or two FQ feature refs
    views: list[ViewName]           # always populated (defaults expanded)
    label_position: tuple[int, int] | None
    value: float                    # computed at resolve time (FR-022)
    unit: Literal["mm", "deg"]
```

### Field-level constraints

- `RawSpec.parameters` values are either floats or expression strings; the resolver evaluates strings to floats by recursive descent. Cycle detection is mandatory (raise `error: parameter '<a>' cycle: a → b → a`).
- `RawFeature.params` is validated kind-by-kind during resolution. Unknown fields for a kind → fail.
- `RawCallout.target` is parsed from `"feature_name"` (current-spec ns) or `"<ns>:feature_name"` (cross-spec via imports). Resolver canonicalizes to FQ.
- `ResolvedCallout.target_fq` containing an `external:` feature → fail with FR-035 error.
- `ResolvedSpec.color_assignments` is populated by `colors.py` after all features are resolved; collision-avoidance pass operates over this dict.

## View → camera mapping

Per FR-034, the system invokes OpenSCAD with explicit `--camera` per view. The angles (rx, ry, rz) are fixed; only the translate (tx, ty, tz = model centroid) and viewing distance vary with the model.

| View | rx | ry | rz | Notes |
|---|---|---|---|---|
| top | 0 | 0 | 0 | Looking down +Z (default OpenSCAD top) |
| bottom | 180 | 0 | 0 | Mirrored top |
| front | 90 | 0 | 0 | Looking along +Y |
| back | 90 | 0 | 180 | Looking along −Y |
| left | 90 | 0 | 90 | Looking along +X |
| right | 90 | 0 | −90 | Looking along −X |
| iso | 55 | 0 | 25 | Standard isometric |

`d` (viewing distance) is computed from `bbox_max_dim * viewport_margin` (default 1.2) such that the model fills the configured `image_size` (default 2000 × 2000 px). The pixel-to-mm scale used by the post-processor is `bbox_max_dim * margin / image_size_px`.

## colors.json schema

```json
{
  "<namespace>:<feature_name>": [r, g, b],
  ...
}
```

Plain dict, RGB integers 0–255. No metadata, no version field (POC; revisit when graduating).

## dimensions.md schema

```markdown
# Dimensions — <spec stem>

| # | Feature(s) | Type | Value | Views |
|---|---|---|---|---|
| 1 | fan_clamp:clamp_skirt | outer_diameter | 42.0 mm | top |
| 2 | fan_clamp:cone | vertical_total_height | 18.5 mm | front, left |
...
```

One row per `ResolvedCallout`, sorted by `number`. Feature names are FQ. `Views` is comma-separated.
