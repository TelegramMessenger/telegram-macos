use crate::memory::Error;
use crate::picture::{Path, Picture, Slot, neat_slot};
use crate::playback::{Command, Playback};
use path_raster::{Bend, Cap, Contours, Coverage, Ink, Join, Lines, Point, Rule, Stroke};

const LONGEST_SIDE: f64 = 16384.0;
const MOST_PIXELS: f64 = 16_777_216.0;
const LONGEST_SIDE_USIZE: usize = 16384;
const MOST_PIXELS_USIZE: usize = 16_777_216;
const TOLERANCE: f64 = 0.04;
const WORK_OF_A_POINT: usize = 16;
const PIXELS_PER_WORK: usize = 16;
const LINES: usize = 16;

pub const DEFAULT_MOST_WORK: usize = 1 << 24;
pub const MOST_PREPARED_BYTES: usize = 1 << 26;

#[derive(Clone, Copy, Debug)]
pub struct MonochromeOptions {
    pub size: [f64; 2],
    pub scale: f64,
    pub hides_slots: bool,
    pub is_upright: bool,
    pub use_picture_size_when_zero: bool,
    pub background: Option<[f32; 4]>,
    pub foreground: [f32; 3],
    pub most_work: usize,
    pub memory_limit: Option<usize>,
    pub text_hash: i64,
    pub seed: u64,
}

impl Default for MonochromeOptions {
    fn default() -> Self {
        Self {
            size: [0.0, 0.0],
            scale: 1.0,
            hides_slots: false,
            is_upright: false,
            use_picture_size_when_zero: true,
            background: None,
            foreground: [0.0, 0.0, 0.0],
            most_work: DEFAULT_MOST_WORK,
            memory_limit: None,
            text_hash: 0,
            seed: 0,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct PreparedOptions {
    pub size: [f64; 2],
    pub scale: f64,
    pub background: Option<[f32; 4]>,
    pub most_work: usize,
}

impl Default for PreparedOptions {
    fn default() -> Self {
        Self { size: [0.0, 0.0], scale: 1.0, background: None, most_work: DEFAULT_MOST_WORK }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct SlotImage<'a> {
    pub width: usize,
    pub height: usize,
    pub is_pattern: bool,
    pub pixels: &'a [u8],
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MonochromeImage {
    pub width: usize,
    pub height: usize,
    pub pixels: Vec<u8>,
    pub work: usize,
}

#[derive(Clone, Copy)]
struct Place {
    x: f64,
    y: f64,
    across: f64,
    down: f64,
}

impl Place {
    fn translate(&mut self, dx: f64, dy: f64) {
        self.x += dx * self.across;
        self.y += dy * self.down;
    }

    fn scale(&mut self, sx: f64, sy: f64) {
        self.across *= sx;
        self.down *= sy;
    }

    fn point(&self, x: f64, y: f64) -> Point {
        [self.x + x * self.across, self.y + y * self.down]
    }
}

struct Store {
    most_work: usize,
    work: usize,
    is_full: bool,
}

impl Store {
    fn new(most_work: usize) -> Self {
        Self { most_work: most_work.min(DEFAULT_MOST_WORK), work: 0, is_full: false }
    }

    fn left(&self) -> usize {
        if self.is_full { 0 } else { self.most_work.saturating_sub(self.work) }
    }

    fn allows(&mut self, more: usize) -> bool {
        if self.is_full {
            return false;
        }
        match self.work.checked_add(more) {
            Some(next) if next <= self.most_work => {
                self.work = next;
                true
            }
            _ => {
                self.work = self.work.saturating_add(more);
                self.is_full = true;
                false
            }
        }
    }

    fn allows_points(&mut self, points: usize) -> bool {
        self.allows(points.saturating_mul(WORK_OF_A_POINT))
    }
}

struct Rng {
    state: u64,
}

impl Rng {
    fn new(seed: u64) -> Self {
        Self { state: if seed == 0 { 0x9E37_79B9_7F4A_7C15 } else { seed } }
    }

    fn next_u64(&mut self) -> u64 {
        let mut x = self.state;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.state = x;
        x
    }

    fn pick(&mut self, len: usize) -> usize {
        (self.next_u64() as usize) % len
    }
}

fn canvas_dimensions(size: [f64; 2], scale: f64) -> Result<(usize, usize, usize), Error> {
    if !(scale.is_finite()
        && scale > 0.0
        && size[0].is_finite()
        && size[1].is_finite()
        && size[0] > 0.0
        && size[1] > 0.0)
    {
        return Err(Error::Refused);
    }
    let width_f = (size[0] * scale).ceil();
    let height_f = (size[1] * scale).ceil();
    if !(width_f.is_finite()
        && height_f.is_finite()
        && width_f >= 1.0
        && height_f >= 1.0
        && width_f <= LONGEST_SIDE
        && height_f <= LONGEST_SIDE
        && width_f * height_f <= MOST_PIXELS)
    {
        return Err(Error::Refused);
    }
    let width = width_f as usize;
    let height = height_f as usize;
    if width == 0 || height == 0 || width > LONGEST_SIDE_USIZE || height > LONGEST_SIDE_USIZE {
        return Err(Error::Refused);
    }
    let pixel_count = width.checked_mul(height).ok_or(Error::Refused)?;
    if pixel_count > MOST_PIXELS_USIZE {
        return Err(Error::Refused);
    }
    let byte_count = pixel_count.checked_mul(4).ok_or(Error::Refused)?;
    byte_count.checked_add(17).ok_or(Error::Refused)?;
    Ok((width, height, byte_count))
}

#[allow(clippy::too_many_arguments)]
fn paint_background(
    pixels: &mut [u8],
    width: usize,
    coverage: &mut Coverage<LINES>,
    place: &Place,
    size: [f64; 2],
    ink: [f32; 4],
    lines: &mut Lines,
    store: &mut Store,
) {
    lines.clear();
    if store.allows_points(1) {
        lines.start(place.point(0.0, 0.0));
    }
    for [x, y] in [[size[0], 0.0], [size[0], size[1]], [0.0, size[1]]] {
        if store.allows_points(1) {
            lines.line(place.point(x, y), false);
        }
    }
    paint(pixels, width, coverage, lines.contours(), Rule::NonZero, ink, store);
}

fn fit_picture(place: &mut Place, size: [f64; 2], pw: f64, ph: f64) {
    let fit = (size[0] / pw.max(1.0)).max(size[1] / ph.max(1.0));
    place.scale(fit, fit);
    place.translate(
        (size[0] - (pw * fit).floor()) / (2.0 * fit),
        (size[1] - (ph * fit).floor()) / (2.0 * fit),
    );
}

pub fn render_prepared(data: &[u8], options: &PreparedOptions) -> Result<MonochromeImage, Error> {
    if data.len() > MOST_PREPARED_BYTES {
        return Err(Error::Refused);
    }
    let mut playback = Playback::new(data).ok_or(Error::Refused)?;
    let size = if options.size[0] == 0.0 && options.size[1] == 0.0 {
        [f64::from(playback.width), f64::from(playback.height)]
    } else {
        options.size
    };
    let (width, height, byte_count) = canvas_dimensions(size, options.scale)?;
    let mut pixels = Vec::with_capacity(byte_count + 17);
    pixels.resize(byte_count, 0);
    let mut coverage: Coverage<LINES> = Coverage::new(width, height);
    let mut store = Store::new(options.most_work);
    let mut place = Place { x: 0.0, y: height as f64, across: options.scale, down: -options.scale };
    let mut lines = Lines::new();
    let mut pieces = Contours::new();
    let mut fill_ink = [0.0f32, 0.0, 0.0, 1.0];
    let mut stroke_ink = [0.0f32, 0.0, 0.0, 1.0];
    let mut stroke_width = 1.0f64;
    let mut miter_limit = 10.0f64;
    let mut cap = Cap::Butt;
    let mut join = Join::Miter;

    if let Some(bg) = options.background {
        let alpha = clamp_unit(bg[3]);
        if alpha > 0.0 {
            let ink = [bg[2] * alpha, bg[1] * alpha, bg[0] * alpha, alpha];
            fill_ink = ink;
            paint_background(&mut pixels, width, &mut coverage, &place, size, ink, &mut lines, &mut store);
            lines.clear();
            if store.is_full {
                return Err(Error::Refused);
            }
        }
    }

    fit_picture(&mut place, size, f64::from(playback.width), f64::from(playback.height));

    while !playback.is_at_end() {
        if !store.allows(1) {
            return Err(Error::Refused);
        }
        let command = playback.next().ok_or(Error::Refused)?;
        match command {
            Command::FillStyle(opacity) => {
                let alpha = clamp_unit(f32::from(opacity) / 255.0);
                fill_ink = [alpha, alpha, alpha, alpha];
            }
            Command::StrokeStyle { opacity, miter_limit: miter, width: line_width, cap: c, join: j } => {
                let alpha = clamp_unit(f32::from(opacity) / 255.0);
                stroke_ink = [alpha, alpha, alpha, alpha];
                stroke_width = f64::from(line_width);
                miter_limit = f64::from(miter);
                cap = Cap::from(i32::from(c));
                join = Join::from(i32::from(j));
            }
            Command::BeginPath => {
                lines.clear();
            }
            Command::Move([x, y]) => {
                if store.allows_points(1) {
                    lines.start(place.point(f64::from(x), f64::from(y)));
                }
            }
            Command::Line([x, y]) => {
                let point = place.point(f64::from(x), f64::from(y));
                if lines.is_empty() {
                    if store.allows_points(1) {
                        lines.start(point);
                    }
                } else if store.allows_points(1) {
                    lines.line(point, false);
                }
            }
            Command::Curve([x1, y1, x2, y2, x3, y3]) => {
                let c1 = place.point(f64::from(x1), f64::from(y1));
                let c2 = place.point(f64::from(x2), f64::from(y2));
                let end = place.point(f64::from(x3), f64::from(y3));
                if lines.is_empty() && store.allows_points(1) {
                    lines.start(c1);
                }
                if let Some(start) = lines.end() {
                    let bend = Bend::new(start, c1, c2, end, TOLERANCE);
                    if store.allows_points(bend.parts()) {
                        lines.curve(&bend);
                    }
                }
            }
            Command::Close => {
                lines.close();
            }
            Command::EvenOddFill => {
                paint(&mut pixels, width, &mut coverage, lines.contours(), Rule::EvenOdd, fill_ink, &mut store);
                lines.clear();
            }
            Command::Fill => {
                paint(&mut pixels, width, &mut coverage, lines.contours(), Rule::NonZero, fill_ink, &mut store);
                lines.clear();
            }
            Command::Stroke => {
                let stroke = Stroke::new(stroke_width * place.across.abs(), miter_limit, cap, join, TOLERANCE);
                pieces.clear();
                let mut ok = true;
                for line in lines.iter() {
                    let count = stroke.outline(line, store.left() / WORK_OF_A_POINT, &mut pieces);
                    if !store.allows_points(count) {
                        ok = false;
                        break;
                    }
                }
                if ok {
                    paint(&mut pixels, width, &mut coverage, &pieces, Rule::NonZero, stroke_ink, &mut store);
                }
                lines.clear();
            }
        }
        if store.is_full {
            return Err(Error::Refused);
        }
    }

    Ok(MonochromeImage { width, height, pixels, work: store.work })
}

pub fn render_monochrome(
    data: &[u8],
    options: &MonochromeOptions,
    slot_images: &[SlotImage<'_>],
) -> Result<MonochromeImage, Error> {
    let picture = if options.hides_slots {
        Picture::read_without_slots(data, options.memory_limit)?
    } else {
        Picture::read(data, options.memory_limit)?
    };
    let size = if options.use_picture_size_when_zero && options.size[0] == 0.0 && options.size[1] == 0.0 {
        [f64::from(picture.width), f64::from(picture.height)]
    } else {
        options.size
    };
    let (width, height, byte_count) = canvas_dimensions(size, options.scale)?;
    let mut pixels = Vec::with_capacity(byte_count + 17);
    pixels.resize(byte_count, 0);
    let mut coverage: Coverage<LINES> = Coverage::new(width, height);
    let mut store = Store::new(options.most_work);
    let mut place = Place { x: 0.0, y: height as f64, across: options.scale, down: -options.scale };
    let mut lines = Lines::new();
    let mut pieces = Contours::new();

    if let Some(bg) = options.background {
        let alpha = clamp_unit(bg[3]);
        let ink = [bg[2] * alpha, bg[1] * alpha, bg[0] * alpha, alpha];
        paint_background(&mut pixels, width, &mut coverage, &place, size, ink, &mut lines, &mut store);
    }

    if options.is_upright {
        place.translate(0.0, size[1]);
        place.scale(1.0, -1.0);
    }

    fit_picture(&mut place, size, f64::from(picture.width), f64::from(picture.height));

    let fg = options.foreground;
    for shape in &picture.shapes {
        if store.is_full {
            break;
        }
        let paths = &picture.paths[shape.paths.clone()];
        let ink = |opacity: f32| {
            let alpha = clamp_unit(opacity);
            [fg[2] * alpha, fg[1] * alpha, fg[0] * alpha, alpha]
        };
        if shape.has_fill {
            lines.clear();
            let mut is_open = true;
            for path in paths {
                trace_path(&picture.points, path, &place, &mut lines, &mut store);
                if path.is_closed
                    && is_open
                    && let Some(first_path) = paths.first()
                {
                    is_open = false;
                    let start = &picture.points[first_path.points.clone()];
                    if start.len() >= 2 && store.allows_points(1) {
                        lines.line(place.point(f64::from(start[0]), f64::from(start[1])), false);
                    }
                }
            }
            let rule = if shape.is_even_odd { Rule::EvenOdd } else { Rule::NonZero };
            paint(&mut pixels, width, &mut coverage, lines.contours(), rule, ink(shape.fill_opacity), &mut store);
        }
        if shape.has_stroke {
            let stroke = Stroke::new(
                f64::from(shape.stroke_width) * place.across.abs(),
                f64::from(shape.miter_limit),
                Cap::from(i32::from(shape.cap)),
                Join::from(i32::from(shape.join)),
                TOLERANCE,
            );
            for path in paths {
                lines.clear();
                trace_path(&picture.points, path, &place, &mut lines, &mut store);
                if path.is_closed {
                    lines.close();
                }
                pieces.clear();
                let mut ok = true;
                for line in lines.iter() {
                    let count = stroke.outline(line, store.left() / WORK_OF_A_POINT, &mut pieces);
                    if !store.allows_points(count) {
                        ok = false;
                        break;
                    }
                }
                if ok {
                    paint(
                        &mut pixels,
                        width,
                        &mut coverage,
                        &pieces,
                        Rule::NonZero,
                        ink(shape.stroke_opacity),
                        &mut store,
                    );
                }
            }
        }
    }

    if !slot_images.is_empty() && !picture.slots.is_empty() && !store.is_full {
        let neat = neat_slot(picture.slots.len(), options.text_hash);
        let mut rng = Rng::new(options.seed);
        for (index, &slot) in picture.slots.iter().enumerate() {
            if index == neat {
                continue;
            }
            if store.is_full {
                break;
            }
            let item = &slot_images[rng.pick(slot_images.len())];
            let steps = (rng.next_u64() % 6001) as i64 - 3000;
            let angle = std::f64::consts::PI * (steps as f64) / 18000.0;
            stamp(&mut pixels, width, height, &place, item, slot, angle, &mut store);
        }
    }

    if store.is_full {
        Err(Error::Refused)
    } else {
        Ok(MonochromeImage { width, height, pixels, work: store.work })
    }
}

fn clamp_unit(value: f32) -> f32 {
    if value > 0.0 {
        if value < 1.0 { value } else { 1.0 }
    } else {
        0.0
    }
}

fn trace_path(points: &[f32], path: &Path, place: &Place, lines: &mut Lines, store: &mut Store) {
    let coords = &points[path.points.clone()];
    if coords.len() < 2 {
        return;
    }
    let p0 = place.point(f64::from(coords[0]), f64::from(coords[1]));
    if store.allows_points(1) {
        lines.start(p0);
    }
    for curve in coords[2..].chunks_exact(6) {
        let c1 = place.point(f64::from(curve[0]), f64::from(curve[1]));
        let c2 = place.point(f64::from(curve[2]), f64::from(curve[3]));
        let end = place.point(f64::from(curve[4]), f64::from(curve[5]));
        if lines.is_empty() && store.allows_points(1) {
            lines.start(c1);
        }
        let Some(start) = lines.end() else { continue };
        let bend = Bend::new(start, c1, c2, end, TOLERANCE);
        if store.allows_points(bend.parts()) {
            lines.curve(&bend);
        }
    }
}

fn paint(
    pixels: &mut [u8],
    width: usize,
    coverage: &mut Coverage<LINES>,
    polygons: &Contours,
    rule: Rule,
    ink_color: [f32; 4],
    store: &mut Store,
) {
    if !(ink_color[3] > 0.0) || store.is_full {
        return;
    }
    let count = coverage.take(polygons, rule);
    if !store.allows(count) {
        return;
    }
    let ink = Ink::new(ink_color);
    let mut rows = coverage.rows();
    while let Some(row) = rows.next_row() {
        if !store.allows(1 + row.columns().len() / PIXELS_PER_WORK) {
            return;
        }
        let start = row.row * width * 4;
        ink.paint(&row, &mut pixels[start..start + width * 4]);
    }
}

#[allow(clippy::too_many_arguments)]
fn stamp(
    pixels: &mut [u8],
    width: usize,
    height: usize,
    place: &Place,
    image: &SlotImage<'_>,
    slot: Slot,
    angle: f64,
    store: &mut Store,
) {
    if image.width == 0 || image.height == 0 || image.pixels.len() < image.width.saturating_mul(image.height).saturating_mul(4) {
        return;
    }
    let iw = image.width as f64;
    let ih = image.height as f64;
    let fit = (slot.width / iw).min(slot.height / ih);
    let sx = iw * fit;
    let sy = ih * fit;
    if !(sx > 0.0 && sy > 0.0 && sx.is_finite() && sy.is_finite()) {
        return;
    }
    let start = place.point(slot.x, slot.y);
    let end = place.point(slot.x + slot.width, slot.y + slot.height);
    if start[0].is_nan() || start[1].is_nan() || end[0].is_nan() || end[1].is_nan() {
        return;
    }
    let left = start[0].min(end[0]);
    let right = start[0].max(end[0]);
    let top = start[1].min(end[1]);
    let bottom = start[1].max(end[1]);
    let wf = width as f64;
    let hf = height as f64;
    if !(left < wf && right > 0.0 && top < hf && bottom > 0.0) {
        return;
    }
    let raw_step = 1.0 / (place.across.abs() * fit);
    let step = if raw_step.is_finite() { raw_step } else { 1.0 };
    let samples = step.ceil().clamp(1.0, 16.0) as usize;
    let row_start = top.max(0.0) as usize;
    let row_end = bottom.min(hf).ceil() as usize;
    let col_start = left.max(0.0) as usize;
    let col_end = right.min(wf).ceil() as usize;
    if row_start >= row_end || col_start >= col_end {
        return;
    }
    let work_pixels = (row_end - row_start)
        .saturating_mul(col_end - col_start)
        .saturating_mul(samples)
        .saturating_mul(samples);
    if !store.allows(1 + work_pixels / PIXELS_PER_WORK) {
        return;
    }
    let mid_x = slot.x + slot.width * 0.5;
    let mid_y = slot.y + slot.height * 0.5;
    let sine = angle.sin();
    let cosine = angle.cos();
    let inv_across = 1.0 / place.across;
    let inv_down = 1.0 / place.down;
    let inv_sx = 1.0 / sx;
    let inv_sy = 1.0 / sy;
    let inv_samples_sq = 1.0f32 / ((samples * samples) as f32);
    let half = samples as f64 * 0.5;
    let stride = step / samples as f64;
    let mut offsets = [0.0f64; 16];
    for (i, slot_offset) in offsets[..samples].iter_mut().enumerate() {
        *slot_offset = (i as f64 + 0.5 - half) * stride;
    }
    let offsets = &offsets[..samples];
    for row in row_start..row_end {
        let high = bottom.min((row + 1) as f64) - top.max(row as f64);
        let y = (row as f64 + 0.5 - place.y) * inv_down - mid_y;
        let row_offset = row * width;
        for col in col_start..col_end {
            let cover = (high * (right.min((col + 1) as f64) - left.max(col as f64))) as f32;
            let x = (col as f64 + 0.5 - place.x) * inv_across - mid_x;
            let u = (cosine * x + sine * y) * inv_sx + 0.5;
            let v = (cosine * y - sine * x) * inv_sy + 0.5;
            if image.is_pattern {
                let alpha = sample_slot_alpha(image, u, v, offsets, inv_samples_sq) * cover;
                if alpha > 0.0 {
                    let idx = (row_offset + col) * 4;
                    blend_pixel([0.0, 0.0, 0.0, alpha], &mut pixels[idx..idx + 4]);
                }
            } else {
                let mut color = sample_slot(image, u, v, offsets, inv_samples_sq);
                for channel in &mut color {
                    *channel *= cover;
                }
                if color[3] > 0.0 {
                    let idx = (row_offset + col) * 4;
                    blend_pixel(color, &mut pixels[idx..idx + 4]);
                }
            }
        }
    }
}

const BYTE_TO_UNIT: [f32; 256] = {
    let mut table = [0.0; 256];
    let mut i = 0;
    while i < 256 {
        table[i] = i as f32 * (1.0 / 255.0);
        i += 1;
    }
    table
};

#[inline(always)]
fn bilinear_rgba(a: [u8; 8], b: [u8; 8], fx: f32, inv_fx: f32, fy: f32, inv_fy: f32) -> [f32; 4] {
    let mut out = [0.0f32; 4];
    for i in 0..4 {
        let p00 = BYTE_TO_UNIT[usize::from(a[i])];
        let p10 = BYTE_TO_UNIT[usize::from(a[i + 4])];
        let p01 = BYTE_TO_UNIT[usize::from(b[i])];
        let p11 = BYTE_TO_UNIT[usize::from(b[i + 4])];
        let upper = p00 * inv_fx + p10 * fx;
        let lower = p01 * inv_fx + p11 * fx;
        out[i] = upper * inv_fy + lower * fy;
    }
    out
}

fn sample_slot_alpha(image: &SlotImage<'_>, u: f64, v: f64, offsets: &[f64], inv_samples_sq: f32) -> f32 {
    let samples = offsets.len();
    let iw = image.width as f64;
    let ih = image.height as f64;
    let base_u = u * iw;
    let base_v = v * ih;
    if samples == 1 {
        return smooth_sample_alpha(image, (base_u + offsets[0]) - 0.5, (base_v + offsets[0]) - 0.5) * inv_samples_sq;
    }
    let first_sx = (base_u + offsets[0]) - 0.5;
    let last_sx = (base_u + offsets[samples - 1]) - 0.5;
    let wi = image.width;
    let hi = image.height;
    let row_bytes = wi * 4;
    let x_inside = wi >= 2 && first_sx >= 0.0 && last_sx < (wi - 1) as f64;
    let mut sum = 0.0f32;
    let mut cols = [(0usize, 0.0f32, 0.0f32); 16];
    if x_inside {
        for (dst, &off) in cols[..samples].iter_mut().zip(offsets) {
            let sx = (base_u + off) - 0.5;
            let left = sx.floor();
            let fx = (sx - left) as f32;
            *dst = (left as usize * 4 + 3, fx, 1.0 - fx);
        }
    }
    let cols = &cols[..samples];
    for &sy_off in offsets {
        let sy = (base_v + sy_off) - 0.5;
        if !(sy > -1.0 && sy < ih) {
            continue;
        }
        let top = sy.floor();
        let row_idx = top as isize;
        if x_inside && hi >= 2 && row_idx >= 0 && (row_idx as usize) + 1 < hi {
            let fy = (sy - top) as f32;
            let inv_fy = 1.0 - fy;
            let base0 = row_idx as usize * row_bytes;
            let row0 = &image.pixels[base0..base0 + row_bytes];
            let row1 = &image.pixels[base0 + row_bytes..base0 + row_bytes * 2];
            for &(off, fx, inv_fx) in cols {
                let p00 = BYTE_TO_UNIT[usize::from(row0[off])];
                let p10 = BYTE_TO_UNIT[usize::from(row0[off + 4])];
                let p01 = BYTE_TO_UNIT[usize::from(row1[off])];
                let p11 = BYTE_TO_UNIT[usize::from(row1[off + 4])];
                let upper = p00 * inv_fx + p10 * fx;
                let lower = p01 * inv_fx + p11 * fx;
                sum += upper * inv_fy + lower * fy;
            }
        } else {
            for &sx_off in offsets {
                sum += smooth_sample_alpha(image, (base_u + sx_off) - 0.5, sy);
            }
        }
    }
    sum * inv_samples_sq
}

fn smooth_sample_alpha(image: &SlotImage<'_>, x: f64, y: f64) -> f32 {
    if !(x > -1.0 && y > -1.0 && x < image.width as f64 && y < image.height as f64) {
        return 0.0;
    }
    let left = x.floor();
    let top = y.floor();
    let fx = (x - left) as f32;
    let fy = (y - top) as f32;
    let col = left as isize;
    let row = top as isize;
    let p00 = slot_alpha(image, col, row);
    let p10 = slot_alpha(image, col + 1, row);
    let p01 = slot_alpha(image, col, row + 1);
    let p11 = slot_alpha(image, col + 1, row + 1);
    let upper = p00 * (1.0 - fx) + p10 * fx;
    let lower = p01 * (1.0 - fx) + p11 * fx;
    upper * (1.0 - fy) + lower * fy
}

fn slot_alpha(image: &SlotImage<'_>, x: isize, y: isize) -> f32 {
    if x < 0 || y < 0 || x >= image.width as isize || y >= image.height as isize {
        return 0.0;
    }
    BYTE_TO_UNIT[usize::from(image.pixels[(y as usize * image.width + x as usize) * 4 + 3])]
}

fn sample_slot(image: &SlotImage<'_>, u: f64, v: f64, offsets: &[f64], inv_samples_sq: f32) -> [f32; 4] {
    let samples = offsets.len();
    let iw = image.width as f64;
    let ih = image.height as f64;
    let base_u = u * iw;
    let base_v = v * ih;
    if samples == 1 {
        let mut c = smooth_sample(image, (base_u + offsets[0]) - 0.5, (base_v + offsets[0]) - 0.5);
        for channel in &mut c {
            *channel *= inv_samples_sq;
        }
        return c;
    }
    let first_sx = (base_u + offsets[0]) - 0.5;
    let last_sx = (base_u + offsets[samples - 1]) - 0.5;
    let wi = image.width;
    let hi = image.height;
    let row_bytes = wi * 4;
    let x_inside = wi >= 2 && first_sx >= 0.0 && last_sx < (wi - 1) as f64;
    let mut sum = [0.0f32; 4];
    let mut cols = [(0usize, 0.0f32, 0.0f32); 16];
    if x_inside {
        for (dst, &off) in cols[..samples].iter_mut().zip(offsets) {
            let sx = (base_u + off) - 0.5;
            let left = sx.floor();
            let fx = (sx - left) as f32;
            *dst = (left as usize * 4, fx, 1.0 - fx);
        }
    }
    let cols = &cols[..samples];
    for &sy_off in offsets {
        let sy = (base_v + sy_off) - 0.5;
        if !(sy > -1.0 && sy < ih) {
            continue;
        }
        let top = sy.floor();
        let row_idx = top as isize;
        if x_inside && hi >= 2 && row_idx >= 0 && (row_idx as usize) + 1 < hi {
            let fy = (sy - top) as f32;
            let inv_fy = 1.0 - fy;
            let base0 = row_idx as usize * row_bytes;
            let row0 = &image.pixels[base0..base0 + row_bytes];
            let row1 = &image.pixels[base0 + row_bytes..base0 + row_bytes * 2];
            for &(off, fx, inv_fx) in cols {
                let a: [u8; 8] = row0[off..off + 8].try_into().unwrap();
                let b: [u8; 8] = row1[off..off + 8].try_into().unwrap();
                let c = bilinear_rgba(a, b, fx, inv_fx, fy, inv_fy);
                for i in 0..4 {
                    sum[i] += c[i];
                }
            }
        } else {
            for &sx_off in offsets {
                let c = smooth_sample(image, (base_u + sx_off) - 0.5, sy);
                for i in 0..4 {
                    sum[i] += c[i];
                }
            }
        }
    }
    for channel in &mut sum {
        *channel *= inv_samples_sq;
    }
    sum
}

fn smooth_sample(image: &SlotImage<'_>, x: f64, y: f64) -> [f32; 4] {
    if !(x > -1.0 && y > -1.0 && x < image.width as f64 && y < image.height as f64) {
        return [0.0; 4];
    }
    let left = x.floor();
    let top = y.floor();
    let fx = (x - left) as f32;
    let fy = (y - top) as f32;
    let col = left as isize;
    let row = top as isize;
    if image.width >= 2
        && image.height >= 2
        && col >= 0
        && row >= 0
        && (col as usize) + 1 < image.width
        && (row as usize) + 1 < image.height
    {
        let row_bytes = image.width * 4;
        let base0 = row as usize * row_bytes + col as usize * 4;
        let a: [u8; 8] = image.pixels[base0..base0 + 8].try_into().unwrap();
        let b: [u8; 8] = image.pixels[base0 + row_bytes..base0 + row_bytes + 8].try_into().unwrap();
        return bilinear_rgba(a, b, fx, 1.0 - fx, fy, 1.0 - fy);
    }
    let p00 = slot_pixel(image, col, row);
    let p10 = slot_pixel(image, col + 1, row);
    let p01 = slot_pixel(image, col, row + 1);
    let p11 = slot_pixel(image, col + 1, row + 1);
    let mut out = [0.0f32; 4];
    for i in 0..4 {
        let upper = p00[i] * (1.0 - fx) + p10[i] * fx;
        let lower = p01[i] * (1.0 - fx) + p11[i] * fx;
        out[i] = upper * (1.0 - fy) + lower * fy;
    }
    out
}

fn slot_pixel(image: &SlotImage<'_>, x: isize, y: isize) -> [f32; 4] {
    if x < 0 || y < 0 || x >= image.width as isize || y >= image.height as isize {
        return [0.0; 4];
    }
    let start = (y as usize * image.width + x as usize) * 4;
    [
        BYTE_TO_UNIT[usize::from(image.pixels[start])],
        BYTE_TO_UNIT[usize::from(image.pixels[start + 1])],
        BYTE_TO_UNIT[usize::from(image.pixels[start + 2])],
        BYTE_TO_UNIT[usize::from(image.pixels[start + 3])],
    ]
}

fn blend_pixel(ink: [f32; 4], pixel: &mut [u8]) {
    let rest = 1.0 - ink[3];
    for channel in 0..4 {
        let value = (ink[channel] * 255.0 + f32::from(pixel[channel]) * rest).round();
        let clamped = if value > 0.0 {
            if value < 255.0 { value } else { 255.0 }
        } else {
            0.0
        };
        pixel[channel] = clamped as u8;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ref_pixel(image: &SlotImage<'_>, x: isize, y: isize) -> [f32; 4] {
        if x < 0 || y < 0 || x >= image.width as isize || y >= image.height as isize {
            return [0.0; 4];
        }
        let start = (y as usize * image.width + x as usize) * 4;
        const INV: f32 = 1.0 / 255.0;
        [
            f32::from(image.pixels[start]) * INV,
            f32::from(image.pixels[start + 1]) * INV,
            f32::from(image.pixels[start + 2]) * INV,
            f32::from(image.pixels[start + 3]) * INV,
        ]
    }

    fn ref_smooth(image: &SlotImage<'_>, x: f64, y: f64) -> [f32; 4] {
        if !(x > -1.0 && y > -1.0 && x < image.width as f64 && y < image.height as f64) {
            return [0.0; 4];
        }
        let left = x.floor();
        let top = y.floor();
        let fx = (x - left) as f32;
        let fy = (y - top) as f32;
        let col = left as isize;
        let row = top as isize;
        let p00 = ref_pixel(image, col, row);
        let p10 = ref_pixel(image, col + 1, row);
        let p01 = ref_pixel(image, col, row + 1);
        let p11 = ref_pixel(image, col + 1, row + 1);
        let mut out = [0.0f32; 4];
        for i in 0..4 {
            let upper = p00[i] * (1.0 - fx) + p10[i] * fx;
            let lower = p01[i] * (1.0 - fx) + p11[i] * fx;
            out[i] = upper * (1.0 - fy) + lower * fy;
        }
        out
    }

    #[test]
    fn fast_slot_sampling_matches_reference_bit_for_bit() {
        let mut seed = 1337u32;
        let mut next = || {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 24) as u8
        };
        for &(w, h) in &[(1, 1), (1, 4), (4, 1), (2, 2), (3, 5), (8, 8)] {
            let pixels: Vec<u8> = (0..w * h * 4).map(|_| next()).collect();
            let image = SlotImage { width: w, height: h, is_pattern: false, pixels: &pixels };
            let iw = w as f64;
            let ih = h as f64;
            for &samples in &[1usize, 2, 3, 6, 16] {
                let inv_sq = 1.0f32 / ((samples * samples) as f32);
                let half = samples as f64 * 0.5;
                for &step in &[0.0f64, 0.5, 1.0, 2.7, 6.0] {
                    let stride = step / samples as f64;
                    let mut offsets = [0.0f64; 16];
                    for (i, slot) in offsets[..samples].iter_mut().enumerate() {
                        *slot = (i as f64 + 0.5 - half) * stride;
                    }
                    let offs = &offsets[..samples];
                    for &u in &[-0.5, 0.0, 0.13, 0.5, 0.87, 1.0, 1.5, f64::NAN] {
                        for &v in &[-0.5, 0.0, 0.21, 0.5, 0.79, 1.0, 1.5, f64::NAN] {
                            let mut ref_rgba = [0.0f32; 4];
                            let mut ref_a = 0.0f32;
                            for row in 0..samples {
                                let sy = v * ih + (row as f64 + 0.5 - half) * stride - 0.5;
                                for col in 0..samples {
                                    let sx = u * iw + (col as f64 + 0.5 - half) * stride - 0.5;
                                    let c = ref_smooth(&image, sx, sy);
                                    for i in 0..4 {
                                        ref_rgba[i] += c[i];
                                    }
                                    ref_a += c[3];
                                }
                            }
                            for channel in &mut ref_rgba {
                                *channel *= inv_sq;
                            }
                            ref_a *= inv_sq;
                            let got_rgba = sample_slot(&image, u, v, offs, inv_sq);
                            let got_a = sample_slot_alpha(&image, u, v, offs, inv_sq);
                            assert_eq!(got_rgba.map(f32::to_bits), ref_rgba.map(f32::to_bits));
                            assert_eq!(got_a.to_bits(), ref_a.to_bits());
                        }
                    }
                }
            }
        }
    }
}
