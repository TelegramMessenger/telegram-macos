use crate::number::{exp, ln};
use crate::picture::dot;

const PARTS: usize = 5;
const ROUNDS: usize = 6;
const LANES: usize = 16;

type Lanes = [f32; LANES];
type Block = [Lanes; 3];

pub struct Colors {
    centers: [[f32; 3]; PARTS],
    rows: [[[f32; 3]; 3]; PARTS],
    offsets: [f32; PARTS],
}

impl Colors {
    pub fn new(samples: &[[f32; 3]]) -> Option<Self> {
        if samples.len() < PARTS * 4 {
            return None;
        }
        let blocks: Vec<Block> = samples.chunks(LANES).map(block).collect();
        let mut centers = first_centers(samples, &blocks);
        let mut owners = vec![0_u32; samples.len().next_multiple_of(LANES)];
        for _ in 0..ROUNDS {
            let (mut sums, mut counts) = ([[0.0_f32; 3]; PARTS], [0_u32; PARTS]);
            let owners = owners.as_chunks_mut::<LANES>().0.iter_mut();
            for ((samples, block), owners) in samples.chunks(LANES).zip(&blocks).zip(owners) {
                *owners = nearest(&centers, block);
                for (sample, &owner) in samples.iter().zip(owners.iter()) {
                    let owner = owner as usize;
                    sums[owner].iter_mut().zip(sample).for_each(|(sum, value)| *sum += value);
                    counts[owner] += 1;
                }
            }
            for ((center, sum), count) in centers.iter_mut().zip(sums).zip(counts).filter(|(_, count)| *count > 0) {
                *center = sum.map(|sum| sum / count as f32);
            }
        }
        let (mut spreads, mut counts) = ([[0.0_f32; 6]; PARTS], [0_u32; PARTS]);
        for (sample, &owner) in samples.iter().zip(&owners) {
            let owner = owner as usize;
            let [x, y, z]: [f32; 3] = std::array::from_fn(|axis| sample[axis] - centers[owner][axis]);
            let products = [x * x, x * y, x * z, y * y, y * z, z * z];
            spreads[owner].iter_mut().zip(products).for_each(|(sum, product)| *sum += product);
            counts[owner] += 1;
        }
        let mut colors =
            Self { centers: [[0.0; 3]; PARTS], rows: [[[0.0; 3]; 3]; PARTS], offsets: [f32::NEG_INFINITY; PARTS] };
        for part in (0..PARTS).filter(|&part| counts[part] > 0) {
            let count = counts[part] as f32;
            let [xx, xy, xz, yy, yz, zz] = spreads[part].map(|sum| sum / count);
            let (inverse, size) = inverted([[xx + 4.0, xy, xz], [xy, yy + 4.0, yz], [xz, yz, zz + 4.0]]);
            (colors.centers[part], colors.rows[part]) = (centers[part], inverse);
            colors.offsets[part] = ln(count / samples.len() as f32) - ln(size) / 2.0;
        }
        Some(colors)
    }

    pub fn costs(&self, samples: &[[f32; 3]]) -> Vec<f32> {
        let mut costs = Vec::with_capacity(samples.len());
        for samples in samples.chunks(LANES) {
            let block = block(samples);
            let scores: [Lanes; PARTS] = std::array::from_fn(|part| self.scores(part, &block));
            let mut best = scores[0];
            for scores in &scores[1..] {
                best.iter_mut().zip(scores).for_each(|(best, score)| *best = if score > best { *score } else { *best });
            }
            let mut sums = [0.0_f32; LANES];
            for scores in &scores {
                for ((sum, score), best) in sums.iter_mut().zip(scores).zip(&best).take(samples.len()) {
                    let step = score - best;
                    if step > -104.0 {
                        *sum += if step == 0.0 { 1.0 } else { exp(step) };
                    }
                }
            }
            costs.extend(best.iter().zip(&sums).take(samples.len()).map(|(best, sum)| -(best + ln(*sum))));
        }
        costs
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

fn block(samples: &[[f32; 3]]) -> Block {
    let mut block = [[0.0; LANES]; 3];
    for (lane, sample) in samples.iter().enumerate().take(LANES) {
        block.iter_mut().zip(sample).for_each(|(lanes, value)| lanes[lane] = *value);
    }
    block
}

fn first_centers(samples: &[[f32; 3]], blocks: &[Block]) -> [[f32; 3]; PARTS] {
    let mut sum = [0.0_f32; 3];
    for sample in samples {
        sum.iter_mut().zip(sample).for_each(|(sum, value)| *sum += value);
    }
    let mut centers = [sum.map(|sum| sum / samples.len() as f32); PARTS];
    let mut nearest = vec![[f32::INFINITY; LANES]; blocks.len()];
    if let Some(last) = nearest.last_mut() {
        last[(samples.len() - 1) % LANES + 1..].fill(f32::NEG_INFINITY);
    }
    for part in 1..PARTS {
        let mut farthest = [f32::NEG_INFINITY; LANES];
        for (block, nearest) in blocks.iter().zip(&mut nearest) {
            let lengths = lengths(block, &centers[part - 1]);
            for ((length, nearest), farthest) in lengths.iter().zip(nearest).zip(&mut farthest) {
                let length = length.sqrt();
                *nearest = if length < *nearest { length } else { *nearest };
                *farthest = if *nearest > *farthest { *nearest } else { *farthest };
            }
        }
        let reach = farthest.into_iter().fold(f32::NEG_INFINITY, f32::max);
        centers[part] = samples[nearest.as_flattened().iter().position(|&nearest| nearest == reach).unwrap_or(0)];
    }
    centers
}

fn nearest(centers: &[[f32; 3]; PARTS], block: &Block) -> [u32; LANES] {
    let (mut owners, mut nearest) = ([0; LANES], [f32::INFINITY; LANES]);
    for (part, center) in centers.iter().enumerate() {
        for ((length, owner), nearest) in lengths(block, center).iter().zip(&mut owners).zip(&mut nearest) {
            let is_nearer = length < nearest;
            *nearest = if is_nearer { *length } else { *nearest };
            *owner = if is_nearer { part as u32 } else { *owner };
        }
    }
    owners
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
