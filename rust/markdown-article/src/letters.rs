use crate::tables::{DIGITS, IN_AN_ANCHOR};

fn is_within(borders: &[u32], letter: char) -> bool {
    borders.partition_point(|&border| border <= letter.into()) % 2 == 1
}

pub(crate) fn is_digit(letter: char) -> bool {
    letter.is_ascii_digit() || !letter.is_ascii() && is_within(&DIGITS, letter)
}

pub(crate) fn is_in_an_anchor(letter: char) -> bool {
    if letter.is_ascii() {
        return letter.is_ascii_alphanumeric() || matches!(letter, '-' | '_');
    }
    is_within(&IN_AN_ANCHOR, letter)
}

pub(crate) fn is_blank(letter: char) -> bool {
    letter.is_whitespace() || letter == '\u{200B}'
}

pub(crate) fn is_all_blank(text: &str) -> bool {
    text.chars().all(is_blank)
}

pub(crate) fn lowercase(text: &str) -> String {
    if text.is_ascii() {
        return text.to_ascii_lowercase();
    }
    text.chars().flat_map(char::to_lowercase).collect()
}
