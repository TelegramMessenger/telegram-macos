use crate::{QrPoint, swift_min_f64};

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

fn rows_per_job(width: usize, height: usize) -> usize {
    let count = (width.saturating_mul(height) / (1 << 19)).min(height / 64).min(6);
    let jobs = if count < 2 { 1 } else { std::thread::available_parallelism().map_or(1, usize::from).min(count) };
    height.div_ceil(jobs)
}

fn gray(pixel: &[u8]) -> u8 {
    let color = u16::from(pixel[0]) * 77 + u16::from(pixel[1]) * 150 + u16::from(pixel[2]) * 29;
    ((color >> 8) as u8).saturating_add(255 - pixel[3])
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

    fn build<State: Default>(
        width: usize,
        height: usize,
        scale: f64,
        mut repeats: impl FnMut(usize) -> bool,
        draw: impl Fn(usize, &mut [u8], &mut State) + Sync,
    ) -> Self {
        let mut offsets = vec![0usize; height];
        for y in 1..height {
            offsets[y] = offsets[y - 1] + if repeats(y) { 0 } else { width };
        }
        let mut gray = vec![0u8; offsets[height - 1] + width];
        let chunk = rows_per_job(width, gray.len() / width) * width;
        let fill = |(index, part): (usize, &mut [u8])| {
            let start = index * chunk;
            let mut y = offsets.partition_point(|&offset| offset < start);
            let mut state = State::default();
            for row in part.chunks_exact_mut(width) {
                draw(y, row, &mut state);
                let current = offsets[y];
                y += 1;
                while y < height && offsets[y] == current {
                    y += 1;
                }
            }
        };
        if chunk == gray.len() {
            fill((0, &mut gray));
        } else {
            crate::parts::share(gray.chunks_mut(chunk).enumerate(), fill);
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
        if orig_width.min(orig_height) < MINIMUM_SIDE {
            return Vec::new();
        }
        let Some(active_row) = orig_width.checked_mul(4) else {
            return Vec::new();
        };
        if row_bytes < active_row || row_bytes.checked_mul(orig_height).is_none_or(|need| pixels.len() < need) {
            return Vec::new();
        }
        let mut step = 1usize;
        while (orig_width / step) * (orig_height / step) > MAXIMUM_PIXELS {
            step += 1;
        }
        let width = orig_width / step;
        let height = orig_height / step;
        if width.min(height) < MINIMUM_SIDE {
            return Vec::new();
        }
        let mut level = Self::build(
            width,
            height,
            step as f64,
            |y| {
                for part in 0..step {
                    let cur = (y * step + part) * row_bytes;
                    let prev = ((y - 1) * step + part) * row_bytes;
                    if pixels[cur..cur + active_row] != pixels[prev..prev + active_row] {
                        return false;
                    }
                }
                true
            },
            |y, out_row, sums: &mut Vec<u64>| {
                if step == 1 {
                    let row = &pixels[y * row_bytes..y * row_bytes + width * 4];
                    let mut out_chunks = out_row.chunks_exact_mut(8);
                    let mut src_chunks = row.chunks_exact(32);
                    for (dst, src) in (&mut out_chunks).zip(&mut src_chunks) {
                        for k in 0..8 {
                            dst[k] = gray(&src[k * 4..]);
                        }
                    }
                    for (dst, px) in out_chunks.into_remainder().iter_mut().zip(src_chunks.remainder().chunks_exact(4))
                    {
                        *dst = gray(px);
                    }
                } else if step == 2 {
                    let row = |y: usize| pixels[y * row_bytes..][..width * 8].as_chunks::<8>().0;
                    for ((dst, top), bottom) in out_row.iter_mut().zip(row(2 * y)).zip(row(2 * y + 1)) {
                        let pair = |p: &[u8; 8]| u16::from(gray(&p[..4])) + u16::from(gray(&p[4..]));
                        *dst = ((pair(top) + pair(bottom)) / 4) as u8;
                    }
                } else {
                    sums.clear();
                    sums.resize(width, 0);
                    let denom = (step * step) as u64;
                    let row_len = width * step * 4;
                    for part in 0..step {
                        let start = (y * step + part) * row_bytes;
                        let row = &pixels[start..start + row_len];
                        for (dst_sum, group) in sums.iter_mut().zip(row.chunks_exact(step * 4)) {
                            let mut acc = 0u64;
                            for px in group.chunks_exact(4) {
                                let value = gray(px);
                                acc += u64::from(value);
                            }
                            *dst_sum += acc;
                        }
                    }
                    for (dst, &sum) in out_row.iter_mut().zip(sums.iter()) {
                        *dst = (sum / denom) as u8;
                    }
                }
            },
        );
        let mut levels = Vec::new();
        loop {
            let half = level.halved();
            level.thresholds = Self::thresholds(&half.gray, half.width, Some(&half.offsets));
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
            |y, out_row, _: &mut ()| {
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

    fn edges(
        gray: &[u8],
        width: usize,
        offsets: Option<&[usize]>,
        lines: std::ops::Range<usize>,
        w_row: &mut [u32],
        s_row: &mut [u32],
    ) {
        let height = offsets.map_or_else(|| gray.len() / width, <[usize]>::len);
        let start_of = |y: usize| match offsets {
            Some(o) => o[y],
            None => y * width,
        };
        let full_cells = width.saturating_sub(1) >> 2;
        let tail_start = full_cells << 2;
        w_row.fill(0);
        s_row.fill(0);
        let mut copies = 0u32;
        for y in lines {
            copies += 1;
            let first = start_of(y);
            let below = start_of((y + 1).min(height - 1));
            if (y & 3) != 3 && y + 1 < height && first == below {
                continue;
            }
            let cur_row = &gray[first..first + width];
            let below_row = &gray[below..below + width];
            for cx in 0..full_cells {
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
    }

    pub fn thresholds(gray: &[u8], width: usize, offsets: Option<&[usize]>) -> Vec<u8> {
        if width == 0 {
            return Vec::new();
        }
        let height = offsets.map_or_else(|| gray.len() / width, <[usize]>::len);
        if height == 0 {
            return Vec::new();
        }
        let columns = width.div_ceil(4);
        let rows = height.div_ceil(4);
        let total = columns * rows;
        let mut out = vec![0u8; total];
        let chunk = rows_per_job(width, height).div_ceil(4);
        let run = |(index, output): (usize, &mut [u8])| {
            let start = index * chunk;
            let mut w_row = vec![0u32; columns];
            let mut s_row = vec![0u32; columns];
            let mut hw = [(); 3].map(|_| vec![0; columns]);
            let mut hs = [(); 3].map(|_| vec![0; columns]);
            let mut fill = |row: usize, w: &mut [u32], s: &mut [u32]| {
                Self::edges(gray, width, offsets, row * 4..height.min(row * 4 + 4), &mut w_row, &mut s_row);
                Self::spread_h_u32(&w_row, w);
                Self::spread_h_u32(&s_row, s);
            };
            for row in start.saturating_sub(1)..=start {
                fill(row, &mut hw[row % 3], &mut hs[row % 3]);
            }
            for (row, dst) in (start..).zip(output.chunks_exact_mut(columns)) {
                if row + 1 < rows {
                    let slot = (row + 1) % 3;
                    fill(row + 1, &mut hw[slot], &mut hs[slot]);
                }
                let p = row.saturating_sub(1) % 3;
                let c = row % 3;
                let n = (row + 1).min(rows - 1) % 3;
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
                        dst[col] = (s / w).div_ceil(2).min(255) as u8;
                    }
                }
            }
        };
        if chunk == rows {
            run((0, &mut out));
        } else {
            crate::parts::share(out.chunks_mut(chunk * columns).enumerate(), run);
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::parts::tests::with_threads;

    #[test]
    fn padded_rows_share_the_first_copy_even_across_jobs() {
        let (width, height) = (1025, 2101);
        let stride = width * 4 + 1;
        let mut pixels = vec![255; height * stride];
        for (y, row) in pixels.chunks_exact_mut(stride).enumerate() {
            for pixel in row.as_chunks_mut::<4>().0 {
                pixel[..3].fill((y / 2) as u8);
            }
            row[width * 4] = y as u8;
        }
        let levels = QrPicture::levels_from_rgba_strided(&pixels, width, height, stride);
        let first = &levels[0];
        assert_eq!(first.gray.len(), height.div_ceil(2) * width);
        for (y, &offset) in first.offsets.iter().enumerate() {
            assert_eq!(offset, y / 2 * width);
            assert!(first.gray[offset..offset + width].iter().all(|&b| b == (y / 2) as u8));
        }
    }

    #[test]
    fn halving_keeps_the_odd_edges_when_helpers_are_refused() {
        let width = 2049;
        let mut source = QrPicture {
            width,
            scale: 1.0,
            gray: (0..width * width).map(|i| i as u8).collect(),
            offsets: (0..width).map(|y| y * width).collect(),
            thresholds: Vec::new(),
        };
        *source.gray.last_mut().unwrap() = 219;
        let half = source.halved();
        assert_eq!((half.width, half.height()), (1025, 1025));
        assert_eq!(half.gray.last(), source.gray.last());
        assert_eq!(with_threads(0, || source.halved()).gray, half.gray);
    }

    #[test]
    fn contrast_crosses_the_boundary_between_bands() {
        let mut gray = vec![0; 2048];
        gray[1024..].fill(240);
        let mut offsets = vec![0; 1024];
        offsets[512..].fill(1024);
        let mut expected = vec![0; 256 * 256];
        expected[126 * 256..129 * 256].fill(120);
        let thresholds = || QrPicture::thresholds(&gray, 1024, Some(&offsets));
        assert_eq!(thresholds(), expected);
        assert_eq!(with_threads(0, thresholds), expected);
    }
}
