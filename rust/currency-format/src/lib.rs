#![forbid(unsafe_code)]

mod currencies;
mod plural;

pub use currencies::{Currency, NonAsciiCode, currency};
pub use plural::{Form, language_hash, plural_form};

pub fn append_grouped_unsigned_integer(value: u64, separator: &str, result: &mut String) {
    let digits = value.to_string();
    let mut rest = digits.as_str();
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
