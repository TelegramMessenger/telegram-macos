use crate::{edits::edited, pictures::fit, store::Store};
use playback_h264::{Decoder, Picture};
use re_mp4::{Mp4, Sample, StsdBoxContent};
use std::{array, collections::BTreeMap, ops::Range};

const MAX_SAMPLE: u64 = 8 << 20;
const MAX_EDGE: usize = 4096;
const SKIP_AHEAD: u64 = 3_000_000;
const MAX_WAITING: usize = 16;

pub enum Step {
    Frames(Vec<u8>),
    Missing,
    Failed,
}

enum Unit {
    Sample(usize),
    Joined(usize),
    Unneeded,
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
    later: Vec<i64>,
    syncs: Vec<(usize, i64)>,
    skip_before: Option<i64>,
    is_jump: bool,
    failures: usize,
}

struct Queue {
    times: Vec<i64>,
    waiting: BTreeMap<u64, Vec<u8>>,
    free: Vec<Vec<u8>>,
    shown: Option<u64>,
    passed: Option<u64>,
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

fn shown_times(times: &[i64], visible: Range<i64>, interval: i64) -> Vec<i64> {
    let mut times: Vec<_> = times.iter().copied().filter(|time| visible.contains(time)).collect();
    times.sort_unstable();
    let mut shown = None;
    times.retain(|time| {
        let is_shown = shown.is_none_or(|shown| time + 2000 >= shown + interval);
        shown = if is_shown { Some(*time) } else { shown };
        is_shown
    });
    times
}

fn build_syncs(flags: impl IntoIterator<Item = bool>, times: &[i64]) -> Vec<(usize, i64)> {
    let mut syncs: Vec<(usize, i64)> = flags
        .into_iter()
        .zip(times)
        .enumerate()
        .filter_map(|(index, (is_sync, &time))| is_sync.then_some((index, time)))
        .collect();
    let mut min_after = i64::MAX;
    for (_, time) in syncs.iter_mut().rev() {
        min_after = min_after.min(*time);
        *time = min_after;
    }
    syncs
}

fn find_key(syncs: &[(usize, i64)], time: u64) -> usize {
    let target = i64::try_from(time).unwrap_or(i64::MAX);
    syncs
        .partition_point(|&(_, min_time)| min_time <= target)
        .checked_sub(1)
        .map_or(0, |at| syncs[at].0)
}

fn has_key_picture(mut sample: &[u8], prefix: usize) -> bool {
    while sample.len() > prefix {
        let length = sample[..prefix].iter().fold(0usize, |sum, byte| sum << 8 | usize::from(*byte));
        sample = &sample[prefix..];
        if sample[0] & 31 == 5 {
            return true;
        }
        sample = &sample[length.min(sample.len())..];
    }
    false
}

fn is_never_referenced(mut sample: &[u8], prefix: usize) -> bool {
    let mut has_picture = false;
    while sample.len() > prefix {
        let length = sample[..prefix].iter().fold(0usize, |sum, byte| sum << 8 | usize::from(*byte));
        sample = &sample[prefix..];
        match (sample[0] >> 5 & 3, sample[0] & 31) {
            (0, 1) => has_picture = true,
            (_, 6 | 9 | 12) => {}
            _ => return false,
        }
        sample = &sample[length.min(sample.len())..];
    }
    has_picture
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
            let times: Vec<_> = track.samples.iter().map(|sample| micros(sample.composition_timestamp, sample.timescale)).collect();
            let mut later = vec![i64::MAX; times.len() + 1];
            for index in (0..times.len()).rev() {
                later[index] = times[index].min(later[index + 1]);
            }
            let syncs = build_syncs(track.samples.iter().map(|sample| sample.is_sync), &times);
            return Some(Self {
                size: fit(avc.width.into(), avc.height.into(), edge),
                turn: turn([trak.tkhd.matrix.a, trak.tkhd.matrix.b, trak.tkhd.matrix.c, trak.tkhd.matrix.d]),
                is_hd: colour.is_bt709.unwrap_or(avc.height >= 720 || avc.width >= 1280),
                is_full: colour.is_full_range,
                duration: end.clamp(0, track.visible.end) as u64,
                samples: track.samples,
                headers,
                prefix: usize::from(config.length_size_minus_one & 3) + 1,
                decoder: Decoder::new()?,
                next: 0,
                sample: Vec::new(),
                unit: Vec::new(),
                queue: Queue {
                    times: shown_times(&times, track.visible, 1_000_000 / i64::from(fps.max(1))),
                    waiting: BTreeMap::new(),
                    free: Vec::new(),
                    shown: None,
                    passed: None,
                    y_scratch: PlaneScratch::default(),
                    uv_scratch: PlaneScratch::default(),
                },
                later,
                syncs,
                skip_before: None,
                is_jump: true,
                failures: 0,
            });
        }
        None
    }

    pub fn poster(&mut self, store: &Store, original: (u32, u32)) -> Option<Vec<u8>> {
        let unit = self.unit(store, true)?;
        let size = self.size;
        let (hd, full) = (self.is_hd, self.is_full);
        let draw = |frame: &Picture<'_>| {
            let dimensions = frame.size;
            if dimensions != (original.0 as usize, original.1 as usize) {
                return None;
            }
            let ([sy, su, sv], [y, u, v]) = (frame.strides, frame.planes);
            let mut scratch = PlaneScratch::default();
            let luma = Plane::with_scratch(y, sy, dimensions, size, &mut scratch)?;
            let mut pixels = Vec::new();
            rgba(luma, None, [(u, su), (v, sv)], hd, full, &mut pixels, &mut ChromaScratch::default())?;
            Some(pixels)
        };
        let bytes = match unit {
            Unit::Sample(length) => &self.sample[..length],
            Unit::Joined(length) => &self.unit[..length],
            Unit::Unneeded => return None,
        };
        draw(&self.decoder.decode(bytes, true).ok()??)
    }

    fn time(&self, index: usize) -> i64 {
        micros(self.samples[index].composition_timestamp, self.samples[index].timescale)
    }

    fn key(&self, time: u64) -> usize {
        find_key(&self.syncs, time)
    }

    fn seek(&mut self, time: u64) -> Option<()> {
        self.next = self.key(time);
        self.decoder = Decoder::new()?;
        self.queue.clear_waiting();
        self.queue.shown = None;
        self.queue.passed = None;
        self.skip_before = None;
        self.is_jump = true;
        Some(())
    }

    fn unit(&mut self, store: &Store, is_wanted: bool) -> Option<Unit> {
        let sample = &self.samples[self.next];
        if sample.size > MAX_SAMPLE {
            self.unit.clear();
            return Some(Unit::Joined(0));
        }
        let len = sample.size as usize;
        store.read_exact_into(sample.offset, len, &mut self.sample)?;
        if !is_wanted && is_never_referenced(&self.sample[..len], self.prefix) {
            return Some(Unit::Unneeded);
        }
        if self.prefix == 4 && !sample.is_sync {
            return Some(Unit::Sample(rewrite_avcc4_in_place(&mut self.sample[..len])));
        }
        let out = &mut self.unit;
        out.clear();
        if sample.is_sync {
            out.extend_from_slice(&self.headers);
        }
        if self.prefix == 4 {
            let base = out.len();
            out.extend_from_slice(&self.sample[..len]);
            let end = rewrite_avcc4_in_place(&mut out[base..]);
            out.truncate(base + end);
            return Some(Unit::Joined(out.len()));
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
        Some(Unit::Joined(out.len()))
    }

    pub fn write_frames(&mut self, store: &Store, from: u64, mut batch: crate::Batch) -> Step {
        let count = batch.limit;
        let (before, passed) = (self.queue.shown, self.queue.passed);
        let place = self.queue.times.partition_point(|time| *time as u64 <= from).saturating_sub(1);
        let current = self.queue.times.get(place).map_or(0, |time| *time as u64);
        let is_behind = before > Some(from) || (passed > before && passed >= Some(current));
        let is_far_ahead = from > before.max(passed).unwrap_or(0).saturating_add(SKIP_AHEAD);
        if (is_behind || is_far_ahead && self.key(from) > self.next) && self.seek(from).is_none() {
            return Step::Failed;
        }
        let dropped = self.queue.discard_before(current);
        self.queue.passed = self.queue.passed.max(dropped);
        loop {
            self.queue.release(self.later[self.next], &mut batch);
            if batch.count == count || self.next == self.samples.len() {
                break;
            }
            let time = self.time(self.next);
            if self.skip_before.is_some_and(|key| time < key) {
                self.next += 1;
                self.is_jump = true;
                continue;
            }
            let is_wanted = self.queue.wants(time, from);
            let Some(unit) = self.unit(store, is_wanted) else {
                if batch.count == 0 {
                    return Step::Missing;
                }
                return Step::Frames(batch.finish(false));
            };
            if self.is_jump && self.skip_before.is_none() && self.samples[self.next].is_sync {
                self.skip_before = Some(if has_key_picture(self.sample.get(..self.samples[self.next].size as usize).unwrap_or_default(), self.prefix) { i64::MIN } else { time });
            }
            self.next += 1;
            let bytes = match unit {
                Unit::Sample(length) => &self.sample[..length],
                Unit::Joined(length) => &self.unit[..length],
                Unit::Unneeded => continue,
            };
            match self.decoder.decode(bytes, std::mem::take(&mut self.is_jump)) {
                Ok(Some(picture)) if is_wanted => self.queue.keep(&picture, self.size, (time, self.later[self.next]), &mut batch),
                Ok(_) => {}
                Err(_) => {
                    self.failures += 1;
                    if self.failures > 60 {
                        let (header, pixels) = batch.out.split_at(24 + batch.limit * 8);
                        for (time, plane) in header[24..].as_chunks::<8>().0.iter().zip(pixels.chunks_exact(batch.bytes)) {
                            let mut buf = self.queue.take_buffer(plane.len());
                            buf.extend_from_slice(plane);
                            if let Some(old) = self.queue.waiting.insert(u64::from_le_bytes(*time), buf) {
                                self.queue.recycle(old);
                            }
                        }
                        self.queue.shown = before;
                        return Step::Failed;
                    }
                }
            }
        }
        Step::Frames(batch.finish(self.next == self.samples.len() && self.queue.waiting.is_empty()))
    }
}

impl Queue {
    fn recycle(&mut self, mut buf: Vec<u8>) {
        if self.free.len() <= MAX_WAITING {
            buf.clear();
            self.free.push(buf);
        }
    }

    fn take_buffer(&mut self, capacity: usize) -> Vec<u8> {
        let mut buf = self.free.pop().unwrap_or_default();
        buf.clear();
        if buf.capacity() < capacity {
            buf.reserve(capacity);
        }
        buf
    }

    fn clear_waiting(&mut self) {
        while let Some((_, buf)) = self.waiting.pop_first() {
            self.recycle(buf);
        }
    }

    fn discard_before(&mut self, current: u64) -> Option<u64> {
        let mut dropped = None;
        while self.waiting.first_key_value().is_some_and(|(&start, _)| start < current) {
            if let Some((start, buf)) = self.waiting.pop_first() {
                dropped = Some(start);
                self.recycle(buf);
            }
        }
        dropped
    }

    fn release(&mut self, later: i64, batch: &mut crate::Batch) {
        while batch.count < batch.limit
            && self.waiting.keys().next().is_some_and(|start| *start as i64 <= later || self.waiting.len() > MAX_WAITING)
            && let Some((start, pixels)) = self.waiting.pop_first()
        {
            self.shown = Some(start);
            batch.push(start).extend_from_slice(&pixels);
            self.recycle(pixels);
        }
    }

    fn wants(&mut self, time: i64, from: u64) -> bool {
        let Ok(place) = self.times.binary_search(&time) else { return false };
        let start = time as u64;
        if self.times.get(place + 1).is_some_and(|next| *next as u64 <= from) {
            self.passed = self.passed.max(Some(start));
            return false;
        }
        self.shown.is_none_or(|shown| start > shown)
    }

    fn keep(&mut self, picture: &Picture<'_>, size: (u32, u32), (time, later): (i64, i64), batch: &mut crate::Batch) {
        let start = time as u64;
        let (width, height) = picture.size;
        if width == 0 || height == 0 || width > MAX_EDGE || height > MAX_EDGE {
            return;
        }
        let [sy, su, sv] = picture.strides;
        let half = (width.div_ceil(2), height.div_ceil(2));
        let uv_size = halves(size);
        let [y_data, u_data, v_data] = picture.planes;
        if !plane_valid(y_data, sy, (width, height))
            || !plane_valid(u_data, su, half)
            || !plane_valid(v_data, sv, half)
        {
            return;
        }
        let out = if batch.count < batch.limit && time <= later && self.waiting.keys().next().is_none_or(|first| start < *first) {
            self.shown = Some(start);
            batch.push(start)
        } else {
            let buf = self.take_buffer(batch.bytes);
            if let Some(old) = self.waiting.insert(start, buf) {
                self.recycle(old);
            }
            self.waiting.get_mut(&start).unwrap()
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

fn two_thirds(out: &mut [[u8; 2]], upper: &[[u8; 3]], lower: &[[u8; 3]]) {
    for ((out, upper), lower) in out.iter_mut().zip(upper).zip(lower) {
        let [left, middle, right] = array::from_fn(|at| u16::from(upper[at]) + u16::from(lower[at]));
        *out = [(left >> 1) as u8, ((middle + right) >> 2) as u8];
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
        if self.width * 2 == self.cols * 3 && high <= 2 {
            let (first, second) = (lines.next().unwrap_or_default(), lines.next());
            let (out, first) = (dst_row.as_chunks_mut::<2>().0, first.as_chunks::<3>().0);
            match second {
                None => two_thirds(out, first, first),
                Some(second) => two_thirds(out, first, second.as_chunks::<3>().0),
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

    fn is_row_zero(&self, at: usize) -> bool {
        let (top, bottom) = span(at, self.height, self.rows);
        (top..bottom).all(|y| self.data[y * self.stride..y * self.stride + self.width].iter().fold(0u8, |any, &a| any | a) == 0)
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
    colour: &playback_vp9::Picture,
    alpha: Option<&playback_vp9::Picture>,
    size: (u32, u32),
    out: &mut Vec<u8>,
    scratch: &mut ConvertScratch,
) -> Option<()> {
    convert_ref_with_scratch(colour.as_ref(), alpha.map(playback_vp9::Picture::as_ref), size, out, scratch)
}

pub(crate) fn convert_ref_with_scratch(
    colour: playback_vp9::PictureRef<'_>,
    alpha: Option<playback_vp9::PictureRef<'_>>,
    size: (u32, u32),
    out: &mut Vec<u8>,
    scratch: &mut ConvertScratch,
) -> Option<()> {
    let (width, height) = (colour.width, colour.height);
    let [sy, su, sv] = colour.strides;
    let [y, u, v] = colour.planes;
    let luma = Plane::with_scratch(y, sy, (width, height), size, &mut scratch.luma)?;
    let mask = match alpha {
        Some(a) => Some(Plane::with_scratch(a.planes[0], a.strides[0], (a.width, a.height), size, &mut scratch.mask)?),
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
        let alpha_row = match &mut mask {
            Some(a) => {
                if !a.direct && a.is_row_zero(row) {
                    continue;
                }
                let r = a.row(row);
                if (!direct || !straight) && r.iter().fold(0, |any, &x| any | x) == 0 {
                    continue;
                }
                Some(r)
            }
            None => None,
        };
        let y_row = luma.row(row);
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
pub fn convert(colour: &playback_vp9::Picture, alpha: Option<&playback_vp9::Picture>, size: (u32, u32), out: &mut Vec<u8>) -> Option<()> {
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
        let image = |y| playback_vp9::Picture {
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

    fn convert_reference(colour: &playback_vp9::Picture, alpha: Option<&playback_vp9::Picture>, size: (u32, u32)) -> Vec<u8> {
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
                let colour = playback_vp9::Picture {
                    width: w, height: h, strides: [sy, su, sv], planes: [y.clone(), u.clone(), v.clone()], is_bt709, is_full_range,
                };
                let alpha = playback_vp9::Picture {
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
                let colour = playback_vp9::Picture {
                    width: w, height: h, strides: [sy, su, sv], planes: [y.clone(), u.clone(), v.clone()], is_bt709, is_full_range,
                };
                let alpha = playback_vp9::Picture {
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
    fn sync_index_matches_reverse_scan_across_monotonic_and_non_monotonic_times() {
        let ref_key = |flags: &[bool], times: &[i64], time: u64| -> usize {
            let target = i64::try_from(time).unwrap_or(i64::MAX);
            (0..flags.len()).rev().find(|&index| flags[index] && times[index] <= target).unwrap_or(0)
        };
        let cases: &[(&[bool], &[i64])] = &[
            (&[], &[]),
            (&[false, false, false], &[0, 100, 200]),
            (&[true], &[500]),
            (&[false, true, false, true, false], &[0, 100, 200, 300, 400]),
            (&[true, false, true, true, false, true], &[100, 150, 300, 200, 250, 400]),
            (&[true, true, true, true], &[500, 500, 100, 500]),
            (&[true, true, true], &[-100, -50, 100]),
            (&[true, true, true], &[100, -50, 200]),
            (&[true, true, true], &[i64::MIN, 0, i64::MAX]),
            (&[true, true], &[i64::MAX, i64::MAX]),
        ];
        let queries = [
            0u64,
            1,
            50,
            99,
            100,
            150,
            199,
            200,
            250,
            300,
            399,
            400,
            500,
            1_000,
            i64::MAX as u64 - 1,
            i64::MAX as u64,
            i64::MAX as u64 + 1,
            u64::MAX,
        ];
        for (flags, times) in cases {
            let syncs = build_syncs(flags.iter().copied(), times);
            for &time in &queries {
                assert_eq!(find_key(&syncs, time), ref_key(flags, times, time), "{times:?} {time}");
            }
        }
        let mut seed = 0x5eed_1234u64;
        let mut next = || {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            seed
        };
        let n = 100_000usize;
        let flags: Vec<bool> = (0..n).map(|i| i % 60 == 0 || (next() & 127) == 0).collect();
        let times: Vec<i64> = (0..n).map(|i| (i as i64) * 33_333 + ((next() % 9) as i64 - 4) * 100_000).collect();
        let syncs = build_syncs(flags.iter().copied(), &times);
        for _ in 0..200 {
            let time = (next() % (n as u64 * 40_000)).saturating_sub(50_000);
            assert_eq!(find_key(&syncs, time), ref_key(&flags, &times, time));
        }
    }

    #[test]
    fn queue_recycles_buffers_and_caps_free_pool() {
        let mut queue = Queue {
            times: Vec::new(),
            waiting: BTreeMap::new(),
            free: Vec::new(),
            shown: None,
            passed: None,
            y_scratch: PlaneScratch::default(),
            uv_scratch: PlaneScratch::default(),
        };
        let mut buf = queue.take_buffer(1024);
        assert!(buf.capacity() >= 1024);
        buf.extend_from_slice(&[7; 64]);
        let ptr = buf.as_ptr();
        let cap = buf.capacity();
        queue.waiting.insert(10, buf);
        assert_eq!(queue.discard_before(10), None);
        assert_eq!(queue.waiting.len(), 1);
        assert_eq!(queue.discard_before(20), Some(10));
        assert!(queue.waiting.is_empty());
        assert_eq!(queue.free.len(), 1);
        let reused = queue.take_buffer(1024);
        assert_eq!(reused.len(), 0);
        assert_eq!(reused.as_ptr(), ptr);
        assert_eq!(reused.capacity(), cap);
        queue.recycle(reused);

        for i in 0..(MAX_WAITING + 10) {
            let mut item = Vec::with_capacity(256);
            item.extend_from_slice(&[i as u8; 16]);
            queue.waiting.insert((i as u64 + 1) * 100, item);
        }
        queue.clear_waiting();
        assert!(queue.waiting.is_empty());
        assert_eq!(queue.free.len(), MAX_WAITING + 1);

        let mut old = queue.take_buffer(512);
        old.extend_from_slice(&[1; 32]);
        let old_ptr = old.as_ptr();
        queue.waiting.insert(500, old);
        let replacement = queue.take_buffer(512);
        if let Some(replaced) = queue.waiting.insert(500, replacement) {
            queue.recycle(replaced);
        }
        assert!(queue.free.iter().any(|b| b.as_ptr() == old_ptr && b.is_empty()));
    }

    #[test]
    fn only_pictures_that_no_other_needs_are_left_out() {
        let sample = |units: &[&[u8]], prefix: usize| -> Vec<u8> {
            units.iter().flat_map(|unit| [&(unit.len() as u32).to_be_bytes()[4 - prefix..], unit].concat()).collect()
        };
        for prefix in [1, 2, 3, 4] {
            for (units, expected) in [
                (&[&[0x01, 1, 2][..]][..], true),
                (&[&[0x09, 0x30], &[0x06, 5, 5], &[0x01, 1], &[0x01, 2], &[0x0c, 255]], true),
                (&[&[0x01, 1], &[0x41, 1]], false),
                (&[&[0x01, 1], &[0x68, 1]], false),
                (&[&[0x01, 1], &[0x02, 1]], false),
                (&[&[0x65, 1]], false),
                (&[&[0x06, 5]], false),
                (&[], false),
            ] {
                assert_eq!(is_never_referenced(&sample(units, prefix), prefix), expected, "{units:?}");
            }
        }
        assert!(is_never_referenced(&[0, 0, 0, 200, 1, 2, 3], 4));
    }

    #[test]
    fn leaving_pictures_out_changes_none_that_is_shown() {
        for data in [&include_bytes!("../tests/media/pyramid.mp4")[..], include_bytes!("../tests/media/tone.mp4"), include_bytes!("../tests/media/weighted.mp4")] {
            let store = Store::new(data.len() as u64);
            store.provide(0, data);
            let mp4 = crate::store::movie(&store, &mut Default::default(), &mut Vec::new()).unwrap();
            let play = |fps: u32, places: &[u64]| -> Vec<(u64, Vec<u8>)> {
                let mut video = Video::open(&mp4, 160, fps).unwrap();
                let bytes = video.size.0 as usize * video.size.1 as usize * 3 / 2;
                let mut shown = Vec::new();
                for &from in places {
                    let Step::Frames(out) = video.write_frames(&store, from, crate::Batch::new(1, bytes)) else { panic!("{from}") };
                    if let Some((start, picture)) = out[24..].split_first_chunk() {
                        shown.push((u64::from_le_bytes(*start), picture.to_vec()));
                    }
                }
                shown
            };
            let times = Video::open(&mp4, 160, 60).unwrap().queue.times.iter().map(|&time| time as u64).collect::<Vec<_>>();
            let all: BTreeMap<_, _> = play(60, &times).into_iter().collect();
            assert_eq!(all.len(), times.len());
            let far: Vec<_> = (0..40).map(|step| times[step * 17 % times.len()]).collect();
            for (fps, places) in [(60, &far), (10, &times), (7, &far), (1, &times)] {
                let shown = play(fps, places);
                assert!(shown.len() * 2 > places.len() || fps < 60);
                assert!(shown.iter().all(|(start, picture)| all[start] == *picture), "{fps} frames a second");
            }
        }
    }

    #[test]
    fn waiting_frames_are_not_dropped_when_there_are_more_than_asked_for() {
        let data = include_bytes!("../tests/media/tone.mp4");
        let store = Store::new(data.len() as u64);
        store.provide(0, data);
        let mp4 = crate::store::movie(&store, &mut Default::default(), &mut Vec::new()).unwrap();
        let mut video = Video::open(&mp4, 160, 30).unwrap();
        let bytes = video.size.0 as usize * video.size.1 as usize
            + halves(video.size).0 as usize * halves(video.size).1 as usize * 2;
        video.next = video.samples.len();
        video.queue.waiting.extend([(30_000, vec![1; bytes]), (60_000, vec![2; bytes]), (90_000, vec![3; bytes])]);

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
        assert!(video.queue.waiting.is_empty());
    }

    #[test]
    fn seek_beyond_i64_max_ends_without_wrapping() {
        let data = include_bytes!("../tests/media/tone.mp4");
        let store = Store::new(data.len() as u64);
        store.provide(0, data);
        let mp4 = crate::store::movie(&store, &mut Default::default(), &mut Vec::new()).unwrap();
        let mut video = Video::open(&mp4, 160, 30).unwrap();
        let bytes = video.size.0 as usize * video.size.1 as usize
            + halves(video.size).0 as usize * halves(video.size).1 as usize * 2;
        let Step::Frames(out) = video.write_frames(&store, u64::MAX, crate::Batch::new(4, bytes)) else {
            panic!("expected ended reply");
        };
        assert_eq!(u64::from_le_bytes(out[8..16].try_into().unwrap()), 1);
        assert_eq!(u64::from_le_bytes(out[16..24].try_into().unwrap()), 1);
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
        let alpha = playback_vp9::Picture {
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
                let colour = playback_vp9::Picture {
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

    #[test]
    fn convert_ref_matches_reference_for_transparent_and_mismatched_alpha_rows() {
        let (w, h) = (64usize, 64usize);
        let (cw, ch) = (w / 2, h / 2);
        let mut seed = 0x51a7_3c19u32;
        let mut byte = || {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            (seed >> 24) as u8
        };
        let colour = playback_vp9::Picture {
            width: w,
            height: h,
            strides: [w, cw, cw],
            planes: [
                (0..w * h).map(|_| byte()).collect(),
                (0..cw * ch).map(|_| byte()).collect(),
                (0..cw * ch).map(|_| byte()).collect(),
            ],
            is_bt709: true,
            is_full_range: false,
        };
        let mut a_plane = vec![0u8; w * h];
        a_plane[16 * w + 7] = 1;
        for row in 24..40 {
            for col in 8..56 {
                a_plane[row * w + col] = if col % 9 == 0 { byte() } else { 255 };
            }
        }
        let alpha = playback_vp9::Picture {
            width: w,
            height: h,
            strides: [w, cw, cw],
            planes: [a_plane, vec![128; cw * ch], vec![128; cw * ch]],
            is_bt709: true,
            is_full_range: false,
        };
        let small_alpha = playback_vp9::Picture {
            width: 16,
            height: 16,
            strides: [16, 8, 8],
            planes: [
                (0..256).map(|i| if i < 64 || i >= 192 { 0 } else { 200 }).collect(),
                vec![128; 64],
                vec![128; 64],
            ],
            is_bt709: true,
            is_full_range: false,
        };
        let mut scratch = ConvertScratch::default();
        for &(dst, mask) in &[
            ((64u32, 64u32), &alpha),
            ((32, 32), &alpha),
            ((16, 16), &alpha),
            ((16, 16), &small_alpha),
            ((21, 17), &alpha),
        ] {
            let mut got = Vec::new();
            convert_ref_with_scratch(colour.as_ref(), Some(mask.as_ref()), dst, &mut got, &mut scratch).unwrap();
            assert_eq!(got, convert_reference(&colour, Some(mask), dst), "mismatch {dst:?}");
        }
    }
}
