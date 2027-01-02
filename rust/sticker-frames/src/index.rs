use std::collections::BTreeMap;

const HEADER: &[u8; 8] = b"bplist00";
const INDEX: [&[u8]; 4] = [b"dest", b"fps", b"startFrame", b"endFrame"];
const ENTRY: [&[u8]; 3] = [b"offset", b"length", b"finished"];
const FALSE: u8 = 8;
const TRUE: u8 = 9;
const NUMBER: u8 = 0x10;
const TEXT: u8 = 0x50;
const DICTIONARY: u8 = 0xD0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Entry {
    pub offset: i64,
    pub length: i64,
    pub finished: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Index {
    pub fps: i32,
    pub start_frame: i32,
    pub end_frame: i32,
    pub frames: BTreeMap<i64, Entry>,
}

impl Index {
    pub fn decode(stored: &[u8], frame_size: usize) -> Option<Self> {
        let list = List::new(stored)?;
        let [frames, numbers @ ..] = list.fields(list.top, INDEX)?;
        let [fps, start_frame, end_frame] = numbers.map(|object| list.number(object)?.try_into().ok());
        let mut index = Self { fps: fps?, start_frame: start_frame?, end_frame: end_frame?, frames: BTreeMap::new() };
        let max_length = i64::try_from(frame_size).ok()?;
        for (key, value) in list.pairs(frames)? {
            let frame = parse_i64(list.text(key)?)?;
            let [offset, length, finished] = list.fields(value, ENTRY)?;
            let (offset, length) = (list.number(offset)?, list.number(length)?);
            if offset < 0 || length <= 0 || length > max_length {
                return None;
            }
            offset.checked_add(length)?;
            let entry = Entry { offset, length, finished: list.flag(finished)? };
            if index.frames.insert(frame, entry).is_some() {
                return None;
            }
        }
        Some(index)
    }

    pub fn encode(&self) -> Vec<u8> {
        let count = self.frames.len();
        let reference = width(count * 4 + 14);
        let mut out = Output {
            bytes: Vec::with_capacity(128 + count * (20 + reference * 8)),
            offsets: Vec::with_capacity(count * 4 + 14),
            reference,
        };
        out.bytes.extend_from_slice(HEADER);
        let index = INDEX.map(|name| out.text(name));
        let entry = ENTRY.map(|name| out.text(name));
        let flags = [FALSE, TRUE].map(|flag| out.object(&[flag]));
        let (mut keys, mut values) = (Vec::with_capacity(count), Vec::with_capacity(count));
        let mut buf = [0u8; 20];
        for (frame, Entry { offset, length, finished }) in &self.frames {
            keys.push(out.text(format_i64(*frame, &mut buf)));
            let fields = [out.number(*offset), out.number(*length), flags[usize::from(*finished)]];
            values.push(out.dictionary(&entry, &fields));
        }
        let frames = out.dictionary(&keys, &values);
        let [fps, start, end] = [self.fps, self.start_frame, self.end_frame].map(|value| out.number(value.into()));
        let top = out.dictionary(&index, &[frames, fps, start, end]);
        out.finish(top)
    }
}

#[inline(always)]
fn format_i64(value: i64, buf: &mut [u8; 20]) -> &[u8] {
    let mut mag = value.unsigned_abs();
    let mut pos = buf.len();
    loop {
        pos -= 1;
        buf[pos] = b'0' + (mag % 10) as u8;
        mag /= 10;
        if mag == 0 {
            break;
        }
    }
    if value < 0 {
        pos -= 1;
        buf[pos] = b'-';
    }
    &buf[pos..]
}

fn parse_i64(bytes: &[u8]) -> Option<i64> {
    if bytes.is_empty() {
        return None;
    }
    if bytes[0] == b'-' || bytes[0] == b'+' {
        return str::from_utf8(bytes).ok()?.parse().ok();
    }
    let mut value = 0i64;
    for &b in bytes {
        let digit = b.wrapping_sub(b'0');
        if digit >= 10 {
            return None;
        }
        value = value.checked_mul(10)?.checked_add(i64::from(digit))?;
    }
    Some(value)
}

struct List<'a> {
    objects: &'a [u8],
    offsets: &'a [u8],
    offset: usize,
    reference: usize,
    top: usize,
}

impl<'a> List<'a> {
    fn new(bytes: &'a [u8]) -> Option<Self> {
        let (rest, trailer) = bytes.split_last_chunk::<32>()?;
        let (offset, reference) = (usize::from(trailer[6]), usize::from(trailer[7]));
        let [count, top, table] = [8, 16, 24].map(|at| unsigned(&trailer[at..at + 8]));
        let (objects, offsets) = rest.split_at_checked(table?)?;
        let fits = |size: usize, limit: usize| size > 0 && (size >= 8 || limit >> (size * 8) == 0);
        let is_whole =
            count?.checked_mul(offset) == Some(offsets.len()) && fits(offset, table?) && fits(reference, count?);
        let is_inside = |place: &[u8]| unsigned(place).is_some_and(|at| (HEADER.len()..objects.len()).contains(&at));
        (objects.starts_with(HEADER) && is_whole && offsets.chunks_exact(offset).all(is_inside)).then_some(Self {
            objects,
            offsets,
            offset,
            reference,
            top: top?,
        })
    }

    fn object(&self, object: usize) -> Option<(u8, &'a [u8])> {
        let start = object.checked_mul(self.offset)?;
        let at = unsigned(self.offsets.get(start..start.checked_add(self.offset)?)?)?;
        let (&marker, rest) = self.objects.get(at..)?.split_first()?;
        Some((marker, rest))
    }

    #[inline(always)]
    fn number(&self, object: usize) -> Option<i64> {
        let (marker, rest) = self.object(object)?;
        integer(marker, rest).map(|(value, _)| value)
    }

    fn flag(&self, object: usize) -> Option<bool> {
        match self.object(object)?.0 {
            FALSE => Some(false),
            TRUE => Some(true),
            _ => None,
        }
    }

    #[inline(always)]
    fn sized(&self, object: usize, kind: u8) -> Option<(usize, &'a [u8])> {
        let (marker, rest) = self.object(object)?;
        match marker.checked_sub(kind)? {
            size @ 0..15 => Some((size.into(), rest)),
            15 => {
                let (&marker, rest) = rest.split_first()?;
                let (size, rest) = integer(marker, rest)?;
                Some((size.try_into().ok()?, rest))
            }
            _ => None,
        }
    }

    #[inline(always)]
    fn text(&self, object: usize) -> Option<&'a [u8]> {
        let (size, rest) = self.sized(object, TEXT)?;
        rest.get(..size)
    }

    fn pairs(&self, object: usize) -> Option<impl Iterator<Item = (usize, usize)>> {
        let (size, rest) = self.sized(object, DICTIONARY)?;
        let half = size.checked_mul(self.reference)?;
        let (keys, values) = rest.get(..half.checked_mul(2)?)?.split_at(half);
        let references =
            |bytes: &'a [u8]| bytes.chunks_exact(self.reference).map(|part| unsigned(part).unwrap_or(usize::MAX));
        Some(references(keys).zip(references(values)))
    }

    fn fields<const COUNT: usize>(&self, object: usize, names: [&[u8]; COUNT]) -> Option<[usize; COUNT]> {
        let mut found = [None; COUNT];
        for (key, value) in self.pairs(object)?.take(COUNT + 1) {
            let name = self.text(key)?;
            let place = &mut found[names.iter().position(|other| *other == name)?];
            if place.replace(value).is_some() {
                return None;
            }
        }
        found.iter().all(Option::is_some).then(|| found.map(Option::unwrap_or_default))
    }
}

fn unsigned(bytes: &[u8]) -> Option<usize> {
    match bytes {
        [one] => Some(usize::from(*one)),
        [a, b] => Some(usize::from(u16::from_be_bytes([*a, *b]))),
        [a, b, c, d] => u32::from_be_bytes([*a, *b, *c, *d]).try_into().ok(),
        _ => bytes.iter().try_fold(0usize, |value, &byte| Some(value.checked_mul(256)? | usize::from(byte))),
    }
}

fn integer(marker: u8, rest: &[u8]) -> Option<(i64, &[u8])> {
    let size = marker.checked_sub(NUMBER).filter(|&size| size < 4)?;
    let (bytes, rest) = rest.split_at_checked(1 << size)?;
    Some((bytes.iter().fold(0, |value, &byte| value << 8 | i64::from(byte)), rest))
}

struct Output {
    bytes: Vec<u8>,
    offsets: Vec<usize>,
    reference: usize,
}

impl Output {
    fn object(&mut self, bytes: &[u8]) -> usize {
        self.offsets.push(self.bytes.len());
        self.bytes.extend_from_slice(bytes);
        self.offsets.len() - 1
    }

    #[inline(always)]
    fn integer(&mut self, value: i64) {
        let size = if value < 0 { 8 } else { width(value as usize) };
        self.bytes.push(NUMBER | size.trailing_zeros() as u8);
        self.unsigned(value as usize, size);
    }

    #[inline(always)]
    fn unsigned(&mut self, value: usize, size: usize) {
        match size {
            1 => self.bytes.push(value as u8),
            2 => self.bytes.extend_from_slice(&(value as u16).to_be_bytes()),
            4 => self.bytes.extend_from_slice(&(value as u32).to_be_bytes()),
            _ => self.bytes.extend_from_slice(&(value as u64).to_be_bytes()),
        }
    }

    #[inline(always)]
    fn number(&mut self, value: i64) -> usize {
        let id = self.offsets.len();
        self.offsets.push(self.bytes.len());
        self.integer(value);
        id
    }

    #[inline(always)]
    fn sized(&mut self, kind: u8, size: usize) -> usize {
        let id = self.offsets.len();
        self.offsets.push(self.bytes.len());
        self.bytes.push(kind | size.min(15) as u8);
        if size >= 15 {
            self.integer(size as i64);
        }
        id
    }

    #[inline(always)]
    fn text(&mut self, text: &[u8]) -> usize {
        let object = self.sized(TEXT, text.len());
        self.bytes.extend_from_slice(text);
        object
    }

    #[inline(always)]
    fn dictionary(&mut self, keys: &[usize], values: &[usize]) -> usize {
        let object = self.sized(DICTIONARY, keys.len());
        let total = (keys.len() + values.len()) * self.reference;
        self.bytes.reserve(total);
        match self.reference {
            1 => {
                for &reference in keys.iter().chain(values) {
                    self.bytes.push(reference as u8);
                }
            }
            2 => {
                for &reference in keys.iter().chain(values) {
                    self.bytes.extend_from_slice(&(reference as u16).to_be_bytes());
                }
            }
            4 => {
                for &reference in keys.iter().chain(values) {
                    self.bytes.extend_from_slice(&(reference as u32).to_be_bytes());
                }
            }
            _ => {
                for &reference in keys.iter().chain(values) {
                    self.bytes.extend_from_slice(&(reference as u64).to_be_bytes());
                }
            }
        }
        object
    }

    fn finish(mut self, top: usize) -> Vec<u8> {
        let (table, count) = (self.bytes.len(), self.offsets.len());
        let offset = width(table);
        self.bytes.reserve(count * offset + 32);
        let offsets = std::mem::take(&mut self.offsets);
        match offset {
            1 => {
                for place in offsets {
                    self.bytes.push(place as u8);
                }
            }
            2 => {
                for place in offsets {
                    self.bytes.extend_from_slice(&(place as u16).to_be_bytes());
                }
            }
            4 => {
                for place in offsets {
                    self.bytes.extend_from_slice(&(place as u32).to_be_bytes());
                }
            }
            _ => {
                for place in offsets {
                    self.bytes.extend_from_slice(&(place as u64).to_be_bytes());
                }
            }
        }
        self.bytes.extend_from_slice(&[0, 0, 0, 0, 0, 0, offset as u8, self.reference as u8]);
        for value in [count, top, table] {
            self.bytes.extend_from_slice(&(value as u64).to_be_bytes());
        }
        self.bytes
    }
}

fn width(largest: usize) -> usize {
    match largest {
        0..=0xFF => 1,
        0x100..=0xFFFF => 2,
        0x1_0000..=0xFFFF_FFFF => 4,
        _ => 8,
    }
}
