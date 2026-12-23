use std::{
    collections::HashMap,
    io::{self, Read, Seek, SeekFrom},
    sync::{Arc, Mutex, MutexGuard, atomic::{AtomicU64, Ordering}},
};

pub const BLOCK: u64 = 256 << 10;
pub const MAX_PROVIDED: usize = 4 << 20;
const MAX_BLOCKS: usize = 192;
const MAX_REQUEST: u64 = 2 << 20;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Missing {
    pub offset: u64,
    pub length: u64,
}

struct Blocks {
    size: u64,
    items: HashMap<u64, (u64, Vec<u8>)>,
    clock: u64,
    missing: Option<Missing>,
    last: Option<Missing>,
}

#[derive(Clone)]
pub struct Store(Arc<Mutex<Blocks>>);

impl Store {
    pub fn new(size: u64) -> Self {
        Self(Arc::new(Mutex::new(Blocks { size, items: HashMap::new(), clock: 0, missing: None, last: None })))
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
        for (index, part) in bytes.chunks(BLOCK as usize).enumerate() {
            blocks.clock += 1;
            let clock = blocks.clock;
            blocks.items.insert(offset / BLOCK + index as u64, (clock, part.to_vec()));
        }
        while blocks.items.len() > MAX_BLOCKS {
            let Some(oldest) = blocks.items.iter().min_by_key(|(_, item)| item.0).map(|(key, _)| *key) else { break };
            blocks.items.remove(&oldest);
        }
        true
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

    pub fn read_exact_into(&self, offset: u64, length: usize, data: &mut Vec<u8>) -> Option<()> {
        if data.len() < length {
            data.resize(length, 0);
        }
        let mut done = 0;
        while done < length {
            match self.read(offset + done as u64, &mut data[done..length]) {
                Ok(count) if count > 0 => done += count,
                _ => return None,
            }
        }
        Some(())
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
            Some(last) if last.offset + last.length == offset => last.length * 2,
            _ => BLOCK,
        };
        let length = grown.max(wanted.div_ceil(BLOCK) * BLOCK - offset).min(MAX_REQUEST).min(self.size - offset);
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
}
