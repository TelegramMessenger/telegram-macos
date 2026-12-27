use std::borrow::Cow;

pub(crate) struct Reader<'a>(pub &'a [u8]);

impl<'a> Reader<'a> {
    fn word<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (word, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(*word)
    }

    pub fn int(&mut self) -> Option<i32> {
        Some(i32::from_be_bytes(self.word()?))
    }

    pub fn long(&mut self) -> Option<i64> {
        Some(i64::from_be_bytes(self.word()?))
    }

    pub fn double(&mut self) -> Option<f64> {
        Some(f64::from_bits(u64::from_be_bytes(self.word()?))).filter(|value| value.is_finite())
    }

    fn count(&mut self) -> Option<usize> {
        Some(u32::from_be_bytes(self.word()?) as usize)
    }

    pub fn bytes(&mut self, maximum: usize) -> Option<&'a [u8]> {
        let count = self.count()?;
        if count > maximum {
            return None;
        }
        let (bytes, rest) = self.0.split_at_checked(count)?;
        self.0 = rest;
        Some(bytes)
    }

    pub fn string(&mut self, maximum: usize) -> Option<Cow<'a, str>> {
        std::str::from_utf8(self.bytes(maximum)?).ok().map(Cow::Borrowed)
    }

    pub fn array<T>(&mut self, maximum: usize, mut read: impl FnMut(&mut Self) -> Option<T>) -> Option<Vec<T>> {
        let count = self.count()?;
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

pub(crate) fn put_bytes(out: &mut Vec<u8>, bytes: &[u8]) {
    out.extend_from_slice(&(bytes.len() as u32).to_be_bytes());
    out.extend_from_slice(bytes);
}
