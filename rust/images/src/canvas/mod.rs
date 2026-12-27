mod convert;
mod scale;
mod turn;

use telegram_tiff_pictures::{Painter, Profile};

use convert::{Chroma, Conversion};
use scale::Scaler;
use turn::Turner;

const MAXIMUM_SIDE: usize = 65536;
const MAXIMUM_PIXELS: usize = 100_000_000;

#[derive(Clone, Copy)]
pub struct Area {
    pub x: usize,
    pub y: usize,
    pub width: usize,
    pub height: usize,
}

#[derive(Clone, Copy)]
pub struct Grid {
    pub cell_width: usize,
    pub cell_height: usize,
    pub columns: usize,
    pub matrix: Option<usize>,
    pub is_full_range: Option<bool>,
}

#[derive(Clone, Copy)]
pub struct Layout {
    pub area: Area,
    pub colour: Grid,
    pub alpha: Option<Grid>,
    pub orientation: usize,
}

#[derive(Clone, Copy)]
pub enum Space<'a> {
    Srgb,
    DisplayP3,
    Profile(&'a [u8]),
}

#[derive(Clone, Copy)]
pub struct Planes<'a> {
    pub width: usize,
    pub height: usize,
    pub chroma_width: usize,
    pub chroma_height: usize,
    pub luma: &'a [u8],
    pub blue: &'a [u8],
    pub red: &'a [u8],
    pub matrix: usize,
    pub is_full_range: bool,
}

impl Planes<'_> {
    pub fn is_whole(&self) -> bool {
        let fits = |chroma: usize, side: usize| chroma == side || chroma == side.div_ceil(2);
        is_source(self.width, self.height)
            && self.luma.len() == self.width * self.height
            && self.blue.len() == self.red.len()
            && (self.blue.is_empty()
                || fits(self.chroma_width, self.width)
                    && fits(self.chroma_height, self.height)
                    && self.blue.len() == self.chroma_width * self.chroma_height)
    }
}

fn is_source(width: usize, height: usize) -> bool {
    (1..=MAXIMUM_SIDE).contains(&width) && (1..=MAXIMUM_SIDE).contains(&height) && width * height <= MAXIMUM_PIXELS
}

pub struct Canvas {
    layout: Layout,
    painter: Option<Painter>,
    line: usize,
    row: Vec<u8>,
    opacity: Vec<u8>,
    chroma: Chroma,
    scaler: Scaler,
    turner: Turner,
}

impl Canvas {
    pub fn new(layout: Layout, width: usize, height: usize, is_turned: bool, space: Space) -> Option<Self> {
        let area = layout.area;
        let right = area.x.checked_add(area.width)?;
        area.y.checked_add(area.height)?;
        let covers = |grid: Grid| {
            grid.cell_width > 0
                && grid.cell_height > 0
                && grid.columns.checked_mul(grid.cell_width).is_some_and(|side| side >= right)
        };
        if !is_source(area.width, area.height)
            || !(1..=area.width).contains(&width)
            || !(1..=area.height).contains(&height)
            || !covers(layout.colour)
            || !layout.alpha.is_none_or(covers)
        {
            return None;
        }
        let profile = match space {
            Space::Srgb => None,
            Space::DisplayP3 => Some(Profile::display_p3()),
            Space::Profile(bytes) => Profile::new(bytes, 256).filter(|profile| profile.channels == 3),
        };
        let painter = profile.and_then(Painter::new);
        Some(Self {
            layout,
            painter,
            line: 0,
            row: vec![0; area.width * 4],
            opacity: vec![255; area.width],
            chroma: Chroma::default(),
            scaler: Scaler::new((area.width, area.height), (width, height)),
            turner: Turner::new((width, height), if is_turned { layout.orientation } else { 1 }),
        })
    }

    pub fn next(&self) -> Option<(usize, usize)> {
        let line = self.layout.area.y + self.line;
        (self.line < self.layout.area.height)
            .then(|| (line / self.layout.colour.cell_height, self.layout.alpha.map_or(0, |a| line / a.cell_height)))
    }

    pub fn draw(&mut self, colour: &[Planes], alpha: &[Planes], is_cancelled: &mut dyn FnMut() -> bool) -> bool {
        let Some(band) = self.next() else { return false };
        let layout = self.layout;
        let fits = |tiles: &[Planes], grid: Grid| {
            tiles.len() == grid.columns
                && tiles
                    .iter()
                    .all(|tile| tile.is_whole() && tile.width == grid.cell_width && tile.height == grid.cell_height)
        };
        if !fits(colour, layout.colour) || !layout.alpha.is_none_or(|grid| fits(alpha, grid)) {
            return false;
        }
        let conversions = |tiles: &[Planes], grid: Grid| -> Vec<Conversion> {
            tiles
                .iter()
                .map(|tile| {
                    let matrix = grid.matrix.filter(|&matrix| matrix != 2).unwrap_or(tile.matrix);
                    Conversion::new(matrix, grid.is_full_range.unwrap_or(tile.is_full_range))
                })
                .collect()
        };
        let conversion = conversions(colour, layout.colour);
        let mask = layout.alpha.map(|grid| (grid, conversions(alpha, grid)));
        while self.next() == Some(band) {
            let line = layout.area.y + self.line;
            if line & 63 == 0 && is_cancelled() {
                return false;
            }
            for (column, from, to, at) in segments(layout.area, layout.colour.cell_width) {
                let tile = &colour[column];
                let output = &mut self.row[at * 4..(at + to - from) * 4];
                conversion[column].line(tile, line % tile.height, from, output, &mut self.chroma);
            }
            if let Some(painter) = &self.painter {
                painter.paint(self.row.as_chunks_mut::<4>().0);
            }
            if let Some((grid, conversions)) = &mask {
                for (column, from, to, at) in segments(layout.area, grid.cell_width) {
                    let tile = &alpha[column];
                    let start = line % tile.height * tile.width + from;
                    let output = &mut self.opacity[at..at + to - from];
                    conversions[column].grays(&tile.luma[start..start + to - from], output);
                }
                premultiply(&mut self.row, &self.opacity);
            }
            let turner = &mut self.turner;
            self.scaler.append(&self.row, |row| turner.push(row));
            self.line += 1;
        }
        true
    }

    pub fn finish(self) -> Option<Vec<u8>> {
        (self.line == self.layout.area.height).then(|| self.turner.finish())
    }
}

fn segments(area: Area, cell_width: usize) -> impl Iterator<Item = (usize, usize, usize, usize)> {
    let right = area.x + area.width;
    (area.x / cell_width..=(right - 1) / cell_width).map(move |column| {
        let left = column * cell_width;
        let from = area.x.max(left);
        let to = right.min(left + cell_width);
        (column, from - left, to - left, from - area.x)
    })
}

fn premultiply(row: &mut [u8], opacity: &[u8]) {
    for (pixel, &opacity) in row.as_chunks_mut::<4>().0.iter_mut().zip(opacity) {
        let scaled = |value: u8| ((u32::from(value) * u32::from(opacity) + 127) / 255) as u8;
        *pixel = [scaled(pixel[0]), scaled(pixel[1]), scaled(pixel[2]), opacity];
    }
}
