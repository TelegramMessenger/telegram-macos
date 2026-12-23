use crate::video::Frame;
use flate2::read::GzDecoder;
use image::{AnimationDecoder, ImageDecoder, Limits, codecs::gif::GifDecoder};
use std::{io::Cursor, io::Read, sync::Arc};
use tlottie::{CPURenderer, Composition};

const MAX_JSON: u64 = 4 << 20;
const MAX_FRAMES: usize = 900;
const MAX_STORED: usize = 160 << 20;
const SECOND: f64 = 1_000_000.;

pub fn fit(width: u32, height: u32, edge: u32) -> (u32, u32) {
    let longest = width.max(height).max(1);
    if longest <= edge {
        return (width.max(1), height.max(1));
    }
    let scaled = |side: u32| ((u64::from(side) * u64::from(edge) / u64::from(longest)) as u32).max(1);
    (scaled(width), scaled(height))
}

pub fn premultiply(pixels: &mut [u8]) {
    for pixel in pixels.chunks_exact_mut(4) {
        let alpha = u16::from(pixel[3]);
        for channel in &mut pixel[..3] {
            *channel = ((u16::from(*channel) * alpha + 127) / 255) as u8;
        }
    }
}

pub struct Sticker {
    composition: Arc<Composition>,
    pub size: (u32, u32),
    rate: f64,
    count: u32,
    step: u32,
}

impl Sticker {
    pub fn open(data: &[u8], edge: u32, fps: u32) -> Option<Self> {
        let mut json = Vec::new();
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
        Some(Self { composition: Arc::new(composition), size, rate, count, step })
    }

    pub fn duration(&self) -> u64 {
        (f64::from(self.count) / self.rate * SECOND).round() as u64
    }

    fn start(&self, index: u32) -> u64 {
        (f64::from(index) / self.rate * SECOND).round() as u64
    }

    pub fn frames(&self, from: u64, count: usize) -> Option<(Vec<Frame>, bool)> {
        let mut renderer = CPURenderer::from_shared(Arc::clone(&self.composition));
        let mut index = (from as f64 / SECOND * self.rate).floor() as u32 / self.step * self.step;
        while self.start(index) < from {
            index += self.step;
        }
        let mut frames = Vec::new();
        while frames.len() < count && index < self.count {
            let mut words = vec![0; self.size.0 as usize * self.size.1 as usize];
            renderer.render(index as f32, &mut words, self.size.0, self.size.1, Default::default()).ok()?;
            frames.push(Frame { start: self.start(index), pixels: words.iter().flat_map(|word| word.to_le_bytes()).collect() });
            index += self.step;
        }
        Some((frames, index >= self.count))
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
        let size = fit(width, height, edge);
        let (mut frames, mut duration, mut stored) = (Vec::new(), 0, 0);
        for frame in decoder.into_frames() {
            let Ok(frame) = frame else { break };
            let (delay, unit) = frame.delay().numer_denom_ms();
            let mut pixels = scale(frame.buffer(), (width, height), size);
            premultiply(&mut pixels);
            stored += pixels.len();
            if frames.len() >= MAX_FRAMES || stored > MAX_STORED {
                break;
            }
            frames.push(Frame { start: duration, pixels });
            duration += (u64::from(delay) * 1000 / u64::from(unit.max(1))).max(20_000);
        }
        (!frames.is_empty()).then_some(Self { size, duration, frames })
    }

    pub fn frames(&self, from: u64, count: usize) -> (Vec<Frame>, bool) {
        let first = self.frames.partition_point(|frame| frame.start < from);
        let last = (first + count).min(self.frames.len());
        (self.frames[first..last].to_vec(), last == self.frames.len())
    }
}

fn scale(source: &[u8], from: (u32, u32), to: (u32, u32)) -> Vec<u8> {
    if from == to {
        return source.to_vec();
    }
    let mut out = Vec::with_capacity(to.0 as usize * to.1 as usize * 4);
    for y in 0..to.1 {
        let row = (u64::from(y) * u64::from(from.1) / u64::from(to.1)) as usize * from.0 as usize;
        for x in 0..to.0 {
            let at = (row + (u64::from(x) * u64::from(from.0) / u64::from(to.0)) as usize) * 4;
            out.extend_from_slice(&source[at..at + 4]);
        }
    }
    out
}
