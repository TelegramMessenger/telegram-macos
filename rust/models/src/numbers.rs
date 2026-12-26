const POWERS: [f64; 23] = [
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
    precision: i32,
    mantissa_bits: u32,
    bias: i32,
    quiet: u64,
    signaling: u64,
    payload_mask: u64,
    sign: u64,
    infinity: u64,
}

const SINGLE: Format = Format {
    precision: 24,
    mantissa_bits: 23,
    bias: 127,
    quiet: 0x7fc0_0000,
    signaling: 0x7fa0_0000,
    payload_mask: 0x3f_ffff,
    sign: 0x8000_0000,
    infinity: 0x7f80_0000,
};

const DOUBLE: Format = Format {
    precision: 53,
    mantissa_bits: 52,
    bias: 1023,
    quiet: 0x7ff8_0000_0000_0000,
    signaling: 0x7ff4_0000_0000_0000,
    payload_mask: 0x7_ffff_ffff_ffff,
    sign: 0x8000_0000_0000_0000,
    infinity: 0x7ff0_0000_0000_0000,
};

fn hex_value(byte: u8) -> Option<u64> {
    match byte {
        b'0'..=b'9' => Some(u64::from(byte - b'0')),
        b'a'..=b'f' => Some(u64::from(byte - b'a' + 10)),
        b'A'..=b'F' => Some(u64::from(byte - b'A' + 10)),
        _ => None,
    }
}

fn unsigned_base_zero(content: &[u8]) -> Option<u64> {
    let (radix, digits) = match content {
        [b'0', b'x' | b'X', rest @ ..] if rest.first().is_some_and(|byte| hex_value(*byte).is_some()) => (16, rest),
        [b'0', rest @ ..] => (8, rest),
        _ => (10, content),
    };
    let mut value: u64 = 0;
    for byte in digits {
        let digit = hex_value(*byte).filter(|digit| *digit < radix)?;
        value = value.saturating_mul(radix).saturating_add(digit);
    }
    Some(value)
}

fn hex_float(rest: &[u8], format: &Format) -> Option<u64> {
    let mut mantissa: u64 = 0;
    let mut sticky = false;
    let mut exponent: i64 = 0;
    let mut digits = 0;
    let mut index = 0;
    let mut after_point = false;
    while index < rest.len() {
        let byte = rest[index];
        if byte == b'.' && !after_point {
            after_point = true;
        } else if let Some(value) = hex_value(byte) {
            digits += 1;
            if mantissa < 1 << 59 {
                mantissa = mantissa * 16 + value;
                if after_point {
                    exponent -= 4;
                }
            } else {
                sticky |= value != 0;
                if !after_point {
                    exponent += 4;
                }
            }
        } else {
            break;
        }
        index += 1;
    }
    if digits == 0 {
        return None;
    }
    if index < rest.len() {
        if rest[index] | 32 != b'p' {
            return None;
        }
        let mut cursor = index + 1;
        let negative = rest.get(cursor) == Some(&b'-');
        if matches!(rest.get(cursor), Some(b'-' | b'+')) {
            cursor += 1;
        }
        let start = cursor;
        let mut power: i64 = 0;
        while let Some(digit) = rest.get(cursor).filter(|byte| byte.is_ascii_digit()) {
            power = (power * 10 + i64::from(digit - b'0')).min(1 << 40);
            cursor += 1;
        }
        if cursor == start || cursor != rest.len() {
            return None;
        }
        exponent += if negative { -power } else { power };
    }
    Some(round_binary(mantissa, sticky, exponent, format))
}

fn round_binary(mantissa: u64, sticky: bool, exponent: i64, format: &Format) -> u64 {
    if mantissa == 0 {
        return 0;
    }
    let bits = 64 - i64::from(mantissa.leading_zeros());
    let top = exponent + bits - 1;
    let minimum = 1 - i64::from(format.bias);
    if top > i64::from(format.bias) + 1 {
        return format.infinity;
    }
    let keep = if top >= minimum { i64::from(format.precision) } else { i64::from(format.precision) - (minimum - top) };
    let shift = bits - keep;
    let mut quotient: u64;
    if shift <= 0 {
        quotient = mantissa << (-shift);
    } else if shift > 64 {
        quotient = 0;
    } else {
        let shift = shift as u32;
        let remainder = if shift == 64 { mantissa } else { mantissa & ((1u64 << shift) - 1) };
        quotient = if shift == 64 { 0 } else { mantissa >> shift };
        let half = 1u64 << (shift - 1);
        if remainder > half || (remainder == half && (sticky || quotient & 1 == 1)) {
            quotient += 1;
        }
    }
    if top >= minimum {
        let biased = (top + i64::from(format.bias)) as u64;
        let leading = 1u64 << (format.precision - 1);
        let value = (biased << format.mantissa_bits) + (quotient - leading);
        if value >= format.infinity { format.infinity } else { value }
    } else {
        quotient
    }
}

fn parse_text(text: &[u8], format: &Format, parse_decimal: fn(&str) -> Option<u64>) -> Option<u64> {
    let text = &text[..text.iter().position(|byte| *byte == 0).unwrap_or(text.len())];
    let (negative, rest) = match text.first() {
        Some(b'-') => (true, &text[1..]),
        Some(b'+') => (false, &text[1..]),
        _ => (false, text),
    };
    if rest.eq_ignore_ascii_case(b"snan") {
        return Some(format.signaling);
    }
    let bits = if rest.eq_ignore_ascii_case(b"inf") || rest.eq_ignore_ascii_case(b"infinity") {
        format.infinity
    } else if rest.len() >= 3 && rest[..3].eq_ignore_ascii_case(b"nan") {
        match &rest[3..] {
            [] => format.quiet,
            [b'(', content @ .., b')'] if content.iter().all(|byte| byte.is_ascii_alphanumeric() || *byte == b'_') => {
                format.quiet | unsigned_base_zero(content).map_or(0, |value| value & format.payload_mask)
            }
            _ => return None,
        }
    } else if rest.len() >= 2 && rest[0] == b'0' && rest[1] | 32 == b'x' {
        hex_float(&rest[2..], format)?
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
