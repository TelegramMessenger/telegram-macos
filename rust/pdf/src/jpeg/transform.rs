use super::{Block, Grid};
use crate::function::truncated;
use std::sync::LazyLock;

type Wave = [f32; 8];
type Tile = [[u8; 8]; 8];

static WAVES: LazyLock<[Wave; 8]> = LazyLock::new(|| {
    std::array::from_fn(|i| {
        let scale = if i == 0 { 0.125f64.sqrt() } else { 0.5 };
        std::array::from_fn(|x| (scale * (((2 * x + 1) * i) as f64 * std::f64::consts::PI / 16.0).cos()) as f32)
    })
});

fn sample(x: f32) -> u8 {
    truncated((x + 128.0) + 0.5)
}

fn tile(block: &Block, scale: &[f32; 64], waves: &[Wave; 8]) -> Tile {
    if block[1..].iter().fold(0, |all, &x| all | x) == 0 {
        let value = (block[0] as f32 * scale[0] / 8.0 + 128.0).round() as u8;
        return [[value; 8]; 8];
    }
    let mut rows = [[0.0f32; 8]; 8];
    for ((source, table), down) in block.as_chunks::<8>().0.iter().zip(scale.as_chunks::<8>().0).zip(waves) {
        if source.iter().fold(0, |all, &x| all | x) == 0 {
            continue;
        }
        let mut sum = [0.0; 8];
        for i in 0..8 {
            if source[i] != 0 {
                let amplitude = source[i] as f32 * table[i];
                for (x, w) in sum.iter_mut().zip(waves[i]) {
                    *x += amplitude * w;
                }
            }
        }
        for (row, &y) in rows.iter_mut().zip(down) {
            for (pixel, x) in row.iter_mut().zip(sum) {
                *pixel += x * y;
            }
        }
    }
    let mut tile = [[0; 8]; 8];
    for (to, from) in tile.as_flattened_mut().iter_mut().zip(rows.as_flattened()) {
        *to = sample(*from);
    }
    tile
}

pub(super) struct Drawing<'a> {
    pub width: usize,
    pub columns: usize,
    pub max: Grid,
    pub planes: Vec<(Grid, &'a [f32; 64])>,
    pub mixed: bool,
}

impl Drawing<'_> {
    pub(super) fn rows<'a>(&self, blocks: &'a mut [Vec<Block>]) -> Vec<Vec<&'a mut [Block]>> {
        let mut planes: Vec<_> = self
            .planes
            .iter()
            .zip(blocks)
            .map(|((factor, _), blocks)| blocks.chunks_exact_mut(self.columns * factor.count()))
            .collect();
        std::iter::from_fn(|| planes.iter_mut().map(Iterator::next).collect()).collect()
    }

    pub(super) fn strip(&self, blocks: Vec<&mut [Block]>, output: &mut [u8]) {
        let waves = &*WAVES;
        let planes: Vec<Vec<u8>> = self
            .planes
            .iter()
            .zip(blocks)
            .map(|(&(factor, scale), blocks)| {
                let columns = self.columns * factor.x;
                let mut plane = vec![0; columns * factor.y * 64];
                for (out, line) in plane.chunks_exact_mut(columns * 64).zip(blocks.chunks_exact_mut(columns)) {
                    for (column, block) in line.iter_mut().enumerate() {
                        for (y, samples) in tile(block, scale, waves).iter().enumerate() {
                            out[y * columns * 8 + column * 8..][..8].copy_from_slice(samples);
                        }
                        block.fill(0);
                    }
                }
                plane
            })
            .collect();
        let count = planes.len();
        let mut lines = vec![vec![0; self.width]; count];
        for (y, out) in output.chunks_exact_mut(self.width * count).enumerate() {
            for ((line, plane), &(factor, _)) in lines.iter_mut().zip(&planes).zip(&self.planes) {
                let row = &plane[y * factor.y / self.max.y * self.columns * factor.x * 8..];
                spread(row, line, factor.x, self.max.x);
            }
            match lines.as_mut_slice() {
                [levels] => out.copy_from_slice(levels),
                [first, second, third] => {
                    if self.mixed {
                        mix(first, second, third, 0);
                    }
                    for (((pixel, &a), &b), &c) in
                        out.as_chunks_mut::<3>().0.iter_mut().zip(&*first).zip(&*second).zip(&*third)
                    {
                        *pixel = [a, b, c];
                    }
                }
                [first, second, third, fourth] => {
                    if self.mixed {
                        mix(first, second, third, 255);
                    }
                    let inks = first.iter().zip(&*second).zip(&*third).zip(&*fourth);
                    for (pixel, (((&a, &b), &c), &d)) in out.as_chunks_mut::<4>().0.iter_mut().zip(inks) {
                        *pixel = [a, b, c, d];
                    }
                }
                _ => {}
            }
        }
    }
}

fn spread(row: &[u8], line: &mut [u8], factor: usize, max: usize) {
    if factor == max {
        line.copy_from_slice(&row[..line.len()]);
    } else if factor * 2 == max {
        let (pairs, last) = line.as_chunks_mut::<2>();
        for (pair, &level) in pairs.iter_mut().zip(row) {
            *pair = [level; 2];
        }
        if let [level] = last {
            *level = row[pairs.len()];
        }
    } else {
        for (x, level) in line.iter_mut().enumerate() {
            *level = row[x * factor / max];
        }
    }
}

fn mix(first: &mut [u8], second: &mut [u8], third: &mut [u8], inverted: u8) {
    for ((first, second), third) in first.iter_mut().zip(second).zip(third) {
        let light = i16::from(*first);
        let blue = i16::from(*second) - 128;
        let red = i16::from(*third) - 128;
        let share = |blues: i32, reds: i32| ((i32::from(blue) * blues + i32::from(red) * reds + 32768) >> 16) as i16;
        let level = |value: i16| value.clamp(0, 255) as u8 ^ inverted;
        *first = level(light + red + share(0, 26345));
        *second = level(light - red + share(-22554, 18734));
        *third = level(light + 2 * blue + share(-14942, 0));
    }
}

#[test]
fn shifted_samples_round_like_swift_on_both_sides_of_every_half() {
    for i in -129..=128 {
        let boundary = i as f32 + 0.5;
        for x in [boundary.next_down(), boundary, boundary.next_up()] {
            assert_eq!(sample(x), (x + 128.0).round() as u8);
        }
    }
}

#[test]
fn mixed_colors_keep_the_exact_fixed_point_sums() {
    for color in 0..1 << 24 {
        let [light, blue, red, _] = i32::to_le_bytes(color);
        let (level, b, r) = (((light as i32) << 16) + 32768, blue as i32 - 128, red as i32 - 128);
        let [mut first, mut second, mut third] = [[light], [blue], [red]];
        mix(&mut first, &mut second, &mut third, 0);
        let sums = [level + 91881 * r, level - 22554 * b - 46802 * r, level + 116130 * b];
        assert_eq!([first[0], second[0], third[0]], sums.map(|sum| (sum >> 16).clamp(0, 255) as u8));
    }
}
