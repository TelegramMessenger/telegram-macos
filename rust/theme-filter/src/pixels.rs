use std::array::from_fn;
use std::slice::ChunksMut;

type Block = [[u8; 4]; BLOCK];
type Levels = [u8; BLOCK];
pub type Weights = [[u16; 3]; 3];

const BLOCK: usize = 16;
const ONE: u16 = 1 << 10;
const HALF: u16 = ONE / 2;

pub fn filter(rows: ChunksMut<u8>, row_bytes: usize, weights: &Weights) {
    let [blue, green, red] = *weights;
    if blue == green && green == red {
        for_rows(rows, row_bytes, weights, |block| mix_block(block, |levels| [mix(levels, blue); 3]));
    } else if let [[blue, 0, 0], [0, green, 0], [0, 0, red]] = *weights {
        let scales = [[blue, green, red, ONE]; BLOCK];
        let quarters = scales.map(|scale| scale.map(|weight| weight / 4));
        let rests = scales.map(|scale| scale.map(|weight| weight % 4));
        for_rows(rows, row_bytes, weights, |block| {
            let levels = block.as_flattened_mut().iter_mut();
            for ((level, quarter), rest) in levels.zip(quarters.as_flattened()).zip(rests.as_flattened()) {
                let wide = widen(*level);
                *level = divide(wide * quarter, wide * rest);
            }
        });
    } else {
        for_rows(rows, row_bytes, weights, |block| {
            mix_block(block, |levels| [mix(levels, blue), mix(levels, green), mix(levels, red)]);
        });
    }
}

#[inline(always)]
fn for_rows(rows: ChunksMut<u8>, row_bytes: usize, weights: &Weights, work: impl Fn(&mut Block)) {
    let lanes = |[blue, green, red]: [u16; 3]| u64::from(blue) | u64::from(green) << 21 | u64::from(red) << 42;
    let columns: [u64; 3] = from_fn(|source| lanes(weights.map(|row| row[source])));
    let halves = lanes([HALF; 3]);
    for row in rows {
        let (blocks, rest) = row[..row_bytes].as_chunks_mut::<4>().0.as_chunks_mut::<BLOCK>();
        for block in blocks {
            if block.iter().fold(0, |all, &pixel| all | u32::from_le_bytes(pixel)) & 0x00ff_ffff != 0 {
                work(block);
            }
        }
        for pixel in rest {
            let [blue, green, red, _] = pixel.map(u64::from);
            let sums = blue * columns[0] + green * columns[1] + red * columns[2] + halves;
            *pixel = [(sums >> 10) as u8, (sums >> 31) as u8, (sums >> 52) as u8, pixel[3]];
        }
    }
}

#[inline(always)]
fn mix_block(block: &mut Block, work: impl Fn([&Levels; 3]) -> [Levels; 3]) {
    let pixels = block.map(u32::from_le_bytes);
    let blue = pixels.map(|pixel| pixel as u8);
    let green = pixels.map(|pixel| (pixel >> 8) as u8);
    let red = pixels.map(|pixel| (pixel >> 16) as u8);
    let alpha = pixels.map(|pixel| (pixel >> 24) as u8);
    let [blue, green, red] = work([&blue, &green, &red]);
    for index in 0..BLOCK {
        block[index] = [blue[index], green[index], red[index], alpha[index]];
    }
}

#[inline(always)]
fn mix(levels: [&Levels; 3], weights: [u16; 3]) -> Levels {
    let [quarters, rests] = split(weights);
    from_fn(|index| {
        let sum = |weights: [u8; 3]| {
            widen(levels[0][index]) * widen(weights[0])
                + widen(levels[1][index]) * widen(weights[1])
                + widen(levels[2][index]) * widen(weights[2])
        };
        divide(sum(quarters), sum(rests))
    })
}

fn split(weights: [u16; 3]) -> [[u8; 3]; 2] {
    let quarters = weights.map(|weight| (weight / 4).min(255));
    [quarters.map(|quarter| quarter as u8), from_fn(|index| (weights[index] - quarters[index] * 4) as u8)]
}

#[inline(always)]
fn widen(level: u8) -> u16 {
    u16::from(level)
}

#[inline(always)]
fn divide(quarters: u16, rests: u16) -> u8 {
    ((quarters + (rests >> 2) + HALF / 4) >> 8) as u8
}
