use std::{array::from_fn, f64::consts::PI};

const OUTPUT: usize = 16_000;
const BLOCK: usize = 1024;
const WIDTH: usize = 32;

#[derive(Clone, Copy, Debug)]
struct Pair {
    left: usize,
    right: usize,
    weight: f32,
}

#[derive(Clone, Debug)]
pub struct Captions {
    rate: usize,
    step: usize,
    pairs: Vec<[Pair; 4]>,
    middle: usize,
    weight: f32,
    line: usize,
    lines: Vec<f32>,
    block: Vec<f32>,
    count: usize,
    between: Vec<f32>,
    phase: u32,
}

impl Captions {
    pub fn new(rate: i64) -> Option<Self> {
        let rate = usize::try_from(rate).ok().filter(|rate| (8_000..=192_000).contains(rate))?;
        let half = if rate > OUTPUT { 8 * rate.div_ceil(OUTPUT) } else { 0 };
        let taps = 2 * half + 1;
        let (step, between) = if rate.is_multiple_of(OUTPUT) { (rate / OUTPUT, 0) } else { (1, BLOCK + 1) };
        let line = (taps + BLOCK).div_ceil(step) + WIDTH;
        let place = |tap: usize| tap % step * line + tap / step;
        let weights = if half == 0 { vec![1.] } else { low_pass(7_200. / rate as f64, taps) };
        let pair = |tap: usize| Pair { left: place(tap), right: place(2 * half - tap), weight: weights[tap] };
        Some(Self {
            rate,
            step,
            pairs: (0..half).step_by(4).map(|first| from_fn(|lane| pair(first + lane))).collect(),
            middle: place(half),
            weight: weights[half],
            line,
            lines: vec![0.; step * line],
            block: vec![0.; BLOCK.next_multiple_of(step) + step],
            count: 0,
            between: vec![0.; between],
            phase: 0,
        })
    }

    pub fn room(&self, sound: &[u8]) -> usize {
        self.made(sound.len() / 2)
    }

    fn made(&self, count: usize) -> usize {
        if self.rate == OUTPUT {
            return count;
        }
        let Some(left) = (self.count + count).checked_sub(8 * self.pairs.len() + 1) else { return 0 };
        if self.between.is_empty() {
            return left / self.step + 1;
        }
        let end = (left as u64).saturating_mul(OUTPUT as u64);
        end.saturating_sub(self.phase.into()).div_ceil(self.rate as u64) as usize
    }

    pub fn convert(&mut self, sound: &[u8], output: &mut [[u8; 4]]) -> Option<usize> {
        let room = self.room(sound);
        let mut output = output.get_mut(..room)?;
        let (sound, _) = sound.as_chunks::<2>();
        if self.rate == OUTPUT {
            fill(output, sound, f32::to_le_bytes);
            return Some(room);
        }
        for block in sound.chunks(BLOCK) {
            let (now, later) = output.split_at_mut(self.made(block.len()));
            let (start, kept) = (self.count / self.step, self.count % self.step);
            self.count += block.len();
            let end = self.count.div_ceil(self.step);
            fill(&mut self.block[kept..], block, |sample| sample);
            for (first, line) in self.lines.chunks_exact_mut(self.line).enumerate() {
                let frames = self.block.chunks_exact(self.step);
                line[start..end].iter_mut().zip(frames).for_each(|(line, frame)| *line = frame[first]);
            }
            let whole = (self.count / self.step - start) * self.step;
            self.block.copy_within(whole..kept + block.len(), 0);
            let used = if self.between.is_empty() { self.filter(now, f32::to_le_bytes) } else { self.interpolate(now) };
            self.lines.chunks_exact_mut(self.line).for_each(|line| line.copy_within(used..end, 0));
            self.count -= used * self.step;
            output = later;
        }
        Some(room)
    }

    fn filter<T: Copy>(&self, output: &mut [T], write: impl Fn(f32) -> T) -> usize {
        for (index, output) in output.chunks_mut(WIDTH).enumerate() {
            let lines = &self.lines[index * WIDTH..];
            let [a, b, c, d] = from_fn(|lane| sum(lines, self.pairs.iter().map(|pairs| pairs[lane])));
            let middle = part(lines, self.middle);
            let sound: [T; WIDTH] = from_fn(|at| write(a[at] + b[at] + c[at] + d[at] + middle[at] * self.weight));
            output.copy_from_slice(&sound[..output.len()]);
        }
        output.len()
    }

    fn interpolate(&mut self, output: &mut [[u8; 4]]) -> usize {
        let mut between = std::mem::take(&mut self.between);
        self.filter(&mut between[..self.count.saturating_sub(8 * self.pairs.len())], |sample| sample);
        let (whole, part, full) = (self.rate / OUTPUT, (self.rate % OUTPUT) as u32, OUTPUT as u32);
        let (mut base, mut phase) = (0, self.phase);
        for output in output {
            let (first, second) = (between[base], between[base + 1]);
            *output = (first + (second - first) * (phase as f32 / full as f32)).to_le_bytes();
            phase += part;
            let over = phase >= full;
            phase -= if over { full } else { 0 };
            base += whole + usize::from(over);
        }
        self.phase = phase;
        self.between = between;
        base
    }
}

fn fill<T>(output: &mut [T], sound: &[[u8; 2]], write: impl Fn(f32) -> T) {
    output
        .iter_mut()
        .zip(sound)
        .for_each(|(output, sample)| *output = write(f32::from(i16::from_le_bytes(*sample)) / 32_768.));
}

fn part(lines: &[f32], place: usize) -> &[f32; WIDTH] {
    lines[place..].first_chunk().unwrap_or(&[0.; WIDTH])
}

fn sum(lines: &[f32], pairs: impl Iterator<Item = Pair>) -> [f32; WIDTH] {
    pairs.fold([0.; WIDTH], |mut sum, pair| {
        let (left, right) = (part(lines, pair.left), part(lines, pair.right));
        for ((sum, left), right) in sum.iter_mut().zip(left).zip(right) {
            *sum += (left + right) * pair.weight;
        }
        sum
    })
}

fn low_pass(cutoff: f64, taps: usize) -> Vec<f32> {
    let last = (taps - 1) as f64;
    let mut sum = 0.;
    let weights: Vec<f32> = (0..taps)
        .map(|index| {
            let x = index as f64 - last / 2.;
            let sinc = if x == 0. { 2. * cutoff } else { (2. * PI * cutoff * x).sin() / (PI * x) };
            let window =
                0.42 - 0.5 * (2. * PI * index as f64 / last).cos() + 0.08 * (4. * PI * index as f64 / last).cos();
            sum += sinc * window;
            (sinc * window) as f32
        })
        .collect();
    weights.iter().map(|weight| (f64::from(*weight) / sum) as f32).collect()
}
