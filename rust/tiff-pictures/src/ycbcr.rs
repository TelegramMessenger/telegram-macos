use crate::directory::{Directory, FileBytes, Tag};
use std::sync::OnceLock;
use std::sync::atomic::{AtomicUsize, Ordering};

const TABLE_THRESHOLD: usize = 65_536;

struct ChannelTables {
    red: [[u8; 256]; 256],
    blue: [[u8; 256]; 256],
}

pub struct Ycbcr {
    pub sub_x: usize,
    pub sub_y: usize,
    luma: [f32; 256],
    luma_green: [f32; 256],
    red: [f32; 256],
    blue: [f32; 256],
    red_green: [f32; 256],
    blue_green: [f32; 256],
    painted: AtomicUsize,
    tables: OnceLock<Box<ChannelTables>>,
}

impl Ycbcr {
    pub fn new(directory: &Directory, file: &FileBytes) -> Option<Box<Self>> {
        let subsampling = match directory.has(Tag::YcbcrSubsampling) {
            true => directory.values(file, Tag::YcbcrSubsampling, 2)?,
            false => vec![2, 2],
        };
        let [sub_x, sub_y] = subsampling[..] else {
            return None;
        };
        if ![1, 2, 4].contains(&sub_x) || ![1, 2, 4].contains(&sub_y) || sub_y > sub_x {
            return None;
        }
        let [red, green, blue] = match directory.has(Tag::YcbcrCoefficients) {
            true => directory.ratios(file, Tag::YcbcrCoefficients)?,
            false => [0.299, 0.587, 0.114],
        };
        if red <= 0.0 || red >= 1.0 || blue <= 0.0 || blue >= 1.0 || green <= 1e-6 {
            return None;
        }
        let black_white = match directory.has(Tag::ReferenceBlackWhite) {
            true => directory.ratios(file, Tag::ReferenceBlackWhite)?,
            false => [0.0, 255.0, 128.0, 255.0, 128.0, 255.0],
        };
        let [luma_black, luma_white, blue_black, blue_white, red_black, red_white] = black_white;
        if luma_white <= luma_black || blue_white <= blue_black || red_white <= red_black {
            return None;
        }
        let luma_scale = 255.0 / (luma_white - luma_black);
        let blue_scale = 127.0 / (blue_white - blue_black);
        let red_scale = 127.0 / (red_white - red_black);
        let red_part = 2.0 - 2.0 * red;
        let blue_part = 2.0 - 2.0 * blue;
        let luma_green = (1.0 - red - blue) / green;
        let red_green = -red * red_part / green;
        let blue_green = -blue * blue_part / green;
        let mut tables = Box::new(Self {
            sub_x,
            sub_y,
            luma: [0.0; 256],
            luma_green: [0.0; 256],
            red: [0.0; 256],
            blue: [0.0; 256],
            red_green: [0.0; 256],
            blue_green: [0.0; 256],
            painted: AtomicUsize::new(0),
            tables: OnceLock::new(),
        });
        for index in 0..256 {
            let luma = (index as f64 - luma_black) * luma_scale;
            let red = (index as f64 - red_black) * red_scale;
            let blue = (index as f64 - blue_black) * blue_scale;
            tables.luma[index] = luma as f32;
            tables.luma_green[index] = (luma * luma_green) as f32;
            tables.red[index] = (red * red_part) as f32;
            tables.blue[index] = (blue * blue_part) as f32;
            tables.red_green[index] = (red * red_green) as f32;
            tables.blue_green[index] = (blue * blue_green) as f32;
        }
        Some(tables)
    }

    pub fn block_bytes(&self) -> usize {
        self.sub_x * self.sub_y + 2
    }

    pub fn row_bytes(&self, width: usize, plane: usize, is_planar: bool) -> usize {
        match (is_planar, plane) {
            (true, 0) => width,
            (true, _) => width.div_ceil(self.sub_x),
            (false, _) => width.div_ceil(self.sub_x) * self.block_bytes(),
        }
    }

    pub fn cell_bytes(&self, width: usize, rows: usize, plane: usize, is_planar: bool) -> usize {
        let rows = if is_planar && plane == 0 { rows } else { rows.div_ceil(self.sub_y) };
        self.row_bytes(width, plane, is_planar) * rows
    }

    pub fn total_cell_bytes(&self, width: usize, rows: usize, is_planar: bool) -> usize {
        let planes = if is_planar { 3 } else { 1 };
        (0..planes).map(|plane| self.cell_bytes(width, rows, plane, is_planar)).sum()
    }

    pub fn paint(&self, luma: &[u8], blues: &[u8], reds: &[u8], output: &mut [u8]) {
        match self.sub_x {
            1 => self.paint_blocks::<1>(luma, blues, reds, output),
            2 => self.paint_blocks::<2>(luma, blues, reds, output),
            _ => self.paint_blocks::<4>(luma, blues, reds, output),
        }
    }

    fn channel_tables(&self, count: usize) -> Option<&ChannelTables> {
        if let Some(tables) = self.tables.get() {
            return Some(tables);
        }
        if self.painted.fetch_add(count, Ordering::Relaxed).saturating_add(count) > TABLE_THRESHOLD {
            return Some(self.tables.get_or_init(|| {
                let mut tables = Box::new(ChannelTables { red: [[0; 256]; 256], blue: [[0; 256]; 256] });
                fill_channel_table(&mut tables.red, &self.luma, &self.red);
                fill_channel_table(&mut tables.blue, &self.luma, &self.blue);
                tables
            }));
        }
        None
    }

    fn paint_blocks<const SUB_X: usize>(&self, luma: &[u8], blues: &[u8], reds: &[u8], output: &mut [u8]) {
        let pixels = output.as_chunks_mut::<3>().0;
        let limit = luma.len().min(pixels.len()).min(blues.len().min(reds.len()).saturating_mul(SUB_X));
        let luma = &luma[..limit];
        let pixels = &mut pixels[..limit];
        let (luma_chunks, luma_tail) = luma.as_chunks::<SUB_X>();
        let (pixel_chunks, pixel_tail) = pixels.as_chunks_mut::<SUB_X>();
        if let Some(tables) = self.channel_tables(limit) {
            for ((luma_block, pixel_block), (&blue, &red)) in
                luma_chunks.iter().zip(&mut *pixel_chunks).zip(blues.iter().zip(reds))
            {
                let (blue, red) = (usize::from(blue), usize::from(red));
                let red_row = &tables.red[red];
                let blue_row = &tables.blue[blue];
                let red_green = self.red_green[red];
                let blue_green = self.blue_green[blue];
                for (&y, pixel) in luma_block.iter().zip(pixel_block) {
                    let y = usize::from(y);
                    *pixel = [
                        red_row[y],
                        rounded((self.luma_green[y] + red_green) + blue_green),
                        blue_row[y],
                    ];
                }
            }
            if !luma_tail.is_empty() {
                let done = luma_chunks.len();
                let (blue, red) = (usize::from(blues[done]), usize::from(reds[done]));
                let red_row = &tables.red[red];
                let blue_row = &tables.blue[blue];
                let red_green = self.red_green[red];
                let blue_green = self.blue_green[blue];
                for (&y, pixel) in luma_tail.iter().zip(pixel_tail) {
                    let y = usize::from(y);
                    *pixel = [
                        red_row[y],
                        rounded((self.luma_green[y] + red_green) + blue_green),
                        blue_row[y],
                    ];
                }
            }
        } else {
            for ((luma_block, pixel_block), (&blue, &red)) in
                luma_chunks.iter().zip(&mut *pixel_chunks).zip(blues.iter().zip(reds))
            {
                let (blue, red) = (usize::from(blue), usize::from(red));
                let red_value = self.red[red];
                let blue_value = self.blue[blue];
                let red_green = self.red_green[red];
                let blue_green = self.blue_green[blue];
                for (&y, pixel) in luma_block.iter().zip(pixel_block) {
                    let y = usize::from(y);
                    let luma_value = self.luma[y];
                    *pixel = [
                        rounded(luma_value + red_value),
                        rounded((self.luma_green[y] + red_green) + blue_green),
                        rounded(luma_value + blue_value),
                    ];
                }
            }
            if !luma_tail.is_empty() {
                let done = luma_chunks.len();
                let (blue, red) = (usize::from(blues[done]), usize::from(reds[done]));
                let red_value = self.red[red];
                let blue_value = self.blue[blue];
                let red_green = self.red_green[red];
                let blue_green = self.blue_green[blue];
                for (&y, pixel) in luma_tail.iter().zip(pixel_tail) {
                    let y = usize::from(y);
                    let luma_value = self.luma[y];
                    *pixel = [
                        rounded(luma_value + red_value),
                        rounded((self.luma_green[y] + red_green) + blue_green),
                        rounded(luma_value + blue_value),
                    ];
                }
            }
        }
    }
}

fn fill_channel_table(table: &mut [[u8; 256]; 256], luma: &[f32; 256], chroma: &[f32; 256]) {
    for (row, &offset) in table.iter_mut().zip(chroma) {
        for (slot, &value) in row.iter_mut().zip(luma) {
            *slot = rounded(value + offset);
        }
    }
}

#[inline(always)]
fn rounded(level: f32) -> u8 {
    (f64::from(level) + 0.5) as u8
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reference_paint(
        luma_t: &[f32; 256],
        luma_green_t: &[f32; 256],
        red_t: &[f32; 256],
        blue_t: &[f32; 256],
        red_green_t: &[f32; 256],
        blue_green_t: &[f32; 256],
        sub_x: usize,
        luma: &[u8],
        blues: &[u8],
        reds: &[u8],
        output: &mut [u8],
    ) {
        let blocks = luma.chunks(sub_x).zip(output.as_chunks_mut::<3>().0.chunks_mut(sub_x));
        for ((luma, pixels), (blue, red)) in blocks.zip(blues.iter().zip(reds)) {
            let (blue, red) = (usize::from(*blue), usize::from(*red));
            for (luma, pixel) in luma.iter().zip(pixels) {
                let luma = usize::from(*luma);
                *pixel = [
                    rounded(luma_t[luma] + red_t[red]),
                    rounded(luma_green_t[luma] + red_green_t[red] + blue_green_t[blue]),
                    rounded(luma_t[luma] + blue_t[blue]),
                ];
            }
        }
    }

    #[test]
    fn ycbcr_paint_matches_reference_across_subsampling_and_tails() {
        let configs = [
            ([0.299, 0.587, 0.114], [0.0, 255.0, 128.0, 255.0, 128.0, 255.0]),
            ([0.2126, 0.7152, 0.0722], [16.0, 235.0, 128.0, 240.0, 128.0, 240.0]),
            ([0.2627, 0.6780, 0.0593], [0.0, 255.0, 128.0, 255.0, 128.0, 255.0]),
        ];
        let mut seed = 0xfeed_face_cafe_babeu64;
        let mut next = || {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            (seed >> 56) as u8
        };
        for ([red, green, blue], [lb, lw, bb, bw, rb, rw]) in configs {
            let ls = 255.0 / (lw - lb);
            let bs = 127.0 / (bw - bb);
            let rs = 127.0 / (rw - rb);
            let rp = 2.0 - 2.0 * red;
            let bp = 2.0 - 2.0 * blue;
            let lg = (1.0 - red - blue) / green;
            let rg = -red * rp / green;
            let bg = -blue * bp / green;
            let (mut lt, mut lgt, mut rt, mut bt, mut rgt, mut bgt) =
                ([0.0; 256], [0.0; 256], [0.0; 256], [0.0; 256], [0.0; 256], [0.0; 256]);
            for i in 0..256 {
                let l = (i as f64 - lb) * ls;
                let r = (i as f64 - rb) * rs;
                let b = (i as f64 - bb) * bs;
                lt[i] = l as f32;
                lgt[i] = (l * lg) as f32;
                rt[i] = (r * rp) as f32;
                bt[i] = (b * bp) as f32;
                rgt[i] = (r * rg) as f32;
                bgt[i] = (b * bg) as f32;
            }
            for sub_x in [1usize, 2, 4] {
                let tables = Box::new(Ycbcr {
                    sub_x,
                    sub_y: 1,
                    luma: lt,
                    luma_green: lgt,
                    red: rt,
                    blue: bt,
                    red_green: rgt,
                    blue_green: bgt,
                    painted: AtomicUsize::new(0),
                    tables: OnceLock::new(),
                });
                for use_tables in [false, true] {
                    if use_tables {
                        tables.painted.store(TABLE_THRESHOLD, Ordering::Relaxed);
                    }
                    for len in [0usize, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 63, 64, 65, 257] {
                        let luma: Vec<u8> = (0..len).map(|_| next()).collect();
                        let chroma_len = len.div_ceil(sub_x);
                        let blues: Vec<u8> = (0..chroma_len).map(|_| next()).collect();
                        let reds: Vec<u8> = (0..chroma_len).map(|_| next()).collect();
                        let mut actual = vec![0xaa; len * 3 + 2];
                        let mut expected = actual.clone();
                        tables.paint(&luma, &blues, &reds, &mut actual);
                        reference_paint(&lt, &lgt, &rt, &bt, &rgt, &bgt, sub_x, &luma, &blues, &reds, &mut expected);
                        assert_eq!(actual, expected, "tables={use_tables} sub_x={sub_x} len={len}");
                    }
                    for (luma_len, pixel_len, blue_len, red_len) in [
                        (10, 6, 3, 3),
                        (6, 10, 3, 3),
                        (11, 5, 4, 2),
                        (17, 13, 3, 5),
                        (9, 7, 0, 3),
                    ] {
                        let luma: Vec<u8> = (0..luma_len).map(|_| next()).collect();
                        let blues: Vec<u8> = (0..blue_len).map(|_| next()).collect();
                        let reds: Vec<u8> = (0..red_len).map(|_| next()).collect();
                        let mut actual = vec![0xbb; pixel_len * 3 + 1];
                        let mut expected = actual.clone();
                        tables.paint(&luma, &blues, &reds, &mut actual);
                        reference_paint(&lt, &lgt, &rt, &bt, &rgt, &bgt, sub_x, &luma, &blues, &reds, &mut expected);
                        assert_eq!(
                            actual, expected,
                            "mismatch tables={use_tables} sub_x={sub_x} l={luma_len} p={pixel_len} b={blue_len} r={red_len}"
                        );
                    }
                    assert_eq!(tables.tables.get().is_some(), use_tables);
                }
            }
        }
    }
}
