# Loom3D

> Mirrored to the engine repo as [docs/loom3d.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/loom3d.md). Edit it there first, then copy the change here.

A Metal 3D engine for Loom: voxel games and 3D scenes written in `.loom`. The language side is `packages/Loom/Sources/LoomCompiler/Docs/scene3d.md` (`loomc docs language`). This page covers the engine. Fixed-step timing, collision layers, the follow camera rig and the navmesh are in [Game core](game-core.md).

## Isolation

- `Loom3D` is its own SwiftPM target in `packages/Loom`. It depends on LoomCore, LoomUI and Loom3DPhysics (rigid bodies, [loom3d-physics.md](loom3d-physics.md); a scene creates a world only when a node has `.body3d`), and nothing depends on it. A host that wants 3D links it and calls `Loom3D.install()` once (the app does at launch, in `installLoomEngines()`); it plugs in through the same `LoomPlugins.register` point as Loom2D.
- LoomCore knows only data: `PropKey.scene3d` (the camera, background and fog record of a `Scene3D(camera:)`) and `PropKey.node3d` (one record per node), appended after `allow` so old `.loomb` files decode unchanged, stored in `Style`'s rare effects box; the `g3d` library declaration, whose pure functions forward to `LoomStandardLibrary.pluginQueries` (empty until Loom3D installs them); and a `voxels` top-level declaration in the compiler.
- Layout and the renderer stop at a `Scene3D` that has a `scene3d` property: layout gives it the proposed size and doesn't visit its children, and the renderer doesn't walk them, so 3D nodes are elements without frames or layers. The cost for other documents is one `kind == .scene3D` comparison in each.
- The compiler parses `.name(args)` (an enum case with arguments, a syntax error before) as a record `["case": "name", "_0": first positional, label: value…]`, which cameras and materials use.

## Nodes

- `Mesh`, `Light`, `Voxels` and `Terrain` compile to `rect` nodes and a 3D `Group` to a `zstack` node, each with one `node3d` record built from its arguments and its 3D modifiers (`position`, `rotation`, `scale`, `size`, `material`, `color`, `move`/`wrap`, `spin`, `tag`, `castShadow`, `receiveShadow`, `visible`). Other modifiers (`id`, `animation`, `hidden`, `onTap`) stay ordinary properties. The record is one expression, re-evaluated only when the state or loop item it reads changes.
- `LoomScenePlugin` keeps a `Node3D` per element in the element's otherwise unused `renderObject`, and a flat array of nodes in depth-first order with parent indices. After every render it walks only the scene's touched children (the renderer leaves their `touched` flags set because it stops at the scene): a changed record is re-applied, and a `.children` or `.created` mark, a hidden element or a node whose element is gone rebuilds the array.
- `.animation(d)` on a node tweens position, rotation and scale from the shown value to the new one over `d` seconds (cubic in-out) on the scene clock. `.move(v, wrap:)` and `.spin` are evaluated from the scene clock (`position + v·t`, wrapped), so traffic, logs and trains cost no document work.
- Every frame (or once after a change), `Scene3DModel.update` computes local and world matrices, the instance matrix (world · size) and a world box per drawable node, and unions children's boxes into their groups (for `g3d.hit` on groups).

## Renderer

- One `CAMetalLayer` per scene, added to the scene element's layer. The device, queue, pipelines (main pass with 4x MSAA, shadow pass), depth state and comparison sampler are created once per process from a Metal source string (about 100 ms on first use).
- Batching: nodes are grouped by (mesh, material kind) into batches, rebuilt only when a node's mesh or material changes. Per frame, visible nodes are counted per batch, prefix-summed, and written straight into the frame's buffer: 512 bytes of uniforms followed by 80-byte instances (matrix, RGBA8 colour, material and shadow flags, roughness and metalness). One `drawIndexedPrimitives` per batch per pass. Buffers are triple-buffered behind a semaphore that never blocks (a frame with no free buffer is skipped) and grow geometrically, so a steady scene allocates nothing.
- Culling: a node's world box against the six frustum planes (with a 2-unit margin while shadows are on, so casters just outside still shadow the view).
- Shading: vertex colour (voxel palette, ambient occlusion in alpha) × instance colour. Unlit, lambert (hemisphere ambient, the directional light, up to 4 point lights) and PBR-lite (normalised Blinn-Phong specular from roughness, metalness tints the reflection, Schlick fresnel). Linear distance fog.
- Shadows: the first directional light renders a 1024² `depth32Float` map with an orthographic box around the camera's target, sized from the view, snapped to whole texels so it doesn't shimmer when the camera moves; 4 hardware-filtered comparison taps.
- Memory: the MSAA colour and depth targets are memoryless on Apple GPUs (private elsewhere). Drawables plus the shadow map are capped by trust (24 / 96 / 256 MB) by lowering the layer's scale.
- No Metal device (or `Loom3D.forceNoMetal`): the scene shows "3D needs Metal".

## Clock and input

- The clock is `LoomView.loomFrames`, the shared visible-only display link. It runs while something moves, tweens, a follow camera is catching up, or the document has `on tick`, and stops otherwise; a change then draws one frame at once.
- Per frame: advance the scene clock (`dt` clamped to 0.1 s), update transforms, run `on tick(dt)` (every frame for app screens, 60/s for user documents, 30/s untrusted) whose state changes sync before drawing, move the follow camera (exponential smoothing), draw.
- `on key(code, down)` from `LoomViewPlugin.keyDown/keyUp` (a document with key handlers takes focus when its scene attaches or is clicked); `on tap3d(id, x, y, z)` from a ray through the click: mesh bounds in local space, terrain surface intersections, and the ground plane `y = 0` when nothing is hit.
- Watchdog: a scene whose frames take longer than the budget (4 / 8 / 12 ms by trust) 30 times in a row is paused until its `Scene3D` arguments change.

## Composite transforms

- Several plugins run in one view (`LoomView.plugins`, one per registered factory that applies). Each declares `needs` (`.transforms` for layer transforms, `.hitMapping` for taps and hover), a `transformOrder` (Loom2D bodies 100, Loom3D panels 200) and whether it `ownsPose` (a body owns `.offset` and `.rotation`, which only seed it).
- `attachPlugins` builds a `LoomTransformComposer` only when some plugin needs transforms or hit mapping, and gives it to the renderer only for `.transforms`. `Renderer.placesChildren` (stack culling) checks that pointer, so Loom3D without `Panel3D`, Loom2D without `.body` and every document without plugins keep culling, and the renderer's only extra cost stays one nil check per `applyTransform`.
- The final transform is `local · contribution(order 100) · contribution(order 200) …` (CA concatenation order: local first). `local` is `Renderer.localTransform`: scale, rotation3D and matrix, plus offset and rotation when no contributing plugin owns the pose. Plugins that write transforms every frame (Loom2D's frame loop, Loom3D's panel placement) call `LoomView.composedTransform(element, from: self, t)`, which substitutes their fresh value and asks the other transform plugins for theirs.
- `.animation`: when `local` changes on an element that has a contribution, the renderer doesn't let CA animate `transform` (a CA animation would freeze the per-frame writes); the composer records a tween (matrix entries interpolated, the element's curve: named timings and cubic béziers solved, springs analytically) and drives it on `loomFrames` until it ends. It remembers the last `local` of animated elements only in views with a composer.
- Hit testing maps the point through the inverse of the composed transform about the element's centre: affine transforms by the 2×2 inverse, projective ones by solving the plane homography (a point behind the camera misses).

## Panels

- `Panel3D(.layers | .texture, width:, depth:)` compiles to a `zstack` with a `node3d` record (`kind: "panel"`, only position, rotation, scale, move, spin, tag, visible, shadows and material taken as 3D modifiers) and a `panel3d` record (mode, width, depth); `PropKey.panel3d` is appended after `node3d`. A `Scene3D` that contains panels also gets `panel3d: true`, so layout and the renderer look for panels only in those scenes (`Element.forEachPanel3D`, through groups, `for` and `if`).
- Layout sizes each panel with a proposal of 320 × ∞ and places it at the scene's origin; the renderer walks panels (not other 3D nodes) into the scene's layer and records which were touched. The scene model keeps panel nodes in `panelNodes` (the element's `renderObject` is its layer) and doesn't walk into their 2D subtree.
- After every camera update `placePanels` computes, per panel, `viewport · viewProj · world · diag(u, −u, u)` (u = world units per point) as a `CATransform3D` about the layer's centre. `.layers` panels get it as their layer transform (composed with their own local transform); a panel with a corner behind the camera is hidden. `depth: .auto` casts a ray from the eye to the panel's centre against the nodes' boxes: a hit before the centre puts the panel under the Metal layer (`zPosition` below 0, the Metal clear made transparent and a backdrop layer of the scene's background added); others sit above it, ordered far to near. Panels under the scene, hidden or occluded refuse taps (`hitTransform` maps everything outside).
- `.texture` panels keep their layers (with a zero-scale transform, so they aren't composited) and `CALayer.render(in:)` draws them into one of two `IOSurface`s per panel (ping-pong, so the GPU never reads the one being written), wrapped as `MTLTexture`s without a copy. A panel is redrawn when the renderer touched it, and from the presentation tree for 0.45 s after, so toggles and presses animate. Total texture memory is capped (8 / 32 / 64 MB by trust) by lowering the scale. Each panel is one draw of a unit card (cull mode none, premultiplied blending, discard below 1/255 alpha) with the scene's lighting, shadows (it also casts into the shadow map) and fog; `.material(.unlit)` turns lighting off. Taps use the same projective mapping as `.layers` panels.
- A `Physics` container inside a panel is a surface in 3D: body transforms compose under the panel's projection by layer nesting, and `CALayer.convert` (used by Loom2D's pointer code) inverts the projection. A `Scene3D` inside a body moves with its layer, and `tap3d` maps through it the same way.

## Terrain

`Terrain(size: [columns, rows], cell:, height:, style:, step:, colors:, steep:)` defines a grid of cells centred on the node's local XZ plane. The height samples include both outer edges. The sources are a constant `.flat(h)`, authored vertex rows `.grid([[…], …])` and seeded fractal value noise `.noise(seed:, amplitude:, scale:, octaves:)`. Each terrain instance reads one dense row-major Float array. Equal source arguments share the initial array through copy-on-write. Meshing, normals, picking, surface queries and physics read those samples, and a brush writes into the instance’s array. Each octave interpolates four hashed integer lattice points with cubic smoothstep. Bulk fills reuse the four corner values across adjacent samples in a lattice cell. Single-precision arithmetic and fixed-width wrapping integer operations give the same bit patterns on arm64 and x86_64. A 513×513 sample comparison with seed 7, amplitude 6, spacing 0.5, scale 24 and four octaves produced the same 64-bit hash, `c7c28584891980a9`, on both architectures.

- **Smooth surfaces.** Each tile shares indexed vertices and splits each cell along the same diagonal as the physics heightfield. A one-sample border supplies neighbour heights for vertex normals across chunk boundaries. RGB interpolates between height stops and blends towards `steep:` with increasing slope.
- **Block surfaces.** A column takes its lower-X, lower-Z sample rounded to a multiple of `step:`. The mesher greedily joins equal, AO-compatible tops. A column emits a wall where its neighbour is lower. Vertex alpha uses the voxel mesher's four ambient-occlusion levels.
- **Rendering and edits.** Each 32×32-cell chunk retains its bounds, material, shadow flags and triangle count. Up to sixteen full smooth chunks share a vertex buffer and draw as instances with one shared UInt16 triangle strip. The buffer stores two coordinate tables and the original Float height, three normal bytes and three colour bytes for each 10-byte vertex. On Apple GPUs (Apple7 family and later, macOS 11 or newer), the fragment shader fetches the three vertices and interpolates them with hardware barycentrics. Every other GPU, and any device where that shader does not compile, draws the same packed vertices through the ordinary vertex pipeline, which reproduces the reference images exactly. Blocks store greedy quads, a tile-local table of quantised heights and colours, and four corner AO levels. Ragged smooth tiles and very small block meshes use ordinary vertices. CPU mesh staging is released after a successful upload. The depth pass uses the same vertices and indices.
- **Culling and shadows.** Each chunk is tested against the camera individually. The shadow pass keeps the existing padded frustum, while the colour pass omits its offscreen fringe. With an unchanged directional light and shadow map, rigid terrain scenes recompute depth in the union of the previous and current caster bounds. The renderer clears that rectangle and redraws intersecting batches. Changes to geometry, light projection or shadow target invalidate cached depth. Models, deformables and panels use the full shadow pass.
- **Brush.** Equal terrain arguments share their original mesh pages. `g3d.sculpt(id, x, z, radius, amount)` applies a circular world-XZ brush with smooth falloff. Picking, surface queries and collision read the edited samples immediately. Only chunks whose samples, normals or AO depend on an edit are queued. Smooth edits can upload changed rows and keep reading unchanged vertices from the original GPU page. Edits survive reevaluation and transform changes. Changing a terrain argument resets that instance.
- **Scheduling.** Noise and authored grids above 4,096 cells fill on a serial background queue. When a collidable owner first requests a dense source, that queue also prepares its tile height ranges. Small grids and constant fills are prepared synchronously. Simulation and document ticks start once all admitted terrain samples and static bodies are ready. Mesh workers take immutable sample snapshots. At most two batches run across the process and each uses at most two workers. A scene installs at most 32 chunks in one display tick, visiting terrain instances in turn. Edits arriving during a build remain queued. Paused scenes can finish their visual builds and the frame watchdog can stop them.
- **Physics.** Adding `.body3d()` or `.body3d(.static)` creates one static body with one native heightfield shape per 32×32-cell tile. The shape references the instance’s samples. Each tile carries its own height range and broad-phase proxy. Sculpting refits those bounds in place, wakes nearby bodies and raises supported bodies with the surface. Block collision joins quantised samples with ramps across the visual steps. Other body types on a terrain produce a compiler warning and use static collision.
- **Surface queries and picking.** `g3d.height(x, z, id)` returns world Y. `g3d.normal(x, z, id)` returns the geometric unit normal. Both default to the first admitted terrain and return `nil` outside it. Picking transforms the ray into the grid, traverses cells in distance order and solves the face intersection, including visible step walls. `on tap3d(id, x, y, z)` receives the nearest world point. `g3d.pick(x, y, true)` returns that hit as a record, and the two-argument form returns the id.

### Terrain measurements

Release LoomLab on arm64 macOS 27.2.1, 2026-11-27. Each Juniper Ridge scene uses the same world extent and 1,200 steady ticks. Arrows compare the original native heightfield with the packed terrain renderer. Full time starts before view construction and ends after the last mesh tick and GPU completion. Loading tick time excludes the drawable wait.

| Cells | Load ticks | First full (ms) | Slowest load tick (ms) | GPU (ms) | Draws | Colour triangles | Body / visual footprint (MiB) |
|---|---|---|---|---|---|---|---|
| 64² | 3 → 2 | 32.0 → 32.8 | 1.001 → 1.576 | 0.402 → 0.393 | 14 → 8 | 37,952 → 37,952 | 127.2 / 126.1 → 125.5 / 125.6 |
| 256² | 33 → 3 | 308.0 → 43.0 | 1.128 → 1.771 | 0.722 → 0.690 | 106 → 10 | 132,160 → 113,728 | 143.1 / 142.5 → 131.1 / 131.3 |
| 512² | 130 → 9 | 1,185.6 → 96.0 | 1.488 → 1.547 | 1.550 → 1.314 | 360 → 25 | 392,256 → 330,816 | 190.2 / 190.3 → 143.1 / 145.2 |

At 512², retained CPU mesh data fell from 11.48 MiB to 5.97 KiB. Terrain Metal allocations fell from 11.06 MiB in 354 buffers to 2.75 MiB in 17. The 513×513 Float samples occupy 1,052,676 logical bytes. Drawable, multisample depth and shadow budgets are independent of terrain size. The remaining size-dependent footprint includes allocator pages and driver-owned pages.

Five further passes across all six fixtures gave median visual-only footprint deltas of 5.50 MiB at 256² and 16.59 MiB at 512² over 64². The largest deltas were 6.11 and 17.00 MiB. The worst time to full terrain across those passes was 47.94 ms at 256² and 97.83 ms at 512². Peak loading time was 1.978 ms excluding drawable acquisition and 2.992 ms of thread CPU including it. In the final visual-only 512² run, full geometry took 116.48 ms and the peak tick reached 2.127 ms, or 3.272 ms of thread CPU including drawable acquisition. GPU time was 1.824 ms in that run and 1.185–1.230 ms in the five repeats.

On the same GPU, forcing the ordinary vertex pipeline gave visual-only deltas of 8.7 and 27.8 MiB at 256² and 512², and 1.171 ms GPU time at 512². Most of that extra memory is the tile renderer's storage for interpolated vertex outputs, which immediate-mode Intel and AMD GPUs do not keep.

For a 512² document that starts directly in block style, preparing the cached shadow pass reduced draws from 330 to 161 and median GPU time from 0.690 to 0.521 ms over three fresh processes. All 73,866 colour triangles remained and the fixed-pose image matched the reference exactly.

Run `LoomLab --game3d-bench --sculpt` for the 512² smooth demo or add `--blocks`. Each of 240 ticks applies a radius-three world-space brush. Timings cover the brush action and main-thread tick, excluding drawable acquisition. Bytes count mesh data submitted to Metal.

| Style | Mean (ms) | p95 (ms) | Max (ms) | Uploaded bytes/frame |
|---|---|---|---|---|
| smooth | 1.058 → 0.398 | 1.367 → 0.456 | 1.515 → 0.485 | 92,712 → 85,100 |
| blocks | 0.398 → 0.480 | 0.460 → 0.520 | 0.536 → 0.544 | 39,367 → 27,759 |

The single-worker construction benchmark uses noise seed 7, amplitude 6, scale 24, four octaves and 0.5-unit cells. Fill and total build figures are medians of seven alternating runs. The last column gives the largest individual chunk time across those runs.

| Cells | Style | Height fill (ms) | Triangles | All chunk builds (ms) | Slowest chunk (ms) |
|---|---|---|---|---|---|
| 128² | smooth | 0.561 → 0.292 | 32,768 → 32,768 | 0.655 → 0.366 | 0.316 → 0.066 |
| 128² | blocks | 0.366 → 0.094 | 11,980 → 11,980 | 1.274 → 1.163 | 0.120 → 0.127 |
| 256² | smooth | 1.413 → 0.315 | 131,072 → 131,072 | 2.418 → 1.365 | 0.074 → 0.159 |
| 256² | blocks | 1.405 → 0.310 | 47,022 → 47,022 | 4.528 → 4.040 | 0.127 → 0.284 |
| 512² | smooth | 6.545 → 1.214 | 524,288 → 524,288 | 10.876 → 5.428 | 2.820 → 0.354 |
| 512² | blocks | 6.578 → 1.150 | 187,284 → 187,284 | 18.546 → 17.374 | 4.810 → 2.045 |

## Limits

| Trust | Nodes | Triangles drawn | Terrain cells per axis | Drawables + shadow map | Frame budget | `on tick` |
|---|---|---|---|---|---|---|
| untrusted | 500 | 100k | 128 | 24 MB | 4 ms | 30/s (and 30 fps) |
| user | 5000 | 1M | 256 | 96 MB | 8 ms | 60/s |
| app | 20000 | 4M | 512 | 256 MB | 12 ms | every frame |

The combined cell budget across terrains is the square of the per-axis limit. Chunks count towards the node limit and visible triangles towards the draw limit. Literal sizes and authored grid dimensions are checked at compile time. Runtime dimensions clamp to the view's trust. Cell spacing and block step are 0.01…100, elevations −1024…1024, noise amplitude 0…1024, scale 0.01…65536, octaves 1…8 and colour stops at most 16. Non-finite numeric inputs use finite defaults.

Voxel models are at most 64 per side and 60 colours (checked by the compiler, and again when a model decodes at run time); parameters are clamped and non-finite values ignored. `Loom3DTests.testRandomNodeValuesNeverCrash` and `RobustnessTests.testRandomScene3DSyntaxNeverCrashes` fuzz the values and the syntax.

## Benchmarks and demos

- [Juniper Ridge](../../../tools/loom-lab/demos/games/terrain.loom) places trees and rocks using the sampled surface height. Arrow keys roll the ball, clicking sculpts, L reverses the brush, B switches styles and R returns the ball to the ridge. The Loom3D gallery also includes a procedural landscape. To capture a settled block scene, run `LoomLab --shot demos/games/terrain.loom terrain-blocks.png --app key:b steps:130` from the lab directory.
- `tools/loom-lab/demos/games/mossling.loom`: **Mossling Post**, an original voxel lane-hopping game in one file (six voxel models declared at its top). Mossling, a moss sprite with a maple-leaf hat, carries mail uphill: ochre meadows with maples (obstacles), plum cobble roads with pumpkin carts, teal canals crossed only standing on drifting reed rafts (ridden by adding the lane's speed), and brass tram lines whose lantern posts blink while a tram is within 13 units. Arrows or WASD hop (a 0.14 s arc with squash and stretch, computed in `on tick`), one point per row and +3 for every fifth row's mailbox; Space or R starts the next round with a new seed. Lanes are a 30-row window of records generated by pure functions of the row and seed (`random(seed, n)`), streamed by removing the oldest and appending one per new row. Traffic, rafts and trams are `.move` nodes, so per frame the document only advances the hop and checks `g3d.hit`. `Loom3DTests.testMosslingGameStepIsDeterministic` plays it twice with the same keys (headless) and compares every state slot.
- `LoomLab --game3d-bench --doc file.loom --sculpt [--blocks]` applies one radius-three brush per tick to `ridge` for 240 ticks. It reports tick mean, p95, maximum and uploaded mesh bytes per frame. The optional `--vm-footprint` prints the Darwin physical-footprint ledger after the measurement.
- `LoomLab --game3d-bench [--frames N] [--doc file.loom]` runs the game with scripted hops (restarting after each death) and `field2000` (2000 spinning voxel bushes, one batch) for 1200 frames at 120 Hz in a 392×640 window at 2x, app trust, waiting for the GPU after every frame. It prints CPU ms per frame (the plugin's whole frame: clock, `on tick` and its re-render, transforms, culling, instance writes and encoding, excluding the wait for a drawable, which is vsync), p95 and max, M instructions per frame, GPU ms per frame from the command buffer's GPU start and end, memory, and the growth of malloc blocks in use. The sentinel runs it as `game3d-bench` for changes in Loom3D and loom-lab.
- Numbers on this Mac (Release, 2026-11-21): mossling 301 nodes, 162 instances in 18 draws, 17.7k triangles: 0.23 ms CPU (p95 0.27), 1.02 M instructions, 0.38–0.51 ms GPU per frame. field2000: 2003 nodes, about 760 visible instances in 4 draws, 82k triangles: 0.22 ms CPU, 1.63 M instructions, 0.52 ms GPU.
- Allocations: field2000 (no document work per frame) holds its malloc block count flat over 3600 frames, so the renderer allocates nothing at steady state. A document with `on tick` grows by about 1 block per `LoomView.handle` call that changes nothing and 3 per call that changes a slot (14 when a `Text` shows it), with or without Loom3D (`--doc` with a plain `Text` reproduces it): that growth is in the shared handler/update path, not in this engine.
- Shots: `LoomLab --shot demos/games/mossling.loom out.png --width 392 --height 640 --app key:up key:up key:right key:up`.
