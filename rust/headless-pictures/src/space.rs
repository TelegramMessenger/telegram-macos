use std::borrow::Cow;
use std::sync::{LazyLock, Mutex, OnceLock, PoisonError};
use std::thread;

use telegram_picture_filters::{Ink, limited, srgb_decode, srgb_encode};

pub const BYTE_LIMIT: usize = 64 * 1024 * 1024;
pub const CLEAR: Ink = [0.0; 4];
const PIXELS_PER_THREAD: usize = 1 << 16;
const MOST_THREADS: usize = 8;
const WHOLE: f32 = 8_388_608.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ColorSpace {
    Srgb,
    DisplayP3,
    Other(u32),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Color {
    pub space: ColorSpace,
    pub components: [f64; 4],
}

impl Color {
    pub fn converted_to_srgb(self) -> Option<Self> {
        if !self.components.iter().all(|part| part.is_finite()) {
            return None;
        }
        match self.space {
            ColorSpace::Srgb => Some(self),
            ColorSpace::DisplayP3 => {
                let [r, g, b, alpha] = self.components;
                let [r, g, b, _] =
                    Conversion::ToSrgb.apply(srgb_decode(r as f32), srgb_decode(g as f32), srgb_decode(b as f32));
                let components = [srgb_encode(r).into(), srgb_encode(g).into(), srgb_encode(b).into(), alpha];
                Some(Self { space: ColorSpace::Srgb, components })
            }
            ColorSpace::Other(_) => None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Image<'a> {
    pub width: usize,
    pub height: usize,
    pub space: ColorSpace,
    pub pixels: Cow<'a, [u8]>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Conversion {
    Unchanged,
    ToSrgb,
    ToP3,
}

impl Conversion {
    #[inline(always)]
    pub fn apply(self, r: f32, g: f32, b: f32) -> Ink {
        match self {
            Self::Unchanged => [r, g, b, 1.0],
            Self::ToSrgb => [
                1.22494018 * r - 0.22494018 * g,
                -0.04205695 * r + 1.04205695 * g,
                -0.01963755 * r - 0.07863605 * g + 1.09827360 * b,
                1.0,
            ],
            Self::ToP3 => [
                0.82246197 * r + 0.17753803 * g,
                0.03319420 * r + 0.96680580 * g,
                0.01708263 * r + 0.07239744 * g + 0.91051993 * b,
                1.0,
            ],
        }
    }
}

type Levels = [f32; 256];

static DECODED: LazyLock<Levels> = LazyLock::new(|| std::array::from_fn(|level| srgb_decode(level as f32 / 255.0)));

static STEPS: LazyLock<Box<[[f32; 2]; 8192]>> = LazyLock::new(|| {
    let mut steps = Box::new([[0.0; 2]; 8192]);
    for (step, slot) in steps.iter_mut().take(4097).enumerate() {
        let (low, high) = (curve((step as f32 - 0.5) / 4096.0), curve((step as f32 + 0.5) / 4096.0));
        *slot = [(low + high) / 2.0, high - low];
    }
    steps
});

#[derive(Clone, Copy)]
struct Bin {
    edge: f32,
    base: u8,
}

struct Encoded {
    bins: Box<[Bin; 4097]>,
}

type Pairs = [[u8; 2]; 65536];

static ENCODED: LazyLock<Encoded> = LazyLock::new(Encoded::new);

impl Encoded {
    fn new() -> Self {
        let mut edges = [f32::INFINITY; 256];
        let mut lo = 0.0f32.to_bits();
        for k in 0..255u8 {
            let mut hi = 1.0f32.to_bits();
            while lo < hi {
                let mid = lo + (hi - lo) / 2;
                if rounded_channel(f32::from_bits(mid)) > k {
                    hi = mid;
                } else {
                    lo = mid + 1;
                }
            }
            edges[usize::from(k)] = f32::from_bits(lo);
        }
        let mut bins = Box::new([Bin { edge: f32::INFINITY, base: 0 }; 4097]);
        let mut k = 0usize;
        for (step, slot) in bins.iter_mut().enumerate() {
            let low = ((step as f32 - 0.5) / 4096.0).max(0.0);
            let high = ((step as f32 + 0.5) / 4096.0).min(1.0);
            while k < 255 && edges[k] <= low {
                k += 1;
            }
            let edge = if step > 0 && k < 255 && edges[k] <= high { edges[k] } else { f32::INFINITY };
            *slot = Bin { edge, base: k as u8 };
        }
        Self { bins }
    }

    #[inline(always)]
    fn byte(&self, value: f32) -> u8 {
        let raised = if value >= 0.0 { value } else { 0.0 };
        let unit = if raised < 1.0 { raised } else { 1.0 };
        let index = ((unit * 4096.0 + WHOLE).to_bits() & 0x1fff) as usize;
        let bin = self.bins[index];
        let curve = bin.base + u8::from(unit >= bin.edge);
        let linear = ((12.92 * unit) * 255.0).round() as u8;
        if unit > 0.0031308 { curve } else { linear }
    }
}

fn rounded_channel(value: f32) -> u8 {
    let scaled = srgb_encode(value) * 255.0;
    let raised = if scaled >= 0.0 { scaled } else { 0.0 };
    (if raised < 255.0 { raised } else { 255.0 }).round() as u8
}

fn pairs(conversion: Conversion) -> Option<&'static Pairs> {
    static TO_SRGB: OnceLock<Box<Pairs>> = OnceLock::new();
    static TO_P3: OnceLock<Box<Pairs>> = OnceLock::new();
    let (slot, target) = match conversion {
        Conversion::ToSrgb => (&TO_SRGB, Conversion::ToSrgb),
        Conversion::ToP3 => (&TO_P3, Conversion::ToP3),
        Conversion::Unchanged => return None,
    };
    Some(slot.get_or_init(|| {
        let levels = decoded();
        let encoded = &*ENCODED;
        let mut table = Box::new([[0u8; 2]; 65536]);
        for r in 0..256usize {
            let red = levels[r];
            let offset = r << 8;
            for g in 0..256usize {
                let [out_r, out_g, _, _] = target.apply(red, levels[g], 0.0);
                table[offset | g] = [encoded.byte(out_r), encoded.byte(out_g)];
            }
        }
        table
    }))
}

fn curve(c: f32) -> f32 {
    if c <= 0.0031308 { 12.92 * c } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 }
}

pub fn decoded() -> &'static Levels {
    &DECODED
}

fn decoded_under(alpha: u8) -> &'static Levels {
    static LEVELS: [OnceLock<Box<Levels>>; 256] = [const { OnceLock::new() }; 256];
    LEVELS[usize::from(alpha)].get_or_init(|| {
        let whole = f32::from(alpha) / 255.0;
        Box::new(std::array::from_fn(|level| srgb_decode(f32::from(alpha.min(level as u8)) / 255.0 / whole)))
    })
}

#[inline(always)]
pub fn times(ink: Ink, amount: f32) -> Ink {
    [ink[0] * amount, ink[1] * amount, ink[2] * amount, ink[3] * amount]
}

#[inline(always)]
pub fn mix(a: Ink, b: Ink, amount: f32) -> Ink {
    std::array::from_fn(|i| a[i] + (b[i] - a[i]) * amount)
}

#[inline(always)]
pub fn colored(pixel: Ink, transform: impl FnOnce(Ink) -> Ink) -> Ink {
    let alpha = pixel[3];
    if alpha > 0.0 { times(transform(pixel.map(|part| part / alpha)), alpha) } else { CLEAR }
}

#[inline(always)]
fn rounded(value: Ink, limit: f32) -> Option<[u8; 4]> {
    let shifted: Ink = std::array::from_fn(|i| value[i] + WHOLE);
    let mut fits = true;
    for i in 0..4 {
        let rest = value[i] - (shifted[i] - WHOLE);
        fits &= (rest > -0.49) & (rest < 0.49) & (value[i] >= 0.0) & (value[i] <= limit);
    }
    fits.then(|| shifted.map(|part| part.to_bits() as u8))
}

#[cold]
fn clamped(value: Ink) -> [u8; 4] {
    value.map(|part| {
        let raised = if part >= 0.0 { part } else { 0.0 };
        (if raised < 255.0 { raised } else { 255.0 }).round() as u8
    })
}

#[derive(Clone, Copy, Debug)]
pub struct Space {
    pub output: ColorSpace,
    pub linear: bool,
}

impl Space {
    pub fn is_linear_p3(self) -> bool {
        self.linear && self.output == ColorSpace::DisplayP3
    }

    pub fn conversion(self, source: ColorSpace) -> Option<Conversion> {
        match (source, self.output) {
            (ColorSpace::Srgb, ColorSpace::Srgb) | (ColorSpace::DisplayP3, ColorSpace::DisplayP3) => {
                Some(Conversion::Unchanged)
            }
            (ColorSpace::Srgb, ColorSpace::DisplayP3) => Some(Conversion::ToP3),
            (ColorSpace::DisplayP3, ColorSpace::Srgb) => Some(Conversion::ToSrgb),
            (source, output) => (source == output && !self.linear).then_some(Conversion::Unchanged),
        }
    }

    pub fn color(self, color: Color) -> Option<Ink> {
        let conversion = self.conversion(color.space)?;
        if !color.components.iter().all(|part| (0.0..=1.0).contains(part)) {
            return None;
        }
        let [r, g, b, alpha] = color.components.map(|part| part as f32);
        Some(self.input(times([r, g, b, 1.0], alpha), conversion))
    }

    fn input(self, pixel: Ink, conversion: Conversion) -> Ink {
        let alpha = pixel[3];
        if !(self.linear || conversion != Conversion::Unchanged) || !(alpha > 0.0) {
            return pixel;
        }
        let [r, g, b, _] = pixel.map(|part| srgb_decode(part / alpha));
        self.finished(conversion.apply(r, g, b), alpha)
    }

    #[inline(always)]
    fn finished(self, color: Ink, alpha: f32) -> Ink {
        if self.linear {
            return times(color, alpha);
        }
        times([srgb_encode(color[0]), srgb_encode(color[1]), srgb_encode(color[2]), 1.0], alpha)
    }

    #[inline(always)]
    pub fn pixel(self, bytes: [u8; 4], conversion: Conversion) -> Ink {
        let [r, g, b, alpha] = bytes;
        if alpha == 0 {
            return CLEAR;
        }
        if !self.linear && conversion == Conversion::Unchanged {
            return [r.min(alpha), g.min(alpha), b.min(alpha), alpha].map(|part| f32::from(part) / 255.0);
        }
        let levels = if alpha == 255 { decoded() } else { decoded_under(alpha) };
        let color = conversion.apply(levels[usize::from(r)], levels[usize::from(g)], levels[usize::from(b)]);
        self.finished(color, f32::from(alpha) / 255.0)
    }

    #[inline(always)]
    pub fn bytes(self, pixel: Ink) -> [u8; 4] {
        if !self.linear || !(pixel[3] > 0.0) {
            let value = times(pixel, 255.0);
            return rounded(value, 255.0).unwrap_or_else(|| clamped(value));
        }
        if pixel[3] == 1.0 {
            let encoded = &*ENCODED;
            return [encoded.byte(pixel[0]), encoded.byte(pixel[1]), encoded.byte(pixel[2]), 255];
        }
        let color = pixel.map(|part| part / pixel[3]);
        let alpha = pixel[3] * 255.0;
        let position = times(limited(color, 0.0, 1.0), 4096.0);
        let steps = &**STEPS;
        let mut near = [1.0; 4];
        for i in 0..3 {
            let shifted = position[i] + WHOLE;
            let [value, slope] = steps[(shifted.to_bits() & 0x1fff) as usize];
            near[i] = value + slope * (position[i] - (shifted - WHOLE));
        }
        rounded(times(near, alpha), 255.0).unwrap_or_else(|| {
            clamped(times([srgb_encode(color[0]), srgb_encode(color[1]), srgb_encode(color[2]), 1.0], alpha))
        })
    }

    #[inline(always)]
    pub fn encoded_bytes(self, pixel: Ink) -> [u8; 4] {
        let value = times(pixel, 255.0);
        rounded(value, value[3]).unwrap_or_else(|| {
            self.bytes(colored(pixel, |c| [srgb_decode(c[0]), srgb_decode(c[1]), srgb_decode(c[2]), 1.0]))
        })
    }
}

pub fn threads(work: usize, per_thread: usize) -> usize {
    static CORES: OnceLock<usize> = OnceLock::new();
    match (work / per_thread).min(MOST_THREADS) {
        0 | 1 => 1,
        most => most.min(*CORES.get_or_init(|| thread::available_parallelism().map_or(1, usize::from))),
    }
}

fn share<T: Send>(parts: impl ExactSizeIterator<Item = T> + Send, run: impl Fn(T) + Sync) {
    let helpers = parts.len().saturating_sub(1);
    let parts = Mutex::new(parts);
    let work = || {
        loop {
            let part = parts.lock().unwrap_or_else(PoisonError::into_inner).next();
            let Some(part) = part else { return };
            run(part);
        }
    };
    thread::scope(|scope| {
        for _ in 0..helpers {
            if thread::Builder::new().spawn_scoped(scope, work).is_err() {
                break;
            }
        }
        work();
    });
}

fn conversion(pixels: &[u8], from: ColorSpace, to: ColorSpace) -> Option<(Space, Conversion)> {
    let space = Space { output: to, linear: true };
    let conversion = space.conversion(from)?;
    (pixels.len() <= BYTE_LIMIT && pixels.len().is_multiple_of(4)).then_some((space, conversion))
}

#[cold]
#[inline(never)]
fn translucent(space: Space, pixel: [u8; 4], conversion: Conversion) -> [u8; 4] {
    space.bytes(space.pixel(pixel, conversion))
}

fn mapped_pixel(
    space: Space,
    pixel: [u8; 4],
    conversion: Conversion,
    pairs: &'static Pairs,
    levels: &'static Levels,
    encoded: &'static Encoded,
) -> [u8; 4] {
    match pixel[3] {
        255 => {
            let (r, g, b) = (usize::from(pixel[0]), usize::from(pixel[1]), usize::from(pixel[2]));
            let [out_r, out_g] = pairs[(r << 8) | g];
            let blue = conversion.apply(levels[r], levels[g], levels[b])[2];
            [out_r, out_g, encoded.byte(blue), 255]
        }
        0 => [0; 4],
        _ => translucent(space, pixel, conversion),
    }
}

fn convert_mapped(
    pixels: &mut [[u8; 4]],
    space: Space,
    conversion: Conversion,
    pairs: &'static Pairs,
    levels: &'static Levels,
    encoded: &'static Encoded,
) {
    for pixel in pixels {
        match pixel[3] {
            255 => {
                let (r, g, b) = (usize::from(pixel[0]), usize::from(pixel[1]), usize::from(pixel[2]));
                let [out_r, out_g] = pairs[(r << 8) | g];
                let blue = conversion.apply(levels[r], levels[g], levels[b])[2];
                pixel[0] = out_r;
                pixel[1] = out_g;
                pixel[2] = encoded.byte(blue);
            }
            0 => *pixel = [0; 4],
            alpha => {
                let [r, g, b, _] = translucent(space, *pixel, conversion);
                *pixel = [r, g, b, alpha];
            }
        }
    }
}

fn sum_mapped(
    pixels: &[[u8; 4]],
    space: Space,
    conversion: Conversion,
    pairs: &'static Pairs,
    levels: &'static Levels,
    encoded: &'static Encoded,
) -> [usize; 3] {
    let mut sums = [0usize; 3];
    for pixel in pixels {
        match pixel[3] {
            255 => {
                let (r, g, b) = (usize::from(pixel[0]), usize::from(pixel[1]), usize::from(pixel[2]));
                let [out_r, out_g] = pairs[(r << 8) | g];
                let blue = conversion.apply(levels[r], levels[g], levels[b])[2];
                sums[0] += usize::from(out_r);
                sums[1] += usize::from(out_g);
                sums[2] += usize::from(encoded.byte(blue));
            }
            0 => {}
            alpha => {
                let [r, g, b, _] = translucent(space, *pixel, conversion);
                sums[0] += usize::from(r.min(alpha));
                sums[1] += usize::from(g.min(alpha));
                sums[2] += usize::from(b.min(alpha));
            }
        }
    }
    sums
}

fn has_runs(pixels: &[[u8; 4]]) -> bool {
    pixels.windows(16).step_by(128).any(|run| run.iter().all(|pixel| *pixel == run[0]))
}

fn convert_part(pixels: &mut [[u8; 4]], mut color: impl FnMut([u8; 4]) -> [u8; 4]) {
    for pixel in pixels {
        let [r, g, b, _] = color(*pixel);
        *pixel = [r, g, b, pixel[3]];
    }
}

fn sum_part(pixels: &[[u8; 4]], mut color: impl FnMut([u8; 4]) -> [u8; 4]) -> [usize; 3] {
    let mut sums = [0; 3];
    for pixel in pixels {
        let alpha = pixel[3];
        for (sum, level) in sums.iter_mut().zip(color(*pixel)) {
            *sum += usize::from(level.min(alpha));
        }
    }
    sums
}

fn reuse(color: impl Fn([u8; 4]) -> [u8; 4]) -> impl FnMut([u8; 4]) -> [u8; 4] {
    let mut previous = [0; 4];
    let mut output = [0; 4];
    move |pixel| {
        if previous != pixel {
            previous = pixel;
            output = color(pixel);
        }
        output
    }
}

pub fn convert(pixels: &mut [u8], from: ColorSpace, to: ColorSpace) -> bool {
    if from == to {
        return true;
    }
    let Some((space, conversion)) = conversion(pixels, from, to) else { return false };
    let Some(pairs) = pairs(conversion) else { return false };
    let levels = decoded();
    let encoded = &*ENCODED;
    let count = pixels.len() / 4;
    let part = count.div_ceil(threads(count, PIXELS_PER_THREAD)).max(1) * 4;
    let run = |part: &mut [u8]| {
        let pixels = part.as_chunks_mut::<4>().0;
        if has_runs(pixels) {
            convert_part(pixels, reuse(|pixel| mapped_pixel(space, pixel, conversion, pairs, levels, encoded)));
        } else {
            convert_mapped(pixels, space, conversion, pairs, levels, encoded);
        }
    };
    if pixels.len() <= part {
        run(pixels);
    } else {
        share(pixels.chunks_mut(part), run);
    }
    true
}

pub fn color_sums(pixels: &[u8], from: ColorSpace, to: ColorSpace) -> Option<[usize; 3]> {
    let (space, conversion) = conversion(pixels, from, to)?;
    let count = pixels.len() / 4;
    if count == 0 {
        return None;
    }
    let pairs = pairs(conversion);
    let levels = decoded();
    let encoded = &*ENCODED;
    let run = |part: &[u8]| {
        let pixels = part.as_chunks::<4>().0;
        let Some(pairs) = pairs else {
            return sum_part(pixels, std::convert::identity);
        };
        if has_runs(pixels) {
            sum_part(pixels, reuse(|pixel| mapped_pixel(space, pixel, conversion, pairs, levels, encoded)))
        } else {
            sum_mapped(pixels, space, conversion, pairs, levels, encoded)
        }
    };
    let part = count.div_ceil(threads(count, PIXELS_PER_THREAD)) * 4;
    if pixels.len() <= part {
        return Some(run(pixels));
    }
    let sums = Mutex::new([0; 3]);
    share(pixels.chunks(part), |part| {
        let part = run(part);
        let mut sums = sums.lock().unwrap_or_else(PoisonError::into_inner);
        *sums = std::array::from_fn(|i| sums[i] + part[i]);
    });
    Some(sums.into_inner().unwrap_or_else(PoisonError::into_inner))
}

pub fn average_color(pixels: &[u8], from: ColorSpace, to: ColorSpace) -> Option<Color> {
    let sums = color_sums(pixels, from, to)?;
    let count = pixels.len() / 4;
    let [r, g, b] = sums.map(|sum| ((sum + count / 2) / count) as f64 / 255.0);
    Some(Color { space: to, components: [r, g, b, 1.0] })
}
