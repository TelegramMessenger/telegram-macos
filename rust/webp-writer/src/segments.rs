use crate::block::batch::Batch;
use crate::block::{Block, Quantizer};
use crate::coefficients::cost;
use crate::planes::Planes;
use crate::prediction::Edges;
use crate::share;
use crate::tables::{AC_STEPS, DC_STEPS};
use std::array;
use std::sync::atomic::{AtomicI32, Ordering::Relaxed};

#[derive(Clone, Copy, Default)]
pub struct Segment {
    contrast: i32,
    smoothness: i32,
    pub step: i32,
    pub filter: i32,
    pub strongest_edge: i32,
}

pub struct Quantizers {
    pub luma: Quantizer,
    pub averages: Quantizer,
    pub chroma: Quantizer,
    pub small_rate: i64,
    pub whole_rate: i64,
    pub chroma_rate: i64,
    pub mode_rate: i64,
    pub texture_weight: i64,
}

impl Segment {
    pub fn quantizers(&self, chroma_ac: i32) -> Quantizers {
        let ac = |step: i32| i32::from(AC_STEPS[step.clamp(0, 127) as usize]);
        let dc = |step: i32| i32::from(DC_STEPS[step as usize]);
        let luma = Quantizer::new(dc(self.step), ac(self.step), [96, 110], true);
        let averages = Quantizer::new(dc(self.step) * 2, (ac(self.step) * 155 / 100).max(8), [96, 108], false);
        let chroma = Quantizer::new(dc((self.step - 2).clamp(0, 117)), ac(self.step + chroma_ac), [110, 115], false);
        let (s, w, c) = (luma.average(), averages.average(), chroma.average());
        Quantizers {
            luma,
            averages,
            chroma,
            small_rate: ((3 * s * s) >> 7).max(1),
            whole_rate: 3 * w * w,
            chroma_rate: ((3 * c * c) >> 6).max(1),
            mode_rate: ((s * s) >> 7).max(1),
            texture_weight: ((50 * s) >> 5).max(1),
        }
    }
}

pub struct Tile<'a> {
    pub pixels: &'a [u8],
    pub width: usize,
    pub height: usize,
    pub x: usize,
    pub y: usize,
}

impl Tile<'_> {
    #[inline]
    fn pixel(&self, x: usize, y: usize) -> i32 {
        i32::from(self.pixels[y.min(self.height - 1) * self.width + x.min(self.width - 1)])
    }

    #[inline]
    pub fn block(&self, x: usize, y: usize) -> Block {
        let (x, y) = (self.x + x * 4, self.y + y * 4);
        if x + 4 <= self.width && y + 4 <= self.height {
            Block(array::from_fn(|j| {
                let i = (y + j) * self.width + x;
                let row = &self.pixels[i..i + 4];
                [row[0] as i32, row[1] as i32, row[2] as i32, row[3] as i32]
            }))
        } else {
            Block(array::from_fn(|j| array::from_fn(|i| self.pixel(x + i, y + j))))
        }
    }

    fn edges<const N: usize>(&self) -> Edges<N> {
        let (x, y) = (self.x.saturating_sub(1), self.y.saturating_sub(1));
        Edges {
            top: array::from_fn(|b| array::from_fn(|i| self.pixel(self.x + b * 4 + i, y))),
            left: array::from_fn(|b| array::from_fn(|i| self.pixel(x, self.y + b * 4 + i))),
            corner: self.pixel(x, y),
            has_top: self.y > 0,
            has_left: self.x > 0,
        }
    }
}

impl Planes {
    pub fn tiles(&self, column: usize, row: usize) -> (Tile<'_>, [Tile<'_>; 2]) {
        let luma = Tile { pixels: &self.luma, width: self.width, height: self.height, x: column * 16, y: row * 16 };
        let chroma = self.chroma.each_ref().map(|pixels| Tile {
            pixels,
            width: self.width.div_ceil(2),
            height: self.height.div_ceil(2),
            x: column * 8,
            y: row * 8,
        });
        (luma, chroma)
    }
}

fn busiest<const N: usize, const BLOCKS: usize, const TILES: usize>(tiles: &[Tile<'_>; TILES]) -> i32 {
    let mut histograms = [[0i32; 32]; 2];
    let edges = tiles.each_ref().map(Tile::edges::<N>);
    let averages = edges.each_ref().map(Edges::average);
    let blocks: [Block; BLOCKS] = array::from_fn(|i| tiles[i / (N * N)].block(i % N, i / N % N));
    let source = Batch::from_blocks(&blocks);
    for (mode, counts) in histograms.iter_mut().enumerate() {
        let predictions = array::from_fn(|i| {
            let t = i / (N * N);
            edges[t].predict(mode, averages[t], i % (N * N))
        });
        let residuals = source.residual(&Batch::from_blocks(&predictions));
        for &v in residuals.0.as_flattened().as_flattened() {
            counts[(v.unsigned_abs() >> 3).min(31) as usize] += 1;
        }
    }
    let mut largest = 0;
    for counts in histograms {
        let most = counts.iter().copied().max().unwrap_or(0);
        if most > 1 {
            let last = counts.iter().rposition(|&n| n > 0).unwrap_or(1);
            largest = largest.max(510 * last as i32 / most)
        }
    }
    largest
}

pub struct Segments {
    pub parts: [Segment; 4],
    pub used: usize,
    pub map: Vec<u8>,
    pub probabilities: [u8; 3],
    pub chroma_ac: i32,
}

impl Segments {
    pub fn analyze(planes: &Planes, workers: usize) -> Self {
        let columns = planes.width.div_ceil(16);
        let mut map = vec![0; columns * planes.height.div_ceil(16)];
        let chroma = AtomicI32::new(0);
        let workers = workers.min(map.len() / 512).max(1);
        share::each(workers, map.chunks_mut(columns).enumerate(), |(row, activities)| {
            for (column, activity) in activities.iter_mut().enumerate() {
                let (y, uv) = planes.tiles(column, row);
                let l = busiest::<4, 16, 1>(&[y]);
                let c = busiest::<2, 8, 2>(&uv);
                *activity = (255 - ((3 * l + c + 2) >> 2)).clamp(0, 255) as u8;
                chroma.fetch_add(c, Relaxed);
            }
        });
        let mut histogram = [0i64; 256];
        for &activity in &map {
            histogram[activity as usize] += 1;
        }
        let chroma_ac = ((chroma.into_inner() / map.len() as i32 - 64) * 10 / 70 * 50 / 100).clamp(-4, 6);
        let parts = assign(&histogram, &mut map);
        Self { parts, used: 4, map, probabilities: [255; 3], chroma_ac }
    }

    pub fn prepare(&mut self, quality: f64) -> i64 {
        let compression = if quality < 0.75 { quality * (2. / 3.) } else { 2. * quality - 1. };
        let compression = compression.powf(1. / 3.);
        for part in &mut self.parts[..self.used] {
            let exponent = 1. - 0.9 * 50. / 100. / 128. * f64::from(part.contrast);
            part.step = ((127. * (1. - compression.powf(exponent))) as i32).clamp(0, 127);
        }
        let first = self.parts[0].step;
        for (i, part) in self.parts.iter_mut().enumerate() {
            if i >= self.used {
                part.step = first
            }
            let strength = (i32::from(AC_STEPS[part.step as usize]) >> 2).min(63) * 300 / (256 + part.smoothness);
            part.filter = if strength < 2 { 0 } else { strength.min(63) };
            part.strongest_edge = 0;
        }
        let mut owners = [0; 4];
        let mut kept = 0;
        for (i, owner) in owners.iter_mut().enumerate().take(self.used) {
            let part = self.parts[i];
            if let Some(j) = self.parts[..kept].iter().position(|p| p.step == part.step && p.filter == part.filter) {
                *owner = j as u8;
            } else {
                *owner = kept as u8;
                self.parts[kept] = part;
                kept += 1;
            }
        }
        if kept < self.used {
            for entry in &mut self.map {
                *entry = owners[*entry as usize]
            }
            let last = self.parts[kept - 1];
            self.parts[kept..self.used].fill(last);
            self.used = kept;
        }
        self.count()
    }

    pub fn mapped(&self) -> bool {
        self.used > 1 && self.probabilities != [255; 3]
    }

    fn count(&mut self) -> i64 {
        if self.used == 1 {
            return 0;
        }
        let mut counts = [0i64; 4];
        for &id in &self.map {
            counts[id as usize] += 1
        }
        let probability = |zeros: i64, ones: i64| {
            let total = zeros + ones;
            if total == 0 { 255 } else { ((255 * zeros + total / 2) / total) as u8 }
        };
        let [a, b, c, d] = counts;
        self.probabilities = [probability(a + b, c + d), probability(a, b), probability(c, d)];
        if !self.mapped() {
            self.map.fill(0)
        }
        counts
            .iter()
            .enumerate()
            .map(|(i, n)| n * (cost(i > 1, self.probabilities[0]) + cost(i & 1 == 1, self.probabilities[1 + i / 2])))
            .sum()
    }
}

fn assign(histogram: &[i64; 256], map: &mut [u8]) -> [Segment; 4] {
    let low = histogram.iter().position(|&n| n > 0).unwrap_or(0);
    let high = histogram.iter().rposition(|&n| n > 0).unwrap_or(0);
    let mut centers: [i64; 4] = array::from_fn(|i| (low + (2 * i + 1) * (high - low) / 8) as i64);
    let mut owners = [0; 256];
    let mut average = 0;
    for _ in 0..6 {
        let mut weights = [0; 4];
        let mut sums = [0; 4];
        let mut owner = 0;
        for i in low..=high {
            if histogram[i] == 0 {
                continue;
            }
            let value = i as i64;
            while owner < 3 && (value - centers[owner + 1]).abs() < (value - centers[owner]).abs() {
                owner += 1
            }
            owners[i] = owner as u8;
            sums[owner] += value * histogram[i];
            weights[owner] += histogram[i];
        }
        let mut moved = 0;
        let mut sum = 0;
        for i in 0..4 {
            if weights[i] > 0 {
                let center = (sums[i] + weights[i] / 2) / weights[i];
                moved += (centers[i] - center).abs();
                centers[i] = center;
                sum += center * weights[i];
            }
        }
        let total = map.len() as i64;
        average = (sum + total / 2) / total;
        if moved < 5 {
            break;
        }
    }
    for id in map {
        *id = owners[*id as usize]
    }
    let least = centers.into_iter().min().unwrap_or(0);
    let range = (centers.into_iter().max().unwrap_or(0) - least).max(1);
    centers.map(|center| Segment {
        contrast: (255 * (center - average) / range).clamp(-127, 127) as i32,
        smoothness: (255 * (center - least) / range).clamp(0, 255) as i32,
        ..Segment::default()
    })
}
