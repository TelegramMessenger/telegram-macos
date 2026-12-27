pub fn double(text: &str) -> Option<f64> {
    let text = text.split_once('\0').map_or(text, |(start, _)| start);
    let (negative, body) = match text.as_bytes().first() {
        Some(b'-') => (true, &text[1..]),
        Some(b'+') => (false, &text[1..]),
        _ => (false, text),
    };
    let value = match body.strip_prefix("0x").or_else(|| body.strip_prefix("0X")) {
        Some(digits) => hexadecimal(digits)?,
        None if body.starts_with(['+', '-']) => return None,
        None => body.parse().ok()?,
    };
    Some(if negative { -value } else { value })
}

fn hexadecimal(text: &str) -> Option<f64> {
    let (digits, power) = match text.split_once(['p', 'P']) {
        Some((digits, power)) => (digits, Some(power)),
        None => (text, None),
    };
    let (mut mantissa, mut scale, mut sticky) = (0u64, 0i64, false);
    let (mut count, mut fraction) = (0usize, false);
    for byte in digits.bytes() {
        if byte == b'.' && !fraction {
            fraction = true;
            continue;
        }
        let digit = u64::from(char::from(byte).to_digit(16)?);
        count += 1;
        if mantissa >> 56 == 0 {
            mantissa = mantissa * 16 + digit;
            scale -= if fraction { 4 } else { 0 };
        } else {
            sticky |= digit != 0;
            scale += if fraction { 0 } else { 4 };
        }
    }
    if count == 0 {
        return None;
    }
    if let Some(power) = power {
        let (sign, digits) = match power.as_bytes().first() {
            Some(b'-') => (-1, &power[1..]),
            Some(b'+') => (1, &power[1..]),
            _ => (1, power),
        };
        if digits.is_empty() || !digits.bytes().all(|byte| byte.is_ascii_digit()) {
            return None;
        }
        let amount = digits.bytes().fold(0i64, |sum, digit| (sum * 10 + i64::from(digit - b'0')).min(1_000_000));
        scale = scale.saturating_add(sign * amount);
    }
    Some(rounded(mantissa | u64::from(sticky), scale))
}

fn rounded(mantissa: u64, scale: i64) -> f64 {
    if mantissa == 0 {
        return 0.0;
    }
    let width = i64::from(64 - mantissa.leading_zeros());
    let exponent = scale.saturating_add(width - 1);
    if exponent > 1023 {
        return f64::INFINITY;
    }
    if exponent < -1075 {
        return 0.0;
    }
    let dropped = (width - (exponent + 1075).min(53)).max(0);
    let (whole, unit) = (nearest(mantissa, dropped), scale + dropped);
    let half = unit / 2;
    whole as f64 * 2f64.powi(half as i32) * 2f64.powi((unit - half) as i32)
}

/// `mantissa` without its lowest `dropped` bits, half to even.
fn nearest(mantissa: u64, dropped: i64) -> u64 {
    if dropped == 0 {
        return mantissa;
    }
    let whole = mantissa.checked_shr(dropped as u32).unwrap_or(0);
    let half = 1u64 << (dropped - 1).min(63);
    let rest = mantissa & (half | (half - 1));
    whole + u64::from(rest > half || rest == half && whole & 1 == 1)
}
