const LOW: u64 = 0x0101_0101_0101_0101;
const HIGH: u64 = 0x8080_8080_8080_8080;

#[inline(always)]
fn each(byte: u8) -> u64 {
    u64::from_ne_bytes([byte; 8])
}

#[inline(always)]
fn equal(word: u64, byte: u8) -> u64 {
    let left = word ^ each(byte);
    left.wrapping_sub(LOW) & !left & HIGH
}

#[inline(always)]
fn first(found: u64) -> usize {
    found.trailing_zeros() as usize / 8
}

#[inline]
fn find(text: &[u8], from: usize, found: impl Fn(u64) -> u64) -> Option<usize> {
    let mut place = from;
    while let Some(bytes) = text[place..].first_chunk() {
        let found = found(u64::from_le_bytes(*bytes));
        if found != 0 {
            return Some(place + first(found));
        }
        place += 8;
    }
    let left = text.len() - place;
    if left == 0 {
        return None;
    }
    let last = match text.last_chunk() {
        Some(bytes) => u64::from_le_bytes(*bytes) >> (64 - 8 * left),
        None => text[place..]
            .iter()
            .rfold(0, |last, byte| last << 8 | u64::from(*byte)),
    };
    let found = found(last) & (u64::MAX >> (64 - 8 * left));
    (found != 0).then(|| place + first(found))
}

#[inline]
pub fn line_end(text: &[u8], from: usize) -> usize {
    find(text, from, |word| equal(word, b'\n')).unwrap_or(text.len())
}

#[inline]
pub fn spaces_end(text: &[u8], from: usize) -> usize {
    let mut place = from;
    while let Some(bytes) = text[place..].first_chunk() {
        let other = u64::from_le_bytes(*bytes) ^ each(b' ');
        if other != 0 {
            place += first(other);
            break;
        }
        place += 8;
    }
    while text
        .get(place)
        .is_some_and(|byte| matches!(byte, b' ' | b'\t'))
    {
        place += 1;
    }
    place
}

#[inline]
pub fn next_sign(text: &[u8], from: usize) -> Option<usize> {
    find(text, from, |word| {
        equal(word, b'"') | equal(word, b'(') | equal(word, b'.') | equal(word, b'{')
    })
}

#[inline]
pub fn next_quote(text: &[u8], from: usize) -> Option<usize> {
    find(text, from, |word| equal(word, b'"') | equal(word, b'\\'))
}

pub fn is_printable(text: &[u8], also: u8) -> bool {
    let (chunks, rest) = text.as_chunks::<64>();
    for chunk in chunks {
        let mut ok = true;
        for &byte in chunk {
            ok &= matches!(byte, b' '..=b'~' | b'\t') | (byte == also);
        }
        if !ok {
            return false;
        }
    }
    rest.iter()
        .fold(true, |ok, &byte| ok & (matches!(byte, b' '..=b'~' | b'\t') | (byte == also)))
}

pub fn has_crlf(text: &[u8]) -> bool {
    let mut from = 0;
    while from < text.len() {
        let nl = line_end(text, from);
        if nl >= text.len() {
            return false;
        }
        if nl > 0 && text[nl - 1] == b'\r' {
            return true;
        }
        from = nl + 1;
    }
    false
}
