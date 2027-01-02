use std::array;
use std::iter;

use super::math::{cos, sin};
use super::picture::{Image, Picture};
use super::shade;

pub const LONGEST_SIDE: usize = 4096;
pub const LARGEST_TEXTURE: usize = 4096;

const COUNT: f32 = 32.0;
const LEVELS: f32 = 4095.0;
const BAND: usize = 16;
const LANES: usize = 8;

#[derive(Clone, Copy)]
struct Place {
    first: usize,
    second: usize,
    part: f32,
}

struct Texture<const CHANNELS: usize> {
    side: usize,
    texels: Vec<[u16; CHANNELS]>,
}

impl<const CHANNELS: usize> Texture<CHANNELS> {
    fn new(picture: Picture, channels: [usize; CHANNELS]) -> Option<Self> {
        let side = picture.width;
        if side != picture.height || !side.is_power_of_two() || side > LARGEST_TEXTURE {
            return None;
        }
        let linear: [u16; 256] = array::from_fn(|level| {
            let value = level as f64 / 255.0;
            let light = if value <= 0.04045 { value / 12.92 } else { ((value + 0.055) / 1.055).powf(2.4) };
            (light * 4095.0).round() as u16
        });
        let mut texels = vec![[0; CHANNELS]; side * side];
        for (band, rows) in picture.rgba.chunks(side * BAND).enumerate() {
            for (column, texels) in texels.chunks_exact_mut(side).enumerate() {
                let pixels = rows[column..].iter().step_by(side);
                for (texel, pixel) in texels[band * BAND..].iter_mut().zip(pixels) {
                    *texel = channels.map(|channel| linear[usize::from(pixel[channel])]);
                }
            }
        }
        Some(Self { side, texels })
    }

    #[inline]
    fn step(&self, coordinate: f32) -> i64 {
        let place = (coordinate * self.side as f32 - 0.5) * 256.0;
        let (whole, rest) = (place as i64, place - (place as i64) as f32);
        whole + i64::from(rest >= 0.5) - i64::from(rest <= -0.5)
    }

    #[inline]
    fn steps(&self, coordinates: [f32; LANES]) -> [i32; LANES] {
        coordinates.map(|coordinate| {
            let place = (coordinate * self.side as f32 - 0.5) * 256.0;
            let whole = place as i32;
            let rest = place - whole as f32;
            (whole + i32::from(rest >= 0.5) - i32::from(rest <= -0.5)) as f32 as i32
        })
    }

    #[inline]
    fn place(&self, step: i64) -> Place {
        let position = step as f32 / 256.0;
        let start = floor(position);
        let first = start as usize & (self.side - 1);
        Place { first, second: (first + 1) & (self.side - 1), part: position - start as f32 }
    }

    #[inline]
    fn columns(&self, x: Place) -> [&[[u16; CHANNELS]]; 2] {
        [x.first, x.second].map(|column| &self.texels[column * self.side..][..self.side])
    }

    #[inline]
    fn sample([left, right]: [&[[u16; CHANNELS]]; 2], across: f32, y: Place) -> [u16; CHANNELS] {
        let corners = [left[y.first], right[y.first], left[y.second], right[y.second]];
        array::from_fn(|channel| {
            let [upper_left, upper_right, lower_left, lower_right] = corners.map(|corner| f32::from(corner[channel]));
            let upper = upper_left * (1.0 - across) + upper_right * across;
            let lower = lower_left * (1.0 - across) + lower_right * across;
            nearest(upper * (1.0 - y.part) + lower * y.part) as u16
        })
    }
}

#[inline]
fn floor(value: f32) -> i64 {
    let whole = value as i64;
    whole - i64::from(whole as f32 > value)
}

#[inline]
fn nearest(level: f32) -> i32 {
    let whole = level as i32;
    whole + i32::from(level - whole as f32 >= 0.5)
}

impl Texture<1> {
    #[inline]
    fn write(&self, [left, right]: [&[[u16; 1]]; 2], across: f32, steps: [i32; LANES]) -> [u16; LANES] {
        let mut corners = [[0u16; LANES]; 4];
        for (lane, step) in steps.iter().enumerate() {
            let first = (step >> 8) as usize & (self.side - 1);
            let second = (first + 1) & (self.side - 1);
            [corners[0][lane], corners[1][lane]] = [left[first][0], right[first][0]];
            [corners[2][lane], corners[3][lane]] = [left[second][0], right[second][0]];
        }
        array::from_fn(|lane| {
            let [upper_left, upper_right, lower_left, lower_right] = corners.map(|corner| f32::from(corner[lane]));
            let part = (steps[lane] & 255) as f32 / 256.0;
            let upper = upper_left * (1.0 - across) + upper_right * across;
            let lower = lower_left * (1.0 - across) + lower_right * across;
            nearest(upper * (1.0 - part) + lower * part) as u16
        })
    }
}

struct Column {
    inset: f32,
    slope: f32,
}

struct Axis {
    number: f32,
    step: i64,
    place: Place,
    is_moved: bool,
}

impl Axis {
    fn new(number: f32) -> Self {
        Self { number, step: i64::MIN, place: Place { first: 0, second: 0, part: 0.0 }, is_moved: true }
    }

    fn move_to(&mut self, noise: &Texture<2>, drift: f32) {
        let step = noise.step(self.number / 256.0 + drift);
        self.is_moved = step != self.step;
        if self.is_moved {
            (self.step, self.place) = (step, noise.place(step));
        }
    }
}

struct Block {
    axis: Axis,
    speed: f32,
    offset: f32,
}

#[derive(Clone, Copy)]
struct Tile {
    glyph: u16,
    line: u16,
    is_changed: bool,
}

const UNSEEN: Tile = Tile { glyph: u16::MAX, line: u16::MAX, is_changed: false };

#[derive(Clone, Copy, Default)]
struct Run {
    column: u32,
    tile: u32,
    first: u32,
    end: u32,
}

fn by_row(runs: &[Run], height: usize) -> Vec<Run> {
    let mut places = vec![0; height + 1];
    runs.iter().for_each(|run| places[run.first as usize + 1] += 1);
    let mut start = 0;
    places.iter_mut().for_each(|place| {
        start += *place;
        *place = start;
    });
    let mut sorted = vec![Run::default(); runs.len()];
    for run in runs {
        let place = &mut places[run.first as usize];
        sorted[*place] = *run;
        *place += 1;
    }
    sorted
}

#[derive(Default)]
struct Page {
    width: usize,
    height: usize,
    heights: Vec<f32>,
    columns: Vec<Column>,
    blocks: Vec<Block>,
    cells: Vec<Axis>,
    cell_numbers: Vec<f32>,
    tiles: Vec<Tile>,
    lights: Vec<f32>,
    row_lights: Vec<f32>,
    runs: Vec<Run>,
    ink: Vec<u16>,
}

impl Page {
    fn new(width: usize, height: usize) -> Self {
        let heights = (0..height).map(|row| (row as f32 + 0.5) / height as f32 - 0.5 - 0.1).collect::<Vec<_>>();
        let ends = [heights[0], heights[height - 1]].map(|height| (height * -2.0 * COUNT) as i64);
        let (low, high) = (ends[0].min(ends[1]).min(0), ends[0].max(ends[1]).max(0));
        let cells = (low..=high).map(|cell| Axis::new(cell as f32)).collect::<Vec<_>>();
        let cell_numbers = cells.iter().map(|cell| cell.number / COUNT).collect();
        let (mut columns, mut blocks, mut runs) = (Vec::with_capacity(width), Vec::<Block>::new(), Vec::<Run>::new());
        let mut numbers = vec![0; height];
        for column in 0..width {
            let x = (column as f32 + 0.5) / width as f32 - 0.5;
            let place = 0.08 / x * 2.0 * COUNT;
            let (number, slope) = (place.trunc(), 0.9 - x.abs());
            columns.push(Column { inset: place - number, slope });
            if !number.is_finite() {
                continue;
            }
            if blocks.last().is_none_or(|block| block.axis.number != number) {
                let pixel = number / COUNT * width as f32;
                let (speed, offset) = (cos(pixel * 3.0) * 0.3 + 0.7, sin(pixel * 15.0));
                blocks.push(Block { axis: Axis::new(number), speed, offset });
            }
            let start = ((blocks.len() - 1) * cells.len()) as i64 - low;
            for (number, height) in numbers.iter_mut().zip(&heights) {
                *number = (slope * height * -2.0 * COUNT) as i32;
            }
            let mut first = 0;
            for group in numbers.chunk_by(|above, below| above == below) {
                let tile = (start + i64::from(group[0])) as u32;
                let end = first + group.len() as u32;
                runs.push(Run { column: column as u32, tile, first, end });
                first = end;
            }
        }
        let count = blocks.len() * cells.len();
        let (tiles, lights, runs, ink) =
            (vec![UNSEEN; count], vec![0.0; count], by_row(&runs, height), vec![0; width * height]);
        Self {
            width,
            height,
            heights,
            columns,
            blocks,
            cells,
            cell_numbers,
            tiles,
            lights,
            row_lights: vec![0.0; width],
            runs,
            ink,
        }
    }

    fn turn(&mut self, noise: &Texture<2>, time: f32) -> bool {
        let drift = time * 0.000_25;
        self.cells.iter_mut().for_each(|cell| cell.move_to(noise, drift));
        let mut changed = false;
        let tiles = self.tiles.chunks_exact_mut(self.cells.len()).zip(self.lights.chunks_exact_mut(self.cells.len()));
        for (block, (tiles, lights)) in self.blocks.iter_mut().zip(tiles) {
            let turned = time * block.speed;
            for (light, number) in lights.iter_mut().zip(&self.cell_numbers) {
                let phase = number + turned + block.offset;
                *light = 1.0 / ((phase - shade::floor(phase)) * 30.0) - 0.02;
            }
            block.axis.move_to(noise, drift);
            let x = block.axis.place;
            let columns = noise.columns(x);
            for (cell, tile) in self.cells.iter().zip(tiles) {
                tile.is_changed = false;
                if block.axis.is_moved || cell.is_moved {
                    let levels = Texture::sample(columns, x.part, cell.place);
                    let [glyph, line] = levels.map(|level| (u32::from(level) * 256 / 4095) as u16);
                    tile.is_changed = (glyph, line) != (tile.glyph, tile.line);
                    changed |= tile.is_changed;
                    (tile.glyph, tile.line) = (glyph, line);
                }
            }
        }
        changed
    }

    fn write(&mut self, symbols: &Texture<1>) {
        for run in &self.runs {
            let tile = self.tiles[run.tile as usize];
            if !tile.is_changed {
                continue;
            }
            let Column { inset, slope } = self.columns[run.column as usize];
            let (cell, line) = (self.cells[run.tile as usize % self.cells.len()].number, f32::from(tile.line));
            let glyph = symbols.place(symbols.step((inset * 0.8 + f32::from(tile.glyph)) * -0.25));
            let texels = symbols.columns(glyph);
            let rows = run.first as usize..run.end as usize;
            let mut ink = self.ink[rows.start * self.width + run.column as usize..].iter_mut().step_by(self.width);
            for some in self.heights[rows].chunks(LANES) {
                let mut heights = [0.0; LANES];
                heights[..some.len()].copy_from_slice(some);
                let places = heights.map(|height| ((slope * height * -2.0 * COUNT - cell) * 0.8 + line) * -0.25);
                let levels = symbols.write(texels, glyph.part, symbols.steps(places));
                levels[..some.len()].iter().zip(ink.by_ref()).for_each(|(level, ink)| *ink = *level);
            }
        }
    }

    fn light(&mut self, pixels: &mut [u8]) {
        self.row_lights.fill(0.0);
        let lights = &mut self.row_lights;
        let mut runs = self.runs.iter().peekable();
        let lines = pixels.as_chunks_mut::<4>().0.chunks_exact_mut(self.width);
        for (row, (ink, line)) in self.ink.chunks_exact(self.width).zip(lines).enumerate() {
            for run in iter::from_fn(|| runs.next_if(|run| run.first as usize == row)) {
                lights[run.column as usize] = self.lights[run.tile as usize];
            }
            for ((pixel, ink), light) in line.iter_mut().zip(ink).zip(lights.iter()) {
                *pixel = lit(*ink, *light).to_le_bytes();
            }
        }
    }
}

#[inline]
fn lit(ink: u16, light: f32) -> u32 {
    let ink = f32::from(ink) / LEVELS;
    let alpha = ink * light;
    let alpha = if alpha > 0.0 { alpha } else { 0.0 };
    let alpha = if alpha < 1.0 { alpha } else { 1.0 };
    let color = shade::level(ink * alpha * 255.0);
    color | (color << 8) | (color << 16) | (shade::level(alpha * alpha * 255.0) << 24)
}

fn bytes(width: usize, height: usize) -> Option<usize> {
    let sides = 1..=LONGEST_SIDE;
    (sides.contains(&width) && sides.contains(&height)).then(|| width * height * 4)
}

pub struct Rain {
    symbols: Texture<1>,
    noise: Texture<2>,
    page: Page,
}

impl Rain {
    pub fn new(symbols: Picture, noise: Picture) -> Option<Self> {
        Some(Self { symbols: Texture::new(symbols, [1])?, noise: Texture::new(noise, [2, 1])?, page: Page::default() })
    }

    pub fn draw(&mut self, width: usize, height: usize, time: f32) -> Option<Image> {
        let mut pixels = vec![0; bytes(width, height)?];
        self.draw_into(width, height, time, &mut pixels).then_some(Image { width, height, pixels })
    }

    pub fn draw_into(&mut self, width: usize, height: usize, time: f32, pixels: &mut [u8]) -> bool {
        if time.is_nan() || time.abs() >= 1e9 || bytes(width, height) != Some(pixels.len()) {
            return false;
        }
        if (self.page.width, self.page.height) != (width, height) {
            self.page = Page::new(width, height);
        }
        if self.page.turn(&self.noise, time) {
            self.page.write(&self.symbols);
        }
        self.page.light(pixels);
        true
    }
}
