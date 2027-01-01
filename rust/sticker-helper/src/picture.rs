use std::sync::Arc;

use tlottie::{CPURenderer, ChannelOrder, Composition, Limits, ParseOptions, RenderOptions};

use crate::pool::{Place, Pool};

/// An open animation, held by one worker of the pool.
pub(crate) struct Picture {
    place: Place<Canvas>,
    measure: Measure,
}

pub(crate) struct Canvas {
    renderer: CPURenderer,
    scratch: Vec<u32>,
    width: i32,
    height: i32,
}

#[derive(Clone, Copy)]
pub(crate) struct Measure {
    pub start: i32,
    pub end: i32,
    pub fps: i32,
    pub width: i32,
    pub height: i32,
}

pub(crate) struct Target {
    pub width: i32,
    pub height: i32,
    pub bytes_per_row: i32,
}

impl Picture {
    pub fn open(pool: &Arc<Pool<Canvas>>, key: u64, json: Vec<u8>) -> Option<Self> {
        let place = pool.place(key)?;
        let measure = place.run(move |canvas| {
            let opened = canvas.insert(Canvas::open(&json)?);
            Some(opened.measure())
        })?;
        Some(Self { place, measure })
    }

    pub fn measure(&self) -> Measure {
        self.measure
    }

    /// Appends one frame of `target` to `out`. A fault drops the canvas, and `out` with it.
    pub fn draw(&self, index: i32, target: Target, mut out: Vec<u8>) -> Option<Vec<u8>> {
        self.place.run(move |canvas| {
            let mut drawing = canvas.take()?;
            drawing.draw(index, &target, &mut out)?;
            *canvas = Some(drawing);
            Some(out)
        })
    }
}

impl Canvas {
    fn open(json: &[u8]) -> Option<Self> {
        let options = ParseOptions { channel_order: ChannelOrder::Bgra, ..ParseOptions::default() };
        let composition = Composition::parse_with_options(json, &Limits::default(), &options).ok()?;
        let (width, height) = (composition.width as i32, composition.height as i32);
        Some(Self { renderer: CPURenderer::new(composition), scratch: Vec::new(), width, height })
    }

    fn measure(&self) -> Measure {
        let composition = self.renderer.composition();
        Measure {
            start: 0,
            end: composition.frame_count() as i32,
            fps: composition.frame_rate as i32,
            width: self.width,
            height: self.height,
        }
    }

    /// Appends one frame of `target` to `out`: the sticker fitted into it, centred, clear around.
    fn draw(&mut self, index: i32, target: &Target, out: &mut Vec<u8>) -> Option<()> {
        let (width, height) = (usize::try_from(target.width).ok()?, usize::try_from(target.height).ok()?);
        let stride = usize::try_from(target.bytes_per_row).ok()?;
        if width == 0 || height == 0 || stride < width.checked_mul(4)? || self.width <= 0 || self.height <= 0 {
            return None;
        }
        let scale = (width as f64 / f64::from(self.width)).min(height as f64 / f64::from(self.height));
        let fit_width = ((f64::from(self.width) * scale).round() as usize).clamp(1, width);
        let fit_height = ((f64::from(self.height) * scale).round() as usize).clamp(1, height);
        let pixels = fit_width.checked_mul(fit_height)?;
        self.scratch.try_reserve_exact(pixels.saturating_sub(self.scratch.len())).ok()?;
        self.scratch.resize(pixels, 0);
        let options = RenderOptions::default();
        self.renderer.render(index as f32, &mut self.scratch, fit_width as u32, fit_height as u32, options).ok()?;
        let (skip_x, skip_y) = ((width - fit_width) / 2, (height - fit_height) / 2);
        let from = out.len();
        let length = stride.checked_mul(height)?;
        out.try_reserve(length).ok()?;
        out.resize(from + length, 0);
        let lines = out.get_mut(from..)?.chunks_exact_mut(stride).skip(skip_y);
        for (line, row) in lines.zip(self.scratch.chunks_exact(fit_width)) {
            let (words, _) = line.get_mut(skip_x * 4..(skip_x + fit_width) * 4)?.as_chunks_mut::<4>();
            for (word, pixel) in words.iter_mut().zip(row) {
                *word = pixel.to_le_bytes();
            }
        }
        Some(())
    }
}
