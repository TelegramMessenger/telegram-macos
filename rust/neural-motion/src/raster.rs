use crate::threads::start;
use std::ops::Range;

use crate::cloud::ChatNeuralFrame;
use crate::math::{
    canvas_dim, ceil_i64, covered_square, floor_i64, quantize_clamped, quantize_unit, segment_row_range, smoothstep, swift_max_f32,
    swift_max_f64, swift_min_f32, swift_min_f64,
};
use crate::mosaic::{NeuralMosaic, NeuralPixels};
use crate::{Rect, Size};

const CUTOFF: f32 = NeuralMosaic::CUTOFF;
const FULL_LIMIT: i64 = 160 * 160;
const RASTER_STRIP: usize = 32;
const PIXELS_PER_THREAD: usize = 131_072;
const MOST_THREADS: usize = 6;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ChatNeuralMask {
    width: usize,
    height: usize,
    bytes: Vec<u8>,
}

impl ChatNeuralMask {
    pub fn new(width: usize, height: usize, bytes: Vec<u8>) -> Option<Self> {
        let count = width.checked_mul(height)?;
        if width == 0 || height == 0 || bytes.len() != count {
            return None;
        }
        Some(Self { width, height, bytes })
    }

    pub fn from_coverage(
        coverage: &[u8],
        width: usize,
        height: usize,
        target: Rect,
        canvas_width: usize,
        canvas_height: usize,
    ) -> Option<Self> {
        let src_count = width.checked_mul(height)?;
        let dst_count = canvas_width.checked_mul(canvas_height)?;
        if width == 0
            || height == 0
            || coverage.len() != src_count
            || !(target.width > 0.0 && target.height > 0.0)
            || canvas_width == 0
            || canvas_height == 0
        {
            return None;
        }
        let columns = Self::spans(width, target.x, target.width, canvas_width);
        let rows = Self::spans(height, target.y, target.height, canvas_height);
        let mut bytes = vec![0u8; dst_count];
        for (y, row) in &rows {
            for (x, column) in &columns {
                let mut sum = 0.0_f64;
                for &(ly, lw) in row {
                    for &(cx, cw) in column {
                        sum += lw * cw * f64::from(coverage[ly * width + cx]);
                    }
                }
                let rounded = sum.round();
                let clamped = swift_min_f64(255.0, rounded);
                bytes[y * canvas_width + x] = clamped as u8;
            }
        }
        Self::new(canvas_width, canvas_height, bytes)
    }

    fn spans(source: usize, origin: f64, length: f64, canvas: usize) -> Vec<(usize, Vec<(usize, f64)>)> {
        let step = source as f64 / length;
        let limit = canvas as f64;
        let first = swift_min_f64(limit, swift_max_f64(0.0, origin.floor())) as usize;
        let last = swift_min_f64(limit, swift_max_f64(0.0, (origin + length).ceil())) as usize;
        let end_pixel = first.max(last);
        let mut out = Vec::with_capacity(end_pixel - first);
        for pixel in first..end_pixel {
            let start = swift_max_f64(0.0, (pixel as f64 - origin) * step);
            let end = swift_min_f64(source as f64, ((pixel + 1) as f64 - origin) * step);
            if !(start < end) {
                out.push((pixel, Vec::new()));
                continue;
            }
            let i0 = start as usize;
            let i1 = source.min(end.ceil() as usize);
            let mut weights = Vec::with_capacity(i1.saturating_sub(i0));
            for i in i0..i1 {
                let w = (swift_min_f64(end, (i + 1) as f64) - swift_max_f64(start, i as f64)) / step;
                weights.push((i, w));
            }
            out.push((pixel, weights));
        }
        out
    }

    pub fn width(&self) -> usize {
        self.width
    }

    pub fn height(&self) -> usize {
        self.height
    }

    pub fn sample(&self, x: f32, y: f32) -> f32 {
        let row = self.sample_row(y);
        if !row.valid {
            return 0.0;
        }
        self.sample_at(x, row.y0, row.ty)
    }

    #[inline(always)]
    fn sample_row(&self, y: f32) -> MaskRow {
        let v = y - 0.5;
        if !(v >= -1.0 && v < self.height as f32) {
            return MaskRow { y0: 0, ty: 0.0, valid: false };
        }
        let fy = v.floor();
        MaskRow { y0: fy as i64, ty: v - fy, valid: true }
    }

    #[inline(always)]
    fn sample_at(&self, x: f32, y0: i64, ty: f32) -> f32 {
        let u = x - 0.5;
        if !(u >= -1.0 && u < self.width as f32) {
            return 0.0;
        }
        let fx = u.floor();
        let tx = u - fx;
        let x0 = fx as i64;
        let w = self.width as i64;
        let h = self.height as i64;
        if x0 >= 0 && y0 >= 0 && x0 + 1 < w && y0 + 1 < h {
            let r0 = y0 as usize * self.width + x0 as usize;
            let r1 = r0 + self.width;
            let ba = self.bytes[r0];
            let bb = self.bytes[r0 + 1];
            let bc = self.bytes[r1];
            let bd = self.bytes[r1 + 1];
            if (ba | bb | bc | bd) == 0 {
                return 0.0;
            }
            let a = f32::from(ba) / 255.0;
            let b = f32::from(bb) / 255.0;
            let c = f32::from(bc) / 255.0;
            let d = f32::from(bd) / 255.0;
            let top = a + (b - a) * tx;
            let bottom = c + (d - c) * tx;
            return top + (bottom - top) * ty;
        }
        let get = |cx: i64, cy: i64| -> f32 {
            if cx >= 0 && cy >= 0 && cx < w && cy < h { f32::from(self.bytes[cy as usize * self.width + cx as usize]) / 255.0 } else { 0.0 }
        };
        let t0 = get(x0, y0);
        let t1 = get(x0 + 1, y0);
        let b0 = get(x0, y0 + 1);
        let b1 = get(x0 + 1, y0 + 1);
        let top = t0 + (t1 - t0) * tx;
        let bottom = b0 + (b1 - b0) * tx;
        top + (bottom - top) * ty
    }
}

#[derive(Clone, Copy)]
struct MaskRow {
    y0: i64,
    ty: f32,
    valid: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct NeuralRasterOutput {
    pub pixels: Option<NeuralPixels>,
    pub rect: Rect,
    pub uses_srgb: bool,
}

#[derive(Clone, Copy)]
struct PixelBox {
    min_x: i64,
    min_y: i64,
    max_x: i64,
    max_y: i64,
}

impl PixelBox {
    const EMPTY: Self = Self { min_x: 0, min_y: 0, max_x: 0, max_y: 0 };

    #[inline(always)]
    fn is_empty(self) -> bool {
        self.min_x >= self.max_x || self.min_y >= self.max_y
    }

    #[inline(always)]
    fn intersection(self, other: Self) -> Self {
        Self {
            min_x: self.min_x.max(other.min_x),
            min_y: self.min_y.max(other.min_y),
            max_x: self.max_x.min(other.max_x),
            max_y: self.max_y.min(other.max_y),
        }
    }

    #[inline(always)]
    fn union(self, other: Self) -> Self {
        if self.is_empty() {
            return other;
        }
        if other.is_empty() {
            return self;
        }
        Self {
            min_x: self.min_x.min(other.min_x),
            min_y: self.min_y.min(other.min_y),
            max_x: self.max_x.max(other.max_x),
            max_y: self.max_y.max(other.max_y),
        }
    }
}

#[derive(Clone, Copy)]
struct Grid {
    area: PixelBox,
    scale: f32,
    px: f32,
}

impl Grid {
    #[inline(always)]
    fn place(&self, index: usize) -> f32 {
        (index as f32 + 0.5) * self.px
    }

    #[inline(always)]
    fn box_for(&self, cx: f32, cy: f32, rx: f32, ry: f32) -> PixelBox {
        NeuralRaster::make_box(cx, cy, rx, ry, self.scale).intersection(self.area)
    }
}

#[derive(Clone, Copy)]
struct ActiveParticle {
    x: f32,
    y: f32,
    w: f32,
    low: f32,
    high: f32,
    low_sq: f32,
    high_sq: f32,
    inverse: f32,
    limit: f32,
    min_x: usize,
    max_x: usize,
    min_y: usize,
    max_y: usize,
}

#[derive(Clone, Copy)]
struct ActiveSegment {
    sx: f32,
    sy: f32,
    ax: f32,
    ay: f32,
    seg_len: f32,
    length_inverse: f32,
    info_x: f32,
    low: f32,
    high: f32,
    low_sq: f32,
    high_sq: f32,
    inverse: f32,
    limit: f32,
    radius: f32,
    hue: Option<[f32; 3]>,
    min_x: usize,
    max_x: usize,
    min_y: usize,
    max_y: usize,
}

#[derive(Clone, Copy)]
struct Wave {
    cx: f32,
    cy: f32,
    radius: f32,
    strength: f32,
    calm: f32,
    far: f32,
    min_power: f32,
    inner: f32,
    outer: f32,
    has_arcs: bool,
    cos: [f32; 4],
    sin: [f32; 4],
    min_x: usize,
    max_x: usize,
    min_y: usize,
    max_y: usize,
}

impl Wave {
    fn new(ring: [f32; 4], info: [f32; 4], width: f32, inner_r: f32, outer_r: f32, target: PixelBox) -> Self {
        let phases = [info[0] * 13.0, info[0] * 6.3, -info[0] * 5.0, -info[0] * 11.0 + ring[2] * 0.4];
        let mut sin = [0.0_f32; 4];
        let mut cos = [0.0_f32; 4];
        for i in 0..4 {
            let (s, c) = phases[i].sin_cos();
            sin[i] = s;
            cos[i] = c;
        }
        Self {
            cx: ring[0],
            cy: ring[1],
            radius: ring[2],
            strength: ring[3],
            calm: 1.0 - info[1],
            far: 1.0 / (width * width * 14.0),
            min_power: -(24.0 + swift_max_f32(1.0, ring[3].abs()).ln()),
            inner: inner_r * inner_r,
            outer: outer_r * outer_r,
            has_arcs: info[2] <= 0.0,
            cos,
            sin,
            min_x: target.min_x as usize,
            max_x: target.max_x as usize,
            min_y: target.min_y as usize,
            max_y: target.max_y as usize,
        }
    }

    #[inline(always)]
    fn eval_radial1(&self, sq: f32) -> f32 {
        let distance = sq.sqrt() - self.radius;
        let p = -distance * distance * self.far;
        if !(p > self.min_power) {
            return 0.0;
        }
        let wide = p.exp();
        let wide2 = wide * wide;
        let wide4 = wide2 * wide2;
        let wide8 = wide4 * wide4;
        self.strength * (wide8 * wide4 * wide2 * 0.7 + 0.35 * wide)
    }

    #[inline(always)]
    fn eval_contrib_lane(&self, vx: f32, vy: f32, sq: f32) -> f32 {
        let length = sq.sqrt();
        let (c1, s1) = if sq == 0.0 { (1.0, 0.0) } else { (vx / length, vy / length) };
        let c2 = c1 * c1 - s1 * s1;
        let s2 = 2.0 * c1 * s1;
        let c3 = c2 * c1 - s2 * s1;
        let s3 = c2 * s1 + s2 * c1;
        let c5 = c3 * c2 - s3 * s2;
        let s5 = c3 * s2 + s3 * c2;
        let c7 = c5 * c2 - s5 * s2;
        let s7 = c5 * s2 + s5 * c2;
        let c9 = c7 * c2 - s7 * s2;
        let s9 = c7 * s2 + s7 * c2;
        let slow = 0.08 * (s5 * self.cos[1] + c5 * self.sin[1]);
        let quick = 0.05 * (s9 * self.cos[3] + c9 * self.sin[3]);
        let wobble = (slow + quick) * self.calm;
        let distance = length - self.radius * (1.0 + wobble);
        let power = -distance * distance * self.far;
        if !(power > self.min_power) {
            return 0.0;
        }
        let wide = power.exp();
        let wide2 = wide * wide;
        let wide4 = wide2 * wide2;
        let wide8 = wide4 * wide4;
        let shape = if self.has_arcs {
            let arcs = (s3 * self.cos[0] + c3 * self.sin[0]) * 0.6 + (s7 * self.cos[2] + c7 * self.sin[2]) * 0.4;
            let t = ((arcs + 0.3) / 1.2).max(0.0).min(1.0);
            0.25 + 0.75 * (t * t * (3.0 - 2.0 * t))
        } else {
            1.0
        };
        self.strength * shape * (wide8 * wide4 * wide2 * 0.7 + 0.35 * wide)
    }

    #[inline(always)]
    fn eval_contrib8(&self, x: [f32; 8], vy: f32, vy2: f32) -> ([f32; 8], [bool; 8]) {
        let mut sq = [0.0_f32; 8];
        let mut mask = [false; 8];
        let mut any_mask = false;
        for i in 0..8 {
            sq[i] = x[i] * x[i] + vy2;
            mask[i] = sq[i] >= self.inner && sq[i] <= self.outer;
            any_mask |= mask[i];
        }
        if !any_mask {
            return ([0.0; 8], mask);
        }
        let mut length = [0.0_f32; 8];
        let mut c1 = [0.0_f32; 8];
        let mut s1 = [0.0_f32; 8];
        for i in 0..8 {
            length[i] = sq[i].sqrt();
            c1[i] = x[i] / length[i];
            s1[i] = vy / length[i];
        }
        if vy == 0.0 {
            for i in 0..8 {
                if sq[i] == 0.0 {
                    c1[i] = 1.0;
                    s1[i] = 0.0;
                }
            }
        }
        let mut power = [0.0_f32; 8];
        let mut active = [false; 8];
        let mut any_active = false;
        let mut c3_a = [0.0_f32; 8];
        let mut s3_a = [0.0_f32; 8];
        let mut c7_a = [0.0_f32; 8];
        let mut s7_a = [0.0_f32; 8];
        for i in 0..8 {
            let c2 = c1[i] * c1[i] - s1[i] * s1[i];
            let s2 = 2.0 * c1[i] * s1[i];
            let c3 = c2 * c1[i] - s2 * s1[i];
            let s3 = c2 * s1[i] + s2 * c1[i];
            let c5 = c3 * c2 - s3 * s2;
            let s5 = c3 * s2 + s3 * c2;
            let c7 = c5 * c2 - s5 * s2;
            let s7 = c5 * s2 + s5 * c2;
            let c9 = c7 * c2 - s7 * s2;
            let s9 = c7 * s2 + s7 * c2;
            c3_a[i] = c3;
            s3_a[i] = s3;
            c7_a[i] = c7;
            s7_a[i] = s7;
            let slow = 0.08 * (s5 * self.cos[1] + c5 * self.sin[1]);
            let quick = 0.05 * (s9 * self.cos[3] + c9 * self.sin[3]);
            let wobble = (slow + quick) * self.calm;
            let distance = length[i] - self.radius * (1.0 + wobble);
            power[i] = -distance * distance * self.far;
            active[i] = mask[i] && power[i] > self.min_power;
            any_active |= active[i];
        }
        if !any_active {
            return ([0.0; 8], [false; 8]);
        }
        let mut wide = [0.0_f32; 8];
        for i in 0..8 {
            if active[i] {
                wide[i] = power[i].exp();
            }
        }
        let mut out = [0.0_f32; 8];
        if self.has_arcs {
            for i in 0..8 {
                let wide2 = wide[i] * wide[i];
                let wide4 = wide2 * wide2;
                let wide8 = wide4 * wide4;
                let arcs = (s3_a[i] * self.cos[0] + c3_a[i] * self.sin[0]) * 0.6 + (s7_a[i] * self.cos[2] + c7_a[i] * self.sin[2]) * 0.4;
                let t = ((arcs + 0.3) / 1.2).max(0.0).min(1.0);
                let shape = 0.25 + 0.75 * (t * t * (3.0 - 2.0 * t));
                out[i] = self.strength * shape * (wide8 * wide4 * wide2 * 0.7 + 0.35 * wide[i]);
            }
        } else {
            for i in 0..8 {
                let wide2 = wide[i] * wide[i];
                let wide4 = wide2 * wide2;
                let wide8 = wide4 * wide4;
                out[i] = self.strength * (wide8 * wide4 * wide2 * 0.7 + 0.35 * wide[i]);
            }
        }
        (out, active)
    }
}

#[derive(Clone, Copy)]
struct ActiveGlint {
    x: f32,
    y: f32,
    w: f32,
    r: f32,
    turn: f32,
    hot: f32,
    glow: f32,
    limit: f32,
    rays_end_sq: f32,
    hot_end: f32,
    inner_sq: f32,
    hue: Option<[f32; 3]>,
    min_x: usize,
    max_x: usize,
    min_y: usize,
    max_y: usize,
}

#[derive(Clone, Copy)]
struct ActiveSprite {
    x: f32,
    y: f32,
    w: f32,
    extent_x: f32,
    extent_y: f32,
    limit_x: f32,
    limit_y: f32,
    ux: f32,
    uy: f32,
    mode: f32,
    min_extent: f32,
    line_low_sq: f32,
    line_high_sq: f32,
    ell_low_sq: f32,
    ell_high_sq: f32,
    min_x: usize,
    max_x: usize,
    min_y: usize,
    max_y: usize,
}

#[derive(Clone, Copy)]
struct MorphRow {
    to_core_y2: f32,
    ey: f32,
    ey2: f32,
    vy: f32,
    vy2: f32,
    lo: usize,
    hi: usize,
    edge_inner_lo: usize,
    edge_inner_hi: usize,
    act_lo: usize,
    act_hi: usize,
    solid_lo: usize,
    solid_hi: usize,
    row_needs_fbm: bool,
    row_reveal: f32,
    mask_row: MaskRow,
}

#[derive(Default)]
struct RasterScratch {
    light: Vec<f32>,
    prism: Vec<[f32; 3]>,
}

impl RasterScratch {
    fn prepare_prism(&mut self, count: usize) {
        if self.prism.len() < count {
            self.prism.resize(count, [0.0; 3]);
        }
        self.prism[..count].fill([0.0; 3]);
    }
}

struct RasterContext<'a> {
    grid: Grid,
    rw: usize,
    area_min_x: usize,
    s: f32,
    px: f32,
    px_aa: f32,
    px_half: f32,
    view_width: f32,
    view_height: f32,
    reach: [f32; 2],
    core: [f32; 4],
    core_target: Option<PixelBox>,
    core_inverse: f32,
    core_cols: &'a [f32],
    particles: &'a [ActiveParticle],
    segments: &'a [ActiveSegment],
    rings: &'a [Wave],
    glints: &'a [ActiveGlint],
    sprites: &'a [ActiveSprite],
    bound: f32,
    farthest: f32,
    faint: f32,
    color: [f32; 4],
    unit_color: bool,
    non_neg_color: bool,
    solid_pixel: [u8; 4],
    morphing: bool,
    spectral: bool,
    disk: [f32; 4],
    mark: [f32; 4],
    flare: [f32; 4],
    radius: f32,
    mark_scale: f32,
    center_pixel_x: f32,
    center_pixel_y: f32,
    has_flare: bool,
    elapsed: f32,
    has_star: bool,
    halo_denom: f32,
    phi1: f32,
    phi2: f32,
    halo_limit_pow: f32,
    has_halo: bool,
    max_halo_factor: f32,
    positive_halo: bool,
    halo_half_faint_pow: f32,
    disk_outer_sq: f32,
    solid_disk_sq: f32,
    active_outer_sq: f32,
    halo_inner_sq: f32,
    reveal_gate: f32,
    mask: Option<&'a ChatNeuralMask>,
}

fn render_raster_band(ctx: &RasterContext<'_>, scratch: &mut RasterScratch, band_y0: usize, band_y1: usize, band_out: &mut [u8]) {
    let rw = ctx.rw;
    let grid = &ctx.grid;
    let area_min_x = ctx.area_min_x;
    let s = ctx.s;
    let px = ctx.px;
    let px_aa = ctx.px_aa;
    let color = ctx.color;
    let max_strip_count = rw * RASTER_STRIP.min(band_y1 - band_y0);
    if scratch.light.len() < max_strip_count {
        scratch.light.resize(max_strip_count, 0.0);
    }

    let mut strip_y0 = band_y0;
    while strip_y0 < band_y1 {
        let strip_y1 = (strip_y0 + RASTER_STRIP).min(band_y1);
        let strip_h = strip_y1 - strip_y0;
        let strip_count = strip_h * rw;
        scratch.light[..strip_count].fill(0.0);
        let mut strip_has_prism = false;

        if let Some(ct) = ctx.core_target {
            let y0 = (ct.min_y as usize).max(strip_y0);
            let y1 = (ct.max_y as usize).min(strip_y1);
            if y0 < y1 {
                let x0 = ct.min_x as usize - area_min_x;
                let cw = (ct.max_x - ct.min_x) as usize;
                let cols = &ctx.core_cols[..cw];
                for y in y0..y1 {
                    let dy = grid.place(y) - ctx.core[1];
                    let weight = ctx.core[3] * (-dy * dy * ctx.core_inverse).exp();
                    if weight == 0.0 {
                        continue;
                    }
                    let dst = &mut scratch.light[(y - strip_y0) * rw + x0..][..cw];
                    for (d, &c) in dst.iter_mut().zip(cols) {
                        *d += weight * c;
                    }
                }
            }
        }

        for p in ctx.particles {
            let y0 = p.min_y.max(strip_y0);
            let y1 = p.max_y.min(strip_y1);
            if y0 >= y1 {
                continue;
            }
            let neg_inv = -p.inverse;
            for y in y0..y1 {
                let dy = grid.place(y) - p.y;
                let dy2 = dy * dy;
                let range = NeuralRaster::trimmed_circle_range(p.x, dy2, p.limit, grid, p.min_x, p.max_x);
                if range.is_empty() {
                    continue;
                }
                let row = &mut scratch.light[(y - strip_y0) * rw..][..rw];
                let dst = &mut row[range.start - area_min_x..range.end - area_min_x];
                if dy2 >= p.high_sq {
                    for (x, slot) in (range.start..range.end).zip(dst) {
                        let dx = grid.place(x) - p.x;
                        *slot += p.w * (((dx * dx + dy2) * neg_inv).exp() * 0.3);
                    }
                } else {
                    for (x, slot) in (range.start..range.end).zip(dst) {
                        let dx = grid.place(x) - p.x;
                        let sq = dx * dx + dy2;
                        *slot += p.w * (covered_square(sq, p.low, p.high, p.low_sq, p.high_sq) + (sq * neg_inv).exp() * 0.3);
                    }
                }
            }
        }

        for seg in ctx.segments {
            let y0 = seg.min_y.max(strip_y0);
            let y1 = seg.max_y.min(strip_y1);
            if y0 >= y1 {
                continue;
            }
            if seg.hue.is_some() && !strip_has_prism {
                scratch.prepare_prism(strip_count);
                strip_has_prism = true;
            }
            for y in y0..y1 {
                let py = grid.place(y) - seg.sy;
                let range = segment_row_range(py, seg.ax, seg.ay, seg.seg_len, seg.radius, seg.limit, seg.sx, s, seg.min_x, seg.max_x);
                if range.is_empty() {
                    continue;
                }
                let row_off = (y - strip_y0) * rw;
                let py_ay = py * seg.ay;
                let lo_local = range.start - area_min_x;
                let hi_local = range.end - area_min_x;
                if let Some(hue) = seg.hue {
                    for (i, x) in (range.start..range.end).enumerate() {
                        let pxv = grid.place(x) - seg.sx;
                        let t = swift_min_f32(1.0, swift_max_f32(0.0, (pxv * seg.ax + py_ay) * seg.length_inverse));
                        let dx = pxv - seg.ax * t;
                        let dy = py - seg.ay * t;
                        let sq = dx * dx + dy * dy;
                        if sq <= seg.limit {
                            let energy = seg.info_x
                                * (covered_square(sq, seg.low, seg.high, seg.low_sq, seg.high_sq) * 1.6 + (-sq * seg.inverse).exp() * 0.55);
                            let idx = row_off + lo_local + i;
                            scratch.light[idx] += energy;
                            let pr = &mut scratch.prism[idx];
                            pr[0] += energy * hue[0];
                            pr[1] += energy * hue[1];
                            pr[2] += energy * hue[2];
                        }
                    }
                } else {
                    let dst = &mut scratch.light[row_off + lo_local..row_off + hi_local];
                    for (x, slot) in (range.start..range.end).zip(dst) {
                        let pxv = grid.place(x) - seg.sx;
                        let t = swift_min_f32(1.0, swift_max_f32(0.0, (pxv * seg.ax + py_ay) * seg.length_inverse));
                        let dx = pxv - seg.ax * t;
                        let dy = py - seg.ay * t;
                        let sq = dx * dx + dy * dy;
                        if sq <= seg.limit {
                            *slot += seg.info_x
                                * (covered_square(sq, seg.low, seg.high, seg.low_sq, seg.high_sq) * 1.6 + (-sq * seg.inverse).exp() * 0.55);
                        }
                    }
                }
            }
        }

        for wave in ctx.rings {
            let y0 = wave.min_y.max(strip_y0);
            let y1 = wave.max_y.min(strip_y1);
            if y0 >= y1 {
                continue;
            }
            if wave.calm == 0.0 && !wave.has_arcs {
                for y in y0..y1 {
                    let vy = grid.place(y) - wave.cy;
                    let vy2 = vy * vy;
                    let (seg1, seg2) = NeuralRaster::annulus_segments(wave.cx, vy2, wave.inner, wave.outer, grid, wave.min_x, wave.max_x);
                    let row = &mut scratch.light[(y - strip_y0) * rw..][..rw];
                    for seg in [seg1, seg2] {
                        if seg.is_empty() {
                            continue;
                        }
                        let dst = &mut row[seg.start - area_min_x..seg.end - area_min_x];
                        for (x, slot) in (seg.start..seg.end).zip(dst) {
                            let vx = grid.place(x) - wave.cx;
                            let sq = vx * vx + vy2;
                            if sq >= wave.inner && sq <= wave.outer {
                                *slot += wave.eval_radial1(sq);
                            }
                        }
                    }
                }
            } else {
                for y in y0..y1 {
                    let vy = grid.place(y) - wave.cy;
                    let vy2 = vy * vy;
                    let (seg1, seg2) = NeuralRaster::annulus_segments(wave.cx, vy2, wave.inner, wave.outer, grid, wave.min_x, wave.max_x);
                    let row = &mut scratch.light[(y - strip_y0) * rw..][..rw];
                    for seg in [seg1, seg2] {
                        if seg.is_empty() {
                            continue;
                        }
                        let mut x = seg.start;
                        while x + 8 <= seg.end {
                            let vx: [f32; 8] = std::array::from_fn(|k| ((x + k) as f32 + 0.5) * px - wave.cx);
                            let (contrib, active) = wave.eval_contrib8(vx, vy, vy2);
                            let base = x - area_min_x;
                            for k in 0..8 {
                                if active[k] {
                                    row[base + k] += contrib[k];
                                }
                            }
                            x += 8;
                        }
                        while x < seg.end {
                            let vx = grid.place(x) - wave.cx;
                            let sq = vx * vx + vy2;
                            if sq >= wave.inner && sq <= wave.outer {
                                row[x - area_min_x] += wave.eval_contrib_lane(vx, vy, sq);
                            }
                            x += 1;
                        }
                    }
                }
            }
        }

        for gl in ctx.glints {
            let y0 = gl.min_y.max(strip_y0);
            let y1 = gl.max_y.min(strip_y1);
            if y0 >= y1 {
                continue;
            }
            if gl.hue.is_some() && !strip_has_prism {
                scratch.prepare_prism(strip_count);
                strip_has_prism = true;
            }
            for y in y0..y1 {
                let dy = grid.place(y) - gl.y;
                let dy2 = dy * dy;
                let range = NeuralRaster::trimmed_circle_range(gl.x, dy2, gl.limit, grid, gl.min_x, gl.max_x);
                if range.is_empty() {
                    continue;
                }
                let row_off = (y - strip_y0) * rw;
                let lo_local = range.start - area_min_x;
                if dy2 >= gl.inner_sq {
                    if let Some(hue) = gl.hue {
                        for (i, x) in (range.start..range.end).enumerate() {
                            let dx = grid.place(x) - gl.x;
                            let energy = gl.w * ((-(dx * dx + dy2) * gl.glow).exp() * 0.45);
                            let idx = row_off + lo_local + i;
                            scratch.light[idx] += energy;
                            let pr = &mut scratch.prism[idx];
                            pr[0] += energy * hue[0];
                            pr[1] += energy * hue[1];
                            pr[2] += energy * hue[2];
                        }
                    } else {
                        let dst = &mut scratch.light[row_off + lo_local..row_off + range.end - area_min_x];
                        for (x, slot) in (range.start..range.end).zip(dst) {
                            let dx = grid.place(x) - gl.x;
                            *slot += gl.w * ((-(dx * dx + dy2) * gl.glow).exp() * 0.45);
                        }
                    }
                } else if let Some(hue) = gl.hue {
                    for (i, x) in (range.start..range.end).enumerate() {
                        let dx = grid.place(x) - gl.x;
                        let energy = NeuralRaster::glint_energy(
                            dx,
                            dy,
                            dx * dx + dy2,
                            gl.r,
                            px,
                            gl.turn,
                            gl.w,
                            gl.hot,
                            gl.glow,
                            gl.rays_end_sq,
                            gl.hot_end,
                        );
                        let idx = row_off + lo_local + i;
                        scratch.light[idx] += energy;
                        let pr = &mut scratch.prism[idx];
                        pr[0] += energy * hue[0];
                        pr[1] += energy * hue[1];
                        pr[2] += energy * hue[2];
                    }
                } else {
                    let dst = &mut scratch.light[row_off + lo_local..row_off + range.end - area_min_x];
                    for (x, slot) in (range.start..range.end).zip(dst) {
                        let dx = grid.place(x) - gl.x;
                        *slot += NeuralRaster::glint_energy(
                            dx,
                            dy,
                            dx * dx + dy2,
                            gl.r,
                            px,
                            gl.turn,
                            gl.w,
                            gl.hot,
                            gl.glow,
                            gl.rays_end_sq,
                            gl.hot_end,
                        );
                    }
                }
            }
        }

        let strip_out_start = (strip_y0 - band_y0) * rw * 4;
        let strip_out_end = (strip_y1 - band_y0) * rw * 4;
        let (strip_pixels, _) = band_out[strip_out_start..strip_out_end].as_chunks_mut::<4>();

        if !ctx.morphing {
            let cx = color[0];
            let cy = color[1];
            let cz = color[2];
            let cw = color[3];
            let faint = ctx.faint;
            for y in strip_y0..strip_y1 {
                let to_core_y = grid.place(y) - ctx.core[1];
                let to_core_y2 = to_core_y * to_core_y;
                if !(to_core_y2 <= ctx.farthest) {
                    continue;
                }
                let ey = to_core_y / ctx.reach[1];
                let ey2 = ey * ey;
                if !(ey2 < 1.0) {
                    continue;
                }
                let (lo, hi, inner_lo, inner_hi) =
                    NeuralRaster::row_active_bounds(ctx.core[0], to_core_y2, ey2, ctx.bound, ctx.farthest, ctx.reach[0], grid);
                if lo >= hi {
                    continue;
                }
                let local_y = y - strip_y0;
                let src_row = &scratch.light[local_y * rw..][..rw];
                let dst_row = &mut strip_pixels[local_y * rw..][..rw];
                let draw_seg = |r0: usize, r1: usize, interior: bool, dst_row: &mut [[u8; 4]]| {
                    let s0 = r0 - area_min_x;
                    let s1 = r1 - area_min_x;
                    let src_seg = &src_row[s0..s1];
                    let dst_seg = &mut dst_row[s0..s1];
                    if interior && ctx.bound <= 0.0 && ctx.unit_color {
                        let (src_chunks, src_tail) = src_seg.as_chunks::<4>();
                        let (dst_chunks, dst_tail) = dst_seg.as_chunks_mut::<4>();
                        for (sc, dc) in src_chunks.iter().zip(dst_chunks.iter_mut()) {
                            if sc[0] > faint || sc[1] > faint || sc[2] > faint || sc[3] > faint {
                                for k in 0..4 {
                                    let lit = sc[k];
                                    if lit > faint {
                                        let a = (1.0 - (-lit * 1.05).exp()) * cw;
                                        dc[k] = [quantize_unit(cz * a), quantize_unit(cy * a), quantize_unit(cx * a), quantize_unit(a)];
                                    }
                                }
                            }
                        }
                        for (&lit, dst) in src_tail.iter().zip(dst_tail.iter_mut()) {
                            if lit > faint {
                                let a = (1.0 - (-lit * 1.05).exp()) * cw;
                                *dst = [quantize_unit(cz * a), quantize_unit(cy * a), quantize_unit(cx * a), quantize_unit(a)];
                            }
                        }
                        return;
                    }
                    let emit = |xi: usize, lit: f32, dst: &mut [u8; 4]| {
                        let to_core_x = (xi as f32 + 0.5) * px - ctx.core[0];
                        if ctx.bound > 0.0 && to_core_x * to_core_x + to_core_y2 > ctx.farthest {
                            return;
                        }
                        let mut a = 1.0 - (-lit * 1.05).exp();
                        if !interior {
                            let ex = to_core_x / ctx.reach[0];
                            let spread = ex * ex + ey2;
                            if spread > 0.6084 {
                                if spread >= 1.0 {
                                    return;
                                }
                                a *= 1.0 - smoothstep(0.78, 1.0, spread.sqrt());
                            }
                        }
                        a *= cw;
                        *dst = if ctx.unit_color {
                            [quantize_unit(cz * a), quantize_unit(cy * a), quantize_unit(cx * a), quantize_unit(a)]
                        } else {
                            [quantize_clamped(cz * a), quantize_clamped(cy * a), quantize_clamped(cx * a), quantize_clamped(a)]
                        };
                    };
                    let (src_chunks, src_tail) = src_seg.as_chunks::<4>();
                    let (dst_chunks, dst_tail) = dst_seg.as_chunks_mut::<4>();
                    for (ci, (sc, dc)) in src_chunks.iter().zip(dst_chunks.iter_mut()).enumerate() {
                        if sc[0] > faint || sc[1] > faint || sc[2] > faint || sc[3] > faint {
                            let base_x = r0 + ci * 4;
                            for k in 0..4 {
                                if sc[k] > faint {
                                    emit(base_x + k, sc[k], &mut dc[k]);
                                }
                            }
                        }
                    }
                    let tail_x = r0 + src_chunks.len() * 4;
                    for (i, (&lit, dst)) in src_tail.iter().zip(dst_tail.iter_mut()).enumerate() {
                        if lit > faint {
                            emit(tail_x + i, lit, dst);
                        }
                    }
                };
                if inner_lo < inner_hi {
                    if lo < inner_lo {
                        draw_seg(lo, inner_lo, false, dst_row);
                    }
                    draw_seg(inner_lo, inner_hi, true, dst_row);
                    if inner_hi < hi {
                        draw_seg(inner_hi, hi, false, dst_row);
                    }
                } else {
                    draw_seg(lo, hi, false, dst_row);
                }
            }
        } else {
            let faint = ctx.faint;
            let eval_morph_pixel = |x: usize, row: &MorphRow, lit: f32, p_r: f32, p_g: f32, p_b: f32| -> Option<[u8; 4]> {
                let pxv = grid.place(x);
                let vx = pxv - ctx.disk[0];
                let dist_sq = vx * vx + row.vy2;
                let in_disk = dist_sq <= ctx.disk_outer_sq;
                let in_halo = ctx.has_halo && dist_sq >= ctx.halo_inner_sq && dist_sq <= ctx.active_outer_sq;
                if !in_disk && !in_halo && lit <= faint && ctx.non_neg_color {
                    return None;
                }
                let to_core_x = pxv - ctx.core[0];
                if ctx.bound > 0.0 && to_core_x * to_core_x + row.to_core_y2 > ctx.farthest {
                    return None;
                }
                let e = if x >= row.edge_inner_lo && x < row.edge_inner_hi {
                    1.0
                } else {
                    let ex = to_core_x / ctx.reach[0];
                    let spread = ex * ex + row.ey2;
                    if spread >= 1.0 {
                        return None;
                    }
                    if spread <= 0.6084 { 1.0 } else { 1.0 - smoothstep(0.78, 1.0, spread.sqrt()) }
                };
                let mut red = color[0];
                let mut green = color[1];
                let mut blue = color[2];
                let mut total = lit;
                let mut pr = p_r;
                let mut pg = p_g;
                let mut pb = p_b;
                let mut fill = 0.0_f32;
                if in_disk || in_halo {
                    let around = dist_sq.sqrt();
                    let (angle, outline) = if ctx.has_star {
                        let a = row.vy.atan2(vx);
                        (a, ctx.radius * (1.0 + NeuralRaster::star(a) * ctx.flare[1]))
                    } else {
                        (0.0, ctx.radius)
                    };
                    if in_disk && ctx.disk[3] != 0.0 {
                        fill = NeuralRaster::covered(around, outline - ctx.px_half, outline + ctx.px_half) * ctx.disk[3];
                    }
                    if in_halo {
                        let rim = around - outline;
                        let rim_pow = -rim * rim / ctx.halo_denom;
                        if fill == 0.0 && ctx.non_neg_color && ctx.positive_halo && lit <= faint * 0.5 && rim_pow <= ctx.halo_half_faint_pow
                        {
                            return None;
                        }
                        if rim_pow > -ctx.halo_limit_pow {
                            let halo = rim_pow.exp();
                            if fill == 0.0 && ctx.non_neg_color && ctx.positive_halo && lit + halo * ctx.max_halo_factor <= faint {
                                return None;
                            }
                            if ctx.flare[2] == 0.0 {
                                total += halo * (ctx.flare[0] * 1.8);
                            } else {
                                let ang = if ctx.has_star { angle } else { row.vy.atan2(vx) };
                                let wave = 0.5 + 0.5 * (ang * 5.0 + ctx.phi1).sin() * (ang * 9.0 + ctx.phi2).sin();
                                let patches = wave * wave * wave;
                                total += halo * (ctx.flare[0] * 1.8 + ctx.flare[2] * (0.08 + patches * 0.34));
                                if ctx.spectral {
                                    let tint = halo * patches * ctx.flare[2] * 0.3;
                                    if tint != 0.0 {
                                        let a2 = ang * 2.0;
                                        pr += tint * (0.5 + 0.5 * a2.cos());
                                        pg += tint * (0.5 + 0.5 * (a2 + 2.094).cos());
                                        pb += tint * (0.5 + 0.5 * (a2 + 4.189).cos());
                                    }
                                }
                            }
                        } else if fill == 0.0 && ctx.non_neg_color && lit <= faint {
                            return None;
                        }
                    }
                }
                let mut alpha = if total != 0.0 { 1.0 - (-total * 1.05).exp() } else { 0.0 } * e;
                fill *= e;
                if fill > 0.0 {
                    let ink = if let Some(mask) = ctx.mask
                        && row.mask_row.valid
                        && (row.row_needs_fbm || row.row_reveal != 0.0)
                    {
                        mask.sample_at(
                            ctx.center_pixel_x + ((x as f32 + 0.5) - ctx.center_pixel_x) * ctx.mark_scale,
                            row.mask_row.y0,
                            row.mask_row.ty,
                        )
                    } else {
                        0.0
                    };
                    if ink != 0.0 {
                        let reveal = if row.row_needs_fbm {
                            let grain = NeuralRaster::fbm(vx / ctx.radius * 6.0, row.vy / ctx.radius * 6.0 + ctx.elapsed * 0.12);
                            let front = ctx.mark[0] * 1.6 - 0.8 + row.vy / ctx.radius + (grain - 0.5) * 0.36;
                            smoothstep(-0.22, 0.22, front) * ctx.reveal_gate
                        } else {
                            row.row_reveal
                        };
                        alpha = alpha * (1.0 - fill) + fill * (1.0 - ink * reveal);
                    } else {
                        alpha = alpha * (1.0 - fill) + fill;
                    }
                }
                let out_alpha = alpha * color[3];
                if out_alpha <= 0.0 && ctx.non_neg_color {
                    return None;
                }
                if ctx.spectral {
                    NeuralRaster::apply_prism(&mut red, &mut green, &mut blue, pr, pg, pb, 1.0 - fill);
                }
                Some(NeuralRaster::put(red, green, blue, out_alpha))
            };

            for y in strip_y0..strip_y1 {
                let Some(row) = NeuralRaster::plan_morph_row(
                    y,
                    ctx.core,
                    ctx.bound,
                    ctx.farthest,
                    ctx.reach,
                    ctx.disk,
                    ctx.mark,
                    ctx.radius,
                    ctx.has_flare,
                    ctx.reveal_gate,
                    ctx.active_outer_sq,
                    ctx.solid_disk_sq,
                    ctx.center_pixel_y,
                    ctx.mark_scale,
                    ctx.mask,
                    grid,
                ) else {
                    continue;
                };
                let local_y = y - strip_y0;
                let row_off = local_y * rw;
                let light_row = &scratch.light[row_off..][..rw];
                let dst_row = &mut strip_pixels[row_off..][..rw];
                let ext_ranges =
                    if row.act_lo < row.act_hi { [row.lo..row.act_lo, row.act_hi..row.hi] } else { [row.lo..row.hi, row.hi..row.hi] };
                for seg in ext_ranges {
                    if seg.is_empty() {
                        continue;
                    }
                    let s0 = seg.start - area_min_x;
                    let s1 = seg.end - area_min_x;
                    let src_seg = &light_row[s0..s1];
                    let dst_seg = &mut dst_row[s0..s1];
                    let (src_chunks, src_tail) = src_seg.as_chunks::<4>();
                    let (dst_chunks, dst_tail) = dst_seg.as_chunks_mut::<4>();
                    for (ci, (sc, dc)) in src_chunks.iter().zip(dst_chunks.iter_mut()).enumerate() {
                        if !ctx.non_neg_color || sc[0] > faint || sc[1] > faint || sc[2] > faint || sc[3] > faint {
                            let base_x = seg.start + ci * 4;
                            let base_local = s0 + ci * 4;
                            for k in 0..4 {
                                let lit = sc[k];
                                if ctx.non_neg_color && !(lit > faint) {
                                    continue;
                                }
                                let xi = base_x + k;
                                let to_core_x = grid.place(xi) - ctx.core[0];
                                if ctx.bound > 0.0 && to_core_x * to_core_x + row.to_core_y2 > ctx.farthest {
                                    continue;
                                }
                                let e = if xi >= row.edge_inner_lo && xi < row.edge_inner_hi {
                                    1.0
                                } else {
                                    NeuralRaster::edge(to_core_x / ctx.reach[0], row.ey)
                                };
                                let a = (1.0 - (-lit * 1.05).exp()) * e * color[3];
                                if ctx.non_neg_color && !(a > 0.0) {
                                    continue;
                                }
                                let mut red = color[0];
                                let mut green = color[1];
                                let mut blue = color[2];
                                if strip_has_prism {
                                    let p = scratch.prism[row_off + base_local + k];
                                    NeuralRaster::apply_prism(&mut red, &mut green, &mut blue, p[0], p[1], p[2], 1.0);
                                }
                                dc[k] = NeuralRaster::put(red, green, blue, a);
                            }
                        }
                    }
                    let tail_x = seg.start + src_chunks.len() * 4;
                    let tail_local = s0 + src_chunks.len() * 4;
                    for (i, (&lit, dst)) in src_tail.iter().zip(dst_tail.iter_mut()).enumerate() {
                        if ctx.non_neg_color && !(lit > faint) {
                            continue;
                        }
                        let xi = tail_x + i;
                        let to_core_x = grid.place(xi) - ctx.core[0];
                        if ctx.bound > 0.0 && to_core_x * to_core_x + row.to_core_y2 > ctx.farthest {
                            continue;
                        }
                        let e = if xi >= row.edge_inner_lo && xi < row.edge_inner_hi {
                            1.0
                        } else {
                            NeuralRaster::edge(to_core_x / ctx.reach[0], row.ey)
                        };
                        let a = (1.0 - (-lit * 1.05).exp()) * e * color[3];
                        if ctx.non_neg_color && !(a > 0.0) {
                            continue;
                        }
                        let mut red = color[0];
                        let mut green = color[1];
                        let mut blue = color[2];
                        if strip_has_prism {
                            let p = scratch.prism[row_off + tail_local + i];
                            NeuralRaster::apply_prism(&mut red, &mut green, &mut blue, p[0], p[1], p[2], 1.0);
                        }
                        *dst = NeuralRaster::put(red, green, blue, a);
                    }
                }
                if row.act_lo < row.act_hi {
                    let ring_ranges = if row.solid_lo < row.solid_hi {
                        [row.act_lo..row.solid_lo, row.solid_hi..row.act_hi]
                    } else {
                        [row.act_lo..row.act_hi, row.act_hi..row.act_hi]
                    };
                    for seg in ring_ranges {
                        for x in seg {
                            let local_x = x - area_min_x;
                            let p = if strip_has_prism { scratch.prism[row_off + local_x] } else { [0.0; 3] };
                            if let Some(pix) = eval_morph_pixel(x, &row, light_row[local_x], p[0], p[1], p[2]) {
                                dst_row[local_x] = pix;
                            }
                        }
                    }
                }
                if row.solid_lo < row.solid_hi {
                    let s0 = row.solid_lo - area_min_x;
                    let s1 = row.solid_hi - area_min_x;
                    if !row.row_needs_fbm {
                        if let Some(mask) = ctx.mask
                            && row.mask_row.valid
                            && row.row_reveal != 0.0
                        {
                            for (x, dst) in (row.solid_lo..row.solid_hi).zip(&mut dst_row[s0..s1]) {
                                let ink = mask.sample_at(
                                    ctx.center_pixel_x + ((x as f32 + 0.5) - ctx.center_pixel_x) * ctx.mark_scale,
                                    row.mask_row.y0,
                                    row.mask_row.ty,
                                );
                                if ink == 0.0 {
                                    *dst = ctx.solid_pixel;
                                } else {
                                    let a = (1.0 - ink * row.row_reveal) * color[3];
                                    if !ctx.non_neg_color || a > 0.0 {
                                        *dst = NeuralRaster::put(color[0], color[1], color[2], a);
                                    }
                                }
                            }
                        } else {
                            dst_row[s0..s1].fill(ctx.solid_pixel);
                        }
                    } else if let Some(mask) = ctx.mask {
                        let vy_term = row.vy / ctx.radius;
                        let vy_fbm = [vy_term * 6.0 + ctx.elapsed * 0.12; 4];
                        let mut x = row.solid_lo;
                        while x + 4 <= row.solid_hi {
                            let inks = [
                                mask.sample_at(
                                    ctx.center_pixel_x + ((x as f32 + 0.5) - ctx.center_pixel_x) * ctx.mark_scale,
                                    row.mask_row.y0,
                                    row.mask_row.ty,
                                ),
                                mask.sample_at(
                                    ctx.center_pixel_x + (((x + 1) as f32 + 0.5) - ctx.center_pixel_x) * ctx.mark_scale,
                                    row.mask_row.y0,
                                    row.mask_row.ty,
                                ),
                                mask.sample_at(
                                    ctx.center_pixel_x + (((x + 2) as f32 + 0.5) - ctx.center_pixel_x) * ctx.mark_scale,
                                    row.mask_row.y0,
                                    row.mask_row.ty,
                                ),
                                mask.sample_at(
                                    ctx.center_pixel_x + (((x + 3) as f32 + 0.5) - ctx.center_pixel_x) * ctx.mark_scale,
                                    row.mask_row.y0,
                                    row.mask_row.ty,
                                ),
                            ];
                            let base = x - area_min_x;
                            if inks[0] == 0.0 && inks[1] == 0.0 && inks[2] == 0.0 && inks[3] == 0.0 {
                                dst_row[base..base + 4].fill(ctx.solid_pixel);
                            } else {
                                let vx_arg = std::array::from_fn(|k| (((x + k) as f32 + 0.5) * px - ctx.disk[0]) / ctx.radius * 6.0);
                                let grain = NeuralRaster::fbm4(vx_arg, vy_fbm);
                                let front = std::array::from_fn(|k| ctx.mark[0] * 1.6 - 0.8 + vy_term + (grain[k] - 0.5) * 0.36);
                                let rev = NeuralRaster::smoothstep4(-0.22, 0.22, front);
                                for k in 0..4 {
                                    let ink = inks[k];
                                    let r = rev[k] * ctx.reveal_gate;
                                    if ink == 0.0 || r == 0.0 {
                                        dst_row[base + k] = ctx.solid_pixel;
                                    } else {
                                        let a = (1.0 - ink * r) * color[3];
                                        if !ctx.non_neg_color || a > 0.0 {
                                            dst_row[base + k] = NeuralRaster::put(color[0], color[1], color[2], a);
                                        }
                                    }
                                }
                            }
                            x += 4;
                        }
                        while x < row.solid_hi {
                            let ink = mask.sample_at(
                                ctx.center_pixel_x + ((x as f32 + 0.5) - ctx.center_pixel_x) * ctx.mark_scale,
                                row.mask_row.y0,
                                row.mask_row.ty,
                            );
                            let local_x = x - area_min_x;
                            if ink == 0.0 {
                                dst_row[local_x] = ctx.solid_pixel;
                            } else {
                                let vx = grid.place(x) - ctx.disk[0];
                                let grain = NeuralRaster::fbm(vx / ctx.radius * 6.0, vy_term * 6.0 + ctx.elapsed * 0.12);
                                let r = smoothstep(-0.22, 0.22, ctx.mark[0] * 1.6 - 0.8 + vy_term + (grain - 0.5) * 0.36) * ctx.reveal_gate;
                                let a = (1.0 - ink * r) * color[3];
                                if !ctx.non_neg_color || a > 0.0 {
                                    dst_row[local_x] = NeuralRaster::put(color[0], color[1], color[2], a);
                                }
                            }
                            x += 1;
                        }
                    }
                }
            }
        }

        for sp in ctx.sprites {
            if sp.max_y <= strip_y0 || sp.min_y >= strip_y1 {
                continue;
            }
            let y0 = sp.min_y.max(strip_y0);
            let y1 = sp.max_y.min(strip_y1);
            for y in y0..y1 {
                let py = (y as f32 + 0.5) * px;
                let qy = py - sp.y;
                let range = NeuralRaster::rotated_row_range(qy, sp.ux, sp.uy, sp.limit_x, sp.limit_y, sp.x, s, sp.min_x, sp.max_x);
                if range.is_empty() {
                    continue;
                }
                let gap_y = swift_min_f32(py, ctx.view_height - py);
                let uy_qy = sp.uy * qy;
                let ux_qy = sp.ux * qy;
                let dst_row = &mut strip_pixels[(y - strip_y0) * rw..][..rw];
                let dst_seg = &mut dst_row[range.start - area_min_x..range.end - area_min_x];
                for (x, dst) in (range.start..range.end).zip(dst_seg) {
                    let pxv = (x as f32 + 0.5) * px;
                    let qx = pxv - sp.x;
                    let local_x = sp.ux * qx + uy_qy;
                    let local_y = -sp.uy * qx + ux_qy;
                    if !(local_x.abs() <= sp.limit_x && local_y.abs() <= sp.limit_y) {
                        continue;
                    }
                    let cover = NeuralRaster::sprite_cover(sp, local_x, local_y, px_aa);
                    if !(cover > 0.0) {
                        continue;
                    }
                    let gap = swift_min_f32(swift_min_f32(pxv, ctx.view_width - pxv), gap_y);
                    let edge = if gap >= 26.0 { 1.0 } else { smoothstep(0.0, 26.0, gap) };
                    let alpha = swift_min_f32(1.0, swift_max_f32(0.0, cover * sp.w * edge)) * color[3];
                    if !(alpha > 0.0) {
                        continue;
                    }
                    let keep = 1.0 - alpha;
                    dst[0] = quantize_clamped(color[2] * alpha + f32::from(dst[0]) / 255.0 * keep);
                    dst[1] = quantize_clamped(color[1] * alpha + f32::from(dst[1]) / 255.0 * keep);
                    dst[2] = quantize_clamped(color[0] * alpha + f32::from(dst[2]) / 255.0 * keep);
                    dst[3] = quantize_clamped(alpha + f32::from(dst[3]) / 255.0 * keep);
                }
            }
        }

        strip_y0 = strip_y1;
    }
}

pub struct NeuralRaster {
    scratch: RasterScratch,
    worker_scratches: Vec<RasterScratch>,
    core_cols: Vec<f32>,
    particles: Vec<ActiveParticle>,
    segments: Vec<ActiveSegment>,
    rings: Vec<Wave>,
    glints: Vec<ActiveGlint>,
    sprites: Vec<ActiveSprite>,
}

impl Default for NeuralRaster {
    fn default() -> Self {
        Self::new()
    }
}

impl NeuralRaster {
    pub fn new() -> Self {
        Self {
            scratch: RasterScratch::default(),
            worker_scratches: Vec::new(),
            core_cols: Vec::new(),
            particles: Vec::new(),
            segments: Vec::new(),
            rings: Vec::new(),
            glints: Vec::new(),
            sprites: Vec::new(),
        }
    }

    #[inline(always)]
    fn sprite_cover(sp: &ActiveSprite, local_x: f32, local_y: f32, px_aa: f32) -> f32 {
        if sp.mode > 1.5 {
            let ax = swift_max_f32(local_x.abs() - (sp.extent_x - sp.extent_y), 0.0);
            let d2 = ax * ax + local_y * local_y;
            if !(d2 < sp.line_high_sq) {
                0.0
            } else if d2 <= sp.line_low_sq {
                1.0
            } else {
                1.0 - smoothstep(-px_aa, px_aa, d2.sqrt() - sp.extent_y)
            }
        } else if sp.mode > 0.0 {
            let nx = local_x / sp.extent_x;
            let ny = local_y / sp.extent_y;
            let r2 = nx * nx + ny * ny;
            if !(r2 < 1.0) {
                0.0
            } else {
                let fade = if r2 <= 0.5625 { 1.0 } else { 1.0 - smoothstep(0.75, 1.0, r2.sqrt()) };
                (-r2 * 3.2).exp() * fade
            }
        } else {
            let nx = local_x / sp.extent_x;
            let ny = local_y / sp.extent_y;
            let r2 = nx * nx + ny * ny;
            if !(r2 < sp.ell_high_sq) {
                0.0
            } else if r2 <= sp.ell_low_sq {
                1.0
            } else {
                1.0 - smoothstep(-px_aa, px_aa, (r2.sqrt() - 1.0) * sp.min_extent)
            }
        }
    }

    #[inline(always)]
    fn reach(amount: f32) -> f32 {
        let ratio = amount / CUTOFF;
        if ratio > 1.0 { ratio.ln().sqrt() } else { 0.0 }
    }

    #[inline(always)]
    fn hash(x: f32, y: f32) -> f32 {
        let mut px = x * 123.34;
        let mut py = y * 456.21;
        px -= px.floor();
        py -= py.floor();
        let shift = px * (px + 45.32) + py * (py + 45.32);
        px += shift;
        py += shift;
        let value = px * py;
        value - value.floor()
    }

    #[inline(always)]
    fn noise(x: f32, y: f32) -> f32 {
        let ix = x.floor();
        let iy = y.floor();
        let fx = x - ix;
        let fy = y - iy;
        let wx = fx * fx * (3.0 - 2.0 * fx);
        let wy = fy * fy * (3.0 - 2.0 * fy);
        let a = Self::hash(ix, iy);
        let b = Self::hash(ix + 1.0, iy);
        let c = Self::hash(ix, iy + 1.0);
        let d = Self::hash(ix + 1.0, iy + 1.0);
        let top = a + (b - a) * wx;
        let bottom = c + (d - c) * wx;
        top + (bottom - top) * wy
    }

    #[inline(always)]
    fn fbm(x: f32, y: f32) -> f32 {
        let mut value = 0.0_f32;
        let mut amplitude = 0.5_f32;
        let mut px = x;
        let mut py = y;
        for _ in 0..5 {
            value += amplitude * Self::noise(px, py);
            px = px * 2.03 + 17.1;
            py = py * 2.03 + 9.7;
            amplitude *= 0.5;
        }
        value
    }

    #[inline(always)]
    fn floor4(x: [f32; 4]) -> [f32; 4] {
        let magic = 12_582_912.0_f32;
        std::array::from_fn(|i| {
            let r = (x[i] + magic) - magic;
            r - if r > x[i] { 1.0 } else { 0.0 }
        })
    }

    #[inline(always)]
    fn smoothstep4(edge0: f32, edge1: f32, x: [f32; 4]) -> [f32; 4] {
        let inv = edge1 - edge0;
        std::array::from_fn(|i| {
            let t = ((x[i] - edge0) / inv).max(0.0).min(1.0);
            t * t * (3.0 - 2.0 * t)
        })
    }

    #[inline(always)]
    fn hash4(x: [f32; 4], y: [f32; 4]) -> [f32; 4] {
        let mut px = std::array::from_fn(|i| x[i] * 123.34);
        let mut py = std::array::from_fn(|i| y[i] * 456.21);
        let fpx = Self::floor4(px);
        let fpy = Self::floor4(py);
        for i in 0..4 {
            px[i] -= fpx[i];
            py[i] -= fpy[i];
            let shift = px[i] * (px[i] + 45.32) + py[i] * (py[i] + 45.32);
            px[i] += shift;
            py[i] += shift;
        }
        let value = std::array::from_fn(|i| px[i] * py[i]);
        let fv = Self::floor4(value);
        std::array::from_fn(|i| value[i] - fv[i])
    }

    #[inline(always)]
    fn noise4(x: [f32; 4], y: [f32; 4]) -> [f32; 4] {
        let ix = Self::floor4(x);
        let iy = Self::floor4(y);
        let fx: [f32; 4] = std::array::from_fn(|i| x[i] - ix[i]);
        let fy: [f32; 4] = std::array::from_fn(|i| y[i] - iy[i]);
        let wx: [f32; 4] = std::array::from_fn(|i| fx[i] * fx[i] * (3.0 - 2.0 * fx[i]));
        let wy: [f32; 4] = std::array::from_fn(|i| fy[i] * fy[i] * (3.0 - 2.0 * fy[i]));
        let ix1 = std::array::from_fn(|i| ix[i] + 1.0);
        let iy1 = std::array::from_fn(|i| iy[i] + 1.0);
        let a = Self::hash4(ix, iy);
        let b = Self::hash4(ix1, iy);
        let c = Self::hash4(ix, iy1);
        let d = Self::hash4(ix1, iy1);
        std::array::from_fn(|i| {
            let top = a[i] + (b[i] - a[i]) * wx[i];
            let bottom = c[i] + (d[i] - c[i]) * wx[i];
            top + (bottom - top) * wy[i]
        })
    }

    #[inline(always)]
    fn fbm4(x: [f32; 4], y: [f32; 4]) -> [f32; 4] {
        let mut value = [0.0_f32; 4];
        let mut amplitude = 0.5_f32;
        let mut px = x;
        let mut py = y;
        for _ in 0..5 {
            let n = Self::noise4(px, py);
            for i in 0..4 {
                value[i] += amplitude * n[i];
                px[i] = px[i] * 2.03 + 17.1;
                py[i] = py[i] * 2.03 + 9.7;
            }
            amplitude *= 0.5;
        }
        value
    }

    #[inline(always)]
    fn covered(distance: f32, low: f32, high: f32) -> f32 {
        if distance >= high {
            0.0
        } else if distance <= low {
            1.0
        } else {
            1.0 - smoothstep(low, high, distance)
        }
    }

    #[inline(always)]
    fn make_box(cx: f32, cy: f32, rx: f32, ry: f32, scale: f32) -> PixelBox {
        let x0 = (cx - rx) * scale;
        let y0 = (cy - ry) * scale;
        let x1 = (cx + rx) * scale;
        let y1 = (cy + ry) * scale;
        if !x0.is_finite() || !y0.is_finite() || !x1.is_finite() || !y1.is_finite() {
            return PixelBox::EMPTY;
        }
        PixelBox {
            min_x: floor_i64(x0),
            min_y: floor_i64(y0),
            max_x: ceil_i64(x1).saturating_add(1),
            max_y: ceil_i64(y1).saturating_add(1),
        }
    }

    #[inline(always)]
    fn circle_row_range(center_x: f32, dy2: f32, limit: f32, scale: f32, min_x: usize, max_x: usize) -> Range<usize> {
        let rem = limit - dy2;
        if !(rem >= 0.0) {
            return min_x..min_x;
        }
        let span = rem.sqrt();
        let lo_f = (center_x - span) * scale;
        let hi_f = (center_x + span) * scale;
        if !lo_f.is_finite() || !hi_f.is_finite() {
            return min_x..max_x;
        }
        let lo = floor_i64(lo_f).saturating_sub(1).clamp(min_x as i64, max_x as i64) as usize;
        let hi = ceil_i64(hi_f).saturating_add(1).clamp(lo as i64, max_x as i64) as usize;
        lo..hi
    }

    #[inline(always)]
    fn trimmed_circle_range(center_x: f32, dy2: f32, limit: f32, grid: &Grid, min_x: usize, max_x: usize) -> Range<usize> {
        let r = Self::circle_row_range(center_x, dy2, limit, grid.scale, min_x, max_x);
        let mut lo = r.start;
        let mut hi = r.end;
        while lo < hi {
            let dx = grid.place(lo) - center_x;
            if dx * dx + dy2 <= limit {
                break;
            }
            lo += 1;
        }
        while hi > lo {
            let dx = grid.place(hi - 1) - center_x;
            if dx * dx + dy2 <= limit {
                break;
            }
            hi -= 1;
        }
        lo..hi
    }

    #[inline(always)]
    fn annulus_segments(
        center_x: f32,
        vy2: f32,
        inner_sq: f32,
        outer_sq: f32,
        grid: &Grid,
        min_x: usize,
        max_x: usize,
    ) -> (Range<usize>, Range<usize>) {
        let outer_range = Self::circle_row_range(center_x, vy2, outer_sq, grid.scale, min_x, max_x);
        if outer_range.is_empty() {
            return (outer_range.clone(), outer_range);
        }
        let hole = if inner_sq > vy2 { (inner_sq - vy2).sqrt() } else { 0.0 };
        if !(hole > grid.px) {
            let end = outer_range.end;
            return (outer_range, end..end);
        }
        let lo_f = (center_x - hole) * grid.scale;
        let hi_f = (center_x + hole) * grid.scale;
        if !lo_f.is_finite() || !hi_f.is_finite() {
            let end = outer_range.end;
            return (outer_range, end..end);
        }
        let hole_lo = ceil_i64(lo_f).clamp(outer_range.start as i64, outer_range.end as i64) as usize;
        let hole_hi = floor_i64(hi_f).clamp(outer_range.start as i64, outer_range.end as i64) as usize;
        let seg1 = outer_range.start..outer_range.end.min(hole_lo);
        let seg2 = seg1.end.max(hole_hi)..outer_range.end;
        (seg1, seg2)
    }

    #[inline(always)]
    fn hue(angle: f32) -> [f32; 3] {
        [0.5 + 0.5 * angle.cos(), 0.5 + 0.5 * (angle + 2.094).cos(), 0.5 + 0.5 * (angle + 4.189).cos()]
    }

    #[inline(always)]
    fn glint_energy(
        dx: f32,
        dy: f32,
        square: f32,
        r: f32,
        px: f32,
        turn: f32,
        weight: f32,
        hot: f32,
        glow: f32,
        rays_end_sq: f32,
        hot_end: f32,
    ) -> f32 {
        let mut shine = 0.0_f32;
        if square < rays_end_sq {
            let distance = square.sqrt();
            let base = 0.5 + 0.5 * ((dy.atan2(dx) + turn) * 6.0).cos();
            let rays = base * base * base * base * base;
            let outline = r * (0.4 + rays * 0.9);
            shine = Self::covered(distance, outline - px * 0.5, outline + px * 0.5) * 1.5;
        }
        if square < hot_end {
            shine += (-square * hot).exp() * 1.8;
        }
        weight * (shine + (-square * glow).exp() * 0.45)
    }

    #[inline(always)]
    fn row_active_bounds(
        core_x: f32,
        to_core_y2: f32,
        ey2: f32,
        bound: f32,
        farthest: f32,
        reach_x: f32,
        grid: &Grid,
    ) -> (usize, usize, usize, usize) {
        let mut lo = grid.area.min_x as usize;
        let mut hi = grid.area.max_x as usize;
        if bound > 0.0 {
            let r = Self::circle_row_range(core_x, to_core_y2, farthest, grid.scale, lo, hi);
            lo = r.start;
            hi = r.end;
        }
        if lo < hi {
            let span = (1.0 - ey2).sqrt() * reach_x;
            let lo_f = (core_x - span) * grid.scale;
            let hi_f = (core_x + span) * grid.scale;
            if lo_f.is_finite() && hi_f.is_finite() {
                lo = floor_i64(lo_f).saturating_sub(1).clamp(lo as i64, hi as i64) as usize;
                hi = ceil_i64(hi_f).saturating_add(1).clamp(lo as i64, hi as i64) as usize;
            }
        }
        if lo >= hi {
            return (lo, lo, lo, lo);
        }
        if !(ey2 < 0.6084) {
            return (lo, hi, hi, hi);
        }
        let in_span = (0.6084 - ey2).sqrt() * reach_x;
        let in_lo_f = (core_x - in_span) * grid.scale;
        let in_hi_f = (core_x + in_span) * grid.scale;
        if !in_lo_f.is_finite() || !in_hi_f.is_finite() {
            return (lo, hi, hi, hi);
        }
        let mut inner_lo = ceil_i64(in_lo_f).clamp(lo as i64, hi as i64) as usize;
        let mut inner_hi = floor_i64(in_hi_f).clamp(lo as i64, hi as i64) as usize;
        while inner_lo < inner_hi {
            let ex = (grid.place(inner_lo) - core_x) / reach_x;
            if ex * ex + ey2 <= 0.6084 {
                break;
            }
            inner_lo += 1;
        }
        while inner_hi > inner_lo {
            let ex = (grid.place(inner_hi - 1) - core_x) / reach_x;
            if ex * ex + ey2 <= 0.6084 {
                break;
            }
            inner_hi -= 1;
        }
        (lo, hi, inner_lo, inner_hi)
    }

    #[inline(always)]
    fn edge(x: f32, y: f32) -> f32 {
        let spread = x * x + y * y;
        if spread <= 0.6084 { 1.0 } else { 1.0 - smoothstep(0.78, 1.0, spread.sqrt()) }
    }

    #[inline(always)]
    fn put(red: f32, green: f32, blue: f32, alpha: f32) -> [u8; 4] {
        [quantize_clamped(blue * alpha), quantize_clamped(green * alpha), quantize_clamped(red * alpha), quantize_clamped(alpha)]
    }

    #[inline(always)]
    fn star(angle: f32) -> f32 {
        let first = 0.5 + 0.5 * (angle * 7.0 + 0.4).cos();
        let second = 0.5 + 0.5 * (angle * 11.0 - 1.1).cos();
        let first2 = first * first;
        let second2 = second * second;
        let second5 = second2 * second2 * second;
        first2 * first2 * first2 * first * 0.42 + second5 * second5 * 0.22
    }

    #[inline(always)]
    fn apply_prism(red: &mut f32, green: &mut f32, blue: &mut f32, p_r: f32, p_g: f32, p_b: f32, weight: f32) {
        if p_r == 0.0 && p_g == 0.0 && p_b == 0.0 {
            return;
        }
        let top = swift_max_f32(1.0, swift_max_f32(p_r, swift_max_f32(p_g, p_b)));
        let amount = swift_min_f32(0.72, (p_r * p_r + p_g * p_g + p_b * p_b).sqrt() * 0.48) * weight;
        *red += (0.4 + p_r / top * 0.6 - *red) * amount;
        *green += (0.4 + p_g / top * 0.6 - *green) * amount;
        *blue += (0.4 + p_b / top * 0.6 - *blue) * amount;
    }

    fn core_box(frame: &ChatNeuralFrame, scale: f32) -> Option<PixelBox> {
        let core = frame.core;
        if !(core[3] > 0.0 && core[2] > 0.0) {
            return None;
        }
        let radius = core[2] * Self::reach(core[3]);
        Some(Self::make_box(core[0], core[1], radius, radius, scale))
    }

    #[inline(always)]
    fn particle_radius(item: [f32; 4], px: f32) -> f32 {
        swift_max_f32(item[2] + px * 0.6, item[2] * 2.5_f32.sqrt() * Self::reach(item[3].abs() * 0.3))
    }

    #[inline(always)]
    fn segment_radius(info: [f32; 4], px: f32) -> f32 {
        swift_max_f32(info[1] + px * 0.6, info[2] * Self::reach(info[0].abs() * 0.55))
    }

    #[inline(always)]
    fn ring_width(ring: [f32; 4], info: [f32; 4], px: f32) -> f32 {
        if info[2] > 0.0 { info[2] } else { swift_max_f32(px * 0.7, ring[2] * 0.06) }
    }

    #[inline(always)]
    fn ring_outer(ring: [f32; 4], info: [f32; 4], px: f32) -> (f32, f32) {
        let width = Self::ring_width(ring, info, px);
        let spread = width * 14.0_f32.sqrt() * Self::reach(ring[3].abs() * 1.05);
        let wobble = 0.13 * (1.0 - info[1]).abs() * ring[2].abs();
        (swift_max_f32(0.0, ring[2].abs() - wobble - spread), ring[2].abs() + wobble + spread)
    }

    #[inline(always)]
    fn glint_radius(item: [f32; 4], px: f32) -> f32 {
        let r = swift_max_f32(item[2], px * 0.4);
        swift_max_f32(r * 1.3 + px * 0.5, r * 7.0_f32.sqrt() * Self::reach(item[3].abs() * 3.75))
    }

    #[inline(always)]
    fn sprite_box(item: [f32; 4], pose: [f32; 4], px: f32, scale: f32) -> PixelBox {
        let extent_x = item[2] * pose[2] + px;
        let extent_y = item[2] + px;
        let radius_x = pose[0].abs() * extent_x + pose[1].abs() * extent_y;
        let radius_y = pose[1].abs() * extent_x + pose[0].abs() * extent_y;
        Self::make_box(item[0], item[1], radius_x, radius_y, scale)
    }

    fn region(frame: &ChatNeuralFrame, full: PixelBox, scale: f32, px: f32, morphing: bool) -> PixelBox {
        if morphing || full.max_x.saturating_mul(full.max_y) <= FULL_LIMIT {
            return full;
        }
        let mut main = PixelBox::EMPTY;
        if let Some(core) = Self::core_box(frame, scale) {
            main = main.union(core);
        }
        for &item in &frame.particles {
            let radius = Self::particle_radius(item, px);
            main = main.union(Self::make_box(item[0], item[1], radius, radius, scale));
        }
        for (&segment, &info) in frame.segments.iter().zip(frame.segment_info.iter()) {
            let radius = Self::segment_radius(info, px);
            main = main.union(Self::make_box(
                (segment[0] + segment[2]) / 2.0,
                (segment[1] + segment[3]) / 2.0,
                (segment[2] - segment[0]).abs() / 2.0 + radius,
                (segment[3] - segment[1]).abs() / 2.0 + radius,
                scale,
            ));
        }
        for (&ring, &info) in frame.rings.iter().zip(frame.ring_info.iter()) {
            let outer = Self::ring_outer(ring, info, px).1;
            main = main.union(Self::make_box(ring[0], ring[1], outer, outer, scale));
        }
        for &item in &frame.glints {
            let radius = Self::glint_radius(item, px);
            main = main.union(Self::make_box(item[0], item[1], radius, radius, scale));
        }
        if frame.bound > 0.0 {
            main = main.intersection(Self::make_box(frame.core[0], frame.core[1], frame.bound, frame.bound, scale));
        }
        let mut result = main;
        for pair in frame.sprites.chunks_exact(2) {
            result = result.union(Self::sprite_box(pair[0], pair[1], px, scale));
        }
        result.intersection(full)
    }

    #[inline(always)]
    fn rotated_row_range(
        qy: f32,
        ux: f32,
        uy: f32,
        limit_x: f32,
        limit_y: f32,
        origin_x: f32,
        scale: f32,
        min_x: usize,
        max_x: usize,
    ) -> Range<usize> {
        let mut lo = f32::NEG_INFINITY;
        let mut hi = f32::INFINITY;
        if ux.abs() > 1e-7 {
            let a = (-limit_x - uy * qy) / ux;
            let b = (limit_x - uy * qy) / ux;
            lo = swift_max_f32(lo, swift_min_f32(a, b));
            hi = swift_min_f32(hi, swift_max_f32(a, b));
        } else if (uy * qy).abs() > limit_x {
            return min_x..min_x;
        }
        if uy.abs() > 1e-7 {
            let a = (ux * qy - limit_y) / uy;
            let b = (ux * qy + limit_y) / uy;
            lo = swift_max_f32(lo, swift_min_f32(a, b));
            hi = swift_min_f32(hi, swift_max_f32(a, b));
        } else if (ux * qy).abs() > limit_y {
            return min_x..min_x;
        }
        if !(lo <= hi) {
            return min_x..min_x;
        }
        let lo_f = (origin_x + lo) * scale;
        let hi_f = (origin_x + hi) * scale;
        if !lo_f.is_finite() || !hi_f.is_finite() {
            return min_x..max_x;
        }
        let ix0 = floor_i64(lo_f).saturating_sub(1).clamp(min_x as i64, max_x as i64) as usize;
        let ix1 = ceil_i64(hi_f).saturating_add(1).clamp(ix0 as i64, max_x as i64) as usize;
        ix0..ix1
    }

    fn plan_morph_row(
        y: usize,
        core: [f32; 4],
        bound: f32,
        farthest: f32,
        reach: [f32; 2],
        disk: [f32; 4],
        mark: [f32; 4],
        radius: f32,
        has_flare: bool,
        reveal_gate: f32,
        active_outer_sq: f32,
        solid_disk_sq: f32,
        center_pixel_y: f32,
        mark_scale: f32,
        mask: Option<&ChatNeuralMask>,
        grid: &Grid,
    ) -> Option<MorphRow> {
        let py = grid.place(y);
        let to_core_y = py - core[1];
        let to_core_y2 = to_core_y * to_core_y;
        if !(to_core_y2 <= farthest) {
            return None;
        }
        let ey = to_core_y / reach[1];
        let ey2 = ey * ey;
        if !(ey2 < 1.0) {
            return None;
        }
        let (lo, hi, edge_inner_lo, edge_inner_hi) = Self::row_active_bounds(core[0], to_core_y2, ey2, bound, farthest, reach[0], grid);
        if lo >= hi {
            return None;
        }
        let vy = py - disk[1];
        let vy2 = vy * vy;
        let my = center_pixel_y + ((y as f32 + 0.5) - center_pixel_y) * mark_scale;
        let mask_row = mask.map_or(MaskRow { y0: 0, ty: 0.0, valid: false }, |m| m.sample_row(my));
        let (row_needs_fbm, row_reveal) = if mask.is_none() || !mask_row.valid {
            (false, 0.0)
        } else if !has_flare {
            (false, mark[0])
        } else if mark[0] >= 1.0 {
            (false, 1.0)
        } else if reveal_gate == 0.0 {
            (false, 0.0)
        } else {
            let base_front = mark[0] * 1.6 - 0.8 + vy / radius;
            if base_front >= 0.4001 {
                (false, reveal_gate)
            } else if base_front <= -0.4001 {
                (false, 0.0)
            } else {
                (true, 0.0)
            }
        };
        let (act_lo, act_hi) = if vy2 <= active_outer_sq {
            let r = Self::circle_row_range(disk[0], vy2, active_outer_sq, grid.scale, lo, hi);
            (r.start, r.end)
        } else {
            (hi, hi)
        };
        let mut solid_lo = act_hi;
        let mut solid_hi = act_hi;
        if solid_disk_sq >= 0.0 && vy2 < solid_disk_sq && edge_inner_lo < edge_inner_hi {
            let s_span = (solid_disk_sq - vy2).sqrt();
            let lo_f = (disk[0] - s_span) * grid.scale;
            let hi_f = (disk[0] + s_span) * grid.scale;
            if lo_f.is_finite() && hi_f.is_finite() {
                let bound_lo = act_lo.max(edge_inner_lo);
                let bound_hi = act_hi.min(edge_inner_hi);
                let mut s_lo = ceil_i64(lo_f).clamp(bound_lo as i64, bound_hi as i64) as usize;
                let mut s_hi = floor_i64(hi_f).clamp(bound_lo as i64, bound_hi as i64) as usize;
                if bound > 0.0 && s_lo < s_hi {
                    let f_span = (farthest - to_core_y2).sqrt();
                    let flo_f = (core[0] - f_span) * grid.scale;
                    let fhi_f = (core[0] + f_span) * grid.scale;
                    if flo_f.is_finite() && fhi_f.is_finite() {
                        s_lo = ceil_i64(flo_f).clamp(s_lo as i64, s_hi as i64) as usize;
                        s_hi = floor_i64(fhi_f).clamp(s_lo as i64, s_hi as i64) as usize;
                    }
                }
                while s_lo < s_hi {
                    let pxv = grid.place(s_lo);
                    let dx = pxv - disk[0];
                    let cx = pxv - core[0];
                    if dx * dx + vy2 <= solid_disk_sq && (bound <= 0.0 || cx * cx + to_core_y2 <= farthest) {
                        break;
                    }
                    s_lo += 1;
                }
                while s_hi > s_lo {
                    let pxv = grid.place(s_hi - 1);
                    let dx = pxv - disk[0];
                    let cx = pxv - core[0];
                    if dx * dx + vy2 <= solid_disk_sq && (bound <= 0.0 || cx * cx + to_core_y2 <= farthest) {
                        break;
                    }
                    s_hi -= 1;
                }
                if s_lo < s_hi {
                    solid_lo = s_lo;
                    solid_hi = s_hi;
                }
            }
        }
        Some(MorphRow {
            to_core_y2,
            ey,
            ey2,
            vy,
            vy2,
            lo,
            hi,
            edge_inner_lo,
            edge_inner_hi,
            act_lo,
            act_hi,
            solid_lo,
            solid_hi,
            row_needs_fbm,
            row_reveal,
            mask_row,
        })
    }

    fn thread_count(rw: usize, rh: usize) -> usize {
        let pixels = rw.saturating_mul(rh);
        let most = (pixels / PIXELS_PER_THREAD).min(rh / RASTER_STRIP);
        if most < 2 {
            return 1;
        }
        most.min(MOST_THREADS).min(std::thread::available_parallelism().map_or(1, usize::from))
    }

    pub fn render(
        &mut self,
        frame: &ChatNeuralFrame,
        components: [f32; 4],
        srgb: [f32; 4],
        size: Size,
        scale: f64,
        mask: Option<&ChatNeuralMask>,
    ) -> NeuralRasterOutput {
        let mut bytes = Vec::new();
        let (dims, rect, uses_srgb) = self.render_into(frame, components, srgb, size, scale, mask, &mut bytes);
        let pixels = dims.and_then(|(w, h)| NeuralPixels::new(bytes, w, h));
        NeuralRasterOutput { pixels, rect, uses_srgb }
    }

    #[allow(clippy::approx_constant)]
    pub fn render_into(
        &mut self,
        frame: &ChatNeuralFrame,
        components: [f32; 4],
        srgb: [f32; 4],
        size: Size,
        scale: f64,
        mask: Option<&ChatNeuralMask>,
        out: &mut Vec<u8>,
    ) -> (Option<(usize, usize)>, Rect, bool) {
        let Some(width) = canvas_dim(size.width, scale) else {
            out.clear();
            return (None, Rect::ZERO, false);
        };
        let Some(height) = canvas_dim(size.height, scale) else {
            out.clear();
            return (None, Rect::ZERO, false);
        };
        let full = PixelBox { min_x: 0, min_y: 0, max_x: width as i64, max_y: height as i64 };
        let s = scale as f32;
        let px = 1.0 / s;
        let morphing = frame.disk[3] != 0.0 || frame.flare[3] > 0.0;
        let area = Self::region(frame, full, s, px, morphing);
        if area.is_empty() {
            out.clear();
            return (None, Rect::ZERO, false);
        }
        let rw = (area.max_x - area.min_x) as usize;
        let rh = (area.max_y - area.min_y) as usize;
        let Some(byte_count) = rw.checked_mul(rh).and_then(|n| n.checked_mul(4)) else {
            out.clear();
            return (None, Rect::ZERO, false);
        };

        let luminance = srgb[0] * 0.2126 + srgb[1] * 0.7152 + srgb[2] * 0.0722;
        let spectral = frame.flare[3] > 0.0 && luminance > 0.5;
        let color = if spectral { srgb } else { components };
        let grid = Grid { area, scale: s, px };

        let core = frame.core;
        let core_target = Self::core_box(frame, s).map(|b| b.intersection(area)).filter(|b| !b.is_empty());
        let core_inverse = if core_target.is_some() { 1.0 / (core[2] * core[2]) } else { 0.0 };
        if let Some(ct) = core_target {
            let cw = (ct.max_x - ct.min_x) as usize;
            if self.core_cols.len() < cw {
                self.core_cols.resize(cw, 0.0);
            }
            let min_x = ct.min_x as usize;
            for (i, slot) in self.core_cols[..cw].iter_mut().enumerate() {
                let dx = grid.place(min_x + i) - core[0];
                *slot = (-dx * dx * core_inverse).exp();
            }
        }

        self.particles.clear();
        for &item in &frame.particles {
            if !(item[3] != 0.0 && item[2] > 0.0) {
                continue;
            }
            let radius = Self::particle_radius(item, px);
            let target = grid.box_for(item[0], item[1], radius, radius);
            if target.is_empty() {
                continue;
            }
            let low = item[2] - px * 0.6;
            let high = item[2] + px * 0.6;
            self.particles.push(ActiveParticle {
                x: item[0],
                y: item[1],
                w: item[3],
                low,
                high,
                low_sq: if low > 0.0 { low * low } else { -1.0 },
                high_sq: if high > 0.0 { high * high } else { 0.0 },
                inverse: 1.0 / (item[2] * item[2] * 2.5),
                limit: radius * radius,
                min_x: target.min_x as usize,
                max_x: target.max_x as usize,
                min_y: target.min_y as usize,
                max_y: target.max_y as usize,
            });
        }

        self.segments.clear();
        for (&segment, &info) in frame.segments.iter().zip(frame.segment_info.iter()) {
            if info[0] == 0.0 {
                continue;
            }
            let radius = Self::segment_radius(info, px);
            let ax = segment[2] - segment[0];
            let ay = segment[3] - segment[1];
            let target = grid.box_for(
                (segment[0] + segment[2]) / 2.0,
                (segment[1] + segment[3]) / 2.0,
                ax.abs() / 2.0 + radius,
                ay.abs() / 2.0 + radius,
            );
            if target.is_empty() {
                continue;
            }
            let seg_len_sq = ax * ax + ay * ay;
            let low = info[1] - px * 0.6;
            let high = info[1] + px * 0.6;
            self.segments.push(ActiveSegment {
                sx: segment[0],
                sy: segment[1],
                ax,
                ay,
                seg_len: seg_len_sq.sqrt(),
                length_inverse: 1.0 / swift_max_f32(seg_len_sq, 1e-5),
                info_x: info[0],
                low,
                high,
                low_sq: if low > 0.0 { low * low } else { -1.0 },
                high_sq: if high > 0.0 { high * high } else { 0.0 },
                inverse: 1.0 / (info[2] * info[2]),
                limit: radius * radius,
                radius,
                hue: if spectral && info[3] > 0.0 { Some(Self::hue(info[3] * 6.283)) } else { None },
                min_x: target.min_x as usize,
                max_x: target.max_x as usize,
                min_y: target.min_y as usize,
                max_y: target.max_y as usize,
            });
        }

        self.rings.clear();
        for (&ring, &info) in frame.rings.iter().zip(frame.ring_info.iter()) {
            if ring[3] == 0.0 {
                continue;
            }
            let width_r = Self::ring_width(ring, info, px);
            let (inner_r, outer_r) = Self::ring_outer(ring, info, px);
            let target = grid.box_for(ring[0], ring[1], outer_r, outer_r);
            if target.is_empty() {
                continue;
            }
            self.rings.push(Wave::new(ring, info, width_r, inner_r, outer_r, target));
        }

        self.glints.clear();
        for (&item, &info) in frame.glints.iter().zip(frame.glint_info.iter()) {
            if item[3] == 0.0 {
                continue;
            }
            let radius = Self::glint_radius(item, px);
            let target = grid.box_for(item[0], item[1], radius, radius);
            if target.is_empty() {
                continue;
            }
            let r = swift_max_f32(item[2], px * 0.4);
            let hot = 1.0 / (r * r * 0.32);
            let glow = 1.0 / (r * r * 7.0);
            let rays_end = r * 1.31 + px * 0.51;
            let rays_end_sq = rays_end * rays_end;
            let hot_end = 20.0 / (hot - glow);
            self.glints.push(ActiveGlint {
                x: item[0],
                y: item[1],
                w: item[3],
                r,
                turn: info[0],
                hot,
                glow,
                limit: radius * radius,
                rays_end_sq,
                hot_end,
                inner_sq: swift_max_f32(rays_end_sq, hot_end),
                hue: if spectral { Some(Self::hue(info[1])) } else { None },
                min_x: target.min_x as usize,
                max_x: target.max_x as usize,
                min_y: target.min_y as usize,
                max_y: target.max_y as usize,
            });
        }

        self.sprites.clear();
        let px_aa = px * 0.6;
        for pair in frame.sprites.chunks_exact(2) {
            let item = pair[0];
            let pose = pair[1];
            let target = Self::sprite_box(item, pose, px, s).intersection(area);
            if target.is_empty() {
                continue;
            }
            let determinant = pose[0] * pose[0] + pose[1] * pose[1];
            if !(determinant > 0.0) {
                continue;
            }
            let extent_x = item[2] * pose[2];
            let extent_y = item[2];
            let min_extent = swift_min_f32(extent_x, extent_y);
            let line_low = extent_y - px_aa - 1e-4;
            let line_high = extent_y + px_aa + 1e-4;
            let ell_low = if min_extent > 0.0 { 1.0 - px_aa / min_extent - 1e-4 } else { -1.0 };
            let ell_high = if min_extent > 0.0 { 1.0 + px_aa / min_extent + 1e-4 } else { f32::MAX };
            self.sprites.push(ActiveSprite {
                x: item[0],
                y: item[1],
                w: item[3],
                extent_x,
                extent_y,
                limit_x: extent_x + px,
                limit_y: extent_y + px,
                ux: pose[0] / determinant,
                uy: pose[1] / determinant,
                mode: pose[3],
                min_extent,
                line_low_sq: if line_low > 0.0 { line_low * line_low } else { -1.0 },
                line_high_sq: if line_high > 0.0 { line_high * line_high } else { 0.0 },
                ell_low_sq: if ell_low > 0.0 { ell_low * ell_low } else { -1.0 },
                ell_high_sq: ell_high * ell_high,
                min_x: target.min_x as usize,
                max_x: target.max_x as usize,
                min_y: target.min_y as usize,
                max_y: target.max_y as usize,
            });
        }

        out.clear();
        out.resize(byte_count, 0);

        let view_width = width as f32 / s;
        let view_height = height as f32 / s;
        let reach = [
            swift_max_f32(1.0, swift_max_f32(core[0], view_width - core[0])),
            swift_max_f32(1.0, swift_max_f32(core[1], view_height - core[1])),
        ];
        let area_min_x = area.min_x as usize;
        let area_min_y = area.min_y as usize;
        let area_max_y = area.max_y as usize;
        let farthest = if frame.bound > 0.0 { frame.bound * frame.bound } else { f32::MAX };
        let faint = 0.49
            / (1.05
                * 255.0
                * swift_max_f32(1.0, color[3].abs())
                * swift_max_f32(1.0, swift_max_f32(color[0].abs(), swift_max_f32(color[1].abs(), color[2].abs()))));
        let unit_color = color[0] >= 0.0
            && color[0] <= 1.0
            && color[1] >= 0.0
            && color[1] <= 1.0
            && color[2] >= 0.0
            && color[2] <= 1.0
            && color[3] >= 0.0
            && color[3] <= 1.0;

        let disk = frame.disk;
        let mark = frame.mark;
        let flare = frame.flare;
        let radius = swift_max_f32(disk[2], 0.001);
        let mark_scale = 1.0 / swift_max_f32(mark[2], 0.01);
        let has_flare = flare[3] > 0.0;
        let elapsed = flare[3] - 1.0;
        let has_star = flare[1] != 0.0;
        let halo_denom = radius * radius * 0.035;
        let halo_amp = flare[0].abs() * 1.8 + flare[2].abs() * 0.42;
        let halo_limit_pow =
            if has_flare && halo_amp > 0.0 { swift_max_f32(20.0, (halo_amp / swift_max_f32(faint * 1e-6, 1e-30)).ln()) } else { 0.0 };
        let has_halo = halo_limit_pow > 0.0;
        let max_halo_factor = swift_max_f32(0.0, flare[0] * 1.8) + swift_max_f32(0.0, flare[2] * 0.42);
        let min_halo_factor = swift_min_f32(0.0, flare[0] * 1.8) + swift_min_f32(0.0, flare[2] * 0.42);
        let positive_halo = min_halo_factor >= 0.0 && max_halo_factor > 0.0;
        let halo_half_faint_pow = if positive_halo { ((faint * 0.5) / max_halo_factor).ln() } else { -f32::MAX };
        let max_outline = if has_star { radius * (1.0 + swift_max_f32(0.0, flare[1]) * 0.6401) } else { radius };
        let min_outline = if has_star { radius * (1.0 + swift_min_f32(0.0, flare[1]) * 0.6401) } else { radius };
        let disk_outer = max_outline + px * 0.5;
        let solid_disk = min_outline - px * 0.5;
        let halo_cut = if has_halo { (halo_limit_pow * halo_denom).sqrt() } else { 0.0 };
        let active_outer = if has_halo { swift_max_f32(disk_outer, max_outline + halo_cut) } else { disk_outer };
        let halo_inner = swift_max_f32(0.0, min_outline - halo_cut);
        let reveal_gate = if has_flare { if mark[0] >= 1.0 { 1.0 } else { smoothstep(0.0, 0.14, mark[0]) } } else { mark[0] };
        let non_neg_color = color[0] >= 0.0 && color[1] >= 0.0 && color[2] >= 0.0 && color[3] >= 0.0;

        let ctx = RasterContext {
            grid,
            rw,
            area_min_x,
            s,
            px,
            px_aa,
            px_half: px * 0.5,
            view_width,
            view_height,
            reach,
            core,
            core_target,
            core_inverse,
            core_cols: &self.core_cols,
            particles: &self.particles,
            segments: &self.segments,
            rings: &self.rings,
            glints: &self.glints,
            sprites: &self.sprites,
            bound: frame.bound,
            farthest,
            faint,
            color,
            unit_color,
            non_neg_color,
            solid_pixel: [
                quantize_clamped(color[2] * color[3]),
                quantize_clamped(color[1] * color[3]),
                quantize_clamped(color[0] * color[3]),
                quantize_clamped(color[3]),
            ],
            morphing,
            spectral,
            disk,
            mark,
            flare,
            radius,
            mark_scale,
            center_pixel_x: disk[0] * s,
            center_pixel_y: disk[1] * s,
            has_flare,
            elapsed,
            has_star,
            halo_denom,
            phi1: elapsed * 1.7,
            phi2: -elapsed * 1.1,
            halo_limit_pow,
            has_halo,
            max_halo_factor,
            positive_halo,
            halo_half_faint_pow,
            disk_outer_sq: disk_outer * disk_outer,
            solid_disk_sq: if disk[3] == 1.0 && solid_disk > 0.0 { solid_disk * solid_disk } else { -1.0 },
            active_outer_sq: active_outer * active_outer,
            halo_inner_sq: halo_inner * halo_inner,
            reveal_gate,
            mask,
        };

        let threads = Self::thread_count(rw, rh);
        if threads <= 1 {
            render_raster_band(&ctx, &mut self.scratch, area_min_y, area_max_y, out);
        } else {
            let chunk_bytes = RASTER_STRIP * rw * 4;
            let work = std::sync::Mutex::new(out.chunks_mut(chunk_bytes).enumerate());
            let ctx_ref = &ctx;
            let work_ref = &work;
            let main_scratch = &mut self.scratch;
            if self.worker_scratches.len() < threads - 1 {
                self.worker_scratches.resize_with(threads - 1, RasterScratch::default);
            }
            let worker_scratches = &mut self.worker_scratches[..threads - 1];
            std::thread::scope(|scope| {
                for local in worker_scratches.iter_mut() {
                    let helper = move || {
                        loop {
                            let next = work_ref.lock().ok().and_then(|mut g| g.next());
                            let Some((strip_idx, strip_out)) = next else { break };
                            let y0 = area_min_y + strip_idx * RASTER_STRIP;
                            let y1 = (y0 + RASTER_STRIP).min(area_max_y);
                            render_raster_band(ctx_ref, local, y0, y1, strip_out);
                        }
                    };
                    if start(scope, helper).is_err() {
                        break;
                    }
                }
                loop {
                    let next = work_ref.lock().ok().and_then(|mut g| g.next());
                    let Some((strip_idx, strip_out)) = next else { break };
                    let y0 = area_min_y + strip_idx * RASTER_STRIP;
                    let y1 = (y0 + RASTER_STRIP).min(area_max_y);
                    render_raster_band(ctx_ref, main_scratch, y0, y1, strip_out);
                }
            });
        }

        let rect = Rect::new(area.min_x as f64 / scale, area.min_y as f64 / scale, rw as f64 / scale, rh as f64 / scale);
        (Some((rw, rh)), rect, spectral)
    }
}
