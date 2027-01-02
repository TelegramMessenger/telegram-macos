#![forbid(unsafe_code)]

pub struct Reader<'a>(pub &'a [u8]);

impl<'a> Reader<'a> {
    pub fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        self.0.split_off(..N)?.try_into().ok()
    }

    pub fn byte(&mut self) -> Option<u8> {
        self.0.split_off_first().copied()
    }

    pub fn flag(&mut self) -> Option<bool> {
        match self.byte()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    pub fn i32(&mut self) -> Option<i32> {
        Some(i32::from_be_bytes(self.take()?))
    }

    pub fn integer(&mut self) -> Option<i64> {
        Some(i64::from_be_bytes(self.take()?))
    }

    pub fn double(&mut self) -> Option<f64> {
        let value = f64::from_be_bytes(self.take()?);
        value.is_finite().then_some(value)
    }

    pub fn count(&mut self, max: usize) -> Option<usize> {
        let n = u32::from_be_bytes(self.take()?) as usize;
        (n <= max && n <= self.0.len()).then_some(n)
    }

    pub fn bytes(&mut self, max: usize) -> Option<&'a [u8]> {
        let n = self.count(max)?;
        self.0.split_off(..n)
    }

    pub fn text(&mut self, max: usize) -> Option<&'a str> {
        std::str::from_utf8(self.bytes(max)?).ok()
    }

    pub fn optional<T>(&mut self, read: impl FnOnce(&mut Self) -> Option<T>) -> Option<Option<T>> {
        if self.flag()? { Some(Some(read(self)?)) } else { Some(None) }
    }

    pub fn end<T>(self, value: T) -> Option<T> {
        self.0.is_empty().then_some(value)
    }
}

#[derive(Default)]
pub struct Writer(pub Vec<u8>);

impl Writer {
    pub fn flag(&mut self, flag: bool) {
        self.0.push(u8::from(flag));
    }

    pub fn i32(&mut self, value: i32) {
        self.0.extend_from_slice(&value.to_be_bytes());
    }

    pub fn integer(&mut self, value: i64) {
        self.0.extend_from_slice(&value.to_be_bytes());
    }

    pub fn double(&mut self, value: f64) {
        self.0.extend_from_slice(&value.to_be_bytes());
    }

    pub fn count(&mut self, n: usize) -> Option<()> {
        self.0.extend_from_slice(&u32::try_from(n).ok()?.to_be_bytes());
        Some(())
    }

    pub fn bytes(&mut self, bytes: &[u8]) -> Option<()> {
        self.count(bytes.len())?;
        self.0.extend_from_slice(bytes);
        Some(())
    }

    pub fn text(&mut self, text: &str) -> Option<()> {
        self.bytes(text.as_bytes())
    }

    pub fn optional<T>(&mut self, value: Option<T>, put: impl FnOnce(&mut Self, T) -> Option<()>) -> Option<()> {
        self.flag(value.is_some());
        if let Some(value) = value {
            put(self, value)?;
        }
        Some(())
    }
}

pub struct Row<'a> {
    message: &'a [u8],
    words: Vec<u8>,
    refused: bool,
}

impl<'a> Row<'a> {
    pub fn new(message: &'a [u8]) -> Self {
        Self { message, words: Vec::new(), refused: false }
    }

    pub fn word(&mut self, value: u32) {
        self.words.extend_from_slice(&value.to_le_bytes());
    }

    pub fn long(&mut self, value: u64) {
        self.words.extend_from_slice(&value.to_le_bytes());
    }

    pub fn flag(&mut self, value: bool) {
        self.word(u32::from(value));
    }

    pub fn integer(&mut self, value: i64) {
        self.long(value.cast_unsigned());
    }

    pub fn double(&mut self, value: f64) {
        self.long(value.to_bits());
    }

    pub fn bytes(&mut self, part: &[u8]) {
        let place = if part.is_empty() { Some((0, 0)) } else { self.place(part) };
        self.refused |= place.is_none();
        let (start, length) = place.unwrap_or_default();
        self.word(start);
        self.word(length);
    }

    fn place(&self, part: &[u8]) -> Option<(u32, u32)> {
        let start = (part.as_ptr() as usize).checked_sub(self.message.as_ptr() as usize)?;
        let found = self.message.get(start..start.checked_add(part.len())?)?;
        if !std::ptr::eq(found, part) {
            return None;
        }
        Some((u32::try_from(start).ok()?, u32::try_from(part.len()).ok()?))
    }

    pub fn finish(self) -> Option<Vec<u8>> {
        (!self.refused).then_some(self.words)
    }

    pub fn text(&mut self, text: &str) {
        self.bytes(text.as_bytes());
    }

    pub fn optional<T>(&mut self, value: Option<T>, put: impl FnOnce(&mut Self, T)) {
        self.flag(value.is_some());
        if let Some(value) = value {
            put(self, value);
        }
    }

    pub fn list<T>(&mut self, items: &[T], mut put: impl FnMut(&mut Self, &T)) {
        self.word(items.len() as u32);
        for item in items {
            put(self, item);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::Row;

    fn words(values: &[u32]) -> Vec<u8> {
        values.iter().flat_map(|value| value.to_le_bytes()).collect()
    }

    #[test]
    fn a_row_places_only_parts_of_its_own_message() {
        let message = *b"\xef\xbb\xbfab";
        let other = *b"ab";
        let mut row = Row::new(&message);
        row.bytes(&message[3..]);
        row.bytes(&message[5..]);
        row.bytes(&message[..0]);
        row.bytes(&other[..0]);
        row.text("");
        assert_eq!(row.finish(), Some(words(&[3, 2, 0, 0, 0, 0, 0, 0, 0, 0])));
        for part in [&other[..], b"literal"] {
            let mut row = Row::new(&message);
            row.bytes(part);
            row.bytes(&message);
            assert_eq!(row.finish(), None);
        }
        let mut row = Row::new(&message[..4]);
        row.bytes(&message[3..]);
        assert_eq!(row.finish(), None);
    }
}
