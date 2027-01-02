#![forbid(unsafe_code)]

use std::collections::{BTreeMap, HashSet};
use std::hash::{BuildHasherDefault, Hash, Hasher};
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

/// A path that is the same as another one when ASCII case is ignored, hashed without a lowercase copy.
struct CaseFolded<'a>(&'a str);

impl PartialEq for CaseFolded<'_> {
    fn eq(&self, other: &Self) -> bool {
        self.0.eq_ignore_ascii_case(other.0)
    }
}

impl Eq for CaseFolded<'_> {}

impl Hash for CaseFolded<'_> {
    fn hash<H: Hasher>(&self, state: &mut H) {
        let mut folded = [0_u8; MOST_NAME_BYTES];
        let Some(buffer) = folded.get_mut(..self.0.len()) else {
            self.0.bytes().for_each(|byte| state.write_u8(byte.to_ascii_lowercase()));
            return;
        };
        buffer.copy_from_slice(self.0.as_bytes());
        buffer.make_ascii_lowercase();
        state.write(buffer);
        state.write_u8(0xff);
    }
}

/// Multiply-rotate hasher over 8-byte words for the path set of one decode.
#[derive(Default)]
struct PathHasher(u64);

const MULTIPLIER: u64 = 0x517c_c1b7_2722_0a95;

impl PathHasher {
    #[inline(always)]
    fn add(&mut self, word: u64) {
        self.0 = (self.0.rotate_left(5) ^ word).wrapping_mul(MULTIPLIER);
    }
}

impl Hasher for PathHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        let mut words = bytes.chunks_exact(8);
        for word in &mut words {
            self.add(u64::from_le_bytes(word.try_into().unwrap_or_default()));
        }
        let rest = words.remainder();
        if !rest.is_empty() {
            let mut tail = [0_u8; 8];
            tail[..rest.len()].copy_from_slice(rest);
            self.add(u64::from_le_bytes(tail) ^ ((rest.len() as u64) << 56));
        }
    }

    #[inline]
    fn write_u8(&mut self, byte: u8) {
        self.add(u64::from(byte));
    }

    #[inline]
    fn finish(&self) -> u64 {
        (self.0 ^ (self.0 >> 32)).wrapping_mul(MULTIPLIER)
    }
}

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

const PATH_BYTES: [bool; 256] = {
    let mut table = [false; 256];
    let mut byte = 0;
    while byte < 256 {
        table[byte] = (byte as u8).is_ascii_alphanumeric() || matches!(byte as u8, b'-' | b'.' | b'_');
        byte += 1;
    }
    table
};

pub fn allowed_path(path: &str) -> bool {
    if !(1..=MOST_NAME_BYTES).contains(&path.len()) {
        return false;
    }
    let mut parts = 0;
    for part in path.split('/') {
        parts += 1;
        let part_allowed = !part.is_empty()
            && !part.starts_with('.')
            && !part.ends_with('.')
            && part.bytes().all(|byte| PATH_BYTES[usize::from(byte)]);
        if parts > 4 || !part_allowed {
            return false;
        }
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
    let mut names: HashSet<CaseFolded, BuildHasherDefault<PathHasher>> =
        HashSet::with_capacity_and_hasher(dictionary.count, BuildHasherDefault::default());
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
        if !allowed_path(path) || !names.insert(CaseFolded(path)) {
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
