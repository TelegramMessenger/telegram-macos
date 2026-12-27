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

pub struct Resampler {
    input: usize,
    output: usize,
    reach: usize,
    phases: usize,
    weights: Vec<f32>,
    history: Vec<Stereo>,
    first: usize,
    part: usize,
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
        Some(Self {
            input: input as usize,
            output: output as usize,
            reach,
            phases,
            weights,
            history: vec![[0.0; 2]; reach],
            first: 0,
            part: 0,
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
        self.history.extend_from_slice(frames);
        self.produce(u64::MAX, out);
    }

    pub fn finish(mut self, out: &mut Vec<Stereo>) {
        if self.reach == 0 {
            return;
        }
        let count = (self.received * self.output as u64 + self.input as u64 / 2) / self.input as u64;
        self.history.resize(self.history.len() + 2 * self.reach + 1, [0.0; 2]);
        self.produce(count, out);
    }

    fn produce(&mut self, limit: u64, out: &mut Vec<Stereo>) {
        let width = 2 * self.reach;
        while self.produced < limit && self.first + width < self.history.len() {
            let place = self.part * self.phases;
            let phase = place / self.output;
            let rest = place % self.output;
            let window = &self.history[self.first..self.first + width];
            let filter = |row: usize| filtered(window, &self.weights[row * width..(row + 1) * width]);
            let mut value = filter(phase);
            if rest != 0 {
                let next = filter(phase + 1);
                let mix = rest as f32 / self.output as f32;
                for i in 0..2 {
                    value[i] += (next[i] - value[i]) * mix;
                }
            }
            out.push(value);
            self.produced += 1;
            self.part += self.input;
            self.first += self.part / self.output;
            self.part %= self.output;
        }
        let used = self.first.min(self.history.len());
        self.history.drain(..used);
        self.first -= used;
    }
}

#[inline]
fn filtered(frames: &[Stereo], weights: &[f32]) -> Stereo {
    let mut sums = [[0.0; 2]; 4];
    for (f, w) in frames.as_chunks::<4>().0.iter().zip(weights.as_chunks::<4>().0) {
        for j in 0..4 {
            sums[j][0] += f[j][0] * w[j];
            sums[j][1] += f[j][1] * w[j];
        }
    }
    std::array::from_fn(|i| (sums[0][i] + sums[1][i]) + (sums[2][i] + sums[3][i]))
}
