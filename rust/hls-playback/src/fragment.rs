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

/// The time that a part covers. It starts with its sound, because the sound runs on from part to part, and ends with
/// the later track: the sound of a video can stop before the picture does.
pub fn part_range(audio: Option<Track>, video: Option<Track>) -> Option<(f64, f64)> {
    let mut tracks = [audio, video].into_iter().flatten().filter(|track| track.duration > 0.0);
    let first = tracks.next()?;
    let end = tracks.map(|track| track.start + track.duration).fold(first.start + first.duration, f64::max);
    Some((first.start, end))
}

struct Header {
    id: u32,
    timescale: u32,
    handler: [u8; 4],
    entry: Option<[u8; 4]>,
    edit: i64,
    aac_rate: Option<u32>,
}

struct Fragment {
    first: Option<i64>,
    end: i64,
    samples: usize,
}

type Box<'a> = ([u8; 4], &'a [u8]);

fn array<const N: usize>(bytes: &[u8], at: usize) -> Option<[u8; N]> {
    bytes.get(at..)?.first_chunk().copied()
}

fn u32_at(bytes: &[u8], at: usize) -> Option<u32> {
    array(bytes, at).map(u32::from_be_bytes)
}

fn u64_at(bytes: &[u8], at: usize) -> Option<u64> {
    array(bytes, at).map(u64::from_be_bytes)
}

/// Every box of the bytes, or nothing when one of them runs past the end.
fn boxes(bytes: &[u8]) -> Option<Vec<Box<'_>>> {
    boxes_of(bytes, bytes.len())
}

/// Every box but the samples of a file that has `left` bytes and begins with `head`. Nothing when a box runs past the
/// end of the file, or when the head leaves out more than the samples at the end.
fn boxes_of(mut head: &[u8], mut left: usize) -> Option<Vec<Box<'_>>> {
    let mut result = Vec::new();
    while let (Some(size), Some(kind)) = (u32_at(head, 0), array(head, 4)) {
        let (header, size) = match size {
            0 => (8, left),
            1 => (16, usize::try_from(u64_at(head, 8)?).ok()?),
            _ => (8, size as usize),
        };
        if size == left && left > head.len() && kind == *b"mdat" {
            return Some(result);
        }
        result.push((kind, head.get(header..size)?));
        (head, left) = (&head[size..], left.checked_sub(size)?);
    }
    (left == head.len()).then_some(result)
}

fn find<'a>(boxes: &[Box<'a>], kind: &[u8; 4]) -> Option<&'a [u8]> {
    boxes.iter().find(|(known, _)| known == kind).map(|&(_, body)| body)
}

fn child<'a>(bytes: &'a [u8], kind: &[u8; 4]) -> Option<&'a [u8]> {
    find(&boxes(bytes)?, kind)
}

/// When the tracks of a segment start and how long they last, for segments in the shape that the server makes: one
/// fragment, whole boxes, and an edit list that only takes the delay of the decoder away. Anything else is left to
/// FFmpeg. The head of the file is enough if it reaches the samples, which come last. `size` is that of the file.
pub fn timing(head: &[u8], size: usize) -> Option<Timing> {
    let top = boxes_of(head, size)?;
    let moov = boxes(find(&top, b"moov")?)?;
    let mut fragments = top.iter().filter(|(kind, _)| kind == b"moof");
    let (moof, None) = (boxes(fragments.next()?.1)?, fragments.next()) else {
        return None;
    };

    let (mut video, mut audio) = (None, None);
    let mut durations = HashMap::new();
    for &(kind, body) in &moov {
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
                for (_, trex) in boxes(body).into_iter().flatten().filter(|(kind, _)| kind == b"trex") {
                    durations.insert(u32_at(trex, 4)?, u32_at(trex, 12)?);
                }
            }
            _ => {}
        }
    }

    let mut tracks = HashMap::new();
    for (_, traf) in moof.iter().filter(|(kind, _)| kind == b"traf") {
        let (id, fragment) = track_fragment(traf, &durations)?;
        if tracks.insert(id, fragment).is_some() {
            return None;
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
fn times(track: &Header, edit: i64, fragments: &HashMap<u32, Fragment>) -> Option<Option<Track>> {
    let Some((fragment, first)) = fragments.get(&track.id).and_then(|known| Some((known, known.first?))) else {
        return Some(None);
    };
    let start = first.checked_sub(edit)?;
    let duration = fragment.end.checked_sub(start)?.max(0);
    let scale = f64::from(track.timescale);
    Some(Some(Track { start: start as f64 / scale, duration: duration as f64 / scale }))
}

fn header(trak: &[u8]) -> Option<Header> {
    let trak = boxes(trak)?;
    let after_dates = |body: &[u8]| u32_at(body, if *body.first()? == 1 { 20 } else { 12 });
    let id = after_dates(find(&trak, b"tkhd")?)?;
    let mdia = boxes(find(&trak, b"mdia")?)?;
    let timescale = after_dates(find(&mdia, b"mdhd")?).filter(|&timescale| timescale > 0)?;
    let handler = array(find(&mdia, b"hdlr")?, 8)?;
    let samples = find(&mdia, b"minf").and_then(|minf| child(child(minf, b"stbl")?, b"stsd"));
    let samples = samples.filter(|samples| u32_at(samples, 4).is_some_and(|count| count > 0));
    let entry = samples.and_then(|samples| array(samples, 12));
    let aac_rate = samples.filter(|_| handler == *b"soun" && entry == Some(*b"mp4a")).and_then(aac_rate);
    let edit = match find(&trak, b"edts").and_then(|edts| child(edts, b"elst")) {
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
    let (_, entry) = *boxes(samples.get(8..)?)?.first()?;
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
fn field(flags: u32, flag: u32, size: usize) -> usize {
    if flags & flag == 0 { 0 } else { size }
}

fn track_fragment(traf: &[u8], durations: &HashMap<u32, u32>) -> Option<(u32, Fragment)> {
    let traf = boxes(traf)?;
    let tfhd = find(&traf, b"tfhd")?;
    let flags = u32_at(tfhd, 0)?;
    let id = u32_at(tfhd, 4)?;
    let duration = if flags & 0x8 == 0 {
        durations.get(&id).copied()
    } else {
        Some(u32_at(tfhd, 8 + field(flags, 0x1, 8) + field(flags, 0x2, 4))?)
    };
    let tfdt = find(&traf, b"tfdt")?;
    let start = if *tfdt.first()? == 1 { i64::try_from(u64_at(tfdt, 4)?).ok()? } else { i64::from(u32_at(tfdt, 4)?) };
    let mut fragment = Fragment { first: None, end: start, samples: 0 };
    for (_, trun) in traf.iter().filter(|(kind, _)| kind == b"trun") {
        add_run(trun, duration, &mut fragment)?;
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
    if duration + offset > 0 {
        let mut signs = 0;
        for sample in samples.chunks_exact(size) {
            if duration > 0 {
                total += i64::from(u32_at(sample, 0)?);
            }
            if offset > 0 {
                signs |= sample[size - 4];
            }
        }
        if signs & 0x80 != 0 {
            return None;
        }
        if offset > 0 {
            first_offset = i64::from(u32_at(samples, size - 4)?);
        }
    }
    if fragment.first.is_none() {
        fragment.first = Some(fragment.end.checked_add(first_offset)?);
    }
    fragment.end = fragment.end.checked_add(total)?;
    Some(())
}
