use crate::boxes;
use re_mp4::Mp4;
use std::{
    collections::HashMap,
    io::{self, Read, Seek, SeekFrom},
    sync::{Arc, Mutex, MutexGuard, atomic::{AtomicU64, Ordering}},
};

pub const BLOCK: u64 = 256 << 10;
pub const MAX_PROVIDED: usize = 4 << 20;
const MAX_BLOCKS: usize = 192;
const MAX_REQUEST: u64 = 2 << 20;
const MAX_REWOUND: u64 = 64 << 20;
const LEAST_REWOUND: u64 = 4 << 10;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Missing {
    pub offset: u64,
    pub length: u64,
}

struct Blocks {
    size: u64,
    limit: usize,
    items: HashMap<u64, (u64, Vec<u8>)>,
    clock: u64,
    missing: Option<Missing>,
    last: Option<Missing>,
}

#[derive(Clone)]
pub struct Store(Arc<Mutex<Blocks>>);

impl Store {
    pub fn new(size: u64) -> Self {
        Self::holding(size, MAX_BLOCKS)
    }

    pub fn holding(size: u64, limit: usize) -> Self {
        Self(Arc::new(Mutex::new(Blocks { size, limit, items: HashMap::new(), clock: 0, missing: None, last: None })))
    }

    fn lock(&self) -> MutexGuard<'_, Blocks> {
        self.0.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    pub fn size(&self) -> u64 {
        self.lock().size
    }

    pub fn provide(&self, offset: u64, bytes: &[u8]) -> bool {
        let mut blocks = self.lock();
        let end = offset.saturating_add(bytes.len() as u64);
        if !offset.is_multiple_of(BLOCK) || bytes.is_empty() || bytes.len() > MAX_PROVIDED || end > blocks.size || (end < blocks.size && !end.is_multiple_of(BLOCK)) {
            return false;
        }
        let base = offset / BLOCK;
        for (index, part) in bytes.chunks(BLOCK as usize).enumerate() {
            blocks.clock += 1;
            let clock = blocks.clock;
            let key = base + index as u64;
            if let Some(existing) = blocks.items.get_mut(&key) {
                existing.0 = clock;
                existing.1.clear();
                existing.1.extend_from_slice(part);
                continue;
            }
            let mut buffer = if blocks.items.len() >= blocks.limit
                && let Some(oldest) = blocks.items.iter().min_by_key(|(_, item)| item.0).map(|(k, _)| *k)
                && let Some((_, mut recycled)) = blocks.items.remove(&oldest)
            {
                recycled.clear();
                recycled
            } else {
                Vec::with_capacity(part.len())
            };
            buffer.extend_from_slice(part);
            blocks.items.insert(key, (clock, buffer));
        }
        true
    }

    pub fn clear(&self) {
        self.lock().items = HashMap::new();
    }

    pub fn has_missing(&self) -> bool {
        self.lock().missing.is_some()
    }

    pub fn missing(&self) -> Option<Missing> {
        self.lock().missing.take()
    }

    pub fn read(&self, offset: u64, out: &mut [u8]) -> io::Result<usize> {
        let mut blocks = self.lock();
        let end = blocks.size.min(offset.saturating_add(out.len() as u64));
        if offset >= end {
            return Ok(0);
        }
        blocks.clock += 1;
        let (clock, mut at) = (blocks.clock, offset);
        while at < end {
            let index = at / BLOCK;
            let Some(block) = blocks.items.get_mut(&index) else {
                if at > offset {
                    return Ok((at - offset) as usize);
                }
                blocks.miss(index * BLOCK, end);
                return Err(io::Error::other("missing"));
            };
            block.0 = clock;
            let from = (at % BLOCK) as usize;
            let count = (block.1.len().saturating_sub(from)).min((end - at) as usize);
            if count == 0 {
                return Err(io::ErrorKind::UnexpectedEof.into());
            }
            let to = (at - offset) as usize;
            out[to..to + count].copy_from_slice(&block.1[from..from + count]);
            at += count as u64;
        }
        Ok((end - offset) as usize)
    }

    pub fn range(&self, offset: u64, length: usize) -> Option<Vec<u8>> {
        let mut data = Vec::new();
        self.read_exact_into(offset, length, &mut data)?;
        Some(data)
    }

    pub fn read_exact_slice(&self, offset: u64, dst: &mut [u8]) -> Option<()> {
        let mut done = 0;
        while done < dst.len() {
            match self.read(offset + done as u64, &mut dst[done..]) {
                Ok(count) if count > 0 => done += count,
                _ => return None,
            }
        }
        Some(())
    }

    pub fn read_exact_into(&self, offset: u64, length: usize, data: &mut Vec<u8>) -> Option<()> {
        if data.len() < length {
            data.resize(length, 0);
        }
        self.read_exact_slice(offset, &mut data[..length])
    }

    pub fn whole(&self, limit: u64) -> Option<Vec<u8>> {
        let size = self.size();
        if size > limit { None } else { self.range(0, size as usize) }
    }
}

impl Blocks {
    fn miss(&mut self, offset: u64, wanted: u64) {
        if self.missing.is_some() {
            return;
        }
        let grown = match self.last {
            Some(last) if last.offset + last.length == offset => last.length.saturating_mul(2),
            _ => BLOCK,
        };
        let aligned = wanted.checked_next_multiple_of(BLOCK).unwrap_or(self.size);
        let length = grown.max(aligned.saturating_sub(offset)).min(MAX_REQUEST).min(self.size - offset);
        self.missing = Some(Missing { offset, length });
        self.last = self.missing;
    }
}

#[derive(Clone)]
pub struct Reader {
    store: Store,
    position: Arc<AtomicU64>,
}

impl Reader {
    pub fn new(store: &Store) -> Self {
        Self { store: store.clone(), position: Arc::default() }
    }

    pub fn size(&self) -> u64 {
        self.store.size()
    }

    fn position(&self) -> u64 {
        self.position.load(Ordering::Relaxed)
    }

    pub fn ready(&self, ahead: u64) -> bool {
        let mut blocks = self.store.lock();
        let start = self.position();
        if start >= blocks.size {
            return true;
        }
        let end = blocks.size.min(start.saturating_add(ahead));
        for index in start / BLOCK..end.div_ceil(BLOCK) {
            if !blocks.items.contains_key(&index) {
                blocks.miss(index * BLOCK, end);
                return false;
            }
        }
        true
    }
}

impl Read for Reader {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        let position = self.position();
        let count = self.store.read(position, out)?;
        self.position.store(position + count as u64, Ordering::Relaxed);
        Ok(count)
    }
}

impl Seek for Reader {
    fn seek(&mut self, to: SeekFrom) -> io::Result<u64> {
        let target = match to {
            SeekFrom::Start(at) => Some(at),
            SeekFrom::End(delta) => self.store.size().checked_add_signed(delta),
            SeekFrom::Current(delta) => self.position().checked_add_signed(delta),
        };
        let position = target.ok_or(io::ErrorKind::InvalidInput)?;
        self.position.store(position, Ordering::Relaxed);
        Ok(position)
    }
}

struct Boxes<'a> {
    reader: Reader,
    left: u64,
    tape: &'a mut Vec<u8>,
    at: usize,
}

impl Read for Boxes<'_> {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        let mut count = out.len().min(self.tape.len() - self.at);
        if count > 0 {
            out[..count].copy_from_slice(&self.tape[self.at..self.at + count]);
            self.reader.seek(SeekFrom::Current(count as i64))?;
        } else {
            count = self.reader.read(out)?;
            self.tape.extend_from_slice(&out[..count]);
        }
        self.at += count;
        Ok(count)
    }
}

impl Seek for Boxes<'_> {
    fn seek(&mut self, to: SeekFrom) -> io::Result<u64> {
        let from = self.reader.position();
        let at = self.reader.seek(to)?;
        if at < from {
            self.left = self.left.checked_sub((from - at).max(LEAST_REWOUND)).ok_or(io::ErrorKind::InvalidData)?;
        }
        Ok(at)
    }
}

pub fn movie(store: &Store, checked: &mut boxes::Total, tape: &mut Vec<u8>) -> Option<Mp4> {
    if !boxes::fits(store, checked) {
        return None;
    }
    let reader = Boxes { reader: Reader::new(store), left: MAX_REWOUND, tape, at: 0 };
    Mp4::read(boxes::Limited::new(reader, checked), store.size()).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn asks_for_what_is_missing() {
        let bytes: Vec<u8> = (0..BLOCK as usize * 3 + 10).map(|i| i as u8).collect();
        let store = Store::new(bytes.len() as u64);
        assert!(store.range(BLOCK * 3 + 2, 8).is_none());
        assert_eq!(store.missing(), Some(Missing { offset: BLOCK * 3, length: 10 }));
        assert!(!store.provide(BLOCK * 3, &bytes[BLOCK as usize * 3..BLOCK as usize * 3 + 4]));
        assert!(!store.provide(5, &bytes[5..10]));
        assert!(store.provide(BLOCK * 3, &bytes[BLOCK as usize * 3..]));
        assert_eq!(store.range(BLOCK * 3 + 2, 8).as_deref(), Some(&bytes[BLOCK as usize * 3 + 2..]));
        assert!(store.range(10, BLOCK as usize * 2).is_none());
        assert_eq!(store.missing(), Some(Missing { offset: 0, length: BLOCK * 3 }));
        assert!(store.provide(0, &bytes[..BLOCK as usize * 3]));
        assert_eq!(store.whole(u64::MAX).as_deref(), Some(&bytes[..]));
    }

    #[test]
    fn asks_for_the_end_of_the_largest_size() {
        let store = Store::new(u64::MAX);
        assert!(store.range(u64::MAX - 15, 8).is_none());
        assert_eq!(store.missing(), Some(Missing { offset: u64::MAX - (BLOCK - 1), length: BLOCK - 1 }));
    }

    #[test]
    fn provide_reuses_evicted_and_existing_block_buffers_at_cap() {
        let total_blocks = (MAX_BLOCKS + 4) as u64;
        let store = Store::new(total_blocks * BLOCK);
        let mut block = vec![0u8; BLOCK as usize];
        for i in 0..MAX_BLOCKS as u64 {
            block[0] = i as u8;
            assert!(store.provide(i * BLOCK, &block));
        }
        let oldest_ptr = store.lock().items[&0].1.as_ptr() as usize;
        let kept_ptr = store.lock().items[&1].1.as_ptr() as usize;

        block[0] = 200;
        assert!(store.provide(MAX_BLOCKS as u64 * BLOCK, &block));
        {
            let blocks = store.lock();
            assert_eq!(blocks.items.len(), MAX_BLOCKS);
            assert!(!blocks.items.contains_key(&0));
            assert_eq!(blocks.items[&(MAX_BLOCKS as u64)].1.as_ptr() as usize, oldest_ptr);
            assert_eq!(blocks.items[&(MAX_BLOCKS as u64)].1[0], 200);
        }

        block[0] = 201;
        assert!(store.provide(BLOCK, &block));
        {
            let blocks = store.lock();
            assert_eq!(blocks.items.len(), MAX_BLOCKS);
            assert_eq!(blocks.items[&1].1.as_ptr() as usize, kept_ptr);
            assert_eq!(blocks.items[&1].1[0], 201);
        }
    }

    #[test]
    fn miss_handles_near_u64_max_size() {
        let store = Store::new(u64::MAX);
        let offset = u64::MAX - 1024;
        assert!(store.range(offset, 1024).is_none());
        let missing = store.missing().unwrap();
        assert_eq!(missing.offset, (offset / BLOCK) * BLOCK);
        assert_eq!(missing.offset + missing.length, u64::MAX);
    }
}
