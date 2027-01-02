pub(crate) const POWERS: [f64; 23] = [
    1.0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20,
    1e21, 1e22,
];

#[inline(always)]
pub fn is_space(byte: u8) -> bool {
    byte == 32 || (9..=13).contains(&byte)
}

#[inline(always)]
pub fn decimal(bytes: &[u8], offset: &mut usize, limit: usize) -> Option<f64> {
    let mut index = *offset;
    let mut mantissa: u64 = 0;
    let mut exponent: i64 = 0;
    let negative = index < limit && bytes[index] == b'-';
    if negative {
        index += 1;
    }
    let whole = index;
    while index < limit && bytes[index].wrapping_sub(b'0') < 10 {
        mantissa = mantissa.wrapping_mul(10).wrapping_add(u64::from(bytes[index] - b'0'));
        index += 1;
    }
    let mut count = index - whole;
    if count == 0 {
        return None;
    }
    if index < limit && bytes[index] == b'.' {
        index += 1;
        let part = index;
        while index < limit && bytes[index].wrapping_sub(b'0') < 10 {
            mantissa = mantissa.wrapping_mul(10).wrapping_add(u64::from(bytes[index] - b'0'));
            index += 1;
        }
        exponent = part as i64 - index as i64;
        count += index - part;
        if exponent >= 0 {
            return None;
        }
    }
    if count > 18 || mantissa > 1 << 53 {
        return None;
    }
    if limit - index >= 4 && bytes[index] | 32 == b'e' {
        let sign = bytes[index + 1];
        let tens = bytes[index + 2].wrapping_sub(b'0');
        let ones = bytes[index + 3].wrapping_sub(b'0');
        if !(sign == b'-' || sign == b'+') || tens >= 10 || ones >= 10 {
            return None;
        }
        let power = i64::from(tens) * 10 + i64::from(ones);
        exponent += if sign == b'-' { -power } else { power };
        index += 4;
    }
    if !(index >= limit || is_space(bytes[index])) || exponent.abs() > 22 {
        return None;
    }
    *offset = index;
    let size = if exponent < 0 {
        mantissa as f64 / POWERS[(-exponent) as usize]
    } else {
        mantissa as f64 * POWERS[exponent as usize]
    };
    Some(if negative { -size } else { size })
}

struct Format {
    quiet: u64,
    sign: u64,
    infinity: u64,
}

const SINGLE: Format = Format { quiet: 0x7fc0_0000, sign: 0x8000_0000, infinity: 0x7f80_0000 };

const DOUBLE: Format =
    Format { quiet: 0x7ff8_0000_0000_0000, sign: 0x8000_0000_0000_0000, infinity: 0x7ff0_0000_0000_0000 };

fn parse_text(text: &[u8], format: &Format, parse_decimal: fn(&str) -> Option<u64>) -> Option<u64> {
    let text = match text.iter().position(|byte| *byte == 0) {
        Some(end) if cfg!(target_vendor = "apple") => &text[..end],
        Some(_) => return None,
        None => text,
    };
    let (negative, rest) = match text.first() {
        Some(b'-') => (true, &text[1..]),
        Some(b'+') => (false, &text[1..]),
        _ => (false, text),
    };
    let bits = if rest.eq_ignore_ascii_case(b"inf") || rest.eq_ignore_ascii_case(b"infinity") {
        format.infinity
    } else if rest.eq_ignore_ascii_case(b"nan") {
        format.quiet
    } else {
        if !decimal_syntax(rest) {
            return None;
        }
        parse_decimal(std::str::from_utf8(rest).ok()?)?
    };
    Some(if negative { bits | format.sign } else { bits })
}

fn decimal_syntax(text: &[u8]) -> bool {
    let mut index = 0;
    let mut digits = 0;
    while index < text.len() && text[index].is_ascii_digit() {
        index += 1;
        digits += 1;
    }
    if index < text.len() && text[index] == b'.' {
        index += 1;
        while index < text.len() && text[index].is_ascii_digit() {
            index += 1;
            digits += 1;
        }
    }
    if digits == 0 {
        return false;
    }
    if index < text.len() && text[index] | 32 == b'e' {
        index += 1;
        if index < text.len() && (text[index] == b'+' || text[index] == b'-') {
            index += 1;
        }
        let start = index;
        while index < text.len() && text[index].is_ascii_digit() {
            index += 1;
        }
        if start == index {
            return false;
        }
    }
    index == text.len()
}

pub fn swift_float(text: &[u8]) -> Option<f32> {
    parse_text(text, &SINGLE, |text| text.parse::<f32>().ok().map(|value| u64::from(value.to_bits())))
        .map(|bits| f32::from_bits(bits as u32))
}

pub fn swift_double(text: &[u8]) -> Option<f64> {
    parse_text(text, &DOUBLE, |text| text.parse::<f64>().ok().map(f64::to_bits)).map(f64::from_bits)
}

pub fn swift_integer(text: &[u8]) -> Option<i64> {
    std::str::from_utf8(text).ok()?.parse::<i64>().ok()
}
