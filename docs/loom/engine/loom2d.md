# Loom2D

> Mirrored to the engine repo as [docs/loom2d.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/loom2d.md). Edit it there first, then copy the change here.

Rigid-body physics for Loom: mini games, and physics effects on ordinary views in any screen. The language side is `packages/Loom/Sources/LoomCompiler/Docs/physics.md` (`loomc docs language`). This page covers the engine.

See [Physics in Loom](physics.md) for deformable bodies, field and joint extensions, events and queries, and [Game core](game-core.md) for the game loop, camera, tilemaps, sprites, the platformer controller and pathfinding.

## Isolation

- `Loom2D` is its own SwiftPM target in `packages/Loom`. It depends on LoomCore and LoomUI, and nothing depends on it. A host that wants physics links it and calls `Loom2D.install()` once. The app links it and installs it at launch (`installLoomEngines()` in `LoomUIInstall.swift`, called from `main.swift`), so every screen and the editor can use physics.
- LoomCore knows only data: `PropKey.physics` (a `Physics` container is a `ZStack` with that property) and `PropKey.body`, both stored in `Style`'s rare box, plus the `p2d` library declaration. Its actions forward to `LoomStandardLibrary.pluginActions`, which stay empty until Loom2D installs them.
- LoomUI has one generic plugin point, `LoomPlugins.register { view, document in plugin? }`, shared with Loom3D (see "Composite transforms" in loom3d.md):
  - the factories run once per document load, and only when at least one is registered (an empty-array check otherwise);
  - a view with no plugin pays one `isEmpty` check per update and per mouse event;
  - the renderer pays one optional check per `applyTransform` call. That pointer (the transform composer) is nil unless a plugin declares `needs: .transforms`; `LoomPhysicsPlugin` does only when the document has a `.body`, so a confetti-only `Physics` keeps stack culling.
- The proof is the sentinel: no pixel or instruction change in the existing scenes (see the claim file for the run).

## Runtime

- `LoomPhysicsPlugin` keeps one `P2World` per view. After every render it walks only the `Physics` container's subtree. It creates a body for each new element with `.body`, destroys bodies whose elements are gone, and moves static and kinematic bodies that the layout moved. Dynamic bodies own their position after creation.
- A body starts at its element's layout frame, plus `.offset` and `.rotation`. From then on its layer gets `transform = local · rotate(angle) · translate(body - layout centre)`, where `local` is the element's own scale, rotation3D and matrix, composed (and tweened) by `LoomView.composedTransform`. Frames, layout and contents never change, so there is no relayout and no repaint per frame. The renderer asks the plugin for the transform whenever it re-applies the element's geometry, so a re-render never snaps a body back.
- The clock is `LoomView.loomFrames`, the shared visible-only display link (no frames while hidden, occluded or minimised; at most 30 fps for untrusted documents). It runs a fixed 120 Hz step, at most 4 steps per frame (time beyond that is dropped), and interpolates between the last two steps. All awake bodies are written in one `CATransaction` with actions disabled. When every body is asleep it writes the final transforms, runs `on settle()` and unsubscribes, so an idle world costs zero CPU. Actions, drags, new bodies and container resizes start the clock again.
- Input: `mouseDown` over a body with `drag: true` creates a mouse joint (6 Hz, damping 0.7, force 1000·m·g). A body with `onTap` gets the tap. Without either, `on tap(x, y)` gets the click in container coordinates (also when the document has `on drag`: a press on such a body that doesn't move runs `on tap` on release).
- Events: begin-touch events go to `on collide(a, b, speed)` and sensor entries to `on sensor(sensor, visitor)`, at most 16 of each per frame, after the frame's transforms are written.
- Joints (`.joint(...)`, `PropKey.joint`, a list of records compiled from every `.joint` modifier of an element): after each render's body walk, `syncJoints` builds the joints of bodies whose spec is new, once every `to:` id resolves (a body, or an element with that id whose laid-out centre is recorded during the walk; the walk records ids only in documents that use joints). Each `JointRecord` keeps its world joints, chain links and rope layer. Removing a body destroys its own records and those of bodies jointed to it, which are rebuilt when the target comes back; ids are never reused while a record holds them. A world-anchored joint (no `to:`, or a non-body element) moves its anchor when the layout moves (`P2World.setJointAnchorA`). Joints between two non-dynamic bodies are refused (their solver rows would divide by zero). A `.rope` with `links:` is n dynamic capsule links (category bit 31, so links don't collide with each other) pinned by revolute joints, plus a max-length rope from end to end so the chain can't stretch, drawn as one `CAShapeLayer` path behind the bodies that is rebuilt only while a link is awake.
- Scroll inertia: `LoomViewPlugin.didScroll` (called from `LoomView.applyScroll`, the funnel of native and custom scrolling) shifts every jointed dynamic body by `inertia · Δoffset` (at most 40 pt per event) when a scroll view that contains the container moves.
- Read-back: `p2d.position/angle/positions` are LoomCore sources forwarded to `LoomStandardLibrary.pluginSources`. A watcher emits after the frame's transforms, at most every `everyMs` of the plugin's clock (the sum of frame times, so tests are deterministic), and once more on the frame the world settles; the runtime drops unchanged values, so a body at rest costs nothing. Values are rounded to 0.1 pt and 0.1°.
- Queries: `p2d.body`, `p2d.pointQuery` and `p2d.raycast` are pure library functions forwarded to `pluginQueries`; they read the world of `LoomPhysicsPlugin.current`, which every mouse, key and frame event of a physics view sets before it runs handlers.
- Game input: `LoomViewPlugin.keyDown/keyUp` (from `LoomView.keyDown/keyUp`, before focus handling) run `on key(code, down)` / `on keyUp(code)`; a click in the container makes the view first responder when the document has key handlers. `on drag/drop` come from the plugin's own press tracking (bodies with `drag: true` through the mouse joint, other bodies and empty space by pointer). `on tick(dt)` runs at the end of a frame at most `Loom2D.maxTicksPerSecond` (15 / 30 / 60 by trust) times per second; a document with `on tick` keeps the clock running (the world itself still sleeps, so a step costs only the pair update).
- Hit testing: `LoomView.walkHit` asks the composer (every plugin with `needs: .hitMapping`) for every walked element and maps the point through the inverse of the body transform about the element's centre, so taps, press and hover states land on moved and rotated bodies. A view without plugins pays one nil check per walked element.

## Solver

The design follows Box2D v3, reimplemented. Files are in `packages/Loom/Sources/Loom2D`.

- **Storage.** Every buffer grows geometrically (doubling) when a count first passes its capacity and is reused by every later step; nothing is sized from the body count up front, so a world holds about what its peak contact count needs. Steps make no allocations once the world has reached its contact count (`testNoAllocationsPerStep`; the bench reports allocations in the last half of the run separately). Bodies are split into a hot `P2BodyState` (velocity, flags, delta position and rotation: 32 bytes, all the solver touches) and a cold `P2BodySim`. Shapes, contacts, constraints, joints, tree nodes and event lists live in `P2Buffer`s: contiguous `UnsafeMutablePointer` arenas. There are no classes, ARC traffic or existentials in the step. A contact keeps its manifold anchors, not the world point (events rebuild it from body A's centre). Stage counters for the worker pool are allocated on the first threaded step. The target is built with `-enforce-exclusivity=unchecked` (as the app is): dynamic exclusivity checks on the world's stored buffers were 15–25 % of a step.
- **Broadphase.** Two dynamic AABB trees, one static and one moving, with fat AABBs (0.1 m margin). Only moved proxies query, and pairs persist in an open-addressing pair map with backward-shift deletion. A moving proxy that leaves its fat box doesn't leave the tree: its leaf takes the new box and its ancestors grow to contain it and are flagged (Box2D v3's enlarge). Every step the flagged part of the moving tree is rebuilt top-down (split at the centroid midpoint of the longest axis, at least 1/8 of the nodes on each side), reusing the freed nodes, on one worker while the others run the narrowphase (serially before it on one thread). This replaced remove-and-reinsert moves, which were a quarter of the main thread with 5000 falling bodies.
- **Narrowphase.** Circles; polygons with a radius cover rounded boxes, capsules (2 vertices) and segments. SAT with reference-face clipping and rounded-corner segment distance, speculative contacts (4 linear slops), and feature ids that carry warm-start impulses across steps.
- **Solver.** Soft step: sub-steps (default 4), with each sub-step running integrate velocities → warm start → solve with bias → integrate positions → relax. A restitution pass follows (threshold 1 m/s). Friction, optional rolling resistance, and stiffer softness against static bodies. Contact hertz is 30 (capped at a quarter of the sub-step rate), damping ratio 10, push-out capped at 3 m/s.
- **Graph colouring.** Every step the touching awake contacts are coloured greedily in contact order with one bit set per colour and body: dynamic-vs-dynamic contacts take colours 0…19, contacts with a static or kinematic body take colours 1…23 (they don't claim the other body). Contacts that find no colour go to an overflow list. The colour lives in a spare byte of the contact. Within a colour no dynamic body appears twice, so its constraints can be solved in any order and on any thread with the same result. Colouring is about 1 % of a step, so colours are not kept across steps yet.
- **Wide contact solver** (`Solver.swift`). Each colour is packed into bundles of 4 constraints in struct-of-arrays form (`SIMD4<Float>` per field). Two-point manifolds go into two-point bundles and one-point manifolds (circles, most capsule contacts) into one-point bundles, whose points live in a separate array, so circles don't pay for an empty second point. Prepare writes each lane's values straight into the bundle. A kernel loads both bodies of 4 lanes as two 16-byte rows each (velocity + flags, position delta + rotation delta) and transposes them with lane shuffles, solves normal, friction and rolling resistance for 4 contacts with fused multiply-adds, transposes back and stores whole rows of dynamic bodies only (static and kinematic lanes are read, never written). Overflow constraints get one two-point bundle each and are solved serially. `simd_max`/`simd_min`/`simd_step` (in `SIMDOps.swift`, with `mad`/`nmad` and the 2-wide min/max) replace `pointwiseMax`, whose generic path costs a scalar `Float.maximum` per lane. Eight-wide bundles were not tried: NEON is 4 wide, so `SIMD8` doubles each operation, and colours already fill 4 lanes 99 % of the time.
- **Threads.** `P2WorkerPool.shared` owns a fixed pool (up to 6 threads, at most half the cores) that sleeps on semaphores between steps. A world with at least 512 bundles runs the whole solve as one job: each stage (prepare, integrate velocities, each colour of warm start / solve / relax, integrate positions, restitution, store) hands out blocks through an atomic counter and ends in a spin barrier; joints and overflow contacts run serially on the calling thread inside the colour stages. Collide (≥ 2048 contacts), finalize (≥ 1024 awake bodies), pair finding (≥ 256 moved proxies) and continuous sweeps (≥ 64 fast bodies) compute in parallel and apply their side effects (contact creation and destruction, events, tree moves) serially in the original order. Results are bit-identical for any thread count (`testSameResultForAnyThreadCount`); `P2WorldDef.workers` (default 4) caps the threads per world, 1 turns them off.
- **Predictive AABBs.** A dynamic proxy that leaves its fat box gets the 0.1 m margin plus 2 steps of its displacement on the side it moves to, so falling and sliding bodies touch the tree a few times less. 4 steps kept settled bodies in boxes a fall had stretched: 17 % more contact pairs and memory for the same pile.
- **Continuous collision.** After the step, a dynamic body that moved more than half its smallest extent is swept against static shapes by conservative advancement on GJK distance. A bullet is also swept against non-bullet dynamic bodies.
- **Sleep.** Union-find islands over touching contacts and joints between dynamic bodies, rebuilt each awake step. An island sleeps when all of its bodies have been slow (0.05 m/s) for 0.5 s. A touching contact or an action wakes it, and kinematic bodies moving under a body keep it awake. A step with nothing awake returns after the pair update.
- **Joints.** Distance (rigid, spring, min/max), revolute (limit, motor), weld (soft linear and angular), mouse, motor, prismatic (limit, motor, spring) and wheel (spring, motor). All are soft constraints, solved in the same sub-step loop.
- **Queries.** `rayCastClosest` (circles, polygons, capsules, rounded polygons), `queryPoint` and `shapeCast` (GJK conservative advancement).
- **Determinism.** A fixed order, no hashing of addresses, colours that never share a dynamic body, and parallel phases whose side effects apply serially in the original order. The same inputs give bit-identical results on any number of threads (`testDeterminism`, `testSameResultForAnyThreadCount`).

## Particles

`p2d.burst` and `p2d.confetti` (`Particles.swift`) are a UI effect, not rigid bodies:
- **Simulation.** Struct-of-arrays buffers (position, velocity, angle, spin, flutter phase, life, size, colour, shape), grown only when a burst needs more room. Each frame integrates gravity (the container's), air drag, a sideways sway, spin and a flip (the y axis scaled by the cosine of the phase, which reads as a piece turning in 3D). Pieces bounce once off the bottom edge when `bounds` is on and fade over their last 0.6 s.
- **Metal batcher.** One `CAMetalLayer` over the container. Every live piece is a 32-byte instance (centre, two rotated half-axes, premultiplied colour, shape), and a frame is one instanced draw of a 4-vertex strip, with rectangles and circles anti-aliased in the fragment shader. The pipeline is compiled once per process. Instance buffers are triple-buffered behind a semaphore that never blocks: a frame with no free buffer is skipped. Drawables are capped at 24 MB in total by lowering the layer's scale for huge containers.
- **Drawable wait.** The time `nextDrawable` blocks (vsync) is `stats.drawableWaitMs` and is not counted in the frame time, so the watchdog never pauses a world for waiting on the display.
- **Cost when idle.** The particles share the physics frame clock (visible-only, it stops when hidden), and the clock stops when the last piece has faded and every body sleeps. The layer, its drawables and its buffers are released at that moment, so nothing stays in memory.
- **Fallback.** Without a Metal device (or with `Loom2D.forceLayerParticles`), up to 300 pooled `CALayer`s draw the first 300 pieces.
- **Limits.** 300 / 2000 / 6000 live pieces by trust. The watchdog that pauses a slow world also drops its particles.
- **Demo.** `tools/loom-lab/demos/games/confetti.loom` puts confetti over a settings screen: `LoomLab --shot demos/games/confetti.loom out.png --width 392 --height 640 --app click:195,329`. With 160 pieces a frame costs about 0.2 ms in Release (simulation, instance upload, encode and present).

## Limits

| Trust | Bodies and joints | Clock |
|---|---|---|
| untrusted (message widgets) | 200 bodies, 100 joints | 30 fps, 15 ticks/s, read-back ≥ 100 ms |
| user | 1000 bodies, 1000 joints | display, 30 ticks/s, read-back ≥ 16 ms |
| app | 4000 bodies, 4000 joints | display, 60 ticks/s, read-back every frame allowed |

All trust levels also share these limits:
- at most 4 steps per frame, and at most 16 events of each kind per frame;
- parameters are clamped (density 0.001…1000, restitution 0…1.5, friction 0…10, speeds ±20000 pt/s, scale 1…1000);
- non-finite input is ignored;
- a watchdog pauses the world after 30 consecutive frames over the frame budget (4 ms untrusted, 8 ms user, 12 ms app). It stays paused until the document changes its `Physics` arguments.

`RobustnessTests.testRandomPhysicsSyntaxNeverCrashes` and `PluginTests.testRandomBodySpecsNeverCrash` fuzz the syntax and the runtime values.

## Benchmarks

Run `LOOM_BENCH=1 swift build -c release --product loom2dbench && .build/release/loom2dbench` in `packages/Loom` (without `LOOM_BENCH=1` the instruction columns read 0). The scenes mirror Box2D's samples: large pyramid, many bodies, tumbler and joint grid. Options: `--threads N` (default 1), `--quick`, `--only <name part>`, `--steps N`, `--repeat N` (run each scene N times, for profiling), `--phases` (per-phase ms from `P2World.profile`), `--trace N` (awake bodies and contacts every N steps), `--memory` (bytes per buffer), `--stats` (touching and one-point contacts, bundles). The table has avg, median, min, p95 and max ms, instructions per step (whole process, from `proc_pid_rusage`), allocations during timed steps and during their last half, bytes per body, and instructions per awake body-step. Instructions are the number to compare on a busy machine. When a scene falls asleep at a different step in two builds (the 1000-body pile at 60 Hz settles at a chaotic moment), compare instructions per awake body-step.

Readable profiles: build with debug info and a dSYM, then record with xctrace:

```
LOOM_BENCH=1 swift build -c release --product loom2dbench -Xswiftc -g
dsymutil .build/release/loom2dbench -o .build/release/loom2dbench.dSYM
xctrace record --template 'Time Profiler' --output pyr.trace --launch -- .build/release/loom2dbench --only "100 rows" --threads 1
```

Without the dSYM the release binary's frames stay unsymbolicated. With it, inlined frames appear too. The UI per-frame cost comes from `tools/loom-lab`:

```
LoomLab --shot demos/games/bench50.loom out.png --app --cpu 4
```

That shot uses 50 text chips as bodies. The latest numbers are in the E-118 claim in the coordination repo and in `notes/engine/optimization-log.md` (area `g2d`).

## Demos

`tools/loom-lab/demos/games/`:
- `cards.loom`: throwable cards. Plain `VStack`s with `.body(…, drag: true)`; `on collide` and `on settle`.
- `bumpers.loom`: Bumper Garden. Tap to drop marbles through bumpers and a spinning kinematic paddle into sensor cups.
- `pile.loom`: Pebble Pile. A stacking game where pebbles that fall into the water sensor are lost.
- `bench50.loom`: 50 chips, the UI cost bench.
- `crane.loom`: Wrecking Crane. ← → steer a kinematic trolley (`on key`, `on tick` with a read-back of its position), the iron ball hangs on a 12-link `.rope` chain, crates fall into a water sensor.
- `dandelion.loom`: Dandelion Post. Drag the pod on its spring and let go (`on drag`/`on drop`) to fling seeds past a motorised revolute windmill into a mailbox on a prismatic lift that `p2d.motor` turns around; the aim dot is `p2d.raycast`.
- `wobble.loom`: a settings list whose 24 rows hang on two springs each (their place and the row above); `Physics(inertia: 0.35)` makes them wobble on fast scrolls.

`LoomLab --game-bench` runs crane, dandelion, wobble, bumpers, cards, bench50 and a 600-body pile for 720 frames at 120 Hz with scripted keys, drags, taps and scrolls (app trust, offscreen) and prints ms and M instructions per frame for each. The sentinel runs it as `game-bench` for changes in Loom2D, LoomUI, LoomCore, LoomCompiler and loom-lab.

Open them in the LoomLab editor, which calls `Loom2D.install()`, or render them headless with `--shot`.
