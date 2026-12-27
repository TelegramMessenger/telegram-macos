const LANES: usize = 64;

pub(crate) fn find(bytes: &[u8], start: usize, accept: impl Fn(u8) -> bool) -> Option<usize> {
    let found = bytes[start..].iter().position(|&byte| accept(byte))?;
    Some(start + found)
}

pub(crate) fn count(bytes: &[u8], is_mark: impl Fn(u8) -> bool) -> usize {
    const MOST: usize = u8::MAX as usize;
    let count = |part: &[u8]| part.iter().fold(0, |count: u8, &byte| count + u8::from(is_mark(byte)));
    bytes.chunks(MOST).map(|part| usize::from(count(part))).sum()
}

pub(crate) fn has_any(bytes: &[u8], marks: [u8; 2]) -> bool {
    bytes.chunks(LANES).any(|part| count(part, |byte| (byte == marks[0]) | (byte == marks[1])) > 0)
}

pub(crate) fn find_byte(bytes: &[u8], start: usize, mark: u8) -> Option<usize> {
    find_in_chunks(bytes, start, |byte| byte == mark)
}

pub(crate) fn find_in_chunks(bytes: &[u8], start: usize, accept: impl Fn(u8) -> bool) -> Option<usize> {
    let mut index = start;
    while let Some(part) = bytes[index..].first_chunk::<LANES>() {
        if count(part, &accept) > 0 {
            break;
        }
        index += LANES;
    }
    find(bytes, index, accept)
}
