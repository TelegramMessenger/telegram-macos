use std::array::from_fn;
use std::slice::ChunksMut;

type Block = [[u8; 4]; BLOCK];
pub type Weights = [[u16; 3]; 3];

const BLOCK: usize = 16;
const ONE: u16 = 1 << 10;
const HALF: u32 = 512;
const LUT_WARMUP_BLOCKS: usize = 64;

struct MatrixLut {
    blue: [u64; 256],
    green: [u64; 256],
    red: [u64; 256],
}

impl MatrixLut {
    #[inline(never)]
    fn new(columns: [u64; 3], halves: u64) -> Self {
        Self {
            blue: from_fn(|value| value as u64 * columns[0] + halves),
            green: from_fn(|value| value as u64 * columns[1]),
            red: from_fn(|value| value as u64 * columns[2]),
        }
    }
}

#[inline(always)]
fn pack_lanes([blue, green, red]: [u16; 3]) -> u64 {
    u64::from(blue) | u64::from(green) << 21 | u64::from(red) << 42
}

#[inline(always)]
fn unpack_pixel(sums: u64, alpha: u8) -> [u8; 4] {
    [(sums >> 10) as u8, (sums >> 31) as u8, (sums >> 52) as u8, alpha]
}

#[inline(always)]
fn has_color(block: &Block) -> bool {
    block.iter().fold(0, |all, &pixel| all | u32::from_le_bytes(pixel)) & 0x00ff_ffff != 0
}

#[inline(always)]
fn apply_lut_block(block: &mut Block, lut: &MatrixLut) {
    for chunk in block.as_chunks_mut::<4>().0 {
        let p0 = u32::from_le_bytes(chunk[0]);
        let p1 = u32::from_le_bytes(chunk[1]);
        let p2 = u32::from_le_bytes(chunk[2]);
        let p3 = u32::from_le_bytes(chunk[3]);
        let s0 = lut.blue[(p0 & 0xff) as usize]
            + lut.green[((p0 >> 8) & 0xff) as usize]
            + lut.red[((p0 >> 16) & 0xff) as usize];
        let s1 = lut.blue[(p1 & 0xff) as usize]
            + lut.green[((p1 >> 8) & 0xff) as usize]
            + lut.red[((p1 >> 16) & 0xff) as usize];
        let s2 = lut.blue[(p2 & 0xff) as usize]
            + lut.green[((p2 >> 8) & 0xff) as usize]
            + lut.red[((p2 >> 16) & 0xff) as usize];
        let s3 = lut.blue[(p3 & 0xff) as usize]
            + lut.green[((p3 >> 8) & 0xff) as usize]
            + lut.red[((p3 >> 16) & 0xff) as usize];
        chunk[0] = unpack_pixel(s0, (p0 >> 24) as u8);
        chunk[1] = unpack_pixel(s1, (p1 >> 24) as u8);
        chunk[2] = unpack_pixel(s2, (p2 >> 24) as u8);
        chunk[3] = unpack_pixel(s3, (p3 >> 24) as u8);
    }
}

#[inline(always)]
fn apply_swar_pixel(pixel: &mut [u8; 4], columns: [u64; 3], halves: u64) {
    let [blue, green, red, alpha] = *pixel;
    let sums = u64::from(blue) * columns[0] + u64::from(green) * columns[1] + u64::from(red) * columns[2] + halves;
    *pixel = unpack_pixel(sums, alpha);
}

pub fn filter(rows: ChunksMut<u8>, row_bytes: usize, weights: &Weights) {
    let [blue, green, red] = *weights;
    let w = weights.map(|row| row.map(u32::from));
    if blue == green && green == red {
        let [wb, wg, wr] = w[0];
        for_rows(rows, row_bytes, weights, |block| {
            let mut b = [0u32; BLOCK];
            let mut g = [0u32; BLOCK];
            let mut r = [0u32; BLOCK];
            let mut a = [0u32; BLOCK];
            for i in 0..BLOCK {
                let p = u32::from_le_bytes(block[i]);
                b[i] = p & 0xff;
                g[i] = (p >> 8) & 0xff;
                r[i] = (p >> 16) & 0xff;
                a[i] = p & 0xff00_0000;
            }
            for i in 0..BLOCK {
                let y = (b[i] * wb + g[i] * wg + r[i] * wr + HALF) >> 10;
                block[i] = (a[i] | y | (y << 8) | (y << 16)).to_le_bytes();
            }
        });
    } else if let [[blue, 0, 0], [0, green, 0], [0, 0, red]] = *weights {
        let scales = [[blue, green, red, ONE]; BLOCK];
        let quarters = scales.map(|scale| scale.map(|weight| weight / 4));
        let rests = scales.map(|scale| scale.map(|weight| weight % 4));
        for_rows(rows, row_bytes, weights, |block| {
            let levels = block.as_flattened_mut().iter_mut();
            for ((level, quarter), rest) in levels.zip(quarters.as_flattened()).zip(rests.as_flattened()) {
                let wide = u16::from(*level);
                *level = ((wide * quarter + ((wide * rest) >> 2) + 128) >> 8) as u8;
            }
        });
    } else {
        let columns: [u64; 3] = from_fn(|source| pack_lanes(weights.map(|row| row[source])));
        let halves = pack_lanes([ONE / 2; 3]);
        let mut lut: Option<MatrixLut> = None;
        let mut colored_blocks = 0usize;
        for row in rows {
            let (blocks, rest) = row[..row_bytes].as_chunks_mut::<4>().0.as_chunks_mut::<BLOCK>();
            for block in blocks {
                if !has_color(block) {
                    continue;
                }
                if let Some(table) = &lut {
                    apply_lut_block(block, table);
                } else if colored_blocks >= LUT_WARMUP_BLOCKS {
                    let table = lut.insert(MatrixLut::new(columns, halves));
                    apply_lut_block(block, table);
                } else {
                    colored_blocks += 1;
                    for pixel in block.iter_mut() {
                        apply_swar_pixel(pixel, columns, halves);
                    }
                }
            }
            for pixel in rest {
                apply_swar_pixel(pixel, columns, halves);
            }
        }
    }
}

#[inline(always)]
fn for_rows(rows: ChunksMut<u8>, row_bytes: usize, weights: &Weights, work: impl Fn(&mut Block)) {
    let columns: [u64; 3] = from_fn(|source| pack_lanes(weights.map(|row| row[source])));
    let halves = pack_lanes([ONE / 2; 3]);
    for row in rows {
        let (blocks, rest) = row[..row_bytes].as_chunks_mut::<4>().0.as_chunks_mut::<BLOCK>();
        for block in blocks {
            if has_color(block) {
                work(block);
            }
        }
        for pixel in rest {
            apply_swar_pixel(pixel, columns, halves);
        }
    }
}
