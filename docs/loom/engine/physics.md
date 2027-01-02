# Physics in Loom

> Mirrored to the engine repo as [docs/physics.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/physics.md). Edit it there first, then copy the change here.

Use `Physics { … }` with `.body` and `.joint` for layer-backed 2D views. Use `Scene3D { … }` with `.body3d` and `.joint3d` for Metal scenes. The host installs Loom2D and Loom3D. The compiled labels use existing records and work with the existing binary document format.

Games build on this with collision layers (`layer:`/`collidesWith:`), a fixed-step loop with `timeScale:` and `on fixedTick`, a game camera, tilemaps, sprite sheets, the `.platformer` controller, A* and a 3D navmesh: see [Game core](game-core.md).

| Capability | 2D | 3D |
|---|---|---|
| Rigid bodies | `.dynamic`, `.static`, `.kinematic`, `.sensor`, `.breakable` | Same |
| Pressurised bodies | `.soft` ring with signed area and rotation-aware shape matching | `.soft` closed triangle mesh with signed volume |
| Distance networks | `.rope`, `.chain`, `.cloth` | Same, drawn as a tube or two-sided sheet |
| Fluids and grains | `.fluid` density and cohesion, `.particles` separation | |
| Constraints | `.spring`, `.distance`, `.rope`, `.revolute`, `.weld`, `.prismatic`, `.wheel`, `.motor`, `.mouse`, `.pulley`, `.gear` | Same plus `.ball`, with `.hinge`, `.fixed`, and `.slider` aliases |
| Fields | Gravity, wind, radial attraction and repulsion, vortex, drag, buoyancy | Same |
| Collision options | Category and mask, one-way static platform, five material presets | Category and mask, five material presets |

The rigid engines use metres internally. A 2D document uses points and down-positive Y. `scale:` gives points per metre, default 50. A 3D document uses world units and up-positive Y. Both use seconds.

## Bodies and particle networks

```loom
import p2d

Physics(gravity: [0, 700], seed: 17) {
    Circle().fill("#66bcff").frame(width: 94, height: 94).offset(x: 120, y: 22)
        .body(.soft, pressure: 1, compressibility: 1.2, minArea: 0.55,
              stiffness: 0.65, particles: 28, drag: true).id("bubble")
    Rect().fill("#efa868").frame(width: 130, height: 96).offset(x: 234, y: 34)
        .body(.cloth, pinned: true, tear: 1.55, particles: 36, drag: true).id("net")
    Rect().fill("#637598").frame(width: 170, height: 14).offset(x: 65, y: 208)
        .body(.static, material: .wood, oneWay: true)
}.frame(width: 400, height: 300).clip()
```

```loom
import g3d

Scene3D(camera: .ortho(size: 9, position: [5, 4, 10], target: [0, 1, 0]), gravity: [0, -9.81, 0]) {
    Light(.directional, direction: [-1, -2, -1])
    Mesh(.box).size([8, 0.3, 6]).position([0, -0.15, 0]).body3d(.static)
    Mesh(.sphere).size([1.4, 1.8, 1.4]).position([-1.3, 2.6, 0]).color("#60b9e8")
        .body3d(.soft, minVolume: 0.6, compressibility: 0.9, particles: 24, drag: true).id("bubble")
    Mesh(.plane).size([2.4, 1.6, 0.1]).position([1.7, 2.8, 0]).color("#f3a66b")
        .body3d(.cloth, pinned: true, tear: 1.7, drag: true).id("cloth")
}.frame(width: 400, height: 320)
```

| Label | Meaning |
|---|---|
| `pressure:` | Soft body's target area or volume divided by its rest measure, default 1, range 0.1–2. |
| `compressibility:` | Compliance of the pressure constraint, default 0.05, range 0–20. Higher values allow more compression under load. |
| `minArea:`, `minVolume:` | Fraction of the rest measure below which the pressure correction becomes rigid. Default 0.55. A tight enclosure or extreme drag can override this target. |
| `stiffness:` | Distance correction strength, default 0.65, range 0.05–1. It also changes 2D shape matching. |
| `particles:` | Particle budget per deformable, default 24, maximum 96. Soft rings use at least 8. A 3D soft body chooses a closed mesh with 6, 18, or 66 vertices. Cloth chooses the largest whole grid within the requested resolution. |
| `pinned:` | Pins the left endpoint of a rope or chain, or both top corners of cloth. |
| `tear:` | Edge stretch divided by rest length at which an edge breaks. Values up to 1 disable tearing. |
| `drag:` | Allows pointer attachment. Drag a particle in a deformable, or a point on a rigid body. |
| `velocity:`, `linearDamping:`, `gravityScale:` | Initial velocity, damping per second, and gravity multiplier. Use two coordinates in 2D and three in 3D. |

A 2D soft body's path follows the ring and masks the original view layer. This clips layer-backed image and other contents. A 3D deformable uses the initial size and orientation of its `Mesh` and generates its own topology. Fluids are capped 2D droplets with a local density estimate and adjoining circular lobes. Granules repel within one diameter and draw separately. `seed:` makes initial droplet and grain jitter and existing 2D random actions reproducible with the same step and input sequence.

Rigid bodies use `material: .rubber | .ice | .wood | .metal | .jelly`. Explicit `density:`, `friction:`, and `restitution:` override the preset values. `category:` and `mask:` are unsigned 32-bit bitsets and default to 1 and all bits. Both directions must match for collision. Use `.body(.static, oneWay: true)` on a horizontal 2D platform to allow upward passage. `breakImpulse:` removes a rigid body or joint after the solver reaches its threshold. A `.breakable` body defaults to a threshold of 1. Reset restores broken bodies and connections.

## Joints

```loom
Physics {
    Circle().frame(width: 32, height: 32).offset(x: 42, y: 144).body(.dynamic, drag: true).id("left")
    Circle().frame(width: 32, height: 32).offset(x: 122, y: 176).body(.dynamic, drag: true)
        .joint(to: "left", kind: .pulley, anchor: [58, 38], pulleyAnchor: [138, 38], ratio: 2)
        .id("right")
}.frame(width: 240, height: 320)
```

Specify `to:` by body id, or omit it to use a world anchor. `at:` is an offset on the declaring body. `anchor:` is an offset on the target body, or a world position when there is no target. The 2D engine can also anchor to a laid-out element with an id. `collide: true` allows rigid collision across a native joint. The particle rope and cloth use their own structural edges and pins.

| Kind | Parameters |
|---|---|
| `.spring` | `length:`, `hertz:`, `damping:`, and optional `min:` and `max:`. |
| `.distance`, `.rope` | Rod or slack cable. A rope only constrains maximum length. In 2D a rope can add `links:` (2–64), `width:`, and `color:`. |
| `.revolute` or `.hinge` | A pin with angular `lower:` and `upper:` in degrees and optional `motor:` speed in degrees/s. In 3D, `axis:` selects the axis. |
| `.weld` or `.fixed` | Fixes relative pose. In 2D use `hertz:` and `damping:` to make the weld compliant. |
| `.prismatic` or `.slider` | `axis:`, linear `lower:` and `upper:`, and optional linear `motor:`. |
| `.wheel` | Sliding suspension with `axis:`, `hertz:`, and `damping:`, plus angular `motor:`. In 3D the suspension and rotation share the joint axis. |
| `.motor` | In 2D, a servo holds the relative pose with capped `force:` and `torque:`. `motor:` sets its relative angular target. In 3D its motor drives a hinge in degrees/s with a `force:` cap. |
| `.mouse` | A damped spring toward an anchor. In 2D `force:` limits the pull. Use `drag: true` for pointer-driven attachment. |
| `.gear` | Requires `to:`. Keeps `angleOfTarget + ratio * angleOfOwner` near its initial value. In 3D use two hinged bodies on parallel world axes and set `axis:`. |
| `.pulley` | Requires `to:`. Preserves `distanceToGuideA + ratio * distanceToGuideB`. Both `anchor:` and `pulleyAnchor:` are world guide positions. |

## Character controller (3D)

`.body3d(.character, step:, slope:, jump:)` is a kinematic capsule moved by sphere-swept collide-and-slide: `g3d.walk(id, vx, vz)`, `g3d.jump(id, speed?)`, `g3d.grounded(id)`. Each fixed step runs at most three horizontal sweeps, a step-up probe (up, forward by at least the radius, down) when a non-walkable surface blocks a grounded character, and one vertical sweep with ground snapping. Standing on a moving body adds that body's velocity. At most 16 characters per scene. Demo: **3D character controller**.

## Vehicles and ragdolls (3D)

`.body3d(.vehicle, engine:, brake:, steer:, hertz:, damping:, travel:, grip:)` on a chassis and `.body3d(.wheel, vehicle: "id", drive:, steer:)` on each wheel node make a raycast vehicle: per step each wheel casts one ray down its suspension, applies a spring-damper load at the contact, and tyre impulses (lateral grip, drive, brake) clamped to `grip × load`, applied at a point raised towards the centre of mass to limit rollover. `g3d.drive(id, throttle, steer?, brake?)` and `g3d.vehicle(id)`. At most 8 vehicles × 8 wheels. A ragdoll is a component of boxes linked by limited `.hinge` and `.ball` joints; see the `Ragdoll` component in the **Vehicle & ragdolls** demo.

## Force fields

Pass a list to `fields:` on either container. A field has an optional `center:` and extent set by `size:` (full box dimensions) or `radius:`. It can also have a category `mask:`.

```loom
Physics(fields: [
    .gravity(center: [200, 75], radius: 65, vector: [0, 180]),
    .wind(center: [65, 100], size: [85, 170], vector: [0, -890]),
    .magnet(center: [330, 160], radius: 95, strength: -600, mask: 2),
    .drag(center: [340, 250], radius: 50, strength: 1.5),
    .buoyancy(center: [200, 282], size: [400, 56], strength: 1.35),
    .vortex(center: [200, 90], radius: 60, strength: 700)
]) {
    Circle().frame(width: 34, height: 34).body(.dynamic, category: 2, drag: true)
}.frame(width: 400, height: 310)
```

Gravity replaces acceleration in its region. Wind adds `vector * strength`. Positive magnet strength attracts and negative repels. A vortex accelerates tangentially around its centre by `strength`, fading to zero at `radius:`; in 2D a positive strength turns clockwise on screen, and in 3D `vector:` is the spin axis (default the z axis). Drag subtracts velocity times strength. Buoyancy accelerates opposite to gravity and damps velocity in the region. It approximates immersion using the body centre or individual particle positions.

## Events, actions and queries

| Handler in 2D | Arguments |
|---|---|
| `physicsContactBegin` | `a, b, impulse` when a rigid contact begins. Speculative contacts can report zero here. |
| `physicsContactEnd` | `a, b` when a rigid contact ends. |
| `physicsContactImpulse` | `a, b, impulse` for a solved rigid contact. Uses peak normal impulses over the solver step. |
| `physicsSensorEnter`, `physicsSensorExit` | `sensor, other` for overlap transitions between a sensor and a rigid shape or a deformable’s particles. |
| `physicsBreak` | `id, kind, amount`, where kind is `"body"`, `"joint"`, or `"edge"`. For edges, amount counts tears in the step. |
| `physicsSleep`, `physicsWake` | `id` for a body that transitions between active and sleeping. |

`Physics(eventPairs: [[2, 1], [4, 4]])` reports contact events (`collide`, `physicsContactBegin`, `physicsContactEnd`, `physicsContactImpulse`) only between bodies whose `category:` bits match one of up to 16 pairs, in either order; collisions themselves are unchanged, and an empty list reports every contact. Sensor, sleep and break events are not filtered.

Append `3d` to these handler names in a Metal scene, for example `on physicsSensorExit3d(sensor, other) { … }`. Existing `collide`, `sensor`, `settle` and their 3D counterparts remain available. Events use an empty id for an unnamed body, including an implicit wall.

`p2d.pointQuery(x, y)` and `g3d.pointQuery(x, y, z)` return a body id or nil. `regionQuery` takes two opposite corners and returns up to 64 named bodies. Region queries approximate deformables by their bounds. `raycast` takes two points and reports the first hit with coordinates and a normal. In 2D `p2d.shapeCast(radius, x1, y1, x2, y2)` sweeps a circle against the rigid bodies and walls and reports `id`, the centre `x`, `y` at contact, and `fraction` along the sweep. `g3d.shapeCast(radius, x1, y1, z1, x2, y2, z2)` does the same with a sphere in 3D and adds the contact normal. It tests the soft outline in 2D, surface triangles in 3D, and collision geometry for rigid bodies. Queries read the live world from a Loom action. Use `p2d.push` or `g3d.push` to add velocity and `place` to move a body.

## Timing, limits and measurement

- Rigid bodies retain their 120 Hz (2D) and 60 Hz (3D) defaults and sleep as islands. Deformables advance at 240 Hz, with up to eight steps per display frame, three projection iterations per step, and interpolation of the display geometry. Excess catch-up time is dropped.
- A deformable goes to sleep after 96 quiet steps. The display link detaches at rest and pauses off-screen through Loom's visibility clock.
- Each world reserves at most 96 deformable particles for untrusted documents and 384 for user and app documents. A body has at most 96 particles and 512 edge or fluid-neighbour constraints. A step samples up to 64 rigid colliders, and a container accepts up to 16 fields. Imperative confetti has its existing separate limits.
- Extended notifications use up to 16 entries per frame. Native joint budgets are 100 / 1000 / 4000 in 2D and `P3Limits` in 3D. No plugin or physics clock is allocated for a document without physics.
- Particle collision projects against rigid shape proxies and nearby soft outlines or surfaces. Use the native rigid solver when both bodies need reaction impulses, exact compound contacts, or high-speed continuous collision.
- The profile gift orbit keeps its existing ellipse, gap fitting, press behaviour, and interpolation using the shared deformables target. Loom bodies use a full particle ring or mesh.

The Demo gallery has **Soft bodies & jelly**, **Ropes & cloth**, **Fluids & particles**, **Joints playground**, **Fields & buoyancy**, and **3D soft bodies & cloth**. Run `cargo test --release -p loom-render --test scene_2d the_gallery_pages_run -- --nocapture` and `cargo test --release -p loom-scene-3d --lib the_bubble_of_the_gallery_deforms -- --nocapture` in `packages/Loom/rust`. They step the gallery sources at 60 Hz and print the CPU median and p95; the 3D measurement runs headless and covers simulation and mesh generation.

See [Loom2D](loom2d.md) and [Loom3D physics](loom3d-physics.md) for details of the rigid solvers.
