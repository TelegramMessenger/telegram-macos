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

fn scale(values: impl Iterator<Item = u16>, most: usize, output: &mut [u8]) -> Option<()> {
    let mut highest = 0;
    let (half, count) = (most as u32 / 2, most as f32);
    if most == 255 {
        for (output, value) in output.iter_mut().zip(values) {
            highest = highest.max(value);
            *output = value as u8;
        }
    } else {
        for (output, value) in output.iter_mut().zip(values) {
            highest = highest.max(value);
            *output = ((u32::from(value) * 255 + half) as f32 / count) as u8;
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
