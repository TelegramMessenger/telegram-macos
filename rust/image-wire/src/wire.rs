pub(crate) struct Reader<'a>(pub &'a [u8]);

impl<'a> Reader<'a> {
    fn word<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (word, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(*word)
    }

    pub fn byte(&mut self) -> Option<u8> {
        Some(self.word::<1>()?[0])
    }

    pub fn bool(&mut self) -> Option<bool> {
        match self.byte()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    pub fn word32(&mut self) -> Option<u32> {
        Some(u32::from_be_bytes(self.word()?))
    }

    pub fn word64(&mut self) -> Option<u64> {
        Some(u64::from_be_bytes(self.word()?))
    }

    pub fn long(&mut self) -> Option<i64> {
        Some(self.word64()? as i64)
    }

    pub fn double(&mut self) -> Option<f64> {
        Some(f64::from_bits(self.word64()?)).filter(|value| value.is_finite())
    }

    pub fn bytes(&mut self, maximum: usize) -> Option<&'a [u8]> {
        let count = self.word32()? as usize;
        if count > maximum {
            return None;
        }
        let (bytes, rest) = self.0.split_at_checked(count)?;
        self.0 = rest;
        Some(bytes)
    }

    pub fn string(&mut self, maximum: usize) -> Option<&'a str> {
        std::str::from_utf8(self.bytes(maximum)?).ok()
    }

    pub fn optional<T>(&mut self, read: impl FnOnce(&mut Self) -> Option<T>) -> Option<Option<T>> {
        if self.bool()? { read(self).map(Some) } else { Some(None) }
    }

    pub fn array<T>(&mut self, maximum: usize, mut read: impl FnMut(&mut Self) -> Option<T>) -> Option<Vec<T>> {
        let count = self.word32()? as usize;
        if count > maximum || count > self.0.len() {
            return None;
        }
        let mut items = Vec::with_capacity(count);
        for _ in 0..count {
            items.push(read(self)?);
        }
        Some(items)
    }
}

pub(crate) struct Writer(pub Vec<u8>);

impl Writer {
    pub fn byte(&mut self, value: u8) {
        self.0.push(value);
    }

    pub fn word32(&mut self, value: u32) {
        self.0.extend_from_slice(&value.to_be_bytes());
    }

    pub fn word64(&mut self, value: u64) {
        self.0.extend_from_slice(&value.to_be_bytes());
    }

    pub fn long(&mut self, value: i64) {
        self.word64(value as u64);
    }

    pub fn double(&mut self, value: f64) {
        self.word64(value.to_bits());
    }

    pub fn bytes(&mut self, value: &[u8]) {
        self.word32(value.len() as u32);
        self.0.extend_from_slice(value);
    }

    pub fn optional<T>(&mut self, value: Option<T>, write: impl FnOnce(&mut Self, T)) {
        self.byte(u8::from(value.is_some()));
        if let Some(value) = value {
            write(self, value);
        }
    }
}
