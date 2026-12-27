use crate::{DIRECTORY_HEADER, END_OF_DIRECTORY, Error, LOCAL_HEADER};
use std::borrow::Cow;
use std::collections::HashSet;
use std::ops::Range;

const END_SIZE: usize = 22;
const NO_SIZE: u32 = u32::MAX;
const ENCRYPTED_OR_STREAMED: u16 = 0x0009;

#[derive(Clone, Copy, Debug)]
pub struct Limits {
    pub archive_bytes: usize,
    pub entries: usize,
    pub name_bytes: usize,
    pub member_bytes: usize,
    pub allows_deflate: bool,
    pub allows_empty: bool,
}

impl Limits {
    pub fn new(archive_bytes: usize, entries: usize) -> Self {
        Self {
            archive_bytes,
            entries,
            name_bytes: usize::from(u16::MAX),
            member_bytes: archive_bytes,
            allows_deflate: true,
            allows_empty: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Entry<'a> {
    pub name: &'a str,
    pub method: u16,
    pub flags: u16,
    pub compressed_size: u32,
    pub uncompressed_size: u32,
    pub local_header_offset: u32,
}

pub fn directory<'a>(
    bytes: &'a [u8],
    limits: &Limits,
    mut allows: impl FnMut(&str) -> bool,
) -> Result<Vec<Entry<'a>>, Error> {
    if bytes.len() > limits.archive_bytes {
        return Err(Error::SizeLimit);
    }
    let end = end_of_directory(bytes).ok_or(Error::Malformed)?;
    let record = Record(&bytes[end..]);
    let (count, size, offset) = (record.short(10), record.word(12), record.word(16));
    if record.word(4) != 0 || record.short(8) != count || count == u16::MAX {
        return Err(Error::Malformed);
    }
    if size == NO_SIZE || offset == NO_SIZE {
        return Err(Error::Malformed);
    }
    let count = usize::from(count);
    if count > limits.entries || (count == 0 && !limits.allows_empty) {
        return Err(Error::Malformed);
    }
    let mut rest = bytes[..end]
        .get(offset as usize..)
        .and_then(|rest| rest.get(..size as usize))
        .ok_or(Error::Malformed)?;
    let mut entries = Vec::with_capacity(count.min(rest.len() / 46));
    let mut names = HashSet::with_capacity(entries.capacity());
    for _ in 0..count {
        let (entry, next) = Entry::parse(rest, limits)?;
        if !allows(entry.name) || !names.insert(entry.name) {
            return Err(Error::UnexpectedEntry(entry.name.to_owned()));
        }
        entries.push(entry);
        rest = next;
    }
    if rest.is_empty() {
        Ok(entries)
    } else {
        Err(Error::Malformed)
    }
}

pub fn payload_range_from_header(
    entry: &Entry,
    total_len: usize,
    header: &[u8],
) -> Result<Range<usize>, Error> {
    if header.len() < 30 {
        return Err(Error::Malformed);
    }
    let record = Record(header);
    let name_end = 30 + usize::from(record.short(26));
    let start = name_end + usize::from(record.short(28));
    let is_same = record.word(0) == LOCAL_HEADER
        && record.short(6) == entry.flags
        && entry.flags & ENCRYPTED_OR_STREAMED == 0
        && record.short(8) == entry.method
        && header.get(30..name_end) == Some(entry.name.as_bytes())
        && (entry.method != 0 || entry.compressed_size == entry.uncompressed_size);
    if !is_same {
        return Err(Error::Malformed);
    }
    let begin = (entry.local_header_offset as usize)
        .checked_add(start)
        .ok_or(Error::Malformed)?;
    let end = begin
        .checked_add(entry.compressed_size as usize)
        .filter(|&end| end <= total_len)
        .ok_or(Error::Malformed)?;
    Ok(begin..end)
}

pub fn payload<'a>(entry: &Entry, bytes: &'a [u8]) -> Result<&'a [u8], Error> {
    let header = bytes
        .get(entry.local_header_offset as usize..)
        .filter(|header| header.len() >= 30)
        .ok_or(Error::Malformed)?;
    let record = Record(header);
    let name_end = 30 + usize::from(record.short(26));
    let start = name_end + usize::from(record.short(28));
    let is_same = record.word(0) == LOCAL_HEADER
        && record.short(6) == entry.flags
        && entry.flags & ENCRYPTED_OR_STREAMED == 0
        && record.short(8) == entry.method
        && header.get(30..name_end) == Some(entry.name.as_bytes())
        && (entry.method != 0 || entry.compressed_size == entry.uncompressed_size);
    header
        .get(start..)
        .and_then(|rest| rest.get(..entry.compressed_size as usize))
        .filter(|_| is_same)
        .ok_or(Error::Malformed)
}

pub fn read<'a>(
    entry: &Entry,
    bytes: &'a [u8],
    inflate: impl FnOnce(&[u8], usize) -> Option<Vec<u8>>,
) -> Result<Cow<'a, [u8]>, Error> {
    let payload = payload(entry, bytes)?;
    if entry.method == 0 {
        return Ok(Cow::Borrowed(payload));
    }
    let size = entry.uncompressed_size as usize;
    inflate(payload, size)
        .filter(|output| output.len() == size)
        .map(Cow::Owned)
        .ok_or(Error::Malformed)
}

impl<'a> Entry<'a> {
    fn parse(bytes: &'a [u8], limits: &Limits) -> Result<(Self, &'a [u8]), Error> {
        let record = Record(bytes);
        if bytes.len() < 46 || record.word(0) != DIRECTORY_HEADER {
            return Err(Error::Malformed);
        }
        let name_length = usize::from(record.short(28));
        let next = 46 + name_length + usize::from(record.short(30)) + usize::from(record.short(32));
        if next > bytes.len() || name_length == 0 || name_length > limits.name_bytes {
            return Err(Error::Malformed);
        }
        let entry = Self {
            name: str::from_utf8(&bytes[46..46 + name_length]).map_err(|_| Error::Malformed)?,
            method: record.short(10),
            flags: record.short(8),
            compressed_size: record.word(20),
            uncompressed_size: record.word(24),
            local_header_offset: record.word(42),
        };
        let has_size = [
            entry.compressed_size,
            entry.uncompressed_size,
            entry.local_header_offset,
        ]
        .iter()
        .all(|size| *size != NO_SIZE);
        let is_supported = match entry.method {
            0 => entry.compressed_size == entry.uncompressed_size,
            8 => limits.allows_deflate,
            _ => false,
        };
        let is_plain = entry.flags & ENCRYPTED_OR_STREAMED == 0 && record.short(34) == 0;
        if !is_plain || !has_size || !is_supported {
            return Err(Error::Unsupported);
        }
        if entry.uncompressed_size as usize > limits.member_bytes
            || entry.compressed_size as usize > limits.archive_bytes
        {
            return Err(Error::SizeLimit);
        }
        Ok((entry, &bytes[next..]))
    }
}

fn end_of_directory(bytes: &[u8]) -> Option<usize> {
    let end = bytes.len().checked_sub(END_SIZE)?;
    let is_end = |place: usize| {
        let record = Record(&bytes[place..]);
        record.word(0) == END_OF_DIRECTORY
            && place + END_SIZE + usize::from(record.short(20)) == bytes.len()
    };
    (end.saturating_sub(0xffff)..=end)
        .rev()
        .find(|place| bytes[*place] == 0x50 && is_end(*place))
}

struct Record<'a>(&'a [u8]);

impl Record<'_> {
    fn short(&self, place: usize) -> u16 {
        u16::from_le_bytes([self.0[place], self.0[place + 1]])
    }

    fn word(&self, place: usize) -> u32 {
        u32::from(self.short(place)) | u32::from(self.short(place + 2)) << 16
    }
}
