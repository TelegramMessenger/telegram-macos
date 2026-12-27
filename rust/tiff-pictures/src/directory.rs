use crate::limits::MAXIMUM_PAGES;
use std::collections::HashSet;
use std::ops::Range;

#[derive(Clone, Copy)]
pub enum Tag {
    SubfileType,
    Width,
    Height,
    BitsPerSample,
    Compression,
    Photometric,
    FillOrder,
    StripOffsets,
    Orientation,
    SamplesPerPixel,
    RowsPerStrip,
    StripByteCounts,
    XResolution,
    YResolution,
    PlanarConfiguration,
    FaxOptions,
    ResolutionUnit,
    Predictor,
    ColorMap,
    TileWidth,
    TileHeight,
    TileOffsets,
    TileByteCounts,
    ExtraSamples,
    SampleFormat,
    JpegTables,
    YcbcrCoefficients,
    YcbcrSubsampling,
    ReferenceBlackWhite,
    Profile,
}

const TAG_NUMBERS: [u16; 30] = [
    254, 256, 257, 258, 259, 262, 266, 273, 274, 277, 278, 279, 282, 283, 284, 292, 296, 317, 320, 322, 323, 324, 325,
    338, 339, 347, 529, 530, 532, 34675,
];
const RATIO_TAGS: [u16; 4] = [282, 283, 529, 532];

#[derive(Clone, Copy)]
struct Field {
    offset: usize,
    count: usize,
    size: usize,
}

#[derive(Clone, Copy)]
pub struct FileBytes<'a> {
    pub bytes: &'a [u8],
    pub is_little_endian: bool,
    word: usize,
}

pub struct Directory {
    fields: [Option<Field>; TAG_NUMBERS.len()],
    next: usize,
    pub range: Range<usize>,
}

pub fn word_size(bytes: &[u8]) -> Option<usize> {
    if bytes.starts_with(b"II\x2a\0") || bytes.starts_with(b"MM\0\x2a") {
        Some(4)
    } else if bytes.starts_with(b"II\x2b\0\x08\0\0\0") || bytes.starts_with(b"MM\0\x2b\0\x08\0\0") {
        Some(8)
    } else {
        None
    }
}

impl<'a> FileBytes<'a> {
    pub fn new(bytes: &'a [u8], allows_big: bool) -> Option<Self> {
        let word = word_size(bytes).filter(|word| allows_big || *word == 4)?;
        (bytes.len() >= word * 2).then_some(Self { bytes, is_little_endian: bytes[0] == b'I', word })
    }

    pub fn is_big(&self) -> bool {
        self.word == 8
    }

    pub fn header_size(&self) -> usize {
        self.word * 2
    }

    pub fn integer(&self, offset: usize, size: usize) -> Option<usize> {
        let bytes = self.bytes.get(offset..offset.checked_add(size)?)?;
        let value = if self.is_little_endian {
            bytes.iter().rev().fold(0, |value, byte| value << 8 | u64::from(*byte))
        } else {
            bytes.iter().fold(0, |value, byte| value << 8 | u64::from(*byte))
        };
        i64::try_from(value).ok().map(|value| value as usize)
    }

    pub fn directories(&self) -> Option<Vec<usize>> {
        let first = self.integer(self.word, self.word).filter(|first| *first != 0)?;
        let mut offsets = Vec::new();
        let mut visited = HashSet::new();
        let mut room = self.bytes.len();
        let mut next = first;
        while next != 0 {
            if visited.len() >= MAXIMUM_PAGES || !visited.insert(next) {
                return None;
            }
            let directory = Directory::new(self, next, room)?;
            room -= directory.range.len();
            if directory.value(self, Tag::SubfileType).unwrap_or(0) & 5 == 0 {
                offsets.push(next);
            }
            next = directory.next;
        }
        if offsets.is_empty() {
            offsets.push(first);
        }
        Some(offsets)
    }
}

impl Directory {
    pub fn new(file: &FileBytes, offset: usize, room: usize) -> Option<Self> {
        let word = file.word;
        let count_size = if file.is_big() { 8 } else { 2 };
        let entry_size = 4 + word * 2;
        let available = file.bytes.len().checked_sub(offset)?.min(room);
        let entry_room = available.checked_sub(count_size + word)?;
        let count = file.integer(offset, count_size)?;
        if offset < file.header_size() || count > entry_room / entry_size {
            return None;
        }
        let start = offset + count_size;
        let end = start + count * entry_size;
        let next = file.integer(end, word)?;
        let mut fields = [None; TAG_NUMBERS.len()];
        for entry in (start..end).step_by(entry_size) {
            let number = file.integer(entry, 2)? as u16;
            let kind = file.integer(entry + 2, 2)?;
            let Ok(index) = TAG_NUMBERS.binary_search(&number) else {
                continue;
            };
            if fields[index].is_some() {
                continue;
            }
            let size = match (kind, RATIO_TAGS.contains(&number)) {
                (5, true) => 8,
                (1 | 7, false) => 1,
                (3, false) => 2,
                (4, false) => 4,
                (16, false) if file.is_big() => 8,
                _ => continue,
            };
            let slot = entry + 4 + word;
            let count = file.integer(entry + 4, word)?;
            let offset = if count <= word / size { slot } else { file.integer(slot, word)? };
            if file.is_big() && count > file.bytes.len().checked_sub(offset)? / size {
                return None;
            }
            fields[index] = Some(Field { offset, count, size });
        }
        Some(Self { fields, next, range: offset..end + word })
    }

    pub fn has(&self, tag: Tag) -> bool {
        self.fields[tag as usize].is_some()
    }

    pub fn value_at(&self, file: &FileBytes, tag: Tag, index: usize) -> Option<usize> {
        let field = self.fields[tag as usize].filter(|field| index < field.count)?;
        file.integer(field.offset + index * field.size, field.size)
    }

    pub fn value(&self, file: &FileBytes, tag: Tag) -> Option<usize> {
        self.value_at(file, tag, 0)
    }

    pub fn value_or(&self, file: &FileBytes, tag: Tag, standard: usize) -> Option<usize> {
        if self.has(tag) { self.value(file, tag) } else { Some(standard) }
    }

    pub fn values(&self, file: &FileBytes, tag: Tag, limit: usize) -> Option<Vec<usize>> {
        let Some(field) = self.fields[tag as usize] else {
            return Some(Vec::new());
        };
        if field.count > limit {
            return None;
        }
        (0..field.count).map(|index| self.value_at(file, tag, index)).collect()
    }

    pub fn ratio(&self, file: &FileBytes, tag: Tag) -> Option<f64> {
        self.fields[tag as usize].filter(|field| field.count > 0).and_then(|field| ratio(file, field.offset))
    }

    pub fn ratios<const COUNT: usize>(&self, file: &FileBytes, tag: Tag) -> Option<[f64; COUNT]> {
        let field = self.fields[tag as usize].filter(|field| field.count == COUNT)?;
        let mut values = [0.0; COUNT];
        for (index, value) in values.iter_mut().enumerate() {
            *value = ratio(file, field.offset + index * 8)?;
        }
        Some(values)
    }

    pub fn bytes<'a>(&self, file: &FileBytes<'a>, tag: Tag) -> Option<&'a [u8]> {
        let field = self.fields[tag as usize].filter(|field| field.size == 1)?;
        file.bytes.get(field.offset..field.offset.checked_add(field.count)?)
    }
}

fn ratio(file: &FileBytes, offset: usize) -> Option<f64> {
    let value = file.integer(offset, 4)?;
    let divisor = file.integer(offset + 4, 4).filter(|divisor| *divisor > 0)?;
    Some(value as f64 / divisor as f64)
}
