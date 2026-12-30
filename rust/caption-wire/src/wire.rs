pub(crate) struct Reader<'a> {
    rest: &'a [u8],
}

impl<'a> Reader<'a> {
    pub(crate) fn read<T>(bytes: &'a [u8], body: impl FnOnce(&mut Self) -> Option<T>) -> Option<T> {
        let mut reader = Self { rest: bytes };
        let value = body(&mut reader)?;
        reader.rest.is_empty().then_some(value)
    }

    fn take<const COUNT: usize>(&mut self) -> Option<[u8; COUNT]> {
        let (bytes, rest) = self.rest.split_first_chunk()?;
        self.rest = rest;
        Some(*bytes)
    }

    pub(crate) fn byte(&mut self) -> Option<u8> {
        self.take::<1>().map(|[byte]| byte)
    }

    pub(crate) fn word(&mut self) -> Option<u32> {
        self.take().map(u32::from_be_bytes)
    }

    pub(crate) fn signed(&mut self) -> Option<i32> {
        self.take().map(i32::from_be_bytes)
    }

    pub(crate) fn long(&mut self) -> Option<u64> {
        self.take().map(u64::from_be_bytes)
    }

    pub(crate) fn stream(&mut self) -> Option<i64> {
        self.take().map(i64::from_be_bytes)
    }

    pub(crate) fn flag(&mut self) -> Option<bool> {
        match self.byte()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    pub(crate) fn float(&mut self) -> Option<f32> {
        Some(f32::from_bits(self.word()?)).filter(|value| value.is_finite())
    }

    pub(crate) fn bytes(&mut self, maximum: usize) -> Option<&'a [u8]> {
        let count = self.word()? as usize;
        let (bytes, rest) = self.rest.split_at_checked(count).filter(|_| count <= maximum)?;
        self.rest = rest;
        Some(bytes)
    }

    pub(crate) fn final_bytes(&mut self, maximum: usize) -> Option<&'a [u8]> {
        let bytes = self.bytes(maximum)?;
        self.rest.is_empty().then_some(bytes)
    }

    pub(crate) fn string(&mut self, maximum: usize) -> Option<&'a str> {
        std::str::from_utf8(self.bytes(maximum)?).ok()
    }

    pub(crate) fn list<T>(
        &mut self,
        maximum: usize,
        minimum_bytes: usize,
        mut read: impl FnMut(&mut Self) -> Option<T>,
    ) -> Option<Vec<T>> {
        let count = self.word()? as usize;
        if count > maximum || count > self.rest.len() / minimum_bytes {
            return None;
        }
        let mut items = Vec::with_capacity(count);
        for _ in 0..count {
            items.push(read(self)?);
        }
        Some(items)
    }
}

#[derive(Default)]
pub(crate) struct Writer(pub(crate) Vec<u8>);

impl Writer {
    pub(crate) fn put<const COUNT: usize>(&mut self, bytes: [u8; COUNT]) {
        self.0.extend_from_slice(&bytes);
    }

    pub(crate) fn count(&mut self, count: usize) {
        self.put((count as u32).to_be_bytes());
    }

    pub(crate) fn bytes(&mut self, bytes: &[u8]) {
        self.count(bytes.len());
        self.0.extend_from_slice(bytes);
    }
}
