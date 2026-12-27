#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    Refused,
    MemoryLimit,
    LeftOut,
}

const MOST_TEXT: usize = 1 << 26;

pub fn most_text(limit: Option<usize>) -> usize {
    limit.map_or(MOST_TEXT, |limit| limit / 8)
}

pub struct Memory {
    left: usize,
}

impl Memory {
    pub fn of(bytes: usize) -> Self {
        Self { left: bytes }
    }

    pub fn for_document(limit: Option<usize>) -> Self {
        Self { left: limit.map_or(usize::MAX, |limit| limit / 2) }
    }

    pub fn take(&mut self, bytes: usize) -> Result<(), Error> {
        self.left = self.left.checked_sub(bytes).ok_or(Error::MemoryLimit)?;
        Ok(())
    }
}
