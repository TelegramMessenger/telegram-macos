use crate::scan::{byte, is_digit, is_separator, prefix, short_number, skip, skip_spaces};

const TENS: [f64; 23] = [
    1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20,
    1e21, 1e22,
];
const LONGEST: usize = 63;
const MOST_DIGITS: usize = 18;
const INCH: f32 = 96.0;
const ROOT_FONT_SIZE: f32 = 16.0;

fn power_of_ten(power: usize) -> f64 {
    TENS.get(power).copied().unwrap_or_else(|| 10f64.powf(power as f64))
}

fn digits(text: &[u8], index: &mut usize) -> i64 {
    let mut value = Some(0i64);
    while let Some(&digit @ b'0'..=b'9') = text.get(*index) {
        value =
            value.and_then(|value| value.checked_mul(10)).and_then(|value| value.checked_add(i64::from(digit - b'0')));
        *index += 1;
    }
    value.unwrap_or(i64::MAX)
}

fn is_sign(byte: u8) -> bool {
    byte == b'-' || byte == b'+'
}

pub fn starts_number(byte: u8) -> bool {
    matches!(byte, b'0'..=b'9' | b'-' | b'+' | b'.')
}

pub fn number(text: &[u8]) -> f64 {
    let mut index = usize::from(is_sign(byte(text, 0)));
    let mut result = 0.0;
    let mut is_number = false;
    if is_digit(byte(text, index)) {
        result = digits(text, &mut index) as f64;
        is_number = true;
    }
    if byte(text, index) == b'.' {
        index += 1;
        if is_digit(byte(text, index)) {
            let start = index;
            let fraction = digits(text, &mut index);
            result += fraction as f64 / power_of_ten(index - start);
            is_number = true;
        }
    }
    if !is_number {
        return 0.0;
    }
    if byte(text, index) | 32 == b'e' {
        index = skip_spaces(text, index + 1);
        let sign = byte(text, index);
        index += usize::from(is_sign(sign));
        if is_digit(byte(text, index)) {
            let power = digits(text, &mut index) as f64;
            result *= 10f64.powf(if sign == b'-' { -power } else { power });
        }
    }
    if byte(text, 0) == b'-' { -result } else { result }
}

pub fn next_number<'a>(text: &'a [u8], index: &mut usize) -> &'a [u8] {
    let start = *index;
    let mut end = start + usize::from(is_sign(byte(text, start)));
    end = skip(text, end, is_digit);
    if byte(text, end) == b'.' {
        end = skip(text, end + 1, is_digit);
    }
    if byte(text, end) | 32 == b'e' && !matches!(byte(text, end + 1) | 32, b'm' | b'x') {
        end += 1;
        end = skip(text, end + usize::from(is_sign(byte(text, end))), is_digit);
    }
    *index = end;
    prefix(&text[start..end], LONGEST)
}

pub fn next_value(text: &[u8], index: usize) -> (f64, usize) {
    short_value(text, index).unwrap_or_else(|| long_value(text, index))
}

#[inline(always)]
fn short_value(text: &[u8], index: usize) -> Option<(f64, usize)> {
    let sign = byte(text, index);
    let start = index + usize::from(is_sign(sign));
    let (whole, count) = short_number(text, start)?;
    let mut end = start + count;
    let mut result = f64::from(whole);
    if byte(text, end) == b'.' {
        let (part, more) = short_number(text, end + 1)?;
        result += f64::from(part) / TENS[more];
        end += 1 + more;
        if count + more == 0 {
            return None;
        }
    }
    if end == start || byte(text, end) | 32 == b'e' {
        return None;
    }
    Some((f64::from_bits(result.to_bits() | u64::from(sign == b'-') << 63), end))
}

#[cold]
fn long_value(text: &[u8], mut index: usize) -> (f64, usize) {
    let mut place = index;
    let sign = byte(text, place);
    place += usize::from(is_sign(sign));
    let mut value = 0i64;
    let mut left = MOST_DIGITS;
    while let Some(&digit @ b'0'..=b'9') = text.get(place)
        && left > 0
    {
        value = value * 10 + i64::from(digit - b'0');
        place += 1;
        left -= 1;
    }
    let mut result = value as f64;
    if byte(text, place) == b'.' {
        place += 1;
        let whole = left;
        value = 0;
        while let Some(&digit @ b'0'..=b'9') = text.get(place)
            && left > 0
        {
            value = value * 10 + i64::from(digit - b'0');
            place += 1;
            left -= 1;
        }
        result += value as f64 / TENS[whole - left];
    }
    if left == MOST_DIGITS || left == 0 || byte(text, place) | 32 == b'e' {
        let value = number(next_number(text, &mut index));
        return (value, index);
    }
    (if sign == b'-' { -result } else { result }, place)
}

pub fn next_path_item<'a>(text: &'a [u8], index: &mut usize) -> &'a [u8] {
    let start = skip(text, *index, is_separator);
    *index = start;
    match text.get(start) {
        None => &[],
        Some(&first) if starts_number(first) => next_number(text, index),
        Some(_) => {
            *index += 1;
            &text[start..start + 1]
        }
    }
}

#[derive(Clone, Copy)]
pub struct Reach {
    pub origin: f32,
    pub length: f32,
}

impl Reach {
    pub const NONE: Self = Self::of(0.0);

    pub const fn of(length: f32) -> Self {
        Self { origin: 0.0, length }
    }
}

pub fn pixels(text: &[u8], font_size: f32, reach: Reach) -> f32 {
    let mut index = 0;
    let value = number(next_number(text, &mut index)) as f32;
    in_pixels(value, &text[index..], font_size, reach)
}

pub fn in_pixels(value: f32, unit: &[u8], font_size: f32, reach: Reach) -> f32 {
    match (byte(unit, 0) | 32, byte(unit, 1) | 32) {
        (b'p', b't') => value / 72.0 * INCH,
        (b'p', b'c') => value / 6.0 * INCH,
        (b'm', b'm') => value / 25.4 * INCH,
        (b'c', b'm') => value / 2.54 * INCH,
        (b'i', b'n') => value * INCH,
        (b'q', _) => value / 101.6 * INCH,
        (b'%' | b'v', _) | (_, b'v') => reach.origin + value / 100.0 * reach.length,
        (b'e', b'm') => value * font_size,
        (b'e', b'x') => value * font_size * 0.52,
        (b'r', b'e') => value * ROOT_FONT_SIZE,
        _ => value,
    }
}

pub fn smaller<T: PartialOrd>(x: T, y: T) -> T {
    if y < x { y } else { x }
}

pub fn larger<T: PartialOrd>(x: T, y: T) -> T {
    if y >= x { y } else { x }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn path_numbers_read_the_same_in_one_pass() {
        let wholes = ["", "0", "7", "00012", "1440", "9007199254740993", "12345678901234567", "123456789012345678", "99999999999999999999"];
        let parts = ["", ".", ".5", ".10", ".000196", ".0000000000000001", ".12345678901234567", ".123456789012345678901234"];
        let ends = ["", " 3", ",3", "-3", ".3", "e2", "E-3", "e", "em", "Z"];
        for sign in ["", "-", "+"] {
            for whole in wholes {
                for part in parts {
                    for end in ends {
                        let text = format!("{sign}{whole}{part}{end}");
                        let bytes = text.as_bytes();
                        let (one_val, one_end) = next_value(bytes, 0);
                        let mut two_end = 0;
                        let two_val = number(next_number(bytes, &mut two_end));
                        assert_eq!(one_val.to_bits(), two_val.to_bits(), "{text}");
                        assert_eq!(one_end, two_end, "{text}");
                    }
                }
            }
        }
    }
}
