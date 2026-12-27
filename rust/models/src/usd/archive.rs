use super::bytes::Bytes;
use crate::Error;
use std::collections::{HashMap, HashSet};
use std::ops::Range;

const MAX_ENTRIES: usize = 4096;

pub struct Archive<'a> {
    bytes: Bytes<'a>,
    entries: HashMap<String, Range<usize>>,
    root: String,
}

struct Entry {
    name: String,
    method: i64,
    flags: i64,
    compressed: usize,
    uncompressed: usize,
    local: usize,
}

fn short(bytes: &[u8], at: usize) -> i64 {
    match bytes.get(at..at + 2) {
        Some(pair) => i64::from(pair[0]) | i64::from(pair[1]) << 8,
        None => -1,
    }
}

fn word(bytes: &[u8], at: usize) -> u32 {
    match bytes.get(at..at + 4) {
        Some(quad) => u32::from_le_bytes([quad[0], quad[1], quad[2], quad[3]]),
        None => 0,
    }
}

fn end_of_directory(bytes: &[u8]) -> Result<usize, Error> {
    let end = bytes.len() - 22;
    if word(bytes, end) == 0x0605_4b50 && short(bytes, end + 20) == 0 {
        return Ok(end);
    }
    let start = end.saturating_sub(0xffff);
    for index in (start..=end).rev() {
        if bytes[index] == 0x50
            && word(bytes, index) == 0x0605_4b50
            && index as i64 + 22 + short(bytes, index + 20) == bytes.len() as i64
        {
            return Ok(index);
        }
    }
    Err(Error::Malformed)
}

enum Failure {
    Unsupported,
    Other,
}

fn directory(bytes: &[u8]) -> Result<Vec<Entry>, Failure> {
    if bytes.len() < 22 {
        return Err(Failure::Other);
    }
    let eocd = end_of_directory(bytes).map_err(|_| Failure::Other)?;
    let (disk, directory_disk) = (short(bytes, eocd + 4), short(bytes, eocd + 6));
    let (on_disk, count) = (short(bytes, eocd + 8), short(bytes, eocd + 10));
    let (size_word, offset_word) = (word(bytes, eocd + 12), word(bytes, eocd + 16));
    if disk != 0
        || directory_disk != 0
        || on_disk != count
        || count == 0xffff
        || size_word == 0xffff_ffff
        || offset_word == 0xffff_ffff
    {
        return Err(Failure::Other);
    }
    let (size, offset) = (size_word as usize, offset_word as usize);
    if count < 0 || count as usize > MAX_ENTRIES || offset > eocd || size > eocd - offset {
        return Err(Failure::Other);
    }
    let directory_end = offset + size;
    let mut entries: Vec<Entry> = Vec::with_capacity((count as usize).min(256));
    let mut names: HashSet<String> = HashSet::new();
    let mut cursor = offset;
    for _ in 0..count {
        if directory_end - cursor < 46 || word(bytes, cursor) != 0x0201_4b50 {
            return Err(Failure::Other);
        }
        let flags = short(bytes, cursor + 8);
        let method = short(bytes, cursor + 10);
        let compressed = word(bytes, cursor + 20);
        let uncompressed = word(bytes, cursor + 24);
        let name_length = short(bytes, cursor + 28);
        let extra_length = short(bytes, cursor + 30);
        let comment_length = short(bytes, cursor + 32);
        let start_disk = short(bytes, cursor + 34);
        let local = word(bytes, cursor + 42);
        let name_start = cursor + 46;
        let name_end = name_start as i64 + name_length;
        let next = name_end + extra_length + comment_length;
        if next > directory_end as i64 || name_length <= 0 || name_length > 65535 {
            return Err(Failure::Other);
        }
        let Ok(name) = std::str::from_utf8(&bytes[name_start..name_end as usize]) else { return Err(Failure::Other) };
        if flags & 9 != 0
            || start_disk != 0
            || compressed == 0xffff_ffff
            || uncompressed == 0xffff_ffff
            || local == 0xffff_ffff
            || method != 0
            || compressed != uncompressed
        {
            return Err(Failure::Unsupported);
        }
        if uncompressed as usize > bytes.len() || compressed as usize > bytes.len() {
            return Err(Failure::Other);
        }
        if !names.insert(name.to_string()) {
            return Err(Failure::Other);
        }
        entries.push(Entry {
            name: name.to_string(),
            method,
            flags,
            compressed: compressed as usize,
            uncompressed: uncompressed as usize,
            local: local as usize,
        });
        cursor = next as usize;
    }
    if cursor != directory_end {
        return Err(Failure::Other);
    }
    Ok(entries)
}

fn payload_range(entry: &Entry, bytes: &[u8]) -> Result<Range<usize>, Error> {
    let local = entry.local;
    if bytes.len() < local || bytes.len() - local < 30 || word(bytes, local) != 0x0403_4b50 {
        return Err(Error::Malformed);
    }
    let flags = short(bytes, local + 6);
    let method = short(bytes, local + 8);
    let name_length = short(bytes, local + 26);
    let extra_length = short(bytes, local + 28);
    let name_start = local + 30;
    let name_end = name_start as i64 + name_length;
    let start = name_end + extra_length;
    if flags != entry.flags
        || flags & 9 != 0
        || method != entry.method
        || name_end > bytes.len() as i64
        || start > bytes.len() as i64
        || name_end < name_start as i64
        || entry.compressed as i64 > bytes.len() as i64 - start
        || &bytes[name_start..name_end as usize] != entry.name.as_bytes()
    {
        return Err(Error::Malformed);
    }
    if entry.compressed != entry.uncompressed {
        return Err(Error::Malformed);
    }
    Ok(start as usize..start as usize + entry.compressed)
}

impl<'a> Archive<'a> {
    pub fn new(bytes: Bytes<'a>) -> Result<Archive<'a>, Error> {
        let entries_list = match directory(&bytes) {
            Ok(list) => list,
            Err(Failure::Unsupported) => return Err(Error::UnsupportedFormat),
            Err(Failure::Other) => return Err(Error::Malformed),
        };
        let mut entries = HashMap::new();
        let mut root = String::new();
        for entry in &entries_list {
            let range = payload_range(entry, &bytes)?;
            if entry.name.ends_with('/') {
                continue;
            }
            if root.is_empty() {
                root = entry.name.clone();
            }
            entries.insert(entry.name.clone(), range);
        }
        if root.is_empty() {
            return Err(Error::EmptyModel);
        }
        Ok(Archive { bytes, entries, root })
    }

    pub fn root_name(&self) -> &str {
        &self.root
    }

    pub fn file(&self, name: &str) -> Option<Bytes<'a>> {
        self.entries.get(name).map(|range| self.bytes.part(range.clone()))
    }
}
