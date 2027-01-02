use crate::{Point, Rect, Vector, swift_max, swift_min};
use std::f64::consts::PI;
use std::sync::OnceLock;

pub const SUBSTEP: f64 = 1.0 / 240.0;
pub const MAX_SUBSTEPS: usize = 96;
pub const NODE_COUNT: usize = 40;
pub const MAX_DEFORMATION: f64 = 0.42;

const MODE_ORDERS: [f64; 3] = [2.0, 3.0, 4.0];
const MODE_FREQUENCIES: [f64; 3] = [9.0, 15.0, 22.0];
const MODE_GAINS: [f64; 3] = [0.24, 0.1, 0.04];
const MODE_PHASES: [f64; 3] = [0.0, PI, 0.0];
const MODE_IDLE: [f64; 3] = [0.022, 0.016, 0.01];
const TILT: f64 = 0.2;
const LEASH: f64 = 70.0;
const TELEPORT: f64 = 160.0;

const IDLE_RADIUS: f64 = 14.5;
const BUSY_RADIUS: f64 = 17.5;
const CORE_RADIUS: f64 = 4.5;
const WALL: f64 = 0.94;
const PACKING: [f64; 6] = [1.55, 2.2, 2.36, 2.62, 2.9, 3.15];

const CALM_CORE: f64 = 0.01;
const CALM_DUCK_SPEED: f64 = 0.5;
const CALM_DENT_SPEED: f64 = 0.6;
const CALM_DRIFT: f64 = 6.0;
const CALM_ACCELERATION: f64 = 60.0;
const CALM_MODE_SPEED: f64 = 0.08;
const CALM_PRESENCE: f64 = 0.01;
const CALM_GROWTH: f64 = 0.05;
const CALM_AVATAR_SPEED: f64 = 40.0;
const CALM_LAYOUT: f64 = 0.01;

struct NodeTrig {
    angle: [f64; NODE_COUNT],
    cos1: [f64; NODE_COUNT],
    sin1: [f64; NODE_COUNT],
    cos2: [f64; NODE_COUNT],
    sin2: [f64; NODE_COUNT],
    cos3: [f64; NODE_COUNT],
    sin3: [f64; NODE_COUNT],
    cos4: [f64; NODE_COUNT],
    sin4: [f64; NODE_COUNT],
}

static NODE_TRIG: OnceLock<NodeTrig> = OnceLock::new();

fn node_trig() -> &'static NodeTrig {
    NODE_TRIG.get_or_init(|| {
        let mut t = NodeTrig {
            angle: [0.0; NODE_COUNT],
            cos1: [0.0; NODE_COUNT],
            sin1: [0.0; NODE_COUNT],
            cos2: [0.0; NODE_COUNT],
            sin2: [0.0; NODE_COUNT],
            cos3: [0.0; NODE_COUNT],
            sin3: [0.0; NODE_COUNT],
            cos4: [0.0; NODE_COUNT],
            sin4: [0.0; NODE_COUNT],
        };
        for i in 0..NODE_COUNT {
            let a = (i as f64) / (NODE_COUNT as f64) * 2.0 * PI;
            t.angle[i] = a;
            t.cos1[i] = a.cos();
            t.sin1[i] = a.sin();
            t.cos2[i] = (2.0 * a).cos();
            t.sin2[i] = (2.0 * a).sin();
            t.cos3[i] = (3.0 * a).cos();
            t.sin3[i] = (3.0 * a).sin();
            t.cos4[i] = (4.0 * a).cos();
            t.sin4[i] = (4.0 * a).sin();
        }
        t
    })
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Avatar {
    pub id: i64,
    pub position: Point,
    pub velocity: Vector,
    pub angle: f64,
    spin: f64,
    pub presence: f64,
    growth: f64,
    pub leaving: bool,
    pub phase: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct Mode {
    a: f64,
    b: f64,
    va: f64,
    vb: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Layout {
    pub bubble: f64,
    pub avatar: f64,
    pub core: f64,
}

impl Layout {
    pub const WALL: f64 = WALL;

    pub fn make(count: usize, core: bool) -> Self {
        let n = count.max(1);
        let k = if n <= PACKING.len() {
            PACKING[n - 1]
        } else {
            3.2 + 0.25 * ((n - PACKING.len()) as f64)
        };
        let idle = swift_min(9.4, IDLE_RADIUS / k);
        if !core {
            return Self { bubble: IDLE_RADIUS, avatar: idle, core: 0.0 };
        }
        let annulus = (BUSY_RADIUS * WALL - CORE_RADIUS - 1.0) / 2.0;
        let ring = CORE_RADIUS + annulus + 1.0;
        let fit = PI * ring / (n as f64) * 0.9;
        Self { bubble: BUSY_RADIUS, avatar: swift_min(swift_min(idle, annulus), fit), core: CORE_RADIUS }
    }
}

#[derive(Clone, Debug)]
pub struct AIDuckBubblePhysics {
    pub duck_center: Point,
    pub duck_radius: f64,
    pub bounds: Rect,
    pub busy: bool,
    orbit_speed: f64,
    pub time: f64,
    orbit: f64,
    pub position: (f64, f64, f64),
    pub velocity: (f64, f64, f64),
    pub nodes: [Point; NODE_COUNT],
    modes: [Mode; 3],
    dent: f64,
    dent_velocity: f64,
    dent_angle: f64,
    pub avatars: Vec<Avatar>,
    pub core_level: f64,
    pub layout: Layout,
    pub front: bool,
    max_step: usize,
    accumulator: f64,
    last_duck: Option<Point>,
    duck_velocity: Vector,
    center_velocity: Vector,
    center_acceleration: Vector,
}

impl AIDuckBubblePhysics {
    pub fn new(duck_center: Point, duck_radius: f64, members: &[i64], bounds: Rect, busy: bool) -> Self {
        let layout = Layout::make(members.len(), busy);
        let room_left = duck_center.x - bounds.x;
        let room_right = (bounds.x + bounds.width) - duck_center.x;
        let needed = duck_radius + layout.bubble * 2.4 + 10.0;
        let orbit = if room_left >= needed || room_left >= room_right { PI } else { 0.0 };
        let mut physics = Self {
            duck_center,
            duck_radius,
            bounds,
            busy,
            orbit_speed: 2.0 * PI / 14.0,
            time: 0.0,
            orbit,
            position: (0.0, 0.0, 0.0),
            velocity: (0.0, 0.0, 0.0),
            nodes: [Point::ZERO; NODE_COUNT],
            modes: [Mode::default(); 3],
            dent: 0.0,
            dent_velocity: 0.0,
            dent_angle: 0.0,
            avatars: Vec::with_capacity(members.len()),
            core_level: if busy { 1.0 } else { 0.0 },
            layout,
            front: true,
            max_step: 0,
            accumulator: 0.0,
            last_duck: None,
            duck_velocity: Vector::ZERO,
            center_velocity: Vector::ZERO,
            center_acceleration: Vector::ZERO,
        };
        physics.position = physics.target(orbit);
        let center = physics.projected();
        let radius = physics.layout.bubble * physics.scale();
        let trig = node_trig();
        for i in 0..NODE_COUNT {
            physics.nodes[i] = Point::new(center.x + radius * trig.cos1[i], center.y + radius * trig.sin1[i]);
        }
        for &id in members {
            physics.avatars.push(Avatar {
                id,
                position: Point::ZERO,
                velocity: Vector::ZERO,
                angle: 0.0,
                spin: 0.0,
                presence: 1.0,
                growth: 0.0,
                leaving: false,
                phase: Self::phase(id),
            });
        }
        for i in 0..physics.avatars.len() {
            physics.avatars[i].position = physics.home(i);
        }
        physics
    }

    pub fn phase(id: i64) -> f64 {
        let mut x = (id as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
        x ^= x >> 29;
        ((x % 10_000) as f64) / 10_000.0 * 2.0 * PI
    }

    pub fn slot(index: usize) -> f64 {
        (index as f64) / (NODE_COUNT as f64) * 2.0 * PI
    }

    pub fn count(&self) -> usize {
        let active = self.avatars.iter().filter(|a| !a.leaving).count();
        active.max(1)
    }

    pub fn members(&self) -> Vec<i64> {
        self.avatars.iter().filter(|a| !a.leaving).map(|a| a.id).collect()
    }

    fn new_avatar(id: i64) -> Avatar {
        let angle = Self::phase(id);
        let c = angle.cos();
        let s = angle.sin();
        Avatar {
            id,
            position: Point::new(c * 1.5, s * 1.5),
            velocity: Vector::new(c * 30.0, s * 30.0),
            angle: 0.0,
            spin: 0.0,
            presence: 0.0,
            growth: 0.0,
            leaving: false,
            phase: angle,
        }
    }

    pub fn set_members(&mut self, ids: &[i64]) {
        if self.avatars.len() >= 8 && ids.len().saturating_mul(self.avatars.len()) > 128 {
            let cap = (self.avatars.len().saturating_mul(2)).max(16).next_power_of_two();
            let mask = cap - 1;
            let mut table = vec![usize::MAX; cap];
            let mut has_duplicate = false;
            for (index, avatar) in self.avatars.iter().enumerate() {
                let h = (avatar.id as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
                let mut slot = ((h ^ (h >> 32)) as usize) & mask;
                loop {
                    let existing = table[slot];
                    if existing == usize::MAX {
                        table[slot] = index;
                        break;
                    }
                    if self.avatars[existing].id == avatar.id {
                        has_duplicate = true;
                        break;
                    }
                    slot = (slot + 1) & mask;
                }
                if has_duplicate {
                    break;
                }
            }
            if !has_duplicate {
                for avatar in &mut self.avatars {
                    avatar.leaving = true;
                }
                let mut ordered = Vec::with_capacity(ids.len() + self.avatars.len());
                for &id in ids {
                    let h = (id as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
                    let mut slot = ((h ^ (h >> 32)) as usize) & mask;
                    let mut found = None;
                    loop {
                        let index = table[slot];
                        if index == usize::MAX {
                            break;
                        }
                        if self.avatars[index].id == id {
                            found = Some(index);
                            break;
                        }
                        slot = (slot + 1) & mask;
                    }
                    if let Some(index) = found {
                        let avatar = &mut self.avatars[index];
                        avatar.leaving = false;
                        ordered.push(*avatar);
                    } else {
                        ordered.push(Self::new_avatar(id));
                    }
                }
                for avatar in &self.avatars {
                    if avatar.leaving {
                        ordered.push(*avatar);
                    }
                }
                self.avatars = ordered;
                return;
            }
        }
        for avatar in &mut self.avatars {
            avatar.leaving = !ids.contains(&avatar.id);
        }
        let mut ordered = Vec::with_capacity(ids.len() + self.avatars.len());
        for &id in ids {
            if let Some(existing) = self.avatars.iter().find(|a| a.id == id) {
                ordered.push(*existing);
            } else {
                ordered.push(Self::new_avatar(id));
            }
        }
        for avatar in &self.avatars {
            if avatar.leaving {
                ordered.push(*avatar);
            }
        }
        self.avatars = ordered;
    }

    #[inline(always)]
    pub fn amplitude(&self) -> f64 {
        self.duck_radius + self.layout.bubble + 6.0
    }

    #[inline(always)]
    pub fn depth(&self) -> f64 {
        swift_max(-1.0, swift_min(1.0, self.position.2 / swift_max(1.0, self.amplitude())))
    }

    #[inline(always)]
    pub fn scale(&self) -> f64 {
        1.0 - 0.13 * self.depth()
    }

    #[inline(always)]
    pub fn opacity(&self) -> f64 {
        1.0 - 0.3 * swift_max(0.0, self.depth())
    }

    #[inline(always)]
    pub fn projected(&self) -> Point {
        Point::new(self.position.0, self.position.1 + TILT * self.position.2)
    }

    #[inline(always)]
    pub fn radius(&self) -> f64 {
        self.layout.bubble * self.scale()
    }

    pub fn target(&self, angle: f64) -> (f64, f64, f64) {
        let a = self.amplitude();
        let r = self.layout.bubble * 1.35 + 4.0;
        let left = swift_max(0.0, swift_min(a, self.duck_center.x - (self.bounds.x + r + 4.0)));
        let right = swift_max(0.0, swift_min(a, (self.bounds.x + self.bounds.width) - r - 4.0 - self.duck_center.x));
        let c = angle.cos();
        let x = self.duck_center.x + (if c >= 0.0 { right } else { left }) * c;
        let z = a * angle.sin();
        let low = self.bounds.y + r + 4.0 + TILT * a;
        let high = (self.bounds.y + self.bounds.height) - r - 4.0 - TILT * a;
        let y = if high > low {
            swift_max(low, swift_min(high, self.duck_center.y))
        } else {
            self.bounds.y + self.bounds.height / 2.0
        };
        (x, y, z)
    }

    fn home_ring(&self, count: usize) -> (f64, f64) {
        let layout = self.layout;
        let level = swift_min(1.0, layout.core / CORE_RADIUS);
        let inner = (layout.core + layout.avatar + 1.0) * level;
        let spread = if count > 1 {
            layout.avatar / (PI / (count as f64)).sin() + 0.4
        } else {
            0.0
        };
        let outer = layout.bubble * WALL - layout.avatar;
        let ring = if count == 1 {
            inner
        } else {
            swift_min(swift_max(inner, spread), swift_max(inner, outer))
        };
        let turn = self.time * (0.18 + 0.5 * self.core_level);
        (ring, turn)
    }

    pub fn home(&self, index: usize) -> Point {
        let count = self.count();
        let active_index = self.avatars[..index.min(self.avatars.len())]
            .iter()
            .filter(|a| !a.leaving)
            .count();
        let (ring, turn) = self.home_ring(count);
        if !(ring > 0.01) {
            return Point::ZERO;
        }
        let angle = (active_index as f64) / (count as f64) * 2.0 * PI + turn + 0.6;
        Point::new(ring * angle.cos(), ring * angle.sin())
    }

    #[inline(always)]
    pub fn avatar_screen_position(&self, avatar: &Avatar) -> Point {
        let center = self.projected();
        let s = self.scale();
        Point::new(center.x + avatar.position.x * s, center.y + avatar.position.y * s)
    }

    pub fn avatar_screen_positions(&self) -> Vec<Point> {
        let center = self.projected();
        let s = self.scale();
        self.avatars
            .iter()
            .map(|a| Point::new(center.x + a.position.x * s, center.y + a.position.y * s))
            .collect()
    }

    pub fn shape(&self, angle: f64) -> f64 {
        let mut factor = 1.0;
        for (index, &order) in MODE_ORDERS.iter().enumerate() {
            let k = order * angle;
            factor += self.modes[index].a * k.cos() + self.modes[index].b * k.sin();
        }
        if self.dent > 0.0001 {
            let mut delta = angle - self.dent_angle;
            if delta.is_finite() {
                while delta > PI {
                    delta -= 2.0 * PI;
                }
                while delta < -PI {
                    delta += 2.0 * PI;
                }
            }
            factor -= self.dent * (-(delta * delta) / (2.0 * 0.5 * 0.5)).exp();
        }
        swift_max(0.5, factor)
    }

    pub fn contains(&self, point: Point) -> bool {
        let center = self.projected();
        let dx = point.x - center.x;
        let dy = point.y - center.y;
        let distance = (dx * dx + dy * dy).sqrt();
        distance <= self.radius() * self.shape(dy.atan2(dx))
    }

    pub fn hide_core(&mut self) {
        self.core_level = 0.0;
    }

    pub fn drift(&self) -> f64 {
        let goal = self.target(self.orbit);
        let dx = self.position.0 - goal.0;
        let dy = self.position.1 - goal.1;
        let dz = self.position.2 - goal.2;
        (dx * dx + dy * dy + dz * dz).sqrt()
    }

    pub fn is_calm(&self) -> bool {
        if self.busy || !(self.core_level < CALM_CORE) || !(self.dent_velocity.abs() < CALM_DENT_SPEED) {
            return false;
        }
        if !(self.duck_velocity.length_sqrt() < CALM_DUCK_SPEED)
            || !(self.center_acceleration.length_sqrt() < CALM_ACCELERATION)
            || !(self.drift() < CALM_DRIFT)
        {
            return false;
        }
        let wanted = Layout::make(self.count(), self.busy);
        if !((self.layout.bubble - wanted.bubble).abs() < CALM_LAYOUT)
            || !((self.layout.avatar - wanted.avatar).abs() < CALM_LAYOUT)
            || !((self.layout.core - wanted.core).abs() < CALM_LAYOUT)
        {
            return false;
        }
        for mode in &self.modes {
            if mode.va.abs() >= CALM_MODE_SPEED || mode.vb.abs() >= CALM_MODE_SPEED {
                return false;
            }
        }
        for avatar in &self.avatars {
            if avatar.leaving
                || !((avatar.presence - 1.0).abs() < CALM_PRESENCE)
                || !(avatar.growth.abs() < CALM_GROWTH)
                || !(avatar.velocity.length_sqrt() < CALM_AVATAR_SPEED)
            {
                return false;
            }
        }
        true
    }

    pub fn advance(&mut self, elapsed: f64) {
        let elapsed = if elapsed.is_nan() {
            0.0
        } else {
            swift_min(swift_max(elapsed, 0.0), 0.1)
        };
        let target = self.duck_center;
        let mut from = self.last_duck.unwrap_or(target);
        let jump = Vector::new(target.x - from.x, target.y - from.y);
        let distance = jump.length_sqrt();
        if distance > TELEPORT {
            let keep = 40.0 / distance;
            let shift = Vector::new(jump.dx * (1.0 - keep), jump.dy * (1.0 - keep));
            self.translate(shift);
            from = Point::new(from.x + shift.dx, from.y + shift.dy);
        }
        if elapsed > 0.0 {
            let blend = swift_min(1.0, elapsed * 14.0);
            self.duck_velocity.dx += ((target.x - from.x) / elapsed - self.duck_velocity.dx) * blend;
            self.duck_velocity.dy += ((target.y - from.y) / elapsed - self.duck_velocity.dy) * blend;
        }
        self.last_duck = Some(target);
        self.accumulator += elapsed;
        let raw_steps = self.accumulator / SUBSTEP;
        if !(raw_steps >= 1.0) {
            return;
        }
        let acc_steps = if raw_steps.is_finite() {
            raw_steps.min(1e15) as usize
        } else {
            MAX_SUBSTEPS
        };
        if acc_steps == 0 {
            return;
        }
        self.accumulator -= (acc_steps as f64) * SUBSTEP;
        let travel = (target.x - from.x).hypot(target.y - from.y);
        let cfl_raw = (travel / 1.5).ceil();
        let cfl = if cfl_raw.is_finite() && cfl_raw > 0.0 {
            cfl_raw.min(MAX_SUBSTEPS as f64) as usize
        } else if cfl_raw.is_infinite() && cfl_raw > 0.0 {
            MAX_SUBSTEPS
        } else {
            0
        };
        let total = (acc_steps as f64) * SUBSTEP;
        let steps = MAX_SUBSTEPS.min(acc_steps.max(cfl));
        self.max_step = self.max_step.max(steps);
        let h = total / (steps as f64);
        let dx = target.x - from.x;
        let dy = target.y - from.y;
        let steps_f = steps as f64;
        let active_count = self.count();
        let wanted = Layout::make(active_count, self.busy);
        let ease_core = 1.0 - (-2.6 * h).exp();
        let ease_layout = 1.0 - (-3.2 * h).exp();
        let ease_accel = 1.0 - (-20.0 * h).exp();
        for index in 1..=steps {
            let fraction = (index as f64) / steps_f;
            self.duck_center = Point::new(from.x + dx * fraction, from.y + dy * fraction);
            self.step_inner(h, active_count, wanted, ease_core, ease_layout, ease_accel, index == steps);
        }
        self.duck_center = target;
        self.update_order();
    }

    fn translate(&mut self, shift: Vector) {
        self.position.0 += shift.dx;
        self.position.1 += shift.dy;
        for node in &mut self.nodes {
            node.x += shift.dx;
            node.y += shift.dy;
        }
    }

    fn update_order(&mut self) {
        let wants_front = self.position.2 < 0.0;
        if wants_front == self.front {
            return;
        }
        let center = self.projected();
        let gap = (center.x - self.duck_center.x).hypot(center.y - self.duck_center.y);
        if gap > self.radius() + self.duck_radius - 2.0 {
            self.front = wants_front;
        }
    }

    fn step_inner(
        &mut self,
        h: f64,
        active_count: usize,
        wanted: Layout,
        ease_core: f64,
        ease_layout: f64,
        ease_accel: f64,
        update_nodes: bool,
    ) {
        self.time += h;
        let dt = h;
        self.orbit += self.orbit_speed * h;
        if self.orbit > 2.0 * PI {
            self.orbit -= 2.0 * PI;
        }
        let goal = if self.busy { 1.0 } else { 0.0 };
        self.core_level += (goal - self.core_level) * ease_core;
        self.layout = Layout {
            bubble: self.layout.bubble + (wanted.bubble - self.layout.bubble) * ease_layout,
            avatar: self.layout.avatar + (wanted.avatar - self.layout.avatar) * ease_layout,
            core: self.layout.core + (wanted.core - self.layout.core) * ease_layout,
        };
        let before = self.projected();
        let target = self.target(self.orbit);
        let k = 55.0;
        let c = 8.5;
        let mut ax = k * (target.0 - self.position.0) - c * (self.velocity.0 - self.duck_velocity.dx);
        let mut ay = k * (target.1 - self.position.1) - c * (self.velocity.1 - self.duck_velocity.dy);
        let mut az = k * (target.2 - self.position.2) - c * self.velocity.2;
        let gx = self.position.0 - self.duck_center.x;
        let gy = self.position.1 - self.duck_center.y;
        let gz = self.position.2;
        let duck_distance = swift_max(0.001, (gx * gx + gy * gy + gz * gz).sqrt());
        let clearance = self.duck_radius + self.layout.bubble * 0.9;
        if duck_distance < clearance {
            let push = 260.0 * (clearance - duck_distance);
            ax += push * gx / duck_distance;
            ay += push * gy / duck_distance;
            az += push * gz / duck_distance;
        }
        let accel = (ax * ax + ay * ay + az * az).sqrt();
        let limit = 9000.0;
        if accel > limit {
            ax *= limit / accel;
            ay *= limit / accel;
            az *= limit / accel;
        }
        self.velocity.0 += ax * dt;
        self.velocity.1 += ay * dt;
        self.velocity.2 += az * dt;
        self.position.0 += self.velocity.0 * dt;
        self.position.1 += self.velocity.1 * dt;
        self.position.2 += self.velocity.2 * dt;
        let lx = self.position.0 - target.0;
        let ly = self.position.1 - target.1;
        let lz = self.position.2 - target.2;
        let lag_length = (lx * lx + ly * ly + lz * lz).sqrt();
        if lag_length > LEASH {
            let f = LEASH / lag_length;
            self.position = (target.0 + lx * f, target.1 + ly * f, target.2 + lz * f);
            let nx = lx / lag_length;
            let ny = ly / lag_length;
            let nz = lz / lag_length;
            let outward = (self.velocity.0 - self.duck_velocity.dx) * nx
                + (self.velocity.1 - self.duck_velocity.dy) * ny
                + self.velocity.2 * nz;
            if outward > 0.0 {
                self.velocity.0 -= outward * nx;
                self.velocity.1 -= outward * ny;
                self.velocity.2 -= outward * nz;
            }
        }
        self.keep_on_screen();
        let center = self.projected();
        let moved = Vector::new((center.x - before.x) / dt, (center.y - before.y) / dt);
        self.center_acceleration.dx +=
            ((moved.dx - self.center_velocity.dx) / dt - self.center_acceleration.dx) * ease_accel;
        self.center_acceleration.dy +=
            ((moved.dy - self.center_velocity.dy) / dt - self.center_acceleration.dy) * ease_accel;
        self.center_velocity = moved;
        let min_shape = self.step_membrane(dt, center, update_nodes);
        self.step_avatars(dt, active_count, min_shape);
    }

    fn keep_on_screen(&mut self) {
        let reach = self.radius() * (1.0 + MAX_DEFORMATION) + 1.0;
        let min_x = self.bounds.x + reach;
        let max_x = (self.bounds.x + self.bounds.width) - reach;
        if max_x > min_x {
            if self.position.0 < min_x {
                self.position.0 = min_x;
                self.velocity.0 = swift_max(self.velocity.0, 0.0);
            } else if self.position.0 > max_x {
                self.position.0 = max_x;
                self.velocity.0 = swift_min(self.velocity.0, 0.0);
            }
        }
        let min_y = self.bounds.y + reach;
        let max_y = (self.bounds.y + self.bounds.height) - reach;
        let y = self.position.1 + TILT * self.position.2;
        if max_y > min_y {
            if y < min_y {
                self.position.1 += min_y - y;
                self.velocity.1 = swift_max(self.velocity.1, 0.0);
            } else if y > max_y {
                self.position.1 -= y - max_y;
                self.velocity.1 = swift_min(self.velocity.1, 0.0);
            }
        }
    }

    fn step_membrane(&mut self, dt: f64, center: Point, update_nodes: bool) -> f64 {
        let a = self.center_acceleration;
        let drive = (a.length_sqrt() / 5000.0).tanh();
        let heading = a.dy.atan2(a.dx);
        let t = self.time;
        let mut total = 0.0;
        for index in 0..3 {
            let k = MODE_ORDERS[index];
            let angle = k * (heading + MODE_PHASES[index]);
            let wobble = MODE_IDLE[index] * (t * (0.7 + 0.31 * k) + k).sin();
            let wobble_b = MODE_IDLE[index] * (t * (0.53 + 0.27 * k) + 2.0 * k).cos();
            let target_a = MODE_GAINS[index] * drive * angle.cos() + wobble;
            let target_b = MODE_GAINS[index] * drive * angle.sin() + wobble_b;
            let omega = MODE_FREQUENCIES[index];
            let zeta = 0.24;
            let mut mode = self.modes[index];
            mode.va += (-omega * omega * (mode.a - target_a) - 2.0 * zeta * omega * mode.va) * dt;
            mode.vb += (-omega * omega * (mode.b - target_b) - 2.0 * zeta * omega * mode.vb) * dt;
            mode.a += mode.va * dt;
            mode.b += mode.vb * dt;
            self.modes[index] = mode;
            total += (mode.a * mode.a + mode.b * mode.b).sqrt();
        }
        let total_amp = if total > MAX_DEFORMATION {
            let f = MAX_DEFORMATION / total;
            for mode in &mut self.modes {
                mode.a *= f;
                mode.b *= f;
                mode.va *= f;
                mode.vb *= f;
            }
            MAX_DEFORMATION
        } else {
            total
        };
        let rho = self.radius();
        let to_duck = Vector::new(self.duck_center.x - center.x, self.duck_center.y - center.y);
        let gap = to_duck.length_sqrt();
        let weight = swift_max(0.0, 1.0 - self.depth().abs() / 0.5);
        let goal = swift_max(0.0, swift_min(0.4, (self.duck_radius + rho - gap) / swift_max(1.0, rho))) * weight;
        if goal > 0.001 {
            self.dent_angle = to_duck.dy.atan2(to_duck.dx);
        }
        self.dent_velocity += (-18.0 * 18.0 * (self.dent - goal) - 2.0 * 0.7 * 18.0 * self.dent_velocity) * dt;
        self.dent = swift_max(0.0, swift_min(0.45, self.dent + self.dent_velocity * dt));
        if update_nodes {
            let trig = node_trig();
            let (m0a, m0b) = (self.modes[0].a, self.modes[0].b);
            let (m1a, m1b) = (self.modes[1].a, self.modes[1].b);
            let (m2a, m2b) = (self.modes[2].a, self.modes[2].b);
            if self.dent > 0.0001 {
                let dent = self.dent;
                let dent_angle = self.dent_angle;
                for i in 0..NODE_COUNT {
                    let mut factor = 1.0;
                    factor += m0a * trig.cos2[i] + m0b * trig.sin2[i];
                    factor += m1a * trig.cos3[i] + m1b * trig.sin3[i];
                    factor += m2a * trig.cos4[i] + m2b * trig.sin4[i];
                    let mut delta = trig.angle[i] - dent_angle;
                    if delta.is_finite() {
                        while delta > PI {
                            delta -= 2.0 * PI;
                        }
                        while delta < -PI {
                            delta += 2.0 * PI;
                        }
                    }
                    factor -= dent * (-(delta * delta) / (2.0 * 0.5 * 0.5)).exp();
                    let r = rho * swift_max(0.5, factor);
                    self.nodes[i] = Point::new(center.x + r * trig.cos1[i], center.y + r * trig.sin1[i]);
                }
            } else {
                for i in 0..NODE_COUNT {
                    let mut factor = 1.0;
                    factor += m0a * trig.cos2[i] + m0b * trig.sin2[i];
                    factor += m1a * trig.cos3[i] + m1b * trig.sin3[i];
                    factor += m2a * trig.cos4[i] + m2b * trig.sin4[i];
                    let r = rho * swift_max(0.5, factor);
                    self.nodes[i] = Point::new(center.x + r * trig.cos1[i], center.y + r * trig.sin1[i]);
                }
            }
        }
        if total_amp.is_finite() && self.dent.is_finite() {
            let dent_bound = if self.dent > 0.0001 { self.dent } else { 0.0 };
            swift_max(0.5, 1.0 - total_amp - dent_bound) - 1e-9
        } else {
            0.0
        }
    }

    pub fn membrane_radius(&self, angle: f64) -> f64 {
        self.layout.bubble * self.shape(angle)
    }

    pub fn flow(&self, p: Point) -> Vector {
        let r = swift_max(1.0, self.layout.bubble);
        let k = PI / r;
        let t = self.time;
        let omega = 0.32 + 0.9 * self.core_level;
        let falloff = swift_max(0.0, 1.0 - (p.x * p.x + p.y * p.y) / (r * r));
        let mut u = Vector::new(-omega * p.y * falloff, omega * p.x * falloff);
        let a1 = 2.4 * r / PI;
        let a2 = 1.6 * r / PI;
        let arg1x = k * p.x + 0.7 * t;
        let arg1y = k * p.y - 0.5 * t + 1.3;
        let (s1x, c1x) = (arg1x.sin(), arg1x.cos());
        let (s1y, c1y) = (arg1y.sin(), arg1y.cos());
        let k2x = 1.7 * k;
        let k2y = 1.3 * k;
        let arg2x = k2x * p.x - 0.43 * t + 2.1;
        let arg2y = k2y * p.y + 0.61 * t;
        let (s2x, c2x) = (arg2x.sin(), arg2x.cos());
        let (s2y, c2y) = (arg2y.sin(), arg2y.cos());
        let dpsi_dy = a1 * s1x * c1y * k + a2 * s2x * c2y * k2y;
        let dpsi_dx = a1 * c1x * s1y * k + a2 * c2x * s2y * k2x;
        let noise = 2.2;
        u.dx += dpsi_dy * noise;
        u.dy -= dpsi_dx * noise;
        u
    }

    fn step_avatars(&mut self, dt: f64, count: usize, min_shape: f64) {
        let layout = self.layout;
        let r = layout.avatar;
        let s = swift_max(0.01, self.scale());
        let tau = 0.5;
        let mut slosh = Vector::new(-0.6 * self.center_acceleration.dx / s, -0.6 * self.center_acceleration.dy / s);
        let slosh_length = slosh.length_sqrt();
        if slosh_length > 2500.0 {
            slosh.dx *= 2500.0 / slosh_length;
            slosh.dy *= 2500.0 / slosh_length;
        }
        let (ring, turn) = self.home_ring(count);
        let ring_valid = ring > 0.01;
        let count_f = count as f64;
        let n = self.avatars.len();
        let min_membrane = if layout.bubble > 0.0 && layout.bubble.is_finite() && min_shape > 0.0 {
            layout.bubble * min_shape
        } else {
            0.0
        };
        let min_wall = if min_membrane > 0.0 { min_membrane * WALL - r } else { f64::NEG_INFINITY };
        let min_limit = if min_membrane > 0.0 {
            swift_max(0.0, min_membrane * 0.985 - r)
        } else {
            f64::NEG_INFINITY
        };
        let flow_r = swift_max(1.0, layout.bubble);
        let flow_r2 = flow_r * flow_r;
        let flow_k = PI / flow_r;
        let flow_t = self.time;
        let flow_omega = 0.32 + 0.9 * self.core_level;
        let flow_a1 = 2.4 * flow_r / PI;
        let flow_a2 = 1.6 * flow_r / PI;
        let flow_k2x = 1.7 * flow_k;
        let flow_k2y = 1.3 * flow_k;
        let flow_t1x = 0.7 * flow_t;
        let flow_t1y = 0.5 * flow_t;
        let flow_t2x = 0.43 * flow_t;
        let flow_t2y = 0.61 * flow_t;
        let angle_time = self.time * 0.6;
        let mut active_idx = 0_usize;
        for index in 0..n {
            let mut avatar = self.avatars[index];
            let anchor = if ring_valid {
                let angle = (active_idx as f64) / count_f * 2.0 * PI + turn + 0.6;
                Point::new(ring * angle.cos(), ring * angle.sin())
            } else {
                Point::ZERO
            };
            if !avatar.leaving {
                active_idx += 1;
            }
            if avatar.leaving {
                avatar.presence = swift_max(0.0, avatar.presence - 5.0 * dt);
            } else {
                avatar.growth += ((1.0 - avatar.presence) * 90.0 - avatar.growth * 11.0) * dt;
                avatar.presence += avatar.growth * dt;
            }
            let px = avatar.position.x;
            let py = avatar.position.y;
            let p2 = px * px + py * py;
            let falloff = swift_max(0.0, 1.0 - p2 / flow_r2);
            let arg1x = flow_k * px + flow_t1x;
            let arg1y = flow_k * py - flow_t1y + 1.3;
            let (s1x, c1x) = (arg1x.sin(), arg1x.cos());
            let (s1y, c1y) = (arg1y.sin(), arg1y.cos());
            let arg2x = flow_k2x * px - flow_t2x + 2.1;
            let arg2y = flow_k2y * py + flow_t2y;
            let (s2x, c2x) = (arg2x.sin(), arg2x.cos());
            let (s2y, c2y) = (arg2y.sin(), arg2y.cos());
            let dpsi_dy = flow_a1 * s1x * c1y * flow_k + flow_a2 * s2x * c2y * flow_k2y;
            let dpsi_dx = flow_a1 * c1x * s1y * flow_k + flow_a2 * c2x * s2y * flow_k2x;
            let udx = -flow_omega * py * falloff + dpsi_dy * 2.2;
            let udy = flow_omega * px * falloff - dpsi_dx * 2.2;
            let mut ax = (udx - avatar.velocity.dx) / tau + slosh.dx + 1.0 * (anchor.x - px);
            let mut ay = (udy - avatar.velocity.dy) / tau + slosh.dy + 1.0 * (anchor.y - py) + 2.0;
            for other in 0..n {
                if other == index {
                    continue;
                }
                let o = self.avatars[other];
                let limit = r * (avatar.presence + o.presence) + 1.5;
                let dx = px - o.position.x;
                let dy = py - o.position.y;
                if dx.abs() < limit && dy.abs() < limit {
                    let distance = swift_max(0.001, (dx * dx + dy * dy).sqrt());
                    let overlap = limit - distance;
                    if overlap > 0.0 {
                        ax += 40.0 * overlap * dx / distance;
                        ay += 40.0 * overlap * dy / distance;
                    }
                }
            }
            let distance = swift_max(0.001, p2.sqrt());
            if layout.core > 0.0 {
                let keep = layout.core + r + 1.5;
                if distance < keep {
                    ax += 50.0 * (keep - distance) * px / distance;
                    ay += 50.0 * (keep - distance) * py / distance;
                }
            }
            if distance > min_wall {
                let wall = self.membrane_radius(py.atan2(px)) * WALL - r;
                if distance > wall {
                    let excess = distance - wall;
                    ax -= 60.0 * excess * px / distance;
                    ay -= 60.0 * excess * py / distance;
                }
            }
            avatar.velocity.dx += ax * dt;
            avatar.velocity.dy += ay * dt;
            let speed = avatar.velocity.length_sqrt();
            if speed > 240.0 {
                avatar.velocity.dx *= 240.0 / speed;
                avatar.velocity.dy *= 240.0 / speed;
            }
            avatar.position.x += avatar.velocity.dx * dt;
            avatar.position.y += avatar.velocity.dy * dt;
            let tangential = (avatar.velocity.dy * avatar.position.x - avatar.velocity.dx * avatar.position.y)
                / swift_max(1.0, distance);
            let goal_angle = 0.12 * (angle_time + avatar.phase).sin() - tangential * 0.004;
            avatar.spin += ((goal_angle - avatar.angle) * 6.0 - avatar.spin * 3.0) * dt;
            avatar.angle += avatar.spin * dt;
            self.avatars[index] = avatar;
        }
        for i in 0..n {
            for j in (i + 1)..n {
                let limit = r * (self.avatars[i].presence + self.avatars[j].presence) + 0.5;
                let dx = self.avatars[j].position.x - self.avatars[i].position.x;
                let dy = self.avatars[j].position.y - self.avatars[i].position.y;
                if dx.abs() < limit && dy.abs() < limit {
                    let distance = swift_max(0.001, (dx * dx + dy * dy).sqrt());
                    let overlap = limit - distance;
                    if overlap > 0.0 {
                        let fx = dx / distance * overlap * 0.1;
                        let fy = dy / distance * overlap * 0.1;
                        self.avatars[i].position.x -= fx;
                        self.avatars[i].position.y -= fy;
                        self.avatars[j].position.x += fx;
                        self.avatars[j].position.y += fy;
                    }
                }
            }
        }
        let mut any_dead = false;
        for index in 0..n {
            let mut avatar = self.avatars[index];
            if layout.core > 0.0 {
                let distance = swift_max(
                    0.001,
                    (avatar.position.x * avatar.position.x + avatar.position.y * avatar.position.y).sqrt(),
                );
                let keep = layout.core + r + 0.5;
                if distance < keep {
                    let f = 1.0 + (keep / distance - 1.0) * 0.25;
                    avatar.position.x *= f;
                    avatar.position.y *= f;
                }
            }
            let distance = (avatar.position.x * avatar.position.x + avatar.position.y * avatar.position.y).sqrt();
            if distance > min_limit && distance > 0.001 {
                let limit = swift_max(
                    0.0,
                    self.membrane_radius(avatar.position.y.atan2(avatar.position.x)) * 0.985 - r,
                );
                if distance > limit {
                    avatar.position.x *= limit / distance;
                    avatar.position.y *= limit / distance;
                    let denom = swift_max(0.001, limit);
                    let nx = avatar.position.x / denom;
                    let ny = avatar.position.y / denom;
                    let outward = avatar.velocity.dx * nx + avatar.velocity.dy * ny;
                    if outward > 0.0 {
                        avatar.velocity.dx -= outward * nx;
                        avatar.velocity.dy -= outward * ny;
                    }
                }
            }
            if avatar.leaving && avatar.presence <= 0.001 {
                any_dead = true;
            }
            self.avatars[index] = avatar;
        }
        if any_dead {
            self.avatars.retain(|a| !(a.leaving && a.presence <= 0.001));
        }
    }
}
