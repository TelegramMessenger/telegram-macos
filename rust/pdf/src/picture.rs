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
    all: HashMap<u64, Color, Marks>,
    recent: Vec<Option<(u64, Color)>>,
}

impl Shades {
    fn slot(mark: u64) -> usize {
        (mark.wrapping_mul(0x9e37_79b9_7f4a_7c15) >> (64 - RECENT)) as usize
    }

    fn get(&mut self, mark: u64) -> Option<Color> {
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

    fn insert(&mut self, mark: u64, color: Color) {
        if self.all.len() > 1 << 16 {
            self.all.clear();
            self.recent.fill(None);
        }
        self.all.insert(mark, color);
        self.recent[Self::slot(mark)] = Some((mark, color));
    }
}

const fn levels() -> [f32; 256] {
    let mut levels = [0.0; 256];
    let mut i = 0;
    while i < 256 {
        levels[i] = i as f32 / 255.;
        i += 1;
    }
    levels
}

/// Every 8-bit sample as a share of 1, so a pixel is read without dividing.
static LEVELS: [f32; 256] = levels();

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

fn expand_rgb_row(source: &[u8], output: &mut [[u8; 4]]) {
    let count = output.len().min(source.len() / 3);
    let (src_chunks, src_tail) = source[..count * 3].as_chunks::<24>();
    let (dst_chunks, dst_tail) = output[..count].as_chunks_mut::<8>();
    const ALPHA: u32 = 0xff00_0000;
    for (dst, src) in dst_chunks.iter_mut().zip(src_chunks) {
        let words = src.as_chunks::<8>().0;
        let w0 = u64::from_le_bytes(words[0]);
        let w1 = u64::from_le_bytes(words[1]);
        let w2 = u64::from_le_bytes(words[2]);
        let p0 = u64::from((w0 as u32) | ALPHA);
        let p1 = u64::from(((w0 >> 24) as u32) | ALPHA);
        let p2 = u64::from((((w0 >> 48) | (w1 << 16)) as u32) | ALPHA);
        let p3 = u64::from(((w1 >> 8) as u32) | ALPHA);
        let p4 = u64::from(((w1 >> 32) as u32) | ALPHA);
        let p5 = u64::from((((w1 >> 56) | (w2 << 8)) as u32) | ALPHA);
        let p6 = u64::from(((w2 >> 16) as u32) | ALPHA);
        let p7 = u64::from(((w2 >> 40) as u32) | ALPHA);
        let flat = dst.as_flattened_mut();
        flat[0..8].copy_from_slice(&(p0 | (p1 << 32)).to_le_bytes());
        flat[8..16].copy_from_slice(&(p2 | (p3 << 32)).to_le_bytes());
        flat[16..24].copy_from_slice(&(p4 | (p5 << 32)).to_le_bytes());
        flat[24..32].copy_from_slice(&(p6 | (p7 << 32)).to_le_bytes());
    }
    for (pixel, &[r, g, b]) in dst_tail.iter_mut().zip(src_tail.as_chunks::<3>().0) {
        *pixel = [r, g, b, 255];
    }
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

    fn mark(&self, row: usize, col: usize) -> u64 {
        let mark = |sum: u64, sample: usize| sum << self.bits | sample as u64;
        if self.bits == 8 {
            let start = row * self.line + col * self.components;
            self.bytes[start..start + self.components].iter().map(|&b| usize::from(b)).fold(0, mark)
        } else {
            (0..self.components).map(|i| self.sample(row, col, i)).fold(0, mark)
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
                expand_rgb_row(&self.bytes[y * self.line..], output);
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
                if self.bits == 8 && self.components == 1 {
                    self.add_gray(&mut sums, y, across, palette);
                    continue;
                }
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

    /// One row of 8-bit samples added into the sums of `across` samples each. Four whole parts go
    /// together: each sum still adds its levels in order, but the four chains overlap.
    fn add_gray(&self, sums: &mut [Color], row: usize, across: usize, palette: &[Color]) {
        let line = &self.bytes[row * self.line..][..self.width];
        let quads = line.len() / across / 4;
        let (head, rest) = line.split_at(quads * 4 * across);
        let (head_sums, rest_sums) = sums.split_at_mut(quads * 4);
        for (sums, block) in head_sums.chunks_exact_mut(4).zip(head.chunks_exact(across * 4)) {
            let (first, second) = block.split_at(across * 2);
            let ((a, b), (c, d)) = (first.split_at(across), second.split_at(across));
            let mut at = [sums[0], sums[1], sums[2], sums[3]];
            for (((&a, &b), &c), &d) in a.iter().zip(b).zip(c).zip(d) {
                for (sum, value) in at.iter_mut().zip([a, b, c, d]) {
                    for (sum, level) in sum.iter_mut().zip(palette[usize::from(value)]) {
                        *sum += level
                    }
                }
            }
            sums.copy_from_slice(&at);
        }
        for (sum, part) in rest_sums.iter_mut().zip(rest.chunks(across)) {
            for &value in part {
                for (sum, level) in sum.iter_mut().zip(palette[usize::from(value)]) {
                    *sum += level
                }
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

    pub(crate) fn mapped(&self, curves: &[[u8; 256]; 3], budget: &mut Budget<'_>) -> Option<Picture> {
        let hold = budget.hold(self.pixels.len())?;
        if !budget.charge(self.pixels.len() / 4, 2) {
            return None;
        }
        let mut pixels = self.pixels.clone();
        for pixel in pixels.as_chunks_mut::<4>().0 {
            for (level, curve) in pixel.iter_mut().zip(curves) {
                *level = curve[usize::from(*level)];
            }
        }
        Some(Picture { pixels, _hold: hold, ..*self })
    }

    fn pixel(&self, x: usize, y: usize, premultiply: bool) -> Color {
        let start = (y * self.width + x) * 4;
        let mut color: Color = std::array::from_fn(|i| LEVELS[usize::from(self.pixels[start + i])]);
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
            // Four whole parts at a time: each sum still adds its samples in order, but the four
            // chains overlap instead of each add waiting for the one before it.
            let quads = (line.len() / across).min(sums.len()) / 4;
            let (head, tail) = sums.split_at_mut(quads * 4);
            for (sums, block) in head.chunks_exact_mut(4).zip(line.chunks_exact(across * 4)) {
                let (first, second) = block.split_at(across * 2);
                let ((a, b), (c, d)) = (first.split_at(across), second.split_at(across));
                let mut at = [sums[0], sums[1], sums[2], sums[3]];
                for (((&a, &b), &c), &d) in a.iter().zip(b).zip(c).zip(d) {
                    at[0] += levels[usize::from(a)];
                    at[1] += levels[usize::from(b)];
                    at[2] += levels[usize::from(c)];
                    at[3] += levels[usize::from(d)];
                }
                sums.copy_from_slice(&at);
            }
            for (sum, part) in tail.iter_mut().zip(line[quads * 4 * across..].chunks(across)) {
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
        let columns = self.width.div_ceil(across);
        if plain {
            let key = self.key.as_deref().and_then(|key| key.first_chunk::<6>().copied());
            let is_key = |rgb: [u8; 3]| {
                key.is_some_and(|[r0, r1, g0, g1, b0, b1]| {
                    (r0..=r1).contains(&i64::from(rgb[0]))
                        && (g0..=g1).contains(&i64::from(rgb[1]))
                        && (b0..=b1).contains(&i64::from(rgb[2]))
                })
            };
            if across == 1 && down == 1 {
                for (y, dest) in pixels.chunks_exact_mut(columns * 4).enumerate() {
                    if !budget.charge(self.width, weight) {
                        return None;
                    }
                    let row_rgb = samples.bytes[y * samples.line..][..self.width * 3].as_chunks::<3>().0;
                    for (out, &rgb) in dest.as_chunks_mut::<4>().0.iter_mut().zip(row_rgb) {
                        *out = if is_key(rgb) { [0; 4] } else { [rgb[0], rgb[1], rgb[2], 255] };
                    }
                }
                return Some(());
            }
            let mut sums = vec![[0f32; 4]; columns];
            for (row, dest) in pixels.chunks_exact_mut(columns * 4).enumerate() {
                sums.fill([0.; 4]);
                let lines = samples.lines(row, down);
                let tall = lines.len() as f32;
                for y in lines {
                    if !budget.charge(self.width, weight) {
                        return None;
                    }
                    let row_rgb = samples.bytes[y * samples.line..][..self.width * 3].as_chunks::<3>().0;
                    for (sum, part) in sums.iter_mut().zip(row_rgb.chunks(across)) {
                        for &rgb in part {
                            if !is_key(rgb) {
                                sum[0] += f32::from(rgb[0]);
                                sum[1] += f32::from(rgb[1]);
                                sum[2] += f32::from(rgb[2]);
                                sum[3] += 255.;
                            }
                        }
                    }
                }
                for (x, (out, &sum)) in dest.as_chunks_mut::<4>().0.iter_mut().zip(&sums).enumerate() {
                    *out = mean(sum, tall * (self.width - x * across).min(across) as f32);
                }
            }
            return Some(());
        }
        let kept = self.components <= 4;
        let mut shades = if kept {
            Some(Shades { all: HashMap::with_hasher(Marks::new()), recent: vec![None; 1 << RECENT] })
        } else {
            None
        };
        let mut found = 0;
        let one_to_one = across == 1 && down == 1;
        let mut sums = if one_to_one { Vec::new() } else { vec![[0f32; 4]; columns] };
        let mut values = [0.; 32];
        let key = self.key.as_deref();
        for (row, dest) in pixels.chunks_exact_mut(columns * 4).enumerate() {
            if !one_to_one {
                sums.fill([0.; 4]);
            }
            let lines = samples.lines(row, down);
            let tall = lines.len() as f32;
            for y in lines {
                if !budget.charge(self.width, weight) || !budget.charge(found, cost) {
                    return None;
                }
                found = 0;
                let mut bucket = 0;
                let mut left = across;
                let out_row = if one_to_one { dest.as_chunks_mut::<4>().0 } else { &mut [] };
                let row_start = y * samples.line;
                for x in 0..self.width {
                    let mark = if samples.bits == 8 && samples.components == 4 {
                        let start = row_start + x * 4;
                        let px = [
                            samples.bytes[start],
                            samples.bytes[start + 1],
                            samples.bytes[start + 2],
                            samples.bytes[start + 3],
                        ];
                        u64::from(u32::from_be_bytes(px))
                    } else {
                        samples.mark(y, x)
                    };
                    let mut color = if let Some(shades) = shades.as_mut()
                        && let Some(color) = shades.get(mark)
                    {
                        color
                    } else {
                        for (i, &(low, step)) in steps.iter().enumerate() {
                            values[i] = low + step * samples.sample(y, x, i) as f64;
                        }
                        let color = self.space.color(&values[..self.components], budget).map(|x| x * 255.);
                        found += 1;
                        if let Some(shades) = shades.as_mut() {
                            shades.insert(mark, color);
                        }
                        color
                    };
                    if let Some(key) = key
                        && (0..self.components)
                            .all(|i| (key[2 * i]..=key[2 * i + 1]).contains(&(samples.sample(y, x, i) as i64)))
                    {
                        color = [0.; 4];
                    }
                    if one_to_one {
                        out_row[x] = if color[3] == 255. { color.map(byte) } else { mean(color, 1.) };
                    } else {
                        if left == 0 {
                            bucket += 1;
                            left = across;
                        }
                        left -= 1;
                        for (sum, level) in sums[bucket].iter_mut().zip(color) {
                            *sum += level;
                        }
                    }
                }
            }
            if !one_to_one {
                for (x, (pixel, &sum)) in dest.as_chunks_mut::<4>().0.iter_mut().zip(&sums).enumerate() {
                    *pixel = mean(sum, tall * (self.width - x * across).min(across) as f32);
                }
            }
        }
        Some(())
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn sample_levels_are_the_quotients_of_255() {
        for (sample, level) in LEVELS.iter().enumerate() {
            assert_eq!(level.to_bits(), (sample as u8 as f32 / 255.).to_bits());
        }
    }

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

    #[test]
    fn fast_row_paths_match_reference_across_spaces_keys_and_partial_buckets() {
        let reference = |plate: &Plate<'_>, across: usize, down: usize| -> Vec<u8> {
            let mut budget = Budget::new(1 << 30, &|| false);
            let samples = plate.samples();
            let highest = ((1 << plate.bits) - 1) as f64;
            let steps: Vec<_> =
                plate.decode.as_chunks::<2>().0.iter().take(plate.components).map(|[a, b]| (*a, (b - a) / highest)).collect();
            let columns = plate.width.div_ceil(across);
            let rows = plate.height.div_ceil(down);
            let mut pixels = vec![255u8; columns * rows * 4];
            let mut sums = vec![[0f32; 4]; columns];
            let mut values = [0.; 32];
            for (row, dest) in pixels.chunks_exact_mut(columns * 4).enumerate() {
                sums.fill([0.; 4]);
                let lines = samples.lines(row, down);
                let tall = lines.len() as f32;
                for y in lines {
                    for x in 0..plate.width {
                        for (i, &(low, step)) in steps.iter().enumerate() {
                            values[i] = low + step * samples.sample(y, x, i) as f64;
                        }
                        let mut color = plate.space.color(&values[..plate.components], &mut budget).map(|v| v * 255.);
                        if let Some(key) = &plate.key
                            && (0..plate.components)
                                .all(|i| (key[2 * i]..=key[2 * i + 1]).contains(&(samples.sample(y, x, i) as i64)))
                        {
                            color = [0.; 4];
                        }
                        for (sum, level) in sums[x / across].iter_mut().zip(color) {
                            *sum += level;
                        }
                    }
                }
                for (x, (out, &sum)) in dest.as_chunks_mut::<4>().0.iter_mut().zip(&sums).enumerate() {
                    *out = mean(sum, tall * (plate.width - x * across).min(across) as f32);
                }
            }
            pixels
        };
        let make_doc = || {
            crate::File::with_options(b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>\n2 0 obj 0", &|| false, &())
                .expect("fixture")
        };
        let check = |plate: Plate<'_>, across: usize, down: usize, label: &str| {
            let mut budget = Budget::new(1 << 30, &|| false);
            let actual = plate.picture(across, down, None, None, false, &mut budget).expect("picture");
            let expected = reference(&plate, across, down);
            assert_eq!(actual.pixels(), expected.as_slice(), "{label} {across}x{down}");
        };
        let rgb_bytes: Vec<u8> = (0..5 * 3 * 3)
            .map(|i| if (i / 3) % 3 == 0 { 10 } else { ((i * 53 + 17) & 255) as u8 })
            .collect();
        let plain_rgb = |key: Option<Vec<i64>>| Plate {
            width: 5,
            height: 3,
            bits: 8,
            components: 3,
            line: 15,
            bytes: Bytes::new(&rgb_bytes),
            space: ColorSpace::Rgb,
            stencil: false,
            decode: vec![0., 1., 0., 1., 0., 1.],
            key,
            smooth: false,
            whole: (5, 3),
            opacity: None,
            premultiplied: false,
        };
        for (across, down) in [(1, 1), (2, 2), (3, 1), (1, 2)] {
            check(plain_rgb(Some(vec![10, 10, 10, 10, 10, 10])), across, down, "rgb_key");
        }
        let wide_bytes: Vec<u8> = (0..257 * 257 * 3).map(|i| ((i * 37 + 11) & 255) as u8).collect();
        check(
            Plate {
                width: 257,
                height: 257,
                bits: 8,
                components: 3,
                line: 257 * 3,
                bytes: Bytes::new(&wide_bytes),
                space: ColorSpace::Rgb,
                stencil: false,
                decode: vec![0., 1., 0., 1., 0., 1.],
                key: None,
                smooth: false,
                whole: (257, 257),
                opacity: None,
                premultiplied: false,
            },
            256,
            256,
            "rgb_large_down",
        );
        let cmyk_bytes: Vec<u8> = (0..5 * 3 * 4)
            .map(|i| if i / 4 == 2 { 0 } else { ((i * 71 + 3) & 255) as u8 })
            .collect();
        for key in [None, Some(vec![0, 0, 0, 0, 0, 0, 0, 0])] {
            for (across, down) in [(1, 1), (2, 2), (3, 2)] {
                check(
                    Plate {
                        width: 5,
                        height: 3,
                        bits: 8,
                        components: 4,
                        line: 20,
                        bytes: Bytes::new(&cmyk_bytes),
                        space: ColorSpace::Cmyk,
                        stencil: false,
                        decode: vec![0., 1., 0., 1., 0., 1., 0., 1.],
                        key: key.clone(),
                        smooth: false,
                        whole: (5, 3),
                        opacity: None,
                        premultiplied: false,
                    },
                    across,
                    down,
                    "cmyk",
                );
            }
        }
        let rgb16_bytes: Vec<u8> =
            (0..5 * 3 * 3).flat_map(|i| (((i * 997 + 13) & 0xffff) as u16).to_be_bytes()).collect();
        for (across, down) in [(1, 1), (2, 2)] {
            check(
                Plate {
                    width: 5,
                    height: 3,
                    bits: 16,
                    components: 3,
                    line: 30,
                    bytes: Bytes::new(&rgb16_bytes),
                    space: ColorSpace::Rgb,
                    stencil: false,
                    decode: vec![0., 1., 0., 1., 0., 1.],
                    key: None,
                    smooth: false,
                    whole: (5, 3),
                    opacity: None,
                    premultiplied: false,
                },
                across,
                down,
                "rgb16",
            );
        }
        let mut file = make_doc();
        let devn_header = b"<</W 5/H 3/CS[/DeviceN[/A/B/C/D/E]/DeviceRGB<</FunctionType 2/Domain[0 1 0 1 0 1 0 1 0 1]/C0[0 0 0]/C1[1 1 1]/N 1>>]>>";
        let Some(crate::Object::Dictionary(dict)) = crate::Lexer::new(devn_header, true).next() else { panic!() };
        let devn_bytes: Vec<u8> = (0..5 * 3 * 5).map(|i| ((i * 41 + 5) & 255) as u8).collect();
        let devn = Plate::read(Bytes::new(&devn_bytes), &dict, &Dict::default(), &mut file, false, [1.; 2]).unwrap();
        check(devn, 1, 1, "devn5");
        let devn2 = Plate::read(Bytes::new(&devn_bytes), &dict, &Dict::default(), &mut file, false, [1.; 2]).unwrap();
        check(devn2, 2, 2, "devn5");
    }

    #[test]
    fn rgb_row_expansion_matches_scalar_across_lengths_and_strides() {
        let scalar = |source: &[u8], output: &mut [[u8; 4]]| {
            for (pixel, &[r, g, b]) in output.iter_mut().zip(source.as_chunks::<3>().0) {
                *pixel = [r, g, b, 255];
            }
        };
        let bytes: Vec<u8> = (0..512usize).map(|i| (i.wrapping_mul(73).wrapping_add(19)) as u8).collect();
        for offset in 0..8 {
            for width in 0..=65 {
                let src = &bytes[offset..offset + width * 3];
                let mut got = vec![[1u8, 2, 3, 4]; width];
                let mut expected = got.clone();
                expand_rgb_row(src, &mut got);
                scalar(src, &mut expected);
                assert_eq!(got, expected, "offset={offset} width={width}");
            }
        }
        let mut short_got = vec![[9u8; 4]; 12];
        let mut short_expected = short_got.clone();
        expand_rgb_row(&bytes[..29], &mut short_got);
        scalar(&bytes[..29], &mut short_expected);
        assert_eq!(short_got, short_expected);

        let rgb_bytes: Vec<u8> = (0..37 * 13 * 3usize).map(|i| (i.wrapping_mul(53).wrapping_add(7)) as u8).collect();
        let plate = Plate {
            width: 37,
            height: 13,
            bits: 8,
            components: 3,
            line: 37 * 3,
            bytes: Bytes::new(&rgb_bytes),
            space: ColorSpace::Rgb,
            stencil: false,
            decode: vec![0., 1., 0., 1., 0., 1.],
            key: None,
            smooth: false,
            whole: (37, 13),
            opacity: None,
            premultiplied: false,
        };
        let mut budget = Budget::new(1 << 30, &|| false);
        let picture = plate.picture(1, 1, None, None, false, &mut budget).expect("picture");
        let mut expected = vec![[0u8; 4]; 37 * 13];
        scalar(&rgb_bytes, &mut expected);
        assert_eq!(picture.pixels(), expected.as_flattened());

        let padded_line = 37 * 3 + 5;
        let mut padded = vec![0xaa; padded_line * 13];
        for y in 0..13 {
            padded[y * padded_line..y * padded_line + 37 * 3]
                .copy_from_slice(&rgb_bytes[y * 37 * 3..(y + 1) * 37 * 3]);
        }
        let padded_plate = Plate { line: padded_line, bytes: Bytes::new(&padded), ..plate };
        let padded_picture = padded_plate.picture(1, 1, None, None, false, &mut budget).expect("padded picture");
        assert_eq!(padded_picture.pixels(), expected.as_flattened());
    }
}
