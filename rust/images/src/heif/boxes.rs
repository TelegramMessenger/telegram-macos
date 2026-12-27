use std::ops::Range;

pub const fn code(name: &[u8; 4]) -> u32 {
    u32::from_be_bytes(*name)
}

#[derive(Clone, Debug)]
pub struct Atom {
    pub kind: u32,
    pub body: Range<usize>,
}

#[derive(Clone, Copy)]
pub struct Fields<'a> {
    bytes: &'a [u8],
    position: usize,
    end: usize,
}

impl<'a> Fields<'a> {
    pub fn new(bytes: &'a [u8], range: Range<usize>) -> Self {
        Self { bytes, position: range.start, end: range.end }
    }

    pub fn rest(&self) -> Range<usize> {
        self.position..self.end
    }

    pub fn take(&mut self, count: usize) -> Option<Range<usize>> {
        if count > self.end - self.position {
            return None;
        }
        self.position += count;
        Some(self.position - count..self.position)
    }

    pub fn number(&mut self, width: usize) -> Option<u64> {
        if width > 8 {
            return None;
        }
        let range = self.take(width)?;
        let mut value = 0u64;
        for &byte in &self.bytes[range] {
            if value >= 1 << 40 {
                return None;
            }
            value = value << 8 | u64::from(byte);
        }
        Some(value)
    }

    pub fn code(&mut self) -> Option<u32> {
        Some(self.number(4)? as u32)
    }

    pub fn version(&mut self) -> Option<(u64, u64)> {
        Some((self.number(1)?, self.number(3)?))
    }

    pub fn next_box(&mut self) -> Option<Atom> {
        let start = self.position;
        let mut size = self.number(4)?;
        let kind = self.code()?;
        if size == 1 {
            size = self.number(8)?;
        }
        if size == 0 {
            size = (self.end - start) as u64;
        }
        let header = (self.position - start) as u64;
        if size < header {
            return None;
        }
        let count = usize::try_from(size - header).ok()?;
        Some(Atom { kind, body: self.take(count)? })
    }
}

pub struct Boxes<'a> {
    fields: Fields<'a>,
    remaining: usize,
    failed: bool,
}

impl<'a> Boxes<'a> {
    pub fn new(bytes: &'a [u8], range: Range<usize>, at_most: usize) -> Self {
        Self { fields: Fields::new(bytes, range), remaining: at_most, failed: false }
    }

    pub fn is_damaged(&self) -> bool {
        self.failed
    }
}

impl Iterator for Boxes<'_> {
    type Item = Atom;

    fn next(&mut self) -> Option<Atom> {
        if self.failed || self.fields.rest().is_empty() {
            return None;
        }
        let next = if self.remaining == 0 { None } else { self.fields.next_box() };
        self.remaining = self.remaining.saturating_sub(1);
        if next.is_none() {
            self.failed = true;
        }
        next
    }
}
