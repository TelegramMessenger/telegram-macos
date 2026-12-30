#![forbid(unsafe_code)]

mod currencies;
mod plural;

pub use currencies::{Currency, currency};
pub use plural::{Form, language_code_hash, language_hash, language_prefix_hash, plural_form};

pub fn append_grouped_unsigned_integer(mut value: u64, separator: &str, result: &mut String) {
    let mut digits = [0; 20];
    let mut start = digits.len();
    loop {
        start -= 1;
        digits[start] = b'0' + (value % 10) as u8;
        value /= 10;
        if value == 0 {
            break;
        }
    }
    let mut rest = str::from_utf8(&digits[start..]).unwrap();
    if separator.is_empty() || rest.len() <= 3 {
        result.push_str(rest);
        return;
    }
    let first = (rest.len() - 1) % 3 + 1;
    result.push_str(&rest[..first]);
    rest = &rest[first..];
    while !rest.is_empty() {
        result.push_str(separator);
        result.push_str(&rest[..3]);
        rest = &rest[3..];
    }
}
