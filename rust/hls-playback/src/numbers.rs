const EXPONENT_LIMIT: i64 = 1 << 40;

pub fn seconds(text: &str) -> Option<f64> {
    let (is_negative, digits) = match text.as_bytes() {
        [b'-', ..] => (true, &text[1..]),
        [b'+', ..] => (false, &text[1..]),
        _ => (false, text),
    };
    let size = match digits.as_bytes() {
        [b'0', b'x', rest @ ..] => hexadecimal(rest)?,
        [b'0'..=b'9' | b'.', ..] => digits.parse().ok()?,
        _ => return None,
    };
    let value: f64 = if is_negative { -size } else { size };
    (value.is_finite() && value >= 0.0).then_some(value)
}

fn hexadecimal(text: &[u8]) -> Option<f64> {
    let mut rest = text;
    let (mut mantissa, mut exponent, mut count, mut is_fraction, mut is_inexact) = (0u64, 0i64, 0usize, false, false);
    while let [byte, tail @ ..] = rest {
        if *byte == b'.' && !is_fraction {
            is_fraction = true;
        } else if let Some(digit) = char::from(*byte).to_digit(16) {
            count += 1;
            if mantissa >> 60 == 0 {
                mantissa = mantissa << 4 | u64::from(digit);
                exponent -= if is_fraction { 4 } else { 0 };
            } else {
                is_inexact |= digit != 0;
                exponent += if is_fraction { 0 } else { 4 };
            }
        } else {
            break;
        }
        rest = tail;
    }
    if count == 0 {
        return None;
    }
    if let [b'p' | b'P', tail @ ..] = rest {
        exponent += binary_exponent(tail)?;
    } else if !rest.is_empty() {
        return None;
    }
    Some(scaled(mantissa | u64::from(is_inexact), exponent))
}

fn binary_exponent(text: &[u8]) -> Option<i64> {
    let (is_negative, digits) = match text {
        [b'-', digits @ ..] => (true, digits),
        [b'+', digits @ ..] => (false, digits),
        digits => (false, digits),
    };
    if digits.is_empty() || !digits.iter().all(u8::is_ascii_digit) {
        return None;
    }
    let size = digits.iter().fold(0i64, |size, digit| (size * 10 + i64::from(digit - b'0')).min(EXPONENT_LIMIT));
    Some(if is_negative { -size } else { size })
}

fn scaled(mantissa: u64, exponent: i64) -> f64 {
    if mantissa == 0 {
        return 0.0;
    }
    let length = 64 - i64::from(mantissa.leading_zeros());
    let top = exponent + length - 1;
    if top > 1023 {
        return f64::INFINITY;
    }
    let lowest = (top - 52).max(-1074);
    let shift = lowest - exponent;
    let rounded = match shift {
        ..=0 => mantissa << -shift,
        1..=64 => {
            let whole = mantissa.checked_shr(shift as u32).unwrap_or(0);
            let rest = u128::from(mantissa) & ((1u128 << shift) - 1);
            let half = 1u128 << (shift - 1);
            whole + u64::from(rest > half || rest == half && whole & 1 == 1)
        }
        _ => 0,
    };
    let (rounded, lowest) = if rounded >> 53 == 1 { (rounded >> 1, lowest + 1) } else { (rounded, lowest) };
    if rounded >> 52 == 0 {
        return f64::from_bits(rounded);
    }
    if lowest + 52 > 1023 {
        return f64::INFINITY;
    }
    f64::from_bits(((lowest + 1075) as u64) << 52 | rounded & ((1 << 52) - 1))
}

pub fn whole(text: &str) -> Option<i64> {
    let digits = text.trim_start_matches(' ');
    if digits.is_empty() || !digits.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    digits.parse().ok()
}

pub fn position(text: &str) -> Option<i64> {
    text.parse().ok().filter(|&value: &i64| value >= 0)
}
