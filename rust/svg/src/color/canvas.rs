use super::budget::{Budget, Hold, Limits, Mode, Outer, PIXELS_PER_WORK, Stats};
use super::film::{Film, PixelBox};
use super::pixels::{Color, Covers, add, byte, cover, lay, share};
use super::region::Rect;
use super::shade::Shade;
use super::texture::TexturePixels;
use super::words::Blend;
use crate::memory::Error;
use path_raster::{Contours, Coverage, Ink, Part, Point, Rule};
use std::ops::Range;

pub(super) const LONGEST_SIDE: f64 = 16384.0;
const MOST_PIXELS: f64 = 16_777_216.0;
const LINES: usize = 16;
const PIXELS_PER_CLEARING: usize = 1024;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Image {
    pub width: usize,
    pub height: usize,
    pub pixels: Vec<u8>,
}

#[derive(Clone, Copy)]
pub struct Sheets {
    pub layers: usize,
    pub veils: usize,
    pub made: usize,
}

#[derive(Clone, Copy)]
pub struct Area {
    left: usize,
    right: usize,
    top: usize,
    bottom: usize,
}

impl Area {
    const NONE: Self = Self { left: usize::MAX, right: 0, top: usize::MAX, bottom: 0 };
    pub const ALL: Self = Self { left: 0, right: usize::MAX, top: 0, bottom: usize::MAX };

    pub fn around(low: Point, high: Point) -> Self {
        let [left, top] = low.map(|side| side.floor() as usize);
        let [right, bottom] = high.map(|side| side.ceil() as usize);
        Self { left, right, top, bottom }
    }

    pub fn within(self, other: Self) -> Self {
        Self {
            left: self.left.max(other.left),
            right: self.right.min(other.right),
            top: self.top.max(other.top),
            bottom: self.bottom.min(other.bottom),
        }
    }

    pub fn holds(self, other: Self) -> bool {
        self.left <= other.left && self.right >= other.right && self.top <= other.top && self.bottom >= other.bottom
    }

    fn add(&mut self, columns: Range<usize>, row: usize) {
        (self.left, self.right) = (self.left.min(columns.start), self.right.max(columns.end));
        (self.top, self.bottom) = (self.top.min(row), self.bottom.max(row + 1));
    }

    fn rows(&self) -> Range<usize> {
        self.top.min(self.bottom)..self.bottom
    }

    fn columns(&self) -> Range<usize> {
        self.left.min(self.right)..self.right
    }

    fn count(&self) -> usize {
        self.rows().len() * self.columns().len()
    }
}

pub struct Sheet {
    depth: usize,
    values: Vec<u8>,
    area: Area,
    window: Area,
    number: usize,
    hold: Option<Hold>,
}

impl Sheet {
    fn new(width: usize, height: usize, depth: usize, hold: Option<Hold>) -> Self {
        Self { depth, values: vec![0; width * height * depth], area: Area::NONE, window: Area::ALL, number: 0, hold }
    }

    pub fn number(&self) -> usize {
        self.number
    }

    fn clear(&mut self, width: usize) {
        for row in self.area.within(self.window).rows() {
            let columns = self.area.columns();
            let range = row * width + columns.start..row * width + columns.end;
            self.values[range.start * self.depth..range.end * self.depth].fill(0);
        }
        self.area = Area::NONE;
        self.number = 0;
    }
}

pub struct Canvas {
    pub budget: Budget,
    pub window: Area,
    pub is_probe: bool,
    is_adding: bool,
    width: usize,
    height: usize,
    room: Point,
    coverage: Coverage<LINES>,
    top: Sheet,
    layers: Vec<Sheet>,
    spare: Vec<Sheet>,
    made: usize,
    veils: usize,
    colors: Vec<Color>,
}

impl Canvas {
    pub fn new(size: [f64; 2], limits: Limits) -> Result<Self, Error> {
        let [width, height] = size.map(f64::ceil);
        let fits = |side: f64| (1.0..=LONGEST_SIDE).contains(&side);
        if !(fits(width) && fits(height) && width * height <= MOST_PIXELS) {
            return Err(Error::Refused);
        }
        let (width, height) = (width as usize, height as usize);
        Ok(Self {
            budget: Budget::new(limits),
            window: Area::ALL,
            is_probe: false,
            is_adding: false,
            width,
            height,
            room: size,
            coverage: Coverage::new(width, height),
            top: Sheet::new(width, height, 4, None),
            layers: Vec::new(),
            spare: Vec::new(),
            made: 0,
            veils: 0,
            colors: Vec::new(),
        })
    }

    pub fn new_probe(size: [f64; 2], limits: Limits) -> Result<Self, Error> {
        let [width, height] = size.map(f64::ceil);
        let fits = |side: f64| (1.0..=LONGEST_SIDE).contains(&side);
        if !(fits(width) && fits(height) && width * height <= MOST_PIXELS) {
            return Err(Error::Refused);
        }
        let (width, height) = (width as usize, height as usize);
        Ok(Self {
            budget: Budget::new(limits),
            window: Area::ALL,
            is_probe: true,
            is_adding: false,
            width,
            height,
            room: size,
            coverage: Coverage::new(1, 1),
            top: Sheet { depth: 4, values: Vec::new(), area: Area::NONE, window: Area::ALL, number: 0, hold: None },
            layers: Vec::new(),
            spare: Vec::new(),
            made: 0,
            veils: 0,
            colors: Vec::new(),
        })
    }

    pub(super) fn open_tile(&mut self, size: [usize; 2]) -> Option<Box<Self>> {
        let count = size[0].checked_mul(size[1])?;
        if !self.budget.allows(1 + count / PIXELS_PER_WORK) {
            return None;
        }
        let hold = self.budget.hold(count * 4)?;
        let raw = if self.is_probe {
            Self::new_probe(size.map(|side| side as f64), Limits { work: 0, bytes: 0 }).ok()?
        } else {
            Self::new(size.map(|side| side as f64), Limits { work: 0, bytes: 0 }).ok()?
        };
        let mut tile = Box::new(raw);
        tile.top.hold = Some(hold);
        std::mem::swap(&mut self.budget, &mut tile.budget);
        Some(tile)
    }

    pub(super) fn finish_tile(&mut self, mut tile: Box<Self>, drawn: bool) -> Option<TexturePixels> {
        std::mem::swap(&mut self.budget, &mut tile.budget);
        if !drawn || !self.budget.allows(1 + tile.width * tile.height / PIXELS_PER_WORK) {
            return None;
        }
        if self.is_probe {
            return Some(TexturePixels { size: [1, 1], bytes: vec![0; 4], _hold: tile.top.hold? });
        }
        let room_for_texture = self.budget.hold(tile.top.values.len())?;
        drop(room_for_texture);
        Some(TexturePixels { size: [tile.width, tile.height], bytes: tile.top.values, _hold: tile.top.hold? })
    }

    pub(super) fn finish_probe_film(&mut self, mut canvas: Box<Self>) -> bool {
        std::mem::swap(&mut self.budget, &mut canvas.budget);
        let bytes = canvas.width.saturating_mul(canvas.height).saturating_mul(8);
        !self.budget.is_full() && self.budget.has_room(bytes)
    }

    pub(super) fn corners(&self) -> [Point; 4] {
        let [width, height] = [self.width as f64, self.height as f64];
        [[0.0, 0.0], [width, 0.0], [width, height], [0.0, height]]
    }

    pub(super) fn finish_film(&mut self, mut canvas: Box<Self>, offset: [i32; 2]) -> Option<Film> {
        std::mem::swap(&mut self.budget, &mut canvas.budget);
        let sheet = canvas.top;
        let area = PixelBox::from_ranges(sheet.area.columns(), sheet.area.rows());
        Film::from_canvas(area, offset, canvas.width, &sheet.values, &mut self.budget)
    }

    pub fn image(self) -> Result<Image, Error> {
        self.finish().map(|(image, _)| image)
    }

    pub fn finish(self) -> Result<(Image, Stats), Error> {
        let stats = self.budget.stats();
        if self.budget.leaves_out() {
            Err(Error::LeftOut)
        } else if self.budget.is_full() {
            Err(Error::Refused)
        } else {
            Ok((Image { width: self.width, height: self.height, pixels: self.top.values }, stats))
        }
    }

    pub fn paint(&mut self, polygons: &Contours, rule: Rule, shade: &Shade, veil: Option<&Sheet>) {
        if self.is_probe || !shade.is_visible() || self.budget.is_full() {
            return;
        }
        let lines = self.coverage.take(polygons, rule);
        if !self.budget.allows_lines(lines) {
            return;
        }
        if matches!(shade, Shade::Texture(_)) {
            let mut points = polygons.iter().flatten().copied();
            let area = if let Some(first) = points.next() {
                let mut low = first;
                let mut high = first;
                for point in points {
                    low = [low[0].min(point[0]), low[1].min(point[1])];
                    high = [high[0].max(point[0]), high[1].max(point[1])];
                }
                PixelBox::from(Rect { low: low.map(|v| v - 1.0), high: high.map(|v| v + 1.0) })
                    .clamped(PixelBox::from_ranges(0..self.width, 0..self.height))
            } else {
                PixelBox::EMPTY
            };
            let need =
                area.axis(1).len() as u128 * 2 + area.count() as u128 * shade.cost() as u128 / PIXELS_PER_WORK as u128;
            if need >= self.budget.left() {
                self.budget.refuse();
                return;
            }
        }
        let ink = if let Shade::Solid(color) = shade { Some(Ink::new(*color)) } else { None };
        let repeat = shade.same_on_each_row();
        let mut cached = 0..0;
        let mut rows = self.coverage.rows();
        while let Some(row) = rows.next_row() {
            let columns = row.columns();
            if !self.budget.allows(1 + columns.len() * shade.cost() / PIXELS_PER_WORK) {
                return;
            }
            self.top.area.add(columns.clone(), row.row);
            if !self.top.window.rows().contains(&row.row) {
                continue;
            }
            let start = row.row * self.width;
            let pixels = &mut self.top.values[start * 4..][..self.width * 4];
            if let (Some(ink), None) = (&ink, veil) {
                ink.paint(&row, pixels);
                continue;
            }
            let veil = veil.map(|sheet| &sheet.values[start..][..self.width]);
            let colors = if repeat && cached.start <= columns.start && cached.end >= columns.end {
                &self.colors[columns.start - cached.start..columns.end - cached.start]
            } else {
                cached = columns.clone();
                shade.colors(columns.clone(), row.row, &mut self.colors)
            };
            let (pixels, _) = pixels.as_chunks_mut::<4>();
            for part in row.parts() {
                let (range, covers) = match part {
                    Part::Even { start, end, cover } => (start..end, Covers::Even(cover)),
                    Part::Cells { start, covers } => (start..start + covers.len(), Covers::Cells(covers)),
                };
                let colors = &colors[range.start - columns.start..range.end - columns.start];
                let veil = veil.map(|veil| &veil[range.clone()]);
                cover(&mut pixels[range], colors, covers, veil);
            }
        }
    }

    pub fn begin(&mut self) -> bool {
        if self.is_probe {
            return true;
        }
        let Some(sheet) = self.sheet(4) else {
            return false;
        };
        self.layers.push(std::mem::replace(&mut self.top, sheet));
        true
    }

    fn close(&mut self) -> Option<Sheet> {
        let below = self.layers.pop()?;
        Some(std::mem::replace(&mut self.top, below))
    }

    pub fn depth(&self) -> usize {
        self.layers.len()
    }

    fn close_above(&mut self, depth: usize) {
        while self.layers.len() > depth {
            if let Some(sheet) = self.close() {
                self.release(sheet);
            }
        }
    }

    pub fn finish_attempt(&mut self, outer: Outer, depth: usize, is_drawn: bool) -> bool {
        let is_done = self.budget.finish_attempt(outer) && is_drawn;
        if !is_done {
            self.close_above(depth);
        }
        is_done
    }

    pub fn finish_aside(&mut self, outer: Mode, depth: usize) {
        self.budget.finish_aside(outer);
        self.close_above(depth);
    }

    pub fn end(&mut self, opacity: f32, veil: Option<&Sheet>, blend: Blend, is_extra: bool) {
        if self.is_probe || self.budget.is_full() {
            return;
        }
        let Some(sheet) = self.close() else {
            return;
        };
        if let Some(blend) = self.allowed_blend(&sheet, blend, is_extra) {
            let columns = sheet.area.columns();
            if !sheet.area.rows().is_empty() {
                self.top.area.add(columns.clone(), sheet.area.top);
                self.top.area.add(columns.clone(), sheet.area.bottom - 1);
            }
            for row in sheet.area.within(sheet.window).rows() {
                let start = row * self.width;
                let range = start + columns.start..start + columns.end;
                let veil = veil.map(|veil| &veil.values[range.clone()]);
                let bytes = range.start * 4..range.end * 4;
                let (below, _) = self.top.values[bytes.clone()].as_chunks_mut::<4>();
                let (above, _) = sheet.values[bytes].as_chunks::<4>();
                if self.is_adding {
                    add(below, above);
                } else {
                    lay(below, above, opacity, veil, blend);
                }
            }
        }
        self.release(sheet);
    }

    pub fn end_added(&mut self) {
        self.is_adding = true;
        self.end(1.0, None, Blend::Normal, true);
        self.is_adding = false;
    }

    fn allowed_blend(&mut self, sheet: &Sheet, blend: Blend, is_extra: bool) -> Option<Blend> {
        let count = sheet.area.count();
        let mut has_room = true;
        if is_extra || blend != Blend::Normal {
            has_room = self.budget.attempt().is_some_and(|outer| {
                self.budget.allows(1 + count * 6 / PIXELS_PER_WORK);
                self.budget.finish_attempt(outer)
            });
        }
        let is_allowed = is_extra || self.budget.allows(1 + count * 2 / PIXELS_PER_WORK);
        is_allowed.then_some(if has_room { blend } else { Blend::Normal })
    }

    pub fn is_covered_by(&self, corners: &[Point; 4]) -> bool {
        let [width, height] = self.room;
        let own = [[0.0, 0.0], [width, 0.0], [width, height], [0.0, height]];
        let mut gaps = (0..4).flat_map(|index| {
            let [x, y] = corners[index];
            let [right, bottom] = corners[(index + 1) % 4];
            let (across, down) = (right - x, bottom - y);
            let length = (across * across + down * down).sqrt();
            own.map(move |[column, row]| (across * (row - y) - down * (column - x)) / length)
        });
        gaps.clone().all(|gap| gap > -0.01) || gaps.all(|gap| gap < 0.01)
    }

    pub fn end_as_veil(&mut self, is_alpha: bool, veil: Option<&Sheet>) -> Option<Sheet> {
        if self.is_probe || self.budget.is_full() {
            return None;
        }
        let sheet = self.close()?;
        let is_allowed = self.budget.allows(1 + sheet.area.count() * 2 / PIXELS_PER_WORK);
        let mut result = if is_allowed { self.sheet(1) } else { None };
        if let Some(result) = &mut result {
            self.veils += 1;
            result.number = self.veils;
            result.area = sheet.area;
            let area = sheet.area.within(sheet.window);
            for row in area.rows() {
                let start = row * self.width;
                let range = start + area.columns().start..start + area.columns().end;
                let (pixels, _) = sheet.values[range.start * 4..range.end * 4].as_chunks::<4>();
                let values = result.values[range.clone()].iter_mut().zip(pixels);
                let light =
                    |pixel: &[u8; 4]| share(pixel[2]) * 0.2125 + share(pixel[1]) * 0.7154 + share(pixel[0]) * 0.0721;
                match (is_alpha, veil.map(|veil| &veil.values[range])) {
                    (true, None) => values.for_each(|(value, pixel)| *value = pixel[3]),
                    (true, Some(veil)) => values.zip(veil).for_each(|((value, pixel), &veil)| {
                        *value = byte(share(pixel[3]) * f32::from(veil));
                    }),
                    (false, None) => values.for_each(|(value, pixel)| *value = (light(pixel) * 255.0).round() as u8),
                    (false, Some(veil)) => values.zip(veil).for_each(|((value, pixel), &veil)| {
                        *value = (light(pixel) * f32::from(veil)).round() as u8;
                    }),
                }
            }
        }
        self.release(sheet);
        result
    }

    pub fn release(&mut self, sheet: Sheet) {
        self.spare.push(sheet);
    }

    pub fn sheets(&self) -> Sheets {
        let count = |depth| self.spare.iter().filter(|sheet| sheet.depth == depth).count();
        Sheets { layers: count(4), veils: count(1), made: self.made }
    }

    pub fn veil_again(&mut self, number: usize) -> Option<Sheet> {
        let index = self.spare.iter().position(|sheet| sheet.number == number)?;
        let mut holds = self.spare.iter().filter(|sheet| sheet.depth == 1).map(|sheet| &sheet.hold);
        let first = holds.next()?;
        holds.all(|hold| Hold::share_a_room(hold, first)).then(|| self.spare.remove(index))
    }

    fn spare(&mut self, depth: usize) -> Option<Sheet> {
        let is_fit = |sheet: &Sheet| sheet.depth == depth;
        let last = self.spare.iter().rposition(is_fit)?;
        let oldest = if depth == 1 { self.spare.iter().position(is_fit)? } else { last };
        self.spare.swap(oldest, last);
        let mut sheet = self.spare.remove(last);
        if oldest != last {
            std::mem::swap(&mut sheet.hold, &mut self.spare[oldest].hold);
        }
        sheet.clear(self.width);
        Some(sheet)
    }

    fn sheet(&mut self, depth: usize) -> Option<Sheet> {
        if !self.budget.allows(PIXELS_PER_WORK) {
            return None;
        }
        if let Some(mut sheet) = self.spare(depth) {
            sheet.window = self.window;
            return Some(sheet);
        }
        self.made += 1;
        let count = self.width * self.height * depth;
        if !self.budget.has_room(count) {
            self.spare.clear();
        }
        let hold = self.budget.hold(count)?;
        let window = self.window;
        self.budget
            .allows(count / PIXELS_PER_CLEARING)
            .then(|| Sheet { window, ..Sheet::new(self.width, self.height, depth, Some(hold)) })
    }
}
