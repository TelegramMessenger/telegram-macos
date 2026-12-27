#![forbid(unsafe_code)]

mod parts;

const TILE: usize = 32;
const MICRO: usize = 8;
const THREAD_PIXELS: usize = 1 << 20;
const MOST_THREADS: usize = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Turn {
    Right,
    Down,
    Left,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

impl Size {
    pub const ZERO: Self = Self { width: 0.0, height: 0.0 };

    pub const fn new(width: f64, height: f64) -> Self {
        Self { width, height }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub const ZERO: Self = Self { x: 0.0, y: 0.0, width: 0.0, height: 0.0 };
    pub const NULL: Self = Self { x: f64::INFINITY, y: f64::INFINITY, width: 0.0, height: 0.0 };
    pub const INFINITE: Self =
        Self { x: f64::NEG_INFINITY, y: f64::NEG_INFINITY, width: f64::INFINITY, height: f64::INFINITY };

    pub const fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self { x, y, width, height }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct AffineTransform {
    pub m11: f64,
    pub m12: f64,
    pub m21: f64,
    pub m22: f64,
    pub tx: f64,
    pub ty: f64,
}

impl AffineTransform {
    pub fn transform_point(self, x: f64, y: f64) -> (f64, f64) {
        (self.m11 * x + self.m21 * y + self.tx, self.m12 * x + self.m22 * y + self.ty)
    }

    pub fn inverted(self) -> Option<Self> {
        let det = self.m11 * self.m22 - self.m12 * self.m21;
        if det == 0.0 || !det.is_finite() {
            return None;
        }
        let m11 = self.m22 / det;
        let m12 = -self.m12 / det;
        let m21 = -self.m21 / det;
        let m22 = self.m11 / det;
        let tx = (self.m21 * self.ty - self.m22 * self.tx) / det;
        let ty = (self.m12 * self.tx - self.m11 * self.ty) / det;
        Some(Self { m11, m12, m21, m22, tx, ty })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PhotoCut {
    pub columns: i64,
    pub rows: i64,
    width: i64,
    height: i64,
    turn: Option<Turn>,
    is_mirrored: bool,
    x: i64,
    y: i64,
}

#[inline(always)]
fn swift_min(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn upright(rect: Rect) -> Rect {
    Rect::new(
        swift_min(rect.x, rect.x + rect.width),
        swift_min(rect.y, rect.y + rect.height),
        rect.width.abs(),
        rect.height.abs(),
    )
}

fn integral_rect(rect: Rect) -> Rect {
    if !(rect.width > 0.0 && rect.height > 0.0) {
        return Rect::ZERO;
    }
    let x = rect.x.floor();
    let y = rect.y.floor();
    let max_x = (rect.x + rect.width).ceil();
    let max_y = (rect.y + rect.height).ceil();
    Rect::new(x, y, max_x - x, max_y - y)
}

fn exact_i64(value: f64) -> Option<i64> {
    if value.is_finite() && value == value.trunc() && value >= (i64::MIN as f64) && value < (i64::MAX as f64) {
        Some(value as i64)
    } else {
        None
    }
}

impl PhotoCut {
    pub fn new(width: i64, height: i64, turn: Option<Turn>, is_mirrored: bool, crop: Option<Rect>) -> Option<Self> {
        if width <= 0 || height <= 0 {
            return None;
        }
        let row = width.checked_mul(4)?;
        let _total = row.checked_mul(height)?;
        let (full_cols, full_rows) = match turn {
            Some(Turn::Right | Turn::Left) => (height, width),
            Some(Turn::Down) | None => (width, height),
        };
        let raw_crop = crop.unwrap_or(Rect::new(0.0, 0.0, full_cols as f64, full_rows as f64));
        let part = integral_rect(upright(raw_crop));
        let x = exact_i64(part.x)?;
        let y = exact_i64(part.y)?;
        let columns = exact_i64(part.width)?;
        let rows = exact_i64(part.height)?;
        if columns < 1
            || columns > full_cols
            || rows < 1
            || rows > full_rows
            || x < 0
            || x > full_cols - columns
            || y < 0
            || y > full_rows - rows
        {
            return None;
        }
        Some(Self { columns, rows, width, height, turn, is_mirrored, x, y })
    }

    pub fn full_size(&self) -> Size {
        Self::size(Size::new(self.width as f64, self.height as f64), self.turn)
    }

    pub fn transform(&self) -> AffineTransform {
        let (cosine, sine): (f64, f64) = match self.turn {
            Some(Turn::Right) => (0.0, 1.0),
            Some(Turn::Left) => (0.0, -1.0),
            Some(Turn::Down) => (-1.0, 0.0),
            None => (1.0, 0.0),
        };
        let mirror = if self.is_mirrored { -1.0 } else { 1.0 };
        let w = self.width as f64;
        let h = self.height as f64;
        let full = self.full_size();
        AffineTransform {
            m11: cosine * mirror,
            m12: sine,
            m21: -sine * mirror,
            m22: cosine,
            tx: (full.width - mirror * (cosine * w - sine * h)) / 2.0,
            ty: (full.height - sine * w - cosine * h) / 2.0,
        }
    }

    pub fn frame(&self) -> Rect {
        Rect::new(
            self.x as f64,
            self.full_size().height - (self.y + self.rows) as f64,
            self.columns as f64,
            self.rows as f64,
        )
    }

    pub fn pixels(&self, source: &[u8]) -> Option<Vec<u8>> {
        self.pixels_on(source, 0)
    }

    pub fn pixels_on(&self, source: &[u8], threads: usize) -> Option<Vec<u8>> {
        let w = usize::try_from(self.width).ok()?;
        let h = usize::try_from(self.height).ok()?;
        let expected = w.checked_mul(h)?.checked_mul(4)?;
        if source.len() != expected {
            return None;
        }
        let cols = self.columns as usize;
        let rows = self.rows as usize;
        let mut out = vec![0_u8; cols * rows * 4];
        let src_px = source.as_chunks::<4>().0;
        let threads = match threads {
            0 if cols * rows >= 2 * THREAD_PIXELS => std::thread::available_parallelism()
                .map_or(1, usize::from)
                .min(cols * rows / THREAD_PIXELS)
                .min(MOST_THREADS),
            0 => 1,
            count => count,
        };
        let band = rows.div_ceil(threads).next_multiple_of(if threads > 1 { MICRO } else { 1 });
        let bands = out.as_chunks_mut::<4>().0.chunks_mut(band * cols).enumerate();
        parts::share(bands, |(index, dst_px)| self.fill(src_px, dst_px, w, h, index * band));
        Some(out)
    }

    fn fill(&self, src_px: &[[u8; 4]], dst_px: &mut [[u8; 4]], w: usize, h: usize, first: usize) {
        let x = self.x as usize;
        let y = self.y as usize + first;
        let cols = self.columns as usize;
        let rows = dst_px.len() / cols;
        match (self.turn, self.is_mirrored) {
            (None, false) => {
                for r in 0..rows {
                    let s = (y + r) * w + x;
                    let d = r * cols;
                    dst_px[d..d + cols].copy_from_slice(&src_px[s..s + cols]);
                }
            }
            (None, true) => {
                let sx_start = w - x - cols;
                for r in 0..rows {
                    let s = (y + r) * w + sx_start;
                    let d = r * cols;
                    for (dst, &src) in dst_px[d..d + cols].iter_mut().zip(src_px[s..s + cols].iter().rev()) {
                        *dst = src;
                    }
                }
            }
            (Some(Turn::Down), false) => {
                let sx_start = w - x - cols;
                for r in 0..rows {
                    let s = (h - 1 - y - r) * w + sx_start;
                    let d = r * cols;
                    for (dst, &src) in dst_px[d..d + cols].iter_mut().zip(src_px[s..s + cols].iter().rev()) {
                        *dst = src;
                    }
                }
            }
            (Some(Turn::Down), true) => {
                for r in 0..rows {
                    let s = (h - 1 - y - r) * w + x;
                    let d = r * cols;
                    dst_px[d..d + cols].copy_from_slice(&src_px[s..s + cols]);
                }
            }
            (Some(Turn::Right), false) => {
                transpose_tiled::<false, true>(src_px, dst_px, w, h, x, y, cols, rows);
            }
            (Some(Turn::Right), true) => {
                transpose_tiled::<true, true>(src_px, dst_px, w, h, x, y, cols, rows);
            }
            (Some(Turn::Left), false) => {
                transpose_tiled::<true, false>(src_px, dst_px, w, h, x, y, cols, rows);
            }
            (Some(Turn::Left), true) => {
                transpose_tiled::<false, false>(src_px, dst_px, w, h, x, y, cols, rows);
            }
        }
    }

    pub fn size(size: Size, turn: Option<Turn>) -> Size {
        match turn {
            Some(Turn::Right | Turn::Left) => Size::new(size.height, size.width),
            Some(Turn::Down) | None => size,
        }
    }

    pub fn crop(selection: Rect, from: Size, to: Size) -> Option<Rect> {
        let sel = upright(selection);
        let (x, y, width, height) = (sel.x, sel.y, sel.width, sel.height);
        if !(x.is_finite()
            && y.is_finite()
            && width.is_finite()
            && height.is_finite()
            && from.width.is_finite()
            && from.height.is_finite()
            && to.width.is_finite()
            && to.height.is_finite()
            && width > 0.0
            && height > 0.0
            && from.width > 0.0
            && from.height > 0.0
            && to.width > 0.0
            && to.height > 0.0)
        {
            return None;
        }
        let scale_x = to.width / from.width;
        let scale_y = to.height / from.height;
        let sx = x * scale_x;
        let sy = y * scale_y;
        let sw = width * scale_x;
        let sh = height * scale_y;
        let smax_x = sx + sw;
        let smax_y = sy + sh;
        if !(sx.is_finite() && sy.is_finite() && smax_x.is_finite() && smax_y.is_finite()) {
            return None;
        }
        let ix0 = if sx > 0.0 { sx } else { 0.0 };
        let iy0 = if sy > 0.0 { sy } else { 0.0 };
        let ix1 = if smax_x < to.width { smax_x } else { to.width };
        let iy1 = if smax_y < to.height { smax_y } else { to.height };
        if !(ix1 > ix0 && iy1 > iy0) {
            return None;
        }
        Some(Rect::new(ix0, iy0, ix1 - ix0, iy1 - iy0))
    }
}

#[inline(always)]
fn transpose_8x8<const FLIP_C: bool, const FLIP_R: bool>(
    src_px: &[[u8; 4]],
    dst_px: &mut [[u8; 4]],
    w: usize,
    h: usize,
    x: usize,
    y: usize,
    cols: usize,
    r_base: usize,
    c_base: usize,
) {
    let sx_base = if FLIP_R { w - (y + r_base + MICRO) } else { y + r_base };
    let mut src_block = [[[0_u8; 4]; MICRO]; MICRO];
    for j in 0..MICRO {
        let sy = if FLIP_C { h - 1 - (x + c_base + j) } else { x + c_base + j };
        let start = sy * w + sx_base;
        src_block[j].copy_from_slice(&src_px[start..start + MICRO]);
    }
    let mut dst_block = [[[0_u8; 4]; MICRO]; MICRO];
    for i in 0..MICRO {
        let k = if FLIP_R { MICRO - 1 - i } else { i };
        for j in 0..MICRO {
            dst_block[i][j] = src_block[j][k];
        }
    }
    for i in 0..MICRO {
        let dst_start = (r_base + i) * cols + c_base;
        dst_px[dst_start..dst_start + MICRO].copy_from_slice(&dst_block[i]);
    }
}

#[allow(clippy::too_many_arguments)]
fn transpose_tiled<const FLIP_C: bool, const FLIP_R: bool>(
    src_px: &[[u8; 4]],
    dst_px: &mut [[u8; 4]],
    w: usize,
    h: usize,
    x: usize,
    y: usize,
    cols: usize,
    rows: usize,
) {
    let rows_full = rows & !(MICRO - 1);
    let cols_full = cols & !(MICRO - 1);
    let mut r0 = 0;
    while r0 < rows_full {
        let r_end = rows_full.min(r0 + TILE);
        let mut c0 = 0;
        while c0 < cols_full {
            let c_end = cols_full.min(c0 + TILE);
            let mut cb = c0;
            while cb < c_end {
                let mut rb = r0;
                while rb < r_end {
                    transpose_8x8::<FLIP_C, FLIP_R>(src_px, dst_px, w, h, x, y, cols, rb, cb);
                    rb += MICRO;
                }
                cb += MICRO;
            }
            c0 += TILE;
        }
        r0 += TILE;
    }
    for r in 0..rows_full {
        let sx = if FLIP_R { w - 1 - (y + r) } else { y + r };
        let dst_row = &mut dst_px[r * cols..r * cols + cols];
        for c in cols_full..cols {
            let sy = if FLIP_C { h - 1 - (x + c) } else { x + c };
            dst_row[c] = src_px[sy * w + sx];
        }
    }
    for r in rows_full..rows {
        let sx = if FLIP_R { w - 1 - (y + r) } else { y + r };
        let dst_row = &mut dst_px[r * cols..r * cols + cols];
        for c in 0..cols {
            let sy = if FLIP_C { h - 1 - (x + c) } else { x + c };
            dst_row[c] = src_px[sy * w + sx];
        }
    }
}
