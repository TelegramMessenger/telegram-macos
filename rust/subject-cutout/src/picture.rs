use crate::grid::{Grid, Regions, STEPS};
use crate::work;

const LONGEST_SIDE: f64 = 320.0;
const ROWS: usize = 8;

pub struct Source<'a> {
    pub pixels: &'a [u8],
    pub width: usize,
    pub height: usize,
    pub row_bytes: usize,
    pub is_bgra: bool,
}

impl Source<'_> {
    pub fn channels(&self) -> (usize, usize) {
        if self.is_bgra { (2, 0) } else { (0, 2) }
    }

    pub fn row(&self, y: usize) -> &[[u8; 4]] {
        self.pixels[y * self.row_bytes..][..self.width * 4].as_chunks().0
    }
}

pub struct Picture {
    pub grid: Grid,
    pub open: Vec<u8>,
    pub colors: Vec<[f32; 3]>,
    pub labs: Vec<[f32; 3]>,
    pub is_clear: Vec<bool>,
}

struct Band<'a> {
    first: usize,
    colors: &'a mut [[f32; 3]],
    labs: &'a mut [[f32; 3]],
    is_clear: &'a mut [bool],
}

impl Picture {
    pub fn new(source: &Source) -> Self {
        let (width, height) = (source.width, source.height);
        let scale = (LONGEST_SIDE / width.max(height) as f64).min(1.0);
        let side = |length: usize| ((length as f64 * scale).round() as usize).max(1);
        let grid = Grid { width: side(width), height: side(height) };
        let mut picture = Self {
            grid,
            open: grid.open_directions(),
            colors: vec![[0.0; 3]; grid.count()],
            labs: vec![[0.0; 3]; grid.count()],
            is_clear: vec![false; grid.count()],
        };
        let linear: Vec<f32> = (0..256).map(linear).collect();
        let bands = (picture.colors.chunks_mut(ROWS * grid.width))
            .zip(picture.labs.chunks_mut(ROWS * grid.width))
            .zip(picture.is_clear.chunks_mut(ROWS * grid.width))
            .enumerate()
            .map(|(at, ((colors, labs), is_clear))| Band { first: at * ROWS, colors, labs, is_clear });
        work::each(bands, |band| band.fill(source, grid, &linear));
        picture
    }

    pub fn labs_where(&self, is_wanted: impl Fn(usize) -> bool) -> Vec<[f32; 3]> {
        self.labs.iter().enumerate().filter(|(index, _)| is_wanted(*index)).map(|(_, lab)| *lab).collect()
    }

    pub fn contrast(&self, regions: &Regions, region: usize) -> f32 {
        let grid = self.grid;
        let is_inside = |index: usize| regions.labels[index] as usize == region;
        let (mut sum, mut count) = (0.0_f32, 0.0_f32);
        for &index in regions.places(region) {
            let index = index as usize;
            let (x, y) = grid.place(index);
            for (across, down, _) in STEPS.into_iter().filter(|step| step.2 == 1.0) {
                let Some(next) = grid.index(x + across, y + down).filter(|&next| !is_inside(next)) else { continue };
                let inner = grid.index(x - 2 * across, y - 2 * down).filter(|&inner| is_inside(inner)).unwrap_or(index);
                let outer = grid.index(x + 3 * across, y + 3 * down).filter(|&outer| !is_inside(outer)).unwrap_or(next);
                sum += distance(self.labs[inner], self.labs[outer]);
                count += 1.0;
            }
        }
        sum / count.max(1.0)
    }
}

impl Band<'_> {
    fn fill(self, source: &Source, grid: Grid, linear: &[f32]) {
        let (red, blue) = source.channels();
        let cell = |place: usize, length: usize, count: usize| {
            let start = place * length / count;
            start..((place + 1) * length / count).max(start + 1)
        };
        let columns: Vec<_> = (0..grid.width).map(|x| cell(x, source.width, grid.width)).collect();
        let mut sums = vec![[0_u32; 4]; grid.width];
        let rows = self.colors.chunks_mut(grid.width).zip(self.labs.chunks_mut(grid.width));
        for (y, ((colors, labs), is_clear)) in rows.zip(self.is_clear.chunks_mut(grid.width)).enumerate() {
            let lines = cell(self.first + y, source.height, grid.height);
            sums.fill([0; 4]);
            for line in lines.clone() {
                let line = source.row(line);
                for (sum, columns) in sums.iter_mut().zip(&columns) {
                    let mut own = [0_u32; 4];
                    for pixel in &line[columns.clone()] {
                        for (own, &byte) in own.iter_mut().zip(pixel) {
                            *own += u32::from(byte);
                        }
                    }
                    for (sum, own) in sum.iter_mut().zip(own) {
                        *sum = sum.wrapping_add(own);
                    }
                }
            }
            for (x, sum) in sums.iter().enumerate() {
                let scale = 1.0 / sum[3].max(1) as f32;
                let color = [sum[red] as f32 * scale, sum[1] as f32 * scale, sum[blue] as f32 * scale];
                colors[x] = color;
                labs[x] = lab(color, linear);
                is_clear[x] = (sum[3] as usize) < 128 * lines.len() * columns[x].len();
            }
        }
    }
}

fn linear(value: u32) -> f32 {
    let part = f64::from(value) / 255.0;
    (if part <= 0.04045 { part / 12.92 } else { ((part + 0.055) / 1.055).powf(2.4) }) as f32
}

fn lab(color: [f32; 3], linear: &[f32]) -> [f32; 3] {
    let [red, green, blue] = color.map(|value| linear[((value * 255.0 + 0.5) as usize).min(255)]);
    let root = |value: f32| if value > 0.008856 { cube_root(value) } else { 7.787 * value + 0.137931 };
    let x = root((0.4124564 * red + 0.3575761 * green + 0.1804375 * blue) / 0.95047);
    let y = root(0.2126729 * red + 0.7151522 * green + 0.072175 * blue);
    let z = root((0.0193339 * red + 0.119192 * green + 0.9503041 * blue) / 1.08883);
    [116.0 * y - 16.0, 500.0 * (x - y), 200.0 * (y - z)]
}

fn cube_root(value: f32) -> f32 {
    const ROOT: f64 = 1.259_921_049_894_873_2;
    const SQUARE: f64 = 1.587_401_051_968_199_4;
    const FACTORS: [f64; 5] = [1.0 / SQUARE, 1.0 / ROOT, 1.0, ROOT, SQUARE];
    let bits = value.to_bits();
    let power = (bits >> 23) as i32 - 126;
    let part = f64::from(f32::from_bits(bits & 0x7f_ffff | 126 << 23));
    let guess = (0.492_659_620_528_969_55 + (0.697_570_460_207_922_8 - 0.191_502_161_678_719_07 * part) * part) as f32;
    let cube = f64::from(guess * guess * guess);
    let root = f64::from(guess) * (cube + 2.0 * part) / (2.0 * cube + part) * FACTORS[(2 + power % 3) as usize];
    root as f32 * f32::from_bits(((127 + power / 3) as u32) << 23)
}

#[inline(always)]
pub fn dot(first: [f32; 3], second: [f32; 3]) -> f32 {
    first[0] * second[0] + first[1] * second[1] + first[2] * second[2]
}

#[inline(always)]
pub fn step(first: [f32; 3], second: [f32; 3]) -> [f32; 3] {
    [first[0] - second[0], first[1] - second[1], first[2] - second[2]]
}

#[inline(always)]
pub fn distance(first: [f32; 3], second: [f32; 3]) -> f32 {
    let step = step(first, second);
    dot(step, step).sqrt()
}
