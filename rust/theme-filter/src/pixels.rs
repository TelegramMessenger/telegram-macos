use std::array::from_fn;
use std::slice::ChunksMut;

type Block = [[u8; 4]; BLOCK];
pub type Weights = [[u16; 3]; 3];

const BLOCK: usize = 16;
const ONE: u16 = 1 << 10;
const HALF: u32 = 512;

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
        let [[wbb, wbg, wbr], [wgb, wgg, wgr], [wrb, wrg, wrr]] = w;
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
                let ob = (b[i] * wbb + g[i] * wbg + r[i] * wbr + HALF) >> 10;
                let og = (b[i] * wgb + g[i] * wgg + r[i] * wgr + HALF) >> 10;
                let or = (b[i] * wrb + g[i] * wrg + r[i] * wrr + HALF) >> 10;
                block[i] = (a[i] | ob | (og << 8) | (or << 16)).to_le_bytes();
            }
        });
    }
}

#[inline(always)]
fn for_rows(rows: ChunksMut<u8>, row_bytes: usize, weights: &Weights, work: impl Fn(&mut Block)) {
    let lanes = |[blue, green, red]: [u16; 3]| u64::from(blue) | u64::from(green) << 21 | u64::from(red) << 42;
    let columns: [u64; 3] = from_fn(|source| lanes(weights.map(|row| row[source])));
    let halves = lanes([ONE / 2; 3]);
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
