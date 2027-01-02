use crate::{Decoder, LARGEST_SOUND, checksum};
use std::ops::Range;

const HEAD: usize = 27;
const MARK: &[u8] = b"OggS\0";
const CONTINUES: u8 = 1;
const FIRST: u8 = 2;
const LAST: u8 = 4;

#[derive(Clone, Copy, Debug)]
struct Lace {
    size: u8,
    starts: bool,
    position: i64,
}

#[derive(Clone, Debug)]
pub struct Pages {
    serial: u32,
    number: u32,
    position: i64,
    laces: Vec<Lace>,
    body: Vec<u8>,
    ended: bool,
}

impl Pages {
    pub fn new(serial: u32) -> Self {
        Self {
            serial,
            number: 0,
            position: 0,
            laces: Vec::with_capacity(512),
            body: Vec::with_capacity(1 << 14),
            ended: false,
        }
    }

    pub fn position(&self) -> i64 {
        self.position
    }

    pub fn is_empty(&self) -> bool {
        self.laces.is_empty()
    }

    pub fn is_full(&self) -> bool {
        self.laces.len() >= 255
    }

    pub fn add(&mut self, packet: &[u8], position: i64, last: bool) {
        let whole = packet.len() / 255;
        self.laces.extend((0..=whole).map(|index| Lace {
            size: if index < whole { 255 } else { (packet.len() % 255) as u8 },
            starts: index == 0,
            position,
        }));
        self.body.extend_from_slice(packet);
        self.ended |= last;
    }

    pub fn next(&mut self, output: &mut Vec<u8>) {
        let taken = &self.laces[..self.laces.len().min(255)];
        let Some(first) = taken.first() else { return };
        let (start, size) = (output.len(), taken.iter().map(|lace| usize::from(lace.size)).sum());
        self.position = taken.iter().rev().find(|lace| lace.size < 255).map_or(-1, |lace| lace.position);
        let flags = if first.starts { 0 } else { CONTINUES }
            | if self.number == 0 { FIRST } else { 0 }
            | if self.ended && taken.len() == self.laces.len() { LAST } else { 0 };
        output.extend_from_slice(MARK);
        output.push(flags);
        output.extend_from_slice(&self.position.to_le_bytes());
        output.extend_from_slice(&self.serial.to_le_bytes());
        output.extend_from_slice(&self.number.to_le_bytes());
        output.extend_from_slice(&[0, 0, 0, 0, taken.len() as u8]);
        output.extend(taken.iter().map(|lace| lace.size));
        output.extend_from_slice(&self.body[..size]);
        let sum = checksum(0, &output[start..]);
        output[start + 22..start + 26].copy_from_slice(&sum.to_le_bytes());
        self.laces.drain(..taken.len());
        self.body.drain(..size);
        self.number = self.number.wrapping_add(1);
    }
}

struct Page<'a> {
    flags: u8,
    position: i64,
    serial: u32,
    number: u32,
    sum: u32,
    laces: Range<usize>,
    body: usize,
    end: usize,
    bytes: &'a [u8],
}

impl<'a> Page<'a> {
    fn at(offset: usize, bytes: &'a [u8]) -> Option<Self> {
        let head: &[u8; HEAD] = bytes.get(offset..)?.first_chunk()?;
        let word = |at: usize| u32::from_le_bytes([head[at], head[at + 1], head[at + 2], head[at + 3]]);
        let laces = offset + HEAD..offset + HEAD + usize::from(head[26]);
        let body = laces.end;
        let end = body + bytes.get(laces.clone())?.iter().map(|size| usize::from(*size)).sum::<usize>();
        let position = i64::from(word(6)) | i64::from(word(10)) << 32;
        Some(Self {
            flags: head[5],
            position,
            serial: word(14),
            number: word(18),
            sum: word(22),
            laces,
            body,
            end,
            bytes: bytes.get(offset..end)?,
        })
    }

    fn is_whole(&self) -> bool {
        self.bytes.starts_with(MARK)
            && self.sum == [&self.bytes[..22], &[0; 4], &self.bytes[26..]].into_iter().fold(0, checksum)
    }
}

fn checked_end(bytes: &[u8]) -> Option<i64> {
    let (mut offset, mut number, mut end, mut inside, mut serial) = (0, 0u32, 0, false, None);
    while offset < bytes.len() {
        let page = Page::at(offset, bytes)?;
        if !page.is_whole()
            || page.serial != *serial.get_or_insert(page.serial)
            || page.number != number
            || (page.flags & CONTINUES != 0) != inside
        {
            return None;
        }
        if let Some(size) = bytes[page.laces].last() {
            inside = *size == 255;
        }
        if page.position != -1 {
            end = page.position;
        }
        number = number.wrapping_add(1);
        offset = page.end;
    }
    (!inside).then_some(end)
}

pub fn packets(bytes: &[u8]) -> Option<(Vec<Vec<u8>>, i64)> {
    let end = checked_end(bytes)?;
    let (mut walk, mut list) = (Walk::default(), Vec::new());
    while let Some(packet) = walk.packet(bytes) {
        list.push(packet.to_vec());
    }
    Some((list, end))
}

pub fn voice_packets(bytes: &[u8]) -> Option<(usize, usize, Vec<Vec<u8>>)> {
    let mut reader = Reader::open(bytes)?;
    let mut list = Vec::new();
    while let Some(packet) = reader.walk.packet(bytes) {
        list.push(packet.to_vec());
    }
    Some((reader.skipped, reader.left, list))
}

pub fn stored_samples(bytes: &[u8]) -> i64 {
    if bytes.len() <= 47 || !bytes[28..].starts_with(b"OpusHead") {
        return 0;
    }
    let (mut offset, mut end) = (0, 0i64);
    while let Some(page) = Page::at(offset, bytes) {
        if page.position != -1 {
            end = page.position;
        }
        offset = page.end;
    }
    end.saturating_sub(i64::from(u16::from_le_bytes([bytes[38], bytes[39]]))).max(0)
}

#[derive(Debug, Default)]
struct Walk {
    laces: Range<usize>,
    body: usize,
    next: usize,
    joined: Vec<u8>,
}

impl Walk {
    fn packet<'a>(&'a mut self, bytes: &'a [u8]) -> Option<&'a [u8]> {
        self.joined.clear();
        loop {
            let start = self.body;
            let mut ends = false;
            while !ends && let Some(lace) = self.laces.next() {
                self.body += usize::from(bytes[lace]);
                ends = bytes[lace] < 255;
            }
            let part = &bytes[start..self.body];
            if ends && self.joined.is_empty() {
                return Some(part);
            }
            self.joined.extend_from_slice(part);
            if ends {
                return Some(&self.joined);
            }
            let page = Page::at(self.next, bytes)?;
            (self.laces, self.body, self.next) = (page.laces, page.body, page.end);
        }
    }
}

#[derive(Debug)]
pub struct Reader<B> {
    bytes: B,
    walk: Walk,
    skipped: usize,
    left: usize,
    failed: bool,
}

impl<B: AsRef<[u8]>> Reader<B> {
    pub fn open(bytes: B) -> Option<Self> {
        let data = bytes.as_ref();
        let (end, mut walk) = (checked_end(data)?, Walk::default());
        let head: &[u8; 19] = walk.packet(data)?.try_into().ok()?;
        if !head.starts_with(b"OpusHead") || head[8] & 0xf0 != 0 || head[9] != 1 || head[18] != 0 {
            return None;
        }
        let skipped = usize::from(u16::from_le_bytes([head[10], head[11]]));
        if !walk.packet(data)?.starts_with(b"OpusTags") {
            return None;
        }
        let left = usize::try_from(end.max(0)).unwrap_or(usize::MAX).saturating_sub(skipped);
        Some(Self { bytes, walk, skipped, left, failed: false })
    }

    pub fn is_at_end(&self) -> bool {
        self.left == 0
    }

    pub fn next<'a>(&mut self, decoder: &mut impl Decoder, sound: &'a mut [i16; LARGEST_SOUND]) -> Option<&'a [i16]> {
        while !self.failed && self.left > 0 {
            let packet = self.walk.packet(self.bytes.as_ref())?;
            let count = decoder.decode(packet, sound).filter(|count| (1..=LARGEST_SOUND).contains(count));
            let Some(count) = count else {
                self.failed = true;
                return None;
            };
            let first = self.skipped.min(count);
            let kept = self.left.min(count - first);
            self.skipped -= first;
            self.left -= kept;
            if kept > 0 {
                return Some(&sound[first..first + kept]);
            }
        }
        None
    }
}
