use crate::math;

pub const RISING: usize = 64;
pub const RETURNING: usize = 32;
pub const NOTHING: [f32; 8] = [0.0; 8];

const GONE: f32 = 0.32;
const LONGEST_DELAY: f32 = 0.045;
const LONGEST_RETURN: f32 = GONE + LONGEST_DELAY + 0.005;

pub struct Scratch {
    x: [f32; RISING],
    y: [f32; RISING],
    fade: [f32; RISING],
    radius: [f32; RISING],
    alpha: [f32; RISING],
}

#[derive(Clone, Debug)]
struct Grains<const N: usize> {
    count: usize,
    place: [u8; N],
    random: [f32; N],
    x: [f32; N],
    level: [f32; N],
}

#[derive(Clone, Debug)]
pub struct Puff {
    grains: Grains<RISING>,
    shown: usize,
}

#[derive(Clone, Debug)]
pub struct Column {
    grains: Grains<RETURNING>,
    goal: [f32; RETURNING],
    drop: [f32; RETURNING],
    delay: [f32; RETURNING],
    end: f32,
    is_shown: bool,
}

impl Scratch {
    pub fn new() -> Self {
        let empty = [0.0; RISING];
        Self { x: empty, y: empty, fade: empty, radius: empty, alpha: empty }
    }
}

impl<const N: usize> Grains<N> {
    fn new() -> Self {
        Self { count: 0, place: [0; N], random: [0.0; N], x: [0.0; N], level: [0.0; N] }
    }

    fn paint(&self, sprites: &mut [[f32; 8]; N], scratch: &mut Scratch, age: f32, shown: usize) {
        for (radius, random) in scratch.radius.iter_mut().zip(&self.random[..shown]) {
            *radius = math::sin(age * 19.0 + random * 60.0);
        }
        for (alpha, random) in scratch.alpha.iter_mut().zip(&self.random[..shown]) {
            *alpha = math::sin(age * 23.0 + random * 60.0);
        }
        let whole = shown.next_multiple_of(8);
        let (random, fade) = (&self.random[..whole], &scratch.fade[..whole]);
        let (radius, alpha) = (&mut scratch.radius[..whole], &mut scratch.alpha[..whole]);
        for grain in 0..whole {
            radius[grain] = (0.22 + random[grain] * 0.48) * (0.85 + 0.15 * radius[grain]);
            alpha[grain] = (fade[grain] * (0.55 + 0.45 * alpha[grain] * alpha[grain])).clamp(0.0, 1.0);
        }
        for grain in 0..shown.min(N) {
            let (x, y, shade) = (scratch.x[grain], scratch.y[grain], 0.55 + self.random[grain] * 0.35);
            let sprite = [x, y, scratch.radius[grain], scratch.alpha[grain], shade, 0.0, 0.0, 0.0];
            sprites[usize::from(self.place[grain]) % N] = if sprite[3] > 0.0 { sprite } else { NOTHING };
        }
    }
}

impl Puff {
    pub fn new() -> Self {
        Self { grains: Grains::new(), shown: 0 }
    }

    pub fn clear(&mut self) {
        (self.grains.count, self.shown) = (0, 0);
    }

    pub fn start(&mut self, index: usize, [edge, time, progress]: [f32; 3]) {
        let grains = &mut self.grains;
        grains.count = visible(progress).min(RISING);
        let mut order = [(0.0, 0); RISING];
        let order = &mut order[..grains.count];
        for (place, grain) in order.iter_mut().enumerate() {
            *grain = (hash((index * RISING + place) as f32 + time * 11.0), place as u8);
        }
        order.sort_unstable_by(|(left, _), (right, _)| right.total_cmp(left));
        for (grain, (random, place)) in order.iter().enumerate() {
            grains.place[grain] = *place;
            grains.random[grain] = *random;
            grains.x[grain] = edge - 4.0 + hash(random * 60.0 + 2.0) * 8.0;
            grains.level[grain] = hash(random * 60.0 + 3.0);
        }
    }

    pub fn draw(
        &mut self,
        sprites: &mut [[f32; 8]; RISING],
        scratch: &mut Scratch,
        age: f32,
        [progress, height]: [f32; 2],
    ) {
        let shown = self.alive(age);
        self.show(sprites, shown);
        if shown == 0 {
            return;
        }
        let grains = &self.grains;
        for (x, random) in scratch.x.iter_mut().zip(&grains.random[..shown]) {
            *x = math::sin(age * 7.0 + random * 60.0);
        }
        for (y, random) in scratch.y.iter_mut().zip(&grains.random[..shown]) {
            *y = math::cos(age * 5.0 + random * 60.0);
        }
        let strength = 1.0 + progress * 2.0;
        let whole = shown.next_multiple_of(8);
        let (random, start, level) = (&grains.random[..whole], &grains.x[..whole], &grains.level[..whole]);
        let (x, y, fade) = (&mut scratch.x[..whole], &mut scratch.y[..whole], &mut scratch.fade[..whole]);
        for grain in 0..whole {
            let random = random[grain];
            let curl_x = x[grain] * age * 5.0 * strength;
            let curl_y = y[grain] * age * 5.0 * strength;
            let motion_x = (random - 0.5) * 24.0 * age + curl_x;
            let motion_y = (12.0 + random * 16.0) * age + 12.0 * age * age + curl_y;
            x[grain] = start[grain] + motion_x;
            y[grain] = level[grain] * height + motion_y;
            fade[grain] = 1.0 - smoothstep(0.15, life(random), age);
        }
        grains.paint(sprites, scratch, age, shown);
    }

    pub fn hide(&mut self, sprites: &mut [[f32; 8]; RISING]) {
        self.show(sprites, 0);
    }

    fn show(&mut self, sprites: &mut [[f32; 8]; RISING], shown: usize) {
        for place in &self.grains.place[shown.min(self.shown)..self.shown] {
            sprites[usize::from(*place) % RISING] = NOTHING;
        }
        self.shown = shown;
    }

    fn alive(&self, age: f32) -> usize {
        let random = &self.grains.random[..self.grains.count];
        let is_alive = |random: &f32| age < life(*random);
        let mut alive = self.shown.min(random.len());
        while random.get(alive).is_some_and(is_alive) {
            alive += 1;
        }
        while alive > 0 && !is_alive(&random[alive - 1]) {
            alive -= 1;
        }
        alive
    }
}

impl Column {
    pub fn new() -> Self {
        let [goal, drop, delay] = [[0.0; RETURNING]; 3];
        Self { grains: Grains::new(), goal, drop, delay, end: 0.0, is_shown: false }
    }

    pub fn start(&mut self, index: usize, first: usize, time: f32) {
        let grains = &mut self.grains;
        grains.count = (visible(0.5) - index * RETURNING % RISING).min(RETURNING);
        for grain in 0..grains.count {
            let random = hash((first + index * RETURNING + grain) as f32 + time * 11.0);
            grains.place[grain] = grain as u8;
            grains.random[grain] = random;
            grains.x[grain] = hash(random * 60.0 + 2.0) * 8.0;
            grains.level[grain] = hash(random * 60.0 + 3.0);
            self.goal[grain] = hash(random * 60.0 + 8.0) - 0.5;
            self.drop[grain] = 18.0 + hash(random * 60.0 + 4.0) * 35.0;
        }
    }

    pub fn wait(&mut self, index: usize, height: f32) {
        let delays = &mut self.delay[..self.grains.count];
        for (delay, level) in delays.iter_mut().zip(&self.grains.level) {
            *delay = hash((level * height * 0.5).floor() + index as f32) * LONGEST_DELAY;
        }
        self.end = if delays.iter().any(|delay| delay.is_nan()) { f32::INFINITY } else { LONGEST_RETURN };
    }

    pub fn draw(
        &mut self,
        sprites: &mut [[f32; 8]; RETURNING],
        scratch: &mut Scratch,
        age: f32,
        [center, width, height]: [f32; 3],
    ) {
        if !(0.0..self.end).contains(&age) {
            return self.hide(sprites);
        }
        self.is_shown = true;
        let grains = &self.grains;
        for grain in 0..grains.count {
            let random = grains.random[grain];
            let time = (age - self.delay[grain]).max(0.0);
            let (start_x, start_y) = (center - 4.0 + grains.x[grain], grains.level[grain] * height);
            let (goal_x, goal_y) = (center + self.goal[grain] * width / 120.0, start_y);
            let (sin, cos) = math::sin_cos(time * 18.0);
            let response = math::exp(-time * 16.0) * (cos + 0.35 * sin);
            let motion_x = goal_x + (random - 0.5) * 38.0 * response - start_x;
            let motion_y = goal_y + self.drop[grain] * response - start_y;
            scratch.x[grain] = start_x + motion_x;
            scratch.y[grain] = start_y + motion_y;
            scratch.fade[grain] = (1.0 - smoothstep(0.20, GONE, time)) * (1.0 - smoothstep(0.15, life(random), age));
        }
        grains.paint(sprites, scratch, age, grains.count);
    }

    pub fn hide(&mut self, sprites: &mut [[f32; 8]; RETURNING]) {
        if self.is_shown {
            sprites.fill(NOTHING);
            self.is_shown = false;
        }
    }
}

fn hash(n: f32) -> f32 {
    let value = math::sin(n * 127.1) * 43758.547;
    value - value.floor()
}

fn life(random: f32) -> f32 {
    0.65 + random * 0.85
}

fn smoothstep(from: f32, to: f32, x: f32) -> f32 {
    let t = ((x - from) / (to - from)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

fn visible(progress: f32) -> usize {
    (23.0 + progress * 40.0) as usize + 1
}
