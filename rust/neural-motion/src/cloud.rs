use std::f64::consts::PI as F64_PI;

const F32_PI: f32 = f32::from_bits(0x4049_0fda);

use crate::Size;
use crate::math::{
    add2, add3, cross3, dist2, dist3, div2, div3, dot3, len2, len3, norm3, scale2, scale3, smoothstep, sub2, sub3, swift_max_f32,
    swift_max_f64, swift_min_f32, swift_min_f64,
};

const PARTICLE_COUNT: usize = 90;
const NEURON_COUNT: usize = 12;
const STRIKE_LIFE: f64 = 0.36;
const BOOM_LIFE: f64 = 0.7;
const MORPH_PLAYBACK_RATE: f64 = 1.08;
const WAVE_SPEED: f32 = 2.4;
const WAVE_BAND: f32 = 0.16;
const BURST_PULL: f32 = 4.4;
const BAND_LENGTH: f32 = 0.75;
const COLLAPSE: f64 = 0.32;
const FORM_DELAY: f32 = 0.16;
const REVEAL_AT: f32 = 0.9;
const REVEAL_DURATION: f32 = 0.35;
const HOMING_PER_PARTICLE: usize = 4;
const FREE_MOTES: usize = 440;
const STRAND_COUNT: usize = 150;
const STRAND_TRAIL: usize = 13;
const WELL: f32 = 1.5e8;
const CAPTURE: f32 = 46.0;
const BOLT_LIMIT: usize = 18;

const NEURONS: [usize; NEURON_COUNT] = [3, 10, 18, 25, 33, 40, 48, 55, 63, 70, 78, 85];

const IS_NEURON: [bool; PARTICLE_COUNT] = {
    let mut flags = [false; PARTICLE_COUNT];
    let mut i = 0;
    while i < NEURON_COUNT {
        flags[NEURONS[i]] = true;
        i += 1;
    }
    flags
};

#[derive(Clone, Debug, Default, PartialEq)]
pub struct ChatNeuralFrame {
    pub particles: Vec<[f32; 4]>,
    pub segments: Vec<[f32; 4]>,
    pub segment_info: Vec<[f32; 4]>,
    pub rings: Vec<[f32; 4]>,
    pub ring_info: Vec<[f32; 4]>,
    pub core: [f32; 4],
    pub disk: [f32; 4],
    pub mark: [f32; 4],
    pub flare: [f32; 4],
    pub glints: Vec<[f32; 4]>,
    pub glint_info: Vec<[f32; 4]>,
    pub sprites: Vec<[f32; 4]>,
    pub bound: f32,
}

impl ChatNeuralFrame {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn clear(&mut self) {
        self.particles.clear();
        self.segments.clear();
        self.segment_info.clear();
        self.rings.clear();
        self.ring_info.clear();
        self.core = [0.0; 4];
        self.disk = [0.0; 4];
        self.mark = [0.0; 4];
        self.flare = [0.0; 4];
        self.glints.clear();
        self.glint_info.clear();
        self.sprites.clear();
        self.bound = 0.0;
    }
}

#[derive(Clone, Copy)]
struct Particle {
    base: [f32; 3],
    axis: [f32; 3],
    speed: f32,
    twinkle: f32,
    size: f32,
    offset: [f32; 3],
    velocity: [f32; 3],
}

#[derive(Clone, Copy)]
struct Strike {
    from: usize,
    to: usize,
    start: f64,
    seed: u64,
    tether: Option<usize>,
    landed: bool,
}

#[derive(Clone, Copy)]
struct Grab {
    index: usize,
    origin: [f32; 2],
    click: [f32; 2],
    target: [f32; 2],
}

#[derive(Clone, Copy)]
struct Burst {
    start: f64,
    banged: bool,
    pulsed: bool,
    strands: usize,
}

#[derive(Clone, Copy)]
struct Rider {
    position: [f32; 2],
    velocity: [f32; 2],
    size: f32,
    reach: f32,
    turn: f32,
    angle: f32,
    stiffness: f32,
}

#[derive(Clone, Copy)]
struct Strand {
    start: f32,
    launch: [f32; 2],
    width: f32,
    shade: f32,
    head: f32,
    lead: bool,
    target: usize,
    position: [f32; 2],
    velocity: [f32; 2],
    trail: [[f32; 2]; STRAND_TRAIL],
    trail_head: u8,
    trail_len: u8,
    flying: bool,
    inside: f32,
}

impl Strand {
    #[inline(always)]
    fn push_trail(&mut self, point: [f32; 2]) {
        if (self.trail_len as usize) < STRAND_TRAIL {
            let slot = (self.trail_head as usize + self.trail_len as usize) % STRAND_TRAIL;
            self.trail[slot] = point;
            self.trail_len += 1;
        } else {
            let slot = self.trail_head as usize;
            self.trail[slot] = point;
            self.trail_head = ((slot + 1) % STRAND_TRAIL) as u8;
        }
    }

    #[inline(always)]
    fn trail_at(&self, index: usize) -> [f32; 2] {
        self.trail[(self.trail_head as usize + index) % STRAND_TRAIL]
    }
}

#[derive(Clone, Copy)]
struct Mote {
    position: [f32; 2],
    velocity: [f32; 2],
    age: f32,
    life: f32,
    size: f32,
    shade: f32,
    target: Option<usize>,
    delay: f32,
}

#[derive(Clone, Copy)]
struct Boom {
    neuron: usize,
    start: f64,
    strength: f32,
    seed: f32,
}

#[derive(Clone, Copy)]
struct Morph {
    start: f64,
    radius: f32,
    seed: u64,
}

#[derive(Clone)]
pub struct ChatNeuralCloud {
    particles: [Particle; PARTICLE_COUNT],
    links: [[usize; 5]; NEURON_COUNT],
    charge: [f32; NEURON_COUNT],
    strikes: Vec<Strike>,
    booms: Vec<Boom>,
    queued: Vec<(usize, f64)>,
    ready_scratch: Vec<(usize, f64)>,
    kick: f32,
    last_time: Option<f64>,
    next_strike: f64,
    random: u64,
    morph: Option<Morph>,
    grab: Option<Grab>,
    burst: Option<Burst>,
    tension: f32,
    hum: f32,
    strain: [f32; 3],
    source: Option<usize>,
    sparks: Vec<Mote>,
    motes: Vec<Mote>,
    emit_debt: f32,
    riders: Vec<Rider>,
    strands: Vec<Strand>,
    cursor: Option<[f32; 2]>,
    torn: Vec<usize>,
    warp: f64,
    bursts: usize,
    tears: usize,
    landings: usize,
    pub quiet: bool,
    pub side: Option<f32>,
    pub reach: Option<f32>,
    pub anchor: Option<[f32; 2]>,
}

impl ChatNeuralCloud {
    pub const MORPH_DURATION: f64 = 3.25 / MORPH_PLAYBACK_RATE;

    pub fn new(seed: u64) -> Self {
        let mut state = seed | 1;
        let mut value = || -> f32 {
            state = Self::hash(state);
            Self::unit(state)
        };
        let golden = F32_PI * (3.0 - 5.0_f32.sqrt());
        let particles = std::array::from_fn(|index| {
            let y = 1.0 - (index as f32 + 0.5) / (PARTICLE_COUNT as f32) * 2.0;
            let ring = swift_max_f32(0.0, 1.0 - y * y).sqrt();
            let angle = golden * index as f32;
            let is_neuron = IS_NEURON[index];
            let depth = if is_neuron { 0.45 + value() * 0.35 } else { value().powf(0.45) * 0.95 + 0.05 };
            let ax = value() - 0.5;
            let ay = 1.6 + value();
            let az = value() - 0.5;
            let axis = norm3([ax, ay, az]);
            let speed = (0.35 + value() * 0.75) * if is_neuron { 0.55 } else { 1.0 };
            let twinkle = value() * F32_PI * 2.0;
            let size = 0.65 + value() * 0.7;
            let (s, c) = angle.sin_cos();
            Particle { base: scale3([c * ring, y, s * ring], depth), axis, speed, twinkle, size, offset: [0.0; 3], velocity: [0.0; 3] }
        });
        let rest: [[f32; 3]; NEURON_COUNT] = std::array::from_fn(|i| particles[NEURONS[i]].base);
        let links: [[usize; 5]; NEURON_COUNT] = std::array::from_fn(|index| {
            let mut others = [0usize; NEURON_COUNT - 1];
            let mut k = 0;
            for j in 0..NEURON_COUNT {
                if j != index {
                    others[k] = j;
                    k += 1;
                }
            }
            others.sort_by(|&a, &b| {
                let da = dist3(rest[a], rest[index]);
                let db = dist3(rest[b], rest[index]);
                da.total_cmp(&db)
            });
            [others[0], others[1], others[2], others[3], others[4]]
        });
        Self {
            particles,
            links,
            charge: [0.0; NEURON_COUNT],
            strikes: Vec::new(),
            booms: Vec::new(),
            queued: Vec::new(),
            ready_scratch: Vec::new(),
            kick: 0.0,
            last_time: None,
            next_strike: 0.25,
            random: state,
            morph: None,
            grab: None,
            burst: None,
            tension: 0.0,
            hum: 0.0,
            strain: [1.0, 0.0, 0.0],
            source: None,
            sparks: Vec::new(),
            motes: Vec::new(),
            emit_debt: 0.0,
            riders: Vec::new(),
            strands: Vec::new(),
            cursor: None,
            torn: Vec::new(),
            warp: 0.0,
            bursts: 0,
            tears: 0,
            landings: 0,
            quiet: false,
            side: None,
            reach: None,
            anchor: None,
        }
    }

    pub fn bursts(&self) -> usize {
        self.bursts
    }

    pub fn tears(&self) -> usize {
        self.tears
    }

    pub fn landings(&self) -> usize {
        self.landings
    }

    pub fn engaged(&self) -> bool {
        self.grab.is_some() || self.burst.is_some() || self.tension > 0.03 || !self.sparks.is_empty() || !self.riders.is_empty()
    }

    pub fn resting(&self) -> bool {
        self.strikes.is_empty()
            && self.booms.is_empty()
            && self.queued.is_empty()
            && self.kick < 0.02
            && self.morph.is_none()
            && !self.engaged()
    }

    #[inline(always)]
    fn hash(value: u64) -> u64 {
        let mut x = value.wrapping_add(0x9E37_79B9_7F4A_7C15);
        x = (x ^ (x >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        x = (x ^ (x >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        x ^ (x >> 31)
    }

    #[inline(always)]
    fn unit(value: u64) -> f32 {
        (value >> 40) as f32 / (1u32 << 24) as f32
    }

    #[inline(always)]
    fn next_value(&mut self) -> f32 {
        self.random = Self::hash(self.random);
        Self::unit(self.random)
    }

    #[inline(always)]
    fn heart(&self, size: Size) -> [f32; 2] {
        self.anchor.unwrap_or([size.width as f32 / 2.0, size.height as f32 / 2.0])
    }

    #[inline(always)]
    fn span(&self, size: Size) -> f32 {
        self.side.unwrap_or_else(|| swift_min_f64(size.width, size.height) as f32)
    }

    #[inline(always)]
    fn effect(&self, size: Size) -> f32 {
        self.reach.unwrap_or_else(|| self.span(size))
    }

    fn strike(&mut self, from: usize, time: f64) {
        let options = self.links[from];
        let pick = ((self.next_value() * options.len() as f32) as usize).min(options.len() - 1);
        let to = options[pick];
        self.random = Self::hash(self.random);
        self.strikes.push(Strike { from, to, start: time, seed: self.random, tether: None, landed: false });
        self.charge[from] = swift_max_f32(self.charge[from], 0.5);
    }

    fn boom(&mut self, neuron: usize, time: f64) {
        let strength = 0.75 + self.next_value() * 0.5;
        let seed = self.next_value();
        self.booms.push(Boom { neuron, start: time, strength, seed });
        self.charge[neuron] = 1.0;
        self.kick = swift_min_f32(1.0, self.kick + 0.6 * strength);
        if self.queued.len() < 3 && self.next_value() < 0.62 {
            let at = time + 0.05 + f64::from(self.next_value()) * 0.17;
            self.queued.push((neuron, at));
        }
    }

    pub fn excite(&mut self, time: f64) {
        if self.morph.is_some() {
            return;
        }
        for _ in 0..3 {
            let idx = ((self.next_value() * NEURON_COUNT as f32) as usize) % NEURON_COUNT;
            self.boom(idx, time);
        }
        self.kick = 1.0;
    }

    pub fn begin_morph(&mut self, time: f64, radius: f32) {
        if self.morph.is_some() {
            return;
        }
        self.random = Self::hash(self.random);
        self.morph = Some(Morph { start: time, radius, seed: self.random });
        self.queued.clear();
    }

    fn neuron_near(&self, index: usize) -> usize {
        let spot = self.particles[index].base;
        let mut best = 0;
        let mut best_d = dist3(self.particles[NEURONS[0]].base, spot);
        for slot in 1..NEURON_COUNT {
            let d = dist3(self.particles[NEURONS[slot]].base, spot);
            if d < best_d {
                best_d = d;
                best = slot;
            }
        }
        best
    }

    fn pull(&self, held: Grab, size: Size) -> f32 {
        dist2(held.target, held.click) / swift_max_f32(1.0, self.effect(size) * 0.36 * BURST_PULL)
    }

    pub fn grab(&mut self, point: [f32; 2], time: f64, size: Size) -> bool {
        if self.morph.is_some() || self.burst.is_some() || !(size.width > 0.0 && size.height > 0.0) {
            return false;
        }
        let spots = self.places(time);
        let proj_radius = self.span(size) * 0.36 * self.pulse(time);
        let center = self.heart(size);
        let mut best: Option<(usize, [f32; 2], f32)> = None;
        for index in 0..PARTICLE_COUNT {
            let seen = Self::project_with_params(spots[index], proj_radius, center).0;
            let distance = dist2(seen, point);
            let limit = best.map_or(f32::MAX, |b| b.2);
            if distance < limit {
                best = Some((index, seen, distance));
            }
        }
        let Some((best_index, best_point, best_distance)) = best else {
            return false;
        };
        if !(best_distance < self.span(size) * 0.6) {
            return false;
        }
        let click = sub2(point, center);
        self.grab = Some(Grab { index: best_index, origin: sub2(best_point, center), click, target: click });
        self.cursor = Some(click);
        self.source = Some(best_index);
        let nearest = self.neuron_near(best_index);
        let seed = self.next_value();
        self.booms.push(Boom { neuron: nearest, start: time, strength: 0.42, seed });
        self.charge[nearest] = 1.0;
        self.kick = swift_max_f32(self.kick, 0.5);
        true
    }

    pub fn drag(&mut self, point: [f32; 2], size: Size) -> Option<f32> {
        let spot = sub2(point, self.heart(size));
        if self.grab.is_some() || self.burst.is_some() {
            self.cursor = Some(spot);
        }
        let mut held = self.grab?;
        held.target = spot;
        self.grab = Some(held);
        Some(self.pull(held, size))
    }

    pub fn calm(&mut self) {
        self.grab = None;
        self.burst = None;
        self.source = None;
        self.cursor = None;
        self.tension = 0.0;
        self.emit_debt = 0.0;
        self.sparks.clear();
        self.motes.clear();
        self.riders.clear();
        self.strands.clear();
        self.torn.clear();
        for p in &mut self.particles {
            p.offset = [0.0; 3];
            p.velocity = [0.0; 3];
        }
    }

    pub fn release(&mut self, time: f64) {
        let Some(held) = self.grab else {
            return;
        };
        self.grab = None;
        self.cursor = None;
        if self.burst.is_some() || !(self.tension > 0.1) {
            return;
        }
        let nearest = self.neuron_near(held.index);
        let seed = self.next_value();
        self.booms.push(Boom { neuron: nearest, start: time, strength: 0.5 + self.tension * 0.7, seed });
        self.charge[nearest] = 1.0;
        self.kick = swift_max_f32(self.kick, self.tension);
    }

    fn collapse(&mut self, time: f64) {
        self.burst = Some(Burst { start: time, banged: false, pulsed: false, strands: 0 });
        self.grab = None;
        self.queued.clear();
        self.charge.fill(1.0);
        self.kick = 1.0;
    }

    fn tear(&mut self, held: Grab, time: f64, size: Size) {
        self.tears += 1;
        let scale = self.effect(size) / 116.0;
        let unit = (self.span(size) / 20.0).sqrt();
        let center = self.heart(size);
        let spots = self.places(time);
        let home = self.rest(held.index, time);
        let mut near: Vec<(usize, f32)> = Vec::new();
        for index in 0..PARTICLE_COUNT {
            if index == held.index {
                continue;
            }
            let gap = dist3(self.rest(index, time), home);
            if gap < 0.62 {
                near.push((index, gap));
            }
        }
        near.sort_by(|a, b| a.1.total_cmp(&b.1));
        self.torn.clear();
        self.torn.push(held.index);
        for &(index, _) in near.iter().take(6) {
            self.torn.push(index);
        }
        let knot = sub2(self.project(spots[held.index], size, time).0, center);
        let root = sub2(self.project(home, size, time).0, center);
        let way = sub2(knot, root);
        let length = len2(way);
        let heading = if length > 1.0 { div2(way, length) } else { [1.0, 0.0] };
        let torn_len = self.torn.len();
        for order in 0..torn_len {
            let index = self.torn[order];
            let lead = order == 0;
            let from = sub2(self.project(spots[index], size, time).0, center);
            let push_speed = if lead { 520.0 } else { 260.0 + self.next_value() * 260.0 } * scale;
            let push = scale2(heading, push_speed);
            let rider_size = if lead { 1.15 * unit } else { (0.34 + self.next_value() * 0.3) * unit };
            let reach = if lead { 0.0 } else { 0.3 + self.next_value() * 0.7 };
            let sign: f32 = if self.next_value() < 0.5 { -1.0 } else { 1.0 };
            let turn = sign * (2.0 + self.next_value() * 3.0);
            let angle = self.next_value() * 2.0 * F32_PI;
            let stiffness = if lead { 230.0 } else { 110.0 + self.next_value() * 90.0 };
            self.riders.push(Rider { position: from, velocity: push, size: rider_size, reach, turn, angle, stiffness });
        }
        if length > 1.0 {
            let normal = [-heading[1], heading[0]];
            for _ in 0..36 {
                let along = self.next_value();
                let side: f32 = if self.next_value() < 0.5 { -1.0 } else { 1.0 };
                let lean = (self.next_value() - 0.5) * 1.5;
                let speed = (40.0 + self.next_value().powf(1.5) * 250.0) * scale;
                let life = 0.2 + self.next_value() * 0.36;
                let mote_size = (0.4 + self.next_value() * 0.75) * scale;
                let shade = if self.next_value() < 0.34 { 0.55 } else { 1.0 };
                let vel = scale2(add2(scale2(normal, side), scale2(heading, lean)), speed);
                self.sparks.push(Mote {
                    position: add2(root, scale2(way, along)),
                    velocity: vel,
                    age: 0.0,
                    life,
                    size: mote_size,
                    shade,
                    target: None,
                    delay: 0.0,
                });
            }
        }
        self.strikes.retain(|s| s.tether.is_none());
        let nearest = self.neuron_near(held.index);
        let seed = self.next_value();
        self.booms.push(Boom { neuron: nearest, start: time, strength: 1.1, seed });
        self.collapse(time);
    }

    #[inline(always)]
    fn since(burst: Burst, time: f64) -> f32 {
        (time - burst.start - COLLAPSE) as f32
    }

    #[inline(always)]
    fn squeeze(&self, time: f64) -> f32 {
        let Some(burst) = self.burst else {
            return 0.0;
        };
        if burst.banged {
            return 0.0;
        }
        let part = swift_min_f32(1.0, swift_max_f32(0.0, 1.0 + Self::since(burst, time) / COLLAPSE as f32));
        part * part * part
    }

    fn bang(&mut self, time: f64, size: Size, spot: Option<[f32; 2]>) {
        self.bursts += 1;
        self.strands.clear();
        let pieces = std::mem::take(&mut self.torn);
        self.strikes.clear();
        self.booms.clear();
        self.queued.clear();
        self.tension = 0.0;
        self.emit_debt = 0.0;
        self.kick = 1.0;
        for p in &mut self.particles {
            p.offset = [0.0; 3];
            p.velocity = [0.0; 3];
        }
        self.motes.clear();
        if !(size.width > 0.0 && size.height > 0.0) {
            self.riders.clear();
            return;
        }
        let scale = self.effect(size) / 116.0;
        let homes = self.projected_homes(time, size);
        let homing = PARTICLE_COUNT * HOMING_PER_PARTICLE;
        self.motes.reserve(homing + FREE_MOTES);
        for index in 0..(homing + FREE_MOTES) {
            let angle = self.next_value() * 2.0 * F32_PI;
            let target = if index < homing { Some(index % PARTICLE_COUNT) } else { None };
            let speed =
                if target.is_none() { 90.0 + self.next_value().powf(1.6) * 1150.0 } else { 105.0 + self.next_value().powf(1.6) * 825.0 }
                    * 0.7
                    * scale;
            let mote_size = if target.is_none() { 0.5 + self.next_value() * 1.1 } else { 0.55 + self.next_value() * 0.45 } * scale;
            let home_len = target.map_or(0.0, |t| len2(homes[t]));
            let delay = FORM_DELAY + home_len / (1100.0 * scale) + self.next_value() * 0.05;
            let life = 0.5 + self.next_value() * 0.75;
            let shade = if self.next_value() < 0.34 { 0.55 } else { 1.0 };
            let (s, c) = angle.sin_cos();
            self.motes.push(Mote {
                position: [0.0, 0.0],
                velocity: scale2([c, s], speed),
                age: 0.0,
                life,
                size: mote_size,
                shade,
                target,
                delay,
            });
        }
        let Some(spot) = spot else {
            self.riders.clear();
            return;
        };
        let reach = len2(spot);
        let out = if reach > 1.0 { div2(spot, reach) } else { [1.0, 0.0] };
        let hand: f32 = if self.next_value() < 0.5 { -1.0 } else { 1.0 };
        let around = scale2([-out[1], out[0]], hand);
        let capture = CAPTURE * scale;
        let orbit = (2.0 * WELL * scale * scale * scale * capture * 0.55).sqrt() / swift_max_f32(reach, capture);
        self.strands.reserve(STRAND_COUNT + pieces.len());
        for _ in 0..STRAND_COUNT {
            let angle = self.next_value() * 2.0 * F32_PI;
            let speed = orbit * 0.75 * (0.15 + 0.85 * self.next_value().powf(1.3));
            let target = ((self.next_value() * homing as f32) as usize) % homing;
            let start = 0.02 + 0.14 * self.next_value().powf(1.3);
            let width = (0.3 + self.next_value() * 0.38) * scale;
            let shade = if self.next_value() < 0.3 { 0.55 } else { 1.0 };
            let (s, c) = angle.sin_cos();
            let launch = add2(scale2([c, s], speed), scale2(around, orbit * 0.22));
            self.strands.push(Strand {
                start,
                launch,
                width,
                shade,
                head: 0.0,
                lead: false,
                target,
                position: [0.0, 0.0],
                velocity: [0.0, 0.0],
                trail: [[0.0, 0.0]; STRAND_TRAIL],
                trail_head: 0,
                trail_len: 0,
                flying: false,
                inside: 0.0,
            });
        }
        for (order, &index) in pieces.iter().enumerate().rev() {
            if order >= self.riders.len() {
                continue;
            }
            let lead = order == 0;
            let angle = self.next_value() * 2.0 * F32_PI;
            let launch = if lead {
                add2(scale2(out, orbit * 0.5), scale2(around, orbit * 0.4))
            } else {
                let (s, c) = angle.sin_cos();
                add2(scale2([c, s], orbit * (0.4 + self.next_value() * 0.3)), scale2(around, orbit * 0.22))
            };
            let start = if lead { 0.16 } else { 0.04 + 0.1 * self.next_value() };
            let rider_size = self.riders[order].size;
            let width = swift_min_f32(1.1 * scale, rider_size * 0.62);
            self.strands.push(Strand {
                start,
                launch,
                width,
                shade: 1.0,
                head: rider_size,
                lead,
                target: index,
                position: [0.0, 0.0],
                velocity: [0.0, 0.0],
                trail: [[0.0, 0.0]; STRAND_TRAIL],
                trail_head: 0,
                trail_len: 0,
                flying: false,
                inside: 0.0,
            });
        }
    }

    fn advance_burst(&mut self, time: f64, size: Size) {
        let Some(mut current) = self.burst else {
            return;
        };
        let age = Self::since(current, time);
        if !current.banged && age >= 0.0 {
            current.banged = true;
            let spot = self.cursor;
            self.bang(time, size, spot);
            current.strands = self.strands.len();
        }
        if current.banged && !current.pulsed && age >= REVEAL_AT {
            current.pulsed = true;
            let idx = ((self.next_value() * NEURON_COUNT as f32) as usize) % NEURON_COUNT;
            self.boom(idx, time);
        }
        if age > REVEAL_AT + REVEAL_DURATION + 0.05 && self.strands.is_empty() && !self.motes.iter().any(|m| m.target.is_none()) {
            self.burst = None;
            self.cursor = None;
            self.motes.clear();
            self.riders.clear();
            self.next_strike = time + 0.4;
        } else {
            self.burst = Some(current);
        }
    }

    fn emit(&mut self, delta: f32, level: f32, time: f64, size: Size) {
        if !(level > 0.01 && size.width > 0.0 && size.height > 0.0 && self.sparks.len() < 900) {
            self.emit_debt = 0.0;
            return;
        }
        let scale = self.effect(size) / 116.0;
        let center = self.heart(size);
        let shrink = 1.0 - 0.82 * swift_max_f32(0.0, level - 1.0);
        let wild = swift_min_f32(1.0, level);
        self.emit_debt +=
            (16.0 * swift_min_f32(1.0, level * 5.0) + 420.0 * wild.powf(2.2) + 900.0 * swift_max_f32(0.0, level - 1.0)) * delta;
        if !self.emit_debt.is_finite() {
            self.emit_debt = 0.0;
            return;
        }
        while self.emit_debt >= 1.0 {
            self.emit_debt -= 1.0;
            let index = ((self.next_value() * PARTICLE_COUNT as f32) as usize) % PARTICLE_COUNT;
            let from = scale2(sub2(self.project(self.position(index, time), size, time).0, center), shrink);
            let length = len2(from);
            let turn = (self.next_value() - 0.5) * 2.4;
            let out = if length > 0.5 { div2(from, length) } else { [1.0, 0.0] };
            let (st, ct) = turn.sin_cos();
            let heading = [out[0] * ct - out[1] * st, out[0] * st + out[1] * ct];
            let speed = (30.0 + self.next_value().powf(1.5) * 190.0) * (0.7 + wild * 0.9) * scale;
            let life = 0.22 + self.next_value() * 0.45;
            let mote_size = (0.4 + self.next_value() * 0.75) * scale;
            let shade = if self.next_value() < 0.34 { 0.55 } else { 1.0 };
            self.sparks.push(Mote {
                position: from,
                velocity: scale2(heading, speed),
                age: 0.0,
                life,
                size: mote_size,
                shade,
                target: None,
                delay: 0.0,
            });
        }
    }

    fn step_motes(&mut self, delta: f32, time: f64, size: Size) {
        let fade = (-2.6 * delta).exp();
        let mut index = 0;
        while index < self.sparks.len() {
            self.sparks[index].age += delta;
            if self.sparks[index].age > self.sparks[index].life {
                self.sparks.swap_remove(index);
                continue;
            }
            self.sparks[index].velocity = scale2(self.sparks[index].velocity, fade);
            self.sparks[index].position = add2(self.sparks[index].position, scale2(self.sparks[index].velocity, delta));
            index += 1;
        }
        let Some(burst) = self.burst else {
            return;
        };
        if !burst.banged || self.motes.is_empty() {
            return;
        }
        if !(size.width > 0.0 && size.height > 0.0) {
            self.motes.retain(|m| m.target.is_some());
            return;
        }
        let age = Self::since(burst, time);
        let scale = self.effect(size) / 116.0;
        let homes = self.projected_homes(time, size);
        index = 0;
        while index < self.motes.len() {
            let mut mote = self.motes[index];
            let speed = len2(mote.velocity);
            mote.velocity = scale2(mote.velocity, (-(2.4 + speed * 0.011 / scale) * delta).exp());
            if let Some(target) = mote.target
                && age > mote.delay
            {
                let part = swift_min_f32(1.0, (age - mote.delay) / 0.5);
                let grip = part * part * (3.0 - 2.0 * part);
                let goal_v = scale2(sub2(homes[target], mote.position), 13.0 * grip);
                let dv = scale2(sub2(goal_v, mote.velocity), 1.0 - (-delta * 20.0 * grip).exp());
                mote.velocity = add2(mote.velocity, dv);
            }
            mote.position = add2(mote.position, scale2(mote.velocity, delta));
            if mote.target.is_none() && age > mote.life {
                self.motes.swap_remove(index);
                continue;
            }
            self.motes[index] = mote;
            index += 1;
        }
    }

    fn pending(&self) -> f32 {
        let Some(burst) = self.burst else {
            return 1.0;
        };
        if !burst.banged || burst.strands == 0 {
            return 1.0;
        }
        self.strands.iter().filter(|s| !s.flying).count() as f32 / burst.strands as f32
    }

    fn step_riders(&mut self, delta: f32, time: f64, size: Size) {
        if self.riders.is_empty() {
            return;
        }
        let Some(hand) = self.cursor else {
            self.riders.clear();
            return;
        };
        if !(size.width > 0.0 && size.height > 0.0) {
            self.riders.clear();
            return;
        }
        let ease = self.squeeze(time);
        let ring = 8.0 * self.effect(size) / 116.0 * (1.0 - 0.6 * ease) * (0.45 + 0.55 * self.pending());
        let substeps = ((delta / 0.012).ceil() as isize).max(1) as usize;
        let dt = delta / substeps as f32;
        for rider in &mut self.riders {
            rider.angle += rider.turn * (1.0 + 2.0 * ease) * delta;
            let (sa, ca) = rider.angle.sin_cos();
            let slot = add2(hand, scale2([ca, sa], ring * rider.reach));
            let stiffness = rider.stiffness * (1.0 + 3.0 * ease);
            let damping = stiffness.sqrt() * 1.3;
            for _ in 0..substeps {
                let acc = sub2(scale2(sub2(slot, rider.position), stiffness), scale2(rider.velocity, damping));
                rider.velocity = add2(rider.velocity, scale2(acc, dt));
                rider.position = add2(rider.position, scale2(rider.velocity, dt));
            }
        }
    }

    fn step_strands(&mut self, delta: f32, time: f64, size: Size) {
        let Some(burst) = self.burst else {
            return;
        };
        if !burst.banged || self.strands.is_empty() {
            return;
        }
        if !(size.width > 0.0 && size.height > 0.0) {
            self.strands.clear();
            self.riders.clear();
            return;
        }
        let age = Self::since(burst, time);
        let scale = self.effect(size) / 116.0;
        let homes = self.projected_homes(time, size);
        let well = WELL * scale * scale * scale;
        let soft = 18.0 * scale;
        let capture = CAPTURE * scale;
        let substeps = ((delta / 0.0045).ceil() as isize).max(1) as usize;
        let dt = delta / substeps as f32;
        let mut index = 0;
        while index < self.strands.len() {
            let mut strand = self.strands[index];
            if !strand.flying {
                if !(age >= strand.start) {
                    index += 1;
                    continue;
                }
                strand.flying = true;
                strand.position = self.cursor.unwrap_or([0.0, 0.0]);
                strand.velocity = strand.launch;
                strand.trail[0] = strand.position;
                strand.trail_head = 0;
                strand.trail_len = 1;
                if strand.head > 0.0 && !self.riders.is_empty() {
                    self.riders.pop();
                }
            }
            let mote = self.motes.get(strand.target).copied();
            let anchor = mote.map_or([0.0, 0.0], |m| m.position);
            let drift = mote.map_or([0.0, 0.0], |m| m.velocity);
            let particle = mote.and_then(|m| m.target).unwrap_or(strand.target % PARTICLE_COUNT);
            for _ in 0..substeps {
                let offset = sub2(strand.position, anchor);
                let distance = len2(offset);
                let depth = swift_max_f32(0.0, 1.0 - distance / capture);
                if depth > 0.0 || strand.inside > 0.0 || age > 0.85 {
                    strand.inside += dt;
                }
                let grip = smoothstep(0.05, 0.18, strand.inside);
                let dist_sq = distance * distance + soft * soft;
                let pull_factor = (well / dist_sq.powf(1.5)) * (1.0 - grip) * dt;
                strand.velocity = sub2(strand.velocity, scale2(offset, pull_factor));
                let drag_factor = swift_min_f32(1.0, dt * (0.6 + 20.0 * depth));
                let rel_vel = sub2(strand.velocity, drift);
                strand.velocity = sub2(strand.velocity, scale2(rel_vel, drag_factor));
                if grip > 0.0 {
                    let to_anchor = sub2(anchor, strand.position);
                    let target_vel = add2(scale2(to_anchor, 18.0 * grip), drift);
                    let blend = swift_min_f32(1.0, dt * 24.0 * grip);
                    strand.velocity = add2(strand.velocity, scale2(sub2(target_vel, strand.velocity), blend));
                }
                strand.position = add2(strand.position, scale2(strand.velocity, dt));
                strand.push_trail(strand.position);
            }
            if age > 1.1 || age - strand.start > 1.6 || (strand.inside > 0.18 && dist2(anchor, homes[particle]) < 4.0 * scale) {
                self.bolt(particle, time);
                if strand.lead {
                    let nearest = self.neuron_near(particle);
                    let seed = self.next_value();
                    self.booms.push(Boom { neuron: nearest, start: time, strength: 0.75, seed });
                    self.charge[nearest] = 1.0;
                    self.kick = swift_max_f32(self.kick, 0.6);
                    self.landings += 1;
                }
                self.strands.swap_remove(index);
                continue;
            }
            self.strands[index] = strand;
            index += 1;
        }
    }

    fn bolt(&mut self, particle: usize, time: f64) {
        if self.strikes.len() >= BOLT_LIMIT {
            return;
        }
        let from = ((self.next_value() * NEURON_COUNT as f32) as usize) % NEURON_COUNT;
        self.random = Self::hash(self.random);
        self.strikes.push(Strike { from, to: from, start: time, seed: self.random, tether: Some(particle), landed: false });
        self.charge[from] = 1.0;
        self.kick = swift_max_f32(self.kick, 0.35);
    }

    pub fn step(&mut self, time: f64, size: Size) {
        let delta = self.last_time.map_or(0.0, |prev| swift_min_f64(0.05, swift_max_f64(0.0, time - prev)));
        self.last_time = Some(time);
        self.warp += delta * f64::from(3.2 * self.tension * self.tension);
        self.advance_burst(time, size);
        let collapsing = self.burst.is_some_and(|b| !b.banged);
        let substeps = ((delta / 0.008).ceil() as isize).max(1) as usize;
        let dt = delta as f32 / substeps as f32;
        let mut pull: f32 = 0.0;
        let held = if size.width > 0.0 && size.height > 0.0 { self.grab } else { None };
        let mut has_follow = false;
        let mut follow = [0.0_f32; PARTICLE_COUNT];
        let mut goal = [0.0_f32; 2];
        if let Some(held) = held {
            let home = self.rest(held.index, time);
            has_follow = true;
            for (index, slot) in follow.iter_mut().enumerate() {
                let gap = dist3(self.rest(index, time), home);
                *slot = if index == held.index { 0.0 } else { (-gap * gap / 0.3).exp() * 0.6 };
            }
            let soft = self.span(size) * 0.36 * BAND_LENGTH;
            let travel = sub2(held.target, held.click);
            let length = len2(travel);
            goal = add2(self.heart(size), held.origin);
            if length > 0.01 {
                goal = add2(goal, scale2(travel, soft * (1.0 + length / soft).ln() / length));
                let heading = div3([travel[0], -travel[1], 0.0], length);
                let turned = add3(self.strain, scale3(sub3(heading, self.strain), 1.0 - (-(delta as f32) * 12.0).exp()));
                let norm = len3(turned);
                self.strain = if norm > 0.05 { div3(turned, norm) } else { heading };
            }
            pull = self.pull(held, size);
        }
        let damping = 9.0 - 4.5 * self.tension;
        let held_index = held.map(|h| h.index);
        for _ in 0..substeps {
            let mut lead = [0.0_f32; 3];
            if let Some(held) = held {
                let index = held.index;
                let point = self.position(index, time);
                let scale = self.span(size) * 0.36 * self.pulse(time) / Self::depth(point[2]);
                let seen = self.project(point, size, time).0;
                let error = [(goal[0] - seen[0]) / scale, (seen[1] - goal[1]) / scale, 0.0];
                let vel = self.particles[index].velocity;
                let acc = sub3(scale3(error, 280.0), scale3(vel, 15.0));
                self.particles[index].velocity = add3(vel, scale3(acc, dt));
                self.particles[index].offset = add3(self.particles[index].offset, scale3(self.particles[index].velocity, dt));
                lead = self.particles[index].offset;
            }
            for index in 0..PARTICLE_COUNT {
                if Some(index) == held_index {
                    continue;
                }
                let home = if has_follow { scale3(lead, follow[index]) } else { [0.0; 3] };
                let p = &mut self.particles[index];
                let acc = sub3(scale3(sub3(home, p.offset), 90.0), scale3(p.velocity, damping));
                p.velocity = add3(p.velocity, scale3(acc, dt));
                p.offset = add3(p.offset, scale3(p.velocity, dt));
            }
        }
        let aim: f32 = if self.burst.is_some() { if collapsing { 1.0 } else { 0.0 } } else { swift_min_f32(1.0, pull) };
        let rate = if aim > self.tension { 12.0 } else { 3.2 };
        self.tension += (aim - self.tension) * (1.0 - (-(delta as f32) * rate).exp());
        self.hum += delta as f32 * 2.0 * F32_PI * (5.5 + 8.5 * self.tension);
        if self.hum > 20.0 * F32_PI {
            self.hum -= 20.0 * F32_PI;
        }
        if self.tension > 0.6 && delta > 0.0 {
            let wild = (self.tension - 0.6) / 0.4;
            let shake = wild * wild * 22.0 * delta as f32;
            let grab_idx = self.grab.map(|g| g.index);
            for index in 0..PARTICLE_COUNT {
                if Some(index) == grab_idx {
                    continue;
                }
                let rx = self.next_value() - 0.5;
                let ry = self.next_value() - 0.5;
                let rz = self.next_value() - 0.5;
                self.particles[index].velocity = add3(self.particles[index].velocity, scale3([rx, ry, rz], 2.0 * shake));
            }
        }
        self.kick = swift_max_f32(self.kick, self.tension * 0.85);
        if self.tension > 0.05 && self.burst.is_none() {
            self.next_strike = swift_min_f64(self.next_strike, time + 0.06 + f64::from(1.0 - self.tension.powf(0.6)) * 0.9);
        }
        if let Some(held) = held
            && self.burst.is_none()
            && pull >= 1.0
        {
            self.tear(held, time, size);
        }
        let emit_level = match self.burst {
            Some(b) => {
                if b.banged {
                    0.0
                } else {
                    1.0 + self.squeeze(time)
                }
            }
            None => self.tension,
        };
        self.emit(delta as f32, emit_level, time, size);
        self.step_motes(delta as f32, time, size);
        self.step_riders(delta as f32, time, size);
        self.step_strands(delta as f32, time, size);
        for boom in &self.booms {
            let age = (time - boom.start) as f32;
            let front = age * WAVE_SPEED;
            let fade = swift_max_f32(0.0, 1.0 - age / BOOM_LIFE as f32);
            let center = self.particles[NEURONS[boom.neuron]].base;
            for p in &mut self.particles {
                let away = sub3(p.base, center);
                let distance = len3(away);
                let band = (distance - front) / WAVE_BAND;
                if !(distance > 0.001 && band.abs() < 2.5) {
                    continue;
                }
                let push = boom.strength * 30.0 * (-band * band).exp() * fade * fade * delta as f32;
                p.velocity = add3(p.velocity, scale3(away, push / distance));
            }
        }
        let decay = (-delta * 2.4).exp() as f32;
        for c in &mut self.charge {
            *c *= decay;
        }
        self.kick *= (-delta * 3.6).exp() as f32;
        let strike_len = self.strikes.len();
        for index in 0..strike_len {
            if !self.strikes[index].landed && time - self.strikes[index].start >= 0.045 {
                self.strikes[index].landed = true;
                if self.strikes[index].tether.is_none() {
                    let to = self.strikes[index].to;
                    let at = self.strikes[index].start + 0.045;
                    self.boom(to, at);
                } else {
                    let from = self.strikes[index].from;
                    self.charge[from] = 1.0;
                }
            }
        }
        self.strikes.retain(|s| !(time - s.start >= STRIKE_LIFE));
        self.booms.retain(|b| !(time - b.start >= BOOM_LIFE));
        self.ready_scratch.clear();
        let mut keep = 0;
        for i in 0..self.queued.len() {
            let item = self.queued[i];
            if item.1 <= time {
                self.ready_scratch.push(item);
            } else {
                self.queued[keep] = item;
                keep += 1;
            }
        }
        self.queued.truncate(keep);
        let ready_len = self.ready_scratch.len();
        for i in 0..ready_len {
            if self.strikes.len() < 4 && self.morph.is_none() {
                let neuron = self.ready_scratch[i].0;
                self.strike(neuron, time);
            }
        }
        if self.morph.is_none() && !self.burst.is_some_and(|b| b.banged) && time >= self.next_strike {
            let calm = if self.quiet { 1.5 + f64::from(self.next_value()) * 2.3 } else { 0.32 + f64::from(self.next_value()) * 0.5 };
            let wild = 0.03 + f64::from(self.next_value()) * 0.05;
            self.next_strike = time + calm + (wild - calm) * f64::from(self.tension.powf(0.6));
            let tension_bonus = (self.tension * 10.0) as isize;
            let limit = (if self.quiet { 1isize } else { 3 }).saturating_add(tension_bonus);
            if (self.strikes.len() as isize) < limit {
                let from = ((self.next_value() * NEURON_COUNT as f32) as usize) % NEURON_COUNT;
                if let Some(grab) = self.grab
                    && self.tension > 0.2
                    && self.next_value() < 0.3 + self.tension * 0.4
                {
                    self.random = Self::hash(self.random);
                    self.strikes.push(Strike { from, to: from, start: time, seed: self.random, tether: Some(grab.index), landed: false });
                    self.charge[from] = swift_max_f32(self.charge[from], 0.5);
                } else {
                    self.strike(from, time);
                }
            }
        }
    }

    #[inline(always)]
    fn rotate_sc(point: [f32; 3], axis: [f32; 3], s: f32, c: f32) -> [f32; 3] {
        let cr = cross3(axis, point);
        let d = dot3(axis, point);
        add3(add3(scale3(point, c), scale3(cr, s)), scale3(scale3(axis, d), 1.0 - c))
    }

    #[inline(always)]
    fn rotate(point: [f32; 3], axis: [f32; 3], angle: f32) -> [f32; 3] {
        let (s, c) = angle.sin_cos();
        Self::rotate_sc(point, axis, s, c)
    }

    #[inline(always)]
    fn pulse(&self, time: f64) -> f32 {
        1.0 + (time * F64_PI * 2.0 / 1.4).sin() as f32 * 0.06 + self.kick * 0.08
    }

    #[inline(always)]
    fn tilt_sc(time: f64) -> (f32, f32) {
        let tilt = 0.35 + (time * 0.31).sin() as f32 * 0.15;
        tilt.sin_cos()
    }

    #[inline(always)]
    fn rest_with_tilt(&self, index: usize, turn: f32, tilt_s: f32, tilt_c: f32) -> [f32; 3] {
        let particle = self.particles[index];
        let mut point = Self::rotate(particle.base, particle.axis, particle.speed * turn + particle.twinkle);
        let wobble = turn * 0.9 + particle.twinkle;
        point = add3(point, scale3([(wobble * 1.3).sin(), (wobble * 1.1).cos(), (wobble * 0.7).sin()], 0.035));
        Self::rotate_sc(point, [1.0, 0.0, 0.0], tilt_s, tilt_c)
    }

    #[inline(always)]
    fn rest(&self, index: usize, time: f64) -> [f32; 3] {
        let (tilt_s, tilt_c) = Self::tilt_sc(time);
        self.rest_with_tilt(index, (time + self.warp) as f32, tilt_s, tilt_c)
    }

    #[inline(always)]
    fn position(&self, index: usize, time: f64) -> [f32; 3] {
        add3(self.rest(index, time), self.particles[index].offset)
    }

    fn places(&self, time: f64) -> [[f32; 3]; PARTICLE_COUNT] {
        let turn = (time + self.warp) as f32;
        let (tilt_s, tilt_c) = Self::tilt_sc(time);
        if !(self.tension > 0.004) {
            return std::array::from_fn(|index| add3(self.rest_with_tilt(index, turn, tilt_s, tilt_c), self.particles[index].offset));
        }
        let amplitude = 0.012 * swift_min_f32(1.0, self.tension * 8.0) + 0.17 * self.tension.powf(1.7);
        let origin = self.source.map(|s| self.rest_with_tilt(s, turn, tilt_s, tilt_c));
        let held = self.grab.map(|g| g.index);
        std::array::from_fn(|index| {
            let home = self.rest_with_tilt(index, turn, tilt_s, tilt_c);
            let point = add3(home, self.particles[index].offset);
            if Some(index) == held {
                return add3(point, scale3([-self.strain[1], self.strain[0], 0.0], amplitude * 0.3 * (self.hum * 1.3).sin()));
            }
            let gap = origin.map_or(0.0, |o| dist3(home, o));
            let phase = self.hum - gap * 4.5 + self.particles[index].twinkle * 0.25;
            let length = len3(home);
            let radial = if length > 0.05 { div3(home, length) } else { [0.0, 1.0, 0.0] };
            let near = 0.55 + 0.45 * (-gap * gap / 0.8).exp();
            let along = scale3(self.strain, phase.sin());
            let across = scale3(cross3(self.strain, radial), 0.6 * self.tension * (phase * 1.7 + self.particles[index].twinkle).sin());
            let rad_part = scale3(radial, 0.35 * (phase + 1.3).sin());
            add3(point, scale3(add3(add3(along, across), rad_part), amplitude * near))
        })
    }

    #[inline(always)]
    fn depth(z: f32) -> f32 {
        swift_max_f32(0.35, 1.0 - z * 0.25)
    }

    #[inline(always)]
    fn project_with_params(point: [f32; 3], radius: f32, center: [f32; 2]) -> ([f32; 2], f32) {
        let perspective = 1.0 / Self::depth(point[2]);
        ([center[0] + point[0] * radius * perspective, center[1] - point[1] * radius * perspective], (point[2] + 1.0) / 2.0)
    }

    #[inline(always)]
    fn project(&self, point: [f32; 3], size: Size, time: f64) -> ([f32; 2], f32) {
        let radius = self.span(size) * 0.36 * self.pulse(time);
        let center = self.heart(size);
        Self::project_with_params(point, radius, center)
    }

    fn projected_homes(&self, time: f64, size: Size) -> [[f32; 2]; PARTICLE_COUNT] {
        let turn = (time + self.warp) as f32;
        let (tilt_s, tilt_c) = Self::tilt_sc(time);
        let radius = self.span(size) * 0.36 * self.pulse(time);
        let center = self.heart(size);
        std::array::from_fn(|i| sub2(Self::project_with_params(self.rest_with_tilt(i, turn, tilt_s, tilt_c), radius, center).0, center))
    }

    fn apply_morph(&self, morph: Morph, frame: &mut ChatNeuralFrame, time: f64, size: Size) {
        let elapsed = swift_max_f32(0.0, ((time - morph.start) * MORPH_PLAYBACK_RATE) as f32);
        let ignite = smoothstep(0.0, 0.16, elapsed);
        let expand = smoothstep(0.0, 0.28, elapsed);
        let afterglow = 1.0 - smoothstep(0.7, 3.15, elapsed);
        let flash = ignite * (1.0 - smoothstep(0.18, 0.75, elapsed));
        let reveal = smoothstep(0.0, 0.28, elapsed);
        let center = self.heart(size);
        let bounce_time = swift_max_f32(0.0, elapsed - 0.2);
        let bounce_fade = 1.0 - smoothstep(1.3, 1.65, elapsed);
        let bounce = 1.0 + 0.26 * (-bounce_time * 3.4).exp() * (bounce_time * 12.0).sin() * bounce_fade;
        let radius = morph.radius * (0.12 + 0.88 * expand) * bounce;
        let scatter = 1.0 + 0.2 * (expand * F32_PI).sin();
        let particle_fade = 1.0 - smoothstep(0.12, 0.65, elapsed);
        for item in &mut frame.particles {
            let point = add2(center, scale2(sub2([item[0], item[1]], center), scatter));
            *item = [point[0], point[1], item[2] * (1.0 + ignite * 0.8), item[3] * (1.0 + ignite * 2.2) * particle_fade];
        }
        let link_fade = 1.0 - smoothstep(0.0, 0.26, elapsed);
        for info in &mut frame.segment_info {
            info[0] *= link_fade;
        }
        for ring in &mut frame.rings {
            ring[3] *= link_fade;
        }
        for index in 0..52u64 {
            let seed = Self::hash(morph.seed.wrapping_add((index + 1).wrapping_mul(7919)));
            let phase = Self::unit(seed);
            let variation = Self::unit(Self::hash(seed));
            let angle = Self::unit(Self::hash(seed.wrapping_add(2))) * F32_PI * 2.0;
            let start = if index < 16 { phase * 0.22 } else { 0.28 + phase * 2.25 };
            let age = elapsed - start;
            let life = 0.55 + variation * 0.65;
            if !(age > 0.0 && age < life) {
                continue;
            }
            let envelope = smoothstep(0.0, 0.12, age) * (1.0 - smoothstep(life * 0.4, life, age));
            let ending = 1.0 - smoothstep(2.65, 3.2, elapsed);
            let twinkle = 0.28 + 0.72 * (0.5 + 0.5 * (age * (10.0 + variation * 7.0) + phase * 12.0).sin()).powf(2.0);
            let drift = angle + (age * 1.6 + phase * 6.0).sin() * 0.035;
            let spread = Self::unit(Self::hash(seed.wrapping_add(3)));
            let reach = morph.radius * (0.18 + (0.78 + spread * 0.34) * expand + (age * 2.2 + phase * 8.0).sin() * 0.025);
            let (sd, cd) = drift.sin_cos();
            let point = add2(center, scale2([cd, sd], reach));
            let sparkle_size = morph.radius * (0.023 + variation * 0.04);
            frame.glints.push([point[0], point[1], sparkle_size, envelope * ending * twinkle * (0.65 + phase * 0.85)]);
            frame.glint_info.push([phase * F32_PI * 2.0, variation * F32_PI * 2.0, 0.0, 0.0]);
        }
        frame.disk = [center[0], center[1], radius, smoothstep(0.0, 0.14, elapsed)];
        frame.mark = [reveal, 0.0, radius / morph.radius, 0.0];
        frame.flare = [flash, ignite * (1.0 - smoothstep(0.1, 0.28, elapsed)), afterglow * ignite, elapsed + 1.0];
        frame.core = [center[0], center[1], morph.radius * (0.5 + flash * 0.95), flash * 1.7];
    }

    fn apply_burst(&self, burst: Burst, frame: &mut ChatNeuralFrame, time: f64, size: Size) {
        let center = self.heart(size);
        let scale = self.effect(size) / 116.0;
        let calm = [self.span(size) * 0.3 * self.pulse(time), 0.05 + self.kick * 0.1 + 0.025 * (time * F64_PI * 2.0 / 1.4).sin() as f32];
        let age = Self::since(burst, time);
        if !(age >= 0.0) {
            let ease = self.squeeze(time);
            frame.core = [center[0], center[1], calm[0] * (1.0 - 0.6 * ease), calm[1] + 0.3 + 0.9 * ease];
            return;
        }
        let flash = (-age / 0.11).exp();
        let reveal = smoothstep(REVEAL_AT, REVEAL_AT + REVEAL_DURATION, age);
        let glow = (16.0 + (age / 0.3).powf(0.4) * 60.0) * 0.7 * scale;
        frame.core = [center[0], center[1], glow * (1.0 - reveal) + calm[0] * reveal, flash * 2.4 + calm[1] * reveal];
        let wave = age / 0.7;
        if wave < 1.0 {
            let fade = (1.0 - wave).powf(1.6);
            frame.rings.push([center[0], center[1], (4.0 + 150.0 * wave.powf(0.4)) * scale, 0.85 * fade]);
            frame.ring_info.push([0.0, 1.0, (0.4 + 1.5 * fade) * scale, 0.0]);
        }
        let flying_count = self.strands.iter().filter(|s| s.flying).count();
        frame.core[3] += 0.16 * flying_count as f32 / burst.strands.max(1) as f32;
    }

    #[inline(always)]
    fn shown(&self, time: f64) -> f32 {
        let Some(burst) = self.burst else {
            return 1.0;
        };
        if !burst.banged {
            return 1.0 + 1.2 * self.squeeze(time);
        }
        smoothstep(REVEAL_AT, REVEAL_AT + REVEAL_DURATION, Self::since(burst, time))
    }

    #[inline(always)]
    fn sprite(point: [f32; 2], velocity: [f32; 2], size: f32, alpha: f32, streak: f32, limit: f32, frame: &mut ChatNeuralFrame) {
        if !(alpha > 0.01) {
            return;
        }
        let speed = len2(velocity);
        let heading = if speed > 0.01 { div2(velocity, speed) } else { [1.0, 0.0] };
        frame.sprites.push([point[0], point[1], size, alpha]);
        frame.sprites.push([heading[0], heading[1], swift_min_f32(limit, 1.0 + speed / streak), 0.0]);
    }

    #[inline(always)]
    fn halo(point: [f32; 2], radius: f32, alpha: f32, frame: &mut ChatNeuralFrame) {
        if !(alpha > 0.01 && radius > 0.1) {
            return;
        }
        frame.sprites.push([point[0], point[1], radius, alpha]);
        frame.sprites.push([1.0, 0.0, 1.0, 1.0]);
    }

    #[inline(always)]
    fn line(start: [f32; 2], end: [f32; 2], width: f32, alpha: f32, frame: &mut ChatNeuralFrame) {
        let way = sub2(end, start);
        let length = len2(way);
        if !(alpha > 0.01 && width > 0.01 && length > 0.05) {
            return;
        }
        let middle = div2(add2(start, end), 2.0);
        frame.sprites.push([middle[0], middle[1], width, alpha]);
        frame.sprites.push([way[0] / length, way[1] / length, (length / 2.0 + width) / width, 2.0]);
    }

    pub fn frame(&self, time: f64, size: Size) -> ChatNeuralFrame {
        let mut frame = ChatNeuralFrame::new();
        self.fill_frame(time, size, &mut frame);
        frame
    }

    pub fn fill_frame(&self, time: f64, size: Size, frame: &mut ChatNeuralFrame) {
        frame.clear();
        let unit = (self.span(size) / 20.0).sqrt();
        let breath = 0.8 + 0.2 * ((time * F64_PI * 2.0 / 1.4).sin() + 1.0) as f32 / 2.0 + self.kick * 0.25;
        let middle = self.heart(size);
        let ease = self.squeeze(time);
        let shrink = 1.0 - 0.82 * ease;
        let seen = self.shown(time);
        let mut gone = [false; PARTICLE_COUNT];
        for &idx in &self.torn {
            if idx < PARTICLE_COUNT {
                gone[idx] = true;
            }
        }
        let places = self.places(time);
        let proj_radius = self.span(size) * 0.36 * self.pulse(time);
        let projected: [([f32; 2], f32); PARTICLE_COUNT] = std::array::from_fn(|i| {
            let (pt, d) = Self::project_with_params(places[i], proj_radius, middle);
            (add2(middle, scale2(sub2(pt, middle), shrink)), d)
        });
        let mut wave_stack = [([0.0_f32; 3], 0.0_f32, 0.0_f32); 32];
        let mut wave_heap: Vec<([f32; 3], f32, f32)> = Vec::new();
        let wave_count = self.booms.len();
        if wave_count <= wave_stack.len() {
            for (slot, boom) in self.booms.iter().enumerate() {
                let age = (time - boom.start) as f32;
                let fade = swift_max_f32(0.0, 1.0 - age / BOOM_LIFE as f32);
                wave_stack[slot] = (self.particles[NEURONS[boom.neuron]].base, age * WAVE_SPEED, boom.strength * fade.powf(1.5));
            }
        } else {
            wave_heap.reserve(wave_count);
            for boom in &self.booms {
                let age = (time - boom.start) as f32;
                let fade = swift_max_f32(0.0, 1.0 - age / BOOM_LIFE as f32);
                wave_heap.push((self.particles[NEURONS[boom.neuron]].base, age * WAVE_SPEED, boom.strength * fade.powf(1.5)));
            }
        }
        let waves = if wave_count <= wave_stack.len() { &wave_stack[..wave_count] } else { &wave_heap };
        for index in 0..PARTICLE_COUNT {
            if IS_NEURON[index] || gone[index] {
                continue;
            }
            let (pt, depth) = projected[index];
            let particle = self.particles[index];
            let twinkle = 0.7 + 0.3 * (time as f32 * 3.3 + particle.twinkle * 3.0).sin();
            let mut wave: f32 = 0.0;
            for &(w_center, w_front, w_power) in waves {
                let band = (dist3(particle.base, w_center) - w_front) / (WAVE_BAND * 0.8);
                wave += (-band * band).exp() * w_power;
            }
            wave = swift_min_f32(1.2, wave);
            let brightness = swift_min_f32(1.6, (0.2 + depth * 0.55) * twinkle * breath + wave * 1.1) * seen;
            if !(brightness > 0.004) {
                continue;
            }
            frame.particles.push([pt[0], pt[1], (0.15 + depth * 0.17) * particle.size * unit * (1.0 + wave * 0.45), brightness]);
        }
        for (slot, &index) in NEURONS.iter().enumerate() {
            if gone[index] {
                continue;
            }
            let (pt, depth) = projected[index];
            let level = self.charge[slot];
            let brightness = swift_min_f32(1.8, (0.45 + depth * 0.45) * breath + level * 1.2) * seen;
            if !(brightness > 0.004) {
                continue;
            }
            frame.particles.push([pt[0], pt[1], (0.3 + depth * 0.2 + level * 0.3) * unit, brightness]);
        }
        if let Some(grab) = self.grab
            && self.burst.is_none()
        {
            let held = projected[grab.index].0;
            let anchor = self.project(self.rest(grab.index, time), size, time).0;
            frame.particles.push([held[0], held[1], (0.6 + self.tension * 0.6) * unit, 1.0 + self.tension * 0.9]);
            let direction = sub2(held, anchor);
            let length = len2(direction);
            if length > 2.0 {
                let normal = div2([-direction[1], direction[0]], length);
                let pieces = 9;
                let mut previous = anchor;
                let info = [0.2 + self.tension * 0.5, 0.11 * unit, 0.5 * unit, 0.0];
                for index in 1..=pieces {
                    let along = index as f32 / pieces as f32;
                    let sway = (along * F32_PI).sin() * (self.hum * 2.0 + along * 5.0).sin() * self.tension * unit * 2.2;
                    let point = add2(add2(anchor, scale2(direction, along)), scale2(normal, sway));
                    frame.segments.push([previous[0], previous[1], point[0], point[1]]);
                    frame.segment_info.push(info);
                    previous = point;
                }
            }
        }
        for boom in &self.booms {
            let age = ((time - boom.start) / BOOM_LIFE) as f32;
            let center = projected[NEURONS[boom.neuron]].0;
            let front = (time - boom.start) as f32 * WAVE_SPEED * self.span(size) * 0.36 * self.pulse(time);
            frame.rings.push([center[0], center[1], swift_max_f32(0.5, front), (1.0 - age) * (1.0 - age) * 0.38 * boom.strength]);
            frame.ring_info.push([boom.seed, 0.0, 0.0, 0.0]);
            if age < 0.22 {
                frame.particles.push([center[0], center[1], (0.45 + age * 2.2) * unit, (0.22 - age) * 5.0]);
            }
        }
        for strike in &self.strikes {
            let age = time - strike.start;
            let flicker: f32 = if (age * 40.0) as i64 % 3 == 1 { 0.4 } else { 1.0 };
            let intensity = if age < 0.03 { (age / 0.03) as f32 } else { (-age / STRIKE_LIFE * 3.2).exp() as f32 } * flicker;
            if !(intensity > 0.02) {
                continue;
            }
            let from = projected[NEURONS[strike.from]].0;
            let to = projected[strike.tether.unwrap_or(NEURONS[strike.to])].0;
            let direction = sub2(to, from);
            let length = swift_max_f32(0.001, len2(direction));
            let normal = div2([-direction[1], direction[0]], length);
            let shape = Self::hash(strike.seed.wrapping_add((age * 22.0) as u64));
            let mut path = [[0.0_f32; 2]; 7];
            path[0] = from;
            let segments = 6usize;
            for index in 1..segments {
                let jitter = Self::unit(Self::hash(shape.wrapping_add(index as u64))) - 0.5;
                let along = index as f32 / segments as f32;
                let envelope = (along * F32_PI).sin();
                path[index] =
                    add2(add2(from, scale2(direction, along)), scale2(scale2(scale2(scale2(normal, jitter), length), 0.38), envelope));
            }
            path[segments] = to;
            let info = [intensity, 0.2 * unit, 0.85 * unit, 0.0];
            for index in 0..segments {
                frame.segments.push([path[index][0], path[index][1], path[index + 1][0], path[index + 1][1]]);
                frame.segment_info.push(info);
            }
            let fork_seed = Self::hash(strike.seed.wrapping_add(99));
            if Self::unit(fork_seed) < 0.6 {
                let pick = 1 + ((Self::unit(Self::hash(fork_seed)) * (segments - 2) as f32) as usize).min(segments - 3);
                let origin = path[pick];
                let side: f32 = if Self::unit(Self::hash(fork_seed.wrapping_add(1))) < 0.5 { -1.0 } else { 1.0 };
                let bend = Self::unit(Self::hash(shape.wrapping_add(77))) - 0.5;
                let mid_pt = add2(add2(origin, scale2(direction, 0.18)), scale2(scale2(scale2(normal, side), length), 0.16 + bend * 0.1));
                let end_pt = add2(add2(mid_pt, scale2(direction, 0.14)), scale2(scale2(scale2(normal, side), length), 0.1));
                let fork_info = [intensity * 0.7, 0.15 * unit, 0.65 * unit, 0.0];
                frame.segments.push([origin[0], origin[1], mid_pt[0], mid_pt[1]]);
                frame.segment_info.push(fork_info);
                frame.segments.push([mid_pt[0], mid_pt[1], end_pt[0], end_pt[1]]);
                frame.segment_info.push(fork_info);
            }
        }
        if let Some(morph) = self.morph {
            self.apply_morph(morph, frame, time, size);
            return;
        }
        let scale = self.effect(size) / 116.0;
        frame.bound = self.side.map_or(0.0, |s| swift_max_f32(s, self.reach.unwrap_or(s)) * 1.7);
        for spark in &self.sparks {
            let part = spark.age / spark.life;
            Self::sprite(
                add2(middle, spark.position),
                spark.velocity,
                spark.size,
                (1.0 - part) * swift_min_f32(1.0, part * 8.0) * spark.shade,
                120.0 * scale,
                3.0,
                frame,
            );
        }
        if let (Some(cursor), Some(burst)) = (self.cursor, self.burst)
            && (!self.riders.is_empty() || !self.strands.is_empty())
        {
            let left = self.pending();
            let age = Self::since(burst, time);
            if burst.banged {
                Self::halo(add2(middle, cursor), (5.0 + 9.0 * left) * scale, 0.5 * left + 0.5 * (-age / 0.18).exp(), frame);
            } else {
                Self::halo(add2(middle, cursor), 13.0 * scale * (1.0 - 0.35 * ease), 0.12 + 0.5 * ease, frame);
            }
        }
        for rider in &self.riders {
            Self::sprite(add2(middle, rider.position), rider.velocity, rider.size, 1.0 + 0.8 * ease, 150.0 * scale, 2.8, frame);
        }
        if let Some(burst) = self.burst {
            let age = Self::since(burst, time);
            for mote in &self.motes {
                let part = age / mote.life;
                let alpha = if mote.target.is_none() { swift_max_f32(0.0, 1.0 - part * part) } else { 1.0 - seen } * mote.shade;
                Self::sprite(add2(middle, mote.position), mote.velocity, mote.size, alpha, 220.0 * scale, 3.2, frame);
            }
            for strand in &self.strands {
                if !strand.flying {
                    continue;
                }
                let fade = swift_min_f32(1.0, (age - strand.start) / 0.04) * (1.0 - 0.7 * smoothstep(0.05, 0.3, strand.inside));
                if strand.head > 0.0 {
                    Self::sprite(
                        add2(middle, strand.position),
                        [0.0, 0.0],
                        strand.head * (1.0 - 0.4 * swift_min_f32(1.0, strand.inside / 0.3)),
                        fade,
                        1.0,
                        1.0,
                        frame,
                    );
                }
                if strand.trail_len >= 3 {
                    let last = strand.trail_len as usize - 1;
                    let mut slot = last;
                    while slot >= 2 {
                        let thin = 1.0 - (last - slot) as f32 / (STRAND_TRAIL - 1) as f32;
                        Self::line(
                            add2(middle, strand.trail_at(slot)),
                            add2(middle, strand.trail_at(slot - 2)),
                            strand.width * (0.4 + 0.6 * thin),
                            fade * strand.shade * thin.powf(1.4),
                            frame,
                        );
                        slot -= 2;
                    }
                }
            }
            self.apply_burst(burst, frame, time, size);
            return;
        }
        let center = self.heart(size);
        frame.core = [
            center[0],
            center[1],
            self.span(size) * 0.3 * self.pulse(time),
            0.05 + self.kick * 0.1 + 0.025 * (time * F64_PI * 2.0 / 1.4).sin() as f32 + self.tension * self.tension * 0.22,
        ];
    }
}
