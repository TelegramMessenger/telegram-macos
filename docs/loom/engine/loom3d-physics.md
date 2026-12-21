# Loom3D physics

> Mirrored to the engine repo as [docs/loom3d-physics.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/loom3d-physics.md). Edit it there first, then copy the change here.

Rigid-body physics in 3D for Loom (E-142 part 3). `Loom3DPhysics` is a standalone SwiftPM target in `packages/Loom`. It depends only on `Loom2DAtomics` (the C atomics shared with Loom2D) and on `simd`; `Loom3D` depends on it and drives it from the `.body3d(...)` / `.joint3d(...)` syntax (see Loom3D integration below). The engine is built the same way as Loom2D ([loom2d.md](loom2d.md)), and this page follows that one.

Units are metres, kilograms and seconds. Y is up, and gravity defaults to (0, -9.81, 0).

See [Physics in Loom](physics.md) for deformable bodies, field and joint extensions, events and queries.

## API

```swift
let world = P3World()                      // P3WorldDef: gravity, workers, limits, contact/joint softness
let ground = world.createBody(P3BodyDef(type: .static))
world.addShape(ground, .heightfield(heights: h, rows: 33, columns: 33, cellSize: V3(1.25, 1, 1.25)))
let box = world.createBody(P3BodyDef(type: .dynamic, position: V3(0, 4, 0)))
world.addShape(box, .box(halfExtents: V3(0.5, 0.5, 0.5)), P3ShapeDef(density: 1, friction: 0.6, enableEvents: true))
var hinge = P3JointDef(type: .hinge, bodyA: ground, bodyB: box)
hinge.worldAnchor = V3(0, 4.5, 0); hinge.worldAxis = V3(0, 0, 1)
hinge.enableMotor = true; hinge.motorSpeed = 2; hinge.maxMotorForce = 50
world.createJoint(hinge)
world.step(1 / 60, substeps: 4)
let xf = world.interpolatedTransform(box, alpha: 0.5)
```

- **Shapes** (`P3Geometry`): `sphere`, `box`, `capsule` (along local Y), `hull(points:)` (convex hull of up to 64 points, built once at creation), `mesh(vertices:indices:)` and `heightfield` (static bodies only). A body can have several shapes, each with a local position and rotation. Mass, centre of mass and the full inertia tensor come from the shapes (hulls are integrated over tetrahedra).
- **Joints** (`P3JointDef`): `ball`; `hinge` with limit, motor and spring; `fixed`; `slider` with limit, motor and spring; `distance`, which is rigid, a spring (`enableSpring`, `hertz`, `dampingRatio`) or a rope with min and max (`enableLimit`). Anchors and axes can be given in world space (`worldAnchor`, `worldAnchorB`, `worldAxis`) or in body space. Read-back: `hingeAngle`, `sliderTranslation`, `setMotorSpeed`.
- **Queries**: `rayCastClosest` (exact for every shape), `shapeCast` (sphere, box or capsule swept along a translation, by conservative advancement on GJK distance) and `overlap`.
- **Events**: `beginContactEvents` / `endContactEvents` (shapes with `enableEvents`; point, normal and approach speed) and `sensorBeginEventsList` / `sensorEndEventsList` (`isSensor` shapes). All four are capped at `limits.maxEventsPerStep`.
- **Bodies**: velocities, impulses, forces, torques, `setTransform`, `wake`, `sleep`, `destroyBody`. Static, kinematic and dynamic bodies; `bullet` bodies are also swept against other dynamic bodies.

## Step

`step(dt, substeps:)` runs these stages, in this order:

1. **Pairs.** Only moved proxies query the trees. New pairs go into an open-addressing pair map. Above 256 moved proxies the queries run in parallel, and contacts are created serially in proxy order.
2. **Collide.** Every contact gets a new manifold of up to 4 points. Above 256 contacts this runs in parallel, with one scratch arena per worker, while one worker rebuilds the enlarged part of the dynamic tree. A tight AABB test (inflated by the speculative distance) runs before the narrowphase, so a pair whose fat boxes overlap but whose shapes are far apart costs two box builds. Begin and end touching, events and destroyed pairs are then applied serially in reverse contact order.
3. **Solve** (soft step). See Solver below.
4. **Finalize.** Positions and rotations are written back from the solver's deltas. Sleep timers are updated. A body that left its fat box enlarges its tree leaf, or is marked fast for CCD.
5. **Continuous.** Fast bodies are swept against static shapes (and bullets against dynamic ones too) by conservative advancement on GJK distance. A hit moves the body back to the time of impact.
6. **Sleep.** Union-find islands over touching contacts and joints. An island sleeps when every body in it has been slower than 0.05 m/s for 0.5 s. A motor that is running keeps its island awake.

A step with nothing awake returns after the pair update.

## Narrowphase

- **Sphere and capsule** pairs are analytic: closest points between points and segments, with 2 points for parallel capsules.
- **Sphere against a polytope** (box, hull or triangle) uses GJK distance. Only when the centre is inside the core does it fall back to the face of least penetration.
- **Capsule against a polytope** uses GJK distance between the segment and the polytope. When the capsule lies along a face whose normal is within about 11° of the contact normal, the segment is clipped against that face's side planes, giving 2 points. Deep cases use SAT over the face normals and the segment × edge axes.
- **Polytope against polytope** (box, hull, triangle) uses SAT:
  - face axes of A and of B;
  - edge pairs pruned by the Gauss map (Minkowski-face test), except for flat triangles, whose edge axes are tested in both directions with support functions.
  The reference face is clipped against the incident face (Sutherland–Hodgman), and the result is reduced to 4 points: the deepest point, then the farthest from it, the largest triangle, and the point farthest outside that triangle.
- **SAT feature cache.** Each contact keeps the last axis it chose: face A, face B or an edge pair. That axis is tested first. If it still separates by more than the speculative distance, the pair stops there, which is always valid. If the relative rotation changed by less than about 1° and the relative translation by less than 2 cm, the manifold is rebuilt from the cached axis without the full SAT. Otherwise the full SAT runs again and refreshes the cache. This cut the 1000-body scene from 25.7 to 16.1 M instructions per step.
- **Triangle meshes** store a static shape, three vertices, two planes and one tree leaf for each triangle. Shapes share a face and edge template. Destroying a mesh releases its triangle storage for reuse by subsequent meshes.
- **Heightfields** use one native shape and static-tree leaf per tile of up to 32×32 cells. Tiles share the row-major Float samples of the terrain and cache local min/max bounds. A convex pair visits cells within its box in tile space, up to 1,024 cells even for a convex spanning the whole tile. The narrow phase checks each triangle’s height interval and the convex footprint against the cell diagonal. Hull contacts test face clearance first. Remaining edge axes are projected three at a time and rejected when an interior sphere already bounds their separation. Box pairs use one edge per parallel direction. The surviving faces, clipping order and contact reduction preserve the original manifold of at most four points. The feature ID contains the tile-local cell and triangle, so persistent points retain their warm-start impulses. Ray queries walk the grid in crossing order. Shape casts and continuous collision detection visit the swept footprint one intersected row at a time. The same surface serves rigid bodies, overlap queries, character ground casts and vehicle wheel rays. Installing or refitting a tile wakes overlapping dynamic bodies and queues their proxies for pair generation. Editing preserves tile shape IDs.
- **Contact persistence.** A new point takes the warm-start impulse of the old point with the same feature id, or failing that, of the nearest old anchor within 5 cm. Patch friction and twist impulses carry over as world vectors projected onto the new tangent plane.
- **Speculative contacts.** Points up to 4 × linear slop (2 cm) apart are kept, so resting and approaching bodies don't need CCD.
- **GJK** (`Distance.swift`) works on point, segment and vertex-cloud proxies with a radius. It uses Ericson's closest-point regions on the simplex and handles flat tetrahedra. Without that, a box parallel to a triangle was reported as overlapping, and CCD let the box through the mesh.

## Solver

The solver is Box2D v3's soft step, in 3D.

- **Bodies** are split into a hot `P3BodyState` and a cold `P3BodySim`.
  - `P3BodyState` is 64 bytes, four 16-byte rows: velocity plus flags, angular velocity, position delta, and rotation delta as a quaternion. That is all the contact solver reads.
  - `P3BodySim` holds the pose, mass, the local and world inverse inertia, damping, the sleep timer and the shape and joint lists.
- **Sub-steps** (4 by default). Each sub-step runs:
  1. integrate velocities: gravity, force, torque and damping, with linear and angular speed clamps;
  2. warm start;
  3. solve with bias;
  4. integrate positions (position delta and rotation-delta quaternion);
  5. relax.
  A restitution pass follows, with a 1 m/s threshold.
- **Softness.** Contact hertz is 30, capped at a quarter of the sub-step rate, with damping ratio 10. Contacts against static bodies are twice as stiff. Push-out is capped at 3 m/s.
- **Separation** inside a sub-step is `base + n·(dpB − dpA) + θB·(rB×n) − θA·(rA×n)`, with θ ≈ 2·(rotation delta).xyz. Anchors are not rotated per sub-step.
- **Friction** is patch friction at the manifold centroid: two tangent rows clamped to a disc of μ·ΣλN, plus a twist row clamped by μ·ΣλN·(mean point radius). The first tangent follows the last friction impulse, so warm starting keeps its direction. This is cheaper than per-point friction (one friction block per contact instead of one per point) and holds stacks just as well.
- **Graph colouring** is greedy, with one bit per body and colour:
  - dynamic-vs-dynamic contacts take colours 0–19;
  - contacts with a static or kinematic body take colours 1–23 and don't claim the other body;
  - contacts that find no colour go to an overflow list, solved serially.
  Within a colour, no dynamic body appears twice.
- **Wide contact solver.** Each colour is split by point count (1–4) and packed into bundles of 4 contacts in struct-of-arrays form (`SIMD4<Float>` per field), so a sphere contact never pays for 4 points.
  - Per point, a bundle stores r×n and I⁻¹(r×n) for both bodies, plus the base separation, impulse, effective mass and relative normal velocity.
  - Per contact, it stores the normal, two tangents, r×t and I⁻¹(r×t) at the centroid, I⁻¹n for twist, the masses and the softness.
  - A kernel loads the velocity rows of 8 bodies as 16-byte vectors, transposes them with lane shuffles, solves 4 contacts with fused multiply-adds (`addingProduct`), transposes back and writes only the rows of dynamic bodies.
  - Selections are branch-free, with `simd_step`, `simd_min` and `simd_max`.
- **Joints** are solved serially inside the colour stages, before the overflow contacts, as Gauss–Seidel rows.
  - Rows: point rows on the world axes; angular rows (the hinge axis as two rows perpendicular to it, fixed and slider as three world axes); limits as speculative one-sided rows; motors clamped to `maxMotorForce · h`; springs soft at their own hertz and damping.
  - Accumulated impulses are kept as world vectors and warm-start the next step.

## Threads and determinism

`P3WorkerPool.shared` is a fixed pool of up to 6 threads (half the cores at most) that sleep on semaphores between jobs.

- **Inside a job**, every stage hands out blocks through an atomic counter and ends in a spin barrier. The C atomics come from `Loom2DAtomics`.
- **Thresholds:**
  - the solve runs threaded when there are at least `parallelSolveBundles` bundles (default 512);
  - collide at 256 contacts, pairs at 256 moved proxies, finalize at 4096 awake bodies, CCD at 32 fast bodies.
  - The defaults are high because barrier cost grows with machine load. On the loaded build machine, the 1000-body scene's 24 colours × 3 passes × 4 sub-steps of barriers made the threaded solve slower than one thread.
- **Determinism.** Parallel stages write only to their own slots, and side effects (contact creation and destruction, events, tree moves) are applied serially in a fixed order. Results are bit-identical for 1, 2 and 4 threads (`testSameResultForAnyThreadCount`, run with `parallelSolveBundles = 1` so that every stage really is threaded).

## Memory

Every buffer is a `P3Buffer`: a contiguous `UnsafeMutablePointer` arena that doubles when a count first passes its capacity and is then reused by every step.

- There are no classes, ARC traffic or existentials in the step. The per-worker narrowphase scratch arenas (`P3Scratch`) are allocated once per world.
- Steps make no allocations once the world has reached its peak contact count (`testNoAllocationsOnceWarm`, with 1 and 4 workers, joints and every shape).
- The target is built with `-enforce-exclusivity=unchecked`, as Loom2D is.
- Memory per body: about 5 KB in the 1000-body scene, about 5 KB on the native heightfield, and 2 KB in the joint chains. Use `memoryReport` for a per-buffer breakdown.

## Trust budgets and watchdog

`P3WorldDef.limits` is a `P3Limits`:

| Trust | Bodies | Joints | Triangles | Hull points | Step budget | Events per step |
|---|---|---|---|---|---|---|
| `.untrusted` | 200 | 100 | 2000 | 32 | 2 ms | 16 |
| `.user` | 1000 | 1000 | 20 000 | 64 | 4 ms | 64 |
| `.app` (default) | 16 000 | 8000 | 200 000 | 64 | 8 ms | 256 |

- Input is checked:
  - non-finite positions, velocities, sizes and impulses are refused;
  - extents are clamped to `maxExtent`;
  - density is clamped to 0.001…1000, friction to 0…10 and restitution to 0…`maxRestitution`;
  - joint limits and motor values are clamped.
- `P3Watchdog` measures every step. After `watchdogSteps` (60) consecutive steps over the budget it pauses the world: `step` returns at once until `watchdog.resume()`. Tests inject a clock (`watchdog.clock`).

## Bench

```
LOOM_BENCH=1 swift build -c release --product loom3dphysbench && .build/release/loom3dphysbench [--threads N] [--only <name>] [--phases] [--memory] [--trace N] [--steps N] [--solve-min N] [--quick]
```

The scenes:

- **mixed 1000:** 1000 boxes, spheres, capsules and 12-point hulls dropped in a walled pit. Most stay awake for the whole run.
- **mixed 1000 on heightfield:** the same over 1,089 samples in a single 32×32-cell tile representing 2,048 triangles.
- **tower 20:** 20 stacked 1 m boxes.
- **pyramid 20 rows:** a planar pyramid of 210 boxes.
- **square pyramid 10 levels:** 385 boxes.
- **joint chains 20x20:** 20 chains of 20 capsule links, alternating ball and hinge joints.

The table reports avg, median, p95 and max ms, M instructions per step (whole process, so spin-waiting counts), awake bodies and touching contacts at the end, allocations, bytes per body, and for stacks the top height and the largest xz drift.

Earlier shared-machine measurements used the triangle-based heightfield. Load averaged 10–15 on 18 cores.

| Scene | 4 threads | 1 thread | M instr/step (1 thread) |
|---|---|---|---|
| mixed 1000 | 0.89 ms avg on a quieter run; 1.15–1.36 ms median under load | 1.70 ms | 15.9 |
| mixed 1000 on heightfield | 1.5 ms avg on a quieter run; 3.9–5 ms median under load | 3.0 ms | 28.8 |
| tower 20 | sleeps after about 60 steps; top box at 19.39 (19.5 minus 20 × 5 mm slop), drift 7 mm | | |
| pyramid 20 rows | sleeps after about 100 steps; 1.4 ms on the first step, then 0; top 19.47, drift 12 mm | | |
| square pyramid 10 levels | sleeps; drift 0 | | |
| joint chains 20x20 | 0.37 ms | 0.36 ms | 4.5 |

Five alternating Release runs on 2026-11-27 compared round 1 with native heightfields on the same Mac. Values are medians of the five per-run means and footprint estimates. These worlds use four workers and four substeps per display step.

| World | Mean step, round 1 → native (ms) | Bytes per body, round 1 → native |
|---|---:|---:|
| Mixed 1000 | 1.469 → 0.975 | 5,014 → 5,014 |
| Mixed 1000 on heightfield | 2.895 → 2.083 | 10,129 → 5,020 |
| Tower 20 | 0.001 → 0.001 | 11,321 → 11,321 |
| Pyramid 20 rows | 0.058 → 0.064 | 4,971 → 4,971 |
| Square pyramid 10 levels | 0.391 → 0.268 | 8,955 → 8,955 |
| Joint chains 20×20 | 0.539 → 0.566 | 1,787 → 1,787 |

The single-worker mixed heightfield used 28.68 → 34.58 million instructions per step. In the four-worker runs, its median contact count fell from 3,331 to 2,106 and its final awake count changed from 882 to 913. The other worlds retained the same contacts, final awake counts, stack heights and drift. A 256² tile set accounts for 289,696 bytes including its shared 257² sample array. The 512² set accounts for 1,149,856 bytes including its 513² samples.

### Round 3 native heightfield

Each Release run uses the same 300-step mixed-heightfield world, four substeps and 1,000 moving objects. The following comparison uses the median of each statistic across alternating runs of the original and optimized code. The two builds finish with 913 awake bodies and 2,106 touching pairs.

| Host load | Workers | Mean ms | Median ms | p95 ms | Max ms | M instructions/step |
|---|---|---|---|---|---|---|
| Reference-timed, 5 pairs | 1 | 3.413 → 2.195 | 3.461 → 2.340 | 4.176 → 2.828 | 35.281 → 3.080 | 38.11 → 26.63 |
| Reference-timed, 5 pairs | 4 | 1.219 → 1.037 | 1.318 → 1.100 | 1.473 → 1.319 | 1.700 → 1.519 | 38.32 → 26.89 |
| Variable load, 7 pairs | 1 | 7.474 → 4.559 | 5.296 → 3.481 | 18.890 → 7.682 | 82.316 → 61.195 | 38.11 → 26.64 |
| Variable load, 7 pairs | 4 | 2.549 → 3.069 | 2.146 → 1.716 | 5.549 → 10.026 | 18.450 → 28.288 | 38.73 → 27.25 |
| Heavy load, 9 pairs | 1 | 11.634 → 8.537 | 5.848 → 3.838 | 40.852 → 28.558 | 111.707 → 97.399 | 38.11 → 26.66 |
| Heavy load, 9 pairs | 4 | 6.256 → 5.513 | 4.277 → 3.261 | 15.465 → 14.529 | 28.223 → 27.830 | 38.92 → 27.33 |

The reference-timed series starts each pair after the original non-terrain mixed world takes at most 1.9 ms per single-worker step. All qualifying runs are included. Host contention raised run-to-run variance in the other series.

A 300-step replay hashes all moving poses, velocities and persistent contact data after every step. Both worker counts match the original throughout, with final hash `f4016d89de1e83d0`. Terrain candidate reduction uses a checked 32-element Swift array. Keeping the last triangle vertices and planes in checked scratch raised four-worker mean step time from 0.984 to 1.058 ms in a five-pair comparison. The triangle view retains its bounded three-vertex and two-plane scratch.

The optimisation rounds are logged in `notes/engine/optimization-log.md` in the coordination repo (area `p3d`).

## Tests

The heightfield cases check deterministic stacks of mixed convex shapes, swept spheres, ray and shape casts across seams and outer edges, per-tile query limits, memory at both terrain caps and waking a sleeping body when a tile changes. The Loom3D scene tests also drive a character and a vehicle, sculpt under a resting ball and check that the watchdog stops pending terrain draws.

`Tests/Loom3DPhysicsTests` (run with `tools/testcache.sh <wt> -- --filter Loom3DPhysicsTests` from the coordination repo; `--affected` picks it up) covers:

- **stacking:** a falling sphere comes to rest; a tower of 20 boxes and a 20-row pyramid stand and sleep;
- **determinism:** two runs are identical, and 1, 2 and 4 threads give the same result;
- **energy:** it never grows in a pile, and a bouncing ball's peaks never rise;
- **shapes:** every shape settles on a box and on a mesh; a box stays on a heightfield;
- **joints:** each joint kind, including the hinge limit and motor and the distance spring;
- **queries:** raycasts against every shape, a shape cast and overlap;
- **CCD:** no tunnelling through a 10 cm wall or a single triangle at 250–300 m/s;
- **events:** contact and sensor events;
- **sleep:** islands sleep and wake;
- **allocations:** none once warm;
- **robustness:** limits and the watchdog; destroying a body keeps contacts consistent; the hull builder's mass matches a box.

## Loom3D integration

The language side is in `loomc docs language` (3D scenes, Physics). `Loom3D/Physics3D.swift` holds `ScenePhysics`, one per `LoomScenePlugin`, created only when a node has `.body3d`.

- **Data.** `.body3d` and `.joint3d` compile into the node's existing `node3d` record as `body` (a record) and `joints` (a list), and `Scene3D(gravity:)` into the `scene3d` record, so LoomCore gets no new `PropKey` and old `.loomb` files decode unchanged. `Scene3DModel.apply` compares both fields with the node's last ones and marks the node (`bodyDirty`, `jointsPending`) only when they change.
- **Sync.** After a render that changed the scene, `ScenePhysics.sync` creates bodies for new nodes (from the node's world matrix: position, rotation; the world scale goes into the shape sizes), recreates a body whose `body` record or mesh changed, destroys bodies whose nodes are gone or hidden (and drops the joints of the bodies tied to them, which wait to be rebuilt), moves static bodies whose node moved, and builds pending joints once their `to:` ids resolve. A `Group` body gets one shape per mesh below it, each with its transform relative to the group. Owners are an array indexed by body id, so events map a body back to its node with no hashing.
- **Clock.** The scene plugin's frame runs `advance(dt)` before `Scene3DModel.update`: fixed 60 Hz steps, at most 4 per frame (time beyond that is dropped), then the interpolated transform of every awake driven body (dynamic, or kinematic with its own velocity) goes into its node, and `update` builds that node's matrix from the body (`M3D.tqs`) instead of its document transform. Bodies that just fell asleep get their final transform once. Kinematic followers get the velocity that reaches their node's document pose in one step. The plugin keeps the display link while the world is awake (or was just kicked by an action, a new body or a gravity change, since the world counts awake bodies only inside a step) and stops it when everything sleeps; a step with nothing awake costs only the pair update.
- **Events.** Begin-contact (for shapes with `events`, on by default when the document has `on collide3d`) and sensor-begin events are collected per step, capped at 16 per frame, resolved to ids before any handler runs (a handler can re-render and rebuild the node list), then dispatched; `on settle3d` runs when the world goes from awake to asleep.
- **Trust.** `P3Limits.untrusted / .user / .app` by the view's trust; untrusted worlds run on 1 worker thread, user worlds on 2.
- **Bench.** `LoomLab --physics3d-bench [--frames N]` (Release) runs `pebblemill.loom` with scripted throws and resets, and `pile400` (400 boxes and spheres in a walled pit), 1200 frames at 120 Hz in a 392×640 window at 2x, and prints CPU ms per frame, p95, max, M instructions per frame, GPU ms, memory, malloc block growth and document evaluations.
- **Demo.** `tools/loom-lab/demos/games/pebblemill.loom`: a motorised mill wheel (a `Group` body on a hinge), a crate tower on a ledge, a basket (a compound static body with a sensor inside), pebbles spawned by appending rows to a list with `velocity:` set at creation; `on collide3d` counts crates that reach the ground, `on sensor3d` counts catches, `on settle3d` shows "calm".
- **Tests.** `Loom3DTests/Physics3DFlowTests` (compile, fall and settle with events and a stopped clock, actions and queries, element removal, static and kinematic following, hinge motor and joints waiting for their target, compounds, trust caps, determinism) and `Scene3DPhysicsLeakTests`.

## Left

- `Panel3D` (2D Loom views on 3D bodies).
- Read-back sources (`g3d.position` as a state source, like `p2d.position`), drag with a mouse joint, contact end events.
- Narrowphase cost: collide is about 60 % of the 1000-body step.
  - hull–hull edge loops (a 12-point hull has about 30 edges);
  - GJK warm starting;
  - persistent manifolds for spheres and capsules;
  - internal-edge smoothing for meshes and heightfields.
- Solver threading under load: persistent colours, fewer barriers (warm start fused into the first solve), and a cost model instead of fixed thresholds.
- Rolling resistance (spheres roll for a long time, so the 1000-body scene stays mostly awake), gyroscopic torque, and per-shape materials on meshes.
