use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};

use telegram_picture_filters::{
    AdjustmentFilter, ColorCube, Curve, Enhancement, HighlightsAndShadows, Ink, Rect, Reduction, ReductionAxis, Tiles,
    VignetteAndGrain, WhiteBalance, limited, srgb_decode, srgb_encode,
};

use crate::geometry::Transform;
use crate::shape::{Fraction, RoundedRect};
use crate::space::{CLEAR, Conversion, Space, colored, decoded, mix, times};

const BATCH: usize = 64;
const FARTHEST: f64 = 1_099_511_627_776.0;
const LARGEST_HALF: f32 = 65_504.0;
const MOST_TILES: usize = 2048;

const UNIT_BYTES: [f32; 256] = {
    let mut table = [0.0; 256];
    let mut i = 0;
    while i < 256 {
        table[i] = i as f32 / 255.0;
        i += 1;
    }
    table
};

type Places = [f64; BATCH];

pub struct Work {
    samples: AtomicI64,
    failed: AtomicBool,
    is_rough: AtomicBool,
    pub exact: bool,
    pub tiles: usize,
    pub threads: usize,
}

impl Work {
    pub fn new(samples: usize, exact: bool) -> Self {
        Self {
            samples: (samples as i64).into(),
            failed: false.into(),
            is_rough: false.into(),
            exact,
            tiles: 0,
            threads: 1,
        }
    }

    fn take(&self, samples: usize) -> bool {
        let samples = samples as i64;
        let fits = self.samples.fetch_sub(samples, Ordering::Relaxed) >= samples;
        if !fits {
            self.samples.fetch_add(samples, Ordering::Relaxed);
        }
        fits
    }

    pub fn reserve(&self, samples: usize) -> bool {
        let fits = self.take(samples);
        if !fits && self.is_rough.load(Ordering::Relaxed) {
            self.fail();
        }
        fits
    }

    fn reserve_tile(&self, samples: usize) -> bool {
        self.is_rough.store(!self.exact, Ordering::Relaxed);
        self.take(samples)
    }

    pub fn share(&mut self, threads: usize) {
        self.threads = if self.exact { 1 } else { threads.min(MOST_TILES / self.tiles.max(1)).max(1) };
    }

    fn tiles(&self, most: usize) -> usize {
        most.min(most * MOST_TILES / (self.tiles * self.threads).max(1))
    }

    fn fail(&self) {
        self.failed.store(true, Ordering::Relaxed);
    }

    pub fn has_failed(&self) -> bool {
        self.failed.load(Ordering::Relaxed)
    }
}

#[derive(Clone, Copy)]
pub struct Bitmap<'p> {
    pub width: usize,
    pub height: usize,
    pub pixels: &'p [[u8; 4]],
    pub space: Space,
    pub conversion: Conversion,
}

impl Bitmap<'_> {
    fn row(&self, first: usize, y: usize, count: usize) -> &[[u8; 4]] {
        let start = (self.height - 1 - y) * self.width + first;
        &self.pixels[start..start + count]
    }

    pub fn is_unchanged(&self) -> bool {
        self.conversion == Conversion::Unchanged
    }

    fn holds(&self, first: f64, y: f64, count: usize) -> bool {
        first >= 0.0 && first + count as f64 <= self.width as f64 && y >= 0.0 && y < self.height as f64
    }

    fn read(&self, first: usize, y: usize, line: &mut [Ink]) {
        let row = self.row(first, y, line.len());
        match (self.space.linear, self.conversion) {
            (false, Conversion::Unchanged) => {
                for (ink, &pixel) in line.iter_mut().zip(row) {
                    *ink = if pixel[3] == 255 {
                        [
                            UNIT_BYTES[usize::from(pixel[0])],
                            UNIT_BYTES[usize::from(pixel[1])],
                            UNIT_BYTES[usize::from(pixel[2])],
                            1.0,
                        ]
                    } else {
                        self.space.pixel(pixel, Conversion::Unchanged)
                    };
                }
            }
            (true, Conversion::Unchanged) => {
                let levels = decoded();
                for (ink, &pixel) in line.iter_mut().zip(row) {
                    *ink = if pixel[3] == 255 {
                        [
                            levels[usize::from(pixel[0])],
                            levels[usize::from(pixel[1])],
                            levels[usize::from(pixel[2])],
                            1.0,
                        ]
                    } else {
                        self.space.pixel(pixel, Conversion::Unchanged)
                    };
                }
            }
            (true, Conversion::ToSrgb) => {
                let levels = decoded();
                for (ink, &pixel) in line.iter_mut().zip(row) {
                    *ink = if pixel[3] == 255 {
                        Conversion::ToSrgb.apply(
                            levels[usize::from(pixel[0])],
                            levels[usize::from(pixel[1])],
                            levels[usize::from(pixel[2])],
                        )
                    } else {
                        self.space.pixel(pixel, Conversion::ToSrgb)
                    };
                }
            }
            (true, Conversion::ToP3) => {
                let levels = decoded();
                for (ink, &pixel) in line.iter_mut().zip(row) {
                    *ink = if pixel[3] == 255 {
                        Conversion::ToP3.apply(
                            levels[usize::from(pixel[0])],
                            levels[usize::from(pixel[1])],
                            levels[usize::from(pixel[2])],
                        )
                    } else {
                        self.space.pixel(pixel, Conversion::ToP3)
                    };
                }
            }
            (false, conversion) => {
                for (ink, &pixel) in line.iter_mut().zip(row) {
                    *ink = self.space.pixel(pixel, conversion);
                }
            }
        }
    }

    fn read_levels(&self, first: usize, y: usize, line: &mut [Ink]) {
        if self.is_unchanged() && !self.space.linear && line.len() >= 4 {
            let row = self.row(first, y, line.len());
            for (ink, pixel) in line.iter_mut().zip(row) {
                *ink = pixel.map(|part| f32::from(part.min(pixel[3])));
            }
            return;
        }
        if self.is_unchanged() && self.space.linear {
            let row = self.row(first, y, line.len());
            let levels = decoded();
            for (ink, &pixel) in line.iter_mut().zip(row) {
                let value = if pixel[3] == 255 {
                    [
                        levels[usize::from(pixel[0])],
                        levels[usize::from(pixel[1])],
                        levels[usize::from(pixel[2])],
                        1.0,
                    ]
                } else {
                    self.space.pixel(pixel, Conversion::Unchanged)
                };
                *ink = times(value, Reduction::SCALE);
            }
            return;
        }
        self.read(first, y, line);
        for ink in line {
            *ink = times(*ink, Reduction::SCALE);
        }
    }

    fn points(&self, xs: &[f64], ys: &[f64], line: &mut [Ink]) {
        let pixel =
            |x: usize, y: usize| self.space.pixel(self.pixels[(self.height - 1 - y) * self.width + x], self.conversion);
        let mut grid = Grid::new(self.width, self.height, pixel);
        for (ink, (&x, &y)) in line.iter_mut().zip(xs.iter().zip(ys)) {
            *ink = grid.sample(x, y);
        }
    }
}

struct Grid<P> {
    width: usize,
    height: usize,
    pixel: P,
    place: (usize, usize),
    corners: Option<[Ink; 4]>,
}

impl<P: Fn(usize, usize) -> Ink> Grid<P> {
    fn new(width: usize, height: usize, pixel: P) -> Self {
        Self { width, height, pixel, place: (0, 0), corners: None }
    }

    #[inline(always)]
    fn sample(&mut self, x: f64, y: f64) -> Ink {
        if !(x >= 0.0 && x < self.width as f64 && y >= 0.0 && y < self.height as f64) {
            return CLEAR;
        }
        let (u, v) = ((x - 0.5).max(0.0), (y - 0.5).max(0.0));
        let (left, bottom) = (u as usize, v as usize);
        let (across, up) = ((u - left as f64) as f32, (v - bottom as f64) as f32);
        if across == 0.0 && up == 0.0 {
            return (self.pixel)(left, bottom);
        }
        let known = self.corners.filter(|_| self.place == (left, bottom));
        let [a, b, c, d] = known.unwrap_or_else(|| {
            let (right, top) = ((left + 1).min(self.width - 1), (bottom + 1).min(self.height - 1));
            [(left, bottom), (right, bottom), (left, top), (right, top)].map(|(x, y)| (self.pixel)(x, y))
        });
        self.place = (left, bottom);
        self.corners = Some([a, b, c, d]);
        mix(mix(a, b, across), mix(c, d, across), up)
    }
}

#[derive(Clone)]
pub struct Blurred {
    pub pixels: Arc<Vec<Ink>>,
    pub width: usize,
    pub height: usize,
    pub step: f64,
    pub border: f64,
    pub area: Rect,
}

#[derive(Clone, Debug)]
pub enum Channels {
    Encode,
    Decode,
    Tones(Curve),
    Polynomial([f32; 4]),
}

impl Channels {
    pub fn value(&self, x: f32) -> f32 {
        let unit = |x: f32| {
            let raised = if x >= 0.0 { x } else { 0.0 };
            if raised < 1.0 { raised } else { 1.0 }
        };
        match self {
            Self::Encode => srgb_encode(x),
            Self::Decode => srgb_decode(x),
            Self::Tones(curve) => srgb_decode(unit(curve.value(srgb_encode(x)))),
            Self::Polynomial([a, b, c, d]) => unit(((d * x + c) * x + b) * x + a),
        }
    }
}

#[derive(Clone, Debug)]
pub enum Tint {
    Channels(Channels),
    Balance(WhiteBalance),
    HighlightsAndShadows(Arc<HighlightsAndShadows>),
    Controls { lift: f32, gain: f32, amount: f32 },
    Enhancement(Arc<Enhancement>),
}

impl Tint {
    #[inline(always)]
    fn apply(&self, color: Ink, linear: bool) -> Ink {
        match self {
            Self::Channels(curve) => [curve.value(color[0]), curve.value(color[1]), curve.value(color[2]), 1.0],
            Self::Balance(balance) => balance.apply(color, linear),
            Self::HighlightsAndShadows(filter) => filter.apply(color, linear),
            Self::Enhancement(correction) => correction.apply(color),
            Self::Controls { lift, gain, amount } => {
                let gray = 0.2126 * color[0] + 0.7152 * color[1] + 0.0722 * color[2];
                let adjust = |value: f32| {
                    let saturated = gray + (value - gray) * amount;
                    let adjusted = (saturated - 0.5) * gain + 0.5 + lift;
                    if linear && adjusted.is_finite() {
                        return adjusted;
                    }
                    let raised = if adjusted >= 0.0 { adjusted } else { 0.0 };
                    if raised < 1.0 { raised } else { 1.0 }
                };
                [adjust(color[0]), adjust(color[1]), adjust(color[2]), 1.0]
            }
        }
    }

    fn apply_row(&self, line: &mut [Ink], linear: bool) {
        match self {
            Self::Balance(balance) => balance.apply_row(line, linear),
            Self::HighlightsAndShadows(filter) => filter.apply_row(line, linear),
            Self::Enhancement(correction) => correction.apply_row(line),
            Self::Channels(_) | Self::Controls { .. } => {
                line.iter_mut().for_each(|ink| *ink = colored(*ink, |color| self.apply(color, linear)));
            }
        }
    }
}

#[derive(Clone)]
pub enum Filter {
    Tint { tint: Tint, linear: bool, converts: bool },
    Cube(Arc<ColorCube>),
    Grain(Box<VignetteAndGrain>),
    Adjustments(Box<AdjustmentFilter>),
}

impl Filter {
    fn apply(&mut self, line: &mut [Ink], place: impl Fn(usize) -> (f64, f64)) {
        match self {
            Self::Tint { tint, linear, converts: false } => tint.apply_row(line, *linear),
            Self::Tint { tint, linear, .. } => {
                for ink in line {
                    *ink = colored(*ink, |[r, g, b, _]| {
                        let [r, g, b, _] = tint.apply(Conversion::ToSrgb.apply(r, g, b), *linear);
                        Conversion::ToP3.apply(r, g, b)
                    });
                }
            }
            Self::Cube(cube) => cube.apply_row(line),
            Self::Grain(filter) => {
                for (i, ink) in line.iter_mut().enumerate() {
                    let (x, y) = place(i);
                    *ink = filter.apply(*ink, x, y);
                }
            }
            Self::Adjustments(filter) => {
                for (i, ink) in line.iter_mut().enumerate() {
                    let (x, y) = place(i);
                    *ink = filter.apply(*ink, x, y);
                }
            }
        }
    }

    fn apply_row(&mut self, line: &mut [Ink], first: f64, y: f64) {
        match self {
            Self::Grain(filter) => filter.apply_row(line, first, y),
            Self::Adjustments(filter) => filter.apply_row(line, first, y),
            Self::Tint { .. } | Self::Cube(_) => self.apply(line, |_| (0.0, 0.0)),
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub enum Blend {
    Over,
    Dissolve(f32),
    Maximum,
}

impl Blend {
    fn apply(self, line: &mut [Ink], base: &[Ink]) {
        let pairs = line.iter_mut().zip(base);
        match self {
            Self::Over => pairs.for_each(|(a, b)| {
                let rest = 1.0 - a[3];
                *a = std::array::from_fn(|i| a[i] + b[i] * rest);
            }),
            Self::Dissolve(amount) => pairs.for_each(|(a, b)| *a = mix(*a, *b, amount)),
            Self::Maximum => pairs.for_each(|(a, b)| {
                *a = std::array::from_fn(|i| if b[i] >= a[i] { b[i] } else { a[i] });
            }),
        }
    }
}

#[derive(Clone)]
pub struct Batch {
    xs: Places,
    ys: Places,
    slots: [usize; BATCH],
    inks: [Ink; BATCH],
}

impl Batch {
    pub fn new() -> Box<Self> {
        Box::new(Self { xs: [0.0; BATCH], ys: [0.0; BATCH], slots: [0; BATCH], inks: [CLEAR; BATCH] })
    }

    fn some_points(
        &mut self,
        source: &mut Source<'_>,
        is_needed: impl Fn(usize) -> bool,
        place: impl Fn(usize) -> (f64, f64),
        line: &mut [Ink],
        work: &Work,
    ) {
        let mut count = 0;
        for i in 0..line.len() {
            if is_needed(i) {
                (self.xs[count], self.ys[count]) = place(i);
                self.slots[count] = i;
                count += 1;
            }
        }
        if count == line.len() {
            return source.points(&self.xs[..count], &self.ys[..count], line, work);
        }
        line.fill(CLEAR);
        if count > 0 {
            source.points(&self.xs[..count], &self.ys[..count], &mut self.inks[..count], work);
            for (slot, ink) in self.slots[..count].iter().zip(&self.inks) {
                line[*slot] = *ink;
            }
        }
    }
}

#[derive(Clone, Copy)]
pub enum Rows<'p> {
    Bitmap(Bitmap<'p>),
    Source,
    Points,
}

pub struct Reduced<'p> {
    pub source: Source<'p>,
    pub rows: Rows<'p>,
    pub x: ReductionAxis,
    pub y: ReductionAxis,
    pub linear: bool,
    pub cost: usize,
    state: Option<(Tiles, Reduction)>,
}

impl<'p> Reduced<'p> {
    pub fn new(
        source: Source<'p>,
        rows: Rows<'p>,
        (x, y): (ReductionAxis, ReductionAxis),
        linear: bool,
        cost: usize,
    ) -> Self {
        Self { source, rows, x, y, linear, cost, state: None }
    }

    pub fn tiles(&self) -> usize {
        let across = [self.x, self.y].map(|axis| (axis.cells_high >> 6) - (axis.cells_low >> 6) + 1);
        let line = (across[0] + across[1]) as usize;
        (line + line / 2 + 4).min(Tiles::LIMIT)
    }

    fn points(&mut self, xs: &[f64], ys: &[f64], line: &mut [Ink], work: &Work) {
        let most = self.tiles();
        let Self { source, rows, x, y, linear, cost, state } = self;
        let (tiles, reduction) = state.get_or_insert_with(|| {
            let mut tiles = Tiles::limited(work.tiles(most));
            let reduction = Reduction::new(*x, *y, *linear, *cost, &mut tiles);
            (tiles, reduction)
        });
        let mut reserve = |samples| work.reserve_tile(samples);
        if let Rows::Points = rows {
            let mut point = |x, y, _: &mut bool| source.point(x, y, work);
            for (i, ink) in line.iter_mut().enumerate() {
                *ink = reduction.sample(xs[i], ys[i], tiles, &mut reserve, &mut point, None);
            }
        } else {
            let mut read = |first: i64, row: i64, line: &mut [Ink]| {
                if let Rows::Bitmap(bitmap) = rows {
                    return bitmap.read_levels(first as usize, row as usize, line);
                }
                source.row(x.lower + first as f64, y.lower + row as f64 + 0.5, line, work);
                for ink in line {
                    let level = if *linear { limited(*ink, -LARGEST_HALF, LARGEST_HALF) } else { *ink };
                    *ink = times(level, Reduction::SCALE);
                }
            };
            for (i, ink) in line.iter_mut().enumerate() {
                let mut unread = |_, _, _: &mut bool| CLEAR;
                *ink = reduction.sample(xs[i], ys[i], tiles, &mut reserve, &mut unread, Some(&mut read));
            }
        }
        if tiles.failed {
            work.fail();
        }
    }
}

impl Clone for Reduced<'_> {
    fn clone(&self) -> Self {
        Self::new(self.source.clone(), self.rows, (self.x, self.y), self.linear, self.cost)
    }
}

#[derive(Clone)]
pub enum Source<'p> {
    Color(Ink),
    Gradient([Ink; 2], Fraction),
    RoundedRect(RoundedRect),
    Bitmap(Bitmap<'p>),
    Blurred(Blurred),
    Levels { bitmap: Bitmap<'p>, levels: Arc<[f32; 256]>, otherwise: Box<Source<'p>> },
    Filtered(Box<Source<'p>>, Filter),
    Reduced(Box<Reduced<'p>>),
    Moved { source: Box<Source<'p>>, back: Transform, is_aligned: bool, batch: Box<Batch> },
    Resized { source: Box<Source<'p>>, corner: (f64, f64), scale: (f64, f64), size: (f64, f64), batch: Box<Batch> },
    Cropped(Box<Source<'p>>, Rect, Box<Batch>),
    Mixed { sources: Box<[Source<'p>; 2]>, blend: Blend, line: Vec<Ink> },
    Masked { sources: Box<[Source<'p>; 3]>, by_alpha: bool, lines: [Vec<Ink>; 2], batch: Box<Batch> },
}

impl Source<'_> {
    pub fn without_levels(self: Box<Self>) -> Box<Self> {
        match *self {
            Self::Levels { otherwise, .. } => otherwise,
            source => Box::new(source),
        }
    }

    pub fn is_near(&self) -> bool {
        match self {
            Self::Color(_) | Self::Gradient(..) | Self::RoundedRect(_) | Self::Bitmap(_) => true,
            Self::Blurred(_) | Self::Reduced(_) | Self::Resized { .. } | Self::Levels { .. } => true,
            Self::Filtered(source, _) | Self::Cropped(source, ..) => source.is_near(),
            Self::Moved { source, back, is_aligned, .. } => {
                !is_aligned || back.x.abs() < FARTHEST && back.y.abs() < FARTHEST && source.is_near()
            }
            Self::Mixed { sources, .. } => sources.iter().all(Source::is_near),
            Self::Masked { sources, .. } => sources.iter().all(Source::is_near),
        }
    }

    pub fn row(&mut self, first: f64, y: f64, line: &mut [Ink], work: &Work) {
        match self {
            Self::Color(ink) => line.fill(*ink),
            Self::Gradient(colors, fraction) => fraction.row(colors, first, y, line),
            Self::RoundedRect(shape) => shape.row(first, y, line),
            Self::Bitmap(bitmap) if bitmap.holds(first, y, line.len()) => bitmap.read(first as usize, y as usize, line),
            Self::Blurred(blurred) => {
                let Blurred { pixels, width, height, step, border, area } = blurred;
                if !(y >= area.y && y < area.max_y()) {
                    line.fill(CLEAR);
                    return;
                }
                let vy = (y - area.y) / *step + *border;
                let mut grid = Grid::new(*width, *height, |x, y| pixels[y * *width + x]);
                for (i, ink) in line.iter_mut().enumerate() {
                    let x = first + i as f64 + 0.5;
                    *ink = if x >= area.x && x < area.max_x() {
                        grid.sample((x - area.x) / *step + *border, vy)
                    } else {
                        CLEAR
                    };
                }
            }
            Self::Levels { bitmap, levels, otherwise } => {
                let count = line.len();
                if bitmap.holds(first, y, count) {
                    let row = bitmap.row(first as usize, y as usize, count);
                    if row.iter().all(|pixel| pixel[3] == 255) {
                        for (ink, pixel) in line.iter_mut().zip(row) {
                            let [r, g, b, _] = pixel.map(usize::from);
                            *ink = [levels[r], levels[g], levels[b], 1.0];
                        }
                        return;
                    }
                }
                otherwise.row(first, y, line, work);
            }
            Self::Filtered(source, filter) => {
                source.row(first, y, line, work);
                filter.apply_row(line, first, y);
            }
            Self::Moved { source, back, is_aligned: true, .. } if back.is_shift() || is_near(first, y) => {
                let is_mirrored = back.m11 < 0.0;
                let first = if is_mirrored { -first - line.len() as f64 } else { first };
                source.row(first + back.x, back.m22 * y + back.y, line, work);
                if is_mirrored {
                    line.reverse();
                }
            }
            Self::Cropped(source, area, _) => {
                let covered = |i: usize| area.covers(first + i as f64 + 0.5, y);
                let start = (0..line.len()).find(|&i| covered(i)).unwrap_or(line.len());
                let end = (start..line.len()).rev().find(|&i| covered(i)).map_or(start, |i| i + 1);
                line[..start].fill(CLEAR);
                line[end..].fill(CLEAR);
                if start < end {
                    source.row(first + start as f64, y, &mut line[start..end], work);
                }
            }
            Self::Mixed { sources, blend, line: base_line } => {
                let [front, base] = &mut **sources;
                base_line.resize(line.len(), CLEAR);
                front.row(first, y, line, work);
                base.row(first, y, base_line, work);
                blend.apply(line, base_line);
            }
            Self::Masked { sources, by_alpha, lines, .. } if !work.exact && is_near(first, y) => {
                let [front, base, mask] = &mut **sources;
                let [front_line, mask_line] = lines;
                front_line.resize(line.len(), CLEAR);
                mask_line.resize(line.len(), CLEAR);
                mask.row(first, y, mask_line, work);
                let by_alpha = *by_alpha;
                let mut need_base = false;
                let mut need_front = false;
                for ink in mask_line.iter() {
                    let amount = coverage(ink, by_alpha);
                    need_base |= !(amount >= 1.0);
                    need_front |= !(amount <= 0.0);
                    if need_base && need_front {
                        break;
                    }
                }
                if !need_base && !need_front {
                    return;
                }
                if !need_front {
                    base.row(first, y, line, work);
                    return;
                }
                if !need_base {
                    front.row(first, y, line, work);
                    return;
                }
                base.row(first, y, line, work);
                front.row(first, y, front_line, work);
                for ((ink, front), mask) in line.iter_mut().zip(front_line).zip(mask_line) {
                    *ink = masked(*ink, *front, coverage(mask, by_alpha));
                }
            }
            _ => {
                for (k, part) in line.chunks_mut(BATCH).enumerate() {
                    let xs: Places = std::array::from_fn(|i| first + (k * BATCH + i) as f64 + 0.5);
                    self.points_in_row(&xs[..part.len()], y, part, work);
                }
            }
        }
    }

    pub fn points_in_row(&mut self, xs: &[f64], y: f64, line: &mut [Ink], work: &Work) {
        for (xs, part) in xs.chunks(BATCH).zip(line.chunks_mut(BATCH)) {
            self.points(xs, &[y; BATCH][..xs.len()], part, work);
        }
    }

    pub fn point(&mut self, x: f64, y: f64, work: &Work) -> Ink {
        let mut ink = [CLEAR];
        self.points(&[x], &[y], &mut ink, work);
        ink[0]
    }

    #[inline(never)]
    fn points(&mut self, xs: &[f64], ys: &[f64], line: &mut [Ink], work: &Work) {
        let places = xs.iter().zip(ys);
        match self {
            Self::Color(ink) => line.fill(*ink),
            Self::Gradient(colors, fraction) => {
                line.iter_mut().zip(places).for_each(|(ink, (&x, &y))| *ink = fraction.ink(colors, x, y));
            }
            Self::RoundedRect(shape) => line.iter_mut().zip(places).for_each(|(ink, (&x, &y))| *ink = shape.ink(x, y)),
            Self::Bitmap(bitmap) => bitmap.points(xs, ys, line),
            Self::Blurred(blurred) => {
                let Blurred { pixels, width, height, step, border, area } = blurred;
                let mut grid = Grid::new(*width, *height, |x, y| pixels[y * *width + x]);
                for (ink, (&x, &y)) in line.iter_mut().zip(places) {
                    *ink = if area.covers(x, y) {
                        grid.sample((x - area.x) / *step + *border, (y - area.y) / *step + *border)
                    } else {
                        CLEAR
                    };
                }
            }
            Self::Levels { otherwise, .. } => otherwise.points(xs, ys, line, work),
            Self::Filtered(source, filter) => {
                source.points(xs, ys, line, work);
                filter.apply(line, |i| (xs[i], ys[i]));
            }
            Self::Reduced(reduced) => reduced.points(xs, ys, line, work),
            Self::Moved { source, back, batch, .. } => {
                for (i, (&x, &y)) in places.enumerate() {
                    (batch.xs[i], batch.ys[i]) = back.apply(x, y);
                }
                source.points(&batch.xs[..line.len()], &batch.ys[..line.len()], line, work);
            }
            Self::Resized { source, corner, scale, size, batch } => {
                let is_inside = |i: usize| xs[i] >= 0.0 && ys[i] >= 0.0 && xs[i] < size.0 && ys[i] < size.1;
                let place = |i: usize| (corner.0 + xs[i] * scale.0, corner.1 + ys[i] * scale.1);
                batch.some_points(source, is_inside, place, line, work);
            }
            Self::Cropped(source, area, batch) => {
                batch.some_points(source, |i| area.covers(xs[i], ys[i]), |i| (xs[i], ys[i]), line, work);
            }
            Self::Mixed { sources, blend, line: base_line } => {
                let [front, base] = &mut **sources;
                base_line.resize(line.len(), CLEAR);
                front.points(xs, ys, line, work);
                base.points(xs, ys, base_line, work);
                blend.apply(line, base_line);
            }
            Self::Masked { sources, by_alpha, lines: [front_line, mask_line], batch } => {
                let [front, base, mask] = &mut **sources;
                front_line.resize(line.len(), CLEAR);
                mask_line.resize(line.len(), CLEAR);
                mask.points(xs, ys, mask_line, work);
                let amount = |i: usize| coverage(&mask_line[i], *by_alpha);
                let place = |i: usize| (xs[i], ys[i]);
                batch.some_points(base, |i| !(amount(i) >= 1.0), place, line, work);
                batch.some_points(front, |i| !(amount(i) <= 0.0), place, front_line, work);
                for (i, (ink, front)) in line.iter_mut().zip(front_line).enumerate() {
                    *ink = masked(*ink, *front, amount(i));
                }
            }
        }
    }
}

pub fn is_near(first: f64, y: f64) -> bool {
    first.fract() == 0.0 && (y - 0.5).fract() == 0.0 && first.abs() < FARTHEST && y.abs() < FARTHEST
}

#[inline(always)]
fn coverage(mask: &Ink, by_alpha: bool) -> f32 {
    if by_alpha { mask[3] } else { 0.2126 * mask[0] + 0.7152 * mask[1] + 0.0722 * mask[2] }
}

#[inline(always)]
fn masked(base: Ink, front: Ink, amount: f32) -> Ink {
    if amount <= 0.0 {
        base
    } else if amount >= 1.0 {
        front
    } else {
        mix(base, front, amount)
    }
}

pub fn levels(space: Space, curves: &[Channels]) -> Arc<[f32; 256]> {
    Arc::new(std::array::from_fn(|level| {
        let start = if space.linear { decoded()[level] } else { level as f32 / 255.0 };
        curves.iter().fold(start, |value, curve| curve.value(value))
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn all_layers_on_all_threads_keep_to_one_limit() {
        for layers in [&[10; 6][..], &[128; 2], &[128; 17], &[128, 4, 4], &[5; 127], &[128; 127], &[]] {
            for (threads, exact) in [(1, false), (3, false), (8, false), (8, true)] {
                let mut work = Work::new(0, exact);
                work.tiles = layers.iter().sum();
                work.share(threads);
                let kept: usize = layers.iter().map(|&most| work.tiles(most)).sum();
                assert!((1..=threads).contains(&work.threads) && kept * work.threads <= MOST_TILES);
                assert!(work.tiles > MOST_TILES || kept == work.tiles, "{layers:?} {threads}");
            }
        }
    }
}
