use crate::{put, start_reply, video::Frame};
use flate2::read::GzDecoder;
use image::{AnimationDecoder, ImageDecoder, Limits, codecs::gif::GifDecoder};
use std::{
    cell::RefCell,
    io::{Cursor, Read},
    sync::{Arc, Weak},
};
use tlottie::{CPURenderer, Composition};

const MAX_JSON: u64 = 4 << 20;
const MAX_FRAMES: usize = 900;
const MAX_STORED: usize = 160 << 20;
const MAX_RENDERERS: usize = 32;
const SECOND: f64 = 1_000_000.;
const SHORTEST_GIF_DELAY: u64 = 11_000;
const DEFAULT_GIF_DELAY: u64 = 100_000;

struct CachedRenderer {
    token: Weak<()>,
    renderer: CPURenderer,
}

thread_local! {
    static RENDERERS: RefCell<Vec<CachedRenderer>> = const { RefCell::new(Vec::new()) };
}

pub fn fit(width: u32, height: u32, edge: u32) -> (u32, u32) {
    let longest = width.max(height).max(1);
    if longest <= edge {
        return (width.max(1), height.max(1));
    }
    let scaled = |side: u32| ((u64::from(side) * u64::from(edge) / u64::from(longest)) as u32).max(1);
    (scaled(width), scaled(height))
}

#[inline(always)]
pub(crate) fn premultiply_word(word: u32) -> u32 {
    let alpha = word >> 24;
    let rb = (word & 0x00ff_00ff) * alpha + 0x0080_0080;
    let rb = ((rb + ((rb >> 8) & 0x00ff_00ff)) >> 8) & 0x00ff_00ff;
    let g = ((word >> 8) & 0xff) * alpha + 128;
    let g = (g + (g >> 8)) & 0xff00;
    (word & 0xff00_0000) | rb | g
}

pub fn premultiply(pixels: &mut [u8]) {
    let chunks = pixels.as_chunks_mut::<4>().0;
    let (blocks, tail) = chunks.as_chunks_mut::<16>();
    for block in blocks {
        let mut all_opaque = 0xff00_0000u32;
        let mut any_alpha = 0u32;
        for pixel in block.iter() {
            let word = u32::from_le_bytes(*pixel);
            all_opaque &= word;
            any_alpha |= word;
        }
        if all_opaque == 0xff00_0000 {
            continue;
        }
        if (any_alpha & 0xff00_0000) == 0 {
            block.fill([0, 0, 0, 0]);
            continue;
        }
        for pixel in block.iter_mut() {
            *pixel = premultiply_word(u32::from_le_bytes(*pixel)).to_le_bytes();
        }
    }
    for pixel in tail {
        *pixel = premultiply_word(u32::from_le_bytes(*pixel)).to_le_bytes();
    }
}

pub struct Sticker {
    token: Arc<()>,
    composition: Arc<Composition>,
    pub size: (u32, u32),
    rate: f64,
    count: u32,
    step: u32,
}

impl Drop for Sticker {
    fn drop(&mut self) {
        let key = Arc::as_ptr(&self.token);
        let _ = RENDERERS.try_with(|cache| {
            cache.borrow_mut().retain(|entry| entry.token.as_ptr() != key && entry.token.strong_count() > 0);
        });
    }
}

impl Sticker {
    pub fn open(data: &[u8], edge: u32, fps: u32) -> Option<Self> {
        let hint = data
            .last_chunk::<4>()
            .map(|tail| u32::from_le_bytes(*tail) as usize)
            .unwrap_or(0)
            .min(data.len().saturating_mul(32))
            .min(MAX_JSON as usize);
        let mut json = Vec::with_capacity(hint);
        GzDecoder::new(data).take(MAX_JSON + 1).read_to_end(&mut json).ok()?;
        if json.len() as u64 > MAX_JSON {
            return None;
        }
        let limits = tlottie::Limits { max_input_bytes: MAX_JSON as usize, max_dimension: 1024, ..Default::default() };
        let composition = Composition::parse(&json, &limits).ok()?;
        let (rate, count) = (f64::from(composition.frame_rate), composition.frame_count());
        if !(1. ..=240.).contains(&rate) || count == 0 || count as usize > MAX_FRAMES * 4 {
            return None;
        }
        let longest = composition.width.max(composition.height).max(1);
        let scaled = |side: u32| ((u64::from(side) * u64::from(edge.min(1024)) / u64::from(longest)) as u32).max(1);
        let size = (scaled(composition.width), scaled(composition.height));
        let step = (rate / f64::from(fps.max(1))).ceil().max(1.) as u32;
        Some(Self { token: Arc::new(()), composition: Arc::new(composition), size, rate, count, step })
    }

    pub fn duration(&self) -> u64 {
        (f64::from(self.count) / self.rate * SECOND).round() as u64
    }

    fn start(&self, index: u32) -> u64 {
        (f64::from(index) / self.rate * SECOND).round() as u64
    }

    fn render_frame(&self, renderer: &mut CPURenderer, index: u32, frame: &mut [u8], scratch: &mut Vec<u32>) -> Option<()> {
        let mut draw = |pixels: &mut [u32]| renderer.render(index as f32, pixels, self.size.0, self.size.1, Default::default()).ok();
        if cfg!(target_endian = "little") && let Ok(pixels) = bytemuck::try_cast_slice_mut(frame) {
            return draw(pixels);
        }
        let pixels = frame.as_chunks_mut::<4>().0;
        scratch.resize(pixels.len(), 0);
        draw(scratch)?;
        for (pixel, word) in pixels.iter_mut().zip(scratch) {
            *pixel = word.to_le_bytes();
        }
        Some(())
    }

    pub fn write_frames(&self, from: u64, count: usize) -> Option<Vec<u8>> {
        let mut index = (from as f64 / SECOND * self.rate).floor() as u32 / self.step * self.step;
        while index < self.count && self.start(index) < from {
            index += self.step;
        }
        let available = if index < self.count { ((self.count - 1 - index) / self.step + 1) as usize } else { 0 };
        let found = count.min(available);
        let ended = found == available;
        let frame_bytes = self.size.0 as usize * self.size.1 as usize * 4;
        let mut out = start_reply(16 + found * (frame_bytes + 8));
        put(&mut out, ended.into());
        put(&mut out, found as u64);
        for offset in 0..found {
            put(&mut out, self.start(index + offset as u32 * self.step));
        }
        if found == 0 {
            return Some(out);
        }
        let key = Arc::as_ptr(&self.token);
        let mut renderer = RENDERERS
            .with(|cache| {
                let mut cache = cache.borrow_mut();
                cache.retain(|entry| entry.token.strong_count() > 0);
                cache.iter().position(|entry| entry.token.as_ptr() == key).map(|pos| cache.remove(pos).renderer)
            })
            .unwrap_or_else(|| CPURenderer::from_shared(Arc::clone(&self.composition)));
        let mut scratch = Vec::new();
        for offset in 0..found {
            let start = out.len();
            out.resize(start + frame_bytes, 0);
            self.render_frame(&mut renderer, index + offset as u32 * self.step, &mut out[start..], &mut scratch)?;
        }
        RENDERERS.with(|cache| {
            let mut cache = cache.borrow_mut();
            cache.retain(|entry| entry.token.strong_count() > 0);
            while cache.len() >= MAX_RENDERERS {
                cache.remove(0);
            }
            cache.push(CachedRenderer { token: Arc::downgrade(&self.token), renderer });
        });
        Some(out)
    }
}

pub struct Gif {
    pub size: (u32, u32),
    pub duration: u64,
    frames: Vec<Frame>,
}

impl Gif {
    pub fn open(data: &[u8], edge: u32) -> Option<Self> {
        let mut decoder = GifDecoder::new(Cursor::new(data)).ok()?;
        let mut limits = Limits::default();
        limits.max_image_width = Some(4096);
        limits.max_image_height = Some(4096);
        limits.max_alloc = Some(128 << 20);
        decoder.set_limits(limits).ok()?;
        let (width, height) = decoder.dimensions();
        if width == 0 || height == 0 {
            return None;
        }
        let size = fit(width, height, edge);
        let frame_bytes = size.0 as usize * size.1 as usize * 4;
        let same_size = (width, height) == size;
        let x_indices: Vec<usize> = if same_size {
            Vec::new()
        } else {
            (0..size.0).map(|x| (u64::from(x) * u64::from(width) / u64::from(size.0)) as usize).collect()
        };
        let y_rows: Vec<usize> = if same_size {
            Vec::new()
        } else {
            (0..size.1).map(|y| (u64::from(y) * u64::from(height) / u64::from(size.1)) as usize).collect()
        };
        let (mut frames, mut duration, mut stored) = (Vec::new(), 0, 0);
        let mut iter = decoder.into_frames();
        while frames.len() < MAX_FRAMES && stored + frame_bytes <= MAX_STORED {
            let Some(Ok(frame)) = iter.next() else { break };
            let (delay, unit) = frame.delay().numer_denom_ms();
            let pixels = if same_size {
                let mut pixels = frame.into_buffer().into_raw();
                premultiply(&mut pixels);
                pixels
            } else {
                scale_and_premultiply(frame.buffer(), width as usize, &x_indices, &y_rows)
            };
            stored += pixels.len();
            frames.push(Frame { start: duration, pixels });
            let delay = u64::from(delay) * 1000 / u64::from(unit.max(1));
            duration += if delay < SHORTEST_GIF_DELAY { DEFAULT_GIF_DELAY } else { delay };
        }
        (!frames.is_empty()).then_some(Self { size, duration, frames })
    }

    pub fn frames(&self, from: u64, count: usize) -> (&[Frame], bool) {
        let first = self.frames.partition_point(|frame| frame.start < from);
        let last = (first + count).min(self.frames.len());
        (&self.frames[first..last], last == self.frames.len())
    }
}

fn scale_and_premultiply(source: &[u8], src_width: usize, x_indices: &[usize], y_rows: &[usize]) -> Vec<u8> {
    let dst_width = x_indices.len();
    if dst_width == 0 || y_rows.is_empty() {
        return Vec::new();
    }
    let src_pixels = source.as_chunks::<4>().0;
    let mut out = vec![0u8; dst_width * y_rows.len() * 4];
    let dst_pixels = out.as_chunks_mut::<4>().0;
    let (x_blocks, x_tail) = x_indices.as_chunks::<16>();
    for (&src_y, dst_row) in y_rows.iter().zip(dst_pixels.chunks_exact_mut(dst_width)) {
        let src_row = &src_pixels[src_y * src_width..src_y * src_width + src_width];
        let (dst_blocks, dst_tail) = dst_row.as_chunks_mut::<16>();
        for (dst_block, x_block) in dst_blocks.iter_mut().zip(x_blocks) {
            let mut words = [0u32; 16];
            let mut all_opaque = 0xff00_0000u32;
            let mut any_alpha = 0u32;
            for (word, &src_x) in words.iter_mut().zip(x_block) {
                let value = u32::from_le_bytes(src_row[src_x]);
                *word = value;
                all_opaque &= value;
                any_alpha |= value;
            }
            if all_opaque == 0xff00_0000 {
                for (dst, word) in dst_block.iter_mut().zip(words) {
                    *dst = word.to_le_bytes();
                }
            } else if (any_alpha & 0xff00_0000) == 0 {
                continue;
            } else {
                for (dst, word) in dst_block.iter_mut().zip(words) {
                    *dst = premultiply_word(word).to_le_bytes();
                }
            }
        }
        for (dst, &src_x) in dst_tail.iter_mut().zip(x_tail) {
            *dst = premultiply_word(u32::from_le_bytes(src_row[src_x])).to_le_bytes();
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sticker_frame_matches_little_endian_words_at_every_alignment() {
        let data = include_bytes!("../../../../Resources/tgs/duck_empty.tgs");
        let sticker = Sticker::open(data, 47, 30).unwrap();
        let (width, height) = sticker.size;
        let index = sticker.count / 2;
        let mut words = vec![0; (width * height) as usize];
        CPURenderer::from_shared(Arc::clone(&sticker.composition))
            .render(index as f32, &mut words, width, height, Default::default()).unwrap();
        let expected: Vec<u8> = words.iter().flat_map(|word| word.to_le_bytes()).collect();
        let mut renderer = CPURenderer::from_shared(Arc::clone(&sticker.composition));
        let mut scratch = Vec::new();
        let mut storage = vec![0u32; words.len() + 3];
        let bytes: &mut [u8] = bytemuck::cast_slice_mut(&mut storage);
        for start in 4..8 {
            bytes.fill(0xa5);
            let end = start + expected.len();
            sticker.render_frame(&mut renderer, index, &mut bytes[start..end], &mut scratch).unwrap();
            if start == 4 && cfg!(target_endian = "little") {
                assert_eq!(scratch.capacity(), 0);
            }
            assert!(bytes[..start].iter().all(|&b| b == 0xa5));
            assert_eq!(&bytes[start..end], expected);
            assert!(bytes[end..].iter().all(|&b| b == 0xa5));
        }
    }

    #[test]
    fn premultiply_matches_reference_for_all_pairs() {
        let mut pixels = Vec::with_capacity(65_536 * 4);
        let mut expected = Vec::with_capacity(65_536 * 4);
        for alpha in 0u16..=255 {
            for channel in 0u16..=255 {
                let c = channel as u8;
                let a = alpha as u8;
                let r = c;
                let g = c.wrapping_mul(3).wrapping_add(17);
                let b = c ^ 0xa5;
                pixels.extend_from_slice(&[r, g, b, a]);
                expected.extend_from_slice(&[
                    ((u16::from(r) * alpha + 127) / 255) as u8,
                    ((u16::from(g) * alpha + 127) / 255) as u8,
                    ((u16::from(b) * alpha + 127) / 255) as u8,
                    a,
                ]);
            }
        }
        premultiply(&mut pixels);
        assert_eq!(pixels, expected);
        let mut tail = vec![173, 91, 240, 128, 255, 255, 255, 0, 42, 84, 126, 255];
        let mut tail_expected = tail.clone();
        for pixel in tail_expected.as_chunks_mut::<4>().0 {
            let alpha = u16::from(pixel[3]);
            for channel in &mut pixel[..3] {
                *channel = ((u16::from(*channel) * alpha + 127) / 255) as u8;
            }
        }
        premultiply(&mut tail);
        assert_eq!(tail, tail_expected);
    }

    #[test]
    fn scale_and_premultiply_matches_two_pass() {
        for (from, to) in [((37u32, 29u32), (19u32, 13u32)), ((64, 48), (32, 24)), ((17, 17), (5, 5)), ((9, 7), (1, 1))] {
            let mut src = Vec::with_capacity(from.0 as usize * from.1 as usize * 4);
            let mut state = 0x51a7_3c19u32;
            for _ in 0..from.0 * from.1 {
                state = state.wrapping_mul(1664525).wrapping_add(1013904223);
                let alpha = match state & 7 {
                    0 => 0,
                    1 => 255,
                    _ => ((state >> 24) as u8).clamp(1, 254),
                };
                src.extend_from_slice(&[(state >> 16) as u8, (state >> 8) as u8, state as u8, alpha]);
            }
            let x_indices: Vec<usize> = (0..to.0).map(|x| (u64::from(x) * u64::from(from.0) / u64::from(to.0)) as usize).collect();
            let y_rows: Vec<usize> = (0..to.1).map(|y| (u64::from(y) * u64::from(from.1) / u64::from(to.1)) as usize).collect();
            let got = scale_and_premultiply(&src, from.0 as usize, &x_indices, &y_rows);
            let mut expected = Vec::with_capacity(to.0 as usize * to.1 as usize * 4);
            for y in 0..to.1 {
                let row = (u64::from(y) * u64::from(from.1) / u64::from(to.1)) as usize * from.0 as usize;
                for x in 0..to.0 {
                    let at = (row + (u64::from(x) * u64::from(from.0) / u64::from(to.0)) as usize) * 4;
                    expected.extend_from_slice(&src[at..at + 4]);
                }
            }
            for pixel in expected.as_chunks_mut::<4>().0 {
                let alpha = u16::from(pixel[3]);
                for channel in &mut pixel[..3] {
                    *channel = ((u16::from(*channel) * alpha + 127) / 255) as u8;
                }
            }
            assert_eq!(got, expected);
        }
    }

    #[test]
    fn scale_and_premultiply_fast_paths_match_reference() {
        assert!(scale_and_premultiply(&[], 0, &[], &[0]).is_empty());
        assert!(scale_and_premultiply(&[1, 2, 3, 255], 1, &[0], &[]).is_empty());
        let width = 70u32;
        let height = 24u32;
        let mut src = Vec::with_capacity((width * height * 4) as usize);
        let mut state = 0x1357_9bdfu32;
        for y in 0..height {
            for x in 0..width {
                state = state.wrapping_mul(1664525).wrapping_add(1013904223);
                let alpha = match y % 4 {
                    0 => 255,
                    1 => 0,
                    2 => if x < 36 { 255 } else { 0 },
                    _ => ((state >> 24) as u8).clamp(1, 254),
                };
                src.extend_from_slice(&[(state >> 16) as u8, (state >> 8) as u8, state as u8, alpha]);
            }
        }
        for to in [(48u32, 16u32), (35, 19), (16, 8), (15, 7)] {
            let x_indices: Vec<usize> = (0..to.0).map(|x| (u64::from(x) * u64::from(width) / u64::from(to.0)) as usize).collect();
            let y_rows: Vec<usize> = (0..to.1).map(|y| (u64::from(y) * u64::from(height) / u64::from(to.1)) as usize).collect();
            let got = scale_and_premultiply(&src, width as usize, &x_indices, &y_rows);
            let mut expected = Vec::with_capacity((to.0 * to.1 * 4) as usize);
            for &sy in &y_rows {
                for &sx in &x_indices {
                    let at = (sy * width as usize + sx) * 4;
                    let a = u16::from(src[at + 3]);
                    expected.extend_from_slice(&[
                        ((u16::from(src[at]) * a + 127) / 255) as u8,
                        ((u16::from(src[at + 1]) * a + 127) / 255) as u8,
                        ((u16::from(src[at + 2]) * a + 127) / 255) as u8,
                        a as u8,
                    ]);
                }
            }
            assert_eq!(got, expected);
        }
    }

    #[test]
    fn sticker_open_rejects_forged_huge_isize_without_panicking() {
        let mut forged = vec![0x1f, 0x8b, 0x08, 0x00, 0, 0, 0, 0, 0, 3, 3, 0, 0, 0, 0, 0];
        forged.extend_from_slice(&u32::MAX.to_le_bytes());
        assert!(Sticker::open(&forged, 128, 30).is_none());
    }

    #[test]
    fn gif_open_rejects_zero_dimension_without_panicking() {
        let mut gif = Vec::new();
        gif.extend_from_slice(b"GIF89a");
        gif.extend_from_slice(&0u16.to_le_bytes());
        gif.extend_from_slice(&1u16.to_le_bytes());
        gif.extend_from_slice(&[0x80, 0x00, 0x00]);
        gif.extend_from_slice(&[0x00, 0x00, 0x00, 0xff, 0xff, 0xff]);
        gif.extend_from_slice(&[0x2c, 0, 0, 0, 0, 1, 0, 1, 0, 0x00]);
        gif.extend_from_slice(&[0x02, 0x02, 0x4c, 0x01, 0x00]);
        gif.push(0x3b);
        assert!(Gif::open(&gif, 64).is_none());
    }

    #[test]
    fn gif_open_stops_before_decoding_frame_past_limit() {
        let mut gif = Vec::new();
        gif.extend_from_slice(b"GIF89a");
        gif.extend_from_slice(&1u16.to_le_bytes());
        gif.extend_from_slice(&1u16.to_le_bytes());
        gif.extend_from_slice(&[0x80, 0x00, 0x00]);
        gif.extend_from_slice(&[0x00, 0x00, 0x00, 0xff, 0xff, 0xff]);
        for _ in 0..MAX_FRAMES {
            gif.extend_from_slice(&[0x21, 0xf9, 0x04, 0x00, 0x02, 0x00, 0x00, 0x00]);
            gif.extend_from_slice(&[0x2c, 0, 0, 0, 0, 1, 0, 1, 0, 0x00]);
            gif.extend_from_slice(&[0x02, 0x02, 0x4c, 0x01, 0x00]);
        }
        gif.extend_from_slice(&[0x2c, 0, 0, 0, 0, 0x00, 0x08, 0x00, 0x08, 0x00]);
        gif.extend_from_slice(&[0x02, 0xff]);
        gif.push(0x3b);
        let opened = Gif::open(&gif, 64).unwrap();
        assert_eq!(opened.frames.len(), MAX_FRAMES);
    }
}
