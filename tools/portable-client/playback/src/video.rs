use crate::{pictures::fit, store::Store};
use image::{DynamicImage, RgbaImage, metadata::Orientation};
use openh264::{
    OpenH264API,
    decoder::{DecodedYUV, Decoder, DecoderConfig, Flush},
    formats::YUVSource,
};
use re_mp4::{Mp4, Sample, StsdBoxContent};
use std::{cmp::Reverse, collections::BinaryHeap, collections::VecDeque};

const MAX_SAMPLE: u64 = 8 << 20;
const MAX_EDGE: usize = 4096;
const SKIP_AHEAD: u64 = 3_000_000;

#[derive(Clone)]
pub struct Frame {
    pub start: u64,
    pub pixels: Vec<u8>,
}

pub enum Step {
    Frames(Vec<Frame>, bool),
    Missing,
    Failed,
}

pub struct Video {
    pub size: (u32, u32),
    shape: (u32, u32),
    turn: Orientation,
    pub duration: u64,
    interval: u64,
    samples: Vec<Sample>,
    headers: Vec<u8>,
    prefix: usize,
    decoder: Decoder,
    next: usize,
    times: BinaryHeap<Reverse<u64>>,
    ready: VecDeque<Frame>,
    shown: Option<u64>,
    reached: u64,
    flushed: bool,
    failures: usize,
}

pub fn micros(units: i64, scale: u64) -> u64 {
    (i128::from(units.max(0)) * 1_000_000 / i128::from(scale.max(1))) as u64
}

fn decoder() -> Option<Decoder> {
    Decoder::with_api_config(OpenH264API::from_source(), DecoderConfig::new().flush_after_decode(Flush::NoFlush)).ok()
}

impl Video {
    pub fn open(mp4: &Mp4, edge: u32, fps: u32) -> Option<Self> {
        for (id, track) in mp4.tracks() {
            let Some(trak) = mp4.moov.traks.iter().find(|trak| trak.tkhd.track_id == *id) else { continue };
            let StsdBoxContent::Avc1(avc) = &trak.mdia.minf.stbl.stsd.contents else { continue };
            if track.samples.is_empty() || avc.width == 0 || avc.height == 0 || usize::from(avc.width.max(avc.height)) > MAX_EDGE {
                continue;
            }
            let config = &avc.avcc.contents;
            let mut headers = Vec::new();
            for unit in config.sequence_parameter_sets.iter().chain(&config.picture_parameter_sets) {
                headers.extend_from_slice(&[0, 0, 0, 1]);
                headers.extend_from_slice(&unit.bytes);
            }
            let duration = track.samples.iter().map(|sample| micros(sample.composition_timestamp.saturating_add_unsigned(sample.duration), sample.timescale)).max()?;
            let matrix = &trak.tkhd.matrix;
            let turn = match [matrix.a, matrix.b, matrix.c, matrix.d].map(i32::signum) {
                [0, 1, -1, 0] => Orientation::Rotate90,
                [-1, 0, 0, -1] => Orientation::Rotate180,
                [0, -1, 1, 0] => Orientation::Rotate270,
                [-1, 0, 0, 1] => Orientation::FlipHorizontal,
                [1, 0, 0, -1] => Orientation::FlipVertical,
                [0, 1, 1, 0] => Orientation::Rotate90FlipH,
                [0, -1, -1, 0] => Orientation::Rotate270FlipH,
                _ => Orientation::NoTransforms,
            };
            let shape = fit(avc.width.into(), avc.height.into(), edge);
            return Some(Self {
                size: if turn.to_exif() > 4 { (shape.1, shape.0) } else { shape },
                shape,
                turn,
                duration,
                interval: 1_000_000 / u64::from(fps.max(1)),
                samples: track.samples.clone(),
                headers,
                prefix: usize::from(config.length_size_minus_one & 3) + 1,
                decoder: decoder()?,
                next: 0,
                times: BinaryHeap::new(),
                ready: VecDeque::new(),
                shown: None,
                reached: 0,
                flushed: false,
                failures: 0,
            });
        }
        None
    }

    fn time(&self, index: usize) -> u64 {
        micros(self.samples[index].composition_timestamp, self.samples[index].timescale)
    }

    fn seek(&mut self, time: u64) -> Option<()> {
        self.next = (0..self.samples.len()).rev().find(|&index| self.samples[index].is_sync && self.time(index) <= time).unwrap_or(0);
        self.decoder = decoder()?;
        self.times.clear();
        self.ready.clear();
        self.shown = None;
        self.flushed = false;
        Some(())
    }

    fn unit(&self, store: &Store) -> Option<Vec<u8>> {
        let sample = &self.samples[self.next];
        if sample.size > MAX_SAMPLE {
            return Some(Vec::new());
        }
        let data = store.range(sample.offset, sample.size as usize)?;
        let mut out = if sample.is_sync { self.headers.clone() } else { Vec::with_capacity(data.len() + 16) };
        let mut rest = &data[..];
        while rest.len() > self.prefix {
            let length = rest[..self.prefix].iter().fold(0usize, |sum, byte| sum << 8 | usize::from(*byte));
            rest = &rest[self.prefix..];
            let unit = &rest[..length.min(rest.len())];
            out.extend_from_slice(&[0, 0, 0, 1]);
            out.extend_from_slice(unit);
            rest = &rest[unit.len()..];
        }
        Some(out)
    }

    fn keep(&mut self, from: u64, pixels: Option<Vec<u8>>) {
        let Some(Reverse(start)) = self.times.pop() else { return };
        let Some(pixels) = pixels else { return };
        if start <= from {
            self.ready.clear();
        }
        self.shown = Some(start);
        self.ready.push_back(Frame { start, pixels });
    }

    fn wanted(&self, from: u64) -> bool {
        let Some(Reverse(start)) = self.times.peek() else { return false };
        let next = self.times.iter().map(|time| time.0).filter(|time| time > start).min().unwrap_or(start + 1);
        next > from && self.shown.is_none_or(|shown| start + 2000 >= shown + self.interval)
    }

    pub fn frames(&mut self, store: &Store, from: u64, count: usize) -> Step {
        if (from < self.reached || from > self.reached + SKIP_AHEAD) && self.seek(from).is_none() {
            return Step::Failed;
        }
        self.reached = from;
        while self.ready.len() > 1 && self.ready[1].start <= from {
            self.ready.pop_front();
        }
        while self.ready.len() < count && !self.flushed {
            if self.next == self.samples.len() {
                self.flush(from);
                break;
            }
            let Some(unit) = self.unit(store) else {
                if self.ready.is_empty() {
                    return Step::Missing;
                }
                break;
            };
            let time = self.time(self.next);
            self.times.push(Reverse(time));
            self.next += 1;
            let (shape, turn, wanted) = (self.shape, self.turn, self.wanted(from));
            match self.decoder.decode(&unit) {
                Ok(Some(picture)) => {
                    let pixels = wanted.then(|| paint(&picture, shape, turn));
                    self.keep(from, pixels.flatten());
                }
                Ok(None) => {}
                Err(_) => {
                    self.times.retain(|kept| kept.0 != time);
                    self.failures += 1;
                    if self.failures > 60 {
                        return Step::Failed;
                    }
                }
            }
        }
        let ended = self.flushed && self.ready.len() <= count;
        let frames: Vec<_> = self.ready.drain(..self.ready.len().min(count)).collect();
        self.reached = frames.last().map_or(from, |frame| frame.start + 1);
        Step::Frames(frames, ended)
    }

    fn flush(&mut self, from: u64) {
        self.flushed = true;
        let (shape, turn) = (self.shape, self.turn);
        let rest: Vec<_> = self.decoder.flush_remaining().map(|frames| frames.iter().map(|picture| paint(picture, shape, turn)).collect()).unwrap_or_default();
        for pixels in rest {
            let wanted = self.wanted(from);
            self.keep(from, pixels.filter(|_| wanted));
        }
    }
}

fn paint(picture: &DecodedYUV<'_>, shape: (u32, u32), turn: Orientation) -> Option<Vec<u8>> {
    let (width, height) = picture.dimensions();
    if width == 0 || height == 0 || width > MAX_EDGE || height > MAX_EDGE {
        return None;
    }
    let pixels = convert(picture, shape, height >= 720 || width >= 1280, false)?;
    let mut image = DynamicImage::ImageRgba8(RgbaImage::from_raw(shape.0, shape.1, pixels)?);
    image.apply_orientation(turn);
    Some(image.into_bytes())
}

fn spans(from: usize, to: usize) -> impl Iterator<Item = (usize, usize)> {
    (0..to).map(move |at| (at * from / to, ((at + 1) * from / to).max(at * from / to + 1)))
}

pub fn average(plane: &[u8], stride: usize, (width, height): (usize, usize), size: (u32, u32)) -> Option<Vec<u8>> {
    let columns: Vec<_> = spans(width, size.0 as usize).collect();
    let mut out = Vec::with_capacity(size.0 as usize * size.1 as usize);
    for (top, bottom) in spans(height, size.1 as usize) {
        for &(left, right) in &columns {
            let mut sum = 0u32;
            for line in top..bottom {
                sum += plane.get(line * stride + left..line * stride + right)?.iter().map(|value| u32::from(*value)).sum::<u32>();
            }
            out.push((sum / ((right - left) * (bottom - top)) as u32) as u8);
        }
    }
    Some(out)
}

pub fn convert(picture: &impl YUVSource, size: (u32, u32), is_hd: bool, is_full: bool) -> Option<Vec<u8>> {
    let (width, height) = picture.dimensions();
    let (stride, stride_u, stride_v) = picture.strides();
    let (u, v) = (picture.u(), picture.v());
    let columns: Vec<_> = spans(width, size.0 as usize).map(|(left, right)| (left + right) / 2 / 2).collect();
    let (floor, scale, red, green_u, green_v, blue) = match (is_hd, is_full) {
        (false, false) => (16, 298, 409, 100, 208, 516),
        (true, false) => (16, 298, 459, 55, 136, 541),
        (false, true) => (0, 256, 359, 88, 183, 454),
        (true, true) => (0, 256, 403, 48, 120, 475),
    };
    let mut luma = average(picture.y(), stride, (width, height), size)?.into_iter();
    let mut out = Vec::with_capacity(luma.len() * 4);
    for (top, bottom) in spans(height, size.1 as usize) {
        let middle = (top + bottom) / 2 / 2;
        let (line_u, line_v) = (u.get(middle * stride_u..)?, v.get(middle * stride_v..)?);
        for &at in &columns {
            let (cb, cr) = (i32::from(*line_u.get(at.min(stride_u - 1))?) - 128, i32::from(*line_v.get(at.min(stride_v - 1))?) - 128);
            let base = scale * (i32::from(luma.next()?) - floor) + 128;
            let shade = |value: i32| (value >> 8).clamp(0, 255) as u8;
            out.extend_from_slice(&[shade(base + red * cr), shade(base - green_u * cb - green_v * cr), shade(base + blue * cb), 255]);
        }
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::{BLOCK, Reader};

    #[test]
    fn goes_on_where_bytes_were_missing() {
        let clip = include_bytes!("../tests/media/tone.mp4");
        let mut data = clip.to_vec();
        data.resize(BLOCK as usize, 0);
        data.extend_from_slice(clip);
        let (start, end) = data.split_at(BLOCK as usize);
        let (first, second) = (Store::new(data.len() as u64), Store::new(data.len() as u64));
        assert!(first.provide(0, start) && second.provide(BLOCK, end));
        let mut video = Video::open(&Mp4::read(Reader::new(&first), clip.len() as u64).unwrap(), 160, 30).unwrap();
        video.samples[96..].iter_mut().for_each(|sample| sample.offset += BLOCK);
        assert!(matches!(video.frames(&first, 3_500_000, 1), Step::Missing));
        assert!(matches!(video.frames(&second, 3_500_000, 1), Step::Frames(frames, false) if frames[0].start == 3_500_000));
        assert!(matches!(video.frames(&first, 3_500_000, 1), Step::Missing));
        assert!(matches!(video.frames(&first, 1_000_000, 1), Step::Frames(frames, false) if frames[0].start == 1_000_000));
        assert!(matches!(video.frames(&first, 3_500_000, 1), Step::Missing));
        assert!(matches!(video.frames(&first, 2_000_000, 1), Step::Frames(frames, false) if frames[0].start == 2_000_000));
    }
}
