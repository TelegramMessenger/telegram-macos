pub fn is_space(byte: u8) -> bool {
    (byte == b' ') | (byte.wrapping_sub(9) < 5)
}

pub fn is_separator(byte: u8) -> bool {
    is_space(byte) | (byte == b',')
}

pub fn is_blank(scalar: char) -> bool {
    scalar.is_whitespace() || scalar == '\u{200B}'
}

pub fn is_digit(byte: u8) -> bool {
    byte.is_ascii_digit()
}

pub fn byte(text: &[u8], index: usize) -> u8 {
    text.get(index).copied().unwrap_or(0)
}

pub fn starts(text: &[u8], index: usize, word: &[u8]) -> bool {
    text.get(index..).is_some_and(|rest| rest.starts_with(word))
}

pub fn starts_in_any_case(text: &[u8], index: usize, word: &[u8]) -> bool {
    text.get(index..index.saturating_add(word.len())).is_some_and(|part| part.eq_ignore_ascii_case(word))
}

const EACH: u64 = 0x0101_0101_0101_0101;
const MARKS: u64 = 0x8080_8080_8080_8080;

pub fn equal(word: u64, byte: u8) -> u64 {
    let difference = word ^ (EACH * u64::from(byte));
    difference.wrapping_sub(EACH) & !difference & MARKS
}

pub fn below(word: u64, byte: u8) -> u64 {
    word.wrapping_sub(EACH * u64::from(byte)) & !word & MARKS
}

pub fn find(text: &[u8], from: usize, marks: impl Fn(u64) -> u64) -> Option<usize> {
    let (words, rest) = text.get(from..)?.as_chunks::<8>();
    let first = |word| marks(u64::from_le_bytes(word)).trailing_zeros() as usize / 8;
    for (index, &word) in words.iter().enumerate() {
        let place = first(word);
        if place < 8 {
            return Some(from + index * 8 + place);
        }
    }
    let mut last = [0; 8];
    last[..rest.len()].copy_from_slice(rest);
    let place = first(last);
    (place < rest.len()).then(|| from + words.len() * 8 + place)
}

pub fn find_byte(text: &[u8], from: usize, byte: u8) -> Option<usize> {
    find(text, from, |word| equal(word, byte))
}

#[inline(always)]
pub fn short_number(text: &[u8], index: usize) -> Option<(u32, usize)> {
    let word = u64::from_le_bytes(*text.get(index..)?.first_chunk()?) ^ (EACH * u64::from(b'0'));
    let others = (word.wrapping_add(EACH * 0x76) | word) & MARKS;
    let count = others.trailing_zeros() as usize / 8;
    if count == 8 {
        return None;
    }
    let digits = word << 8 << (56 - count * 8);
    let pairs = (digits.wrapping_mul(10) + (digits >> 8)) & 0x00FF_00FF_00FF_00FF;
    let fours = (pairs.wrapping_mul(100) + (pairs >> 16)) & 0x0000_FFFF_0000_FFFF;
    Some((fours.wrapping_mul(10_000).wrapping_add(fours >> 32) as u32, count))
}

pub fn find_word(text: &[u8], from: usize, word: &[u8]) -> Option<usize> {
    let mut index = from;
    while let Some(place) = find_byte(text, index, *word.first()?) {
        if starts(text, place, word) {
            return Some(place);
        }
        index = place + 1;
    }
    None
}

pub fn find_in_any_case(text: &[u8], from: usize, word: &[u8]) -> Option<usize> {
    let first = word.first()? | 32;
    let mut index = from;
    while let Some(place) = find(text, index, |word| equal(word | (EACH * 32), first)) {
        if starts_in_any_case(text, place, word) {
            return Some(place);
        }
        index = place + 1;
    }
    None
}

pub fn contains(text: &[u8], word: &[u8]) -> bool {
    find_word(text, 0, word).is_some()
}

pub fn skip_spaces(text: &[u8], index: usize) -> usize {
    skip(text, index, is_space)
}

pub fn skip(text: &[u8], mut index: usize, passes: impl Fn(u8) -> bool) -> usize {
    while text.get(index).is_some_and(|&byte| passes(byte)) {
        index += 1;
    }
    index
}

pub fn skip_back(text: &[u8], start: usize, mut end: usize, passes: impl Fn(u8) -> bool) -> usize {
    while end > start && passes(text[end - 1]) {
        end -= 1;
    }
    end
}

pub fn prefix(text: &[u8], most: usize) -> &[u8] {
    &text[..text.len().min(most)]
}
