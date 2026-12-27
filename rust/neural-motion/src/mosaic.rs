use crate::threads::start;
use std::ops::Range;

use crate::Size;
use crate::cloud::ChatNeuralFrame;
use crate::math::{
    canvas_dim, ceil_i64, covered_square, dist2, dot2, floor_i64, len2, quantize_clamped, segment_row_range, smoothstep, swift_max_f32,
    swift_min_f32,
};
use crate::near::{Exact, Exponent, LANES, Near, near_pixel, near_power};

const MOSAIC_STRIP: usize = 16;
const PIXELS_PER_THREAD: usize = 131_072;
const MOST_THREADS: usize = 6;
const MAX_GRID_TILES: usize = 16_777_216;
const MAX_HOMES_SPAN: f32 = 4096.0;
const NEAR_CHUNK: usize = 16;
const NARROW_BOX: usize = 32;
const FIELDS: usize = 9;
const MOST_NEAR_WEIGHT: f32 = 100.0;
const MOST_NEAR_ITEMS: usize = 512;
const MOST_NEAR_PIXELS: usize = 100_000;
const TERM_ERROR: f32 = 5e-6;
const SUM_ERROR: f32 = f32::EPSILON;
const LIGHT_SLOPE: f32 = 1100.0;
const PIXEL_MARGIN: f32 = 5e-4;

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
struct RowFields {
    light: Vec<f32>,
    cover: Vec<f32>,
    spans: Vec<TileSpan>,
}

struct Light<'a> {
    columns: Range<usize>,
    bolts: &'a mut [f32],
    shine: &'a mut [f32],
    glow: [&'a mut [f32]; 3],
    body: &'a mut [f32],
    fly: [&'a mut [f32]; 3],
}

#[derive(Clone, Copy)]
struct Pixel {
    bolt: f32,
    shine: f32,
    glow: [f32; 3],
    body: f32,
    fly: [f32; 3],
}

impl<'a> Light<'a> {
    #[inline(always)]
    fn new(columns: Range<usize>, values: &'a mut [f32]) -> Self {
        let count = values.len() / FIELDS;
        let (bolts, values) = values.split_at_mut(count);
        let (shine, values) = values.split_at_mut(count);
        let (body, values) = values.split_at_mut(count);
        let (red, values) = values.split_at_mut(count);
        let (green, values) = values.split_at_mut(count);
        let (blue, values) = values.split_at_mut(count);
        let (fly_red, values) = values.split_at_mut(count);
        let (fly_green, fly_blue) = values.split_at_mut(count);
        Self { columns, bolts, shine, glow: [red, green, blue], body, fly: [fly_red, fly_green, fly_blue] }
    }

    #[inline(always)]
    fn local<E: Exponent>(&self, range: Range<usize>) -> Range<usize> {
        let start = range.start.clamp(self.columns.start, self.columns.end) - self.columns.start;
        let end = range.end.clamp(self.columns.start, self.columns.end) - self.columns.start;
        let count = end.saturating_sub(start);
        start..start + if E::IS_NEAR { count.next_multiple_of(LANES) } else { count }
    }

    #[inline(always)]
    fn at(&self, index: usize) -> Pixel {
        Pixel {
            bolt: self.bolts[index],
            shine: self.shine[index],
            glow: self.glow.each_ref().map(|channel| channel[index]),
            body: self.body[index],
            fly: self.fly.each_ref().map(|channel| channel[index]),
        }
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
    runs: [&'a [TileRun]; 2],
    places: &'a [f32],
    width: usize,
    s: f32,
    px: f32,
    px_aa: f32,
    near: bool,
}

#[derive(Clone, Copy)]
struct TileRun {
    end: usize,
    column: Option<usize>,
}

impl MosaicContext<'_> {
    fn draw_row(&self, y: usize, fields: &mut RowFields, out: &mut [[u8; 4]]) {
        let py = self.places[y];
        self.fill_spans(py, &mut fields.spans);
        let mut light = Light::new(0..self.width, &mut fields.light);
        let error = if self.near { self.light_row::<Near>(py, y, &mut light) } else { self.light_row::<Exact>(py, y, &mut light) };
        let Some(error) = error else {
            self.draw_tiles(&fields.spans, out);
            return;
        };
        if self.near {
            self.draw_near(py, y, fields, error, out);
            return;
        }
        let mut x = 0;
        for span in &fields.spans {
            for (index, dst) in (x..span.run_end).zip(&mut out[x..span.run_end]) {
                if let Some(pixel) = self.pixel(span, index, light.at(index)) {
                    *dst = pixel;
                }
            }
            x = span.run_end;
        }
    }

    fn light_row<E: Exponent>(&self, py: f32, y: usize, light: &mut Light<'_>) -> Option<f32> {
        let places = &self.places[light.columns.start..][..light.shine.len()];
        let mut count = 0;
        light.bolts.fill(0.0);
        for &bolt in self.active_bolts {
            if y < bolt.y_start || y >= bolt.y_end {
                continue;
            }
            count += 1;
            let dy = py - bolt.sy;
            let columns =
                segment_row_range(dy, bolt.ax, bolt.ay, bolt.seg_len, bolt.reach, bolt.limit, bolt.sx, self.s, bolt.x_start, bolt.x_end);
            let columns = light.local::<E>(columns);
            let along = dy * bolt.ay;
            let rate = -bolt.inverse * E::UNIT;
            for (slot, &place) in light.bolts[columns.clone()].iter_mut().zip(&places[columns]) {
                let pxv = place - bolt.sx;
                let t = swift_min_f32(1.0, swift_max_f32(0.0, (pxv * bolt.ax + along) * bolt.length_inverse));
                let dx = pxv - bolt.ax * t;
                let dy = dy - bolt.ay * t;
                let d2 = dx * dx + dy * dy;
                let cover = covered_square(d2, bolt.low, bolt.high, bolt.low_sq, bolt.high_sq);
                let energy = bolt.val_x * (cover * 1.6 + E::power(d2 * rate) * 0.55);
                *slot += if d2 <= bolt.limit { energy } else { 0.0 };
            }
        }
        light.shine.fill(0.0);
        light.body.fill(0.0);
        for channel in &mut light.glow {
            channel.fill(0.0);
        }
        for &piece in self.active_pieces {
            if y < piece.y_start || y >= piece.y_end {
                continue;
            }
            count += 1;
            let dy = py - piece.py;
            let dy2 = dy * dy;
            let columns = if self.near && (!E::IS_NEAR || piece.x_end - piece.x_start <= NARROW_BOX) {
                piece.x_start..piece.x_end
            } else {
                NeuralMosaic::trimmed_circle_range(piece.px, dy2, piece.limit, self.s, self.px, piece.x_start, piece.x_end)
            };
            let columns = light.local::<E>(columns);
            let places = &places[columns.clone()];
            let is_inside = |place: f32| (place - piece.px) * (place - piece.px) + dy2 <= piece.limit;
            if places.is_empty() || !E::IS_NEAR && self.near && !is_inside(places[0]) {
                continue;
            }
            let rate = -piece.inverse * E::UNIT;
            let [red, green, blue] = &mut light.glow;
            let red = &mut red[columns.clone()];
            let green = &mut green[columns.clone()];
            let blue = &mut blue[columns.clone()];
            for ((((shine, red), green), blue), &place) in light.shine[columns.clone()].iter_mut().zip(red).zip(green).zip(blue).zip(places)
            {
                let dx = place - piece.px;
                let d2 = dx * dx + dy2;
                let energy = E::power(d2 * rate) * piece.strength;
                let is_lit = !E::IS_NEAR || is_inside(place);
                *shine += if is_lit { energy } else { 0.0 };
                *red += if is_lit { piece.cr * energy } else { 0.0 };
                *green += if is_lit { piece.cg * energy } else { 0.0 };
                *blue += if is_lit { piece.cb * energy } else { 0.0 };
            }
            if dy2 >= piece.high_sq {
                continue;
            }
            let columns = if self.near && columns.len() > NARROW_BOX {
                let reach = NeuralMosaic::range(piece.px - piece.high, piece.px + piece.high, self.s, self.width);
                light.local::<E>(reach.start.max(piece.x_start)..reach.end.min(piece.x_end))
            } else {
                columns
            };
            let places = &self.places[light.columns.start..][columns.clone()];
            let [red, green, blue] = &mut light.fly;
            let red = &mut red[columns.clone()];
            let green = &mut green[columns.clone()];
            let blue = &mut blue[columns.clone()];
            for ((((body, red), green), blue), &place) in light.body[columns].iter_mut().zip(red).zip(green).zip(blue).zip(places) {
                let dx = place - piece.px;
                let d2 = dx * dx + dy2;
                let edge = 1.0 - smoothstep(piece.low, piece.high, d2.sqrt());
                let cover = if d2 <= piece.low_sq { 1.0 } else { edge } * piece.rise;
                let is_over = (d2 < piece.high_sq) & (cover > *body);
                *body = if is_over { cover } else { *body };
                *red = if is_over { piece.cr } else { *red };
                *green = if is_over { piece.cg } else { *green };
                *blue = if is_over { piece.cb } else { *blue };
            }
        }
        (count > 0).then_some(TERM_ERROR + count as f32 * SUM_ERROR)
    }

    fn draw_tiles(&self, spans: &[TileSpan], out: &mut [[u8; 4]]) {
        let mut x = 0;
        for span in spans {
            let columns = x..span.run_end;
            x = span.run_end;
            if !span.active {
                continue;
            }
            let rad = (span.high_sq - span.dy2).sqrt();
            let lo_f = (span.pos_x - rad) * self.s;
            let hi_f = (span.pos_x + rad) * self.s;
            let (x_lo, x_hi) = if lo_f.is_finite() && hi_f.is_finite() {
                (
                    floor_i64(lo_f).saturating_sub(1).clamp(columns.start as i64, columns.end as i64) as usize,
                    ceil_i64(hi_f).saturating_add(1).clamp(columns.start as i64, columns.end as i64) as usize,
                )
            } else {
                (columns.start, columns.end)
            };
            if x_lo < x_hi {
                for (index, dst) in (x_lo..x_hi).zip(&mut out[x_lo..x_hi]) {
                    if let Some(pixel) = self.tile_pixel(span, index) {
                        *dst = pixel;
                    }
                }
            }
        }
    }

    #[inline(always)]
    fn tile_pixel(&self, span: &TileSpan, x: usize) -> Option<[u8; 4]> {
        let dx = self.places[x] - span.pos_x;
        let d2 = dx * dx + span.dy2;
        if !(d2 < span.high_sq) {
            return None;
        }
        if d2 <= span.low_sq {
            return Some(span.solid);
        }
        let flat = (1.0 - smoothstep(span.low, span.high, d2.sqrt())) * span.inside;
        let alpha = swift_min_f32(1.0, swift_max_f32(0.0, flat));
        Some([
            quantize_clamped(swift_min_f32(span.tint_b * flat, alpha)),
            quantize_clamped(swift_min_f32(span.tint_g * flat, alpha)),
            quantize_clamped(swift_min_f32(span.tint_r * flat, alpha)),
            quantize_clamped(alpha),
        ])
    }

    #[inline(always)]
    fn flat(&self, span: &TileSpan, x: usize) -> f32 {
        let dx = self.places[x] - span.pos_x;
        let d2 = dx * dx + span.dy2;
        if !(d2 < span.high_sq) {
            return 0.0;
        }
        let cover = if d2 <= span.low_sq { 1.0 } else { 1.0 - smoothstep(span.low, span.high, d2.sqrt()) };
        cover * span.inside
    }

    #[inline(always)]
    fn pixel(&self, span: &TileSpan, x: usize, light: Pixel) -> Option<[u8; 4]> {
        let Pixel { bolt, shine, glow, body, fly } = light;
        if bolt == 0.0 && body == 0.0 && shine == 0.0 {
            return self.tile_pixel(span, x);
        }
        let fly = if body > 0.0 { fly } else { [0.0; 3] };
        Some(NeuralMosaic::mosaic_bgra(
            self.flat(span, x),
            span.tint_r,
            span.tint_g,
            span.tint_b,
            bolt,
            body,
            shine,
            fly[0],
            fly[1],
            fly[2],
            glow[0],
            glow[1],
            glow[2],
        ))
    }

    #[inline(always)]
    fn exact_light(&self, py: f32, y: usize, x: usize) -> Pixel {
        let mut values = [0.0; FIELDS];
        let mut light = Light::new(x..x + 1, &mut values);
        self.light_row::<Exact>(py, y, &mut light);
        light.at(0)
    }

    fn draw_near(&self, py: f32, y: usize, fields: &mut RowFields, error: f32, out: &mut [[u8; 4]]) {
        let light = Light::new(0..self.width, &mut fields.light);
        let count = fields.cover.len() / 4;
        let (flats, tints) = fields.cover.split_at_mut(count);
        let (reds, tints) = tints.split_at_mut(count);
        let (greens, blues) = tints.split_at_mut(count);
        flats.fill(0.0);
        let mut x = 0;
        for span in &fields.spans {
            let columns = x..span.run_end;
            x = span.run_end;
            if span.active {
                for (index, flat) in columns.clone().zip(&mut flats[columns.clone()]) {
                    *flat = self.flat(span, index);
                }
                reds[columns.clone()].fill(span.tint_r);
                greens[columns.clone()].fill(span.tint_g);
                blues[columns].fill(span.tint_b);
            }
        }
        let tiles = [&*flats, &*reds, &*greens, &*blues];
        for (index, part) in out.chunks_mut(NEAR_CHUNK).enumerate() {
            let (pixels, doubts, is_doubtful) = Self::near_chunk(&light, index, tiles, error);
            for (dst, pixel) in part.iter_mut().zip(pixels) {
                *dst = pixel.to_le_bytes();
            }
            if !is_doubtful {
                continue;
            }
            let start = index * NEAR_CHUNK;
            for ((x, dst), doubt) in (start..).zip(part).zip(doubts) {
                if doubt != 0 {
                    let span = &fields.spans[fields.spans.partition_point(|span| span.run_end <= x)];
                    *dst = self.pixel(span, x, self.exact_light(py, y, x)).unwrap_or([0; 4]);
                }
            }
        }
    }

    #[inline(always)]
    fn near_chunk(light: &Light<'_>, index: usize, tiles: [&[f32]; 4], error: f32) -> ([u32; NEAR_CHUNK], [u32; NEAR_CHUNK], bool) {
        let chunk = |values: &[f32]| values.as_chunks::<NEAR_CHUNK>().0[index];
        let (flats, reds, greens, blues) = (chunk(tiles[0]), chunk(tiles[1]), chunk(tiles[2]), chunk(tiles[3]));
        let (bolts, shines, bodies) = (chunk(light.bolts), chunk(light.shine), chunk(light.body));
        let (glow_red, glow_green, glow_blue) = (chunk(light.glow[0]), chunk(light.glow[1]), chunk(light.glow[2]));
        let (fly_red, fly_green, fly_blue) = (chunk(light.fly[0]), chunk(light.fly[1]), chunk(light.fly[2]));
        let mut pixels = [0; NEAR_CHUNK];
        let mut doubts = [0; NEAR_CHUNK];
        let mut any = 0;
        if (0..NEAR_CHUNK).fold(0, |any, i| any | (flats[i] + bolts[i] + shines[i] + bodies[i]).to_bits()) == 0 {
            return (pixels, doubts, false);
        }
        for i in 0..NEAR_CHUNK {
            let spark = (1.0 - near_power(bolts[i] * (-1.4 * Near::UNIT))) * 0.55;
            let speck = swift_max_f32(flats[i], bodies[i]);
            let rest = 1.0 - speck;
            let flat = flats[i] * (1.0 - bodies[i]);
            let shine = swift_min_f32(shines[i], 1.0);
            let glow = shine * rest;
            let share = 1.3 / if shines[i] > 0.0 { shines[i] } else { 1.0 };
            let mix = |tint: f32, fly: f32, light: f32| {
                let fly = if bodies[i] > 0.0 { swift_min_f32(1.0, fly * 1.25 + 0.1) * bodies[i] } else { 0.0 };
                tint * flat + spark * rest + fly + swift_min_f32(1.0, light * share) * glow
            };
            let red = mix(reds[i], fly_red[i], glow_red[i]);
            let green = mix(greens[i], fly_green[i], glow_green[i]);
            let blue = mix(blues[i], fly_blue[i], glow_blue[i]);
            let alpha = swift_min_f32(1.0, swift_max_f32(speck, swift_max_f32(shine, spark)));
            let margin = PIXEL_MARGIN + (shine + spark) * error * LIGHT_SLOPE;
            let (pixel, doubt) =
                near_pixel(swift_min_f32(red, alpha), swift_min_f32(green, alpha), swift_min_f32(blue, alpha), alpha, margin);
            pixels[i] = pixel;
            doubts[i] = doubt;
            any |= doubt;
        }
        (pixels, doubts, any != 0)
    }

    fn fill_spans(&self, py: f32, spans: &mut Vec<TileSpan>) {
        spans.clear();
        let grid = self.grid;
        let row_f = ((py - grid.center[1]) / grid.cell).floor();
        let row = if row_f.is_finite() { (row_f as i64).checked_sub(grid.row_min) } else { None };
        let Some(row) = row.filter(|&row| row >= 0 && row < grid.rows as i64) else {
            spans.push(TileSpan::inactive(self.width));
            return;
        };
        let first = row as usize * grid.columns;
        let runs = self.runs[usize::from(row_f.abs() % 2.0 != 0.0)];
        spans.extend(runs.iter().map(|run| self.tile_span(run, first, py)));
    }

    #[inline(always)]
    fn tile_span(&self, run: &TileRun, first: usize, py: f32) -> TileSpan {
        let Some(column) = run.column else {
            return TileSpan::inactive(run.end);
        };
        let index = first + column;
        let item = &self.grid.tiles[index];
        if !(item.inside > 0.0) {
            return TileSpan::inactive(run.end);
        }
        let radius = item.radius * (1.0 - self.vacancy[index]);
        let dy = py - item.position[1];
        let dy2 = dy * dy;
        let low = radius - self.px_aa;
        let high = radius + self.px_aa;
        let high_sq = if high > 0.0 { high * high } else { 0.0 };
        if !(dy2 < high_sq) {
            return TileSpan::inactive(run.end);
        }
        TileSpan {
            run_end: run.end,
            active: true,
            pos_x: item.position[0],
            dy2,
            low,
            high,
            low_sq: if low > 0.0 { low * low } else { -1.0 },
            high_sq,
            inside: item.inside,
            tint_r: item.tint[0],
            tint_g: item.tint[1],
            tint_b: item.tint[2],
            solid: item.solid,
        }
    }
}

fn render_mosaic_band(ctx: &MosaicContext<'_>, fields: &mut RowFields, band_y0: usize, band_y1: usize, band_out: &mut [u8]) {
    let count = ctx.width.next_multiple_of(NEAR_CHUNK) + LANES;
    fields.light.resize(count * FIELDS, 0.0);
    fields.cover.resize(count * 4, 0.0);
    let (pixels, _) = band_out.as_chunks_mut::<4>();
    for (y, row) in (band_y0..band_y1).zip(pixels.chunks_mut(ctx.width)) {
        ctx.draw_row(y, fields, row);
    }
}

pub struct NeuralMosaic {
    source: Option<NeuralPixels>,
    grid: Option<Grid>,
    fields: RowFields,
    worker_fields: Vec<RowFields>,
    vacancy: Vec<f32>,
    active_bolts: Vec<ActiveBolt>,
    active_pieces: Vec<ActivePiece>,
    runs: [Vec<TileRun>; 2],
    places: Vec<f32>,
    always_exact: bool,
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
            fields: RowFields::default(),
            worker_fields: Vec::new(),
            vacancy: Vec::new(),
            active_bolts: Vec::new(),
            active_pieces: Vec::new(),
            runs: [Vec::new(), Vec::new()],
            places: Vec::new(),
            always_exact: false,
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

    fn fill_runs(runs: &mut Vec<TileRun>, shift: f32, width: usize, s: f32, px: f32, grid: &Grid) {
        runs.clear();
        let center_x = grid.center[0];
        let cell = grid.cell;
        let mut x = 0;
        while x < width {
            let col_f = ((x as f32 + 0.5) * px - center_x) / cell - shift;
            if !col_f.is_finite() {
                runs.push(TileRun { end: width, column: None });
                return;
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
            let column = col.checked_sub(grid.column_min).filter(|&column| column >= 0 && column < grid.columns as i64);
            runs.push(TileRun { end, column: column.map(|column| column as usize) });
            x = end;
        }
    }

    fn is_near(&self, scale: f32, width: usize, height: usize) -> bool {
        let farthest = MOST_NEAR_PIXELS as f32 / scale;
        let is_weight = |weight: f32| (0.0..=MOST_NEAR_WEIGHT).contains(&weight);
        let is_place = |x: f32, y: f32, square: f32| x.abs() <= farthest && y.abs() <= farthest && square <= farthest * farthest;
        width.max(height) <= MOST_NEAR_PIXELS
            && self.active_bolts.len() + self.active_pieces.len() <= MOST_NEAR_ITEMS
            && self
                .active_bolts
                .iter()
                .all(|bolt| is_weight(bolt.val_x) && is_place(bolt.sx, bolt.sy, bolt.limit) && is_place(bolt.ax, bolt.ay, 0.0))
            && self.active_pieces.iter().all(|piece| is_weight(piece.strength) && is_place(piece.px, piece.py, piece.limit))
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

        self.places.clear();
        self.places.extend((0..width.max(height).next_multiple_of(NEAR_CHUNK) + LANES).map(|index| (index as f32 + 0.5) * px));
        let [even, odd] = &mut self.runs;
        Self::fill_runs(even, 0.0, width, s, px, grid);
        Self::fill_runs(odd, 0.5, width, s, px, grid);
        let ctx = MosaicContext {
            grid,
            vacancy: &self.vacancy,
            active_bolts: &self.active_bolts,
            active_pieces: &self.active_pieces,
            width,
            s,
            px,
            px_aa: px * 0.7,
            runs: [&self.runs[0], &self.runs[1]],
            places: &self.places,
            near: !self.always_exact && self.is_near(s, width, height),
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
                self.worker_fields.resize_with(threads - 1, RowFields::default);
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cloud::ChatNeuralCloud;

    const ODD: [f32; 10] = [f32::NAN, f32::INFINITY, f32::NEG_INFINITY, -0.0, 1e-30, 1e30, -1e30, -1.0, 3e7, 101.0];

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

    fn damage(frame: &mut ChatNeuralFrame, random: &mut Random) {
        let value = if random.below(2) == 0 { ODD[random.below(ODD.len())] } else { f32::from_bits(random.next() as u32) };
        let list = match random.below(3) {
            0 => &mut frame.particles,
            1 => &mut frame.segments,
            _ => &mut frame.segment_info,
        };
        if !list.is_empty() {
            let index = random.below(list.len());
            list[index][random.below(4)] = value;
        }
    }

    #[test]
    fn near_mosaics_are_the_exact_ones() {
        let mut random = Random(0x8f3a_61c5_72d9_be17);
        let mut near = NeuralMosaic::new();
        let mut exact = NeuralMosaic { always_exact: true, ..NeuralMosaic::new() };
        let mut pictures = [Vec::new(), Vec::new()];
        let mut lit = 0;
        for turn in 0..32 {
            let side = if turn % 16 == 0 { random.between(150.0, 250.0) } else { random.between(12.0, 70.0) }.floor();
            let size = Size::new(f64::from(side), f64::from(side));
            let scale = [1.0, 2.0, 3.0, 1.25][random.below(4)];
            let bytes = (0..24 * 24 * 4).map(|_| random.next() as u8).collect();
            let source = NeuralPixels::new(bytes, 24, 24);
            near.set_source(source.clone());
            exact.set_source(source);
            let center = [side / 2.0; 2];
            let radius = side * random.between(0.3, 0.5);
            let cell = radius / random.between(4.0, 14.0);
            let homes = NeuralMosaic::homes(size, radius, cell);
            let mut cloud = ChatNeuralCloud::new(random.next());
            let mut time = f64::from(random.between(0.0, 3.0));
            for shot in 0..8 {
                for _ in 0..random.below(24) + 1 {
                    cloud.step(time, size);
                    time += 1.0 / 60.0;
                }
                let mut frame = cloud.frame(time, size);
                if shot % 4 == 3 {
                    damage(&mut frame, &mut random);
                }
                let settling = if shot % 3 == 0 { random.between(0.0, 1.0) } else { 1.0 };
                let [near_out, exact_out] = &mut pictures;
                let near_dims = near.render_into(&frame, &homes, time as f32, settling, center, radius, cell, size, scale, near_out);
                let exact_dims = exact.render_into(&frame, &homes, time as f32, settling, center, radius, cell, size, scale, exact_out);
                assert_eq!(near_dims, exact_dims);
                for (index, (near, exact)) in near_out.chunks(4).zip(exact_out.chunks(4)).enumerate() {
                    assert_eq!(near, exact, "pixel {index} of {near_dims:?} at {scale}");
                    lit += usize::from(exact[3] != 0);
                }
            }
        }
        assert!(lit > 500_000);
    }
}
