use crate::asinh::asinh;
use std::f64::consts::PI;

pub const DEEPEST: f64 = 19.0;
const TILE_SIDE: f64 = 256.0;
const EQUATOR: f64 = 40_075_016.7;
const OPEN: f64 = 1e15;
const REACH: i64 = 64;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Coordinate {
    latitude: f64,
    longitude: f64,
}

impl Coordinate {
    pub fn new(latitude: f64, longitude: f64) -> Option<Self> {
        let is_valid = (-90.0..=90.0).contains(&latitude) && (-180.0..=180.0).contains(&longitude);
        is_valid.then_some(Self { latitude, longitude })
    }

    pub fn latitude(&self) -> f64 {
        self.latitude
    }

    pub fn longitude(&self) -> f64 {
        self.longitude
    }
}

/// A visible tile; its frame has the same width and height.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Tile {
    pub zoom: i64,
    pub x: i64,
    pub y: i64,
    pub origin: Point,
    pub length: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Cell {
    pub column: i64,
    pub row: i64,
    pub x: i64,
    pub left: f64,
    pub top: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Cover {
    pub level: i64,
    pub column: i64,
    pub row: i64,
    pub corner: Point,
    pub left: f64,
    pub right: f64,
    pub top: f64,
    pub bottom: f64,
    pub smallest: f64,
    pub largest: f64,
    pub cells: Vec<Cell>,
}

/// Where the map is looked at: `x` and `y` are places of the world square from 0 to 1.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Camera {
    pub x: f64,
    pub y: f64,
    pub zoom: f64,
}

impl Default for Camera {
    fn default() -> Self {
        Self { x: 0.5, y: 0.5, zoom: 0.0 }
    }
}

// Swift's `max(a, b)` and `min(a, b)`, which differ from `f64::max` for NaN and signed zeros.
fn larger(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

fn smaller(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn world(latitude: f64) -> f64 {
    let degrees = larger(-85.05112878, smaller(85.05112878, latitude));
    (1.0 - asinh((degrees * PI / 180.0).tan()) / PI) / 2.0
}

fn world_of(coordinate: Coordinate) -> (f64, f64) {
    ((coordinate.longitude + 180.0) / 360.0, world(coordinate.latitude))
}

fn coordinate_of(x: f64, y: f64) -> Option<Coordinate> {
    let latitude = (PI * (1.0 - 2.0 * smaller(1.0, larger(0.0, y)))).sinh().atan() * 180.0 / PI;
    Coordinate::new(latitude, (x - x.floor()) * 360.0 - 180.0)
}

pub fn place(coordinate: Coordinate, meters: f64) -> (Point, f64) {
    let (x, y) = world_of(coordinate);
    let around = EQUATOR * larger(0.01, (coordinate.latitude * PI / 180.0).cos());
    (Point { x, y }, meters / around)
}

fn nearest(distance: f64) -> f64 {
    distance - distance.round()
}

fn limited(zoom: f64, size: Size) -> f64 {
    let widest = (larger(TILE_SIDE, larger(size.width, size.height)) / TILE_SIDE).log2();
    if zoom.is_finite() { smaller(larger(DEEPEST, widest), larger(widest, zoom)) } else { widest }
}

impl Camera {
    /// A view of `span` degrees around `center`.
    pub fn around(center: Coordinate, span: f64, size: Size) -> Self {
        let (x, y) = world_of(center);
        let north = world(center.latitude + span / 2.0);
        let south = world(center.latitude - span / 2.0);
        let vertical = larger(1e-9, 2.0 * larger(y - north, south - y));
        let horizontal = larger(1e-9, span / 360.0);
        let zoom = (larger(1.0, smaller(size.width / horizontal, size.height / vertical)) / TILE_SIDE).log2();
        Self { x, y, zoom }.kept(size)
    }

    pub fn center(&self) -> Option<Coordinate> {
        coordinate_of(self.x, self.y)
    }

    pub fn of_side(x: f64, y: f64, side: f64) -> Self {
        Self { x, y, zoom: (side / TILE_SIDE).log2() }
    }

    pub fn side(&self) -> f64 {
        TILE_SIDE * self.zoom.exp2()
    }

    pub fn coordinate(&self, point: Point, size: Size) -> Option<Coordinate> {
        let side = self.side();
        coordinate_of(self.x + (point.x - size.width / 2.0) / side, self.y + (point.y - size.height / 2.0) / side)
    }

    pub fn point(&self, coordinate: Coordinate, size: Size) -> Point {
        let (x, y) = world_of(coordinate);
        let side = self.side();
        Point { x: size.width / 2.0 + nearest(x - self.x) * side, y: size.height / 2.0 + (y - self.y) * side }
    }

    pub fn moved(&self, offset: Point, size: Size) -> Self {
        let side = self.side();
        Self { x: self.x - offset.x / side, y: self.y - offset.y / side, zoom: self.zoom }.kept(size)
    }

    pub fn zoomed(&self, change: f64, point: Point, size: Size) -> Self {
        let next = Self { zoom: limited(self.zoom + change, size), ..Self::default() };
        let (dx, dy) = (point.x - size.width / 2.0, point.y - size.height / 2.0);
        let (side, next_side) = (self.side(), next.side());
        let x = self.x + dx / side - dx / next_side;
        let y = self.y + dy / side - dy / next_side;
        Self { x, y, zoom: next.zoom }.kept(size)
    }

    /// The camera with the world wrapped around and no empty band above or below.
    pub fn kept(&self, size: Size) -> Self {
        let mut result = Self { x: self.x - self.x.floor(), y: self.y, zoom: limited(self.zoom, size) };
        let half = smaller(0.5, size.height / result.side() / 2.0);
        result.y = smaller(1.0 - half, larger(half, self.y));
        result
    }

    /// The camera on the way to `target`.
    pub fn between(&self, target: &Self, progress: f64) -> Self {
        let level = self.zoom + (target.zoom - self.zoom) * progress;
        let (from, to, now) = ((-self.zoom).exp2(), (-target.zoom).exp2(), (-level).exp2());
        let share = if (to - from).abs() < 1e-12 * larger(from, to) { progress } else { (now - from) / (to - from) };
        Self { x: self.x + nearest(target.x - self.x) * share, y: self.y + (target.y - self.y) * share, zoom: level }
    }

    /// The visible tiles, the nearest to the middle first. Nothing for a view without a size, and
    /// for numbers that name no tiles.
    pub fn tiles(&self, size: Size) -> Vec<Tile> {
        if !(size.width > 0.0 && size.height > 0.0) {
            return Vec::new();
        }
        let level = smaller(DEEPEST, larger(0.0, self.zoom.round())) as i64;
        let count = 1_i64 << level;
        let side = self.side();
        let length = side / count as f64;
        let (left, top) = (self.x * side - size.width / 2.0, self.y * side - size.height / 2.0);
        let (right, bottom) = ((left + size.width).next_down(), (top + size.height).next_down());
        let ends = [left, right, top, bottom].map(|edge| (edge / length).floor());
        // A view of more tiles than any screen has names nothing.
        if !ends.iter().all(|end| end.abs() < 1e15)
            || (ends[1] - ends[0] + 1.0) * (ends[3] - ends[2] + 1.0).max(1.0) > 1e6
        {
            return Vec::new();
        }
        let [first, last, highest, lowest] = ends.map(|end| end as i64);
        let (middle_x, middle_y) = (self.x * count as f64 - 0.5, self.y * count as f64 - 0.5);
        let first_row = highest.max(0);
        let last_row = (count - 1).min(lowest.max(0));
        if first > last || first_row > last_row {
            return Vec::new();
        }
        let columns = (last - first + 1) as usize;
        let visible = columns * (last_row - first_row + 1) as usize;
        let mut local = [(0.0, 0_u32, 0_u32); 16];
        let mut large;
        let found = if visible <= local.len() {
            &mut local[..visible]
        } else {
            large = vec![(0.0, 0, 0); visible];
            &mut large[..]
        };
        for (row, entries) in (first_row..=last_row).zip(found.chunks_exact_mut(columns)) {
            let dy = row as f64 - middle_y;
            for (offset, slot) in entries.iter_mut().enumerate() {
                let dx = (first + offset as i64) as f64 - middle_x;
                *slot = (dx * dx + dy * dy, offset as u32, row as u32);
            }
        }
        found.sort_by_key(|entry| entry.0.to_bits());
        found
            .iter()
            .map(|&(_, offset, row)| {
                let column = first + i64::from(offset);
                let row = i64::from(row);
                let origin = Point { x: column as f64 * length - left, y: row as f64 * length - top };
                Tile { zoom: level, x: column & (count - 1), y: row, origin, length }
            })
            .collect()
    }

    pub fn cover(&self, size: Size, held: [i64; 3]) -> Option<Cover> {
        let tiles = self.tiles(size);
        let level = tiles.first()?.zoom;
        let count = 1_i64 << level;
        let across = count as f64;
        let start = self.x * self.side() - size.width / 2.0;
        let column = |tile: &Tile| ((tile.origin.x + start) / tile.length).round() as i64;
        let first = tiles.iter().map(column).min()?;
        let last = tiles.iter().map(column).max()?;
        let highest = tiles.iter().map(|tile| tile.y).min()?;
        let lowest = tiles.iter().map(|tile| tile.y).max()?;
        let is_near = held[0] == level
            && first.abs_diff(held[1]) <= REACH as u64
            && highest.abs_diff(held[2]) <= REACH as u64;
        let (base, top) = if is_near { (held[1], held[2]) } else { (first, highest) };
        let side = TILE_SIDE * across;
        Some(Cover {
            level,
            column: base,
            row: top,
            corner: Point { x: base as f64 / across, y: top as f64 / across },
            left: first as f64 / across,
            right: (last + 1) as f64 / across,
            top: if highest == 0 { -OPEN } else { highest as f64 / across },
            bottom: if lowest == count - 1 { OPEN } else { (lowest + 1) as f64 / across },
            smallest: if level == 0 { 0.0 } else { side * 0.5_f64.sqrt() },
            largest: if level as f64 == DEEPEST { OPEN } else { side * 2.0_f64.sqrt() },
            cells: tiles
                .iter()
                .map(|tile| {
                    let column = column(tile);
                    Cell {
                        column,
                        row: tile.y,
                        x: tile.x,
                        left: (column - base) as f64 * TILE_SIDE,
                        top: (tile.y - top) as f64 * TILE_SIDE,
                    }
                })
                .collect(),
        })
    }
}
