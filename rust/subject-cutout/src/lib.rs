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

use grid::Grid;
use matte::Matte;
use picture::{Picture, Source};
use std::sync::Arc;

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

pub struct Search {
    size: (usize, usize),
    picture: Arc<Picture>,
    places: regions::Search,
}

pub struct Subjects {
    size: (usize, usize),
    picture: Arc<Picture>,
    labels: Vec<u32>,
    is_exact: bool,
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
        let search = self.started(point.is_some(), &is_cancelled)?;
        search.map_or(Ok(None), |search| search.subjects(point, is_cancelled))
    }

    pub fn search(&self, is_cancelled: impl Fn() -> bool + Sync) -> Result<Option<Search>, Refusal> {
        self.started(true, &is_cancelled)
    }

    fn started(&self, has_points: bool, stop: Stop) -> Result<Option<Search>, Refusal> {
        let picture = Picture::new(&self.source());
        if picture.grid.width < SMALLEST_GRID || picture.grid.height < SMALLEST_GRID {
            return Ok(None);
        }
        let places = regions::Search::new(&picture, has_points, stop).ok_or(Refusal::Cancelled)?;
        Ok(Some(Search { size: (self.width, self.height), picture: Arc::new(picture), places }))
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

impl Search {
    pub fn subjects(
        &self,
        point: Option<(f64, f64)>,
        is_cancelled: impl Fn() -> bool + Sync,
    ) -> Result<Option<Subjects>, Refusal> {
        let Grid { width, height } = self.picture.grid;
        let is_inside = |(x, y): &(f64, f64)| (0.0..=1.0).contains(x) && (0.0..=1.0).contains(y);
        let place = point.filter(is_inside).map(|(x, y)| {
            let row = (((1.0 - y) * height as f64) as usize).min(height - 1);
            row * width + ((x * width as f64) as usize).min(width - 1)
        });
        let labels = self.places.labels(&self.picture, place, &is_cancelled).ok_or(Refusal::Cancelled)?;
        let subjects =
            Subjects { size: self.size, picture: Arc::clone(&self.picture), labels, is_exact: self.places.is_exact };
        Ok(subjects.labels.iter().any(|&label| label > 0).then_some(subjects))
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
        Matte::new(&self.picture, &mask, self.is_exact).bgra(&photo.source(), &is_cancelled).ok_or(Refusal::Cancelled)
    }
}
