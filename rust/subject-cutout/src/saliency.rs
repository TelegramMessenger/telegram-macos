use crate::Stop;
use crate::grid::Grid;
use crate::number::exp;
use crate::patches::Patches;
use crate::picture::distance;
use crate::work;
use std::ops::Range;

const BACKGROUND_WEIGHT: f32 = 1.5;
const REACH: f32 = 0.25;
const MIDDLE: (f32, f32) = (0.8, 0.3);
const POINT: (f32, f32) = (0.7, 0.22);
const ROUNDS: usize = 120;
const LEVELS: usize = 64;
const PARTS: usize = 4;

pub struct Saliency {
    patches: Patches,
    distances: Vec<f32>,
    spread: f32,
    is_hidden: Vec<bool>,
    background: Vec<f32>,
    contrast: Vec<f32>,
    links: Vec<(u32, f32)>,
    ends: Vec<usize>,
}

impl Saliency {
    pub fn new(patches: Patches, clear: &[bool], stop: Stop) -> Option<Self> {
        let count = patches.count();
        let colors: Vec<f32> = (patches.colors.iter())
            .flat_map(|&first| patches.colors.iter().map(move |&second| distance(first, second)))
            .collect();
        let nearest = patches.neighbors.iter().enumerate().map(|(patch, others)| {
            let colors = &colors[patch * count..][..count];
            others.iter().map(|&other| colors[other as usize]).reduce(f32::min).unwrap_or(0.0)
        });
        let slack = nearest.fold(0.0_f32, |sum, nearest| sum + nearest) / count.max(1) as f32;
        let spread = (slack * 2.5).clamp(5.0, 10.0);
        let edges: Vec<u32> = (0..count as u32).filter(|&patch| patches.is_edge[patch as usize]).collect();
        let distances = paths(&patches, &colors, slack, &edges, stop)?;
        let mut hidden = vec![0_u32; count];
        for (&label, _) in patches.labels.iter().zip(clear).filter(|(_, is_clear)| **is_clear) {
            hidden[label as usize] += 1;
        }
        let is_hidden: Vec<bool> = hidden.iter().zip(&patches.sizes).map(|(hidden, size)| hidden * 2 > *size).collect();
        let background = background(&patches, &distances, spread, &is_hidden);
        let contrast = contrast(&patches, &colors, &background);
        let (links, ends) = links(&patches, &colors, &edges, spread);
        Some(Self { patches, distances, spread, is_hidden, background, contrast, links, ends })
    }

    pub fn labels(&self) -> &[u32] {
        &self.patches.labels
    }

    pub fn values(&self, at: Option<usize>) -> Vec<f32> {
        let Grid { width, height } = self.patches.grid;
        let side = width.max(height);
        let mut contrast = self.contrast.clone();
        if let Some(index) = at {
            for (contrast, from) in contrast.iter_mut().zip(self.from(index)) {
                *contrast *= 0.35 + 0.65 * falloff(from, self.spread * 2.0);
            }
        }
        let (middle, (share, reach)) = match at {
            Some(index) => ([index % width, index / width].map(|value| value as f32 / side as f32), POINT),
            None => ([width, height].map(|value| value as f32 / (2 * side) as f32), MIDDLE),
        };
        for (contrast, center) in contrast.iter_mut().zip(&self.patches.centers) {
            *contrast *= 1.0 - share + share * exp(-square(*center, middle) / (2.0 * reach * reach));
        }
        spread_out(&mut contrast);
        let threshold = threshold(&contrast);
        for (value, &is_hidden) in contrast.iter_mut().zip(&self.is_hidden) {
            if is_hidden || *value < threshold {
                *value = 0.0;
            }
        }
        self.solved(contrast)
    }

    pub fn near(&self, index: usize) -> Vec<f32> {
        self.from(index).map(|distance| falloff(distance, self.spread * 1.5)).collect()
    }

    fn from(&self, index: usize) -> impl Iterator<Item = f32> {
        let patch = self.patches.labels[index] as usize;
        self.distances.iter().skip(patch).step_by(self.patches.count()).copied()
    }

    fn solved(&self, foreground: Vec<f32>) -> Vec<f32> {
        let mut start = 0;
        let bottoms: Vec<f32> = (foreground.iter().zip(&self.background).zip(&self.ends))
            .map(|((foreground, background), &end)| {
                let near = &self.links[std::mem::replace(&mut start, end)..end];
                near.iter().fold(foreground + background * BACKGROUND_WEIGHT, |bottom, (_, weight)| bottom + weight)
            })
            .collect();
        let mut values = foreground.clone();
        for _ in 0..ROUNDS {
            let (mut start, mut is_same) = (0, true);
            for (patch, (&end, &bottom)) in self.ends.iter().zip(&bottoms).enumerate() {
                let near = self.links[start..end].iter();
                let top = near.fold(foreground[patch], |top, &(other, weight)| top + weight * values[other as usize]);
                start = end;
                if bottom > 0.0 {
                    let value = top / bottom;
                    is_same &= value == values[patch];
                    values[patch] = value;
                }
            }
            if is_same {
                break;
            }
        }
        spread_out(&mut values);
        values
    }
}

fn links(patches: &Patches, colors: &[f32], edges: &[u32], spread: f32) -> (Vec<(u32, f32)>, Vec<usize>) {
    let count = patches.count();
    let (mut links, mut ends) = (Vec::new(), Vec::with_capacity(count));
    let mut reach = vec![usize::MAX; count];
    for (patch, near) in patches.neighbors.iter().enumerate() {
        for &other in near.iter().chain(near.iter().flat_map(|&near| &patches.neighbors[near as usize])) {
            reach[other as usize] = patch;
        }
        if patches.is_edge[patch] {
            edges.iter().for_each(|&other| reach[other as usize] = patch);
        }
        reach[patch] = usize::MAX;
        for (other, _) in reach.iter().enumerate().filter(|(_, reach)| **reach == patch) {
            links.push((other as u32, falloff(colors[patch * count + other], spread) + 0.1));
        }
        ends.push(links.len());
    }
    (links, ends)
}

fn falloff(distance: f32, spread: f32) -> f32 {
    exp(-distance * distance / (2.0 * spread * spread))
}

fn square(first: [f32; 2], second: [f32; 2]) -> f32 {
    let (x, y) = (first[0] - second[0], first[1] - second[1]);
    x * x + y * y
}

fn spread_out(values: &mut [f32]) {
    let low = values.iter().copied().reduce(f32::min).unwrap_or(0.0);
    let range = (values.iter().copied().reduce(f32::max).unwrap_or(0.0) - low).max(1e-6);
    values.iter_mut().for_each(|value| *value = (*value - low) / range);
}

pub fn threshold(values: &[f32]) -> f32 {
    let mut counts = [0_u32; LEVELS];
    for value in values {
        counts[((value * 63.0) as usize).min(LEVELS - 1)] += 1;
    }
    let counts = counts.map(|count| count as f32);
    let total = values.len() as f32;
    let sum = counts.iter().enumerate().fold(0.0_f32, |sum, (level, count)| sum + level as f32 * count);
    let (mut below, mut below_sum, mut best) = (0.0_f32, 0.0_f32, (0.0_f32, 0_usize));
    for (level, count) in counts.iter().enumerate() {
        below += count;
        below_sum += level as f32 * count;
        if below > 0.0 && below < total {
            let step = below_sum / below - (sum - below_sum) / (total - below);
            let score = below * (total - below) * step * step;
            if score > best.0 {
                best = (score, level);
            }
        }
    }
    (best.1 as f32 + 0.5) / 63.0
}

fn paths(patches: &Patches, colors: &[f32], slack: f32, edges: &[u32], stop: Stop) -> Option<Vec<f32>> {
    let count = patches.count();
    let mut parts = [const { None }; PARTS];
    work::each(parts.iter_mut().enumerate(), |(part, distances)| {
        let columns = part * count / PARTS..(part + 1) * count / PARTS;
        *distances = paths_to(columns, patches, colors, slack, edges, stop);
    });
    let mut distances = Vec::with_capacity(count * count);
    let parts = parts.into_iter().collect::<Option<Vec<_>>>()?;
    for patch in 0..count {
        for part in &parts {
            let width = part.len() / count;
            distances.extend_from_slice(&part[patch * width..][..width]);
        }
    }
    Some(distances)
}

fn paths_to(
    columns: Range<usize>,
    patches: &Patches,
    colors: &[f32],
    slack: f32,
    edges: &[u32],
    stop: Stop,
) -> Option<Vec<f32>> {
    let (count, width) = (patches.count(), columns.len());
    let mut distances = vec![f32::INFINITY; count * width];
    for (place, patch) in columns.enumerate() {
        distances[patch * width + place] = 0.0;
    }
    let (mut changed, mut seen, mut time) = (vec![1_u32; count], vec![0_u32; count], 1);
    loop {
        let before = time;
        for patch in (0..count).chain((0..count).rev()) {
            if stop() {
                return None;
            }
            time += 1;
            let since = std::mem::replace(&mut seen[patch], time);
            let far = if patches.is_edge[patch] { edges } else { &[] };
            for &other in patches.neighbors[patch].iter().chain(far) {
                let other = other as usize;
                if changed[other] <= since || other == patch {
                    continue;
                }
                let length = (colors[patch * count + other] - slack).max(0.0);
                let [own, from] = distances
                    .get_disjoint_mut([patch * width..(patch + 1) * width, other * width..(other + 1) * width])
                    .ok()?;
                if shorten(own, from, length) {
                    changed[patch] = time;
                }
            }
        }
        if changed.iter().all(|&changed| changed <= before) {
            return Some(distances);
        }
    }
}

fn shorten(own: &mut [f32], from: &[f32], length: f32) -> bool {
    let mut is_shorter = 0_u32;
    for (own, from) in own.iter_mut().zip(from) {
        let next = from + length;
        is_shorter |= u32::from(next < *own);
        *own = if next < *own { next } else { *own };
    }
    is_shorter != 0
}

fn background(patches: &Patches, distances: &[f32], spread: f32, is_hidden: &[bool]) -> Vec<f32> {
    let count = patches.count();
    let (mut area, mut border) = (vec![0.0_f32; count], vec![0.0_f32; count]);
    for (distances, &is_edge) in distances.chunks_exact(count).zip(&patches.is_edge) {
        for ((area, border), &distance) in area.iter_mut().zip(&mut border).zip(distances) {
            let near = falloff(distance, spread);
            *area += near;
            if is_edge {
                *border += near;
            }
        }
    }
    (0..count)
        .map(|patch| {
            if is_hidden[patch] {
                return 1.0;
            }
            let contact = border[patch] / area[patch].sqrt();
            1.0 - exp(-contact * contact / 2.0)
        })
        .collect()
}

fn contrast(patches: &Patches, colors: &[f32], background: &[f32]) -> Vec<f32> {
    let count = patches.count();
    let mut contrast = vec![0.0_f32; count];
    for (other, &background) in background.iter().enumerate() {
        let (center, colors) = (patches.centers[other], &colors[other * count..][..count]);
        for ((contrast, own), color) in contrast.iter_mut().zip(&patches.centers).zip(colors) {
            *contrast += color * exp(-square(*own, center) / (2.0 * REACH * REACH)) * background;
        }
    }
    contrast
}
