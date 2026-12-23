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
    Frames(Vec<u8>),
    Missing,
    Failed,
}

pub struct Video {
    pub size: (u32, u32),
    pub turn: u32,
    pub is_hd: bool,
    pub duration: u64,
    samples: Vec<Sample>,
    headers: Vec<u8>,
    prefix: usize,
    decoder: Decoder,
    next: usize,
    sample: Vec<u8>,
    unit: Vec<u8>,
    queue: Queue,
    flushed: bool,
    failures: usize,
}

struct Queue {
    interval: u64,
    times: BinaryHeap<Reverse<u64>>,
    ready: VecDeque<Frame>,
    shown: Option<u64>,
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
                samples: track.samples.clone(),
                headers,
                prefix: usize::from(config.length_size_minus_one & 3) + 1,
                decoder: decoder()?,
                next: 0,
                sample: Vec::new(),
                unit: Vec::new(),
                queue: Queue {
                    interval: 1_000_000 / u64::from(fps.max(1)),
                    times: BinaryHeap::new(),
                    ready: VecDeque::new(),
                    shown: None,
                },
                flushed: false,
                failures: 0,
            });
        }
        None
    }

    pub fn poster(&mut self, store: &Store, original: (u32, u32)) -> Option<Vec<u8>> {
        self.unit(store)?;
        let size = self.size;
        let hd = self.is_hd;
        let draw = |frame: &DecodedYUV<'_>| {
            let dimensions = frame.dimensions();
            if dimensions != (original.0 as usize, original.1 as usize) {
                return None;
            }
            let (sy, su, sv) = frame.strides();
            let luma = Plane::new(frame.y(), sy, dimensions, size)?;
            let mut pixels = Vec::new();
            rgba(luma, None, [(frame.u(), su), (frame.v(), sv)], hd, false, &mut pixels)?;
            Some(pixels)
        };
        match self.decoder.decode(&self.unit).ok()? {
            Some(frame) => draw(&frame),
            None => draw(self.decoder.flush_remaining().ok()?.first()?),
        }
    }

    fn time(&self, index: usize) -> u64 {
        micros(self.samples[index].composition_timestamp, self.samples[index].timescale)
    }

    fn seek(&mut self, time: u64) -> Option<()> {
        self.next = (0..self.samples.len()).rev().find(|&index| self.samples[index].is_sync && self.time(index) <= time).unwrap_or(0);
        self.decoder = decoder()?;
        self.queue.times.clear();
        self.queue.ready.clear();
        self.queue.shown = None;
        self.flushed = false;
        Some(())
    }

    fn unit(&mut self, store: &Store) -> Option<()> {
        let sample = &self.samples[self.next];
        let out = &mut self.unit;
        out.clear();
        if sample.size > MAX_SAMPLE {
            return Some(());
        }
        let len = sample.size as usize;
        store.read_exact_into(sample.offset, len, &mut self.sample)?;
        if sample.is_sync {
            out.extend_from_slice(&self.headers);
        }
        out.reserve(len + 16);
        let mut rest = &self.sample[..len];
        while rest.len() > self.prefix {
            let length = rest[..self.prefix].iter().fold(0usize, |sum, byte| sum << 8 | usize::from(*byte));
            rest = &rest[self.prefix..];
            let unit = &rest[..length.min(rest.len())];
            out.extend_from_slice(&[0, 0, 0, 1]);
            out.extend_from_slice(unit);
            rest = &rest[unit.len()..];
        }
        Some(())
    }

    pub fn write_frames(&mut self, store: &Store, from: u64, mut batch: crate::Batch) -> Step {
        let count = batch.limit;
        let reached = self.queue.shown.unwrap_or(0);
        let behind = self.queue.ready.front().map_or(self.queue.shown.is_some_and(|shown| from < shown), |frame| from < frame.start);
        if (behind || from > reached + SKIP_AHEAD) && self.seek(from).is_none() {
            return Step::Failed;
        }
        while self.queue.ready.len() > count || (self.queue.ready.len() > 1 && self.queue.ready[1].start <= from) {
            self.queue.ready.pop_front();
        }
        for frame in self.queue.ready.drain(..) {
            batch.push(frame.start).extend_from_slice(&frame.pixels);
        }
        while batch.count < count && !self.flushed {
            if self.next == self.samples.len() {
                self.flushed = true;
                if let Ok(rest) = self.decoder.flush_remaining() {
                    for picture in rest {
                        self.queue.keep(&picture, self.size, from, &mut batch);
                    }
                }
                break;
            }
            let Some(()) = self.unit(store) else {
                if batch.count == 0 {
                    return Step::Missing;
                }
                return Step::Frames(batch.finish(false));
            };
            let time = self.time(self.next);
            self.queue.times.push(Reverse(time));
            self.next += 1;
            match self.decoder.decode(&self.unit) {
                Ok(Some(picture)) => self.queue.keep(&picture, self.size, from, &mut batch),
                Ok(None) => {}
                Err(_) => {
                    self.queue.times.retain(|kept| kept.0 != time);
                    self.failures += 1;
                    if self.failures > 60 {
                        let (header, pixels) = batch.out.split_at(24 + batch.limit * 8);
                        for (time, plane) in header[24..].as_chunks::<8>().0.iter().zip(pixels.chunks_exact(batch.bytes)) {
                            self.queue.ready.push_back(Frame { start: u64::from_le_bytes(*time), pixels: plane.to_vec() });
                        }
                        return Step::Failed;
                    }
                }
            }
        }
        Step::Frames(batch.finish(self.flushed && self.queue.ready.is_empty()))
    }
}

impl Queue {
    fn wanted(&self, from: u64) -> bool {
        let Some(Reverse(start)) = self.times.peek() else { return false };
        let next = self.times.iter().map(|time| time.0).filter(|time| time > start).min().unwrap_or(start + 1);
        next > from && self.shown.is_none_or(|shown| start + 2000 >= shown + self.interval)
    }

    fn keep(&mut self, picture: &DecodedYUV<'_>, size: (u32, u32), from: u64, batch: &mut crate::Batch) {
        let wanted = self.wanted(from);
        let Some(Reverse(start)) = self.times.pop() else { return };
        if !wanted {
            return;
        }
        let (width, height) = picture.dimensions();
        if width == 0 || height == 0 || width > MAX_EDGE || height > MAX_EDGE {
            return;
        }
        let (sy, su, sv) = picture.strides();
        let half = (width.div_ceil(2), height.div_ceil(2));
        let (Some(y), Some(u), Some(v)) = (
            Plane::new(picture.y(), sy, (width, height), size),
            Plane::new(picture.u(), su, half, halves(size)),
            Plane::new(picture.v(), sv, half, halves(size)),
        ) else { return };
        if start <= from {
            self.ready.clear();
            batch.clear();
        }
        self.shown = Some(start);
        let out = if batch.count < batch.limit {
            batch.push(start)
        } else {
            self.ready.push_back(Frame { start, pixels: Vec::with_capacity(batch.bytes) });
            &mut self.ready.back_mut().unwrap().pixels
        };
        for plane in [y, u, v] {
            plane.average_into(out);
        }
    }
}

fn span(at: usize, from: usize, to: usize) -> (usize, usize) {
    let first = at * from / to;
    (first, ((at + 1) * from / to).max(first + 1))
}

struct Plane<'a> {
    data: &'a [u8],
    stride: usize,
    width: usize,
    height: usize,
    cols: usize,
    rows: usize,
    columns: Vec<(usize, usize)>,
    sums: Vec<u32>,
    line: Vec<u8>,
}

impl<'a> Plane<'a> {
    fn new(data: &'a [u8], stride: usize, (width, height): (usize, usize), size: (u32, u32)) -> Option<Self> {
        let (cols, rows) = (size.0 as usize, size.1 as usize);
        data.get((height - 1) * stride..(height - 1) * stride + width)?;
        let direct = (width, height) == (cols, rows);
        let half = (width, height) == (cols * 2, rows * 2);
        let (columns, sums) = if direct || half {
            (Vec::new(), Vec::new())
        } else {
            ((0..cols).map(|x| span(x, width, cols)).collect(), vec![0; width])
        };
        Some(Self { data, stride, width, height, cols, rows, columns, sums, line: vec![0; if direct { 0 } else { cols }] })
    }

    fn row(&mut self, at: usize) -> &[u8] {
        if self.line.is_empty() {
            let start = at * self.stride;
            return &self.data[start..start + self.width];
        }
        if self.columns.is_empty() {
            let start = at * 2 * self.stride;
            let pairs = |pos: usize| self.data[pos..pos + self.width].as_chunks::<2>().0;
            for ((dst, a), b) in self.line.iter_mut().zip(pairs(start)).zip(pairs(start + self.stride)) {
                *dst = ((u16::from(a[0]) + u16::from(a[1]) + u16::from(b[0]) + u16::from(b[1])) / 4) as u8;
            }
        } else {
            let (top, bottom) = span(at, self.height, self.rows);
            self.sums.fill(0);
            for y in top..bottom {
                let start = y * self.stride;
                for (sum, byte) in self.sums.iter_mut().zip(&self.data[start..start + self.width]) {
                    *sum += u32::from(*byte);
                }
            }
            for (dst, &(left, right)) in self.line.iter_mut().zip(&self.columns) {
                let sum = self.sums[left..right].iter().sum::<u32>();
                *dst = (sum / ((right - left) * (bottom - top)) as u32) as u8;
            }
        }
        &self.line
    }

    fn average_into(mut self, out: &mut Vec<u8>) {
        if self.line.is_empty() && self.stride == self.width {
            out.extend_from_slice(&self.data[..self.width * self.height]);
        } else {
            for y in 0..self.rows {
                out.extend_from_slice(self.row(y));
            }
        }
    }
}

pub fn convert(colour: &client_vp9::Picture, alpha: Option<&client_vp9::Picture>, size: (u32, u32), out: &mut Vec<u8>) -> Option<()> {
    let (width, height) = (colour.width, colour.height);
    let [sy, su, sv] = colour.strides;
    let [y, u, v] = &colour.planes;
    let luma = Plane::new(y, sy, (width, height), size)?;
    let mask = match alpha {
        Some(a) => Some(Plane::new(&a.planes[0], a.strides[0], (a.width, a.height), size)?),
        None => None,
    };
    rgba(luma, mask, [(u, su), (v, sv)], colour.is_bt709, colour.is_full_range, out)
}

fn rgba(mut luma: Plane<'_>, mut mask: Option<Plane<'_>>, [(u, su), (v, sv)]: [(&[u8], usize); 2], hd: bool, full: bool, out: &mut Vec<u8>) -> Option<()> {
    let (width, height) = (luma.width, luma.height);
    let (cols, rows) = (luma.cols, luma.rows);
    let direct = (width, height) == (cols, rows);
    let middle = |at, from, to| {
        let (first, end) = span(at, from, to);
        (first + end) / 4
    };
    let columns: Vec<_> = (0..if direct { 0 } else { cols }).map(|x| middle(x, width, cols)).collect();
    let (floor, scale, red, green_u, green_v, blue) = match (hd, full) {
        (false, false) => (16, 298, 409, 100, 208, 516),
        (true, false) => (16, 298, 459, 55, 136, 541),
        (false, true) => (0, 256, 359, 88, 183, 454),
        (true, true) => (0, 256, 403, 48, 120, 475),
    };
    let last = middle(rows - 1, height, rows);
    let end = middle(cols - 1, width, cols);
    u.get(last * su + end.min(su - 1))?;
    v.get(last * sv + end.min(sv - 1))?;
    let offset = out.len();
    out.resize(offset + rows * cols * 4, 0);
    for (row, line) in out[offset..].as_chunks_mut::<4>().0.chunks_exact_mut(cols).enumerate() {
        let y = luma.row(row);
        let alpha = mask.as_mut().map(|a| a.row(row));
        let mid = if direct { row / 2 } else { middle(row, height, rows) };
        let chroma = |x: usize| {
            let cb = i32::from(u[mid * su + x.min(su - 1)]) - 128;
            let cr = i32::from(v[mid * sv + x.min(sv - 1)]) - 128;
            [red * cr, -green_u * cb - green_v * cr, blue * cb]
        };
        let pixel = |x: usize, [r, g, b]: [i32; 3]| {
            let a = alpha.map_or(255, |line| line[x]);
            if a == 0 {
                return [0; 4];
            }
            let base = scale * (i32::from(y[x]) - floor) + 128;
            let shade = |value: i32| ((value + base) >> 8).clamp(0, 255) as u8;
            let rgba = [shade(r), shade(g), shade(b), a];
            if a == 255 { rgba } else { crate::pictures::premultiply_word(u32::from_le_bytes(rgba)).to_le_bytes() }
        };
        if direct {
            for (i, pair) in line.chunks_mut(2).enumerate() {
                let rgb = chroma(i);
                pair[0] = pixel(i * 2, rgb);
                if pair.len() == 2 {
                    pair[1] = pixel(i * 2 + 1, rgb);
                }
            }
        } else {
            for (x, (dst, &at)) in line.iter_mut().zip(&columns).enumerate() {
                *dst = pixel(x, chroma(at));
            }
        }
    }
    Some(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn averages_padded_rows_without_intermediate_rounding() {
        let data = [0, 1, 2, 3, 4, 99, 1, 2, 3, 4, 5, 99, 255, 254, 253, 252, 251];
        for (size, expected) in [
            ((2, 2), &[0, 3, 128, 128][..]),
            ((1, 1), &[86]),
            ((5, 3), &[0, 1, 2, 3, 4, 1, 2, 3, 4, 5, 255, 254, 253, 252, 251]),
        ] {
            let mut out = Vec::new();
            Plane::new(&data, 6, (5, 3), size).unwrap().average_into(&mut out);
            assert_eq!(out, expected);
        }
    }

    #[test]
    fn converts_direct_and_scaled_alpha_into_the_reply() {
        let image = |y| client_vp9::Picture {
            width: 2, height: 2, strides: [2, 1, 1], planes: [y, vec![128], vec![128]], is_bt709: false, is_full_range: false,
        };
        let colour = image(vec![16, 81, 145, 235]);
        let alpha = image(vec![255, 128, 0, 255]);
        let mut out = Vec::new();
        convert(&colour, Some(&alpha), (2, 2), &mut out).unwrap();
        convert(&colour, Some(&alpha), (1, 1), &mut out).unwrap();
        assert_eq!(out, [0, 0, 0, 255, 38, 38, 38, 128, 0, 0, 0, 0, 255, 255, 255, 255, 75, 75, 75, 159]);
    }
}
