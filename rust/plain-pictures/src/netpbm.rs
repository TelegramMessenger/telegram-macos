use crate::limits::{HEADER_BYTES, MAXIMUM_SIDE, is_valid_source, needed_bytes};
use crate::rows::drawn;
use crate::text::{Kind, Samples, Text, is_space};
use crate::{IsCancelled, Shrink};
use telegram_tiff_pictures::{Part, Size};

const MOST_LEVEL: usize = 65535;

#[derive(Clone, Copy, PartialEq)]
enum Tones {
    Bits,
    Gray,
    Rgb,
}

pub struct NetpbmPicture<'a> {
    pub width: usize,
    pub height: usize,
    tones: Tones,
    is_text: bool,
    most: usize,
    offset: usize,
    bytes: &'a [u8],
}

impl<'a> NetpbmPicture<'a> {
    pub fn matches(bytes: &[u8]) -> bool {
        matches!(bytes, [b'P', b'1'..=b'6', next, ..] if is_space(*next) || *next == b'#')
    }

    pub fn new(bytes: &'a [u8]) -> Option<Self> {
        if !Self::matches(bytes) {
            return None;
        }
        let mut header = Text { bytes: &bytes[..bytes.len().min(HEADER_BYTES)], place: 2 };
        let (width, height) = (header.number(MAXIMUM_SIDE)?, header.number(MAXIMUM_SIDE)?);
        let tones = match bytes[1] {
            b'1' | b'4' => Tones::Bits,
            b'2' | b'5' => Tones::Gray,
            _ => Tones::Rgb,
        };
        let most = if tones == Tones::Bits { 1 } else { header.number(MOST_LEVEL)? };
        if most == 0 || !is_valid_source(Size { width, height }) {
            return None;
        }
        let is_text = bytes[1] <= b'3';
        if !is_text {
            header.skip_comment()?;
            is_space(*header.bytes.get(header.place)?).then_some(())?;
            header.place += 1;
        }
        let offset = header.place;
        let picture = Self { width, height, tones, is_text, most, offset, bytes };
        let least = if is_text { 1 } else { picture.row_bytes() * height };
        (bytes.len() - offset >= least).then_some(picture)
    }

    pub fn needed_bytes(&self, target: Size) -> usize {
        self.bytes.len() + needed_bytes(self.size(), target)
    }

    pub fn premultiplied_bgra(&self, target: Size, is_cancelled: IsCancelled, shrink: Shrink) -> Option<Vec<u8>> {
        let sizes = [self.size(), target];
        if !self.is_text && self.most == MOST_LEVEL {
            return drawn(
                sizes,
                true,
                is_cancelled,
                shrink,
                || (),
                |_, part, y| {
                    let source = self.row(y);
                    part.paint(0..self.width, y, |output| {
                        let output = output.as_chunks_mut::<4>().0.iter_mut();
                        if self.tones == Tones::Rgb {
                            for (pixel, &[r, g, b]) in output.zip(source.as_chunks::<2>().0.as_chunks::<3>().0) {
                                *pixel = [level(b), level(g), level(r), 255];
                            }
                        } else {
                            for (pixel, &gray) in output.zip(source.as_chunks().0) {
                                let value = level(gray);
                                *pixel = [value, value, value, 255];
                            }
                        }
                    });
                    Some(())
                },
            );
        }
        if !self.is_text && self.most != 255 && self.tones != Tones::Bits {
            let most = self.most;
            let mapper = Scaler::new(most);
            let is_wide = most > 255;
            return drawn(
                sizes,
                true,
                is_cancelled,
                shrink,
                || (),
                |_, part, y| {
                    let source = self.row(y);
                    let mut highest = 0u16;
                    part.paint(0..self.width, y, |output| {
                        let output = output.as_chunks_mut::<4>().0.iter_mut();
                        if is_wide {
                            if self.tones == Tones::Rgb {
                                for (pixel, &[r, g, b]) in output.zip(source.as_chunks::<2>().0.as_chunks::<3>().0) {
                                    let (r, g, b) = (u16::from_be_bytes(r), u16::from_be_bytes(g), u16::from_be_bytes(b));
                                    highest = highest.max(r).max(g).max(b);
                                    *pixel = [mapper.map(b), mapper.map(g), mapper.map(r), 255];
                                }
                            } else {
                                for (pixel, &gray) in output.zip(source.as_chunks::<2>().0) {
                                    let gray = u16::from_be_bytes(gray);
                                    highest = highest.max(gray);
                                    let value = mapper.map(gray);
                                    *pixel = [value, value, value, 255];
                                }
                            }
                        } else if self.tones == Tones::Rgb {
                            for (pixel, &[r, g, b]) in output.zip(source.as_chunks::<3>().0) {
                                highest = highest.max(u16::from(r)).max(u16::from(g)).max(u16::from(b));
                                *pixel = [mapper.map(u16::from(b)), mapper.map(u16::from(g)), mapper.map(u16::from(r)), 255];
                            }
                        } else {
                            for (pixel, &gray) in output.zip(source) {
                                highest = highest.max(u16::from(gray));
                                let value = mapper.map(u16::from(gray));
                                *pixel = [value, value, value, 255];
                            }
                        }
                    });
                    (usize::from(highest) <= most).then_some(())
                },
            );
        }
        let start = || Reader {
            text: Text { bytes: self.bytes, place: self.offset },
            samples: Samples::default(),
            row: vec![0; self.width * self.channels()],
        };
        if self.is_text
            && self.tones != Tones::Bits
            && self.width * self.height >= 1 << 20
            && crate::limits::is_valid_target(self.size(), target)
            && std::thread::available_parallelism().is_ok_and(|n| n.get() > 1)
        {
            let text = Text { bytes: self.bytes, place: self.offset };
            let offsets = text.row_offsets(self.width * self.channels(), self.height, is_cancelled)?;
            if !offsets.is_empty() {
                return drawn(sizes, true, is_cancelled, shrink, start, |reader, part, y| {
                    if y == part.rows().start {
                        reader.text.place = offsets[y];
                        reader.samples = Samples::default();
                    }
                    self.draw(reader, part, y)
                });
            }
        }
        let draw = |reader: &mut Reader, part: &mut Part, y| self.draw(reader, part, y);
        drawn(sizes, !self.is_text, is_cancelled, shrink, start, draw)
    }

    fn size(&self) -> Size {
        Size { width: self.width, height: self.height }
    }

    fn channels(&self) -> usize {
        if self.tones == Tones::Rgb { 3 } else { 1 }
    }

    fn row_bytes(&self) -> usize {
        match self.tones {
            Tones::Bits => self.width.div_ceil(8),
            _ => self.width * self.channels() * if self.most > 255 { 2 } else { 1 },
        }
    }

    fn row(&self, y: usize) -> &[u8] {
        let count = self.row_bytes();
        &self.bytes[self.offset + y * count..][..count]
    }

    fn draw(&self, reader: &mut Reader, part: &mut Part, y: usize) -> Option<()> {
        let Reader { text, samples, row } = reader;
        let values = if self.is_text {
            let kind = if self.tones == Tones::Bits { Kind::Bits } else { Kind::Numbers { most: self.most } };
            scale(text.read(samples, row.len(), kind)?.iter().copied(), self.most, row)?;
            if self.tones == Tones::Bits {
                row.iter_mut().for_each(|value| *value = !*value);
            }
            &*row
        } else {
            let source = self.row(y);
            if self.tones == Tones::Bits {
                spread(source, row);
                &*row
            } else if self.most > 255 {
                scale(source.as_chunks().0.iter().map(|pair| u16::from_be_bytes(*pair)), self.most, row)?;
                &*row
            } else if self.most < 255 {
                scale(source.iter().map(|value| u16::from(*value)), self.most, row)?;
                &*row
            } else {
                source
            }
        };
        part.paint(0..self.width, y, |output| {
            let output = output.as_chunks_mut::<4>().0.iter_mut();
            if self.tones == Tones::Rgb {
                for (output, [red, green, blue]) in output.zip(values.as_chunks().0) {
                    *output = [*blue, *green, *red, 255];
                }
            } else {
                for (output, value) in output.zip(values) {
                    *output = [*value, *value, *value, 255];
                }
            }
        });
        Some(())
    }
}

struct Reader<'a> {
    text: Text<'a>,
    samples: Samples,
    row: Vec<u8>,
}

fn level(bytes: [u8; 2]) -> u8 {
    (u16::from_be_bytes(bytes).saturating_add(128) / 257) as u8
}

struct Scaler {
    step: u64,
    bias: u64,
}

impl Scaler {
    const SHIFT: u32 = 40;

    fn new(most: usize) -> Self {
        let recip = (1u64 << Self::SHIFT).div_ceil(most as u64);
        Self { step: 255 * recip, bias: (most as u64 / 2) * recip }
    }

    #[inline(always)]
    fn map(&self, value: u16) -> u8 {
        (u64::from(value).wrapping_mul(self.step).wrapping_add(self.bias) >> Self::SHIFT) as u8
    }
}

fn scale(values: impl Iterator<Item = u16>, most: usize, output: &mut [u8]) -> Option<()> {
    let mut highest = 0;
    if most == 255 {
        for (output, value) in output.iter_mut().zip(values) {
            highest = highest.max(value);
            *output = value as u8;
        }
    } else {
        let mapper = Scaler::new(most);
        for (output, value) in output.iter_mut().zip(values) {
            highest = highest.max(value);
            *output = mapper.map(value);
        }
    }
    (usize::from(highest) <= most).then_some(())
}

fn spread(bits: &[u8], output: &mut [u8]) {
    for (output, bits) in output.chunks_mut(8).zip(bits) {
        for (index, output) in output.iter_mut().enumerate() {
            *output = if bits >> (7 - index) & 1 == 0 { 255 } else { 0 };
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn copy_resize(input: &[u8], from: Size, output: &mut [u8], to: Size) -> bool {
        if from.width == to.width && from.height == to.height {
            output.copy_from_slice(input);
            true
        } else {
            false
        }
    }

    #[test]
    fn scaler_matches_float_division_and_rejects_overflow() {
        let mut out = [0u8; 4];
        for most in (1..=512).chain([1000, 1023, 2047, 4095, 4096, 8191, 16383, 32767, 32768, 65534, 65535]) {
            let scaler = Scaler::new(most);
            let half = most as u32 / 2;
            let count = most as f32;
            for value in 0..=most as u16 {
                let expected = ((u32::from(value) * 255 + half) as f32 / count) as u8;
                assert_eq!(scaler.map(value), expected, "most={most} value={value}");
                if most == 65535 {
                    assert_eq!(scaler.map(value), (value.saturating_add(128) / 257) as u8);
                }
            }
            if most < 65535 {
                let bad = most as u16 + 1;
                assert!(scale([bad, 0, 0, 0].into_iter(), most, &mut out).is_none());
            }
            let _ = scaler.map(u16::MAX);
        }
    }

    #[test]
    fn binary_netpbm_fast_paths_match_scaled_output() {
        let size = Size { width: 2, height: 1 };
        let decode = |bytes: &[u8]| {
            NetpbmPicture::new(bytes)
                .and_then(|pic| pic.premultiplied_bgra(size, &|| false, &copy_resize))
        };
        let p5_low = b"P5\n2 1\n100\n\x00\x32";
        assert_eq!(decode(p5_low).unwrap(), [0, 0, 0, 255, 128, 128, 128, 255]);
        assert!(decode(b"P5\n2 1\n100\n\x00\x65").is_none());

        let p6_low = b"P6\n2 1\n10\n\x00\x05\x0a\x0a\x05\x00";
        assert_eq!(decode(p6_low).unwrap(), [255, 128, 0, 255, 0, 128, 255, 255]);
        assert!(decode(b"P6\n2 1\n10\n\x00\x0b\x00\x00\x00\x00").is_none());

        let p5_one = b"P5\n2 1\n1\n\x00\x01";
        assert_eq!(decode(p5_one).unwrap(), [0, 0, 0, 255, 255, 255, 255, 255]);
        assert!(decode(b"P5\n2 1\n1\n\x00\x02").is_none());

        let mut p5_wide = b"P5\n2 1\n1023\n".to_vec();
        p5_wide.extend_from_slice(&0u16.to_be_bytes());
        p5_wide.extend_from_slice(&1023u16.to_be_bytes());
        assert_eq!(decode(&p5_wide).unwrap(), [0, 0, 0, 255, 255, 255, 255, 255]);
        let mut p5_wide_bad = b"P5\n2 1\n1023\n".to_vec();
        p5_wide_bad.extend_from_slice(&0u16.to_be_bytes());
        p5_wide_bad.extend_from_slice(&1024u16.to_be_bytes());
        assert!(decode(&p5_wide_bad).is_none());

        let mut p6_wide = b"P6\n2 1\n4095\n".to_vec();
        for v in [0u16, 2048, 4095, 4095, 0, 2048] {
            p6_wide.extend_from_slice(&v.to_be_bytes());
        }
        assert_eq!(decode(&p6_wide).unwrap(), [255, 128, 0, 255, 128, 0, 255, 255]);
        let mut p6_wide_bad = b"P6\n2 1\n4095\n".to_vec();
        for v in [0u16, 0, 4096, 0, 0, 0] {
            p6_wide_bad.extend_from_slice(&v.to_be_bytes());
        }
        assert!(decode(&p6_wide_bad).is_none());

        let p3_text = b"P3\n2 1\n1023\n0 512 1023 1023 0 512\n";
        assert_eq!(decode(p3_text).unwrap(), [255, 128, 0, 255, 128, 0, 255, 255]);
    }
}
