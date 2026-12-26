const DIGITS: [u8; 64] = *b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

const PAIRS: [[u8; 2]; 4096] = {
    let mut pairs = [[0; 2]; 4096];
    let mut index = 0;
    while index < pairs.len() {
        pairs[index] = [DIGITS[index >> 6], DIGITS[index & 63]];
        index += 1;
    }
    pairs
};

pub fn encode(bytes: &[u8], text: &mut Vec<u8>) {
    let start = text.len();
    text.resize(start + bytes.len().div_ceil(3) * 4, b'=');
    let (whole, rest) = bytes.as_chunks::<3>();
    let (groups, _) = text[start..].as_chunks_mut::<4>();
    for (group, &[a, b, c]) in groups.iter_mut().zip(whole) {
        *group = digits(a, b, c);
    }
    if let (Some(group), [a, more @ ..]) = (groups.get_mut(whole.len()), rest) {
        let known = digits(*a, more.first().copied().unwrap_or(0), 0);
        group[..rest.len() + 1].copy_from_slice(&known[..rest.len() + 1]);
    }
}

#[inline(always)]
fn digits(a: u8, b: u8, c: u8) -> [u8; 4] {
    let [first, second] = PAIRS[usize::from(a) << 4 | usize::from(b) >> 4];
    let [third, fourth] = PAIRS[usize::from(b & 15) << 8 | usize::from(c)];
    [first, second, third, fourth]
}

#[cfg(test)]
mod tests {
    use super::encode;

    #[test]
    fn texts_of_the_standard() {
        let words = ["", "f", "fo", "foo", "foob", "fooba", "foobar"];
        let expected = ["", "Zg==", "Zm8=", "Zm9v", "Zm9vYg==", "Zm9vYmE=", "Zm9vYmFy"];
        for (word, expected) in words.iter().zip(expected) {
            let mut text = b"start".to_vec();
            encode(word.as_bytes(), &mut text);
            assert_eq!(text, format!("start{expected}").as_bytes());
        }
    }

    #[test]
    fn every_digit_is_used() {
        let bytes: Vec<u8> =
            (0..16u32).flat_map(|index| ((index * 4 * 0x041041 + 0x001083) << 8).to_be_bytes()[..3].to_vec()).collect();
        let mut text = Vec::new();
        encode(&bytes, &mut text);
        assert_eq!(text, super::DIGITS);
    }
}
