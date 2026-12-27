use std::collections::HashMap;
use std::sync::Arc;

use crate::{Ink, ink_to_rgba, limited, swift_max_f64, swift_min_f64, thread_count, valid_rgba_layout};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct TileKey {
    pub owner: usize,
    pub column: i64,
    pub row: i64,
}

#[derive(Default)]
pub struct Tiles {
    tiles: HashMap<TileKey, Arc<[Ink]>>,
    order: Vec<TileKey>,
    next: usize,
    owners: usize,
    pub failed: bool,
}

impl Tiles {
    pub const LIMIT: usize = 128;

    pub fn new() -> Self {
        Self::default()
    }

    pub fn owner(&mut self) -> usize {
        self.owners += 1;
        self.owners
    }

    pub fn tile(&mut self, key: TileKey, make: impl FnOnce(&mut bool) -> Option<Vec<Ink>>) -> Option<Arc<[Ink]>> {
        if let Some(tile) = self.tiles.get(&key) {
            return Some(Arc::clone(tile));
        }
        if self.failed {
            return None;
        }
        let mut failed = self.failed;
        let built = make(&mut failed);
        self.failed = failed;
        let Some(tile_vec) = built else {
            self.failed = true;
            return None;
        };
        let tile: Arc<[Ink]> = Arc::from(tile_vec);
        if self.order.len() < Self::LIMIT {
            self.order.push(key);
        } else {
            let evicted = self.order[self.next];
            self.tiles.remove(&evicted);
            self.order[self.next] = key;
            self.next = (self.next + 1) % Self::LIMIT;
        }
        self.tiles.insert(key, Arc::clone(&tile));
        Some(tile)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct ReductionAxis {
    pub scale: f64,
    pub offset: f64,
    pub lower: f64,
    pub upper: f64,
    pub filters: bool,
    pub cells_low: i64,
    pub cells_high: i64,
    count: i64,
    shift: f64,
    last: f64,
}

impl ReductionAxis {
    pub const LONGEST: f64 = 65_536.0;
    const LIMIT: f64 = 1_099_511_627_776.0;

    pub fn new(lower: f64, upper: f64, scale: f64, offset: f64, filters: bool) -> Option<Self> {
        let low = (lower * scale + offset).floor();
        let high = (upper * scale + offset).ceil() - 1.0;
        if !(scale > 0.0) || !(upper > lower) || ![lower, upper, low, high].iter().all(|v| v.abs() <= Self::LIMIT) {
            return None;
        }
        let count = ((upper - lower - 1e-6).ceil() as i64).max(1);
        let cells_low = low as i64;
        let cells_high = (high as i64).max(cells_low);
        let shift = (offset - 0.5) - cells_low as f64;
        let last = (cells_high - cells_low) as f64;
        Some(Self { scale, offset, lower, upper, filters, cells_low, cells_high, count, shift, last })
    }

    #[inline(always)]
    fn reach(&self) -> f64 {
        3.0 / self.scale
    }

    #[inline(always)]
    fn position(&self, cell: i64) -> f64 {
        ((cell as f64 + 0.5) - self.offset) / self.scale
    }

    #[inline(always)]
    fn limited_index(&self, index: i64) -> i64 {
        index.clamp(0, self.count - 1)
    }

    pub fn place(&self, index: i64) -> f64 {
        let margin = swift_min_f64(1e-3, (self.upper - self.lower) / 4.0);
        let raw = if self.filters { self.lower + index as f64 + 0.5 } else { self.position(index) };
        swift_min_f64(self.upper - margin, swift_max_f64(self.lower + margin, raw))
    }

    pub fn cell(&self, value: f64) -> (i64, f32) {
        let u = swift_min_f64(self.last, swift_max_f64(0.0, value * self.scale + self.shift));
        let cell = (u + 1e-6) as i64;
        let part = u - cell as f64;
        (self.cells_low + cell, if part < 1e-6 { 0.0 } else { part as f32 })
    }

    pub fn span(&self, low: i64, high: i64) -> (f64, f64) {
        let cell_count = (high - low + 1).max(0) as f64;
        if !self.filters {
            return (cell_count, cell_count);
        }
        let samples =
            swift_min_f64(((self.position(high) - self.position(low)) + 2.0 * self.reach()) + 2.0, self.count as f64);
        (samples, (2.0 * self.reach() + 1.0) * cell_count)
    }

    pub fn weights(&self, cell: i64) -> (i64, Vec<f32>) {
        if !self.filters {
            return (cell, vec![1.0]);
        }
        let center = self.position(cell) - self.lower;
        let start = ((center - self.reach()) - 0.5).ceil() as i64;
        let end = ((center + self.reach()) - 0.5).floor() as i64;
        if start > end {
            return (self.limited_index(start), vec![1.0]);
        }
        let first = self.limited_index(start);
        let last = self.limited_index(end);
        let len = (last - first + 1).max(1) as usize;
        let mut values = vec![0.0_f64; len];
        for index in start..=end {
            let x = (((index as f64 + 0.5) - center) * self.scale) * std::f64::consts::PI;
            let weight = if x.abs() < 1e-9 { 1.0 } else { ((3.0 * x.sin()) * (x / 3.0).sin()) / (x * x) };
            let slot = (self.limited_index(index) - first) as usize;
            values[slot] += weight;
        }
        let sum = values.iter().copied().fold(0.0_f64, |acc, v| acc + v);
        (first, values.into_iter().map(|v| (v / sum) as f32).collect())
    }
}

type Weights = (i64, Vec<f32>);

struct Group {
    starts: [usize; 4],
    taps: Vec<[f32; 4]>,
}

pub struct TilePlan {
    pub work: usize,
    pub first: i64,
    pub end: i64,
    pub bottom: i64,
    pub top: i64,
    pub centers: Vec<f64>,
    pub ys: Vec<f64>,
}

pub struct Reduction {
    pub x: ReductionAxis,
    pub y: ReductionAxis,
    linear: bool,
    cost: usize,
    owner: usize,
    column_weights: HashMap<i64, Vec<Weights>>,
    row_weights: HashMap<i64, Vec<Weights>>,
    pixels: Option<Arc<[Ink]>>,
    column: i64,
    row: i64,
    last_y: f64,
    bottom: i64,
    dy: f32,
    scratch_line: Vec<Ink>,
    scratch_reduced: Vec<Ink>,
    scratch_centers: Vec<f64>,
}

impl Reduction {
    const SIDE: i64 = 64;
    const STRIDE: usize = 68;
    const BATCH: usize = 32;
    pub const SCALE: f32 = 255.0;

    pub fn new(x: ReductionAxis, y: ReductionAxis, linear: bool, cost: usize, tiles: &mut Tiles) -> Self {
        Self {
            x,
            y,
            linear,
            cost,
            owner: tiles.owner(),
            column_weights: HashMap::new(),
            row_weights: HashMap::new(),
            pixels: None,
            column: 0,
            row: 0,
            last_y: f64::NAN,
            bottom: 0,
            dy: 0.0,
            scratch_line: Vec::new(),
            scratch_reduced: Vec::new(),
            scratch_centers: Vec::new(),
        }
    }

    pub fn sample(
        &mut self,
        px: f64,
        py: f64,
        tiles: &mut Tiles,
        reserve: &mut impl FnMut(usize) -> bool,
        source: &mut impl FnMut(f64, f64, &mut bool) -> Ink,
        read_row: Option<&mut dyn FnMut(i64, i64, &mut [Ink])>,
    ) -> Ink {
        if !(px >= self.x.lower && px < self.x.upper && py >= self.y.lower && py < self.y.upper) {
            return [0.0; 4];
        }
        if py != self.last_y {
            self.last_y = py;
            let (bottom, dy) = self.y.cell(py);
            self.bottom = bottom;
            self.dy = dy;
        }
        let (left, dx) = self.x.cell(px);
        let column = left >> 6;
        let row = self.bottom >> 6;
        if self.column != column || self.row != row || self.pixels.is_none() {
            let key = TileKey { owner: self.owner, column, row };
            let use_read_row = if self.x.filters && self.y.filters { read_row } else { None };
            let built = if let Some(cached) = tiles.tiles.get(&key) {
                Some(Arc::clone(cached))
            } else if tiles.failed {
                None
            } else {
                let mut failed = tiles.failed;
                let made = self.build(column, row, &mut failed, reserve, source, use_read_row);
                tiles.failed = failed;
                match made {
                    Some(vec) => {
                        let arc: Arc<[Ink]> = Arc::from(vec);
                        if tiles.order.len() < Tiles::LIMIT {
                            tiles.order.push(key);
                        } else {
                            let evicted = tiles.order[tiles.next];
                            tiles.tiles.remove(&evicted);
                            tiles.order[tiles.next] = key;
                            tiles.next = (tiles.next + 1) % Tiles::LIMIT;
                        }
                        tiles.tiles.insert(key, Arc::clone(&arc));
                        Some(arc)
                    }
                    None => {
                        tiles.failed = true;
                        None
                    }
                }
            };
            let Some(tile) = built else { return [0.0; 4] };
            self.column = column;
            self.row = row;
            self.pixels = Some(tile);
        }
        let Some(tile) = self.pixels.as_deref() else { return [0.0; 4] };
        let at = (self.bottom & 63) as usize * Self::STRIDE + (left & 63) as usize;
        let a = tile[at];
        if dx == 0.0 && self.dy == 0.0 {
            return a;
        }
        let b = tile[at + 1];
        let c = tile[at + Self::STRIDE];
        let d = tile[at + Self::STRIDE + 1];
        let dy = self.dy;
        let mut out = [0.0f32; 4];
        for i in 0..4 {
            let lo = a[i] + (b[i] - a[i]) * dx;
            let hi = c[i] + (d[i] - c[i]) * dx;
            out[i] = lo + (hi - lo) * dy;
        }
        out
    }

    fn get_weights(axis: ReductionAxis, low: i64, high: i64, known: &mut HashMap<i64, Vec<Weights>>) -> Vec<Weights> {
        if let Some(weights) = known.get(&low) {
            return weights.clone();
        }
        let weights: Vec<Weights> = (low..=high).map(|cell| axis.weights(cell)).collect();
        if known.len() < 256 && weights.iter().all(|w| w.1.len() <= 64) {
            known.insert(low, weights.clone());
        }
        weights
    }

    fn build(
        &mut self,
        column: i64,
        row: i64,
        failed: &mut bool,
        reserve: &mut impl FnMut(usize) -> bool,
        source: &mut impl FnMut(f64, f64, &mut bool) -> Ink,
        mut read_row: Option<&mut dyn FnMut(i64, i64, &mut [Ink])>,
    ) -> Option<Vec<Ink>> {
        let part = |axis: ReductionAxis, start: i64| -> Option<(i64, i64)> {
            let lo = axis.cells_low.max(start);
            let hi = axis.cells_high.min(start + Self::SIDE);
            if lo <= hi { Some((lo, hi)) } else { None }
        };
        let (across_lo, across_hi) = part(self.x, column * Self::SIDE)?;
        let (down_lo, down_hi) = part(self.y, row * Self::SIDE)?;
        let (wide_samples, wide_taps) = self.x.span(across_lo, across_hi);
        let (high_samples, high_taps) = self.y.span(down_lo, down_hi);
        let across_count = (across_hi - across_lo + 1) as f64;
        let work = wide_samples * high_samples * self.cost as f64
            + (wide_taps * high_samples + high_taps * across_count) / 8.0;
        let longest =
            swift_max_f64(swift_max_f64(wide_samples, high_samples), swift_max_f64(wide_taps / 64.0, high_taps / 64.0));
        if longest > ReductionAxis::LONGEST || !(work < 1e12) || work < 0.0 || !reserve(work as usize) {
            return None;
        }
        let columns = Self::get_weights(self.x, across_lo, across_hi, &mut self.column_weights);
        let rows = Self::get_weights(self.y, down_lo, down_hi, &mut self.row_weights);
        let first = columns.iter().map(|w| w.0).min()?;
        let end = columns.iter().map(|w| w.0 + w.1.len() as i64).max()?;
        let bottom = rows.iter().map(|w| w.0).min()?;
        let top = rows.iter().map(|w| w.0 + w.1.len() as i64).max()?;
        let left = (across_lo - column * Self::SIDE) as usize;
        let under = (down_lo - row * Self::SIDE) as usize;
        let line_len = (end - first) as usize;
        let groups: Vec<Group> = columns.chunks(4).map(|chunk| Self::make_group(chunk, first, line_len)).collect();
        self.scratch_centers.clear();
        self.scratch_centers.extend((first..end).map(|idx| self.x.place(idx)));
        let width = groups.len() * 4;
        self.scratch_line.resize(line_len, [0.0; 4]);
        self.scratch_reduced.resize(width * Self::BATCH, [0.0; 4]);
        let mut output = vec![[0.0f32; 4]; Self::STRIDE * (Self::SIDE as usize + 1)];
        for index in bottom..top {
            if let Some(rr) = read_row.as_deref_mut() {
                rr(first, index, &mut self.scratch_line);
            } else {
                let height = self.y.place(index);
                for (slot, &cx) in self.scratch_line.iter_mut().zip(self.scratch_centers.iter()) {
                    *slot = source(cx, height, failed);
                }
                if self.linear {
                    for slot in self.scratch_line.iter_mut() {
                        *slot = limited(*slot, -65_504.0, 65_504.0);
                    }
                }
                for slot in self.scratch_line.iter_mut() {
                    for c in slot.iter_mut() {
                        *c *= Self::SCALE;
                    }
                }
            }
            if *failed {
                return None;
            }
            let slot = (index - bottom) as usize % Self::BATCH;
            let start = index - slot as i64;
            Self::reduce_line(&self.scratch_line, &groups, &mut self.scratch_reduced[slot * width..(slot + 1) * width]);
            if slot != Self::BATCH - 1 && index != top - 1 {
                continue;
            }
            for (j, r) in rows.iter().enumerate() {
                let from = r.0.max(start);
                let to = (r.0 + r.1.len() as i64).min(index + 1);
                if from >= to {
                    continue;
                }
                let w_slice = &r.1[(from - r.0) as usize..(to - r.0) as usize];
                let r_start = (from - start) as usize * width;
                let dst_at = (under + j) * Self::STRIDE + left;
                Self::combine(&self.scratch_reduced[r_start..], width, w_slice, &mut output[dst_at..dst_at + width]);
            }
        }
        for pixel in output.iter_mut() {
            let scaled =
                [pixel[0] / Self::SCALE, pixel[1] / Self::SCALE, pixel[2] / Self::SCALE, pixel[3] / Self::SCALE];
            *pixel = self.bounded(scaled);
        }
        Some(output)
    }

    pub fn plan_tile(&mut self, column: i64, row: i64, need_places: bool) -> Option<TilePlan> {
        let part = |axis: ReductionAxis, start: i64| -> Option<(i64, i64)> {
            let lo = axis.cells_low.max(start);
            let hi = axis.cells_high.min(start + Self::SIDE);
            if lo <= hi { Some((lo, hi)) } else { None }
        };
        let (across_lo, across_hi) = part(self.x, column.checked_mul(Self::SIDE)?)?;
        let (down_lo, down_hi) = part(self.y, row.checked_mul(Self::SIDE)?)?;
        let (wide_samples, wide_taps) = self.x.span(across_lo, across_hi);
        let (high_samples, high_taps) = self.y.span(down_lo, down_hi);
        let across_count = (across_hi - across_lo + 1) as f64;
        let work = wide_samples * high_samples * self.cost as f64
            + (wide_taps * high_samples + high_taps * across_count) / 8.0;
        let longest =
            swift_max_f64(swift_max_f64(wide_samples, high_samples), swift_max_f64(wide_taps / 64.0, high_taps / 64.0));
        if longest > ReductionAxis::LONGEST || !(work < 1e12) || work < 0.0 {
            return None;
        }
        let columns = Self::get_weights(self.x, across_lo, across_hi, &mut self.column_weights);
        let rows = Self::get_weights(self.y, down_lo, down_hi, &mut self.row_weights);
        let first = columns.iter().map(|w| w.0).min()?;
        let end = columns.iter().map(|w| w.0 + w.1.len() as i64).max()?;
        let bottom = rows.iter().map(|w| w.0).min()?;
        let top = rows.iter().map(|w| w.0 + w.1.len() as i64).max()?;
        let centers = if need_places { (first..end).map(|idx| self.x.place(idx)).collect() } else { Vec::new() };
        let ys = if need_places { (bottom..top).map(|idx| self.y.place(idx)).collect() } else { Vec::new() };
        Some(TilePlan { work: work as usize, first, end, bottom, top, centers, ys })
    }

    pub fn build_tile(&mut self, column: i64, row: i64, source: &[Ink], scaled: bool, output: &mut [Ink]) -> bool {
        if output.len() != Self::STRIDE * (Self::SIDE as usize + 1) {
            return false;
        }
        let part = |axis: ReductionAxis, start: i64| -> Option<(i64, i64)> {
            let lo = axis.cells_low.max(start);
            let hi = axis.cells_high.min(start + Self::SIDE);
            if lo <= hi { Some((lo, hi)) } else { None }
        };
        let Some((across_lo, across_hi)) = column.checked_mul(Self::SIDE).and_then(|s| part(self.x, s)) else {
            return false;
        };
        let Some((down_lo, down_hi)) = row.checked_mul(Self::SIDE).and_then(|s| part(self.y, s)) else {
            return false;
        };
        let columns = Self::get_weights(self.x, across_lo, across_hi, &mut self.column_weights);
        let rows = Self::get_weights(self.y, down_lo, down_hi, &mut self.row_weights);
        let Some(first) = columns.iter().map(|w| w.0).min() else { return false };
        let Some(end) = columns.iter().map(|w| w.0 + w.1.len() as i64).max() else { return false };
        let Some(bottom) = rows.iter().map(|w| w.0).min() else { return false };
        let Some(top) = rows.iter().map(|w| w.0 + w.1.len() as i64).max() else { return false };
        let line_len = (end - first) as usize;
        let rows_len = (top - bottom) as usize;
        if source.len() != rows_len.saturating_mul(line_len) {
            return false;
        }
        let left = (across_lo - column * Self::SIDE) as usize;
        let under = (down_lo - row * Self::SIDE) as usize;
        let groups: Vec<Group> = columns.chunks(4).map(|chunk| Self::make_group(chunk, first, line_len)).collect();
        let width = groups.len() * 4;
        self.scratch_line.resize(line_len, [0.0; 4]);
        self.scratch_reduced.resize(width * Self::BATCH, [0.0; 4]);
        output.fill([0.0; 4]);
        for index in bottom..top {
            let row_offset = (index - bottom) as usize * line_len;
            self.scratch_line.copy_from_slice(&source[row_offset..row_offset + line_len]);
            if !scaled {
                if self.linear {
                    for slot in self.scratch_line.iter_mut() {
                        *slot = limited(*slot, -65_504.0, 65_504.0);
                    }
                }
                for slot in self.scratch_line.iter_mut() {
                    for c in slot.iter_mut() {
                        *c *= Self::SCALE;
                    }
                }
            }
            let slot = (index - bottom) as usize % Self::BATCH;
            let start = index - slot as i64;
            Self::reduce_line(&self.scratch_line, &groups, &mut self.scratch_reduced[slot * width..(slot + 1) * width]);
            if slot != Self::BATCH - 1 && index != top - 1 {
                continue;
            }
            for (j, r) in rows.iter().enumerate() {
                let from = r.0.max(start);
                let to = (r.0 + r.1.len() as i64).min(index + 1);
                if from >= to {
                    continue;
                }
                let w_slice = &r.1[(from - r.0) as usize..(to - r.0) as usize];
                let r_start = (from - start) as usize * width;
                let dst_at = (under + j) * Self::STRIDE + left;
                Self::combine(&self.scratch_reduced[r_start..], width, w_slice, &mut output[dst_at..dst_at + width]);
            }
        }
        for pixel in output.iter_mut() {
            let scaled_px =
                [pixel[0] / Self::SCALE, pixel[1] / Self::SCALE, pixel[2] / Self::SCALE, pixel[3] / Self::SCALE];
            *pixel = self.bounded(scaled_px);
        }
        true
    }

    fn make_group(columns: &[Weights], first: i64, width: usize) -> Group {
        let count = columns.iter().map(|c| c.1.len()).max().unwrap_or(0);
        let mut starts = [0usize; 4];
        let mut taps = vec![[0.0f32; 4]; count];
        for (lane, column) in columns.iter().enumerate() {
            let rel = (column.0 - first) as usize;
            let start = rel.min(width - count);
            let shift = rel - start;
            starts[lane] = start;
            for (i, &val) in column.1.iter().enumerate() {
                taps[shift + i][lane] = val;
            }
        }
        Group { starts, taps }
    }

    fn reduce_line(line: &[Ink], groups: &[Group], reduced: &mut [Ink]) {
        for (group, out) in groups.iter().zip(reduced.chunks_exact_mut(4)) {
            let [sa, sb, sc, sd] = group.starts;
            let mut a = [0.0f32; 4];
            let mut b = [0.0f32; 4];
            let mut c = [0.0f32; 4];
            let mut d = [0.0f32; 4];
            for (k, &[wa, wb, wc, wd]) in group.taps.iter().enumerate() {
                let la = line[sa + k];
                let lb = line[sb + k];
                let lc = line[sc + k];
                let ld = line[sd + k];
                for ch in 0..4 {
                    a[ch] += la[ch] * wa;
                    b[ch] += lb[ch] * wb;
                    c[ch] += lc[ch] * wc;
                    d[ch] += ld[ch] * wd;
                }
            }
            out[0] = a;
            out[1] = b;
            out[2] = c;
            out[3] = d;
        }
    }

    fn combine(rows: &[Ink], width: usize, weights: &[f32], output: &mut [Ink]) {
        let mut i = 0;
        while i < width {
            let mut a = output[i];
            let mut b = output[i + 1];
            let mut c = output[i + 2];
            let mut d = output[i + 3];
            let mut k = i;
            for &weight in weights {
                let r0 = rows[k];
                let r1 = rows[k + 1];
                let r2 = rows[k + 2];
                let r3 = rows[k + 3];
                for ch in 0..4 {
                    a[ch] += r0[ch] * weight;
                    b[ch] += r1[ch] * weight;
                    c[ch] += r2[ch] * weight;
                    d[ch] += r3[ch] * weight;
                }
                k += width;
            }
            output[i] = a;
            output[i + 1] = b;
            output[i + 2] = c;
            output[i + 3] = d;
            i += 4;
        }
    }

    #[inline(always)]
    fn bounded(&self, pixel: Ink) -> Ink {
        Self::bounded_pixel(pixel, self.linear)
    }

    #[inline(always)]
    fn bounded_pixel(pixel: Ink, linear: bool) -> Ink {
        if !(pixel[3] > 0.0) {
            return [0.0; 4];
        }
        let color = if pixel[3] > 1.0 {
            [pixel[0] / pixel[3], pixel[1] / pixel[3], pixel[2] / pixel[3], pixel[3] / pixel[3]]
        } else {
            pixel
        };
        if linear {
            return color;
        }
        let most = color[3];
        let mut out = [0.0f32; 4];
        for i in 0..4 {
            let low = if color[i] < 0.0 { 0.0 } else { color[i] };
            out[i] = if low > most { most } else { low };
        }
        out
    }

    pub fn reduce_rgba_into(
        src: &[u8],
        src_width: usize,
        src_height: usize,
        src_row_bytes: usize,
        dst: &mut [u8],
        dst_width: usize,
        dst_height: usize,
        dst_row_bytes: usize,
    ) -> bool {
        if !valid_rgba_layout(src.len(), src_width, src_height, src_row_bytes)
            || !valid_rgba_layout(dst.len(), dst_width, dst_height, dst_row_bytes)
        {
            return false;
        }
        let scale_x = dst_width as f64 / src_width as f64;
        let scale_y = dst_height as f64 / src_height as f64;
        if !(scale_x < 0.9 && scale_y < 0.9) {
            return false;
        }
        let Some(ax) = ReductionAxis::new(0.0, src_width as f64, scale_x, 0.0, true) else {
            return false;
        };
        let Some(ay) = ReductionAxis::new(0.0, src_height as f64, scale_y, 0.0, true) else {
            return false;
        };
        let x_weights: Vec<Weights> = (0..dst_width as i64).map(|c| ax.weights(c)).collect();
        let y_weights: Vec<Weights> = (0..dst_height as i64).map(|r| ay.weights(r)).collect();
        let groups: Vec<Group> = x_weights.chunks(4).map(|chunk| Self::make_group(chunk, 0, src_width)).collect();
        let reduced_width = groups.len() * 4;
        let threads = thread_count(src_width.saturating_mul(src_height), dst_height);
        let out_rows = &mut dst[..dst_height * dst_row_bytes];
        let x_groups = &groups;
        let y_w = &y_weights;
        let run = |start_row: usize, out_chunk: &mut [u8]| {
            let chunk_rows = out_chunk.len() / dst_row_bytes;
            let end_row = start_row + chunk_rows;
            let row_slice = &y_w[start_row..end_row];
            let Some(bottom) = row_slice.iter().map(|w| w.0).min() else { return };
            let Some(top) = row_slice.iter().map(|w| w.0 + w.1.len() as i64).max() else { return };
            let batch = 16usize;
            let mut ring_len = 1usize;
            let mut oldest = 0usize;
            for (j, r) in row_slice.iter().enumerate() {
                while oldest < j && row_slice[oldest].0 + row_slice[oldest].1.len() as i64 + batch as i64 <= r.0 {
                    oldest += 1;
                }
                ring_len = ring_len.max(j - oldest + 1);
            }
            let mut line = vec![[0.0f32; 4]; src_width];
            let mut reduced = vec![[0.0f32; 4]; reduced_width * batch];
            let mut accum = vec![[0.0f32; 4]; ring_len * reduced_width];
            let mut flushed = 0usize;
            for index in bottom..top {
                let src_y = (src_height - 1).saturating_sub(index as usize);
                let srow = &src[src_y * src_row_bytes..src_y * src_row_bytes + src_width * 4];
                for (slot, px) in line.iter_mut().zip(srow.chunks_exact(4)) {
                    let a = px[3];
                    *slot = [px[0].min(a) as f32, px[1].min(a) as f32, px[2].min(a) as f32, a as f32];
                }
                let slot = (index - bottom) as usize % batch;
                let batch_start = index - slot as i64;
                Self::reduce_line(&line, x_groups, &mut reduced[slot * reduced_width..(slot + 1) * reduced_width]);
                if slot != batch - 1 && index != top - 1 {
                    continue;
                }
                for (j, r) in row_slice[flushed..].iter().enumerate() {
                    let row_j = flushed + j;
                    if r.0 > index {
                        break;
                    }
                    let from = r.0.max(batch_start);
                    let to = (r.0 + r.1.len() as i64).min(index + 1);
                    if from >= to {
                        continue;
                    }
                    let w_slice = &r.1[(from - r.0) as usize..(to - r.0) as usize];
                    let r_start = (from - batch_start) as usize * reduced_width;
                    let dst_at = (row_j % ring_len) * reduced_width;
                    Self::combine(
                        &reduced[r_start..],
                        reduced_width,
                        w_slice,
                        &mut accum[dst_at..dst_at + reduced_width],
                    );
                }
                while flushed < chunk_rows && row_slice[flushed].0 + row_slice[flushed].1.len() as i64 <= index + 1 {
                    let dst_at = (flushed % ring_len) * reduced_width;
                    let dst_row = &mut out_chunk[(chunk_rows - 1 - flushed) * dst_row_bytes
                        ..(chunk_rows - 1 - flushed) * dst_row_bytes + dst_width * 4];
                    let src_acc = &mut accum[dst_at..dst_at + reduced_width];
                    for (px, &val) in dst_row.chunks_exact_mut(4).zip(src_acc[..dst_width].iter()) {
                        let scaled =
                            [val[0] / Self::SCALE, val[1] / Self::SCALE, val[2] / Self::SCALE, val[3] / Self::SCALE];
                        px.copy_from_slice(&ink_to_rgba(Self::bounded_pixel(scaled, false)));
                    }
                    src_acc.fill([0.0; 4]);
                    flushed += 1;
                }
            }
        };
        if threads <= 1 {
            run(0, out_rows);
        } else {
            let chunk_rows = dst_height.div_ceil(threads);
            std::thread::scope(|scope| {
                for (idx, chunk) in out_rows.chunks_mut(chunk_rows * dst_row_bytes).enumerate() {
                    let rows_in_chunk = chunk.len() / dst_row_bytes;
                    let bottom_row = dst_height - (idx * chunk_rows + rows_in_chunk);
                    scope.spawn(move || run(bottom_row, chunk));
                }
            });
        }
        true
    }
}
