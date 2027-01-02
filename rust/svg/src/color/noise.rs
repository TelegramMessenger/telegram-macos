use super::pixels::Color;
use super::region::Rect;
use path_raster::Point;

const COUNT: usize = 256;
const MOST: i64 = i32::MAX as i64;
const MOST_OCTAVES: f64 = 10.0;
const FARTHEST: f64 = 1e12;

pub(super) struct Noise {
    seed: i64,
    octaves: usize,
    is_fractal: bool,
    frequency: Point,
    tile: Option<Tile>,
    scale: Point,
    origin: Point,
}

#[derive(Clone, Copy)]
struct Tile {
    count: [i64; 2],
    end: [i64; 2],
}

pub(super) struct Place {
    cells: [usize; 2],
    offset: f32,
    share: f32,
}

pub(super) struct Grid {
    order: [u8; COUNT],
    slopes: [[Color; 2]; COUNT],
}

struct Random(i64);

impl Random {
    fn next(&mut self) -> usize {
        self.0 = self.0 * 16807 % MOST;
        self.0 as usize
    }
}

impl Tile {
    fn new(rect: Rect, frequency: &mut Point) -> Self {
        let size = rect.size();
        for (frequency, size) in frequency.iter_mut().zip(size) {
            let [low, high] = [f64::floor, f64::ceil].map(|round| round(size * *frequency) / size);
            if *frequency != 0.0 {
                *frequency = if *frequency / low < high / *frequency { low } else { high };
            }
        }
        let whole = |value: f64| value.floor().clamp(-FARTHEST, FARTHEST) as i64;
        let count = [0, 1].map(|axis| whole(size[axis] * frequency[axis] + 0.5));
        Self { count, end: [0, 1].map(|axis| whole(rect.low[axis] * frequency[axis]) + count[axis]) }
    }
}

impl Noise {
    pub fn new(is_fractal: bool, frequency: Point, octaves: f64, seed: f64, [scale, origin]: [Point; 2]) -> Self {
        let octaves = octaves.min(MOST_OCTAVES) as usize;
        Self { seed: seed as i64, octaves, is_fractal, frequency, tile: None, scale, origin }
    }

    pub fn stitched(mut self, rect: Rect) -> Self {
        self.tile = Some(Tile::new(rect, &mut self.frequency));
        self
    }

    pub fn cost(&self) -> usize {
        2 + self.octaves * 2
    }

    pub fn grid(&self) -> Grid {
        let seed = if self.seed <= 0 { -(self.seed % (MOST - 1)) + 1 } else { self.seed.min(MOST - 1) };
        let mut random = Random(seed);
        let mut slopes = [[[0.0; 4]; 2]; COUNT];
        for channel in [2, 1, 0, 3] {
            for slope in &mut slopes {
                let side = [0, 1].map(|_| (random.next() % (2 * COUNT)) as f32 / COUNT as f32 - 1.0);
                let length = (side[0] * side[0] + side[1] * side[1]).sqrt();
                for axis in 0..2 {
                    slope[axis][channel] = if length > 0.0 { side[axis] / length } else { 0.0 };
                }
            }
        }
        let mut order = std::array::from_fn(|index| index as u8);
        for index in (1..COUNT).rev() {
            order.swap(index, random.next() % COUNT);
        }
        Grid { order, slopes }
    }

    pub fn places(&self, axis: usize, pixel: i32) -> impl Iterator<Item = Place> {
        let start = (f64::from(pixel) - self.origin[axis]) / self.scale[axis] * self.frequency[axis];
        let tile = self.tile.map(|tile| (tile.count[axis], tile.end[axis]));
        (0..self.octaves).map(move |octave| {
            let value = (start * (1 << octave) as f64).clamp(-FARTHEST, FARTHEST);
            let whole = value as i64;
            let whole = whole - i64::from(whole as f64 > value);
            let offset = (value - whole as f64) as f32;
            let cells = [whole, whole + 1].map(|cell| {
                let wrapped = tile.filter(|(_, end)| cell >= end << octave);
                (cell - wrapped.map_or(0, |(count, _)| count << octave)) as usize % COUNT
            });
            Place { cells, offset, share: offset * offset * (3.0 - 2.0 * offset) }
        })
    }

    pub fn color(&self, grid: &Grid, x: i32, down: &[Place]) -> Color {
        let mut sum = [0.0; 4];
        let mut part = 1.0;
        for (across, down) in self.places(0, x).zip(down) {
            for (sum, level) in sum.iter_mut().zip(grid.noise(&across, down)) {
                *sum += part * if self.is_fractal { level } else { level.abs() };
            }
            part /= 2.0;
        }
        let color = sum.map(|value| if self.is_fractal { (value + 1.0) / 2.0 } else { value }.clamp(0.0, 1.0));
        [color[0] * color[3], color[1] * color[3], color[2] * color[3], color[3]]
    }
}

impl Grid {
    fn noise(&self, across: &Place, down: &Place) -> Color {
        let [left, right] = across.cells.map(|cell| usize::from(self.order[cell]));
        let slope = |column: usize, row: usize| &self.slopes[usize::from(self.order[(column + row) % COUNT])];
        let [upper, lower] = down.cells.map(|row| [slope(left, row), slope(right, row)]);
        let mix = |share: f32, first: f32, second: f32| first + share * (second - first);
        let (x, y) = (across.offset, down.offset);
        let row = |[left, right]: [&[Color; 2]; 2], y: f32| {
            let mut levels = [0.0; 4];
            for (i, level) in levels.iter_mut().enumerate() {
                let first = x * left[0][i] + y * left[1][i];
                *level = mix(across.share, first, (x - 1.0) * right[0][i] + y * right[1][i]);
            }
            levels
        };
        let (upper, lower) = (row(upper, y), row(lower, y - 1.0));
        let mut levels = [0.0; 4];
        for (i, level) in levels.iter_mut().enumerate() {
            *level = mix(down.share, upper[i], lower[i]);
        }
        levels
    }
}
