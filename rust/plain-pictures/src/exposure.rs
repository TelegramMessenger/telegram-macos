const LEAST_POWER: i32 = -1074;
const LEAST_NORMAL_POWER: i32 = -1022;
const MOST_POWER: i32 = 1024;
const MOST_DIGITS: i32 = 1 << 16;
const FRACTION_BITS: i32 = 52;

pub fn number(text: &str) -> Option<f64> {
    let digits = text.strip_prefix('+').unwrap_or(text);
    let value = match digits.strip_prefix("0x") {
        Some(digits) => hexadecimal(digits.as_bytes())?,
        None => text.parse().ok()?,
    };
    is_valid(value).then_some(value)
}

pub fn is_valid(value: f64) -> bool {
    value.is_finite() && value > 0.0
}

fn hexadecimal(text: &[u8]) -> Option<f64> {
    let mut mantissa = 0u64;
    let mut power = 0;
    let mut count = 0;
    let mut has_point = false;
    let mut rest = text;
    while let Some((byte, tail)) = rest.split_first() {
        if *byte == b'.' && !has_point {
            has_point = true;
        } else if let Some(digit) = char::from(*byte).to_digit(16) {
            count += 1;
            power -= if has_point { 4 } else { 0 };
            if mantissa >> 59 == 0 {
                mantissa = mantissa << 4 | u64::from(digit);
            } else {
                mantissa |= u64::from(digit != 0);
                power += 4;
            }
        } else {
            break;
        }
        rest = tail;
    }
    if count == 0 {
        return None;
    }
    if let Some((b'p' | b'P', tail)) = rest.split_first() {
        let (is_negative, digits) = match tail.split_first() {
            Some((b'-', digits)) => (true, digits),
            Some((b'+', digits)) => (false, digits),
            _ => (false, tail),
        };
        if digits.is_empty() {
            return None;
        }
        let mut most = 0;
        for digit in digits {
            most = MOST_DIGITS.min(most * 10 + char::from(*digit).to_digit(10)? as i32);
        }
        power += if is_negative { -most } else { most };
    } else if !rest.is_empty() {
        return None;
    }
    Some(rounded(mantissa, power))
}

fn rounded(mantissa: u64, power: i32) -> f64 {
    let bits = 64 - mantissa.leading_zeros() as i32;
    let last = LEAST_POWER.max(power + bits - FRACTION_BITS - 1);
    let shift = last - power;
    if bits == 0 || shift > bits {
        return 0.0;
    }
    if power + bits > MOST_POWER {
        return f64::INFINITY;
    }
    if shift <= 0 {
        return mantissa as f64 * power_of_two(power);
    }
    let kept = mantissa >> shift;
    let (rest, half) = (mantissa & ((1 << shift) - 1), 1 << (shift - 1));
    let is_up = rest > half || rest == half && kept & 1 == 1;
    (kept + u64::from(is_up)) as f64 * power_of_two(last)
}

pub fn power_of_two(power: i32) -> f64 {
    if power < LEAST_NORMAL_POWER {
        return f64::from_bits(1 << (power - LEAST_POWER));
    }
    f64::from_bits(((power - LEAST_NORMAL_POWER + 1) as u64) << FRACTION_BITS)
}
