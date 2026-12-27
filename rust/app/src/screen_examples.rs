use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::str;
use std::sync::Arc;
use telegram_screen_examples::{OwnedFile, OwnedIndex, OwnedKeyUses};

struct Reader<'a> {
    bytes: &'a [u8],
    offset: usize,
}

impl<'a> Reader<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, offset: 0 }
    }

    fn u32(&mut self) -> Option<u32> {
        let slice: [u8; 4] = self.bytes.get(self.offset..self.offset + 4)?.try_into().ok()?;
        self.offset += 4;
        Some(u32::from_le_bytes(slice))
    }

    fn i32(&mut self) -> Option<i32> {
        let slice: [u8; 4] = self.bytes.get(self.offset..self.offset + 4)?.try_into().ok()?;
        self.offset += 4;
        Some(i32::from_le_bytes(slice))
    }

    fn str(&mut self) -> Option<&'a str> {
        let len = self.u32()? as usize;
        let slice = self.bytes.get(self.offset..self.offset + len)?;
        self.offset += len;
        str::from_utf8(slice).ok()
    }

    fn rest(&self) -> Option<&'a str> {
        str::from_utf8(self.bytes.get(self.offset..)?).ok()
    }
}

fn push_u32(out: &mut Vec<u8>, value: usize) {
    out.extend_from_slice(&(value as u32).to_le_bytes());
}

fn push_i32(out: &mut Vec<u8>, value: i64) {
    out.extend_from_slice(&(value as i32).to_le_bytes());
}

fn push_str(out: &mut Vec<u8>, text: &str) {
    push_u32(out, text.len());
    out.extend_from_slice(text.as_bytes());
}

fn push_strings(out: &mut Vec<u8>, items: &[Arc<str>]) {
    push_u32(out, items.len());
    for item in items {
        push_str(out, item);
    }
}

pub fn index_new(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        let mut reader = Reader::new(input);
        let file_count = reader.u32()? as usize;
        let mut files = Vec::with_capacity(file_count);
        for _ in 0..file_count {
            let screen_count = reader.u32()? as usize;
            let mut screens = Vec::with_capacity(screen_count);
            for _ in 0..screen_count {
                screens.push(Arc::<str>::from(reader.str()?));
            }
            let line_count = reader.u32()? as usize;
            let mut line_lengths = Vec::with_capacity(line_count);
            for _ in 0..line_count {
                line_lengths.push(reader.u32()? as usize);
            }
            let uses_count = reader.u32()? as usize;
            let mut uses = Vec::with_capacity(uses_count);
            for _ in 0..uses_count {
                let key = Arc::<str>::from(reader.str()?);
                let shown_count = reader.u32()? as usize;
                let mut shown = Vec::with_capacity(shown_count);
                for _ in 0..shown_count {
                    shown.push([
                        i64::from(reader.i32()?),
                        i64::from(reader.i32()?),
                        i64::from(reader.i32()?),
                        i64::from(reader.i32()?),
                    ]);
                }
                let more_count = reader.u32()? as usize;
                let mut more = Vec::with_capacity(more_count);
                for _ in 0..more_count {
                    more.push(i64::from(reader.i32()?));
                }
                uses.push(OwnedKeyUses { key, shown, more });
            }
            files.push(OwnedFile { screens, line_lengths, uses });
        }
        Some(OwnedIndex::new(files))
    })
}

pub fn index_screens(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let index = find::<OwnedIndex>(id)?;
        let key = str::from_utf8(input).ok()?;
        let screens = index.screens(key);
        let mut out = Vec::with_capacity(4 + screens.len() * 24);
        push_strings(&mut out, &screens);
        Some(out)
    })
}

pub fn index_keys(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let index = find::<OwnedIndex>(id)?;
        let query = str::from_utf8(input).ok()?;
        let (keys, suggestions) = index.keys_for(query);
        let mut out = Vec::with_capacity(8 + (keys.len() + suggestions.len()) * 24);
        push_strings(&mut out, &keys);
        push_strings(&mut out, &suggestions);
        Some(out)
    })
}

pub fn index_search(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let index = find::<OwnedIndex>(id)?;
        let mut reader = Reader::new(input);
        let limit = reader.u32()? as usize;
        let others = reader.u32()? as usize;
        let query = reader.rest()?;
        let found = index.search(query, limit, others);
        let mut out = Vec::with_capacity(64 + found.examples.len() * 64);
        push_strings(&mut out, &found.keys);
        push_u32(&mut out, found.examples.len());
        for example in &found.examples {
            push_str(&mut out, &example.screen);
            push_u32(&mut out, example.file);
            push_u32(&mut out, example.line_index);
            push_i32(&mut out, example.line);
            push_i32(&mut out, example.uses);
            push_str(&mut out, &example.key);
        }
        push_strings(&mut out, &found.other_screens);
        push_u32(&mut out, found.screen_count);
        push_strings(&mut out, &found.suggestions);
        Some(out)
    })
}
