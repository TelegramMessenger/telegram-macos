use std::array;
use std::f32::consts::PI;

use crate::math;

const CONFETTI: usize = 150;
const FALLING: usize = 70;
const FROM_THE_LEFT: usize = 110;
const STRIKE: usize = 7;
const GUSTS: usize = 20;
const LARGEST_SIDE: f64 = 65_536.0;
const LONGEST: f32 = 12.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Effect {
    Confetti,
    Strike,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Pieces<'a> {
    pub sprite: &'a [u8],
    pub width: &'a [f64],
    pub height: &'a [f64],
    pub mass: &'a [f32],
    pub spin: &'a [f32],
    pub x: &'a [f64],
    pub y: &'a [f64],
    pub velocity_x: &'a [f32],
    pub velocity_y: &'a [f32],
    pub rotation: &'a [f32],
    pub scale: &'a [f64],
    pub opacity: &'a [f32],
}

#[derive(Clone, Debug)]
struct Generator(u64);

#[derive(Clone, Debug)]
struct Table<const N: usize> {
    sprite: [u8; N],
    width: [f64; N],
    height: [f64; N],
    mass: [f32; N],
    spin: [f32; N],
    x: [f64; N],
    y: [f64; N],
    velocity_x: [f32; N],
    velocity_y: [f32; N],
    rotation: [f32; N],
    scale: [f64; N],
    opacity: [f32; N],
}

#[derive(Clone, Debug)]
enum Kind {
    Nothing,
    Confetti(Box<Table<CONFETTI>>),
    Strike(Box<Table<STRIKE>>),
}

#[derive(Clone, Debug)]
pub struct Burst {
    effect: Effect,
    kind: Kind,
    area_height: f64,
    is_hidden: bool,
    time: f32,
    generator: Generator,
}

impl Generator {
    fn sample(&mut self, low: f32, high: f32) -> f32 {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        low + (high - low) * ((self.0 >> 40) as f32 / 16_777_216.0)
    }
}

impl<const N: usize> Table<N> {
    fn new() -> Box<Self> {
        let mut table = Box::new(Self {
            sprite: [0; N],
            width: [0.0; N],
            height: [0.0; N],
            mass: [0.0; N],
            spin: [0.0; N],
            x: [0.0; N],
            y: [0.0; N],
            velocity_x: [0.0; N],
            velocity_y: [0.0; N],
            rotation: [0.0; N],
            scale: [0.0; N],
            opacity: [0.0; N],
        });
        table.scale.fill(1.0);
        table.opacity.fill(1.0);
        table
    }

    fn pieces(&self) -> Pieces<'_> {
        Pieces {
            sprite: &self.sprite,
            width: &self.width,
            height: &self.height,
            mass: &self.mass,
            spin: &self.spin,
            x: &self.x,
            y: &self.y,
            velocity_x: &self.velocity_x,
            velocity_y: &self.velocity_y,
            rotation: &self.rotation,
            scale: &self.scale,
            opacity: &self.opacity,
        }
    }

    fn glide(&mut self, dt: f32) {
        for (x, velocity) in self.x.iter_mut().zip(&self.velocity_x) {
            *x += f64::from(velocity * dt);
        }
        for (y, velocity) in self.y.iter_mut().zip(&self.velocity_y) {
            *y += f64::from(velocity * dt);
        }
    }

    fn fall(&mut self, gravity: f32, dt: f32) {
        for (velocity, mass) in self.velocity_y.iter_mut().zip(&self.mass) {
            *velocity += gravity * mass * dt;
        }
    }

    fn slow_down(&mut self, damping: f32, frames: f32) {
        if damping == 1.0 {
            return;
        }
        let decay = math::pow(damping, frames);
        for index in 0..N {
            let decay = if self.y[index] > 0.0 { decay } else { 1.0 };
            self.velocity_x[index] *= decay;
            self.velocity_y[index] *= decay;
        }
    }
}

impl Table<CONFETTI> {
    fn confetti([width, height]: [f64; 2], side: f64, generator: &mut Generator) -> Box<Self> {
        let mut table = Self::new();
        let (base, spread) = ((height * 0.85) as f32, (height / 12.0) as f32);
        let angle = PI.next_down() / 2.0 + math::atan(base / (width * 0.8) as f32);
        for index in 0..CONFETTI {
            let sprite = if index < FALLING { index } else { index - FALLING } % 8;
            let factor = f64::from(generator.sample(0.8, 1.6));
            let (wide, high) = if sprite < 4 { (side, side) } else { (2.0, 6.0) };
            table.sprite[index] = sprite as u8;
            table.width[index] = wide * factor;
            table.height[index] = high * factor;
            if index < FALLING {
                table.x[index] = f64::from(generator.sample(0.0, width as f32)).floor();
                table.y[index] = -1.0 - f64::from(generator.sample(0.0, height as f32)).floor();
                table.velocity_y[index] = generator.sample(3.0, 5.0);
                table.mass[index] = generator.sample(40.0, 50.0);
            } else {
                let is_left = index < FROM_THE_LEFT;
                let speed = generator.sample(1.1, 1.6) * 1200.0;
                let (sin, cos) = math::sin_cos(generator.sample(angle - 0.2, angle + 0.2));
                let offset = f64::from(generator.sample(0.0, 100.0));
                table.x[index] = if is_left { -5.0 - offset } else { width + 5.0 + offset };
                table.y[index] = f64::from(generator.sample(base - spread, base + spread));
                table.velocity_x[index] = if is_left { speed } else { -speed } * sin;
                table.velocity_y[index] = speed * cos;
                table.mass[index] = generator.sample(100.0, 110.0);
            }
            table.spin[index] = generator.sample(1.0, 6.0);
        }
        table
    }

    fn flutter(&mut self, now: f32, elapsed: f32, area_height: f64, generator: &mut Generator) -> bool {
        let frames = elapsed * 60.0;
        let (dt, damping) = slowdown(now, elapsed, 0.27, 0.9).unwrap_or((elapsed, 1.0));
        let strength = frames.sqrt();
        let gusts: [f32; GUSTS] = array::from_fn(|_| generator.sample(-9.0, 9.0) * strength);
        self.glide(dt);
        self.fall(9.8, dt);
        for (rotation, spin) in self.rotation.iter_mut().zip(&self.spin) {
            *rotation += spin * dt;
        }
        for velocities in self.velocity_x.chunks_mut(GUSTS) {
            for (velocity, gust) in velocities.iter_mut().zip(&gusts) {
                *velocity += gust;
            }
        }
        self.slow_down(damping, frames);
        let bottom = area_height + 30.0;
        !self.y.iter().any(|y| *y < bottom)
    }
}

impl Table<STRIKE> {
    fn strike([width, height]: [f64; 2], generator: &mut Generator) -> Box<Self> {
        let mut table = Self::new();
        let radius = (width / 8.0).max(25.0);
        for index in 0..STRIKE {
            let side = f64::from(generator.sample(20.0, 28.0));
            let (sin, cos) = math::sin_cos_at_run_time(360.0 / 7.0 * index as f64);
            table.sprite[index] = index as u8;
            table.width[index] = side;
            table.height[index] = side;
            table.x[index] = width / 2.0 + radius * sin;
            table.y[index] = height / 2.0 + radius * cos;
            table.mass[index] = generator.sample(40.0, 50.0);
            table.velocity_y[index] = generator.sample(3.0, 5.0);
        }
        table
    }

    fn fly(&mut self, now: f32, elapsed: f32, area_height: f64, generator: &mut Generator) -> bool {
        let (start, length) = (0.05, 0.2);
        let is_launching = now < start;
        let (dt, damping) =
            slowdown(now, elapsed, start, length).unwrap_or((elapsed, if is_launching { 1.05 } else { 1.0 }));
        self.glide(dt);
        if is_launching {
            for (index, mass) in self.mass.iter().enumerate() {
                let sign = if generator.sample(0.0, 1.0) < 0.5 { -1.0 } else { 1.0 };
                self.velocity_x[index] += sign * generator.sample(5.0, 10.0) * mass * dt;
                self.velocity_y[index] -= generator.sample(40.0, 50.0) * mass * dt;
            }
        } else {
            self.fall(6.0, dt);
        }
        if now > start + length + 0.35 {
            for (index, y) in self.y.iter().enumerate() {
                let fade = ((y - area_height / 2.0) / (area_height / 3.0)).max(0.0);
                self.scale[index] = (1.0 - fade).max(0.0);
                self.opacity[index] = self.scale[index] as f32;
            }
        } else {
            self.scale = [appearance(now); STRIKE];
        }
        self.slow_down(damping, elapsed * 60.0);
        self.y.iter().all(|y| *y >= area_height)
    }
}

impl Burst {
    pub fn new(effect: Effect, size: [f64; 2], stars: bool, reduce_motion: bool, seed: u64) -> Self {
        let mut generator = Generator(seed);
        let has_room = size.iter().all(|side| (1.0..=LARGEST_SIDE).contains(side));
        let kind = match effect {
            Effect::Confetti if has_room && !reduce_motion => {
                let side = if stars { 12.0 } else { 8.0 };
                Kind::Confetti(Table::confetti(size, side, &mut generator))
            }
            Effect::Strike if has_room => Kind::Strike(Table::strike(size, &mut generator)),
            _ => Kind::Nothing,
        };
        Self { effect, kind, area_height: size[1], is_hidden: reduce_motion, time: 0.0, generator }
    }

    pub fn first_step(&self) -> Option<f64> {
        matches!(self.kind, Kind::Strike(_)).then_some(1.0 / 60.0)
    }

    pub fn is_hidden(&self) -> bool {
        self.is_hidden
    }

    pub fn pieces(&self) -> Pieces<'_> {
        match &self.kind {
            Kind::Confetti(table) if !self.is_hidden => table.pieces(),
            Kind::Strike(table) if !self.is_hidden => table.pieces(),
            _ => Pieces::default(),
        }
    }

    pub fn advance(&mut self, duration: f64, reduce_motion: bool) -> bool {
        let is_strike = self.effect == Effect::Strike;
        self.is_hidden |= is_strike && reduce_motion;
        let is_still = matches!(self.kind, Kind::Nothing) || (reduce_motion && !is_strike);
        if is_still || !duration.is_finite() || self.time >= LONGEST {
            return true;
        }
        if duration <= 0.0 {
            return false;
        }
        let now = self.time;
        let elapsed = duration.min(0.1) as f32;
        self.time += elapsed;
        match &mut self.kind {
            Kind::Nothing => true,
            Kind::Confetti(table) => table.flutter(now, elapsed, self.area_height, &mut self.generator),
            Kind::Strike(table) => table.fly(now, elapsed, self.area_height, &mut self.generator),
        }
    }
}

fn slowdown(time: f32, dt: f32, start: f32, duration: f32) -> Option<(f32, f32)> {
    if !(start..=start + duration).contains(&time) {
        return None;
    }
    let elapsed = time - start;
    let transition = if elapsed < 0.15 { elapsed / 0.15 } else { ((duration - elapsed) / 0.5).min(1.0) };
    Some((dt * (1.0 - 0.7 * transition), 1.0 - 0.06 * transition))
}

fn appearance(time: f32) -> f64 {
    if time < 0.1 { 0.1 + 0.9 * ease(f64::from(time / 0.1)) } else { 1.0 }
}

fn ease(x: f64) -> f64 {
    let curve = |t: f64, first: f64, second: f64| {
        let rest = 1.0 - t;
        3.0 * rest * rest * t * first + 3.0 * rest * t * t * second + t * t * t
    };
    let (mut low, mut high, mut t) = (0.0, 1.0, x);
    for _ in 0..48 {
        let value = curve(t, 0.42, 0.58);
        if (value - x).abs() < 1e-7 {
            break;
        }
        if value < x {
            low = t;
        } else {
            high = t;
        }
        t = (low + high) / 2.0;
    }
    curve(t, 0.0, 1.0)
}

#[cfg(test)]
mod tests {
    use super::appearance;

    #[test]
    fn a_strike_appears_over_the_former_ease_in_out_scale() {
        assert_eq!(appearance(0.0), 0.1);
        assert!((appearance(0.05) - 0.55).abs() < 1e-4);
        assert_eq!([appearance(0.1), appearance(0.5)], [1.0; 2]);
        assert!(appearance(0.02) < 0.1 + 0.9 * 0.2);
    }
}
