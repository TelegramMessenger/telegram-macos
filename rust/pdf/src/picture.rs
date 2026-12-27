use crate::{
    Bytes, Dict, File,
    budget::{Budget, Hold, MOST_HELD, nearest, product},
    color::{Color, ColorSpace},
    filters::{ImageKind, LARGEST},
    jbig2, jpeg,
};
use std::collections::HashMap;
use telegram_picture_compression::{FaxReader, Layout, Scheme};

const MOST_PIXELS: usize = 1 << 28;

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
}

fn byte(x: f32) -> u8 {
    (x + 0.5) as u8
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
        for (y, row) in pixels.chunks_exact_mut(width * 4).enumerate() {
            let source = y * self.height / height * self.width;
            let veil = y * mask.height / height * mask.width;
            for (x, pixel) in row.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                let from = (source + x * self.width / width) * 4;
                let share = mask.values[veil + x * mask.width / width];
                for i in 0..3 {
                    let mut level = f32::from(self.pixels[from + i]);
                    if let Some(matte) = matte
                        && share > 0.
                    {
                        level = matte[i] + (level - matte[i]) / share
                    }
                    pixel[i] = byte(level)
                }
                pixel[3] = byte(f32::from(self.pixels[from + 3]) * share);
            }
        }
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

    pub fn read(
        input: Bytes<'a>,
        dict: &Dict<'a>,
        resources: &Dict<'a>,
        file: &mut File<'a>,
        gray: bool,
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
                ImageKind::Jpeg2000 => return None,
            }
        }
        let space = space?;
        let components = space.components();
        if gray && components != 1 || components == 0 || !matches!(bits, 1 | 2 | 4 | 8 | 16) {
            return None;
        }
        let bits = bits as usize;
        let line = (width * bits * components).div_ceil(8);
        let whole = product(&[line, height], LARGEST * 4)?;
        if !file.budget.take(whole.saturating_sub(bytes.len())) {
            return None;
        }
        if bytes.len() < whole {
            let mut data = Vec::with_capacity(whole);
            data.extend_from_slice(&bytes);
            data.resize(whole, if stencil { 255 } else { 0 });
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
        Some(Self { width, height, bits, components, line, bytes, space, stencil, decode, key, smooth })
    }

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
        for y in 0..self.height {
            if !budget.charge(self.width, 2) {
                return None;
            }
            let line = &self.bytes[y * self.line..][..self.line];
            let row = &mut values[y / down * width..][..width];
            if self.components == 1 && add_line(row, line, self.width, across, &levels) {
                continue;
            }
            for x in 0..self.width {
                let value = self.sample(y, x, 0);
                row[x / across] += levels[if self.bits == 16 { value >> 8 } else { value }];
            }
        }
        for (y, row) in values.chunks_exact_mut(width).enumerate() {
            let tall = down.min(self.height - y * down) as f32;
            for (x, value) in row.iter_mut().enumerate() {
                *value /= tall * across.min(self.width - x * across) as f32
            }
        }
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
        let plain = matches!(self.space, ColorSpace::Rgb) && self.bits == 8 && self.decode == [0., 1., 0., 1., 0., 1.];
        if plain
            && self.key.is_none()
            && across == 2
            && down == 2
            && self.width.is_multiple_of(2)
            && self.height.is_multiple_of(2)
        {
            self.half_rgb(&mut pixels, budget)?;
        } else {
            self.rows(&mut pixels, across.min(self.width), down.min(self.height), plain, budget)?;
        }
        let picture = Picture { width, height, pixels, alpha: self.key.is_some(), smooth, _hold: hold };
        if let Some(mask) = mask { picture.masked(mask, matte, budget) } else { Some(picture) }
    }

    fn half_rgb(&self, pixels: &mut [u8], budget: &mut Budget<'_>) -> Option<()> {
        for (source, dest) in self.bytes.chunks_exact(self.line * 2).zip(pixels.chunks_exact_mut(self.width * 2)) {
            if !budget.charge(self.width, 2) || !budget.charge(self.width, 2) {
                return None;
            }
            let (top, bottom) = source.split_at(self.line);
            for ((a, b), out) in
                top.as_chunks::<6>().0.iter().zip(bottom.as_chunks::<6>().0).zip(dest.as_chunks_mut::<4>().0)
            {
                for i in 0..3 {
                    let sum = u16::from(a[i]) + u16::from(b[i]) + u16::from(a[i + 3]) + u16::from(b[i + 3]);
                    out[i] = ((sum + 2) >> 2) as u8;
                }
            }
        }
        Some(())
    }

    fn rows(&self, pixels: &mut [u8], across: usize, down: usize, plain: bool, budget: &mut Budget<'_>) -> Option<()> {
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
        let weight = if small || plain { 2 } else { 4 + self.components * 4 };
        let cost = self.space.cost();
        let mut cache = HashMap::new();
        let mut last = None;
        let mut found = 0;
        let columns = self.width.div_ceil(across);
        let mut sums = vec![[0f32; 4]; columns];
        let mut values = [0.; 32];
        let mut raw = [0usize; 32];
        for (row, dest) in pixels.chunks_exact_mut(columns * 4).enumerate() {
            sums.fill([0.; 4]);
            let start = row * down;
            let end = self.height.min(start + down);
            for y in start..end {
                if !budget.charge(self.width, weight) || !budget.charge(found, cost) {
                    return None;
                }
                found = 0;
                for x in 0..self.width {
                    let mut color = if small {
                        raw[0] = self.sample(y, x, 0);
                        palette[raw[0]]
                    } else if plain {
                        let i = y * self.line + x * 3;
                        let rgb = &self.bytes[i..i + 3];
                        if self.key.is_some() {
                            for j in 0..3 {
                                raw[j] = usize::from(rgb[j])
                            }
                        }
                        [f32::from(rgb[0]), f32::from(rgb[1]), f32::from(rgb[2]), 255.]
                    } else {
                        let mut mark = 0u32;
                        for (i, sample) in raw[..self.components].iter_mut().enumerate() {
                            *sample = self.sample(y, x, i);
                            mark = mark << 8 | if self.bits == 16 { *sample as u32 >> 8 } else { *sample as u32 };
                        }
                        let cached = if self.components > 4 {
                            None
                        } else if let Some((key, previous)) = last
                            && key == mark
                        {
                            Some(previous)
                        } else {
                            cache.get(&mark).copied()
                        };
                        let color = if let Some(color) = cached {
                            color
                        } else {
                            for (i, &(low, step)) in steps.iter().enumerate() {
                                values[i] = low + step * raw[i] as f64
                            }
                            let color = self.space.color(&values[..self.components], budget).map(|x| x * 255.);
                            found += 1;
                            if cache.len() > 1 << 16 {
                                cache.clear()
                            }
                            if self.components <= 4 {
                                cache.insert(mark, color);
                            }
                            color
                        };
                        last = Some((mark, color));
                        color
                    };
                    if let Some(key) = &self.key
                        && (0..self.components).all(|i| (key[2 * i]..=key[2 * i + 1]).contains(&(raw[i] as i64)))
                    {
                        color = [0.; 4]
                    }
                    let sum = &mut sums[x / across];
                    for i in 0..4 {
                        sum[i] += color[i]
                    }
                }
            }
            let tall = (end - start) as f32;
            for (x, (pixel, sum)) in dest.as_chunks_mut::<4>().0.iter_mut().zip(&sums).enumerate() {
                let count = tall * (self.width - x * across).min(across) as f32;
                let mut color = sum.map(|x| x / count);
                let alpha = color[3];
                if alpha > 0. && alpha < 255. {
                    for level in &mut color[..3] {
                        *level *= 255. / alpha
                    }
                }
                *pixel = color.map(byte)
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
                    };
                    for (across, down) in [(1, 1), (2, 3), (7, 5), (57, 2), (64, 4), (200, 9)] {
                        let veil = plate.veil(across, down, &mut budget).expect("veil");
                        let mut sums = vec![0f32; veil.values.len()];
                        for y in 0..5 {
                            for x in 0..width {
                                let sample = plate.sample(y, x, 0);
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
