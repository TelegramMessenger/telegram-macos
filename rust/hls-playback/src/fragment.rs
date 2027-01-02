use crate::MAX_HOLE;
use std::collections::HashMap;

const MAX_SAMPLES: usize = 1 << 16;
const AAC_RATES: [u32; 13] = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350];

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Track {
    pub start: f64,
    pub duration: f64,
}

/// The numbers are those in the answers of the media service, which also knows other codecs.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Codec {
    H264 = 2,
    Hevc,
    Av1,
    Vp9,
    Vp8,
}

impl Codec {
    fn new(entry: [u8; 4]) -> Option<Self> {
        Some(match &entry {
            b"avc1" | b"avc3" => Self::H264,
            b"hvc1" | b"hev1" => Self::Hevc,
            b"av01" => Self::Av1,
            b"vp09" => Self::Vp9,
            b"vp08" => Self::Vp8,
            _ => return None,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Timing {
    pub audio: Option<Track>,
    pub video: Option<Track>,
    pub codec: Option<Codec>,
}

/// The time that a part covers. It starts with its sound, because the sound runs on from part to part, or with the
/// picture where the sound comes late. It ends with the later track: the sound can stop before the picture does.
pub fn part_range(audio: Option<Track>, video: Option<Track>) -> Option<(f64, f64)> {
    let mut tracks = [audio, video].into_iter().flatten().filter(|track| track.duration > 0.0);
    let first = tracks.next()?;
    Some(tracks.fold((first.start, first.start + first.duration), |(start, end), track| {
        let start = if start - track.start > MAX_HOLE { track.start } else { start };
        (start, end.max(track.start + track.duration))
    }))
}

struct Header {
    id: u32,
    timescale: u32,
    handler: [u8; 4],
    entry: Option<[u8; 4]>,
    edit: i64,
    aac_rate: Option<u32>,
}

#[derive(Clone, Copy, Default)]
struct Fragment {
    first: Option<i64>,
    end: i64,
    samples: usize,
}

const INLINE_TRACKS: usize = 4;

enum TrackMap<T: Copy + Default> {
    Inline { entries: [(u32, T); INLINE_TRACKS], len: usize },
    Heap(HashMap<u32, T>),
}

impl<T: Copy + Default> TrackMap<T> {
    #[inline]
    fn new() -> Self {
        Self::Inline { entries: [(0, T::default()); INLINE_TRACKS], len: 0 }
    }

    #[inline]
    fn get(&self, id: u32) -> Option<&T> {
        match self {
            Self::Inline { entries, len } => {
                for (known, value) in &entries[..*len] {
                    if *known == id {
                        return Some(value);
                    }
                }
                None
            }
            Self::Heap(map) => map.get(&id),
        }
    }

    #[inline]
    fn insert(&mut self, id: u32, value: T) -> Option<T> {
        match self {
            Self::Inline { entries, len } => {
                for (known, slot) in &mut entries[..*len] {
                    if *known == id {
                        return Some(std::mem::replace(slot, value));
                    }
                }
                if *len < INLINE_TRACKS {
                    entries[*len] = (id, value);
                    *len += 1;
                    return None;
                }
                let mut map = HashMap::with_capacity(INLINE_TRACKS * 2);
                for &(k, v) in &entries[..*len] {
                    map.insert(k, v);
                }
                map.insert(id, value);
                *self = Self::Heap(map);
                None
            }
            Self::Heap(map) => map.insert(id, value),
        }
    }
}

struct ChildCursor<'a> {
    bytes: &'a [u8],
}

impl<'a> ChildCursor<'a> {
    #[inline(always)]
    fn new(bytes: &'a [u8]) -> Self {
        Self { bytes }
    }

    #[inline(always)]
    fn next_box(&mut self) -> Option<Result<([u8; 4], &'a [u8]), ()>> {
        let &[s0, s1, s2, s3, k0, k1, k2, k3] = self.bytes.first_chunk::<8>()?;
        let raw_size = u32::from_be_bytes([s0, s1, s2, s3]);
        let (header, size) = match raw_size {
            0 => (8, self.bytes.len()),
            1 => match u64_at(self.bytes, 8).and_then(|v| usize::try_from(v).ok()) {
                Some(s) => (16, s),
                None => return Some(Err(())),
            },
            _ => (8, raw_size as usize),
        };
        let Some(body) = self.bytes.get(header..size) else {
            return Some(Err(()));
        };
        self.bytes = &self.bytes[size..];
        Some(Ok(([k0, k1, k2, k3], body)))
    }
}

struct BoxCursor<'a> {
    head: &'a [u8],
    left: usize,
}

impl<'a> BoxCursor<'a> {
    #[inline]
    fn next_box(&mut self) -> Option<Result<([u8; 4], &'a [u8]), ()>> {
        let Some(&[s0, s1, s2, s3, k0, k1, k2, k3]) = self.head.first_chunk::<8>() else {
            return (self.left != self.head.len()).then_some(Err(()));
        };
        let raw_size = u32::from_be_bytes([s0, s1, s2, s3]);
        let kind = [k0, k1, k2, k3];
        let (header, size) = match raw_size {
            0 => (8, self.left),
            1 => match u64_at(self.head, 8).and_then(|v| usize::try_from(v).ok()) {
                Some(s) => (16, s),
                None => return Some(Err(())),
            },
            _ => (8, raw_size as usize),
        };
        if size == self.left && self.left > self.head.len() && kind == *b"mdat" {
            return None;
        }
        let Some(body) = self.head.get(header..size) else {
            return Some(Err(()));
        };
        let Some(next_left) = self.left.checked_sub(size) else {
            return Some(Err(()));
        };
        self.head = &self.head[size..];
        self.left = next_left;
        Some(Ok((kind, body)))
    }
}

#[inline]
fn array<const N: usize>(bytes: &[u8], at: usize) -> Option<[u8; N]> {
    bytes.get(at..)?.first_chunk().copied()
}

#[inline]
fn u32_at(bytes: &[u8], at: usize) -> Option<u32> {
    array(bytes, at).map(u32::from_be_bytes)
}

#[inline]
fn u64_at(bytes: &[u8], at: usize) -> Option<u64> {
    array(bytes, at).map(u64::from_be_bytes)
}

#[inline]
fn validate_boxes(bytes: &[u8]) -> bool {
    let mut cursor = ChildCursor::new(bytes);
    while let Some(item) = cursor.next_box() {
        if item.is_err() {
            return false;
        }
    }
    true
}

#[inline]
fn child<'a>(bytes: &'a [u8], kind: &[u8; 4]) -> Option<&'a [u8]> {
    let mut cursor = ChildCursor::new(bytes);
    let mut found = None;
    while let Some(item) = cursor.next_box() {
        let (known, body) = item.ok()?;
        if found.is_none() && &known == kind {
            found = Some(body);
        }
    }
    found
}

#[inline]
fn first_box_body(bytes: &[u8]) -> Option<&[u8]> {
    let mut cursor = ChildCursor::new(bytes);
    let first = cursor.next_box()?.ok()?.1;
    while let Some(item) = cursor.next_box() {
        item.ok()?;
    }
    Some(first)
}

/// When the tracks of a segment start and how long they last, for segments in the shape that the server makes: one
/// fragment, whole boxes, and an edit list that only takes the delay of the decoder away. Anything else is left to
/// FFmpeg. The head of the file is enough if it reaches the samples, which come last. `size` is that of the file.
pub fn timing(head: &[u8], size: usize) -> Option<Timing> {
    let mut top = BoxCursor { head, left: size };
    let (mut moov, mut moof) = (None, None);
    while let Some(item) = top.next_box() {
        let (kind, body) = item.ok()?;
        match &kind {
            b"moov" if moov.is_none() => moov = Some(body),
            b"moof" => {
                if moof.is_some() {
                    return None;
                }
                moof = Some(body);
            }
            _ => {}
        }
    }
    let (moov, moof) = (moov?, moof?);

    let (mut video, mut audio) = (None, None);
    let mut durations = TrackMap::new();
    let mut moov_cursor = ChildCursor::new(moov);
    while let Some(item) = moov_cursor.next_box() {
        let (kind, body) = item.ok()?;
        match &kind {
            b"trak" => {
                let track = header(body)?;
                match &track.handler {
                    b"vide" => _ = video.get_or_insert(track),
                    b"soun" => _ = audio.get_or_insert(track),
                    _ => {}
                }
            }
            b"mvex" => {
                if validate_boxes(body) {
                    let mut mvex = ChildCursor::new(body);
                    while let Some(Ok((trex_kind, trex))) = mvex.next_box() {
                        if &trex_kind == b"trex" {
                            durations.insert(u32_at(trex, 4)?, u32_at(trex, 12)?);
                        }
                    }
                }
            }
            _ => {}
        }
    }

    let mut tracks = TrackMap::new();
    let mut moof_cursor = ChildCursor::new(moof);
    while let Some(item) = moof_cursor.next_box() {
        let (kind, body) = item.ok()?;
        if &kind == b"traf" {
            let (id, fragment) = track_fragment(body, &durations)?;
            if tracks.insert(id, fragment).is_some() {
                return None;
            }
        }
    }

    let mut result = Timing { audio: None, video: None, codec: None };
    if let Some(track) = video {
        result.codec = Some(track.entry.and_then(Codec::new)?);
        result.video = times(&track, track.edit, &tracks)?;
    }
    if let Some(track) = audio {
        if track.edit != 0 && track.aac_rate != Some(track.timescale) {
            return None;
        }
        result.audio = times(&track, 0, &tracks)?;
    }
    let mut starts = [result.audio, result.video].into_iter().flatten().map(|track| track.start).peekable();
    starts.peek()?;
    starts.all(|start| start >= 0.0).then_some(result)
}

/// The times of a track, or none when the part has no samples of it.
fn times(track: &Header, edit: i64, fragments: &TrackMap<Fragment>) -> Option<Option<Track>> {
    let Some((fragment, first)) = fragments.get(track.id).and_then(|known| Some((known, known.first?))) else {
        return Some(None);
    };
    let start = first.checked_sub(edit)?;
    let duration = fragment.end.checked_sub(start)?.max(0);
    let scale = f64::from(track.timescale);
    Some(Some(Track { start: start as f64 / scale, duration: duration as f64 / scale }))
}

fn header(trak: &[u8]) -> Option<Header> {
    let (mut tkhd, mut mdia, mut edts) = (None, None, None);
    let mut cursor = ChildCursor::new(trak);
    while let Some(item) = cursor.next_box() {
        let (kind, body) = item.ok()?;
        match &kind {
            b"tkhd" if tkhd.is_none() => tkhd = Some(body),
            b"mdia" if mdia.is_none() => mdia = Some(body),
            b"edts" if edts.is_none() => edts = Some(body),
            _ => {}
        }
    }
    let after_dates = |body: &[u8]| u32_at(body, if *body.first()? == 1 { 20 } else { 12 });
    let id = after_dates(tkhd?)?;
    let (mut mdhd, mut hdlr, mut minf) = (None, None, None);
    let mut mdia_cursor = ChildCursor::new(mdia?);
    while let Some(item) = mdia_cursor.next_box() {
        let (kind, body) = item.ok()?;
        match &kind {
            b"mdhd" if mdhd.is_none() => mdhd = Some(body),
            b"hdlr" if hdlr.is_none() => hdlr = Some(body),
            b"minf" if minf.is_none() => minf = Some(body),
            _ => {}
        }
    }
    let timescale = after_dates(mdhd?).filter(|&timescale| timescale > 0)?;
    let handler = array(hdlr?, 8)?;
    let samples = minf.and_then(|minf| child(child(minf, b"stbl")?, b"stsd"));
    let samples = samples.filter(|samples| u32_at(samples, 4).is_some_and(|count| count > 0));
    let entry = samples.and_then(|samples| array(samples, 12));
    let aac_rate = samples.filter(|_| handler == *b"soun" && entry == Some(*b"mp4a")).and_then(aac_rate);
    let edit = match edts.and_then(|edts| child(edts, b"elst")) {
        Some(list) => edit(list)?,
        None => 0,
    };
    Some(Header { id, timescale, handler, entry, edit, aac_rate })
}

/// Where the only entry of an edit list begins to play. It must run to the end at the usual speed.
fn edit(list: &[u8]) -> Option<i64> {
    let is_long = *list.first()? == 1;
    let (length, start, rate) = if is_long {
        (u64_at(list, 8)?, u64_at(list, 16)? as i64, u32_at(list, 24)?)
    } else {
        (u64::from(u32_at(list, 8)?), i64::from(u32_at(list, 12)? as i32), u32_at(list, 16)?)
    };
    (u32_at(list, 4)? == 1 && length == 0 && start >= 0 && rate == 0x0001_0000).then_some(start)
}

struct Bits<'a> {
    bytes: &'a [u8],
    at: usize,
}

impl Bits<'_> {
    fn read(&mut self, count: usize) -> Option<u32> {
        let mut value = 0;
        for at in self.at..self.at + count {
            value = value << 1 | u32::from(self.bytes.get(at / 8)? >> (7 - at % 8) & 1);
        }
        self.at += count;
        Some(value)
    }
}

/// The sample rate of plain AAC. FFmpeg takes the samples before the start away at the rate of the codec, which for
/// other kinds of AAC is not the rate of the track.
fn aac_rate(samples: &[u8]) -> Option<u32> {
    let entry = first_box_body(samples.get(8..)?)?;
    let esds = child(entry.get(28..).filter(|_| entry[8..10] == [0, 0])?, b"esds")?;
    let stream = descriptor(esds.get(4..)?, 0x03)?;
    let flags = *stream.get(2)?;
    let mut position = 3;
    if flags & 0x80 != 0 {
        position += 2;
    }
    if flags & 0x40 != 0 {
        position += 1 + usize::from(*stream.get(position)?);
    }
    if flags & 0x20 != 0 {
        position += 2;
    }
    let decoder = descriptor(stream.get(position..)?, 0x04)?;
    let config = descriptor(decoder.get(13..).filter(|_| decoder[0] == 0x40)?, 0x05)?;

    let mut bits = Bits { bytes: config, at: 0 };
    let is_low_complexity = bits.read(5)? == 2;
    let rate = *AAC_RATES.get(bits.read(4)? as usize)?;
    let has_channels = (1..=7).contains(&bits.read(4)?);
    let has_plain_frames = bits.read(3)? & 0b011 == 0;
    let is_plain = bits.at == config.len() * 8
        || (bits.read(11)? == 0x2b7
            && bits.read(5)? == 5
            && bits.read(1)? == 0
            && std::iter::from_fn(|| bits.read(1)).all(|bit| bit == 0));
    (is_low_complexity && has_channels && has_plain_frames && is_plain).then_some(rate)
}

fn descriptor(bytes: &[u8], tag: u8) -> Option<&[u8]> {
    let (_, rest) = bytes.split_first().filter(|(known, _)| **known == tag)?;
    let length = rest.iter().take(4).position(|byte| byte & 0x80 == 0)? + 1;
    let size = rest[..length].iter().fold(0, |size, byte| size << 7 | usize::from(byte & 0x7f));
    rest[length..].get(..size)
}

/// The bytes of a field that is there only with its flag.
#[inline]
fn field(flags: u32, flag: u32, size: usize) -> usize {
    if flags & flag == 0 { 0 } else { size }
}

fn track_fragment(traf: &[u8], durations: &TrackMap<u32>) -> Option<(u32, Fragment)> {
    let (mut tfhd, mut tfdt, mut first_trun) = (None, None, None);
    let mut trun_count = 0usize;
    let mut cursor = ChildCursor::new(traf);
    while let Some(item) = cursor.next_box() {
        let (kind, body) = item.ok()?;
        match &kind {
            b"tfhd" if tfhd.is_none() => tfhd = Some(body),
            b"tfdt" if tfdt.is_none() => tfdt = Some(body),
            b"trun" => {
                if first_trun.is_none() {
                    first_trun = Some(body);
                }
                trun_count += 1;
            }
            _ => {}
        }
    }
    let tfhd = tfhd?;
    let flags = u32_at(tfhd, 0)?;
    let id = u32_at(tfhd, 4)?;
    let duration = if flags & 0x8 == 0 {
        durations.get(id).copied()
    } else {
        Some(u32_at(tfhd, 8 + field(flags, 0x1, 8) + field(flags, 0x2, 4))?)
    };
    let tfdt = tfdt?;
    let start = if *tfdt.first()? == 1 { i64::try_from(u64_at(tfdt, 4)?).ok()? } else { i64::from(u32_at(tfdt, 4)?) };
    let mut fragment = Fragment { first: None, end: start, samples: 0 };
    if trun_count == 1 {
        if let Some(trun) = first_trun {
            add_run(trun, duration, &mut fragment)?;
        }
    } else if trun_count > 1 {
        let mut cursor = ChildCursor::new(traf);
        while let Some(Ok((kind, trun))) = cursor.next_box() {
            if &kind == b"trun" {
                add_run(trun, duration, &mut fragment)?;
            }
        }
    }
    Some((id, fragment))
}

fn add_run(trun: &[u8], default_duration: Option<u32>, fragment: &mut Fragment) -> Option<()> {
    let flags = u32_at(trun, 0)?;
    let count = u32_at(trun, 4)? as usize;
    fragment.samples += count;
    if fragment.samples > MAX_SAMPLES {
        return None;
    }
    let samples = trun.get(8 + field(flags, 0x1, 4) + field(flags, 0x4, 4)..)?;
    let (duration, offset) = (field(flags, 0x100, 4), field(flags, 0x800, 4));
    let size = duration + field(flags, 0x200, 4) + field(flags, 0x400, 4) + offset;
    let samples = samples.get(..count * size)?;
    if count == 0 {
        return Some(());
    }

    let mut total = if duration == 0 { i64::from(default_duration?) * count as i64 } else { 0 };
    let mut first_offset = 0;
    match (duration > 0, offset > 0) {
        (true, false) => {
            if size == 4 {
                let mut acc = 0u64;
                let (groups, tail) = samples.as_chunks::<16>();
                for g in groups {
                    acc += u64::from(u32::from_be_bytes([g[0], g[1], g[2], g[3]]))
                        + u64::from(u32::from_be_bytes([g[4], g[5], g[6], g[7]]))
                        + u64::from(u32::from_be_bytes([g[8], g[9], g[10], g[11]]))
                        + u64::from(u32::from_be_bytes([g[12], g[13], g[14], g[15]]));
                }
                for s in tail.chunks_exact(4) {
                    if let [b0, b1, b2, b3] = *s {
                        acc += u64::from(u32::from_be_bytes([b0, b1, b2, b3]));
                    }
                }
                total += acc as i64;
            } else if size == 8 {
                let mut acc = 0u64;
                let (groups, tail) = samples.as_chunks::<32>();
                for g in groups {
                    acc += u64::from(u32::from_be_bytes([g[0], g[1], g[2], g[3]]))
                        + u64::from(u32::from_be_bytes([g[8], g[9], g[10], g[11]]))
                        + u64::from(u32::from_be_bytes([g[16], g[17], g[18], g[19]]))
                        + u64::from(u32::from_be_bytes([g[24], g[25], g[26], g[27]]));
                }
                for s in tail.chunks_exact(8) {
                    if let [b0, b1, b2, b3, ..] = *s {
                        acc += u64::from(u32::from_be_bytes([b0, b1, b2, b3]));
                    }
                }
                total += acc as i64;
            } else {
                let mut acc = 0u64;
                for sample in samples.chunks_exact(size) {
                    if let [b0, b1, b2, b3, ..] = *sample {
                        acc += u64::from(u32::from_be_bytes([b0, b1, b2, b3]));
                    }
                }
                total += acc as i64;
            }
        }
        (false, true) => {
            let sign_at = size - 4;
            let mut signs = 0u8;
            if size == 8 {
                let (groups, tail) = samples.as_chunks::<32>();
                for g in groups {
                    signs |= g[4] | g[12] | g[20] | g[28];
                }
                for sample in tail.chunks_exact(8) {
                    signs |= sample[4];
                }
            } else {
                for sample in samples.chunks_exact(size) {
                    signs |= sample[sign_at];
                }
            }
            if signs & 0x80 != 0 {
                return None;
            }
            first_offset = i64::from(u32_at(samples, sign_at)?);
        }
        (true, true) => {
            let sign_at = size - 4;
            let mut signs = 0u8;
            let mut acc = 0u64;
            if size == 8 {
                let (groups, tail) = samples.as_chunks::<32>();
                for g in groups {
                    acc += u64::from(u32::from_be_bytes([g[0], g[1], g[2], g[3]]))
                        + u64::from(u32::from_be_bytes([g[8], g[9], g[10], g[11]]))
                        + u64::from(u32::from_be_bytes([g[16], g[17], g[18], g[19]]))
                        + u64::from(u32::from_be_bytes([g[24], g[25], g[26], g[27]]));
                    signs |= g[4] | g[12] | g[20] | g[28];
                }
                for sample in tail.chunks_exact(8) {
                    if let [d0, d1, d2, d3, o0, ..] = *sample {
                        acc += u64::from(u32::from_be_bytes([d0, d1, d2, d3]));
                        signs |= o0;
                    }
                }
            } else if size == 12 {
                let (groups, tail) = samples.as_chunks::<48>();
                for g in groups {
                    acc += u64::from(u32::from_be_bytes([g[0], g[1], g[2], g[3]]))
                        + u64::from(u32::from_be_bytes([g[12], g[13], g[14], g[15]]))
                        + u64::from(u32::from_be_bytes([g[24], g[25], g[26], g[27]]))
                        + u64::from(u32::from_be_bytes([g[36], g[37], g[38], g[39]]));
                    signs |= g[8] | g[20] | g[32] | g[44];
                }
                for sample in tail.chunks_exact(12) {
                    if let [d0, d1, d2, d3, ..] = *sample {
                        acc += u64::from(u32::from_be_bytes([d0, d1, d2, d3]));
                        signs |= sample[8];
                    }
                }
            } else {
                for sample in samples.chunks_exact(size) {
                    if let [d0, d1, d2, d3, ..] = *sample {
                        acc += u64::from(u32::from_be_bytes([d0, d1, d2, d3]));
                    }
                    signs |= sample[sign_at];
                }
            }
            if signs & 0x80 != 0 {
                return None;
            }
            total += acc as i64;
            first_offset = i64::from(u32_at(samples, sign_at)?);
        }
        (false, false) => {}
    }
    if fragment.first.is_none() {
        fragment.first = Some(fragment.end.checked_add(first_offset)?);
    }
    fragment.end = fragment.end.checked_add(total)?;
    Some(())
}
