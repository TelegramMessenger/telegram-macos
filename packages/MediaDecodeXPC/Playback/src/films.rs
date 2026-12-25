use crate::{Batch, Input, boxes, colour::Colour, edits::{as_written, edited_or_as_written}, put, store::{self, Store}, video::{Step, Video, halves, micros}};
use re_mp4::{Sample, StsdBoxContent};
use std::{
    collections::HashMap,
    ops::Range,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, LazyLock, Mutex, MutexGuard, PoisonError},
};

const MAX_FILMS: usize = 64;
const MAX_BLOCKS: usize = 64;
const MAX_CHILDREN: usize = 4096;
const DONE: u64 = 0;
const MISSING: u64 = 1;
const ENDED: u64 = 2;

struct Shown {
    start: u64,
    pts: i64,
    duration: u64,
    timescale: u64,
}

struct Film {
    video: Video,
    shown: Vec<Shown>,
    end: u64,
    from: u64,
    facts: Vec<u64>,
}

fn child(store: &Store, inside: Range<u64>, name: &[u8; 4], mut skipped: usize) -> Option<Range<u64>> {
    let mut at = inside.start;
    for _ in 0..MAX_CHILDREN {
        if at.checked_add(8)? > inside.end {
            return None;
        }
        let head = store.range(at, 8)?;
        let (kind, short) = (&head[4..], u32::from_be_bytes(head[..4].try_into().ok()?));
        let (start, size) = match short {
            0 => (8, inside.end - at),
            1 => (16, u64::from_be_bytes(store.range(at + 8, 8)?.try_into().ok()?)),
            _ => (8, short.into()),
        };
        let end = at.checked_add(size)?;
        if size < start || end > inside.end {
            return None;
        }
        if kind == name {
            if skipped == 0 {
                return Some(at + start..end);
            }
            skipped -= 1;
        }
        at = end;
    }
    None
}

fn sample_entry(store: &Store, track: usize) -> Option<Range<u64>> {
    let moov = child(store, 0..store.size(), b"moov", 0)?;
    let mut inside = child(store, moov, b"trak", track)?;
    for name in [b"mdia", b"minf", b"stbl", b"stsd"] {
        inside = child(store, inside, name, 0)?;
    }
    let entry = child(store, inside.start.checked_add(8)?..inside.end, b"avc1", 0)?;
    Some(entry.start.checked_add(78)?..entry.end)
}

fn aspect(store: &Store, entry: &Range<u64>) -> Option<(u32, u32)> {
    let sides = store.range(child(store, entry.clone(), b"pasp", 0)?.start, 8)?;
    let [across, down] = [0, 4].map(|at| u32::from_be_bytes([sides[at], sides[at + 1], sides[at + 2], sides[at + 3]]));
    (across > 0 && down > 0).then_some((across, down))
}

fn codes(store: &Store, entry: &Range<u64>) -> Option<([u16; 3], bool)> {
    let bytes = store.range(child(store, entry.clone(), b"colr", 0)?.start, 11)?;
    let code = |at: usize| u16::from_be_bytes([bytes[at], bytes[at + 1]]);
    (&bytes[..4] == b"nclx").then(|| ([code(4), code(6), code(8)], bytes[10] & 0x80 != 0))
}

fn colours(header: &Colour, kept: Option<([u16; 3], bool)>, (width, height): (u32, u32)) -> [u64; 4] {
    let own = [header.primaries, header.transfer, header.matrix].map(u16::from);
    let ([primaries, transfer, matrix], is_full) = match kept {
        Some((codes, is_full)) if own == [2; 3] => (codes, is_full || header.is_full_range),
        _ => (own, header.is_full_range),
    };
    if [primaries, transfer, matrix] == [2; 3] {
        let is_hd = width >= 705 || height > 576;
        return [if is_hd { 2 } else { 1 }, if is_hd { 1 } else { 2 }, 1, is_full.into()];
    }
    let matrix = match matrix {
        1 => 2,
        9 | 10 => 3,
        _ => 1,
    };
    let primaries = match primaries {
        9 => 3,
        6 => 2,
        _ => 1,
    };
    let transfer = match transfer {
        16 => 3,
        18 => 4,
        13 => 2,
        _ => 1,
    };
    [matrix, primaries, transfer, is_full.into()]
}

impl Film {
    fn open(store: &Store, checked: &mut boxes::Total, tape: &mut Vec<u8>, ignores_edits: bool) -> Option<Self> {
        if store.range(4, 4)? != b"ftyp" {
            return None;
        }
        let mp4 = store::movie(store, checked, tape)?;
        let (video, id) = Video::track(&mp4, u32::MAX, 1_000_000, if ignores_edits { as_written } else { edited_or_as_written })?;
        let track = mp4.moov.traks.iter().position(|trak| trak.tkhd.track_id == id)?;
        if let StsdBoxContent::Avc1(avc) = &mp4.moov.traks[track].mdia.minf.stbl.stsd.contents
            && !avc.avcc.contents.sequence_parameter_sets.iter().all(|unit| Colour::is_decodable(&unit.bytes))
        {
            return None;
        }
        let entry = sample_entry(store, track);
        let (across, down) = entry.as_ref().and_then(|entry| aspect(store, entry)).or(video.colour.aspect.map(|sides| (sides.0.into(), sides.1.into()))).unwrap_or((1, 1));
        let kept = entry.as_ref().and_then(|entry| codes(store, entry));
        if store.has_missing() {
            return None;
        }
        let mut shown: Vec<_> = video.samples.iter().filter_map(|sample| {
            let start = u64::try_from(micros(sample.composition_timestamp, sample.timescale)).ok()?;
            Some(Shown { start, pts: sample.composition_timestamp, duration: sample.duration, timescale: sample.timescale })
        }).collect();
        shown.sort_unstable_by_key(|shown| shown.start);
        let scale = video.samples.first()?.timescale;
        let length = video.samples.iter().map(|sample| sample.duration).sum::<u64>();
        let header = &mp4.moov.mvhd;
        let whole = u64::try_from(micros(i64::try_from(header.duration).unwrap_or(0), header.timescale.into())).unwrap_or(0);
        let matrix = &mp4.moov.traks[track].tkhd.matrix;
        let mut facts = vec![video.size.0.into(), video.size.1.into(), video.duration.max(whole)];
        facts.extend([matrix.a, matrix.b, matrix.u, matrix.c, matrix.d, matrix.v, matrix.x, matrix.y, matrix.w].map(|value| i64::from(value) as u64));
        facts.extend([u64::from(across), down.into(), (video.samples.len() as u64).saturating_mul(scale), length]);
        facts.extend(colours(&video.colour, kept, video.size));
        facts.push((video.samples.len() * (size_of::<Sample>() + size_of::<Shown>() + 2 * size_of::<i64>())) as u64);
        Some(Self { end: video.duration, video, shown, from: 0, facts })
    }

    fn next(&mut self, store: &Store) -> Option<Vec<u8>> {
        let area = |size: (u32, u32)| size.0 as usize * size.1 as usize;
        let (size, half) = (self.video.size, halves(self.video.size));
        if self.from > self.end {
            return Some(ENDED.to_le_bytes().to_vec());
        }
        let planes = match self.video.write_frames(store, self.from, Batch::new(1, area(size) + 2 * area(half))) {
            Step::Frames(planes) => planes,
            Step::Missing => return missing(store),
            Step::Failed => return None,
        };
        store.missing();
        if planes.len() == 24 {
            self.from = u64::MAX;
            return Some(ENDED.to_le_bytes().to_vec());
        }
        let start = u64::from_le_bytes(planes[24..32].try_into().ok()?);
        let shown = &self.shown[self.shown.binary_search_by_key(&start, |shown| shown.start).ok()?];
        self.from = start + 1;
        let (luma, chroma) = planes[32..].split_at(area(size));
        let (blue, red) = chroma.split_at(area(half));
        let mut out = Vec::with_capacity(48 + luma.len() + chroma.len());
        [DONE, shown.pts as u64, shown.duration, shown.timescale, size.0.into(), size.1.into()].into_iter().for_each(|value| put(&mut out, value));
        out.extend_from_slice(luma);
        out.extend(blue.iter().zip(red).flat_map(|(blue, red)| [*blue, *red]));
        Some(out)
    }

    fn seek(&mut self, time: u64) -> Option<Vec<u8>> {
        self.video.seek(time)?;
        self.from = if time < self.end { time } else { u64::MAX };
        Some(DONE.to_le_bytes().to_vec())
    }
}

fn missing(store: &Store) -> Option<Vec<u8>> {
    store.missing().map(|part| [MISSING, part.offset, part.length].into_iter().flat_map(u64::to_le_bytes).collect())
}

struct Stream {
    store: Store,
    ignores_edits: bool,
    checked: boxes::Total,
    tape: Vec<u8>,
    film: Option<Film>,
    reply: Vec<u8>,
}

impl Stream {
    fn answer(&mut self, command: u64, mut input: Input<'_>) -> Option<Vec<u8>> {
        if command == 2 {
            let offset = input.u64()?;
            return self.store.provide(offset, input.0).then(|| DONE.to_le_bytes().to_vec());
        }
        if self.film.is_none() {
            let film = Film::open(&self.store, &mut self.checked, &mut self.tape, self.ignores_edits);
            if self.store.has_missing() {
                return missing(&self.store);
            }
            self.film = Some(film?);
            self.tape = Vec::new();
        }
        let film = self.film.as_mut()?;
        match command {
            3 => Some([DONE].iter().chain(&film.facts).flat_map(|value| value.to_le_bytes()).collect()),
            4 => film.next(&self.store),
            5 => film.seek(input.u64()?),
            _ => None,
        }
    }
}

static FILMS: LazyLock<Mutex<HashMap<u64, Arc<Mutex<Stream>>>>> = LazyLock::new(Default::default);

fn lock<T>(value: &Mutex<T>) -> MutexGuard<'_, T> {
    value.lock().unwrap_or_else(PoisonError::into_inner)
}

fn stream(id: u64) -> Option<Arc<Mutex<Stream>>> {
    lock(&FILMS).get(&id).cloned()
}

fn perform(request: &[u8]) -> Option<(u64, Vec<u8>)> {
    let mut input = Input(request);
    let (command, id) = (input.u64()?, input.u64()?);
    if command == 1 {
        let (size, ignores_edits) = (input.u64()?, input.u64()? == 1);
        let mut films = lock(&FILMS);
        if size == 0 || films.len() >= MAX_FILMS || films.contains_key(&id) {
            return None;
        }
        let stream = Stream { store: Store::holding(size, MAX_BLOCKS), ignores_edits, checked: Default::default(), tape: Vec::new(), film: None, reply: Vec::new() };
        films.insert(id, Arc::new(Mutex::new(stream)));
        return Some((id, DONE.to_le_bytes().to_vec()));
    }
    if command == 6 {
        lock(&FILMS).remove(&id);
        return None;
    }
    let stream = stream(id)?;
    let reply = catch_unwind(AssertUnwindSafe(|| lock(&stream).answer(command, input))).ok().flatten()?;
    Some((id, reply))
}

pub fn answer(request: &[u8]) -> Option<Vec<u8>> {
    perform(request).map(|(_, reply)| reply)
}

pub(crate) fn keep(request: &[u8]) -> u64 {
    let Some((id, reply)) = perform(request) else { return 0 };
    let count = reply.len() as u64;
    if let Some(stream) = stream(id) {
        lock(&stream).reply = reply;
    }
    count
}

pub(crate) fn take(id: u64, out: &mut [u8]) -> bool {
    let Some(reply) = stream(id).map(|stream| std::mem::take(&mut lock(&stream).reply)) else { return false };
    let fits = out.len() == reply.len();
    if fits {
        out.copy_from_slice(&reply);
    }
    fits
}
