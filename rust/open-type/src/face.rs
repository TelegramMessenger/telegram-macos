use path_raster::uint;

pub const MAXIMUM_TABLE_BYTES: usize = 1 << 22;
pub const MAXIMUM_LARGE_TABLE_BYTES: usize = 1 << 26;
pub const MAXIMUM_FACES: usize = 64;
pub const MAXIMUM_TABLES: usize = 256;
pub const MAXIMUM_NAME_BYTES: usize = 1 << 14;
pub const MAXIMUM_READ_BYTES: usize = 1 << 24;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Names {
    pub family: Vec<String>,
    pub style: Vec<String>,
    pub full_style: Option<String>,
    pub post_script: Vec<String>,
}

#[derive(Clone, Copy, Debug)]
struct TableRecord {
    tag: [u8; 4],
    offset: usize,
    length: usize,
}

#[derive(Clone, Debug)]
pub struct Tables(Vec<TableRecord>);

impl Tables {
    pub fn all<B: AsRef<[u8]>>(mut read: impl FnMut(usize, usize) -> Option<B>) -> Vec<Self> {
        let Some(start) = read(0, 12) else { return Vec::new() };
        if uint(start.as_ref(), 0, 4) != Some(0x7474_6366) {
            return Self::at(&mut read, 0).into_iter().collect();
        }
        let Some(count) = uint(start.as_ref(), 8, 4).filter(|&count| count <= MAXIMUM_FACES) else { return Vec::new() };
        let Some(offsets) = read(12, count * 4) else { return Vec::new() };
        (0..count)
            .filter_map(|index| uint(offsets.as_ref(), index * 4, 4).and_then(|at| Self::at(&mut read, at)))
            .collect()
    }

    fn at<B: AsRef<[u8]>>(read: &mut impl FnMut(usize, usize) -> Option<B>, start: usize) -> Option<Self> {
        let count = uint(read(start, 12)?.as_ref(), 4, 2).filter(|&count| count <= MAXIMUM_TABLES)?;
        let records = read(start.checked_add(12)?, count * 16)?;
        let word = |chunk: &[u8], at: usize| {
            u32::from_be_bytes([chunk[at], chunk[at + 1], chunk[at + 2], chunk[at + 3]]) as usize
        };
        let record = |chunk: &[u8]| TableRecord {
            tag: [chunk[0], chunk[1], chunk[2], chunk[3]],
            offset: word(chunk, 8),
            length: word(chunk, 12),
        };
        Some(Self(records.as_ref().chunks_exact(16).map(record).collect()))
    }

    fn record(&self, tag: &[u8; 4]) -> Option<TableRecord> {
        self.0.iter().rev().find(|record| &record.tag == tag).copied()
    }

    pub fn has(&self, tag: &[u8; 4]) -> bool {
        self.record(tag).is_some()
    }

    pub fn table<B: AsRef<[u8]>>(&self, tag: &[u8; 4], mut read: impl FnMut(usize, usize) -> Option<B>) -> Option<B> {
        let record = self.record(tag).filter(|record| (1..=MAXIMUM_TABLE_BYTES).contains(&record.length))?;
        read(record.offset, record.length)
    }

    pub fn part<B: AsRef<[u8]>>(
        &self,
        tag: &[u8; 4],
        start: usize,
        count: usize,
        mut read: impl FnMut(usize, usize) -> Option<B>,
    ) -> Option<B> {
        let record = self.record(tag)?;
        if !(1..=MAXIMUM_LARGE_TABLE_BYTES).contains(&count) || start > record.length.checked_sub(count)? {
            return None;
        }
        read(record.offset.checked_add(start)?, count)
    }

    pub fn packed<B: AsRef<[u8]>>(
        &self,
        tags: &[&[u8; 4]],
        large: Option<&[u8; 4]>,
        mut read: impl FnMut(usize, usize) -> Option<B>,
    ) -> Vec<u8> {
        let mut parts: Vec<(&[u8; 4], usize, Option<B>)> = tags
            .iter()
            .filter_map(|tag| self.table(tag, &mut read).map(|data| (*tag, data.as_ref().len(), Some(data))))
            .collect();
        parts.extend(large.and_then(|tag| self.record(tag).map(|record| (tag, record.length, None))));
        let mut offset = 12 + parts.len() * 16;
        let mut font = vec![0, 1, 0, 0, (parts.len() >> 8) as u8, parts.len() as u8, 0, 0, 0, 0, 0, 0];
        for &(tag, length, _) in &parts {
            font.extend_from_slice(tag);
            for word in [0, offset, length] {
                font.extend_from_slice(&(word as u32).to_be_bytes());
            }
            offset += length;
        }
        for data in parts.iter().filter_map(|(_, _, data)| data.as_ref()) {
            font.extend_from_slice(data.as_ref());
        }
        font
    }
}

#[derive(Clone, Debug)]
pub struct Face<'a> {
    bytes: &'a [u8],
    tables: Tables,
}

impl<'a> Face<'a> {
    pub fn faces(bytes: &'a [u8]) -> Vec<Self> {
        Tables::all(|at, count| bytes.get(at..at.checked_add(count)?))
            .into_iter()
            .map(|tables| Self { bytes, tables })
            .collect()
    }

    fn record(&self, tag: &[u8; 4]) -> Option<TableRecord> {
        self.tables.record(tag)
    }

    pub fn has(&self, tag: &[u8; 4]) -> bool {
        self.tables.has(tag)
    }

    pub fn table_bounds(&self, tag: &[u8; 4]) -> Option<(usize, usize)> {
        self.record(tag).map(|record| (record.offset, record.length))
    }

    pub fn bytes(&self, tag: &[u8; 4], start: usize, count: usize) -> Option<&'a [u8]> {
        let record = self.record(tag)?;
        if count == 0 || count > MAXIMUM_READ_BYTES || start > record.length.checked_sub(count)? {
            return None;
        }
        let begin = record.offset.checked_add(start)?;
        let end = begin.checked_add(count)?;
        self.bytes.get(begin..end)
    }

    pub fn table(&self, tag: &[u8; 4]) -> Option<&'a [u8]> {
        let record = self.record(tag)?;
        if record.length == 0 || record.length > MAXIMUM_TABLE_BYTES {
            return None;
        }
        let end = record.offset.checked_add(record.length)?;
        self.bytes.get(record.offset..end)
    }

    pub fn part(&self, tag: &[u8; 4], start: usize, count: usize) -> Option<&'a [u8]> {
        let record = self.record(tag)?;
        if count == 0 || start > record.length.checked_sub(count)? {
            return None;
        }
        let begin = record.offset.checked_add(start)?;
        let end = begin.checked_add(count)?;
        self.bytes.get(begin..end)
    }

    pub(crate) fn raw_bytes(&self) -> &'a [u8] {
        self.bytes
    }

    pub fn names(&self) -> Names {
        let Some(file) = self.table(b"name") else { return Names::default() };
        parse_names(file)
    }
}

pub fn parse_names(file: &[u8]) -> Names {
    let (Some(count), Some(storage)) = (uint(file, 2, 2), uint(file, 4, 2)) else { return Names::default() };
    let mut budget = MAXIMUM_NAME_BYTES;
    let mut names = Names::default();
    let mut foreign_style = None;
    for record in 0..count {
        let at = 6 + record * 12;
        let Some(encoding) = uint(file, at, 4) else { continue };
        if !(encoding < 0x1_0000 || matches!(encoding, 0x1_0000 | 0x3_0000 | 0x3_0001 | 0x3_000A)) {
            continue;
        }
        let Some(id) = uint(file, at + 6, 2) else { continue };
        let language = uint(file, at + 4, 2);
        let is_english = encoding >= 0x3_0000 && language.is_some_and(|language| language & 0x3FF == 9);
        if !matches!(id, 1 | 2 | 6) && (id != 17 || !is_english && language != Some(0)) {
            continue;
        }
        let Some(size) = uint(file, at + 8, 2) else { continue };
        if size > budget {
            continue;
        }
        let Some(offset) = uint(file, at + 10, 2) else { continue };
        let Some(start) = storage.checked_add(offset) else { continue };
        let Some(end) = start.checked_add(size) else { continue };
        let Some(raw) = file.get(start..end) else { continue };
        budget -= size;
        let text = if encoding == 0x1_0000 {
            String::from_utf8_lossy(raw).into_owned()
        } else {
            char::decode_utf16(raw.chunks_exact(2).map(|pair| u16::from_be_bytes([pair[0], pair[1]])))
                .map(|result| result.unwrap_or(char::REPLACEMENT_CHARACTER))
                .collect()
        };
        match id {
            1 => names.family.push(text),
            2 if is_english => {
                names.style.insert(foreign_style.take().unwrap_or(names.style.len()), text);
            }
            2 => {
                let localized_mac = encoding == 0x1_0000 && matches!(language, Some(1..=94 | 128..=150));
                if encoding >= 0x3_0000 || localized_mac {
                    foreign_style.get_or_insert(names.style.len());
                }
                names.style.push(text);
            }
            6 => names.post_script.push(text),
            _ => names.full_style = names.full_style.or(Some(text)),
        }
    }
    names
}
