use crate::scan::Scan;
use crate::stream::{Writer, frame, header, ordered, quantization, segment};
use crate::transform::{Block, Quantizer, Tile};
use std::array;
use std::ops::Range;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Layout {
    Bgrx,
    PremultipliedRgba,
}

pub fn fits(width: i64, height: i64) -> bool {
    (1..=65500).contains(&width)
        && (1..=65500).contains(&height)
        && (width * 4 + 15) / 16 * 16 <= i64::from(i32::MAX) / height
}

pub fn encode(width: i64, height: i64, pixels: &[u8], quality: f32, layout: Layout) -> Option<Vec<u8>> {
    if !fits(width, height) || pixels.len() != (width * height * 4) as usize {
        return None;
    }
    let stride = width as usize * 4;
    encode_rows(width, height, quality, layout, |lines| pixels.get(lines.start * stride..lines.end * stride))
}

pub fn encode_rows<B: AsRef<[u8]>>(
    width: i64,
    height: i64,
    quality: f32,
    layout: Layout,
    mut rows: impl FnMut(Range<usize>) -> Option<B>,
) -> Option<Vec<u8>> {
    if !fits(width, height) || !quality.is_finite() {
        return None;
    }
    let percent = (quality * 100.).clamp(1., 100.) as u32;
    let tables = quantization(percent);
    let quant = tables.map(Quantizer::new);
    let (w, h) = (width as usize, height as usize);
    let mut scans = Scans::new(w);
    for y in (0..h).step_by(16) {
        let end = (y + 16).min(h);
        let bytes = rows(y..end)?;
        let bytes = bytes.as_ref();
        if bytes.len() != (end - y) * w * 4 {
            return None;
        }
        let pixels = bytes.as_chunks::<4>().0;
        match layout {
            Layout::Bgrx => scans.strip::<false>(pixels, w, &quant),
            Layout::PremultipliedRgba => scans.strip::<true>(pixels, w, &quant),
        }
    }
    let mut file = header();
    for (id, table) in tables.iter().enumerate() {
        let mut data = [0; 65];
        data[0] = id as u8;
        data[1..].copy_from_slice(&ordered(table));
        segment(&mut file, 0xdb, &data);
    }
    frame(&mut file, w, h, true);
    scans.write(&mut file);
    file.extend_from_slice(&[255, 217]);
    Some(file)
}

struct Scans {
    luma: [Scan; 4],
    chroma: [[Scan; 2]; 2],
    dc: Scan,
    previous: [i32; 3],
    refinement: Writer,
    dc_bits: Vec<u8>,
    bottom: Vec<Block>,
}

impl Scans {
    fn new(width: usize) -> Self {
        Self {
            luma: array::from_fn(|_| Scan::new()),
            chroma: array::from_fn(|_| array::from_fn(|_| Scan::new())),
            dc: Scan::new(),
            previous: [0; 3],
            refinement: Writer::default(),
            dc_bits: Vec::new(),
            bottom: Vec::with_capacity(width.div_ceil(8)),
        }
    }

    fn add_luma(scans: &mut [Scan; 4], block: &Block) {
        scans[0].first(block, 1, 5, 2);
        scans[1].first(block, 6, 63, 2);
        scans[2].refine(block, 1);
        scans[3].refine(block, 0);
    }

    fn strip<const RGBA: bool>(&mut self, rows: &[[u8; 4]], width: usize, quant: &[Quantizer; 2]) {
        self.bottom.clear();
        for left in (0..width).step_by(16) {
            let tile = Tile::read::<RGBA>(rows, width, left);
            let mut dc = [0i32; 6];
            for (i, samples) in tile.luma.iter().enumerate() {
                if i >= 2 && rows.len() <= width * 8 {
                    dc[i] = dc[1];
                } else if i % 2 == 1 && left + 8 >= width {
                    dc[i] = dc[i - 1];
                } else {
                    let block = quant[0].convert(samples);
                    dc[i] = block.dc;
                    if i < 2 { Self::add_luma(&mut self.luma, &block) } else { self.bottom.push(block) }
                }
            }
            for (plane, samples) in tile.chroma.iter().enumerate() {
                let block = quant[1].convert(samples);
                dc[4 + plane] = block.dc;
                self.chroma[plane][0].first(&block, 1, 63, 1);
                self.chroma[plane][1].refine(&block, 0);
            }
            self.averages(dc);
        }
        for block in &self.bottom {
            Self::add_luma(&mut self.luma, block)
        }
    }

    fn averages(&mut self, dc: [i32; 6]) {
        let mut low = 0;
        for (i, value) in dc.into_iter().enumerate() {
            let component = i.saturating_sub(3);
            let level = value >> 1;
            let delta = level - self.previous[component];
            self.previous[component] = level;
            let size = 32 - delta.unsigned_abs().leading_zeros();
            let bits = (delta + (delta >> 31)) as u32 & ((1 << size) - 1);
            self.dc.put(if component == 0 { size as u8 } else { 16 + size as u8 }, bits, size);
            low = (low << 1) | (value as u32 & 1);
        }
        self.refinement.put(&mut self.dc_bits, 0, low, 6);
    }

    fn write(mut self, file: &mut Vec<u8>) {
        let [low, high, second, third] = self.luma;
        let [[blue, blue_refine], [red, red_refine]] = self.chroma;
        self.dc.write(file, &[3, 1, 0, 2, 0x10, 3, 0x10, 0, 0, 1], 0);
        low.write(file, &[1, 1, 0, 1, 5, 2], 0x10);
        red.write(file, &[1, 3, 1, 1, 63, 1], 0x11);
        blue.write(file, &[1, 2, 1, 1, 63, 1], 0x11);
        high.write(file, &[1, 1, 0, 6, 63, 2], 0x10);
        second.write(file, &[1, 1, 0, 1, 63, 0x21], 0x10);
        self.refinement.finish(&mut self.dc_bits);
        segment(file, 0xda, &[3, 1, 0, 2, 0, 3, 0, 0, 0, 0x10]);
        file.extend_from_slice(&self.dc_bits);
        red_refine.write(file, &[1, 3, 1, 1, 63, 0x10], 0x11);
        blue_refine.write(file, &[1, 2, 1, 1, 63, 0x10], 0x11);
        third.write(file, &[1, 1, 0, 1, 63, 0x10], 0x10);
    }
}
