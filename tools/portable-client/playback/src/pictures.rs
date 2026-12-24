use crate::{put, start_reply};
use flate2::read::GzDecoder;
use std::{
    cell::RefCell,
    io::Read,
    sync::{Arc, Weak},
};
use tlottie::{CPURenderer, Composition};

const MAX_JSON: u64 = 4 << 20;
const MAX_FRAMES: usize = 900;
const MAX_RENDERERS: usize = 32;
const SECOND: f64 = 1_000_000.;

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
        for alpha in 0..=255u8 {
            for red in 0..=255u8 {
                let straight = [red, red.wrapping_mul(3).wrapping_add(17), red ^ 0xa5];
                let [r, g, b] = straight.map(|part| ((u16::from(part) * u16::from(alpha) + 127) / 255) as u8);
                let word = u32::from_le_bytes([straight[0], straight[1], straight[2], alpha]);
                assert_eq!(premultiply_word(word).to_le_bytes(), [r, g, b, alpha]);
            }
        }
    }

    #[test]
    fn sticker_open_rejects_forged_huge_isize_without_panicking() {
        let mut forged = vec![0x1f, 0x8b, 0x08, 0x00, 0, 0, 0, 0, 0, 3, 3, 0, 0, 0, 0, 0];
        forged.extend_from_slice(&u32::MAX.to_le_bytes());
        assert!(Sticker::open(&forged, 128, 30).is_none());
    }
}
