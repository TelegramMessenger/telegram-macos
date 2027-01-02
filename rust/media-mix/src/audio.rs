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
    period: usize,
    period_step: usize,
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
        let period = (output / a) as usize;
        let period_step = (input / a) as usize;
        let phases = period.min(((1024.0 * scale) as usize).max(1));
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
            period,
            period_step,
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
        if self.step.rest == 0 && self.place.rest == 0 {
            if self.period == self.phases && count >= self.period as u64 * 2 {
                let mut left = count as usize;
                let step = self.period * ((1024 / self.period_step.max(1)).max(4) & !3);
                while left >= self.period * 4 {
                    let block = left.min(step);
                    self.produce_periodic(block, out);
                    left -= block;
                }
                if left >= self.period * 2 {
                    self.produce_periodic(left, out);
                } else {
                    self.push_exact(left, out);
                }
            } else {
                self.push_exact(count as usize, out);
            }
        } else {
            for _ in 0..count / 2 {
                out.extend_from_slice(&self.frames::<2>());
            }
            if !count.is_multiple_of(2) {
                out.extend_from_slice(&self.frames::<1>());
            }
        }
        self.produced += count;
        let used = self.place.first.min(length);
        for history in &mut self.history {
            history.drain(..used);
        }
        self.place.first -= used;
    }

    fn push_exact(&mut self, count: usize, out: &mut Vec<Stereo>) {
        for _ in 0..count / 4 {
            out.extend_from_slice(&self.frames_exact::<4>());
        }
        let rest = count % 4;
        if rest >= 2 {
            out.extend_from_slice(&self.frames_exact::<2>());
        }
        if rest & 1 != 0 {
            out.extend_from_slice(&self.frames_exact::<1>());
        }
    }

    fn produce_periodic(&mut self, count: usize, out: &mut Vec<Stereo>) {
        let width = 2 * self.reach;
        let period = self.period;
        let stride = self.period_step;
        let start = out.len();
        out.resize(start + count, [0.0; 2]);
        let dst = &mut out[start..start + count];
        let phases = period.min(count);
        for i in 0..phases {
            let place = self.next();
            let [left, right] = &self.history;
            let weights: &[[f32; 4]] = self.weights[place.phase * width..][..width].as_chunks().0;
            let total = (count - 1 - i) / period + 1;
            let mut k = 0;
            while k + 4 <= total {
                let firsts = [0, 1, 2, 3].map(|m| place.first + (k + m) * stride);
                let l = firsts.map(|f| left[f..][..width].as_chunks().0);
                let r = firsts.map(|f| right[f..][..width].as_chunks().0);
                let vals = sums_same(&l, &r, weights);
                for (m, val) in vals.into_iter().enumerate() {
                    dst[i + (k + m) * period] = finish_stereo(val);
                }
                k += 4;
            }
            match total - k {
                3 => {
                    let firsts = [0, 1, 2].map(|m| place.first + (k + m) * stride);
                    let l = firsts.map(|f| left[f..][..width].as_chunks().0);
                    let r = firsts.map(|f| right[f..][..width].as_chunks().0);
                    let vals = sums_same(&l, &r, weights);
                    for (m, val) in vals.into_iter().enumerate() {
                        dst[i + (k + m) * period] = finish_stereo(val);
                    }
                }
                2 => {
                    let firsts = [0, 1].map(|m| place.first + (k + m) * stride);
                    let l = firsts.map(|f| left[f..][..width].as_chunks().0);
                    let r = firsts.map(|f| right[f..][..width].as_chunks().0);
                    let vals = sums_same(&l, &r, weights);
                    for (m, val) in vals.into_iter().enumerate() {
                        dst[i + (k + m) * period] = finish_stereo(val);
                    }
                }
                1 => {
                    let f = place.first + k * stride;
                    let [val] = sums_same(&[left[f..][..width].as_chunks().0], &[right[f..][..width].as_chunks().0], weights);
                    dst[i + k * period] = finish_stereo(val);
                }
                _ => {}
            }
        }
        let extra = count - phases;
        self.place.first += (extra / period) * stride;
        for _ in 0..extra % period {
            self.next();
        }
    }

    #[inline(always)]
    fn frames_exact<const COUNT: usize>(&mut self) -> [Stereo; COUNT] {
        let mut places = [self.place; COUNT];
        for place in &mut places {
            *place = self.next();
        }
        self.filtered(&places)
    }

    #[inline(always)]
    fn frames<const COUNT: usize>(&mut self) -> [Stereo; COUNT] {
        let mut places = [self.place; COUNT];
        for place in &mut places {
            *place = self.next();
        }
        if places.iter().any(|place| place.rest != 0) {
            return self.filtered_pair(&places);
        }
        self.filtered(&places)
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
    fn filtered<const COUNT: usize>(&self, places: &[Place; COUNT]) -> [Stereo; COUNT] {
        let width = 2 * self.reach;
        let [left, right] = &self.history;
        let mut rows: [Row; COUNT] = [[&[]; 3]; COUNT];
        for (row, place) in rows.iter_mut().zip(places) {
            let weights = &self.weights[place.phase * width..][..width];
            *row = [&left[place.first..][..width], &right[place.first..][..width], weights]
                .map(|part| part.as_chunks().0);
        }
        let mut frames = [[0.0; 2]; COUNT];
        for (frame, sums) in frames.iter_mut().zip(&sums(&rows)) {
            for (value, [a, b, c, d]) in frame.iter_mut().zip(sums) {
                *value = (a + b) + (c + d);
            }
        }
        frames
    }

    #[inline(always)]
    fn filtered_pair<const COUNT: usize>(&self, places: &[Place; COUNT]) -> [Stereo; COUNT] {
        let width = 2 * self.reach;
        let [left, right] = &self.history;
        let mut rows: [PairRow; COUNT] = [[&[]; 4]; COUNT];
        for (row, place) in rows.iter_mut().zip(places) {
            let weights = &self.weights[place.phase * width..][..width * 2];
            let (now, next) = weights.split_at(width);
            *row = [&left[place.first..][..width], &right[place.first..][..width], now, next]
                .map(|part| part.as_chunks().0);
        }
        let (now, next) = sums_pair(&rows);
        let mut frames = [[0.0; 2]; COUNT];
        for (((frame, now), next), place) in frames.iter_mut().zip(&now).zip(&next).zip(places) {
            for (value, [a, b, c, d]) in frame.iter_mut().zip(now) {
                *value = (a + b) + (c + d);
            }
            if place.rest != 0 {
                let mix = place.rest as f32 / self.output as f32;
                for (value, [a, b, c, d]) in frame.iter_mut().zip(next) {
                    let next = (a + b) + (c + d);
                    *value += (next - *value) * mix;
                }
            }
        }
        frames
    }
}

type Row<'a> = [&'a [[f32; 4]]; 3];
type PairRow<'a> = [&'a [[f32; 4]]; 4];

#[inline(always)]
fn finish_stereo(sums: [[f32; 4]; 2]) -> Stereo {
    [
        (sums[0][0] + sums[0][1]) + (sums[0][2] + sums[0][3]),
        (sums[1][0] + sums[1][1]) + (sums[1][2] + sums[1][3]),
    ]
}

#[inline(never)]
fn sums_same<const COUNT: usize>(
    left: &[&[[f32; 4]]; COUNT],
    right: &[&[[f32; 4]]; COUNT],
    weights: &[[f32; 4]],
) -> [[[f32; 4]; 2]; COUNT] {
    let count = weights.len();
    let mut sums = [[[0.0; 4]; 2]; COUNT];
    for (l, r) in left.iter().zip(right) {
        if l.len() != count || r.len() != count {
            return sums;
        }
    }
    let left = left.map(|s| &s[..count]);
    let right = right.map(|s| &s[..count]);
    let weights = &weights[..count];
    for idx in 0..count {
        let w = weights[idx];
        for i in 0..COUNT {
            weigh(&mut sums[i], [left[i][idx], right[i][idx], w]);
        }
    }
    sums
}

#[inline(never)]
fn sums<const COUNT: usize>(rows: &[Row; COUNT]) -> [[[f32; 4]; 2]; COUNT] {
    let count = rows[0][0].len();
    let mut sums = [[[0.0; 4]; 2]; COUNT];
    let mut rows = *rows;
    for row in &mut rows {
        if row[0].len() != count || row[1].len() != count || row[2].len() != count {
            return sums;
        }
    }
    for idx in 0..count {
        for (sum, [left, right, weights]) in sums.iter_mut().zip(&rows) {
            weigh(sum, [left[idx], right[idx], weights[idx]]);
        }
    }
    sums
}

#[inline(never)]
fn sums_pair<const COUNT: usize>(rows: &[PairRow; COUNT]) -> ([[[f32; 4]; 2]; COUNT], [[[f32; 4]; 2]; COUNT]) {
    let count = rows[0][0].len();
    let mut now = [[[0.0; 4]; 2]; COUNT];
    let mut next = [[[0.0; 4]; 2]; COUNT];
    let mut rows = *rows;
    for row in &mut rows {
        if row[0].len() != count || row[1].len() != count || row[2].len() != count || row[3].len() != count {
            return (now, next);
        }
    }
    for idx in 0..count {
        for ((now, next), [left, right, w0, w1]) in now.iter_mut().zip(&mut next).zip(&rows) {
            let (l, r) = (left[idx], right[idx]);
            weigh(now, [l, r, w0[idx]]);
            weigh(next, [l, r, w1[idx]]);
        }
    }
    (now, next)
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
