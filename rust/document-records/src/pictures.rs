use crate::bytes::{Reader, Writer};
use crate::limits::{INPUT_BYTES, PICTURE_SIDE};

const FAVICON: &[u8; 8] = b"DOCINP\0\x01";
const PREVIEW: &[u8; 8] = b"DOCIMG\0\x01";
const FAVICON_HEADER: usize = 40;
const PREVIEW_HEADER: usize = 36;

fn is_a_side(value: f64) -> bool {
    (0.0..=f64::from(PICTURE_SIDE)).contains(&value)
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Preview<'a> {
    pub pixels: &'a [u8],
    pub width: u32,
    pub height: u32,
    pub size: [f64; 2],
}

impl<'a> Preview<'a> {
    pub fn is_valid(&self) -> bool {
        let is_a_length = |value| (1..=PICTURE_SIDE).contains(&value);
        is_a_length(self.width)
            && is_a_length(self.height)
            && self.pixels.len() <= INPUT_BYTES
            && self.pixels.len() == self.width as usize * self.height as usize * 4
            && self.size.iter().all(|&side| side > 0.0 && is_a_side(side))
    }

    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut reader = Reader::open(bytes, PREVIEW, INPUT_BYTES + PREVIEW_HEADER)?;
        let preview = Self::part(&mut reader, INPUT_BYTES)?;
        reader.close(preview).filter(Self::is_valid)
    }

    pub fn write(&self) -> Option<Vec<u8>> {
        if !self.is_valid() {
            return None;
        }
        let mut writer = Writer::new(PREVIEW, PREVIEW_HEADER + self.pixels.len());
        self.append(&mut writer);
        Some(writer.bytes)
    }

    pub(crate) fn append_whole(&self, writer: &mut Writer) {
        writer.integer((PREVIEW_HEADER + self.pixels.len()) as u32);
        writer.bytes.extend_from_slice(PREVIEW);
        self.append(writer);
    }

    pub(crate) fn part(reader: &mut Reader<'a>, limit: usize) -> Option<Self> {
        let (width, height, size) = (reader.integer()?, reader.integer()?, reader.numbers()?);
        Some(Self { pixels: reader.content(limit)?, width, height, size })
    }

    pub(crate) fn append(&self, writer: &mut Writer) {
        writer.integer(self.width);
        writer.integer(self.height);
        writer.numbers(&self.size);
        writer.content(self.pixels);
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Favicon<'a> {
    pub data: &'a [u8],
    pub size: [f64; 2],
    pub scale: f64,
    pub allows_svg: bool,
}

impl<'a> Favicon<'a> {
    pub fn is_valid(&self) -> bool {
        !self.data.is_empty()
            && self.data.len() <= INPUT_BYTES - FAVICON_HEADER
            && (1.0..=4.0).contains(&self.scale)
            && self.size.iter().all(|&side| is_a_side(side) && is_a_side(side * self.scale))
    }

    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut reader = Reader::open(bytes, FAVICON, INPUT_BYTES)?;
        let (size, scale, allows_svg) = (reader.numbers()?, reader.number()?, reader.flag()?);
        let favicon = Self { data: reader.content(INPUT_BYTES - FAVICON_HEADER)?, size, scale, allows_svg };
        reader.close(favicon).filter(Self::is_valid)
    }

    pub fn write(&self) -> Option<Vec<u8>> {
        if !self.is_valid() {
            return None;
        }
        let mut writer = Writer::new(FAVICON, FAVICON_HEADER + self.data.len());
        writer.numbers(&self.size);
        writer.numbers(&[self.scale]);
        writer.flag(self.allows_svg);
        writer.content(self.data);
        Some(writer.bytes)
    }
}
