# Loom3D: Skeletal Animation and 3D Model Assets

> Mirrored to the engine repo as [docs/3d-models.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/3d-models.md). Edit it there first, then copy the change here.

Loom3D renders rigged, animated 3D models (glTF 2.0 `.glb`/`.gltf`, `USDZ`, `USD`, `OBJ`) safely inside `Scene3D` without ever parsing untrusted 3D files in the main application process. All file parsing runs inside the existing sandboxed `ModelPreviewService` XPC service, which extracts geometry, materials, textures, skeletons, skin weights, and animation clips into a versioned, bounded binary payload validated on both sides of the XPC boundary.

```
untrusted .glb/.gltf/.usdz/.obj
       │
       ▼ (XPC boundary: ModelPreviewService, App Sandbox, read-only)
ModelPreviewServer: LoomGLTF for glTF · ModelReader for USD, OBJ, STL and PLY
       │
       ▼ bounded encode + validate (ModelPreviewLimits)
LoomModelPayload binary (v1 static / v2 skinned + animated)
       │
       ▼ app-side decode + validate under trust-scoped limits (Loom3D / LoomPlugins)
Model3DAsset (shared in ModelLibrary) ──▶ AnimationPlayer3D (per node) ──▶ Metal GPU skinning
```

## Security Boundary

- **XPC-only parsing.** `Loom3D` and `LoomPlugins` depend only on the zero-dependency `LoomModelPayload` module. Neither links `LoomGLTF` or `ModelPreviewServer`, so untrusted model files are never parsed in the main process. The service reads them without `SceneKit` and `ModelIO`.
- **Two-sided validation.** `ModelPreviewImportService` validates the extracted payload and the service caps reply bytes before it sends them in pages. The receiving side (`ModelLibrary` in `Loom3D` and `LoomPluginPackage` in `LoomPlugins`) re-decodes and validates every count, index, float, weight, quaternion, joint parent chain, and byte budget under trust-scoped `ModelPreviewLimits`.
- **No executable content.** Payloads contain only flat numeric geometry buffers, RGBA8 pixel arrays, joint matrices, TRS keyframe arrays, and UTF-8 names. Plugin packages reject executable/bytecode signatures and disallowed extensions before invoking XPC.

## Versioned Binary Payload (`LoomModelPayload`)

A payload stays bytes (`Data`) from the importer to the page. It uses the little-endian magic `0x334D4754` (`TGM3`) for every version. The next 32-bit field contains the version.

| Version | Contents |
|---|---|
| v1 | Meshes (positions, normals, optional UVs, triangle indices, material index), PBR/Phong/constant materials, RGBA8 textures. Backward-compatible with existing static previews. |
| v2 | All v1 data plus optional per-mesh skinning (`4 × UInt16` joint indices + `4 × Float` normalized weights per vertex), optional `Skeleton` (joint names, parent indices, local bind transforms, inverse bind matrices), and `AnimationClip` list (name, duration, per-joint T/R/S keyframe tracks, keyframe event markers). |

The importer writes v1 when a model has no skeleton, skin weights, or animation clips, and a later version otherwise. `ModelPreviewSummary(_:limits:)` checks a payload and gives its number of clips, meshes, vertices and triangles and the bounds of its positions, or throws `ModelPreviewPayloadError`.

### Limits (`ModelPreviewLimits`)

| Limit | `.standard` (app) | `.plugin` (`.user`) | `.untrusted` |
|---|---|---|---|
| Max input file size | 64 MiB | 4 MiB | 2 MiB |
| Max payload bytes | 128 MiB | 16 MiB | 8 MiB |
| Max meshes | 4,096 | 256 | 64 |
| Max materials | 1,024 | 128 | 32 |
| Max textures | 32 | 8 | 4 |
| Max vertices | 1,500,000 | 100,000 | 25,000 |
| Max triangles | 2,000,000 | 150,000 | 35,000 |
| Max texture dimension | 1,024 px | 512 px | 256 px |
| Max texture bytes | 48 MiB | 8 MiB | 4 MiB |
| Max joints | 256 | 128 | 64 |
| Max animation clips | 64 | 64 | 16 |
| Max keyframes per track | 16,384 | 4,096 | 2,048 |
| Max total keyframes | 500,000 | 65,536 | 16,384 |
| Max events per clip | 256 | 64 | 32 |
| Max name bytes | 256 B | 128 B | 128 B |
| Max clip duration | 3,600 s | 600 s | 300 s |

### Validation Rules

Every decode rejects:
- unknown version magic, trailing bytes, or truncated buffers;
- arithmetic overflows on byte counts or stride multiples;
- non-finite (`NaN`/`Inf`) positions, normals, UVs, weights, matrices, durations, or keyframe times;
- out-of-range vertex indices, material indices, texture indices, or joint indices;
- negative skin weights, >4 influences per vertex, or skinning arrays present without a valid skeleton (valid weights normalize to sum to 1.0);
- cyclic joint hierarchies or parent indices outside `-1 ..< jointCount`;
- non-monotonic keyframe timestamps, duplicate clip names, or path separators in joint, clip, or event names;
- non-unit/zero quaternions (normalized on extract and checked on decode).

## Extraction (`ModelPreviewServer`)

`ModelPreviewServer` is a portable target that reads static and animated models inside `ModelPreviewService` and has its tests on Linux:
- **USD (`.usdz`, `.usd`, `.usda`, `.usdc`):** `rust/models` opens the stored archive, reads text and crate layers, and composes sublayers, inherits, variants, references and payloads from the archive or the folder of the model. It walks the prims and reads meshes, basic shapes, `UsdPreviewSurface` materials, `Skeleton` prims, skin weights with `geomBindTransform` (the top 4 weights per vertex, normalized) and `SkelAnimation` translations, rotations and scales as per-joint TRS tracks.
- **OBJ, STL and PLY:** `rust/models` reads them too, OBJ with MTL colors and textures, STL and PLY as text and binary files. `ModelReader` hands every format to it through `rust/app` and answers its requests for files and textures.
- **Limits:** every reader counts vertices, triangles, meshes, joints, keyframes and nesting against `ModelPreviewLimits` while it reads, and ends in a `ModelReaderError`. `ModelPreviewImportService` reads the file it was given and adds a texture decoder (ImageIO); files next to the model aren't read.
- **Texture downscaling:** textures exceeding `limits.maxTextureDimension` are downscaled to bounded RGBA8 bitmaps inside the XPC process before encoding.

## Chat previews (`ModelPreviewScene`)

The preview of a model in a chat and in the viewer is the component `ModelScene` of `model.orbit.loom` on every platform. That file holds the camera, the three lightings and the sky of physically based materials. A chat shows the picture above the file when the message has one file, the file is one of `supportedExtensions` and `ModelPreviewService` is there. The files of an album stay files.

- **Picture in the bubble:** `ModelPreviewScene.picture` draws it with `SceneDriver3D` on the CPU, on any queue and without a window.
- **Live model:** `model.preview.bubble.loom` shows the component under the pointer, `model.viewer.loom` always, so camera and lights are the same. Both turn, shift and zoom it themselves. Swift keeps the wheel of a chat, the two-finger double tap and the picture of a turned model.
- **Payload:** `rust/models/src/viewer.rs` writes the bytes the page shows: positions are scaled to one unit around the center. Models with a transparent material are drawn in a scene without linear light, because only that one blends.
- **Wireframe:** `rust/model-wireframe` turns triangles into frames of one to two pixels, at most 100,000 of them.

## glTF 2.0 (`LoomGLTF`)

`LoomGLTF` is a pure-Swift importer (`GLTFImporter.payload(from:options:)`) that turns a `.glb` or `.gltf` into the bytes of the same payload as the USDZ path, so everything after the XPC boundary (validation, `Model3DAsset`, GPU skinning, instancing, culling, attachments, events) is shared. It depends only on `LoomModelPayload` plus ImageIO for textures, and runs inside `ModelPreviewService` . `ModelPreviewTrust.allows` (what the service and the app-bundle loader accept) includes `glb`/`gltf`; chat file previews (`ModelPreviewFormat.canPreview`) do not.

| glTF | Payload / engine |
|---|---|
| Meshes: `TRIANGLES`, `TRIANGLE_STRIP`, `TRIANGLE_FAN` (points and lines are skipped), indexed or not, `POSITION`, `NORMAL`, `TEXCOORD_0`, sparse accessors, `KHR_mesh_quantization` (normalized and integer components) | One payload mesh per primitive instance. Static meshes are baked to world space (normals by the inverse transpose, winding flipped under mirroring); missing normals are generated by `Model3DAsset`. |
| Materials: `pbrMetallicRoughness` base color factor (linear, converted to sRGB), metallic and roughness factors, `doubleSided`, `KHR_materials_unlit` | `Material` (PBR or constant). A `metallicRoughnessTexture` is averaged into the two factors (its G and B channels at 32 px). |
| `baseColorTexture` (PNG, JPEG, or WebP via `EXT_texture_webp`) from a buffer view or data URI | RGBA8 texture, downscaled to `maxTextureDimension`; dropped (material keeps its color) past `maxTextures`/`maxTextureBytes`. |
| Node hierarchy: TRS or `matrix` (decomposed to TRS), default scene or all roots | Skeleton joints: every skin joint and every animated node with a mesh below it, plus their ancestors up to the scene root, so joint names are node names (`.attach("head")`). Meshes on non-skinned nodes under an animated node are bound rigidly to that node (a spinning antenna or propeller). |
| Skins: `joints`, `inverseBindMatrices`, `JOINTS_0/1`, `WEIGHTS_0/1` | All skins share one skeleton; when two skins bind the same node with different inverse bind matrices the joint is duplicated (`name~skin`). The 4 largest influences are kept and normalized. |
| Animations: `translation`, `rotation`, `scale` channels; `LINEAR`, `STEP`, `CUBICSPLINE` | One clip per animation, one track per joint on the union of its channels' key times. `STEP` adds a hold key just before each step; `CUBICSPLINE` is evaluated as a Hermite spline with a midpoint per interval; rotations are normalized. Tracks longer than `maxKeyframesPerTrack` are resampled uniformly. |
| Morph targets (`POSITION`/`NORMAL` deltas, node or mesh `weights`) | Baked at the default weights. `weights` channels are ignored. |

Not supported (the file still loads when they are optional): `KHR_draco_mesh_compression`, `EXT_meshopt_compression`, `KHR_texture_basisu` and `EXT_mesh_gpu_instancing` when required (rejected as unsupported), cameras, lights, vertex colors, `TEXCOORD_1`, normal/occlusion/emissive maps, texture transforms and samplers (Loom3D repeats), alpha blending, animated morph weights. A `.gltf` that refers to external `.bin` or image files only loads when the caller passes `GLTFImportOptions.resolveURI` (the XPC service doesn't, so ship `.glb` or embed buffers as `data:` URIs).

### Defensive parsing

`GLTFImportOptions(limits:)` derives every bound from the trust's `ModelPreviewLimits`, and the payload is validated again before it leaves the service:

- File size (`maxFileSize`), JSON size (16 MiB at most) and JSON nesting (48, checked by a byte scan before `JSONSerialization`); GLB magic, version 2, total length equal to the file, chunk lengths inside the file, the JSON chunk first.
- Counts of nodes, accessors, buffer views, buffers (64), images, animations, channels and morph targets; node depth (256); total buffer bytes (twice the file size); a read budget on accessor components so an accessor without a buffer view cannot expand into gigabytes.
- Every index (buffer, view, accessor, mesh, skin, material, texture, image, sampler, node, scene, child) is range-checked; each node has at most one parent and the hierarchy may not cycle; accessor offset + stride × (count − 1) + element size must fit its view with overflow-checked arithmetic; `byteStride` is 4…252 and a multiple of 4; sparse indices must be strictly increasing and in range; vertex indices must be below the vertex count; joint indices below the skin's joint count; key times non-negative and non-decreasing; every float finite.
- External URIs are resolved only through the caller's resolver, only as plain relative paths (no scheme, no absolute path, no `.`/`..` segment, also after percent-decoding). Images are sniffed (PNG/JPEG/WebP magic), their type is checked again by ImageIO, sources above 16384 px a side or 64 Mpx are refused before decoding, and they are decoded as thumbnails.
- Names are sanitized for the payload (`/`, `\`, control characters replaced, length capped, duplicate clip names suffixed).
- Errors are `GLTFError.notGLTF`, `.malformed`, `.limitExceeded` or `.unsupported`; the service maps them to `failed`, `tooComplex` and `unsupportedFormat`.

### Layered blending (`.mix`)

`AnimationPlayer3D.setLayers` (`.mix(...)` in documents) blends up to four clips over the playing clip after its cross-fade. Each layer has a weight (0…1), an optional joint whose subtree it is limited to, a phase-sync flag (default: on without a joint, off with one) and loop. Joints the layer clip doesn't animate keep the base pose, so a wave clip that only keys the arm and head is a natural upper-body layer. Changing only the weights (a slider bound to `weight:`) updates the existing layers in place; masks and layer storage are rebuilt only when the clip, joint, sync or loop changes, so per-frame evaluation allocates nothing. Unsynced layers keep a model awake while their weight is above zero.

## Loom3D Runtime

### Shared Asset Memory & GPU Skinning

- **Asset sharing (`ModelLibrary`).** Decoded `Model3DAsset` instances (CPU vertex/index buffers, skeleton topology, sampled animation bounds, and lazy Metal GPU buffers/textures) are cached by `(sourceScope, name, trust)` with a 64-asset / 128 MiB cap. Plugin assets use the verified package digest as their scope. Fifty characters using `"hero.usdz"` share one `Model3DAsset` and one set of Metal vertex, index, and texture buffers.
- **Per-character state (`AnimationPlayer3D`).** Each `Model` node owns a lightweight `AnimationPlayer3D` (~2.6 KiB for a 13-joint character) holding reusable pose buffers (`localT/R/S`, `blendT/R/S`, `globalPose`, `skinMatrices`) with zero per-frame heap allocations.
- **Metal pipeline (`Renderer3D`).**
  - `ModelVertex3D` is 64 bytes (`position`, `u`, `normal`, `v`, `weights[4]`, `joints[4]`).
  - `Instance3D` stays at 80 bytes: its two unused `UInt32` padding fields carry `boneOffset` and `boneCount`.
  - Triple-buffered `boneBuffers` (`[[buffer(3)]]`) store contiguous `float4x4` skin matrices for visible skinned instances only.
  - `loom3dModelVertex` and `loom3dModelShadowVertex` perform 4-bone linear blend skinning in the vertex shader (`skin = w0*M0 + w1*M1 + w2*M2 + w3*M3`), transforming both position and normal before applying the instance model matrix.
  - `loom3dModelFragment` samples the material's RGBA8 albedo texture (with a lazy 1×1 white fallback), handles double-sided normal flipping, PBR/Lambert lighting, shadow maps, and scene fog.
  - Non-model 3D scenes never compile or allocate `modelMain`, `modelShadow`, `boneBuffers`, or `whiteTexture`; non-3D screens never instantiate `LoomScenePlugin`.
- **Instancing & Frustum Culling.** All visible characters sharing a `(submesh, texture, doubleSided)` batch into a single `drawIndexedPrimitives(..., instanceCount: N)` call in the shadow pass and one in the main pass. Off-screen characters are frustum-culled using precomputed animated clip bounds *before* pose evaluation and bone matrix upload.

### Sampling, Cross-Fade Blending, Events, and Attachments

- **Clip sampling:** binary search over monotonic timestamps with linear interpolation (`mix`) for translation/scale and shortest-path spherical linear interpolation (`slerp`, negating opposing hemispheres when `dot(q0, q1) < 0`) for rotation.
- **Cross-fade blending:** `.play("run", loop: true, blend: 0.2)` snapshots the current evaluated TRS pose (even mid-blend) and smoothly interpolates toward the target clip over the blend duration.
- **Playback controls:** looping or clamped playback, positive/negative/zero `.speed(...)`, explicit `.time(...)` scrubbing, and `.stop()`.
- **Animation events:** fires clip-embedded events and custom `.events(["walk": [[0.25, "step"]]])` markers across forward playback, reverse playback, and loop wraparound, invoking `on animationEvent(name)` (also accepting `(name, nodeId)` or `(name, nodeId, clip)`).
- **Joint attachments:** `.attach("rightHand")` on child `Mesh`, `Group`, or `Panel3D` nodes—or `.attach(to: "hero", joint: "rightHand")` on sibling 3D nodes—inherits the joint's full world transform (position and rotation) every frame.

## Language Reference

```loom
import g3d

state clip = "walk"
state lastEvent = ""

on animationEvent(name) { lastEvent = name }

Scene3D(camera: .perspective(fov: 45, position: [0, 2.2, 5], target: [0, 1, 0])) {
    Light(.ambient, intensity: 0.5)
    Light(.directional, intensity: 0.9, direction: [-0.4, -1, -0.5])
    Model("hero.usdz") {
        Mesh(.box).size([0.08, 0.7, 0.04]).position([0, 0.35, 0]).attach("rightHand")
        Panel3D(.texture, width: 1.4, depth: .front) {
            Text(clip).color("#ffffff").padding(h: 8, v: 3).background("#101726cc").cornerRadius(7)
        }.position([0, 0.5, 0]).attach("head")
    }
    .position([0, 0, 0])
    .play(clip, loop: true, blend: 0.2)
    .speed(1.0)
    .events(["walk": [[0.25, "step_l"], [0.75, "step_r"]]])
    .id("hero")
}
```

### Modifiers

- `Model("asset.usdz")` — loads a model asset from the plugin package (`assets/`), registered library, or app bundle (via XPC).
- `.play(clip, loop: true, blend: 0.2, speed: 1.0, time: nil)` — plays a named animation clip with optional looping, cross-fade seconds, speed, and initial seek time.
- `.stop()` — stops clip playback.
- `.speed(factor)` — sets playback speed multiplier (negative plays in reverse).
- `.time(seconds)` — seeks playback time.
- `.events(["clip": [[time, "eventName"], ...]])` — adds custom keyframe event markers.
- `.mix("clip", weight: 0.5, joint: "chest", sync: true, loop: true)` — blends a layer clip over the playing one (up to 4 per model).
- `.attach("jointName")` / `.attach(to: "modelId", joint: "jointName")` — attaches a 3D node or `Panel3D` to a skeleton joint.

### Imperative `g3d` APIs

- `g3d.play(id, clip, loop?, blend?, speed?)` — switches clip imperatively.
- `g3d.stop(id)` — stops playback.
- `g3d.setSpeed(id, speed)` — updates playback speed.
- `g3d.setTime(id, seconds)` — seeks clip time.
- `g3d.jointPosition(id, joint)` — returns `[x, y, z]` world coordinates of a joint, or `nil`.
- `g3d.clips(id)` — returns `[string]` list of animation clip names.
- `g3d.joints(id)` — returns `[string]` list of skeleton joint names.

All `Model` modifiers compile into `PropKey.node3d` records with zero `.loomb` wire format changes. Completion metadata and inline docs live in `LoomCompiler` (`SyntaxAPI.swift`, `DocCatalog.swift`, `CompletionIndex.swift`, `Docs/language.md`).

## Plugin Packages (`LoomPlugins`)

Plugins may bundle `.glb`, `.gltf`, `.usdz` and `.obj` files under `assets/`. Bundling either format or using `Model(...)` requires an [`assets.3d` manifest permission](../plugins/permissions.md) with a publisher reason. The install review shows the grant and its risk. Foreground views resolve models only while the grant is active:

- **Integrity verification:** every `.glb` / `.gltf` / `.usdz` / `.obj` asset requires a verified SHA-256 hash—either per-asset in `plugin.json` (`"assetHashes": { "assets/hero.usdz": "<64-hex-sha256>" }`) or via package-level `integrity.sha256`. Any mismatch rejects the package.
- **Executable & bytecode blocking:** `.loomb`, `.metallib`, `.dylib`, `.so`, `.scn`, and scripts are rejected by path rules. Raw bytes are additionally inspected to reject Mach-O, ELF, `#!`, `LOOM`, and `MTLB` magic headers, non-ZIP `.usdz` files, `.glb` files without the `glTF` magic and container version 2, `.gltf` files that are not NUL-free JSON objects, and NUL bytes inside `.obj` files.
- **Size caps:** max 4 MiB per model file, max 6 MiB total raw model assets, max 16 models per package with at most 32 animation clips each (32 models with up to 64 clips each when `minimumEngineVersion` is 1.8.0 or higher), max 16 MiB per imported payload (`ModelPreviewLimits.plugin`), max 32 MiB total imported payloads across the package.
- The package checks all source asset hashes and sizes before requesting an XPC import on install or reload. `ModelPreviewService` uses its plugin-specific format and size limits. The app validates the returned payload again and keeps it in memory. The model resolver uses package-relative names. Plugin model bytes are excluded from the image decoder, and queries resolve against the calling view. `Scene3D` is permitted in foreground plugin views with shaders, physics, and particles disabled.

## Demo, Gallery, Fuzzing, and Performance

- **Demo scene:** `tools/loom-lab/demos/games/character.loom` (interactive WASD/Arrows walk, `R` run toggle, `Space` jump, `1`/`2`/`3` poses, sword attached to `rightHand`, `Panel3D` head badge, `on animationEvent` HUD) with fixture asset `tools/loom-lab/demos/models/hero.usdz`.
- **glTF gallery page:** `g3d-gltf` (`"glTF characters"`) right after `g3d-models`: `robot.glb` from `DemoGLTF3D` (written by `GLTFWriter`: a 17-joint skin over capsule geometry, a textured face, a rigid animated antenna node, a morph target baked at weight 0.35, and `idle`/`walk`/`run` LINEAR, `wave` CUBICSPLINE, `dance` STEP and `jump` clips), with clip buttons, cross-fade and speed sliders, a `Run mix` slider (`.mix("run", weight:)` synced to the walk), a `Wave layer` toggle (`.mix("wave", joint: "chest")`), a lantern with a point light attached to `leftHand`, a six-robot instanced crowd, and `Inspect` (`g3d.clips`, `g3d.joints`, `g3d.jointPosition`). loom-lab registers it in-process (`DemoModels.register()`); the Debug app serves it through the real `ModelPreviewService`. `LoomLab --shot gallery:g3d-gltf out.png set:wave=true wait:1 --width 1120 --height 620` renders it.
- **Gallery page:** `g3d-models` (`"Animated 3D models"`) in the `Loom3D` section of the [demo pages](../tools/editor.md#demo-gallery), with Solo / 12 / 50 crowd toggle, clip buttons, speed and cross-fade sliders, and attachment toggles.
- **Payload decoder fuzzing:** `loomc fuzz --targets modelPayload --seconds 610 --seed 20261124` mutates valid v1/v2 payloads and random blobs (bit/byte flips, extreme integer/NaN/Inf patches, header fuzzing, truncation, trailing bytes, splices) across `.untrusted`, `.plugin`, and `.standard` limits, re-encodes valid outputs, builds `Model3DAsset`, and evaluates `AnimationPlayer3D` + CPU skinning.
  - The Release run on Apple M5 Pro on 2026-11-24 covered **12,425,000 cases in 610 s**, with zero crashes, hangs, or failures.
- **glTF fuzzing:** `loomc fuzz --targets gltf` mutates the demo robot, a textured two-node quad (`.glb` and embedded `.gltf`) with byte flips, extreme integers, truncation and splices, and with structural JSON edits (removed keys, swapped types, extreme numbers, duplicated or dropped array entries, truncated BIN chunk) re-packed into valid GLB containers; it imports under `.untrusted` and `.plugin` limits, and every accepted model must re-encode, decode, build a `Model3DAsset` and evaluate clips with a `.mix` layer. `loomc fuzz --targets gltf --seconds 600 --seed 20261125` (Release, Apple Silicon, 2026-11-25) covered **1,321,000 cases** with zero crashes, hangs or failures.
- **glTF performance** (`LoomLab --models3d-bench --frames 1200 --count 50 --model robot.glb [--mix]`, Release, Apple Silicon, same 392×640 @ 2× scene as below). Importing the 294 KB `robot.glb` (about 6,700 triangles, 19 joints, 6 clips, a 256×128 texture) takes **0.87 ms** at best and 1.7 ms on average under plugin limits, and yields a 438 KB payload.

| Benchmark | Instances | Draw calls | CPU avg (p95) | Main-thread instr | GPU avg | Memory |
|---|---|---|---|---|---|---|
| 50 `hero.usdz`, same run | 51 | 4 | 0.235 ms (0.375) | 0.81 M/frame | 0.234 ms | 60.3 KB asset, 2.58 KB / character |
| 50 `robot.glb` (5 primitives each) | 251 | 12 | **0.248 ms** (0.394) | 1.05 M/frame | 0.739 ms | 470 KB asset, 4.14 KB / character |
| 50 `robot.glb` + `.mix` run (synced) and wave (chest mask) layers | 251 | 12 | **0.281 ms** (0.438) | 1.40 M/frame | 0.735 ms | 4.14 KB / character |
| 50 `robot.glb` culled off-screen | 1 (50 culled) | 2 | 0.199 ms (0.363) | 0.33 M/frame | 0.192 ms | — |

- **Release performance from the original feature branch** (`LoomLab --models3d-bench --frames 1200 --count 50`, Apple M5 Pro, 392×640 @ 2×, 4× MSAA + shadows, 120 Hz budget = 8.33 ms). The benchmark requires a working Metal renderer.

| Benchmark | Instances | Draw calls | CPU avg (p95 / max) | Main-thread instr | GPU avg | Memory |
|---|---|---|---|---|---|---|
| 50 animated skinned characters (on-screen) | 51 | 4 | **0.119 ms** (0.253 / 0.384 ms) | 0.926 M/frame | **0.431 ms** | 60.3 KB shared asset, **2.56 KB / character** |
| 50 animated skinned characters (culled off-screen) | 1 (50 culled) | 2 | **0.070 ms** (0.133 ms p95) | 0.420 M/frame | **0.197 ms** | — |
| Non-3D `contacts.loom` (10,000 rows, Release) | — | — | 7.23 ms open, 0.103 ms select, 0.059 ms scroll | 2.05 M/select | — | 16.6 MB (`has3DPlugin=false`, `hasModels=false`) |
| Non-3D `settings.loom` (Release) | — | — | 1.59 ms compile, 27.7 µs decode | — | — | 2,090 B binary (`applies3D=false`) |
