use crate::parts::share;
use crate::scan::Scan;
use crate::stream::{Writer, frame, header, ordered, quantization, segment};
use crate::transform::{Block, Quantizer, Tile};
use std::array;
use std::ops::Range;

const BATCH_PIXELS: usize = 1 << 19;
const THREAD_PIXELS: usize = 1 << 18;
const MOST_THREADS: usize = 4;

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
    rows: impl FnMut(Range<usize>) -> Option<B>,
) -> Option<Vec<u8>> {
    encode_rows_on(width, height, quality, layout, 0, rows)
}

pub fn encode_rows_on<B: AsRef<[u8]>>(
    width: i64,
    height: i64,
    quality: f32,
    layout: Layout,
    threads: usize,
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
    let threads = match threads {
        0 => (w * h / THREAD_PIXELS).min(MOST_THREADS).min(std::thread::available_parallelism().map_or(1, usize::from)),
        count => count,
    };
    let read = |scans: &mut Scans, bytes: &[u8]| {
        let pixels = bytes.as_chunks::<4>().0;
        match layout {
            Layout::Bgrx => scans.strip::<false>(pixels, w, &quant),
            Layout::PremultipliedRgba => scans.strip::<true>(pixels, w, &quant),
        }
    };
    let most = if threads > 1 { (BATCH_PIXELS / (w * 16)).clamp(threads, threads * 8) } else { 1 };
    let mut parts: Vec<_> = (0..if threads > 1 { most } else { 0 }).map(|_| Scans::new(w)).collect();
    for top in (0..h).step_by(16 * most) {
        let mut strips = Vec::with_capacity(most);
        for y in (top..h).step_by(16).take(most) {
            let end = (y + 16).min(h);
            let bytes = rows(y..end)?;
            if bytes.as_ref().len() != (end - y) * w * 4 {
                return None;
            }
            strips.push(bytes);
        }
        let strips: Vec<&[u8]> = strips.iter().map(AsRef::as_ref).collect();
        if parts.is_empty() {
            strips.iter().for_each(|bytes| read(&mut scans, bytes));
            continue;
        }
        share(threads, parts.iter_mut().zip(&strips), |(part, bytes)| {
            part.start_part();
            read(part, bytes);
        });
        for (part, bytes) in parts.iter().zip(&strips) {
            if !scans.join(part) {
                read(&mut scans, bytes);
            }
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
    scans.write(threads, &mut file);
    file.extend_from_slice(&[255, 217]);
    Some(file)
}

struct Scans {
    luma: [Scan; 4],
    chroma: [[Scan; 2]; 2],
    averages: Vec<[i16; 6]>,
    bottom: Vec<Block>,
}

enum Part<'a> {
    Levels(Box<Scan>, [u8; 6], u8, &'a mut Vec<u8>),
    Averages(Vec<[i16; 6]>, &'a mut Vec<u8>, &'a mut Vec<u8>),
}

impl Scans {
    fn new(width: usize) -> Self {
        Self {
            luma: array::from_fn(|_| Scan::new()),
            chroma: array::from_fn(|_| array::from_fn(|_| Scan::new())),
            averages: Vec::new(),
            bottom: Vec::with_capacity(width.div_ceil(8)),
        }
    }

    fn scans(&mut self) -> impl Iterator<Item = &mut Scan> {
        self.luma.iter_mut().chain(self.chroma.as_flattened_mut())
    }

    fn start_part(&mut self) {
        self.scans().for_each(Scan::start_part);
        self.averages.clear();
    }

    fn join(&mut self, part: &Self) -> bool {
        let parts = part.luma.iter().chain(part.chroma.as_flattened());
        let can_join = self.scans().zip(parts.clone()).all(|(scan, part)| scan.can_join(part));
        if can_join {
            self.scans().zip(parts).for_each(|(scan, part)| scan.join(part));
            self.averages.extend_from_slice(&part.averages);
        }
        can_join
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
            self.averages.push(dc.map(|value| value as i16));
        }
        for block in &self.bottom {
            Self::add_luma(&mut self.luma, block)
        }
    }

    fn write(self, threads: usize, file: &mut Vec<u8>) {
        let [low, high, second, third] = self.luma.map(Box::new);
        let [[blue, blue_refine], [red, red_refine]] = self.chroma.map(|scans| scans.map(Box::new));
        let mut written = [const { Vec::new() }; 10];
        let [a, b, c, d, e, f, g, h, i, j] = &mut written;
        let parts = [
            Part::Levels(third, [1, 1, 0, 1, 63, 0x10], 0x10, j),
            Part::Levels(second, [1, 1, 0, 1, 63, 0x21], 0x10, f),
            Part::Averages(self.averages, a, g),
            Part::Levels(low, [1, 1, 0, 1, 5, 2], 0x10, b),
            Part::Levels(high, [1, 1, 0, 6, 63, 2], 0x10, e),
            Part::Levels(blue_refine, [1, 2, 1, 1, 63, 0x10], 0x11, i),
            Part::Levels(red_refine, [1, 3, 1, 1, 63, 0x10], 0x11, h),
            Part::Levels(blue, [1, 2, 1, 1, 63, 1], 0x11, d),
            Part::Levels(red, [1, 3, 1, 1, 63, 1], 0x11, c),
        ];
        share(threads, parts.into_iter(), |part| match part {
            Part::Levels(scan, header, id, file) => scan.write(file, &header, id),
            Part::Averages(values, first, second) => write_averages(&values, first, second),
        });
        written.iter().for_each(|part| file.extend_from_slice(part));
    }
}

fn write_averages(values: &[[i16; 6]], first: &mut Vec<u8>, second: &mut Vec<u8>) {
    let (mut dc, mut previous) = (Scan::new(), [0i32; 3]);
    let (mut refinement, mut bits) = (Writer::default(), Vec::new());
    for values in values {
        let mut low = 0;
        for (i, value) in values.iter().enumerate() {
            let component = i.saturating_sub(3);
            let level = i32::from(value >> 1);
            let delta = level - previous[component];
            previous[component] = level;
            let size = 32 - delta.unsigned_abs().leading_zeros();
            let bits = (delta + (delta >> 31)) as u32 & ((1 << size) - 1);
            dc.put(if component == 0 { size as u8 } else { 16 + size as u8 }, bits, size);
            low = (low << 1) | u32::from(*value as u16 & 1);
        }
        refinement.put(&mut bits, 0, low, 6);
    }
    dc.write(first, &[3, 1, 0, 2, 0x10, 3, 0x10, 0, 0, 1], 0);
    refinement.finish(&mut bits);
    segment(second, 0xda, &[3, 1, 0, 2, 0, 3, 0, 0, 0, 0x10]);
    second.extend_from_slice(&bits);
}
