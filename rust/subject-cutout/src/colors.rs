use crate::picture::dot;

const PARTS: usize = 5;
const ROUNDS: usize = 6;
const LANES: usize = 16;

type Lanes = [f32; LANES];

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
        let mut centers = first_centers(samples);
        let mut owners = vec![0_u32; samples.len()];
        for _ in 0..ROUNDS {
            let (mut sums, mut counts) = ([[0.0_f32; 3]; PARTS], [0_u32; PARTS]);
            for (samples, owners) in samples.chunks(LANES).zip(owners.chunks_mut(LANES)) {
                own(&centers, samples, owners);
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
            colors.offsets[part] = (count / samples.len() as f32).ln() - size.ln() / 2.0;
        }
        Some(colors)
    }

    pub fn costs(&self, samples: &[[f32; 3]]) -> Vec<f32> {
        let mut costs = Vec::with_capacity(samples.len());
        for samples in samples.chunks(LANES) {
            let scores: [Lanes; PARTS] = std::array::from_fn(|part| self.scores(part, samples));
            let mut best = scores[0];
            for scores in &scores[1..] {
                best.iter_mut().zip(scores).for_each(|(best, score)| *best = if score > best { *score } else { *best });
            }
            let mut sums = [0.0_f32; LANES];
            for scores in &scores {
                for ((sum, score), best) in sums.iter_mut().zip(scores).zip(&best).take(samples.len()) {
                    let step = score - best;
                    if step > -104.0 {
                        *sum += if step == 0.0 { 1.0 } else { step.exp() };
                    }
                }
            }
            costs.extend(best.iter().zip(&sums).take(samples.len()).map(|(best, sum)| -(best + sum.ln())));
        }
        costs
    }

    #[inline(always)]
    fn scores(&self, part: usize, samples: &[[f32; 3]]) -> Lanes {
        let ([x, y, z], rows, offset) = (self.centers[part], self.rows[part], self.offsets[part]);
        let mut scores = [0.0; LANES];
        for (score, sample) in scores.iter_mut().zip(samples) {
            let step = [sample[0] - x, sample[1] - y, sample[2] - z];
            *score = offset - dot(step, rows.map(|row| dot(row, step))) / 2.0;
        }
        scores
    }
}

fn first_centers(samples: &[[f32; 3]]) -> [[f32; 3]; PARTS] {
    let mut sum = [0.0_f32; 3];
    for sample in samples {
        sum.iter_mut().zip(sample).for_each(|(sum, value)| *sum += value);
    }
    let mut centers = [sum.map(|sum| sum / samples.len() as f32); PARTS];
    let mut nearest = vec![f32::INFINITY; samples.len()];
    for part in 1..PARTS {
        let mut farthest = [f32::NEG_INFINITY; LANES];
        for (samples, nearest) in samples.chunks(LANES).zip(nearest.chunks_mut(LANES)) {
            for ((sample, nearest), farthest) in samples.iter().zip(nearest).zip(&mut farthest) {
                let length = squared(sample, &centers[part - 1]).sqrt();
                *nearest = if length < *nearest { length } else { *nearest };
                *farthest = if *nearest > *farthest { *nearest } else { *farthest };
            }
        }
        let reach = farthest.into_iter().fold(f32::NEG_INFINITY, f32::max);
        centers[part] = samples[nearest.iter().position(|&nearest| nearest == reach).unwrap_or(0)];
    }
    centers
}

#[inline(always)]
fn own(centers: &[[f32; 3]; PARTS], samples: &[[f32; 3]], owners: &mut [u32]) {
    let mut nearest = [f32::INFINITY; LANES];
    for (part, center) in centers.iter().enumerate() {
        for ((sample, owner), nearest) in samples.iter().zip(owners.iter_mut()).zip(&mut nearest) {
            let length = squared(sample, center);
            let is_nearer = length < *nearest;
            *nearest = if is_nearer { length } else { *nearest };
            *owner = if is_nearer { part as u32 } else { *owner };
        }
    }
}

#[inline(always)]
fn squared(first: &[f32; 3], second: &[f32; 3]) -> f32 {
    let step = [first[0] - second[0], first[1] - second[1], first[2] - second[2]];
    dot(step, step)
}

pub fn inverted(rows: [[f32; 3]; 3]) -> ([[f32; 3]; 3], f32) {
    let first = cross(rows[1], rows[2]);
    let size = dot(rows[0], first).max(1e-12);
    ([first, cross(rows[2], rows[0]), cross(rows[0], rows[1])].map(|row| row.map(|value| value / size)), size)
}

fn cross(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
}
