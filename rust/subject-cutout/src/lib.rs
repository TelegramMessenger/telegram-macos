#![forbid(unsafe_code)]

mod colors;
mod cut;
mod flow;
mod grid;
mod matte;
mod number;
mod patches;
mod picture;
mod regions;
mod saliency;
mod work;

use matte::Matte;
use picture::{Picture, Source};

const LARGEST_SIDE: usize = 8192;
const LARGEST_BYTES: usize = 256 * 1024 * 1024;
const SMALLEST_GRID: usize = 16;

type Stop<'a> = &'a (dyn Fn() -> bool + Sync);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    Layout,
    Cancelled,
}

#[derive(Clone, Copy, Debug)]
pub struct Photo<'a> {
    pixels: &'a [u8],
    width: usize,
    height: usize,
    row_bytes: usize,
    is_bgra: bool,
}

pub struct Subjects {
    size: (usize, usize),
    picture: Picture,
    labels: Vec<u32>,
}

impl<'a> Photo<'a> {
    pub fn new(
        pixels: &'a [u8],
        width: usize,
        height: usize,
        row_bytes: usize,
        is_bgra: bool,
    ) -> Result<Self, Refusal> {
        let is_valid = (1..=LARGEST_SIDE).contains(&width)
            && (1..=LARGEST_SIDE).contains(&height)
            && row_bytes >= width * 4
            && row_bytes <= LARGEST_BYTES / height
            && pixels.len() >= row_bytes * height;
        if is_valid { Ok(Self { pixels, width, height, row_bytes, is_bgra }) } else { Err(Refusal::Layout) }
    }

    pub fn subjects(
        &self,
        point: Option<(f64, f64)>,
        is_cancelled: impl Fn() -> bool + Sync,
    ) -> Result<Option<Subjects>, Refusal> {
        let picture = Picture::new(&self.source());
        let (width, height) = (picture.grid.width, picture.grid.height);
        if width < SMALLEST_GRID || height < SMALLEST_GRID {
            return Ok(None);
        }
        let is_inside = |(x, y): &(f64, f64)| (0.0..=1.0).contains(x) && (0.0..=1.0).contains(y);
        let place = point.filter(is_inside).map(|(x, y)| {
            let row = (((1.0 - y) * height as f64) as usize).min(height - 1);
            row * width + ((x * width as f64) as usize).min(width - 1)
        });
        let labels = regions::objects(&picture, place, &is_cancelled).ok_or(Refusal::Cancelled)?;
        let subjects = Subjects { size: (self.width, self.height), picture, labels };
        Ok(subjects.labels.iter().any(|&label| label > 0).then_some(subjects))
    }

    fn source(&self) -> Source<'a> {
        Source {
            pixels: self.pixels,
            width: self.width,
            height: self.height,
            row_bytes: self.row_bytes,
            is_bgra: self.is_bgra,
        }
    }
}

impl Subjects {
    pub fn width(&self) -> usize {
        self.picture.grid.width
    }

    pub fn height(&self) -> usize {
        self.picture.grid.height
    }

    pub fn labels(&self) -> &[u32] {
        &self.labels
    }

    pub fn cut(
        &self,
        photo: &Photo,
        is_wanted: impl Fn(u32) -> bool,
        is_cancelled: impl Fn() -> bool + Sync,
    ) -> Result<Vec<u8>, Refusal> {
        if self.size != (photo.width, photo.height) {
            return Err(Refusal::Layout);
        }
        let mask: Vec<bool> = self.labels.iter().map(|&label| label > 0 && is_wanted(label)).collect();
        Matte::new(&self.picture, &mask).bgra(&photo.source(), &is_cancelled).ok_or(Refusal::Cancelled)
    }
}
