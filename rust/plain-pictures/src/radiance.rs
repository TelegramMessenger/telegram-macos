use crate::exposure::{is_valid, number, power_of_two};
use crate::limits::{HEADER_BYTES, is_valid_source, needed_bytes};
use crate::rows::drawn;
use crate::{IsCancelled, Shrink};
use telegram_tiff_pictures::{Part, Size};

const MAGIC: [&[u8]; 2] = [b"#?RADIANCE", b"#?RGBE"];
const FORMAT: &[u8] = b"32-bit_rle_rgbe";
const MOST_HEADER_LINES: usize = 256;
const MOST_LINE_BYTES: usize = 1024;
const MOST_SIZE_BYTES: usize = 128;
const EXPONENT_BIAS: i32 = 136;
const PACKED_WIDTHS: std::ops::RangeInclusive<usize> = 8..=0x7fff;
const MOST_REPEAT_SHIFT: usize = 16;
const TABLE_SIZE: usize = 1 << 16;
const TABLE_USES: usize = 1 << 12;

pub struct RadiancePicture<'a> {
    pub width: usize,
    pub height: usize,
    is_bottom_up: bool,
    is_mirrored: bool,
    inverse_exposure: f64,
    offset: usize,
    bytes: &'a [u8],
}

fn line<'a>(rest: &mut &'a [u8], most: usize) -> Option<&'a [u8]> {
    let end = rest.iter().take(most + 1).position(|byte| *byte == b'\n')?;
    let line = &rest[..end];
    *rest = &rest[end + 1..];
    let line = line.strip_suffix(b"\r").unwrap_or(line);
    let name = line.split(|byte| *byte == b'=').next()?;
    (line.starts_with(b"#") || name.is_ascii()).then_some(line)
}

impl<'a> RadiancePicture<'a> {
    pub fn matches(bytes: &[u8]) -> bool {
        MAGIC.iter().any(|magic| bytes.strip_prefix(*magic).is_some_and(|rest| matches!(rest, [b'\n' | b'\r', ..])))
    }

    pub fn new(bytes: &'a [u8]) -> Option<Self> {
        let header = &bytes[..bytes.len().min(HEADER_BYTES)];
        let mut rest = header;
        if !MAGIC.contains(&line(&mut rest, MOST_LINE_BYTES)?) {
            return None;
        }
        let mut has_format = false;
        let mut exposure = 1.0;
        let mut lines = 0;
        loop {
            lines += 1;
            let line = line(&mut rest, MOST_LINE_BYTES).filter(|_| lines <= MOST_HEADER_LINES)?;
            if line.is_empty() {
                break;
            }
            if let Some(format) = line.strip_prefix(b"FORMAT=") {
                has_format = format.trim_ascii() == FORMAT;
                has_format.then_some(())?;
            } else if let Some(value) = line.strip_prefix(b"EXPOSURE=") {
                let value = number(str::from_utf8(value.trim_ascii()).ok()?)?;
                exposure = Some(exposure * value).filter(|value| is_valid(*value))?;
            }
        }
        let resolution = str::from_utf8(line(&mut rest, MOST_SIZE_BYTES)?).ok()?;
        let words = resolution.split(' ').filter(|word| !word.is_empty());
        let words: [&str; 4] = words.collect::<Vec<_>>().try_into().ok()?;
        let is_bottom_up = words[0] == "+Y";
        let is_mirrored = words[2] == "-X";
        let size = Size { width: words[3].parse().ok()?, height: words[1].parse().ok()? };
        let offset = header.len() - rest.len();
        let is_valid = has_format
            && (is_bottom_up || words[0] == "-Y")
            && (is_mirrored || words[2] == "+X")
            && is_valid_source(size)
            && offset < bytes.len();
        is_valid.then_some(Self {
            width: size.width,
            height: size.height,
            is_bottom_up,
            is_mirrored,
            inverse_exposure: 1.0 / exposure,
            offset,
            bytes,
        })
    }

    pub fn needed_bytes(&self, target: Size) -> usize {
        self.bytes.len() + self.width * 4 + needed_bytes(self.size(), target)
    }

    fn size(&self) -> Size {
        Size { width: self.width, height: self.height }
    }

    pub fn premultiplied_bgra(&self, target: Size, is_cancelled: IsCancelled, shrink: Shrink) -> Option<Vec<u8>> {
        let tones = Tones::new(self.inverse_exposure, self.width * self.height);
        let data = &self.bytes[self.offset..];
        let mut flat = None;
        let mut offsets = Vec::new();
        let large = self.width * self.height >= 1 << 20;
        if large && data.first_chunk().is_some_and(|&header| packed(header, self.width)) {
            let mut rest = data;
            offsets.reserve_exact(self.height);
            for _ in 0..self.height {
                if is_cancelled() {
                    return None;
                }
                let (&header, row) = rest.split_first_chunk()?;
                if !packed(header, self.width) {
                    offsets.clear();
                    break;
                }
                offsets.push(data.len() - rest.len());
                rest = row;
                for _ in 0..4 {
                    unpack(&mut rest, self.width, None)?;
                }
            }
        } else if large && let Some(bytes) = data.get(..self.width * self.height * 4) {
            let pixels = bytes.as_chunks::<4>().0;
            flat = Some(pixels);
            for row in pixels.chunks_exact(self.width) {
                if is_cancelled() {
                    return None;
                }
                if packed(row[0], self.width) || has_repeat(row) {
                    flat = None;
                    break;
                }
            }
        }
        let start = || Reader { rest: data, planes: Vec::new(), pixels: Vec::new() };
        let parallel = flat.is_some() || !offsets.is_empty();
        drawn([self.size(), target], parallel, is_cancelled, shrink, start, |reader, part, row| {
            let other = if self.is_bottom_up { self.height - 1 - row } else { row };
            if let Some(pixels) = flat {
                let start = other * self.width;
                self.draw(Row::Pixels(&pixels[start..start + self.width]), part, row, &tones);
            } else if let Some(&offset) = offsets.get(other) {
                reader.rest = &data[offset..];
                self.draw(reader.read(self.width)?, part, row, &tones);
            } else {
                self.draw(reader.read(self.width)?, part, other, &tones);
            }
            Some(())
        })
    }

    fn draw(&self, row: Row<'_>, part: &mut Part, y: usize, tones: &Tones) {
        part.paint(0..self.width, y, |output| {
            let output = output.as_chunks_mut().0;
            match &tones.table {
                Some(table) => row.paint(output, |index| table[usize::from(index)]),
                None => row.paint(output, |index| tones.tone(index)),
            }
            if self.is_mirrored {
                output.reverse();
            }
        });
    }
}

struct Tones {
    inverse_exposure: f64,
    table: Option<Box<[u8; TABLE_SIZE]>>,
}

impl Tones {
    fn new(inverse_exposure: f64, uses: usize) -> Self {
        let mut tones = Self { inverse_exposure, table: None };
        if uses >= TABLE_USES {
            let mut table = Box::new([0u8; TABLE_SIZE]);
            let mut prev_scale = f64::NAN;
            for exponent in (1..=u8::MAX).rev() {
                let scale = power_of_two(i32::from(exponent) - EXPONENT_BIAS) * inverse_exposure;
                if !is_valid(scale) {
                    prev_scale = f64::NAN;
                    continue;
                }
                let row_start = usize::from(exponent) * 256;
                if scale >= 1.0 && scale <= f64::MAX / 256.0 {
                    table[row_start + 1..row_start + 256].fill(255);
                    prev_scale = scale;
                    continue;
                }
                if scale > f64::MAX / 256.0 {
                    for value in 1..256 {
                        table[row_start + value] = byte(f64::from(value as u8) * scale);
                    }
                    prev_scale = f64::NAN;
                    continue;
                }
                if byte(255.0 * scale) == 0 {
                    break;
                }
                if scale * 255.0 <= 0.0031308 {
                    for value in 1..256 {
                        let light = f64::from(value as u8) * scale;
                        table[row_start + value] = ((light * 12.92) * 255.0).round() as u8;
                    }
                    prev_scale = scale;
                    continue;
                }
                let exact_half = scale >= f64::MIN_POSITIVE && scale * 2.0 == prev_scale;
                if exact_half {
                    let next_start = row_start + 256;
                    for value in (1..256).step_by(2) {
                        let light = f64::from(value as u8) * scale;
                        if light >= 1.0 {
                            table[row_start + value..row_start + 256].fill(255);
                            break;
                        }
                        table[row_start + value] = byte(light);
                        if value + 1 < 256 {
                            table[row_start + value + 1] = table[next_start + (value + 1) / 2];
                        }
                    }
                } else {
                    for value in 1..256 {
                        let light = f64::from(value as u8) * scale;
                        if light >= 1.0 {
                            table[row_start + value..row_start + 256].fill(255);
                            break;
                        }
                        table[row_start + value] = byte(light);
                    }
                }
                prev_scale = scale;
            }
            tones.table = Some(table);
        }
        tones
    }

    fn tone(&self, index: u16) -> u8 {
        let [exponent, value] = index.to_be_bytes();
        if exponent == 0 {
            return 0;
        }
        byte(f64::from(value) * (power_of_two(i32::from(exponent) - EXPONENT_BIAS) * self.inverse_exposure))
    }
}

fn byte(light: f64) -> u8 {
    if !is_valid(light) {
        return 0;
    }
    if light >= 1.0 {
        return 255;
    }
    let level = if light <= 0.0031308 { light * 12.92 } else { 1.055 * light.powf(1.0 / 2.4) - 0.055 };
    (level * 255.0).round() as u8
}

enum Row<'a> {
    Planes(&'a [u8]),
    Pixels(&'a [[u8; 4]]),
}

impl Row<'_> {
    #[inline(always)]
    fn paint(&self, output: &mut [[u8; 4]], tone: impl Fn(u16) -> u8) {
        let color = |[red, green, blue, exponent]: [u8; 4]| {
            let tone = |value| tone(u16::from_be_bytes([exponent, value]));
            [tone(blue), tone(green), tone(red), 255]
        };
        match self {
            Self::Planes(planes) => {
                let mut planes = planes.chunks_exact(output.len());
                let mut plane = || planes.next().unwrap_or(&[]);
                let colors = plane().iter().zip(plane()).zip(plane()).zip(plane());
                for (output, (((red, green), blue), exponent)) in output.iter_mut().zip(colors) {
                    *output = color([*red, *green, *blue, *exponent]);
                }
            }
            Self::Pixels(pixels) => {
                for (output, pixel) in output.iter_mut().zip(*pixels) {
                    *output = color(*pixel);
                }
            }
        }
    }
}

struct Reader<'a> {
    rest: &'a [u8],
    planes: Vec<u8>,
    pixels: Vec<[u8; 4]>,
}

impl Reader<'_> {
    fn read(&mut self, width: usize) -> Option<Row<'_>> {
        if let Some((&header, rest)) = self.rest.split_first_chunk()
            && packed(header, width)
        {
            if usize::from(u16::from_be_bytes([header[2], header[3]])) != width {
                return None;
            }
            self.rest = rest;
            self.planes.resize(width * 4, 0);
            for plane in self.planes.chunks_exact_mut(width) {
                unpack(&mut self.rest, width, Some(plane))?;
            }
            return Some(Row::Planes(&self.planes));
        }
        if let Some((row, rest)) = self.rest.split_at_checked(width * 4)
            && !has_repeat(row.as_chunks().0)
        {
            self.rest = rest;
            return Some(Row::Pixels(row.as_chunks().0));
        }
        self.pixels.resize(width, [0; 4]);
        repeated(&mut self.rest, &mut self.pixels)?;
        Some(Row::Pixels(&self.pixels))
    }
}

fn packed(header: [u8; 4], width: usize) -> bool {
    matches!(header, [2, 2, 0..0x80, _]) && PACKED_WIDTHS.contains(&width)
}

fn has_repeat(row: &[[u8; 4]]) -> bool {
    row.iter().fold(false, |found, pixel| found | is_repeat(*pixel))
}

fn is_repeat(pixel: [u8; 4]) -> bool {
    u32::from_le_bytes(pixel) << 8 == 0x0101_0100
}

#[inline]
fn unpack(source: &mut &[u8], width: usize, mut plane: Option<&mut [u8]>) -> Option<()> {
    let mut x = 0;
    while x < width {
        let (&count, rest) = source.split_first()?;
        let count = usize::from(count);
        if count == 0 {
            return None;
        }
        if count > 128 {
            let (value, rest) = rest.split_first()?;
            if let Some(out) = &mut plane {
                out.get_mut(x..x + count - 128)?.fill(*value);
            }
            (*source, x) = (rest, x + count - 128);
        } else {
            let (values, rest) = rest.split_at_checked(count)?;
            if let Some(out) = &mut plane {
                out.get_mut(x..x + count)?.copy_from_slice(values);
            }
            (*source, x) = (rest, x + count);
        }
    }
    (x == width).then_some(())
}

fn repeated(source: &mut &[u8], pixels: &mut [[u8; 4]]) -> Option<()> {
    let mut x = 0;
    let mut shift = 0;
    while x < pixels.len() {
        let (pixel, rest) = source.split_first_chunk()?;
        *source = rest;
        if is_repeat(*pixel) {
            if shift > MOST_REPEAT_SHIFT {
                return None;
            }
            let count = usize::from(pixel[3]) << shift;
            let last = pixels[x.checked_sub(1)?];
            pixels.get_mut(x..x + count)?.fill(last);
            (x, shift) = (x + count, shift + 8);
        } else {
            pixels[x] = *pixel;
            (x, shift) = (x + 1, 0);
        }
    }
    Some(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tone_table_matches_direct_evaluation() {
        let exposures = [
            1.0,
            0.5,
            2.0,
            2.5,
            0.001,
            1000.0,
            0.0031308,
            1.0 / 255.0,
            1e-35,
            1e35,
            1e-300,
            1e300,
            f64::MIN_POSITIVE,
            f64::from_bits(1),
            f64::MAX / 255.0,
            f64::MAX / 200.0,
            f64::MAX / 2.0,
            f64::INFINITY,
            0.0,
            -1.0,
            f64::NAN,
        ];
        for exposure in exposures {
            let tones = Tones::new(exposure, TABLE_USES);
            let table = tones.table.as_deref().expect("table");
            for index in 0..=u16::MAX {
                assert_eq!(table[usize::from(index)], tones.tone(index), "exp={exposure:e} idx={index:#06x}");
            }
        }
    }
}
