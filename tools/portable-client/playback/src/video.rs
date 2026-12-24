use crate::{edits::edited, pictures::fit, store::Store};
use openh264::{
    OpenH264API,
    decoder::{DecodedYUV, Decoder, DecoderConfig, Flush},
    formats::YUVSource,
};
use re_mp4::{Mp4, Sample, StsdBoxContent};
use std::{cmp::Reverse, collections::BinaryHeap, collections::VecDeque, ops::Range};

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
    visible: Range<i64>,
    times: BinaryHeap<Reverse<i64>>,
    ready: VecDeque<Frame>,
    shown: Option<u64>,
    y_scratch: PlaneScratch,
    uv_scratch: PlaneScratch,
}

#[derive(Default)]
pub(crate) struct PlaneScratch {
    dims: (usize, usize),
    columns: Vec<(usize, usize)>,
    pairs: Vec<(usize, usize)>,
    sums: Vec<u32>,
    line: Vec<u8>,
}

impl PlaneScratch {
    fn prepare(&mut self, width: usize, cols: usize, direct: bool, half: bool) {
        if direct {
            self.line.clear();
            return;
        }
        if !half {
            if self.dims != (width, cols) || self.columns.len() != cols {
                self.columns.clear();
                self.pairs.clear();
                let mut max_w = 0usize;
                for x in 0..cols {
                    let (left, right) = span(x, width, cols);
                    max_w = max_w.max(right - left);
                    self.columns.push((left, right));
                }
                if max_w <= 2 {
                    self.pairs.extend(self.columns.iter().map(|&(left, right)| (left, right - 1)));
                }
                self.dims = (width, cols);
            }
            if self.sums.len() < width {
                self.sums.resize(width, 0);
            }
        }
        if self.line.len() != cols {
            self.line.resize(cols, 0);
        }
    }
}

#[derive(Default)]
pub(crate) struct ConvertScratch {
    luma: PlaneScratch,
    mask: PlaneScratch,
    chroma_key: (usize, usize, usize, usize),
    chroma_cols: Vec<(usize, usize)>,
    chroma_u: Vec<u8>,
    chroma_v: Vec<u8>,
}

pub fn micros(units: i64, scale: u64) -> i64 {
    let value = i128::from(units) * 1_000_000 / i128::from(scale.max(1));
    value.clamp(i128::from(i64::MIN), i128::from(i64::MAX)) as i64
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

fn rewrite_avcc4_in_place(buf: &mut [u8]) -> usize {
    let len = buf.len();
    let mut pos = 0;
    while len - pos > 4 {
        let nal_len = u32::from_be_bytes([buf[pos], buf[pos + 1], buf[pos + 2], buf[pos + 3]]) as usize;
        buf[pos..pos + 4].copy_from_slice(&[0, 0, 0, 1]);
        pos += 4;
        let take = nal_len.min(len - pos);
        pos += take;
    }
    pos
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
            let track = edited(mp4, trak, &track.samples);
            let end = track.samples.iter().map(|sample| micros(sample.composition_timestamp.saturating_add_unsigned(sample.duration), sample.timescale)).max()?;
            return Some(Self {
                size: fit(avc.width.into(), avc.height.into(), edge),
                turn: turn([trak.tkhd.matrix.a, trak.tkhd.matrix.b, trak.tkhd.matrix.c, trak.tkhd.matrix.d]),
                is_hd: avc.height >= 720 || avc.width >= 1280,
                duration: end.clamp(0, track.visible.end) as u64,
                samples: track.samples,
                headers,
                prefix: usize::from(config.length_size_minus_one & 3) + 1,
                decoder: decoder()?,
                next: 0,
                sample: Vec::new(),
                unit: Vec::new(),
                queue: Queue {
                    interval: 1_000_000 / u64::from(fps.max(1)),
                    visible: track.visible,
                    times: BinaryHeap::new(),
                    ready: VecDeque::new(),
                    shown: None,
                    y_scratch: PlaneScratch::default(),
                    uv_scratch: PlaneScratch::default(),
                },
                flushed: false,
                failures: 0,
            });
        }
        None
    }

    fn time(&self, index: usize) -> i64 {
        micros(self.samples[index].composition_timestamp, self.samples[index].timescale)
    }

    fn seek(&mut self, time: u64) -> Option<()> {
        self.next = (0..self.samples.len()).rev().find(|&index| self.samples[index].is_sync && self.time(index) <= time as i64).unwrap_or(0);
        self.decoder = decoder()?;
        self.queue.times.clear();
        self.queue.ready.clear();
        self.queue.shown = None;
        self.flushed = false;
        Some(())
    }

    fn unit(&mut self, store: &Store) -> Option<(bool, usize)> {
        let sample = &self.samples[self.next];
        if sample.size > MAX_SAMPLE {
            self.unit.clear();
            return Some((false, 0));
        }
        let len = sample.size as usize;
        if self.prefix == 4 && !sample.is_sync {
            store.read_exact_into(sample.offset, len, &mut self.sample)?;
            let end = rewrite_avcc4_in_place(&mut self.sample[..len]);
            return Some((true, end));
        }
        let out = &mut self.unit;
        out.clear();
        store.read_exact_into(sample.offset, len, &mut self.sample)?;
        if sample.is_sync {
            out.extend_from_slice(&self.headers);
        }
        if self.prefix == 4 {
            let base = out.len();
            out.extend_from_slice(&self.sample[..len]);
            let end = rewrite_avcc4_in_place(&mut out[base..]);
            out.truncate(base + end);
            return Some((false, out.len()));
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
        Some((false, out.len()))
    }

    pub fn write_frames(&mut self, store: &Store, from: u64, mut batch: crate::Batch) -> Step {
        let count = batch.limit;
        let reached = self.queue.shown.unwrap_or(0);
        let behind = self.queue.ready.front().map_or(self.queue.shown.is_some_and(|shown| from < shown), |frame| from < frame.start);
        if (behind || from > reached + SKIP_AHEAD) && self.seek(from).is_none() {
            return Step::Failed;
        }
        while self.queue.ready.len() > 1 && self.queue.ready[1].start <= from {
            self.queue.ready.pop_front();
        }
        let take = self.queue.ready.len().min(count);
        for frame in self.queue.ready.drain(..take) {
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
            let Some((in_sample, unit_len)) = self.unit(store) else {
                if batch.count == 0 {
                    return Step::Missing;
                }
                return Step::Frames(batch.finish(false));
            };
            let time = self.time(self.next);
            self.queue.times.push(Reverse(time));
            self.next += 1;
            let bytes = if in_sample { &self.sample[..unit_len] } else { &self.unit[..unit_len] };
            match self.decoder.decode(bytes) {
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
        if !self.visible.contains(start) {
            return false;
        }
        let next = self.times.iter().map(|time| time.0).filter(|time| time > start).min().unwrap_or(start + 1);
        next > from as i64 && self.shown.is_none_or(|shown| *start as u64 + 2000 >= shown + self.interval)
    }

    fn keep(&mut self, picture: &DecodedYUV<'_>, size: (u32, u32), from: u64, batch: &mut crate::Batch) {
        let wanted = self.wanted(from);
        let Some(Reverse(start)) = self.times.pop() else { return };
        if !wanted {
            return;
        }
        let start = start as u64;
        let (width, height) = picture.dimensions();
        if width == 0 || height == 0 || width > MAX_EDGE || height > MAX_EDGE {
            return;
        }
        let (sy, su, sv) = picture.strides();
        let half = (width.div_ceil(2), height.div_ceil(2));
        let uv_size = halves(size);
        let y_data = picture.y();
        let u_data = picture.u();
        let v_data = picture.v();
        if !plane_valid(y_data, sy, (width, height))
            || !plane_valid(u_data, su, half)
            || !plane_valid(v_data, sv, half)
        {
            return;
        }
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
        if let Some(y) = Plane::with_scratch(y_data, sy, (width, height), size, &mut self.y_scratch) {
            y.average_into(out);
        }
        if let Some(u) = Plane::with_scratch(u_data, su, half, uv_size, &mut self.uv_scratch) {
            u.average_into(out);
        }
        if let Some(v) = Plane::with_scratch(v_data, sv, half, uv_size, &mut self.uv_scratch) {
            v.average_into(out);
        }
    }
}

fn plane_valid(data: &[u8], stride: usize, (width, height): (usize, usize)) -> bool {
    height > 0 && data.get((height - 1) * stride..(height - 1) * stride + width).is_some()
}

fn span(at: usize, from: usize, to: usize) -> (usize, usize) {
    let first = at * from / to;
    (first, ((at + 1) * from / to).max(first + 1))
}

struct Plane<'a, 's> {
    data: &'a [u8],
    stride: usize,
    width: usize,
    height: usize,
    cols: usize,
    rows: usize,
    direct: bool,
    half: bool,
    scratch: &'s mut PlaneScratch,
}

impl<'a, 's> Plane<'a, 's> {
    fn with_scratch(
        data: &'a [u8],
        stride: usize,
        (width, height): (usize, usize),
        size: (u32, u32),
        scratch: &'s mut PlaneScratch,
    ) -> Option<Self> {
        let (cols, rows) = (size.0 as usize, size.1 as usize);
        if !plane_valid(data, stride, (width, height)) {
            return None;
        }
        let direct = (width, height) == (cols, rows);
        let half = (width, height) == (cols * 2, rows * 2);
        scratch.prepare(width, cols, direct, half);
        Some(Self { data, stride, width, height, cols, rows, direct, half, scratch })
    }

    fn write_row(&mut self, at: usize, dst_row: &mut [u8]) {
        if self.direct {
            let start = at * self.stride;
            dst_row.copy_from_slice(&self.data[start..start + self.width]);
            return;
        }
        if self.half {
            let start = at * 2 * self.stride;
            let r0 = &self.data[start..start + self.width];
            let r1 = &self.data[start + self.stride..start + self.stride + self.width];
            let (dst_chunks, dst_tail) = dst_row.as_chunks_mut::<8>();
            let (a_chunks, a_tail) = r0.as_chunks::<16>();
            let (b_chunks, b_tail) = r1.as_chunks::<16>();
            for ((dst, a), b) in dst_chunks.iter_mut().zip(a_chunks).zip(b_chunks) {
                for i in 0..8 {
                    let s = u16::from(a[i * 2]) + u16::from(a[i * 2 + 1]) + u16::from(b[i * 2]) + u16::from(b[i * 2 + 1]);
                    dst[i] = (s >> 2) as u8;
                }
            }
            for ((dst, a), b) in dst_tail.iter_mut().zip(a_tail.as_chunks::<2>().0).zip(b_tail.as_chunks::<2>().0) {
                *dst = ((u16::from(a[0]) + u16::from(a[1]) + u16::from(b[0]) + u16::from(b[1])) >> 2) as u8;
            }
            return;
        }
        let (top, bottom) = span(at, self.height, self.rows);
        let h = bottom - top;
        if !self.scratch.pairs.is_empty() {
            if h == 1 {
                let row = &self.data[top * self.stride..top * self.stride + self.width];
                for (dst, &(a, b)) in dst_row.iter_mut().zip(&self.scratch.pairs) {
                    *dst = ((u16::from(row[a]) + u16::from(row[b])) >> 1) as u8;
                }
                return;
            }
            if h == 2 {
                let r0 = &self.data[top * self.stride..top * self.stride + self.width];
                let r1 = &self.data[(top + 1) * self.stride..(top + 1) * self.stride + self.width];
                for (dst, &(a, b)) in dst_row.iter_mut().zip(&self.scratch.pairs) {
                    let s = u16::from(r0[a]) + u16::from(r0[b]) + u16::from(r1[a]) + u16::from(r1[b]);
                    *dst = (s >> 2) as u8;
                }
                return;
            }
            let d = (2 * h) as u32;
            if d <= 4096 {
                let sums = &mut self.scratch.sums[..self.width];
                let first = top * self.stride;
                for (sum, &byte) in sums.iter_mut().zip(&self.data[first..first + self.width]) {
                    *sum = u32::from(byte);
                }
                for y in top + 1..bottom {
                    let start = y * self.stride;
                    for (sum, &byte) in sums.iter_mut().zip(&self.data[start..start + self.width]) {
                        *sum += u32::from(byte);
                    }
                }
                let r = ((1u64 << 32) + u64::from(d) - 1) / u64::from(d);
                for (dst, &(a, b)) in dst_row.iter_mut().zip(&self.scratch.pairs) {
                    *dst = ((u64::from(sums[a] + sums[b]) * r) >> 32) as u8;
                }
                return;
            }
        }
        let min_w = (self.width / self.cols).max(1);
        let d0 = (min_w * h) as u32;
        let d1 = ((min_w + 1) * h) as u32;
        if h == 1 && d1 <= 4096 {
            let row = &self.data[top * self.stride..top * self.stride + self.width];
            let r0 = ((1u64 << 32) + u64::from(d0) - 1) / u64::from(d0);
            let r1 = ((1u64 << 32) + u64::from(d1) - 1) / u64::from(d1);
            for (dst, &(left, right)) in dst_row.iter_mut().zip(&self.scratch.columns) {
                let w = right - left;
                let sum = match w {
                    1 => u32::from(row[left]),
                    2 => u32::from(row[left]) + u32::from(row[left + 1]),
                    _ => row[left..right].iter().map(|&b| u32::from(b)).sum::<u32>(),
                };
                *dst = if w == 1 {
                    sum as u8
                } else if w == min_w {
                    ((u64::from(sum) * r0) >> 32) as u8
                } else if w == min_w + 1 {
                    ((u64::from(sum) * r1) >> 32) as u8
                } else {
                    (sum / w as u32) as u8
                };
            }
        } else {
            let sums = &mut self.scratch.sums[..self.width];
            let first = top * self.stride;
            for (sum, &byte) in sums.iter_mut().zip(&self.data[first..first + self.width]) {
                *sum = u32::from(byte);
            }
            for y in top + 1..bottom {
                let start = y * self.stride;
                for (sum, &byte) in sums.iter_mut().zip(&self.data[start..start + self.width]) {
                    *sum += u32::from(byte);
                }
            }
            if d1 <= 4096 {
                let r0 = ((1u64 << 32) + u64::from(d0) - 1) / u64::from(d0);
                let r1 = ((1u64 << 32) + u64::from(d1) - 1) / u64::from(d1);
                for (dst, &(left, right)) in dst_row.iter_mut().zip(&self.scratch.columns) {
                    let w = right - left;
                    let sum = match w {
                        1 => sums[left],
                        2 => sums[left] + sums[left + 1],
                        _ => sums[left..right].iter().sum::<u32>(),
                    };
                    *dst = if w == min_w {
                        ((u64::from(sum) * r0) >> 32) as u8
                    } else if w == min_w + 1 {
                        ((u64::from(sum) * r1) >> 32) as u8
                    } else {
                        (sum / (w * h) as u32) as u8
                    };
                }
            } else {
                for (dst, &(left, right)) in dst_row.iter_mut().zip(&self.scratch.columns) {
                    let sum = sums[left..right].iter().sum::<u32>();
                    *dst = (sum / ((right - left) * h) as u32) as u8;
                }
            }
        }
    }

    fn row(&mut self, at: usize) -> &[u8] {
        if self.direct {
            let start = at * self.stride;
            return &self.data[start..start + self.width];
        }
        let mut line = std::mem::take(&mut self.scratch.line);
        self.write_row(at, &mut line);
        self.scratch.line = line;
        &self.scratch.line
    }

    fn average_into(mut self, out: &mut Vec<u8>) {
        if self.direct && self.stride == self.width {
            out.extend_from_slice(&self.data[..self.width * self.height]);
        } else {
            let offset = out.len();
            out.resize(offset + self.rows * self.cols, 0);
            for (y, dst_row) in out[offset..].chunks_exact_mut(self.cols).enumerate() {
                self.write_row(y, dst_row);
            }
        }
    }
}

#[inline(always)]
fn yuv_opaque_u32<const SCALE: i32>(y: u8, r: i32, g: i32, b: i32) -> [u8; 4] {
    let base = SCALE * i32::from(y);
    let r = ((r + base) >> 8).clamp(0, 255) as u32;
    let g = ((g + base) >> 8).clamp(0, 255) as u32;
    let b = ((b + base) >> 8).clamp(0, 255) as u32;
    (r | (g << 8) | (b << 16) | 0xff00_0000).to_le_bytes()
}

#[inline(always)]
fn yuv_premultiplied_folded<const SCALE: i32>(y: u8, r: i32, g: i32, b: i32, a: u8) -> [u8; 4] {
    if a == 0 {
        return [0; 4];
    }
    let base = SCALE * i32::from(y);
    let r = ((r + base) >> 8).clamp(0, 255) as u32;
    let g = ((g + base) >> 8).clamp(0, 255) as u32;
    let b = ((b + base) >> 8).clamp(0, 255) as u32;
    let word = r | (g << 8) | (b << 16) | (u32::from(a) << 24);
    if a == 255 { word.to_le_bytes() } else { crate::pictures::premultiply_word(word).to_le_bytes() }
}

#[inline(never)]
fn convert_direct_opaque_span<
    const FLOOR: i32,
    const SCALE: i32,
    const RED: i32,
    const GREEN_U: i32,
    const GREEN_V: i32,
    const BLUE: i32,
>(
    line: &mut [[u8; 4]],
    y_row: &[u8],
    u_row: &[u8],
    v_row: &[u8],
) {
    let c_r = 128 - SCALE * FLOOR - 128 * RED;
    let c_g = 128 - SCALE * FLOOR + 128 * (GREEN_U + GREEN_V);
    let c_b = 128 - SCALE * FLOOR - 128 * BLUE;
    let (pairs, _) = line.as_chunks_mut::<2>();
    let (y_pairs, _) = y_row.as_chunks::<2>();
    for (((pair, &[y0, y1]), &ub), &vb) in pairs.iter_mut().zip(y_pairs).zip(u_row).zip(v_row) {
        let ub = i32::from(ub);
        let vb = i32::from(vb);
        let r = RED * vb + c_r;
        let g = -GREEN_U * ub - GREEN_V * vb + c_g;
        let b = BLUE * ub + c_b;
        pair[0] = yuv_opaque_u32::<SCALE>(y0, r, g, b);
        pair[1] = yuv_opaque_u32::<SCALE>(y1, r, g, b);
    }
}

#[inline(never)]
fn convert_scaled_opaque_span<
    const FLOOR: i32,
    const SCALE: i32,
    const RED: i32,
    const GREEN_U: i32,
    const GREEN_V: i32,
    const BLUE: i32,
>(
    line: &mut [[u8; 4]],
    y_row: &[u8],
    chroma_u: &[u8],
    chroma_v: &[u8],
) {
    let c_r = 128 - SCALE * FLOOR - 128 * RED;
    let c_g = 128 - SCALE * FLOOR + 128 * (GREEN_U + GREEN_V);
    let c_b = 128 - SCALE * FLOOR - 128 * BLUE;
    for (((dst, &yv), &ub), &vb) in line.iter_mut().zip(y_row).zip(chroma_u).zip(chroma_v) {
        let ub = i32::from(ub);
        let vb = i32::from(vb);
        let r = RED * vb + c_r;
        let g = -GREEN_U * ub - GREEN_V * vb + c_g;
        let b = BLUE * ub + c_b;
        *dst = yuv_opaque_u32::<SCALE>(yv, r, g, b);
    }
}

fn convert_rows<
    const FLOOR: i32,
    const SCALE: i32,
    const RED: i32,
    const GREEN_U: i32,
    const GREEN_V: i32,
    const BLUE: i32,
>(
    colour: &client_vp9::Picture,
    alpha: Option<&client_vp9::Picture>,
    size: (u32, u32),
    out: &mut Vec<u8>,
    scratch: &mut ConvertScratch,
) -> Option<()> {
    let (width, height) = (colour.width, colour.height);
    let [sy, su, sv] = colour.strides;
    let [y, u, v] = &colour.planes;
    let mut luma = Plane::with_scratch(y, sy, (width, height), size, &mut scratch.luma)?;
    let mut mask = match alpha {
        Some(a) => Some(Plane::with_scratch(&a.planes[0], a.strides[0], (a.width, a.height), size, &mut scratch.mask)?),
        None => None,
    };
    let (cols, rows) = (luma.cols, luma.rows);
    let direct = (width, height) == (cols, rows);
    let middle = |at, from, to| {
        let (first, end) = span(at, from, to);
        (first + end) / 4
    };
    let last = middle(rows - 1, height, rows);
    let end = middle(cols - 1, width, cols);
    let u_max = end.min(su - 1);
    let v_max = end.min(sv - 1);
    u.get(last * su + u_max)?;
    v.get(last * sv + v_max)?;
    if !direct {
        let chroma_key = (width, cols, u_max, v_max);
        if scratch.chroma_key != chroma_key || scratch.chroma_cols.len() != cols {
            scratch.chroma_cols.clear();
            scratch.chroma_cols.extend((0..cols).map(|x| {
                let at = middle(x, width, cols);
                (at.min(u_max), at.min(v_max))
            }));
            scratch.chroma_key = chroma_key;
        }
        if scratch.chroma_u.len() != cols {
            scratch.chroma_u.resize(cols, 0);
            scratch.chroma_v.resize(cols, 0);
        }
    }
    let columns = &scratch.chroma_cols;
    let chroma_u = &mut scratch.chroma_u[..];
    let chroma_v = &mut scratch.chroma_v[..];
    let c_r = 128 - SCALE * FLOOR - 128 * RED;
    let c_g = 128 - SCALE * FLOOR + 128 * (GREEN_U + GREEN_V);
    let c_b = 128 - SCALE * FLOOR - 128 * BLUE;
    let mut prev_mid = usize::MAX;
    let offset = out.len();
    out.resize(offset + rows * cols * 4, 0);
    for (row, line) in out[offset..].as_chunks_mut::<4>().0.chunks_exact_mut(cols).enumerate() {
        let y_row = luma.row(row);
        let alpha_row = mask.as_mut().map(|a| a.row(row));
        let mid = if direct { row / 2 } else { middle(row, height, rows) };
        let u_row = &u[mid * su..=mid * su + u_max];
        let v_row = &v[mid * sv..=mid * sv + v_max];
        if direct {
            let pair_count = cols / 2;
            if let Some(alpha_row) = alpha_row {
                if u_row.len() >= pair_count && v_row.len() >= pair_count {
                    let (a16, a_tail) = alpha_row.as_chunks::<16>();
                    let mut block = 0;
                    while block < a16.len() {
                        let a_bits = u128::from_ne_bytes(a16[block]);
                        if a_bits == 0 {
                            block += 1;
                            continue;
                        }
                        if a_bits == u128::MAX {
                            let start = block;
                            block += 1;
                            while block < a16.len() && u128::from_ne_bytes(a16[block]) == u128::MAX {
                                block += 1;
                            }
                            convert_direct_opaque_span::<FLOOR, SCALE, RED, GREEN_U, GREEN_V, BLUE>(
                                &mut line[start * 16..block * 16],
                                &y_row[start * 16..block * 16],
                                &u_row[start * 8..block * 8],
                                &v_row[start * 8..block * 8],
                            );
                            continue;
                        }
                        let px = block * 16;
                        let ch = block * 8;
                        let as_ = &a16[block];
                        for i in 0..8 {
                            let a0 = as_[i * 2];
                            let a1 = as_[i * 2 + 1];
                            if (a0 | a1) == 0 {
                                continue;
                            }
                            let ub = i32::from(u_row[ch + i]);
                            let vb = i32::from(v_row[ch + i]);
                            let r = RED * vb + c_r;
                            let g = -GREEN_U * ub - GREEN_V * vb + c_g;
                            let b = BLUE * ub + c_b;
                            if (a0 & a1) == 255 {
                                line[px + i * 2] = yuv_opaque_u32::<SCALE>(y_row[px + i * 2], r, g, b);
                                line[px + i * 2 + 1] = yuv_opaque_u32::<SCALE>(y_row[px + i * 2 + 1], r, g, b);
                            } else {
                                line[px + i * 2] = yuv_premultiplied_folded::<SCALE>(y_row[px + i * 2], r, g, b, a0);
                                line[px + i * 2 + 1] =
                                    yuv_premultiplied_folded::<SCALE>(y_row[px + i * 2 + 1], r, g, b, a1);
                            }
                        }
                        block += 1;
                    }
                    let tail_px = a16.len() * 16;
                    let tail_chroma = a16.len() * 8;
                    let (pairs, rem) = line[tail_px..].as_chunks_mut::<2>();
                    let (y_pairs, y_rem) = y_row[tail_px..].as_chunks::<2>();
                    let (a_pairs, a_rem) = a_tail.as_chunks::<2>();
                    for ((((pair, &[y0, y1]), &[a0, a1]), &ub), &vb) in
                        pairs.iter_mut().zip(y_pairs).zip(a_pairs).zip(&u_row[tail_chroma..]).zip(&v_row[tail_chroma..])
                    {
                        if (a0 | a1) == 0 {
                            continue;
                        }
                        let ub = i32::from(ub);
                        let vb = i32::from(vb);
                        let r = RED * vb + c_r;
                        let g = -GREEN_U * ub - GREEN_V * vb + c_g;
                        let b = BLUE * ub + c_b;
                        if (a0 & a1) == 255 {
                            pair[0] = yuv_opaque_u32::<SCALE>(y0, r, g, b);
                            pair[1] = yuv_opaque_u32::<SCALE>(y1, r, g, b);
                        } else {
                            pair[0] = yuv_premultiplied_folded::<SCALE>(y0, r, g, b, a0);
                            pair[1] = yuv_premultiplied_folded::<SCALE>(y1, r, g, b, a1);
                        }
                    }
                    if let (Some(dst), Some(&y0), Some(&a0)) = (rem.first_mut(), y_rem.first(), a_rem.first())
                        && a0 != 0
                    {
                        let ub = i32::from(u_row[pair_count.min(u_max)]);
                        let vb = i32::from(v_row[pair_count.min(v_max)]);
                        let r = RED * vb + c_r;
                        let g = -GREEN_U * ub - GREEN_V * vb + c_g;
                        let b = BLUE * ub + c_b;
                        *dst = yuv_premultiplied_folded::<SCALE>(y0, r, g, b, a0);
                    }
                } else {
                    let (pairs, rem) = line.as_chunks_mut::<2>();
                    let (y_pairs, y_rem) = y_row.as_chunks::<2>();
                    let (a_pairs, a_rem) = alpha_row.as_chunks::<2>();
                    for (i, ((pair, &[y0, y1]), &[a0, a1])) in pairs.iter_mut().zip(y_pairs).zip(a_pairs).enumerate() {
                        if (a0 | a1) == 0 {
                            continue;
                        }
                        let ub = i32::from(u_row[i.min(u_max)]);
                        let vb = i32::from(v_row[i.min(v_max)]);
                        let r = RED * vb + c_r;
                        let g = -GREEN_U * ub - GREEN_V * vb + c_g;
                        let b = BLUE * ub + c_b;
                        pair[0] = yuv_premultiplied_folded::<SCALE>(y0, r, g, b, a0);
                        pair[1] = yuv_premultiplied_folded::<SCALE>(y1, r, g, b, a1);
                    }
                    if let (Some(dst), Some(&y0), Some(&a0)) = (rem.first_mut(), y_rem.first(), a_rem.first())
                        && a0 != 0
                    {
                        let ub = i32::from(u_row[pair_count.min(u_max)]);
                        let vb = i32::from(v_row[pair_count.min(v_max)]);
                        let r = RED * vb + c_r;
                        let g = -GREEN_U * ub - GREEN_V * vb + c_g;
                        let b = BLUE * ub + c_b;
                        *dst = yuv_premultiplied_folded::<SCALE>(y0, r, g, b, a0);
                    }
                }
            } else {
                let (even, rem) = line.split_at_mut(pair_count * 2);
                let (y_even, y_rem) = y_row.split_at(pair_count * 2);
                if u_row.len() >= pair_count && v_row.len() >= pair_count {
                    convert_direct_opaque_span::<FLOOR, SCALE, RED, GREEN_U, GREEN_V, BLUE>(
                        even,
                        y_even,
                        &u_row[..pair_count],
                        &v_row[..pair_count],
                    );
                } else {
                    let (pairs, _) = even.as_chunks_mut::<2>();
                    let (y_pairs, _) = y_even.as_chunks::<2>();
                    for (i, (pair, &[y0, y1])) in pairs.iter_mut().zip(y_pairs).enumerate() {
                        let ub = i32::from(u_row[i.min(u_max)]);
                        let vb = i32::from(v_row[i.min(v_max)]);
                        let r = RED * vb + c_r;
                        let g = -GREEN_U * ub - GREEN_V * vb + c_g;
                        let b = BLUE * ub + c_b;
                        pair[0] = yuv_opaque_u32::<SCALE>(y0, r, g, b);
                        pair[1] = yuv_opaque_u32::<SCALE>(y1, r, g, b);
                    }
                }
                if let (Some(dst), Some(&y0)) = (rem.first_mut(), y_rem.first()) {
                    let ub = i32::from(u_row[pair_count.min(u_max)]);
                    let vb = i32::from(v_row[pair_count.min(v_max)]);
                    let r = RED * vb + c_r;
                    let g = -GREEN_U * ub - GREEN_V * vb + c_g;
                    let b = BLUE * ub + c_b;
                    *dst = yuv_opaque_u32::<SCALE>(y0, r, g, b);
                }
            }
        } else {
            if let Some(alpha_row) = alpha_row
                && alpha_row.iter().all(|&a| a == 0)
            {
                continue;
            }
            if mid != prev_mid {
                for ((&(ux, vx), u_dst), v_dst) in columns.iter().zip(chroma_u.iter_mut()).zip(chroma_v.iter_mut()) {
                    *u_dst = u_row[ux];
                    *v_dst = v_row[vx];
                }
                prev_mid = mid;
            }
            if let Some(alpha_row) = alpha_row {
                let (a16, a_tail) = alpha_row.as_chunks::<16>();
                let mut block = 0;
                while block < a16.len() {
                    let a_bits = u128::from_ne_bytes(a16[block]);
                    if a_bits == 0 {
                        block += 1;
                        continue;
                    }
                    if a_bits == u128::MAX {
                        let start = block;
                        block += 1;
                        while block < a16.len() && u128::from_ne_bytes(a16[block]) == u128::MAX {
                            block += 1;
                        }
                        convert_scaled_opaque_span::<FLOOR, SCALE, RED, GREEN_U, GREEN_V, BLUE>(
                            &mut line[start * 16..block * 16],
                            &y_row[start * 16..block * 16],
                            &chroma_u[start * 16..block * 16],
                            &chroma_v[start * 16..block * 16],
                        );
                        continue;
                    }
                    let px = block * 16;
                    let as_ = &a16[block];
                    for i in 0..16 {
                        let a = as_[i];
                        if a != 0 {
                            let ub = i32::from(chroma_u[px + i]);
                            let vb = i32::from(chroma_v[px + i]);
                            let r = RED * vb + c_r;
                            let g = -GREEN_U * ub - GREEN_V * vb + c_g;
                            let b = BLUE * ub + c_b;
                            line[px + i] = yuv_premultiplied_folded::<SCALE>(y_row[px + i], r, g, b, a);
                        }
                    }
                    block += 1;
                }
                let tail_px = a16.len() * 16;
                for ((((dst, &yv), &a), &ub), &vb) in line[tail_px..]
                    .iter_mut()
                    .zip(&y_row[tail_px..])
                    .zip(a_tail)
                    .zip(&chroma_u[tail_px..])
                    .zip(&chroma_v[tail_px..])
                {
                    if a != 0 {
                        let ub = i32::from(ub);
                        let vb = i32::from(vb);
                        let r = RED * vb + c_r;
                        let g = -GREEN_U * ub - GREEN_V * vb + c_g;
                        let b = BLUE * ub + c_b;
                        *dst = yuv_premultiplied_folded::<SCALE>(yv, r, g, b, a);
                    }
                }
            } else {
                convert_scaled_opaque_span::<FLOOR, SCALE, RED, GREEN_U, GREEN_V, BLUE>(
                    line,
                    y_row,
                    chroma_u,
                    chroma_v,
                );
            }
        }
    }
    Some(())
}

pub(crate) fn convert_with_scratch(
    colour: &client_vp9::Picture,
    alpha: Option<&client_vp9::Picture>,
    size: (u32, u32),
    out: &mut Vec<u8>,
    scratch: &mut ConvertScratch,
) -> Option<()> {
    match (colour.is_bt709, colour.is_full_range) {
        (false, false) => convert_rows::<16, 298, 409, 100, 208, 516>(colour, alpha, size, out, scratch),
        (true, false) => convert_rows::<16, 298, 459, 55, 136, 541>(colour, alpha, size, out, scratch),
        (false, true) => convert_rows::<0, 256, 359, 88, 183, 454>(colour, alpha, size, out, scratch),
        (true, true) => convert_rows::<0, 256, 403, 48, 120, 475>(colour, alpha, size, out, scratch),
    }
}

#[cfg(test)]
pub fn convert(colour: &client_vp9::Picture, alpha: Option<&client_vp9::Picture>, size: (u32, u32), out: &mut Vec<u8>) -> Option<()> {
    convert_with_scratch(colour, alpha, size, out, &mut ConvertScratch::default())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn averages_padded_rows_without_intermediate_rounding() {
        let data = [0, 1, 2, 3, 4, 99, 1, 2, 3, 4, 5, 99, 255, 254, 253, 252, 251];
        let mut scratch = PlaneScratch::default();
        for (size, expected) in [
            ((2, 2), &[0, 3, 128, 128][..]),
            ((1, 1), &[86]),
            ((5, 3), &[0, 1, 2, 3, 4, 1, 2, 3, 4, 5, 255, 254, 253, 252, 251]),
        ] {
            let mut out = Vec::new();
            Plane::with_scratch(&data, 6, (5, 3), size, &mut scratch).unwrap().average_into(&mut out);
            assert_eq!(out, expected);
        }
    }

    #[test]
    fn rewrite_avcc4_in_place_matches_copying_conversion() {
        fn avcc_reference(src: &[u8]) -> Vec<u8> {
            let mut out = Vec::new();
            let mut rest = src;
            while rest.len() > 4 {
                let length = rest[..4].iter().fold(0usize, |sum, byte| sum << 8 | usize::from(*byte));
                rest = &rest[4..];
                let unit = &rest[..length.min(rest.len())];
                out.extend_from_slice(&[0, 0, 0, 1]);
                out.extend_from_slice(unit);
                rest = &rest[unit.len()..];
            }
            out
        }

        let cases: &[&[u8]] = &[
            &[],
            &[1, 2, 3],
            &[0, 0, 0, 1],
            &[0, 0, 0, 3, 0x65, 0x88, 0x99],
            &[0, 0, 0, 2, 0x41, 0x9a, 0, 0, 0, 4, 1, 2, 3, 4],
            &[0, 0, 0, 2, 0x41, 0x9a, 0xff, 0xee],
            &[0, 0, 0, 10, 0x41, 0x9a, 0x01],
        ];
        for case in cases {
            let expected = avcc_reference(case);
            let mut buf = case.to_vec();
            let end = rewrite_avcc4_in_place(&mut buf);
            assert_eq!(&buf[..end], expected.as_slice());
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
        let mut scratch = ConvertScratch::default();
        convert_with_scratch(&colour, Some(&alpha), (2, 2), &mut out, &mut scratch).unwrap();
        convert_with_scratch(&colour, Some(&alpha), (1, 1), &mut out, &mut scratch).unwrap();
        assert_eq!(out, [0, 0, 0, 255, 38, 38, 38, 128, 0, 0, 0, 0, 255, 255, 255, 255, 75, 75, 75, 159]);
    }

    #[test]
    fn plane_reciprocal_division_matches_exact_quotient_for_all_divisors() {
        for d in 1u32..=4096 {
            let r = ((1u64 << 32) + u64::from(d) - 1) / u64::from(d);
            for q in 0u32..=255 {
                let lo = q * d;
                assert_eq!(((u64::from(lo) * r) >> 32) as u8, (lo / d) as u8);
                if q < 255 {
                    let hi = lo + d - 1;
                    assert_eq!(((u64::from(hi) * r) >> 32) as u8, (hi / d) as u8);
                }
            }
        }
    }

    fn convert_reference(colour: &client_vp9::Picture, alpha: Option<&client_vp9::Picture>, size: (u32, u32)) -> Vec<u8> {
        let (width, height) = (colour.width, colour.height);
        let [sy, su, sv] = colour.strides;
        let [y, u, v] = &colour.planes;
        let mut luma_scratch = PlaneScratch::default();
        let mut mask_scratch = PlaneScratch::default();
        let mut luma = Plane::with_scratch(y, sy, (width, height), size, &mut luma_scratch).unwrap();
        let mut mask = alpha.map(|a| Plane::with_scratch(&a.planes[0], a.strides[0], (a.width, a.height), size, &mut mask_scratch).unwrap());
        let (cols, rows) = (luma.cols, luma.rows);
        let direct = (width, height) == (cols, rows);
        let middle = |at, from, to| {
            let (first, end) = span(at, from, to);
            (first + end) / 4
        };
        let (floor, scale, red, green_u, green_v, blue) = match (colour.is_bt709, colour.is_full_range) {
            (false, false) => (16, 298, 409, 100, 208, 516),
            (true, false) => (16, 298, 459, 55, 136, 541),
            (false, true) => (0, 256, 359, 88, 183, 454),
            (true, true) => (0, 256, 403, 48, 120, 475),
        };
        let mut out = Vec::with_capacity(rows * cols * 4);
        for row in 0..rows {
            let y_row = luma.row(row);
            let a_row = mask.as_mut().map(|m| m.row(row));
            let mid = if direct { row / 2 } else { middle(row, height, rows) };
            for x in 0..cols {
                let cx = if direct { x / 2 } else { middle(x, width, cols) };
                let cb = i32::from(u[mid * su + cx.min(su - 1)]) - 128;
                let cr = i32::from(v[mid * sv + cx.min(sv - 1)]) - 128;
                let a = a_row.map_or(255, |line| line[x]);
                if a == 0 {
                    out.extend_from_slice(&[0; 4]);
                    continue;
                }
                let base = scale * (i32::from(y_row[x]) - floor) + 128;
                let r = ((red * cr + base) >> 8).clamp(0, 255) as u8;
                let g = ((-green_u * cb - green_v * cr + base) >> 8).clamp(0, 255) as u8;
                let b = ((blue * cb + base) >> 8).clamp(0, 255) as u8;
                let rgba = [r, g, b, a];
                let pixel = if a == 255 { rgba } else { crate::pictures::premultiply_word(u32::from_le_bytes(rgba)).to_le_bytes() };
                out.extend_from_slice(&pixel);
            }
        }
        out
    }

    #[test]
    fn convert_matches_reference_across_matrices_modes_and_strides() {
        let mut state = 0x2468_ace1u32;
        let mut next = || {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            (state >> 24) as u8
        };
        for &(w, h, sy, su, sv, dst) in &[
            (19usize, 13usize, 24usize, 12usize, 12usize, (19u32, 13u32)),
            (16, 12, 16, 8, 8, (16, 12)),
            (17, 11, 17, 7, 9, (17, 11)),
            (37, 29, 40, 20, 20, (19, 15)),
            (32, 24, 32, 16, 16, (16, 12)),
        ] {
            let y: Vec<u8> = (0..h * sy).map(|_| next()).collect();
            let ch = h.div_ceil(2);
            let u: Vec<u8> = (0..ch * su).map(|_| next()).collect();
            let v: Vec<u8> = (0..ch * sv).map(|_| next()).collect();
            let a_plane: Vec<u8> = (0..h * sy)
                .map(|i| match i % 5 {
                    0 => 0,
                    1 => 255,
                    _ => next(),
                })
                .collect();
            for &(is_bt709, is_full_range) in &[(false, false), (true, false), (false, true), (true, true)] {
                let colour = client_vp9::Picture {
                    width: w, height: h, strides: [sy, su, sv], planes: [y.clone(), u.clone(), v.clone()], is_bt709, is_full_range,
                };
                let alpha = client_vp9::Picture {
                    width: w, height: h, strides: [sy, su, sv], planes: [a_plane.clone(), vec![128], vec![128]], is_bt709, is_full_range,
                };
                for mask in [None, Some(&alpha)] {
                    let mut got = Vec::new();
                    convert(&colour, mask, dst, &mut got).unwrap();
                    assert_eq!(got, convert_reference(&colour, mask, dst));
                }
            }
        }
    }

    #[test]
    fn convert_block_fast_paths_match_reference() {
        let mut state = 0x9e37_79b9u32;
        let mut next = || {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            (state >> 24) as u8
        };
        for &(w, h, sy, su, sv, dst) in &[
            (65usize, 18usize, 72usize, 36usize, 36usize, (65u32, 18u32)),
            (64, 16, 64, 32, 32, (64, 16)),
            (96, 36, 96, 48, 48, (51, 20)),
            (96, 36, 104, 52, 52, (64, 24)),
        ] {
            let y: Vec<u8> = (0..h * sy).map(|_| next()).collect();
            let ch = h.div_ceil(2);
            let u: Vec<u8> = (0..ch * su).map(|_| next()).collect();
            let v: Vec<u8> = (0..ch * sv).map(|_| next()).collect();
            let mut a_plane = vec![0u8; h * sy];
            for row in 0..h {
                for col in 0..w {
                    a_plane[row * sy + col] = match row % 5 {
                        0 => 0,
                        1 => 255,
                        2 => if col < 32 { 0 } else { 255 },
                        3 => if col < 16 { 255 } else if col < 32 { 0 } else { next() },
                        _ => next(),
                    };
                }
            }
            for &(is_bt709, is_full_range) in &[(false, false), (true, false), (false, true), (true, true)] {
                let colour = client_vp9::Picture {
                    width: w, height: h, strides: [sy, su, sv], planes: [y.clone(), u.clone(), v.clone()], is_bt709, is_full_range,
                };
                let alpha = client_vp9::Picture {
                    width: w, height: h, strides: [sy, su, sv], planes: [a_plane.clone(), vec![128], vec![128]], is_bt709, is_full_range,
                };
                for mask in [None, Some(&alpha)] {
                    let mut got = Vec::new();
                    convert(&colour, mask, dst, &mut got).unwrap();
                    assert_eq!(got, convert_reference(&colour, mask, dst));
                }
            }
        }
    }

    #[test]
    fn plane_downscaling_matches_exact_box_average_across_scales() {
        fn exact_box(data: &[u8], stride: usize, width: usize, height: usize, dst: (u32, u32)) -> Vec<u8> {
            let (cols, rows) = (dst.0 as usize, dst.1 as usize);
            let mut out = Vec::with_capacity(cols * rows);
            for y in 0..rows {
                let (top, bottom) = span(y, height, rows);
                for x in 0..cols {
                    let (left, right) = span(x, width, cols);
                    let mut sum = 0u32;
                    for sy in top..bottom {
                        for sx in left..right {
                            sum += u32::from(data[sy * stride + sx]);
                        }
                    }
                    out.push((sum / ((right - left) * (bottom - top)) as u32) as u8);
                }
            }
            out
        }

        let mut state = 0x1357_9bdfu32;
        let mut next = || {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            (state >> 24) as u8
        };
        let mut scratch = PlaneScratch::default();
        for &(w, h, stride, dst) in &[
            (64usize, 48usize, 64usize, (32u32, 24u32)),
            (66, 48, 72, (33, 24)),
            (96, 54, 104, (64, 36)),
            (96, 54, 96, (80, 45)),
            (73, 59, 80, (47, 17)),
            (73, 59, 80, (19, 13)),
            (37, 29, 40, (37, 29)),
        ] {
            let data: Vec<u8> = (0..h * stride).map(|_| next()).collect();
            let mut got = Vec::new();
            Plane::with_scratch(&data, stride, (w, h), dst, &mut scratch).unwrap().average_into(&mut got);
            assert_eq!(got, exact_box(&data, stride, w, h, dst), "mismatch {w}x{h} -> {dst:?}");
        }
    }

    #[test]
    fn micros_saturates_extreme_durations() {
        assert_eq!(micros(i64::MAX, 1), i64::MAX);
        assert_eq!(micros(i64::MAX, 1000), i64::MAX);
        assert_eq!(micros(i64::MIN, 1), i64::MIN);
        assert_eq!(micros(1_000, 1_000), 1_000_000);
        assert_eq!(micros(0, 0), 0);
    }

    #[test]
    fn buffered_ready_frames_are_not_dropped_when_ready_exceeds_count() {
        let data = include_bytes!("../tests/media/tone.mp4");
        let store = Store::new(data.len() as u64);
        store.provide(0, data);
        let mp4 = Mp4::read(crate::store::Reader::new(&store), store.size()).unwrap();
        let mut video = Video::open(&mp4, 160, 30).unwrap();
        let bytes = video.size.0 as usize * video.size.1 as usize
            + halves(video.size).0 as usize * halves(video.size).1 as usize * 2;
        video.flushed = true;
        video.queue.shown = Some(90_000);
        video.queue.ready.push_back(Frame { start: 30_000, pixels: vec![1; bytes] });
        video.queue.ready.push_back(Frame { start: 60_000, pixels: vec![2; bytes] });
        video.queue.ready.push_back(Frame { start: 90_000, pixels: vec![3; bytes] });

        let mut starts = Vec::new();
        let mut tags = Vec::new();
        for from in [30_000u64, 60_000, 90_000] {
            let Step::Frames(out) = video.write_frames(&store, from, crate::Batch::new(1, bytes)) else {
                panic!("expected frame for from={from}");
            };
            assert_eq!(u64::from_le_bytes(out[16..24].try_into().unwrap()), 1);
            starts.push(u64::from_le_bytes(out[24..32].try_into().unwrap()));
            tags.push(out[32]);
        }
        assert_eq!(starts, vec![30_000, 60_000, 90_000]);
        assert_eq!(tags, vec![1, 2, 3]);
        assert!(video.queue.ready.is_empty());
    }
}
