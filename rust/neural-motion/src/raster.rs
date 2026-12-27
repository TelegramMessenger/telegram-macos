use crate::threads::start;
use std::ops::Range;

use crate::cloud::ChatNeuralFrame;
use crate::math::{
    canvas_dim, ceil_i64, covered_square, floor_i64, quantize_clamped, quantize_unit, segment_row_range, smoothstep, swift_max_f32,
    swift_max_f64, swift_min_f32, swift_min_f64,
};
use crate::mosaic::{NeuralMosaic, NeuralPixels};
use crate::near::{Exact, Exponent, LANES, Near, near_pixel, near_power};
use crate::{Rect, Size};

const CUTOFF: f32 = NeuralMosaic::CUTOFF;
const FULL_LIMIT: i64 = 160 * 160;
const RASTER_STRIP: usize = 16;
const PIXELS_PER_THREAD: usize = 131_072;
const EXCITED_PARALLEL_PIXELS: usize = 100_000;
const EXCITED_PIXELS_PER_THREAD: usize = 43_200;
const MORPH_PIXELS_PER_THREAD: usize = 5_120;
const MOST_THREADS: usize = 8;
const TONE_CHUNK: usize = 64;
const NEAR_ROWS: usize = 8;
const NARROW_BOX: usize = 32;
const MOST_NEAR_WEIGHT: f32 = 100.0;
const MOST_NEAR_ITEMS: usize = 512;
const MOST_NEAR_PIXELS: i64 = 100_000;
const MOST_NEAR_STAR: f32 = 4.0;
const MOST_NEAR_ELAPSED: f32 = 8.0;
const SUM_ERROR: f32 = f32::EPSILON;
const TERM_ERROR: f32 = 5e-6;
const WAVE_ERROR: f32 = 1e-5;
const PATCH_ERROR: f32 = 1.5e-5;
const LIGHT_SLOPE: f32 = 300.0;
const PRISM_SLOPE: f32 = 650.0;
const TONE_MARGIN: f32 = 5e-4;
const TONE_RATE: f32 = 1.05 * Near::UNIT;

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

    fn inked_columns(&self, y0: i64) -> Range<i64> {
        let mut inked = self.width as i64..0;
        for y in [y0, y0.saturating_add(1)] {
            if y >= 0 && y < self.height as i64 {
                let row = &self.bytes[y as usize * self.width..][..self.width];
                if let Some(first) = row.iter().position(|&byte| byte != 0) {
                    let last = row.iter().rposition(|&byte| byte != 0).unwrap_or(first);
                    inked = inked.start.min(first as i64)..inked.end.max(last as i64 + 1);
                }
            }
        }
        inked
    }

    #[inline(always)]
    fn sample_at(&self, x: f32, y0: i64, ty: f32) -> f32 {
        let u = x - 0.5;
        if !(u >= -1.0 && u < self.width as f32) {
            return 0.0;
        }
        let x0 = floor_i64(u);
        let tx = u - x0 as f32;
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
    fn glow<E: Exponent>(&self, distance: f32, shape: f32) -> f32 {
        let power = -distance * distance * (self.far * E::UNIT);
        let is_seen = E::IS_NEAR || power > self.min_power;
        let wide = if is_seen { E::power(power) } else { 0.0 };
        let thin = if E::IS_NEAR && power < -8.0 { 0.0 } else { wide };
        let wide2 = thin * thin;
        let wide4 = wide2 * wide2;
        let wide8 = wide4 * wide4;
        let glow = self.strength * shape * (wide8 * wide4 * wide2 * 0.7 + 0.35 * wide);
        if is_seen { glow } else { 0.0 }
    }

    #[inline(always)]
    fn add_round<E: Exponent>(&self, vy2: f32, places: &[f32], light: &mut [f32]) {
        for (slot, &place) in light.iter_mut().zip(places) {
            let vx = place - self.cx;
            let sq = vx * vx + vy2;
            let glow = self.glow::<E>(sq.sqrt() - self.radius, 1.0);
            *slot += if sq >= self.inner && sq <= self.outer { glow } else { 0.0 };
        }
    }

    #[inline(always)]
    fn add_wavy<E: Exponent, const ARCS: bool>(&self, vy: f32, places: &[f32], light: &mut [f32]) {
        let vy2 = vy * vy;
        for (slot, &place) in light.iter_mut().zip(places) {
            let vx = place - self.cx;
            let sq = vx * vx + vy2;
            let length = sq.sqrt();
            let is_center = !E::IS_NEAR && sq == 0.0;
            let c1 = if is_center { 1.0 } else { vx / length };
            let s1 = if is_center { 0.0 } else { vy / length };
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
            let shape = if ARCS {
                let arcs = (s3 * self.cos[0] + c3 * self.sin[0]) * 0.6 + (s7 * self.cos[2] + c7 * self.sin[2]) * 0.4;
                let t = swift_min_f32(1.0, swift_max_f32(0.0, (arcs + 0.3) / 1.2));
                0.25 + 0.75 * (t * t * (3.0 - 2.0 * t))
            } else {
                1.0
            };
            let glow = self.glow::<E>(length - self.radius * (1.0 + wobble), shape);
            *slot += if sq >= self.inner && sq <= self.outer { glow } else { 0.0 };
        }
    }

    #[inline(always)]
    fn add<E: Exponent>(&self, vy: f32, places: &[f32], light: &mut [f32]) {
        if self.has_arcs {
            self.add_wavy::<E, true>(vy, places, light);
        } else if self.calm != 0.0 {
            self.add_wavy::<E, false>(vy, places, light);
        } else {
            self.add_round::<E>(vy * vy, places, light);
        }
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
struct RowSpan {
    y: usize,
    to_core_y2: f32,
    ey2: f32,
    lo: usize,
    hi: usize,
    edge_inner_lo: usize,
    edge_inner_hi: usize,
}

#[derive(Clone, Copy)]
struct MorphRow {
    vy: f32,
    vy2: f32,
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
    particles: Vec<ActiveParticle>,
    light: Vec<f32>,
    prism: [Vec<f32>; 3],
}

impl RasterScratch {
    fn prepare(&mut self, count: usize, spectral: bool) {
        self.light.resize(count, 0.0);
        for channel in &mut self.prism {
            channel.resize(if spectral { count } else { 0 }, 0.0);
        }
    }
}

#[derive(Clone, Copy)]
struct Margin {
    light: f32,
    halo: f32,
    prism: f32,
}

struct Light<'a> {
    particles: &'a [ActiveParticle],
    columns: Range<usize>,
    light: &'a mut [f32],
    prism: [&'a mut [f32]; 3],
}

impl Light<'_> {
    #[inline(always)]
    fn at(&self, x: usize) -> (f32, [f32; 3]) {
        let index = x - self.columns.start;
        (self.light[index], self.prism.each_ref().map(|channel| channel.get(index).copied().unwrap_or(0.0)))
    }

    #[inline(always)]
    fn local<E: Exponent>(&self, range: Range<usize>) -> Range<usize> {
        let start = range.start.clamp(self.columns.start, self.columns.end) - self.columns.start;
        let end = range.end.clamp(self.columns.start, self.columns.end) - self.columns.start;
        let count = end.saturating_sub(start);
        start..start + if E::IS_NEAR { count.next_multiple_of(LANES) } else { count }
    }

    #[inline(always)]
    fn add(&mut self, columns: Range<usize>, places: &[f32], hue: Option<[f32; 3]>, energy: impl Fn(f32) -> (bool, f32)) {
        let light = &mut self.light[columns.clone()];
        let places = &places[columns.clone()];
        if let Some(hue) = hue {
            let [red, green, blue] = &mut self.prism;
            let red = &mut red[columns.clone()];
            let green = &mut green[columns.clone()];
            let blue = &mut blue[columns];
            for ((((slot, red), green), blue), &place) in light.iter_mut().zip(red).zip(green).zip(blue).zip(places) {
                let (is_inside, energy) = energy(place);
                *slot += if is_inside { energy } else { 0.0 };
                *red += if is_inside { energy * hue[0] } else { 0.0 };
                *green += if is_inside { energy * hue[1] } else { 0.0 };
                *blue += if is_inside { energy * hue[2] } else { 0.0 };
            }
        } else {
            for (slot, &place) in light.iter_mut().zip(places) {
                let (is_inside, energy) = energy(place);
                *slot += if is_inside { energy } else { 0.0 };
            }
        }
    }
}

struct RasterContext<'a> {
    grid: Grid,
    rw: usize,
    area_min_x: usize,
    places: &'a [f32],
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
    near: bool,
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
    turns: [(f32, f32); 4],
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

impl RasterContext<'_> {
    #[inline(always)]
    fn light_row<E: Exponent>(&self, y: usize, light: &mut Light<'_>) -> Margin {
        light.light.fill(0.0);
        for channel in &mut light.prism {
            channel.fill(0.0);
        }
        let within = light.columns.clone();
        let grid = &self.grid;
        let places = &self.places[within.start - self.area_min_x..][..light.light.len()];
        let py = grid.place(y);
        let touches =
            |min_y: usize, max_y: usize, min_x: usize, max_x: usize| min_y <= y && y < max_y && min_x < within.end && within.start < max_x;
        let mut count = 1;
        let mut hues = 0;

        if let Some(ct) = self.core_target
            && touches(ct.min_y as usize, ct.max_y as usize, ct.min_x as usize, ct.max_x as usize)
        {
            let dy = py - self.core[1];
            let weight = self.core[3] * (-dy * dy * self.core_inverse).exp();
            if weight != 0.0 {
                let min_x = ct.min_x as usize;
                let columns = light.local::<Exact>(min_x..ct.max_x as usize);
                let first = within.start + columns.start - min_x;
                let values = &self.core_cols[first..first + columns.len()];
                for (slot, &value) in light.light[columns].iter_mut().zip(values) {
                    *slot += weight * value;
                }
            }
        }

        for p in light.particles {
            if !touches(p.min_y, p.max_y, p.min_x, p.max_x) {
                continue;
            }
            let dy = py - p.y;
            let dy2 = dy * dy;
            let columns = light.local::<E>(self.circle_columns::<E>(p.x, dy2, p.limit, p.min_x..p.max_x));
            count += 1;
            let rate = -p.inverse * E::UNIT;
            if dy2 >= p.high_sq {
                light.add(columns, places, None, |place| {
                    let dx = place - p.x;
                    let sq = dx * dx + dy2;
                    (!E::IS_NEAR || sq <= p.limit, p.w * (E::power(sq * rate) * 0.3))
                });
            } else {
                light.add(columns, places, None, |place| {
                    let dx = place - p.x;
                    let sq = dx * dx + dy2;
                    let cover = covered_square(sq, p.low, p.high, p.low_sq, p.high_sq);
                    (!E::IS_NEAR || sq <= p.limit, p.w * (cover + E::power(sq * rate) * 0.3))
                });
            }
        }

        for seg in self.segments {
            if !touches(seg.min_y, seg.max_y, seg.min_x, seg.max_x) {
                continue;
            }
            let dy = py - seg.sy;
            let range = segment_row_range(dy, seg.ax, seg.ay, seg.seg_len, seg.radius, seg.limit, seg.sx, self.s, seg.min_x, seg.max_x);
            let columns = light.local::<E>(range);
            count += 1;
            hues += usize::from(seg.hue.is_some());
            let py_ay = dy * seg.ay;
            let rate = -seg.inverse * E::UNIT;
            light.add(columns, places, seg.hue, |place| {
                let pxv = place - seg.sx;
                let t = swift_min_f32(1.0, swift_max_f32(0.0, (pxv * seg.ax + py_ay) * seg.length_inverse));
                let dx = pxv - seg.ax * t;
                let dy = dy - seg.ay * t;
                let sq = dx * dx + dy * dy;
                let cover = covered_square(sq, seg.low, seg.high, seg.low_sq, seg.high_sq);
                (sq <= seg.limit, seg.info_x * (cover * 1.6 + E::power(sq * rate) * 0.55))
            });
        }

        for wave in self.rings {
            if !touches(wave.min_y, wave.max_y, wave.min_x, wave.max_x) {
                continue;
            }
            let vy = py - wave.cy;
            count += 1;
            let (left, right) = NeuralRaster::annulus_segments(wave.cx, vy * vy, wave.inner, wave.outer, grid, wave.min_x, wave.max_x);
            let is_narrow = E::IS_NEAR && right.start < left.end + LANES;
            for range in if is_narrow { [left.start..right.end, 0..0] } else { [left, right] } {
                let columns = light.local::<E>(range);
                wave.add::<E>(vy, &places[columns.clone()], &mut light.light[columns]);
            }
        }

        for gl in self.glints {
            if !touches(gl.min_y, gl.max_y, gl.min_x, gl.max_x) {
                continue;
            }
            let dy = py - gl.y;
            let dy2 = dy * dy;
            let columns = light.local::<E>(self.circle_columns::<E>(gl.x, dy2, gl.limit, gl.min_x..gl.max_x));
            count += 1;
            hues += usize::from(gl.hue.is_some());
            let rate = -gl.glow * E::UNIT;
            if dy2 >= gl.inner_sq {
                light.add(columns, places, gl.hue, |place| {
                    let dx = place - gl.x;
                    let square = dx * dx + dy2;
                    (!E::IS_NEAR || square <= gl.limit, gl.w * (E::power(square * rate) * 0.45))
                });
            } else {
                light.add(columns, places, gl.hue, |place| {
                    let dx = place - gl.x;
                    let square = dx * dx + dy2;
                    (!E::IS_NEAR || square <= gl.limit, NeuralRaster::glint_energy::<E>(gl, dx, dy, square, self.px))
                });
            }
        }

        let sum = count as f32 * SUM_ERROR;
        let own = if self.rings.is_empty() { TERM_ERROR } else { WAVE_ERROR };
        Margin {
            light: (own + sum) * LIGHT_SLOPE,
            halo: (self.max_halo_factor * (TERM_ERROR + sum) + self.flare[2] * PATCH_ERROR) * LIGHT_SLOPE,
            prism: if self.spectral { (hues as f32 * SUM_ERROR + TERM_ERROR + self.flare[2] * PATCH_ERROR) * PRISM_SLOPE } else { 0.0 },
        }
    }

    #[inline(always)]
    fn circle_columns<E: Exponent>(&self, center_x: f32, dy2: f32, limit: f32, columns: Range<usize>) -> Range<usize> {
        if E::IS_NEAR && columns.len() <= NARROW_BOX {
            return columns;
        }
        NeuralRaster::trimmed_circle_range(center_x, dy2, limit, &self.grid, columns.start, columns.end)
    }

    #[inline(always)]
    fn exact_light(&self, particles: &[ActiveParticle], y: usize, x: usize) -> (f32, [f32; 3]) {
        let mut light = [0.0];
        let mut prism = [[0.0]; 3];
        let prism = prism.each_mut().map(|channel| if self.spectral { channel.as_mut_slice() } else { &mut [] });
        let mut light = Light { particles, columns: x..x + 1, light: &mut light, prism };
        self.light_row::<Exact>(y, &mut light);
        light.at(x)
    }
}

impl RasterContext<'_> {
    fn draw_lit(&self, row: &RowSpan, range: Range<usize>, light: &Light<'_>, margin: Margin, out: &mut [[u8; 4]]) {
        if !self.near {
            for (x, dst) in range.zip(out) {
                let (lit, prism) = light.at(x);
                if let Some(pixel) = self.lit_pixel(row, x, lit, prism) {
                    *dst = pixel;
                }
            }
            return;
        }
        let mut start = range.start;
        for part in out.chunks_mut(TONE_CHUNK) {
            let end = start + part.len();
            let edge = start < row.edge_inner_lo || end > row.edge_inner_hi || self.bound > 0.0;
            let lights = &light.light[start - light.columns.start..end - light.columns.start];
            if lights.iter().fold(true, |is_dark, &lit| is_dark & (lit <= self.faint * 0.99)) {
                start = end;
                continue;
            }
            let mut doubts = [0u32; TONE_CHUNK];
            let is_doubtful = match (self.spectral, edge) {
                (false, false) => self.near_lit::<false, false>(row, start, light, margin, part, &mut doubts),
                (false, true) => self.near_lit::<false, true>(row, start, light, margin, part, &mut doubts),
                (true, _) => self.near_lit::<true, true>(row, start, light, margin, part, &mut doubts),
            };
            if is_doubtful {
                for ((x, dst), &doubt) in (start..end).zip(part).zip(&doubts) {
                    if doubt != 0 {
                        let (lit, prism) = self.exact_light(light.particles, row.y, x);
                        *dst = self.lit_pixel(row, x, lit, prism).unwrap_or([0; 4]);
                    }
                }
            }
            start = end;
        }
    }

    #[inline(always)]
    fn near_lit<const SPECTRAL: bool, const EDGE: bool>(
        &self,
        row: &RowSpan,
        start: usize,
        light: &Light<'_>,
        margin: Margin,
        out: &mut [[u8; 4]],
        doubts: &mut [u32; TONE_CHUNK],
    ) -> bool {
        let count = out.len().next_multiple_of(LANES).min(TONE_CHUNK);
        let mut pixels = [0; TONE_CHUNK];
        let places = &self.places[start - self.area_min_x..][..count];
        let local = start - light.columns.start;
        let lights = &light.light[local..][..count];
        let [r, g, b] = light.prism.each_ref().map(|channel| if SPECTRAL { &channel[local..][..count] } else { &[] });
        let [cx, cy, cz, cw] = self.color;
        let mut any = 0;
        for i in 0..count {
            let lit = lights[i];
            let keep = near_power(-lit * TONE_RATE);
            let mut alpha = 1.0 - keep;
            let mut inside = true;
            if EDGE {
                let to_core_x = places[i] - self.core[0];
                let ex = to_core_x / self.reach[0];
                let spread = ex * ex + row.ey2;
                let fade = 1.0 - smoothstep(0.78, 1.0, spread.sqrt());
                alpha *= if spread > 0.6084 { fade } else { 1.0 };
                inside = (to_core_x * to_core_x + row.to_core_y2 <= self.farthest) & (spread < 1.0);
            }
            alpha *= cw;
            let mut gap = margin.light * lit * keep + TONE_MARGIN;
            let (mut red, mut green, mut blue) = (cx, cy, cz);
            if SPECTRAL {
                NeuralRaster::mix_prism(&mut red, &mut green, &mut blue, r[i], g[i], b[i], 1.0);
                gap += margin.prism * alpha + TONE_MARGIN;
            }
            let (pixel, doubt) = near_pixel(red * alpha, green * alpha, blue * alpha, alpha, gap);
            pixels[i] = if inside { pixel } else { 0 };
            doubts[i] = if inside { doubt } else { 0 };
            any |= doubts[i];
        }
        for (dst, pixel) in out.iter_mut().zip(pixels) {
            *dst = pixel.to_le_bytes();
        }
        any != 0
    }

    #[inline(always)]
    fn lit_pixel(&self, row: &RowSpan, x: usize, lit: f32, prism: [f32; 3]) -> Option<[u8; 4]> {
        let [mut red, mut green, mut blue, opacity] = self.color;
        if (!self.morphing || self.non_neg_color) && !(lit > self.faint) {
            return None;
        }
        let to_core_x = self.grid.place(x) - self.core[0];
        if self.bound > 0.0 && to_core_x * to_core_x + row.to_core_y2 > self.farthest {
            return None;
        }
        let mut fade = 1.0;
        if x < row.edge_inner_lo || x >= row.edge_inner_hi {
            let ex = to_core_x / self.reach[0];
            let spread = ex * ex + row.ey2;
            if if self.morphing { !(spread <= 0.6084) } else { spread > 0.6084 } {
                if !self.morphing && spread >= 1.0 {
                    return None;
                }
                fade = 1.0 - smoothstep(0.78, 1.0, spread.sqrt());
            }
        }
        let alpha = (1.0 - (-lit * 1.05).exp()) * fade * opacity;
        if !self.morphing {
            return Some(if self.unit_color {
                [quantize_unit(blue * alpha), quantize_unit(green * alpha), quantize_unit(red * alpha), quantize_unit(alpha)]
            } else {
                NeuralRaster::put(red, green, blue, alpha)
            });
        }
        if self.non_neg_color && !(alpha > 0.0) {
            return None;
        }
        NeuralRaster::apply_prism(&mut red, &mut green, &mut blue, prism[0], prism[1], prism[2], 1.0);
        Some(NeuralRaster::put(red, green, blue, alpha))
    }

    #[inline(always)]
    fn is_mask_seen(&self, row: &MorphRow) -> bool {
        self.mask.is_some() && row.mask_row.valid && (row.row_needs_fbm || row.row_reveal != 0.0)
    }

    #[inline(always)]
    fn cut(&self, row: &MorphRow, x: usize) -> f32 {
        let Some(mask) = self.mask.filter(|_| self.is_mask_seen(row)) else {
            return 1.0;
        };
        let ink = mask.sample_at(
            self.center_pixel_x + ((x as f32 + 0.5) - self.center_pixel_x) * self.mark_scale,
            row.mask_row.y0,
            row.mask_row.ty,
        );
        if ink == 0.0 {
            return 1.0;
        }
        let reveal = if row.row_needs_fbm {
            let vx = self.grid.place(x) - self.disk[0];
            let grain = NeuralRaster::fbm(vx / self.radius * 6.0, row.vy / self.radius * 6.0 + self.elapsed * 0.12);
            let front = self.mark[0] * 1.6 - 0.8 + row.vy / self.radius + (grain - 0.5) * 0.36;
            smoothstep(-0.22, 0.22, front) * self.reveal_gate
        } else {
            row.row_reveal
        };
        1.0 - ink * reveal
    }

    fn draw_rim(&self, span: &RowSpan, row: &MorphRow, range: Range<usize>, light: &Light<'_>, margin: Margin, out: &mut [[u8; 4]]) {
        if !self.near {
            for (x, dst) in range.zip(out) {
                let (lit, prism) = light.at(x);
                if let Some(pixel) = self.rim_pixel(span, row, x, lit, prism) {
                    *dst = pixel;
                }
            }
            return;
        }
        let mut start = range.start;
        for part in out.chunks_mut(TONE_CHUNK) {
            let end = start + part.len();
            let lights = &light.light[start - light.columns.start..end - light.columns.start];
            if !self.has_halo && lights.iter().all(|&lit| lit == 0.0) {
                for (x, dst) in (start..end).zip(part) {
                    *dst = self.rim_pixel(span, row, x, 0.0, [0.0; 3]).unwrap_or([0; 4]);
                }
                start = end;
                continue;
            }
            let mut doubts = [0u32; TONE_CHUNK];
            let edge = start < span.edge_inner_lo || end > span.edge_inner_hi || self.bound > 0.0;
            let is_doubtful = match (self.spectral, edge, self.has_star) {
                (false, false, false) => self.near_rim::<false, false, false>(span, row, start, light, margin, part, &mut doubts),
                (false, true, false) => self.near_rim::<false, true, false>(span, row, start, light, margin, part, &mut doubts),
                (true, false, false) => self.near_rim::<true, false, false>(span, row, start, light, margin, part, &mut doubts),
                (true, true, false) => self.near_rim::<true, true, false>(span, row, start, light, margin, part, &mut doubts),
                (false, _, true) => self.near_rim::<false, true, true>(span, row, start, light, margin, part, &mut doubts),
                (true, _, true) => self.near_rim::<true, true, true>(span, row, start, light, margin, part, &mut doubts),
            };
            if is_doubtful {
                for ((x, dst), &doubt) in (start..end).zip(part).zip(&doubts) {
                    if doubt != 0 {
                        let (lit, prism) = self.exact_light(light.particles, span.y, x);
                        *dst = self.rim_pixel(span, row, x, lit, prism).unwrap_or([0; 4]);
                    }
                }
            }
            start = end;
        }
    }

    #[inline(always)]
    fn outline(&self, angle: f32) -> f32 {
        self.radius * (1.0 + NeuralRaster::star(angle) * self.flare[1])
    }

    #[inline(always)]
    fn near_rim<const SPECTRAL: bool, const EDGE: bool, const STAR: bool>(
        &self,
        span: &RowSpan,
        row: &MorphRow,
        start: usize,
        light: &Light<'_>,
        margin: Margin,
        out: &mut [[u8; 4]],
        doubts: &mut [u32; TONE_CHUNK],
    ) -> bool {
        let count = out.len().next_multiple_of(LANES).min(TONE_CHUNK);
        let local = start - light.columns.start;
        let places = &self.places[start - self.area_min_x..][..count];
        let lights = &light.light[local..][..count];
        let [r, g, b] = light.prism.each_ref().map(|channel| if SPECTRAL { &channel[local..][..count] } else { &[] });
        let mut prism = [[0.0_f32; TONE_CHUNK]; 3];
        let mut pixels = [0; TONE_CHUNK];
        let mut alphas = [0.0_f32; TONE_CHUNK];
        let mut fills = [0.0_f32; TONE_CHUNK];
        let mut cuts = [1.0_f32; TONE_CHUNK];
        let mut gaps = [0.0_f32; TONE_CHUNK];
        let [(sin5, cos5), (sin9, cos9), (sin_green, cos_green), (sin_blue, cos_blue)] = self.turns;
        let mut outlines = [self.radius; TONE_CHUNK];
        if STAR {
            for (outline, &place) in outlines.iter_mut().zip(&places[..out.len()]) {
                let vx = place - self.disk[0];
                let dist_sq = vx * vx + row.vy2;
                if dist_sq <= self.disk_outer_sq || self.has_halo && dist_sq >= self.halo_inner_sq && dist_sq <= self.active_outer_sq {
                    *outline = self.outline(row.vy.atan2(vx));
                }
            }
        }
        let mut filled = 0;
        for i in 0..count {
            let vx = places[i] - self.disk[0];
            let dist_sq = vx * vx + row.vy2;
            let around = dist_sq.sqrt();
            let mut edge = 1.0;
            if EDGE {
                let to_core_x = places[i] - self.core[0];
                let ex = to_core_x / self.reach[0];
                let spread = ex * ex + span.ey2;
                let fade = 1.0 - smoothstep(0.78, 1.0, spread.sqrt());
                edge = if spread <= 0.6084 { 1.0 } else { fade };
                edge = if (to_core_x * to_core_x + span.to_core_y2 <= self.farthest) & (spread < 1.0) { edge } else { 0.0 };
            }
            let outline = if STAR { outlines[i] } else { self.radius };
            let low = outline - self.px_half;
            let high = outline + self.px_half;
            let rim = around - outline;
            let power = -rim * rim / self.halo_denom;
            let in_halo =
                self.has_halo & (dist_sq >= self.halo_inner_sq) & (dist_sq <= self.active_outer_sq) & (power > -self.halo_limit_pow);
            let halo = if in_halo { near_power(power * Near::UNIT) } else { 0.0 };
            let c1 = if dist_sq == 0.0 { 1.0 } else { vx / around };
            let s1 = if dist_sq == 0.0 { 0.0 } else { row.vy / around };
            let c2 = c1 * c1 - s1 * s1;
            let s2 = 2.0 * c1 * s1;
            let c4 = c2 * c2 - s2 * s2;
            let s4 = 2.0 * c2 * s2;
            let c5 = c4 * c1 - s4 * s1;
            let s5 = c4 * s1 + s4 * c1;
            let c9 = c5 * c4 - s5 * s4;
            let s9 = c5 * s4 + s5 * c4;
            let wave = 0.5 + 0.5 * (s5 * cos5 + c5 * sin5) * (s9 * cos9 + c9 * sin9);
            let patches = wave * wave * wave;
            let total = lights[i] + halo * (self.flare[0] * 1.8 + self.flare[2] * (0.08 + patches * 0.34));
            if SPECTRAL {
                let tint = halo * patches * self.flare[2] * 0.3;
                prism[0][i] = r[i] + tint * (0.5 + 0.5 * c2);
                prism[1][i] = g[i] + tint * (0.5 + 0.5 * (c2 * cos_green - s2 * sin_green));
                prism[2][i] = b[i] + tint * (0.5 + 0.5 * (c2 * cos_blue - s2 * sin_blue));
            }
            let keep = near_power(-total * TONE_RATE);
            alphas[i] = (1.0 - keep) * edge;
            gaps[i] = (margin.light * lights[i] + margin.halo * halo) * keep;
            let fill = if around <= low { 1.0 } else { 1.0 - smoothstep(low, high, around) };
            let fill = if around >= high { 0.0 } else { fill };
            fills[i] = if dist_sq <= self.disk_outer_sq { fill * self.disk[3] * edge } else { 0.0 };
            filled |= u32::from(fills[i] > 0.0);
        }
        if filled != 0 && self.is_mask_seen(row) {
            for i in 0..out.len() {
                if fills[i] > 0.0 {
                    cuts[i] = self.cut(row, start + i);
                }
            }
        }
        let [cx, cy, cz, cw] = self.color;
        let mut any = 0;
        for i in 0..count {
            let alpha = (alphas[i] * (1.0 - fills[i]) + fills[i] * cuts[i]) * cw;
            let mut gap = gaps[i] + TONE_MARGIN;
            let (mut red, mut green, mut blue) = (cx, cy, cz);
            if SPECTRAL {
                NeuralRaster::mix_prism(&mut red, &mut green, &mut blue, prism[0][i], prism[1][i], prism[2][i], 1.0 - fills[i]);
                gap += margin.prism * alpha + TONE_MARGIN;
            }
            let (pixel, doubt) = near_pixel(red * alpha, green * alpha, blue * alpha, alpha, gap);
            pixels[i] = pixel;
            doubts[i] = doubt;
            any |= doubt;
        }
        for (dst, pixel) in out.iter_mut().zip(pixels) {
            *dst = pixel.to_le_bytes();
        }
        any != 0
    }

    #[inline(always)]
    fn rim_pixel(&self, span: &RowSpan, row: &MorphRow, x: usize, lit: f32, prism: [f32; 3]) -> Option<[u8; 4]> {
        let place = self.grid.place(x);
        let vx = place - self.disk[0];
        let dist_sq = vx * vx + row.vy2;
        let in_disk = dist_sq <= self.disk_outer_sq;
        let in_halo = self.has_halo && dist_sq >= self.halo_inner_sq && dist_sq <= self.active_outer_sq;
        if !in_disk && !in_halo && lit <= self.faint && self.non_neg_color {
            return None;
        }
        let to_core_x = place - self.core[0];
        if self.bound > 0.0 && to_core_x * to_core_x + span.to_core_y2 > self.farthest {
            return None;
        }
        let e = if x >= span.edge_inner_lo && x < span.edge_inner_hi {
            1.0
        } else {
            let ex = to_core_x / self.reach[0];
            let spread = ex * ex + span.ey2;
            if spread >= 1.0 {
                return None;
            }
            if spread <= 0.6084 { 1.0 } else { 1.0 - smoothstep(0.78, 1.0, spread.sqrt()) }
        };
        let [mut red, mut green, mut blue, opacity] = self.color;
        let mut total = lit;
        let [mut pr, mut pg, mut pb] = prism;
        let mut fill = 0.0_f32;
        if in_disk || in_halo {
            let around = dist_sq.sqrt();
            let (angle, outline) = if self.has_star {
                let a = row.vy.atan2(vx);
                (a, self.outline(a))
            } else {
                (0.0, self.radius)
            };
            if in_disk && self.disk[3] != 0.0 {
                fill = NeuralRaster::covered(around, outline - self.px_half, outline + self.px_half) * self.disk[3];
            }
            if in_halo {
                let rim = around - outline;
                let rim_pow = -rim * rim / self.halo_denom;
                let is_plain = fill == 0.0 && self.non_neg_color;
                if is_plain && self.positive_halo && lit <= self.faint * 0.5 && rim_pow <= self.halo_half_faint_pow {
                    return None;
                }
                if rim_pow > -self.halo_limit_pow {
                    let halo = rim_pow.exp();
                    if is_plain && self.positive_halo && lit + halo * self.max_halo_factor <= self.faint {
                        return None;
                    }
                    if self.flare[2] == 0.0 {
                        total += halo * (self.flare[0] * 1.8);
                    } else {
                        let ang = if self.has_star { angle } else { row.vy.atan2(vx) };
                        let wave = 0.5 + 0.5 * (ang * 5.0 + self.phi1).sin() * (ang * 9.0 + self.phi2).sin();
                        let patches = wave * wave * wave;
                        total += halo * (self.flare[0] * 1.8 + self.flare[2] * (0.08 + patches * 0.34));
                        if self.spectral {
                            let tint = halo * patches * self.flare[2] * 0.3;
                            if tint != 0.0 {
                                let a2 = ang * 2.0;
                                pr += tint * (0.5 + 0.5 * a2.cos());
                                pg += tint * (0.5 + 0.5 * (a2 + 2.094).cos());
                                pb += tint * (0.5 + 0.5 * (a2 + 4.189).cos());
                            }
                        }
                    }
                } else if is_plain && lit <= self.faint {
                    return None;
                }
            }
        }
        let mut alpha = if total != 0.0 { 1.0 - (-total * 1.05).exp() } else { 0.0 } * e;
        fill *= e;
        if fill > 0.0 {
            alpha = alpha * (1.0 - fill) + fill * self.cut(row, x);
        }
        let out_alpha = alpha * opacity;
        if out_alpha <= 0.0 && self.non_neg_color {
            return None;
        }
        if self.spectral {
            NeuralRaster::apply_prism(&mut red, &mut green, &mut blue, pr, pg, pb, 1.0 - fill);
        }
        Some(NeuralRaster::put(red, green, blue, out_alpha))
    }

    #[inline(always)]
    fn first_column(columns: Range<usize>, is_reached: impl Fn(usize) -> bool) -> usize {
        let Range { mut start, mut end } = columns;
        while start < end {
            let middle = start + (end - start) / 2;
            if is_reached(middle) {
                end = middle;
            } else {
                start = middle + 1;
            }
        }
        start
    }

    fn draw_solid(&self, row: &MorphRow, out: &mut [[u8; 4]]) {
        let Some(mask) = self.mask.filter(|_| self.is_mask_seen(row)) else {
            out.fill(self.solid_pixel);
            return;
        };
        let [red, green, blue, opacity] = self.color;
        let ink_at = |x: usize| {
            mask.sample_at(
                self.center_pixel_x + ((x as f32 + 0.5) - self.center_pixel_x) * self.mark_scale,
                row.mask_row.y0,
                row.mask_row.ty,
            )
        };
        let inked = mask.inked_columns(row.mask_row.y0);
        let column_at = |x: usize| floor_i64(self.center_pixel_x + ((x as f32 + 0.5) - self.center_pixel_x) * self.mark_scale - 0.5);
        let first = Self::first_column(row.solid_lo..row.solid_hi, |x| column_at(x).saturating_add(1) >= inked.start);
        let last = Self::first_column(first..row.solid_hi, |x| column_at(x) >= inked.end);
        let vy_term = row.vy / self.radius;
        let vy_fbm = [vy_term * 6.0 + self.elapsed * 0.12; 4];
        for (start, part) in (row.solid_lo..row.solid_hi).step_by(4).zip(out.chunks_mut(4)) {
            if start + part.len() <= first || start >= last {
                part.fill(self.solid_pixel);
                continue;
            }
            if part.len() < 4 {
                for (x, dst) in (start..row.solid_hi).zip(part) {
                    let alpha = self.cut(row, x) * opacity;
                    if !self.non_neg_color || alpha > 0.0 {
                        *dst = NeuralRaster::put(red, green, blue, alpha);
                    }
                }
                break;
            }
            let inks = [ink_at(start), ink_at(start + 1), ink_at(start + 2), ink_at(start + 3)];
            if inks == [0.0; 4] {
                part.fill(self.solid_pixel);
                continue;
            }
            let reveals = if row.row_needs_fbm {
                let vx_fbm = std::array::from_fn(|k| (((start + k) as f32 + 0.5) * self.px - self.disk[0]) / self.radius * 6.0);
                let grain = NeuralRaster::fbm4(vx_fbm, vy_fbm);
                let front = std::array::from_fn(|k| self.mark[0] * 1.6 - 0.8 + vy_term + (grain[k] - 0.5) * 0.36);
                NeuralRaster::smoothstep4(-0.22, 0.22, front).map(|reveal| reveal * self.reveal_gate)
            } else {
                [row.row_reveal; 4]
            };
            for ((dst, ink), reveal) in part.iter_mut().zip(inks).zip(reveals) {
                if ink == 0.0 {
                    *dst = self.solid_pixel;
                } else {
                    let alpha = (1.0 - ink * reveal) * opacity;
                    if !self.non_neg_color || alpha > 0.0 {
                        *dst = NeuralRaster::put(red, green, blue, alpha);
                    }
                }
            }
        }
    }

    fn draw_row(&self, y: usize, scratch: &mut RasterScratch, out: &mut [[u8; 4]]) {
        let Some(span) = self.plan_row(y) else {
            return;
        };
        let morph = if self.morphing { Some(self.plan_morph_row(&span)) } else { None };
        let (act_lo, act_hi, solid_lo, solid_hi) =
            morph.map_or((span.hi, span.hi, span.hi, span.hi), |row| (row.act_lo, row.act_hi, row.solid_lo, row.solid_hi));
        for (lo, hi) in [(span.lo, solid_lo), (solid_hi, span.hi)] {
            if lo >= hi {
                continue;
            }
            let count = hi - lo + if self.near { LANES } else { 0 };
            let prism = scratch.prism.each_mut().map(|channel| if self.spectral { &mut channel[..count] } else { &mut [] });
            let mut light = Light { particles: &scratch.particles, columns: lo..hi, light: &mut scratch.light[..count], prism };
            let margin = if self.near { self.light_row::<Near>(y, &mut light) } else { self.light_row::<Exact>(y, &mut light) };
            let mut draw = |range: Range<usize>, is_rim: bool| {
                if range.is_empty() {
                    return;
                }
                let part = &mut out[range.start - self.area_min_x..range.end - self.area_min_x];
                match morph.filter(|_| is_rim) {
                    Some(row) => self.draw_rim(&span, &row, range, &light, margin, part),
                    None => self.draw_lit(&span, range, &light, margin, part),
                }
            };
            draw(lo..hi.min(act_lo), false);
            draw(lo.max(act_lo)..hi.min(act_hi), true);
            draw(lo.max(act_hi)..hi, false);
        }
        if let Some(row) = morph
            && solid_lo < solid_hi
        {
            self.draw_solid(&row, &mut out[solid_lo - self.area_min_x..solid_hi - self.area_min_x]);
        }
    }

    fn plan_row(&self, y: usize) -> Option<RowSpan> {
        let to_core_y = self.grid.place(y) - self.core[1];
        let to_core_y2 = to_core_y * to_core_y;
        if !(to_core_y2 <= self.farthest) {
            return None;
        }
        let ey = to_core_y / self.reach[1];
        let ey2 = ey * ey;
        if !(ey2 < 1.0) {
            return None;
        }
        let (lo, hi, edge_inner_lo, edge_inner_hi) =
            NeuralRaster::row_active_bounds(self.core[0], to_core_y2, ey2, self.bound, self.farthest, self.reach[0], &self.grid);
        if lo >= hi {
            return None;
        }
        Some(RowSpan { y, to_core_y2, ey2, lo, hi, edge_inner_lo, edge_inner_hi })
    }

    fn plan_morph_row(&self, span: &RowSpan) -> MorphRow {
        let vy = self.grid.place(span.y) - self.disk[1];
        let vy2 = vy * vy;
        let my = self.center_pixel_y + ((span.y as f32 + 0.5) - self.center_pixel_y) * self.mark_scale;
        let mask_row = self.mask.map_or(MaskRow { y0: 0, ty: 0.0, valid: false }, |m| m.sample_row(my));
        let (row_needs_fbm, row_reveal) = if self.mask.is_none() || !mask_row.valid {
            (false, 0.0)
        } else if !self.has_flare {
            (false, self.mark[0])
        } else if self.mark[0] >= 1.0 {
            (false, 1.0)
        } else if self.reveal_gate == 0.0 {
            (false, 0.0)
        } else {
            let base_front = self.mark[0] * 1.6 - 0.8 + vy / self.radius;
            if base_front >= 0.4001 {
                (false, self.reveal_gate)
            } else if base_front <= -0.4001 {
                (false, 0.0)
            } else {
                (true, 0.0)
            }
        };
        let (act_lo, act_hi) = if vy2 <= self.active_outer_sq {
            let r = NeuralRaster::circle_row_range(self.disk[0], vy2, self.active_outer_sq, self.grid.scale, span.lo, span.hi);
            (r.start, r.end)
        } else {
            (span.hi, span.hi)
        };
        let mut solid_lo = act_hi;
        let mut solid_hi = act_hi;
        if self.solid_disk_sq >= 0.0 && vy2 < self.solid_disk_sq && span.edge_inner_lo < span.edge_inner_hi {
            let s_span = (self.solid_disk_sq - vy2).sqrt();
            let lo_f = (self.disk[0] - s_span) * self.grid.scale;
            let hi_f = (self.disk[0] + s_span) * self.grid.scale;
            let bound_lo = act_lo.max(span.edge_inner_lo);
            let bound_hi = act_hi.min(span.edge_inner_hi);
            if bound_lo < bound_hi && lo_f.is_finite() && hi_f.is_finite() {
                let mut s_lo = ceil_i64(lo_f).clamp(bound_lo as i64, bound_hi as i64) as usize;
                let mut s_hi = floor_i64(hi_f).clamp(bound_lo as i64, bound_hi as i64) as usize;
                if self.bound > 0.0 && s_lo < s_hi {
                    let f_span = (self.farthest - span.to_core_y2).sqrt();
                    let flo_f = (self.core[0] - f_span) * self.grid.scale;
                    let fhi_f = (self.core[0] + f_span) * self.grid.scale;
                    if flo_f.is_finite() && fhi_f.is_finite() {
                        s_lo = ceil_i64(flo_f).clamp(s_lo as i64, s_hi as i64) as usize;
                        s_hi = floor_i64(fhi_f).clamp(s_lo as i64, s_hi as i64) as usize;
                    }
                }
                while s_lo < s_hi {
                    let pxv = self.grid.place(s_lo);
                    let dx = pxv - self.disk[0];
                    let cx = pxv - self.core[0];
                    if dx * dx + vy2 <= self.solid_disk_sq && (self.bound <= 0.0 || cx * cx + span.to_core_y2 <= self.farthest) {
                        break;
                    }
                    s_lo += 1;
                }
                while s_hi > s_lo {
                    let pxv = self.grid.place(s_hi - 1);
                    let dx = pxv - self.disk[0];
                    let cx = pxv - self.core[0];
                    if dx * dx + vy2 <= self.solid_disk_sq && (self.bound <= 0.0 || cx * cx + span.to_core_y2 <= self.farthest) {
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
        MorphRow { vy, vy2, act_lo, act_hi, solid_lo, solid_hi, row_needs_fbm, row_reveal, mask_row }
    }
}

fn render_raster_band(ctx: &RasterContext<'_>, scratch: &mut RasterScratch, band_y0: usize, band_y1: usize, band_out: &mut [u8]) {
    let rw = ctx.rw;
    let area_min_x = ctx.area_min_x;
    let s = ctx.s;
    let px = ctx.px;
    let px_aa = ctx.px_aa;
    let color = ctx.color;
    scratch.prepare(rw + LANES, ctx.spectral);
    let (pixels, _) = band_out.as_chunks_mut::<4>();
    for (start, rows) in (band_y0..band_y1).step_by(NEAR_ROWS).zip(pixels.chunks_mut(rw * NEAR_ROWS)) {
        scratch.particles.clear();
        scratch.particles.extend(ctx.particles.iter().filter(|p| p.min_y < start + NEAR_ROWS && start < p.max_y));
        for (y, row) in (start..).zip(rows.chunks_mut(rw)) {
            ctx.draw_row(y, scratch, row);
        }
    }
    for sp in ctx.sprites {
        if sp.max_y <= band_y0 || sp.min_y >= band_y1 {
            continue;
        }
        let y0 = sp.min_y.max(band_y0);
        let y1 = sp.max_y.min(band_y1);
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
            let dst_row = &mut pixels[(y - band_y0) * rw..][..rw];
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
}

pub struct NeuralRaster {
    scratch: RasterScratch,
    worker_scratches: Vec<RasterScratch>,
    places: Vec<f32>,
    core_cols: Vec<f32>,
    particles: Vec<ActiveParticle>,
    segments: Vec<ActiveSegment>,
    rings: Vec<Wave>,
    glints: Vec<ActiveGlint>,
    sprites: Vec<ActiveSprite>,
    always_exact: bool,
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
            places: Vec::new(),
            core_cols: Vec::new(),
            particles: Vec::new(),
            segments: Vec::new(),
            rings: Vec::new(),
            glints: Vec::new(),
            sprites: Vec::new(),
            always_exact: false,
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
    fn glint_energy<E: Exponent>(gl: &ActiveGlint, dx: f32, dy: f32, square: f32, px: f32) -> f32 {
        let mut shine = 0.0_f32;
        if square < gl.rays_end_sq {
            let distance = square.sqrt();
            let base = 0.5 + 0.5 * ((dy.atan2(dx) + gl.turn) * 6.0).cos();
            let rays = base * base * base * base * base;
            let outline = gl.r * (0.4 + rays * 0.9);
            shine = Self::covered(distance, outline - px * 0.5, outline + px * 0.5) * 1.5;
        }
        if square < gl.hot_end {
            shine += E::power(-square * (gl.hot * E::UNIT)) * 1.8;
        }
        gl.w * (shine + E::power(-square * (gl.glow * E::UNIT)) * 0.45)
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
        Self::mix_prism(red, green, blue, p_r, p_g, p_b, weight);
    }

    #[inline(always)]
    fn mix_prism(red: &mut f32, green: &mut f32, blue: &mut f32, p_r: f32, p_g: f32, p_b: f32, weight: f32) {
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

    fn is_near(&self, scale: f32, area: PixelBox, core: [f32; 4], disk: [f32; 3]) -> bool {
        let is_weight = |weight: f32| (0.0..=MOST_NEAR_WEIGHT).contains(&weight);
        let is_hue = |hue: Option<[f32; 3]>| hue.is_none_or(|hue| hue.iter().all(|part| (0.0..=1.0).contains(part)));
        let is_place = |x: f32, y: f32, square: f32| {
            let farthest = MOST_NEAR_PIXELS as f32 / scale;
            x.abs() <= farthest && y.abs() <= farthest && square <= farthest * farthest
        };
        area.max_x.max(area.max_y) <= MOST_NEAR_PIXELS
            && self.particles.len() + self.segments.len() + self.rings.len() + self.glints.len() <= MOST_NEAR_ITEMS
            && is_weight(core[3])
            && is_place(core[0], core[1], 0.0)
            && is_place(disk[0], disk[1], disk[2] * disk[2])
            && self.particles.iter().all(|item| is_weight(item.w) && is_place(item.x, item.y, item.limit))
            && self.segments.iter().all(|item| {
                is_weight(item.info_x) && is_hue(item.hue) && is_place(item.sx, item.sy, item.limit) && is_place(item.ax, item.ay, 0.0)
            })
            && self.rings.iter().all(|item| is_weight(item.strength) && is_place(item.cx, item.cy, item.outer))
            && self.glints.iter().all(|item| is_weight(item.w) && is_hue(item.hue) && is_place(item.x, item.y, item.limit))
    }

    fn thread_count(rw: usize, rh: usize, morphing: bool, rings: usize, near: bool) -> usize {
        let pixels = rw.saturating_mul(rh);
        let most = if morphing || !near {
            (pixels / MORPH_PIXELS_PER_THREAD).min(rh / RASTER_STRIP)
        } else if rings >= 4 && pixels >= EXCITED_PARALLEL_PIXELS {
            (pixels / EXCITED_PIXELS_PER_THREAD).min(rh / RASTER_STRIP)
        } else {
            (pixels / PIXELS_PER_THREAD).min(rh / RASTER_STRIP)
        };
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
        self.places.clear();
        self.places.extend((area.min_x as usize..area.max_x as usize + LANES).map(|x| grid.place(x)));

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

        let near = !self.always_exact
            && unit_color
            && self.is_near(s, area, core, [disk[0], disk[1], radius])
            && (!morphing
                || flare[1].abs() <= MOST_NEAR_STAR
                    && (!has_halo || positive_halo && max_halo_factor <= MOST_NEAR_WEIGHT)
                    && elapsed.abs() <= MOST_NEAR_ELAPSED
                    && (0.0..=1.0).contains(&disk[3]));

        let ctx = RasterContext {
            grid,
            rw,
            area_min_x,
            places: &self.places,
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
            near,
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
            turns: [elapsed * 1.7, -elapsed * 1.1, 2.094, 4.189].map(f32::sin_cos),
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

        let threads = Self::thread_count(rw, rh, morphing, self.rings.len(), near);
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cloud::ChatNeuralCloud;

    const ODD: [f32; 12] =
        [f32::NAN, f32::INFINITY, f32::NEG_INFINITY, -0.0, 1e-30, 1e30, -1e30, -1.0, f32::MIN_POSITIVE / 8.0, 3e7, 1e4, 101.0];

    struct Random(u64);

    impl Random {
        fn next(&mut self) -> u64 {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            self.0.wrapping_mul(0x2545_f491_4f6c_dd1d)
        }

        fn below(&mut self, count: usize) -> usize {
            (self.next() >> 33) as usize % count
        }

        fn between(&mut self, low: f32, high: f32) -> f32 {
            low + (high - low) * ((self.next() >> 40) as f32 / 16_777_216.0)
        }
    }

    struct Pair {
        near: NeuralRaster,
        exact: NeuralRaster,
        pictures: [Vec<u8>; 2],
        lit: usize,
    }

    impl Pair {
        fn new() -> Self {
            let exact = NeuralRaster { always_exact: true, ..NeuralRaster::new() };
            Self { near: NeuralRaster::new(), exact, pictures: [Vec::new(), Vec::new()], lit: 0 }
        }

        fn check(&mut self, frame: &ChatNeuralFrame, colors: [[f32; 4]; 2], size: Size, scale: f64, mask: Option<&ChatNeuralMask>) {
            let [near, exact] = &mut self.pictures;
            let [components, srgb] = colors;
            let (near_dims, ..) = self.near.render_into(frame, components, srgb, size, scale, mask, near);
            let (exact_dims, ..) = self.exact.render_into(frame, components, srgb, size, scale, mask, exact);
            assert_eq!(near_dims, exact_dims);
            assert_eq!(near.len(), exact.len());
            for (index, (near, exact)) in near.chunks(4).zip(exact.chunks(4)).enumerate() {
                assert_eq!(near, exact, "pixel {index} of {near_dims:?} at {scale}");
                self.lit += usize::from(exact[3] != 0);
            }
        }
    }

    fn random_mask(random: &mut Random, size: Size, scale: f64) -> Option<ChatNeuralMask> {
        let width = canvas_dim(size.width, scale)?;
        let height = canvas_dim(size.height, scale)?;
        let step = random.below(200) + 1;
        ChatNeuralMask::new(width, height, (0..width * height).map(|index| (index * step / 7) as u8 & 0xfc).collect())
    }

    fn damage(frame: &mut ChatNeuralFrame, random: &mut Random) {
        let value = if random.below(2) == 0 { ODD[random.below(ODD.len())] } else { f32::from_bits(random.next() as u32) };
        let part = random.below(4);
        let lists = [
            &mut frame.particles,
            &mut frame.segments,
            &mut frame.segment_info,
            &mut frame.rings,
            &mut frame.ring_info,
            &mut frame.glints,
            &mut frame.glint_info,
            &mut frame.sprites,
        ];
        let place = random.below(12);
        if let Some(list) = lists.into_iter().nth(place) {
            if !list.is_empty() {
                let index = random.below(list.len());
                list[index][part] = value;
            }
            return;
        }
        match place {
            8 => frame.core[part] = value,
            9 => frame.mark[part] = value,
            10 => frame.flare[part] = value,
            _ => frame.bound = value,
        }
    }

    #[test]
    fn near_pictures_are_the_exact_ones() {
        let mut random = Random(0x5bd1_e995_9d1c_4f37);
        let mut pair = Pair::new();
        for turn in 0..60 {
            let side = if turn % 20 == 0 { random.between(250.0, 400.0) } else { random.between(12.0, 70.0) }.floor();
            let size = Size::new(f64::from(side), f64::from(side));
            let scale = [1.0, 2.0, 3.0, 1.25][random.below(4)];
            let mut cloud = ChatNeuralCloud::new(random.next());
            cloud.quiet = turn % 4 == 0;
            let mut time = f64::from(random.between(0.0, 3.0));
            for _ in 0..60 {
                cloud.step(time, size);
                time += 1.0 / 60.0;
            }
            match turn % 3 {
                0 => cloud.begin_morph(time, side * random.between(0.1, 0.4)),
                1 => cloud.excite(time),
                _ => {}
            }
            for shot in 0..8 {
                for _ in 0..random.below(24) + 1 {
                    cloud.step(time, size);
                    time += 1.0 / 60.0;
                }
                let mut frame = cloud.frame(time, size);
                if shot % 4 == 3 {
                    damage(&mut frame, &mut random);
                }
                let light = [random.between(0.0, 1.0), random.between(0.0, 1.0), random.between(0.0, 1.0), 1.0];
                let srgb = if shot % 2 == 0 { light } else { [0.9, 0.95, 1.0, 1.0] };
                let mask = random_mask(&mut random, size, scale).filter(|_| shot % 3 != 0);
                pair.check(&frame, [light, srgb], size, scale, mask.as_ref());
            }
        }
        assert!(pair.lit > 1_000_000);
    }
}
