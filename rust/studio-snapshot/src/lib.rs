#![forbid(unsafe_code)]

use std::collections::{BTreeMap, HashSet};
use std::ops::Range;

const MOST_FILES: usize = 192;
const MOST_TOTAL_BYTES: usize = 16 << 20;
const MOST_FILE_BYTES: usize = 128 * 1024;
const MOST_ASSET_BYTES: usize = 4 << 20;
const MOST_NAME_BYTES: usize = 200;
const HEADER: &[u8] = b"bplist00";
const TRAILER_BYTES: usize = 32;
const DATA: u8 = 4;
const ASCII_STRING: u8 = 5;
const DICTIONARY: u8 = 13;
const ASSET_EXTENSIONS: [&str; 11] = ["png", "jpg", "jpeg", "usdz", "obj", "glb", "gltf", "wav", "caf", "m4a", "aac"];

pub const MOST_BYTES: usize = MOST_TOTAL_BYTES + (64 << 10);

struct Object {
    start: usize,
    count: usize,
    end: usize,
}

struct Snapshot<'a> {
    bytes: &'a [u8],
    starts: Vec<usize>,
    sorted: Vec<usize>,
    table: usize,
}

impl Snapshot<'_> {
    fn object(&self, index: usize, kind: u8, maximum: usize) -> Option<Object> {
        let marker = *self.starts.get(index)?;
        let next = self.sorted.partition_point(|&start| start <= marker);
        let end = self.sorted.get(next).copied().unwrap_or(self.table);
        if self.bytes[marker] >> 4 != kind {
            return None;
        }
        let mut start = marker + 1;
        let mut count = usize::from(self.bytes[marker] & 15);
        if count == 15 {
            let length = *self.bytes[..end].get(start)?;
            if length >> 4 != 1 || length & 15 > 3 {
                return None;
            }
            let width = 1 << (length & 15);
            start += 1;
            count = integer(self.bytes, start, width, end)?;
            start += width;
        }
        (count <= maximum).then_some(Object { start, count, end })
    }
}

fn integer(bytes: &[u8], at: usize, width: usize, end: usize) -> Option<usize> {
    let part = bytes.get(..end)?.get(at..at.checked_add(width)?)?;
    let value = part.iter().fold(0u64, |value, &byte| (value << 8) | u64::from(byte));
    usize::try_from(i64::try_from(value).ok()?).ok()
}

pub fn allowed_path(path: &str) -> bool {
    let parts = path.split('/').count();
    let part_allowed = |part: &str| {
        !part.is_empty()
            && !part.starts_with('.')
            && !part.ends_with('.')
            && part.bytes().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_'))
    };
    if !(1..=MOST_NAME_BYTES).contains(&path.len()) || parts > 4 || !path.split('/').all(part_allowed) {
        return false;
    }
    if path == "plugin.json" {
        true
    } else if path.starts_with("documents/") {
        path.ends_with(".loom") && !path.ends_with(".test.loom") && !path.ends_with(".mock.loom")
    } else if path.starts_with("l10n/") {
        path.ends_with(".json") && parts == 2
    } else if path.starts_with("tests/") {
        parts == 2 && (path.ends_with(".test.loom") || path.ends_with(".mock.json"))
    } else if let Some(name) = path.strip_prefix("assets/") {
        parts == 2
            && name
                .rsplit_once('.')
                .is_some_and(|(_, extension)| ASSET_EXTENSIONS.iter().any(|one| extension.eq_ignore_ascii_case(one)))
    } else {
        false
    }
}

pub fn decode_ranges(bytes: &[u8]) -> Option<Vec<(Range<usize>, Range<usize>)>> {
    if !(HEADER.len() + TRAILER_BYTES + 1..=MOST_BYTES).contains(&bytes.len()) || !bytes.starts_with(HEADER) {
        return None;
    }
    let length = bytes.len();
    let trailer = length - TRAILER_BYTES;
    let offset_width = usize::from(bytes[trailer + 6]);
    let reference_width = usize::from(bytes[trailer + 7]);
    if !(1..=8).contains(&offset_width) || !(1..=8).contains(&reference_width) {
        return None;
    }
    let objects = integer(bytes, trailer + 8, 8, length)?;
    if !(1..=MOST_FILES * 2 + 1).contains(&objects) {
        return None;
    }
    let root = integer(bytes, trailer + 16, 8, length)?;
    let table = integer(bytes, trailer + 24, 8, length)?;
    if root >= objects || table < HEADER.len() || Some(table) != trailer.checked_sub(objects * offset_width) {
        return None;
    }
    let mut starts = Vec::with_capacity(objects);
    for index in 0..objects {
        let start = integer(bytes, table + index * offset_width, offset_width, trailer)?;
        if !(HEADER.len()..table).contains(&start) {
            return None;
        }
        starts.push(start);
    }
    let mut sorted = starts.clone();
    sorted.sort_unstable();
    if sorted.windows(2).any(|pair| pair[0] == pair[1]) {
        return None;
    }
    let snapshot = Snapshot { bytes, starts, sorted, table };

    let dictionary = snapshot.object(root, DICTIONARY, MOST_FILES)?;
    if dictionary.end - dictionary.start != dictionary.count * 2 * reference_width {
        return None;
    }
    let values = dictionary.start + dictionary.count * reference_width;
    let mut files = Vec::with_capacity(dictionary.count);
    let mut names = HashSet::with_capacity(dictionary.count);
    let mut remaining = MOST_TOTAL_BYTES;
    for index in 0..dictionary.count {
        let offset = index * reference_width;
        let key = integer(bytes, dictionary.start + offset, reference_width, values)?;
        let value = integer(bytes, values + offset, reference_width, dictionary.end)?;
        let name = snapshot.object(key, ASCII_STRING, MOST_NAME_BYTES)?;
        if name.end - name.start != name.count {
            return None;
        }
        let path = std::str::from_utf8(&bytes[name.start..name.end]).ok()?;
        if !allowed_path(path) || !names.insert(path.to_ascii_lowercase()) {
            return None;
        }
        let limit = if path.starts_with("assets/") { MOST_ASSET_BYTES } else { MOST_FILE_BYTES };
        let data = snapshot.object(value, DATA, remaining.min(limit))?;
        if data.end - data.start != data.count {
            return None;
        }
        files.push((name.start..name.end, data.start..data.end));
        remaining -= data.count;
    }
    Some(files)
}

pub fn decode(bytes: &[u8]) -> Option<BTreeMap<&str, &[u8]>> {
    let ranges = decode_ranges(bytes)?;
    let mut files = BTreeMap::new();
    for (name, data) in ranges {
        let path = std::str::from_utf8(&bytes[name]).ok()?;
        files.insert(path, &bytes[data]);
    }
    Some(files)
}
