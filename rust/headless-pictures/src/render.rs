use std::borrow::Cow;
use std::sync::{Arc, Mutex, PoisonError};
use std::thread;

use telegram_picture_filters::{Ink, Rect};

use crate::geometry::{integral, is_unbounded};
use crate::picture::{MOST_NODES, Picture, is_small};
use crate::source::{Bitmap, Source, Work};
use crate::space::{BYTE_LIMIT, CLEAR, ColorSpace, Image, Space, threads};

const MOST_SAMPLES: usize = 256 * 1024 * 1024;
const FILTER_BYTES: usize = 64 * 1024 * 1024;
const FILTER_SAMPLES: usize = 512 * 1024 * 1024;
const SAMPLES_PER_THREAD: usize = 1 << 14;
const ROWS: usize = 64;

pub struct Setup {
    pub space: Space,
    pub work: Work,
    input_left: usize,
    bytes_left: usize,
    known: Vec<*const u8>,
}

impl Setup {
    fn new(space: Space, exact: bool) -> Self {
        Self {
            space,
            work: Work::new(FILTER_SAMPLES, exact),
            input_left: 3 * BYTE_LIMIT,
            bytes_left: FILTER_BYTES,
            known: Vec::new(),
        }
    }

    pub fn reserve(&mut self, bytes: usize, samples: usize) -> bool {
        if bytes > self.bytes_left || !self.work.reserve(samples) {
            return false;
        }
        self.bytes_left -= bytes;
        true
    }

    pub fn bitmap<'p>(&mut self, image: &'p Arc<Image<'_>>) -> Option<Bitmap<'p>> {
        let Image { width, height, .. } = **image;
        let conversion = self.space.conversion(image.space)?;
        let id = Arc::as_ptr(image).cast();
        if !self.known.contains(&id) {
            self.input_left = self.input_left.checked_sub(image.pixels.len())?;
            self.known.push(id);
        }
        let (pixels, rest) = image.pixels.as_chunks::<4>();
        let fits = !pixels.is_empty() && rest.is_empty() && width.checked_mul(height) == Some(pixels.len());
        fits.then_some(Bitmap { width, height, pixels, space: self.space, conversion })
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Renderer {
    pub output: ColorSpace,
    pub linear: bool,
}

impl Renderer {
    pub fn size(&self, picture: &Picture<'_>, area: Rect) -> Option<(usize, usize)> {
        let (_, width, height) = bounds(picture, area)?;
        Some((width, height))
    }

    pub fn opaque_frame_row(&self, picture: &Picture<'_>, area: Rect) -> Option<usize> {
        let (area, width, _) = bounds(picture, area)?;
        let (image, part) = picture.untouched(area)?;
        if !image.pixels.is_empty() || image.space != self.output || image.width != width {
            return None;
        }
        image.height.checked_sub(part.max_y() as usize)
    }

    pub fn image(&self, picture: &Picture<'_>, area: Rect) -> Option<Image<'static>> {
        let (width, height) = self.size(picture, area)?;
        let mut pixels = vec![0; width * height * 4];
        self.draw(picture, area, &mut pixels).then_some(Image {
            width,
            height,
            space: self.output,
            pixels: Cow::Owned(pixels),
        })
    }

    pub fn draw(&self, picture: &Picture<'_>, area: Rect, pixels: &mut [u8]) -> bool {
        let Some((area, width, height)) = bounds(picture, area) else { return false };
        if pixels.len() != width * height * 4 {
            return false;
        }
        if picture.copy_untouched(area, self.output, pixels)
            || (!self.linear && picture.draw_whole(area, self.output, pixels))
        {
            return true;
        }
        let target = Target { area, width, height };
        self.try_draw(picture, &target, pixels, false)
            .or_else(|| self.try_draw(picture, &target, pixels, true))
            .unwrap_or(false)
    }

    fn try_draw(&self, picture: &Picture<'_>, target: &Target, pixels: &mut [u8], exact: bool) -> Option<bool> {
        let space = Space { output: self.output, linear: self.linear };
        let mut setup = Setup::new(space, exact);
        let encoded = picture.encoded().filter(|_| self.linear && picture.cost() <= MOST_NODES);
        let source = encoded.unwrap_or(picture).prepare(&mut setup);
        setup.work.share(threads(target.width * target.height * picture.cost(), SAMPLES_PER_THREAD));
        let work = &setup.work;
        if let Some(source) = &source
            && !work.has_failed()
        {
            target.fill(source, pixels, work, |ink| match encoded {
                Some(_) => space.encoded_bytes(ink),
                None => space.bytes(ink),
            });
        }
        if work.has_failed() {
            return exact.then_some(false);
        }
        Some(source.is_some())
    }
}

struct Target {
    area: Rect,
    width: usize,
    height: usize,
}

impl Target {
    fn fill(
        &self,
        source: &Source<'_>,
        pixels: &mut [u8],
        work: &Work,
        bytes: impl Fn(Ink) -> [u8; 4] + Sync,
    ) {
        let row_bytes = self.width * 4;
        let lead = (self.area.max_y().rem_euclid(ROWS as f64) as usize).min(self.height);
        let (first, rest) = pixels.split_at_mut(lead * row_bytes);
        let parts = rest.chunks_mut(ROWS * row_bytes).enumerate().map(|(i, part)| (lead + i * ROWS, part));
        let parts = Mutex::new([(0, first)].into_iter().chain(parts));
        let run = || {
            let mut source = source.clone();
            let mut line = vec![CLEAR; self.width];
            loop {
                let part = parts.lock().unwrap_or_else(PoisonError::into_inner).next();
                let Some((start, part)) = part else { return };
                for (row, output) in part.chunks_exact_mut(row_bytes).enumerate() {
                    let y = self.area.max_y() - (start + row) as f64 - 0.5;
                    source.row(self.area.x, y, &mut line, work);
                    if work.has_failed() {
                        return;
                    }
                    fill_bytes(output.as_chunks_mut::<4>().0, &line, &bytes);
                }
            }
        };
        thread::scope(|scope| {
            for _ in 1..work.threads {
                if thread::Builder::new().spawn_scoped(scope, run).is_err() {
                    break;
                }
            }
            run();
        });
    }
}

#[inline(always)]
fn same_ink(a: Ink, b: Ink) -> bool {
    a.map(f32::to_bits) == b.map(f32::to_bits)
}

#[inline(always)]
fn fill_bytes(output: &mut [[u8; 4]], line: &[Ink], bytes: &impl Fn(Ink) -> [u8; 4]) {
    for (out, inks) in output.chunks_mut(64).zip(line.chunks(64)) {
        if inks.len() >= 4 && same_ink(inks[0], inks[1]) && same_ink(inks[1], inks[2]) && same_ink(inks[2], inks[3]) {
            let mut prev_bits = inks[0].map(f32::to_bits);
            let mut prev_px = bytes(inks[0]);
            out[0] = prev_px;
            out[1] = prev_px;
            out[2] = prev_px;
            out[3] = prev_px;
            for (pixel, &ink) in out[4..].iter_mut().zip(&inks[4..]) {
                let bits = ink.map(f32::to_bits);
                if bits != prev_bits {
                    prev_bits = bits;
                    prev_px = bytes(ink);
                }
                *pixel = prev_px;
            }
        } else {
            for (pixel, &ink) in out.iter_mut().zip(inks) {
                *pixel = bytes(ink);
            }
        }
    }
}

fn bounds(picture: &Picture<'_>, area: Rect) -> Option<(Rect, usize, usize)> {
    let is_finite = [area.x, area.y, area.max_x(), area.max_y()].iter().all(|side| side.is_finite());
    if !(area.width > 0.0 && area.height > 0.0) || is_unbounded(area) || !is_finite {
        return None;
    }
    let area = integral(area);
    if !is_small(area.width, area.height) {
        return None;
    }
    let (width, height) = (area.width as usize, area.height as usize);
    (width * height <= MOST_SAMPLES / picture.cost()).then_some((area, width, height))
}
