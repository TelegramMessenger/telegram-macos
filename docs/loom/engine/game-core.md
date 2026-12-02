# Game core

> Mirrored to the engine repo as [docs/game-core.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/game-core.md). Edit it there first, then copy the change here.

Loom games can combine physics, fixed-step updates, cameras, tilemaps, sprites and pathfinding. The compiler converts inline pixel art, tilemaps and sprite sheet definitions into document constants. It resolves and parses Tiled JSON imports at compile time.

## Physics primitives

| | 2D | 3D |
|---|---|---|
| Container | `Physics { … }` for Loom views | `Scene3D { … }` for scene nodes |
| Bodies and joints | `.body(…)`, `.joint(…)` | `.body3d(…)`, `.joint3d(…)` |
| Explicit body shapes | `.box`, `.rounded`, `.circle`, `.capsule` | `.box`, `.sphere`, `.capsule`, `.hull` |
| Game controllers | `.body(.platformer)` | `.body3d(.character)`, `.body3d(.vehicle)` and `.body3d(.wheel)` |
| Coordinates | Points, positive Y down | World units, positive Y up |

Both containers support rigid and sensor bodies, joints, deformables and force fields. The table lists document-level shape overrides. The Swift solvers also expose geometry used below the document layer, such as 2D tile polygons and 3D heightfields. See [Physics in Loom](physics.md) for body kinds, materials, joints and events.

## Loom modules

- `import p2d` exposes actions and queries for `Physics`. `import g3d` exposes actions and queries for `Scene3D`. The built-in library declarations are in [LoomCore/Library.swift](../../../packages/Loom/Sources/LoomCore/Library.swift). The host installs `Loom2D` and `Loom3D` for the corresponding runtime support. Game sound uses `import audio` and the [LoomAudio plugin](audio.md).
- Share document components and helpers with `import "./level.loom"` or `import level from "./level.loom"`. File imports resolve at compile time. See [Document modules](../../../packages/Loom/Sources/LoomCompiler/Docs/language.md#document-modules) for permitted declarations and resolver rules.

Source paths below are relative to `packages/Loom`.

| Piece | Swift target | Source |
|---|---|---|
| Fixed clock, camera rig, sprites, platformer, pixel art, tilemaps, Tiled parser, A* and navmesh | `LoomGame` | `Sources/LoomGame` |
| Asset records and runtime libraries | `LoomCore` | `Sources/LoomCore/GameValues.swift`, `Library.swift` |
| Asset syntax, physics and scene code generation, file imports | `LoomCompiler` | `Sources/LoomCompiler/GameCodegen.swift`, `Codegen.swift`, `Codegen3D.swift`, `Modules.swift` |
| 2D game runtime and rigid-body solver | `Loom2D` | `Sources/Loom2D/Game2D.swift`, `GameQueries2D.swift`, `PhysicsPlugin.swift`, `Geometry.swift` |
| 3D game runtime and rigid-body solver | `Loom3D`, `Loom3DPhysics` | `Sources/Loom3D/Game3D.swift`, `Physics3D.swift`, `ScenePlugin.swift`, `Sources/Loom3DPhysics` |
| Game core gallery | `LoomTools` | `Sources/LoomTools/Gallery/GalleryGameCore.swift` |
| Tests | `LoomGameTests`, `Loom2DTests`, `Loom3DTests` | `Tests/LoomGameTests`, `Tests/Loom2DTests/GameCoreTests.swift`, `Tests/Loom3DTests/GameCore3DTests.swift` |

## Game loop

`LoomFixedClock` counts time in 1/240 subticks of a step and snaps frame times that are a whole number of subticks, so a document stepped at 60 Hz and at 120 Hz takes exactly the same physics steps with the same inputs: positions are bit-identical (`testIdenticalResultsAt60And120Hz` in both 2D and 3D). Rendering interpolates between the last two steps with `alpha`.

```swift
import p2d
state slow = false
state paused = false
state frames = 0
on fixedTick(dt) { frames += 1 }
Physics(gravity: [0, 900], hz: 120, timeScale: slow ? 0.25 : 1, tickHz: 60, paused: paused) {
    Circle().frame(width: 24, height: 24).body(.dynamic).id("ball")
}
```

- `Physics(timeScale:)` and `Scene3D(timeScale:)` scale game time 0…8 (0 stops it); `paused:` stops the loop. Frames longer than 0.1 s are clamped; a frame that would need more steps than the cap (4 × ⌈timeScale⌉, at most 16) drops the rest (the game slows down instead of spiralling).
- `on fixedTick(dt)` runs before physics steps at `tickHz:` (default 60; capped at 15 / 30 / 60 per second for untrusted / user / app documents in 2D, 30 / 60 / unlimited in 3D), on game time, so game logic is as deterministic as the physics. `on tick(dt)` still runs once per displayed frame.
- `p2d.time()` and `g3d.fixedTime()` read the fixed-step game time.
- The clock runs while a body is awake, a platformer is present, a `fixedTick` handler exists, a sprite plays, or the camera is still moving; a still world costs nothing per frame.

## Collision layers

```swift
Physics(layers: ["player", "enemy", "ground", "coin"]) {
    Tilemap("level", layer: "ground")
    Sprite("hero").body(.platformer, layer: "player", collidesWith: ["ground", "coin"])
    Circle().body(.sensor, layer: "coin", collidesWith: ["player"]).id("coin")
}
```

- `.body(layer:, collidesWith:)` and `.body3d(layer:, collidesWith:)` take a layer name or a list of names; `Physics(layers:)` / `Scene3D(layers:)` fix their bit order (names not listed get the next free bit; 29 layers in 2D, 27 in 3D). Numbers are still accepted as raw bitmasks, like `category:`/`mask:`.
- Two shapes touch only when each one's layer is in the other's `collidesWith`. Sensors follow the same rule, so a coin's `collidesWith: ["player"]` makes it fire `on sensor` for the player only. Kinematic bodies (platformers, 3D characters) now also enter static sensors (spikes, checkpoints, tile triggers).
- Character controllers cast against their `collidesWith` only, so a 3D character with `collidesWith: ["ground"]` walks through a "glass" layer.
- `p2d.raycast(…, layers)`, `p2d.shapeCast(…, layers)`, `g3d.raycast(…, layers)` and `g3d.shapeCast(…, layers)` take an optional layer list as their last argument.

## Camera

2D: `Physics(world: [w, h], camera: .follow("hero", smoothing: 0.12, deadZone: [60, 40], lookAhead: [0.25, 0], bounds: [x, y, w, h], zoom: 2, shake: 12, shakeDecay: 1.6))`.

- The camera moves the container's content with one `sublayerTransform` (pixel-snapped, no per-body work); taps, hover and drags map back through it (`LoomViewPlugin.contentTransform(for:)`), so `on tap(x, y)` and `p2d.pointQuery` get world coordinates.
- `smoothing:` is the time constant in seconds (0 snaps). `deadZone:` is a box around the centre the target moves in freely. `lookAhead:` leads the camera by velocity × seconds. `bounds:` (default the `world:` size) keeps the view inside the level; a level smaller than the view centres. `.fixed(at: [x, y])` holds a point.
- `p2d.cameraShake(amount)` adds trauma 0…1 that decays at `shakeDecay` per second; the offset is smooth noise seeded by `Physics(seed:)`, so a replay shakes the same way. `p2d.camera()` returns the visible rectangle.
- The rig (`LoomCameraRig`) steps on fixed physics steps and is interpolated like bodies; results don't depend on the frame rate.

3D: `Scene3D(camera: .follow("hero", offset: [0, 6, 8], smoothing: 0.15, deadZone: [1, 0, 1], lookAhead: 0.3, bounds: [[-20, 0, -20], [20, 0, 20]], shake: 0.25))` uses the same rig on the look-at target; `g3d.cameraShake(amount)` shakes any camera (a fixed one too). Without the new labels the 3D follow camera keeps its previous behaviour.

## Pixel art

```swift
pixels hero(palette: ["k": "#222", "s": "#ffd7a8", "r": "#e53935"], size: [16, 8], data: """
..kkkk....kkkk..
.kssssk..kssssk.
…
""")
```

A top-level `pixels` declaration is a small indexed image compiled to a run-length constant (at most 512 × 512, 60 colours; `.` is transparent and whitespace is ignored, so frames and tiles can be spaced apart). Its name works wherever an image name does in tilemaps and sprite sheets, so a document carries its art with no files and no image decoding.

## Tilemaps

```swift
tilemap level(tileset: "tiles", tile: 16, legend: ["#": 0, "=": 2, "/": 4, "^": 6], collision: ["#": .solid, "=": .oneWay, "/": .slopeRight], triggers: ["^": "spikes"], markers: ["@": "spawn", "c": "coin"], data: """
........................
.@.......c..............
.......====.............
...................^^...
############/###########
""")
tilemap castle(tiled: "castle.tmj")
```

- `tileset:` names a `pixels` declaration or an image, `tile:` the tile size in pixels, `columns:`, `margin:`, `spacing:` describe an image atlas. `legend:` maps characters to 0-based tile indexes; `.` and space are empty.
- `collision:` gives tiles `.solid`, `.oneWay` (pass from below, stand on top, drop through with down + jump), `.slopeRight` (rises to the right), `.slopeLeft` or `.none`. `triggers:` makes tiles sensors whose id is the trigger name (`on sensor("spikes", "hero")`). `markers:` are objects, not tiles: `p2d.objects("coin")` lists them as `["x":, "y":, "w":, "h":, "type":, "name":, "id":, "props":]` in container points.
- `layers: ["back": """…""", "ground": """…"""]` stacks several grids; `collides: ["ground"]` limits colliders to some layers.
- `tiled:` imports a Tiled JSON map (`.tmj`/`.json` file next to the document, or the JSON inline): orthogonal tile layers (CSV or base64 uncompressed data, flip flags), object layers, embedded tilesets with `collision`/`solid`/`oneWay` properties or a tile `type`, `trigger` properties and per-tile collision polygons and rectangles. Compressed data and external `.tsx` tilesets are rejected with an error. Parsing happens in the compiler (the XPC compiler for plugins); the runtime only reads the compiled constant.
- `Tilemap("level", scale: 2, layer: "ground", collidesWith: […], friction: 0.6, draw: ["back", "ground"], collide: true)` places the map inside `Physics`. Its frame is the map size × `scale`.
- Colliders: solid tiles merge greedily into rectangles per 16 × 16 chunk, one-way tiles into thin strips, slopes and custom shapes into convex polygons; each chunk is one static body. `p2d.tile(x, y, layer?)` reads the tile under a point (legend index + 1, or the Tiled gid; 0 is empty) and `p2d.setTile(x, y, tile, layer?)` writes one in the same numbering, rebuilding only that chunk's colliders and bitmap.
- Rendering: each visible 16 × 16 chunk is drawn once into one bitmap layer and cached; chunks outside the camera are culled, with at most 6 new chunks drawn per frame and at most 48 / 160 / 512 cached chunk bitmaps (untrusted / user / app).
- Limits: 4096 tiles per side, 1 M cells over all layers, 16 layers, 32 tilesets, 4096 objects, 8 MB of Tiled JSON.

## Sprites

```swift
spritesheet heroSheet(image: "hero", frame: 16, clips: [
    "idle": ["frames": [0, 1], "fps": 3],
    "run": ["frames": [2, 3, 4, 5], "fps": 12, "events": ["1": "step", "3": "step"]],
    "jump": ["frames": [6], "loop": false],
    "land": ["frames": [7, 0], "fps": 12, "loop": false, "next": "idle"]
])
Sprite("heroSheet", clip: state, flip: facing < 0, speed: 1, playing: true, scale: 2)
```

- `frame:` is the cell size (a number or `[w, h]`); `columns:` defaults to the image width / frame width for `pixels` atlases. Each clip has `frames:` (cell indexes, row-major), `fps:` (0 holds), `loop:` (default true), `next:` (clip to switch to when a non-looping clip ends) and `events:` (frame position → event name).
- `on spriteEvent(name, id, clip)` fires when a frame with an event shows; `on spriteEnd(id, clip)` when a non-looping clip ends. `p2d.play(id, clip, restart?)` switches clips from an action.
- A sprite that is a `.body(.platformer)` with no `clip:` picks `idle`, `run`, `jump` or `fall` from the controller state and flips with its facing.
- Frames advance on game time (paused and slowed with the loop) and draw by changing one layer's `contentsRect`; atlases are decoded once per document.

## Platformer controller

```swift
Sprite("heroSheet").offset(x: 40, y: 100)
    .body(.platformer, speed: 220, acceleration: 2400, airControl: 0.65, jumpHeight: 80, coyote: 0.1, buffer: 0.12, slope: 50, airJumps: 0, snap: 8, keys: true)
    .id("hero")
```

- A kinematic box moved by collide-and-slide casts (`P2World.castBox`), not by forces: no jitter, no sliding on slopes, exact ground snapping.
- Coyote time (`coyote:` seconds after leaving a ledge a jump still works), jump buffer (`buffer:` seconds a press before landing is remembered), variable jump height (releasing jump early applies `lowJumpGravity:` × gravity; falling uses `fallGravity:`; `maxFall:` caps the speed), `jumpHeight:` in points sets the jump speed from gravity, `airJumps:` for double jumps.
- Walks up and down slopes up to `slope:` degrees at constant speed, slides off steeper ones, snaps down steps up to `snap:` points, stands on one-way platforms and drops through them with down + jump, rides moving kinematic platforms, and stops at walls and ceilings.
- `keys: true` (default) reads arrows / WASD / space directly; `p2d.input(id, move, jump, down)` drives it from code (touch buttons, AI). `p2d.velocity` and `p2d.push` set or add velocity (springs, knock-back).
- `p2d.controller(id)` returns `["x":, "y":, "vx":, "vy":, "grounded":, "state": "idle" | "run" | "jump" | "fall", "facing": ±1, "wall": -1 | 0 | 1, "coyote":]`. Events: `on land(id, speed)`, `on jump(id)`.

## Pathfinding

- `p2d.path(x1, y1, x2, y2, diagonal?)` runs A* over the first `Tilemap`'s blocked grid (solid and slope tiles block) and returns the smoothed path as `[[x, y], …]` tile centres in container points, or nil. Diagonal moves never cut corners. The search budget is 65 536 expanded cells for untrusted documents; `LoomGridPathfinder` reuses its buffers, so repeated queries don't allocate.
- `.navmesh()` on 3D nodes adds their top faces (boxes and planes exactly, other meshes their bounding box top) to the scene's navmesh; faces that share edges or touch within 5 cm connect, steps up to 0.35 units count as connected. `g3d.navPath(x1, y1, z1, x2, y2, z2)` returns the funnel-smoothed corner list, `g3d.navNearest(x, y, z)` the closest point on the mesh, and `g3d.navigate(id, x, y, z, speed?)` walks a `.body3d(.character)` along the path on physics steps and fires `on arrive3d(id)`; `g3d.walk` cancels it. The mesh rebuilds only when a `.navmesh()` node moves.

## Write your own physics in Loom

Controllers (flight, cars, characters, camera behaviours) are `.loom` code on a small set of engine primitives, not Swift special cases. The engine owns bodies, collisions, queries and the fixed step; a document (or a plugin) owns the behaviour in `on fixedTick`, so it is as deterministic as the physics and runs in the XPC-compiled, budgeted VM like any other plugin code.

### Primitives

| Kind | API |
|---|---|
| Bodies | `.body3d(.custom, mass:, inertia: [x, y, z], shape:, layer:, collidesWith:, velocity:, linearDamping:, angularDamping:, gravityScale:)` is a plain dynamic body with no built-in behaviour (`mass:` rescales the shape-derived mass, `inertia:` sets the principal moments). 2D: `.body(.custom, …)`. |
| State | `g3d.body(id)` → `["position", "center", "rotation": [x, y, z, w], "velocity", "spin" (rad/s), "forward" (-z), "up", "right", "mass", "awake"]`, vectors as `[x, y, z]` lists, read on the current step. 2D `p2d.body(id)` also has `spin` and `mass`. |
| Forces | `g3d.force(id, [fx, fy, fz], at?)`, `g3d.torque(id, [tx, ty, tz])` (both for the current step), `g3d.applyImpulse(id, [ix, iy, iz], at?)`, `g3d.angularImpulse(id, […])`; `g3d.setVelocity`, `g3d.setSpin(id, [wx, wy, wz])`, `g3d.place`, `g3d.orient(id, [x, y, z, w])`. 2D: `p2d.force(id, fx, fy, x?, y?)`, `p2d.torque(id, t)`. |
| Input | `p2d.keys()`, `g3d.keys()`: the keys held now (sorted names as in `on key`), polled from `on fixedTick`. |
| Queries | `p2d.boxCast(width, height, x1, y1, x2, y2, layers?, ignore?, oneWay?)` sweeps an axis-aligned box (the platformer controller's collide-and-slide cast) and returns `["id", "x", "y", "fraction", "nx", "ny", "vx", "vy", "oneWay"]`: enough to write a kinematic character controller in Loom. `g3d.raycast(…, layers)`, `g3d.shapeCast(radius, …, layers)`, `g3d.overlap([x, y, z], radius, layers)`, `g3d.contacts(id)` → touching shapes now (`id`, `normal` into the body, `point`, `impulse`), plus the begin/end/impulse handlers (`on collide3d`, `physicsContactBegin3d`, `physicsContactEnd3d`, `physicsContactImpulse3d`). |
| Joints | `.joint3d(to:, kind: .hinge / .spring / .fixed / .distance / …)` as before. |
| Camera | `g3d.setCamera(eye, target, up?, fov?)` places the camera (with roll) until `g3d.setCamera()`; call it from `on tick` so it follows interpolated bodies. `.attach(to: "id")` makes any node follow another node's transform (wings, props, a letter in the beak). |
| Clock | `on fixedTick(dt)` runs before each physics step at `tickHz:`; `g3d.fixedTime()`. |

Built-in modules are imported by name and need no files: `import v from "loom:vec3"` (vectors, `qmul`, `qrotate`, `qaxis`, `slerp`, `nlerp`, `spinTo`, `damp`, `curve`, `asin`, `exp`, …), `loom:flight`, `loom:wind`, `loom:chase`, `import v from "loom:vec2"` (2D vectors as `[x, y]`: `add`, `sub`, `scale`, `madd`, `dot`, `cross`, `len`, `len2`, `dist`, `norm`, `perp`, `angle`, `fromAngle`, `rotate`, `lerp`, `clampLen`, `reflect`, and the overlap tests `circles`, `rects`, `inRect`, `circleRect` on `[x, y, w, h]` rectangles) and `import steer from "loom:steer"` (steering behaviours on `["p": [x, y], "v": [vx, vy]]` agents: `seek`, `flee`, `arrive`, `pursue`, `evade`, `wander`, `separate`, `align`, `cohere`, `flock`, `avoidWalls`, `integrate`, tuned by a `steer.defaults`-shaped record; `response` is how fast, per second, the velocity turns toward the desired one, capped at `maxForce`). Their source is in `packages/Loom/Sources/LoomCompiler/Docs/modules/`; copy one into a plugin to change it. Pure functions may bind up to 64 `let`s; bindings don't count against the 32-call recursion limit.

### Budget

`on fixedTick` is timed in thread CPU time against a per-tick budget: 2 / 4 / 8 ms for untrusted / user / app documents (`Scene3D(tickBudget:)` can only lower it). After a 30-tick warm-up, 8 overruns in a row or one tick over max(8 × budget, 100 ms) freeze the document's fixed-tick logic for good: the handler never runs again, physics keeps running, `on budget3d(message)` fires once and `g3d.tickBudget()` reports `["budgetMs", "lastMs", "maxMs", "frozen", "diagnostic"]`. Each handler is still bounded by the VM's step limit, so a single tick can't hang.

### Worked example: a bird

```swift
import g3d
import flight from "loom:flight"
import wind from "loom:wind"
import chase from "loom:chase"
state s = flight.start
state cam = chase.start([0, 12, 30])
state air = wind.withVolumes(wind.field([1, 0, -0.4], 2.5, 0.5, 0.8), [wind.volume([-34, 0, -6], [-22, 40, 6], [0, 5, 0], 3)])
state target = nil

on fixedTick(dt) {
    let b = g3d.body("bird")
    let feel = flight.feeler(b, 1.2)
    let hit = g3d.shapeCast(0.4, b.position[0], b.position[1], b.position[2], feel[0], feel[1], feel[2], ["world"])
    let pilot = target == nil ? nil : flight.autopilot(flight.bird, s, b, target, hit, true)
    let input = pilot ?? flight.controls(pitch, roll, 0, 0, flapping)
    s = flight.step(flight.bird, s, b, g3d.contacts("bird"), input, wind.at(air, b.position, g3d.fixedTime()), 9.81, dt)
    g3d.force("bird", s.force)
    g3d.setSpin("bird", s.spin)
    if s.impulse[1] != 0 { g3d.applyImpulse("bird", s.impulse) }
}

on tick(dt) {
    let b = g3d.body("bird")
    cam = chase.step(chase.defaults, cam, g3d.position("bird"), b.forward, b.velocity, s.bank, s.landed, dt)
    g3d.setCamera(cam.eye, cam.look, chase.up(cam), 60)
}

Mesh(.box).size([0.35, 0.3, 0.7]).body3d(.custom, mass: 0.4, layer: "flyer", collidesWith: ["world"]).id("bird")
```

- `flight.step(preset, state, body, contacts, input, wind, g, dt)` returns the next state: `force` (aerodynamic lift and drag from angle of attack, flapping thrust, engine thrust or rotor thrust; gravity stays with the engine), `spin` (the attitude controller as an angular velocity), `impulse` (takeoff), and `landed`, `stalled`, `airspeed`, `aoa`, `bank`, `pitch`, `heading`, `phase`, `state` (`gliding`, `flapping`, `stalled`, `flaring`, `landed`, `hovering`).
- Presets: `flight.bird` (flap for lift, glide, bank-to-turn, stall, hover-in perch, takeoff), `flight.glider`, `flight.plane` (throttle, direct pitch/roll/yaw with control authority by airspeed, pitch stability, stall), `flight.helicopter` and `flight.drone` (hover with altitude hold, collective, tilt to strafe, yaw). They are records: change a field to tune one.
- Input: `flight.controls(pitch, roll, yaw, throttle, flap)`; `flight.flap(s)` gives a single flap. `flight.autopilot(preset, s, body, target, hit, landing)` steers to a point, climbs away from the feeler hit (`flight.feeler(body, seconds)` is the point to cast to), glides down a slope and, for birds, hovers in for the last metres; its `arrived` tells the document to perch (`g3d.place`).
- Animation: `flight.clips(s)` → `["flap":, "glide":, "land":]` weights for `.mix(…)` on a glTF bird; `s.phase` drives procedural wings.
- Wind: `wind.field(direction, strength, gust, turbulence)` with `wind.volume(lo, hi, velocity, falloff)` boxes (updrafts, gaps between houses); `wind.at(field, p, t)` is deterministic in position and fixed time.
- Camera: `chase.step` (lag, look-ahead, bank roll, orbit shot when landed), `chase.pull(cam, raycast)` pulls in when a building is between the target and the camera, `chase.up(cam)` is the rolled up vector.

The Loom Demo page Loom3D → Flight puts these together. Tests: `Tests/Loom3DTests/CustomPhysics3DTests.swift` (primitives, budget), `FlightModuleTests.swift` (glide ratio, stall, flapping climb and bank turn, plane and drone, roof perch, 60 vs 120 Hz determinism, the gallery delivery).

## Performance

| Measurement | Result |
|---|---|
| Tile colliders for a random 512 × 512 map (debug build) | 15.5 ms whole map, 0.05 ms per chunk rebuild |
| A* across a 256 × 256 maze (release) | 2.3 ms median |
| loom2dbench, origin/loom → game core (release, M instructions per step) | pyramid 100 rows 34.37 → 34.38, many bodies 5000 11.30 → 11.30, tumbler 2000 21.21 → 21.21, joint grid 6.91 → 6.91; no new allocations in steps |
| loom3dphysbench (release, median ms per step) | mixed 1000 0.71 → 0.68, on heightfield 1.21 → 1.19, joint chains 0.35 → 0.36 (noise); no new allocations in steps |
| Game core gallery pages, 180 frames each (debug build) | worst frame 0.05–1.9 ms |
| `loom-game-bench` (tools/loom-bench, release, app trust, M main-thread instructions per frame for 1000 entities; Swift in brackets) | vector math 16.1 (0.05), integration 5.0 (0.04), pairwise circle tests 58.4 (0.17), list writes 10.9 (0.11), record field writes 8.6 (0.11), layer updates 13.9 (1.3), host body calls 33.5 (0.18); no frame drops at 120 Hz |
| `loom-physics-bench --flight` (64 birds, M instructions per tick) | 34.1 → 15.4 |

Game logic in `.loom` is interpreted, so per-entity math costs 100–400× the Swift equivalent; keep it to what the frame needs (a few hundred entities at 120 Hz). The engine helps where it can: small vector functions are inlined and their list literals folded away, element and field writes (`ents[i].x = …`, `append`, `remove`) edit the list in place in O(1), and `app` documents get 4M expression steps per evaluation. Measure with `swift run -c release loom-game-bench` in tools/loom-bench (`--only vec`, `--n 10,100,1000`, `--app-only`, `--profile <scenario>` to loop for `sample`).

Hot paths do not allocate: the clock, camera rig, sprite animator and platformer step are value types updated in place; `castBox` uses the world's query scratch; sprite and tile rendering only touch layers whose frame or chunk changed.

## Security

- Untrusted plugin content is `.loom` source only. `pixels`, `tilemap`, `spritesheet` and Tiled JSON are parsed and validated by the compiler (the XPC compiler for plugins) and become constants; the runtime re-validates every value it reads (`LoomGameValues`) and clamps sizes, counts and numbers, so a malformed constant can't crash or exhaust memory.
- Image atlases referenced by name go through the document's normal image loader and its trust limits.
- Budgets per trust level: fixed ticks per second, cached tile chunk bitmaps, A* expansion count, 32 navmesh agents, and the existing body and step limits.
