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
    pub is_full: bool,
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
    columns: Vec<(u32, bool)>,
    sums: Vec<u16>,
    line: Vec<u8>,
}

impl PlaneScratch {
    fn prepare(&mut self, width: usize, cols: usize, direct: bool, half: bool) {
        if direct {
            self.line.clear();
            return;
        }
        if !half {
            if self.dims != (width, cols) {
                self.columns.clear();
                self.columns.extend((0..cols).map(|x| {
                    let (left, right) = span(x, width, cols);
                    (left as u32, right - left > (width / cols).max(1))
                }));
                self.sums.clear();
                self.sums.resize(width + 1, 0);
                self.dims = (width, cols);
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
    chroma: ChromaScratch,
}

#[derive(Default)]
struct ChromaScratch {
    key: (usize, usize, usize, usize),
    columns: Vec<(usize, usize)>,
    lines: [Vec<u8>; 2],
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
            let colour = crate::colour::Colour::shared(config.sequence_parameter_sets.iter().map(|unit| &unit.bytes[..])).unwrap_or_default();
            let track = edited(mp4, trak, &track.samples);
            let end = track.samples.iter().map(|sample| micros(sample.composition_timestamp.saturating_add_unsigned(sample.duration), sample.timescale)).max()?;
            return Some(Self {
                size: fit(avc.width.into(), avc.height.into(), edge),
                turn: turn([trak.tkhd.matrix.a, trak.tkhd.matrix.b, trak.tkhd.matrix.c, trak.tkhd.matrix.d]),
                is_hd: colour.is_bt709.unwrap_or(avc.height >= 720 || avc.width >= 1280),
                is_full: colour.is_full_range,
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

    pub fn poster(&mut self, store: &Store, original: (u32, u32)) -> Option<Vec<u8>> {
        let (in_sample, unit_len) = self.unit(store)?;
        let size = self.size;
        let (hd, full) = (self.is_hd, self.is_full);
        let draw = |frame: &DecodedYUV<'_>| {
            let dimensions = frame.dimensions();
            if dimensions != (original.0 as usize, original.1 as usize) {
                return None;
            }
            let (sy, su, sv) = frame.strides();
            let mut scratch = PlaneScratch::default();
            let luma = Plane::with_scratch(frame.y(), sy, dimensions, size, &mut scratch)?;
            let mut pixels = Vec::new();
            rgba(luma, None, [(frame.u(), su), (frame.v(), sv)], hd, full, &mut pixels, &mut ChromaScratch::default())?;
            Some(pixels)
        };
        let bytes = if in_sample { &self.sample[..unit_len] } else { &self.unit[..unit_len] };
        match self.decoder.decode(bytes).ok()? {
            Some(frame) => draw(&frame),
            None => draw(self.decoder.flush_remaining().ok()?.first()?),
        }
    }

    fn time(&self, index: usize) -> i64 {
        micros(self.samples[index].composition_timestamp, self.samples[index].timescale)
    }

    fn seek(&mut self, time: u64) -> Option<()> {
        let target = i64::try_from(time).unwrap_or(i64::MAX);
        self.next = (0..self.samples.len()).rev().find(|&index| self.samples[index].is_sync && self.time(index) <= target).unwrap_or(0);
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
        let next = self.times.iter().map(|time| time.0).filter(|time| time > start).min().unwrap_or(start.saturating_add(1));
        let target = i64::try_from(from).unwrap_or(i64::MAX);
        next > target && self.shown.is_none_or(|shown| (*start as u64).saturating_add(2000) >= shown.saturating_add(self.interval))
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

fn average<const N: usize>(sums: &[u16], columns: &[(u32, bool)], shares: [u64; 2], out: &mut [u8]) {
    for (dst, &(left, wide)) in out.iter_mut().zip(columns) {
        let window = &sums[left as usize..left as usize + N + 1];
        let sum = window[..N].iter().map(|&sum| u32::from(sum)).sum::<u32>() + u32::from(window[N]) * u32::from(wide);
        *dst = ((u64::from(sum) * shares[usize::from(wide)]) >> 56) as u8;
    }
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
        let (narrow, high) = ((self.width / self.cols).max(1), bottom - top);
        let columns = &self.scratch.columns;
        let mut lines = (top..bottom).map(|y| &self.data[y * self.stride..y * self.stride + self.width]);
        if high > 257 {
            for (dst, &(left, wide)) in dst_row.iter_mut().zip(columns) {
                let (left, width) = (left as usize, narrow + usize::from(wide));
                let sum: u32 = lines.clone().flat_map(|line| &line[left..left + width]).map(|&byte| u32::from(byte)).sum();
                *dst = (sum / (width * high) as u32) as u8;
            }
            return;
        }
        if narrow == 1 && high == 1 {
            let row = lines.next().unwrap_or_default();
            for (dst, &(left, wide)) in dst_row.iter_mut().zip(columns) {
                *dst = ((u16::from(row[left as usize]) + u16::from(row[left as usize + usize::from(wide)])) >> 1) as u8;
            }
            return;
        }
        let sums = &mut self.scratch.sums[..];
        if high % 2 == 1 {
            for (sum, &byte) in sums.iter_mut().zip(lines.next().unwrap_or_default()) {
                *sum = u16::from(byte);
            }
        } else {
            for ((sum, &a), &b) in sums.iter_mut().zip(lines.next().unwrap_or_default()).zip(lines.next().unwrap_or_default()) {
                *sum = u16::from(a) + u16::from(b);
            }
        }
        while let (Some(upper), Some(lower)) = (lines.next(), lines.next()) {
            for ((sum, &a), &b) in sums.iter_mut().zip(upper).zip(lower) {
                *sum += u16::from(a) + u16::from(b);
            }
        }
        let shares = [narrow, narrow + 1].map(|width| (1u64 << 56).div_ceil((width * high) as u64));
        match narrow {
            1 => {
                for (dst, &(left, wide)) in dst_row.iter_mut().zip(columns) {
                    let pair = &sums[left as usize..left as usize + 2];
                    *dst = (((u64::from(pair[0]) + u64::from(pair[usize::from(wide)])) * shares[1]) >> 56) as u8;
                }
            }
            2 => average::<2>(sums, columns, shares, dst_row),
            3 => average::<3>(sums, columns, shares, dst_row),
            4 => average::<4>(sums, columns, shares, dst_row),
            5 => average::<5>(sums, columns, shares, dst_row),
            6 => average::<6>(sums, columns, shares, dst_row),
            7 => average::<7>(sums, columns, shares, dst_row),
            8 => average::<8>(sums, columns, shares, dst_row),
            _ => {
                for (dst, &(left, wide)) in dst_row.iter_mut().zip(columns) {
                    let sum: u32 = sums[left as usize..left as usize + narrow + usize::from(wide)].iter().map(|&sum| u32::from(sum)).sum();
                    *dst = ((u64::from(sum) * shares[usize::from(wide)]) >> 56) as u8;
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
        } else if self.direct {
            for y in 0..self.rows {
                out.extend_from_slice(self.row(y));
            }
        } else {
            let offset = out.len();
            out.resize(offset + self.rows * self.cols, 0);
            for (y, dst_row) in out[offset..].chunks_exact_mut(self.cols).enumerate() {
                self.write_row(y, dst_row);
            }
        }
    }
}

const BLOCK: usize = 16;

trait Matrix {
    const FLOOR: i32;
    const SCALE: i32;
    const RED: i32;
    const GREEN: (i32, i32);
    const BLUE: i32;

    #[inline(always)]
    fn tint(u: u8, v: u8) -> [i32; 3] {
        let (u, v, base) = (i32::from(u), i32::from(v), 128 - Self::SCALE * Self::FLOOR);
        [
            Self::RED * v + base - 128 * Self::RED,
            base + 128 * (Self::GREEN.0 + Self::GREEN.1) - Self::GREEN.0 * u - Self::GREEN.1 * v,
            Self::BLUE * u + base - 128 * Self::BLUE,
        ]
    }

    #[inline(always)]
    fn pixel(y: u8, tint: [i32; 3]) -> u32 {
        let luma = Self::SCALE * i32::from(y);
        let [r, g, b] = tint.map(|part| ((part + luma) >> 8).clamp(0, 255) as u32);
        r | g << 8 | b << 16 | 0xff00_0000
    }
}

macro_rules! matrix {
    ($name:ident, $floor:literal, $scale:literal, $red:literal, $green:expr, $blue:literal) => {
        struct $name;

        impl Matrix for $name {
            const FLOOR: i32 = $floor;
            const SCALE: i32 = $scale;
            const RED: i32 = $red;
            const GREEN: (i32, i32) = $green;
            const BLUE: i32 = $blue;
        }
    };
}

matrix!(Bt601, 16, 298, 409, (100, 208), 516);
matrix!(Bt709, 16, 298, 459, (55, 136), 541);
matrix!(FullBt601, 0, 256, 359, (88, 183), 454);
matrix!(FullBt709, 0, 256, 403, (48, 120), 475);

#[inline(never)]
fn opaque<M: Matrix, const PAIRS: bool>(line: &mut [[u8; 4]], y: &[u8], u: &[u8], v: &[u8]) {
    if !PAIRS {
        for (((dst, &y), &u), &v) in line.iter_mut().zip(y).zip(u).zip(v) {
            *dst = M::pixel(y, M::tint(u, v)).to_le_bytes();
        }
        return;
    }
    let ((pairs, last), (y_pairs, y_last)) = (line.as_chunks_mut::<2>(), y.as_chunks::<2>());
    for (((pair, &[y0, y1]), &u), &v) in pairs.iter_mut().zip(y_pairs).zip(u).zip(v) {
        let tint = M::tint(u, v);
        pair[0] = M::pixel(y0, tint).to_le_bytes();
        pair[1] = M::pixel(y1, tint).to_le_bytes();
    }
    if let ([dst], [y]) = (last, y_last) {
        *dst = M::pixel(*y, M::tint(u[pairs.len()], v[pairs.len()])).to_le_bytes();
    }
}

fn masked<M: Matrix, const PAIRS: bool>(line: &mut [[u8; 4]], y: &[u8], u: &[u8], v: &[u8], alpha: &[u8]) {
    let chroma = |at: usize| if PAIRS { at / 2 } else { at };
    let solid = |from: usize| alpha[from..alpha.len().min(from + BLOCK)].iter().fold(255, |all, &a| all & a) == 255;
    let mut at = 0;
    while at < line.len() {
        let mut end = line.len().min(at + BLOCK);
        if alpha[at..end].iter().fold(0, |any, &a| any | a) == 0 {
            at = end;
            continue;
        }
        if solid(at) {
            while end < line.len() && solid(end) {
                end = line.len().min(end + BLOCK);
            }
            opaque::<M, PAIRS>(&mut line[at..end], &y[at..end], &u[chroma(at)..], &v[chroma(at)..]);
            at = end;
            continue;
        }
        let mut colours = [[0; 4]; BLOCK];
        let count = end - at;
        opaque::<M, PAIRS>(&mut colours[..count], &y[at..end], &u[chroma(at)..], &v[chroma(at)..]);
        for ((dst, [r, g, b, _]), &a) in line[at..end].iter_mut().zip(colours).zip(&alpha[at..end]) {
            *dst = crate::pictures::premultiply_word(u32::from_le_bytes([r, g, b, a])).to_le_bytes();
        }
        at = end;
    }
}

pub(crate) fn convert_with_scratch(
    colour: &client_vp9::Picture,
    alpha: Option<&client_vp9::Picture>,
    size: (u32, u32),
    out: &mut Vec<u8>,
    scratch: &mut ConvertScratch,
) -> Option<()> {
    let (width, height) = (colour.width, colour.height);
    let [sy, su, sv] = colour.strides;
    let [y, u, v] = &colour.planes;
    let luma = Plane::with_scratch(y, sy, (width, height), size, &mut scratch.luma)?;
    let mask = match alpha {
        Some(a) => Some(Plane::with_scratch(&a.planes[0], a.strides[0], (a.width, a.height), size, &mut scratch.mask)?),
        None => None,
    };
    rgba(luma, mask, [(u, su), (v, sv)], colour.is_bt709, colour.is_full_range, out, &mut scratch.chroma)
}

fn rgba(
    luma: Plane<'_, '_>,
    mask: Option<Plane<'_, '_>>,
    planes: [(&[u8], usize); 2],
    hd: bool,
    full: bool,
    out: &mut Vec<u8>,
    chroma: &mut ChromaScratch,
) -> Option<()> {
    match (hd, full) {
        (false, false) => rows::<Bt601>(luma, mask, planes, out, chroma),
        (true, false) => rows::<Bt709>(luma, mask, planes, out, chroma),
        (false, true) => rows::<FullBt601>(luma, mask, planes, out, chroma),
        (true, true) => rows::<FullBt709>(luma, mask, planes, out, chroma),
    }
}

fn rows<M: Matrix>(
    mut luma: Plane<'_, '_>,
    mut mask: Option<Plane<'_, '_>>,
    [(u, su), (v, sv)]: [(&[u8], usize); 2],
    out: &mut Vec<u8>,
    chroma: &mut ChromaScratch,
) -> Option<()> {
    let (width, height, cols, rows) = (luma.width, luma.height, luma.cols, luma.rows);
    let direct = (width, height) == (cols, rows);
    let half = (width, height) == (cols * 2, rows * 2);
    let middle = |at, from, to| {
        let (first, end) = span(at, from, to);
        (first + end) / 4
    };
    let last = middle(rows - 1, height, rows);
    let end = middle(cols - 1, width, cols);
    let (u_max, v_max) = (end.min(su - 1), end.min(sv - 1));
    u.get(last * su + u_max)?;
    v.get(last * sv + v_max)?;
    let count = if direct { cols.div_ceil(2) } else { cols };
    let straight = (direct || half) && u_max.min(v_max) + 1 >= count;
    let key = (width, cols, u_max, v_max);
    if !straight && (chroma.key != key || chroma.columns.len() != count) {
        chroma.columns.clear();
        chroma.columns.extend((0..count).map(|x| {
            let at = if direct { x } else { middle(x, width, cols) };
            (at.min(u_max), at.min(v_max))
        }));
        chroma.lines.iter_mut().for_each(|line| line.resize(count, 0));
        chroma.key = key;
    }
    let ([u_line, v_line], mut gathered) = (&mut chroma.lines, None);
    let offset = out.len();
    out.resize(offset + rows * cols * 4, 0);
    for (row, line) in out[offset..].as_chunks_mut::<4>().0.chunks_exact_mut(cols).enumerate() {
        let y_row = luma.row(row);
        let alpha_row = mask.as_mut().map(|a| a.row(row));
        if !straight && alpha_row.is_some_and(|row| row.iter().fold(0, |any, &a| any | a) == 0) {
            continue;
        }
        let mid = if direct { row / 2 } else { middle(row, height, rows) };
        let (mut u_row, mut v_row) = (&u[mid * su..=mid * su + u_max], &v[mid * sv..=mid * sv + v_max]);
        if !straight {
            if gathered != Some(mid) {
                for ((&(ux, vx), u_dst), v_dst) in chroma.columns.iter().zip(u_line.iter_mut()).zip(v_line.iter_mut()) {
                    (*u_dst, *v_dst) = (u_row[ux], v_row[vx]);
                }
                gathered = Some(mid);
            }
            (u_row, v_row) = (&u_line[..], &v_line[..]);
        }
        match (alpha_row, direct) {
            (None, true) => opaque::<M, true>(line, y_row, u_row, v_row),
            (None, false) => opaque::<M, false>(line, y_row, u_row, v_row),
            (Some(alpha), true) => masked::<M, true>(line, y_row, u_row, v_row, alpha),
            (Some(alpha), false) => masked::<M, false>(line, y_row, u_row, v_row, alpha),
        }
    }
    Some(())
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
        for d in (1u32..=4096).chain((4097..=257 * 4096).step_by(101)) {
            let r = (1u64 << 56).div_ceil(u64::from(d));
            for q in 0u32..=255 {
                let lo = q * d;
                assert_eq!(((u64::from(lo) * r) >> 56) as u8, (lo / d) as u8);
                if q < 255 {
                    let hi = lo + d - 1;
                    assert_eq!(((u64::from(hi) * r) >> 56) as u8, (hi / d) as u8);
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
            (1, 1, 1, (1, 1)),
            (3, 5, 4, (7, 9)),
            (1280, 45, 1288, (600, 21)),
            (640, 90, 640, (300, 42)),
            (90, 67, 91, (60, 45)),
            (90, 21, 91, (28, 17)),
            (90, 67, 91, (40, 30)),
            (90, 67, 91, (28, 21)),
            (90, 67, 91, (21, 16)),
            (90, 67, 91, (17, 13)),
            (90, 67, 91, (14, 10)),
            (90, 67, 91, (12, 9)),
            (90, 67, 91, (11, 8)),
            (90, 67, 91, (7, 5)),
            (9, 257, 9, (4, 1)),
            (9, 258, 9, (4, 1)),
            (90, 600, 91, (28, 2)),
            (4096, 257, 4096, (1, 1)),
            (4096, 600, 4096, (1, 1)),
        ] {
            for floor in [0, 255] {
                let data: Vec<u8> = (0..h * stride).map(|_| next().max(floor)).collect();
                let mut got = Vec::new();
                Plane::with_scratch(&data, stride, (w, h), dst, &mut scratch).unwrap().average_into(&mut got);
                assert_eq!(got, exact_box(&data, stride, w, h, dst), "mismatch {w}x{h} -> {dst:?}");
            }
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
        let mp4 = crate::store::movie(&store, &mut Default::default()).unwrap();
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

    #[test]
    fn seek_beyond_i64_max_ends_without_wrapping() {
        let data = include_bytes!("../tests/media/tone.mp4");
        let store = Store::new(data.len() as u64);
        store.provide(0, data);
        let mp4 = crate::store::movie(&store, &mut Default::default()).unwrap();
        let mut video = Video::open(&mp4, 160, 30).unwrap();
        let bytes = video.size.0 as usize * video.size.1 as usize
            + halves(video.size).0 as usize * halves(video.size).1 as usize * 2;
        let Step::Frames(out) = video.write_frames(&store, u64::MAX, crate::Batch::new(4, bytes)) else {
            panic!("expected ended reply");
        };
        assert_eq!(u64::from_le_bytes(out[8..16].try_into().unwrap()), 1);
        assert_eq!(u64::from_le_bytes(out[16..24].try_into().unwrap()), 0);
    }

    #[test]
    fn convert_half_direct_matches_reference_across_matrices_and_alpha() {
        let (w, h) = (64usize, 64usize);
        let (cw, ch) = (w / 2, h / 2);
        let mut seed = 17u32;
        let mut byte = || {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            (seed >> 24) as u8
        };
        let planes = [
            (0..w * h).map(|_| byte()).collect::<Vec<_>>(),
            (0..cw * ch).map(|_| byte()).collect::<Vec<_>>(),
            (0..cw * ch).map(|_| byte()).collect::<Vec<_>>(),
        ];
        let alpha = client_vp9::Picture {
            width: w,
            height: h,
            strides: [w, cw, cw],
            planes: [
                (0..w * h).map(|i| if i % 4 == 0 { 0 } else if i % 4 == 1 { 128 } else { 255 }).collect(),
                vec![128; cw * ch],
                vec![128; cw * ch],
            ],
            is_bt709: false,
            is_full_range: true,
        };
        let mut scratch = ConvertScratch::default();
        let mut got = Vec::new();
        for is_bt709 in [false, true] {
            for is_full_range in [false, true] {
                let colour = client_vp9::Picture {
                    width: w,
                    height: h,
                    strides: [w, cw, cw],
                    planes: planes.clone(),
                    is_bt709,
                    is_full_range,
                };
                for mask in [None, Some(&alpha)] {
                    got.clear();
                    convert_with_scratch(&colour, mask, (cw as u32, ch as u32), &mut got, &mut scratch).unwrap();
                    assert_eq!(got, convert_reference(&colour, mask, (cw as u32, ch as u32)));
                }
            }
        }
    }
}
