use std::ops::Range;

use crate::geometry::{Area, Canvas, CornerRow, clamped};
use crate::{COLOR_STOPS, Ellipse, Gradient, Pattern};

const STEPS: usize = 1024;
const BLOCK: usize = 4;
const TABLE: usize = 2 * STEPS;
const PER_STOP: usize = STEPS / (COLOR_STOPS - 1);
const MIRROR_LIMIT: f32 = 4_194_304.0;
const BYTES: u32 = 256;

type Pixel = [u8; 4];
type Color = [f32; 4];

type Table<T> = Box<[T; TABLE]>;

fn table<T: Copy + Default>(entry: impl Fn(usize) -> T) -> Table<T> {
    let mut table = Vec::with_capacity(TABLE);
    table.extend((0..=STEPS).map(entry));
    table.resize(TABLE, T::default());
    table.into_boxed_slice().try_into().unwrap_or_else(|_| unreachable!())
}

fn color(rgb: [f64; 3], alpha: f64) -> Color {
    [rgb[2], rgb[1], rgb[0], 1.0].map(|channel| (channel * alpha * 255.0) as f32)
}

fn whole<const VALUES: u32>(value: f32) -> u32 {
    let shift = f32::MANTISSA_DIGITS - 1 - VALUES.ilog2();
    let limit = (VALUES as f32).next_down();
    ((value + limit).to_bits() >> shift) % VALUES
}

fn pack(color: Color) -> Pixel {
    color.map(|channel| whole::<BYTES>(channel + 0.5) as u8)
}

fn mix(pixel: &Pixel, color: &Color, coverage: f32) -> Color {
    let color = color.map(|channel| channel * coverage);
    let rest = 1.0 - color[3] / 255.0;
    std::array::from_fn(|channel| color[channel] + f32::from(pixel[channel]) * rest)
}

pub struct Field {
    pub area: Area,
    center: [f32; 2],
    slope: [f32; 2],
    distances: Vec<f32>,
}

impl Field {
    fn new(ellipse: &Ellipse, area: Area, canvas: &Canvas) -> Self {
        let center = ellipse.center.map(|value| (value * canvas.scale) as f32);
        let slope = ellipse.radii.map(|value| 1.0 / (value * canvas.scale) as f32);
        let distances = (0..canvas.width).map(|column| ((column as f32 + 0.5 - center[0]) * slope[0]).powi(2)).collect();
        Self { area, center, slope, distances }
    }

    pub fn square(&self, row: usize) -> f32 {
        ((row as f32 + 0.5 - self.center[1]) * self.slope[1]).powi(2)
    }
}

fn fill_steps(steps: &mut [u32], distances: &[f32], square: f32) {
    for (slot, distance) in steps.iter_mut().zip(distances) {
        *slot = step(*distance, square);
    }
}

fn fill_steps_inside(steps: &mut [u32], distances: &[f32], square: f32) {
    for (slot, &distance) in steps.iter_mut().zip(distances) {
        *slot = whole::<{ TABLE as u32 }>((distance + square).sqrt() * STEPS as f32 + 0.5);
    }
}

fn step(distance: f32, square: f32) -> u32 {
    let length = (distance + square).sqrt();
    let inside = if length < 1.0 { length } else { 1.0 };
    whole::<{ TABLE as u32 }>(inside * STEPS as f32 + 0.5)
}

pub struct Fill {
    area: Area,
    color: Color,
}

impl Fill {
    pub fn new(rgb: [f64; 3], canvas: &Canvas) -> Self {
        Self { area: Area::new(&canvas.bounds, canvas), color: color(rgb, 1.0) }
    }
}

pub struct Radial {
    field: Field,
    colors: [[f64; 3]; COLOR_STOPS],
    table: Table<Pixel>,
    mirror: Option<usize>,
}

impl Radial {
    pub fn new(gradient: &Gradient, canvas: &Canvas) -> Self {
        let field = Field::new(&gradient.ellipse, Area::new(&gradient.clip, canvas), canvas);
        let twice = field.center[1] * 2.0;
        let mirror = ((1.0..MIRROR_LIMIT).contains(&twice) && twice.fract() == 0.0).then(|| twice as usize - 1);
        let colors = gradient.colors;
        let table = table(|step| pack(Self::sample(&colors, step)));
        Self { field, colors, table, mirror }
    }

    fn sample(colors: &[[f64; 3]; COLOR_STOPS], step: usize) -> Color {
        let stop = (step / PER_STOP).min(COLOR_STOPS - 2);
        let part = (step - stop * PER_STOP) as f64 / PER_STOP as f64;
        let mut rgb = colors[stop];
        for channel in 0..3 {
            rgb[channel] += (colors[stop + 1][channel] - colors[stop][channel]) * part;
        }
        color(rgb, 1.0)
    }

    fn line(&self, pixels: &mut [Pixel], start: usize, square: f32, steps: &mut [u32]) {
        let edge = self.table[STEPS];
        if !(square < 1.0) || pixels.is_empty() {
            pixels.fill(edge);
            return;
        }
        let distances = &self.field.distances[start..start + pixels.len()];
        if self.field.slope[0].is_finite() && self.field.center[0].is_finite() {
            let last = distances.len() - 1;
            if distances[0] + square < 1.0 && distances[last] + square < 1.0 {
                let steps = &mut steps[..distances.len()];
                fill_steps_inside(steps, distances, square);
                for (pixel, &step) in pixels.iter_mut().zip(steps.iter()) {
                    *pixel = self.table[step as usize % TABLE];
                }
                return;
            }
            let max_col = self.field.distances.len() - 1;
            let mid_abs = (self.field.center[0] - 0.5).round().clamp(0.0, max_col as f32) as usize;
            let mut mid = mid_abs.saturating_sub(start).min(last);
            if mid < last && distances[mid + 1] < distances[mid] {
                mid += 1;
            }
            if !(distances[mid] + square < 1.0) {
                pixels.fill(edge);
                return;
            }
            let left = if distances[0] + square < 1.0 {
                0
            } else {
                distances[..mid].partition_point(|&distance| !(distance + square < 1.0))
            };
            let right = if distances[last] + square < 1.0 {
                distances.len()
            } else {
                mid + distances[mid..].partition_point(|&distance| distance + square < 1.0)
            };
            pixels[..left].fill(edge);
            pixels[right..].fill(edge);
            let steps = &mut steps[..right - left];
            fill_steps_inside(steps, &distances[left..right], square);
            for (pixel, &step) in pixels[left..right].iter_mut().zip(steps.iter()) {
                *pixel = self.table[step as usize % TABLE];
            }
        } else {
            let steps = &mut steps[..pixels.len()];
            fill_steps(steps, distances, square);
            for (pixel, &step) in pixels.iter_mut().zip(steps.iter()) {
                *pixel = self.table[step as usize % TABLE];
            }
        }
    }
}

fn paint_edges(
    pixels: &mut [Pixel],
    area: &Area,
    vertical: f32,
    solid: &Range<usize>,
    corners: &CornerRow,
    color: impl Fn(usize) -> Color,
) {
    for column in (area.columns.start.max(corners.touched.start)..solid.start).chain(solid.end..area.columns.end.min(corners.touched.end)) {
        let coverage = vertical * corners.coverage(column) * area.horizontal(column);
        if coverage > 0.0 {
            pixels[column] = pack(mix(&pixels[column], &color(column), coverage));
        }
    }
}

pub fn background(bgra: &mut [u8], bytes_per_row: usize, canvas: &Canvas, fill: Option<&Fill>, radial: Option<&Radial>) {
    let mut steps = vec![0; canvas.width];
    for row in 0..canvas.height {
        let corners = canvas.corners.row(row);
        let radial =
            radial.filter(|radial| radial.field.area.rows.contains(&row)).map(|radial| (radial, radial.field.area.row(row, &corners)));
        let (before, line) = bgra.split_at_mut(row * bytes_per_row);
        let (pixels, _) = line[..canvas.width * 4].as_chunks_mut::<4>();
        if let Some(fill) = fill.filter(|fill| fill.area.rows.contains(&row)) {
            let part = fill.area.row(row, &corners);
            paint_edges(pixels, &fill.area, part.vertical, &part.solid, &corners, |_| fill.color);
            let covered = clamped(&radial.as_ref().map_or(0..0, |(_, part)| part.solid.clone()), &part.solid);
            let pixel = pack(fill.color);
            pixels[part.solid.start..covered.start].fill(pixel);
            pixels[covered.end..part.solid.end].fill(pixel);
        }
        let Some((radial, part)) = radial else { continue };
        let square = radial.field.square(row);
        paint_edges(pixels, &radial.field.area, part.vertical, &part.solid, &corners, |column| {
            Radial::sample(&radial.colors, step(radial.field.distances[column], square) as usize)
        });
        let source =
            radial.mirror.and_then(|sum| sum.checked_sub(row)).filter(|source| *source < row && radial.field.area.rows.contains(source));
        if let Some(source) = source {
            let above = radial.field.area.row(source, &canvas.corners.row(source)).solid;
            if above.start <= part.solid.start && above.end >= part.solid.end {
                let (above, _) = before[source * bytes_per_row..][..canvas.width * 4].as_chunks::<4>();
                pixels[part.solid.clone()].copy_from_slice(&above[part.solid]);
                continue;
            }
        }
        let start = part.solid.start;
        radial.line(&mut pixels[part.solid], start, square, &mut steps);
    }
}

pub struct Tint {
    pub field: Field,
    table: Table<Color>,
}

impl Tint {
    pub fn new(pattern: &Pattern, canvas: &Canvas) -> Self {
        let alpha = pattern.color_alpha;
        let table = table(|step| color(pattern.color, alpha - alpha * step as f64 / STEPS as f64));
        Self { field: Field::new(&pattern.ellipse, Area::new(&pattern.clip, canvas), canvas), table }
    }

    pub fn blend(&self, pixels: &mut [Pixel], start: usize, square: f32, coverage: &[f32], steps: &mut Vec<u32>) {
        if !(square < 1.0) {
            let edge = &self.table[STEPS];
            let (pixel_blocks, pixel_rest) = pixels.as_chunks_mut::<BLOCK>();
            let (coverage_blocks, coverage_rest) = coverage.as_chunks::<BLOCK>();
            for (pixels, coverage) in pixel_blocks.iter_mut().zip(coverage_blocks) {
                if *coverage == [0.0; BLOCK] {
                    continue;
                }
                let mixed: [Color; BLOCK] = std::array::from_fn(|index| mix(&pixels[index], edge, coverage[index]));
                *pixels = mixed.map(pack);
            }
            for (pixel, &coverage) in pixel_rest.iter_mut().zip(coverage_rest) {
                if coverage > 0.0 {
                    *pixel = pack(mix(pixel, edge, coverage));
                }
            }
            return;
        }
        steps.resize(pixels.len(), 0);
        fill_steps(steps, &self.field.distances[start..], square);
        let (pixel_blocks, pixel_rest) = pixels.as_chunks_mut::<BLOCK>();
        let (step_blocks, step_rest) = steps.as_chunks::<BLOCK>();
        let (coverage_blocks, coverage_rest) = coverage.as_chunks::<BLOCK>();
        let mix_step = |pixel: &Pixel, step: u32, coverage: f32| mix(pixel, &self.table[step as usize % TABLE], coverage);
        for ((pixels, steps), coverage) in pixel_blocks.iter_mut().zip(step_blocks).zip(coverage_blocks) {
            let mixed: [Color; BLOCK] = std::array::from_fn(|index| mix_step(&pixels[index], steps[index], coverage[index]));
            *pixels = mixed.map(pack);
        }
        for ((pixel, step), coverage) in pixel_rest.iter_mut().zip(step_rest).zip(coverage_rest) {
            *pixel = pack(mix_step(pixel, *step, *coverage));
        }
    }
}
