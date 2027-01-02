use crate::{
    BYTE_TO_F32, Ink, byte, colored, ink_to_rgba, rgba_to_ink, swift_max_f32, swift_max_f64, swift_min_f32,
    swift_min_f64, thread_count, thread_count_with, valid_rgba_layout,
};

#[inline(always)]
fn add4(a: Ink, b: Ink) -> Ink {
    [a[0] + b[0], a[1] + b[1], a[2] + b[2], a[3] + b[3]]
}

#[inline(always)]
fn sub4(a: Ink, b: Ink) -> Ink {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2], a[3] - b[3]]
}

#[inline(always)]
fn scale4(a: Ink, s: f32) -> Ink {
    [a[0] * s, a[1] * s, a[2] * s, a[3] * s]
}

#[derive(Clone, Debug)]
pub struct Gaussian {
    width: usize,
    height: usize,
    step: usize,
    border: usize,
    weights: Vec<f32>,
}

impl Gaussian {
    pub fn candidates(width: usize, height: usize, sigma: f64, cost: usize) -> Vec<(usize, usize, usize)> {
        if width == 0 || height == 0 || !(sigma > 0.0 && sigma <= 128.0) {
            return Vec::new();
        }
        let padding = |step: usize| -> usize {
            if step == 1 {
                0
            } else if step == 2 {
                1
            } else {
                2
            }
        };
        let mut out = Vec::new();
        for step in [1usize, 2, 4, 8, 16] {
            let scaled = sigma / step as f64;
            if scaled > 64.0 || (step != 1 && scaled < 1.5) {
                continue;
            }
            let edges = 2 * padding(step);
            let Some(columns) = width.checked_add(step - 1).map(|v| v / step).and_then(|v| v.checked_add(edges)) else {
                continue;
            };
            let Some(rows) = height.checked_add(step - 1).map(|v| v / step).and_then(|v| v.checked_add(edges)) else {
                continue;
            };
            let Some(count) = rows.checked_mul(columns) else { continue };
            let Some(samples) = (if step == 1 {
                Some(count)
            } else {
                rows.checked_add(1)
                    .and_then(|r| columns.checked_add(1).and_then(|c| r.checked_mul(c)))
                    .and_then(|v| v.checked_mul(step))
                    .and_then(|v| v.checked_mul(step))
            }) else {
                continue;
            };
            let Some(tap_count) = 1usize.checked_add((3.0 * scaled).ceil() as usize) else {
                continue;
            };
            let Some(work) = samples.checked_mul(cost).and_then(|base| {
                count.checked_mul(2).and_then(|c| c.checked_mul(tap_count)).and_then(|k| base.checked_add(k))
            }) else {
                continue;
            };
            let Some(bytes) = count.checked_mul(16) else { continue };
            out.push((step, bytes, work));
        }
        out
    }

    pub fn new(
        width: usize,
        height: usize,
        sigma: f64,
        cost: usize,
        mut reserve: impl FnMut(usize, usize) -> bool,
    ) -> Option<Self> {
        let padding = |step: usize| -> usize {
            if step == 1 {
                0
            } else if step == 2 {
                1
            } else {
                2
            }
        };
        let mut chosen = None;
        for (step, bytes, work) in Self::candidates(width, height, sigma, cost) {
            if reserve(bytes, work) {
                let border = padding(step);
                let columns = width.div_ceil(step) + 2 * border;
                let rows = height.div_ceil(step) + 2 * border;
                chosen = Some((step, border, columns, rows));
                break;
            }
        }
        let (step, border, g_width, g_height) = chosen?;
        let resampling_variance = (4 * step * step - 1) as f64 / 12.0;
        let scaled = if step == 1 { sigma } else { (sigma * sigma - resampling_variance).sqrt() / step as f64 };
        let radius = (3.0 * scaled).ceil() as usize;
        let mut taps = Vec::with_capacity(radius + 1);
        for offset in 0..=radius {
            let x = offset as f64 / scaled;
            taps.push((-0.5 * x * x).exp());
        }
        let tail_sum = taps[1..].iter().copied().fold(0.0_f64, |acc, v| acc + v);
        let total = 1.0 + 2.0 * tail_sum;
        let weights = taps.iter().map(|&t| (t / total) as f32).collect();
        Some(Self { width: g_width, height: g_height, step, border, weights })
    }

    pub fn width(&self) -> usize {
        self.width
    }

    pub fn height(&self) -> usize {
        self.height
    }

    pub fn step(&self) -> usize {
        self.step
    }

    pub fn border(&self) -> usize {
        self.border
    }

    pub fn weights(&self) -> &[f32] {
        &self.weights
    }

    pub fn apply(&self, mut pixel: impl FnMut(isize, isize) -> Ink) -> Vec<Ink> {
        let radius = self.weights.len() - 1;
        let mut output = vec![[0.0; 4]; self.width * self.height];
        let mut line = vec![[0.0; 4]; self.width + 2 * radius];
        if self.step > 1 {
            self.downsample(&mut pixel, &mut output);
        }
        for y in 0..self.height {
            if self.step == 1 {
                for x in 0..self.width {
                    line[radius + x] = pixel(x as isize, y as isize);
                }
            } else {
                line[radius..radius + self.width].copy_from_slice(&output[y * self.width..(y + 1) * self.width]);
            }
            self.blur_line(&mut line, &mut output[y * self.width..(y + 1) * self.width]);
        }
        self.vertical_pass(&mut output);
        output
    }

    pub fn apply_rows<R: FnMut(usize, &mut [Ink])>(
        &self,
        src_width: usize,
        src_height: usize,
        reader: impl Fn() -> R + Sync,
    ) -> Option<Vec<Ink>> {
        let count = src_width.checked_mul(src_height)?;
        if count == 0 || count > isize::MAX as usize / size_of::<Ink>() {
            return None;
        }
        let mut read = reader();
        let mut grid = vec![[0.0; 4]; self.width * self.height];
        if self.step == 1 && (src_width, src_height) == (self.width, self.height) {
            for (y, row) in grid.chunks_exact_mut(self.width).enumerate() {
                read(y, row);
            }
        } else {
            let mut line = vec![[0.0; 4]; src_width];
            let ramp = self.ramp();
            let padding = self.border * self.step + self.step / 2;
            let samples = if self.step == 1 { self.height } else { (self.height + 1) * self.step };
            let mut first = 0;
            for y in 0..src_height {
                line.fill([0.0; 4]);
                read(y, &mut line);
                let end = if y + 1 == src_height { samples } else { samples.min(padding + y + 1) };
                for i in first..end {
                    if self.step == 1 {
                        let dst = &mut grid[i * self.width..][..self.width];
                        Self::copy_row(&line, dst);
                    } else {
                        let row = (i / self.step) as isize - 1;
                        self.add_line(row, i % self.step, &line, &ramp, &mut grid);
                    }
                }
                first = end;
            }
        }
        self.blur_grid(&mut grid);
        Some(grid)
    }

    pub fn apply_slice(&self, source: &[Ink], src_width: usize, src_height: usize) -> Option<Vec<Ink>> {
        if source.is_empty() || source.len() != src_width.checked_mul(src_height)? {
            return None;
        }
        let mut grid = vec![[0.0; 4]; self.width * self.height];
        if self.step == 1 {
            self.blur_rows(&mut grid, |y, line, _| {
                let start = y.min(src_height - 1) * src_width;
                Self::copy_row(&source[start..start + src_width], line);
            });
        } else {
            self.downsample_slice(source, src_width, src_height, &mut grid);
            self.blur_grid(&mut grid);
        }
        Some(grid)
    }

    fn copy_row(source: &[Ink], line: &mut [Ink]) {
        let n = source.len().min(line.len());
        line[..n].copy_from_slice(&source[..n]);
        line[n..].fill(source[n - 1]);
    }

    pub fn blur_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        if self.step == 1 && self.width == width && self.height == height {
            return self.blur_rgba_step1_in_place(pixels, width, height, row_bytes);
        }
        if self.step > 1 {
            return self.blur_rgba_stepn_in_place(pixels, width, height, row_bytes);
        }
        let mut dst = vec![0u8; height * row_bytes];
        if !self.blur_rgba_into(pixels, &mut dst, width, height, row_bytes) {
            return false;
        }
        for (dst_row, src_row) in
            pixels[..height * row_bytes].chunks_exact_mut(row_bytes).zip(dst.chunks_exact(row_bytes))
        {
            dst_row[..width * 4].copy_from_slice(&src_row[..width * 4]);
        }
        true
    }

    pub fn blur_rgba_into(&self, src: &[u8], dst: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        if !valid_rgba_layout(src.len(), width, height, row_bytes)
            || !valid_rgba_layout(dst.len(), width, height, row_bytes)
        {
            return false;
        }
        if self.step == 1 && self.width == width && self.height == height {
            return self.blur_rgba_streaming(src, dst, width, height, row_bytes);
        }
        if self.step > 1 {
            return self.blur_rgba_stepn_streaming(src, dst, width, height, row_bytes);
        }
        let radius = self.weights.len() - 1;
        let mut grid = vec![[0.0; 4]; self.width * self.height];
        let ramp = self.ramp();
        let step = self.step as isize;
        let border = self.border as isize;
        let max_x = width - 1;
        let max_y = height - 1;
        for row in -1..self.height as isize {
            for dy in 0..self.step {
                let py = ((row - border) * step + step / 2 + dy as isize).clamp(0, max_y as isize) as usize;
                let src_y = height - 1 - py;
                let src_row = &src[src_y * row_bytes..src_y * row_bytes + width * 4];
                let mut carry = [0.0f32; 4];
                let w_cur = ramp[self.step - 1 - dy];
                let w_next = ramp[dy];
                for column in -1..self.width as isize {
                    let left = (column - border) * step + step / 2;
                    let mut sum = carry;
                    carry = [0.0; 4];
                    for dx in 0..self.step {
                        let px = (left + dx as isize).clamp(0, max_x as isize) as usize;
                        let at = px * 4;
                        let sample = rgba_to_ink(src_row[at], src_row[at + 1], src_row[at + 2], src_row[at + 3]);
                        sum = add4(sum, scale4(sample, ramp[self.step - 1 - dx]));
                        carry = add4(carry, scale4(sample, ramp[dx]));
                    }
                    if column < 0 {
                        continue;
                    }
                    let col = column as usize;
                    if row >= 0 {
                        let idx = row as usize * self.width + col;
                        grid[idx] = add4(grid[idx], scale4(sum, w_cur));
                    }
                    if row + 1 < self.height as isize {
                        let idx = (row + 1) as usize * self.width + col;
                        grid[idx] = add4(grid[idx], scale4(sum, w_next));
                    }
                }
            }
        }
        let threads = thread_count(self.width * self.height, self.height);
        let run_h = |chunk: &mut [Ink]| {
            let mut line = vec![[0.0; 4]; self.width + 2 * radius];
            for dst_row in chunk.chunks_exact_mut(self.width) {
                line[radius..radius + self.width].copy_from_slice(dst_row);
                let first = line[radius];
                let last = line[radius + self.width - 1];
                line[..radius].fill(first);
                line[radius + self.width..].fill(last);
                self.filter_1d(&line, self.width, dst_row, radius, 1);
            }
        };
        if threads <= 1 {
            run_h(&mut grid);
        } else {
            let chunk_rows = self.height.div_ceil(threads);
            std::thread::scope(|scope| {
                for chunk in grid.chunks_mut(chunk_rows * self.width) {
                    scope.spawn(move || run_h(chunk));
                }
            });
        }
        self.vertical_pass(&mut grid);

        let up_threads = thread_count(width * height, height);
        let out_rows = &mut dst[..height * row_bytes];
        let step_f = self.step as f64;
        let border_f = self.border as f64;
        let gw = self.width;
        let gh = self.height;
        let grid_ref = &grid;
        let upsample_chunk = |start_row: usize, chunk: &mut [u8]| {
            for (offset, dst_row) in chunk.chunks_exact_mut(row_bytes).enumerate() {
                let y = height - 1 - (start_row + offset);
                let gy = ((y as f64 + 0.5) / step_f + border_f - 0.5).max(0.0);
                let top = (gy as usize).min(gh - 1);
                let bottom = (top + 1).min(gh - 1);
                let dy = (gy - top as f64) as f32;
                let row0 = &grid_ref[top * gw..(top + 1) * gw];
                let row1 = &grid_ref[bottom * gw..(bottom + 1) * gw];
                for (x, out_px) in dst_row[..width * 4].chunks_exact_mut(4).enumerate() {
                    let gx = ((x as f64 + 0.5) / step_f + border_f - 0.5).max(0.0);
                    let left = (gx as usize).min(gw - 1);
                    let right = (left + 1).min(gw - 1);
                    let dx = (gx - left as f64) as f32;
                    let a = row0[left];
                    let mixed = if dx == 0.0 && dy == 0.0 {
                        a
                    } else {
                        let lo = add4(a, scale4(sub4(row0[right], a), dx));
                        let b = row1[left];
                        let hi = add4(b, scale4(sub4(row1[right], b), dx));
                        add4(lo, scale4(sub4(hi, lo), dy))
                    };
                    out_px.copy_from_slice(&ink_to_rgba(mixed));
                }
            }
        };
        if up_threads <= 1 {
            upsample_chunk(0, out_rows);
        } else {
            let chunk_rows = height.div_ceil(up_threads);
            std::thread::scope(|scope| {
                for (idx, chunk) in out_rows.chunks_mut(chunk_rows * row_bytes).enumerate() {
                    let start_row = idx * chunk_rows;
                    scope.spawn(move || upsample_chunk(start_row, chunk));
                }
            });
        }
        true
    }

    #[inline(always)]
    fn copy_halo(src: &[u8], row_bytes: usize, row_len: usize, from_row: usize, to_row: usize) -> Vec<u8> {
        if from_row >= to_row {
            return Vec::new();
        }
        let mut out = vec![0u8; (to_row - from_row) * row_len];
        for (i, dst_row) in out.chunks_exact_mut(row_len).enumerate() {
            let off = (from_row + i) * row_bytes;
            dst_row.copy_from_slice(&src[off..off + row_len]);
        }
        out
    }

    #[inline(always)]
    fn read_band_row<'a>(
        img_y: usize,
        band: &'a [u8],
        start_row: usize,
        end_row: usize,
        row_bytes: usize,
        row_len: usize,
        top_halo: &'a [u8],
        top_start: usize,
        bot_halo: &'a [u8],
    ) -> &'a [u8] {
        if img_y < start_row {
            let idx = img_y - top_start;
            &top_halo[idx * row_len..(idx + 1) * row_len]
        } else if img_y >= end_row {
            let idx = img_y - end_row;
            &bot_halo[idx * row_len..(idx + 1) * row_len]
        } else {
            let off = (img_y - start_row) * row_bytes;
            &band[off..off + row_len]
        }
    }

    #[inline(always)]
    fn accumulate_strip_line(
        &self,
        src_row: &[u8],
        width: usize,
        ramp: &[f32],
        w_cur: f32,
        w_next: f32,
        cur_row: &mut Option<&mut [Ink]>,
        next_row: &mut Option<&mut [Ink]>,
    ) {
        let step_i = self.step as isize;
        let border = self.border as isize;
        let max_x = (width - 1) as isize;
        let mut carry = [0.0f32; 4];
        for column in -1..self.width as isize {
            let left = (column - border) * step_i + step_i / 2;
            let mut sum = carry;
            carry = [0.0; 4];
            if left >= 0 && (left as usize) + self.step <= width {
                let base = (left as usize) * 4;
                for dx in 0..self.step {
                    let at = base + dx * 4;
                    let sample = rgba_to_ink(src_row[at], src_row[at + 1], src_row[at + 2], src_row[at + 3]);
                    sum = add4(sum, scale4(sample, ramp[self.step - 1 - dx]));
                    carry = add4(carry, scale4(sample, ramp[dx]));
                }
            } else {
                for dx in 0..self.step {
                    let px = (left + dx as isize).clamp(0, max_x) as usize;
                    let at = px * 4;
                    let sample = rgba_to_ink(src_row[at], src_row[at + 1], src_row[at + 2], src_row[at + 3]);
                    sum = add4(sum, scale4(sample, ramp[self.step - 1 - dx]));
                    carry = add4(carry, scale4(sample, ramp[dx]));
                }
            }
            if column < 0 {
                continue;
            }
            let col = column as usize;
            if let Some(cur) = cur_row.as_deref_mut() {
                cur[col] = add4(cur[col], scale4(sum, w_cur));
            }
            if let Some(nxt) = next_row.as_deref_mut() {
                nxt[col] = add4(nxt[col], scale4(sum, w_next));
            }
        }
    }

    #[inline(always)]
    fn filter_v_tile(&self, tile_ring: &[Ink], center_slot: usize, pairs: &[(usize, usize)]) -> [Ink; 8] {
        let w0 = self.weights[0];
        let weights = &self.weights[1..];
        let slots = tile_ring.as_chunks::<8>().0;
        let c = &slots[center_slot];
        let mut a0 = scale4(c[0], w0);
        let mut a1 = scale4(c[1], w0);
        let mut a2 = scale4(c[2], w0);
        let mut a3 = scale4(c[3], w0);
        let mut a4 = scale4(c[4], w0);
        let mut a5 = scale4(c[5], w0);
        let mut a6 = scale4(c[6], w0);
        let mut a7 = scale4(c[7], w0);
        for (&w, &(up_slot, down_slot)) in weights.iter().zip(pairs) {
            let lo = &slots[up_slot];
            let hi = &slots[down_slot];
            a0 = add4(a0, scale4(add4(lo[0], hi[0]), w));
            a1 = add4(a1, scale4(add4(lo[1], hi[1]), w));
            a2 = add4(a2, scale4(add4(lo[2], hi[2]), w));
            a3 = add4(a3, scale4(add4(lo[3], hi[3]), w));
            a4 = add4(a4, scale4(add4(lo[4], hi[4]), w));
            a5 = add4(a5, scale4(add4(lo[5], hi[5]), w));
            a6 = add4(a6, scale4(add4(lo[6], hi[6]), w));
            a7 = add4(a7, scale4(add4(lo[7], hi[7]), w));
        }
        [a0, a1, a2, a3, a4, a5, a6, a7]
    }

    fn filter_v_to_rgba(
        &self,
        ring: &[Ink],
        window: usize,
        center_slot: usize,
        pairs: &[(usize, usize)],
        width: usize,
        dst_row: &mut [u8],
    ) {
        let tile_stride = window * 8;
        let full_tiles = width / 8;
        for tile in 0..full_tiles {
            let base = tile * tile_stride;
            let [a0, a1, a2, a3, a4, a5, a6, a7] =
                self.filter_v_tile(&ring[base..base + tile_stride], center_slot, pairs);
            let out = &mut dst_row[tile * 32..(tile + 1) * 32];
            out[0..4].copy_from_slice(&ink_to_rgba(a0));
            out[4..8].copy_from_slice(&ink_to_rgba(a1));
            out[8..12].copy_from_slice(&ink_to_rgba(a2));
            out[12..16].copy_from_slice(&ink_to_rgba(a3));
            out[16..20].copy_from_slice(&ink_to_rgba(a4));
            out[20..24].copy_from_slice(&ink_to_rgba(a5));
            out[24..28].copy_from_slice(&ink_to_rgba(a6));
            out[28..32].copy_from_slice(&ink_to_rgba(a7));
        }
        let rem = width - full_tiles * 8;
        if rem > 0 {
            let base = full_tiles * tile_stride;
            let vals = self.filter_v_tile(&ring[base..base + tile_stride], center_slot, pairs);
            let out = &mut dst_row[full_tiles * 32..width * 4];
            for (lane, &val) in vals[..rem].iter().enumerate() {
                out[lane * 4..lane * 4 + 4].copy_from_slice(&ink_to_rgba(val));
            }
        }
    }

    fn compute_v_row(&self, g: usize, ring: &[Ink], window: usize, out: &mut [Ink]) {
        let gw = self.width;
        let gh = self.height;
        let radius = self.weights.len() - 1;
        let center_slot = g % window;
        let mut pairs = Vec::with_capacity(radius);
        for k in 1..=radius {
            let up_slot = g.saturating_sub(k) % window;
            let down_slot = (g + k).min(gh - 1) % window;
            pairs.push((up_slot, down_slot));
        }
        let tile_stride = window * 8;
        let full_tiles = gw / 8;
        for tile in 0..full_tiles {
            let base = tile * tile_stride;
            let vals = self.filter_v_tile(&ring[base..base + tile_stride], center_slot, &pairs);
            out[tile * 8..(tile + 1) * 8].copy_from_slice(&vals);
        }
        let rem = gw - full_tiles * 8;
        if rem > 0 {
            let base = full_tiles * tile_stride;
            let vals = self.filter_v_tile(&ring[base..base + tile_stride], center_slot, &pairs);
            out[full_tiles * 8..gw].copy_from_slice(&vals[..rem]);
        }
    }

    fn filter_1d_to_ring(&self, source: &[Ink], length: usize, ring: &mut [Ink], window: usize, slot: usize) {
        let radius = self.weights.len() - 1;
        let w0 = self.weights[0];
        let tile_stride = window * 8;
        let slot_off = slot * 8;
        let mut tile = 0;
        let mut i = 0;
        while i + 8 <= length {
            let c = radius + i;
            let mut a0 = scale4(source[c], w0);
            let mut a1 = scale4(source[c + 1], w0);
            let mut a2 = scale4(source[c + 2], w0);
            let mut a3 = scale4(source[c + 3], w0);
            let mut a4 = scale4(source[c + 4], w0);
            let mut a5 = scale4(source[c + 5], w0);
            let mut a6 = scale4(source[c + 6], w0);
            let mut a7 = scale4(source[c + 7], w0);
            for k in 1..=radius {
                let w = self.weights[k];
                let lo = &source[c - k..c - k + 8];
                let hi = &source[c + k..c + k + 8];
                a0 = add4(a0, scale4(add4(lo[0], hi[0]), w));
                a1 = add4(a1, scale4(add4(lo[1], hi[1]), w));
                a2 = add4(a2, scale4(add4(lo[2], hi[2]), w));
                a3 = add4(a3, scale4(add4(lo[3], hi[3]), w));
                a4 = add4(a4, scale4(add4(lo[4], hi[4]), w));
                a5 = add4(a5, scale4(add4(lo[5], hi[5]), w));
                a6 = add4(a6, scale4(add4(lo[6], hi[6]), w));
                a7 = add4(a7, scale4(add4(lo[7], hi[7]), w));
            }
            let base = tile * tile_stride + slot_off;
            ring[base..base + 8].copy_from_slice(&[a0, a1, a2, a3, a4, a5, a6, a7]);
            i += 8;
            tile += 1;
        }
        if i < length {
            let base = tile * tile_stride + slot_off;
            let dst = &mut ring[base..base + (length - i)];
            for (lane, out) in dst.iter_mut().enumerate() {
                let c = radius + i + lane;
                let mut color = scale4(source[c], w0);
                for k in 1..=radius {
                    color = add4(color, scale4(add4(source[c - k], source[c + k]), self.weights[k]));
                }
                *out = color;
            }
        }
    }

    fn upsample_row(row0: &[Ink], row1: &[Ink], dy: f32, x_map: &[(usize, usize, f32)], dst_row: &mut [u8]) {
        for (out_px, &(left, right, dx)) in dst_row.chunks_exact_mut(4).zip(x_map.iter()) {
            let a = row0[left];
            let mixed = if dx == 0.0 && dy == 0.0 {
                a
            } else {
                let lo = add4(a, scale4(sub4(row0[right], a), dx));
                let b = row1[left];
                let hi = add4(b, scale4(sub4(row1[right], b), dx));
                add4(lo, scale4(sub4(hi, lo), dy))
            };
            out_px.copy_from_slice(&ink_to_rgba(mixed));
        }
    }

    fn make_x_map(&self, width: usize) -> Vec<(usize, usize, f32)> {
        let step_f = self.step as f64;
        let border_f = self.border as f64;
        let gw = self.width;
        (0..width)
            .map(|x| {
                let gx = ((x as f64 + 0.5) / step_f + border_f - 0.5).max(0.0);
                let left = (gx as usize).min(gw - 1);
                let right = (left + 1).min(gw - 1);
                let dx = (gx - left as f64) as f32;
                (left, right, dx)
            })
            .collect()
    }

    fn blur_rgba_stepn_streaming(
        &self,
        src: &[u8],
        dst: &mut [u8],
        width: usize,
        height: usize,
        row_bytes: usize,
    ) -> bool {
        let radius = self.weights.len() - 1;
        let window = 2 * radius + 1;
        let ramp = self.ramp();
        let x_map = self.make_x_map(width);
        let step_i = self.step as isize;
        let step_f = self.step as f64;
        let border_i = self.border as isize;
        let border_f = self.border as f64;
        let gw = self.width;
        let gh = self.height;
        let max_y_i = (height - 1) as isize;
        let row_len = width * 4;
        let threads = thread_count(width * height, height);
        let out_rows = &mut dst[..height * row_bytes];
        let ramp_ref = &ramp;
        let x_map_ref = &x_map;

        let run_band = |start_row: usize, dst_chunk: &mut [u8]| {
            let band_rows = dst_chunk.len() / row_bytes;
            let end_row = start_row + band_rows;
            let y_min = height - end_row;
            let y_max = height - 1 - start_row;
            let top_min = (((y_min as f64 + 0.5) / step_f + border_f - 0.5).max(0.0) as usize).min(gh - 1);
            let hr_first = top_min.saturating_sub(radius);
            let mut cur_row = vec![[0.0f32; 4]; gw];
            let mut carry_row = vec![[0.0f32; 4]; gw];
            let mut h_line = vec![[0.0f32; 4]; gw + 2 * radius];
            let mut ring = vec![[0.0f32; 4]; gw.div_ceil(8) * window * 8];
            let mut v0 = vec![[0.0f32; 4]; gw];
            let mut v1 = vec![[0.0f32; 4]; gw];

            for dy in 0..self.step {
                let py =
                    ((hr_first as isize - 1 - border_i) * step_i + step_i / 2 + dy as isize).clamp(0, max_y_i) as usize;
                let src_y = height - 1 - py;
                let srow = &src[src_y * row_bytes..src_y * row_bytes + row_len];
                let mut none: Option<&mut [Ink]> = None;
                let mut nxt: Option<&mut [Ink]> = Some(&mut carry_row);
                self.accumulate_strip_line(srow, width, ramp_ref, 0.0, ramp_ref[dy], &mut none, &mut nxt);
            }

            let mut h_next = hr_first;
            let ensure_h = |need_hr: usize,
                            h_next: &mut usize,
                            cur_row: &mut Vec<Ink>,
                            carry_row: &mut Vec<Ink>,
                            h_line: &mut [Ink],
                            ring: &mut [Ink]| {
                while *h_next <= need_hr {
                    let hr = *h_next;
                    std::mem::swap(cur_row, carry_row);
                    carry_row.fill([0.0; 4]);
                    let has_next = hr + 1 < gh;
                    for dy in 0..self.step {
                        let py =
                            ((hr as isize - border_i) * step_i + step_i / 2 + dy as isize).clamp(0, max_y_i) as usize;
                        let src_y = height - 1 - py;
                        let srow = &src[src_y * row_bytes..src_y * row_bytes + row_len];
                        let mut cur_opt: Option<&mut [Ink]> = Some(cur_row.as_mut_slice());
                        let mut nxt_opt: Option<&mut [Ink]> =
                            if has_next { Some(carry_row.as_mut_slice()) } else { None };
                        self.accumulate_strip_line(
                            srow,
                            width,
                            ramp_ref,
                            ramp_ref[self.step - 1 - dy],
                            ramp_ref[dy],
                            &mut cur_opt,
                            &mut nxt_opt,
                        );
                    }
                    h_line[radius..radius + gw].copy_from_slice(cur_row);
                    let first = h_line[radius];
                    let last = h_line[radius + gw - 1];
                    h_line[..radius].fill(first);
                    h_line[radius + gw..].fill(last);
                    let slot = hr % window;
                    self.filter_1d_to_ring(h_line, gw, ring, window, slot);
                    *h_next += 1;
                }
            };

            let bot_min = (top_min + 1).min(gh - 1);
            ensure_h((top_min + radius).min(gh - 1), &mut h_next, &mut cur_row, &mut carry_row, &mut h_line, &mut ring);
            self.compute_v_row(top_min, &ring, window, &mut v0);
            if bot_min > top_min {
                ensure_h(
                    (bot_min + radius).min(gh - 1),
                    &mut h_next,
                    &mut cur_row,
                    &mut carry_row,
                    &mut h_line,
                    &mut ring,
                );
                self.compute_v_row(bot_min, &ring, window, &mut v1);
            } else {
                v1.copy_from_slice(&v0);
            }
            let mut cur_top = top_min;

            for y in y_min..=y_max {
                let gy = ((y as f64 + 0.5) / step_f + border_f - 0.5).max(0.0);
                let top = (gy as usize).min(gh - 1);
                let dy = (gy - top as f64) as f32;
                while cur_top < top {
                    std::mem::swap(&mut v0, &mut v1);
                    cur_top += 1;
                    let next_bot = (cur_top + 1).min(gh - 1);
                    if next_bot > cur_top {
                        ensure_h(
                            (next_bot + radius).min(gh - 1),
                            &mut h_next,
                            &mut cur_row,
                            &mut carry_row,
                            &mut h_line,
                            &mut ring,
                        );
                        self.compute_v_row(next_bot, &ring, window, &mut v1);
                    } else {
                        v1.copy_from_slice(&v0);
                    }
                }
                let img_row = height - 1 - y;
                let off = (img_row - start_row) * row_bytes;
                Self::upsample_row(&v0, &v1, dy, x_map_ref, &mut dst_chunk[off..off + row_len]);
            }
        };

        if threads <= 1 {
            run_band(0, out_rows);
        } else {
            let chunk_rows = height.div_ceil(threads);
            std::thread::scope(|scope| {
                for (idx, chunk) in out_rows.chunks_mut(chunk_rows * row_bytes).enumerate() {
                    let start_row = idx * chunk_rows;
                    scope.spawn(move || run_band(start_row, chunk));
                }
            });
        }
        true
    }

    fn blur_rgba_stepn_in_place(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        let radius = self.weights.len() - 1;
        let window = 2 * radius + 1;
        let ramp = self.ramp();
        let x_map = self.make_x_map(width);
        let step_i = self.step as isize;
        let step_f = self.step as f64;
        let border_i = self.border as isize;
        let border_f = self.border as f64;
        let gw = self.width;
        let gh = self.height;
        let max_y_i = (height - 1) as isize;
        let row_len = width * 4;
        let threads = thread_count(width * height, height);
        let chunk_rows = height.div_ceil(threads);

        let mut halos: Vec<(usize, Vec<u8>, Vec<u8>)> = Vec::with_capacity(threads);
        for idx in 0..threads {
            let start_row = idx * chunk_rows;
            if start_row >= height {
                break;
            }
            let end_row = (start_row + chunk_rows).min(height);
            let y_min = height - end_row;
            let y_max = height - 1 - start_row;
            let top_min = (((y_min as f64 + 0.5) / step_f + border_f - 0.5).max(0.0) as usize).min(gh - 1);
            let top_max = (((y_max as f64 + 0.5) / step_f + border_f - 0.5).max(0.0) as usize).min(gh - 1);
            let bot_max = (top_max + 1).min(gh - 1);
            let hr_first = top_min.saturating_sub(radius);
            let hr_last = (bot_max + radius).min(gh - 1);
            let py_min = ((hr_first as isize - 1 - border_i) * step_i + step_i / 2).clamp(0, max_y_i) as usize;
            let py_max = ((hr_last as isize - border_i) * step_i + step_i / 2 + step_i - 1).clamp(0, max_y_i) as usize;
            let img_min = height - 1 - py_max;
            let img_max = height - 1 - py_min;
            let top_start = img_min.min(start_row);
            let top_halo = Self::copy_halo(pixels, row_bytes, row_len, top_start, start_row);
            let bot_end = (img_max + 1).max(end_row).min(height);
            let bot_halo = Self::copy_halo(pixels, row_bytes, row_len, end_row, bot_end);
            halos.push((top_start, top_halo, bot_halo));
        }

        let ramp_ref = &ramp;
        let x_map_ref = &x_map;
        let active_rows = &mut pixels[..height * row_bytes];
        let run_band = |start_row: usize, band: &mut [u8], top_start: usize, top_halo: &[u8], bot_halo: &[u8]| {
            let band_rows = band.len() / row_bytes;
            let end_row = start_row + band_rows;
            let y_min = height - end_row;
            let y_max = height - 1 - start_row;
            let top_min = (((y_min as f64 + 0.5) / step_f + border_f - 0.5).max(0.0) as usize).min(gh - 1);
            let hr_first = top_min.saturating_sub(radius);
            let mut cur_row = vec![[0.0f32; 4]; gw];
            let mut carry_row = vec![[0.0f32; 4]; gw];
            let mut h_line = vec![[0.0f32; 4]; gw + 2 * radius];
            let mut ring = vec![[0.0f32; 4]; gw.div_ceil(8) * window * 8];
            let mut v0 = vec![[0.0f32; 4]; gw];
            let mut v1 = vec![[0.0f32; 4]; gw];

            for dy in 0..self.step {
                let py =
                    ((hr_first as isize - 1 - border_i) * step_i + step_i / 2 + dy as isize).clamp(0, max_y_i) as usize;
                let src_y = height - 1 - py;
                let srow = Self::read_band_row(
                    src_y, band, start_row, end_row, row_bytes, row_len, top_halo, top_start, bot_halo,
                );
                let mut none: Option<&mut [Ink]> = None;
                let mut nxt: Option<&mut [Ink]> = Some(&mut carry_row);
                self.accumulate_strip_line(srow, width, ramp_ref, 0.0, ramp_ref[dy], &mut none, &mut nxt);
            }

            let mut h_next = hr_first;
            let ensure_h = |need_hr: usize,
                            band_ref: &[u8],
                            h_next: &mut usize,
                            cur_row: &mut Vec<Ink>,
                            carry_row: &mut Vec<Ink>,
                            h_line: &mut [Ink],
                            ring: &mut [Ink]| {
                while *h_next <= need_hr {
                    let hr = *h_next;
                    std::mem::swap(cur_row, carry_row);
                    carry_row.fill([0.0; 4]);
                    let has_next = hr + 1 < gh;
                    for dy in 0..self.step {
                        let py =
                            ((hr as isize - border_i) * step_i + step_i / 2 + dy as isize).clamp(0, max_y_i) as usize;
                        let src_y = height - 1 - py;
                        let srow = Self::read_band_row(
                            src_y, band_ref, start_row, end_row, row_bytes, row_len, top_halo, top_start, bot_halo,
                        );
                        let mut cur_opt: Option<&mut [Ink]> = Some(cur_row.as_mut_slice());
                        let mut nxt_opt: Option<&mut [Ink]> =
                            if has_next { Some(carry_row.as_mut_slice()) } else { None };
                        self.accumulate_strip_line(
                            srow,
                            width,
                            ramp_ref,
                            ramp_ref[self.step - 1 - dy],
                            ramp_ref[dy],
                            &mut cur_opt,
                            &mut nxt_opt,
                        );
                    }
                    h_line[radius..radius + gw].copy_from_slice(cur_row);
                    let first = h_line[radius];
                    let last = h_line[radius + gw - 1];
                    h_line[..radius].fill(first);
                    h_line[radius + gw..].fill(last);
                    let slot = hr % window;
                    self.filter_1d_to_ring(h_line, gw, ring, window, slot);
                    *h_next += 1;
                }
            };

            let bot_min = (top_min + 1).min(gh - 1);
            ensure_h(
                (top_min + radius).min(gh - 1),
                band,
                &mut h_next,
                &mut cur_row,
                &mut carry_row,
                &mut h_line,
                &mut ring,
            );
            self.compute_v_row(top_min, &ring, window, &mut v0);
            if bot_min > top_min {
                ensure_h(
                    (bot_min + radius).min(gh - 1),
                    band,
                    &mut h_next,
                    &mut cur_row,
                    &mut carry_row,
                    &mut h_line,
                    &mut ring,
                );
                self.compute_v_row(bot_min, &ring, window, &mut v1);
            } else {
                v1.copy_from_slice(&v0);
            }
            let mut cur_top = top_min;

            for y in y_min..=y_max {
                let gy = ((y as f64 + 0.5) / step_f + border_f - 0.5).max(0.0);
                let top = (gy as usize).min(gh - 1);
                let dy = (gy - top as f64) as f32;
                while cur_top < top {
                    std::mem::swap(&mut v0, &mut v1);
                    cur_top += 1;
                    let next_bot = (cur_top + 1).min(gh - 1);
                    if next_bot > cur_top {
                        ensure_h(
                            (next_bot + radius).min(gh - 1),
                            band,
                            &mut h_next,
                            &mut cur_row,
                            &mut carry_row,
                            &mut h_line,
                            &mut ring,
                        );
                        self.compute_v_row(next_bot, &ring, window, &mut v1);
                    } else {
                        v1.copy_from_slice(&v0);
                    }
                }
                let img_row = height - 1 - y;
                let off = (img_row - start_row) * row_bytes;
                Self::upsample_row(&v0, &v1, dy, x_map_ref, &mut band[off..off + row_len]);
            }
        };

        if halos.len() <= 1 {
            let (top_start, ref top_halo, ref bot_halo) = halos[0];
            run_band(0, active_rows, top_start, top_halo, bot_halo);
        } else {
            std::thread::scope(|scope| {
                for (idx, (chunk, (top_start, top_halo, bot_halo))) in
                    active_rows.chunks_mut(chunk_rows * row_bytes).zip(halos.iter()).enumerate()
                {
                    let start_row = idx * chunk_rows;
                    let ts = *top_start;
                    let th = top_halo.as_slice();
                    let bh = bot_halo.as_slice();
                    scope.spawn(move || run_band(start_row, chunk, ts, th, bh));
                }
            });
        }
        true
    }

    fn blur_rgba_step1_in_place(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        let radius = self.weights.len() - 1;
        let window = 2 * radius + 1;
        let row_len = width * 4;
        let threads = thread_count(width * height, height);
        let chunk_rows = height.div_ceil(threads);

        let mut halos: Vec<(usize, Vec<u8>, Vec<u8>)> = Vec::with_capacity(threads);
        for idx in 0..threads {
            let start_row = idx * chunk_rows;
            if start_row >= height {
                break;
            }
            let end_row = (start_row + chunk_rows).min(height);
            let top_start = start_row.saturating_sub(radius);
            let top_halo = Self::copy_halo(pixels, row_bytes, row_len, top_start, start_row);
            let bot_end = (end_row + radius).min(height);
            let bot_halo = Self::copy_halo(pixels, row_bytes, row_len, end_row, bot_end);
            halos.push((top_start, top_halo, bot_halo));
        }

        let active_rows = &mut pixels[..height * row_bytes];
        let run_band = |start_row: usize, band: &mut [u8], top_start: usize, top_halo: &[u8], bot_halo: &[u8]| {
            let band_rows = band.len() / row_bytes;
            let end_row = start_row + band_rows;
            let mut h_line = vec![[0.0f32; 4]; width + 2 * radius];
            let mut ring = vec![[0.0f32; 4]; width.div_ceil(8) * window * 8];
            let mut pairs = Vec::with_capacity(radius);
            let fill_row = |src_y: usize, slot: usize, band_ref: &[u8], h_line: &mut [Ink], ring: &mut [Ink]| {
                let srow = Self::read_band_row(
                    src_y, band_ref, start_row, end_row, row_bytes, row_len, top_halo, top_start, bot_halo,
                );
                for (x, px) in srow.chunks_exact(4).enumerate() {
                    h_line[radius + x] = rgba_to_ink(px[0], px[1], px[2], px[3]);
                }
                let first = h_line[radius];
                let last = h_line[radius + width - 1];
                h_line[..radius].fill(first);
                h_line[radius + width..].fill(last);
                self.filter_1d_to_ring(h_line, width, ring, window, slot);
            };
            let first_y = start_row as isize;
            for dt in -(radius as isize)..=(radius as isize) {
                let sy = (first_y + dt).clamp(0, (height - 1) as isize) as usize;
                let slot = (first_y + dt).rem_euclid(window as isize) as usize;
                fill_row(sy, slot, band, &mut h_line, &mut ring);
            }
            for offset in 0..band_rows {
                let y = start_row + offset;
                if offset > 0 {
                    let ty = y + radius;
                    let sy = ty.min(height - 1);
                    fill_row(sy, ty % window, band, &mut h_line, &mut ring);
                }
                let center_slot = y % window;
                pairs.clear();
                for k in 1..=radius {
                    let up_slot = if center_slot >= k { center_slot - k } else { center_slot + window - k };
                    let down_slot = if center_slot + k < window { center_slot + k } else { center_slot + k - window };
                    pairs.push((up_slot, down_slot));
                }
                let dst_row = &mut band[offset * row_bytes..offset * row_bytes + row_len];
                self.filter_v_to_rgba(&ring, window, center_slot, &pairs, width, dst_row);
            }
        };

        if halos.len() <= 1 {
            let (top_start, ref top_halo, ref bot_halo) = halos[0];
            run_band(0, active_rows, top_start, top_halo, bot_halo);
        } else {
            std::thread::scope(|scope| {
                for (idx, (chunk, (top_start, top_halo, bot_halo))) in
                    active_rows.chunks_mut(chunk_rows * row_bytes).zip(halos.iter()).enumerate()
                {
                    let start_row = idx * chunk_rows;
                    let ts = *top_start;
                    let th = top_halo.as_slice();
                    let bh = bot_halo.as_slice();
                    scope.spawn(move || run_band(start_row, chunk, ts, th, bh));
                }
            });
        }
        true
    }

    fn blur_rgba_streaming(&self, src: &[u8], dst: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        let radius = self.weights.len() - 1;
        let window = 2 * radius + 1;
        let threads = thread_count(width * height, height);
        let out_rows = &mut dst[..height * row_bytes];
        let run_band = |start_row: usize, dst_chunk: &mut [u8]| {
            let band_rows = dst_chunk.len() / row_bytes;
            let mut h_line = vec![[0.0f32; 4]; width + 2 * radius];
            let mut ring = vec![[0.0f32; 4]; width.div_ceil(8) * window * 8];
            let mut pairs = Vec::with_capacity(radius);
            let mut fill_row = |src_y: usize, slot: usize, ring: &mut [Ink]| {
                let srow = &src[src_y * row_bytes..src_y * row_bytes + width * 4];
                for (x, px) in srow.chunks_exact(4).enumerate() {
                    h_line[radius + x] = rgba_to_ink(px[0], px[1], px[2], px[3]);
                }
                let first = h_line[radius];
                let last = h_line[radius + width - 1];
                h_line[..radius].fill(first);
                h_line[radius + width..].fill(last);
                self.filter_1d_to_ring(&h_line, width, ring, window, slot);
            };
            let first_y = start_row as isize;
            for dt in -(radius as isize)..=(radius as isize) {
                let sy = (first_y + dt).clamp(0, (height - 1) as isize) as usize;
                let slot = (first_y + dt).rem_euclid(window as isize) as usize;
                fill_row(sy, slot, &mut ring);
            }
            for offset in 0..band_rows {
                let y = start_row + offset;
                if offset > 0 {
                    let ty = y + radius;
                    let sy = ty.min(height - 1);
                    fill_row(sy, ty % window, &mut ring);
                }
                let center_slot = y % window;
                pairs.clear();
                for k in 1..=radius {
                    let up_slot = if center_slot >= k { center_slot - k } else { center_slot + window - k };
                    let down_slot = if center_slot + k < window { center_slot + k } else { center_slot + k - window };
                    pairs.push((up_slot, down_slot));
                }
                let dst_row = &mut dst_chunk[offset * row_bytes..offset * row_bytes + width * 4];
                self.filter_v_to_rgba(&ring, window, center_slot, &pairs, width, dst_row);
            }
        };
        if threads <= 1 {
            run_band(0, out_rows);
        } else {
            let chunk_rows = height.div_ceil(threads);
            std::thread::scope(|scope| {
                for (idx, chunk) in out_rows.chunks_mut(chunk_rows * row_bytes).enumerate() {
                    let start_row = idx * chunk_rows;
                    scope.spawn(move || run_band(start_row, chunk));
                }
            });
        }
        true
    }

    fn vertical_pass(&self, output: &mut [Ink]) {
        let radius = self.weights.len() - 1;
        let tile = self.width.min(16);
        let window = 2 * radius + 1;
        let mut ring = vec![[0.0; 4]; 2 * window * tile];
        let mut start = 0;
        while start < self.width {
            let length = tile.min(self.width - start);
            for t in -(radius as isize)..=(radius as isize) {
                let row = t.clamp(0, (self.height - 1) as isize) as usize;
                let slot = if t < 0 { (t + window as isize) as usize } else { t as usize };
                let target = slot * tile;
                let source = row * self.width + start;
                ring[target..target + length].copy_from_slice(&output[source..source + length]);
                let mirror = target + window * tile;
                ring[mirror..mirror + length].copy_from_slice(&output[source..source + length]);
            }
            for y in 0..self.height {
                if y > 0 {
                    let t = y + radius;
                    let row = t.min(self.height - 1);
                    let slot = t % window;
                    let target = slot * tile;
                    let source = row * self.width + start;
                    ring[target..target + length].copy_from_slice(&output[source..source + length]);
                    let mirror = target + window * tile;
                    ring[mirror..mirror + length].copy_from_slice(&output[source..source + length]);
                }
                let slot = y % window;
                let center = (slot + if slot < radius { window } else { 0 }) * tile;
                let dest = y * self.width + start;
                self.filter_1d(&ring, length, &mut output[dest..dest + length], center, tile);
            }
            start += length;
        }
    }

    fn filter_1d(&self, source: &[Ink], length: usize, dest: &mut [Ink], center: usize, stride: usize) {
        let radius = self.weights.len() - 1;
        let w0 = self.weights[0];
        let mut i = 0;
        while i + 8 <= length {
            let c = center + i;
            let mut a0 = scale4(source[c], w0);
            let mut a1 = scale4(source[c + 1], w0);
            let mut a2 = scale4(source[c + 2], w0);
            let mut a3 = scale4(source[c + 3], w0);
            let mut a4 = scale4(source[c + 4], w0);
            let mut a5 = scale4(source[c + 5], w0);
            let mut a6 = scale4(source[c + 6], w0);
            let mut a7 = scale4(source[c + 7], w0);
            let mut offset = stride;
            for k in 1..=radius {
                let w = self.weights[k];
                let lo = &source[c - offset..c - offset + 8];
                let hi = &source[c + offset..c + offset + 8];
                a0 = add4(a0, scale4(add4(lo[0], hi[0]), w));
                a1 = add4(a1, scale4(add4(lo[1], hi[1]), w));
                a2 = add4(a2, scale4(add4(lo[2], hi[2]), w));
                a3 = add4(a3, scale4(add4(lo[3], hi[3]), w));
                a4 = add4(a4, scale4(add4(lo[4], hi[4]), w));
                a5 = add4(a5, scale4(add4(lo[5], hi[5]), w));
                a6 = add4(a6, scale4(add4(lo[6], hi[6]), w));
                a7 = add4(a7, scale4(add4(lo[7], hi[7]), w));
                offset += stride;
            }
            dest[i] = a0;
            dest[i + 1] = a1;
            dest[i + 2] = a2;
            dest[i + 3] = a3;
            dest[i + 4] = a4;
            dest[i + 5] = a5;
            dest[i + 6] = a6;
            dest[i + 7] = a7;
            i += 8;
        }
        while i < length {
            let c = center + i;
            let mut color = scale4(source[c], w0);
            let mut offset = stride;
            for k in 1..=radius {
                color = add4(color, scale4(add4(source[c - offset], source[c + offset]), self.weights[k]));
                offset += stride;
            }
            dest[i] = color;
            i += 1;
        }
    }

    fn ramp(&self) -> Vec<f32> {
        let denom = (2 * self.step * self.step) as f32;
        (0..self.step).map(|k| (2 * k + 1) as f32 / denom).collect()
    }

    pub fn downsample(&self, pixel: &mut impl FnMut(isize, isize) -> Ink, output: &mut [Ink]) {
        let ramp = self.ramp();
        let step = self.step as isize;
        let border = self.border as isize;
        for row in -1..self.height as isize {
            for dy in 0..self.step {
                let y = (row - border) * step + step / 2 + dy as isize;
                self.add_samples(row, dy, &ramp, output, |x| pixel(x, y));
            }
        }
    }

    pub fn downsample_row(&self, row: isize, dy: usize, src_row: &[Ink], output: &mut [Ink]) -> bool {
        if src_row.is_empty()
            || dy >= self.step
            || row < -1
            || row >= self.height as isize
            || output.len() != self.width.saturating_mul(self.height)
        {
            return false;
        }
        self.add_line(row, dy, src_row, &self.ramp(), output);
        true
    }

    fn add_line(&self, row: isize, dy: usize, src_row: &[Ink], ramp: &[f32], output: &mut [Ink]) {
        let max_x = (src_row.len() - 1) as isize;
        self.add_samples(row, dy, ramp, output, |x| src_row[x.clamp(0, max_x) as usize]);
    }

    fn add_samples(
        &self,
        row: isize,
        dy: usize,
        ramp: &[f32],
        output: &mut [Ink],
        mut pixel: impl FnMut(isize) -> Ink,
    ) {
        let step = self.step as isize;
        let border = self.border as isize;
        let mut carry = [0.0f32; 4];
        for column in -1..self.width as isize {
            let left = (column - border) * step + step / 2;
            let mut sum = carry;
            carry = [0.0; 4];
            for dx in 0..self.step {
                let sample = pixel(left + dx as isize);
                sum = add4(sum, scale4(sample, ramp[self.step - 1 - dx]));
                carry = add4(carry, scale4(sample, ramp[dx]));
            }
            if column < 0 {
                continue;
            }
            let col = column as usize;
            if row >= 0 {
                let idx = row as usize * self.width + col;
                output[idx] = add4(output[idx], scale4(sum, ramp[self.step - 1 - dy]));
            }
            if row + 1 < self.height as isize {
                let idx = (row + 1) as usize * self.width + col;
                output[idx] = add4(output[idx], scale4(sum, ramp[dy]));
            }
        }
    }

    pub fn downsample_slice_into(
        &self,
        source: &[Ink],
        src_width: usize,
        src_height: usize,
        output: &mut [Ink],
    ) -> bool {
        if src_width == 0
            || src_height == 0
            || source.len() != src_width.saturating_mul(src_height)
            || output.len() != self.width.saturating_mul(self.height)
        {
            return false;
        }
        output.fill([0.0; 4]);
        self.downsample_slice(source, src_width, src_height, output);
        true
    }

    pub fn blur_grid(&self, output: &mut [Ink]) -> bool {
        if output.len() != self.width.saturating_mul(self.height) {
            return false;
        }
        self.blur_rows(output, |_, line, row| line.copy_from_slice(row));
        true
    }

    fn blur_rows(&self, output: &mut [Ink], read: impl Fn(usize, &mut [Ink], &[Ink]) + Sync) {
        let radius = self.weights.len() - 1;
        let threads = thread_count(self.width * self.height, self.height);
        let run_h = |start: usize, chunk: &mut [Ink]| {
            let mut line = vec![[0.0; 4]; self.width + 2 * radius];
            for (offset, row) in chunk.chunks_exact_mut(self.width).enumerate() {
                read(start + offset, &mut line[radius..radius + self.width], row);
                self.blur_line(&mut line, row);
            }
        };
        if threads <= 1 {
            run_h(0, output);
        } else {
            let rows = self.height.div_ceil(threads);
            std::thread::scope(|scope| {
                for (i, chunk) in output.chunks_mut(rows * self.width).enumerate() {
                    scope.spawn(move || run_h(i * rows, chunk));
                }
            });
        }
        self.vertical_pass(output);
    }

    fn blur_line(&self, line: &mut [Ink], row: &mut [Ink]) {
        let radius = self.weights.len() - 1;
        let first = line[radius];
        let last = line[radius + self.width - 1];
        line[..radius].fill(first);
        line[radius + self.width..].fill(last);
        self.filter_1d(line, self.width, row, radius, 1);
    }

    fn downsample_slice(&self, source: &[Ink], src_width: usize, src_height: usize, output: &mut [Ink]) {
        let max_x = (src_width - 1) as isize;
        let max_y = (src_height - 1) as isize;
        self.downsample(
            &mut |x, y| {
                let cx = x.clamp(0, max_x) as usize;
                let cy = y.clamp(0, max_y) as usize;
                source[cy * src_width + cx]
            },
            output,
        );
    }
}

#[derive(Clone, Debug)]
pub struct ColorCube {
    colors: Vec<Ink>,
    dimension: usize,
}

impl ColorCube {
    pub fn new(data: &[u8], dimension: usize) -> Option<Self> {
        if !(2..=128).contains(&dimension) {
            return None;
        }
        let entries_count = dimension * dimension * dimension;
        if data.len() != entries_count * 16 {
            return None;
        }
        let mut colors = Vec::with_capacity(entries_count);
        for chunk in data.chunks_exact(16) {
            let r = f32::from_le_bytes([chunk[0], chunk[1], chunk[2], chunk[3]]);
            let g = f32::from_le_bytes([chunk[4], chunk[5], chunk[6], chunk[7]]);
            let b = f32::from_le_bytes([chunk[8], chunk[9], chunk[10], chunk[11]]);
            let a = f32::from_le_bytes([chunk[12], chunk[13], chunk[14], chunk[15]]);
            if !(0.0..=1.0).contains(&a)
                || !(0.0..=a).contains(&r)
                || !(0.0..=a).contains(&g)
                || !(0.0..=a).contains(&b)
            {
                return None;
            }
            colors.push([r, g, b, a]);
        }
        Some(Self { colors, dimension })
    }

    pub fn dimension(&self) -> usize {
        self.dimension
    }

    pub fn colors(&self) -> &[Ink] {
        &self.colors
    }

    #[inline(always)]
    fn sample_cell(&self, r: usize, g: usize, b: usize, x: f32, y: f32, z: f32) -> Ink {
        let dim = self.dimension;
        let index = (b * dim + g) * dim + r;
        let next_row = index + dim;
        let plane = index + dim * dim;
        let c000 = self.colors[index];
        let c100 = self.colors[index + 1];
        let c010 = self.colors[next_row];
        let c110 = self.colors[next_row + 1];
        let c001 = self.colors[plane];
        let c101 = self.colors[plane + 1];
        let c011 = self.colors[plane + dim];
        let c111 = self.colors[plane + dim + 1];
        let first = add4(c000, scale4(sub4(c100, c000), x));
        let middle = add4(first, scale4(sub4(add4(c010, scale4(sub4(c110, c010), x)), first), y));
        let low = add4(c001, scale4(sub4(c101, c001), x));
        let high = add4(low, scale4(sub4(add4(c011, scale4(sub4(c111, c011), x)), low), y));
        add4(middle, scale4(sub4(high, middle), z))
    }

    #[inline(always)]
    pub fn lookup(&self, pixel: Ink) -> Ink {
        let dim = self.dimension;
        let scale = (dim - 1) as f32;
        let red = swift_min_f32(1.0, swift_max_f32(0.0, pixel[0])) * scale;
        let green = swift_min_f32(1.0, swift_max_f32(0.0, pixel[1])) * scale;
        let blue = swift_min_f32(1.0, swift_max_f32(0.0, pixel[2])) * scale;
        let max_cell = dim - 2;
        let r = (red as usize).min(max_cell);
        let g = (green as usize).min(max_cell);
        let b = (blue as usize).min(max_cell);
        self.sample_cell(r, g, b, red - r as f32, green - g as f32, blue - b as f32)
    }

    pub fn apply_row(&self, line: &mut [Ink]) {
        for pixel in line.iter_mut() {
            *pixel = colored(*pixel, |c| self.lookup(c));
        }
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        const CACHE_LIMIT: usize = 1 << 14;
        const CACHE_MIN: usize = 256;
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let rows = &mut pixels[..height * row_bytes];
        if width * height < CACHE_MIN {
            for row in rows.chunks_exact_mut(row_bytes) {
                for px in row[..width * 4].chunks_exact_mut(4) {
                    let a = px[3];
                    if a == 255 {
                        let out = self.lookup([
                            BYTE_TO_F32[px[0] as usize],
                            BYTE_TO_F32[px[1] as usize],
                            BYTE_TO_F32[px[2] as usize],
                            1.0,
                        ]);
                        px.copy_from_slice(&ink_to_rgba(out));
                    } else if a == 0 {
                        px[0] = 0;
                        px[1] = 0;
                        px[2] = 0;
                    } else {
                        let ink = rgba_to_ink(px[0], px[1], px[2], a);
                        px.copy_from_slice(&ink_to_rgba(colored(ink, |c| self.lookup(c))));
                    }
                }
            }
            return true;
        }
        let scale = (self.dimension - 1) as f32;
        let max_cell = self.dimension - 2;
        let mut axis = [(0usize, 0.0f32); 256];
        for (i, slot) in axis.iter_mut().enumerate() {
            let v = BYTE_TO_F32[i] * scale;
            let c = (v as usize).min(max_cell);
            *slot = (c, v - c as f32);
        }
        let axis_ref = &axis;
        let threads = thread_count(width * height, height);
        let run = |chunk: &mut [u8]| {
            let chunk_pixels = (chunk.len() / row_bytes) * width;
            let mut cache = vec![(0u32, [0u8; 4]); chunk_pixels.clamp(1, CACHE_LIMIT).next_power_of_two()];
            let mask = cache.len() - 1;
            for row in chunk.chunks_exact_mut(row_bytes) {
                for px in row[..width * 4].chunks_exact_mut(4) {
                    let a = px[3];
                    if a == 255 {
                        let key = u32::from_le_bytes([px[0], px[1], px[2], 1]);
                        let slot = (key.wrapping_mul(0x9e37_79b1) >> 16) as usize & mask;
                        if cache[slot].0 == key {
                            px.copy_from_slice(&cache[slot].1);
                        } else {
                            let (ri, x) = axis_ref[px[0] as usize];
                            let (gi, y) = axis_ref[px[1] as usize];
                            let (bi, z) = axis_ref[px[2] as usize];
                            let out = ink_to_rgba(self.sample_cell(ri, gi, bi, x, y, z));
                            cache[slot] = (key, out);
                            px.copy_from_slice(&out);
                        }
                    } else if a == 0 {
                        px[0] = 0;
                        px[1] = 0;
                        px[2] = 0;
                    } else {
                        let ink = rgba_to_ink(px[0], px[1], px[2], a);
                        px.copy_from_slice(&ink_to_rgba(colored(ink, |c| self.lookup(c))));
                    }
                }
            }
        };
        if threads <= 1 {
            run(rows);
        } else {
            let chunk_bytes = height.div_ceil(threads) * row_bytes;
            std::thread::scope(|scope| {
                for chunk in rows.chunks_mut(chunk_bytes) {
                    scope.spawn(move || run(chunk));
                }
            });
        }
        true
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Curve {
    segments: [Ink; 4],
}

impl Curve {
    pub fn new(a: f32, b: f32, c: f32, d: f32, e: f32) -> Self {
        let left = (a - 2.0 * b) + c;
        let middle = (b - 2.0 * c) + d;
        let right = (c - 2.0 * d) + e;
        let centre = ((4.0 * middle - left) - right) / 14.0;
        let first = (left - centre) / 4.0;
        let last = (right - centre) / 4.0;
        Self { segments: [[a, b, 0.0, first], [b, c, first, centre], [c, d, centre, last], [d, e, last, 0.0]] }
    }

    #[inline(always)]
    pub fn value(&self, input: f32) -> f32 {
        let x = swift_min_f32(1.0, swift_max_f32(0.0, input)) * 4.0;
        let [first, second, third, last] = self.segments;
        let (start, p) = if x >= 1.0 { (1.0, second) } else { (0.0, first) };
        let (start, p) = if x >= 2.0 { (2.0, third) } else { (start, p) };
        let (start, p) = if x >= 3.0 { (3.0, last) } else { (start, p) };
        let t = x - start;
        let u = 1.0 - t;
        u * (p[0] + (u * u - 1.0) * p[2]) + t * (p[1] + (t * t - 1.0) * p[3])
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let mut lut = [0u8; 256];
        for (i, slot) in lut.iter_mut().enumerate() {
            let v = swift_min_f32(1.0, swift_max_f32(0.0, self.value(i as f32 / 255.0)));
            *slot = byte(v * 255.0);
        }
        let threads = thread_count_with(width * height, height, 1 << 19);
        let rows = &mut pixels[..height * row_bytes];
        let run = |chunk: &mut [u8]| {
            for row in chunk.chunks_exact_mut(row_bytes) {
                for px in row[..width * 4].chunks_exact_mut(4) {
                    let a = px[3];
                    if a == 255 {
                        px[0] = lut[px[0] as usize];
                        px[1] = lut[px[1] as usize];
                        px[2] = lut[px[2] as usize];
                    } else if a == 0 {
                        px[0] = 0;
                        px[1] = 0;
                        px[2] = 0;
                    } else {
                        let ink = rgba_to_ink(px[0], px[1], px[2], a);
                        let out = colored(ink, |c| [self.value(c[0]), self.value(c[1]), self.value(c[2]), 1.0]);
                        px.copy_from_slice(&ink_to_rgba(out));
                    }
                }
            }
        };
        if threads <= 1 {
            run(rows);
        } else {
            let chunk_bytes = height.div_ceil(threads) * row_bytes;
            std::thread::scope(|scope| {
                for chunk in rows.chunks_mut(chunk_bytes) {
                    scope.spawn(move || run(chunk));
                }
            });
        }
        true
    }
}

#[derive(Clone, Debug)]
pub struct HighlightsAndShadows {
    contrast: f32,
    darken: bool,
    saturation: [f32; 3],
    response: Box<[Ink; 257]>,
}

impl HighlightsAndShadows {
    pub fn new(highlights: f64, shadows: f64) -> Option<Self> {
        if !highlights.is_finite() || !shadows.is_finite() {
            return None;
        }
        let light = swift_min_f64(1.0, swift_max_f64(0.0, highlights)) as f32;
        let shade = swift_min_f64(1.0, swift_max_f64(-1.0, shadows)) as f32;
        Some(Self::from_clamped(light, shade))
    }

    fn sample(position: f32, values: &[f32; 9]) -> f32 {
        let x = position * 8.0;
        let i = (x as usize).min(7);
        values[i] + (values[i + 1] - values[i]) * (x - i as f32)
    }

    fn from_clamped(highlights: f32, shadows: f32) -> Self {
        let lift = swift_max_f32(0.0, shadows);
        let darken = shadows < 0.0;
        let contrast = Self::sample(shadows.abs(), &[0.0, 0.003, 0.018, 0.037, 0.05, 0.0625, 0.075, 0.0875, 0.1]);
        let saturation = [0.17 - 0.115 * lift, 0.083 - 0.027 * lift, 0.026 - 0.026 * lift];
        let black = if darken { 0.0 } else { contrast / 2.0 };
        let dark = Self::sample(lift, &[0.0, 0.008, 0.037, 0.084, 0.117, 0.154, 0.199, 0.233, 0.247]);
        let middle = Self::sample(lift, &[0.0, 0.024, 0.092, 0.179, 0.238, 0.34, 0.457, 0.532, 0.552]);
        let bright = Self::sample(lift, &[0.0, 0.039, 0.138, 0.241, 0.298, 0.397, 0.537, 0.65, 0.683]);
        let shadow = Curve::new(black, dark, middle, bright, bright);
        let blend = 0.27 - 0.09 * lift;
        let gain = Self::sample(highlights, &[0.5712, 0.716, 0.8503, 0.9367, 0.9744, 0.9841, 0.9901, 0.9975, 1.0]);
        let offset = swift_max_f32(0.0, (1.0 - highlights) * (0.07 - 0.1 * highlights));
        let weights = [0.0, 0.0072, 0.0625, 0.1763, 0.3308, 0.4937, 0.6495, 0.8185, 1.0];
        let mut response = Box::new([[0.0f32; 4]; 257]);
        for (index, slot) in response.iter_mut().enumerate() {
            let x = index as f32 / 256.0;
            let toe = x * 16.0;
            let up = if toe < 1.0 {
                black + ((dark - black) * toe) * (1.0 + (0.45 * lift) * (1.0 - toe))
            } else {
                shadow.value(x.sqrt())
            };
            let down = (offset + x) - gain * x.powf(2.0 - highlights);
            let chroma = blend + (1.0 - blend) * x.powf(0.9 - 0.43 * lift);
            *slot = [(up * (1.0 - x)) * (1.0 - x), Self::sample(x, &weights), down, chroma];
        }
        Self { contrast, darken, saturation, response }
    }

    #[inline(always)]
    fn lookup(&self, value: f32) -> Ink {
        let x = swift_min_f32(1.0, swift_max_f32(0.0, value)) * 256.0;
        let i = (x as usize).min(255);
        let a = self.response[i];
        let b = self.response[i + 1];
        add4(a, scale4(sub4(b, a), x - i as f32))
    }

    #[inline(always)]
    fn lookup_lane(&self, value: f32, lane: usize) -> f32 {
        let x = swift_min_f32(1.0, swift_max_f32(0.0, value)) * 256.0;
        let i = (x as usize).min(255);
        let a = self.response[i][lane];
        let b = self.response[i + 1][lane];
        a + (b - a) * (x - i as f32)
    }

    #[inline(always)]
    pub fn apply(&self, color: Ink, linear: bool) -> Ink {
        let peak = swift_min_f32(1.0, swift_max_f32(swift_max_f32(swift_max_f32(0.0, color[0]), color[1]), color[2]));
        if !(peak > 0.0) {
            return [0.0, 0.0, 0.0, 1.0];
        }
        let weights = self.lookup(peak);
        let rx = swift_min_f32(peak, swift_max_f32(0.0, color[0])) / peak;
        let ry = swift_min_f32(peak, swift_max_f32(0.0, color[1])) / peak;
        let rz = swift_min_f32(peak, swift_max_f32(0.0, color[2])) / peak;
        let bx = (rx - 1.0) * self.saturation[0];
        let by = (ry - 1.0) * self.saturation[1];
        let bz = (rz - 1.0) * self.saturation[2];
        let shift = ((bx + by) + bz) * swift_min_f32(1.0, peak * 32.0);
        let green = swift_max_f32(0.0, (ry - 0.5 * rx) - 0.25 * rz);
        let amount =
            if self.darken { swift_min_f32(self.contrast, 1.7 * peak) * (1.0 - 0.3 * green) } else { self.contrast };
        let channel = |c: f32, ratio: f32| -> f32 {
            if linear && c < 0.0 {
                return c;
            }
            let base = c - self.lookup_lane(c, 2) * weights[1];
            let lift = weights[0] * (self.lookup_lane(ratio, 3) + shift);
            let result = swift_max_f32(0.0, (base + amount * (base - 0.5)) + lift);
            if linear && result.is_finite() { result } else { swift_min_f32(1.0, result) }
        };
        [channel(color[0], rx), channel(color[1], ry), channel(color[2], rz), 1.0]
    }

    pub fn apply_row(&self, line: &mut [Ink], linear: bool) {
        for pixel in line.iter_mut() {
            *pixel = colored(*pixel, |c| self.apply(c, linear));
        }
    }

    #[inline(always)]
    fn apply_opaque_byte(
        &self,
        r: u8,
        g: u8,
        b: u8,
        linear: bool,
        peak_table: &[[f32; 4]; 256],
        down_table: &[f32; 256],
    ) -> [u8; 4] {
        let peak_byte = r.max(g).max(b);
        if peak_byte == 0 {
            return [0, 0, 0, 255];
        }
        let peak = BYTE_TO_F32[peak_byte as usize];
        let c0 = BYTE_TO_F32[r as usize];
        let c1 = BYTE_TO_F32[g as usize];
        let c2 = BYTE_TO_F32[b as usize];
        let [w0, w1, peak_scale, base_amount] = peak_table[peak_byte as usize];
        let rx = c0 / peak;
        let ry = c1 / peak;
        let rz = c2 / peak;
        let bx = (rx - 1.0) * self.saturation[0];
        let by = (ry - 1.0) * self.saturation[1];
        let bz = (rz - 1.0) * self.saturation[2];
        let shift = ((bx + by) + bz) * peak_scale;
        let amount = if self.darken {
            let green = swift_max_f32(0.0, (ry - 0.5 * rx) - 0.25 * rz);
            base_amount * (1.0 - 0.3 * green)
        } else {
            base_amount
        };
        let channel = |c: f32, down: f32, ratio: f32| -> u8 {
            let base = c - down * w1;
            let lift = w0 * (self.lookup_lane(ratio, 3) + shift);
            let result = swift_max_f32(0.0, (base + amount * (base - 0.5)) + lift);
            let out = if linear && result.is_finite() { result } else { swift_min_f32(1.0, result) };
            byte(swift_min_f32(255.0, swift_max_f32(0.0, out * 255.0)))
        };
        [
            channel(c0, down_table[r as usize], rx),
            channel(c1, down_table[g as usize], ry),
            channel(c2, down_table[b as usize], rz),
            255,
        ]
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize, linear: bool) -> bool {
        const CACHE_MIN: usize = 256;
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let rows = &mut pixels[..height * row_bytes];
        if width * height >= CACHE_MIN {
            self.apply_rgba_cached(rows, width, height, row_bytes, linear);
            return true;
        }
        for row in rows.chunks_exact_mut(row_bytes) {
            for px in row[..width * 4].chunks_exact_mut(4) {
                let a = px[3];
                if a == 255 {
                    let out = self.apply(
                        [
                            BYTE_TO_F32[px[0] as usize],
                            BYTE_TO_F32[px[1] as usize],
                            BYTE_TO_F32[px[2] as usize],
                            1.0,
                        ],
                        linear,
                    );
                    px[0] = byte(swift_min_f32(255.0, swift_max_f32(0.0, out[0] * 255.0)));
                    px[1] = byte(swift_min_f32(255.0, swift_max_f32(0.0, out[1] * 255.0)));
                    px[2] = byte(swift_min_f32(255.0, swift_max_f32(0.0, out[2] * 255.0)));
                } else if a == 0 {
                    px[0] = 0;
                    px[1] = 0;
                    px[2] = 0;
                } else {
                    let ink = rgba_to_ink(px[0], px[1], px[2], a);
                    px.copy_from_slice(&ink_to_rgba(colored(ink, |c| self.apply(c, linear))));
                }
            }
        }
        true
    }

    #[inline(never)]
    fn apply_rgba_cached(&self, rows: &mut [u8], width: usize, height: usize, row_bytes: usize, linear: bool) {
        const CACHE_LIMIT: usize = 1 << 14;
        let mut peak_table = [[0.0f32; 4]; 256];
        let mut down_table = [0.0f32; 256];
        for i in 0..256 {
            let v = BYTE_TO_F32[i];
            let w = self.lookup(v);
            let base_amount = if self.darken { swift_min_f32(self.contrast, 1.7 * v) } else { self.contrast };
            peak_table[i] = [w[0], w[1], swift_min_f32(1.0, v * 32.0), base_amount];
            down_table[i] = w[2];
        }
        let peak_ref = &peak_table;
        let down_ref = &down_table;
        let threads = thread_count(width * height, height);
        let run = |chunk: &mut [u8]| {
            let chunk_pixels = (chunk.len() / row_bytes) * width;
            let mut cache = vec![(0u32, [0u8; 4]); chunk_pixels.clamp(1, CACHE_LIMIT).next_power_of_two()];
            let mask = cache.len() - 1;
            for row in chunk.chunks_exact_mut(row_bytes) {
                for px in row[..width * 4].chunks_exact_mut(4) {
                    let a = px[3];
                    if a == 255 {
                        let key = u32::from_le_bytes([px[0], px[1], px[2], 1]);
                        let slot = (key.wrapping_mul(0x9e37_79b1) >> 16) as usize & mask;
                        if cache[slot].0 == key {
                            px.copy_from_slice(&cache[slot].1);
                        } else {
                            let out = self.apply_opaque_byte(px[0], px[1], px[2], linear, peak_ref, down_ref);
                            cache[slot] = (key, out);
                            px.copy_from_slice(&out);
                        }
                    } else if a == 0 {
                        px[0] = 0;
                        px[1] = 0;
                        px[2] = 0;
                    } else {
                        let ink = rgba_to_ink(px[0], px[1], px[2], a);
                        px.copy_from_slice(&ink_to_rgba(colored(ink, |c| self.apply(c, linear))));
                    }
                }
            }
        };
        if threads <= 1 {
            run(rows);
        } else {
            let chunk_bytes = height.div_ceil(threads) * row_bytes;
            std::thread::scope(|scope| {
                for chunk in rows.chunks_mut(chunk_bytes) {
                    scope.spawn(move || run(chunk));
                }
            });
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct WhiteBalance {
    red: [f32; 3],
    green: [f32; 3],
    blue: [f32; 3],
}

impl WhiteBalance {
    pub fn new(neutral: f64, target: f64) -> Option<Self> {
        if !(1667.0..=25000.0).contains(&neutral) || !(1667.0..=25000.0).contains(&target) {
            return None;
        }
        let bt = Self::bradford(target);
        let bn = Self::bradford(neutral);
        let ratio = [bt[0] / bn[0], bt[1] / bn[1], bt[2] / bn[2]];
        let adapt = |cones: [f64; 3]| -> [f32; 3] {
            let vx = cones[0] * ratio[0];
            let vy = cones[1] * ratio[1];
            let vz = cones[2] * ratio[2];
            let r = (2.53844798 * vx - 1.29348257 * vy) - 0.04024325 * vz;
            let g = (-0.14600037 * vx + 1.11662241 * vy) - 0.02232852 * vz;
            let b = (-0.04228838 * vx - 0.07159007 * vy) + 1.02250731 * vz;
            [r as f32, g as f32, b as f32]
        };
        Some(Self {
            red: adapt([0.42265804, 0.05569080, 0.02137924]),
            green: adapt([0.49135664, 0.96155621, 0.08764392]),
            blue: adapt([0.02736450, 0.02318937, 0.98074343]),
        })
    }

    fn bradford(kelvin: f64) -> [f64; 3] {
        let t = 1000.0 / kelvin;
        let x = if kelvin <= 4000.0 {
            ((-0.2661239 * t - 0.2343589) * t + 0.8776956) * t + 0.179910
        } else {
            ((-3.0258469 * t + 2.1070379) * t + 0.2226347) * t + 0.24039
        };
        let y = if kelvin <= 2222.0 {
            ((-1.1063814 * x - 1.34811020) * x + 2.18555832) * x - 0.20219683
        } else if kelvin <= 4000.0 {
            ((-0.9549476 * x - 1.37418593) * x + 2.09137015) * x - 0.16748867
        } else {
            ((3.0817580 * x - 5.8733867) * x + 3.75112997) * x - 0.37001483
        };
        let a = x / y;
        let b = ((1.0 - x) - y) / y;
        [(0.8951 * a + 0.2664) - 0.1614 * b, (-0.7502 * a + 1.7135) + 0.0367 * b, (0.0389 * a - 0.0685) + 1.0296 * b]
    }

    #[inline(always)]
    pub fn apply(&self, color: Ink, linear: bool) -> Ink {
        let r = (self.red[0] * color[0] + self.green[0] * color[1]) + self.blue[0] * color[2];
        let g = (self.red[1] * color[0] + self.green[1] * color[1]) + self.blue[1] * color[2];
        let b = (self.red[2] * color[0] + self.green[2] * color[1]) + self.blue[2] * color[2];
        let channel = |c: f32| if linear && c.is_finite() { c } else { swift_min_f32(1.0, swift_max_f32(0.0, c)) };
        [channel(r), channel(g), channel(b), 1.0]
    }

    pub fn apply_row(&self, line: &mut [Ink], linear: bool) {
        for pixel in line.iter_mut() {
            *pixel = colored(*pixel, |c| self.apply(c, linear));
        }
    }

    /// The opaque pixels of a row, written so that the compiler can work on several pixels at once.
    fn apply_opaque_row(&self, line: &mut [u8], linear: bool) {
        let [r0, r1, r2] = self.red;
        let [g0, g1, g2] = self.green;
        let [b0, b1, b2] = self.blue;
        let channel = |c: f32| if linear && c.is_finite() { c } else { swift_min_f32(1.0, swift_max_f32(0.0, c)) };
        // The clamp leaves a finite value in 0..=255, so `byte`'s saturating cast and add reduce to an i32 cast.
        let to_byte = |c: f32| {
            let scaled = swift_min_f32(255.0, swift_max_f32(0.0, channel(c) * 255.0));
            let whole = scaled as i32;
            (whole + i32::from(scaled - whole as f32 >= 0.5)) as u8
        };
        for [red, green, blue, _] in line.as_chunks_mut::<4>().0 {
            let (r, g, b) = (f32::from(*red) / 255.0, f32::from(*green) / 255.0, f32::from(*blue) / 255.0);
            *red = to_byte((r0 * r + g0 * g) + b0 * b);
            *green = to_byte((r1 * r + g1 * g) + b1 * b);
            *blue = to_byte((r2 * r + g2 * g) + b2 * b);
        }
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize, linear: bool) -> bool {
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let threads = thread_count(width * height, height);
        let rows = &mut pixels[..height * row_bytes];
        let run = |chunk: &mut [u8]| {
            for row in chunk.chunks_exact_mut(row_bytes) {
                let line = &mut row[..width * 4];
                if line.chunks_exact(4).all(|px| px[3] == 255) {
                    self.apply_opaque_row(line, linear);
                    continue;
                }
                for px in line.chunks_exact_mut(4) {
                    let a = px[3];
                    if a == 255 {
                        let out = self.apply(
                            [
                                BYTE_TO_F32[px[0] as usize],
                                BYTE_TO_F32[px[1] as usize],
                                BYTE_TO_F32[px[2] as usize],
                                1.0,
                            ],
                            linear,
                        );
                        px[0] = byte(swift_min_f32(255.0, swift_max_f32(0.0, out[0] * 255.0)));
                        px[1] = byte(swift_min_f32(255.0, swift_max_f32(0.0, out[1] * 255.0)));
                        px[2] = byte(swift_min_f32(255.0, swift_max_f32(0.0, out[2] * 255.0)));
                    } else if a == 0 {
                        px[0] = 0;
                        px[1] = 0;
                        px[2] = 0;
                    } else {
                        let ink = rgba_to_ink(px[0], px[1], px[2], a);
                        px.copy_from_slice(&ink_to_rgba(colored(ink, |c| self.apply(c, linear))));
                    }
                }
            }
        };
        if threads <= 1 {
            run(rows);
        } else {
            let chunk_bytes = height.div_ceil(threads) * row_bytes;
            std::thread::scope(|scope| {
                for chunk in rows.chunks_mut(chunk_bytes) {
                    scope.spawn(move || run(chunk));
                }
            });
        }
        true
    }
}

#[cfg(test)]
mod color_cube_tests {
    use super::*;

    fn build_cube(dim: usize, alpha_scale: f32) -> ColorCube {
        let mut data = Vec::with_capacity(dim * dim * dim * 16);
        let denom = (dim - 1) as f32;
        for b in 0..dim {
            for g in 0..dim {
                for r in 0..dim {
                    let a = (0.3 + 0.7 * (r as f32 / denom)) * alpha_scale;
                    let cr = (r as f32 / denom * 0.7 + g as f32 / denom * 0.25 + 0.05).min(1.0) * a;
                    let cg = (g as f32 / denom * 0.8 + b as f32 / denom * 0.15 + 0.03).min(1.0) * a;
                    let cb = (b as f32 / denom * 0.75 + r as f32 / denom * 0.2 + 0.04).min(1.0) * a;
                    for v in [cr, cg, cb, a] {
                        data.extend_from_slice(&v.to_le_bytes());
                    }
                }
            }
        }
        ColorCube::new(&data, dim).unwrap()
    }

    fn apply_reference(cube: &ColorCube, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) {
        for row in pixels[..height * row_bytes].chunks_exact_mut(row_bytes) {
            for px in row[..width * 4].chunks_exact_mut(4) {
                let a = px[3];
                if a == 255 {
                    let out = cube.lookup([
                        BYTE_TO_F32[px[0] as usize],
                        BYTE_TO_F32[px[1] as usize],
                        BYTE_TO_F32[px[2] as usize],
                        1.0,
                    ]);
                    px.copy_from_slice(&ink_to_rgba(out));
                } else if a == 0 {
                    px[0] = 0;
                    px[1] = 0;
                    px[2] = 0;
                } else {
                    let ink = rgba_to_ink(px[0], px[1], px[2], a);
                    px.copy_from_slice(&ink_to_rgba(colored(ink, |c| cube.lookup(c))));
                }
            }
        }
    }

    fn make_buffer(width: usize, height: usize, row_bytes: usize) -> Vec<u8> {
        let mut buf = vec![0xa5u8; height * row_bytes];
        let mut state = 0x9e37_79b9_7f4a_7c15u64;
        for y in 0..height {
            let row = &mut buf[y * row_bytes..y * row_bytes + width * 4];
            for (x, px) in row.chunks_exact_mut(4).enumerate() {
                state ^= state << 13;
                state ^= state >> 7;
                state ^= state << 17;
                let pick = (x + y * 3) % 11;
                if pick == 0 {
                    px.copy_from_slice(&[0, 0, 0, 255]);
                } else if pick == 1 {
                    px.copy_from_slice(&[255, 255, 255, 255]);
                } else if pick == 2 {
                    px.copy_from_slice(&[12, 34, 56, 0]);
                } else if pick == 3 {
                    px.copy_from_slice(&[200, 120, 40, 100]);
                } else if pick < 7 {
                    let g = (x & 7) as u8 * 32;
                    px.copy_from_slice(&[g, g.wrapping_add(16), 255 - g, 255]);
                } else {
                    px.copy_from_slice(&[state as u8, (state >> 8) as u8, (state >> 16) as u8, 255]);
                }
            }
        }
        buf
    }

    #[test]
    fn color_cube_apply_rgba_matches_reference_bit_for_bit() {
        for dim in [2usize, 3, 16, 32, 64] {
            for alpha_scale in [1.0f32, 0.7] {
                let cube = build_cube(dim, alpha_scale);
                for (w, h, pad) in [(8, 8, 0), (17, 19, 12), (64, 16, 8), (320, 240, 0)] {
                    let row_bytes = w * 4 + pad;
                    let mut actual = make_buffer(w, h, row_bytes);
                    let mut expected = actual.clone();
                    assert!(cube.apply_rgba(&mut actual, w, h, row_bytes));
                    apply_reference(&cube, &mut expected, w, h, row_bytes);
                    assert_eq!(actual, expected, "dim={dim} alpha={alpha_scale} {w}x{h} pad={pad}");
                }
                assert!(!cube.apply_rgba(&mut [0u8; 4], 0, 1, 4));
                assert!(!cube.apply_rgba(&mut [0u8; 4], 1, 0, 4));
                assert!(!cube.apply_rgba(&mut [0u8; 4], 2, 1, 4));
                assert!(!cube.apply_rgba(&mut [0u8; 3], 1, 1, 4));
            }
        }
    }

    #[test]
    fn highlights_and_shadows_apply_rgba_matches_reference_bit_for_bit() {
        for (hi, sh) in [(0.7, 0.4), (0.5, -0.5), (0.0, 0.0), (1.0, 1.0), (1.0, -1.0)] {
            let hs = HighlightsAndShadows::new(hi, sh).unwrap();
            for linear in [false, true] {
                for (w, h, pad) in [(8, 8, 0), (17, 19, 12), (64, 16, 8), (320, 240, 0)] {
                    let row_bytes = w * 4 + pad;
                    let mut actual = make_buffer(w, h, row_bytes);
                    let mut expected = actual.clone();
                    assert!(hs.apply_rgba(&mut actual, w, h, row_bytes, linear));
                    for row in expected[..h * row_bytes].chunks_exact_mut(row_bytes) {
                        for px in row[..w * 4].chunks_exact_mut(4) {
                            let a = px[3];
                            if a == 255 {
                                let out = hs.apply(
                                    [
                                        BYTE_TO_F32[px[0] as usize],
                                        BYTE_TO_F32[px[1] as usize],
                                        BYTE_TO_F32[px[2] as usize],
                                        1.0,
                                    ],
                                    linear,
                                );
                                px[0] = byte(swift_min_f32(255.0, swift_max_f32(0.0, out[0] * 255.0)));
                                px[1] = byte(swift_min_f32(255.0, swift_max_f32(0.0, out[1] * 255.0)));
                                px[2] = byte(swift_min_f32(255.0, swift_max_f32(0.0, out[2] * 255.0)));
                            } else if a == 0 {
                                px[0] = 0;
                                px[1] = 0;
                                px[2] = 0;
                            } else {
                                let ink = rgba_to_ink(px[0], px[1], px[2], a);
                                px.copy_from_slice(&ink_to_rgba(colored(ink, |c| hs.apply(c, linear))));
                            }
                        }
                    }
                    assert_eq!(actual, expected, "hi={hi} sh={sh} linear={linear} {w}x{h} pad={pad}");
                }
                assert!(!hs.apply_rgba(&mut [0u8; 4], 0, 1, 4, linear));
                assert!(!hs.apply_rgba(&mut [0u8; 4], 1, 0, 4, linear));
                assert!(!hs.apply_rgba(&mut [0u8; 4], 2, 1, 4, linear));
                assert!(!hs.apply_rgba(&mut [0u8; 3], 1, 1, 4, linear));
            }
        }
    }
}

#[cfg(test)]
mod white_balance_tests {
    use super::*;

    #[test]
    fn opaque_rows_match_the_per_pixel_result() {
        let mut ramp = vec![255u8; 256 * 256 * 4];
        for (index, px) in ramp.chunks_exact_mut(4).enumerate() {
            px[0] = index as u8;
            px[1] = (index >> 8) as u8;
            px[2] = (index * 7) as u8;
        }
        for (neutral, target) in
            [(6500.0, 5000.0), (5000.0, 6500.0), (2000.0, 25000.0), (25000.0, 1667.0), (4500.0, 4500.0)]
        {
            let balance = WhiteBalance::new(neutral, target).unwrap();
            for linear in [false, true] {
                let mut opaque = ramp.clone();
                assert!(balance.apply_rgba(&mut opaque, 256, 256, 1024, linear));
                for (before, after) in ramp.chunks_exact(4).zip(opaque.chunks_exact(4)) {
                    let ink = [
                        BYTE_TO_F32[before[0] as usize],
                        BYTE_TO_F32[before[1] as usize],
                        BYTE_TO_F32[before[2] as usize],
                        1.0,
                    ];
                    assert_eq!(
                        after,
                        ink_to_rgba(balance.apply(ink, linear)),
                        "{before:?} {neutral} {target} {linear}"
                    );
                }
            }
        }
    }
}
