use crate::boxes::{Boxes, box_header, child, i64_at, u32_at};
use crate::sound::plain_aac_rate;
use std::collections::HashMap;

pub const MAXIMUM_SAMPLES: u32 = 1 << 16;

const NORMAL_RATE: u32 = 0x0001_0000;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Span {
    pub start: f64,
    pub duration: f64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Codec {
    H264,
    Hevc,
    Av1,
    Vp9,
    Vp8,
}

impl Codec {
    fn of(entry: [u8; 4]) -> Option<Self> {
        match &entry {
            b"avc1" | b"avc3" => Some(Self::H264),
            b"hvc1" | b"hev1" => Some(Self::Hevc),
            b"av01" => Some(Self::Av1),
            b"vp09" => Some(Self::Vp9),
            b"vp08" => Some(Self::Vp8),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Timing {
    pub audio: Option<Span>,
    pub video: Option<Span>,
    pub codec: Option<Codec>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum PartTiming {
    Known(Timing),
    Unknown,
    NeedsBytes(u64),
}

pub fn part_timing(bytes: &[u8], length: u64) -> PartTiming {
    let found = match movie_and_fragment(bytes, length) {
        Ok(found) => found,
        Err(needed) => return PartTiming::NeedsBytes(needed),
    };
    found.and_then(|[movie, fragment]| timing(movie, fragment)).map_or(PartTiming::Unknown, PartTiming::Known)
}

fn movie_and_fragment(bytes: &[u8], length: u64) -> Result<Option<[&[u8]; 2]>, u64> {
    let held = |start: u64, end: u64| {
        let range = usize::try_from(start).ok().zip(usize::try_from(end).ok());
        range.and_then(|(start, end)| bytes.get(start..end)).ok_or(end)
    };
    let (mut movie, mut fragment) = (None, None);
    let mut position = 0;
    while length.saturating_sub(position) >= 8 {
        let left = length - position;
        let Some((name, start, size)) = box_header(held(position, position + left.min(16))?, left) else {
            return Ok(None);
        };
        let body = (position + start, position + size);
        match &name {
            b"moov" if movie.is_none() => movie = Some(body),
            b"moof" if fragment.is_some() => return Ok(None),
            b"moof" => fragment = Some(body),
            _ => {}
        }
        position += size;
    }
    let (Some(movie), Some(fragment)) = (movie, fragment) else {
        return Ok(None);
    };
    Ok(Some([held(movie.0, movie.1)?, held(fragment.0, fragment.1)?]))
}

fn timing(movie: &[u8], fragment: &[u8]) -> Option<Timing> {
    let (movie, fragment) = (Boxes::all(movie)?, Boxes::all(fragment)?);
    let (mut video, mut audio) = (None, None);
    let mut durations = TrackMap::default();
    for (name, body) in movie {
        match &name {
            b"trak" => {
                let track = Track::read(body)?;
                match &track.handler {
                    b"vide" if video.is_none() => video = Some(track),
                    b"soun" if audio.is_none() => audio = Some(track),
                    _ => {}
                }
            }
            b"mvex" => {
                for (_, extends) in Boxes::all(body).into_iter().flatten().filter(|(name, _)| name == b"trex") {
                    durations.insert(u32_at(extends, 4)?, u32_at(extends, 12)?);
                }
            }
            _ => {}
        }
    }

    let mut runs = TrackMap::default();
    for (_, body) in fragment.filter(|(name, _)| name == b"traf") {
        let (track, run) = Run::read(body, &durations)?;
        if runs.insert(track, run).is_some() {
            return None;
        }
    }

    let mut timing = Timing { audio: None, video: None, codec: None };
    if let Some(track) = video {
        timing.codec = Some(track.entry.and_then(Codec::of)?);
        timing.video = track.span(&runs, track.edit)?;
    }
    if let Some(track) = audio {
        if track.edit != 0 && track.plain_aac_rate != Some(track.timescale) {
            return None;
        }
        timing.audio = track.span(&runs, 0)?;
    }
    let spans = [timing.audio, timing.video];
    let is_known = spans.iter().any(Option::is_some) && spans.iter().flatten().all(|span| span.start >= 0.0);
    is_known.then_some(timing)
}

struct Track {
    id: u32,
    timescale: u32,
    handler: [u8; 4],
    entry: Option<[u8; 4]>,
    edit: i64,
    plain_aac_rate: Option<u32>,
}

impl Track {
    fn read(body: &[u8]) -> Option<Self> {
        let [header, media, edits] = Boxes::all(body)?.first([b"tkhd", b"mdia", b"edts"]);
        let [media_header, handler, information] = Boxes::all(media?)?.first([b"mdhd", b"hdlr", b"minf"]);
        let after_times = |header: &[u8]| u32_at(header, if *header.first()? == 1 { 20 } else { 12 });
        let mut track = Self {
            id: after_times(header?)?,
            timescale: after_times(media_header?).filter(|&timescale| timescale > 0)?,
            handler: u32_at(handler?, 8)?.to_be_bytes(),
            entry: None,
            edit: 0,
            plain_aac_rate: None,
        };
        let samples = information.and_then(|body| child(body, b"stbl")).and_then(|body| child(body, b"stsd"));
        if let Some(samples) = samples.filter(|body| u32_at(body, 4).is_some_and(|count| count > 0)) {
            track.entry = u32_at(samples, 12).map(u32::to_be_bytes);
            if track.handler == *b"soun" && track.entry == Some(*b"mp4a") {
                track.plain_aac_rate = samples.get(8..).and_then(plain_aac_rate);
            }
        }
        if let Some(edits) = edits.and_then(|body| child(body, b"elst")) {
            track.edit = edit_start(edits)?;
        }
        Some(track)
    }

    fn span(&self, runs: &TrackMap<Run>, edit: i64) -> Option<Option<Span>> {
        let Some((first, run)) = runs.get(self.id).and_then(|run| Some((run.first?, run))) else {
            return Some(None);
        };
        let start = first - edit;
        let duration = run.end.checked_sub(start)?.max(0);
        let timescale = f64::from(self.timescale);
        Some(Some(Span { start: start as f64 / timescale, duration: duration as f64 / timescale }))
    }
}

fn edit_start(edits: &[u8]) -> Option<i64> {
    let version = *edits.first()?;
    if u32_at(edits, 4)? != 1 {
        return None;
    }
    let (duration, start, rate) = if version == 1 {
        (i64_at(edits, 8)?, i64_at(edits, 16)?, u32_at(edits, 24)?)
    } else {
        (i64::from(u32_at(edits, 8)?), i64::from(u32_at(edits, 12)?.cast_signed()), u32_at(edits, 16)?)
    };
    (duration == 0 && start >= 0 && rate == NORMAL_RATE).then_some(start)
}

struct Run {
    first: Option<i64>,
    end: i64,
    samples: u32,
}

impl Run {
    fn read(body: &[u8], durations: &TrackMap<u32>) -> Option<(u32, Self)> {
        let boxes = Boxes::all(body)?;
        let [header, decode_time] = boxes.clone().first([b"tfhd", b"tfdt"]);
        let header = header?;
        let flags = u32_at(header, 0)?;
        let track = u32_at(header, 4)?;
        let duration = if flags & 0x8 != 0 {
            let offset = 8 + if flags & 0x1 != 0 { 8 } else { 0 } + if flags & 0x2 != 0 { 4 } else { 0 };
            Some(u32_at(header, offset)?)
        } else {
            durations.get(track).copied()
        };
        let decode_time = decode_time?;
        let start = match decode_time.first()? {
            1 => i64_at(decode_time, 4).filter(|&time| time >= 0)?,
            _ => i64::from(u32_at(decode_time, 4)?),
        };
        let mut run = Self { first: None, end: start, samples: 0 };
        for (_, samples) in boxes.filter(|(name, _)| name == b"trun") {
            run.add(samples, duration)?;
        }
        Some((track, run))
    }

    fn add(&mut self, body: &[u8], default_duration: Option<u32>) -> Option<()> {
        let flags = u32_at(body, 0)?;
        let count = u32_at(body, 4).filter(|&count| count <= MAXIMUM_SAMPLES - self.samples)?;
        let start = 8 + if flags & 0x1 != 0 { 4 } else { 0 } + if flags & 0x4 != 0 { 4 } else { 0 };
        let samples = body.get(start..)?;
        let words = (flags >> 8 & 0xf).count_ones() as usize;
        let samples = samples.get(..count as usize * words * 4)?;
        self.samples += count;
        if count == 0 {
            return Some(());
        }
        let (has_duration, has_delay) = (flags & 0x100 != 0, flags & 0x800 != 0);
        let (durations, delays) = match words {
            _ if !has_duration && !has_delay => (0, 0),
            1 => sums::<4>(samples),
            2 => sums::<8>(samples),
            3 => sums::<12>(samples),
            _ => sums::<16>(samples),
        };
        let length = if has_duration { durations } else { i64::from(count) * i64::from(default_duration?) };
        let mut delay = 0;
        if has_delay {
            if delays & 0x8000_0000 != 0 {
                return None;
            }
            delay = i64::from(u32_at(samples, words * 4 - 4)?);
        }
        if self.first.is_none() {
            self.first = Some(self.end.checked_add(delay)?);
        }
        self.end = self.end.checked_add(length)?;
        Some(())
    }
}

fn sums<const SIZE: usize>(samples: &[u8]) -> (i64, u32) {
    let word = |sample: &[u8; SIZE], at: usize| {
        u32::from_be_bytes([sample[at], sample[at + 1], sample[at + 2], sample[at + 3]])
    };
    samples.as_chunks::<SIZE>().0.iter().fold((0, 0), |(durations, delays), sample| {
        (durations + i64::from(word(sample, 0)), delays | word(sample, SIZE - 4))
    })
}

struct TrackMap<T> {
    first: [Option<(u32, T)>; 2],
    others: HashMap<u32, T>,
}

impl<T> Default for TrackMap<T> {
    fn default() -> Self {
        Self { first: [None, None], others: HashMap::new() }
    }
}

impl<T> TrackMap<T> {
    fn get(&self, track: u32) -> Option<&T> {
        let near = self.first.iter().flatten().find(|(id, _)| *id == track).map(|(_, value)| value);
        near.or_else(|| self.others.get(&track))
    }

    fn insert(&mut self, track: u32, value: T) -> Option<T> {
        for slot in &mut self.first {
            if slot.as_ref().is_none_or(|(id, _)| *id == track) {
                return slot.replace((track, value)).map(|(_, value)| value);
            }
        }
        self.others.insert(track, value)
    }
}
