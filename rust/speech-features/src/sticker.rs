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
        let mut buf_a = vec![0_u8; width + PAD * 2];
        let mut buf_b = vec![0_u8; width + PAD * 2];
        for y in 0..height {
            let row = &pixels[y * bytes_per_row..y * bytes_per_row + width * 4];
            let mut any_nonzero: u8 = 0;
            for (dst, px) in buf_a[PAD..PAD + width].iter_mut().zip(row.chunks_exact(4)) {
                let a = px[3];
                *dst = a;
                any_nonzero |= a;
            }
            if any_nonzero != 0 {
                scatter(&mut ring, width, height, y, &buf_a[PAD..PAD + width], &[-10, 10]);
                widen1(&buf_a, &mut buf_b, width);
                widen1(&buf_b, &mut buf_a, width);
                widen2(&buf_a, &mut buf_b, width);
                scatter(&mut ring, width, height, y, &buf_b[PAD..PAD + width], &[-9, 9]);
                widen2(&buf_b, &mut buf_a, width);
                scatter(&mut ring, width, height, y, &buf_a[PAD..PAD + width], &[-8, 8]);
                widen1(&buf_a, &mut buf_b, width);
                scatter(&mut ring, width, height, y, &buf_b[PAD..PAD + width], &[-7, 7]);
                widen1(&buf_b, &mut buf_a, width);
                scatter(&mut ring, width, height, y, &buf_a[PAD..PAD + width], &[-6, -5, 5, 6]);
                widen1(&buf_a, &mut buf_b, width);
                scatter(&mut ring, width, height, y, &buf_b[PAD..PAD + width], &[-4, -3, -2, -1, 1, 2, 3, 4]);
                widen1(&buf_b, &mut buf_a, width);
                scatter(&mut ring, width, height, y, &buf_a[PAD..PAD + width], &[0]);
            }
            if y >= OUTLINE_RADIUS {
                let out_y = y - OUTLINE_RADIUS;
                let slot = (out_y % WINDOW) * width;
                composite_row(
                    &mut pixels[out_y * bytes_per_row..out_y * bytes_per_row + width * 4],
                    &ring[slot..slot + width],
                );
                ring[slot..slot + width].fill(0);
            }
        }
        let flush_start = height.saturating_sub(OUTLINE_RADIUS);
        for out_y in flush_start..height {
            let slot = (out_y % WINDOW) * width;
            composite_row(
                &mut pixels[out_y * bytes_per_row..out_y * bytes_per_row + width * 4],
                &ring[slot..slot + width],
            );
        }
    }
}

#[inline(always)]
fn widen1(src: &[u8], dst: &mut [u8], width: usize) {
    let left = &src[PAD - 1..PAD - 1 + width];
    let mid = &src[PAD..PAD + width];
    let right = &src[PAD + 1..PAD + 1 + width];
    let out = &mut dst[PAD..PAD + width];
    for i in 0..width {
        out[i] = left[i].max(mid[i]).max(right[i]);
    }
}

#[inline(always)]
fn widen2(src: &[u8], dst: &mut [u8], width: usize) {
    let left = &src[PAD - 2..PAD - 2 + width];
    let mid = &src[PAD..PAD + width];
    let right = &src[PAD + 2..PAD + 2 + width];
    let out = &mut dst[PAD..PAD + width];
    for i in 0..width {
        out[i] = left[i].max(mid[i]).max(right[i]);
    }
}

#[inline(always)]
fn scatter(ring: &mut [u8], width: usize, height: usize, y: usize, alpha: &[u8], offsets: &[isize]) {
    let y_i = y as isize;
    let h_i = height as isize;
    for &dy in offsets {
        let target = y_i + dy;
        if target >= 0 && target < h_i {
            let start = ((target as usize) % WINDOW) * width;
            let dst = &mut ring[start..start + width];
            for i in 0..width {
                dst[i] = dst[i].max(alpha[i]);
            }
        }
    }
}

#[inline(always)]
fn composite_row(row: &mut [u8], dilated: &[u8]) {
    for (px, &d) in row.chunks_exact_mut(4).zip(dilated.iter()) {
        if d == 0 {
            continue;
        }
        let a = px[3];
        let x = u32::from(d) * (255 - u32::from(a)) + 127;
        let border = ((x + 1 + (x >> 8)) >> 8) as u8;
        if border == 0 {
            continue;
        }
        px[0] = px[0].saturating_add(border);
        px[1] = px[1].saturating_add(border);
        px[2] = px[2].saturating_add(border);
        px[3] = a.saturating_add(border);
    }
}
