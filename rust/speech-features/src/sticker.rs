pub const OUTLINE_RADIUS: usize = 10;
const WINDOW: usize = OUTLINE_RADIUS * 2 + 1;
const PAD: usize = 4;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SubjectSticker {
    pub width: i64,
    pub height: i64,
    pub inset: i64,
}

impl SubjectSticker {
    pub fn new(width: i64, height: i64, side: i64, outline: bool) -> Self {
        let inset = if outline { OUTLINE_RADIUS as i64 } else { 0 };
        let denom = 1_i64.max(width).max(height) as f64;
        let scale = (side.saturating_sub(2 * inset) as f64) / denom;
        let out_width = 1_i64.max(((width as f64) * scale).round() as i64);
        let out_height = 1_i64.max(((height as f64) * scale).round() as i64);
        Self { width: out_width, height: out_height, inset }
    }

    pub const fn canvas_width(self) -> i64 {
        self.width.saturating_add(2 * self.inset)
    }

    pub const fn canvas_height(self) -> i64 {
        self.height.saturating_add(2 * self.inset)
    }

    pub fn outline(pixels: &mut [u8], width: usize, height: usize, bytes_per_row: usize) {
        if width == 0
            || height == 0
            || bytes_per_row < 4
            || width > bytes_per_row / 4
            || height > pixels.len() / bytes_per_row
        {
            return;
        }
        let mut ring = vec![0_u8; WINDOW * width];
        let mut dirty = [false; WINDOW];
        let mut buf_a = vec![0_u8; width + PAD * 2];
        let mut buf_b = vec![0_u8; width + PAD * 2];
        let mut out_slot = 0_usize;
        let mut y_slot = 0_usize;
        for y in 0..height {
            let row = &pixels[y * bytes_per_row..y * bytes_per_row + width * 4];
            let mut any_nonzero: u8 = 0;
            for (dst, px) in buf_a[PAD..PAD + width].iter_mut().zip(row.as_chunks::<4>().0) {
                let a = px[3];
                *dst = a;
                any_nonzero |= a;
            }
            if any_nonzero != 0 {
                scatter_pair(&mut ring, &mut dirty, width, height, y, y_slot, &buf_a[PAD..PAD + width], 10);
                widen1(&buf_a, &mut buf_b, width);
                widen1(&buf_b, &mut buf_a, width);
                widen2(&buf_a, &mut buf_b, width);
                scatter_pair(&mut ring, &mut dirty, width, height, y, y_slot, &buf_b[PAD..PAD + width], 9);
                widen2(&buf_b, &mut buf_a, width);
                scatter_pair(&mut ring, &mut dirty, width, height, y, y_slot, &buf_a[PAD..PAD + width], 8);
                widen1(&buf_a, &mut buf_b, width);
                scatter_pair(&mut ring, &mut dirty, width, height, y, y_slot, &buf_b[PAD..PAD + width], 7);
                widen1(&buf_b, &mut buf_a, width);
                scatter_pair(&mut ring, &mut dirty, width, height, y, y_slot, &buf_a[PAD..PAD + width], 6);
                scatter_pair(&mut ring, &mut dirty, width, height, y, y_slot, &buf_a[PAD..PAD + width], 5);
                widen1(&buf_a, &mut buf_b, width);
                scatter_pair(&mut ring, &mut dirty, width, height, y, y_slot, &buf_b[PAD..PAD + width], 4);
                scatter_pair(&mut ring, &mut dirty, width, height, y, y_slot, &buf_b[PAD..PAD + width], 3);
                scatter_pair(&mut ring, &mut dirty, width, height, y, y_slot, &buf_b[PAD..PAD + width], 2);
                scatter_pair(&mut ring, &mut dirty, width, height, y, y_slot, &buf_b[PAD..PAD + width], 1);
                widen1(&buf_b, &mut buf_a, width);
                dirty[y_slot] = true;
                let start = y_slot * width;
                max_row(&mut ring[start..start + width], &buf_a[PAD..PAD + width]);
            }
            if y >= OUTLINE_RADIUS {
                if dirty[out_slot] {
                    let out_y = y - OUTLINE_RADIUS;
                    let start = out_slot * width;
                    composite_row(
                        &mut pixels[out_y * bytes_per_row..out_y * bytes_per_row + width * 4],
                        &ring[start..start + width],
                    );
                    ring[start..start + width].fill(0);
                    dirty[out_slot] = false;
                }
                out_slot += 1;
                if out_slot == WINDOW {
                    out_slot = 0;
                }
            }
            y_slot += 1;
            if y_slot == WINDOW {
                y_slot = 0;
            }
        }
        let flush_start = height.saturating_sub(OUTLINE_RADIUS);
        for out_y in flush_start..height {
            if dirty[out_slot] {
                let start = out_slot * width;
                composite_row(
                    &mut pixels[out_y * bytes_per_row..out_y * bytes_per_row + width * 4],
                    &ring[start..start + width],
                );
            }
            out_slot += 1;
            if out_slot == WINDOW {
                out_slot = 0;
            }
        }
    }
}

#[inline(always)]
fn ring_slot(y_slot: usize, dy: isize) -> usize {
    let slot = y_slot as isize + dy;
    if slot < 0 {
        (slot + WINDOW as isize) as usize
    } else if slot >= WINDOW as isize {
        (slot - WINDOW as isize) as usize
    } else {
        slot as usize
    }
}

#[inline(always)]
fn max_row(dst: &mut [u8], src: &[u8]) {
    for (d, &a) in dst.iter_mut().zip(src) {
        *d = (*d).max(a);
    }
}

#[inline(always)]
fn widen1(src: &[u8], dst: &mut [u8], width: usize) {
    let left = &src[PAD - 1..PAD - 1 + width];
    let mid = &src[PAD..PAD + width];
    let right = &src[PAD + 1..PAD + 1 + width];
    let out = &mut dst[PAD..PAD + width];
    for (((o, &a), &b), &c) in out.iter_mut().zip(left).zip(mid).zip(right) {
        *o = a.max(b).max(c);
    }
}

#[inline(always)]
fn widen2(src: &[u8], dst: &mut [u8], width: usize) {
    let left = &src[PAD - 2..PAD - 2 + width];
    let mid = &src[PAD..PAD + width];
    let right = &src[PAD + 2..PAD + 2 + width];
    let out = &mut dst[PAD..PAD + width];
    for (((o, &a), &b), &c) in out.iter_mut().zip(left).zip(mid).zip(right) {
        *o = a.max(b).max(c);
    }
}

#[inline(always)]
fn scatter_pair(
    ring: &mut [u8],
    dirty: &mut [bool; WINDOW],
    width: usize,
    height: usize,
    y: usize,
    y_slot: usize,
    src: &[u8],
    distance: isize,
) {
    let dist = distance as usize;
    if y >= dist && y + dist < height {
        let s0 = ring_slot(y_slot, -distance);
        let s1 = ring_slot(y_slot, distance);
        dirty[s0] = true;
        dirty[s1] = true;
        let (lo, hi) = if s0 < s1 { (s0, s1) } else { (s1, s0) };
        let (part_lo, part_hi) = ring.split_at_mut(hi * width);
        let d0 = &mut part_lo[lo * width..(lo + 1) * width];
        let d1 = &mut part_hi[..width];
        for ((a, b), &v) in d0.iter_mut().zip(d1).zip(src) {
            *a = (*a).max(v);
            *b = (*b).max(v);
        }
        return;
    }
    let y_i = y as isize;
    let h_i = height as isize;
    for dy in [-distance, distance] {
        let target = y_i + dy;
        if target >= 0 && target < h_i {
            let slot = ring_slot(y_slot, dy);
            dirty[slot] = true;
            let start = slot * width;
            max_row(&mut ring[start..start + width], src);
        }
    }
}

#[inline(always)]
fn composite_row(row: &mut [u8], dilated: &[u8]) {
    let (pixels, _) = row.as_chunks_mut::<4>();
    let (p_chunks, p_rem) = pixels.as_chunks_mut::<8>();
    let (d_chunks, d_rem) = dilated.as_chunks::<8>();
    for (ps, ds) in p_chunks.iter_mut().zip(d_chunks) {
        if u64::from_ne_bytes(*ds) == 0 {
            continue;
        }
        if (ps[0][3] & ps[1][3] & ps[2][3] & ps[3][3] & ps[4][3] & ps[5][3] & ps[6][3] & ps[7][3]) == 255 {
            continue;
        }
        for (px, &d) in ps.iter_mut().zip(ds) {
            let a = px[3];
            let x = u16::from(d) * (255 - u16::from(a)) + 127;
            let border = ((x + 1 + (x >> 8)) >> 8) as u8;
            px[0] = px[0].saturating_add(border);
            px[1] = px[1].saturating_add(border);
            px[2] = px[2].saturating_add(border);
            px[3] = a.saturating_add(border);
        }
    }
    for (px, &d) in p_rem.iter_mut().zip(d_rem) {
        let a = px[3];
        let x = u16::from(d) * (255 - u16::from(a)) + 127;
        let border = ((x + 1 + (x >> 8)) >> 8) as u8;
        px[0] = px[0].saturating_add(border);
        px[1] = px[1].saturating_add(border);
        px[2] = px[2].saturating_add(border);
        px[3] = a.saturating_add(border);
    }
}
