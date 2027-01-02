#![forbid(unsafe_code)]

mod bitmaps;
mod colors;
mod damage;
mod directory;
mod fax;
mod floats;
mod photoshop;
mod profile;
mod refused;
mod scaling;
mod strips;
mod words;
mod writer;
mod ycbcr;

use std::sync::atomic::{AtomicUsize, Ordering};
use telegram_tiff_pictures::{Host, Size, TiffPicture};
use writer::adler;

type Jpeg<'a> = &'a (dyn Fn(&[u8], usize, usize) -> Option<Vec<u8>> + Sync);

struct Codecs<'a> {
    jpeg: Jpeg<'a>,
    calls: AtomicUsize,
    stops_at: usize,
}

impl Codecs<'_> {
    fn stopping_at(stops_at: usize) -> Self {
        Self { jpeg: &|_, _, _| None, calls: AtomicUsize::new(0), stops_at }
    }
}

impl Host for Codecs<'_> {
    fn is_cancelled(&self) -> bool {
        self.calls.fetch_add(1, Ordering::Relaxed) + 1 >= self.stops_at
    }

    fn decoded_jpeg(&self, picture: &[u8], width: usize, height: usize) -> Option<Vec<u8>> {
        (self.jpeg)(picture, width, height)
    }

    fn inflated_start(&self, bytes: &[u8], limit: usize) -> Vec<u8> {
        let (mut output, mut rest) = (Vec::new(), bytes);
        while let Some(([kind, size @ .., a, b], tail)) = rest.split_first_chunk::<5>() {
            let count = usize::from(u16::from_le_bytes(*size));
            let is_stored = kind & 6 == 0 && u16::from_le_bytes([*a, *b]) == !(count as u16);
            if !is_stored || count > tail.len() || output.len() + count > limit {
                break;
            }
            output.extend(&tail[..count]);
            rest = &tail[count..];
            if kind & 1 == 1 {
                break;
            }
        }
        output
    }

    fn inflated_zlib(&self, bytes: &[u8], size: usize) -> Option<Vec<u8>> {
        let output = self.inflated_start(bytes.get(2..)?, size);
        bytes.ends_with(&adler(&output).to_be_bytes()).then_some(output)
    }
}

fn draw(file: &[u8], page: usize, size: Option<(usize, usize)>, is_turned: bool, jpeg: Jpeg) -> Option<Vec<u8>> {
    let picture = TiffPicture::new(file, page)?;
    let (width, height) = size.unwrap_or((picture.width, picture.height));
    let codecs = Codecs { jpeg, ..Codecs::stopping_at(usize::MAX) };
    let mut pixels = picture.premultiplied_bgra(Size { width, height }, is_turned, &codecs)?;
    pixels.as_chunks_mut::<4>().0.iter_mut().for_each(|pixel| pixel.swap(0, 2));
    Some(pixels)
}

fn scaled(file: &[u8], width: usize, height: usize, is_turned: bool) -> Option<Vec<u8>> {
    draw(file, 0, Some((width, height)), is_turned, &|_, _, _| None)
}

fn pixels(file: &[u8]) -> Option<Vec<u8>> {
    draw(file, 0, None, false, &|_, _, _| None)
}

fn first_channel(pixels: Vec<u8>) -> Vec<u8> {
    pixels.into_iter().step_by(4).collect()
}

fn page_reds(file: &[u8], page: usize) -> Option<Vec<u8>> {
    draw(file, page, None, false, &|_, _, _| None).map(first_channel)
}

fn reds(file: &[u8]) -> Option<Vec<u8>> {
    page_reds(file, 0)
}

fn opens(file: &[u8]) -> bool {
    TiffPicture::new(file, 0).is_some()
}

fn stops(file: &[u8], width: usize, height: usize, call: usize) -> bool {
    let picture = TiffPicture::new(file, 0).expect("a picture");
    picture.premultiplied_bgra(Size { width, height }, false, &Codecs::stopping_at(call)).is_none()
}

fn assert_close(found: Option<Vec<u8>>, expected: &[u8], tolerance: u8) {
    let found = found.expect("pixels");
    assert_eq!(found.len(), expected.len());
    assert!(found.iter().zip(expected).all(|(a, b)| a.abs_diff(*b) <= tolerance), "{found:?} is not {expected:?}");
}

fn random(seed: u64) -> impl FnMut(usize) -> usize {
    let mut state = seed;
    move |limit| {
        state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (state >> 33) as usize % limit
    }
}
