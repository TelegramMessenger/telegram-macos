use crate::scan::Scan;
use crate::stream::{Writer, frame, header, ordered, quantization, segment};
use crate::transform::{Block, Quantizer, Samples, Tile};
use std::array;
use std::ops::Range;
use std::sync::mpsc::sync_channel;
use std::thread;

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
    let parallel = w * h >= 1024 * 1024
        && (512..=8192).contains(&w)
        && thread::available_parallelism().is_ok_and(|n| n.get() >= 3);
    scans.process(w, layout, &quant, parallel, |strip| {
        for y in (0..h).step_by(16) {
            let end = (y + 16).min(h);
            let bytes = rows(y..end)?;
            let bytes = bytes.as_ref();
            if bytes.len() != (end - y) * w * 4 {
                return None;
            }
            strip(bytes.as_chunks::<4>().0)?;
        }
        Some(())
    })?;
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

type StripConsumer<'a> = dyn FnMut(&[[u8; 4]]) -> Option<()> + 'a;

struct Scans {
    luma: [Scan; 4],
    chroma: [[Scan; 2]; 2],
    averages: Averages,
}

struct Averages {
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
            averages: Averages {
                dc: Scan::new(),
                previous: [0; 3],
                refinement: Writer::default(),
                dc_bits: Vec::new(),
                bottom: Vec::with_capacity(width.div_ceil(8)),
            },
        }
    }

    fn add_luma(scans: &mut [Scan; 4], block: &Block) {
        scans[0].first(block, 1, 5, 2);
        scans[1].first(block, 6, 63, 2);
        scans[2].refine(block, 1);
        scans[3].refine(block, 0);
    }

    fn process(
        &mut self,
        width: usize,
        layout: Layout,
        quant: &[Quantizer; 2],
        parallel: bool,
        mut read: impl FnMut(&mut StripConsumer<'_>) -> Option<()>,
    ) -> Option<()> {
        if parallel && let Ok(result) = self.parallel(width, layout, quant, &mut read) {
            return result;
        }
        read(&mut |pixels| {
            match layout {
                Layout::Bgrx => self.strip::<false>(pixels, width, quant),
                Layout::PremultipliedRgba => self.strip::<true>(pixels, width, quant),
            }
            Some(())
        })
    }

    fn strip<const RGBA: bool>(&mut self, rows: &[[u8; 4]], width: usize, quant: &[Quantizer; 2]) {
        self.averages.bottom.clear();
        for left in (0..width).step_by(16) {
            let tile = Tile::read::<RGBA>(rows, width, left);
            let chroma = Self::color(&mut self.chroma, &tile, &quant[1]);
            self.averages.tile(&tile.luma, chroma, left + 8 < width, rows.len() > width * 8, &quant[0], |block| {
                Self::add_luma(&mut self.luma, block)
            });
        }
        for block in &self.averages.bottom {
            Self::add_luma(&mut self.luma, block)
        }
    }

    #[inline(always)]
    fn color(scans: &mut [[Scan; 2]; 2], tile: &Tile, quant: &Quantizer) -> [i32; 2] {
        array::from_fn(|plane| {
            let block = quant.convert(&tile.chroma[plane]);
            scans[plane][0].first(&block, 1, 63, 1);
            scans[plane][1].refine(&block, 0);
            block.dc
        })
    }

    fn parallel(
        &mut self,
        w: usize,
        layout: Layout,
        quant: &[Quantizer; 2],
        read: &mut impl FnMut(&mut StripConsumer<'_>) -> Option<()>,
    ) -> std::io::Result<Option<()>> {
        const BUFFERS: usize = 3;
        struct Strip {
            tiles: Vec<([Samples; 4], [i32; 2])>,
            bottom: bool,
        }
        thread::scope(|scope| {
            let (send, strips) = sync_channel::<Strip>(BUFFERS - 1);
            let (recycle, spare) = sync_channel(BUFFERS);
            let (to_scan, ready) = sync_channel::<Vec<Block>>(BUFFERS - 1);
            let (reuse, free) = sync_channel(BUFFERS);
            let mut spare =
                (0..BUFFERS).map(|_| Strip { tiles: Vec::with_capacity(w.div_ceil(16)), bottom: false }).chain(spare);
            let mut free = (0..BUFFERS).map(move |_| Vec::with_capacity(2 * w.div_ceil(8))).chain(free);
            let luma = &mut self.luma;
            let scan = thread::Builder::new().spawn_scoped(scope, move || {
                for blocks in ready {
                    for block in &blocks {
                        Self::add_luma(luma, block);
                    }
                    let _ = reuse.send(blocks);
                }
            })?;
            let averages = &mut self.averages;
            let transform = thread::Builder::new().spawn_scoped(scope, move || {
                for strip in strips {
                    let mut blocks = free.next()?;
                    blocks.clear();
                    averages.bottom.clear();
                    for (col, (samples, chroma)) in strip.tiles.iter().enumerate() {
                        averages.tile(samples, *chroma, col * 16 + 8 < w, strip.bottom, &quant[0], |block| {
                            blocks.push(*block)
                        });
                    }
                    blocks.extend_from_slice(&averages.bottom);
                    let _ = recycle.send(strip);
                    to_scan.send(blocks).ok()?;
                }
                Some(())
            })?;
            let result = read(&mut |pixels| {
                let mut strip = spare.next()?;
                strip.tiles.clear();
                strip.bottom = pixels.len() > w * 8;
                for left in (0..w).step_by(16) {
                    let tile = match layout {
                        Layout::Bgrx => Tile::read::<false>(pixels, w, left),
                        Layout::PremultipliedRgba => Tile::read::<true>(pixels, w, left),
                    };
                    let chroma = Self::color(&mut self.chroma, &tile, &quant[1]);
                    strip.tiles.push((tile.luma, chroma));
                }
                send.send(strip).ok()
            });
            drop(send);
            let transformed = transform.join().ok().flatten();
            let scanned = scan.join().ok();
            Ok(result.and(transformed).and(scanned))
        })
    }
}

impl Averages {
    #[inline(always)]
    fn tile(
        &mut self,
        luma: &[Samples; 4],
        chroma: [i32; 2],
        right: bool,
        bottom: bool,
        quant: &Quantizer,
        mut top: impl FnMut(&Block),
    ) {
        let mut dc = [0, 0, 0, 0, chroma[0], chroma[1]];
        for (i, samples) in luma.iter().enumerate() {
            if i >= 2 && !bottom {
                dc[i] = dc[1];
            } else if i % 2 == 1 && !right {
                dc[i] = dc[i - 1];
            } else {
                let block = quant.convert(samples);
                dc[i] = block.dc;
                if i < 2 { top(&block) } else { self.bottom.push(block) }
            }
        }
        self.append(dc);
    }

    fn append(&mut self, dc: [i32; 6]) {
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
}

impl Scans {
    fn write(mut self, file: &mut Vec<u8>) {
        let [low, high, second, third] = self.luma;
        let [[blue, blue_refine], [red, red_refine]] = self.chroma;
        self.averages.dc.write(file, &[3, 1, 0, 2, 0x10, 3, 0x10, 0, 0, 1], 0);
        low.write(file, &[1, 1, 0, 1, 5, 2], 0x10);
        red.write(file, &[1, 3, 1, 1, 63, 1], 0x11);
        blue.write(file, &[1, 2, 1, 1, 63, 1], 0x11);
        high.write(file, &[1, 1, 0, 6, 63, 2], 0x10);
        second.write(file, &[1, 1, 0, 1, 63, 0x21], 0x10);
        self.averages.refinement.finish(&mut self.averages.dc_bits);
        segment(file, 0xda, &[3, 1, 0, 2, 0, 3, 0, 0, 0, 0x10]);
        file.extend_from_slice(&self.averages.dc_bits);
        red_refine.write(file, &[1, 3, 1, 1, 63, 0x10], 0x11);
        blue_refine.write(file, &[1, 2, 1, 1, 63, 0x10], 0x11);
        third.write(file, &[1, 1, 0, 1, 63, 0x10], 0x10);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parallel_scans_match_serial_including_partial_tiles() {
        let quant = quantization(90).map(Quantizer::new);
        for (w, h) in [(65, 97), (73, 106), (96, 112)] {
            let pixels: Vec<_> =
                (0..w * h).map(|i| [(i * 13) as u8, (i / 7) as u8, (i % 113) as u8, (i / 23) as u8]).collect();
            for layout in [Layout::Bgrx, Layout::PremultipliedRgba] {
                let mut read = |strip: &mut StripConsumer<'_>| {
                    for rows in pixels.chunks(w * 16) {
                        strip(rows)?;
                    }
                    Some(())
                };
                let mut serial = Scans::new(w);
                let mut pipelined = Scans::new(w);
                serial.process(w, layout, &quant, false, &mut read).unwrap();
                pipelined.parallel(w, layout, &quant, &mut read).unwrap().unwrap();
                let mut expected = Vec::new();
                let mut actual = Vec::new();
                serial.write(&mut expected);
                pipelined.write(&mut actual);
                assert_eq!(expected, actual);
            }
        }
    }

    #[test]
    fn stop_on_first_missing_or_short_strip() {
        let caller = thread::current().id();
        let pixels = [80u8; 1024 * 16 * 4];
        for missing in [false, true] {
            let mut next = 0;
            let result = encode_rows(1024, 1024, 0.9, Layout::Bgrx, |lines| {
                assert_eq!(thread::current().id(), caller);
                assert_eq!(lines, next..next + 16);
                next += 16;
                if next == 96 {
                    return (!missing).then_some(&pixels[..pixels.len() - 1]);
                }
                Some(&pixels[..])
            });
            assert!(result.is_none());
            assert_eq!(next, 96);
        }
    }
}
