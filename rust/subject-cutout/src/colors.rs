use crate::number::{exp, ln};
use crate::picture::dot;

pub const LANES: usize = 16;
const PARTS: usize = 5;
const ROUNDS: usize = 6;

type Lanes = [f32; LANES];
type Block = [Lanes; 3];

pub struct Samples {
    blocks: Vec<Block>,
    count: usize,
}

pub struct Colors {
    centers: [[f32; 3]; PARTS],
    rows: [[[f32; 3]; 3]; PARTS],
    offsets: [f32; PARTS],
}

impl Samples {
    pub fn new(labs: &[[f32; 3]], is_wanted: impl Fn(usize) -> bool) -> Self {
        let wanted = || (0..labs.len()).filter(|&index| is_wanted(index));
        let count = wanted().count();
        let mut blocks = vec![[[0.0; LANES]; 3]; count.div_ceil(LANES)];
        for (place, index) in wanted().enumerate() {
            put(&mut blocks[place / LANES], place % LANES, labs[index]);
        }
        Self { blocks, count }
    }

    pub fn count(&self) -> usize {
        self.count
    }

    pub fn blocks(&self) -> impl Iterator<Item = (&Block, usize)> {
        self.blocks.iter().enumerate().map(|(at, block)| (block, (self.count - at * LANES).min(LANES)))
    }

    fn first_centers(&self) -> [[f32; 3]; PARTS] {
        let mut sum = [0.0_f32; 3];
        for (block, count) in self.blocks() {
            (0..count).for_each(|lane| add(&mut sum, sample(block, lane)));
        }
        let mut centers = [sum.map(|sum| sum / self.count as f32); PARTS];
        let mut nearest = vec![[f32::INFINITY; LANES]; self.blocks.len()];
        if let Some(last) = nearest.last_mut() {
            last[(self.count - 1) % LANES + 1..].fill(f32::NEG_INFINITY);
        }
        for part in 1..PARTS {
            let mut farthest = [f32::NEG_INFINITY; LANES];
            for (block, nearest) in self.blocks.iter().zip(&mut nearest) {
                let lengths = lengths(block, &centers[part - 1]);
                for ((length, nearest), farthest) in lengths.iter().zip(nearest).zip(&mut farthest) {
                    let length = length.sqrt();
                    *nearest = if length < *nearest { length } else { *nearest };
                    *farthest = if *nearest > *farthest { *nearest } else { *farthest };
                }
            }
            let reach = farthest.into_iter().fold(f32::NEG_INFINITY, f32::max);
            let place = nearest.as_flattened().iter().position(|&nearest| nearest == reach).unwrap_or(0);
            centers[part] = sample(&self.blocks[place / LANES], place % LANES);
        }
        centers
    }
}

impl Colors {
    pub fn new(samples: &Samples) -> Option<Self> {
        if samples.count < PARTS * 4 {
            return None;
        }
        let mut centers = samples.first_centers();
        let mut owners = vec![[0; LANES]; samples.blocks.len()];
        for _ in 0..ROUNDS {
            let (mut sums, mut counts) = ([[0.0_f32; 3]; PARTS], [0_u32; PARTS]);
            for ((block, count), owners) in samples.blocks().zip(&mut owners) {
                *owners = nearest(&centers, block);
                for (lane, &owner) in owners.iter().enumerate().take(count) {
                    add(&mut sums[owner as usize], sample(block, lane));
                    counts[owner as usize] += 1;
                }
            }
            for ((center, sum), count) in centers.iter_mut().zip(sums).zip(counts).filter(|(_, count)| *count > 0) {
                *center = sum.map(|sum| sum / count as f32);
            }
        }
        let (mut spreads, mut counts) = ([[0.0_f32; 6]; PARTS], [0_u32; PARTS]);
        for ((block, count), owners) in samples.blocks().zip(&owners) {
            for (lane, &owner) in owners.iter().enumerate().take(count) {
                let (sample, center) = (sample(block, lane), centers[owner as usize]);
                let [x, y, z]: [f32; 3] = std::array::from_fn(|axis| sample[axis] - center[axis]);
                add(&mut spreads[owner as usize], [x * x, x * y, x * z, y * y, y * z, z * z]);
                counts[owner as usize] += 1;
            }
        }
        let mut colors =
            Self { centers: [[0.0; 3]; PARTS], rows: [[[0.0; 3]; 3]; PARTS], offsets: [f32::NEG_INFINITY; PARTS] };
        for part in (0..PARTS).filter(|&part| counts[part] > 0) {
            let count = counts[part] as f32;
            let [xx, xy, xz, yy, yz, zz] = spreads[part].map(|sum| sum / count);
            let (inverse, size) = inverted([[xx + 4.0, xy, xz], [xy, yy + 4.0, yz], [xz, yz, zz + 4.0]]);
            (colors.centers[part], colors.rows[part]) = (centers[part], inverse);
            colors.offsets[part] = ln(count / samples.count as f32) - ln(size) / 2.0;
        }
        Some(colors)
    }

    pub fn costs(&self, block: &Block) -> Lanes {
        let scores: [Lanes; PARTS] = std::array::from_fn(|part| self.scores(part, block));
        let mut best = scores[0];
        for scores in &scores[1..] {
            best.iter_mut().zip(scores).for_each(|(best, score)| *best = if score > best { *score } else { *best });
        }
        let mut sums = [0.0_f32; LANES];
        for scores in &scores {
            for ((sum, score), best) in sums.iter_mut().zip(scores).zip(&best) {
                let step = score - best;
                if step > -104.0 {
                    *sum += if step == 0.0 { 1.0 } else { exp(step) };
                }
            }
        }
        std::array::from_fn(|lane| -(best[lane] + ln(sums[lane])))
    }

    #[inline(always)]
    fn scores(&self, part: usize, block: &Block) -> Lanes {
        let ([x, y, z], rows, offset) = (self.centers[part], self.rows[part], self.offsets[part]);
        std::array::from_fn(|lane| {
            let step = [block[0][lane] - x, block[1][lane] - y, block[2][lane] - z];
            offset - dot(step, rows.map(|row| dot(row, step))) / 2.0
        })
    }
}

pub fn block(labs: &[[f32; 3]]) -> Block {
    let mut block = [[0.0; LANES]; 3];
    labs.iter().enumerate().take(LANES).for_each(|(lane, &lab)| put(&mut block, lane, lab));
    block
}

#[inline(always)]
fn put(block: &mut Block, lane: usize, sample: [f32; 3]) {
    block.iter_mut().zip(sample).for_each(|(lanes, value)| lanes[lane] = value);
}

#[inline(always)]
fn sample(block: &Block, lane: usize) -> [f32; 3] {
    std::array::from_fn(|axis| block[axis][lane])
}

#[inline(always)]
fn add<const COUNT: usize>(sum: &mut [f32; COUNT], values: [f32; COUNT]) {
    sum.iter_mut().zip(values).for_each(|(sum, value)| *sum += value);
}

fn nearest(centers: &[[f32; 3]; PARTS], block: &Block) -> [u8; LANES] {
    let (mut owners, mut nearest) = ([0_u32; LANES], [f32::INFINITY; LANES]);
    for (part, center) in centers.iter().enumerate() {
        for ((length, owner), nearest) in lengths(block, center).iter().zip(&mut owners).zip(&mut nearest) {
            let is_nearer = length < nearest;
            *nearest = if is_nearer { *length } else { *nearest };
            *owner = if is_nearer { part as u32 } else { *owner };
        }
    }
    owners.map(|owner| owner as u8)
}

#[inline(always)]
fn lengths(block: &Block, center: &[f32; 3]) -> Lanes {
    std::array::from_fn(|lane| {
        let step = [block[0][lane] - center[0], block[1][lane] - center[1], block[2][lane] - center[2]];
        dot(step, step)
    })
}

pub fn inverted(rows: [[f32; 3]; 3]) -> ([[f32; 3]; 3], f32) {
    let first = cross(rows[1], rows[2]);
    let size = dot(rows[0], first).max(1e-12);
    ([first, cross(rows[2], rows[0]), cross(rows[0], rows[1])].map(|row| row.map(|value| value / size)), size)
}

fn cross(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
}
