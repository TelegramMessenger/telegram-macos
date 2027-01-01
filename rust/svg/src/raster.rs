use crate::memory::Error;
use crate::picture::{Path, Picture, Slot, neat_slot};
use path_raster::{Bend, Cap, Contours, Coverage, Ink, Join, Lines, Point, Rule, Stroke};

const LONGEST_SIDE: f64 = 16384.0;
const MOST_PIXELS: f64 = 16_777_216.0;
const TOLERANCE: f64 = 0.04;
const WORK_OF_A_POINT: usize = 16;
const PIXELS_PER_WORK: usize = 16;
const LINES: usize = 16;

pub const DEFAULT_MOST_WORK: usize = 1 << 24;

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
        Self { most_work, work: 0, is_full: false }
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
    let scale = options.scale;
    let width_f = (size[0] * scale).ceil();
    let height_f = (size[1] * scale).ceil();
    if !(scale.is_finite()
        && scale > 0.0
        && width_f.is_finite()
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
    let byte_count = width * height * 4;
    let mut pixels = Vec::with_capacity(byte_count + 17);
    pixels.resize(byte_count, 0);
    let mut coverage: Coverage<LINES> = Coverage::new(width, height);
    let mut store = Store::new(options.most_work);
    let mut place = Place { x: 0.0, y: height_f, across: scale, down: -scale };
    let mut lines = Lines::new();
    let mut pieces = Contours::new();

    if let Some(bg) = options.background {
        let alpha = clamp_unit(bg[3]);
        let ink = [bg[2] * alpha, bg[1] * alpha, bg[0] * alpha, alpha];
        lines.clear();
        if store.allows_points(1) {
            lines.start(place.point(0.0, 0.0));
        }
        for [x, y] in [[size[0], 0.0], [size[0], size[1]], [0.0, size[1]]] {
            if store.allows_points(1) {
                lines.line(place.point(x, y), false);
            }
        }
        paint(&mut pixels, width, &mut coverage, lines.contours(), Rule::NonZero, ink, &mut store);
    }

    if options.is_upright {
        place.translate(0.0, size[1]);
        place.scale(1.0, -1.0);
    }

    let pw = f64::from(picture.width);
    let ph = f64::from(picture.height);
    let fit = (size[0] / pw.max(1.0)).max(size[1] / ph.max(1.0));
    place.scale(fit, fit);
    place.translate(
        (size[0] - (pw * fit).floor()) / (2.0 * fit),
        (size[1] - (ph * fit).floor()) / (2.0 * fit),
    );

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
                let alpha = sample_slot_alpha(image, u, v, samples, step, inv_samples_sq) * cover;
                if alpha > 0.0 {
                    let idx = (row_offset + col) * 4;
                    blend_pixel([0.0, 0.0, 0.0, alpha], &mut pixels[idx..idx + 4]);
                }
            } else {
                let mut color = sample_slot(image, u, v, samples, step, inv_samples_sq);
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

fn sample_slot_alpha(image: &SlotImage<'_>, u: f64, v: f64, samples: usize, step: f64, inv_samples_sq: f32) -> f32 {
    let mut sum = 0.0f32;
    let iw = image.width as f64;
    let ih = image.height as f64;
    let half = samples as f64 * 0.5;
    let stride = step / samples as f64;
    for row in 0..samples {
        let sy = v * ih + (row as f64 + 0.5 - half) * stride - 0.5;
        for col in 0..samples {
            let sx = u * iw + (col as f64 + 0.5 - half) * stride - 0.5;
            sum += smooth_sample_alpha(image, sx, sy);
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
    f32::from(image.pixels[(y as usize * image.width + x as usize) * 4 + 3]) * (1.0 / 255.0)
}

fn sample_slot(image: &SlotImage<'_>, u: f64, v: f64, samples: usize, step: f64, inv_samples_sq: f32) -> [f32; 4] {
    let mut sum = [0.0f32; 4];
    let iw = image.width as f64;
    let ih = image.height as f64;
    let half = samples as f64 * 0.5;
    let stride = step / samples as f64;
    for row in 0..samples {
        let sy = v * ih + (row as f64 + 0.5 - half) * stride - 0.5;
        for col in 0..samples {
            let sx = u * iw + (col as f64 + 0.5 - half) * stride - 0.5;
            let c = smooth_sample(image, sx, sy);
            for i in 0..4 {
                sum[i] += c[i];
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
    const INV: f32 = 1.0 / 255.0;
    [
        f32::from(image.pixels[start]) * INV,
        f32::from(image.pixels[start + 1]) * INV,
        f32::from(image.pixels[start + 2]) * INV,
        f32::from(image.pixels[start + 3]) * INV,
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
