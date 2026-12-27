use std::str;

pub(crate) struct Reader<'a> {
    rest: &'a [u8],
}

impl<'a> Reader<'a> {
    pub(crate) fn new(rest: &'a [u8]) -> Self {
        Self { rest }
    }

    pub(crate) fn open(bytes: &'a [u8], magic: &[u8; 8], limit: usize) -> Option<Self> {
        let rest = bytes.strip_prefix(magic)?;
        (bytes.len() <= limit).then_some(Self { rest })
    }

    pub(crate) fn rest(&self) -> &'a [u8] {
        self.rest
    }

    pub(crate) fn take<const COUNT: usize>(&mut self) -> Option<[u8; COUNT]> {
        let (bytes, rest) = self.rest.split_first_chunk()?;
        self.rest = rest;
        Some(*bytes)
    }

    pub(crate) fn integer(&mut self) -> Option<u32> {
        self.take().map(u32::from_le_bytes)
    }

    pub(crate) fn number(&mut self) -> Option<f64> {
        self.take().map(f64::from_le_bytes)
    }

    pub(crate) fn numbers<const COUNT: usize>(&mut self) -> Option<[f64; COUNT]> {
        let mut numbers = [0.0; COUNT];
        for number in &mut numbers {
            *number = self.number()?;
        }
        Some(numbers)
    }

    pub(crate) fn flag(&mut self) -> Option<bool> {
        match self.integer()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    pub(crate) fn content(&mut self, limit: usize) -> Option<&'a [u8]> {
        let count = self.integer()? as usize;
        let (content, rest) = self.rest.split_at_checked(count).filter(|_| count <= limit)?;
        self.rest = rest;
        Some(content)
    }

    pub(crate) fn string(&mut self, limit: usize) -> Option<&'a str> {
        str::from_utf8(self.content(limit)?).ok()
    }

    pub(crate) fn optional_string(&mut self, limit: usize) -> Option<Option<&'a str>> {
        Some(if self.flag()? { Some(self.string(limit)?) } else { None })
    }

    pub(crate) fn close<T>(self, value: T) -> Option<T> {
        self.rest.is_empty().then_some(value)
    }
}

pub(crate) struct Writer {
    pub(crate) bytes: Vec<u8>,
}

impl Writer {
    pub(crate) fn new(magic: &[u8], capacity: usize) -> Self {
        let mut bytes = Vec::with_capacity(magic.len() + capacity);
        bytes.extend_from_slice(magic);
        Self { bytes }
    }

    pub(crate) fn integer(&mut self, value: u32) {
        self.bytes.extend_from_slice(&value.to_le_bytes());
    }

    pub(crate) fn numbers(&mut self, values: &[f64]) {
        values.iter().for_each(|value| self.bytes.extend_from_slice(&value.to_le_bytes()));
    }

    pub(crate) fn flag(&mut self, value: bool) {
        self.integer(value.into());
    }

    pub(crate) fn content(&mut self, value: &[u8]) {
        self.integer(value.len() as u32);
        self.bytes.extend_from_slice(value);
    }

    pub(crate) fn string(&mut self, value: &str) {
        self.content(value.as_bytes());
    }

    pub(crate) fn optional_string(&mut self, value: Option<&str>) {
        self.flag(value.is_some());
        if let Some(value) = value {
            self.string(value);
        }
    }

    pub(crate) fn finish(self, limit: usize) -> Option<Vec<u8>> {
        (self.bytes.len() <= limit).then_some(self.bytes)
    }
}
