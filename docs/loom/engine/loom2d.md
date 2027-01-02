# Loom2D

> Mirrored to the engine repo as [docs/loom2d.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/loom2d.md). Edit it there first, then copy the change here.

Rigid-body physics for Loom: mini games, and physics effects on ordinary views in any screen. The language side is `packages/Loom/Sources/LoomCompiler/Docs/physics.md` (`loomc docs language`). This page covers the engine.

See [Physics in Loom](physics.md) for deformable bodies, field and joint extensions, events and queries, and [Game core](game-core.md) for the game loop, camera, tilemaps, sprites, the platformer controller and pathfinding.

## Installation

`Loom2D` is a SwiftPM target in `packages/Loom` ([PhysicsPlugin.swift](../../../packages/Loom/Sources/Loom2D/PhysicsPlugin.swift)); its `Loom2D.install()` is empty, so there is no Swift plugin that forwards keys or pointer phases. The world of every visible `Physics` container lives in the Rust page, which steps the solver, processes commands, delivers events and draws the scene into the same display list as the rest of the page. On macOS the renderer feeds that page: `Screen.bodyPointer` sends pointer phases (down, drag, up, cancel) and `Screen.setPhysicsBudget` passes the window state and limits ([ScreenPhysics.swift](../../../packages/Loom/Sources/LoomUI/Renderer/ScreenPhysics.swift)). On Linux and Windows the desktop renderer hosts the same Rust page.

## Runtime

1. `Page::step` in [page.rs](../../../packages/Loom/rust/runtime/src/page.rs) advances the session. [Physics events](../../../packages/Loom/rust/runtime/src/display/scene/physics/events.rs) drive the fixed clock, call document handlers and update subscribed state. A page with no motion or other pending work can stop asking for frames.
2. During display traversal [the simulation](../../../packages/Loom/rust/runtime/src/display/scene/physics.rs) admits containers in document order and matches bodies by instance. It reuses unchanged bodies, follows moving static and kinematic views and releases removed members. A page admits up to 16 worlds, subject to its surface budget.
3. [Commands](../../../packages/Loom/rust/runtime/src/display/scene/physics/commands.rs) act on that world. Use `p2d.body` for an immediate reading. The `p2d.position`, `p2d.angle` and `p2d.positions` sources publish at their configured intervals and send the last sample at rest. Use stable element IDs for commands, events, joints and queries.
4. The display pass uses the interpolated pose. Hit testing, dragging and positional audio use the page camera. Tile chunks, sprites, soft outlines, rope paths, letters and confetti appear in the page drawing.

## Solver

[The Rust solver](../../../packages/Loom/rust/physics-2d) holds the bodies, shapes, contacts and joints. The runtime calls it directly. Solver storage stays inside Rust across steps. The Swift host reads page results through LoomBridge.

- **Broadphase.** Two dynamic AABB trees, one static and one moving, with fat AABBs (0.1 m margin, plus two steps of displacement on the side a moving body travels to). A moving body gets a new fat box as soon as its tight box, enlarged by the speculative distance, no longer fits in the old one, so anything near enough for a contact has its pair in the next step. Only moved proxies query, and pairs persist in an open-addressing pair map. A moving proxy that leaves its fat box keeps its leaf: the leaf takes the new box and its ancestors grow to contain it. Every step the enlarged part of the moving tree is rebuilt top-down on one worker while the others run the narrowphase.
- **Narrowphase.** Circles; polygons with a radius cover rounded boxes, capsules (2 vertices) and segments. SAT with reference-face clipping and rounded-corner segment distance, speculative contacts (4 linear slops), and feature ids that carry warm-start impulses across steps. A contact with a static shape that is new or still has a gap is left out while the same shape touches another static shape whose face is level with it or higher, up to a tenth of a slop, and the step would press it at most one slop deeper into that one. Bodies therefore slide over the joint between two level floor boxes as over one floor. A left-out contact still counts as touching for events, waking and one-way platforms, but it gets no impulse and its begin event reports speed 0. The sweep below skips such a shape for the same reason if the body is above that level at both ends of the step. Moving and kinematic floors keep every contact.
- **Soft step.** Sub-steps (default 4), each running integrate velocities → warm start → solve with bias → integrate positions → relax, then a restitution pass (threshold 1 m/s). Friction, optional rolling resistance, and stiffer softness against static bodies. Contact hertz is 30 (capped at a quarter of the sub-step rate), damping ratio 10, push-out capped at 3 m/s.
- **Graph colouring.** Every step the touching awake contacts are coloured greedily in contact order: dynamic-vs-dynamic contacts take colours 0…19, contacts with a static or kinematic body take colours 1…23 (they don't claim the other body). Contacts that find no colour go to an overflow list solved serially. Within a colour no dynamic body appears twice, so its constraints can be solved in any order and on any thread with the same result.
- **Wide contact solver** (`solver.rs`). Each colour is packed into bundles of 4 constraints in struct-of-arrays form, and on a processor with AVX2 two bundles are solved at a time. Two-point and one-point manifolds go into separate bundles, so circles don't pay for an empty second point. A kernel loads both bodies of 4 lanes as 16-byte rows, transposes them with lane shuffles, solves normal, friction and rolling resistance for 4 contacts with fused multiply-adds, transposes back and stores whole rows of dynamic bodies only.
- **Threads.** All worlds share one crew (`crew.rs`, up to 6 threads with the caller, at most half the cores) that sleeps between steps. A world with more than 2048 contacts runs the whole solve as one job: the threads take the parts of each colour and stage through atomic counters and wait for each other before the next one; joints and overflow contacts run on the calling thread between the colours. Updating the contacts (from 1024), pair finding (from 256 moved shapes) and continuous sweeps (from 64 fast bodies) compute in parallel and apply their side effects in the original order, so the result has the same bits with any number of threads. `P2WorldDef.workers` (default 4, clamped to 1…64) caps the threads per world; 1 turns them off.
- **Continuous collision.** After the step, a dynamic body that moved more than half its smallest extent is swept against static shapes by conservative advancement on GJK distance. A bullet is also swept against non-bullet dynamic bodies. A shape that already touches the obstacle at the start is swept again at 0.7 of its size around its middle, then at 0.7 of that and so on down to a fiftieth, so that a body held at one corner can't swing through a thin wall. Box2D v3 sweeps a small circle at the centroid in this case.
- **Sleep.** Union-find islands over touching contacts and joints between dynamic bodies. An island sleeps when all of its bodies have been slow (0.05 m/s) for 0.5 s. A running motor of a hinge, wheel or slider keeps its bodies awake. A touching contact or an action wakes the island, and a moving kinematic body keeps the bodies that touch it or are joined to it awake. A kinematic body that starts to move, or any body that `setTransform` moves, wakes the bodies that touch it or are joined to it. A step with nothing awake returns after the pair update.
- **Joints.** Distance (rigid, spring, min/max), revolute (limit, motor), weld (soft linear and angular), mouse, motor, prismatic (limit, motor, spring) and wheel (spring, motor). All are soft constraints, solved in the same sub-step loop.
- **Queries.** `rayCastClosest` (circles, polygons, capsules, rounded polygons), `queryPoint`, `shapeCast` and `castBox`. The casts translate a fixed-orientation convex shape against the current body poses. They merge the obstacle and reflected cast edges in angular order and intersect the path with the resulting offset faces and circular corners. This handles shallow approaches and exact tangencies without a step limit. A nonzero sweep reports the earliest fraction in `[0, 1)`; initial overlap or separation within the linear slop counts as zero. Sensors are excluded. The platformer’s `castBox` also returns the surface normal and skips initial contact with one-way platforms.
- **Determinism.** A fixed order, no hashing of addresses, colours that never share a dynamic body, and parallel phases whose side effects apply serially. The same inputs give bit-identical results on any number of threads (`testDeterminism`, `testSameResultForAnyThreadCount`).

## Particles

[The confetti effect](../../../packages/Loom/rust/runtime/src/display/scene/physics/confetti.rs) drains pending emissions, resolves theme colors, applies the remaining surface allowance and draws clipped transforms and fills. Once the particles expire they no longer keep the clock running. [Letters](../../../packages/Loom/rust/runtime/src/display/scene/physics/letters.rs) use the glyphs the page received from text layout. They use the world's solver during an effect and return to static text at rest.

## Limits

[Surface budgets](../../../packages/Loom/rust/runtime/src/display/scene/physics/budget.rs) constrain the whole document. The host passes visibility, focus and the input counter. The page owns the duration, step, frame and CPU limits. A one-shot run can start on first use or following user input. A continuous game also needs focus and can stop on inactivity or sustained CPU use. The watchdog tracks consecutive slow frames.

| Trust | Bodies per world | Joints per world | Maximum ticks per second | Minimum read interval |
|---|---:|---:|---:|---:|
| Untrusted | 200 | 100 | 15 | 100 ms |
| User | 1,000 | 1,000 | 30 | 16 ms |
| App | 4,000 | 4,000 | 60 | 0 ms |

The document may set a lower body limit. The solver checks inputs at [admission](../../../packages/Loom/rust/physics-2d/src/admission.rs). The tests in `rust/physics-2d/tests/page_admission.rs` exercise invalid and extreme values.

## Benchmarks and profiling

Measure the Rust solver in Release from the Loom root. The bench times heavy scenes and checks that every run ends with the same positions. The Rust test `rust/physics-2d/tests/recorded` replays the recorded answers of the old Swift solver.

```sh
python3 -B rust/physics-2d/world_bench.py "$TMPDIR/loom-physics" --workers 1 --repeats 5
```

For a page, time the full step and draw data preparation at the same display cadence. Compare the visible frames, contact events and the motion reply once the bodies settle.

## Demos

The Demo gallery (the editor opens it, see [editor.md](../tools/editor.md)) has Loom2D pages for particles (**Particles**), joints and motors (**Joints and motors**), picking and hit tests (**Picking and hit tests**) and a many-body stress scene (**Stress: many bodies**), plus the deformable, field and game pages listed in [Physics in Loom](physics.md) and [Game core](game-core.md).

## Rules and pitfalls

- Give a body a nonzero layout size. Use `p2d.place`, `p2d.velocity` or `p2d.reset()` to move a dynamic body after creation.
- Set `paused:` when a game with tick handlers should stop. The page tracks activity for each container.
- To check a change, run `cargo test --manifest-path rust/Cargo.toml -p loom-render --test scene_2d` for the page and `cargo test --manifest-path rust/Cargo.toml -p loom-runtime --lib display::scene::physics` for the integration with the solver.
