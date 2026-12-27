#[derive(Clone, Copy)]
pub struct Bytes<'a> {
    data: &'a [u8],
    index: usize,
    end: usize,
}

impl<'a> Bytes<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Self { data, index: 0, end: data.len() }
    }

    pub fn position(&self) -> usize {
        self.index
    }

    pub fn integer(&mut self, count: usize) -> Option<i64> {
        self.integer_in(count, false)
    }

    pub fn little(&mut self, count: usize) -> Option<i64> {
        self.integer_in(count, true)
    }

    fn integer_in(&mut self, count: usize, little: bool) -> Option<i64> {
        let bytes = self.data[self.index..self.end].get(..count)?;
        self.index += count;
        let mut value = 0i64;
        if little {
            for (place, &byte) in bytes.iter().enumerate() {
                value |= i64::from(byte) << (8 * place);
            }
        } else {
            for &byte in bytes {
                value = value << 8 | i64::from(byte);
            }
        }
        Some(value)
    }

    pub fn slice(&mut self, count: i64) -> Option<Self> {
        let count = usize::try_from(count).ok()?;
        if count > self.end - self.index {
            return None;
        }
        self.index += count;
        Some(Self { data: self.data, index: self.index - count, end: self.index })
    }

    pub fn skip(&mut self, count: usize) -> bool {
        if count > self.end - self.index {
            return false;
        }
        self.index += count;
        true
    }

    pub fn marker(&mut self) -> Option<u8> {
        let window = &self.data[..self.end];
        while self.index < self.end {
            while self.index < self.end && window[self.index] != 0xff {
                self.index += 1;
            }
            while self.index < self.end && window[self.index] == 0xff {
                self.index += 1;
            }
            if self.index >= self.end {
                return None;
            }
            self.index += 1;
            if window[self.index - 1] != 0 {
                return Some(window[self.index - 1]);
            }
        }
        None
    }

    pub fn jpeg2000_box(&mut self) -> Option<(i64, Self)> {
        let start = self.index;
        let short = self.integer(4)?;
        let kind = self.integer(4)?;
        let length = match short {
            1 => self.integer(8)?,
            0 => i64::try_from(self.end - start).ok()?,
            _ => short,
        };
        if length < i64::try_from(self.index - start).ok()? {
            return None;
        }
        let stop = start + usize::try_from(length).unwrap_or(usize::MAX).min(self.end - start);
        let content = Self { data: self.data, index: self.index, end: stop };
        self.index = stop;
        Some((kind, content))
    }
}
