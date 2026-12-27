use crate::bytes::{Reader, Writer};
use crate::limits::{PICTURE_SIDE, PIXEL_BYTES, TEXT_UNITS};
use crate::units::is_within;

const PAGE: &[u8; 8] = b"DOCPDF\0\x02";
const RASTER: &[u8; 8] = b"DOCRAST\x01";
const PAGE_HEADER: usize = 56;
const PAGE_BYTES: usize = TEXT_UNITS * 4 + 64;
const RASTER_HEADER: usize = 28;
const FRAME_BYTES: usize = PIXEL_BYTES + TEXT_UNITS * 4 + 1024;
const PROFILE_BYTES: usize = 32;
const PAGES: u32 = 100_000;
const PAGE_SIDE: f64 = 1_000_000.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Page<'a> {
    pub text: &'a str,
    pub count: u32,
    pub size: [f64; 2],
    pub rendered_size: [f64; 2],
    pub image_size: [f64; 2],
}

impl<'a> Page<'a> {
    pub fn is_valid(&self) -> bool {
        let is_within_side = |size: [f64; 2], most: f64| size.iter().all(|&side| side > 0.0 && side <= most);
        (1..=PAGES).contains(&self.count)
            && is_within_side(self.size, PAGE_SIDE)
            && is_within_side(self.image_size, PAGE_SIDE)
            && is_within_side(self.rendered_size, f64::from(PICTURE_SIDE))
            && is_within(self.text, TEXT_UNITS)
    }

    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut reader = Reader::open(bytes, PAGE, PAGE_BYTES)?;
        let (count, size) = (reader.integer()?, reader.numbers()?);
        let (rendered_size, image_size) = (reader.numbers()?, reader.numbers()?);
        let text = reader.string(TEXT_UNITS * 4)?;
        reader.close(Self { text, count, size, rendered_size, image_size }).filter(Self::is_valid)
    }

    pub fn write(&self) -> Option<Vec<u8>> {
        if !self.is_valid() {
            return None;
        }
        let mut writer = Writer::new(PAGE, PAGE_HEADER + self.text.len());
        writer.integer(self.count);
        [self.size, self.rendered_size, self.image_size].iter().for_each(|size| writer.numbers(size));
        writer.string(self.text);
        Some(writer.bytes)
    }

    pub fn pixel_size(&self) -> Option<[usize; 2]> {
        let is_whole = self.rendered_size.iter().all(|side| side.fract() == 0.0);
        (is_whole && self.is_valid()).then(|| self.rendered_size.map(|side| side as usize))
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RasterFrame<'a> {
    pub page: Page<'a>,
    pub bits: u32,
    pub pixel_bits: u32,
    pub info: u32,
    pub color: u32,
    pub profile: &'a [u8],
}

impl<'a> RasterFrame<'a> {
    pub const DISPLAY_COLOR: u32 = u32::MAX;

    fn has_valid_format(&self) -> bool {
        match (self.bits, self.pixel_bits) {
            (8, 32) => matches!(self.info, 0x2002 | 0x4001 | 1),
            (16, 64) => self.info == 0x1101,
            _ => false,
        }
    }

    fn profile_bytes(color: u32) -> usize {
        if color == Self::DISPLAY_COLOR { PROFILE_BYTES } else { 0 }
    }

    pub fn size(&self) -> Option<[usize; 2]> {
        let [width, height] = self.page.pixel_size()?;
        (width * self.pixel_bits as usize / 8 * height <= PIXEL_BYTES).then_some([width, height])
    }

    pub fn row_bytes(&self) -> Option<usize> {
        self.size().map(|[width, _]| width * self.pixel_bits as usize / 8)
    }

    pub fn read_header(bytes: &'a [u8], color_spaces: u32) -> Option<Self> {
        let mut reader = Reader::open(bytes, RASTER, FRAME_BYTES)?;
        let (length, bits, pixel_bits) = (reader.integer()? as usize, reader.integer()?, reader.integer()?);
        let (info, color) = (reader.integer()?, reader.integer()?);
        let (profile, page) = reader.rest().split_at_checked(Self::profile_bytes(color))?;
        if page.len() != length || (color >= color_spaces && color != Self::DISPLAY_COLOR) {
            return None;
        }
        let frame = Self { page: Page::read(page)?, bits, pixel_bits, info, color, profile };
        (frame.has_valid_format() && frame.size().is_some()).then_some(frame)
    }

    pub fn write_header(&self) -> Option<Vec<u8>> {
        let is_valid = self.has_valid_format() && self.profile.len() == Self::profile_bytes(self.color);
        self.size().filter(|_| is_valid)?;
        let page = self.page.write()?;
        let mut writer = Writer::new(RASTER, RASTER_HEADER + self.profile.len() + page.len());
        for value in [page.len() as u32, self.bits, self.pixel_bits, self.info, self.color] {
            writer.integer(value);
        }
        writer.bytes.extend_from_slice(self.profile);
        writer.bytes.extend_from_slice(&page);
        Some(writer.bytes)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct NaturalFrame<'a> {
    pub page: Page<'a>,
    pub size: [usize; 2],
    pub pixels: &'a [u8],
}

impl<'a> NaturalFrame<'a> {
    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut reader = Reader::new(bytes);
        let page = Page::read(reader.content(FRAME_BYTES).filter(|_| bytes.len() <= FRAME_BYTES)?)?;
        let [width, height] = page.pixel_size()?;
        let pixels = reader.rest();
        (pixels.len() == width * height * 4).then_some(Self { page, size: [width, height], pixels })
    }

    pub fn write_header(page: &Page) -> Option<Vec<u8>> {
        page.pixel_size()?;
        let page = page.write()?;
        let mut writer = Writer::new(&[], 4 + page.len());
        writer.content(&page);
        Some(writer.bytes)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SurfaceLayout {
    pub width: usize,
    pub height: usize,
    pub pixel_bytes: usize,
    pub bytes_per_row: usize,
    pub allocation: usize,
    pub planes: usize,
    pub format: u32,
}

impl SurfaceLayout {
    pub fn is_valid(&self, width: usize, height: usize, pixel_bytes: usize, format: u32) -> bool {
        let is_a_side = |side| (1..=PICTURE_SIDE as usize).contains(&side);
        is_a_side(width)
            && is_a_side(height)
            && matches!(pixel_bytes, 4 | 8)
            && (self.width, self.height, self.pixel_bytes) == (width, height, pixel_bytes)
            && self.bytes_per_row >= width * pixel_bytes
            && self.bytes_per_row <= PIXEL_BYTES / height
            && (self.bytes_per_row * height..=PIXEL_BYTES).contains(&self.allocation)
            && (self.planes, self.format) == (0, format)
    }

    pub fn is_bitmap(&self) -> bool {
        self.is_valid(self.width, self.height, 4, self.format)
    }

    pub fn raster_frame<'a>(&self, header: &'a [u8], color_spaces: u32) -> Option<RasterFrame<'a>> {
        let frame = RasterFrame::read_header(header, color_spaces)?;
        let format = match (frame.pixel_bits, frame.info & 0x2000) {
            (64, _) => 0x5247_6841,
            (_, 0) => 0x5247_4241,
            _ => 0x4247_5241,
        };
        let [width, height] = frame.size()?;
        self.is_valid(width, height, frame.pixel_bits as usize / 8, format).then_some(frame)
    }
}
