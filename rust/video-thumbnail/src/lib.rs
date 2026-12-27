#![forbid(unsafe_code)]

mod average;
mod color;
mod geometry;
mod wide;

pub const MAXIMUM_SIDE: usize = 8192;
pub const MAXIMUM_PIXELS: usize = 4096 * 4096;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    Bgra,
    VideoRange,
    FullRange,
    VideoRangeAlpha,
}

impl Format {
    pub fn byte_count(self, width: usize, height: usize) -> Option<usize> {
        let luma = width.checked_mul(height)?;
        if self == Format::Bgra {
            return luma.checked_mul(4);
        }
        let chroma = (width.div_ceil(2) * 2).checked_mul(height.div_ceil(2))?;
        let alpha = if self == Format::VideoRangeAlpha { luma } else { 0 };
        luma.checked_add(chroma)?.checked_add(alpha)
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Color {
    pub matrix: i64,
    pub primaries: i64,
    pub transfer: i64,
}

#[derive(Clone, Copy, Debug)]
pub struct Frame<'a> {
    format: Format,
    width: usize,
    height: usize,
    bytes: &'a [u8],
    color: Color,
}

impl<'a> Frame<'a> {
    pub fn new(format: Format, width: usize, height: usize, bytes: &'a [u8], color: Color) -> Option<Self> {
        (fits(width, height) && format.byte_count(width, height) == Some(bytes.len())).then_some(Self {
            format,
            width,
            height,
            bytes,
            color,
        })
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Shown {
    pub width: usize,
    pub height: usize,
    pub sample_aspect_ratio: f64,
    pub matrix: Option<[f64; 4]>,
}

#[derive(Debug, PartialEq)]
pub struct Thumbnail {
    pub width: usize,
    pub height: usize,
    pub source_width: f64,
    pub source_height: f64,
    pub bgra: Vec<u8>,
}

fn fits(width: usize, height: usize) -> bool {
    width > 0 && height > 0 && width <= MAXIMUM_SIDE && height <= MAXIMUM_SIDE && width <= MAXIMUM_PIXELS / height
}

pub fn thumbnail(frame: &Frame, shown: &Shown, maximum_width: f64, maximum_height: f64) -> Option<Thumbnail> {
    let layout = geometry::Layout::new(shown, maximum_width, maximum_height)?;
    let (width, height) = (layout.width, layout.height);
    if !fits(width, height) || frame.format == Format::Bgra {
        return None;
    }
    let shrink = frame.width * frame.height >= 2_000_000 && width * height < frame.width * frame.height;
    let wide = frame.color.primaries == 3 && frame.format != Format::VideoRangeAlpha;
    let workers = if shrink || (wide && width * height >= 160_000) {
        std::thread::available_parallelism().map_or(1, usize::from).min(4)
    } else {
        1
    };
    let planes = average::planes(frame, &layout, shrink && workers > 1);
    let bgra = color::bgra(frame.format, width, height, &planes, frame.color, workers);
    Some(Thumbnail { width, height, source_width: layout.source_width, source_height: layout.source_height, bgra })
}
