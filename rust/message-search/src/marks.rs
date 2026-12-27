use telegram_characters::joins_the_last;

pub const STEADY: u8 = 1;
pub const ALONE: u8 = 2;
pub const WORD: u8 = 4;

pub fn is_word(c: char) -> bool {
    match c as u32 {
        0..=127 => c.is_ascii_alphanumeric(),
        0x400..=0x481 => true,
        0x200c | 0x200d | 0x24b6..=0x24e9 | 0x1f130..=0x1f189 | 0x1f3fb..=0x1f3ff | 0xe0020..=0xe007f => false,
        _ => c.is_alphanumeric() || joins_the_last(c),
    }
}
