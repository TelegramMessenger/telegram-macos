use crate::{
    Bytes, Dict, File,
    budget::{Budget, Hold, MOST_HELD, nearest, product},
    color::{Color, ColorSpace},
    filters::{ImageKind, LARGEST},
    function::truncated,
    jbig2, jpeg,
    marks::Marks,
    work::{bands, threads},
};
use path_raster::Point;
use std::{collections::HashMap, ops::Range};
use telegram_jpeg_2000::{Colors, Image, Limits, Options};
use telegram_picture_compression::{FaxReader, Layout, Scheme};

const MOST_PIXELS: usize = 1 << 28;
const RECENT: u32 = 12;

pub struct Picture {
    width: usize,
    height: usize,
    pixels: Vec<u8>,
    alpha: bool,
    smooth: bool,
    _hold: Hold,
}

pub struct Veil {
    width: usize,
    height: usize,
    values: Vec<f32>,
    _hold: Option<Hold>,
}

pub struct Plate<'a> {
    width: usize,
    height: usize,
    bits: usize,
    components: usize,
    line: usize,
    bytes: Bytes<'a>,
    space: ColorSpace<'a>,
    stencil: bool,
    decode: Vec<f64>,
    key: Option<Vec<i64>>,
    smooth: bool,
    whole: (usize, usize),
    opacity: Option<Vec<u8>>,
    premultiplied: bool,
}

#[derive(Clone, Copy)]
struct Samples<'a> {
    bytes: &'a [u8],
    width: usize,
    height: usize,
    bits: usize,
    components: usize,
    line: usize,
}

struct Shades {
    all: HashMap<u32, Color, Marks>,
    recent: Vec<Option<(u32, Color)>>,
}

impl Shades {
    fn slot(mark: u32) -> usize {
        (mark.wrapping_mul(0x9e37_79b1) >> (32 - RECENT)) as usize
    }

    fn get(&mut self, mark: u32) -> Option<Color> {
        let recent = &mut self.recent[Self::slot(mark)];
        if let Some((key, color)) = *recent
            && key == mark
        {
            return Some(color);
        }
        let color = *self.all.get(&mark)?;
        *recent = Some((mark, color));
        Some(color)
    }

    fn insert(&mut self, mark: u32, color: Color) {
        if self.all.len() > 1 << 16 {
            self.all.clear();
            self.recent.fill(None);
        }
        self.all.insert(mark, color);
        self.recent[Self::slot(mark)] = Some((mark, color));
    }
}

fn byte(x: f32) -> u8 {
    truncated(x + 0.5)
}

fn mean(sum: Color, count: f32) -> [u8; 4] {
    let mut color = sum.map(|x| x / count);
    let alpha = color[3];
    if alpha > 0. && alpha < 255. {
        for level in &mut color[..3] {
            *level *= 255. / alpha
        }
    }
    color.map(byte)
}

impl Samples<'_> {
    fn sample(&self, row: usize, col: usize, component: usize) -> usize {
        let index = col * self.components + component;
        let start = row * self.line;
        match self.bits {
            8 => usize::from(self.bytes[start + index]),
            16 => {
                let at = start + index * 2;
                usize::from(u16::from_be_bytes([self.bytes[at], self.bytes[at + 1]]))
            }
            bits => {
                let bit = index * bits;
                (usize::from(self.bytes[start + bit / 8]) >> (8 - bits - bit % 8)) & ((1 << bits) - 1)
            }
        }
    }

    fn mark(&self, row: usize, col: usize) -> u32 {
        let mark = |sum: u32, sample: usize| sum << 8 | sample as u32;
        if self.bits == 8 {
            let start = row * self.line + col * self.components;
            self.bytes[start..start + self.components].iter().map(|&b| usize::from(b)).fold(0, mark)
        } else {
            let shift = self.bits.saturating_sub(8);
            (0..self.components).map(|i| self.sample(row, col, i) >> shift).fold(0, mark)
        }
    }

    fn visit(&self, row: usize, mut visit: impl FnMut(usize, usize)) {
        if self.bits == 8 && self.components == 1 {
            for (x, &value) in self.bytes[row * self.line..][..self.width].iter().enumerate() {
                visit(x, usize::from(value))
            }
        } else {
            for x in 0..self.width {
                visit(x, self.sample(row, x, 0))
            }
        }
    }

    fn lines(&self, row: usize, down: usize) -> Range<usize> {
        row * down..self.height.min((row + 1) * down)
    }

    fn whole(&self, output: &mut [[u8; 4]], first: usize, palette: &[[u8; 4]]) {
        for (y, output) in (first..).zip(output.chunks_exact_mut(self.width)) {
            if palette.is_empty() {
                let source = self.bytes[y * self.line..].as_chunks::<3>().0;
                for (pixel, &[r, g, b]) in output.iter_mut().zip(source) {
                    *pixel = [r, g, b, 255]
                }
            } else {
                self.visit(y, |x, value| output[x] = palette[value])
            }
        }
    }

    fn halves(&self, output: &mut [[u8; 4]], first: usize) {
        for (row, output) in (first..).zip(output.chunks_exact_mut(self.width / 2)) {
            let (top, bottom) = self.bytes[row * 2 * self.line..].split_at(self.line);
            for ((pixel, a), b) in output.iter_mut().zip(top.as_chunks::<6>().0).zip(bottom.as_chunks::<6>().0) {
                for i in 0..3 {
                    let sum = u16::from(a[i]) + u16::from(b[i]) + u16::from(a[i + 3]) + u16::from(b[i + 3]);
                    pixel[i] = ((sum + 2) >> 2) as u8;
                }
                pixel[3] = 255
            }
        }
    }

    fn means(&self, output: &mut [[u8; 4]], first: usize, [across, down]: [usize; 2]) {
        let mut sums = vec![[0u32; 3]; self.width.div_ceil(across)];
        for (row, output) in (first..).zip(output.chunks_exact_mut(sums.len())) {
            let lines = self.lines(row, down);
            let tall = lines.len();
            sums.fill([0; 3]);
            for y in lines {
                let line = &self.bytes[y * self.line..][..self.width * 3];
                for (sum, part) in sums.iter_mut().zip(line.chunks(across * 3)) {
                    for pixel in part.as_chunks::<3>().0 {
                        for i in 0..3 {
                            sum[i] += u32::from(pixel[i])
                        }
                    }
                }
            }
            for (x, (pixel, sum)) in output.iter_mut().zip(&sums).enumerate() {
                let count = (tall * (self.width - x * across).min(across)) as f32;
                let [r, g, b] = sum.map(|level| byte(level as f32 / count));
                *pixel = [r, g, b, 255]
            }
        }
    }

    fn mixes(&self, output: &mut [[u8; 4]], first: usize, [across, down]: [usize; 2], palette: &[Color]) {
        let mut sums = vec![[0.; 4]; self.width.div_ceil(across)];
        for (row, output) in (first..).zip(output.chunks_exact_mut(sums.len())) {
            let lines = self.lines(row, down);
            let tall = lines.len();
            sums.fill([0.; 4]);
            for y in lines {
                self.gather(&mut sums, y, across, |sum, value| {
                    for (sum, level) in sum.iter_mut().zip(palette[value]) {
                        *sum += level
                    }
                })
            }
            for (x, (pixel, &sum)) in output.iter_mut().zip(&sums).enumerate() {
                *pixel = mean(sum, (tall * (self.width - x * across).min(across)) as f32)
            }
        }
    }

    fn gather<Sum>(&self, sums: &mut [Sum], row: usize, across: usize, add: impl Fn(&mut Sum, usize)) {
        let (mut x, mut left) = (0, across);
        self.visit(row, |_, value| {
            if left == 0 {
                (x, left) = (x + 1, across)
            }
            left -= 1;
            add(&mut sums[x], value)
        })
    }
}

impl Picture {
    pub fn width(&self) -> usize {
        self.width
    }
    pub fn height(&self) -> usize {
        self.height
    }
    pub fn pixels(&self) -> &[u8] {
        &self.pixels
    }
    pub fn has_alpha(&self) -> bool {
        self.alpha
    }
    pub fn is_smooth(&self) -> bool {
        self.smooth
    }

    fn pixel(&self, x: usize, y: usize, premultiply: bool) -> Color {
        let start = (y * self.width + x) * 4;
        let mut color: Color = std::array::from_fn(|i| f32::from(self.pixels[start + i]) / 255.);
        if premultiply && self.alpha {
            let alpha = color[3];
            for x in &mut color[..3] {
                *x *= alpha
            }
        }
        color
    }

    pub fn color(&self, u: f64, v: f64) -> Color {
        let (w, h) = (self.width as f64, self.height as f64);
        if !self.smooth {
            return self.pixel(
                nearest(u * w, 0, self.width as i64 - 1) as usize,
                nearest(v * h, 0, self.height as i64 - 1) as usize,
                false,
            );
        }
        let x = (u * w - 0.5).min(w - 1.).max(0.);
        let y = (v * h - 0.5).min(h - 1.).max(0.);
        let (left, top) = (x as usize, y as usize);
        let (right, bottom) = ((left + 1).min(self.width - 1), (top + 1).min(self.height - 1));
        let blend = |a: Color, b: Color, t: f32| -> Color { std::array::from_fn(|i| a[i] * (1. - t) + b[i] * t) };
        let mix_row = |row| blend(self.pixel(left, row, true), self.pixel(right, row, true), (x - left as f64) as f32);
        let mut result = blend(mix_row(top), mix_row(bottom), (y - top as f64) as f32);
        if self.alpha {
            let a = result[3];
            if a <= 0. {
                return [0.; 4];
            }
            for x in &mut result[..3] {
                *x /= a
            }
        }
        result
    }

    fn masked(&self, mask: &Veil, matte: Option<Color>, budget: &mut Budget<'_>) -> Option<Self> {
        let width = self.width.max(mask.width);
        let height = self.height.max(mask.height);
        let size = product(&[width, height, 4], MOST_HELD)?;
        let hold = budget.hold(size)?;
        if !budget.charge(size, 2) {
            return None;
        }
        let mut pixels = vec![0; size];
        let output = pixels.as_chunks_mut::<4>().0;
        let source = self.pixels.as_chunks::<4>().0;
        bands(
            output,
            width,
            threads(width * height),
            |rows| rows.len(),
            |first, output| {
                for (y, row) in (first..).zip(output.chunks_exact_mut(width)) {
                    let source = &source[y * self.height / height * self.width..][..self.width];
                    let veil = &mask.values[y * mask.height / height * mask.width..][..mask.width];
                    for (x, pixel) in row.iter_mut().enumerate() {
                        let color = if self.width == width { source[x] } else { source[x * self.width / width] };
                        let share = if mask.width == width { veil[x] } else { veil[x * mask.width / width] };
                        *pixel = color;
                        if let Some(matte) = matte
                            && share > 0.
                        {
                            for i in 0..3 {
                                pixel[i] = byte(matte[i] + (f32::from(color[i]) - matte[i]) / share)
                            }
                        }
                        pixel[3] = byte(f32::from(color[3]) * share);
                    }
                }
            },
        );
        Some(Self { width, height, pixels, alpha: true, smooth: self.smooth, _hold: hold })
    }
}

impl Veil {
    pub fn width(&self) -> usize {
        self.width
    }
    pub fn height(&self) -> usize {
        self.height
    }
    pub fn values(&self) -> &[f32] {
        &self.values
    }
    pub fn free(self) -> Self {
        Self { _hold: None, ..self }
    }
    pub fn turn(&mut self) {
        for value in &mut self.values {
            *value = 1. - *value
        }
    }
}

fn ones(bytes: &[u8], mut from: usize, to: usize) -> usize {
    let mut found = 0;
    while from < to {
        let count = (to - from).min(56);
        let rest = &bytes[from / 8..];
        let word = rest.first_chunk().copied().unwrap_or_else(|| {
            let mut last = [0; 8];
            last[..rest.len()].copy_from_slice(rest);
            last
        });
        found += (u64::from_be_bytes(word) << (from % 8) >> (64 - count)).count_ones() as usize;
        from += count;
    }
    found
}

fn add_line(sums: &mut [f32], line: &[u8], width: usize, across: usize, levels: &[f32]) -> bool {
    match *levels {
        [none, one] if across > 1 && [none, one].iter().all(|&level| level == 0. || level == 1.) => {
            for (x, sum) in (0..width).step_by(across).zip(sums) {
                let count = across.min(width - x);
                let ones = ones(line, x, x + count);
                *sum += ones as f32 * one + (count - ones) as f32 * none;
            }
        }
        _ if levels.len() == 256 && line.len() == width && across == 1 => {
            for (sum, &sample) in sums.iter_mut().zip(line) {
                *sum += levels[usize::from(sample)];
            }
        }
        _ if levels.len() == 256 && line.len() == width => {
            for (sum, part) in sums.iter_mut().zip(line.chunks(across)) {
                *sum = part.iter().fold(*sum, |sum, &sample| sum + levels[usize::from(sample)]);
            }
        }
        _ => return false,
    }
    true
}

fn fax<'a>(bytes: &[u8], dict: &Dict<'a>, file: &mut File<'a>, height: usize) -> Option<(usize, Vec<u8>)> {
    let rows = file.integer(dict.get("Rows")).unwrap_or(height as i64).max(height as i64);
    let columns = file.integer(dict.get("Columns")).unwrap_or(1728);
    let scheme = file.integer(dict.get("K")).unwrap_or_default();
    let aligned = file.resolve(dict.get("EncodedByteAlign")).flag().unwrap_or(false);
    let black = file.resolve(dict.get("BlackIs1")).flag().unwrap_or(false);
    if !(1..=1 << 16).contains(&columns) || !(1..=1 << 16).contains(&rows) {
        return None;
    }
    let (columns, rows) = (columns as usize, rows as usize);
    let size = product(&[columns.div_ceil(8), rows], file.budget.data())?;
    if !file.budget.take(size) {
        return None;
    }
    let scheme = if scheme < 0 { Scheme::Compared } else { Scheme::Lines { is_compared: scheme > 0 } };
    let layout = Layout { scheme, alignment: if aligned { 8 } else { 1 } };
    let mut output = FaxReader::new(bytes, columns, layout, || !file.budget.charge(columns.max(256), 64)).rows(rows);
    if output.is_empty() {
        return None;
    }
    output.resize(size, 0);
    if !black {
        for b in &mut output {
            *b = !*b
        }
    }
    Some((columns, output))
}

struct Allowance<'a, 'b> {
    budget: &'a mut Budget<'b>,
    hold: Option<Hold>,
    is_full: bool,
}

impl Limits for Allowance<'_, '_> {
    fn spend(&mut self, work: usize) -> bool {
        self.budget.spend(work)
    }
    fn hold(&mut self, bytes: usize) -> bool {
        self.hold = None;
        self.hold = self.budget.hold(bytes);
        self.is_full = self.hold.is_none();
        !self.is_full
    }
}

pub(crate) fn steps([wide, tall]: Point, width: i64, height: i64) -> (usize, usize) {
    fn step(pixels: i64, length: f64) -> usize {
        ((pixels as f64 / length.max(1.)) as usize).clamp(1, 4096)
    }
    (step(width, wide), step(height, tall))
}

fn halvings(step: usize) -> usize {
    let most = step.ilog2() as usize;
    if step >> most.saturating_sub(1) == 3 { most - 1 } else { most }
}

impl<'a> Plate<'a> {
    pub fn width(&self) -> usize {
        self.width
    }
    pub fn height(&self) -> usize {
        self.height
    }
    pub fn is_smooth(&self) -> bool {
        self.smooth
    }
    pub fn is_stencil(&self) -> bool {
        self.stencil
    }
    pub fn is_bitmap(&self) -> bool {
        self.bits == 1
    }
    pub fn space(&self) -> &ColorSpace<'a> {
        &self.space
    }
    pub fn whole(&self) -> (usize, usize) {
        self.whole
    }
    pub fn is_premultiplied(&self) -> bool {
        self.premultiplied
    }

    pub fn opacity(&mut self) -> Option<Self> {
        let bytes = Bytes::owned(self.opacity.take()?);
        let &mut Self { width, height, whole, smooth, .. } = self;
        Some(Self {
            width,
            height,
            bits: 8,
            components: 1,
            line: width,
            bytes,
            space: ColorSpace::Gray,
            stencil: false,
            decode: vec![0., 1.],
            key: None,
            smooth,
            whole,
            opacity: None,
            premultiplied: false,
        })
    }

    pub fn read(
        input: Bytes<'a>,
        dict: &Dict<'a>,
        resources: &Dict<'a>,
        file: &mut File<'a>,
        gray: bool,
        size: Point,
    ) -> Option<Self> {
        let get = |long: &str, short: &str| dict.get(long).or_else(|| dict.get(short));
        let mut width = usize::try_from(file.integer(get("Width", "W"))?).ok()?;
        let mut height = usize::try_from(file.integer(get("Height", "H"))?).ok()?;
        if !(1..=1 << 17).contains(&width) || !(1..=1 << 17).contains(&height) || width * height > MOST_PIXELS {
            return None;
        }
        let decoded = file.decode(input, dict)?;
        let stencil = file.resolve(get("ImageMask", "IM")).flag().unwrap_or(false);
        let mut bits = if stencil { 1 } else { file.integer(get("BitsPerComponent", "BPC")).unwrap_or(8) };
        let mut space =
            if stencil { Some(ColorSpace::Gray) } else { ColorSpace::read(get("ColorSpace", "CS"), resources, file) };
        let mut bytes = decoded.bytes;
        let mut whole = None;
        let mut opacity = None;
        let mut premultiplied = false;
        if let Some(image) = decoded.image {
            let settings = &image.settings;
            match image.kind {
                ImageKind::Jpeg => {
                    let transform = file.integer(settings.get("ColorTransform"));
                    let jpeg = jpeg::decode(&bytes, transform, &mut file.budget)?;
                    width = jpeg.width;
                    height = jpeg.height;
                    bytes = Bytes::owned(jpeg.samples);
                    bits = 8;
                    if space.as_ref().map(ColorSpace::components) != Some(jpeg.components) {
                        space = Some(match jpeg.components {
                            1 => ColorSpace::Gray,
                            3 => ColorSpace::Rgb,
                            _ => ColorSpace::Cmyk,
                        });
                    }
                }
                ImageKind::Fax => {
                    let (columns, data) = fax(&bytes, settings, file, height)?;
                    bits = 1;
                    bytes = Bytes::owned(data);
                    if columns.div_ceil(8) != width.div_ceil(8) {
                        width = columns
                    }
                }
                ImageKind::Jbig2 => {
                    let shared = file.stream(settings.get("JBIG2Globals")).and_then(|stream| file.data(&stream));
                    bytes = Bytes::owned(jbig2::decode(
                        &bytes,
                        shared.as_deref().unwrap_or_default(),
                        width,
                        height,
                        &mut file.budget,
                    )?);
                    bits = 1;
                }
                ImageKind::Jpeg2000 => {
                    let image = Image::open(&bytes)?;
                    let (wide, tall) = image.size();
                    if stencil || product(&[wide, tall], MOST_PIXELS).is_none() {
                        return None;
                    }
                    let (across, down) = steps(size, wide as i64, tall as i64);
                    let indices = matches!(space, Some(ColorSpace::Indexed(_)));
                    let keyed = file.numbers(dict.get("Mask")).is_some();
                    let mut options = Options {
                        halvings: if keyed { 0 } else { halvings(across.min(down)) },
                        indices,
                        channels: space.as_ref().map(ColorSpace::components),
                    };
                    let picture = loop {
                        let mut allowance = Allowance { budget: &mut file.budget, hold: None, is_full: false };
                        if let Some(picture) = image.decode(options, &mut allowance) {
                            break picture;
                        }
                        if !allowance.is_full || indices || options.halvings >= image.most_halvings() {
                            return None;
                        }
                        options.halvings += 1;
                    };
                    let used = file.integer(dict.get("SMaskInData")).unwrap_or_default();
                    opacity = picture.opacity.filter(|_| used == 1 || used == 2);
                    premultiplied = used == 2;
                    if !file.budget.take(picture.samples.len() + opacity.as_ref().map_or(0, Vec::len)) {
                        return None;
                    }
                    whole = Some((wide, tall));
                    width = picture.width;
                    height = picture.height;
                    bytes = Bytes::owned(picture.samples);
                    bits = 8;
                    if space.as_ref().map(ColorSpace::components) != Some(picture.channels) {
                        space = Some(match picture.colors? {
                            Colors::Gray => ColorSpace::Gray,
                            Colors::Rgb => ColorSpace::Rgb,
                            Colors::Cmyk => ColorSpace::Cmyk,
                        });
                    }
                }
            }
        }
        let space = space?;
        let components = space.components();
        if gray && components != 1 || components == 0 || !matches!(bits, 1 | 2 | 4 | 8 | 16) {
            return None;
        }
        let bits = bits as usize;
        let line = (width * bits * components).div_ceil(8);
        let length = product(&[line, height], LARGEST * 4)?;
        if !file.budget.take(length.saturating_sub(bytes.len())) {
            return None;
        }
        if bytes.len() < length {
            let mut data = Vec::with_capacity(length);
            data.extend_from_slice(&bytes);
            data.resize(length, if stencil { 255 } else { 0 });
            bytes = Bytes::owned(data);
        }
        let decode = file
            .numbers(get("Decode", "D"))
            .filter(|v| v.len() >= components * 2)
            .unwrap_or_else(|| space.ranges(bits));
        let smooth = file.resolve(dict.get("Interpolate")).flag().unwrap_or(false);
        let key = file
            .numbers(dict.get("Mask"))
            .filter(|v| v.len() >= components * 2)
            .map(|v| v.into_iter().map(|n| nearest(n, -1, 65536)).collect());
        let whole = whole.unwrap_or((width, height));
        Some(Self {
            width,
            height,
            bits,
            components,
            line,
            bytes,
            space,
            stencil,
            decode,
            key,
            smooth,
            whole,
            opacity,
            premultiplied,
        })
    }

    fn samples(&self) -> Samples<'_> {
        let &Self { width, height, bits, components, line, ref bytes, .. } = self;
        Samples { bytes, width, height, bits, components, line }
    }

    fn dimensions(&self, across: usize, down: usize) -> Option<(usize, usize)> {
        if across == 0 || down == 0 {
            return None;
        }
        Some((self.width.div_ceil(across), self.height.div_ceil(down)))
    }

    pub fn veil(&self, across: usize, down: usize, budget: &mut Budget<'_>) -> Option<Veil> {
        let (width, height) = self.dimensions(across, down)?;
        let hold = budget.hold(width * height * 4)?;
        let mut values = vec![0.; width * height];
        let low = self.decode[0];
        let step = (self.decode[1] - low) / ((1 << self.bits) - 1) as f64;
        let levels: Vec<_> = (0..1 << self.bits.min(8))
            .map(|i| {
                let n = if self.bits == 16 { i * 257 } else { i };
                crate::function::bounded(low + step * f64::from(n), 0., 1.) as f32
            })
            .collect();
        let samples = self.samples();
        let shift = self.bits.saturating_sub(8);
        let allowed = |rows: Range<usize>| {
            let ready = rows.clone().flat_map(|row| samples.lines(row, down)).all(|_| budget.charge(self.width, 2));
            if ready { rows.len() } else { 0 }
        };
        bands(&mut values, width, threads(self.width * self.height), allowed, |first, output| {
            for (row, output) in (first..).zip(output.chunks_exact_mut(width)) {
                let lines = samples.lines(row, down);
                let tall = lines.len() as f32;
                for y in lines {
                    let line = &samples.bytes[y * samples.line..][..samples.line];
                    if !(samples.components == 1 && add_line(output, line, samples.width, across, &levels)) {
                        samples.gather(output, y, across, |sum, value| *sum += levels[value >> shift])
                    }
                }
                for (x, value) in output.iter_mut().enumerate() {
                    *value /= tall * across.min(samples.width - x * across) as f32
                }
            }
        })
        .then_some(())?;
        Some(Veil { width, height, values, _hold: Some(hold) })
    }

    pub fn picture(
        &self,
        across: usize,
        down: usize,
        mask: Option<&Veil>,
        matte: Option<Color>,
        smooth: bool,
        budget: &mut Budget<'_>,
    ) -> Option<Picture> {
        let (width, height) = self.dimensions(across, down)?;
        let hold = budget.hold(width * height * 4)?;
        let mut pixels = vec![255; width * height * 4];
        self.rows(&mut pixels, across.min(self.width), down.min(self.height), budget)?;
        let picture = Picture { width, height, pixels, alpha: self.key.is_some(), smooth, _hold: hold };
        if let Some(mask) = mask { picture.masked(mask, matte, budget) } else { Some(picture) }
    }

    fn rows(&self, pixels: &mut [u8], across: usize, down: usize, budget: &mut Budget<'_>) -> Option<()> {
        let plain = matches!(self.space, ColorSpace::Rgb) && self.bits == 8 && self.decode == [0., 1., 0., 1., 0., 1.];
        let highest = ((1 << self.bits) - 1) as f64;
        let steps: Vec<_> =
            self.decode.as_chunks::<2>().0.iter().take(self.components).map(|[a, b]| (*a, (b - a) / highest)).collect();
        let small = self.components == 1 && self.bits <= 8;
        let mut palette = Vec::new();
        if small {
            for i in 0..1 << self.bits {
                palette.push(self.space.color(&[steps[0].0 + steps[0].1 * f64::from(i)], budget).map(|x| x * 255.));
            }
        }
        let samples = self.samples();
        if small || plain && self.key.is_none() && across * down < 1 << 16 {
            if let Some(key) = &self.key {
                for (color, value) in palette.iter_mut().zip(0..) {
                    if (key[0]..=key[1]).contains(&value) {
                        *color = [0.; 4]
                    }
                }
            }
            let ready: Vec<_> = palette.iter().map(|&color| mean(color, 1.)).collect();
            let allowed = |rows: Range<usize>| {
                let ready = rows.clone().flat_map(|row| samples.lines(row, down)).all(|_| budget.charge(self.width, 2));
                if ready { rows.len() } else { 0 }
            };
            let output = pixels.as_chunks_mut::<4>().0;
            let threads = threads(self.width * self.height);
            let even = self.width.is_multiple_of(2) && self.height.is_multiple_of(2);
            return bands(output, self.width.div_ceil(across), threads, allowed, |first, output| {
                match [across, down] {
                    [1, 1] => samples.whole(output, first, &ready),
                    steps if small => samples.mixes(output, first, steps, &palette),
                    [2, 2] if even => samples.halves(output, first),
                    steps => samples.means(output, first, steps),
                }
            })
            .then_some(());
        }
        let weight = if plain { 2 } else { 4 + self.components * 4 };
        let cost = self.space.cost();
        let kept = self.components <= 4;
        let mut shades = Shades { all: HashMap::with_hasher(Marks::new()), recent: vec![None; 1 << RECENT] };
        let mut found = 0;
        let columns = self.width.div_ceil(across);
        let mut sums = vec![[0f32; 4]; columns];
        let mut values = [0.; 32];
        for (row, dest) in pixels.chunks_exact_mut(columns * 4).enumerate() {
            sums.fill([0.; 4]);
            let lines = samples.lines(row, down);
            let tall = lines.len() as f32;
            for y in lines {
                if !budget.charge(self.width, weight) || !budget.charge(found, cost) {
                    return None;
                }
                found = 0;
                for x in 0..self.width {
                    let mark = samples.mark(y, x);
                    let mut color = if plain {
                        let [_, r, g, b] = mark.to_be_bytes();
                        [f32::from(r), f32::from(g), f32::from(b), 255.]
                    } else if kept && let Some(color) = shades.get(mark) {
                        color
                    } else {
                        for (i, &(low, step)) in steps.iter().enumerate() {
                            values[i] = low + step * samples.sample(y, x, i) as f64
                        }
                        let color = self.space.color(&values[..self.components], budget).map(|x| x * 255.);
                        found += 1;
                        if kept {
                            shades.insert(mark, color)
                        }
                        color
                    };
                    if let Some(key) = &self.key
                        && (0..self.components)
                            .all(|i| (key[2 * i]..=key[2 * i + 1]).contains(&(samples.sample(y, x, i) as i64)))
                    {
                        color = [0.; 4]
                    }
                    for (sum, level) in sums[x / across].iter_mut().zip(color) {
                        *sum += level
                    }
                }
            }
            for (x, (pixel, &sum)) in dest.as_chunks_mut::<4>().0.iter_mut().zip(&sums).enumerate() {
                *pixel = mean(sum, tall * (self.width - x * across).min(across) as f32)
            }
        }
        Some(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_veil_adds_up_whole_rows_as_single_samples() {
        let bytes: Vec<_> = (0..4096u32).map(|i| (i.wrapping_mul(2_654_435_761) >> 21) as u8).collect();
        let mut budget = Budget::new(1 << 30, &|| false);
        for bits in [1, 2, 4, 8, 16] {
            for width in [1usize, 2, 7, 8, 9, 63, 64, 65, 130] {
                for decode in [[0., 1.], [1., 0.], [1., 1.], [0.25, 0.75], [-1., 2.]] {
                    let line = (width * bits).div_ceil(8);
                    let plate = Plate {
                        width,
                        height: 5,
                        bits,
                        components: 1,
                        line,
                        bytes: Bytes::new(&bytes[..line * 5]),
                        space: ColorSpace::Gray,
                        stencil: true,
                        decode: decode.to_vec(),
                        key: None,
                        smooth: false,
                        whole: (width, 5),
                        opacity: None,
                        premultiplied: false,
                    };
                    let samples = plate.samples();
                    for (across, down) in [(1, 1), (2, 3), (7, 5), (57, 2), (64, 4), (200, 9)] {
                        let veil = plate.veil(across, down, &mut budget).expect("veil");
                        let mut sums = vec![0f32; veil.values.len()];
                        for y in 0..5 {
                            for x in 0..width {
                                let sample = samples.sample(y, x, 0);
                                let (sample, most) =
                                    if bits == 16 { (sample / 256 * 257, 65535) } else { (sample, (1 << bits) - 1) };
                                let level = decode[0] + (decode[1] - decode[0]) / f64::from(most) * sample as f64;
                                sums[y / down * veil.width + x / across] += level.clamp(0., 1.) as f32;
                            }
                        }
                        for (i, sum) in sums.iter_mut().enumerate() {
                            let (x, y) = (i % veil.width * across, i / veil.width * down);
                            *sum /= down.min(5 - y) as f32 * across.min(width - x) as f32;
                        }
                        assert_eq!(veil.values, sums, "{bits} {width} {decode:?} {across} {down}");
                    }
                }
            }
        }
    }
}
