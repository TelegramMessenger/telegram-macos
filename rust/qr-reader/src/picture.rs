use crate::{QrCode, QrPoint, Scan, codes_in, swift_min_f64};

const MAXIMUM_PIXELS: usize = 16 << 20;
const MINIMUM_SIDE: usize = 21;
const MINIMUM_CONTRAST: u32 = 160;

#[derive(Clone, Debug)]
pub struct QrPicture {
    pub(crate) width: usize,
    pub(crate) scale: f64,
    pub(crate) gray: Vec<u8>,
    pub(crate) offsets: Vec<usize>,
    pub(crate) thresholds: Vec<u8>,
}

impl QrPicture {
    pub fn width(&self) -> usize {
        self.width
    }

    pub fn height(&self) -> usize {
        self.offsets.len()
    }

    pub fn scale(&self) -> f64 {
        self.scale
    }

    pub fn gray(&self) -> &[u8] {
        &self.gray
    }

    pub(crate) fn columns(&self) -> usize {
        (self.width + 7) >> 3
    }

    fn build(
        width: usize,
        height: usize,
        scale: f64,
        mut repeats: impl FnMut(usize) -> bool,
        mut draw: impl FnMut(usize, &mut [u8]),
    ) -> Self {
        let mut offsets = vec![0usize; height];
        for y in 1..height {
            offsets[y] = offsets[y - 1] + if repeats(y) { 0 } else { width };
        }
        let mut gray = vec![0u8; offsets[height - 1] + width];
        for y in 0..height {
            if y == 0 || offsets[y] != offsets[y - 1] {
                let start = offsets[y];
                draw(y, &mut gray[start..start + width]);
            }
        }
        Self { width, scale, gray, offsets, thresholds: Vec::new() }
    }

    pub fn levels_from_rgba(pixels: &[u8], width: usize, height: usize) -> Vec<Self> {
        let Some(row_bytes) = width.checked_mul(4) else {
            return Vec::new();
        };
        if row_bytes.checked_mul(height) != Some(pixels.len()) {
            return Vec::new();
        }
        Self::levels_from_rgba_strided(pixels, width, height, row_bytes)
    }

    pub fn levels_from_rgba_strided(
        pixels: &[u8],
        orig_width: usize,
        orig_height: usize,
        row_bytes: usize,
    ) -> Vec<Self> {
        Self::pixels_from_rgba_strided(pixels, orig_width, orig_height, row_bytes)
            .and_then(QrPixels::levels)
            .unwrap_or_default()
    }

    pub(crate) fn pixels_from_rgba_strided(
        pixels: &[u8],
        orig_width: usize,
        orig_height: usize,
        row_bytes: usize,
    ) -> Option<QrPixels> {
        if orig_width.min(orig_height) < MINIMUM_SIDE {
            return None;
        }
        let active_row = orig_width.checked_mul(4)?;
        let need = row_bytes.checked_mul(orig_height)?;
        if row_bytes < active_row || pixels.len() < need {
            return None;
        }
        let mut rows = QrPixels::new(orig_width, orig_height)?;
        let is_added = if row_bytes == active_row {
            rows.add(&pixels[..need])
        } else {
            pixels.chunks_exact(row_bytes).take(orig_height).all(|row| rows.add(&row[..active_row]))
        };
        is_added.then_some(rows)
    }

    fn pyramid(mut level: Self) -> Vec<Self> {
        let mut levels = Vec::new();
        let mut scratch_w = Vec::new();
        let mut scratch_s = Vec::new();
        let mut scratch_h = [Vec::new(), Vec::new(), Vec::new(), Vec::new(), Vec::new(), Vec::new()];
        loop {
            let half = level.halved();
            level.thresholds = Self::thresholds_with_scratch(
                &half.gray,
                half.width,
                Some(&half.offsets),
                &mut scratch_w,
                &mut scratch_s,
                &mut scratch_h,
            );
            let done = level.width.min(level.height()) < 2 * MINIMUM_SIDE;
            levels.push(level);
            if done {
                return levels;
            }
            level = half;
        }
    }

    fn halved(&self) -> Self {
        let width = self.width;
        let height = self.height();
        let columns = width.div_ceil(2);
        let new_height = height.div_ceil(2);
        let bottom_row = |y: usize| self.offsets[(y * 2 + 1).min(height - 1)];
        Self::build(
            columns,
            new_height,
            self.scale * 2.0,
            |y| bottom_row(y) == self.offsets[y * 2 - 2],
            |y, out_row| {
                let top = self.offsets[y * 2];
                let bottom = bottom_row(y);
                let top_slice = &self.gray[top..top + width];
                let bot_slice = &self.gray[bottom..bottom + width];
                let pairs = width / 2;
                let mut out_chunks = out_row[..pairs].chunks_exact_mut(8);
                let mut t_chunks = top_slice[..pairs * 2].chunks_exact(16);
                let mut b_chunks = bot_slice[..pairs * 2].chunks_exact(16);
                for ((dst, t), b) in (&mut out_chunks).zip(&mut t_chunks).zip(&mut b_chunks) {
                    for k in 0..8 {
                        let i = k * 2;
                        let sum = u16::from(t[i]) + u16::from(t[i + 1]) + u16::from(b[i]) + u16::from(b[i + 1]);
                        dst[k] = ((sum + 2) >> 2) as u8;
                    }
                }
                for ((dst, t), b) in out_chunks
                    .into_remainder()
                    .iter_mut()
                    .zip(t_chunks.remainder().chunks_exact(2))
                    .zip(b_chunks.remainder().chunks_exact(2))
                {
                    let sum = u16::from(t[0]) + u16::from(t[1]) + u16::from(b[0]) + u16::from(b[1]);
                    *dst = ((sum + 2) >> 2) as u8;
                }
                if width & 1 == 1 {
                    let last = width - 1;
                    let sum = u16::from(top_slice[last]) * 2 + u16::from(bot_slice[last]) * 2;
                    out_row[pairs] = ((sum + 2) >> 2) as u8;
                }
            },
        )
    }

    pub fn thresholds(gray: &[u8], width: usize, offsets: Option<&[usize]>) -> Vec<u8> {
        let mut scratch_w = Vec::new();
        let mut scratch_s = Vec::new();
        let mut scratch_h = [Vec::new(), Vec::new(), Vec::new(), Vec::new(), Vec::new(), Vec::new()];
        Self::thresholds_with_scratch(gray, width, offsets, &mut scratch_w, &mut scratch_s, &mut scratch_h)
    }

    #[inline(always)]
    fn edge_u32(a: u8, b: u8) -> (u32, u32) {
        let d = u32::from(a.abs_diff(b));
        let w = if d > 2 { d } else { 0 };
        (w, w * (u32::from(a) + u32::from(b)))
    }

    #[inline(always)]
    fn spread_h_u32(src: &[u32], dst: &mut [u32]) {
        let width = src.len();
        if width == 1 {
            dst[0] = src[0] * 3;
        } else {
            dst[0] = src[0] * 2 + src[1];
            for i in 1..width - 1 {
                dst[i] = src[i - 1] + src[i] + src[i + 1];
            }
            dst[width - 1] = src[width - 2] + src[width - 1] * 2;
        }
    }

    fn thresholds_with_scratch(
        gray: &[u8],
        width: usize,
        offsets: Option<&[usize]>,
        w_grid: &mut Vec<u32>,
        s_grid: &mut Vec<u32>,
        h_bufs: &mut [Vec<u32>; 6],
    ) -> Vec<u8> {
        if width == 0 {
            return Vec::new();
        }
        let height = match offsets {
            Some(o) => o.len(),
            None => gray.len() / width,
        };
        if height == 0 {
            return Vec::new();
        }
        let columns = (width + 3) >> 2;
        let rows = (height + 3) >> 2;
        let total = columns * rows;
        w_grid.clear();
        w_grid.resize(total, 0);
        s_grid.clear();
        s_grid.resize(total, 0);
        let mut copies = 0u32;
        let start_of = |y: usize| match offsets {
            Some(o) => o[y],
            None => y * width,
        };
        let full_cells = width.saturating_sub(1) >> 2;
        let tail_start = full_cells << 2;
        for y in 0..height {
            copies += 1;
            let first = start_of(y);
            let below = start_of((y + 1).min(height - 1));
            if (y & 3) != 3 && y + 1 < height && first == below {
                continue;
            }
            let row = (y >> 2) * columns;
            let cur_row = &gray[first..first + width];
            let below_row = &gray[below..below + width];
            let w_row = &mut w_grid[row..row + columns];
            let s_row = &mut s_grid[row..row + columns];
            let full_blocks = full_cells >> 2;
            let block_tail = full_blocks << 2;
            for cb in 0..full_blocks {
                let x = cb << 4;
                let a: &[u8; 16] = cur_row[x..x + 16].try_into().unwrap();
                let r: &[u8; 16] = cur_row[x + 1..x + 17].try_into().unwrap();
                let d: &[u8; 16] = below_row[x..x + 16].try_into().unwrap();
                let mut wr = [0u16; 16];
                let mut sr = [0u32; 16];
                let mut wd = [0u16; 16];
                let mut sd = [0u32; 16];
                for i in 0..16 {
                    let c = a[i];
                    let ri = r[i];
                    let di = d[i];
                    let dr = c.abs_diff(ri);
                    let dd = c.abs_diff(di);
                    let wr_i = if dr > 2 { u16::from(dr) } else { 0 };
                    let wd_i = if dd > 2 { u16::from(dd) } else { 0 };
                    wr[i] = wr_i;
                    sr[i] = u32::from(wr_i) * u32::from(u16::from(c) + u16::from(ri));
                    wd[i] = wd_i;
                    sd[i] = u32::from(wd_i) * u32::from(u16::from(c) + u16::from(di));
                }
                let cx = cb << 2;
                let w_out = &mut w_row[cx..cx + 4];
                let s_out = &mut s_row[cx..cx + 4];
                for k in 0..4 {
                    let i = k << 2;
                    w_out[k] += u32::from(wr[i] + wr[i + 1] + wr[i + 2] + wr[i + 3]) * copies
                        + u32::from(wd[i] + wd[i + 1] + wd[i + 2] + wd[i + 3]);
                    s_out[k] += (sr[i] + sr[i + 1] + sr[i + 2] + sr[i + 3]) * copies
                        + (sd[i] + sd[i + 1] + sd[i + 2] + sd[i + 3]);
                }
            }
            for cx in block_tail..full_cells {
                let base = cx << 2;
                let c0 = cur_row[base];
                let c1 = cur_row[base + 1];
                let c2 = cur_row[base + 2];
                let c3 = cur_row[base + 3];
                let c4 = cur_row[base + 4];
                let (wr0, sr0) = Self::edge_u32(c0, c1);
                let (wr1, sr1) = Self::edge_u32(c1, c2);
                let (wr2, sr2) = Self::edge_u32(c2, c3);
                let (wr3, sr3) = Self::edge_u32(c3, c4);
                let (wd0, sd0) = Self::edge_u32(c0, below_row[base]);
                let (wd1, sd1) = Self::edge_u32(c1, below_row[base + 1]);
                let (wd2, sd2) = Self::edge_u32(c2, below_row[base + 2]);
                let (wd3, sd3) = Self::edge_u32(c3, below_row[base + 3]);
                w_row[cx] += (wr0 + wr1 + wr2 + wr3) * copies + (wd0 + wd1 + wd2 + wd3);
                s_row[cx] += (sr0 + sr1 + sr2 + sr3) * copies + (sd0 + sd1 + sd2 + sd3);
            }
            for x in tail_start..width {
                let value = cur_row[x];
                let right = if x + 1 < width { cur_row[x + 1] } else { value };
                let down = below_row[x];
                let (wr, sr) = Self::edge_u32(value, right);
                let (wd, sd) = Self::edge_u32(value, down);
                let cx = x >> 2;
                w_row[cx] += wr * copies + wd;
                s_row[cx] += sr * copies + sd;
            }
            copies = 0;
        }
        for buf in h_bufs.iter_mut() {
            buf.resize(columns, 0);
        }
        let (hw, hs) = h_bufs.split_at_mut(3);
        Self::spread_h_u32(&w_grid[..columns], &mut hw[0]);
        Self::spread_h_u32(&s_grid[..columns], &mut hs[0]);
        if rows > 1 {
            Self::spread_h_u32(&w_grid[columns..2 * columns], &mut hw[1]);
            Self::spread_h_u32(&s_grid[columns..2 * columns], &mut hs[1]);
        }
        let mut out = vec![0u8; total];
        for row in 0..rows {
            if row >= 1 && row + 1 < rows {
                let next_start = (row + 1) * columns;
                let slot = (row + 1) % 3;
                Self::spread_h_u32(&w_grid[next_start..next_start + columns], &mut hw[slot]);
                Self::spread_h_u32(&s_grid[next_start..next_start + columns], &mut hs[slot]);
            }
            let p = if row == 0 { 0 } else { (row - 1) % 3 };
            let c = row % 3;
            let n = if row + 1 < rows { (row + 1) % 3 } else { c };
            let dst = &mut out[row * columns..(row + 1) * columns];
            let wp = &hw[p];
            let wc = &hw[c];
            let wn = &hw[n];
            let sp = &hs[p];
            let sc = &hs[c];
            let sn = &hs[n];
            for col in 0..columns {
                let w = wp[col] + wc[col] + wn[col];
                if w >= MINIMUM_CONTRAST {
                    let s = sp[col] + sc[col] + sn[col];
                    dst[col] = ((s / w + 1) / 2).min(255) as u8;
                }
            }
        }
        out
    }

    pub fn spread(values: &[i64], width: usize, center: i64) -> Vec<i64> {
        let mut result = values.to_vec();
        let mut tmp = Vec::with_capacity(values.len());
        Self::spread_in_place(&mut result, &mut tmp, width, center);
        result
    }

    pub(crate) fn spread_in_place(values: &mut [i64], tmp: &mut Vec<i64>, width: usize, center: i64) {
        let count = values.len();
        if width == 0 || count == 0 || count % width != 0 {
            return;
        }
        tmp.resize(count, 0);
        let rows = count / width;
        for row in 0..rows {
            let start = row * width;
            let src = &values[start..start + width];
            let dst = &mut tmp[start..start + width];
            if width == 1 {
                dst[0] = src[0] + center * src[0] + src[0];
            } else {
                dst[0] = src[0] + center * src[0] + src[1];
                for i in 1..width - 1 {
                    dst[i] = src[i - 1] + center * src[i] + src[i + 1];
                }
                dst[width - 1] = src[width - 2] + center * src[width - 1] + src[width - 1];
            }
        }
        for row in 0..rows {
            let prev = if row == 0 { 0 } else { (row - 1) * width };
            let cur = row * width;
            let next = if row + 1 < rows { (row + 1) * width } else { cur };
            let s_prev = &tmp[prev..prev + width];
            let s_cur = &tmp[cur..cur + width];
            let s_next = &tmp[next..next + width];
            let dst = &mut values[cur..cur + width];
            for i in 0..width {
                dst[i] = s_prev[i] + center * s_cur[i] + s_next[i];
            }
        }
    }

    #[inline(always)]
    pub(crate) fn difference_xy(&self, x: usize, y: usize) -> i32 {
        i32::from(self.gray[self.offsets[y] + x]) - i32::from(self.thresholds[(y >> 3) * self.columns() + (x >> 3)])
    }

    #[inline(always)]
    pub(crate) fn difference_point(&self, place: QrPoint) -> f64 {
        let x = ((place.x / self.scale) as isize).clamp(0, (self.width - 1) as isize) as usize;
        let y = ((place.y / self.scale) as isize).clamp(0, (self.height() - 1) as isize) as usize;
        self.value(place) - f64::from(self.thresholds[(y >> 3) * self.columns() + (x >> 3)])
    }

    #[inline(always)]
    pub(crate) fn value(&self, place: QrPoint) -> f64 {
        let px = place.x / self.scale - 0.5;
        let py = place.y / self.scale - 0.5;
        let max_x = (self.width - 1) as f64;
        let max_y = (self.height() - 1) as f64;
        let x = if px > 0.0 { swift_min_f64(px, max_x) } else { 0.0 };
        let y = if py > 0.0 { swift_min_f64(py, max_y) } else { 0.0 };
        let left = x as usize;
        let top = y as usize;
        let right = (left + 1).min(self.width - 1);
        let bottom = (top + 1).min(self.height() - 1);
        let across = x - left as f64;
        let along = y - top as f64;
        let top_off = self.offsets[top];
        let bot_off = self.offsets[bottom];
        let s_top =
            f64::from(self.gray[top_off + left]) * (1.0 - across) + f64::from(self.gray[top_off + right]) * across;
        let s_bot =
            f64::from(self.gray[bot_off + left]) * (1.0 - across) + f64::from(self.gray[bot_off + right]) * across;
        s_top * (1.0 - along) + s_bot * along
    }
}

#[derive(Clone, Debug)]
pub struct QrPixels {
    width: usize,
    height: usize,
    step: usize,
    left: usize,
    rows: usize,
    level: QrPicture,
    coverage: Option<Vec<u8>>,
    sums: Vec<u64>,
    previous: Vec<u8>,
    rest: Vec<u8>,
}

impl QrPixels {
    pub fn new(width: usize, height: usize) -> Option<Self> {
        let left = width.checked_mul(4)?.checked_mul(height)?;
        let mut step = 1;
        while (width / step) * (height / step) > MAXIMUM_PIXELS {
            step += 1;
        }
        let (columns, rows) = (width / step, height / step);
        if columns.min(rows) < MINIMUM_SIDE {
            return None;
        }
        let level = QrPicture {
            width: columns,
            scale: step as f64,
            gray: Vec::with_capacity(columns * rows),
            offsets: Vec::with_capacity(rows),
            thresholds: Vec::new(),
        };
        let sums = vec![0; if step > 1 { columns } else { 0 }];
        Some(Self {
            width,
            height,
            step,
            left,
            rows,
            level,
            coverage: None,
            sums,
            previous: Vec::new(),
            rest: Vec::new(),
        })
    }

    pub fn add(&mut self, mut pixels: &[u8]) -> bool {
        let Some(left) = self.left.checked_sub(pixels.len()) else {
            return false;
        };
        self.left = left;
        let size = self.width * 4 * self.step;
        let mut joined = std::mem::take(&mut self.rest);
        if !joined.is_empty() {
            let (first, others) = pixels.split_at(pixels.len().min(size - joined.len()));
            joined.extend_from_slice(first);
            pixels = others;
        }
        if joined.len() < size && !joined.is_empty() {
            self.rest = joined;
            return true;
        }
        let kept = std::mem::take(&mut self.previous);
        let mut previous = kept.as_slice();
        let blocks = pixels.chunks_exact(size);
        self.rest = blocks.remainder().to_vec();
        for block in joined.chunks_exact(size).chain(blocks) {
            self.add_block(block, previous);
            previous = block;
        }
        self.previous = previous.to_vec();
        true
    }

    fn add_block(&mut self, block: &[u8], previous: &[u8]) {
        let QrPicture { gray, offsets, width, .. } = &mut self.level;
        if offsets.len() == self.rows {
            return;
        }
        if let Some(&last) = offsets.last()
            && block == previous
        {
            offsets.push(last);
            return;
        }
        let start = gray.len();
        offsets.push(start);
        gray.resize(start + *width, 0);
        self.draw(block, start);
    }

    fn draw(&mut self, block: &[u8], start: usize) {
        if self.step == 1 {
            if let Some(coverage) = &mut self.coverage {
                let end = start + self.width;
                coverage.resize(end, 255);
                Self::draw_gray_and_alpha_step1(block, &mut self.level.gray[start..end], &mut coverage[start..end]);
                return;
            }
            let out_row = &mut self.level.gray[start..];
            let opacity = Self::draw_gray_step1(block, out_row);
            if opacity == 255 {
                return;
            }
            let coverage = self.coverage.insert(vec![255; start]);
            coverage.resize(start + out_row.len(), 255);
            Self::draw_alpha_step1(block, &mut coverage[start..]);
            return;
        }
        let out_row = &mut self.level.gray[start..];
        let mut opacity = 255;
        Self::draw_row(block, out_row, self.width, self.step, &mut self.sums, |pixel| {
            opacity &= pixel[3];
            Self::gray(pixel)
        });
        if opacity == 255 && self.coverage.is_none() {
            return;
        }
        let coverage = self.coverage.get_or_insert_with(|| vec![255; start]);
        coverage.resize(start + out_row.len(), 255);
        if opacity != 255 {
            Self::draw_row(block, &mut coverage[start..], self.width, self.step, &mut self.sums, |pixel| pixel[3]);
        }
    }

    fn draw_gray_and_alpha_step1(block: &[u8], out_row: &mut [u8], cov_row: &mut [u8]) {
        const MASK_LOW: u64 = 0x0000_00FF_0000_00FF;
        let (src_chunks, src_rem) = block.as_chunks::<8>();
        let (dst_chunks, dst_rem) = out_row.as_chunks_mut::<2>();
        let (cov_chunks, cov_rem) = cov_row.as_chunks_mut::<2>();
        for ((dst, cov), src) in dst_chunks.iter_mut().zip(cov_chunks).zip(src_chunks) {
            let p = u64::from_le_bytes(*src);
            let r = p & MASK_LOW;
            let g = (p >> 8) & MASK_LOW;
            let b = (p >> 16) & MASK_LOW;
            let a0 = (p >> 24) as u8;
            let a1 = (p >> 56) as u8;
            let y = (r * 77 + g * 150 + b * 29) >> 8;
            dst[0] = (y as u8).saturating_add(255 - a0);
            dst[1] = ((y >> 32) as u8).saturating_add(255 - a1);
            cov[0] = a0;
            cov[1] = a1;
        }
        for ((dst, cov), p) in dst_rem.iter_mut().zip(cov_rem).zip(src_rem.as_chunks::<4>().0) {
            *dst = Self::gray(p);
            *cov = p[3];
        }
    }

    fn draw_gray_step1(block: &[u8], out_row: &mut [u8]) -> u8 {
        const MASK_LOW: u64 = 0x0000_00FF_0000_00FF;
        const ALPHA_MASK: u64 = 0xFF00_0000_FF00_0000;
        let mut opacity = 255u8;
        let (src_chunks, src_rem) = block.as_chunks::<32>();
        let (dst_chunks, dst_rem) = out_row.as_chunks_mut::<8>();
        for (dst, src) in dst_chunks.iter_mut().zip(src_chunks) {
            let p0 = u64::from_le_bytes(src[0..8].try_into().unwrap());
            let p1 = u64::from_le_bytes(src[8..16].try_into().unwrap());
            let p2 = u64::from_le_bytes(src[16..24].try_into().unwrap());
            let p3 = u64::from_le_bytes(src[24..32].try_into().unwrap());
            let a = p0 & p1 & p2 & p3 & ALPHA_MASK;
            if a == ALPHA_MASK {
                let y0 = ((p0 & MASK_LOW) * 77 + ((p0 >> 8) & MASK_LOW) * 150 + ((p0 >> 16) & MASK_LOW) * 29) >> 8;
                let y1 = ((p1 & MASK_LOW) * 77 + ((p1 >> 8) & MASK_LOW) * 150 + ((p1 >> 16) & MASK_LOW) * 29) >> 8;
                let y2 = ((p2 & MASK_LOW) * 77 + ((p2 >> 8) & MASK_LOW) * 150 + ((p2 >> 16) & MASK_LOW) * 29) >> 8;
                let y3 = ((p3 & MASK_LOW) * 77 + ((p3 >> 8) & MASK_LOW) * 150 + ((p3 >> 16) & MASK_LOW) * 29) >> 8;
                *dst = [
                    y0 as u8,
                    (y0 >> 32) as u8,
                    y1 as u8,
                    (y1 >> 32) as u8,
                    y2 as u8,
                    (y2 >> 32) as u8,
                    y3 as u8,
                    (y3 >> 32) as u8,
                ];
            } else {
                opacity &= ((a >> 24) & (a >> 56)) as u8;
                for (out, px) in dst.iter_mut().zip(src.as_chunks::<4>().0) {
                    *out = Self::gray(px);
                }
            }
        }
        for (dst, p) in dst_rem.iter_mut().zip(src_rem.as_chunks::<4>().0) {
            opacity &= p[3];
            *dst = Self::gray(p);
        }
        opacity
    }

    fn draw_alpha_step1(block: &[u8], out_row: &mut [u8]) {
        let (src_chunks, src_rem) = block.as_chunks::<32>();
        let (dst_chunks, dst_rem) = out_row.as_chunks_mut::<8>();
        for (dst, src) in dst_chunks.iter_mut().zip(src_chunks) {
            *dst = [src[3], src[7], src[11], src[15], src[19], src[23], src[27], src[31]];
        }
        for (dst, p) in dst_rem.iter_mut().zip(src_rem.as_chunks::<4>().0) {
            *dst = p[3];
        }
    }

    fn draw_row(
        block: &[u8],
        out_row: &mut [u8],
        width: usize,
        step: usize,
        sums: &mut [u64],
        mut sample: impl FnMut(&[u8]) -> u8,
    ) {
        if step == 1 {
            let mut out_chunks = out_row.chunks_exact_mut(8);
            let mut src_chunks = block.chunks_exact(32);
            for (dst, src) in (&mut out_chunks).zip(&mut src_chunks) {
                for k in 0..8 {
                    let i = k * 4;
                    dst[k] = sample(&src[i..i + 4]);
                }
            }
            for (dst, px) in out_chunks.into_remainder().iter_mut().zip(src_chunks.remainder().chunks_exact(4)) {
                *dst = sample(px);
            }
            return;
        }
        sums.fill(0);
        for row in block.chunks_exact(width * 4) {
            for (sum, group) in sums.iter_mut().zip(row.chunks_exact(step * 4)) {
                *sum += group.chunks_exact(4).map(|px| u64::from(sample(px))).sum::<u64>();
            }
        }
        let count = (step * step) as u64;
        for (dst, &sum) in out_row.iter_mut().zip(sums.iter()) {
            *dst = (sum / count) as u8;
        }
    }

    #[inline(always)]
    fn gray(px: &[u8]) -> u8 {
        let color = u16::from(px[0]) * 77 + u16::from(px[1]) * 150 + u16::from(px[2]) * 29;
        ((color >> 8) as u8).saturating_add(255 - px[3])
    }

    pub fn levels(self) -> Option<Vec<QrPicture>> {
        (self.left == 0).then(|| QrPicture::pyramid(self.level))
    }

    pub fn codes(self) -> Option<Vec<QrCode>> {
        if self.left != 0 {
            return None;
        }
        let levels = QrPicture::pyramid(self.level);
        let mut scan = Scan::new();
        codes_in(&levels, self.width, self.height, &mut scan);
        if let Some(coverage) = self.coverage {
            let mut level = levels.into_iter().next()?;
            if scan.codes.is_empty() {
                scan = Scan::new();
            } else if scan.full() || level.gray.iter().zip(&coverage).all(|(&gray, &alpha)| gray <= 255 - alpha) {
                return Some(scan.codes);
            }
            level.gray = coverage;
            codes_in(&QrPicture::pyramid(level), self.width, self.height, &mut scan);
        }
        Some(scan.codes)
    }
}
