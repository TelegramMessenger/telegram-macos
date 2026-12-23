use crate::{pictures::fit, store::Store};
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
    pub turn: u32,
    pub is_hd: bool,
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
    flushed: bool,
    failures: usize,
}

pub fn micros(units: i64, scale: u64) -> u64 {
    (i128::from(units.max(0)) * 1_000_000 / i128::from(scale.max(1))) as u64
}

fn turn(matrix: [i32; 4]) -> u32 {
    match matrix.map(i32::signum) {
        [0, 1, -1, 0] => 1,
        [-1, 0, 0, -1] => 2,
        [0, -1, 1, 0] => 3,
        _ => 0,
    }
}

pub fn halves(size: (u32, u32)) -> (u32, u32) {
    (size.0.div_ceil(2), size.1.div_ceil(2))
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
            return Some(Self {
                size: fit(avc.width.into(), avc.height.into(), edge),
                turn: turn([trak.tkhd.matrix.a, trak.tkhd.matrix.b, trak.tkhd.matrix.c, trak.tkhd.matrix.d]),
                is_hd: avc.height >= 720 || avc.width >= 1280,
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
        let reached = self.shown.unwrap_or(0);
        let behind = self.ready.front().map_or(self.shown.is_some_and(|shown| from < shown), |frame| from < frame.start);
        if (behind || from > reached + SKIP_AHEAD) && self.seek(from).is_none() {
            return Step::Failed;
        }
        while self.ready.len() > count || (self.ready.len() > 1 && self.ready[1].start <= from) {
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
                return Step::Frames(self.ready.drain(..).collect(), false);
            };
            let time = self.time(self.next);
            self.times.push(Reverse(time));
            self.next += 1;
            let (size, wanted) = (self.size, self.wanted(from));
            match self.decoder.decode(&unit) {
                Ok(Some(picture)) => {
                    let pixels = wanted.then(|| paint(&picture, size));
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
        let taken = self.ready.len().min(count);
        Step::Frames(self.ready.drain(..taken).collect(), ended)
    }

    fn flush(&mut self, from: u64) {
        self.flushed = true;
        let size = self.size;
        let rest: Vec<_> = self.decoder.flush_remaining().map(|frames| frames.iter().map(|picture| paint(picture, size)).collect()).unwrap_or_default();
        for pixels in rest {
            let wanted = self.wanted(from);
            self.keep(from, pixels.filter(|_| wanted));
        }
    }
}

fn paint(picture: &DecodedYUV<'_>, size: (u32, u32)) -> Option<Vec<u8>> {
    let (width, height) = picture.dimensions();
    if width == 0 || height == 0 || width > MAX_EDGE || height > MAX_EDGE {
        return None;
    }
    let (stride, stride_u, stride_v) = picture.strides();
    let halved = (width.div_ceil(2), height.div_ceil(2));
    let mut planes = average(picture.y(), stride, (width, height), size)?;
    planes.extend(average(picture.u(), stride_u, halved, halves(size))?);
    planes.extend(average(picture.v(), stride_v, halved, halves(size))?);
    Some(planes)
}

fn spans(from: usize, to: usize) -> impl Iterator<Item = (usize, usize)> {
    (0..to).map(move |at| (at * from / to, ((at + 1) * from / to).max(at * from / to + 1)))
}

pub fn average(plane: &[u8], stride: usize, (width, height): (usize, usize), size: (u32, u32)) -> Option<Vec<u8>> {
    if (width, height) == (size.0 as usize, size.1 as usize) {
        let mut out = Vec::with_capacity(width * height);
        for line in 0..height {
            out.extend_from_slice(plane.get(line * stride..line * stride + width)?);
        }
        return Some(out);
    }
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
