use crate::Stop;
use crate::grid::Grid;
use crate::number::exp;
use crate::patches::Patches;
use crate::picture::distance;

const BACKGROUND_WEIGHT: f32 = 1.5;
const REACH: f32 = 0.25;
const MIDDLE: (f32, f32) = (0.8, 0.3);
const POINT: (f32, f32) = (0.7, 0.22);
const ROUNDS: usize = 120;
const LEVELS: usize = 64;
pub const PARTS: usize = 4;

pub struct Prepared {
    patches: Patches,
    colors: Vec<f32>,
    spread: f32,
    edges: Vec<u32>,
    adj: Vec<(u32, f32)>,
    starts: Vec<usize>,
}

impl Prepared {
    pub fn paths_part(&self, part: usize, stop: Stop) -> Option<Vec<f32>> {
        let count = self.patches.count();
        let start_col = part * count / PARTS;
        let end_col = (part + 1) * count / PARTS;
        let width = end_col - start_col;
        let mut distances = vec![f32::INFINITY; count * width];
        let mut changed = vec![0_u32; count];
        for (place, patch) in (start_col..end_col).enumerate() {
            distances[patch * width + place] = 0.0;
            changed[patch] = 1;
        }
        let (mut seen, mut time) = (vec![0_u32; count], 1_u32);
        let mut sweep = |order: &mut dyn Iterator<Item = usize>| -> Option<bool> {
            let mut any_changed = false;
            for patch in order {
                if patch & 31 == 0 && stop() {
                    return None;
                }
                time += 1;
                let since = std::mem::replace(&mut seen[patch], time);
                let patch_start = patch * width;
                for &(other, length) in &self.adj[self.starts[patch]..self.starts[patch + 1]] {
                    let other = other as usize;
                    if changed[other] <= since {
                        continue;
                    }
                    let other_start = other * width;
                    let [own, from] = distances
                        .get_disjoint_mut([patch_start..patch_start + width, other_start..other_start + width])
                        .ok()?;
                    if shorten(own, from, length) {
                        changed[patch] = time;
                        any_changed = true;
                    }
                }
            }
            Some(any_changed)
        };
        loop {
            if !sweep(&mut (0..count))? || !sweep(&mut (0..count).rev())? {
                return Some(distances);
            }
        }
    }
}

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
    pub fn prepare(patches: Patches) -> Prepared {
        let count = patches.count();
        let mut colors = vec![0.0_f32; count * count];
        for first in 0..count {
            let color = patches.colors[first];
            let row = first * count;
            for second in first + 1..count {
                let d = distance(color, patches.colors[second]);
                colors[row + second] = d;
                colors[second * count + first] = d;
            }
        }
        let nearest = patches.neighbors.iter().enumerate().map(|(patch, others)| {
            let colors = &colors[patch * count..][..count];
            others.iter().map(|&other| colors[other as usize]).reduce(f32::min).unwrap_or(0.0)
        });
        let slack = nearest.fold(0.0_f32, |sum, nearest| sum + nearest) / count.max(1) as f32;
        let spread = (slack * 2.5).clamp(5.0, 10.0);
        let edges: Vec<u32> = (0..count as u32).filter(|&patch| patches.is_edge[patch as usize]).collect();
        let mut adj = Vec::with_capacity(count * 8 + edges.len() * edges.len());
        let mut starts = Vec::with_capacity(count + 1);
        let mut seen_adj = vec![usize::MAX; count];
        starts.push(0);
        for patch in 0..count {
            seen_adj[patch] = patch;
            let row = &colors[patch * count..][..count];
            for &other in &patches.neighbors[patch] {
                let other_idx = other as usize;
                if seen_adj[other_idx] != patch {
                    seen_adj[other_idx] = patch;
                    adj.push((other, (row[other_idx] - slack).max(0.0)));
                }
            }
            if patches.is_edge[patch] {
                for &other in &edges {
                    let other_idx = other as usize;
                    if seen_adj[other_idx] != patch {
                        seen_adj[other_idx] = patch;
                        adj.push((other, (row[other_idx] - slack).max(0.0)));
                    }
                }
            }
            starts.push(adj.len());
        }
        Prepared { patches, colors, spread, edges, adj, starts }
    }

    pub fn finish(prepared: Prepared, parts: &[Vec<f32>; PARTS], clear: &[bool]) -> Self {
        let Prepared { patches, mut colors, spread, edges, .. } = prepared;
        let count = patches.count();
        let mut distances = Vec::with_capacity(count * count);
        for patch in 0..count {
            for part in parts {
                let width = part.len() / count;
                distances.extend_from_slice(&part[patch * width..][..width]);
            }
        }
        let mut hidden = vec![0_u32; count];
        for (&label, _) in patches.labels.iter().zip(clear).filter(|(_, is_clear)| **is_clear) {
            hidden[label as usize] += 1;
        }
        let is_hidden: Vec<bool> = hidden.iter().zip(&patches.sizes).map(|(hidden, size)| hidden * 2 > *size).collect();
        let background = background(&patches, &distances, spread, &is_hidden);
        let (links, ends) = links(&patches, &colors, &edges, spread);
        let contrast = contrast(&patches, &mut colors, &background);
        Self { patches, distances, spread, is_hidden, background, contrast, links, ends }
    }

    pub fn labels(&self) -> &[u32] {
        &self.patches.labels
    }

    pub fn values(&self, at: Option<usize>) -> Vec<f32> {
        let Grid { width, height } = self.patches.grid;
        let side = width.max(height);
        let mut contrast = self.contrast.clone();
        if let Some(index) = at {
            let scale = 2.0 * (self.spread * 2.0) * (self.spread * 2.0);
            for (contrast, from) in contrast.iter_mut().zip(self.from(index)) {
                *contrast *= 0.35 + 0.65 * exp(-from * from / scale);
            }
        }
        let (middle, (share, reach)) = match at {
            Some(index) => ([index % width, index / width].map(|value| value as f32 / side as f32), POINT),
            None => ([width, height].map(|value| value as f32 / (2 * side) as f32), MIDDLE),
        };
        let reach_scale = 2.0 * reach * reach;
        for (contrast, center) in contrast.iter_mut().zip(&self.patches.centers) {
            *contrast *= 1.0 - share + share * exp(-square(*center, middle) / reach_scale);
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
        let spread = self.spread * 1.5;
        let scale = 2.0 * spread * spread;
        self.from(index).map(|distance| exp(-distance * distance / scale)).collect()
    }

    fn from(&self, index: usize) -> impl Iterator<Item = f32> + '_ {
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
    let scale = 2.0 * spread * spread;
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
        let row = &colors[patch * count..][..count];
        for (other, _) in reach.iter().enumerate().filter(|(_, reach)| **reach == patch) {
            let d = row[other];
            links.push((other as u32, exp(-d * d / scale) + 0.1));
        }
        ends.push(links.len());
    }
    (links, ends)
}

#[inline(always)]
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
    let scale = 2.0 * spread * spread;
    let (mut area, mut border) = (vec![0.0_f32; count], vec![0.0_f32; count]);
    for (distances, &is_edge) in distances.chunks_exact(count).zip(&patches.is_edge) {
        if is_edge {
            for ((area, border), &distance) in area.iter_mut().zip(&mut border).zip(distances) {
                let near = exp(-distance * distance / scale);
                *area += near;
                *border += near;
            }
        } else {
            for (area, &distance) in area.iter_mut().zip(distances) {
                *area += exp(-distance * distance / scale);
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

fn contrast(patches: &Patches, colors: &mut [f32], background: &[f32]) -> Vec<f32> {
    let count = patches.count();
    let scale = 2.0 * REACH * REACH;
    for i in 0..count {
        let center = patches.centers[i];
        let row = i * count;
        for j in i + 1..count {
            let weight = exp(-square(center, patches.centers[j]) / scale);
            colors[row + j] *= weight;
            colors[j * count + i] *= weight;
        }
    }
    let mut contrast = vec![0.0_f32; count];
    for (other, &background) in background.iter().enumerate() {
        let weighted = &colors[other * count..][..count];
        for (contrast, &weighted) in contrast.iter_mut().zip(weighted) {
            *contrast += weighted * background;
        }
    }
    contrast
}
