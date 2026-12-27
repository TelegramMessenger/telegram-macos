use crate::threads::start;
use std::ops::Range;

use crate::Size;
use crate::cloud::ChatNeuralFrame;
use crate::math::{
    canvas_dim, ceil_i64, covered_square, dist2, dot2, floor_i64, len2, quantize_clamped, segment_row_range, smoothstep, swift_max_f32,
    swift_min_f32,
};

const MOSAIC_STRIP: usize = 16;
const PIXELS_PER_THREAD: usize = 131_072;
const MOST_THREADS: usize = 6;
const MAX_GRID_TILES: usize = 16_777_216;
const MAX_HOMES_SPAN: f32 = 4096.0;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NeuralPixels {
    pub bytes: Vec<u8>,
    pub width: usize,
    pub height: usize,
}

impl NeuralPixels {
    pub fn new(bytes: Vec<u8>, width: usize, height: usize) -> Option<Self> {
        let expected = width.checked_mul(height)?.checked_mul(4)?;
        if width == 0 || height == 0 || bytes.len() != expected {
            return None;
        }
        Some(Self { bytes, width, height })
    }
}

#[derive(Clone, Copy)]
struct Tile {
    position: [f32; 2],
    color: [f32; 3],
    tint: [f32; 3],
    inside: f32,
    radius: f32,
    solid: [u8; 4],
}

struct Grid {
    size: Size,
    center: [f32; 2],
    radius: f32,
    cell: f32,
    row_min: i64,
    column_min: i64,
    rows: usize,
    columns: usize,
    tiles: Vec<Tile>,
}

#[derive(Clone, Copy)]
struct ActiveBolt {
    sx: f32,
    sy: f32,
    ax: f32,
    ay: f32,
    seg_len: f32,
    length_inverse: f32,
    val_x: f32,
    low: f32,
    high: f32,
    low_sq: f32,
    high_sq: f32,
    inverse: f32,
    limit: f32,
    reach: f32,
    y_start: usize,
    y_end: usize,
    x_start: usize,
    x_end: usize,
}

#[derive(Clone, Copy)]
struct ActivePiece {
    px: f32,
    py: f32,
    cr: f32,
    cg: f32,
    cb: f32,
    low: f32,
    high: f32,
    low_sq: f32,
    high_sq: f32,
    rise: f32,
    inverse: f32,
    strength: f32,
    limit: f32,
    y_start: usize,
    y_end: usize,
    x_start: usize,
    x_end: usize,
}

#[derive(Default)]
struct StripFields {
    bolts: Vec<f32>,
    body: Vec<f32>,
    fly_rgb: Vec<[f32; 3]>,
    glow: Vec<[f32; 4]>,
}

impl StripFields {
    fn prepare_bolts(&mut self, count: usize) {
        if self.bolts.len() < count {
            self.bolts.resize(count, 0.0);
        }
        self.bolts[..count].fill(0.0);
    }

    fn prepare_pieces(&mut self, count: usize) {
        if self.body.len() < count {
            self.body.resize(count, 0.0);
            self.fly_rgb.resize(count, [0.0; 3]);
            self.glow.resize(count, [0.0; 4]);
        }
        self.body[..count].fill(0.0);
        self.glow[..count].fill([0.0; 4]);
    }
}

#[derive(Clone, Copy)]
struct TileSpan {
    run_end: usize,
    active: bool,
    pos_x: f32,
    dy2: f32,
    low: f32,
    high: f32,
    low_sq: f32,
    high_sq: f32,
    inside: f32,
    tint_r: f32,
    tint_g: f32,
    tint_b: f32,
    solid: [u8; 4],
}

impl TileSpan {
    #[inline(always)]
    fn inactive(run_end: usize) -> Self {
        Self {
            run_end,
            active: false,
            pos_x: 0.0,
            dy2: 0.0,
            low: 0.0,
            high: 0.0,
            low_sq: -1.0,
            high_sq: 0.0,
            inside: 0.0,
            tint_r: 0.0,
            tint_g: 0.0,
            tint_b: 0.0,
            solid: [0; 4],
        }
    }
}

struct MosaicContext<'a> {
    grid: &'a Grid,
    vacancy: &'a [f32],
    active_bolts: &'a [ActiveBolt],
    active_pieces: &'a [ActivePiece],
    width: usize,
    s: f32,
    px: f32,
    px_aa: f32,
    strip_rows: usize,
}

fn render_mosaic_band(ctx: &MosaicContext<'_>, fields: &mut StripFields, band_y0: usize, band_y1: usize, band_out: &mut [u8]) {
    let width = ctx.width;
    let s = ctx.s;
    let px = ctx.px;
    let px_aa = ctx.px_aa;
    let grid = ctx.grid;
    let center_x = grid.center[0];
    let center_y = grid.center[1];
    let grid_cell = grid.cell;
    let row_min = grid.row_min;
    let column_min = grid.column_min;
    let grid_rows = grid.rows;
    let grid_columns = grid.columns;
    let tiles = &grid.tiles;
    let vacancy = ctx.vacancy;

    let mut strip_y0 = band_y0;
    while strip_y0 < band_y1 {
        let strip_y1 = (strip_y0 + ctx.strip_rows).min(band_y1);
        let strip_h = strip_y1 - strip_y0;
        let strip_count = strip_h * width;

        let mut strip_has_bolts = false;
        let mut bolts_min_y = strip_y1;
        let mut bolts_max_y = strip_y0;
        for b in ctx.active_bolts {
            let y0 = b.y_start.max(strip_y0);
            let y1 = b.y_end.min(strip_y1);
            if y0 >= y1 {
                continue;
            }
            if !strip_has_bolts {
                fields.prepare_bolts(strip_count);
                strip_has_bolts = true;
            }
            bolts_min_y = bolts_min_y.min(y0);
            bolts_max_y = bolts_max_y.max(y1);
            for y in y0..y1 {
                let py = (y as f32 + 0.5) * px - b.sy;
                let x_range = segment_row_range(py, b.ax, b.ay, b.seg_len, b.reach, b.limit, b.sx, s, b.x_start, b.x_end);
                if x_range.is_empty() {
                    continue;
                }
                let row_slice = &mut fields.bolts[(y - strip_y0) * width..][..width];
                let py_ay = py * b.ay;
                for (x, dst) in (x_range.start..x_range.end).zip(&mut row_slice[x_range.start..x_range.end]) {
                    let pxv = (x as f32 + 0.5) * px - b.sx;
                    let t = swift_min_f32(1.0, swift_max_f32(0.0, (pxv * b.ax + py_ay) * b.length_inverse));
                    let dx = pxv - b.ax * t;
                    let dy = py - b.ay * t;
                    let d2 = dx * dx + dy * dy;
                    if d2 <= b.limit {
                        *dst += b.val_x * (covered_square(d2, b.low, b.high, b.low_sq, b.high_sq) * 1.6 + (-d2 * b.inverse).exp() * 0.55);
                    }
                }
            }
        }

        let mut strip_has_pieces = false;
        let mut pieces_min_y = strip_y1;
        let mut pieces_max_y = strip_y0;
        for pc in ctx.active_pieces {
            let y0 = pc.y_start.max(strip_y0);
            let y1 = pc.y_end.min(strip_y1);
            if y0 >= y1 {
                continue;
            }
            if !strip_has_pieces {
                fields.prepare_pieces(strip_count);
                strip_has_pieces = true;
            }
            pieces_min_y = pieces_min_y.min(y0);
            pieces_max_y = pieces_max_y.max(y1);
            let neg_inv = -pc.inverse;
            for y in y0..y1 {
                let dy = (y as f32 + 0.5) * px - pc.py;
                let dy2 = dy * dy;
                let x_range = NeuralMosaic::trimmed_circle_range(pc.px, dy2, pc.limit, s, px, pc.x_start, pc.x_end);
                if x_range.is_empty() {
                    continue;
                }
                let row_off = (y - strip_y0) * width;
                if dy2 >= pc.high_sq {
                    let glow = &mut fields.glow[row_off + x_range.start..row_off + x_range.end];
                    for (x, g) in (x_range.start..x_range.end).zip(glow) {
                        let dx = (x as f32 + 0.5) * px - pc.px;
                        let h = ((dx * dx + dy2) * neg_inv).exp() * pc.strength;
                        g[0] += h;
                        g[1] += pc.cr * h;
                        g[2] += pc.cg * h;
                        g[3] += pc.cb * h;
                    }
                } else {
                    let body = &mut fields.body[row_off + x_range.start..row_off + x_range.end];
                    let fly_rgb = &mut fields.fly_rgb[row_off + x_range.start..row_off + x_range.end];
                    let glow = &mut fields.glow[row_off + x_range.start..row_off + x_range.end];
                    for (i, x) in (x_range.start..x_range.end).enumerate() {
                        let dx = (x as f32 + 0.5) * px - pc.px;
                        let d2 = dx * dx + dy2;
                        if d2 < pc.high_sq {
                            let b = if d2 <= pc.low_sq { 1.0 } else { 1.0 - smoothstep(pc.low, pc.high, d2.sqrt()) } * pc.rise;
                            if b > body[i] {
                                body[i] = b;
                                fly_rgb[i] = [pc.cr, pc.cg, pc.cb];
                            }
                        }
                        let h = (-d2 * pc.inverse).exp() * pc.strength;
                        let g = &mut glow[i];
                        g[0] += h;
                        g[1] += pc.cr * h;
                        g[2] += pc.cg * h;
                        g[3] += pc.cb * h;
                    }
                }
            }
        }

        let bolts = &fields.bolts;
        let body = &fields.body;
        let fly_rgb = &fields.fly_rgb;
        let glow = &fields.glow;

        for y in strip_y0..strip_y1 {
            let row_has_bolts = strip_has_bolts && y >= bolts_min_y && y < bolts_max_y;
            let row_has_pieces = strip_has_pieces && y >= pieces_min_y && y < pieces_max_y;
            let py = (y as f32 + 0.5) * px;
            let row_f = ((py - center_y) / grid_cell).floor();
            let r_opt = if row_f.is_finite() { (row_f as i64).checked_sub(row_min) } else { None };
            let row_valid = r_opt.is_some_and(|r| r >= 0 && r < grid_rows as i64);
            if !row_valid && !row_has_bolts && !row_has_pieces {
                continue;
            }
            let shift = if row_valid { (row_f.abs() % 2.0) * 0.5 } else { 0.0 };
            let row_tile_base = if row_valid { r_opt.unwrap_or(0) as usize * grid_columns } else { 0 };
            let local_row = (y - strip_y0) * width;
            let band_row_byte = (y - band_y0) * width * 4;
            let (dst_row, _) = band_out[band_row_byte..band_row_byte + width * 4].as_chunks_mut::<4>();
            let mut x = 0usize;
            while x < width {
                let span = NeuralMosaic::next_tile_span(
                    x,
                    width,
                    row_valid,
                    row_tile_base,
                    py,
                    s,
                    px,
                    px_aa,
                    center_x,
                    grid_cell,
                    shift,
                    column_min,
                    grid_columns,
                    tiles,
                    vacancy,
                );
                if !row_has_bolts && !row_has_pieces {
                    if span.active {
                        let rad = (span.high_sq - span.dy2).sqrt();
                        let lo_f = (span.pos_x - rad) * s;
                        let hi_f = (span.pos_x + rad) * s;
                        let (x_lo, x_hi) = if lo_f.is_finite() && hi_f.is_finite() {
                            (
                                floor_i64(lo_f).saturating_sub(1).clamp(x as i64, span.run_end as i64) as usize,
                                ceil_i64(hi_f).saturating_add(1).clamp(x as i64, span.run_end as i64) as usize,
                            )
                        } else {
                            (x, span.run_end)
                        };
                        if x_lo < x_hi {
                            for (xi, dst) in (x_lo..x_hi).zip(&mut dst_row[x_lo..x_hi]) {
                                let dx = (xi as f32 + 0.5) * px - span.pos_x;
                                let d2 = dx * dx + span.dy2;
                                if !(d2 < span.high_sq) {
                                    continue;
                                }
                                if d2 <= span.low_sq {
                                    *dst = span.solid;
                                } else {
                                    let flat = (1.0 - smoothstep(span.low, span.high, d2.sqrt())) * span.inside;
                                    let alpha = swift_min_f32(1.0, swift_max_f32(0.0, flat));
                                    *dst = [
                                        quantize_clamped(swift_min_f32(span.tint_b * flat, alpha)),
                                        quantize_clamped(swift_min_f32(span.tint_g * flat, alpha)),
                                        quantize_clamped(swift_min_f32(span.tint_r * flat, alpha)),
                                        quantize_clamped(alpha),
                                    ];
                                }
                            }
                        }
                    }
                    x = span.run_end;
                    continue;
                }
                if !span.active {
                    let mut xi = x;
                    while xi + 4 <= span.run_end {
                        let b = local_row + xi;
                        let any_b = row_has_bolts && (bolts[b] != 0.0 || bolts[b + 1] != 0.0 || bolts[b + 2] != 0.0 || bolts[b + 3] != 0.0);
                        let any_p = row_has_pieces
                            && (body[b] != 0.0
                                || body[b + 1] != 0.0
                                || body[b + 2] != 0.0
                                || body[b + 3] != 0.0
                                || glow[b][0] != 0.0
                                || glow[b + 1][0] != 0.0
                                || glow[b + 2][0] != 0.0
                                || glow[b + 3][0] != 0.0);
                        if any_b || any_p {
                            for k in 0..4 {
                                let idx = b + k;
                                let bolt = if row_has_bolts { bolts[idx] } else { 0.0 };
                                let fly = if row_has_pieces { body[idx] } else { 0.0 };
                                let g = if row_has_pieces { glow[idx] } else { [0.0; 4] };
                                let shine = g[0];
                                if bolt == 0.0 && fly == 0.0 && shine == 0.0 {
                                    continue;
                                }
                                let f = if fly > 0.0 { fly_rgb[idx] } else { [0.0; 3] };
                                dst_row[xi + k] =
                                    NeuralMosaic::mosaic_bgra(0.0, 0.0, 0.0, 0.0, bolt, fly, shine, f[0], f[1], f[2], g[1], g[2], g[3]);
                            }
                        }
                        xi += 4;
                    }
                    while xi < span.run_end {
                        let idx = local_row + xi;
                        let bolt = if row_has_bolts { bolts[idx] } else { 0.0 };
                        let fly = if row_has_pieces { body[idx] } else { 0.0 };
                        let g = if row_has_pieces { glow[idx] } else { [0.0; 4] };
                        let shine = g[0];
                        if bolt != 0.0 || fly != 0.0 || shine != 0.0 {
                            let f = if fly > 0.0 { fly_rgb[idx] } else { [0.0; 3] };
                            dst_row[xi] =
                                NeuralMosaic::mosaic_bgra(0.0, 0.0, 0.0, 0.0, bolt, fly, shine, f[0], f[1], f[2], g[1], g[2], g[3]);
                        }
                        xi += 1;
                    }
                    x = span.run_end;
                    continue;
                }
                for xi in x..span.run_end {
                    let idx = local_row + xi;
                    let bolt = if row_has_bolts { bolts[idx] } else { 0.0 };
                    let fly = if row_has_pieces { body[idx] } else { 0.0 };
                    let g = if row_has_pieces { glow[idx] } else { [0.0; 4] };
                    let shine = g[0];
                    let dx = (xi as f32 + 0.5) * px - span.pos_x;
                    let d2 = dx * dx + span.dy2;
                    if bolt == 0.0 && fly == 0.0 && shine == 0.0 {
                        if !(d2 < span.high_sq) {
                            continue;
                        }
                        if d2 <= span.low_sq {
                            dst_row[xi] = span.solid;
                        } else {
                            let flat = (1.0 - smoothstep(span.low, span.high, d2.sqrt())) * span.inside;
                            let alpha = swift_min_f32(1.0, swift_max_f32(0.0, flat));
                            dst_row[xi] = [
                                quantize_clamped(swift_min_f32(span.tint_b * flat, alpha)),
                                quantize_clamped(swift_min_f32(span.tint_g * flat, alpha)),
                                quantize_clamped(swift_min_f32(span.tint_r * flat, alpha)),
                                quantize_clamped(alpha),
                            ];
                        }
                        continue;
                    }
                    let mut flat = 0.0;
                    if d2 < span.high_sq {
                        flat = if d2 <= span.low_sq { 1.0 } else { 1.0 - smoothstep(span.low, span.high, d2.sqrt()) } * span.inside;
                    }
                    let f = if fly > 0.0 { fly_rgb[idx] } else { [0.0; 3] };
                    dst_row[xi] = NeuralMosaic::mosaic_bgra(
                        flat,
                        span.tint_r,
                        span.tint_g,
                        span.tint_b,
                        bolt,
                        fly,
                        shine,
                        f[0],
                        f[1],
                        f[2],
                        g[1],
                        g[2],
                        g[3],
                    );
                }
                x = span.run_end;
            }
        }
        strip_y0 = strip_y1;
    }
}

pub struct NeuralMosaic {
    source: Option<NeuralPixels>,
    grid: Option<Grid>,
    fields: StripFields,
    worker_fields: Vec<StripFields>,
    vacancy: Vec<f32>,
    active_bolts: Vec<ActiveBolt>,
    active_pieces: Vec<ActivePiece>,
}

impl Default for NeuralMosaic {
    fn default() -> Self {
        Self::new()
    }
}

impl NeuralMosaic {
    pub const CUTOFF: f32 = 1e-4;

    pub fn new() -> Self {
        Self {
            source: None,
            grid: None,
            fields: StripFields::default(),
            worker_fields: Vec::new(),
            vacancy: Vec::new(),
            active_bolts: Vec::new(),
            active_pieces: Vec::new(),
        }
    }

    pub fn source(&self) -> Option<&NeuralPixels> {
        self.source.as_ref()
    }

    pub fn set_source(&mut self, source: Option<NeuralPixels>) {
        self.source = source;
        self.grid = None;
    }

    #[inline(always)]
    pub fn smoothstep(edge0: f32, edge1: f32, x: f32) -> f32 {
        smoothstep(edge0, edge1, x)
    }

    pub fn homes(size: Size, radius: f32, cell: f32) -> Vec<[f32; 2]> {
        if !(cell > 0.0 && radius > 0.0) {
            return Vec::new();
        }
        let span_f = (radius / cell).ceil();
        if !span_f.is_finite() || span_f < 0.0 || span_f > MAX_HOMES_SPAN {
            return Vec::new();
        }
        let center = [(size.width / 2.0) as f32, (size.height / 2.0) as f32];
        let span = span_f as i64 + 1;
        let mut tiles = Vec::new();
        for row in -span..=span {
            let shift: f32 = if row.abs() % 2 == 1 { 0.5 } else { 0.0 };
            for column in (-span - 1)..=(span + 1) {
                let local = [(column as f32 + 0.5 + shift) * cell, (row as f32 + 0.5) * cell];
                if len2(local) < radius * 0.9 {
                    tiles.push([center[0] + local[0], center[1] + local[1]]);
                }
            }
        }
        tiles
    }

    #[inline(always)]
    fn luminance(color: [f32; 3]) -> f32 {
        color[0] * 0.299 + color[1] * 0.587 + color[2] * 0.114
    }

    fn sample(source: &NeuralPixels, u: f32, v: f32) -> [f32; 3] {
        let x = u * source.width as f32 - 0.5;
        let y = v * source.height as f32 - 0.5;
        let fx = x.floor();
        let fy = y.floor();
        let tx = x - fx;
        let ty = y - fy;
        let w = source.width as i64;
        let h = source.height as i64;
        let texel = |column: i64, row: i64| -> [f32; 3] {
            let cx = column.clamp(0, w - 1) as usize;
            let cy = row.clamp(0, h - 1) as usize;
            let index = (cy * source.width + cx) * 4;
            [source.bytes[index] as f32 / 255.0, source.bytes[index + 1] as f32 / 255.0, source.bytes[index + 2] as f32 / 255.0]
        };
        let x0 = fx as i64;
        let y0 = fy as i64;
        let t00 = texel(x0, y0);
        let t10 = texel(x0.saturating_add(1), y0);
        let t01 = texel(x0, y0.saturating_add(1));
        let t11 = texel(x0.saturating_add(1), y0.saturating_add(1));
        let top = [t00[0] + (t10[0] - t00[0]) * tx, t00[1] + (t10[1] - t00[1]) * tx, t00[2] + (t10[2] - t00[2]) * tx];
        let bottom = [t01[0] + (t11[0] - t01[0]) * tx, t01[1] + (t11[1] - t01[1]) * tx, t01[2] + (t11[2] - t01[2]) * tx];
        [top[0] + (bottom[0] - top[0]) * ty, top[1] + (bottom[1] - top[1]) * ty, top[2] + (bottom[2] - top[2]) * ty]
    }

    fn ensure_grid(&mut self, size: Size, center: [f32; 2], radius: f32, cell: f32) -> bool {
        if let Some(grid) = &self.grid
            && grid.size.width == size.width
            && grid.size.height == size.height
            && grid.center == center
            && grid.radius == radius
            && grid.cell == cell
        {
            return true;
        }
        if !(cell > 0.0 && radius > 0.0) {
            return false;
        }
        let Some(source) = self.source.as_ref() else {
            return false;
        };
        let rmin_f = ((0.0 - center[1]) / cell).floor();
        let rmax_f = ((size.height as f32 - center[1]) / cell).floor();
        let cmin_f = ((0.0 - center[0]) / cell).floor();
        let cmax_f = ((size.width as f32 - center[0]) / cell).floor();
        if !rmin_f.is_finite() || !rmax_f.is_finite() || !cmin_f.is_finite() || !cmax_f.is_finite() {
            return false;
        }
        let row_min = (rmin_f as i64).saturating_sub(1);
        let row_max = (rmax_f as i64).saturating_add(1);
        let column_min = (cmin_f as i64).saturating_sub(2);
        let column_max = (cmax_f as i64).saturating_add(2);
        if row_max < row_min || column_max < column_min {
            return false;
        }
        let Some(rows_i) = row_max.checked_sub(row_min).and_then(|d| d.checked_add(1)) else {
            return false;
        };
        let Some(cols_i) = column_max.checked_sub(column_min).and_then(|d| d.checked_add(1)) else {
            return false;
        };
        let Ok(rows) = usize::try_from(rows_i) else {
            return false;
        };
        let Ok(columns) = usize::try_from(cols_i) else {
            return false;
        };
        let Some(total) = rows.checked_mul(columns) else {
            return false;
        };
        if total > MAX_GRID_TILES {
            return false;
        }
        let mut tiles = Vec::with_capacity(total);
        for row in row_min..=row_max {
            let shift = (row.abs() % 2) as f32 * 0.5;
            for column in column_min..=column_max {
                let position = [center[0] + (column as f32 + 0.5 + shift) * cell, center[1] + (row as f32 + 0.5) * cell];
                let normal = [(position[0] - center[0]) / radius, (position[1] - center[1]) / radius];
                let color = Self::sample(source, normal[0] * 0.5 + 0.5, normal[1] * 0.5 + 0.5);
                let luminance = Self::luminance(color);
                let depth = swift_max_f32(0.0, 1.0 - dot2(normal, normal)).sqrt();
                let inside = 1.0 - smoothstep(0.92, 1.0, len2(normal));
                let scale = 0.6 + 0.4 * smoothstep(0.5, 0.95, luminance);
                let tint = [(color[0] * scale).min(1.0), (color[1] * scale).min(1.0), (color[2] * scale).min(1.0)];
                let tile_radius = cell * (0.2 + 0.2 * luminance.sqrt()) * (0.7 + 0.3 * depth);
                let solid = [
                    quantize_clamped(swift_min_f32(tint[2] * inside, inside)),
                    quantize_clamped(swift_min_f32(tint[1] * inside, inside)),
                    quantize_clamped(swift_min_f32(tint[0] * inside, inside)),
                    quantize_clamped(inside),
                ];
                tiles.push(Tile { position, color, tint, inside, radius: tile_radius, solid });
            }
        }
        self.grid = Some(Grid { size, center, radius, cell, row_min, column_min, rows, columns, tiles });
        true
    }

    #[inline(always)]
    fn tile_index(grid: &Grid, x: f32, y: f32) -> Option<usize> {
        let gx = (x - grid.center[0]) / grid.cell;
        let gy = (y - grid.center[1]) / grid.cell;
        let row = gy.floor();
        let shift = (row.abs() % 2.0) * 0.5;
        let column = (gx - shift).floor();
        if !row.is_finite() || !column.is_finite() {
            return None;
        }
        let r = (row as i64).checked_sub(grid.row_min)?;
        let c = (column as i64).checked_sub(grid.column_min)?;
        if r < 0 || r >= grid.rows as i64 || c < 0 || c >= grid.columns as i64 {
            return None;
        }
        Some(r as usize * grid.columns + c as usize)
    }

    #[inline(always)]
    fn range(lower: f32, upper: f32, scale: f32, limit: usize) -> Range<usize> {
        let lo_f = lower * scale;
        let hi_f = upper * scale;
        if !lo_f.is_finite() || !hi_f.is_finite() {
            return 0..0;
        }
        let start = floor_i64(lo_f).clamp(0, limit as i64) as usize;
        let end = ceil_i64(hi_f).saturating_add(1).clamp(start as i64, limit as i64) as usize;
        start..end
    }

    #[inline(always)]
    fn trimmed_circle_range(center_x: f32, dy2: f32, limit: f32, s: f32, px: f32, x_start: usize, x_end: usize) -> Range<usize> {
        let rem = limit - dy2;
        if !(rem >= 0.0) {
            return x_start..x_start;
        }
        let span = rem.sqrt();
        let lo_f = (center_x - span) * s;
        let hi_f = (center_x + span) * s;
        if !lo_f.is_finite() || !hi_f.is_finite() {
            return x_start..x_start;
        }
        let mut lo = floor_i64(lo_f).saturating_sub(1).clamp(x_start as i64, x_end as i64) as usize;
        let mut hi = ceil_i64(hi_f).saturating_add(1).clamp(x_start as i64, x_end as i64) as usize;
        if lo >= hi {
            return x_start..x_start;
        }
        while lo < hi {
            let dx = (lo as f32 + 0.5) * px - center_x;
            if dx * dx + dy2 <= limit {
                break;
            }
            lo += 1;
        }
        while hi > lo {
            let dx = ((hi - 1) as f32 + 0.5) * px - center_x;
            if dx * dx + dy2 <= limit {
                break;
            }
            hi -= 1;
        }
        lo..hi
    }

    #[inline(always)]
    fn tile_column(x: usize, px: f32, center_x: f32, cell: f32, shift: f32) -> i64 {
        let pxv = (x as f32 + 0.5) * px;
        floor_i64((pxv - center_x) / cell - shift)
    }

    #[inline(always)]
    fn next_tile_span(
        x: usize,
        width: usize,
        row_valid: bool,
        row_tile_base: usize,
        py: f32,
        s: f32,
        px: f32,
        px_aa: f32,
        center_x: f32,
        cell: f32,
        shift: f32,
        column_min: i64,
        columns: usize,
        tiles: &[Tile],
        vacancy: &[f32],
    ) -> TileSpan {
        if !row_valid {
            return TileSpan::inactive(width);
        }
        let col_f = ((x as f32 + 0.5) * px - center_x) / cell - shift;
        if !col_f.is_finite() {
            return TileSpan::inactive(width);
        }
        let col = floor_i64(col_f);
        let approx_f = (((col.saturating_add(1)) as f32 + shift) * cell + center_x) * s - 0.5;
        let approx_end = if approx_f.is_finite() { ceil_i64(approx_f).clamp(0, width as i64) as usize } else { width };
        let mut end = (x + 1).max(approx_end).min(width);
        if s > 0.0 {
            while end < width && Self::tile_column(end, px, center_x, cell, shift) == col {
                end += 1;
            }
            while end > x + 1 && Self::tile_column(end - 1, px, center_x, cell, shift) != col {
                end -= 1;
            }
        } else {
            end = x + 1;
        }
        let Some(c_i) = col.checked_sub(column_min) else {
            return TileSpan::inactive(end);
        };
        if c_i < 0 || c_i >= columns as i64 {
            return TileSpan::inactive(end);
        }
        let tile_idx = row_tile_base + c_i as usize;
        let item = tiles[tile_idx];
        if !(item.inside > 0.0) {
            return TileSpan::inactive(end);
        }
        let radius = item.radius * (1.0 - vacancy[tile_idx]);
        let dy = py - item.position[1];
        let dy2 = dy * dy;
        let low = radius - px_aa;
        let high = radius + px_aa;
        let high_sq = if high > 0.0 { high * high } else { 0.0 };
        if !(dy2 < high_sq) {
            return TileSpan::inactive(end);
        }
        let ins = item.inside;
        let tr = item.tint[0];
        let tg = item.tint[1];
        let tb = item.tint[2];
        TileSpan {
            run_end: end,
            active: true,
            pos_x: item.position[0],
            dy2,
            low,
            high,
            low_sq: if low > 0.0 { low * low } else { -1.0 },
            high_sq,
            inside: ins,
            tint_r: tr,
            tint_g: tg,
            tint_b: tb,
            solid: item.solid,
        }
    }

    #[inline(always)]
    fn mosaic_bgra(
        flat: f32,
        tint_r: f32,
        tint_g: f32,
        tint_b: f32,
        bolt: f32,
        fly: f32,
        shine: f32,
        f_r: f32,
        f_g: f32,
        f_b: f32,
        g_r: f32,
        g_g: f32,
        g_b: f32,
    ) -> [u8; 4] {
        let spark = if bolt != 0.0 { (1.0 - (-bolt * 1.4).exp()) * 0.55 } else { 0.0 };
        let speck = swift_max_f32(flat, fly);
        let rest = 1.0 - speck;
        let flat_keep = flat * (1.0 - fly);
        let spark_rest = spark * rest;
        let mut cr = tint_r * flat_keep + spark_rest;
        let mut cg = tint_g * flat_keep + spark_rest;
        let mut cb = tint_b * flat_keep + spark_rest;
        if fly > 0.0 {
            cr += swift_min_f32(1.0, f_r * 1.25 + 0.1) * fly;
            cg += swift_min_f32(1.0, f_g * 1.25 + 0.1) * fly;
            cb += swift_min_f32(1.0, f_b * 1.25 + 0.1) * fly;
        }
        if shine > 0.0 {
            let sc = swift_min_f32(shine, 1.0) * rest;
            cr += swift_min_f32(1.0, g_r / shine * 1.3) * sc;
            cg += swift_min_f32(1.0, g_g / shine * 1.3) * sc;
            cb += swift_min_f32(1.0, g_b / shine * 1.3) * sc;
        }
        let alpha = swift_min_f32(1.0, swift_max_f32(0.0, swift_max_f32(speck, swift_max_f32(swift_min_f32(shine, 1.0), spark))));
        [
            quantize_clamped(swift_min_f32(cb, alpha)),
            quantize_clamped(swift_min_f32(cg, alpha)),
            quantize_clamped(swift_min_f32(cr, alpha)),
            quantize_clamped(alpha),
        ]
    }

    fn thread_count(width: usize, height: usize) -> usize {
        let pixels = width.saturating_mul(height);
        let most = (pixels / PIXELS_PER_THREAD).min(height / MOSAIC_STRIP);
        if most < 2 {
            return 1;
        }
        most.min(MOST_THREADS).min(std::thread::available_parallelism().map_or(1, usize::from))
    }

    pub fn render(
        &mut self,
        frame: &ChatNeuralFrame,
        homes: &[[f32; 2]],
        time: f32,
        settling: f32,
        center: [f32; 2],
        radius: f32,
        cell: f32,
        size: Size,
        scale: f64,
    ) -> Option<NeuralPixels> {
        let mut bytes = Vec::new();
        let (width, height) = self.render_into(frame, homes, time, settling, center, radius, cell, size, scale, &mut bytes)?;
        NeuralPixels::new(bytes, width, height)
    }

    pub fn render_into(
        &mut self,
        frame: &ChatNeuralFrame,
        homes: &[[f32; 2]],
        time: f32,
        settling: f32,
        center: [f32; 2],
        radius: f32,
        cell: f32,
        size: Size,
        scale: f64,
        out: &mut Vec<u8>,
    ) -> Option<(usize, usize)> {
        let width = canvas_dim(size.width, scale)?;
        let height = canvas_dim(size.height, scale)?;
        let byte_count = width.checked_mul(height)?.checked_mul(4)?;
        if homes.is_empty() || !self.ensure_grid(size, center, radius, cell) {
            return None;
        }
        let s = scale as f32;
        let px = 1.0 / s;

        self.active_bolts.clear();
        for (&segment, &value) in frame.segments.iter().zip(frame.segment_info.iter()) {
            if value[0] == 0.0 {
                continue;
            }
            let ratio = value[0].abs() * 0.55 / Self::CUTOFF;
            let reach = swift_max_f32(value[1] + px * 0.6, value[2] * if ratio > 1.0 { ratio.ln().sqrt() } else { 0.0 });
            let ax = segment[2] - segment[0];
            let ay = segment[3] - segment[1];
            let seg_len_sq = ax * ax + ay * ay;
            let seg_len = seg_len_sq.sqrt();
            let length_inverse = 1.0 / swift_max_f32(seg_len_sq, 1e-5);
            let low = value[1] - px * 0.6;
            let high = value[1] + px * 0.6;
            let low_sq = if low > 0.0 { low * low } else { -1.0 };
            let high_sq = if high > 0.0 { high * high } else { 0.0 };
            let inverse = 1.0 / (value[2] * value[2]);
            let limit = reach * reach;
            let y_range =
                Self::range(swift_min_f32(segment[1], segment[3]) - reach, swift_max_f32(segment[1], segment[3]) + reach, s, height);
            let x_box = Self::range(swift_min_f32(segment[0], segment[2]) - reach, swift_max_f32(segment[0], segment[2]) + reach, s, width);
            if y_range.is_empty() || x_box.is_empty() {
                continue;
            }
            self.active_bolts.push(ActiveBolt {
                sx: segment[0],
                sy: segment[1],
                ax,
                ay,
                seg_len,
                length_inverse,
                val_x: value[0],
                low,
                high,
                low_sq,
                high_sq,
                inverse,
                limit,
                reach,
                y_start: y_range.start,
                y_end: y_range.end,
                x_start: x_box.start,
                x_end: x_box.end,
            });
        }

        let grid = self.grid.as_ref()?;
        let tile_count = grid.tiles.len();
        if self.vacancy.len() != tile_count {
            self.vacancy.resize(tile_count, 0.0);
        }
        self.vacancy.fill(0.0);
        self.active_pieces.clear();
        let grid_cell = grid.cell;
        for (index, &particle) in frame.particles.iter().enumerate() {
            let home = homes[index % homes.len()];
            let cycle = (time * 0.12 + index as f32 * 0.618) % 1.0;
            let lift = smoothstep(0.06, 0.2, cycle) * (1.0 - smoothstep(0.42, 0.56, cycle)) * settling;
            let tile = Self::tile_index(grid, home[0], home[1]);
            if let Some(tile) = tile
                && dist2(home, grid.tiles[tile].position) < grid_cell * 0.3
            {
                self.vacancy[tile] = swift_max_f32(self.vacancy[tile], smoothstep(0.0, 0.25, lift));
            }
            if !(lift >= 0.01) {
                continue;
            }
            let piece_x = home[0] + (particle[0] - home[0]) * lift;
            let piece_y = home[1] + (particle[1] - home[1]) * lift;
            let color = tile.map_or([0.0; 3], |t| grid.tiles[t].color);
            let r = grid_cell * (0.22 + 0.2 * Self::luminance(color).sqrt()) * (1.0 + 0.4 * lift);
            let strength = 0.3 * lift * swift_min_f32(1.0, particle[3] * 1.4 + 0.3);
            let ratio = strength.abs() / Self::CUTOFF;
            let reach = swift_max_f32(r + px * 0.7, r * 6.0_f32.sqrt() * if ratio > 1.0 { ratio.ln().sqrt() } else { 0.0 });
            let low = r - px * 0.7;
            let high = r + px * 0.7;
            let low_sq = if low > 0.0 { low * low } else { -1.0 };
            let high_sq = if high > 0.0 { high * high } else { 0.0 };
            let rise = smoothstep(0.0, 0.2, lift);
            let inverse = 1.0 / (r * r * 6.0);
            let limit = reach * reach;
            let y_range = Self::range(piece_y - reach, piece_y + reach, s, height);
            let x_box = Self::range(piece_x - reach, piece_x + reach, s, width);
            if y_range.is_empty() || x_box.is_empty() {
                continue;
            }
            self.active_pieces.push(ActivePiece {
                px: piece_x,
                py: piece_y,
                cr: color[0],
                cg: color[1],
                cb: color[2],
                low,
                high,
                low_sq,
                high_sq,
                rise,
                inverse,
                strength,
                limit,
                y_start: y_range.start,
                y_end: y_range.end,
                x_start: x_box.start,
                x_end: x_box.end,
            });
        }

        out.clear();
        out.resize(byte_count, 0);

        let ctx = MosaicContext {
            grid,
            vacancy: &self.vacancy,
            active_bolts: &self.active_bolts,
            active_pieces: &self.active_pieces,
            width,
            s,
            px,
            px_aa: px * 0.7,
            strip_rows: MOSAIC_STRIP,
        };
        let threads = Self::thread_count(width, height);
        if threads <= 1 {
            render_mosaic_band(&ctx, &mut self.fields, 0, height, out);
        } else {
            let chunk_bytes = MOSAIC_STRIP * width * 4;
            let work = std::sync::Mutex::new(out.chunks_mut(chunk_bytes).enumerate());
            let ctx_ref = &ctx;
            let work_ref = &work;
            let main_fields = &mut self.fields;
            if self.worker_fields.len() < threads - 1 {
                self.worker_fields.resize_with(threads - 1, StripFields::default);
            }
            let worker_fields = &mut self.worker_fields[..threads - 1];
            std::thread::scope(|scope| {
                for local_fields in worker_fields.iter_mut() {
                    let helper = move || {
                        loop {
                            let next = work_ref.lock().ok().and_then(|mut g| g.next());
                            let Some((strip_idx, strip_out)) = next else { break };
                            let y0 = strip_idx * MOSAIC_STRIP;
                            let y1 = (y0 + MOSAIC_STRIP).min(height);
                            render_mosaic_band(ctx_ref, local_fields, y0, y1, strip_out);
                        }
                    };
                    if start(scope, helper).is_err() {
                        break;
                    }
                }
                loop {
                    let next = work_ref.lock().ok().and_then(|mut g| g.next());
                    let Some((strip_idx, strip_out)) = next else { break };
                    let y0 = strip_idx * MOSAIC_STRIP;
                    let y1 = (y0 + MOSAIC_STRIP).min(height);
                    render_mosaic_band(ctx_ref, main_fields, y0, y1, strip_out);
                }
            });
        }
        Some((width, height))
    }
}
