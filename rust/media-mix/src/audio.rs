type Stereo = [f32; 2];

pub(crate) fn ratio(input: u32, output: u32) -> Option<f64> {
    if !(4000..=192_000).contains(&input) || !(4000..=192_000).contains(&output) {
        return None;
    }
    Some(f64::from(input) / f64::from(output))
}

pub(crate) fn taps(first: isize, width: usize, phases: usize, cutoff: f64, reach: f64, boundary: bool) -> Vec<f32> {
    let mut weights = Vec::with_capacity((phases + 1) * width);
    let mut row = vec![0.0; width];
    for phase in 0..=phases {
        let shift = phase as f64 / phases as f64;
        for (i, weight) in row.iter_mut().enumerate() {
            let distance = (first + i as isize) as f64 - shift;
            let position = distance / reach;
            let square = 81.0 * (1.0 - position * position);
            if square < 0.0 || (!boundary && square == 0.0) {
                *weight = 0.0;
                continue;
            }
            let (mut term, mut sum) = (1.0, 1.0);
            for j in 1..=32 {
                term *= square / f64::from(4 * j * j);
                sum += term;
            }
            let angle = std::f64::consts::PI * distance * cutoff;
            *weight = if angle == 0.0 { sum } else { angle.sin() / angle * sum };
        }
        let sum: f64 = row.iter().sum();
        weights.extend(row.iter().map(|w| (w / sum) as f32));
    }
    weights
}

#[derive(Clone, Copy, Default)]
struct Place {
    first: usize,
    part: usize,
    phase: usize,
    rest: usize,
}

#[derive(Clone)]
pub struct Resampler {
    input: usize,
    output: usize,
    reach: usize,
    phases: usize,
    weights: Vec<f32>,
    history: [Vec<f32>; 2],
    place: Place,
    step: Place,
    received: u64,
    produced: u64,
}

impl Resampler {
    pub fn new(input: u32, output: u32) -> Option<Self> {
        ratio(input, output)?;
        let scale = (f64::from(output) / f64::from(input)).min(1.0) * 0.95;
        let (mut a, mut b) = (input, output);
        while b != 0 {
            (a, b) = (b, a % b);
        }
        let phases = ((output / a) as usize).min(((1024.0 * scale) as usize).max(1));
        let reach = if input == output { 0 } else { 2 * (16.0 / scale).ceil() as usize };
        let weights =
            if reach == 0 { Vec::new() } else { taps(-(reach as isize), 2 * reach, phases, scale, reach as f64, true) };
        let (input, output) = (input as usize, output as usize);
        let turn = input % output * phases;
        Some(Self {
            input,
            output,
            reach,
            phases,
            weights,
            history: [vec![0.0; reach], vec![0.0; reach]],
            place: Place::default(),
            step: Place { first: input / output, part: input % output, phase: turn / output, rest: turn % output },
            received: 0,
            produced: 0,
        })
    }

    pub fn write(&mut self, frames: &[Stereo], out: &mut Vec<Stereo>) {
        if self.reach == 0 {
            out.extend_from_slice(frames);
            return;
        }
        self.received += frames.len() as u64;
        for (channel, history) in self.history.iter_mut().enumerate() {
            history.extend(frames.iter().map(|frame| frame[channel]));
        }
        self.produce(u64::MAX, out);
    }

    pub fn finish(mut self, out: &mut Vec<Stereo>) {
        if self.reach == 0 {
            return;
        }
        let count = (self.received * self.output as u64 + self.input as u64 / 2) / self.input as u64;
        for history in &mut self.history {
            history.resize(history.len() + 2 * self.reach + 1, 0.0);
        }
        self.produce(count, out);
    }

    fn produce(&mut self, limit: u64, out: &mut Vec<Stereo>) {
        let length = self.history[0].len();
        let ready = length.saturating_sub(self.place.first + 2 * self.reach) as u64 * self.output as u64;
        let ready = ready.saturating_sub(self.place.part as u64).div_ceil(self.input as u64);
        let count = ready.min(limit.saturating_sub(self.produced));
        out.reserve(count as usize);
        for _ in 0..count / 2 {
            out.extend_from_slice(&self.frames::<2>());
        }
        if !count.is_multiple_of(2) {
            out.extend_from_slice(&self.frames::<1>());
        }
        self.produced += count;
        let used = self.place.first.min(length);
        for history in &mut self.history {
            history.drain(..used);
        }
        self.place.first -= used;
    }

    #[inline(always)]
    fn frames<const COUNT: usize>(&mut self) -> [Stereo; COUNT] {
        let mut places = [self.place; COUNT];
        for place in &mut places {
            *place = self.next();
        }
        let mut frames = self.filtered(&places, 0);
        if places.iter().any(|place| place.rest != 0) {
            let next = self.filtered(&places, 1);
            for ((frame, next), place) in frames.iter_mut().zip(next).zip(&places) {
                if place.rest != 0 {
                    let mix = place.rest as f32 / self.output as f32;
                    for i in 0..2 {
                        frame[i] += (next[i] - frame[i]) * mix;
                    }
                }
            }
        }
        frames
    }

    fn next(&mut self) -> Place {
        let Place { mut first, mut part, mut phase, mut rest } = self.place;
        first += self.step.first;
        part += self.step.part;
        phase += self.step.phase;
        rest += self.step.rest;
        if rest >= self.output {
            rest -= self.output;
            phase += 1;
        }
        if part >= self.output {
            part -= self.output;
            phase -= self.phases;
            first += 1;
        }
        std::mem::replace(&mut self.place, Place { first, part, phase, rest })
    }

    #[inline(always)]
    fn filtered<const COUNT: usize>(&self, places: &[Place; COUNT], next: usize) -> [Stereo; COUNT] {
        let width = 2 * self.reach;
        let mut rows: [Row; COUNT] = [[&[]; 3]; COUNT];
        for (row, place) in rows.iter_mut().zip(places) {
            let [left, right] = &self.history;
            let weights = &self.weights[(place.phase + next) * width..][..width];
            *row =
                [&left[place.first..][..width], &right[place.first..][..width], weights].map(|row| row.as_chunks().0);
        }
        let mut frames = [[0.0; 2]; COUNT];
        for (frame, sums) in frames.iter_mut().zip(&sums(&rows)) {
            for (value, [a, b, c, d]) in frame.iter_mut().zip(sums) {
                *value = (a + b) + (c + d);
            }
        }
        frames
    }
}

type Row<'a> = [&'a [[f32; 4]]; 3];

#[inline(never)]
fn sums<const COUNT: usize>(rows: &[Row; COUNT]) -> [[[f32; 4]; 2]; COUNT] {
    let count = rows[0][0].len();
    let pairs = rows.map(|row| row.map(|part| &part.as_chunks::<2>().0[..count / 2]));
    let mut sums = [[[0.0; 4]; 2]; COUNT];
    for pair in 0..count / 2 {
        for (sums, row) in sums.iter_mut().zip(&pairs) {
            for half in 0..2 {
                weigh(sums, row.map(|part| part[pair][half]));
            }
        }
    }
    for group in count / 2 * 2..count {
        for (sums, row) in sums.iter_mut().zip(rows) {
            weigh(sums, row.map(|part| part[group]));
        }
    }
    sums
}

#[inline(always)]
fn weigh([a, b]: &mut [[f32; 4]; 2], [left, right, weights]: [[f32; 4]; 3]) {
    *a = add(*a, multiply(left, weights));
    *b = add(*b, multiply(right, weights));
}

#[inline(always)]
pub(crate) fn multiply(a: [f32; 4], b: [f32; 4]) -> [f32; 4] {
    [a[0] * b[0], a[1] * b[1], a[2] * b[2], a[3] * b[3]]
}

#[inline(always)]
pub(crate) fn add(a: [f32; 4], b: [f32; 4]) -> [f32; 4] {
    [a[0] + b[0], a[1] + b[1], a[2] + b[2], a[3] + b[3]]
}
